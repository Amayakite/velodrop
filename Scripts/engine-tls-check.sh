#!/bin/bash
# Checks that the packaged engine verifies HTTPS with the macOS root
# certificates and negotiates TLS 1.3.
set -euo pipefail
app="${1:-.dist/VeloDrop.app}"
engine="$app/Contents/Helpers/aria2c"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
security find-certificate -a -p /System/Library/Keychains/SystemRootCertificates.keychain > "$work/roots.pem"

attempt() {
    "$engine" --no-conf=true --dry-run=true --max-tries=2 --retry-wait=2 --connect-timeout=10 \
        --ca-certificate="$work/roots.pem" --check-certificate=true "$@" \
        --dir="$work" --console-log-level=warn "https://github.com/"
}

for try in 1 2 3; do
    if attempt --min-tls-version=TLSv1.3; then
        echo "The engine verified github.com over TLS 1.3."
        exit 0
    fi
    sleep $((try * 3))
done
echo "The engine could not verify an HTTPS connection over TLS 1.3." >&2
exit 1
