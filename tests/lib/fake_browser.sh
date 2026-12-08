#!/bin/bash
url="$1"
log="${EH_BROWSER_LOG:-/dev/null}"
mode="${EH_BROWSER:-none}"
echo "open $url" | sed -E 's/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/CODE/g' >> "$log"
[ "$mode" = approve ] || exit 0
case "$url" in
    *client-token-login\?code=*)
        echo "approve $(curl -s -m 5 -o /dev/null -w '%{http_code}' -X POST --data-urlencode "code=${url##*code=}" "$LTTC_ESOHUB_API/test/approve")" >> "$log" ;;
esac
