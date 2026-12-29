import SwiftData
import SwiftUI

/// Where the board on screen came from.
enum BoardSource: Equatable {
    /// The synced store, which is the normal case.
    case store
    /// Read straight from iCloud because the store is empty or behind.
    case direct
    /// Neither has answered yet; the layout is the last one this TV showed.
    case remembered
    case none
}

/// Everything one render of the board needs, from a single source.
private struct Board {
    var snapshot = BoardSnapshot()
    var events: [AgendaEvent] = []
    var reminders: [ReminderItem] = []
    var source = BoardSource.none
}

/// The last board this Apple TV showed, without the photo. Used while the
/// store is empty or downloading again, so the screen keeps the chosen
/// panels and cameras instead of falling back to every camera in the home.
private enum RememberedBoard {
    private static let key = "rememberedBoard"

    static func load() -> BoardSnapshot? {
        guard !LookoutStore.isDemo, let data = UserDefaults.standard.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(BoardSnapshot.self, from: data)
    }

    static func save(_ snapshot: BoardSnapshot) {
        guard !LookoutStore.isDemo, snapshot.hasConfig, let data = try? JSONEncoder().encode(snapshot) else { return }
        UserDefaults.standard.set(data, forKey: key)
    }
}

/// The whole board: wallpaper, three columns, and the corner button that
/// opens the TV's own settings.
struct BoardView: View {
    @Query private var configs: [BoardConfig]
    @Query(sort: \AgendaEvent.startDate) private var storedEvents: [AgendaEvent]
    @Query(sort: \ReminderItem.dueDate) private var storedReminders: [ReminderItem]
    @Environment(\.scenePhase) private var scenePhase

    @State private var settings = TVSettings.shared
    @State private var weather = WeatherModel()
    @State private var home = HomeMonitor()
    @State private var showSettings = false
    @State private var activity = RemoteActivity()
    @State private var liveCamera: CameraEntry?
    @State private var reader = CloudBoardReader.shared
    @State private var remembered = RememberedBoard.load()

    /// How much newer iCloud has to be before the board switches to the
    /// direct read. Both sources learn of a publish within seconds of each
    /// other; this keeps the board on the store through that race.
    private static let directLead: TimeInterval = 5
    /// How long the store may stay behind iCloud before it is thrown away
    /// at the next launch. Longer than one poll, so a slow import passes.
    private static let storeGrace: Duration = .seconds(360)

    /// Nothing covers the board and the app is in use. The controls only
    /// fade while this is true.
    private var isBoardOnTop: Bool {
        !showSettings && liveCamera == nil && scenePhase == .active
    }

    private var storeSnapshot: BoardSnapshot {
        BoardSnapshot(config: BoardConfig.ranked(configs).first)
    }

    private var board: Board {
        let store = storeSnapshot
        if var direct = reader.snapshot,
           !store.hasConfig || direct.freshness > store.freshness.addingTimeInterval(Self.directLead) {
            direct.wallpaperImageData = store.wallpaperImageData ?? reader.wallpaperData
            return Board(snapshot: direct, events: reader.events, reminders: reader.reminders, source: .direct)
        }
        if store.hasConfig {
            return Board(snapshot: store, events: storedEvents, reminders: storedReminders, source: .store)
        }
        // Once iCloud itself says there is no board, the remembered one is
        // history: show the setup hint instead.
        if var remembered, reader.state != .empty {
            remembered.wallpaperImageData = reader.wallpaperData
            return Board(snapshot: remembered, events: storedEvents, reminders: storedReminders, source: .remembered)
        }
        return Board(events: storedEvents, reminders: storedReminders)
    }

    var body: some View {
        let board = board
        let snapshot = board.snapshot
        let events = board.events
        let reminders = board.reminders
        ZStack {
            BoardWallpaper(snapshot: snapshot, override: settings.wallpaperOverride)

            HStack(alignment: .top, spacing: BoardTheme.gutter) {
                VStack(alignment: .leading, spacing: BoardTheme.gutter) {
                    ClockPanel(events: events,
                               alerts: snapshot.showHomeAlerts ? visibleStatuses(snapshot).filter(\.isAlert) : [],
                               showsHomeNames: showsHomeNames,
                               settings: settings)
                    if snapshot.isEnabled(.weather) {
                        WeatherPanel(weather: weather, settings: settings) { showSettings = true }
                            .frame(maxHeight: .infinity, alignment: .top)
                    } else {
                        Spacer(minLength: 0)
                    }
                }
                .frame(width: BoardTheme.leftWidth)
                .focusSection()

                VStack(spacing: BoardTheme.gutter) {
                    AgendaPanel(events: events, settings: settings, hasConfig: snapshot.hasConfig)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                    if snapshot.showsReminderStrip {
                        RemindersPanel(reminders: reminders, limit: snapshot.maxReminders,
                                       sections: true, settings: settings)
                            .frame(height: 340)
                    }
                }

                let right = snapshot.rightColumn
                if !right.isEmpty {
                    VStack(spacing: BoardTheme.gutter) {
                        ForEach(right) { kind in
                            rightPanel(kind, snapshot: snapshot, reminders: reminders)
                        }
                    }
                    .frame(width: BoardTheme.rightWidth)
                    // The remote moves focus in straight lines. The settings
                    // button sits above the column's right edge and camera
                    // tiles can sit at its left, so without a section the
                    // two could not reach each other.
                    .focusSection()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .overlay(alignment: .top) {
            // A strip across the whole top edge, so Up from anywhere on the
            // board finds the settings button in its corner.
            HStack {
                Spacer(minLength: 0)
                Button {
                    if !activity.pressOnlyWoke { showSettings = true }
                } label: {
                    Image(systemName: "gearshape.fill")
                }
                .buttonStyle(GlassIconButtonStyle())
                .accessibilityIdentifier("settings")
                .accessibilityLabel(Text("Settings"))
                .offset(x: 22, y: -22)
            }
            .frame(maxWidth: .infinity)
            .focusSection()
        }
        .environment(\.controlsHidden, activity.controlsHidden)
        .background(RemoteActivityObserver(activity: activity))
        .task(id: isBoardOnTop ? activity.lastUse : nil) {
            if isBoardOnTop { await activity.hideWhenIdle() }
        }
        .onChange(of: isBoardOnTop) { activity.reset() }
        .task(id: settings.locationKey) {
            await weather.run(latitude: settings.latitude, longitude: settings.longitude)
        }
        .onAppear {
            let args = CommandLine.arguments
            if LookoutStore.isDemo {
                if let i = args.firstIndex(of: "-LookoutWallpaper"), i + 1 < args.count {
                    settings.wallpaperChoice = args[i + 1]
                }
                if let i = args.firstIndex(of: "-LookoutScreen"), i + 1 < args.count, args[i + 1] == "settings" {
                    showSettings = true
                }
            }
        }
        .task {
            home.start()
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(120))
                home.refreshValues()
            }
        }
        .task { await reader.run() }
        .onChange(of: scenePhase) { _, phase in
            // Back from sleep or the screen saver: do not wait for the next poll.
            if phase == .active {
                Task { await reader.refresh() }
            }
        }
        .task(id: snapshot.withoutPhoto) {
            if board.source == .store || board.source == .direct {
                RememberedBoard.save(snapshot)
                remembered = snapshot.withoutPhoto
            }
        }
        .task(id: snapshot.wallpaperUsesPhoto && storeSnapshot.wallpaperImageData == nil) {
            let needed = snapshot.wallpaperUsesPhoto && storeSnapshot.wallpaperImageData == nil
            reader.wantsWallpaper = needed
            if needed { await reader.loadWallpaper() }
        }
        .task(id: board.source) {
            // iCloud holds a newer board than the store and the store is not
            // catching up: it missed its push or stopped importing. The board
            // is already showing the direct read; give the store a clean
            // start next time.
            guard board.source == .direct else { return }
            try? await Task.sleep(for: Self.storeGrace)
            guard !Task.isCancelled else { return }
            LookoutStore.requestResetOnNextLaunch()
        }
        .fullScreenCover(isPresented: $showSettings) {
            TVSettingsView(snapshot: snapshot, source: board.source, homes: home.homes)
        }
        .fullScreenCover(item: $liveCamera) { camera in
            LiveCameraView(camera: camera, showsHomeName: showsHomeNames)
        }
    }

    @ViewBuilder
    private func rightPanel(_ kind: PanelKind, snapshot: BoardSnapshot, reminders: [ReminderItem]) -> some View {
        switch kind {
        case .cameras:
            let cameras = visibleCameras(snapshot)
            CamerasPanel(cameras: cameras, isReady: home.isReady, isDenied: home.isDenied,
                         noneChosen: SourceSelection.isNone(snapshot.selectedCameraIDs),
                         chosenElsewhere: cameras.isEmpty && !camerasInScope.isEmpty ? activeHome?.name : nil,
                         showsHomeNames: showsHomeNames,
                         sharesColumn: snapshot.rightColumn.count > 2) { camera in
                if !activity.pressOnlyWoke { liveCamera = camera }
            }
            // Tiles keep their shape by shrinking, so next to panels that
            // take all the height they can get the card would be squeezed
            // down to thumbnails. It takes the height its tiles need.
            .fixedSize(horizontal: false, vertical: true)
        case .home:
            let statuses = visibleStatuses(snapshot)
            HomePanel(items: statuses, isReady: home.isReady, isDenied: home.isDenied,
                      noneChosen: SourceSelection.isNone(snapshot.selectedAccessoryIDs),
                      chosenElsewhere: statuses.isEmpty && !statusesInScope.isEmpty ? activeHome?.name : nil,
                      showsHomeNames: showsHomeNames, settings: settings)
                .frame(maxHeight: .infinity, alignment: .top)
        case .reminders:
            RemindersPanel(reminders: reminders, limit: snapshot.maxReminders, settings: settings)
                .frame(maxHeight: .infinity, alignment: .top)
        case .weather:
            EmptyView()
        }
    }

    // MARK: Home scope

    /// The one home this Apple TV is set to show, or nil for every home.
    private var activeHome: HomeRef? { settings.activeHome(among: home.homes) }

    private var showsHomeNames: Bool {
        HomeScope.showsHomeNames(active: activeHome, homes: home.homes)
    }

    private var camerasInScope: [CameraEntry] {
        HomeScope.items(home.cameras, in: activeHome) { $0.home }
    }

    private var statusesInScope: [HomeStatusItem] {
        HomeScope.items(home.statuses, in: activeHome) { $0.home }
    }

    /// The iPhone's choice applied to this TV's home. The home comes first,
    /// so the four camera tiles are four from this house.
    private func visibleCameras(_ snapshot: BoardSnapshot) -> [CameraEntry] {
        Array(SourceSelection.pick(snapshot.selectedCameraIDs, from: camerasInScope).prefix(4))
    }

    private func visibleStatuses(_ snapshot: BoardSnapshot) -> [HomeStatusItem] {
        SourceSelection.pick(snapshot.selectedAccessoryIDs, from: statusesInScope)
    }
}
