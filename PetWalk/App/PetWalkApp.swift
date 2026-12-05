import CoreMotion
import HealthKit
import SpriteKit
import SwiftData
import SwiftUI

@main
struct PetWalkApp: App {
    static var isRunningUnitTests: Bool {
        ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
    }

    static func makePetWalkContainer(inMemory: Bool = false) throws -> ModelContainer {
        try PetWalkModelContainerFactory.makePetWalkContainer(inMemory: inMemory)
    }

    @Environment(\.scenePhase) private var scenePhase
    @AppStorage(AppAppearance.storageKey) private var appearance = AppAppearance.system

    private let modelContainer: ModelContainer
    private let healthKitService: HealthKitStepService
    @State private var coordinator: StepSyncCoordinator
    @State private var motionService: MotionStateService

    init() {
        do {
            let isTestHost = Self.isRunningUnitTests
            let container = try Self.makePetWalkContainer(inMemory: isTestHost)
            let hkService = HealthKitStepService()
            let syncCoordinator = StepSyncCoordinator(
                modelContext: container.mainContext,
                stepService: hkService
            )
            let motion = MotionStateService()

            if !isTestHost {
                _ = try syncCoordinator.bootstrapIfNeeded()
            }

            self.modelContainer = container
            self.healthKitService = hkService
            self._coordinator = State(initialValue: syncCoordinator)
            self._motionService = State(initialValue: motion)
        } catch {
            fatalError("Failed to initialize PetWalk ModelContainer: \(error)")
        }
    }

    var body: some Scene {
        WindowGroup {
            Group {
                if Self.isRunningUnitTests {
                    Color.clear
                } else {
                    MainWalkView(
                        coordinator: coordinator,
                        motionService: motionService,
                        healthKitService: healthKitService
                    )
                    .background {
                        AppWindowAppearance(appearance: appearance)
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
                    .task {
                        motionService.startMonitoring()
                        await syncStepsWhenActive()
                    }
                    .onChange(of: scenePhase) { _, newPhase in
                        switch newPhase {
                        case .active:
                            motionService.startMonitoring()
                            Task {
                                await syncStepsWhenActive()
                            }
                        case .background:
                            motionService.stopMonitoring()
                        case .inactive:
                            break
                        @unknown default:
                            break
                        }
                    }
                }
            }
            .modelContainer(modelContainer)
        }
    }

    private func syncStepsWhenActive() async {
        #if DEBUG
        if ProcessInfo.processInfo.environment["PETWALK_UI_TEST_SKIP_HEALTH_SYNC"] == "1" { return }
        #endif
        try? await coordinator.syncNow()
    }
}
