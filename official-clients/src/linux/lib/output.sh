awk_time_formatter='
{
    while (match($0, /\[TS:([0-9]+)\]/)) {
        ts = substr($0, RSTART+4, RLENGTH-5) + 0; diff = now - ts
        if (diff < 0) diff = 0
        if (diff < 60) { rel = diff (diff == 1 ? " second ago" : " seconds ago") }
        else if (diff < 3600) { v = int(diff/60); rel = v (v==1 ? " minute ago" : " minutes ago") }
        else if (diff < 86400) { v = int(diff/3600); rel = v (v==1 ? " hour ago" : " hours ago") }
        else { v = int(diff/86400); rel = v (v==1 ? " day ago" : " days ago") }
        pre = substr($0, 1, RSTART-1); post = substr($0, RSTART+RLENGTH)
        $0 = pre "[\033[90m" rel "\033[0m]" post
    }
    print $0
}'

print_dynamic_log() {
    local file="$1"
    if [ -s "$file" ]; then awk -v now="$(date +%s)" "$awk_time_formatter" "$file"; fi
}

ui_echo() {
    if [ "$SILENT" = false ]; then
        local line
        line="$(keep_link_ends "$1")"
        home_mask_refresh
        echo -e "$line" | awk -v now="$(date +%s)" -v sf="$UI_STATE_FILE" -v h1="$HOME_MASK_1" -v h2="$HOME_MASK_2" "$awk_home_mask"'
        { $0 = mask_home($0); if (sf != "") print $0 >> sf }'"$awk_time_formatter"
    fi
}

addon_state_log() {
    local f="$LOG_DIR/LTOC_AddonState.log" key="$1" msg="$2"
    if [ "$(grep -F "$key=" "$f" 2>/dev/null | head -n 1)" != "$key=$msg" ]; then
        write_ttc_log "INFO" "Add-on check: $key $msg"
        { grep -vF "$key=" "$f" 2>/dev/null; printf '%s=%s\n' "$key" "$msg"; } > "$f.tmp" 2>/dev/null && mv -f "$f.tmp" "$f"
    fi
}

is_addon_active() {
    local addon="$1"
    local os_log_id="(Linux)"
    
    local is_deck=false
    if [ "$XDG_CURRENT_DESKTOP" = "gamescope" ] || pgrep -x "gamescope" > /dev/null || is_steamos; then
        is_deck=true
        os_log_id="(Steamdeck)"
    fi

    if [ ! -d "$ADDON_DIR/$addon" ]; then 
        addon_state_log "$addon" "not present in addon folder $os_log_id"
        echo "false"
        return
    fi
    
    if [ "$is_deck" = true ]; then
        if [ -d "$ADDON_DIR/$addon" ]; then 
            addon_state_log "$addon" "present $os_log_id"
            echo "true"
        else 
            addon_state_log "$addon" "missing $os_log_id"
            echo "false"
        fi
        return
    fi
    
    if [ -f "$ADDON_SETTINGS_FILE" ]; then
        if grep -qw "$addon" "$ADDON_SETTINGS_FILE"; then 
            addon_state_log "$addon" "enabled in AddOnSettings.txt $os_log_id"
            echo "true"
        else 
            addon_state_log "$addon" "not listed in AddOnSettings.txt $os_log_id"
            echo "false"
        fi
    else
        if [ -d "$ADDON_DIR/$addon" ]; then 
            addon_state_log "$addon" "present (no AddOnSettings.txt) $os_log_id"
            echo "true"
        else 
            addon_state_log "$addon" "missing (no AddOnSettings.txt) $os_log_id"
            echo "false"
        fi
    fi
}

get_relative_time() {
    local ts=$1; local now=$(date +%s); local diff=$((now - ts))
    if (( diff < 60 )); then (( diff == 1 )) && echo "1 second ago" || echo "$diff seconds ago"
    elif (( diff < 3600 )); then local m=$((diff / 60)); (( m == 1 )) && echo "1 minute ago" || echo "$m minutes ago"
    elif (( diff < 86400 )); then local h=$((diff / 3600)); (( h == 1 )) && echo "1 hour ago" || echo "$h hours ago"
    else local d=$((diff / 86400)); (( d == 1 )) && echo "1 day ago" || echo "$d days ago"; fi
}

format_date() {
    local ts="$1"
    date -d "@$ts" "+%Y-%m-%d %H:%M:%S" 2>/dev/null || echo "Unknown Date"
}

