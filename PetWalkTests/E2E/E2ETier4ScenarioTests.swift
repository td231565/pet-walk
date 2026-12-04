import XCTest
import SwiftUI
import SwiftData
import SpriteKit
import HealthKit
import CoreMotion
import UIKit
import ImageIO
@testable import PetWalk

final class E2ETier4ScenarioTests: XCTestCase {

    // MARK: - Private Helpers

    @MainActor
    private func activateElement(withIdentifier id: String, in root: UIView) -> Bool {
        guard let element = E2ETestSupport.findAccessibilityElement(withIdentifier: id, in: root) else {
            return false
        }
        if let control = element as? UIControl {
            control.sendActions(for: .touchUpInside)
            return true
        }
        if let obj = element as? NSObject {
            return obj.accessibilityActivate()
        }
        return false
    }

    @MainActor
    private func measureForeSpeedPtPerSec(scene: WalkScene, frames: Int = 30, dt: TimeInterval = 1.0 / 60.0) -> CGFloat {
        guard let bgFore = scene.childNode(withName: "bg_fore"), !bgFore.children.isEmpty else {
            return 0
        }
        var t: TimeInterval = 1.0
        scene.update(t)
        var prevXs = bgFore.children.map { $0.position.x }
        var totalDistance: CGFloat = 0
        for _ in 0..<frames {
            t += dt
            scene.update(t)
            let newXs = bgFore.children.map { $0.position.x }
            let deltas = zip(prevXs, newXs).compactMap { prev, curr -> CGFloat? in
                let d = prev - curr
                return (d >= 0 && d < 200) ? d : nil
            }
            if let d = deltas.first {
                totalDistance += d
            }
            prevXs = newXs
        }
        return totalDistance / CGFloat(Double(frames) * dt)
    }

    private func findImagesets(namedSet: Set<String>) -> [String: URL] {
        let assetsRoot = RepoAuditHelper.repoRootURL().appendingPathComponent("PetWalk/Resources/Assets.xcassets", isDirectory: true)
        guard let enumerator = FileManager.default.enumerator(at: assetsRoot, includingPropertiesForKeys: [.isDirectoryKey]) else {
            return [:]
        }
        var found: [String: URL] = [:]
        for case let url as URL in enumerator where url.pathExtension == "imageset" {
            let name = url.deletingPathExtension().lastPathComponent
            if namedSet.contains(name) {
                found[name] = url
            }
        }
        return found
    }

    // MARK: - 12 Real-World Application Scenarios

    @MainActor
    func test_T4_Scenario_01_FirstLaunchOnboardingAndBaseline() async throws {
        let container = try E2ETestSupport.makeTestContainer()
        let context = ModelContext(container)
        let cal = E2ETestSupport.taipeiCalendar
        let launchTime = E2ETestSupport.makeDate(year: 2026, month: 3, day: 15, hour: 14, minute: 0, calendar: cal)
        let clock = MutableClock(launchTime)
        let mock = E2EMockHealthKitStepService(calendar: cal)
        mock.setSteps(4200, for: E2ETestSupport.dateKey(for: launchTime))

        let coordinator = StepSyncCoordinator(modelContext: context, stepService: mock, calendar: cal, nowProvider: clock.nowProvider)
        let (appState, rabbit) = try coordinator.bootstrapIfNeeded()
        try await coordinator.syncNow()

        XCTAssertEqual(appState.dailyStepGoal, 8000)
        XCTAssertEqual(appState.totalLifetimeSteps, 0)
        XCTAssertEqual(appState.lastSyncedDaySteps, 4200)
        XCTAssertTrue(appState.hasEstablishedBaseline)
        XCTAssertEqual(rabbit.breedId, "rabbit_mix")
        XCTAssertEqual(rabbit.growthStage, .egg)
        XCTAssertEqual(rabbit.accumulatedSteps, 0)

        let mainView = MainWalkView(
            coordinator: coordinator,
            motionService: MotionStateService(),
            healthKitService: mock,
            motionAuthStatusProvider: { .authorized }
        ).modelContainer(container)
        let (window, _) = E2ETestSupport.host(mainView)
        defer { window.isHidden = true }
        E2ETestSupport.pumpRunLoop(0.1)

        let texts = E2ETestSupport.collectAccessibilityStrings(in: window).joined(separator: " ")
        XCTAssertTrue(texts.contains("今日步數"))
        XCTAssertTrue(texts.contains("4,200") || texts.contains("4200"))
        XCTAssertTrue(texts.contains("米克斯兔"))
        XCTAssertTrue(texts.contains("蛋"))

        let (_, scene) = E2ETestSupport.makeHostedWalkScene()
        let env = HolidayTheme.theme(for: launchTime, calendar: cal)
        scene.update(motionState: .idle, holidayTheme: env, activePet: rabbit)
        E2ETestSupport.stepScene(scene, frames: 5)
        XCTAssertNotNil(scene.childNode(withName: "hero"))
        XCTAssertNotNil(scene.childNode(withName: "pet_slot_1")?.childNode(withName: "egg"))
    }

    @MainActor
    func test_T4_Scenario_02_DailyWalkWearableBackfillAndDropGuard() async throws {
        let container = try E2ETestSupport.makeTestContainer()
        let context = ModelContext(container)
        let cal = E2ETestSupport.taipeiCalendar
        let today = E2ETestSupport.makeDate(year: 2026, month: 3, day: 15, hour: 15, calendar: cal)
        let key = E2ETestSupport.dateKey(for: today)
        let clock = MutableClock(today)
        let mock = E2EMockHealthKitStepService(calendar: cal)
        let coordinator = StepSyncCoordinator(modelContext: context, stepService: mock, calendar: cal, nowProvider: clock.nowProvider)
        let (appState, rabbit) = try coordinator.bootstrapIfNeeded()

        mock.setSteps(4200, for: key)
        try await coordinator.syncNow()

        mock.setSteps(4850, for: key)
        try await coordinator.syncNow()
        XCTAssertEqual(rabbit.accumulatedSteps, 650)
        XCTAssertEqual(appState.totalLifetimeSteps, 650)
        XCTAssertEqual(appState.lastSyncedDaySteps, 4850)

        // Anomalous HK dip and duplicate repeat
        mock.setSteps(4800, for: key)
        try await coordinator.syncNow()
        mock.setSteps(4850, for: key)
        try await coordinator.syncNow()
        XCTAssertEqual(rabbit.accumulatedSteps, 650)
        XCTAssertEqual(appState.totalLifetimeSteps, 650)
        XCTAssertEqual(appState.lastSyncedDaySteps, 4850)

        // Apple Watch delayed backfill (+300)
        mock.setSteps(5150, for: key)
        try await coordinator.syncNow()
        XCTAssertEqual(rabbit.accumulatedSteps, 950)
        XCTAssertEqual(appState.totalLifetimeSteps, 950)
        XCTAssertEqual(appState.lastSyncedDaySteps, 5150)

        let mainView = MainWalkView(
            coordinator: coordinator,
            motionService: MotionStateService(),
            healthKitService: mock,
            motionAuthStatusProvider: { .authorized }
        ).modelContainer(container)
        let (window, _) = E2ETestSupport.host(mainView)
        defer { window.isHidden = true }
        E2ETestSupport.pumpRunLoop(0.1)

        let texts = E2ETestSupport.collectAccessibilityStrings(in: window).joined(separator: " ")
        XCTAssertTrue(texts.contains("950"))
        XCTAssertTrue(texts.contains("1,500") || texts.contains("1500"))
    }

    @MainActor
    func test_T4_Scenario_03_CrossDayMidnightAndMultiDayTravelGap() async throws {
        // Part 1: Single cross-day remainder settlement (400 + 350 = +750)
        do {
            let container = try E2ETestSupport.makeTestContainer()
            let context = ModelContext(container)
            let cal = E2ETestSupport.taipeiCalendar
            let day1 = E2ETestSupport.makeDate(year: 2026, month: 5, day: 10, hour: 22, calendar: cal)
            let day2 = E2ETestSupport.makeDate(year: 2026, month: 5, day: 11, hour: 8, calendar: cal)
            let clock = MutableClock(day1)
            let mock = E2EMockHealthKitStepService(calendar: cal)
            let coordinator = StepSyncCoordinator(modelContext: context, stepService: mock, calendar: cal, nowProvider: clock.nowProvider)
            let (appState, rabbit) = try coordinator.bootstrapIfNeeded()

            mock.setSteps(0, for: "2026-05-10")
            try await coordinator.syncNow()
            mock.setSteps(6000, for: "2026-05-10")
            try await coordinator.syncNow()

            clock.now = day2
            mock.setSteps(6400, for: "2026-05-10")
            mock.setSteps(350, for: "2026-05-11")
            try await coordinator.syncNow()

            XCTAssertEqual(rabbit.accumulatedSteps, 6750)
            XCTAssertEqual(appState.totalLifetimeSteps, 6750)
        }

        // Part 2: Multi-day travel gap skipping Day 2 (400 + 3000 + 350 = +3750)
        do {
            let container = try E2ETestSupport.makeTestContainer()
            let context = ModelContext(container)
            let cal = E2ETestSupport.taipeiCalendar
            let day1 = E2ETestSupport.makeDate(year: 2026, month: 5, day: 10, hour: 22, calendar: cal)
            let day3 = E2ETestSupport.makeDate(year: 2026, month: 5, day: 12, hour: 8, minute: 30, calendar: cal)
            let clock = MutableClock(day1)
            let mock = E2EMockHealthKitStepService(calendar: cal)
            let coordinator = StepSyncCoordinator(modelContext: context, stepService: mock, calendar: cal, nowProvider: clock.nowProvider)
            let (appState, rabbit) = try coordinator.bootstrapIfNeeded()

            mock.setSteps(0, for: "2026-05-10")
            try await coordinator.syncNow()
            mock.setSteps(6000, for: "2026-05-10")
            try await coordinator.syncNow()

            clock.now = day3
            mock.setSteps(6400, for: "2026-05-10")
            mock.setSteps(3000, for: "2026-05-11")
            mock.setSteps(350, for: "2026-05-12")
            try await coordinator.syncNow()

            XCTAssertEqual(rabbit.accumulatedSteps, 9750)
            XCTAssertEqual(appState.totalLifetimeSteps, 9750)
            XCTAssertEqual(appState.lastSyncedDateKey, "2026-05-12")
            XCTAssertEqual(appState.lastSyncedDaySteps, 350)
        }
    }

    @MainActor
    func test_T4_Scenario_04_AtomicPetSwitchMidDayPreservesPreSwitchSteps() async throws {
        let container = try E2ETestSupport.makeTestContainer()
        let context = ModelContext(container)
        let cal = E2ETestSupport.taipeiCalendar
        let now = E2ETestSupport.makeDate(year: 2026, month: 5, day: 10, hour: 15, calendar: cal)
        let key = E2ETestSupport.dateKey(for: now)
        let clock = MutableClock(now)
        let mock = E2EMockHealthKitStepService(calendar: cal)
        let coordinator = StepSyncCoordinator(modelContext: context, stepService: mock, calendar: cal, nowProvider: clock.nowProvider)
        let (appState, rabbit) = try coordinator.bootstrapIfNeeded()

        mock.setSteps(4200, for: key)
        try await coordinator.syncNow()
        mock.setSteps(5150, for: key)
        try await coordinator.syncNow()
        XCTAssertEqual(rabbit.accumulatedSteps, 950)

        let cat = PetRecord(id: UUID(), breedId: "cat_mix", species: "cat", tierLevel: 0, slotType: "ground", accumulatedSteps: 0, createdAt: now.addingTimeInterval(60))
        context.insert(cat)
        try context.save()

        mock.setSteps(5300, for: key)

        var didDismiss = false
        let sheet = PetPickerSheet(coordinator: coordinator, activePetId: rabbit.id, onDidSwitch: { didDismiss = true }).modelContainer(container)
        let (sheetWin, _) = E2ETestSupport.host(sheet)
        E2ETestSupport.pumpRunLoop(0.1)

        let sheetStrings = E2ETestSupport.collectAccessibilityStrings(in: sheetWin).joined(separator: " ")
        XCTAssertFalse(sheetStrings.contains("取消跟隨"))
        XCTAssertFalse(sheetStrings.contains("移除跟隨"))
        XCTAssertTrue(activateElement(withIdentifier: "picker_row_\(cat.id.uuidString)", in: sheetWin))
        for _ in 0..<20 where appState.activePetId != cat.id {
            E2ETestSupport.pumpRunLoop(0.05)
        }
        sheetWin.isHidden = true

        XCTAssertTrue(didDismiss)
        XCTAssertEqual(rabbit.accumulatedSteps, 1100)
        XCTAssertEqual(appState.totalLifetimeSteps, 1100)
        XCTAssertEqual(appState.activePetId, cat.id)
        XCTAssertEqual(cat.accumulatedSteps, 0)

        mock.setSteps(5500, for: key)
        try await coordinator.syncNow()

        XCTAssertEqual(cat.accumulatedSteps, 200)
        XCTAssertEqual(rabbit.accumulatedSteps, 1100)
        XCTAssertEqual(appState.totalLifetimeSteps, 1300)

        let mainView = MainWalkView(
            coordinator: coordinator,
            motionService: MotionStateService(),
            healthKitService: mock,
            motionAuthStatusProvider: { .authorized }
        ).modelContainer(container)
        let (mainWin, _) = E2ETestSupport.host(mainView)
        defer { mainWin.isHidden = true }
        E2ETestSupport.pumpRunLoop(0.1)

        let hudTexts = E2ETestSupport.collectAccessibilityStrings(in: mainWin).joined(separator: " ")
        XCTAssertTrue(hudTexts.contains("米克斯貓"))
        XCTAssertTrue(hudTexts.contains("蛋"))
        XCTAssertTrue(hudTexts.contains("200"))
    }

    @MainActor
    func test_T4_Scenario_05_FullFiveStageLifecycleAndUncappedFinal() async throws {
        let container = try E2ETestSupport.makeTestContainer()
        let context = ModelContext(container)
        let cal = E2ETestSupport.taipeiCalendar
        let now = E2ETestSupport.makeDate(year: 2026, month: 3, day: 15, hour: 12, calendar: cal)
        let key = E2ETestSupport.dateKey(for: now)
        let clock = MutableClock(now)
        let mock = E2EMockHealthKitStepService(calendar: cal)
        let coordinator = StepSyncCoordinator(modelContext: context, stepService: mock, calendar: cal, nowProvider: clock.nowProvider)
        let (_, rabbit) = try coordinator.bootstrapIfNeeded()

        mock.setSteps(0, for: key)
        try await coordinator.syncNow()

        let (_, scene) = E2ETestSupport.makeHostedWalkScene()
        let env = HolidayTheme.theme(for: now, calendar: cal)

        let milestones: [(Int, GrowthStage, String)] = [
            (0, .egg, "蛋"),
            (1500, .egg, "蛋"),
            (1501, .juvenile, "幼年期"),
            (8001, .youth, "青年期"),
            (19_001, .prime, "壯年期"),
            (34_001, .final, "完全期"),
            (50_500, .final, "完全期")
        ]

        for (steps, expectedStage, expectedLabel) in milestones {
            mock.setSteps(steps, for: key)
            try await coordinator.syncNow()
            XCTAssertEqual(rabbit.accumulatedSteps, steps)
            XCTAssertEqual(rabbit.growthStage, expectedStage)

            scene.update(motionState: .walk, holidayTheme: env, activePet: rabbit)
            let slot1 = scene.childNode(withName: "pet_slot_1") as? PetRigNode
            XCTAssertEqual(slot1?.currentStage, expectedStage)
            if expectedStage == .egg {
                XCTAssertNotNil(slot1?.childNode(withName: "egg"))
            } else {
                for part in ["body", "head", "leg_back", "leg_front", "tail"] {
                    let sprite = slot1?.childNode(withName: part) as? SKSpriteNode
                    XCTAssertNotNil(sprite?.texture)
                }
            }
            if steps == 50_500 {
                XCTAssertEqual(GrowthStage.progress(for: steps), 1.0, accuracy: 1e-6)
                let mainView = MainWalkView(
                    coordinator: coordinator,
                    motionService: MotionStateService(),
                    healthKitService: mock,
                    motionAuthStatusProvider: { .authorized }
                ).modelContainer(container)
                let (window, _) = E2ETestSupport.host(mainView)
                defer { window.isHidden = true }
                E2ETestSupport.pumpRunLoop(0.1)
                let texts = E2ETestSupport.collectAccessibilityStrings(in: window).joined(separator: " ")
                XCTAssertTrue(texts.contains(expectedLabel))
                XCTAssertTrue(texts.contains("50,500") || texts.contains("50500"))
            }
        }
    }

    @MainActor
    func test_T4_Scenario_06_DecemberChristmasRun() {
        let cal = E2ETestSupport.taipeiCalendar
        let decEve = E2ETestSupport.makeDate(year: 2026, month: 12, day: 24, hour: 19, minute: 45, calendar: cal)
        let snapshot = HolidayTheme.theme(for: decEve, calendar: cal)
        XCTAssertEqual(snapshot?.id, "christmas")

        let motion = MotionStateService()
        let t0 = Date(timeIntervalSince1970: 1_000_000)
        _ = motion.process(rawState: .walk, at: t0)
        let runState = motion.process(rawState: .run, at: t0.addingTimeInterval(0.5))
        XCTAssertEqual(runState, .run)

        let juvenileRabbit = PetRecord(id: UUID(), breedId: "rabbit_mix", species: "rabbit", tierLevel: 0, slotType: "ground", accumulatedSteps: 2500, createdAt: decEve)
        let (_, scene) = E2ETestSupport.makeHostedWalkScene()
        scene.update(motionState: runState, holidayTheme: snapshot, activePet: juvenileRabbit)

        XCTAssertNil(scene.childNode(withName: "holiday_snow_far"))
        XCTAssertNil(scene.childNode(withName: "holiday_snow_near"))
        XCTAssertNotNil((scene.childNode(withName: "holiday_prop_1") as? SKSpriteNode)?.texture)

        let runSpeed = measureForeSpeedPtPerSec(scene: scene)
        XCTAssertGreaterThan(runSpeed, 120)

        let hero = scene.childNode(withName: "hero") as? CharacterRigNode
        let petRig = scene.childNode(withName: "pet_slot_1") as? PetRigNode
        XCTAssertTrue(hero?.childNode(withName: "hero_leg_front")?.hasActions() ?? false)
        XCTAssertTrue((petRig?.childNode(withName: "leg_front")?.hasActions() ?? false) || (petRig?.hasActions() ?? false))
    }

    @MainActor
    func test_T4_Scenario_07_AnnualNonHolidayVsHolidayMonthTransitions() {
        let cal = E2ETestSupport.taipeiCalendar

        let holidayMonths: Set<Int> = [2, 4, 5, 6, 9, 10, 12]

        for month in 1...12 {
            let d2025 = E2ETestSupport.makeDate(year: 2025, month: month, day: 15, hour: 12, calendar: cal)
            let d2030 = E2ETestSupport.makeDate(year: 2030, month: month, day: 15, hour: 12, calendar: cal)
            let s2025 = HolidayTheme.theme(for: d2025, calendar: cal)
            let s2030 = HolidayTheme.theme(for: d2030, calendar: cal)
            XCTAssertEqual(s2025, s2030)
            if holidayMonths.contains(month) {
                XCTAssertNotNil(s2025)
            } else {
                XCTAssertNil(s2025)
            }
        }

        let (_, scene) = E2ETestSupport.makeHostedWalkScene()
        let pet = PetRecord(id: UUID(), breedId: "rabbit_mix", species: "rabbit", tierLevel: 0, slotType: "ground", accumulatedSteps: 0, createdAt: Date())
        let novSnap = HolidayTheme.theme(for: E2ETestSupport.makeDate(year: 2025, month: 11, day: 20, hour: 12, calendar: cal), calendar: cal)
        let decSnap = HolidayTheme.theme(for: E2ETestSupport.makeDate(year: 2025, month: 12, day: 20, hour: 12, calendar: cal), calendar: cal)
        let janSnap = HolidayTheme.theme(for: E2ETestSupport.makeDate(year: 2026, month: 1, day: 5, hour: 12, calendar: cal), calendar: cal)

        scene.update(motionState: .walk, holidayTheme: novSnap, activePet: pet)
        XCTAssertNil(novSnap)

        scene.update(motionState: .walk, holidayTheme: decSnap, activePet: pet)
        XCTAssertNotNil(scene.childNode(withName: "holiday_prop_1"))

        scene.update(motionState: .walk, holidayTheme: janSnap, activePet: pet)
        for name in ["holiday_snow_far", "holiday_snow_near", "holiday_prop_1", "holiday_prop_2", "holiday_prop_3"] {
            if let node = scene.childNode(withName: name) {
                let emitterStopped = (node as? SKEmitterNode)?.particleBirthRate == 0
                XCTAssertTrue(node.isHidden || node.alpha == 0 || emitterStopped)
            }
        }
    }

    @MainActor
    func test_T4_Scenario_08_AntiJitterOutdoorWalkAndTrafficLightStop() {
        let motion = MotionStateService(idleDebounceInterval: 2.0)
        let (_, scene) = E2ETestSupport.makeHostedWalkScene()
        let env = HolidayTheme.theme(for: E2ETestSupport.makeDate(year: 2026, month: 12, day: 15, hour: 12), calendar: E2ETestSupport.taipeiCalendar)
        let pet = PetRecord(id: UUID(), breedId: "rabbit_mix", species: "rabbit", tierLevel: 0, slotType: "ground", accumulatedSteps: 2000, createdAt: Date())

        let t0 = Date(timeIntervalSince1970: 1_000_000)
        _ = motion.process(rawState: .walk, at: t0)
        XCTAssertEqual(motion.process(rawState: .walk, at: t0.addingTimeInterval(1.0)), .walk)

        // Brief 1.2s crosswalk stop (< 2.0s)
        let stopStart = t0.addingTimeInterval(1.5)
        let duringStop = motion.process(rawState: .idle, at: stopStart.addingTimeInterval(1.2))
        XCTAssertEqual(duringStop, .walk)
        scene.update(motionState: duringStop, holidayTheme: env, activePet: pet)
        let crosswalkSpeed = measureForeSpeedPtPerSec(scene: scene)
        XCTAssertGreaterThan(crosswalkSpeed, 40)

        // Resume walk
        XCTAssertEqual(motion.process(rawState: .walk, at: stopStart.addingTimeInterval(1.5)), .walk)

        // Final destination stop >= 2.5s
        let destStart = stopStart.addingTimeInterval(3.0)
        _ = motion.process(rawState: .idle, at: destStart)
        let finalStop = motion.process(rawState: .idle, at: destStart.addingTimeInterval(2.5))
        XCTAssertEqual(finalStop, .idle)

        scene.update(motionState: finalStop, holidayTheme: env, activePet: pet)
        let stoppedSpeed = measureForeSpeedPtPerSec(scene: scene)
        XCTAssertEqual(stoppedSpeed, 0, accuracy: 1.0)
    }

    @MainActor
    func test_T4_Scenario_09_SettingsGoalAuthAndComingSoonEncyclopedia() throws {
        let container = try E2ETestSupport.makeTestContainer()
        let context = ModelContext(container)
        let mock = E2EMockHealthKitStepService()
        let coordinator = StepSyncCoordinator(modelContext: context, stepService: mock, calendar: E2ETestSupport.taipeiCalendar)
        let (appState, _) = try coordinator.bootstrapIfNeeded()

        var openedURL: URL?
        let settings = SettingsView(
            appState: appState,
            healthKitService: mock,
            motionAuthStatusProvider: { .authorized },
            openURLHandler: { openedURL = $0 }
        ).modelContainer(container)
        let (settingsWin, _) = E2ETestSupport.host(settings)
        defer { settingsWin.isHidden = true }
        E2ETestSupport.pumpRunLoop(0.1)

        XCTAssertNotNil(E2ETestSupport.findAccessibilityElement(withIdentifier: "settings_goal_control", in: settingsWin))
        appState.dailyStepGoal = 10_000
        try context.save()
        XCTAssertEqual(try ModelContext(container).fetch(FetchDescriptor<AppState>()).first?.dailyStepGoal, 10_000)

        let settingsStrings = E2ETestSupport.collectAccessibilityStrings(in: settingsWin).joined(separator: " ")
        for forbidden in ["通知", "節慶", "保持螢幕", "省電模式", "資料重設"] {
            XCTAssertFalse(settingsStrings.contains(forbidden))
        }
        XCTAssertNotNil(E2ETestSupport.findAccessibilityElement(withIdentifier: "settings_healthkit_status", in: settingsWin))
        XCTAssertNotNil(E2ETestSupport.findAccessibilityElement(withIdentifier: "settings_coremotion_status", in: settingsWin))
        XCTAssertTrue(activateElement(withIdentifier: "settings_system_settings_btn", in: settingsWin))
        E2ETestSupport.pumpRunLoop(0.05)
        XCTAssertEqual(openedURL?.absoluteString, UIApplication.openSettingsURLString)
        settingsWin.isHidden = true

        let mainView = MainWalkView(
            coordinator: coordinator,
            motionService: MotionStateService(),
            healthKitService: mock,
            motionAuthStatusProvider: { .authorized }
        ).modelContainer(container)
        let (mainWin, _) = E2ETestSupport.host(mainView)
        defer { mainWin.isHidden = true }
        E2ETestSupport.pumpRunLoop(0.1)

        let mainStrings = E2ETestSupport.collectAccessibilityStrings(in: mainWin).joined(separator: " ")
        XCTAssertTrue(mainStrings.contains("未開放") || mainStrings.contains("敬請期待"))
        XCTAssertTrue(activateElement(withIdentifier: "btn_encyclopedia", in: mainWin))
        E2ETestSupport.pumpRunLoop(0.1)
    }

    @MainActor
    func test_T4_Scenario_10_SwiftDataPersistenceAcrossAppRelaunch() async throws {
        let cachesDir = try XCTUnwrap(FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first)
        let storeDir = cachesDir.appendingPathComponent("e2e_relaunch_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: storeDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: storeDir) }

        let storeURL = storeDir.appendingPathComponent("PetWalkRelaunch.sqlite")
        let cal = E2ETestSupport.taipeiCalendar
        let day = E2ETestSupport.makeDate(year: 2026, month: 4, day: 10, hour: 12, calendar: cal)
        let key = E2ETestSupport.dateKey(for: day)
        let clock = MutableClock(day)
        let mock = E2EMockHealthKitStepService(calendar: cal)

        var savedPetId: UUID?

        // Session 1: write state and flush to disk
        do {
            let container1 = try E2ETestSupport.makeFileContainer(at: storeURL)
            let context1 = ModelContext(container1)
            let coord1 = StepSyncCoordinator(modelContext: context1, stepService: mock, calendar: cal, nowProvider: clock.nowProvider)
            let (appState1, pet1) = try coord1.bootstrapIfNeeded()
            savedPetId = pet1.id

            mock.setSteps(0, for: key)
            try await coord1.syncNow()
            mock.setSteps(2400, for: key)
            try await coord1.syncNow()

            appState1.dailyStepGoal = 12_000
            try context1.save()
        }

        // Session 2: simulated relaunch on same file-backed container
        do {
            let container2 = try E2ETestSupport.makeFileContainer(at: storeURL)
            let context2 = ModelContext(container2)
            let coord2 = StepSyncCoordinator(modelContext: context2, stepService: mock, calendar: cal, nowProvider: clock.nowProvider)
            let (appState2, pet2) = try coord2.bootstrapIfNeeded()

            XCTAssertEqual(try context2.fetch(FetchDescriptor<AppState>()).count, 1)
            XCTAssertEqual(try context2.fetch(FetchDescriptor<PetRecord>()).count, 1)
            XCTAssertEqual(appState2.totalLifetimeSteps, 2400)
            XCTAssertEqual(appState2.dailyStepGoal, 12_000)
            XCTAssertTrue(appState2.hasEstablishedBaseline)
            XCTAssertEqual(pet2.id, savedPetId)
            XCTAssertEqual(pet2.accumulatedSteps, 2400)
            XCTAssertEqual(pet2.growthStage, .juvenile)
        }
    }

    @MainActor
    func test_T4_Scenario_11_PrivacyAndMinimalFootprintEndToEndAudit() async throws {
        let root = RepoAuditHelper.repoRootURL()

        // 1. Info.plist
        let plistData = try Data(contentsOf: root.appendingPathComponent("PetWalk/Info.plist"))
        let plist = try XCTUnwrap(PropertyListSerialization.propertyList(from: plistData, format: nil) as? [String: Any])
        XCTAssertFalse((plist["NSHealthShareUsageDescription"] as? String ?? "").isEmpty)
        XCTAssertFalse((plist["NSMotionUsageDescription"] as? String ?? "").isEmpty)
        for key in plist.keys {
            XCTAssertFalse(key.hasPrefix("NSLocation"))
            XCTAssertFalse(key.hasPrefix("NSCalendar"))
        }
        XCTAssertNil(plist["NSHealthUpdateUsageDescription"])

        // 2. Entitlements
        let entData = try Data(contentsOf: root.appendingPathComponent("PetWalk/PetWalk.entitlements"))
        let ent = try XCTUnwrap(PropertyListSerialization.propertyList(from: entData, format: nil) as? [String: Any])
        XCTAssertEqual(ent["com.apple.developer.healthkit"] as? Bool, true)

        // 3. Project & Source files
        let pbxproj = try String(contentsOf: root.appendingPathComponent("PetWalk.xcodeproj/project.pbxproj"), encoding: .utf8)
        XCTAssertFalse(pbxproj.contains("XCRemoteSwiftPackageReference"))

        let petWalkDir = root.appendingPathComponent("PetWalk", isDirectory: true)
        let enumerator = try XCTUnwrap(FileManager.default.enumerator(at: petWalkDir, includingPropertiesForKeys: nil))
        for case let url as URL in enumerator where url.pathExtension == "swift" {
            let source = RepoAuditHelper.stripSwiftComments(from: try String(contentsOf: url, encoding: .utf8))
            for forbidden in ["CoreLocation", "CLLocationManager", "EventKit", "EKEventStore", "UNUserNotificationCenter"] {
                XCTAssertFalse(source.contains(forbidden), "Forbidden API '\(forbidden)' in \(url.lastPathComponent)")
            }
        }

        // 4. Exercise sync, clock, and settings flow
        let container = try E2ETestSupport.makeTestContainer()
        let context = ModelContext(container)
        let mock = E2EMockHealthKitStepService()
        let coordinator = StepSyncCoordinator(modelContext: context, stepService: mock, calendar: E2ETestSupport.taipeiCalendar)
        let (appState, _) = try coordinator.bootstrapIfNeeded()
        try await coordinator.syncNow()
        _ = HolidayTheme.theme(for: Date(), calendar: E2ETestSupport.taipeiCalendar)

        let settings = SettingsView(
            appState: appState,
            healthKitService: mock,
            motionAuthStatusProvider: { .authorized },
            openURLHandler: { _ in }
        ).modelContainer(container)
        let (window, _) = E2ETestSupport.host(settings)
        defer { window.isHidden = true }
        E2ETestSupport.pumpRunLoop(0.1)
        let strings = E2ETestSupport.collectAccessibilityStrings(in: window).joined(separator: " ")
        XCTAssertFalse(strings.contains("定位"))
        XCTAssertFalse(strings.contains("通知"))
    }

    @MainActor
    func test_T4_Scenario_12_ZeroCodeArtSwapAndSlot2Readiness() throws {
        // 1. Audit all 36 imagesets on disk
        let required = RepoAuditHelper.requiredAssetNames
        XCTAssertEqual(required.count, 36)
        let found = findImagesets(namedSet: Set(required))
        XCTAssertEqual(found.count, 36)

        for name in required {
            let dir = try XCTUnwrap(found[name])
            let json = try JSONSerialization.jsonObject(with: Data(contentsOf: dir.appendingPathComponent("Contents.json"))) as? [String: Any]
            let filename = try XCTUnwrap((json?["images"] as? [[String: Any]])?.compactMap { $0["filename"] as? String }.first)
            let source = try XCTUnwrap(CGImageSourceCreateWithURL(dir.appendingPathComponent(filename) as CFURL, nil))
            let cgImg = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
            XCTAssertGreaterThan(cgImg.width, 0)
            XCTAssertGreaterThan(cgImg.height, 0)
            let alpha = cgImg.alphaInfo
            let hasAlpha = alpha != .none && alpha != .noneSkipLast && alpha != .noneSkipFirst
            XCTAssertEqual(hasAlpha, name != "bg_forest_default")
        }

        // 2. Hero 7 parts, anchors & z-order
        let hero = CharacterRigNode()
        let heroContract: [(String, CGFloat, CGPoint)] = [
            ("hero_hair_back", 1, CGPoint(x: 0.65, y: 0.85)),
            ("hero_leg_back", 2, CGPoint(x: 0.50, y: 0.90)),
            ("hero_arm_back", 3, CGPoint(x: 0.50, y: 0.85)),
            ("hero_torso_dress", 4, CGPoint(x: 0.50, y: 0.50)),
            ("hero_leg_front", 5, CGPoint(x: 0.50, y: 0.90)),
            ("hero_head_face", 6, CGPoint(x: 0.48, y: 0.15)),
            ("hero_arm_front", 7, CGPoint(x: 0.50, y: 0.85))
        ]
        for (name, z, anchor) in heroContract {
            let part = try XCTUnwrap(hero.childNode(withName: name) as? SKSpriteNode)
            XCTAssertEqual(part.zPosition, z)
            XCTAssertEqual(part.anchorPoint.x, anchor.x, accuracy: 0.001)
            XCTAssertEqual(part.anchorPoint.y, anchor.y, accuracy: 0.001)
            XCTAssertNotNil(part.texture)
        }

        // 3. Rabbit egg + 4 stages load all 21 assets
        let petRig = PetRigNode()
        petRig.configure(breedId: "rabbit_mix", stage: .egg)
        XCTAssertNotNil((petRig.childNode(withName: "egg") as? SKSpriteNode)?.texture)
        for stage in [GrowthStage.juvenile, .youth, .prime, .final] {
            petRig.configure(breedId: "rabbit_mix", stage: stage)
            for part in ["body", "head", "leg_back", "leg_front", "tail"] {
                XCTAssertNotNil((petRig.childNode(withName: part) as? SKSpriteNode)?.texture)
            }
        }

        // 4. WalkScene Z-order & Slot 2 non-overlap
        let (_, scene) = E2ETestSupport.makeHostedWalkScene(size: CGSize(width: 390, height: 844))
        let decEnv = HolidayTheme.theme(for: E2ETestSupport.makeDate(year: 2026, month: 12, day: 15, hour: 12), calendar: E2ETestSupport.taipeiCalendar)
        let finalRabbit = PetRecord(id: UUID(), breedId: "rabbit_mix", species: "rabbit", tierLevel: 0, slotType: "ground", accumulatedSteps: 40_000, createdAt: Date())
        scene.update(motionState: .walk, holidayTheme: decEnv, activePet: finalRabbit)

        let skyZ = scene.childNode(withName: "sky_gradient")?.zPosition ?? -1
        let bgFarZ = scene.childNode(withName: "bg_far")?.zPosition ?? -1
        let bgMidZ = scene.childNode(withName: "bg_mid")?.zPosition ?? -1
        let bgForeZ = scene.childNode(withName: "bg_fore")?.zPosition ?? -1
        let heroShadowZ = scene.childNode(withName: "hero_shadow")?.zPosition ?? -1
        let slot1Z = scene.childNode(withName: "pet_slot_1")?.zPosition ?? -1
        let heroZ = scene.childNode(withName: "hero")?.zPosition ?? -1
        let slot2Z = scene.childNode(withName: "pet_slot_2_anchor")?.zPosition ?? -1
        let shrubZ = scene.childNode(withName: "holiday_prop_1")?.zPosition ?? -1

        XCTAssertLessThan(skyZ, bgFarZ)
        XCTAssertLessThan(bgFarZ, bgMidZ)
        XCTAssertLessThan(bgMidZ, shrubZ)
        XCTAssertLessThan(shrubZ, bgForeZ)
        XCTAssertLessThan(bgForeZ, heroShadowZ)
        XCTAssertLessThan(heroShadowZ, slot1Z)
        XCTAssertLessThan(slot1Z, heroZ)
        XCTAssertLessThan(heroZ, slot2Z)

        let slot1 = try XCTUnwrap(scene.childNode(withName: "pet_slot_1"))
        let heroNode = try XCTUnwrap(scene.childNode(withName: "hero"))
        let slot2 = try XCTUnwrap(scene.childNode(withName: "pet_slot_2_anchor"))
        XCTAssertTrue(slot2.children.isEmpty)
        XCTAssertGreaterThan(slot2.position.y, heroNode.position.y)
        XCTAssertGreaterThan(slot2.position.y, slot1.calculateAccumulatedFrame().maxY)
        XCTAssertLessThan(slot2.position.y, scene.size.height - 100)
    }
}
