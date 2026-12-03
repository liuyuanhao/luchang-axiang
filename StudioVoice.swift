import Foundation

struct StudioVoiceSpec: Decodable {
    let name, space: String
    let hall, echo, compression, deEss, airDB, body, presence, threshold, release, delay, voiceDB: Double
    var preset: StudioPreset {
        StudioPreset(name: name, hall: hall, echo: echo, voiceDB: voiceDB, compression: compression, deEss: deEss, airDB: airDB, personal: name)
    }
}

enum StudioVoice {
    static var directory: URL { Bundle.main.bundleURL.appendingPathComponent("Contents/Resources/Voice") }
    static let specs: [StudioVoiceSpec] = {
        guard let data = try? Data(contentsOf: directory.appendingPathComponent("presets.json")) else { return [] }
        return (try? JSONDecoder().decode([StudioVoiceSpec].self, from: data)) ?? []
    }()
    static let factory: [StudioPreset] = {
        let recipes = [("Anna · 贴耳主歌","Anna · 丝绒磁带",0.0,0.10,0.50),
                       ("Anna · 抒情副歌","Anna · 厚实副歌",0.12,0.55,0.18),
                       ("Anna · 手机清晰","Anna · 柔齿近唱",0.60,0.10,0.0)]
        let colors: [StudioPreset] = recipes.compactMap { r in
            guard var p=specs.first(where: { $0.name == r.0 })?.preset else { return nil }
            p.name=r.1; p.awEss=r.2; p.awComp=r.3; p.awTape=r.4
            return p
        }
        let tunings: [StudioPreset] = [("Anna · 贴耳主歌","Anna · 轻修慢歌",0.48),("Anna · 抒情副歌","Anna · 稳音副歌",0.80)].compactMap { r in
            guard var p=specs.first(where: { $0.name == r.0 })?.preset else { return nil }
            p.name=r.1; p.tune=true; p.pitchMode = .chromatic; p.pitchAmount=r.2
            return p
        }
        return specs.map(\.preset) + tunings + colors + [.natural, .spacious, .original]
    }()
    static func find(_ p: StudioPreset) -> StudioVoiceSpec? { specs.first { $0.name == p.personal } }

    static func front(_ source: URL, preset: StudioPreset, directory: URL) async throws -> URL {
        var signal = source
        let ff = try StudioMedia.resource("ffmpeg")
        if preset.pre.contains(where: { !$0.bypass }) {
            let stereo = try await StudioRack.process(source, inserts: preset.pre, folder: directory, label: "front")
            let mono = directory.appendingPathComponent("front-mono.caf")
            _ = try StudioMedia.run(ff, ["-nostdin","-v","error","-i",stereo.path,"-af","pan=mono|c0=0.5*c0+0.5*c1","-c:a","pcm_f32le",mono.path], in: directory)
            signal = mono
        }
        let strengths = [preset.awEss, preset.awComp, preset.awTape]
        guard strengths.contains(where: { $0 > 0 }) else { return signal }
        let input = directory.appendingPathComponent("air-in.raw"), output = directory.appendingPathComponent("air-out.raw")
        defer { try? FileManager.default.removeItem(at:input); try? FileManager.default.removeItem(at:output) }
        let dest = directory.appendingPathComponent("airwindows.caf")
        _ = try StudioMedia.run(ff, ["-nostdin","-v","error","-i",signal.path,"-ar","48000","-ac","1","-f","f32le",input.path], in:directory)
        _ = try StudioMedia.run(StudioMedia.resource("studio-color"), [input.path,output.path] + strengths.map { String($0) }, in:directory)
        _ = try StudioMedia.run(ff, ["-nostdin","-v","error","-f","f32le","-ar","48000","-ac","1","-i",output.path,"-c:a","pcm_f32le",dest.path], in:directory)
        return dest
    }
    static func render(_ source: URL, to destination: URL, spec: StudioVoiceSpec, preset: StudioPreset, gain: Double) throws {
        var graph = try String(contentsOf: directory.appendingPathComponent("vocal.filter"), encoding: .utf8)
        let values = ["gain": gain, "body": spec.body, "presence": spec.presence, "air": preset.airDB, "threshold": spec.threshold,
                      "ratio": 1 + 1.8 * preset.compression, "release": spec.release, "essRatio": 1 + 2.1 * preset.deEss,
                      "wet": 0.13 * preset.hall, "echo": 0.12 * preset.echo]
        for (key, value) in values { graph = graph.replacingOccurrences(of: "{"+key+"}", with: String(value)) }
        graph = graph.replacingOccurrences(of: "{delay}", with: String(Int(spec.delay)))
        let ir = directory.appendingPathComponent(spec.space + ".wav")
        _ = try StudioMedia.run(StudioMedia.resource("ffmpeg"), ["-nostdin","-v","error","-i",source.path,"-i",ir.path,"-filter_complex",graph,"-map","[out]","-ar","48000","-ac","2","-c:a","pcm_f32le",destination.path], in: destination.deletingLastPathComponent())
    }
}
