// UNVERIFIED: written on Linux, never compiled or run — requires macOS + Xcode
#if os(iOS)
import SwiftUI

/// Bounded, process-only diagnostics. Callers record outcomes, never destinations,
/// DNS names, full errors, configuration values or credentials.
@MainActor
final class ScopeJournal: ObservableObject {
    static let shared = ScopeJournal()
    enum Kind { case proxy, dns }
    struct Entry: Identifiable {
        let id = UUID()
        let date = Date()
        let kind: Kind
        let text: String
    }
    @Published private(set) var entries: [Entry] = []
    private var cleanup: Task<Void, Never>?

    func record(_ kind: Kind, _ text: String) {
        entries.insert(Entry(kind: kind, text: text), at: 0)
        if entries.count > 256 { entries.removeLast() }
        prune()
    }

    func clear(_ kind: Kind) {
        entries.removeAll { $0.kind == kind }
        prune()
    }

    func prune() {
        cleanup?.cancel()
        let seconds = UserDefaults.standard.integer(forKey: "scope.retention")
        guard seconds > 0 else { return }
        let cutoff = Date().addingTimeInterval(-Double(seconds))
        entries.removeAll { $0.date <= cutoff }
        guard let oldest = entries.last else { return }
        let delay = max(1, oldest.date.addingTimeInterval(Double(seconds)).timeIntervalSinceNow)
        cleanup = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(delay)) } catch { return }
            self?.prune()
        }
    }
}

struct ScopeLogView: View {
    let kind: ScopeJournal.Kind
    @ObservedObject private var journal = ScopeJournal.shared
    @Environment(\.scenePhase) private var phase
    @State private var confirm = false

    var body: some View {
        let entries = journal.entries.filter { $0.kind == kind }
        List {
            if kind == .dns {
                Section {
                    NavigationLink("Запрос DNS") { DNSLookupTool() }
                    NavigationLink("Проверка DNS") { DNSLeakTool() }
                } footer: {
                    Text("Здесь сохраняются итоги ручных проверок без адресов и доменных имён.")
                }
            } else {
                Section {
                    NavigationLink("Трафик и соединения") { AnalyzerScreen() }
                } footer: {
                    Text("В журнал попадают состояния туннеля, ошибки и проверки серверов.")
                }
            }
            Section {
                if entries.isEmpty {
                    Text("Событий пока нет").foregroundStyle(.secondary)
                }
                ForEach(entries) { entry in
                    VStack(alignment: .leading, spacing: 5) {
                        Text(entry.text)
                        Text(entry.date.formatted(date: .abbreviated, time: .standard))
                            .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    }
                }
            } header: {
                Text("События")
            } footer: {
                Text("До 256 событий за время работы приложения. После закрытия процесса журнал исчезнет.")
            }
        }
        .onAppear { journal.prune() }
        .onChange(of: phase) { if phase == .active { journal.prune() } }
        .navigationTitle(kind == .dns ? "DNS" : "Прокси")
        .toolbar {
            Button("Очистить", systemImage: "trash", role: .destructive) { confirm = true }
                .disabled(entries.isEmpty)
                .confirmationDialog("Очистить этот журнал?", isPresented: $confirm, titleVisibility: .visible) {
                    Button("Очистить", role: .destructive) { journal.clear(kind) }
                }
        }
    }
}
#endif
