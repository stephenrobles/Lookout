import SwiftUI

/// Current conditions, the next six hours and the next five days.
struct WeatherPanel: View {
    let weather: WeatherModel
    let settings: TVSettings
    let items: [WeatherItem]
    let openSettings: () -> Void

    var body: some View {
        BoardCard(title: settings.hasLocation ? settings.locationName : String(localized: "Weather"), symbolName: "location.fill") {
            if !settings.hasLocation {
                VStack(alignment: .leading, spacing: 16) {
                    Text("Choose a location to show the weather here.")
                        .font(BoardTheme.row)
                        .foregroundStyle(.secondary)
                    Button("Set location", action: openSettings)
                }
            } else if let snapshot = weather.snapshot {
                current(snapshot)
                Divider().overlay(.white.opacity(0.12))
                hourly(snapshot)
                Divider().overlay(.white.opacity(0.12))
                daily(snapshot)
                attribution
            } else if let error = weather.errorText {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Weather unavailable")
                        .font(BoardTheme.row)
                    Text(error)
                        .font(BoardTheme.rowSecondary)
                        .foregroundStyle(.secondary)
                        .lineLimit(3)
                }
            } else {
                HStack(spacing: 14) {
                    ProgressView()
                    Text("Loading…")
                        .font(BoardTheme.row)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private func current(_ snapshot: WeatherSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .center, spacing: 20) {
                Text(settings.temperatureText(celsius: snapshot.celsius))
                    .font(BoardTheme.bigNumber)
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 10) {
                        Image(systemName: snapshot.symbolName)
                            .symbolRenderingMode(.multicolor)
                        Text(snapshot.conditionText)
                            .lineLimit(1)
                            .minimumScaleFactor(0.5)
                    }
                    .font(BoardTheme.rowStrong)
                    ForEach(items.prefix(2)) { item in
                        WeatherItemValue(item: item, isCompact: false, snapshot: snapshot, settings: settings)
                            .font(BoardTheme.rowSecondary)
                    }
                }
                Spacer(minLength: 0)
            }
            // One line, whatever is chosen: with the alert banner showing,
            // the column has no height to spare and would push the board up.
            if items.count > 2 {
                ViewThatFits(in: .horizontal) {
                    row(snapshot).font(BoardTheme.rowSecondary)
                    row(snapshot).font(WeatherItemValue.smallFont)
                }
            }
        }
    }

    private func row(_ snapshot: WeatherSnapshot) -> some View {
        HStack(spacing: WeatherItemValue.rowSpacing) {
            ForEach(items.dropFirst(2)) { item in
                WeatherItemValue(item: item, isCompact: true, snapshot: snapshot, settings: settings)
            }
        }
    }

    private func hourly(_ snapshot: WeatherSnapshot) -> some View {
        HStack(spacing: 0) {
            ForEach(Array(snapshot.hourly.enumerated()), id: \.element.id) { index, hour in
                VStack(spacing: 6) {
                    BoardLabel(text: index == 0 ? String(localized: "Now") : settings.hourText(hour.date))
                    Image(systemName: hour.symbolName)
                        .symbolRenderingMode(.multicolor)
                        .font(.system(size: 28))
                        .frame(height: 32)
                    Text(settings.temperatureText(celsius: hour.celsius))
                        .font(BoardTheme.rowStrong)
                        .monospacedDigit()
                    if snapshot.hourly.contains(where: { $0.precipitationChance >= 0.2 }) {
                        Text(hour.precipitationChance >= 0.2 ? "\(Int((hour.precipitationChance * 100).rounded()))%" : " ")
                            .font(BoardTheme.rowSecondary)
                            .foregroundStyle(.cyan)
                    }
                }
                .frame(maxWidth: .infinity)
            }
        }
    }

    private func daily(_ snapshot: WeatherSnapshot) -> some View {
        HStack(spacing: 0) {
            ForEach(Array(snapshot.daily.enumerated()), id: \.element.id) { index, day in
                VStack(spacing: 6) {
                    BoardLabel(text: index == 0 ? String(localized: "Today") : day.date.formatted(.dateTime.weekday(.abbreviated)))
                    Image(systemName: day.symbolName)
                        .symbolRenderingMode(.multicolor)
                        .font(.system(size: 28))
                        .frame(height: 32)
                    Text(settings.temperatureText(celsius: day.highCelsius))
                        .font(BoardTheme.rowStrong)
                        .monospacedDigit()
                    Text(settings.temperatureText(celsius: day.lowCelsius))
                        .font(BoardTheme.rowSecondary)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
                .frame(maxWidth: .infinity)
            }
        }
    }

    private var attribution: some View {
        HStack(spacing: 6) {
            Spacer()
            if let url = weather.attributionMarkURL {
                AsyncImage(url: url) { image in
                    image.resizable().scaledToFit()
                } placeholder: {
                    Text(verbatim: " Weather")
                }
                .frame(height: 18)
            } else {
                Text(verbatim: " Weather")
            }
        }
        .font(.system(size: 16, weight: .medium))
        .foregroundStyle(.secondary)
        .opacity(0.8)
    }
}

/// One chosen value: in words beside the temperature, with an icon in the
/// row below, where up to three share the width. Nothing is shown for one the
/// forecast does not have, such as the sunrise in a polar winter.
struct WeatherItemValue: View {
    static let rowSpacing: CGFloat = 16
    /// For a row too long at the usual size: a gale and two 12-hour times.
    static let smallFont = Font.system(size: 21, weight: .regular)

    let item: WeatherItem
    let isCompact: Bool
    let snapshot: WeatherSnapshot
    let settings: TVSettings

    var body: some View {
        content
            .foregroundStyle(.secondary)
            .symbolRenderingMode(.multicolor)
            .lineLimit(1)
            .fixedSize()
    }

    @ViewBuilder
    private var content: some View {
        switch item {
        case .uv:
            Text("UV \(snapshot.uvIndex)")
        case .feelsLike:
            let value = settings.temperatureText(celsius: snapshot.feelsLikeCelsius)
            if isCompact {
                icon("thermometer.medium", value)
            } else {
                Text("Feels \(value)")
            }
        case .humidity:
            if isCompact {
                icon("humidity.fill", snapshot.humidity.formatted(Self.percent))
            } else {
                Text("Humidity \(Int((snapshot.humidity * 100).rounded()))%")
            }
        case .wind:
            icon("wind", "\(snapshot.windDirection) \(settings.speedText(metersPerSecond: snapshot.windMetersPerSecond))")
        case .rainChance:
            if let chance = snapshot.daily.first?.precipitationChance {
                if isCompact {
                    icon("umbrella.fill", chance.formatted(Self.percent))
                } else {
                    Text("Rain \(Int((chance * 100).rounded()))%")
                }
            }
        case .sunrise:
            if let sunrise = snapshot.sunrise {
                icon("sunrise.fill", settings.timeText(sunrise))
            }
        case .sunset:
            if let sunset = snapshot.sunset {
                icon("sunset.fill", settings.timeText(sunset))
            }
        }
    }

    private static let percent = FloatingPointFormatStyle<Double>.Percent().precision(.fractionLength(0))

    /// Tighter than a `Label`, which keeps a wide column for its icon.
    private func icon(_ symbolName: String, _ text: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: symbolName)
            Text(text)
        }
    }
}
