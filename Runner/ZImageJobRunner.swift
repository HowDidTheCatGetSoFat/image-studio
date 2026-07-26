import Foundation

/// Executes Z-Image generation jobs by driving the `mflux-generate-z-image` /
/// `mflux-generate-z-image-turbo` CLIs. The shared ``JobRunner`` engine owns the
/// process lifecycle; this spec supplies the Z-Image-specific behavior. Weights
/// come from `Tongyi-MAI/Z-Image[-Turbo]`; Turbo Q4 loads the pre-quantized
/// `filipstrand/Z-Image-Turbo-mflux-4bit` repo directly, while every other
/// quantized variant runs a one-time `mflux-save` pass into the mflux cache dir.
/// BF16 loads the repo directly.
typealias ZImageJobRunner = JobRunner<ZImageRunnerSpec>

extension ZImageJob: GeneratedJob {}
extension ZImageJobStore: GenerationJobStore {}

enum ZImageRunnerSpec: JobRunnerSpec {
    typealias Job = ZImageJob
    typealias Store = ZImageJobStore

    static let family: ModelFamily = .zimage
    static let stepwiseSubdir = "stepwise-zimage"
    static let outputPrefix = "zimage"
    static let encodingLabel = "Generating"

    /// Base Z-Image supports classifier-free guidance and a negative prompt; the
    /// distilled Turbo variant runs guidance-free (the model forces guidance 0), so
    /// its negative prompt has no effect and is dropped.
    private static func negativePromptArg(for job: ZImageJob) -> String? {
        guard !job.isTurbo else { return nil }
        let trimmed = job.negativePrompt.trimmingCharacters(in: .whitespaces)
        return trimmed.isEmpty ? nil : job.negativePrompt
    }

    static func binaryName(job: ZImageJob) -> String {
        if job.hasControls { return "mflux-generate-z-image-controlnet" }
        return job.isTurbo ? "mflux-generate-z-image-turbo" : "mflux-generate-z-image"
    }

    static func binaryPath(job: ZImageJob, settings: AppSettings) -> String {
        if job.hasControls { return settings.mfluxZImageControlnetBinaryPath() }
        return settings.mfluxZImageBinaryPath(turbo: job.isTurbo)
    }

    /// Q8/Q4: one-time mflux-save quantization pass into the cache dir — unless a
    /// pre-quantized repo exists (Turbo Q4), which loads directly. ControlNet must
    /// load the `z-image-controlnet` alias and quantize in memory (a saved turbo dir
    /// carries no Union ControlNet config), so it never saves.
    static func quantSaveDestination(job: ZImageJob, settings: AppSettings) -> URL? {
        guard !job.hasControls else { return nil }
        guard job.quantize > 0 else { return nil }
        if job.modelVariant.preQuantizedRepoID(quantize: job.quantize) != nil { return nil }
        return job.modelVariant.savedModelPath(quantize: job.quantize, in: settings.effectiveMfluxCacheDir)
    }

    static func saveBinaryPath(settings: AppSettings) -> String {
        BinaryDetector.mfluxSave(in: settings.mfluxBinaryDir)
    }

    static func saveModelID(job: ZImageJob) -> String {
        job.modelVariant.mfluxModelID
    }

    /// img2img runs fewer denoise steps than requested (the image-strength schedule
    /// drops the leading steps), so the tqdm total can be < job.steps.
    static func acceptsProgressTotal(_ total: Int, job: ZImageJob) -> Bool {
        total <= job.steps
    }

    static func timingModelKey(job: ZImageJob) -> String {
        job.modelVariant.rawValue // "z-image-turbo" or "z-image"
    }

    static func timingLowRam(job: ZImageJob) -> Bool {
        job.lowRam
    }

    static func writeMetadata(job: ZImageJob, seed: Int, startedAt: Date?, generatedAt: Date, path: String) {
        var meta = ZImageMetadata.from(job: job)
        meta.seed = seed
        meta.startedAt = startedAt
        meta.generatedAt = generatedAt
        MetadataSidecar.writeZImage(meta, for: path)
    }

    /// Resolves the `--model` argument (repo ID, pre-quantized repo, or local
    /// The picked sigma schedule, or nil when there is none, when ControlNet is driving
    /// (that pipeline never receives one), or when this install has no such option. The
    /// schedules are named by their own flags upstream, so the flag probe answers for
    /// the warm path too.
    private static func sigmaScheduleArg(for job: ZImageJob, settings: AppSettings) -> String? {
        guard !job.hasControls, let schedule = job.sigmaSchedule else { return nil }
        return settings.acceptsFlag("--\(schedule)") ? schedule : nil
    }

    /// mflux-saved dir), mirroring `buildArgs`, plus the in-memory quantize
    /// fallback. Returns `(model, quantizeArg)`.
    private static func resolveModel(job: ZImageJob, settings: AppSettings) -> (model: String, quantize: Int?) {
        guard job.quantize > 0 else { return (job.modelVariant.mfluxModelID, nil) }
        if let preQuant = job.modelVariant.preQuantizedRepoID(quantize: job.quantize) {
            return (preQuant, nil)
        }
        let savedPath = job.modelVariant.savedModelPath(quantize: job.quantize, in: settings.effectiveMfluxCacheDir)
        if FluxModelVariant.hasSavedWeights(at: savedPath) {
            return (savedPath.path, nil)
        }
        return (job.modelVariant.mfluxModelID, job.quantize)
    }

    /// Driver eligibility + request. Every Z-Image job qualifies; model resolution
    /// mirrors buildArgs. `modelVariantRaw` tells the driver which ModelConfig
    /// (Turbo vs base) to construct.
    static func driverRequest(job: ZImageJob, ctx: JobRunContext, settings: AppSettings) -> DriverGenerateRequest? {
        // ControlNet stays warm too: the driver builds the ControlNet variant when the
        // request carries controls. Iterating a control — nudging the strength, swapping
        // the type, rewriting the prompt against one hint — is where reloading the model
        // every run hurt most.
        // Low RAM frees the transformer and text encoder around the denoise loop, the
        // opposite of holding a model resident, so it takes the CLI path too.
        guard !job.lowRam else { return nil }
        let (model, quantizeArg) = resolveModel(job: job, settings: settings)
        let loras = job.loras.filter { $0.enabled && $0.isValid && $0.modelFamily == .zimage }
        let loraKey = loras.map { "\($0.path)@\(String(format: "%.2f", $0.strength))" }.joined(separator: ",")
        let outputs: [DriverOutput] = job.seeds.isEmpty
            ? [DriverOutput(seed: ctx.seed, path: ctx.outputFile)]
            : RunnerSupport.expandedPaths(from: ctx.outputFile, seeds: job.seeds)
            .map { DriverOutput(seed: $0.seed, path: $0.path) }

        return DriverGenerateRequest(
            id: job.id.uuidString,
            family: "z_image",
            fingerprint: "z_image|\(job.modelVariant.rawValue)|\(model)|q\(quantizeArg ?? 0)|\(loraKey)|\(job.hasControls ? "cn" : "t2i")",
            model: model,
            quantize: quantizeArg,
            loraPaths: loras.map(\.path),
            loraScales: loras.map(\.strength),
            prompt: job.prompt,
            negativePrompt: negativePromptArg(for: job),
            width: job.width,
            height: job.height,
            steps: job.steps,
            guidance: job.isTurbo ? 0.0 : job.guidance,
            imagePath: job.imagePath.isEmpty ? nil : job.imagePath,
            imageStrength: job.imagePath.isEmpty ? nil : job.imageStrength,
            preset: nil,
            strictCaptionValidation: nil,
            cfgEnd: nil,
            outputs: outputs,
            stepwiseDir: ctx.stepwiseDir.path,
            tePolicy: WarmTextEncoderPolicy.keep.rawValue, // resolved per-run by the controller
            cacheLimitGb: settings.mlxCacheLimitGB,
            vaeTileSize: settings.acceptsFlag("--vae-tile-size") ? job.vaeTileSize : nil,
            controls: job.hasControls
                ? job.controls.filter(\.isValid).map {
                    DriverControl(type: $0.type.rawValue, imagePath: $0.hintImagePath, strength: $0.strength)
                }
                : nil,
            controlnetStrength: job.hasControls ? job.controlnetStrength : nil,
            // Union ControlNet takes a scheduler instead, and mflux never forwards a
            // sigma schedule into it, so it is sent only on the plain path. Gated by the
            // same capability probe as the CLI path: published mflux has no such
            // parameter, and passing it there raises instead of being ignored.
            sigmaSchedule: sigmaScheduleArg(for: job, settings: settings),
            modelVariantRaw: job.modelVariant.rawValue,
            modelLabel: job.modelVariant.displayName
        )
    }

    /// Union ControlNet path. Uses the `z-image-controlnet` alias (a saved/turbo
    /// dir carries no Union config), quantizes in memory, and is guidance-free with
    /// no img2img (`add_image_generator_arguments`, not img2img) — so no
    /// `--guidance` / `--negative-prompt` / `--image-path`.
    private static func controlnetArgs(
        job: ZImageJob, controls cn: [ControlEntry], ctx: JobRunContext, settings: AppSettings
    ) -> [String] {
        var args: [String] = ["--model", "z-image-controlnet"]

        args += ["--prompt", job.prompt]
        args += ["--width", "\(job.width)", "--height", "\(job.height)"]
        args += ["--steps", "\(job.steps)"]
        // No sigma schedule here: the ControlNet CLI parses those flags (they come
        // from the shared image-generator parser) but hands its model a `scheduler`
        // and never forwards the schedule, so sending one would only look like it did
        // something. The panel disables the picker for the same reason.
        args += ["--output", ctx.outputFile]

        if job.seeds.isEmpty {
            args += ["--seed", "\(ctx.seed)"]
        } else {
            args += ["--seed"] + job.seeds.map { "\($0)" }
        }

        // Must quantize in memory: the alias resolves to the fp16 Union repo.
        if job.quantize > 0 {
            args += ["--quantize", "\(job.quantize)"]
        }

        // One repeatable --control per entry. Emit type:path:strength so a hint
        // path containing a colon still reconstructs (parser rejoins the middle).
        for c in cn {
            args += ["--control", "\(c.type.rawValue):\(c.hintImagePath):\(String(format: "%.2f", c.strength))"]
        }
        args += ["--controlnet-strength", String(format: "%.2f", job.controlnetStrength)]

        let enabledLoras = job.loras.filter { $0.enabled && $0.isValid && $0.modelFamily == .zimage }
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

    static func buildArgs(job: ZImageJob, ctx: JobRunContext, settings: AppSettings) -> [String] {
        let cn = job.controls.filter { $0.isValid }
        if !cn.isEmpty {
            return controlnetArgs(job: job, controls: cn, ctx: ctx, settings: settings)
        }

        var args: [String] = []

        let (model, quantizeArg) = resolveModel(job: job, settings: settings)
        args += ["--model", model]

        args += ["--prompt", job.prompt]
        // Base Z-Image only: negative prompt requires classifier-free guidance.
        if let negative = negativePromptArg(for: job) {
            args += ["--negative-prompt", negative]
        }
        args += ["--width", "\(job.width)", "--height", "\(job.height)"]
        args += ["--steps", "\(job.steps)"]
        // Mutually exclusive store_true flags upstream; the app carries the resolved
        // name and sends the matching one. Where the steps sit on the sigma curve
        // matters most on a 9-step distilled model.
        if let schedule = job.sigmaSchedule, settings.acceptsFlag("--\(schedule)") {
            args.append("--\(schedule)")
        }
        // Guidance only for base; Turbo is guidance-free (model forces 0).
        if !job.isTurbo {
            args += ["--guidance", String(format: "%.2f", job.guidance)]
        }
        args += ["--output", ctx.outputFile]

        if job.seeds.isEmpty {
            args += ["--seed", "\(ctx.seed)"]
        } else {
            args += ["--seed"] + job.seeds.map { "\($0)" }
        }

        // No saved/pre-quantized weights: quantize in memory.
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

        let enabledLoras = job.loras.filter { $0.enabled && $0.isValid && $0.modelFamily == .zimage }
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
