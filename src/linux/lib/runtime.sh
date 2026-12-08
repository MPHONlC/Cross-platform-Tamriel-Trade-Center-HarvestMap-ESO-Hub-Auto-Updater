if [ "$SILENT" = true ]; then exec >/dev/null 2>&1; fi
exec 3>&2

if [ "$AUTO_SRV" == "2" ]; then
    TTC_DOMAIN="eu.tamrieltradecentre.com"
else
    TTC_DOMAIN="us.tamrieltradecentre.com"
fi
SAVED_VAR_DIR="$(dirname "$ADDON_DIR")/SavedVariables"
repair_missing_names
TEMP_DIR="$TEMP_DIR_ROOT/Downloads"
[ -d "$HOME/Downloads/${OS_BRAND}_Tamriel_Trade_Center_Temp" ] && rm -rf "$HOME/Downloads/${OS_BRAND}_Tamriel_Trade_Center_Temp" 2>/dev/null
HM_USER_AGENT="HarvestMapClient/1.0.0"

browser_pool

ADDON_SETTINGS_FILE="$(dirname "$ADDON_DIR")/AddOnSettings.txt"

LAUNCH_METHOD="Terminal / .sh File"
if [ "$IS_STEAM_LAUNCH" = true ]; then LAUNCH_METHOD="Steam Launch Options"
elif [ "$IS_DESKTOP" = true ]; then LAUNCH_METHOD="Desktop Shortcut"
elif [ "$IS_TASK" = true ]; then LAUNCH_METHOD="Background Task"
fi
write_ttc_log "INFO" "========================================================="
write_ttc_log "INFO" "Script Initiated via: $LAUNCH_METHOD"
SCRIPT_SHA256="$(script_sha256)"
write_ttc_log "INFO" "$(platform_summary)"
rm -f "$LOG_DIR/LTTC_AddonState.log" 2>/dev/null
while IFS= read -r settings_line; do write_ttc_log "INFO" "$settings_line"; done < <(settings_summary)

