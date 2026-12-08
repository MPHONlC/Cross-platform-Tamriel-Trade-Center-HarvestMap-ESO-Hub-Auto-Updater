CLIENTS_GAME_SEEN=false
CLIENT_STATE_TTC=""
CLIENT_STATE_EH=""

clients_wanted_ttc() { [ "$RUN_TTC_CLIENT" = true ] && [ "$ENABLE_LOCAL_MODE" != true ]; }
clients_wanted_esohub() { [ "$RUN_ESOHUB_CLIENT" = true ] && [ "$ENABLE_LOCAL_MODE" != true ]; }
clients_owned() { ttc_client_owned || esohub_client_owned; }

clients_clear_stale() {
    local f p
    for f in "$TTC_CLIENT_PIDFILE" "$ESOHUB_PIDFILE"; do
        [ -f "$f" ] || continue
        p="$(cat "$f" 2>/dev/null)"
        { [ -n "$p" ] && kill -0 "$p" 2>/dev/null; } || rm -f "$f"
    done
}

clients_start() {
    if clients_wanted_ttc; then
        if ttc_client_running; then
            CLIENT_STATE_TTC="Running"
        elif ttc_client_start; then
            CLIENT_STATE_TTC="Started"
        else
            CLIENT_STATE_TTC="Not Started ($TTC_CLIENT_FAIL)"
            write_ttc_log "ERROR" "TTC's Client.exe didn't start: $TTC_CLIENT_FAIL"
        fi
    fi
    if clients_wanted_esohub; then
        if esohub_client_running; then
            CLIENT_STATE_EH="Running"
        elif esohub_start; then
            CLIENT_STATE_EH="Started"
        else
            CLIENT_STATE_EH="Not Started ($ESOHUB_FAIL)"
            write_ttc_log "ERROR" "The ESO-Hub client didn't start: $ESOHUB_FAIL"
        fi
    fi
}

clients_status_lines() {
    local s
    if clients_wanted_ttc; then
        s="${CLIENT_STATE_TTC:-Waiting for ESO}"
        ui_echo " TTC Client.exe: $(status_color "$s")$s\e[0m \e[90m($(wine_detect && wine_version_text || echo "no Wine"))\e[0m"
    else
        ui_echo " TTC Client.exe: \e[90mOff\e[0m"
    fi
    if clients_wanted_esohub; then
        s="${CLIENT_STATE_EH:-Waiting for ESO}"
        ui_echo " ESO-Hub client: $(status_color "$s")$s\e[0m \e[90m(version ${ESOHUB_CLIENT_VER:-unknown}$(esohub_logged_in || echo ", not logged in"))\e[0m"
    else
        ui_echo " ESO-Hub client: \e[90mOff\e[0m"
    fi
    ui_echo ""
}

clients_cycle_start() {
    ui_echo "\e[1m\e[97m [Clients] Official TTC & ESO-Hub Clients \e[0m"
    clients_clear_stale
    if [ "$ENABLE_LOCAL_MODE" = true ]; then
        ui_echo " \e[90m[Local Mode] The official clients don't run in local mode.\e[0m\n"
        return 0
    fi
    if clients_wanted_esohub && ! esohub_ensure_appimage; then
        CLIENT_STATE_EH="Not Downloaded ($ESOHUB_FAIL)"
    fi
    if [ "$IS_STEAM_LAUNCH" = true ] || is_eso_running; then
        CLIENTS_GAME_SEEN=true
        clients_start
    else
        ui_echo " \e[90mESO isn't running. The clients start when it does and close after it does.\e[0m"
    fi
    clients_status_lines
    clients_wanted_esohub && esohub_check_update
}

clients_after_game() {
    local left
    clients_owned || return 0
    ui_echo "\n\n \e[33mESO closed. Giving the official clients ${CLIENT_EXIT_GRACE}s to send what ESO saved on exit...\e[0m"
    write_ttc_log "INFO" "ESO closed; waiting ${CLIENT_EXIT_GRACE}s before closing the official clients."
    left="$CLIENT_EXIT_GRACE"
    while [ "$left" -gt 0 ]; do
        [ "$SILENT" = false ] && printf " \e[1;97;44m Closing the clients in %02ds \e[0m\033[0K\r" "$left"
        sleep 1
        left=$((left - 1))
        is_eso_running && { ui_echo "\n \e[36mESO started again, the clients stay open.\e[0m"; return 1; }
    done
    [ "$SILENT" = false ] && printf "\033[0K"
    ttc_client_owned && ttc_client_stop
    esohub_client_owned && esohub_stop
    CLIENT_STATE_TTC=""; CLIENT_STATE_EH=""
    ui_echo " \e[92mThe official clients are closed.\e[0m"
    [ "$ENABLE_NOTIFS" = true ] && push_sys_notif "ESO closed, the TTC and ESO-Hub clients are closed too."
    return 0
}

clients_watch() {
    if is_eso_running; then
        if [ "$CLIENTS_GAME_SEEN" = false ]; then
            CLIENTS_GAME_SEEN=true
            ui_echo "\n\n \e[36mESO started. Starting the official clients...\e[0m"
            write_ttc_log "INFO" "ESO started; starting the official clients."
            clients_start
            clients_status_lines
            return 0
        fi
    elif [ "$CLIENTS_GAME_SEEN" = true ]; then
        CLIENTS_GAME_SEEN=false
        local_saved_refresh
        clients_after_game || CLIENTS_GAME_SEEN=true
        return 0
    fi
    return 1
}

clients_handoff() {
    local pids="" f ttc_stop=()
    clients_clear_stale
    for f in "$TTC_CLIENT_PIDFILE" "$ESOHUB_PIDFILE"; do
        [ -f "$f" ] && pids="$pids $(cat "$f" 2>/dev/null)"
    done
    [ -n "${pids// /}" ] || [ "${ESOHUB_STARTED:-false}" = true ] || return 0
    if ! is_eso_running; then
        ttc_client_owned && ttc_client_stop
        esohub_client_owned && esohub_stop
        return 0
    fi
    if ttc_client_owned; then
        wine_cmd wine taskkill /IM Client.exe
        ttc_stop=("${WINE_CMD[@]}")
    fi
    write_ttc_log "INFO" "The script closed while ESO runs; the official clients stay open and close ${CLIENT_EXIT_GRACE}s after ESO exits."
    ( setsid env LTOC_ESO_PAT='eso64\.exe|steam_app_306130|Bethesda\.net_Launcher' LTOC_EH_RE="$( esohub_client_owned && printf '%s$' "$ESOHUB_PROC_RE")" \
        LTOC_GRACE="$CLIENT_EXIT_GRACE" LTOC_PIDS="$pids" bash -c '
        while pgrep -i -f "$LTOC_ESO_PAT" >/dev/null 2>&1; do sleep 10; done
        sleep "$LTOC_GRACE"
        [ "$#" -gt 0 ] && "$@" >/dev/null 2>&1
        [ -n "$LTOC_EH_RE" ] && pkill -TERM -f "$LTOC_EH_RE" 2>/dev/null
        sleep 20
        for p in $LTOC_PIDS; do [ "$(ps -o pgid= -p "$p" 2>/dev/null | tr -d " ")" = "$p" ] && kill -TERM -- "-$p" 2>/dev/null; done
        sleep 5
        for p in $LTOC_PIDS; do [ "$(ps -o pgid= -p "$p" 2>/dev/null | tr -d " ")" = "$p" ] && kill -KILL -- "-$p" 2>/dev/null; done' ltoc-handoff ${ttc_stop[@]+"${ttc_stop[@]}"} > /dev/null 2>&1 < /dev/null & )
    rm -f "$TTC_CLIENT_PIDFILE" "$ESOHUB_PIDFILE"
    ESOHUB_STARTED=false
}

clients_setup() {
    local docs
    echo -e "\n\e[0;33m--- Official Clients Setup ---\e[0m"
    if [ "$RUN_TTC_CLIENT" = true ]; then
        if [ ! -f "$(ttc_client_dir)/Client.exe" ]; then
            if [ -d "$ADDON_DIR/TamrielTradeCentre" ]; then
                echo -e "\e[0;36m-> TamrielTradeCentre is installed but its Client.exe is missing. Reinstalling the add-on from ESOUI, Client.exe comes with it...\e[0m"
            else
                echo -e "\e[0;36m-> TamrielTradeCentre isn't installed. Downloading it from ESOUI, TTC's Client.exe comes with it...\e[0m"
            fi
            if addon_install_now "TamrielTradeCentre" "1245"; then
                SKIP_DL_TTC=false
            fi
        fi
        if [ ! -f "$(ttc_client_dir)/Client.exe" ]; then
            echo -e "\e[0;31m[-] Couldn't install TTC's Client.exe. The script tries again the next time setup runs.\e[0m"
            write_ttc_log "ERROR" "TTC's Client.exe is missing from $(ttc_client_dir) after installing TamrielTradeCentre."
        elif deps_offer_wine; then
            echo -e "\e[0;36m-> Setting up a Wine prefix for TTC's Client.exe in \e[0;35m$PREFIX_DIR\e[0;36m (about a minute)...\e[0m"
            if ! ttc_client_owned && ttc_client_running; then
                echo -e "\e[0;33m[!] Client.exe is already running somewhere else, so this script won't start another one.\e[0m"
            elif ttc_prefix_init; then
                docs="$(eso_docs_dir)"
                echo -e "\e[0;32m[+] Wine prefix ready, Documents points to \e[0;35m$docs\e[0m"
                ttc_client_agreed || ttc_client_first_run
            else
                echo -e "\e[0;31m[-] $TTC_CLIENT_FAIL\e[0m"
            fi
        else
            echo -e "\e[0;33m[!] Without Wine the TTC client can't run. The rest of the script still works.\e[0m"
        fi
    fi
    if [ "$RUN_ESOHUB_CLIENT" = true ]; then
        deps_offer_fuse
        if [ ! -f "$(esohub_appimage)" ] && esohub_find_existing \
            && deps_ask "Found the ESO-Hub client $ESOHUB_FOUND_VER in $ESOHUB_FOUND_FILE. Copy it to $TARGET_DIR instead of downloading it again?"; then
            if esohub_copy_existing "$(esohub_appimage)"; then
                echo -e "\e[0;32m[+] Copied to \e[0;35m$(esohub_appimage)\e[0m"
            else
                echo -e "\e[0;31m[-] Couldn't copy it.\e[0m"
            fi
        fi
        if [ ! -f "$(esohub_appimage)" ]; then
            echo -e "\e[0;90m(ESO-Hub's download server can be slow. If you stop it, it continues where it left off next time.)\e[0m"
            ESOHUB_DL_PROGRESS=true esohub_download_client "$(esohub_appimage)" \
                || echo -e "\e[0;31m[-] $ESOHUB_FAIL\e[0m"
        else
            ESOHUB_CLIENT_VER="$(esohub_appimage_version "$(esohub_appimage)")"
            echo -e "\e[0;32m[+] ESO-Hub client ${ESOHUB_CLIENT_VER:-?} found: \e[0;35m$(esohub_appimage)\e[0m"
        fi
        if [ -f "$(esohub_appimage)" ] && ! esohub_logged_in; then
            if esohub_client_running; then
                echo -e "\e[0;33m[!] The ESO-Hub client is already open. Log in from its window or tray icon.\e[0m"
            else
                esohub_first_run
            fi
        elif [ -f "$(esohub_appimage)" ]; then
            echo -e "\e[0;32m[+] The ESO-Hub client is logged in.\e[0m"
            esohub_folder_hint
        fi
    fi
}
