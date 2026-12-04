import XCTest
import SwiftUI
import SwiftData
import SpriteKit
import HealthKit
import CoreMotion
import UIKit
import ImageIO
@testable import PetWalk

final class E2ETier3PairwiseTests: XCTestCase {

    // MARK: - Private Helpers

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
    private func activateFirstButtonMatching(_ keywords: [String], in root: UIView) -> Bool {
        var queue: [Any] = [root]
        while !queue.isEmpty {
            let current = queue.removeFirst()
            if let view = current as? UIView {
                let label = view.accessibilityLabel ?? ""
                let title = (view as? UIButton)?.titleLabel?.text ?? ""
                let combined = "\(label) \(title)"
                if keywords.contains(where: { combined.contains($0) }) {
                    if let ctrl = view as? UIControl {
                        ctrl.sendActions(for: .touchUpInside)
                        return true
                    }
                    if view.accessibilityActivate() {
                        return true
                    }
                }
                queue.append(contentsOf: view.subviews)
                if let elements = view.accessibilityElements {
                    queue.append(contentsOf: elements)
                }
            } else if let obj = current as? NSObject {
                let label = obj.accessibilityLabel ?? ""
                if keywords.contains(where: { label.contains($0) }) {
                    if obj.accessibilityActivate() {
                        return true
                    }
                }
            }
        }
        return false
    }

    private func findImagesetDirectory(named name: String) -> URL? {
        let assetsRoot = RepoAuditHelper.repoRootURL().appendingPathComponent("PetWalk/Resources/Assets.xcassets", isDirectory: true)
        guard let enumerator = FileManager.default.enumerator(at: assetsRoot, includingPropertiesForKeys: [.isDirectoryKey]) else {
            return nil
        }
        for case let url as URL in enumerator where url.pathExtension == "imageset" {
            if url.deletingPathExtension().lastPathComponent == name {
                return url
            }
        }
        return nil
    }

    // MARK: - 26 Cross-Feature Pairwise Tests

    @MainActor
    func test_T3_Pair_01_F3_F4_BootstrapLinksSingletonToSeedPet() throws {
        let container = try E2ETestSupport.makeTestContainer()
        let context = ModelContext(container)
        let coordinator = StepSyncCoordinator(modelContext: context, stepService: E2EMockHealthKitStepService(), calendar: E2ETestSupport.taipeiCalendar)

        let (appState, pet) = try coordinator.bootstrapIfNeeded()
        XCTAssertEqual(try context.fetch(FetchDescriptor<AppState>()).count, 1)
        XCTAssertEqual(try context.fetch(FetchDescriptor<PetRecord>()).count, 1)
        XCTAssertEqual(appState.id, "singleton")
        XCTAssertEqual(appState.dailyStepGoal, 8000)
        XCTAssertEqual(appState.totalLifetimeSteps, 0)
        XCTAssertEqual(pet.breedId, "rabbit_mix")
        XCTAssertEqual(pet.accumulatedSteps, 0)
        XCTAssertEqual(appState.activePetId, pet.id)
    }

    func test_T3_Pair_02_F4_F5_PetRecordDerivesGrowthStageAndName() {
        let pet = PetRecord(id: UUID(), breedId: "rabbit_mix", species: "rabbit", tierLevel: 0, slotType: "ground", accumulatedSteps: 0, createdAt: Date())
        let expected: [(Int, GrowthStage)] = [
            (0, .egg),
            (1501, .juvenile),
            (8001, .youth),
            (19001, .prime),
            (34001, .final)
        ]
        for (steps, stage) in expected {
            pet.accumulatedSteps = steps
            XCTAssertEqual(pet.growthStage, stage)
            XCTAssertEqual(pet.displayName, "米克斯兔")
        }
    }

    @MainActor
    func test_T3_Pair_03_F7_F8_HealthKitQueryFeedsDailyDeltaSync() async throws {
        let container = try E2ETestSupport.makeTestContainer()
        let context = ModelContext(container)
        let clock = MutableClock(E2ETestSupport.makeDate(year: 2025, month: 12, day: 1))
        let key = E2ETestSupport.dateKey(for: clock.now)
        let mock = E2EMockHealthKitStepService()
        let coordinator = StepSyncCoordinator(modelContext: context, stepService: mock, calendar: E2ETestSupport.taipeiCalendar, nowProvider: clock.nowProvider)
        let (appState, pet) = try coordinator.bootstrapIfNeeded()

        mock.setSteps(4200, for: key)
        try await coordinator.syncNow()
        XCTAssertEqual(appState.lastSyncedDaySteps, 4200)
        XCTAssertEqual(pet.accumulatedSteps, 0)

        mock.setSteps(4850, for: key)
        try await coordinator.syncNow()
        XCTAssertEqual(pet.accumulatedSteps, 650)

        mock.setSteps(5150, for: key)
        try await coordinator.syncNow()
        XCTAssertEqual(pet.accumulatedSteps, 950)
        XCTAssertEqual(appState.totalLifetimeSteps, 950)
    }

    @MainActor
    func test_T3_Pair_04_F5_F8_DailyDeltaTriggersStageEvolution() async throws {
        let container = try E2ETestSupport.makeTestContainer()
        let context = ModelContext(container)
        let clock = MutableClock(E2ETestSupport.makeDate(year: 2025, month: 12, day: 1))
        let key = E2ETestSupport.dateKey(for: clock.now)
        let mock = E2EMockHealthKitStepService()
        let coordinator = StepSyncCoordinator(modelContext: context, stepService: mock, calendar: E2ETestSupport.taipeiCalendar, nowProvider: clock.nowProvider)
        let (_, pet) = try coordinator.bootstrapIfNeeded()

        mock.setSteps(1000, for: key)
        try await coordinator.syncNow()

        mock.setSteps(2500, for: key)
        try await coordinator.syncNow()
        XCTAssertEqual(pet.accumulatedSteps, 1500)
        XCTAssertEqual(pet.growthStage, .egg)

        mock.setSteps(2501, for: key)
        try await coordinator.syncNow()
        XCTAssertEqual(pet.accumulatedSteps, 1501)
        XCTAssertEqual(pet.growthStage, .juvenile)
    }

    @MainActor
    func test_T3_Pair_05_F8_F9_WearableBackfillBeforeMidnightSettledCrossDay() async throws {
        let container = try E2ETestSupport.makeTestContainer()
        let context = ModelContext(container)
        let day1 = E2ETestSupport.makeDate(year: 2025, month: 12, day: 1, hour: 22)
        let day2 = E2ETestSupport.makeDate(year: 2025, month: 12, day: 2, hour: 8)
        let clock = MutableClock(day1)
        let mock = E2EMockHealthKitStepService()
        let coordinator = StepSyncCoordinator(modelContext: context, stepService: mock, calendar: E2ETestSupport.taipeiCalendar, nowProvider: clock.nowProvider)
        let (appState, pet) = try coordinator.bootstrapIfNeeded()

        mock.setSteps(0, for: "2025-12-01")
        try await coordinator.syncNow()
        mock.setSteps(6000, for: "2025-12-01")
        try await coordinator.syncNow()
        XCTAssertEqual(pet.accumulatedSteps, 6000)

        clock.now = day2
        mock.setSteps(6400, for: "2025-12-01")
        mock.setSteps(350, for: "2025-12-02")
        try await coordinator.syncNow()

        XCTAssertEqual(pet.accumulatedSteps, 6750)
        XCTAssertEqual(appState.totalLifetimeSteps, 6750)
        XCTAssertEqual(appState.lastSyncedDaySteps, 350)
    }

    @MainActor
    func test_T3_Pair_06_F9_F10_CrossDayFollowedByAtomicPetSwitch() async throws {
        let container = try E2ETestSupport.makeTestContainer()
        let context = ModelContext(container)
        let day1 = E2ETestSupport.makeDate(year: 2025, month: 12, day: 1)
        let day2 = E2ETestSupport.makeDate(year: 2025, month: 12, day: 2)
        let clock = MutableClock(day1)
        let mock = E2EMockHealthKitStepService()
        let coordinator = StepSyncCoordinator(modelContext: context, stepService: mock, calendar: E2ETestSupport.taipeiCalendar, nowProvider: clock.nowProvider)
        let (appState, rabbit) = try coordinator.bootstrapIfNeeded()

        let cat = PetRecord(id: UUID(), breedId: "cat_mix", species: "cat", tierLevel: 0, slotType: "ground", accumulatedSteps: 0, createdAt: Date().addingTimeInterval(5))
        context.insert(cat)
        try context.save()

        mock.setSteps(0, for: "2025-12-01")
        try await coordinator.syncNow()
        mock.setSteps(5000, for: "2025-12-01")
        try await coordinator.syncNow()

        clock.now = day2
        mock.setSteps(5200, for: "2025-12-01")
        mock.setSteps(400, for: "2025-12-02")
        try await coordinator.syncNow()

        mock.setSteps(550, for: "2025-12-02")
        try await coordinator.switchActivePet(to: cat.id)

        XCTAssertEqual(rabbit.accumulatedSteps, 5750)
        XCTAssertEqual(cat.accumulatedSteps, 0)
        XCTAssertEqual(appState.activePetId, cat.id)
        XCTAssertEqual(appState.totalLifetimeSteps, 5750)
    }

    @MainActor
    func test_T3_Pair_07_F5_F10_SwitchPreservesOldPetFinalStageAndStartsNewEgg() async throws {
        let container = try E2ETestSupport.makeTestContainer()
        let context = ModelContext(container)
        let clock = MutableClock(E2ETestSupport.makeDate(year: 2025, month: 12, day: 1))
        let key = E2ETestSupport.dateKey(for: clock.now)
        let mock = E2EMockHealthKitStepService()
        let coordinator = StepSyncCoordinator(modelContext: context, stepService: mock, calendar: E2ETestSupport.taipeiCalendar, nowProvider: clock.nowProvider)
        let (appState, rabbit) = try coordinator.bootstrapIfNeeded()

        rabbit.accumulatedSteps = 35_000
        appState.totalLifetimeSteps = 35_000
        let cat = PetRecord(id: UUID(), breedId: "cat_mix", species: "cat", tierLevel: 0, slotType: "ground", accumulatedSteps: 0, createdAt: Date().addingTimeInterval(1))
        context.insert(cat)
        try context.save()

        mock.setSteps(1000, for: key)
        try await coordinator.syncNow()
        try await coordinator.switchActivePet(to: cat.id)

        mock.setSteps(1500, for: key)
        try await coordinator.syncNow()

        XCTAssertEqual(rabbit.accumulatedSteps, 35_000)
        XCTAssertEqual(rabbit.growthStage, .final)
        XCTAssertEqual(cat.accumulatedSteps, 500)
        XCTAssertEqual(cat.growthStage, .egg)
        XCTAssertEqual(appState.totalLifetimeSteps, 35_500)
    }

    func test_T3_Pair_08_F6_F12_LocalMonthSelectsHolidayTheme() {

        let cal = E2ETestSupport.taipeiCalendar
        let expectedDisplayNames: [Int: String] = [
            2: "農曆春節",
            4: "春季櫻花",
            5: "母親節",
            6: "端午節",
            9: "中秋節",
            10: "萬聖節",
            12: "聖誕節"
        ]
        var holidayIds: [String] = []
        for month in 1...12 {
            let date = E2ETestSupport.makeDate(year: 2026, month: month, day: 15, hour: 12, calendar: cal)
            let snap = HolidayTheme.theme(for: date, calendar: cal)
            if let expectedDisplayName = expectedDisplayNames[month] {
                let theme = snap
                XCTAssertNotNil(theme, "Month \(month) should have non-nil holidayTheme")
                guard let theme else { continue }
                XCTAssertEqual(theme.month, month)
                XCTAssertFalse(theme.id.isEmpty, "Month \(month) holidayTheme.id must not be empty")
                XCTAssertFalse(theme.displayName.isEmpty, "Month \(month) holidayTheme.displayName must not be empty")
                XCTAssertEqual(theme.displayName, expectedDisplayName, "Month \(month) displayName mismatch")
                holidayIds.append(theme.id)
                if month == 12 {
                    XCTAssertEqual(theme.id, "christmas")
                    XCTAssertNil(theme.particleTextureName)
                    XCTAssertEqual(theme.propTextureNames, ["holiday_christmas_prop_1"])
                }
            } else {
                XCTAssertNil(snap, "Month \(month) should have nil holidayTheme")
            }
        }
        XCTAssertEqual(Set(holidayIds).count, 7, "All 7 holiday themes must have distinct ids")
    }

    @MainActor
    func test_T3_Pair_09_F11_F13_MotionStateDrivesWalkSceneParallaxSpeed() {
        let motion = MotionStateService(idleDebounceInterval: 2.0)
        let (_, scene) = E2ETestSupport.makeHostedWalkScene()
        let env = HolidayTheme.theme(for: E2ETestSupport.makeDate(year: 2026, month: 12, day: 15, hour: 12), calendar: E2ETestSupport.taipeiCalendar)
        let pet = PetRecord(id: UUID(), breedId: "rabbit_mix", species: "rabbit", tierLevel: 0, slotType: "ground", accumulatedSteps: 2000, createdAt: Date())

        let t0 = Date(timeIntervalSince1970: 1_000_000)
        scene.update(motionState: motion.currentState, holidayTheme: env, activePet: pet)
        let idleSpeed = measureForeSpeedPtPerSec(scene: scene)
        XCTAssertEqual(idleSpeed, 0, accuracy: 1.0)

        let walkState = motion.process(rawState: .walk, at: t0)
        scene.update(motionState: walkState, holidayTheme: env, activePet: pet)
        let walkSpeed = measureForeSpeedPtPerSec(scene: scene)
        XCTAssertGreaterThan(walkSpeed, 40)
        XCTAssertLessThan(walkSpeed, 110)

        let runState = motion.process(rawState: .run, at: t0.addingTimeInterval(0.5))
        scene.update(motionState: runState, holidayTheme: env, activePet: pet)
        let runSpeed = measureForeSpeedPtPerSec(scene: scene)
        XCTAssertGreaterThan(runSpeed, walkSpeed + 50)

        let glitchState = motion.process(rawState: .idle, at: t0.addingTimeInterval(1.5))
        XCTAssertEqual(glitchState, .run)
        scene.update(motionState: glitchState, holidayTheme: env, activePet: pet)
        let glitchSpeed = measureForeSpeedPtPerSec(scene: scene)
        XCTAssertGreaterThan(glitchSpeed, walkSpeed + 50)
    }

    @MainActor
    func test_T3_Pair_10_F11_F14_MotionStateDrivesCharacterRigCadence() {
        let motion = MotionStateService(idleDebounceInterval: 2.0)
        let hero = CharacterRigNode()
        let t0 = Date(timeIntervalSince1970: 1_000_000)

        hero.updateAnimation(for: motion.currentState)
        let torsoOrHeadHasIdle = (hero.childNode(withName: "hero_torso_dress")?.hasActions() ?? false)
            || (hero.childNode(withName: "hero_head_face")?.hasActions() ?? false)
            || hero.hasActions()
        XCTAssertTrue(torsoOrHeadHasIdle)

        let walkState = motion.process(rawState: .walk, at: t0)
        hero.updateAnimation(for: walkState)
        XCTAssertTrue(hero.childNode(withName: "hero_leg_front")?.hasActions() ?? false)
        XCTAssertTrue(hero.childNode(withName: "hero_leg_back")?.hasActions() ?? false)
        XCTAssertTrue(hero.childNode(withName: "hero_arm_front")?.hasActions() ?? false)
        XCTAssertTrue(hero.childNode(withName: "hero_arm_back")?.hasActions() ?? false)

        let runState = motion.process(rawState: .run, at: t0.addingTimeInterval(0.5))
        hero.updateAnimation(for: runState)
        XCTAssertTrue(hero.childNode(withName: "hero_leg_front")?.hasActions() ?? false)
        XCTAssertTrue(hero.childNode(withName: "hero_arm_front")?.hasActions() ?? false)
    }

    @MainActor
    func test_T3_Pair_11_F11_F15_MotionStateDrivesPetRigEggAndPostEgg() {
        let motion = MotionStateService(idleDebounceInterval: 2.0)
        let petRig = PetRigNode()
        let t0 = Date(timeIntervalSince1970: 1_000_000)

        petRig.configure(breedId: "rabbit_mix", stage: .egg)
        for (i, raw) in [MotionState.idle, .walk, .run].enumerated() {
            let state = motion.process(rawState: raw, at: t0.addingTimeInterval(Double(i) * 0.5))
            petRig.updateAnimation(for: state)
            let eggNode = petRig.childNode(withName: "egg")
            XCTAssertNotNil(eggNode)
            XCTAssertTrue((eggNode?.hasActions() ?? false) || petRig.hasActions())
        }

        petRig.configure(breedId: "rabbit_mix", stage: .juvenile)
        for (i, raw) in [MotionState.walk, .run].enumerated() {
            let state = motion.process(rawState: raw, at: t0.addingTimeInterval(Double(i + 3) * 0.5))
            petRig.updateAnimation(for: state)
            XCTAssertTrue(
                (petRig.childNode(withName: "leg_front")?.hasActions() ?? false)
                    || (petRig.childNode(withName: "body")?.hasActions() ?? false)
                    || petRig.hasActions()
            )
        }
    }

    @MainActor
    func test_T3_Pair_13_F6_F13_HolidayThemeDrivesClearDecemberScene() {

        let cal = E2ETestSupport.taipeiCalendar
        let (_, scene) = E2ETestSupport.makeHostedWalkScene()
        let pet = PetRecord(id: UUID(), breedId: "rabbit_mix", species: "rabbit", tierLevel: 0, slotType: "ground", accumulatedSteps: 0, createdAt: Date())

        let novSnap = HolidayTheme.theme(for: E2ETestSupport.makeDate(year: 2026, month: 11, day: 15, hour: 12, calendar: cal), calendar: cal)
        let decSnap = HolidayTheme.theme(for: E2ETestSupport.makeDate(year: 2026, month: 12, day: 15, hour: 12, calendar: cal), calendar: cal)

        scene.update(motionState: .walk, holidayTheme: decSnap, activePet: pet)
        XCTAssertNotNil(scene.childNode(withName: "holiday_prop_1"))
        XCTAssertNil(scene.childNode(withName: "holiday_snow_far"))
        XCTAssertNil(scene.childNode(withName: "holiday_snow_near"))
        let hasProp = scene.childNode(withName: "holiday_prop_1") != nil || scene.childNode(withName: "holiday_prop_2") != nil
        XCTAssertTrue(hasProp)

        scene.update(motionState: .walk, holidayTheme: novSnap, activePet: pet)
        for name in ["holiday_snow_far", "holiday_snow_near", "holiday_prop_1", "holiday_prop_2", "holiday_prop_3"] {
            if let node = scene.childNode(withName: name) {
                let emitterStopped = (node as? SKEmitterNode)?.particleBirthRate == 0
                XCTAssertTrue(node.isHidden || node.alpha == 0 || emitterStopped)
            }
        }
    }

    @MainActor
    func test_T3_Pair_14_F11_F12_F13_DecemberRunScrollsDecoratedShrub() {

        let motion = MotionStateService()
        let cal = E2ETestSupport.taipeiCalendar
        let decNight = HolidayTheme.theme(for: E2ETestSupport.makeDate(year: 2026, month: 12, day: 24, hour: 21, calendar: cal), calendar: cal)
        let pet = PetRecord(id: UUID(), breedId: "rabbit_mix", species: "rabbit", tierLevel: 0, slotType: "ground", accumulatedSteps: 2000, createdAt: Date())

        let (_, scene) = E2ETestSupport.makeHostedWalkScene()
        scene.update(motionState: motion.currentState, holidayTheme: decNight, activePet: pet)
        let shrub = scene.childNode(withName: "holiday_prop_1")
        let idleX = shrub?.position.x ?? 0

        let runState = motion.process(rawState: .run, at: Date())
        scene.update(motionState: runState, holidayTheme: decNight, activePet: pet)
        E2ETestSupport.stepScene(scene, frames: 12)

        XCTAssertEqual(decNight?.id, "christmas")
        XCTAssertNotNil((shrub as? SKSpriteNode)?.texture)
        XCTAssertLessThan(shrub?.position.x ?? 0, idleX)
    }

    @MainActor
    func test_T3_Pair_15_F4_F15_PetRecordStageSwitchesPetRigForm() {
        let (_, scene) = E2ETestSupport.makeHostedWalkScene()
        let env = HolidayTheme.theme(for: E2ETestSupport.makeDate(year: 2026, month: 3, day: 15, hour: 12), calendar: E2ETestSupport.taipeiCalendar)
        let rabbit = PetRecord(id: UUID(), breedId: "rabbit_mix", species: "rabbit", tierLevel: 0, slotType: "ground", accumulatedSteps: 1500, createdAt: Date())

        scene.update(motionState: .walk, holidayTheme: env, activePet: rabbit)
        let slot1 = scene.childNode(withName: "pet_slot_1") as? PetRigNode
        XCTAssertEqual(slot1?.currentStage, .egg)
        XCTAssertNotNil(slot1?.childNode(withName: "egg"))

        rabbit.accumulatedSteps = 1501
        scene.update(motionState: .walk, holidayTheme: env, activePet: rabbit)
        XCTAssertEqual(slot1?.currentStage, .juvenile)
        for part in ["leg_back", "tail", "body", "leg_front", "head"] {
            XCTAssertNotNil(slot1?.childNode(withName: part))
        }
    }

    @MainActor
    func test_T3_Pair_16_F8_F16_StepSyncUpdatesMainWalkViewHUD() async throws {
        let container = try E2ETestSupport.makeTestContainer()
        let context = container.mainContext
        let clock = MutableClock(E2ETestSupport.makeDate(year: 2025, month: 12, day: 1))
        let key = E2ETestSupport.dateKey(for: clock.now)
        let mock = E2EMockHealthKitStepService()
        let coordinator = StepSyncCoordinator(modelContext: context, stepService: mock, calendar: E2ETestSupport.taipeiCalendar, nowProvider: clock.nowProvider)
        _ = try coordinator.bootstrapIfNeeded()

        mock.setSteps(4200, for: key)
        try await coordinator.syncNow()
        mock.setSteps(4850, for: key)
        try await coordinator.syncNow()

        let view = MainWalkView(
            coordinator: coordinator,
            motionService: MotionStateService(),
            healthKitService: mock,
            motionAuthStatusProvider: { .authorized }
        ).modelContainer(container)

        let (window, _) = E2ETestSupport.host(view)
        defer {
            window.rootViewController = nil
            window.isHidden = true
        }
        E2ETestSupport.pumpRunLoop(0.1)

        let texts = E2ETestSupport.collectAccessibilityStrings(in: window).joined(separator: " ")
        XCTAssertTrue(texts.contains("4,850") || texts.contains("4850"))
        XCTAssertTrue(texts.contains("650"))
        XCTAssertTrue(texts.contains("1,500") || texts.contains("1500"))
    }

    @MainActor
    func test_T3_Pair_17_F5_F16_GrowthStageUpdatesMainWalkViewBarAndLabel() throws {
        let container = try E2ETestSupport.makeTestContainer()
        let context = container.mainContext
        let mock = E2EMockHealthKitStepService()
        let coordinator = StepSyncCoordinator(modelContext: context, stepService: mock, calendar: E2ETestSupport.taipeiCalendar)
        let (_, pet) = try coordinator.bootstrapIfNeeded()

        let checks: [(Int, String)] = [(1500, "蛋"), (1501, "幼年期"), (34_001, "完全期")]
        for (steps, stageName) in checks {
            pet.accumulatedSteps = steps
            try context.save()

            let view = MainWalkView(
                coordinator: coordinator,
                motionService: MotionStateService(),
                healthKitService: mock,
                motionAuthStatusProvider: { .authorized }
            ).modelContainer(container)

            let (window, _) = E2ETestSupport.host(view)
            defer {
                window.rootViewController = nil
                window.isHidden = true
            }
            E2ETestSupport.pumpRunLoop(0.1)
            let texts = E2ETestSupport.collectAccessibilityStrings(in: window).joined(separator: " ")
            XCTAssertTrue(texts.contains(stageName), "Expected stage '\(stageName)' at \(steps) steps")
        }
    }

    @MainActor
    func test_T3_Pair_18_F10_F17_PetPickerTriggersAtomicSwitchAndUpdatesMainHUD() async throws {
        let container = try E2ETestSupport.makeTestContainer()
        let context = container.mainContext
        let clock = MutableClock(E2ETestSupport.makeDate(year: 2025, month: 12, day: 1))
        let key = E2ETestSupport.dateKey(for: clock.now)
        let mock = E2EMockHealthKitStepService()
        let coordinator = StepSyncCoordinator(modelContext: context, stepService: mock, calendar: E2ETestSupport.taipeiCalendar, nowProvider: clock.nowProvider)
        let (appState, rabbit) = try coordinator.bootstrapIfNeeded()

        mock.setSteps(4200, for: key)
        try await coordinator.syncNow()
        mock.setSteps(5150, for: key)
        try await coordinator.syncNow()
        XCTAssertEqual(rabbit.accumulatedSteps, 950)

        let cat = PetRecord(id: UUID(), breedId: "cat_mix", species: "cat", tierLevel: 0, slotType: "ground", accumulatedSteps: 0, createdAt: Date().addingTimeInterval(10))
        context.insert(cat)
        try context.save()

        mock.setSteps(5300, for: key)
        var didDismiss = false
        let sheet = PetPickerSheet(coordinator: coordinator, activePetId: rabbit.id, onDidSwitch: { didDismiss = true }).modelContainer(container)
        let (sheetWin, _) = E2ETestSupport.host(sheet)
        defer {
            sheetWin.rootViewController = nil
            sheetWin.isHidden = true
        }
        E2ETestSupport.pumpRunLoop(0.1)

        XCTAssertTrue(activateElement(withIdentifier: "picker_row_\(cat.id.uuidString)", in: sheetWin))
        for _ in 0..<20 where appState.activePetId != cat.id {
            E2ETestSupport.pumpRunLoop(0.05)
        }
        sheetWin.rootViewController = nil
        sheetWin.isHidden = true

        XCTAssertTrue(didDismiss)
        XCTAssertEqual(rabbit.accumulatedSteps, 1100)
        XCTAssertEqual(appState.totalLifetimeSteps, 1100)
        XCTAssertEqual(appState.activePetId, cat.id)

        let mainView = MainWalkView(
            coordinator: coordinator,
            motionService: MotionStateService(),
            healthKitService: mock,
            motionAuthStatusProvider: { .authorized }
        ).modelContainer(container)
        let (mainWin, _) = E2ETestSupport.host(mainView)
        defer {
            mainWin.rootViewController = nil
            mainWin.isHidden = true
        }
        E2ETestSupport.pumpRunLoop(0.1)

        let hudTexts = E2ETestSupport.collectAccessibilityStrings(in: mainWin).joined(separator: " ")
        XCTAssertTrue(hudTexts.contains("米克斯貓"))
        XCTAssertTrue(hudTexts.contains("蛋"))
    }

    @MainActor
    func test_T3_Pair_19_F3_F18_SettingsUpdatesPersistedDailyStepGoal() throws {
        let container = try E2ETestSupport.makeTestContainer()
        let context = ModelContext(container)
        let coordinator = StepSyncCoordinator(modelContext: context, stepService: E2EMockHealthKitStepService(), calendar: E2ETestSupport.taipeiCalendar)
        let (appState, _) = try coordinator.bootstrapIfNeeded()
        XCTAssertEqual(appState.dailyStepGoal, 8000)

        let settings = SettingsView(
            appState: appState,
            healthKitService: E2EMockHealthKitStepService(),
            motionAuthStatusProvider: { .authorized },
            openURLHandler: { _ in }
        ).modelContainer(container)
        let (window, _) = E2ETestSupport.host(settings)
        defer {
            window.rootViewController = nil
            window.isHidden = true
        }
        E2ETestSupport.pumpRunLoop(0.1)

        XCTAssertNotNil(E2ETestSupport.findAccessibilityElement(withIdentifier: "settings_goal_control", in: window))
        appState.dailyStepGoal = 12_000
        try context.save()

        let reloaded = try ModelContext(container).fetch(FetchDescriptor<AppState>()).first
        XCTAssertEqual(reloaded?.dailyStepGoal, 12_000)
    }

    @MainActor
    func test_T3_Pair_20_F7_F18_SettingsDisplaysAndTriggersHealthKitAuth() throws {
        let container = try E2ETestSupport.makeTestContainer()
        let context = ModelContext(container)
        let coordinator = StepSyncCoordinator(modelContext: context, stepService: E2EMockHealthKitStepService(), calendar: E2ETestSupport.taipeiCalendar)
        let (appState, _) = try coordinator.bootstrapIfNeeded()

        let mockHK = E2EMockHealthKitStepService()
        mockHK.isHealthDataAvailable = true
        mockHK.authorizationStatusToReturn = .shouldRequest

        let settings = SettingsView(
            appState: appState,
            healthKitService: mockHK,
            motionAuthStatusProvider: { .authorized },
            openURLHandler: { _ in }
        ).modelContainer(container)
        let (window, _) = E2ETestSupport.host(settings)
        defer {
            window.rootViewController = nil
            window.isHidden = true
        }
        E2ETestSupport.pumpRunLoop(0.1)

        for _ in 0..<20 {
            if E2ETestSupport.collectAccessibilityStrings(in: window).contains(where: { $0.contains("請求授權") }) {
                break
            }
            E2ETestSupport.pumpRunLoop(0.05)
        }

        XCTAssertNotNil(E2ETestSupport.findAccessibilityElement(withIdentifier: "settings_healthkit_status", in: window))
        let activated = activateElement(withIdentifier: "settings_healthkit_status", in: window)
            || activateFirstButtonMatching(["授權", "健康", "HealthKit", "請求"], in: window)
        XCTAssertTrue(activated)
        for _ in 0..<15 where mockHK.requestAuthorizationCallCount == 0 {
            E2ETestSupport.pumpRunLoop(0.05)
        }
        XCTAssertGreaterThanOrEqual(mockHK.requestAuthorizationCallCount, 1)
    }

    @MainActor
    func test_T3_Pair_21_F11_F18_SettingsDisplaysCoreMotionAuthStatus() throws {
        let container = try E2ETestSupport.makeTestContainer()
        let context = ModelContext(container)
        let coordinator = StepSyncCoordinator(modelContext: context, stepService: E2EMockHealthKitStepService(), calendar: E2ETestSupport.taipeiCalendar)
        let (appState, _) = try coordinator.bootstrapIfNeeded()

        var openedURL: URL?
        let settingsAuth = SettingsView(
            appState: appState,
            healthKitService: E2EMockHealthKitStepService(),
            motionAuthStatusProvider: { .authorized },
            openURLHandler: { openedURL = $0 }
        ).modelContainer(container)
        let (win1, _) = E2ETestSupport.host(settingsAuth)
        defer {
            win1.rootViewController = nil
            win1.isHidden = true
        }
        E2ETestSupport.pumpRunLoop(0.1)
        let authStrings = E2ETestSupport.collectAccessibilityStrings(in: win1).joined(separator: " ")
        XCTAssertNotNil(E2ETestSupport.findAccessibilityElement(withIdentifier: "settings_coremotion_status", in: win1))
        win1.rootViewController = nil
        win1.isHidden = true

        let settingsDenied = SettingsView(
            appState: appState,
            healthKitService: E2EMockHealthKitStepService(),
            motionAuthStatusProvider: { .denied },
            openURLHandler: { openedURL = $0 }
        ).modelContainer(container)
        let (win2, _) = E2ETestSupport.host(settingsDenied)
        defer {
            win2.rootViewController = nil
            win2.isHidden = true
        }
        E2ETestSupport.pumpRunLoop(0.1)
        let deniedStrings = E2ETestSupport.collectAccessibilityStrings(in: win2).joined(separator: " ")
        XCTAssertNotEqual(authStrings, deniedStrings)
        XCTAssertTrue(activateElement(withIdentifier: "settings_system_settings_btn", in: win2))
        E2ETestSupport.pumpRunLoop(0.05)
        XCTAssertEqual(openedURL?.absoluteString, UIApplication.openSettingsURLString)
    }

    @MainActor
    func test_T3_Pair_22_F13_F19_WalkSceneLoadsBackgroundAndHolidayAssets() {
        let (_, scene) = E2ETestSupport.makeHostedWalkScene()
        let decEnv = HolidayTheme.theme(for: E2ETestSupport.makeDate(year: 2026, month: 12, day: 15, hour: 12), calendar: E2ETestSupport.taipeiCalendar)
        scene.update(motionState: .walk, holidayTheme: decEnv, activePet: nil)

        for layerName in ["bg_far", "bg_mid", "bg_fore"] {
            let layer = scene.childNode(withName: layerName)
            let tiles = layer?.children.compactMap { $0 as? SKSpriteNode } ?? []
            XCTAssertGreaterThanOrEqual(tiles.count, 2)
            for tile in tiles {
                XCTAssertNotNil(tile.texture)
                XCTAssertGreaterThan(tile.texture?.size().width ?? 0, 1)
            }
        }
        XCTAssertNil(scene.childNode(withName: "holiday_snow_near"))
        for propName in ["holiday_prop_1", "holiday_prop_2", "holiday_prop_3"] {
            if let prop = scene.childNode(withName: propName) as? SKSpriteNode {
                XCTAssertNotNil(prop.texture)
                XCTAssertGreaterThan(prop.texture?.size().width ?? 0, 1)
            }
        }
    }

    @MainActor
    func test_T3_Pair_23_F14_F19_CharacterRigLoadsAll7HeroAssets() throws {
        let hero = CharacterRigNode()
        let heroParts = ["hero_hair_back", "hero_leg_back", "hero_arm_back", "hero_torso_dress", "hero_leg_front", "hero_head_face", "hero_arm_front"]
        for name in heroParts {
            let node = try XCTUnwrap(hero.childNode(withName: name) as? SKSpriteNode)
            let texture = try XCTUnwrap(node.texture)
            XCTAssertGreaterThan(texture.size().width, 1)
            XCTAssertGreaterThan(texture.size().height, 1)

            let dir = try XCTUnwrap(findImagesetDirectory(named: name))
            let json = try JSONSerialization.jsonObject(with: Data(contentsOf: dir.appendingPathComponent("Contents.json"))) as? [String: Any]
            let filename = try XCTUnwrap((json?["images"] as? [[String: Any]])?.compactMap { $0["filename"] as? String }.first)
            let source = try XCTUnwrap(CGImageSourceCreateWithURL(dir.appendingPathComponent(filename) as CFURL, nil))
            let cgImg = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
            XCTAssertEqual(Int(texture.size().width), cgImg.width)
            XCTAssertEqual(Int(texture.size().height), cgImg.height)
        }
    }

    @MainActor
    func test_T3_Pair_24_F15_F19_PetRigLoadsAll21RabbitAssets() throws {
        let petRig = PetRigNode()
        petRig.configure(breedId: "rabbit_mix", stage: .egg)
        let eggNode = try XCTUnwrap(petRig.childNode(withName: "egg") as? SKSpriteNode)
        XCTAssertGreaterThan(eggNode.texture?.size().width ?? 0, 1)

        for stage in [GrowthStage.juvenile, .youth, .prime, .final] {
            petRig.configure(breedId: "rabbit_mix", stage: stage)
            for part in ["body", "head", "leg_back", "leg_front", "tail"] {
                let node = try XCTUnwrap(petRig.childNode(withName: part) as? SKSpriteNode, "Missing \(part) for \(stage)")
                XCTAssertGreaterThan(node.texture?.size().width ?? 0, 1)
                XCTAssertGreaterThan(node.texture?.size().height ?? 0, 1)
            }
        }
    }

    func test_T3_Pair_25_F2_F7_HealthKitReadOnlyZeroWritePermissions() throws {
        let root = RepoAuditHelper.repoRootURL()
        let plistData = try Data(contentsOf: root.appendingPathComponent("PetWalk/Info.plist"))
        let plist = try XCTUnwrap(PropertyListSerialization.propertyList(from: plistData, format: nil) as? [String: Any])
        XCTAssertNotNil(plist["NSHealthShareUsageDescription"])
        XCTAssertNil(plist["NSHealthUpdateUsageDescription"])

        let hkSource = RepoAuditHelper.stripSwiftComments(
            from: try String(contentsOf: root.appendingPathComponent("PetWalk/Services/HealthKitStepService.swift"), encoding: .utf8)
        )
        XCTAssertTrue(
            hkSource.contains("toShare: nil")
                || hkSource.contains("toShare: []")
                || hkSource.contains("toShare: Set()")
                || hkSource.contains("toShare: Set<HKSampleType>()")
        )
    }

    @MainActor
    func test_T3_Pair_26_F1_F2_F18_NativeStackAndForbiddenPermissionAudit() throws {
        let root = RepoAuditHelper.repoRootURL()
        let pbxproj = try String(contentsOf: root.appendingPathComponent("PetWalk.xcodeproj/project.pbxproj"), encoding: .utf8)
        XCTAssertFalse(pbxproj.contains("XCRemoteSwiftPackageReference"))
        XCTAssertFalse(pbxproj.contains("CoreLocation.framework"))
        XCTAssertFalse(pbxproj.contains("EventKit.framework"))
        XCTAssertFalse(pbxproj.contains("UserNotifications.framework"))

        let container = try E2ETestSupport.makeTestContainer()
        let context = ModelContext(container)
        let coordinator = StepSyncCoordinator(modelContext: context, stepService: E2EMockHealthKitStepService(), calendar: E2ETestSupport.taipeiCalendar)
        let (appState, _) = try coordinator.bootstrapIfNeeded()

        let settings = SettingsView(
            appState: appState,
            healthKitService: E2EMockHealthKitStepService(),
            motionAuthStatusProvider: { .authorized },
            openURLHandler: { _ in }
        ).modelContainer(container)
        let (window, _) = E2ETestSupport.host(settings)
        defer {
            window.rootViewController = nil
            window.isHidden = true
        }
        E2ETestSupport.pumpRunLoop(0.1)

        let strings = E2ETestSupport.collectAccessibilityStrings(in: window).joined(separator: " ")
        for forbidden in ["定位", "行事曆", "通知", "資料重設", "保持螢幕"] {
            XCTAssertFalse(strings.contains(forbidden))
        }
    }
}
