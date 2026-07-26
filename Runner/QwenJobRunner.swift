import Foundation

/// Executes Qwen generation jobs by driving the `mflux-generate-qwen` (txt2img) /
/// `mflux-generate-qwen-edit` (multi-image reference edit) CLIs. The shared
/// ``JobRunner`` engine owns the process lifecycle; this spec supplies the
/// Qwen-specific behavior. Weights come from `Qwen/Qwen-Image-2512` and
/// `Qwen/Qwen-Image-Edit-2511` (~58 GB bf16 each); quantized variants run a
/// one-time `mflux-save` pass into the mflux cache dir, and BF16 loads the repo
/// directly. Qwen supports LoRA. Only txt2img uses the warm driver; the edit
/// variant is CLI-only (multi-image conditioning isn't in DriverGenerateRequest).
typealias QwenJobRunner = JobRunner<QwenRunnerSpec>

extension QwenJob: GeneratedJob {}
extension QwenJobStore: GenerationJobStore {}

enum QwenRunnerSpec: JobRunnerSpec {
    typealias Job = QwenJob
    typealias Store = QwenJobStore

    static let family: ModelFamily = .qwen
    static let stepwiseSubdir = "stepwise-qwen"
    static let outputPrefix = "qwen"
    static let encodingLabel = "Generating"

    /// Qwen runs classifier-free guidance; the negative prompt only takes effect
    /// with CFG on (guidance != 1).
    private static func negativePromptArg(for job: QwenJob) -> String? {
        guard job.guidance != 1.0 else { return nil }
        let trimmed = job.negativePrompt.trimmingCharacters(in: .whitespaces)
        return trimmed.isEmpty ? nil : job.negativePrompt
    }

    static func binaryName(job: QwenJob) -> String {
        job.isEditVariant ? "mflux-generate-qwen-edit" : "mflux-generate-qwen"
    }

    static func binaryPath(job: QwenJob, settings: AppSettings) -> String {
        job.isEditVariant
            ? BinaryDetector.mfluxGenerateQwenEdit(in: settings.mfluxBinaryDir)
            : BinaryDetector.mfluxGenerateQwen(in: settings.mfluxBinaryDir)
    }

    /// Q8/Q4: one-time mflux-save quantization pass into the cache dir. Qwen has no
    /// published pre-quantized repos, so a quantized job always saves once.
    static func quantSaveDestination(job: QwenJob, settings: AppSettings) -> URL? {
        guard job.quantize > 0 else { return nil }
        return job.modelVariant.savedModelPath(quantize: job.quantize, in: settings.effectiveMfluxCacheDir)
    }

    static func saveBinaryPath(settings: AppSettings) -> String {
        BinaryDetector.mfluxSave(in: settings.mfluxBinaryDir)
    }

    static func saveModelID(job: QwenJob) -> String {
        job.modelVariant.mfluxModelID
    }

    static func acceptsProgressTotal(_ total: Int, job: QwenJob) -> Bool {
        total <= job.steps
    }

    static func timingModelKey(job: QwenJob) -> String {
        job.modelVariant.rawValue // "qwen-image" or "qwen-image-edit"
    }

    static func timingLowRam(job: QwenJob) -> Bool {
        job.lowRam
    }

    static func writeMetadata(job: QwenJob, seed: Int, startedAt: Date?, generatedAt: Date, path: String) {
        var meta = QwenMetadata.from(job: job)
        meta.seed = seed
        meta.startedAt = startedAt
        meta.generatedAt = generatedAt
        MetadataSidecar.writeQwen(meta, for: path)
    }

    /// Resolves the `--model` argument (repo ID or local mflux-saved dir), plus the
    /// in-memory quantize fallback. Returns `(model, quantizeArg)`.
    private static func resolveModel(job: QwenJob, settings: AppSettings) -> (model: String, quantize: Int?) {
        guard job.quantize > 0 else { return (job.modelVariant.mfluxModelID, nil) }
        let savedPath = job.modelVariant.savedModelPath(quantize: job.quantize, in: settings.effectiveMfluxCacheDir)
        if FluxModelVariant.hasSavedWeights(at: savedPath) {
            return (savedPath.path, nil)
        }
        return (job.modelVariant.mfluxModelID, job.quantize)
    }

    /// Driver eligibility + request. Only the txt2img variant uses the warm driver;
    /// the edit variant's multi-image conditioning has no DriverGenerateRequest
    /// shape, so it falls back to the CLI (like FLUX edit).
    static func driverRequest(job: QwenJob, ctx: JobRunContext, settings: AppSettings) -> DriverGenerateRequest? {
        // The edit checkpoint rides the driver too; the request carries its
        // reference images and the fingerprint separates it from txt2img.
        // Low RAM frees the transformer and text encoder around the denoise loop, which
        // is the opposite of holding a model resident, so it takes the CLI path — the
        // same gate FLUX and Ideogram 4 already apply.
        guard !job.lowRam else { return nil }
        let (model, quantizeArg) = resolveModel(job: job, settings: settings)
        let loras = job.loras.filter { $0.enabled && $0.isValid && $0.modelFamily == .qwen }
        let loraKey = loras.map { "\($0.path)@\(String(format: "%.2f", $0.strength))" }.joined(separator: ",")
        let outputs: [DriverOutput] = job.seeds.isEmpty
            ? [DriverOutput(seed: ctx.seed, path: ctx.outputFile)]
            : RunnerSupport.expandedPaths(from: ctx.outputFile, seeds: job.seeds)
            .map { DriverOutput(seed: $0.seed, path: $0.path) }

        return DriverGenerateRequest(
            id: job.id.uuidString,
            family: "qwen",
            fingerprint: "qwen|\(job.modelVariant.rawValue)|\(model)|q\(quantizeArg ?? 0)|\(loraKey)",
            model: model,
            quantize: quantizeArg,
            loraPaths: loras.map(\.path),
            loraScales: loras.map(\.strength),
            prompt: job.prompt,
            negativePrompt: negativePromptArg(for: job),
            width: job.width,
            height: job.height,
            steps: job.steps,
            guidance: job.guidance,
            imagePath: job.imagePath.isEmpty ? nil : job.imagePath,
            imageStrength: job.imagePath.isEmpty ? nil : job.imageStrength,
            preset: nil,
            strictCaptionValidation: nil,
            cfgEnd: nil,
            outputs: outputs,
            stepwiseDir: ctx.stepwiseDir.path,
            tePolicy: WarmTextEncoderPolicy.keep.rawValue,
            cacheLimitGb: settings.mlxCacheLimitGB,
            vaeTileSize: settings.acceptsFlag("--vae-tile-size") ? job.vaeTileSize : nil,
            editImagePaths: job.isEditVariant ? job.editImagePaths : nil,
            modelVariantRaw: job.modelVariant.rawValue,
            modelLabel: job.modelVariant.displayName
        )
    }

    static func buildArgs(job: QwenJob, ctx: JobRunContext, settings: AppSettings) -> [String] {
        var args: [String] = []

        let (model, quantizeArg) = resolveModel(job: job, settings: settings)
        args += ["--model", model]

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

        // Edit variant: one or more reference images via --image-paths (nargs+); NO
        // --image-strength (edit is reference conditioning). txt2img: optional img2img.
        if job.isEditVariant {
            let refs = job.editImagePaths.filter { !$0.isEmpty }
            if !refs.isEmpty {
                args += ["--image-paths"] + refs
            }
        } else if !job.imagePath.isEmpty {
            args += [
                "--image-path", job.imagePath,
                "--image-strength", String(format: "%.2f", job.imageStrength),
            ]
        }

        let enabledLoras = job.loras.filter { $0.enabled && $0.isValid && $0.modelFamily == .qwen }
        if !enabledLoras.isEmpty {
            args += ["--lora-paths"] + enabledLoras.map(\.path)
            args += ["--lora-scales"] + enabledLoras.map { String(format: "%.2f", $0.strength) }
        }

        if job.lowRam { args.append("--low-ram") }
        // Only sent when this install declares it: --vae-tile-size is absent from
        // published mflux, and argparse rejects the whole run rather than ignoring an
        // unknown option.
        if let tile = job.vaeTileSize, settings.acceptsFlag("--vae-tile-size") {
            args += ["--vae-tile-size", "\(tile)"]
        }
        if settings.mlxCacheLimitGB > 0 {
            args += ["--mlx-cache-limit-gb", String(format: "%.1f", settings.mlxCacheLimitGB)]
        }

        args += ["--stepwise-image-output-dir", ctx.stepwiseDir.path]

        return args
    }
}
