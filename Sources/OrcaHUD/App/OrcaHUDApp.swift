import AppKit
import OrcaHUDCore
import SwiftUI

@main
@MainActor
struct OrcaHUDMain {
    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory) // Menu-bar only, no Dock icon
        withExtendedLifetime(delegate) {
            app.run()
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate {
    private var statusItem: NSStatusItem!
    private var popover: NSPopover!
    private var hotKeyManager: HotKeyManager?
    private let store = HUDStore()

    func applicationDidFinishLaunching(_ notification: Notification) {
        setupStatusItem()
        setupPopover()
        setupHotKey()

        store.onSnapshotUpdated = { [weak self] snapshot in
            self?.updateMenuBarBadge(snapshot: snapshot)
        }
        store.start()
    }

    func applicationWillTerminate(_ notification: Notification) {
        hotKeyManager?.unregister()
        store.stop()
    }

    private func setupStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        guard let button = statusItem.button else { return }
        button.image = NSImage(systemSymbolName: "waveform.path.ecg", accessibilityDescription: "Orca HUD")
        button.imagePosition = .imageLeading
        button.action = #selector(togglePopover(_:))
        button.target = self
    }

    private func setupPopover() {
        let screenHeight = NSScreen.main?.visibleFrame.height ?? 800
        let idealHeight = min(680, max(540, screenHeight - 120))
        popover = NSPopover()
        popover.contentSize = NSSize(width: 420, height: idealHeight)
        popover.behavior = .transient
        popover.delegate = self
        popover.contentViewController = NSHostingController(rootView: HUDPopoverView(store: store, height: idealHeight))
    }

    private func setupHotKey() {
        hotKeyManager = HotKeyManager { [weak self] in
            Task { @MainActor in
                self?.togglePopover(nil)
            }
        }
        hotKeyManager?.registerOptionSpace()
    }

    @objc private func togglePopover(_ sender: Any?) {
        guard let button = statusItem.button else { return }
        if popover.isShown {
            popover.performClose(sender)
            store.isPopoverOpen = false
        } else {
            NSApp.activate(ignoringOtherApps: true)
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            store.isPopoverOpen = true
            store.refreshNow()
        }
    }

    func popoverDidClose(_ notification: Notification) {
        store.isPopoverOpen = false
    }

    private func updateMenuBarBadge(snapshot: HUDSnapshot) {
        guard let button = statusItem.button else { return }
        let att = snapshot.attentionCount
        let working = snapshot.working.count
        if !snapshot.orcaReachable {
            button.title = " !"
        } else if att > 0 {
            button.title = snapshot.isDegraded ? " \(att)!" : " \(att)"
        } else if snapshot.isDegraded {
            button.title = " !"
        } else if working > 0 {
            button.title = " ·\(working)"
        } else {
            button.title = ""
        }
    }
}
