TTC_SV_NAME="TamrielTradeCentre.lua"
EH_SV_NAME="EsoTradingHub.lua"

ttc_price_table_version() {
    local v=""
    [ -f "$1" ] && v=$(head -n 2 "$1" 2>/dev/null | tr -d '\r' | grep -iE '^--Version[ \t]*=[ \t]*[0-9]+' \
        | grep -oE '[0-9]+' | head -n 1)
    printf '%s' "${v:-0}"
}

ttc_regions() {
    case "$AUTO_SRV" in
        2) printf 'EU' ;;
        3) printf 'NA EU' ;;
        *) printf 'NA' ;;
    esac
}

ttc_ver_disp() { if [ "${1:-0}" = "0" ]; then printf 'None'; else printf '%s' "$1"; fi; }

save_mtime() { stat -c %Y "$1" 2>/dev/null || stat -f %m "$1" 2>/dev/null; }

local_extract() {
    local label="$1" sv="$2" fn="$3" var="$4" snap="$5" out next raw db hist ts output_str raw_line
    LOCAL_RESULT=""
    if [ ! -f "$sv" ]; then LOCAL_RESULT="Not Found"; return 1; fi
    if [ "$ENABLE_DISPLAY" != true ]; then LOCAL_RESULT="Database Off"; return 0; fi
    if [ -f "$snap" ] && [ ! "$sv" -nt "$snap" ]; then LOCAL_RESULT="No New Data"; return 0; fi
    start_spinner "Reading $(basename "$sv")..."
    "$fn" "$sv" "${!var:-0}" "$CURRENT_TIME" > "$TEMP_DIR_ROOT/ltoc_extract.out" 2>> "$LOG_FILE"
    stop_spinner 0 "Read $(basename "$sv")"
    out=$(< "$TEMP_DIR_ROOT/ltoc_extract.out")
    rm -f "$TEMP_DIR_ROOT/ltoc_extract.out"

    next=$(printf '%s\n' "$out" | grep "^MAX_TIME:" | cut -d':' -f2)
    raw=$(printf '%s\n' "$out" | grep -vE "^(MAX_TIME:|DB_UPDATE\||DB_GUILD\||DB_KIOSK\||HISTORY\|)")
    db=$(printf '%s\n' "$out" | grep -E "^(DB_UPDATE\||DB_GUILD\||DB_KIOSK\|)")
    hist=$(printf '%s\n' "$out" | grep "^HISTORY|")

    echo -e "\n\e[0;35m--- $label Extracted Data ---\e[0m" >> "$TEMP_SCAN_FILE"
    if [ -n "$raw" ]; then
        FOUND_NEW_DATA=true
        LOCAL_RESULT="Added to Database"
        printf '%s\n' "$raw" | log_scan_items "$label"
        while IFS='|' read -r ts output_str; do
            if [ "$ts" = "0" ]; then raw_line=" [\e[90mListing\e[0m]$output_str"
            else raw_line=" [TS:$ts]$output_str"; fi
            ui_echo "$raw_line"
            echo -e "$(keep_link_ends "$raw_line")" >> "$TEMP_SCAN_FILE"
        done <<< "$raw"
    else
        LOCAL_RESULT="No New Data"
        ui_echo " \e[90mNo new $label items found.\e[0m"
    fi
    [ -n "$hist" ] && history_merge_report "$DB_DIR/LTTC_History.db" "$hist"
    merge_db_updates "$db"
    if [ -n "$next" ] && [ "$next" != "${!var:-0}" ]; then
        printf -v "$var" '%s' "$next"
        CONFIG_CHANGED=true
    fi
    cp -f "$sv" "$snap" 2>/dev/null
    return 0
}

ttc_local_scan() {
    local_extract "TTC" "$SAVED_VAR_DIR/$TTC_SV_NAME" ttc_extract TTC_LAST_SALE "$SNAP_DIR/ltoc_ttc_snapshot.lua"
    LOCAL_TTC_STATE="$LOCAL_RESULT"
    [ "$LOCAL_RESULT" = "Not Found" ] && LOCAL_TTC_STATE="No $TTC_SV_NAME Yet"
}

ttc_status_lines() {
    local r v pt
    for r in $(ttc_regions); do
        v="$(ttc_price_table_version "$ADDON_DIR/TamrielTradeCentre/PriceTable$r.lua")"
        pt="Price Table $(ttc_ver_disp "$v")"
        [ "$v" = "0" ] && pt="No Price Table"
        status_line "TTC $r" "${LOCAL_TTC_STATE:+$LOCAL_TTC_STATE, }$pt"
    done
}

ttc_status_text() {
    local r out="" v
    for r in $(ttc_regions); do
        v="$(ttc_price_table_version "$ADDON_DIR/TamrielTradeCentre/PriceTable$r.lua")"
        out="${out:+$out\n}TTC $r: ${LOCAL_TTC_STATE:+$LOCAL_TTC_STATE, }Price Table $(ttc_ver_disp "$v")"
    done
    printf '%s' "$out"
}

local_saved_changed() {
    local sv="$1" snap="$2" tried_var="$3" m
    [ -f "$sv" ] || return 1
    [ -f "$snap" ] && [ ! "$sv" -nt "$snap" ] && return 1
    m="$(save_mtime "$sv")"
    [ -n "$m" ] && [ "$m" != "${!tried_var:-}" ] || return 1
    [ $(( $(date +%s) - m )) -ge "${SAVE_SETTLE:-3}" ] || return 1
    printf -v "$tried_var" '%s' "$m"
    return 0
}

local_saved_refresh() {
    local do_ttc=false do_eh=false
    [ "$ENABLE_DISPLAY" = true ] || return 1
    [ "$HAS_TTC" = "true" ] && local_saved_changed "$SAVED_VAR_DIR/$TTC_SV_NAME" "$SNAP_DIR/ltoc_ttc_snapshot.lua" TTC_SAVE_TRIED && do_ttc=true
    local_saved_changed "$SAVED_VAR_DIR/$EH_SV_NAME" "$SNAP_DIR/ltoc_eh_snapshot.lua" EH_SAVE_TRIED && do_eh=true
    [ "$do_ttc" = true ] || [ "$do_eh" = true ] || return 1
    CURRENT_TIME=$(date +%s)
    TEMP_SCAN_FILE="$TEMP_DIR_ROOT/LTOC_TempScan.log"
    > "$TEMP_SCAN_FILE"
    FOUND_NEW_DATA=false
    local cfg_before="$CONFIG_CHANGED"
    CONFIG_CHANGED=false
    ui_echo "\n\n \e[33mESO saved your SavedVariables. Adding the new listings and sales to the local database...\e[0m"
    write_ttc_log "INFO" "ESO saved its SavedVariables during the countdown (/reloadui, logout, character switch or exit); updating the local database."
    if [ "$do_ttc" = true ]; then ttc_local_scan; ttc_status_lines; fi
    if [ "$do_eh" = true ]; then esohub_local_scan; esohub_status_lines; fi
    [ "$CONFIG_CHANGED" = true ] && write_lttc_config
    CONFIG_CHANGED="$cfg_before"
    if [ "$FOUND_NEW_DATA" = true ]; then mv -f "$TEMP_SCAN_FILE" "$LAST_SCAN_FILE"; else rm -f "$TEMP_SCAN_FILE"; fi
    return 0
}
