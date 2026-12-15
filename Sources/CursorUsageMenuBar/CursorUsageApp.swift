import SwiftUI
import AppKit

@main
struct CursorUsageApp: App {
    @StateObject private var model = AppModel()

    var body: some Scene {
        MenuBarExtra {
            UsagePanelView(model: model)
                .frame(width: 320)
                .onAppear { model.panelDidOpen() }
                .onDisappear { model.panelDidClose() }
        } label: {
            HStack(spacing: 4) {
                Image(nsImage: Self.menuBarIcon)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 16, height: 16)
                Text(model.statusTitle)
                    .monospacedDigit()
            }
            .help("Cursor 自家模型\(model.usageModeLabel)")
        }
        .menuBarExtraStyle(.window)
    }

    private static let menuBarIcon: NSImage = {
        let image: NSImage
        if let url = Bundle.main.url(forResource: "CursorMenuIcon", withExtension: "png"),
           let loaded = NSImage(contentsOf: url) {
            image = loaded
        } else {
            image = NSWorkspace.shared.icon(forFile: "/Applications/Cursor.app")
        }
        image.size = NSSize(width: 16, height: 16)
        return image
    }()
}

@MainActor
final class PreviewPanelController {
    static let shared = PreviewPanelController()
    private var window: NSWindow?

    func show(model: AppModel) {
        let root = UsagePanelView(model: model)
            .frame(minWidth: 340, minHeight: 420)
        let view = NSHostingView(rootView: root)
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 360, height: 460),
            styleMask: [.titled, .closable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.title = "Cursor 用量"
        window.contentView = view
        window.isReleasedWhenClosed = false
        window.center()
        window.makeKeyAndOrderFront(nil)
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        model.panelDidOpen()
        self.window = window
    }
}
