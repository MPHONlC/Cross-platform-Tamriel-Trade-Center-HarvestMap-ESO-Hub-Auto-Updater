LOG_MODE="simple"
awk_home_mask='
function mask_one(s, h,    out, i, pre, b, a, namech) {
    if (length(h) < 2) return s
    namech = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789._-"
    out = ""
    while ((i = index(s, h)) > 0) {
        pre = out substr(s, 1, i - 1)
        b = substr(pre, length(pre), 1)
        a = substr(s, i + length(h), 1)
        if ((b == "" || index(namech "/~\\", b) == 0 || pre ~ /\033\[[0-9;]*m$/) && (a == "" || index(namech, a) == 0)) out = pre "~"
        else out = pre h
        s = substr(s, i + length(h))
    }
    return out s
}
function mask_home(s) {
    if (length(h2) > length(h1)) return mask_one(mask_one(s, h2), h1)
    return mask_one(mask_one(s, h1), h2)
}'

home_mask_refresh() {
    [ -n "${HOME_MASK_SET:-}" ] && [ "${HOME_MASK_FOR:-}" = "${HOME:-}" ] && return
    HOME_MASK_SET=1; HOME_MASK_FOR="${HOME:-}"
    HOME_MASK_1="${HOME%/}"; HOME_MASK_2=""
    [ "${#HOME_MASK_1}" -gt 1 ] || { HOME_MASK_1=""; return; }
    HOME_MASK_2=$(cd "$HOME_MASK_1" 2>/dev/null && pwd -P)
    [ "$HOME_MASK_2" = "$HOME_MASK_1" ] && HOME_MASK_2=""
}

reply_excerpt() {
    [ -s "$1" ] || return 0
    head -c 600 "$1" | tr '\r\n\t' '   ' | LC_ALL=C tr -cd '[:print:]' \
        | sed -E 's/"([A-Za-z_]*token|password|secret)" *: *"[^"]*"/"\1":"(hidden)"/g; s/  */ /g; s/^ //; s/ $//' | cut -c1-200
}

uuid_v4() {
    local h
    h="$(od -An -tx1 -N16 /dev/urandom 2>/dev/null | tr -d ' \n')"
    [ "${#h}" -eq 32 ] || h="$(printf '%04x%04x%04x%04x%04x%04x%04x%04x' $RANDOM $RANDOM $RANDOM $RANDOM $RANDOM $RANDOM $RANDOM $RANDOM)"
    printf '%s' "$h" | awk '{
        v = substr("89ab", (index("0123456789abcdef", substr($0, 17, 1)) - 1) % 4 + 1, 1)
        printf "%s-%s-4%s-%s%s-%s", substr($0, 1, 8), substr($0, 9, 4), substr($0, 14, 3), v, substr($0, 18, 3), substr($0, 21, 12)
    }'
}

log_scan_items() {
    [ "${LOG_MODE:-}" = "detailed" ] && [ -n "${LOG_FILE:-}" ] || return 0
    local ts
    ts="$(date '+%Y-%m-%d %H:%M:%S')"
    awk -v ts="$ts" -v src="$1" -v now="${CURRENT_TIME:-0}" '
        NF {
            t = $0; sub(/\|.*/, "", t); line = $0; sub(/^[^|]*\|/, "", line)
            gsub(/\033\]8;;[^\033]*\033\\/, "", line); gsub(/\033\[[0-9;]*m/, "", line); sub(/^ +/, "", line)
            when = ""
            if (t + 0 > 0 && now + 0 > 0) {
                s = now - t
                when = (s < 3600) ? int(s / 60) "m ago" : (s < 86400) ? int(s / 3600) "h ago" : int(s / 86400) "d ago"
                when = "[" when "] "
            }
            print "[" ts "] [ITEM] " src " extracted: " when line
        }' >> "$LOG_FILE"
}

home_mask_filter() {
    home_mask_refresh
    awk -v h1="$HOME_MASK_1" -v h2="$HOME_MASK_2" -v strip="${1:-}" "$awk_home_mask"'
    { if (strip != "") gsub(/\033\[[0-9;]*m/, ""); print mask_home($0) }'
}

write_ttc_log() {
    local level="$1"; local message="$2"
    if [ "$level" == "ITEM" ] && [ "$LOG_MODE" != "detailed" ]; then return; fi
    clean_msg=$(printf '%s\n' "$message" | home_mask_filter strip)
    echo "[$(date '+%Y-%m-%d %H:%M:%S')] [$level] $clean_msg" >> "$LOG_FILE"
}

script_sha256() {
    local f="${1:-${LTTC_SELF:-}}" h=""
    [ -n "$f" ] && [ -f "$f" ] && h=$( { sha256sum "$f" 2>/dev/null || shasum -a 256 "$f" 2>/dev/null; } | awk '{ print $1; exit }')
    printf '%s' "${h:-unknown}"
}

platform_summary() {
    local os product arch
    arch=$(uname -m 2>/dev/null)
    if [ "${OS_TYPE:-$(uname -s)}" = "Darwin" ]; then
        os="macOS $(sw_vers -productVersion 2>/dev/null)"
    else
        os=$(sed -n 's/^PRETTY_NAME=//p' "${OS_RELEASE_FILE:-/etc/os-release}" 2>/dev/null | head -n 1 | tr -d '"')
        [ -n "$os" ] || os="Linux $(uname -r 2>/dev/null)"
        product=$(cat "${DMI_PRODUCT_FILE:-/sys/devices/virtual/dmi/id/product_name}" 2>/dev/null)
        case "$product" in Jupiter|Galileo) os="$os, Steam Deck" ;; esac
    fi
    printf 'Version: %s (%s script) | Platform: %s, %s, bash %s | SHA-256: %s\n' "$APP_VERSION" "$OS_BRAND" "${os% }" "$arch" "${BASH_VERSION%%(*}" "${SCRIPT_SHA256:-$(script_sha256)}"
}

settings_summary() {
    local srv mode found="" a lua saved
    case "$AUTO_SRV" in 2) srv="EU" ;; 3) srv="NA + EU" ;; *) srv="NA" ;; esac
    if [ "$AUTO_MODE" = "1" ]; then mode="run once"; else mode="loop every 60 minutes"; fi
    for a in TamrielTradeCentre HarvestMap HarvestMapData EsoTradingHub EsoHubScanner LibEsoHubPrices; do
        [ -d "$ADDON_DIR/$a" ] && found="$found${found:+, }$a"
    done
    lua="$SAVED_VAR_DIR/TamrielTradeCentre.lua"
    if [ -f "$lua" ]; then
        saved=$(date -r "$lua" '+%Y-%m-%d %H:%M:%S' 2>/dev/null || stat -f '%Sm' -t '%Y-%m-%d %H:%M:%S' "$lua" 2>/dev/null)
        [ -n "$saved" ] || saved="unknown (couldn't read the file date)"
    else
        saved="not found"
    fi
    printf 'Settings: servers %s | %s | local mode %s | local database %s | log %s\n' "$srv" "$mode" "$([ "$ENABLE_LOCAL_MODE" = true ] && echo on || echo off)" "$([ "$ENABLE_DISPLAY" = false ] && echo off || echo on)" "$LOG_MODE"
    printf 'Clients: TTC Client.exe %s (Wine: %s) | ESO-Hub client %s (FUSE 2: %s)\n' "$([ "$RUN_TTC_CLIENT" = true ] && echo on || echo off)" "$(wine_detect 2>/dev/null && wine_version_text || echo none)" "$([ "$RUN_ESOHUB_CLIENT" = true ] && echo on || echo off)" "$(appimage_can_mount 2>/dev/null && echo yes || echo no)"
    printf 'AddOns folder: %s | Found: %s\n' "$ADDON_DIR" "${found:-none}"
    printf 'TamrielTradeCentre.lua last saved: %s\n' "$saved"
}
