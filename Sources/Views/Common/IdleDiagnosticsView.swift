import SwiftUI
#if canImport(AppKit)
import AppKit
#endif

/// Live verification HUD displaying real-time CoreGraphics `kCGAnyInputEventType` counters,
/// configured idle thresholds, active timer state, idle classification, and recent decision logs.
/// Refreshes every second only while visible on screen.
public struct IdleDiagnosticsView: View {
    @Environment(IdleDetectionManager.self) private var idleManager
    @Environment(TimerManager.self) private var timerManager

    public let isStandaloneWindow: Bool

    public init(isStandaloneWindow: Bool = false) {
        self.isStandaloneWindow = isStandaloneWindow
    }

    public var body: some View {
        TimelineView(.periodic(from: .now, by: 1.0)) { context in
            let snap = idleManager.captureDiagnosticsSnapshot(now: context.date)
            content(snapshot: snap)
        }
        .background(isStandaloneWindow ? AppColors.background : Color.clear)
        .frame(
            minWidth: isStandaloneWindow ? 460 : nil,
            idealWidth: isStandaloneWindow ? 520 : nil,
            minHeight: isStandaloneWindow ? 480 : nil,
            idealHeight: isStandaloneWindow ? 560 : nil
        )
    }

    @ViewBuilder
    private func content(snapshot: IdleDiagnosticsSnapshot) -> some View {
        VStack(alignment: .leading, spacing: AppSpacing.md) {
            if isStandaloneWindow {
                HStack {
                    Label("Idle Detection Diagnostics", systemImage: "waveform.path.ecg")
                        .font(AppTypography.heading)
                    Spacer()
                    statusBadge(snapshot: snapshot)
                }
            }

            // Live Summary Metrics Grid
            VStack(spacing: AppSpacing.sm) {
                HStack(spacing: AppSpacing.md) {
                    metricBox(
                        title: "Seconds Since Last Input",
                        value: String(format: "%.1f s", snapshot.rawAnyInputIdleSeconds),
                        subtitle: "kCGAnyInputEventType (0x\(String(snapshot.queriedEventTypeRawValue, radix: 16).uppercased()))",
                        accent: snapshot.rawAnyInputIdleSeconds < 10 ? AppColors.success : .primary
                    )

                    metricBox(
                        title: "Configured Threshold",
                        value: "\(snapshot.thresholdMinutes) min",
                        subtitle: "\(Int(snapshot.thresholdSeconds)) s",
                        accent: .primary
                    )
                }

                HStack(spacing: AppSpacing.md) {
                    metricBox(
                        title: "Timer Status",
                        value: timerStatusTitle(snapshot),
                        subtitle: timerStatusSubtitle,
                        accent: snapshot.isTimerRunning ? AppColors.togglMagenta : .secondary
                    )

                    metricBox(
                        title: "Detector State",
                        value: snapshot.considersUserIdle ? "IDLE (Triggers)" : "ACTIVE (Not Idle)",
                        subtitle: String(format: "Effective: %.1fs / %.0fs", snapshot.effectiveIdleSeconds, snapshot.thresholdSeconds),
                        accent: snapshot.considersUserIdle ? AppColors.warning : AppColors.success
                    )
                }
            }

            // Breakdown by input stream so keyboard, mouse move, clicks & scroll resets are observable live
            if let m = snapshot.mouseMoveIdleSeconds,
               let c = snapshot.mouseClickIdleSeconds,
               let k = snapshot.keyDownIdleSeconds,
               let s = snapshot.scrollIdleSeconds {
                HStack(spacing: AppSpacing.md) {
                    miniInputCounter(label: "Mouse Move", seconds: m)
                    miniInputCounter(label: "Mouse Click", seconds: c)
                    miniInputCounter(label: "Key Press", seconds: k)
                    miniInputCounter(label: "Scroll", seconds: s)
                }
                .padding(10)
                .frame(maxWidth: .infinity)
                .background(AppColors.insetBackground)
                .clipShape(RoundedRectangle(cornerRadius: AppSpacing.radiusButton))
            }

            // Progress bar of effective idle vs configured threshold
            VStack(alignment: .leading, spacing: 4) {
                let progress = min(1.0, max(0.0, snapshot.effectiveIdleSeconds / max(1.0, snapshot.thresholdSeconds)))
                HStack {
                    Text("Idle Progress Toward Threshold")
                        .font(AppTypography.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text("\(Int(progress * 100))% • Enabled: \(snapshot.isEnabled ? "Yes" : "No") • Prompt Shown: \(snapshot.isPromptPresented ? "Yes" : "No")")
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(.secondary)
                }

                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        RoundedRectangle(cornerRadius: 4)
                            .fill(AppColors.insetBackground)
                        RoundedRectangle(cornerRadius: 4)
                            .fill(snapshot.considersUserIdle ? AppColors.warning : AppColors.billable)
                            .frame(width: geo.size.width * progress)
                    }
                }
                .frame(height: 8)
            }

            Text("Decision: \(snapshot.decisionReason)")
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(.secondary)
                .textSelection(.enabled)

            Divider()

            // Rolling Evaluation Log
            HStack {
                Text("Recent Poll & Event Log (\(idleManager.diagnosticLogs.count))")
                    .font(AppTypography.label)
                Spacer()

                Button("Evaluate Now") {
                    idleManager.evaluateIdleState(now: Date())
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Button("Copy Logs") {
                    #if canImport(AppKit)
                    let text = idleManager.diagnosticLogs.joined(separator: "\n")
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(text, forType: .string)
                    #endif
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Button("Clear") {
                    idleManager.clearDiagnosticLogs()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 4) {
                    if idleManager.diagnosticLogs.isEmpty {
                        Text("Waiting for next 15s poll or click 'Evaluate Now'...")
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .padding(8)
                    } else {
                        ForEach(idleManager.diagnosticLogs.prefix(40), id: \.self) { line in
                            Text(line)
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundStyle(line.contains("PROMPT_TRIGGERED") ? AppColors.warning : .secondary)
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }
                .padding(8)
            }
            .frame(minHeight: 140, maxHeight: isStandaloneWindow ? 240 : 170)
            .background(AppColors.insetBackground)
            .clipShape(RoundedRectangle(cornerRadius: AppSpacing.radiusButton))

            if let logURL = idleManager.diagnosticLogFileURL {
                Text("Log file: \(logURL.path)")
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }
        }
        .padding(isStandaloneWindow ? AppSpacing.lg : 0)
    }

    private func timerStatusTitle(_ snapshot: IdleDiagnosticsSnapshot) -> String {
        if snapshot.isTimerRunning { return "Running" }
        if snapshot.isTimerPaused { return "Paused" }
        return "Stopped"
    }

    private var timerStatusSubtitle: String {
        if timerManager.isRunning || timerManager.isPaused {
            return "Elapsed \(timerManager.formattedDuration)"
        }
        return "Start a timer to arm detector"
    }

    @ViewBuilder
    private func statusBadge(snapshot: IdleDiagnosticsSnapshot) -> some View {
        Text(snapshot.considersUserIdle ? "IDLE" : (snapshot.isTimerRunning ? "MONITORING" : "STANDBY"))
            .font(.system(size: 10, weight: .bold))
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .foregroundStyle(.white)
            .background(snapshot.considersUserIdle ? AppColors.warning : (snapshot.isTimerRunning ? AppColors.billable : Color.secondary))
            .clipShape(Capsule())
    }

    @ViewBuilder
    private func metricBox(title: String, value: String, subtitle: String, accent: Color) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(AppTypography.caption)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.system(size: 16, weight: .semibold, design: .monospaced))
                .foregroundStyle(accent)
            Text(subtitle)
                .font(.system(size: 10, design: .monospaced))
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(AppColors.insetBackground)
        .clipShape(RoundedRectangle(cornerRadius: AppSpacing.radiusButton))
    }

    @ViewBuilder
    private func miniInputCounter(label: String, seconds: TimeInterval) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
            Text(String(format: "%.1fs", seconds))
                .font(.system(size: 12, weight: .medium, design: .monospaced))
                .foregroundStyle(seconds < 5 ? AppColors.success : .primary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
