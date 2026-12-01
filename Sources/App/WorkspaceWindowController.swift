import SwiftUI
#if canImport(AppKit)
import AppKit
#endif

public enum WindowLayoutMode: String, Equatable, Sendable {
    case compact
    case fullWorkspace
}

/// Pure, drift-free dimension rules and geometry calculations for TimeStamp's main NSWindow.
public struct WorkspaceWindowMetrics {
    public static let compactDefaultContentSize = CGSize(width: 460, height: 720)
    public static let compactMinContentSize = CGSize(width: 390, height: 520)
    public static let compactMaxContentSize = CGSize(width: 640, height: 10000)

    public static let fullDefaultContentSize = CGSize(width: 1080, height: 740)
    public static let fullMinContentSize = CGSize(width: 800, height: 580)
    public static let fullMaxContentSize = CGSize(width: 10000, height: 10000)

    public static func defaultContentSize(for mode: WindowLayoutMode) -> CGSize {
        switch mode {
        case .compact: return compactDefaultContentSize
        case .fullWorkspace: return fullDefaultContentSize
        }
    }

    public static func minContentSize(for mode: WindowLayoutMode) -> CGSize {
        switch mode {
        case .compact: return compactMinContentSize
        case .fullWorkspace: return fullMinContentSize
        }
    }

    public static func maxContentSize(for mode: WindowLayoutMode) -> CGSize {
        switch mode {
        case .compact: return compactMaxContentSize
        case .fullWorkspace: return fullMaxContentSize
        }
    }

    public static func isContentSizeValid(_ size: CGSize, for mode: WindowLayoutMode) -> Bool {
        let minSize = minContentSize(for: mode)
        let maxSize = maxContentSize(for: mode)
        let tol: CGFloat = 1.0
        return size.width >= (minSize.width - tol) &&
            size.width <= (maxSize.width + tol) &&
            size.height >= (minSize.height - tol) &&
            size.height <= (maxSize.height + tol)
    }

    public static func clampedContentSize(
        _ candidate: CGSize,
        for mode: WindowLayoutMode,
        visibleScreenSize: CGSize? = nil
    ) -> CGSize {
        let minSize = minContentSize(for: mode)
        let maxSize = maxContentSize(for: mode)

        var width = min(max(candidate.width, minSize.width), maxSize.width)
        var height = min(max(candidate.height, minSize.height), maxSize.height)

        if let screen = visibleScreenSize {
            if screen.width >= minSize.width {
                width = min(width, screen.width)
            }
            if screen.height >= minSize.height {
                height = min(height, screen.height)
            }
        }
        return CGSize(width: round(width), height: round(height))
    }

    /// Computes a new outer `NSWindow` frame anchored to the window's existing top-left corner,
    /// converted strictly using explicit `chromeDelta` so repeated toggles accumulate zero drift.
    public static func targetOuterFrame(
        currentFrame: CGRect,
        targetContentSize: CGSize,
        chromeDelta: CGSize,
        visibleFrame: CGRect?
    ) -> CGRect {
        let targetOuterWidth = round(targetContentSize.width + max(0, chromeDelta.width))
        let targetOuterHeight = round(targetContentSize.height + max(0, chromeDelta.height))

        let currentTopY = currentFrame.maxY
        var originX = currentFrame.minX
        var originY = currentTopY - targetOuterHeight

        var finalWidth = targetOuterWidth
        var finalHeight = targetOuterHeight

        if let visible = visibleFrame {
            if finalWidth > visible.width {
                finalWidth = visible.width
            }
            if finalHeight > visible.height {
                finalHeight = visible.height
                originY = currentTopY - finalHeight
            }
            if originX + finalWidth > visible.maxX {
                originX = visible.maxX - finalWidth
            }
            if originX < visible.minX {
                originX = visible.minX
            }
            if originY < visible.minY {
                originY = visible.minY
            }
            if originY + finalHeight > visible.maxY {
                originY = visible.maxY - finalHeight
            }
        }

        return CGRect(x: round(originX), y: round(originY), width: finalWidth, height: finalHeight)
    }
}

#if canImport(AppKit)
/// Coordinates actual AppKit `NSWindow` dimensions and resize bounds whenever TimeStamp switches
/// between Compact Tracker and Full Workspace (or launches / restarts), preventing expanded
/// workspace widths or side margins from persisting in Compact mode.
@MainActor
public final class WorkspaceWindowController {
    public static let workspaceHeaderTitle = "Workspace"
    public static let workspaceHeaderIdentifier = NSUserInterfaceItemIdentifier("TimeStampWorkspaceHeaderView")

    private static let compactWidthKey = "ts_compactContentWidth"
    private static let compactHeightKey = "ts_compactContentHeight"
    private static let fullWidthKey = "ts_fullContentWidth"
    private static let fullHeightKey = "ts_fullContentHeight"
    private static let mainWindowIdentifier = NSUserInterfaceItemIdentifier("TimeStampMainWindow")

    private weak var observedWindow: NSWindow?
    private weak var workspaceHeaderView: PassThroughTitleHostingView?
    private var headerConstraints: [NSLayoutConstraint] = []
    private var resizeObserver: NSObjectProtocol?
    private var keyObserver: NSObjectProtocol?
    private var currentAppliedMode: WindowLayoutMode?
    private var currentColorScheme: ColorScheme?
    private var currentAppTheme: String = "system"
    private var transitionGeneration: Int = 0
    private var isApplyingProgrammaticLayout: Bool = false
    private var isSettlingTransition: Bool = false
    private let userDefaults: UserDefaults

    public init(userDefaults: UserDefaults = .standard) {
        self.userDefaults = userDefaults
    }

    deinit {
        if let observer = resizeObserver {
            NotificationCenter.default.removeObserver(observer)
        }
        if let observer = keyObserver {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    public func syncMode(
        isFullWorkspace: Bool,
        window: NSWindow?,
        colorScheme: ColorScheme? = nil,
        appTheme: String = "system"
    ) {
        guard let window else { return }
        let targetMode: WindowLayoutMode = isFullWorkspace ? .fullWorkspace : .compact
        self.currentColorScheme = colorScheme
        self.currentAppTheme = appTheme

        attachWindowIfNeeded(window)
        syncWindowAppearance(on: window, appTheme: appTheme)
        syncWorkspaceHeaderTitle(on: window, colorScheme: colorScheme)

        let currentContentSize = window.contentRect(forFrameRect: window.frame).size
        if let previousMode = currentAppliedMode {
            guard previousMode != targetMode else {
                // Already in this mode; do not override user's live manual window resizing.
                return
            }
            // Save the user's current valid size for `previousMode` before transitioning away.
            if WorkspaceWindowMetrics.isContentSizeValid(currentContentSize, for: previousMode) {
                persistContentSize(currentContentSize, for: previousMode)
            }
            applyLayout(to: window, mode: targetMode, forceTargetFrame: true)
        } else {
            // Initial attachment: always enforce the active mode's resolved size (stored or canonical default)
            // so AppKit's cached frame autosave from a previous session in the other mode never leaks through.
            let targetContent = resolvedContentSize(for: targetMode, window: window)
            if storedContentSize(for: targetMode) == nil {
                persistContentSize(targetContent, for: targetMode)
            }
            let needsResize = !WorkspaceWindowMetrics.isContentSizeValid(currentContentSize, for: targetMode)
                || abs(currentContentSize.width - targetContent.width) > 2.0
                || abs(currentContentSize.height - targetContent.height) > 2.0
            applyLayout(to: window, mode: targetMode, forceTargetFrame: needsResize)
        }
    }

    private func attachWindowIfNeeded(_ window: NSWindow) {
        if window.identifier == nil || window.identifier == NSUserInterfaceItemIdentifier("main-AppWindow-1") {
            window.identifier = Self.mainWindowIdentifier
        }
        // Prevent Cocoa window state restoration from overwriting mode-specific sizing after relaunch.
        window.isRestorable = false

        guard observedWindow !== window else { return }

        if let observer = resizeObserver {
            NotificationCenter.default.removeObserver(observer)
            resizeObserver = nil
        }
        if let observer = keyObserver {
            NotificationCenter.default.removeObserver(observer)
            keyObserver = nil
        }

        observedWindow = window
        resizeObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didEndLiveResizeNotification,
            object: window,
            queue: .main
        ) { [weak self, weak window] _ in
            MainActor.assumeIsolated {
                guard let self, let window, !self.isApplyingProgrammaticLayout,
                      !self.isSettlingTransition,
                      let activeMode = self.currentAppliedMode else { return }
                let size = window.contentRect(forFrameRect: window.frame).size
                if WorkspaceWindowMetrics.isContentSizeValid(size, for: activeMode) {
                    self.persistContentSize(size, for: activeMode)
                }
            }
        }

        // AppKit may apply its saved frame right as the window becomes key on initial launch;
        // enforce the active mode frame cleanly so stale workspace frames never clamp to 640x867.
        keyObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didBecomeKeyNotification,
            object: window,
            queue: .main
        ) { [weak self, weak window] _ in
            MainActor.assumeIsolated {
                guard let self, let window, let activeMode = self.currentAppliedMode else { return }
                self.syncWindowAppearance(on: window, appTheme: self.currentAppTheme)
                self.syncWorkspaceHeaderTitle(on: window, colorScheme: self.currentColorScheme)
                let targetContent = self.resolvedContentSize(for: activeMode, window: window)
                let currentContent = window.contentRect(forFrameRect: window.frame).size
                if !WorkspaceWindowMetrics.isContentSizeValid(currentContent, for: activeMode) ||
                    abs(currentContent.width - targetContent.width) > 2.0 ||
                    abs(currentContent.height - targetContent.height) > 2.0 {
                    self.applyBoundsAndFrame(to: window, mode: activeMode, targetContent: targetContent, forceFrame: true)
                }
                if let observer = self.keyObserver {
                    NotificationCenter.default.removeObserver(observer)
                    self.keyObserver = nil
                }
            }
        }
    }

    private func applyLayout(to window: NSWindow, mode: WindowLayoutMode, forceTargetFrame: Bool) {
        currentAppliedMode = mode
        transitionGeneration += 1
        let expectedGeneration = transitionGeneration
        isSettlingTransition = true

        let targetContent = resolvedContentSize(for: mode, window: window)
        applyBoundsAndFrame(to: window, mode: mode, targetContent: targetContent, forceFrame: forceTargetFrame)

        // Re-verify after SwiftUI layout and AppKit state/frame restoration passes finish
        // so transient SplitView constraints or stale autosave frames never stick.
        let verify: @MainActor @Sendable () -> Void = { [weak self, weak window] in
            guard let self, let window else { return }
            guard self.transitionGeneration == expectedGeneration, self.currentAppliedMode == mode else { return }
            self.syncWindowAppearance(on: window, appTheme: self.currentAppTheme)
            self.syncWorkspaceHeaderTitle(on: window, colorScheme: self.currentColorScheme)
            let postLayoutContent = window.contentRect(forFrameRect: window.frame).size
            let mismatched = !WorkspaceWindowMetrics.isContentSizeValid(postLayoutContent, for: mode)
                || abs(postLayoutContent.width - targetContent.width) > 2.0
                || abs(postLayoutContent.height - targetContent.height) > 2.0
            if mismatched {
                self.applyBoundsAndFrame(to: window, mode: mode, targetContent: targetContent, forceFrame: true)
            }
        }

        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                verify()
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in
            MainActor.assumeIsolated {
                verify()
                if self?.transitionGeneration == expectedGeneration {
                    self?.isSettlingTransition = false
                }
            }
        }
    }

    private func applyBoundsAndFrame(
        to window: NSWindow,
        mode: WindowLayoutMode,
        targetContent: CGSize,
        forceFrame: Bool
    ) {
        isApplyingProgrammaticLayout = true
        defer { isApplyingProgrammaticLayout = false }

        let minContent = WorkspaceWindowMetrics.minContentSize(for: mode)
        let maxContent = WorkspaceWindowMetrics.maxContentSize(for: mode)

        // Relax bounds in the safe order before calling `setFrame` so AppKit never blocks resizing.
        switch mode {
        case .compact:
            window.contentMinSize = minContent
            if forceFrame {
                setContentFrame(on: window, targetContentSize: targetContent)
            }
            window.contentMaxSize = maxContent

        case .fullWorkspace:
            window.contentMaxSize = maxContent
            if forceFrame {
                setContentFrame(on: window, targetContentSize: targetContent)
            }
            window.contentMinSize = minContent
        }
    }

    private func setContentFrame(on window: NSWindow, targetContentSize: CGSize) {
        let outerForZero = window.frameRect(forContentRect: CGRect(origin: .zero, size: .zero)).size
        let currentFrame = window.frame
        let visibleFrame = (window.screen ?? NSScreen.main)?.visibleFrame
        let targetFrame = WorkspaceWindowMetrics.targetOuterFrame(
            currentFrame: currentFrame,
            targetContentSize: targetContentSize,
            chromeDelta: outerForZero,
            visibleFrame: visibleFrame
        )

        if abs(currentFrame.width - targetFrame.width) > 0.5 ||
            abs(currentFrame.height - targetFrame.height) > 0.5 ||
            abs(currentFrame.minX - targetFrame.minX) > 0.5 ||
            abs(currentFrame.minY - targetFrame.minY) > 0.5 {
            window.setFrame(targetFrame, display: true, animate: false)
        }
    }

    public func resolvedContentSize(for mode: WindowLayoutMode, window: NSWindow?) -> CGSize {
        let visibleSize = (window?.screen ?? NSScreen.main)?.visibleFrame.size
        let candidate = storedContentSize(for: mode) ?? WorkspaceWindowMetrics.defaultContentSize(for: mode)
        return WorkspaceWindowMetrics.clampedContentSize(candidate, for: mode, visibleScreenSize: visibleSize)
    }

    public func storedContentSize(for mode: WindowLayoutMode) -> CGSize? {
        let wKey = mode == .compact ? Self.compactWidthKey : Self.fullWidthKey
        let hKey = mode == .compact ? Self.compactHeightKey : Self.fullHeightKey
        let w = userDefaults.double(forKey: wKey)
        let h = userDefaults.double(forKey: hKey)
        guard w > 0, h > 0 else { return nil }
        let candidate = CGSize(width: w, height: h)
        guard WorkspaceWindowMetrics.isContentSizeValid(candidate, for: mode) else { return nil }
        return candidate
    }

    public func persistContentSize(_ size: CGSize, for mode: WindowLayoutMode) {
        guard WorkspaceWindowMetrics.isContentSizeValid(size, for: mode) else { return }
        let wKey = mode == .compact ? Self.compactWidthKey : Self.fullWidthKey
        let hKey = mode == .compact ? Self.compactHeightKey : Self.fullHeightKey
        userDefaults.set(Double(round(size.width)), forKey: wKey)
        userDefaults.set(Double(round(size.height)), forKey: hKey)
    }

    // MARK: - Centered Full Workspace Header Title

    private func syncWindowAppearance(on window: NSWindow, appTheme: String) {
        let targetAppearance: NSAppearance?
        switch appTheme {
        case "light":
            targetAppearance = NSAppearance(named: .aqua)
        case "dark":
            targetAppearance = NSAppearance(named: .darkAqua)
        default:
            targetAppearance = nil
        }
        if window.appearance?.name != targetAppearance?.name {
            window.appearance = targetAppearance
        }
    }

    /// Displays a horizontally centered "Workspace" title inside the existing macOS title bar
    /// for both Compact Tracker and Full Workspace windows without adding height or overlapping controls.
    public func syncWorkspaceHeaderTitle(
        on window: NSWindow,
        colorScheme: ColorScheme?
    ) {
        guard let closeButton = window.standardWindowButton(.closeButton),
              let titlebarView = closeButton.superview else {
            return
        }

        let content = WorkspaceHeaderTitleContent(
            title: Self.workspaceHeaderTitle,
            colorScheme: colorScheme
        )

        let headerView: PassThroughTitleHostingView
        if let existing = workspaceHeaderView {
            headerView = existing
            headerView.rootView = content
        } else {
            headerView = PassThroughTitleHostingView(rootView: content)
            headerView.identifier = Self.workspaceHeaderIdentifier
            headerView.translatesAutoresizingMaskIntoConstraints = false
            workspaceHeaderView = headerView
        }

        if headerView.superview !== titlebarView {
            NSLayoutConstraint.deactivate(headerConstraints)
            headerConstraints.removeAll()
            headerView.removeFromSuperview()
            titlebarView.addSubview(headerView, positioned: .above, relativeTo: nil)

            let centerX = headerView.centerXAnchor.constraint(equalTo: titlebarView.centerXAnchor)
            centerX.priority = .defaultHigh

            let leadingAnchor = window.standardWindowButton(.zoomButton)?.trailingAnchor ?? titlebarView.leadingAnchor
            let leadingOffset: CGFloat = window.standardWindowButton(.zoomButton) != nil ? 16 : 92

            let constraints = [
                centerX,
                headerView.centerYAnchor.constraint(equalTo: closeButton.centerYAnchor),
                headerView.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: leadingOffset),
                headerView.trailingAnchor.constraint(lessThanOrEqualTo: titlebarView.trailingAnchor, constant: -16)
            ]
            NSLayoutConstraint.activate(constraints)
            headerConstraints = constraints
        }

        headerView.isHidden = false
        if titlebarView.subviews.last !== headerView {
            titlebarView.sortSubviews({ lhs, rhs, _ in
                if lhs.identifier == WorkspaceWindowController.workspaceHeaderIdentifier { return .orderedDescending }
                if rhs.identifier == WorkspaceWindowController.workspaceHeaderIdentifier { return .orderedAscending }
                return .orderedSame
            }, context: nil)
        }
    }
}

private struct WorkspaceHeaderTitleContent: View {
    let title: String
    let colorScheme: ColorScheme?

    var body: some View {
        Text(title)
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(Color.primary.opacity(0.92))
            .lineLimit(1)
            .fixedSize()
            .allowsHitTesting(false)
            .accessibilityIdentifier("WorkspaceHeaderTitle")
            .modifier(OptionalPreferredColorScheme(colorScheme: colorScheme))
    }
}

private struct OptionalPreferredColorScheme: ViewModifier {
    let colorScheme: ColorScheme?

    func body(content: Content) -> some View {
        if let colorScheme {
            content.preferredColorScheme(colorScheme)
        } else {
            content
        }
    }
}

private final class PassThroughTitleHostingView: NSHostingView<WorkspaceHeaderTitleContent> {
    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }
}

/// Zero-size AppKit bridge attached to `RootWorkspaceContainer` to synchronize the hosting `NSWindow`.
public struct WorkspaceWindowAccessor: NSViewRepresentable {
    public let isFullWorkspace: Bool
    public let colorScheme: ColorScheme
    public let appTheme: String
    public let controller: WorkspaceWindowController

    public init(
        isFullWorkspace: Bool,
        colorScheme: ColorScheme = .dark,
        appTheme: String = "system",
        controller: WorkspaceWindowController
    ) {
        self.isFullWorkspace = isFullWorkspace
        self.colorScheme = colorScheme
        self.appTheme = appTheme
        self.controller = controller
    }

    public func makeNSView(context: Context) -> AccessorView {
        let view = AccessorView()
        view.onAttach = { [controller, isFullWorkspace, colorScheme, appTheme] window in
            controller.syncMode(
                isFullWorkspace: isFullWorkspace,
                window: window,
                colorScheme: colorScheme,
                appTheme: appTheme
            )
        }
        return view
    }

    public func updateNSView(_ nsView: AccessorView, context: Context) {
        nsView.onAttach = { [controller, isFullWorkspace, colorScheme, appTheme] window in
            controller.syncMode(
                isFullWorkspace: isFullWorkspace,
                window: window,
                colorScheme: colorScheme,
                appTheme: appTheme
            )
        }
        if let window = nsView.window {
            controller.syncMode(
                isFullWorkspace: isFullWorkspace,
                window: window,
                colorScheme: colorScheme,
                appTheme: appTheme
            )
        }
    }

    public final class AccessorView: NSView {
        var onAttach: ((NSWindow) -> Void)?

        public override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let window {
                onAttach?(window)
            }
        }
    }
}
#endif
