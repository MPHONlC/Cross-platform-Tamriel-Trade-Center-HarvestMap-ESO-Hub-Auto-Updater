ESOHUB_API="${LTTC_ESOHUB_API:-https://data.eso-hub.com}"
ESOHUB_V2_UA="ESO-Hub Client v2"
ESOHUB_V2_VERSION="0.2.23"
ESOHUB_V1_UA="ESOHubClient/1.0.9"
ESOHUB_LOGIN_PAGE="${LTTC_ESOHUB_LOGIN:-https://eso-hub.com/en/client-token-login?code=}"
ESOHUB_CODE_SECONDS=300
ESOHUB_CODE_POLL=2

esohub_ua() {
    printf '%s' "$1"
}


esohub_v2_parse() {
    awk '
    { s = s $0 "\n" }
    function path(   k, p) {
        p = ""
        for (k = 1; k <= d; k++) p = p (k > 1 ? "." : "") (typ[k] == "o" ? key[k] : idx[k])
        return p
    }
    function keep(p, v,   n, rest, field) {
        if (substr(p, 1, 7) != "addons.") return
        rest = substr(p, 8)
        n = rest; sub(/\..*$/, "", n)
        if (n !~ /^[0-9]+$/) return
        field = substr(rest, length(n) + 2)
        if (v == "null") v = ""
        gsub(/[|\t\r\n]/, " ", v)
        n = n + 0
        if (n > last) last = n
        seen[n] = 1
        if (field == "id") aid[n] = v
        else if (field == "folder_name") folder[n] = v
        else if (field == "file") file[n] = v
        else if (field == "checksum") sum[n] = v
        else if (field == "version.integer") vint[n] = v
        else if (field == "version.string") vstr[n] = v
        else if (field == "transfer.endpoint") ep[n] = v
        else if (field ~ /^transfer\.sv_file_names\.[0-9]+$/ && v != "") sv[n] = (sv[n] == "" ? v : sv[n] ";" v)
    }
    END {
        n = length(s); d = 0; i = 1; last = -1
        while (i <= n) {
            c = substr(s, i, 1)
            if (c == "{") { d++; typ[d] = "o"; key[d] = ""; want[d] = 1; i++; continue }
            if (c == "[") { d++; typ[d] = "a"; idx[d] = 0; i++; continue }
            if (c == "}" || c == "]") { d--; i++; continue }
            if (c == ",") { if (typ[d] == "a") idx[d]++; else want[d] = 1; i++; continue }
            if (c == ":") { want[d] = 0; i++; continue }
            if (c == " " || c == "\t" || c == "\r" || c == "\n") { i++; continue }
            if (c == "\"") {
                str = ""; i++
                while (i <= n) {
                    c = substr(s, i, 1)
                    if (c == "\\") {
                        e = substr(s, i + 1, 1)
                        if (e == "n" || e == "t" || e == "r") str = str " "
                        else if (e == "u") { str = str "\\u" substr(s, i + 2, 4); i += 4 }
                        else str = str e
                        i += 2; continue
                    }
                    if (c == "\"") { i++; break }
                    str = str c; i++
                }
                if (d > 0 && typ[d] == "o" && want[d]) { key[d] = str; continue }
                keep(path(), str); continue
            }
            j = i
            while (j <= n) {
                c = substr(s, j, 1)
                if (c == "," || c == "}" || c == "]" || c == " " || c == "\t" || c == "\r" || c == "\n") break
                j++
            }
            keep(path(), substr(s, i, j - i)); i = j
        }
        for (k = 0; k <= last; k++) {
            if (!seen[k] || folder[k] == "") continue
            id = aid[k]
            if (match(file[k], /[0-9]+$/)) id = substr(file[k], RSTART)
            if (id == "") id = "0"
            ver = (vint[k] != "" ? vint[k] : vstr[k])
            printf "%s|%s|%s|%s|%s|%s|%s\n", id, folder[k], ver, file[k], sum[k], ep[k], sv[k]
        }
    }' "$1"
}

esohub_v1_parse() {
    local line fname sv ep file ver id
    awk '{ gsub(/\{"folder_name"/, "\n{\"folder_name\""); print }' "$1" | grep '"folder_name"' | while read -r line; do
        fname=$(echo "$line" | grep -oE '"folder_name":"[^"]+"' | cut -d'"' -f4)
        [ -z "$fname" ] && continue
        sv=$(echo "$line" | grep -oE '"sv_file_name":"[^"]+"' | cut -d'"' -f4)
        ep=$(echo "$line" | grep -oE '"endpoint":"[^"]+"' | cut -d'"' -f4 | sed 's/\\//g')
        file=$(echo "$line" | grep -oE '"file":"[^"]+"' | cut -d'"' -f4 | sed 's/\\//g')
        ver=$(echo "$line" | grep -oE '"version":\{[^}]*\}' | grep -oE '"string":"[^"]+"' | cut -d'"' -f4)
        id=$(echo "$file" | grep -oE '[0-9]+$')
        [ -z "$id" ] && id="0"
        printf '%s|%s|%s|%s||%s|%s\n' "$id" "$fname" "$ver" "$file" "$ep" "$sv"
    done
}

esohub_http() {
    local body="$1" head="$2" url="$3"; shift 3
    rm -f "$body" "$head"
    curl --http1.1 -s -m 30 -D "$head" -o "$body" -w '%{http_code}' "$@" "$url" 2>/dev/null
}

esohub_reason() {
    local code="$1" head="$2"
    if [ -z "$code" ] || [ "$code" = "000" ]; then echo "no connection"; return; fi
    if grep -qi '^cf-mitigated: *challenge' "$head" 2>/dev/null; then echo "HTTP $code (Cloudflare challenge)"; return; fi
    echo "HTTP $code"
}

esohub_v1_list() {
    esohub_http "$1" "$2" "$ESOHUB_API/v1/api/get-addon-versions" -X POST -H "User-Agent: $(esohub_ua "$ESOHUB_V1_UA")" \
        -d "user_token=&client_system=${SYS_ID:-linux}&client_version=1.0.9&lang=en"
}

esohub_fetch_addons() {
    local body="$TEMP_DIR_ROOT/lttc_eh_list.json" head="$TEMP_DIR_ROOT/lttc_eh_list.head" code why_v2 why_v1
    ESOHUB_RECORDS=""; ESOHUB_API_USED=""; ESOHUB_FAIL=""; ESOHUB_BLOCKED=false; ESOHUB_V1_EPS=""
    mkdir -p "$TEMP_DIR_ROOT" 2>/dev/null

    code=$(esohub_http "$body" "$head" "$ESOHUB_API/v2/api/get-addon-versions" -H "User-Agent: $(esohub_ua "$ESOHUB_V2_UA")" \
        -H "X-ESO-Hub-Client-Version: $ESOHUB_V2_VERSION" -H "Accept:" ${EH_USER_TOKEN:+-H "Authorization: Bearer $EH_USER_TOKEN"})
    if [ -n "${EH_USER_TOKEN:-}" ] && [ "$code" = "401" ] && ! grep -qi '^cf-mitigated' "$head" 2>/dev/null; then
        write_ttc_log "WARN" "ESO-Hub did not accept the saved token (HTTP 401); asking again without it."
        code=$(esohub_http "$body" "$head" "$ESOHUB_API/v2/api/get-addon-versions" -H "User-Agent: $(esohub_ua "$ESOHUB_V2_UA")" \
            -H "X-ESO-Hub-Client-Version: $ESOHUB_V2_VERSION" -H "Accept:")
    fi
    [ "$code" = "200" ] && ESOHUB_RECORDS=$(esohub_v2_parse "$body")
    if [ -n "$ESOHUB_RECORDS" ]; then
        ESOHUB_API_USED="v2"
        code=$(esohub_v1_list "$body" "$head")
        [ "$code" = "200" ] && ESOHUB_V1_EPS=$(esohub_v1_parse "$body" | awk -F'|' '$6 != "" { print $2 "|" $6 }')
        [ -n "$ESOHUB_V1_EPS" ] || write_ttc_log "WARN" "ESO-Hub v1 add-on list failed ($(esohub_reason "$code" "$head")), so the v1 uploads go to the v2 addresses."
        rm -f "$body" "$head"; return 0
    fi
    why_v2=$(esohub_reason "$code" "$head")
    [ "$code" = "200" ] && why_v2="HTTP 200 without an add-on list"

    code=$(esohub_v1_list "$body" "$head")
    [ "$code" = "200" ] && ESOHUB_RECORDS=$(esohub_v1_parse "$body")
    if [ -n "$ESOHUB_RECORDS" ]; then
        ESOHUB_API_USED="v1"; rm -f "$body" "$head"
        write_ttc_log "WARN" "ESO-Hub v2 add-on list failed ($why_v2); the v1 list answered."
        return 0
    fi
    why_v1=$(esohub_reason "$code" "$head")
    [ "$code" = "200" ] && why_v1="HTTP 200 without an add-on list"
    rm -f "$body" "$head"

    ESOHUB_FAIL="v2: $why_v2, v1: $why_v1"
    case "$ESOHUB_FAIL" in *Cloudflare*) ESOHUB_BLOCKED=true ;; esac
    return 1
}

esohub_local_version() {
    local f
    for f in "$1/$2.txt" "$1/$2.addon"; do
        [ -f "$f" ] || continue
        awk '/IntVersion:/ { sub(/^.*IntVersion:[ \t]*/, ""); sub(/\r$/, ""); sub(/[ \t].*$/, ""); print; exit }' "$f"
        return
    done
}

esohub_is_newer() {
    [ -n "$1" ] || return 1
    case "$1$2" in *[!0-9]*) [ "$1" != "$2" ]; return ;; esac
    [ -n "$2" ] || return 0
    [ "$1" -gt "$2" ]
}

eh_status_text() {
    local up="No New Data" dl="Up-to-date"
    [ "${EH_UPLOAD_COUNT:-0}" -gt 0 ] && up="Data Uploaded"
    [ "${EH_UPLOAD_FAILS:-0}" -gt 0 ] && up="Upload Failed"
    [ "$ENABLE_LOCAL_MODE" = true ] && up="Extracted (No Upload)"
    [ "${EH_UPDATE_COUNT:-0}" -gt 0 ] && dl="Updated"
    [ "${EH_DL_HELD:-false}" = true ] && dl="Out-of-date"
    [ -n "${EH_DL_WAIT:-}" ] && dl="Download Cooldown ($EH_DL_WAIT min)"
    [ "${EH_DL_FAILS:-0}" -gt 0 ] && dl="Download Error"
    printf '%s, %s' "$up" "$dl"
}

esohub_sha256() {
    if command -v sha256sum >/dev/null 2>&1; then sha256sum "$1" | cut -d' ' -f1
    elif command -v shasum >/dev/null 2>&1; then shasum -a 256 "$1" | cut -d' ' -f1
    elif command -v openssl >/dev/null 2>&1; then openssl dgst -sha256 "$1" | awk '{ print $NF }'
    fi
}

esohub_download() {
    local url="$1" out="$2" want="$3" got
    rm -f "$out"
    curl --http1.1 -s -f -L -m 60 -H "User-Agent: $(esohub_ua "$ESOHUB_V2_UA")" -H "X-ESO-Hub-Client-Version: $ESOHUB_V2_VERSION" \
        -H "Accept:" ${EH_USER_TOKEN:+-H "Authorization: Bearer $EH_USER_TOKEN"} -o "$out" --url "$url" </dev/null \
        || curl --http1.1 -s -f -L -m 30 -A "$(esohub_ua "$ESOHUB_V1_UA")" -o "$out" --url "$url" </dev/null \
        || curl --http1.1 -s -f -L -m 30 -A "${RAND_UA:-Mozilla/5.0}" -o "$out" --url "$url" </dev/null \
        || { rm -f "$out"; return 1; }
    if [ -n "$want" ]; then
        got=$(esohub_sha256 "$out")
        if [ -n "$got" ] && [ "$(printf '%s' "$got" | tr 'A-F' 'a-f')" != "$(printf '%s' "$want" | tr 'A-F' 'a-f')" ]; then
            write_ttc_log "ERROR" "ESO-Hub download $url failed its checksum (expected $want, got $got)."
            rm -f "$out"; return 2
        fi
    fi
    unzip -t "$out" > /dev/null 2>&1 || { rm -f "$out"; return 1; }
    return 0
}

esohub_zip_sized() {
    local flags csize
    [ -s "$1" ] || return 1
    flags="$(od -An -tu2 -j6 -N2 "$1" 2>/dev/null | tr -d ' ')"
    csize="$(od -An -tu4 -j18 -N4 "$1" 2>/dev/null | tr -d ' ')"
    [ -n "$flags" ] && [ -n "$csize" ] && [ $((flags & 8)) -eq 0 ] && [ "$csize" -gt 0 ]
}

esohub_zip() {
    local out="$1" dir="$2"; shift 2
    ESOHUB_ZIP_TOOL=""
    rm -f "$out"
    if command -v zip >/dev/null 2>&1 && (cd "$dir" && zip -q -X -D "$out" "$@") >/dev/null 2>&1 && esohub_zip_sized "$out"; then ESOHUB_ZIP_TOOL="zip"; return 0; fi
    rm -f "$out"
    if command -v python3 >/dev/null 2>&1 && python3 -I -c 'import os, sys, zipfile
z = zipfile.ZipFile(sys.argv[1], "w", zipfile.ZIP_DEFLATED)
for n in sys.argv[3:]: z.write(os.path.join(sys.argv[2], n), n)
z.close()' "$out" "$dir" "$@" >/dev/null 2>&1 && esohub_zip_sized "$out"; then ESOHUB_ZIP_TOOL="python3"; return 0; fi
    rm -f "$out"
    if command -v bsdtar >/dev/null 2>&1 && bsdtar --format zip -cf "$out" -C "$dir" "$@" >/dev/null 2>&1 && [ -s "$out" ]; then ESOHUB_ZIP_TOOL="bsdtar"; return 0; fi
    rm -f "$out"
    if tar --version 2>/dev/null | grep -qi bsdtar && tar --format zip -cf "$out" -C "$dir" "$@" >/dev/null 2>&1 && [ -s "$out" ]; then ESOHUB_ZIP_TOOL="bsdtar"; return 0; fi
    rm -f "$out"
    return 1
}

esohub_upload_name() {
    uuid_v4
}

esohub_boundary() {
    od -An -N20 -tx1 /dev/urandom 2>/dev/null | tr -d ' \n'
}

esohub_multipart() {
    local out="$1" boundary="$2" name="$3" zipf="$4"
    {
        printf -- '--%s\r\nContent-Disposition: form-data; name="server"\r\n\r\nlive\r\n' "$boundary"
        printf -- '--%s\r\nContent-Disposition: form-data; name="archive"; filename="%s.zip"\r\nContent-Type: application/zip\r\n\r\n' "$boundary" "$name"
        cat "$zipf" || return 1
        printf -- '\r\n--%s--\r\n' "$boundary"
    } > "$out"
}

esohub_sent_lines() {
    printf '%s\n' "$1" | awk -F '|' '
        $1 ~ /^[0-9]+$/ && $1 + 0 > 0 && index($0, "Listed\033[0m for ") {
            s = substr($0, length($1) + 2)
            sub(/Listed\033\[0m for /, "Listing sent\033[0m for ", s)
            sub(/ \033\[34m\[AVAILABLE\]\033\[0m[ \t\r]*$/, "", s)
            printf "%s\tESO-Hub\t%s\n", $1, s
        }'
}

esohub_upload_reply() {
    ESOHUB_UPLOAD_REPLY=""; ESOHUB_UPLOAD_API="$2"
    [ "$1" != /dev/null ] || return 0
    ESOHUB_UPLOAD_REPLY="$(reply_excerpt "$1")"
    rm -f "$1"
}

esohub_upload_result() {
    local rc="$1" code="$2" head="$3" api="$4" where why
    ESOHUB_UPLOAD_CODE="${code:-000}"
    if [ "$rc" -eq 0 ] && [ "${code:-000}" -ge 200 ] 2>/dev/null && [ "$code" -lt 300 ]; then
        [ "$head" != /dev/null ] && rm -f "$head"
        return 0
    fi
    if [ "$rc" -ne 0 ]; then
        why="no answer (curl $rc)"
    elif [ "${code:-000}" -ge 300 ] 2>/dev/null && [ "$code" -lt 400 ]; then
        where="$(grep -i '^location:' "$head" 2>/dev/null | head -n 1 | cut -d' ' -f2- | tr -d '\r')"
        why="HTTP $code, sent elsewhere${where:+ ($where)}, so the scans never arrived"
    elif [ "$code" = "403" ] && grep -qi '^cf-mitigated:' "$head" 2>/dev/null; then
        why="HTTP 403, ESO-Hub's Cloudflare check"
    else
        why="HTTP ${code:-000}${ESOHUB_UPLOAD_REPLY:+ ($ESOHUB_UPLOAD_REPLY)}"
    fi
    ESOHUB_UPLOAD_FAILS="${ESOHUB_UPLOAD_FAILS:+$ESOHUB_UPLOAD_FAILS; }API $api $why"
    [ "$head" != /dev/null ] && rm -f "$head"
    return 1
}

esohub_upload_v2() {
    local url="$1" zipf="$TEMP_DIR_ROOT/lttc_eh_upload.zip" form="$TEMP_DIR_ROOT/lttc_eh_upload.form" rc f reply head code boundary size expect
    local -a found
    shift
    found=()
    for f in "$@"; do [ -f "$SAVED_VAR_DIR/$f" ] && found+=("$f"); done
    [ "${#found[@]}" -gt 0 ] || return 1
    if ! esohub_zip "$zipf" "$SAVED_VAR_DIR" "${found[@]}"; then
        write_ttc_log "WARN" "ESO-Hub v2 upload needs python3 or zip to pack ${found[*]}; neither worked."
        ESOHUB_UPLOAD_FAILS="${ESOHUB_UPLOAD_FAILS:+$ESOHUB_UPLOAD_FAILS; }API v2 could not pack the save files (needs python3 or zip)"
        return 1
    fi
    if [ "$ESOHUB_ZIP_TOOL" = "bsdtar" ]; then
        write_ttc_log "WARN" "ESO-Hub: packed ${found[*]} with bsdtar because python3 and zip are missing. bsdtar leaves each file's size and checksum out of the zip header, unlike ESO-Hub's own client, so ESO-Hub may read the file as empty. Install python3 or zip."
    fi
    boundary="$(esohub_boundary)"
    if [ "${#boundary}" -ne 40 ] || ! esohub_multipart "$form" "$boundary" "$(esohub_upload_name)" "$zipf"; then
        write_ttc_log "WARN" "ESO-Hub v2 upload could not build the form for ${found[*]}."
        rm -f "$zipf" "$form"
        return 1
    fi
    size="$(wc -c < "$form" | tr -d ' ')"
    expect="Expect:"
    [ "$size" -ge 1048576 ] 2>/dev/null && expect="Expect: 100-Continue"
    reply="$(mktemp "$TEMP_DIR_ROOT/lttc_eh_reply.XXXXXX" 2>/dev/null)" || reply=/dev/null
    head="$(mktemp "$TEMP_DIR_ROOT/lttc_eh_head.XXXXXX" 2>/dev/null)" || head=/dev/null
    code="$(curl --http1.1 -s -m 60 -H "Accept:" -H "Content-Type: multipart/form-data; boundary=$boundary" \
        -H "User-Agent: $(esohub_ua "$ESOHUB_V2_UA")" -H "X-ESO-Hub-Client-Version: $ESOHUB_V2_VERSION" \
        ${EH_USER_TOKEN:+-H "Authorization: Bearer $EH_USER_TOKEN"} -H "Content-Length: $size" -H "$expect" \
        --data-binary "@$form" -D "$head" -o "$reply" -w '%{http_code}' "$url" 2>/dev/null)"
    rc=$?
    rm -f "$zipf" "$form"
    esohub_upload_reply "$reply" v2
    ESOHUB_UPLOAD_URL="$url"
    esohub_upload_result "$rc" "$code" "$head" v2
}

esohub_v1_target() {
    if [ -n "${EH_USER_TOKEN:-}" ]; then
        printf '%s?user_token=%s' "$1" "$EH_USER_TOKEN"
    elif [ "${ESOHUB_V1_EMPTY_TOKEN:-0}" = 1 ]; then
        printf '%s?user_token=' "$1"
    else
        printf '%s' "$1"
    fi
}

esohub_upload_v1() {
    local url="$1" f reply rc head code target
    shift
    for f in "$@"; do
        while :; do
            reply="$(mktemp "$TEMP_DIR_ROOT/lttc_eh_reply.XXXXXX" 2>/dev/null)" || reply=/dev/null
            head="$(mktemp "$TEMP_DIR_ROOT/lttc_eh_head.XXXXXX" 2>/dev/null)" || head=/dev/null
            target="$(esohub_v1_target "$url")"
            code="$(curl --http1.1 -s -m 60 -A "$(esohub_ua "$ESOHUB_V1_UA")" -F "file=@\"$SAVED_VAR_DIR/$f\"" \
                -D "$head" -o "$reply" -w '%{http_code}' "$target" 2>/dev/null)"
            rc=$?
            esohub_upload_reply "$reply" v1
            ESOHUB_UPLOAD_URL="$url"
            if [ "$rc" -eq 0 ] && [ -z "${EH_USER_TOKEN:-}" ] && [ "${ESOHUB_V1_EMPTY_TOKEN:-0}" != 1 ] \
                && ! { [ "${code:-000}" -ge 200 ] 2>/dev/null && [ "$code" -lt 300 ]; } \
                && ! grep -qi '^cf-mitigated:' "$head" 2>/dev/null; then
                write_ttc_log "WARN" "ESO-Hub v1 refused $f without ?user_token= (HTTP ${code:-000}${ESOHUB_UPLOAD_REPLY:+: $ESOHUB_UPLOAD_REPLY}); sending it again with an empty ?user_token=, as the 6.0 script did."
                [ "$head" != /dev/null ] && rm -f "$head"
                ESOHUB_V1_EMPTY_TOKEN=1
                continue
            fi
            break
        done
        esohub_upload_result "$rc" "$code" "$head" v1 || return 1
    done
    return 0
}

esohub_upload() {
    local api="$1" endpoint="$2" send="$3" all="$4" folder="${5:-}" url v1_ep v1_url
    local -a send_files all_files
    case "$endpoint" in http://*|https://*) url="$endpoint" ;; *) url="$ESOHUB_API$endpoint" ;; esac
    v1_ep=""
    [ "$api" != "v1" ] && [ -n "$folder" ] && v1_ep="$(printf '%s\n' "${ESOHUB_V1_EPS:-}" | awk -F'|' -v f="$folder" '$1 == f { print $2; exit }')"
    [ -n "$v1_ep" ] || v1_ep="$endpoint"
    case "$v1_ep" in http://*|https://*) v1_url="$v1_ep" ;; *) v1_url="$ESOHUB_API$v1_ep" ;; esac
    send_files=(); all_files=()
    while IFS= read -r f; do [ -n "$f" ] && send_files+=("$f"); done <<< "$(printf '%s' "$send" | tr ';' '\n')"
    while IFS= read -r f; do [ -n "$f" ] && all_files+=("$f"); done <<< "$(printf '%s' "$all" | tr ';' '\n')"
    [ "${#send_files[@]}" -gt 0 ] || return 1
    [ "${#all_files[@]}" -gt 0 ] || all_files=("${send_files[@]}")
    ESOHUB_UPLOAD_FAILS=""
    if [ "$api" != "v1" ]; then
        esohub_upload_v2 "$url" "${all_files[@]}" && return 0
    fi
    esohub_upload_v1 "$v1_url" "${send_files[@]}" && return 0
    return 1
}

esohub_curl_quote() {
    printf '%s' "$1" | sed 's/[\\"]/\\&/g'
}

esohub_login_reason() {
    local code="$1" head="$2" msg
    if [ -z "$code" ] || [ "$code" = "000" ]; then echo "no connection to ESO-Hub"; return; fi
    if grep -qi '^cf-mitigated: *challenge' "$head" 2>/dev/null; then echo "ESO-Hub's server answered with a Cloudflare check"; return; fi
    msg=$(grep -o '"message" *: *"[^"]*"' "$3" 2>/dev/null | head -n 1 | cut -d'"' -f4 | tr -cd '[:print:]' | tr -d '\\' | cut -c1-120)
    case "$code" in 200|401|403|422) echo "ESO-Hub did not accept that username and password${msg:+ ($msg)}"; return ;; esac
    echo "ESO-Hub answered HTTP $code${msg:+ ($msg)}"
}

esohub_request_token() {
    local user pass work code why_v2
    ESOHUB_TOKEN=""; ESOHUB_LOGIN_FAIL=""; ESOHUB_LOGIN_BLOCKED=false
    user=$(esohub_curl_quote "$1"); pass=$(esohub_curl_quote "$2")
    work=$(mktemp -d 2>/dev/null) || return 1
    code=$({ printf 'header = "Authorization: Basic %s"\n' "$(printf '%s:%s' "$1" "$2" | base64 | tr -d '\n')"; } \
        | curl --http1.1 -s -m 30 -X POST -D "$work/h" -o "$work/b" -w '%{http_code}' -H "Accept:" \
        -H "Content-Type: application/json" -H "User-Agent: $(esohub_ua "$ESOHUB_V2_UA")" -H "X-ESO-Hub-Client-Version: $ESOHUB_V2_VERSION" \
        -K - -H "Content-Length: 2" -H "Expect:" --data-binary '[]' "$ESOHUB_API/v2/api/request-token" 2>/dev/null)
    ESOHUB_TOKEN=$(grep -o '"token" *: *"[^"]*"' "$work/b" 2>/dev/null | head -n 1 | cut -d'"' -f4)
    why_v2=$(esohub_login_reason "$code" "$work/h" "$work/b")
    if [ -z "$ESOHUB_TOKEN" ]; then
        rm -f "$work/h" "$work/b"
        code=$({ printf 'data-urlencode = "username=%s"\ndata-urlencode = "password=%s"\n' "$user" "$pass"; } \
            | curl --http1.1 -s -m 30 -K - -X POST -D "$work/h" -o "$work/b" -w '%{http_code}' \
            -H "User-Agent: $(esohub_ua "$ESOHUB_V1_UA")" \
            --data-urlencode "client_system=${SYS_ID:-linux}" \
            --data-urlencode "client_version=1.0.9" \
            --data-urlencode "client_version_int=1009" \
            --data-urlencode "lang=en" \
            "$ESOHUB_API/v1/api/login" 2>/dev/null)
        ESOHUB_TOKEN=$(grep -o '"token" *: *"[^"]*"' "$work/b" 2>/dev/null | head -n 1 | cut -d'"' -f4)
        if [ -z "$ESOHUB_TOKEN" ]; then
            case "$why_v2" in
                *Cloudflare*)
                    ESOHUB_LOGIN_FAIL=$(esohub_login_reason "$code" "$work/h" "$work/b")
                    case "$ESOHUB_LOGIN_FAIL" in *Cloudflare*) ESOHUB_LOGIN_BLOCKED=true ;; esac ;;
                *) ESOHUB_LOGIN_FAIL="$why_v2" ;;
            esac
        fi
    fi
    rm -rf "$work"
    [ -n "$ESOHUB_TOKEN" ]
}

esohub_open() {
    open_url "$1"
}

esohub_code_poll() {
    esohub_http "$2/b" "$2/h" "$ESOHUB_API/v2/api/request-token-with-code" -X POST \
        -H "User-Agent: $(esohub_ua "$ESOHUB_V2_UA")" -H "X-ESO-Hub-Client-Version: $ESOHUB_V2_VERSION" \
        -H "Accept: application/json" -H "Content-Type: application/json" --data "{\"code\":\"$1\"}"
}

esohub_code_wait() {
    local start=$SECONDS ans
    if read -r -t "$1" ans < /dev/tty 2>/dev/null; then return 0; fi
    [ $((SECONDS - start)) -ge 1 ] || sleep "$1"
    return 1
}

esohub_wait_text() {
    if [ "$1" -ge 120 ]; then echo "$(($1 / 60)) minutes"; else echo "$1 seconds"; fi
}

esohub_code_answer() {
    local msg
    if [ -z "$1" ] || [ "$1" = "000" ]; then echo "no connection"; return; fi
    msg=$(grep -o '"message" *: *"[^"]*"' "$2" 2>/dev/null | head -n 1 | cut -d'"' -f4 | tr -cd '[:print:]' | tr -d '\\' | cut -c1-120)
    echo "HTTP $1${msg:+, $msg}"
}

esohub_code_login() {
    local code url work deadline http
    ESOHUB_TOKEN=""; ESOHUB_LOGIN_USER=""; ESOHUB_LOGIN_FAIL=""; ESOHUB_LOGIN_BLOCKED=false
    code="$(uuid_v4)"
    case "$code" in
        [0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f]-*-4*) ;;
        *) ESOHUB_LOGIN_FAIL="this system couldn't make a login code"; return 1 ;;
    esac
    if ! work=$(mktemp -d 2>/dev/null); then
        ESOHUB_LOGIN_FAIL="the updater couldn't make a temporary folder"
        return 1
    fi
    url="$ESOHUB_LOGIN_PAGE$code"
    http=$(esohub_code_poll "$code" "$work")
    if [ -z "$http" ] || [ "$http" = "000" ]; then
        ESOHUB_LOGIN_FAIL="no connection to ESO-Hub"
        rm -rf "$work"
        return 1
    fi
    if grep -qi '^cf-mitigated: *challenge' "$work/h" 2>/dev/null; then
        ESOHUB_LOGIN_FAIL="ESO-Hub's server answered with a Cloudflare check"; ESOHUB_LOGIN_BLOCKED=true
        rm -rf "$work"
        return 1
    fi
    echo -e " \e[0;33mLog in to ESO-Hub in your browser \e[90m(opening it now)\e[0;33m and link this device when ESO-Hub asks.\e[0m"
    echo -e " \e[90mIf no browser opens, open this address yourself:\e[0m \e[0;35m$url\e[0m"
    esohub_open "$url"
    deadline=$((SECONDS + ESOHUB_CODE_SECONDS))
    echo -e " \e[36mWaiting for ESO-Hub to confirm the login \e[90m(up to $(esohub_wait_text "$ESOHUB_CODE_SECONDS"), Enter stops waiting)\e[36m...\e[0m"
    while :; do
        http=$(esohub_code_poll "$code" "$work")
        ESOHUB_TOKEN=$(grep -o '"token" *: *"[^"]*"' "$work/b" 2>/dev/null | head -n 1 | cut -d'"' -f4)
        if [ -n "$ESOHUB_TOKEN" ]; then
            ESOHUB_LOGIN_USER=$(grep -o '"username" *: *"[^"]*"' "$work/b" 2>/dev/null | head -n 1 | cut -d'"' -f4 | tr -cd '[:print:]' | tr -d '\\' | cut -c1-60)
            break
        fi
        if grep -qi '^cf-mitigated: *challenge' "$work/h" 2>/dev/null; then
            ESOHUB_LOGIN_FAIL="ESO-Hub's server answered with a Cloudflare check"; ESOHUB_LOGIN_BLOCKED=true
            break
        fi
        if [ "$SECONDS" -ge "$deadline" ]; then
            ESOHUB_LOGIN_FAIL="ESO-Hub didn't confirm the login within $(esohub_wait_text "$ESOHUB_CODE_SECONDS") (last answer: $(esohub_code_answer "$http" "$work/b"))"
            break
        fi
        if esohub_code_wait "$ESOHUB_CODE_POLL"; then
            ESOHUB_LOGIN_FAIL="you stopped waiting"
            break
        fi
    done
    rm -rf "$work"
    [ -n "$ESOHUB_TOKEN" ]
}
