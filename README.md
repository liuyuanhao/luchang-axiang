# 录唱 · 阿乡版

为乡悦制作的 macOS 录唱工作台。用 USB 连接 PD200X，选好伴奏后录唱。唱完可以试听混音，拖入同一遍演唱的 iPhone 视频，预览竖屏成片并确认发布。

## 安装

[下载 Mac 安装包](downloads/Luchang-Axiang-1.1.0-Mac.zip?raw=1)

支持 macOS 14 及更新版本，包含 Apple 芯片和 Intel 两种构建。解压 Mac 安装包，打开「录唱 · 阿乡版安装器」。首次安装会联网下载 KTake 资源、FFmpeg 和 MultiPost。图形安装器使用临时签名，未经 Apple 公证。

## 常用操作

- **录唱**显示当前歌曲、麦克风和最近录音。首次点击「启用麦克风」后可以「开始录唱」。
- **曲库**支持本地导入、曲目搜索和伴奏管理。「我的录音」中可以试听、混音、剪片和补录。
- 14 个阿乡人声预设包含近唱、抒情副歌、齿音控制、磁带染色与轻修音。除内置效果外，也支持已安装的兼容 AU 插件。
- 手机视频保留现场声，便于与独立麦克风录音匹配。预览通过后可保存 MP4，或从本机 MultiPost 向选好的账号提交。

## 在 Mac 上构建

安装 Apple 命令行工具后，在项目目录运行：

```sh
./build-mac.sh
```

脚本校验固定版本的上游源码，依次应用 `KTake.patch` 和 `Interface.patch`，加入本仓库的 Swift 与音频工具，生成双架构图形安装器。安装时会在目标机器上自检音频输出、AU 效果、预设和编码器。

原生界面位于 `StudioHome.swift`、`StudioDesk.swift`、`StudioEffectsView.swift` 和 `Interface.patch`。人声预设位于 `Voice/presets.json` 和 `StudioVoice.swift`。Airwindows 的许可文件在 `Airwindows/`。

[KTake](https://github.com/rifflelin/ktake) · [Airwindows](https://github.com/airwindows/airwindows) · [MultiPost](https://multipost.app/install)
