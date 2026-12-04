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
        XCTAssertEqual(MotionState.allCases, [.idle, .walk, .run])
    }

    func testMapActivityPriorityTruthTable() {
        XCTAssertEqual(MotionStateService.mapActivity(stationary: false, walking: false, running: false), .idle)
        XCTAssertEqual(MotionStateService.mapActivity(stationary: true, walking: false, running: false), .idle)
        XCTAssertEqual(MotionStateService.mapActivity(stationary: false, walking: true, running: false), .walk)
        XCTAssertEqual(MotionStateService.mapActivity(stationary: true, walking: true, running: false), .walk)
        XCTAssertEqual(MotionStateService.mapActivity(stationary: false, walking: false, running: true), .run)
        XCTAssertEqual(MotionStateService.mapActivity(stationary: true, walking: false, running: true), .run)
        XCTAssertEqual(MotionStateService.mapActivity(stationary: false, walking: true, running: true), .run)
        XCTAssertEqual(MotionStateService.mapActivity(stationary: true, walking: true, running: true), .run)
    }

    func testImmediateNonIdleTransitions() {
        let service = MotionStateService()

        XCTAssertEqual(service.process(rawState: .walk, at: time(offset: 0)), .walk)
        XCTAssertEqual(service.currentState, .walk)

        XCTAssertEqual(service.process(rawState: .run, at: time(offset: 1)), .run)
        XCTAssertEqual(service.currentState, .run)

        XCTAssertEqual(service.process(rawState: .walk, at: time(offset: 2)), .walk)
        XCTAssertEqual(service.currentState, .walk)

        // Transition straight from .idle -> .run
        XCTAssertEqual(service.process(rawState: .idle, at: time(offset: 3)), .walk)
        XCTAssertEqual(service.process(rawState: .idle, at: time(offset: 5)), .idle)
        XCTAssertEqual(service.process(rawState: .run, at: time(offset: 6)), .run)
        XCTAssertEqual(service.currentState, .run)
    }

    func testBriefIdleGlitchPreservesWalkAndRunThenSustainedIdleCommits() {
        let service = MotionStateService(idleDebounceInterval: 2.0)

        // While walking: < 2.0s idle preserves .walk, >= 2.0s commits .idle
        XCTAssertEqual(service.process(rawState: .walk, at: time(offset: 0)), .walk)
        XCTAssertEqual(service.process(rawState: .idle, at: time(offset: 1.0)), .walk)
        XCTAssertEqual(service.process(rawState: .idle, at: time(offset: 2.99)), .walk)
        XCTAssertEqual(service.process(rawState: .idle, at: time(offset: 3.0)), .idle)

        // While running: < 2.0s idle preserves .run, >= 2.0s commits .idle
        XCTAssertEqual(service.process(rawState: .run, at: time(offset: 4.0)), .run)
        XCTAssertEqual(service.process(rawState: .idle, at: time(offset: 5.0)), .run)
        XCTAssertEqual(service.process(rawState: .idle, at: time(offset: 6.5)), .run)
        XCTAssertEqual(service.process(rawState: .idle, at: time(offset: 7.0)), .idle)
    }

    func testPendingIdleInterruptedByMotionResetsDebounceWindow() {
        let service = MotionStateService(idleDebounceInterval: 2.0)

        XCTAssertEqual(service.process(rawState: .walk, at: time(offset: 0.0)), .walk)
        XCTAssertEqual(service.process(rawState: .idle, at: time(offset: 1.0)), .walk)
        XCTAssertEqual(service.process(rawState: .idle, at: time(offset: 2.5)), .walk)
        // Interrupted by .walk at t=2.6 -> resets debounce window
        XCTAssertEqual(service.process(rawState: .walk, at: time(offset: 2.6)), .walk)
        // New idle window starts at t=3.0; at t=4.5 (1.5s elapsed) must still be .walk
        XCTAssertEqual(service.process(rawState: .idle, at: time(offset: 3.0)), .walk)
        XCTAssertEqual(service.process(rawState: .idle, at: time(offset: 4.5)), .walk)
        // Full 2.0s after t=3.0 -> t=5.0 commits .idle
        XCTAssertEqual(service.process(rawState: .idle, at: time(offset: 5.0)), .idle)
    }

    func testRapidOscillationAntiJitter() {
        let service = MotionStateService(idleDebounceInterval: 2.0)

        XCTAssertEqual(service.process(rawState: .walk, at: time(offset: 0.0)), .walk)
        var t = 0.5
        for _ in 0..<8 {
            XCTAssertEqual(service.process(rawState: .idle, at: time(offset: t)), .walk)
            t += 0.5
            XCTAssertEqual(service.process(rawState: .walk, at: time(offset: t)), .walk)
            t += 0.5
        }
        XCTAssertEqual(service.currentState, .walk)

        XCTAssertEqual(service.process(rawState: .idle, at: time(offset: t)), .walk)
        XCTAssertEqual(service.process(rawState: .idle, at: time(offset: t + 1.9)), .walk)
        XCTAssertEqual(service.process(rawState: .idle, at: time(offset: t + 2.0)), .idle)
    }

    func testNonMonotonicTimestampSafety() {
        let service = MotionStateService(idleDebounceInterval: 2.0)

        XCTAssertEqual(service.process(rawState: .walk, at: time(offset: 10.0)), .walk)
        // Out-of-order stale sample before lastProcessedTimestamp should be ignored
        XCTAssertEqual(service.process(rawState: .run, at: time(offset: 5.0)), .walk)
        XCTAssertEqual(service.process(rawState: .idle, at: time(offset: 12.0)), .walk)
        // Stale sample earlier than pendingIdleStartDate must not corrupt timer or switch early
        XCTAssertEqual(service.process(rawState: .idle, at: time(offset: 8.0)), .walk)
        XCTAssertEqual(service.process(rawState: .idle, at: time(offset: 13.5)), .walk)
        XCTAssertEqual(service.process(rawState: .idle, at: time(offset: 14.0)), .idle)
    }

    func testZeroAndNegativeDebounceIntervalAndMotionSampleOverload() {
        let zeroService = MotionStateService(idleDebounceInterval: 0.0)
        XCTAssertEqual(zeroService.idleDebounceInterval, 0.0, accuracy: 1e-9)
        XCTAssertEqual(zeroService.process(MotionSample(state: .walk, timestamp: time(offset: 0))), .walk)
        XCTAssertEqual(zeroService.process(MotionSample(state: .idle, timestamp: time(offset: 0.1))), .idle)

        let negativeService = MotionStateService(idleDebounceInterval: -3.5)
        XCTAssertEqual(negativeService.idleDebounceInterval, 0.0, accuracy: 1e-9)
        XCTAssertEqual(negativeService.process(MotionSample(state: .run, timestamp: time(offset: 1.0))), .run)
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
