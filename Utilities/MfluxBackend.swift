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

    /// Whether this install's CLIs accept `flag` (given with its dashes, e.g.
    /// `--vae-tiling`).
    ///
    /// CLI-level availability is not enough. Some options exist only in the fork on a
    /// CLI that BOTH distributions ship — `--vae-tiling` is declared in mflux-cv's
    /// shared parser and absent upstream — so an install can accept the command and
    /// reject the option. Sending one that isn't there is not a no-op: argparse
    /// rejects the whole run, which is exactly how the Ideogram `--cfg-end` failure
    /// behaved.
    ///
    /// Resolved by reading the installed sources rather than running `--help`, which
    /// costs about a second per CLI: the flags are plain string literals in the
    /// parser files, and the answer is cached per install.
    func accepts(flag: String) -> Bool {
        Self.flags(forBinaryDir: binaryDir).contains(flag)
    }

    private static let flagCacheLock = NSLock()
    private nonisolated(unsafe) static var flagCache: [String: Set<String>] = [:]

    private static func flags(forBinaryDir dir: String) -> Set<String> {
        flagCacheLock.lock()
        defer { flagCacheLock.unlock() }
        if let cached = flagCache[dir] { return cached }
        let scanned = scanFlags(binaryDir: dir)
        flagCache[dir] = scanned
        return scanned
    }

    /// Collects every `"--flag"` literal declared in the install's argument parsers:
    /// the shared one, plus each model's own CLI, since options like the ControlNet
    /// depth input are declared next to the command that takes them.
    private static func scanFlags(binaryDir: String) -> Set<String> {
        guard let packageRoot = packageRoot(binaryDir: binaryDir) else { return [] }
        let fm = FileManager.default
        var sources: [URL] = []
        let sharedParser = packageRoot.appendingPathComponent("cli/parser")
        if let items = try? fm.contentsOfDirectory(at: sharedParser, includingPropertiesForKeys: nil) {
            sources += items.filter { $0.pathExtension == "py" }
        }
        let models = packageRoot.appendingPathComponent("models")
        if let families = try? fm.contentsOfDirectory(at: models, includingPropertiesForKeys: nil) {
            for family in families {
                let cliDir = family.appendingPathComponent("cli")
                if let items = try? fm.contentsOfDirectory(at: cliDir, includingPropertiesForKeys: nil) {
                    sources += items.filter { $0.pathExtension == "py" }
                }
            }
        }

        var found = Set<String>()
        // Both quote styles: mflux is almost entirely double-quoted, but not entirely,
        // and a flag written the other way would read back as unsupported. Today that
        // is `--stepwise-image-output-dir`, which every generation sends.
        let pattern = try? NSRegularExpression(pattern: #"["'](--[a-z0-9][a-z0-9-]*)["']"#)
        for url in sources {
            guard let text = try? String(contentsOf: url, encoding: .utf8), let pattern else { continue }
            let range = NSRange(text.startIndex ..< text.endIndex, in: text)
            for match in pattern.matches(in: text, range: range) {
                if let r = Range(match.range(at: 1), in: text) { found.insert(String(text[r])) }
            }
        }
        return found
    }

    /// The installed `mflux` package directory, reached through the console script's
    /// interpreter the same way the distribution name is.
    private static func packageRoot(binaryDir: String) -> URL? {
        let script = binaryDir + "/mflux-generate-flux2"
        guard let data = FileManager.default.contents(atPath: script),
              let head = String(data: data.prefix(512), encoding: .utf8),
              let shebang = head.split(separator: "\n").first, shebang.hasPrefix("#!")
        else { return nil }
        let interpreter = String(shebang.dropFirst(2)).trimmingCharacters(in: .whitespaces)
        let root = URL(fileURLWithPath: interpreter).deletingLastPathComponent().deletingLastPathComponent()
        let lib = root.appendingPathComponent("lib")
        guard let pythons = try? FileManager.default.contentsOfDirectory(atPath: lib.path) else { return nil }
        for python in pythons {
            let sitePackages = lib.appendingPathComponent(python).appendingPathComponent("site-packages")
            let installed = sitePackages.appendingPathComponent("mflux")
            if FileManager.default.fileExists(atPath: installed.appendingPathComponent("cli").path) {
                return installed
            }
            // An editable install leaves no package here, only a .pth naming the source
            // root it was installed from — which is exactly how a checkout of the fork
            // is set up, so skipping this would report an editable install as having no
            // options at all.
            if let editable = editableRoot(sitePackages: sitePackages) { return editable }
        }
        return nil
    }

    private static func editableRoot(sitePackages: URL) -> URL? {
        guard let entries = try? FileManager.default.contentsOfDirectory(atPath: sitePackages.path) else { return nil }
        for entry in entries where entry.hasSuffix(".pth") && entry.lowercased().hasPrefix("mflux") {
            guard let text = try? String(contentsOf: sitePackages.appendingPathComponent(entry), encoding: .utf8)
            else { continue }
            for line in text.split(whereSeparator: \.isNewline) {
                let root = URL(fileURLWithPath: String(line).trimmingCharacters(in: .whitespaces))
                    .appendingPathComponent("mflux")
                if FileManager.default.fileExists(atPath: root.appendingPathComponent("cli").path) {
                    return root
                }
            }
        }
        return nil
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
        case .mageFlowEditTurbo, .mageFlowEdit, .mageFlowEditBase: "mflux-generate-mage-flow-edit"
        case .qwenImage: "mflux-generate-qwen"
        case .qwenImageEdit: "mflux-generate-qwen-edit"
        case .fibo, .fiboLite: "mflux-generate-fibo"
        case .fiboEdit, .fiboEditRMBG: "mflux-generate-fibo-edit"
        // A custom repo rides whichever pipeline its base model names.
        case .custom: nil
        }
    }
}
