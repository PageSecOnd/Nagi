import SwiftUI
import UniformTypeIdentifiers

struct FileGlyph: View {
    let name: String
    private var symbol: String {
        let type = UTType(filenameExtension: (name as NSString).pathExtension) ?? .data
        if type.conforms(to: .image) { return "photo" }
        if type.conforms(to: .movie) { return "film" }
        if type.conforms(to: .audio) { return "waveform" }
        if type.conforms(to: .archive) { return "doc.zipper" }
        if type.conforms(to: .text) || type.conforms(to: .pdf) { return "doc.text" }
        return "doc"
    }
    var body: some View {
        Image(systemName: symbol).font(.title2).foregroundStyle(.blue)
            .frame(width: 42, height: 48).background(.blue.opacity(0.09), in: .rect(cornerRadius: 12))
            .accessibilityHidden(true)
    }
}

struct TaskList: View {
    @Environment(Library.self) private var library
    let completed: Bool
    @Binding var preview: URL?

    var body: some View {
        let rows = library.items.filter { ($0.phase == .completed) == completed }
        List {
            ForEach(completed ? rows.sorted { ($0.finished ?? $0.created) > ($1.finished ?? $1.created) } : rows) { item in
                TransferRow(item: item, preview: $preview)
                    .swipeActions(allowsFullSwipe: false) {
                        Button("forget", systemImage: "trash", role: .destructive) { library.forget(item) }
                        if item.phase.occupiesSlot || item.phase == .queued {
                            Button("cancel", systemImage: "xmark.circle") { library.cancel(item) }.tint(.orange)
                        }
                    }
            }
        }
        .listRowSpacing(12)
        .overlay {
            if rows.isEmpty {
                ContentUnavailableView {
                    Label(tr(completed ? "noHistory" : "noTasks"), systemImage: completed ? "checkmark.circle" : "arrow.down.to.line")
                } description: { Text(tr(completed ? "historyHint" : "addHint")) }
            }
        }
    }
}

struct TransferRow: View {
    @Environment(Library.self) private var library
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var detail = false
    let item: Download
    @Binding var preview: URL?

    @ViewBuilder private var control: some View {
        if item.phase == .running || item.phase == .seeding || item.phase == .queued {
            Button("pause", systemImage: "pause.fill") { library.pause(item) }
        } else if item.phase.canRetry {
            Button(tr(item.phase == .paused ? "resume" : "retry"), systemImage: "play.fill") { library.retry(item) }
        } else if item.phase == .completed && item.relativePath != nil {
            Button("preview", systemImage: "eye") { preview = Files.directory.appendingPathComponent(item.name) }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                if !typeSize.isAccessibilitySize { FileGlyph(name: item.name) }
                VStack(alignment: .leading, spacing: 4) {
                    Text(item.name).font(.headline).lineLimit(2).truncationMode(.middle)
                    Text(item.engine.title + " · " + (item.source.host ?? ""))
                        .lineLimit(1).font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                control.labelStyle(.iconOnly).buttonStyle(.glass)
            }
            if let torrent = item.manifest {
                Button(torrent.metadata ? tr(item.phase == .running ? "resolving" : item.phase.rawValue) : tr("btDetails")) { detail = true }
                    .buttonStyle(.borderless).disabled(torrent.metadata && item.source.scheme != "magnet")
                    .sheet(isPresented:$detail) {
                        if torrent.metadata {
                            NavigationStack {
                                Diagnostics(item:item,torrent:torrent)
                                    .toolbar {
                                        ToolbarItem(placement:.cancellationAction) { Button("close") { detail = false } }
                                    }
                            }
                            .onAppear { library.inspect(item.attempt,true) }
                            .onDisappear { library.inspect(item.attempt,false) }
                            .onChange(of:item.phase) { if item.phase == .choosing { detail = false } }
                        } else {
                            TorrentView(item:item, torrent:torrent)
                        }
                    }
            }
            if let date = item.finished {
                Text(Metrics.size(item.received) + " · " + date.formatted(date: .abbreviated, time: .shortened))
                if item.manifest == nil && item.relativePath == nil { Text("missing") }
            } else {
                if item.total > 0 {
                    ProgressView(value: min(1, max(0, Double(item.received) / Double(item.total))))
                } else if item.phase == .running { ProgressView().controlSize(.small) }
                let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout())
                layout {
                    Text(tr(library.snapshots[item.attempt]?.state == 1 && item.phase == .running ? "checking" : item.phase.rawValue)).foregroundStyle(.tint)
                    Spacer(minLength: 0)
                    Text(Metrics.size(item.received) + " / " + Metrics.size(item.total))
                }
                if item.phase == .running {
                    TimelineView(.periodic(from: .now, by: 1)) { _ in
                        let meter = library.meters[item.id]
                        let stale = ProcessInfo.processInfo.systemUptime - (meter?.time ?? 0) > 4
                        let rate = stale ? 0 : (meter?.rate ?? 0)
                        layout {
                            Text(Metrics.size(Int64(rate)) + "/s")
                            Spacer(minLength: 0)
                            Text(tr("eta") + " " + Metrics.duration(Metrics.eta(item.received, item.total, rate)))
                        }
                    }
                }
                if let issue = item.issue { Text(issue).foregroundStyle(.red) }
            }
        }
        .font(.subheadline).monospacedDigit().padding(.vertical, 8)
        .contextMenu {
            control
            if item.phase != .completed && item.phase != .cancelled {
                Button("cancel", systemImage: "xmark.circle") { library.cancel(item) }
            }
            Button("forget", systemImage: "trash", role: .destructive) { library.forget(item) }
        }
    }
}
