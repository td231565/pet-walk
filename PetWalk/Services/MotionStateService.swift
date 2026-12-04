import Foundation
import Observation
#if os(iOS)
import CoreMotion
#endif

enum MotionState: String, CaseIterable, Sendable {
    case idle
    case walk
    case run
}

struct MotionSample: Equatable, Sendable {
    let state: MotionState
    let timestamp: Date

    init(state: MotionState, timestamp: Date) {
        self.state = state
        self.timestamp = timestamp
    }
}

@MainActor
@Observable
final class MotionStateService {
    nonisolated static let defaultIdleDebounceInterval: TimeInterval = 2.0

    let idleDebounceInterval: TimeInterval
    private(set) var currentState: MotionState = .idle
    private(set) var isMonitoring: Bool = false

    private var pendingIdleStartDate: Date?
    private var lastProcessedTimestamp: Date?

    #if os(iOS)
    private var activityManager: CMMotionActivityManager?
    private var activityQueue: OperationQueue?
    private var monitoringSessionID: UUID?
    private var idleCommitTask: Task<Void, Never>?
    #endif

    init(idleDebounceInterval: TimeInterval = MotionStateService.defaultIdleDebounceInterval) {
        self.idleDebounceInterval = max(0.0, idleDebounceInterval)
    }

    nonisolated static func isActivityAvailable() -> Bool {
        #if os(iOS)
        return CMMotionActivityManager.isActivityAvailable()
        #else
        return false
        #endif
    }

    nonisolated static func mapActivity(stationary: Bool, walking: Bool, running: Bool) -> MotionState {
        if running {
            return .run
        }
        if walking {
            return .walk
        }
        _ = stationary
        return .idle
    }

    @discardableResult
    func process(rawState: MotionState, at date: Date) -> MotionState {
        if let lastTimestamp = lastProcessedTimestamp, date < lastTimestamp {
            return currentState
        }
        lastProcessedTimestamp = date

        switch rawState {
        case .walk, .run:
            pendingIdleStartDate = nil
            currentState = rawState
            return currentState
        case .idle:
            if currentState == .idle {
                pendingIdleStartDate = nil
                return .idle
            }

            if pendingIdleStartDate == nil {
                pendingIdleStartDate = date
            }

            if let pendingStart = pendingIdleStartDate,
               date.timeIntervalSince(pendingStart) >= idleDebounceInterval {
                currentState = .idle
                pendingIdleStartDate = nil
            }
            return currentState
        }
    }

    @discardableResult
    func process(_ sample: MotionSample) -> MotionState {
        process(rawState: sample.state, at: sample.timestamp)
    }

    func startMonitoring() {
        #if os(iOS)
        guard !isMonitoring, Self.isActivityAvailable() else { return }

        let manager = CMMotionActivityManager()
        let queue = OperationQueue()
        let sessionID = UUID()
        queue.name = "com.petwalk.motion.activity"
        queue.maxConcurrentOperationCount = 1

        activityManager = manager
        activityQueue = queue
        monitoringSessionID = sessionID
        isMonitoring = true

        manager.startActivityUpdates(to: queue) { [weak self] activity in
            guard let activity else { return }
            let mapped = Self.mapActivity(
                stationary: activity.stationary,
                walking: activity.walking,
                running: activity.running
            )
            Task { @MainActor [weak self] in
                guard let self, self.monitoringSessionID == sessionID else { return }
                self.handleLiveActivityState(mapped)
            }
        }
        #endif
    }

    func restartMonitoring() {
        stopMonitoring()
        startMonitoring()
    }

    func stopMonitoring() {
        #if os(iOS)
        monitoringSessionID = nil
        idleCommitTask?.cancel()
        idleCommitTask = nil
        activityManager?.stopActivityUpdates()
        activityManager = nil
        activityQueue = nil
        #endif
        isMonitoring = false
        pendingIdleStartDate = nil
    }

    #if os(iOS)
    private func handleLiveActivityState(_ rawState: MotionState) {
        guard isMonitoring else { return }

        let now = Date()
        let resolvedState = process(rawState: rawState, at: now)

        if rawState == .idle && resolvedState != .idle {
            if idleCommitTask == nil {
                let delayNanoseconds = UInt64((idleDebounceInterval * 1_000_000_000).rounded(.up))
                idleCommitTask = Task { @MainActor [weak self] in
                    do {
                        try await Task.sleep(nanoseconds: delayNanoseconds)
                    } catch {
                        return
                    }
                    guard let self, self.isMonitoring, !Task.isCancelled else { return }
                    self.idleCommitTask = nil
                    _ = self.process(rawState: .idle, at: Date())
                }
            }
        } else {
            idleCommitTask?.cancel()
            idleCommitTask = nil
        }
    }
    #endif
}
