BROWSER_FIREFOX=160
BROWSER_CHROME=159
BROWSER_EDGE=158
BROWSER_EVERY=604800
BROWSER_FILE="${BROWSER_FILE:-${TARGET_DIR:-$HOME}/lttc_browsers.txt}"
FIREFOX_FEED="${LTTC_FIREFOX_FEED:-https://product-details.mozilla.org/1.0/firefox_versions.json}"
CHROME_FEED="${LTTC_CHROME_FEED:-https://versionhistory.googleapis.com/v1/chrome/platforms/win/channels/stable/versions?pageSize=1}"
EDGE_FEED="${LTTC_EDGE_FEED:-https://edgeupdates.microsoft.com/api/products}"

browser_keep() {
    case "$1" in ''|*[!0-9]*) printf '%s' "$2"; return ;; esac
    if [ "$1" -ge "$2" ] && [ "$1" -lt $(($2 + 100)) ]; then printf '%s' "$1"; else printf '%s' "$2"; fi
}

browser_fetch() {
    local ff ch ed
    ff="$(curl -s -m 15 --url "$FIREFOX_FEED" 2>/dev/null | grep -oE '"LATEST_FIREFOX_VERSION" *: *"[0-9]+' | grep -oE '[0-9]+$' | head -n 1)"
    ch="$(curl -s -m 15 --url "$CHROME_FEED" 2>/dev/null | grep -oE '"version" *: *"[0-9]+' | grep -oE '[0-9]+$' | head -n 1)"
    ed="$(curl -s -m 20 --url "$EDGE_FEED" 2>/dev/null | awk '{ gsub(/\{"Product":/, "\n{\"Product\":"); print }' \
        | grep -F '{"Product":"Stable"' | grep -oE '"ProductVersion":"[0-9]+' | grep -oE '[0-9]+$' | sort -n | tail -n 1)"
    [ -n "$ff$ch$ed" ] || return 1
    BROWSER_FIREFOX="$(browser_keep "$ff" "$BROWSER_FIREFOX")"
    BROWSER_CHROME="$(browser_keep "$ch" "$BROWSER_CHROME")"
    BROWSER_EDGE="$(browser_keep "$ed" "$BROWSER_EDGE")"
    write_ttc_log "INFO" "Browser versions checked: Firefox ${ff:-no answer}, Chrome ${ch:-no answer}, Edge ${ed:-no answer}; using Firefox $BROWSER_FIREFOX, Chrome $BROWSER_CHROME, Edge $BROWSER_EDGE."
}

browsers_load() {
    local now checked=0 k v
    now="$(date +%s)"
    if [ -f "$BROWSER_FILE" ]; then
        while IFS='=' read -r k v; do
            case "$k" in
                checked) checked="$v" ;;
                firefox) BROWSER_FIREFOX="$(browser_keep "$v" "$BROWSER_FIREFOX")" ;;
                chrome) BROWSER_CHROME="$(browser_keep "$v" "$BROWSER_CHROME")" ;;
                edge) BROWSER_EDGE="$(browser_keep "$v" "$BROWSER_EDGE")" ;;
            esac
        done < "$BROWSER_FILE"
    fi
    case "$checked" in ''|*[!0-9]*) checked=0 ;; esac
    [ "$checked" -le "$now" ] && [ $((now - checked)) -lt "$BROWSER_EVERY" ] && return 0
    if browser_fetch; then
        checked="$now"
    else
        checked=$((now - BROWSER_EVERY + 86400))
        write_ttc_log "WARN" "Browser versions could not be checked; using Firefox $BROWSER_FIREFOX, Chrome $BROWSER_CHROME, Edge $BROWSER_EDGE and trying again in a day."
    fi
    printf 'checked=%s\nfirefox=%s\nchrome=%s\nedge=%s\n' "$checked" "$BROWSER_FIREFOX" "$BROWSER_CHROME" "$BROWSER_EDGE" > "$BROWSER_FILE" 2>/dev/null
}

browser_ua() {
    local os
    case "$1:$2" in
        firefox:windows) os="Windows NT 10.0; Win64; x64" ;;
        firefox:mac) os="Macintosh; Intel Mac OS X 10.15" ;;
        *:windows) os="Windows NT 10.0; Win64; x64" ;;
        *:mac) os="Macintosh; Intel Mac OS X 10_15_7" ;;
        *) os="X11; Linux ${3:-x86_64}" ;;
    esac
    case "$1" in
        firefox) printf 'Mozilla/5.0 (%s; rv:%s.0) Gecko/20100101 Firefox/%s.0' "$os" "$BROWSER_FIREFOX" "$BROWSER_FIREFOX" ;;
        edge) printf 'Mozilla/5.0 (%s) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/%s.0.0.0 Safari/537.36 Edg/%s.0.0.0' "$os" "$BROWSER_EDGE" "$BROWSER_EDGE" ;;
        *) printf 'Mozilla/5.0 (%s) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/%s.0.0.0 Safari/537.36' "$os" "$BROWSER_CHROME" ;;
    esac
}

browser_pool() {
    local b o
    USER_AGENTS=()
    for b in firefox chrome edge; do
        for o in windows mac linux; do USER_AGENTS+=("$(browser_ua "$b" "$o")"); done
    done
}

browser_installed() {
    local id app
    if [ "${SYS_ID:-linux}" = mac ]; then
        for app in "Firefox:firefox" "Google Chrome:chrome" "Chromium:chrome" "Microsoft Edge:edge"; do
            if [ -d "/Applications/${app%%:*}.app" ] || [ -d "$HOME/Applications/${app%%:*}.app" ]; then printf '%s' "${app##*:}"; return; fi
        done
        printf 'firefox'; return
    fi
    for app in firefox:firefox firefox-esr:firefox google-chrome:chrome google-chrome-stable:chrome chromium:chrome chromium-browser:chrome microsoft-edge:edge microsoft-edge-stable:edge; do
        command -v "${app%%:*}" >/dev/null 2>&1 && { printf '%s' "${app##*:}"; return; }
    done
    for id in org.mozilla.firefox:firefox com.google.Chrome:chrome org.chromium.Chromium:chrome com.microsoft.Edge:edge; do
        if [ -d "/var/lib/flatpak/app/${id%%:*}" ] || [ -d "$HOME/.local/share/flatpak/app/${id%%:*}" ]; then printf '%s' "${id##*:}"; return; fi
    done
    printf 'firefox'
}

browser_local_ua() {
    local b
    browsers_load
    b="$(browser_installed)"
    browser_ua "$b" "${SYS_ID:-linux}" "$(uname -m 2>/dev/null || printf 'x86_64')"
}
