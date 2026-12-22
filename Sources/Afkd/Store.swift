import Foundation
import Network

/// Owns the config and brings launchd in line with it. Every action is a config edit and `apply`.
@MainActor
final class Store {
    private(set) var config = Config()
    /// What is wrong with the config file. Meanwhile the last good config stays in force.
    private(set) var configError: String?
    private(set) var states: [Folder.ID: FolderState] = [:]
    private(set) var links: [Folder.ID: URL] = [:]
    private(set) var logins: [String: LoginState] = [:]
    private(set) var runningMachineAgents: Set<String> = []
    var onChange: () -> Void = {}
    var onConfig: (Config) -> Void = { _ in }
    var onError: (String) -> Void = { _ in }
    var notify: (_ title: String, _ text: String) -> Void = { _, _ in }

    let configURL: URL
    private var configData: Data?
    /// False until a config has been read: launchd must not be touched before that.
    private var loaded = false
    private let prefix: String
    private var environment: [String: String] = [:]
    /// Folders in their first run right now: a folder cannot have two servers.
    private var suspended: Set<Folder.ID> = []
    private var online = true
    private var queue = Task {}
    private var pending = 0
    private let network = NWPathMonitor()

    nonisolated static let defaultConfigURL = FileManager.default.homeDirectoryForCurrentUser
        .appending(path: ".config/afkd/config.json")

    init(configURL: URL = Store.defaultConfigURL, prefix: String = "com.pgrekovich.afkd") {
        self.configURL = configURL
        self.prefix = prefix
        reload()
    }

    /// Brings launchd in line with the config, then keeps watching.
    func start() {
        network.pathUpdateHandler = { [weak self] path in
            Task { @MainActor in self?.networkChanged(online: path.status == .satisfied) }
        }
        network.start(queue: .global())
        if loaded { onConfig(config) }
        apply()
        Task { [weak self] in
            var tick = 0
            while let self {
                if reload() { configChanged() }
                await refreshStates()
                if tick % 100 == 0 { await refreshAgents() }
                tick += 1
                try? await Task.sleep(for: .seconds(3))
            }
        }
    }

    var worst: FolderState.Severity {
        max(config.folders.map { state(of: $0).severity }.max() ?? .off, configError == nil ? .off : .attention)
    }
    var hasEnabled: Bool { config.folders.contains(where: \.enabled) }

    func state(of folder: Folder) -> FolderState {
        states[folder.id] ?? (folder.enabled ? .starting : .off)
    }

    func agent(of folder: Folder) -> (any FolderAgent)? { Agents.folder.first { $0.id == folder.agent } }

    func executable(_ agent: any Agent) -> String? {
        if let path = config.executables[agent.id], FileManager.default.isExecutableFile(atPath: path) { return path }
        return agent.locate()
    }

    func logURL(of folder: Folder) -> URL {
        LaunchJob(label: LaunchJob.label(prefix: prefix, folder: folder)).logURL
    }

    // MARK: Actions

    /// Why the folder cannot be added, or nil.
    func refusal(path: String) -> String? {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory), isDirectory.boolValue,
              FileManager.default.isReadableFile(atPath: path)
        else { return "The folder is not accessible: \(path)" }
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        if path == home || home.hasPrefix(path == "/" ? "/" : path + "/") {
            return "The whole home folder can't be added: Claude Code does not remember trust for it. "
                + "Choose a folder inside it."
        }
        let other = config.folders.first {
            $0.path == path || path.hasPrefix($0.path + "/") || $0.path.hasPrefix(path + "/")
        }
        return other.map { "The folder overlaps one already added: \($0.path)" }
    }

    func add(_ folder: Folder) {
        guard !config.folders.contains(where: { $0.id == folder.id }) else { return }
        change { $0.folders.append(folder) }
    }

    func update(_ folder: Folder) {
        change { config in
            guard let index = config.folders.firstIndex(where: { $0.id == folder.id }) else { return }
            config.folders[index] = folder
        }
    }

    func setAllEnabled(_ enabled: Bool) {
        change { config in
            for index in config.folders.indices { config.folders[index].enabled = enabled }
        }
    }

    func remove(_ folder: Folder) {
        change { $0.folders.removeAll { $0.id == folder.id } }
    }

    func setKeepAwake(_ on: Bool) { change { $0.keepAwake = on } }

    func setLaunchAtLogin(_ on: Bool) { change { $0.launchAtLogin = on } }

    func setExecutable(_ path: String, agent: any Agent) {
        change { $0.executables[agent.id] = path }
    }

    func restart(_ folder: Folder) { apply(restarting: [folder.id]) }

    /// Reads PATH again, rewrites every plist and restarts every server.
    func repairAll() {
        apply(restarting: Set(config.folders.map(\.id)))
        Task { await refreshAgents() }
    }

    /// Stops everything and deletes all the app has created, except itself.
    func removeEverything() async {
        config = Config()
        states = [:]
        links = [:]
        loaded = true
        apply()
        await settle()
        // If the file is a link into dotfiles, only the link goes away.
        try? FileManager.default.removeItem(at: configURL)
        rmdir(configURL.deletingLastPathComponent().path)
        try? FileManager.default.removeItem(at: LaunchJob.logDirectory)
        onChange()
    }

    /// Frees the folder for a first run in the terminal.
    func suspend(_ folder: Folder) async {
        suspended.insert(folder.id)
        apply()
        await settle()
    }

    func resume(_ folder: Folder) {
        suspended.remove(folder.id)
        apply()
    }

    func loginEnvironment() async -> [String: String] {
        if environment.isEmpty { environment = await Task.detached { Shell.loginEnvironment() }.value }
        return environment
    }

    // MARK: Config file

    /// Reads the file if it has changed. True if there is a new config to apply.
    @discardableResult
    func reload() -> Bool {
        let data = try? Data(contentsOf: configURL)
        if data == configData, data != nil || loaded || configError != nil { return false }
        configData = data
        do {
            let new = try parse(data)
            let changed = !loaded || new != config
            (config, configError, loaded) = (new, nil, true)
            onChange()
            return changed
        } catch {
            configError = error.localizedDescription
            notify("afkd: config.json has a problem", error.localizedDescription)
            onChange()
            return false
        }
    }

    /// Only a file that never existed means an empty config. A file that vanished, or a link that
    /// leads nowhere, is a mistake: taking it for empty would remove every server.
    private func parse(_ data: Data?) throws -> Config {
        if let data { return try Config(json: data) }
        let exists = (try? FileManager.default.attributesOfItem(atPath: configURL.path)) != nil
        if loaded || exists { throw ConfigError("The file is missing or can't be read.") }
        return Config()
    }

    private func change(_ edit: (inout Config) -> Void) {
        // Pick up an edit made a moment ago instead of overwriting it.
        reload()
        if let configError { return onError("Fix \(configURL.path) first. \(configError)") }
        let old = config
        edit(&config)
        do { try save() } catch {
            config = old
            onError("Couldn't save \(configURL.path): \(error.localizedDescription)")
        }
        configChanged()
    }

    /// Writes through a symlink: replacing the link itself would cut the file off from dotfiles.
    func save() throws {
        let target = configURL.resolvingSymlinksInPath()
        try FileManager.default.createDirectory(
            at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        let data = try config.json()
        try data.write(to: target, options: .atomic)
        configData = data
    }

    private func configChanged() {
        let ids = Set(config.folders.map(\.id))
        states = states.filter { ids.contains($0.key) }
        links = links.filter { ids.contains($0.key) }
        onConfig(config)
        apply()
        Task { await refreshAgents() }
    }

    // MARK: launchd

    /// Waits for all queued operations.
    func settle() async { await queue.value }

    /// Brings launchd in line with the config. Operations run strictly in order, and the wanted
    /// state is computed when one runs, so rapid clicks are safe.
    func apply(restarting: Set<Folder.ID> = []) {
        guard loaded else { return }
        for id in restarting where states[id] != nil { states[id] = .starting }
        pending += 1
        onChange()
        let previous = queue
        queue = Task {
            await previous.value
            if !restarting.isEmpty { environment = [:] }
            let path = await loginEnvironment()["PATH"] ?? ""
            let (jobs, untouched) = wantedJobs(path: path)
            let forced = Set(config.folders.filter { restarting.contains($0.id) }
                .map { LaunchJob.label(prefix: prefix, folder: $0) })
            let errors = await Task.detached { [prefix] () -> [String] in
                var errors: [String] = []
                func attempt(_ work: () throws -> Void) {
                    do { try work() } catch { errors.append(error.localizedDescription) }
                }
                let known = Set(jobs.map(\.label)).union(untouched)
                for label in LaunchJob.installedLabels(prefix: prefix) where !known.contains(label) {
                    attempt { try LaunchJob(label: label).uninstall() }
                }
                for job in jobs {
                    let reachable = job.workingDirectory.map { FileManager.default.fileExists(atPath: $0) } ?? true
                    if !reachable {
                        attempt { try job.unload() }
                    } else if forced.contains(job.label) || !job.isUpToDate || !job.status.loaded {
                        attempt { try job.install() }
                    }
                }
                return errors
            }.value
            pending -= 1
            if !errors.isEmpty { onError(errors.joined(separator: "\n")) }
            await refreshStates()
        }
    }

    /// What should run, and labels to leave alone because their CLI is missing right now.
    private func wantedJobs(path: String) -> (jobs: [LaunchJob], untouched: Set<String>) {
        var jobs: [LaunchJob] = []
        var untouched: Set<String> = []
        for folder in config.folders where folder.enabled && !suspended.contains(folder.id) {
            let label = LaunchJob.label(prefix: prefix, folder: folder)
            guard let agent = agent(of: folder), let executable = executable(agent) else {
                untouched.insert(label)
                continue
            }
            jobs.append(LaunchJob(
                label: label, command: [executable] + agent.serverArguments(folder.settings),
                workingDirectory: folder.path, path: path))
        }
        if config.keepAwake, !jobs.isEmpty {
            jobs.append(LaunchJob(label: "\(prefix).keep-awake", command: ["/usr/bin/caffeinate", "-i"]))
        }
        return (jobs, untouched)
    }

    // MARK: Watching

    /// The interface is English whatever the system language is.
    private static let englishDate = Date.FormatStyle.dateTime.day().month(.wide).year().hour().minute()
        .locale(Locale(identifier: "en_GB"))

    func refreshStates() async {
        for folder in config.folders {
            guard pending == 0, let agent = agent(of: folder) else { return }
            let label = LaunchJob.label(prefix: prefix, folder: folder)
            let online = online
            let login = logins[folder.agent] ?? .unknown
            let (state, link) = await Task.detached {
                let job = LaunchJob(label: label)
                let facts = FolderState.Facts(
                    enabled: folder.enabled, exists: FileManager.default.fileExists(atPath: folder.path),
                    online: online, status: job.status, log: RunLog(contentsOf: job.logURL), login: login)
                let link = facts.log.runs.reversed().lazy.compactMap { agent.link(log: $0.output) }.first
                return (FolderState(facts, agent: agent), link)
            }.value
            // The folder may have been removed, turned off or restarted while launchd was asked.
            guard pending == 0, config.folders.contains(folder) else { return }
            links[folder.id] = link ?? links[folder.id]
            transition(folder, to: state)
        }
    }

    private func transition(_ folder: Folder, to state: FolderState) {
        let old = states[folder.id]
        guard old != state else { return }
        states[folder.id] = state
        onChange()
        if old == .missing || (state == .missing && old != nil) { apply() }
        if case .failing(let line) = state {
            if case .failing = old {} else { notify("\(folder.name): server is failing", line ?? "Open the afkd menu") }
        }
        if old == .working { Task { await refreshAgents() } }
    }

    private func networkChanged(online: Bool) {
        let returned = online && !self.online
        self.online = online
        guard returned else { return }
        Task {
            // A live server reconnects by itself, its sessions must not be cut.
            await refreshStates()
            restartBroken { _ in true }
        }
    }

    private func restartBroken(where matches: (Folder) -> Bool) {
        let broken = config.folders.filter {
            guard $0.enabled, matches($0) else { return false }
            return switch state(of: $0) {
            case .failing, .stopped, .starting, .offline: true
            default: false
            }
        }
        if !broken.isEmpty { apply(restarting: Set(broken.map(\.id))) }
    }

    func refreshAgents() async {
        let environment = await loginEnvironment()
        for agent in Agents.all {
            guard let executable = executable(agent) else { continue }
            let old = logins[agent.id]
            let new = await Task.detached {
                agent.loginState(executable: executable, environment: environment)
            }.value
            logins[agent.id] = new
            loginChanged(agent, from: old, to: new)
        }
        for agent in Agents.machine {
            guard let executable = executable(agent) else { continue }
            let running = await Task.detached {
                agent.isRunning(executable: executable, environment: environment)
            }.value
            if running { runningMachineAgents.insert(agent.id) } else { runningMachineAgents.remove(agent.id) }
        }
        onChange()
    }

    private func loginChanged(_ agent: any Agent, from old: LoginState?, to new: LoginState) {
        switch (old, new) {
        case (.needed, .needed): break
        case (_, .needed(let reason)):
            if hasEnabled { notify("\(agent.name): sign-in needed", "Reason: \(reason)") }
        case (.needed, .ok):
            Task {
                await refreshStates()
                restartBroken { $0.agent == agent.id }
            }
        default: break
        }
        if case .ok(_, let expires?) = new, hasEnabled, expires.timeIntervalSinceNow < 3 * 86400 {
            let key = "expiryNotified.\(agent.id)"
            guard UserDefaults.standard.object(forKey: key) as? Date != expires else { return }
            UserDefaults.standard.set(expires, forKey: key)
            notify("\(agent.name): sign-in expires soon",
                   "You are signed in until \(expires.formatted(Self.englishDate))")
        }
    }

    func runMachineAgent(_ agent: any MachineAgent, _ arguments: [String]) {
        guard let executable = executable(agent) else { return }
        Task {
            let environment = await loginEnvironment()
            _ = await Task.detached { Shell.run(executable, arguments, environment: environment) }.value
            await refreshAgents()
        }
    }

    // MARK: Diagnostics

    /// Text to send to whoever will fix it. Contains no email or organization.
    func diagnostics() async -> String {
        await refreshStates()
        await refreshAgents()
        let environment = await loginEnvironment()
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
        let system = ProcessInfo.processInfo.operatingSystemVersion
        var lines = [
            "afkd \(version), macOS \(system.majorVersion).\(system.minorVersion).\(system.patchVersion)",
            "Network: \(online ? "up" : "down"). Keep awake: \(config.keepAwake ? "yes" : "no")",
        ]
        if let configError { lines.append("Config: \(configError)") }
        for agent in Agents.all {
            guard let executable = executable(agent) else {
                lines.append("\(agent.name): not found")
                continue
            }
            let output = await Task.detached {
                Shell.run(executable, agent.versionArguments, environment: environment).output
            }.value
            lines.append("\(agent.name): \(output.trimmingCharacters(in: .whitespacesAndNewlines)), \(executable)")
            lines.append("Sign-in: \((logins[agent.id] ?? .unknown).summary)")
        }
        lines.append("PATH: \(environment["PATH"] ?? "?")")
        for folder in config.folders {
            let state = state(of: folder)
            lines.append("\n## \(folder.path)")
            lines.append("State: \(state.title)" + (state.explanation.map { ". \($0)" } ?? ""))
            lines.append("Arguments: \(agent(of: folder)?.serverArguments(folder.settings).joined(separator: " ") ?? "?")")
            lines += RunLog.tail(of: logURL(of: folder)).split(separator: "\n").suffix(30).map(String.init)
        }
        return lines.joined(separator: "\n")
    }
}
