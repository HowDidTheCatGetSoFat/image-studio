import AppKit
import SwiftUI

/// AI-assist controls for the FIBO structured editor. "Inspire from image" turns
/// a reference image into a full FIBO JSON prompt via the FIBO-VLM; "Refine…"
/// applies plain-language edits to the current prompt. Both shell out to the
/// FIBO-VLM helper CLIs (`mflux-inspire-fibo` / `mflux-refine-fibo`); each run
/// loads the ~8 GB VLM, so progress and a cancel button are shown inline. The row
/// hides itself when the helper CLIs aren't present in the selected mflux install.
struct FiboVLMAssistView: View {
    @Bindable var params: FiboParamsPanelState
    @Environment(AppSettings.self) private var settings

    @State private var task: Task<Void, Never>?
    @State private var status: String?
    @State private var errorText: String?
    @State private var showRefineSheet = false
    @State private var instructions = ""

    private static let imageExtensions: Set<String> = ["png", "jpg", "jpeg", "webp"]

    private var toolsAvailable: Bool {
        !BinaryDetector.mfluxInspireFibo(in: settings.mfluxBinaryDir).isEmpty
    }

    private var isRunning: Bool { task != nil }
    private var hasStructuredContent: Bool { params.structured.toJSON() != nil }

    var body: some View {
        if toolsAvailable {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 8) {
                    Button { inspireFromImage() } label: {
                        Label("Inspire from image…", systemImage: "wand.and.stars")
                    }
                    .controlSize(.small)
                    .disabled(isRunning)
                    .help("Read a reference image and fill the editor with a FIBO prompt")

                    Button { showRefineSheet = true } label: {
                        Label("Refine…", systemImage: "wand.and.rays")
                    }
                    .controlSize(.small)
                    .disabled(isRunning || !hasStructuredContent)
                    .help(hasStructuredContent
                        ? "Rewrite the current prompt from plain-language instructions"
                        : "Fill in the editor first")

                    if isRunning {
                        ProgressView().controlSize(.small)
                        Button("Cancel") { task?.cancel() }.controlSize(.small)
                    }
                    Spacer()
                }

                if let status {
                    Label(status, systemImage: "hourglass")
                        .font(.caption2).foregroundStyle(.secondary)
                }
                if let errorText {
                    Text(errorText).font(.caption2).foregroundStyle(.red).lineLimit(3)
                }
            }
            .sheet(isPresented: $showRefineSheet) { refineSheet }
        }
    }

    // MARK: - Refine sheet

    private var refineSheet: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Refine prompt").font(.headline)
            Text("Describe the change in plain language. The FIBO-VLM rewrites the "
                + "structured prompt, keeping the rest intact.")
                .font(.caption).foregroundStyle(.secondary)
            TextEditor(text: $instructions)
                .font(.body)
                .frame(minHeight: 90)
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(.quaternary))
            HStack {
                Text("e.g. \u{201C}make the candle bright red, add a lit flame\u{201D}")
                    .font(.caption2).foregroundStyle(.tertiary)
                Spacer()
                Button("Cancel") { showRefineSheet = false }
                Button("Refine") {
                    showRefineSheet = false
                    refine()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(instructions.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding()
        .frame(width: 440)
    }

    // MARK: - Actions

    private func inspireFromImage() {
        let panel = NSOpenPanel()
        panel.allowsOtherFileTypes = true
        panel.title = "Select an image to inspire the prompt"
        guard panel.runModal() == .OK, let url = panel.url,
              Self.imageExtensions.contains(url.pathExtension.lowercased()) else { return }

        errorText = nil
        status = "Loading FIBO-VLM and reading the image… (one-time ~8 GB load)"
        let quantize = params.quantize
        let seed = resolvedSeed()
        task = Task {
            defer { task = nil; status = nil }
            do {
                let result = try await FiboVLMRunner.inspire(
                    imagePath: url.path, blend: "", quantize: quantize, seed: seed, settings: settings
                )
                params.structured = result.prompt
                params.useStructured = true
            } catch is CancellationError {
                // User cancelled — leave the editor untouched.
            } catch {
                errorText = error.localizedDescription
            }
        }
    }

    private func refine() {
        guard let json = params.structured.toJSON() else { return }
        let text = instructions
        errorText = nil
        status = "Refining with the FIBO-VLM…"
        let quantize = params.quantize
        let seed = resolvedSeed()
        task = Task {
            defer { task = nil; status = nil }
            do {
                let result = try await FiboVLMRunner.refine(
                    currentJSON: json, instructions: text, quantize: quantize, seed: seed, settings: settings
                )
                params.structured = result.prompt
                params.useStructured = true
                instructions = ""
            } catch is CancellationError {
            } catch {
                errorText = error.localizedDescription
            }
        }
    }

    /// The FIBO-VLM samples, so a fixed form seed keeps assist runs reproducible;
    /// a random form seed (-1) gets a concrete value so a retry can vary.
    private func resolvedSeed() -> Int {
        params.seed >= 0 ? params.seed : Int.random(in: 0 ..< 1_000_000_000)
    }
}
