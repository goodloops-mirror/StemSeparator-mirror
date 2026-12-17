// SPDX-License-Identifier: AGPL-3.0-or-later
import Foundation

/// Everything the app connects to, in one place. The setup screen and Settings show this list,
/// and model downloads refuse to run unless the user has allowed them.
struct NetworkGroup: Identifiable, Sendable {
    enum ID: String, CaseIterable, Sendable { case python, libraries, models }

    var id: ID
    var title: String
    var size: String
    var purpose: String
    var hosts: [String]
    var fallbackHosts: [String] = []
    /// What the user loses if this is switched off.
    var note: String
}

enum NetworkPolicy {
    static let groups: [NetworkGroup] = [
        NetworkGroup(
            id: .python, title: "Python", size: "22 MB",
            purpose: "The Python interpreter that runs the separation, from the python-build-standalone project.",
            hosts: ["releases.astral.sh"],
            fallbackHosts: ["github.com", "release-assets.githubusercontent.com"],
            note: "Only needed during setup and after app updates."),
        NetworkGroup(
            id: .libraries, title: "Machine learning libraries", size: "about 95 MB",
            purpose: "PyTorch, NumPy and a few more packages from the Python Package Index. Each file is checked against a fixed checksum.",
            hosts: ["pypi.org", "files.pythonhosted.org"],
            note: "Only needed during setup and after app updates."),
        NetworkGroup(
            id: .models, title: "Separation models", size: "55 to 340 MB each",
            purpose: "The trained models, published by Meta's Demucs project. The first one is downloaded during setup, others when you first use them.",
            hosts: ["dl.fbaipublicfiles.com"],
            note: "Without this, models that are not installed yet cannot be downloaded."),
    ]

    static func group(_ id: NetworkGroup.ID) -> NetworkGroup { groups.first { $0.id == id }! }

    private static func key(_ id: NetworkGroup.ID) -> String { "network.allow.\(id.rawValue)" }
    static func defaultsKey(_ id: NetworkGroup.ID) -> String { key(id) }

    static func isAllowed(_ id: NetworkGroup.ID) -> Bool { UserDefaults.standard.bool(forKey: key(id)) }
    static func set(_ id: NetworkGroup.ID, allowed: Bool) { UserDefaults.standard.set(allowed, forKey: key(id)) }
    static func allowAll() { NetworkGroup.ID.allCases.forEach { set($0, allowed: true) } }
    static var allAllowed: Bool { NetworkGroup.ID.allCases.allSatisfy(isAllowed) }

    /// Throws unless the user allowed this group and the URL really points at one of its hosts.
    static func check(_ url: URL, for id: NetworkGroup.ID) throws {
        guard isAllowed(id) else {
            throw StemError("Downloading “\(group(id).title)” is switched off. You can allow it in Settings → Network.")
        }
        let group = group(id)
        guard let host = url.host, (group.hosts + group.fallbackHosts).contains(host) else {
            throw StemError("Refusing to download from \(url.host ?? "an unknown server"): it is not on the list of allowed servers.")
        }
    }
}
