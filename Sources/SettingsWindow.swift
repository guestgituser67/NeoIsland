import AppKit
import ServiceManagement
import SwiftUI

struct SettingsView: View {
    @ObservedObject var settings: Settings
    @ObservedObject var login: LoginItem
    let calendars: CalendarController

    var body: some View {
        Form {
            Section("Pill") {
                LabeledContent("Width") {
                    Slider(value: whole($settings.pillWidth), in: Settings.widthRange)
                    Text("\(Int(settings.pillWidth))").monospacedDigit().frame(width: 32, alignment: .trailing)
                }
                LabeledContent("Distance from top") {
                    Slider(value: whole($settings.topInset), in: Settings.topInsetRange)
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
                Toggle("Calendar", isOn: $settings.showsCalendar)
            }
            if settings.showsCalendar { CalendarSettings(calendars: calendars) }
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
        .frame(width: 440)
        .frame(minHeight: 360, idealHeight: 620)
    }

    /// Whole points only, so the number shown is the number used.
    private func whole(_ value: Binding<Double>) -> Binding<Double> {
        Binding(get: { value.wrappedValue }, set: { new in
            if new.rounded() != value.wrappedValue { value.wrappedValue = new.rounded() }
        })
    }
}

final class SettingsWindow {
    private let settings: Settings
    private let calendars: CalendarController
    private let login = LoginItem()
    private var window: NSWindow?
    private var previousApp: NSRunningApplication?

    init(settings: Settings, calendars: CalendarController) {
        self.settings = settings
        self.calendars = calendars
    }

    func show() {
        login.refresh()
        if window == nil {
            let new = NSWindow(contentViewController: NSHostingController(rootView: SettingsView(settings: settings, login: login, calendars: calendars)))
            new.title = "NeoIsland Settings"
            new.styleMask = [.titled, .closable, .resizable]
            new.isReleasedWhenClosed = false
            new.acceptsMouseMovedEvents = true // Lets the island follow the pointer across this window.
            new.center()
            window = new
            // Notice if the login item is changed in System Settings meanwhile.
            NotificationCenter.default.addObserver(forName: NSApplication.willBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
                self?.rememberFrontApp()
            }
            NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: new, queue: .main) { [weak self] _ in
                self?.returnFocus()
            }
            NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
                self?.login.refresh()
            }
        }
        rememberFrontApp()
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    private func rememberFrontApp() {
        let front = NSWorkspace.shared.frontmostApplication
        if front != .current { previousApp = front }
    }

    /// Without this, macOS leaves NeoIsland active with no window, and typing goes nowhere.
    private func returnFocus() {
        guard NSApp.isActive, let app = previousApp, !app.isTerminated else { return }
        NSApp.yieldActivation(to: app)
        app.activate(from: .current)
    }
}
