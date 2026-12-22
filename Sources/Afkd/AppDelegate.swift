import AppKit
import ServiceManagement
import UserNotifications

@main
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var store: Store!
    private var menu: StatusMenu!
    private var terminals: [String: TerminalWindow] = [:]

    static func main() {
        let delegate = AppDelegate()
        NSApplication.shared.delegate = delegate
        NSApplication.shared.setActivationPolicy(.accessory)
        withExtendedLifetime(delegate) { NSApplication.shared.run() }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.mainMenu = Self.mainMenu()
        do { store = try Store() } catch {
            alert("Не удалось прочитать настройки", "\(Store.defaultConfigURL.path)\n\n\(error.localizedDescription)")
            return NSApp.terminate(nil)
        }
        store.onError = { [weak self] in self?.alert("Что-то пошло не так", $0) }
        store.notify = { title, text in
            let content = UNMutableNotificationContent()
            content.title = title
            content.body = text
            UNUserNotificationCenter.current().add(
                UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
        }
        menu = StatusMenu(store: store, app: self)
        if !store.config.folders.isEmpty { requestNotifications() }
        store.start()
    }

    /// Папку можно бросить и на значок приложения в Finder.
    func application(_ application: NSApplication, open urls: [URL]) { add(urls) }

    // MARK: Папки

    func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.prompt = "Добавить"
        panel.message = "Любой, кто вошёл в ваш аккаунт Claude, сможет с телефона запускать команды в этой папке."
        if let url = Foreground.run({ panel.runModal() == .OK ? panel.url : nil }) { add([url]) }
    }

    func add(_ urls: [URL]) {
        guard let agent = Agents.folder.first(where: { store.executable($0) != nil }) else {
            return alert("Claude Code не найден", "Установите его или укажите путь в меню «Ещё».")
        }
        for url in urls {
            // Настоящий путь с диска: CLI запоминает доверие именно по нему.
            let path = (try? url.resourceValues(forKeys: [.canonicalPathKey]).canonicalPath) ?? url.path
            if let reason = store.refusal(path: path) {
                alert("Папку нельзя добавить", reason)
            } else {
                firstRun(Folder(path: path, agent: agent.id))
            }
        }
    }

    /// Показывает CLI в терминале, а когда сервер вышел на связь, отдаёт папку launchd.
    func firstRun(_ folder: Folder) {
        guard terminals[folder.id] == nil, let agent = store.agent(of: folder),
              let executable = store.executable(agent) else { return }
        Foreground.enter()
        Task {
            defer { Foreground.leave() }
            await store.suspend(folder)
            let environment = await store.loginEnvironment()
            guard terminals[folder.id] == nil else { return }
            let command = TerminalWindow.Command(
                title: "Первый запуск: \(folder.name)", hint: agent.firstRunHint,
                executable: executable, arguments: agent.serverArguments(folder.settings),
                environment: environment, directory: folder.path, isDone: agent.isServing)
            terminals[folder.id] = TerminalWindow(command) { [weak self] passed in
                guard let self else { return }
                terminals[folder.id] = nil
                if passed {
                    if store.config.folders.isEmpty { prepareFirstUse() }
                    store.add(folder)
                }
                store.resume(folder)
            }
        }
    }

    /// С первой папкой появляется смысл следить за состоянием и предупреждать.
    /// Система спрашивает только один раз, повторный вызов безвреден.
    private func requestNotifications() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    private func prepareFirstUse() {
        requestNotifications()
        try? SMAppService.mainApp.register()
    }

    func editSettings(_ folder: Folder) {
        PanelWindow.show(title: "Настройки: \(folder.name)") { close in
            FolderSettingsView(folder: folder, save: { [weak self] settings in
                var folder = folder
                folder.settings = settings
                self?.store.update(folder)
            }, close: close)
        }
    }

    func showQR(_ folder: Folder) {
        guard let link = store.links[folder.id] else { return }
        PanelWindow.show(title: folder.name) { _ in QRView(link: link) }
    }

    func logIn(_ agent: any Agent) {
        guard terminals[agent.id] == nil, let executable = store.executable(agent) else { return }
        Foreground.enter()
        Task {
            defer { Foreground.leave() }
            let environment = await store.loginEnvironment()
            guard terminals[agent.id] == nil else { return }
            let command = TerminalWindow.Command(
                title: "Вход: \(agent.name)", hint: agent.loginHint,
                executable: executable, arguments: agent.loginArguments, environment: environment,
                directory: FileManager.default.homeDirectoryForCurrentUser.path, isDone: nil)
            terminals[agent.id] = TerminalWindow(command) { [weak self] _ in
                self?.terminals[agent.id] = nil
                Task { await self?.store.refreshAgents() }
            }
        }
    }

    // MARK: Обслуживание

    func copyDiagnostics() {
        Foreground.enter()
        Task {
            defer { Foreground.leave() }
            let text = await store.diagnostics()
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
            alert("Диагностика скопирована", "Вставьте её в сообщение тому, кто помогает с afkd.")
        }
    }

    func chooseExecutable(_ agent: any Agent) {
        let panel = NSOpenPanel()
        panel.message = "Где лежит команда \(agent.name)?"
        panel.showsHiddenFiles = true
        panel.resolvesAliases = false
        guard let url = Foreground.run({ panel.runModal() == .OK ? panel.url : nil }) else { return }
        guard FileManager.default.isExecutableFile(atPath: url.path) else {
            return alert("Это не команда", url.path)
        }
        store.setExecutable(url.path, agent: agent)
    }

    func removeEverything() {
        let question = NSAlert()
        question.messageText = "Убрать всё?"
        question.informativeText = "Все серверы остановятся, список папок, логи и автозапуск удалятся. "
            + "Сами папки и сессии останутся. После этого приложение можно выбросить в корзину."
        question.alertStyle = .warning
        question.addButton(withTitle: "Убрать всё").hasDestructiveAction = true
        question.addButton(withTitle: "Отмена")
        guard Foreground.run({ question.runModal() }) == .alertFirstButtonReturn else { return }
        Task {
            await store.removeEverything()
            try? await SMAppService.mainApp.unregister()
            NSApp.terminate(nil)
        }
    }

    var launchesAtLogin: Bool { SMAppService.mainApp.status == .enabled }

    func toggleLaunchAtLogin() {
        do {
            if launchesAtLogin { try SMAppService.mainApp.unregister() } else { try SMAppService.mainApp.register() }
        } catch { alert("Не удалось изменить автозапуск", error.localizedDescription) }
    }

    func alert(_ title: String, _ text: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = text
        Foreground.run { _ = alert.runModal() }
    }

    /// Нужно ради Cmd+C, Cmd+V и Cmd+W в окнах: без главного меню они не работают.
    private static func mainMenu() -> NSMenu {
        let main = NSMenu()
        let app = NSMenu()
        app.addItem(withTitle: "Закрыть окно", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        app.addItem(withTitle: "Выйти", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        let edit = NSMenu(title: "Правка")
        edit.addItem(withTitle: "Вырезать", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Скопировать", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Вставить", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Выбрать всё", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        for submenu in [app, edit] {
            let item = NSMenuItem()
            item.submenu = submenu
            main.addItem(item)
        }
        return main
    }
}
