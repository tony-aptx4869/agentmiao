import SwiftUI

/// Uses ObservableObject instead of @State because the SwiftUIMacros plugin
/// is unreliable in some build environments.
final class SettingsTabModel: ObservableObject {
    enum Tab: String {
        case general, headers, requests, relay
    }
    @Published var selectedTab: Tab = .general
}

final class RequestsUIState: ObservableObject {
    @Published var editingRequest: WebRequestRule?
    @Published var isNewRequest = false
    @Published var showSchemeManager = false
}

private func triggerLabel(_ mode: TriggerMode) -> String {
    switch mode {
    case .state:     return NSLocalizedString("State change", comment: "")
    case .heartbeat: return NSLocalizedString("Heartbeat", comment: "")
    case .both:      return NSLocalizedString("State + heartbeat", comment: "")
    }
}

struct SettingsView: View {
    @ObservedObject var config: ConfigStore
    @ObservedObject var tabModel: SettingsTabModel
    @ObservedObject var requestsUI: RequestsUIState
    let scheduler: RelayScheduler
    let onInstallHooks: () -> Void

    var body: some View {
        TabView(selection: $tabModel.selectedTab) {
            GeneralTab(config: config, onInstallHooks: onInstallHooks)
                .tabItem {
                    Label(NSLocalizedString("General", comment: ""), systemImage: "gear")
                }
                .tag(SettingsTabModel.Tab.general)

            HeadersTab(config: config)
                .tabItem {
                    Label(NSLocalizedString("Headers", comment: ""), systemImage: "list.bullet.rectangle")
                }
                .tag(SettingsTabModel.Tab.headers)

            RequestsTab(config: config, ui: requestsUI)
                .tabItem {
                    Label(NSLocalizedString("Requests", comment: ""), systemImage: "doc.plaintext")
                }
                .tag(SettingsTabModel.Tab.requests)

            RelayTab(config: config, scheduler: scheduler)
                .tabItem {
                    Label(NSLocalizedString("Relay", comment: ""), systemImage: "network")
                }
                .tag(SettingsTabModel.Tab.relay)
        }
        .onChange(of: tabModel.selectedTab) { old, new in
            AppLogger.shared.log(.ui, "settings tab: \(old.rawValue) -> \(new.rawValue)")
        }
        .padding()
        .frame(width: 620, height: 520)
    }
}

// MARK: - General

private struct GeneralTab: View {
    @ObservedObject var config: ConfigStore
    let onInstallHooks: () -> Void

    var body: some View {
        Form {
            Section("Webhook") {
                Toggle("Enable Push", isOn: $config.pushEnabled)
                Text("Web requests are configured in the Requests tab.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Button("Install/Update WorkBuddy Hooks…", action: onInstallHooks)
            }

            Section("Heartbeat") {
                HStack {
                    Text("Heartbeat interval (seconds)")
                    Spacer()
                    TextField("", value: $config.heartbeatInterval, format: .number)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 80)
                        .multilineTextAlignment(.trailing)
                }
                Text("Used when a request has no heartbeat interval.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - Common headers

private struct HeadersTab: View {
    @ObservedObject var config: ConfigStore

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Common headers are applied to every request.")
                .font(.caption)
                .foregroundStyle(.secondary)
            List {
                ForEach(config.headers.indices, id: \.self) { index in
                    HStack {
                        TextField("Key", text: $config.headers[index].key, prompt: Text("Authorization"))
                            .textFieldStyle(.roundedBorder)
                        TextField("Value", text: $config.headers[index].value, prompt: Text("Bearer {{state}}"))
                            .textFieldStyle(.roundedBorder)
                        Button(role: .destructive) {
                            config.headers.remove(at: index)
                        } label: {
                            Image(systemName: "minus.circle.fill")
                        }
                        .buttonStyle(.borderless)
                    }
                }
            }
            HStack {
                Button("Add Header") {
                    config.headers.append(HeaderKV())
                }
                Spacer()
            }
            Text("Header values support the same placeholders as the body.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal)
    }
}

// MARK: - Request list

private struct RequestsTab: View {
    private final class DeleteState: ObservableObject {
        @Published var rule: WebRequestRule?
    }

    @ObservedObject var config: ConfigStore
    @ObservedObject var ui: RequestsUIState
    @StateObject private var deleteState = DeleteState()

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Requests").font(.headline)
                Spacer()
                Button("Manage schemes") { ui.showSchemeManager = true }
                Button("Add request") { addRequest() }
            }

            List {
                ForEach(config.webRequests) { rule in
                    HStack(alignment: .top, spacing: 8) {
                        Circle()
                            .fill(rule.isEnabled ? Color.green : Color.gray)
                            .frame(width: 8, height: 8)
                            .padding(.top, 5)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(rule.name.isEmpty ? NSLocalizedString("Untitled request", comment: "") : rule.name)
                            Text("\(rule.method.rawValue) \(rule.url.isEmpty ? NSLocalizedString("No URL", comment: "") : rule.url)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Text(summary(rule))
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        HStack(spacing: 16) {
                            Button {
                                toggleEnabled(rule)
                            } label: {
                                Image(systemName: "power")
                                    .font(.system(size: 16))
                                    .foregroundStyle(rule.isEnabled ? Color.green : Color.gray)
                            }
                            .buttonStyle(.borderless)
                            .help(NSLocalizedString(rule.isEnabled ? "Deactivate" : "Activate", comment: ""))
                            Button {
                                ui.isNewRequest = false
                                ui.editingRequest = rule
                            } label: {
                                Image(systemName: "pencil")
                                    .font(.system(size: 16))
                            }
                            .buttonStyle(.borderless)
                            .help(NSLocalizedString("Edit", comment: ""))
                            Button(role: .destructive) {
                                deleteState.rule = rule
                            } label: {
                                Image(systemName: "trash")
                                    .font(.system(size: 16))
                                    .foregroundStyle(.red)
                            }
                            .buttonStyle(.borderless)
                        }
                    }
                }
                .onDelete { offsets in
                    guard let index = offsets.first, index < config.webRequests.count else { return }
                    deleteState.rule = config.webRequests[index]
                }
            }
            .overlay {
                if config.webRequests.isEmpty {
                    Text("No requests").foregroundStyle(.secondary)
                }
            }
        }
        .padding(.horizontal)
        .sheet(isPresented: $ui.showSchemeManager) {
            IconSchemesView(schemes: $config.iconSchemes, requests: $config.webRequests) {
                ui.showSchemeManager = false
            }
        }
        .sheet(item: $ui.editingRequest) { _ in
            RequestEditView(
                draft: Binding(
                    get: { ui.editingRequest ?? placeholderRequest },
                    set: { ui.editingRequest = $0 }
                ),
                schemes: config.iconSchemes,
                isNew: ui.isNewRequest,
                onCancel: { ui.editingRequest = nil },
                onSave: { saveEditing() },
                onDelete: ui.isNewRequest ? nil : { deleteEditing() }
            )
        }
        .alert(Text(NSLocalizedString("Delete request?", comment: "")), isPresented: Binding(
            get: { deleteState.rule != nil },
            set: { if !$0 { deleteState.rule = nil } }
        ), presenting: deleteState.rule) { rule in
            Button(NSLocalizedString("Cancel", comment: ""), role: .cancel) {
                deleteState.rule = nil
            }
            .keyboardShortcut(.defaultAction)
            Button(NSLocalizedString("Delete", comment: ""), role: .destructive) {
                delete(rule)
            }
        } message: { _ in
            Text(NSLocalizedString("Delete request message", comment: ""))
        }
    }

    private var placeholderRequest: WebRequestRule {
        WebRequestRule(name: "", url: "", iconSchemeID: config.iconSchemes.first?.id ?? UUID())
    }

    private func addRequest() {
        ui.isNewRequest = true
        ui.editingRequest = WebRequestRule(
            name: NSLocalizedString("New request", comment: ""),
            url: "",
            iconSchemeID: config.iconSchemes.first?.id ?? UUID()
        )
    }

    private func saveEditing() {
        guard let rule = ui.editingRequest else { return }
        if ui.isNewRequest {
            config.webRequests.append(rule)
        } else if let index = config.webRequests.firstIndex(where: { $0.id == rule.id }) {
            config.webRequests[index] = rule
        }
        ui.editingRequest = nil
    }

    private func deleteEditing() {
        guard let rule = ui.editingRequest else { return }
        config.webRequests.removeAll { $0.id == rule.id }
        ui.editingRequest = nil
    }

    private func toggleEnabled(_ rule: WebRequestRule) {
        guard let index = config.webRequests.firstIndex(where: { $0.id == rule.id }) else { return }
        config.webRequests[index].isEnabled.toggle()
    }

    private func delete(_ rule: WebRequestRule) {
        config.webRequests.removeAll { $0.id == rule.id }
    }

    private func summary(_ rule: WebRequestRule) -> String {
        let states = rule.boundStates.map { $0.localizedName }.sorted().joined(separator: ", ")
        let interval = rule.heartbeatInterval.map { "\($0)s" } ?? NSLocalizedString("general", comment: "")
        return "\(states) | \(triggerLabel(rule.trigger)) | \(interval)"
    }
}

// MARK: - Request editor

private struct RequestEditView: View {
    @Binding var draft: WebRequestRule
    let schemes: [IconScheme]
    let isNew: Bool
    let onCancel: () -> Void
    let onSave: () -> Void
    let onDelete: (() -> Void)?

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section("Request") {
                    TextField("Request name", text: $draft.name)
                    TextField("URL", text: $draft.url, prompt: Text("https://example.com/hook"))
                        .textFieldStyle(.roundedBorder)
                    Picker("Method", selection: $draft.method) {
                        ForEach(HTTPMethod.allCases, id: \.self) { method in
                            Text(method.rawValue).tag(method)
                        }
                    }
                    .pickerStyle(.menu)
                }

                Section("Icon scheme") {
                    if schemes.isEmpty {
                        Text("No icon schemes")
                            .foregroundStyle(.secondary)
                    } else {
                        Picker("Icon scheme", selection: $draft.iconSchemeID) {
                            ForEach(schemes) { scheme in
                                Text(scheme.name).tag(scheme.id)
                            }
                        }
                        .pickerStyle(.menu)
                    }
                    Text("Used for {{state_icon}} only.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Section("Bound states") {
                    ForEach(AgentState.allCases, id: \.self) { state in
                        Toggle(state.localizedName, isOn: stateBinding(state))
                    }
                    if draft.boundStates.isEmpty {
                        Text("At least one state is required")
                            .font(.caption)
                            .foregroundStyle(.red)
                    }
                }

                Section("Trigger") {
                    Picker("Trigger", selection: $draft.trigger) {
                        ForEach(TriggerMode.allCases, id: \.self) { mode in
                            Text(triggerLabel(mode)).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)
                }

                Section("Heartbeat") {
                    TextField("", text: intervalBinding, prompt: Text("Leave empty to use general"))
                        .textFieldStyle(.roundedBorder)
                }

                Section {
                    ScrollView {
                        VStack(spacing: 6) {
                            ForEach(draft.headers.indices, id: \.self) { index in
                                HStack(spacing: 8) {
                                    TextField("", text: $draft.headers[index].key, prompt: Text("Authorization"))
                                        .textFieldStyle(.roundedBorder)
                                        .accessibilityLabel(Text("Key"))
                                    TextField("", text: $draft.headers[index].value, prompt: Text("Bearer {{state}}"))
                                        .textFieldStyle(.roundedBorder)
                                        .accessibilityLabel(Text("Value"))
                                    Button(role: .destructive) {
                                        draft.headers.remove(at: index)
                                    } label: {
                                        Image(systemName: "minus.circle.fill")
                                    }
                                    .buttonStyle(.borderless)
                                    .accessibilityLabel(Text("Delete"))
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
                        Text("Headers")
                        Button("Add header") {
                            draft.headers.append(HeaderKV())
                        }
                    }
                }

                Section("Body") {
                    TextEditor(text: $draft.bodyTemplate)
                        .font(.system(.body, design: .monospaced))
                        .frame(height: 110)
                    if draft.method == .GET {
                        Text("GET requests do not include a body.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Text("Placeholders: {{state}}, {{state_icon}}, {{timestamp}}, {{session_id}}, {{message}}")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            HStack {
                if let onDelete {
                    Button("Delete", role: .destructive) { onDelete() }
                }
                Spacer()
                Button("Cancel") { onCancel() }
                Button("Save") { onSave() }
                    .disabled(!canSave)
            }
            .padding([.top, .horizontal], 12)
        }
        .frame(width: 700, height: 800)
    }

    private var intervalBinding: Binding<String> {
        Binding(
            get: { draft.heartbeatInterval.map(String.init) ?? "" },
            set: { newValue in
                let trimmed = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
                guard let value = Int(trimmed), value > 0 else {
                    draft.heartbeatInterval = nil
                    return
                }
                draft.heartbeatInterval = value
            }
        )
    }

    private var canSave: Bool {
        !draft.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !draft.url.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !draft.boundStates.isEmpty
            && !schemes.isEmpty
            && schemes.contains { $0.id == draft.iconSchemeID }
    }

    private func stateBinding(_ state: AgentState) -> Binding<Bool> {
        Binding(
            get: { draft.boundStates.contains(state) },
            set: { enabled in
                var updated = draft
                if enabled {
                    updated.boundStates.insert(state)
                } else {
                    updated.boundStates.remove(state)
                }
                draft = updated
            }
        )
    }
}

// MARK: - Icon schemes

private struct IconSchemesView: View {
    @Binding var schemes: [IconScheme]
    @Binding var requests: [WebRequestRule]
    let onDone: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Icon schemes").font(.headline)
                Spacer()
                Button("Add scheme") { addScheme() }
                Button("Done") { onDone() }
            }

            List {
                ForEach(schemes.indices, id: \.self) { index in
                    VStack(alignment: .leading, spacing: 6) {
                        TextField("Scheme name", text: $schemes[index].name)
                            .textFieldStyle(.roundedBorder)
                        VStack(spacing: 6) {
                            HStack {
                                Text("🟢 WORKING")
                                    .frame(width: 112, alignment: .leading)
                                TextField("Working icon", text: $schemes[index].working)
                            }
                            HStack {
                                Text("🔵 AVAILABLE")
                                    .frame(width: 112, alignment: .leading)
                                TextField("Available icon", text: $schemes[index].available)
                            }
                            HStack {
                                Text("🟡 QUESTION")
                                    .frame(width: 112, alignment: .leading)
                                TextField("Question icon", text: $schemes[index].question)
                            }
                        }
                        .textFieldStyle(.roundedBorder)
                        HStack {
                            Spacer()
                            Button(role: .destructive) {
                                deleteScheme(id: schemes[index].id)
                            } label: {
                                Label("Delete scheme", systemImage: "trash")
                            }
                            .disabled(schemes.count <= 1)
                        }
                    }
                    .padding(.vertical, 4)
                }
            }
            Text("Each scheme provides the three values used by {{state_icon}}.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding()
        .frame(width: 580, height: 460)
    }

    private func addScheme() {
        schemes.append(IconScheme(name: NSLocalizedString("New scheme", comment: ""), working: "green.png", available: "blue.png", question: "yellow.png"))
    }

    private func deleteScheme(id: UUID) {
        guard schemes.count > 1 else { return }
        schemes.removeAll { $0.id == id }
        let fallback = schemes.first?.id ?? UUID()
        for index in requests.indices where requests[index].iconSchemeID == id {
            requests[index].iconSchemeID = fallback
        }
    }
}
