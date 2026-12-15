import AppKit
import Foundation
import SwiftUI

@MainActor
final class AppModel: ObservableObject {
    @Published private(set) var snapshot: UsageSnapshot?
    @Published private(set) var errorMessage: String?
    @Published private(set) var isLoading = false
    @Published private(set) var lastUpdated: Date?
    @Published private(set) var authSourceLabel = "本机 Cursor"
    @Published var showsRemaining = UserDefaults.standard.bool(forKey: "showsRemaining")
    @Published private(set) var cycleTokenText = "—"
    @Published private(set) var todayTokenText = "—"

    private var panelOpen = false
    private var pollTask: Task<Void, Never>?
    private let client = UsageAPIClient()

    var usageModeLabel: String {
        showsRemaining ? "剩余" : "已使用"
    }

    var statusTitle: String {
        guard let snapshot else { return usageModeLabel }
        let cursor = snapshot.rings.first(where: { $0.id == "cursor" }) ?? snapshot.rings.first
        guard let cursor else { return usageModeLabel }
        return "\(usageModeLabel) \(Self.percentText(displayedPercent(cursor.percent)))"
    }

    func displayedPercent(_ used: Double) -> Double {
        showsRemaining ? max(0, 100 - used) : used
    }

    func toggleUsageDisplay() {
        showsRemaining.toggle()
        UserDefaults.standard.set(showsRemaining, forKey: "showsRemaining")
    }

    static func percentText(_ value: Double) -> String {
        if value < 10 {
            return String(format: "%.1f%%", value)
        }
        return "\(Int(value.rounded()))%"
    }

    init() {
        startBackgroundPoll()
        Task { await refresh(reason: .launch) }
        if CommandLine.arguments.contains("--window") {
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 400_000_000)
                PreviewPanelController.shared.show(model: self)
            }
        }
    }

    func panelDidOpen() {
        panelOpen = true
        Task { await refresh(reason: .panelOpen) }
    }

    func panelDidClose() {
        panelOpen = false
    }

    func refreshFromUser() {
        Task { await refresh(reason: .manual) }
    }


    func exportScreenshotIfRequested() {
        guard let index = CommandLine.arguments.firstIndex(of: "--screenshot"),
              index + 1 < CommandLine.arguments.count else { return }
        let path = CommandLine.arguments[index + 1]
        let view = UsagePanelView(model: self)
            .frame(width: 340)
            .padding(8)
            .background(Color(nsColor: .windowBackgroundColor))
        let renderer = ImageRenderer(content: view)
        renderer.scale = 2
        guard let image = renderer.nsImage,
              let tiff = image.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff),
              let png = rep.representation(using: .png, properties: [:]) else {
            fputs("screenshot export failed\n", stderr)
            return
        }
        do {
            try png.write(to: URL(fileURLWithPath: path))
            fputs("screenshot_written\n", stderr)
        } catch {
            fputs("screenshot write error\n", stderr)
        }
    }

    func quit() {
        pollTask?.cancel()
        NSApp.terminate(nil)
    }

    func openDashboard() {
        if let url = URL(string: "https://cursor.com/dashboard?tab=usage") {
            NSWorkspace.shared.open(url)
        }
    }

    private func startBackgroundPoll() {
        pollTask?.cancel()
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 10 * 60 * 1_000_000_000)
                guard let self, !Task.isCancelled else { return }
                await self.refresh(reason: .poll)
            }
        }
    }

    private func loadTokenTotals(cookie: String, snapshot: UsageSnapshot) async {
        guard let start = snapshot.billingCycleStart else {
            cycleTokenText = "—"
            todayTokenText = "—"
            return
        }
        let totals = await client.fetchTokenTotals(cookie: cookie, cycleStart: start, cycleEnd: snapshot.billingCycleEnd)
        cycleTokenText = totals.cycle.map(TokenUsage.format) ?? "—"
        todayTokenText = totals.today.map(TokenUsage.format) ?? "—"
    }

    private enum RefreshReason {
        case launch, panelOpen, manual, poll
    }

    private func refresh(reason: RefreshReason) async {
        if reason == .poll, panelOpen {
            // still refresh while open
        }
        isLoading = true
        defer { isLoading = false }

        switch SessionResolver.resolve() {
        case let .failure(failure):
            snapshot = nil
            cycleTokenText = "—"
            todayTokenText = "—"
            errorMessage = failure.message
            return
        case let .success(session):
            authSourceLabel = "本机 Cursor"
            do {
                let next = try await client.fetch(cookie: session.cookie, emailHint: session.email)
                snapshot = next
                errorMessage = nil
                lastUpdated = Date()
                await loadTokenTotals(cookie: session.cookie, snapshot: next)
                exportScreenshotIfRequested()
                if CommandLine.arguments.contains("--screenshot") {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { NSApp.terminate(nil) }
                }
            } catch let error as UsageAPIError {
                snapshot = nil
                cycleTokenText = "—"
                todayTokenText = "—"
                errorMessage = error.message
            } catch {
                snapshot = nil
                cycleTokenText = "—"
                todayTokenText = "—"
                errorMessage = "拉取用量失败，请稍后重试。"
            }
        }
    }
}
