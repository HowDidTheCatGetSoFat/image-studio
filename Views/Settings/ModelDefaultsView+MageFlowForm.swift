import SwiftUI

// MARK: - Mage Flow per-model form body
//
// Mage Flow (Microsoft) is text-to-image with base / RL / distilled Turbo variants.
// It exposes steps, guidance (shown only for the guided base/RL variants), quantize,
// and canvas. The distilled Turbo variant runs at guidance 1.0, so its guidance row
// is omitted. Mage Flow takes no LoRA and no img2img, so those rows are absent.

extension ModelDefaultsView {
    func mageFlowFormContent(model: FluxModelVariant) -> some View {
        let d = settings.defaults(for: model)
        return Form {
            Section("Generation") {
                stepsPicker(model: model, current: d.steps)
                if !model.isMageFlowTurbo {
                    guidancePicker(model: model, current: d.guidance)
                }
                quantizePicker(model: model, current: d.quantize)
                lowRamToggle(model: model, current: d.lowRam)
            }

            Section {
                widthPicker(model: model, current: d.width)
                heightPicker(model: model, current: d.height)
            } header: {
                Text("Canvas")
            } footer: {
                Text("Falls back to the global default size in Generation if not overridden here.")
                    .font(.caption).foregroundStyle(.tertiary)
            }

            Section {
                Button("Reset to Defaults", role: .destructive) {
                    settings.updateDefaults(ModelDefaults(), for: model)
                }
                .foregroundStyle(.red)
                .accessibilityLabel("Reset \(model.displayName) to built-in defaults")
            }
        }
        .formStyle(.grouped)
        .id(model)
    }
}
