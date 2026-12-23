import SwiftUI

/// What is typed into the "add a calendar" fields. The link leaves here for the Keychain.
final class CalendarDraft: ObservableObject {
    @Published var name = ""
    @Published var link = "" { didSet { problem = nil } }
    @Published private(set) var problem: String?

    func add(to calendars: CalendarController) {
        let result = calendars.add(name: name, link: link)
        if result == nil { (name, link) = ("", "") }
        problem = result
    }
}

/// The calendar section of the Settings window.
struct CalendarSettings: View {
    @ObservedObject var calendars: CalendarController
    @StateObject private var draft = CalendarDraft()

    var body: some View {
        Section {
            if calendars.linkAccess == .refused {
                HStack {
                    Text("NeoIsland needs your Keychain to read the calendar links.").foregroundStyle(.red)
                    Spacer()
                    Button("Try Again") { calendars.loadLinks() }
                }
            }
            ForEach(calendars.sources) { source in
                VStack(alignment: .leading, spacing: 4) {
                    row(source)
                    if let status = status(of: source) {
                        Label(status, systemImage: "exclamationmark.triangle.fill").font(.caption).foregroundStyle(.orange)
                    }
                }
            }
            TextField("Name", text: $draft.name, prompt: Text("Optional"))
            // Hidden like a password: anyone who sees the link can read the calendar.
            SecureField("iCal link", text: $draft.link, prompt: Text("https:// or webcal://"))
                .onSubmit { draft.add(to: calendars) }
            if let problem = draft.problem { Text(problem).foregroundStyle(.red) }
            HStack {
                Button("Add Calendar") { draft.add(to: calendars) }.disabled(draft.link.isEmpty)
                Spacer()
                if calendars.isRefreshing { ProgressView().controlSize(.small) }
                Button("Refresh Now") { calendars.refresh() }.disabled(calendars.isRefreshing || calendars.sources.isEmpty)
            }
        } header: {
            Text("Calendars")
        } footer: {
            Text("In Google Calendar's settings, open a calendar and copy its Secret address in iCal format. Links are kept in your Keychain.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private func row(_ source: CalendarSource) -> some View {
        func binding<Value>(_ path: WritableKeyPath<CalendarSource, Value>) -> Binding<Value> {
            Binding(get: { source[keyPath: path] }, set: { value in
                var changed = source
                changed[keyPath: path] = value
                calendars.update(changed)
            })
        }
        return HStack {
            Circle().fill(source.color.color).frame(width: 10, height: 10).accessibilityHidden(true)
            TextField("Name", text: binding(\.name))
            Picker("Color", selection: binding(\.color)) {
                ForEach(CalendarColor.allCases, id: \.self) { Text($0.rawValue.capitalized).tag($0) }
            }
            .fixedSize()
            Toggle("Show \(source.name)", isOn: binding(\.isOn)).toggleStyle(.switch).controlSize(.small)
            Button { calendars.remove(source.id) } label: { Image(systemName: "minus.circle.fill").foregroundStyle(.secondary) }
                .buttonStyle(.borderless)
                .disabled(calendars.linkAccess != .ready) // Its link couldn't be deleted yet.
                .help(calendars.linkAccess == .ready ? "Remove this calendar" : "NeoIsland needs your Keychain to remove this calendar")
                .accessibilityLabel("Remove \(source.name)")
        }
        .labelsHidden()
    }

    private func status(of source: CalendarSource) -> String? {
        guard source.isOn else { return nil }
        if let problem = calendars.problems[source.id] {
            return problem.message + (calendars.feeds[source.id] == nil ? "." : ". Showing the last events that loaded.")
        }
        return calendars.feeds[source.id]?.isIncomplete == true ? "Has too many events, so some may be missing." : nil
    }
}
