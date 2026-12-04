import XCTest
import HealthKit
import SwiftData
@testable import PetWalk

private final class MockHealthKitStepService: HealthKitStepProviding, @unchecked Sendable {
    private let lock = NSLock()

    private var _isHealthDataAvailable: Bool = true
    private var _authorizationStatus: HKAuthorizationRequestStatus = .unnecessary
    private var _requestAuthorizationCallCount: Int = 0
    private var _requestAuthorizationError: Error?
    private var _stepsByDateKey: [String: Int] = [:]
    private var _errorsByDateKey: [String: Error] = [:]
    private var _defaultSteps: Int = 0
    private var _fetchCallCount: Int = 0
    private var _fetchedDateKeys: [String] = []
    private var _fetchedCalendars: [Calendar] = []
    private var _shouldSuspendNextFetch: Bool = false
    private var _pendingFetchContinuation: CheckedContinuation<Int, Error>?
    private var _fetchEnteredContinuation: CheckedContinuation<Void, Never>?

    var isHealthDataAvailable: Bool {
        get { lock.withLock { _isHealthDataAvailable } }
        set { lock.withLock { _isHealthDataAvailable = newValue } }
    }

    var authorizationStatus: HKAuthorizationRequestStatus {
        get { lock.withLock { _authorizationStatus } }
        set { lock.withLock { _authorizationStatus = newValue } }
    }

    var requestAuthorizationCallCount: Int {
        lock.withLock { _requestAuthorizationCallCount }
    }

    var requestAuthorizationError: Error? {
        get { lock.withLock { _requestAuthorizationError } }
        set { lock.withLock { _requestAuthorizationError = newValue } }
    }

    var defaultSteps: Int {
        get { lock.withLock { _defaultSteps } }
        set { lock.withLock { _defaultSteps = newValue } }
    }

    var fetchCallCount: Int {
        lock.withLock { _fetchCallCount }
    }

    var fetchedDateKeys: [String] {
        lock.withLock { _fetchedDateKeys }
    }

    var fetchedCalendars: [Calendar] {
        lock.withLock { _fetchedCalendars }
    }

    func setSteps(_ steps: Int, forDateKey key: String) {
        lock.withLock {
            _stepsByDateKey[key] = steps
            _errorsByDateKey.removeValue(forKey: key)
        }
    }

    func setError(_ error: Error, forDateKey key: String) {
        lock.withLock {
            _errorsByDateKey[key] = error
        }
    }

    func clearError(forDateKey key: String) {
        _ = lock.withLock {
            _errorsByDateKey.removeValue(forKey: key)
        }
    }

    func requestAuthorization() async throws {
        let errorToThrow: Error? = lock.withLock {
            _requestAuthorizationCallCount += 1
            return _requestAuthorizationError
        }
        if let errorToThrow {
            throw errorToThrow
        }
    }

    func authorizationRequestStatus() async throws -> HKAuthorizationRequestStatus {
        lock.withLock { _authorizationStatus }
    }

    func suspendNextFetch() {
        lock.withLock {
            _shouldSuspendNextFetch = true
        }
    }

    func waitUntilFetchEntered() async {
        await withCheckedContinuation { continuation in
            let alreadyPending: Bool = lock.withLock {
                if _pendingFetchContinuation != nil {
                    return true
                }
                _fetchEnteredContinuation = continuation
                return false
            }
            if alreadyPending {
                continuation.resume()
            }
        }
    }

    func resumeSuspendedFetch(returning steps: Int) {
        let continuation: CheckedContinuation<Int, Error>? = lock.withLock {
            let cont = _pendingFetchContinuation
            _pendingFetchContinuation = nil
            return cont
        }
        continuation?.resume(returning: steps)
    }

    func fetchSteps(for date: Date, calendar: Calendar) async throws -> Int {
        let key = Self.gregorianKey(for: date, timeZone: calendar.timeZone)

        enum FetchAction {
            case suspend
            case throwError(Error)
            case returnSteps(Int)
        }

        let action: FetchAction = lock.withLock {
            _fetchCallCount += 1
            _fetchedDateKeys.append(key)
            _fetchedCalendars.append(calendar)
            if _shouldSuspendNextFetch {
                _shouldSuspendNextFetch = false
                return .suspend
            }
            if let err = _errorsByDateKey[key] {
                return .throwError(err)
            }
            return .returnSteps(_stepsByDateKey[key] ?? _defaultSteps)
        }

        switch action {
        case .suspend:
            return try await withCheckedThrowingContinuation { continuation in
                let enteredCont: CheckedContinuation<Void, Never>? = lock.withLock {
                    _pendingFetchContinuation = continuation
                    let c = _fetchEnteredContinuation
                    _fetchEnteredContinuation = nil
                    return c
                }
                enteredCont?.resume()
            }
        case .throwError(let err):
            throw err
        case .returnSteps(let steps):
            return steps
        }
    }

    static func gregorianKey(for date: Date, timeZone: TimeZone) -> String {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = timeZone
        let comps = cal.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", comps.year ?? 0, comps.month ?? 0, comps.day ?? 0)
    }
}

@MainActor
final class StepSyncCoordinatorTests: XCTestCase {
    private var utcCalendar: Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0)!
        return cal
    }

    private func makeDate(year: Int, month: Int, day: Int, hour: Int = 12, minute: Int = 0, timeZone: TimeZone = TimeZone(secondsFromGMT: 0)!) throws -> Date {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = timeZone
        return try XCTUnwrap(cal.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute)))
    }

    private func makeFixture(
        initialNow: Date,
        calendar: Calendar? = nil
    ) throws -> (
        container: ModelContainer,
        context: ModelContext,
        mockService: MockHealthKitStepService,
        coordinator: StepSyncCoordinator,
        setNow: (Date) -> Void
    ) {
        let container = try PetWalkModelContainerFactory.makePetWalkContainer(inMemory: true)
        let context = ModelContext(container)
        let mock = MockHealthKitStepService()
        var currentNow = initialNow
        let coordinator = StepSyncCoordinator(
            modelContext: context,
            stepService: mock,
            calendar: calendar ?? utcCalendar,
            nowProvider: { currentNow }
        )
        return (container, context, mock, coordinator, { currentNow = $0 })
    }

    // 1. 初始狀態
    func testBootstrapInitialStateSeedsRabbitMixAndSingletonAppState() throws {
        let day1 = try makeDate(year: 2026, month: 5, day: 10)
        let fixture = try makeFixture(initialNow: day1)

        let seeded = try fixture.coordinator.bootstrapIfNeeded()

        XCTAssertEqual(seeded.activePet.breedId, "rabbit_mix")
        XCTAssertEqual(seeded.activePet.species, "rabbit")
        XCTAssertEqual(seeded.activePet.tierLevel, 0)
        XCTAssertEqual(seeded.activePet.slotType, "ground")
        XCTAssertEqual(seeded.activePet.accumulatedSteps, 0)
        XCTAssertEqual(seeded.appState.activePetId, seeded.activePet.id)
        XCTAssertEqual(seeded.appState.totalLifetimeSteps, 0)
        XCTAssertFalse(seeded.appState.hasEstablishedBaseline)
        XCTAssertEqual(seeded.appState.lastSyncedDateKey, "")
        XCTAssertEqual(seeded.appState.lastSyncedDaySteps, 0)
        XCTAssertEqual(fixture.coordinator.todayDisplaySteps, 0)
    }

    // 2. 首次授權基準點（已有 4,200 步）
    func testFirstAuthorizationBaselineWithExistingSteps() async throws {
        let day1 = try makeDate(year: 2026, month: 5, day: 10)
        let fixture = try makeFixture(initialNow: day1)
        fixture.mockService.setSteps(4200, forDateKey: "2026-05-10")

        let seeded = try fixture.coordinator.bootstrapIfNeeded()
        try await fixture.coordinator.syncNow()

        XCTAssertTrue(seeded.appState.hasEstablishedBaseline)
        XCTAssertEqual(seeded.appState.lastSyncedDateKey, "2026-05-10")
        XCTAssertEqual(seeded.appState.lastSyncedDaySteps, 4200)
        XCTAssertEqual(seeded.activePet.accumulatedSteps, 0)
        XCTAssertEqual(seeded.appState.totalLifetimeSteps, 0)
        XCTAssertEqual(fixture.coordinator.todayDisplaySteps, 4200)
        XCTAssertNil(fixture.coordinator.lastSyncErrorMessage)
    }

    // 3. 首次授權基準點為 0 步，之後升至 300 步
    func testFirstAuthorizationBaselineWhenHealthKitReturnsZero() async throws {
        let day1 = try makeDate(year: 2026, month: 5, day: 10)
        let fixture = try makeFixture(initialNow: day1)
        fixture.mockService.setSteps(0, forDateKey: "2026-05-10")

        let seeded = try fixture.coordinator.bootstrapIfNeeded()
        try await fixture.coordinator.syncNow()

        XCTAssertTrue(seeded.appState.hasEstablishedBaseline)
        XCTAssertEqual(seeded.appState.lastSyncedDaySteps, 0)
        XCTAssertEqual(seeded.activePet.accumulatedSteps, 0)
        XCTAssertEqual(seeded.appState.totalLifetimeSteps, 0)

        fixture.mockService.setSteps(300, forDateKey: "2026-05-10")
        try await fixture.coordinator.syncNow()

        XCTAssertEqual(seeded.appState.lastSyncedDaySteps, 300)
        XCTAssertEqual(seeded.activePet.accumulatedSteps, 300)
        XCTAssertEqual(seeded.appState.totalLifetimeSteps, 300)
        XCTAssertEqual(fixture.coordinator.todayDisplaySteps, 300)
    }

    // 4. 同日正常增量（4,200 -> 4,850）
    func testSameDayIncrementalSync() async throws {
        let day1 = try makeDate(year: 2026, month: 5, day: 10)
        let fixture = try makeFixture(initialNow: day1)
        fixture.mockService.setSteps(4200, forDateKey: "2026-05-10")
        let seeded = try fixture.coordinator.bootstrapIfNeeded()
        try await fixture.coordinator.syncNow()

        fixture.mockService.setSteps(4850, forDateKey: "2026-05-10")
        try await fixture.coordinator.syncNow()

        XCTAssertEqual(seeded.activePet.accumulatedSteps, 650)
        XCTAssertEqual(seeded.appState.totalLifetimeSteps, 650)
        XCTAssertEqual(seeded.appState.lastSyncedDaySteps, 4850)
        XCTAssertEqual(fixture.coordinator.todayDisplaySteps, 4850)
    }

    // 5. 防重算／防倒扣（4,850 -> 4,850 -> 4,800 -> 4,850）
    func testAntiDuplicateAndAntiDeduction() async throws {
        let day1 = try makeDate(year: 2026, month: 5, day: 10)
        let fixture = try makeFixture(initialNow: day1)
        fixture.mockService.setSteps(4200, forDateKey: "2026-05-10")
        let seeded = try fixture.coordinator.bootstrapIfNeeded()
        try await fixture.coordinator.syncNow()

        fixture.mockService.setSteps(4850, forDateKey: "2026-05-10")
        try await fixture.coordinator.syncNow()
        XCTAssertEqual(seeded.activePet.accumulatedSteps, 650)

        // 重複同步相同數值 4850
        try await fixture.coordinator.syncNow()
        XCTAssertEqual(seeded.activePet.accumulatedSteps, 650)
        XCTAssertEqual(seeded.appState.totalLifetimeSteps, 650)
        XCTAssertEqual(seeded.appState.lastSyncedDaySteps, 4850)

        // 模擬異常回退較小值 4800
        fixture.mockService.setSteps(4800, forDateKey: "2026-05-10")
        try await fixture.coordinator.syncNow()
        XCTAssertEqual(seeded.activePet.accumulatedSteps, 650)
        XCTAssertEqual(seeded.appState.totalLifetimeSteps, 650)
        XCTAssertEqual(seeded.appState.lastSyncedDaySteps, 4850)
        XCTAssertEqual(fixture.coordinator.todayDisplaySteps, 4850)

        // 再回復 4850 仍不重複計算
        fixture.mockService.setSteps(4850, forDateKey: "2026-05-10")
        try await fixture.coordinator.syncNow()
        XCTAssertEqual(seeded.activePet.accumulatedSteps, 650)
        XCTAssertEqual(seeded.appState.totalLifetimeSteps, 650)
    }

    // 6. 穿戴裝置延遲補傳（4,850 -> 5,150）
    func testWearableDelayedBackfill() async throws {
        let day1 = try makeDate(year: 2026, month: 5, day: 10)
        let fixture = try makeFixture(initialNow: day1)
        fixture.mockService.setSteps(4200, forDateKey: "2026-05-10")
        let seeded = try fixture.coordinator.bootstrapIfNeeded()
        try await fixture.coordinator.syncNow()

        fixture.mockService.setSteps(4850, forDateKey: "2026-05-10")
        try await fixture.coordinator.syncNow()
        XCTAssertEqual(seeded.activePet.accumulatedSteps, 650)

        fixture.mockService.setSteps(5150, forDateKey: "2026-05-10")
        try await fixture.coordinator.syncNow()
        XCTAssertEqual(seeded.activePet.accumulatedSteps, 950)
        XCTAssertEqual(seeded.appState.totalLifetimeSteps, 950)
        XCTAssertEqual(seeded.appState.lastSyncedDaySteps, 5150)
    }

    // 7. 跨日結算尾數（昨日 6,000 -> 6,400，今日 350 -> +750）
    func testCrossDayRemainderAndTodaySettlement() async throws {
        let day1 = try makeDate(year: 2026, month: 5, day: 10, hour: 21)
        let day2 = try makeDate(year: 2026, month: 5, day: 11, hour: 8)
        let fixture = try makeFixture(initialNow: day1)
        fixture.mockService.setSteps(6000, forDateKey: "2026-05-10")

        let seeded = try fixture.coordinator.bootstrapIfNeeded()
        try await fixture.coordinator.syncNow()
        XCTAssertEqual(seeded.appState.lastSyncedDateKey, "2026-05-10")
        XCTAssertEqual(seeded.appState.lastSyncedDaySteps, 6000)

        fixture.setNow(day2)
        fixture.mockService.setSteps(6400, forDateKey: "2026-05-10")
        fixture.mockService.setSteps(350, forDateKey: "2026-05-11")
        try await fixture.coordinator.syncNow()

        XCTAssertEqual(seeded.activePet.accumulatedSteps, 750)
        XCTAssertEqual(seeded.appState.totalLifetimeSteps, 750)
        XCTAssertEqual(seeded.appState.lastSyncedDateKey, "2026-05-11")
        XCTAssertEqual(seeded.appState.lastSyncedDaySteps, 350)
        XCTAssertEqual(fixture.coordinator.todayDisplaySteps, 350)
    }

    // 8. 多日未同步結算（Day1 6000->6400, Day2 2000, Day3 0, Day4 500 -> +2900）
    func testMultiDayGapSettlesRemainderIntermediateDaysAndToday() async throws {
        let day1 = try makeDate(year: 2026, month: 5, day: 10)
        let day4 = try makeDate(year: 2026, month: 5, day: 13)
        let fixture = try makeFixture(initialNow: day1)
        fixture.mockService.setSteps(6000, forDateKey: "2026-05-10")

        let seeded = try fixture.coordinator.bootstrapIfNeeded()
        try await fixture.coordinator.syncNow()

        fixture.setNow(day4)
        fixture.mockService.setSteps(6400, forDateKey: "2026-05-10")
        fixture.mockService.setSteps(2000, forDateKey: "2026-05-11")
        fixture.mockService.setSteps(0, forDateKey: "2026-05-12")
        fixture.mockService.setSteps(500, forDateKey: "2026-05-13")
        try await fixture.coordinator.syncNow()

        // 400 (Day1 remainder) + 2000 (Day2) + 0 (Day3) + 500 (Day4) = 2900
        XCTAssertEqual(seeded.activePet.accumulatedSteps, 2900)
        XCTAssertEqual(seeded.appState.totalLifetimeSteps, 2900)
        XCTAssertEqual(seeded.appState.lastSyncedDateKey, "2026-05-13")
        XCTAssertEqual(seeded.appState.lastSyncedDaySteps, 500)
        XCTAssertEqual(fixture.coordinator.todayDisplaySteps, 500)
    }

    // 9. 切換寵物原子結算（預留多寵物驗證）
    func testSwitchActivePetAtomicallySettlesOldPetBeforeSwitching() async throws {
        let day1 = try makeDate(year: 2026, month: 5, day: 10)
        let fixture = try makeFixture(initialNow: day1)
        fixture.mockService.setSteps(4200, forDateKey: "2026-05-10")
        let seeded = try fixture.coordinator.bootstrapIfNeeded()
        try await fixture.coordinator.syncNow()

        // 先同步至 5,150（rabbit 950 步）
        fixture.mockService.setSteps(5150, forDateKey: "2026-05-10")
        try await fixture.coordinator.syncNow()
        XCTAssertEqual(seeded.activePet.accumulatedSteps, 950)

        let catRecord = PetRecord(
            breedId: "cat_mix",
            species: "cat",
            tierLevel: 0,
            slotType: "ground",
            accumulatedSteps: 0
        )
        fixture.context.insert(catRecord)
        try fixture.context.save()

        // 切換至 catRecord 前今日步數升至 5,300
        fixture.mockService.setSteps(5300, forDateKey: "2026-05-10")
        try await fixture.coordinator.switchActivePet(to: catRecord.id)

        XCTAssertEqual(seeded.activePet.accumulatedSteps, 1100)
        XCTAssertEqual(seeded.appState.totalLifetimeSteps, 1100)
        XCTAssertEqual(seeded.appState.activePetId, catRecord.id)
        XCTAssertEqual(catRecord.accumulatedSteps, 0)

        // 切換後再走 200 步（今日 5,500）
        fixture.mockService.setSteps(5500, forDateKey: "2026-05-10")
        try await fixture.coordinator.syncNow()

        XCTAssertEqual(catRecord.accumulatedSteps, 200)
        XCTAssertEqual(seeded.appState.totalLifetimeSteps, 1300)
        XCTAssertEqual(seeded.activePet.accumulatedSteps, 1100)
    }

    // 10. 完全期後持續累計（不封頂）
    func testFinalStageAccumulatesWithoutCap() async throws {
        let day1 = try makeDate(year: 2026, month: 5, day: 10)
        let fixture = try makeFixture(initialNow: day1)
        fixture.mockService.setSteps(1000, forDateKey: "2026-05-10")
        let seeded = try fixture.coordinator.bootstrapIfNeeded()
        try await fixture.coordinator.syncNow()

        seeded.activePet.accumulatedSteps = 34001
        seeded.appState.totalLifetimeSteps = 34001
        try fixture.context.save()
        XCTAssertEqual(seeded.activePet.growthStage, .final)

        fixture.mockService.setSteps(1500, forDateKey: "2026-05-10")
        try await fixture.coordinator.syncNow()

        XCTAssertEqual(seeded.activePet.accumulatedSteps, 34501)
        XCTAssertEqual(seeded.appState.totalLifetimeSteps, 34501)
        XCTAssertEqual(seeded.activePet.growthStage, .final)
    }

    // 11. 切換不存在的寵物應拋出 petNotFound 並保留原 activePet
    func testSwitchActivePetMissingTargetThrowsAndPreservesActivePet() async throws {
        let day1 = try makeDate(year: 2026, month: 5, day: 10)
        let fixture = try makeFixture(initialNow: day1)
        let seeded = try fixture.coordinator.bootstrapIfNeeded()
        let missingId = UUID()

        do {
            try await fixture.coordinator.switchActivePet(to: missingId)
            XCTFail("Expected StepSyncCoordinatorError.petNotFound")
        } catch let error as StepSyncCoordinatorError {
            XCTAssertEqual(error, .petNotFound(missingId))
        }

        XCTAssertEqual(seeded.appState.activePetId, seeded.activePet.id)
        XCTAssertNotNil(fixture.coordinator.lastSyncErrorMessage)
        XCTAssertEqual(fixture.mockService.fetchCallCount, 0)
    }

    // 12. 並發 syncNow 重入防禦 & 同步中途拒絕 switchActivePet
    func testConcurrentSyncNowAndMidSyncSwitchGuards() async throws {
        let day1 = try makeDate(year: 2026, month: 5, day: 10)
        let fixture = try makeFixture(initialNow: day1)
        fixture.mockService.setSteps(4200, forDateKey: "2026-05-10")
        let seeded = try fixture.coordinator.bootstrapIfNeeded()
        try await fixture.coordinator.syncNow()
        let baselineFetchCount = fixture.mockService.fetchCallCount

        let catRecord = PetRecord(breedId: "cat_mix", species: "cat")
        fixture.context.insert(catRecord)
        try fixture.context.save()

        fixture.mockService.suspendNextFetch()
        let firstSyncTask = Task { @MainActor in
            try await fixture.coordinator.syncNow()
        }

        await fixture.mockService.waitUntilFetchEntered()
        XCTAssertTrue(fixture.coordinator.isSyncing)

        // 重入呼叫 syncNow 應直接略過
        try await fixture.coordinator.syncNow()
        XCTAssertEqual(fixture.mockService.fetchCallCount, baselineFetchCount + 1)

        // 同步中途呼叫 switchActivePet 應拋出 syncInProgress
        do {
            try await fixture.coordinator.switchActivePet(to: catRecord.id)
            XCTFail("Expected StepSyncCoordinatorError.syncInProgress")
        } catch let error as StepSyncCoordinatorError {
            XCTAssertEqual(error, .syncInProgress)
        }
        XCTAssertEqual(seeded.appState.activePetId, seeded.activePet.id)

        fixture.mockService.resumeSuspendedFetch(returning: 4850)
        try await firstSyncTask.value

        XCTAssertFalse(fixture.coordinator.isSyncing)
        XCTAssertEqual(fixture.mockService.fetchCallCount, baselineFetchCount + 1)
        XCTAssertEqual(seeded.activePet.accumulatedSteps, 650)
        XCTAssertEqual(seeded.appState.totalLifetimeSteps, 650)
        XCTAssertNil(fixture.coordinator.lastSyncErrorMessage)
    }

    // 13. 錯誤傳遞、先查後寫原子回滾保護與成功後清除錯誤訊息
    func testErrorPropagationRollbackSafetyAndErrorMessageClear() async throws {
        let day1 = try makeDate(year: 2026, month: 5, day: 10)
        let day2 = try makeDate(year: 2026, month: 5, day: 11)
        let fixture = try makeFixture(initialNow: day1)
        let seeded = try fixture.coordinator.bootstrapIfNeeded()

        // 情境 A：健康資料不可用
        fixture.mockService.isHealthDataAvailable = false
        do {
            try await fixture.coordinator.syncNow()
            XCTFail("Expected HealthKitStepServiceError.healthDataUnavailable")
        } catch let error as HealthKitStepServiceError {
            XCTAssertEqual(error, .healthDataUnavailable)
        }
        XCTAssertNotNil(fixture.coordinator.lastSyncErrorMessage)
        XCTAssertFalse(seeded.appState.hasEstablishedBaseline)

        // 恢復並建立基準
        fixture.mockService.isHealthDataAvailable = true
        fixture.mockService.setSteps(6000, forDateKey: "2026-05-10")
        try await fixture.coordinator.syncNow()
        XCTAssertNil(fixture.coordinator.lastSyncErrorMessage)

        // 情境 B：跨日查詢第二日失敗，不得寫入任何半套狀態
        fixture.setNow(day2)
        fixture.mockService.setSteps(6400, forDateKey: "2026-05-10")
        fixture.mockService.setError(HKError(.errorDatabaseInaccessible), forDateKey: "2026-05-11")

        do {
            try await fixture.coordinator.syncNow()
            XCTFail("Expected HKError.errorDatabaseInaccessible")
        } catch {
            // Expected
        }

        XCTAssertNotNil(fixture.coordinator.lastSyncErrorMessage)
        XCTAssertEqual(seeded.appState.lastSyncedDateKey, "2026-05-10")
        XCTAssertEqual(seeded.appState.lastSyncedDaySteps, 6000)
        XCTAssertEqual(seeded.activePet.accumulatedSteps, 0)
        XCTAssertEqual(seeded.appState.totalLifetimeSteps, 0)

        // 恢復後成功結算並清除錯誤訊息
        fixture.mockService.clearError(forDateKey: "2026-05-11")
        fixture.mockService.setSteps(350, forDateKey: "2026-05-11")
        try await fixture.coordinator.syncNow()

        XCTAssertNil(fixture.coordinator.lastSyncErrorMessage)
        XCTAssertEqual(seeded.appState.lastSyncedDateKey, "2026-05-11")
        XCTAssertEqual(seeded.appState.lastSyncedDaySteps, 350)
        XCTAssertEqual(seeded.activePet.accumulatedSteps, 750)
        XCTAssertEqual(seeded.appState.totalLifetimeSteps, 750)
    }

    // 14. 權限狀態為 .shouldRequest 時主動請求授權 + 非公曆曆法正規化為 Gregorian 並保留時區
    func testAuthorizationShouldRequestAndNonGregorianCalendarNormalization() async throws {
        let nyTimeZone = try XCTUnwrap(TimeZone(identifier: "America/New_York"))
        // 2026-05-15T02:30:00Z = 2026-05-14 22:30 in America/New_York
        let utcInstant = try makeDate(year: 2026, month: 5, day: 15, hour: 2, minute: 30)

        for identifier in [Calendar.Identifier.republicOfChina, .chinese] {
            var nonGregorian = Calendar(identifier: identifier)
            nonGregorian.timeZone = nyTimeZone

            let fixture = try makeFixture(initialNow: utcInstant, calendar: nonGregorian)
            fixture.mockService.authorizationStatus = .shouldRequest
            fixture.mockService.setSteps(1234, forDateKey: "2026-05-14")

            let seeded = try fixture.coordinator.bootstrapIfNeeded()
            try await fixture.coordinator.syncNow()

            XCTAssertEqual(fixture.mockService.requestAuthorizationCallCount, 1)
            XCTAssertEqual(seeded.appState.lastSyncedDateKey, "2026-05-14")
            XCTAssertEqual(seeded.appState.lastSyncedDaySteps, 1234)
            let fetchedCal = try XCTUnwrap(fixture.mockService.fetchedCalendars.first)
            XCTAssertEqual(fetchedCal.identifier, .gregorian)
            XCTAssertEqual(fetchedCal.timeZone, nyTimeZone)
        }
    }
}
