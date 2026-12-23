import AppKit
import ServiceManagement
import SwiftUI

struct SettingsView: View {
    @ObservedObject var settings: Settings
    @ObservedObject var login: LoginItem

    var body: some View {
        Form {
            Section("Pill") {
                LabeledContent("Width") {
                    Slider(value: $settings.pillWidth, in: Settings.widthRange)
                    Text("\(Int(settings.pillWidth))").monospacedDigit().frame(width: 32, alignment: .trailing)
                }
                LabeledContent("Distance from top") {
                    Slider(value: $settings.topInset, in: Settings.topInsetRange)
                    Text("\(Int(settings.topInset))").monospacedDigit().frame(width: 32, alignment: .trailing)
                }
                Button("Reset Size and Position") {
                    settings.pillWidth = Settings.defaultWidth
                    settings.topInset = Settings.defaultTopInset
                }
            }
            Section("Features") {
                Toggle("Music", isOn: $settings.showsMusic)
                Toggle("Battery", isOn: $settings.showsBattery)
                Toggle("Timer", isOn: $settings.showsTimer)
            }
            Section("Behavior") {
                Toggle("Hide in full-screen apps", isOn: $settings.hidesInFullScreen)
                Toggle("Launch at login", isOn: Binding(get: { login.isOn }, set: { login.set($0) }))
                if login.needsApproval {
                    HStack {
                        Text("macOS needs you to allow this in Login Items.").foregroundStyle(.secondary)
                        Spacer()
                        Button("Open Login Items") { SMAppService.openSystemSettingsLoginItems() }
                    }
                }
                if let problem = login.problem {
                    Text("Couldn't change this: \(problem)").foregroundStyle(.red)
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 440, height: 520)
    }
}

final class SettingsWindow {
    private let settings: Settings
    private let login = LoginItem()
    private var window: NSWindow?

    init(settings: Settings) { self.settings = settings }

    func show() {
        login.refresh()
        if window == nil {
            let new = NSWindow(contentViewController: NSHostingController(rootView: SettingsView(settings: settings, login: login)))
            new.title = "NeoIsland Settings"
            new.styleMask = [.titled, .closable]
            new.isReleasedWhenClosed = false
            new.center()
            window = new
            // Notice if the login item is changed in System Settings meanwhile.
            NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
                self?.login.refresh()
            }
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
}
