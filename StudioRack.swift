import SwiftUI
import AVFoundation
import AudioToolbox
import AppKit
import CoreAudioKit

enum StudioBus: String, Codable, CaseIterable, Identifiable {
    case pre = "修音前级", vocal = "人声", music = "伴奏", master = "总输出"
    var id: Self { self }
}

struct StudioInsert: Codable, Identifiable, Equatable {
    var id = UUID()
    var name: String
    var type: UInt32
    var subtype: UInt32
    var maker: UInt32
    var bypass = false
    var state: Data?
    var values: [String: Float] = [:]
    var component: AudioComponentDescription {
        AudioComponentDescription(componentType: type, componentSubType: subtype, componentManufacturer: maker, componentFlags: 0, componentFlagsMask: 0)
    }
    init(_ c: AVAudioUnitComponent) {
        name = c.name
        let d = c.audioComponentDescription
        type = d.componentType; subtype = d.componentSubType; maker = d.componentManufacturer
    }
    func instantiate() async throws -> AVAudioUnit {
        let unit: AVAudioUnit = try await withCheckedThrowingContinuation { continuation in
            AVAudioUnit.instantiate(with: component, options: []) { unit, error in
                if let unit { continuation.resume(returning: unit) }
                else { continuation.resume(throwing: error ?? AppFailure(message: "无法加载插件 \(name)。可以在效果链中旁通它。")) }
            }
        }
        if let state, let dictionary = try PropertyListSerialization.propertyList(from: state, format: nil) as? [String: Any] {
            unit.auAudioUnit.fullState = dictionary
        }
        for p in unit.auAudioUnit.parameterTree?.allParameters ?? [] {
            if let v = values[String(p.address)], v.isFinite, p.flags.contains(.flag_IsWritable) {
                p.value = min(p.maxValue, max(p.minValue, v))
            }
        }
        return unit
    }
}

struct StudioPreset: Codable, Equatable, Identifiable {
    var id = UUID()
    var name: String
    var hall: Double
    var echo: Double
    var voiceDB: Double = 0
    var compression: Double = 1
    var deEss: Double = 1
    var airDB: Double = 4
    var tune = false
    var pitchMode = StudioPitchMode.reference
    var pitchRoot = 0
    var pitchAmount = 1.0
    var awEss: Double = 0
    var awComp: Double = 0
    var awTape: Double = 0
    var personal: String?
    var pre: [StudioInsert] = []
    var vocal: [StudioInsert] = []
    var music: [StudioInsert] = []
    var master: [StudioInsert] = []
    static var natural: Self { Self(name: "近距离人声", hall: 0.40, echo: 0.12, compression: 0.7, deEss: 1, airDB: 1.5) }
    static var original: Self { Self(name: "KTake 原效果", hall: 1, echo: 1, tune: true) }
    static var spacious: Self { Self(name: "抒情现场", hall: 0.85, echo: 0.55, tune: false) }
    subscript(_ bus: StudioBus) -> [StudioInsert] {
        get { switch bus { case .pre: return pre; case .vocal: return vocal; case .music: return music; case .master: return master } }
        set { switch bus { case .pre: pre = newValue; case .vocal: vocal = newValue; case .music: music = newValue; case .master: master = newValue } }
    }
    var externalTunerActive: Bool { pre.contains { !$0.bypass && StudioCatalog.isTuner($0.name) } }
    private var updatedName: Self {
        var updated=self
        if let key=personal, key.hasPrefix("Anna · ") {
            updated.personal="阿乡 · " + String(key.dropFirst(7))
            if name.hasPrefix("Anna · ") { updated.name="阿乡 · " + String(name.dropFirst(7)) }
        }
        return updated
    }
    static var saved: [Self] { (try? JSONDecoder().decode([Self].self, from: UserDefaults.standard.data(forKey: "studio.presets") ?? Data()))?.map(\.updatedName) ?? [] }
    static var current: Self { (try? JSONDecoder().decode(Self.self, from: UserDefaults.standard.data(forKey: "studio.current") ?? Data()))?.updatedName ?? StudioVoice.factory.first ?? .natural }
    func remember() throws { UserDefaults.standard.set(try JSONEncoder().encode(self), forKey: "studio.current") }
    func save() throws {
        var copy = self
        let saved = Self.saved
        copy.id = saved.first(where: { $0.name == name })?.id ?? UUID()
        var all = saved.filter { $0.name != name }; all.append(copy)
        UserDefaults.standard.set(try JSONEncoder().encode(all), forKey: "studio.presets")
        try remember()
    }
}

enum StudioRack {
    static func scan() -> [AVAudioUnitComponent] {
        let kinds = [kAudioUnitType_Effect, kAudioUnitType_MusicEffect]
        return kinds.flatMap { kind in
            AVAudioUnitComponentManager.shared().components(matching: AudioComponentDescription(componentType: kind, componentSubType: 0, componentManufacturer: 0, componentFlags: 0, componentFlagsMask: 0))
        }.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }
    // Render one serial insert chain on a private engine. Track duration stays on the take's timebase.
    static func process(_ source: URL, inserts: [StudioInsert], folder: URL, label: String) async throws -> URL {
        let active = inserts.filter { !$0.bypass }
        guard !active.isEmpty else { return source }
        let input = try AVAudioFile(forReading: source)
        let engine = AVAudioEngine()
        let player = AVAudioPlayerNode()
        engine.attach(player)
        guard let stereo = AVAudioFormat(standardFormatWithSampleRate: input.processingFormat.sampleRate, channels: 2) else {
            throw AppFailure(message: "无法准备立体声插件通道。")
        }
        let bridge = AVAudioMixerNode()
        engine.attach(bridge)
        engine.connect(player, to: bridge, format: input.processingFormat)
        var previous: AVAudioNode = bridge
        var units = [AVAudioUnit]()
        for slot in active {
            try Task.checkCancellation()
            let unit = try await slot.instantiate()
            // Reject incompatible bus layouts before attaching an instrument or a surround-only unit.
            let au = unit.auAudioUnit
            guard au.inputBusses.count > 0 && au.outputBusses.count > 0 else { throw AppFailure(message: "\(slot.name) 没有可用的音频输入输出。") }
            try au.inputBusses[0].setFormat(stereo)
            try au.outputBusses[0].setFormat(stereo)
            engine.attach(unit); engine.connect(previous, to: unit, format: stereo)
            units.append(unit); previous = unit
        }
        engine.connect(previous, to: engine.mainMixerNode, format: stereo)
        try engine.enableManualRenderingMode(.offline, format: stereo, maximumFrameCount: 2048)
        player.scheduleFile(input, at: nil, completionHandler: nil)
        try engine.start(); player.play()
        defer { player.stop(); engine.stop() }
        let latency = units.reduce(0.0) { $0 + $1.auAudioUnit.latency }
        guard latency.isFinite && latency >= 0 && latency < 30 else { throw AppFailure(message: "插件报告了异常的处理延时。") }
        var skip = AVAudioFramePosition((latency * stereo.sampleRate).rounded())
        let dest = folder.appendingPathComponent("\(label)-\(UUID()).caf")
        let out = try AVAudioFile(forWriting: dest, settings: stereo.settings)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: stereo, frameCapacity: 2048) else { throw AppFailure(message: "插件缓存不足。") }
        var written: AVAudioFramePosition = 0
        var stalls = 0
        while written < input.length {
            try Task.checkCancellation()
            let frames = AVAudioFrameCount(min(2048, input.length - written + skip))
            let status = try engine.renderOffline(frames, to: buffer)
            if status == .cannotDoInCurrentContext {
                stalls += 1
                if stalls > 50 { throw AppFailure(message: "有插件无法进行离线处理。请旁通该插件后重试。") }
                continue
            }
            guard status == .success && buffer.frameLength > 0 else { throw AppFailure(message: "插件未能渲染音频。请检查插件授权或旁通后重试。") }
            stalls = 0
            let n = Int(buffer.frameLength), cut = min(Int(skip), n)
            skip -= Int64(cut)
            let keep = min(n - cut, Int(input.length - written))
            guard keep > 0 else { continue }
            guard let channels = buffer.floatChannelData else { throw AppFailure(message: "插件未输出浮点立体声。") }
            if cut > 0 { for ch in 0..<2 { memmove(channels[ch], channels[ch].advanced(by: cut), keep * MemoryLayout<Float>.size) } }
            buffer.frameLength = AVAudioFrameCount(keep)
            try out.write(from: buffer); written += Int64(keep)
        }
        return dest
    }
    static func finishMaster(_ source: URL, to url: URL) throws {
        let input = try AVAudioFile(forReading: source)
        guard let buf = AVAudioPCMBuffer(pcmFormat: input.processingFormat, frameCapacity: 4096) else { throw AppFailure(message: "总线缓存不足。") }
        var meter = AutomaticMixDSP.PeakMeter(), peak: Float = 0
        while input.framePosition < input.length {
            try Task.checkCancellation(); try input.read(into: buf)
            guard buf.frameLength > 0, let p = buf.floatChannelData else { throw AppFailure(message: "总线文件损坏。") }
            for i in 0..<Int(buf.frameLength) { peak = max(peak, meter.peak(SIMD2(p[0][i], p[1][i]))) }
        }
        for _ in 0..<4 { peak = max(peak, meter.peak(.zero)) }
        let gain = min(1, Float(pow(10.0, -1.5/20)) / max(peak, 0.00001))
        let settings: [String: Any] = [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: input.processingFormat.sampleRate, AVNumberOfChannelsKey: 2, AVLinearPCMBitDepthKey: 24, AVLinearPCMIsFloatKey: false]
        let out = try AVAudioFile(forWriting: url, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)
        input.framePosition = 0
        while input.framePosition < input.length {
            try Task.checkCancellation(); try input.read(into: buf)
            guard buf.frameLength > 0, let p = buf.floatChannelData else { throw AppFailure(message: "总线文件损坏。") }
            for ch in 0..<2 { for i in 0..<Int(buf.frameLength) { p[ch][i] *= gain } }
            try out.write(from: buf)
        }
    }
}

