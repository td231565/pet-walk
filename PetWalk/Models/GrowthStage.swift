import Foundation

enum GrowthStage: String, CaseIterable, Codable, Sendable {
    case egg
    case juvenile
    case youth
    case prime
    case final

    var displayName: String {
        switch self {
        case .egg: return "蛋"
        case .juvenile: return "幼年期"
        case .youth: return "青年期"
        case .prime: return "壯年期"
        case .final: return "完全期"
        }
    }

    var assetStageKey: String { rawValue }

    var minimumSteps: Int {
        switch self {
        case .egg: return 0
        case .juvenile: return 1501
        case .youth: return 8001
        case .prime: return 19001
        case .final: return 34001
        }
    }

    var upperBoundSteps: Int? {
        switch self {
        case .egg: return 1500
        case .juvenile: return 8000
        case .youth: return 19000
        case .prime: return 34000
        case .final: return nil
        }
    }

    private var baselineSteps: Int {
        switch self {
        case .egg: return 0
        case .juvenile: return 1500
        case .youth: return 8000
        case .prime: return 19000
        case .final: return 34000
        }
    }

    static func stage(for steps: Int) -> GrowthStage {
        switch steps {
        case ..<1501:
            return .egg
        case 1501...8000:
            return .juvenile
        case 8001...19000:
            return .youth
        case 19001...34000:
            return .prime
        default:
            return .final
        }
    }

    static func progress(for steps: Int) -> Double {
        let clampedSteps = max(0, steps)
        let currentStage = stage(for: clampedSteps)
        guard let upper = currentStage.upperBoundSteps else {
            return 1.0
        }
        let stageSpan = upper - currentStage.baselineSteps
        guard stageSpan > 0 else { return 1.0 }
        let currentInStage = clampedSteps - currentStage.baselineSteps
        return min(1.0, max(0.0, Double(currentInStage) / Double(stageSpan)))
    }
}
