import SwiftUI

struct SegmentPanel:View {
    let map:PieceMap
    let parts:[SegmentInfo]
    let paused:Bool
    var live:Set<Int>? = nil
    @State private var grid = false
    @State private var zoom = 1
    @State private var focus = 0.0
    @State private var selected:Int?
    @State private var sort = 0
    var window:Range<Int> {
        let n = max(1,map.count/zoom)
        let first = Int(Double(map.count-n)*focus)
        return first..<(first+n)
    }
    var step:Int { max(1,(window.count+1599)/1600) }
    var sorted:[SegmentInfo] {
        parts.sorted { a,b in
            if sort == 1 { return a.command < b.command }
            if sort == 2 { return (a.speed ?? 0) > (b.speed ?? 0) }
            return a.start < b.start
        }
    }
    var body:some View {
        Section {
            Picker("布局",selection:$grid) { Text("文件偏移").tag(false);Text("分片网格").tag(true) }.pickerStyle(.segmented)
            GeometryReader { geo in
                let size = geo.size
                Canvas(rendersAsynchronously:true) { ctx,size in draw(&ctx,size) }
                    .contentShape(Rectangle())
                    .onTapGesture { p in select(p,size) }
                    .onContinuousHover { phase in if case .active(let p) = phase { select(p,size) } }
                    .accessibilityLabel("已完成 \(map.done) / \(map.count)")
            }.frame(height:grid ? 240 : 38)
            HStack {
                Label("完成",systemImage:"square.fill").foregroundStyle(.tint)
                Label(paused ? "暂停":"已分配",systemImage:"square.fill").foregroundStyle(.orange)
                if live == nil && !grid { Label("已写入",systemImage:"square.fill").foregroundStyle(.teal) }
                Label("未完成",systemImage:"square").foregroundStyle(.secondary)
            }.font(.caption)
            Picker("缩放",selection:$zoom) { ForEach([1,4,16,64,256],id:\.self) { Text("×\($0)").tag($0) } }
            if zoom > 1 { Slider(value:$focus).accessibilityLabel("偏移") }
            Text("#\(window.lowerBound) – \(window.upperBound-1) · 每单元最多 \(step) 块").font(.caption)
            if let i = selected,let r = map.span(i) {
                let written = parts.first { $0.index == i }?.written
                Text("#\(i) · \(r.lowerBound)…\(r.upperBound-1) B").font(Sea.technical)
                Text(map.complete(i) ? tr("completed") : written.map { Sea.percent(Double($0)/Double(r.count)) } ?? "未完成")
            }
            LabeledContent("完成 / 总块数",value:"\(map.done) / \(map.count)")
            LabeledContent("未完成",value:String(map.count-map.done))
            LabeledContent("标准分片",value:Metrics.size(map.width))
        }
        if live == nil { Section("内核已分配 Segment · \(parts.count)") {
            Picker("order",selection:$sort) { Text("偏移").tag(0);Text("CUID").tag(1);Text("速度").tag(2) }
            ForEach(sorted) { p in
                VStack(alignment:.leading,spacing:6) {
                    Text("#\(p.index) · CUID \(p.command)").bold()
                    if p.length > 0 {
                        ProgressView(value:min(1,Double(p.written)/Double(p.length)))
                        Text("\(p.start)…\(p.start+p.length-1) B")
                    }
                    Text(Metrics.size(p.written)+" / "+Metrics.size(p.length)+"   "+(p.speed.map(Sea.speed) ?? "—"))
                    Text("CUID 累计 "+Metrics.size(p.received))
                }.font(Sea.technical)
            }
        }
    } }
    func select(_ p:CGPoint,_ size:CGSize) {
        guard size.width > 0 else { return }
        if grid {
            let k = Int(p.y/6)*40+Int(p.x/size.width*40)
            selected = min(window.upperBound-1,window.lowerBound+k*step)
        } else {
            let a = map.span(window.lowerBound)!.lowerBound
            let b = map.span(window.upperBound-1)!.upperBound
            let ratio = min(0.999999999,max(0,p.x/size.width))
            selected = map.index(a+Int64(Double(b-a)*ratio))
        }
    }
    func draw(_ ctx:inout GraphicsContext,_ size:CGSize) {
        let range = window, strideSize = step
        let a = map.span(range.lowerBound)!.lowerBound
        let b = map.span(range.upperBound-1)!.upperBound
        func x(_ n:Int64) -> CGFloat { size.width*CGFloat(n-a)/CGFloat(b-a) }
        let assigned = Set((live ?? Set(parts.map(\.index))).filter { range.contains($0) }.map { ($0-range.lowerBound)/strideSize })
        for i in stride(from:range.lowerBound,to:range.upperBound,by:strideSize) {
            let end = min(range.upperBound,i+strideSize)
            let k = (i-range.lowerBound)/strideSize
            let ratio = Double(map.completed(i..<end))/Double(end-i)
            let x0 = x(map.span(i)!.lowerBound)
            let x1 = x(map.span(end-1)!.upperBound)
            let rect = grid ? CGRect(x:CGFloat(k%40)*size.width/40,y:CGFloat(k/40)*6,width:max(1,size.width/40-1),height:5) : CGRect(x:x0,y:0,width:x1-x0,height:size.height)
            let color = (grid || live != nil) && assigned.contains(k) ? Color.orange : ratio == 0 ? Color.gray.opacity(0.22) : Color.accentColor.opacity(0.25+0.75*ratio)
            ctx.fill(Path(rect),with:.color(color))
            if let selected,(i..<end).contains(selected) { ctx.stroke(Path(rect),with:.color(.primary),lineWidth:1) }
        }
        if !grid {
            for part in parts where range.contains(part.index) && part.length > 0 {
                let start = x(part.start)
                ctx.fill(Path(CGRect(x:start,y:0,width:max(1,x(part.start+part.length)-start),height:size.height)),with:.color(.orange.opacity(0.55)))
                ctx.fill(Path(CGRect(x:start,y:0,width:x(part.start+part.written)-start,height:size.height)),with:.color(.teal))
            }
        }
    }
}
