import AVFoundation
import AppKit
import CineNotchLicense
import Combine
import SwiftUI

/// Settings: General (permissions, startup, the island, updates), Gaze (camera preview, sensitivity,
/// calibration), Keyboard (shortcuts), License (only while licensing is on), About.
@MainActor
final class SettingsWindow: NSObject, NSWindowDelegate {
    enum Tab: String {
        case general = "General", gaze = "Gaze", keyboard = "Keyboard", license = "License", about = "About"
    }

    private let gaze: GazeController
    private let island: IslandController
    private let collapsePause: CollapsePause
    private let awayPause: AwayPause
    private let onlookerHide: OnlookerHide
    private let loginItem: LoginItem
    private let hotKeys: HotKeys
    private let updates: Updates
    private let license: LicenseManager
    private let gate: FeatureGate
    private let calibrate: () -> Void
    private var window: NSWindow?
    private var tabs: NSTabViewController?

    init(gaze: GazeController, island: IslandController, collapsePause: CollapsePause, awayPause: AwayPause,
         onlookerHide: OnlookerHide, loginItem: LoginItem, hotKeys: HotKeys, updates: Updates, license: LicenseManager,
         gate: FeatureGate, calibrate: @escaping () -> Void) {
        self.gaze = gaze
        self.island = island
        self.collapsePause = collapsePause
        self.awayPause = awayPause
        self.onlookerHide = onlookerHide
        self.loginItem = loginItem
        self.hotKeys = hotKeys
        self.updates = updates
        self.license = license
        self.gate = gate
        self.calibrate = calibrate
    }

    func show(_ tab: Tab = .general) {
        if window == nil { makeWindow() }
        // Looked up by name: the License tab only exists while licensing is on.
        let index = tabs?.tabViewItems.firstIndex { $0.label == tab.rawValue } ?? 0
        tabs?.selectedTabViewItemIndex = index
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func windowWillClose(_ notification: Notification) {
        gaze.isPreviewVisible = false
    }

    func close() { window?.close() }

    var windowNumber: Int? { window?.windowNumber }

    private func makeWindow() {
        let tabs = NSTabViewController()
        tabs.tabStyle = .toolbar
        let general = GeneralPane(island: island, glow: island.glow, collapsePause: collapsePause, awayPause: awayPause,
                                  onlookerHide: onlookerHide, loginItem: loginItem, updates: updates)
        tabs.addTabViewItem(item("General", symbol: "gearshape", general))
        tabs.addTabViewItem(item("Gaze", symbol: "eye", GazePane(gaze: gaze, calibrate: { [weak self] in
            self?.window?.close()
            self?.calibrate()
        })))
        tabs.addTabViewItem(item("Keyboard", symbol: "keyboard", KeyboardPane(hotKeys: hotKeys)))
        if license.isEnforced {
            tabs.addTabViewItem(item("License", symbol: "key", LicensePane(license: license, gate: gate)))
        }
        tabs.addTabViewItem(item("About", symbol: "info.circle", AboutPane()))
        let window = NSWindow(contentViewController: tabs)
        window.styleMask = [.titled, .closable]
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.center()
        self.tabs = tabs
        self.window = window
    }

    private func item<Content: View>(_ label: String, symbol: String, _ view: Content) -> NSTabViewItem {
        let controller = NSHostingController(rootView: view)
        controller.sizingOptions = [.preferredContentSize]
        // The window takes the selected tab's title.
        controller.title = label
        let item = NSTabViewItem(viewController: controller)
        item.label = label
        item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: label)
        return item
    }
}

// MARK: Pane sizing

/// Every pane is 480 wide. A Form pane is as tall as its content up to `PaneScroll.maxHeight`, and
/// scrolls past that, so the window (non-resizable, sized from each tab's preferredContentSize) always
/// fits on the screen, even a 1440x900 one, while short panes stay snug.
private struct PaneScroll: ViewModifier {
    static let width: CGFloat = 480

    /// The tallest a pane gets: the screen's usable height less room for the window's title bar and
    /// toolbar (~80pt) and a small gap, never below 300.
    @MainActor static var maxHeight: CGFloat {
        let visible = NSScreen.main?.visibleFrame.height ?? 800
        return max(300, visible - 120)
    }

    @State private var contentHeight: CGFloat?

    func body(content: Content) -> some View {
        ScrollView(.vertical) {
            content
                .frame(width: Self.width)
                // The Form's full height; the ScrollView, not the Form, does any scrolling.
                .fixedSize(horizontal: false, vertical: true)
                .scrollDisabled(true)
                .background(GeometryReader { proxy in
                    Color.clear.preference(key: PaneHeightKey.self, value: proxy.size.height)
                })
        }
        .frame(width: Self.width, height: min(contentHeight ?? Self.maxHeight, Self.maxHeight))
        .onPreferenceChange(PaneHeightKey.self) { height in
            if height > 0 { contentHeight = height }
        }
    }
}

private struct PaneHeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

private extension View {
    /// See `PaneScroll`.
    func paneScroll() -> some View { modifier(PaneScroll()) }
}

// MARK: General

private struct GeneralPane: View {
    @ObservedObject var island: IslandController
    @ObservedObject var glow: AmbientGlow
    @ObservedObject var collapsePause: CollapsePause
    @ObservedObject var awayPause: AwayPause
    @ObservedObject var onlookerHide: OnlookerHide
    @ObservedObject var loginItem: LoginItem
    let updates: Updates
    @State private var checksForUpdates = true
    @State private var accessibility = Permissions.accessibility
    @State private var screenRecording = Permissions.screenRecording
    private let poll = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var body: some View {
        Form {
            Section("Permissions") {
                PermissionCard(symbol: "hand.point.up.left.fill", title: "Accessibility",
                               detail: "Finds the Picture in Picture window and presses its buttons.",
                               granted: accessibility, action: Permissions.requestAccessibility, isCard: false)
                PermissionCard(symbol: "rectangle.dashed.badge.record", title: "Screen Recording",
                               detail: "Shows the video in the island. macOS applies it after a relaunch.",
                               granted: screenRecording, action: Permissions.requestScreenRecording, isCard: false)
            }
            Section("Startup") {
                Toggle(isOn: Binding(get: { loginItem.isEnabled || loginItem.needsApproval }, set: { loginItem.set($0) })) {
                    Text("Open at login")
                    Text("CineNotch starts with your Mac, so it's there when a video goes into Picture in Picture.")
                }
                if loginItem.needsApproval {
                    HStack {
                        Text("macOS keeps it off until you allow CineNotch in Login Items.")
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button("Open Login Items") { loginItem.openSystemSettings() }
                    }
                }
            }
            Section("Island") {
                Picker(selection: $island.videoSize) {
                    ForEach(IslandVideoSize.allCases) { size in
                        Text(size.title).tag(size)
                    }
                } label: {
                    Text("Video size")
                    Text("How big the video gets when the island opens. A pinch over the open video changes it too.")
                }
                .pickerStyle(.segmented)
                Toggle(isOn: $glow.isEnabled) {
                    Text("Glow under the video")
                    Text("The video's colors softly light up the page under the open island.")
                }
                Toggle(isOn: $collapsePause.isEnabled) {
                    Text("Pause when the island closes")
                    Text("The video plays only while the island is open. A video you paused stays paused.")
                }
                Toggle(isOn: $awayPause.isEnabled) {
                    Text("Pause when you step away")
                    Text("With the glance on, nobody in front of the camera for 3 seconds pauses the video. It plays again when you're back.")
                }
                Toggle(isOn: $onlookerHide.isEnabled) {
                    Text("Hide when someone's behind you")
                    Text("With the glance on, a second face near the camera tucks the island into the notch and pauses the video. Open it again once they're gone.")
                }
            }
            if updates.isAvailable {
                Section("Updates") {
                    Toggle(isOn: Binding(get: { checksForUpdates }, set: { on in
                        checksForUpdates = on
                        updates.automaticallyChecks = on
                    })) {
                        Text("Check for updates automatically")
                        Text("Once a day CineNotch asks cinenotch.cam whether there's a new version. Nothing else is sent.")
                    }
                    Button("Check Now") { updates.checkForUpdates() }
                }
            }
        }
        .formStyle(.grouped)
        .paneScroll()
        .onAppear { checksForUpdates = updates.automaticallyChecks }
        .onReceive(poll) { _ in
            loginItem.refresh()
            accessibility = Permissions.accessibility
            screenRecording = Permissions.screenRecording
        }
    }
}

// MARK: Keyboard

private struct KeyboardPane: View {
    @ObservedObject var hotKeys: HotKeys

    var body: some View {
        Form {
            Section {
                Toggle(isOn: $hotKeys.isEnabled) {
                    Text("Keyboard shortcuts")
                    Text("They work from any app while a video is docked.")
                }
                if hotKeys.isEnabled {
                    ForEach(HotKeys.Action.allCases, id: \.self) { action in
                        LabeledContent(action.title) {
                            Text(action.shortcut)
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
            Section("Trackpad and mouse") {
                LabeledContent("Move the video") {
                    Text("Scroll over the open video")
                        .foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
        .paneScroll()
    }
}

// MARK: Gaze

private extension GazeSensitivity {
    var shortTitle: String {
        switch self {
        case .strict: return "Strict"
        case .balanced: return "Balanced"
        case .sensitive: return "Sensitive"
        }
    }
}

private struct GazePane: View {
    @ObservedObject var gaze: GazeController
    let calibrate: () -> Void

    var body: some View {
        Form {
            Section {
                Toggle(isOn: Binding(get: { gaze.isEnabled }, set: { on in
                    gaze.isEnabled = on
                    if on, !gaze.isCalibrated { calibrate() }
                })) {
                    Text("Reveal the video by glancing at the camera")
                    Text(gaze.isEnabled && !gaze.isCalibrated
                         ? "On, but it needs a 50-second calibration before it can work. Calibrate below."
                         : "The video slides out while you look at it and tucks back in when you look away.")
                }
            }
            Section("Camera") {
                GazePreview(gaze: gaze)
                    .listRowInsets(EdgeInsets(top: 10, leading: 10, bottom: 10, trailing: 10))
            }
            Section {
                Picker("Sensitivity", selection: $gaze.sensitivity) {
                    ForEach(GazeSensitivity.allCases, id: \.self) { Text($0.shortTitle).tag($0) }
                }
                .pickerStyle(.segmented)
                Text("Strict opens less often by accident. Sensitive needs fewer repeated glances.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                LabeledContent {
                    Button(gaze.isCalibrated ? "Recalibrate…" : "Calibrate…", action: calibrate)
                } label: {
                    Text("Calibration")
                    Text(gaze.isCalibrated ? "Adjusts to how you sit from your clicks." : "Takes about 50 seconds.")
                }
            }
        }
        .formStyle(.grouped)
        .paneScroll()
    }
}

/// What the camera sees: the mirrored feed, the eyes it found, and where it thinks you look.
private struct GazePreview: View {
    @ObservedObject var gaze: GazeController

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ZStack(alignment: .bottomLeading) {
                Theme.ink
                if CameraAccess.status == .denied || CameraAccess.status == .restricted {
                    VStack(spacing: 10) {
                        Text("Camera access is off")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(.white)
                        Button("Open Settings") { CameraAccess.openSettings() }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    CameraPreview(session: gaze.camera.session)
                    EyeMarkers(features: gaze.features, framesMirrored: gaze.camera.deliversMirroredFrames)
                    StatusChip(text: status, active: gaze.features != nil)
                        .padding(10)
                }
            }
            .aspectRatio(16 / 9, contentMode: .fit)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            Text("Frames are analyzed on your Mac and never stored or sent anywhere.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .onAppear { gaze.isPreviewVisible = true }
        .onDisappear { gaze.isPreviewVisible = false }
    }

    private var status: String {
        if !gaze.isCameraRunning { return "Starting the camera…" }
        guard gaze.features != nil else { return "Looking for your face" }
        guard gaze.isCalibrated else { return "Face found · calibrate to see where you look" }
        let active = gaze.outputs[gaze.activeEngineID]
        if active?.isBlinking == true { return "Blink" }
        switch active?.zone {
        case .camera: return "Looking at the camera"
        case .video: return "Looking at the video"
        case .work: return "Looking at your work"
        case nil: return "Face found"
        }
    }
}

/// Boxes around the eyes, placed from the head-pose features (eye midpoint, eye distance, roll).
private struct EyeMarkers: View {
    var features: GazeFeatures?
    /// The analyzed frames are already mirrored like the preview.
    var framesMirrored: Bool

    var body: some View {
        GeometryReader { proxy in
            if let head = features?.head, head.count == GazeFeatures.headNames.count {
                let roll = head[2], midX = head[10], midY = head[11], distance = head[12]
                let size = proxy.size
                // Vision coordinates (origin bottom-left) of a 16:9 frame; the preview is a mirror.
                let half = CGVector(dx: cos(roll) * distance / 2, dy: sin(roll) * distance / 2 * 16 / 9)
                let boxWidth = distance * size.width * 0.55
                ForEach([-1.0, 1.0], id: \.self) { side in
                    let x = midX + side * half.dx, y = midY + side * half.dy
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .stroke(Theme.accent, lineWidth: 1.5)
                        .shadow(color: Theme.accent.opacity(0.6), radius: 3)
                        .frame(width: boxWidth, height: boxWidth * 0.55)
                        .position(x: (framesMirrored ? x : 1 - x) * size.width, y: (1 - y) * size.height)
                }
            }
        }
        .animation(.easeOut(duration: 0.08), value: features?.head.first)
        .allowsHitTesting(false)
    }
}

private struct StatusChip: View {
    var text: String
    var active: Bool

    var body: some View {
        HStack(spacing: 6) {
            Circle()
                .fill(active ? Theme.accent : Color.white.opacity(0.4))
                .frame(width: 6, height: 6)
            Text(text)
        }
        .font(.system(size: 11, weight: .semibold))
        .foregroundStyle(.white)
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(Capsule().fill(Color.black.opacity(0.6)))
    }
}

// MARK: About

private struct AboutPane: View {
    private var version: String {
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String ?? "–"
        let build = info?["CFBundleVersion"] as? String ?? "–"
        return "Version \(short) (\(build))"
    }

    var body: some View {
        VStack(spacing: 14) {
            Mascot(width: 120)
                .padding(.bottom, 4)
            Text("CineNotch")
                .font(Theme.display(26))
            Text(version)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
            Text("Picture in Picture video from Safari or Chrome, tucked into the top of your screen.")
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, 36)
        .padding(.horizontal, 40)
        .frame(width: 480)
    }
}

// MARK: License

/// Only exists while licensing is on (`LicensingEnabled`). See docs/LICENSING.md.
private struct LicensePane: View {
    @ObservedObject var license: LicenseManager
    @ObservedObject var gate: FeatureGate
    @State private var key = ""
    @FocusState private var keyFocused: Bool
    @State private var confirmingDeactivate = false

    var body: some View {
        Form {
            switch license.state {
            case .licensed(let summary):
                Section {
                    LabeledContent {
                        Text("Active")
                            .font(.system(size: 13, weight: .semibold))
                    } label: {
                        Text("CineNotch is activated on this Mac")
                        Text("Key \(summary.keyHint) · since \(summary.activatedAt.formatted(date: .abbreviated, time: .omitted))")
                    }
                    if summary.needsReconnect {
                        Text("It's been a while since CineNotch checked in. Connect to the internet and choose Check Now. Everything keeps working meanwhile.")
                            .font(.callout)
                            .foregroundStyle(.orange)
                    }
                }
                Section {
                    LabeledContent {
                        Button("Check Now") { Task { await license.revalidateIfDue(force: true) } }
                            .disabled(license.isBusy)
                    } label: {
                        Text("Check the license")
                        Text("Last confirmed \(summary.lastValidatedAt.formatted(date: .abbreviated, time: .omitted)). It's rechecked about every two weeks, and CineNotch works offline in between.")
                    }
                    LabeledContent {
                        Button("Deactivate…") { confirmingDeactivate = true }
                            .disabled(license.isBusy)
                    } label: {
                        Text("Deactivate on this Mac")
                        Text("Frees this Mac's place, so you can use the license on another one. One license works on up to 3 Macs.")
                    }
                    Button("Manage Purchase…") { Licensing.open(license.configuration.manageURL) }
                        .buttonStyle(.link)
                }
            case .earlySupporter:
                Section {
                    LabeledContent {
                        Text("Free for good")
                            .font(.system(size: 13, weight: .semibold))
                    } label: {
                        Text("You're an early supporter")
                        Text("You used CineNotch before it was paid, so it stays free for you, updates included. Thank you!")
                    }
                }
            case .unlicensed(let reason):
                Section {
                    Text(heading(reason))
                        .font(.system(size: 13, weight: .semibold))
                    if let timeLeft = gate.trialStatus.countdownText {
                        LabeledContent {
                            Text(timeLeft)
                                .font(.system(size: 13, weight: .semibold))
                        } label: {
                            Text("Free trial")
                            Text("Everything works during the trial. Enter a license key any time to keep it that way.")
                        }
                    } else if gate.trialStatus.isExpired {
                        Text("Buy a license to keep docking videos, or enter the key from your purchase email.")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                    if license.canRecheck {
                        HStack {
                            Text("If that's a mistake, CineNotch rechecks once a day and unlocks by itself.")
                                .font(.callout)
                                .foregroundStyle(.secondary)
                            Spacer()
                            Button("Check Again") { Task { await license.revalidateIfDue(force: true) } }
                                .disabled(license.isBusy)
                        }
                    }
                    Text("Your license key arrived by email when you bought CineNotch. One key works on up to 3 Macs, for every 1.x update.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    TextField("License key", text: $key)
                        .textFieldStyle(.roundedBorder)
                        .disableAutocorrection(true)
                        .focused($keyFocused)
                        .onSubmit(activate)
                        // After the trial the key field is what this tab is for: ready to paste into.
                        .onAppear { if gate.trialStatus.isExpired { keyFocused = true } }
                    HStack {
                        Button("Activate", action: activate)
                            .buttonStyle(AccentButtonStyle())
                            .disabled(license.isBusy || key.trimmingCharacters(in: .whitespaces).isEmpty)
                        if license.isBusy { ProgressView().controlSize(.small) }
                        Spacer()
                        if reason == .never, gate.trialStatus.isExpired {
                            // After the trial it's one of the two things this tab is for: a button, not a link.
                            Button("Buy license") { Licensing.open(TrialManager.buyURL) }
                                .buttonStyle(.bordered)
                        } else if reason == .never {
                            Button("Buy license") { Licensing.open(TrialManager.buyURL) }
                                .buttonStyle(.link)
                        } else {
                            Button("Buy CineNotch…") { Licensing.open(license.configuration.buyURL) }
                                .buttonStyle(.link)
                        }
                    }
                }
            case .off:
                EmptyView()
            }
            if let message = license.message {
                Section { Text(message).font(.callout) }
            }
            if !isEarlySupporter {
                Section {
                    Text("Activating sends your license key and a hashed ID of this Mac (not your name, not the Mac's serial number) to cinenotch.cam, which checks it with our payment provider, Creem. Never video, camera or screen content. After that, about every two weeks, CineNotch asks again.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text("Trouble? Write to \(license.configuration.supportEmail).")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
        .paneScroll()
        .confirmationDialog("Deactivate CineNotch on this Mac?", isPresented: $confirmingDeactivate) {
            Button("Deactivate", role: .destructive) { Task { await license.deactivate() } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("CineNotch stops docking videos here until you activate it again. Your license stays yours.")
        }
    }

    private var isEarlySupporter: Bool {
        if case .earlySupporter = license.state { return true }
        return false
    }

    private func heading(_ reason: UnlicensedReason) -> String {
        switch reason {
        case .never:
            switch gate.trialStatus {
            case .active: return "You're trying CineNotch"
            case .expired: return "Your free trial has ended"
            case .inactive: return "Enter your license key to unlock CineNotch"
            }
        case .revoked: return "This license is no longer valid"
        case .storedInvalid: return "This Mac needs to be activated again"
        }
    }

    private func activate() {
        let entered = key
        Task {
            if await license.activate(key: entered) { key = "" }
        }
    }
}
