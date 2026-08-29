import AppKit
import Combine
import SwiftUI

// The status item. This is the app as far as most of a day is concerned:
// an icon that shows what is happening and a menu that never needs more
// than one click.

@MainActor
final class MenuBar: NSObject, NSMenuDelegate {
    static let shared = MenuBar()

    private var item: NSStatusItem?
    private var bag = Set<AnyCancellable>()

    func install() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.image = icon(for: .idle)
        // A status item with neither image nor title has no width, which
        // would make the whole app invisible. Never let that happen.
        if item.button?.image == nil { item.button?.title = "OW" }
        item.button?.toolTip = "OpenWhisper"
        let menu = NSMenu()
        menu.delegate = self
        item.menu = menu
        self.item = item

        // Repaint on every state change so the icon is a live indicator,
        // not a logo.
        Dictation.shared.$state
            .receive(on: RunLoop.main)
            .sink { [weak self] state in
                self?.item?.button?.image = self?.icon(for: state)
            }
            .store(in: &bag)
    }

    // ------------------------------------------------------------ icon

    private func icon(for state: DictationState) -> NSImage? {
        let name: String
        switch state {
        case .recording:    name = "mic.fill"
        case .transcribing: name = "waveform"
        case .polishing:    name = "sparkles"
        case .failed:       name = "exclamationmark.triangle"
        case .done:         name = "checkmark"
        case .idle:         name = "mic"
        }
        let image = NSImage(systemSymbolName: name, accessibilityDescription: "OpenWhisper")
        // Red only while the microphone is actually live. Everything else
        // stays a template so it follows the menu bar's own colour.
        if state == .recording {
            let configuration = NSImage.SymbolConfiguration(paletteColors: [.systemRed])
            let tinted = image?.withSymbolConfiguration(configuration)
            tinted?.isTemplate = false
            return tinted
        }
        image?.isTemplate = true
        return image
    }

    // ------------------------------------------------------------ menu

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let preferences = Preferences.shared
        let dictation = Dictation.shared

        menu.addItem(header(statusLine(dictation: dictation, preferences: preferences)))

        if !preferences.isConfigured {
            let finish = NSMenuItem(title: "Finish setup…", action: #selector(openSetup),
                                    keyEquivalent: "")
            finish.target = self
            menu.addItem(finish)
        } else {
            let toggle = NSMenuItem(
                title: dictation.state.isRecording ? "Stop and transcribe" : "Start dictation",
                action: #selector(toggleDictation), keyEquivalent: "")
            toggle.target = self
            toggle.isEnabled = !dictation.state.isWorking
            menu.addItem(toggle)
        }

        if !dictation.lastText.isEmpty {
            menu.addItem(.separator())
            menu.addItem(header("Last transcript"))
            menu.addItem(header(preview(dictation.lastText)))
            let copy = NSMenuItem(title: "Copy it again", action: #selector(copyLast),
                                  keyEquivalent: "")
            copy.target = self
            menu.addItem(copy)
        }

        menu.addItem(.separator())
        for (title, section) in [("Overview", AppSection.overview),
                                 ("History", .history),
                                 ("Rewrite", .rewrite),
                                 ("Settings", .settings),
                                 ("Help", .help)] {
            let item = NSMenuItem(title: title, action: #selector(openSection(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = section.rawValue
            menu.addItem(item)
        }

        menu.addItem(.separator())
        let pause = NSMenuItem(title: "Pause the hotkey", action: #selector(togglePause),
                               keyEquivalent: "")
        pause.target = self
        pause.state = preferences.hotkeyPaused ? .on : .off
        menu.addItem(pause)

        menu.addItem(.separator())
        let quit = NSMenuItem(title: "Quit OpenWhisper", action: #selector(quit), keyEquivalent: "q")
        quit.target = self
        menu.addItem(quit)
    }

    private func statusLine(dictation: Dictation, preferences: Preferences) -> String {
        switch dictation.state {
        case .recording:           return "Listening…"
        case .transcribing:        return "Transcribing…"
        case .polishing:           return "Rewriting…"
        case .failed(let message): return message
        case .done(let message):   return message
        case .idle:
            if !preferences.isConfigured { return "Setup not finished" }
            if preferences.hotkeyPaused { return "Hotkey paused" }
            if !Permissions.hasAccessibility { return "Waiting for Accessibility permission" }
            return "Hold \(preferences.hotkey.label) to dictate"
        }
    }

    private func header(_ text: String) -> NSMenuItem {
        let item = NSMenuItem(title: text, action: nil, keyEquivalent: "")
        item.isEnabled = false
        item.attributedTitle = NSAttributedString(string: text, attributes: [
            .font: NSFont.systemFont(ofSize: 11),
            .foregroundColor: NSColor.secondaryLabelColor,
        ])
        return item
    }

    private func preview(_ text: String) -> String {
        let flat = text.replacingOccurrences(of: "\n", with: " ")
        return flat.count > 60 ? String(flat.prefix(60)) + "…" : flat
    }

    // ------------------------------------------------------------ actions

    @objc private func toggleDictation() { Dictation.shared.toggleManually() }
    @objc private func copyLast() { Clipboard.copy(Dictation.shared.lastText) }
    @objc private func openSetup() { MainWindow.shared.startSetup() }
    @objc private func togglePause() { Preferences.shared.hotkeyPaused.toggle() }
    @objc private func quit() { NSApp.terminate(nil) }

    @objc private func openSection(_ sender: NSMenuItem) {
        let section = (sender.representedObject as? String).flatMap(AppSection.init) ?? .overview
        MainWindow.shared.open(section: section)
    }
}
