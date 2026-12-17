#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-or-later
"""Stem separation worker for the Stem Separator macOS app.

Reads one JSON command per line on stdin, writes one JSON event per line on
stdout. Everything else (logs, library output) goes to stderr.

  -> {"cmd": "separate", "id": "a1", "input": "in.wav", "out": "dir",
      "model": "htdemucs_6s", "shifts": 1, "overlap": 0.25,
      "two_stems": null, "device": "auto"}
  <- {"event": "progress", "id": "a1", "fraction": 0.42}
  <- {"event": "done", "id": "a1", "device": "mps",
      "stems": [{"name": "vocals", "path": "dir/vocals.wav", "peak": 0.93}]}
  <- {"event": "error", "id": "a1", "message": "..."}

  -> {"cmd": "selftest", "id": "s1", "model": "htdemucs_6s", "device": "auto"}
  <- {"event": "done", "id": "s1", "device": "mps", "stems": [...]}
     Separates three seconds of synthetic audio, to prove the installation
     works and to find out which device will be used.

The input must be a 44.1 kHz stereo WAV/RF64 file. Stems are written as
32-bit float RF64, unclipped; `peak` lets the caller decide how to scale them.
The worker exits when stdin is closed, including in the middle of a job.
"""

import argparse
import json
import os
import queue
import random
import sys
import tempfile
import threading
import time
import traceback
from pathlib import Path

os.environ.setdefault("PYTORCH_ENABLE_MPS_FALLBACK", "1")

# Keep the real stdout for the protocol; route all other output to stderr.
_protocol = os.fdopen(os.dup(1), "w", buffering=1, encoding="utf-8")
os.dup2(2, 1)


def emit(event, **fields):
    _protocol.write(json.dumps({"event": event, **fields}) + "\n")


import numpy as np  # noqa: E402
import soundfile as sf  # noqa: E402
import torch as th  # noqa: E402
from demucs_infer import hdemucs, htdemucs  # noqa: E402
from demucs_infer.apply import BagOfModels  # noqa: E402
from demucs_infer.pretrained import REMOTE_ROOT  # noqa: E402
from demucs_infer.repo import AnyModelRepo, BagOnlyRepo, LocalRepo  # noqa: E402

SAMPLE_RATE = 44100
BLOCK = 20 * SAMPLE_RATE


def patch_mps():
    """demucs-infer's ispectro computes on the CPU for MPS tensors but never
    moves the result back, which breaks inference on Apple GPUs."""
    for module in (htdemucs, hdemucs):
        original = module.ispectro

        def fixed(z, *args, _original=original, **kwargs):
            return _original(z, *args, **kwargs).to(z.device)

        module.ispectro = fixed


class Source:
    """Random access to the normalized input. Reads outside the file are zero."""

    def __init__(self, path):
        self.file = sf.SoundFile(path)
        if self.file.samplerate != SAMPLE_RATE or self.file.channels != 2:
            raise ValueError("input must be 44.1 kHz stereo")
        self.length = self.file.frames
        if self.length == 0:
            raise ValueError("input contains no audio")
        total = squares = 0.0
        for block in self.file.blocks(blocksize=BLOCK, dtype="float32", always_2d=True):
            mono = block.mean(axis=1, dtype=np.float64)
            total += mono.sum()
            squares += np.square(mono).sum()
        n = self.length
        self.mean = total / n
        variance = (squares - n * self.mean**2) / max(n - 1, 1)
        self.scale = float(np.sqrt(max(variance, 0.0))) + 1e-8

    def read(self, start, frames):
        out = np.zeros((frames, 2), dtype=np.float32)
        lo, hi = max(start, 0), min(start + frames, self.length)
        if hi > lo:
            self.file.seek(lo)
            data = self.file.read(hi - lo, dtype="float32", always_2d=True)
            out[lo - start : hi - start] = (data - self.mean) / self.scale
        return th.from_numpy(out.T.copy())

    def close(self):
        self.file.close()


class Pass:
    """One model at one time shift, produced incrementally.

    Reproduces the chunk grid, padding and triangular cross-fade of
    demucs_infer.apply.apply_model, but only ever holds about one block of
    output in memory.
    """

    def __init__(self, model, source, device, overlap, offset, max_shift, tick):
        self.model, self.source, self.device, self.tick = model, source, device, tick
        self.segment = int(model.samplerate * model.segment)
        stride = int((1 - overlap) * self.segment)
        start = offset - max_shift
        self.chunks = [
            (start + o, min(self.segment, source.length - start - o))
            for o in range(0, source.length - start, stride)
        ]
        self.next = 0
        half = self.segment // 2
        weight = th.cat([th.arange(1, half + 1), th.arange(self.segment - half, 0, -1)])
        self.weight = weight.float() / weight.max()
        self.pos = 0
        cap = BLOCK + self.segment
        self.acc = th.zeros(len(model.sources), 2, cap)
        self.sum = th.zeros(cap)

    def _run_chunk(self, start, length):
        pad = self.segment - length
        mix = self.source.read(start - pad // 2, self.segment)[None].to(self.device)
        with th.inference_mode():
            out = self.model(mix)[0].cpu()
        out = out[..., pad // 2 : pad // 2 + length]
        lo = max(start, 0)  # shifted chunks can begin before the file does
        a, b = lo - self.pos, start + length - self.pos
        if b > a:
            w = self.weight[lo - start : length]
            self.acc[..., a:b] += out[..., lo - start :] * w
            self.sum[a:b] += w
        self.tick()

    def take(self, end):
        while self.next < len(self.chunks) and self.chunks[self.next][0] < end:
            self._run_chunk(*self.chunks[self.next])
            self.next += 1
        n = end - self.pos
        result = self.acc[..., :n] / self.sum[:n]
        self.acc = th.roll(self.acc, -n, dims=-1)
        self.sum = th.roll(self.sum, -n)
        self.acc[..., -n:] = 0
        self.sum[-n:] = 0
        self.pos = end
        return result


class Separator:
    def __init__(self, models_dir):
        self.models_dir = Path(models_dir)
        self.cached = (None, None)

    def model(self, name):
        if self.cached[0] != name:
            self.cached = (None, None)
            local = LocalRepo(self.models_dir)
            model = AnyModelRepo(local, BagOnlyRepo(REMOTE_ROOT, local)).get_model(name)
            model.eval()
            self.cached = (name, model)
        return self.cached[1]

    def separate(self, job, device):
        model = self.model(job["model"])
        if isinstance(model, BagOfModels):
            members, weights = list(model.models), model.weights
        else:
            members, weights = [model], [[1.0] * len(model.sources)]
        sources = list(model.sources)
        two = job.get("two_stems")
        if two is not None and two not in sources:
            raise ValueError(f"model {job['model']} has no stem called {two}")
        names = [two, f"no_{two}"] if two else sources

        for member in members:
            member.to(device).eval()

        audio = Source(job["input"])
        shifts = int(job.get("shifts", 1))
        overlap = float(job.get("overlap", 0.25))
        if not 0 <= overlap < 1:
            raise ValueError("overlap must be at least 0 and below 1")
        max_shift = SAMPLE_RATE // 2 if shifts else 0
        rng = random.Random(job.get("seed"))

        done, total, last = 0, 1, 0.0

        def tick():
            nonlocal done, last
            done += 1
            now = time.monotonic()
            if now - last > 0.2 or done == total:
                last = now
                emit("progress", id=job["id"], fraction=min(done / total, 1.0))

        passes = []
        for member, member_weights in zip(members, weights):
            for _ in range(max(shifts, 1)):
                offset = rng.randint(0, max_shift) if shifts else 0
                p = Pass(member, audio, device, overlap, offset, max_shift, tick)
                passes.append((p, th.tensor(member_weights, dtype=th.float32)))
        total = sum(len(p.chunks) for p, _ in passes)
        norm = sum(w for _, w in passes)

        out_dir = Path(job["out"])
        out_dir.mkdir(parents=True, exist_ok=True)
        paths = [out_dir / f"{name}.wav" for name in names]
        peaks = [0.0] * len(names)
        files = []
        try:
            for path in paths:
                files.append(sf.SoundFile(path, "w", SAMPLE_RATE, 2, "FLOAT", format="RF64"))
            for begin in range(0, audio.length, BLOCK):
                end = min(begin + BLOCK, audio.length)
                mixed = sum(p.take(end) * w[:, None, None] for p, w in passes)
                mixed = mixed / norm[:, None, None] * audio.scale + audio.mean
                if two:
                    i = sources.index(two)
                    rest = [k for k in range(len(sources)) if k != i]
                    mixed = th.stack([mixed[i], mixed[rest].sum(0)])
                for k, stem in enumerate(mixed):
                    peaks[k] = max(peaks[k], float(stem.abs().max()))
                    files[k].write(stem.T.numpy())
        finally:
            for f in files:
                f.close()
            audio.close()

        return [
            {"name": n, "path": str(p), "peak": k} for n, p, k in zip(names, paths, peaks)
        ]

    def handle(self, job):
        wanted = job.get("device", "auto")
        device = wanted
        if wanted == "auto":
            device = "mps" if th.backends.mps.is_available() else "cpu"
        try:
            stems = self.separate(job, device)
        except Exception as error:
            gpu_failure = isinstance(error, (RuntimeError, NotImplementedError))
            if not (wanted == "auto" and device == "mps" and gpu_failure):
                raise
            traceback.print_exc()
            emit("warning", id=job["id"], message=f"GPU failed, retrying on CPU: {error}")
            self.cached = (None, None)
            device = "cpu"
            stems = self.separate(job, device)
        finally:
            if th.backends.mps.is_available():
                th.mps.empty_cache()
        emit("done", id=job["id"], device=device, stems=stems)


def main():
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--models", required=True, help="directory with .th checkpoints")
    args = parser.parse_args()

    patch_mps()
    separator = Separator(args.models)
    commands = queue.Queue()

    def read_stdin():
        for line in sys.stdin:
            if line.strip():
                commands.put(line)
        os._exit(0)  # the app went away: stop, even mid-job

    threading.Thread(target=read_stdin, daemon=True).start()
    emit("ready")
    while True:
        line = commands.get()
        job_id = None
        try:
            job = json.loads(line)
            job_id = job.get("id")
            if job.get("cmd") == "selftest":
                with tempfile.TemporaryDirectory() as tmp:
                    t = np.arange(SAMPLE_RATE * 3) / SAMPLE_RATE
                    tone = 0.3 * np.sin(2 * np.pi * 220 * t) + 0.05 * np.random.randn(len(t))
                    sf.write(f"{tmp}/in.wav", np.stack([tone, tone], 1).astype("float32"), SAMPLE_RATE)
                    separator.handle({"id": job_id, "input": f"{tmp}/in.wav", "out": f"{tmp}/out",
                                      "model": job["model"], "shifts": 0,
                                      "device": job.get("device", "auto")})
            elif job.get("cmd") == "separate":
                separator.handle(job)
            else:
                raise ValueError(f"unknown command: {job.get('cmd')}")
        except Exception as error:
            traceback.print_exc()
            emit("error", id=job_id, message=str(error) or type(error).__name__)


if __name__ == "__main__":
    main()
