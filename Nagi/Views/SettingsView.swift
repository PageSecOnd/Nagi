import SwiftUI

struct SettingsView:View {
    @Environment(Library.self) var lib
    @AppStorage("theme") var theme = 0
    @AppStorage("accent") var accent = 0
    @State var query = ""
    @State var space = "—"
    @State var clear = false
    func show(_ s:String) -> Bool { query.isEmpty || s.localizedStandardContains(query) }
    var body:some View {
        @Bindable var lib = lib
        Form {
            Section("通用") {
                if show("外观 主题 颜色") {
                    NavigationLink { appearance } label: { Label("外观",systemImage:"circle.lefthalf.filled") }
                }
                if show("下载 引擎 任务 并发") {
                    NavigationLink {
                        Form {
                            EnginePicker(selection:$lib.engineChoice)
                            Stepper(value:$lib.limit,in:1...8) { LabeledContent("concurrency",value:String(lib.limit)) }
                            Text("autoHint")
                            Button("恢复默认值") { lib.engineChoice = .automatic;lib.limit = 3 }
                        }.navigationTitle("下载")
                    } label: { Label("下载",systemImage:"arrow.down.circle") }
                }
                if show("HTTP HTTPS aria2 连接 分段 限速 重试 User-Agent") {
                    NavigationLink { AriaSettingsView() } label: { Label("HTTP 与 HTTPS",systemImage:"globe") }
                }
                if show("BitTorrent DHT PEX 分享率 GeoIP 做种") {
                    NavigationLink { P2PSettings() } label: { Label("BitTorrent",systemImage:"point.3.connected.trianglepath.dotted") }
                }
                if show("Tracker 服务器") { NavigationLink { TrackerEditor(list:$lib.policy.trackers) } label: { Label("Tracker",systemImage:"server.rack") } }
            }
            Section {
                if show("网络 蜂窝 低数据") {
                    NavigationLink {
                        Form {
                            Toggle("cellular",isOn:$lib.policy.cellular)
                            Toggle("cellSeed",isOn:$lib.policy.cellularSeed)
                            Toggle("lowData",isOn:$lib.policy.constrained)
                            Toggle("awake",isOn:$lib.policy.awake)
                            LabeledContent("network",value:tr(lib.network))
                            Button("恢复默认值") { lib.policy.cellular = true;lib.policy.cellularSeed = false;lib.policy.constrained = false;lib.policy.awake = false }
                        }.navigationTitle("网络")
                    } label: { Label("网络",systemImage:"wifi") }
                }
                if show("后台活动 通知 实时活动 灵动岛") {
                    NavigationLink { BackgroundSettings() } label: { Label("后台、通知与实时活动",systemImage:"bell") }
                }
                if show("文件 存储 缩略图") {
                    NavigationLink {
                        Form {
                            LabeledContent("folder",value:"Documents/Downloads")
                            LabeledContent("可用空间",value:space)
                            Button("清空缩略图缓存") { Thumb.cache.removeAllObjects() }
                        }.task { space = await Sea.space() }.navigationTitle("文件与存储")
                    } label: { Label("文件与存储",systemImage:"folder") }
                }
                if show("统计 隐私 数据") {
                    NavigationLink {
                        Form {
                            Text("流量按本地日期聚合。导出事件仅包含时间和类别。")
                            Button("清空流量统计",role:.destructive) { clear = true }
                                .confirmationDialog("清空流量统计？",isPresented:$clear) {
                                    Button("清空",role:.destructive) { lib.traffic.ledger = Ledger();lib.traffic.session = Volume();lib.traffic.flush() }
                                }
                        }.navigationTitle("统计与隐私")
                    } label: { Label("统计与隐私",systemImage:"hand.raised") }
                }
            }
            if show("关于 Nagi 版本 内核 许可证 GitHub") {
                Section("关于 Nagi") {
                    LabeledContent("version",value:Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "—")
                    LabeledContent("Build",value:Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "—")
                    LabeledContent("kernel",value:Aria2DownloadEngine.version)
                    Link("GitHub · Nagi",destination:URL(string:"https://github.com/PageSecOnd/Nagi")!)
                    Link("开源许可 · aria2 / OpenSSL",destination:URL(string:"https://github.com/PageSecOnd/Nagi/blob/feature/nagi-0.6.0/Vendor/README.md")!)
                }
            }
        }.searchable(text:$query)
    }
    var appearance:some View {
        Form {
            Picker("外观",selection:$theme) { Text("跟随系统").tag(0);Text("浅色").tag(1);Text("深色").tag(2) }
            Picker("强调色",selection:$accent) {
                ForEach(Sea.accents.indices,id:\.self) { n in
                    Label { Text(["海蓝","青绿","靛蓝","橙色","粉色","系统蓝"][n]) } icon: { Image(systemName:"circle.fill").foregroundStyle(Sea.accents[n]) }.tag(n)
                }
            }.pickerStyle(.inline)
            Button("恢复默认值") { theme = 0;accent = 0 }
        }.navigationTitle("外观")
    }
}
