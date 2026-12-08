    if [ "$HAS_TTC" = "false" ]; then
        ui_echo "\e[1m\e[97m [1/3] Your Local TTC Data (SKIPPED)\e[0m"
        ui_echo " \e[31m[-] TamrielTradeCentre not enabled.\e[0m\n"
        LOCAL_TTC_STATE="Skipped"
    else
        ui_echo "\e[1m\e[97m [1/3] Your Local TTC Data \e[0m"
        ttc_local_scan
        TTC_SAVE_TRIED="$(save_mtime "$SAVED_VAR_DIR/$TTC_SV_NAME")"
        ui_echo " \e[90mTTC's Client.exe sends your data and keeps the price table up to date.\e[0m"
    fi
    ttc_status_lines
