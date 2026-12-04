import XCTest
@testable import PetWalk

final class HolidayThemeTests: XCTestCase {
    func testHolidayAndNonHolidayMonths() {
        let holidayMonths = [2, 4, 5, 6, 9, 10, 12]
        for month in holidayMonths {
            let theme = HolidayTheme.theme(forMonth: month)
            XCTAssertNotNil(theme, "Expected non-nil HolidayTheme for month \(month)")
            XCTAssertEqual(theme?.month, month)
            XCTAssertFalse(theme?.id.isEmpty ?? true)
            XCTAssertFalse(theme?.displayName.isEmpty ?? true)
        }

        let nonHolidayAndInvalidMonths = [-1, 0, 1, 3, 7, 8, 11, 13]
        for month in nonHolidayAndInvalidMonths {
            XCTAssertNil(HolidayTheme.theme(forMonth: month), "Expected nil for month \(month)")
        }
    }

    func testDecemberChristmasParameters() throws {
        let theme = try XCTUnwrap(HolidayTheme.theme(forMonth: 12))
        XCTAssertEqual(theme.id, "christmas")
        XCTAssertEqual(theme.month, 12)
        XCTAssertEqual(theme.displayName, "聖誕節")

        XCTAssertNil(theme.particleTextureName)
        XCTAssertNil(theme.particleSettings)
        XCTAssertEqual(theme.propTextureNames, ["holiday_christmas_prop_1"])
    }

    func testYearAndDayIndependence() throws {
        var gregorian = Calendar(identifier: .gregorian)
        gregorian.timeZone = try XCTUnwrap(TimeZone(secondsFromGMT: 0))

        let dec1_2025 = try XCTUnwrap(gregorian.date(from: DateComponents(year: 2025, month: 12, day: 1, hour: 0)))
        let dec31_2030 = try XCTUnwrap(gregorian.date(from: DateComponents(year: 2030, month: 12, day: 31, hour: 23)))
        let feb10_2024 = try XCTUnwrap(gregorian.date(from: DateComponents(year: 2024, month: 2, day: 10)))
        let feb28_2029 = try XCTUnwrap(gregorian.date(from: DateComponents(year: 2029, month: 2, day: 28)))
        let mar15_2026 = try XCTUnwrap(gregorian.date(from: DateComponents(year: 2026, month: 3, day: 15)))

        XCTAssertEqual(
            HolidayTheme.theme(for: dec1_2025, calendar: gregorian),
            HolidayTheme.theme(for: dec31_2030, calendar: gregorian)
        )
        XCTAssertEqual(
            HolidayTheme.theme(for: dec1_2025, calendar: gregorian)?.id,
            "christmas"
        )
        XCTAssertEqual(
            HolidayTheme.theme(for: feb10_2024, calendar: gregorian),
            HolidayTheme.theme(for: feb28_2029, calendar: gregorian)
        )
        XCTAssertNil(HolidayTheme.theme(for: mar15_2026, calendar: gregorian))
    }

    func testNonGregorianCalendarIndependenceAndTimeZonePreservation() throws {
        let utc = try XCTUnwrap(TimeZone(secondsFromGMT: 0))
        let nyTimeZone = try XCTUnwrap(TimeZone(identifier: "America/New_York"))

        var gregorianUTC = Calendar(identifier: .gregorian)
        gregorianUTC.timeZone = utc

        let dec1_2025_utc = try XCTUnwrap(
            gregorianUTC.date(from: DateComponents(year: 2025, month: 12, day: 1, hour: 0))
        )
        let dec25_2025_utc = try XCTUnwrap(
            gregorianUTC.date(from: DateComponents(year: 2025, month: 12, day: 25, hour: 12))
        )
        let feb10_2024_utc = try XCTUnwrap(
            gregorianUTC.date(from: DateComponents(year: 2024, month: 2, day: 10, hour: 12))
        )

        for identifier in [Calendar.Identifier.chinese, .hebrew, .islamicCivil] {
            var nonGregorian = Calendar(identifier: identifier)
            nonGregorian.timeZone = utc

            XCTAssertEqual(
                HolidayTheme.theme(for: dec1_2025_utc, calendar: nonGregorian)?.id,
                "christmas",
                "Expected Dec 1 UTC to resolve to christmas under calendar \(identifier)"
            )
            XCTAssertEqual(
                HolidayTheme.theme(for: dec25_2025_utc, calendar: nonGregorian)?.id,
                "christmas",
                "Expected Dec 25 UTC to resolve to christmas under calendar \(identifier)"
            )
        }

        var chineseUTC = Calendar(identifier: .chinese)
        chineseUTC.timeZone = utc
        XCTAssertEqual(
            HolidayTheme.theme(for: feb10_2024_utc, calendar: chineseUTC)?.id,
            "lunar_new_year"
        )

        var gregorianNY = Calendar(identifier: .gregorian)
        gregorianNY.timeZone = nyTimeZone
        var chineseNY = Calendar(identifier: .chinese)
        chineseNY.timeZone = nyTimeZone

        // 2025-12-01T00:00:00Z is 2025-11-30 19:00 in America/New_York (Nov -> nil)
        XCTAssertNil(HolidayTheme.theme(for: dec1_2025_utc, calendar: gregorianNY))
        XCTAssertNil(HolidayTheme.theme(for: dec1_2025_utc, calendar: chineseNY))
    }
}
