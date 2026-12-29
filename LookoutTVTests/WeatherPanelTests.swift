import Foundation
import SwiftUI
import Testing
import WeatherKit
@testable import LookoutTV

/// The weather panel is 540 points wide and its values are never cut off, so
/// each has to fit at its longest wherever it can be put. The text is in the
/// language of the test run; add `-testLanguage de` for German.
@MainActor
@Suite(.serialized)
struct WeatherPanelTests {
    private let width = BoardTheme.leftWidth - 2 * BoardTheme.cardPadding

    private func measure(_ view: some View) -> CGFloat {
        UIHostingController(rootView: view)
            .sizeThatFits(in: CGSize(width: 10_000, height: 10_000)).width
    }

    private var numberWidth: CGFloat {
        ["-40°", "104°"].map { measure(Text($0).font(BoardTheme.bigNumber).monospacedDigit()) }.max()!
    }

    private func longest() -> WeatherSnapshot {
        var snapshot = WeatherModel.demoSnapshot()
        let day = Calendar.current.startOfDay(for: .now)
        snapshot.feelsLikeCelsius = -40
        snapshot.humidity = 1
        snapshot.windDirection = "WNW"
        snapshot.windMetersPerSecond = 40
        snapshot.uvIndex = 12
        snapshot.sunrise = day.addingTimeInterval(10 * 3_600 + 48 * 60)
        snapshot.sunset = day.addingTimeInterval(22 * 3_600 + 48 * 60)
        snapshot.daily[0].precipitationChance = 1
        return snapshot
    }

    @Test(arguments: [TVSettings.ClockChoice.twelveHour, .twentyFourHour],
          [TVSettings.TemperatureChoice.celsius, .fahrenheit])
    func everyValueFitsAtItsLongest(clock: TVSettings.ClockChoice, temperature: TVSettings.TemperatureChoice) {
        let settings = TVSettings.shared
        let before = (settings.clock, settings.temperature)
        defer { (settings.clock, settings.temperature) = before }
        settings.clock = clock
        settings.temperature = temperature

        let snapshot = longest()
        func widths(isCompact: Bool, font: Font) -> [WeatherItem: CGFloat] {
            Dictionary(uniqueKeysWithValues: WeatherItem.allCases.map {
                ($0, measure(WeatherItemValue(item: $0, isCompact: isCompact, snapshot: snapshot, settings: settings)
                    .font(font)))
            })
        }

        let beside = width - numberWidth - 20
        for (item, value) in widths(isCompact: false, font: BoardTheme.rowSecondary) {
            #expect(value > 0 && value <= beside, "\(item) is \(value) wide, \(beside) is free")
        }
        let row = widths(isCompact: true, font: WeatherItemValue.smallFont)
        #expect(row.values.allSatisfy { $0 > 0 })
        let widest = row.values.sorted().suffix(3).reduce(0, +) + 2 * WeatherItemValue.rowSpacing
        #expect(widest <= width, "the three widest take \(widest) of \(width): \(row)")
    }

    /// The condition may shrink to half its size, but not further.
    @Test func everyConditionFitsBesideTheTemperature() {
        let free = width - numberWidth - 20 - 10 - 45 // the gap to the icon, and the widest icon
        for condition in WeatherCondition.allCases {
            let value = measure(Text(condition.description).font(BoardTheme.rowStrong)) / 2
            #expect(value <= free, "\(condition.description) needs \(value) of \(free)")
        }
    }

    @Test func aValueTheForecastDoesNotHaveIsLeftOut() {
        var snapshot = longest()
        snapshot.sunrise = nil
        snapshot.daily = []
        for item in [WeatherItem.sunrise, .rainChance] {
            #expect(measure(WeatherItemValue(item: item, isCompact: true, snapshot: snapshot, settings: .shared)) == 0)
        }
    }
}
