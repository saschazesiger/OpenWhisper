import AppKit
import SwiftUI

// Start-up. The app has no dock icon and no window of its own until asked;
// what it does have is a status item and a keyboard tap.

@main
enum OpenWhisperApp {
    static func main() {
        let application = NSApplication.shared
        let delegate = AppDelegate()
        application.delegate = delegate
        application.run()
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        // Menu bar app: no dock icon, no app switcher entry.
        NSApp.setActivationPolicy(.accessory)
        // Two copies would both hear the key and both insert the text.
        guard isOnlyCopy() else { NSApp.terminate(nil); return }
        NSApp.mainMenu = Self.mainMenu()
        moveOutOfDiskImageIfNeeded()

        MenuBar.shared.install()
        Log.startup()
        Dictation.shared.attach()
        Stage.shared.install()

        let preferences = Preferences.shared
        if ProcessInfo.processInfo.environment["OPENWHISPER_SERVER"] != nil { return }
        Permissions.forgetOldVersion()
        if !preferences.setupDone {
            MainWindow.shared.startSetup(at: .welcome)
        } else if Permissions.control != .granted {
            MainWindow.shared.open(.home)
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        Dictation.shared.saveOpenTakes()
        Inserter.giveBack()
        History.shared.flush()
        Log.flush()
    }

    /// The newest one stays. Whoever opens the app after an update means the
    /// new version, not the old one that is still running.
    private func isOnlyCopy() -> Bool {
        guard let id = Bundle.main.bundleIdentifier else { return true }
        let me = NSRunningApplication.current
        func others() -> [NSRunningApplication] {
            NSRunningApplication.runningApplications(withBundleIdentifier: id)
                .filter { $0.processIdentifier != me.processIdentifier && !$0.isTerminated }
        }
        func order(_ app: NSRunningApplication) -> (Date, pid_t) { (app.launchDate ?? .distantPast, app.processIdentifier) }
        if others().contains(where: { order($0) > order(me) }) { return false }
        others().forEach { $0.terminate() }
        let deadline = Date().addingTimeInterval(3)
        while !others().isEmpty, Date() < deadline { RunLoop.current.run(until: Date().addingTimeInterval(0.05)) }
        others().forEach { $0.forceTerminate() }
        return true
    }

    /// The disk image itself, or the hidden place from which macOS starts
    /// apps that were just downloaded.
    static func isTemporary(_ path: String) -> Bool { path.hasPrefix("/Volumes/") || path.contains("/AppTranslocation/") }

    /// Running from the mounted disk image works, but everything about it is
    /// temporary: permissions are granted to a path that disappears on eject,
    /// and a login item would point at nothing. So the app offers to move
    /// itself once, at the only moment the user is thinking about installing.
    private func moveOutOfDiskImageIfNeeded() {
        let source = Bundle.main.bundleURL
        guard Self.isTemporary(source.path) else { return }

        let alert = NSAlert()
        alert.messageText = tr("Move OpenWhisper to your Applications folder?", "OpenWhisper in den Programme-Ordner bewegen?")
        alert.informativeText = tr(
            "It is running from the disk image. Apps started from there lose their permissions as soon as the image is ejected.",
            "Es läuft gerade vom Disk-Image. Von dort gestartete Apps verlieren ihre Berechtigungen, sobald das Image ausgeworfen wird.")
        alert.addButton(withTitle: tr("Move", "Bewegen"))
        alert.addButton(withTitle: tr("Not now", "Nicht jetzt"))
        guard alert.runModal() == .alertFirstButtonReturn else { return }

        let destination = URL(fileURLWithPath: "/Applications/OpenWhisper.app")
        do {
            // Copied first, exchanged then: a full disk must not cost the
            // version that is already there.
            let fresh = URL(fileURLWithPath: "/Applications/.OpenWhisper-\(ProcessInfo.processInfo.processIdentifier).app")
            defer { try? FileManager.default.removeItem(at: fresh) }
            try FileManager.default.copyItem(at: source, to: fresh)
            if FileManager.default.fileExists(atPath: destination.path) {
                _ = try FileManager.default.replaceItemAt(destination, withItemAt: fresh)
            } else {
                try FileManager.default.moveItem(at: fresh, to: destination)
            }
        } catch {
            let failure = NSAlert()
            failure.messageText = tr("Could not move the app", "Die App liess sich nicht bewegen")
            failure.informativeText = error.localizedDescription
                + "\n\n" + tr("Drag OpenWhisper onto the Applications folder by hand.", "Zieh OpenWhisper von Hand auf den Programme-Ordner.")
            failure.runModal()
            return
        }

        // Hand over to the copy and step aside.
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.createsNewApplicationInstance = true
        NSWorkspace.shared.openApplication(at: destination, configuration: configuration) { _, _ in
            DispatchQueue.main.async { NSApp.terminate(nil) }
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        MainWindow.shared.open()
        return true
    }

    func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool { true }

    // ------------------------------------------------------------ menu

    /// An accessory app never shows a menu bar, but the menu is still what
    /// gives text fields their Command-C and Command-V. Without this, the
    /// key could not be pasted in.
    private static func mainMenu() -> NSMenu {
        let main = NSMenu()

        let appItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: tr("About OpenWhisper", "Über OpenWhisper"), action: #selector(showAbout), keyEquivalent: "")
            .target = NSApp.delegate
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: tr("Settings …", "Einstellungen …"), action: #selector(showSettings), keyEquivalent: ",")
            .target = NSApp.delegate
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: tr("Hide OpenWhisper", "OpenWhisper ausblenden"), action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        appMenu.addItem(withTitle: tr("Quit OpenWhisper", "OpenWhisper beenden"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu
        main.addItem(appItem)

        let editItem = NSMenuItem()
        let editMenu = NSMenu(title: tr("Edit", "Bearbeiten"))
        editMenu.addItem(withTitle: tr("Undo", "Widerrufen"), action: Selector(("undo:")), keyEquivalent: "z")
        editMenu.addItem(withTitle: tr("Redo", "Wiederholen"), action: Selector(("redo:")), keyEquivalent: "Z")
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: tr("Cut", "Ausschneiden"), action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: tr("Copy", "Kopieren"), action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: tr("Paste", "Einsetzen"), action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: tr("Select All", "Alles auswählen"), action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = editMenu
        main.addItem(editItem)

        let windowItem = NSMenuItem()
        let windowMenu = NSMenu(title: tr("Window", "Fenster"))
        windowMenu.addItem(withTitle: tr("Close", "Schliessen"), action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        windowMenu.addItem(withTitle: tr("Minimise", "Im Dock ablegen"), action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        windowItem.submenu = windowMenu
        main.addItem(windowItem)

        return main
    }

    @objc private func showSettings() { MainWindow.shared.open(.settings) }
    @objc private func showAbout() { MainWindow.shared.open(.help) }
}
