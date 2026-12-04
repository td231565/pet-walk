import Foundation
import HealthKit
import Observation
import SwiftData

enum StepSyncCoordinatorError: Error, LocalizedError, Sendable, Equatable {
    case syncInProgress
    case petNotFound(UUID)

    var errorDescription: String? {
        switch self {
        case .syncInProgress:
            return "步數正在同步中，請稍候再試。"
        case .petNotFound:
            return "找不到指定的寵物資料。"
        }
    }
}

@MainActor
@Observable
final class StepSyncCoordinator {
    private(set) var todayDisplaySteps: Int = 0
    private(set) var lastSyncErrorMessage: String?
    private(set) var isSyncing: Bool = false

    private let modelContext: ModelContext
    private let stepService: any HealthKitStepProviding
    private let calendar: Calendar
    private let nowProvider: () -> Date
    private static let maxBackfillDays = 365

    init(
        modelContext: ModelContext,
        stepService: any HealthKitStepProviding,
        calendar: Calendar = .current,
        nowProvider: @escaping () -> Date = Date.init
    ) {
        var gregorian = calendar.identifier == .gregorian ? calendar : Calendar(identifier: .gregorian)
        gregorian.timeZone = calendar.timeZone
        gregorian.locale = Locale(identifier: "en_US_POSIX")
        self.modelContext = modelContext
        self.stepService = stepService
        self.calendar = gregorian
        self.nowProvider = nowProvider
    }

    @discardableResult
    func bootstrapIfNeeded() throws -> (appState: AppState, activePet: PetRecord) {
        let seeded = try PetWalkModelContainerFactory.seedInitialStateIfNeeded(in: modelContext)
        let todayKey = dateKey(for: nowProvider())
        if seeded.appState.hasEstablishedBaseline && seeded.appState.lastSyncedDateKey == todayKey {
            todayDisplaySteps = max(0, seeded.appState.lastSyncedDaySteps)
        } else {
            todayDisplaySteps = 0
        }
        return seeded
    }

    func syncNow() async throws {
        guard !isSyncing else { return }
        isSyncing = true
        defer { isSyncing = false }

        do {
            try await performSync()
        } catch {
            lastSyncErrorMessage = error.localizedDescription
            throw error
        }
    }

    func switchActivePet(to targetPetId: UUID) async throws {
        guard !isSyncing else {
            let err = StepSyncCoordinatorError.syncInProgress
            lastSyncErrorMessage = err.localizedDescription
            throw err
        }

        let targetDescriptor = FetchDescriptor<PetRecord>(
            predicate: #Predicate<PetRecord> { $0.id == targetPetId }
        )
        guard (try modelContext.fetch(targetDescriptor)).first != nil else {
            let err = StepSyncCoordinatorError.petNotFound(targetPetId)
            lastSyncErrorMessage = err.localizedDescription
            throw err
        }

        isSyncing = true
        defer { isSyncing = false }

        do {
            try await performSync()

            let refreshedTarget = try modelContext.fetch(targetDescriptor).first
            guard refreshedTarget != nil else {
                throw StepSyncCoordinatorError.petNotFound(targetPetId)
            }
            let (appState, _) = try bootstrapIfNeeded()
            appState.activePetId = targetPetId
            lastSyncErrorMessage = nil
            try modelContext.save()
        } catch {
            lastSyncErrorMessage = error.localizedDescription
            throw error
        }
    }

    private func performSync() async throws {
        guard stepService.isHealthDataAvailable else {
            throw HealthKitStepServiceError.healthDataUnavailable
        }

        let authStatus = try await stepService.authorizationRequestStatus()
        if authStatus == .shouldRequest {
            try await stepService.requestAuthorization()
        }

        let (appState, activePet) = try bootstrapIfNeeded()
        let now = nowProvider()
        let todayStart = calendar.startOfDay(for: now)
        let todayKey = dateKey(for: todayStart)

        // Branch A: First authorization baseline capture (no pre-auth credit)
        if !appState.hasEstablishedBaseline {
            let todaySteps = max(0, try await stepService.fetchSteps(for: todayStart, calendar: calendar))
            appState.hasEstablishedBaseline = true
            appState.lastSyncedDateKey = todayKey
            appState.lastSyncedDaySteps = todaySteps
            todayDisplaySteps = todaySteps
            lastSyncErrorMessage = nil
            try modelContext.save()
            return
        }

        // Branch B: Same-day incremental sync (anti-duplicate, anti-deduction, wearable backfill)
        if appState.lastSyncedDateKey == todayKey {
            let currentTodaySteps = max(0, try await stepService.fetchSteps(for: todayStart, calendar: calendar))
            let delta = max(0, currentTodaySteps - appState.lastSyncedDaySteps)
            let monotonicTodaySteps = max(appState.lastSyncedDaySteps, currentTodaySteps)

            appState.lastSyncedDaySteps = monotonicTodaySteps
            appState.totalLifetimeSteps += delta
            activePet.accumulatedSteps += delta
            todayDisplaySteps = monotonicTodaySteps
            lastSyncErrorMessage = nil
            try modelContext.save()
            return
        }

        // Branch C: Cross-day settlement
        guard let lastStart = startOfDay(fromDateKey: appState.lastSyncedDateKey) else {
            let todaySteps = max(0, try await stepService.fetchSteps(for: todayStart, calendar: calendar))
            appState.lastSyncedDateKey = todayKey
            appState.lastSyncedDaySteps = todaySteps
            todayDisplaySteps = todaySteps
            lastSyncErrorMessage = nil
            try modelContext.save()
            return
        }

        if lastStart > todayStart {
            // Device clock moved backwards or crossed international date line westward: do not deduct or regress date key.
            lastSyncErrorMessage = nil
            return
        }

        let lastDayFinalSteps = max(0, try await stepService.fetchSteps(for: lastStart, calendar: calendar))
        let lastDayRemainder = max(0, lastDayFinalSteps - appState.lastSyncedDaySteps)

        let rawDaySpan = calendar.dateComponents([.day], from: lastStart, to: todayStart).day ?? 1
        let daySpan = max(1, rawDaySpan)
        let firstIntermediateOffset = max(1, daySpan - Self.maxBackfillDays)

        var intermediateSteps = 0
        if firstIntermediateOffset < daySpan {
            for offset in firstIntermediateOffset..<daySpan {
                if let intermediateDay = calendar.date(byAdding: .day, value: offset, to: lastStart) {
                    let steps = max(0, try await stepService.fetchSteps(for: intermediateDay, calendar: calendar))
                    intermediateSteps += steps
                }
            }
        }

        let todaySteps = max(0, try await stepService.fetchSteps(for: todayStart, calendar: calendar))
        let totalDelta = lastDayRemainder + intermediateSteps + todaySteps

        appState.totalLifetimeSteps += totalDelta
        activePet.accumulatedSteps += totalDelta
        appState.lastSyncedDateKey = todayKey
        appState.lastSyncedDaySteps = todaySteps
        todayDisplaySteps = todaySteps
        lastSyncErrorMessage = nil
        try modelContext.save()
    }

    private func dateKey(for date: Date) -> String {
        let components = calendar.dateComponents([.year, .month, .day], from: date)
        return String(
            format: "%04d-%02d-%02d",
            components.year ?? 0,
            components.month ?? 0,
            components.day ?? 0
        )
    }

    private func startOfDay(fromDateKey key: String) -> Date? {
        let parts = key.split(separator: "-")
        guard parts.count == 3,
              let year = Int(parts[0]),
              let month = Int(parts[1]),
              let day = Int(parts[2]) else {
            return nil
        }

        var components = DateComponents()
        components.calendar = calendar
        components.timeZone = calendar.timeZone
        components.year = year
        components.month = month
        components.day = day
        components.hour = 0
        components.minute = 0
        components.second = 0

        guard let date = calendar.date(from: components) else {
            return nil
        }
        let roundTrip = dateKey(for: date)
        guard roundTrip == key else {
            return nil
        }
        return calendar.startOfDay(for: date)
    }
}
