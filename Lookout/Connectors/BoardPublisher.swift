import EventKit
import Foundation
import Observation
import SwiftData
import SwiftUI
import UIKit

/// Reads EventKit on this device and writes the agenda and reminder records
/// the TV displays. Everything runs on the main actor against the shared
/// container's main context; the volume is tiny.
@Observable
final class BoardPublisher {
    static let shared = BoardPublisher()

    let eventStore = EKEventStore()
    private(set) var calendarStatus = EKEventStore.authorizationStatus(for: .event)
    private(set) var remindersStatus = EKEventStore.authorizationStatus(for: .reminder)
    private(set) var isPublishing = false
    private(set) var lastError: String?
    private(set) var lastPublishReason: String?
    /// The other iPhone or iPad that currently publishes, when it is not
    /// this one. Automatic publishes are skipped while it is set.
    private(set) var deferringTo: String?
    /// Set when this device took publishing over from the name it had before
    /// a reinstall or a move to a new phone. Shown on the status card.
    private(set) var takeover = PublisherMemory.lastTakeover

    /// How a publish ended: saved on this device at the given moment and
    /// now waiting for iCloud, nothing to do (left to another device, or one
    /// already running), or not saved.
    enum Outcome: Sendable, Equatable { case saved(Date), skipped, failed }

    /// When a publish last saved something for iCloud to upload.
    @ObservationIgnored private(set) var lastSavedAt: Date?

    /// When EventKit last said something changed.
    @ObservationIgnored private var lastStoreChange = Date.distantPast

    private var changeObserver: NSObjectProtocol?
    private var pending: Task<Void, Never>?
    @ObservationIgnored private var pendingCount = 0
    @ObservationIgnored private var idleWaiters: [CheckedContinuation<Void, Never>] = []

    /// What this device signs its publishes with. iOS gives every phone the
    /// same generic name, so a short tail of the vendor identifier keeps two
    /// iPhones on one account apart. Shown on the TV as "Published by".
    static let deviceName: String = {
        let name = UIDevice.current.name
        let id = UIDevice.current.identifierForVendor?.uuidString ?? ""
        let tail = String(id.suffix(4))
        return tail.isEmpty ? name : "\(name) \(tail)"
    }()

    /// When this install first ran under `deviceName`. A publisher that was
    /// last heard from before then can be this device's earlier self; see
    /// `PublisherSuccession`.
    static let deviceNameSince = PublisherMemory.since(deviceName)

    /// Reminders further out than this are not published; the TV shows a
    /// handful anyway.
    private let reminderHorizonDays = 45
    private let maxPublishedReminders = 40
    /// In sections mode each list gets its own allowance, so a long
    /// grocery list cannot crowd out the others.
    private let maxPublishedPerSection = 15
    private let maxPublishedSections = 6

    init() {
        _ = Self.deviceNameSince
        changeObserver = NotificationCenter.default.addObserver(
            forName: .EKEventStoreChanged, object: eventStore, queue: .main
        ) { [weak self] _ in
            guard let self else { return }
            Task { @MainActor in
                self.lastStoreChange = .now
                self.schedulePublish(after: 2)
            }
        }
    }

    // MARK: Access

    var hasCalendarAccess: Bool { LookoutStore.isDemo || calendarStatus == .fullAccess }
    var hasRemindersAccess: Bool { LookoutStore.isDemo || remindersStatus == .fullAccess }

    /// Stand-in calendars for demo mode, so the pickers have something to show.
    @ObservationIgnored private lazy var demoCalendars: [EKCalendar] = BoardPublisher.makeDemoCalendars(
        [("Personal", "#34C759"), ("Work", "#0A84FF"), ("Family", "#FF2D55"), ("Beard.fm", "#AF52DE")],
        type: .event, store: eventStore)
    @ObservationIgnored private lazy var demoReminderLists: [EKCalendar] = BoardPublisher.makeDemoCalendars(
        [("Errands", "#FF9F0A"), ("Home", "#0A84FF"), ("Work", "#30D158")],
        type: .reminder, store: eventStore)

    private static func makeDemoCalendars(_ items: [(String, String)], type: EKEntityType, store: EKEventStore) -> [EKCalendar] {
        items.map { title, hex in
            let calendar = EKCalendar(for: type, eventStore: store)
            calendar.title = title
            calendar.cgColor = UIColor(Color(hex: hex)).cgColor
            return calendar
        }
    }

    func requestCalendarAccess() async {
        do {
            _ = try await eventStore.requestFullAccessToEvents()
        } catch {
            lastError = error.localizedDescription
        }
        refreshStatus()
        schedulePublish(after: 0)
    }

    func requestRemindersAccess() async {
        do {
            _ = try await eventStore.requestFullAccessToReminders()
        } catch {
            lastError = error.localizedDescription
        }
        refreshStatus()
        schedulePublish(after: 0)
    }

    func refreshStatus() {
        calendarStatus = EKEventStore.authorizationStatus(for: .event)
        remindersStatus = EKEventStore.authorizationStatus(for: .reminder)
    }

    var calendars: [EKCalendar] {
        if LookoutStore.isDemo { return demoCalendars }
        guard hasCalendarAccess else { return [] }
        return eventStore.calendars(for: .event).sorted(by: Self.calendarOrder)
    }

    var reminderLists: [EKCalendar] {
        if LookoutStore.isDemo { return demoReminderLists }
        guard hasRemindersAccess else { return [] }
        return eventStore.calendars(for: .reminder).sorted(by: Self.calendarOrder)
    }

    nonisolated private static func calendarOrder(_ a: EKCalendar, _ b: EKCalendar) -> Bool {
        let sa = a.source?.title ?? "", sb = b.source?.title ?? ""
        if sa != sb { return sa.localizedStandardCompare(sb) == .orderedAscending }
        return a.title.localizedStandardCompare(b.title) == .orderedAscending
    }

    // MARK: Publishing

    /// Coalesces bursts of changes (EventKit fires several notifications per
    /// edit) into one publish.
    ///
    /// `claim` marks a change the user made here (a picker, a stepper, the
    /// Publish button): this device then takes over publishing. Automatic
    /// publishes leave the job to whichever device last claimed it, so two
    /// phones on one account stop overwriting each other's agenda.
    func schedulePublish(after seconds: Double, claim: Bool = false) {
        pending?.cancel()
        pendingCount += 1
        let number = pendingCount
        pending = Task { @MainActor [weak self] in
            if seconds > 0 {
                try? await Task.sleep(for: .seconds(seconds))
            }
            if !Task.isCancelled {
                await self?.publish(reason: "change", claim: claim)
            }
            // A newer request has already taken this one's place otherwise.
            if let self, self.pendingCount == number { self.pending = nil }
        }
    }

    /// Returns once no publish is waiting out its delay or running, so
    /// `lastSavedAt` covers every change made so far.
    func waitUntilIdle() async {
        while true {
            if let waiting = pending {
                await waiting.value
            } else if isPublishing {
                await withCheckedContinuation { idleWaiters.append($0) }
            } else {
                return
            }
        }
    }

    /// Asks calendar servers for anything this device has not fetched yet.
    /// EventKit never says it is finished, so this returns at the first
    /// change it reports, or after `timeout` seconds when nothing is new.
    ///
    /// Only for publishes that start from outside, such as the Shortcuts
    /// action. The refresh can itself post `EKEventStoreChanged`, which
    /// schedules a publish; if that publish asked for a refresh as well, the
    /// two would keep each other going forever.
    func refreshSources(timeout: Double) async {
        refreshStatus()
        guard !LookoutStore.isDemo, hasCalendarAccess || hasRemindersAccess else { return }
        let asked = Date.now
        let deadline = asked.addingTimeInterval(timeout)
        eventStore.refreshSourcesIfNecessary()
        while lastStoreChange < asked, Date.now < deadline, !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(250))
        }
    }

    /// True while a publish is waiting out its delay or running.
    var isBusy: Bool { pending != nil || isPublishing }

    @discardableResult
    func publish(reason: String, claim: Bool = false) async -> Outcome {
        guard !isPublishing, !LookoutStore.isDemo, !LookoutSchemaSeed.isRequested else { return .skipped }
        isPublishing = true
        defer {
            isPublishing = false
            let waiters = idleWaiters
            idleWaiters = []
            for waiter in waiters { waiter.resume() }
        }
        refreshStatus()

        // Right after launch the store may not have caught up with iCloud.
        // An automatic publish that ran first worked from stale records: it
        // could miss that another device owns publishing, or publish a blank
        // config in place of the real one. A change the user just made here
        // does not wait.
        if !claim {
            await CloudSyncMonitor.shared.waitForInitialImport(timeout: 10)
        }

        let context = LookoutStore.container.mainContext
        let config = Self.dedupedConfig(in: context)

        let turn = PublisherSuccession.turn(.init(
            owner: config.publishedFromDevice, ownerLastPublished: config.lastPublishedAt,
            now: .now, claim: claim,
            identity: Self.deviceName, deviceName: UIDevice.current.name,
            identitySince: Self.deviceNameSince,
            publishedHere: PublisherMemory.publishedHere,
            publishedBefore: PublisherMemory.publishedBefore,
            tookOverFrom: PublisherMemory.tookOverFrom))
        if case .leave(let owner) = turn {
            deferringTo = owner
            lastPublishReason = "\(reason), left to \(owner)"
            return .skipped
        }
        deferringTo = nil

        if hasCalendarAccess {
            publishEvents(config: config, context: context)
        }
        if hasRemindersAccess {
            await publishReminders(config: config, context: context)
        }

        // `updatedAt` is left alone: it records edits, not publishes, and is
        // what decides which record wins when there are two.
        config.lastPublishedAt = .now
        config.publishedFromDevice = Self.deviceName
        // Taken before the save: the upload that carries these records can
        // only begin after it.
        let saving = Date.now
        do {
            try context.save()
            lastError = nil
            lastPublishReason = reason
            lastSavedAt = saving
            PublisherMemory.rememberPublished(as: Self.deviceName)
            if case .takeOver(let owner, let predecessor) = turn {
                takeover = PublisherMemory.rememberTakeover(from: owner, predecessor)
                lastPublishReason = "\(reason), took over from \(owner)"
            }
            return .saved(saving)
        } catch {
            lastError = error.localizedDescription
            return .failed
        }
    }

    /// Two devices can each create a config before CloudKit merges. Keep the
    /// one a person edited last (see `BoardConfig.ranked`) and drop the rest
    /// so the TV never reads a stale duplicate.
    private static func dedupedConfig(in context: ModelContext) -> BoardConfig {
        let all = BoardConfig.fetchAllRanked(in: context)
        guard let best = all.first else {
            return BoardConfig.fetchOrCreate(in: context)
        }
        for extra in all.dropFirst() {
            context.delete(extra)
        }
        return best
    }

    private func publishEvents(config: BoardConfig, context: ModelContext) {
        let calendar = Calendar.current
        let start = calendar.startOfDay(for: .now)
        let end = calendar.date(byAdding: .day, value: max(1, config.daysAhead), to: start) ?? start

        let events: [EKEvent]
        if let chosen = chosenCalendars(config.selectedCalendarIDs, for: .event) {
            let predicate = eventStore.predicateForEvents(withStart: start, end: end,
                                                          calendars: chosen.isEmpty ? nil : chosen)
            events = eventStore.events(matching: predicate).filter { event in
                if event.status == .canceled { return false }
                if let me = event.attendees?.first(where: { $0.isCurrentUser }),
                   me.participantStatus == .declined {
                    return false
                }
                return true
            }
        } else {
            events = []
        }

        let existing = (try? context.fetch(FetchDescriptor<AgendaEvent>())) ?? []
        var byKey: [String: AgendaEvent] = [:]
        for record in existing {
            if byKey[record.occurrenceKey] == nil {
                byKey[record.occurrenceKey] = record
            } else {
                context.delete(record)
            }
        }

        var kept = Set<String>()
        for event in events {
            let identifier = event.eventIdentifier ?? event.calendarItemIdentifier
            let key = "\(identifier)|\(Int(event.startDate.timeIntervalSince1970))"
            kept.insert(key)
            let record: AgendaEvent
            if let found = byKey[key] {
                record = found
            } else {
                record = AgendaEvent()
                record.occurrenceKey = key
                context.insert(record)
                byKey[key] = record
            }
            let title = event.title ?? String(localized: "Untitled")
            let location = event.location ?? ""
            let calendarTitle = event.calendar?.title ?? ""
            let hex = event.calendar?.cgColor?.lookoutHex ?? "#0A84FF"
            if record.title != title || record.startDate != event.startDate || record.endDate != event.endDate
                || record.isAllDay != event.isAllDay || record.location != location
                || record.calendarTitle != calendarTitle || record.colorHex != hex {
                record.title = title
                record.startDate = event.startDate
                record.endDate = event.endDate
                record.isAllDay = event.isAllDay
                record.location = location
                record.calendarTitle = calendarTitle
                record.colorHex = hex
                record.updatedAt = .now
            }
        }
        for (key, record) in byKey where !kept.contains(key) {
            context.delete(record)
        }
    }

    /// The calendars a selection names on this device: nil when the user
    /// chose none, an empty array for "all". Calendar identifiers differ
    /// between devices, so a selection made elsewhere that matches nothing
    /// here falls back to all rather than silently publishing nothing.
    private func chosenCalendars(_ selection: [String], for type: EKEntityType) -> [EKCalendar]? {
        guard let ids = SourceSelection.chosenIDs(selection) else { return [] }
        if ids.isEmpty { return nil }
        let selected = Set(ids)
        return eventStore.calendars(for: type).filter { selected.contains($0.calendarIdentifier) }
    }

    private struct ReminderRow: Sendable {
        var identifier: String
        var title: String
        var dueDate: Date?
        var hasTime: Bool
        var listTitle: String
        var colorHex: String
        var priority: Int
        var isFlagged: Bool
    }

    private func publishReminders(config: BoardConfig, context: ModelContext) async {
        let horizon = Calendar.current.date(byAdding: .day, value: reminderHorizonDays, to: .now) ?? .distantFuture
        let store = eventStore
        let chosen = chosenCalendars(config.selectedReminderListIDs, for: .reminder)
        let predicate = store.predicateForIncompleteReminders(withDueDateStarting: nil, ending: nil,
                                                              calendars: (chosen ?? []).isEmpty ? nil : chosen)
        // Lists shown as sections (groceries, a meal plan) are mostly
        // undated, so that mode keeps reminders without a due date too.
        let sections = config.showsReminderSections
        let untitled = String(localized: "Untitled")
        let rows: [ReminderRow] = chosen == nil ? [] : await withCheckedContinuation { continuation in
            store.fetchReminders(matching: predicate) { reminders in
                let rows: [ReminderRow] = (reminders ?? []).compactMap { reminder in
                    let components = reminder.dueDateComponents
                    let due = components.flatMap { Calendar.current.date(from: $0) }
                    if let due {
                        guard due <= horizon else { return nil }
                    } else if !sections {
                        return nil
                    }
                    return ReminderRow(
                        identifier: reminder.calendarItemIdentifier,
                        title: reminder.title ?? untitled,
                        dueDate: due,
                        hasTime: components?.hour != nil,
                        listTitle: reminder.calendar?.title ?? "",
                        colorHex: reminder.calendar?.cgColor?.lookoutHex ?? "#FF9F0A",
                        priority: reminder.priority,
                        isFlagged: false
                    )
                }
                continuation.resume(returning: rows)
            }
        }
        let byDue: (ReminderRow, ReminderRow) -> Bool = { a, b in
            switch (a.dueDate, b.dueDate) {
            case let (x?, y?): x < y
            case (_?, nil): true
            case (nil, _?): false
            case (nil, nil): a.title.localizedStandardCompare(b.title) == .orderedAscending
            }
        }
        let sorted: [ReminderRow]
        if sections {
            let groups = Dictionary(grouping: rows, by: \.listTitle)
            sorted = groups.keys.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
                .prefix(maxPublishedSections)
                .flatMap { (groups[$0] ?? []).sorted(by: byDue).prefix(maxPublishedPerSection) }
        } else {
            sorted = Array(rows.sorted(by: byDue).prefix(maxPublishedReminders))
        }

        let existing = (try? context.fetch(FetchDescriptor<ReminderItem>())) ?? []
        var byID: [String: ReminderItem] = [:]
        for record in existing {
            if byID[record.reminderIdentifier] == nil {
                byID[record.reminderIdentifier] = record
            } else {
                context.delete(record)
            }
        }
        var kept = Set<String>()
        for row in sorted {
            kept.insert(row.identifier)
            let record: ReminderItem
            if let found = byID[row.identifier] {
                record = found
            } else {
                record = ReminderItem()
                record.reminderIdentifier = row.identifier
                context.insert(record)
                byID[row.identifier] = record
            }
            if record.title != row.title || record.dueDate != row.dueDate || record.hasTime != row.hasTime
                || record.listTitle != row.listTitle || record.colorHex != row.colorHex
                || record.priority != row.priority || record.isFlagged != row.isFlagged {
                record.title = row.title
                record.dueDate = row.dueDate
                record.hasTime = row.hasTime
                record.listTitle = row.listTitle
                record.colorHex = row.colorHex
                record.priority = row.priority
                record.isFlagged = row.isFlagged
                record.updatedAt = .now
            }
        }
        for (identifier, record) in byID where !kept.contains(identifier) {
            context.delete(record)
        }
    }
}
