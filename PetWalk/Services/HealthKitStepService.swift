import Foundation
import HealthKit

protocol HealthKitStepProviding: Sendable {
    var isHealthDataAvailable: Bool { get }
    func requestAuthorization() async throws
    func authorizationRequestStatus() async throws -> HKAuthorizationRequestStatus
    func fetchSteps(for date: Date, calendar: Calendar) async throws -> Int
}

enum HealthKitStepServiceError: Error, LocalizedError, Sendable, Equatable {
    case healthDataUnavailable
    case stepCountTypeUnavailable
    case invalidDateRange

    var errorDescription: String? {
        switch self {
        case .healthDataUnavailable:
            return "此裝置目前無法使用 Apple 健康資料。"
        case .stepCountTypeUnavailable:
            return "無法取得健康步數資料類型。"
        case .invalidDateRange:
            return "無法計算有效的查詢日期區間。"
        }
    }
}

final class HealthKitStepService: HealthKitStepProviding, Sendable {
    private let healthStore: HKHealthStore

    init(healthStore: HKHealthStore = HKHealthStore()) {
        self.healthStore = healthStore
    }

    var isHealthDataAvailable: Bool {
        HKHealthStore.isHealthDataAvailable()
    }

    func requestAuthorization() async throws {
        guard isHealthDataAvailable else {
            throw HealthKitStepServiceError.healthDataUnavailable
        }
        let stepType = try Self.stepCountQuantityType()
        try await healthStore.requestAuthorization(toShare: [], read: [stepType])
    }

    func authorizationRequestStatus() async throws -> HKAuthorizationRequestStatus {
        guard isHealthDataAvailable else {
            throw HealthKitStepServiceError.healthDataUnavailable
        }
        let stepType = try Self.stepCountQuantityType()
        return try await healthStore.statusForAuthorizationRequest(toShare: [], read: [stepType])
    }

    func fetchSteps(for date: Date, calendar: Calendar) async throws -> Int {
        guard isHealthDataAvailable else {
            throw HealthKitStepServiceError.healthDataUnavailable
        }
        let stepType = try Self.stepCountQuantityType()

        let startOfDay = calendar.startOfDay(for: date)
        guard let endOfDay = calendar.date(byAdding: .day, value: 1, to: startOfDay),
              endOfDay > startOfDay else {
            throw HealthKitStepServiceError.invalidDateRange
        }

        let predicate = HKQuery.predicateForSamples(
            withStart: startOfDay,
            end: endOfDay,
            options: .strictStartDate
        )

        return try await withCheckedThrowingContinuation { continuation in
            let query = HKStatisticsQuery(
                quantityType: stepType,
                quantitySamplePredicate: predicate,
                options: .cumulativeSum
            ) { _, statistics, error in
                if let error {
                    if let hkError = error as? HKError, hkError.code == .errorNoData {
                        continuation.resume(returning: 0)
                    } else {
                        continuation.resume(throwing: error)
                    }
                    return
                }

                let rawSteps = statistics?.sumQuantity()?.doubleValue(for: .count()) ?? 0
                if !rawSteps.isFinite || rawSteps <= 0 {
                    continuation.resume(returning: 0)
                } else {
                    continuation.resume(returning: Int(rawSteps))
                }
            }
            healthStore.execute(query)
        }
    }

    private static func stepCountQuantityType() throws -> HKQuantityType {
        guard let stepType = HKObjectType.quantityType(forIdentifier: .stepCount) else {
            throw HealthKitStepServiceError.stepCountTypeUnavailable
        }
        return stepType
    }
}
