    ui_echo "\e[1m\e[97m [2/3] Your Local ESO-Hub Data \e[0m"
    esohub_local_scan
    EH_SAVE_TRIED="$(save_mtime "$SAVED_VAR_DIR/$EH_SV_NAME")"
    ui_echo " \e[90mThe ESO-Hub client sends your scans and keeps its add-ons up to date.\e[0m"
    esohub_status_lines
