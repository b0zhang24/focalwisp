on run argv
    set surfaceID to item 1 of argv
    tell application id "com.cmuxterm.app"
        activate
        repeat with panel in terminals
            if (id of panel as text) is surfaceID then
                focus panel
                return
            end if
        end repeat
    end tell
    error "cmux 中已找不到原分屏。"
end run
