import ActivityKit
import SwiftUI
import WidgetKit

// MARK: - Exercise icon (same drawings as in the app, see ExerciseIcons.generated.swift)
struct ExerciseGlyph: View {
    let iconKey: String
    let color: Color
    let size: CGFloat

    private struct Mark {
        let role: Character
        let points: [CGPoint]
        let radius: CGFloat
    }

    private var marks: [Mark] {
        let source = ExerciseIcons.shapes[iconKey] ?? ExerciseIcons.shapes["wallHs"] ?? ""
        return source.split(separator: ";").compactMap { part in
            guard let role = part.first else { return nil }
            // Direction arrows turn into blobs at island size
            if role == "d" && size < 28 { return nil }
            let numbers = part.dropFirst(2)
                .split(whereSeparator: { $0 == " " || $0 == "," })
                .compactMap { Double($0) }
            guard numbers.count >= 2 else { return nil }
            if role == "o" || role == "c" {
                guard numbers.count == 3 else { return nil }
                return Mark(role: role, points: [CGPoint(x: numbers[0], y: numbers[1])], radius: CGFloat(numbers[2]))
            }
            let points = stride(from: 0, to: numbers.count - 1, by: 2).map { CGPoint(x: numbers[$0], y: numbers[$0 + 1]) }
            return Mark(role: role, points: points, radius: 0)
        }
    }

    var body: some View {
        Canvas { ctx, canvas in
            let marks = self.marks
            let xs = marks.flatMap { m in m.points.flatMap { [$0.x - m.radius, $0.x + m.radius] } }
            let ys = marks.flatMap { m in m.points.flatMap { [$0.y - m.radius, $0.y + m.radius] } }
            guard let minX = xs.min(), let maxX = xs.max(), let minY = ys.min(), let maxY = ys.max() else { return }
            let line = max(1.7, canvas.width * 0.085)
            let scale = min((canvas.width - line) / max(1, maxX - minX), (canvas.height - line) / max(1, maxY - minY))
            let dx = (canvas.width - (maxX - minX) * scale) / 2 - minX * scale
            let dy = (canvas.height - (maxY - minY) * scale) / 2 - minY * scale
            func place(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x * scale + dx, y: p.y * scale + dy) }

            for mark in marks {
                if mark.role == "o" || mark.role == "c" {
                    let c = place(mark.points[0])
                    let r = mark.role == "o" ? max(line * 0.95, mark.radius * scale) : mark.radius * scale
                    let circle = Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2))
                    if mark.role == "o" { ctx.fill(circle, with: .color(color)) }
                    else { ctx.stroke(circle, with: .color(color), lineWidth: line) }
                    continue
                }
                var path = Path()
                path.addLines(mark.points.map(place))
                let isProp = mark.role == "p"
                ctx.stroke(
                    path,
                    with: .color(isProp ? .white.opacity(0.4) : (mark.role == "d" || mark.role == "a" ? .white : color)),
                    style: StrokeStyle(lineWidth: isProp ? line * 0.7 : line, lineCap: .round, lineJoin: .round)
                )
            }
        }
        .frame(width: size, height: size)
    }
}

// MARK: - Phase Styling Helpers
private func phaseAccent(_ phase: String) -> Color {
    switch phase {
    case "WORK":
        return Color(red: 16 / 255, green: 185 / 255, blue: 129 / 255) // Emerald Green
    case "REST":
        return Color(red: 56 / 255, green: 189 / 255, blue: 248 / 255) // Sky Blue
    case "WARMUP":
        return Color(red: 168 / 255, green: 85 / 255, blue: 247 / 255) // Purple
    default:
        return Color(red: 245 / 255, green: 158 / 255, blue: 11 / 255) // Amber
    }
}

private func phaseLabel(_ phase: String) -> String {
    switch phase {
    case "WORK": return "WORK"
    case "REST": return "REST"
    case "WARMUP": return "WARM-UP"
    default: return "DONE"
    }
}

private func formatSeconds(_ total: Int) -> String {
    let s = max(0, total)
    let m = s / 60
    let rem = s % 60
    return m > 0 ? String(format: "%d:%02d", m, rem) : String(format: "0:%02d", rem)
}

@available(iOS 16.2, *)
struct LiveCountdownText: View {
    let state: HandstandActivityAttributes.ContentState
    let fontSize: CGFloat

    var body: some View {
        let accent = phaseAccent(state.phase)
        if state.isRunning {
            let now = Date()
            let end = max(now, state.endDate)
            Text(timerInterval: now...end, countsDown: true, showsHours: false)
                .monospacedDigit()
                .font(.system(size: fontSize, weight: .bold, design: .rounded))
                .foregroundStyle(accent)
        } else {
            Text(formatSeconds(state.remainingSec))
                .monospacedDigit()
                .font(.system(size: fontSize, weight: .bold, design: .rounded))
                .foregroundStyle(accent.opacity(0.75))
        }
    }
}

// MARK: - Live Activity Widget Configuration
@available(iOS 16.2, *)
struct HandstandTimerLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: HandstandActivityAttributes.self) { context in
            // Lock Screen / Banner View
            let accent = phaseAccent(context.state.phase)
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(accent.opacity(0.18))
                        .overlay(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .strokeBorder(accent.opacity(0.55), lineWidth: 1.2)
                        )
                        .frame(width: 42, height: 42)
                    ExerciseGlyph(iconKey: context.state.iconKey, color: accent, size: 32)
                }

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(phaseLabel(context.state.phase))
                            .font(.system(size: 10, weight: .heavy, design: .rounded))
                            .tracking(1.1)
                            .foregroundStyle(accent)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(accent.opacity(0.16), in: Capsule())

                        if !context.state.setLabel.isEmpty {
                            Text("Set " + context.state.setLabel)
                                .font(.system(size: 11, weight: .semibold, design: .rounded))
                                .foregroundStyle(.white.opacity(0.65))
                        }
                    }

                    Text(context.state.exerciseName)
                        .font(.system(size: 14, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                }

                Spacer(minLength: 6)

                LiveCountdownText(state: context.state, fontSize: 26)
                    .multilineTextAlignment(.trailing)
                    .frame(minWidth: 66, alignment: .trailing)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
            .activityBackgroundTint(Color(red: 11 / 255, green: 18 / 255, blue: 32 / 255))
            .activitySystemActionForegroundColor(accent)

        } dynamicIsland: { context in
            let accent = phaseAccent(context.state.phase)
            return DynamicIsland {
                // Expanded Dynamic Island
                DynamicIslandExpandedRegion(.leading) {
                    HStack(spacing: 8) {
                        ZStack {
                            Circle()
                                .fill(accent.opacity(0.20))
                                .overlay(Circle().strokeBorder(accent.opacity(0.65), lineWidth: 1.2))
                                .frame(width: 30, height: 30)
                            ExerciseGlyph(iconKey: context.state.iconKey, color: accent, size: 20)
                        }
                        Text(phaseLabel(context.state.phase))
                            .font(.system(size: 11, weight: .heavy, design: .rounded))
                            .tracking(1.0)
                            .foregroundStyle(accent)
                    }
                    .padding(.leading, 4)
                }

                DynamicIslandExpandedRegion(.trailing) {
                    LiveCountdownText(state: context.state, fontSize: 22)
                        .frame(maxWidth: 74, alignment: .trailing)
                        .padding(.trailing, 4)
                }

                DynamicIslandExpandedRegion(.bottom) {
                    HStack {
                        Text(context.state.exerciseName)
                            .font(.system(size: 14, weight: .bold, design: .rounded))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                        Spacer()
                        Text(context.state.setLabel)
                            .font(.system(size: 12, weight: .semibold, design: .rounded))
                            .foregroundStyle(accent.opacity(0.9))
                    }
                    .padding(.horizontal, 8)
                    .padding(.bottom, 4)
                }
            } compactLeading: {
                // Seconds first, exercise icon to their right
                HStack(spacing: 3) {
                    LiveCountdownText(state: context.state, fontSize: 12.5)
                        .multilineTextAlignment(.trailing)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .frame(width: 29, alignment: .trailing)
                    ExerciseGlyph(iconKey: context.state.iconKey, color: accent, size: 19)
                }
            } compactTrailing: {
                Text(context.state.setLabel)
                    .font(.system(size: 12.5, weight: .bold, design: .rounded))
                    .foregroundStyle(accent)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            } minimal: {
                // Shown whenever another app (Spotify) is in the island too, so it needs the seconds as well
                VStack(spacing: 0) {
                    ExerciseGlyph(iconKey: context.state.iconKey, color: accent, size: 17)
                    LiveCountdownText(state: context.state, fontSize: 10.5)
                        .multilineTextAlignment(.center)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .frame(width: 30)
                }
            }
            // Colored outline glow around the Dynamic Island pill (green for WORK, sky blue for REST)
            .keylineTint(accent)
        }
    }
}

@main
struct HandstandTimerWidgetBundle: WidgetBundle {
    var body: some Widget {
        HandstandTimerLiveActivity()
    }
}
