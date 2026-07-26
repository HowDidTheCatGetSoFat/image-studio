import SwiftUI

// MARK: - FIBO per-model form body
//
// FIBO (Bria) is JSON-native, with base + distilled Lite variants for text-to-image
// and the RMBG edit variant. It exposes steps, guidance (only for the guided base
// variant), quantize, canvas, the memory escape hatches, and the edit variant's output
// scale and matte output. FIBO Lite runs at guidance 1.0, so its guidance row is
// omitted. FIBO takes no LoRA.

extension ModelDefaultsView {
    func fiboFormContent(model: FluxModelVariant) -> some View {
        let d = settings.defaults(for: model)
        return Form {
            Section("Generation") {
                stepsPicker(model: model, current: d.steps)
                if !model.isFiboLite {
                    guidancePicker(model: model, current: d.guidance)
                }
                quantizePicker(model: model, current: d.quantize)
                lowRamToggle(model: model, current: d.lowRam)
                vaeTileSizePicker(model: model, current: d.vaeTileSize)
            }

            // The edit variants take their output size from the source image (the
            // runner passes no --width/--height), so a canvas override here would be a
            // control that silently does nothing.
            if !model.isFiboEdit {
                Section {
                    widthPicker(model: model, current: d.width)
                    heightPicker(model: model, current: d.height)
                } header: {
                    Text("Canvas")
                } footer: {
                    Text("Falls back to the global default size in Generation if not overridden here.")
                        .font(.caption).foregroundStyle(.tertiary)
                }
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
