import SwiftUI

/// Round or capsule buttons that react to pressing, without needing keyboard focus.
struct IslandButtonStyle: ButtonStyle {
    var fill: Color = .white.opacity(0.14)

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(.white)
            .frame(minWidth: 28, minHeight: 28)
            .fixedSize() // Never squeeze a label to make room.
            .background(Capsule().fill(fill))
            .contentShape(Capsule())
            .opacity(configuration.isPressed ? 0.6 : 1)
            .scaleEffect(configuration.isPressed ? 0.92 : 1)
            .animation(.spring(duration: 0.25, bounce: 0.3), value: configuration.isPressed)
    }
}

/// Presets and custom length when idle; countdown and controls when running.
struct TimerRow: View {
    @ObservedObject var timer: CountdownTimer

    var body: some View {
        if timer.isActive {
            HStack(spacing: 8) {
                Image(systemName: "timer").foregroundStyle(.orange)
                Text(CountdownTimer.format(timer.secondsLeft))
                    .font(.system(size: 20, weight: .semibold)).monospacedDigit()
                    .foregroundStyle(timer.phase == .paused ? .gray : .white)
                    .padding(.trailing, 4)
                if timer.phase == .paused {
                    Button { timer.resume() } label: { Image(systemName: "play.fill") }
                        .accessibilityLabel("Resume timer")
                } else {
                    Button { timer.pause() } label: { Image(systemName: "pause.fill") }
                        .accessibilityLabel("Pause timer")
                }
                Button { timer.cancel() } label: { Image(systemName: "xmark") }
                    .accessibilityLabel("Cancel timer")
            }
            .buttonStyle(IslandButtonStyle())
        } else {
            HStack(spacing: 6) {
                ForEach(CountdownTimer.presets, id: \.self) { minutes in
                    Button { timer.start(minutes: minutes) } label: { Text("\(minutes)m").frame(width: 36) }
                        .accessibilityLabel("Start \(minutes) minute timer")
                }
                customPicker.padding(.leading, 4)
            }
            .buttonStyle(IslandButtonStyle())
        }
    }

    private var customPicker: some View {
        HStack(spacing: 0) {
            Button { timer.customMinutes = CountdownTimer.step(timer.customMinutes, up: false) } label: { Image(systemName: "minus") }
                .buttonRepeatBehavior(.enabled)
                .accessibilityLabel("Shorter custom timer")
            Text("\(timer.customMinutes)m")
                .font(.system(size: 12, weight: .semibold)).monospacedDigit()
                .foregroundStyle(.white)
                .contentTransition(.numericText(value: Double(timer.customMinutes)))
                .animation(.snappy(duration: 0.2), value: timer.customMinutes)
                .frame(width: 40)
            Button { timer.customMinutes = CountdownTimer.step(timer.customMinutes, up: true) } label: { Image(systemName: "plus") }
                .buttonRepeatBehavior(.enabled)
                .accessibilityLabel("Longer custom timer")
            Button { timer.start(minutes: timer.customMinutes) } label: { Image(systemName: "play.fill") }
                .buttonStyle(IslandButtonStyle(fill: .orange.opacity(0.85)))
                .padding(.leading, 6)
                .accessibilityLabel("Start \(timer.customMinutes) minute timer")
        }
    }
}

struct TimerDoneView: View {
    @ObservedObject var timer: CountdownTimer

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "bell.fill").foregroundStyle(.orange)
            VStack(alignment: .leading, spacing: 1) {
                Text("Time's Up").font(.system(size: 13, weight: .semibold)).foregroundStyle(.white)
                Text("\(timer.minutes) minute timer").font(.system(size: 11)).foregroundStyle(.gray)
            }
            Spacer()
            Button { timer.cancel() } label: { Text("Dismiss").padding(.horizontal, 12) }
                .buttonStyle(IslandButtonStyle())
        }
        .padding(.leading, 20)
        .padding(.trailing, 14)
    }
}
