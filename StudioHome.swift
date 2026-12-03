import SwiftUI
import AVFoundation

enum StudioPage: String, CaseIterable {
    case home = "录唱", songs = "曲库", takes = "我的录音", devices = "设备"
    var symbol: String {
        switch self { case .home: return "mic"; case .songs: return "music.note.list"
        case .takes: return "waveform"; case .devices: return "slider.horizontal.3" }
    }
}

struct StudioHint: View {
    let text: String
    @State private var open = false
    var body: some View {
        Button { open.toggle() } label: { Image(systemName:"info.circle").frame(width:28,height:28) }
            .buttonStyle(.plain).help(text).accessibilityLabel("说明").accessibilityHint(text)
            .popover(isPresented:$open) { Text(text).padding(14).frame(maxWidth:280) }
    }
}

struct StudioHome: View {
    @ObservedObject var model: SessionModel
    let chooseSong, openStage, openDevices: () -> Void
    let review: (Take) -> Void
    @State private var seeking = false
    @State private var proposedPosition = 0.0

    private var actionTitle: String {
        if model.isFinalizing { return "正在保存录音" }
        if model.isRecording { return "结束并混音" }
        if model.isRecordArmed { return "取消开录" }
        if model.loadingMedia { return "正在准备伴奏" }
        if !model.hasSong { return model.songs.isEmpty ? "导入伴奏" : "去曲库选歌" }
        if !model.microphoneEnabled { return model.enablingMicrophone ? "正在连接麦克风" : "启用麦克风" }
        return model.punchRange == nil ? "开始录唱" : "开始补录"
    }
    private var locked: Bool {
        if model.isRecording || model.isRecordArmed { return false }
        if model.isFinalizing || model.loadingMedia || model.enablingMicrophone { return true }
        if !model.hasSong || !model.microphoneEnabled { return model.busy && model.punchRange == nil }
        return !model.canPressRecord
    }
    private func mainAction() {
        if model.isRecording { model.stopRecording() }
        else if model.isRecordArmed { model.cancelRecordPreparation() }
        else if !model.hasSong { if model.songs.isEmpty { model.importAccompaniment() } else { chooseSong() } }
        else if !model.microphoneEnabled {
            if model.inputs.isEmpty || model.outputs.isEmpty { openDevices() } else { model.enableMicrophone() }
        } else { model.startRecording() }
    }
    private var symbol: String {
        if model.isRecording || model.isRecordArmed { return "stop" }
        return model.hasSong ? "mic" : "music.note.list"
    }
    private func icon(_ label:String, _ sf:String, action:@escaping ()->Void) -> some View {
        Button(action:action) { Image(systemName:sf).font(.system(size:17,weight:.regular)).frame(width:36,height:36) }
            .buttonStyle(.plain).accessibilityLabel(label).help(label)
    }
    var body: some View {
        ScrollView {
            VStack(alignment:.leading,spacing:0) {
                HStack(alignment:.top,spacing:24) {
                    VStack(alignment:.leading,spacing:10) {
                        Text(model.hasSong ? (model.librarySong?.title ?? model.songTitle) : "选一首歌")
                            .font(StudioTheme.title(42)).lineLimit(2).accessibilityAddTraits(.isHeader)
                        if let artist=model.librarySong?.artist, !artist.isEmpty { Text(artist).foregroundStyle(.secondary) }
                    }
                    Spacer(minLength:8)
                    if model.hasSong {
                        VStack(alignment:.trailing,spacing:4) {
                            Text(timeLabel(model.isRecording ? model.recordingSeconds : model.position))
                                .font(StudioTheme.digits(39)).monospacedDigit()
                                .accessibilityLabel(model.isRecording ? "已录时长" : "播放位置")
                                .accessibilityValue(timeLabel(model.isRecording ? model.recordingSeconds : model.position))
                            if model.duration>0 {Text("共 "+timeLabel(model.duration)).font(.caption).foregroundStyle(.secondary)}
                        }
                    }
                }
                HStack(spacing:10) {
                    Button(action:mainAction) { Label(actionTitle,systemImage:symbol).padding(.horizontal,18).frame(height:44) }
                        .buttonStyle(StudioActionStyle(emphasis:.primary)).disabled(locked).keyboardShortcut("r",modifiers:.command)
                    if model.hasSong {
                        icon(model.isPlaying ? "暂停伴奏" : "试听伴奏",model.isPlaying ? "pause" : "play") {model.togglePlayback()}.disabled(model.busy || !model.mediaReady)
                        icon("更换歌曲","music.note.list",action:chooseSong).disabled(model.busy)
                        icon("查看舞台与练唱工具","rectangle.expand.vertical",action:openStage)
                    }
                }.padding(.top,24)
                if let count=model.recordCountdown, count>0 { Text("\(count) 秒后开始").font(StudioTheme.digits(22)).padding(.top,12).accessibilityLabel("\(count) 秒后开始录唱") }
                if model.hasSong {
                    Slider(value:Binding(get:{seeking ? proposedPosition : model.position},set:{newValue in
                        if seeking {proposedPosition=newValue} else {model.seek(to:newValue)}
                    }),in:0...max(1,model.duration),onEditingChanged:{on in
                        if on {proposedPosition=model.position;seeking=true} else {model.seek(to:proposedPosition);seeking=false}
                    }).disabled(!model.mediaReady || model.busy).accessibilityLabel("伴奏播放位置").padding(.top,23)
                    if !model.lyrics.lines.isEmpty {
                        let lines=model.lyrics.lines
                        let i=min(max(0,model.currentLyricIndex ?? 0),lines.count-1)
                        VStack(alignment:.leading,spacing:6) {
                            Text(lines[i].text).font(StudioTheme.title(24))
                            if i+1<lines.count {Text(lines[i+1].text).font(.body).foregroundStyle(.secondary)}
                        }.padding(.vertical,16)
                    }
                }
                Divider().padding(.top,22)
                HStack {
                    Image(systemName:"mic").accessibilityHidden(true)
                    Text(model.inputs.first(where:{$0.id==model.inputID})?.name ?? "选择输入设备").lineLimit(1)
                    Spacer()
                    if model.microphoneEnabled { Text(String(format:"%.0f dBFS",model.meter.peakDB)).font(StudioTheme.digits(16)).accessibilityLabel("输入峰值 \(Int(model.meter.peakDB.isFinite ? model.meter.peakDB : -100)) 分贝") }
                    icon("音频设备设置","slider.horizontal.3",action:openDevices).disabled(model.isRecording || model.isRecordArmed || model.isFinalizing)
                }.frame(minHeight:54)
                if !model.takes.isEmpty {
                    Divider()
                    Text("最近录音").font(StudioTheme.title(22)).padding(.top,22).padding(.bottom,6)
                    ForEach(Array(model.takes.prefix(3))) { take in
                        Button {review(take)} label:{
                            HStack(spacing:12) {
                                Text(take.songName).lineLimit(1)
                                Spacer()
                                Text(take.createdAt,format:.dateTime.month().day().hour().minute()).foregroundStyle(.secondary)
                                Text(timeLabel(take.duration)).font(StudioTheme.digits(16))
                                Image(systemName:"chevron.right").font(.caption)
                            }.contentShape(Rectangle()).frame(minHeight:42)
                        }.buttonStyle(.plain).disabled(model.busy).accessibilityHint("打开这次录音的混音与视频")
                        Divider()
                    }
                }
            }.padding(.horizontal,40).padding(.top,32).padding(.bottom,22)
        }
    }
}
