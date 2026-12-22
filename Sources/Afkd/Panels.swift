import AppKit
import CoreImage.CIFilterBuiltins
import SwiftUI

/// Обычное окно со SwiftUI внутри. Живёт, пока открыто.
@MainActor
final class PanelWindow: NSObject, NSWindowDelegate {
    private static var open: Set<PanelWindow> = []
    private let window: NSWindow

    static func show(title: String, @ViewBuilder content: (_ close: @escaping () -> Void) -> some View) {
        let panel = PanelWindow(title: title)
        let hosting = NSHostingController(rootView: content { [weak panel] in panel?.window.close() })
        panel.window.contentViewController = hosting
        panel.window.setContentSize(hosting.view.fittingSize)
        panel.window.center()
        open.insert(panel)
        Foreground.enter()
        panel.window.orderFrontRegardless()
        panel.window.makeKey()
    }

    private init(title: String) {
        window = NSWindow(contentRect: .zero, styleMask: [.titled, .closable], backing: .buffered, defer: false)
        super.init()
        window.title = title
        window.isReleasedWhenClosed = false
        window.delegate = self
    }

    func windowWillClose(_ notification: Notification) {
        Foreground.leave()
        Self.open.remove(self)
    }
}

struct QRView: View {
    let link: URL

    var body: some View {
        VStack(spacing: 16) {
            if let image = Self.image(link.absoluteString) {
                Image(nsImage: image).interpolation(.none).resizable().frame(width: 240, height: 240)
                    .padding(12).background(.white, in: .rect(cornerRadius: 12))
            }
            Text("Наведите камеру телефона: папка откроется в приложении Claude.")
                .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
        }
        .padding(24)
        .frame(width: 320)
    }

    static func image(_ text: String) -> NSImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        guard let output = filter.outputImage,
              let image = CIContext().createCGImage(output, from: output.extent) else { return nil }
        return NSImage(cgImage: image, size: output.extent.size)
    }
}

struct FolderSettingsView: View {
    let folder: Folder
    let save: (FolderSettings) -> Void
    let close: () -> Void
    @State private var settings: FolderSettings

    init(folder: Folder, save: @escaping (FolderSettings) -> Void, close: @escaping () -> Void) {
        self.folder = folder
        self.save = save
        self.close = close
        _settings = State(initialValue: folder.settings)
    }

    var body: some View {
        VStack(spacing: 0) {
            Form {
                TextField("Имя на телефоне", text: $settings.name, prompt: Text(folder.name))
                Picker("Новые сессии", selection: $settings.separateWorktrees) {
                    Text("в общей папке").tag(false)
                    Text("каждая в своём git worktree").tag(true)
                }
                .disabled(!folder.isInGit)
                Picker("Разрешения", selection: $settings.permissions) {
                    Text("как в настройках Claude Code").tag(FolderSettings.Permissions.standard)
                    Text("править файлы без вопросов").tag(FolderSettings.Permissions.acceptEdits)
                    Text("только план, без правок").tag(FolderSettings.Permissions.plan)
                    Text("автоматический режим").tag(FolderSettings.Permissions.auto)
                }
                Text("После сохранения сервер перезапустится. Настройки действуют на новые сессии.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            .formStyle(.grouped)
            HStack {
                Spacer()
                Button("Отмена", action: close).keyboardShortcut(.cancelAction)
                Button("Сохранить") {
                    settings.name = settings.name.trimmingCharacters(in: .whitespacesAndNewlines)
                    save(settings)
                    close()
                }
                .keyboardShortcut(.defaultAction)
            }
            .padding([.horizontal, .bottom], 20)
        }
        .frame(width: 480)
    }
}
