SPINNER_PID=0
SPIN_START=0
SPIN_MSG_FILE="$TEMP_DIR_ROOT/lttc_spin.msg"

start_spinner() {
    local msg="$1"
    echo "$msg" > "$SPIN_MSG_FILE"
    SPIN_START=$(date +%s)
    if [ "$SILENT" = true ]; then return; fi
    tput civis 2>/dev/null
    (
        local W=8 pos=0 frame=0 i bar pac cur_msg
        while :; do
            read -r cur_msg < "$SPIN_MSG_FILE" 2>/dev/null
            [ $((frame % 2)) -eq 0 ] && pac="C" || pac="c"
            bar=""; i=0
            while [ "$i" -lt "$W" ]; do
                if [ "$i" -lt "$pos" ]; then bar="$bar--"
                elif [ "$i" -eq "$pos" ]; then bar="$bar \e[33m$pac\e[0m"
                else bar="$bar \e[90mo\e[0m"; fi
                i=$((i + 1))
            done
            printf "\r\033[K \e[33m[\e[0m%b\e[33m]\e[0m %s" "$bar" "${cur_msg:-$msg}"
            sleep 0.12
            frame=$((frame + 1)); pos=$((pos + 1))
            [ "$pos" -ge "$W" ] && pos=0
        done
    ) &
    SPINNER_PID=$!
}

update_spinner() {
    echo "$1" > "$SPIN_MSG_FILE"
}

stop_spinner() {
    local ok="$1"; local msg="$2"
    local el=$(( $(date +%s) - SPIN_START ))
    if [ "$SILENT" = false ] && [ "$SPINNER_PID" != "0" ]; then
        kill "$SPINNER_PID" 2>/dev/null; wait "$SPINNER_PID" 2>/dev/null
        tput cnorm 2>/dev/null
        local out_str=""
        if [ "$ok" = "0" ]; then out_str=" \e[92m[\0342\0234\0223]\e[0m $msg (${el}s)"
        else out_str=" \e[31m[\0342\0234\0227]\e[0m $msg (${el}s)"; fi
        out_str="$(echo -e "$out_str" | home_mask_filter)"
        printf "\r\033[K%s\n" "$out_str"
        printf '%s\n' "$out_str" >> "$UI_STATE_FILE"
        SPINNER_PID=0
    fi
    write_ttc_log "INFO" "Task '$msg' finished in ${el}s (Status: $ok)."
}

