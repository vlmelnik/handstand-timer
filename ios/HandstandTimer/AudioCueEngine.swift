import AVFoundation
import UIKit

/// Plays crisp, loud timer cues mixed over background music (Spotify, Apple Music, etc.)
/// without pausing or ducking other audio sources, even when the iPhone silent switch is on.
/// Also maintains an inaudible zero-amplitude keep-alive loop while a workout timer is actively
/// running so iOS keeps the app alive in the background to fire 3-2-1 countdown & phase cues.
final class AudioCueEngine {
    static let shared = AudioCueEngine()

    private let engine = AVAudioEngine()
    private let cuePlayer = AVAudioPlayerNode()
    private let keepAlivePlayer = AVAudioPlayerNode()
    private let sampleRate: Double = 44100.0
    private let audioFormat: AVAudioFormat
    private var buffers: [String: AVAudioPCMBuffer] = [:]
    private var silentBuffer: AVAudioPCMBuffer?
    private let queue = DispatchQueue(label: "com.vlmelnik.handstandtimer.audio")
    private var isConfigured = false
    private var keepAliveActive = false
    private var lastCueTime: [String: CFAbsoluteTime] = [:]

    private init() {
        self.audioFormat = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 1)!
        buildCueBuffers()
        buildSilentBuffer()
        setupNotifications()
    }

    private func setupNotifications() {
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleConfigChange),
            name: .AVAudioEngineConfigurationChange,
            object: engine
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleInterruption),
            name: AVAudioSession.interruptionNotification,
            object: AVAudioSession.sharedInstance()
        )
    }

    @objc private func handleConfigChange() {
        queue.async { [weak self] in
            self?.restartEngineIfNeeded()
        }
    }

    @objc private func handleInterruption(_ notification: Notification) {
        guard let info = notification.userInfo,
              let typeRaw = info[AVAudioSessionInterruptionTypeKey] as? UInt,
              let type = AVAudioSession.InterruptionType(rawValue: typeRaw) else { return }
        if type == .ended {
            queue.async { [weak self] in
                self?.restartEngineIfNeeded()
            }
        }
    }

    private func configureSessionAndEngine() {
        let session = AVAudioSession.sharedInstance()
        do {
            // .playback + .mixWithOthers: plays loudly even in silent mode, NEVER pauses or ducks music!
            try session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
            try session.setActive(true)
        } catch {
            // Keep going; attempt playback anyway
        }

        if !isConfigured {
            engine.attach(cuePlayer)
            engine.attach(keepAlivePlayer)
            engine.connect(cuePlayer, to: engine.mainMixerNode, format: audioFormat)
            engine.connect(keepAlivePlayer, to: engine.mainMixerNode, format: audioFormat)
            isConfigured = true
        }
        if !engine.isRunning {
            do {
                engine.prepare()
                try engine.start()
            } catch {
                // Retry on next play
            }
        }
    }

    private func restartEngineIfNeeded() {
        if !isConfigured { return }
        if !engine.isRunning {
            do {
                try AVAudioSession.sharedInstance().setCategory(.playback, mode: .default, options: [.mixWithOthers])
                try AVAudioSession.sharedInstance().setActive(true)
                engine.prepare()
                try engine.start()
            } catch {}
        }
        if keepAliveActive && !keepAlivePlayer.isPlaying {
            startKeepAliveLoopLocked()
        }
    }

    private func buildSilentBuffer() {
        // 1 second of pure zero-amplitude silence for background keep-alive
        let frames = AVAudioFrameCount(sampleRate)
        guard let buf = AVAudioPCMBuffer(pcmFormat: audioFormat, frameCapacity: frames),
              let channel = buf.floatChannelData?[0] else { return }
        buf.frameLength = frames
        for i in 0..<Int(frames) { channel[i] = 0.0 }
        silentBuffer = buf
    }

    private func startKeepAliveLoopLocked() {
        guard let buf = silentBuffer else { return }
        keepAlivePlayer.volume = 0.0
        if !keepAlivePlayer.isPlaying {
            keepAlivePlayer.scheduleBuffer(buf, at: nil, options: .loops, completionHandler: nil)
            keepAlivePlayer.play()
        }
    }

    /// Starts or stops the silent keep-alive audio stream so iOS keeps the process running
    /// in the background ONLY while a workout timer is actively counting down.
    func setBackgroundKeepAlive(_ enabled: Bool) {
        queue.async { [weak self] in
            guard let self = self else { return }
            self.keepAliveActive = enabled
            if enabled {
                self.configureSessionAndEngine()
                self.startKeepAliveLoopLocked()
            } else {
                if self.keepAlivePlayer.isPlaying {
                    self.keepAlivePlayer.stop()
                }
            }
        }
    }

    private struct ToneSpec {
        let freq: Double
        let offset: Double
        let duration: Double
    }

    private func buildCueBuffers() {
        let specs: [String: [ToneSpec]] = [
            "beepWork": [ToneSpec(freq: 880, offset: 0, duration: 0.11)],
            "beepRest": [ToneSpec(freq: 660, offset: 0, duration: 0.11)],
            "go": [
                ToneSpec(freq: 880, offset: 0, duration: 0.13),
                ToneSpec(freq: 1174.66, offset: 0.12, duration: 0.22)
            ],
            "rest": [
                ToneSpec(freq: 659.25, offset: 0, duration: 0.14),
                ToneSpec(freq: 523.25, offset: 0.13, duration: 0.22)
            ],
            "complete": [
                ToneSpec(freq: 523.25, offset: 0, duration: 0.14),
                ToneSpec(freq: 659.25, offset: 0.14, duration: 0.14),
                ToneSpec(freq: 783.99, offset: 0.28, duration: 0.14),
                ToneSpec(freq: 1046.50, offset: 0.42, duration: 0.30)
            ]
        ]

        for (name, tones) in specs {
            if let buf = synthesize(tones: tones) {
                buffers[name] = buf
            }
        }
    }

    private func synthesize(tones: [ToneSpec]) -> AVAudioPCMBuffer? {
        let totalDuration = (tones.map { $0.offset + $0.duration }.max() ?? 0.2) + 0.03
        let frameCount = AVAudioFrameCount(totalDuration * sampleRate)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: audioFormat, frameCapacity: frameCount),
              let channel = buffer.floatChannelData?[0] else {
            return nil
        }
        buffer.frameLength = frameCount
        for i in 0..<Int(frameCount) { channel[i] = 0 }

        for tone in tones {
            let startIdx = Int(tone.offset * sampleRate)
            let toneFrames = Int(tone.duration * sampleRate)
            let attackFrames = max(1, Int(0.006 * sampleRate))

            for i in 0..<toneFrames {
                let idx = startIdx + i
                if idx >= Int(frameCount) { break }
                let t = Double(i) / sampleRate
                let progress = Double(i) / Double(max(1, toneFrames))

                // Fast attack + exponential decay envelope
                let env: Double
                if i < attackFrames {
                    env = Double(i) / Double(attackFrames)
                } else {
                    env = pow(0.001, (progress - (Double(attackFrames) / Double(toneFrames))))
                }

                // Fundamental sine + bright +1 octave triangle overtone to cut through music
                let fundamental = sin(2.0 * Double.pi * tone.freq * t)
                let phase2 = (tone.freq * 2.0 * t).truncatingRemainder(dividingBy: 1.0)
                let triangle = 4.0 * abs(phase2 - 0.5) - 1.0
                let rawSample = (fundamental + 0.48 * triangle) * env * 1.15
                // Soft limiter via tanh for loud, clean, clip-free beeps
                let limited = Float(tanh(rawSample))
                channel[idx] = max(-0.98, min(0.98, channel[idx] + limited))
            }
        }
        return buffer
    }

    func play(cue: String, volume: Float, haptic: Bool = true, force: Bool = false) {
        queue.async { [weak self] in
            guard let self = self else { return }
            let now = CFAbsoluteTimeGetCurrent()
            if !force, let prev = self.lastCueTime[cue], (now - prev) < 0.38 {
                return
            }
            self.lastCueTime[cue] = now

            if haptic {
                self.triggerHaptic(for: cue)
            }
            self.configureSessionAndEngine()
            guard let buf = self.buffers[cue] ?? self.buffers["beepWork"] else { return }
            self.cuePlayer.volume = max(0.05, min(1.0, volume))
            if self.cuePlayer.isPlaying {
                self.cuePlayer.stop()
            }
            self.cuePlayer.scheduleBuffer(buf, at: nil, options: [], completionHandler: nil)
            self.cuePlayer.play()
        }
    }

    private func triggerHaptic(for cue: String) {
        DispatchQueue.main.async {
            guard UIApplication.shared.applicationState == .active else { return }
            switch cue {
            case "complete":
                let gen = UINotificationFeedbackGenerator()
                gen.notificationOccurred(.success)
            case "go", "rest":
                let gen = UIImpactFeedbackGenerator(style: .medium)
                gen.impactOccurred()
            default:
                let gen = UIImpactFeedbackGenerator(style: .light)
                gen.impactOccurred()
            }
        }
    }
}
