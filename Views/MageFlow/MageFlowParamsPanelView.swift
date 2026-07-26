import AppKit
import SwiftUI

/// Mage Flow submission form: prompt (+ negative prompt on the guided variants),
/// dimensions, steps, seed/batch, and output folder. The distilled Turbo variant
/// runs at guidance 1.0 (no guidance slider, no negative prompt); the RL and base
/// variants add classifier-free guidance and a negative prompt. Mage Flow takes no
/// LoRA adapters.
struct MageFlowParamsPanelView: View {
    @Bindable var params: MageFlowParamsPanelState
    @Environment(AppSettings.self) private var settings
    @Environment(GalleryStore.self) private var gallery
    @Environment(TimingStore.self) private var timing

    /// Learned-time estimate for the current Mage Flow configuration.
    private var estimate: TimingStore.Estimate? {
        timing.estimate(
            model: params.variant.rawValue,
            quantize: params.quantize, lowRam: false,
            steps: params.steps,
            megapixels: Double(params.width * params.height) / 1_000_000
        )
    }

    var body: some View {
        SectionContainerView(
            title: "Prompt",
            info: params.isTurbo
                ? "Describe what you want to generate. Mage Flow Turbo is distilled and runs "
                + "at guidance 1.0 for fast, few-step generation.\n\n"
                + "Wildcards: {red|black|white} makes Generate run one job per option "
                + "(up to 10), in order. Smaller groups cycle; a batch count overrides."
                : "Describe what you want to generate. This Mage Flow variant uses classifier-free "
                + "guidance; add a negative prompt to steer away from elements.\n\n"
                + "Wildcards: {red|black|white} makes Generate run one job per option "
                + "(up to 10), in order. Smaller groups cycle; a batch count overrides."
        ) {
            GrowingPromptField(
                text: $params.prompt,
                placeholder: "Describe your image…",
                label: "Prompt",
                hint: "Describe the image you want to generate",
                tokenSoftCap: params.variant.promptTokenSoftCap
            )
            if !params.isTurbo {
                GrowingPromptField(
                    text: $params.negativePrompt,
                    placeholder: "Negative prompt (optional)…",
                    label: "Negative prompt",
                    hint: "Describe elements to avoid"
                )
            }
        } accessory: {
            HStack(spacing: 6) {
                ScenarioGeneratorButton { params.prompt = $0 }
                PromptHistoryButton { params.prompt = $0 }
            }
        }

        if params.isEditVariant {
            Divider()
            SectionContainerView(
                title: "Reference Images",
                info: "One or more images the edit conditions on. Order matters: list the "
                    + "primary subject first. Drag rows to reorder. The output is sized from "
                    + "the references, so there is no canvas to pick."
            ) {
                VStack(alignment: .leading, spacing: 10) {
                    ReferenceImagesField(paths: $params.editImagePaths)
                    HStack {
                        Text("Longest edge").font(.caption2).foregroundStyle(.secondary)
                        Spacer()
                        Picker("", selection: Binding(
                            get: { params.maxSize ?? 0 },
                            set: { params.maxSize = $0 == 0 ? nil : $0 }
                        )) {
                            Text("Model default").tag(0)
                            Text("1024 px").tag(1024)
                            Text("1536 px").tag(1536)
                            Text("2048 px").tag(2048)
                        }
                        .pickerStyle(.menu).labelsHidden().frame(width: 150)
                    }
                }
            }
        }

        Divider()

        SectionContainerView(
            title: "Folder",
            info: "Organizes generated images into named subfolders inside your output "
                + "directory. Leave as Default to keep everything in one place."
        ) {
            FolderComboBox(
                text: $params.board,
                options: gallery.boards.filter { $0 != "Default" },
                placeholder: "Default"
            )
            .accessibilityLabel("Output group")
            .accessibilityHint("Subfolder name for organizing generated images")
        }

        Divider()

        // The edit CLI sizes the result from the references (it takes no --width or
        // --height), so a canvas picker there would be a control that does nothing.
        if !params.isEditVariant {
            SectionContainerView(title: nil, info: nil) {
                VStack(alignment: .leading, spacing: 6) {
                    DimensionPickerView(width: $params.width, height: $params.height, constraints: .zimage)
                    GenerationEstimateView(estimate: estimate, width: params.width, height: params.height)
                }
            }
        }

        Divider()

        SectionContainerView(title: nil, info: nil) {
            stepsAndSeedRow
        }

        if !params.isTurbo {
            Divider()
            SectionContainerView(
                title: "Renormalization",
                info: "Rescales the guided velocity per token. This family's own remedy for the "
                    + "over-saturation its guided variants show as guidance climbs, so it is "
                    + "worth turning on before backing the slider off. Turbo runs guidance-free, "
                    + "so it does nothing there."
            ) {
                Toggle(isOn: $params.renormalization) {
                    Text("Rescale guided velocity").font(.caption)
                }
                .toggleStyle(.checkbox)
                .accessibilityLabel("Velocity renormalization")
            }

            Divider()
            SectionContainerView(
                title: "Guidance",
                info: "How closely the model follows your prompt. Higher = stricter adherence "
                    + "but can over-saturate. 5 is typical for Mage Flow. Turbo runs at 1.0."
            ) {
                guidanceRow
            }
        }
    }

    // MARK: - Steps + Seed (one row)

    private var stepsAndSeedRow: some View {
        HStack(alignment: .top, spacing: 12) {
            Spacer(minLength: 0)
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 3) {
                    Text("Steps").font(.caption2).fontWeight(.medium).foregroundStyle(.secondary)
                    InfoButton(
                        title: "Denoising Steps",
                        description: params.isTurbo
                            ? "Mage Flow Turbo is distilled for ~4 steps. More steps add compute "
                            + "with diminishing returns."
                            : "The RL and base Mage Flow variants use more steps — 20–30 is typical."
                    )
                }
                Stepper(value: $params.steps, in: 1 ... 100) {
                    TextField("", value: $params.steps, format: .number)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(.body, design: .monospaced))
                        .multilineTextAlignment(.trailing)
                        .frame(width: 60)
                        .onSubmit { params.steps = max(1, min(100, params.steps)) }
                }
                .accessibilityLabel("Steps")
                .accessibilityValue("\(params.steps)")
            }

            Divider().frame(height: 44)

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 3) {
                    Text("Seed").font(.caption2).fontWeight(.medium).foregroundStyle(.secondary)
                    InfoButton(
                        title: "Random Seed",
                        description: "The same seed + prompt produces the same image every time. "
                            + "Use -1 for a unique result each run."
                    )
                }
                HStack(spacing: 4) {
                    TextField("-1", value: $params.seed, format: .number.grouping(.never))
                        .textFieldStyle(.roundedBorder)
                        .font(.system(.body, design: .monospaced))
                        .frame(width: 100)
                        .accessibilityLabel("Seed")
                        .accessibilityHint("Use -1 for random")
                    Button {
                        params.seed = Int.random(in: 0 ..< 1_000_000_000)
                    } label: {
                        Image(systemName: "dice").font(.caption)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Pick random seed")
                    Button {
                        params.seed = -1
                    } label: {
                        Image(systemName: "arrow.counterclockwise").font(.caption)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Reset to random (-1)")
                }
            }
            Spacer(minLength: 0)
        }
    }

    // MARK: - Guidance (guided variants only)

    private var guidanceRow: some View {
        HStack(spacing: 6) {
            Slider(value: $params.guidance, in: 1.0 ... 15.0, step: 0.5)
                .accessibilityLabel("Guidance")
                .accessibilityValue(String(format: "%.1f", params.guidance))
                .accessibilityHint("Higher = follows prompt more strictly.")
            Text(String(format: "%.1f", params.guidance))
                .font(.system(.caption, design: .monospaced))
                .frame(width: 28)
        }
    }
}
