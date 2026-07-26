import SwiftUI

@main
struct MLXBitsImageStudioApp: App {
    @State private var settings: AppSettings
    @State private var store = JobStore()
    @State private var gallery = GalleryStore()
    @State private var runner: FluxJobRunner
    @State private var driverController: MfluxDriverController
    @State private var ideogram4Store = Ideogram4JobStore()
    @State private var ideogram4Runner = Ideogram4JobRunner()
    @State private var krea2Store = Krea2JobStore()
    @State private var krea2Runner = Krea2JobRunner()
    @State private var zimageStore = ZImageJobStore()
    @State private var zimageRunner = ZImageJobRunner()
    @State private var mageFlowStore = MageFlowJobStore()
    @State private var mageFlowRunner = MageFlowJobRunner()
    @State private var qwenStore = QwenJobStore()
    @State private var qwenRunner = QwenJobRunner()
    @State private var fiboStore = FiboJobStore()
    @State private var fiboRunner = FiboJobRunner()
    @State private var seedVR2Store = SeedVR2JobStore()
    @State private var seedVR2Runner = SeedVR2JobRunner()
    @State private var coordinator = GenerationCoordinator()
    @State private var timing = TimingStore()
    @State private var loraLibrary = LoraLibraryStore()
    @State private var updateChecker = UpdateChecker()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environment(settings)
                .environment(store)
                .environment(gallery)
                .environment(runner)
                .environment(ideogram4Store)
                .environment(ideogram4Runner)
                .environment(krea2Store)
                .environment(krea2Runner)
                .environment(zimageStore)
                .environment(zimageRunner)
                .environment(mageFlowStore)
                .environment(mageFlowRunner)
                .environment(qwenStore)
                .environment(qwenRunner)
                .environment(fiboStore)
                .environment(fiboRunner)
                .environment(seedVR2Store)
                .environment(seedVR2Runner)
                .environment(coordinator)
                .environment(timing)
                .environment(driverController)
                .environment(loraLibrary)
                .environment(updateChecker)
                .frame(minWidth: 900, minHeight: 600)
                // Launch-time update check; drives the toolbar badge when a newer
                // GitHub release exists. Coalesced so multiple windows check once.
                .task { await updateChecker.check() }
        }
        .windowResizability(.contentMinSize)
        .commands {
            CommandGroup(replacing: .newItem) {}
            AboutCommands()
        }

        Window("About \(AppPaths.displayName)", id: AboutCommands.windowID) {
            AboutView()
                .environment(updateChecker)
        }
        .windowResizability(.contentSize)
        .defaultPosition(.center)

        Settings {
            SettingsView()
                .environment(settings)
                .environment(gallery)
                .environment(driverController)
                .environment(loraLibrary)
        }
    }

    init() {
        let settings = AppSettings()
        let driver = MfluxDriverController(settings: settings)
        let runner = FluxJobRunner()
        runner.driver = driver
        _settings = State(initialValue: settings)
        _driverController = State(initialValue: driver)
        _runner = State(initialValue: runner)
        // One shared driver across families — it keeps a single warm model,
        // so cross-family switches evict before loading (see coordinator gate).
        ideogram4Runner.driver = driver
        krea2Runner.driver = driver
        zimageRunner.driver = driver
        // Mage Flow txt2img (base / RL / Turbo) rides the warm driver too — all its
        // jobs qualify (no img2img / VLM), so MageFlowRunnerSpec.driverRequest always
        // builds a request. Depends on the driver's mage_flow _generate_kwargs branch
        // + TE-keep (both wired) or a warm job crashes on the ideogram default kwargs.
        mageFlowRunner.driver = driver
        // Qwen-Image txt2img uses the warm driver; the edit variant is CLI-only
        // (QwenRunnerSpec.driverRequest returns nil for it).
        qwenRunner.driver = driver
        // FIBO uses the warm driver for valid-JSON prompts; plain-text prompts run
        // CLI-only (they need the VLM), gated inside FiboRunnerSpec.driverRequest.
        fiboRunner.driver = driver
        // Fold any pre-library default-LoRA list into LibraryLora.isDefault flags.
        loraLibrary.migrateLegacyDefaults(from: settings)
    }
}

/// Replaces the standard "About" menu item so it opens our custom About window,
/// which shows the running version and checks GitHub for the latest release.
struct AboutCommands: Commands {
    static let windowID = "about"

    @Environment(\.openWindow) private var openWindow

    var body: some Commands {
        CommandGroup(replacing: .appInfo) {
            Button("About \(AppPaths.displayName)") {
                openWindow(id: Self.windowID)
            }
        }
    }
}
