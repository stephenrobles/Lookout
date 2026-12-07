import Foundation

/// A HomeKit home as this Apple TV knows it. The identifier is HomeKit's own,
/// which is stable on one device but differs from device to device, so it
/// never leaves the TV.
nonisolated struct HomeRef: Identifiable, Hashable, Sendable {
    let id: String
    let name: String
}

/// Which home this Apple TV shows. The iPhone chooses cameras and accessories
/// for the whole account; a TV in a second house narrows that to the house it
/// is in. The choice lives on the TV, so two TVs can show two homes.
nonisolated enum HomeScope {
    /// The stored value for "every home".
    static let allHomes = ""

    /// The home to show, or nil for every home.
    ///
    /// The identifier is tried first so the choice survives the home being
    /// renamed; the name is the fallback for a home that was removed and
    /// added again. A choice that matches nothing shows every home rather
    /// than an empty board, and so does an account with a single home.
    static func active(choiceID: String, choiceName: String, homes: [HomeRef]) -> HomeRef? {
        guard homes.count > 1, choiceID != allHomes || !choiceName.isEmpty else { return nil }
        if choiceID != allHomes, let match = homes.first(where: { $0.id == choiceID }) { return match }
        guard !choiceName.isEmpty else { return nil }
        return homes.first { $0.name == choiceName }
    }

    /// Items in the chosen home, in their original order; all of them when no home is chosen.
    static func items<Item>(_ items: [Item], in home: HomeRef?, homeName: (Item) -> String) -> [Item] {
        guard let home else { return items }
        return items.filter { homeName($0) == home.name }
    }

    /// With every home on one board, a name like "Front Door" needs its home beside it.
    static func showsHomeNames(active: HomeRef?, homes: [HomeRef]) -> Bool {
        active == nil && homes.count > 1
    }

    /// Items grouped by home for display, homes in order of first appearance
    /// and items in their original order within each.
    static func grouped<Item>(_ items: [Item], homeName: (Item) -> String) -> [(home: String, items: [Item])] {
        var order: [String] = []
        var groups: [String: [Item]] = [:]
        for item in items {
            let home = homeName(item)
            if groups[home] == nil { order.append(home) }
            groups[home, default: []].append(item)
        }
        return order.map { (home: $0, items: groups[$0] ?? []) }
    }
}
