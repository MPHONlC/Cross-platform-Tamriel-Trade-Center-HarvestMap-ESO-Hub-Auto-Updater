ESOHUB_DL_BASE="https://data.eso-hub.com/v2/client/download"
ESOHUB_PIDFILE="$TEMP_DIR_ROOT/esohub_client.pid"
ESOHUB_CLIENT_LOG="$LOG_DIR/ESO-Hub_Client.log"
ESOHUB_PROC_RE='(\.mount_eso_hu[A-Za-z0-9]+|appimage_extracted_[0-9a-f]+)/eso-hub-client'

esohub_arch() { case "$(uname -m)" in aarch64|arm64) printf 'linux_arm64' ;; *) printf 'linux_x64' ;; esac; }
esohub_appimage() { printf '%s/eso_hub_client_%s.AppImage' "$TARGET_DIR" "$(esohub_arch)"; }
esohub_config() { printf '%s/eso-hub-client/config.json' "${XDG_CONFIG_HOME:-$HOME/.config}"; }

esohub_json_value() {
    grep -oE "\"$2\" *: *\"[^\"]*\"" "$1" 2>/dev/null | head -n 1 | sed -E 's/^[^:]*: *"(.*)"$/\1/'
}

esohub_appimage_version() {
    local f="$1" d v
    [ -f "$f" ] || return 1
    [ -x "$f" ] || chmod +x "$f" 2>/dev/null
    d="$(mktemp -d "$TEMP_DIR_ROOT/ehver.XXXXXX")" || return 1
    (cd "$d" && "$f" --appimage-extract 'resources/build/app/config/nativephp.php' >/dev/null 2>&1 < /dev/null)
    v="$(grep -oE "'version' => '[^']+'" "$d/squashfs-root/resources/build/app/config/nativephp.php" 2>/dev/null | head -n 1 | cut -d"'" -f4)"
    rm -rf "$d"
    [ -n "$v" ] && printf '%s' "$v"
}

esohub_logged_in() { grep -qE '"token" *: *"[^"]+"' "$(esohub_config)" 2>/dev/null; }

esohub_download_client() {
    local f="$1" part="$1.part" url rc v
    url="$ESOHUB_DL_BASE/$(esohub_arch)"
    ESOHUB_FAIL=""
    write_ttc_log "INFO" "Downloading the ESO-Hub client from $url"
    if [ "$SILENT" = false ] && [ "${ESOHUB_DL_PROGRESS:-false}" = true ]; then
        echo -e "\e[0;36m-> Downloading the ESO-Hub client (about 150 MB) from $url\e[0m"
        curl -fL -# --retry 2 -C - -o "$part" "$url" < /dev/null; rc=$?
    else
        start_spinner "Downloading the ESO-Hub client (about 150 MB)..."
        curl -fsSL --retry 2 -C - -o "$part" "$url" < /dev/null; rc=$?
    fi
    if [ "$rc" -eq 22 ] || [ "$rc" -eq 33 ]; then
        rm -f "$part"
        curl -fsSL --retry 2 -o "$part" "$url" < /dev/null; rc=$?
    fi
    [ "${ESOHUB_DL_PROGRESS:-false}" = true ] || stop_spinner "$([ "$rc" -eq 0 ] && echo 0 || echo 1)" "ESO-Hub client download $([ "$rc" -eq 0 ] && echo finished || echo "stopped (curl $rc)")"
    ESOHUB_DL_RESUME=false
    if [ "$rc" -ne 0 ]; then
        ESOHUB_DL_RESUME=true
        ESOHUB_FAIL="download stopped (curl $rc), it continues where it left off next time"
        write_ttc_log "ERROR" "ESO-Hub client download stopped (curl exit $rc); the partial file is kept to resume."
        return 1
    fi
    chmod +x "$part" 2>/dev/null
    if [ "$(head -c 4 "$part" | tail -c 3)" != "ELF" ]; then
        rm -f "$part"
        ESOHUB_FAIL="the download isn't an AppImage"
        write_ttc_log "ERROR" "The ESO-Hub download from $url isn't an AppImage; deleted it."
        return 1
    fi
    v="$(esohub_appimage_version "$part")"
    if [ -z "$v" ]; then
        rm -f "$part"
        ESOHUB_FAIL="couldn't read the version inside the download (is $(dirname "$f") on a noexec drive?)"
        write_ttc_log "ERROR" "Couldn't read the version inside the ESO-Hub download; deleted it."
        return 1
    fi
    mv -f "$part" "$f"
    write_ttc_log "INFO" "ESO-Hub client $v saved to $f ($(size_human "$(wc -c < "$f")"), SHA-256 $(script_sha256 "$f"))."
    ESOHUB_CLIENT_VER="$v"
    return 0
}

esohub_copy_existing() {
    local f="$1"
    if cp -f "$ESOHUB_FOUND_FILE" "$f.part" && mv -f "$f.part" "$f"; then
        chmod +x "$f" 2>/dev/null
        ESOHUB_CLIENT_VER="$ESOHUB_FOUND_VER"
        write_ttc_log "INFO" "Copied the ESO-Hub client $ESOHUB_FOUND_VER you already had ($ESOHUB_FOUND_FILE) to $f instead of downloading it."
        return 0
    fi
    rm -f "$f.part"
    return 1
}

esohub_ensure_appimage() {
    local f
    f="$(esohub_appimage)"
    if [ -f "$f" ]; then
        ESOHUB_CLIENT_VER="$(esohub_appimage_version "$f")"
        return 0
    fi
    if esohub_find_existing && esohub_copy_existing "$f"; then
        ui_echo " \e[92mUsing the ESO-Hub client $ESOHUB_FOUND_VER you already have \e[90m(copied from $ESOHUB_FOUND_FILE)\e[0m"
        return 0
    fi
    esohub_download_client "$f"
}

esohub_check_update() {
    local f latest
    f="$(esohub_appimage)"
    [ -f "$f" ] || return 0
    latest="$(esohub_json_value "$(esohub_config)" latest_version)"
    [ -n "$latest" ] && [ -n "$ESOHUB_CLIENT_VER" ] || return 0
    version_newer "$latest" "$ESOHUB_CLIENT_VER" || return 0
    if [ "$latest" = "$ESOHUB_UPDATE_TRIED" ] && [ ! -f "$f.part" ]; then return 0; fi
    ui_echo " \e[33mESO-Hub client $latest is out (you have $ESOHUB_CLIENT_VER). Downloading it for the next start...\e[0m"
    write_ttc_log "INFO" "ESO-Hub client $latest is available (installed $ESOHUB_CLIENT_VER); downloading it once."
    if esohub_download_client "$f"; then
        ui_echo " \e[92mESO-Hub client $ESOHUB_CLIENT_VER downloaded. It runs from the next start.\e[0m"
    elif [ "$ESOHUB_DL_RESUME" = true ]; then
        ui_echo " \e[33m$ESOHUB_FAIL\e[0m"
        return 0
    fi
    ESOHUB_UPDATE_TRIED="$latest"
    CONFIG_CHANGED=true
    return 0
}

esohub_find_existing() {
    local dl f v p best="" best_v="" cands=()
    for p in $(pgrep -f "$ESOHUB_PROC_RE\$" 2>/dev/null); do
        f="$(tr '\0' '\n' < "/proc/$p/environ" 2>/dev/null | sed -n 's/^APPIMAGE=//p' | head -n 1)"
        [ -n "$f" ] && cands+=("$f")
    done
    dl="$(xdg-user-dir DOWNLOAD 2>/dev/null)"
    [ -n "$dl" ] && [ "$dl" != "$HOME" ] || dl="$HOME/Downloads"
    for f in "$dl"/eso_hub_client_"$(esohub_arch)"*.AppImage; do cands+=("$f"); done
    for f in ${cands[@]+"${cands[@]}"}; do
        [ -f "$f" ] || continue
        [ "$(readlink -f "$f")" = "$(readlink -f "$(esohub_appimage)")" ] && continue
        v="$(esohub_appimage_version "$f")" || continue
        if [ -z "$best" ] || version_newer "$v" "$best_v"; then best="$f"; best_v="$v"; fi
    done
    [ -n "$best" ] || return 1
    ESOHUB_FOUND_FILE="$best"; ESOHUB_FOUND_VER="$best_v"
}

esohub_client_pids() { pgrep -f "$ESOHUB_PROC_RE|eso_hub_client_linux_(x64|arm64)\.AppImage( |$)" 2>/dev/null; }
esohub_client_running() { [ -n "$(esohub_client_pids)" ]; }
esohub_client_owned() { [ -f "$ESOHUB_PIDFILE" ] || [ "${ESOHUB_STARTED:-false}" = true ]; }

esohub_start() {
    local f env_args=() i
    ESOHUB_FAIL=""
    f="$(esohub_appimage)"
    [ -f "$f" ] || { ESOHUB_FAIL="the AppImage isn't downloaded yet"; return 1; }
    esohub_client_running && return 0
    [ -x "$f" ] || chmod +x "$f" 2>/dev/null
    appimage_can_mount || env_args=(APPIMAGE_EXTRACT_AND_RUN=1)
    (cd "$HOME" || exit 1; setsid env ${env_args[@]+"${env_args[@]}"} "$f" > "$ESOHUB_CLIENT_LOG" 2>&1 < /dev/null & printf '%s' "$!" > "$ESOHUB_PIDFILE")
    for i in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20; do
        pgrep -f "$ESOHUB_PROC_RE" >/dev/null 2>&1 && break
        sleep 1
    done
    if ! pgrep -f "$ESOHUB_PROC_RE" >/dev/null 2>&1; then
        rm -f "$ESOHUB_PIDFILE"
        ESOHUB_FAIL="the client exited right away (see $ESOHUB_CLIENT_LOG)"
        return 1
    fi
    ESOHUB_STARTED=true
    write_ttc_log "INFO" "Started the ESO-Hub client ${ESOHUB_CLIENT_VER:-} ($( [ "${#env_args[@]}" -gt 0 ] && echo "unpacked, no FUSE 2" || echo "FUSE mount"))."
    return 0
}

esohub_first_run() {
    local f
    f="$(esohub_appimage)"
    echo -e "\n\e[0;36m-> Opening the ESO-Hub client. Log in to your ESO-Hub account in its window.\e[0m"
    echo -e "\e[0;90m   If no window shows up, open it from its tray icon.\e[0m"
    esohub_start || { echo -e "\e[0;31m[-] The ESO-Hub client didn't start: $ESOHUB_FAIL\e[0m"; return 1; }
    read -r -p $'\e[38;5;212mPress Enter once you have logged in (or to skip)...\e[0m' _ < /dev/tty
    if esohub_logged_in; then
        echo -e "\e[0;32m[+] The ESO-Hub client is logged in.\e[0m"
    else
        echo -e "\e[0;33m[!] The ESO-Hub client isn't logged in. Its uploads stay anonymous until you log in from its window.\e[0m"
    fi
    esohub_folder_hint
    esohub_stop
}

esohub_folder_hint() {
    local want have
    want="$(dirname "$ADDON_DIR")"
    have="$(esohub_json_value "$(esohub_config)" addon_directory)"
    [ "$have" = "$want" ] && return 0
    ui_echo " \e[0;33m[!] In the ESO-Hub client's settings, set the add-on folder to: \e[0;35m$want\e[0m"
    write_ttc_log "WARN" "The ESO-Hub client's add-on folder is '${have:-not set}', not $want."
}

esohub_stop() {
    local i main pid
    pid="$(cat "$ESOHUB_PIDFILE" 2>/dev/null)"
    main="$(pgrep -f "$ESOHUB_PROC_RE\$" 2>/dev/null | head -n 1)"
    [ -n "$main" ] && kill -TERM "$main" 2>/dev/null
    for i in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20; do
        esohub_client_running || break
        sleep 1
    done
    if esohub_client_running && [ -n "$pid" ]; then
        client_group_signal "$pid" TERM
        sleep 5
        kill -0 "$pid" 2>/dev/null && client_group_signal "$pid" KILL
        write_ttc_log "WARN" "The ESO-Hub client didn't close on its own; it was stopped."
    fi
    rm -f "$ESOHUB_PIDFILE"
    ESOHUB_STARTED=false
    write_ttc_log "INFO" "Closed the ESO-Hub client."
}
