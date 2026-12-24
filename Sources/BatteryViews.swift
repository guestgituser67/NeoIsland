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

    var spokenLevel: String { "Battery \(percent) percent\(isPluggedIn ? ", plugged in" : "")" }

    func tint(isLowPower: Bool) -> Color {
        if isLowPower { return .yellow }
        if isPluggedIn { return .green }
        return percent <= BatteryEventDetector.lowLevel ? .red : .white
    }
}

struct BatteryLabel: View {
    let state: BatteryState
    @ObservedObject var lowPower: LowPowerMode

    var body: some View {
        HStack(spacing: 5) {
            Text("\(state.percent)%").monospacedDigit()
            Image(systemName: state.symbol).foregroundStyle(state.tint(isLowPower: lowPower.isOn))
        }
        .font(.system(size: 12, weight: .medium))
        .foregroundStyle(.white)
        .fixedSize()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(state.spokenLevel)\(lowPower.isOn ? ", Low Power Mode on" : "")")
    }
}

/// The battery in the open pill, which turns Low Power Mode on and off.
struct BatteryButton: View {
    let state: BatteryState
    @ObservedObject var lowPower: LowPowerMode

    var body: some View {
        Button { lowPower.toggle() } label: { BatteryLabel(state: state, lowPower: lowPower).padding(.horizontal, 7) }
            .buttonStyle(IslandButtonStyle())
            .opacity(lowPower.isSwitching ? 0.6 : 1)
            .help(lowPower.isOn ? "Turn off Low Power Mode" : "Turn on Low Power Mode")
            .accessibilityElement(children: .ignore)
            .accessibilityAddTraits(.isButton)
            .accessibilityLabel("Low Power Mode, \(state.spokenLevel)")
            .accessibilityValue(lowPower.isSwitching ? "Switching" : lowPower.isOn ? "On" : "Off")
            .accessibilityAction { lowPower.toggle() }
    }
}

/// Takes the place of the bottom row for a few seconds, so the pill keeps its size.
struct LowPowerMessageRow: View {
    let lowPower: LowPowerMode
    let message: LowPowerMode.Message

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: message == .needsSetup ? "battery.50percent" : "exclamationmark.triangle.fill").foregroundStyle(.yellow)
            Text(text).foregroundStyle(.white).lineLimit(1)
            Spacer(minLength: 0)
            if message == .needsSetup {
                Button { lowPower.openSetupPage() } label: { Text("Show Steps").padding(.horizontal, 12) }
            }
            Button { lowPower.dismissMessage() } label: { Image(systemName: "xmark") }
                .accessibilityLabel("Dismiss")
        }
        .font(.system(size: 12, weight: .medium))
        .buttonStyle(IslandButtonStyle())
    }

    private var text: String {
        switch message {
        case .needsSetup: return "Low Power needs a setup step"
        case .failed(let turningOn): return "Couldn't turn \(turningOn ? "on" : "off") Low Power Mode"
        }
    }
}

/// The brief message shown when the charger or battery level changes.
struct BatteryPopupView: View {
    let event: BatteryEvent
    @ObservedObject var battery: BatteryMonitor
    let lowPower: LowPowerMode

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
            if let state = battery.state { BatteryLabel(state: state, lowPower: lowPower) }
        }
        .padding(.horizontal, 20)
    }
}
