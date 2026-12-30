import AppKit
import Combine
import Sparkle
import SwiftUI

/// Updates through Sparkle: releases on GitHub with a signed feed. A build without feed or key has none.
@MainActor @Observable
final class Updater: NSObject, SPUUpdaterDelegate {
    static let shared = Updater()

    @ObservationIgnored private var controller: SPUStandardUpdaterController?
    @ObservationIgnored private var watching: Set<AnyCancellable> = []
    private(set) var checks = false
    private(set) var installs = false
    private(set) var lastCheck: Date?
    /// The version that waits to be installed.
    private(set) var available: String? { didSet { AppSettings.nav.dots = available == nil ? [] : ["about"] } }
    var isThere: Bool { controller != nil }

    private override init() {
        super.init()
        let info = Bundle.main.infoDictionary ?? [:], env = ProcessInfo.processInfo.environment
        guard info["SUFeedURL"] is String, info["SUPublicEDKey"] is String, Place.test == nil || env["FASTFONT_UPDATES"] == "1" else { return }
        let c = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: self, userDriverDelegate: nil), u = c.updater
        controller = c; read()
        // Sparkle's own window has the same switches. What arrives here can be older than an answer given in the meantime, so only the current value counts.
        u.publisher(for: \.automaticallyChecksForUpdates).receive(on: RunLoop.main).sink { [weak self] _ in self?.read() }.store(in: &watching)
        u.publisher(for: \.automaticallyDownloadsUpdates).receive(on: RunLoop.main).sink { [weak self] _ in self?.read() }.store(in: &watching)
    }
    private func read() {
        guard let u = controller?.updater else { return }
        if checks != u.automaticallyChecksForUpdates { checks = u.automaticallyChecksForUpdates }
        if installs != u.automaticallyDownloadsUpdates { installs = u.automaticallyDownloadsUpdates }
        if lastCheck != u.lastUpdateCheckDate { lastCheck = u.lastUpdateCheckDate }
    }

    func set(checks on: Bool) { controller?.updater.automaticallyChecksForUpdates = on; read() }
    func set(installs on: Bool) { controller?.updater.automaticallyDownloadsUpdates = on; read() }
    func look() { controller?.checkForUpdates(nil) }

    /// The card on the About page.
    var card: PartUpdates? {
        guard isThere else { return nil }
        return PartUpdates(available: available, lastChecked: lastCheck, automatic: Binding { self.checks } set: { self.set(checks: $0) }, installs: Binding { self.installs } set: { self.set(installs: $0) }) { self.look() }
    }

    #if DEV
    /// Brings the newest version from the feed without a window and gives it to Sparkle, which installs it when the app quits.
    var ready = false
    func tryOut() { set(checks: true); set(installs: true); controller?.updater.checkForUpdatesInBackground() }
    nonisolated func updater(_ updater: SPUUpdater, willInstallUpdateOnQuit item: SUAppcastItem, immediateInstallationBlock: @escaping () -> Void) -> Bool { MainActor.assumeIsolated { ready = true }; return false }
    nonisolated func updater(_ updater: SPUUpdater, didAbortWithError error: any Error) { print("update: \(error.localizedDescription)") }
    #endif

    // MARK: From Sparkle, always on the main thread

    nonisolated func updater(_ updater: SPUUpdater, didFindValidUpdate item: SUAppcastItem) {
        let version = item.displayVersionString
        MainActor.assumeIsolated { available = version }
    }
    nonisolated func updaterDidNotFindUpdate(_ updater: SPUUpdater) { MainActor.assumeIsolated { available = nil } }
    nonisolated func updater(_ updater: SPUUpdater, didFinishUpdateCycleFor check: SPUUpdateCheck, error: (any Error)?) { MainActor.assumeIsolated { read() } }
}
