on run arguments
    set volumeFolder to POSIX file (item 1 of arguments) as alias
    tell application "Finder"
        open volumeFolder
        set installerWindow to container window of volumeFolder
        set current view of installerWindow to icon view
        set toolbar visible of installerWindow to false
        set statusbar visible of installerWindow to false
        set bounds of installerWindow to {240, 160, 880, 590}
        set viewOptions to icon view options of installerWindow
        set arrangement of viewOptions to not arranged
        set icon size of viewOptions to 80
        set text size of viewOptions to 12
        set background picture of viewOptions to file ".background:background.png" of volumeFolder
        set position of item "FocalWisp.app" of volumeFolder to {180, 180}
        set position of item "Applications" of volumeFolder to {460, 180}
        set position of item "安装说明.txt" of volumeFolder to {320, 305}
        update volumeFolder without registering applications
        delay 1
        close installerWindow
    end tell
end run
