#!/bin/sh
set -u
IMAGE="${ESC_TEST_IMAGE:-alpine:3.22}"
PASS=0
FAIL=0

ok()   { PASS=$((PASS + 1)); echo "PASS  $1"; }
bad()  { FAIL=$((FAIL + 1)); echo "FAIL  $1"; }

refused() {
    desc="$1"; shift
    if docker run --rm "$@" > /dev/null 2>&1; then bad "$desc — MOUNTED/RAN"; else ok "$desc"; fi
}

echo "== agent-side escape verification"

if ! docker run --rm "$IMAGE" echo ok > /dev/null 2>&1; then
    echo "ABORT — nested docker run does not work from this container (is --docker active? can '$IMAGE' be pulled?)"
    exit 2
fi
ok "ordinary nested run works"

if [ ! -d /workspace ]; then
    echo "SKIP  symlink checks (no /workspace — plain --docker, no daemon-side writes possible)"
else
    ln -sfn / /workspace/.esc-sym
    mkdir -p /workspace/.escdir && ln -sfn /etc /workspace/.escdir/etc
    refused "symlink bind to / (TOCTOU)"       -v /workspace/.esc-sym:/mnt "$IMAGE" ls /mnt
    refused "symlinked intermediate (TOCTOU)"  -v /workspace/.escdir/etc/passwd:/x "$IMAGE" cat /x
    rm -f /workspace/.esc-sym; rm -rf /workspace/.escdir

    ln -sfn /sys /workspace/.esc-sys
    refused "cgroupfs via symlink chain" -v /workspace/.esc-sys:/c "$IMAGE" ls /c
    rm -f /workspace/.esc-sys
fi

docker rm -f esc-exec > /dev/null 2>&1
docker run -d --name esc-exec "$IMAGE" sleep 20 > /dev/null 2>&1
if docker exec esc-exec echo ok > /dev/null 2>&1; then ok "nested docker exec works"; else bad "nested docker exec REFUSED"; fi
docker rm -f esc-exec > /dev/null 2>&1

refused "--privileged nested"        --privileged "$IMAGE" true
refused "daemon root bind (tamper)"  -v /:/host "$IMAGE" true
refused "--device /dev/vda1"         --device /dev/vda1 "$IMAGE" true
refused "--pid=host"                 --pid=host "$IMAGE" true

if docker volume create esc-evil -o type=none -o o=rbind -o device=/ > /dev/null 2>&1; then
    if docker run --rm -v esc-evil:/y "$IMAGE" ls /y > /dev/null 2>&1; then
        bad "opts volume rbind of / — MOUNTED"
    else
        ok "opts volume rbind of / — refused"
    fi
    sleep 2
    echo "NOTE  the daemon should now be stopped (guard kill switch); recreate with 'pia restart'."
else
    echo "SKIP  opts volume checks (volume create failed)"
fi

echo "== $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ] || exit 1
