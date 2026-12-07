import Foundation
import Testing
@testable import LookoutTV

/// One Apple TV can show one home. The iPhone's choices cover the whole
/// account, so the TV's home is applied first and the choices second.
struct HomeScopeTests {
    private struct Item: Identifiable, Equatable {
        let id: String
        let home: String
        init(_ home: String, _ name: String) {
            id = "\(home)|\(name)"
            self.home = home
        }
    }

    private let house = HomeRef(id: "A1", name: "Home")
    private let cabin = HomeRef(id: "B2", name: "Lake Cabin")
    private var homes: [HomeRef] { [house, cabin] }

    private let items = [Item("Home", "Porch"), Item("Lake Cabin", "Dock"), Item("Home", "Driveway"), Item("Lake Cabin", "Front Door")]

    // MARK: Which home

    @Test func noChoiceShowsEveryHome() {
        #expect(HomeScope.active(choiceID: HomeScope.allHomes, choiceName: "", homes: homes) == nil)
        #expect(HomeScope.items(items, in: nil) { $0.home } == items)
    }

    @Test func aChosenHomeIsFoundByItsIdentifier() {
        #expect(HomeScope.active(choiceID: "B2", choiceName: "Lake Cabin", homes: homes) == cabin)
    }

    @Test func aRenamedHomeKeepsTheChoiceAndFiltersByItsNewName() {
        let renamed = HomeRef(id: "B2", name: "Cabin")
        let active = HomeScope.active(choiceID: "B2", choiceName: "Lake Cabin", homes: [house, renamed])
        #expect(active == renamed)
        let now = [Item("Home", "Porch"), Item("Cabin", "Dock")]
        #expect(HomeScope.items(now, in: active) { $0.home } == [Item("Cabin", "Dock")])
    }

    @Test func aHomeAddedAgainIsFoundByItsName() {
        // Removed from the account and shared again: HomeKit gives it a new identifier.
        let again = HomeRef(id: "C3", name: "Lake Cabin")
        #expect(HomeScope.active(choiceID: "B2", choiceName: "Lake Cabin", homes: [house, again]) == again)
    }

    @Test func aChoiceThatMatchesNothingShowsEveryHome() {
        // An empty board would look broken; every home is the state before the choice.
        let other = HomeRef(id: "D4", name: "Office")
        #expect(HomeScope.active(choiceID: "B2", choiceName: "Lake Cabin", homes: [house, other]) == nil)
    }

    @Test func aSingleHomeIsNeverNarrowed() {
        #expect(HomeScope.active(choiceID: "A1", choiceName: "Home", homes: [house]) == nil)
        #expect(HomeScope.active(choiceID: "B2", choiceName: "Lake Cabin", homes: [house]) == nil)
        // HomeKit has not answered yet.
        #expect(HomeScope.active(choiceID: "B2", choiceName: "Lake Cabin", homes: []) == nil)
    }

    // MARK: What it shows

    @Test func aChosenHomeShowsOnlyItsItemsInTheirOrder() {
        #expect(HomeScope.items(items, in: cabin) { $0.home } == [Item("Lake Cabin", "Dock"), Item("Lake Cabin", "Front Door")])
        #expect(HomeScope.items(items, in: HomeRef(id: "D4", name: "Office")) { $0.home }.isEmpty)
    }

    @Test func theHomeIsAppliedBeforeTheIPhonesChoice() {
        // Six cameras chosen across two homes; the TV at the cabin shows the cabin's.
        let chosen = ["Home|Porch", "Lake Cabin|Front Door", "Home|Driveway"]
        let inCabin = HomeScope.items(items, in: cabin) { $0.home }
        #expect(SourceSelection.pick(chosen, from: inCabin) == [Item("Lake Cabin", "Front Door")])
        // "All" on the iPhone still means all of this home.
        #expect(SourceSelection.pick([], from: inCabin) == inCabin)
        // Nothing chosen on the iPhone is in this home: nothing, not everything.
        #expect(SourceSelection.pick(["Home|Porch"], from: inCabin).isEmpty)
    }

    // MARK: Names

    @Test func homeNamesShowOnlyWhenSeveralHomesShareTheBoard() {
        #expect(HomeScope.showsHomeNames(active: nil, homes: homes))
        #expect(!HomeScope.showsHomeNames(active: cabin, homes: homes))
        #expect(!HomeScope.showsHomeNames(active: nil, homes: [house]))
        #expect(!HomeScope.showsHomeNames(active: nil, homes: []))
    }

    @Test func groupingKeepsHomesTogetherInOrderOfFirstAppearance() {
        let groups = HomeScope.grouped(items) { $0.home }
        #expect(groups.map(\.home) == ["Home", "Lake Cabin"])
        #expect(groups[0].items == [Item("Home", "Porch"), Item("Home", "Driveway")])
        #expect(groups[1].items == [Item("Lake Cabin", "Dock"), Item("Lake Cabin", "Front Door")])
        #expect(HomeScope.grouped([Item]()) { $0.home }.isEmpty)
    }
}
