import Foundation

@MainActor
final class MemoryStore: ObservableObject {
    private let defaults = UserDefaults.standard
    private let nameKey = "aura_memory_userName"
    private let factsKey = "aura_memory_facts"

    @Published var userName: String {
        didSet { defaults.set(userName, forKey: nameKey) }
    }

    @Published private(set) var facts: [String] {
        didSet { defaults.set(facts, forKey: factsKey) }
    }

    init() {
        self.userName = defaults.string(forKey: nameKey) ?? ""
        self.facts = defaults.stringArray(forKey: factsKey) ?? []
    }

    func remember(_ fact: String) {
        let clean = fact.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        if !facts.contains(where: { $0.caseInsensitiveCompare(clean) == .orderedSame }) {
            facts.append(clean)
            if facts.count > 40 {
                facts.removeFirst(facts.count - 40)
            }
        }
    }

    func forget(matching query: String) -> Int {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return 0 }
        let before = facts.count
        facts.removeAll { $0.lowercased().contains(q) }
        return before - facts.count
    }

    func clearAll() {
        userName = ""
        facts = []
    }

    func formatForPrompt() -> String {
        var lines: [String] = []
        if !userName.isEmpty {
            lines.append("Nome do usuário: \(userName)")
        }
        if !facts.isEmpty {
            lines.append("Fatos lembrados sobre o usuário:")
            for f in facts {
                lines.append("- \(f)")
            }
        }
        return lines.isEmpty ? "Nenhuma memória salva ainda." : lines.joined(separator: "\n")
    }
}
