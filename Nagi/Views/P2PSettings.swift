import SwiftUI
import UniformTypeIdentifiers

struct TrackerEditor: View {
    @Binding var list: [String]
    @State var input = ""
    @State var address = ""
    @State var pick = false
    @Environment(Library.self) var library
    func merge(_ text: String) {
        let values = Policy.parse(text)
        if values.isEmpty { library.message = tr("invalid") }
        list = Policy.parse((list + values).joined(separator:" "))
        input = ""
    }
    var body: some View {
        Form {
            TextField("Tracker URL",text:$input,axis:.vertical).textInputAutocapitalization(.never).autocorrectionDisabled()
            PasteButton(payloadType:String.self) { merge($0.joined(separator:"\n")) }
            Button("add") { merge(input) }.disabled(input.isEmpty)
            Button("import") { pick = true }
            TextField("https://",text:$address).textInputAutocapitalization(.never)
            Button("update") {
                guard let url = Links.parse(address) else { return }
                Task {
                    do {
                        let (tmp,response) = try await URLSession.shared.download(from:url)
                        guard (response as? HTTPURLResponse)?.statusCode == 200, Files.size(tmp) < 2_000_000 else { throw URLError(.badServerResponse) }
                        merge(try String(contentsOf:tmp,encoding:.utf8))
                    } catch { library.message = tr("invalid") }
                }
            }
            Button("copyAll") { UIPasteboard.general.string = list.joined(separator:"\n") }
            ForEach(list,id:\.self) { s in
                Text(URL(string:s)?.host ?? "—").contextMenu {
                    Button("edit") { input = s; list.removeAll { $0 == s } }
                }
            }.onDelete { list.remove(atOffsets:$0) }
        }.fileImporter(isPresented:$pick,allowedContentTypes:[.plainText]) { result in
            if case let .success(url) = result {
                let scope = url.startAccessingSecurityScopedResource()
                defer { if scope { url.stopAccessingSecurityScopedResource() } }
                if Files.size(url) < 2_000_000, let text = try? String(contentsOf:url,encoding:.utf8) { merge(text) }
            }
        }.navigationTitle("trackers")
    }
}
struct P2PSettings: View {
    @Environment(Library.self) var library
    var body: some View {
        @Bindable var library = library
        Form {
            NavigationLink("trackers") { TrackerEditor(list:$library.policy.trackers) }
            NavigationLink("GeoIP") { GeoSettings() }
            Section {
                Toggle("DHT IPv4",isOn:$library.policy.dht4)
                Toggle("DHT IPv6",isOn:$library.policy.dht6)
                Toggle("PEX",isOn:$library.policy.pex)
                Toggle("mask",isOn:$library.policy.mask)
                Stepper("BT · \(library.policy.concurrent)",value:$library.policy.concurrent,in:1...8)
                Stepper("Peers · \(library.policy.peers)",value:$library.policy.peers,in:10...300,step:10)
                ForEach(["dht.dat","dht6.dat"],id:\.self) { file in
                    let url = URL.applicationSupportDirectory.appending(path:"Aria2/" + file)
                    LabeledContent(file,value:Metrics.size(Files.size(url)))
                }
            } footer: { Text("discoveryHint") }
            Section {
                Picker("seedPolicy",selection:$library.policy.seed) {
                    ForEach(Policy.seeds,id:\.self) { Text(tr($0)).tag($0) }
                }
                Stepper(tr("ratio") + " × \(library.policy.ratio)",value:$library.policy.ratio,in:1...20)
                Stepper("\(library.policy.minutes) min",value:$library.policy.minutes,in:5...1440,step:5)
            } footer: { Text("uploadHint") }
            Section {
                Toggle("cellular",isOn:$library.policy.cellular)
                Toggle("cellSeed",isOn:$library.policy.cellularSeed)
                Toggle("lowData",isOn:$library.policy.constrained)
                Toggle("awake",isOn:$library.policy.awake)
                LabeledContent("network",value:library.wifi ? "Wi-Fi" : library.cellular ? tr("cellular") : "—")
            }
        }.navigationTitle("p2p")
    }
}
struct GeoSettings: View {
    @State var kind = "country"
    @State var pick = false
    @State var busy = false
    @AppStorage("geoEpoch") var epoch = 0.0
    @Environment(Library.self) var library
    func install(_ url: URL) {
        busy = true
        Task {
            defer { busy = false }
            do { try await Geo.install(kind,url:url) }
            catch { library.message = tr("invalid") }
        }
    }
    var body: some View {
        Form {
            Link("IP Geolocation by DB-IP · CC BY 4.0",destination:URL(string:"https://db-ip.com/db/lite.php")!)
            Text("geoHint")
            Picker("GeoIP",selection:$kind) {
                ForEach(["country","asn","city"],id:\.self) { Text($0.uppercased()).tag($0) }
            }
            let url = Geo.path(kind)
            let date = try? url.resourceValues(forKeys:[.contentModificationDateKey]).contentModificationDate
            Text(Metrics.size(Files.size(url)) + " · " + (date?.formatted() ?? "—")).id(epoch)
            let stamp = String(format:"%04d-%02d",Calendar(identifier:.gregorian).component(.year,from:Date()),Calendar(identifier:.gregorian).component(.month,from:Date()))
            Button(tr("update") + " · " + stamp) { install(URL(string:"https://download.db-ip.com/free/dbip-\(kind)-lite-\(stamp).csv.gz")!) }
            Button("import") { pick = true }
            Button("clearCache") { epoch = Date().timeIntervalSince1970 }
            if busy { ProgressView() }
        }.disabled(busy).fileImporter(isPresented:$pick,allowedContentTypes:[.data]) { result in
            if case let .success(url) = result { install(url) }
        }
    }
}
