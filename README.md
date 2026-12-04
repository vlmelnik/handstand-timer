# Handstand Timer

Mobile-first Handstand & Calisthenics interval timer with:
- **Web App (GitHub Pages):** https://vlmelnik.github.io/handstand-timer/
- **iOS IPA (LiveContainer):** Available on the [Releases](https://github.com/vlmelnik/handstand-timer/releases/tag/latest-ipa) page (`HandstandTimer.ipa`).

## Key Features
- **Audio over background music:** Plays loud dual-harmonic countdown & phase cues without pausing or ducking Spotify / Apple Music (`navigator.audioSession.type = 'ambient'` on Web; `AVAudioSession (.playback, .mixWithOthers)` + `AVAudioEngine` on iOS).
- **Automatic Screen Wake Lock:** Keeps the screen on automatically while the timer runs (no manual setting needed).
- **Google Account Cloud Sync:** Sign in with Google to automatically sync workout history, 20-week activity heatmap, and per-exercise stats via Google Drive `appDataFolder` across Web and iOS.
- **15-Exercise Library & 7 Difficulty Levels (`Lvl -1` to `Lvl +5`):** Reorder via drag handle, adjust difficulty, swap, or jump between exercises.
