import Foundation
import Testing
@testable import Lookout

/// Where the Automations button leads: the ready-made shortcut only when
/// there is a link and iOS can import its triggers, the manual steps otherwise.
struct AutomationSetupTests {
    private let link = "https://www.icloud.com/shortcuts/0123456789abcdef"

    @Test func anEmptyLinkShowsTheSteps() {
        #expect(AutomationSetup.sharedShortcut(link: "", importsTriggers: true) == nil)
    }

    @Test func anOlderSystemShowsTheSteps() {
        #expect(AutomationSetup.sharedShortcut(link: link, importsTriggers: false) == nil)
    }

    @Test func aLinkOpensTheShortcutWhereTriggersImport() {
        #expect(AutomationSetup.sharedShortcut(link: link, importsTriggers: true) == URL(string: link))
    }

    /// Whatever is pasted in before a release has to be a shortcut link.
    @Test func theLinkInTheAppIsEmptyOrAShortcut() {
        let link = AutomationSetup.sharedShortcutLink
        #expect(link.isEmpty || link.hasPrefix("https://www.icloud.com/shortcuts/"))
    }
}
