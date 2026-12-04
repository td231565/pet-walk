import XCTest
import SwiftData
import SpriteKit
import SwiftUI
import HealthKit
import CoreMotion
import UIKit
@testable import PetWalk

final class E2ETier1FeatureTests: XCTestCase {

    // MARK: - F1: Pure-Native iOS 17 App + Test Target (5 Tests)

    func test_T1_F1_appBundleTargetsIOS17OrLater() {
        let osVersion = ProcessInfo.processInfo.operatingSystemVersion
        XCTAssertGreaterThanOrEqual(osVersion.majorVersion, 17, "Runtime iOS simulator must be >= 17.0")

        if let minOS = Bundle.main.infoDictionary?["MinimumOSVersion"] as? String {
            let major = Int(minOS.split(separator: ".").first ?? "0") ?? 0
            XCTAssertGreaterThanOrEqual(major, 17, "MinimumOSVersion must be >= 17, got \(minOS)")
        }
    }

    func test_T1_F1_xcodeProjectDefinesAppAndTestTargets() throws {
        let pbxprojURL = RepoAuditHelper.repoRootURL().appendingPathComponent("PetWalk.xcodeproj/project.pbxproj")
        let pbxproj = try String(contentsOf: pbxprojURL, encoding: .utf8)

        XCTAssertTrue(pbxproj.contains("/* PetWalk */"))
        XCTAssertTrue(pbxproj.contains("/* PetWalkTests */"))
        XCTAssertTrue(pbxproj.contains("IPHONEOS_DEPLOYMENT_TARGET = 17.0;"))
        XCTAssertFalse(pbxproj.contains("XCRemoteSwiftPackageReference"))
    }

    func test_T1_F1_productionSourcesImportOnlyNativeFrameworks() throws {
        let allowed: Set<String> = [
            "SwiftUI", "SpriteKit", "SwiftData", "HealthKit",
            "CoreMotion", "Foundation", "UIKit", "Observation", "Combine"
        ]
        let importRegex = try NSRegularExpression(pattern: #"(?m)^\s*(?:@testable\s+)?import\s+([A-Za-z_][A-Za-z0-9_]*)"#)
        for fileURL in RepoAuditHelper.allProductionSwiftFiles() {
            let stripped = RepoAuditHelper.stripSwiftComments(from: try String(contentsOf: fileURL, encoding: .utf8))
            let matches = importRegex.matches(in: stripped, range: NSRange(stripped.startIndex..., in: stripped))
            for match in matches {
                guard let range = Range(match.range(at: 1), in: stripped) else { continue }
                let module = String(stripped[range])
                XCTAssertTrue(allowed.contains(module), "Unexpected import \(module) in \(fileURL.lastPathComponent)")
            }
        }
    }

    @MainActor
    func test_T1_F1_testTargetResolvesCoreModuleTypes() {
        let stage: GrowthStage = .egg
        XCTAssertEqual(stage.assetStageKey, "egg")
        XCTAssertEqual(HolidayTheme.theme(forMonth: 12)?.id, "christmas")
        let hkService = HealthKitStepService()
        XCTAssertNotNil(hkService as HealthKitStepProviding)
        let motion = MotionStateService()
        XCTAssertEqual(motion.currentState, .idle)

        XCTAssertNil(HolidayTheme.theme(for: E2ETestSupport.makeDate(year: 2026, month: 3, day: 15), calendar: E2ETestSupport.taipeiCalendar))
        let scene = WalkScene(size: CGSize(width: 390, height: 844))
        XCTAssertEqual(scene.size, CGSize(width: 390, height: 844))
    }

    @MainActor
    func test_T1_F1_inMemoryModelContainerBuildsCleanly() throws {
        let container = try E2ETestSupport.makeTestContainer()
        let context = ModelContext(container)
        let pet = PetRecord(
            id: UUID(),
            breedId: "rabbit_mix",
            species: "rabbit",
            tierLevel: 0,
            slotType: "ground",
            accumulatedSteps: 0,
            createdAt: Date()
        )
        let state = AppState(
            id: "singleton",
            dailyStepGoal: 8000,
            totalLifetimeSteps: 0,
            lastSyncedDateKey: "",
            lastSyncedDaySteps: 0,
            hasEstablishedBaseline: false,
            activePetId: pet.id
        )
        context.insert(pet)
        context.insert(state)
        try context.save()

        let fetchedStates = try context.fetch(FetchDescriptor<AppState>())
        let fetchedPets = try context.fetch(FetchDescriptor<PetRecord>())
        XCTAssertEqual(fetchedStates.count, 1)
        XCTAssertEqual(fetchedPets.count, 1)
    }

    // MARK: - F2: Minimal Permission Footprint (5 Tests)

    func test_T1_F2_infoPlistDeclaresHealthShareAndMotionDescriptions() throws {
        let plistURL = RepoAuditHelper.repoRootURL().appendingPathComponent("PetWalk/Info.plist")
        let data = try Data(contentsOf: plistURL)
        let dict = try PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any]
        let healthShare = dict?["NSHealthShareUsageDescription"] as? String
        let motion = dict?["NSMotionUsageDescription"] as? String

        XCTAssertNotNil(healthShare)
        XCTAssertNotNil(motion)
        XCTAssertFalse((healthShare ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        XCTAssertFalse((motion ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
    }

    func test_T1_F2_entitlementsEnableHealthKitCapability() throws {
        let url = RepoAuditHelper.repoRootURL().appendingPathComponent("PetWalk/PetWalk.entitlements")
        let data = try Data(contentsOf: url)
        let dict = try PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any]
        XCTAssertEqual(dict?["com.apple.developer.healthkit"] as? Bool, true)
    }

    func test_T1_F2_infoPlistContainsNoForbiddenPermissionKeys() throws {
        let plistURL = RepoAuditHelper.repoRootURL().appendingPathComponent("PetWalk/Info.plist")
        let data = try Data(contentsOf: plistURL)
        let dict = try PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any] ?? [:]
        let forbiddenPrefixes = ["NSLocation", "NSCalendars", "NSReminders", "NSContacts"]

        for key in dict.keys {
            XCTAssertNotEqual(key, "NSHealthUpdateUsageDescription")
            for prefix in forbiddenPrefixes {
                XCTAssertFalse(key.hasPrefix(prefix), "Forbidden Info.plist key prefix: \(key)")
            }
        }
    }

    func test_T1_F2_sourceCodeContainsNoForbiddenFrameworkUsages() throws {
        let forbidden = ["CoreLocation", "CLLocationManager", "EventKit", "EKEventStore", "UserNotifications", "UNUserNotificationCenter"]
        for fileURL in RepoAuditHelper.allProductionSwiftFiles() {
            let stripped = RepoAuditHelper.stripSwiftComments(from: try String(contentsOf: fileURL, encoding: .utf8))
            for token in forbidden {
                XCTAssertFalse(stripped.contains(token), "Forbidden symbol \(token) in \(fileURL.lastPathComponent)")
            }
        }
    }

    func test_T1_F2_healthKitServiceInterfaceExposesReadOnlyStepsContract() throws {
        let live: HealthKitStepProviding = HealthKitStepService()
        let mock: HealthKitStepProviding = E2EMockHealthKitStepService()
        _ = live.isHealthDataAvailable
        XCTAssertTrue(mock.isHealthDataAvailable)

        let serviceFile = RepoAuditHelper.repoRootURL().appendingPathComponent("PetWalk/Services/HealthKitStepService.swift")
        if FileManager.default.fileExists(atPath: serviceFile.path) {
            let src = RepoAuditHelper.stripSwiftComments(from: try String(contentsOf: serviceFile, encoding: .utf8))
            let forbiddenTokens = [
                "HKQuantityType.workoutType()",
                "HKCategoryType",
                "HKCorrelationType",
                "NSHealthUpdateUsageDescription",
                "save("
            ]
            for token in forbiddenTokens {
                XCTAssertFalse(src.contains(token), "HealthKitStepService must not contain write or unrelated token '\(token)'")
            }
            if src.contains("requestAuthorization") {
                XCTAssertTrue(
                    src.contains("toShare: []")
                        || src.contains("toShare: Set")
                        || src.contains("toShare: nil"),
                    "Must pass empty or nil toShare set in requestAuthorization"
                )
            }
        }
    }

    // MARK: - F3: AppState Singleton Persistence (5 Tests)

    @MainActor
    func test_T1_F3_bootstrapSeedsSingletonAppStateDefaults() throws {
        let container = try E2ETestSupport.makeTestContainer()
        let context = ModelContext(container)
        let coordinator = StepSyncCoordinator(modelContext: context, stepService: E2EMockHealthKitStepService())

        let seeded = try coordinator.bootstrapIfNeeded()
        XCTAssertEqual(seeded.appState.id, "singleton")
        XCTAssertEqual(seeded.appState.dailyStepGoal, 8000)
        XCTAssertEqual(seeded.appState.totalLifetimeSteps, 0)
        XCTAssertEqual(seeded.appState.lastSyncedDaySteps, 0)
        XCTAssertFalse(seeded.appState.hasEstablishedBaseline)
    }

    @MainActor
    func test_T1_F3_bootstrapRepeatedCallsMaintainSingleAppStateRow() throws {
        let container = try E2ETestSupport.makeTestContainer()
        let context = ModelContext(container)
        let coordinator = StepSyncCoordinator(modelContext: context, stepService: E2EMockHealthKitStepService())

        let first = try coordinator.bootstrapIfNeeded()
        let second = try coordinator.bootstrapIfNeeded()

        XCTAssertEqual(first.appState.id, "singleton")
        XCTAssertEqual(second.appState.id, "singleton")
        XCTAssertEqual(first.appState.activePetId, second.appState.activePetId)

        let rows = try context.fetch(FetchDescriptor<AppState>())
        XCTAssertEqual(rows.count, 1)
    }

    @MainActor
    func test_T1_F3_dailyStepGoalPersistsAcrossModelContextReload() throws {
        let container = try E2ETestSupport.makeTestContainer()
        let context = ModelContext(container)
        let coordinator = StepSyncCoordinator(modelContext: context, stepService: E2EMockHealthKitStepService())
        let seeded = try coordinator.bootstrapIfNeeded()

        seeded.appState.dailyStepGoal = 10_000
        try context.save()

        let reloadContext = ModelContext(container)
        let reloaded = try reloadContext.fetch(FetchDescriptor<AppState>())
        XCTAssertEqual(reloaded.first?.dailyStepGoal, 10_000)
    }

    @MainActor
    func test_T1_F3_syncAnchorsAndLifetimeStepsPersistAcrossReload() async throws {
        let container = try E2ETestSupport.makeTestContainer()
        let context = ModelContext(container)
        let clock = MutableClock(E2ETestSupport.makeDate(year: 2025, month: 12, day: 1, hour: 14))
        let mockHK = E2EMockHealthKitStepService()
        mockHK.setSteps(4000, for: "2025-12-01")

        let coordinator = StepSyncCoordinator(
            modelContext: context,
            stepService: mockHK,
            calendar: E2ETestSupport.taipeiCalendar,
            nowProvider: clock.nowProvider
        )
        _ = try coordinator.bootstrapIfNeeded()
        try await coordinator.syncNow()

        mockHK.setSteps(4500, for: "2025-12-01")
        try await coordinator.syncNow()

        let reloadContext = ModelContext(container)
        let state = try XCTUnwrap(try reloadContext.fetch(FetchDescriptor<AppState>()).first)
        XCTAssertEqual(state.totalLifetimeSteps, 500)
        XCTAssertEqual(state.lastSyncedDateKey, "2025-12-01")
        XCTAssertEqual(state.lastSyncedDaySteps, 4500)
        XCTAssertTrue(state.hasEstablishedBaseline)
    }

    @MainActor
    func test_T1_F3_activePetIdAlwaysResolvesToExistingPetRecord() throws {
        let container = try E2ETestSupport.makeTestContainer()
        let context = ModelContext(container)
        let coordinator = StepSyncCoordinator(modelContext: context, stepService: E2EMockHealthKitStepService())
        let seeded = try coordinator.bootstrapIfNeeded()

        let pets = try context.fetch(FetchDescriptor<PetRecord>())
        let matched = pets.filter { $0.id == seeded.appState.activePetId }
        XCTAssertEqual(matched.count, 1)
        XCTAssertEqual(matched.first?.breedId, "rabbit_mix")
    }

    // MARK: - F4: PetRecord Persistence & v1 Seed (5 Tests)

    @MainActor
    func test_T1_F4_bootstrapSeedsDefaultRabbitMixRecord() throws {
        let container = try E2ETestSupport.makeTestContainer()
        let context = ModelContext(container)
        let coordinator = StepSyncCoordinator(modelContext: context, stepService: E2EMockHealthKitStepService())
        _ = try coordinator.bootstrapIfNeeded()

        let pets = try context.fetch(FetchDescriptor<PetRecord>())
        XCTAssertEqual(pets.count, 1)
        let rabbit = try XCTUnwrap(pets.first)
        XCTAssertEqual(rabbit.breedId, "rabbit_mix")
        XCTAssertEqual(rabbit.species, "rabbit")
        XCTAssertEqual(rabbit.tierLevel, 0)
        XCTAssertEqual(rabbit.slotType, "ground")
        XCTAssertEqual(rabbit.accumulatedSteps, 0)
    }

    @MainActor
    func test_T1_F4_seededRabbitDerivedDisplayNameAndStage() throws {
        let container = try E2ETestSupport.makeTestContainer()
        let context = ModelContext(container)
        let coordinator = StepSyncCoordinator(modelContext: context, stepService: E2EMockHealthKitStepService())
        let seeded = try coordinator.bootstrapIfNeeded()

        XCTAssertEqual(seeded.activePet.displayName, "米克斯兔")
        XCTAssertEqual(seeded.activePet.growthStage, .egg)
        XCTAssertLessThanOrEqual(seeded.activePet.createdAt, Date())
    }

    @MainActor
    func test_T1_F4_multiplePetRecordsPersistIndependently() throws {
        let container = try E2ETestSupport.makeTestContainer()
        let context = ModelContext(container)
        let coordinator = StepSyncCoordinator(modelContext: context, stepService: E2EMockHealthKitStepService())
        _ = try coordinator.bootstrapIfNeeded()

        let cat = PetRecord(
            id: UUID(),
            breedId: "cat_mix",
            species: "cat",
            tierLevel: 0,
            slotType: "ground",
            accumulatedSteps: 2000,
            createdAt: Date().addingTimeInterval(10)
        )
        let dog = PetRecord(
            id: UUID(),
            breedId: "dog_mix",
            species: "dog",
            tierLevel: 0,
            slotType: "ground",
            accumulatedSteps: 9000,
            createdAt: Date().addingTimeInterval(20)
        )
        context.insert(cat)
        context.insert(dog)
        try context.save()

        let reloadContext = ModelContext(container)
        let fetched = try reloadContext.fetch(FetchDescriptor<PetRecord>())
        XCTAssertEqual(fetched.count, 3)
        XCTAssertEqual(Set(fetched.map(\.id)).count, 3)

        let byBreed = Dictionary(uniqueKeysWithValues: fetched.map { ($0.breedId, $0) })
        XCTAssertEqual(byBreed["rabbit_mix"]?.accumulatedSteps, 0)
        XCTAssertEqual(byBreed["cat_mix"]?.accumulatedSteps, 2000)
        XCTAssertEqual(byBreed["cat_mix"]?.growthStage, .juvenile)
        XCTAssertEqual(byBreed["dog_mix"]?.accumulatedSteps, 9000)
        XCTAssertEqual(byBreed["dog_mix"]?.growthStage, .youth)
    }

    func test_T1_F4_petRecordGrowthStageDerivesDynamicallyFromSteps() {
        let pet = PetRecord(
            id: UUID(),
            breedId: "rabbit_mix",
            species: "rabbit",
            tierLevel: 0,
            slotType: "ground",
            accumulatedSteps: 500,
            createdAt: Date()
        )
        XCTAssertEqual(pet.growthStage, .egg)
        pet.accumulatedSteps = 2000
        XCTAssertEqual(pet.growthStage, .juvenile)
        pet.accumulatedSteps = 10_000
        XCTAssertEqual(pet.growthStage, .youth)
        pet.accumulatedSteps = 20_000
        XCTAssertEqual(pet.growthStage, .prime)
        pet.accumulatedSteps = 35_000
        XCTAssertEqual(pet.growthStage, .final)
    }

    @MainActor
    func test_T1_F4_sameBreedMultipleIndividualsRemainDistinct() throws {
        let container = try E2ETestSupport.makeTestContainer()
        let context = ModelContext(container)
        let r1 = PetRecord(
            id: UUID(),
            breedId: "rabbit_mix",
            species: "rabbit",
            tierLevel: 0,
            slotType: "ground",
            accumulatedSteps: 100,
            createdAt: Date()
        )
        let r2 = PetRecord(
            id: UUID(),
            breedId: "rabbit_mix",
            species: "rabbit",
            tierLevel: 0,
            slotType: "ground",
            accumulatedSteps: 5000,
            createdAt: Date().addingTimeInterval(5)
        )
        context.insert(r1)
        context.insert(r2)
        try context.save()

        let fetched = try ModelContext(container).fetch(FetchDescriptor<PetRecord>())
        XCTAssertEqual(fetched.count, 2)
        XCTAssertNotEqual(r1.id, r2.id)
        XCTAssertEqual(Set(fetched.map(\.accumulatedSteps)), [100, 5000])
    }

    // MARK: - F5: GrowthStage Derivation (5 Tests)

    func test_T1_F5_eggStageDerivationAndProgress() {
        for steps in [0, 750, 1500] {
            let stage = GrowthStage.stage(for: steps)
            XCTAssertEqual(stage, .egg)
            XCTAssertEqual(stage.displayName, "蛋")
            XCTAssertEqual(stage.assetStageKey, "egg")
            XCTAssertEqual(stage.upperBoundSteps, 1500)
        }
        XCTAssertEqual(GrowthStage.progress(for: 0), 0.0, accuracy: 1e-6)
        XCTAssertEqual(GrowthStage.progress(for: 750), 0.5, accuracy: 1e-6)
        XCTAssertEqual(GrowthStage.progress(for: 1500), 1.0, accuracy: 1e-6)
    }

    func test_T1_F5_juvenileStageDerivationAndProgress() {
        for steps in [1501, 4750, 8000] {
            let stage = GrowthStage.stage(for: steps)
            XCTAssertEqual(stage, .juvenile)
            XCTAssertEqual(stage.displayName, "幼年期")
            XCTAssertEqual(stage.assetStageKey, "juvenile")
            XCTAssertEqual(stage.upperBoundSteps, 8000)
        }
        XCTAssertEqual(GrowthStage.progress(for: 1501), 1.0 / 6500.0, accuracy: 1e-6)
        XCTAssertEqual(GrowthStage.progress(for: 4750), 3250.0 / 6500.0, accuracy: 1e-6)
        XCTAssertEqual(GrowthStage.progress(for: 8000), 1.0, accuracy: 1e-6)
    }

    func test_T1_F5_youthStageDerivationAndProgress() {
        for steps in [8001, 13500, 19000] {
            let stage = GrowthStage.stage(for: steps)
            XCTAssertEqual(stage, .youth)
            XCTAssertEqual(stage.displayName, "青年期")
            XCTAssertEqual(stage.assetStageKey, "youth")
            XCTAssertEqual(stage.upperBoundSteps, 19000)
        }
        XCTAssertEqual(GrowthStage.progress(for: 8001), 1.0 / 11000.0, accuracy: 1e-6)
        XCTAssertEqual(GrowthStage.progress(for: 13500), 0.5, accuracy: 1e-6)
        XCTAssertEqual(GrowthStage.progress(for: 19000), 1.0, accuracy: 1e-6)
    }

    func test_T1_F5_primeStageDerivationAndProgress() {
        for steps in [19001, 26500, 34000] {
            let stage = GrowthStage.stage(for: steps)
            XCTAssertEqual(stage, .prime)
            XCTAssertEqual(stage.displayName, "壯年期")
            XCTAssertEqual(stage.assetStageKey, "prime")
            XCTAssertEqual(stage.upperBoundSteps, 34000)
        }
        XCTAssertEqual(GrowthStage.progress(for: 19001), 1.0 / 15000.0, accuracy: 1e-6)
        XCTAssertEqual(GrowthStage.progress(for: 26500), 0.5, accuracy: 1e-6)
        XCTAssertEqual(GrowthStage.progress(for: 34000), 1.0, accuracy: 1e-6)
    }

    func test_T1_F5_finalStageDerivationUncappedProgressOne() {
        for steps in [34001, 50_000, 100_000] {
            let stage = GrowthStage.stage(for: steps)
            XCTAssertEqual(stage, .final)
            XCTAssertEqual(stage.displayName, "完全期")
            XCTAssertEqual(stage.assetStageKey, "final")
            XCTAssertNil(stage.upperBoundSteps)
            XCTAssertEqual(GrowthStage.progress(for: steps), 1.0, accuracy: 1e-6)
        }
    }

    // MARK: - F6: HolidayTheme Static Month Table (5 Tests)

    func test_T1_F6_sevenHolidayMonthsReturnCorrespondingThemes() {
        let expectedDisplayNames: [Int: String] = [
            2: "農曆春節",
            4: "春季櫻花",
            5: "母親節",
            6: "端午節",
            9: "中秋節",
            10: "萬聖節",
            12: "聖誕節"
        ]
        var ids: [String] = []
        for (month, expectedDisplayName) in expectedDisplayNames {
            let theme = HolidayTheme.theme(forMonth: month)
            XCTAssertNotNil(theme, "Expected non-nil theme for month \(month)")
            guard let theme else { continue }
            XCTAssertEqual(theme.month, month)
            XCTAssertFalse(theme.id.isEmpty, "Expected non-empty id for month \(month)")
            XCTAssertFalse(theme.displayName.isEmpty, "Expected non-empty displayName for month \(month)")
            XCTAssertEqual(theme.displayName, expectedDisplayName, "Display name mismatch for month \(month)")
            ids.append(theme.id)
            if month == 12 {
                XCTAssertEqual(theme.id, "christmas")
                XCTAssertNil(theme.particleTextureName)
                XCTAssertEqual(theme.propTextureNames, ["holiday_christmas_prop_1"])
            }
        }
        XCTAssertEqual(Set(ids).count, 7, "All 7 holiday months must have distinct theme ids")
    }

    func test_T1_F6_fiveNonHolidayMonthsReturnNil() {
        for month in [1, 3, 7, 8, 11] {
            XCTAssertNil(HolidayTheme.theme(forMonth: month), "Expected nil for non-holiday month \(month)")
        }
    }

    func test_T1_F6_decemberChristmasThemeUsesLitShrubWithoutSnow() {
        let theme = HolidayTheme.theme(forMonth: 12)
        XCTAssertEqual(theme?.id, "christmas")
        XCTAssertEqual(theme?.month, 12)
        XCTAssertNil(theme?.particleTextureName)
        XCTAssertEqual(theme?.propTextureNames, ["holiday_christmas_prop_1"])
    }

    func test_T1_F6_holidayThemeLookupIsYearAndLunarIndependent() {
        let cal = E2ETestSupport.taipeiCalendar
        let decDates = [
            E2ETestSupport.makeDate(year: 2024, month: 12, day: 1, calendar: cal),
            E2ETestSupport.makeDate(year: 2025, month: 12, day: 31, calendar: cal),
            E2ETestSupport.makeDate(year: 2030, month: 12, day: 15, calendar: cal)
        ]
        let decThemes = decDates.map { HolidayTheme.theme(forMonth: cal.component(.month, from: $0)) }
        XCTAssertTrue(decThemes.allSatisfy { $0?.id == "christmas" })
        XCTAssertEqual(Set(decThemes.compactMap(\.?.id)).count, 1)

        let febDates = [
            E2ETestSupport.makeDate(year: 2025, month: 2, day: 1, calendar: cal),
            E2ETestSupport.makeDate(year: 2027, month: 2, day: 28, calendar: cal)
        ]
        let febThemes = febDates.map { HolidayTheme.theme(forMonth: cal.component(.month, from: $0)) }
        XCTAssertTrue(febThemes.allSatisfy { $0?.month == 2 && $0?.displayName == "農曆春節" })
        XCTAssertEqual(Set(febThemes.compactMap(\.?.id)).count, 1)
    }

    func test_T1_F6_holidayThemesAreEquatableAndDistinctPerMonth() {
        let dec1 = HolidayTheme.theme(forMonth: 12)
        let dec2 = HolidayTheme.theme(forMonth: 12)
        let oct = HolidayTheme.theme(forMonth: 10)
        XCTAssertEqual(dec1, dec2)
        XCTAssertNotEqual(dec1, oct)
    }

    // MARK: - F7: HealthKitStepService (5 Tests)

    func test_T1_F7_serviceConformsToHealthKitStepProviding() {
        let live: HealthKitStepProviding = HealthKitStepService()
        let mock: HealthKitStepProviding = E2EMockHealthKitStepService()
        let sendables: [any Sendable] = [live, mock]
        XCTAssertEqual(sendables.count, 2)
    }

    func test_T1_F7_mockStepServiceReturnsExactStepsPerCalendarDay() async throws {
        let cal = E2ETestSupport.taipeiCalendar
        let mock = E2EMockHealthKitStepService(calendar: cal)
        mock.setSteps(6400, for: "2025-12-01")
        mock.setSteps(350, for: "2025-12-02")

        let dec1 = E2ETestSupport.makeDate(year: 2025, month: 12, day: 1, hour: 23, minute: 50, calendar: cal)
        let dec2 = E2ETestSupport.makeDate(year: 2025, month: 12, day: 2, hour: 8, minute: 15, calendar: cal)

        let s1 = try await mock.fetchSteps(for: dec1, calendar: cal)
        let s2 = try await mock.fetchSteps(for: dec2, calendar: cal)
        XCTAssertEqual(s1, 6400)
        XCTAssertEqual(s2, 350)
    }

    @MainActor
    func test_T1_F7_coordinatorQueriesDistinctCalendarDayKeys() async throws {
        let cal = E2ETestSupport.taipeiCalendar
        let container = try E2ETestSupport.makeTestContainer()
        let context = ModelContext(container)
        let clock = MutableClock(E2ETestSupport.makeDate(year: 2025, month: 12, day: 1, hour: 18, calendar: cal))
        let mock = E2EMockHealthKitStepService(calendar: cal)
        mock.setSteps(6000, for: "2025-12-01")

        let coordinator = StepSyncCoordinator(
            modelContext: context,
            stepService: mock,
            calendar: cal,
            nowProvider: clock.nowProvider
        )
        _ = try coordinator.bootstrapIfNeeded()
        try await coordinator.syncNow()

        mock.resetHistory()
        mock.setSteps(6400, for: "2025-12-01")
        mock.setSteps(350, for: "2025-12-02")
        clock.now = E2ETestSupport.makeDate(year: 2025, month: 12, day: 2, hour: 8, calendar: cal)

        try await coordinator.syncNow()
        XCTAssertEqual(Set(mock.fetchedDateKeys), Set(["2025-12-01", "2025-12-02"]))
        XCTAssertTrue(mock.fetchedDateKeys.contains("2025-12-01"))
        XCTAssertTrue(mock.fetchedDateKeys.contains("2025-12-02"))
    }

    func test_T1_F7_deduplicatedCumulativeTotalReflectsWatchPlusPhone() async throws {
        let cal = E2ETestSupport.taipeiCalendar
        let mock = E2EMockHealthKitStepService(calendar: cal)
        let day = E2ETestSupport.makeDate(year: 2025, month: 12, day: 1, hour: 15, calendar: cal)
        mock.setSteps(4850, for: "2025-12-01")
        let initial = try await mock.fetchSteps(for: day, calendar: cal)
        XCTAssertEqual(initial, 4850)

        mock.setSteps(5150, for: "2025-12-01")
        let merged = try await mock.fetchSteps(for: day, calendar: cal)
        XCTAssertEqual(merged, 5150)
        XCTAssertEqual(mock.fetchedDateKeys.count, 2)
    }

    func test_T1_F7_requestAuthorizationSucceedsOnAvailableMock() async throws {
        let mock = E2EMockHealthKitStepService()
        mock.isHealthDataAvailable = true
        mock.authorizationError = nil

        try await mock.requestAuthorization()
        XCTAssertEqual(mock.requestAuthorizationCallCount, 1)
    }

    // MARK: - F8: StepSyncCoordinator Daily Delta Sync (5 Tests)

    @MainActor
    func test_T1_F8_firstAuthBaselineDoesNotCreditPreAuthSteps() async throws {
        let cal = E2ETestSupport.taipeiCalendar
        let container = try E2ETestSupport.makeTestContainer()
        let context = ModelContext(container)
        let clock = MutableClock(E2ETestSupport.makeDate(year: 2025, month: 12, day: 1, hour: 10, calendar: cal))
        let mock = E2EMockHealthKitStepService(calendar: cal)
        mock.setSteps(4200, for: "2025-12-01")

        let coordinator = StepSyncCoordinator(
            modelContext: context,
            stepService: mock,
            calendar: cal,
            nowProvider: clock.nowProvider
        )
        let seeded = try coordinator.bootstrapIfNeeded()
        try await coordinator.syncNow()

        XCTAssertTrue(seeded.appState.hasEstablishedBaseline)
        XCTAssertEqual(seeded.appState.lastSyncedDateKey, "2025-12-01")
        XCTAssertEqual(seeded.appState.lastSyncedDaySteps, 4200)
        XCTAssertEqual(seeded.activePet.accumulatedSteps, 0)
        XCTAssertEqual(seeded.appState.totalLifetimeSteps, 0)
    }

    @MainActor
    func test_T1_F8_sameDayPositiveDeltaCreditsActivePetAndLifetime() async throws {
        let cal = E2ETestSupport.taipeiCalendar
        let container = try E2ETestSupport.makeTestContainer()
        let context = ModelContext(container)
        let clock = MutableClock(E2ETestSupport.makeDate(year: 2025, month: 12, day: 1, hour: 10, calendar: cal))
        let mock = E2EMockHealthKitStepService(calendar: cal)
        mock.setSteps(4200, for: "2025-12-01")

        let coordinator = StepSyncCoordinator(
            modelContext: context,
            stepService: mock,
            calendar: cal,
            nowProvider: clock.nowProvider
        )
        let seeded = try coordinator.bootstrapIfNeeded()
        try await coordinator.syncNow()

        mock.setSteps(4850, for: "2025-12-01")
        try await coordinator.syncNow()

        XCTAssertEqual(seeded.activePet.accumulatedSteps, 650)
        XCTAssertEqual(seeded.appState.totalLifetimeSteps, 650)
        XCTAssertEqual(seeded.appState.lastSyncedDaySteps, 4850)
    }

    @MainActor
    func test_T1_F8_wearableDelayedBackfillCreditsDeltaAccurately() async throws {
        let cal = E2ETestSupport.taipeiCalendar
        let container = try E2ETestSupport.makeTestContainer()
        let context = ModelContext(container)
        let clock = MutableClock(E2ETestSupport.makeDate(year: 2025, month: 12, day: 1, hour: 10, calendar: cal))
        let mock = E2EMockHealthKitStepService(calendar: cal)
        mock.setSteps(4200, for: "2025-12-01")

        let coordinator = StepSyncCoordinator(
            modelContext: context,
            stepService: mock,
            calendar: cal,
            nowProvider: clock.nowProvider
        )
        let seeded = try coordinator.bootstrapIfNeeded()
        try await coordinator.syncNow()

        mock.setSteps(4850, for: "2025-12-01")
        try await coordinator.syncNow()

        mock.setSteps(5150, for: "2025-12-01")
        try await coordinator.syncNow()

        XCTAssertEqual(seeded.activePet.accumulatedSteps, 950)
        XCTAssertEqual(seeded.appState.totalLifetimeSteps, 950)
        XCTAssertEqual(seeded.appState.lastSyncedDaySteps, 5150)
    }

    @MainActor
    func test_T1_F8_multipleSameDaySyncsSumExactTotalDelta() async throws {
        let cal = E2ETestSupport.taipeiCalendar
        let container = try E2ETestSupport.makeTestContainer()
        let context = ModelContext(container)
        let clock = MutableClock(E2ETestSupport.makeDate(year: 2025, month: 12, day: 1, hour: 9, calendar: cal))
        let mock = E2EMockHealthKitStepService(calendar: cal)
        mock.setSteps(1000, for: "2025-12-01")

        let coordinator = StepSyncCoordinator(
            modelContext: context,
            stepService: mock,
            calendar: cal,
            nowProvider: clock.nowProvider
        )
        let seeded = try coordinator.bootstrapIfNeeded()
        try await coordinator.syncNow()

        for total in [1250, 1900, 2500, 3000] {
            mock.setSteps(total, for: "2025-12-01")
            try await coordinator.syncNow()
        }

        XCTAssertEqual(seeded.activePet.accumulatedSteps, 2000)
        XCTAssertEqual(seeded.appState.totalLifetimeSteps, 2000)
        XCTAssertEqual(seeded.appState.lastSyncedDaySteps, 3000)
    }

    @MainActor
    func test_T1_F8_syncUpdatesObservableDisplayAndClearsSyncFlags() async throws {
        let cal = E2ETestSupport.taipeiCalendar
        let container = try E2ETestSupport.makeTestContainer()
        let context = ModelContext(container)
        let clock = MutableClock(E2ETestSupport.makeDate(year: 2025, month: 12, day: 1, hour: 12, calendar: cal))
        let mock = E2EMockHealthKitStepService(calendar: cal)
        mock.setSteps(4200, for: "2025-12-01")

        let coordinator = StepSyncCoordinator(
            modelContext: context,
            stepService: mock,
            calendar: cal,
            nowProvider: clock.nowProvider
        )
        _ = try coordinator.bootstrapIfNeeded()
        try await coordinator.syncNow()

        mock.setSteps(4850, for: "2025-12-01")
        try await coordinator.syncNow()

        XCTAssertEqual(coordinator.todayDisplaySteps, 4850)
        XCTAssertFalse(coordinator.isSyncing)
        XCTAssertNil(coordinator.lastSyncErrorMessage)
    }

    // MARK: - F9: Cross-Day Remainder Settlement (5 Tests)

    @MainActor
    func test_T1_F9_singleCrossDaySettlesYesterdayRemainderAndToday() async throws {
        let cal = E2ETestSupport.taipeiCalendar
        let container = try E2ETestSupport.makeTestContainer()
        let context = ModelContext(container)
        let clock = MutableClock(E2ETestSupport.makeDate(year: 2025, month: 12, day: 1, hour: 14, calendar: cal))
        let mock = E2EMockHealthKitStepService(calendar: cal)
        mock.setSteps(5000, for: "2025-12-01")

        let coordinator = StepSyncCoordinator(
            modelContext: context,
            stepService: mock,
            calendar: cal,
            nowProvider: clock.nowProvider
        )
        let seeded = try coordinator.bootstrapIfNeeded()
        try await coordinator.syncNow()

        mock.setSteps(6000, for: "2025-12-01")
        try await coordinator.syncNow()
        XCTAssertEqual(seeded.activePet.accumulatedSteps, 1000)

        clock.now = E2ETestSupport.makeDate(year: 2025, month: 12, day: 2, hour: 8, calendar: cal)
        mock.setSteps(6400, for: "2025-12-01")
        mock.setSteps(350, for: "2025-12-02")
        try await coordinator.syncNow()

        XCTAssertEqual(seeded.activePet.accumulatedSteps, 1750)
        XCTAssertEqual(seeded.appState.totalLifetimeSteps, 1750)
        XCTAssertEqual(seeded.appState.lastSyncedDateKey, "2025-12-02")
        XCTAssertEqual(seeded.appState.lastSyncedDaySteps, 350)
    }

    @MainActor
    func test_T1_F9_crossDayWithZeroYesterdayRemainderCreditsTodayOnly() async throws {
        let cal = E2ETestSupport.taipeiCalendar
        let container = try E2ETestSupport.makeTestContainer()
        let context = ModelContext(container)
        let clock = MutableClock(E2ETestSupport.makeDate(year: 2025, month: 12, day: 1, hour: 14, calendar: cal))
        let mock = E2EMockHealthKitStepService(calendar: cal)
        mock.setSteps(5000, for: "2025-12-01")

        let coordinator = StepSyncCoordinator(
            modelContext: context,
            stepService: mock,
            calendar: cal,
            nowProvider: clock.nowProvider
        )
        let seeded = try coordinator.bootstrapIfNeeded()
        try await coordinator.syncNow()

        mock.setSteps(6000, for: "2025-12-01")
        try await coordinator.syncNow()

        clock.now = E2ETestSupport.makeDate(year: 2025, month: 12, day: 2, hour: 9, calendar: cal)
        mock.setSteps(500, for: "2025-12-02")
        try await coordinator.syncNow()

        XCTAssertEqual(seeded.activePet.accumulatedSteps, 1500)
        XCTAssertEqual(seeded.appState.totalLifetimeSteps, 1500)
        XCTAssertEqual(seeded.appState.lastSyncedDateKey, "2025-12-02")
        XCTAssertEqual(seeded.appState.lastSyncedDaySteps, 500)
    }

    @MainActor
    func test_T1_F9_crossDayWithZeroTodayStepsCreditsYesterdayRemainder() async throws {
        let cal = E2ETestSupport.taipeiCalendar
        let container = try E2ETestSupport.makeTestContainer()
        let context = ModelContext(container)
        let clock = MutableClock(E2ETestSupport.makeDate(year: 2025, month: 12, day: 1, hour: 14, calendar: cal))
        let mock = E2EMockHealthKitStepService(calendar: cal)
        mock.setSteps(5000, for: "2025-12-01")

        let coordinator = StepSyncCoordinator(
            modelContext: context,
            stepService: mock,
            calendar: cal,
            nowProvider: clock.nowProvider
        )
        let seeded = try coordinator.bootstrapIfNeeded()
        try await coordinator.syncNow()

        mock.setSteps(6000, for: "2025-12-01")
        try await coordinator.syncNow()

        clock.now = E2ETestSupport.makeDate(year: 2025, month: 12, day: 2, hour: 7, calendar: cal)
        mock.setSteps(6400, for: "2025-12-01")
        mock.setSteps(0, for: "2025-12-02")
        try await coordinator.syncNow()

        XCTAssertEqual(seeded.activePet.accumulatedSteps, 1400)
        XCTAssertEqual(seeded.appState.totalLifetimeSteps, 1400)
        XCTAssertEqual(seeded.appState.lastSyncedDateKey, "2025-12-02")
        XCTAssertEqual(seeded.appState.lastSyncedDaySteps, 0)
    }

    @MainActor
    func test_T1_F9_multiDayGapSettlesIntermediateDaysAtomically() async throws {
        let cal = E2ETestSupport.taipeiCalendar
        let container = try E2ETestSupport.makeTestContainer()
        let context = ModelContext(container)
        let clock = MutableClock(E2ETestSupport.makeDate(year: 2025, month: 12, day: 1, hour: 14, calendar: cal))
        let mock = E2EMockHealthKitStepService(calendar: cal)
        mock.setSteps(5000, for: "2025-12-01")

        let coordinator = StepSyncCoordinator(
            modelContext: context,
            stepService: mock,
            calendar: cal,
            nowProvider: clock.nowProvider
        )
        let seeded = try coordinator.bootstrapIfNeeded()
        try await coordinator.syncNow()

        mock.setSteps(5200, for: "2025-12-01")
        mock.setSteps(3000, for: "2025-12-02")
        mock.setSteps(400, for: "2025-12-03")
        clock.now = E2ETestSupport.makeDate(year: 2025, month: 12, day: 3, hour: 10, calendar: cal)
        try await coordinator.syncNow()

        XCTAssertEqual(seeded.activePet.accumulatedSteps, 3600)
        XCTAssertEqual(seeded.appState.totalLifetimeSteps, 3600)
        XCTAssertEqual(seeded.appState.lastSyncedDateKey, "2025-12-03")
        XCTAssertEqual(seeded.appState.lastSyncedDaySteps, 400)
    }

    @MainActor
    func test_T1_F9_crossDayRemainderTriggersStageEvolution() async throws {
        let cal = E2ETestSupport.taipeiCalendar
        let container = try E2ETestSupport.makeTestContainer()
        let context = ModelContext(container)
        let clock = MutableClock(E2ETestSupport.makeDate(year: 2025, month: 12, day: 1, hour: 10, calendar: cal))
        let mock = E2EMockHealthKitStepService(calendar: cal)
        mock.setSteps(0, for: "2025-12-01")

        let coordinator = StepSyncCoordinator(
            modelContext: context,
            stepService: mock,
            calendar: cal,
            nowProvider: clock.nowProvider
        )
        let seeded = try coordinator.bootstrapIfNeeded()
        try await coordinator.syncNow()

        mock.setSteps(1400, for: "2025-12-01")
        try await coordinator.syncNow()
        XCTAssertEqual(seeded.activePet.growthStage, .egg)

        clock.now = E2ETestSupport.makeDate(year: 2025, month: 12, day: 2, hour: 8, calendar: cal)
        mock.setSteps(1550, for: "2025-12-01")
        mock.setSteps(100, for: "2025-12-02")
        try await coordinator.syncNow()

        XCTAssertEqual(seeded.activePet.accumulatedSteps, 1650)
        XCTAssertEqual(seeded.activePet.growthStage, .juvenile)
    }

    // MARK: - F10: Atomic Pet Switching (5 Tests)

    @MainActor
    func test_T1_F10_switchSettlesPendingStepsToOldPetBeforeChangingActiveId() async throws {
        let cal = E2ETestSupport.taipeiCalendar
        let container = try E2ETestSupport.makeTestContainer()
        let context = ModelContext(container)
        let clock = MutableClock(E2ETestSupport.makeDate(year: 2025, month: 12, day: 1, hour: 12, calendar: cal))
        let mock = E2EMockHealthKitStepService(calendar: cal)
        mock.setSteps(4200, for: "2025-12-01")

        let coordinator = StepSyncCoordinator(
            modelContext: context,
            stepService: mock,
            calendar: cal,
            nowProvider: clock.nowProvider
        )
        let seeded = try coordinator.bootstrapIfNeeded()
        try await coordinator.syncNow()
        mock.setSteps(5150, for: "2025-12-01")
        try await coordinator.syncNow()
        XCTAssertEqual(seeded.activePet.accumulatedSteps, 950)

        let cat = PetRecord(
            id: UUID(),
            breedId: "cat_mix",
            species: "cat",
            tierLevel: 0,
            slotType: "ground",
            accumulatedSteps: 0,
            createdAt: Date()
        )
        context.insert(cat)
        try context.save()

        mock.setSteps(5300, for: "2025-12-01")
        try await coordinator.switchActivePet(to: cat.id)

        XCTAssertEqual(seeded.activePet.accumulatedSteps, 1100)
        XCTAssertEqual(seeded.appState.totalLifetimeSteps, 1100)
        XCTAssertEqual(seeded.appState.activePetId, cat.id)
        XCTAssertEqual(cat.accumulatedSteps, 0)
        XCTAssertEqual(seeded.appState.lastSyncedDaySteps, 5300)
    }

    @MainActor
    func test_T1_F10_stepsAfterSwitchCreditNewActivePetOnly() async throws {
        let cal = E2ETestSupport.taipeiCalendar
        let container = try E2ETestSupport.makeTestContainer()
        let context = ModelContext(container)
        let clock = MutableClock(E2ETestSupport.makeDate(year: 2025, month: 12, day: 1, hour: 12, calendar: cal))
        let mock = E2EMockHealthKitStepService(calendar: cal)
        mock.setSteps(4200, for: "2025-12-01")

        let coordinator = StepSyncCoordinator(
            modelContext: context,
            stepService: mock,
            calendar: cal,
            nowProvider: clock.nowProvider
        )
        let seeded = try coordinator.bootstrapIfNeeded()
        try await coordinator.syncNow()
        mock.setSteps(5150, for: "2025-12-01")
        try await coordinator.syncNow()

        let cat = PetRecord(
            id: UUID(),
            breedId: "cat_mix",
            species: "cat",
            tierLevel: 0,
            slotType: "ground",
            accumulatedSteps: 0,
            createdAt: Date()
        )
        context.insert(cat)
        try context.save()

        mock.setSteps(5300, for: "2025-12-01")
        try await coordinator.switchActivePet(to: cat.id)

        mock.setSteps(5500, for: "2025-12-01")
        try await coordinator.syncNow()

        XCTAssertEqual(cat.accumulatedSteps, 200)
        XCTAssertEqual(seeded.appState.totalLifetimeSteps, 1300)
        XCTAssertEqual(seeded.activePet.accumulatedSteps, 1100)
    }

    @MainActor
    func test_T1_F10_switchBackResumesOldPetFromPreservedProgress() async throws {
        let cal = E2ETestSupport.taipeiCalendar
        let container = try E2ETestSupport.makeTestContainer()
        let context = ModelContext(container)
        let clock = MutableClock(E2ETestSupport.makeDate(year: 2025, month: 12, day: 1, hour: 12, calendar: cal))
        let mock = E2EMockHealthKitStepService(calendar: cal)
        mock.setSteps(4200, for: "2025-12-01")

        let coordinator = StepSyncCoordinator(
            modelContext: context,
            stepService: mock,
            calendar: cal,
            nowProvider: clock.nowProvider
        )
        let seeded = try coordinator.bootstrapIfNeeded()
        let rabbit = seeded.activePet
        try await coordinator.syncNow()

        let cat = PetRecord(
            id: UUID(),
            breedId: "cat_mix",
            species: "cat",
            tierLevel: 0,
            slotType: "ground",
            accumulatedSteps: 0,
            createdAt: Date()
        )
        context.insert(cat)
        try context.save()

        mock.setSteps(5300, for: "2025-12-01")
        try await coordinator.switchActivePet(to: cat.id)
        XCTAssertEqual(rabbit.accumulatedSteps, 1100)

        mock.setSteps(5500, for: "2025-12-01")
        try await coordinator.syncNow()
        XCTAssertEqual(cat.accumulatedSteps, 200)

        mock.setSteps(5800, for: "2025-12-01")
        try await coordinator.switchActivePet(to: rabbit.id)
        XCTAssertEqual(cat.accumulatedSteps, 500)
        XCTAssertEqual(seeded.appState.totalLifetimeSteps, 1600)
        XCTAssertEqual(seeded.appState.activePetId, rabbit.id)

        mock.setSteps(5900, for: "2025-12-01")
        try await coordinator.syncNow()
        XCTAssertEqual(rabbit.accumulatedSteps, 1200)
        XCTAssertEqual(cat.accumulatedSteps, 500)
        XCTAssertEqual(seeded.appState.totalLifetimeSteps, 1700)
    }

    @MainActor
    func test_T1_F10_switchAcrossDayBoundaryCreditsRemainderToOldPet() async throws {
        let cal = E2ETestSupport.taipeiCalendar
        let container = try E2ETestSupport.makeTestContainer()
        let context = ModelContext(container)
        let clock = MutableClock(E2ETestSupport.makeDate(year: 2025, month: 12, day: 1, hour: 12, calendar: cal))
        let mock = E2EMockHealthKitStepService(calendar: cal)
        mock.setSteps(4500, for: "2025-12-01")

        let coordinator = StepSyncCoordinator(
            modelContext: context,
            stepService: mock,
            calendar: cal,
            nowProvider: clock.nowProvider
        )
        let seeded = try coordinator.bootstrapIfNeeded()
        try await coordinator.syncNow()
        mock.setSteps(5000, for: "2025-12-01")
        try await coordinator.syncNow()
        XCTAssertEqual(seeded.activePet.accumulatedSteps, 500)

        let cat = PetRecord(
            id: UUID(),
            breedId: "cat_mix",
            species: "cat",
            tierLevel: 0,
            slotType: "ground",
            accumulatedSteps: 0,
            createdAt: Date()
        )
        context.insert(cat)
        try context.save()

        clock.now = E2ETestSupport.makeDate(year: 2025, month: 12, day: 2, hour: 9, calendar: cal)
        mock.setSteps(5200, for: "2025-12-01")
        mock.setSteps(300, for: "2025-12-02")
        try await coordinator.switchActivePet(to: cat.id)

        XCTAssertEqual(seeded.activePet.accumulatedSteps, 1000)
        XCTAssertEqual(seeded.appState.totalLifetimeSteps, 1000)
        XCTAssertEqual(seeded.appState.activePetId, cat.id)
        XCTAssertEqual(cat.accumulatedSteps, 0)
    }

    @MainActor
    func test_T1_F10_switchedActivePetPersistsAcrossContextReload() async throws {
        let container = try E2ETestSupport.makeTestContainer()
        let context = ModelContext(container)
        let coordinator = StepSyncCoordinator(modelContext: context, stepService: E2EMockHealthKitStepService())
        _ = try coordinator.bootstrapIfNeeded()

        let cat = PetRecord(
            id: UUID(),
            breedId: "cat_mix",
            species: "cat",
            tierLevel: 0,
            slotType: "ground",
            accumulatedSteps: 0,
            createdAt: Date()
        )
        context.insert(cat)
        try context.save()

        try await coordinator.switchActivePet(to: cat.id)

        let reloaded = try ModelContext(container).fetch(FetchDescriptor<AppState>()).first
        XCTAssertEqual(reloaded?.activePetId, cat.id)
    }

    // MARK: - F11: MotionStateService Debounce (6 Tests)

    @MainActor
    func test_T1_F11_initialStateIsIdle() {
        let service = MotionStateService()
        XCTAssertEqual(service.currentState, .idle)
    }

    @MainActor
    func test_T1_F11_transitionIdleToWalk() {
        let service = MotionStateService()
        let t0 = E2ETestSupport.makeDate(year: 2026, month: 3, day: 15, hour: 10)
        _ = service.process(rawState: .walk, at: t0)
        let finalState = service.process(rawState: .walk, at: t0.addingTimeInterval(0.5))
        XCTAssertEqual(finalState, .walk)
        XCTAssertEqual(service.currentState, .walk)
    }

    @MainActor
    func test_T1_F11_transitionWalkToRun() {
        let service = MotionStateService()
        let t0 = E2ETestSupport.makeDate(year: 2026, month: 3, day: 15, hour: 10)
        _ = service.process(rawState: .walk, at: t0)
        _ = service.process(rawState: .walk, at: t0.addingTimeInterval(0.5))
        let t1 = t0.addingTimeInterval(1.0)
        _ = service.process(rawState: .run, at: t1)
        let finalState = service.process(rawState: .run, at: t1.addingTimeInterval(0.5))
        XCTAssertEqual(finalState, .run)
        XCTAssertEqual(service.currentState, .run)
    }

    @MainActor
    func test_T1_F11_sustainedIdleCommitsAfterDebounce() {
        let service = MotionStateService(idleDebounceInterval: 2.0)
        let t0 = E2ETestSupport.makeDate(year: 2026, month: 3, day: 15, hour: 10)
        _ = service.process(rawState: .walk, at: t0)
        _ = service.process(rawState: .walk, at: t0.addingTimeInterval(0.5))
        let t1 = t0.addingTimeInterval(1.0)
        _ = service.process(rawState: .idle, at: t1)
        let committed = service.process(rawState: .idle, at: t1.addingTimeInterval(2.5))
        XCTAssertEqual(committed, .idle)
        XCTAssertEqual(service.currentState, .idle)
    }

    @MainActor
    func test_T1_F11_sustainedIdleFromRunCommitsAfterDebounce() {
        let service = MotionStateService(idleDebounceInterval: 2.0)
        let t0 = E2ETestSupport.makeDate(year: 2026, month: 3, day: 15, hour: 10)
        _ = service.process(rawState: .run, at: t0)
        _ = service.process(rawState: .run, at: t0.addingTimeInterval(0.5))
        let t1 = t0.addingTimeInterval(1.0)
        _ = service.process(rawState: .idle, at: t1)
        let committed = service.process(rawState: .idle, at: t1.addingTimeInterval(2.5))
        XCTAssertEqual(committed, .idle)
        XCTAssertEqual(service.currentState, .idle)
    }

    @MainActor
    func test_T1_F11_cmMotionActivityClassificationMapping() {
        XCTAssertEqual(MotionStateService.mapActivity(stationary: true, walking: false, running: false), .idle)
        XCTAssertEqual(MotionStateService.mapActivity(stationary: false, walking: true, running: false), .walk)
        XCTAssertEqual(MotionStateService.mapActivity(stationary: false, walking: false, running: true), .run)
    }

    // MARK: - F13: WalkScene 4-Layer Parallax & Lighting (7 Tests)

    @MainActor
    func test_T1_F13_fourLayerParallaxNodesAndZOrder() {
        let (_, scene) = E2ETestSupport.makeHostedWalkScene()

        let daySnapshot = HolidayTheme.theme(
            for: E2ETestSupport.makeDate(year: 2026, month: 7, day: 10, hour: 12),
            calendar: E2ETestSupport.taipeiCalendar
        )
        let rabbit = PetRecord(
            id: UUID(),
            breedId: "rabbit_mix",
            species: "rabbit",
            tierLevel: 0,
            slotType: "ground",
            accumulatedSteps: 0,
            createdAt: Date()
        )

        scene.update(motionState: .idle, holidayTheme: daySnapshot, activePet: rabbit)

        let sky = E2ETestSupport.findSceneNode(named: "sky_gradient", in: scene)
        let bgFar = E2ETestSupport.findSceneNode(named: "bg_far", in: scene)
        let bgMid = E2ETestSupport.findSceneNode(named: "bg_mid", in: scene)
        let bgFore = E2ETestSupport.findSceneNode(named: "bg_fore", in: scene)
        let petShadow = E2ETestSupport.findSceneNode(named: "pet_shadow", in: scene)
        let heroShadow = E2ETestSupport.findSceneNode(named: "hero_shadow", in: scene)
        let petSlot1 = E2ETestSupport.findSceneNode(named: "pet_slot_1", in: scene)
        let hero = E2ETestSupport.findSceneNode(named: "hero", in: scene)
        let petSlot2 = E2ETestSupport.findSceneNode(named: "pet_slot_2_anchor", in: scene)

        XCTAssertNotNil(sky)
        XCTAssertNotNil(bgFar)
        XCTAssertNotNil(bgMid)
        XCTAssertNotNil(bgFore)
        XCTAssertNotNil(petShadow)
        XCTAssertNotNil(heroShadow)
        XCTAssertNotNil(petSlot1)
        XCTAssertNotNil(hero)
        XCTAssertNotNil(petSlot2)

        XCTAssertGreaterThanOrEqual(bgFar?.children.count ?? 0, 2)
        XCTAssertGreaterThanOrEqual(bgMid?.children.count ?? 0, 2)
        XCTAssertGreaterThanOrEqual(bgFore?.children.count ?? 0, 2)

        if let sky, let bgFar, let bgMid, let bgFore, let heroShadow, let petSlot1, let hero, let petSlot2 {
            XCTAssertLessThan(sky.zPosition, bgFar.zPosition)
            XCTAssertLessThan(bgFar.zPosition, bgMid.zPosition)
            XCTAssertLessThan(bgMid.zPosition, bgFore.zPosition)
            XCTAssertLessThan(bgFore.zPosition, heroShadow.zPosition)
            XCTAssertLessThan(heroShadow.zPosition, petSlot1.zPosition)
            XCTAssertLessThan(petSlot1.zPosition, hero.zPosition)
            XCTAssertLessThan(hero.zPosition, petSlot2.zPosition)
        }
    }

    @MainActor
    func test_T1_F13_parallaxMultipliersOnWalk() {
        let (_, scene) = E2ETestSupport.makeHostedWalkScene()

        let day = HolidayTheme.theme(
            for: E2ETestSupport.makeDate(year: 2026, month: 12, day: 10, hour: 12),
            calendar: E2ETestSupport.taipeiCalendar
        )
        scene.update(motionState: .walk, holidayTheme: day, activePet: nil)

        guard let bgFarTile = E2ETestSupport.findSceneNode(named: "bg_far", in: scene)?.children.first,
              let bgMidTile = E2ETestSupport.findSceneNode(named: "bg_mid", in: scene)?.children.first,
              let bgForeTile = E2ETestSupport.findSceneNode(named: "bg_fore", in: scene)?.children.first else {
            XCTFail("Missing parallax tile nodes")
            return
        }

        // Prime initial frame timestamp
        E2ETestSupport.stepScene(scene, frames: 0, dt: 1.0 / 60.0, startTime: 1.0)
        let farStart = bgFarTile.position.x
        let midStart = bgMidTile.position.x
        let foreStart = bgForeTile.position.x

        // Step 0.5s (30 frames) so tiles stay well within seamless wrap width
        E2ETestSupport.stepScene(scene, frames: 30, dt: 1.0 / 60.0, startTime: 1.0)

        let dxFar = farStart - bgFarTile.position.x
        let dxMid = midStart - bgMidTile.position.x
        let dxFore = foreStart - bgForeTile.position.x

        XCTAssertGreaterThan(dxFore, 0)
        XCTAssertEqual(dxFar / dxFore, 0.20, accuracy: 0.03)
        XCTAssertEqual(dxMid / dxFore, 0.55, accuracy: 0.03)
    }

    @MainActor
    func test_T1_F13_speedScalingIdleVsWalkVsRun() {
        let (_, scene) = E2ETestSupport.makeHostedWalkScene()

        let day = HolidayTheme.theme(
            for: E2ETestSupport.makeDate(year: 2026, month: 12, day: 10, hour: 12),
            calendar: E2ETestSupport.taipeiCalendar
        )

        func measureForeDistance(state: MotionState, startTime: TimeInterval) -> CGFloat {
            scene.update(motionState: state, holidayTheme: day, activePet: nil)
            guard let tile = E2ETestSupport.findSceneNode(named: "bg_fore", in: scene)?.children.first else {
                return -1
            }
            scene.update(startTime)
            var total: CGFloat = 0
            var prevX = tile.position.x
            let dt = 1.0 / 60.0
            for i in 1...60 {
                scene.update(startTime + Double(i) * dt)
                let newX = tile.position.x
                let step = prevX - newX
                if step >= -1.0 && step < 100.0 {
                    total += max(0, step)
                }
                prevX = newX
            }
            return total
        }

        let idleDist = measureForeDistance(state: .idle, startTime: 1.0)
        let walkDist = measureForeDistance(state: .walk, startTime: 10.0)
        let runDist = measureForeDistance(state: .run, startTime: 20.0)

        XCTAssertEqual(idleDist, 0.0, accuracy: 1.0)
        XCTAssertGreaterThan(walkDist, 30.0)
        XCTAssertGreaterThan(runDist, walkDist)
    }

    @MainActor
    func test_T1_F13_defaultForestStaysFixedAndCoversViewport() throws {
        let (_, scene) = E2ETestSupport.makeHostedWalkScene()
        let forest = try XCTUnwrap(scene.childNode(withName: "bg_forest_default") as? SKSpriteNode)
        let legacyForeground = try XCTUnwrap(scene.childNode(withName: "bg_fore"))
        let legacyTile = try XCTUnwrap(legacyForeground.children.first)

        let cal = E2ETestSupport.taipeiCalendar
        let november = E2ETestSupport.makeDate(year: 2026, month: 11, day: 20, hour: 14, calendar: cal)
        let december = E2ETestSupport.makeDate(year: 2026, month: 12, day: 20, hour: 14, calendar: cal)
        let defaultEnvironment = HolidayTheme.theme(for: november, calendar: cal)

        XCTAssertNotNil(forest.texture)
        scene.update(motionState: .run, holidayTheme: defaultEnvironment, activePet: nil)
        for size in [CGSize(width: 390, height: 844), CGSize(width: 320, height: 568)] {
            scene.size = size
            XCTAssertFalse(forest.isHidden)
            XCTAssertTrue(legacyForeground.isHidden)
            XCTAssertTrue(forest.frame.insetBy(dx: -0.01, dy: -0.01).contains(CGRect(origin: .zero, size: size)))
            let initialPosition = forest.position
            let initialTilePosition = legacyTile.position
            E2ETestSupport.stepScene(scene, frames: 30)
            XCTAssertEqual(forest.position, initialPosition)
            XCTAssertEqual(legacyTile.position, initialTilePosition)
        }

        scene.update(motionState: .idle, holidayTheme: HolidayTheme.theme(for: december, calendar: cal), activePet: nil)
        XCTAssertTrue(forest.isHidden)
        XCTAssertFalse(legacyForeground.isHidden)
        scene.update(motionState: .idle, holidayTheme: defaultEnvironment, activePet: nil)
        XCTAssertFalse(forest.isHidden)
        XCTAssertTrue(legacyForeground.isHidden)
    }

    @MainActor
    func test_T1_F13_sharedForestForegroundMovesBySpeedAndWraps() throws {
        let (_, scene) = E2ETestSupport.makeHostedWalkScene()
        let foreground = try XCTUnwrap(scene.childNode(withName: "fg_forest_shared"))
        let first = try XCTUnwrap(foreground.children.first)

        let cal = E2ETestSupport.taipeiCalendar
        let november = E2ETestSupport.makeDate(year: 2026, month: 11, day: 20, hour: 14, calendar: cal)
        let environment = HolidayTheme.theme(for: november, calendar: cal)
        XCTAssertEqual(foreground.children.count, 5)
        XCTAssertFalse(foreground.isHidden)

        let start = first.position.x
        scene.update(motionState: .idle, holidayTheme: environment, activePet: nil)
        E2ETestSupport.stepScene(scene, frames: 30, startTime: 1)
        XCTAssertEqual(first.position.x, start)

        scene.update(motionState: .walk, holidayTheme: environment, activePet: nil)
        E2ETestSupport.stepScene(scene, frames: 30, startTime: 1.5)
        let afterWalk = first.position.x
        XCTAssertGreaterThan(start, afterWalk)

        scene.update(motionState: .run, holidayTheme: environment, activePet: nil)
        E2ETestSupport.stepScene(scene, frames: 30, startTime: 2)
        XCTAssertGreaterThan(afterWalk - first.position.x, start - afterWalk)

        var wrapped = false
        for tick in 1...300 {
            let previousX = first.position.x
            scene.update(2.5 + Double(tick) / 60)
            wrapped = wrapped || first.position.x > previousX
        }
        XCTAssertTrue(wrapped)
        XCTAssertEqual(foreground.children.count, 5)
    }

    @MainActor
    func test_T1_F13_backgroundAndChristmasPropsStayFixedAcrossHours() throws {
        let (_, scene) = E2ETestSupport.makeHostedWalkScene()
        let cal = E2ETestSupport.taipeiCalendar
        let forest = try XCTUnwrap(scene.childNode(withName: "bg_forest_default") as? SKSpriteNode)
        let sky = try XCTUnwrap(scene.childNode(withName: "sky_gradient") as? SKSpriteNode)
        let forestTexture = try XCTUnwrap(forest.texture)
        let clearSky = try XCTUnwrap(sky.texture)
        let hours = [6, 12, 18, 22]

        for hour in hours {
            let date = E2ETestSupport.makeDate(year: 2026, month: 11, day: 20, hour: hour, calendar: cal)
            let theme = HolidayTheme.theme(for: date, calendar: cal)
            XCTAssertNil(theme)
            scene.update(motionState: .idle, holidayTheme: theme, activePet: nil)
            XCTAssertFalse(forest.isHidden)
            XCTAssertTrue(forest.texture === forestTexture)
            XCTAssertNil(scene.childNode(withName: "ambient_tint"))
        }

        var firstShrub: SKSpriteNode?
        for hour in hours {
            let date = E2ETestSupport.makeDate(year: 2026, month: 12, day: 20, hour: hour, calendar: cal)
            let theme = HolidayTheme.theme(for: date, calendar: cal)
            XCTAssertEqual(theme, .christmas)
            scene.update(motionState: .idle, holidayTheme: theme, activePet: nil)
            XCTAssertTrue(forest.isHidden)
            XCTAssertFalse(sky.isHidden)
            XCTAssertTrue(sky.texture === clearSky)

            let shrub = try XCTUnwrap(scene.childNode(withName: "holiday_prop_1") as? SKSpriteNode)
            XCTAssertNotNil(shrub.texture)
            XCTAssertTrue(CGRect(origin: .zero, size: scene.size).contains(shrub.frame))
            XCTAssertLessThan(try XCTUnwrap(scene.childNode(withName: "bg_mid")).zPosition, shrub.zPosition)
            XCTAssertLessThan(shrub.zPosition, try XCTUnwrap(scene.childNode(withName: "bg_fore")).zPosition)
            if let firstShrub { XCTAssertTrue(shrub === firstShrub) }
            firstShrub = shrub
            XCTAssertNil(scene.childNode(withName: "holiday_tint"))
            XCTAssertNil(scene.childNode(withName: "holiday_snow_far"))
            XCTAssertNil(scene.childNode(withName: "holiday_snow_near"))
        }
    }

    @MainActor
    func test_T1_F13_christmasShrubsScrollAndStayInView() throws {
        let (_, scene) = E2ETestSupport.makeHostedWalkScene()
        let cal = E2ETestSupport.taipeiCalendar
        let day = E2ETestSupport.makeDate(year: 2026, month: 12, day: 20, hour: 14, calendar: cal)
        let christmas = HolidayTheme.theme(for: day, calendar: cal)
        scene.update(motionState: .run, holidayTheme: christmas, activePet: nil)

        let shrubs = try (1...3).map { try XCTUnwrap(scene.childNode(withName: "holiday_prop_\($0)")) }
        let firstX = shrubs[0].position.x
        let viewport = CGRect(origin: .zero, size: scene.size)
        for step in 0..<450 {
            scene.update(1 + Double(step) / 60)
            XCTAssertTrue(shrubs.contains { $0.frame.intersects(viewport) })
            if step == 10 { XCTAssertLessThan(shrubs[0].position.x, firstX) }
        }
    }

    @MainActor
    func test_T1_F13_groundShadowsAndReservedSlot2Anchor() {
        let (_, scene) = E2ETestSupport.makeHostedWalkScene()

        let day = HolidayTheme.theme(
            for: E2ETestSupport.makeDate(year: 2026, month: 7, day: 10, hour: 12),
            calendar: E2ETestSupport.taipeiCalendar
        )
        let rabbit = PetRecord(
            id: UUID(),
            breedId: "rabbit_mix",
            species: "rabbit",
            tierLevel: 0,
            slotType: "ground",
            accumulatedSteps: 0,
            createdAt: Date()
        )
        scene.update(motionState: .idle, holidayTheme: day, activePet: rabbit)

        let heroShadow = E2ETestSupport.findSceneNode(named: "hero_shadow", in: scene)
        let petShadow = E2ETestSupport.findSceneNode(named: "pet_shadow", in: scene)
        let hero = E2ETestSupport.findSceneNode(named: "hero", in: scene)
        let slot1 = E2ETestSupport.findSceneNode(named: "pet_slot_1", in: scene)
        let slot2 = E2ETestSupport.findSceneNode(named: "pet_slot_2_anchor", in: scene)

        XCTAssertNotNil(heroShadow)
        XCTAssertNotNil(petShadow)
        XCTAssertNotNil(hero)
        XCTAssertNotNil(slot1)
        XCTAssertNotNil(slot2)

        if let heroShadow, let hero {
            XCTAssertLessThan(heroShadow.zPosition, hero.zPosition)
        }
        if let petShadow, let slot1 {
            XCTAssertLessThan(petShadow.zPosition, slot1.zPosition)
        }
        if let slot2, let hero {
            XCTAssertTrue(slot2.children.isEmpty, "Reserved Slot 2 aerial anchor must remain empty in v1")
            XCTAssertGreaterThan(slot2.position.y, hero.position.y)
        }
    }

    // MARK: - F14: CharacterRigNode 7-Part Hero (6 Tests)

    @MainActor
    func test_T1_F14_sevenPartsPresentWithExactZOrder() {
        let rig = CharacterRigNode()
        let expectedOrder: [(String, CGFloat)] = [
            ("hero_hair_back", 1),
            ("hero_leg_back", 2),
            ("hero_arm_back", 3),
            ("hero_torso_dress", 4),
            ("hero_leg_front", 5),
            ("hero_head_face", 6),
            ("hero_arm_front", 7)
        ]

        var prevZ: CGFloat = -1
        for (name, expectedZ) in expectedOrder {
            let node = E2ETestSupport.findSceneNode(named: name, in: rig) as? SKSpriteNode
            XCTAssertNotNil(node, "Missing CharacterRigNode part: \(name)")
            if let node {
                XCTAssertEqual(node.zPosition, expectedZ, accuracy: 0.01)
                XCTAssertGreaterThan(node.zPosition, prevZ)
                prevZ = node.zPosition
            }
        }
    }

    @MainActor
    func test_T1_F14_sevenPartsAnchorPointsMatchContract() {
        let rig = CharacterRigNode()
        let expectedAnchors: [String: CGPoint] = [
            "hero_torso_dress": CGPoint(x: 0.50, y: 0.50),
            "hero_head_face": CGPoint(x: 0.48, y: 0.15),
            "hero_hair_back": CGPoint(x: 0.65, y: 0.85),
            "hero_arm_back": CGPoint(x: 0.50, y: 0.85),
            "hero_arm_front": CGPoint(x: 0.50, y: 0.85),
            "hero_leg_back": CGPoint(x: 0.50, y: 0.90),
            "hero_leg_front": CGPoint(x: 0.50, y: 0.90)
        ]

        for (name, anchor) in expectedAnchors {
            let node = E2ETestSupport.findSceneNode(named: name, in: rig) as? SKSpriteNode
            XCTAssertNotNil(node, "Missing part: \(name)")
            if let node {
                XCTAssertEqual(node.anchorPoint.x, anchor.x, accuracy: 0.001, "Anchor x mismatch on \(name)")
                XCTAssertEqual(node.anchorPoint.y, anchor.y, accuracy: 0.001, "Anchor y mismatch on \(name)")
            }
        }
    }

    @MainActor
    func test_T1_F14_heroTexturesLoadedFromAssets() {
        let rig = CharacterRigNode()
        let partNames = [
            "hero_hair_back", "hero_leg_back", "hero_arm_back",
            "hero_torso_dress", "hero_leg_front", "hero_head_face", "hero_arm_front"
        ]
        for name in partNames {
            let sprite = E2ETestSupport.findSceneNode(named: name, in: rig) as? SKSpriteNode
            XCTAssertNotNil(sprite?.texture, "Texture nil on \(name)")
            XCTAssertGreaterThan(sprite?.texture?.size().width ?? 0, 0)
            XCTAssertGreaterThan(sprite?.texture?.size().height ?? 0, 0)
        }
    }

    @MainActor
    func test_T1_F14_idleAnimationActive() {
        let rig = CharacterRigNode()
        rig.updateAnimation(for: .idle)

        let torso = E2ETestSupport.findSceneNode(named: "hero_torso_dress", in: rig)
        let head = E2ETestSupport.findSceneNode(named: "hero_head_face", in: rig)
        let hair = E2ETestSupport.findSceneNode(named: "hero_hair_back", in: rig)
        let hasAnyAction = rig.hasActions() || (torso?.hasActions() ?? false) || (head?.hasActions() ?? false) || (hair?.hasActions() ?? false)
        XCTAssertTrue(hasAnyAction, "Expected subtle idle animation actions on hero rig")
    }

    @MainActor
    func test_T1_F14_walkAnimationActive() {
        let rig = CharacterRigNode()
        rig.updateAnimation(for: .walk)

        for limb in ["hero_leg_front", "hero_leg_back", "hero_arm_front", "hero_arm_back"] {
            let node = E2ETestSupport.findSceneNode(named: limb, in: rig)
            XCTAssertTrue(node?.hasActions() ?? false, "Expected walk swinging SKAction on \(limb)")
        }
    }

    @MainActor
    func test_T1_F14_runAnimationFasterThanWalk() {
        let (view, scene) = E2ETestSupport.makeHostedWalkScene()
        let window = UIWindow(frame: view.bounds)
        defer { window.isHidden = true }
        window.addSubview(view)
        window.makeKeyAndVisible()

        guard let hero = E2ETestSupport.findSceneNode(named: "hero", in: scene) as? CharacterRigNode,
              let legFront = E2ETestSupport.findSceneNode(named: "hero_leg_front", in: hero) else {
            XCTFail("Missing hero or hero_leg_front in WalkScene")
            return
        }

        hero.updateAnimation(for: .walk)
        let walkSpeed = hero.speed
        var walkMotionSum: CGFloat = 0
        var prevWalk = legFront.zRotation
        for _ in 0..<15 {
            E2ETestSupport.pumpRunLoop(0.02)
            walkMotionSum += abs(legFront.zRotation - prevWalk)
            prevWalk = legFront.zRotation
        }

        hero.updateAnimation(for: .run)
        let runSpeed = hero.speed
        var runMotionSum: CGFloat = 0
        var prevRun = legFront.zRotation
        for _ in 0..<15 {
            E2ETestSupport.pumpRunLoop(0.02)
            runMotionSum += abs(legFront.zRotation - prevRun)
            prevRun = legFront.zRotation
        }

        XCTAssertTrue(legFront.hasActions())
        if walkMotionSum > 0.001 || runMotionSum > 0.001 {
            XCTAssertGreaterThan(runMotionSum, walkMotionSum)
        } else {
            XCTAssertGreaterThanOrEqual(runSpeed, walkSpeed)
        }
    }

    // MARK: - F15: PetRigNode Slot 1 + Reserved Slot 2 (6 Tests)

    @MainActor
    func test_T1_F15_eggStageRendersSingleSpriteWithCenterAnchor() {
        let petRig = PetRigNode()
        petRig.configure(breedId: "rabbit_mix", stage: .egg)

        XCTAssertEqual(petRig.currentBreedId, "rabbit_mix")
        XCTAssertEqual(petRig.currentStage, .egg)

        let eggNode = E2ETestSupport.findSceneNode(named: "egg", in: petRig) as? SKSpriteNode
        XCTAssertNotNil(eggNode)
        XCTAssertEqual(eggNode?.anchorPoint.x ?? -1, 0.5, accuracy: 0.001)
        XCTAssertEqual(eggNode?.anchorPoint.y ?? -1, 0.5, accuracy: 0.001)
        XCTAssertNotNil(eggNode?.texture)

        for postEggPart in ["leg_back", "tail", "body", "leg_front", "head"] {
            let node = E2ETestSupport.findSceneNode(named: postEggPart, in: petRig)
            XCTAssertTrue(node == nil || node?.isHidden == true, "Post-egg part \(postEggPart) must not be active in .egg")
        }
    }

    @MainActor
    func test_T1_F15_eggWalkAndRunRollingAnimation() {
        let (view, scene) = E2ETestSupport.makeHostedWalkScene()
        let window = UIWindow(frame: view.bounds)
        defer { window.isHidden = true }
        window.addSubview(view)
        window.makeKeyAndVisible()

        guard let petRig = E2ETestSupport.findSceneNode(named: "pet_slot_1", in: scene) as? PetRigNode else {
            XCTFail("Missing pet_slot_1 PetRigNode")
            return
        }
        petRig.configure(breedId: "rabbit_mix", stage: .egg)
        guard let eggNode = E2ETestSupport.findSceneNode(named: "egg", in: petRig) else {
            XCTFail("Missing egg child")
            return
        }

        petRig.updateAnimation(for: .walk)
        XCTAssertTrue(eggNode.hasActions() || petRig.hasActions())
        var walkRotationSum: CGFloat = 0
        var prevWalkRot = eggNode.zRotation
        for _ in 0..<15 {
            E2ETestSupport.pumpRunLoop(0.02)
            walkRotationSum += abs(eggNode.zRotation - prevWalkRot)
            prevWalkRot = eggNode.zRotation
        }

        petRig.updateAnimation(for: .run)
        XCTAssertTrue(eggNode.hasActions() || petRig.hasActions())
        var runRotationSum: CGFloat = 0
        var prevRunRot = eggNode.zRotation
        for _ in 0..<15 {
            E2ETestSupport.pumpRunLoop(0.02)
            runRotationSum += abs(eggNode.zRotation - prevRunRot)
            prevRunRot = eggNode.zRotation
        }

        if walkRotationSum > 0.001 || runRotationSum > 0.001 {
            XCTAssertGreaterThan(runRotationSum, walkRotationSum)
        }
    }

    @MainActor
    func test_T1_F15_juvenileStageRendersFiveArticulatedParts() {
        let petRig = PetRigNode()
        petRig.configure(breedId: "rabbit_mix", stage: .juvenile)

        let expected: [(String, CGFloat)] = [
            ("leg_back", 1),
            ("tail", 2),
            ("body", 3),
            ("leg_front", 4),
            ("head", 5)
        ]
        for (part, zPos) in expected {
            let node = E2ETestSupport.findSceneNode(named: part, in: petRig) as? SKSpriteNode
            XCTAssertNotNil(node, "Missing pet part: \(part)")
            XCTAssertEqual(node?.zPosition ?? -1, zPos, accuracy: 0.01)
            XCTAssertNotNil(node?.texture)
        }
    }

    @MainActor
    func test_T1_F15_allPostEggStagesLoadDistinctTextures() {
        let petRig = PetRigNode()
        let stages: [GrowthStage] = [.juvenile, .youth, .prime, .final]
        let parts = ["leg_back", "tail", "body", "leg_front", "head"]

        for stage in stages {
            petRig.configure(breedId: "rabbit_mix", stage: stage)
            XCTAssertEqual(petRig.currentStage, stage)
            for part in parts {
                let sprite = E2ETestSupport.findSceneNode(named: part, in: petRig) as? SKSpriteNode
                XCTAssertNotNil(sprite?.texture, "Missing texture for \(stage.rawValue) \(part)")
                XCTAssertGreaterThan(sprite?.texture?.size().width ?? 0, 0)
                XCTAssertGreaterThan(sprite?.texture?.size().height ?? 0, 0)
            }
        }
    }

    @MainActor
    func test_T1_F15_slot1PositionedBehindHeroWithGroundShadow() {
        let (_, scene) = E2ETestSupport.makeHostedWalkScene()

        let day = HolidayTheme.theme(
            for: E2ETestSupport.makeDate(year: 2026, month: 7, day: 10, hour: 12),
            calendar: E2ETestSupport.taipeiCalendar
        )
        let rabbit = PetRecord(
            id: UUID(),
            breedId: "rabbit_mix",
            species: "rabbit",
            tierLevel: 0,
            slotType: "ground",
            accumulatedSteps: 2000,
            createdAt: Date()
        )
        scene.update(motionState: .idle, holidayTheme: day, activePet: rabbit)

        guard let hero = E2ETestSupport.findSceneNode(named: "hero", in: scene),
              let slot1 = E2ETestSupport.findSceneNode(named: "pet_slot_1", in: scene),
              let petShadow = E2ETestSupport.findSceneNode(named: "pet_shadow", in: scene) else {
            XCTFail("Missing hero/pet nodes")
            return
        }

        XCTAssertLessThan(slot1.position.x, hero.position.x)
        XCTAssertEqual(petShadow.position.x, slot1.position.x, accuracy: 25.0)
    }

    @MainActor
    func test_T1_F15_slot2AerialAnchorNonOverlappingWithSlot1AndHUD() {
        let (_, scene) = E2ETestSupport.makeHostedWalkScene(size: CGSize(width: 390, height: 844))

        let day = HolidayTheme.theme(
            for: E2ETestSupport.makeDate(year: 2026, month: 7, day: 10, hour: 12),
            calendar: E2ETestSupport.taipeiCalendar
        )
        let rabbit = PetRecord(
            id: UUID(),
            breedId: "rabbit_mix",
            species: "rabbit",
            tierLevel: 0,
            slotType: "ground",
            accumulatedSteps: 2000,
            createdAt: Date()
        )
        scene.update(motionState: .idle, holidayTheme: day, activePet: rabbit)

        guard let hero = E2ETestSupport.findSceneNode(named: "hero", in: scene),
              let slot1 = E2ETestSupport.findSceneNode(named: "pet_slot_1", in: scene),
              let slot2 = E2ETestSupport.findSceneNode(named: "pet_slot_2_anchor", in: scene) else {
            XCTFail("Missing scene anchors")
            return
        }

        XCTAssertTrue(slot2.children.isEmpty)
        XCTAssertGreaterThan(slot2.position.y, hero.position.y)
        XCTAssertLessThan(slot2.position.x, hero.position.x)
        let slot1Frame = slot1.calculateAccumulatedFrame()
        XCTAssertGreaterThan(slot2.position.y, slot1Frame.maxY)
        XCTAssertLessThan(slot2.position.y, scene.size.height - 140)
    }

    // MARK: - F16: MainWalkView (6 Tests)

    @MainActor
    func test_T1_F16_rendersFullScreenSpriteViewAndTopHUD() async throws {
        let cal = E2ETestSupport.taipeiCalendar
        let container = try E2ETestSupport.makeTestContainer()
        let context = ModelContext(container)
        let clockObj = MutableClock(E2ETestSupport.makeDate(year: 2025, month: 12, day: 1, hour: 14, calendar: cal))
        let mockHK = E2EMockHealthKitStepService(calendar: cal)
        mockHK.setSteps(0, for: "2025-12-01")

        let coordinator = StepSyncCoordinator(
            modelContext: context,
            stepService: mockHK,
            calendar: cal,
            nowProvider: clockObj.nowProvider
        )
        let seeded = try coordinator.bootstrapIfNeeded()
        try await coordinator.syncNow()
        mockHK.setSteps(4850, for: "2025-12-01")
        try await coordinator.syncNow()

        let view = MainWalkView(
            coordinator: coordinator,
            motionService: MotionStateService(),
            healthKitService: mockHK,
            motionAuthStatusProvider: { .authorized }
        )
        .modelContainer(container)

        let (window, controller) = E2ETestSupport.host(view)
        defer { window.isHidden = true }
        let strings = E2ETestSupport.collectAccessibilityStrings(in: controller.view).joined(separator: " | ")

        XCTAssertNotNil(E2ETestSupport.findAccessibilityElement(withIdentifier: "hud_today_steps", in: controller.view))
        XCTAssertNotNil(E2ETestSupport.findAccessibilityElement(withIdentifier: "hud_progress_bar", in: controller.view))
        XCTAssertNotNil(E2ETestSupport.findAccessibilityElement(withIdentifier: "hud_pet_status", in: controller.view))
        XCTAssertNotNil(E2ETestSupport.findAccessibilityElement(withIdentifier: "hud_pet_steps", in: controller.view))
        XCTAssertTrue(strings.contains("4,850") || strings.contains("4850"))
        XCTAssertTrue(strings.contains("米克斯兔"))
        XCTAssertTrue(strings.contains("幼年期"))
        XCTAssertEqual(seeded.activePet.growthStage, .juvenile)
    }

    @MainActor
    func test_T1_F16_rendersThreeBottomButtons() throws {
        let container = try E2ETestSupport.makeTestContainer()
        let context = ModelContext(container)
        let mockHK = E2EMockHealthKitStepService()
        let coordinator = StepSyncCoordinator(modelContext: context, stepService: mockHK)
        _ = try coordinator.bootstrapIfNeeded()

        let view = MainWalkView(
            coordinator: coordinator,
            motionService: MotionStateService(),
            healthKitService: mockHK,
            motionAuthStatusProvider: { .authorized }
        )
        .modelContainer(container)

        let (window, controller) = E2ETestSupport.host(view)
        defer { window.isHidden = true }
        XCTAssertNotNil(E2ETestSupport.findAccessibilityElement(withIdentifier: "btn_switch_pet", in: controller.view))
        XCTAssertNotNil(E2ETestSupport.findAccessibilityElement(withIdentifier: "btn_encyclopedia", in: controller.view))
        XCTAssertNotNil(E2ETestSupport.findAccessibilityElement(withIdentifier: "btn_settings", in: controller.view))
    }

    @MainActor
    func test_T1_F16_encyclopediaButtonMarkedComingSoonAndSafeTap() throws {
        let container = try E2ETestSupport.makeTestContainer()
        let context = ModelContext(container)
        let mockHK = E2EMockHealthKitStepService()
        let coordinator = StepSyncCoordinator(modelContext: context, stepService: mockHK)
        _ = try coordinator.bootstrapIfNeeded()

        let view = MainWalkView(
            coordinator: coordinator,
            motionService: MotionStateService(),
            healthKitService: mockHK,
            motionAuthStatusProvider: { .authorized }
        )
        .modelContainer(container)

        let (window, controller) = E2ETestSupport.host(view)
        defer { window.isHidden = true }
        let beforeStrings = E2ETestSupport.collectAccessibilityStrings(in: controller.view).joined(separator: " | ")
        XCTAssertTrue(
            beforeStrings.contains("未開放") || beforeStrings.contains("敬請期待"),
            "Encyclopedia button must indicate 未開放 or 敬請期待"
        )

        _ = E2ETestSupport.activateAccessibilityElement(withIdentifier: "btn_encyclopedia", in: controller.view)
        E2ETestSupport.pumpRunLoop(0.1)

        var combined = E2ETestSupport.collectAccessibilityStrings(in: window).joined(separator: " | ")
        if let presented = controller.presentedViewController {
            combined += " | " + E2ETestSupport.collectAccessibilityStrings(in: presented.view).joined(separator: " | ")
        }
        XCTAssertTrue(combined.contains("未開放") || combined.contains("敬請期待"))
    }

    @MainActor
    func test_T1_F16_switchPetButtonOpensPetPickerSheet() throws {
        let container = try E2ETestSupport.makeTestContainer()
        let context = ModelContext(container)
        let mockHK = E2EMockHealthKitStepService()
        let coordinator = StepSyncCoordinator(modelContext: context, stepService: mockHK)
        let seeded = try coordinator.bootstrapIfNeeded()

        let view = MainWalkView(
            coordinator: coordinator,
            motionService: MotionStateService(),
            healthKitService: mockHK,
            motionAuthStatusProvider: { .authorized }
        )
        .modelContainer(container)

        let (window, controller) = E2ETestSupport.host(view)
        defer { window.isHidden = true }
        XCTAssertTrue(E2ETestSupport.activateAccessibilityElement(withIdentifier: "btn_switch_pet", in: controller.view))
        E2ETestSupport.pumpRunLoop(0.25)

        let presentedView = controller.presentedViewController?.view ?? window
        let row = E2ETestSupport.findAccessibilityElement(
            withIdentifier: "picker_row_\(seeded.activePet.id.uuidString)",
            in: presentedView
        )
        XCTAssertNotNil(row, "PetPickerSheet should present row for seeded active pet")
    }

    @MainActor
    func test_T1_F16_settingsButtonOpensSettingsView() throws {
        let container = try E2ETestSupport.makeTestContainer()
        let context = ModelContext(container)
        let mockHK = E2EMockHealthKitStepService()
        let coordinator = StepSyncCoordinator(modelContext: context, stepService: mockHK)
        _ = try coordinator.bootstrapIfNeeded()

        let view = MainWalkView(
            coordinator: coordinator,
            motionService: MotionStateService(),
            healthKitService: mockHK,
            motionAuthStatusProvider: { .authorized }
        )
        .modelContainer(container)

        let (window, controller) = E2ETestSupport.host(view)
        defer { window.isHidden = true }
        XCTAssertTrue(E2ETestSupport.activateAccessibilityElement(withIdentifier: "btn_settings", in: controller.view))
        E2ETestSupport.pumpRunLoop(0.25)

        let presentedView = controller.presentedViewController?.view ?? window
        XCTAssertNotNil(
            E2ETestSupport.findAccessibilityElement(withIdentifier: "settings_goal_control", in: presentedView),
            "SettingsView should present settings_goal_control"
        )
    }

    @MainActor
    func test_T1_F16_hudUpdatesWhenPetStageAdvances() throws {
        let container = try E2ETestSupport.makeTestContainer()
        let context = container.mainContext
        let mockHK = E2EMockHealthKitStepService()
        let coordinator = StepSyncCoordinator(modelContext: context, stepService: mockHK)
        let seeded = try coordinator.bootstrapIfNeeded()
        seeded.activePet.accumulatedSteps = 1500
        try context.save()

        let view = MainWalkView(
            coordinator: coordinator,
            motionService: MotionStateService(),
            healthKitService: mockHK,
            motionAuthStatusProvider: { .authorized }
        )
        .modelContainer(container)

        let (window, controller) = E2ETestSupport.host(view)
        defer { window.isHidden = true }
        let before = E2ETestSupport.collectAccessibilityStrings(in: controller.view).joined(separator: " | ")
        XCTAssertTrue(before.contains("蛋"))

        seeded.activePet.accumulatedSteps = 1501
        try context.save()
        E2ETestSupport.pumpRunLoop(0.25)

        let after = E2ETestSupport.collectAccessibilityStrings(in: controller.view).joined(separator: " | ")
        XCTAssertTrue(after.contains("幼年期"))
        XCTAssertTrue(after.contains("1,501") || after.contains("1501"))
    }

    // MARK: - F17: PetPickerSheet (5 Tests)

    @MainActor
    func test_T1_F17_displaysOwnedPetsSortedByCreatedAt() throws {
        let container = try E2ETestSupport.makeTestContainer()
        let context = ModelContext(container)
        let coordinator = StepSyncCoordinator(modelContext: context, stepService: E2EMockHealthKitStepService())
        let seeded = try coordinator.bootstrapIfNeeded()
        seeded.activePet.accumulatedSteps = 950

        let cat = PetRecord(
            id: UUID(),
            breedId: "cat_mix",
            species: "cat",
            tierLevel: 0,
            slotType: "ground",
            accumulatedSteps: 0,
            createdAt: seeded.activePet.createdAt.addingTimeInterval(60)
        )
        context.insert(cat)
        try context.save()

        let sheet = PetPickerSheet(coordinator: coordinator, activePetId: seeded.activePet.id)
            .modelContainer(container)
        let (window, controller) = E2ETestSupport.host(sheet)
        defer { window.isHidden = true }
        let strings = E2ETestSupport.collectAccessibilityStrings(in: controller.view).joined(separator: " | ")

        XCTAssertNotNil(E2ETestSupport.findAccessibilityElement(withIdentifier: "picker_row_\(seeded.activePet.id.uuidString)", in: controller.view))
        XCTAssertNotNil(E2ETestSupport.findAccessibilityElement(withIdentifier: "picker_row_\(cat.id.uuidString)", in: controller.view))
        XCTAssertTrue(strings.contains("米克斯兔"))
        XCTAssertTrue(strings.contains("米克斯貓"))
        XCTAssertTrue(strings.contains("950"))
    }

    @MainActor
    func test_T1_F17_activePetMarkedFollowing() throws {
        let container = try E2ETestSupport.makeTestContainer()
        let context = ModelContext(container)
        let coordinator = StepSyncCoordinator(modelContext: context, stepService: E2EMockHealthKitStepService())
        let seeded = try coordinator.bootstrapIfNeeded()

        let cat = PetRecord(
            id: UUID(),
            breedId: "cat_mix",
            species: "cat",
            tierLevel: 0,
            slotType: "ground",
            accumulatedSteps: 0,
            createdAt: seeded.activePet.createdAt.addingTimeInterval(60)
        )
        context.insert(cat)
        try context.save()

        let sheet = PetPickerSheet(coordinator: coordinator, activePetId: seeded.activePet.id)
            .modelContainer(container)
        let (window, controller) = E2ETestSupport.host(sheet)
        defer { window.isHidden = true }
        let strings = E2ETestSupport.collectAccessibilityStrings(in: controller.view).joined(separator: " | ")

        XCTAssertNotNil(E2ETestSupport.findAccessibilityElement(withIdentifier: "picker_active_badge", in: controller.view))
        XCTAssertTrue(strings.contains("跟隨中"))
    }

    @MainActor
    func test_T1_F17_tapInactivePetPerformsAtomicSwitchAndDismisses() async throws {
        let cal = E2ETestSupport.taipeiCalendar
        let container = try E2ETestSupport.makeTestContainer()
        let context = ModelContext(container)
        let clock = MutableClock(E2ETestSupport.makeDate(year: 2025, month: 12, day: 1, hour: 12, calendar: cal))
        let mockHK = E2EMockHealthKitStepService(calendar: cal)
        mockHK.setSteps(4200, for: "2025-12-01")

        let coordinator = StepSyncCoordinator(
            modelContext: context,
            stepService: mockHK,
            calendar: cal,
            nowProvider: clock.nowProvider
        )
        let seeded = try coordinator.bootstrapIfNeeded()
        try await coordinator.syncNow()
        mockHK.setSteps(5150, for: "2025-12-01")
        try await coordinator.syncNow()

        let cat = PetRecord(
            id: UUID(),
            breedId: "cat_mix",
            species: "cat",
            tierLevel: 0,
            slotType: "ground",
            accumulatedSteps: 0,
            createdAt: seeded.activePet.createdAt.addingTimeInterval(60)
        )
        context.insert(cat)
        try context.save()

        mockHK.setSteps(5300, for: "2025-12-01")

        var didSwitchCalled = false
        let sheet = PetPickerSheet(coordinator: coordinator, activePetId: seeded.activePet.id) {
            didSwitchCalled = true
        }
        .modelContainer(container)

        let (window, controller) = E2ETestSupport.host(sheet)
        defer { window.isHidden = true }
        XCTAssertTrue(
            E2ETestSupport.activateAccessibilityElement(
                withIdentifier: "picker_row_\(cat.id.uuidString)",
                in: controller.view
            )
        )
        E2ETestSupport.pumpRunLoop(0.25)

        XCTAssertEqual(seeded.activePet.accumulatedSteps, 1100)
        XCTAssertEqual(seeded.appState.totalLifetimeSteps, 1100)
        XCTAssertEqual(seeded.appState.activePetId, cat.id)
        XCTAssertTrue(didSwitchCalled)
    }

    @MainActor
    func test_T1_F17_noUnfollowOrDeselectOptionExists() throws {
        let container = try E2ETestSupport.makeTestContainer()
        let context = ModelContext(container)
        let coordinator = StepSyncCoordinator(modelContext: context, stepService: E2EMockHealthKitStepService())
        let seeded = try coordinator.bootstrapIfNeeded()

        let sheet1 = PetPickerSheet(coordinator: coordinator, activePetId: seeded.activePet.id)
            .modelContainer(container)
        let (window1, controller1) = E2ETestSupport.host(sheet1)
        defer { window1.isHidden = true }
        let strings1 = E2ETestSupport.collectAccessibilityStrings(in: controller1.view).joined(separator: " | ")

        for forbidden in ["取消跟隨", "移除跟隨", "不跟隨"] {
            XCTAssertFalse(strings1.contains(forbidden), "Forbidden option '\(forbidden)' found in PetPickerSheet")
        }
        XCTAssertEqual(seeded.appState.activePetId, seeded.activePet.id)
    }

    @MainActor
    func test_T1_F17_v1DefaultSingleRabbitDisplay() throws {
        let container = try E2ETestSupport.makeTestContainer()
        let context = ModelContext(container)
        let coordinator = StepSyncCoordinator(modelContext: context, stepService: E2EMockHealthKitStepService())
        let seeded = try coordinator.bootstrapIfNeeded()

        let sheet = PetPickerSheet(coordinator: coordinator, activePetId: seeded.activePet.id)
            .modelContainer(container)
        let (window, controller) = E2ETestSupport.host(sheet)
        defer { window.isHidden = true }
        let strings = E2ETestSupport.collectAccessibilityStrings(in: controller.view).joined(separator: " | ")

        XCTAssertTrue(strings.contains("米克斯兔"))
        XCTAssertTrue(strings.contains("蛋"))
        XCTAssertTrue(strings.contains("0"))
        XCTAssertTrue(strings.contains("跟隨中"))
    }

    // MARK: - F18: SettingsView (6 Tests)

    @MainActor
    func test_T1_F18_displaysDefaultDailyStepGoal8000() throws {
        let container = try E2ETestSupport.makeTestContainer()
        let context = ModelContext(container)
        let mockHK = E2EMockHealthKitStepService()
        let coordinator = StepSyncCoordinator(modelContext: context, stepService: mockHK)
        let seeded = try coordinator.bootstrapIfNeeded()

        let settings = SettingsView(appState: seeded.appState, healthKitService: mockHK)
            .modelContainer(container)
        let (window, controller) = E2ETestSupport.host(settings)
        defer { window.isHidden = true }
        let strings = E2ETestSupport.collectAccessibilityStrings(in: controller.view).joined(separator: " | ")

        XCTAssertTrue(strings.contains("每日目標步數"))
        XCTAssertTrue(strings.contains("8,000") || strings.contains("8000"))
    }

    @MainActor
    func test_T1_F18_adjustDailyStepGoalPersistsToAppState() throws {
        let container = try E2ETestSupport.makeTestContainer()
        let context = ModelContext(container)
        let mockHK = E2EMockHealthKitStepService()
        let coordinator = StepSyncCoordinator(modelContext: context, stepService: mockHK)
        let seeded = try coordinator.bootstrapIfNeeded()

        let settings = SettingsView(appState: seeded.appState, healthKitService: mockHK)
            .modelContainer(container)
        let (window, controller) = E2ETestSupport.host(settings)
        defer { window.isHidden = true }

        let control = E2ETestSupport.findAccessibilityElement(withIdentifier: "settings_goal_control", in: controller.view)
        XCTAssertNotNil(control, "Expected settings_goal_control in SettingsView")

        if let stepper = control as? UIStepper {
            stepper.value += stepper.stepValue
            stepper.sendActions(for: .valueChanged)
            E2ETestSupport.pumpRunLoop(0.1)
        } else if let nsObj = control as? NSObject {
            nsObj.accessibilityIncrement()
            E2ETestSupport.pumpRunLoop(0.1)
        }

        if seeded.appState.dailyStepGoal == 8000,
           let stepper = E2ETestSupport.findControls(in: controller.view).compactMap({ $0 as? UIStepper }).first {
            stepper.value += stepper.stepValue
            stepper.sendActions(for: .valueChanged)
            E2ETestSupport.pumpRunLoop(0.1)
        }

        XCTAssertGreaterThan(
            seeded.appState.dailyStepGoal,
            8000,
            "UI interaction with settings_goal_control must update appState.dailyStepGoal"
        )
        try context.save()

        let reloaded = try ModelContext(container).fetch(FetchDescriptor<AppState>()).first
        XCTAssertEqual(reloaded?.dailyStepGoal, seeded.appState.dailyStepGoal)
        XCTAssertGreaterThan(reloaded?.dailyStepGoal ?? 0, 8000)
    }

    @MainActor
    func test_T1_F18_displaysHealthKitAuthStatusAndRequestAction() throws {
        let container = try E2ETestSupport.makeTestContainer()
        let context = ModelContext(container)
        let mockHK = E2EMockHealthKitStepService()
        mockHK.isHealthDataAvailable = true
        mockHK.authorizationStatusToReturn = .shouldRequest

        let coordinator = StepSyncCoordinator(modelContext: context, stepService: mockHK)
        let seeded = try coordinator.bootstrapIfNeeded()

        let settings = SettingsView(appState: seeded.appState, healthKitService: mockHK)
            .modelContainer(container)
        let (window, controller) = E2ETestSupport.host(settings)
        defer { window.isHidden = true }
        E2ETestSupport.pumpRunLoop(0.15)

        XCTAssertNotNil(E2ETestSupport.findAccessibilityElement(withIdentifier: "settings_healthkit_status", in: controller.view))
        let strings = E2ETestSupport.collectAccessibilityStrings(in: controller.view).joined(separator: " | ")
        XCTAssertTrue(strings.contains("HealthKit") || strings.contains("健康"))
    }

    @MainActor
    func test_T1_F18_displaysCoreMotionAuthStatus() throws {
        let container = try E2ETestSupport.makeTestContainer()
        let context = ModelContext(container)
        let mockHK = E2EMockHealthKitStepService()
        let coordinator = StepSyncCoordinator(modelContext: context, stepService: mockHK)
        let seeded = try coordinator.bootstrapIfNeeded()

        let settingsAuth = SettingsView(
            appState: seeded.appState,
            healthKitService: mockHK,
            motionAuthStatusProvider: { .authorized }
        )
        .modelContainer(container)
        let (authWindow, authController) = E2ETestSupport.host(settingsAuth)
        defer { authWindow.isHidden = true }
        XCTAssertNotNil(E2ETestSupport.findAccessibilityElement(withIdentifier: "settings_coremotion_status", in: authController.view))

        let settingsNotDet = SettingsView(
            appState: seeded.appState,
            healthKitService: mockHK,
            motionAuthStatusProvider: { .notDetermined }
        )
        .modelContainer(container)
        let (notDetWindow, notDetController) = E2ETestSupport.host(settingsNotDet)
        defer { notDetWindow.isHidden = true }
        let authStrings = E2ETestSupport.collectAccessibilityStrings(in: authController.view).joined(separator: " | ")
        let notDetStrings = E2ETestSupport.collectAccessibilityStrings(in: notDetController.view).joined(separator: " | ")
        XCTAssertNotEqual(authStrings, notDetStrings)
    }

    @MainActor
    func test_T1_F18_providesSystemSettingsDeepLink() throws {
        let container = try E2ETestSupport.makeTestContainer()
        let context = ModelContext(container)
        let mockHK = E2EMockHealthKitStepService()
        let coordinator = StepSyncCoordinator(modelContext: context, stepService: mockHK)
        let seeded = try coordinator.bootstrapIfNeeded()

        var openedURL: URL?
        let settings = SettingsView(
            appState: seeded.appState,
            healthKitService: mockHK,
            motionAuthStatusProvider: { .authorized },
            openURLHandler: { openedURL = $0 }
        )
        .modelContainer(container)

        let (window, controller) = E2ETestSupport.host(settings)
        defer { window.isHidden = true }
        XCTAssertTrue(
            E2ETestSupport.activateAccessibilityElement(withIdentifier: "settings_system_settings_btn", in: controller.view)
        )
        E2ETestSupport.pumpRunLoop(0.1)

        XCTAssertEqual(openedURL?.absoluteString, UIApplication.openSettingsURLString)
    }

    @MainActor
    func test_T1_F18_strictlyExcludesForbiddenSettings() throws {
        let container = try E2ETestSupport.makeTestContainer()
        let context = ModelContext(container)
        let mockHK = E2EMockHealthKitStepService()
        let coordinator = StepSyncCoordinator(modelContext: context, stepService: mockHK)
        let seeded = try coordinator.bootstrapIfNeeded()

        let settings = SettingsView(appState: seeded.appState, healthKitService: mockHK)
            .modelContainer(container)
        let (window, controller) = E2ETestSupport.host(settings)
        defer { window.isHidden = true }
        let strings = E2ETestSupport.collectAccessibilityStrings(in: controller.view).joined(separator: " | ")

        let forbiddenLabels = ["通知", "節慶開關", "保持螢幕恆亮", "螢幕恆亮", "省電模式", "重設資料", "清除資料"]
        for forbidden in forbiddenLabels {
            XCTAssertFalse(strings.contains(forbidden), "Forbidden setting '\(forbidden)' found in SettingsView")
        }
    }

    // MARK: - F19: Placeholder Assets.xcassets Contract (7 Tests)

    func test_T1_F19_all7HeroAssetsExistAndLoad() {
        let heroAssets = [
            "hero_hair_back", "hero_leg_back", "hero_arm_back",
            "hero_torso_dress", "hero_leg_front", "hero_head_face", "hero_arm_front"
        ]
        for name in heroAssets {
            XCTAssertNotNil(UIImage(named: name, in: .main, compatibleWith: nil), "Missing \(name)")
            let tex = SKTexture(imageNamed: name)
            XCTAssertGreaterThan(tex.size().width, 1)
            XCTAssertGreaterThan(tex.size().height, 1)
        }
    }

    func test_T1_F19_rabbitEggAssetExistsAndLoads() {
        XCTAssertNotNil(UIImage(named: "pet_rabbit_mix_egg", in: .main, compatibleWith: nil))
        let tex = SKTexture(imageNamed: "pet_rabbit_mix_egg")
        XCTAssertGreaterThan(tex.size().width, 1)
        XCTAssertGreaterThan(tex.size().height, 1)
    }

    func test_T1_F19_all20RabbitStageAssetsExistAndLoad() {
        let stages = ["juvenile", "youth", "prime", "final"]
        let parts = ["body", "head", "leg_back", "leg_front", "tail"]
        var count = 0
        for stage in stages {
            for part in parts {
                let name = "pet_rabbit_mix_\(stage)_\(part)"
                XCTAssertNotNil(UIImage(named: name, in: .main, compatibleWith: nil), "Missing \(name)")
                let tex = SKTexture(imageNamed: name)
                XCTAssertGreaterThan(tex.size().width, 1)
                XCTAssertGreaterThan(tex.size().height, 1)
                count += 1
            }
        }
        XCTAssertEqual(count, 20)
    }

    func test_T1_F19_all3BackgroundAssetsExistAndLoad() {
        for name in ["bg_far", "bg_mid", "bg_fore"] {
            XCTAssertNotNil(UIImage(named: name, in: .main, compatibleWith: nil), "Missing \(name)")
            let tex = SKTexture(imageNamed: name)
            XCTAssertGreaterThan(tex.size().width, 1)
            XCTAssertGreaterThan(tex.size().height, 1)
        }
    }

    func test_T1_F19_all3DecemberHolidayAssetsExistAndLoad() {
        for name in ["holiday_christmas_particle", "holiday_christmas_prop_1", "holiday_christmas_prop_2"] {
            XCTAssertNotNil(UIImage(named: name, in: .main, compatibleWith: nil), "Missing \(name)")
            let tex = SKTexture(imageNamed: name)
            XCTAssertGreaterThan(tex.size().width, 1)
            XCTAssertGreaterThan(tex.size().height, 1)
        }
    }

    func test_T1_F19_totalAssetCatalogCountIsExact36() {
        let assetsRoot = RepoAuditHelper.repoRootURL().appendingPathComponent("PetWalk/Resources/Assets.xcassets")
        let discovered = RepoAuditHelper.findImagesetDirectories(under: assetsRoot)
        XCTAssertEqual(RepoAuditHelper.requiredAssetNames.count, 36)
        XCTAssertEqual(discovered.count, 36)
        for name in RepoAuditHelper.requiredAssetNames {
            XCTAssertNotNil(discovered[name], "Missing .imageset on disk: \(name)")
        }
    }

    @MainActor
    func test_T1_F19_walkSceneLoadsAllTexturesWithoutPlaceholderFallback() {
        let (_, scene) = E2ETestSupport.makeHostedWalkScene()

        let decDay = HolidayTheme.theme(
            for: E2ETestSupport.makeDate(year: 2026, month: 12, day: 20, hour: 14),
            calendar: E2ETestSupport.taipeiCalendar
        )
        let stepsByStage = [0, 2000, 9000, 20000, 35000]

        for steps in stepsByStage {
            let rabbit = PetRecord(
                id: UUID(),
                breedId: "rabbit_mix",
                species: "rabbit",
                tierLevel: 0,
                slotType: "ground",
                accumulatedSteps: steps,
                createdAt: Date()
            )
            scene.update(motionState: .walk, holidayTheme: decDay, activePet: rabbit)
            verifyAllSpriteTexturesValid(in: scene)
        }
    }

    private func verifyAllSpriteTexturesValid(in node: SKNode) {
        if let sprite = node as? SKSpriteNode, let tex = sprite.texture {
            XCTAssertGreaterThan(tex.size().width, 1.0, "Invalid texture width on \(sprite.name ?? "unnamed")")
            XCTAssertGreaterThan(tex.size().height, 1.0, "Invalid texture height on \(sprite.name ?? "unnamed")")
        }
        for child in node.children {
            verifyAllSpriteTexturesValid(in: child)
        }
    }
}
