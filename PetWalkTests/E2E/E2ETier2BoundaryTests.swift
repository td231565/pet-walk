import XCTest
import SwiftUI
import SwiftData
import SpriteKit
import HealthKit
import CoreMotion
import UIKit
import ImageIO
@testable import PetWalk

final class E2ETier2BoundaryTests: XCTestCase {

    // MARK: - Private Helpers

    private func repoRoot() -> URL {
        RepoAuditHelper.repoRootURL()
    }

    private func petWalkSourceFiles() throws -> [URL] {
        let petWalkDir = repoRoot().appendingPathComponent("PetWalk", isDirectory: true)
        let fm = FileManager.default
        guard let enumerator = fm.enumerator(at: petWalkDir, includingPropertiesForKeys: nil) else {
            return []
        }
        var result: [URL] = []
        for case let fileURL as URL in enumerator {
            if fileURL.pathExtension == "swift" {
                result.append(fileURL)
            }
        }
        return result
    }

    private func readInfoPlist() throws -> [String: Any] {
        let plistURL = repoRoot().appendingPathComponent("PetWalk/Info.plist")
        let data = try Data(contentsOf: plistURL)
        let obj = try PropertyListSerialization.propertyList(from: data, format: nil)
        return try XCTUnwrap(obj as? [String: Any], "Info.plist should parse as dictionary")
    }

    private func readEntitlements() throws -> [String: Any] {
        let entURL = repoRoot().appendingPathComponent("PetWalk/PetWalk.entitlements")
        let data = try Data(contentsOf: entURL)
        let obj = try PropertyListSerialization.propertyList(from: data, format: nil)
        return try XCTUnwrap(obj as? [String: Any], "PetWalk.entitlements should parse as dictionary")
    }

    private func findImagesets(namedSet: Set<String>) -> [String: URL] {
        let assetsRoot = repoRoot().appendingPathComponent("PetWalk/Resources/Assets.xcassets", isDirectory: true)
        let fm = FileManager.default
        guard let enumerator = fm.enumerator(at: assetsRoot, includingPropertiesForKeys: [.isDirectoryKey]) else {
            return [:]
        }
        var found: [String: URL] = [:]
        for case let url as URL in enumerator {
            if url.pathExtension == "imageset" {
                let name = url.deletingPathExtension().lastPathComponent
                if namedSet.contains(name) {
                    found[name] = url
                }
            }
        }
        return found
    }

    @MainActor
    private func totalDescendantCount(of node: SKNode) -> Int {
        node.children.reduce(node.children.count) { partial, child in
            partial + totalDescendantCount(of: child)
        }
    }

    @MainActor
    private func measureForeScrollDistance(scene: WalkScene, frames: Int, dt: TimeInterval, startTime: inout TimeInterval) -> CGFloat {
        guard let bgFore = scene.childNode(withName: "bg_fore"), !bgFore.children.isEmpty else {
            return 0
        }
        var total: CGFloat = 0
        var prevXs = bgFore.children.map { $0.position.x }
        for _ in 0..<frames {
            startTime += dt
            scene.update(startTime)
            let newXs = bgFore.children.map { $0.position.x }
            let deltas = zip(prevXs, newXs).compactMap { prev, curr -> CGFloat? in
                let d = prev - curr
                // Ignore wrap jumps where tile resets across screen
                return (d >= 0 && d < 200) ? d : nil
            }
            if let stepDelta = deltas.first {
                total += stepDelta
            }
            prevXs = newXs
        }
        return total
    }

    @MainActor
    private func findControls(in root: UIView) -> [UIControl] {
        var controls: [UIControl] = []
        if let ctrl = root as? UIControl {
            controls.append(ctrl)
        }
        for sub in root.subviews {
            controls.append(contentsOf: findControls(in: sub))
        }
        return controls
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

    // MARK: - F1: Pure-Native iOS 17 App + Test Target (5 Boundary/Negative Tests)

    func test_T2_F1_deploymentTargetNeverBelowIOS17() throws {
        let pbxprojURL = repoRoot().appendingPathComponent("PetWalk.xcodeproj/project.pbxproj")
        let pbxproj = try String(contentsOf: pbxprojURL, encoding: .utf8)
        let pattern = #"IPHONEOS_DEPLOYMENT_TARGET\s*=\s*([0-9]+(?:\.[0-9]+)?)"#
        let regex = try NSRegularExpression(pattern: pattern)
        let range = NSRange(pbxproj.startIndex..., in: pbxproj)
        let matches = regex.matches(in: pbxproj, range: range)
        XCTAssertFalse(matches.isEmpty, "project.pbxproj must declare IPHONEOS_DEPLOYMENT_TARGET")
        for match in matches {
            if let versionRange = Range(match.range(at: 1), in: pbxproj) {
                let versionStr = String(pbxproj[versionRange])
                let major = Int(versionStr.split(separator: ".").first ?? "0") ?? 0
                XCTAssertGreaterThanOrEqual(major, 17, "Deployment target \(versionStr) must be >= 17.0")
            }
        }
    }

    func test_T2_F1_zeroThirdPartyPackageManagersOrDependencies() throws {
        let fm = FileManager.default
        let root = repoRoot()
        for forbiddenFile in ["Package.swift", "Package.resolved", "Podfile", "Podfile.lock", "Cartfile", "Cartfile.resolved"] {
            XCTAssertFalse(
                fm.fileExists(atPath: root.appendingPathComponent(forbiddenFile).path),
                "Forbidden third-party dependency file found: \(forbiddenFile)"
            )
        }
        let pbxproj = try String(contentsOf: root.appendingPathComponent("PetWalk.xcodeproj/project.pbxproj"), encoding: .utf8)
        XCTAssertFalse(pbxproj.contains("XCRemoteSwiftPackageReference"))
        XCTAssertFalse(pbxproj.contains("XCSwiftPackageProductDependency"))
        XCTAssertFalse(pbxproj.contains("XCLocalSwiftPackageReference"))
    }

    func test_T2_F1_zeroForbiddenSystemFrameworkImports() throws {
        let forbiddenImports = ["CoreLocation", "EventKit", "UserNotifications", "WeatherKit", "Contacts", "PhotosUI", "AdSupport"]
        let files = try petWalkSourceFiles()
        XCTAssertFalse(files.isEmpty, "Expected Swift source files in PetWalk/")
        for file in files {
            let content = RepoAuditHelper.stripSwiftComments(from: try String(contentsOf: file, encoding: .utf8))
            for line in content.components(separatedBy: .newlines) {
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                guard trimmed.hasPrefix("import ") else { continue }
                for forbidden in forbiddenImports {
                    XCTAssertFalse(
                        trimmed == "import \(forbidden)" || trimmed.hasPrefix("import \(forbidden)."),
                        "Forbidden import '\(forbidden)' in \(file.lastPathComponent)"
                    )
                }
            }
        }
    }

    func test_T2_F1_zeroExternalNetworkOrWeatherApiCalls() throws {
        let forbiddenTokens = ["URLSession", "URLRequest", "NWConnection", "open-meteo", "WeatherKit"]
        let files = try petWalkSourceFiles()
        XCTAssertFalse(files.isEmpty)
        for file in files {
            let content = RepoAuditHelper.stripSwiftComments(from: try String(contentsOf: file, encoding: .utf8))
            for token in forbiddenTokens {
                XCTAssertFalse(content.contains(token), "Forbidden networking/weather token '\(token)' in \(file.lastPathComponent)")
            }
        }
    }

    @MainActor
    func test_T2_F1_multipleInMemoryContainersAreMutuallyIsolated() async throws {
        let containerA = try E2ETestSupport.makeTestContainer()
        let containerB = try E2ETestSupport.makeTestContainer()
        let clock = MutableClock(E2ETestSupport.makeDate(year: 2025, month: 12, day: 1, hour: 10))
        let mockA = E2EMockHealthKitStepService()
        let mockB = E2EMockHealthKitStepService()
        let todayKey = E2ETestSupport.dateKey(for: clock.now)

        let coordA = StepSyncCoordinator(modelContext: ModelContext(containerA), stepService: mockA, calendar: E2ETestSupport.taipeiCalendar, nowProvider: clock.nowProvider)
        let coordB = StepSyncCoordinator(modelContext: ModelContext(containerB), stepService: mockB, calendar: E2ETestSupport.taipeiCalendar, nowProvider: clock.nowProvider)

        _ = try coordA.bootstrapIfNeeded()
        _ = try coordB.bootstrapIfNeeded()

        mockA.setSteps(1000, for: todayKey)
        try await coordA.syncNow()
        mockA.setSteps(1500, for: todayKey)
        try await coordA.syncNow()

        let checkB = ModelContext(containerB)
        let statesB = try checkB.fetch(FetchDescriptor<AppState>())
        let petsB = try checkB.fetch(FetchDescriptor<PetRecord>())
        XCTAssertEqual(statesB.count, 1)
        XCTAssertEqual(petsB.count, 1)
        XCTAssertEqual(statesB.first?.totalLifetimeSteps, 0)
        XCTAssertEqual(petsB.first?.accumulatedSteps, 0)
    }

    // MARK: - F2: Minimal Permission Footprint (5 Boundary/Negative Tests)

    func test_T2_F2_rejectsAllLocationPlistKeys() throws {
        let plist = try readInfoPlist()
        let bundleDict = Bundle.main.infoDictionary ?? [:]
        let forbiddenKeys = [
            "NSLocationWhenInUseUsageDescription",
            "NSLocationAlwaysAndWhenInUseUsageDescription",
            "NSLocationAlwaysUsageDescription",
            "NSLocationUsageDescription",
            "NSLocationTemporaryUsageDescriptionDictionary"
        ]
        for key in forbiddenKeys {
            XCTAssertNil(plist[key], "Info.plist must not contain \(key)")
            XCTAssertNil(bundleDict[key], "Bundle.main.infoDictionary must not contain \(key)")
        }
    }

    func test_T2_F2_rejectsCalendarRemindersContactsAndNotificationPlistKeys() throws {
        let plist = try readInfoPlist()
        let bundleDict = Bundle.main.infoDictionary ?? [:]
        let forbiddenKeys = [
            "NSCalendarsUsageDescription",
            "NSCalendarsFullAccessUsageDescription",
            "NSCalendarsWriteOnlyAccessUsageDescription",
            "NSRemindersUsageDescription",
            "NSContactsUsageDescription"
        ]
        for key in forbiddenKeys {
            XCTAssertNil(plist[key], "Info.plist must not contain \(key)")
            XCTAssertNil(bundleDict[key], "Bundle must not contain \(key)")
        }
        for source in [plist, bundleDict] {
            if let bgModes = source["UIBackgroundModes"] as? [String] {
                XCTAssertFalse(bgModes.contains("remote-notification"))
                XCTAssertFalse(bgModes.contains("location"))
            }
        }
    }

    func test_T2_F2_rejectsHealthKitWritePermissionKey() throws {
        let plist = try readInfoPlist()
        let bundleDict = Bundle.main.infoDictionary ?? [:]
        XCTAssertNil(plist["NSHealthUpdateUsageDescription"])
        XCTAssertNil(bundleDict["NSHealthUpdateUsageDescription"])

        let hkServiceURL = repoRoot().appendingPathComponent("PetWalk/Services/HealthKitStepService.swift")
        let source = RepoAuditHelper.stripSwiftComments(from: try String(contentsOf: hkServiceURL, encoding: .utf8))
        XCTAssertFalse(source.contains("HKQuantityType.workoutType()"), "Should not request write types")
        // Verify requestAuthorization(toShare:) is read-only (nil or empty share set)
        XCTAssertTrue(
            source.contains("toShare: nil")
                || source.contains("toShare: []")
                || source.contains("toShare: Set()")
                || source.contains("toShare: Set<HKSampleType>()"),
            "HealthKitStepService must pass nil or empty share set to requestAuthorization(toShare:read:)"
        )
    }

    func test_T2_F2_rejectsForbiddenEntitlementCapabilities() throws {
        let entitlements = try readEntitlements()
        XCTAssertEqual(entitlements["com.apple.developer.healthkit"] as? Bool, true)
        XCTAssertNil(entitlements["aps-environment"])
        XCTAssertNil(entitlements["com.apple.developer.icloud-container-identifiers"])
        for key in entitlements.keys {
            XCTAssertFalse(key.contains("location"), "Forbidden location entitlement: \(key)")
        }
    }

    func test_T2_F2_usageDescriptionsMeetMinimumContentQuality() throws {
        let plist = try readInfoPlist()
        let placeholders = ["TODO", "TBD", "FIXME", "placeholder"]
        for key in ["NSHealthShareUsageDescription", "NSMotionUsageDescription"] {
            let desc = try XCTUnwrap(plist[key] as? String, "Missing \(key)").trimmingCharacters(in: .whitespacesAndNewlines)
            XCTAssertGreaterThanOrEqual(desc.count, 10, "\(key) too short")
            for token in placeholders {
                XCTAssertFalse(desc.localizedCaseInsensitiveContains(token), "\(key) contains placeholder '\(token)'")
            }
        }
    }

    // MARK: - F3: AppState Singleton Persistence (5 Boundary/Negative Tests)

    @MainActor
    func test_T2_F3_repeatedBootstrapIdempotenceTenIterations() throws {
        let container = try E2ETestSupport.makeTestContainer()
        let context = ModelContext(container)
        let coordinator = StepSyncCoordinator(modelContext: context, stepService: E2EMockHealthKitStepService(), calendar: E2ETestSupport.taipeiCalendar)

        var firstAppStateId: String?
        var firstPetId: UUID?
        for _ in 0..<10 {
            let seeded = try coordinator.bootstrapIfNeeded()
            if firstAppStateId == nil {
                firstAppStateId = seeded.appState.id
                firstPetId = seeded.activePet.id
            } else {
                XCTAssertEqual(seeded.appState.id, firstAppStateId)
                XCTAssertEqual(seeded.activePet.id, firstPetId)
            }
        }
        XCTAssertEqual(try context.fetch(FetchDescriptor<AppState>()).count, 1)
        XCTAssertEqual(try context.fetch(FetchDescriptor<PetRecord>()).count, 1)
    }

    @MainActor
    func test_T2_F3_dailyStepGoalBoundaryLowAndHighValues() throws {
        let container = try E2ETestSupport.makeTestContainer()
        let context = ModelContext(container)
        let coordinator = StepSyncCoordinator(modelContext: context, stepService: E2EMockHealthKitStepService(), calendar: E2ETestSupport.taipeiCalendar)
        let (appState, _) = try coordinator.bootstrapIfNeeded()

        appState.dailyStepGoal = 1000
        try context.save()
        let reloadLow = try ModelContext(container).fetch(FetchDescriptor<AppState>())
        XCTAssertEqual(reloadLow.first?.dailyStepGoal, 1000)

        appState.dailyStepGoal = 100_000
        try context.save()
        let reloadHigh = try ModelContext(container).fetch(FetchDescriptor<AppState>())
        XCTAssertEqual(reloadHigh.first?.dailyStepGoal, 100_000)
    }

    @MainActor
    func test_T2_F3_totalLifetimeStepsHighMagnitudeUncapped() async throws {
        let container = try E2ETestSupport.makeTestContainer()
        let context = ModelContext(container)
        let clock = MutableClock(E2ETestSupport.makeDate(year: 2025, month: 12, day: 1))
        let mock = E2EMockHealthKitStepService()
        let todayKey = E2ETestSupport.dateKey(for: clock.now)
        let coordinator = StepSyncCoordinator(modelContext: context, stepService: mock, calendar: E2ETestSupport.taipeiCalendar, nowProvider: clock.nowProvider)

        let (appState, _) = try coordinator.bootstrapIfNeeded()
        mock.setSteps(1000, for: todayKey)
        try await coordinator.syncNow()

        appState.totalLifetimeSteps = 10_000_000
        try context.save()

        mock.setSteps(1500, for: todayKey)
        try await coordinator.syncNow()

        let reloaded = try ModelContext(container).fetch(FetchDescriptor<AppState>()).first
        XCTAssertEqual(reloaded?.totalLifetimeSteps, 10_000_500)
    }

    @MainActor
    func test_T2_F3_unestablishedBaselineFlagRemainsFalseUntilFirstSync() throws {
        let container = try E2ETestSupport.makeTestContainer()
        let context = ModelContext(container)
        let clock = MutableClock(E2ETestSupport.makeDate(year: 2025, month: 12, day: 1))
        let mock = E2EMockHealthKitStepService()
        mock.setSteps(4200, for: E2ETestSupport.dateKey(for: clock.now))
        let coordinator = StepSyncCoordinator(modelContext: context, stepService: mock, calendar: E2ETestSupport.taipeiCalendar, nowProvider: clock.nowProvider)

        let (appState, _) = try coordinator.bootstrapIfNeeded()
        XCTAssertFalse(appState.hasEstablishedBaseline)
        XCTAssertEqual(appState.lastSyncedDaySteps, 0)
        XCTAssertEqual(appState.totalLifetimeSteps, 0)
    }

    @MainActor
    func test_T2_F3_missingAppStateWithExistingPetRecoversCleanly() throws {
        let container = try E2ETestSupport.makeTestContainer()
        let context = ModelContext(container)
        let coordinator = StepSyncCoordinator(modelContext: context, stepService: E2EMockHealthKitStepService(), calendar: E2ETestSupport.taipeiCalendar)
        let (initialState, initialPet) = try coordinator.bootstrapIfNeeded()
        initialPet.accumulatedSteps = 700
        context.delete(initialState)
        try context.save()

        let (recoveredState, recoveredPet) = try coordinator.bootstrapIfNeeded()
        XCTAssertEqual(recoveredState.id, "singleton")
        XCTAssertEqual(recoveredState.activePetId, initialPet.id)
        XCTAssertEqual(recoveredPet.id, initialPet.id)
        XCTAssertEqual(recoveredPet.accumulatedSteps, 700)
        XCTAssertEqual(try context.fetch(FetchDescriptor<PetRecord>()).count, 1)
    }

    // MARK: - F4: PetRecord Persistence & v1 Seed (5 Boundary/Negative Tests)

    func test_T2_F4_negativeAccumulatedStepsResolvesSafelyToEgg() {
        let petMinusOne = PetRecord(id: UUID(), breedId: "rabbit_mix", species: "rabbit", tierLevel: 0, slotType: "ground", accumulatedSteps: -1, createdAt: Date())
        let petMinus500 = PetRecord(id: UUID(), breedId: "rabbit_mix", species: "rabbit", tierLevel: 0, slotType: "ground", accumulatedSteps: -500, createdAt: Date())
        XCTAssertEqual(petMinusOne.growthStage, .egg)
        XCTAssertEqual(petMinus500.growthStage, .egg)
    }

    func test_T2_F4_unknownBreedIdDisplayNameFallsBackNonEmpty() {
        let dragon = PetRecord(id: UUID(), breedId: "unknown_dragon", species: "dragon", tierLevel: 0, slotType: "ground", accumulatedSteps: 0, createdAt: Date())
        XCTAssertFalse(dragon.displayName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
    }

    @MainActor
    func test_T2_F4_millionAccumulatedStepsPreservedWithoutCap() async throws {
        let container = try E2ETestSupport.makeTestContainer()
        let context = ModelContext(container)
        let clock = MutableClock(E2ETestSupport.makeDate(year: 2025, month: 12, day: 1))
        let mock = E2EMockHealthKitStepService()
        let key = E2ETestSupport.dateKey(for: clock.now)
        let coordinator = StepSyncCoordinator(modelContext: context, stepService: mock, calendar: E2ETestSupport.taipeiCalendar, nowProvider: clock.nowProvider)
        let (_, pet) = try coordinator.bootstrapIfNeeded()

        mock.setSteps(0, for: key)
        try await coordinator.syncNow()
        mock.setSteps(1_000_000, for: key)
        try await coordinator.syncNow()

        let reloaded = try XCTUnwrap(ModelContext(container).fetch(FetchDescriptor<PetRecord>()).first(where: { $0.id == pet.id }))
        XCTAssertEqual(reloaded.accumulatedSteps, 1_000_000)
        XCTAssertEqual(reloaded.growthStage, .final)
    }

    @MainActor
    func test_T2_F4_bootstrapDoesNotDuplicateOrResetExistingPetSteps() throws {
        let container = try E2ETestSupport.makeTestContainer()
        let context1 = ModelContext(container)
        let coord1 = StepSyncCoordinator(modelContext: context1, stepService: E2EMockHealthKitStepService(), calendar: E2ETestSupport.taipeiCalendar)
        let (_, pet1) = try coord1.bootstrapIfNeeded()
        pet1.accumulatedSteps = 2500
        try context1.save()

        let context2 = ModelContext(container)
        let coord2 = StepSyncCoordinator(modelContext: context2, stepService: E2EMockHealthKitStepService(), calendar: E2ETestSupport.taipeiCalendar)
        let (_, pet2) = try coord2.bootstrapIfNeeded()

        XCTAssertEqual(pet2.id, pet1.id)
        XCTAssertEqual(pet2.accumulatedSteps, 2500)
        XCTAssertEqual(try context2.fetch(FetchDescriptor<PetRecord>()).count, 1)
    }

    func test_T2_F4_allV1AndReservedBreedsResolveExpectedDisplayNames() {
        let rabbit = PetRecord(id: UUID(), breedId: "rabbit_mix", species: "rabbit", tierLevel: 0, slotType: "ground", accumulatedSteps: 0, createdAt: Date())
        let cat = PetRecord(id: UUID(), breedId: "cat_mix", species: "cat", tierLevel: 0, slotType: "ground", accumulatedSteps: 0, createdAt: Date())
        let dog = PetRecord(id: UUID(), breedId: "dog_mix", species: "dog", tierLevel: 0, slotType: "ground", accumulatedSteps: 0, createdAt: Date())
        XCTAssertEqual(rabbit.displayName, "米克斯兔")
        XCTAssertEqual(cat.displayName, "米克斯貓")
        XCTAssertEqual(dog.displayName, "米克斯狗")
    }

    // MARK: - F5: GrowthStage Derivation (5 Boundary/Negative Tests)

    func test_T2_F5_negativeAndZeroStepsClampToEggZeroProgress() {
        for value in [Int.min / 2, -1000, -1, 0] {
            XCTAssertEqual(GrowthStage.stage(for: value), .egg)
            let p = GrowthStage.progress(for: value)
            XCTAssertFalse(p.isNaN)
            XCTAssertEqual(p, 0.0, accuracy: 1e-9)
        }
    }

    func test_T2_F5_eggToJuvenileBoundaryTriple() {
        XCTAssertEqual(GrowthStage.stage(for: 1499), .egg)
        XCTAssertEqual(GrowthStage.progress(for: 1499), 1499.0 / 1500.0, accuracy: 1e-6)
        XCTAssertEqual(GrowthStage.stage(for: 1500), .egg)
        XCTAssertEqual(GrowthStage.progress(for: 1500), 1.0, accuracy: 1e-6)
        XCTAssertEqual(GrowthStage.stage(for: 1501), .juvenile)
        XCTAssertEqual(GrowthStage.progress(for: 1501), 1.0 / 6500.0, accuracy: 1e-6)
    }

    func test_T2_F5_juvenileToYouthBoundaryTriple() {
        XCTAssertEqual(GrowthStage.stage(for: 7999), .juvenile)
        XCTAssertEqual(GrowthStage.progress(for: 7999), 6499.0 / 6500.0, accuracy: 1e-6)
        XCTAssertEqual(GrowthStage.stage(for: 8000), .juvenile)
        XCTAssertEqual(GrowthStage.progress(for: 8000), 1.0, accuracy: 1e-6)
        XCTAssertEqual(GrowthStage.stage(for: 8001), .youth)
        XCTAssertEqual(GrowthStage.progress(for: 8001), 1.0 / 11000.0, accuracy: 1e-6)
    }

    func test_T2_F5_youthToPrimeBoundaryTriple() {
        XCTAssertEqual(GrowthStage.stage(for: 18999), .youth)
        XCTAssertEqual(GrowthStage.progress(for: 18999), 10999.0 / 11000.0, accuracy: 1e-6)
        XCTAssertEqual(GrowthStage.stage(for: 19000), .youth)
        XCTAssertEqual(GrowthStage.progress(for: 19000), 1.0, accuracy: 1e-6)
        XCTAssertEqual(GrowthStage.stage(for: 19001), .prime)
        XCTAssertEqual(GrowthStage.progress(for: 19001), 1.0 / 15000.0, accuracy: 1e-6)
    }

    func test_T2_F5_primeToFinalBoundaryAndExtremeLargeValues() {
        XCTAssertEqual(GrowthStage.stage(for: 33999), .prime)
        XCTAssertEqual(GrowthStage.progress(for: 33999), 14999.0 / 15000.0, accuracy: 1e-6)
        XCTAssertEqual(GrowthStage.stage(for: 34000), .prime)
        XCTAssertEqual(GrowthStage.progress(for: 34000), 1.0, accuracy: 1e-6)
        for finalVal in [34001, Int.max / 2, Int.max] {
            XCTAssertEqual(GrowthStage.stage(for: finalVal), .final)
            XCTAssertEqual(GrowthStage.progress(for: finalVal), 1.0, accuracy: 1e-6)
        }
    }

    // MARK: - F6: HolidayTheme Static Month Table (5 Boundary/Negative Tests)

    func test_T2_F6_outOfRangeMonthsReturnNil() {
        for invalid in [Int.min, -12, -1, 0, 13, 100, Int.max] {
            XCTAssertNil(HolidayTheme.theme(forMonth: invalid), "Month \(invalid) should return nil")
        }
    }

    func test_T2_F6_monthsAdjacentToDecemberReturnNil() {
        XCTAssertNil(HolidayTheme.theme(forMonth: 11))
        XCTAssertEqual(HolidayTheme.theme(forMonth: 12)?.id, "christmas")
        XCTAssertNil(HolidayTheme.theme(forMonth: 1))
    }

    func test_T2_F6_leapDayFebruaryResolvesIdenticallyToCommonFebruary() {
        let cal = E2ETestSupport.taipeiCalendar
        let leapDay = E2ETestSupport.makeDate(year: 2024, month: 2, day: 29, calendar: cal)
        let commonFebEnd = E2ETestSupport.makeDate(year: 2025, month: 2, day: 28, calendar: cal)
        let leapTheme = HolidayTheme.theme(forMonth: cal.component(.month, from: leapDay))
        let commonTheme = HolidayTheme.theme(forMonth: cal.component(.month, from: commonFebEnd))
        XCTAssertNotNil(leapTheme)
        XCTAssertEqual(leapTheme, commonTheme)
    }

    func test_T2_F6_allSevenHolidayThemesHaveNonEmptyMetadata() {
        for month in [2, 4, 5, 6, 9, 10, 12] {
            let theme = HolidayTheme.theme(forMonth: month)
            XCTAssertNotNil(theme, "Expected HolidayTheme for month \(month)")
            XCTAssertFalse(theme?.id.isEmpty ?? true)
            XCTAssertFalse(theme?.displayName.isEmpty ?? true)
            XCTAssertEqual(theme?.month, month)
        }
    }

    func test_T2_F6_midnightMonthRolloverNovToDecToJan() {
        let cal = E2ETestSupport.taipeiCalendar
        let novEnd = E2ETestSupport.makeDate(year: 2025, month: 11, day: 30, hour: 23, minute: 59, second: 59, calendar: cal)
        let decStart = E2ETestSupport.makeDate(year: 2025, month: 12, day: 1, hour: 0, minute: 0, second: 0, calendar: cal)
        let decEnd = E2ETestSupport.makeDate(year: 2025, month: 12, day: 31, hour: 23, minute: 59, second: 59, calendar: cal)
        let janStart = E2ETestSupport.makeDate(year: 2026, month: 1, day: 1, hour: 0, minute: 0, second: 0, calendar: cal)

        XCTAssertNil(HolidayTheme.theme(forMonth: cal.component(.month, from: novEnd)))
        XCTAssertEqual(HolidayTheme.theme(forMonth: cal.component(.month, from: decStart))?.id, "christmas")
        XCTAssertEqual(HolidayTheme.theme(forMonth: cal.component(.month, from: decEnd))?.id, "christmas")
        XCTAssertNil(HolidayTheme.theme(forMonth: cal.component(.month, from: janStart)))
    }

    // MARK: - F7: HealthKitStepService (5 Boundary/Negative Tests)

    @MainActor
    func test_T2_F7_healthDataUnavailableHandledGracefully() async throws {
        let container = try E2ETestSupport.makeTestContainer()
        let context = ModelContext(container)
        let mock = E2EMockHealthKitStepService()
        mock.isHealthDataAvailable = false
        let coordinator = StepSyncCoordinator(modelContext: context, stepService: mock, calendar: E2ETestSupport.taipeiCalendar)
        let (appState, pet) = try coordinator.bootstrapIfNeeded()

        do {
            try await coordinator.syncNow()
        } catch {
            // Throwing or handling gracefully is acceptable
        }
        XCTAssertEqual(appState.totalLifetimeSteps, 0)
        XCTAssertEqual(pet.accumulatedSteps, 0)
        XCTAssertFalse(coordinator.isSyncing)
    }

    @MainActor
    func test_T2_F7_fetchErrorResetsSyncingFlagAndPreservesState() async throws {
        let container = try E2ETestSupport.makeTestContainer()
        let context = ModelContext(container)
        let clock = MutableClock(E2ETestSupport.makeDate(year: 2025, month: 12, day: 1))
        let key = E2ETestSupport.dateKey(for: clock.now)
        let mock = E2EMockHealthKitStepService()
        let coordinator = StepSyncCoordinator(modelContext: context, stepService: mock, calendar: E2ETestSupport.taipeiCalendar, nowProvider: clock.nowProvider)
        let (appState, pet) = try coordinator.bootstrapIfNeeded()

        mock.setSteps(4200, for: key)
        try await coordinator.syncNow()
        mock.setSteps(4500, for: key)
        try await coordinator.syncNow()
        XCTAssertEqual(pet.accumulatedSteps, 300)

        mock.fetchError = E2ETestError.hkDenied
        var didThrow = false
        do {
            try await coordinator.syncNow()
        } catch {
            didThrow = true
        }
        XCTAssertTrue(didThrow || coordinator.lastSyncErrorMessage != nil)
        XCTAssertFalse(coordinator.isSyncing)
        XCTAssertEqual(pet.accumulatedSteps, 300)
        XCTAssertEqual(appState.lastSyncedDaySteps, 4500)
    }

    @MainActor
    func test_T2_F7_zeroStepDayProducesZeroDeltaWithoutError() async throws {
        let container = try E2ETestSupport.makeTestContainer()
        let context = ModelContext(container)
        let clock = MutableClock(E2ETestSupport.makeDate(year: 2025, month: 12, day: 1))
        let key = E2ETestSupport.dateKey(for: clock.now)
        let mock = E2EMockHealthKitStepService()
        let coordinator = StepSyncCoordinator(modelContext: context, stepService: mock, calendar: E2ETestSupport.taipeiCalendar, nowProvider: clock.nowProvider)
        let (appState, pet) = try coordinator.bootstrapIfNeeded()

        mock.setSteps(0, for: key)
        try await coordinator.syncNow()
        try await coordinator.syncNow()

        XCTAssertEqual(pet.accumulatedSteps, 0)
        XCTAssertEqual(appState.totalLifetimeSteps, 0)
        XCTAssertEqual(appState.lastSyncedDaySteps, 0)
        XCTAssertNil(coordinator.lastSyncErrorMessage)
    }

    @MainActor
    func test_T2_F7_negativeMockStepsSanitizedToZero() async throws {
        let container = try E2ETestSupport.makeTestContainer()
        let context = ModelContext(container)
        let clock = MutableClock(E2ETestSupport.makeDate(year: 2025, month: 12, day: 1))
        let key = E2ETestSupport.dateKey(for: clock.now)
        let mock = E2EMockHealthKitStepService()
        let coordinator = StepSyncCoordinator(modelContext: context, stepService: mock, calendar: E2ETestSupport.taipeiCalendar, nowProvider: clock.nowProvider)
        let (appState, pet) = try coordinator.bootstrapIfNeeded()

        mock.setSteps(1000, for: key)
        try await coordinator.syncNow()
        mock.setSteps(-50, for: key)
        try await coordinator.syncNow()

        XCTAssertEqual(pet.accumulatedSteps, 0)
        XCTAssertEqual(appState.lastSyncedDaySteps, 1000)
    }

    @MainActor
    func test_T2_F7_midnightBoundaryQueriesExactLocalCalendarDay() async throws {
        let container = try E2ETestSupport.makeTestContainer()
        let context = ModelContext(container)
        let cal = E2ETestSupport.taipeiCalendar
        let beforeMidnight = E2ETestSupport.makeDate(year: 2025, month: 12, day: 1, hour: 23, minute: 59, second: 59, calendar: cal)
        let afterMidnight = E2ETestSupport.makeDate(year: 2025, month: 12, day: 2, hour: 0, minute: 0, second: 0, calendar: cal)
        let clock = MutableClock(beforeMidnight)
        let mock = E2EMockHealthKitStepService(calendar: cal)
        mock.setSteps(5000, for: "2025-12-01")
        mock.setSteps(120, for: "2025-12-02")

        let coordinator = StepSyncCoordinator(modelContext: context, stepService: mock, calendar: cal, nowProvider: clock.nowProvider)
        _ = try coordinator.bootstrapIfNeeded()
        try await coordinator.syncNow()
        XCTAssertEqual(mock.fetchedDateKeys, ["2025-12-01"])

        mock.resetHistory()
        mock.setSteps(5100, for: "2025-12-01")
        clock.now = afterMidnight
        try await coordinator.syncNow()

        XCTAssertTrue(mock.fetchedDateKeys.contains("2025-12-01"))
        XCTAssertTrue(mock.fetchedDateKeys.contains("2025-12-02"))
    }

    // MARK: - F8: StepSyncCoordinator Daily Delta Sync (5 Boundary/Negative Tests)

    @MainActor
    func test_T2_F8_lowerHealthKitValueDoesNotDeductOrLowerWatermark() async throws {
        let container = try E2ETestSupport.makeTestContainer()
        let context = ModelContext(container)
        let clock = MutableClock(E2ETestSupport.makeDate(year: 2025, month: 12, day: 1))
        let key = E2ETestSupport.dateKey(for: clock.now)
        let mock = E2EMockHealthKitStepService()
        let coordinator = StepSyncCoordinator(modelContext: context, stepService: mock, calendar: E2ETestSupport.taipeiCalendar, nowProvider: clock.nowProvider)
        let (appState, pet) = try coordinator.bootstrapIfNeeded()

        mock.setSteps(4200, for: key)
        try await coordinator.syncNow()
        mock.setSteps(4850, for: key)
        try await coordinator.syncNow()
        XCTAssertEqual(pet.accumulatedSteps, 650)

        mock.setSteps(4800, for: key)
        try await coordinator.syncNow()
        XCTAssertEqual(pet.accumulatedSteps, 650)
        XCTAssertEqual(appState.totalLifetimeSteps, 650)
        XCTAssertEqual(appState.lastSyncedDaySteps, 4850)

        mock.setSteps(4900, for: key)
        try await coordinator.syncNow()
        XCTAssertEqual(pet.accumulatedSteps, 700)
        XCTAssertEqual(appState.totalLifetimeSteps, 700)
        XCTAssertEqual(appState.lastSyncedDaySteps, 4900)
    }

    @MainActor
    func test_T2_F8_repeatedIdenticalSyncIsStrictlyIdempotent() async throws {
        let container = try E2ETestSupport.makeTestContainer()
        let context = ModelContext(container)
        let clock = MutableClock(E2ETestSupport.makeDate(year: 2025, month: 12, day: 1))
        let key = E2ETestSupport.dateKey(for: clock.now)
        let mock = E2EMockHealthKitStepService()
        let coordinator = StepSyncCoordinator(modelContext: context, stepService: mock, calendar: E2ETestSupport.taipeiCalendar, nowProvider: clock.nowProvider)
        let (appState, pet) = try coordinator.bootstrapIfNeeded()

        mock.setSteps(4200, for: key)
        try await coordinator.syncNow()
        mock.setSteps(4850, for: key)
        try await coordinator.syncNow()

        for _ in 0..<5 {
            try await coordinator.syncNow()
        }
        XCTAssertEqual(pet.accumulatedSteps, 650)
        XCTAssertEqual(appState.totalLifetimeSteps, 650)
        XCTAssertEqual(appState.lastSyncedDaySteps, 4850)
    }

    @MainActor
    func test_T2_F8_syncNowWhenBaselineUnestablishedAnchorsWithoutAdding() async throws {
        let container = try E2ETestSupport.makeTestContainer()
        let context = ModelContext(container)
        let clock = MutableClock(E2ETestSupport.makeDate(year: 2025, month: 12, day: 1))
        let key = E2ETestSupport.dateKey(for: clock.now)
        let mock = E2EMockHealthKitStepService()
        mock.setSteps(4200, for: key)

        let coordinator = StepSyncCoordinator(modelContext: context, stepService: mock, calendar: E2ETestSupport.taipeiCalendar, nowProvider: clock.nowProvider)
        let (appState, pet) = try coordinator.bootstrapIfNeeded()
        XCTAssertFalse(appState.hasEstablishedBaseline)

        try await coordinator.syncNow()
        XCTAssertTrue(appState.hasEstablishedBaseline)
        XCTAssertEqual(appState.lastSyncedDaySteps, 4200)
        XCTAssertEqual(pet.accumulatedSteps, 0)
        XCTAssertEqual(appState.totalLifetimeSteps, 0)
    }

    @MainActor
    func test_T2_F8_postFinalUncappedAccumulation() async throws {
        let container = try E2ETestSupport.makeTestContainer()
        let context = ModelContext(container)
        let clock = MutableClock(E2ETestSupport.makeDate(year: 2025, month: 12, day: 1))
        let key = E2ETestSupport.dateKey(for: clock.now)
        let mock = E2EMockHealthKitStepService()
        let coordinator = StepSyncCoordinator(modelContext: context, stepService: mock, calendar: E2ETestSupport.taipeiCalendar, nowProvider: clock.nowProvider)
        let (appState, pet) = try coordinator.bootstrapIfNeeded()

        mock.setSteps(1000, for: key)
        try await coordinator.syncNow()

        pet.accumulatedSteps = 34_001
        appState.totalLifetimeSteps = 34_001
        try context.save()

        mock.setSteps(1500, for: key)
        try await coordinator.syncNow()

        XCTAssertEqual(pet.accumulatedSteps, 34_501)
        XCTAssertEqual(pet.growthStage, .final)
        XCTAssertEqual(appState.totalLifetimeSteps, 34_501)
    }

    @MainActor
    func test_T2_F8_concurrentSyncNowCallsDoNotDoubleCredit() async throws {
        let container = try E2ETestSupport.makeTestContainer()
        let context = ModelContext(container)
        let clock = MutableClock(E2ETestSupport.makeDate(year: 2025, month: 12, day: 1))
        let key = E2ETestSupport.dateKey(for: clock.now)
        let mock = E2EMockHealthKitStepService()
        let coordinator = StepSyncCoordinator(modelContext: context, stepService: mock, calendar: E2ETestSupport.taipeiCalendar, nowProvider: clock.nowProvider)
        let (appState, pet) = try coordinator.bootstrapIfNeeded()

        mock.setSteps(4200, for: key)
        try await coordinator.syncNow()
        mock.setSteps(4700, for: key)

        async let s1: Void = coordinator.syncNow()
        async let s2: Void = coordinator.syncNow()
        _ = try await (s1, s2)

        XCTAssertEqual(pet.accumulatedSteps, 500)
        XCTAssertEqual(appState.totalLifetimeSteps, 500)
        XCTAssertFalse(coordinator.isSyncing)
    }

    // MARK: - F9: Cross-Day Remainder Settlement (5 Boundary/Negative Tests)

    @MainActor
    func test_T2_F9_crossDayYesterdayDroppedBelowWatermarkNeverDeducts() async throws {
        let container = try E2ETestSupport.makeTestContainer()
        let context = ModelContext(container)
        let day1 = E2ETestSupport.makeDate(year: 2025, month: 12, day: 1)
        let day2 = E2ETestSupport.makeDate(year: 2025, month: 12, day: 2)
        let clock = MutableClock(day1)
        let mock = E2EMockHealthKitStepService()
        let coordinator = StepSyncCoordinator(modelContext: context, stepService: mock, calendar: E2ETestSupport.taipeiCalendar, nowProvider: clock.nowProvider)
        let (appState, pet) = try coordinator.bootstrapIfNeeded()

        mock.setSteps(5000, for: "2025-12-01")
        try await coordinator.syncNow()
        mock.setSteps(6000, for: "2025-12-01")
        try await coordinator.syncNow()
        XCTAssertEqual(pet.accumulatedSteps, 1000)

        clock.now = day2
        mock.setSteps(5800, for: "2025-12-01")
        mock.setSteps(350, for: "2025-12-02")
        try await coordinator.syncNow()

        XCTAssertEqual(pet.accumulatedSteps, 1350)
        XCTAssertEqual(appState.lastSyncedDateKey, "2025-12-02")
        XCTAssertEqual(appState.lastSyncedDaySteps, 350)
    }

    @MainActor
    func test_T2_F9_crossDayTodayFetchFailureRollsBackAtomically() async throws {
        let container = try E2ETestSupport.makeTestContainer()
        let context = ModelContext(container)
        let day1 = E2ETestSupport.makeDate(year: 2025, month: 12, day: 1)
        let day2 = E2ETestSupport.makeDate(year: 2025, month: 12, day: 2)
        let clock = MutableClock(day1)
        let mock = E2EMockHealthKitStepService()
        let coordinator = StepSyncCoordinator(modelContext: context, stepService: mock, calendar: E2ETestSupport.taipeiCalendar, nowProvider: clock.nowProvider)
        let (appState, pet) = try coordinator.bootstrapIfNeeded()

        mock.setSteps(5000, for: "2025-12-01")
        try await coordinator.syncNow()
        mock.setSteps(6000, for: "2025-12-01")
        try await coordinator.syncNow()
        XCTAssertEqual(pet.accumulatedSteps, 1000)

        clock.now = day2
        mock.setSteps(6400, for: "2025-12-01")
        mock.setSteps(350, for: "2025-12-02")
        mock.failOnDateKeys = ["2025-12-02"]

        var didFail = false
        do {
            try await coordinator.syncNow()
        } catch {
            didFail = true
        }
        XCTAssertTrue(didFail || coordinator.lastSyncErrorMessage != nil)
        XCTAssertEqual(pet.accumulatedSteps, 1000)
        XCTAssertEqual(appState.lastSyncedDateKey, "2025-12-01")
        XCTAssertEqual(appState.lastSyncedDaySteps, 6000)

        mock.failOnDateKeys.removeAll()
        try await coordinator.syncNow()
        XCTAssertEqual(pet.accumulatedSteps, 1750)
        XCTAssertEqual(appState.lastSyncedDateKey, "2025-12-02")
        XCTAssertEqual(appState.lastSyncedDaySteps, 350)
    }

    @MainActor
    func test_T2_F9_crossMonthAndYearBoundarySettlement() async throws {
        let container = try E2ETestSupport.makeTestContainer()
        let context = ModelContext(container)
        let dec31 = E2ETestSupport.makeDate(year: 2025, month: 12, day: 31, hour: 23, minute: 0)
        let jan1 = E2ETestSupport.makeDate(year: 2026, month: 1, day: 1, hour: 0, minute: 5)
        let clock = MutableClock(dec31)
        let mock = E2EMockHealthKitStepService()
        let coordinator = StepSyncCoordinator(modelContext: context, stepService: mock, calendar: E2ETestSupport.taipeiCalendar, nowProvider: clock.nowProvider)
        let (appState, pet) = try coordinator.bootstrapIfNeeded()

        mock.setSteps(3000, for: "2025-12-31")
        try await coordinator.syncNow()

        clock.now = jan1
        mock.setSteps(3200, for: "2025-12-31")
        mock.setSteps(500, for: "2026-01-01")
        try await coordinator.syncNow()

        XCTAssertEqual(pet.accumulatedSteps, 700)
        XCTAssertEqual(appState.lastSyncedDateKey, "2026-01-01")
        XCTAssertEqual(appState.lastSyncedDaySteps, 500)
    }

    @MainActor
    func test_T2_F9_crossDayNegativeTodayStepsSanitizedToZero() async throws {
        let container = try E2ETestSupport.makeTestContainer()
        let context = ModelContext(container)
        let day1 = E2ETestSupport.makeDate(year: 2025, month: 12, day: 1)
        let day2 = E2ETestSupport.makeDate(year: 2025, month: 12, day: 2)
        let clock = MutableClock(day1)
        let mock = E2EMockHealthKitStepService()
        let coordinator = StepSyncCoordinator(modelContext: context, stepService: mock, calendar: E2ETestSupport.taipeiCalendar, nowProvider: clock.nowProvider)
        let (appState, pet) = try coordinator.bootstrapIfNeeded()

        mock.setSteps(5000, for: "2025-12-01")
        try await coordinator.syncNow()
        mock.setSteps(6000, for: "2025-12-01")
        try await coordinator.syncNow()

        clock.now = day2
        mock.setSteps(6400, for: "2025-12-01")
        mock.setSteps(-25, for: "2025-12-02")
        try await coordinator.syncNow()

        XCTAssertEqual(pet.accumulatedSteps, 1400)
        XCTAssertEqual(appState.lastSyncedDaySteps, 0)
    }

    @MainActor
    func test_T2_F9_backwardClockDriftBeforeLastSyncedDateDoesNotCrashOrDeduct() async throws {
        let container = try E2ETestSupport.makeTestContainer()
        let context = ModelContext(container)
        let dec5 = E2ETestSupport.makeDate(year: 2025, month: 12, day: 5)
        let dec4 = E2ETestSupport.makeDate(year: 2025, month: 12, day: 4)
        let clock = MutableClock(dec5)
        let mock = E2EMockHealthKitStepService()
        let coordinator = StepSyncCoordinator(modelContext: context, stepService: mock, calendar: E2ETestSupport.taipeiCalendar, nowProvider: clock.nowProvider)
        let (_, pet) = try coordinator.bootstrapIfNeeded()

        mock.setSteps(3500, for: "2025-12-05")
        try await coordinator.syncNow()
        mock.setSteps(4000, for: "2025-12-05")
        try await coordinator.syncNow()
        XCTAssertEqual(pet.accumulatedSteps, 500)

        clock.now = dec4
        mock.setSteps(2000, for: "2025-12-04")
        do {
            try await coordinator.syncNow()
        } catch {
            // Rejecting backward drift or safely ignoring are both valid
        }
        XCTAssertGreaterThanOrEqual(pet.accumulatedSteps, 500)
    }

    // MARK: - F10: Atomic Pet Switching (5 Boundary/Negative Tests)

    @MainActor
    func test_T2_F10_switchToMissingPetIdRejectsWithoutMutatingActivePet() async throws {
        let container = try E2ETestSupport.makeTestContainer()
        let context = ModelContext(container)
        let coordinator = StepSyncCoordinator(modelContext: context, stepService: E2EMockHealthKitStepService(), calendar: E2ETestSupport.taipeiCalendar)
        let (appState, rabbit) = try coordinator.bootstrapIfNeeded()

        var didThrow = false
        do {
            try await coordinator.switchActivePet(to: UUID())
        } catch {
            didThrow = true
        }
        XCTAssertTrue(didThrow)
        XCTAssertEqual(appState.activePetId, rabbit.id)
    }

    @MainActor
    func test_T2_F10_switchToAlreadyActivePetIsIdempotentNoOp() async throws {
        let container = try E2ETestSupport.makeTestContainer()
        let context = ModelContext(container)
        let clock = MutableClock(E2ETestSupport.makeDate(year: 2025, month: 12, day: 1))
        let key = E2ETestSupport.dateKey(for: clock.now)
        let mock = E2EMockHealthKitStepService()
        let coordinator = StepSyncCoordinator(modelContext: context, stepService: mock, calendar: E2ETestSupport.taipeiCalendar, nowProvider: clock.nowProvider)
        let (appState, rabbit) = try coordinator.bootstrapIfNeeded()

        mock.setSteps(4200, for: key)
        try await coordinator.syncNow()
        mock.setSteps(5150, for: key)
        try await coordinator.syncNow()

        try await coordinator.switchActivePet(to: rabbit.id)
        XCTAssertEqual(appState.activePetId, rabbit.id)
        XCTAssertEqual(rabbit.accumulatedSteps, 950)
        XCTAssertEqual(try context.fetch(FetchDescriptor<PetRecord>()).count, 1)
    }

    @MainActor
    func test_T2_F10_switchAbortsActiveIdChangeIfPreSwitchSyncFails() async throws {
        let container = try E2ETestSupport.makeTestContainer()
        let context = ModelContext(container)
        let clock = MutableClock(E2ETestSupport.makeDate(year: 2025, month: 12, day: 1))
        let key = E2ETestSupport.dateKey(for: clock.now)
        let mock = E2EMockHealthKitStepService()
        let coordinator = StepSyncCoordinator(modelContext: context, stepService: mock, calendar: E2ETestSupport.taipeiCalendar, nowProvider: clock.nowProvider)
        let (appState, rabbit) = try coordinator.bootstrapIfNeeded()

        let cat = PetRecord(id: UUID(), breedId: "cat_mix", species: "cat", tierLevel: 0, slotType: "ground", accumulatedSteps: 0, createdAt: Date())
        context.insert(cat)
        try context.save()

        mock.setSteps(4200, for: key)
        try await coordinator.syncNow()
        mock.setSteps(5150, for: key)
        try await coordinator.syncNow()

        mock.fetchError = E2ETestError.hkDenied
        var didThrow = false
        do {
            try await coordinator.switchActivePet(to: cat.id)
        } catch {
            didThrow = true
        }
        XCTAssertTrue(didThrow)
        XCTAssertEqual(appState.activePetId, rabbit.id)
    }

    @MainActor
    func test_T2_F10_rapidSequentialSwitchesConserveTotalStepsInvariant() async throws {
        let container = try E2ETestSupport.makeTestContainer()
        let context = ModelContext(container)
        let clock = MutableClock(E2ETestSupport.makeDate(year: 2025, month: 12, day: 1))
        let key = E2ETestSupport.dateKey(for: clock.now)
        let mock = E2EMockHealthKitStepService()
        let coordinator = StepSyncCoordinator(modelContext: context, stepService: mock, calendar: E2ETestSupport.taipeiCalendar, nowProvider: clock.nowProvider)
        let (appState, rabbit) = try coordinator.bootstrapIfNeeded()

        let cat = PetRecord(id: UUID(), breedId: "cat_mix", species: "cat", tierLevel: 0, slotType: "ground", accumulatedSteps: 0, createdAt: Date().addingTimeInterval(1))
        let dog = PetRecord(id: UUID(), breedId: "dog_mix", species: "dog", tierLevel: 0, slotType: "ground", accumulatedSteps: 0, createdAt: Date().addingTimeInterval(2))
        context.insert(cat)
        context.insert(dog)
        try context.save()

        mock.setSteps(1000, for: key)
        try await coordinator.syncNow()

        mock.setSteps(1150, for: key)
        try await coordinator.switchActivePet(to: cat.id)
        XCTAssertEqual(rabbit.accumulatedSteps + cat.accumulatedSteps + dog.accumulatedSteps, appState.totalLifetimeSteps)

        mock.setSteps(1350, for: key)
        try await coordinator.switchActivePet(to: dog.id)
        XCTAssertEqual(rabbit.accumulatedSteps + cat.accumulatedSteps + dog.accumulatedSteps, appState.totalLifetimeSteps)

        mock.setSteps(1700, for: key)
        try await coordinator.switchActivePet(to: rabbit.id)
        XCTAssertEqual(rabbit.accumulatedSteps + cat.accumulatedSteps + dog.accumulatedSteps, appState.totalLifetimeSteps)

        mock.setSteps(1800, for: key)
        try await coordinator.syncNow()

        XCTAssertEqual(rabbit.accumulatedSteps, 250)
        XCTAssertEqual(cat.accumulatedSteps, 200)
        XCTAssertEqual(dog.accumulatedSteps, 350)
        XCTAssertEqual(appState.totalLifetimeSteps, 800)
    }

    @MainActor
    func test_T2_F10_switchBeforeBaselineEstablishedAnchorsThenSwitches() async throws {
        let container = try E2ETestSupport.makeTestContainer()
        let context = ModelContext(container)
        let clock = MutableClock(E2ETestSupport.makeDate(year: 2025, month: 12, day: 1))
        let key = E2ETestSupport.dateKey(for: clock.now)
        let mock = E2EMockHealthKitStepService()
        mock.setSteps(4200, for: key)
        let coordinator = StepSyncCoordinator(modelContext: context, stepService: mock, calendar: E2ETestSupport.taipeiCalendar, nowProvider: clock.nowProvider)
        let (appState, rabbit) = try coordinator.bootstrapIfNeeded()

        let cat = PetRecord(id: UUID(), breedId: "cat_mix", species: "cat", tierLevel: 0, slotType: "ground", accumulatedSteps: 0, createdAt: Date())
        context.insert(cat)
        try context.save()

        try await coordinator.switchActivePet(to: cat.id)

        XCTAssertTrue(appState.hasEstablishedBaseline)
        XCTAssertEqual(appState.lastSyncedDaySteps, 4200)
        XCTAssertEqual(rabbit.accumulatedSteps, 0)
        XCTAssertEqual(cat.accumulatedSteps, 0)
        XCTAssertEqual(appState.totalLifetimeSteps, 0)
        XCTAssertEqual(appState.activePetId, cat.id)
    }

    // MARK: - F11: MotionStateService Debounce (5 Boundary/Negative Tests)

    @MainActor
    func test_T2_F11_briefIdleDropoutUnder2sKeepsWalk() {
        let service = MotionStateService(idleDebounceInterval: 2.0)
        let t0 = Date(timeIntervalSince1970: 1_000_000)
        _ = service.process(rawState: .walk, at: t0)
        _ = service.process(rawState: .walk, at: t0.addingTimeInterval(0.5))
        XCTAssertEqual(service.currentState, .walk)

        let t1 = t0.addingTimeInterval(1.0)
        XCTAssertEqual(service.process(rawState: .idle, at: t1), .walk)
        XCTAssertEqual(service.process(rawState: .idle, at: t1.addingTimeInterval(1.99)), .walk)
        XCTAssertEqual(service.process(rawState: .walk, at: t1.addingTimeInterval(2.00)), .walk)
        XCTAssertEqual(service.currentState, .walk)
    }

    @MainActor
    func test_T2_F11_exact2sIdleThresholdCommitsIdle() {
        let service = MotionStateService(idleDebounceInterval: 2.0)
        let t0 = Date(timeIntervalSince1970: 1_000_000)
        _ = service.process(rawState: .walk, at: t0)

        let t1 = t0.addingTimeInterval(1.0)
        XCTAssertEqual(service.process(rawState: .idle, at: t1), .walk)
        XCTAssertEqual(service.process(rawState: .idle, at: t1.addingTimeInterval(1.99)), .walk)
        XCTAssertEqual(service.process(rawState: .idle, at: t1.addingTimeInterval(2.00)), .idle)
        XCTAssertEqual(service.currentState, .idle)
    }

    @MainActor
    func test_T2_F11_rapidJitterWalkIdleRunIdleWalk() {
        let service = MotionStateService(idleDebounceInterval: 2.0)
        var t = Date(timeIntervalSince1970: 1_000_000)
        _ = service.process(rawState: .walk, at: t)

        t = t.addingTimeInterval(0.3)
        XCTAssertNotEqual(service.process(rawState: .idle, at: t), .idle)
        t = t.addingTimeInterval(0.2)
        XCTAssertNotEqual(service.process(rawState: .run, at: t), .idle)
        t = t.addingTimeInterval(0.4)
        XCTAssertNotEqual(service.process(rawState: .idle, at: t), .idle)
        t = t.addingTimeInterval(0.2)
        let finalState = service.process(rawState: .walk, at: t)
        XCTAssertEqual(finalState, .walk)
    }

    @MainActor
    func test_T2_F11_nonMonotonicOrEqualTimestampsSafe() {
        let service = MotionStateService(idleDebounceInterval: 2.0)
        let t0 = Date(timeIntervalSince1970: 1_000_000)
        _ = service.process(rawState: .walk, at: t0)
        XCTAssertEqual(service.process(rawState: .idle, at: t0), .walk)
        XCTAssertEqual(service.process(rawState: .idle, at: t0.addingTimeInterval(-5.0)), .walk)
        XCTAssertEqual(service.currentState, .walk)
    }

    @MainActor
    func test_T2_F11_unavailableCoreMotionRemainsIdle() {
        let service = MotionStateService()
        service.startMonitoring()
        XCTAssertEqual(service.currentState, .idle)
        service.stopMonitoring()
        XCTAssertEqual(service.currentState, .idle)
    }

    // MARK: - F12: Holiday month selection

    func test_T2_F12_midnightWrap2359To0000AndNov30ToDec01() {

        let taipei = E2ETestSupport.taipeiCalendar
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(secondsFromGMT: 0)!

        let novEnd = E2ETestSupport.makeDate(year: 2026, month: 11, day: 30, hour: 23, minute: 59, second: 59, calendar: taipei)
        let decStart = E2ETestSupport.makeDate(year: 2026, month: 12, day: 1, hour: 0, minute: 0, second: 0, calendar: taipei)

        let snapNov = HolidayTheme.theme(for: novEnd, calendar: taipei)
        let snapDecTaipei = HolidayTheme.theme(for: decStart, calendar: taipei)
        // 2026-12-01 00:00 UTC+8 is 2026-11-30 16:00 UTC (.day in Nov)
        let snapSameInstantUTC = HolidayTheme.theme(for: decStart, calendar: utc)

        XCTAssertNil(snapNov)
        XCTAssertEqual(snapDecTaipei?.id, "christmas")
        XCTAssertNil(snapSameInstantUTC)
    }

    // MARK: - F13: WalkScene 4-Layer Parallax & Lighting (5 Boundary/Negative Tests)

    @MainActor
    func test_T2_F13_sceneResizeDoesNotCrashOrProduceNaN() {
        let (_, scene) = E2ETestSupport.makeHostedWalkScene(size: .zero)
        let env = HolidayTheme.theme(for: E2ETestSupport.makeDate(year: 2026, month: 3, day: 15, hour: 12), calendar: E2ETestSupport.taipeiCalendar)
        let pet = PetRecord(id: UUID(), breedId: "rabbit_mix", species: "rabbit", tierLevel: 0, slotType: "ground", accumulatedSteps: 0, createdAt: Date())

        for targetSize in [CGSize(width: 390, height: 844), CGSize(width: 430, height: 932), CGSize(width: 320, height: 568)] {
            scene.size = targetSize
            scene.update(motionState: .walk, holidayTheme: env, activePet: pet)
            E2ETestSupport.stepScene(scene, frames: 3)

            for child in scene.children {
                XCTAssertFalse(child.position.x.isNaN || child.position.x.isInfinite)
                XCTAssertFalse(child.position.y.isNaN || child.position.y.isInfinite)
                XCTAssertFalse(child.xScale.isNaN || child.yScale.isNaN)
            }
            if let bgFore = scene.childNode(withName: "bg_fore") {
                XCTAssertGreaterThanOrEqual(bgFore.children.count, 2)
            }
        }
    }

    @MainActor
    func test_T2_F13_nilActivePetHandledSafely() {
        let (_, scene) = E2ETestSupport.makeHostedWalkScene()
        let env = HolidayTheme.theme(for: E2ETestSupport.makeDate(year: 2026, month: 3, day: 15, hour: 12), calendar: E2ETestSupport.taipeiCalendar)
        scene.update(motionState: .walk, holidayTheme: env, activePet: nil)
        E2ETestSupport.stepScene(scene, frames: 5)

        XCTAssertNotNil(scene.childNode(withName: "sky_gradient"))
        XCTAssertNotNil(scene.childNode(withName: "bg_far"))
        XCTAssertNotNil(scene.childNode(withName: "hero"))
    }

    @MainActor
    func test_T2_F13_transitionDecemberToJanuaryRemovesHolidayLayers() {
        let (_, scene) = E2ETestSupport.makeHostedWalkScene()
        let cal = E2ETestSupport.taipeiCalendar

        let decEnv = HolidayTheme.theme(for: E2ETestSupport.makeDate(year: 2026, month: 12, day: 20, hour: 12, calendar: cal), calendar: cal)
        let janEnv = HolidayTheme.theme(for: E2ETestSupport.makeDate(year: 2027, month: 1, day: 5, hour: 12, calendar: cal), calendar: cal)
        let pet = PetRecord(id: UUID(), breedId: "rabbit_mix", species: "rabbit", tierLevel: 0, slotType: "ground", accumulatedSteps: 2000, createdAt: Date())

        scene.update(motionState: .run, holidayTheme: decEnv, activePet: pet)
        E2ETestSupport.stepScene(scene, frames: 3)
        XCTAssertNil(scene.childNode(withName: "holiday_snow_far"))
        XCTAssertNotNil(scene.childNode(withName: "holiday_prop_1"))

        scene.update(motionState: .walk, holidayTheme: janEnv, activePet: pet)
        E2ETestSupport.stepScene(scene, frames: 3)

        for holidayName in ["holiday_snow_far", "holiday_snow_near", "holiday_prop_1", "holiday_prop_2", "holiday_prop_3"] {
            if let node = scene.childNode(withName: holidayName) {
                let emitterBirthZero = (node as? SKEmitterNode)?.particleBirthRate == 0
                XCTAssertTrue(node.isHidden || node.alpha == 0 || emitterBirthZero, "\(holidayName) should be removed or deactivated in Jan")
            }
        }
    }

    @MainActor
    func test_T2_F13_repeatedUpdateCallsAreIdempotent() {
        let (_, scene) = E2ETestSupport.makeHostedWalkScene()
        let cal = E2ETestSupport.taipeiCalendar
        let decNight = HolidayTheme.theme(for: E2ETestSupport.makeDate(year: 2026, month: 12, day: 24, hour: 21, calendar: cal), calendar: cal)
        let pet = PetRecord(id: UUID(), breedId: "rabbit_mix", species: "rabbit", tierLevel: 0, slotType: "ground", accumulatedSteps: 2000, createdAt: Date())

        scene.update(motionState: .run, holidayTheme: decNight, activePet: pet)
        let initialTotalNodes = totalDescendantCount(of: scene)

        for _ in 0..<50 {
            scene.update(motionState: .run, holidayTheme: decNight, activePet: pet)
        }
        XCTAssertEqual(totalDescendantCount(of: scene), initialTotalNodes)
    }

    @MainActor
    func test_T2_F13_largeFrameDeltaTimeClampedCleanly() {
        let (_, scene) = E2ETestSupport.makeHostedWalkScene()
        let env = HolidayTheme.theme(for: E2ETestSupport.makeDate(year: 2026, month: 3, day: 15, hour: 12), calendar: E2ETestSupport.taipeiCalendar)
        let pet = PetRecord(id: UUID(), breedId: "rabbit_mix", species: "rabbit", tierLevel: 0, slotType: "ground", accumulatedSteps: 0, createdAt: Date())

        scene.update(motionState: .run, holidayTheme: env, activePet: pet)
        scene.update(0.0)
        scene.update(10.0)

        for layerName in ["bg_far", "bg_mid", "bg_fore"] {
            let layer = try? XCTUnwrap(scene.childNode(withName: layerName))
            let tiles = layer?.children.compactMap { $0 as? SKSpriteNode } ?? []
            XCTAssertGreaterThanOrEqual(tiles.count, 2)
            let frames = tiles.map { $0.frame }.sorted { $0.minX < $1.minX }
            if frames.count >= 2 {
                XCTAssertLessThanOrEqual(frames[0].minX, 1.0, "\(layerName) left edge gap after large dt")
                XCTAssertGreaterThanOrEqual(frames[1].maxX, scene.size.width - 1.0, "\(layerName) right edge gap after large dt")
                XCTAssertLessThanOrEqual(frames[1].minX - frames[0].maxX, 2.0, "\(layerName) seam gap between tiles after large dt")
            }
        }
    }

    // MARK: - F14: CharacterRigNode (7-Part Hero) (5 Boundary/Negative Tests)

    @MainActor
    func test_T2_F14_repeatedUpdateAnimationDoesNotStackActions() {
        let hero = CharacterRigNode()
        for _ in 0..<20 {
            hero.updateAnimation(for: .walk)
        }
        let partNames = ["hero_hair_back", "hero_leg_back", "hero_arm_back", "hero_torso_dress", "hero_leg_front", "hero_head_face", "hero_arm_front"]
        for (idx, name) in partNames.enumerated() {
            let node = hero.childNode(withName: name)
            XCTAssertNotNil(node)
            XCTAssertEqual(node?.zPosition, CGFloat(idx + 1))
        }
    }

    @MainActor
    func test_T2_F14_rapidMotionStateSwitchingPreservesRigIntegrity() {
        let hero = CharacterRigNode()
        let cycle: [MotionState] = [.idle, .run, .walk, .idle, .run]
        for _ in 0..<10 {
            for state in cycle {
                hero.updateAnimation(for: state)
            }
        }
        let partNames = ["hero_hair_back", "hero_leg_back", "hero_arm_back", "hero_torso_dress", "hero_leg_front", "hero_head_face", "hero_arm_front"]
        for (idx, name) in partNames.enumerated() {
            let part = hero.childNode(withName: name) as? SKSpriteNode
            XCTAssertNotNil(part)
            XCTAssertFalse(part?.isHidden ?? true)
            XCTAssertEqual(part?.zPosition, CGFloat(idx + 1))
            XCTAssertFalse(part?.position.x.isNaN ?? true)
            XCTAssertFalse(part?.zRotation.isNaN ?? true)
        }
    }

    @MainActor
    func test_T2_F14_anchorPointsImmutableAfterAnimations() {
        let (_, scene) = E2ETestSupport.makeHostedWalkScene()
        let env = HolidayTheme.theme(for: E2ETestSupport.makeDate(year: 2026, month: 3, day: 15, hour: 12), calendar: E2ETestSupport.taipeiCalendar)
        let pet = PetRecord(id: UUID(), breedId: "rabbit_mix", species: "rabbit", tierLevel: 0, slotType: "ground", accumulatedSteps: 0, createdAt: Date())

        for state in [MotionState.idle, .walk, .run] {
            scene.update(motionState: state, holidayTheme: env, activePet: pet)
            E2ETestSupport.stepScene(scene, frames: 5)
        }

        let hero = scene.childNode(withName: "hero") as? CharacterRigNode
        XCTAssertNotNil(hero)
        let expectedAnchors: [(String, CGPoint)] = [
            ("hero_torso_dress", CGPoint(x: 0.50, y: 0.50)),
            ("hero_head_face", CGPoint(x: 0.48, y: 0.15)),
            ("hero_hair_back", CGPoint(x: 0.65, y: 0.85)),
            ("hero_arm_back", CGPoint(x: 0.50, y: 0.85)),
            ("hero_arm_front", CGPoint(x: 0.50, y: 0.85)),
            ("hero_leg_back", CGPoint(x: 0.50, y: 0.90)),
            ("hero_leg_front", CGPoint(x: 0.50, y: 0.90))
        ]
        for (name, anchor) in expectedAnchors {
            let part = hero?.childNode(withName: name) as? SKSpriteNode
            XCTAssertNotNil(part, "Missing hero part \(name)")
            XCTAssertEqual(part?.anchorPoint.x ?? -1, anchor.x, accuracy: 0.001)
            XCTAssertEqual(part?.anchorPoint.y ?? -1, anchor.y, accuracy: 0.001)
        }
    }

    @MainActor
    func test_T2_F14_heroDimensionsStayPositiveUnderSmallScene() {
        let (_, scene) = E2ETestSupport.makeHostedWalkScene(size: CGSize(width: 200, height: 400))
        let env = HolidayTheme.theme(for: E2ETestSupport.makeDate(year: 2026, month: 3, day: 15, hour: 12), calendar: E2ETestSupport.taipeiCalendar)
        scene.update(motionState: .walk, holidayTheme: env, activePet: nil)
        let hero = scene.childNode(withName: "hero")
        XCTAssertNotNil(hero)
        let frame = hero?.calculateAccumulatedFrame() ?? .zero
        XCTAssertGreaterThan(frame.width, 0)
        XCTAssertGreaterThan(frame.height, 0)
        XCTAssertFalse(frame.origin.x.isNaN || frame.origin.y.isNaN)
    }

    @MainActor
    func test_T2_F14_allSevenPartsNonNilTexturesEvenAtInit() {
        let hero = CharacterRigNode()
        let partNames = ["hero_hair_back", "hero_leg_back", "hero_arm_back", "hero_torso_dress", "hero_leg_front", "hero_head_face", "hero_arm_front"]
        for name in partNames {
            let part = hero.childNode(withName: name) as? SKSpriteNode
            XCTAssertNotNil(part?.texture, "\(name) must have non-nil texture immediately after init")
            XCTAssertGreaterThan(part?.texture?.size().width ?? 0, 0)
            XCTAssertGreaterThan(part?.texture?.size().height ?? 0, 0)
        }
    }

    // MARK: - F15: PetRigNode (Slot 1 + Reserved Slot 2) (5 Boundary/Negative Tests)

    @MainActor
    func test_T2_F15_eggToJuvenileClearsEggNode() {
        let petRig = PetRigNode()
        petRig.configure(breedId: "rabbit_mix", stage: .egg)
        XCTAssertNotNil(petRig.childNode(withName: "egg"))

        petRig.configure(breedId: "rabbit_mix", stage: .juvenile)
        if let egg = petRig.childNode(withName: "egg") {
            XCTAssertTrue(egg.isHidden)
        }
        for part in ["leg_back", "tail", "body", "leg_front", "head"] {
            XCTAssertNotNil(petRig.childNode(withName: part), "Missing juvenile part \(part)")
        }
    }

    @MainActor
    func test_T2_F15_postEggStageTransitionsReuseWithoutDuplication() {
        let petRig = PetRigNode()
        for stage in [GrowthStage.juvenile, .youth, .prime, .final] {
            petRig.configure(breedId: "rabbit_mix", stage: stage)
            let activeParts = ["leg_back", "tail", "body", "leg_front", "head"].compactMap { petRig.childNode(withName: $0) }
            XCTAssertEqual(activeParts.count, 5)
            XCTAssertEqual(petRig.children.filter { !$0.isHidden }.count, 5)
        }
        petRig.configure(breedId: "rabbit_mix", stage: .egg)
        XCTAssertEqual(petRig.children.filter { !$0.isHidden }.count, 1)
        petRig.configure(breedId: "rabbit_mix", stage: .final)
        XCTAssertEqual(petRig.children.filter { !$0.isHidden }.count, 5)
    }

    @MainActor
    func test_T2_F15_unknownBreedIdFallbackDoesNotCrash() {
        let petRig = PetRigNode()
        petRig.configure(breedId: "nonexistent_breed", stage: .juvenile)
        XCTAssertEqual(petRig.currentBreedId, "nonexistent_breed")
        XCTAssertEqual(petRig.currentStage, .juvenile)
    }

    @MainActor
    func test_T2_F15_largestFinalStageStillNonOverlappingWithSlot2() {
        let (_, scene) = E2ETestSupport.makeHostedWalkScene(size: CGSize(width: 390, height: 844))
        let env = HolidayTheme.theme(for: E2ETestSupport.makeDate(year: 2026, month: 3, day: 15, hour: 12), calendar: E2ETestSupport.taipeiCalendar)
        let finalPet = PetRecord(id: UUID(), breedId: "rabbit_mix", species: "rabbit", tierLevel: 0, slotType: "ground", accumulatedSteps: 40_000, createdAt: Date())
        scene.update(motionState: .walk, holidayTheme: env, activePet: finalPet)

        let slot1 = scene.childNode(withName: "pet_slot_1")
        let slot2 = scene.childNode(withName: "pet_slot_2_anchor")
        XCTAssertNotNil(slot1)
        XCTAssertNotNil(slot2)
        let slot1Frame = slot1?.calculateAccumulatedFrame() ?? .zero
        XCTAssertGreaterThan(slot2?.position.y ?? 0, slot1Frame.maxY)
    }

    @MainActor
    func test_T2_F15_repeatedAnimationSwitchPreservesPartZOrder() {
        let petRig = PetRigNode()
        petRig.configure(breedId: "rabbit_mix", stage: .prime)
        for _ in 0..<15 {
            for state in [MotionState.idle, .walk, .run] {
                petRig.updateAnimation(for: state)
            }
        }
        let ordered = [("leg_back", 1), ("tail", 2), ("body", 3), ("leg_front", 4), ("head", 5)]
        for (name, z) in ordered {
            XCTAssertEqual(petRig.childNode(withName: name)?.zPosition, CGFloat(z))
        }
    }

    // MARK: - F16: MainWalkView (5 Boundary/Negative Tests)

    @MainActor
    func test_T2_F16_finalStageUncappedStepsDisplay() throws {
        let container = try E2ETestSupport.makeTestContainer()
        let context = ModelContext(container)
        let clock = MutableClock(E2ETestSupport.makeDate(year: 2025, month: 12, day: 1))
        let key = E2ETestSupport.dateKey(for: clock.now)
        let mock = E2EMockHealthKitStepService()
        let coordinator = StepSyncCoordinator(modelContext: context, stepService: mock, calendar: E2ETestSupport.taipeiCalendar, nowProvider: clock.nowProvider)
        let (_, pet) = try coordinator.bootstrapIfNeeded()
        pet.accumulatedSteps = 50_000
        try context.save()
        mock.setSteps(12_345, for: key)

        let view = MainWalkView(
            coordinator: coordinator,
            motionService: MotionStateService(),
            healthKitService: mock,
            motionAuthStatusProvider: { .authorized }
        ).modelContainer(container)

        let (window, _) = E2ETestSupport.host(view)
        defer { window.isHidden = true }
        E2ETestSupport.pumpRunLoop(0.1)

        let texts = E2ETestSupport.collectAccessibilityStrings(in: window).joined(separator: " ")
        XCTAssertTrue(texts.contains("完全期"))
        XCTAssertTrue(texts.contains("50,000") || texts.contains("50000"))
        XCTAssertFalse(texts.contains("50,000 / 34,000"))
    }

    @MainActor
    func test_T2_F16_zeroInitialStateDisplay() throws {
        let container = try E2ETestSupport.makeTestContainer()
        let context = ModelContext(container)
        let mock = E2EMockHealthKitStepService()
        let coordinator = StepSyncCoordinator(modelContext: context, stepService: mock, calendar: E2ETestSupport.taipeiCalendar)
        _ = try coordinator.bootstrapIfNeeded()

        let view = MainWalkView(
            coordinator: coordinator,
            motionService: MotionStateService(),
            healthKitService: mock,
            motionAuthStatusProvider: { .notDetermined }
        ).modelContainer(container)

        let (window, _) = E2ETestSupport.host(view)
        defer { window.isHidden = true }
        E2ETestSupport.pumpRunLoop(0.1)

        let texts = E2ETestSupport.collectAccessibilityStrings(in: window).joined(separator: " ")
        XCTAssertTrue(texts.contains("今日步數"))
        XCTAssertTrue(texts.contains("米克斯兔"))
        XCTAssertTrue(texts.contains("蛋"))
        XCTAssertNotNil(E2ETestSupport.findAccessibilityElement(withIdentifier: "hud_progress_bar", in: window))
    }

    @MainActor
    func test_T2_F16_veryLargeStepCountFormatting() async throws {
        let container = try E2ETestSupport.makeTestContainer()
        let context = ModelContext(container)
        let clock = MutableClock(E2ETestSupport.makeDate(year: 2025, month: 12, day: 1))
        let key = E2ETestSupport.dateKey(for: clock.now)
        let mock = E2EMockHealthKitStepService()
        let coordinator = StepSyncCoordinator(modelContext: context, stepService: mock, calendar: E2ETestSupport.taipeiCalendar, nowProvider: clock.nowProvider)
        let (_, pet) = try coordinator.bootstrapIfNeeded()
        pet.accumulatedSteps = 1_234_567
        try context.save()
        mock.setSteps(999_999, for: key)
        try await coordinator.syncNow()

        let view = MainWalkView(
            coordinator: coordinator,
            motionService: MotionStateService(),
            healthKitService: mock,
            motionAuthStatusProvider: { .authorized }
        ).modelContainer(container)

        let (window, _) = E2ETestSupport.host(view)
        defer { window.isHidden = true }
        E2ETestSupport.pumpRunLoop(0.1)

        let texts = E2ETestSupport.collectAccessibilityStrings(in: window).joined(separator: " ")
        XCTAssertTrue(texts.contains("999,999") || texts.contains("999999"))
        XCTAssertTrue(texts.contains("1,234,567") || texts.contains("1234567"))
    }

    @MainActor
    func test_T2_F16_syncErrorOrHealthUnavailableDoesNotBlockControls() async throws {
        let container = try E2ETestSupport.makeTestContainer()
        let context = ModelContext(container)
        let mock = E2EMockHealthKitStepService()
        mock.isHealthDataAvailable = false
        mock.fetchError = E2ETestError.hkUnavailable
        let coordinator = StepSyncCoordinator(modelContext: context, stepService: mock, calendar: E2ETestSupport.taipeiCalendar)
        _ = try coordinator.bootstrapIfNeeded()
        try? await coordinator.syncNow()

        let view = MainWalkView(
            coordinator: coordinator,
            motionService: MotionStateService(),
            healthKitService: mock,
            motionAuthStatusProvider: { .denied }
        ).modelContainer(container)

        let (window, _) = E2ETestSupport.host(view)
        defer { window.isHidden = true }
        E2ETestSupport.pumpRunLoop(0.1)

        XCTAssertNotNil(E2ETestSupport.findAccessibilityElement(withIdentifier: "btn_switch_pet", in: window))
        XCTAssertNotNil(E2ETestSupport.findAccessibilityElement(withIdentifier: "btn_encyclopedia", in: window))
        XCTAssertNotNil(E2ETestSupport.findAccessibilityElement(withIdentifier: "btn_settings", in: window))
    }

    @MainActor
    func test_T2_F16_repeatedEncyclopediaTapsRemainStable() throws {
        let container = try E2ETestSupport.makeTestContainer()
        let context = ModelContext(container)
        let mock = E2EMockHealthKitStepService()
        let coordinator = StepSyncCoordinator(modelContext: context, stepService: mock, calendar: E2ETestSupport.taipeiCalendar)
        _ = try coordinator.bootstrapIfNeeded()

        let view = MainWalkView(
            coordinator: coordinator,
            motionService: MotionStateService(),
            healthKitService: mock,
            motionAuthStatusProvider: { .authorized }
        ).modelContainer(container)

        let (window, _) = E2ETestSupport.host(view)
        defer { window.isHidden = true }
        E2ETestSupport.pumpRunLoop(0.1)

        for _ in 0..<5 {
            _ = activateElement(withIdentifier: "btn_encyclopedia", in: window)
            E2ETestSupport.pumpRunLoop(0.05)
        }
        XCTAssertNotNil(E2ETestSupport.findAccessibilityElement(withIdentifier: "btn_encyclopedia", in: window))
    }

    // MARK: - F17: PetPickerSheet (5 Boundary/Negative Tests)

    @MainActor
    func test_T2_F17_singlePetNoUnfollowOrDeleteControls() throws {
        let container = try E2ETestSupport.makeTestContainer()
        let context = ModelContext(container)
        let coordinator = StepSyncCoordinator(modelContext: context, stepService: E2EMockHealthKitStepService(), calendar: E2ETestSupport.taipeiCalendar)
        let (_, rabbit) = try coordinator.bootstrapIfNeeded()

        let sheet = PetPickerSheet(coordinator: coordinator, activePetId: rabbit.id).modelContainer(container)
        let (window, _) = E2ETestSupport.host(sheet)
        defer { window.isHidden = true }
        E2ETestSupport.pumpRunLoop(0.1)

        let strings = E2ETestSupport.collectAccessibilityStrings(in: window).joined(separator: " ")
        XCTAssertTrue(strings.contains("米克斯兔"))
        XCTAssertTrue(strings.contains("跟隨中"))
        XCTAssertFalse(strings.contains("取消跟隨"))
        XCTAssertFalse(strings.contains("移除跟隨"))
        XCTAssertFalse(strings.contains("刪除"))
    }

    @MainActor
    func test_T2_F17_tapAlreadyActivePetIsNoOp() throws {
        let container = try E2ETestSupport.makeTestContainer()
        let context = ModelContext(container)
        let coordinator = StepSyncCoordinator(modelContext: context, stepService: E2EMockHealthKitStepService(), calendar: E2ETestSupport.taipeiCalendar)
        let (appState, rabbit) = try coordinator.bootstrapIfNeeded()

        let sheet = PetPickerSheet(coordinator: coordinator, activePetId: rabbit.id).modelContainer(container)
        let (window, _) = E2ETestSupport.host(sheet)
        defer { window.isHidden = true }
        E2ETestSupport.pumpRunLoop(0.1)

        _ = activateElement(withIdentifier: "picker_row_\(rabbit.id.uuidString)", in: window)
        E2ETestSupport.pumpRunLoop(0.1)
        XCTAssertEqual(appState.activePetId, rabbit.id)
    }

    @MainActor
    func test_T2_F17_switchToMissingPetIdLeavesActivePetUnchanged() async throws {
        let container = try E2ETestSupport.makeTestContainer()
        let context = ModelContext(container)
        let coordinator = StepSyncCoordinator(modelContext: context, stepService: E2EMockHealthKitStepService(), calendar: E2ETestSupport.taipeiCalendar)
        let (appState, rabbit) = try coordinator.bootstrapIfNeeded()

        do {
            try await coordinator.switchActivePet(to: UUID())
            XCTFail("Expected switchActivePet with non-existent UUID to throw")
        } catch {
            XCTAssertEqual(appState.activePetId, rabbit.id)
        }
    }

    @MainActor
    func test_T2_F17_pickerDisplaysExtremeStagesEggAndFinalUncapped() throws {
        let container = try E2ETestSupport.makeTestContainer()
        let context = ModelContext(container)
        let coordinator = StepSyncCoordinator(modelContext: context, stepService: E2EMockHealthKitStepService(), calendar: E2ETestSupport.taipeiCalendar)
        let (_, rabbit) = try coordinator.bootstrapIfNeeded()
        let cat = PetRecord(id: UUID(), breedId: "cat_mix", species: "cat", tierLevel: 0, slotType: "ground", accumulatedSteps: 75_000, createdAt: Date().addingTimeInterval(10))
        context.insert(cat)
        try context.save()

        let sheet = PetPickerSheet(coordinator: coordinator, activePetId: rabbit.id).modelContainer(container)
        let (window, _) = E2ETestSupport.host(sheet)
        defer { window.isHidden = true }
        E2ETestSupport.pumpRunLoop(0.1)

        let strings = E2ETestSupport.collectAccessibilityStrings(in: window).joined(separator: " ")
        XCTAssertTrue(strings.contains("蛋"))
        XCTAssertTrue(strings.contains("完全期"))
        XCTAssertTrue(strings.contains("75,000") || strings.contains("75000"))
    }

    @MainActor
    func test_T2_F17_rapidConsecutiveSwitchesPreserveTotalSteps() async throws {
        let container = try E2ETestSupport.makeTestContainer()
        let context = ModelContext(container)
        let clock = MutableClock(E2ETestSupport.makeDate(year: 2025, month: 12, day: 1))
        let key = E2ETestSupport.dateKey(for: clock.now)
        let mock = E2EMockHealthKitStepService()
        let coordinator = StepSyncCoordinator(modelContext: context, stepService: mock, calendar: E2ETestSupport.taipeiCalendar, nowProvider: clock.nowProvider)
        let (appState, rabbit) = try coordinator.bootstrapIfNeeded()
        let cat = PetRecord(id: UUID(), breedId: "cat_mix", species: "cat", tierLevel: 0, slotType: "ground", accumulatedSteps: 0, createdAt: Date().addingTimeInterval(1))
        context.insert(cat)
        try context.save()

        mock.setSteps(1000, for: key)
        try await coordinator.syncNow()

        mock.setSteps(1200, for: key)
        try await coordinator.switchActivePet(to: cat.id)
        mock.setSteps(1500, for: key)
        try await coordinator.switchActivePet(to: rabbit.id)
        mock.setSteps(1650, for: key)
        try await coordinator.syncNow()

        XCTAssertEqual(rabbit.accumulatedSteps + cat.accumulatedSteps, appState.totalLifetimeSteps)
        XCTAssertEqual(appState.totalLifetimeSteps, 650)
    }

    // MARK: - F18: SettingsView (5 Boundary/Negative Tests)

    @MainActor
    func test_T2_F18_goalBelowMinimumOrNegativeRejectedOrClamped() throws {
        let container = try E2ETestSupport.makeTestContainer()
        let context = ModelContext(container)
        let coordinator = StepSyncCoordinator(modelContext: context, stepService: E2EMockHealthKitStepService(), calendar: E2ETestSupport.taipeiCalendar)
        let (appState, _) = try coordinator.bootstrapIfNeeded()
        appState.dailyStepGoal = 1000
        try context.save()

        let settings = SettingsView(
            appState: appState,
            healthKitService: E2EMockHealthKitStepService(),
            motionAuthStatusProvider: { .authorized },
            openURLHandler: { _ in }
        ).modelContainer(container)

        let (window, _) = E2ETestSupport.host(settings)
        defer { window.isHidden = true }
        E2ETestSupport.pumpRunLoop(0.1)

        if let goalElement = E2ETestSupport.findAccessibilityElement(withIdentifier: "settings_goal_control", in: window) as? NSObject {
            goalElement.accessibilityDecrement()
            goalElement.accessibilityDecrement()
            E2ETestSupport.pumpRunLoop(0.05)
        }
        if let stepper = findControls(in: window).compactMap({ $0 as? UIStepper }).first {
            XCTAssertGreaterThanOrEqual(stepper.minimumValue, 1000)
            stepper.value = 0
            stepper.sendActions(for: .valueChanged)
            E2ETestSupport.pumpRunLoop(0.05)
        }
        XCTAssertGreaterThanOrEqual(appState.dailyStepGoal, 1000)
    }

    @MainActor
    func test_T2_F18_goalMinimumAndHighValidBoundsPersist() throws {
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
        defer { window.isHidden = true }
        E2ETestSupport.pumpRunLoop(0.1)

        appState.dailyStepGoal = 1000
        try context.save()
        XCTAssertEqual(try ModelContext(container).fetch(FetchDescriptor<AppState>()).first?.dailyStepGoal, 1000)

        appState.dailyStepGoal = 50_000
        try context.save()
        XCTAssertEqual(try ModelContext(container).fetch(FetchDescriptor<AppState>()).first?.dailyStepGoal, 50_000)
    }

    @MainActor
    func test_T2_F18_healthDataUnavailableStatusHandled() throws {
        let container = try E2ETestSupport.makeTestContainer()
        let context = ModelContext(container)
        let coordinator = StepSyncCoordinator(modelContext: context, stepService: E2EMockHealthKitStepService(), calendar: E2ETestSupport.taipeiCalendar)
        let (appState, _) = try coordinator.bootstrapIfNeeded()

        let mockHK = E2EMockHealthKitStepService()
        mockHK.isHealthDataAvailable = false

        let settings = SettingsView(
            appState: appState,
            healthKitService: mockHK,
            motionAuthStatusProvider: { .authorized },
            openURLHandler: { _ in }
        ).modelContainer(container)

        let (window, _) = E2ETestSupport.host(settings)
        defer { window.isHidden = true }
        E2ETestSupport.pumpRunLoop(0.1)

        XCTAssertNotNil(E2ETestSupport.findAccessibilityElement(withIdentifier: "settings_healthkit_status", in: window))
    }

    @MainActor
    func test_T2_F18_coreMotionDeniedAndRestrictedStatuses() throws {
        let container = try E2ETestSupport.makeTestContainer()
        let context = ModelContext(container)
        let coordinator = StepSyncCoordinator(modelContext: context, stepService: E2EMockHealthKitStepService(), calendar: E2ETestSupport.taipeiCalendar)
        let (appState, _) = try coordinator.bootstrapIfNeeded()

        for status in [CMAuthorizationStatus.denied, .restricted] {
            let settings = SettingsView(
                appState: appState,
                healthKitService: E2EMockHealthKitStepService(),
                motionAuthStatusProvider: { status },
                openURLHandler: { _ in }
            ).modelContainer(container)

            let (window, _) = E2ETestSupport.host(settings)
            defer { window.isHidden = true }
            E2ETestSupport.pumpRunLoop(0.1)

            XCTAssertNotNil(E2ETestSupport.findAccessibilityElement(withIdentifier: "settings_coremotion_status", in: window))
            XCTAssertNotNil(E2ETestSupport.findAccessibilityElement(withIdentifier: "settings_system_settings_btn", in: window))
        }
    }

    @MainActor
    func test_T2_F18_zeroForbiddenControlsPresentOnScrollOrSubsections() throws {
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
        defer { window.isHidden = true }
        E2ETestSupport.pumpRunLoop(0.1)

        let strings = E2ETestSupport.collectAccessibilityStrings(in: window).joined(separator: " ")
        for forbidden in ["通知", "節慶", "保持螢幕", "螢幕恆亮", "省電模式", "資料重設", "清除資料"] {
            XCTAssertFalse(strings.contains(forbidden), "Forbidden setting text found: \(forbidden)")
        }
    }

    // MARK: - F19: Placeholder Assets.xcassets Contract (6 Boundary/Negative Tests)

    func test_T2_F19_all36AssetPNGsHaveValidAlphaAndDimensions() throws {
        let required = RepoAuditHelper.requiredAssetNames
        XCTAssertEqual(required.count, 36)
        let found = findImagesets(namedSet: Set(required))
        XCTAssertEqual(found.count, 36, "Missing imagesets: \(Set(required).subtracting(found.keys))")

        for name in required {
            let imagesetURL = try XCTUnwrap(found[name])
            let contentsURL = imagesetURL.appendingPathComponent("Contents.json")
            let jsonData = try Data(contentsOf: contentsURL)
            let jsonObj = try JSONSerialization.jsonObject(with: jsonData) as? [String: Any]
            let images = try XCTUnwrap(jsonObj?["images"] as? [[String: Any]])
            let filename = try XCTUnwrap(images.compactMap { $0["filename"] as? String }.first)
            let pngURL = imagesetURL.appendingPathComponent(filename)

            let source = try XCTUnwrap(CGImageSourceCreateWithURL(pngURL as CFURL, nil), "Unable to read PNG for \(name)")
            let cgImage = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
            XCTAssertGreaterThan(cgImage.width, 0, "\(name) width must be > 0")
            XCTAssertGreaterThan(cgImage.height, 0, "\(name) height must be > 0")

            let alpha = cgImage.alphaInfo
            let hasAlpha = alpha != .none && alpha != .noneSkipLast && alpha != .noneSkipFirst
            XCTAssertEqual(hasAlpha, name != "bg_forest_default", "\(name) has unexpected alpha format (alphaInfo=\(alpha.rawValue))")
        }
    }

    func test_T2_F19_all36AssetContentsJsonValid() throws {
        let required = RepoAuditHelper.requiredAssetNames
        let found = findImagesets(namedSet: Set(required))
        for name in required {
            let imagesetURL = try XCTUnwrap(found[name], "Missing imageset \(name)")
            let contentsURL = imagesetURL.appendingPathComponent("Contents.json")
            let data = try Data(contentsOf: contentsURL)
            let json = try JSONSerialization.jsonObject(with: data) as? [String: Any]
            let images = try XCTUnwrap(json?["images"] as? [[String: Any]], "Invalid Contents.json images array in \(name)")
            XCTAssertFalse(images.isEmpty)
            let filenames = images.compactMap { $0["filename"] as? String }
            XCTAssertFalse(filenames.isEmpty, "Missing filename in \(name)/Contents.json")
            for filename in filenames {
                XCTAssertTrue(FileManager.default.fileExists(atPath: imagesetURL.appendingPathComponent(filename).path), "Missing PNG file \(filename) in \(name)")
            }
        }
    }

    func test_T2_F19_caseSensitiveExactNamingMatch() {
        let required = RepoAuditHelper.requiredAssetNames
        let found = findImagesets(namedSet: Set(required))
        for name in required {
            XCTAssertEqual(name, name.lowercased(), "Asset name \(name) should be strictly lowercase")
            let url = found[name]
            XCTAssertEqual(url?.deletingPathExtension().lastPathComponent, name)
        }
    }

    func test_T2_F19_backgroundTilesHaveWideSeamlessAspect() throws {
        let found = findImagesets(namedSet: Set(["bg_far", "bg_mid", "bg_fore"]))
        for name in ["bg_far", "bg_mid", "bg_fore"] {
            let dir = try XCTUnwrap(found[name])
            let contents = try JSONSerialization.jsonObject(with: Data(contentsOf: dir.appendingPathComponent("Contents.json"))) as? [String: Any]
            let filename = try XCTUnwrap((contents?["images"] as? [[String: Any]])?.compactMap { $0["filename"] as? String }.first)
            let image = try XCTUnwrap(UIImage(contentsOfFile: dir.appendingPathComponent(filename).path))
            XCTAssertGreaterThanOrEqual(image.size.width * image.scale, 512)
            XCTAssertGreaterThanOrEqual(image.size.height * image.scale, 256)
            XCTAssertGreaterThanOrEqual(image.size.width, image.size.height)
        }
    }

    @MainActor
    func test_T2_F19_unreleasedBreedAssetLookupDoesNotCrashScene() {
        let petRig = PetRigNode()
        petRig.configure(breedId: "cat_mix", stage: .egg)
        petRig.configure(breedId: "cat_mix", stage: .juvenile)
        XCTAssertEqual(petRig.currentBreedId, "cat_mix")
        XCTAssertEqual(petRig.currentStage, .juvenile)
    }

    func test_T2_F19_decemberPropDimensionsNonTiny() throws {
        let props = ["holiday_christmas_particle", "holiday_christmas_prop_1", "holiday_christmas_prop_2"]
        let found = findImagesets(namedSet: Set(props))
        for name in props {
            let dir = try XCTUnwrap(found[name])
            let contents = try JSONSerialization.jsonObject(with: Data(contentsOf: dir.appendingPathComponent("Contents.json"))) as? [String: Any]
            let filename = try XCTUnwrap((contents?["images"] as? [[String: Any]])?.compactMap { $0["filename"] as? String }.first)
            let source = try XCTUnwrap(CGImageSourceCreateWithURL(dir.appendingPathComponent(filename) as CFURL, nil))
            let cgImage = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
            XCTAssertGreaterThanOrEqual(cgImage.width, 16)
            XCTAssertGreaterThanOrEqual(cgImage.height, 16)
            let alpha = cgImage.alphaInfo
            XCTAssertTrue(alpha != .none && alpha != .noneSkipLast && alpha != .noneSkipFirst)
        }
    }
}
