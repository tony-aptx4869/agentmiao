import SwiftUI

@main
struct AgentMiaoApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate

    var body: some Scene {
        Settings {
            SettingsView(
                config: appDelegate.config,
                tabModel: appDelegate.settingsTabModel,
                requestsUI: appDelegate.requestsUIState,
                scheduler: appDelegate.relayScheduler,
                onInstallHooks: { appDelegate.installHooks() }
            )
        }
    }
}
