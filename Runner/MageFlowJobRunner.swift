import Foundation

/// Executes Mage Flow generation jobs by driving the `mflux-generate-mage-flow`
/// CLI (or the persistent driver). The shared ``JobRunner`` engine owns the
/// process lifecycle; this spec supplies the Mage Flow-specific behavior. Weights
/// come from `microsoft/Mage-Flow[-Turbo|-Base]`; quantized variants run a
/// one-time `mflux-save` pass into the mflux cache dir, and BF16 loads the repo
/// directly. Mage Flow does not take LoRA adapters.
typealias MageFlowJobRunner = JobRunner<MageFlowRunnerSpec>

extension MageFlowJob: GeneratedJob {}
extension MageFlowJobStore: GenerationJobStore {}

enum MageFlowRunnerSpec: JobRunnerSpec {
    typealias Job = MageFlowJob
    typealias Store = MageFlowJobStore

    static let family: ModelFamily = .mageFlow
    static let stepwiseSubdir = "stepwise-mageflow"
    static let outputPrefix = "mageflow"
    static let encodingLabel = "Generating"

    /// The RL/base variants run classifier-free guidance and honor a negative
    /// prompt; distilled Turbo runs at guidance 1.0 (no CFG), so its negative
    /// prompt has no effect and is dropped.
    /// The reference images an edit job actually conditions on. Empty entries are
    /// dropped: they reach mflux as unreadable paths, and the CLI's `nargs="+"` turns an
    /// empty list into an argparse failure rather than a usable message.
    private static func referenceImages(for job: MageFlowJob) -> [String] {
        job.editImagePaths.filter { !$0.isEmpty }
    }

    private static func negativePromptArg(for job: MageFlowJob) -> String? {
        guard !job.isTurbo else { return nil }
        let trimmed = job.negativePrompt.trimmingCharacters(in: .whitespaces)
        return trimmed.isEmpty ? nil : job.negativePrompt
    }

    static func binaryName(job: MageFlowJob) -> String {
        job.modelVariant.isMageFlowEdit ? "mflux-generate-mage-flow-edit" : "mflux-generate-mage-flow"
    }

    static func binaryPath(job: MageFlowJob, settings: AppSettings) -> String {
        job.modelVariant.isMageFlowEdit
            ? BinaryDetector.mfluxGenerateMageFlowEdit(in: settings.mfluxBinaryDir)
            : BinaryDetector.mfluxGenerateMageFlow(in: settings.mfluxBinaryDir)
    }

    /// Q8/Q4: one-time mflux-save quantization pass into the cache dir. Mage Flow
    /// has no published pre-quantized repos, so a quantized job always saves once.
    static func quantSaveDestination(job: MageFlowJob, settings: AppSettings) -> URL? {
        guard job.quantize > 0 else { return nil }
        return job.modelVariant.savedModelPath(quantize: job.quantize, in: settings.effectiveMfluxCacheDir)
    }

    static func saveBinaryPath(settings: AppSettings) -> String {
        BinaryDetector.mfluxSave(in: settings.mfluxBinaryDir)
    }

    static func saveModelID(job: MageFlowJob) -> String {
        job.modelVariant.mfluxModelID
    }

    static func acceptsProgressTotal(_ total: Int, job: MageFlowJob) -> Bool {
        total <= job.steps
    }

    static func timingModelKey(job: MageFlowJob) -> String {
        job.modelVariant.rawValue // "mage-flow-turbo" / "mage-flow" / "mage-flow-base"
    }

    static func timingLowRam(job: MageFlowJob) -> Bool {
        job.lowRam
    }

    static func writeMetadata(job: MageFlowJob, seed: Int, startedAt: Date?, generatedAt: Date, path: String) {
        var meta = MageFlowMetadata.from(job: job)
        meta.seed = seed
        meta.startedAt = startedAt
        meta.generatedAt = generatedAt
        MetadataSidecar.writeMageFlow(meta, for: path)
    }

    /// Resolves the `--model` argument (repo ID or local mflux-saved dir), plus the
    /// in-memory quantize fallback. Returns `(model, quantizeArg)`.
    private static func resolveModel(job: MageFlowJob, settings: AppSettings) -> (model: String, quantize: Int?) {
        guard job.quantize > 0 else { return (job.modelVariant.mfluxModelID, nil) }
        let savedPath = job.modelVariant.savedModelPath(quantize: job.quantize, in: settings.effectiveMfluxCacheDir)
        if FluxModelVariant.hasSavedWeights(at: savedPath) {
            return (savedPath.path, nil)
        }
        return (job.modelVariant.mfluxModelID, job.quantize)
    }

    static func driverRequest(job: MageFlowJob, ctx: JobRunContext, settings: AppSettings) -> DriverGenerateRequest? {
        // Low RAM frees the transformer and text encoder around the denoise loop,
        // the opposite of holding a model resident, so it takes the CLI path.
        guard !job.lowRam else { return nil }
        let (model, quantizeArg) = resolveModel(job: job, settings: settings)
        let outputs: [DriverOutput] = job.seeds.isEmpty
            ? [DriverOutput(seed: ctx.seed, path: ctx.outputFile)]
            : RunnerSupport.expandedPaths(from: ctx.outputFile, seeds: job.seeds)
            .map { DriverOutput(seed: $0.seed, path: $0.path) }

        return DriverGenerateRequest(
            id: job.id.uuidString,
            family: "mage_flow",
            fingerprint: "mage_flow|\(job.modelVariant.rawValue)|\(model)|q\(quantizeArg ?? 0)",
            model: model,
            quantize: quantizeArg,
            loraPaths: [],
            loraScales: [],
            prompt: job.prompt,
            negativePrompt: negativePromptArg(for: job),
            width: job.width,
            height: job.height,
            steps: job.steps,
            guidance: job.guidance,
            imagePath: nil,
            imageStrength: nil,
            preset: nil,
            strictCaptionValidation: nil,
            cfgEnd: nil,
            outputs: outputs,
            stepwiseDir: ctx.stepwiseDir.path,
            tePolicy: WarmTextEncoderPolicy.keep.rawValue,
            cacheLimitGb: settings.mlxCacheLimitGB,
            editImagePaths: job.modelVariant.isMageFlowEdit ? referenceImages(for: job) : nil,
            // Gated exactly like the CLI path. The warm driver hands these straight to
            // generate_image, and a backend without the parameter raises rather than
            // ignoring it, so an ungated send is the same dead run by another route.
            maxSize: (job.modelVariant.isMageFlowEdit && settings.acceptsFlag("--max-size")) ? job.maxSize : nil,
            renormalization: job.renormalization
                && !job.modelVariant.isMageFlowTurbo
                && settings.acceptsFlag("--renormalization"),
            modelVariantRaw: job.modelVariant.rawValue,
            modelLabel: job.modelVariant.displayName
        )
    }

    static func buildArgs(job: MageFlowJob, ctx: JobRunContext, settings: AppSettings) -> [String] {
        var args: [String] = []

        let (model, quantizeArg) = resolveModel(job: job, settings: settings)
        args += ["--model", model]

        args += ["--prompt", job.prompt]
        if let negative = negativePromptArg(for: job) {
            args += ["--negative-prompt", negative]
        }

        if job.modelVariant.isMageFlowEdit {
            // The edit CLI conditions on the references and sizes the result from them,
            // so it takes neither --width nor --height; --max-size caps the longest edge
            // and the shorter one follows the reference's aspect.
            // `--image-paths` is nargs="+": emitting the flag with nothing after it
            // fails the whole run at argparse, so an empty list drops the flag and lets
            // the CLI report the missing input itself.
            let refs = referenceImages(for: job)
            if !refs.isEmpty {
                args += ["--image-paths"] + refs
            }
            if let maxSize = job.maxSize {
                args += ["--max-size", "\(maxSize)"]
            }
        } else {
            args += ["--width", "\(job.width)", "--height", "\(job.height)"]
        }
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

        if job.renormalization, !job.modelVariant.isMageFlowTurbo,
           settings.acceptsFlag("--renormalization") {
            args.append("--renormalization")
        }
        if job.lowRam { args.append("--low-ram") }
        if settings.mlxCacheLimitGB > 0 {
            args += ["--mlx-cache-limit-gb", String(format: "%.1f", settings.mlxCacheLimitGB)]
        }

        args += ["--stepwise-image-output-dir", ctx.stepwiseDir.path]

        return args
    }
}
