import AppKit
import Combine
import SwiftUI

/// The setup window: what a person sees when they open the app.
enum SetupApp {
    private final class Delegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
        let model = SetupModel()
        var window: NSWindow?
        private var watcher: AnyCancellable?

        func applicationDidFinishLaunching(_ notification: Notification) {
            let window = SetupApp.makeWindow(model: model)
            window.delegate = self
            window.center()
            window.makeKeyAndOrderFront(nil)
            self.window = window
            NSApp.activate(ignoringOtherApps: true)
            // The window grows once the checks are done; put it back in the middle
            // of the screen so its button is never below the Dock.
            watcher = model.$phase.removeDuplicates().sink { [weak window] phase in
                guard phase != .checking else { return }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                    guard let window, let screen = window.screen ?? NSScreen.main else { return }
                    if !screen.visibleFrame.contains(window.frame) { window.center() }
                }
            }
            model.refresh()
        }

        /// Coming back from System Settings: look again, so a fixed problem disappears by itself.
        func applicationDidBecomeActive(_ notification: Notification) {
            // Also while choosing: the account's contacts may have arrived in the meantime.
            if model.phase == .problems || (model.phase == .choosing && !model.showingExclusions) { model.refresh() }
        }

        private func explainBusy() {
            let alert = NSAlert()
            alert.messageText = "Your contacts are being synced"
            alert.informativeText = "Please wait until it has finished. Stopping half way could leave some contacts "
                + "out of Outlook until the next sync."
            alert.runModal()
        }

        func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

        func windowShouldClose(_ sender: NSWindow) -> Bool {
            guard case .working = model.phase else { return true }
            explainBusy()
            return false
        }

        func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
            if case .working = model.phase {
                explainBusy()
                return .terminateCancel
            }
            return .terminateNow
        }
    }

    private static var delegate: Delegate?

    static func makeWindow(model: SetupModel) -> NSWindow {
        // The window follows the size of its contents as they change.
        let host = NSHostingController(rootView: SetupView(model: model))
        host.sizingOptions = [.preferredContentSize]
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: host.view.fittingSize),
                              styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: false)
        window.title = "iCloud to Outlook.com Personal Email Contact Sync"
        window.appearance = NSAppearance(named: .aqua)   // one look, matching the web page
        window.isReleasedWhenClosed = false
        window.contentViewController = host
        return window
    }

    private static func makeMenu() -> NSMenu {
        let main = NSMenu()
        let appItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "Quit iCloudToOutlookContactSync", action: #selector(NSApplication.terminate(_:)),
                        keyEquivalent: "q")
        appItem.submenu = appMenu
        main.addItem(appItem)
        // An Edit menu is what makes Cut, Copy and Paste work in the text field.
        let editItem = NSMenuItem()
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(.separator())
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = edit
        main.addItem(editItem)
        return main
    }

    static func run() -> Never {
        let app = NSApplication.shared
        let delegate = Delegate()
        self.delegate = delegate
        app.delegate = delegate
        app.setActivationPolicy(.regular)
        app.appearance = NSAppearance(named: .aqua)   // sheets and alerts too
        app.mainMenu = makeMenu()
        app.run()
        exit(0)
    }

    /// Draws the window with sample data into a PNG file.
    static func renderSample(to path: String, state: String) {
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        let window = makeWindow(model: SetupModel.sample(state))
        guard let view = window.contentView else { exit(1) }
        window.setFrameOrigin(NSPoint(x: -5000, y: -5000))
        window.orderBack(nil)
        RunLoop.main.run(until: Date().addingTimeInterval(1.0))
        view.layoutSubtreeIfNeeded()
        let scale: CGFloat = 2
        let size = view.bounds.size
        guard let bitmap = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: Int(size.width * scale), pixelsHigh: Int(size.height * scale),
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { exit(1) }
        bitmap.size = size
        view.cacheDisplay(in: view.bounds, to: bitmap)
        guard let png = bitmap.representation(using: .png, properties: [:]) else { exit(1) }
        do {
            try png.write(to: URL(fileURLWithPath: path))
            print("Wrote \(path) (\(Int(size.width)) x \(Int(size.height)) points)")
        } catch {
            print("Could not write \(path): \(error.localizedDescription)")
            exit(1)
        }
    }
}
