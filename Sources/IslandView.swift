import SwiftUI

struct IslandView: View {
    @ObservedObject var model: IslandModel

    var body: some View {
        ZStack(alignment: .top) {
            content
        }
        .frame(width: model.size.width, height: model.size.height, alignment: .top)
        .background(Color.black)
        .clipShape(RoundedRectangle(cornerRadius: model.size.radius, style: .continuous))
        .padding(.top, model.topInset)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .environment(\.colorScheme, .dark)
    }

    // Each view is laid out at its final size and revealed by the growing pill, so nothing
    // squashes or re-wraps during the animation.
    @ViewBuilder private var content: some View {
        let target = model.size(for: model.presentation)
        Group {
            switch model.presentation {
            case .collapsed: CollapsedView(timer: model.timer, music: model.music)
            case .expanded: ExpandedView(model: model, settings: model.settings, battery: model.battery)
            case .timerDone: TimerDoneView(timer: model.timer)
            case .popup(.battery(let event)): BatteryPopupView(event: event, battery: model.battery)
            }
        }
        .frame(width: target.width, height: target.height)
        .transition(.asymmetric(
            insertion: .modifier(active: Emerging(progress: 0), identity: Emerging(progress: 1)),
            removal: .opacity.animation(.easeOut(duration: 0.12))))
    }
}

/// New content comes into focus as the pill grows, instead of just fading in.
private struct Emerging: ViewModifier {
    let progress: Double

    func body(content: Content) -> some View {
        content
            .scaleEffect(0.9 + 0.1 * progress, anchor: .top)
            .blur(radius: 8 * (1 - progress))
            .opacity(progress)
    }
}

/// The small pill: album art while music plays, and the countdown while a timer runs.
struct CollapsedView: View {
    @ObservedObject var timer: CountdownTimer
    @ObservedObject var music: MusicController

    var body: some View {
        HStack {
            if music.playingTrack != nil {
                ArtworkView(image: music.artwork, size: 18)
            } else if timer.isActive {
                Image(systemName: timer.phase == .paused ? "pause.fill" : "timer").foregroundStyle(.orange)
            }
            Spacer()
            if timer.isActive {
                Text(CountdownTimer.format(timer.secondsLeft)).monospacedDigit()
                    .foregroundStyle(timer.phase == .paused ? .gray : .white)
            } else if music.playingTrack != nil {
                // Deliberately still: a moving equaliser would keep the processor busy.
                Image(systemName: "waveform").foregroundStyle(.green)
            }
        }
        .font(.system(size: 12, weight: .semibold))
        .padding(.leading, music.playingTrack != nil ? 6 : 10) // Artwork nests into the rounded end.
        .padding(.trailing, 10)
    }
}

struct ExpandedView: View {
    let model: IslandModel
    @ObservedObject var settings: Settings
    @ObservedObject var battery: BatteryMonitor

    var body: some View {
        VStack(spacing: 12) {
            if settings.showsMusic { MusicRow(music: model.music) }
            if settings.showsTimer || settings.showsBattery {
                HStack {
                    if settings.showsTimer { TimerRow(timer: model.timer) }
                    Spacer()
                    if let state = battery.state { BatteryLabel(state: state).padding(.trailing, 4) }
                }
                .frame(height: 28)
            }
            if !settings.showsMusic, !settings.showsTimer, !settings.showsBattery {
                Text("All features are turned off in Settings").font(.system(size: 12)).foregroundStyle(.gray)
            }
        }
        // The same margin all round, so the corners of the content follow the corner of the pill.
        .padding(.horizontal, 16)
    }
}
