import Foundation

extension StoreData {
    /// The longest task, as in the Electron field.
    public static let taskMaxLength = 200

    public var openTasks: [StoreTask] { tasks.filter { !$0.done } }
    public var doneTasks: [StoreTask] { tasks.filter(\.done) }

    /// Adds a task at the end. Blank text does nothing; newlines become spaces, since a task is one thought.
    /// `due` is a local day, YYYY-MM-DD (the calendar's day pane sets it; quick add does not).
    public mutating func addTask(_ label: String, due: String? = nil, id: String = UUID().uuidString.lowercased()) {
        let flat = label.components(separatedBy: .newlines).joined(separator: " ") // \r\n counts as one break
        let text = String(flat.trimmingCharacters(in: .whitespaces).prefix(Self.taskMaxLength))
        guard !text.isEmpty else { return }
        tasks.append(StoreTask(id: id, label: text, done: false, due: due))
    }

    public mutating func toggleTask(_ id: String) {
        guard let i = tasks.firstIndex(where: { $0.id == id }) else { return }
        tasks[i].done.toggle()
    }

    public mutating func removeTask(_ id: String) { tasks.removeAll { $0.id == id } }

    public mutating func clearDoneTasks() { tasks.removeAll(where: \.done) }
}

extension CatNotchStore {
    public func addTask(_ label: String, due: String? = nil) { update { $0.addTask(label, due: due) } }
    public func toggleTask(_ id: String) { update { $0.toggleTask(id) } }
    public func removeTask(_ id: String) { update { $0.removeTask(id) } }
    public func clearDoneTasks() { update { $0.clearDoneTasks() } }
}

extension StoreTask {
    /// Short display label for `due` (`YYYY-MM-DD`): `"Today"`, `"Tomorrow"`, or `"MMM d"`.
    public func dueLabel(now: Date = Date(), calendar: Calendar = .current) -> String? {
        guard let due, !due.isEmpty else { return nil }
        let todayKey = Agenda.dayKey(now, calendar: calendar)
        if due == todayKey { return "Today" }
        if let tomorrow = calendar.date(byAdding: .day, value: 1, to: now),
           due == Agenda.dayKey(tomorrow, calendar: calendar) {
            return "Tomorrow"
        }
        let parts = due.split(separator: "-")
        guard parts.count == 3,
              let year = Int(parts[0]), let month = Int(parts[1]), let day = Int(parts[2]),
              let date = calendar.date(from: DateComponents(year: year, month: month, day: day)) else {
            return due
        }
        var style = Date.FormatStyle.dateTime.month(.abbreviated).day()
        style.timeZone = calendar.timeZone
        return date.formatted(style)
    }
}
