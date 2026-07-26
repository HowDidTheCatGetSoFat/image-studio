import SwiftUI

/// Reusable ControlNet stack editor. Renders a list of control entries (each a
/// type + hint image + per-control strength) plus one global strength multiplier.
/// Parameterized so both families can share it:
///
/// - Z-Image (union): `supportedTypes = [.canny, .depth, .mlsd, .hed, .pose]`,
///   `maxControls = 4`, a true stack — each entry maps to one repeatable
///   `--control type:path:strength`, the global slider to `--controlnet-strength`.
/// - Krea 2 (depth only): `supportedTypes = [.depth]`, `maxControls = 1` — the
///   panel collapses to a single hint well + the global (depth) strength slider,
///   since the depth CLI has no per-control strength.
struct ControlStackPanel: View {
    @Binding var controls: [ControlEntry]
    @Binding var globalStrength: Double
    var supportedTypes: [ControlType] = ControlType.allCases
    var maxControls: Int = 4
    var globalStrengthLabel: String = "ControlNet strength"

    /// The Krea 2 case: a single depth control with no per-row type/strength UI.
    private var isCollapsedDepth: Bool {
        maxControls == 1 && supportedTypes == [.depth]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if isCollapsedDepth {
                HintImageWell(path: singleDepthPath, placeholder: "Choose Depth Source…")
            } else {
                stackedRows
                addButton
            }
            globalStrengthRow
        }
    }

    // MARK: - Stacked (Z-Image union)

    private var stackedRows: some View {
        VStack(spacing: 10) {
            ForEach($controls) { $control in
                ControlRowView(
                    control: $control,
                    supportedTypes: supportedTypes,
                    onDelete: { controls.removeAll { $0.id == control.id } }
                )
            }
        }
    }

    private var addButton: some View {
        Button { addControl() } label: {
            HStack(spacing: 4) {
                Image(systemName: "plus")
                Text("Add control")
            }
            .font(.caption)
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
        .disabled(controls.count >= maxControls)
        .help(controls.count >= maxControls
            ? "Up to \(maxControls) controls"
            : "Add another control layer")
    }

    private func addControl() {
        guard controls.count < maxControls else { return }
        let type = supportedTypes.first ?? .depth
        controls.append(ControlEntry(type: type, hintImagePath: "", strength: 1.0))
    }

    // MARK: - Global strength

    private var globalStrengthRow: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 3) {
                Text(globalStrengthLabel)
                    .font(.caption2).fontWeight(.medium).foregroundStyle(.secondary)
                InfoButton(
                    title: globalStrengthLabel,
                    description: "Global multiplier applied to the control(s). Lower = the "
                        + "control guides less and the prompt has more freedom. Z-Image defaults "
                        + "to 0.4; Krea 2 depth defaults to 1.0."
                )
            }
            HStack(spacing: 6) {
                Slider(value: $globalStrength, in: 0 ... 1)
                    .accessibilityLabel(globalStrengthLabel)
                    .accessibilityValue(String(format: "%.2f", globalStrength))
                Text(String(format: "%.2f", globalStrength))
                    .font(.caption2).monospacedDigit().frame(width: 34)
            }
        }
    }

    // MARK: - Collapsed depth binding

    /// Maps the single depth control's hint path in/out of `controls`, creating
    /// or clearing the lone entry so the Krea 2 panel never shows an empty row.
    private var singleDepthPath: Binding<String> {
        Binding(
            get: { controls.first?.hintImagePath ?? "" },
            set: { newValue in
                if newValue.isEmpty {
                    controls.removeAll()
                } else if controls.isEmpty {
                    controls = [ControlEntry(type: .depth, hintImagePath: newValue, strength: 1.0)]
                } else {
                    controls[0].type = .depth
                    controls[0].hintImagePath = newValue
                }
            }
        )
    }
}

/// One row of the union stack: type picker, hint image, per-control strength, remove.
private struct ControlRowView: View {
    @Binding var control: ControlEntry
    var supportedTypes: [ControlType]
    let onDelete: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                if supportedTypes.count > 1 {
                    Picker("", selection: $control.type) {
                        ForEach(supportedTypes, id: \.self) { t in
                            Label(t.displayName, systemImage: t.systemImage).tag(t)
                        }
                    }
                    .labelsHidden()
                    .frame(maxWidth: 150)
                } else {
                    Label(control.type.displayName, systemImage: control.type.systemImage)
                        .font(.caption)
                }
                Spacer()
                Button { onDelete() } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.red)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Remove control")
            }

            HintImageWell(path: $control.hintImagePath, placeholder: "Choose Control Image…")

            HStack(spacing: 6) {
                Text("Strength").font(.caption2).foregroundStyle(.secondary)
                Slider(value: $control.strength, in: 0 ... 2)
                    .accessibilityLabel("Per-control strength")
                    .accessibilityValue(String(format: "%.2f", control.strength))
                Text(String(format: "%.2f", control.strength))
                    .font(.caption2).monospacedDigit().frame(width: 34)
            }
        }
        .padding(8)
        .background(.fill.secondary, in: RoundedRectangle(cornerRadius: 8))
    }
}
