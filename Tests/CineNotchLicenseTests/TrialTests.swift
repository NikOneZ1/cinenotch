import XCTest
@testable import CineNotchLicense

/// The 72-hour trial: the countdown math, the clock set back, the two copies of the record, and the license winning over it.
/// Everything here is in memory (clock, stores): no Keychain, no network.
private let hour: TimeInterval = 3600
private let day: TimeInterval = 86400
/// 2026-11-01T12:00:00Z
private let t0 = Date(timeIntervalSince1970: 1_793_534_400)

private final class Clock {
    var date: Date
    init(_ date: Date) { self.date = date }
}

final class TrialClockTests: XCTestCase {
    private func status(after elapsed: TimeInterval) -> TrialStatus {
        TrialClock.status(of: TrialRecord(startDate: t0, lastSeenDate: t0), now: t0.addingTimeInterval(elapsed))
    }

    private func text(after elapsed: TimeInterval) -> String? { status(after: elapsed).countdownText }
    private func text(remaining: TimeInterval) -> String? { TrialStatus.active(remaining: remaining).countdownText }

    func testDurationIs72Hours() {
        XCTAssertEqual(TrialClock.duration, 72 * hour)
    }

    func testRemainingTimeIsTheSourceOfTruth() {
        XCTAssertEqual(status(after: 0), .active(remaining: 72 * hour), "first launch")
        XCTAssertEqual(status(after: hour), .active(remaining: 71 * hour))
        XCTAssertEqual(status(after: 72 * hour - 1), .active(remaining: 1))
        XCTAssertEqual(status(after: 72 * hour), .expired, "at exactly 72h")
        XCTAssertEqual(status(after: 72 * hour + 1), .expired)
        XCTAssertEqual(status(after: 400 * day), .expired)
    }

    func testCountdownOverTheTrial() {
        XCTAssertEqual(text(after: 0), "3 days left", "first launch")
        XCTAssertEqual(text(after: day), "2 days left", "24h elapsed")
        XCTAssertEqual(text(after: 2 * day), "24 hours left", "48h elapsed: switch to hours")
        XCTAssertEqual(text(after: 71 * hour), "1 hour left", "1 hour remaining")
        XCTAssertEqual(text(after: 71 * hour + 1), "Less than 1 hour left")
        XCTAssertEqual(text(after: 72 * hour - 1), "Less than 1 hour left", "the last second")
        XCTAssertNil(text(after: 72 * hour), "ended at exactly 72h")
        XCTAssertNil(text(after: 73 * hour))
    }

    func testCountdownRoundsUpAtTheBoundaries() {
        // 72h and 48h remaining.
        XCTAssertEqual(text(remaining: 72 * hour), "3 days left", "exactly 72h")
        XCTAssertEqual(text(remaining: 48 * hour + 1), "3 days left", "just over 48h")
        XCTAssertEqual(text(remaining: 48 * hour), "2 days left", "exactly 48h")
        XCTAssertEqual(text(remaining: 48 * hour - 1), "2 days left", "just under 48h")
        // 24h remaining: days switch to hours.
        XCTAssertEqual(text(remaining: 24 * hour + 1), "2 days left", "just over 24h")
        XCTAssertEqual(text(remaining: 24 * hour), "24 hours left", "exactly 24h")
        XCTAssertEqual(text(remaining: 24 * hour - 1), "24 hours left", "just under 24h")
        XCTAssertEqual(text(remaining: 23 * hour), "23 hours left")
        // 2h and 1h remaining.
        XCTAssertEqual(text(remaining: 2 * hour), "2 hours left", "exactly 2h")
        XCTAssertEqual(text(remaining: hour + 1), "2 hours left", "just over 1h")
        XCTAssertEqual(text(remaining: hour), "1 hour left", "exactly 1h")
        XCTAssertEqual(text(remaining: hour - 1), "Less than 1 hour left", "just under 1h")
        XCTAssertEqual(text(remaining: 1), "Less than 1 hour left")
    }

    func testCountdownCases() {
        XCTAssertEqual(TrialStatus.active(remaining: 72 * hour).countdown, .days(3))
        XCTAssertEqual(TrialStatus.active(remaining: 24 * hour).countdown, .hours(24))
        XCTAssertEqual(TrialStatus.active(remaining: hour).countdown, .hours(1))
        XCTAssertEqual(TrialStatus.active(remaining: 59 * 60).countdown, .lessThanOneHour)
        XCTAssertNil(TrialStatus.expired.countdown)
        XCTAssertNil(TrialStatus.inactive.countdown)
    }

    func testCountdownText() {
        XCTAssertEqual(TrialStatus.Countdown.days(3).text, "3 days left")
        XCTAssertEqual(TrialStatus.Countdown.days(2).text, "2 days left")
        XCTAssertEqual(TrialStatus.Countdown.hours(24).text, "24 hours left")
        XCTAssertEqual(TrialStatus.Countdown.hours(2).text, "2 hours left")
        XCTAssertEqual(TrialStatus.Countdown.hours(1).text, "1 hour left")
        XCTAssertEqual(TrialStatus.Countdown.lessThanOneHour.text, "Less than 1 hour left")
        XCTAssertNil(TrialStatus.expired.countdownText)
        XCTAssertNil(TrialStatus.inactive.countdownText)
    }

    func testExpiryIsAHardStop() {
        let expired = status(after: 72 * hour)
        XCTAssertFalse(expired.isActive)
        XCTAssertTrue(expired.isExpired)
        XCTAssertFalse(TrialAccess.isUnlocked(.unlicensed(.never), trial: expired))
        XCTAssertTrue(status(after: 72 * hour - 1).isActive)
    }

    func testClockSetBackDoesNotGiveTimeBack() {
        // Used for 36 hours, then the clock goes back a day.
        let record = TrialRecord(startDate: t0, lastSeenDate: t0.addingTimeInterval(36 * hour))
        XCTAssertEqual(TrialClock.status(of: record, now: record.lastSeenDate), .active(remaining: 36 * hour))
        let setBack = TrialClock.status(of: record, now: t0.addingTimeInterval(12 * hour))
        XCTAssertEqual(setBack, .active(remaining: 36 * hour))
        XCTAssertEqual(setBack.countdownText, "2 days left")
        // Last-seen never moves back.
        XCTAssertEqual(TrialClock.touched(record, now: t0), record)
    }

    func testClockSetBeforeTheStartDoesNotStartOver() {
        let record = TrialRecord(startDate: t0, lastSeenDate: t0.addingTimeInterval(70 * hour))
        let status = TrialClock.status(of: record, now: t0.addingTimeInterval(-30 * day))
        XCTAssertEqual(status, .active(remaining: 2 * hour))
        XCTAssertEqual(status.countdownText, "2 hours left")
        let expired = TrialRecord(startDate: t0, lastSeenDate: t0.addingTimeInterval(4 * day))
        XCTAssertEqual(TrialClock.status(of: expired, now: t0.addingTimeInterval(-30 * day)), .expired)
    }

    func testMergeIsConservative() {
        let a = TrialRecord(startDate: t0, lastSeenDate: t0.addingTimeInterval(day))
        let b = TrialRecord(startDate: t0.addingTimeInterval(2 * day), lastSeenDate: t0.addingTimeInterval(3 * day))
        let merged = TrialClock.merge(a, b)
        XCTAssertEqual(merged.startDate, t0)
        XCTAssertEqual(merged.lastSeenDate, t0.addingTimeInterval(3 * day))
        XCTAssertEqual(TrialClock.merge(b, a), merged)
        XCTAssertNil(TrialClock.merge([]))
    }
}

final class TrialAccessTests: XCTestCase {
    private let licensed = LicenseState.licensed(LicenseSummary(keyHint: "…ABCD", activatedAt: t0, lastValidatedAt: t0, needsReconnect: false))
    private let early = LicenseState.earlySupporter(since: t0)

    func testTrialUnlocksOnlyANeverActivatedMac() {
        XCTAssertTrue(TrialAccess.isUnlocked(.unlicensed(.never), trial: .active(remaining: 3 * hour)))
        XCTAssertFalse(TrialAccess.isUnlocked(.unlicensed(.never), trial: .expired))
        XCTAssertFalse(TrialAccess.isUnlocked(.unlicensed(.never), trial: .inactive))
        XCTAssertFalse(TrialAccess.isUnlocked(.unlicensed(.revoked), trial: .active(remaining: 5 * hour)), "revoked stays locked")
        XCTAssertFalse(TrialAccess.isUnlocked(.unlicensed(.storedInvalid), trial: .active(remaining: 5 * hour)), "damaged stays locked")
    }

    func testLicenseWinsOverTheTrial() {
        for state in [licensed, early, LicenseState.off] {
            for trial in [TrialStatus.inactive, .active(remaining: 2 * day), .expired] {
                XCTAssertTrue(TrialAccess.isUnlocked(state, trial: trial), "\(state) \(trial)")
                XCTAssertEqual(TrialAccess.visibleStatus(state, trial: trial), .inactive, "no trial UI for \(state)")
            }
        }
        for reason in [UnlicensedReason.revoked, .storedInvalid] {
            XCTAssertEqual(TrialAccess.visibleStatus(.unlicensed(reason), trial: .active(remaining: 2 * day)), .inactive)
            XCTAssertFalse(TrialAccess.appliesTo(.unlicensed(reason)))
        }
        XCTAssertEqual(TrialAccess.visibleStatus(.unlicensed(.never), trial: .active(remaining: 2 * day)), .active(remaining: 2 * day))
        // The license's own answer doesn't change because of a trial.
        XCTAssertFalse(LicenseState.unlicensed(.never).isUnlocked)
    }
}

final class TrialStoreTests: XCTestCase {
    private var suites: [String] = []

    override func tearDown() {
        for name in suites { UserDefaults().removePersistentDomain(forName: name) }
        suites = []
        super.tearDown()
    }

    private func defaultsStore() -> DefaultsTrialStore {
        let name = "cinenotch.trial.tests.\(UUID().uuidString)"
        suites.append(name)
        return DefaultsTrialStore(defaults: UserDefaults(suiteName: name)!, startKey: "CNTrialStart", lastSeenKey: "CNTrialLastSeen")
    }

    func testDefaultsRoundTrip() throws {
        let store = defaultsStore()
        XCTAssertNil(try store.load())
        let record = TrialRecord(startDate: t0, lastSeenDate: t0.addingTimeInterval(hour))
        try store.save(record)
        XCTAssertEqual(try store.load(), record)
        store.clear()
        XCTAssertNil(try store.load())
    }

    func testDefaultsWithOnlyALastSeenCountsAsUsedUp() throws {
        let store = defaultsStore()
        store.defaults.set(t0, forKey: store.lastSeenKey)
        let record = try XCTUnwrap(store.load())
        XCTAssertEqual(TrialClock.status(of: record, now: t0), .expired)
    }

    func testEitherCopyAloneRestores() throws {
        let record = TrialRecord(startDate: t0, lastSeenDate: t0.addingTimeInterval(2 * day))
        // Keychain kept, defaults deleted.
        let keychain = MemoryTrialStore(record)
        let defaults = defaultsStore()
        let mirrored = MirroredTrialStore([keychain, defaults])
        XCTAssertEqual(try mirrored.load(), record)
        try mirrored.save(record)
        XCTAssertEqual(try defaults.load(), record, "the deleted copy is written back")

        // Defaults kept, Keychain deleted.
        let keychain2 = MemoryTrialStore()
        let defaults2 = defaultsStore()
        try defaults2.save(record)
        let mirrored2 = MirroredTrialStore([keychain2, defaults2])
        XCTAssertEqual(try mirrored2.load(), record)
        try mirrored2.save(record)
        XCTAssertEqual(keychain2.record, record)
    }

    func testDisagreeingCopiesMergeConservativelyAndBothAreFixed() throws {
        let keychain = MemoryTrialStore(TrialRecord(startDate: t0, lastSeenDate: t0.addingTimeInterval(day)))
        let defaults = MemoryTrialStore(TrialRecord(startDate: t0.addingTimeInterval(3 * day), lastSeenDate: t0.addingTimeInterval(4 * day)))
        let mirrored = MirroredTrialStore([keychain, defaults])
        let merged = try XCTUnwrap(mirrored.load())
        XCTAssertEqual(merged, TrialRecord(startDate: t0, lastSeenDate: t0.addingTimeInterval(4 * day)))
        try mirrored.save(merged)
        XCTAssertEqual(keychain.record, merged)
        XCTAssertEqual(defaults.record, merged)
    }

    func testSavingNeverMovesACopyTheWrongWay() throws {
        let stored = TrialRecord(startDate: t0, lastSeenDate: t0.addingTimeInterval(5 * day))
        let keychain = MemoryTrialStore(stored)
        let mirrored = MirroredTrialStore([keychain])
        try mirrored.save(TrialRecord(startDate: t0.addingTimeInterval(day), lastSeenDate: t0.addingTimeInterval(2 * day)))
        XCTAssertEqual(keychain.record, stored)
    }

    func testAnUnreadableCopyIsNotNoTrial() throws {
        let keychain = MemoryTrialStore(TrialRecord(startDate: t0, lastSeenDate: t0))
        keychain.failingReads = 1
        let mirrored = MirroredTrialStore([keychain, MemoryTrialStore()])
        XCTAssertThrowsError(try mirrored.load(), "nothing readable, one copy unreadable: wait, don't start over")
        // An unreadable copy is left alone by a save (it could hold an earlier start).
        keychain.failingReads = 1
        let other = MemoryTrialStore()
        try MirroredTrialStore([keychain, other]).save(TrialRecord(startDate: t0.addingTimeInterval(day), lastSeenDate: t0.addingTimeInterval(day)))
        XCTAssertEqual(keychain.record, TrialRecord(startDate: t0, lastSeenDate: t0))
        XCTAssertNotNil(other.record)
    }

    func testDebugAndRealKeysAreSeparate() throws {
        let real = MirroredTrialStore.keychainAndDefaults(account: "activation").stores.compactMap { $0 as? DefaultsTrialStore }.first
        let debug = MirroredTrialStore.keychainAndDefaults(account: "debug-activation").stores.compactMap { $0 as? DefaultsTrialStore }.first
        XCTAssertEqual(real?.startKey, "CNTrialStart")
        XCTAssertEqual(real?.lastSeenKey, "CNTrialLastSeen")
        XCTAssertEqual(debug?.startKey, "CNDebugTrialStart")
        XCTAssertEqual(debug?.lastSeenKey, "CNDebugTrialLastSeen")
        let realKeychain = MirroredTrialStore.keychainAndDefaults(account: "activation").stores.compactMap { $0 as? KeychainTrialStore }.first
        let debugKeychain = MirroredTrialStore.keychainAndDefaults(account: "debug-activation").stores.compactMap { $0 as? KeychainTrialStore }.first
        XCTAssertEqual(realKeychain?.account, "activation.trial")
        XCTAssertEqual(debugKeychain?.account, "debug-activation.trial")
        XCTAssertEqual(realKeychain?.service, "com.cinenotch.CineNotch.license")
    }
}

@MainActor
final class TrialManagerTests: XCTestCase {
    private func manager(_ store: TrialStoring, _ clock: Clock, fixed: TimeInterval? = nil) -> TrialManager {
        TrialManager(store: store, now: { clock.date }, fixedRemaining: fixed)
    }

    func testNothingHappensUntilStarted() {
        let store = MemoryTrialStore()
        let m = manager(store, Clock(t0))
        m.refresh()
        XCTAssertEqual(m.status, .inactive)
        XCTAssertNil(store.record)
        XCTAssertEqual(store.saves, 0)
    }

    func testFirstLaunchRecordsOnceAndCountsDown() {
        let store = MemoryTrialStore()
        let clock = Clock(t0)
        let m = manager(store, clock)
        m.start()
        XCTAssertEqual(m.status, .active(remaining: 72 * hour))
        XCTAssertEqual(m.status.countdownText, "3 days left")
        XCTAssertEqual(store.record, TrialRecord(startDate: t0, lastSeenDate: t0))
        clock.date = t0.addingTimeInterval(day + hour)
        m.refresh()
        XCTAssertEqual(m.status, .active(remaining: 47 * hour))
        XCTAssertEqual(m.status.countdownText, "2 days left")
        XCTAssertEqual(store.record?.startDate, t0, "the start is recorded once")
        XCTAssertEqual(store.record?.lastSeenDate, clock.date)
        clock.date = t0.addingTimeInterval(2 * day)
        m.refresh()
        XCTAssertEqual(m.status.countdownText, "24 hours left")
        clock.date = t0.addingTimeInterval(72 * hour)
        m.refresh()
        XCTAssertEqual(m.status, .expired)
        m.stop()

        // A later launch picks the same record up.
        clock.date = t0.addingTimeInterval(day)
        let again = manager(store, clock)
        again.start()
        XCTAssertEqual(again.status, .expired, "the clock set back after expiry doesn't reopen it")
        again.stop()
    }

    func testClockSetBackAtLaunch() {
        let store = MemoryTrialStore(TrialRecord(startDate: t0, lastSeenDate: t0.addingTimeInterval(50 * hour)))
        let clock = Clock(t0.addingTimeInterval(-10 * day))
        let m = manager(store, clock)
        m.start()
        XCTAssertEqual(m.status, .active(remaining: 22 * hour))
        XCTAssertEqual(m.status.countdownText, "22 hours left")
        XCTAssertEqual(store.record?.startDate, t0, "no new window")
        XCTAssertEqual(store.record?.lastSeenDate, t0.addingTimeInterval(50 * hour), "last-seen never moves back")
        m.stop()
    }

    func testDeletingTheStoreDuringARunDoesNotRestart() {
        let store = MemoryTrialStore()
        let clock = Clock(t0)
        let m = manager(store, clock)
        m.start()
        clock.date = t0.addingTimeInterval(day)
        m.refresh()
        store.clear()
        clock.date = t0.addingTimeInterval(day + hour)
        m.refresh()
        XCTAssertEqual(m.status, .active(remaining: 47 * hour))
        XCTAssertEqual(store.record?.startDate, t0)
        m.stop()
    }

    func testUnreadableStoreDoesNotStartATrial() {
        let store = MemoryTrialStore(TrialRecord(startDate: t0.addingTimeInterval(-10 * day), lastSeenDate: t0))
        store.failingReads = 1
        let m = manager(store, Clock(t0))
        m.start()
        XCTAssertEqual(m.status, .inactive)
        XCTAssertEqual(store.saves, 0, "nothing written while unreadable")
        m.refresh()
        XCTAssertEqual(m.status, .expired)
        m.stop()
    }

    func testPinnedTimeLeftNeverTouchesTheStore() {
        let store = MemoryTrialStore()
        let m = manager(store, Clock(t0), fixed: 2 * day)
        m.start()
        XCTAssertEqual(m.status, .active(remaining: 2 * day))
        XCTAssertEqual(m.status.countdownText, "2 days left")
        m.refresh()
        XCTAssertEqual(m.status, .active(remaining: 2 * day))
        XCTAssertNil(store.record)
        XCTAssertEqual(store.saves, 0)

        let hours = manager(store, Clock(t0), fixed: TrialManager.pinnedRemaining(daysLeft: nil, hoursLeft: 5))
        hours.start()
        XCTAssertEqual(hours.status.countdownText, "5 hours left")
        XCTAssertNil(store.record)

        let ended = manager(store, Clock(t0), fixed: 0)
        ended.start()
        XCTAssertEqual(ended.status, .expired)
        XCTAssertNil(store.record)
        XCTAssertEqual(store.saves, 0)
    }

    func testPinnedRemainingFromTheDebugFlags() {
        func text(days: Int?, hours: Int?) -> String? {
            let m = TrialManager(store: MemoryTrialStore(), fixedRemaining: TrialManager.pinnedRemaining(daysLeft: days, hoursLeft: hours))
            m.start()
            return m.status.countdownText
        }
        XCTAssertNil(TrialManager.pinnedRemaining(daysLeft: nil, hoursLeft: nil), "no flag: a real clock")
        // --debug-trial-days-left: n × 24 hours, through the same text as a real clock.
        XCTAssertEqual(TrialManager.pinnedRemaining(daysLeft: 1, hoursLeft: nil), 24 * hour)
        XCTAssertEqual(TrialManager.pinnedRemaining(daysLeft: 0, hoursLeft: nil), 0)
        XCTAssertEqual(text(days: 3, hours: nil), "3 days left")
        XCTAssertEqual(text(days: 2, hours: nil), "2 days left")
        XCTAssertEqual(text(days: 1, hours: nil), "24 hours left", "1 day is the hours switch")
        XCTAssertNil(text(days: 0, hours: nil), "0 is ended")
        // --debug-trial-hours-left: n hours.
        XCTAssertEqual(TrialManager.pinnedRemaining(daysLeft: nil, hoursLeft: 24), 24 * hour)
        XCTAssertEqual(text(days: nil, hours: 24), "24 hours left")
        XCTAssertEqual(text(days: nil, hours: 2), "2 hours left")
        XCTAssertEqual(text(days: nil, hours: 1), "1 hour left")
        XCTAssertNil(text(days: nil, hours: 0), "0 is ended")
        // Both set: hours-left wins.
        XCTAssertEqual(text(days: 3, hours: 1), "1 hour left")
        XCTAssertNil(text(days: 3, hours: 0))
        XCTAssertEqual(text(days: 0, hours: 5), "5 hours left")
    }

    func testBuyURL() {
        XCTAssertEqual(TrialManager.buyURL.absoluteString, "https://cinenotch.cam/?ref=trial")
    }
}

/// The license manager's side: the trial waits for a real decision, never the placeholder shown before the Keychain is read.
@MainActor
final class TrialLicenseStateTests: XCTestCase {
    private final class NoServer: LicenseServing, @unchecked Sendable {
        var calls = 0
        func activate(key: String, deviceID: String, deviceLabel: String, instanceID: String?) async throws -> LicenseGrant {
            calls += 1
            throw LicenseServerError.unavailable
        }
        func validate(key: String, instanceID: String, deviceID: String) async throws -> LicenseGrant {
            calls += 1
            throw LicenseServerError.unavailable
        }
        func deactivate(key: String, instanceID: String, deviceID: String) async throws { calls += 1 }
    }

    private var config: LicenseConfiguration {
        LicenseConfiguration(info: ["LicensingEnabled": true, "LicensePublicKey": "21B8rmQKBmwFXoNOwRBCp0Wqv0erC7zH8e4FZWVfDsQ="])
    }

    func testStateIsKnownOnlyAfterTheKeychainIsRead() {
        let store = MemoryLicenseStore()
        store.failingReads = 1
        let server = NoServer()
        let m = LicenseManager(configuration: config, store: store, server: server, deviceID: "d", deviceLabel: "t", now: { t0 })
        XCTAssertEqual(m.state, .unlicensed(.never))
        XCTAssertFalse(m.isStateKnown, "the locked placeholder isn't a decision")
        m.start()
        XCTAssertFalse(m.isStateKnown, "unreadable Keychain: still undecided")
        m.stop()

        let fresh = LicenseManager(configuration: config, store: MemoryLicenseStore(), server: server, deviceID: "d", deviceLabel: "t", now: { t0 })
        fresh.start()
        XCTAssertTrue(fresh.isStateKnown)
        XCTAssertTrue(TrialAccess.appliesTo(fresh.state))
        fresh.stop()

        let early = LicenseManager(configuration: config, store: MemoryLicenseStore(), server: server, deviceID: "d", deviceLabel: "t",
                                   now: { t0 }, priorInstall: true)
        early.start()
        XCTAssertTrue(early.isStateKnown)
        XCTAssertFalse(TrialAccess.appliesTo(early.state))
        early.stop()

        let pinned = LicenseManager(configuration: LicenseConfiguration(), store: MemoryLicenseStore(), server: server,
                                    deviceID: "d", deviceLabel: "t", fixedState: .unlicensed(.revoked))
        XCTAssertTrue(pinned.isStateKnown)
        XCTAssertFalse(TrialAccess.isUnlocked(pinned.state, trial: .active(remaining: 72 * hour)))
        XCTAssertEqual(server.calls, 0, "no network")
    }
}
