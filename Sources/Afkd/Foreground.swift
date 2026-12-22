import AppKit

/// An app without a Dock icon gets no focus from `activate`: the window shows, but keys go
/// to the previous app. So while any window is open, this becomes a regular app.
/// Call `enter` right in the click handler: a second later the system no longer gives focus.
@MainActor
enum Foreground {
    private static var windows = 0

    static func enter() {
        windows += 1
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        // The mode change takes a moment to register, and the first activation may be refused.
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
