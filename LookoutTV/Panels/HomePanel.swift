import SwiftUI

/// Lights, plugs, locks, doors, garage, sensors and temperatures as a grid of chips.
struct HomePanel: View {
    let items: [HomeStatusItem]
    let isReady: Bool
    let isDenied: Bool
    /// The iPhone picker has every accessory switched off.
    var noneChosen = false
    /// The name of this Apple TV's home when it has accessories but none of
    /// the ones chosen on the iPhone.
    var chosenElsewhere: String? = nil
    /// Every home is on this board: group the chips under their home's name.
    var showsHomeNames = false
    let settings: TVSettings

    private let columns = [GridItem(.flexible(), spacing: 14), GridItem(.flexible(), spacing: 14)]

    var body: some View {
        BoardCard(title: String(localized: "Home"), symbolName: "house.fill") {
            if isDenied {
                message(String(localized: "HomeKit access is off for Lookout. Allow it in Settings › Apps › Lookout."))
            } else if !isReady {
                message(String(localized: "Connecting to your home…"))
            } else if items.isEmpty {
                if let chosenElsewhere, !noneChosen {
                    message(String(localized: "None of the accessories chosen on your iPhone are in \(chosenElsewhere). Pick some there, or show every home in Settings on this Apple TV."))
                } else {
                    message(noneChosen ? String(localized: "No accessories chosen. Pick some in the Lookout app on your iPhone.")
                                       : String(localized: "No lights, plugs, locks, doors or sensors in your home."))
                }
            } else {
                Color.clear.overlay(alignment: .topLeading) {
                    if showsHomeNames {
                        VStack(alignment: .leading, spacing: 14) {
                            ForEach(HomeScope.grouped(items) { $0.home }, id: \.home) { group in
                                VStack(alignment: .leading, spacing: 10) {
                                    Text(group.home)
                                        .font(BoardTheme.label)
                                        .textCase(.uppercase)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                    grid(group.items)
                                }
                            }
                        }
                    } else {
                        grid(items)
                    }
                }
                .clipped()
                .bottomFade()
            }
        }
    }

    private func grid(_ items: [HomeStatusItem]) -> some View {
        LazyVGrid(columns: columns, spacing: 14) {
            ForEach(items) { item in
                chip(item)
            }
        }
    }

    private func message(_ text: String) -> some View {
        Text(text)
            .font(BoardTheme.row)
            .foregroundStyle(.secondary)
    }

    private func chip(_ item: HomeStatusItem) -> some View {
        HStack(spacing: 12) {
            Image(systemName: item.symbolName)
                .font(.system(size: 26, weight: .semibold))
                .frame(width: 36)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.name)
                    .font(BoardTheme.chipTitle)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Text(stateText(item))
                    .font(BoardTheme.chipState)
                    .lineLimit(1)
                    .opacity(0.85)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .foregroundStyle(item.isAlert ? .black : (item.isReachable ? .primary : .secondary))
        .background(
            item.isAlert ? AnyShapeStyle(BoardTheme.alert) : AnyShapeStyle(.white.opacity(0.08)),
            in: RoundedRectangle(cornerRadius: 16, style: .continuous)
        )
    }

    private func stateText(_ item: HomeStatusItem) -> String {
        if let celsius = item.celsius, item.isReachable {
            return settings.temperatureText(celsius: celsius)
        }
        return item.stateText
    }
}
