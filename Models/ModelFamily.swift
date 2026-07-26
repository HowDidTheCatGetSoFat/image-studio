import Foundation

enum ModelFamily: String, CaseIterable, Codable {
    case flux = "FLUX.2"
    case ideogram4 = "Ideogram 4"
    case krea2 = "Krea 2"
    /// Z-Image family — the base Z-Image and the distilled Z-Image Turbo, which
    /// share one generation pipeline (see ``ZImageJobRunner``). The specific
    /// variant a job used is carried on ``ZImageJob/modelVariant``.
    case zimage = "Z-Image"
    /// Mage Flow family (Microsoft) — text-to-image with base / RL / distilled Turbo
    /// variants, carried on ``MageFlowJob/modelVariant``. Available when the configured
    /// mflux backend ships `mflux-generate-mage-flow` (mflux-cv today).
    case mageFlow = "Mage Flow"
    /// Qwen family (Alibaba) — Qwen-Image (txt2img) and Qwen-Image Edit
    /// (multi-image reference edit), carried on ``QwenJob/modelVariant``. Supports
    /// LoRA + CFG. Available when the configured mflux backend ships
    /// `mflux-generate-qwen` / `mflux-generate-qwen-edit` (mflux-cv today).
    case qwen = "Qwen"
    /// FIBO family (Bria) — JSON-native text-to-image with base + distilled Lite
    /// variants, carried on ``FiboJob/modelVariant``. Available when the configured
    /// mflux backend ships `mflux-generate-fibo` (mflux-cv today).
    case fibo = "FIBO"
    /// SeedVR2 upscaler. Not a model-picker family — it's an action applied to an
    /// existing image (see ``SeedVR2JobRunner``). Present only so its runner has a
    /// distinct ``GenerationCoordinator`` gate identity (serializes against the
    /// generative families — the OOM guard). Excluded from LoRA/generative UI.
    case seedvr2 = "SeedVR2"

    /// Families the user can pick and generate with (excludes the upscaler).
    static let generative: [Self] = [.flux, .ideogram4, .krea2, .zimage, .mageFlow, .qwen, .fibo]
}
