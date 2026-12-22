import AppKit
import Combine

// The icon in the menu bar. It shows what is happening, and its menu is also
// the context menu of the bar at the bottom.

@MainActor
final class MenuBar: NSObject, NSMenuDelegate {
    static let shared = MenuBar()

    private var item: NSStatusItem?
    private var bag = Set<AnyCancellable>()

    func install() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.toolTip = "OpenWhisper"
        let menu = NSMenu()
        menu.delegate = self
        item.menu = menu
        self.item = item
        show(.idle)
        Dictation.shared.$phase.removeDuplicates().receive(on: RunLoop.main)
            .sink { [weak self] in self?.show($0) }.store(in: &bag)
    }

    private func show(_ phase: Dictation.Phase) {
        let name: String
        switch phase {
        case .idle, .done: name = "waveform"
        case .listening: name = "waveform.circle.fill"
        case .finishing: name = "ellipsis"
        case .failed(let failure): name = failure.isHint ? "waveform" : "exclamationmark.triangle"
        }
        let image = NSImage(systemSymbolName: name, accessibilityDescription: "OpenWhisper")
        image?.isTemplate = true
        item?.button?.image = image
        // Without image and title the icon would have no width at all.
        item?.button?.title = image == nil ? "OW" : ""
    }

    // ------------------------------------------------------------ menu

    func menuNeedsUpdate(_ menu: NSMenu) { fill(menu) }

    func fill(_ menu: NSMenu) {
        menu.removeAllItems()
        menu.autoenablesItems = false
        let preferences = Preferences.shared
        let dictation = Dictation.shared

        if preferences.hasConnection {
            add(menu, dictation.phase.isListening ? tr("Finish dictation", "Diktat beenden") : tr("Start dictation", "Diktat beginnen"),
                #selector(toggleDictation))
        } else {
            add(menu, tr("Set up OpenWhisper …", "OpenWhisper einrichten …"), #selector(openSetup))
        }
        if !dictation.lastText.isEmpty {
            add(menu, tr("Copy last text", "Letzten Text kopieren"), #selector(copyLast)).toolTip = String(dictation.lastText.prefix(300))
        }
        menu.addItem(.separator())

        let languages = NSMenu()
        languages.autoenablesItems = false
        let automatic = add(languages, tr("Detect automatically", "Automatisch erkennen"), #selector(chooseLanguage(_:)))
        automatic.representedObject = ""
        automatic.state = preferences.language.id.isEmpty ? .on : .off
        languages.addItem(.separator())
        for language in SpokenLanguage.all {
            let entry = add(languages, language.name, #selector(chooseLanguage(_:)))
            entry.representedObject = language.id
            entry.state = language == preferences.language ? .on : .off
        }
        let language = NSMenuItem(title: tr("Language", "Sprache"), action: nil, keyEquivalent: "")
        language.submenu = languages
        menu.addItem(language)
        add(menu, tr("Remove filler words", "Füllwörter entfernen"), #selector(toggleVerbatim)).state = preferences.verbatim ? .off : .on
        add(menu, tr("Always show the bar", "Leiste immer zeigen"), #selector(toggleBar)).state = preferences.showIdleBar ? .on : .off
        add(menu, tr("Pause the key", "Taste pausieren"), #selector(togglePause)).state = preferences.hotkeyPaused ? .on : .off

        menu.addItem(.separator())
        for section in [AppSection.history, .settings] {
            add(menu, section == .history ? tr("Open OpenWhisper", "OpenWhisper öffnen") : tr("Settings …", "Einstellungen …"),
                #selector(openSection(_:))).representedObject = section.rawValue
        }
        menu.addItem(.separator())
        add(menu, tr("Quit OpenWhisper", "OpenWhisper beenden"), #selector(quit))
    }

    @discardableResult
    private func add(_ menu: NSMenu, _ title: String, _ action: Selector) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        menu.addItem(item)
        return item
    }

    @objc private func toggleDictation() {
        // The menu has to be gone first, or it would take the inserted text.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { Dictation.shared.toggle() }
    }
    @objc private func copyLast() { Inserter.copy(Dictation.shared.lastText) }
    @objc private func openSetup() { MainWindow.shared.connect() }
    @objc private func toggleVerbatim() { Preferences.shared.verbatim.toggle() }
    @objc private func toggleBar() { Preferences.shared.showIdleBar.toggle() }
    @objc private func togglePause() { Preferences.shared.hotkeyPaused.toggle() }
    @objc private func quit() { NSApp.terminate(nil) }
    @objc private func chooseLanguage(_ sender: NSMenuItem) {
        Preferences.shared.language = SpokenLanguage.find(sender.representedObject as? String ?? "")
    }
    @objc private func openSection(_ sender: NSMenuItem) {
        MainWindow.shared.open((sender.representedObject as? String).flatMap { AppSection(rawValue: $0) })
    }
}
