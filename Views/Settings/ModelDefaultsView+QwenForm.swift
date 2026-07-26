import SwiftUI

// MARK: - Qwen per-model form body
//
// Qwen (Alibaba) is Qwen-Image (txt2img) + Qwen-Image Edit (multi-image edit).
// Both expose steps, guidance, quantize, and canvas. No low-RAM / model-source rows.

extension ModelDefaultsView {
    func qwenFormContent(model: FluxModelVariant) -> some View {
        let d = settings.defaults(for: model)
        return Form {
            Section("Generation") {
                stepsPicker(model: model, current: d.steps)
                guidancePicker(model: model, current: d.guidance)
                quantizePicker(model: model, current: d.quantize)
                lowRamToggle(model: model, current: d.lowRam)
                vaeTileSizePicker(model: model, current: d.vaeTileSize)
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
