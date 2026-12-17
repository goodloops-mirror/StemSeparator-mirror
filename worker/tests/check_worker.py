#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-or-later
"""End-to-end check: run the worker and compare its stems to stock demucs-infer on the CPU.

usage: venv/bin/python worker/tests/check_worker.py <audio file readable by soundfile> [models dir]
"""
import json
import subprocess
import sys
import tempfile
import time
from pathlib import Path

import numpy as np
import soundfile as sf
import torch as th
from demucs_infer.apply import apply_model
from demucs_infer.pretrained import get_model

MODEL = "htdemucs_6s"
models = sys.argv[2] if len(sys.argv) > 2 else str(Path.home() / ".cache/demucs-infer")
x, sr = sf.read(sys.argv[1], dtype="float32", always_2d=True, frames=44100 * 53 + 1234)
assert sr == 44100 and x.shape[1] == 2

wav = th.from_numpy(x.T.copy())
ref = wav.mean(0)
mean, std = ref.mean(), ref.std() + 1e-8
model = get_model(MODEL)
t = time.time()
with th.no_grad():
    want = apply_model(model, ((wav - mean) / std)[None], shifts=0, device="cpu")[0] * std + mean
print(f"stock demucs, cpu: {time.time() - t:5.1f}s")

failed = False
with tempfile.TemporaryDirectory() as tmp:
    sf.write(f"{tmp}/in.wav", x, sr, subtype="FLOAT")
    worker = subprocess.Popen(
        [sys.executable, "-B", str(Path(__file__).parents[1] / "stem_worker.py"), "--models", models],
        stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, text=True)
    assert json.loads(worker.stdout.readline())["event"] == "ready"

    def run(**job):
        start = time.time()
        worker.stdin.write(json.dumps({"cmd": "separate", "id": "t", "input": f"{tmp}/in.wav",
                                       "out": f"{tmp}/out", "model": MODEL, **job}) + "\n")
        worker.stdin.flush()
        while True:
            event = json.loads(worker.stdout.readline())
            if event["event"] in ("done", "error"):
                return event, time.time() - start

    def check(label, ok, detail=""):
        global failed
        failed |= not ok
        print(f"{'ok  ' if ok else 'FAIL'} {label} {detail}")

    for device in ("cpu", "mps"):
        event, took = run(shifts=0, device=device)
        check(f"{device}: completes", event["event"] == "done", f"({took:.1f}s) {event.get('message', '')}")
        if event["event"] != "done":
            continue
        worst = max(np.abs(sf.read(s["path"], dtype="float32")[0] - want[i].T.numpy()).max()
                    for i, s in enumerate(event["stems"]))
        check(f"{device}: matches stock demucs", worst < 1e-4, f"max diff {worst:.1e}")

    event, _ = run(shifts=1, seed=3)
    check("random shift: completes", event["event"] == "done", event.get("message", ""))

    event, _ = run(shifts=0, two_stems="vocals")
    names = [s["name"] for s in event.get("stems", [])]
    check("two stems: names", names == ["vocals", "no_vocals"], str(names))
    if names:
        rest = (want.sum(0) - want[list(model.sources).index("vocals")]).T.numpy()
        diff = np.abs(sf.read(event["stems"][1]["path"], dtype="float32")[0] - rest).max()
        check("two stems: no_vocals is the sum of the others", diff < 5e-4, f"max diff {diff:.1e}")

    event, _ = run(model="does_not_exist")
    check("unknown model: reports an error", event["event"] == "error")

    worker.stdin.close()
    check("exits when stdin closes", worker.wait(timeout=10) == 0)

sys.exit(failed)
