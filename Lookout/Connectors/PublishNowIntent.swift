import AppIntents
import Foundation

/// "Publish now" in the Shortcuts app. An automation runs it when Calendar is
/// closed or at set times, so the Apple TV catches up without anyone opening
/// Lookout. It runs in the background and while the phone is locked.
struct PublishNowIntent: AppIntent {
    static let title: LocalizedStringResource = "Publish now"
    static let description = IntentDescription("Sends your latest calendar events and reminders to the Apple TV board.")
    static let supportedModes: IntentModes = .background
    static let authenticationPolicy: IntentAuthenticationPolicy = .alwaysAllowed

    func perform() async throws -> some IntentResult {
        try await ShortcutPublish.run()
        return .result()
    }
}

/// Lists the action on Lookout's own page in Shortcuts, with nothing to set up.
struct LookoutShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: PublishNowIntent(),
                    phrases: ["Publish now with \(.applicationName)"],
                    shortTitle: "Publish now",
                    systemImageName: "arrow.up.circle")
    }
}

/// One run of the Shortcuts action: fetch, publish, upload.
enum ShortcutPublish {
    /// iOS gives an intent 30 seconds in the background. Everything below
    /// shares this much of it, as in `BackgroundRefresh`.
    private static let budget: TimeInterval = 25
    /// How much of that may go on waiting for calendar servers to answer.
    private static let refreshLimit: TimeInterval = 5

    enum Failure: Error, CustomLocalizedStringResourceConvertible {
        case notSaved

        var localizedStringResource: LocalizedStringResource {
            "Lookout could not publish. Open the app to see why."
        }
    }

    static func run() async throws {
        let publisher = BoardPublisher.shared
        let started = Date.now
        let deadline = started.addingTimeInterval(budget)

        await publisher.refreshSources(timeout: refreshLimit)
        // Whatever the refresh brought in has already scheduled a publish of
        // its own. Let that one do the work instead of adding a second.
        while publisher.isBusy, Date.now < deadline, !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(250))
        }

        let saved: Date
        if let last = publisher.lastSavedAt, last >= started {
            saved = last
        } else {
            // Not a claim: an automation on a second iPhone must not take the
            // board away from the one that owns publishing.
            switch await publisher.publish(reason: "shortcut") {
            case .saved(let date): saved = date
            case .skipped: return
            case .failed: throw Failure.notSaved
            }
        }
        // iOS may suspend the app as soon as this returns, so hold on until
        // the upload has ended. One that fails or runs late is not an error
        // here: the records are saved, the mirror tries again by itself, and
        // the status card shows the problem.
        _ = await CloudSyncMonitor.shared.waitForExport(of: saved, timeout: deadline.timeIntervalSinceNow)
    }
}
