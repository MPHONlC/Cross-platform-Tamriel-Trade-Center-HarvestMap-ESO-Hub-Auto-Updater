TTC_BATCH_SIZE=100
TTC_CHECK_EVERY=7200
TTC_WEB_CLIENT_VERSION="3.1.0.0"

ttc_method_key() {
    case "${1:-${TTC_UPLOAD_METHOD:-webclient}}" in
        clientexe|ClientExe|Client.exe) printf 'clientexe' ;;
        *) printf 'webclient' ;;
    esac
}

ttc_method_name() {
    if [ "$(ttc_method_key "${1:-}")" = webclient ]; then
        printf 'WebClient (Listings)'
    else
        printf 'Client.exe (HTTP/1.1 + Guild Sales)'
    fi
}

ttc_method_other() {
    if [ "$(ttc_method_key "${1:-}")" = webclient ]; then printf 'clientexe'; else printf 'webclient'; fi
}

ttc_step_name() {
    if [ "$1" = webclient_ua ]; then
        printf '%s with a browser User-Agent' "$(ttc_method_name webclient)"
    else
        ttc_method_name "$1"
    fi
}

ttc_web_browser_ua() {
    browser_local_ua
}

ttc_note_block() {
    case "$1" in 400|401|403|406) TTC_WEB_BLOCKED=1 ;; esac
}

ttc_price_table_version() {
    local v=""
    [ -f "$1" ] && v=$(head -n 2 "$1" 2>/dev/null | tr -d '\r' | grep -iE '^--Version[ \t]*=[ \t]*[0-9]+' \
        | grep -oE '[0-9]+' | head -n 1)
    printf '%s' "${v:-0}"
}

ttc_client_id() {
    if [ -z "${TTC_CLIENT_ID:-}" ]; then
        TTC_CLIENT_ID="$(uuid_v4)"
        CONFIG_CHANGED=true
    fi
}

ttc_client_headers() {
    local len
    if [ "${TTC_SEND_AS:-clientexe}" = webclient ]; then
        if [ -n "${TTC_WEB_UA:-}" ]; then TTC_HEADERS=(-A "$TTC_WEB_UA"); else TTC_HEADERS=(-H "User-Agent:"); fi
        [ "${1:-}" = "post" ] && TTC_HEADERS+=(-H "Content-Type: application/json; charset=UTF-8")
        TTC_HEADERS+=(-H "WebClientVersion: $TTC_WEB_CLIENT_VERSION" -H "ClientID: $TTC_CLIENT_ID")
        return 0
    fi
    TTC_HEADERS=(--http1.1 --no-alpn -H "User-Agent:" -H "Accept:")
    [ -n "${TTC_CLIENT_VERSION:-}" ] && TTC_HEADERS+=(-H "ClientVersion: $TTC_CLIENT_VERSION")
    TTC_HEADERS+=(-H "ClientID: $TTC_CLIENT_ID")
    if [ "${1:-}" = "post" ]; then
        TTC_HEADERS+=(-H "Content-Type: application/json; charset=utf-8")
        len="$(wc -c < "$2" 2>/dev/null | tr -d ' ')"
        [ -n "$len" ] && TTC_HEADERS+=(-H "Content-Length: $len")
        TTC_HEADERS+=(-H "Expect: 100-continue" --expect100-timeout 0.35)
    fi
    TTC_HEADERS+=(-H "Connection: Keep-Alive")
}

ttc_urlencode() {
    TTC_URL_TEXT="$1" TTC_URL_WEB="$([ "${TTC_SEND_AS:-clientexe}" = webclient ] && echo 1)" LC_ALL=C awk 'BEGIN {
        for (i = 1; i < 256; i++) ord[sprintf("%c", i)] = i
        s = ENVIRON["TTC_URL_TEXT"]; web = ENVIRON["TTC_URL_WEB"] == "1"; out = ""
        for (i = 1; i <= length(s); i++) {
            c = substr(s, i, 1)
            if (web) {
                if (c ~ /[A-Za-z0-9_.!~*()-]/ || c == "\047") out = out c
                else out = out sprintf("%%%02X", ord[c])
            }
            else if (c ~ /[A-Za-z0-9_.!*()-]/) out = out c
            else if (c == " ") out = out "+"
            else out = out sprintf("%%%02x", ord[c])
        }
        printf "%s", out
    }'
}

ttc_upload_parse() {
    awk -v region="$2" -v now="$3" -v cache="$4" -v salecache="${5:-}" -v shape="${6:-client}" '
    function trim(s) { sub(/^[ \t\r]+/, "", s); sub(/[ \t\r,]+$/, "", s); return s }
    function unkey(s) { s = trim(s); sub(/^\[/, "", s); sub(/\]$/, "", s); if (s ~ /^".*"$/) s = substr(s, 2, length(s) - 2); return s }
    function unq(s) { gsub(/"/, "", s); return s }
    function slash(s,    n, i, p, out) { n = split(s, p, "/"); out = p[1]; for (i = 2; i <= n; i++) out = out "\\/" p[i]; return out }
    function jstr(s) { return "\"" slash(s) "\"" }
    function jlink(s) { if (s == "" || s == "nil") return "null"; return "\"" slash(substr(s, 2, length(s) - 2)) "\"" }
    function field(d, k) { return ((d, k) in val) ? val[d, k] : "" }
    function add(json, name, v) { if (v == "" || v == "nil") return json; return json (json == "" ? "" : ",") "\"" name "\":" v }
    function nn(v) { v = unq(v); return (v == "" || v == "nil") ? "null" : v }
    function nz(v) { v = unq(v); return (v == "" || v == "nil") ? "0" : v }
    function sorted_list(d,    n, i, j, t, a, out) {
        n = 0
        for (i = 0; i < 64; i++) if ((d, "#" i) in val) a[++n] = val[d, "#" i] + 0
        for (i = 1; i <= n; i++) for (j = i + 1; j <= n; j++) if (a[j] < a[i]) { t = a[i]; a[i] = a[j]; a[j] = t }
        out = ""
        for (i = 1; i <= n; i++) out = out (i > 1 ? "," : "") a[i]
        return "[" out "]"
    }
    function put(d, k, v) { if (!((d, k) in val)) klist[d] = klist[d] (klist[d] == "" ? "" : SUBSEP) k; val[d, k] = v }
    function clear(d,    n, i, p) { n = split(klist[d], p, SUBSEP); for (i = 1; i <= n; i++) delete val[d, p[i]]; klist[d] = "" }
    function client_item_json(d,    j, v) {
        j = ""
        v = unq(field(d, "Category2IDOverWrite")); if (v != "" && v != "nil") j = "\"Category2IDOverWrite\":" v ","
        j = j "\"ID\":" nn(field(d, "ID")) ",\"ItemLink\":" jlink(field(d, "ItemLink")) ",\"LevelTotal\":" nz(field(d, "Level"))
        v = field(d, "MasterWritInfo"); if (v != "") j = j ",\"MasterWritInfo\":" v
        v = field(d, "PotionEffects"); if (v != "") j = j ",\"PotionEffectIDs\":" v
        j = j ",\"QualityID\":" nz(field(d, "QualityID"))
        v = unq(field(d, "TraitID")); if (v != "" && v != "nil") j = j ",\"TraitID\":" v
        return "{" j ",\"UID\":" nz(field(d, "UID")) "}"
    }
    function raw(v) { return (v == "" || v == "nil") ? "" : v }
    function web_item_json(d,    j) {
        j = ""
        j = add(j, "ID", raw(field(d, "ID")))
        j = add(j, "UID", raw(field(d, "UID")))
        j = add(j, "QualityID", raw(field(d, "QualityID")))
        j = add(j, "Category2IDOverWrite", raw(field(d, "Category2IDOverWrite")))
        j = add(j, "TraitID", raw(field(d, "TraitID")))
        j = add(j, "LevelTotal", raw(field(d, "Level")))
        j = add(j, "PotionEffectIDs", field(d, "PotionEffects"))
        j = add(j, "MasterWritInfo", field(d, "MasterWritInfoWeb") == "" ? "null" : field(d, "MasterWritInfoWeb"))
        return "{" j "}"
    }
    function item_json(d) { return shape == "web" ? web_item_json(d) : client_item_json(d) }
    function close_table(d,    sub_d, j, key, pe) {
        key = stack[d]
        if (d >= 2 && stack[d - 1] != "" && (key == "PotionEffects" || key == "RequiredPotionEffectIDs")) {
            put(d - 1, key, sorted_list(d))
        } else if (key == "MasterWritInfo") {
            j = ""
            j = add(j, "NumVoucher", unq(field(d, "NumVoucher")))
            j = add(j, "RequiredItemID", unq(field(d, "RequiredItemID")))
            j = add(j, "RequiredPotionEffectIDs", field(d, "RequiredPotionEffectIDs"))
            j = add(j, "RequiredQualityID", unq(field(d, "RequiredQualityID")))
            j = add(j, "RequiredSetID", unq(field(d, "RequiredSetID")))
            j = add(j, "RequiredStyleID", unq(field(d, "RequiredStyleID")))
            j = add(j, "RequiredTraitID", unq(field(d, "RequiredTraitID")))
            put(d - 1, "MasterWritInfo", "{" j "}")
            j = ""
            j = add(j, "RequiredItemID", raw(field(d, "RequiredItemID")))
            j = add(j, "RequiredQualityID", raw(field(d, "RequiredQualityID")))
            j = add(j, "RequiredTraitID", raw(field(d, "RequiredTraitID")))
            j = add(j, "RequiredSetID", raw(field(d, "RequiredSetID")))
            j = add(j, "RequiredStyleID", raw(field(d, "RequiredStyleID")))
            j = add(j, "RequiredPotionEffectIDs", field(d, "RequiredPotionEffectIDs"))
            j = add(j, "NumVoucher", raw(field(d, "NumVoucher")))
            put(d - 1, "MasterWritInfoWeb", "{" j "}")
        } else if (d == 9 && stack[5] == region "Data" && stack[6] == "Guilds" && stack[8] == "Entries") {
            n_self++
            self_acct[n_self] = stack[3]; self_guild[n_self] = stack[7]
            self_amount[n_self] = nz(field(d, "Amount")); self_price[n_self] = nz(field(d, "TotalPrice"))
            self_show[n_self] = client_item_json(d); self_item[n_self] = item_json(d); self_uid[n_self] = field(d, "UID"); self_link[n_self] = field(d, "ItemLink")
        } else if (d == 7 && stack[5] == region "Data" && stack[6] == "Guilds") {
            guild_scan[stack[3], stack[7]] = field(d, "LastFullScan"); self_guilds[stack[3], stack[7]] = 1
            guild_kiosk[stack[3], stack[7]] = field(d, "KioskLocationID")
        } else if (d == 11 && stack[5] == region "Data" && stack[6] == "AutoRecordEntries" && stack[9] == "PlayerListings") {
            n_auto++
            auto_acct[n_auto] = stack[3]; auto_guild[n_auto] = stack[8]; auto_player[n_auto] = stack[10]
            auto_amount[n_auto] = nz(field(d, "Amount")); auto_price[n_auto] = nz(field(d, "TotalPrice"))
            auto_show[n_auto] = client_item_json(d); auto_item[n_auto] = item_json(d); auto_uid[n_auto] = field(d, "UID"); auto_link[n_auto] = field(d, "ItemLink")
            auto_discover[n_auto] = field(d, "DiscoverTime"); auto_expire[n_auto] = field(d, "ExpireTime")
        } else if (d == 8 && stack[5] == region "Data" && stack[6] == "AutoRecordEntries" && stack[7] == "Guilds") {
            auto_kiosk[stack[3], stack[8]] = field(d, "KioskLocationID")
            auto_update[stack[3], stack[8]] = field(d, "LastUpdate"); auto_guilds[stack[3], stack[8]] = 1
        } else if (d == 11 && stack[5] == region "Data" && stack[6] == "SaleHistoryEntries" && stack[9] == "PlayerListings") {
            n_sale++
            sale_acct[n_sale] = stack[3]; sale_guild[n_sale] = stack[8]; sale_player[n_sale] = stack[10]
            sale_item[n_sale] = client_item_json(d); sale_uid[n_sale] = nz(field(d, "UID")); sale_id[n_sale] = nn(field(d, "ID"))
            sale_amount[n_sale] = nz(field(d, "Amount")); sale_price[n_sale] = nz(field(d, "TotalPrice")); sale_time[n_sale] = nz(field(d, "SaleTime"))
        } else if (d == 8 && stack[5] == region "Data" && stack[6] == "SaleHistoryEntries" && stack[7] == "Guilds") {
            sale_kiosk[stack[3], stack[8]] = field(d, "KioskLocationID"); sale_guilds[stack[3], stack[8]] = 1
        } else if (d == 5 && stack[5] == "Settings") {
            set_auto[stack[3]] = field(d, "EnableAutoRecordStoreEntries")
            set_self[stack[3]] = field(d, "EnableSelfEntriesUpload")
        } else if (d == 4 && stack[4] == "$AccountWide") {
            acct_version[stack[3]] = field(d, "ActualVersion")
            acct_culture[stack[3]] = field(d, "ClientCulture")
            accounts[stack[3]] = 1
        }
        clear(d)
    }
    function skip(cat, why) { stat[cat, why]++; return 0 }
    function keep(cat, guild, player, amount, price, item, uid, link, discover, expire, kiosk, show,    u, j, k) {
        if (discover == "" || expire == "") return skip(cat, "notime")
        discover += 0; expire += 0
        if (discover <= now && discover > newest) newest = discover
        if (discover <= now && discover > cat_newest[cat]) cat_newest[cat] = discover
        u = unq(uid)
        if (u == "" || u == "0") return skip(cat, "uid")
        if (discover > now) return skip(cat, "future")
        if (now > expire) return skip(cat, "expired")
        if (now - discover > 21600) return skip(cat, "old")
        if ((u in sent) && sent[u] >= discover) return skip(cat, "sent")
        if (index(item, "\"ID\":null") || (shape == "web" && item !~ /^\{"ID":/)) { link = unq(link); if (link != "" && link != "nil") nolink[++n_nolink] = link; return skip(cat, "noid") }
        k = "{\"DiscoverUnixTime\":" discover ",\"ExpireUnixTime\":" expire ",\"GuildID\":@@"
        if (kiosk != "") k = k ",\"GuildKioskLocationID\":" kiosk
        k = k ",\"PlayerID\":" jstr(player) ",\"TradeAsset\":{\"Amount\":" amount ",\"Item\":" show ",\"TotalPrice\":" price "}}"
        if (shape == "web") {
            j = "{\"TradeAsset\":{\"Amount\":" amount ",\"TotalPrice\":" price ",\"Item\":" item "},\"PlayerID\":" jstr(player) ",\"GuildID\":@@"
            if (kiosk != "") j = j ",\"GuildKioskLocationID\":" kiosk
            j = j ",\"DiscoverUnixTime\":" discover ",\"ExpireUnixTime\":" expire "}"
        } else {
            j = "{\"DiscoverUnixTime\":" discover ",\"ExpireUnixTime\":" expire ",\"GuildID\":@@"
            if (kiosk != "") j = j ",\"GuildKioskLocationID\":" kiosk
            j = j ",\"PlayerID\":" jstr(player) ",\"TradeAsset\":{\"Amount\":" amount ",\"Item\":" item ",\"TotalPrice\":" price "}}"
        }
        if ((u in best) && best[u] >= discover) return skip(cat, "dupe")
        if (u in best) stat[pick_cat[u], "dupe"]++
        best[u] = discover; pick_guild[u] = guild; pick_json[u] = j; pick_cat[u] = cat; pick_show[u] = (shape == "web" ? k : "")
        return 1
    }
    function keep_sale(i, kiosk,    u, t, j) {
        t = sale_time[i] + 0
        if (t <= now && t > sale_newest) sale_newest = t
        u = sale_uid[i]
        if (u == "" || u == "0") return skip("sale", "uid")
        if (t > now) return skip("sale", "future")
        if (now - t > 86400) return skip("sale", "old")
        if (u in sale_sent) return skip("sale", "sent")
        if (sale_id[i] == "null") return skip("sale", "noid")
        if (u in sale_seen) return skip("sale", "dupe")
        sale_seen[u] = 1
        stat["sale", "ready"]++
        j = "{\"GuildID\":@@,\"GuildKioskLocationID\":" kiosk ",\"PlayerID\":" jstr(sale_player[i]) ",\"SaleUnixTime\":" t \
            ",\"TradeAsset\":{\"Amount\":" sale_amount[i] ",\"Item\":" sale_item[i] ",\"TotalPrice\":" sale_price[i] "}}"
        sale_json[++n_sale_out] = sale_guild[i] "\t" j
        return 1
    }
    BEGIN {
        depth = 0; pending = ""; newest = 0; sale_newest = 0
        if (cache != "") while ((getline l < cache) > 0) { split(l, p, "\t"); if (p[3] + 0 >= now - 86400 && (!(p[1] in sent) || p[2] + 0 > sent[p[1]])) sent[p[1]] = p[2] + 0 }
        if (salecache != "") while ((getline l < salecache) > 0) { split(l, p, "\t"); if (p[3] + 0 >= now - 86400) sale_sent[p[1]] = 1 }
    }
    {
        line = $0; sub(/\r$/, "", line); t = trim(line)
        if (t == "{") { depth++; stack[depth] = pending; pending = ""; next }
        if (t == "}" || t == "},") { close_table(depth); depth--; next }
        eq = index(t, "=")
        if (eq == 0) next
        k = unkey(substr(t, 1, eq - 1)); v = trim(substr(t, eq + 1))
        if (v == "") { pending = k; next }
        if (k ~ /^[0-9]+$/) k = "#" k
        put(depth, k, v)
    }
    END {
        for (a in accounts) {
            old = acct_version[a] + 0 < (shape == "web" ? 7 : 10)
            if (culture == "" && !old) culture = acct_culture[a]
            if (!old && set_auto[a] == "true") for (k in auto_guilds) {
                split(k, p, SUBSEP)
                if (p[1] != a) continue
                need_guild[p[2]] = 1
                if (!(p[2] in kiosk_at) || auto_update[k] + 0 > kiosk_at[p[2]]) { kiosk_at[p[2]] = auto_update[k] + 0; kiosks[p[2]] = auto_kiosk[k] "\t" auto_update[k] }
            }
            if (!old && set_self[a] == "true") for (k in self_guilds) { split(k, p, SUBSEP); if (p[1] == a) need_guild[p[2]] = 1 }
            if (!old && shape != "web") for (k in sale_guilds) { split(k, p, SUBSEP); if (p[1] == a) need_guild[p[2]] = 1 }
            for (i = 1; i <= n_auto; i++) if (auto_acct[i] == a) {
                stat["seen", "total"]++
                if (old) skip("seen", "version")
                else if (set_auto[a] != "true") skip("seen", "off")
                else if (auto_kiosk[a, auto_guild[i]] == "") skip("seen", "notrader")
                else keep("seen", auto_guild[i], auto_player[i], auto_amount[i], auto_price[i], auto_item[i], auto_uid[i], auto_link[i],
                    auto_discover[i], auto_expire[i], auto_kiosk[a, auto_guild[i]], auto_show[i])
            }
            for (i = 1; i <= n_self; i++) if (self_acct[i] == a) {
                stat["own", "total"]++
                if (old) skip("own", "version")
                else if (set_self[a] != "true") skip("own", "off")
                else if (guild_kiosk[a, self_guild[i]] == "") skip("own", "notrader")
                else {
                    scan = guild_scan[a, self_guild[i]]
                    keep("own", self_guild[i], a, self_amount[i], self_price[i], self_item[i], self_uid[i], self_link[i],
                        scan, scan == "" ? "" : scan + 604800, guild_kiosk[a, self_guild[i]], self_show[i])
                }
            }
            if (shape != "web") for (i = 1; i <= n_sale; i++) if (sale_acct[i] == a) {
                stat["sale", "total"]++
                if (old) skip("sale", "version")
                else if (sale_kiosk[a, sale_guild[i]] == "") skip("sale", "notrader")
                else keep_sale(i, sale_kiosk[a, sale_guild[i]])
            }
        }
        for (u in pick_cat) stat[pick_cat[u], "ready"]++
        for (g in need_guild) print "G\t" g
        for (u in pick_json) print "E\t" pick_guild[u] "\t" pick_json[u] (pick_show[u] != "" ? "\t" pick_show[u] : "")
        for (i = 1; i <= n_sale_out; i++) print "S\t" sale_json[i]
        for (i = 1; i <= n_nolink; i++) print "L\t" nolink[i]
        for (g in kiosks) print "K\t" g "\t" kiosks[g]
        for (k in stat) { split(k, p, SUBSEP); if (stat[k] > 0) print "T\t" p[1] "\t" p[2] "\t" stat[k] }
        if (cat_newest["seen"] > 0) print "T\tseen\tnewest\t" cat_newest["seen"]
        if (cat_newest["own"] > 0) print "T\town\tnewest\t" cat_newest["own"]
        if (sale_newest > 0) print "T\tsale\tnewest\t" sale_newest
        gsub(/"/, "", culture)
        print "C\t" culture
        print "N\t" newest
    }' "$1"
}

ttc_upload_remember() {
    tr '{' '\n' < "$1" | awk -v at="$2" '
        /"DiscoverUnixTime":/ { d = $0; sub(/.*"DiscoverUnixTime":/, "", d); sub(/[,}].*/, "", d) }
        /"UID":/ { u = $0; sub(/.*"UID":/, "", u); sub(/[,}].*/, "", u); gsub(/"/, "", u); print u "\t" d "\t" at }'
}

ttc_sale_remember() {
    tr '{' '\n' < "$1" | awk -v at="$2" '
        /"SaleUnixTime":/ { t = $0; sub(/.*"SaleUnixTime":/, "", t); sub(/[,}].*/, "", t) }
        /"UID":/ { u = $0; sub(/.*"UID":/, "", u); sub(/[,}].*/, "", u); gsub(/"/, "", u); print u "\t" t "\t" at }'
}

ttc_http_reason() {
    local rc="$1" code="$2" headers="$3"
    case "$rc" in
        0) ;;
        6) printf "couldn't find the server (DNS)"; return ;;
        7) printf "couldn't connect to the server"; return ;;
        28) printf 'no answer within the time limit'; return ;;
        35|60) printf 'secure connection failed (TLS or certificate)'; return ;;
        *) printf 'connection error (curl %s)' "$rc"; return ;;
    esac
    if [ "$code" = "403" ] && [ -f "$headers" ] && grep -qi '^cf-mitigated:' "$headers"; then
        printf "TTC's Cloudflare check blocked it (HTTP 403)"
    else
        printf 'TTC answered HTTP %s' "${code:-000}"
    fi
}

ttc_note_error() {
    case "|$TTC_UPLOAD_ERRORS|" in
        *"|$1|"*) ;;
        *) TTC_UPLOAD_ERRORS="${TTC_UPLOAD_ERRORS:+$TTC_UPLOAD_ERRORS|}$1" ;;
    esac
}

ttc_upload_error_text() {
    printf '%s' "$TTC_UPLOAD_ERRORS" | sed 's/|/; /g'
}

ttc_reply_note() {
    [ "${2:-0}" -gt 0 ] 2>/dev/null || return 0
    if [ -n "$1" ]; then
        printf ' TTC replied: %s' "$1"
    elif [ "$2" -eq 1 ]; then
        printf " TTC's reply was empty."
    else
        printf " TTC's replies were empty."
    fi
}

ttc_post_json() {
    local code rc headers body
    headers="$(mktemp "$TEMP_DIR_ROOT/lttc_headers.XXXXXX" 2>/dev/null)" || headers=/dev/null
    body="$(mktemp "$TEMP_DIR_ROOT/lttc_body.XXXXXX" 2>/dev/null)" || body=/dev/null
    ttc_client_headers post "$2"
    code="$(curl -s -m 60 -X POST "${TTC_HEADERS[@]}" \
        -D "$headers" -o "$body" -w '%{http_code}' --data-binary "@$2" "https://$1$3" 2>/dev/null)"
    rc=$?
    TTC_HTTP_BODY=""
    if [ "$body" != /dev/null ]; then
        TTC_HTTP_BODY="$(reply_excerpt "$body")"
        rm -f "$body"
    fi
    TTC_HTTP_REASON=""
    TTC_HTTP_CODE="${code:-000}"
    if [ "$rc" -eq 0 ]; then ttc_note_block "$code"; else TTC_HTTP_CODE="curl $rc"; fi
    if [ "$rc" -eq 0 ] && [ "${code:-000}" -ge 200 ] 2>/dev/null && [ "$code" -lt 300 ]; then
        [ "$headers" != /dev/null ] && rm -f "$headers"
        return 0
    fi
    TTC_HTTP_REASON="$(ttc_http_reason "$rc" "$code" "$headers")"
    [ "$headers" != /dev/null ] && rm -f "$headers"
    return 1
}

ttc_version_newer() {
    awk -v a="$1" -v b="$2" 'BEGIN {
        na = split(a, x, "."); nb = split(b, y, "."); n = (na > nb) ? na : nb
        for (i = 1; i <= n; i++) {
            if (x[i] + 0 > y[i] + 0) { print a; exit }
            if (x[i] + 0 < y[i] + 0) { print b; exit }
        }
        print a
    }'
}

ttc_client_version() {
    local exe="${ADDON_DIR:-}/TamrielTradeCentre/Client/Client.exe" v="" s=""
    TTC_CLIENT_VERSION_FROM=""; TTC_CLIENT_VERSION_INSTALLED=""; TTC_CLIENT_VERSION_SERVER=""
    if [ -f "$exe" ]; then
        v="$(LC_ALL=C tr -d '\000' < "$exe" 2>/dev/null | LC_ALL=C grep -ao 'Assembly Version[^0-9]\{0,4\}[0-9][0-9.]*' \
            | tail -n 1 | grep -oE '[0-9]+(\.[0-9]+){3}')"
        TTC_CLIENT_VERSION_INSTALLED="$v"
    fi
    if [ -n "${1:-}" ]; then
        TTC_CLIENT_VERSION="$v"
        ttc_client_headers
        s="$(curl -s -m 20 "${TTC_HEADERS[@]}" "https://$1/api/GetTradeClientVersion" 2>/dev/null \
            | grep -oE '"ClientVersion":"[0-9.]+"' | grep -oE '[0-9]+(\.[0-9]+)+' | head -n 1)"
        TTC_CLIENT_VERSION_SERVER="$s"
    fi
    if [ -n "$v" ] && [ -n "$s" ]; then
        if [ "$(ttc_version_newer "$v" "$s")" = "$v" ]; then
            if [ "$v" = "$s" ]; then
                TTC_CLIENT_VERSION_FROM="the installed Client.exe, the same version TTC's server asks for"
            else
                TTC_CLIENT_VERSION_FROM="the installed Client.exe; TTC's server asks for $s"
            fi
        else
            v="$s"
            TTC_CLIENT_VERSION_FROM="TTC's server; the installed Client.exe is $TTC_CLIENT_VERSION_INSTALLED, and Client.exe updates itself to $s before it sends anything"
        fi
    elif [ -n "$s" ]; then
        v="$s"
        TTC_CLIENT_VERSION_FROM="TTC's server; no Client.exe in the TamrielTradeCentre folder"
    elif [ -n "$v" ]; then
        TTC_CLIENT_VERSION_FROM="the installed Client.exe; TTC's version check didn't answer"
    fi
    TTC_CLIENT_VERSION="$v"
    [ -n "$v" ]
}

ttc_log_items() {
    [ "${LOG_MODE:-}" = "detailed" ] && [ -n "${LOG_FILE:-}" ] || return 0
    local ts
    ts="$(date '+%Y-%m-%d %H:%M:%S')"
    awk -v ts="$ts" -v pre="$1" 'NF { print "[" ts "] [ITEM] " pre $0 }' >> "$LOG_FILE"
}

ttc_describe_entries() {
    awk -F '\t' -v b="$2" -v label="$3" -v now="$4" -v db="${DB_FILE:-}" '
        function num(j, k,    t) { if (!match(j, "\"" k "\":-?[0-9]+")) return ""; t = substr(j, RSTART, RLENGTH); sub(/.*:/, "", t); return t }
        function str(j, k,    t) { if (!match(j, "\"" k "\":\"[^\"]*\"")) return ""; t = substr(j, RSTART + length(k) + 4, RLENGTH - length(k) - 5); gsub(/\\\//, "/", t); return t }
        function age(s) { if (s < 0) return "ahead of this clock"; if (s < 3600) return int(s / 60) "m ago"; if (s < 86400) return int(s / 3600) "h " int((s % 3600) / 60) "m ago"; return int(s / 86400) "d ago" }
        BEGIN { if (db != "") while ((getline l < db) > 0) { split(l, p, "|"); if (p[1] ~ /^[0-9]+$/) name[p[1]] = p[6] } }
        $1 == b {
            j = $4; link = str(j, "ItemLink"); id = ""
            if (match(link, /item:[0-9]+/)) id = substr(link, RSTART + 5, RLENGTH - 5)
            nm = (id in name) ? name[id] : (id != "" ? "item " id : "TTC item " num(j, "ID"))
            k = num(j, "GuildKioskLocationID")
            out = label ": " num(j, "Amount") "x " nm " for " num(j, "TotalPrice") "g by " str(j, "PlayerID") " in " $2 " (TTC guild ID " $3 (k != "" ? ", kiosk " k : ", no kiosk") ")"
            t = num(j, "SaleUnixTime")
            if (t != "") out = out ", sold " age(now - t)
            else out = out ", scanned " age(now - num(j, "DiscoverUnixTime"))
            out = out ". TTC item ID " num(j, "ID") ", UID " num(j, "UID") (link != "" ? ", link " link : "")
            print out
        }' "$1"
}

ttc_sent_lines() {
    awk -F '\t' -v b="$2" -v db="${DB_FILE:-}" '
        function num(j, k,    t) { if (!match(j, "\"" k "\":-?[0-9]+")) return ""; t = substr(j, RSTART, RLENGTH); sub(/.*:/, "", t); return t }
        function str(j, k,    t) { if (!match(j, "\"" k "\":\"[^\"]*\"")) return ""; t = substr(j, RSTART + length(k) + 4, RLENGTH - length(k) - 5); gsub(/\\\//, "/", t); return t }
        BEGIN { if (db != "") while ((getline l < db) > 0) { split(l, p, "|"); if (p[1] ~ /^[0-9]+$/) name[p[1]] = p[6] } }
        $1 == b {
            j = $4; link = str(j, "ItemLink"); id = ""
            if (match(link, /item:[0-9]+/)) id = substr(link, RSTART + 5, RLENGTH - 5)
            nm = (id in name) ? name[id] : (id != "" ? "item " id : "TTC item " num(j, "ID"))
            amt = num(j, "Amount") + 0; price = num(j, "TotalPrice") + 0
            t = num(j, "SaleUnixTime"); what = "Sale"
            if (t == "") { t = num(j, "DiscoverUnixTime"); what = "Listing" }
            enc = nm; gsub(/ /, "+", enc); gsub(/\047/, "%27", enc)
            url = "https://us.tamrieltradecentre.com/pc/Trade/SearchResult?SearchType=Sell&ItemNamePattern=" enc
            shown = (what == "Listing" && (id in name)) ? "\033]8;;" url "\033\\" nm "\033]8;;\033\\" : nm
            printf "%s\tTTC\t \033[36m%s sent\033[0m for \033[32m%s\033[33mgold\033[0m - \033[32m%sx\033[0m %s by \033[36m%s\033[0m in \033[35m%s\033[0m\n", t, what, price, amt, shown, str(j, "PlayerID"), $2
        }' "$1"
}

ttc_batch_index() {
    awk -F '\t' -v kind="$4" -v size="$TTC_BATCH_SIZE" '
        FILENAME == ARGV[1] { id[$1] = $2; next }
        $1 == kind && ($2 in id) {
            n++; print int((n - 1) / size) + 1 "\t" $2 "\t" id[$2] "\t" ($4 != "" ? $4 : $3)
        }' "$1" "$2" > "$3"
}

ttc_guild_id() {
    local out rc code body headers
    headers="$(mktemp "$TEMP_DIR_ROOT/lttc_headers.XXXXXX" 2>/dev/null)" || headers=/dev/null
    ttc_client_headers
    out="$(curl -s -m 30 "${TTC_HEADERS[@]}" -D "$headers" -w '\n%{http_code}' \
        "https://$1/api/PC/Trade/GetGuildID?guildName=$(ttc_urlencode "$2")" 2>/dev/null)"
    rc=$?
    code="${out##*$'\n'}"
    body="${out%$'\n'*}"
    TTC_HTTP_REASON=""
    TTC_GUILD_ID=""
    [ "$rc" -eq 0 ] && ttc_note_block "$code"
    if [ "$rc" -eq 0 ] && [ "$code" = "200" ]; then
        [ "$headers" != /dev/null ] && rm -f "$headers"
        TTC_GUILD_ID="$(printf '%s' "$body" | grep -oE '"GuildID":[0-9]+' | grep -oE '[0-9]+' | head -n 1)"
        [ -n "$TTC_GUILD_ID" ] && return 0
        TTC_HTTP_REASON="TTC sent no guild ID"
        return 1
    fi
    TTC_HTTP_REASON="$(ttc_http_reason "$rc" "$code" "$headers")"
    [ "$headers" != /dev/null ] && rm -f "$headers"
    return 1
}

ttc_upload_cache() { printf '%s/LTTC_TTC_Uploaded_%s.txt' "$DB_DIR" "$1"; }

ttc_sale_cache() { printf '%s/LTTC_TTC_Sales_%s.txt' "$DB_DIR" "$1"; }

ttc_make_batches() {
    awk -F '\t' -v dir="$1" -v kind="$2" -v name="$3" -v size="$TTC_BATCH_SIZE" -v web="${6:-}" '
        function num(j, k,    v) { if (!match(j, "\"" k "\":-?[0-9]+")) return 0; v = substr(j, RSTART + length(k) + 3, RLENGTH - length(k) - 3); return v + 0 }
        function pid(j,    v) { if (!match(j, /"PlayerID":"[^"]*"/)) return ""; v = substr(j, RSTART + 12, RLENGTH - 13); return v }
        function itemid(j,    v) { if (!match(j, /"Item":\{"ID":-?[0-9]+/)) return 0; v = substr(j, RSTART + 13, RLENGTH - 13); return v + 0 }
        function before(a, b,    x, y) {
            x = tolower(pid(a)); y = tolower(pid(b))
            if (x != y) return x < y
            x = pid(a); y = pid(b)
            if (x != y) return x > y
            if (itemid(a) != itemid(b)) return itemid(a) < itemid(b)
            if (num(a, "Amount") != num(b, "Amount")) return num(a, "Amount") < num(b, "Amount")
            if (num(a, "TotalPrice") != num(b, "TotalPrice")) return num(a, "TotalPrice") < num(b, "TotalPrice")
            if (num(a, "ExpireUnixTime") != num(b, "ExpireUnixTime")) return num(a, "ExpireUnixTime") < num(b, "ExpireUnixTime")
            return num(a, "GuildID") < num(b, "GuildID")
        }
        FILENAME == ARGV[1] { id[$1] = $2; next }
        $1 == kind && ($2 in id) {
            j = $3; sub(/@@/, id[$2], j)
            n++; b = int((n - 1) / size) + 1
            line[b, ++cnt[b]] = j
        }
        $1 == kind && !($2 in id) { missing++ }
        END {
            for (b = 1; b <= int((n + size - 1) / size); b++) {
                if (web != "") for (i = 2; i <= cnt[b]; i++) {
                    t = line[b, i]
                    for (k = i - 1; k >= 1 && before(t, line[b, k]); k--) line[b, k + 1] = line[b, k]
                    line[b, k + 1] = t
                }
                f = dir "/" name b
                for (i = 1; i <= cnt[b]; i++) printf "%s%s", (i == 1 ? "[" : ","), line[b, i] > f
                printf "]" > f
                close(f)
            }
            print n + 0 > (dir "/" name "_count"); print missing + 0 > (dir "/" name "_missing")
        }' "$4" "$5"
}

ttc_count() { awk -F '\t' -v c="$2" -v k="$3" '$1 == "T" && index(" " c " ", " " $2 " ") && $3 == k { n += $4 } END { print n + 0 }' "$1"; }

ttc_newest() { awk -F '\t' -v c="$2" '$1 == "T" && index(" " c " ", " " $2 " ") && $3 == "newest" && $4 + 0 > n { n = $4 + 0 } END { print n + 0 }' "$1"; }

ttc_skip_text() {
    awk -F '\t' -v c="$2" -v age="$3" -v dupe="${4:-listed twice (newest kept)}" '
        function part(k, text) { if (n[k] > 0) out = out ", " n[k] " " text }
        $1 == "T" && index(" " c " ", " " $2 " ") { n[$3] += $4 }
        END {
            out = ""
            part("sent", "already sent to TTC in the last 24 hours")
            part("old", "older than " age)
            part("expired", "expired")
            part("future", "dated ahead of this PC clock")
            part("noid", "with no item ID")
            part("notrader", "from guilds without a trader")
            part("off", "turned off in TTC settings")
            part("version", "from an account with old TTC data")
            part("notime", "with no scan time")
            part("uid", "with no item UID")
            part("dupe", dupe)
            sub(/^, /, "", out)
            print out
        }' "$1"
}

ttc_batch_text() {
    local sent="$1" batches="$2" fails="$3" codes="$4" reason="$5" word="batches"
    [ "$batches" -eq 1 ] && word="batch"
    if [ "$batches" -eq 0 ]; then
        printf 'nothing new to send'
    elif [ "$fails" -eq 0 ]; then
        printf '%s sent in %s %s (HTTP %s)' "$sent" "$batches" "$word" "$codes"
    else
        printf '%s sent; TTC refused %s of %s %s (%s)' "$sent" "$fails" "$batches" "$word" "$reason"
    fi
}

ttc_upload_summary() {
    local r="$1" f="$2" now="$3" seen own sales skips newest line
    seen=$(ttc_count "$f" seen total); own=$(ttc_count "$f" own total); sales=$(ttc_count "$f" sale total)
    printf 'TTC %s: TamrielTradeCentre.lua holds %s listings seen at traders, %s of your own listings and %s guild sales.\n' "$r" "$seen" "$own" "$sales"
    line="TTC $r listings: $(ttc_batch_text "${TTC_UPLOAD_COUNT:-0}" "${TTC_LIST_BATCHES:-0}" "${TTC_LIST_FAILS:-0}" "${TTC_LIST_CODES:-}" "${TTC_LIST_REASON:-}")."
    skips="$(ttc_skip_text "$f" "seen own" "6 hours")"
    [ -n "$skips" ] && line="$line Skipped: $skips."
    newest=$(ttc_newest "$f" "seen own")
    [ "$newest" -gt 0 ] && line="$line Newest scan: $(ttc_clock "$newest") ($(age_short $((now - newest))) ago)."
    if [ "${TTC_SEND_AS:-clientexe}" = webclient ]; then
        [ "${TTC_LIST_BATCHES:-0}" -gt 0 ] && line="$line Sent as WebClient $TTC_WEB_CLIENT_VERSION."
    else
        [ "${TTC_LIST_BATCHES:-0}" -gt 0 ] && [ -n "${TTC_CLIENT_VERSION:-}" ] && line="$line Sent as Client.exe $TTC_CLIENT_VERSION (from $TTC_CLIENT_VERSION_FROM)."
    fi
    line="$line$(ttc_reply_note "${TTC_LIST_REPLY:-}" "${TTC_LIST_REPLIES:-0}")"
    printf '%s\n' "$line"
    if [ "${TTC_SEND_AS:-clientexe}" = webclient ]; then
        printf 'TTC %s sales: not sent, %s sends listings only.\n' "$r" "$(ttc_method_name webclient)"
    elif [ "$sales" -eq 0 ]; then
        printf 'TTC %s sales: none in TamrielTradeCentre.lua (TTC records them only with its guild sales setting on).\n' "$r"
    else
        line="TTC $r sales: $(ttc_batch_text "${TTC_SALE_COUNT:-0}" "${TTC_SALE_BATCHES:-0}" "${TTC_SALE_FAILS:-0}" "${TTC_SALE_CODES:-}" "${TTC_SALE_REASON:-}")"
        line="$line."
        skips="$(ttc_skip_text "$f" "sale" "24 hours" "recorded twice (sent once)")"
        [ -n "$skips" ] && line="$line Skipped: $skips."
        newest=$(ttc_newest "$f" "sale")
        [ "$newest" -gt 0 ] && line="$line Newest sale: $(ttc_clock "$newest") ($(age_short $((now - newest))) ago)."
        line="$line$(ttc_reply_note "${TTC_SALE_REPLY:-}" "${TTC_SALE_REPLIES:-0}")"
        printf '%s\n' "$line"
    fi
    if [ "${TTC_GUILD_LOOKUPS:-0}" -gt 0 ]; then
        line="TTC $r guild IDs: $TTC_GUILD_LOOKUPS looked up"
        [ "${TTC_GUILD_FAILS:-0}" -gt 0 ] && line="$line, $TTC_GUILD_FAILS failed ($TTC_GUILD_REASON)"
        printf '%s.\n' "$line"
    fi
}

ttc_codes_add() {
    case " ${1//,/} " in
        *" $2 "*) printf '%s' "$1" ;;
        *) printf '%s' "${1:+$1, }$2" ;;
    esac
}

ttc_upload() {
    local first rc=1 step prev="" err="" label="" count=0 sales=0 ui="" tried="" all=""
    local -a steps
    first="$(ttc_method_key)"
    if [ "$first" = webclient ]; then steps=(webclient webclient_ua clientexe); else steps=(clientexe webclient webclient_ua); fi
    TTC_UPLOAD_FALLBACK=""
    for step in "${steps[@]}"; do
        if [ -n "$prev" ]; then
            [ "$rc" -eq 0 ] && break
            [ "${TTC_UPLOAD_PARSE_FAILED:-0}" -eq 0 ] || break
            if [ "$step" = webclient_ua ] && { [ "$prev" != webclient ] || [ "${TTC_WEB_BLOCKED:-0}" -ne 1 ]; }; then continue; fi
            write_ttc_log "WARN" "TTC $2: upload method $label failed ($err); trying $(ttc_step_name "$step")."
            tried="${tried:+$tried, then }$label failed ($err)"
            all="${all:+$all|}$label: $err"
        fi
        label="$(ttc_step_name "$step")"
        TTC_SEND_AS="${step%_ua}"
        TTC_WEB_UA=""
        [ "$step" = webclient_ua ] && TTC_WEB_UA="$(ttc_web_browser_ua)"
        ttc_upload_once "$@"; rc=$?
        err="$(ttc_upload_error_text)"
        count=$((count + TTC_UPLOAD_COUNT)); sales=$((sales + TTC_SALE_COUNT))
        if [ -n "$TTC_SENT_UI" ]; then
            ui="${ui:+$ui
}$TTC_SENT_UI"
        fi
        prev="$step"
    done
    TTC_UPLOAD_COUNT="$count"; TTC_SALE_COUNT="$sales"; TTC_SENT_UI="$ui"
    [ -n "$tried" ] && TTC_UPLOAD_FALLBACK="$tried, so $label ran"
    [ "$rc" -ne 0 ] && [ -n "$all" ] && TTC_UPLOAD_ERRORS="$all|$label: $err"
    TTC_SEND_AS=""; TTC_WEB_UA=""
    return "$rc"
}

ttc_upload_once() {
    local domain="$1" region="$2" sv="$3" now cache salecache work map guild ok=0 count=0 other batch line noid ready srv shape="client" web=""
    local guilds=0 guild_fails=0 batches=0 batch_fails=0 guild_reason="" batch_reason="" codes=""
    local sales=0 sbatches=0 sfails=0 sreason="" scodes="" reply="" sreply=""
    TTC_LIST_REPLY=""; TTC_LIST_REPLIES=0; TTC_SALE_REPLY=""; TTC_SALE_REPLIES=0; TTC_SENT_UI=""
    TTC_UPLOAD_COUNT=0; TTC_SALE_COUNT=0; TTC_UPLOAD_NEWEST=0; TTC_UPLOAD_ERRORS=""; TTC_UPLOAD_OTHER_NEWEST=0
    TTC_LIST_BATCHES=0; TTC_LIST_FAILS=0; TTC_LIST_CODES=""; TTC_LIST_REASON=""
    TTC_SALE_BATCHES=0; TTC_SALE_FAILS=0; TTC_SALE_CODES=""; TTC_SALE_REASON=""
    TTC_GUILD_LOOKUPS=0; TTC_GUILD_FAILS=0; TTC_GUILD_REASON=""; TTC_UPLOAD_PARSE_FAILED=0; TTC_WEB_BLOCKED=0
    [ "${TTC_SEND_AS:-clientexe}" = webclient ] && { shape="web"; web=1; }
    ttc_client_id
    now="$(date +%s)"
    cache="$(ttc_upload_cache "$region")"; salecache="$(ttc_sale_cache "$region")"
    [ -f "$cache" ] || : > "$cache" 2>/dev/null
    [ -f "$salecache" ] || : > "$salecache" 2>/dev/null
    work="$(mktemp -d "$TEMP_DIR_ROOT/lttc_upload.XXXXXX")" || return 1
    ttc_upload_parse "$sv" "$region" "$now" "$cache" "$salecache" "$shape" > "$work/parsed" 2>/dev/null || { TTC_UPLOAD_PARSE_FAILED=1; ttc_note_error "couldn't read TamrielTradeCentre.lua"; rm -rf "$work"; return 1; }
    TTC_UPLOAD_NEWEST="$(awk -F '\t' '$1 == "N" { print $2 + 0 }' "$work/parsed")"
    if [ "${TTC_UPLOAD_NEWEST:-0}" -le 0 ]; then
        other="EU"; [ "$region" = "EU" ] && other="NA"
        TTC_UPLOAD_OTHER_NEWEST="$(ttc_upload_parse "$sv" "$other" "$now" "" "" "$shape" 2>/dev/null | awk -F '\t' '$1 == "N" { print $2 + 0 }')"
    fi
    map="$work/guilds"
    : > "$map"
    if [ -z "$web" ] && ! ttc_client_version "$domain"; then
        ttc_note_error "couldn't find TTC's client version, so nothing was sent"
        TTC_UPLOAD_COUNT=0; TTC_SALE_COUNT=0
        while IFS= read -r line; do write_ttc_log "INFO" "$line"; done < <(ttc_upload_summary "$region" "$work/parsed" "$now")
        rm -rf "$work"
        return 1
    fi
    while IFS="$(printf '\t')" read -r kind guild _; do
        [ "$kind" = "G" ] || continue
        guilds=$((guilds + 1))
        if ttc_guild_id "$domain" "$guild"; then
            printf '%s\t%s\n' "$guild" "$TTC_GUILD_ID" >> "$map"
        else
            guild_fails=$((guild_fails + 1))
            guild_reason="$TTC_HTTP_REASON"
        fi
    done < "$work/parsed"
    TTC_GUILD_LOOKUPS="$guilds"; TTC_GUILD_FAILS="$guild_fails"; TTC_GUILD_REASON="$guild_reason"
    awk -F '\t' '{ print $1 " = " $2 }' "$map" | ttc_log_items "TTC $region guild ID: "
    if [ -n "$web" ]; then
        write_ttc_log "INFO" "TTC $region: upload method $(ttc_method_name webclient), WebClientVersion $TTC_WEB_CLIENT_VERSION, ${TTC_WEB_UA:+User-Agent $TTC_WEB_UA, }ClientID set."
    else
        srv="didn't answer"; [ -n "${TTC_CLIENT_VERSION_SERVER:-}" ] && srv="$TTC_CLIENT_VERSION_SERVER"
        write_ttc_log "INFO" "TTC $region: upload method $(ttc_method_name clientexe), ClientVersion $TTC_CLIENT_VERSION (installed Client.exe ${TTC_CLIENT_VERSION_INSTALLED:-not found}, TTC's server $srv), ClientID set."
    fi
    [ "$guild_fails" -gt 0 ] && ttc_note_error "guild lookup failed for $guild_fails of $guilds guild(s): $guild_reason"

    ttc_make_batches "$work" E batch "$map" "$work/parsed" "$web"
    [ "$(cat "$work/batch_missing" 2>/dev/null)" != "0" ] && ok=1
    ttc_batch_index "$map" "$work/parsed" "$work/index_E" E
    for batch in "$work"/batch[0-9]*; do
        [ -f "$batch" ] || continue
        batches=$((batches + 1))
        if ttc_post_json "$domain" "$batch" "/api/PC/Trade/PostAutoRecordedEntry"; then
            count=$((count + $(grep -o '"DiscoverUnixTime"' "$batch" | wc -l)))
            ttc_upload_remember "$batch" "$now" >> "$cache"
            ttc_describe_entries "$work/index_E" "${batch##*batch}" "TTC $region listing sent (HTTP $TTC_HTTP_CODE)" "$now" | ttc_log_items ""
            TTC_SENT_UI="${TTC_SENT_UI:+$TTC_SENT_UI
}$(ttc_sent_lines "$work/index_E" "${batch##*batch}")"
        else
            ok=1
            batch_fails=$((batch_fails + 1))
            batch_reason="$TTC_HTTP_REASON"
            ttc_describe_entries "$work/index_E" "${batch##*batch}" "TTC $region listing refused ($TTC_HTTP_REASON)" "$now" | ttc_log_items ""
        fi
        [ -z "$reply" ] && reply="$TTC_HTTP_BODY"
        codes="$(ttc_codes_add "$codes" "$TTC_HTTP_CODE")"
    done
    [ "$batch_fails" -gt 0 ] && ttc_note_error "TTC refused $batch_fails of $batches batch(es): $batch_reason"
    TTC_LIST_BATCHES="$batches"; TTC_LIST_FAILS="$batch_fails"; TTC_LIST_CODES="$codes"; TTC_LIST_REASON="$batch_reason"
    TTC_LIST_REPLY="$reply"; TTC_LIST_REPLIES="$batches"

    noid="$(ttc_count "$work/parsed" "seen own" noid)"
    ready="$(awk -F '\t' '$1 == "E" { n++ } END { print n + 0 }' "$work/parsed")"
    if [ "$(awk -F '\t' '$1 == "C" { print $2 }' "$work/parsed")" = "en" ] && [ "$noid" -lt $((ready / 5)) ]; then
        awk -F '\t' -v dir="$work" -v size="$TTC_BATCH_SIZE" '$1 == "L" {
            n++; f = dir "/links" int((n - 1) / size) + 1
            printf "%s\"%s\"", (n % size == 1 || size == 1) ? "[" : ",", $2 > f
        } END { for (i = 1; i <= int((n + size - 1) / size); i++) printf "]" >> (dir "/links" i) }' "$work/parsed"
        for batch in "$work"/links[0-9]*; do
            [ -f "$batch" ] && ttc_post_json "$domain" "$batch" "/api/PC/Trade/RecordItemLinks"
        done
    fi
    awk -F '\t' 'FILENAME == ARGV[1] { id[$1] = $2; next } $1 == "K" && ($2 in id) {
        printf "{\"GuildID\":%s,\"GuildKioskLocationID\":%s,\"Timestamp\":%s}\n", id[$2], ($3 == "" ? "null" : $3), ($4 == "" ? 0 : $4) }' \
        "$map" "$work/parsed" | while read -r kiosk; do
            printf '%s' "$kiosk" > "$work/kiosk"
            ttc_post_json "$domain" "$work/kiosk" "/api/PC/Trade/VerifyKioskLocation"
        done

    if [ -z "$web" ] && grep -q "^S$(printf '\t')" "$work/parsed"; then
        ttc_make_batches "$work" S sales "$map" "$work/parsed"
        [ "$(cat "$work/sales_missing" 2>/dev/null)" != "0" ] && ok=1
        ttc_batch_index "$map" "$work/parsed" "$work/index_S" S
        for batch in "$work"/sales[0-9]*; do
            [ -f "$batch" ] || continue
            sbatches=$((sbatches + 1))
            if ttc_post_json "$domain" "$batch" "/api/PC/Trade/PostSaleEntry"; then
                sales=$((sales + $(grep -o '"SaleUnixTime"' "$batch" | wc -l)))
                ttc_sale_remember "$batch" "$now" >> "$salecache"
                ttc_describe_entries "$work/index_S" "${batch##*sales}" "TTC $region sale sent (HTTP $TTC_HTTP_CODE)" "$now" | ttc_log_items ""
                TTC_SENT_UI="${TTC_SENT_UI:+$TTC_SENT_UI
}$(ttc_sent_lines "$work/index_S" "${batch##*sales}")"
            else
                ok=1
                sfails=$((sfails + 1))
                sreason="$TTC_HTTP_REASON"
                ttc_describe_entries "$work/index_S" "${batch##*sales}" "TTC $region sale refused ($TTC_HTTP_REASON)" "$now" | ttc_log_items ""
            fi
            [ -z "$sreply" ] && sreply="$TTC_HTTP_BODY"
            scodes="$(ttc_codes_add "$scodes" "$TTC_HTTP_CODE")"
        done
        [ "$sfails" -gt 0 ] && ttc_note_error "TTC refused $sfails of $sbatches sales batch(es): $sreason"
    fi
    TTC_SALE_BATCHES="$sbatches"; TTC_SALE_FAILS="$sfails"; TTC_SALE_CODES="$scodes"; TTC_SALE_REASON="$sreason"
    TTC_SALE_REPLY="$sreply"; TTC_SALE_REPLIES="$sbatches"

    if [ -s "$cache" ]; then
        awk -F '\t' -v cut=$((now - 172800)) '$3 + 0 >= cut' "$cache" > "$work/cache" && cat "$work/cache" > "$cache"
    fi
    if [ -s "$salecache" ]; then
        awk -F '\t' -v cut=$((now - 172800)) '$3 + 0 >= cut' "$salecache" > "$work/salecache" && cat "$work/salecache" > "$salecache"
    fi
    TTC_UPLOAD_COUNT="$count"; TTC_SALE_COUNT="$sales"
    while IFS= read -r line; do write_ttc_log "INFO" "$line"; done < <(ttc_upload_summary "$region" "$work/parsed" "$now")
    rm -rf "$work"
    return "$ok"
}

ttc_nothing_new_reason() {
    local newest="${TTC_UPLOAD_NEWEST:-0}" now
    now="$(date +%s)"
    if [ "$newest" -le 0 ] && [ "${TTC_UPLOAD_OTHER_NEWEST:-0}" -gt 0 ]; then
        printf 'TamrielTradeCentre.lua has listings for the other server only'
    elif [ "$newest" -le 0 ]; then
        printf 'no listings in TamrielTradeCentre.lua yet'
    elif [ $((now - newest)) -gt 21600 ]; then
        printf 'newest scan saved is %s, TTC takes the last 6 hours' "$(ttc_clock "$newest")"
    else
        printf 'every listing up to %s was already uploaded' "$(ttc_clock "$newest")"
    fi
}

ttc_clock() {
    local z off
    z="$(date +%z)"
    off=$(( (10#${z:1:2} * 3600 + 10#${z:3:2} * 60) ))
    [ "${z:0:1}" = "-" ] && off=$((-off))
    printf '%02d:%02d' $(( (($1 + off) / 3600) % 24 )) $(( (($1 + off) / 60) % 60 ))
}

ttc_regions() {
    case "$AUTO_SRV" in
        1) printf 'NA' ;;
        2) printf 'EU' ;;
        3) printf 'NA EU' ;;
        *) if [ "${TTC_DOMAIN%%.*}" = "eu" ]; then printf 'EU'; else printf 'NA'; fi ;;
    esac
}

ttc_status_reset() { TTC_UP_NA=""; TTC_UP_EU=""; TTC_DL_NA=""; TTC_DL_EU=""; }

ttc_mark() {
    local r
    for r in $2; do
        case "$1$r" in
            upNA) TTC_UP_NA="$3" ;;
            upEU) TTC_UP_EU="$3" ;;
            dlNA) TTC_DL_NA="$3" ;;
            dlEU) TTC_DL_EU="$3" ;;
        esac
    done
}

ttc_ver_disp() { if [ "${1:-0}" = "0" ]; then printf 'None'; else printf '%s' "$1"; fi; }

ttc_region_state() {
    local up="${TTC_UP_NA:-}" dl="${TTC_DL_NA:-}"
    TTC_ST_S="${TTC_SRV_VER_NA:-0}"
    if [ "$1" = "EU" ]; then up="${TTC_UP_EU:-}"; dl="${TTC_DL_EU:-}"; TTC_ST_S="${TTC_SRV_VER_EU:-0}"; fi
    case "$up" in
        Skipped) TTC_ST_UP="Skipped" ;;
        Local) TTC_ST_UP="Extracted (No Upload)" ;;
        Uploaded) TTC_ST_UP="Data Uploaded" ;;
        Failed) TTC_ST_UP="Upload Failed" ;;
        NoNew) TTC_ST_UP="No New Data" ;;
        *) TTC_ST_UP="" ;;
    esac
    case "$dl" in
        Cooldown) TTC_ST_DL="Download Cooldown" ;;
        Failed) TTC_ST_DL="Download Error" ;;
        RateLimit) TTC_ST_DL="TTC Rate Limit" ;;
        *) TTC_ST_DL="" ;;
    esac
    TTC_ST_L="$(ttc_price_table_version "${ADDON_DIR:-}/TamrielTradeCentre/PriceTable$1.lua")"
    if [ "$TTC_ST_S" -gt "$TTC_ST_L" ] 2>/dev/null; then TTC_ST_VER="Out-of-date"
    elif [ "$TTC_ST_L" = "0" ]; then TTC_ST_VER=""
    elif [ "$dl" = "Updated" ]; then TTC_ST_VER="Updated"
    elif [ "$TTC_ST_S" -gt 0 ] 2>/dev/null; then TTC_ST_VER="Up-to-date"
    else TTC_ST_VER=""; fi
}

ttc_region_status() {
    local ver
    ttc_region_state "$1"
    if [ "$TTC_ST_UP" = "Skipped" ]; then printf 'Skipped'; return; fi
    case "$TTC_ST_VER" in
        Out-of-date) ver="Version $(ttc_ver_disp "$TTC_ST_L") [Server Version $TTC_ST_S] (Out-of-date)" ;;
        "") ver="Local Version $(ttc_ver_disp "$TTC_ST_L")" ;;
        *) ver="Local Version $TTC_ST_L ($TTC_ST_VER)" ;;
    esac
    printf '%s' "${TTC_ST_UP:+$TTC_ST_UP, }${TTC_ST_DL:+$TTC_ST_DL, }$ver"
}

ttc_status_text() {
    local r out=""
    for r in $(ttc_regions); do
        out="${out:+$out\n}TTC $r: $(ttc_region_status "$r")"
    done
    printf '%s' "$out"
}

ttc_status_lines() {
    local r line w ver
    for r in $(ttc_regions); do
        ttc_region_state "$r"
        line=""
        for w in "$TTC_ST_UP" "$TTC_ST_DL"; do
            [ -n "$w" ] && line="${line:+$line\e[0m, }$(status_color "$w")$w"
        done
        if [ "$TTC_ST_UP" != "Skipped" ]; then
            case "$TTC_ST_VER" in
                Out-of-date) ver="Version \e[31m$(ttc_ver_disp "$TTC_ST_L")\e[0m [Server Version \e[92m$TTC_ST_S\e[0m] \e[31m(Out-of-date)" ;;
                "") if [ "$TTC_ST_L" = "0" ]; then ver="\e[31mLocal Version None"; else ver="\e[92mLocal Version $TTC_ST_L"; fi ;;
                *) ver="\e[92mLocal Version $TTC_ST_L ($TTC_ST_VER)" ;;
            esac
            line="${line:+$line\e[0m, }$ver"
        fi
        ui_echo " TTC $r: $line\e[0m \e[90m($(status_clock))\e[0m"
    done
    ui_echo ""
}

ttc_local_stage() {
    ui_echo "\e[1m\e[97m [1/4] Uploading your Local TTC Data \e[0m"
    TTC_CHANGED=true
    TTC_SAVE_TRIED="$(ttc_save_mtime "$SAVED_VAR_DIR/TamrielTradeCentre.lua")"

    if [ -f "$SAVED_VAR_DIR/TamrielTradeCentre.lua" ] && [ -f "$SNAP_DIR/lttc_ttc_snapshot.lua" ]; then
        if [ ! "$SAVED_VAR_DIR/TamrielTradeCentre.lua" -nt "$SNAP_DIR/lttc_ttc_snapshot.lua" ]; then
            TTC_CHANGED=false
        fi
    fi

    if [ -f "$SAVED_VAR_DIR/TamrielTradeCentre.lua" ]; then
        if [ "$TTC_CHANGED" = false ]; then
            ui_echo " \e[90mNo TTC local changes detected. \e[35mSkipping upload.\e[0m\n"
        else
            TTC_EXTRACTED=false
            RAW_DATA=""
            if [ "$ENABLE_DISPLAY" = true ] && [ "$SILENT" = false ]; then
                TTC_EXTRACTED=true
                start_spinner "Parsing TamrielTradeCentre.lua..."
                echo -e "\n\e[0;35m--- TTC Extracted Data ---\e[0m" >> "$TEMP_SCAN_FILE"

                ttc_extract "$SAVED_VAR_DIR/TamrielTradeCentre.lua" "$TTC_LAST_SALE" "$CURRENT_TIME" > "$TEMP_DIR_ROOT/lttc_ttc_tmp.out" 2>> "$LOG_FILE" &

                AWK_PID=$!
                wait $AWK_PID
                stop_spinner 0 "Extraction complete"

                AWK_OUT=$(< "$TEMP_DIR_ROOT/lttc_ttc_tmp.out")
                rm -f "$TEMP_DIR_ROOT/lttc_ttc_tmp.out"

                NEXT_TIME=$(echo "$AWK_OUT" | grep "^MAX_TIME:" | cut -d':' -f2)
                RAW_DATA=$(echo "$AWK_OUT" | grep -vE "^(MAX_TIME:|DB_UPDATE\||DB_GUILD\||DB_KIOSK\||HISTORY\|)")
                DB_OUTPUT=$(echo "$AWK_OUT" | grep -E "^(DB_UPDATE\||DB_GUILD\||DB_KIOSK\|)")
                HISTORY_OUTPUT=$(echo "$AWK_OUT" | grep "^HISTORY|")

                if [ -n "$RAW_DATA" ]; then
                    FOUND_NEW_DATA=true
                    printf '%s\n' "$RAW_DATA" | log_scan_items "TTC"
                    echo "$RAW_DATA" | while IFS='|' read -r ts output_str; do
                        if [ "$ts" = "0" ]; then
                            raw_line=" [\e[90mListing\e[0m]$output_str"
                        else
                            raw_line=" [TS:$ts]$output_str"
                        fi
                        ui_echo "$raw_line"
                        echo -e "$(keep_link_ends "$raw_line")" >> "$TEMP_SCAN_FILE"
                    done
                else
                    ui_echo " \e[90mNo new TTC items found.\e[0m"
                fi

                if [ -n "$HISTORY_OUTPUT" ]; then
                    history_merge_report "$DB_DIR/LTTC_History.db" "$HISTORY_OUTPUT"
                fi

                merge_db_updates "$DB_OUTPUT"

                if [ -n "$NEXT_TIME" ] && [ "$NEXT_TIME" != "$TTC_LAST_SALE" ]; then
                    TTC_LAST_SALE="$NEXT_TIME"
                    CONFIG_CHANGED=true
                fi
            else
                ui_echo " \e[90mExtraction disabled by user. Proceeding instantly...\e[0m"
            fi

            if [ "$ENABLE_LOCAL_MODE" = true ]; then
                ui_echo "\n \e[90m[Local Mode] Skipping TTC Upload.\e[0m\n"
                ttc_mark up "$(ttc_regions)" Local
                cp -f "$SAVED_VAR_DIR/TamrielTradeCentre.lua" "$SNAP_DIR/lttc_ttc_snapshot.lua" 2>/dev/null
            else
                upload_domains="$TTC_DOMAIN"
                [ "$AUTO_SRV" = "3" ] && upload_domains="us.tamrieltradecentre.com eu.tamrieltradecentre.com"
                upload_ok=true
                ui_echo " \e[90mUpload method: $(ttc_method_name) (if it fails, $(ttc_method_name "$(ttc_method_other)") runs)\e[0m"
                for up_domain in $upload_domains; do
                    up_region="NA"; [ "${up_domain%%.*}" = "eu" ] && up_region="EU"
                    start_spinner "Uploading to TTC $up_region (https://$up_domain)..."
                    if ttc_upload "$up_domain" "$up_region" "$SAVED_VAR_DIR/TamrielTradeCentre.lua"; then
                        if [ "$TTC_UPLOAD_COUNT" -gt 0 ] || [ "$TTC_SALE_COUNT" -gt 0 ]; then
                            ttc_mark up "$up_region" Uploaded
                            stop_spinner 0 "Upload finished ($up_region, $TTC_UPLOAD_COUNT listings, $TTC_SALE_COUNT sales)"
                            if [ -n "${TTC_SENT_UI:-}" ]; then
                                ui_echo "$(sent_lines_format "$TTC_SENT_UI" "$(date +%s)")"
                                live_sent_add "$TTC_SENT_UI"
                            fi
                        else
                            ttc_mark up "$up_region" NoNew
                            stop_spinner 0 "Nothing new for $up_region ($(ttc_nothing_new_reason))"
                        fi
                        [ -n "${TTC_UPLOAD_FALLBACK:-}" ] && ui_echo " \e[33m[!] $TTC_UPLOAD_FALLBACK.\e[0m"
                    else
                        upload_ok=false
                        ttc_mark up "$up_region" Failed
                        stop_spinner 1 "Upload failed ($up_region): $(ttc_upload_error_text)"
                        [ -n "${TTC_UPLOAD_FALLBACK:-}" ] && ui_echo " \e[33m[!] $TTC_UPLOAD_FALLBACK.\e[0m"
                    fi
                done
                if [ "$upload_ok" = true ]; then
                    cp -f "$SAVED_VAR_DIR/TamrielTradeCentre.lua" "$SNAP_DIR/lttc_ttc_snapshot.lua" 2>/dev/null
                fi
            fi
        fi
    else
        ui_echo " \e[33m[-] No TamrielTradeCentre.lua found. \e[35mSkipping.\e[0m\n"
    fi
}

ttc_upload_now() {
    mkdir -p "$TEMP_DIR_ROOT" "$SNAP_DIR" 2>/dev/null
    CURRENT_TIME=$(date +%s)
    TEMP_SCAN_FILE="$TEMP_DIR_ROOT/LTTC_TempScan.log"
    CONFIG_CHANGED=false
    ttc_status_reset
    ttc_local_stage
    ttc_status_lines
    [ "$CONFIG_CHANGED" = true ] && write_lttc_config
    rm -f "$TEMP_SCAN_FILE" 2>/dev/null
    if [ -n "$TTC_UP_NA$TTC_UP_EU" ] && [ "$ENABLE_NOTIFS" = true ]; then
        push_sys_notif "$(ttc_status_text)"
    fi
}

ttc_game_closed_upload() {
    [ "$HAS_TTC" = "true" ] || return 0
    [ -f "$SAVED_VAR_DIR/TamrielTradeCentre.lua" ] || return 0
    [ -f "$SNAP_DIR/lttc_ttc_snapshot.lua" ] && [ ! "$SAVED_VAR_DIR/TamrielTradeCentre.lua" -nt "$SNAP_DIR/lttc_ttc_snapshot.lua" ] && return 0
    ui_echo "\n\n \e[33mGame closed. Uploading the TTC listings and sales ESO saved on exit...\e[0m"
    write_ttc_log "INFO" "Game closed with unsent TTC data; running the TTC upload before exit."
    sleep "${TTC_EXIT_SETTLE:-3}"
    ttc_upload_now
}

ttc_save_mtime() { stat -c %Y "$1" 2>/dev/null || stat -f %m "$1" 2>/dev/null; }

ttc_saved_upload() {
    local sv="$SAVED_VAR_DIR/TamrielTradeCentre.lua" m
    [ "$HAS_TTC" = "true" ] && [ -f "$sv" ] || return 1
    [ -f "$SNAP_DIR/lttc_ttc_snapshot.lua" ] && [ ! "$sv" -nt "$SNAP_DIR/lttc_ttc_snapshot.lua" ] && return 1
    m="$(ttc_save_mtime "$sv")"
    [ -n "$m" ] && [ "$m" != "${TTC_SAVE_TRIED:-}" ] || return 1
    [ $(( $(date +%s) - m )) -ge "${TTC_SAVE_SETTLE:-3}" ] || return 1
    TTC_SAVE_TRIED="$m"
    ui_echo "\n\n \e[33mESO saved TamrielTradeCentre.lua. Uploading the new TTC listings and sales now...\e[0m"
    write_ttc_log "INFO" "TamrielTradeCentre.lua was saved during the countdown (/reloadui, logout or character switch); running the TTC upload now."
    ttc_upload_now
    return 0
}
