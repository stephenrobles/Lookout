# Lookout

A status board for Apple TV, with an iPhone and iPad companion that feeds it.

| Target | Bundle ID | What it does |
| --- | --- | --- |
| `Lookout` (iOS 26+) | `fm.beard.Lookout` | Reads Calendar, Reminders and HomeKit on the phone; publishes a board description through CloudKit. |
| `LookoutTV` (tvOS 26+) | `fm.beard.Lookout` (same ID, one App Store record) | Shows the board. Reads WeatherKit and HomeKit directly on the Apple TV. |
| `Shared/` | | SwiftData models (`BoardConfig`, `AgendaEvent`, `ReminderItem`), the CloudKit-backed store, demo data. |

## How data flows

- The iPhone app is the only writer. It upserts one `BoardConfig` record plus one `AgendaEvent` per calendar occurrence in the published window and one `ReminderItem` per due reminder.
- Records sync through the CloudKit private database `iCloud.fm.beard.Lookout`. The TV registers for silent pushes so changes land while the board is on screen.
- The TV has two sources and shows the newer one. The SwiftData store mirrors CloudKit as usual; `CloudBoardReader` also reads the `CD_` records straight from the private database every five minutes, on each push and on return to the foreground, and keeps them in memory. The store lives in Caches and has sync state of its own, so it can be cleared, miss a push or stop importing; the direct read has no local state to lose. A store that stays behind is discarded at the next launch, one that fails to open is rebuilt on the spot, and the last layout shown is remembered in UserDefaults so the board never drops to defaults while it catches up.
- `BoardConfig.updatedAt` records edits only; publishing moves `lastPublishedAt`. When two config records exist (a reinstall or a second device before iCloud delivers the real one), both apps pick the one edited last (`BoardConfig.ranked`), and a new record starts unstamped so a blank default can never win. The iPhone waits for the first CloudKit import of a launch before creating a config or publishing automatically. `CloudSyncMonitor` surfaces the mirror's import and export results.
- Weather (WeatherKit) and HomeKit (cameras, lights, plugs, locks, doors, sensors) are read on the Apple TV itself. The phone only chooses which cameras and accessories to show.
- The four "which ones" lists (`selectedCalendarIDsRaw`, `selectedReminderListIDsRaw`, `selectedCameraIDsRaw`, `selectedAccessoryIDsRaw`) are comma-joined identifiers. Empty means all, the single marker `none` means nothing, and the helpers in `SourceSelection` keep the pickers, the publisher and the TV in agreement. HomeKit keys are `home|accessory name`, since UUIDs differ per device; EventKit identifiers are device-specific too, so a calendar selection that matches nothing on the publishing device falls back to all.
- "Show lists separately" is the marker `sections` inside `selectedReminderListIDsRaw` (again to avoid a schema change). In that mode the publisher also sends reminders without a due date, capped per list, and the TV shows up to three lists side by side under the agenda, ordered by list name.
- Strings live in `Shared/Localizable.xcstrings` (one catalog for both targets) and each target's `InfoPlist.xcstrings`. English is the source; German is in `Localization/de.json` for translators. After adding strings, build both targets and run `xcrun xcstringstool sync` with the `.stringsdata` files from derived data.
- With more than one iPhone or iPad on the account, the one that last changed a setting (or tapped Publish now) owns publishing; `publishedFromDevice` holds its name plus a short vendor-identifier tail. Automatic publishes on other devices are skipped until the owner has been silent for 36 hours.
- That tail changes when Lookout is deleted and installed again, and when its data moves to a new phone, so the record can name a publisher that no longer exists. A device takes over at once from a name it can show was its own (`PublisherSuccession`): one it remembers publishing under, either in its keychain (which outlives the app and never leaves the device: a reinstall) or in UserDefaults (which travels in a backup: a replaced phone). It must also be the same kind of device, the old name must not have published since the new one first ran, and each name is taken over from only once, so two devices that are both in use never trade the board back and forth. Nothing is inferred from the synced record alone: a second iPhone looks exactly like a reinstalled one there, and a new phone set up without a backup still waits or needs Publish now. `PublisherMemory` holds all of this on the device; no synced field is involved.
- A publish is only a local save; the Apple TV sees it once the CloudKit mirror has uploaded it. The background refresh task therefore stays open until an export that began after the save has ended (`CloudSyncMonitor.waitForExport`, driven by the mirror's events, 25 seconds for publish and upload together), and leaving the app while a publish or its upload is under way holds a background-time assertion for up to 20 seconds.
- The "Publish now" Shortcuts action (`PublishNowIntent`) lets an automation publish when Calendar is closed or at set times, in the background and while the phone is locked. It never claims publishing, and refresh, publish and upload share 25 seconds. It first asks EventKit to fetch from the calendar servers (`refreshSourcesIfNecessary`). That can post `EKEventStoreChanged`, which schedules a publish, so a publish started by that notification must never ask for a refresh itself: the two would loop.
- The Automations button opens `AutomationSetup.sharedShortcutLink`, an iCloud link to a ready-made shortcut with its triggers, on iOS 27 and later. The link has to be made from the released app. While it is empty, and on iOS 26, the button shows how to set the automations up by hand; the steps differ because iOS 27 keeps triggers inside the shortcut. The spoken phrase is translated in `Lookout/AppShortcuts.xcstrings`.
- The TV keeps its own small settings in `UserDefaults`: weather location, temperature units, 12/24-hour clock, and a wallpaper override, and which HomeKit home it shows. That last one (`HomeScope`) narrows the account-wide camera and accessory choices to one home, so a TV in a second house shows that house; it is offered only when the account has more than one home.

## Demo mode

Both apps accept the `-LookoutDemo` launch argument. It swaps in an in-memory store with sample events, reminders, weather, cameras and accessories, and never touches CloudKit. Useful for screenshots and for working on layout without a paired phone:

```bash
xcrun simctl launch booted fm.beard.Lookout -LookoutDemo
```

Add `-LookoutDemoTwoHomes` for a second sample home ("Lake Cabin"), `-LookoutScreen settings` to open the TV's settings, and `-homeChoiceID demo-cabin -homeChoiceName "Lake Cabin"` to start the TV on that home.

On the TV, `-LookoutDemoCameras 2` sets how many sample cameras there are (0 to 5), and `-LookoutDemoHomeDelay 4` makes the sample home answer that many seconds after the board appears. A real launch looks like the second: the board is up before HomeKit answers, so focus starts on the settings button and has to be able to get to the tiles from there.

## Tests

Two unit test bundles, written with Swift Testing and hosted by the apps, and one UI test bundle that drives the Apple TV app with the remote. The schemes launch the host with `-LookoutDemo`, so a test run uses the in-memory store and never touches iCloud.

- `LookoutTests` (scheme `Lookout`): which config record wins when there are duplicates and what a new one looks like, the all / none / some selection rules and HomeKit keys, which device publishes and when one takes over (`PublisherSuccession`), where the Automations button leads, and the schema seed.
- `LookoutTVTests` (scheme `LookoutTV`): `CloudBoardDecoder`, which turns the `CD_` records read straight from iCloud into the board, checked against records built by hand. `HomeScope`: which home a TV shows, what survives a rename, and that the home is applied before the iPhone's choices.
- `LookoutTVUITests` (scheme `LookoutTV`, XCTest): presses the remote on the board with 0 to 4 cameras, both there at launch and arriving late, and checks that the settings button and every camera tile can be reached from each other and that focus comes back after closing a camera or Settings. The board has so few focusable things that their positions decide whether the remote works at all; `focusSection()` on the two side columns and on the strip holding the settings button is what makes it independent of layout. These take about a minute and a half.

```bash
xcodebuild test -project Lookout.xcodeproj -scheme Lookout -destination 'platform=iOS Simulator,name=iPhone 18 Pro'
xcodebuild test -project Lookout.xcodeproj -scheme LookoutTV -destination 'platform=tvOS Simulator,name=Apple TV 4K (4th generation) (at 1080p)'
```

## Apple Developer setup (done 2026-10-21)

- App Store Connect record "Lookout: TV Dashboard" (originally "Lookout: Apple TV Dashboard"; App Review rejected that name under guideline 5.2.5), bundle ID `fm.beard.Lookout`, SKU `lookout`, platforms iOS and tvOS.
- App ID capabilities: Push Notifications, HomeKit, iCloud with container `iCloud.fm.beard.Lookout`, WeatherKit (Capabilities tab and App Services tab).
- **CloudKit schema** – CloudKit only learns record types and fields from records that actually sync, so a fresh container shows nothing to deploy. In Xcode, edit the Lookout scheme → Run → Arguments and add `-LookoutSchemaSeed`, run a Debug build on an iPhone signed in to iCloud, wait a minute, then in CloudKit Console (Development) confirm `CD_BoardConfig`, `CD_AgendaEvent` and `CD_ReminderItem` exist, including `CD_wallpaperImageData_ckAsset`, and click Deploy Schema Changes. The seed pads its photo past CloudKit's 1 MB record limit so it is uploaded as an asset; that field is the one real wallpaper photos use, and it was missing from Production until 2026-11-24 because the seed used to send a bare 1×1 pixel inline. Remove the argument and run again; the seed event and reminder disappear on the next publish. Repeat whenever a model gains a field. Debug builds use `Development`, Release builds use `Production` (`LOOKOUT_CLOUDKIT_ENVIRONMENT`).

## Uploading to TestFlight

`Tools/release.sh` archives both targets and uploads them. It is deliberately not the usual automatic-signing flow: on this Mac xcodebuild can neither use Xcode's account nor provision through the API key, so it archives unsigned, ad-hoc signs with Production entitlements, and exports with manual signing against the App Store profiles "Lookout App Store iOS" and "Lookout App Store tvOS" (created through the App Store Connect API, installed under `~/Library/Developer/Xcode/UserData/Provisioning Profiles`). The upload step authenticates with the shared API key in `~/.appstoreconnect/private_keys`.

Bump `CURRENT_PROJECT_VERSION` in the project before each upload. If the export fails with "No profiles ... are installed", run `node Tools/appstore.mjs profiles` to reinstall them from the portal; if it says the profile "doesn't include signing certificate", the distribution certificate in the keychain was replaced, and `node Tools/appstore.mjs profiles --recreate` rebuilds both profiles for the current certificates. When `xcode-select -p` points at the command line tools, export `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer` first. If App ID capabilities change, recreate the two profiles first (the profiles embed the capability list).

## Building for the simulator

```bash
xcodebuild -project Lookout.xcodeproj -scheme Lookout   -destination 'generic/platform=iOS Simulator'  build
xcodebuild -project Lookout.xcodeproj -scheme LookoutTV -destination 'generic/platform=tvOS Simulator' build
```

## License

MIT. See [LICENSE](LICENSE). Issues and pull requests are welcome at [github.com/stephenrobles/Lookout](https://github.com/stephenrobles/Lookout).
