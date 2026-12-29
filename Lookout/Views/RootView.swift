import CloudKit
import SwiftData
import SwiftUI

/// The companion app's single screen: what the board shows, and how.
struct RootView: View {
    @Environment(\.modelContext) private var context
    @Query private var configs: [BoardConfig]
    @State private var path = NavigationPath()

    var body: some View {
        NavigationStack(path: $path) {
            if let config = BoardConfig.ranked(configs).first {
                SettingsList(config: config)
                    .navigationDestination(for: StagedScreen.self) { screen in
                        switch screen {
                        case .panels: PanelsView(config: config)
                        case .wallpaper: WallpaperView(config: config)
                        case .home: HomePickerView(config: config)
                        case .calendars: CalendarPickerView(config: config)
                        }
                    }
                    .onAppear {
                        if let staged = StagedScreen.fromLaunchArguments, path.isEmpty {
                            path.append(staged)
                        }
                    }
            } else {
                // A new install starts with an empty store. The board set up
                // earlier, or on another device, is still on its way from
                // iCloud, so give it a moment before starting a blank one.
                ProgressView("Checking iCloud for your board…")
                    .task {
                        await CloudSyncMonitor.shared.waitForInitialImport(timeout: 20)
                        _ = BoardConfig.fetchOrCreate(in: context)
                    }
            }
        }
    }
}

/// `-LookoutScreen panels|wallpaper|home|calendars` opens a screen at launch.
/// Used to stage App Store screenshots headlessly in demo mode.
enum StagedScreen: String, Hashable {
    case panels, wallpaper, home, calendars

    static var fromLaunchArguments: StagedScreen? {
        let args = CommandLine.arguments
        guard let index = args.firstIndex(of: "-LookoutScreen"), index + 1 < args.count else { return nil }
        return StagedScreen(rawValue: args[index + 1])
    }
}

private struct SettingsList: View {
    @Bindable var config: BoardConfig
    @State private var publisher = BoardPublisher.shared
    @State private var sync = CloudSyncMonitor.shared
    @State private var accountStatus: CKAccountStatus?

    var body: some View {
        List {
            statusSection
            automationsSection
            calendarSection
            remindersSection
            panelsSection
            wallpaperSection
            homeSection
            aboutSection
        }
        .navigationTitle("Lookout")
        .task { await loadAccountStatus() }
        .onChange(of: config.daysAhead) { config.touch(); publisher.schedulePublish(after: 1, claim: true) }
    }

    // MARK: Status

    private var statusSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 12) {
                    Image(systemName: "appletv.fill")
                        .font(.title2)
                        .foregroundStyle(.tint)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Apple TV board")
                            .font(.headline)
                        Text(statusLine)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }
                if let error = publisher.lastError {
                    Label(error, systemImage: "exclamationmark.triangle")
                        .font(.footnote)
                        .foregroundStyle(.orange)
                }
                // Publishing saves on this device; the upload to iCloud is a
                // separate step that can fail on its own (full storage, no
                // account), and the Apple TV only ever sees what was uploaded.
                if accountStatus == .noAccount {
                    EmptyView()
                } else if let error = sync.exportError ?? sync.setupError {
                    Label("Upload problem: \(error)", systemImage: "exclamationmark.icloud")
                        .font(.footnote)
                        .foregroundStyle(.orange)
                } else if let uploaded = sync.lastExport {
                    Label("Uploaded to iCloud \(uploaded.formatted(.relative(presentation: .named)))",
                          systemImage: "checkmark.icloud")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                if let other = otherPublisher {
                    Label("\(other) publishes the calendars and reminders. Change something here or tap Publish now to publish from this \(UIDevice.current.model) instead.",
                          systemImage: "iphone.gen3.radiowaves.left.and.right")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                if let note = takeoverNote {
                    Label(note, systemImage: "arrow.left.arrow.right")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.vertical, 4)

            Button {
                Task { await publisher.publish(reason: "manual", claim: true) }
            } label: {
                HStack {
                    Label("Publish now", systemImage: "arrow.up.circle")
                    Spacer()
                    if publisher.isPublishing {
                        ProgressView()
                    }
                }
            }
            .disabled(publisher.isPublishing || LookoutStore.isDemo)
        } footer: {
            Text("Lookout publishes automatically when your calendars or reminders change, when you open the app, and periodically in the background. With more than one iPhone or iPad on the account, the one you last changed settings on does the publishing. Open Lookout on your Apple TV signed in to the same iCloud account.")
        }
    }

    /// The device that owns publishing, when it is another one.
    private var otherPublisher: String? {
        let owner = config.publishedFromDevice
        guard !LookoutStore.isDemo, !owner.isEmpty,
              owner != BoardPublisher.deviceName, owner != UIDevice.current.name else { return nil }
        return owner
    }

    /// Why the name on the Apple TV's "Published by" line changed: for a day
    /// after this device took over from its earlier self, while it still
    /// publishes.
    private var takeoverNote: String? {
        guard !LookoutStore.isDemo, let takeover = publisher.takeover,
              config.publishedFromDevice == BoardPublisher.deviceName,
              Date.now.timeIntervalSince(takeover.date) < 24 * 60 * 60 else { return nil }
        let model = UIDevice.current.model
        switch takeover.kind {
        case .reinstalled:
            return String(localized: "Lookout was reinstalled, so this \(model) took over publishing from its earlier name, \(takeover.from).")
        case .replaced:
            return String(localized: "This \(model) replaced \(takeover.from) and took over publishing from it.")
        }
    }

    private var statusLine: String {
        if LookoutStore.isDemo { return String(localized: "Demo data (not synced)") }
        switch accountStatus {
        case .available?:
            if let date = config.lastPublishedAt {
                let when = date.formatted(.relative(presentation: .named))
                if let other = otherPublisher { return String(localized: "Published \(when) by \(other)") }
                return String(localized: "Published \(when)")
            }
            return String(localized: "iCloud ready · not published yet")
        case .noAccount?: return String(localized: "Sign in to iCloud in Settings to sync")
        case .restricted?: return String(localized: "iCloud is restricted on this device")
        case .couldNotDetermine?, .temporarilyUnavailable?: return String(localized: "Checking iCloud…")
        case nil: return String(localized: "Checking iCloud…")
        @unknown default: return String(localized: "iCloud status unknown")
        }
    }

    private func loadAccountStatus() async {
        guard !LookoutStore.isDemo else { return }
        accountStatus = try? await CKContainer(identifier: LookoutStore.cloudContainerIdentifier).accountStatus()
    }

    // MARK: Automations

    private var automationsSection: some View {
        Section {
            if let shortcut = AutomationSetup.sharedShortcut() {
                Link(destination: shortcut) {
                    Label("Automations", systemImage: "clock.arrow.circlepath")
                }
            } else {
                NavigationLink {
                    AutomationsView()
                } label: {
                    Label("Automations", systemImage: "clock.arrow.circlepath")
                }
            }
        } footer: {
            if AutomationSetup.sharedShortcut() == nil {
                Text("Publish when you close the Calendar app and every 3 hours, without opening Lookout.")
            } else {
                Text("Publish when you close the Calendar app and every 3 hours, without opening Lookout. Add the shortcut, then turn on its automation in the Shortcuts app. If Notify is on for an automation, make sure Confirm Before Run is off. In the shortcut’s info, under Privacy, make sure Allow Running When Locked is on.")
            }
        }
    }

    // MARK: Calendar

    private var calendarSection: some View {
        Section("Calendar") {
            if publisher.hasCalendarAccess {
                NavigationLink {
                    CalendarPickerView(config: config)
                } label: {
                    LabeledContent("Calendars", value: calendarSummary)
                }
                Stepper(value: $config.daysAhead, in: 2...14) {
                    LabeledContent("Days shown", value: config.daysAhead.formatted())
                }
            } else {
                accessRow(title: "Allow calendar access",
                          detail: "Needed to show upcoming events on the board.",
                          status: publisher.calendarStatus) {
                    Task { await publisher.requestCalendarAccess() }
                }
            }
        }
    }

    private var calendarSummary: String {
        Self.summary(config.selectedCalendarIDs, of: publisher.calendars.count)
    }

    /// "All", "None" or "2 of 5".
    private static func summary(_ selection: [String], of total: Int) -> String {
        if SourceSelection.isAll(selection) { return String(localized: "All") }
        if SourceSelection.isNone(selection) { return String(localized: "None") }
        return String(localized: "\(selection.count) of \(total)")
    }

    // MARK: Reminders

    private var remindersSection: some View {
        Section {
            if publisher.hasRemindersAccess {
                NavigationLink {
                    ReminderListPickerView(config: config)
                } label: {
                    LabeledContent("Lists", value: reminderSummary)
                }
                Stepper(value: Binding(
                    get: { config.maxReminders },
                    set: { config.maxReminders = $0; config.touch(); publisher.schedulePublish(after: 1, claim: true) }
                ), in: 3...12) {
                    LabeledContent("Items on board", value: config.maxReminders.formatted())
                }
                Toggle("Show lists separately", isOn: Binding(
                    get: { config.showsReminderSections },
                    set: { config.showsReminderSections = $0; publisher.schedulePublish(after: 1, claim: true) }
                ))
            } else {
                accessRow(title: "Allow reminders access",
                          detail: "Needed to show due reminders on the board.",
                          status: publisher.remindersStatus) {
                    Task { await publisher.requestRemindersAccess() }
                }
            }
        } header: {
            Text("Reminders")
        } footer: {
            if publisher.hasRemindersAccess {
                Text("Show lists separately puts up to three lists side by side under the agenda and includes reminders without a due date. Handy for to-dos, a meal plan and groceries.")
            }
        }
    }

    private var reminderSummary: String {
        Self.summary(config.selectedReminderListIDs, of: publisher.reminderLists.count)
    }

    @ViewBuilder
    private func accessRow(title: LocalizedStringKey, detail: LocalizedStringKey, status: EKAuthorizationStatusProxy,
                           action: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if status.isDenied {
                Text("Access is off")
                    .font(.headline)
                Text("Turn it on in Settings › Privacy & Security to show this on the board.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                if let url = URL(string: UIApplication.openSettingsURLString) {
                    Link("Open Settings", destination: url)
                        .font(.subheadline)
                }
            } else {
                Button(title, action: action)
                Text(detail)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 2)
    }

    // MARK: Panels

    private var panelsSection: some View {
        Section {
            NavigationLink {
                PanelsView(config: config)
            } label: {
                LabeledContent("Panels", value: panelSummary)
            }
        } header: {
            Text("Layout")
        } footer: {
            Text("The clock and the agenda are always shown.")
        }
    }

    private var panelSummary: String {
        let on = PanelKind.allCases.filter { config.isEnabled($0) }
        if on.count == PanelKind.allCases.count { return String(localized: "All") }
        if on.isEmpty { return String(localized: "None") }
        return on.map(\.title).joined(separator: ", ")
    }

    // MARK: Wallpaper

    private var wallpaperSection: some View {
        Section("Wallpaper") {
            NavigationLink {
                WallpaperView(config: config)
            } label: {
                HStack(spacing: 12) {
                    WallpaperThumbnail(config: config)
                        .frame(width: 64, height: 36)
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                    Text(config.wallpaperUsesPhoto && config.wallpaperImageData != nil
                         ? String(localized: "Photo") : config.wallpaperPreset.title)
                }
            }
        }
    }

    // MARK: Home

    private var homeSection: some View {
        Section {
            NavigationLink {
                HomePickerView(config: config)
            } label: {
                LabeledContent("Cameras and accessories", value: homeSummary)
            }
        } header: {
            Text("Home")
        } footer: {
            Text("The Apple TV reads HomeKit directly. Choose here which cameras and accessories it shows.")
        }
    }

    private var homeSummary: String {
        let cameras = config.selectedCameraIDs
        let accessories = config.selectedAccessoryIDs
        if SourceSelection.isAll(cameras) && SourceSelection.isAll(accessories) { return String(localized: "All") }
        if SourceSelection.isNone(cameras) && SourceSelection.isNone(accessories) { return String(localized: "None") }
        return String(localized: "Cameras: \(Self.count(cameras)) · Accessories: \(Self.count(accessories))")
    }

    private static func count(_ selection: [String]) -> String {
        if SourceSelection.isAll(selection) { return String(localized: "All") }
        if SourceSelection.isNone(selection) { return String(localized: "None") }
        return "\(selection.count)"
    }

    // MARK: About

    private var aboutSection: some View {
        Section("About") {
            LabeledContent("Version", value: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")
        }
    }
}

/// Keeps EventKit's enum out of the view signature.
import EventKit
typealias EKAuthorizationStatusProxy = EKAuthorizationStatus

extension EKAuthorizationStatus {
    var isDenied: Bool {
        switch self {
        case .denied, .restricted: true
        default: false
        }
    }
}

/// A small preview of the current wallpaper, used in the settings list.
struct WallpaperThumbnail: View {
    let config: BoardConfig

    var body: some View {
        ZStack {
            if config.wallpaperUsesPhoto, let data = config.wallpaperImageData, let image = UIImage(data: data) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                LinearGradient(colors: config.wallpaperPreset.stops.map { Color(hex: $0) },
                               startPoint: .topLeading, endPoint: .bottomTrailing)
            }
            Color.black.opacity(config.wallpaperDim)
        }
    }
}

#Preview {
    RootView()
        .modelContainer(LookoutStore.container)
}
