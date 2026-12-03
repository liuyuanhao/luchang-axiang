import SwiftUI
import AVFoundation
import AVKit
import AppKit
import UniformTypeIdentifiers

struct StudioSubmission {
    let preview: URL
    let account: StudioAccount
    let title: String
}

@MainActor
final class StudioSession: ObservableObject {
    let request: TakeReviewRequest, delay: Int, patch: UUID?
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("ShengJian-" + UUID().uuidString)
    let player = AVPlayer()
    let exportDirectory: URL
    @Published var preset = StudioPreset.current
    @Published var title: String
    @Published var movie: URL?
    @Published var video: StudioFile?
    @Published var from = 0.0
    @Published var to = 0.0
    @Published var offset = 0.0
    @Published var center = 0.5
    @Published var preview: URL?
    @Published var busy = false
    @Published var posting = false
    @Published var refreshing = false
    @Published var status = ""
    @Published var accounts = [StudioAccount]()
    @Published var account = ""
    @Published var allPlatforms = UserDefaults.standard.bool(forKey:"studio.allPlatforms")
    var platformName: String { accounts.first(where: { $0.id == account })?.platformName ?? "抖音" }
    @Published var manualOK = false
    @Published var group = ""
    @Published var submitted = false
    private var automatic: AutomaticTakeMix?, plan: TakeMix?
    private var renderedPreset: StudioPreset?
    private var checking = false
    init(_ request: TakeReviewRequest, delay: Int, patch: UUID?, exportDirectory: URL? = nil) {
        self.exportDirectory = exportDirectory ?? FileManager.default.urls(for:.moviesDirectory,in:.userDomainMask)[0].appendingPathComponent("声笺作品")
        self.request = request; self.delay = delay; self.patch = patch
        title = request.take.songName
        player.audioOutputDeviceUniqueID = request.outputUID
        let last = UserDefaults.standard.string(forKey:"studio.lastAccount."+request.id.uuidString) ?? ""
        account = last
        group = UserDefaults.standard.string(forKey:"studio.post."+request.id.uuidString+"."+last) ?? ""
        submitted = !group.isEmpty
    }
    deinit { try? FileManager.default.removeItem(at: folder) }
    var interval: ClosedRange<Double>? {
        guard let video, let plan else { return nil }
        return StudioMedia.bounds(file:video, mixDuration:plan.duration, offset:offset)
    }
    func dirty() {
        player.pause()
        player.replaceCurrentItem(with:nil)
        if let preview { try? FileManager.default.removeItem(at:preview) }
        preview = nil
    }
    func adjustOffset(_ value: Double) {
        guard value.isFinite, value != offset else { return }
        offset = value
        dirty()
        if let range = interval {
            from = min(range.upperBound, max(range.lowerBound, from))
            to = min(range.upperBound, max(range.lowerBound, to))
        }
    }
    func edit(_ key: ReferenceWritableKeyPath<StudioSession, Double>, _ value: Double) {
        guard value.isFinite, self[keyPath:key] != value else { return }
        self[keyPath:key] = value
        dirty()
    }
    var canAudition: Bool { automatic != nil && renderedPreset == preset }
    func mix() async throws {
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        if plan == nil {
            guard var backing = request.backingURL else { throw AppFailure(message:"这条录音没有伴奏。请先在曲库选一首伴奏再录唱。") }
            if request.take.accompanimentPath != nil, let shift = request.take.pitchSemitones, shift != 0 {
                backing = try await PitchRenderer.prepare(source:backing,semitones:shift)
            }
            let version = request.versions.first { $0.id == (patch ?? request.take.adoptedPunchID) }
            plan = try await TakeMix.build(for:request,backingURL:backing,vocalDelayMS:delay,patch:version)
        }
        guard let plan, renderedPreset != preset || automatic == nil else { return }
        let choice=preset
        automatic = try await AutomaticTakeMix.prepare(from:plan,applyPitch:choice.tune,vocalTrimDB:Float(choice.voiceDB),preset:choice) { [weak self] phase in
            Task { @MainActor in self?.status = phase.rawValue }
        }
        renderedPreset=choice
    }
    func process() async {
        guard !busy && !posting else { return }
        busy = true; defer { busy=false }
        if renderedPreset != preset { dirty() }
        do {
            try await mix()
            guard let movie, let plan else { status=""; return }
            if video?.movie != movie {
                status="正在整首录音中寻找对应的画面…"
                let match=try await StudioMedia.match(movie:movie,request:request,vocalStart:plan.vocalStart,folder:folder)
                video=match; offset=match.offset; manualOK=false
                from=interval?.lowerBound ?? 0; to=interval?.upperBound ?? 0
            }
            guard video?.reliable == true || manualOK else { status="自动对齐不确定。请试看片段并微调嘴型。"; return }
            if preview == nil { try await render() }
        } catch { status=error.localizedDescription }
    }
    func render() async throws {
        guard let video, let automatic, let range=interval, from>=range.lowerBound-0.001, to<=range.upperBound+0.001, to-from>=0.25 else { throw AppFailure(message:"这段画面与混音没有足够重叠。请调整对齐位置或起止时间。") }
        dirty(); status="正在制作竖屏预览…"
        let url=try await StudioMedia.render(file:video,mix:automatic.url,start:from,end:to,offset:offset,center:center,folder:folder)
        preview=url; player.replaceCurrentItem(with:AVPlayerItem(url:url)); player.play()
        status=""
    }
    func receive(_ url: URL) {
        guard !posting else {return}
        guard !busy || movie == nil else {status="正在处理当前素材，请稍候。";return}
        guard ["mov","mp4","m4v"].contains(url.pathExtension.lowercased()) else {status="请拖入 iPhone 视频（MOV 或 MP4）。";return}
        movie=url; video=nil; dirty(); if !busy {Task {await process()}}
    }
    func audition() {
        guard canAudition, let automatic else { return }
        player.replaceCurrentItem(with:AVPlayerItem(url:automatic.url)); player.play(); status="正在试听当前效果。"
    }
    func refreshAccounts() async -> Bool {
        guard !refreshing && !posting else { return false }
        refreshing = true
        defer { refreshing = false }
        do {
            let list=try await StudioPost.accounts(allPlatforms:allPlatforms); accounts=list
            let expired = !account.isEmpty && !list.contains(where:{$0.id==account})
            if expired { account = "" }
            else if account.isEmpty && list.count == 1 { account = list[0].id }
            restoreAccount(); if list.isEmpty { status=allPlatforms ? "请在 MultiPost 登录支持视频的平台账号。" : "请在 MultiPost 桌面版登录抖音账号。" }
            if expired { status="原发布账号已退出，请重新选择账号。" }
            else if account.isEmpty && !list.isEmpty { status="请选择发布账号。" }
            return !expired && !account.isEmpty
        } catch {accounts=[]; status=error.localizedDescription;return false}
    }
    private func durableCopy(_ source:URL, title:String) async throws -> URL {
        let base=exportDirectory
        let clean=title.components(separatedBy:CharacterSet(charactersIn:"/:\n\r")).joined(separator:" ").trimmingCharacters(in:.whitespacesAndNewlines)
        let dest=base.appendingPathComponent("\(String(clean.prefix(55)))-\(source.deletingPathExtension().lastPathComponent).mp4")
        return try await Task.detached(priority:.userInitiated) {
            let fm=FileManager.default
            try fm.createDirectory(at:base,withIntermediateDirectories:true)
            if fm.fileExists(atPath:dest.path),
               let a=try? source.resourceValues(forKeys:[.fileSizeKey]).fileSize,
               let b=try? dest.resourceValues(forKeys:[.fileSizeKey]).fileSize, a==b { return dest }
            let staging=base.appendingPathComponent(".\(UUID()).mp4")
            defer { try? fm.removeItem(at:staging) }
            try fm.copyItem(at:source,to:staging)
            if fm.fileExists(atPath:dest.path) { _ = try fm.replaceItemAt(dest,withItemAt:staging) }
            else { try fm.moveItem(at:staging,to:dest) }
            return dest
        }.value
    }
    func save() async {
        guard let preview, !busy, !posting else { return }
        busy=true; defer {busy=false}
        do { let url=try await durableCopy(preview,title:title); NSWorkspace.shared.activateFileViewerSelecting([url]) }
        catch { status=error.localizedDescription }
    }
    var key:String { "studio.post."+request.id.uuidString+"."+account }
    func selectAccount(_ id:String) { account=id; restoreAccount() }
    func restoreAccount() {
        guard !account.isEmpty else {group="";submitted=false;return}
        UserDefaults.standard.set(account,forKey:"studio.lastAccount."+request.id.uuidString)
        group=UserDefaults.standard.string(forKey:key) ?? "";submitted = !group.isEmpty
    }
    func submission() -> StudioSubmission? {
        guard let preview, let selected=accounts.first(where:{$0.id==account}), !submitted else {return nil}
        let clean=title.trimmingCharacters(in:.whitespacesAndNewlines)
        return clean.isEmpty ? nil : StudioSubmission(preview:preview,account:selected,title:clean)
    }
    func send(_ item:StudioSubmission,
              publish:(URL,String,String) async throws -> String = StudioPost.publish,
              query:(String) async throws -> StudioGroup = StudioPost.status) async {
        guard !posting, !busy, !submitted, item.preview==preview, item.account.id==account else {return}
        let ledger=key
        guard UserDefaults.standard.string(forKey:ledger)==nil else {restoreAccount();return}
        posting=true; defer {posting=false}
        let dest: URL
        do { dest=try await durableCopy(item.preview,title:item.title) }
        catch {status="保存成片失败。\(error.localizedDescription)";return}
        guard ledger==key, item.preview==preview else {return}
        guard UserDefaults.standard.string(forKey:ledger)==nil else {restoreAccount();return}
        submitted=true; group="unknown"
        UserDefaults.standard.set(group,forKey:ledger)
        do {
            let id=try await publish(dest,item.title,item.account.id)
            UserDefaults.standard.set(id,forKey:ledger)
            guard ledger==key else {return}
            group=id
            await poll(query)
        } catch { status="发布结果需要核对。\(error.localizedDescription) 请查看 MultiPost 发布历史，再决定是否重试。" }
    }
    func poll(_ query:(String) async throws -> StudioGroup = StudioPost.status) async {
        guard !checking, !group.isEmpty, group != "unknown" else {return}
        checking=true;defer {checking=false}
        let id=group, ledger=key
        for _ in 0..<60 {
            do {
                guard group==id, key==ledger else {return}
                let response=try await query(id)
                guard group==id, key==ledger else {return}
                if let t=response.targets.first {
                    switch t.status {
                    case "success": status="MultiPost 已确认提交平台，作品可见性以平台审核为准。";return
                    case "failed","cancelled": status="发布未完成。"+(t.error ?? "请在 MultiPost 查看原因后重试。"); submitted=false;group="";UserDefaults.standard.removeObject(forKey:ledger);return
                    default: status="正在等待平台提交结果…"
                    }
                }
                try await Task.sleep(nanoseconds:2_000_000_000)
            } catch {guard key==ledger, group==id else {return};status="结果尚未确认。请查看 MultiPost 发布历史或再次查询。";return}
        }
        guard key==ledger, group==id else {return}
        status="MultiPost 仍在处理。成片已保存，可以稍后查询。"
    }
}

private struct StudioPlayer: NSViewRepresentable {
    let player: AVPlayer
    func makeNSView(context: Context) -> AVPlayerView {
        let v = AVPlayerView()
        v.controlsStyle = .floating
        v.player = player
        return v
    }
    func updateNSView(_ view: AVPlayerView, context: Context) { view.player = player }
}

struct StudioDesk: View {
    @StateObject private var s: StudioSession
    @Environment(\.dismiss) private var dismiss
    @State private var editor=false
    @State private var settings=false
    @State private var publishConfirm=false
    @State private var submission:StudioSubmission?
    @State private var resetConfirm=false
    @State private var targeted=false
    @State private var token=""
    @State private var port=String(StudioPost.port)
    init(request:TakeReviewRequest, delay:Int=0, patch:UUID?=nil) {
        _s=StateObject(wrappedValue:StudioSession(request,delay:delay,patch:patch))
    }
    var body: some View {
        VStack(alignment:.leading,spacing:13) {
            HStack { Text(s.request.take.songName).font(StudioTheme.title(28)).lineLimit(1).accessibilityAddTraits(.isHeader)
                Spacer(); Button("发布设置") {settings=true}.disabled(s.busy || s.posting || s.refreshing); Button("完成") {s.player.pause();dismiss()}.disabled(s.busy || s.posting) }
            HStack(alignment:.top,spacing:20) {
                ZStack {
                    Rectangle().fill(s.player.currentItem == nil ? StudioTheme.inset : Color.black)
                    if s.player.currentItem != nil { StudioPlayer(player:s.player) }
                    else { VStack(spacing:12) { Image(systemName:"iphone").font(.system(size:36)); Text("拖入 iPhone 演唱视频").font(.headline)
                        Button("选择视频…") {choose()} }.foregroundStyle(StudioTheme.ink) }
                    if targeted { Rectangle().stroke(StudioTheme.accent,lineWidth:2) }
                }.frame(width:234,height:416)
                .onDrop(of:[UTType.fileURL.identifier],isTargeted:$targeted) { items in
                    guard let first=items.first else{return false}
                    _=first.loadObject(ofClass:URL.self) { url,_ in if let url { DispatchQueue.main.async{s.receive(url)} } }
                    return true
                }
                VStack(alignment:.leading,spacing:13) {
                    HStack {Text("人声预设").font(StudioTheme.title(19));Spacer();Button("效果与插件…"){editor=true}}
                    Menu(s.preset.name) { ForEach(StudioVoice.factory) { p in Button(p.name) { s.preset=p; try? p.remember(); Task { await s.process() } } } }
                    Button("试听当前混音") {s.audition()}.disabled(s.busy || !s.canAudition || s.preview != nil)
                    Divider()
                    HStack {Text("画面").font(StudioTheme.title(19));Spacer();Button("更换视频…"){choose()} }
                    if let movie=s.movie {Text(movie.lastPathComponent).font(.caption).lineLimit(1)}
                    if let file=s.video {
                        HStack { Text("画面对齐（秒）");TextField("秒",value:Binding(get:{s.offset},set:s.adjustOffset),format:.number.precision(.fractionLength(3))).frame(width:85)
                            Stepper("",value:Binding(get:{s.offset},set:s.adjustOffset),in:(-max(1,s.request.take.duration))...max(1,file.videoDuration),step:1.0/30).labelsHidden().accessibilityLabel("逐帧调整画面对齐") }
                        if let range=s.interval {
                            HStack { Text("开始");TextField("秒",value:Binding(get:{s.from},set:{s.edit(\.from,$0)}),format:.number.precision(.fractionLength(2)))
                                Text("结束");TextField("秒",value:Binding(get:{s.to},set:{s.edit(\.to,$0)}),format:.number.precision(.fractionLength(2)));Text("秒") }
                            Text(String(format:"可选 %.2f – %.2f 秒",range.lowerBound,range.upperBound)).font(.caption).foregroundStyle(.secondary)
                        }
                        HStack { Text("左右构图");Slider(value:Binding(get:{s.center},set:{s.edit(\.center,$0)}),in:0...1).accessibilityLabel("左右构图") }
                        Button(s.preview == nil ? "试看片段" : "重播预览") {if s.preview != nil {s.player.seek(to:.zero);s.player.play()} else {s.manualOK=true;Task{await s.process()}}}
                    }
                    Divider()
                    LabeledContent("作品标题") { TextField("作品标题",text:$s.title).labelsHidden() }
                    if !s.accounts.isEmpty {
                        Picker("发布账号",selection:Binding(get:{s.account},set:s.selectAccount)){if s.account.isEmpty {Text("选择账号").tag("")};ForEach(s.accounts){Text($0.label).tag($0.id)}}
                    }
                    HStack {Button("保存成片"){Task{await s.save()}}.disabled(s.preview==nil)
                        Button {Task {
                            if await s.refreshAccounts() {
                                if let item=s.submission() {submission=item;publishConfirm=true}
                                else if s.submitted {s.status="这条录音已向该账号提交过，请先核对发布历史。"}
                            } else if s.accounts.isEmpty { settings=true }
                        }} label:{Text("发布到"+s.platformName+"…").padding(.horizontal,12).frame(height:32)}
                            .buttonStyle(StudioActionStyle(emphasis:.primary)).disabled(s.preview==nil || s.submitted || s.title.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty) }
                    if s.submitted { HStack { Button("查发布结果"){Task{await s.poll()}}.disabled(s.group=="unknown"); Button("核对历史后重新发布…"){resetConfirm=true} } }
                }.frame(width:340).disabled(s.busy || s.posting || s.refreshing)
            }
            HStack { if s.busy || s.posting {ProgressView().controlSize(.small)};Text(s.status).font(.callout).textSelection(.enabled).lineLimit(3) }
        }.padding(24).background(StudioTheme.canvas).preferredColorScheme(.light).tint(StudioTheme.accent).frame(width:650).frame(minHeight:520).interactiveDismissDisabled(s.busy || s.posting)
        .task {await s.process()}
        .onDisappear {s.player.pause()}
        .sheet(isPresented:$editor,onDismiss:{Task{await s.process()}}){StudioEffectsView(preset:$s.preset)}
        .sheet(isPresented:$settings){config}
        .confirmationDialog("发布到「\(submission?.account.label ?? "")」？",isPresented:$publishConfirm,presenting:submission){ item in
            Button("确认提交作品"){Task{await s.send(item)}};Button("取消",role:.cancel){}
        } message:{item in Text("「\(item.title)」将提交到所选账号，平台审核后可能公开。")}
        .confirmationDialog("已在 MultiPost 历史里确认需要重新发布？",isPresented:$resetConfirm){ Button("允许重新提交"){s.submitted=false;s.group="";UserDefaults.standard.removeObject(forKey:s.key)}; Button("取消",role:.cancel){} } message:{Text("再次提交可能产生重复作品。")}
    }
    private var config: some View {
        VStack(alignment:.leading,spacing:12){
            HStack {Text("发布设置").font(StudioTheme.title(24)); StudioHint(text:"在 MultiPost 桌面版的设置中启用外部 API，然后复制端口和令牌。")}
            Button("打开 MultiPost"){ let p=FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications/MultiPost.app")
                if FileManager.default.fileExists(atPath:p.path){NSWorkspace.shared.open(p)}
                else if !NSWorkspace.shared.launchApplication("MultiPost") && !NSWorkspace.shared.launchApplication("MultiPost Desktop"){NSWorkspace.shared.open(URL(string:"https://multipost.app/install")!)} }
            Toggle("也显示其他支持视频的平台账号",isOn:$s.allPlatforms)
                .onChange(of:s.allPlatforms){_,value in UserDefaults.standard.set(value,forKey:"studio.allPlatforms")}
            LabeledContent("本机端口"){TextField("本机端口",text:$port).labelsHidden()};LabeledContent("访问令牌"){SecureField("访问令牌",text:$token).labelsHidden()}
            Text(s.status).font(.caption).foregroundStyle(.secondary)
            HStack { Spacer();Button("关闭"){settings=false};Button("保存并连接"){Task {
                do { try StudioPost.configure(token:token.trimmingCharacters(in:.whitespacesAndNewlines),port:Int(port) ?? 0);_ = await s.refreshAccounts()
                    if !s.accounts.isEmpty {s.status="已连接发布账号。";settings=false}
                } catch {s.status=error.localizedDescription}
            }}.disabled(s.refreshing)}
        }.onAppear{token=StudioPost.token()}.padding(20).frame(width:440)
    }
    private func choose(){let p=NSOpenPanel();p.allowedContentTypes=[.movie,.mpeg4Movie,.quickTimeMovie];if p.runModal() == .OK,let u=p.url{s.receive(u)}}
}


