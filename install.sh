#!/bin/bash
set -euo pipefail
R="$(cd "$(dirname "$0")" && pwd)"
APPS="$HOME/Applications"
DEST="$APPS/录唱 · 阿乡版.app"
BUILD="1.1.1"
VERIFY_ONLY=0
if [ "${1:-}" = --verify-only ]; then VERIFY_ONLY=1; fi
LOG="$HOME/Library/Logs/ShengJian-install.log"
CACHE="$HOME/Library/Caches/studio.shengjian.setup"
mkdir -p "$APPS" "$CACHE" "$(dirname "$LOG")"
exec 3>&1 >>"$LOG" 2>&1
say(){ printf '%s\n' "$1"; printf 'STUDIO %s\n' "$1" >&3; }
die(){ say "$1"; exit 1; }
# Keep this descriptor open through the installation. The kernel releases the lock on exit.
exec 9>"$CACHE/install.lock"
/usr/bin/perl -e 'flock(STDIN, 6) or exit 1' <&9 || die "另一个安装器正在运行，请等它完成后再试。"
if [ -d "$DEST" ] && [ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$DEST/Contents/Info.plist" 2>/dev/null || true)" != "studio.shengjian.singer" ]; then die "用户应用程序目录中已有同名应用，请先核对。"; fi
SYS=$(/usr/bin/sw_vers -productVersion); [ "${SYS%%.*}" -ge 14 ] || die "录唱工作台需要 macOS 14 或更新版本。"
ARCH="$(uname -m)"
if [ "$(sysctl -in sysctl.proc_translated 2>/dev/null || true)" = 1 ]; then ARCH=arm64; fi
case "$ARCH" in arm64|x86_64) ;; *) die "此 Mac 的芯片暂不支持。";; esac
PREBUILT="$R/compiled/$ARCH/KTake"
STAGE=$(mktemp -d "$APPS/.shengjian-XXXXXXXX")
MOUNT1="$STAGE/ktake-disk"; MOUNT2="$STAGE/post-disk"
cleanup(){
 local safe=1
 for mount in "$MOUNT1" "$MOUNT2"; do
   if /sbin/mount | /usr/bin/grep -Fq " on $mount ("; then /usr/bin/hdiutil detach "$mount" >/dev/null 2>&1 || safe=0; fi
 done
 if [ -d "$STAGE/previous.app" ] && [ ! -d "$DEST" ]; then
   /bin/mv "$STAGE/previous.app" "$DEST" || { safe=0; say "旧版保存在 $STAGE/previous.app"; }
 fi
 if [ "$safe" = 1 ]; then case "$STAGE" in "$APPS"/.shengjian-*) /bin/rm -rf -- "$STAGE";; esac; fi
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
fetch(){
 local url="$1" name="$2" digest="$3"
 local file="$CACHE/$name"
 if [ -f "$file" ] && [ "$(/usr/bin/shasum -a 256 "$file" | awk '{print $1}')" = "$digest" ]; then return; fi
 /usr/bin/curl -fLsS --retry 3 --connect-timeout 15 --max-time 900 -o "$STAGE/$name.part" "$url"
 [ "$(/usr/bin/shasum -a 256 "$STAGE/$name.part" | awk '{print $1}')" = "$digest" ] || die "下载文件校验失败：$name。请查看日志。"
 /bin/mv -f "$STAGE/$name.part" "$file"
}
install_studio(){
if [ ! -f "$PREBUILT" ]; then
 if ! /usr/bin/xcode-select -p >/dev/null 2>&1 || ! /usr/bin/xcrun -f swiftc >/dev/null 2>&1; then
    say "正在打开 Apple 命令行工具安装窗口…"; /usr/bin/xcode-select --install || true; exit 75
 fi
fi
say "正在准备 KTake 录唱资源…"
fetch "https://github.com/rifflelin/ktake/releases/download/v0.10.18/KTake-0.10.18-macOS-universal.dmg" ktake-0.10.18.dmg 4e22b1aaa82594048d6bd286bafd105af1255bd4369f8fa84e73982911de9b0a
mkdir "$MOUNT1";/usr/bin/hdiutil attach "$CACHE/ktake-0.10.18.dmg" -readonly -nobrowse -mountpoint "$MOUNT1"
APP="$STAGE/录唱 · 阿乡版.app"; /usr/bin/ditto "$MOUNT1/KTake.app" "$APP"
OUT="$APP/Contents/MacOS/KTake"; RES="$APP/Contents/Resources"
if [ -f "$PREBUILT" ];then /bin/cp "$PREBUILT" "$OUT";/bin/chmod 755 "$OUT"
else
 say "正在本机编译录唱工作台与 Audio Unit 插件宿主…"
 SHA=6a5702e4f86fdef050650f9d5b1a99e53b62258a
 fetch "https://codeload.github.com/rifflelin/ktake/zip/$SHA" ktake-src.zip a0fba3d4565c6b0bad943c52c58f5b603ebcce68413589f56e88310c75b343cf
 /usr/bin/ditto -x -k "$CACHE/ktake-src.zip" "$STAGE/src"
 SRC="$STAGE/src/ktake-$SHA"
 (cd "$SRC"; /usr/bin/patch -f -p1 < "$R/KTake.patch"; /usr/bin/patch -f -p1 < "$R/Interface.patch"; /bin/cp "$R"/Studio*.swift Sources/KTVPro/; MACOSX_DEPLOYMENT_TARGET=14.0 /usr/bin/xcrun swiftc -swift-version 5 -parse-as-library -target "$ARCH-apple-macosx14.0" -O -whole-module-optimization -module-name KTake Sources/KTVPro/*.swift -o "$STAGE/main")
 /bin/cp "$STAGE/main" "$OUT"
fi
say "正在准备竖屏视频编码器…"
if [ "$ARCH" = arm64 ]; then
 W=imageio_ffmpeg-0.6.0-py3-none-macosx_11_0_arm64.whl
 fetch "https://files.pythonhosted.org/packages/40/5c/f3d8a657d362cc93b81aab8feda487317da5b5d31c0e1fdfd5e986e55d17/$W" "$W" b1ae3173414b5fc5f538a726c4e48ea97edc0d2cdc11f103afee655c463fa742
else
 W=imageio_ffmpeg-0.6.0-py3-none-macosx_10_9_intel.macosx_10_9_x86_64.whl
 fetch "https://files.pythonhosted.org/packages/da/58/87ef68ac83f4c7690961bce288fd8e382bc5f1513860fc7f90a9c1c1c6bf/$W" "$W" 9d2baaf867088508d4a3458e61eeb30e945c4ad8016025545f66c4b5aaef0a61
fi
file=$(/usr/bin/unzip -Z1 "$CACHE/$W" | awk '/^imageio_ffmpeg\/binaries\/ffmpeg-/{print;exit}')
[ -n "$file" ] || die "编码器归档格式异常。"
/usr/bin/unzip -p "$CACHE/$W" "$file" > "$RES/ffmpeg"
cp "$R/studio-align" "$RES/studio-align";chmod +x "$RES/ffmpeg" "$RES/studio-align"
/bin/cp "$R/studio-color" "$RES/studio-color"; /bin/chmod 755 "$RES/studio-color"
/usr/bin/codesign --force -s - "$RES/studio-color"
/bin/cp "$R/AppIcon.icns" "$RES/AppIcon.icns"
/usr/bin/ditto "$R/Voice" "$RES/Voice"
if [ -d "$R/Extras" ]; then /usr/bin/ditto "$R/Extras" "$RES/Extras"; fi
printf '%s\n' "$BUILD" > "$RES/StudioBuild"
P="$APP/Contents/Info.plist"
for pair in "CFBundleIdentifier studio.shengjian.singer" "CFBundleName 录唱 · 阿乡版" "CFBundleDisplayName 录唱 · 阿乡版" "CFBundleShortVersionString $BUILD"; do
  key="${pair%% *}"; value="${pair#* }"; /usr/bin/plutil -replace "$key" -string "$value" "$P"
done
/usr/bin/codesign --force -s - "$RES/ffmpeg"
/usr/bin/codesign --force -s - "$RES/studio-align"
/usr/bin/codesign --force -s - "$APP"
/usr/bin/codesign --verify --strict "$APP"
"$RES/ffmpeg" -version | head -n 1 || true
# Local health check exercises AVFoundation and the built-in AU effect on this Mac.
"$OUT" --studio-check &
CHECK_PID=$!
/usr/bin/perl -e 'sleep 90; kill "TERM", $ARGV[0]' "$CHECK_PID" &
TIMER_PID=$!
check_status=0
wait "$CHECK_PID" || check_status=$?
kill "$TIMER_PID" 2>/dev/null || true
wait "$TIMER_PID" 2>/dev/null || true
[ "$check_status" = 0 ] || die "录唱工作台的真机自检未通过，请查看日志中的具体项目。"
if [ "$VERIFY_ONLY" = 1 ]; then
 "$OUT" --studio-regression
 say "安装包及录唱工作台自检通过。"; return 0
fi
if [ -d "$DEST" ];then /bin/mv "$DEST" "$STAGE/previous.app"; fi
/bin/mv "$APP" "$DEST" || die "安装目录不可写。"
}
if [ "$VERIFY_ONLY" = 1 ] || [ "$(cat "$DEST/Contents/Resources/StudioBuild" 2>/dev/null || true)" != "$BUILD" ] || ! /usr/bin/codesign --verify --strict "$DEST"; then
 install_studio
fi
if [ "$VERIFY_ONLY" = 1 ]; then exit 0; fi
say "录唱工作台已安装，正在检查 MultiPost…"
if [ ! -d "$APPS/MultiPost.app" ] && [ ! -d "/Applications/MultiPost.app" ] && [ ! -d "/Applications/MultiPost Desktop.app" ]; then
 install_post(){
  if [ "$ARCH" = arm64 ];then cpu=arm64; sum=30e3340f1c70f06ca068538dc01aff1fd4aaf1d32ad448d0179c5e1b695df63f;else cpu=x64;sum=5030cd51c7f72441b92d8f1ff1cad16df71c7629fb2504ee1a1be64c36070fd8;fi
  name="multipost-desktop-0.5.2-$cpu.dmg"
  fetch "https://github.com/leaperone/MultiPost-Desktop-Release/releases/download/v0.5.2/$name" "$name" "$sum" || return 1
  mkdir "$MOUNT2" && /usr/bin/hdiutil attach "$CACHE/$name" -readonly -nobrowse -mountpoint "$MOUNT2" || return 1
  for app in "$MOUNT2"/*.app;do [ -d "$app" ] || continue
     /usr/bin/ditto "$app" "$STAGE/MultiPost.app" && /bin/mv "$STAGE/MultiPost.app" "$APPS/MultiPost.app" && return 0
  done; return 1
 }
 (set -e; install_post) || say "录唱已安装；MultiPost 可从工作台的发布设置安装。"
fi
if [ "${1:-}" != --no-launch ]; then /usr/bin/open "$DEST"; fi

