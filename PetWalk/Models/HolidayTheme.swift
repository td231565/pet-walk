import Foundation

struct HolidayTheme: Equatable, Sendable {
    let id: String
    let month: Int
    let displayName: String

    static let christmas = HolidayTheme(
        id: "christmas",
        month: 12,
        displayName: "聖誕節"
    )

    private static let themesByMonth: [Int: HolidayTheme] = [
        2: HolidayTheme(
            id: "lunar_new_year",
            month: 2,
            displayName: "農曆春節"
        ),
        4: HolidayTheme(
            id: "cherry_blossom",
            month: 4,
            displayName: "春季櫻花"
        ),
        5: HolidayTheme(
            id: "mothers_day",
            month: 5,
            displayName: "母親節"
        ),
        6: HolidayTheme(
            id: "dragon_boat",
            month: 6,
            displayName: "端午節"
        ),
        9: HolidayTheme(
            id: "mid_autumn",
            month: 9,
            displayName: "中秋節"
        ),
        10: HolidayTheme(
            id: "halloween",
            month: 10,
            displayName: "萬聖節"
        ),
        12: christmas
    ]

    static func theme(forMonth month: Int) -> HolidayTheme? {
        themesByMonth[month]
    }

    static func theme(
        for date: Date,
        calendar: Calendar = .current
    ) -> HolidayTheme? {
        var gregorian = calendar.identifier == .gregorian ? calendar : Calendar(identifier: .gregorian)
        gregorian.timeZone = calendar.timeZone
        let month = gregorian.component(.month, from: date)
        return theme(forMonth: month)
    }
}
