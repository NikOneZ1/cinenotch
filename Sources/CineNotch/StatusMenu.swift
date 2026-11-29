import AppKit
import Combine
import SwiftUI

/// Menu bar icon: what's playing, glance settings, the PiP window, Settings, quit.
/// Holding ⌥ while opening it adds the developer items.
@MainActor
final class StatusMenu: NSObject, NSMenuDelegate {
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let pip: PiPController
    private let gaze: GazeController
    private let island: IslandController
    private let collapsePause: CollapsePause
    private let awayPause: AwayPause
    private let onlookerHide: OnlookerHide
    private let updates: Updates
    private let gate: FeatureGate
    private let thumbnail: () -> CGImage?
    private let showPermissions: () -> Void
    private let showSettings: () -> Void
    private let showLicense: () -> Void
    private let calibrate: () -> Void
    private let testGaze: () -> Void
    private var cancellables = Set<AnyCancellable>()

    init(pip: PiPController, gaze: GazeController, island: IslandController, collapsePause: CollapsePause, awayPause: AwayPause,
         onlookerHide: OnlookerHide, updates: Updates, gate: FeatureGate,
         thumbnail: @escaping () -> CGImage?,
         showPermissions: @escaping () -> Void, showSettings: @escaping () -> Void, showLicense: @escaping () -> Void,
         calibrate: @escaping () -> Void, testGaze: @escaping () -> Void) {
        self.pip = pip
        self.gaze = gaze
        self.island = island
        self.collapsePause = collapsePause
        self.awayPause = awayPause
        self.onlookerHide = onlookerHide
        self.updates = updates
        self.gate = gate
        self.thumbnail = thumbnail
        self.showPermissions = showPermissions
        self.showSettings = showSettings
        self.showLicense = showLicense
        self.calibrate = calibrate
        self.testGaze = testGaze
        super.init()
        let menu = NSMenu()
        menu.delegate = self
        item.menu = menu
        // The icon fills in while a video is docked.
        pip.$isActive
            .removeDuplicates()
            .sink { [weak self] active in self?.item.button?.image = StatusIcon.image(active: active) }
            .store(in: &cancellables)
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let developer = NSEvent.modifierFlags.contains(.option)

        menu.addItem(nowPlaying())
        menu.addItem(.separator())

        if !Permissions.allGranted {
            menu.addItem(makeItem("Allow Permissions…", #selector(openPermissions), symbol: "exclamationmark.triangle"))
            menu.addItem(.separator())
        }

        // Only while licensing is on and this Mac isn't activated (nor in its trial): the core features wait, the rest of the menu stays.
        if !gate.isUnlocked {
            if gate.isNeverActivated {
                // A new Mac, its trial over: buy a license, or enter the key from the purchase email.
                menu.addItem(makeItem("Buy license", #selector(buy), symbol: "cart"))
                menu.addItem(makeItem("Enter key", #selector(enterLicenseKey), symbol: "key"))
            } else {
                menu.addItem(makeItem("Enter License Key…", #selector(enterLicenseKey), symbol: "key"))
                menu.addItem(makeItem("Buy CineNotch…", #selector(buy), symbol: "cart"))
            }
            menu.addItem(.separator())
            addFooter(to: menu, developer: developer)
            return
        }

        // During the 72-hour trial everything works; this says how long, and opens the License tab.
        if let timeLeft = gate.trialStatus.countdownText {
            menu.addItem(makeItem("Free trial: \(timeLeft)", #selector(enterLicenseKey), symbol: "clock"))
            menu.addItem(.separator())
        }

        menu.addItem(NSMenuItem.sectionHeader(title: "Glance at the Camera"))
        let gazeItem = makeItem("Reveal the Video", #selector(toggleGaze), symbol: "eye")
        gazeItem.state = gaze.isEnabled ? .on : .off
        menu.addItem(gazeItem)
        let sensitivities = NSMenu()
        for sensitivity in GazeSensitivity.allCases {
            let item = makeItem(sensitivity.title, #selector(selectSensitivity(_:)))
            item.representedObject = sensitivity.rawValue
            item.state = sensitivity == gaze.sensitivity ? .on : .off
            sensitivities.addItem(item)
        }
        let sensitivityItem = makeItem("Sensitivity", nil, symbol: "dial.medium")
        sensitivityItem.submenu = sensitivities
        menu.addItem(sensitivityItem)
        menu.addItem(makeItem(gaze.isCalibrated ? "Recalibrate…" : "Calibrate…", #selector(startCalibration), symbol: "scope"))
        let awayItem = makeItem("Pause When You Step Away", #selector(togglePausesWhenAway), symbol: "figure.walk")
        awayItem.state = awayPause.isEnabled ? .on : .off
        menu.addItem(awayItem)
        let onlookerItem = makeItem("Hide When Someone's Behind You", #selector(toggleHidesForOnlookers), symbol: "person.2")
        onlookerItem.state = onlookerHide.isEnabled ? .on : .off
        menu.addItem(onlookerItem)

        menu.addItem(.separator())
        let pauseItem = makeItem("Pause When the Island Closes", #selector(togglePausesWhenCollapsed), symbol: "pause.circle")
        pauseItem.state = collapsePause.isEnabled ? .on : .off
        menu.addItem(pauseItem)
        let sizes = NSMenu()
        for size in IslandVideoSize.allCases {
            let item = makeItem(size.title, #selector(selectVideoSize(_:)))
            item.representedObject = size.rawValue
            item.state = size == island.videoSize ? .on : .off
            sizes.addItem(item)
        }
        let sizeItem = makeItem("Video Size", nil, symbol: "arrow.up.left.and.arrow.down.right")
        sizeItem.submenu = sizes
        menu.addItem(sizeItem)
        if pip.hasWindow {
            if pip.isReleased {
                menu.addItem(makeItem("Put the Video Back in the Island", #selector(dockWindow), symbol: "pip.enter"))
            } else {
                menu.addItem(makeItem("Pop Out the Video", #selector(releaseWindow), symbol: "pip.exit"))
            }
        }

        menu.addItem(.separator())
        addFooter(to: menu, developer: developer)
    }

    private func addFooter(to menu: NSMenu, developer: Bool) {
        menu.addItem(makeItem("Settings…", #selector(openSettings), key: ",", symbol: "gearshape"))
        if updates.isAvailable {
            menu.addItem(makeItem("Check for Updates…", #selector(checkForUpdates), symbol: "arrow.down.circle"))
        }
        menu.addItem(makeItem("Quit CineNotch", #selector(quit), key: "q", symbol: "power"))

        if developer { addDeveloperItems(to: menu) }
    }

    private func addDeveloperItems(to menu: NSMenu) {
        menu.addItem(.separator())
        menu.addItem(NSMenuItem.sectionHeader(title: "Developer"))
        let hudItem = makeItem("Gaze Debug Panel", #selector(toggleHUD), symbol: "waveform.path.ecg")
        hudItem.state = gaze.isHUDVisible ? .on : .off
        menu.addItem(hudItem)
        menu.addItem(makeItem("Test Gaze Engines…", #selector(startGazeTest), symbol: "checklist"))
        if gaze.engineIDs.count > 1 {
            let engines = NSMenu()
            for id in gaze.engineIDs {
                let item = makeItem(GazeController.title(of: id), #selector(selectEngine(_:)))
                item.representedObject = id
                item.state = id == gaze.activeEngineID ? .on : .off
                if let report = gaze.reports[id] { item.toolTip = report.summary }
                engines.addItem(item)
            }
            let enginesItem = makeItem("Gaze Engine: \(gaze.activeEngineID)", nil, symbol: "cpu")
            enginesItem.submenu = engines
            menu.addItem(enginesItem)
        }
        menu.addItem(makeItem("Open Logs Folder", #selector(openLogs), symbol: "folder"))
    }

    private func nowPlaying() -> NSMenuItem {
        let state: NowPlayingCard.State
        if !gate.isUnlocked {
            state = .locked(trialEnded: gate.trialStatus.isExpired)
        } else if !Permissions.allGranted {
            state = .needsPermissions
        } else if pip.isActive {
            state = .docked(title: pip.title, thumbnail: thumbnail(), progress: pip.progress,
                            isPlaying: pip.features.playPause ? pip.isPlaying : nil)
        } else if pip.isReleased {
            state = .released(title: pip.title)
        } else {
            state = .waiting
        }
        let view = NSHostingView(rootView: NowPlayingCard(state: state))
        view.frame = NSRect(origin: .zero, size: view.fittingSize)
        let item = NSMenuItem()
        item.view = view
        return item
    }

    private func makeItem(_ title: String, _ action: Selector?, key: String = "", symbol: String? = nil) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.target = self
        if let symbol { item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil) }
        return item
    }

    @objc private func dockWindow() { pip.dock() }
    @objc private func releaseWindow() { pip.release() }
    @objc private func openPermissions() { showPermissions() }
    @objc private func openSettings() { showSettings() }
    @objc private func enterLicenseKey() { showLicense() }
    @objc private func buy() { Licensing.open(gate.buyURL) }
    @objc private func checkForUpdates() { updates.checkForUpdates() }
    @objc private func startCalibration() { calibrate() }
    @objc private func startGazeTest() { testGaze() }

    @objc private func selectSensitivity(_ sender: NSMenuItem) {
        if let raw = sender.representedObject as? String, let sensitivity = GazeSensitivity(rawValue: raw) {
            gaze.sensitivity = sensitivity
        }
    }

    @objc private func selectEngine(_ sender: NSMenuItem) {
        if let id = sender.representedObject as? String { gaze.activeEngineID = id }
    }
    @objc private func toggleHUD() { gaze.isHUDVisible.toggle() }
    @objc private func togglePausesWhenCollapsed() { collapsePause.isEnabled.toggle() }

    @objc private func selectVideoSize(_ sender: NSMenuItem) {
        if let raw = sender.representedObject as? String, let size = IslandVideoSize(rawValue: raw) { island.videoSize = size }
    }
    @objc private func togglePausesWhenAway() { awayPause.isEnabled.toggle() }
    @objc private func toggleHidesForOnlookers() { onlookerHide.isEnabled.toggle() }

    @objc private func openLogs() {
        NSWorkspace.shared.open(FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs"))
    }

    @objc private func toggleGaze() {
        gaze.isEnabled.toggle()
        if gaze.isEnabled, !gaze.isCalibrated { calibrate() }
    }
    @objc private func quit() { NSApp.terminate(nil) }
}

/// The top of the menu: the docked video, or what to do to get one.
private struct NowPlayingCard: View {
    enum State {
        case needsPermissions
        /// Licensing is on and this Mac isn't activated, nor in its trial.
        case locked(trialEnded: Bool)
        case waiting
        case released(title: String)
        /// `isPlaying` is nil when the window doesn't tell (Chrome).
        case docked(title: String, thumbnail: CGImage?, progress: Double?, isPlaying: Bool?)
    }

    let state: State

    var body: some View {
        HStack(spacing: 12) {
            artwork
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                if case let .docked(_, _, progress, _) = state, let progress {
                    ProgressView(value: progress)
                        .progressViewStyle(.linear)
                        .controlSize(.mini)
                        .tint(.primary)
                }
                Text(detail)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .frame(width: 290, alignment: .leading)
    }

    @ViewBuilder private var artwork: some View {
        switch state {
        case let .docked(_, thumbnail?, _, isPlaying):
            Image(decorative: thumbnail, scale: 2)
                .resizable()
                .aspectRatio(contentMode: .fill)
                .frame(width: 72, height: 41)
                .saturation(isPlaying == false ? 0.2 : 1)
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        default:
            Mascot(width: 54, awake: !isNeedsPermissions && !isLocked)
                .frame(width: 72, height: 41)
        }
    }

    private var isNeedsPermissions: Bool {
        if case .needsPermissions = state { return true }
        return false
    }

    private var isLocked: Bool {
        if case .locked = state { return true }
        return false
    }

    private var title: String {
        switch state {
        case .locked(trialEnded: true): return "Your free trial has ended"
        case .locked: return "CineNotch isn't activated"
        case .needsPermissions: return "CineNotch needs two permissions"
        case .waiting: return "No video yet"
        case let .released(title), let .docked(title, _, _, _): return title.isEmpty ? "Picture in Picture" : title
        }
    }

    private var detail: String {
        switch state {
        case .locked(trialEnded: true): return "Buy a license or enter your key to dock videos."
        case .locked: return "Enter your license key to dock videos."
        case .needsPermissions: return "Allow them to dock the video."
        case .waiting: return "Start Picture in Picture in Safari or Chrome."
        case .released: return "Floating outside the island."
        case let .docked(_, _, _, isPlaying):
            guard let isPlaying else { return "In the island" }
            return isPlaying ? "Playing" : "Paused"
        }
    }
}
