import SwiftUI
import AVFoundation
import AppKit
import CoreAudioKit

struct StudioEffectsView: View {
    @Binding var preset: StudioPreset
    @Environment(\.dismiss) private var dismiss
    @State private var bus = StudioBus.vocal
    @State private var components: [AVAudioUnitComponent] = []
    @State private var edit: StudioInsert?
    @State private var notice = ""
    @State private var catalog = false
    @State private var stored = StudioPreset.saved
    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack {
                Text("混音效果").font(StudioTheme.title(26))
                Spacer()
                Menu("载入预设") {
                    ForEach(StudioVoice.factory) { p in Button(p.name) { preset = p } }
                    ForEach(stored, id: \.name) { p in Button(p.name) { preset = p } }
                }
            }
            HStack {
                TextField("预设名", text: $preset.name)
                Button("保存预设") {
                    do {
                        guard !preset.name.trimmingCharacters(in: .whitespaces).isEmpty else { throw AppFailure(message: "给这组效果起个名字。") }
                        try preset.save(); stored = StudioPreset.saved; notice = "已保存 \(preset.name)"
                    } catch { notice = error.localizedDescription }
                }
            }
            Grid(alignment: .leading) {
                GridRow { Text("混响"); Slider(value: $preset.hall, in: 0...1.5).accessibilityLabel("混响"); Text(preset.hall, format: .percent.precision(.fractionLength(0))) }
                GridRow { Text("压缩"); Slider(value: $preset.compression, in: 0...1.5).accessibilityLabel("压缩"); Text(preset.compression, format: .percent.precision(.fractionLength(0))) }
                GridRow { Text("齿音抑制"); Slider(value: $preset.deEss, in: 0...1.5).accessibilityLabel("齿音抑制"); Text(preset.deEss, format: .percent.precision(.fractionLength(0))) }
                GridRow { Text("高频明亮度"); Slider(value: $preset.airDB, in: -3...6, step: 0.5).accessibilityLabel("高频明亮度"); Text(String(format:"%+.1f dB",preset.airDB)) }
                GridRow { Text("回声"); Slider(value: $preset.echo, in: 0...1.5).accessibilityLabel("回声"); Text(preset.echo, format: .percent.precision(.fractionLength(0))) }
                GridRow { Text("人声音量"); Slider(value: $preset.voiceDB, in: -6...6, step: 0.5).accessibilityLabel("人声音量"); Text(String(format: "%+.1f dB", preset.voiceDB)) }
            }
            DisclosureGroup("Airwindows 内置效果") {
                Grid(alignment: .leading) {
                    GridRow { Text("DeEss 齿音"); Slider(value:$preset.awEss,in:0...1).accessibilityLabel("DeEss 齿音"); Text(preset.awEss,format:.percent.precision(.fractionLength(0))) }
                    GridRow { Text("Pressure5 压缩"); Slider(value:$preset.awComp,in:0...1).accessibilityLabel("Pressure5 压缩"); Text(preset.awComp,format:.percent.precision(.fractionLength(0))) }
                    GridRow { Text("ToTape6 磁带"); Slider(value:$preset.awTape,in:0...1).accessibilityLabel("ToTape6 磁带"); Text(preset.awTape,format:.percent.precision(.fractionLength(0))) }
                }
            }
            Toggle("使用 KTake 自动修音", isOn: Binding(get:{preset.tune && !preset.externalTunerActive},set:{preset.tune=$0})).disabled(preset.externalTunerActive)
            if preset.tune && !preset.externalTunerActive {
                HStack {
                    Picker("修音依据", selection:$preset.pitchMode) { ForEach(StudioPitchMode.allCases, id:\.self) { Text($0.label).tag($0) } }.frame(maxWidth:240)
                    if preset.pitchMode == .major || preset.pitchMode == .minor {
                        Picker("主音",selection:$preset.pitchRoot) {ForEach(0..<12) { i in Text(StudioPitchMode.names[i]).tag(i) }}.frame(width:140)
                    }
                }
                HStack {Text("修音力度");Slider(value:$preset.pitchAmount,in:0...1).accessibilityLabel("修音力度");Text(preset.pitchAmount,format:.percent.precision(.fractionLength(0)))}
            }
            Divider()
            Picker("插件通道", selection: $bus) { ForEach(StudioBus.allCases) { Text($0.rawValue).tag($0) } }.pickerStyle(.segmented)
            HStack {
                Text("Audio Units").font(.headline)
                Spacer()
                Button("推荐免费插件…") { catalog = true }
                Menu("添加插件") {
                    ForEach(Array(components.enumerated()), id: \.offset) { _, c in
                        Button("\(c.manufacturerName) · \(c.name)") { let insert = StudioInsert(c); if StudioCatalog.isTuner(c.name) { StudioCatalog.putTuner(insert, into: &preset); bus = .pre } else { preset[bus].append(insert) } }
                    }
                }
                Button("重新扫描") { components = StudioRack.scan() }
            }
            ScrollView {
                VStack(spacing: 6) {
                    if preset[bus].isEmpty { Text("尚未添加插件").foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading) }
                    ForEach(Array(preset[bus].enumerated()), id: \.element.id) { i, slot in
                        HStack {
                            Button(slot.bypass ? "已旁通" : "已启用") { preset[bus][i].bypass.toggle() }
                            Text(slot.name).lineLimit(1)
                            Spacer()
                            Button("调节") { edit = slot }
                            Button { preset[bus].swapAt(i,i-1) } label:{ Image(systemName:"arrow.up") }.accessibilityLabel("上移 "+slot.name).disabled(i == 0)
                            Button { preset[bus].swapAt(i,i+1) } label:{ Image(systemName:"arrow.down") }.accessibilityLabel("下移 "+slot.name).disabled(i+1 == preset[bus].count)
                            Button("移除") { preset[bus].remove(at:i) }
                        }
                    }
                }
            }
            HStack {
                Text(notice).font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("应用到混音") { do { try preset.remember(); dismiss() } catch { notice = error.localizedDescription } }.keyboardShortcut(.defaultAction)
            }
        }.padding(22).background(StudioTheme.canvas).preferredColorScheme(.light).tint(StudioTheme.accent).frame(width: 600, height: 630)
        .onAppear { components = StudioRack.scan() }
        .sheet(isPresented: $catalog, onDismiss: { components = StudioRack.scan() }) { StudioCatalog(preset: $preset) }
        .sheet(item: $edit) { slot in StudioParameterView(slot: slot) { updated in
            if let index = preset[bus].firstIndex(where: { $0.id == updated.id }) { preset[bus][index] = updated }
        } }
    }
}

private struct AUView: NSViewControllerRepresentable {
    let controller: NSViewController
    func makeNSViewController(context: Context) -> NSViewController { controller }
    func updateNSViewController(_ controller: NSViewController, context: Context) {}
}

private struct StudioParameterView: View {
    let slot: StudioInsert
    let commit: (StudioInsert) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var unit: AVAudioUnit?
    @State private var custom: NSViewController?
    @State private var showCustom = false
    @State private var notice = ""
    var body: some View {
        VStack(alignment: .leading) {
            Text(slot.name).font(.title2.bold())
            if custom != nil { Toggle("使用插件自带界面", isOn: $showCustom) }
            if showCustom, let custom { AUView(controller: custom) }
            else if let unit {
                ScrollView { VStack {
                    ForEach((unit.auAudioUnit.parameterTree?.allParameters ?? []).filter { $0.flags.contains(.flag_IsWritable) && $0.maxValue > $0.minValue }, id: \.address) { p in
                        StudioParameterRow(p: p)
                    }
                } }
            } else if notice.isEmpty { ProgressView() }
            Text(notice).foregroundStyle(.secondary)
            HStack { Spacer(); Button("取消") { dismiss() }; Button("保存参数") {
                guard let unit else { return }; var copy = slot
                if let full = unit.auAudioUnit.fullState { copy.state = try? PropertyListSerialization.data(fromPropertyList: full, format: .binary, options: 0) }
                copy.values = Dictionary(uniqueKeysWithValues: (unit.auAudioUnit.parameterTree?.allParameters ?? []).filter { $0.value.isFinite && $0.flags.contains(.flag_IsWritable) }.map { (String($0.address), $0.value) })
                commit(copy); dismiss()
            }.disabled(unit == nil) }
        }.padding(18).frame(minWidth: 550, minHeight: 390)
        .task { do {
            let instance = try await slot.instantiate(); unit = instance
            instance.auAudioUnit.requestViewController { vc in DispatchQueue.main.async { custom = vc; showCustom = vc != nil } }
        } catch { notice = error.localizedDescription } }
    }
}

private struct StudioParameterRow: View {
    let p: AUParameter
    @State private var value: Float
    init(p: AUParameter) { self.p = p; _value = State(initialValue: p.value) }
    var body: some View {
        HStack { Text(p.displayName).frame(width: 160, alignment: .leading)
            Slider(value: $value, in: p.minValue...p.maxValue).onChange(of: value) { _, v in p.value = v }
            Text(String(format: "%.2f", value)).monospacedDigit().frame(width: 70)
        }
    }
}

