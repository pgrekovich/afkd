import AppKit

/// Приложение без значка в доке не получает фокус по `activate`: окно видно, а клавиши уходят
/// в прежнюю программу. Поэтому, пока открыто хоть одно окно, оно становится обычным.
/// Вызывать `enter` надо прямо в обработчике щелчка: через секунду система фокус уже не отдаст.
@MainActor
enum Foreground {
    private static var windows = 0

    static func enter() {
        windows += 1
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        // Смена режима доходит до системы не сразу, и первую активацию она может отклонить.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
            if windows > 0, !NSApp.isActive { NSApp.activate(ignoringOtherApps: true) }
        }
    }

    static func leave() {
        windows -= 1
        if windows == 0 { NSApp.setActivationPolicy(.accessory) }
    }

    static func run<T>(_ modal: () -> T) -> T {
        enter()
        defer { leave() }
        return modal()
    }
}
