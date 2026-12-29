import SwiftUI

/// Which values the weather panel shows, and their order.
struct WeatherItemsView: View {
    @Bindable var config: BoardConfig
    @State private var publisher = BoardPublisher.shared

    private var available: [WeatherItem] {
        WeatherItem.allCases.filter { !config.weatherItems.contains($0) }
    }

    var body: some View {
        List {
            Section {
                ForEach(config.weatherItems) { item in
                    Label(item.title, systemImage: item.symbolName)
                }
                .onMove { source, destination in
                    var items = config.weatherItems
                    items.move(fromOffsets: source, toOffset: destination)
                    choose(items)
                }
                .onDelete { offsets in
                    var items = config.weatherItems
                    items.remove(atOffsets: offsets)
                    choose(items)
                }
                if config.weatherItems.isEmpty {
                    Text("None")
                        .foregroundStyle(.secondary)
                }
            } header: {
                Text("Show")
            } footer: {
                Text("Up to five. The first two sit beside the temperature, the others below it.")
            }
            Section("More") {
                // Its own kind of identity: with the same one in both sections,
                // an added row kept its old cell, without the edit controls.
                ForEach(available, id: \.self) { item in
                    Button {
                        choose(config.weatherItems + [item])
                    } label: {
                        HStack {
                            Label(item.title, systemImage: item.symbolName)
                            Spacer()
                            Image(systemName: "plus.circle.fill")
                        }
                    }
                    .disabled(config.weatherItems.count >= WeatherItem.limit)
                }
            }
        }
        .environment(\.editMode, .constant(.active))
        .navigationTitle("Weather")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func choose(_ items: [WeatherItem]) {
        withAnimation { config.weatherItems = items }
        publisher.schedulePublish(after: 1, claim: true)
    }
}
