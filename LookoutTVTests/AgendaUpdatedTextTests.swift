import Foundation
import Testing
@testable import LookoutTV

/// The agenda's header says how old the calendar on screen is. It counts from
/// the iPhone's last publish, which is when it last read the calendars.
struct AgendaUpdatedTextTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private let english = Locale(identifier: "en_US")

    private func text(secondsAgo: TimeInterval) -> String? {
        AgendaPanel.updatedText(now.addingTimeInterval(-secondsAgo), now: now, locale: english)
    }

    @Test func nothingIsShownBeforeTheFirstPublish() {
        #expect(AgendaPanel.updatedText(nil, now: now) == nil)
    }

    @Test func theFirstMinuteIsJustNow() {
        let justNow = text(secondsAgo: 0)
        #expect(justNow != nil)
        #expect(text(secondsAgo: 59) == justNow)
        #expect(text(secondsAgo: 60) != justNow)
    }

    @Test func anIPhoneClockSlightlyAheadIsStillJustNow() {
        #expect(text(secondsAgo: -20) == text(secondsAgo: 0))
    }

    @Test func olderPublishesCountInMinutesThenHoursThenDays() throws {
        #expect(try #require(text(secondsAgo: 10 * 60)).contains("10 min"))
        #expect(try #require(text(secondsAgo: 3 * 3600)).contains("3 hr"))
        #expect(try #require(text(secondsAgo: 2 * 86_400)).contains("2 day"))
    }
}
