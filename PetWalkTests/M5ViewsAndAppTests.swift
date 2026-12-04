import CoreMotion
import HealthKit
import SwiftData
import SwiftUI
import UIKit
import XCTest
@testable import PetWalk

private final class M5MockHealthKitService: HealthKitStepProviding, @unchecked Sendable {
    private let lock = NSLock()

    private var _isHealthDataAvailable: Bool = true
    private var _authorizationStatus: HKAuthorizationRequestStatus = .unnecessary
    private var _statusAfterRequest: HKAuthorizationRequestStatus?
    private var _requestAuthError: Error?
    private var _requestAuthorizationCallCount: Int = 0
    private var _stepsByDateKey: [String: Int] = [:]
    private var _errorToThrowOnSwitch: Error?
    private var _shouldSuspendFetchSteps: Bool = false
    private var _fetchStepsContinuation: CheckedContinuation<Void, Never>?

    var isHealthDataAvailable: Bool {
        get { lock.withLock { _isHealthDataAvailable } }
        set { lock.withLock { _isHealthDataAvailable = newValue } }
    }

    var authorizationStatus: HKAuthorizationRequestStatus {
        get { lock.withLock { _authorizationStatus } }
        set { lock.withLock { _authorizationStatus = newValue } }
    }

    var statusAfterRequest: HKAuthorizationRequestStatus? {
        get { lock.withLock { _statusAfterRequest } }
        set { lock.withLock { _statusAfterRequest = newValue } }
    }

    var requestAuthError: Error? {
        get { lock.withLock { _requestAuthError } }
        set { lock.withLock { _requestAuthError = newValue } }
    }

    var requestAuthorizationCallCount: Int {
        lock.withLock { _requestAuthorizationCallCount }
    }

    var errorToThrowOnSwitch: Error? {
        get { lock.withLock { _errorToThrowOnSwitch } }
        set { lock.withLock { _errorToThrowOnSwitch = newValue } }
    }

    var shouldSuspendFetchSteps: Bool {
        get { lock.withLock { _shouldSuspendFetchSteps } }
        set { lock.withLock { _shouldSuspendFetchSteps = newValue } }
    }

    func resumeFetchSteps() {
        let continuation = lock.withLock {
            let cont = _fetchStepsContinuation
            _fetchStepsContinuation = nil
            _shouldSuspendFetchSteps = false
            return cont
        }
        continuation?.resume()
    }

    func setSteps(_ steps: Int, forDateKey key: String) {
        lock.withLock {
            _stepsByDateKey[key] = steps
        }
    }

    func requestAuthorization() async throws {
        let errorToThrow: Error? = lock.withLock {
            _requestAuthorizationCallCount += 1
            if let err = _requestAuthError {
                return err
            }
            if let nextStatus = _statusAfterRequest {
                _authorizationStatus = nextStatus
            }
            return nil
        }
        if let errorToThrow {
            throw errorToThrow
        }
    }

    func authorizationRequestStatus() async throws -> HKAuthorizationRequestStatus {
        lock.withLock { _authorizationStatus }
    }

    func fetchSteps(for date: Date, calendar: Calendar) async throws -> Int {
        if lock.withLock({ _shouldSuspendFetchSteps }) {
            await withCheckedContinuation { continuation in
                let shouldResumeImmediately = lock.withLock {
                    if _shouldSuspendFetchSteps {
                        _fetchStepsContinuation = continuation
                        return false
                    }
                    return true
                }
                if shouldResumeImmediately {
                    continuation.resume()
                }
            }
        }
        if let err = lock.withLock({ _errorToThrowOnSwitch }) {
            throw err
        }
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = calendar.timeZone
        let comps = cal.dateComponents([.year, .month, .day], from: date)
        let key = String(format: "%04d-%02d-%02d", comps.year ?? 0, comps.month ?? 0, comps.day ?? 0)
        return lock.withLock { _stepsByDateKey[key] ?? 0 }
    }
}

@MainActor
final class M5ViewsAndAppTests: XCTestCase {
    private var activeWindows: [UIWindow] = []

    override func tearDown() async throws {
        for window in activeWindows {
            window.isHidden = true
            window.rootViewController = nil
        }
        activeWindows.removeAll()
        try await super.tearDown()
    }

    // MARK: - Hosting & Accessibility Helpers

    private func hostWindow<V: View>(
        _ view: V,
        container: ModelContainer,
        size: CGSize = CGSize(width: 393, height: 852)
    ) -> (window: UIWindow, rootView: UIView) {
        let controller = UIHostingController(rootView: view.modelContainer(container))
        let window: UIWindow
        if let windowScene = UIApplication.shared.connectedScenes
            .compactMap({ $0 as? UIWindowScene })
            .first {
            window = UIWindow(windowScene: windowScene)
            window.frame = CGRect(origin: .zero, size: size)
        } else {
            window = UIWindow(frame: CGRect(origin: .zero, size: size))
        }
        window.rootViewController = controller
        window.makeKeyAndVisible()
        controller.view.frame = window.bounds
        controller.view.setNeedsLayout()
        controller.view.layoutIfNeeded()
        activeWindows.append(window)
        pumpRunLoop(seconds: 0.12)
        return (window, controller.view)
    }

    private func hostView<V: View>(
        _ view: V,
        container: ModelContainer,
        size: CGSize = CGSize(width: 393, height: 852)
    ) -> UIView {
        hostWindow(view, container: container, size: size).rootView
    }

    private func collectPresentedStrings(from window: UIWindow) -> [String] {
        var strings: [String] = []
        var current = window.rootViewController?.presentedViewController
        var visitedVCs = Set<ObjectIdentifier>()

        while let vc = current {
            let id = ObjectIdentifier(vc)
            guard !visitedVCs.contains(id) else { break }
            visitedVCs.insert(id)

            if let alert = vc as? UIAlertController {
                if let title = alert.title, !title.isEmpty {
                    strings.append(title)
                }
                if let message = alert.message, !message.isEmpty {
                    strings.append(message)
                }
                for action in alert.actions {
                    if let title = action.title, !title.isEmpty {
                        strings.append(title)
                    }
                }
            }
            if let presentedView = vc.view {
                strings.append(contentsOf: collectAllStrings(in: presentedView))
            }
            current = vc.presentedViewController
        }

        if let sceneWindows = window.windowScene?.windows {
            for sceneWindow in sceneWindows where sceneWindow !== window && !sceneWindow.isHidden {
                strings.append(contentsOf: collectAllStrings(in: sceneWindow))
            }
        }
        return strings
    }

    private func pumpRunLoop(seconds: TimeInterval = 0.08) {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline {
            RunLoop.main.run(mode: .default, before: deadline)
        }
    }

    private func collectAccessibilityNodes(in root: Any) -> [NSObject] {
        var result: [NSObject] = []
        var visited = Set<ObjectIdentifier>()

        func visit(_ node: Any) {
            let obj = node as AnyObject
            let id = ObjectIdentifier(obj)
            guard !visited.contains(id) else { return }
            visited.insert(id)

            if let nsObj = node as? NSObject {
                result.append(nsObj)
            }

            if let view = node as? UIView {
                for subview in view.subviews {
                    visit(subview)
                }
                if let elements = view.accessibilityElements {
                    for element in elements {
                        visit(element)
                    }
                }
                let count = view.accessibilityElementCount()
                if count != NSNotFound && count > 0 {
                    for index in 0..<count {
                        if let child = view.accessibilityElement(at: index) {
                            visit(child)
                        }
                    }
                }
            } else if let nsObj = node as? NSObject {
                if let elements = nsObj.accessibilityElements {
                    for element in elements {
                        visit(element)
                    }
                }
                let count = nsObj.accessibilityElementCount()
                if count != NSNotFound && count > 0 {
                    for index in 0..<count {
                        if let child = nsObj.accessibilityElement(at: index) {
                            visit(child)
                        }
                    }
                }
            }
        }

        visit(root)
        return result
    }

    private func findElement(withIdentifier identifier: String, in root: UIView) -> NSObject? {
        for node in collectAccessibilityNodes(in: root) {
            if let identifiable = node as? UIAccessibilityIdentification,
               identifiable.accessibilityIdentifier == identifier {
                return node
            }
        }
        return nil
    }

    private func collectAllStrings(in root: UIView) -> [String] {
        var strings: [String] = []
        for node in collectAccessibilityNodes(in: root) {
            if let label = node.accessibilityLabel, !label.isEmpty {
                strings.append(label)
            }
            if let value = node.accessibilityValue, !value.isEmpty {
                strings.append(value)
            }
            if let uiLabel = node as? UILabel, let text = uiLabel.text, !text.isEmpty {
                strings.append(text)
            }
            if let uiButton = node as? UIButton, let title = uiButton.title(for: .normal), !title.isEmpty {
                strings.append(title)
            }
        }
        return strings
    }

    @discardableResult
    private func activateElement(withIdentifier identifier: String, in root: UIView) -> Bool {
        guard let element = findElement(withIdentifier: identifier, in: root) else {
            return false
        }
        if let control = element as? UIControl {
            guard control.isEnabled else { return false }
            control.sendActions(for: .touchUpInside)
            return true
        }
        return element.accessibilityActivate()
    }

    private func makeUTCDate(year: Int, month: Int, day: Int) -> Date {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0)!
        return cal.date(from: DateComponents(year: year, month: month, day: day, hour: 12))!
    }

    // MARK: - PetWalkApp Tests

    func testPetWalkAppTestHostGuardAndInMemoryContainer() throws {
        XCTAssertTrue(PetWalkApp.isRunningUnitTests)

        let container = try PetWalkApp.makePetWalkContainer(inMemory: true)
        let service = M5MockHealthKitService()
        let coordinator = StepSyncCoordinator(modelContext: container.mainContext, stepService: service)
        let seeded = try coordinator.bootstrapIfNeeded()

        XCTAssertEqual(seeded.activePet.breedId, "rabbit_mix")
        XCTAssertEqual(seeded.appState.dailyStepGoal, 8000)
        XCTAssertEqual(seeded.appState.activePetId, seeded.activePet.id)
    }

    // MARK: - MainWalkView Tests

    func testMainWalkViewRendersHUDAndControlsAndFinalUncappedFormat() async throws {
        let container = try PetWalkApp.makePetWalkContainer(inMemory: true)
        let context = container.mainContext
        let service = M5MockHealthKitService()
        var utcCal = Calendar(identifier: .gregorian)
        utcCal.timeZone = TimeZone(secondsFromGMT: 0)!
        let now = makeUTCDate(year: 2026, month: 5, day: 10)
        service.setSteps(4850, forDateKey: "2026-05-10")

        let coordinator = StepSyncCoordinator(
            modelContext: context,
            stepService: service,
            calendar: utcCal,
            nowProvider: { now }
        )
        let seeded = try coordinator.bootstrapIfNeeded()
        try await coordinator.syncNow()

        seeded.activePet.accumulatedSteps = 4850
        try context.save()

        let motionService = MotionStateService()
        let (window, rootView) = hostWindow(
            MainWalkView(
                coordinator: coordinator,
                motionService: motionService,
                healthKitService: service,
                motionAuthStatusProvider: { .authorized }
            ),
            container: container
        )

        let todayNode = try XCTUnwrap(findElement(withIdentifier: "hud_today_steps", in: rootView))
        XCTAssertTrue((todayNode.accessibilityLabel ?? "").contains("今日步數 4,850"))

        XCTAssertEqual(Int((GrowthStage.progress(for: 4850) * 100).rounded()), 52)
        let progressNode = try XCTUnwrap(findElement(withIdentifier: "hud_progress_bar", in: rootView))
        XCTAssertEqual(progressNode.accessibilityValue, "52%")

        let statusNode = try XCTUnwrap(findElement(withIdentifier: "hud_pet_status", in: rootView))
        XCTAssertEqual(statusNode.accessibilityLabel, "米克斯兔 · 幼年期")

        let petStepsNode = try XCTUnwrap(findElement(withIdentifier: "hud_pet_steps", in: rootView))
        XCTAssertEqual(petStepsNode.accessibilityLabel, "4,850 / 8,000 步")

        XCTAssertNotNil(findElement(withIdentifier: "btn_switch_pet", in: rootView))
        let encyclopediaNode = try XCTUnwrap(findElement(withIdentifier: "btn_encyclopedia", in: rootView))
        if let control = encyclopediaNode as? UIControl {
            XCTAssertTrue(control.isEnabled)
        }
        XCTAssertNotNil(findElement(withIdentifier: "btn_settings", in: rootView))

        let strings = collectAllStrings(in: rootView).joined(separator: " ")
        XCTAssertTrue(strings.contains("未開放"))

        // Mutate to .final stage and verify uncapped display + @Query reactivity
        seeded.activePet.accumulatedSteps = 50_000
        try context.save()
        pumpRunLoop(seconds: 0.15)

        let finalProgressNode = try XCTUnwrap(findElement(withIdentifier: "hud_progress_bar", in: rootView))
        XCTAssertEqual(finalProgressNode.accessibilityValue, "100%")

        let finalStatus = try XCTUnwrap(findElement(withIdentifier: "hud_pet_status", in: rootView))
        XCTAssertEqual(finalStatus.accessibilityLabel, "米克斯兔 · 完全期")

        let finalSteps = try XCTUnwrap(findElement(withIdentifier: "hud_pet_steps", in: rootView))
        let finalLabel = finalSteps.accessibilityLabel ?? ""
        XCTAssertTrue(finalLabel.contains("已完全成長"))
        XCTAssertTrue(finalLabel.contains("50,000"))
        XCTAssertFalse(finalLabel.contains("/ 34,000"))

        XCTAssertTrue(activateElement(withIdentifier: "btn_encyclopedia", in: rootView))
        pumpRunLoop(seconds: 0.2)
        let presentedAlertStrings = collectPresentedStrings(from: window).joined(separator: " ")
        XCTAssertTrue(presentedAlertStrings.contains("敬請期待"))
        window.rootViewController?.dismiss(animated: false)
        pumpRunLoop(seconds: 0.08)
    }

    func testAppAppearanceUpdatesPresentedViewAndRestoresSystemStyle() throws {
        let container = try PetWalkApp.makePetWalkContainer(inMemory: true)
        let (window, rootView) = hostWindow(Color.clear, container: container)
        let appearanceView = AppWindowAppearance.AppearanceView()
        appearanceView.style = AppAppearance.light.interfaceStyle
        rootView.addSubview(appearanceView)

        let presented = UIViewController()
        try XCTUnwrap(window.rootViewController).present(presented, animated: false)
        pumpRunLoop(seconds: 0.1)
        XCTAssertTrue(presented.view.window === window)
        XCTAssertEqual(presented.traitCollection.userInterfaceStyle, .light)

        appearanceView.style = AppAppearance.dark.interfaceStyle
        pumpRunLoop(seconds: 0.1)
        XCTAssertEqual(window.overrideUserInterfaceStyle, .dark)
        XCTAssertEqual(presented.traitCollection.userInterfaceStyle, .dark)

        appearanceView.style = AppAppearance.system.interfaceStyle
        pumpRunLoop(seconds: 0.1)
        XCTAssertEqual(window.overrideUserInterfaceStyle, .unspecified)
        XCTAssertEqual(presented.traitCollection.userInterfaceStyle, window.traitCollection.userInterfaceStyle)
    }

    func testMainWalkViewOpensPetPickerAndSettingsSheets() throws {
        let container = try PetWalkApp.makePetWalkContainer(inMemory: true)
        let context = container.mainContext
        let service = M5MockHealthKitService()
        let coordinator = StepSyncCoordinator(modelContext: context, stepService: service)
        let seeded = try coordinator.bootstrapIfNeeded()
        try context.save()

        let motionService = MotionStateService()
        let (pickerWindow, pickerRootView) = hostWindow(
            MainWalkView(
                coordinator: coordinator,
                motionService: motionService,
                healthKitService: service,
                motionAuthStatusProvider: { .authorized }
            ),
            container: container
        )

        XCTAssertTrue(activateElement(withIdentifier: "btn_switch_pet", in: pickerRootView))
        pumpRunLoop(seconds: 0.25)
        let presentedPicker = try XCTUnwrap(pickerWindow.rootViewController?.presentedViewController)
        if let presentedPickerView = presentedPicker.view {
            XCTAssertNotNil(
                findElement(withIdentifier: "picker_row_\(seeded.activePet.id.uuidString)", in: presentedPickerView)
            )
            XCTAssertNotNil(findElement(withIdentifier: "picker_active_badge", in: presentedPickerView))
        }
        presentedPicker.dismiss(animated: false)
        pumpRunLoop(seconds: 0.08)
        pickerWindow.isHidden = true

        let (settingsWindow, settingsRootView) = hostWindow(
            MainWalkView(
                coordinator: coordinator,
                motionService: motionService,
                healthKitService: service,
                motionAuthStatusProvider: { .authorized }
            ),
            container: container
        )

        XCTAssertTrue(activateElement(withIdentifier: "btn_settings", in: settingsRootView))
        pumpRunLoop(seconds: 0.25)
        let presentedSettings = try XCTUnwrap(settingsWindow.rootViewController?.presentedViewController)
        if let presentedSettingsView = presentedSettings.view {
            XCTAssertNotNil(findElement(withIdentifier: "settings_goal_control", in: presentedSettingsView))
            XCTAssertNotNil(findElement(withIdentifier: "settings_healthkit_status", in: presentedSettingsView))
        }
        presentedSettings.dismiss(animated: false)
        pumpRunLoop(seconds: 0.08)
    }

    // MARK: - PetPickerSheet Tests

    func testPetPickerSheetListsPetsAndSwitchesAtomicallyWithoutUnfollowControls() async throws {
        let container = try PetWalkApp.makePetWalkContainer(inMemory: true)
        let context = container.mainContext
        let service = M5MockHealthKitService()
        var utcCal = Calendar(identifier: .gregorian)
        utcCal.timeZone = TimeZone(secondsFromGMT: 0)!
        let now = makeUTCDate(year: 2026, month: 5, day: 10)
        service.setSteps(1000, forDateKey: "2026-05-10")

        let coordinator = StepSyncCoordinator(
            modelContext: context,
            stepService: service,
            calendar: utcCal,
            nowProvider: { now }
        )
        let seeded = try coordinator.bootstrapIfNeeded()
        try await coordinator.syncNow()

        let cat = PetRecord(
            breedId: "cat_mix",
            species: "cat",
            accumulatedSteps: 2000,
            createdAt: Date().addingTimeInterval(60)
        )
        context.insert(cat)
        try context.save()

        service.setSteps(1300, forDateKey: "2026-05-10")

        var didSwitchCalled = false
        let rootView = hostView(
            PetPickerSheet(
                coordinator: coordinator,
                activePetId: seeded.activePet.id,
                onDidSwitch: { didSwitchCalled = true }
            ),
            container: container
        )

        XCTAssertNotNil(findElement(withIdentifier: "picker_row_\(seeded.activePet.id.uuidString)", in: rootView))
        XCTAssertNotNil(findElement(withIdentifier: "picker_row_\(cat.id.uuidString)", in: rootView))
        let badge = try XCTUnwrap(findElement(withIdentifier: "picker_active_badge", in: rootView))
        XCTAssertEqual(badge.accessibilityLabel, "跟隨中")

        let allText = collectAllStrings(in: rootView).joined(separator: " ")
        XCTAssertFalse(allText.contains("取消跟隨"))
        XCTAssertFalse(allText.contains("移除跟隨"))
        XCTAssertFalse(allText.contains("不跟隨"))
        XCTAssertFalse(allText.contains("刪除"))

        // Tapping active pet is a no-op
        XCTAssertTrue(activateElement(withIdentifier: "picker_row_\(seeded.activePet.id.uuidString)", in: rootView))
        pumpRunLoop(seconds: 0.1)
        XCTAssertEqual(seeded.appState.activePetId, seeded.activePet.id)
        XCTAssertFalse(didSwitchCalled)

        // Tapping inactive pet switches atomically and settles +300 steps to rabbit_mix first
        XCTAssertTrue(activateElement(withIdentifier: "picker_row_\(cat.id.uuidString)", in: rootView))
        pumpRunLoop(seconds: 0.2)

        XCTAssertTrue(didSwitchCalled)
        XCTAssertEqual(seeded.appState.activePetId, cat.id)
        XCTAssertEqual(seeded.activePet.accumulatedSteps, 300)
        XCTAssertEqual(cat.accumulatedSteps, 2000)
    }

    // MARK: - SettingsView Tests

    func testSettingsViewGoalStepperHealthKitRequestCoreMotionAndOpenURL() throws {
        let container = try PetWalkApp.makePetWalkContainer(inMemory: true)
        let context = container.mainContext
        let service = M5MockHealthKitService()
        service.authorizationStatus = .shouldRequest
        service.statusAfterRequest = .unnecessary

        let pet = PetRecord()
        context.insert(pet)
        let appState = AppState(dailyStepGoal: 8000, activePetId: pet.id)
        context.insert(appState)
        try context.save()

        var openedURLs: [URL] = []
        let rootView = hostView(
            SettingsView(
                appState: appState,
                healthKitService: service,
                motionAuthStatusProvider: { .denied },
                openURLHandler: { openedURLs.append($0) }
            ),
            container: container
        )

        XCTAssertNotNil(findElement(withIdentifier: "settings_goal_control", in: rootView))

        let coreMotionNode = try XCTUnwrap(findElement(withIdentifier: "settings_coremotion_status", in: rootView))
        XCTAssertTrue((coreMotionNode.accessibilityLabel ?? "").contains("已拒絕"))

        let hkNode = try XCTUnwrap(findElement(withIdentifier: "settings_healthkit_status", in: rootView))
        XCTAssertTrue((hkNode.accessibilityLabel ?? "").contains("請求授權"))
        XCTAssertTrue(activateElement(withIdentifier: "settings_healthkit_status", in: rootView))
        pumpRunLoop(seconds: 0.15)

        XCTAssertEqual(service.requestAuthorizationCallCount, 1)
        let hkAfter = try XCTUnwrap(findElement(withIdentifier: "settings_healthkit_status", in: rootView))
        XCTAssertTrue((hkAfter.accessibilityLabel ?? "").contains("已設定"))

        XCTAssertTrue(activateElement(withIdentifier: "settings_system_settings_btn", in: rootView))
        pumpRunLoop(seconds: 0.05)
        XCTAssertEqual(openedURLs.map(\.absoluteString), [UIApplication.openSettingsURLString])

        let allText = collectAllStrings(in: rootView).joined(separator: " ")
        XCTAssertFalse(allText.contains("通知"))
        XCTAssertFalse(allText.contains("節慶"))
        XCTAssertFalse(allText.contains("省電"))
        XCTAssertFalse(allText.contains("重設資料"))

        // Stepper increment / bounds verification & SwiftData persistence via fresh ModelContext
        let expectedGoal: Int
        if let stepper = findElement(withIdentifier: "settings_goal_control", in: rootView) as? UIStepper {
            XCTAssertEqual(stepper.minimumValue, 1000)
            XCTAssertEqual(stepper.maximumValue, 100_000)
            stepper.value = 9500
            stepper.sendActions(for: .valueChanged)
            pumpRunLoop(seconds: 0.08)
            expectedGoal = 9500
        } else {
            let goalNode = try XCTUnwrap(findElement(withIdentifier: "settings_goal_control", in: rootView))
            goalNode.accessibilityIncrement()
            pumpRunLoop(seconds: 0.08)
            expectedGoal = 8500
        }
        XCTAssertEqual(appState.dailyStepGoal, expectedGoal)

        let verificationContext = ModelContext(container)
        let persistedStates = try verificationContext.fetch(FetchDescriptor<AppState>())
        XCTAssertEqual(persistedStates.first?.dailyStepGoal, expectedGoal)
    }

    func testSettingsViewRequestAuthorizationFailurePreservesAndDisplaysErrorMessage() throws {
        let container = try PetWalkApp.makePetWalkContainer(inMemory: true)
        let context = container.mainContext
        let pet = PetRecord()
        context.insert(pet)
        let appState = AppState(dailyStepGoal: 8000, activePetId: pet.id)
        context.insert(appState)
        try context.save()

        let service = M5MockHealthKitService()
        service.authorizationStatus = .shouldRequest
        service.requestAuthError = HealthKitStepServiceError.healthDataUnavailable

        let rootView = hostView(
            SettingsView(
                appState: appState,
                healthKitService: service,
                motionAuthStatusProvider: { .authorized },
                openURLHandler: { _ in }
            ),
            container: container
        )

        let hkBefore = try XCTUnwrap(findElement(withIdentifier: "settings_healthkit_status", in: rootView))
        XCTAssertTrue((hkBefore.accessibilityLabel ?? "").contains("請求授權"))

        XCTAssertTrue(activateElement(withIdentifier: "settings_healthkit_status", in: rootView))
        pumpRunLoop(seconds: 0.2)

        XCTAssertEqual(service.requestAuthorizationCallCount, 1)
        let expectedError = try XCTUnwrap(HealthKitStepServiceError.healthDataUnavailable.errorDescription)
        let allText = collectAllStrings(in: rootView).joined(separator: " ")
        XCTAssertTrue(allText.contains(expectedError))

        let hkAfter = try XCTUnwrap(findElement(withIdentifier: "settings_healthkit_status", in: rootView))
        XCTAssertTrue((hkAfter.accessibilityLabel ?? "").contains("請求授權"))
    }

    func testSettingsViewCoreMotionStatusesAreDistinctAndHealthUnavailableHandled() throws {
        let container = try PetWalkApp.makePetWalkContainer(inMemory: true)
        let context = container.mainContext
        let pet = PetRecord()
        context.insert(pet)
        let appState = AppState(dailyStepGoal: 8000, activePetId: pet.id)
        context.insert(appState)
        try context.save()

        let service = M5MockHealthKitService()
        service.isHealthDataAvailable = false

        var statusTexts: Set<String> = []
        for status in [CMAuthorizationStatus.authorized, .denied, .restricted, .notDetermined] {
            let rootView = hostView(
                SettingsView(
                    appState: appState,
                    healthKitService: service,
                    motionAuthStatusProvider: { status },
                    openURLHandler: { _ in }
                ),
                container: container
            )
            let cmNode = try XCTUnwrap(findElement(withIdentifier: "settings_coremotion_status", in: rootView))
            statusTexts.insert(cmNode.accessibilityLabel ?? "")

            let hkNode = try XCTUnwrap(findElement(withIdentifier: "settings_healthkit_status", in: rootView))
            XCTAssertTrue((hkNode.accessibilityLabel ?? "").contains("不支援"))
        }
        XCTAssertEqual(statusTexts.count, 4)
    }

    func testPetPickerSheetHandlesSwitchErrorWithoutCrashing() async throws {
        let container = try PetWalkApp.makePetWalkContainer(inMemory: true)
        let context = container.mainContext
        let service = M5MockHealthKitService()
        var utcCal = Calendar(identifier: .gregorian)
        utcCal.timeZone = TimeZone(secondsFromGMT: 0)!
        let now = makeUTCDate(year: 2026, month: 5, day: 10)

        let coordinator = StepSyncCoordinator(
            modelContext: context,
            stepService: service,
            calendar: utcCal,
            nowProvider: { now }
        )
        let seeded = try coordinator.bootstrapIfNeeded()
        try await coordinator.syncNow()

        let cat = PetRecord(breedId: "cat_mix", species: "cat", createdAt: Date().addingTimeInterval(60))
        context.insert(cat)
        try context.save()

        service.errorToThrowOnSwitch = HealthKitStepServiceError.healthDataUnavailable
        var didSwitchCalled = false
        let rootView = hostView(
            PetPickerSheet(
                coordinator: coordinator,
                activePetId: seeded.activePet.id,
                onDidSwitch: { didSwitchCalled = true }
            ),
            container: container
        )

        XCTAssertTrue(activateElement(withIdentifier: "picker_row_\(cat.id.uuidString)", in: rootView))
        pumpRunLoop(seconds: 0.2)

        XCTAssertFalse(didSwitchCalled)
        XCTAssertEqual(seeded.appState.activePetId, seeded.activePet.id)

        let expectedError = try XCTUnwrap(HealthKitStepServiceError.healthDataUnavailable.errorDescription)
        let allText = collectAllStrings(in: rootView).joined(separator: " ")
        XCTAssertTrue(allText.contains(expectedError))
    }

    func testPetPickerSheetShowsSyncInProgressErrorWhenSyncIsRunning() async throws {
        let container = try PetWalkApp.makePetWalkContainer(inMemory: true)
        let context = container.mainContext
        let service = M5MockHealthKitService()
        var utcCal = Calendar(identifier: .gregorian)
        utcCal.timeZone = TimeZone(secondsFromGMT: 0)!
        let now = makeUTCDate(year: 2026, month: 5, day: 10)

        let coordinator = StepSyncCoordinator(
            modelContext: context,
            stepService: service,
            calendar: utcCal,
            nowProvider: { now }
        )
        let seeded = try coordinator.bootstrapIfNeeded()
        try await coordinator.syncNow()

        let cat = PetRecord(breedId: "cat_mix", species: "cat", createdAt: Date().addingTimeInterval(60))
        context.insert(cat)
        try context.save()

        let rootView = hostView(
            PetPickerSheet(
                coordinator: coordinator,
                activePetId: seeded.activePet.id
            ),
            container: container
        )

        service.shouldSuspendFetchSteps = true
        let syncTask = Task {
            try? await coordinator.syncNow()
        }
        pumpRunLoop(seconds: 0.05)
        XCTAssertTrue(coordinator.isSyncing)

        XCTAssertTrue(activateElement(withIdentifier: "picker_row_\(cat.id.uuidString)", in: rootView))
        pumpRunLoop(seconds: 0.08)

        let expectedSyncError = try XCTUnwrap(StepSyncCoordinatorError.syncInProgress.errorDescription)
        let allText = collectAllStrings(in: rootView).joined(separator: " ")
        XCTAssertTrue(allText.contains(expectedSyncError))
        XCTAssertEqual(seeded.appState.activePetId, seeded.activePet.id)

        service.resumeFetchSteps()
        await syncTask.value
    }
}
