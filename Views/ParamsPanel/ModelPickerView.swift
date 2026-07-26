import SwiftUI

struct ModelPickerView: View {
    // MARK: - VRAM / disk estimate

    private struct VRAMEstimate {
        let label: String
        let color: Color
        let diskLabel: String
        let diskColor: Color
        let diskIcon: String
        let onDisk: Bool
        let diskInfoTitle: String
        let diskInfoBody: String
    }

    @Binding var model: FluxModelVariant
    @Binding var customModelRepo: String
    @Binding var customBaseModel: FluxModelVariant
    @Binding var quantize: Int
    @Environment(AppSettings.self) private var settings

    /// Non-nil when an Ideogram 4 model-source override is set in Settings.
    /// The override names a specific repo/path, so the precision selector is inert.
    private var ideogramOverride: String? {
        guard model.isIdeogram4 else { return nil }
        let repo = (settings.ideogram4ModelRepoOverride ?? "").trimmingCharacters(in: .whitespaces)
        return repo.isEmpty ? nil : repo
    }

    /// Appends what a model needs when the selected backend cannot run it. The row
    /// stays selectable so the requirement is discoverable instead of the model
    /// silently vanishing from the list.
    private func menuTitle(_ title: String, _ variant: FluxModelVariant) -> String {
        settings.supports(variant) ? title : "\(title)  (needs mflux-cv)"
    }

    private var infoDescription: String {
        if let repo = ideogramOverride {
            return "Model source is overridden in Settings → Models → Ideogram (\(repo))."
                + " That repo/path is used as-is, so the precision selector is disabled."
                + " Clear the override in Settings to choose FP8 / Q8 / Q4 again."
        }
        if model.isIdeogram4 {
            return "Ideogram 4 ships as FP8 (~28 GB)."
                + " Q8 (~27 GB) and Q4 (~15 GB) load pre-quantized MLX weights from MLXBits"
                + " with no one-time save step."
                + " All variants are gated — accept terms on the model card and set an HF token"
                + " in Settings → Advanced."
        }
        return "Choose your Flux.2 model variant and weight precision."
            + " Q8 recommended — cuts memory roughly in half with minimal quality loss."
            + " Q4 fits smaller Macs but may reduce detail. BF16 is full precision."
    }

    var body: some View {
        // Top header: selectors on the first row, memory/disk estimate pills
        // below them on a second row.
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                // A `Menu` (vs `Picker(.menu)`) renders as a pull-down: it anchors
                // below the button and lists every item from the top. A popup Picker
                // as the control instead aligns the selected row to the button, which
                // pushed the Flux variants off-screen when a model near the list
                // bottom was selected.
                Menu {
                    // Inside it, inline Pickers rather than Buttons that conditionally
                    // carry a checkmark image: AppKit reserves the icon column per
                    // SECTION, so a hand-rolled checkmark indents only the group
                    // holding the selection, and that indent jumps between groups as
                    // the model changes. An inline Picker draws the native selection
                    // mark and keeps every row on the same margin, without turning the
                    // enclosing control back into a popup.
                    Picker("Flux.2", selection: $model) {
                        ForEach(FluxModelVariant.builtIn, id: \.self) { v in
                            Text(menuTitle(v.displayName, v)).tag(v)
                        }
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()

                    Picker("Other models", selection: $model) {
                        Text(menuTitle("Ideogram 4", .ideogram4)).tag(FluxModelVariant.ideogram4)
                        Text(menuTitle("Krea 2 Turbo", .krea2)).tag(FluxModelVariant.krea2)
                        Text(menuTitle("Z-Image Turbo", .zimageTurbo)).tag(FluxModelVariant.zimageTurbo)
                        Text(menuTitle("Z-Image", .zimage)).tag(FluxModelVariant.zimage)
                        Text(menuTitle("Mage Flow Turbo", .mageFlowTurbo)).tag(FluxModelVariant.mageFlowTurbo)
                        Text(menuTitle("Mage Flow", .mageFlow)).tag(FluxModelVariant.mageFlow)
                        Text(menuTitle("Mage Flow Base", .mageFlowBase)).tag(FluxModelVariant.mageFlowBase)
                        Text(menuTitle("Mage Flow Edit Turbo", .mageFlowEditTurbo)).tag(FluxModelVariant.mageFlowEditTurbo)
                        Text(menuTitle("Mage Flow Edit", .mageFlowEdit)).tag(FluxModelVariant.mageFlowEdit)
                        Text(menuTitle("Mage Flow Edit Base", .mageFlowEditBase)).tag(FluxModelVariant.mageFlowEditBase)
                        Text(menuTitle("Qwen-Image", .qwenImage)).tag(FluxModelVariant.qwenImage)
                        Text(menuTitle("Qwen-Image Edit", .qwenImageEdit)).tag(FluxModelVariant.qwenImageEdit)
                        Text(menuTitle("FIBO", .fibo)).tag(FluxModelVariant.fibo)
                        Text(menuTitle("FIBO Lite", .fiboLite)).tag(FluxModelVariant.fiboLite)
                        // FIBO Edit (the general editor) is intentionally not offered —
                        // see FluxModelVariant.fiboEdit for why.
                        Text(menuTitle("FIBO Edit RMBG", .fiboEditRMBG)).tag(FluxModelVariant.fiboEditRMBG)
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()

                    Picker("Custom", selection: $model) {
                        Text(menuTitle("Custom…", .custom)).tag(FluxModelVariant.custom)
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                } label: {
                    Text(modelMenuLabel)
                }
                .menuStyle(.button)
                .fixedSize()
                .accessibilityLabel("Model")
                .accessibilityHint("Selects the model for generation")

                if ideogramOverride != nil {
                    Label("Override", systemImage: "gearshape")
                        .font(.caption)
                        .padding(.horizontal, 8).padding(.vertical, 3)
                        .background(.secondary.opacity(0.12), in: Capsule())
                        .foregroundStyle(.secondary)
                        .accessibilityLabel("Model source overridden in Settings")
                } else if model != .custom {
                    // Pull-down Menu to match the Model selector above (a popup
                    // Picker would align the selected row to the button instead).
                    Menu {
                        // Inline Picker for the same reason as the model menu above:
                        // a hand-rolled checkmark image indents the section it lives in.
                        Picker("Precision", selection: $quantize) {
                            Text(model.baseWeightLabel).tag(0)
                            Text("Q8").tag(8)
                            Text("Q4").tag(4)
                        }
                        .pickerStyle(.inline)
                        .labelsHidden()
                    } label: {
                        Text(precisionMenuLabel)
                    }
                    .menuStyle(.button)
                    .fixedSize()
                    .accessibilityLabel("Quantization")
                    .accessibilityHint("Controls weight precision. Q8 halves memory use, Q4 quarters it")
                }

                if ideogramOverride == nil, model != .custom,
                   model.isOnDisk(quantize: quantize, savedIn: settings.effectiveMfluxCacheDir) {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                        .font(.caption)
                        .accessibilityLabel("Model weights cached on disk")
                }

                InfoButton(title: "Model & Precision", description: infoDescription)

                if model == .custom {
                    customModelFields
                }
            }

            if let estimate = vramEstimate {
                HStack(spacing: 8) {
                    estimatePills(estimate)
                }
            }
        }
    }

    // MARK: - Model menu

    /// Label shown on the closed Model menu button.
    private var modelMenuLabel: String {
        switch model {
        case .custom: "Custom…"
        default: model.displayName
        }
    }

    /// Label shown on the closed Precision menu button.
    private var precisionMenuLabel: String {
        switch quantize {
        case 8: "Q8"
        case 4: "Q4"
        default: model.baseWeightLabel
        }
    }

    // MARK: - Custom model fields (inline)

    private var customModelFields: some View {
        HStack(spacing: 6) {
            TextField("org/repo or /path/to/model", text: $customModelRepo)
                .textFieldStyle(.roundedBorder)
                .font(.caption)
                .frame(width: 220)
                .accessibilityLabel("Custom model repo or path")
            Text("Base:")
                .font(.caption2)
                .foregroundStyle(.secondary)
            Picker("Base model", selection: $customBaseModel) {
                ForEach(FluxModelVariant.builtIn, id: \.self) { v in
                    Text(v.displayName).tag(v)
                }
            }
            .labelsHidden()
            .fixedSize()
            .font(.caption)
            .accessibilityLabel("Base model for custom repo")
            .accessibilityHint("Tells mflux which Flux architecture to use when loading the model")
            InfoButton(
                title: "Custom Model",
                description: "Enter a HuggingFace repo ID (e.g. org/my-fine-tune) or an"
                    + " absolute local path to a directory containing MLX-format weights."
                    + " Must be compatible with Flux.2 Klein architecture."
                    + " Base model is passed as --base-model (most fine-tunes use Klein 9B)."
            )
        }
    }

    private var vramEstimate: VRAMEstimate? {
        // A Settings override names an arbitrary repo/path of unknown size — no estimate.
        guard model != .custom, ideogramOverride == nil else { return nil }
        let gb = model.approximateSizeGB(quantize: quantize)
        guard gb > 0 else { return nil }
        let label = "≈\(String(format: "%.0f", gb)) GB RAM"
        // Color relative to this machine's physical memory, not fixed GB cutoffs:
        // green with comfortable headroom for activations + OS, yellow when tight,
        // orange when it likely won't fit, red when it almost certainly won't.
        let totalRAMGB = Double(ProcessInfo.processInfo.physicalMemory) / 1_073_741_824
        let ramFraction = totalRAMGB > 0 ? gb / totalRAMGB : 1.0
        let color: Color = switch ramFraction {
        case ..<0.6: .green
        case ..<0.8: .yellow
        case ..<0.9: .orange
        default: .red
        }
        let onDisk = model.isOnDisk(quantize: quantize, savedIn: settings.effectiveMfluxCacheDir)
        let quantizesInMemory = onDisk
            && model.quantizesInMemory(quantize: quantize, savedIn: settings.effectiveMfluxCacheDir)
        let quantName = quantize == 0 ? model.baseWeightLabel : "Q\(quantize)"
        // The disk pill signals load state: green "cached" when an already-quantized
        // copy loads straight off disk; yellow "in memory" when the weights are
        // downloaded but this precision is quantized on load (slower first start);
        // neutral "download" when not present. Size warnings live on the RAM pill only.
        let diskLabel: String
        let diskColor: Color
        let diskIcon: String
        if !onDisk {
            diskLabel = "≈\(String(format: "%.0f", gb)) GB to download"
            diskColor = .secondary
            diskIcon = "arrow.down.circle"
        } else if quantizesInMemory {
            diskLabel = "\(quantName) in memory"
            diskColor = .yellow
            diskIcon = "memorychip"
        } else {
            diskLabel = "≈\(String(format: "%.0f", gb)) GB cached"
            diskColor = .green
            diskIcon = "internaldrive"
        }
        let qualityNote = switch quantize {
        case 0: "Full precision. Highest quality, largest footprint. Best on 64 GB Macs."
        case 8: "~50% smaller than BF16 with minimal quality loss. Recommended for most users."
        case 4: "~75% smaller than BF16. Some quality loss but fits Macs with less RAM."
        default: ""
        }
        let diskInfoTitle = "\(model.displayName) \(quantName)"
        let diskInfoBody = quantizesInMemory
            ? "Weights are downloaded, but \(quantName) is quantized in memory on load "
                + "(slower first start; no quantized copy is saved to disk). \(qualityNote)"
            : "\(quantName) weights cached locally (~\(Int(gb)) GB). \(qualityNote)"
        return VRAMEstimate(
            label: label, color: color,
            diskLabel: diskLabel, diskColor: diskColor, diskIcon: diskIcon,
            onDisk: onDisk,
            diskInfoTitle: diskInfoTitle, diskInfoBody: diskInfoBody
        )
    }

    /// A menu row that selects `value` and shows a checkmark when active.

    /// A precision menu row that selects `value` and shows a checkmark when active.

    // MARK: - Estimate pills (inline, beside the selector)

    @ViewBuilder
    private func estimatePills(_ estimate: VRAMEstimate) -> some View {
        Label(estimate.label, systemImage: "memorychip")
            .font(.caption2)
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
            .foregroundStyle(estimate.color)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(estimate.color.opacity(0.12), in: Capsule())
        Label(estimate.diskLabel, systemImage: estimate.diskIcon)
            .font(.caption2)
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
            .foregroundStyle(estimate.diskColor)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(estimate.diskColor.opacity(0.12), in: Capsule())
        if estimate.onDisk, let diskURL = model.onDiskURL(quantize: quantize) {
            InfoButton(
                title: estimate.diskInfoTitle,
                description: estimate.diskInfoBody,
                actionLabel: "Reveal in Finder"
            ) { NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: diskURL.path) }
        }
    }
}
