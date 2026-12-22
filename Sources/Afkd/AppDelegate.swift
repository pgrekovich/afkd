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
        store = Store()
        store.onConfig = { [weak self] in self?.syncLoginItem($0.launchAtLogin) }
        store.onError = { [weak self] in self?.alert("Something Went Wrong", $0) }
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

    /// A folder can also be dropped on the app icon in Finder.
    func application(_ application: NSApplication, open urls: [URL]) { add(urls) }

    // MARK: Folders

    func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.prompt = "Add"
        panel.message = "Anyone signed in to your Claude account will be able to run commands in this folder from a phone."
        if let url = Foreground.run({ panel.runModal() == .OK ? panel.url : nil }) { add([url]) }
    }

    func add(_ urls: [URL]) {
        guard let agent = Agents.folder.first(where: { store.executable($0) != nil }) else {
            return alert("Claude Code Not Found", "Install it, or set its path in the More menu.")
        }
        for url in urls {
            let path = Folder.realPath(url)
            if let reason = store.refusal(path: path) {
                alert("Can't Add This Folder", reason)
            } else {
                firstRun(Folder(path: path, agent: agent.id))
            }
        }
    }

    /// Shows the CLI in a terminal and hands the folder to launchd once the server is connected.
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
                title: "First Run: \(folder.name)", hint: agent.firstRunHint,
                executable: executable, arguments: agent.serverArguments(folder.settings),
                environment: environment, directory: folder.path, isDone: agent.isServing)
            terminals[folder.id] = TerminalWindow(command) { [weak self] passed in
                guard let self else { return }
                terminals[folder.id] = nil
                if passed {
                    let isFirst = store.config.folders.isEmpty
                    store.add(folder)
                    if isFirst { prepareFirstUse() }
                }
                store.resume(folder)
            }
        }
    }

    /// With the first folder there is something to watch and warn about.
    /// The system asks only once, calling this again is harmless.
    private func requestNotifications() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    private func prepareFirstUse() {
        requestNotifications()
        store.setLaunchAtLogin(true)
    }

    func editSettings(_ folder: Folder) {
        PanelWindow.show(title: "Settings: \(folder.name)") { close in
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
                title: "Sign In: \(agent.name)", hint: agent.loginHint,
                executable: executable, arguments: agent.loginArguments, environment: environment,
                directory: FileManager.default.homeDirectoryForCurrentUser.path, isDone: nil)
            terminals[agent.id] = TerminalWindow(command) { [weak self] _ in
                self?.terminals[agent.id] = nil
                Task { await self?.store.refreshAgents() }
            }
        }
    }

    // MARK: Maintenance

    func copyDiagnostics() {
        Foreground.enter()
        Task {
            defer { Foreground.leave() }
            let text = await store.diagnostics()
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
            alert("Diagnostics Copied", "Paste them into a message to whoever helps you with afkd.")
        }
    }

    func chooseExecutable(_ agent: any Agent) {
        let panel = NSOpenPanel()
        panel.message = "Where is the \(agent.name) command?"
        panel.showsHiddenFiles = true
        panel.resolvesAliases = false
        guard let url = Foreground.run({ panel.runModal() == .OK ? panel.url : nil }) else { return }
        guard FileManager.default.isExecutableFile(atPath: url.path) else {
            return alert("Not a Command", url.path)
        }
        store.setExecutable(url.path, agent: agent)
    }

    func removeEverything() {
        let question = NSAlert()
        question.messageText = "Remove Everything?"
        question.informativeText = "All servers will stop. The folder list, logs and login item will be deleted. "
            + "Your folders and sessions stay. After that you can move the app to the Trash."
        question.alertStyle = .warning
        question.addButton(withTitle: "Remove Everything").hasDestructiveAction = true
        question.addButton(withTitle: "Cancel")
        guard Foreground.run({ question.runModal() }) == .alertFirstButtonReturn else { return }
        Task {
            await store.removeEverything()
            try? await SMAppService.mainApp.unregister()
            NSApp.terminate(nil)
        }
    }

    func toggleLaunchAtLogin() {
        store.setLaunchAtLogin(!store.config.launchAtLogin)
        // Turned off in System Settings: only the user can turn it back on there.
        if store.config.launchAtLogin, SMAppService.mainApp.status == .requiresApproval {
            SMAppService.openSystemSettingsLoginItems()
        }
    }

    private func syncLoginItem(_ wanted: Bool) {
        let service = SMAppService.mainApp
        if wanted, service.status != .enabled { try? service.register() }
        if !wanted, service.status == .enabled { try? service.unregister() }
    }

    func openConfig() {
        if !FileManager.default.fileExists(atPath: store.configURL.path), store.configError == nil {
            do { try store.save() } catch { return alert("Couldn't Create the Config", error.localizedDescription) }
        }
        NSWorkspace.shared.open(store.configURL)
    }

    func alert(_ title: String, _ text: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = text
        Foreground.run { _ = alert.runModal() }
    }

    /// Needed for Cmd+C, Cmd+V and Cmd+W in windows: without a main menu they do nothing.
    private static func mainMenu() -> NSMenu {
        let main = NSMenu()
        let app = NSMenu()
        app.addItem(withTitle: "Close Window", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        app.addItem(withTitle: "Quit", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        for submenu in [app, edit] {
            let item = NSMenuItem()
            item.submenu = submenu
            main.addItem(item)
        }
        return main
    }
}
