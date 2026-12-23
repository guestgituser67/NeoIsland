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
            case .collapsed: Color.clear
            case .expanded: ExpandedView(model: model, battery: model.battery)
            case .battery(let event): BatteryPopupView(event: event, battery: model.battery)
            }
        }
        .frame(width: target.width, height: target.height)
        .transition(.opacity)
    }
}

struct ExpandedView: View {
    @ObservedObject var model: IslandModel
    @ObservedObject var battery: BatteryMonitor

    var body: some View {
        HStack {
            Text("NeoIsland").font(.system(size: 13, weight: .semibold)).foregroundStyle(.white)
            Spacer()
            if let state = battery.state { BatteryLabel(state: state) }
        }
        .padding(.horizontal, 24)
    }
}
