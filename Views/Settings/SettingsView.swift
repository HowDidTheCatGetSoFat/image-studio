import SwiftUI

extension Notification.Name {
    static let openSettingsAdvancedTab = Notification.Name("MLXBitsImageStudio.openSettingsAdvancedTab")
}

struct SettingsView: View {
    private enum SetupPhase { case idle, installing, failed(String) }

    enum SettingsTab: String, CaseIterable, Identifiable {
        case generation = "Generation"
        case models = "Models"
        case loras = "LoRAs"
        case advanced = "Advanced"
        var id: String {
            rawValue
        }
    }

    private enum LoraTabMode: String, CaseIterable, Identifiable {
        case library = "Library"
        case stacks = "Stacks"
        var id: String {
            rawValue
        }
    }

    @Environment(AppSettings.self) private var settings
    @Environment(GalleryStore.self) private var gallery
    @Environment(MfluxDriverController.self) private var driverController
    @State private var selectedTab: SettingsTab = .generation
    @State private var showingOutputDirPrompt: Bool = false
    @State private var mfluxSetupPhase: SetupPhase = .idle
    /// Which distribution the last install attempt was for, so Retry repeats that
    /// choice instead of quietly substituting another one.
    @State private var mfluxSetupDistribution: MfluxInstaller.Distribution = .fork
    @State private var loraFamily: ModelFamily = .flux
    @State private var loraTabMode: LoraTabMode = .library
    @State private var hfTokenDraft: String = ""

    var body: some View {
        TabView(selection: $selectedTab) {
            generationTab
                .tabItem { Label("Generation", systemImage: "wand.and.stars") }
                .tag(SettingsTab.generation)

            ModelDefaultsView()
                .environment(settings)
                .tabItem { Label("Models", systemImage: "cpu") }
                .tag(SettingsTab.models)

            lorasTab
                .tabItem { Label("LoRAs", systemImage: "square.stack.3d.up") }
                .tag(SettingsTab.loras)

            advancedTab
                .tabItem { Label("Advanced", systemImage: "gearshape") }
                .tag(SettingsTab.advanced)
        }
        .frame(width: 560, height: 460)
        .onExitCommand { NSApp.keyWindow?.performClose(nil) }
        .onReceive(NotificationCenter.default.publisher(for: .openSettingsAdvancedTab)) { _ in
            selectedTab = .advanced
        }
        .sheet(isPresented: $showingOutputDirPrompt) {
            OutputDirectoryPromptView(isPresented: $showingOutputDirPrompt)
                .environment(settings)
        }
        .alert("Could not save settings", isPresented: Binding(
            get: { settings.saveError != nil },
            set: { if !$0 { settings.saveError = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(settings.saveError ?? "")
        }
    }

    // MARK: - Generation

    private var generationTab: some View {
        @Bindable var s = settings
        let mfluxMissing = BinaryDetector.mfluxGenerateFlux2(in: s.mfluxBinaryDir).isEmpty
        return VStack(spacing: 0) {
            if mfluxMissing {
                mfluxSetupBanner
                    .padding(.horizontal, 16)
                    .padding(.top, 12)
                    .padding(.bottom, 4)
            }
            Form {
                Section {
                    Picker("Default model", selection: $s.defaultModel) {
                        ForEach(FluxModelVariant.allModels, id: \.self) { v in
                            Text(v.displayName).tag(v)
                        }
                    }
                    .pickerStyle(.menu)
                    Text("Steps, guidance, quantize, low RAM, and canvas size are configured per-model in the Models tab.")
                        .font(.caption).foregroundStyle(.tertiary)
                } header: {
                    Text("Model")
                }

                Section {
                    LabeledContent("Batch Size Shortcut") {
                        HStack(spacing: 8) {
                            Picker("", selection: $s.batchShortcutPreset) {
                                Text("3").tag(3)
                                Text("5").tag(5)
                                Text("10").tag(10)
                                Text("Custom").tag(0)
                            }
                            .pickerStyle(.segmented)
                            .fixedSize()
                            if s.batchShortcutPreset == 0 {
                                TextField("", value: $s.batchShortcutCustomCount, format: .number)
                                    .textFieldStyle(.roundedBorder)
                                    .frame(width: 56)
                                    .onChange(of: s.batchShortcutCustomCount) { _, v in
                                        s.batchShortcutCustomCount = max(2, min(100, v))
                                    }
                            }
                        }
                    }
                    Text("⌘⌥↵ generates this many images at once.")
                        .font(.caption).foregroundStyle(.secondary)
                } header: {
                    Text("Iteration")
                }

                Section {
                    HStack {
                        TextField("Output folder", text: $s.outputDir)
                            .textFieldStyle(.roundedBorder)
                        Button("Browse…") { browseOutputDir() }
                        Button {
                            showingOutputDirPrompt = true
                        } label: {
                            Image(systemName: "info.circle")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                        .help("Avoid ~/Pictures and ~/Documents if you don't want iCloud to sync generated images")
                    }
                    if s.outputDir.isEmpty {
                        Label("No output folder set — images won't be saved.", systemImage: "exclamationmark.triangle.fill")
                            .font(.caption).foregroundStyle(.orange)
                    }
                    LabeledContent("Default group") {
                        FolderComboBox(
                            text: $s.defaultBoard,
                            options: gallery.boards.filter { $0 != "Default" },
                            placeholder: "Default"
                        )
                    }
                } header: {
                    Text("Output")
                } footer: {
                    Text("Tip: choose a folder outside ~/Pictures and ~/Documents to avoid automatic iCloud sync of generated images.")
                        .font(.caption).foregroundStyle(.tertiary)
                }
            }
            .formStyle(.grouped)
        }
    }

    private var mfluxSetupBanner: some View {
        HStack(spacing: 12) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
                .font(.title3)
            VStack(alignment: .leading, spacing: 2) {
                Text("mflux not found")
                    .font(.callout.weight(.medium))
                Text("mflux is required to run generations.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            switch mfluxSetupPhase {
            case .idle:
                Menu {
                    ForEach(MfluxInstaller.Distribution.allCases) { dist in
                        Button(dist.displayName) { Task { await installMflux(dist) } }
                    }
                } label: {
                    Text("Install Automatically")
                }
                .menuStyle(.button)
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .fixedSize()

            case .installing:
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text("Installing…").font(.caption).foregroundStyle(.secondary)
                }

            case let .failed(msg):
                HStack(spacing: 8) {
                    Text(msg).font(.caption).foregroundStyle(.red).lineLimit(2)
                    Button("Retry") { Task { await installMflux(mfluxSetupDistribution) } }
                        .buttonStyle(.bordered).controlSize(.small)
                }
            }
        }
        .padding(12)
        .background(Color.orange.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.orange.opacity(0.25), lineWidth: 1))
    }

    // MARK: - LoRAs

    private var lorasTab: some View {
        VStack(alignment: .leading, spacing: 8) {
            Picker("", selection: $loraTabMode) {
                ForEach(LoraTabMode.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            Picker("", selection: $loraFamily) {
                ForEach(ModelFamily.generative, id: \.self) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            switch loraTabMode {
            case .library:
                LoraLibraryEditorView(family: loraFamily)
            case .stacks:
                LoraStacksEditorView(family: loraFamily)
            }
        }
        // Pin the controls to the top; without a greedy child (e.g. the empty
        // Stacks state) the VStack would otherwise float to the vertical center.
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding()
    }

    // MARK: - Advanced

    /// What the selected install can run, so the difference between published mflux
    /// and the mflux-cv fork is visible here instead of surfacing as a "binary not
    /// found" once a job is already queued.
    @ViewBuilder
    private func backendCapabilities(_ s: AppSettings) -> some View {
        if s.backend != nil {
            let families: [(String, FluxModelVariant)] = [
                ("FLUX.2", .flux2Klein9B), ("Ideogram 4", .ideogram4), ("Krea 2", .krea2),
                ("Z-Image", .zimageTurbo), ("Mage Flow", .mageFlowTurbo),
                ("Qwen", .qwenImage), ("Qwen Edit", .qwenImageEdit), ("FIBO", .fibo),
                ("FIBO Edit", .fiboEditRMBG),
            ]
            // Reported per CLI, never inferred from the distribution name: an install
            // can ship some of the extra families and not others (an older fork build,
            // or a patched upstream one), so "it is the fork" says nothing reliable
            // about what is actually runnable.
            let missing = families.filter { !s.supports($0.1) }.map(\.0)
            HStack(spacing: 6) {
                Image(systemName: missing.isEmpty ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                    .foregroundStyle(missing.isEmpty ? .green : .orange)
                Text(missing.isEmpty
                    ? "Every family this app supports is available."
                    : "Unavailable here: \(missing.joined(separator: ", "))")
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if !missing.isEmpty {
                Text("Those need CLIs this install does not ship — the mflux-cv fork provides them. "
                    + "They stay listed in the model menu, marked with what they need.")
                    .font(.caption2).foregroundStyle(.tertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        } else {
            HStack(spacing: 6) {
                Image(systemName: "xmark.circle.fill").foregroundStyle(.red)
                Text("No mflux install found in this directory.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }


    private var advancedTab: some View {
        @Bindable var s = settings
        return Form {
            Section("mflux Backend") {
                let found = s.availableBackends
                if !found.isEmpty {
                    Picker("Install", selection: $s.mfluxBinaryDir) {
                        ForEach(found) { backend in
                            Text(backend.displayName).tag(backend.binaryDir)
                        }
                        // Keeps a hand-picked directory selectable even when it is not
                        // one of the discovered ones.
                        if !found.contains(where: { $0.binaryDir == s.mfluxBinaryDir }) {
                            Text(s.mfluxBinaryDir.isEmpty ? "Not set" : s.mfluxBinaryDir)
                                .tag(s.mfluxBinaryDir)
                        }
                    }
                    .pickerStyle(.menu)
                }
                HStack {
                    TextField("Binary directory", text: $s.mfluxBinaryDir)
                        .textFieldStyle(.roundedBorder)
                    Button("Browse…") { browseBinaryDir() }
                }
                backendCapabilities(s)
                // Provisioning either distribution into its own app-owned venv means
                // both can sit installed at once and switching is just a pick above.
                ForEach(MfluxInstaller.Distribution.allCases) { dist in
                    HStack(spacing: 8) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(dist.displayName).font(.caption)
                            Text(dist.summary).font(.caption2).foregroundStyle(.tertiary)
                        }
                        Spacer()
                        if MfluxInstaller.isInstalled(dist) {
                            let dir = MfluxInstaller.binaryDir(for: dist)
                            if s.mfluxBinaryDir == dir {
                                Text("in use").font(.caption2).foregroundStyle(.secondary)
                            } else {
                                Button("Use") { s.mfluxBinaryDir = dir }
                                    .controlSize(.small)
                            }
                        } else {
                            Button("Install") { Task { await installMflux(dist) } }
                                .controlSize(.small)
                        }
                    }
                }
            }

            if s.hasKrea2Controlnet {
                Section("Krea 2 Depth ControlNet") {
                    HStack {
                        TextField("Depth checkpoint (.safetensors)", text: $s.krea2DepthControlnetPath)
                            .textFieldStyle(.roundedBorder)
                        Button("Browse…") { browseKrea2DepthCheckpoint() }
                    }
                    HStack {
                        let path = s.krea2DepthControlnetPath
                        let exists = !path.isEmpty && FileManager.default.fileExists(atPath: path)
                        Image(systemName: exists ? "checkmark.circle.fill" : "xmark.circle.fill")
                            .foregroundStyle(exists ? .green : .red)
                        Text(path.isEmpty ? "Required for Krea 2 depth ControlNet" : path)
                            .font(.caption).foregroundStyle(.secondary)
                            .lineLimit(1).truncationMode(.middle)
                    }
                }
            }

            Section("HuggingFace") {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        SecureField("Paste token here…", text: $hfTokenDraft)
                            .textFieldStyle(.roundedBorder)
                            .onSubmit { settings.hfToken = hfTokenDraft }
                            .onChange(of: hfTokenDraft) { _, v in if !v.isEmpty { settings.hfToken = v } }
                        if !settings.hfToken.isEmpty {
                            Button("Clear") {
                                hfTokenDraft = ""
                                settings.hfToken = ""
                            }
                            .buttonStyle(.borderless)
                            .foregroundStyle(.secondary)
                        }
                    }
                    HStack(spacing: 3) {
                        Text("Required for gated and private models (e.g. Flux.1 Pro). Stored in the system Keychain. Create one at")
                            .font(.caption).foregroundStyle(.secondary)
                        if let tokenURL = URL(string: "https://huggingface.co/settings/tokens") {
                            Link("huggingface.co/settings/tokens", destination: tokenURL)
                                .font(.caption)
                        }
                    }
                    .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.vertical, 2)
                .onAppear { hfTokenDraft = settings.hfToken }

                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        TextField("", text: $s.hfHome)
                            .textFieldStyle(.roundedBorder)
                        Button("Browse…") { browseHFHome() }
                    }
                    Text("Where HuggingFace caches downloaded model files. Default: ~/.cache/huggingface")
                        .font(.caption).foregroundStyle(.secondary)
                }
                .padding(.vertical, 2)

                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        TextField("", text: $s.mfluxCacheDir)
                            .textFieldStyle(.roundedBorder)
                        Button("Browse…") { browseMfluxCacheDir() }
                    }
                    Text("Where mflux stores converted weight files. Default: ~/Library/Caches/mflux")
                        .font(.caption).foregroundStyle(.secondary)
                }
                .padding(.vertical, 2)

                Toggle("Offline mode (HF_HUB_OFFLINE=1)", isOn: $s.hfOffline)
            }

            Section {
                LabeledContent("Metal cache limit") {
                    HStack(spacing: 4) {
                        TextField("0", value: $s.mlxCacheLimitGB, format: .number)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 60)
                            .multilineTextAlignment(.trailing)
                        Text("GB")
                            .foregroundStyle(.secondary)
                    }
                }
            } header: {
                Text("MLX")
            } footer: {
                Text(
                    "Limits how much GPU memory MLX keeps in its buffer pool between operations. " +
                        "0 = unlimited (default). Set to 4–8 GB if other apps are competing for memory."
                )
                .font(.caption).foregroundStyle(.tertiary)
            }

            PromptLLMSettingsView()

            Section {
                Toggle("Keep model warm between generations", isOn: $s.keepModelWarm)
                    .onChange(of: s.keepModelWarm) { _, enabled in
                        // Re-arm a driver that failed earlier (e.g. after the
                        // user fixed the binary directory).
                        if enabled { driverController.resetAvailability() }
                    }
                if s.keepModelWarm {
                    LabeledContent("Evict after idle") {
                        HStack(spacing: 4) {
                            TextField("10", value: $s.warmIdleMinutes, format: .number)
                                .textFieldStyle(.roundedBorder)
                                .frame(width: 60)
                                .multilineTextAlignment(.trailing)
                            Text("min")
                                .foregroundStyle(.secondary)
                        }
                    }
                    Picker("Text encoder", selection: $s.warmTextEncoderPolicy) {
                        ForEach(WarmTextEncoderPolicy.allCases, id: \.self) { policy in
                            Text(policy.displayName).tag(policy)
                        }
                    }
                    // Stated rather than silently differing: several families keep the
                    // text encoder resident regardless, because the warm driver has no
                    // path to reload one it dropped, so evicting it would break the next
                    // warm run. The same job frees it on the command-line path, which is
                    // what Low RAM selects.
                    Text("Z-Image, Mage Flow, Qwen, FIBO and Ideogram 4 keep their text encoder "
                        + "resident whatever this says — the driver cannot reload one it drops. "
                        + "Turn on Low RAM for that model to run through the command line, which "
                        + "frees it.")
                        .font(.caption2).foregroundStyle(.tertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } header: {
                Text("Keep Model Warm")
            } footer: {
                Text(warmModelFooter)
                    .font(.caption).foregroundStyle(.tertiary)
            }

            Section("UI") {
                HStack {
                    Text("Log font size")
                    Slider(value: $s.logFontSize, in: 10 ... 18)
                        .onChange(of: s.logFontSize) { _, v in s.logFontSize = round(v) }
                    Text("\(Int(s.logFontSize))pt").monospacedDigit().frame(width: 35)
                }
            }
        }
        .formStyle(.grouped)
    }

    /// Footer for the Keep Model Warm section, with a memory warning on
    /// smaller Macs (per the warm-driver plan: caution at ≤32 GB).
    private var warmModelFooter: String {
        var text = "Runs generations (Flux, Krea 2, Ideogram 4) in a persistent driver so the model "
            + "stays loaded between jobs — back-to-back generations skip the model load. Edit-mode, "
            + "low-RAM, and custom-model jobs still use the one-shot CLI. 0 min = never evict on idle."
        let physicalGB = Double(ProcessInfo.processInfo.physicalMemory) / 1_073_741_824
        if physicalGB <= 33 {
            text += String(
                format: " ⚠️ This Mac has %.0f GB unified memory — a warm 9B model leaves "
                    + "little headroom for other apps.",
                physicalGB
            )
        }
        return text
    }

    // MARK: - Helpers

    @MainActor
    private func installMflux(_ distribution: MfluxInstaller.Distribution) async {
        mfluxSetupDistribution = distribution
        mfluxSetupPhase = .installing
        do {
            settings.mfluxBinaryDir = try await MfluxInstaller.install(distribution)
            mfluxSetupPhase = .idle
        } catch {
            mfluxSetupPhase = .failed(error.localizedDescription)
        }
    }

    private func browseOutputDir() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.title = "Choose Output Directory"
        if panel.runModal() == .OK, let url = panel.url {
            settings.outputDir = url.path
        }
    }

    private func browseBinaryDir() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.title = "Choose mflux Binary Directory"
        if panel.runModal() == .OK, let url = panel.url {
            settings.mfluxBinaryDir = url.path
        }
    }

    private func browseKrea2DepthCheckpoint() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.allowsOtherFileTypes = true
        panel.title = "Choose Krea 2 Depth Checkpoint (.safetensors)"
        if panel.runModal() == .OK, let url = panel.url {
            settings.krea2DepthControlnetPath = url.path
        }
    }

    private func browseHFHome() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.title = "Choose HuggingFace Cache Directory"
        if panel.runModal() == .OK, let url = panel.url {
            settings.hfHome = url.path
        }
    }

    private func browseMfluxCacheDir() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.title = "Choose mflux Cache Directory"
        if panel.runModal() == .OK, let url = panel.url {
            settings.mfluxCacheDir = url.path
        }
    }
}
