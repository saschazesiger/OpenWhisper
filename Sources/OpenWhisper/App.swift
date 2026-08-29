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
        // One appearance, on purpose. The interface is designed and checked
        // in light mode, and a menu bar app that follows the system into
        // dark mode would be the only surface nobody ever looks at twice.
        NSApp.appearance = NSAppearance(named: .aqua)
        NSApp.mainMenu = Self.mainMenu()

        moveOutOfDiskImageIfNeeded()

        MenuBar.shared.install()
        SystemStatus.shared.start()
        Log.startup()
        Dictation.shared.attach()

        // A first run has nothing to work with, so say so straight away
        // instead of letting the user press a key that cannot do anything.
        if !Preferences.shared.isConfigured {
            MainWindow.shared.startSetup()
        } else if !Permissions.hasAccessibility {
            // Set up, but the key cannot be seen. The system dialog is worth
            // one appearance here: it also puts the app into the
            // Accessibility list, so all that is left is the switch.
            Permissions.requestAccessibility()
            MainWindow.shared.open(section: .overview)
        }
    }

    /// Running from the mounted disk image works, but everything about it is
    /// temporary: permissions are granted to a path that disappears on eject,
    /// and a login item would point at nothing. So the app offers to move
    /// itself once, at the only moment the user is thinking about installing.
    private func moveOutOfDiskImageIfNeeded() {
        let source = Bundle.main.bundleURL
        guard source.path.hasPrefix("/Volumes/") else { return }

        let alert = NSAlert()
        alert.messageText = "Move OpenWhisper to your Applications folder?"
        alert.informativeText = "It is running from the disk image at the moment. Apps started "
            + "from there lose their permissions as soon as the image is ejected."
        alert.addButton(withTitle: "Move to Applications")
        alert.addButton(withTitle: "Not now")
        guard alert.runModal() == .alertFirstButtonReturn else { return }

        let destination = URL(fileURLWithPath: "/Applications/OpenWhisper.app")
        do {
            if FileManager.default.fileExists(atPath: destination.path) {
                try FileManager.default.removeItem(at: destination)
            }
            try FileManager.default.copyItem(at: source, to: destination)
        } catch {
            let failure = NSAlert()
            failure.messageText = "Could not move the app"
            failure.informativeText = error.localizedDescription
                + "\n\nDrag OpenWhisper onto the Applications folder by hand instead."
            failure.runModal()
            return
        }

        // Hand over to the copy and step aside.
        NSWorkspace.shared.openApplication(at: destination,
                                           configuration: NSWorkspace.OpenConfiguration()) { _, _ in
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
    /// API key could not be pasted in.
    private static func mainMenu() -> NSMenu {
        let main = NSMenu()

        let appItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "About OpenWhisper", action: #selector(showAbout), keyEquivalent: "")
            .target = NSApp.delegate
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Settings…", action: #selector(showSettings), keyEquivalent: ",")
            .target = NSApp.delegate
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Hide OpenWhisper", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        appMenu.addItem(withTitle: "Quit OpenWhisper", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu
        main.addItem(appItem)

        let editItem = NSMenuItem()
        let editMenu = NSMenu(title: "Edit")
        editMenu.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        editMenu.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = editMenu
        main.addItem(editItem)

        let windowItem = NSMenuItem()
        let windowMenu = NSMenu(title: "Window")
        windowMenu.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        windowMenu.addItem(withTitle: "Minimise", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        windowItem.submenu = windowMenu
        main.addItem(windowItem)

        return main
    }

    @objc private func showSettings() { MainWindow.shared.open(section: .settings) }
    @objc private func showAbout() { MainWindow.shared.open(section: .help) }
}
