import Foundation
import SwiftData

/// `-LookoutSchemaSeed` writes one record of every model with a value in every
/// field, so CloudKit's Development schema learns all record types and fields
/// (CloudKit only learns fields that carry values, including the asset form of
/// the wallpaper photo). Run a Debug build once with the argument on a device
/// signed in to iCloud, wait for the upload, then deploy the schema to
/// Production in CloudKit Console. The next normal publish removes the seed
/// event and reminder because their keys match nothing in the calendar.
nonisolated enum LookoutSchemaSeed {
    static var isRequested: Bool {
        CommandLine.arguments.contains("-LookoutSchemaSeed") && !LookoutStore.isDemo
    }

    /// A 1×1 JPEG, which is all an image decoder ever sees of the seed photo.
    static let seedPixel = Data(base64Encoded:
        "/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDAAgGBgcGBQgHBwcJCQgKDBQNDAsLDBkSEw8UHRofHh0aHBwgJC4nICIsIxwcKDcpLDAxNDQ0Hyc5PTgyPC4zNDL/2wBDAQkJCQwLDBgNDRgyIRwhMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjL/wAARCAABAAEDASIAAhEBAxEB/8QAFQABAQAAAAAAAAAAAAAAAAAAAAn/xAAUEAEAAAAAAAAAAAAAAAAAAAAA/8QAFAEBAAAAAAAAAAAAAAAAAAAAAP/EABQRAQAAAAAAAAAAAAAAAAAAAAD/2gAMAwEAAhEDEQA/AKpgA//Z")!

    /// CloudKit records hold at most 1 MB, so a photo above that can only
    /// be stored as an asset.
    static let recordSizeLimit = 1_024 * 1_024

    /// The photo the seed uploads. CloudKit learns a field from the form the
    /// value takes: Core Data sends small data inline as
    /// `CD_wallpaperImageData` and anything large as the separate field
    /// `CD_wallpaperImageData_ckAsset`. The seed used to send the bare pixel,
    /// so only the inline field was ever created, and in Production every
    /// real wallpaper photo, which is large, was rejected along with the
    /// whole board record. Padding the pixel past the record limit makes the
    /// seed take the same path a real photo does. Decoders stop at the
    /// JPEG's end marker and ignore the padding.
    static let seedPhoto = seedPixel + Data(count: 2 * recordSizeLimit)

    @MainActor
    static func seed(into context: ModelContext) {
        let config = BoardConfig.fetchOrCreate(in: context)
        // Every optional on the config gets a value once. The photo has to be
        // big enough to travel as an asset (see `seedPhoto`); it is never
        // shown because wallpaperUsesPhoto stays false.
        if (config.wallpaperImageData?.count ?? 0) < seedPhoto.count {
            config.wallpaperImageData = seedPhoto
        }
        if config.lastPublishedAt == nil { config.lastPublishedAt = .now }
        if config.publishedFromDevice.isEmpty { config.publishedFromDevice = "Schema seed" }
        if config.selectedCalendarIDsRaw.isEmpty { config.selectedCalendarIDsRaw = "seed" }
        if config.selectedReminderListIDsRaw.isEmpty { config.selectedReminderListIDsRaw = "seed" }
        if config.selectedCameraIDsRaw.isEmpty { config.selectedCameraIDsRaw = "seed" }
        if config.selectedAccessoryIDsRaw.isEmpty { config.selectedAccessoryIDsRaw = "seed" }
        if config.weatherItemsRaw.isEmpty { config.weatherItemsRaw = "seed" }
        config.touch()

        let event = AgendaEvent()
        event.occurrenceKey = "schema-seed"
        event.title = "Schema seed"
        event.startDate = .now
        event.endDate = .now.addingTimeInterval(3600)
        event.isAllDay = false
        event.location = "Schema seed"
        event.calendarTitle = "Schema seed"
        event.colorHex = "#0A84FF"
        event.updatedAt = .now
        context.insert(event)

        let reminder = ReminderItem()
        reminder.reminderIdentifier = "schema-seed"
        reminder.title = "Schema seed"
        reminder.dueDate = .now
        reminder.hasTime = true
        reminder.listTitle = "Schema seed"
        reminder.colorHex = "#FF9F0A"
        reminder.priority = 1
        reminder.isFlagged = true
        reminder.updatedAt = .now
        context.insert(reminder)

        try? context.save()
    }

    /// Clears the seed selections so the pickers go back to "All" after the
    /// schema has been learned.
    @MainActor
    static func cleanSelections(in context: ModelContext) {
        guard let config = BoardConfig.fetchCurrent(in: context) else { return }
        for keyPath in [\BoardConfig.selectedCalendarIDsRaw, \BoardConfig.selectedReminderListIDsRaw,
                        \BoardConfig.selectedCameraIDsRaw, \BoardConfig.selectedAccessoryIDsRaw,
                        \BoardConfig.weatherItemsRaw]
        where config[keyPath: keyPath] == "seed" {
            config[keyPath: keyPath] = ""
        }
        if config.publishedFromDevice == "Schema seed" { config.publishedFromDevice = "" }
        // The seed photo has done its job once the schema is learned; do not
        // leave two megabytes of padding syncing to every device.
        if !config.wallpaperUsesPhoto, let photo = config.wallpaperImageData,
           photo == seedPixel || (photo.count == seedPixel.count + 2 * recordSizeLimit && photo == seedPhoto) {
            config.wallpaperImageData = nil
        }
        try? context.save()
    }
}
