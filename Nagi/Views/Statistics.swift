import SwiftUI
import Charts

struct RateChart:View {
    let trace:Telemetry
    @State private var seconds = 60
    @State private var marker:Date?
    @State private var metric = 0
    var values:[Point] {
        guard let last = trace.points.last else { return [] }
        let a = trace.points.filter { last.date.timeIntervalSince($0.date) <= Double(seconds) }
        let step = max(1,a.count/300)
        return stride(from:0,to:a.count,by:step).compactMap { i in
            a[i..<min(a.count,i+step)].max { $0.down < $1.down }
        }
    }
    var body:some View {
        let data = values
        Section {
            Picker("时间范围",selection:$seconds) {
                ForEach([30,60,300,900,3600],id:\.self) { Text($0 == 30 ? "30 s" : "\($0/60) min").tag($0) }
            }.pickerStyle(.segmented)
            Picker("指标",selection:$metric) {
                Text("速度 · B/s").tag(0)
                if data.contains(where:{$0.connections != nil}) { Text("连接").tag(1) }
                if data.contains(where:{$0.progress != nil}) { Text("进度 %").tag(2) }
            }
            if trace.samples > 0 {
                LabeledContent("采样平均 / 峰值",value:Sea.speed(Int64(trace.mean))+" / "+Sea.speed(trace.peak))
            }
            if data.isEmpty { Text("等待传输样本").foregroundStyle(.secondary) }
            else {
                Chart {
                    ForEach(data) { p in
                        if metric == 0 {
                            LineMark(x:.value("t",p.date),y:.value("B/s",p.down),series:.value("s","d\(p.series)")).foregroundStyle(by:.value("方向","↓"))
                            LineMark(x:.value("t",p.date),y:.value("B/s",p.up),series:.value("s","u\(p.series)")).foregroundStyle(by:.value("方向","↑"))
                        } else if metric == 1,let c = p.connections {
                            LineMark(x:.value("t",p.date),y:.value("n",c),series:.value("s",p.series))
                        } else if metric == 2,let v = p.progress {
                            LineMark(x:.value("t",p.date),y:.value("%",v*100),series:.value("s",p.series))
                        }
                    }
                    if let marker { RuleMark(x:.value("t",marker)).foregroundStyle(.secondary) }
                }.chartForegroundStyleScale(["↓":Color.accentColor,"↑":Color.teal])
                .chartXSelection(value:$marker).frame(height:180)
                .chartOverlay { proxy in
                    GeometryReader { geo in
                        Color.clear.allowsHitTesting(false).onContinuousHover { phase in
                            if case .active(let p) = phase,let frame = proxy.plotFrame { marker = proxy.value(atX:p.x-geo[frame].minX) }
                            else { marker = nil }
                        }
                    }
                }
                if let marker,let p = data.min(by:{ abs($0.date.timeIntervalSince(marker)) < abs($1.date.timeIntervalSince(marker)) }) {
                    Text(p.date.formatted(date:.omitted,time:.standard)+" ↓ "+Sea.speed(p.down)+" ↑ "+Sea.speed(p.up)).font(.caption).monospacedDigit()
                }
            }
        }
    }
}
struct Statistics:View {
    @Environment(Library.self) var lib
    @State var period = 0
    var traffic:Traffic { lib.traffic }
    var cal:Calendar { .current }
    var bins:[Date:Volume] {
        var result = [Date:Volume]()
        for (day,v) in traffic.ledger.days {
            let k = cal.dateInterval(of:[Calendar.Component.day,.weekOfYear,.month][period],for:day)?.start ?? day
            result[k,default:Volume()].add(v.down,v.up)
        }
        return result
    }
    func aggregate(_ component:Calendar.Component?) -> Volume {
        let start = component.flatMap { cal.dateInterval(of:$0,for:.now)?.start } ?? Date.distantPast
        return traffic.ledger.days.reduce(into:Volume()) { v,p in if p.key >= start { v.add(p.value.down,p.value.up) } }
    }
    func row(_ name:String,_ v:Volume) -> some View {
        LabeledContent(name,value:"↓ "+Metrics.size(v.down)+"   ↑ "+Metrics.size(v.up)).monospacedDigit()
    }
    var body:some View {
        let all = aggregate(nil)
        let chart = bins
        let done = lib.items.filter { $0.phase == .completed }.count
        let failed = lib.items.filter { $0.phase == .failed }.count
        List {
            Summary()
            RateChart(trace:traffic.live)
            Section {
                row("本次会话",traffic.session)
                row("今日",aggregate(.day))
                row("本周",aggregate(.weekOfYear))
                row("本月",aggregate(.month))
                row("累计",all)
                if all.down > 0 { LabeledContent("ratio",value:String(format:"%.3f",Double(all.up)/Double(all.down))) }
                LabeledContent("文件数",value:String(lib.files.count))
                if done+failed > 0 { LabeledContent("成功率（已完成及失败记录）",value:Sea.percent(Double(done)/Double(done+failed))) }
            } footer: { Text("从 \(traffic.ledger.since.formatted()) 起统计引擎报告的传输字节，不含协议开销。中断或后台挂起时可能缺少样本。") }
            Section {
                Picker("周期",selection:$period) { Text("日").tag(0);Text("周").tag(1);Text("月").tag(2) }.pickerStyle(.segmented)
                Chart(chart.keys.sorted().suffix(32),id:\.self) { date in
                    BarMark(x:.value("日期",date,unit:.day),y:.value("B",chart[date]?.down ?? 0)).foregroundStyle(.tint)
                    BarMark(x:.value("日期",date,unit:.day),y:.value("B",chart[date]?.up ?? 0)).foregroundStyle(.teal)
                }.frame(height:160)
            }
            Section("引擎、文件类型与网络 · 下载占比") {
                ForEach(traffic.ledger.groups.keys.sorted(),id:\.self) { key in
                    if let v = traffic.ledger.groups[key] {
                        row(tr(key)+" · "+Sea.percent(all.down > 0 ? Double(v.down)/Double(all.down) : nil),v)
                    }
                }
            }
        }
    }
}
