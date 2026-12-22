import SwiftUI

struct RelayTab: View {
    private final class RelayUIState: ObservableObject {
        @Published var editingSource: DataSource?
        @Published var editingTask: RelayTask?
        @Published var isNewSource = false
        @Published var isNewTask = false
        @Published var editingVariableText: String = "data"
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
            HStack {
                Text(NSLocalizedString("Relay", comment: "")).font(.headline)
                Spacer()
                Toggle(NSLocalizedString("Enable Relay", comment: ""), isOn: $config.relayEnabled)
            }

            HStack {
                Text(NSLocalizedString("Data sources", comment: "")).font(.headline)
                Spacer()
                Button(NSLocalizedString("Add data source", comment: "")) { addSource() }
            }
            List {
                ForEach(config.dataSources) { source in
                    sourceRow(source)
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
                ForEach(config.relayTasks) { task in
                    taskRow(task)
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
        .sheet(item: $ui.editingSource) { _ in
            DataSourceEditView(
                draft: Binding(
                    get: { ui.editingSource ?? placeholderSource },
                    set: { ui.editingSource = $0 }
                ),
                variableText: Binding(
                    get: { ui.editingVariableText },
                    set: { ui.editingVariableText = $0 }
                ),
                isNew: ui.isNewSource,
                onCancel: { ui.editingSource = nil },
                onSave: { saveSource(ui.editingSource ?? placeholderSource, variableText: ui.editingVariableText) },
                onDelete: ui.isNewSource ? nil : { deleteEditingSource() }
            )
        }
        .sheet(item: $ui.editingTask) { _ in
            RelayTaskEditView(
                draft: Binding(
                    get: { ui.editingTask ?? placeholderTask },
                    set: { ui.editingTask = $0 }
                ),
                sources: config.dataSources,
                isNew: ui.isNewTask,
                onCancel: { ui.editingTask = nil },
                onSave: { saveTask(ui.editingTask ?? placeholderTask) },
                onDelete: ui.isNewTask ? nil : { deleteEditingTask() }
            )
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

    private var placeholderSource: DataSource {
        DataSource(name: "", resultVariable: ResultVariable("data")!)
    }

    private var placeholderTask: RelayTask {
        RelayTask(name: "")
    }

    private func deleteEditingSource() {
        guard let source = ui.editingSource else { return }
        let id = source.id
        ui.editingSource = nil
        deleteSource(config.dataSources.first(where: { $0.id == id }) ?? source)
    }

    private func deleteEditingTask() {
        guard let task = ui.editingTask else { return }
        let id = task.id
        ui.editingTask = nil
        config.relayTasks.removeAll { $0.id == id }
    }

    // MARK: - Rows

    private func sourceRow(_ source: DataSource) -> some View {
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
                Text(sourceSummary(source))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Text(sourceStatus(rt))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            HStack(spacing: 16) {
                Button {
                    scheduler.fetchNow(id: source.id)
                } label: {
                    Image(systemName: "arrow.triangle.2.circlepath")
                        .font(.system(size: 16))
                }
                .buttonStyle(.borderless)
                .help(NSLocalizedString("Fetch now", comment: ""))
                Button {
                    toggleSource(source)
                } label: {
                    Image(systemName: "power")
                        .font(.system(size: 16))
                        .foregroundStyle(source.enabled ? Color.green : Color.gray)
                }
                .buttonStyle(.borderless)
                .help(NSLocalizedString(source.enabled ? "Deactivate" : "Activate", comment: ""))
                Button {
                    editSource(source)
                } label: {
                    Image(systemName: "pencil")
                        .font(.system(size: 16))
                }
                .buttonStyle(.borderless)
                .help(NSLocalizedString("Edit", comment: ""))
                Button(role: .destructive) {
                    requestDeleteSource(source)
                } label: {
                    Image(systemName: "trash")
                        .font(.system(size: 16))
                        .foregroundStyle(.red)
                }
                .buttonStyle(.borderless)
            }
        }
    }

    private func taskRow(_ task: RelayTask) -> some View {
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
            }
            Spacer()
            HStack(spacing: 16) {
                Button {
                    scheduler.sendNow(id: task.id)
                } label: {
                    Image(systemName: "paperplane")
                        .font(.system(size: 16))
                }
                .buttonStyle(.borderless)
                .help(NSLocalizedString("Send now", comment: ""))
                Button {
                    toggleTask(task)
                } label: {
                    Image(systemName: "power")
                        .font(.system(size: 16))
                        .foregroundStyle(task.enabled ? Color.green : Color.gray)
                }
                .buttonStyle(.borderless)
                .help(NSLocalizedString(task.enabled ? "Deactivate" : "Activate", comment: ""))
                Button {
                    editTask(task)
                } label: {
                    Image(systemName: "pencil")
                        .font(.system(size: 16))
                }
                .buttonStyle(.borderless)
                .help(NSLocalizedString("Edit", comment: ""))
                Button(role: .destructive) {
                    requestDeleteTask(task)
                } label: {
                    Image(systemName: "trash")
                        .font(.system(size: 16))
                        .foregroundStyle(.red)
                }
                .buttonStyle(.borderless)
            }
        }
    }

    private func sourceSummary(_ source: DataSource) -> String {
        var parts = [
            source.resultVariable.rawValue,
            "\(source.pollInterval) \(NSLocalizedString(source.pollUnit.rawValue, comment: ""))"
        ]
        if !source.extractPath.isEmpty { parts.append(source.extractPath) }
        return parts.joined(separator: " | ")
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

    private func toggleSource(_ source: DataSource) {
        guard let index = config.dataSources.firstIndex(where: { $0.id == source.id }) else { return }
        config.dataSources[index].enabled.toggle()
    }

    private func toggleTask(_ task: RelayTask) {
        guard let index = config.relayTasks.firstIndex(where: { $0.id == task.id }) else { return }
        config.relayTasks[index].enabled.toggle()
    }

    private func editSource(_ source: DataSource) {
        guard let index = config.dataSources.firstIndex(where: { $0.id == source.id }) else { return }
        ui.isNewSource = false
        ui.editingVariableText = config.dataSources[index].resultVariable.rawValue
        ui.editingSource = config.dataSources[index]
    }

    private func editTask(_ task: RelayTask) {
        guard let index = config.relayTasks.firstIndex(where: { $0.id == task.id }) else { return }
        ui.isNewTask = false
        var seeded = config.relayTasks[index]
        let available = Set(config.dataSources.map(\.id))
        seeded.dataSourceIDs = seeded.dataSourceIDs.filter { available.contains($0) }
        ui.editingTask = seeded
    }

    private func requestDeleteSource(_ source: DataSource) {
        guard let index = config.dataSources.firstIndex(where: { $0.id == source.id }) else { return }
        ui.deleteSource = config.dataSources[index]
    }

    private func requestDeleteTask(_ task: RelayTask) {
        guard let index = config.relayTasks.firstIndex(where: { $0.id == task.id }) else { return }
        ui.deleteTask = config.relayTasks[index]
    }

    private func addSource() {
        ui.isNewSource = true
        ui.editingVariableText = "data"
        ui.editingSource = DataSource(
            name: NSLocalizedString("Untitled data source", comment: ""),
            resultVariable: ResultVariable("data")!
        )
    }

    private func addTask() {
        ui.isNewTask = true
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
    @Binding var draft: DataSource
    @Binding var variableText: String
    let isNew: Bool
    let onCancel: () -> Void
    let onSave: () -> Void
    let onDelete: (() -> Void)?

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section(NSLocalizedString("Data source", comment: "")) {
                    TextField(NSLocalizedString("Name", comment: ""), text: $draft.name)
                    TextField(NSLocalizedString("URL", comment: ""), text: $draft.url,
                              prompt: Text(NSLocalizedString("https://example.com/hook", comment: "")))
                        .textFieldStyle(.roundedBorder)
                    Picker(NSLocalizedString("Method", comment: ""), selection: $draft.method) {
                        ForEach(RelayHTTPMethod.allCases, id: \.self) { method in
                            Text(method.rawValue).tag(method)
                        }
                    }
                    .pickerStyle(.menu)
                }

                Section(NSLocalizedString("API key", comment: "")) {
                    SecureField(NSLocalizedString("API key", comment: ""), text: $draft.apiKey)
                        .textFieldStyle(.roundedBorder)
                    Text(NSLocalizedString("Only injected into {{@apiKey}} headers; never logged.", comment: ""))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Section {
                    ScrollView {
                        VStack(spacing: 6) {
                            ForEach(draft.headers.indices, id: \.self) { index in
                                HStack(spacing: 8) {
                                    TextField("", text: $draft.headers[index].key,
                                              prompt: Text(NSLocalizedString("Authorization", comment: "")))
                                        .textFieldStyle(.roundedBorder)
                                        .accessibilityLabel(Text(NSLocalizedString("Key", comment: "")))
                                    TextField("", text: $draft.headers[index].value,
                                              prompt: Text(NSLocalizedString("Bearer {{state}}", comment: "")))
                                        .textFieldStyle(.roundedBorder)
                                        .accessibilityLabel(Text(NSLocalizedString("Value", comment: "")))
                                    Button(role: .destructive) {
                                        draft.headers.remove(at: index)
                                    } label: {
                                        Image(systemName: "minus.circle.fill")
                                    }
                                    .buttonStyle(.borderless)
                                    .accessibilityLabel(Text(NSLocalizedString("Delete", comment: "")))
                                }
                            }
                        }
                        .padding(8)
                    }
                    .frame(maxWidth: .infinity, minHeight: 110, maxHeight: 110)
                    .background(
                        RoundedRectangle(cornerRadius: 8)
                            .fill(Color.secondary.opacity(0.08))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 8)
                            .stroke(Color.secondary.opacity(0.25), lineWidth: 1)
                    )
                } header: {
                    HStack(spacing: 8) {
                        Text(NSLocalizedString("Headers", comment: ""))
                        Button(NSLocalizedString("Add header", comment: "")) {
                            draft.headers.append(HeaderKV())
                        }
                    }
                }

                Section(NSLocalizedString("Result variable", comment: "")) {
                    TextField(NSLocalizedString("Result variable", comment: ""), text: $variableText,
                              prompt: Text("account"))
                        .textFieldStyle(.roundedBorder)
                    Text(NSLocalizedString("Letters, digits and underscore; start with a letter or underscore.", comment: ""))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    if ResultVariable(variableText) == nil {
                        Text(NSLocalizedString("Invalid result variable", comment: ""))
                            .font(.caption)
                            .foregroundStyle(.red)
                    }
                }

                Section(NSLocalizedString("Extract path", comment: "")) {
                    TextField(NSLocalizedString("Extract path", comment: ""), text: $draft.extractPath)
                        .textFieldStyle(.roundedBorder)
                    Text(NSLocalizedString("Dot path, empty = whole body", comment: ""))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Section(NSLocalizedString("Success condition", comment: "")) {
                    TextField(NSLocalizedString("Success condition", comment: ""), text: $draft.successCondition)
                        .textFieldStyle(.roundedBorder)
                    Text(NSLocalizedString("key = value", comment: ""))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Section(NSLocalizedString("Trim result", comment: "")) {
                    TextField(NSLocalizedString("Array path", comment: ""), text: $draft.trimPath,
                              prompt: Text(verbatim: "titles"))
                        .textFieldStyle(.roundedBorder)
                    TextField(NSLocalizedString("Keep first N items", comment: ""), value: $draft.trimMaxItems, format: .number)
                        .textFieldStyle(.roundedBorder)
                    TextField(NSLocalizedString("Keep only fields", comment: ""), text: $draft.trimKeepFields,
                              prompt: Text(verbatim: "titleId, name, displayImage"))
                        .textFieldStyle(.roundedBorder)
                    Text(NSLocalizedString("Dot path relative to the extracted value; empty disables trimming.", comment: ""))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text(NSLocalizedString("0 items = no limit; empty fields = keep all fields.", comment: ""))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    if draft.trimMaxItems < 0 {
                        Text(NSLocalizedString("Must be 0 or greater", comment: ""))
                            .font(.caption)
                            .foregroundStyle(.red)
                    }
                }

                Section(NSLocalizedString("Poll interval", comment: "")) {
                    // Plain Form row: an HStack{Text, Spacer, narrow TextField} here
                    // collapses the whole Form into a narrow right-aligned column.
                    TextField(NSLocalizedString("Poll interval", comment: ""), value: $draft.pollInterval, format: .number)
                        .textFieldStyle(.roundedBorder)
                    Picker(NSLocalizedString("Poll unit", comment: ""), selection: $draft.pollUnit) {
                        ForEach(PollUnit.allCases, id: \.self) { unit in
                            Text(NSLocalizedString(unit.rawValue, comment: "")).tag(unit)
                        }
                    }
                    .pickerStyle(.segmented)
                    if draft.pollInterval <= 0 {
                        Text(NSLocalizedString("Must be greater than 0", comment: ""))
                            .font(.caption)
                            .foregroundStyle(.red)
                    }
                    TextField(NSLocalizedString("Request timeout (seconds)", comment: ""), value: $draft.timeoutSeconds, format: .number)
                        .textFieldStyle(.roundedBorder)
                    if draft.timeoutSeconds <= 0 {
                        Text(NSLocalizedString("Must be greater than 0", comment: ""))
                            .font(.caption)
                            .foregroundStyle(.red)
                    }
                }

                Section {
                    Toggle(NSLocalizedString("Activate", comment: ""), isOn: $draft.enabled)
                }
            }

            HStack {
                if let onDelete {
                    Button(NSLocalizedString("Delete", comment: ""), role: .destructive) { onDelete() }
                }
                Spacer()
                Button(NSLocalizedString("Cancel", comment: "")) { onCancel() }
                Button(NSLocalizedString("Save", comment: "")) { onSave() }
                    .disabled(!canSave)
            }
            .padding([.top, .horizontal], 12)
        }
        .frame(width: 700, height: 900)
    }

    private var canSave: Bool {
        !draft.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !draft.url.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && ResultVariable(variableText) != nil
            && draft.pollInterval > 0
            && draft.timeoutSeconds > 0
            && draft.trimMaxItems >= 0
    }
}

// MARK: - Relay task editor

private struct RelayTaskEditView: View {
    @Binding var draft: RelayTask
    let sources: [DataSource]
    let isNew: Bool
    let onCancel: () -> Void
    let onSave: () -> Void
    let onDelete: (() -> Void)?

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section(NSLocalizedString("Relay task", comment: "")) {
                    TextField(NSLocalizedString("Name", comment: ""), text: $draft.name)
                    TextField(NSLocalizedString("URL", comment: ""), text: $draft.url,
                              prompt: Text(NSLocalizedString("https://example.com/hook", comment: "")))
                        .textFieldStyle(.roundedBorder)
                    Picker(NSLocalizedString("Method", comment: ""), selection: $draft.method) {
                        ForEach(RelayHTTPMethod.allCases, id: \.self) { method in
                            Text(method.rawValue).tag(method)
                        }
                    }
                    .pickerStyle(.menu)
                }

                Section {
                    ScrollView {
                        VStack(spacing: 6) {
                            ForEach(draft.headers.indices, id: \.self) { index in
                                HStack(spacing: 8) {
                                    TextField("", text: $draft.headers[index].key,
                                              prompt: Text(NSLocalizedString("Authorization", comment: "")))
                                        .textFieldStyle(.roundedBorder)
                                        .accessibilityLabel(Text(NSLocalizedString("Key", comment: "")))
                                    TextField("", text: $draft.headers[index].value,
                                              prompt: Text(NSLocalizedString("Bearer {{state}}", comment: "")))
                                        .textFieldStyle(.roundedBorder)
                                        .accessibilityLabel(Text(NSLocalizedString("Value", comment: "")))
                                    Button(role: .destructive) {
                                        draft.headers.remove(at: index)
                                    } label: {
                                        Image(systemName: "minus.circle.fill")
                                    }
                                    .buttonStyle(.borderless)
                                    .accessibilityLabel(Text(NSLocalizedString("Delete", comment: "")))
                                }
                            }
                        }
                        .padding(8)
                    }
                    .frame(maxWidth: .infinity, minHeight: 110, maxHeight: 110)
                    .background(
                        RoundedRectangle(cornerRadius: 8)
                            .fill(Color.secondary.opacity(0.08))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 8)
                            .stroke(Color.secondary.opacity(0.25), lineWidth: 1)
                    )
                } header: {
                    HStack(spacing: 8) {
                        Text(NSLocalizedString("Headers", comment: ""))
                        Button(NSLocalizedString("Add header", comment: "")) {
                            draft.headers.append(HeaderKV())
                        }
                    }
                }

                Section(NSLocalizedString("Body template", comment: "")) {
                    TextEditor(text: $draft.bodyTemplate)
                        .font(.system(.body, design: .monospaced))
                        .frame(height: 140)
                    Text(placeholderHint)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Section(NSLocalizedString("Heartbeat", comment: "")) {
                    // Same Form layout constraint as the poll interval row.
                    TextField(NSLocalizedString("Heartbeat (seconds)", comment: ""), value: $draft.heartbeatSeconds, format: .number)
                        .textFieldStyle(.roundedBorder)
                    Text(NSLocalizedString("Seconds between relay sends.", comment: ""))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    if draft.heartbeatSeconds <= 0 {
                        Text(NSLocalizedString("Must be greater than 0", comment: ""))
                            .font(.caption)
                            .foregroundStyle(.red)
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
                                Text("{{\(source.resultVariable.rawValue)}}")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                Image(systemName: "checkmark")
                                    .opacity(draft.dataSourceIDs.contains(source.id) ? 1 : 0)
                            }
                        }
                        .buttonStyle(.borderless)
                    }
                    if sources.isEmpty {
                        Text(NSLocalizedString("Create a data source first.", comment: ""))
                            .foregroundStyle(.secondary)
                    }
                }

                Section {
                    Toggle(NSLocalizedString("Activate", comment: ""), isOn: $draft.enabled)
                }
            }

            HStack {
                if let onDelete {
                    Button(NSLocalizedString("Delete", comment: ""), role: .destructive) { onDelete() }
                }
                Spacer()
                Button(NSLocalizedString("Cancel", comment: "")) { onCancel() }
                Button(NSLocalizedString("Save", comment: "")) { onSave() }
                    .disabled(!canSave)
            }
            .padding([.top, .horizontal], 12)
        }
        .frame(width: 700, height: 800)
    }

    private var placeholderHint: String {
        let vars = sources.filter { draft.dataSourceIDs.contains($0.id) }
            .map { "{{\($0.resultVariable.rawValue)}}" }
        return NSLocalizedString("Available placeholders:", comment: "")
            + (vars.isEmpty ? "" : " " + vars.joined(separator: " "))
    }

    private var canSave: Bool {
        !draft.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !draft.url.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !draft.dataSourceIDs.isEmpty
            && draft.heartbeatSeconds > 0
    }

    private func toggleSource(_ id: UUID) {
        if draft.dataSourceIDs.contains(id) {
            draft.dataSourceIDs.removeAll { $0 == id }
        } else {
            draft.dataSourceIDs.append(id)
        }
    }
}
