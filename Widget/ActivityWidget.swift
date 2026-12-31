import WidgetKit
import ActivityKit
import SwiftUI

struct LiveLine: View {
    let state: NagiAttributes.ContentState
    var stale:Bool
    var body: some View {
        VStack(alignment:.leading,spacing:7) {
            HStack {
                Image(systemName:state.paused == true ? "pause.circle" : "doc.badge.arrow.up").foregroundStyle(.cyan)
                Text(state.name).lineLimit(1).truncationMode(.middle)
                Spacer()
                if !stale { Text("↓ \(state.count) · " + state.rate).monospacedDigit() }
            }.font(.headline)
            if let value = state.progress { ProgressView(value:value) }
            else { ProgressView().controlSize(.small) }
            HStack {
                Text(stale ? "等待更新" : state.status)
                Text(state.sizes)
                Spacer()
                if let value = state.progress { Text(value,format:.percent) }
                if !stale { Text(state.eta) }
                if let id = state.taskID,!stale {
                    Button(intent:TransferIntent(id,state.paused == true)) {
                        Image(systemName:state.paused == true ? "play.fill" : "pause.fill")
                    }.buttonStyle(.bordered)
                }
            }.font(.caption).monospacedDigit()
        }
    }
}
@main
struct NagiLive: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for:NagiAttributes.self) { context in
            LiveLine(state:context.state,stale:context.isStale).padding()
        } dynamicIsland: { context in
            let state = context.state
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) { Label("\(state.count)",systemImage:"arrow.down.circle") }
                DynamicIslandExpandedRegion(.trailing) { Text(context.isStale ? "—" : state.rate).monospacedDigit() }
                DynamicIslandExpandedRegion(.center) { Text(context.isStale ? "等待更新" : state.status).font(.caption) }
                DynamicIslandExpandedRegion(.bottom) {
                    LiveLine(state:state,stale:context.isStale).padding(.horizontal,4)
                }
            } compactLeading: {
                Image(systemName:"arrow.down.circle")
            } compactTrailing: {
                if state.island { Text(context.isStale ? "—" : state.rate).font(.caption2).minimumScaleFactor(0.5) }
                else { Text("N") }
            } minimal: { Image(systemName:"arrow.down") }
        }
    }
}
