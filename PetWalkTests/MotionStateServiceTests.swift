import XCTest
#if canImport(SpriteKit)
import SpriteKit
#endif
@testable import PetWalk

@MainActor
final class MotionStateServiceTests: XCTestCase {
    private let epoch = Date(timeIntervalSince1970: 1_700_000_000)

    private func time(offset seconds: TimeInterval) -> Date {
        epoch.addingTimeInterval(seconds)
    }

    func testInitialStateAndDefaultInterval() {
        let service = MotionStateService()
        XCTAssertEqual(service.currentState, .idle)
        XCTAssertFalse(service.isMonitoring)
        XCTAssertEqual(MotionStateService.defaultIdleDebounceInterval, 2.0, accuracy: 1e-9)
        XCTAssertEqual(service.idleDebounceInterval, 2.0, accuracy: 1e-9)
        XCTAssertEqual(MotionState.allCases, [.idle, .moving])
    }

    func testMapActivityToMovement() {
        XCTAssertEqual(MotionStateService.mapActivity(walking: false, running: false), .idle)
        XCTAssertEqual(MotionStateService.mapActivity(walking: true, running: false), .moving)
        XCTAssertEqual(MotionStateService.mapActivity(walking: false, running: true), .moving)
        XCTAssertEqual(MotionStateService.mapActivity(walking: true, running: true), .moving)
    }

    func testMovementStartsImmediately() {
        let service = MotionStateService()

        XCTAssertEqual(service.process(rawState: .moving, at: time(offset: 0)), .moving)
        XCTAssertEqual(service.currentState, .moving)
    }

    func testBriefIdleGlitchPreservesMovementThenSustainedIdleCommits() {
        let service = MotionStateService(idleDebounceInterval: 2.0)

        XCTAssertEqual(service.process(rawState: .moving, at: time(offset: 0)), .moving)
        XCTAssertEqual(service.process(rawState: .idle, at: time(offset: 1.0)), .moving)
        XCTAssertEqual(service.process(rawState: .idle, at: time(offset: 2.99)), .moving)
        XCTAssertEqual(service.process(rawState: .idle, at: time(offset: 3.0)), .idle)
    }

    func testPendingIdleInterruptedByMotionResetsDebounceWindow() {
        let service = MotionStateService(idleDebounceInterval: 2.0)

        XCTAssertEqual(service.process(rawState: .moving, at: time(offset: 0.0)), .moving)
        XCTAssertEqual(service.process(rawState: .idle, at: time(offset: 1.0)), .moving)
        XCTAssertEqual(service.process(rawState: .idle, at: time(offset: 2.5)), .moving)
        // Interrupted by .moving at t=2.6 -> resets debounce window
        XCTAssertEqual(service.process(rawState: .moving, at: time(offset: 2.6)), .moving)
        // New idle window starts at t=3.0; at t=4.5 (1.5s elapsed) must still be .moving
        XCTAssertEqual(service.process(rawState: .idle, at: time(offset: 3.0)), .moving)
        XCTAssertEqual(service.process(rawState: .idle, at: time(offset: 4.5)), .moving)
        // Full 2.0s after t=3.0 -> t=5.0 commits .idle
        XCTAssertEqual(service.process(rawState: .idle, at: time(offset: 5.0)), .idle)
    }

    func testRapidOscillationAntiJitter() {
        let service = MotionStateService(idleDebounceInterval: 2.0)

        XCTAssertEqual(service.process(rawState: .moving, at: time(offset: 0.0)), .moving)
        var t = 0.5
        for _ in 0..<8 {
            XCTAssertEqual(service.process(rawState: .idle, at: time(offset: t)), .moving)
            t += 0.5
            XCTAssertEqual(service.process(rawState: .moving, at: time(offset: t)), .moving)
            t += 0.5
        }
        XCTAssertEqual(service.currentState, .moving)

        XCTAssertEqual(service.process(rawState: .idle, at: time(offset: t)), .moving)
        XCTAssertEqual(service.process(rawState: .idle, at: time(offset: t + 1.9)), .moving)
        XCTAssertEqual(service.process(rawState: .idle, at: time(offset: t + 2.0)), .idle)
    }

    func testNonMonotonicTimestampSafety() {
        let service = MotionStateService(idleDebounceInterval: 2.0)

        XCTAssertEqual(service.process(rawState: .moving, at: time(offset: 10.0)), .moving)
        XCTAssertEqual(service.process(rawState: .idle, at: time(offset: 12.0)), .moving)
        // A stale movement sample must not cancel the pending stop.
        XCTAssertEqual(service.process(rawState: .moving, at: time(offset: 11.0)), .moving)
        // Stale sample earlier than pendingIdleStartDate must not corrupt timer or switch early
        XCTAssertEqual(service.process(rawState: .idle, at: time(offset: 8.0)), .moving)
        XCTAssertEqual(service.process(rawState: .idle, at: time(offset: 13.5)), .moving)
        XCTAssertEqual(service.process(rawState: .idle, at: time(offset: 14.0)), .idle)
    }

    func testZeroAndNegativeDebounceIntervalAndMotionSampleOverload() {
        let zeroService = MotionStateService(idleDebounceInterval: 0.0)
        XCTAssertEqual(zeroService.idleDebounceInterval, 0.0, accuracy: 1e-9)
        XCTAssertEqual(zeroService.process(MotionSample(state: .moving, timestamp: time(offset: 0))), .moving)
        XCTAssertEqual(zeroService.process(MotionSample(state: .idle, timestamp: time(offset: 0.1))), .idle)

        let negativeService = MotionStateService(idleDebounceInterval: -3.5)
        XCTAssertEqual(negativeService.idleDebounceInterval, 0.0, accuracy: 1e-9)
        XCTAssertEqual(negativeService.process(MotionSample(state: .moving, timestamp: time(offset: 1.0))), .moving)
        XCTAssertEqual(negativeService.process(MotionSample(state: .idle, timestamp: time(offset: 1.0))), .idle)
    }

    func testMonitoringLifecycleDoesNotCrash() {
        let service = MotionStateService()
        _ = MotionStateService.isActivityAvailable()
        service.startMonitoring()
        service.stopMonitoring()
        service.stopMonitoring()
        XCTAssertFalse(service.isMonitoring)
    }
}
