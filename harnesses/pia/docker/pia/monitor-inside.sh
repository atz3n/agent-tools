#!/bin/bash


set -uo pipefail

MODE="${1:-cycle}"
DURATION="${2:-}"
STATS="${3:-}"
IFACE="${PIA_MONITOR_IFACE:-any}"
CG="${PIA_MONITOR_CGROUP:-/sys/fs/cgroup}"
URL_LOG="${PIA_URL_LOG:-/var/log/pia-urls.log}"

FILTER='tls.handshake.type == 1 or http.request'
FIELDS='-e frame.time -e ip.dst -e ipv6.dst -e tls.handshake.extensions_server_name -e http.request.method -e http.host -e http.request.uri'

CAPTURE_PID=""

stop_capture() {
    if [ -n "$CAPTURE_PID" ]; then
        kill "$CAPTURE_PID" 2>/dev/null || true
        wait "$CAPTURE_PID" 2>/dev/null || true
    fi
    exit 130
}
trap stop_capture INT TERM

if ! command -v tshark > /dev/null 2>&1; then
    echo "[ERROR] tshark is not installed in this image." >&2
    echo "[ERROR] Rebuild it: cd harnesses/pia && ./scripts/build-docker.sh" >&2
    exit 2
fi

# ---------------------------------------------------------------------------
# cgroup readers (v2 preferred, v1 fallback) — all container-scoped
# ---------------------------------------------------------------------------

cpu_usec() {
    if [ -r "$CG/cpu.stat" ]; then
        awk '/^usage_usec/ { print $2; exit }' "$CG/cpu.stat"
    elif [ -r "$CG/cpuacct/cpuacct.usage" ]; then
        awk '{ printf "%d", $1 / 1000; exit }' "$CG/cpuacct/cpuacct.usage"
    else
        echo 0
    fi
}

mem_bytes() {
    local used limit stat="" key="" cache
    if [ -r "$CG/memory.current" ]; then
        used="$(cat "$CG/memory.current")"
        limit="$(cat "$CG/memory.max" 2>/dev/null || echo max)"
        stat="$CG/memory.stat"
        key="inactive_file"
    elif [ -r "$CG/memory/memory.usage_in_bytes" ]; then
        used="$(cat "$CG/memory/memory.usage_in_bytes")"
        limit="$(cat "$CG/memory/memory.limit_in_bytes" 2>/dev/null || echo max)"
        stat="$CG/memory/memory.stat"
        key="total_inactive_file"
    else
        used=0
        limit=max
    fi
    if [ -n "$stat" ] && [ -r "$stat" ]; then
        cache="$(awk -v k="$key" '$1 == k { print $2; exit }' "$stat")"
        [[ "$cache" =~ ^[0-9]+$ ]] || cache=0
        used=$(( used - cache ))
        [ "$used" -lt 0 ] && used=0
    fi
    [ "$limit" = "unlimited" ] && limit=max
    case "$limit" in (*[0-9]*) [ "$limit" -gt 10995116277760 ] && limit=max ;; esac
    echo "$used $limit"
}

pids_count() {
    if [ -r "$CG/pids.current" ]; then
        cat "$CG/pids.current"
    elif [ -r "$CG/pids/pids.current" ]; then
        cat "$CG/pids/pids.current"
    else
        echo '?'
    fi
}

net_bytes() {
    awk 'NR > 2 {
        split($1, n, ":"); if (n[1] == "lo") next
        rx += $2; tx += $10
    } END { printf "%d %d", rx + 0, tx + 0 }' /proc/net/dev
}

human() {
    awk -v b="$1" 'BEGIN {
        if (b < 0) { printf "-"; b = -b }
        if (b >= 1073741824)   printf "%.1fGiB", b / 1073741824
        else if (b >= 1048576) printf "%.1fMiB", b / 1048576
        else if (b >= 1024)    printf "%.1fKiB", b / 1024
        else                   printf "%dB", b
    }'
}

human_tok() {
    awk -v n="$1" 'BEGIN {
        if (n >= 1000000) printf "%.1fM", n / 1000000
        else if (n >= 1000) printf "%.1fk", n / 1000
        else printf "%d", n
    }'
}


tok_usage() {
    local dir="${PIA_PI_SESSIONS:-$HOME/.pi/agent/sessions}" f
    command -v jq >/dev/null 2>&1 || { echo "-1 -1 -1 -1"; return 0; }
    [ -d "$dir" ] || { echo "0 0 0 0"; return 0; }
    find "$dir" -name '*.jsonl' -type f -print0 2>/dev/null |
    while IFS= read -r -d '' f; do
        jq -r 'select(type == "object") | (.message.usage // empty)
               | [(.input // 0), (.cacheRead // 0), (.output // 0), (.cost.total // 0)] | @tsv' \
            "$f" 2>/dev/null
    done |
    awk '{ i += $1; ca += $2; o += $3; c += $4 } END { printf "%d %d %d %.6g\n", i, ca, o, c }'
}


_flush_run() {
    [ -n "$prev" ] || return 0
    if [ "$count" -gt 1 ]; then
        printf '%s  %s   x%d\n' "$first" "$prev" "$count"
    else
        printf '%s  %s\n' "$first" "$prev"
    fi
    prev=""; count=0
}

RE_HMS='([0-9][0-9]:[0-9][0-9]:[0-9][0-9])'

flows() {
    local stream="${1:-0}" t ip ip6 sni method host uri peer target what prev="" first="" count=0

    while IFS='|' read -r t ip ip6 sni method host uri; do
        peer="$ip"; [ -n "$peer" ] || peer="$ip6"
        if [[ "$t" =~ $RE_HMS ]]; then
            t="${BASH_REMATCH[1]}"
        else
            t="--:--:--"
        fi

        if [ -n "$sni" ]; then
            target="$sni ($peer)"
        else
            target="$peer"
        fi

        if [ -n "$method" ]; then
            what="HTTP  $method $host$uri"
        else
            what="TLS   $target"
        fi

        if [ "$stream" = "1" ]; then
            printf '%s  %s\n' "$t" "$what"
            continue
        fi

        if [ "$what" = "$prev" ]; then
            count=$(( count + 1 ))
            continue
        fi

        _flush_run
        prev="$what"; first="$t"; count=1
    done

    [ "$stream" = "1" ] || _flush_run
}

capture() {
    local duration="${1:-}" stream="${2:-0}"
    local rc=0

    local args=(-Q -i "$IFACE" -n -l -t a -Y "$FILTER" -T fields -E separator='|' $FIELDS)
    [ -n "$duration" ] && args+=(-a "duration:$duration")

    exec 3< <(tshark "${args[@]}" 2>/dev/null)
    CAPTURE_PID=$!

    flows "$stream" <&3
    exec 3<&-

    wait "$CAPTURE_PID" || rc=$?
    CAPTURE_PID=""
    return "$rc"
}

is_normal_stop() {
    case "$1" in (0 | 130 | 141 | 143) return 0 ;; *) return 1 ;; esac
}

report_capture_failure() {
    local rc="$1" diag
    diag="$(tshark -Q -i "$IFACE" -n -a duration:1 -Y "$FILTER" -T fields -e frame.number 2>&1 >/dev/null |\
        grep -vE '^ *$|Running as user|cap_set_proc|^tshark: *$' | tr '\n' ' ' | sed 's/  */ /g')"
    printf '[ERROR] Capture on %s failed (tshark exit %s).\n' "$IFACE" "$rc" >&2
    [ -n "$diag" ] && printf '[ERROR] tshark: %s\n' "$diag" >&2
    printf '[ERROR] Usual causes: the interface is gone (list them with tshark -D), or\n' \
           '[ERROR] CAP_NET_RAW was dropped — plain Docker always grants it.\n' >&2
}

# ---------------------------------------------------------------------------
# modes
# ---------------------------------------------------------------------------

run_raw() {
    if [ -z "$DURATION" ]; then
        echo "[INFO] Streaming destinations on '${IFACE}' — Ctrl-C to stop."
    fi

    local rc=0
    capture "$DURATION" 1 || rc=$?
    is_normal_stop "$rc" && return 0
    report_capture_failure "$rc"
    exit 2
}

run_cycle() {
    [ -n "$DURATION" ] || DURATION=3

    local cores cpu1 cpu2 net1 net2 cap_rc=0
    cores="$(nproc 2>/dev/null || echo 1)"
    cpu1="$(cpu_usec)"
    net1=($(net_bytes))

    capture "$DURATION" || cap_rc=$?

    cpu2="$(cpu_usec)"
    net2=($(net_bytes))

    local mem used limit mem_pct mem_field cpu_pct pids
    local tok_in tok_cache tok_out tok_cost tok_field
    mem="$(mem_bytes)"
    pids="$(pids_count)"
    read -r tok_in tok_cache tok_out tok_cost <<< "$(tok_usage)"

    cpu_pct="$(awk -v a="$cpu1" -v b="$cpu2" -v d="$DURATION" -v n="$cores" \
        'BEGIN { t = d * n * 1000000; printf "%.1f", (t > 0) ? (b - a) * 100 / t : 0 }')"

    used="${mem%% *}"
    limit="${mem##* }"
    if [ "$limit" = "max" ]; then
        mem_field="$(human "$used")/unlimited"
    else
        mem_pct="$(awk -v u="$used" -v l="$limit" 'BEGIN { printf "%.1f", (l > 0) ? u * 100 / l : 0 }')"
        mem_field="$(human "$used")/$(human "$limit") (${mem_pct}%)"
    fi

    if ! is_normal_stop "$cap_rc"; then
        report_capture_failure "$cap_rc"
        exit 2
    fi

    if [ "$tok_in" = "-1" ]; then
        tok_field="tok ?"
    else
        tok_field="tok in $(human_tok "$(awk -v i="$tok_in" -v c="$tok_cache" 'BEGIN { printf "%d", i + c }')") (in $(human_tok "$tok_in") + cached $(human_tok "$tok_cache")) out $(human_tok "$tok_out")"
        tok_field="$tok_field$(awk -v c="$tok_cost" 'BEGIN { if (c + 0 > 0) printf " $%.2f", c + 0 }')"
    fi

    printf -- '-- cpu %s%% of %s core(s)  mem %s  pids %s  net -%s +%s  %s  [%ss]\n' \
        "$cpu_pct" "$cores" "$mem_field" "$pids" \
        "$(human "$(( net2[0] - net1[0] ))")" \
        "$(human "$(( net2[1] - net1[1] ))")" \
        "$tok_field" "$DURATION"

    if [ "$STATS" = "stats" ]; then
        printf '#stats cpu=%s cores=%s mem=%s mem_max=%s pids=%s rx=%s tx=%s secs=%s tok_in=%s tok_cache=%s tok_out=%s tok_cost=%s\n' \
            "$cpu_pct" "$cores" "$used" "$limit" "$pids" \
            "$(( net2[0] - net1[0] ))" "$(( net2[1] - net1[1] ))" "$DURATION" \
            "$tok_in" "$tok_cache" "$tok_out" "$tok_cost"
    fi
}


URL_LOG_MAX_BYTES=8388608

URL_FIELDS='-e frame.time_epoch -e ip.dst -e ipv6.dst -e tls.handshake.extensions_server_name -e http.request.method -e http.host -e http.request.uri'

run_log() {
    local other size

    for other in $(pgrep -x pia-monitor 2>/dev/null); do
        [ "$other" = "$$" ] && continue
        [ "$(cat "/proc/$other/cmdline" 2>/dev/null | tr '\0' '\n' | tail -n1)" = "log" ] || continue
        echo "[INFO] Another 'pia-monitor log' is already running — nothing to do." >&2
        return 0
    done

    if [ -f "$URL_LOG" ]; then
        size="$(wc -c < "$URL_LOG" 2>/dev/null || echo 0)"
        [ "${size:-0}" -gt "$URL_LOG_MAX_BYTES" ] && : > "$URL_LOG"
    fi
    printf '# logger started %s\n' "$(date -u '+%Y-%m-%dT%H:%M:%SZ')" >> "$URL_LOG"

    while :; do
        tshark -Q -i "$IFACE" -n -l -Y "$FILTER" -T fields -E separator='|' $URL_FIELDS >> "$URL_LOG" 2>/dev/null
        sleep 1
    done
}

run_urls() {
    local mode="${1:-summary}"

    if [ ! -r "$URL_LOG" ]; then
        echo "[ERROR] No destination log at '${URL_LOG}'." >&2
        echo "[ERROR] The container was created from an image whose entrypoint does not" >&2
        echo "[ERROR] run the URL logger. Rebuild the image (bash scripts/build-docker.sh)," >&2
        echo "[ERROR] then recreate the container with 'pia restart <NAME>'." >&2
        exit 2
    fi

    local t ip ip6 sni method host uri peer what total=0
    local -A count=() first=()
    local -a order=()

    while IFS='|' read -r t ip ip6 sni method host uri; do
        case "$t" in ('' | \#*) continue ;; esac
        total=$(( total + 1 ))
        if [ "$mode" = "all" ]; then
            printf '%s\n' "$t|$ip|$ip6|$sni|$method|$host|$uri"
            continue
        fi

        peer="$ip"; [ -n "$peer" ] || peer="$ip6"
        if [ -n "$method" ]; then
            what="HTTP  $method $host$uri"
        elif [ -n "$sni" ]; then
            what="TLS   $sni ($peer)"
        else
            what="TLS   $peer"
        fi

        if [ -n "${count[$what]+x}" ]; then
            count[$what]=$(( count[$what] + 1 ))
        else
            count[$what]=1
            first[$what]="$t"
            order+=("$what")
        fi
    done < "$URL_LOG"

    if [ "$mode" = "all" ]; then
        printf '[INFO] %d logged request(s) in %s\n' "$total" "$URL_LOG"
        return 0
    fi

    if [ "${#order[@]}" -eq 0 ]; then
        echo "[INFO] Nothing has been requested since the container was created."
        return 0
    fi

    printf '[INFO] %d request(s) to %d destination(s) since the container was created (%s):\n' \
        "$total" "${#order[@]}" "$URL_LOG"
    local dest shown
    for dest in "${order[@]}"; do
        shown="$(date -u -d "@${first[$dest]%%.*}" '+%Y-%m-%d %H:%M:%S' 2>/dev/null || echo "${first[$dest]}")"
        printf '%s  x%-4d %s\n' "$shown" "${count[$dest]}" "$dest"
    done
}

usage() {
    cat <<'EOF'
Usage: pia-monitor <MODE> [ARGS]   (one sampling cycle of 'pia monitor', run inside the agent container)

  pia-monitor cycle [SECONDS] [stats]
                                capture for SECONDS, print flows + summary;
                                with 'stats' also print one '#stats k=v ...'
                                machine-readable line, which is what the
                                host-side 'pia monitor' chart draws its
                                sparklines from (the human summary stays,
                                so a hand-run cycle is unchanged)
  pia-monitor raw [SECONDS]     stream flows as they happen (no summary);
                                without SECONDS it runs until interrupted —
                                stop it with Ctrl-C, or from another shell
                                with 'pkill -f pia-monitor'
  pia-monitor log               append every request destination to $URL_LOG
                                until interrupted — started by the image's
                                entrypoint on every container start
  pia-monitor urls [all]        print the destination log: aggregated by
                                destination, or every line with 'all'
EOF
}

case "$MODE" in
    (cycle | raw)
        case "$DURATION" in
            (*[!0-9]*)
                echo "[ERROR] Duration must be a whole number of seconds (got '${DURATION}')." >&2
                exit 2
                ;;
        esac
        ;;
esac

if [ -n "$STATS" ] && { [ "$MODE" != "cycle" ] || [ "$STATS" != "stats" ]; }; then
    echo "[ERROR] Unknown option for 'pia-monitor cycle': '${STATS}' (expected 'stats')." >&2
    exit 2
fi

case "$MODE" in
    raw)   run_raw ;;
    cycle) run_cycle ;;
    log)   run_log ;;
    urls)  run_urls "${2:-}" ;;
    *)
        echo "[ERROR] Unknown mode: $MODE (expected 'cycle', 'raw', 'log' or 'urls')" >&2
        usage >&2
        exit 2
        ;;
esac
