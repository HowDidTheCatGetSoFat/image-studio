import Foundation

/// Nonisolated so the blocking subprocess/download work runs off the main actor
/// (the project defaults declarations to MainActor).
nonisolated enum MfluxInstaller {
    /// Which mflux distribution to provision.
    ///
    /// Both publish the SAME console-script names (`mflux-generate-flux2` and
    /// friends), so they cannot share one bin directory — installing both with
    /// `uv tool install` would collide. Each therefore gets its own app-owned venv,
    /// which also means switching between them in Settings is instant and neither
    /// disturbs an mflux the user installed themselves.
    enum Distribution: String, CaseIterable, Identifiable {
        /// Published upstream mflux: the models plz's app targets.
        case upstream = "mflux"
        /// The fork, which adds the CLIs behind this app's extra families.
        case fork = "mflux-cv"

        var id: String { rawValue }

        var displayName: String {
            switch self {
            case .upstream: "mflux (upstream)"
            case .fork: "mflux-cv (fork)"
            }
        }

        var summary: String {
            switch self {
            case .upstream: "FLUX.2, Krea 2, Z-Image, Ideogram 4."
            case .fork: "Everything upstream ships, plus Mage Flow, Qwen, FIBO and ControlNet."
            }
        }
    }

    enum InstallError: LocalizedError {
        case uvInstallFailed(Error)
        case mfluxInstallFailed(String)
        case binaryNotFound

        var errorDescription: String? {
            switch self {
            case let .uvInstallFailed(err): "uv install failed: \(err.localizedDescription)"
            case let .mfluxInstallFailed(msg): "mflux install failed: \(msg)"
            case .binaryNotFound: "mflux installed but binary not found in PATH"
            }
        }
    }

    /// Where app-provisioned backends live, one directory per distribution. Kept
    /// out of the user's own tool directory so an mflux they installed themselves is
    /// never overwritten and stays selectable alongside these.
    static var backendsRoot: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("MLXBits Image Studio", isDirectory: true)
            .appendingPathComponent("backends", isDirectory: true)
    }

    static func binaryDir(for distribution: Distribution) -> String {
        backendsRoot.appendingPathComponent(distribution.rawValue, isDirectory: true)
            .appendingPathComponent("bin", isDirectory: true).path
    }

    /// True when this distribution is already provisioned and usable.
    static func isInstalled(_ distribution: Distribution) -> Bool {
        FileManager.default.fileExists(atPath: binaryDir(for: distribution) + "/mflux-generate-flux2")
    }

    /// Provisions `distribution` into its own venv and returns the bin directory to
    /// point `mfluxBinaryDir` at. Installing over an existing one upgrades in place.
    static func install(_ distribution: Distribution = .fork) async throws -> String {
        let uvPath: String = if let found = resolveUv() {
            found
        } else {
            try await installUv()
        }

        let venv = backendsRoot.appendingPathComponent(distribution.rawValue, isDirectory: true)
        try? FileManager.default.createDirectory(at: backendsRoot, withIntermediateDirectories: true)

        // A venv per distribution rather than `uv tool install`: the two packages
        // ship identically-named console scripts, so a shared bin directory would
        // have them overwrite each other.
        try await run(uvPath, ["venv", venv.path], as: "create environment")
        try await run(
            uvPath,
            ["pip", "install", "--python", venv.appendingPathComponent("bin/python").path, distribution.rawValue],
            as: "install \(distribution.rawValue)"
        )

        let dir = binaryDir(for: distribution)
        guard FileManager.default.fileExists(atPath: dir + "/mflux-generate-flux2") else {
            throw InstallError.binaryNotFound
        }
        return dir
    }

    private static func run(_ tool: String, _ arguments: [String], as step: String) async throws {
        let errPipe = Pipe()
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = arguments
        process.standardOutput = FileHandle.nullDevice
        process.standardError = errPipe
        process.environment = buildEnv()
        // A pip install of several gigabytes holds this for minutes, so the blocking
        // part runs on a GCD thread instead of parking one of Swift concurrency's
        // cooperative workers for the whole child lifetime.
        let result: Result<Void, Error> = await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                do { try process.run() } catch {
                    continuation.resume(
                        returning: .failure(
                            InstallError.mfluxInstallFailed("\(step): \(error.localizedDescription)")
                        )
                    )
                    return
                }
                // Drain stderr *before* waiting: uv can emit more than the 64 KB pipe
                // buffer, and a child blocked writing to a full, unread pipe never
                // exits (deadlock).
                let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
                process.waitUntilExit()
                guard process.terminationStatus == 0 else {
                    let msg = String(data: errData, encoding: .utf8)?
                        .trimmingCharacters(in: .whitespacesAndNewlines) ?? "Unknown error"
                    continuation.resume(returning: .failure(InstallError.mfluxInstallFailed("\(step): \(msg)")))
                    return
                }
                continuation.resume(returning: .success(()))
            }
        }
        try result.get()
    }

    private static func resolveUv() -> String? {
        if FileManager.default.fileExists(atPath: UvInstaller.installPath.path) {
            return UvInstaller.installPath.path
        }
        let home = NSHomeDirectory()
        let candidates = [
            "\(home)/.local/bin/uv",
            "/opt/homebrew/bin/uv",
            "/usr/local/bin/uv",
        ]
        return candidates.first { FileManager.default.fileExists(atPath: $0) }
    }

    private static func installUv() async throws -> String {
        do {
            return try await UvInstaller.install()
        } catch {
            throw InstallError.uvInstallFailed(error)
        }
    }

    private static func buildEnv() -> [String: String] {
        var env = ProcessInfo.processInfo.environment
        let home = NSHomeDirectory()
        env["PATH"] = "\(home)/.local/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin"
        return env
    }
}
