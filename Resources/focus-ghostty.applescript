on run argv
    set terminalTTY to item 1 of argv
    tell application id "com.mitchellh.ghostty"
        repeat with t in terminals
            if (tty of t as text) is terminalTTY then
                focus t
                activate
                return
            end if
        end repeat
    end tell
    error "terminal-closed"
end run
