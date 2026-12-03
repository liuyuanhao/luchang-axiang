import SwiftUI
import AVFoundation
import AppKit

private struct CatalogItem: Identifiable {
    let name, match, note, site: String
    let bus: StudioBus
    var id: String { name }
}
struct StudioCatalog: View {
    @Binding var preset: StudioPreset
    @Environment(\.dismiss) private var dismiss
    @State private var units: [AVAudioUnitComponent] = []
    @State private var status = ""
    private let items: [CatalogItem] = [
        .init(name:"MAutoPitch", match:"mautopitch", note:"自然修音。打开插件面板，按伴奏选择调和音阶。",site:"https://www.meldaproduction.com/MAutoPitch",bus:.pre),
        .init(name:"Graillon Free",match:"graillon",note:"另一种音高校正，也可做明显的电音滑音。",site:"https://www.auburnsounds.com/products/Graillon.html",bus:.pre),
        .init(name:"TDR Nova",match:"tdrnova",note:"动态均衡，可只压冒出来的齿音或刺耳共鸣。",site:"https://www.tokyodawn.net/tdr-nova/",bus:.vocal),
        .init(name:"TDR Kotelnikov",match:"kotelnikov",note:"立体声压缩，温和收住人声与伴奏的峰值。",site:"https://www.tokyodawn.net/tdr-kotelnikov/",bus:.master),
        .init(name:"Valhalla Supermassive",match:"supermassive",note:"长混响与延迟。用在人声时从较低的 Mix 开始。",site:"https://valhalladsp.com/shop/reverb/valhalla-supermassive/",bus:.vocal),
        .init(name:"TAL-Chorus-LX",match:"talchoruslx",note:"立体声合唱，适合想让副歌稍宽的段落。",site:"https://tal-software.com/products/tal-chorus-lx",bus:.vocal),
        .init(name:"Airwindows Consolidated",match:"airwindowsconsolidated",note:"在同一个插件里切换磁带、压缩、饱和等效果。",site:"https://github.com/baconpaul/airwin2rack/releases/tag/DAWPlugin",bus:.vocal)
    ]
    private static func norm(_ n: String) -> String { n.lowercased().filter { $0.isLetter || $0.isNumber } }
    static func isTuner(_ name: String) -> Bool { let n=norm(name); return n.contains("mautopitch") || n.contains("graillon") }
    static func putTuner(_ slot: StudioInsert, into preset: inout StudioPreset) {
        preset.pre.removeAll { isTuner($0.name) }; preset.pre.insert(slot,at:0); preset.tune=false
    }
    var body: some View {
        VStack(alignment:.leading,spacing:12) {
            Text("免费插件").font(StudioTheme.title(25))
            StudioHint(text:"安装时勾选 Audio Unit，然后重新扫描。修音插件一次使用一种。")
            ScrollView { VStack(alignment:.leading,spacing:9) { ForEach(items) { item in
                HStack {
                    VStack(alignment:.leading) {Text(item.name).bold().help(item.note);}
                    Spacer()
                    if let unit=units.first(where:{Self.norm($0.name).contains(item.match)}) {
                        Button("加入"+item.bus.rawValue) {
                            let slot=StudioInsert(unit)
                            if item.bus == .pre {Self.putTuner(slot,into:&preset)} else {preset[item.bus].append(slot)}
                            status="已将 \(unit.name) 加入\(item.bus.rawValue)。"
                        }
                    } else { Button("官方安装页"){if let u=URL(string:item.site){NSWorkspace.shared.open(u)}} }
                };Divider()
            } } }
            Text(status).font(.caption)
            HStack { Button("重新扫描"){units=StudioRack.scan();status="扫描到 \(units.count) 个 AU 效果器。"};Spacer();Button("完成"){dismiss()} }
        }.padding(20).background(StudioTheme.canvas).preferredColorScheme(.light).frame(width:590,height:520).onAppear{units=StudioRack.scan()}
    }
}
