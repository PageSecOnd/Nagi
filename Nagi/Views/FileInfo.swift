import SwiftUI
import CryptoKit
import AVFoundation
import UniformTypeIdentifiers

struct MediaFacts:Sendable {
    var fields = [String:String]()
    static func load(_ url:URL) async -> Self {
        var f = Self()
        if let v = try? url.resourceValues(forKeys:[.creationDateKey,.contentModificationDateKey,.fileSizeKey]) {
            f.fields["创建日期"] = v.creationDate?.formatted()
            f.fields["修改时间"] = v.contentModificationDate?.formatted()
            f.fields["大小"] = Metrics.size(Int64(v.fileSize ?? -1))
        }
        guard ["音频","视频"].contains(Sea.category(url.lastPathComponent)) else { return f }
        let asset = AVURLAsset(url:url)
        if let duration = try? await asset.load(.duration),duration.seconds.isFinite {
            f.fields["时长"] = Metrics.duration(Int(exactly:duration.seconds.rounded()))
        }
        for kind in [AVMediaType.video,.audio] {
            let tracks = (try? await asset.loadTracks(withMediaType:kind)) ?? []
            for (n,t) in tracks.prefix(8).enumerated() {
                let key = (kind == .video ? "视频":"音轨")+" \(n+1)"
                if let desc = try? await t.load(.formatDescriptions).first {
                    let code = CMFormatDescriptionGetMediaSubType(desc)
                    f.fields[key] = String(decoding:[24,16,8,0].map { UInt8(truncatingIfNeeded:code >> $0) },as:UTF8.self)
                }
                if kind == .video {
                    if let s = try? await t.load(.naturalSize) { f.fields["分辨率"] = "\(Int(s.width)) × \(Int(s.height))" }
                    if let fps = try? await t.load(.nominalFrameRate),fps > 0 { f.fields["FPS"] = fps.formatted() }
                    if let characteristics = try? await t.load(.mediaCharacteristics), characteristics.contains(.containsHDRVideo) { f.fields["HDR"] = "HDR" }
                }
            }
        }
        return f
    }
}
@MainActor @Observable final class DigestJob {
    var progress = 0.0
    var value = ""
    var job:Task<Void,Never>?
    func compute(_ url:URL,_ long:Bool) {
        progress = 0;value = ""
        job = Task.detached(priority:.utility) { [weak self] in
            do {
                let size = Files.size(url)
                let start = try url.resourceValues(forKeys:[.contentModificationDateKey]).contentModificationDate
                let handle = try FileHandle(forReadingFrom:url)
                defer { try? handle.close() }
                var a = SHA256(), b = SHA512(), read:Int64 = 0
                while let chunk = try handle.read(upToCount:1024*1024),!chunk.isEmpty {
                    try Task.checkCancellation()
                    if long { b.update(data:chunk) } else { a.update(data:chunk) }
                    read += Int64(chunk.count)
                    if read % (16*1024*1024) == 0 { await self?.update(Double(read)/Double(max(1,size))) }
                }
                guard size == read, try url.resourceValues(forKeys:[.contentModificationDateKey]).contentModificationDate == start else { throw CocoaError(.fileReadCorruptFile) }
                let bytes = long ? Array(b.finalize()) : Array(a.finalize())
                await self?.finish(bytes.map { String(format:"%02x",$0) }.joined())
            } catch { await self?.finish(Task.isCancelled ? "" : error.localizedDescription) }
        }
    }
    func update(_ n:Double) { progress = min(1,n) }
    func finish(_ s:String) { job = nil;value = s }
}
struct FileInfo:View {
    let url:URL
    @Environment(Library.self) var lib
    @State var facts = MediaFacts()
    @State var hash = DigestJob()
    @State var expected = ""
    @State var long = false
    var body:some View {
        Section {
            Text(url.lastPathComponent).textSelection(.enabled)
            LabeledContent("类型",value:Sea.category(url.lastPathComponent)+" · "+url.pathExtension)
            LabeledContent("MIME",value:UTType(filenameExtension:url.pathExtension)?.preferredMIMEType ?? "—")
            Text(url.path).font(Sea.technical).textSelection(.enabled)
            if let task = lib.items.first(where:{$0.local?.path == url.path}) {
                LabeledContent("来源",value:task.engine.title+" · "+Privacy.origin(task.source))
                Text(task.id.uuidString).font(Sea.technical)
            }
            ForEach(facts.fields.keys.sorted(),id:\.self) { key in LabeledContent(key,value:facts.fields[key] ?? "") }
        }.task(id:url) { facts = await MediaFacts.load(url) }
        Section("校验") {
            Picker("算法",selection:$long) { Text("SHA-256").tag(false);Text("SHA-512").tag(true) }
                .disabled(hash.job != nil).onChange(of:long) { hash.value = "" }
            TextField("预期校验值（可选）",text:$expected).textInputAutocapitalization(.never).autocorrectionDisabled()
            if let job = hash.job {
                ProgressView(value:hash.progress)
                Button("cancel") { job.cancel() }
            } else { Button("计算校验值") { hash.compute(url,long) } }
            if !hash.value.isEmpty {
                Text(hash.value).font(Sea.technical).textSelection(.enabled)
                if !expected.isEmpty && hash.value.count == (long ? 128:64) {
                    Text(hash.value == expected.trimmingCharacters(in:.whitespacesAndNewlines).lowercased() ? "匹配":"不匹配")
                }
            }
        }.onDisappear { hash.job?.cancel() }
    }
}
