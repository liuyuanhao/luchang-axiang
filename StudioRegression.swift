import AVFoundation
import Foundation

// Run only with --studio-regression. All media and submission responses are synthetic.
enum StudioRegression {
    static func require(_ condition: Bool, _ message: String) throws {
        if !condition { throw AppFailure(message:"回归测试失败：\(message)") }
    }

    @MainActor static func run() async throws {
        let files = FileManager.default
        let root = files.temporaryDirectory.appendingPathComponent("StudioRegression-\(UUID())")
        try files.createDirectory(at:root,withIntermediateDirectories:true)
        defer { try? files.removeItem(at:root) }
        let dry = root.appendingPathComponent("dry.wav")
        let writer = try RecordingWriter(url:dry,format:AVAudioFormat(standardFormatWithSampleRate:48000,channels:1)!)
        for block in 0..<24 {
            let buffer = AVAudioPCMBuffer(pcmFormat:writer.format,frameCapacity:8192)!
            buffer.frameLength=8192
            for i in 0..<8192 {
                let t=Double(block*8192+i)/48000
                buffer.floatChannelData![0][i]=Float(sin(2*Double.pi*(150*t+65*t*t))*(0.12+0.08*sin(17*t*t)))
            }
            writer.append(buffer,hostTime:UInt64(block+1))
        }
        let result = await withCheckedContinuation { done in writer.finish { done.resume(returning:$0) } }
        try require(result.frames==24*8192 && result.issue==nil && result.firstHostTime==1,"录音最后一块或时间戳丢失")
        var take = Take(id:UUID(),createdAt:Date(),filename:"dry.wav",songName:"回归样片",mediaPath:nil,videoStartSeconds:0,duration:0,sampleRate:48000,interrupted:true)
        try take.save(in:root)
        let duration=Double(result.frames)/48000
        try require(Take.loadAll(in:root).first?.duration==duration,"未从中断录音恢复时长")
        take.duration=duration; take.accompanimentPath=dry.path; take.hasBacking=true
        let request=TakeReviewRequest(take:take,vocalURL:dry,outputUID:nil)
        let ff=try StudioMedia.resource("ffmpeg")
        let movie=root.appendingPathComponent("camera.mov")
        let silent=root.appendingPathComponent("no-audio.mov")
        let base=["-nostdin","-v","error","-f","lavfi","-i","testsrc2=size=240x136:rate=30:duration=3"]
        _ = try StudioMedia.run(ff,base+["-ss","0.64","-i",dry.path,"-t","3","-c:v","libx264","-c:a","aac",movie.path],in:root)
        _ = try StudioMedia.run(ff,["-nostdin","-v","error","-i",movie.path,"-c:v","copy","-an",silent.path],in:root)
        let match=try await StudioMedia.match(movie:movie,request:request,vocalStart:0,folder:root)
        try require(abs(match.offset+0.64)<0.09,"摄像音轨偏移 \(match.offset)")
        let noAudio=try await StudioMedia.match(movie:silent,request:request,vocalStart:0,folder:root)
        try require(!noAudio.reliable && abs(noAudio.videoDuration-3)<0.06,"无声视频手动对齐")
        let hdr=root.appendingPathComponent("hdr.mov")
        _ = try StudioMedia.run(ff,base+["-t","2","-vf","format=yuv420p10le","-c:v","libx265","-preset","ultrafast","-x265-params","pools=1:frame-threads=1:colorprim=bt2020:transfer=arib-std-b67:colormatrix=bt2020nc","-tag:v","hvc1","-color_trc","arib-std-b67","-color_primaries","bt2020","-colorspace","bt2020nc",hdr.path],in:root)
        let hdrInfo=try await StudioMedia.match(movie:hdr,request:request,vocalStart:0,folder:root)
        let sdr=try await StudioMedia.render(file:hdrInfo,mix:dry,start:0.5,end:1.5,offset:0,center:0.5,folder:root)
        let delivered=AVURLAsset(url:sdr)
        let hdrClipDuration=try await delivered.load(.duration).seconds
        let descriptions=try await delivered.loadTracks(withMediaType:.video).first?.load(.formatDescriptions)
        let transfer=descriptions?.first.flatMap {CMFormatDescriptionGetExtension($0,extensionKey:kCMFormatDescriptionExtension_TransferFunction) as? String}
        try require(abs(hdrClipDuration-1)<0.07 && transfer == AVVideoTransferFunction_ITU_R_709_2,"HLG 片段的 SDR 输出")
        let session=StudioSession(request,delay:0,patch:nil,exportDirectory:root.appendingPathComponent("exports"))
        session.preset=StudioVoice.factory[0]; session.movie=silent
        await session.process()
        try require(session.video != nil && session.preview==nil && session.canAudition,"无声视频应先让用户确认。\(session.status)")
        session.edit(\.from,0.4); session.edit(\.to,1.4)
        session.adjustOffset(1/30.0)
        try require(session.from==0.4 && session.to==1.4,"微调对齐保留裁剪范围")
        session.manualOK=true; await session.process()
        guard let preview=session.preview else { throw AppFailure(message:"竖屏预览失败。\(session.status)") }
        let clip=AVURLAsset(url:preview)
        let size=try await clip.loadTracks(withMediaType:.video).first?.load(.naturalSize)
        let audio=try await clip.loadTracks(withMediaType:.audio)
        let length=try await clip.load(.duration).seconds
        try require(size?.width==1080 && size?.height==1920 && !audio.isEmpty && abs(length-1)<0.06,"替换音轨、裁剪或输出尺寸有误")
        await session.process()
        try require(session.preview==preview,"重复生成了同一份预览")
        let account=StudioAccount(id:"test-a",platform:"douyin",username:nil,displayName:"测试",isLoggedIn:true)
        session.accounts=[account];session.selectAccount(account.id)
        let ledger=session.key
        defer {
            UserDefaults.standard.removeObject(forKey:ledger)
            UserDefaults.standard.removeObject(forKey:"studio.lastAccount."+take.id.uuidString)
        }
        guard let draft=session.submission() else {throw AppFailure(message:"无法确认投稿草稿。")}
        var count=0
        let submit:(URL,String,String) async throws -> String = { url,title,id in
            try require(files.fileExists(atPath:url.path) && url != preview && title==take.songName && id==account.id,"投稿的持久副本、账号或标题有误")
            count+=1;return "simulated"
        }
        let success:(String) async throws -> StudioGroup = { _ in
            StudioGroup(status:"success",targets:[StudioTarget(status:"success",error:nil,postUrl:nil)])
        }
        await session.send(draft,publish:submit,query:success)
        await session.send(draft,publish:submit,query:success)
        try require(count==1 && UserDefaults.standard.string(forKey:ledger)=="simulated","同一账号重复投稿")
        await session.poll { _ in
            session.selectAccount("test-b")
            return StudioGroup(status:"failed",targets:[StudioTarget(status:"failed",error:nil,postUrl:nil)])
        }
        try require(UserDefaults.standard.string(forKey:ledger)=="simulated","迟到的结果覆盖了另一个账号")
        session.edit(\.center,0.7)
        try require(!files.fileExists(atPath:preview.path) && session.preview==nil,"旧预览未回收")
        print("录音保存、混音、对齐、裁剪、预览复用和模拟投稿通过")
    }
}
