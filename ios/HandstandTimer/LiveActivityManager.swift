import ActivityKit
import Foundation

/// Manages the iOS Dynamic Island & Lock Screen Live Activity safely.
/// Automatically no-ops when Live Activities are unavailable (e.g. iOS < 16.2 or sandboxed LiveContainer).
final class LiveActivityManager {
    static let shared = LiveActivityManager()

    private let queue = DispatchQueue(label: "com.vlmelnik.handstandtimer.liveactivity")
    private var lastSignature: String = ""

    private init() {}

    func sync(
        active: Bool,
        isRunning: Bool,
        phase: String,
        exerciseName: String,
        setLabel: String,
        endTimestampMs: Double,
        remainingSec: Int
    ) {
        guard #available(iOS 16.2, *) else { return }
        queue.async { [weak self] in
            self?.sync162(
                active: active,
                isRunning: isRunning,
                phase: phase,
                exerciseName: exerciseName,
                setLabel: setLabel,
                endTimestampMs: endTimestampMs,
                remainingSec: remainingSec
            )
        }
    }

    func updateFromBackground(
        phase: String,
        exerciseName: String,
        setLabel: String,
        endTimestampMs: Double
    ) {
        let remSec = max(0, Int(ceil((endTimestampMs - Date().timeIntervalSince1970 * 1000.0) / 1000.0)))
        sync(
            active: phase != "COMPLETE",
            isRunning: phase != "COMPLETE",
            phase: phase,
            exerciseName: exerciseName,
            setLabel: setLabel,
            endTimestampMs: endTimestampMs,
            remainingSec: remSec
        )
    }

    func endAll() {
        guard #available(iOS 16.2, *) else { return }
        queue.async { [weak self] in
            self?.lastSignature = ""
            self?.endAll162()
        }
    }

    @available(iOS 16.2, *)
    private func sync162(
        active: Bool,
        isRunning: Bool,
        phase: String,
        exerciseName: String,
        setLabel: String,
        endTimestampMs: Double,
        remainingSec: Int
    ) {
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }

        if !active || phase == "COMPLETE" {
            lastSignature = ""
            endAll162()
            return
        }

        let safeRem = max(0, remainingSec)
        let targetEnd: Date
        if isRunning && endTimestampMs > 0 {
            targetEnd = Date(timeIntervalSince1970: endTimestampMs / 1000.0)
        } else {
            targetEnd = Date().addingTimeInterval(TimeInterval(max(1, safeRem)))
        }

        // Quantize timestamp to half-second for dedup so we don't spam ActivityKit updates
        let bucket = Int(targetEnd.timeIntervalSince1970 * 2.0)
        let sig = "\(phase)|\(isRunning)|\(exerciseName)|\(setLabel)|\(isRunning ? bucket : safeRem)"
        if sig == lastSignature, !Activity<HandstandActivityAttributes>.activities.isEmpty {
            return
        }
        lastSignature = sig

        let state = HandstandActivityAttributes.ContentState(
            phase: phase,
            exerciseName: exerciseName,
            setLabel: setLabel,
            endDate: targetEnd,
            isRunning: isRunning,
            remainingSec: safeRem
        )
        let staleDate = isRunning ? targetEnd.addingTimeInterval(15) : Date().addingTimeInterval(300)
        let content = ActivityContent(state: state, staleDate: staleDate)

        let existing = Activity<HandstandActivityAttributes>.activities.filter { $0.activityState == .active }
        if let first = existing.first {
            // End any duplicate stray activities
            if existing.count > 1 {
                for extra in existing.dropFirst() {
                    Task {
                        await extra.end(nil, dismissalPolicy: .immediate)
                    }
                }
            }
            Task {
                await first.update(content)
            }
        } else {
            let attrs = HandstandActivityAttributes(sessionTitle: "Handstand")
            do {
                _ = try Activity<HandstandActivityAttributes>.request(
                    attributes: attrs,
                    content: content,
                    pushType: nil
                )
            } catch {
                // Gracefully ignore in environments without Live Activity entitlements (e.g. LiveContainer)
            }
        }
    }

    @available(iOS 16.2, *)
    private func endAll162() {
        let activities = Activity<HandstandActivityAttributes>.activities
        guard !activities.isEmpty else { return }
        for activity in activities {
            Task {
                await activity.end(nil, dismissalPolicy: .immediate)
            }
        }
    }
}
