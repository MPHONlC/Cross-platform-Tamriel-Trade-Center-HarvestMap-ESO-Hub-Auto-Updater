esohub_display_version() {
    local f
    for f in "$1/$2.txt" "$1/$2.addon"; do
        [ -f "$f" ] || continue
        awk '/^##[ \t]*Version:/ { sub(/^##[ \t]*Version:[ \t]*/, ""); sub(/\r$/, ""); sub(/[ \t]+$/, ""); print; exit }' "$f"
        return
    done
}

esohub_local_scan() {
    local_extract "ESO-Hub" "$SAVED_VAR_DIR/$EH_SV_NAME" esohub_extract EH_LAST_SALE "$SNAP_DIR/ltoc_eh_snapshot.lua"
    LOCAL_EH_STATE="$LOCAL_RESULT"
    [ "$LOCAL_RESULT" = "Not Found" ] && LOCAL_EH_STATE="No $EH_SV_NAME Yet"
}

esohub_addon_states() {
    local a v out=""
    for a in EsoTradingHub EsoHubScanner LibEsoHubPrices; do
        if [ -d "$ADDON_DIR/$a" ]; then
            v="$(esohub_display_version "$ADDON_DIR/$a" "$a")"
            out="${out:+$out, }$a ${v:-installed}"
        else
            out="${out:+$out, }$a Missing"
        fi
    done
    printf '%s' "$out"
}

esohub_status_lines() { status_line "ESO-Hub" "${LOCAL_EH_STATE:+$LOCAL_EH_STATE, }$(esohub_addon_states)"; }
