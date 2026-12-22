import AppKit

/// Значок в строке меню и само меню. Меню собирается заново при каждом открытии.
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
        // Папку можно бросить прямо на значок: окно значка передаёт перетаскивание делегату.
        item.button?.window?.registerForDraggedTypes([.fileURL])
        item.button?.window?.delegate = self
        store.onChange = { [weak self] in self?.updateIcon() }
        updateIcon()
    }

    private func updateIcon() {
        let (symbol, color, text): (String, NSColor?, String) = switch store.worst {
        case .off: ("antenna.radiowaves.left.and.right.slash", nil, "нет включённых папок")
        case .good: ("antenna.radiowaves.left.and.right", nil, "всё работает")
        case .waiting: ("antenna.radiowaves.left.and.right", nil, "запускается")
        case .attention: ("exclamationmark.triangle.fill", .systemYellow, "нужно внимание")
        case .bad: ("exclamationmark.triangle.fill", .systemRed, "есть поломка")
        }
        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: "rc-tray: \(text)")
        item.button?.image = color.map {
            image?.withSymbolConfiguration(.init(paletteColors: [$0])) ?? NSImage()
        } ?? image
        item.button?.image?.isTemplate = color == nil
        item.button?.appearsDisabled = store.worst == .waiting
        item.button?.toolTip = "rc-tray: \(text)"
    }

    // MARK: Меню

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        for folder in store.config.folders { menu.addItem(folderItem(folder)) }
        if !store.config.folders.isEmpty { menu.addItem(.separator()) }

        menu.addItem(ActionItem("Добавить папку…") { [app] in app.chooseFolder() })
        menu.addItem(ActionItem("Не давать маку спать", checked: store.config.keepAwake) { [store] in
            store.setKeepAwake(!store.config.keepAwake)
        })
        menu.addItem(ActionItem("Запускать при входе", checked: app.launchesAtLogin) { [app] in app.toggleLaunchAtLogin() })
        menu.addItem(.separator())

        for agent in Agents.all { addAgent(agent, to: menu) }
        menu.addItem(.separator())

        if !store.config.folders.isEmpty {
            let on = store.hasEnabled
            menu.addItem(ActionItem(on ? "Остановить всё" : "Включить всё") { [store] in store.setAllEnabled(!on) })
        }
        menu.addItem(submenu("Ещё", maintenanceItems()))
        menu.addItem(ActionItem("Выйти (серверы продолжат работать)") { NSApp.terminate(nil) })
    }

    private func folderItem(_ folder: Folder) -> NSMenuItem {
        let state = store.state(of: folder)
        var items = [note((folder.path as NSString).abbreviatingWithTildeInPath)]
        if let explanation = state.explanation { items.append(note(explanation)) }
        switch state.fix {
        case .firstRun: items.append(ActionItem("Пройти первый запуск…") { [app] in app.firstRun(folder) })
        case .login:
            if let agent = store.agent(of: folder) { items.append(ActionItem("Войти…") { [app] in app.logIn(agent) }) }
        case .restart, nil: break
        }
        if folder.enabled { items.append(ActionItem("Перезапустить") { [store] in store.restart(folder) }) }
        items.append(.separator())
        let link = store.links[folder.id]
        items.append(ActionItem("Открыть в браузере", enabled: link != nil) { link.map { _ = NSWorkspace.shared.open($0) } })
        items.append(ActionItem("Показать QR для телефона", enabled: link != nil) { [app] in app.showQR(folder) })
        items.append(.separator())
        items.append(ActionItem("Показать в Finder", enabled: state != .missing) {
            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: folder.path)])
        })
        let log = store.logURL(of: folder)
        items.append(ActionItem("Показать лог", enabled: FileManager.default.fileExists(atPath: log.path)) {
            NSWorkspace.shared.open(log)
        })
        items.append(ActionItem("Настройки папки…") { [app] in app.editSettings(folder) })
        items.append(.separator())
        items.append(ActionItem(folder.enabled ? "Выключить" : "Включить") { [store] in
            var folder = folder
            folder.enabled.toggle()
            store.update(folder)
        })
        items.append(ActionItem("Убрать") { [store] in store.remove(folder) })

        let title = state == .working ? folder.name : "\(folder.name): \(state.title)"
        let item = submenu(title, items)
        item.image = Self.dot(state.severity)
        return item
    }

    private func addAgent(_ agent: any Agent, to menu: NSMenu) {
        guard store.executable(agent) != nil else {
            // Машинный агент без CLI в меню не показывается, без папочного утилита бесполезна.
            if agent is any FolderAgent {
                menu.addItem(ActionItem("\(agent.name) не найден. Указать путь…") { [app] in app.chooseExecutable(agent) })
            }
            return
        }
        let login = store.logins[agent.id] ?? .unknown
        if case .needed(let reason) = login {
            menu.addItem(ActionItem("Войти в \(agent.name)… (\(reason))") { [app] in app.logIn(agent) })
        } else {
            menu.addItem(note("Вход: \(login.summary)"))
        }
        if let agent = agent as? any MachineAgent {
            let on = store.runningMachineAgents.contains(agent.id)
            menu.addItem(ActionItem(agent.name, checked: on) { [store] in
                store.runMachineAgent(agent, on ? agent.stopArguments : agent.startArguments)
            })
        }
    }

    private func maintenanceItems() -> [NSMenuItem] {
        [ActionItem("Скопировать диагностику") { [app] in app.copyDiagnostics() },
         ActionItem("Починить всё") { [store] in store.repairAll() }]
            + Agents.all.map { agent in
                ActionItem("Путь к \(agent.name)…") { [app] in app.chooseExecutable(agent) }
            }
            + [.separator(), ActionItem("Убрать всё…") { [app] in app.removeEverything() }]
    }

    private func submenu(_ title: String, _ items: [NSMenuItem]) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        let menu = NSMenu()
        menu.autoenablesItems = false
        menu.items = items
        item.submenu = menu
        return item
    }

    /// Неактивная строка. Длинная обрезается, целиком видна в подсказке.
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

    // MARK: Перетаскивание

    @objc func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
        folders(sender).isEmpty ? [] : .copy
    }

    @objc func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        let urls = folders(sender)
        // Окно откроется после того, как перетаскивание закончится.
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

    required init(coder: NSCoder) { fatalError("не используется") }

    @objc private func perform() { handler() }
}
