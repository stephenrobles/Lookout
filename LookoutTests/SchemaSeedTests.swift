import Foundation
import SwiftData
import Testing
import UIKit
@testable import Lookout

/// The seed teaches CloudKit the schema. A field CloudKit never saw does not
/// exist in Production, and a record that uses it is rejected whole: that is
/// how every board with a photo wallpaper stopped uploading. These tests pin
/// the one property that mattered: the seed photo must be too big to travel
/// any way but as an asset.
@MainActor
struct SchemaSeedTests {
    private func makeContext() throws -> ModelContext {
        let configuration = ModelConfiguration(schema: LookoutStore.schema, isStoredInMemoryOnly: true,
                                               cloudKitDatabase: .none)
        return ModelContext(try ModelContainer(for: LookoutStore.schema, configurations: [configuration]))
    }

    @Test func theSeedPhotoIsTooBigToFitInARecord() {
        #expect(LookoutSchemaSeed.seedPhoto.count > LookoutSchemaSeed.recordSizeLimit)
        #expect(LookoutSchemaSeed.seedPixel.count < 1_024)
    }

    @Test func theSeedPhotoIsStillAValidImage() throws {
        let image = try #require(UIImage(data: LookoutSchemaSeed.seedPhoto))
        #expect(image.size == CGSize(width: 1, height: 1))
        #expect(LookoutSchemaSeed.seedPhoto.prefix(LookoutSchemaSeed.seedPixel.count) == LookoutSchemaSeed.seedPixel)
    }

    @Test func seedingGivesEveryFieldAValue() throws {
        let context = try makeContext()
        LookoutSchemaSeed.seed(into: context)

        let config = try #require(BoardConfig.fetchCurrent(in: context))
        #expect(config.wallpaperImageData == LookoutSchemaSeed.seedPhoto)
        #expect(!config.wallpaperUsesPhoto)
        #expect(config.lastPublishedAt != nil)
        #expect(!config.publishedFromDevice.isEmpty)
        for raw in [config.selectedCalendarIDsRaw, config.selectedReminderListIDsRaw,
                    config.selectedCameraIDsRaw, config.selectedAccessoryIDsRaw,
                    config.weatherItemsRaw] {
            #expect(!raw.isEmpty)
        }

        let event = try #require(try context.fetch(FetchDescriptor<AgendaEvent>()).first)
        #expect(!event.title.isEmpty && !event.location.isEmpty && !event.calendarTitle.isEmpty)
        let reminder = try #require(try context.fetch(FetchDescriptor<ReminderItem>()).first)
        #expect(reminder.dueDate != nil && reminder.hasTime && reminder.isFlagged && reminder.priority != 0)
    }

    @Test func seedingReplacesAPhotoTooSmallToBeAnAsset() throws {
        // Stores seeded before this fix hold the bare pixel.
        let context = try makeContext()
        let config = BoardConfig.fetchOrCreate(in: context)
        config.wallpaperImageData = LookoutSchemaSeed.seedPixel
        LookoutSchemaSeed.seed(into: context)
        #expect(config.wallpaperImageData == LookoutSchemaSeed.seedPhoto)
    }

    @Test func cleaningUpRemovesWhatTheSeedLeftBehind() throws {
        let context = try makeContext()
        LookoutSchemaSeed.seed(into: context)
        LookoutSchemaSeed.cleanSelections(in: context)

        let config = try #require(BoardConfig.fetchCurrent(in: context))
        #expect(config.wallpaperImageData == nil)
        #expect(config.publishedFromDevice.isEmpty)
        #expect(SourceSelection.isAll(config.selectedCalendarIDs))
        #expect(SourceSelection.isAll(config.selectedCameraIDs))
        #expect(SourceSelection.isAll(config.selectedAccessoryIDs))
        #expect(SourceSelection.isAll(config.selectedReminderListIDs))
        #expect(config.weatherItemsRaw.isEmpty)
    }

    @Test func cleaningUpLeavesARealBoardAlone() throws {
        let context = try makeContext()
        let config = BoardConfig.fetchOrCreate(in: context)
        let photo = Data(repeating: 9, count: 50_000)
        config.wallpaperImageData = photo
        config.wallpaperUsesPhoto = true
        config.selectedCameraIDs = ["Home|Porch"]
        config.publishedFromDevice = "iPhone 3F2A"

        LookoutSchemaSeed.cleanSelections(in: context)
        #expect(config.wallpaperImageData == photo)
        #expect(config.selectedCameraIDs == ["Home|Porch"])
        #expect(config.publishedFromDevice == "iPhone 3F2A")

        // A photo that was switched off but kept is the user's, not the seed's.
        config.wallpaperUsesPhoto = false
        LookoutSchemaSeed.cleanSelections(in: context)
        #expect(config.wallpaperImageData == photo)
    }
}
