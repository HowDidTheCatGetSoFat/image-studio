import Foundation

/// Executes FIBO generation jobs by driving the `mflux-generate-fibo` CLI. The
/// shared ``JobRunner`` engine owns the process lifecycle; this spec supplies the
/// FIBO-specific behavior. Weights come from `briaai/FIBO` (base) and
/// `briaai/Fibo-lite` (distilled, gated repos); quantized variants run a one-time
/// `mflux-save` pass into the mflux cache dir, and BF16 loads the repo directly.
///
/// FIBO is CLI-only: a plain-text prompt needs the CLI's FIBO-VLM pass to
/// structure it into JSON (the warm driver's encoder would `json.loads`-crash on
/// plain text), so ``driverRequest`` always returns nil. FIBO takes no LoRA.
typealias FiboJobRunner = JobRunner<FiboRunnerSpec>

extension FiboJob: GeneratedJob {}
extension FiboJobStore: GenerationJobStore {}

enum FiboRunnerSpec: JobRunnerSpec {
    typealias Job = FiboJob
    typealias Store = FiboJobStore

    static let family: ModelFamily = .fibo
    static let stepwiseSubdir = "stepwise-fibo"
    static let outputPrefix = "fibo"
    static let encodingLabel = "Generating"

    /// Base FIBO runs classifier-free guidance and honors a negative prompt; the
    /// distilled Lite variant runs at guidance 1.0 (no CFG), so its negative prompt
    /// has no effect and is dropped.
    private static func negativePromptArg(for job: FiboJob) -> String? {
        guard !job.isLite else { return nil }
        let trimmed = job.negativePrompt.trimmingCharacters(in: .whitespaces)
        return trimmed.isEmpty ? nil : job.negativePrompt
    }

    static func binaryName(job _: FiboJob) -> String {
        "mflux-generate-fibo"
    }

    static func binaryPath(job _: FiboJob, settings: AppSettings) -> String {
        BinaryDetector.mfluxGenerateFibo(in: settings.mfluxBinaryDir)
    }

    /// FIBO quantizes IN MEMORY from the repo — it does NOT mflux-save. FIBO's
    /// custom Bria VAE doesn't survive the save/reload round-trip (the saved native
    /// VAE checkpoint mismatches the MLX module's mid_block norm shapes), and a
    /// ~15 GB saved dir isn't worth it, so no save destination is offered.
    static func quantSaveDestination(job _: FiboJob, settings _: AppSettings) -> URL? {
        nil
    }

    static func saveBinaryPath(settings: AppSettings) -> String {
        BinaryDetector.mfluxSave(in: settings.mfluxBinaryDir)
    }

    static func saveModelID(job: FiboJob) -> String {
        job.modelVariant.mfluxModelID
    }

    static func acceptsProgressTotal(_ total: Int, job: FiboJob) -> Bool {
        total <= job.steps
    }

    static func timingModelKey(job: FiboJob) -> String {
        job.modelVariant.rawValue // "fibo" or "fibo-lite"
    }

    static func timingLowRam(job _: FiboJob) -> Bool {
        false
    }

    static func writeMetadata(job: FiboJob, seed: Int, startedAt: Date?, generatedAt: Date, path: String) {
        var meta = FiboMetadata.from(job: job)
        meta.seed = seed
        meta.startedAt = startedAt
        meta.generatedAt = generatedAt
        MetadataSidecar.writeFibo(meta, for: path)
    }

    /// Resolves the `--model` argument. FIBO always loads the repo and quantizes in
    /// memory (`--quantize`) — never a saved dir, because the mflux-save round-trip
    /// corrupts FIBO's VAE. BF16 (quantize 0) loads the repo directly.
    private static func resolveModel(job: FiboJob, settings _: AppSettings) -> (model: String, quantize: Int?) {
        guard job.quantize > 0 else { return (job.modelVariant.mfluxModelID, nil) }
        return (job.modelVariant.mfluxModelID, job.quantize)
    }

    /// CLI-only: a plain-text prompt needs the CLI's VLM structuring pass, so FIBO
    /// never rides the warm driver.
    static func driverRequest(job _: FiboJob, ctx _: JobRunContext, settings _: AppSettings) -> DriverGenerateRequest? {
        nil
    }

    static func buildArgs(job: FiboJob, ctx: JobRunContext, settings: AppSettings) -> [String] {
        var args: [String] = []

        let (model, quantizeArg) = resolveModel(job: job, settings: settings)
        args += ["--model", model]

        // The prompt is passed verbatim (argv, no shell): a JSON object is used
        // as-is; plain text triggers the CLI's FIBO-VLM structuring pass.
        args += ["--prompt", job.prompt]
        if let negative = negativePromptArg(for: job) {
            args += ["--negative-prompt", negative]
        }
        args += ["--width", "\(job.width)", "--height", "\(job.height)"]
        args += ["--steps", "\(job.steps)"]
        args += ["--guidance", String(format: "%.2f", job.guidance)]
        args += ["--output", ctx.outputFile]

        if job.seeds.isEmpty {
            args += ["--seed", "\(ctx.seed)"]
        } else {
            args += ["--seed"] + job.seeds.map { "\($0)" }
        }

        if let quantizeArg {
            args += ["--quantize", "\(quantizeArg)"]
        }

        // img2img: an init image seeds the latents; empty path = pure text-to-image.
        if !job.imagePath.isEmpty {
            args += [
                "--image-path", job.imagePath,
                "--image-strength", String(format: "%.2f", job.imageStrength),
            ]
        }

        if settings.mlxCacheLimitGB > 0 {
            args += ["--mlx-cache-limit-gb", String(format: "%.1f", settings.mlxCacheLimitGB)]
        }

        args += ["--stepwise-image-output-dir", ctx.stepwiseDir.path]

        return args
    }
}
