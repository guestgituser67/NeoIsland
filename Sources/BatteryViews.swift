import SwiftUI

extension BatteryState {
    var symbol: String {
        if isPluggedIn { return "battery.100percent.bolt" }
        switch percent {
        case ..<13: return "battery.0percent"
        case ..<38: return "battery.25percent"
        case ..<63: return "battery.50percent"
        case ..<88: return "battery.75percent"
        default: return "battery.100percent"
        }
    }

    var tint: Color {
        if isPluggedIn { return .green }
        return percent <= BatteryEventDetector.lowLevel ? .red : .white
    }
}

struct BatteryLabel: View {
    let state: BatteryState

    var body: some View {
        HStack(spacing: 5) {
            Text("\(state.percent)%").monospacedDigit()
            Image(systemName: state.symbol).foregroundStyle(state.tint)
        }
        .font(.system(size: 12, weight: .medium))
        .foregroundStyle(.white)
        .fixedSize()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Battery \(state.percent) percent\(state.isPluggedIn ? ", plugged in" : "")")
    }
}

/// The brief message shown when the charger or battery level changes.
struct BatteryPopupView: View {
    let event: BatteryEvent
    @ObservedObject var battery: BatteryMonitor

    private var title: String {
        switch event {
        case .pluggedIn: return battery.state?.isCharging == true ? "Charging" : "Plugged In"
        case .unplugged: return "On Battery"
        case .low: return "Low Battery"
        }
    }

    var body: some View {
        HStack {
            Text(title).font(.system(size: 13, weight: .semibold)).foregroundStyle(.white)
            Spacer()
            if let state = battery.state { BatteryLabel(state: state) }
        }
        .padding(.horizontal, 20)
    }
}
