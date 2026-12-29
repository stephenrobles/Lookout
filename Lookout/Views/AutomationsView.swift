import AppIntents
import SwiftUI

/// Where the Automations button leads.
nonisolated enum AutomationSetup {
    // ┌─────────────────────────────────────────────────────────────────────┐
    // │ TO DO BEFORE RELEASE: paste the iCloud link of the ready-made       │
    // │ shortcut here. Make it with the released app: one "Publish now"     │
    // │ action, triggered when Calendar is closed and at a time of day      │
    // │ every 3 hours. Keep Confirm Before Run off on every trigger (it only│
    // │ shows while Notify is on) and Allow Running When Locked on (info,   │
    // │ Privacy). While this is empty, everyone gets the manual steps.      │
    // └─────────────────────────────────────────────────────────────────────┘
    static let sharedShortcutLink = ""

    /// The ready-made shortcut, or nil to show the steps. Only iOS 27 keeps
    /// triggers inside a shortcut, so only there can a link bring them along.
    static func sharedShortcut(link: String = sharedShortcutLink, importsTriggers: Bool = systemImportsTriggers) -> URL? {
        guard importsTriggers, !link.isEmpty else { return nil }
        return URL(string: link)
    }

    static var systemImportsTriggers: Bool {
        if #available(iOS 27, *) { true } else { false }
    }
}

/// How to set the automations up by hand in the Shortcuts app.
struct AutomationsView: View {
    var body: some View {
        List {
            Section {
                ShortcutsLink()
                    .frame(maxWidth: .infinity)
                    .listRowBackground(Color.clear)
            } footer: {
                Text("Automations in the Shortcuts app can publish your calendars and reminders without opening Lookout.")
            }
            if AutomationSetup.systemImportsTriggers {
                oneShortcutSteps
            } else {
                separateAutomationSteps
            }
        }
        .navigationTitle("Automations")
        .navigationBarTitleDisplayMode(.inline)
    }

    /// iOS 27 keeps every trigger inside the shortcut itself.
    private var oneShortcutSteps: some View {
        Section {
            step(1, "In Shortcuts, tap + to create a shortcut. If you are asked to describe it, tap Edit.")
            step(2, "Tap Automation, choose App and set it to run when Calendar is closed.")
            step(3, "Tap Search, then Automation, and choose Time of Day. Set a time and repeat for each one, three hours apart.")
            step(4, "Search for Publish now and add it.")
            step(5, "Tap the arrow on each automation. If Notify is on, make sure Confirm Before Run is off.")
            step(6, "Tap the info button, then Privacy, and make sure Allow Running When Locked is on.")
        } header: {
            Text("When you close Calendar and every 3 hours")
        } footer: {
            limits
        }
    }

    /// iOS 26 has an Automation tab, with one trigger per automation.
    @ViewBuilder
    private var separateAutomationSteps: some View {
        Section("When you close Calendar") {
            step(1, "In Shortcuts, open the Automation tab and add a new automation.")
            step(2, "Choose App, then select Calendar, Is Closed and Run Immediately.")
            step(3, "Tap Next, then choose Lookout and Publish now.")
        }
        Section {
            step(1, "Add another automation and choose Time of Day.")
            step(2, "Set a time, then select Daily and Run Immediately.")
            step(3, "Tap Next, then choose Lookout and Publish now.")
            step(4, "Repeat for each time, three hours apart.")
        } header: {
            Text("Every 3 hours")
        } footer: {
            limits
        }
    }

    private var limits: some View {
        Text("Each Time of Day automation runs once a day, so covering the whole day takes eight. After a restart, automations wait until this device has been unlocked once.")
    }

    private func step(_ number: Int, _ text: LocalizedStringKey) -> some View {
        Label {
            Text(text)
        } icon: {
            Image(systemName: "\(number).circle.fill")
        }
    }
}
