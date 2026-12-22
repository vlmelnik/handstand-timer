import Foundation
import UIKit

/// Keeps the workout timer ticking and firing exact 3-2-1 countdown & phase transition cues
/// natively in Swift when the app is minimized or the screen is locked (when WKWebView JS is suspended).
/// Also keeps Dynamic Island / Live Activity synchronized across phase changes in the background.
final class BackgroundTimerScheduler {
    static let shared = BackgroundTimerScheduler()

    struct ScheduledPhase {
        let phase: String          // "WORK", "REST", "WARMUP"
        let endTimestampMs: Double // epoch ms when this phase finishes
        let endCue: String         // "rest", "go", "complete"
        let exerciseName: String
        let setLabel: String
        let iconKey: String
    }

    private let queue = DispatchQueue(label: "com.vlmelnik.handstandtimer.bgtimer")
    private var timer: DispatchSourceTimer?
    private var phases: [ScheduledPhase] = []
    private var currentIdx: Int = 0
    private var isRunning: Bool = false
    private var isInBackground: Bool = false
    private var isMuted: Bool = false
    private var volume: Float = 0.80
    private var lastBeepSec: Int = -1
    private var lastBeepPhaseEndMs: Double = 0
    private var bgTaskId: UIBackgroundTaskIdentifier = .invalid

    private init() {
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(didEnterBackground),
            name: UIApplication.didEnterBackgroundNotification,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(willEnterForeground),
            name: UIApplication.willEnterForegroundNotification,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(didBecomeActive),
            name: UIApplication.didBecomeActiveNotification,
            object: nil
        )
    }

    /// Records a countdown second (1..3) already played in the foreground so switching apps mid-beep
    /// never causes Swift to re-fire the same second.
    func recordForegroundBeep(sec: Int) {
        guard sec >= 1 && sec <= 3 else { return }
        queue.async { [weak self] in
            guard let self = self, self.currentIdx < self.phases.count else { return }
            self.lastBeepSec = sec
            self.lastBeepPhaseEndMs = self.phases[self.currentIdx].endTimestampMs
        }
    }

    func updateSchedule(isRunning: Bool, volume: Float, isMuted: Bool, lastBeepSec: Int = -1, rawPhases: [[String: Any]]) {
        var parsed: [ScheduledPhase] = []
        for item in rawPhases {
            guard let phase = item["phase"] as? String,
                  let endTs = (item["endTimestampMs"] as? NSNumber)?.doubleValue,
                  let endCue = item["endCue"] as? String else { continue }
            let exName = (item["exerciseName"] as? String) ?? (phase == "REST" ? "Rest" : "Handstand")
            let setLbl = (item["setLabel"] as? String) ?? ""
            parsed.append(ScheduledPhase(phase: phase, endTimestampMs: endTs, endCue: endCue, exerciseName: exName, setLabel: setLbl, iconKey: (item["iconKey"] as? String) ?? "wallHs"))
        }

        queue.async { [weak self] in
            guard let self = self else { return }
            self.isRunning = isRunning
            self.volume = max(0.05, min(1.0, volume))
            self.isMuted = isMuted
            self.phases = parsed
            self.currentIdx = 0

            // Skip any phase already in the past
            let nowMs = Date().timeIntervalSince1970 * 1000.0
            while self.currentIdx < self.phases.count && self.phases[self.currentIdx].endTimestampMs <= nowMs {
                self.currentIdx += 1
            }

            if self.currentIdx < self.phases.count {
                let activeEnd = self.phases[self.currentIdx].endTimestampMs
                if lastBeepSec >= 1 && lastBeepSec <= 3 {
                    self.lastBeepSec = lastBeepSec
                    self.lastBeepPhaseEndMs = activeEnd
                } else if abs(activeEnd - self.lastBeepPhaseEndMs) > 250 {
                    self.lastBeepSec = -1
                    self.lastBeepPhaseEndMs = activeEnd
                }
            } else {
                self.lastBeepSec = -1
                self.lastBeepPhaseEndMs = 0
            }

            // Enable/disable silent keep-alive audio so iOS never suspends the app while timer runs
            AudioCueEngine.shared.setBackgroundKeepAlive(isRunning && self.currentIdx < self.phases.count)

            if isRunning && self.currentIdx < self.phases.count {
                self.startNativeTimerLocked()
            } else {
                self.stopNativeTimerLocked()
                self.endBackgroundTaskIfNeeded()
            }
        }
    }

    @objc private func didEnterBackground() {
        queue.async { [weak self] in
            guard let self = self else { return }
            self.isInBackground = true
            // IMPORTANT: Do NOT reset lastBeepSec to -1 here!
            // If we background right after JS fired second 3/2/1, prevent Swift from re-firing the same second.
            if self.isRunning && self.currentIdx < self.phases.count {
                let nowMs = Date().timeIntervalSince1970 * 1000.0
                let current = self.phases[self.currentIdx]
                let remMs = current.endTimestampMs - nowMs
                if remMs > 0 && remMs <= 3000 {
                    let sec = Int(ceil(remMs / 1000.0))
                    let elapsedInSecond = Double(sec) * 1000.0 - remMs
                    // If we're already >120ms into this countdown second, JS already fired its beep
                    if elapsedInSecond > 120 {
                        self.lastBeepSec = sec
                        self.lastBeepPhaseEndMs = current.endTimestampMs
                    }
                }
                AudioCueEngine.shared.setBackgroundKeepAlive(true)
                self.beginBackgroundTaskIfNeeded()
                self.startNativeTimerLocked()
            }
        }
    }

    @objc private func willEnterForeground() {
        queue.async { [weak self] in
            guard let self = self else { return }
            self.isInBackground = false
            self.endBackgroundTaskIfNeeded()
        }
    }

    @objc private func didBecomeActive() {
        queue.async { [weak self] in
            guard let self = self else { return }
            self.isInBackground = false
            self.endBackgroundTaskIfNeeded()
        }
    }

    private func beginBackgroundTaskIfNeeded() {
        DispatchQueue.main.async { [weak self] in
            guard let self = self, self.bgTaskId == .invalid else { return }
            self.bgTaskId = UIApplication.shared.beginBackgroundTask(withName: "HandstandTimerBG") { [weak self] in
                self?.endBackgroundTaskIfNeeded()
            }
        }
    }

    private func endBackgroundTaskIfNeeded() {
        DispatchQueue.main.async { [weak self] in
            guard let self = self, self.bgTaskId != .invalid else { return }
            UIApplication.shared.endBackgroundTask(self.bgTaskId)
            self.bgTaskId = .invalid
        }
    }

    private func startNativeTimerLocked() {
        if timer != nil { return }
        let t = DispatchSource.makeTimerSource(queue: queue)
        t.schedule(deadline: .now() + .milliseconds(100), repeating: .milliseconds(100), leeway: .milliseconds(25))
        t.setEventHandler { [weak self] in
            self?.tickLocked()
        }
        timer = t
        t.resume()
    }

    private func stopNativeTimerLocked() {
        timer?.cancel()
        timer = nil
    }

    private func tickLocked() {
        guard isRunning, currentIdx < phases.count else {
            stopNativeTimerLocked()
            AudioCueEngine.shared.setBackgroundKeepAlive(false)
            endBackgroundTaskIfNeeded()
            return
        }

        let nowMs = Date().timeIntervalSince1970 * 1000.0
        let current = phases[currentIdx]
        let remMs = current.endTimestampMs - nowMs

        if remMs <= 0 {
            let cue = current.endCue
            currentIdx += 1
            lastBeepSec = -1
            lastBeepPhaseEndMs = (currentIdx < phases.count) ? phases[currentIdx].endTimestampMs : 0

            // Only play audio from Swift when the app is actually backgrounded (foreground JS handles cues)
            if isInBackground && !isMuted {
                AudioCueEngine.shared.play(cue: cue, volume: volume, haptic: false)
            }

            if currentIdx < phases.count {
                let next = phases[currentIdx]
                if isInBackground {
                    LiveActivityManager.shared.sync(LiveActivityManager.Snapshot(
                        isRunning: true,
                        phase: next.phase,
                        exerciseName: next.exerciseName,
                        setLabel: next.setLabel,
                        iconKey: next.iconKey,
                        endTimestampMs: next.endTimestampMs,
                        remainingSec: max(0, Int(ceil((next.endTimestampMs - nowMs) / 1000.0)))
                    ))
                }
            } else {
                isRunning = false
                stopNativeTimerLocked()
                LiveActivityManager.shared.sync(nil)
                // Allow the final completion chime (~0.8s) to finish before stopping keep-alive
                queue.asyncAfter(deadline: .now() + 1.2) { [weak self] in
                    if self?.isRunning == false {
                        AudioCueEngine.shared.setBackgroundKeepAlive(false)
                        self?.endBackgroundTaskIfNeeded()
                    }
                }
            }
            return
        }

        if isInBackground && !isMuted {
            let sec = Int(ceil(remMs / 1000.0))
            if sec >= 1 && sec <= 3 && sec != lastBeepSec {
                lastBeepSec = sec
                lastBeepPhaseEndMs = current.endTimestampMs
                let beepName = (current.phase == "WORK") ? "beepWork" : "beepRest"
                AudioCueEngine.shared.play(cue: beepName, volume: volume, haptic: false)
            }
        }
    }
}
