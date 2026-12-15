import SwiftUI

struct UsagePanelView: View {
    @ObservedObject var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            header
            if let message = model.errorMessage {
                errorCard(message)
            } else if let snapshot = model.snapshot {
                usageModeNote
                ringsRow(snapshot.rings)
                tokenStats
                resetBlock(snapshot.resetLines)
            } else if model.isLoading {
                HStack {
                    ProgressView()
                    Text("正在拉取用量…")
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 24)
            } else {
                Text("暂无数据")
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 24)
            }
            Divider()
            footer
        }
        .padding(16)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Cursor 用量")
                    .font(.headline)
                HStack(spacing: 6) {
                    if let plan = model.snapshot?.planName {
                        Text(plan)
                            .font(.caption)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.accentColor.opacity(0.15))
                            .clipShape(Capsule())
                    }
                    if let email = model.snapshot?.email {
                        Text(email)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
            }
            Spacer()
            if model.isLoading {
                ProgressView()
                    .controlSize(.small)
            }
        }
    }

    private func errorCard(_ message: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(message, systemImage: "exclamationmark.triangle.fill")
                .foregroundStyle(.red)
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)
            Text("不会显示猜测数值。")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.red.opacity(0.08))
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }

    private var usageModeNote: some View {
        Button(action: { model.toggleUsageDisplay() }) {
            Text(model.usageModeLabel)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .buttonStyle(.plain)
        .help("点击切换已使用 / 剩余")
    }

    private func ringsRow(_ rings: [UsageRing]) -> some View {
        HStack(spacing: 12) {
            ForEach(rings) { ring in
                Button(action: { model.toggleUsageDisplay() }) {
                    RingCard(
                        ring: ring,
                        displayedPercent: model.displayedPercent(ring.percent),
                        modeLabel: model.usageModeLabel
                    )
                }
                .buttonStyle(.plain)
                .frame(maxWidth: .infinity)
                .help("点击切换已使用 / 剩余")
            }
        }
    }

    private var tokenStats: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Total tokens: \(model.cycleTokenText)")
            Text("Today tokens: \(model.todayTokenText)")
        }
        .font(.callout)
        .monospacedDigit()
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func resetBlock(_ lines: [String]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(lines, id: \.self) { line in
                Text(line)
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            if let updated = model.lastUpdated {
                Text("更新于 \(timeFormatter.string(from: updated)) · \(model.authSourceLabel)")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
        }
    }

    private var footer: some View {
        HStack(spacing: 12) {
            Button("刷新") { model.refreshFromUser() }
                .keyboardShortcut("r", modifiers: [.command])
            Spacer()
            Button("仪表盘") { model.openDashboard() }
            Button("退出") { model.quit() }
                .keyboardShortcut("q", modifiers: [.command])
        }
        .buttonStyle(.borderless)
        .font(.callout)
    }

    private var timeFormatter: DateFormatter {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.timeZone = TimeZone(identifier: "Asia/Shanghai")
        f.dateFormat = "HH:mm:ss"
        return f
    }
}

struct RingCard: View {
    var ring: UsageRing
    var displayedPercent: Double
    var modeLabel: String

    var body: some View {
        VStack(spacing: 8) {
            ZStack {
                Circle()
                    .stroke(Color.primary.opacity(0.08), lineWidth: 8)
                Circle()
                    .trim(from: 0, to: CGFloat(min(max(displayedPercent / 100.0, 0), 1)))
                    .stroke(toneColor, style: StrokeStyle(lineWidth: 8, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                Text(percentText)
                    .font(.system(.title3, design: .rounded).weight(.semibold))
                    .monospacedDigit()
            }
            .frame(width: 72, height: 72)
            Text(ring.title)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .padding(.vertical, 4)
        .accessibilityLabel("\(ring.title) \(modeLabel) \(percentText)")
    }

    private var percentText: String {
        AppModel.percentText(displayedPercent)
    }

    private var toneColor: Color {
        switch UsageTone.tone(for: ring.percent) {
        case .normal: return Color(red: 0.20, green: 0.78, blue: 0.45)
        case .warning: return Color(red: 0.95, green: 0.70, blue: 0.15)
        case .danger: return Color(red: 0.95, green: 0.30, blue: 0.28)
        }
    }
}
