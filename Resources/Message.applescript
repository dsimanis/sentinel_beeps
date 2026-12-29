on run argv
    set targetHandle to item 1 of argv
    set alertText to item 2 of argv
    with timeout of 15 seconds
        tell application id "com.apple.MobileSMS"
            set senderAccount to first account whose service type is iMessage
            if (enabled of senderAccount) is false then error "Enable iMessage in Messages settings."
            if alertText is not "" then
                set recipient to participant targetHandle of senderAccount
                send alertText to recipient
            end if
        end tell
    end timeout
    return "OK"
end run
