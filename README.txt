声笺录唱 1.0 的改版源码
在 macOS 14+、Apple 命令行工具和有效的 macOS SDK 下，在此目录运行 ./build-mac.sh。脚本下载固定版本的 KTake、校验摘要、应用补丁，编译 Apple 芯片和 Intel 版本并生成图形安装器。初次编译需要从 GitHub 获取 KTake。歌手使用已经打包的图形安装器即可。
StudioVoice.swift、StudioPitch.swift 和 Voice/presets.json 管理专属预设与调音；StudioRack.swift 负责 AU 插件；StudioMedia.swift 和 align.c 负责混音与画面对齐；StudioPost.swift 连接本机 MultiPost API。
Airwindows 和移植代码的权利声明在 Airwindows 目录。
