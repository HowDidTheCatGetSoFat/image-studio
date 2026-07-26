import Foundation

enum FiboVLMError: LocalizedError {
    case binaryNotFound(String)
    case subprocessFailed(Int32, String)
    case noOutput(String)
    case parseFailed(String)

    var errorDescription: String? {
        switch self {
        case let .binaryNotFound(name):
            "\(name) not found. Point Settings → Models at an mflux-cv install that ships the FIBO-VLM tools."
        case let .subprocessFailed(code, tail):
            "FIBO-VLM failed (exit \(code)):\n…\(tail)"
        case let .noOutput(tail):
            "FIBO-VLM produced no JSON output.\n…\(tail)"
        case let .parseFailed(head):
            "FIBO-VLM output wasn't a JSON prompt:\n\(head)"
        }
    }
}

/// Result of a FIBO-VLM assist pass (Inspire from image / Refine with
/// instructions): the JSON parsed into the editor's known fields, the verbatim
/// JSON, and the combined subprocess log.
struct FiboVLMResult {
    var prompt: FiboPrompt
    var rawJSON: String
    var log: String
}

/// Drives the FIBO-VLM helper CLIs (`mflux-inspire-fibo`, `mflux-refine-fibo`) to
/// build or edit a FIBO structured prompt from natural language or a reference
/// image. Both are one-shot subprocesses that load the ~8 GB FIBO-VLM each run
/// (they don't ride the warm driver), so callers surface progress. Cancelling the
/// enclosing Task terminates the subprocess.
enum FiboVLMRunner {
    /// Reference image (+ optional blend text) → a fresh FIBO JSON prompt.
    @MainActor
    static func inspire(
        imagePath: String, blend: String, quantize: Int, seed: Int, settings: AppSettings
    ) async throws -> FiboVLMResult {
        let binary = BinaryDetector.mfluxInspireFibo(in: settings.mfluxBinaryDir)
        guard !binary.isEmpty else { throw FiboVLMError.binaryNotFound("mflux-inspire-fibo") }

        let out = tempJSONURL(prefix: "fibo-inspired")
        var args = ["--image-path", imagePath, "--output", out.path, "--seed", "\(seed)"]
        let blendTrimmed = blend.trimmingCharacters(in: .whitespacesAndNewlines)
        if !blendTrimmed.isEmpty { args += ["--prompt", blend] }
        if let q = vlmQuantize(quantize) { args += ["--quantize", "\(q)"] }

        return try await run(binary: binary, args: args, output: out, environment: settings.buildEnvironment())
    }

    /// Existing FIBO JSON + instructions → a refined FIBO JSON prompt.
    @MainActor
    static func refine(
        currentJSON: String, instructions: String, quantize: Int, seed: Int, settings: AppSettings
    ) async throws -> FiboVLMResult {
        let binary = BinaryDetector.mfluxRefineFibo(in: settings.mfluxBinaryDir)
        guard !binary.isEmpty else { throw FiboVLMError.binaryNotFound("mflux-refine-fibo") }

        let inFile = tempJSONURL(prefix: "fibo-refine-in")
        try currentJSON.data(using: .utf8)?.write(to: inFile)
        let out = tempJSONURL(prefix: "fibo-refined")
        let args = ["--prompt-file", inFile.path, "--instructions", instructions,
                    "--output", out.path, "--seed", "\(seed)"]
            + (vlmQuantize(quantize).map { ["--quantize", "\($0)"] } ?? [])

        defer { try? FileManager.default.removeItem(at: inFile) }
        return try await run(binary: binary, args: args, output: out, environment: settings.buildEnvironment())
    }

    // MARK: - Private

    /// The FIBO-VLM CLIs accept quantize ∈ {3,4,5,6,8}; 0 (bf16) passes nothing.
    private static func vlmQuantize(_ q: Int) -> Int? {
        [3, 4, 5, 6, 8].contains(q) ? q : nil
    }

    private static func tempJSONURL(prefix: String) -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("\(prefix)-\(UUID().uuidString).json")
    }

    private static func run(
        binary: String, args: [String], output: URL, environment: [String: String]
    ) async throws -> FiboVLMResult {
        let (log, code) = try await spawn(binary: binary, args: args, environment: environment)
        guard code == 0 else {
            throw FiboVLMError.subprocessFailed(code, String(log.suffix(800)))
        }
        guard let raw = try? String(contentsOf: output, encoding: .utf8),
              !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else {
            throw FiboVLMError.noOutput(String(log.suffix(800)))
        }
        try? FileManager.default.removeItem(at: output)

        // The CLI writes a clean JSON file, but tolerate a leading/trailing wrapper.
        let json = extractJSONObject(from: raw)
        guard let parsed = FiboPrompt(json: json) else {
            throw FiboVLMError.parseFailed(String(json.prefix(800)))
        }
        return FiboVLMResult(prompt: parsed, rawJSON: json, log: log)
    }

    /// Returns the outermost `{ … }` block, or the trimmed input when no braces.
    private static func extractJSONObject(from text: String) -> String {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.hasPrefix("{") { return t }
        guard let s = t.firstIndex(of: "{"), let e = t.lastIndex(of: "}"), s < e else { return t }
        return String(t[s ... e])
    }

    /// Runs `binary` with `args`, draining a single merged stdout+stderr pipe, and
    /// returns the combined output plus the exit code. Merging avoids the two-pipe
    /// deadlock; cancelling the Task terminates the subprocess.
    private static func spawn(
        binary: String, args: [String], environment: [String: String]
    ) async throws -> (output: String, exitCode: Int32) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: binary)
        process.arguments = args
        var env = environment
        env["PYTHONDONTWRITEBYTECODE"] = "1"
        process.environment = env

        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe

        let stream = AsyncStream<String> { continuation in
            pipe.fileHandleForReading.readabilityHandler = { handle in
                let data = handle.availableData
                if data.isEmpty {
                    pipe.fileHandleForReading.readabilityHandler = nil
                    continuation.finish()
                } else if let text = String(data: data, encoding: .utf8) {
                    continuation.yield(text)
                }
            }
            process.terminationHandler = { _ in
                DispatchQueue.global().asyncAfter(deadline: .now() + 0.05) {
                    pipe.fileHandleForReading.readabilityHandler = nil
                    continuation.finish()
                }
            }
        }

        try process.run()

        return try await withTaskCancellationHandler {
            var output = ""
            for await chunk in stream { output += chunk }
            // The stream finishes from terminationHandler, so this is normally instant,
            // but it is still a blocking call: keep it off the cooperative pool.
            await withCheckedContinuation { continuation in
                DispatchQueue.global(qos: .userInitiated).async {
                    process.waitUntilExit()
                    continuation.resume()
                }
            }
            if Task.isCancelled { throw CancellationError() }
            return (output, process.terminationStatus)
        } onCancel: {
            process.terminate()
        }
    }
}
