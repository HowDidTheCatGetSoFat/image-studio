import Foundation

/// Executes FIBO generation jobs by driving the `mflux-generate-fibo` CLI. The
/// shared ``JobRunner`` engine owns the process lifecycle; this spec supplies the
/// FIBO-specific behavior. Weights come from `briaai/FIBO` (base) and
/// `briaai/Fibo-lite` (distilled, gated repos); quantized variants run a one-time
/// `mflux-save` pass into the mflux cache dir, and BF16 loads the repo directly.
///
/// Every variant rides the warm driver, which runs the FIBO-VLM itself: a
/// plain-text prompt is structured into JSON there (and the VLM stays resident),
/// and the edit pipeline (source image, optional mask, RMBG composite) runs there
/// too. Only Low RAM falls back to the CLI. FIBO takes no LoRA.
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

    static func binaryName(job: FiboJob) -> String {
        job.modelVariant.isFiboEdit ? "mflux-generate-fibo-edit" : "mflux-generate-fibo"
    }

    static func binaryPath(job: FiboJob, settings: AppSettings) -> String {
        job.modelVariant.isFiboEdit
            ? BinaryDetector.mfluxGenerateFiboEdit(in: settings.mfluxBinaryDir)
            : BinaryDetector.mfluxGenerateFibo(in: settings.mfluxBinaryDir)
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

    static func timingLowRam(job: FiboJob) -> Bool {
        job.lowRam
    }

    static func writeMetadata(job: FiboJob, seed: Int, startedAt: Date?, generatedAt: Date, path: String) {
        var meta = FiboMetadata.from(job: job)
        meta.seed = seed
        meta.startedAt = startedAt
        meta.generatedAt = generatedAt
        // The edit CLI derives the output size from the source image (the app passes no
        // --width/--height and hides the canvas picker), so the form's txt2img canvas
        // that rides along on the job is not this image's size. Stamp what was actually
        // written instead of a number that is never true.
        if job.modelVariant.isFiboEdit, let size = RunnerSupport.pixelSize(ofImageAt: path) {
            meta.width = Int(size.width)
            meta.height = Int(size.height)
        }
        MetadataSidecar.writeFibo(meta, for: path)
    }

    /// Resolves the `--model` argument. FIBO always loads the repo and quantizes in
    /// memory (`--quantize`) — never a saved dir, because the mflux-save round-trip
    /// corrupts FIBO's VAE. BF16 (quantize 0) loads the repo directly.
    private static func resolveModel(job: FiboJob, settings _: AppSettings) -> (model: String, quantize: Int?) {
        guard job.quantize > 0 else { return (job.modelVariant.mfluxModelID, nil) }
        return (job.modelVariant.mfluxModelID, job.quantize)
    }

    /// The output-scale factor, or nil when the job renders at full source size.
    private static func editScaleArg(for job: FiboJob) -> Double? {
        guard let scale = job.editScale, scale > 0, scale < 1 else { return nil }
        return scale
    }

    /// The raw-matte companion path for an RMBG output, matching the `-matte` suffix
    /// the CLI produces. Nil when this variant or this job writes no matte.
    private static func mattePath(for output: String, job: FiboJob) -> String? {
        guard job.modelVariant.isFiboEditRMBG, job.emitMatte else { return nil }
        let out = output as NSString
        let ext = out.pathExtension.isEmpty ? "png" : out.pathExtension
        return "\(out.deletingPathExtension)-matte.\(ext)"
    }

    /// Every FIBO job rides the warm driver: a JSON prompt goes straight to the
    /// resident model; a plain-text prompt is structured by the FIBO-VLM inside the
    /// driver (the VLM is kept resident too), so plain text stays warm as well —
    /// only the first plain-text run pays the one-time ~8 GB VLM load. FIBO Edit is
    /// warm through the same driver: the edit pipeline (source image, optional mask,
    /// VLM instruction structuring, RMBG composite) runs there too, so iterating on
    /// one photo reloads nothing between attempts.
    static func driverRequest(job: FiboJob, ctx: JobRunContext, settings: AppSettings) -> DriverGenerateRequest? {
        // Low RAM frees the transformer and text encoder around the denoise loop,
        // the opposite of holding a model resident, so it takes the CLI path.
        guard !job.lowRam else { return nil }
        let isEdit = job.modelVariant.isFiboEdit
        // The edit pipeline conditions on a source image; without one there is
        // nothing to edit and the CLI would reject the run.
        if isEdit, job.imagePath.isEmpty { return nil }
        let (model, quantizeArg) = resolveModel(job: job, settings: settings)
        let outputs: [DriverOutput] = job.seeds.isEmpty
            ? [DriverOutput(
                seed: ctx.seed,
                path: ctx.outputFile,
                mattePath: mattePath(for: ctx.outputFile, job: job),
            )]
            : RunnerSupport.expandedPaths(from: ctx.outputFile, seeds: job.seeds)
            .map { DriverOutput(seed: $0.seed, path: $0.path, mattePath: mattePath(for: $0.path, job: job)) }

        return DriverGenerateRequest(
            id: job.id.uuidString,
            family: "fibo",
            fingerprint: "fibo|\(job.modelVariant.rawValue)|\(model)|q\(quantizeArg ?? 0)",
            model: model,
            quantize: quantizeArg,
            loraPaths: [],
            loraScales: [],
            prompt: job.prompt,
            negativePrompt: negativePromptArg(for: job),
            // Edit derives its output size from the source image inside the driver, the
            // same resolution the CLI does; these are the txt2img canvas and are ignored
            // there. img2img strength belongs to txt2img alone — the edit pipeline
            // conditions on the image itself, with no strength to blend.
            width: job.width,
            height: job.height,
            steps: job.steps,
            guidance: job.guidance,
            imagePath: job.imagePath.isEmpty ? nil : job.imagePath,
            imageStrength: (isEdit || job.imagePath.isEmpty) ? nil : job.imageStrength,
            preset: nil,
            strictCaptionValidation: nil,
            cfgEnd: nil,
            outputs: outputs,
            stepwiseDir: ctx.stepwiseDir.path,
            tePolicy: WarmTextEncoderPolicy.keep.rawValue,
            cacheLimitGb: settings.mlxCacheLimitGB,
            // The driver sets tiling on the resident model per request, so this needs
            // to ride along or the setting only takes effect on the CLI path.
            vaeTileSize: settings.acceptsFlag("--vae-tile-size") ? job.vaeTileSize : nil,
            maskPath: (isEdit && !job.maskPath.isEmpty) ? job.maskPath : nil,
            // Same guard the CLI path applies: only a genuine downscale is sent, so
            // "full size" resolves to the source dimensions on both paths.
            editScale: isEdit ? editScaleArg(for: job) : nil,
            modelVariantRaw: job.modelVariant.rawValue,
            modelLabel: job.modelVariant.displayName
        )
    }

    static func buildArgs(job: FiboJob, ctx: JobRunContext, settings: AppSettings) -> [String] {
        if job.modelVariant.isFiboEdit {
            return buildEditArgs(job: job, ctx: ctx, settings: settings)
        }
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

        if job.lowRam { args.append("--low-ram") }
        // Only sent when this install declares it: --vae-tile-size is absent from
        // published mflux, and argparse rejects the whole run rather than ignoring it.
        if let tile = job.vaeTileSize, settings.acceptsFlag("--vae-tile-size") {
            args += ["--vae-tile-size", "\(tile)"]
        }
        if settings.mlxCacheLimitGB > 0 {
            args += ["--mlx-cache-limit-gb", String(format: "%.1f", settings.mlxCacheLimitGB)]
        }

        args += ["--stepwise-image-output-dir", ctx.stepwiseDir.path]

        return args
    }

    /// Arguments for `mflux-generate-fibo-edit` (Fibo-Edit-RMBG). The source image
    /// is REQUIRED; the prompt is an optional plain-language edit instruction (the
    /// FIBO-VLM structures it against the image, or RMBG falls back to a background
    /// -removal matte when empty). Dimensions are derived from the source image, so
    /// no `--width/--height` is passed, and there is no img2img strength.
    private static func buildEditArgs(job: FiboJob, ctx: JobRunContext, settings: AppSettings) -> [String] {
        var args: [String] = []
        let (model, quantizeArg) = resolveModel(job: job, settings: settings)
        args += ["--model", model]

        args += ["--image-path", job.imagePath]
        // Generate at a fraction of the source instead of its full size. Only --width
        // is sent: mflux auto-computes the other axis, which keeps the aspect exact.
        if let scale = editScaleArg(for: job) {
            args += ["--width", String(format: "%gx", scale)]
        }
        if !job.maskPath.isEmpty {
            args += ["--mask-path", job.maskPath]
        }

        // An empty instruction is valid for RMBG: the CLI then applies its default
        // background-removal matte prompt. A non-empty one is structured by the VLM.
        let instruction = job.prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        if !instruction.isEmpty {
            args += ["--prompt", job.prompt]
        }

        // FIBOEdit runs classifier-free guidance whenever guidance != 1.0, and takes a
        // negative prompt through the same path as the txt2img variants — so it is
        // functional for the general editor (guidance 3.5) and inert for RMBG at its
        // guidance-1.0 default, exactly like base FIBO at guidance 1.0.
        if let negative = negativePromptArg(for: job) {
            args += ["--negative-prompt", negative]
        }

        args += ["--steps", "\(job.steps)"]
        args += ["--guidance", String(format: "%.2f", job.guidance)]
        args += ["--output", ctx.outputFile]

        // RMBG can also emit the raw grayscale matte alongside the composite, named by
        // inserting "-matte" before the extension. (--matte-output is rejected by the
        // CLI on the non-RMBG editor.) On the multi-seed path `ctx.outputFile` carries
        // no seed: mflux appends `_seed_<n>` to --output itself, but it does NOT rewrite
        // --matte-output, so the seed has to be spelled out here or every seed's matte
        // resolves to the same name and none of them identify their image. The CLI
        // expands `{seed}` in --matte-output, and `_seed_<n>` matches the naming
        // ``RunnerSupport.expandedPaths`` reconciles the batch against.
        if job.modelVariant.isFiboEditRMBG, job.emitMatte {
            let out = ctx.outputFile as NSString
            let ext = out.pathExtension.isEmpty ? "png" : out.pathExtension
            let stem = out.deletingPathExtension
            let matte = job.seeds.isEmpty
                ? "\(stem)-matte.\(ext)"
                : "\(stem)_seed_{seed}-matte.\(ext)"
            args += ["--matte-output", matte]
        }

        if job.seeds.isEmpty {
            args += ["--seed", "\(ctx.seed)"]
        } else {
            args += ["--seed"] + job.seeds.map { "\($0)" }
        }

        if let quantizeArg {
            args += ["--quantize", "\(quantizeArg)"]
        }

        if job.lowRam { args.append("--low-ram") }
        // Only sent when this install declares it: --vae-tile-size is absent from
        // published mflux, and argparse rejects the whole run rather than ignoring it.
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
