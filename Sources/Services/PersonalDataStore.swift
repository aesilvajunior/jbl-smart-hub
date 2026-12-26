import Foundation

struct MayReminder: Identifiable, Codable, Equatable {
    var id = UUID()
    var title: String
    var dueText: String = ""
    var completed: Bool = false
    var createdAt: Date = Date()
}

struct MayTask: Identifiable, Codable, Equatable {
    var id = UUID()
    var title: String
    var completed: Bool = false
    var createdAt: Date = Date()
}

/// Armazena lembretes e tarefas pessoais da May localmente no iPhone (pronto para uso imediato e sincronização).
@MainActor
final class PersonalDataStore: ObservableObject {
    private let defaults = UserDefaults.standard
    private let remindersKey = "may_reminders_v1"
    private let tasksKey = "may_tasks_v1"

    @Published var reminders: [MayReminder] = [] {
        didSet { save(reminders, key: remindersKey) }
    }

    @Published var tasks: [MayTask] = [] {
        didSet { save(tasks, key: tasksKey) }
    }

    init() {
        self.reminders = load(key: remindersKey)
        self.tasks = load(key: tasksKey)
    }

    func addReminder(title: String, dueText: String = "") {
        let clean = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        reminders.insert(MayReminder(title: clean, dueText: dueText), at: 0)
    }

    func toggleReminder(_ item: MayReminder) {
        if let idx = reminders.firstIndex(where: { $0.id == item.id }) {
            reminders[idx].completed.toggle()
        }
    }

    func deleteReminder(_ item: MayReminder) {
        reminders.removeAll { $0.id == item.id }
    }

    func addTask(title: String) {
        let clean = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        tasks.insert(MayTask(title: clean), at: 0)
    }

    func toggleTask(_ item: MayTask) {
        if let idx = tasks.firstIndex(where: { $0.id == item.id }) {
            tasks[idx].completed.toggle()
        }
    }

    func deleteTask(_ item: MayTask) {
        tasks.removeAll { $0.id == item.id }
    }

    private func save<T: Encodable>(_ value: T, key: String) {
        if let data = try? JSONEncoder().encode(value) {
            defaults.set(data, forKey: key)
        }
    }

    private func load<T: Decodable>(key: String) -> [T] {
        guard let data = defaults.data(forKey: key),
              let decoded = try? JSONDecoder().decode([T].self, from: data) else {
            return []
        }
        return decoded
    }
}
