import AppKit
import SwiftUI

struct MenuBarPanel: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openWindow) private var openWindow
    @EnvironmentObject private var store: LimitStore

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Limit Lens")
                    .font(.headline)

                Spacer()

                Button {
                    Task { await store.refreshNow() }
                } label: {
                    Label("Refresh", systemImage: "arrow.clockwise")
                }
                .buttonStyle(.borderless)
                .disabled(store.isRefreshing)
                .help("Refresh now")
                .accessibilityLabel("Refresh")
                .accessibilityHint("Checks Codex and Claude usage limits now")
                .accessibilityIdentifier("menu-refresh-limits-button")
            }

            SuggestedRouteMini(
                route: store.suggestedRoute,
                showsDemoControls: store.isDemoMode,
                notificationStatusMessage: store.notificationStatusMessage,
                showsNotificationSettingsAction: store.showsNotificationSettingsAction,
                onSimulateLimitPressure: store.simulateDemoLimitPressure,
                onSimulateResetAvailable: store.simulateDemoResetAvailable,
                onOpenNotificationSettings: store.openNotificationSettings
            )

            ForEach([store.codex, store.claude], id: \.provider) { snapshot in
                TimelineView(.periodic(from: .now, by: 30)) { timeline in
                    MiniProvider(snapshot: snapshot, staleReading: LimitFormatters.staleReading(snapshot, at: timeline.date))
                }
            }

            Divider()

            HStack(spacing: 10) {
                TimelineView(.periodic(from: .now, by: 1)) { timeline in
                    let text = updatedText(relativeTo: timeline.date)
                    Text(text)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .help(text)
                }

                Spacer()

                HStack(spacing: 8) {
                    Button {
                        openMainWindowFromPopup()
                    } label: {
                        Label("Details", systemImage: "sidebar.right")
                    }
                    .help("Open details")
                    .accessibilityLabel("Open details")
                    .accessibilityIdentifier("open-main-window-button")

                    Button(role: .destructive) {
                        store.quitApplication()
                    } label: {
                        Label("Quit", systemImage: "power")
                    }
                    .help("Quit Limit Lens")
                    .accessibilityLabel("Quit Limit Lens")
                    .accessibilityHint("Removes Limit Lens from the menu bar")
                    .accessibilityIdentifier("quit-limit-lens-menu-button")
                }
                .font(.caption)
                .fixedSize(horizontal: true, vertical: false)
                .controlSize(.small)
                .buttonStyle(.bordered)
            }
        }
        .padding(16)
        .accessibilityIdentifier("menu-bar-panel")
    }

    private func openMainWindowFromPopup() {
        let popupWindow = NSApp.keyWindow
        openWindow(id: "main")
        dismiss()
        focusMainWindowSoon(closing: popupWindow)
    }

    private func updatedText(relativeTo referenceDate: Date) -> String {
        if [store.codex, store.claude].contains(where: {
            LimitFormatters.staleReading($0, at: referenceDate) != nil
        }) {
            return "Stale data"
        }
        return LimitFormatters.updatedText(lastUpdatedAt, relativeTo: referenceDate)
    }

    private var lastUpdatedAt: Date? {
        [store.codex.updatedAt, store.claude.updatedAt]
            .compactMap { $0 }
            .max()
    }

    private func focusMainWindowSoon(closing popupWindow: NSWindow?) {
        DispatchQueue.main.async {
            closePopupIfNeeded(popupWindow)
            focusMainWindow()
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
            closePopupIfNeeded(popupWindow)
            focusMainWindow()
        }
    }

    private func closePopupIfNeeded(_ window: NSWindow?) {
        guard let window, window.title != "Limit Lens" else {
            return
        }

        window.orderOut(nil)
    }

    private func focusMainWindow() {
        NSApp.activate(ignoringOtherApps: true)

        guard let window = NSApp.windows.first(where: { $0.identifier == LimitWindowIdentifiers.main }) else {
            return
        }

        window.deminiaturize(nil)
        window.makeKeyAndOrderFront(nil)
        window.orderFrontRegardless()
    }
}

private struct MiniProvider: View {
    var snapshot: ProviderSnapshot
    let staleReading: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Label(snapshot.provider.rawValue, systemImage: snapshot.provider.systemImage)
                    .font(.subheadline.weight(.semibold))

                Spacer()

                Text(primaryValue)
                    .font(.caption.monospacedDigit().weight(.medium))
                    .foregroundStyle(primaryValue == "--" ? .secondary : .primary)
            }

            if let staleReading {
                Label(staleReading, systemImage: "clock.badge.exclamationmark")
                    .font(.caption.weight(.medium))
                    .fixedSize(horizontal: false, vertical: true)
            }

            if let window = primaryWindow, let used = window.usedPercent {
                ProgressView(value: max(0, min(used / 100, 1)))
                    .tint(LimitTheme.usageColor(for: used))
                    .accessibilityLabel("\(snapshot.provider.rawValue) weekly usage")
                    .accessibilityValue(LimitFormatters.percentString(used))
                Text(
                    LimitFormatters.exactResetText(
                        window.resetsAt,
                        windowLabel: weeklyLabel(for: window),
                        durationMinutes: window.durationMinutes
                    )
                )
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            } else {
                Text(weeklyFallbackText)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                    .help(weeklyFallbackText)
            }
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(snapshot.provider.rawValue) menu summary")
        .accessibilityValue(accessibilitySummary)
        .accessibilityIdentifier("menu-summary-\(snapshot.provider.rawValue.lowercased())")
    }

    private var primaryWindow: LimitWindow? {
        let windows = snapshot.buckets.flatMap(\.windows)
        return windows.first { window in
            window.label.localizedCaseInsensitiveContains("Weekly")
                || window.durationMinutes == 10_080
        }
    }

    private var primaryValue: String {
        guard let used = primaryWindow?.usedPercent else {
            return "--"
        }

        return LimitFormatters.percentString(used)
    }

    private var weeklyFallbackText: String {
        switch snapshot.state {
        case .ready:
            if primaryWindow == nil {
                return "Weekly window unavailable"
            }

            return "Weekly percentage unavailable"
        default:
            return snapshot.detail
        }
    }

    private var accessibilitySummary: String {
        let status = staleReading ?? snapshot.state.label
        guard let window = primaryWindow else {
            return "\(status). \(weeklyFallbackText)"
        }

        let usage = window.usedPercent.map { "\(LimitFormatters.percentString($0)) used" } ?? "usage not reported"
        let reset = LimitFormatters.exactResetText(
            window.resetsAt,
            windowLabel: weeklyLabel(for: window),
            durationMinutes: window.durationMinutes
        )

        return "\(status). \(weeklyLabel(for: window)) \(usage). \(reset)"
    }

    private func weeklyLabel(for window: LimitWindow) -> String {
        if window.label.localizedCaseInsensitiveContains("all-model") {
            return "Weekly all-model"
        }

        return "Weekly"
    }

}
