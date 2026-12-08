#!/bin/bash
set -u
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 1
FIX="tests/fixtures"
PWSH="${PWSH:-$(command -v pwsh || true)}"
MAC_BASH="${MAC_BASH:-bash}"
WORK="$(mktemp -d)"
export LTTC_FIREFOX_FEED="file://$WORK/no-feed" LTTC_CHROME_FEED="file://$WORK/no-feed" LTTC_EDGE_FEED="file://$WORK/no-feed" BROWSER_FILE="$WORK/lttc_browsers.txt"
MOCK_PID=""
EH_MOCK_PID=""
GH_MOCK_PID=""
trap '[ -n "$MOCK_PID" ] && kill "$MOCK_PID" 2>/dev/null; [ -n "$EH_MOCK_PID" ] && kill "$EH_MOCK_PID" 2>/dev/null; [ -n "$GH_MOCK_PID" ] && kill "$GH_MOCK_PID" 2>/dev/null; rm -rf "$WORK"' EXIT
pass=0; fail=0; skip=0

ok() { pass=$((pass + 1)); echo "  ok    $1"; }
bad() { fail=$((fail + 1)); echo "  FAIL  $1"; }

mkdir -p "$WORK/bin"
if ! command -v md5 >/dev/null 2>&1; then
    printf '#!/bin/sh\n[ "$1" = "-q" ] && shift\nmd5sum "$@" | cut -d" " -f1\n' > "$WORK/bin/md5"
    chmod +x "$WORK/bin/md5"
fi
MAC_PATH="${MAC_PATH:+$MAC_PATH:}$WORK/bin"
if ! command -v curl.exe >/dev/null 2>&1; then
    printf '#!/bin/sh\nexec curl "$@"\n' > "$WORK/bin/curl.exe"
    chmod +x "$WORK/bin/curl.exe"
fi

run_linux() { bash tests/lib/linux.sh "$@"; }
run_macos() { PATH="$MAC_PATH:$PATH" LTTC_PLATFORM=macos "$MAC_BASH" tests/lib/linux.sh "$@"; }
run_windows() { PATH="$WORK/bin:$PATH" "$PWSH" -NoProfile -File tests/lib/windows.ps1 "$@"; }

norm() { sed -E 's/\x1b\[90m([0-9]+[smhd] ago|Active)\x1b\[0m/\x1b[90mT\x1b[0m/g' "$1"; }

compare() {
    local name="$1" other="$2" label="$3"
    if cmp -s <(norm "$WORK/lin") <(norm "$WORK/$other"); then return 0; fi
    bad "$name ($label differs from Linux)"
    diff <(norm "$WORK/lin" | cat -v) <(norm "$WORK/$other" | cat -v) | head -n 10
    head -n 5 "$WORK/$other.err"
    return 1
}

same() {
    local name="$1"; shift
    local db="$WORK/db" good=true
    cp "$FIX/LTTC_Database.db" "$db"; run_linux "$db" "$@" > "$WORK/lin" 2> "$WORK/lin.err"
    if [ ! -s "$WORK/lin" ] && [ "${ALLOW_EMPTY:-}" != 1 ]; then bad "$name: Linux printed nothing"; cat "$WORK/lin.err"; return; fi
    cp "$FIX/LTTC_Database.db" "$db"; run_macos "$db" "$@" > "$WORK/mac" 2> "$WORK/mac.err"
    compare "$name" mac macOS || good=false
    if [ -n "$PWSH" ]; then
        cp "$FIX/LTTC_Database.db" "$db"; run_windows "$db" "$@" > "$WORK/win" 2> "$WORK/win.err"
        compare "$name" win Windows || good=false
    else
        skip=$((skip + 1))
    fi
    [ "$good" = true ] && ok "$name ($(wc -l < "$WORK/lin" | tr -d ' ') lines)"
}

same_nix() {
    local name="$1"; shift
    local db="$WORK/db" good=true
    cp "$FIX/LTTC_Database.db" "$db"; run_linux "$db" "$@" > "$WORK/lin" 2> "$WORK/lin.err"
    if [ ! -s "$WORK/lin" ] && [ "${ALLOW_EMPTY:-}" != 1 ]; then bad "$name: Linux printed nothing"; cat "$WORK/lin.err"; return; fi
    cp "$FIX/LTTC_Database.db" "$db"; run_macos "$db" "$@" > "$WORK/mac" 2> "$WORK/mac.err"
    compare "$name" mac macOS || good=false
    [ "$good" = true ] && ok "$name ($(wc -l < "$WORK/lin" | tr -d ' ') lines, Linux/macOS only)"
}

expect() {
    local name="$1" file="$2" want="$3"
    if grep -qF -- "$want" "$file"; then ok "$name"; else bad "$name (missing: $want)"; head -n 5 "$file"; fi
}

script_name() {
    case "$1" in
        linux) echo Linux_Tamriel_Trade_Center.sh ;;
        macos) echo macOS_Tamriel_Trade_Center.sh ;;
        windows) echo Windows_Tamriel_Trade_Center.bat ;;
    esac
}

expect_text() {
    local name="$1" file="$2" want="$3"
    if python3 -I -c 'import sys; sys.exit(0 if sys.argv[2].encode() in open(sys.argv[1], "rb").read() else 1)' "$file" "$want"; then ok "$name"; else bad "$name (missing text)"; head -n 5 "$file"; fi
}
platforms() { echo linux macos; [ -n "$PWSH" ] && echo windows; }

echo "build"
if bash scripts/build.sh --check > "$WORK/build" 2>&1; then ok "dist/ matches src/ and VERSION"; else bad "build check"; cat "$WORK/build"; fi
for f in dist/Linux_Tamriel_Trade_Center.sh dist/macOS_Tamriel_Trade_Center.sh; do
    if bash -n "$f"; then ok "$(basename "$f") parses"; else bad "$(basename "$f") parses"; fi
done
if "$MAC_BASH" -n dist/macOS_Tamriel_Trade_Center.sh; then ok "macOS script parses under $("$MAC_BASH" -c 'echo bash $BASH_VERSION')"; else bad "macOS script under $MAC_BASH"; fi
if grep -q ',,}\|\^\^}\|declare -A\|mapfile\|readarray' dist/macOS_Tamriel_Trade_Center.sh; then bad "macOS script uses bash 4 syntax"; else ok "macOS script avoids bash 4 syntax"; fi
if grep -q 'OS_TYPE" = "Darwin"\|osascript' dist/Linux_Tamriel_Trade_Center.sh; then bad "Linux script still carries macOS code"; else ok "Linux script is Linux-only"; fi
if grep -q 'notify-send\|xdg-\|flock\|md5sum\|date -d\|sed -i -e' dist/macOS_Tamriel_Trade_Center.sh; then bad "macOS script uses GNU/Linux-only tools"; else ok "macOS script avoids GNU/Linux-only tools"; fi
split_now=$(for f in $(cd src/linux && find . -name '*.sh'); do cmp -s "src/linux/$f" "src/macos/$f" || echo "${f#./}"; done | LC_ALL=C sort | tr '\n' ' ')
split_want="features/addons/install.sh features/cycle/cleanup.sh features/database/browser.sh features/setup/startup.sh features/setup/wizard.sh lib/esoui.sh lib/game_detect.sh lib/instance_lock.sh lib/output.sh lib/paths.sh lib/system.sh main.sh "
if [ "$split_now" = "$split_want" ]; then ok "Linux and macOS differ only in platform files"; else bad "Linux/macOS split changed: $split_now"; fi
if [ -n "$PWSH" ]; then
    if "$PWSH" -NoProfile -Command '$t=$null;$e=$null; $c=(Get-Content -Raw dist/Windows_Tamriel_Trade_Center.bat) -replace "(?sm)^.*?\n==POWERSHELL_START==\r?\n",""; [void][System.Management.Automation.Language.Parser]::ParseInput($c,[ref]$t,[ref]$e); if ($e) { $e | % { "$($_.Extent.StartLineNumber): $($_.Message)" }; exit 1 }'; then
        ok "Windows script parses"
    else bad "Windows script parses"; fi
fi
if grep -q $'\r$' dist/Windows_Tamriel_Trade_Center.bat && ! grep -q $'\r' dist/Linux_Tamriel_Trade_Center.sh dist/macOS_Tamriel_Trade_Center.sh; then ok "line endings (bat CRLF, sh LF)"; else bad "line endings"; fi

echo "extraction"
same "TTC, full"           ttc    "$FIX/TamrielTradeCentre.lua" 0 1759300000
same "TTC, since last"     ttc    "$FIX/TamrielTradeCentre.lua" 1759150000 1759300000
cat > "$WORK/qual.lua" <<'QUAL'
TamrielTradeCentreVars =
{
    ["Default"] = 
    {
        ["@ExampleUser"] = 
        {
            ["$AccountWide"] = 
            {
                ["NAData"] = 
                {
                    ["AutoRecordEntries"] = 
                    {
                        ["Guilds"] = 
                        {
                            ["Example Traders Guild"] = 
                            {
                                ["Entries"] = 
                                {
                                    [0] = 
                                    {
                                        ["TotalPrice"] = 30286,
                                        ["QualityID"] = 3,
                                        ["ItemLink"] = "|H0:item:119563:5:1:0:0:0:62:188:4:678:26:11:0:0:0:0:0:0:0:0:528000|h|h",
                                        ["MasterWritInfo"] = 
                                        {
                                            ["RequiredQualityID"] = 4,
                                        },
                                        ["Name"] = "Master Blacksmithing Writ",
                                        ["Amount"] = 1,
                                    },
                                },
                            },
                        },
                    },
                },
            },
        },
    },
}
QUAL
printf '#DATABASE VERSION: 1.0.0\n119563|5|5|1|Legendary (Gold) 5|Master Blacksmithing Writ|Materials/Misc\n' > "$WORK/qualdb"
bash tests/lib/linux.sh "$WORK/qualdb" ttc "$WORK/qual.lua" 0 1759300000 > "$WORK/qual" 2>&1
if grep -q $'\033\[35mMaster Blacksmithing Writ' "$WORK/qual" && grep -q 'DB_UPDATE|119563|4|' "$WORK/qual"; then
    ok "TTC colors come from the game's QualityID (purple master writ), fixing a wrong cached gold"
else bad "TTC QualityID color"; cat "$WORK/qual"; fi
same "TTC QualityID, every platform" ttc "$WORK/qual.lua" 0 1759300000
same "TTC upload, NA"      ttcupload "$FIX/TamrielTradeCentre_upload.lua" NA 1759300000 ""
same "TTC upload, EU"      ttcupload "$FIX/TamrielTradeCentre_upload.lua" EU 1759300000 ""
same "TTC upload, with an upload cache" ttcupload "$FIX/TamrielTradeCentre_upload.lua" NA 1759300000 "$FIX/ttc_uploaded_cache.txt"
bash tests/lib/linux.sh "$FIX/LTTC_Database.db" ttcupload "$FIX/TamrielTradeCentre_upload.lua" NA 1759300000 "$FIX/ttc_uploaded_cache.txt" > "$WORK/upc"
if [ "$(grep -c '^E' "$WORK/upc")" = 2 ] && ! grep -q '"UID":900000000000000001' "$WORK/upc"; then ok "TTC upload skips listings already in the upload cache, resends a UID seen again later"; else bad "TTC upload cache"; cat "$WORK/upc"; fi
expect "TTC upload reports the newest listing in the file" "$WORK/upc" "N	1759295500"
printf '[{"DiscoverUnixTime":1759290000,"ExpireUnixTime":1759900000,"GuildID":9,"PlayerID":"@a","TradeAsset":{"Amount":1,"Item":{"ID":5,"ItemLink":null,"LevelTotal":1,"MasterWritInfo":{"NumVoucher":3,"RequiredItemID":4},"QualityID":1,"UID":77},"TotalPrice":9}},{"DiscoverUnixTime":1759291000,"ExpireUnixTime":1759900000,"GuildID":9,"PlayerID":"@b","TradeAsset":{"Amount":1,"Item":{"ID":6,"ItemLink":null,"LevelTotal":1,"QualityID":1,"UID":78},"TotalPrice":9}}]' > "$WORK/batch"
bash -c 'source src/linux/features/ttc/upload.sh; ttc_upload_remember "$1" 1759299999' _ "$WORK/batch" > "$WORK/remember"
if [ "$(cat "$WORK/remember")" = "$(printf '77\t1759290000\t1759299999\n78\t1759291000\t1759299999')" ]; then ok "TTC upload remembers every accepted listing (uid, seen, uploaded)"; else bad "TTC upload remember"; cat "$WORK/remember"; fi
bash tests/lib/linux.sh "$FIX/LTTC_Database.db" ttcupload "$FIX/TamrielTradeCentre_upload.lua" NA 1759300000 "" > "$WORK/up"
expect "TTC upload sorts potion effects"   "$WORK/up" '"PotionEffectIDs":[3,9]'
expect "TTC upload keeps master writ info" "$WORK/up" '"MasterWritInfo":{"NumVoucher":7,"RequiredItemID":44,"RequiredPotionEffectIDs":[5,20]}'
expect "TTC listings use Client.exe's JSON (members in order, empty optional fields left out)" "$WORK/up" '{"DiscoverUnixTime":1759295500,"ExpireUnixTime":1759800000,"GuildID":@@,"GuildKioskLocationID":34,"PlayerID":"@Seller","TradeAsset":{"Amount":20,"Item":{"ID":200,"ItemLink":null,"LevelTotal":0,"PotionEffectIDs":[3,9],"QualityID":0,"UID":900000000000000002},"TotalPrice":800}}'
expect "  -> guild IDs are looked up for every guild Client.exe asks about" "$WORK/up" 'G	No Kiosk Guild'
expect "  -> a guild without a trader still gets its kiosk checked" "$WORK/up" 'K	No Kiosk Guild		'
expect "TTC upload keeps the newest copy"  "$WORK/up" '"TotalPrice":800'
expect "TTC upload sends unknown items as links" "$WORK/up" 'L	|H0:item:999999'
expect "TTC upload confirms kiosks"        "$WORK/up" 'K	Seen Guild	34	1759295000'
if [ "$(grep -c '^E' "$WORK/up")" = 3 ]; then ok "TTC upload drops old, expired, no-kiosk, UID 0 and old-client entries"; else bad "TTC upload entry count ($(grep -c '^E' "$WORK/up"))"; cat "$WORK/up"; fi
if [ "$(grep -c '^S' "$WORK/up")" = 2 ]; then ok "TTC sales: 2 of 8 pass Client.exe's rules (24 hours, a trader, item ID, UID, account version 10)"; else bad "TTC sales count ($(grep -c '^S' "$WORK/up"))"; grep '^[ST]' "$WORK/up"; fi
expect "TTC sales use Client.exe's JSON (members in order, sorted effects, master writ)" "$WORK/up" '{"GuildID":@@,"GuildKioskLocationID":34,"PlayerID":"@Seller","SaleUnixTime":1759299000,"TradeAsset":{"Amount":1,"Item":{"Category2IDOverWrite":3,"ID":202,"ItemLink":"|H0:item:202:1:1:0:0:0:0:0:0:0:0:0:0:0:0:0:0:0:0:0:0|h|h","LevelTotal":160,"MasterWritInfo":{"NumVoucher":9,"RequiredItemID":55,"RequiredPotionEffectIDs":[2,8]},"PotionEffectIDs":[4,30],"QualityID":4,"TraitID":12,"UID":800000000000000004},"TotalPrice":120000}}'
expect "  -> a plain sale leaves out empty optional fields like Client.exe" "$WORK/up" '"Item":{"ID":200,"ItemLink":"|H0:item:200:'
for r in "old	1" "future	1" "noid	1" "notrader	1" "version	1" "dupe	1" "total	8" "ready	2" "newest	1759299000"; do
    expect "  -> sale count: $(printf '%s' "$r" | tr '\t' ' ')" "$WORK/up" "T	sale	$r"
done
printf '800000000000000001\t1759290000\t1759295000\n' > "$WORK/salecache"
same "TTC upload, with a sales cache" ttcupload "$FIX/TamrielTradeCentre_upload.lua" NA 1759300000 "" "$WORK/salecache"
if [ "$(grep -c '^S' "$WORK/lin")" = 1 ] && ! grep -q '"UID":800000000000000001' "$WORK/lin"; then ok "  -> a sale sent in an earlier run is not sent again"; else bad "TTC sales cache"; grep '^[ST]' "$WORK/lin"; fi
expect "  -> both copies of that sale count as already sent" "$WORK/lin" "T	sale	sent	2"
printf '900000000000000001\t1759290000\t1759213000\n' > "$WORK/stalecache"
same "TTC upload, a listing TTC accepted over 24 hours ago" ttcupload "$FIX/TamrielTradeCentre_upload.lua" NA 1759300000 "$WORK/stalecache"
if [ "$(grep -c '^E' "$WORK/lin")" = 3 ]; then ok "  -> the cache stops blocking it after 24 hours"; else bad "TTC stale listing cache ($(grep -c '^E' "$WORK/lin"))"; grep '^[ET]' "$WORK/lin"; fi
printf '900000000000000002\t1759295500\t1759299000\n' > "$WORK/newestcache"
same "TTC upload, the newest copy of a listing was sent last run" ttcupload "$FIX/TamrielTradeCentre_upload.lua" NA 1759300000 "$WORK/newestcache"
if ! grep -q '"UID":900000000000000002' "$WORK/lin" && grep -q "$(printf 'T\tseen\tsent\t2')" "$WORK/lin"; then ok "  -> its older copy is not sent on the next run"; else bad "TTC older copy of a sent listing"; grep '^[ET]' "$WORK/lin"; fi
printf '800000000000000001\t1759290000\t1759213000\n' > "$WORK/stalesales"
same "TTC upload, a sale TTC accepted over 24 hours ago" ttcupload "$FIX/TamrielTradeCentre_upload.lua" NA 1759300000 "" "$WORK/stalesales"
if [ "$(grep -c '^S' "$WORK/lin")" = 2 ]; then ok "  -> the sales cache stops blocking it after 24 hours"; else bad "TTC stale sales cache ($(grep -c '^S' "$WORK/lin"))"; grep '^[ST]' "$WORK/lin"; fi
same "TTC upload, WebClient (Listings) shape" ttcuploadweb "$FIX/TamrielTradeCentre_upload.lua" NA 1759300000 ""
expect "  -> listings use the web client's JSON (its member order, UID as text, no ItemLink)" "$WORK/lin" '{"TradeAsset":{"Amount":20,"TotalPrice":800,"Item":{"ID":200,"UID":"900000000000000002","PotionEffectIDs":[3,9],"MasterWritInfo":null}},"PlayerID":"@Seller","GuildID":@@,"GuildKioskLocationID":34,"DiscoverUnixTime":1759295500,"ExpireUnixTime":1759800000}'
expect "  -> master writs keep the web client's member order" "$WORK/lin" '"MasterWritInfo":{"RequiredItemID":44,"RequiredPotionEffectIDs":[5,20],"NumVoucher":7}'
expect "  -> the log keeps the item link for names" "$WORK/lin" '"ItemLink":"|H0:item:1:5:1:'
if grep -q '^S' "$WORK/lin" || grep -q "$(printf 'T\tsale')" "$WORK/lin"; then bad "  -> no sales"; else ok "  -> no sales, the web client never sends them"; fi
if [ "$(grep -c '^E' "$WORK/lin")" = 3 ]; then ok "  -> the same 3 listings as Client.exe"; else bad "  -> WebClient listing count ($(grep -c '^E' "$WORK/lin"))"; fi
same "TTC upload, WebClient (Listings) shape, EU" ttcuploadweb "$FIX/TamrielTradeCentre_upload.lua" EU 1759300000 ""
expect "  -> your own listings in a guild without a trader are skipped, like Client.exe" "$WORK/lin" "T	own	notrader	1"
if grep -q '^E' "$WORK/lin"; then bad "  -> nothing is sent for that guild"; else ok "  -> nothing is sent for that guild"; fi
printf 'Seen Guild\t7\n' > "$WORK/webmap"
printf 'E\tSeen Guild\t{"TradeAsset":{"Amount":2,"TotalPrice":9,"Item":{"ID":5}},"PlayerID":"@b","GuildID":@@}\nE\tSeen Guild\t{"TradeAsset":{"Amount":1,"TotalPrice":9,"Item":{"ID":5}},"PlayerID":"@B","GuildID":@@}\nE\tSeen Guild\t{"TradeAsset":{"Amount":1,"TotalPrice":9,"Item":{"ID":4}},"PlayerID":"@a","GuildID":@@}\n' > "$WORK/webparsed"
rm -rf "$WORK/webbatch"; mkdir -p "$WORK/webbatch"
bash -c 'source src/linux/features/ttc/upload.sh; ttc_make_batches "$1" E batch "$2" "$3" 1' _ "$WORK/webbatch" "$WORK/webmap" "$WORK/webparsed"
if [ "$(grep -o '"PlayerID":"[^"]*"' "$WORK/webbatch/batch1" | tr '\n' ' ')" = '"PlayerID":"@a" "PlayerID":"@b" "PlayerID":"@B" ' ]; then ok "  -> each batch is sorted like the web client (player, then item ID, amount, price)"; else bad "  -> WebClient batch order"; cat "$WORK/webbatch/batch1"; fi
printf '[{"GuildID":7,"GuildKioskLocationID":34,"PlayerID":"@a","SaleUnixTime":1759290000,"TradeAsset":{"Amount":1,"Item":{"ID":5,"MasterWritInfo":{"RequiredItemID":4},"UID":77},"TotalPrice":9}},{"GuildID":7,"GuildKioskLocationID":34,"PlayerID":"@b","SaleUnixTime":1759291000,"TradeAsset":{"Amount":1,"Item":{"ID":6,"MasterWritInfo":null,"UID":78},"TotalPrice":9}}]' > "$WORK/salebatch"
bash -c 'source src/linux/features/ttc/upload.sh; ttc_sale_remember "$1" 1759299999' _ "$WORK/salebatch" > "$WORK/saleremember"
if [ "$(cat "$WORK/saleremember")" = "$(printf '77\t1759290000\t1759299999\n78\t1759291000\t1759299999')" ]; then ok "TTC sales remember every accepted sale (uid, sale time, uploaded)"; else bad "TTC sale remember"; cat "$WORK/saleremember"; fi
TZ=UTC same "TTC upload log lines" ttcsummary "$FIX/TamrielTradeCentre_upload.lua" NA 1759300000 "$FIX/ttc_uploaded_cache.txt" "$WORK/salecache"
expect "  -> what the file holds" "$WORK/lin" "TTC NA: TamrielTradeCentre.lua holds 8 listings seen at traders, 2 of your own listings and 8 guild sales."
expect "  -> listings: sent, skipped and why, newest scan" "$WORK/lin" "TTC NA listings: 3 sent in 1 batch (HTTP 200). Skipped: 1 already sent to TTC in the last 24 hours, 1 older than 6 hours, "
expect "  -> listings: newest scan time and age" "$WORK/lin" "Newest scan: 05:11 (1h 15m ago)."
expect "  -> listings: the Client.exe version and its source" "$WORK/lin" "Sent as Client.exe 4.27.9595.38660 (from the installed Client.exe, the same version TTC's server asks for)."
expect "  -> sales: refused batch" "$WORK/lin" "TTC NA sales: 1 sent; TTC refused 1 of 2 batches (TTC answered HTTP 400). Skipped: 2 already sent to TTC in the last 24 hours, 1 older than 24 hours, "
expect "  -> sales: newest sale time and age" "$WORK/lin" "Newest sale: 06:10 (16m ago)."
expect "  -> guild lookups" "$WORK/lin" "TTC NA guild IDs: 2 looked up, 1 failed (TTC answered HTTP 500)."
TZ=UTC same "TTC upload log lines, no upload caches" ttcsummary "$FIX/TamrielTradeCentre_upload.lua" NA 1759300000 "" ""
expect "  -> a sale seen twice is named as a sale" "$WORK/lin" "1 recorded twice (sent once)."
TZ=UTC same "TTC upload log lines, an EU file with no sales" ttcsummary "$FIX/TamrielTradeCentre_upload.lua" EU 1759300000 "" ""
expect "  -> no sales says where they come from" "$WORK/lin" "TTC EU sales: none in TamrielTradeCentre.lua (TTC records them only with its guild sales setting on)."
printf 'HTTP/2 403\r\ncf-mitigated: challenge\r\n' > "$WORK/cf_headers"
printf 'HTTP/2 403\r\nserver: cloudflare\r\n' > "$WORK/plain_headers"
same "TTC upload names a Cloudflare challenge" ttcreason 0 403 "$WORK/cf_headers"
expect "  -> Cloudflare is named only when TTC sends cf-mitigated" "$WORK/lin" "TTC's Cloudflare check blocked it (HTTP 403)"
same "TTC upload names a plain HTTP refusal" ttcreason 0 403 "$WORK/plain_headers"
expect "  -> a 403 without the challenge header is a plain HTTP answer" "$WORK/lin" "TTC answered HTTP 403"
same "TTC upload names a server error" ttcreason 0 500 "$WORK/plain_headers"
same "TTC upload names a DNS failure" ttcreason 6 000 -
same "TTC upload names a refused connection" ttcreason 7 000 -
expect "  -> curl 7 is a refused connection" "$WORK/lin" "couldn't connect to the server"
same "TTC upload names a timeout" ttcreason 28 000 -
same "TTC upload names a TLS failure" ttcreason 60 000 -
same "TTC nothing new, listings for the other server only" ttcnothing 0 1759295500
expect "  -> the hint names the other server" "$WORK/lin" "has listings for the other server only"
same "TTC nothing new, no listings at all" ttcnothing 0 0
same "ESO-Hub, full"       esohub "$FIX/EsoTradingHub.lua" 0 1759300000
expect "  -> a sale is read as seller, then buyer" "$WORK/lin" "|Sold|5000|5|64520|Blueprint: Khajiit Tent, Canopy|@ExampleBuyer|@ExampleSeller|"
expect "  -> a listing with time left keeps its seller and scan time" "$WORK/lin" "HISTORY|1759221000|Listed|4000|100|45832|Jute||@ExampleSeller|"
if grep -qF "@2591000" "$WORK/lin"; then bad "  -> time left is read as a name"; else ok "  -> time left is never read as a name"; fi
expect "  -> ESO-Hub links are the v6.0 item ID link" "$WORK/lin" "https://eso-hub.com/en/trading/64520$(printf '\033')"
expect "  -> an unknown item gets the same item ID link" "$WORK/lin" "https://eso-hub.com/en/trading/54173$(printf '\033')"
same "ESO-Hub, since last" esohub "$FIX/EsoTradingHub.lua" 1759215000 1759300000

echo "database"
same "history merge"      merge   "$FIX/LTTC_History.db" "$FIX/incoming_history.txt"
same "shared history from the template" tplhist "$FIX/LTTC_History.db" "$FIX/template_history.db" 2026.09.30.16.00
expect "  -> the history takes the template's CalVer version" "$WORK/lin" "#HISTORY VERSION: 2026.09.30.16.00"
expect "  -> a sale both copies have is merged, keeping the higher scan count" "$WORK/lin" "@ExampleUser, @TemplateSeller|Second Example Guild|12|"$'\033'"[32m|TTC|5"
expect "  -> a listing is not counted twice" "$WORK/lin" "|Lockpick||@OtherBuyer|Second Example Guild|999|"$'\033'"[97m|TTC|3"
expect "  -> new entries from the template are added" "$WORK/lin" "|Sold|1500|10|30357|Lockpick|@TemplateBuyer|@TemplateSeller|Template Guild|42|"
same "shared history into an empty history" tplhist - "$FIX/template_history.db" 2026.09.30.16.00
printf '#HISTORY VERSION: 2026.09.30.16.00\nHISTORY|1759210000|Listed|2200|1|153778|Style Page: Glenmoril Wyrd Breeches|@86400|@TemplateSeller|Template Guild|42|\033[35m|ESO-Hub|4\nHISTORY|1759200000|Sold|1500|10|30357|Lockpick|@HubSeller|@HubBuyer|Template Guild|42|\033[97m|ESO-Hub|1\nHISTORY|1759200000|Sold|1500|10|30357|Lockpick|@TtcBuyer|@TtcSeller|Template Guild|42|\033[97m|TTC|1\n' > "$WORK/tpl_old.db"
printf '#HISTORY VERSION: 2026.09.30.16.00\n#ESOHUB FIELDS: 2\nHISTORY|1759200000|Sold|1500|10|30357|Lockpick|@HubBuyer|@HubSeller|Template Guild|42|\033[97m|ESO-Hub|1\n' > "$WORK/tpl_new.db"
same "an older shared template gets its ESO-Hub names fixed" tplhist - "$WORK/tpl_old.db" 2026.09.30.16.00
expect "  -> listing: the seller stays, the time left goes" "$WORK/lin" "|Style Page: Glenmoril Wyrd Breeches||@TemplateSeller|Template Guild|"
expect "  -> sale: buyer and seller land in their own columns" "$WORK/lin" "|Lockpick|@HubBuyer|@HubSeller|Template Guild|"
expect "  -> TTC rows are left as they are" "$WORK/lin" "|Lockpick|@TtcBuyer|@TtcSeller|Template Guild|"
same "a fixed shared template is used as it is" tplhist - "$WORK/tpl_new.db" 2026.09.30.16.00
expect "  -> nothing is swapped twice" "$WORK/lin" "|Lockpick|@HubBuyer|@HubSeller|Template Guild|"
{ printf '#HISTORY VERSION: 1.0.0\n'; tail -n +2 "$WORK/tpl_old.db"; printf 'HISTORY|1759210001|Listed|900|1|45832|Jute|@86400, @Second|@First, @Other|Template Guild|42|\033[97m|ESO-Hub|2\n'; } > "$WORK/hist_old.db"
same "local history: one-time ESO-Hub name fix" ehfix "$WORK/hist_old.db"
expect "  -> listing: seller kept, time left dropped" "$WORK/lin" "|Style Page: Glenmoril Wyrd Breeches||@TemplateSeller|Template Guild|"
expect "  -> merged listing names end up in the seller column, numbers dropped" "$WORK/lin" "|Jute||@First, @Other, @Second|Template Guild|"
expect "  -> sale: buyer and seller swapped back" "$WORK/lin" "|Lockpick|@HubBuyer|@HubSeller|Template Guild|"
expect "  -> TTC rows untouched" "$WORK/lin" "|Lockpick|@TtcBuyer|@TtcSeller|Template Guild|"
expect "  -> the fix leaves a marker" "$WORK/lin" "marker written"
expect "  -> and never runs twice" "$WORK/lin" "second run leaves the file alone"
same "30-day prune"       prune   "$FIX/LTTC_History.db" 1761700000
expect "  -> the prune line reports count, size, ages and the near-cutoff count" "$WORK/lin" "near the 30-day cutoff."
expect "  -> it shows the history file size" "$WORK/lin" "entries, "
ALLOW_EMPTY=1 same "prune, all expired" prune "$FIX/LTTC_History.db" 1900000000
same "item DB updates"    dbapply "$FIX/db_updates.txt"

echo "browser"
for s in 1 2 3 4 5; do same "search, sort $s" listing "$FIX/LTTC_History.db" "$s" "" "" "" 0; done
same "search term + source"   listing "$FIX/LTTC_History.db" 1 "khajiit" "ttc" "" 0
same "search user + cutoff"   listing "$FIX/LTTC_History.db" 3 "" "" "@examplebuyer" 1759100000
same "search by kiosk name"   listing "$FIX/LTTC_History.db" 5 "stormhaven" "" "" 0
for s in 1 3 5; do same "previous scan, sort $s" scan "$FIX/LTTC_LastScan.log" "$s" ""; done
same "top 10 by volume"       top   "$FIX/LTTC_History.db" vol "" "" 0
same "top 10 by gold"         top   "$FIX/LTTC_History.db" gold "" "" 0
same "top 10, ESO-Hub only"   top   "$FIX/LTTC_History.db" vol "eso-hub" "" 0
same "price check, all"       price "$FIX/LTTC_History.db" "" "" "" 0
same "price check, term"      price "$FIX/LTTC_History.db" "JUTE" "" "" 0
expect "  -> its ESO-Hub link is the v6.0 item ID link" "$WORK/lin" "https://eso-hub.com/en/trading/45832$(printf '\033')"
expect "  -> its TTC link is the v6.0 name search" "$WORK/lin" "https://us.tamrieltradecentre.com/pc/Trade/SearchResult?SearchType=Sell&ItemNamePattern=Jute$(printf '\033')"

echo "Browser User-Agents (versions from Mozilla, Google and Microsoft, checked once a week)"
mkdir -p "$WORK/feeds"; cp "$FIX/browsers/"*.json "$WORK/feeds/"
br_run() {
    local plat="$1" file="$2" os="$3" ff="$4" ch="$5" ed="$6"
    LTTC_FIREFOX_FEED="file://$WORK/feeds/$ff" LTTC_CHROME_FEED="file://$WORK/feeds/$ch" LTTC_EDGE_FEED="file://$WORK/feeds/$ed" LOG_ECHO=1 \
        "run_$plat" "$WORK/db" browsers "$file" "$os" 2>&1
}
for plat in linux macos; do
    rm -f "$WORK/br.$plat"
    out="$(br_run "$plat" "$WORK/br.$plat" linux firefox_versions.json chrome_versions.json edge_products.json)"
    if printf '%s\n' "$out" | grep -qxF 'firefox=161 chrome=160 edge=159' && printf '%s\n' "$out" | grep -qxF 'pool=9' \
        && printf '%s\n' "$out" | grep -qxF 'local firefox=Mozilla/5.0 (X11; Linux x86_64; rv:161.0) Gecko/20100101 Firefox/161.0' \
        && printf '%s\n' "$out" | grep -qxF 'local chrome=Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/160.0.0.0 Safari/537.36' \
        && printf '%s\n' "$out" | grep -qxF 'local edge=Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/159.0.0.0 Safari/537.36 Edg/159.0.0.0' \
        && printf '%s\n' "$out" | grep -qxF 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/159.0.0.0 Safari/537.36 Edg/159.0.0.0' \
        && grep -qxF 'firefox=161' "$WORK/br.$plat"; then
        ok "$plat reads Firefox, Chrome and Edge from their feeds, Edge from its Stable releases only, and builds 9 User-Agents"
    else
        bad "$plat browser feeds"; printf '%s\n' "$out"
    fi
    out="$(br_run "$plat" "$WORK/br.$plat" linux none none none)"
    if printf '%s\n' "$out" | grep -qxF 'firefox=161 chrome=160 edge=159' && ! printf '%s\n' "$out" | grep -q '^LOG'; then
        ok "  -> $plat asks again only after a week and keeps the saved versions meanwhile"
    else
        bad "  -> $plat weekly check"; printf '%s\n' "$out"
    fi
    sed -i 's/^checked=.*/checked=1/' "$WORK/br.$plat"
    out="$(br_run "$plat" "$WORK/br.$plat" mac firefox_old.json none none)"
    if printf '%s\n' "$out" | grep -qxF 'firefox=161 chrome=160 edge=159' \
        && printf '%s\n' "$out" | grep -qxF 'local firefox=Mozilla/5.0 (Macintosh; Intel Mac OS X 10.15; rv:161.0) Gecko/20100101 Firefox/161.0' \
        && printf '%s\n' "$out" | grep -qxF 'local chrome=Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/160.0.0.0 Safari/537.36'; then
        ok "  -> $plat never goes back to an older version a feed reports, and uses the macOS forms on a Mac"
    else
        bad "  -> $plat older feed version"; printf '%s\n' "$out"
    fi
    rm -f "$WORK/br.$plat"
    now="$(date +%s)"
    out="$(br_run "$plat" "$WORK/br.$plat" linux none none none)"
    checked="$(grep '^checked=' "$WORK/br.$plat" | cut -d= -f2)"
    if printf '%s\n' "$out" | grep -qxF 'firefox=160 chrome=159 edge=158' && printf '%s\n' "$out" | grep -q 'LOG WARN Browser versions could not be checked' \
        && [ "$((checked - now + 604800))" -ge 86000 ] && [ "$((checked - now + 604800))" -le 86500 ]; then
        ok "  -> $plat with no answer at all uses the built-in versions and tries again in a day"
    else
        bad "  -> $plat no feed answers"; printf '%s\n' "$out"; cat "$WORK/br.$plat"
    fi
done

echo "add-on updates"
for pair in "2026.09.30.12.47|v6.0|yes" "v6.0|2026.09.30.12.47|no" "0.0.3|0.0.2|yes" "0.0.2|0.0.2|no" "1.01|1|yes" "2.0 r43|2.0 r42|yes"; do
    IFS='|' read -r va vb vwant <<< "$pair"
    same "version $va vs $vb" vnewer "$va" "$vb"
    expect "  -> $va newer than $vb: $vwant" "$WORK/lin" "$vwant"
done
add_bom() {
    for f in "$1/BomLib/BomLib.addon" "$1/NestMap/NestMap.addon"; do
        { printf '\357\273\277'; cat "$f"; } > "$f.bom" && mv "$f.bom" "$f"
    done
}
cp -a "$FIX/AddOns" "$WORK/AddOns"
add_bom "$WORK/AddOns"
mkdir -p "$WORK/linked/LinkedLib"; printf '## AddOnVersion: 1\n' > "$WORK/linked/LinkedLib/LinkedLib.addon"
ln -s "$WORK/linked/LinkedLib" "$WORK/AddOns/LinkedLib"
same "scan of the AddOns folder" localist "$WORK/AddOns"
same "update plan against ESOUI" plan "$WORK/AddOns" "$FIX/esoui_filelist.json"
expect "  -> nested module newer than its folder is caught" "$WORK/lin" "UPDATE|103|NestMap|316004|316012"
expect "  -> folder without AddOnVersion compares Version" "$WORK/lin" "UPDATE|104|Dotted|4.26.1|4.27.281"
expect "  -> single listing beats a bundle" "$WORK/lin" "UPDATE|101|LibFoo|9|10"
expect "  -> byte order mark in a version is ignored" "$WORK/lin" "UPDATE|109|BomLib|19|20"
expect "  -> first of two equal listings wins" "$WORK/lin" "UPDATE|110|TieLib|2|3"
expect "  -> versions that cannot be compared are left alone" "$WORK/lin" "UNKNOWN|106|WeirdOne"
expect "  -> a local copy newer than ESOUI is not downgraded" "$WORK/lin" "CURRENT|112|AheadLib|12|10"
expect "  -> versions with a different number of parts (v2.1 and 2.1.0) are not updated" "$WORK/lin" "UNKNOWN|113|SameDotted|2.1.0|v2.1"
expect "  -> a manifest the author never bumped (1.0 vs ESOUI 1.0.6) is not updated blindly" "$WORK/lin" "UNKNOWN|114|StaleManifest|1.0|1.0.6"
T="so the updater can't tell which is newer"
expect "  -> skip reason: a different number of parts" "$WORK/lin" "|StaleManifest|1.0|1.0.6|2000|its version 1.0 has 2 parts and ESOUI's 1.0.6 has 3, $T"
expect "  -> skip reason: a leading v is not a part" "$WORK/lin" "|SameDotted|2.1.0|v2.1||its version 2.1.0 has 3 parts and ESOUI's v2.1 has 2, $T"
expect "  -> skip reason: letters on both sides" "$WORK/lin" "|WeirdOne|abc|x1||its version abc and ESOUI's U51 both have letters or symbols in them, $T"
expect "  -> skip reason: a manifest without a version" "$WORK/lin" "|BlankManifest||1.1|5130|its manifest has no version to compare with ESOUI's 1.1"
expect "  -> skip reason: ESOUI without a version" "$WORK/lin" "|NoEsouiVersion|1.2||5131|ESOUI lists no version to compare with its version 1.2"
expect "  -> skip reason: no version anywhere" "$WORK/lin" "|NoVersionAnywhere|||5138|neither its manifest nor ESOUI lists a version"
expect "  -> skip reason: an AddOnVersion against a listing version" "$WORK/lin" "|WholeAv|31800|3.18.0|5132|it only has an AddOnVersion (31800) and ESOUI only lists a version (3.18.0), $T"
expect "  -> skip reason: a Version against an ESOUI AddOnVersion" "$WORK/lin" "|VersionOnly|2.0|20|5137|it only has a version (2.0) and ESOUI only lists an AddOnVersion (20), $T"
expect "  -> skip reason: letters in the installed version" "$WORK/lin" "|LetterLocal|1.3.1b|1.3.2|5133|its version 1.3.1b has letters in it, so the updater can't tell if ESOUI's 1.3.2 is newer"
expect "  -> skip reason: letters in ESOUI's version" "$WORK/lin" "|LetterRemote|51.0.1|U51.0.1|5134|ESOUI's version U51.0.1 has letters in it, so the updater can't tell if it's newer than 51.0.1"
expect "  -> skip reason: symbols in ESOUI's version" "$WORK/lin" "|SymbolRemote|6|006-100022|5136|ESOUI's version 006-100022 has symbols other than dots in it, so the updater can't tell if it's newer than 6"
expect "  -> skip reason: a whole number against a dotted version" "$WORK/lin" "|WholeVer|5|5.0.1|5135|its version 5 is a whole number and ESOUI's 5.0.1 is dotted, $T"
if [ "$(grep -c '^UNKNOWN|' "$WORK/lin")" = "$(grep -c '^UNKNOWN|[^|]*|[^|]*|[^|]*|[^|]*|[^|]*|..' "$WORK/lin")" ]; then ok "  -> every skipped add-on carries a reason"; else bad "  -> a skipped add-on has no reason"; fi
expect "  -> an add-on already at the ESOUI version is left alone" "$WORK/lin" "CURRENT|105|CurrentOne|7|7"
expect "  -> a discontinued fork with a bigger number is ignored for the newest upload" "$WORK/lin" "CURRENT|121|ForkChain|11.4.2|11.4.2"
expect "  -> of two listings, the newest upload wins over a bigger number" "$WORK/lin" "UPDATE|124|ForkNewer|5|6"
expect "  -> the listing matching the installed copy beats a newer look-alike" "$WORK/lin" "CURRENT|125|LocalFork|2.4.47|2.4.47"
expect "  -> identical versions (2.14.0-beta) count as current" "$WORK/lin" "CURRENT|127|BetaOne|2.14.0-beta|2.14.0-beta"
expect "  -> a dotted AddOnVersion (1.2.3 vs 1.2.4) is compared" "$WORK/lin" "UPDATE|128|DottedAv|1.2.3|1.2.4"
if [ "$(grep -c '^UPDATE|' "$WORK/lin")" = 7 ]; then ok "  -> exactly the 7 outdated add-ons are planned"; else bad "  -> planned $(grep -c '^UPDATE|' "$WORK/lin") updates, expected 7"; fi
same "update plan with an install record, same ESOUI upload" plan "$WORK/AddOns" "$FIX/esoui_filelist.json" "$FIX/addon_records.txt"
expect "  -> installed by the updater and unchanged on ESOUI: left alone" "$WORK/lin" "CURRENT|114|StaleManifest|1.0|1.0.6"
sed 's/"lastUpdate":2000/"lastUpdate":3000/' "$FIX/esoui_filelist.json" > "$WORK/catalog_newer.json"
same "update plan with an install record, newer ESOUI upload" plan "$WORK/AddOns" "$WORK/catalog_newer.json" "$FIX/addon_records.txt"
expect "  -> installed by the updater and re-uploaded on ESOUI: updated" "$WORK/lin" "UPDATE|114|StaleManifest|1.0|1.0.6|3000"
same "update plan against ESOUI (again, for the folder checks)" plan "$WORK/AddOns" "$FIX/esoui_filelist.json"
if grep -q "HarvestMapData\|LinkedLib\|NoManifest\|hidden" "$WORK/lin"; then bad "  -> excluded, linked or manifest-less folders were planned"; else ok "  -> excluded, linked and manifest-less folders are skipped"; fi

python3 - "$WORK/pkg.zip" <<'PYEOF'
import sys, zipfile
with zipfile.ZipFile(sys.argv[1], "w") as z:
    z.writestr("LibFoo/LibFoo.addon", "## Title: LibFoo\n## AddOnVersion: 10\n")
    z.writestr("LibFoo/LibFoo.lua", "-- new\n")
    z.writestr("HarvestMapData/HarvestMapData.addon", "## AddOnVersion: 99999\n")
    z.writestr("LinkedLib/LinkedLib.addon", "## AddOnVersion: 999\n")
PYEOF
for plat in $(platforms); do
    rm -rf "$WORK/inst"; mkdir -p "$WORK/inst/target"; cp -a "$FIX/AddOns" "$WORK/inst/AddOns"
    add_bom "$WORK/inst/AddOns"
    ln -s "$WORK/linked/LinkedLib" "$WORK/inst/AddOns/LinkedLib"
    "run_$plat" "$WORK/db" install "$WORK/inst/AddOns" "$WORK/inst/target" "$WORK/pkg.zip" > "$WORK/inst.out" 2>&1
    if grep -q "installed: LibFoo$" "$WORK/inst.out" \
        && grep -q "AddOnVersion: 10" "$WORK/inst/AddOns/LibFoo/LibFoo.addon" \
        && grep -q "AddOnVersion: 9" "$WORK/inst/target/Backups/AddOns/LibFoo/LibFoo.addon" \
        && grep -q "AddOnVersion: 1$" "$WORK/inst/AddOns/HarvestMapData/HarvestMapData.addon" \
        && grep -q "AddOnVersion: 1$" "$WORK/linked/LinkedLib/LinkedLib.addon"; then
        ok "add-on install on $plat (replaced, backed up, excluded and linked folders untouched)"
        "run_$plat" "$WORK/db" plan "$WORK/inst/AddOns" "$FIX/esoui_filelist.json" > "$WORK/replan.out" 2>&1
        expect "  -> after installing, $plat sees LibFoo as current (no update loop)" "$WORK/replan.out" "CURRENT|101|LibFoo|10|10"
    else
        bad "add-on install on $plat"; cat "$WORK/inst.out"
    fi
    if [ -n "$(find "$WORK/inst/target/Backups/AddOns/LibFoo" -maxdepth 0 -mmin -5 2>/dev/null)" ]; then
        ok "  -> the $plat backup is dated when it is made, so its 30 days start from the update"
    else
        bad "  -> $plat backup keeps the old add-on's date"
    fi
done

for plat in $(platforms); do
    rm -rf "$WORK/prune"; mkdir -p "$WORK/prune/Backups/AddOns/OldLib" "$WORK/prune/Backups/AddOns/FreshLib" "$WORK/prune/Backups/AddOns/EdgeLib"
    touch -t "$(python3 -c 'import time; print(time.strftime("%Y%m%d%H%M", time.localtime(time.time() - 40 * 86400)))')" "$WORK/prune/Backups/AddOns/OldLib"
    touch -t "$(python3 -c 'import time; print(time.strftime("%Y%m%d%H%M", time.localtime(time.time() - 29 * 86400)))')" "$WORK/prune/Backups/AddOns/EdgeLib"
    "run_$plat" "$WORK/db" backupprune "$WORK/prune" > "$WORK/prune.out" 2>&1
    if [ "$(tr '\n' ' ' < "$WORK/prune.out")" = "EdgeLib FreshLib " ]; then
        ok "$plat prunes add-on backups untouched for more than 30 days and keeps newer ones"
    else
        bad "$plat backup prune"; cat "$WORK/prune.out"
    fi
done

echo "temp files stay in the updater's Temp folder"
for f in dist/Linux_Tamriel_Trade_Center.sh dist/macOS_Tamriel_Trade_Center.sh; do
    if grep -qE '"/tmp/|TMPDIR|GetTempPath' "$f"; then
        bad "$(basename "$f") writes to the system temp folder"
    elif ! grep -q 'TEMP_DIR="\$TEMP_DIR_ROOT/Downloads"' "$f"; then
        bad "$(basename "$f") downloads outside Temp"
    else
        ok "$(basename "$f") keeps downloads, uploads, locks and merges in Temp"
    fi
done
if grep -qE 'GetTempPath|\$env:TEMP\b|\$env:TMP\b' dist/Windows_Tamriel_Trade_Center.bat; then
    bad "Windows_Tamriel_Trade_Center.bat writes to the system temp folder"
elif ! grep -q '\$TEMP_DIR = "\$TEMP_DIR_ROOT\\Downloads"' dist/Windows_Tamriel_Trade_Center.bat; then
    bad "Windows_Tamriel_Trade_Center.bat downloads outside Temp"
else
    ok "Windows_Tamriel_Trade_Center.bat keeps downloads and uploads in Temp"
fi

echo "self-update and ESOUI downloads"
MOCK="$WORK/mock"; mkdir -p "$MOCK/v3/game/ESO/filedetails" "$MOCK/getfile"
python3 tests/lib/mock_esoui.py "$MOCK" "$WORK/port" "$WORK/requests.log" &
MOCK_PID=$!
for _ in 1 2 3 4 5 6 7 8 9 10; do [ -s "$WORK/port" ] && break; sleep 0.3; done
PORT="$(cat "$WORK/port" 2>/dev/null)"
export LTTC_ESOUI_API="http://127.0.0.1:$PORT"
NEWV="2099.01.01.00.00"
OLDV="$(tr -d ' \r\n' < VERSION)"
mkdir -p "$WORK/newpkg" "$WORK/oldpkg"
cp dist/Linux_Tamriel_Trade_Center.sh dist/macOS_Tamriel_Trade_Center.sh dist/Windows_Tamriel_Trade_Center.bat "$WORK/oldpkg/"
sed "s/^APP_VERSION=\"[^\"]*\"/APP_VERSION=\"$NEWV\"/" dist/Linux_Tamriel_Trade_Center.sh > "$WORK/newpkg/Linux_Tamriel_Trade_Center.sh"
sed "s/^APP_VERSION=\"[^\"]*\"/APP_VERSION=\"$NEWV\"/" dist/macOS_Tamriel_Trade_Center.sh > "$WORK/newpkg/macOS_Tamriel_Trade_Center.sh"
perl -pe "s/^\\\$APP_VERSION = \"[^\"]*\"/\\\$APP_VERSION = \"$NEWV\"/" dist/Windows_Tamriel_Trade_Center.bat > "$WORK/newpkg/Windows_Tamriel_Trade_Center.bat"
publish() {
    python3 - "$MOCK" "$PORT" "$WORK/newpkg" "$NEWV" "$1" <<'PYEOF'
import hashlib, json, os, sys, zipfile
mock, port, pkg, ver, digest = sys.argv[1:6]
zpath = os.path.join(mock, "getfile", "3249.zip")
with zipfile.ZipFile(zpath, "w", zipfile.ZIP_DEFLATED) as z:
    for name in sorted(os.listdir(pkg)):
        z.write(os.path.join(pkg, name), "Tamriel Trade Center Auto-Updater/" + name)
md5 = hashlib.md5(open(zpath, "rb").read()).hexdigest() if digest == "real" else "0" * 32
details = [{"UID": "3249", "UIVersion": ver, "UIMD5": md5,
            "UIDownload": "http:\\/\\/127.0.0.1:%s\\/downloads\\/getfile.php?id=3249&d=1&minion" % port}]
open(os.path.join(mock, "v3/game/ESO/filedetails/3249.json"), "w").write(json.dumps(details, separators=(",", ":")).replace("\\\\/", "\\/"))
PYEOF
}
publish real
for plat in $(platforms); do
    name="$(script_name "$plat")"
    rm -rf "$WORK/self"; mkdir -p "$WORK/self/installed" "$WORK/self/elsewhere"
    cp "$WORK/oldpkg/$name" "$WORK/self/installed/$name"; cp "$WORK/oldpkg/$name" "$WORK/self/elsewhere/$name"
    : > "$WORK/requests.log"
    "run_$plat" "$WORK/db" selfinstall "$WORK/self/installed" "$name" "$WORK/self/elsewhere/$name" "$OLDV" > "$WORK/self.out" 2>&1
    if grep -q "rc=0 new=$NEWV" "$WORK/self.out" && grep -q "installed/$name: APP_VERSION=\"$NEWV\"" "$WORK/self.out" \
        && grep -q "elsewhere/$name.*APP_VERSION=\"$NEWV\"" "$WORK/self.out"; then
        ok "self-update on $plat installs the newer ESOUI version"
    else
        bad "self-update on $plat"; cat "$WORK/self.out"
    fi
    expect "  -> downloaded through ESOUI's counted getfile.php link" "$WORK/requests.log" "/downloads/getfile.php?id=3249"
    "run_$plat" "$WORK/db" selfinstall "$WORK/self/installed" "$name" "$WORK/self/elsewhere/$name" "$NEWV" > "$WORK/self.out" 2>&1
    expect "  -> refuses a version that is not newer" "$WORK/self.out" "rc=3"
done

GHS="$WORK/ghself"; mkdir -p "$GHS"
python3 tests/lib/mock_github.py "$GHS" "$WORK/ghsport" "$WORK/ghs_requests.log" &
GH_MOCK_PID=$!
for _ in 1 2 3 4 5 6 7 8 9 10; do [ -s "$WORK/ghsport" ] && break; sleep 0.3; done
GHSPORT="$(cat "$WORK/ghsport" 2>/dev/null)"
export LTTC_SELF_GH_API="http://127.0.0.1:$GHSPORT"
echo "$NEWV" > "$GHS/selfver"
python3 - "$GHS/self.zip" "$WORK/newpkg" <<'PYZIP'
import os, sys, zipfile
dst, pkg = sys.argv[1], sys.argv[2]
with zipfile.ZipFile(dst, "w", zipfile.ZIP_DEFLATED) as z:
    for name in sorted(os.listdir(pkg)):
        z.write(os.path.join(pkg, name), "Tamriel Trade Center Auto-Updater/" + name)
PYZIP
GHS_URL="http://127.0.0.1:$GHSPORT/ghdl/Tamriel_Trade_Center_Auto-Updater.zip"
for plat in $(platforms); do
    out="$("run_$plat" "$WORK/db" ghself 2>&1)"
    if echo "$out" | grep -q "ver=$NEWV url=$GHS_URL"; then
        ok "self-update reads the GitHub release on $plat (version $NEWV, picks the updater asset)"
    else
        bad "ghself on $plat"; echo "$out"
    fi
    name="$(script_name "$plat")"
    rm -rf "$WORK/self"; mkdir -p "$WORK/self/installed" "$WORK/self/elsewhere"
    cp "$WORK/oldpkg/$name" "$WORK/self/installed/$name"; cp "$WORK/oldpkg/$name" "$WORK/self/elsewhere/$name"
    "run_$plat" "$WORK/db" selfinstall "$WORK/self/installed" "$name" "$WORK/self/elsewhere/$name" "$OLDV" github "$GHS_URL" > "$WORK/self.out" 2>&1
    if grep -q "rc=0 new=$NEWV" "$WORK/self.out" && grep -q "installed/$name: APP_VERSION=\"$NEWV\"" "$WORK/self.out"; then
        ok "  -> $plat installs the newer version from the GitHub release asset"
    else
        bad "  -> $plat github install"; cat "$WORK/self.out"
    fi
done
kill "$GH_MOCK_PID" 2>/dev/null; GH_MOCK_PID=""; unset LTTC_SELF_GH_API
python3 - "$MOCK" "$PORT" tests/fixtures/LTTC_Database.db tests/fixtures/template_history.db <<'PYEOF'
import json, os, sys, zipfile
mock, port, db, hist = sys.argv[1:5]
zpath = os.path.join(mock, "getfile", "4428.zip")
with zipfile.ZipFile(zpath, "w", zipfile.ZIP_DEFLATED) as z:
    z.write(db, "LTTC_Database.db")
    z.write(hist, "LTTC_History.db")
details = [{"UID": "4428", "UIVersion": "2026.09.30.16.00", "UIMD5": "",
            "UIDownload": "http:\\/\\/127.0.0.1:%s\\/downloads\\/getfile.php?id=4428&d=1&minion" % port}]
open(os.path.join(mock, "v3/game/ESO/filedetails/4428.json"), "w").write(json.dumps(details, separators=(",", ":")).replace("\\\\/", "\\/"))
PYEOF
want_items="$(grep -vc '^#' tests/fixtures/LTTC_Database.db)"
want_hist="$(grep -c '^HISTORY|' tests/fixtures/template_history.db)"
for plat in $(platforms); do
    rm -rf "$WORK/fresh"; mkdir -p "$WORK/fresh"
    "run_$plat" "$WORK/db" dbsync "$WORK/fresh" > "$WORK/fresh.out" 2>&1
    if grep -q "database #DATABASE VERSION: 2026.09.30.16.00 items=$want_items" "$WORK/fresh.out" \
        && grep -q "history #HISTORY VERSION: 2026.09.30.16.00 lines=$want_hist" "$WORK/fresh.out" \
        && grep -q "temp_left=0" "$WORK/fresh.out"; then
        ok "fresh install on $plat fills LTTC_Database.db and LTTC_History.db from the ESOUI template"
    else
        bad "fresh install on $plat (template)"; cat "$WORK/fresh.out"
    fi
done
for plat in $(platforms); do
    rm -rf "$WORK/fresh"; mkdir -p "$WORK/fresh/Database"
    { echo "#DATABASE VERSION: 2026.09.30.16.00"; grep -v '^#' tests/fixtures/LTTC_Database.db; } > "$WORK/fresh/Database/LTTC_Database.db"
    : > "$WORK/fresh/Database/LTTC_History.db"
    "run_$plat" "$WORK/db" dbsync "$WORK/fresh" > "$WORK/fresh.out" 2>&1
    expect "  -> $plat: up-to-date item database with an empty history gets the template's history once" "$WORK/fresh.out" "history #HISTORY VERSION: 2026.09.30.16.00 lines=$want_hist"
    : > "$WORK/requests.log"
    "run_$plat" "$WORK/db" dbsync "$WORK/fresh" > "$WORK/fresh.out" 2>&1
    if grep -q "getfile.php?id=4428" "$WORK/requests.log"; then
        bad "  -> $plat downloads the template again although nothing changed"
    else
        ok "  -> $plat: after that, no template download until a newer version is out"
    fi
done
publish broken
for plat in $(platforms); do
    name="$(script_name "$plat")"
    rm -rf "$WORK/self"; mkdir -p "$WORK/self/installed"; cp "$WORK/oldpkg/$name" "$WORK/self/installed/$name"
    "run_$plat" "$WORK/db" selfinstall "$WORK/self/installed" "$name" "$WORK/self/installed/$name" "$OLDV" > "$WORK/self.out" 2>&1
    if grep -q "rc=2" "$WORK/self.out" && cmp -s "$WORK/self/installed/$name" "$WORK/oldpkg/$name" && [ ! -e "$WORK/self/installed/$name.new" ]; then
        ok "self-update on $plat rejects a download with the wrong checksum"
    else
        bad "self-update on $plat checksum"; cat "$WORK/self.out"
    fi
done

echo "ESO-Hub (v2 API first, v1 as fallback)"
same "ESO-Hub v2 add-on list" ehparse2 "$FIX/esohub_v2.json"
expect "  -> escaped slashes, any key order, an upper-case checksum and two save files" "$WORK/lin" "5|EsoTradingHub|1790604800|https://files.example.com/addons/download/5|5F0C6A1E2B3D4C5E6F708192A3B4C5D6E7F8091A2B3C4D5E6F708192A3B4C5D6|https://upload.example.com/upload/5|EsoTradingHub.lua;EsoTradingHubExtra.lua"
expect "  -> an add-on without uploads (transfer null) is download-only" "$WORK/lin" "7|LibEsoHubPrices|1792500000|https://files.example.com/addons/download/7|0000000000000000000000000000000000000000000000000000000000000000||"
expect "  -> version.string is used when version.integer is null, the id field when the file URL has none" "$WORK/lin" "14|StringOnly|3.1|https://files.example.com/addons/get||/upload/14|"
if grep -q "|12|\|No Folder" "$WORK/lin"; then bad "  -> an entry without a folder name was kept"; else ok "  -> entries without a folder name are dropped"; fi
same "ESO-Hub v1 add-on list" ehparse1 "$FIX/esohub_v1.json"
expect "  -> v1 records use the same format" "$WORK/lin" "5|EsoTradingHub|1790604761|https://files.example.com/addons/download/5||/upload/5|EsoTradingHub.lua"
expect "  -> a null sv_file_name leaves the add-on download-only" "$WORK/lin" "7|LibEsoHubPrices|1792421684|https://files.example.com/addons/download/7|||"
for pair in "1790604800|1790604761|yes" "1790604797|1790604799|no" "1792500000|1792500000|no" "|1790604761|no" "1790604761||yes" "3.1|3.0|yes"; do
    IFS='|' read -r va vb vwant <<< "$pair"
    same "ESO-Hub version ${va:-(none)} vs ${vb:-(none)}" ehnewer "$va" "$vb"
    expect "  -> server newer: $vwant" "$WORK/lin" "$vwant"
done
mkdir -p "$WORK/ehman/CrLf" "$WORK/ehman/AddonFile"
printf '## Title: CrLf\r\n## IntVersion: 1790604761\r\n' > "$WORK/ehman/CrLf/CrLf.txt"
printf '## Title: AddonFile\n## IntVersion:   42 trailing\n' > "$WORK/ehman/AddonFile/AddonFile.addon"
same "ESO-Hub installed version, Windows line endings" ehlocal "$WORK/ehman/CrLf" CrLf
expect "  -> IntVersion read from the .txt manifest" "$WORK/lin" "v=1790604761"
same "ESO-Hub installed version, .addon manifest" ehlocal "$WORK/ehman/AddonFile" AddonFile
expect "  -> IntVersion read from the .addon manifest" "$WORK/lin" "v=42"

EHM="$WORK/ehmock"; mkdir -p "$EHM" "$WORK/ehtmp" "$WORK/ehsv"
python3 tests/lib/mock_esohub.py "$EHM" "$WORK/ehport" "$WORK/eh_requests.log" &
EH_MOCK_PID=$!
for _ in 1 2 3 4 5 6 7 8 9 10; do [ -s "$WORK/ehport" ] && break; sleep 0.3; done
EHPORT="$(cat "$WORK/ehport" 2>/dev/null)"
export LTTC_ESOHUB_API="http://127.0.0.1:$EHPORT"
python3 - "$EHM" "$EHPORT" "$FIX/esohub_v2.json" "$FIX/esohub_v1.json" <<'PYEOF'
import hashlib, os, sys, zipfile
mock, port, v2src, v1src = sys.argv[1:5]
os.makedirs(os.path.join(mock, "addons", "download"), exist_ok=True)
def pack(num, folder, ver):
    path = os.path.join(mock, "addons", "download", str(num))
    with zipfile.ZipFile(path, "w") as z:
        z.writestr(folder + "/" + folder + ".txt", "## Title: %s\n## IntVersion: %d\n" % (folder, ver))
        z.writestr(folder + "/" + folder + ".lua", "-- new\n")
    return hashlib.sha256(open(path, "rb").read()).hexdigest()
s5 = pack(5, "EsoTradingHub", 1790604800)
s9 = pack(9, "EsoHubScanner", 1790604797)
base = "http:\\/\\/127.0.0.1:" + port
v2 = open(v2src).read().replace("https:\\/\\/files.example.com", base).replace("https:\\/\\/upload.example.com", base + "\\/v2")
v2 = v2.replace("5F0C6A1E2B3D4C5E6F708192A3B4C5D6E7F8091A2B3C4D5E6F708192A3B4C5D6", s5.upper()).replace('"checksum":"abc"', '"checksum":"%s"' % s9)
open(os.path.join(mock, "v2.json"), "w").write(v2)
open(os.path.join(mock, "v1.json"), "w").write(open(v1src).read().replace("https:\\/\\/files.example.com", base))
open(os.path.join(mock, "sha5"), "w").write(s5)
PYEOF
eh_mode() { echo "$1" > "$EHM/mode"; }
eh_mode ok
same "ESO-Hub list from v2" ehfetch "$WORK/ehtmp"
expect "  -> v2 answered" "$WORK/lin" "api=v2 blocked=false fail="
expect "  -> the list file is removed from Temp afterwards" "$WORK/lin" "temp_left=0"
eh_mode v2block
same "ESO-Hub list, v2 behind a Cloudflare check" ehfetch "$WORK/ehtmp"
expect "  -> falls back to the v1 list" "$WORK/lin" "api=v1 blocked=false fail="
eh_mode allblock
same "ESO-Hub list, both APIs behind a Cloudflare check" ehfetch "$WORK/ehtmp"
expect "  -> no list, the step reports failure" "$WORK/lin" "rc=1"
expect "  -> names the reason for each API" "$WORK/lin" "blocked=true fail=v2: HTTP 403 (Cloudflare challenge), v1: HTTP 403 (Cloudflare challenge)"
eh_mode down
same "ESO-Hub list, server error" ehfetch "$WORK/ehtmp"
expect "  -> an error that is not Cloudflare is reported as one" "$WORK/lin" "blocked=false fail=v2: HTTP 500, v1: HTTP 500"
eh_mode ok
for plat in $(platforms); do
    : > "$WORK/eh_requests.log"
    "run_$plat" "$WORK/db" ehfetch "$WORK/ehtmp" stale-token > "$WORK/eh.out" 2>&1
    if grep -q "api=v2" "$WORK/eh.out" && [ "$(grep -c '"auth": "Bearer stale-token"' "$WORK/eh_requests.log")" = 1 ] \
        && [ "$(grep -c '"auth": "", "client": "0.2.23"' "$WORK/eh_requests.log")" = 1 ]; then
        ok "ESO-Hub on $plat asks again without a token ESO-Hub no longer accepts (HTTP 401)"
    else
        bad "ESO-Hub stale token on $plat"; cat "$WORK/eh.out" "$WORK/eh_requests.log"
    fi
    if grep -q '"client": "0.2.23"' "$WORK/eh_requests.log" && grep -q '"ua": "ESO-Hub Client v2"' "$WORK/eh_requests.log"; then
        ok "  -> $plat sends the official client's User-Agent and X-ESO-Hub-Client-Version"
    else
        bad "  -> $plat v2 headers"; cat "$WORK/eh_requests.log"
    fi
done
for mode in ok v2block; do
    eh_mode "$mode"
    want="tok-v2-example"; [ "$mode" = v2block ] && want="tok-v1-example"
    for plat in $(platforms); do
        : > "$WORK/eh_requests.log"
        good="$("run_$plat" "$WORK/db" ehtoken "Example User" 'p@ss"w\rd:x' 2>&1)"
        wrong="$("run_$plat" "$WORK/db" ehtoken "Example User" "not-it" 2>&1)"
        if [ "$good" = "token=$want" ] && [ "$wrong" = "token=" ] && ! grep -q 'p@ss\|not-it' "$WORK/eh_requests.log"; then
            ok "ESO-Hub login on $plat ($mode): token from $( [ "$mode" = ok ] && echo v2 || echo v1), quotes, backslash and colon in the password survive, no password in a URL"
        else
            bad "ESO-Hub login on $plat ($mode)"; echo "$good / $wrong"; cat "$WORK/eh_requests.log"
        fi
    done
done
eh_mode ok
EHSUM="$(cat "$EHM/sha5")"
for plat in $(platforms); do
    a="$("run_$plat" "$WORK/db" ehdownload "$LTTC_ESOHUB_API/addons/download/5" "$WORK/ehtmp/dl.zip" "$EHSUM" 2>&1)"
    b="$("run_$plat" "$WORK/db" ehdownload "$LTTC_ESOHUB_API/addons/download/5" "$WORK/ehtmp/dl.zip" "0123abcd" 2>&1)"
    c="$("run_$plat" "$WORK/db" ehdownload "$LTTC_ESOHUB_API/addons/download/77" "$WORK/ehtmp/dl.zip" "" 2>&1)"
    if [ "$a" = "rc=0 file=yes" ] && [ "$b" = "rc=2 file=no" ] && [ "$c" = "rc=1 file=no" ]; then
        ok "ESO-Hub download on $plat: SHA-256 checked, a wrong checksum is refused and deleted, a missing file fails"
    else
        bad "ESO-Hub download on $plat"; echo "$a / $b / $c"
    fi
    rm -f "$WORK/ehtmp/dl.zip"
done
echo 'EsoTradingHubVars = {}' > "$WORK/ehsv/EsoTradingHub.lua"
echo 'EsoHubScannerVars = {"|H1:item:12345:1|h|h"}' > "$WORK/ehsv/EsoHubScanner.lua"
for plat in $(platforms); do
    eh_mode ok; : > "$WORK/eh_requests.log"
    out="$("run_$plat" "$WORK/db" ehupload v2 "$LTTC_ESOHUB_API/upload/5" "EsoTradingHub.lua" "EsoTradingHub.lua;EsoHubScanner.lua;Missing.lua" "$WORK/ehsv" "$WORK/ehtmp" tok-1 2>&1 | tr '\n' ' ')"
    if [ "$out" = "rc=0 temp_left=0 " ] && [ "$(grep -c . "$WORK/eh_requests.log")" = 1 ] && grep -qF '"entries": ["EsoHubScanner.lua", "EsoTradingHub.lua"]' "$WORK/eh_requests.log" \
        && grep -qF '"name": "server", "type": "text/plain", "value": "live"' "$WORK/eh_requests.log" && grep -qF '"auth": "Bearer tok-1"' "$WORK/eh_requests.log" \
        && ! grep -qF '"name": "file"' "$WORK/eh_requests.log" && ! grep -qF 'user_token' "$WORK/eh_requests.log"; then
        ok "ESO-Hub upload on $plat: v2 first, one zip named archive with every listed save file that exists, server=live, Bearer token, no ?user_token="
    else
        bad "ESO-Hub v2 upload on $plat"; echo "$out"; cat "$WORK/eh_requests.log"
    fi
    eh_mode v2upfail; : > "$WORK/eh_requests.log"
    out="$("run_$plat" "$WORK/db" ehupload v2 "$LTTC_ESOHUB_API/upload/5" "EsoTradingHub.lua" "EsoTradingHub.lua;EsoHubScanner.lua;Missing.lua" "$WORK/ehsv" "$WORK/ehtmp" tok-1 2>&1 | tr '\n' ' ')"
    if [ "$out" = "rc=0 temp_left=0 " ] && [ "$(grep -c . "$WORK/eh_requests.log")" = 2 ] && head -n 1 "$WORK/eh_requests.log" | grep -qF '"entries"' \
        && tail -n 1 "$WORK/eh_requests.log" | grep -F '"name": "file"' | grep -qF '"query": "user_token=tok-1"'; then
        ok "  -> $plat falls back to v1 when v2 is refused: the changed save file as file= with ?user_token=<token>"
    else
        bad "  -> $plat v1 upload fallback"; echo "$out"; cat "$WORK/eh_requests.log"
    fi
    eh_mode v2upfail,v1upfail; : > "$WORK/eh_requests.log"
    out="$("run_$plat" "$WORK/db" ehupload v2 "$LTTC_ESOHUB_API/upload/5" "EsoTradingHub.lua" "EsoTradingHub.lua" "$WORK/ehsv" "$WORK/ehtmp" tok-1 2>&1 | tr '\n' ' ')"
    case "$out" in
        "rc=1 fails=API v2 HTTP 500"*"; API v1 HTTP 403, ESO-Hub's Cloudflare check temp_left=0 ") ok "  -> $plat fails with both reasons, v2 first, when both refuse" ;;
        *) bad "  -> $plat both uploads refused"; echo "$out"; cat "$WORK/eh_requests.log" ;;
    esac
done
for plat in $(platforms); do
    eh_mode ok; : > "$WORK/eh_requests.log"
    out="$("run_$plat" "$WORK/db" ehupload v2 "$LTTC_ESOHUB_API/upload/5" "EsoTradingHub.lua" "EsoTradingHub.lua" "$WORK/ehsv" "$WORK/ehtmp" "" 2>&1 | tr '\n' ' ')"
    if [ "$out" = "rc=0 temp_left=0 " ] && [ "$(grep -c . "$WORK/eh_requests.log")" = 1 ] && grep -qF '"entries"' "$WORK/eh_requests.log" \
        && grep -qF '"auth": ""' "$WORK/eh_requests.log" && grep -qF '"query": ""' "$WORK/eh_requests.log"; then
        ok "ESO-Hub v2 upload on $plat without a login: no Authorization header, no ?user_token="
    else
        bad "ESO-Hub v2 upload on $plat without a login"; echo "$out"; cat "$WORK/eh_requests.log"
    fi
    eh_mode v2upfail; : > "$WORK/eh_requests.log"
    out="$("run_$plat" "$WORK/db" ehupload v2 "$LTTC_ESOHUB_API/upload/5" "EsoTradingHub.lua" "EsoTradingHub.lua" "$WORK/ehsv" "$WORK/ehtmp" "" 2>&1 | tr '\n' ' ')"
    if [ "$out" = "rc=0 temp_left=0 " ] && [ "$(grep -c . "$WORK/eh_requests.log")" = 2 ] && grep -F '"name": "file"' "$WORK/eh_requests.log" | grep -qF '"query": ""'; then
        ok "  -> $plat v1 fallback without a login: no ?user_token= at all when ESO-Hub takes it"
    else
        bad "  -> $plat v1 fallback without a login"; echo "$out"; cat "$WORK/eh_requests.log"
    fi
    eh_mode v2upfail,v1needtoken; : > "$WORK/eh_requests.log"
    out="$("run_$plat" "$WORK/db" ehupload v2 "$LTTC_ESOHUB_API/upload/5" "EsoTradingHub.lua;EsoHubScanner.lua" "EsoTradingHub.lua" "$WORK/ehsv" "$WORK/ehtmp" "" 2>&1 | tr '\n' ' ')"
    q="$(grep -F '"name": "file"' "$WORK/eh_requests.log" | grep -oE '"query": "[^"]*"' | tr '\n' ' ')"
    if [ "$out" = "rc=0 temp_left=0 " ] && [ "$q" = '"query": "" "query": "user_token=" "query": "user_token=" ' ]; then
        ok "  -> $plat sends it again with an empty ?user_token= when v1 refuses, and keeps it for the next file"
    else
        bad "  -> $plat empty ?user_token= fallback"; echo "$out"; cat "$WORK/eh_requests.log"
    fi
done
eh_cycle() {
    local label="$1" mode="$2" token="$3" lastdl="$4" good=true
    for plat in $(platforms); do
        rm -rf "$WORK/ehcyc"; mkdir -p "$WORK/ehcyc/AddOns/EsoTradingHub" "$WORK/ehcyc/AddOns/LibEsoHubPrices" "$WORK/ehcyc/AddOns/EsoHubScanner" "$WORK/ehcyc/SavedVariables"
        printf '## Title: EsoTradingHub\r\n## IntVersion: 1790604761\r\n' > "$WORK/ehcyc/AddOns/EsoTradingHub/EsoTradingHub.txt"
        printf '## IntVersion: 1792500000\n' > "$WORK/ehcyc/AddOns/LibEsoHubPrices/LibEsoHubPrices.txt"
        printf '## IntVersion: 1790604799\n' > "$WORK/ehcyc/AddOns/EsoHubScanner/EsoHubScanner.addon"
        cp "$WORK/ehsv/EsoTradingHub.lua" "$WORK/ehsv/EsoHubScanner.lua" "$WORK/ehcyc/SavedVariables/"
        eh_mode "$mode"; : > "$WORK/eh_requests.log"
        "run_$plat" "$WORK/db" ehcycle "$WORK/ehcyc" "$token" "$lastdl" > "$WORK/ehc.$plat" 2>&1
        cp "$WORK/eh_requests.log" "$WORK/ehc_req.$plat"
        if [ "$plat" != linux ] && ! cmp -s "$WORK/ehc.linux" "$WORK/ehc.$plat"; then
            good=false; bad "$label ($plat differs from Linux)"; diff <(cat -v "$WORK/ehc.linux") <(cat -v "$WORK/ehc.$plat") | head -n 10
        fi
    done
    [ "$good" = true ] && ok "$label ($(wc -l < "$WORK/ehc.linux" | tr -d ' ') lines)"
}
eh_cycle "ESO-Hub hourly step through v2" ok tok-1 0
expect "  -> the older EsoTradingHub is updated from the checked zip" "$WORK/ehc.linux" "EsoTradingHub=1790604800"
expect "  -> a local EsoHubScanner newer than ESO-Hub is not downgraded" "$WORK/ehc.linux" "EsoHubScanner=1790604799"
expect "  -> both changed save files are uploaded" "$WORK/ehc.linux" "notif=Data Uploaded, Updated"
expect "  -> ESO-Hub gets its own status line with the time" "$WORK/ehc.linux" " ESO-Hub: "$'\e[92m'"Data Uploaded"$'\e[0m'", "$'\e[92m'"Updated"$'\e[0m'" "$'\e[90m'"(HH:MM)"
expect "  -> snapshots are written after the uploads" "$WORK/ehc.linux" "snapshots: lttc_eh_esohubscanner_snapshot.lua lttc_eh_esotradinghub_snapshot.lua "
expect "  -> an add-on that is not installed is skipped" "$WORK/ehc.linux" "StringOnly missing."
if grep -F '"path": "/v2/upload/5"' "$WORK/ehc_req.linux" | grep -qF '"entries": ["EsoTradingHub.lua"]' && ! grep -qF '"name": "file"' "$WORK/ehc_req.linux"; then
    ok "  -> uploads go through v2 first, one zip to the v2 address with only the save files that exist"
else
    bad "  -> uploads go through v2 first"; grep -F 'upload/' "$WORK/ehc_req.linux"
fi
eh_cycle "ESO-Hub hourly step when the v2 upload is refused" v2upfail tok-1 0
if grep -F '"name": "file"' "$WORK/ehc_req.linux" | grep -qF '"path": "/upload/5"'; then
    ok "  -> the save files go one per request to the address from the v1 list"
else
    bad "  -> v1 fallback in the hourly step"; grep -F 'upload/' "$WORK/ehc_req.linux"
fi
eh_cycle "ESO-Hub hourly step through the v1 fallback" v2block "" 0
expect "  -> v1 uploads one file per request" "$WORK/ehc_req.linux" '"name": "file"'
if grep -qF '"entries"' "$WORK/ehc_req.linux"; then
    bad "  -> a zip went to a v1 address"; grep -F 'upload/' "$WORK/ehc_req.linux"
else
    ok "  -> without the v2 list, no zip goes to a v1 address"
fi
expect "  -> nothing is downgraded to the older v1 versions" "$WORK/ehc.linux" "loc=1790604761 1792500000 1790604799"
eh_cycle "ESO-Hub hourly step while Cloudflare blocks both APIs" allblock "" 0
expect "  -> skipped with the reason, not a download error" "$WORK/ehc.linux" "notif=Skipped (ESO-Hub server check)"
expect "  -> the reason is shown" "$WORK/ehc.linux" "(v2: HTTP 403 (Cloudflare challenge), v1: HTTP 403 (Cloudflare challenge))"
eh_cycle "ESO-Hub hourly step inside the download cooldown" ok "" 1759299400
expect "  -> the update waits for the cooldown" "$WORK/ehc.linux" "download is on cooldown for 50 more minutes"

eh_mode cfgate
same "ESO-Hub list behind a browser check" ehfetch "$WORK/ehtmp"
expect "  -> reported as the Cloudflare check" "$WORK/lin" "rc=1"
expect "  -> both APIs name it" "$WORK/lin" "blocked=true fail=v2: HTTP 403 (Cloudflare challenge), v1: HTTP 403 (Cloudflare challenge)"
same "ESO-Hub login behind a browser check" ehlogin "Example User" 'p@ss"w\rd:x'
expect "  -> the login says Cloudflare stopped it" "$WORK/lin" "token= blocked=true fail=ESO-Hub's server answered with a Cloudflare check"
eh_mode ok
same "ESO-Hub login with a wrong password" ehlogin "Example User" "not-it"
expect "  -> ESO-Hub's own message is shown" "$WORK/lin" "token= blocked=false fail=ESO-Hub did not accept that username and password (Invalid credentials)"

EHB="$WORK/ehb"
eh_browser() {
    local label="$1" mode="$2" check="$3" good=true; shift 3
    for plat in $(platforms); do
        eh_mode "$mode"; : > "$WORK/eh_requests.log"; : > "$EHM/approved"; : > "$EHB.log.$plat"
        EH_BROWSER_LOG="$EHB.log.$plat" "run_$plat" "$WORK/db" "$@" 2>&1 | sed -E 's/[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}/CODE/g' > "$EHB.$plat"
        cp "$WORK/eh_requests.log" "$EHB.req.$plat"
        [ "$check" = same ] && [ "$plat" != linux ] || continue
        if ! cmp -s "$EHB.linux" "$EHB.$plat" || ! cmp -s "$EHB.log.linux" "$EHB.log.$plat"; then
            good=false; bad "$label ($plat differs from Linux)"
            diff <(cat -v "$EHB.linux" "$EHB.log.linux") <(cat -v "$EHB.$plat" "$EHB.log.$plat") | head -n 10
        fi
    done
    [ "$good" = true ] && ok "$label ($(wc -l < "$EHB.linux" | tr -d ' ') lines)"
}
not_in() {
    local name="$1" file="$2" unwanted="$3"
    if grep -qF -- "$unwanted" "$file"; then bad "$name (found: $unwanted)"; head -n 12 "$file"; else ok "$name"; fi
}
EH_BROWSER=approve eh_browser "ESO-Hub login through the browser" ok same ehcodelogin
expect "  -> ESO-Hub's login page opens with the code" "$EHB.log.linux" "open https://eso-hub.com/en/client-token-login?code=CODE"
expect "  -> the token and the account name come back" "$EHB.linux" "token=tok-code-example user=Example User fail="
expect "  -> the address is shown for a PC where no browser opens" "$EHB.linux" "open this address yourself:"$'\e[0m '$'\e[0;35m''https://eso-hub.com/en/client-token-login?code=CODE'
for plat in $(platforms); do
    if [ -s "$EHB.req.$plat" ] && ! grep -v '"code": "uuid4"' "$EHB.req.$plat" | grep -q . && ! grep -v '"ctype": "application/json"' "$EHB.req.$plat" | grep -q . \
        && ! grep -v '"ua": "ESO-Hub Client v2"' "$EHB.req.$plat" | grep -q .; then
        ok "  -> $plat polls with a UUID v4 as JSON and the client's own headers"
    else
        bad "  -> $plat login polls"; cat "$EHB.req.$plat"
    fi
done
EH_BROWSER=none EH_CODE_SECONDS=3 eh_browser "ESO-Hub login through the browser, never approved" ok same ehcodelogin
expect "  -> the login page still opens" "$EHB.log.linux" "open https://eso-hub.com/en/client-token-login?code=CODE"
expect "  -> stops at the time limit with ESO-Hub's last answer" "$EHB.linux" "fail=ESO-Hub didn't confirm the login within 3 seconds (last answer: HTTP 404, Code not found)"
EH_BROWSER=none EH_CODE_ENTER=1 eh_browser "ESO-Hub login through the browser, Enter pressed" ok same ehcodelogin
expect "  -> stops waiting" "$EHB.linux" "token= user= fail=you stopped waiting"
LTTC_ESOHUB_API="http://127.0.0.1:9" EH_BROWSER=none eh_browser "ESO-Hub login through the browser without a connection" ok same ehcodelogin
expect "  -> no browser opens and the reason is shown" "$EHB.linux" "token= user= fail=no connection to ESO-Hub"
not_in "  -> nothing was opened" "$EHB.log.linux" "open"
eh_mode ok

same "trade history merge summary: new, updated, and size before/after" mergereport "$FIX/LTTC_History.db" "$FIX/incoming_history.txt"
expect "  -> it reports new and updated counts with the size change" "$WORK/lin" "39 updated (9.8 KB -> 9.6 KB)."
LOG_ECHO=1 CURRENT_TIME=1759300000 PRUNE_DAYS=2 same "trade history merge leaves out sales past the history cutoff" mergereport "$FIX/LTTC_History.db" "$FIX/incoming_history.txt"
expect "  -> it logs how many it left out" "$WORK/lin" "LOG INFO Trade history: 24 sales older than 2 days left out, they are past the history cutoff."
expect "  -> only the 16 recent sales are merged" "$WORK/lin" "1 new"$'\033'"[90m, 15 updated"
LOG_ECHO=1 same "trade history merge with no cutoff set" mergereport "$FIX/LTTC_History.db" "$FIX/incoming_history.txt"
not_in "  -> no cutoff line without a cutoff" "$WORK/lin" "left out"
LOG_ECHO=1 CURRENT_TIME=1759300000 PRUNE_DAYS=2 same "shared history leaves out sales past the history cutoff" tplhist "$FIX/LTTC_History.db" "$FIX/template_history.db" 2026.09.30.16.00
expect "  -> it logs how many it left out" "$WORK/lin" "LOG INFO Shared trade history: 2 sales older than 2 days left out, they are past the history cutoff."
not_in "  -> an old template sale does not come back" "$WORK/lin" "@ExampleUser, @TemplateSeller|Second Example Guild|12|"
expect "  -> recent template sales are still added" "$WORK/lin" "|Sold|1500|10|30357|Lockpick|@TemplateBuyer|@TemplateSeller|Template Guild|42|"

echo "Config stores the ESO-Hub token, TTC client ID and account name as plain text"
same "config writes the three values plain, like the official clients keep theirs" plainconf "tok-secret-123" "11111111-2222-4333-8444-555555555555" "@My Account"
expect "  -> the ESO-Hub token is plain" "$WORK/lin" 'EH_USER_TOKEN="tok-secret-123"'
expect "  -> the TTC client ID is plain" "$WORK/lin" 'TTC_CLIENT_ID="11111111-2222-4333-8444-555555555555"'
expect "  -> the account name is plain" "$WORK/lin" 'TARGET_USERNAME="@My Account"'

echo "Version diff coloring (pacman-style old red, new green)"
same "version diff: only the changed part is colored, identical on every platform" vdiff \
    "22700,22800" "80309,80310" "1790604761,1792680868" "2.1.1792349434+dd3b243-1.1,2.1.1792588164+a4c0645-1.1"
expect "  -> the common prefix and suffix stay uncolored" "$WORK/lin" "<ESC>[0m22<ESC>[31m7<ESC>[0m00"
expect "  -> the old digits are red" "$WORK/lin" "<ESC>[31m09<ESC>[0m"
expect "  -> the new digits are green" "$WORK/lin" "<ESC>[92m10<ESC>[0m"
expect "  -> a long id keeps the shared head and tail plain" "$WORK/lin" "2.1.1792<ESC>[31m349434+dd3b243<ESC>[0m-1.1"
expect "  -> and colors only the changed middle green" "$WORK/lin" "2.1.1792<ESC>[92m588164+a4c0645<ESC>[0m-1.1"

echo "TTC price tables (checked at most every 2 hours)"
mkdir -p "$WORK/ttcpt"
printf -- '--Version = 3751\r\nfunction TamrielTradeCentrePrice:LoadPriceTableNA()\r\n' > "$WORK/ttcpt/crlf.lua"
printf -- '--version=12\n' > "$WORK/ttcpt/tight.lua"
printf -- 'function TamrielTradeCentrePrice:LoadPriceTableNA()\n--Version = 99\n' > "$WORK/ttcpt/late.lua"
same "TTC price table version, Windows line endings" ttcver "$WORK/ttcpt/crlf.lua"
expect "  -> read from the --Version line" "$WORK/lin" "v=3751"
same "TTC price table version, no spaces" ttcver "$WORK/ttcpt/tight.lua"
expect "  -> case and spacing do not matter" "$WORK/lin" "v=12"
same "TTC price table version, missing file" ttcver "$WORK/ttcpt/none.lua"
expect "  -> a missing file counts as version 0" "$WORK/lin" "v=0"
mkdir -p "$WORK/ttcbin"
cat > "$WORK/ttcbin/curl" <<'CURLEOF'
#!/bin/sh
printf '%s\n' "$*" >> "$TTC_CURL_LOG"
case "$*" in
    *GetTradeClientVersion*) printf '{"ClientVersion":"4.27.9595.38660","PriceTableVersion":%s,"Message":null}' "$TTC_MOCK_VER" ;;
    *) exit 7 ;;
esac
CURLEOF
chmod +x "$WORK/ttcbin/curl"
export TTC_CURL_LOG="$WORK/ttc_curl.log"
ttc_cycle() {
    local label="$1" lastcheck="$2" srv="$3" localmode="$4" mockver="$5" good=true
    for plat in $(platforms); do
        rm -rf "$WORK/ttccyc"; mkdir -p "$WORK/ttccyc/AddOns/TamrielTradeCentre"
        printf -- '--Version = 3751\r\nfunction TamrielTradeCentrePrice:LoadPriceTableNA()\r\n' > "$WORK/ttccyc/AddOns/TamrielTradeCentre/PriceTableNA.lua"
        printf -- '--Version = 3750\r\nfunction TamrielTradeCentrePrice:LoadPriceTableEU()\r\n' > "$WORK/ttccyc/AddOns/TamrielTradeCentre/PriceTableEU.lua"
        : > "$TTC_CURL_LOG"
        PATH="$WORK/ttcbin:$PATH" TTC_MOCK_VER="$mockver" "run_$plat" "$WORK/db" ttccycle "$WORK/ttccyc" "$lastcheck" "$srv" "$localmode" > "$WORK/ttcc.$plat" 2>&1
        echo "api_calls=$(grep -c GetTradeClientVersion "$TTC_CURL_LOG")" >> "$WORK/ttcc.$plat"
        if [ "$plat" != linux ] && ! cmp -s "$WORK/ttcc.linux" "$WORK/ttcc.$plat"; then
            good=false; bad "$label ($plat differs from Linux)"; diff <(cat -v "$WORK/ttcc.linux") <(cat -v "$WORK/ttcc.$plat") | head -n 10
        fi
    done
    [ "$good" = true ] && ok "$label ($(wc -l < "$WORK/ttcc.linux" | tr -d ' ') lines)"
}
ttc_cycle "TTC check 10 minutes after the last one" 1759299400 1 false 3751
expect "  -> TTC is not asked again" "$WORK/ttcc.linux" "api_calls=0"
expect "  -> the wait is shown" "$WORK/ttcc.linux" "checked 10 min ago and change about once a day."
expect "  -> next check in 110 minutes" "$WORK/ttcc.linux" "Next check in 110 min."
expect "  -> the last check time is kept" "$WORK/ttcc.linux" "notif=TTC NA: Local Version 3751 last_check=1759299400 changed=false"
ttc_cycle "TTC check 1 hour after the last one" 1759296400 1 false 3751
expect "  -> the hourly loop does not ask TTC" "$WORK/ttcc.linux" "api_calls=0"
expect "  -> next check in 60 minutes" "$WORK/ttcc.linux" "Next check in 60 min."
ttc_cycle "TTC check 2 hours after the last one, same version" 1759292800 1 false 3751
expect "  -> TTC is asked once" "$WORK/ttcc.linux" "api_calls=1"
expect "  -> the step says Checking TTC Server" "$WORK/ttcc.linux" "Checking TTC Server..."
expect "  -> the local version comes from PriceTableNA.lua" "$WORK/ttcc.linux" "Local Version (NA):  "$'\e[92m'"3751"
expect "  -> nothing to download" "$WORK/ttcc.linux" "Local PriceTable is up-to-date."
expect "  -> the check time is saved" "$WORK/ttcc.linux" "last_check=1759300000 changed=true"
expect "  -> the status shows the version is current" "$WORK/ttcc.linux" "notif=TTC NA: Local Version 3751 (Up-to-date) last_check="
expect "  -> the server version is kept for later cycles" "$WORK/ttcc.linux" "srv=3751/0"
ttc_cycle "TTC check for both servers, NA has a newer table" 0 3 true 3752
expect "  -> both servers are asked" "$WORK/ttcc.linux" "api_calls=2"
expect "  -> the newer table is found" "$WORK/ttcc.linux" "New TTC Price Table available"
expect "  -> local mode skips the download" "$WORK/ttcc.linux" "[Local Mode] Download Skipped."
expect "  -> both lines say out of date with the server version" "$WORK/ttcc.linux" "notif=TTC NA: Version 3751 [Server Version 3752] (Out-of-date) | TTC EU: Version 3750 [Server Version 3752] (Out-of-date)"
ttc_cycle "TTC check with a clock that went backwards" 1759400000 2 false 3750
expect "  -> a check time in the future does not block checks" "$WORK/ttcc.linux" "api_calls=1"
expect "  -> the status names the EU server only" "$WORK/ttcc.linux" "notif=TTC EU: Local Version 3750 (Up-to-date) last_check="
ttc_cycle "TTC check for both servers, both tables current" 0 3 false 3751
expect "  -> the status lists NA and EU" "$WORK/ttcc.linux" "TTC NA: "
expect "  -> EU has its own line" "$WORK/ttcc.linux" "TTC EU: "
unset TTC_CURL_LOG

echo "Log start: version and platform"
mkdir -p "$WORK/plat/bin"
printf 'NAME="SteamOS"\nPRETTY_NAME="SteamOS"\nID=steamos\n' > "$WORK/plat/os-steamos"
printf 'Jupiter\n' > "$WORK/plat/dmi-deck"
printf 'PRETTY_NAME="CachyOS"\nID=cachyos\n' > "$WORK/plat/os-cachy"
printf 'B550 AORUS ELITE\n' > "$WORK/plat/dmi-pc"
printf '#!/bin/sh\n[ "$1" = "-productVersion" ] && echo 14.5\n' > "$WORK/plat/bin/sw_vers"; chmod +x "$WORK/plat/bin/sw_vers"
run_linux "$WORK/db" platform Linux Linux 2026.10.23.13.30 "$WORK/plat/os-steamos" "$WORK/plat/dmi-deck" > "$WORK/plat/deck" 2>&1
expect "  -> Steam Deck: version, script and system" "$WORK/plat/deck" "Version: 2026.10.23.13.30 (Linux script) | Platform: SteamOS, Steam Deck, $(uname -m), bash "
run_linux "$WORK/db" platform Linux Linux 2026.10.23.13.30 "$WORK/plat/os-cachy" "$WORK/plat/dmi-pc" > "$WORK/plat/pc" 2>&1
expect "  -> desktop PC: no Steam Deck" "$WORK/plat/pc" "Platform: CachyOS, $(uname -m), bash "
run_linux "$WORK/db" platform Linux Linux 2026.10.23.13.30 "$WORK/plat/missing" "$WORK/plat/missing" > "$WORK/plat/bare" 2>&1
expect "  -> no os-release: the kernel version" "$WORK/plat/bare" "Platform: Linux $(uname -r), $(uname -m), bash "
PATH="$WORK/plat/bin:$PATH" run_macos "$WORK/db" platform Darwin macOS 2026.10.23.13.30 "$WORK/plat/os-cachy" "$WORK/plat/dmi-deck" > "$WORK/plat/mac" 2>&1
expect "  -> macOS: version, script and macOS release" "$WORK/plat/mac" "Version: 2026.10.23.13.30 (macOS script) | Platform: macOS 14.5, $(uname -m), bash "
plat_sha=$(sha256sum "$WORK/plat/os-cachy" | cut -d" " -f1)
LTTC_SELF="$WORK/plat/os-cachy" run_linux "$WORK/db" platform Linux Linux 2026.10.23.13.30 "$WORK/plat/os-cachy" "$WORK/plat/dmi-pc" > "$WORK/plat/sha" 2>&1
expect "  -> Linux: ends with the SHA-256 of the running script" "$WORK/plat/sha" ", bash ${BASH_VERSION%%(*} | SHA-256: $plat_sha"
LTTC_SELF="$WORK/plat/os-cachy" PATH="$WORK/plat/bin:$PATH" run_macos "$WORK/db" platform Darwin macOS 2026.10.23.13.30 "$WORK/plat/os-cachy" "$WORK/plat/dmi-deck" > "$WORK/plat/macsha" 2>&1
expect "  -> macOS: ends with the SHA-256 of the running script" "$WORK/plat/macsha" " | SHA-256: $plat_sha"
expect "  -> no script file: SHA-256 unknown" "$WORK/plat/pc" " | SHA-256: unknown"
if [ -n "$PWSH" ]; then
    run_windows "$WORK/db" platform 2026.10.23.13.30 > "$WORK/plat/win" 2>&1
    expect "  -> Windows: version, script and PowerShell" "$WORK/plat/win" "Version: 2026.10.23.13.30 (Windows script) | Platform: "
    run_windows "$WORK/db" platform 2026.10.23.13.30 "$WORK/plat/os-cachy" > "$WORK/plat/winsha" 2>&1
    expect "  -> Windows: ends with the SHA-256 of the running script" "$WORK/plat/winsha" " | SHA-256: $plat_sha"
    expect "  -> Windows: no script file, SHA-256 unknown" "$WORK/plat/win" " | SHA-256: unknown"
fi
for f in linux macos; do
    if grep -q 'write_ttc_log "INFO" "$(platform_summary)"' "src/$f/lib/runtime.sh"; then ok "  -> $f writes it at start"; else bad "  -> $f writes it at start"; fi
done
if grep -q 'Log-Event "INFO" (Get-PlatformSummary)' src/windows/lib/runtime.ps1; then ok "  -> windows writes it at start"; else bad "  -> windows writes it at start"; fi
for f in linux/features/cycle/start.sh macos/features/cycle/start.sh windows/features/cycle/start.ps1; do
    if grep -q 'Script SHA-256: ' "src/$f"; then ok "  -> ${f%%/*} shows the script SHA-256 under the title"; else bad "  -> ${f%%/*} shows the script SHA-256 under the title"; fi
done

echo "Log start: settings, home folder, links"
mkdir -p "$WORK/setf/AddOns/TamrielTradeCentre" "$WORK/setf/AddOns/LibEsoHubPrices" "$WORK/setf/SV"
: > "$WORK/setf/SV/TamrielTradeCentre.lua"; TZ=UTC touch -t 202510010626.40 "$WORK/setf/SV/TamrielTradeCentre.lua"
TZ=UTC same "settings lines: both servers, loop, add-ons found, file date" settings 3 0 false true simple "$WORK/setf/AddOns" "$WORK/setf/SV"
expect "  -> servers, mode, local mode, display and log" "$WORK/lin" "Settings: servers NA + EU | loop every 60 minutes | local mode off | terminal display on | log simple"
expect "  -> the add-ons it found" "$WORK/lin" "| Found: TamrielTradeCentre, LibEsoHubPrices"
expect "  -> when ESO last saved TamrielTradeCentre.lua" "$WORK/lin" "TamrielTradeCentre.lua last saved: 2025-10-01 06:26:40"
TZ=UTC same "settings lines: EU, run once, nothing installed" settings 2 1 true false detailed "$WORK/setf/none" "$WORK/setf/none"
expect "  -> the other settings" "$WORK/lin" "Settings: servers EU | run once | local mode on | terminal display off | log detailed"
expect "  -> no add-ons found" "$WORK/lin" "| Found: none"
expect "  -> no saved file yet" "$WORK/lin" "TamrielTradeCentre.lua last saved: not found"
for f in linux macos; do
    if grep -q 'done < <(settings_summary)' "src/$f/lib/runtime.sh"; then ok "  -> $f writes the settings at start"; else bad "  -> $f writes the settings at start"; fi
done
if grep -q 'foreach ($settingsLine in (Get-SettingsSummary)) { Log-Event "INFO" $settingsLine }' src/windows/lib/runtime.ps1; then ok "  -> windows writes the settings at start"; else bad "  -> windows writes the settings at start"; fi
same "the log shows the home folder as ~" logline /home/someone "Read /home/someone/Documents/Elder Scrolls Online/live/SavedVariables/TamrielTradeCentre.lua"
expect "  -> no user name in shared logs" "$WORK/lin" "[INFO] Read ~/Documents/Elder Scrolls Online/live/SavedVariables/TamrielTradeCentre.lua"
same "the log leaves other folders that contain the home path whole" logline /home/someone "Bazzite /var/home/someone/x, /home/someone2/y, HOME=/home/someone"
expect "  -> only the home folder itself becomes ~" "$WORK/lin" "[INFO] Bazzite /var/home/someone/x, /home/someone2/y, HOME=~"
mkdir -p "$WORK/realhome/Documents"; ln -sfn "$WORK/realhome" "$WORK/linkhome"; realhome="$(cd "$WORK/realhome" && pwd -P)"
same_nix "the log hides the resolved home folder too (Bazzite /home -> /var/home)" logline "$WORK/linkhome" "Read $realhome/Documents/a.lua and $WORK/linkhome/b.lua"
expect "  -> both spellings become ~" "$WORK/lin" "[INFO] Read ~/Documents/a.lua and ~/b.lua"
same_nix "the display state file hides the home folder" uistate "$WORK/linkhome" " \e[90m-> Deleted: $realhome/Temp/a.tmp\e[0m"
expect "  -> no home path in LTTC_Display_State.log" "$WORK/lin" "-> Deleted: ~/Temp/a.tmp"
same_nix "the screen hides the home folder the same way" uiscreen "$WORK/linkhome" " \e[90m-> Deleted: $realhome/Temp/a.tmp\e[0m"
expect "  -> a redraw from the state file matches the first draw" "$WORK/lin" "-> Deleted: ~/Temp/a.tmp"
for f in linux macos; do
    if grep -q 'home_mask_filter >> "$LOG_FILE"' "src/$f/features/cycle/cleanup.sh" && grep -qF 'out_str="$(echo -e "$out_str" | home_mask_filter)"' "src/$f/lib/spinner.sh" && grep -qF '$0 = mask_home($0); if (sf != "") print $0 >> sf' "src/$f/lib/output.sh"; then ok "  -> $f masks deleted-file lines, spinner lines and the screen the same way as the state file"; else bad "  -> $f masks deleted-file lines, spinner lines and the screen the same way as the state file"; fi
done
if grep -qF '$formatted = Hide-HomePath $formatted' src/windows/lib/logging.ps1 && grep -qF '$out = Hide-HomePath "$mark $msg (${el}s)"' src/windows/lib/files.ps1; then ok "  -> windows masks the screen and the display state file the same way"; else bad "  -> windows masks the screen and the display state file the same way"; fi
printf '\033]8;;https://example.com/t\033\\Evermore\033]8;;\033\\ - Bangkorai\n' > "$WORK/link"
for f in linux macos; do
    b=bash; [ "$f" = macos ] && b="$MAC_BASH"
    "$b" -c 'source "src/$1/lib/format.sh"; IFS= read -r l < "$2"; echo -e "$(keep_link_ends "$l")"' _ "$f" "$WORK/link" > "$WORK/link.$f"
    if cmp -s "$WORK/link" "$WORK/link.$f"; then ok "  -> $f keeps 'Evermore' whole after echo -e (link end \\E is not an escape)"; else bad "  -> $f link ends"; cat -v "$WORK/link.$f"; fi
    for g in lib/output.sh features/ttc/upload.sh features/esohub/update.sh; do
        if grep -q 'keep_link_ends' "src/$f/$g"; then ok "  -> $f $g protects link ends"; else bad "  -> $f $g protects link ends"; fi
    done
done

echo "ESO-Hub and HarvestMap status lines"
hm_dir() {
    rm -rf "$WORK/hmc"; mkdir -p "$WORK/hmc/SavedVariables" "$WORK/hmc/Snapshots"
    [ "$1" = none ] && return
    mkdir -p "$WORK/hmc/AddOns/HarvestMapData"
    printf 'HarvestMap_SavedVars={}\n' > "$WORK/hmc/SavedVariables/HarvestMap.lua"
    cp "$WORK/hmc/SavedVariables/HarvestMap.lua" "$WORK/hmc/Snapshots/lttc_hm_main_snapshot.lua"
    if [ "$1" = changed ]; then touch -t 202501010000 "$WORK/hmc/Snapshots/lttc_hm_main_snapshot.lua"; else touch -t 202501010000 "$WORK/hmc/SavedVariables/HarvestMap.lua"; fi
}
hm_dir none
same_nix "HarvestMap status, no HarvestMapData folder" hmcycle "$WORK/hmc" 0
expect "  -> it says not found" "$WORK/lin" "notif=Not Found (Skipped)"
expect "  -> HarvestMap gets its own line, yellow, with the time" "$WORK/lin" " HarvestMap: "$'\e[33m'"Not Found (Skipped)"$'\e[0m'" "$'\e[90m'"(HH:MM)"
hm_dir synced
same_nix "HarvestMap status, nothing new since the last upload" hmcycle "$WORK/hmc" 0
expect "  -> it says no new data" "$WORK/lin" "notif=No New Data"
hm_dir changed
same_nix "HarvestMap status, new data during the download cooldown" hmcycle "$WORK/hmc" 1759299000
expect "  -> it names the new data and the wait" "$WORK/lin" "notif=New Data, Upload Cooldown (43 min)"
expect "  -> the cooldown part is yellow" "$WORK/lin" " HarvestMap: "$'\e[92m'"New Data"$'\e[0m'", "$'\e[33m'"Upload Cooldown (43 min)"
same_nix "HarvestMap status, local mode" hmcycle "$WORK/hmc" 0 true
expect "  -> it says skipped" "$WORK/lin" "notif=Skipped"

echo "TTC status per server"
same "TTC status, NA picked" ttcstatus 1 us.tamrieltradecentre.com up:NA:Uploaded dl:NA:Updated up:EU:Failed loc:NA:3752 srv:NA:3752
expect "  -> NA only, uploaded and updated, with its version" "$WORK/lin" "notif=TTC NA: Data Uploaded, Local Version 3752 (Updated)"
if grep -q "TTC EU" "$WORK/lin"; then bad "  -> EU is left out when only NA is picked"; else ok "  -> EU is left out when only NA is picked"; fi
same "TTC status, EU picked" ttcstatus 2 eu.tamrieltradecentre.com up:EU:NoNew dl:EU:Cooldown loc:EU:3751 srv:EU:3752
expect "  -> EU only, download on cooldown, out of date" "$WORK/lin" "notif=TTC EU: No New Data, Download Cooldown, Version 3751 [Server Version 3752] (Out-of-date)"
expect "  -> the old version and (Out-of-date) are red, the server version green" "$WORK/lin" "Version "$'\e[31m'"3751"$'\e[0m'" [Server Version "$'\e[92m'"3752"$'\e[0m'"] "$'\e[31m'"(Out-of-date)"
expect "  -> the line ends with the time" "$WORK/lin" $'\e[90m'"(HH:MM)"
same "TTC status, both picked" ttcstatus 3 us.tamrieltradecentre.com up:NA:Uploaded up:EU:NoNew dl:NA:Updated loc:NA:3752 srv:NA:3752 loc:EU:3751 srv:EU:3751
expect "  -> NA and EU each get a status" "$WORK/lin" "notif=TTC NA: Data Uploaded, Local Version 3752 (Updated) | TTC EU: No New Data, Local Version 3751 (Up-to-date)"
same "TTC status, a failed upload is not hidden by a download" ttcstatus 3 us.tamrieltradecentre.com up:NA:Failed dl:NA:Updated dl:EU:RateLimit loc:NA:3752 srv:NA:3752 loc:EU:3751 srv:EU:3752
expect "  -> both results are named" "$WORK/lin" "notif=TTC NA: Upload Failed, Local Version 3752 (Updated) | TTC EU: TTC Rate Limit, Version 3751 [Server Version 3752] (Out-of-date)"
same "TTC status, nothing happened" ttcstatus 3 us.tamrieltradecentre.com loc:NA:3751 srv:NA:3751 loc:EU:3751 srv:EU:3751
expect "  -> both servers are up to date" "$WORK/lin" "notif=TTC NA: Local Version 3751 (Up-to-date) | TTC EU: Local Version 3751 (Up-to-date)"
expect "  -> up to date is green" "$WORK/lin" " TTC NA: "$'\e[92m'"Local Version 3751 (Up-to-date)"$'\e[0m'
same "TTC status, the server version is not known yet" ttcstatus 1 us.tamrieltradecentre.com loc:NA:3751
expect "  -> only the local version is shown" "$WORK/lin" "notif=TTC NA: Local Version 3751"
same "TTC status, no price table yet" ttcstatus 1 us.tamrieltradecentre.com
expect "  -> no table is named" "$WORK/lin" "notif=TTC NA: Local Version None"

echo "TTC upload when the game closes"
mkdir -p "$WORK/ttcup"
cat > "$WORK/ttcup/curl" <<'CURLEOF'
#!/bin/sh
printf '%s\n' "$*" >> "$TTC_UP_LOG"
out=""; prev=""
for a in "$@"; do [ "$prev" = "-o" ] && out="$a"; prev="$a"; done
case "$*" in
    *GetTradeClientVersion*) printf '{"ClientVersion":"4.27.0.0","PriceTableVersion":1}'; exit 0 ;;
    *GetGuildID*) body='{"GuildID":4242}' ;;
    *) body="" ;;
esac
if [ "${TTC_STUB_REFUSE_CLIENTEXE:-}" = 1 ]; then
    case "$*" in *"-H ClientVersion: "*Post*) if [ -n "$out" ]; then : > "$out"; printf '404'; else printf '\n404'; fi; exit 0 ;; esac
fi
if [ "${TTC_STUB_REFUSE_WEBCLIENT:-}" = 1 ]; then
    case "$*" in *"-H WebClientVersion: "*Post*) if [ -n "$out" ]; then : > "$out"; printf '404'; else printf '\n404'; fi; exit 0 ;; esac
fi
if [ "${TTC_STUB_BLOCK_NO_UA:-}" = 1 ]; then
    case "$*" in *"-H User-Agent: -H"*"WebClientVersion: "*) if [ -n "$out" ]; then : > "$out"; printf '403'; else printf '\n403'; fi; exit 0 ;; esac
fi
if [ "${TTC_STUB_BLOCK_WEB:-}" = 1 ]; then
    case "$*" in *"WebClientVersion: "*) if [ -n "$out" ]; then : > "$out"; printf '403'; else printf '\n403'; fi; exit 0 ;; esac
fi
if [ -n "$out" ]; then printf '%s' "$body" > "$out"; printf '200'; else printf '%s\n200' "$body"; fi
CURLEOF
chmod +x "$WORK/ttcup/curl"
export TTC_UP_LOG="$WORK/ttc_up.log"
ttc_exit() {
    local label="$1" srv="$2" fresh="$3" good=true delta
    delta=$(( $(date +%s) - 1759300000 + 600 ))
    for plat in $(platforms); do
        rm -rf "$WORK/ttcexit"; mkdir -p "$WORK/ttcexit/SavedVariables" "$WORK/ttcexit/Snapshots"
        if [ "$fresh" = yes ]; then
            awk -v d="$delta" '{ while (match($0, /175[0-9][0-9][0-9][0-9][0-9][0-9][0-9]/)) { $0 = substr($0, 1, RSTART - 1) (substr($0, RSTART, RLENGTH) + d) substr($0, RSTART + RLENGTH) } print }' \
                "$FIX/TamrielTradeCentre_upload.lua" > "$WORK/ttcexit/SavedVariables/TamrielTradeCentre.lua"
        else
            cp "$FIX/TamrielTradeCentre_upload.lua" "$WORK/ttcexit/SavedVariables/TamrielTradeCentre.lua"
            cp "$FIX/TamrielTradeCentre_upload.lua" "$WORK/ttcexit/Snapshots/lttc_ttc_snapshot.lua"
            touch -d "@1759000000" "$WORK/ttcexit/SavedVariables/TamrielTradeCentre.lua" 2>/dev/null || touch -t 202509271000 "$WORK/ttcexit/SavedVariables/TamrielTradeCentre.lua"
        fi
        : > "$TTC_UP_LOG"
        PATH="$WORK/ttcup:$PATH" "run_$plat" "$WORK/db" ttcexit "$WORK/ttcexit" "$srv" > "$WORK/ttce.$plat" 2>&1
        echo "posts=$(grep -c PostAutoRecordedEntry "$TTC_UP_LOG")" >> "$WORK/ttce.$plat"
        echo "sale posts=$(grep -c PostSaleEntry "$TTC_UP_LOG")" >> "$WORK/ttce.$plat"
        echo "sale headers=$(grep PostSaleEntry "$TTC_UP_LOG" | grep -c 'User-Agent: -H Accept: -H ClientVersion: 4.27.0.0 -H ClientID: test-client -H Content-Type: application/json; charset=utf-8')" >> "$WORK/ttce.$plat"
        echo "listing headers=$(grep PostAutoRecordedEntry "$TTC_UP_LOG" | grep -c 'User-Agent: -H Accept: -H ClientVersion: 4.27.0.0 -H ClientID: test-client -H Content-Type: application/json; charset=utf-8')" >> "$WORK/ttce.$plat"
        echo "guild lookups=$(grep -c 'GetGuildID?guildName=' "$TTC_UP_LOG")" >> "$WORK/ttce.$plat"
        echo "web headers=$(grep -c 'WebClientVersion' "$TTC_UP_LOG")" >> "$WORK/ttce.$plat"
        echo "web listing headers=$(grep PostAutoRecordedEntry "$TTC_UP_LOG" | grep -c -- '-H User-Agent: -H Content-Type: application/json; charset=UTF-8 -H WebClientVersion: 3.1.0.0 -H ClientID: test-client')" >> "$WORK/ttce.$plat"
        echo "browser ua=$(grep -c -E -- '-A Mozilla/5\.0 \((X11; Linux [^;]+|Macintosh; Intel Mac OS X 10\.15|Windows NT 10\.0; Win64; x64); rv:160\.0\) Gecko/20100101 Firefox/160\.0' "$TTC_UP_LOG")" >> "$WORK/ttce.$plat"
        echo "web no ua=$(grep 'WebClientVersion: ' "$TTC_UP_LOG" | grep -c -- '-H User-Agent: -H')" >> "$WORK/ttce.$plat"
        echo "browser ua listings=$(grep PostAutoRecordedEntry "$TTC_UP_LOG" | grep -c -E -- '-A Mozilla/5\.0 [^-]+ -H Content-Type: application/json; charset=UTF-8 -H WebClientVersion: 3\.1\.0\.0 -H ClientID: test-client')" >> "$WORK/ttce.$plat"
        if [ "$plat" != linux ] && ! cmp -s "$WORK/ttce.linux" "$WORK/ttce.$plat"; then
            good=false; bad "$label ($plat differs from Linux)"; diff <(cat -v "$WORK/ttce.linux") <(cat -v "$WORK/ttce.$plat") | head -n 10
        fi
    done
    [ "$good" = true ] && ok "$label ($(wc -l < "$WORK/ttce.linux" | tr -d ' ') lines)"
}
export TTC_UPLOAD_METHOD=clientexe
ttc_exit "TTC upload after the game closes, NA and Client.exe (HTTP/1.1 + Guild Sales) picked" 1 yes
unset TTC_UPLOAD_METHOD
expect "  -> the method is shown" "$WORK/ttce.linux" "Upload method: Client.exe (HTTP/1.1 + Guild Sales) (if it fails, WebClient (Listings) runs)"
expect "  -> the reason is shown" "$WORK/ttce.linux" "Game closed. Uploading the TTC listings and sales ESO saved on exit..."
expect "  -> the listings and sales go to NA" "$WORK/ttce.linux" "Upload finished (NA, 3 listings, 2 sales)"
expect "  -> the status names NA" "$WORK/ttce.linux" "TTC NA: "
expect "  -> NA was uploaded" "$WORK/ttce.linux" "Data Uploaded"
expect "  -> one batch is posted" "$WORK/ttce.linux" "posts=1"
expect "  -> one sales batch is posted" "$WORK/ttce.linux" "sale posts=1"
expect "  -> sales go with Client.exe's headers (no user agent, no Accept, ClientVersion, ClientID)" "$WORK/ttce.linux" "sale headers=1"
expect "  -> listings go with the same Client.exe headers" "$WORK/ttce.linux" "listing headers=1"
expect "  -> no web client headers are sent" "$WORK/ttce.linux" "web headers=0"
expect "  -> the save is marked as sent" "$WORK/ttce.linux" "snapshot=yes"
if grep -q "TTC EU" "$WORK/ttce.linux"; then bad "  -> EU is not shown when only NA is picked"; else ok "  -> EU is not shown when only NA is picked"; fi
ttc_exit "TTC upload with no method picked uses WebClient (Listings)" 1 yes
expect "  -> the method is shown" "$WORK/ttce.linux" "Upload method: WebClient (Listings) (if it fails, Client.exe (HTTP/1.1 + Guild Sales) runs)"
expect "  -> the listings go to NA" "$WORK/ttce.linux" "Upload finished (NA, 3 listings, 0 sales)"
expect "  -> no sales are posted" "$WORK/ttce.linux" "sale posts=0"
expect "  -> no Client.exe headers" "$WORK/ttce.linux" "listing headers=0"
if grep -q '^web headers=0' "$WORK/ttce.linux"; then bad "  -> the web client's headers are sent"; else ok "  -> the web client's headers are sent"; fi
expect "  -> listings go with no User-Agent, then the web client's Content-Type, WebClientVersion and ClientID" "$WORK/ttce.linux" "web listing headers=1"
export TTC_STUB_REFUSE_WEBCLIENT=1
ttc_exit "TTC upload when TTC refuses WebClient (Listings)" 1 yes
unset TTC_STUB_REFUSE_WEBCLIENT
expect "  -> Client.exe (HTTP/1.1 + Guild Sales) runs and sends the listings and sales" "$WORK/ttce.linux" "Upload finished (NA, 3 listings, 2 sales)"
expect "  -> the terminal says why" "$WORK/ttce.linux" "[!] WebClient (Listings) failed (TTC refused 1 of 1 batch(es): TTC answered HTTP 404), so Client.exe (HTTP/1.1 + Guild Sales) ran."
expect "  -> NA counts as uploaded" "$WORK/ttce.linux" "Data Uploaded"
expect "  -> a 404 doesn't bring the browser User-Agent" "$WORK/ttce.linux" "browser ua=0"
expect "  -> no User-Agent by default" "$WORK/ttce.linux" "web listing headers=1"
export TTC_STUB_BLOCK_NO_UA=1
ttc_exit "TTC upload when TTC blocks WebClient (Listings) without a User-Agent" 1 yes
unset TTC_STUB_BLOCK_NO_UA
expect "  -> WebClient (Listings) runs again with a browser User-Agent and sends the listings" "$WORK/ttce.linux" "Upload finished (NA, 3 listings, 0 sales)"
expect "  -> the terminal says why" "$WORK/ttce.linux" "so WebClient (Listings) with a browser User-Agent ran."
expect "  -> the first try stops at the 3 guild lookups TTC blocked" "$WORK/ttce.linux" "web no ua=3"
expect "  -> all 6 requests of the retry (3 lookups, the listings, 2 trader checks) carry Firefox 160's User-Agent" "$WORK/ttce.linux" "browser ua=6"
expect "  -> the listings go with the browser User-Agent, then the web client's headers" "$WORK/ttce.linux" "browser ua listings=1"
expect "  -> Client.exe (HTTP/1.1 + Guild Sales) isn't needed" "$WORK/ttce.linux" "sale posts=0"
expect "  -> NA counts as uploaded" "$WORK/ttce.linux" "Data Uploaded"
export TTC_STUB_BLOCK_WEB=1
ttc_exit "TTC upload when TTC blocks WebClient (Listings) with and without a User-Agent" 1 yes
unset TTC_STUB_BLOCK_WEB
expect "  -> Client.exe (HTTP/1.1 + Guild Sales) runs last and sends the listings and sales" "$WORK/ttce.linux" "Upload finished (NA, 3 listings, 2 sales)"
expect "  -> the terminal names both WebClient tries" "$WORK/ttce.linux" ", then WebClient (Listings) with a browser User-Agent failed ("
expect "  -> and the method that ran" "$WORK/ttce.linux" "so Client.exe (HTTP/1.1 + Guild Sales) ran."
export TTC_UPLOAD_METHOD=clientexe TTC_STUB_REFUSE_CLIENTEXE=1
ttc_exit "TTC upload when TTC refuses Client.exe (HTTP/1.1 + Guild Sales)" 1 yes
unset TTC_UPLOAD_METHOD TTC_STUB_REFUSE_CLIENTEXE
expect "  -> WebClient (Listings) runs and sends the listings" "$WORK/ttce.linux" "Upload finished (NA, 3 listings, 0 sales)"
expect "  -> the terminal says why" "$WORK/ttce.linux" "[!] Client.exe (HTTP/1.1 + Guild Sales) failed (TTC refused 1 of 1 batch(es): TTC answered HTTP 404; TTC refused 1 of 1 sales batch(es): TTC answered HTTP 404), so WebClient (Listings) ran."
expect "  -> NA counts as uploaded" "$WORK/ttce.linux" "Data Uploaded"
expect "  -> the save is marked as sent" "$WORK/ttce.linux" "snapshot=yes"
export TTC_UPLOAD_METHOD=clientexe
ttc_exit "TTC upload after the game closes, both servers and Client.exe (HTTP/1.1 + Guild Sales) picked" 3 yes
unset TTC_UPLOAD_METHOD
expect "  -> NA gets the NA listings and sales" "$WORK/ttce.linux" "Upload finished (NA, 3 listings, 2 sales)"
expect "  -> EU has its own status line" "$WORK/ttce.linux" "TTC EU: "
ttc_exit "TTC upload after the game closes, nothing new since the last upload" 1 no
expect "  -> nothing is sent" "$WORK/ttce.linux" "posts=0"
expect "  -> no sales are sent" "$WORK/ttce.linux" "sale posts=0"
if grep -q "Game closed" "$WORK/ttce.linux"; then bad "  -> it closes without a message"; else ok "  -> it closes without a message"; fi
ttc_saved() {
    local label="$1" srv="$2" fresh="$3" settle="$4" tried="${5:-}" good=true delta now
    delta=$(( $(date +%s) - 1759300000 + 600 ))
    for plat in $(platforms); do
        rm -rf "$WORK/ttcsaved"; mkdir -p "$WORK/ttcsaved/SavedVariables" "$WORK/ttcsaved/Snapshots" "$WORK/ttcsaved/Database"
        now=$(date +%s)
        printf '111\t%s\t%s\n222\t%s\t%s\n' $((now - 300000)) $((now - 100000)) $((now - 150000)) $((now - 200000)) > "$WORK/ttcsaved/Database/LTTC_TTC_Uploaded_NA.txt"
        if [ "$fresh" = yes ]; then
            awk -v d="$delta" '{ while (match($0, /175[0-9][0-9][0-9][0-9][0-9][0-9][0-9]/)) { $0 = substr($0, 1, RSTART - 1) (substr($0, RSTART, RLENGTH) + d) substr($0, RSTART + RLENGTH) } print }' \
                "$FIX/TamrielTradeCentre_upload.lua" > "$WORK/ttcsaved/SavedVariables/TamrielTradeCentre.lua"
        else
            cp "$FIX/TamrielTradeCentre_upload.lua" "$WORK/ttcsaved/SavedVariables/TamrielTradeCentre.lua"
            cp "$FIX/TamrielTradeCentre_upload.lua" "$WORK/ttcsaved/Snapshots/lttc_ttc_snapshot.lua"
            touch -d "@1759000000" "$WORK/ttcsaved/SavedVariables/TamrielTradeCentre.lua" 2>/dev/null || touch -t 202509271000 "$WORK/ttcsaved/SavedVariables/TamrielTradeCentre.lua"
        fi
        : > "$TTC_UP_LOG"
        PATH="$WORK/ttcup:$PATH" "run_$plat" "$WORK/db" ttcsaved "$WORK/ttcsaved" "$srv" "$settle" "$tried" > "$WORK/ttcs.$plat" 2>&1
        echo "posts=$(grep -c PostAutoRecordedEntry "$TTC_UP_LOG")" >> "$WORK/ttcs.$plat"
        echo "sale posts=$(grep -c PostSaleEntry "$TTC_UP_LOG")" >> "$WORK/ttcs.$plat"
        echo "cache keeps a row TTC accepted 28 hours ago=$(grep -c '^111	' "$WORK/ttcsaved/Database/LTTC_TTC_Uploaded_NA.txt")" >> "$WORK/ttcs.$plat"
        echo "cache keeps a row TTC accepted 56 hours ago=$(grep -c '^222	' "$WORK/ttcsaved/Database/LTTC_TTC_Uploaded_NA.txt")" >> "$WORK/ttcs.$plat"
        if [ "$plat" != linux ] && ! cmp -s "$WORK/ttcs.linux" "$WORK/ttcs.$plat"; then
            good=false; bad "$label ($plat differs from Linux)"; diff <(cat -v "$WORK/ttcs.linux") <(cat -v "$WORK/ttcs.$plat") | head -n 10
        fi
    done
    [ "$good" = true ] && ok "$label ($(wc -l < "$WORK/ttcs.linux" | tr -d ' ') lines)"
}
export TTC_UPLOAD_METHOD=clientexe
ttc_saved "TTC upload when ESO saves during the countdown (/reloadui, logout)" 1 yes 0
expect "  -> the reason is shown" "$WORK/ttcs.linux" "ESO saved TamrielTradeCentre.lua. Uploading the new TTC listings and sales now..."
expect "  -> it runs without waiting for the hour or the game to close" "$WORK/ttcs.linux" "ran=yes"
expect "  -> the listings and sales go to NA" "$WORK/ttcs.linux" "Upload finished (NA, 3 listings, 2 sales)"
expect "  -> one batch is posted" "$WORK/ttcs.linux" "posts=1"
expect "  -> one sales batch is posted" "$WORK/ttcs.linux" "sale posts=1"
expect "  -> the save is marked as sent" "$WORK/ttcs.linux" "snapshot=yes"
expect "  -> the same save is not uploaded twice" "$WORK/ttcs.linux" "again=no"
expect "  -> the cache keeps what TTC accepted under 48 hours ago" "$WORK/ttcs.linux" "cache keeps a row TTC accepted 28 hours ago=1"
expect "  -> the cache drops what TTC accepted over 48 hours ago" "$WORK/ttcs.linux" "cache keeps a row TTC accepted 56 hours ago=0"
ttc_saved "TTC upload waits while ESO is still writing the file" 1 yes 600
expect "  -> it waits for the next check" "$WORK/ttcs.linux" "ran=no"
expect "  -> nothing is sent yet" "$WORK/ttcs.linux" "posts=0"
ttc_saved "TTC upload after a failed try waits for the next save" 1 yes 0 tried
expect "  -> it does not retry the same save" "$WORK/ttcs.linux" "ran=no"
expect "  -> nothing is sent" "$WORK/ttcs.linux" "posts=0"
ttc_saved "TTC upload when the save holds nothing new since the last upload" 1 no 0
expect "  -> it stays quiet" "$WORK/ttcs.linux" "ran=no"
expect "  -> nothing is sent" "$WORK/ttcs.linux" "posts=0"
if grep -q "ESO saved" "$WORK/ttcs.linux"; then bad "  -> no message"; else ok "  -> no message"; fi
unset TTC_UPLOAD_METHOD
for f in src/linux/features/cycle/countdown.sh src/macos/features/cycle/countdown.sh; do
    if [ "$(grep -c 'ttc_saved_upload' "$f")" = 4 ]; then ok "$(basename "$(dirname "$(dirname "$(dirname "$f")")")") countdown checks the save in all 4 loops"; else bad "$f save checks ($(grep -c 'ttc_saved_upload' "$f"))"; fi
done
if [ "$(grep -c 'Invoke-TTCSavedUpload' src/windows/features/cycle/countdown.ps1)" = 4 ]; then ok "windows countdown checks the save in all 4 loops"; else bad "windows countdown save checks"; fi
unset TTC_UP_LOG

echo "APH-OnManager data from GitHub (an hour after each data refresh)"
AOM_MAC_PATH="$MAC_PATH"
mac_awk="$(PATH="$MAC_PATH:$PATH" command -v awk)"
if [ "$(uname)" = Linux ] && [ -n "$mac_awk" ] && [ "$mac_awk" != "$(command -v awk)" ]; then
    mkdir -p "$WORK/macawk"
    printf '#!/bin/sh\n[ "$LC_ALL" = C ] && LC_ALL=C.UTF-8 && export LC_ALL\nexec "%s" "$@"\n' "$mac_awk" > "$WORK/macawk/awk"
    chmod +x "$WORK/macawk/awk"
    AOM_MAC_PATH="$WORK/macawk:$MAC_PATH"
fi
same_slots() {
    local good=true
    run_linux "$WORK/db" aomslots "$@" > "$WORK/lin" 2> "$WORK/lin.err"
    MAC_PATH="$AOM_MAC_PATH" run_macos "$WORK/db" aomslots "$@" > "$WORK/mac" 2> "$WORK/mac.err"
    compare "APH-OnManager check times" mac macOS || good=false
    if [ -n "$PWSH" ]; then run_windows "$WORK/db" aomslots "$@" > "$WORK/win" 2> "$WORK/win.err"; compare "APH-OnManager check times" win Windows || good=false; fi
    [ "$good" = true ] && ok "APH-OnManager check times ($(wc -l < "$WORK/lin" | tr -d ' ') lines)"
}
same_slots 1761004800 1761008759 1761008760 1761026040 1761078480 1761090000
expect "  -> before the first check of the day, the last one was yesterday at 20:18 UTC" "$WORK/lin" "1761004800 -> 1760991480 1761008760 wait=1 h 6 min"
expect "  -> the first check is at 01:06 UTC, an hour after the 00:06 refresh" "$WORK/lin" "1761008760 -> 1761008760 1761026040 wait=4 h 48 min"
expect "  -> the checks stay 4 h 48 min apart" "$WORK/lin" "1761026040 -> 1761026040 1761043320"
expect "  -> after 20:18 UTC the next check waits for the next day" "$WORK/lin" "1761090000 -> 1761077880 1761095160 wait=1 h 26 min"

AOM_HEAD=$'--[[\n    Copyright \xc2\xa9 2026 @APHONlC. All rights reserved.\n]]\n\nlocal AoM = APHOnManagerCore\n'
aom_table() { printf '%sAoM.%s = AoM.CreateKnownTable([==[\n%s]==])\n' "$AOM_HEAD" "$1" "$2"; }
aom_dict() { printf '%sAoM.%s = {\n%s}\n' "$AOM_HEAD" "$1" "$2"; }
GHM="$WORK/ghmock"; mkdir -p "$GHM/data"
aom_table KnownAddonVersions $'Alpha\t5\t1.5\t100\t101050\nbeta\t3\t1.3\t101\t101050\nBeta\t2\t1.2\t102\t101050\nGamma\t1\t1.0\t103\t101050\n' > "$GHM/data/KnownAddonVersions.lua"
aom_dict SuggestedCategories $'\t["Alpha"] = "Utility Mods",\n\t["Delta"] = "Combat Mods",\n' > "$GHM/data/SuggestedCategories.lua"
aom_table KnownLibraries $'LibOne\t3\t3.0\t200\t101050\tLibOne\tLibOne\n' > "$GHM/data/KnownLibraries.lua"
aom_table KnownConsoleAddons "$(for i in 01 02 03 04 05 06 07 08 09 10; do printf 'Console%s\t\tVersion 1.%s\t101050 101051\tConsole %s\tExample\t00000000-0000-0000-0000-0000000000%s\n' "$i" "$i" "$i" "$i"; done)
" > "$GHM/data/KnownConsoleAddons.lua"
for t in KnownAddonDependencies KnownConsoleLibraries KnownConsoleAddonDependencies ConsoleSuggestedCategories; do aom_table "$t" "" > "$GHM/data/$t.lua"; done
python3 tests/lib/mock_github.py "$GHM" "$WORK/ghport" "$WORK/gh_requests.log" &
GH_MOCK_PID=$!
for _ in 1 2 3 4 5 6 7 8 9 10; do [ -s "$WORK/ghport" ] && break; sleep 0.3; done
GHPORT="$(cat "$WORK/ghport" 2>/dev/null)"
export LTTC_AOM_API="http://127.0.0.1:$GHPORT" LTTC_AOM_RAW="http://127.0.0.1:$GHPORT"
gh_mode() { echo "$1" > "$GHM/mode"; }
aom_setup_mixed() {
    local d="$1/AddOns/APH-OnManager/DATA"; mkdir -p "$d"
    { printf '\xef\xbb\xbf'; aom_table KnownAddonVersions $'Alpha\t4\t1.4\t100\t101050\nGamma\t2\t1.1\t103\t101050\nZeta\t1\t1.0\t104\t101050\n' | sed 's/$/\r/'; } > "$d/KnownAddonVersions.lua"
    aom_dict SuggestedCategories $'\t["Alpha"] = "Misc",\n' > "$d/SuggestedCategories.lua"
    cp "$GHM/data/KnownLibraries.lua" "$d/KnownLibraries.lua"
    aom_table KnownConsoleAddons "" > "$d/KnownConsoleAddons.lua"
}
aom_setup_same() { mkdir -p "$1/AddOns/APH-OnManager/DATA"; cp "$GHM/data/"*.lua "$1/AddOns/APH-OnManager/DATA/"; }
aom_setup_linked() { mkdir -p "$1/AddOns" "$1/Source/DATA"; cp "$GHM/data/KnownLibraries.lua" "$1/Source/DATA/"; ln -s "$1/Source" "$1/AddOns/APH-OnManager"; }
aom_cycle() {
    local label="$1" setup="$2" now="$3" last="$4" good=true
    shift 4
    for plat in $(platforms); do
        rm -rf "$WORK/aomcyc"; mkdir -p "$WORK/aomcyc"; "$setup" "$WORK/aomcyc"
        : > "$WORK/gh_requests.log"
        if [ "$plat" = macos ]; then
            MAC_PATH="$AOM_MAC_PATH" run_macos "$WORK/db" aomcycle "$WORK/aomcyc" "$now" "$last" "$@" > "$WORK/aomc.$plat" 2>&1
        else
            "run_$plat" "$WORK/db" aomcycle "$WORK/aomcyc" "$now" "$last" "$@" > "$WORK/aomc.$plat" 2>&1
        fi
        printf 'requests: runs=%s commit=%s data_at_commit=%s data_at_main=%s accept=%s\n' \
            "$(grep -c '/actions/runs"' "$WORK/gh_requests.log")" "$(grep -c '/commits/main"' "$WORK/gh_requests.log")" \
            "$(grep -c '/0123456789abcdef0123456789abcdef01234567/DATA/' "$WORK/gh_requests.log")" \
            "$(grep -c '/main/DATA/' "$WORK/gh_requests.log")" "$(grep -c '"accept": "application/vnd.github+json"' "$WORK/gh_requests.log")" >> "$WORK/aomc.$plat"
        if [ "$plat" != linux ] && ! cmp -s "$WORK/aomc.linux" "$WORK/aomc.$plat"; then
            good=false; bad "$label ($plat differs from Linux)"; diff <(cat -v "$WORK/aomc.linux") <(cat -v "$WORK/aomc.$plat") | head -n 10
        fi
    done
    [ "$good" = true ] && ok "$label ($(wc -l < "$WORK/aomc.linux" | tr -d ' ') lines)"
}
gh_mode ok
aom_cycle "APH-OnManager data checked 17 minutes ago" aom_setup_mixed 1761010000 1761009000
expect "  -> GitHub is not asked again" "$WORK/aomc.linux" "requests: runs=0 commit=0 data_at_commit=0 data_at_main=0 accept=0"
expect "  -> the wait shows when the next check is" "$WORK/aomc.linux" "Checked 17 min ago. Next check in 4 h 28 min, an hour after the next data refresh."
expect "  -> the last check time is kept" "$WORK/aomc.linux" "notif= last_sync=1761009000 changed=false"
aom_cycle "APH-OnManager data after the 01:06 UTC check time" aom_setup_mixed 1761010000 1761008759
expect "  -> the tables come from the latest commit" "$WORK/aomc.linux" "requests: runs=1 commit=1 data_at_commit=8 data_at_main=0 accept=2"
expect "  -> a newer version replaces the old one" "$WORK/aomc.linux" "Alpha: 4 (1.4) -> 5 (1.5)"
expect_text "  -> both case variants of a new name are added, upper case first" "$WORK/aomc.linux" $'Alpha\t5\t1.5\t100\t101050\nBeta\t2\t1.2\t102\t101050\nbeta\t3\t1.3\t101\t101050\nGamma\t2\t1.1\t103\t101050\nZeta\t1\t1.0\t104\t101050\n]==])'
expect "  -> a value without a version is replaced" "$WORK/aomc.linux" 'Alpha: "Misc" -> "Utility Mods"'
expect_text "  -> the line endings and the BOM are cleaned up" "$WORK/aomc.linux" $'== KnownAddonVersions.lua\n--[['
expect "  -> long lists stop after 8 lines" "$WORK/aomc.linux" "... and 2 more (see the log)"
expect "  -> tables you do not have are not added" "$WORK/aomc.linux" "notif=Updated (3) last_sync=1761010000 changed=true temp_left=0"
if grep -q '== KnownConsoleLibraries.lua' "$WORK/aomc.linux"; then bad "  -> a table that is not installed was created"; else ok "  -> only installed tables are written"; fi
aom_cycle "APH-OnManager data that matches GitHub in a different order" aom_setup_same 1761010000 0
expect "  -> nothing is rewritten for order alone" "$WORK/aomc.linux" "No changes detected."
expect_text "  -> the file keeps its order" "$WORK/aomc.linux" $'beta\t3\t1.3\t101\t101050\nBeta\t2\t1.2\t102\t101050\n'
expect "  -> the check time is saved" "$WORK/aomc.linux" "notif=Up-to-date last_sync=1761010000 changed=true temp_left=0"
gh_mode refreshing
aom_cycle "APH-OnManager data while a refresh is running" aom_setup_mixed 1761010000 0
expect "  -> nothing is downloaded" "$WORK/aomc.linux" "requests: runs=1 commit=0 data_at_commit=0 data_at_main=0 accept=1"
expect "  -> the check waits for the next cycle" "$WORK/aomc.linux" "notif=Waiting For Refresh last_sync=0 changed=false temp_left=0"
gh_mode rawfail
aom_cycle "APH-OnManager data when one table cannot be downloaded" aom_setup_mixed 1761010000 0
expect "  -> no table is changed" "$WORK/aomc.linux" "Nothing was changed."
expect "  -> the check is tried again next cycle" "$WORK/aomc.linux" "notif=Download Failed last_sync=0 changed=false temp_left=0"
gh_mode apidown
aom_cycle "APH-OnManager data when the GitHub API is down, clock went backwards" aom_setup_mixed 1761010000 1761100000
expect "  -> the tables come from the main branch" "$WORK/aomc.linux" "requests: runs=1 commit=1 data_at_commit=0 data_at_main=8 accept=2"
expect "  -> the tables are still merged" "$WORK/aomc.linux" "notif=Updated (3) last_sync=1761010000"
gh_mode ok
aom_cycle "APH-OnManager installed as a linked folder" aom_setup_linked 1761010000 0
expect "  -> its data is left alone" "$WORK/aomc.linux" "APH-OnManager is a linked folder, so its data is left as it is."
expect "  -> GitHub is not asked" "$WORK/aomc.linux" "requests: runs=0 commit=0 data_at_commit=0 data_at_main=0 accept=0"
aom_ask() {
    local label="$1" dir="$2" good=true
    run_linux "$WORK/db" aomask "$dir" > "$WORK/lin" 2> "$WORK/lin.err"
    MAC_PATH="$AOM_MAC_PATH" run_macos "$WORK/db" aomask "$dir" > "$WORK/mac" 2> "$WORK/mac.err"
    compare "$label" mac macOS || good=false
    if [ -n "$PWSH" ]; then run_windows "$WORK/db" aomask "$dir" > "$WORK/win" 2> "$WORK/win.err"; compare "$label" win Windows || good=false; fi
    [ "$good" = true ] && ok "$label ($(wc -l < "$WORK/lin" | tr -d ' ') lines)"
}
rm -rf "$WORK/aomask"; mkdir -p "$WORK/aomask/with/APH-OnManager/DATA" "$WORK/aomask/without/LibFoo"
aom_ask "setup question when APH-OnManager is installed" "$WORK/aomask/with"
expect "  -> APH-OnManager is found" "$WORK/lin" "installed=yes"
expect "  -> the question says what it keeps up to date" "$WORK/lin" "(Its lists of add-on versions, libraries, dependencies and categories)"
expect "  -> Enter means Yes" "$WORK/lin" "answer '' -> true"
expect "  -> 2 means No" "$WORK/lin" "answer '2' -> false"
expect "  -> anything else means Yes" "$WORK/lin" "answer 'x' -> true"
aom_ask "setup question when APH-OnManager is not installed" "$WORK/aomask/without"
expect "  -> the question is skipped" "$WORK/lin" "installed=no"
aom_cycle "APH-OnManager data updates turned off" aom_setup_mixed 1761010000 0 false
if grep -q "Updating APH-OnManager" "$WORK/aomc.linux"; then bad "  -> the section is shown"; else ok "  -> the section is left out"; fi
expect "  -> GitHub is not asked and nothing changes" "$WORK/aomc.linux" "requests: runs=0 commit=0 data_at_commit=0 data_at_main=0 accept=0"
expect "  -> the answer is kept" "$WORK/aomc.linux" "aom_data_updates=false asked=false"
aom_cycle "APH-OnManager found by a hidden run before anyone answered" aom_setup_mixed 1761010000 0 unset cannot 2
expect "  -> it says how to answer" "$WORK/aomc.linux" "APH-OnManager was found. Start the updater in a terminal to choose whether to keep its data up to date."
if grep -q "Keep its add-on data up to date?" "$WORK/aomc.linux"; then bad "  -> a hidden run asked the question"; else ok "  -> a hidden run never asks"; fi
expect "  -> nothing is downloaded or saved" "$WORK/aomc.linux" "notif= last_sync=0 changed=false temp_left=0"
expect "  -> GitHub is not asked" "$WORK/aomc.linux" "requests: runs=0 commit=0 data_at_commit=0 data_at_main=0 accept=0"
expect "  -> the answer stays open" "$WORK/aomc.linux" "aom_data_updates= asked=true"
aom_cycle "APH-OnManager found later, the player answers Yes" aom_setup_mixed 1761010000 0 unset 1
expect "  -> the question is shown" "$WORK/aomc.linux" "APH-OnManager is in your AddOns folder. Keep its add-on data up to date?"
expect "  -> the data is updated in the same cycle" "$WORK/aomc.linux" "notif=Updated (3) last_sync=1761010000 changed=true temp_left=0"
expect "  -> the answer is saved" "$WORK/aomc.linux" "aom_data_updates=true asked=true"
aom_cycle "APH-OnManager found later, the player presses Enter" aom_setup_mixed 1761010000 0 unset enter
expect "  -> Enter means Yes" "$WORK/aomc.linux" "aom_data_updates=true asked=true"
aom_cycle "APH-OnManager found later, the player answers No" aom_setup_mixed 1761010000 0 unset 2 2
expect "  -> it says how to change it" "$WORK/aomc.linux" "APH-OnManager's data won't be updated. Run the updater with --setup to change this."
expect "  -> the answer is saved and nothing is downloaded" "$WORK/aomc.linux" "notif= last_sync=0 changed=true temp_left=0"
expect "  -> GitHub is not asked" "$WORK/aomc.linux" "requests: runs=0 commit=0 data_at_commit=0 data_at_main=0 accept=0"
if [ "$(grep -c 'Keep its add-on data up to date?' "$WORK/aomc.linux")" = 1 ]; then ok "  -> it is asked once, the next cycle stays quiet"; else bad "  -> it is asked once, the next cycle stays quiet"; fi
expect "  -> the answer is No" "$WORK/aomc.linux" "aom_data_updates=false asked=true"
aom_cycle "APH-OnManager found later, nobody answers" aom_setup_mixed 1761010000 0 unset timeout 2
expect "  -> the data is left as it is" "$WORK/aomc.linux" "No answer, so APH-OnManager's data is left as it is. The updater asks again the next time it starts."
expect "  -> the next cycle does not ask again" "$WORK/aomc.linux" "APH-OnManager's data is left as it is until you answer. The updater asks again the next time it starts."
if [ "$(grep -c 'Keep its add-on data up to date?' "$WORK/aomc.linux")" = 1 ]; then ok "  -> it waited once"; else bad "  -> it waited once"; fi
expect "  -> nothing is saved" "$WORK/aomc.linux" "notif= last_sync=0 changed=false temp_left=0"
expect "  -> the answer stays open" "$WORK/aomc.linux" "aom_data_updates= asked=true"
aom_cycle "APH-OnManager as a linked folder before anyone answered" aom_setup_linked 1761010000 0 unset 1
if grep -q "Keep its add-on data up to date?" "$WORK/aomc.linux"; then bad "  -> a linked folder asked the question"; else ok "  -> a linked folder is not asked about"; fi
unset LTTC_AOM_API LTTC_AOM_RAW

echo "Steam launch options"
steam_vdf() {
    printf '"UserLocalConfigStore"\n{\n\t"apps"\n\t{\n\t\t"306130"\n\t\t{\n\t\t\t"LastPlayed"\t\t"1"\n\t\t\t"LaunchOptions"\t\t"%s"\n\t\t}\n\t}\n}\n' "$1" > "$WORK/localconfig.vdf"
}
for plat in linux macos; do
    python3 - "src/$plat/features/setup/wizard.sh" "$WORK/inject_$plat.pl" <<'PYEOF2'
import re, sys
m = re.search(r"if perl -pi\.bak -e '(.*?)' \"\$conf\"", open(sys.argv[1], encoding="utf-8").read(), re.S)
open(sys.argv[2], "w", encoding="utf-8").write(m.group(1))
PYEOF2
done
LIN_LAUNCH="env -u LD_PRELOAD -u STEAM_LD_PRELOAD alacritty -e '/home/example/Documents/Linux_Tamriel_Trade_Center/Linux_Tamriel_Trade_Center.sh' --both --loop --steam & %command%"
steam_vdf "WINEDLLOVERRIDES=dxgi.dll=n,b %COMMAND% $LIN_LAUNCH"
LAUNCH_STR="$LIN_LAUNCH" perl -pi -e "$(cat "$WORK/inject_linux.pl")" "$WORK/localconfig.vdf"
LAUNCH_STR="$LIN_LAUNCH" perl -pi -e "$(cat "$WORK/inject_linux.pl")" "$WORK/localconfig.vdf"
expect "Linux: an earlier bad merge is repaired and your own options stay after the updater" "$WORK/localconfig.vdf" "\"LaunchOptions\"		\"env -u LD_PRELOAD -u STEAM_LD_PRELOAD alacritty -e '/home/example/Documents/Linux_Tamriel_Trade_Center/Linux_Tamriel_Trade_Center.sh' --both --loop --steam & WINEDLLOVERRIDES=dxgi.dll=n,b %COMMAND%\""
steam_vdf "-nosplash"
LAUNCH_STR="$LIN_LAUNCH" perl -pi -e "$(cat "$WORK/inject_linux.pl")" "$WORK/localconfig.vdf"
expect "Linux: options without %command% are kept as game arguments" "$WORK/localconfig.vdf" "--steam & %command% -nosplash\""
MAC_LAUNCH="osascript -e 'tell application \"Terminal\" to do script \"\\\"/Users/example/Documents/Unix_Tamriel_Trade_Center/macOS_Tamriel_Trade_Center.sh\\\" --both --loop --steam\"' & %command%"
steam_vdf "mangohud %command%"
LAUNCH_STR="$MAC_LAUNCH" perl -pi -e "$(cat "$WORK/inject_macos.pl")" "$WORK/localconfig.vdf"
LAUNCH_STR="$MAC_LAUNCH" perl -pi -e "$(cat "$WORK/inject_macos.pl")" "$WORK/localconfig.vdf"
if [ "$(grep -o 'osascript' "$WORK/localconfig.vdf" | wc -l | tr -d ' ')" = 1 ] && grep -q "' & mangohud %command%\"" "$WORK/localconfig.vdf"; then
    ok "macOS: running setup twice keeps one launcher before your own options"
else
    bad "macOS launch options"; grep LaunchOptions "$WORK/localconfig.vdf"
fi
if [ -n "$PWSH" ]; then
    cat > "$WORK/launch.ps1" <<'PSEOF'
param($wiz)
$src = Get-Content -Raw $wiz; Invoke-Expression ([regex]::Match($src, "(?s)function Merge-LaunchOptions.*?\n}\n").Value)
$ls = 'cmd /c start \"\" \"C:\\Users\\example\\Documents\\Windows_Tamriel_Trade_Center\\Windows_Tamriel_Trade_Center.bat\" --both --loop --steam & %command%'
$once = Merge-LaunchOptions '-dx11 %COMMAND%' $ls
$twice = Merge-LaunchOptions $once $ls
[Console]::Out.Write("$twice`n")
PSEOF
    "$PWSH" -NoProfile -File "$WORK/launch.ps1" src/windows/features/setup/wizard.ps1 > "$WORK/launch.out" 2>&1
    if [ "$(grep -o 'cmd /c start' "$WORK/launch.out" | wc -l | tr -d ' ')" = 1 ] && grep -q -- '--steam & -dx11 %COMMAND%' "$WORK/launch.out"; then ok "Windows: running setup twice keeps one launcher before your own options"; else bad "Windows launch options"; cat "$WORK/launch.out"; fi
fi

echo
echo "$pass passed, $fail failed$( [ "$skip" -gt 0 ] && echo ", $skip without a Windows comparison")"
[ "$fail" -eq 0 ]
