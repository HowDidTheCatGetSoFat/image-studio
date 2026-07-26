import Foundation

/// An mflux install the app can be pointed at, and what it can actually do.
///
/// The app drives mflux as a set of CLIs, and which CLIs exist depends on the
/// install: published `mflux` ships a subset, while the `mflux-cv` fork adds the
/// families and ControlNet variants this app also supports. Rather than let that
/// surface as a "binary not found" at generation time, a backend is probed up front
/// so the UI can say what is reachable before anything is queued.
nonisolated struct MfluxBackend: Identifiable, Hashable {
    /// The `bin` directory holding the `mflux-*` console scripts.
    let binaryDir: String
    /// Distribution name from the install's metadata: `mflux-cv`, `mflux`, or nil
    /// when it could not be resolved.
    let distribution: String?
    /// Names of the `mflux-*` executables present in ``binaryDir``.
    let cliNames: Set<String>

    var id: String { binaryDir }

    /// True when the install is the fork (which is what provides the extra families).
    var isCV: Bool {
        distribution?.hasPrefix("mflux-cv") == true || distribution?.hasPrefix("mflux_cv") == true
    }

    /// Short label for a menu row, e.g. "mflux-cv — 39 tools".
    var displayName: String {
        let name = distribution ?? "mflux"
        return "\(name) — \(cliNames.count) tools"
    }

    func has(_ cli: String) -> Bool {
        cliNames.contains(cli)
    }

    // MARK: - Probing

    /// Inspects `dir` and returns a backend when it holds a usable mflux install.
    /// Returns nil when the base generate CLI is absent, which is what makes a
    /// directory not an mflux install at all.
    static func probe(dir: String) -> MfluxBackend? {
        let expanded = (dir as NSString).expandingTildeInPath
        guard !expanded.isEmpty,
              let entries = try? FileManager.default.contentsOfDirectory(atPath: expanded)
        else { return nil }
        let clis = Set(entries.filter { $0.hasPrefix("mflux-") })
        guard clis.contains("mflux-generate-flux2") else { return nil }
        return MfluxBackend(
            binaryDir: expanded,
            distribution: distributionName(binaryDir: expanded),
            cliNames: clis
        )
    }

    /// Every mflux install we can find, plus whatever the user has configured.
    /// `configured` is probed too so a hand-picked directory always appears.
    static func discover(configured: String) -> [MfluxBackend] {
        let home = NSHomeDirectory()
        let candidates = [configured]
            // App-provisioned installs first: each distribution lives in its own venv
            // here, so both can be present at once and switching is just a pick.
            + MfluxInstaller.Distribution.allCases.map { MfluxInstaller.binaryDir(for: $0) }
            + [
                "\(home)/.local/bin",
                "/opt/homebrew/bin",
                "/usr/local/bin",
            ]
        var seen = Set<String>()
        var found: [MfluxBackend] = []
        for dir in candidates {
            guard let backend = probe(dir: dir), !seen.contains(backend.binaryDir) else { continue }
            seen.insert(backend.binaryDir)
            found.append(backend)
        }
        return found
    }

    /// Resolves the installed distribution by following the console script's shebang
    /// to its interpreter, then reading the `.dist-info` beside it. This works for a
    /// plain venv and for a `uv tool install`, whose scripts live far from the
    /// package. The version is deliberately not reported: an editable install keeps
    /// whatever `.dist-info` it was created with, so it goes stale (and can even
    /// leave two behind), which would be worse than showing nothing.
    private static func distributionName(binaryDir: String) -> String? {
        let script = binaryDir + "/mflux-generate-flux2"
        guard let handle = FileManager.default.contents(atPath: script),
              let head = String(data: handle.prefix(512), encoding: .utf8),
              let shebang = head.split(separator: "\n").first, shebang.hasPrefix("#!")
        else { return nil }

        let interpreter = String(shebang.dropFirst(2)).trimmingCharacters(in: .whitespaces)
        let root = URL(fileURLWithPath: interpreter)
            .deletingLastPathComponent() // bin/
            .deletingLastPathComponent() // venv root
        let lib = root.appendingPathComponent("lib")
        guard let pythons = try? FileManager.default.contentsOfDirectory(atPath: lib.path) else { return nil }

        // Prefer the fork's metadata: an editable checkout of the fork can carry both
        // its own dist-info and a leftover one from the upstream package it replaced.
        var names: [String] = []
        for python in pythons {
            let sitePackages = lib.appendingPathComponent(python).appendingPathComponent("site-packages")
            guard let items = try? FileManager.default.contentsOfDirectory(atPath: sitePackages.path) else { continue }
            names += items
                .filter { $0.hasSuffix(".dist-info") && $0.lowercased().hasPrefix("mflux") }
                .map { String($0.dropLast(".dist-info".count)) }
        }
        guard !names.isEmpty else { return nil }
        let cv = names.first { $0.lowercased().hasPrefix("mflux_cv") || $0.lowercased().hasPrefix("mflux-cv") }
        // Strip the version suffix; see the note above on why it isn't shown.
        return (cv ?? names[0]).split(separator: "-").first.map(String.init)?
            .replacingOccurrences(of: "_", with: "-")
    }

    // MARK: - Per-model capability

    /// The generate CLI a given model needs, so the UI can tell ahead of time
    /// whether the selected backend can run it.
    static func generateCLI(for variant: FluxModelVariant) -> String? {
        switch variant {
        case .flux2Klein4B, .flux2Klein9B, .flux2KleinBase4B, .flux2KleinBase9B: "mflux-generate-flux2"
        case .ideogram4: "mflux-generate-ideogram4"
        case .krea2: "mflux-generate-krea2"
        case .zimageTurbo: "mflux-generate-z-image-turbo"
        case .zimage: "mflux-generate-z-image"
        case .mageFlowTurbo, .mageFlow, .mageFlowBase: "mflux-generate-mage-flow"
        case .qwenImage: "mflux-generate-qwen"
        case .qwenImageEdit: "mflux-generate-qwen-edit"
        case .fibo, .fiboLite: "mflux-generate-fibo"
        case .fiboEdit, .fiboEditRMBG: "mflux-generate-fibo-edit"
        // A custom repo rides whichever pipeline its base model names.
        case .custom: nil
        }
    }
}
