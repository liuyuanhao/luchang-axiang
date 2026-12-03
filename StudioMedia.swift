import Foundation
import AVFoundation

struct StudioMatch: Decodable { let offset: Double; let score: Double; let gap: Double; let reliable: Bool }
struct StudioFile { let movie: URL; let videoStart: Double; let videoDuration: Double; let offset: Double; let reliable: Bool }

enum StudioMedia {
    static func resource(_ name: String) throws -> URL {
        guard let url = Bundle.main.url(forResource: name, withExtension: nil), FileManager.default.isExecutableFile(atPath: url.path) else {
            throw AppFailure(message: "缺少 \(name)。请重新运行录唱 · 阿乡版安装器。")
        }
        return url
    }
    static func run(_ executable: URL, _ args: [String], in folder: URL) throws -> Data {
        try Task.checkCancellation()
        let p = Process()
        p.executableURL = executable; p.arguments = args
        let log = folder.appendingPathComponent(UUID().uuidString + ".log")
        FileManager.default.createFile(atPath: log.path, contents: nil)
        let handle = try FileHandle(forWritingTo: log)
        defer { try? handle.close(); try? FileManager.default.removeItem(at: log) }
        p.standardOutput = handle; p.standardError = handle; p.standardInput = FileHandle.nullDevice
        try p.run()
        while p.isRunning {
            if Task.isCancelled { p.terminate(); p.waitUntilExit(); throw CancellationError() }
            Thread.sleep(forTimeInterval: 0.09)
        }
        p.waitUntilExit()
        let data = try Data(contentsOf: log)
        guard p.terminationStatus == 0 else {
            let detail = String(decoding: data.suffix(800), as: UTF8.self)
            throw AppFailure(message: "\(executable.lastPathComponent) 处理失败。\(detail)")
        }
        return data
    }
    static func match(movie: URL, request: TakeReviewRequest, vocalStart: Double, folder: URL) async throws -> StudioFile {
        let asset = AVURLAsset(url:movie, options:[AVURLAssetPreferPreciseDurationAndTimingKey:true])
        guard let video = try await asset.loadTracks(withMediaType:.video).first else { throw AppFailure(message:"请选择含有画面的 MOV 或 MP4。") }
        let range = try await video.load(.timeRange)
        let duration = range.duration.seconds, start = range.start.seconds
        guard duration.isFinite, start.isFinite, duration >= 0.25 else { throw AppFailure(message:"画面不足四分之一秒或时间戳无效。") }
        guard duration <= 5400, request.take.duration <= 5400 else { throw AppFailure(message:"请先截取 90 分钟以内的演唱素材。") }
        let manual = StudioFile(movie:movie, videoStart:start, videoDuration:duration, offset:0, reliable:false)
        guard let audio = try await asset.loadTracks(withMediaType:.audio).first else { return manual }
        let audioStart = try await audio.load(.timeRange).start.seconds
        let ff = try resource("ffmpeg"), align = try resource("studio-align")
        let job = Task.detached(priority:.userInitiated) {
            var raws = [URL]()
            defer { for raw in raws { try? FileManager.default.removeItem(at: raw) } }
            for src in [movie,request.vocalURL] {
                let raw = folder.appendingPathComponent(UUID().uuidString + ".pcm"); raws.append(raw)
                _ = try run(ff, ["-nostdin","-v","error","-i",src.path,"-map","0:a:0","-vn","-ac","1","-ar","8000","-f","f32le",raw.path], in: folder)
            }
            for raw in raws {
                let size = try raw.resourceValues(forKeys:[.fileSizeKey]).fileSize ?? 0
                if size < 20*160*4 { return manual }
            }
            let result = try JSONDecoder().decode(StudioMatch.self, from:run(align, raws.map(\.path), in:folder))
            let delta = audioStart.isFinite ? audioStart - start : 0
            let offset = result.offset - vocalStart + delta
            guard result.score >= 0.16, offset.isFinite,
                  bounds(file:manual,mixDuration:vocalStart+request.take.duration,offset:offset) != nil else { return manual }
            return StudioFile(movie:movie, videoStart:start, videoDuration:duration, offset:offset, reliable:result.reliable)
        }
        return try await withTaskCancellationHandler { try await job.value } onCancel: { job.cancel() }
    }
    static func bounds(file: StudioFile, mixDuration: Double, offset: Double) -> ClosedRange<Double>? {
        let lo = max(0,-offset), hi = min(mixDuration,file.videoDuration-offset)
        return hi-lo >= 0.25 ? lo...hi : nil
    }
    static func render(file: StudioFile, mix: URL, start: Double, end: Double, offset: Double, center: Double, folder: URL) async throws -> URL {
        let ff = try resource("ffmpeg")
        let av = AVURLAsset(url: file.movie)
        let tracks = try await av.loadTracks(withMediaType: .video)
        guard let track = tracks.first else { throw AppFailure(message: "素材没有视频轨。") }
        let fmts = try await track.load(.formatDescriptions)
        let transfer = fmts.first.flatMap { CMFormatDescriptionGetExtension($0, extensionKey: kCMFormatDescriptionExtension_TransferFunction) as? String } ?? ""
        let hdr = transfer.contains("HLG") || transfer.contains("2084") || transfer.contains("2100")
        let seek = start + offset, duration = end - start
        guard seek.isFinite, duration.isFinite, center.isFinite, seek >= -0.001, start >= 0,
              duration >= 0.25, seek + duration <= file.videoDuration + 0.001 else { throw AppFailure(message:"所选片段没有足够的重叠画面。") }
        let time = CMTime(seconds:file.videoStart + max(0,seek),preferredTimescale:60000)
        var picture = file.movie
        if hdr {
            let range=CMTimeRange(start:time,duration:CMTime(seconds:duration,preferredTimescale:60000))
            picture = try await sdrSource(av,track:track,range:range,folder:folder)
        }
        defer { if hdr { try? FileManager.default.removeItem(at:picture) } }
        let output = folder.appendingPathComponent(UUID().uuidString + ".mp4")
        var args = ["-nostdin","-hide_banner","-loglevel","error"]
        if !hdr { args += ["-seek_timestamp","1","-ss",String(time.seconds)] }
        args += ["-i",picture.path,"-ss",String(start),"-i",mix.path,"-t",String(duration),"-map","0:v:0","-map","1:a:0"]
        let x = String(min(1,max(0,center)))
        args += ["-vf","fps=30,crop=w='min(iw,max(2,trunc(ih*9/16/sar/2)*2))':h='min(ih,max(2,trunc(iw*sar*16/9/2)*2))':x=(iw-ow)*\(x):y=(ih-oh)/2,scale=1080:1920,setsar=1,format=yuv420p","-c:v","libx264","-crf","19","-preset","veryfast","-c:a","aac","-ar","48000","-ac","2","-b:a","192k","-map_metadata","-1","-movflags","+faststart",output.path]
        do {
            let job = Task.detached(priority:.userInitiated) { try run(ff,args,in:folder) }
            _ = try await withTaskCancellationHandler { try await job.value } onCancel: { job.cancel() }
            return output
        } catch { try? FileManager.default.removeItem(at: output); throw error }
    }
    private static func sdrSource(_ asset: AVURLAsset, track: AVAssetTrack, range: CMTimeRange, folder: URL) async throws -> URL {
        let composition = AVMutableVideoComposition()
        let natural = try await track.load(.naturalSize)
        let transform = try await track.load(.preferredTransform)
        let rect = CGRect(origin: .zero, size: natural).applying(transform).standardized
        let scale = min(1.0, 1920/max(rect.width,rect.height))
        composition.renderSize = CGSize(width: max(2,floor(rect.width*scale/2)*2), height: max(2,floor(rect.height*scale/2)*2))
        composition.frameDuration = CMTime(value: 1,timescale: 30)
        composition.colorPrimaries = AVVideoColorPrimaries_ITU_R_709_2
        composition.colorTransferFunction = AVVideoTransferFunction_ITU_R_709_2
        composition.colorYCbCrMatrix = AVVideoYCbCrMatrix_ITU_R_709_2
        let layer = AVMutableVideoCompositionLayerInstruction(assetTrack: track)
        layer.setTransform(transform.concatenating(CGAffineTransform(translationX: -rect.minX,y: -rect.minY)).concatenating(CGAffineTransform(scaleX: scale,y: scale)), at: .zero)
        let step = AVMutableVideoCompositionInstruction()
        step.timeRange = CMTimeRange(start: .zero, duration: try await asset.load(.duration))
        step.layerInstructions = [layer]; composition.instructions = [step]
        guard let export = AVAssetExportSession(asset: asset,presetName: AVAssetExportPresetHighestQuality) else { throw AppFailure(message: "Mac 无法准备 HDR 转换。") }
        let url = folder.appendingPathComponent("SDR-\(UUID()).mov")
        export.outputURL = url; export.outputFileType = .mov; export.videoComposition = composition
        export.timeRange = range
        await withTaskCancellationHandler { await export.export() } onCancel: { export.cancelExport() }
        guard export.status == .completed else { try? FileManager.default.removeItem(at: url); throw export.error ?? AppFailure(message: "iPhone HDR 转换失败。") }
        return url
    }
}

