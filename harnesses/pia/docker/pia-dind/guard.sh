#!/bin/sh
# pia-dind-guard GUARD_VERSION=1
REAL="${0}.real"
pins=""
CONF=/usr/local/etc/pia-dind-guard.conf
LOGF=/var/log/pia-dind-guard.log
JQ=/usr/bin/jq
die() {
    release_pins
    echo "pia-dind-guard: REFUSED: $1" | tee -a "$LOGF" >&2
    echo "$(date -u +%FT%TZ) pia-dind-guard: CONTEXT sub='$sub' logarg='${logarg:-<none>}' bundle='${bundle:-<none>}'" >> "$LOGF"
    if [ -x "$JQ" ]; then
        runclog=$("$JQ" -n --arg msg "pia-dind-guard: REFUSED: $1" --arg t "$(date -u +%FT%TZ)" \
            '{level:"error",msg:$msg,time:$t}' 2>/dev/null) || runclog=""
        if [ -n "$runclog" ]; then
            [ -n "$logarg" ] && printf '%s\n' "$runclog" > "$logarg" 2>/dev/null
            if [ -n "$bundle" ] && [ -d "$bundle" ]; then
                printf '%s\n' "$runclog" > "$bundle/log.json" 2>/dev/null
            fi
        fi
    fi
    exit 1
}
release_pins() {
    [ -n "${pins:-}" ] || return 0
    for p in $pins; do
        umount -l "$p" 2>/dev/null || umount "$p" 2>/dev/null
        rmdir "$p" 2>/dev/null || rm -f "$p" 2>/dev/null
    done
    pins=""
}
[ -x "$REAL" ] || { echo "pia-dind-guard: real runc missing at $REAL" >&2; exit 1; }
[ -x "$JQ" ] || die "jq payload missing — the daemon image is not the built pia-dind image"

sub="" bundle="" logarg="" prev=""
for a in "$@"; do
    [ "$prev" = "--bundle" ] && bundle="$a"
    [ "$prev" = "--log" ] && logarg="$a"
    case "$a" in create|exec) sub="$a" ;; esac
    prev="$a"
done
case "$sub" in
    create|exec) ;;
    *) exec "$REAL" "$@" ;;
esac

caps_check() {
    for c in $1; do
        [ -n "$c" ] || continue
        case " CHOWN DAC_OVERRIDE FOWNER FSETID KILL SETGID SETUID SETPCAP NET_BIND_SERVICE NET_RAW SYS_CHROOT MKNOD AUDIT_WRITE SETFCAP " in
            *" $c "*) ;;
            *) die "CAP_$c requested ($2 — only Docker's default cap allow-list is permitted)" ;;
        esac
    done
}

if [ "$sub" = "exec" ]; then
    eprev="" execproc=""
    for a in "$@"; do
        [ "$a" = "--privileged" ] && die "exec --privileged (exec must inherit create-time bounds)"
        case "$eprev" in -f|--process) execproc="$a" ;; esac
        eprev="$a"
    done
    if [ -n "$execproc" ] && [ -f "$execproc" ]; then
        "$JQ" -e . "$execproc" > /dev/null 2>&1 || die "exec process config unparsable by jq"
        caps_check "$("$JQ" -r '(.capabilities // .process.capabilities // {}) | (.bounding,.effective,.inheritable,.permitted,.ambient) | .[]?' "$execproc" | sed 's/^CAP_//')" "exec -f"
    fi
    if [ -z "$bundle" ]; then
        exec "$REAL" "$@"
    fi
fi

cid=""
if [ "$sub" = "create" ]; then
    seen_create="" skip_val=""
    for a in "$@"; do
        if [ -n "$seen_create" ]; then
            if [ -n "$skip_val" ]; then skip_val=""; continue; fi
            case "$a" in
                --bundle|--log|--pid-file|--console-socket|--preserve-fds) skip_val=1 ;;
                -*) ;;
                *) cid="$a"; break ;;
            esac
        fi
        [ "$a" = "create" ] && seen_create=1
    done
fi

[ -n "$bundle" ] || die "$sub without --bundle"
cfg="$bundle/config.json"
[ -f "$cfg" ] || die "$sub bundle without config.json"
"$JQ" -e . "$cfg" > /dev/null 2>&1 || die "config.json unreadable by jq"

if [ "$("$JQ" -r 'if .linux.privileged == true then "yes" else "no" end' "$cfg")" = "yes" ]; then
    die "--privileged requested"
fi
caps_check "$("$JQ" -r '.process.capabilities | (.bounding,.effective,.inheritable,.permitted,.ambient) | .[]?' "$cfg" | sed 's/^CAP_//')" "create"

if [ "$sub" = "create" ]; then
    secc=$("$JQ" -r 'if .linux.seccomp == null then "absent"
        elif ((.linux.seccomp.profile // "") == "unconfined") then "unconfined"
        elif ((.linux.seccomp.defaultAction // "") | test("^SCMP_ACT_(ERRNO|KILL|KILL_THREAD|KILL_PROCESS)$")) then "ok"
        else "weak" end' "$cfg")
    case "$secc" in
        ok) ;;
        absent) die "seccomp section omitted (--security-opt seccomp=unconfined)" ;;
        unconfined) die "seccomp profile 'unconfined'" ;;
        *) die "seccomp profile is not deny-by-default (defaultAction must be SCMP_ACT_ERRNO/KILL*)" ;;
    esac
    [ "$("$JQ" -r '.linux.apparmorProfile // ""' "$cfg")" = "unconfined" ] && die "apparmor profile 'unconfined'"
fi

blk=$("$JQ" -r '.linux.resources.devices[]? | select(.type=="b") | .path // "wildcard"' "$cfg")
[ -n "$blk" ] && die "block device (--device or privileged wildcard): $blk"
for mm in $("$JQ" -r '.linux.resources.devices[]? | select(.allow==true) | "\(.major):\(.minor)"' "$cfg"); do
    case "$mm" in
        1:3|1:5|1:7|1:8|1:9|5:0|5:1) ;;
        *) die "device rule outside the default set: $mm" ;;
    esac
done

if [ "$sub" = "create" ]; then
    nspath=$("$JQ" -r '.linux.namespaces[]? | select(.path != null) | .path' "$cfg" | head -1)
    [ -n "$nspath" ] && die "external namespace join via $nspath (--pid/--net/--ipc/--uts=host or container:)"
    nstypes=$("$JQ" -r '.linux.namespaces[]? | .type' "$cfg")
    for t in mount network uts pid ipc; do
        case "
$nstypes
" in *"
$t
"*) ;; *) die "missing $t namespace (=host join, refused)" ;;
        esac
    done
fi

for v in $("$JQ" -r '.mounts[]?.source // empty
    | select(startswith("/var/lib/docker/volumes/"))
    | ltrimstr("/var/lib/docker/volumes/") | split("/")[0]' "$cfg" | sort -u); do
    if [ -e "/var/lib/docker/volumes/$v/opts.json" ]; then
        echo "$(date -u +%FT%TZ) pia-dind-guard: KILL volume '$v' carries local-driver options; killing dockerd" >> "$LOGF"
        pkill -9 dockerd 2>/dev/null
        die "volume '$v' carries local-driver options (daemon-side mount)"
    fi
done

if [ "$sub" = "create" ]; then
    for pd in $("$JQ" -r '.mounts[]? | select(.source // "" | test("^/var/lib/docker/containers/[^/]+/(hosts|hostname|resolv\\.conf)$")) | .source + "=" + (.destination // "")' "$cfg"); do
        psrc=${pd%%=*}; pdst=${pd#*=}
        pbase=${psrc##*/}
        pid=${psrc#*/containers/}; pid=${pid%%/*}
        [ "$pdst" = "/etc/$pbase" ] || die "daemon plumbing '$pbase' grafted to '$pdst' (not docker's own mount)"
        [ -n "$cid" ] || die "plumbing bind but container id unparsed (fail-closed)"
        [ "$pid" = "$cid" ] || die "foreign container plumbing bind: $psrc (this container is $cid)"
    done
fi

old_ifs=$IFS
IFS='
'
check_src() {
    case "$1" in
        /var/lib/docker/containerd*|/var/lib/docker/overlayfs*|/var/lib/docker/runtimes*)
            die "bind of daemon-internal path: $1" ;;
        /var/lib/docker/volumes/*|/var/lib/docker/buildkit/*|\
/var/lib/docker/containers/*/resolv.conf|/var/lib/docker/containers/*/hostname|\
/var/lib/docker/containers/*/hosts)
            return 0 ;;
    esac
    if [ -f "$CONF" ]; then
        for p in $(cat "$CONF"); do
            [ -z "$p" ] && continue
            case "$1" in "$p"|"$p"/*) return 0 ;; esac
        done
    fi
    die "bind source outside the allowed set: $1"
}
for sp in /.pia-dind-guard/pins/*; do
    [ -e "$sp" ] || continue
    umount -l "$sp" 2>/dev/null || umount "$sp" 2>/dev/null
    rmdir "$sp" 2>/dev/null || rm -f "$sp" 2>/dev/null
done
pin_i=0
for s in $("$JQ" -r '.mounts[]?.source // empty | select(startswith("/"))' "$cfg"); do
    check_src "$s"
    rs=$(readlink -f -- "$s" 2>/dev/null)
    [ -n "$rs" ] || die "bind source does not resolve: $s"
    [ "$rs" = "$s" ] || check_src "$rs"
    case "$rs" in
        /var/lib/docker/containers/*/resolv.conf|\
/var/lib/docker/containers/*/hostname|\
/var/lib/docker/containers/*/hosts) continue ;;
    esac
    under=""
    if [ -f "$CONF" ]; then
        for p in $(cat "$CONF"); do
            [ -z "$p" ] && continue
            case "$rs" in "$p"|"$p"/*) under="$p" ;; esac
        done
    fi
    if [ -z "$under" ]; then
        for p in /var/lib/docker/volumes /var/lib/docker/buildkit; do
            case "$rs" in "$p"|"$p"/*) under="$p" ;; esac
        done
    fi
    [ -n "$under" ] || die "bind source matches no allowed prefix: $s"
    pin_i=$((pin_i + 1))
    pin="/.pia-dind-guard/pins/$$-$pin_i"
    if [ -f "$rs" ]; then
        mkdir -p /.pia-dind-guard/pins && touch "$pin" || die "cannot create pin for: $s"
    else
        mkdir -p "$pin" || die "cannot create pin for: $s"
    fi
    pins="$pins $pin"
    if ! mount -o bind "$s" "$pin"; then die "cannot pin bind source: $s"; fi
    mount --make-rprivate "$pin" || die "cannot make pin private: $s"
    mr=$(awk -v m="$pin" '$5==m{print $3" "$4; exit}' /proc/self/mountinfo)
    [ -n "$mr" ] || die "pin vanished: $s"
    pdev=${mr% *}; proot=${mr#* }
    ref=$(awk -v p="$under" 'BEGIN{ml=0}{mp=$5; if((mp==p||index(p,mp"/")==1)&&length(mp)>ml){ml=length(mp);d=$3;r=$4}}END{if(ml)print d" "r}' /proc/self/mountinfo)
    rdev=${ref% *}; rroot=${ref#* }
    ok=""
    case "$proot" in "$rroot"|"$rroot"/*) [ "$pdev" = "$rdev" ] && ok=1 ;; esac
    if [ -z "$ok" ]; then
        echo "$(date -u +%FT%TZ) pia-dind-guard: TOCTOU '$s' resolved to dev $pdev root '$proot' at mount time, outside '$under' (dev $rdev root '$rroot')" >> "$LOGF"
        die "TOCTOU: '$s' resolved outside '$under' at mount time"
    fi
    "$JQ" --arg old "$s" --arg new "$pin" \
        '(.mounts[] | select(.source==$old) | .source) = $new' \
        "$cfg" > "$cfg.pia" && mv "$cfg.pia" "$cfg" \
        || die "cannot rewrite spec for: $s"
done
IFS=$old_ifs
if [ -n "$pins" ]; then
    "$REAL" "$@"
    rc=$?
    release_pins
    exit $rc
fi
exec "$REAL" "$@"
