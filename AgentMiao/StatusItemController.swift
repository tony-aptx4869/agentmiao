import AppKit

/// Owns the menu-bar status item: colored state icon + dropdown menu.
final class StatusItemController: NSObject {
    var onOpenSettings: () -> Void = {}
    var onTogglePush: () -> Void = {}
    var onQuit: () -> Void = {}

    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private var pushStateMenuItem: NSMenuItem!
    private var togglePushMenuItem: NSMenuItem!
    private var stateMenuItem: NSMenuItem!
    private var pushMenuItem: NSMenuItem!

    override init() {
        super.init()
        buildMenu()
        updateIcon(for: .available)
    }

    func update(status: AgentStatus, config: ConfigStore) {
        updateIcon(for: status.state)
        stateMenuItem.title = "\(NSLocalizedString("State:", comment: "")) \(status.state.localizedName)"
        let pushState = config.pushEnabled
            ? NSLocalizedString("On", comment: "push switch state")
            : NSLocalizedString("Off", comment: "push switch state")
        pushStateMenuItem.title = "\(NSLocalizedString("Push:", comment: "")) \(pushState)"
        togglePushMenuItem.title = config.pushEnabled
            ? NSLocalizedString("Stop Push", comment: "")
            : NSLocalizedString("Enable Push", comment: "")
    }

    func updateLastPush(_ text: String) {
        pushMenuItem.title = "\(NSLocalizedString("Last push:", comment: "")) \(text)"
    }

    private let stateImageNames: [AgentState: String] = [
        .working: "menubar_working",
        .available: "menubar_available",
        .question: "menubar_question",
    ]

    private func updateIcon(for state: AgentState) {
        guard let button = item.button else { return }
        if let image = Bundle.main.image(forResource: stateImageNames[state] ?? "") {
            image.size = NSSize(width: 18, height: 18)
            image.isTemplate = false
            button.image = image
        } else {
            // Fallback: colored circle symbol when images are unavailable.
            let symbolConfig = NSImage.SymbolConfiguration(hierarchicalColor: state.menuBarColor)
                .applying(NSImage.SymbolConfiguration(pointSize: 14, weight: .regular))
            let image = NSImage(systemSymbolName: "circle.fill", accessibilityDescription: state.localizedName)?
                .withSymbolConfiguration(symbolConfig)
            image?.isTemplate = false
            button.image = image
        }
    }

    private func buildMenu() {
        let menu = NSMenu()

        pushStateMenuItem = NSMenuItem(title: "\(NSLocalizedString("Push:", comment: "")) \(NSLocalizedString("On", comment: "push switch state"))",
                                       action: nil, keyEquivalent: "")
        pushStateMenuItem.isEnabled = false
        menu.addItem(pushStateMenuItem)

        stateMenuItem = NSMenuItem(title: "\(NSLocalizedString("State:", comment: "")) \(AgentState.available.localizedName)",
                                   action: nil, keyEquivalent: "")
        stateMenuItem.isEnabled = false
        menu.addItem(stateMenuItem)

        pushMenuItem = NSMenuItem(title: "\(NSLocalizedString("Last push:", comment: "")) \(NSLocalizedString("Never", comment: ""))",
                                  action: nil, keyEquivalent: "")
        pushMenuItem.isEnabled = false
        menu.addItem(pushMenuItem)

        menu.addItem(.separator())

        togglePushMenuItem = NSMenuItem(title: NSLocalizedString("Stop Push", comment: ""),
                                        action: #selector(togglePush), keyEquivalent: "p")
        togglePushMenuItem.target = self
        menu.addItem(togglePushMenuItem)

        let settings = NSMenuItem(title: NSLocalizedString("Open Settings…", comment: ""),
                                  action: #selector(openSettings), keyEquivalent: ",")
        settings.target = self
        menu.addItem(settings)

        menu.addItem(.separator())

        let quit = NSMenuItem(title: NSLocalizedString("Quit", comment: ""),
                              action: #selector(quit), keyEquivalent: "q")
        quit.target = self
        menu.addItem(quit)

        item.menu = menu
    }

    @objc private func openSettings() { onOpenSettings() }
    @objc private func togglePush() { onTogglePush() }
    @objc private func quit() { onQuit() }
}
