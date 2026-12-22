import ActivityKit
import Foundation
import UIKit

/// Manages the Dynamic Island & Lock Screen Live Activity.
/// No-ops when Live Activities are unavailable (iOS < 16.2 or sandboxed LiveContainer).
final class LiveActivityManager {
    static let shared = LiveActivityManager()

    struct Snapshot: Equatable {
        var isRunning: Bool
        var phase: String
        var exerciseName: String
        var setLabel: String
        var iconKey: String
        var endTimestampMs: Double
        var remainingSec: Int
    }

    private let lock = NSLock()
    /// Operations run strictly one after another: parallel tasks could deliver an old phase last.
    private var tail: Task<Void, Never>?
    private var current: Snapshot?

    private init() {
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(willResignActive),
            name: UIApplication.willResignActiveNotification,
            object: nil
        )
    }

    /// Pass nil to remove the activity.
    func sync(_ snapshot: Snapshot?) {
        guard #available(iOS 16.2, *) else { return }
        lock.lock()
        defer { lock.unlock() }
        if snapshot == current, snapshot != nil { return }
        current = snapshot
        enqueueLocked { await Self.apply(snapshot, restart: false) }
    }

    /// iOS alone decides which app's activity gets the main part of the island and offers no priority API.
    /// Starting the activity afresh while leaving the app makes ours the most recent one, which is the
    /// only influence available. If iOS refuses, the existing activity stays.
    @objc private func willResignActive() {
        guard #available(iOS 16.2, *) else { return }
        lock.lock()
        defer { lock.unlock() }
        guard let snapshot = current, snapshot.isRunning else { return }
        enqueueLocked { await Self.apply(snapshot, restart: true) }
    }

    private func enqueueLocked(_ operation: @escaping () async -> Void) {
        let previous = tail
        tail = Task {
            await previous?.value
            await operation()
        }
    }

    @available(iOS 16.2, *)
    private static func apply(_ snapshot: Snapshot?, restart: Bool) async {
        // A stale activity is still on screen and can still be updated
        let existing = Activity<HandstandActivityAttributes>.activities.filter {
            $0.activityState == .active || $0.activityState == .stale
        }
        guard let snapshot = snapshot, ActivityAuthorizationInfo().areActivitiesEnabled else {
            for activity in existing { await activity.end(nil, dismissalPolicy: .immediate) }
            return
        }

        let remaining = max(0, snapshot.remainingSec)
        let end = snapshot.isRunning && snapshot.endTimestampMs > 0
            ? Date(timeIntervalSince1970: snapshot.endTimestampMs / 1000.0)
            : Date().addingTimeInterval(TimeInterval(max(1, remaining)))
        let content = ActivityContent(
            state: HandstandActivityAttributes.ContentState(
                phase: snapshot.phase,
                exerciseName: snapshot.exerciseName,
                setLabel: snapshot.setLabel,
                iconKey: snapshot.iconKey,
                endDate: end,
                isRunning: snapshot.isRunning,
                remainingSec: remaining
            ),
            staleDate: snapshot.isRunning ? end.addingTimeInterval(15) : nil
        )

        if !restart, let first = existing.first {
            await first.update(content)
            for extra in existing.dropFirst() { await extra.end(nil, dismissalPolicy: .immediate) }
            return
        }
        do {
            _ = try Activity<HandstandActivityAttributes>.request(
                attributes: HandstandActivityAttributes(sessionTitle: "Handstand"),
                content: content,
                pushType: nil
            )
            NSLog("HSLiveActivity started restart=%d", restart ? 1 : 0)
            for old in existing { await old.end(nil, dismissalPolicy: .immediate) }
        } catch {
            NSLog("HSLiveActivity request failed: %@", String(describing: error))
        }
    }
}
