import XCTest
import SwiftData
import SpriteKit
import SwiftUI
import HealthKit
import CoreMotion
import UIKit
import ImageIO
@testable import PetWalk

enum E2ETestError: Error, Equatable {
    case hkDenied
    case hkUnavailable
    case simulatedFailure(String)
}

final class E2EMockHealthKitStepService: HealthKitStepProviding, @unchecked Sendable {
    private let lock = NSLock()
    private let calendar: Calendar

    private var _isHealthDataAvailable: Bool = true
    private var _authorizationStatusToReturn: HKAuthorizationRequestStatus = .unnecessary
    private var _authorizationError: Error?
    private var _fetchError: Error?
    private var _failOnDateKeys: Set<String> = []
    private var _stepsByDateKey: [String: Int] = [:]
    private var _requestAuthorizationCallCount: Int = 0
    private var _fetchedDateKeys: [String] = []

    init(calendar: Calendar = E2ETestSupport.taipeiCalendar) {
        self.calendar = calendar
    }

    var isHealthDataAvailable: Bool {
        get { lock.withLock { _isHealthDataAvailable } }
        set { lock.withLock { _isHealthDataAvailable = newValue } }
    }

    var authorizationStatusToReturn: HKAuthorizationRequestStatus {
        get { lock.withLock { _authorizationStatusToReturn } }
        set { lock.withLock { _authorizationStatusToReturn = newValue } }
    }

    var authorizationError: Error? {
        get { lock.withLock { _authorizationError } }
        set { lock.withLock { _authorizationError = newValue } }
    }

    var fetchError: Error? {
        get { lock.withLock { _fetchError } }
        set { lock.withLock { _fetchError = newValue } }
    }

    var failOnDateKeys: Set<String> {
        get { lock.withLock { _failOnDateKeys } }
        set { lock.withLock { _failOnDateKeys = newValue } }
    }

    var stepsByDateKey: [String: Int] {
        get { lock.withLock { _stepsByDateKey } }
        set { lock.withLock { _stepsByDateKey = newValue } }
    }

    var requestAuthorizationCallCount: Int {
        lock.withLock { _requestAuthorizationCallCount }
    }

    var fetchedDateKeys: [String] {
        lock.withLock { _fetchedDateKeys }
    }

    func setSteps(_ steps: Int, for dateKey: String) {
        lock.withLock {
            _stepsByDateKey[dateKey] = steps
        }
    }

    func resetHistory() {
        lock.withLock {
            _requestAuthorizationCallCount = 0
            _fetchedDateKeys.removeAll()
        }
    }

    func requestAuthorization() async throws {
        let errorToThrow: Error? = lock.withLock {
            _requestAuthorizationCallCount += 1
            if !_isHealthDataAvailable {
                return E2ETestError.hkUnavailable
            }
            return _authorizationError
        }
        if let errorToThrow {
            throw errorToThrow
        }
    }

    func authorizationRequestStatus() async throws -> HKAuthorizationRequestStatus {
        try lock.withLock {
            if !_isHealthDataAvailable {
                return .unknown
            }
            if let authErr = _authorizationError {
                throw authErr
            }
            return _authorizationStatusToReturn
        }
    }

    func fetchSteps(for date: Date, calendar: Calendar) async throws -> Int {
        let effectiveCalendar = calendar
        let key = E2ETestSupport.dateKey(for: date, calendar: effectiveCalendar)
        return try lock.withLock {
            _fetchedDateKeys.append(key)
            if !_isHealthDataAvailable {
                throw E2ETestError.hkUnavailable
            }
            if let fetchErr = _fetchError {
                throw fetchErr
            }
            if _failOnDateKeys.contains(key) {
                throw E2ETestError.simulatedFailure("Simulated fetch failure for \(key)")
            }
            return _stepsByDateKey[key] ?? 0
        }
    }
}

final class MutableClock {
    var now: Date

    init(_ initial: Date) {
        self.now = initial
    }

    var nowProvider: () -> Date {
        { [weak self] in
            self?.now ?? Date()
        }
    }
}

enum E2ETestSupport {
    static var taipeiCalendar: Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.locale = Locale(identifier: "en_US_POSIX")
        cal.timeZone = TimeZone(identifier: "Asia/Taipei") ?? TimeZone(secondsFromGMT: 8 * 3600)!
        return cal
    }

    static func makeDate(
        year: Int,
        month: Int,
        day: Int,
        hour: Int = 10,
        minute: Int = 0,
        second: Int = 0,
        calendar: Calendar = taipeiCalendar
    ) -> Date {
        var components = DateComponents()
        components.calendar = calendar
        components.timeZone = calendar.timeZone
        components.year = year
        components.month = month
        components.day = day
        components.hour = hour
        components.minute = minute
        components.second = second
        return calendar.date(from: components) ?? Date(timeIntervalSince1970: 0)
    }

    static func dateKey(for date: Date, calendar: Calendar = taipeiCalendar) -> String {
        let components = calendar.dateComponents([.year, .month, .day], from: date)
        let year = components.year ?? 1970
        let month = components.month ?? 1
        let day = components.day ?? 1
        return String(format: "%04d-%02d-%02d", year, month, day)
    }

    static func makeTestContainer() throws -> ModelContainer {
        try PetWalkApp.makePetWalkContainer(inMemory: true)
    }

    static func makeFileContainer(at url: URL) throws -> ModelContainer {
        let schema = Schema([AppState.self, PetRecord.self])
        let configuration = ModelConfiguration(schema: schema, url: url)
        return try ModelContainer(for: schema, configurations: [configuration])
    }

    @MainActor
    static func makeHostedWalkScene(
        size: CGSize = CGSize(width: 390, height: 844)
    ) -> (view: SKView, scene: WalkScene) {
        let view = SKView(frame: CGRect(origin: .zero, size: size))
        let scene = WalkScene(size: size)
        scene.scaleMode = .resizeFill
        view.presentScene(scene)
        return (view, scene)
    }

    @MainActor
    static func stepScene(
        _ scene: WalkScene,
        frames: Int = 5,
        dt: TimeInterval = 1.0 / 60.0,
        startTime: TimeInterval = 1.0
    ) {
        scene.update(startTime)
        guard frames > 0 else { return }
        for index in 1...frames {
            scene.update(startTime + (Double(index) * dt))
        }
    }

    @MainActor
    static func host<V: View>(
        _ view: V,
        size: CGSize = CGSize(width: 390, height: 844)
    ) -> (window: UIWindow, controller: UIHostingController<V>) {
        let window: UIWindow
        if let windowScene = UIApplication.shared.connectedScenes
            .compactMap({ $0 as? UIWindowScene })
            .first {
            window = UIWindow(windowScene: windowScene)
            window.frame = CGRect(origin: .zero, size: size)
        } else {
            window = UIWindow(frame: CGRect(origin: .zero, size: size))
        }
        let controller = UIHostingController(rootView: view)
        window.rootViewController = controller
        window.makeKeyAndVisible()
        controller.view.frame = window.bounds
        controller.view.setNeedsLayout()
        controller.view.layoutIfNeeded()
        pumpRunLoop(0.05)
        return (window, controller)
    }

    @MainActor
    static func pumpRunLoop(_ seconds: TimeInterval = 0.05) {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline {
            RunLoop.main.run(mode: .default, before: deadline)
        }
    }

    @MainActor
    static func collectAccessibilityStrings(in view: UIView) -> [String] {
        var results: [String] = []
        var visited = Set<ObjectIdentifier>()

        func appendIfNonEmpty(_ value: String?) {
            guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !trimmed.isEmpty else {
                return
            }
            results.append(trimmed)
        }

        func visitObject(_ obj: AnyObject) {
            let oid = ObjectIdentifier(obj)
            guard !visited.contains(oid) else { return }
            visited.insert(oid)

            if let uiView = obj as? UIView {
                appendIfNonEmpty(uiView.accessibilityIdentifier)
                appendIfNonEmpty(uiView.accessibilityLabel)
                appendIfNonEmpty(uiView.accessibilityValue)
                appendIfNonEmpty(uiView.accessibilityHint)
                if let label = uiView as? UILabel {
                    appendIfNonEmpty(label.text)
                }
                if let button = uiView as? UIButton {
                    appendIfNonEmpty(button.title(for: .normal))
                }
                if let textField = uiView as? UITextField {
                    appendIfNonEmpty(textField.text)
                }
                if let textView = uiView as? UITextView {
                    appendIfNonEmpty(textView.text)
                }
                for subview in uiView.subviews {
                    visitObject(subview)
                }
                if let elements = uiView.accessibilityElements {
                    for element in elements {
                        visitObject(element as AnyObject)
                    }
                }
                let count = uiView.accessibilityElementCount()
                if count != NSNotFound && count > 0 {
                    for index in 0..<count {
                        if let element = uiView.accessibilityElement(at: index) {
                            visitObject(element as AnyObject)
                        }
                    }
                }
            } else if let nsObject = obj as? NSObject {
                appendIfNonEmpty((nsObject as? UIAccessibilityIdentification)?.accessibilityIdentifier)
                appendIfNonEmpty(nsObject.accessibilityLabel)
                appendIfNonEmpty(nsObject.accessibilityValue)
                appendIfNonEmpty(nsObject.accessibilityHint)
                if let elements = nsObject.accessibilityElements {
                    for element in elements {
                        visitObject(element as AnyObject)
                    }
                }
                let count = nsObject.accessibilityElementCount()
                if count != NSNotFound && count > 0 {
                    for index in 0..<count {
                        if let element = nsObject.accessibilityElement(at: index) {
                            visitObject(element as AnyObject)
                        }
                    }
                }
            }
        }

        visitObject(view)
        return results
    }

    @MainActor
    static func findAccessibilityElement(withIdentifier id: String, in view: UIView) -> Any? {
        var visited = Set<ObjectIdentifier>()

        func search(_ obj: AnyObject) -> Any? {
            let oid = ObjectIdentifier(obj)
            guard !visited.contains(oid) else { return nil }
            visited.insert(oid)

            if let identifiable = obj as? UIAccessibilityIdentification,
               identifiable.accessibilityIdentifier == id {
                return obj
            }

            if let uiView = obj as? UIView {
                for subview in uiView.subviews {
                    if let match = search(subview) {
                        return match
                    }
                }
                if let elements = uiView.accessibilityElements {
                    for element in elements {
                        if let match = search(element as AnyObject) {
                            return match
                        }
                    }
                }
                let count = uiView.accessibilityElementCount()
                if count != NSNotFound && count > 0 {
                    for index in 0..<count {
                        if let element = uiView.accessibilityElement(at: index) as AnyObject?,
                           let match = search(element) {
                            return match
                        }
                    }
                }
            } else if let nsObject = obj as? NSObject {
                if let elements = nsObject.accessibilityElements {
                    for element in elements {
                        if let match = search(element as AnyObject) {
                            return match
                        }
                    }
                }
                let count = nsObject.accessibilityElementCount()
                if count != NSNotFound && count > 0 {
                    for index in 0..<count {
                        if let element = nsObject.accessibilityElement(at: index) as AnyObject?,
                           let match = search(element) {
                            return match
                        }
                    }
                }
            }
            return nil
        }

        return search(view)
    }

    @MainActor
    @discardableResult
    static func activateAccessibilityElement(withIdentifier id: String, in view: UIView) -> Bool {
        guard let element = findAccessibilityElement(withIdentifier: id, in: view) else {
            return false
        }
        if let control = element as? UIControl {
            control.sendActions(for: .touchUpInside)
            pumpRunLoop(0.05)
            return true
        }
        if let nsObject = element as? NSObject {
            let activated = nsObject.accessibilityActivate()
            pumpRunLoop(0.05)
            return activated
        }
        return false
    }

    @MainActor
    static func findControls(in root: UIView) -> [UIControl] {
        var controls: [UIControl] = []
        if let control = root as? UIControl {
            controls.append(control)
        }
        for subview in root.subviews {
            controls.append(contentsOf: findControls(in: subview))
        }
        return controls
    }

    @MainActor
    static func findSceneNode(named name: String, in root: SKNode) -> SKNode? {
        root.childNode(withName: name) ?? root.childNode(withName: "//\(name)")
    }
}

enum RepoAuditHelper {
    static func repoRootURL() -> URL {
        var current = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        let fileManager = FileManager.default
        for _ in 0..<8 {
            if fileManager.fileExists(atPath: current.appendingPathComponent("PetWalk.xcodeproj").path) {
                return current
            }
            let parent = current.deletingLastPathComponent()
            if parent.path == current.path { break }
            current = parent
        }
        return URL(fileURLWithPath: "/Users/richard/Documents/projects/practice/pet-walk")
    }

    static let requiredAssetNames: [String] = [
        // Hero (7)
        "hero_hair_back",
        "hero_leg_back",
        "hero_arm_back",
        "hero_torso_dress",
        "hero_leg_front",
        "hero_head_face",
        "hero_arm_front",
        // Pet Egg (1)
        "pet_rabbit_mix_egg",
        // Rabbit 4 Stages x 5 Parts (20)
        "pet_rabbit_mix_juvenile_body",
        "pet_rabbit_mix_juvenile_head",
        "pet_rabbit_mix_juvenile_leg_back",
        "pet_rabbit_mix_juvenile_leg_front",
        "pet_rabbit_mix_juvenile_tail",
        "pet_rabbit_mix_youth_body",
        "pet_rabbit_mix_youth_head",
        "pet_rabbit_mix_youth_leg_back",
        "pet_rabbit_mix_youth_leg_front",
        "pet_rabbit_mix_youth_tail",
        "pet_rabbit_mix_prime_body",
        "pet_rabbit_mix_prime_head",
        "pet_rabbit_mix_prime_leg_back",
        "pet_rabbit_mix_prime_leg_front",
        "pet_rabbit_mix_prime_tail",
        "pet_rabbit_mix_final_body",
        "pet_rabbit_mix_final_head",
        "pet_rabbit_mix_final_leg_back",
        "pet_rabbit_mix_final_leg_front",
        "pet_rabbit_mix_final_tail",
        // Backgrounds (5)
        "bg_far",
        "bg_mid",
        "bg_fore",
        "bg_forest_default",
        "fg_forest_shared",
        // December Holiday (3)
        "holiday_christmas_particle",
        "holiday_christmas_prop_1",
        "holiday_christmas_prop_2"
    ]

    static func allProductionSwiftFiles() -> [URL] {
        let petWalkDir = repoRootURL().appendingPathComponent("PetWalk")
        guard let enumerator = FileManager.default.enumerator(
            at: petWalkDir,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }
        var files: [URL] = []
        for case let url as URL in enumerator {
            if url.pathExtension == "swift" {
                files.append(url)
            }
        }
        return files.sorted { $0.path < $1.path }
    }

    static func findImagesetDirectories(under assetsRoot: URL) -> [String: URL] {
        guard let enumerator = FileManager.default.enumerator(
            at: assetsRoot,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else {
            return [:]
        }
        var found: [String: URL] = [:]
        for case let url as URL in enumerator {
            if url.pathExtension == "imageset" {
                let name = url.deletingPathExtension().lastPathComponent
                found[name] = url
            }
        }
        return found
    }

    static func stripSwiftComments(from source: String) -> String {
        var result = ""
        let chars = Array(source)
        var i = 0
        var inString = false
        var inBlockComment = false
        var inLineComment = false

        while i < chars.count {
            let c = chars[i]
            let next: Character? = (i + 1 < chars.count) ? chars[i + 1] : nil

            if inLineComment {
                if c == "\n" {
                    inLineComment = false
                    result.append(c)
                }
                i += 1
                continue
            }

            if inBlockComment {
                if c == "*" && next == "/" {
                    inBlockComment = false
                    i += 2
                    continue
                }
                i += 1
                continue
            }

            if inString {
                result.append(c)
                if c == "\\" && next != nil {
                    result.append(next!)
                    i += 2
                    continue
                }
                if c == "\"" {
                    inString = false
                }
                i += 1
                continue
            }

            if c == "/" && next == "/" {
                inLineComment = true
                i += 2
                continue
            }
            if c == "/" && next == "*" {
                inBlockComment = true
                i += 2
                continue
            }
            if c == "\"" {
                inString = true
            }
            result.append(c)
            i += 1
        }

        return result
    }
}
