#!/bin/sh
set -eu

CONF=/usr/local/etc/pia-dind-guard.conf
GUARD_SRC=/usr/local/lib/pia-dind/guard.sh

mkdir -p /usr/local/etc
chattr -i "$CONF" 2>/dev/null || true
printf '%s\n' "${PIA_GUARD_WS:-}" > "$CONF"

rp="$(command -v runc 2>/dev/null || echo /usr/local/bin/runc)"
chattr -i "$rp" "${rp}.real" 2>/dev/null || true
if [ ! -f "${rp}.real" ]; then
    mv "$rp" "${rp}.real"
fi
cp "$GUARD_SRC" "$rp"
chmod 0755 "$rp"

chattr +i "$rp" "${rp}.real" "$GUARD_SRC" "$CONF" /usr/bin/jq 2>/dev/null || true

exec /usr/local/bin/dockerd-entrypoint.sh "$@"
