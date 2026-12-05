import Foundation

enum GrowthStage: String, CaseIterable, Codable, Sendable {
    case egg
    case juvenile
    case adult

    var displayName: String {
        switch self {
        case .egg: return "蛋"
        case .juvenile: return "幼年"
        case .adult: return "成年"
        }
    }

    var assetStageKey: String { rawValue }

    var minimumSteps: Int {
        switch self {
        case .egg: return 0
        case .juvenile: return 1_501
        case .adult: return 10_000
        }
    }

    var upperBoundSteps: Int? {
        switch self {
        case .egg: return Self.juvenile.minimumSteps - 1
        case .juvenile: return Self.adult.minimumSteps - 1
        case .adult: return nil
        }
    }

    var progressTargetSteps: Int? {
        switch self {
        case .egg: return upperBoundSteps
        case .juvenile: return Self.adult.minimumSteps
        case .adult: return nil
        }
    }

    static func stage(for steps: Int) -> GrowthStage {
        switch steps {
        case ..<Self.juvenile.minimumSteps: return .egg
        case ..<Self.adult.minimumSteps: return .juvenile
        default: return .adult
        }
    }

    static func progress(for steps: Int) -> Double {
        let currentStage = stage(for: steps)
        guard let target = currentStage.progressTargetSteps else { return 1 }
        let baseline = max(0, currentStage.minimumSteps - 1)
        return Double(max(0, steps) - baseline) / Double(target - baseline)
    }
}
