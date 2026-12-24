import SwiftUI

struct IslandView: View {
    @ObservedObject var model: IslandModel

    var body: some View {
        ZStack(alignment: .top) {
            content
        }
        .frame(width: model.size.width, height: model.size.height, alignment: .top)
        .clipShape(RoundedRectangle(cornerRadius: model.size.radius, style: .continuous))
        // Behind the clipped contents, so it can bulge past them without stretching them.
        .background(LiquidBackground(liquid: model.liquid, radius: model.size.radius))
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
            case .collapsed: CollapsedView(model: model)
            case .expanded: ExpandedView(model: model)
            case .timerDone: TimerDoneView(timer: model.timer)
            case .fileDrag(let drag): FileDragView(drag: drag)
            case .dictating: DictationView(dictation: model.dictation, session: model.dictation.session).padding(.horizontal, 16)
            case .dictationMessage(let message): DictationMessageView(session: model.dictation.session, message: message)
            case .popup(.battery(let event)): BatteryPopupView(event: event, battery: model.battery, lowPower: model.lowPower)
            case .popup(.schoolClass(let meeting)): ClassSoonView(meeting: meeting, classes: model.classes)
            case .popup(.calendar(let events)): CalendarSoonView(events: events, calendars: model.calendars)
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

/// The small pill: the most urgent thing that is going on.
struct CollapsedView: View {
    let model: IslandModel
    // Everything `model.smallPill` depends on, or the pill would go on showing something old.
    @ObservedObject var settings: Settings
    @ObservedObject var timer: CountdownTimer
    @ObservedObject var music: MusicController
    @ObservedObject var calendars: CalendarController
    @ObservedObject var claude: ClaudeMonitor
    @ObservedObject var shelf: FileShelf
    @ObservedObject var classes: ClassController

    init(model: IslandModel) {
        self.model = model
        (settings, classes) = (model.settings, model.classes)
        (timer, music, calendars, claude, shelf) = (model.timer, model.music, model.calendars, model.claude, model.shelf)
    }

    var body: some View {
        // A countdown on the right explains itself, so while music plays the left side keeps the artwork.
        let showsArtwork = music.playingTrack != nil && [.timer, .music].contains(model.smallPill)
        HStack {
            if showsArtwork { ArtworkView(image: music.artwork, size: 18) }
            switch model.smallPill {
            case .schoolClass:
                if let next = classes.imminent {
                    Image(systemName: "graduationcap.fill").foregroundStyle(.teal)
                    Spacer()
                    Text(CalendarText.countdown(to: next.start, now: classes.now)).monospacedDigit()
                }
            case .event:
                if let event = calendars.imminent {
                    Image(systemName: "calendar").foregroundStyle(calendars.color(of: event))
                    Spacer()
                    Text(CalendarText.countdown(to: event.start, now: calendars.now)).monospacedDigit()
                }
            case .timer:
                if !showsArtwork {
                    Image(systemName: timer.phase == .paused ? "pause.fill" : "timer").foregroundStyle(.orange)
                }
                Spacer()
                Text(CountdownTimer.format(timer.secondsLeft)).monospacedDigit()
                    .foregroundStyle(timer.phase == .paused ? .gray : .white)
            case .claude(let state):
                Image(systemName: state.symbol).foregroundStyle(state.tint)
                Spacer()
                Text(state.shortTitle)
            case .music:
                Spacer()
                // Deliberately still: a moving equaliser would keep the processor busy.
                Image(systemName: "waveform").foregroundStyle(.green)
            case .files(let count):
                Image(systemName: "tray.full.fill")
                Spacer()
                Text("\(count)").monospacedDigit()
            case .empty:
                Spacer()
            }
        }
        .foregroundStyle(.white)
        .font(.system(size: 12, weight: .semibold))
        .padding(.leading, showsArtwork ? 6 : 10) // Artwork nests into the rounded end.
        .padding(.trailing, 10)
    }
}

struct ExpandedView: View {
    let model: IslandModel
    // Everything `model.rows` depends on. The pill is resized to fit the rows, so they must change together.
    @ObservedObject var settings: Settings
    @ObservedObject var music: MusicController
    @ObservedObject var battery: BatteryMonitor
    @ObservedObject var lowPower: LowPowerMode
    @ObservedObject var calendars: CalendarController
    @ObservedObject var claude: ClaudeMonitor
    @ObservedObject var shelf: FileShelf
    @ObservedObject var classes: ClassController

    init(model: IslandModel) {
        self.model = model
        (settings, music, battery, classes) = (model.settings, model.music, model.battery, model.classes)
        (calendars, claude, shelf) = (model.calendars, model.claude, model.shelf)
        lowPower = model.lowPower
    }

    var body: some View {
        VStack(spacing: IslandRow.spacing) {
            ForEach(model.rows, id: \.self) { row in
                content(of: row).frame(height: row.height)
            }
        }
        // The same margin all round, so the corners of the content follow the corner of the pill.
        .padding(.horizontal, IslandRow.margin)
    }

    @ViewBuilder private func content(of row: IslandRow) -> some View {
        switch row {
        case .music: MusicRow(music: music)
        case .classes: ClassRows(classes: classes)
        case .events: CalendarRows(calendars: calendars)
        case .claude: ClaudeRow(claude: model.claude)
        case .shelf: ShelfRow(shelf: model.shelf, airDrop: model.airDrop, onDragMove: model.onDragOut)
        case .controls:
            if let message = lowPower.message {
                LowPowerMessageRow(lowPower: lowPower, message: message)
            } else {
                HStack(spacing: 6) {
                    if settings.showsTimer { TimerRow(timer: model.timer) }
                    Spacer(minLength: 0)
                    if settings.showsDictation { MicButton(dictation: model.dictation) }
                    if let state = battery.state {
                        if settings.switchesLowPower {
                            BatteryButton(state: state, lowPower: lowPower)
                        } else {
                            BatteryLabel(state: state, lowPower: lowPower).padding(.trailing, 4)
                        }
                    }
                }
            }
        case .nothing:
            Text(settings.showsClasses || settings.showsCalendar || settings.showsClaude || settings.showsShelf ? "Nothing to show right now" : "All features are turned off in Settings")
                .font(.system(size: 12)).foregroundStyle(.gray)
        }
    }
}
