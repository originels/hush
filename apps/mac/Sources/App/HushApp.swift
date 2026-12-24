import AppKit
import SwiftUI

@main
struct HushApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var store = VaultStore()

    var body: some Scene {
        Window("Hush", id: "main") {
            RootView()
                .environmentObject(store)
                .frame(minWidth: 980, minHeight: 640)
                .preferredColorScheme(.dark)
                .environment(\.layoutDirection, appLayoutDirection)
                .onAppear { delegate.store = store }
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1180, height: 760)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Nouveau coffre…") { NotificationCenter.default.post(name: .hushNewVault, object: nil) }
                    .keyboardShortcut("n", modifiers: [.command, .shift])
                Button("Ouvrir un coffre…") { NotificationCenter.default.post(name: .hushOpenVault, object: nil) }
                    .keyboardShortcut("o")
                Divider()
                Button("Verrouiller") { store.close() }
                    .keyboardShortcut("l", modifiers: [.command, .control])
                    .disabled(!store.isOpen)
            }
            CommandGroup(replacing: .appSettings) {
                Button("Réglages") { store.showSettings = true }
                    .keyboardShortcut(",")
                    .disabled(store.account == nil)
                LanguagePicker()
            }
        }
    }
}

extension Notification.Name {
    static let hushNewVault = Notification.Name("hush.newVault")
    static let hushOpenVault = Notification.Name("hush.openVault")
}

@MainActor final class AppDelegate: NSObject, NSApplicationDelegate {
    weak var store: VaultStore? {
        didSet {
            if let u = early { store?.openFile(u) }
            early = nil
        }
    }
    /// The file whose double-click started the app, before there is a window.
    private var early: URL?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.appearance = NSAppearance(named: .darkAqua)
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        if let u = urls.first(where: { $0.pathExtension == "hush" }) {
            if let store { store.openFile(u) } else { early = u }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        MainActor.assumeIsolated { store?.close() }
        TempFiles.clean()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}
