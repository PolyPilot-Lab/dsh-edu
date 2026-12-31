on run
    set controller to quoted form of (POSIX path of (path to resource "host.sh"))
    repeat
        try
            set details to do shell script controller & " status"
            if details is "not running" then
                set action to button returned of (display dialog "本机 Agent 主机未运行。启动后仅监听本机回环地址。" with title "DSH Go Host" buttons {"关闭", "启动"} default button "启动" with icon 1)
                if action is "关闭" then return
                do shell script controller & " start"
            else
                set action to button returned of (display dialog "主机运行中" & return & details & return & return & "关闭窗口后主机继续运行。" with title "DSH Go Host" buttons {"停止主机", "刷新", "关闭"} default button "关闭" with icon 1)
                if action is "关闭" then return
                if action is "停止主机" then
                    display dialog "停止主机会结束它管理的所有 Agent 会话。" with title "DSH Go Host" buttons {"取消", "确认停止"} default button "取消" cancel button "取消" with icon caution
                    do shell script controller & " stop"
                end if
            end if
        on error reason number n
            if n is not -128 then display alert "DSH Go Host" message reason as critical
            return
        end try
    end repeat
end run
