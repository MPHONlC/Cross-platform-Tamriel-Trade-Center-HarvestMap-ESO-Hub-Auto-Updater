TTC_CLIENT_PIDFILE="$TEMP_DIR_ROOT/ttc_client.pid"
TTC_CLIENT_LOG="$LOG_DIR/TTC_Client.log"

ttc_client_dir() { printf '%s/TamrielTradeCentre/Client' "$ADDON_DIR"; }

eso_docs_dir() {
    local d
    d="$(cd "$ADDON_DIR/../../.." 2>/dev/null && pwd)" || return 1
    [ -d "$d/Elder Scrolls Online" ] || return 1
    printf '%s' "$d"
}

wine_cmd() {
    local tool="$1" docs real_ttc
    shift
    if [ "$WINE_RUNNER" = "flatpak" ]; then
        docs="$(eso_docs_dir)"
        real_ttc="$(readlink -f "$ADDON_DIR/TamrielTradeCentre" 2>/dev/null)"
        WINE_CMD=(flatpak run "--filesystem=$PREFIX_DIR")
        [ -n "$docs" ] && WINE_CMD+=("--filesystem=$docs")
        [ -n "$real_ttc" ] && WINE_CMD+=("--filesystem=$real_ttc")
        WINE_CMD+=("--env=WINEPREFIX=$PREFIX_DIR" "--env=WINEDEBUG=-all" "--env=WINEDLLOVERRIDES=${LTOC_DLL_OVERRIDES:-}"
            "--command=$tool" "$LTOC_FLATPAK_WINE" "$@")
    else
        WINE_CMD=(env "WINEPREFIX=$PREFIX_DIR" "WINEDEBUG=-all" "WINEDLLOVERRIDES=${LTOC_DLL_OVERRIDES:-}" "$tool" "$@")
    fi
}

wine_run() { wine_cmd "$@"; "${WINE_CMD[@]}"; }

ttc_prefix_user_dir() {
    local d="$PREFIX_DIR/drive_c/users/$USER"
    [ -d "$d" ] || d="$(find "$PREFIX_DIR/drive_c/users" -mindepth 1 -maxdepth 1 -type d ! -name Public 2>/dev/null | head -n 1)"
    [ -n "$d" ] && [ -d "$d" ] && printf '%s' "$d"
}

ttc_link_documents() {
    local docs user_dir link
    docs="$(eso_docs_dir)" || { TTC_CLIENT_FAIL="couldn't find the Documents folder that holds Elder Scrolls Online"; return 1; }
    user_dir="$(ttc_prefix_user_dir)" || { TTC_CLIENT_FAIL="the Wine prefix has no user folder"; return 1; }
    link="$user_dir/Documents"
    [ "$(readlink -f "$link" 2>/dev/null)" = "$(readlink -f "$docs" 2>/dev/null)" ] && return 0
    if [ -L "$link" ]; then rm -f "$link"
    elif [ -d "$link" ]; then rmdir "$link" 2>/dev/null || mv "$link" "$link.ltoc-$(date +%s)"
    fi
    ln -s "$docs" "$link" || { TTC_CLIENT_FAIL="couldn't link the prefix's Documents folder"; return 1; }
    write_ttc_log "INFO" "Linked the Wine prefix's Documents folder to $docs so Client.exe finds your SavedVariables."
}

ttc_prefix_has_mono() { grep -q 'Wine Mono' "$PREFIX_DIR/system.reg" 2>/dev/null; }

ttc_prefix_init() {
    mkdir -p "$PREFIX_DIR"
    if [ ! -f "$PREFIX_DIR/system.reg" ] || ! ttc_prefix_has_mono; then
        write_ttc_log "INFO" "Setting up the Wine prefix for TTC's Client.exe at $PREFIX_DIR ($(wine_version_text))."
        LTOC_DLL_OVERRIDES="mshtml=" wine_run wine wineboot -u >> "$TTC_CLIENT_LOG" 2>&1
        wine_run wineserver -w >/dev/null 2>&1
    fi
    [ -f "$PREFIX_DIR/system.reg" ] || { TTC_CLIENT_FAIL="Wine couldn't create its prefix (see $TTC_CLIENT_LOG)"; return 1; }
    ttc_prefix_has_mono || { TTC_CLIENT_FAIL="Wine Mono isn't installed in the prefix, so .NET programs can't run"; return 1; }
    ttc_link_documents
}

ttc_client_pids() { pgrep -f 'TamrielTradeCentre.Client.Client\.exe' 2>/dev/null; }
ttc_client_running() { [ -n "$(ttc_client_pids)" ]; }
ttc_client_our_pids() {
    local p
    for p in $(ttc_client_pids); do
        tr '\0' '\n' < "/proc/$p/environ" 2>/dev/null | grep -qxF "WINEPREFIX=$PREFIX_DIR" && printf '%s\n' "$p"
    done
}
ttc_client_ours_running() { [ -n "$(ttc_client_our_pids)" ]; }
ttc_client_owned() { [ -f "$TTC_CLIENT_PIDFILE" ]; }

ttc_client_agreed() {
    local f
    while IFS= read -r f; do
        tr -d '\r\n' < "$f" | grep -qE '<setting name="HasAgreedToAgreement"[^>]*>[[:space:]]*<value>True</value>' && return 0
    done < <(find "$PREFIX_DIR/drive_c/users" -path '*ESOTradeDesktop*' -name user.config 2>/dev/null)
    return 1
}

ttc_client_start() {
    local dir
    TTC_CLIENT_FAIL=""
    dir="$(ttc_client_dir)"
    [ -f "$dir/Client.exe" ] || { TTC_CLIENT_FAIL="Client.exe isn't in $dir"; return 1; }
    wine_detect || { TTC_CLIENT_FAIL="Wine isn't installed (run the script with --setup)"; return 1; }
    if [ ! -f "$PREFIX_DIR/system.reg" ] && [ "$SILENT" = true ]; then
        TTC_CLIENT_FAIL="the Wine prefix isn't set up yet (run the script once in a terminal)"
        return 1
    fi
    ttc_prefix_init || return 1
    ttc_client_running && return 0
    if ! ttc_client_agreed; then
        if [ "$SILENT" = true ]; then
            TTC_CLIENT_FAIL="TTC's agreement isn't accepted yet (run the script once in a terminal)"
            return 1
        fi
        ttc_client_first_run || { TTC_CLIENT_FAIL="TTC's agreement wasn't accepted"; return 1; }
    fi
    wine_cmd wine start /wait /min Client.exe
    (cd "$dir" || exit 1; setsid "${WINE_CMD[@]}" > "$TTC_CLIENT_LOG" 2>&1 < /dev/null & printf '%s' "$!" > "$TTC_CLIENT_PIDFILE")
    local i
    for i in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20; do
        ttc_client_running && break
        sleep 1
    done
    if ! ttc_client_running; then
        rm -f "$TTC_CLIENT_PIDFILE"
        TTC_CLIENT_FAIL="Client.exe exited right away (see $TTC_CLIENT_LOG)"
        return 1
    fi
    write_ttc_log "INFO" "Started TTC's Client.exe ($(wine_version_text), prefix $PREFIX_DIR)."
    return 0
}

ttc_client_first_run() {
    local dir
    dir="$(ttc_client_dir)"
    echo -e "\n\e[0;36m-> Opening TTC's Client.exe once. Accept TTC's agreement in its window, check its settings, then close it to continue.\e[0m"
    write_ttc_log "INFO" "Opened Client.exe for its first run (agreement)."
    (cd "$dir" && wine_run wine Client.exe > "$TTC_CLIENT_LOG" 2>&1 < /dev/null)
    if ttc_client_agreed; then
        echo -e "\e[0;32m[+] TTC's Client.exe is set up.\e[0m"
        return 0
    fi
    echo -e "\e[0;33m[!] Client.exe closed before its agreement was accepted. It will show the agreement again the next time it starts.\e[0m"
    return 1
}

client_group_signal() {
    local pid="$1" sig="$2" pg
    [ -n "$pid" ] || return 1
    pg="$(ps -o pgid= -p "$pid" 2>/dev/null | tr -d ' ')"
    if [ -n "$pg" ] && [ "$pg" = "$pid" ] && [ "$pg" != "$(ps -o pgid= -p $$ 2>/dev/null | tr -d ' ')" ]; then
        kill "-$sig" -- "-$pg" 2>/dev/null
    else
        kill "-$sig" "$pid" 2>/dev/null
    fi
}

ttc_client_stop() {
    local i pid
    pid="$(cat "$TTC_CLIENT_PIDFILE" 2>/dev/null)"
    if ttc_client_ours_running; then
        wine_run wine taskkill /IM Client.exe >/dev/null 2>&1
        for i in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20; do
            ttc_client_ours_running || break
            sleep 1
        done
        if ttc_client_ours_running; then
            client_group_signal "$pid" TERM
            sleep 5
            for i in $(ttc_client_our_pids); do kill -KILL "$i" 2>/dev/null; done
            write_ttc_log "WARN" "TTC's Client.exe didn't close on its own; it was stopped."
        fi
    fi
    [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null && client_group_signal "$pid" TERM
    [ "$WINE_RUNNER" = "native" ] && wine_run wineserver -k >/dev/null 2>&1
    rm -f "$TTC_CLIENT_PIDFILE"
    write_ttc_log "INFO" "Closed TTC's Client.exe."
}
