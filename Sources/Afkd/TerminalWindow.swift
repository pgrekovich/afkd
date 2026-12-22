import AppKit
import Carbon
import SwiftTerm

/// A window with a real terminal: the user answers the CLI, the app only watches.
@MainActor
final class TerminalWindow: NSObject, NSWindowDelegate, LocalProcessTerminalViewDelegate {
    struct Command {
        let title: String
        let hint: String
        let executable: String
        let arguments: [String]
        let environment: [String: String]
        let directory: String
        /// The screen shows that the goal is reached and the process can be stopped.
        /// nil: the goal is reached when the command exits successfully by itself.
        let isDone: ((String) -> Bool)?
    }

    private let command: Command
    private let window: NSWindow
    private let terminal: LocalProcessTerminalView
    private let hint: NSTextField
    private let finish: (Bool) -> Void
    private var passed = false
    private var exited = false
    private var closed = false
    /// The user's keyboard layout while a Latin one replaces it: otherwise the y key
    /// answers a (y/n) question with a letter from another alphabet.
    private var userLayout: TISInputSource?

    init(_ command: Command, finish: @escaping (Bool) -> Void) {
        self.command = command
        self.finish = finish
        terminal = LocalProcessTerminalView(frame: NSRect(x: 0, y: 0, width: 820, height: 440))
        hint = NSTextField(wrappingLabelWithString: command.hint)
        window = NSWindow(
            contentRect: .zero, styleMask: [.titled, .closable], backing: .buffered, defer: false)
        super.init()

        let content = NSView()
        for view in [hint, terminal] {
            view.translatesAutoresizingMaskIntoConstraints = false
            content.addSubview(view)
        }
        NSLayoutConstraint.activate([
            hint.topAnchor.constraint(equalTo: content.topAnchor, constant: 12),
            hint.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 12),
            hint.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -12),
            // Always two lines: the hint changes, the window must not jump.
            hint.heightAnchor.constraint(equalToConstant: 34),
            terminal.topAnchor.constraint(equalTo: hint.bottomAnchor, constant: 12),
            terminal.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 12),
            terminal.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -12),
            terminal.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -12),
            terminal.widthAnchor.constraint(equalToConstant: 820),
            terminal.heightAnchor.constraint(equalToConstant: 440),
        ])
        window.title = command.title
        window.contentView = content
        window.setContentSize(content.fittingSize)
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.center()

        terminal.processDelegate = self
        // The handler is called on the parser thread, the screen is read on the main one.
        terminal.setProcessOutputHandler { [weak self] in
            DispatchQueue.main.async { self?.checkScreen() }
        }
        var environment = command.environment
        environment["TERM"] = "xterm-256color"
        environment["COLORTERM"] = "truecolor"
        terminal.startProcess(
            executable: command.executable, args: command.arguments,
            environment: environment.map { "\($0.key)=\($0.value)" }, currentDirectory: command.directory)

        Foreground.enter()
        window.orderFrontRegardless()
        window.makeKey()
        window.makeFirstResponder(terminal)
        userLayout = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue()
        if let latin = TISCopyCurrentASCIICapableKeyboardInputSource()?.takeRetainedValue() {
            TISSelectInputSource(latin)
        }
    }

    /// Text comes from the screen, not the stream: the CLI places words with cursor commands.
    private func checkScreen() {
        guard !passed, let isDone = command.isDone,
              isDone(String(decoding: terminal.getBufferAsData(), as: UTF8.self)) else { return }
        passed = true
        hint.stringValue = "Done. Just a couple of seconds…"
        stop()
    }

    /// Asks the command to stop as Ctrl-C would, kills it after 10 seconds.
    private func stop() {
        let pid = terminal.process.shellPid
        guard !exited, pid > 0 else { return }
        kill(pid, SIGINT)
        DispatchQueue.main.asyncAfter(deadline: .now() + 10) { [weak self] in
            if let self, !exited { kill(pid, SIGKILL) }
        }
    }

    private func processExited(code: Int32?) {
        guard !exited else { return }
        exited = true
        if command.isDone == nil, code == 0 { passed = true }
        if passed || closed {
            window.orderOut(nil)
            complete()
        } else {
            hint.stringValue = "That didn't work: the command ended too early, the reason is below. "
                + "Close this window and try again."
        }
    }

    private func complete() {
        if let userLayout { TISSelectInputSource(userLayout) }
        Foreground.leave()
        finish(passed)
    }

    func windowWillClose(_ notification: Notification) {
        closed = true
        if exited { complete() } else { stop() }
    }

    func processTerminated(source: TerminalView, exitCode: Int32?) { processExited(code: exitCode) }
    func processFailedToStart(source: TerminalView, error: LocalProcessError) { processExited(code: nil) }
    func sizeChanged(source: LocalProcessTerminalView, newCols: Int, newRows: Int) {}
    func setTerminalTitle(source: LocalProcessTerminalView, title: String) {}
    func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {}
}
