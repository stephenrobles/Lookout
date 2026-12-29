import Foundation
import SwiftData
import Testing
@testable import Lookout

/// Which config record is "the board" when there is more than one, and what
/// a brand-new record looks like. Getting this wrong is how a reinstall once
/// replaced a finished board with a blank one.
@MainActor
struct BoardConfigTests {
    private func makeContext() throws -> ModelContext {
        let configuration = ModelConfiguration(schema: LookoutStore.schema, isStoredInMemoryOnly: true,
                                               cloudKitDatabase: .none)
        return ModelContext(try ModelContainer(for: LookoutStore.schema, configurations: [configuration]))
    }

    private func config(edited: Date = .distantPast, published: Date? = nil) -> BoardConfig {
        let config = BoardConfig()
        config.updatedAt = edited
        config.lastPublishedAt = published
        return config
    }

    @Test func aNewConfigIsUnstamped() throws {
        let context = try makeContext()
        let created = BoardConfig.fetchOrCreate(in: context)
        #expect(created.updatedAt == .distantPast)
        #expect(created.lastPublishedAt == nil)
        // Asking again returns the same record instead of making another.
        #expect(BoardConfig.fetchOrCreate(in: context) === created)
        #expect(BoardConfig.fetchAllRanked(in: context).count == 1)
    }

    @Test func anEditedConfigOutranksABlankOneHoweverRecentlyTheBlankWasPublished() {
        let real = config(edited: Date(timeIntervalSinceNow: -86_400), published: Date(timeIntervalSinceNow: -3_600))
        let blank = config(published: .now)
        #expect(BoardConfig.ranked([blank, real]).first === real)
        #expect(BoardConfig.ranked([real, blank]).first === real)
    }

    @Test func theMostRecentlyEditedConfigWins() {
        let older = config(edited: Date(timeIntervalSinceNow: -600))
        let newer = config(edited: Date(timeIntervalSinceNow: -60))
        #expect(BoardConfig.ranked([older, newer]).first === newer)
    }

    @Test func equalEditsFallBackToTheLatestPublish() {
        let edited = Date(timeIntervalSinceNow: -600)
        let stale = config(edited: edited, published: Date(timeIntervalSinceNow: -500))
        let fresh = config(edited: edited, published: Date(timeIntervalSinceNow: -5))
        let never = config(edited: edited)
        #expect(BoardConfig.ranked([never, stale, fresh]).map { $0 === fresh } == [true, false, false])
        #expect(BoardConfig.ranked([never, stale, fresh]).last === never)
    }

    @Test func theRealConfigWinsWhenItArrivesAfterABlankWasCreated() throws {
        // A reinstall: the app makes a blank record, then iCloud delivers the real one.
        let context = try makeContext()
        let blank = BoardConfig.fetchOrCreate(in: context)
        let real = config(edited: Date(timeIntervalSinceNow: -86_400), published: Date(timeIntervalSinceNow: -60))
        real.selectedCameraIDs = ["Home|Porch"]
        real.updatedAt = Date(timeIntervalSinceNow: -86_400)
        context.insert(real)
        try context.save()
        #expect(BoardConfig.fetchCurrent(in: context) === real)
        #expect(BoardConfig.fetchAllRanked(in: context).last === blank)
    }

    @Test func freshnessIsTheLaterOfEditAndPublish() {
        let edit = Date(timeIntervalSinceNow: -100)
        let publish = Date(timeIntervalSinceNow: -10)
        #expect(config(edited: edit, published: publish).freshness == publish)
        #expect(config(edited: publish, published: edit).freshness == publish)
        #expect(config(edited: edit).freshness == edit)
        #expect(config().freshness == .distantPast)
    }

    @Test func settingAValueStampsTheEdit() {
        let config = BoardConfig()
        let before = Date.now
        config.selectedAccessoryIDs = ["Home|Front Door"]
        #expect(config.updatedAt >= before)
    }

    // MARK: Stored lists

    @Test func listsSurviveTheirCommaSeparatedStorage() {
        #expect(BoardConfig.split("a, b ,,c") == ["a", "b", "c"])
        #expect(BoardConfig.split("") == [])
        #expect(BoardConfig.split(BoardConfig.join(["x", "y"])) == ["x", "y"])
    }

    @Test func theSectionsMarkerRidesAlongWithoutShowingUpAsAList() {
        let config = BoardConfig()
        config.selectedReminderListIDs = ["groceries", "todo"]
        config.showsReminderSections = true
        #expect(config.selectedReminderListIDs == ["groceries", "todo"])
        #expect(config.showsReminderSections)

        // Changing the lists keeps the switch; turning the switch off keeps the lists.
        config.selectedReminderListIDs = ["todo"]
        #expect(config.showsReminderSections)
        config.showsReminderSections = false
        #expect(config.selectedReminderListIDs == ["todo"])
        #expect(!config.selectedReminderListIDsRaw.contains(SourceSelection.sectionsMarker))
    }

    @Test func panelOrderAlwaysHoldsEveryRightColumnPanelOnce() {
        #expect(BoardConfig.normalizedOrder([.reminders]) == [.reminders, .cameras, .home])
        #expect(BoardConfig.normalizedOrder([.home, .home, .weather, .cameras]) == [.home, .cameras, .reminders])
        #expect(BoardConfig.normalizedOrder([]) == PanelKind.rightColumn)
    }

    // MARK: Weather items

    @Test func aBoardWithoutWeatherItemsShowsTheOriginalFive() {
        let config = BoardConfig()
        #expect(config.weatherItemsRaw.isEmpty)
        #expect(config.weatherItems == [.feelsLike, .humidity, .wind, .sunrise, .sunset])
        #expect(BoardSnapshot(config: config).weatherItems == nil)
    }

    @Test func weatherItemsKeepTheirOrderAndStopAtFive() {
        let config = BoardConfig()
        config.weatherItems = [.sunset, .uv, .sunset, .rainChance]
        #expect(config.weatherItems == [.sunset, .uv, .rainChance])
        #expect(BoardSnapshot(config: config).weatherItems == [.sunset, .uv, .rainChance])
        #expect(config.updatedAt > .distantPast)

        config.weatherItems = WeatherItem.allCases
        #expect(config.weatherItems == Array(WeatherItem.allCases.prefix(5)))
    }

    @Test func noWeatherItemsIsNotTheSameAsNeverChosen() {
        let config = BoardConfig()
        config.weatherItems = []
        #expect(config.weatherItemsRaw == SourceSelection.noneMarker)
        #expect(config.weatherItems.isEmpty)
        #expect(BoardSnapshot(config: config).weatherItems == [])

        // Back to the original five in their order is the same as untouched.
        config.weatherItems = WeatherItem.standard
        #expect(config.weatherItemsRaw.isEmpty)
    }

    @Test func weatherItemsThisVersionDoesNotKnowAreSkipped() {
        let config = BoardConfig()
        config.weatherItemsRaw = "moonPhase,uv"
        #expect(config.weatherItems == [.uv])
        config.weatherItemsRaw = "moonPhase"
        #expect(config.weatherItems == WeatherItem.standard)
    }

    /// The TV remembers its last board as JSON; one saved by an earlier
    /// version has no weather items and must still load.
    @Test func aSnapshotSavedBeforeWeatherItemsStillLoads() throws {
        let config = BoardConfig()
        config.selectedCameraIDs = ["Home|Porch"]
        config.weatherItems = [.uv]
        let encoded = try JSONEncoder().encode(BoardSnapshot(config: config))
        #expect(try JSONDecoder().decode(BoardSnapshot.self, from: encoded).weatherItems == [.uv])

        var saved = try #require(try JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        saved["weatherItems"] = nil
        let old = try JSONDecoder().decode(BoardSnapshot.self, from: JSONSerialization.data(withJSONObject: saved))
        #expect(old.weatherItems == nil)
        #expect(old.selectedCameraIDs == ["Home|Porch"])
    }

    // MARK: Snapshot

    @Test func theRememberedSnapshotLeavesThePhotoOut() throws {
        let config = BoardConfig()
        config.wallpaperUsesPhoto = true
        config.wallpaperImageData = Data(repeating: 7, count: 4_096)
        config.selectedCameraIDs = ["Home|Porch"]
        config.lastPublishedAt = Date(timeIntervalSince1970: 1_800_000_000)
        let snapshot = BoardSnapshot(config: config)
        #expect(snapshot.hasConfig)
        #expect(snapshot.wallpaperImageData?.count == 4_096)

        let encoded = try JSONEncoder().encode(snapshot)
        #expect(encoded.count < 2_048)
        let decoded = try JSONDecoder().decode(BoardSnapshot.self, from: encoded)
        #expect(decoded == snapshot.withoutPhoto)
        #expect(decoded.wallpaperImageData == nil)
        #expect(decoded.selectedCameraIDs == ["Home|Porch"])
    }

    @Test func aMissingConfigGivesTheDefaults() {
        let snapshot = BoardSnapshot(config: nil)
        #expect(!snapshot.hasConfig)
        #expect(snapshot.lastPublishedAt == nil)
        #expect(SourceSelection.isAll(snapshot.selectedCameraIDs))
        #expect(snapshot.freshness == .distantPast)
    }

    @Test func remindersShownAsListsLeaveTheRightColumn() {
        var snapshot = BoardSnapshot()
        #expect(snapshot.rightColumn == PanelKind.rightColumn)
        #expect(!snapshot.showsReminderStrip)
        snapshot.reminderSections = true
        #expect(snapshot.rightColumn == [.cameras, .home])
        #expect(snapshot.showsReminderStrip)
        snapshot.enabledPanels.remove(.reminders)
        #expect(!snapshot.showsReminderStrip)
    }
}
