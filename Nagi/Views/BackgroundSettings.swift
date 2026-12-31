import SwiftUI
import ActivityKit
import UserNotifications

struct BackgroundSettings: View {
    @Environment(Library.self) var library
    @AppStorage("continued") var continued = false
    @AppStorage("lowPower") var power = false
    @AppStorage("live") var live = false
    @AppStorage("island") var island = false
    @AppStorage("showName") var showName = false
    @AppStorage("failureNotify") var failure = false
    var body: some View {
        @Bindable var library = library
        Form {
            Section {
                Toggle("continued",isOn:$continued).disabled(!Continuation.shared.registered)
                Toggle("lowPower",isOn:$power).disabled(!continued)
            } footer: { Text("systemHint") }
            #if NAGI_ENABLE_LIVE_ACTIVITY
            Section {
                Toggle("live",isOn:$live).disabled(!ActivityAuthorizationInfo().areActivitiesEnabled)
                Toggle("island",isOn:$island).disabled(!live)
                Toggle("showName",isOn:$showName).disabled(!live)
            }
            #endif
            Toggle("notify",isOn:Binding(get:{ library.notifications },set:{ enabled in
                if enabled { Task { await library.allowNotifications() } } else { library.notifications = false }
            }))
            Toggle("failureNotify",isOn:$failure).onChange(of:failure) { _,on in
                if on { Task { failure = (try? await UNUserNotificationCenter.current().requestAuthorization(options:[.alert,.sound])) == true } }
            }
            Button("恢复默认值") { continued = false;power = false;live = false;island = false;showName = false;failure = false;library.notifications = false }
        }.navigationTitle("backgroundSettings")
        .onDisappear { Continuation.shared.refresh(library,force:true) }
    }
}
