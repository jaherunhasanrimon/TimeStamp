import SwiftUI
#if canImport(AppKit)
import AppKit
import UniformTypeIdentifiers
#endif

/// Payload representing a newly completed "At least" goal eligible for one-time celebration.
public struct GoalCelebrationPayload: Identifiable, Equatable {
    public let id: String
    public let goalId: UUID
    public let goalTitle: String
    public let iconName: String
    public let trackedDuration: TimeInterval
    public let targetDuration: TimeInterval
    public let cadence: GoalCadence
    public let currentStreak: Int
    public let bestStreak: Int

    public init(
        goal: Goal,
        trackedDuration: TimeInterval,
        streakInfo: GoalStreakManager.StreakInfo
    ) {
        self.id = "\(goal.id.uuidString)_\(GoalPeriodRecord.dateKey(Date()))"
        self.goalId = goal.id
        self.goalTitle = goal.title
        self.iconName = goal.iconName
        self.trackedDuration = trackedDuration
        self.targetDuration = goal.targetDuration
        self.cadence = goal.cadence
        self.currentStreak = streakInfo.currentStreak
        self.bestStreak = streakInfo.bestStreak
    }
}

/// Shareable dark-plum achievement card rendered cleanly to high-DPI PNG via `ImageRenderer`.
public struct GoalCelebrationShareCardView: View {
    public let payload: GoalCelebrationPayload

    public init(payload: GoalCelebrationPayload) {
        self.payload = payload
    }

    public var body: some View {
        let unit = GoalStreakManager.streakUnitLabel(for: payload.cadence, count: payload.currentStreak)

        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                ZStack {
                    Circle()
                        .fill(AppColors.success.opacity(0.18))
                        .frame(width: 34, height: 34)
                    Circle()
                        .stroke(AppColors.success, lineWidth: 1.75)
                        .frame(width: 34, height: 34)
                    Image(systemName: "checkmark")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(AppColors.success)
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text("GOAL COMPLETED")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(AppColors.success)
                        .tracking(1.0)
                    Text(payload.goalTitle)
                        .font(.system(size: 17, weight: .bold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                }

                Spacer()
            }

            HStack(spacing: 16) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("TRACKED TIME")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(.white.opacity(0.62))
                    Text("\(DateHelper.formatHumanDuration(payload.trackedDuration)) / \(DateHelper.formatHumanDuration(payload.targetDuration))")
                        .font(.system(size: 14, weight: .bold).monospacedDigit())
                        .foregroundStyle(.white)
                }

                Spacer()

                HStack(spacing: 6) {
                    Text("🔥")
                        .font(.system(size: 18))
                    VStack(alignment: .leading, spacing: 1) {
                        Text("\(payload.currentStreak) \(unit)")
                            .font(.system(size: 14, weight: .bold).monospacedDigit())
                            .foregroundStyle(Color(hex: "#FF9F0A"))
                        Text("Best: \(payload.bestStreak) \(GoalStreakManager.streakUnitLabel(for: payload.cadence, count: payload.bestStreak))")
                            .font(.system(size: 10).monospacedDigit())
                            .foregroundStyle(.white.opacity(0.65))
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(Color.white.opacity(0.08))
                .clipShape(RoundedRectangle(cornerRadius: 8))
            }

            HStack {
                Text("\(payload.cadence.rawValue) target")
                    .font(.system(size: 10))
                    .foregroundStyle(.white.opacity(0.6))
                Spacer()
                Text("TimeStamp")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(AppColors.togglMagenta)
            }
        }
        .padding(20)
        .frame(width: 380)
        .background(
            LinearGradient(
                colors: [Color(hex: "#201A2C"), Color(hex: "#14101A")],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        )
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .overlay(
            RoundedRectangle(cornerRadius: 14)
                .stroke(AppColors.togglMagenta.opacity(0.45), lineWidth: 1)
        )
    }
}

/// Renders PNG image bytes for the achievement share card using SwiftUI `ImageRenderer`.
@MainActor
public enum GoalStreakShareRenderer {
    public static func renderPNGData(for payload: GoalCelebrationPayload, scale: CGFloat = 2.0) -> Data? {
        #if canImport(AppKit)
        let renderer = ImageRenderer(content: GoalCelebrationShareCardView(payload: payload))
        renderer.scale = scale
        guard let nsImage = renderer.nsImage,
              let tiff = nsImage.tiffRepresentation,
              let bitmap = NSBitmapImageRep(data: tiff) else {
            return nil
        }
        return bitmap.representation(using: .png, properties: [:])
        #else
        return nil
        #endif
    }

    public static func shareOrSaveImage(for payload: GoalCelebrationPayload) {
        #if canImport(AppKit)
        guard let pngData = renderPNGData(for: payload) else { return }

        // Also copy image to pasteboard for quick Slack/Discord/Messages paste
        if let image = NSImage(data: pngData) {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.writeObjects([image])
        }

        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.canCreateDirectories = true
        panel.nameFieldStringValue = "TimeStamp_\(payload.goalTitle.replacingOccurrences(of: " ", with: "_"))_Streak_\(payload.currentStreak).png"
        panel.title = "Save Goal Streak Image"
        panel.message = "Share image copied to clipboard. Choose a folder to save PNG."
        if panel.runModal() == .OK, let url = panel.url {
            try? pngData.write(to: url, options: .atomic)
        }
        #endif
    }
}

/// Non-intrusive celebratory banner displayed at most once per goal period when an "At least"
/// goal first reaches its target duration.
public struct GoalCelebrationBannerView: View {
    public let payload: GoalCelebrationPayload
    public let onShare: () -> Void
    public let onDismiss: () -> Void

    @State private var pulseCompleted: Bool = false
    @State private var copiedFeedback: Bool = false

    public init(
        payload: GoalCelebrationPayload,
        onShare: @escaping () -> Void,
        onDismiss: @escaping () -> Void
    ) {
        self.payload = payload
        self.onShare = onShare
        self.onDismiss = onDismiss
    }

    public var body: some View {
        let unit = GoalStreakManager.streakUnitLabel(for: payload.cadence, count: payload.currentStreak)

        HStack(spacing: 12) {
            // Subtle Completion Animation Badge
            ZStack {
                Circle()
                    .fill(AppColors.success.opacity(pulseCompleted ? 0.22 : 0.10))
                    .frame(width: 34, height: 34)
                    .scaleEffect(pulseCompleted ? 1.0 : 0.85)

                Circle()
                    .stroke(AppColors.success, lineWidth: 1.75)
                    .frame(width: 28, height: 28)

                Image(systemName: "checkmark")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(AppColors.success)
                    .scaleEffect(pulseCompleted ? 1.0 : 0.6)
            }
            .animation(.spring(response: 0.36, dampingFraction: 0.7), value: pulseCompleted)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text("Goal Reached:")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(AppColors.success)
                    Text(payload.goalTitle)
                        .font(.system(size: 12, weight: .bold))
                        .lineLimit(1)
                }

                HStack(spacing: 8) {
                    Text("\(DateHelper.formatHumanDuration(payload.trackedDuration)) / \(DateHelper.formatHumanDuration(payload.targetDuration))")
                        .font(.system(size: 11).monospacedDigit())
                        .foregroundStyle(.secondary)

                    Text("•")
                        .foregroundStyle(.secondary)

                    Text("🔥 \(payload.currentStreak) \(unit) streak")
                        .font(.system(size: 11, weight: .semibold).monospacedDigit())
                        .foregroundStyle(Color(hex: "#FF9F0A"))
                }
            }

            Spacer(minLength: 8)

            Button {
                copiedFeedback = true
                onShare()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "square.and.arrow.up")
                        .font(.system(size: 10, weight: .semibold))
                    Text(copiedFeedback ? "Saved" : "Share")
                        .font(.system(size: 11, weight: .semibold))
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(AppColors.togglMagenta)
                .clipShape(RoundedRectangle(cornerRadius: 6))
            }
            .buttonStyle(.plain)
            .help("Generate and share streak achievement image")

            Button(action: onDismiss) {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(.secondary)
                    .padding(4)
            }
            .buttonStyle(.plain)
            .help("Dismiss")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(AppColors.secondaryCardBackground)
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(AppColors.success.opacity(0.45), lineWidth: 1)
        )
        .shadow(color: Color.black.opacity(0.20), radius: 10, y: 4)
        .onAppear {
            pulseCompleted = true
        }
    }
}
