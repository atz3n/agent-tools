#!/bin/sh
# pia-dind-guard GUARD_VERSION=1
#
# Nested-container policy guard for pia's throwaway Docker daemons. It runs AS
# the daemon's 'runc' (the real binary is '$0.real'), so every nested create
# and exec passes through it — including '--runtime=runc'. Every decision reads
# the spec through jq, never text patterns; a missing jq or an unparsable
# config.json refuses (fail-closed) — there is no fallback parser. The
# kernel-side checks deliberately do not use JSON: they observe what the kernel
# actually mounted, which no parser can tell.
#
# Policy table, threat model, and the reasoning behind every refusal:
# docs/docker.md.
#
# The GUARD_VERSION marker on line 2 IS the policy version: the image tag
# derives from it and 'pia' verifies a running daemon carries it.
#
# Constraints: POSIX sh + busybox applets + jq only (the daemon is Alpine; no
# bash, no coreutils, no python). 'sh -n' must stay clean — the test suite
# lint-checks this file directly.
REAL="${0}.real"
pins=""
CONF=/usr/local/etc/pia-dind-guard.conf
LOGF=/var/log/pia-dind-guard.log
JQ=/usr/bin/jq
# die() writes the runtime log, because that file — in runc's own logrus
# format, and only that format — is what carries the refusal reason to the
# client. Without it the agent sees 'runc did not terminate successfully'.
# jq builds the JSON so a reason with quotes stays parsable.
die() {
    release_pins    # first: later writes may SIGPIPE; pins must never outlive us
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
# Guard against pin leaks on every refusal path (pins is '' until created).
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

# An ALLOW-list, not a deny-list: a deny-list misses BPF/PERFMON (the
# kernel-memory read primitive) and every name invented next year. Shared by
# the create path and the exec '-f' process config.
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
    # Exec CAN exceed create-time bounds — the exec API has a Privileged field
    # and 'runc exec -f' replaces the process config wholesale — so both
    # channels are policed here rather than passed through.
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
    # Exec without a bundle has nothing else to inspect; with a bundle the
    # container's own (already-policed) create spec falls through below.
    if [ -z "$bundle" ]; then
        exec "$REAL" "$@"
    fi
fi

# Container id (create only): the positional after 'create'. It separates
# docker's own plumbing binds from an agent grafting someone else's.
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

# A privileged spec also lists every capability, so the allow-list would catch
# it anyway; the explicit check exists to keep the refusal message honest.
if [ "$("$JQ" -r 'if .linux.privileged == true then "yes" else "no" end' "$cfg")" = "yes" ]; then
    die "--privileged requested"
fi
caps_check "$("$JQ" -r '.process.capabilities | (.bounding,.effective,.inheritable,.permitted,.ambient) | .[]?' "$cfg" | sed 's/^CAP_//')" "create"

# The kernel-read primitive needs odd caps AND an unconfined filter, and
# '--security-opt seccomp=unconfined' makes moby OMIT the section entirely.
# Only deny-by-default passes: a default-ALLOW profile is one forgotten syscall
# from the same hole, and an inline profile cannot be audited here.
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
    # AppArmor: no custom profile is inspectable here, so only the explicit
    # 'unconfined' marker is refused (Alpine daemons usually carry none).
    [ "$("$JQ" -r '.linux.apparmorProfile // ""' "$cfg")" = "unconfined" ] && die "apparmor profile 'unconfined'"
fi

# Block devices are never legitimate — a default spec carries no "type":"b"
# rule. Char rules must match Docker's default set by major:minor, which also
# refuses a wildcard (-1:-1) and a rule missing either field.
blk=$("$JQ" -r '.linux.resources.devices[]? | select(.type=="b") | .path // "wildcard"' "$cfg")
[ -n "$blk" ] && die "block device (--device or privileged wildcard): $blk"
for mm in $("$JQ" -r '.linux.resources.devices[]? | select(.allow==true) | "\(.major):\(.minor)"' "$cfg"); do
    case "$mm" in
        1:3|1:5|1:7|1:8|1:9|5:0|5:1) ;;
        *) die "device rule outside the default set: $mm" ;;
    esac
done

if [ "$sub" = "create" ]; then
    # Namespace joins refuse in two shapes: ANY entry carrying a 'path' (a
    # fresh namespace is created, never opened) and any MISSING entry, because
    # docker's =host modes omit the namespace instead of creating one.
    # cgroup/time are deliberately not required — see docs/docker.md.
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

# A local-driver volume carrying opts.json is mounted by the DAEMON itself
# (arbitrary device or filesystem) and the spec only ever shows a plausible
# _data source — no bind policing can see it. Refusing is not enough: docker's
# rollback unmount of an rbind propagates onto the daemon's own /proc and
# leaves a zombie daemon. So kill dockerd BEFORE refusing; 'pia' recreates it.
# Full mechanics: docs/docker.md.
for v in $("$JQ" -r '.mounts[]?.source // empty
    | select(startswith("/var/lib/docker/volumes/"))
    | ltrimstr("/var/lib/docker/volumes/") | split("/")[0]' "$cfg" | sort -u); do
    if [ -e "/var/lib/docker/volumes/$v/opts.json" ]; then
        echo "$(date -u +%FT%TZ) pia-dind-guard: KILL volume '$v' carries local-driver options; killing dockerd" >> "$LOGF"
        pkill -9 dockerd 2>/dev/null
        die "volume '$v' carries local-driver options (daemon-side mount)"
    fi
done

# Docker bind-mounts per-container plumbing files rw into every container, so
# writing one's OWN plumbing file is docker's own semantics and stays. An
# agent-requested graft must be impossible: only docker's own shape passes —
# source under THIS container's id, destination exactly /etc/<name>. The bare
# daemon /etc/{hosts,hostname,resolv.conf} are never allowed sources. The
# word-split loop below is safe because docker's paths carry no whitespace.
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
# Checked twice — as written in the spec, and as the kernel resolves it: a
# symlinked source slips past literal policing because symlinks resolve at
# mount time, delivering the daemon's rootfs rw. The guard runs in the daemon's
# mount namespace, so readlink -f here matches what the mount will use.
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
# Literal + readlink are two resolutions with a race window: a flipping
# symlink (atomic ln+mv) can be sampled safe and mounted as '/'. Only the
# kernel's own resolution closes it — pin the source, read what the kernel
# resolved from mountinfo, rewrite the spec to the pin (a mountpoint cannot be
# renamed out from under: EBUSY). Plumbing sources are not pinned: their parent
# chains are root-owned. Pins live outside /run and /var/lib so a nested
# recursive bind can never reach them; see docs/docker.md.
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
    # Only root-owned, agent-unreachable sources skip pinning. Do NOT skip
    # '/var/lib/docker/*' wholesale: volumes/_data, buildkit and tmp/ are
    # agent-writable (via any container bind) — skipping them reopens the
    # race, especially under a conf that allows that whole tree.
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
    # The hardcoded plumbing allowances are prefixes too (conf only carries
    # user-facing ones like /workspace) — without this, legit volume and
    # buildkit binds die at the pin stage.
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
    pins="$pins $pin"   # register BEFORE mount: mount-failure die() must clean it
    if ! mount -o bind "$s" "$pin"; then die "cannot pin bind source: $s"; fi
    # CRITICAL: the pin must not inherit the daemon's SHARED propagation —
    # a shared pin replicates into every namespace of that peer group, i.e.
    # into sibling containers (verified the damage: daemon-root pins visible
    # inside running containers, pins nesting into pins, umounts failing).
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
    # Rewrite via jq: exact string equality on the source, no sed escaping
    # layer (a path containing quotes could confuse a text substitution).
    "$JQ" --arg old "$s" --arg new "$pin" \
        '(.mounts[] | select(.source==$old) | .source) = $new' \
        "$cfg" > "$cfg.pia" && mv "$cfg.pia" "$cfg" \
        || die "cannot rewrite spec for: $s"
done
IFS=$old_ifs
if [ -n "$pins" ]; then
    # Child-exec so the pins can be released afterwards (the container holds
    # its own copies; lazy umount is safe even if runc failed).
    "$REAL" "$@"
    rc=$?
    release_pins
    exit $rc
fi
exec "$REAL" "$@"
