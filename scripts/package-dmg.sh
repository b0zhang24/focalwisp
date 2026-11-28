#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
version=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' Resources/Info.plist)
minimum=$(/usr/libexec/PlistBuddy -c 'Print :LSMinimumSystemVersion' Resources/Info.plist)
work_dir=$(mktemp -d /private/tmp/focalwisp-release.XXXXXX)
mount_dir="$work_dir/mount"
verify_dir="$work_dir/verify"
cleanup() {
    for mounted in "$verify_dir" "$mount_dir"; do
        if [ -d "$mounted/FocalWisp.app" ]; then
            hdiutil detach "$mounted" -quiet || hdiutil detach "$mounted" -force -quiet || true
        fi
    done
    rm -rf "$work_dir"
}
trap cleanup EXIT
FOCALWISP_BUILD_DIR="$work_dir/build" ./scripts/build.sh
mkdir -p "$work_dir/stage/.background" "$mount_dir" "$verify_dir" dist
app="$work_dir/build/FocalWisp.app"
ditto "$app" "$work_dir/stage/FocalWisp.app"
ln -s /Applications "$work_dir/stage/Applications"
cp Resources/FocalWisp.icns "$work_dir/stage/.VolumeIcon.icns"
xcrun swiftc -swift-version 5 -module-cache-path "$work_dir/build/cache" \
    -target "$(uname -m)-apple-macos$minimum" scripts/dmg-background.swift -o "$work_dir/background"
"$work_dir/background" "$work_dir/stage/.background/background.png" "$version"
cat > "$work_dir/stage/安装说明.txt" <<NOTES
FocalWisp $version

安装
1. 将 FocalWisp 拖入 Applications（应用程序）。
2. 从应用程序目录打开 FocalWisp，然后推出此磁盘映像。
3. 从项目构建版本切换时，在「管理连接」为已有客户端重新连接一次；旧 hook 路径会替换，不会重复添加。

系统要求
macOS $minimum 或更新版本；支持 Apple 芯片和 Intel Mac。
需要本机 Python 3.9+（包含 sqlite3），本包未内置 Python。
支持 Apple 芯片和 Intel 的 Homebrew Python；可在终端运行 brew install python 安装。
已有 Command Line Tools Python 也可使用，应用启动器会自动检查版本及 sqlite3。

签名
此包为本地 ad hoc 签名，尚未经过 Apple 公证。
若系统阻止打开，请先确认文件来源，再参照 Apple 官方说明处理：
https://support.apple.com/102445
对外发布且希望通过标准 Gatekeeper 验证，需要 Developer ID 签名及 Apple 公证。

卸载
删除应用前，在「管理连接」为已接入客户端点击「移除 hooks」。
也可运行：/bin/sh /Applications/FocalWisp.app/Contents/Resources/focalwisp disconnect all
这只移除 FocalWisp 的 hooks，保留其他工具配置和会话记录；升级时无需断开。

数据
偏好、会话状态和 hook 备份保存在当前用户目录；替换应用不会删除这些数据。

Installation (English)
Drag FocalWisp to Applications, launch it from Applications, then eject this disk image.
Requires macOS $minimum+, Apple silicon or Intel, and local Python 3.9+ with sqlite3.
Install Python with brew install python, or use an existing compatible Command Line Tools Python.
This package is ad hoc signed and has not been notarized by Apple.
Reconnect existing clients in Manage Connections after moving from a development build.
Before uninstalling, use Remove Hooks in Manage Connections, or run:
/bin/sh /Applications/FocalWisp.app/Contents/Resources/focalwisp disconnect all
Upgrading does not require removing hooks. Other settings and session records are preserved.
NOTES
hdiutil create -ov -size 32m -fs HFS+ -volname "FocalWisp $version" \
    -srcfolder "$work_dir/stage" -format UDRW "$work_dir/layout.dmg"
hdiutil attach "$work_dir/layout.dmg" -mountpoint "$mount_dir" -nobrowse -noautoopen -quiet
xcrun SetFile -a C "$mount_dir"
if [ "${FOCALWISP_SKIP_DMG_LAYOUT:-0}" != "1" ]; then
    /usr/bin/osascript scripts/dmg-layout.applescript "$mount_dir"
fi
sync
hdiutil detach "$mount_dir" -quiet
hdiutil convert "$work_dir/layout.dmg" -format UDZO -imagekey zlib-level=9 \
    -o "$work_dir/FocalWisp-$version-universal.dmg"
hdiutil verify "$work_dir/FocalWisp-$version-universal.dmg"
hdiutil attach "$work_dir/FocalWisp-$version-universal.dmg" -readonly -mountpoint "$verify_dir" -nobrowse -noautoopen -quiet
codesign --verify --deep --strict "$verify_dir/FocalWisp.app"
xcrun lipo "$verify_dir/FocalWisp.app/Contents/MacOS/FocalWisp" -verify_arch arm64 x86_64
test "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$verify_dir/FocalWisp.app/Contents/Info.plist")" = "$version"
test "$(readlink "$verify_dir/Applications")" = /Applications
hdiutil detach "$verify_dir" -quiet
output="FocalWisp-$version-universal.dmg"
mv "$work_dir/$output" "dist/$output"
(cd dist && shasum -a 256 "$output" > "$output.sha256")
printf '%s\n' "$PWD/dist/$output"
