import WidgetKit
import ActivityKit
import SwiftUI

struct LiveLine: View {
    let state: NagiAttributes.ContentState
    var body: some View {
        VStack(alignment:.leading,spacing:7) {
            HStack {
                Text(state.name).lineLimit(1).truncationMode(.middle)
                Spacer()
                Text("↓ \(state.count) · " + state.rate)
            }.font(.headline)
            if let value = state.progress { ProgressView(value:value) }
            else { ProgressView().controlSize(.small) }
            HStack {
                Text(state.status)
                Text(state.sizes)
                Spacer()
                Text(state.eta)
            }.font(.caption).monospacedDigit()
        }
    }
}
@main
struct NagiLive: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for:NagiAttributes.self) { context in
            LiveLine(state:context.state).padding()
        } dynamicIsland: { context in
            let state = context.state
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) { Label("\(state.count)",systemImage:"arrow.down.circle") }
                DynamicIslandExpandedRegion(.trailing) { Text(state.rate).monospacedDigit() }
                DynamicIslandExpandedRegion(.center) { Text(state.status).font(.caption) }
                DynamicIslandExpandedRegion(.bottom) {
                    LiveLine(state:state).padding(.horizontal,4)
                }
            } compactLeading: {
                Image(systemName:"arrow.down.circle")
            } compactTrailing: {
                if state.island { Text(state.rate).font(.caption2).minimumScaleFactor(0.5) }
                else { Text("N") }
            } minimal: { Image(systemName:"arrow.down") }
        }
    }
}
