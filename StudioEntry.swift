import SwiftUI
import AppKit
import AVFoundation
import AudioToolbox

@main
struct StudioEntry {
    @MainActor static func main() {
        let regression = CommandLine.arguments.contains("--studio-regression")
        if !regression && !CommandLine.arguments.contains("--studio-check") { KTakeApp.main(); return }
        Task {
            do {
                if regression { try await StudioRegression.run() } else { try await check() }
                print("studio-check OK"); exit(0)
            }
            catch { fputs("studio-check: \(error.localizedDescription)\n",stderr); exit(1) }
        }
        RunLoop.main.run()
    }
    private static func check() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("StudioCheck-\(UUID())")
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        defer {try? FileManager.default.removeItem(at:folder)}
        let input=folder.appendingPathComponent("tone.caf")
        let format=AVAudioFormat(standardFormatWithSampleRate:48000,channels:2)!
        do {
            let file=try AVAudioFile(forWriting:input,settings:format.settings)
            let b=AVAudioPCMBuffer(pcmFormat:format,frameCapacity:48000)!
            b.frameLength=48000
            for i in 0..<48000 {let x=Float(sin(Double(i)*2*Double.pi*440/48000)*0.15); b.floatChannelData![0][i]=x;b.floatChannelData![1][i]=x}
            try file.write(from:b)
        }
        guard let eq=StudioRack.scan().first(where:{$0.audioComponentDescription.componentManufacturer == kAudioUnitManufacturer_Apple && $0.audioComponentDescription.componentSubType == kAudioUnitSubType_NBandEQ}) else {throw AppFailure(message:"找不到系统音频均衡器。")}
        let url=try await StudioRack.process(input,inserts:[StudioInsert(eq)],folder:folder,label:"check")
        let final=folder.appendingPathComponent("final.wav");try StudioRack.finishMaster(url,to:final)
        let file=try AVAudioFile(forReading:final)
        guard file.length==48000, let b=AVAudioPCMBuffer(pcmFormat:file.processingFormat,frameCapacity:4096) else {throw AppFailure(message:"AU 渲染时间轴异常。")}
        try file.read(into:b);guard let p=b.floatChannelData, (0..<Int(b.frameLength)).contains(where:{ abs(p[0][$0])>0.001 }) else {throw AppFailure(message:"系统 AU 未输出声音。")}
        let ff=try StudioMedia.resource("ffmpeg")
        _=try StudioMedia.run(ff,["-v","error","-i",final.path,"-t","0.1","-f","null","-"],in:folder)
        _=try StudioMedia.resource("studio-align")
        guard let spec=StudioVoice.specs.first, StudioVoice.specs.count==9 else {throw AppFailure(message:"人声预设资源不完整。")}
        var colored = spec.preset
        colored.awTape=0.35
        let voice = try await StudioVoice.front(input,preset:colored,directory:folder)
        let bus=folder.appendingPathComponent("personal.caf")
        try StudioVoice.render(voice,to:bus,spec:spec,preset:colored,gain:0)
        let checked = try AVAudioFile(forReading:bus)
        guard checked.length==48000 else {throw AppFailure(message:"个性混音时间轴异常。")}
        let chromatic=StudioPitchMode.chromatic.shift(center:69.31,root:0,count:20,spread:0.1)
        let dMajor=StudioPitchMode.major.shift(center:65.72,root:2,count:20,spread:0.1)
        guard abs(chromatic+0.31)<0.001 && abs(dMajor-0.28)<0.001 else {throw AppFailure(message:"音阶校准失败。")}
    }
}

