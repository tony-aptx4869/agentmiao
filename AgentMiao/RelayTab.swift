import SwiftUI

struct RelayTab: View {
    private final class RelayUIState: ObservableObject {
        @Published var editingSource: DataSource?
        @Published var editingTask: RelayTask?
        @Published var deleteSource: DataSource?
        @Published var deleteTask: RelayTask?
        @Published var referencedTasks: String?
        @Published var validationTitle = NSLocalizedString("Invalid template", comment: "")
        @Published var validationMessage: String?
        @Published var refreshTick = Date()
    }

    @ObservedObject var config: ConfigStore
    let scheduler: RelayScheduler
    @StateObject private var ui = RelayUIState()

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Toggle(NSLocalizedString("Enable Relay", comment: ""), isOn: $config.relayEnabled)

            HStack {
                Text(NSLocalizedString("Data sources", comment: "")).font(.headline)
                Spacer()
                Button(NSLocalizedString("Add data source", comment: "")) { addSource() }
            }
            List {
                ForEach(config.dataSources.indices, id: \.self) { index in
                    sourceRow(config.dataSources[index], index: index)
                }
            }
            .frame(minHeight: 120)
            .overlay {
                if config.dataSources.isEmpty {
                    Text(NSLocalizedString("No data sources", comment: "")).foregroundStyle(.secondary)
                }
            }

            HStack {
                Text(NSLocalizedString("Relay tasks", comment: "")).font(.headline)
                Spacer()
                Button(NSLocalizedString("Add task", comment: "")) { addTask() }
            }
            List {
                ForEach(config.relayTasks.indices, id: \.self) { index in
                    taskRow(config.relayTasks[index], index: index)
                }
            }
            .frame(minHeight: 110)
            .overlay {
                if config.relayTasks.isEmpty {
                    Text(NSLocalizedString("No relay tasks", comment: "")).foregroundStyle(.secondary)
                }
            }
        }
        .padding(.horizontal)
        .onReceive(Timer.publish(every: 1, on: .main, in: .common).autoconnect()) { ui.refreshTick = $0 }
        .sheet(item: $ui.editingSource) { source in
            DataSourceEditView(initial: source, onCancel: { ui.editingSource = nil }) { draft, variableText in
                saveSource(draft, variableText: variableText)
            }
        }
        .sheet(item: $ui.editingTask) { task in
            RelayTaskEditView(initial: task, sources: config.dataSources, onCancel: { ui.editingTask = nil }) { draft in
                saveTask(draft)
            }
        }
        .alert(Text(NSLocalizedString("Delete data source?", comment: "")), isPresented: Binding(
            get: { ui.deleteSource != nil },
            set: { if !$0 { ui.deleteSource = nil } }
        ), presenting: ui.deleteSource) { source in
            Button(NSLocalizedString("Cancel", comment: ""), role: .cancel) {
                ui.deleteSource = nil
            }
            .keyboardShortcut(.defaultAction)
            Button(NSLocalizedString("Delete", comment: ""), role: .destructive) {
                deleteSource(source)
            }
        } message: { _ in
            Text(NSLocalizedString("Delete data source message", comment: ""))
        }
        .alert(Text(NSLocalizedString("Delete task?", comment: "")), isPresented: Binding(
            get: { ui.deleteTask != nil },
            set: { if !$0 { ui.deleteTask = nil } }
        ), presenting: ui.deleteTask) { task in
            Button(NSLocalizedString("Cancel", comment: ""), role: .cancel) {
                ui.deleteTask = nil
            }
            .keyboardShortcut(.defaultAction)
            Button(NSLocalizedString("Delete", comment: ""), role: .destructive) {
                config.relayTasks.removeAll { $0.id == task.id }
                ui.deleteTask = nil
            }
        } message: { _ in
            Text(NSLocalizedString("Delete task message", comment: ""))
        }
        .alert(Text(NSLocalizedString("Delete data source?", comment: "")), isPresented: Binding(
            get: { ui.referencedTasks != nil },
            set: { if !$0 { ui.referencedTasks = nil } }
        ), presenting: ui.referencedTasks) { _ in
            Button(NSLocalizedString("OK", comment: ""), role: .cancel) {
                ui.referencedTasks = nil
            }
            .keyboardShortcut(.defaultAction)
        } message: { text in
            Text(text)
        }
        .alert(Text(NSLocalizedString(ui.validationTitle, comment: "")), isPresented: Binding(
            get: { ui.validationMessage != nil },
            set: { if !$0 { ui.validationMessage = nil } }
        ), presenting: ui.validationMessage) { _ in
            Button(NSLocalizedString("OK", comment: ""), role: .cancel) {
                ui.validationMessage = nil
                ui.editingSource = nil
                ui.editingTask = nil
            }
            .keyboardShortcut(.defaultAction)
        } message: { text in
            Text(text)
        }
    }

    // MARK: - Rows

    private func sourceRow(_ source: DataSource, index: Int) -> some View {
        let rt = scheduler.runtime(for: source.id)
        _ = ui.refreshTick
        return HStack(alignment: .top, spacing: 8) {
            Circle()
                .fill(source.enabled ? Color.green : Color.gray)
                .frame(width: 8, height: 8)
                .padding(.top, 5)
            VStack(alignment: .leading, spacing: 3) {
                Text(source.name.isEmpty ? NSLocalizedString("Untitled data source", comment: "") : source.name)
                Text("\(source.method.rawValue) \(source.url.isEmpty ? NSLocalizedString("No URL", comment: "") : source.url)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text("\(source.resultVariable.rawValue) | \(source.pollInterval) \(NSLocalizedString(source.pollUnit.rawValue, comment: "")) | \(source.extractPath)")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Text(sourceStatus(rt))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Button(NSLocalizedString("Fetch now", comment: "")) {
                    scheduler.fetchNow(id: source.id)
                }
                .buttonStyle(.borderless)
                .font(.caption2)
            }
            Spacer()
            HStack(spacing: 16) {
                Button {
                    config.dataSources[index].enabled.toggle()
                } label: {
                    Image(systemName: "power")
                        .font(.system(size: 16))
                        .foregroundStyle(source.enabled ? Color.green : Color.gray)
                }
                .buttonStyle(.borderless)
                .help(NSLocalizedString(source.enabled ? "Deactivate" : "Activate", comment: ""))
                Button {
                    ui.editingSource = source
                } label: {
                    Image(systemName: "pencil")
                        .font(.system(size: 16))
                }
                .buttonStyle(.borderless)
                .help(NSLocalizedString("Edit", comment: ""))
                Button(role: .destructive) {
                    ui.deleteSource = source
                } label: {
                    Image(systemName: "trash")
                        .font(.system(size: 16))
                        .foregroundStyle(.red)
                }
                .buttonStyle(.borderless)
            }
        }
    }

    private func taskRow(_ task: RelayTask, index: Int) -> some View {
        let rt = scheduler.taskRuntime(for: task.id)
        _ = ui.refreshTick
        return HStack(alignment: .top, spacing: 8) {
            Circle()
                .fill(task.enabled ? Color.green : Color.gray)
                .frame(width: 8, height: 8)
                .padding(.top, 5)
            VStack(alignment: .leading, spacing: 3) {
                Text(task.name.isEmpty ? NSLocalizedString("Untitled task", comment: "") : task.name)
                Text("\(task.method.rawValue) \(task.url.isEmpty ? NSLocalizedString("No URL", comment: "") : task.url)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text("\(task.heartbeatSeconds)s | \(task.dataSourceIDs.count) \(NSLocalizedString("Data sources", comment: ""))")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Text(taskStatus(rt))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Button(NSLocalizedString("Send now", comment: "")) {
                    scheduler.sendNow(id: task.id)
                }
                .buttonStyle(.borderless)
                .font(.caption2)
            }
            Spacer()
            HStack(spacing: 16) {
                Button {
                    config.relayTasks[index].enabled.toggle()
                } label: {
                    Image(systemName: "power")
                        .font(.system(size: 16))
                        .foregroundStyle(task.enabled ? Color.green : Color.gray)
                }
                .buttonStyle(.borderless)
                .help(NSLocalizedString(task.enabled ? "Deactivate" : "Activate", comment: ""))
                Button {
                    ui.editingTask = task
                } label: {
                    Image(systemName: "pencil")
                        .font(.system(size: 16))
                }
                .buttonStyle(.borderless)
                .help(NSLocalizedString("Edit", comment: ""))
                Button(role: .destructive) {
                    ui.deleteTask = task
                } label: {
                    Image(systemName: "trash")
                        .font(.system(size: 16))
                        .foregroundStyle(.red)
                }
                .buttonStyle(.borderless)
            }
        }
    }

    private func sourceStatus(_ rt: DataSourceRuntime?) -> String {
        var parts = ["\(NSLocalizedString("Last success", comment: "")): \(formatDate(rt?.lastSuccessAt))"]
        if let error = rt?.lastError, rt?.isFailed == true {
            parts.append(error)
        }
        if (rt?.backoffLevel ?? 0) > 0 {
            parts.append(NSLocalizedString("Backing off", comment: ""))
        }
        if rt?.authBlocked == true {
            parts.append(NSLocalizedString("Auth blocked", comment: ""))
        }
        return parts.joined(separator: " | ")
    }

    private func taskStatus(_ rt: RelayTaskRuntime?) -> String {
        var parts = ["\(NSLocalizedString("Last sent", comment: "")): \(formatDate(rt?.lastSentAt))"]
        if let status = rt?.lastStatus {
            parts.append("\(NSLocalizedString("Last status", comment: "")): \(status)")
        }
        return parts.joined(separator: " | ")
    }

    private func formatDate(_ date: Date?) -> String {
        guard let date else { return NSLocalizedString("Never", comment: "") }
        let df = DateFormatter()
        df.dateStyle = .short
        df.timeStyle = .medium
        return df.string(from: date)
    }

    // MARK: - Actions

    private func addSource() {
        let variable = ResultVariable("data")!
        ui.editingSource = DataSource(
            name: NSLocalizedString("Untitled data source", comment: ""),
            resultVariable: variable
        )
    }

    private func addTask() {
        ui.editingTask = RelayTask(name: NSLocalizedString("Untitled task", comment: ""))
    }

    private func deleteSource(_ source: DataSource) {
        ui.deleteSource = nil
        let referencing = config.relayTasks.filter { $0.dataSourceIDs.contains(source.id) }
        if !referencing.isEmpty {
            let names = referencing.map { $0.name.isEmpty ? NSLocalizedString("Untitled task", comment: "") : $0.name }
            ui.referencedTasks = String(
                format: NSLocalizedString("Referenced by tasks: %@", comment: ""),
                names.joined(separator: ", ")
            )
            return
        }
        config.dataSources.removeAll { $0.id == source.id }
    }

    private func saveSource(_ draft: DataSource, variableText: String) {
        guard let variable = ResultVariable(variableText) else {
            showValidation(title: NSLocalizedString("Invalid template", comment: ""),
                           message: NSLocalizedString("Result variable", comment: ""))
            return
        }
        do {
            try TemplateEngine.validate(draft.url, allowed: [])
        } catch let error as TemplateEngineError {
            if case .illegalVariable = error {
                showValidation(title: NSLocalizedString("Invalid @apiKey location", comment: ""),
                               message: error.description)
            } else {
                showValidation(title: NSLocalizedString("Invalid template", comment: ""),
                               message: error.description)
            }
            return
        } catch {
            showValidation(title: NSLocalizedString("Invalid template", comment: ""),
                           message: error.localizedDescription)
            return
        }
        for header in draft.headers {
            do {
                try TemplateEngine.validateHeaderTemplate(header.value)
            } catch let error as TemplateEngineError {
                if case .illegalVariable = error {
                    showValidation(title: NSLocalizedString("Invalid @apiKey location", comment: ""),
                                   message: error.description)
                } else {
                    showValidation(title: NSLocalizedString("Invalid template", comment: ""),
                                   message: "\(header.key): \(error.description)")
                }
                return
            } catch {
                showValidation(title: NSLocalizedString("Invalid template", comment: ""),
                               message: error.localizedDescription)
                return
            }
            let usesAPIKey = (try? TemplateEngine.parse(header.value))?.contains { token in
                if case .variable(let name) = token { return name == "@apiKey" }
                return false
            } ?? false
            if usesAPIKey && draft.apiKey.isEmpty {
                showValidation(title: NSLocalizedString("API key is empty", comment: ""),
                               message: NSLocalizedString("Empty API key reference", comment: ""))
                return
            }
        }
        var saved = draft
        saved.resultVariable = variable
        if let index = config.dataSources.firstIndex(where: { $0.id == saved.id }) {
            config.dataSources[index] = saved
        } else {
            config.dataSources.append(saved)
        }
        ui.editingSource = nil
    }

    private func saveTask(_ draft: RelayTask) {
        let linked = config.dataSources.filter { draft.dataSourceIDs.contains($0.id) }
        let variables = linked.map(\.resultVariable.rawValue)
        let allowed = Set(variables)
        if allowed.count < variables.count {
            showValidation(title: NSLocalizedString("Duplicate variable in task", comment: ""),
                           message: variables.joined(separator: ", "))
            return
        }
        do {
            try TemplateEngine.validate(draft.url, allowed: [])
            try TemplateEngine.validate(draft.bodyTemplate, allowed: allowed)
            for header in draft.headers {
                try TemplateEngine.validate(header.value, allowed: [])
            }
        } catch let error as TemplateEngineError {
            switch error {
            case .illegalVariable:
                showValidation(title: NSLocalizedString("Invalid @apiKey location", comment: ""),
                               message: error.description)
            case .unknownVariable:
                showValidation(title: NSLocalizedString("Unlinked variable", comment: ""),
                               message: error.description)
            default:
                showValidation(title: NSLocalizedString("Invalid template", comment: ""),
                               message: error.description)
            }
            return
        } catch {
            showValidation(title: NSLocalizedString("Invalid template", comment: ""),
                           message: error.localizedDescription)
            return
        }
        if let index = config.relayTasks.firstIndex(where: { $0.id == draft.id }) {
            config.relayTasks[index] = draft
        } else {
            config.relayTasks.append(draft)
        }
        ui.editingTask = nil
    }

    private func showValidation(title: String, message: String) {
        ui.validationTitle = title
        ui.validationMessage = message
    }
}

// MARK: - Data source editor

private struct DataSourceEditView: View {
    private final class DraftState: ObservableObject {
        @Published var draft: DataSource
        @Published var variableText: String
        init(_ source: DataSource) {
            draft = source
            variableText = source.resultVariable.rawValue
        }
    }

    @StateObject private var state: DraftState
    let onCancel: () -> Void
    let onSave: (DataSource, String) -> Void

    init(initial: DataSource, onCancel: @escaping () -> Void,
         onSave: @escaping (DataSource, String) -> Void) {
        _state = StateObject(wrappedValue: DraftState(initial))
        self.onCancel = onCancel
        self.onSave = onSave
    }

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section(NSLocalizedString("Data sources", comment: "")) {
                    TextField(NSLocalizedString("Name", comment: ""), text: $state.draft.name)
                    TextField(NSLocalizedString("URL", comment: ""), text: $state.draft.url)
                        .textFieldStyle(.roundedBorder)
                    Picker(NSLocalizedString("Method", comment: ""), selection: $state.draft.method) {
                        ForEach(RelayHTTPMethod.allCases, id: \.self) { method in
                            Text(method.rawValue).tag(method)
                        }
                    }
                    .pickerStyle(.menu)
                }

                Section(NSLocalizedString("API key", comment: "")) {
                    SecureField(NSLocalizedString("API key", comment: ""), text: $state.draft.apiKey)
                }

                RelayHeaderEditor(headers: $state.draft.headers)

                Section(NSLocalizedString("Result variable", comment: "")) {
                    TextField(NSLocalizedString("Result variable", comment: ""), text: $state.variableText)
                        .textFieldStyle(.roundedBorder)
                }
                Section(NSLocalizedString("Extract path", comment: "")) {
                    TextField(NSLocalizedString("Extract path", comment: ""), text: $state.draft.extractPath)
                        .textFieldStyle(.roundedBorder)
                }
                Section(NSLocalizedString("Success condition", comment: "")) {
                    TextField(NSLocalizedString("Success condition", comment: ""), text: $state.draft.successCondition)
                        .textFieldStyle(.roundedBorder)
                }
                Section(NSLocalizedString("Poll interval", comment: "")) {
                    HStack {
                        Text(NSLocalizedString("Poll interval", comment: ""))
                        Spacer()
                        TextField("", value: $state.draft.pollInterval, format: .number)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 80)
                            .multilineTextAlignment(.trailing)
                    }
                    Picker(NSLocalizedString("Poll unit", comment: ""), selection: $state.draft.pollUnit) {
                        ForEach(PollUnit.allCases, id: \.self) { unit in
                            Text(NSLocalizedString(unit.rawValue, comment: "")).tag(unit)
                        }
                    }
                    .pickerStyle(.segmented)
                }
                Section {
                    Toggle(NSLocalizedString("Activate", comment: ""), isOn: $state.draft.enabled)
                }
            }

            HStack {
                Spacer()
                Button(NSLocalizedString("Cancel", comment: "")) { onCancel() }
                Button(NSLocalizedString("Save", comment: "")) { onSave(state.draft, state.variableText) }
                    .disabled(!canSave)
            }
            .padding([.top, .horizontal], 12)
        }
        .frame(width: 620, height: 720)
    }

    private var canSave: Bool {
        !state.draft.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !state.draft.url.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && ResultVariable(state.variableText) != nil
            && state.draft.pollInterval > 0
    }
}

// MARK: - Relay task editor

private struct RelayTaskEditView: View {
    private final class DraftState: ObservableObject {
        @Published var draft: RelayTask
        init(_ task: RelayTask) { draft = task }
    }

    @StateObject private var state: DraftState
    let sources: [DataSource]
    let onCancel: () -> Void
    let onSave: (RelayTask) -> Void

    init(initial: RelayTask, sources: [DataSource], onCancel: @escaping () -> Void,
         onSave: @escaping (RelayTask) -> Void) {
        var seeded = initial
        let available = Set(sources.map(\.id))
        seeded.dataSourceIDs = initial.dataSourceIDs.filter { available.contains($0) }
        _state = StateObject(wrappedValue: DraftState(seeded))
        self.sources = sources
        self.onCancel = onCancel
        self.onSave = onSave
    }

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section(NSLocalizedString("Relay tasks", comment: "")) {
                    TextField(NSLocalizedString("Name", comment: ""), text: $state.draft.name)
                    TextField(NSLocalizedString("URL", comment: ""), text: $state.draft.url)
                        .textFieldStyle(.roundedBorder)
                    Picker(NSLocalizedString("Method", comment: ""), selection: $state.draft.method) {
                        ForEach(RelayHTTPMethod.allCases, id: \.self) { method in
                            Text(method.rawValue).tag(method)
                        }
                    }
                    .pickerStyle(.menu)
                }

                RelayHeaderEditor(headers: $state.draft.headers)

                Section(NSLocalizedString("Body template", comment: "")) {
                    TextEditor(text: $state.draft.bodyTemplate)
                        .font(.system(.body, design: .monospaced))
                        .frame(height: 140)
                }

                Section(NSLocalizedString("Heartbeat (seconds)", comment: "")) {
                    HStack {
                        Text(NSLocalizedString("Heartbeat (seconds)", comment: ""))
                        Spacer()
                        TextField("", value: $state.draft.heartbeatSeconds, format: .number)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 80)
                            .multilineTextAlignment(.trailing)
                    }
                }

                Section(NSLocalizedString("Linked data sources", comment: "")) {
                    ForEach(sources) { source in
                        Button {
                            toggleSource(source.id)
                        } label: {
                            HStack {
                                Text(source.name.isEmpty ? NSLocalizedString("Untitled data source", comment: "") : source.name)
                                Spacer()
                                Text(source.resultVariable.rawValue)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                Image(systemName: "checkmark")
                                    .opacity(state.draft.dataSourceIDs.contains(source.id) ? 1 : 0)
                            }
                        }
                        .buttonStyle(.borderless)
                    }
                    if sources.isEmpty {
                        Text(NSLocalizedString("No data sources", comment: ""))
                            .foregroundStyle(.secondary)
                    }
                }

                Section {
                    Toggle(NSLocalizedString("Activate", comment: ""), isOn: $state.draft.enabled)
                }
            }

            HStack {
                Spacer()
                Button(NSLocalizedString("Cancel", comment: "")) { onCancel() }
                Button(NSLocalizedString("Save", comment: "")) { onSave(state.draft) }
                    .disabled(!canSave)
            }
            .padding([.top, .horizontal], 12)
        }
        .frame(width: 640, height: 720)
    }

    private var canSave: Bool {
        !state.draft.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !state.draft.url.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !state.draft.dataSourceIDs.isEmpty
            && state.draft.heartbeatSeconds > 0
    }

    private func toggleSource(_ id: UUID) {
        if state.draft.dataSourceIDs.contains(id) {
            state.draft.dataSourceIDs.removeAll { $0 == id }
        } else {
            state.draft.dataSourceIDs.append(id)
        }
    }
}

// MARK: - Header rows

private struct RelayHeaderEditor: View {
    @Binding var headers: [HeaderKV]

    var body: some View {
        Section {
            ForEach(headers.indices, id: \.self) { index in
                HStack(spacing: 8) {
                    TextField("", text: $headers[index].key, prompt: Text(NSLocalizedString("Key", comment: "")))
                        .textFieldStyle(.roundedBorder)
                        .accessibilityLabel(Text(NSLocalizedString("Key", comment: "")))
                    TextField("", text: $headers[index].value, prompt: Text(NSLocalizedString("Value", comment: "")))
                        .textFieldStyle(.roundedBorder)
                        .accessibilityLabel(Text(NSLocalizedString("Value", comment: "")))
                    Button(role: .destructive) {
                        headers.remove(at: index)
                    } label: {
                        Image(systemName: "minus.circle.fill")
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel(Text(NSLocalizedString("Delete", comment: "")))
                }
            }
        } header: {
            HStack(spacing: 8) {
                Text(NSLocalizedString("Headers", comment: ""))
                Button(NSLocalizedString("Add Header", comment: "")) {
                    headers.append(HeaderKV())
                }
            }
        }
    }
}
