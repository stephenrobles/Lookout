import Foundation
import Testing
@testable import Lookout

/// Which iPhone or iPad publishes. Two devices must never trade the board
/// back and forth, and a reinstalled app must not wait a day and a half for
/// its earlier self.
struct PublisherSuccessionTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private let me = "iPhone 3F2A"
    private let earlierMe = "iPhone 9C1D"
    private let other = "iPhone 77B0"

    private func facts(owner: String, lastPublished: TimeInterval? = -600, claim: Bool = false,
                       identitySince: TimeInterval = -300, deviceName: String = "iPhone",
                       publishedHere: Set<String> = [], publishedBefore: Set<String> = [],
                       tookOverFrom: Set<String> = []) -> PublisherSuccession.Facts {
        PublisherSuccession.Facts(
            owner: owner,
            ownerLastPublished: lastPublished.map { now.addingTimeInterval($0) },
            now: now,
            claim: claim,
            identity: me,
            deviceName: deviceName,
            identitySince: now.addingTimeInterval(identitySince),
            publishedHere: publishedHere,
            publishedBefore: publishedBefore,
            tookOverFrom: tookOverFrom)
    }

    // MARK: This device's turn

    @Test func aFreeBoardIsPublished() {
        #expect(PublisherSuccession.turn(facts(owner: "", lastPublished: nil)) == .publish)
    }

    @Test func thisDevicesOwnBoardIsPublished() {
        #expect(PublisherSuccession.turn(facts(owner: me)) == .publish)
    }

    @Test func aBareDeviceNameFromBeforeNamedPublishersCountsAsFree() {
        #expect(PublisherSuccession.turn(facts(owner: "iPhone")) == .publish)
    }

    @Test func aChangeMadeHereClaimsTheBoardFromAnotherDevice() {
        #expect(PublisherSuccession.turn(facts(owner: other, claim: true)) == .publish)
    }

    // MARK: Another device's turn

    @Test func anotherActiveDeviceIsLeftAlone() {
        #expect(PublisherSuccession.turn(facts(owner: other)) == .leave(to: other))
    }

    @Test func aDeviceSilentPastTheTimeoutIsReplaced() {
        let justInside = -(PublisherSuccession.ownerTimeout - 60)
        let justOutside = -(PublisherSuccession.ownerTimeout + 60)
        #expect(PublisherSuccession.turn(facts(owner: other, lastPublished: justInside)) == .leave(to: other))
        #expect(PublisherSuccession.turn(facts(owner: other, lastPublished: justOutside)) == .publish)
    }

    @Test func anOwnerThatNeverPublishedIsReplaced() {
        #expect(PublisherSuccession.turn(facts(owner: other, lastPublished: nil)) == .publish)
    }

    // MARK: Taking over from an earlier self

    @Test func aReinstalledAppTakesOverFromItsEarlierSelfAtOnce() {
        let turn = PublisherSuccession.turn(facts(owner: earlierMe, publishedHere: [earlierMe]))
        #expect(turn == .takeOver(from: earlierMe, .reinstalled))
    }

    @Test func aPhoneSetUpFromABackupTakesOverFromThePhoneItReplaced() {
        let turn = PublisherSuccession.turn(facts(owner: earlierMe, publishedBefore: [earlierMe]))
        #expect(turn == .takeOver(from: earlierMe, .replaced))
    }

    @Test func theKeychainOutranksTheBackupWhenBothRememberTheName() {
        let turn = PublisherSuccession.turn(facts(owner: earlierMe, publishedHere: [earlierMe],
                                                  publishedBefore: [earlierMe]))
        #expect(turn == .takeOver(from: earlierMe, .reinstalled))
    }

    @Test func aNameThisDeviceDoesNotRememberIsNeverTakenOver() {
        // A second iPhone on the account looks just like a reinstall in the synced record.
        #expect(PublisherSuccession.turn(facts(owner: other, publishedHere: [earlierMe])) == .leave(to: other))
    }

    @Test func anEarlierSelfThatIsStillPublishingKeepsTheBoard() {
        // It published after this install started, so it is running somewhere.
        let turn = PublisherSuccession.turn(facts(owner: earlierMe, lastPublished: -60, identitySince: -300,
                                                  publishedBefore: [earlierMe]))
        #expect(turn == .leave(to: earlierMe))
    }

    @Test func aNameIsTakenOverOnlyOnce() {
        let turn = PublisherSuccession.turn(facts(owner: earlierMe, publishedHere: [earlierMe],
                                                  tookOverFrom: [earlierMe]))
        #expect(turn == .leave(to: earlierMe))
    }

    @Test func anIPadRestoredFromAnIPhoneBackupDoesNotTakeTheIPhonesPlace() {
        let turn = PublisherSuccession.turn(facts(owner: earlierMe, deviceName: "iPad",
                                                  publishedBefore: [earlierMe]))
        #expect(turn == .leave(to: earlierMe))
    }

    @Test func anOwnerClockRunningAheadOnlyMakesTakeoverStricter() {
        // "Published" in this device's future: treated as still running.
        let turn = PublisherSuccession.turn(facts(owner: earlierMe, lastPublished: 120, publishedHere: [earlierMe]))
        #expect(turn == .leave(to: earlierMe))
    }
}
