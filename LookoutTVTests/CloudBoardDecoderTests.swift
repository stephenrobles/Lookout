import CloudKit
import Foundation
import Testing
@testable import LookoutTV

/// The Apple TV reads the board straight from iCloud in the form Core Data
/// stores it: `CD_<Model>` records with one `CD_<property>` field each,
/// numbers for booleans, a string for the UUID, and a `_ckAsset` twin for a
/// value too large to sit in the record. A mistake here does not crash, it
/// just looks like "no board", so the format is pinned with records built by
/// hand.
@MainActor
struct CloudBoardDecoderTests {
    private let zone = CKRecordZone.ID(zoneName: "com.apple.coredata.cloudkit.zone", ownerName: CKCurrentUserDefaultName)

    private func record(_ type: String, _ fields: [String: CKRecordValue?]) -> CKRecord {
        let record = CKRecord(recordType: type, recordID: CKRecord.ID(recordName: UUID().uuidString, zoneID: zone))
        for (name, value) in fields {
            record["CD_\(name)"] = value
        }
        return record
    }

    private func config(_ fields: [String: CKRecordValue?]) -> CKRecord {
        record(CloudBoardDecoder.RecordType.config, fields.merging(["entityName": "BoardConfig" as NSString]) { a, _ in a })
    }

    private let edited = Date(timeIntervalSince1970: 1_800_000_000)
    private let published = Date(timeIntervalSince1970: 1_800_000_600)

    // MARK: Config

    @Test func aConfigRecordDecodesEveryFieldTheBoardUses() throws {
        let board = CloudBoardDecoder.decode([config([
            "enabledPanelsRaw": "weather,cameras" as NSString,
            "panelOrderRaw": "reminders,home,cameras" as NSString,
            "wallpaperPresetRaw": "ocean" as NSString,
            "wallpaperUsesPhoto": 1 as NSNumber,
            "wallpaperDim": 0.5 as NSNumber,
            "wallpaperBlur": 12 as NSNumber,
            "selectedCameraIDsRaw": "Home|Porch,Home|Driveway" as NSString,
            "selectedAccessoryIDsRaw": "none" as NSString,
            "selectedReminderListIDsRaw": "sections,groceries" as NSString,
            "maxReminders": 9 as NSNumber,
            "showHomeAlerts": 0 as NSNumber,
            "weatherItemsRaw": "uv,sunset" as NSString,
            "lastPublishedAt": published as NSDate,
            "publishedFromDevice": "iPhone 3F2A" as NSString,
            "updatedAt": edited as NSDate,
        ])])

        let snapshot = try #require(board.snapshot)
        #expect(snapshot.hasConfig)
        #expect(snapshot.enabledPanels == [.weather, .cameras])
        #expect(snapshot.panelOrder == [.reminders, .home, .cameras])
        #expect(snapshot.wallpaperPreset == .ocean)
        #expect(snapshot.wallpaperUsesPhoto)
        #expect(snapshot.wallpaperDim == 0.5)
        #expect(snapshot.wallpaperBlur == 12)
        #expect(snapshot.selectedCameraIDs == ["Home|Porch", "Home|Driveway"])
        #expect(SourceSelection.isNone(snapshot.selectedAccessoryIDs))
        #expect(snapshot.reminderSections)
        #expect(snapshot.maxReminders == 9)
        #expect(!snapshot.showHomeAlerts)
        #expect(snapshot.weatherItems == [.uv, .sunset])
        #expect(snapshot.lastPublishedAt == published)
        #expect(snapshot.publishedFromDevice == "iPhone 3F2A")
        #expect(snapshot.updatedAt == edited)
        #expect(snapshot.freshness == published)
        #expect(board.configID != nil)
    }

    @Test func fieldsMissingFromTheRecordKeepTheModelsDefaults() throws {
        let snapshot = try #require(CloudBoardDecoder.decode([config([:])]).snapshot)
        let defaults = BoardSnapshot(config: BoardConfig())
        #expect(snapshot == defaults)
        #expect(snapshot.lastPublishedAt == nil)
        #expect(snapshot.weatherItems == nil)
        #expect(SourceSelection.isAll(snapshot.selectedCameraIDs))
    }

    @Test func noConfigRecordMeansNoBoard() {
        let board = CloudBoardDecoder.decode([record(CloudBoardDecoder.RecordType.event, ["title": "Lunch" as NSString])])
        #expect(board.snapshot == nil)
        #expect(board.configID == nil)
        #expect(board.events.count == 1)
        #expect(CloudBoardDecoder.decode([CKRecord]()).snapshot == nil)
    }

    @Test func theConfigEditedLastWinsOverABlankDuplicate() throws {
        let real = config(["updatedAt": edited as NSDate, "lastPublishedAt": edited as NSDate,
                           "selectedCameraIDsRaw": "Home|Porch" as NSString])
        // Never edited, but published a moment ago by a freshly installed app.
        let blank = config(["lastPublishedAt": published as NSDate])
        for records in [[real, blank], [blank, real]] {
            let board = CloudBoardDecoder.decode(records)
            #expect(board.configID == real.recordID)
            #expect(board.snapshot?.selectedCameraIDs == ["Home|Porch"])
        }
    }

    @Test func equalEditsFallBackToTheLatestPublish() {
        let stale = config(["updatedAt": edited as NSDate, "lastPublishedAt": edited as NSDate])
        let fresh = config(["updatedAt": edited as NSDate, "lastPublishedAt": published as NSDate])
        #expect(CloudBoardDecoder.decode([stale, fresh]).configID == fresh.recordID)
        #expect(CloudBoardDecoder.decode([fresh, stale]).configID == fresh.recordID)
    }

    @Test func aSelectionTooLargeForTheRecordIsReadFromItsAssetTwin() throws {
        let ids = (1...400).map { "Home|Accessory number \($0)" }
        let url = FileManager.default.temporaryDirectory.appending(path: "selection-\(UUID().uuidString).txt")
        try Data(ids.joined(separator: ",").utf8).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }

        let record = config(["updatedAt": edited as NSDate])
        record["CD_selectedAccessoryIDsRaw_ckAsset"] = CKAsset(fileURL: url)
        let snapshot = try #require(CloudBoardDecoder.decode([record]).snapshot)
        #expect(snapshot.selectedAccessoryIDs == ids)
    }

    // MARK: Events and reminders

    @Test func eventsDecodeAndSortByStart() throws {
        let id = UUID()
        let later = record(CloudBoardDecoder.RecordType.event, [
            "id": id.uuidString as NSString,
            "occurrenceKey": "abc|1800003600" as NSString,
            "title": "Podcast recording" as NSString,
            "startDate": edited.addingTimeInterval(3_600) as NSDate,
            "endDate": edited.addingTimeInterval(7_200) as NSDate,
            "isAllDay": 0 as NSNumber,
            "location": "Studio" as NSString,
            "calendarTitle": "Work" as NSString,
            "colorHex": "#AF52DE" as NSString,
        ])
        let earlier = record(CloudBoardDecoder.RecordType.event, [
            "title": "Vacation" as NSString,
            "startDate": edited as NSDate,
            "endDate": edited.addingTimeInterval(86_400) as NSDate,
            "isAllDay": 1 as NSNumber,
        ])

        let events = CloudBoardDecoder.decode([later, earlier, config([:])]).events
        #expect(events.map(\.title) == ["Vacation", "Podcast recording"])
        #expect(events[0].isAllDay)
        #expect(events[0].colorHex == "#0A84FF")
        // Without a key of its own an event falls back to its record name, which is unique.
        #expect(events[0].occurrenceKey == earlier.recordID.recordName)

        let event = events[1]
        #expect(event.id == id)
        #expect(event.occurrenceKey == "abc|1800003600")
        #expect(event.startDate == edited.addingTimeInterval(3_600))
        #expect(event.endDate == edited.addingTimeInterval(7_200))
        #expect(!event.isAllDay)
        #expect(event.location == "Studio")
        #expect(event.calendarTitle == "Work")
        #expect(event.colorHex == "#AF52DE")
    }

    @Test func remindersDecodeAndUndatedOnesSortLast() throws {
        let dated = record(CloudBoardDecoder.RecordType.reminder, [
            "reminderIdentifier": "r-1" as NSString,
            "title": "Return library books" as NSString,
            "dueDate": edited as NSDate,
            "hasTime": 1 as NSNumber,
            "listTitle": "Errands" as NSString,
            "colorHex": "#30D158" as NSString,
            "priority": 1 as NSNumber,
            "isFlagged": 1 as NSNumber,
        ])
        let undated = record(CloudBoardDecoder.RecordType.reminder, [
            "reminderIdentifier": "r-2" as NSString,
            "title": "Oat milk" as NSString,
            "listTitle": "Groceries" as NSString,
        ])

        let reminders = CloudBoardDecoder.decode([undated, dated]).reminders
        #expect(reminders.map(\.reminderIdentifier) == ["r-1", "r-2"])
        #expect(reminders[0].title == "Return library books")
        #expect(reminders[0].dueDate == edited)
        #expect(reminders[0].hasTime && reminders[0].isFlagged)
        #expect(reminders[0].priority == 1)
        #expect(reminders[0].listTitle == "Errands")
        #expect(reminders[0].colorHex == "#30D158")
        #expect(reminders[1].dueDate == nil)
        #expect(!reminders[1].hasTime && !reminders[1].isFlagged)
        #expect(reminders[1].colorHex == "#FF9F0A")
    }

    @Test func recordsOfOtherTypesAreIgnored() {
        let board = CloudBoardDecoder.decode([record("CD_SomethingNew", ["title": "?" as NSString]), config([:])])
        #expect(board.snapshot != nil)
        #expect(board.events.isEmpty && board.reminders.isEmpty)
    }
}
