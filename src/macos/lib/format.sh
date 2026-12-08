version_diff() {
    local old="$1" new="$2" no nn min pre=0 suf=0
    no=${#old}; nn=${#new}; min=$no; [ "$nn" -lt "$min" ] && min=$nn
    while [ "$pre" -lt "$min" ] && [ "${old:pre:1}" = "${new:pre:1}" ]; do pre=$((pre + 1)); done
    while [ "$suf" -lt $((min - pre)) ] && [ "${old:$((no - 1 - suf)):1}" = "${new:$((nn - 1 - suf)):1}" ]; do suf=$((suf + 1)); done
    local opre="${old:0:pre}" omid="${old:pre:$((no - pre - suf))}" osuf="${old:$((no - suf))}" nmid="${new:pre:$((nn - pre - suf))}"
    printf '\e[0m%s\e[31m%s\e[0m%s \e[90m->\e[0m \e[0m%s\e[92m%s\e[0m%s' "$opre" "$omid" "$osuf" "$opre" "$nmid" "$osuf"
}

age_short() {
    local s="$1"
    [ "$s" -lt 0 ] 2>/dev/null && s=0
    if [ "$s" -ge 86400 ]; then echo "$((s / 86400))d $(((s % 86400) / 3600))h"
    elif [ "$s" -ge 3600 ]; then echo "$((s / 3600))h $(((s % 3600) / 60))m"
    elif [ "$s" -ge 60 ]; then echo "$((s / 60))m"
    else echo "${s}s"; fi
}

size_human() {
    local b="$1"
    if [ "$b" -ge 1048576 ]; then printf '%d.%d MB' "$((b / 1048576))" "$(((b % 1048576) * 10 / 1048576))"
    elif [ "$b" -ge 1024 ]; then printf '%d.%d KB' "$((b / 1024))" "$(((b % 1024) * 10 / 1024))"
    else printf '%d B' "$b"; fi
}

count_history_uids() {
    awk -F'|' '
    $1 == "HISTORY" {
        if ($NF ~ /^[0-9]+$/) src = $(NF - 1); else src = $NF
        if (src ~ /^(Unknown|\[Unknown\])$/ || src == "") src = "TTC"
        u = $6 "|" $3 "|" $4 "|" $5 "|" src
        if (!(u in seen)) { seen[u] = 1; c++ }
    }
    END { print c + 0 }
    ' "$1" 2>/dev/null
}

keep_link_ends() {
    local st=$'\033\\' st2=$'\033\\\\' out
    out=${1//"$st"/"$st2"}
    printf '%s' "$out"
}

status_clock() { date +%H:%M; }

status_color() {
    case "$1" in
        *Failed*|*Error*|*Blocked*) printf '%s' '\e[31m' ;;
        *Cooldown*|*"Rate Limit"*|Skipped*|*Skipped\)|Out-of-date) printf '%s' '\e[33m' ;;
        *) printf '%s' '\e[92m' ;;
    esac
}

status_line() {
    local line="" part rest="$2"
    while [ -n "$rest" ]; do
        part="${rest%%, *}"
        if [ "$part" = "$rest" ]; then rest=""; else rest="${rest#*, }"; fi
        line="${line:+$line\e[0m, }$(status_color "$part")$part"
    done
    ui_echo " $1: $line\e[0m \e[90m($(status_clock))\e[0m\n"
}

sent_lines_format() {
    local z off
    z="$(date +%z)"
    off=$(( (10#${z:1:2} * 3600 + 10#${z:3:2} * 60) ))
    [ "${z:0:1}" = "-" ] && off=$((-off))
    printf '%s\n' "$1" | sort -s -t "$(printf '\t')" -k1,1n | awk -F '\t' -v now="$2" -v off="$off" '
        function age(s) { if (s < 60) return "now"; if (s < 3600) return int(s / 60) "m ago"; if (s < 86400) return int(s / 3600) "h " int((s % 3600) / 60) "m ago"; return int(s / 86400) "d ago" }
        function clock(t) { t += off; return sprintf("%02d:%02d", int(t / 3600) % 24, int(t / 60) % 60) }
        NF >= 3 && $1 ~ /^[0-9]+$/ { printf " \033[90m[%s last seen %s, %s]\033[0m%s\n", $2, clock($1), age(now - $1), $3 }'
}

live_sent_add() {
    LIVE_SENT="$(printf '%s\n%s\n' "${LIVE_SENT:-}" "$1" | awk -F '\t' -v now="$(date +%s)" '
        NF >= 3 && $1 ~ /^[0-9]+$/ && index($3, "Listing sent") && now - $1 < 86400 {
            k = $2 "\t" $3
            if (!(k in t)) o[++n] = k
            if (!(k in t) || $1 + 0 > t[k] + 0) t[k] = $1
        }
        END { for (i = 1; i <= n; i++) print t[o[i]] "\t" o[i] }' | sort -t "$(printf '\t')" -k1,1nr)"
    LIVE_ROWS=0
}

live_sent_draw() {
    local now cols lines max block plain rows=0 line w
    [ -n "${LIVE_SENT:-}" ] || return 0
    now=$(date +%s)
    [ "${LIVE_ROWS:-0}" -gt 0 ] && [ $((now / 60)) -eq "${LIVE_MIN:-0}" ] && return 0
    LIVE_MIN=$((now / 60))
    cols=$(tput cols 2>/dev/null); lines=$(tput lines 2>/dev/null)
    [ "${cols:-0}" -gt 0 ] 2>/dev/null || cols=80
    [ "${lines:-0}" -gt 0 ] 2>/dev/null || lines=24
    max=$((lines - 6)); [ "$max" -gt 15 ] && max=15; [ "$max" -lt 3 ] && max=3
    block="$(printf '%s\n' "$LIVE_SENT" | awk -F '\t' -v now="$now" 'now - $1 < 86400' | head -n "$max")"
    [ -n "$block" ] || return 0
    block=" "$'\033'"[0;36mLast seen, live (match it with Last Seen on TTC and ESO-Hub):"$'\033'"[0m
$(sent_lines_format "$block" "$now")"
    plain="$(printf '%s\n' "$block" | sed -e $'s/\033]8;;[^\033]*\033\\\\//g' -e $'s/\033\\[[0-9;]*[A-Za-z]//g')"
    while IFS= read -r line; do
        w=${#line}
        if [ "$w" -gt 0 ]; then rows=$((rows + (w + cols - 1) / cols)); else rows=$((rows + 1)); fi
    done <<< "$plain"
    [ "${LIVE_ROWS:-0}" -gt 0 ] && printf '\r\033[%dA' "$LIVE_ROWS"
    printf '\r\033[0J'
    echo -e "$(keep_link_ends "$block")"
    LIVE_ROWS=$rows
}
