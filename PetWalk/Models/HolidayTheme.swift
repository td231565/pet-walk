import Foundation

struct HolidayTheme: Equatable, Sendable {
    /// Layer B: dual-layer particle emitter configuration (far slow drift, near faster; negative X = blowing left).
    struct ParticleSettings: Equatable, Sendable {
        let farBirthRate: Double
        let farFallSpeed: Double
        let farScale: Double
        let farAlpha: Double
        let nearBirthRate: Double
        let nearFallSpeed: Double
        let nearScale: Double
        let nearAlpha: Double
        let idleWindX: Double
        let walkWindX: Double
        let runWindX: Double
    }

    let id: String
    let month: Int
    let displayName: String
    let particleTextureName: String?
    let particleSettings: ParticleSettings?
    let propTextureNames: [String]

    static let christmas = HolidayTheme(
        id: "christmas",
        month: 12,
        displayName: "聖誕節",
        particleTextureName: nil,
        particleSettings: nil,
        propTextureNames: ["holiday_christmas_prop_1"]
    )

    private static let themesByMonth: [Int: HolidayTheme] = [
        2: HolidayTheme(
            id: "lunar_new_year",
            month: 2,
            displayName: "農曆春節",
            particleTextureName: nil,
            particleSettings: nil,
            propTextureNames: []
        ),
        4: HolidayTheme(
            id: "cherry_blossom",
            month: 4,
            displayName: "春季櫻花",
            particleTextureName: nil,
            particleSettings: nil,
            propTextureNames: []
        ),
        5: HolidayTheme(
            id: "mothers_day",
            month: 5,
            displayName: "母親節",
            particleTextureName: nil,
            particleSettings: nil,
            propTextureNames: []
        ),
        6: HolidayTheme(
            id: "dragon_boat",
            month: 6,
            displayName: "端午節",
            particleTextureName: nil,
            particleSettings: nil,
            propTextureNames: []
        ),
        9: HolidayTheme(
            id: "mid_autumn",
            month: 9,
            displayName: "中秋節",
            particleTextureName: nil,
            particleSettings: nil,
            propTextureNames: []
        ),
        10: HolidayTheme(
            id: "halloween",
            month: 10,
            displayName: "萬聖節",
            particleTextureName: nil,
            particleSettings: nil,
            propTextureNames: []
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
