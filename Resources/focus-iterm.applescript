on run argv
    set sessionKey to item 1 of argv
    tell application id "com.googlecode.iterm2"
        repeat with w in windows
            repeat with t in tabs of w
                repeat with s in sessions of t
                    if (id of s as text) is sessionKey or (tty of s as text) is sessionKey then
                        select w
                        select t
                        select s
                        activate
                        return
                    end if
                end repeat
            end repeat
        end repeat
    end tell
    error "原 iTerm2 分屏已经关闭。"
end run
