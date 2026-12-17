import ActivityKit
import SwiftUI
import WidgetKit

// MARK: - Handstand Mini Silhouette Icon
struct HandstandGlyph: View {
    let color: Color
    var size: CGFloat = 18

    var body: some View {
        Canvas { ctx, sz in
            let w = sz.width
            let h = sz.height
            let stroke = StrokeStyle(lineWidth: max(1.6, w * 0.13), lineCap: .round, lineJoin: .round)

            // Ground / hands base line
            var base = Path()
            base.move(to: CGPoint(x: w * 0.24, y: h * 0.90))
            base.addLine(to: CGPoint(x: w * 0.76, y: h * 0.90))
            ctx.stroke(base, with: .color(color.opacity(0.45)), style: StrokeStyle(lineWidth: max(1.2, w * 0.09), lineCap: .round))

            // Vertical inverted body: hands -> torso -> legs straight up
            var bodyPath = Path()
            // Left arm
            bodyPath.move(to: CGPoint(x: w * 0.36, y: h * 0.87))
            bodyPath.addLine(to: CGPoint(x: w * 0.43, y: h * 0.59))
            // Right arm
            bodyPath.move(to: CGPoint(x: w * 0.64, y: h * 0.87))
            bodyPath.addLine(to: CGPoint(x: w * 0.57, y: h * 0.59))
            // Shoulders & torso
            bodyPath.move(to: CGPoint(x: w * 0.42, y: h * 0.59))
            bodyPath.addLine(to: CGPoint(x: w * 0.58, y: h * 0.59))
            bodyPath.move(to: CGPoint(x: w * 0.50, y: h * 0.59))
            bodyPath.addLine(to: CGPoint(x: w * 0.50, y: h * 0.36))
            // Straight legs up with slight athletic V
            bodyPath.move(to: CGPoint(x: w * 0.50, y: h * 0.36))
            bodyPath.addLine(to: CGPoint(x: w * 0.44, y: h * 0.10))
            bodyPath.move(to: CGPoint(x: w * 0.50, y: h * 0.36))
            bodyPath.addLine(to: CGPoint(x: w * 0.56, y: h * 0.10))
            ctx.stroke(bodyPath, with: .color(color), style: stroke)

            // Head between arms
            let headR = w * 0.105
            let headRect = CGRect(x: w * 0.50 - headR, y: h * 0.66 - headR, width: headR * 2, height: headR * 2)
            ctx.fill(Path(ellipseIn: headRect), with: .color(color))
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
                    HandstandGlyph(color: accent, size: 24)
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
                            Text(context.state.setLabel)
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
                            HandstandGlyph(color: accent, size: 18)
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
                // Left side of Dynamic Island: small handstand icon with colored ring
                ZStack {
                    Circle()
                        .fill(accent.opacity(0.22))
                        .overlay(Circle().strokeBorder(accent.opacity(0.85), lineWidth: 1.1))
                        .frame(width: 22, height: 22)
                    HandstandGlyph(color: accent, size: 13)
                }
                .padding(.leading, 2)
            } compactTrailing: {
                // Right side of Dynamic Island: live countdown timer in green (WORK) / blue (REST)
                LiveCountdownText(state: context.state, fontSize: 13)
                    .frame(maxWidth: 46, alignment: .trailing)
                    .padding(.trailing, 2)
            } minimal: {
                ZStack {
                    Circle()
                        .fill(accent.opacity(0.22))
                        .frame(width: 22, height: 22)
                    HandstandGlyph(color: accent, size: 13)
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
