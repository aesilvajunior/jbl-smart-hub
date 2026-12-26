import SwiftUI

struct HubDrawerView: View {
    @ObservedObject var coordinator: SmartHubCoordinator
    @Environment(\.dismiss) private var dismiss

    @State private var newReminder = ""
    @State private var newTask = ""

    private let soundOptions: [(id: String, label: String)] = [
        ("chuva", "Chuva"),
        ("lareira", "Lareira"),
        ("oceano", "Oceano"),
        ("ruido_branco", "Ruído branco"),
        ("relaxante", "Ambiente")
    ]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    // Rotinas rápidas
                    VStack(alignment: .leading, spacing: 10) {
                        Text("ROTINAS")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)

                        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                            routineCard(title: "Bom dia", subtitle: "Clima e resumo") {
                                dismiss()
                                coordinator.runRoutine("bom_dia")
                            }
                            routineCard(title: "Foco", subtitle: "Ruído suave · 25 min") {
                                dismiss()
                                coordinator.runRoutine("foco")
                            }
                            routineCard(title: "Boa noite", subtitle: "Chuva · 30 min") {
                                dismiss()
                                coordinator.runRoutine("boa_noite")
                            }
                            routineCard(title: "História", subtitle: "Conto curto relaxante") {
                                dismiss()
                                coordinator.runRoutine("historia")
                            }
                        }
                    }

                    // Sons ambientes
                    VStack(alignment: .leading, spacing: 10) {
                        Text("SONS AMBIENTES")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)

                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(soundOptions, id: \.id) { opt in
                                    let active = coordinator.ambientEngine.currentSound?.rawValue == opt.id
                                    Button {
                                        if active {
                                            coordinator.ambientEngine.stop()
                                        } else {
                                            _ = coordinator.ambientEngine.play(soundName: opt.id, durationMinutes: 30)
                                        }
                                    } label: {
                                        Text(opt.label)
                                            .font(.subheadline.weight(.medium))
                                            .padding(.horizontal, 14)
                                            .padding(.vertical, 8)
                                            .background(active ? Color.primary : Color.secondary.opacity(0.14), in: Capsule())
                                            .foregroundStyle(active ? Color(uiColor: .systemBackground) : Color.primary)
                                    }
                                }
                            }
                        }
                    }

                    // Lembretes
                    VStack(alignment: .leading, spacing: 10) {
                        Text("LEMBRETES")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)

                        VStack(spacing: 10) {
                            if coordinator.personalData.reminders.isEmpty {
                                Text("Sem lembretes ainda.")
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            } else {
                                ForEach(coordinator.personalData.reminders) { item in
                                    HStack(spacing: 10) {
                                        Button {
                                            coordinator.personalData.toggleReminder(item)
                                        } label: {
                                            Image(systemName: item.completed ? "checkmark.circle.fill" : "circle")
                                                .foregroundStyle(item.completed ? Color.primary : Color.secondary)
                                        }
                                        Text(item.dueText.isEmpty ? item.title : "\(item.title) · \(item.dueText)")
                                            .font(.subheadline)
                                            .strikethrough(item.completed)
                                            .foregroundStyle(item.completed ? .secondary : .primary)
                                        Spacer()
                                        Button {
                                            coordinator.personalData.deleteReminder(item)
                                        } label: {
                                            Image(systemName: "xmark")
                                                .font(.caption)
                                                .foregroundStyle(.secondary)
                                        }
                                    }
                                }
                            }

                            HStack(spacing: 8) {
                                TextField("Novo lembrete...", text: $newReminder)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 9)
                                    .background(Color.secondary.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
                                    .onSubmit { addReminder() }

                                Button(action: addReminder) {
                                    Image(systemName: "plus")
                                        .font(.subheadline.bold())
                                        .foregroundStyle(Color(uiColor: .systemBackground))
                                        .frame(width: 34, height: 34)
                                        .background(Color.primary, in: Circle())
                                }
                            }
                        }
                        .padding(14)
                        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18))
                    }

                    // Tarefas
                    VStack(alignment: .leading, spacing: 10) {
                        Text("TAREFAS")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)

                        VStack(spacing: 10) {
                            if coordinator.personalData.tasks.isEmpty {
                                Text("Sem tarefas ainda.")
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            } else {
                                ForEach(coordinator.personalData.tasks) { item in
                                    HStack(spacing: 10) {
                                        Button {
                                            coordinator.personalData.toggleTask(item)
                                        } label: {
                                            Image(systemName: item.completed ? "checkmark.circle.fill" : "circle")
                                                .foregroundStyle(item.completed ? Color.primary : Color.secondary)
                                        }
                                        Text(item.title)
                                            .font(.subheadline)
                                            .strikethrough(item.completed)
                                            .foregroundStyle(item.completed ? .secondary : .primary)
                                        Spacer()
                                        Button {
                                            coordinator.personalData.deleteTask(item)
                                        } label: {
                                            Image(systemName: "xmark")
                                                .font(.caption)
                                                .foregroundStyle(.secondary)
                                        }
                                    }
                                }
                            }

                            HStack(spacing: 8) {
                                TextField("Nova tarefa...", text: $newTask)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 9)
                                    .background(Color.secondary.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
                                    .onSubmit { addTask() }

                                Button(action: addTask) {
                                    Image(systemName: "plus")
                                        .font(.subheadline.bold())
                                        .foregroundStyle(Color(uiColor: .systemBackground))
                                        .frame(width: 34, height: 34)
                                        .background(Color.primary, in: Circle())
                                }
                            }
                        }
                        .padding(14)
                        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18))
                    }
                }
                .padding(20)
            }
            .navigationTitle("Seu dia")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Fechar") { dismiss() }
                }
            }
        }
    }

    private func routineCard(title: String, subtitle: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18))
        }
        .buttonStyle(.plain)
    }

    private func addReminder() {
        let t = newReminder.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        coordinator.personalData.addReminder(title: t)
        newReminder = ""
    }

    private func addTask() {
        let t = newTask.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        coordinator.personalData.addTask(title: t)
        newTask = ""
    }
}
