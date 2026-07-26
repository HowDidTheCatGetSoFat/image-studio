import Foundation

// Nonisolated: pure filesystem probes, callable from the installers' background work.
nonisolated enum BinaryDetector {
    static func detect(_ name: String) -> String {
        let home = NSHomeDirectory()
        let candidates = [
            "\(home)/.local/bin/\(name)",
            "/opt/homebrew/bin/\(name)",
            "/usr/local/bin/\(name)",
            "/usr/bin/\(name)",
        ]
        return candidates.first { FileManager.default.fileExists(atPath: $0) } ?? ""
    }

    static func detectBinaryDir(for name: String) -> String {
        let path = detect(name)
        guard !path.isEmpty else { return "" }
        return URL(fileURLWithPath: path).deletingLastPathComponent().path
    }

    /// Returns the full path to mflux-generate-flux2 given a binary directory.
    static func mfluxGenerateFlux2(in dir: String) -> String {
        if dir.isEmpty { return detect("mflux-generate-flux2") }
        let path = "\(dir)/mflux-generate-flux2"
        return FileManager.default.fileExists(atPath: path) ? path : detect("mflux-generate-flux2")
    }

    /// Returns the full path to mflux-generate-flux2-edit given a binary directory.
    static func mfluxGenerateFlux2Edit(in dir: String) -> String {
        if dir.isEmpty { return detect("mflux-generate-flux2-edit") }
        let path = "\(dir)/mflux-generate-flux2-edit"
        return FileManager.default.fileExists(atPath: path) ? path : detect("mflux-generate-flux2-edit")
    }

    /// Returns the full path to mflux-save given a binary directory.
    static func mfluxSave(in dir: String) -> String {
        if dir.isEmpty { return detect("mflux-save") }
        let path = "\(dir)/mflux-save"
        return FileManager.default.fileExists(atPath: path) ? path : detect("mflux-save")
    }

    /// Returns the full path to mflux-generate-ideogram4 given a binary directory.
    static func mfluxGenerateIdeogram4(in dir: String) -> String {
        if dir.isEmpty { return detect("mflux-generate-ideogram4") }
        let path = "\(dir)/mflux-generate-ideogram4"
        return FileManager.default.fileExists(atPath: path) ? path : detect("mflux-generate-ideogram4")
    }

    /// Returns the full path to mflux-generate-mage-flow given a binary directory.
    /// Present only in mflux-cv today; absent on upstream mflux (like Ideogram 4).
    static func mfluxGenerateMageFlow(in dir: String) -> String {
        if dir.isEmpty { return detect("mflux-generate-mage-flow") }
        let path = "\(dir)/mflux-generate-mage-flow"
        return FileManager.default.fileExists(atPath: path) ? path : detect("mflux-generate-mage-flow")
    }

    /// Returns the full path to mflux-generate-mage-flow-edit (multi-reference edit).
    /// Present only in mflux-cv today.
    static func mfluxGenerateMageFlowEdit(in dir: String) -> String {
        if dir.isEmpty { return detect("mflux-generate-mage-flow-edit") }
        let path = "\(dir)/mflux-generate-mage-flow-edit"
        return FileManager.default.fileExists(atPath: path) ? path : detect("mflux-generate-mage-flow-edit")
    }

    /// Returns the full path to mflux-generate-qwen (txt2img). Present only in
    /// mflux-cv today; absent on upstream mflux (like Mage Flow / Ideogram).
    static func mfluxGenerateQwen(in dir: String) -> String {
        if dir.isEmpty { return detect("mflux-generate-qwen") }
        let path = "\(dir)/mflux-generate-qwen"
        return FileManager.default.fileExists(atPath: path) ? path : detect("mflux-generate-qwen")
    }

    /// Returns the full path to mflux-generate-qwen-edit (multi-image edit).
    static func mfluxGenerateQwenEdit(in dir: String) -> String {
        if dir.isEmpty { return detect("mflux-generate-qwen-edit") }
        let path = "\(dir)/mflux-generate-qwen-edit"
        return FileManager.default.fileExists(atPath: path) ? path : detect("mflux-generate-qwen-edit")
    }

    /// Returns the full path to mflux-generate-fibo (JSON-native txt2img). Present
    /// only in mflux-cv today; absent on upstream mflux (like Mage Flow / Qwen).
    static func mfluxGenerateFibo(in dir: String) -> String {
        if dir.isEmpty { return detect("mflux-generate-fibo") }
        let path = "\(dir)/mflux-generate-fibo"
        return FileManager.default.fileExists(atPath: path) ? path : detect("mflux-generate-fibo")
    }

    /// Returns the full path to mflux-inspire-fibo (image → FIBO JSON via the
    /// FIBO-VLM). Present only in mflux-cv today; absent on upstream mflux.
    static func mfluxInspireFibo(in dir: String) -> String {
        if dir.isEmpty { return detect("mflux-inspire-fibo") }
        let path = "\(dir)/mflux-inspire-fibo"
        return FileManager.default.fileExists(atPath: path) ? path : detect("mflux-inspire-fibo")
    }

    /// Returns the full path to mflux-refine-fibo (JSON + instructions → refined
    /// FIBO JSON via the FIBO-VLM). Present only in mflux-cv today.
    static func mfluxRefineFibo(in dir: String) -> String {
        if dir.isEmpty { return detect("mflux-refine-fibo") }
        let path = "\(dir)/mflux-refine-fibo"
        return FileManager.default.fileExists(atPath: path) ? path : detect("mflux-refine-fibo")
    }

    /// Returns the full path to mflux-generate-fibo-edit (Bria FIBO Edit, image
    /// editing with an optional RMBG matte). Present only in mflux-cv today.
    static func mfluxGenerateFiboEdit(in dir: String) -> String {
        if dir.isEmpty { return detect("mflux-generate-fibo-edit") }
        let path = "\(dir)/mflux-generate-fibo-edit"
        return FileManager.default.fileExists(atPath: path) ? path : detect("mflux-generate-fibo-edit")
    }

    /// Returns the full path to mflux-generate-krea2 given a binary directory.
    static func mfluxGenerateKrea2(in dir: String) -> String {
        if dir.isEmpty { return detect("mflux-generate-krea2") }
        let path = "\(dir)/mflux-generate-krea2"
        return FileManager.default.fileExists(atPath: path) ? path : detect("mflux-generate-krea2")
    }

    /// Returns the full path to mflux-generate-z-image-turbo given a binary directory.
    static func mfluxGenerateZImageTurbo(in dir: String) -> String {
        if dir.isEmpty { return detect("mflux-generate-z-image-turbo") }
        let path = "\(dir)/mflux-generate-z-image-turbo"
        return FileManager.default.fileExists(atPath: path) ? path : detect("mflux-generate-z-image-turbo")
    }

    /// Returns the full path to mflux-generate-z-image (base) given a binary directory.
    static func mfluxGenerateZImage(in dir: String) -> String {
        if dir.isEmpty { return detect("mflux-generate-z-image") }
        let path = "\(dir)/mflux-generate-z-image"
        return FileManager.default.fileExists(atPath: path) ? path : detect("mflux-generate-z-image")
    }

    /// Returns the full path to mflux-generate-z-image-controlnet (Union ControlNet).
    /// Present only in mflux-cv today; absent on upstream mflux (like Mage Flow).
    static func mfluxGenerateZImageControlnet(in dir: String) -> String {
        if dir.isEmpty { return detect("mflux-generate-z-image-controlnet") }
        let path = "\(dir)/mflux-generate-z-image-controlnet"
        return FileManager.default.fileExists(atPath: path) ? path : detect("mflux-generate-z-image-controlnet")
    }

    /// Returns the full path to mflux-generate-krea2-controlnet (depth ControlNet).
    /// Present only in mflux-cv today; absent on upstream mflux.
    static func mfluxGenerateKrea2Controlnet(in dir: String) -> String {
        if dir.isEmpty { return detect("mflux-generate-krea2-controlnet") }
        let path = "\(dir)/mflux-generate-krea2-controlnet"
        return FileManager.default.fileExists(atPath: path) ? path : detect("mflux-generate-krea2-controlnet")
    }

    /// Returns the full path to mflux-upscale-seedvr2 given a binary directory.
    static func mfluxUpscaleSeedVR2(in dir: String) -> String {
        if dir.isEmpty { return detect("mflux-upscale-seedvr2") }
        let path = "\(dir)/mflux-upscale-seedvr2"
        return FileManager.default.fileExists(atPath: path) ? path : detect("mflux-upscale-seedvr2")
    }

    /// Returns the full path to the mlx_lm.generate binary for LLM caption generation.
    static func mlxLmGenerate(in dir: String) -> String {
        if dir.isEmpty { return detect("mlx_lm.generate") }
        let path = "\(dir)/mlx_lm.generate"
        return FileManager.default.fileExists(atPath: path) ? path : detect("mlx_lm.generate")
    }
}
