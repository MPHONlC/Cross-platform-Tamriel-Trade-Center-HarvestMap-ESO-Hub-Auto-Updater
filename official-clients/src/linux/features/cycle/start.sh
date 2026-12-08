    CONFIG_CHANGED=false
    TEMP_DIR_USED=false
    CURRENT_TIME=$(date +%s)
    TEMP_SCAN_FILE="$TEMP_DIR_ROOT/LTOC_TempScan.log"
    > "$TEMP_SCAN_FILE"
    LOCAL_TTC_STATE=""
    LOCAL_EH_STATE=""
    NOTIF_HM="Up-to-date"
    NOTIF_ADDONS=""
    NOTIF_AOM=""
    FOUND_NEW_DATA=false
    > "$UI_STATE_FILE"
    write_ttc_log "INFO" "Main loop iteration started. Current time: $CURRENT_TIME"

    clear
    echo -ne "\033]0;$APP_TITLE - Created by @APHONIC\007"
    ui_echo "\e[0;92m===========================================================================\e[0m"
    ui_echo "\e[1m\e[0;94m                 $APP_TITLE\e[0m"
    ui_echo "\e[0;97m      Runs the official TTC & ESO-Hub clients, plus HarvestMap & ESOUI\e[0m"
    ui_echo "\e[0;90m                            Created by @APHONIC\e[0m"
    ui_echo "\e[0;92m===========================================================================\e[0m\n"
    ui_echo "Script SHA-256: \e[35m$SCRIPT_SHA256\e[0m"
    ui_echo "Target AddOn Directory: \e[35m$ADDON_DIR\e[0m\n"

    mkdir -p "$TEMP_DIR" && cd "$TEMP_DIR" || exit

    download_if_missing "TamrielTradeCentre" "1245" "SKIP_DL_TTC"
    download_if_missing "HarvestMap" "57" "SKIP_DL_HM"
    download_if_missing "HarvestMapData" "3034" "SKIP_DL_HM"

    clients_cycle_start
