import AppKit
import Carbon
import SwiftTerm

/// Окно с настоящим терминалом: на вопросы CLI отвечает пользователь, приложение только смотрит.
@MainActor
final class TerminalWindow: NSObject, NSWindowDelegate, LocalProcessTerminalViewDelegate {
    struct Command {
        let title: String
        let hint: String
        let executable: String
        let arguments: [String]
        let environment: [String: String]
        let directory: String
        /// По экрану видно, что цель достигнута, и процесс можно остановить.
        /// nil: цель достигнута, когда команда сама завершилась успешно.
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
    /// Раскладка пользователя, пока вместо неё включена латинская: иначе на вопрос (y/n)
    /// клавиша y в русской раскладке отвечает «н».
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
            // Две строки всегда: подсказка меняется, а окно прыгать не должно.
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
        // Обработчик зовётся из потока разбора, экран читаем уже на главном.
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

    /// Текст берётся с экрана, а не из потока: CLI расставляет слова командами курсора.
    private func checkScreen() {
        guard !passed, let isDone = command.isDone,
              isDone(String(decoding: terminal.getBufferAsData(), as: UTF8.self)) else { return }
        passed = true
        hint.stringValue = "Готово. Осталось пару секунд…"
        stop()
    }

    /// Просит команду завершиться как по Ctrl-C, через 10 секунд завершает силой.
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
            hint.stringValue = "Не получилось: команда завершилась раньше времени, причина в окне ниже. "
                + "Закройте окно и попробуйте ещё раз."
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
