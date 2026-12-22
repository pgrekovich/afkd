import AppKit

/// The menu bar icon and its menu. The menu is rebuilt each time it opens.
@MainActor
final class StatusMenu: NSObject, NSMenuDelegate, NSWindowDelegate {
    private let store: Store
    private unowned let app: AppDelegate
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)

    init(store: Store, app: AppDelegate) {
        self.store = store
        self.app = app
        super.init()
        let menu = NSMenu()
        menu.delegate = self
        menu.autoenablesItems = false
        item.menu = menu
        // A folder can be dropped on the icon: its window passes drags to the delegate.
        item.button?.window?.registerForDraggedTypes([.fileURL])
        item.button?.window?.delegate = self
        store.onChange = { [weak self] in self?.updateIcon() }
        updateIcon()
    }

    private func updateIcon() {
        let (image, text): (NSImage?, String) = switch store.worst {
        case .off: (Glyph.image(onAir: false), "no folders on")
        case .good: (Glyph.image(onAir: true), "all running")
        case .waiting: (Glyph.image(onAir: true), "starting")
        case .attention: (Self.warning(.systemYellow), "needs attention")
        case .bad: (Self.warning(.systemRed), "something is broken")
        }
        image?.accessibilityDescription = "afkd: \(text)"
        item.button?.image = image
        item.button?.appearsDisabled = store.worst == .waiting
        item.button?.toolTip = "afkd: \(text)"
    }

    private static func warning(_ color: NSColor) -> NSImage? {
        NSImage(systemSymbolName: "exclamationmark.triangle.fill", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(paletteColors: [color]))
    }

    // MARK: Menu

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        if let error = store.configError {
            menu.addItem(note("config.json: \(error)"))
            menu.addItem(ActionItem("Edit Config…") { [app] in app.openConfig() })
            menu.addItem(.separator())
        }
        for folder in store.config.folders { menu.addItem(folderItem(folder)) }
        if !store.config.folders.isEmpty { menu.addItem(.separator()) }

        menu.addItem(ActionItem("Add Folder…") { [app] in app.chooseFolder() })
        menu.addItem(ActionItem("Keep Mac Awake", checked: store.config.keepAwake) { [store] in
            store.setKeepAwake(!store.config.keepAwake)
        })
        menu.addItem(ActionItem("Launch at Login", checked: store.config.launchAtLogin) { [app] in app.toggleLaunchAtLogin() })
        menu.addItem(.separator())

        for agent in Agents.all { addAgent(agent, to: menu) }
        menu.addItem(.separator())

        if !store.config.folders.isEmpty {
            let on = store.hasEnabled
            menu.addItem(ActionItem(on ? "Stop All" : "Start All") { [store] in store.setAllEnabled(!on) })
        }
        menu.addItem(submenu("More", maintenanceItems()))
        menu.addItem(ActionItem("Quit (Servers Keep Running)") { NSApp.terminate(nil) })
    }

    private func folderItem(_ folder: Folder) -> NSMenuItem {
        let state = store.state(of: folder)
        var items = [note((folder.path as NSString).abbreviatingWithTildeInPath)]
        if let explanation = state.explanation { items.append(note(explanation)) }
        switch state.fix {
        case .firstRun: items.append(ActionItem("Answer the Question…") { [app] in app.firstRun(folder) })
        case .login:
            if let agent = store.agent(of: folder) { items.append(ActionItem("Sign In…") { [app] in app.logIn(agent) }) }
        case .restart, nil: break
        }
        if folder.enabled { items.append(ActionItem("Restart") { [store] in store.restart(folder) }) }
        items.append(.separator())
        let link = store.links[folder.id]
        items.append(ActionItem("Open in Browser", enabled: link != nil) { link.map { _ = NSWorkspace.shared.open($0) } })
        items.append(ActionItem("Show QR Code for Phone", enabled: link != nil) { [app] in app.showQR(folder) })
        items.append(.separator())
        items.append(ActionItem("Show in Finder", enabled: state != .missing) {
            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: folder.path)])
        })
        let log = store.logURL(of: folder)
        items.append(ActionItem("Show Log", enabled: FileManager.default.fileExists(atPath: log.path)) {
            NSWorkspace.shared.open(log)
        })
        items.append(ActionItem("Folder Settings…") { [app] in app.editSettings(folder) })
        items.append(.separator())
        items.append(ActionItem(folder.enabled ? "Turn Off" : "Turn On") { [store] in
            var folder = folder
            folder.enabled.toggle()
            store.update(folder)
        })
        items.append(ActionItem("Remove") { [store] in store.remove(folder) })

        let title = state == .working ? folder.name : "\(folder.name): \(state.title)"
        let item = submenu(title, items)
        item.image = Self.dot(state.severity)
        return item
    }

    private func addAgent(_ agent: any Agent, to menu: NSMenu) {
        guard store.executable(agent) != nil else {
            // A machine agent without its CLI is hidden; without the folder agent the app is useless.
            if agent is any FolderAgent {
                menu.addItem(ActionItem("\(agent.name) Not Found. Set Path…") { [app] in app.chooseExecutable(agent) })
            }
            return
        }
        let login = store.logins[agent.id] ?? .unknown
        if case .needed(let reason) = login {
            menu.addItem(ActionItem("Sign In to \(agent.name)… (\(reason))") { [app] in app.logIn(agent) })
        } else {
            menu.addItem(note("Sign-in: \(login.summary)"))
        }
        if let agent = agent as? any MachineAgent {
            let on = store.runningMachineAgents.contains(agent.id)
            menu.addItem(ActionItem(agent.name, checked: on) { [store] in
                store.runMachineAgent(agent, on ? agent.stopArguments : agent.startArguments)
            })
        }
    }

    private func maintenanceItems() -> [NSMenuItem] {
        [ActionItem("Edit Config…") { [app] in app.openConfig() },
         ActionItem("Copy Diagnostics") { [app] in app.copyDiagnostics() },
         ActionItem("Repair All") { [store] in store.repairAll() }]
            + Agents.all.map { agent in
                ActionItem("\(agent.name) Path…") { [app] in app.chooseExecutable(agent) }
            }
            + [.separator(), ActionItem("Remove Everything…") { [app] in app.removeEverything() }]
    }

    private func submenu(_ title: String, _ items: [NSMenuItem]) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        let menu = NSMenu()
        menu.autoenablesItems = false
        menu.items = items
        item.submenu = menu
        return item
    }

    /// A disabled line. Long ones are cut, the tooltip shows the full text.
    private func note(_ text: String) -> NSMenuItem {
        let item = NSMenuItem(title: text.count > 80 ? text.prefix(79) + "…" : text, action: nil, keyEquivalent: "")
        item.isEnabled = false
        item.toolTip = text
        return item
    }

    private static func dot(_ severity: FolderState.Severity) -> NSImage {
        let color: NSColor = switch severity {
        case .good: .systemGreen
        case .off, .waiting: .systemGray
        case .attention: .systemYellow
        case .bad: .systemRed
        }
        return NSImage(size: NSSize(width: 10, height: 10), flipped: false) { rect in
            let circle = NSBezierPath(ovalIn: rect.insetBy(dx: 1, dy: 1))
            color.set()
            if severity == .off {
                circle.lineWidth = 1.5
                circle.stroke()
            } else { circle.fill() }
            return true
        }
    }

    // MARK: Drag and drop

    @objc func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
        folders(sender).isEmpty ? [] : .copy
    }

    @objc func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        let urls = folders(sender)
        // The window opens after the drag has ended.
        DispatchQueue.main.async { [app] in app.add(urls) }
        return !urls.isEmpty
    }

    private func folders(_ info: any NSDraggingInfo) -> [URL] {
        let urls = info.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true])
        return (urls as? [URL] ?? []).filter(\.hasDirectoryPath)
    }
}

private final class ActionItem: NSMenuItem {
    private let handler: () -> Void

    init(_ title: String, checked: Bool = false, enabled: Bool = true, handler: @escaping () -> Void) {
        self.handler = handler
        super.init(title: title, action: #selector(perform as () -> Void), keyEquivalent: "")
        target = self
        state = checked ? .on : .off
        isEnabled = enabled
    }

    required init(coder: NSCoder) { fatalError("not used") }

    @objc private func perform() { handler() }
}
