on run argv
    set terminalTTY to item 1 of argv
    tell application id "com.apple.Terminal"
        repeat with w in windows
            repeat with t in tabs of w
                if (tty of t as text) is terminalTTY then
                    set selected of t to true
                    set index of w to 1
                    activate
                    return
                end if
            end repeat
        end repeat
    end tell
    error "terminal-closed"
end run
