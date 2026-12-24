import SwiftUI

/// Remembers which class is unfolded for editing.
final class ClassEditor: ObservableObject {
    @Published var openID: UUID?
}

/// The classes section of the Settings window.
struct ClassSettings: View {
    @ObservedObject var settings: Settings
    @ObservedObject var classes: ClassController
    @StateObject private var editor = ClassEditor()

    var body: some View {
        Section {
            Picker("Reminder before class", selection: $settings.classReminder) {
                ForEach(Settings.classReminders, id: \.self) { Text($0 == 0 ? "Off" : "\($0) minutes").tag($0) }
            }
            Toggle("On a break", isOn: isOnBreak)
            if isOnBreak.wrappedValue {
                DatePicker("No school until", selection: breakEnd, displayedComponents: .date)
            }
            ForEach(classes.schedule.classes) { item in
                DisclosureGroup(isExpanded: Binding(get: { editor.openID == item.id }, set: { editor.openID = $0 ? item.id : nil })) {
                    fields(item)
                } label: {
                    LabeledContent(item.name.isEmpty ? "Unnamed class" : item.name) {
                        Text(summary(item)).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            Button("Add Class") { add() }
        } header: {
            Text("Classes")
        } footer: {
            Text("If a class meets at different times on different days, add it once for each time. " + zoneNote + "Your schedule stays on this Mac.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private func fields(_ item: SchoolClass) -> some View {
        TextField("Name", text: binding(item, \.name))
        TextField("Room", text: binding(item, \.room), prompt: Text("Optional"))
        DatePicker("Starts", selection: time(item, \.start), displayedComponents: .hourAndMinute)
        DatePicker("Ends", selection: time(item, \.end), displayedComponents: .hourAndMinute)
        if item.end <= item.start { Text("The end has to be after the start.").foregroundStyle(.red) }
        LabeledContent("Days") {
            HStack(spacing: 4) {
                ForEach(1...7, id: \.self) { day in
                    Toggle(Self.dayNames[day - 1], isOn: Binding(get: { item.days.contains(day) }, set: { isOn in
                        change(item) { if isOn { $0.days.insert(day) } else { $0.days.remove(day) } }
                    }))
                }
            }
            .toggleStyle(.button).controlSize(.small)
        }
        Button("Remove Class", role: .destructive) { classes.schedule.classes.removeAll { $0.id == item.id } }
    }

    private func add() {
        // A new schedule belongs to wherever the Mac is now.
        if classes.schedule.classes.isEmpty { classes.schedule.timeZone = TimeZone.current.identifier }
        let new = SchoolClass(name: "New Class", room: "", start: 9 * 60, end: 9 * 60 + 45, days: [])
        classes.schedule.classes.append(new)
        editor.openID = new.id
    }

    // MARK: Bindings

    private func change(_ item: SchoolClass, _ edit: (inout SchoolClass) -> Void) {
        guard let index = classes.schedule.classes.firstIndex(where: { $0.id == item.id }) else { return }
        edit(&classes.schedule.classes[index])
    }

    private func binding(_ item: SchoolClass, _ path: WritableKeyPath<SchoolClass, String>) -> Binding<String> {
        Binding(get: { item[keyPath: path] }, set: { new in change(item) { $0[keyPath: path] = new } })
    }

    /// The picker needs a whole date, so any day without a clock change will do.
    private func time(_ item: SchoolClass, _ path: WritableKeyPath<SchoolClass, Int>) -> Binding<Date> {
        Binding(get: { Self.date(item[keyPath: path]) }, set: { new in
            let parts = Calendar.current.dateComponents([.hour, .minute], from: new)
            change(item) { $0[keyPath: path] = parts.hour! * 60 + parts.minute! }
        })
    }

    private static func date(_ minutes: Int) -> Date {
        Calendar.current.date(from: DateComponents(year: 2001, month: 1, day: 2, hour: minutes / 60, minute: minutes % 60))!
    }

    private var isOnBreak: Binding<Bool> {
        let calendar = classes.schedule.calendar
        return Binding(get: { classes.schedule.noSchoolUntil.map { $0 > ClassSchedule.dayNumber(Date(), calendar) } ?? false }, set: { isOn in
            let nextWeek = calendar.date(byAdding: .day, value: 7, to: Date())!
            classes.schedule.noSchoolUntil = isOn ? ClassSchedule.dayNumber(nextWeek, calendar) : nil
        })
    }

    private var breakEnd: Binding<Date> {
        Binding(get: {
            let day = classes.schedule.noSchoolUntil ?? 20010102
            return Calendar.current.date(from: DateComponents(year: day / 10_000, month: day / 100 % 100, day: day % 100, hour: 12))!
        }, set: { classes.schedule.noSchoolUntil = ClassSchedule.dayNumber($0, .current) })
    }

    // MARK: Words

    private static let dayNames = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"]

    private func summary(_ item: SchoolClass) -> String {
        guard !item.days.isEmpty else { return "Choose its days" }
        let days = item.days.sorted().map { Self.dayNames[$0 - 1] }.joined(separator: " ")
        let time = { (minutes: Int) in Self.date(minutes).formatted(date: .omitted, time: .shortened) }
        return "\(days), \(time(item.start)) – \(time(item.end))"
    }

    private var zoneNote: String {
        let zone = classes.schedule.calendar.timeZone
        guard zone.identifier != TimeZone.current.identifier, !classes.schedule.classes.isEmpty else { return "" }
        return "Times are in \(zone.localizedName(for: .generic, locale: .current) ?? zone.identifier). "
    }
}
