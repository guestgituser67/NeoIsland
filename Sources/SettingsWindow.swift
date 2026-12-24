import AppKit
import ServiceManagement
import SwiftUI

struct SettingsView: View {
    @ObservedObject var settings: Settings
    @ObservedObject var login: LoginItem
    let model: IslandModel
    let recorder: ShortcutRecorder
    let permissions: DictationPermissions
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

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
                Picker("Liquid effects", selection: $settings.liquidEffects) {
                    ForEach(LiquidEffects.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .disabled(reduceMotion)
                if reduceMotion {
                    Text("Liquid effects are off while Reduce Motion is on in System Settings.").font(.callout).foregroundStyle(.secondary)
                }
                Button("Reset Size and Position") {
                    settings.pillWidth = Settings.defaultWidth
                    settings.topInset = Settings.defaultTopInset
                }
            }
            Section("Features") {
                Toggle("Music", isOn: $settings.showsMusic)
                Toggle("Battery", isOn: $settings.showsBattery)
                if settings.showsBattery { Toggle("Battery switches Low Power Mode", isOn: $settings.switchesLowPower) }
                Toggle("Timer", isOn: $settings.showsTimer)
                Toggle("Calendar", isOn: $settings.showsCalendar)
                Toggle("Classes", isOn: $settings.showsClasses)
                Toggle("Dictation", isOn: $settings.showsDictation)
                Toggle("Claude Code", isOn: $settings.showsClaude)
                Toggle("File shelf", isOn: $settings.showsShelf)
            }
            if settings.showsCalendar { CalendarSettings(calendars: model.calendars) }
            if settings.showsClasses { ClassSettings(settings: settings, classes: model.classes) }
            if settings.showsDictation {
                DictationSettings(settings: settings, dictation: model.dictation, recorder: recorder, permissions: permissions)
            }
            if settings.showsClaude {
                Section("Claude Code") {
                    Picker("Show \u{201C}Finished\u{201D} for", selection: $settings.claudeFinishedSeconds) {
                        ForEach(Settings.claudeFinishedChoices, id: \.self) { Text("\($0) seconds").tag($0) }
                    }
                }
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
    private let model: IslandModel
    private let login = LoginItem()
    private let recorder: ShortcutRecorder
    private let permissions = DictationPermissions()
    private var window: NSWindow?
    private var previousApp: NSRunningApplication?

    init(model: IslandModel) {
        self.model = model
        recorder = ShortcutRecorder { model.dictation.isShortcutPaused = $0 }
    }

    func show() {
        login.refresh()
        permissions.refresh()
        if window == nil {
            let new = NSWindow(contentViewController: NSHostingController(rootView: SettingsView(
                settings: model.settings, login: login, model: model, recorder: recorder, permissions: permissions)))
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
                self?.permissions.refresh()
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
