import Foundation
import HomeKit
import Testing
@testable import Lookout

/// The "which ones" lists: all, none, or a few. The Apple TV applies the same
/// rules to cameras and accessories it finds in HomeKit.
struct SourceSelectionTests {
    private struct Item: Identifiable, Equatable {
        let id: String
    }

    private let all = ["Home|Porch", "Home|Driveway", "Home|Garden"].map(Item.init)
    private var allIDs: [String] { all.map(\.id) }

    @Test func anEmptyListMeansEverything() {
        #expect(SourceSelection.isAll([]))
        #expect(SourceSelection.chosenIDs([]) == nil)
        #expect(SourceSelection.contains([], "anything"))
        #expect(SourceSelection.pick([], from: all) == all)
    }

    @Test func theNoneMarkerMeansNothing() {
        let none = SourceSelection.selectingAll(false)
        #expect(SourceSelection.isNone(none))
        #expect(SourceSelection.chosenIDs(none) == [])
        #expect(!SourceSelection.contains(none, "Home|Porch"))
        #expect(SourceSelection.pick(none, from: all).isEmpty)
        #expect(SourceSelection.isAll(SourceSelection.selectingAll(true)))
    }

    @Test func uncheckingOneItemFromAllKeepsTheOthers() {
        let selection = SourceSelection.toggling("Home|Driveway", in: [], among: allIDs)
        #expect(selection == ["Home|Porch", "Home|Garden"])
    }

    @Test func checkingTheLastMissingItemCollapsesBackToAll() {
        let selection = SourceSelection.toggling("Home|Driveway", in: ["Home|Porch", "Home|Garden"], among: allIDs)
        #expect(SourceSelection.isAll(selection))
    }

    @Test func uncheckingTheLastItemLeavesNoneRatherThanAll() {
        let selection = SourceSelection.toggling("Home|Porch", in: ["Home|Porch"], among: allIDs)
        #expect(SourceSelection.isNone(selection))
    }

    @Test func checkingAnItemFromNoneSelectsJustThatOne() {
        let selection = SourceSelection.toggling("Home|Garden", in: [SourceSelection.noneMarker], among: allIDs)
        #expect(selection == ["Home|Garden"])
    }

    @Test func chosenItemsComeBackInTheSelectionsOrder() {
        let picked = SourceSelection.pick(["Home|Garden", "Home|Porch"], from: all)
        #expect(picked.map(\.id) == ["Home|Garden", "Home|Porch"])
    }

    @Test func aChosenItemThatIsMissingDoesNotBringBackTheOthers() {
        // The one chosen camera is offline or renamed: show nothing, not every camera.
        #expect(SourceSelection.pick(["Home|Side Gate"], from: all).isEmpty)
        // One of two is missing: show the one that is there.
        #expect(SourceSelection.pick(["Home|Side Gate", "Home|Porch"], from: all).map(\.id) == ["Home|Porch"])
        // HomeKit has not loaded anything yet.
        #expect(SourceSelection.pick(["Home|Porch"], from: [Item]()).isEmpty)
    }

    @Test func identifiersFromBeforeNameKeysStillFallBackToEverything() {
        // 1.0 stored HomeKit UUIDs, which differ per device and never match.
        let legacy = ["8A1C6C2E-0B1F-4F3A-9C55-2A3B4C5D6E7F"]
        #expect(SourceSelection.pick(legacy, from: all) == all)
    }

    // MARK: HomeKit keys

    @Test func aKeySurvivesBeingStoredInAConfig() {
        for (home, accessory) in [("Home", "Porch"), ("Beach, House", "Door, Back"), (" Home", "Porch "), ("Zuhause", "Küche")] {
            let key = HMAccessory.lookoutKey(home: home, accessory: accessory)
            #expect(!key.contains(","))
            #expect(BoardConfig.split(BoardConfig.join([key, "other|key"])) == [key, "other|key"])
        }
    }

    @Test func keysTellHomesApart() {
        #expect(HMAccessory.lookoutKey(home: "Home", accessory: "Porch")
                != HMAccessory.lookoutKey(home: "Cabin", accessory: "Porch"))
        #expect(HMAccessory.lookoutKey(home: "Home", accessory: "Porch") == "Home|Porch")
    }
}
