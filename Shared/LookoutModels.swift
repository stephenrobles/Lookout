import Foundation
import SwiftData

// MARK: - Panels

/// The optional panels on the board. The clock and the agenda are always
/// present; these can be switched off from the iPhone app.
nonisolated enum PanelKind: String, CaseIterable, Codable, Identifiable, Sendable {
    case weather, cameras, home, reminders

    var id: String { rawValue }

    var title: String {
        switch self {
        case .weather: String(localized: "Weather")
        case .cameras: String(localized: "Cameras")
        case .home: String(localized: "Home")
        case .reminders: String(localized: "Reminders")
        }
    }

    var symbolName: String {
        switch self {
        case .weather: "cloud.sun"
        case .cameras: "video"
        case .home: "house"
        case .reminders: "checklist"
        }
    }

    var summary: String {
        switch self {
        case .weather: String(localized: "Current conditions, the next hours and the week ahead. Location is set on the Apple TV.")
        case .cameras: String(localized: "Snapshots from the HomeKit cameras you choose, with a live view on selection.")
        case .home: String(localized: "Lights, plugs, locks, doors, garage, sensors and temperatures from HomeKit.")
        case .reminders: String(localized: "Incomplete reminders from the lists you choose, together or one section per list.")
        }
    }

    /// Panels that stack in the board's right column, in a user-chosen order.
    /// Weather always sits under the clock.
    static let rightColumn: [PanelKind] = [.cameras, .home, .reminders]
}

// MARK: - Weather items

/// The values the weather panel can show next to the temperature, chosen and
/// ordered on the iPhone. The hourly and daily rows are always there.
nonisolated enum WeatherItem: String, CaseIterable, Codable, Identifiable, Sendable {
    case uv, feelsLike, humidity, wind, rainChance, sunrise, sunset

    var id: String { rawValue }

    var title: String {
        switch self {
        case .uv: String(localized: "UV index")
        case .feelsLike: String(localized: "Feels like")
        case .humidity: String(localized: "Humidity")
        case .wind: String(localized: "Wind")
        case .rainChance: String(localized: "Chance of rain")
        case .sunrise: String(localized: "Sunrise")
        case .sunset: String(localized: "Sunset")
        }
    }

    var symbolName: String {
        switch self {
        case .uv: "sun.max"
        case .feelsLike: "thermometer.medium"
        case .humidity: "humidity"
        case .wind: "wind"
        case .rainChance: "umbrella"
        case .sunrise: "sunrise"
        case .sunset: "sunset"
        }
    }

    /// What the panel showed before this could be chosen.
    static let standard: [WeatherItem] = [.feelsLike, .humidity, .wind, .sunrise, .sunset]
    /// As many as fit beside and below the temperature.
    static let limit = 5
}

// MARK: - Wallpaper presets

/// Built-in gradient wallpapers. Available on both devices; a photo picked on
/// the iPhone replaces them when `BoardConfig.wallpaperUsesPhoto` is on.
nonisolated enum WallpaperPreset: String, CaseIterable, Identifiable, Codable, Sendable {
    case midnight, forest, dusk, ocean, graphite, ember

    var id: String { rawValue }

    var title: String {
        switch self {
        case .midnight: String(localized: "Midnight")
        case .forest: String(localized: "Forest")
        case .dusk: String(localized: "Dusk")
        case .ocean: String(localized: "Ocean")
        case .graphite: String(localized: "Graphite")
        case .ember: String(localized: "Ember")
        }
    }

    /// Top-leading to bottom-trailing stops, as hex.
    var stops: [String] {
        switch self {
        case .midnight: ["#0B1026", "#1B2A4A", "#0E1A33"]
        case .forest: ["#0F2A1F", "#1F4D3A", "#0B1F17"]
        case .dusk: ["#2B1B3D", "#6B3A5B", "#1D1430"]
        case .ocean: ["#06283D", "#1363DF", "#0A3D62"]
        case .graphite: ["#1C1C1E", "#3A3A3C", "#161618"]
        case .ember: ["#2D1206", "#8A3B12", "#1E0C04"]
        }
    }

    static let `default`: WallpaperPreset = .midnight
}

// MARK: - BoardConfig

/// One record describing how the board looks and what it shows. Written by the
/// iPhone app, read by the Apple TV. Every property has a default and nothing
/// is unique, so the model can be mirrored through CloudKit.
@Model
final class BoardConfig {
    var id: UUID = UUID()
    /// How many days of calendar events to publish, counting today.
    var daysAhead: Int = 5
    var enabledPanelsRaw: String = "weather,cameras,home,reminders"
    var panelOrderRaw: String = "cameras,home,reminders"

    var wallpaperPresetRaw: String = WallpaperPreset.default.rawValue
    var wallpaperUsesPhoto: Bool = false
    @Attribute(.externalStorage) var wallpaperImageData: Data? = nil
    /// 0 = untouched photo, 1 = black.
    var wallpaperDim: Double = 0.35
    /// Blur radius in points, 0–40.
    var wallpaperBlur: Double = 0

    var selectedCalendarIDsRaw: String = ""
    var selectedReminderListIDsRaw: String = ""
    var selectedCameraIDsRaw: String = ""
    var selectedAccessoryIDsRaw: String = ""
    var maxReminders: Int = 6
    /// The orange banner under the clock for unlocked doors and open garages.
    /// Independent of the Home panel, so either can be shown without the other.
    var showHomeAlerts: Bool = true
    /// Ordered `WeatherItem`s. Empty means `WeatherItem.standard`, and
    /// `SourceSelection.noneMarker` means none.
    var weatherItemsRaw: String = ""

    var lastPublishedAt: Date? = nil
    var publishedFromDevice: String = ""
    /// When a person last changed a setting. Publishing does not move it, so
    /// a record nobody has edited (`distantPast`) can never outrank one that
    /// somebody set up.
    var updatedAt: Date = Date.distantPast

    init() {}
}

// MARK: - Source selections

/// How the four "which ones" lists are stored. An empty list means
/// everything; the single marker `none` means nothing; otherwise the list
/// holds the chosen identifiers. The marker exists because an empty list
/// already meant "all", so there was no way to say "nothing".
nonisolated enum SourceSelection {
    static let noneMarker = "none"
    /// Rides along in the reminder-list selection to say "show each list as
    /// its own section". Stored there so no new CloudKit field is needed;
    /// `BoardConfig.selectedReminderListIDs` hides it from everyone else.
    static let sectionsMarker = "sections"

    static func isAll(_ selection: [String]) -> Bool { selection.isEmpty }
    static func isNone(_ selection: [String]) -> Bool { selection == [noneMarker] }

    /// The identifiers to use, or nil for "all". Nothing chosen gives `[]`.
    static func chosenIDs(_ selection: [String]) -> [String]? {
        if isAll(selection) { return nil }
        return selection.filter { $0 != noneMarker }
    }

    static func contains(_ selection: [String], _ id: String) -> Bool {
        isAll(selection) || selection.contains(id)
    }

    static func selectingAll(_ all: Bool) -> [String] {
        all ? [] : [noneMarker]
    }

    /// Flips one entry. Leaving "all" keeps every other entry checked; the
    /// list collapses back to "all" once every entry is checked again and to
    /// "none" once the last one is unchecked.
    static func toggling(_ id: String, in selection: [String], among allIDs: [String]) -> [String] {
        var ids: [String]
        if isAll(selection) {
            ids = allIDs.filter { $0 != id }
        } else {
            ids = selection.filter { $0 != noneMarker }
            if let index = ids.firstIndex(of: id) {
                ids.remove(at: index)
            } else {
                ids.append(id)
            }
        }
        return normalized(ids, among: allIDs)
    }

    /// The chosen items out of `all`, in the selection's order. A chosen
    /// item that is not here right now (HomeKit still loading, a camera
    /// offline or renamed) is simply missing: it must not bring back the
    /// ones nobody chose. Only keys from before 1.1, which were per-device
    /// identifiers and can never match, still fall back to everything.
    static func pick<Item: Identifiable>(_ selection: [String], from all: [Item]) -> [Item] where Item.ID == String {
        guard let wanted = chosenIDs(selection) else { return all }
        guard !wanted.isEmpty else { return [] }
        let picked = wanted.compactMap { id in all.first { $0.id == id } }
        let legacy = wanted.allSatisfy { !$0.contains("|") }
        return picked.isEmpty && legacy ? all : picked
    }

    static func normalized(_ ids: [String], among allIDs: [String]) -> [String] {
        let ids = ids.filter { $0 != noneMarker }
        if ids.isEmpty { return [noneMarker] }
        if !allIDs.isEmpty, allIDs.allSatisfy(ids.contains) { return [] }
        return ids
    }
}

extension BoardConfig {
    nonisolated static func split(_ raw: String) -> [String] {
        raw.split(separator: ",").map { String($0).trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    nonisolated static func join(_ values: [String]) -> String {
        values.joined(separator: ",")
    }

    var enabledPanels: Set<PanelKind> {
        get { Set(Self.split(enabledPanelsRaw).compactMap(PanelKind.init(rawValue:))) }
        set { enabledPanelsRaw = Self.join(PanelKind.allCases.filter { newValue.contains($0) }.map(\.rawValue)); touch() }
    }

    /// Right-column order, always containing every right-column panel exactly once.
    var panelOrder: [PanelKind] {
        get { Self.normalizedOrder(Self.split(panelOrderRaw).compactMap(PanelKind.init(rawValue:))) }
        set { panelOrderRaw = Self.join(Self.normalizedOrder(newValue).map(\.rawValue)); touch() }
    }

    nonisolated static func normalizedOrder(_ order: [PanelKind]) -> [PanelKind] {
        var seen: [PanelKind] = []
        for kind in order where PanelKind.rightColumn.contains(kind) && !seen.contains(kind) {
            seen.append(kind)
        }
        for kind in PanelKind.rightColumn where !seen.contains(kind) {
            seen.append(kind)
        }
        return seen
    }

    var wallpaperPreset: WallpaperPreset {
        get { WallpaperPreset(rawValue: wallpaperPresetRaw) ?? .default }
        set { wallpaperPresetRaw = newValue.rawValue; touch() }
    }

    var selectedCalendarIDs: [String] {
        get { Self.split(selectedCalendarIDsRaw) }
        set { selectedCalendarIDsRaw = Self.join(newValue); touch() }
    }

    var selectedReminderListIDs: [String] {
        get { Self.split(selectedReminderListIDsRaw).filter { $0 != SourceSelection.sectionsMarker } }
        set {
            let flag = showsReminderSections ? [SourceSelection.sectionsMarker] : []
            selectedReminderListIDsRaw = Self.join(flag + newValue.filter { $0 != SourceSelection.sectionsMarker })
            touch()
        }
    }

    /// Show each reminder list as its own section on the board (up to
    /// three), including reminders without a due date.
    var showsReminderSections: Bool {
        get { Self.split(selectedReminderListIDsRaw).contains(SourceSelection.sectionsMarker) }
        set {
            let ids = selectedReminderListIDs
            selectedReminderListIDsRaw = Self.join((newValue ? [SourceSelection.sectionsMarker] : []) + ids)
            touch()
        }
    }

    var selectedCameraIDs: [String] {
        get { Self.split(selectedCameraIDsRaw) }
        set { selectedCameraIDsRaw = Self.join(newValue); touch() }
    }

    var selectedAccessoryIDs: [String] {
        get { Self.split(selectedAccessoryIDsRaw) }
        set { selectedAccessoryIDsRaw = Self.join(newValue); touch() }
    }

    /// Up to `WeatherItem.limit` items in display order.
    var weatherItems: [WeatherItem] {
        get {
            let raw = Self.split(weatherItemsRaw)
            if SourceSelection.isNone(raw) { return [] }
            let items = Self.normalizedItems(raw.compactMap(WeatherItem.init(rawValue:)))
            // Nothing readable: empty, or written by a version with other items.
            return items.isEmpty ? WeatherItem.standard : items
        }
        set {
            let items = Self.normalizedItems(newValue)
            if items.isEmpty {
                weatherItemsRaw = SourceSelection.noneMarker
            } else {
                weatherItemsRaw = items == WeatherItem.standard ? "" : Self.join(items.map(\.rawValue))
            }
            touch()
        }
    }

    nonisolated static func normalizedItems(_ items: [WeatherItem]) -> [WeatherItem] {
        var seen: [WeatherItem] = []
        for item in items where !seen.contains(item) { seen.append(item) }
        return Array(seen.prefix(WeatherItem.limit))
    }

    func touch() { updatedAt = .now }

    func isEnabled(_ kind: PanelKind) -> Bool { enabledPanels.contains(kind) }

    func setEnabled(_ kind: PanelKind, _ enabled: Bool) {
        var set = enabledPanels
        if enabled { set.insert(kind) } else { set.remove(kind) }
        enabledPanels = set
    }

    /// The newer of the last edit and the last publish: how recent this
    /// record's content is, whichever device wrote it.
    var freshness: Date { max(updatedAt, lastPublishedAt ?? .distantPast) }

    /// Duplicates can exist for a while (a reinstall or a second device
    /// creates its own record before iCloud delivers the real one). Best
    /// first: the one a person edited most recently, then the one published
    /// most recently. Both apps use this order, so they agree on which
    /// record is the board.
    static func ranked(_ configs: [BoardConfig]) -> [BoardConfig] {
        configs.sorted { a, b in
            if a.updatedAt != b.updatedAt { return a.updatedAt > b.updatedAt }
            return (a.lastPublishedAt ?? .distantPast) > (b.lastPublishedAt ?? .distantPast)
        }
    }

    static func fetchAllRanked(in context: ModelContext) -> [BoardConfig] {
        ranked((try? context.fetch(FetchDescriptor<BoardConfig>())) ?? [])
    }

    static func fetchCurrent(in context: ModelContext) -> BoardConfig? {
        fetchAllRanked(in: context).first
    }

    /// Fetches the config, creating one when the store has none. Only the
    /// iPhone app calls this; the TV never creates records. A new record is
    /// left unstamped: stamping it "now" made a blank default outrank, and
    /// then replace, the real configuration still on its way from iCloud.
    static func fetchOrCreate(in context: ModelContext) -> BoardConfig {
        if let existing = fetchCurrent(in: context) { return existing }
        let config = BoardConfig()
        context.insert(config)
        try? context.save()
        return config
    }
}

// MARK: - AgendaEvent

/// A flattened calendar occurrence published by the iPhone. Recurring events
/// become one record per occurrence inside the published window.
@Model
final class AgendaEvent {
    var id: UUID = UUID()
    /// `eventIdentifier` + start timestamp; stable across republishes so the
    /// TV only sees changes, not a full churn.
    var occurrenceKey: String = ""
    var title: String = ""
    var startDate: Date = Date.distantPast
    var endDate: Date = Date.distantPast
    var isAllDay: Bool = false
    var location: String = ""
    var calendarTitle: String = ""
    var colorHex: String = "#0A84FF"
    var updatedAt: Date = Date.distantPast

    init() {}
}

// MARK: - ReminderItem

/// An incomplete reminder with a due date, published by the iPhone.
@Model
final class ReminderItem {
    var id: UUID = UUID()
    var reminderIdentifier: String = ""
    var title: String = ""
    var dueDate: Date? = nil
    var hasTime: Bool = false
    var listTitle: String = ""
    var colorHex: String = "#FF9F0A"
    /// EventKit priority: 0 none, 1 high … 9 low.
    var priority: Int = 0
    var isFlagged: Bool = false
    var updatedAt: Date = Date.distantPast

    init() {}
}

// MARK: - Board snapshot

/// A value copy of what the TV needs from `BoardConfig`, with defaults when the
/// phone has not published yet. Keeps the board views free of optionals.
nonisolated struct BoardSnapshot: Sendable, Equatable, Codable {
    var enabledPanels: Set<PanelKind> = [.weather, .cameras, .home, .reminders]
    var panelOrder: [PanelKind] = PanelKind.rightColumn
    var wallpaperPreset: WallpaperPreset = .default
    var wallpaperUsesPhoto = false
    var wallpaperImageData: Data? = nil
    var wallpaperDim = 0.35
    var wallpaperBlur = 0.0
    var selectedCameraIDs: [String] = []
    var selectedAccessoryIDs: [String] = []
    var maxReminders = 6
    var reminderSections = false
    var showHomeAlerts = true
    /// Nil is `WeatherItem.standard`. Optional because the TV also reads
    /// boards it saved before this existed.
    var weatherItems: [WeatherItem]? = nil
    var lastPublishedAt: Date? = nil
    var publishedFromDevice = ""
    var updatedAt = Date.distantPast
    var hasConfig = false

    /// The photo is megabytes and lives with its source; the copy the TV
    /// keeps of the last board it showed leaves it out.
    private enum CodingKeys: String, CodingKey {
        case enabledPanels, panelOrder, wallpaperPreset, wallpaperUsesPhoto, wallpaperDim, wallpaperBlur
        case selectedCameraIDs, selectedAccessoryIDs, maxReminders, reminderSections, showHomeAlerts, weatherItems
        case lastPublishedAt, publishedFromDevice, updatedAt, hasConfig
    }

    /// See `BoardConfig.freshness`.
    var freshness: Date { max(updatedAt, lastPublishedAt ?? .distantPast) }

    /// Cheap to compare and small enough to store.
    var withoutPhoto: BoardSnapshot {
        var copy = self
        copy.wallpaperImageData = nil
        return copy
    }

    init() {}

    @MainActor
    init(config: BoardConfig?) {
        guard let config else { return }
        hasConfig = true
        enabledPanels = config.enabledPanels
        panelOrder = config.panelOrder
        wallpaperPreset = config.wallpaperPreset
        wallpaperUsesPhoto = config.wallpaperUsesPhoto
        wallpaperImageData = config.wallpaperImageData
        wallpaperDim = config.wallpaperDim
        wallpaperBlur = config.wallpaperBlur
        selectedCameraIDs = config.selectedCameraIDs
        selectedAccessoryIDs = config.selectedAccessoryIDs
        maxReminders = config.maxReminders
        reminderSections = config.showsReminderSections
        showHomeAlerts = config.showHomeAlerts
        weatherItems = config.weatherItemsRaw.isEmpty ? nil : config.weatherItems
        lastPublishedAt = config.lastPublishedAt
        publishedFromDevice = config.publishedFromDevice
        updatedAt = config.updatedAt
    }

    func isEnabled(_ kind: PanelKind) -> Bool { enabledPanels.contains(kind) }

    /// Enabled right-column panels in display order. Reminders shown as
    /// separate lists need the width of the middle column, so they leave it.
    var rightColumn: [PanelKind] {
        panelOrder.filter { enabledPanels.contains($0) && !($0 == .reminders && reminderSections) }
    }

    /// Reminder lists side by side under the agenda.
    var showsReminderStrip: Bool { reminderSections && enabledPanels.contains(.reminders) }
}
