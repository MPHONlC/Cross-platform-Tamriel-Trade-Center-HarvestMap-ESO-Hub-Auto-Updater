#!/bin/bash
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
LINUX_OUT="Linux_Tamriel_Official_Clients.sh"

bundle() {
    perl -e '
        my ($main, $src) = @ARGV;
        open(my $fh, "<", $main) or die "build: cannot read $main\n";
        local $/; my $text = <$fh>;
        for my $line (split /(?<=\n)/, $text) {
            if ($line =~ /^[ \t]*(?:source|\.) "\$LTTC_SRC[\/\\]([^"]+)"[ \t]*\r?\n?$/) {
                (my $rel = $1) =~ s{\\}{/}g;
                open(my $inc, "<", "$src/$rel") or die "build: $main sources $rel, which does not exist\n";
                print <$inc>;
            } elsif ($line !~ /#src-only/) {
                print $line;
            }
        }' "$1" "$2"
}

build_to() {
    local dest="$1"
    mkdir -p "$dest"
    bundle "$ROOT/src/linux/main.sh" "$ROOT/src/linux" > "$dest/$LINUX_OUT"
    chmod +x "$dest/$LINUX_OUT"
    if ! bash -n "$dest/$LINUX_OUT"; then
        echo "build: $LINUX_OUT has a syntax error" >&2
        return 1
    fi
}

check_version() {
    local want got
    want="$(tr -d ' \r\n' < "$ROOT/VERSION" 2>/dev/null || true)"
    [ -z "$want" ] && return 0
    got="$(grep -m1 -oE 'APP_VERSION ?= ?"[^"]+"' "$1/$LINUX_OUT" | grep -oE '"[^"]+"' | tr -d '"')"
    if [ "$got" != "$want" ]; then
        echo "build: $LINUX_OUT says version $got, VERSION says $want" >&2
        return 1
    fi
}

if [ "${1:-}" = "--check" ]; then
    tmp="$(mktemp -d)"
    trap 'rm -rf "$tmp"' EXIT
    build_to "$tmp"
    check_version "$tmp"
    if ! cmp -s "$tmp/$LINUX_OUT" "$ROOT/dist/$LINUX_OUT"; then
        echo "build: dist/$LINUX_OUT is out of date, run scripts/build.sh" >&2
        exit 1
    fi
    echo "build: dist/ matches src/"
    exit 0
fi

build_to "$ROOT/dist"
check_version "$ROOT/dist"
echo "build: wrote dist/$LINUX_OUT"
