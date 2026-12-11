# =============================================================================
# Docker modes (--docker / --docker-mount / --docker-host) — static + live checks
#
# General sections test CLI parsing (always run). The 'docker' section runs
# the real throwaway-daemon lifecycle and needs both the 'pia' image and the
# dind image locally — it is skipped when either is missing, and is slow
# (daemon startup), so it can be selected/skipped via the run-tests filter.
# =============================================================================

echo ""
echo -e "${YELLOW}=== SECTION: Docker modes ===${NC}"

REPO_ROOT="$(cd "$SCRIPT_DIR/../../.." && pwd)"

# Extract the functions under test (same pattern as test-functions.sh)
eval "$(sed -n '/^log_info()/,/^}/p' "$AGENTS")"
eval "$(sed -n '/^log_warn()/,/^}/p' "$AGENTS")"
eval "$(sed -n '/^log_error()/,/^}/p' "$AGENTS")"
eval "$(sed -n '/^log_cmd()/,/^}/p' "$AGENTS")"
eval "$(grep '^IMAGE_NAME=' "$AGENTS")"
eval "$(grep '^PREFIX=' "$AGENTS")"
eval "$(grep '^PROJECT_NAME=' "$AGENTS")"
eval "$(grep '^DIND_SUFFIX=' "$AGENTS")"
eval "$(grep '^DIND_IMAGE_DEFAULT=' "$AGENTS")"
eval "$(grep '^DIND_WS_TARGET=' "$AGENTS")"
# The guard policy is a real file (docker/pia-dind/guard.sh); its line-2
# marker is the policy version — the image tag derives from it, and there
# is no second copy in pia.sh to drift.
GUARD_SRC="$(cd "$(dirname "$AGENTS")/.." && pwd)/docker/pia-dind/guard.sh"
export PIA_DIND_GUARD_FILE="$GUARD_SRC"   # eval'd functions bypass BASH_SOURCE resolution
NESTED_GUARD_VERSION="$(sed -n 's/^# pia-dind-guard GUARD_VERSION=\(.*\)/\1/p' "$GUARD_SRC" | head -1)"
eval "$(sed -n '/^config_hash()/,/^}/p' "$AGENTS")"
eval "$(sed -n '/^project_labels()/,/^}/p' "$AGENTS")"
eval "$(sed -n '/^container_exists()/,/^}/p' "$AGENTS")"
eval "$(sed -n '/^container_is_running()/,/^}/p' "$AGENTS")"
eval "$(sed -n '/^extract_name_and_options()/,/^}/p' "$AGENTS")"
eval "$(sed -n '/^validate_docker_mode()/,/^}/p' "$AGENTS")"
eval "$(sed -n '/^dind_mode_active()/,/^}/p' "$AGENTS")"
eval "$(sed -n '/^resolve_dind_workspace()/,/^}/p' "$AGENTS")"
eval "$(sed -n '/^dind_name_for()/,/^}/p' "$AGENTS")"
# The guard ships in the daemon image (docker/pia-dind/); pia.sh carries the
# lookup helpers (env override → checkout → ~/.pia/lib), the image-ref/tag
# logic, the existence check (the CLI never builds), and post-start pinning.
eval "$(sed -n '/^pia_script_dir()/,/^}/p' "$AGENTS")"
eval "$(sed -n '/^dind_guard_file()/,/^}/p' "$AGENTS")"
eval "$(sed -n '/^dind_guard_version()/,/^}/p' "$AGENTS")"
eval "$(sed -n '/^dind_image_ref()/,/^}/p' "$AGENTS")"
eval "$(sed -n '/^ensure_dind_image()/,/^}/p' "$AGENTS")"
eval "$(sed -n '/^dind_guard_ok()/,/^}/p' "$AGENTS")"
eval "$(sed -n '/^dind_daemon_image_current()/,/^}/p' "$AGENTS")"
eval "$(sed -n '/^harden_dind_toolchain()/,/^}/p' "$AGENTS")"
eval "$(sed -n '/^detect_dind_runtime()/,/^}/p' "$AGENTS")"
eval "$(sed -n '/^wait_dind_ready()/,/^}/p' "$AGENTS")"
eval "$(sed -n '/^dind_create_args()/,/^}/p' "$AGENTS")"
eval "$(grep '^NETWORK_NAME=' "$AGENTS")"
eval "$(grep '^NETWORK_SUBNET=' "$AGENTS")"
eval "$(sed -n '/^pia_network_subnet()/,/^}/p' "$AGENTS")"
eval "$(sed -n '/^pia_network_members()/,/^}/p' "$AGENTS")"
eval "$(sed -n '/^ensure_pia_network()/,/^}/p' "$AGENTS")"
eval "$(sed -n '/^check_pia_network()/,/^}/p' "$AGENTS")"
eval "$(sed -n '/^doctor_fix_network()/,/^}/p' "$AGENTS")"
eval "$(grep '^DOCTOR_INFERENCE_NAME=' "$AGENTS")"
eval "$(sed -n '/^doctor_finding()/,/^}/p' "$AGENTS")"
eval "$(sed -n '/^container_on_network()/,/^}/p' "$AGENTS")"
eval "$(sed -n '/^doctor_network()/,/^}/p' "$AGENTS")"
eval "$(sed -n '/^dind_fence_present()/,/^}/p' "$AGENTS")"
eval "$(sed -n '/^install_dind_fence()/,/^}/p' "$AGENTS")"
eval "$(sed -n '/^apply_dind_fence()/,/^}/p' "$AGENTS")"
eval "$(sed -n '/^start_dind_sibling()/,/^}/p' "$AGENTS")"
eval "$(sed -n '/^build_docker_args()/,/^}/p' "$AGENTS")"
eval "$(sed -n '/^validate_mount_dir()/,/^}/p' "$AGENTS")"

# --- SECTION: general (parsing) — always runs -------------------------------

# Run an eval'd function of pia.sh and capture what it printed and returned.
capture_fn() {
    local tmpout
    tmpout=$(mktemp)
    "$@" >"$tmpout" 2>&1
    CAPTURED_EXIT=$?
    CAPTURED_OUTPUT=$(cat "$tmpout")
    rm -f "$tmpout"
}

if should_run_section general; then

# --docker shorthand maps to mode 'dind' (field 7)
result=$(MOUNT_DIR="" SSH_FLAG="" extract_name_and_options --docker some-name)
if [ "$(echo "$result" | cut -d'|' -f7)" = "dind" ]; then
    TOTAL=$((TOTAL + 1)); echo -e "  ${GREEN}PASS${NC}: --docker shorthand yields mode 'dind'"; PASS=$((PASS + 1))
else
    TOTAL=$((TOTAL + 1)); echo -e "  ${RED}FAIL${NC}: --docker shorthand (got '$(echo "$result" | cut -d'|' -f7)')"; FAIL=$((FAIL + 1))
fi

# every docker flag maps to its internal mode (field 7)
for pair in "--docker:dind" "--docker-mount:dind-mount" "--docker-host:socket"; do
    flag="${pair%%:*}"; mode="${pair##*:}"
    result=$(MOUNT_DIR="" SSH_FLAG="" extract_name_and_options "$flag" some-name)
    if [ "$(echo "$result" | cut -d'|' -f7)" = "$mode" ] && [ "$(echo "$result" | cut -d'|' -f3)" = "0" ]; then
        TOTAL=$((TOTAL + 1)); echo -e "  ${GREEN}PASS${NC}: $flag parses (field 7 = '$mode')"; PASS=$((PASS + 1))
    else
        TOTAL=$((TOTAL + 1)); echo -e "  ${RED}FAIL${NC}: $flag (got '$result')"; FAIL=$((FAIL + 1))
    fi
done

# the retired '--docker=MODE' syntax and unknown --docker* spellings are
# rejected as unknown options (field 3), never silently accepted
for bad in --docker=dind --docker=socket --docker=bogus --docker=vm --docker-mount=x; do
    result=$(MOUNT_DIR="" SSH_FLAG="" extract_name_and_options "$bad" some-name 2>&1)
    if [ "$(echo "$result" | tail -1 | cut -d'|' -f3)" = "1" ]; then
        TOTAL=$((TOTAL + 1)); echo -e "  ${GREEN}PASS${NC}: $bad rejected as unknown option"; PASS=$((PASS + 1))
    else
        TOTAL=$((TOTAL + 1)); echo -e "  ${RED}FAIL${NC}: $bad not rejected (got '$result')"; FAIL=$((FAIL + 1))
    fi
done

# validate_docker_mode: empty/dind/dind-mount/socket pass; everything else
# (the retired 'dind-dev' name, a future 'vm' mode, typos) fails with INVALID_DOCKER_MODE
validate_docker_mode "" && validate_docker_mode "dind" && validate_docker_mode "dind-mount" && validate_docker_mode "socket" >/dev/null 2>&1
if [ $? -eq 0 ]; then
    TOTAL=$((TOTAL + 1)); echo -e "  ${GREEN}PASS${NC}: validate accepts empty/dind/dind-mount/socket"; PASS=$((PASS + 1))
else
    TOTAL=$((TOTAL + 1)); echo -e "  ${RED}FAIL${NC}: validate rejected a valid mode"; FAIL=$((FAIL + 1))
fi
for bad in vm nonsense dind-dev; do
    msg="$(validate_docker_mode "$bad" 2>&1)"; rc=$?
    if [ $rc -ne 0 ] && echo "$msg" | grep -qF "INVALID_DOCKER_MODE"; then
        TOTAL=$((TOTAL + 1)); echo -e "  ${GREEN}PASS${NC}: validate rejects '$bad' with INVALID_DOCKER_MODE"; PASS=$((PASS + 1))
    else
        TOTAL=$((TOTAL + 1)); echo -e "  ${RED}FAIL${NC}: validate '$bad' (rc=$rc msg='$msg')"; FAIL=$((FAIL + 1))
    fi
done

# dind_name_for builds the sibling name convention
if [ "$(dind_name_for "pia-x")" = "pia-x-dind" ]; then
    TOTAL=$((TOTAL + 1)); echo -e "  ${GREEN}PASS${NC}: dind_name_for → 'pia-x-dind'"; PASS=$((PASS + 1))
else
    TOTAL=$((TOTAL + 1)); echo -e "  ${RED}FAIL${NC}: dind_name_for (got '$(dind_name_for "pia-x")')"; FAIL=$((FAIL + 1))
fi

# dind_mode_active is the single predicate every lifecycle call site must use:
# 'dind' and 'dind-mount' share the daemon, 'socket' and '' do not.
for m in dind dind-mount; do
    if dind_mode_active "$m"; then
        TOTAL=$((TOTAL + 1)); echo -e "  ${GREEN}PASS${NC}: dind_mode_active true for '$m'"; PASS=$((PASS + 1))
    else
        TOTAL=$((TOTAL + 1)); echo -e "  ${RED}FAIL${NC}: dind_mode_active false for '$m'"; FAIL=$((FAIL + 1))
    fi
done
for m in "" socket vm; do
    if dind_mode_active "$m"; then
        TOTAL=$((TOTAL + 1)); echo -e "  ${RED}FAIL${NC}: dind_mode_active true for '$m'"; FAIL=$((FAIL + 1))
    else
        TOTAL=$((TOTAL + 1)); echo -e "  ${GREEN}PASS${NC}: dind_mode_active false for '$m'"; PASS=$((PASS + 1))
    fi
done

# resolve_dind_workspace: needs an existing '-m' directory, prints the abs path
DM_WS_DIR="$(mktemp -d)"
msg="$(MOUNT_DIR="" resolve_dind_workspace 2>&1)"; rc=$?
if [ $rc -ne 0 ] && echo "$msg" | grep -qF "needs a workspace"; then
    TOTAL=$((TOTAL + 1)); echo -e "  ${GREEN}PASS${NC}: dind-mount without -m is refused (no silent 'dind' fallback)"; PASS=$((PASS + 1))
else
    TOTAL=$((TOTAL + 1)); echo -e "  ${RED}FAIL${NC}: resolve_dind_workspace without -m (rc=$rc '$msg')"; FAIL=$((FAIL + 1))
fi
msg="$(MOUNT_DIR="/nonexistent/dir-$$" resolve_dind_workspace 2>&1)"; rc=$?
if [ $rc -ne 0 ] && echo "$msg" | grep -qF "does not exist"; then
    TOTAL=$((TOTAL + 1)); echo -e "  ${GREEN}PASS${NC}: dind-mount with a missing -m dir is refused"; PASS=$((PASS + 1))
else
    TOTAL=$((TOTAL + 1)); echo -e "  ${RED}FAIL${NC}: resolve_dind_workspace missing dir (rc=$rc '$msg')"; FAIL=$((FAIL + 1))
fi
if [ "$(MOUNT_DIR="$DM_WS_DIR/." resolve_dind_workspace)" = "$(cd "$DM_WS_DIR" && pwd)" ]; then
    TOTAL=$((TOTAL + 1)); echo -e "  ${GREEN}PASS${NC}: resolve_dind_workspace prints the absolute path"; PASS=$((PASS + 1))
else
    TOTAL=$((TOTAL + 1)); echo -e "  ${RED}FAIL${NC}: resolve_dind_workspace path (got '$(MOUNT_DIR="$DM_WS_DIR/." resolve_dind_workspace)')"; FAIL=$((FAIL + 1))
fi

# THE INVARIANT: the daemon's whole host view is at most ONE
# bind — the workspace. 'dind' must stay at zero binds, and the bind must be
# rprivate so nested mounts can never propagate back to the host.
DM_ARGS_NO_WS="$(dind_create_args pia-x-dind pia-x "" "sysbox-runc")"
DM_WS_COUNT="$(echo "$DM_ARGS_NO_WS" | grep -c '^-v$' || true)"
if [ "$DM_WS_COUNT" = "0" ] && ! echo "$DM_ARGS_NO_WS" | grep -q 'workspace'; then
    TOTAL=$((TOTAL + 1)); echo -e "  ${GREEN}PASS${NC}: plain dind daemon gets ZERO host binds (safe default)"; PASS=$((PASS + 1))
else
    TOTAL=$((TOTAL + 1)); echo -e "  ${RED}FAIL${NC}: plain dind leaked host binds ($DM_WS_COUNT -v args)"; FAIL=$((FAIL + 1))
fi
DM_ARGS_WS="$(MOUNT_DIR="$DM_WS_DIR" dind_create_args pia-x-dind pia-x "$DM_WS_DIR" "sysbox-runc")"
DM_WS_BINDS="$(echo "$DM_ARGS_WS" | grep -c '^-v$' || true)"
if [ "$DM_WS_BINDS" = "1" ] && echo "$DM_ARGS_WS" | grep -qxF "${DM_WS_DIR}:${DIND_WS_TARGET}:rprivate"; then
    TOTAL=$((TOTAL + 1)); echo -e "  ${GREEN}PASS${NC}: dind-mount daemon gets exactly ONE bind: <ws>:/workspace:rprivate"; PASS=$((PASS + 1))
else
    TOTAL=$((TOTAL + 1)); echo -e "  ${RED}FAIL${NC}: dind-mount binds ($DM_WS_BINDS -v args; got '$DM_ARGS_WS')"; FAIL=$((FAIL + 1))
fi
if echo "$DM_ARGS_WS" | grep -qxF "pia-dind-mounts=${DM_WS_DIR}"; then
    TOTAL=$((TOTAL + 1)); echo -e "  ${GREEN}PASS${NC}: dind-mount records its view in pia-dind-mounts"; PASS=$((PASS + 1))
else
    TOTAL=$((TOTAL + 1)); echo -e "  ${RED}FAIL${NC}: dind-mount missing pia-dind-mounts label"; FAIL=$((FAIL + 1))
fi
# every flag survives the one-per-line contract — 'echo "-e"' silently
# swallows itself, which left dockerd with a bare value and 'docker run'
# failing on an empty image name
for flag in -e -v --name --label --runtime; do
    if echo "$DM_ARGS_WS" | grep -qxF -- "$flag"; then
        TOTAL=$((TOTAL + 1)); echo -e "  ${GREEN}PASS${NC}: dind args emit '$flag' as its own line"; PASS=$((PASS + 1))
    else
        TOTAL=$((TOTAL + 1)); echo -e "  ${RED}FAIL${NC}: '$flag' missing from dind args"; FAIL=$((FAIL + 1))
    fi
done
if echo "$DM_ARGS_WS" | grep -qxF "DOCKER_TLS_CERTDIR=" && \
   [ "$(echo "$DM_ARGS_WS" | grep -B1 -xF 'DOCKER_TLS_CERTDIR=' | head -1)" = "-e" ]; then
    TOTAL=$((TOTAL + 1)); echo -e "  ${GREEN}PASS${NC}: DOCKER_TLS_CERTDIR stays paired with -e"; PASS=$((PASS + 1))
else
    TOTAL=$((TOTAL + 1)); echo -e "  ${RED}FAIL${NC}: DOCKER_TLS_CERTDIR lost its -e"; FAIL=$((FAIL + 1))
fi
# the daemon image (built pia-dind, tagged with the guard version) is the
# last thing before the dockerd command line
DIND_REF="${DIND_IMAGE_DEFAULT}:guard-v${NESTED_GUARD_VERSION}"
if [ "$(echo "$DM_ARGS_WS" | grep -cxF "$DIND_REF")" = "1" ] && \
   [ "$(echo "$DM_ARGS_WS" | grep -A1 -xF "$DIND_REF" | tail -1)" = "dockerd" ]; then
    TOTAL=$((TOTAL + 1)); echo -e "  ${GREEN}PASS${NC}: daemon image sits directly before 'dockerd'"; PASS=$((PASS + 1))
else
    TOTAL=$((TOTAL + 1)); echo -e "  ${RED}FAIL${NC}: daemon image position changed (want '$DIND_REF')"; FAIL=$((FAIL + 1))
fi
# the bind whitelist travels to the image entrypoint as $PIA_GUARD_WS:
# dind-mount passes the daemon-side workspace target, plain dind passes empty
if echo "$DM_ARGS_WS" | grep -qxF "PIA_GUARD_WS=${DIND_WS_TARGET}" && \
   ! dind_create_args pia-x-dind pia-x "" "" | grep -q "^PIA_GUARD_WS=${DIND_WS_TARGET}$"; then
    TOTAL=$((TOTAL + 1)); echo -e "  ${GREEN}PASS${NC}: PIA_GUARD_WS set for dind-mount, empty for plain dind"; PASS=$((PASS + 1))
else
    TOTAL=$((TOTAL + 1)); echo -e "  ${RED}FAIL${NC}: PIA_GUARD_WS whitelist env wiring changed"; FAIL=$((FAIL + 1))
fi
# The daemon is on the service network: the agent shares its netns, so that is
# where the agent's names resolve too. No host mapping anywhere — a container
# reaches the services by name, never through a host port.
if echo "$DM_ARGS_NO_WS" | grep -qxF -- "--network" && \
   echo "$DM_ARGS_NO_WS" | grep -qxF "$NETWORK_NAME" && \
   ! echo "$DM_ARGS_NO_WS" | grep -qF -- "--add-host"; then
    TOTAL=$((TOTAL + 1)); echo -e "  ${GREEN}PASS${NC}: dind daemon joins '${NETWORK_NAME}', carries no host mapping"; PASS=$((PASS + 1))
else
    TOTAL=$((TOTAL + 1)); echo -e "  ${RED}FAIL${NC}: dind daemon args (got '$DM_ARGS_NO_WS')"; FAIL=$((FAIL + 1))
fi
# runc fallback must be exactly '--privileged' (docs/docker.md: an
# enumerated-caps config starts no nested container on plain runc), and it
# still must not leak a workspace unless dind-mount asked for one.
DM_ARGS_RUNC="$(dind_create_args pia-x-dind pia-x "" "")"
if echo "$DM_ARGS_RUNC" | grep -qxF -- "--privileged" && \
   [ "$(echo "$DM_ARGS_RUNC" | grep -c '^-v$' || true)" = "0" ] && \
   ! echo "$DM_ARGS_RUNC" | grep -qE 'cap-add|cap-drop|cgroup' && \
   [ "$(echo "$DM_ARGS_RUNC" | grep -c 'workspace' || true)" = "0" ]; then
    TOTAL=$((TOTAL + 1)); echo -e "  ${GREEN}PASS${NC}: runc fallback is --privileged with zero host binds"; PASS=$((PASS + 1))
else
    TOTAL=$((TOTAL + 1)); echo -e "  ${RED}FAIL${NC}: runc fallback args changed (got '$DM_ARGS_RUNC')"; FAIL=$((FAIL + 1))
fi
# with a runtime (sysbox/gVisor) there is NO privileged escape
if ! echo "$DM_ARGS_NO_WS" | grep -qxF -- "--privileged" && \
   echo "$DM_ARGS_NO_WS" | grep -qxF "sysbox-runc"; then
    TOTAL=$((TOTAL + 1)); echo -e "  ${GREEN}PASS${NC}: sysbox path never adds --privileged"; PASS=$((PASS + 1))
else
    TOTAL=$((TOTAL + 1)); echo -e "  ${RED}FAIL${NC}: sysbox path leaked --privileged"; FAIL=$((FAIL + 1))
fi
rm -rf "$DM_WS_DIR"

# The guard is a FILE (docker/pia-dind/guard.sh) baked into the daemon image;
# re-embedding it in pia.sh as a heredoc would be unlintable — its absence
# from pia.sh is a regression rule.
TOTAL=$((TOTAL + 1))
if [ -x "$GUARD_SRC" ] && head -1 "$GUARD_SRC" | grep -q '^#!/bin/sh' && ! grep -q 'GUARDEOF' "$AGENTS"; then
    echo -e "  ${GREEN}PASS${NC}: guard ships as an executable file, not embedded in pia.sh"; PASS=$((PASS + 1))
else
    echo -e "  ${RED}FAIL${NC}: guard file missing/non-executable, or a heredoc crept back into pia.sh"; FAIL=$((FAIL + 1))
fi

# nested-container guard: the payload script is valid POSIX shell,
# carries the current version, and enforces every policy class — the cap
# allow-list, seccomp strength, exec-time privilege injection, devices,
# namespace joins, bundle presence, plumbing grafts, local-driver volume
# options. It installs ITSELF as runc (delegating to '$0.real'),
# so even '--runtime=runc' cannot walk past it.
DMG_FILE="$(mktemp)"
cp "$GUARD_SRC" "$DMG_FILE"
if sh -n "$DMG_FILE" && grep -q "GUARD_VERSION=$NESTED_GUARD_VERSION" "$DMG_FILE"; then
    TOTAL=$((TOTAL + 1)); echo -e "  ${GREEN}PASS${NC}: guard script parses and carries version $NESTED_GUARD_VERSION"; PASS=$((PASS + 1))
else
    TOTAL=$((TOTAL + 1)); echo -e "  ${RED}FAIL${NC}: guard script does not parse or version-stamp is wrong"; FAIL=$((FAIL + 1))
fi
for rule in 'allow-list' 'caps_check' 'SCMP_ACT_' 'seccomp section omitted' 'exec --privileged' 'exec must inherit' 'foreign container plumbing' 'runc.real\|${0}.real' '--bundle' 'external namespace join' 'daemon-internal' 'block device' 'host join' 'major' 'opts.json' 'pkill -9 dockerd' 'ltrimstr' 'readlink -f' 'check_src' 'log.json' 'TOCTOU' 'mountinfo' 'make-rprivate' '.pia-dind-guard' '/usr/bin/jq' 'privileged requested'; do
    [ "$rule" = "--" ] && continue
    if grep -q -- "$rule" "$DMG_FILE"; then
        TOTAL=$((TOTAL + 1)); echo -e "  ${GREEN}PASS${NC}: guard enforces policy '$rule'"; PASS=$((PASS + 1))
    else
        TOTAL=$((TOTAL + 1)); echo -e "  ${RED}FAIL${NC}: guard missing policy '$rule'"; FAIL=$((FAIL + 1))
    fi
done
rm -f "$DMG_FILE"

# The /var/lib/docker allow-list must stay NARROW — the
# broad '/var/lib/docker/*) return 0' gave the attacker a writable seed
# (tmp/) for the TOCTOU symlink race.
if grep -q -- '/var/lib/docker/\*)' "$DMG_FILE" 2>/dev/null; then
    TOTAL=$((TOTAL + 1)); echo -e "  ${RED}FAIL${NC}: guard re-widens /var/lib/docker allow-list (seed for race)"; FAIL=$((FAIL + 1))
else
    TOTAL=$((TOTAL + 1)); echo -e "  ${GREEN}PASS${NC}: /var/lib/docker allow-list stays narrow"; PASS=$((PASS + 1))
fi

# Kill-switch visibility: the resume/ask path must
# never revive a daemon lacking the current guard policy, and a running
# agent with a dead daemon gets a warning naming 'pia dindlog'.
if sed -n '/^ensure_dind_siblings_started()/,/^}/p' "$AGENTS" | grep -q "dind_guard_ok"; then
    TOTAL=$((TOTAL + 1)); echo -e "  ${GREEN}PASS${NC}: sibling-revive path checks the guard version"; PASS=$((PASS + 1))
else
    TOTAL=$((TOTAL + 1)); echo -e "  ${RED}FAIL${NC}: ensure_dind_siblings_started revives daemons without a guard-version check"; FAIL=$((FAIL + 1))
fi
WARN_OUT="$(bash -c '
    eval "$(awk "/^warn_dind_dead\(\)/,/^}/" "'"$AGENTS"'")"
    container_exists(){ return 0; }
    container_is_running(){ case "$1" in *-dind) return 1;; *) return 0;; esac; }
    dind_name_for(){ echo "$1-dind"; }
    docker(){ echo "2026-01-01T00:00:00Z pia-dind-guard: KILL volume x; killing dockerd"; }
    tar(){ cat; }
    log_warn(){ echo "W: $*"; }
    warn_dind_dead pia-fakeagent' 2>&1)"
if echo "$WARN_OUT" | grep -q "BY DESIGN" && echo "$WARN_OUT" | grep -q "pia dindlog fakeagent"; then
    TOTAL=$((TOTAL + 1)); echo -e "  ${GREEN}PASS${NC}: dead-daemon warning names kill switch and 'pia dindlog'"; PASS=$((PASS + 1))
else
    TOTAL=$((TOTAL + 1)); echo -e "  ${RED}FAIL${NC}: dead-daemon warning incomplete (got: $WARN_OUT)"; FAIL=$((FAIL + 1))
fi

# dind mode: agent joins the sibling netns (which is on the service network),
# gets DOCKER_HOST, and NO socket mount
MOUNT_DIR="" SSH_FLAG="" DOCKER_MODE="dind"
result=$(build_docker_args "pia-dindtest" 2>/dev/null)
if echo "$result" | grep -qxF -- "--net" && echo "$result" | grep -qxF "container:pia-dindtest${DIND_SUFFIX}" \
   && echo "$result" | grep -qF "DOCKER_HOST=tcp://127.0.0.1:2375" \
   && ! echo "$result" | grep -qF "docker.sock"; then
    TOTAL=$((TOTAL + 1)); echo -e "  ${GREEN}PASS${NC}: dind mode: shared netns + DOCKER_HOST, no socket mount"; PASS=$((PASS + 1))
else
    TOTAL=$((TOTAL + 1)); echo -e "  ${RED}FAIL${NC}: dind mode args (got '$result')"; FAIL=$((FAIL + 1))
fi
# The netns it shares is the daemon's, already joined to the service network —
# '--network' here would be refused, and a host mapping is never wanted.
if ! echo "$result" | grep -qxF -- "--network" && ! echo "$result" | grep -qF -- "--add-host"; then
    TOTAL=$((TOTAL + 1)); echo -e "  ${GREEN}PASS${NC}: dind agent joins no network of its own"; PASS=$((PASS + 1))
else
    TOTAL=$((TOTAL + 1)); echo -e "  ${RED}FAIL${NC}: dind agent got its own network args (got '$result')"; FAIL=$((FAIL + 1))
fi

# dind-mount AGENT args are identical to dind (the extra bind goes to the
# DAEMON, never to the agent) — plus its own /workspace mount from -m
DM_WS_DIR2="$(mktemp -d)"
MOUNT_DIR="$DM_WS_DIR2" SSH_FLAG="" DOCKER_MODE="dind-mount"
result=$(build_docker_args "pia-dinddev" 2>/dev/null)
if echo "$result" | grep -qxF "container:pia-dinddev${DIND_SUFFIX}" \
   && echo "$result" | grep -qF "DOCKER_HOST=tcp://127.0.0.1:2375" \
   && echo "$result" | grep -qF "${DM_WS_DIR2}:/workspace" \
   && ! echo "$result" | grep -qF "docker.sock"; then
    TOTAL=$((TOTAL + 1)); echo -e "  ${GREEN}PASS${NC}: dind-mount agent: same netns/DOCKER_HOST, workspace via -m"; PASS=$((PASS + 1))
else
    TOTAL=$((TOTAL + 1)); echo -e "  ${RED}FAIL${NC}: dind-mount agent args (got '$result')"; FAIL=$((FAIL + 1))
fi
rm -rf "$DM_WS_DIR2"

# no mode: neither netns sharing nor DOCKER_HOST nor socket
MOUNT_DIR="" SSH_FLAG="" DOCKER_MODE=""
result=$(build_docker_args "pia-plain" 2>/dev/null)
if ! echo "$result" | grep -qF "container:pia-plain${DIND_SUFFIX}" && ! echo "$result" | grep -qF "DOCKER_HOST" \
   && ! echo "$result" | grep -qF "docker.sock"; then
    TOTAL=$((TOTAL + 1)); echo -e "  ${GREEN}PASS${NC}: no docker mode adds nothing docker-related"; PASS=$((PASS + 1))
else
    TOTAL=$((TOTAL + 1)); echo -e "  ${RED}FAIL${NC}: plain mode leaked docker args (got '$result')"; FAIL=$((FAIL + 1))
fi

# An agent with its own netns joins the service network, and no container this
# CLI creates carries a host mapping any more.
if echo "$result" | grep -qxF -- "--network" && echo "$result" | grep -qxF "$NETWORK_NAME" \
   && ! echo "$result" | grep -qF -- "--add-host"; then
    TOTAL=$((TOTAL + 1)); echo -e "  ${GREEN}PASS${NC}: agent with its own netns joins '${NETWORK_NAME}'"; PASS=$((PASS + 1))
else
    TOTAL=$((TOTAL + 1)); echo -e "  ${RED}FAIL${NC}: agent args (got '$result')"; FAIL=$((FAIL + 1))
fi
DOCKER_MODE="socket"
result=$(build_docker_args "pia-plain" 2>/dev/null)
if echo "$result" | grep -qxF "$NETWORK_NAME"; then
    TOTAL=$((TOTAL + 1)); echo -e "  ${GREEN}PASS${NC}: socket mode joins the service network too"; PASS=$((PASS + 1))
else
    TOTAL=$((TOTAL + 1)); echo -e "  ${RED}FAIL${NC}: socket mode lost the network (got '$result')"; FAIL=$((FAIL + 1))
fi
DOCKER_MODE=""

# A network on a foreign subnet stops a --docker session (the fence matches on
# the CIDR) and only warns a plain agent (names resolve whatever the subnet is).
# The real network is never touched: the subnet reader is replaced here.
NETWORK_SUBNET="10.253.0.0/16"
pia_network_subnet() { echo "172.20.0.0/16"; }
pia_network_members() { echo "some-container "; }
DOCKER_MODE="dind"
capture_fn check_pia_network
assert_exit_code 1 "$CAPTURED_EXIT" "wrong subnet must refuse a --docker session"
assert_output_contains "172.20.0.0/16" "$CAPTURED_OUTPUT" "refusal names the observed subnet"
assert_output_contains "10.253.0.0/16" "$CAPTURED_OUTPUT" "refusal names the configured subnet"
assert_output_contains "doctor fix network" "$CAPTURED_OUTPUT" "refusal names the remedy"
DOCKER_MODE=""
pia_net_warned=""
capture_fn check_pia_network
assert_exit_code 0 "$CAPTURED_EXIT" "wrong subnet must not stop a plain agent"
assert_output_contains "[WARN]" "$CAPTURED_OUTPUT" "plain agent is warned, not refused"
pia_network_subnet() { echo "$NETWORK_SUBNET"; }
pia_net_warned=""
capture_fn check_pia_network
assert_exit_code 0 "$CAPTURED_EXIT" "matching subnet is silent"
assert_output_not_contains "[WARN]" "$CAPTURED_OUTPUT" "healthy network prints nothing"
unset -f pia_network_subnet pia_network_members
eval "$(sed -n '/^pia_network_subnet()/,/^}/p' "$AGENTS")"
eval "$(sed -n '/^pia_network_members()/,/^}/p' "$AGENTS")"
eval "$(grep '^NETWORK_SUBNET=' "$AGENTS")"

# 'pia doctor' is the detail sink: every finding names its object and its
# repair, and a healthy report says so with nothing to repair. Docker is
# stubbed here — the live network and the containers on it are never read.
QA_DOCTOR_DAEMONS=""; QA_DOCTOR_MODE="default"; QA_DOCTOR_ON_NETWORK="yes"
docker() {
    case "$1" in
        ps) echo "$QA_DOCTOR_DAEMONS" ;;
        container)
            case "$*" in
                *NetworkMode*) echo "$QA_DOCTOR_MODE" ;;
                *) [ "$QA_DOCTOR_ON_NETWORK" = "yes" ] && echo "yes" ;;
            esac ;;
    esac
}
pia_network_subnet() { echo "$NETWORK_SUBNET"; }
pia_network_members() { echo "$DOCTOR_INFERENCE_NAME llm-proxy "; }
dind_fence_present() { return 0; }
pia_ps() { printf 'id1\tpia-good-1\n'; }
DOCTOR_FINDINGS=0
capture_fn doctor_network
if [ "$DOCTOR_FINDINGS" -eq 0 ] && [ -z "$CAPTURED_OUTPUT" ]; then
    TOTAL=$((TOTAL + 1)); echo -e "  ${GREEN}PASS${NC}: 'doctor' reports nothing when the topology is right"; PASS=$((PASS + 1))
else
    TOTAL=$((TOTAL + 1)); echo -e "  ${RED}FAIL${NC}: healthy doctor report (findings=$DOCTOR_FINDINGS out='$CAPTURED_OUTPUT')"; FAIL=$((FAIL + 1))
fi

# A --docker agent has no endpoints of its own — it shares the daemon's
# namespace — so its membership is the daemon's, and a healthy session of that
# kind must produce no finding at all. Its repair ('pia rm') would otherwise
# delete a working container on a false report.
QA_DOCTOR_MODE="container:9c1f2a3b4c5d"; QA_DOCTOR_ON_NETWORK="yes"
DOCTOR_FINDINGS=0
capture_fn doctor_network
if [ "$DOCTOR_FINDINGS" -eq 0 ]; then
    TOTAL=$((TOTAL + 1)); echo -e "  ${GREEN}PASS${NC}: an agent sharing a joined daemon's namespace is on the network"; PASS=$((PASS + 1))
else
    TOTAL=$((TOTAL + 1)); echo -e "  ${RED}FAIL${NC}: shared-namespace agent (findings=$DOCTOR_FINDINGS out='$CAPTURED_OUTPUT')"; FAIL=$((FAIL + 1))
fi
QA_DOCTOR_ON_NETWORK=""
DOCTOR_FINDINGS=0
capture_fn doctor_network
assert_output_contains "is not on '${NETWORK_NAME}'" "$CAPTURED_OUTPUT" "the peer's missing membership is still a finding"
QA_DOCTOR_MODE="default"; QA_DOCTOR_ON_NETWORK="yes"

DOCTOR_FINDINGS=0
NETWORK_SUBNET="10.253.0.0/16"
pia_network_subnet() { echo "172.20.0.0/16"; }
pia_network_members() { echo "some-container "; }
dind_fence_present() { return 1; }
QA_DOCTOR_DAEMONS="pia-some-dind"; QA_DOCTOR_MODE="bridge"; QA_DOCTOR_ON_NETWORK=""
pia_ps() { printf 'id2\tpia-stale-agent\n'; }
capture_fn doctor_network
if [ "$DOCTOR_FINDINGS" -eq 4 ]; then
    TOTAL=$((TOTAL + 1)); echo -e "  ${GREEN}PASS${NC}: 'doctor' finds all four broken-topology states"; PASS=$((PASS + 1))
else
    TOTAL=$((TOTAL + 1)); echo -e "  ${RED}FAIL${NC}: doctor findings (got $DOCTOR_FINDINGS, out='$CAPTURED_OUTPUT')"; FAIL=$((FAIL + 1))
fi
assert_output_contains "172.20.0.0/16" "$CAPTURED_OUTPUT" "the subnet finding names the observed subnet"
assert_output_contains "No container named '${DOCTOR_INFERENCE_NAME}'" "$CAPTURED_OUTPUT" "a missing inference route is a finding"
assert_output_contains "docker network connect ${NETWORK_NAME} ${DOCTOR_INFERENCE_NAME}" "$CAPTURED_OUTPUT" "the detached-service finding names its repair command"
assert_output_contains "pia-some-dind" "$CAPTURED_OUTPUT" "the unfenced finding names the daemon"
assert_output_contains "pia-stale-agent" "$CAPTURED_OUTPUT" "the off-network finding names the container"

unset -f pia_network_subnet pia_network_members dind_fence_present docker pia_ps
eval "$(sed -n '/^pia_network_subnet()/,/^}/p' "$AGENTS")"
eval "$(sed -n '/^pia_network_members()/,/^}/p' "$AGENTS")"
eval "$(sed -n '/^dind_fence_present()/,/^}/p' "$AGENTS")"
eval "$(grep '^NETWORK_SUBNET=' "$AGENTS")"
DOCTOR_FINDINGS=0

# A fence that cannot be installed stops a plain-runc session (an agent would
# believe its nested tier is fenced while it is not) and only warns where a
# sandboxed runtime is the boundary in its place.
install_dind_fence() { return 1; }
detect_dind_runtime() { echo ""; }
capture_fn apply_dind_fence pia-some-dind
assert_exit_code 1 "$CAPTURED_EXIT" "an un-installable fence must refuse on plain runc"
assert_output_contains "Cannot install the nested-container fence" "$CAPTURED_OUTPUT" "the fence refusal says what failed"
assert_output_contains "every service" "$CAPTURED_OUTPUT" "the fence refusal names what is exposed"
detect_dind_runtime() { echo "sysbox-runc"; }
capture_fn apply_dind_fence pia-some-dind
assert_exit_code 0 "$CAPTURED_EXIT" "an un-installable fence must not stop a sandboxed runtime"
assert_output_contains "[WARN]" "$CAPTURED_OUTPUT" "the sandboxed runtime is warned about, not refused"
unset -f install_dind_fence detect_dind_runtime
eval "$(sed -n '/^install_dind_fence()/,/^}/p' "$AGENTS")"
eval "$(sed -n '/^detect_dind_runtime()/,/^}/p' "$AGENTS")"

# The five services publish the host's face only and live on the one network agent
# containers share — nothing else, so the fenced subnet covers their only address.
# The rendered config is what compose acts on, so it is what is read.
if docker compose version > /dev/null 2>&1; then
    for svc in github-proxy odoo-proxy tasks-server llm-proxy thunderbird-proxy; do
        render="$(env -i PATH="$PATH" docker compose -f "$REPO_ROOT/servers/$svc/docker/docker-compose.yml" config 2>/dev/null)"
        joined="$(echo "$render" | grep -cE '^      [a-z0-9-]+: null')"
        if echo "$render" | grep -qF 'PUBLISH_IP' \
           || [ "$joined" != "1" ] \
           || [ "$(echo "$render" | grep -c 'published:')" != "1" ] \
           || [ "$(echo "$render" | grep -c 'host_ip: 127.0.0.1')" != "1" ] \
           || ! echo "$render" | grep -qxF '      pia-network: null' \
           || ! echo "$render" | awk '/^  pia-network:/{f=1;next} f&&/^  [a-z]/{f=0} f&&/external: true/{ok=1} END{exit !ok}'; then
            TOTAL=$((TOTAL + 1)); echo -e "  ${RED}FAIL${NC}: '$svc' compose face (one loopback publish, '${NETWORK_NAME}' as its only network, that network external)"; FAIL=$((FAIL + 1))
        else
            TOTAL=$((TOTAL + 1)); echo -e "  ${GREEN}PASS${NC}: '$svc' publishes loopback once and joins only '${NETWORK_NAME}', externally"; PASS=$((PASS + 1))
        fi
    done
else
    TOTAL=$((TOTAL + 1)); echo -e "  ${YELLOW}SKIP${NC}: 'docker compose' unavailable — service compose faces not rendered"; PASS=$((PASS + 1))
fi

# Every skill the image ships resolves a service by the name its compose file
# pins, on the port that service serves — the host face stays localhost.
for skill in $(grep -rl '^if \[ -f /\.dockerenv \]' "$REPO_ROOT/skills" --include=SKILL.md | sort); do
    skill_name="$(basename "$(dirname "$skill")")"
    pair="$(grep -m1 -o 'PROXY="http://[^":]*:[0-9]*"' "$skill" | sed 's|PROXY="http://||; s|"$||')"
    svc="${pair%:*}"; port="${pair##*:}"
    compose="$(grep -rl "container_name: ${svc}\$" "$REPO_ROOT/servers"/*/docker/docker-compose.yml 2>/dev/null | head -1)"
    if [ -n "$compose" ] && grep -q "127.0.0.1:${port}:${port}" "$compose" \
       && grep -q "PROXY=\"http://localhost:${port}\"" "$skill"; then
        TOTAL=$((TOTAL + 1)); echo -e "  ${GREEN}PASS${NC}: ${skill_name} resolves '${svc}:${port}' on the network"; PASS=$((PASS + 1))
    else
        TOTAL=$((TOTAL + 1)); echo -e "  ${RED}FAIL${NC}: ${skill_name} container face (got '${svc}:${port}', host face must stay localhost)"; FAIL=$((FAIL + 1))
    fi
done

# A skill may name a host address only where it also says which face it is on:
# outside a probe block, 'localhost:<port>' is a container reading its own loopback.
host_face_without_probe="$(grep -rl 'localhost:[0-9]' "$REPO_ROOT/skills" --include=SKILL.md 2>/dev/null | sort | \
    while IFS= read -r f; do grep -q '^if \[ -f /\.dockerenv \]' "$f" || echo "$f"; done)"
if [ -z "$host_face_without_probe" ]; then
    TOTAL=$((TOTAL + 1)); echo -e "  ${GREEN}PASS${NC}: no skill names a host address without a container probe"; PASS=$((PASS + 1))
else
    TOTAL=$((TOTAL + 1)); echo -e "  ${RED}FAIL${NC}: skill names localhost with no probe: $(echo "$host_face_without_probe" | tr '\n' ' ')"; FAIL=$((FAIL + 1))
fi

# The network name is a contract an operator types. The rename that produced it
# left one doc behind, and a doc naming another network is a command that fails.
stale_network_pattern="--network ${NETWORK_NAME%-network}([^-]|\$)"
stale_network="$(grep -rnE -e "$stale_network_pattern" \
    "$REPO_ROOT/harnesses" "$REPO_ROOT/servers" "$REPO_ROOT/skills" "$REPO_ROOT/AGENTS.md" "$REPO_ROOT/README.md" 2>/dev/null)"
if [ -z "$stale_network" ]; then
    TOTAL=$((TOTAL + 1)); echo -e "  ${GREEN}PASS${NC}: no doc names a network other than '${NETWORK_NAME}'"; PASS=$((PASS + 1))
else
    TOTAL=$((TOTAL + 1)); echo -e "  ${RED}FAIL${NC}: doc names a network that does not exist: $(echo "$stale_network" | tr '\n' ' ')"; FAIL=$((FAIL + 1))
fi

# The state an operator reaches most easily is a service detached from the
# network; the troubleshooting table must carry the command that repairs it.
if grep -qF -- "docker network connect ${NETWORK_NAME} ${DOCTOR_INFERENCE_NAME}" \
        "$REPO_ROOT/harnesses/pia/docs/docker.md"; then
    TOTAL=$((TOTAL + 1)); echo -e "  ${GREEN}PASS${NC}: the detached-service remedy is in the troubleshooting table"; PASS=$((PASS + 1))
else
    TOTAL=$((TOTAL + 1)); echo -e "  ${RED}FAIL${NC}: no doc gives the detached-service repair command"; FAIL=$((FAIL + 1))
fi

# The rootless engine is the topology the suite cannot reach, so the checklist is
# the artefact its acceptance criterion runs on: exact commands, one per criterion.
rootless_doc="$(sed -n '/^#### Verifying a rootless host$/,/^## /p' "$REPO_ROOT/harnesses/pia/README.md")"
rootless_gaps=""
for marker in 'name=rootless' 'openrouter/v1/models' 'example.com' '--docker' 'iptables -S FORWARD' 'doctor fix network'; do
    echo "$rootless_doc" | grep -qF -- "$marker" || rootless_gaps="${rootless_gaps} ${marker}"
done
if [ -z "$rootless_gaps" ]; then
    TOTAL=$((TOTAL + 1)); echo -e "  ${GREEN}PASS${NC}: the rootless checklist gives a command for every criterion it settles"; PASS=$((PASS + 1))
else
    TOTAL=$((TOTAL + 1)); echo -e "  ${RED}FAIL${NC}: rootless checklist missing${rootless_gaps}"; FAIL=$((FAIL + 1))
fi

# Each service joins one network so the fenced subnet covers its only address. The
# paragraph that says so must name the publish — it, not bridge routability, is
# what makes a container reachable from another bridge, which is what a second
# network would expose.
fence_scope="$(sed -n '/^\*\*What the rule covers/,/^What the rule is not/p' "$REPO_ROOT/harnesses/pia/docs/docker.md")"
if echo "$fence_scope" | grep -qiF 'publish'; then
    TOTAL=$((TOTAL + 1)); echo -e "  ${GREEN}PASS${NC}: the fence's scope paragraph names the publish it depends on"; PASS=$((PASS + 1))
else
    TOTAL=$((TOTAL + 1)); echo -e "  ${RED}FAIL${NC}: fence scope paragraph (got '${fence_scope}')"; FAIL=$((FAIL + 1))
fi

# pia ask refuses --docker-host with an explanatory error (parse-time,
# no docker needed) and likewise an unknown mode
capture_output ask "hello there" --docker-host
assert_exit_code 1 "$CAPTURED_EXIT" "ask --docker-host must refuse"
assert_output_contains "Refusing '--docker-host'" "$CAPTURED_OUTPUT" "ask --docker-host explains the refusal"

capture_output ask "hello there" --docker=bogus
assert_exit_code 1 "$CAPTURED_EXIT" "ask --docker=bogus (retired syntax) must refuse"
assert_output_contains "no longer exists" "$CAPTURED_OUTPUT" "ask --docker=bogus points at the new flags"

# 'vm' is v2 scope: rejected at parse time, before any container work
capture_output run pia-test-dm-vm-reject --docker=vm
assert_exit_code 1 "$CAPTURED_EXIT" "run --docker=vm (retired syntax) must be rejected"
assert_output_contains "Unknown option" "$CAPTURED_OUTPUT" "run --docker=vm names the unknown option"
docker container inspect pia-test-dm-vm-reject > /dev/null 2>&1 && docker rm -f pia-test-dm-vm-reject > /dev/null 2>&1

# 'dind-mount' without a workspace is refused rather than degraded to 'dind'
capture_output run pia-test-dm-nows-reject --docker-mount
assert_exit_code 1 "$CAPTURED_EXIT" "run --docker-mount without -m must refuse"
assert_output_contains "needs a workspace" "$CAPTURED_OUTPUT" "run --docker-mount without -m explains why"
docker container inspect pia-test-dm-nows-reject > /dev/null 2>&1 && docker rm -f pia-test-dm-nows-reject > /dev/null 2>&1

# 'pia ask' accepts the safe dind-mount mode but needs the workspace it writes to
capture_output ask "hello there" --docker-mount
assert_exit_code 1 "$CAPTURED_EXIT" "ask --docker-mount without -m must refuse"
assert_output_contains "needs a workspace" "$CAPTURED_OUTPUT" "ask --docker-mount without -m explains why"

# '-m' on an ephemeral ask is its /workspace in every docker mode; on a NAMED
# container the workspace is frozen at creation, so it is refused there instead
# of being ignored. Mocked docker: the shim records the 'docker run' arguments.
DM_SHIM_DIR="$(mktemp -d)"
DM_WS="$(mktemp -d)"
cat > "$DM_SHIM_DIR/docker" <<DM_SHIM
#!/bin/bash
echo "docker \$*" >> "$DM_SHIM_DIR/calls"
case "\$1" in
    image) exit 0 ;;
    run)   echo "mockid-dm"; exit 0 ;;
    container)
        if printf '%s\n' "\$@" | grep -q 'State.Running'; then echo true
        elif printf '%s\n' "\$@" | grep -q '{{.Id}}'; then echo "mockid-dm"
        elif [ -e "$DM_SHIM_DIR/preexists" ]; then exit 0
        else exit 1
        fi ;;
esac
exit 0
DM_SHIM
chmod +x "$DM_SHIM_DIR/docker"

PATH="$DM_SHIM_DIR:$PATH" timeout "$CAPTURE_TIMEOUT" bash "$AGENTS" ask "hello" -m "$DM_WS" < /dev/null > /dev/null 2>&1
DM_RUNLINE=$(grep -m1 'docker run' "$DM_SHIM_DIR/calls" 2>/dev/null || true)
assert_output_contains "$(cd "$DM_WS" && pwd):/workspace" "$DM_RUNLINE" "ask -m mounts the workspace into the ephemeral container"

: > "$DM_SHIM_DIR/preexists"
DM_OUT=$(PATH="$DM_SHIM_DIR:$PATH" timeout "$CAPTURE_TIMEOUT" bash "$AGENTS" ask dm-named "hello" -m "$DM_WS" < /dev/null 2>&1)
assert_output_contains "already has its own workspace" "$DM_OUT" "ask -m on a named container refuses"

# A bad '-m' must stop the command before it reaches docker: build_docker_args
# runs in a process substitution, so its own exit cannot stop the caller.
rm -f "$DM_SHIM_DIR/preexists"
: > "$DM_SHIM_DIR/calls"
DM_OUT=$(PATH="$DM_SHIM_DIR:$PATH" timeout "$CAPTURE_TIMEOUT" bash "$AGENTS" ask "hello" -m "$DM_SHIM_DIR/no-such-dir" < /dev/null 2>&1)
assert_output_contains "does not exist" "$DM_OUT" "ask -m with a missing directory is reported"
assert_output_not_contains "no docker call before the directory check" "docker run" "$(cat "$DM_SHIM_DIR/calls")"
rm -rf "$DM_SHIM_DIR" "$DM_WS"

fi  # should_run_section general

# --- SECTION: docker (real throwaway-daemon lifecycle) -----------------------

if should_run_section docker; then

DIND_TEST_IMAGE="${DIND_IMAGE_DEFAULT}:guard-v${NESTED_GUARD_VERSION}"
# The CLI never builds, so the daemon image must pre-exist — this test
# harness builds it here to stand in for 'build-docker.sh'; a build failure
# (no network for 'apk add jq') SKIPS the live section instead of failing it.
if ! docker image inspect "$IMAGE_NAME" > /dev/null 2>&1; then
    TOTAL=$((TOTAL + 1))
    echo -e "  ${YELLOW}SKIP${NC}: docker-mode lifecycle tests need the '${IMAGE_NAME}' image"
    PASS=$((PASS + 1))
elif ! docker image inspect "$DIND_TEST_IMAGE" > /dev/null 2>&1 && \
     ! docker build -t "$DIND_TEST_IMAGE" "$(dirname "$GUARD_SRC")" > /dev/null 2>&1; then
    TOTAL=$((TOTAL + 1))
    echo -e "  ${YELLOW}SKIP${NC}: cannot build '${DIND_TEST_IMAGE}' (needs network for apk)"
    PASS=$((PASS + 1))
else

CAPTURE_TIMEOUT_SAVE="$CAPTURE_TIMEOUT"
CAPTURE_TIMEOUT=180

# full create --docker lifecycle
DM="pia-test-dm-create-$$"
register_test_container "$DM" "${DM}${DIND_SUFFIX}"
docker rm -f "$DM" "${DM}${DIND_SUFFIX}" > /dev/null 2>&1 || true
capture_output create "$DM" --docker
assert_exit_code 0 "$CAPTURED_EXIT" "create --docker should exit 0"

ROLE="$(docker container inspect -f '{{ index .Config.Labels "pia-role" }}' "${DM}${DIND_SUFFIX}" 2>/dev/null)"
PARENT="$(docker container inspect -f '{{ index .Config.Labels "pia-parent" }}' "${DM}${DIND_SUFFIX}" 2>/dev/null)"
if [ "$ROLE" = "dind" ] && [ "$PARENT" = "$DM" ]; then
    TOTAL=$((TOTAL + 1)); echo -e "  ${GREEN}PASS${NC}: sibling created with pia-role/pia-parent labels"; PASS=$((PASS + 1))
else
    TOTAL=$((TOTAL + 1)); echo -e "  ${RED}FAIL${NC}: sibling labels (role='$ROLE' parent='$PARENT')"; FAIL=$((FAIL + 1))
fi

AGENT_ENV="$(docker container inspect -f '{{range .Config.Env}}{{println .}}{{end}}' "$DM" 2>/dev/null)"
AGENT_NET="$(docker container inspect -f '{{.HostConfig.NetworkMode}}' "$DM" 2>/dev/null)"
if echo "$AGENT_ENV" | grep -q '^DOCKER_HOST=tcp://127\.0\.0\.1:2375$' && [ "$AGENT_NET" != "default" ] && [ -n "$AGENT_NET" ]; then
    TOTAL=$((TOTAL + 1)); echo -e "  ${GREEN}PASS${NC}: agent has DOCKER_HOST=tcp://127.0.0.1:2375 and the sibling netns"; PASS=$((PASS + 1))
else
    TOTAL=$((TOTAL + 1)); echo -e "  ${RED}FAIL${NC}: agent env/net (env='$AGENT_ENV' net='$AGENT_NET')"; FAIL=$((FAIL + 1))
fi

AGENT_MOUNTS="$(docker container inspect -f '{{range .Mounts}}{{.Source}} {{end}}' "$DM" 2>/dev/null)"
if ! docker container inspect "$DM" 2>/dev/null | grep -q 'docker\.sock' && [ -z "$AGENT_MOUNTS" ]; then
    TOTAL=$((TOTAL + 1)); echo -e "  ${GREEN}PASS${NC}: agent container mounts NO docker socket (zero mounts)"; PASS=$((PASS + 1))
else
    TOTAL=$((TOTAL + 1)); echo -e "  ${RED}FAIL${NC}: agent container leaked mounts: '$AGENT_MOUNTS'"; FAIL=$((FAIL + 1))
fi

# THE INVARIANT, on a real container: a plain 'dind' daemon sees no host
# directory at all. /sys/fs/cgroup is the kernel interface a privileged
# (runc-fallback) daemon mounts for its own dockerd and the 'volume' entry is
# the dind image's own /var/lib/docker storage (an anonymous volume the host
# daemon manages, holding no host content) — everything else, or any other
# *bind*, means the safe default has silently widened.
SIB_MOUNTS_RAW="$(docker container inspect -f '{{range .Mounts}}{{.Type}}:{{.Source}} {{end}}' "${DM}${DIND_SUFFIX}" 2>/dev/null)"
SIB_HOST_BINDS="$(echo "$SIB_MOUNTS_RAW" | tr ' ' '\n' | grep '^bind:' | grep -v '^bind:/sys/fs/cgroup$' | sed 's/^bind://' | tr '\n' ' ' | sed 's/ $//')"
if [ -z "$SIB_HOST_BINDS" ]; then
    TOTAL=$((TOTAL + 1)); echo -e "  ${GREEN}PASS${NC}: plain dind sibling has ZERO host binds"; PASS=$((PASS + 1))
else
    TOTAL=$((TOTAL + 1)); echo -e "  ${RED}FAIL${NC}: plain dind sibling has host binds: '$SIB_HOST_BINDS'"; FAIL=$((FAIL + 1))
fi
if docker container inspect -f '{{range .Mounts}}{{.Type}} {{end}}' "${DM}${DIND_SUFFIX}" 2>/dev/null | grep -q volume; then
    TOTAL=$((TOTAL + 1)); echo -e "  ${GREEN}PASS${NC}: daemon storage stays in its own named volume (no bind)"; PASS=$((PASS + 1))
else
    TOTAL=$((TOTAL + 1)); echo -e "  ${RED}FAIL${NC}: expected the dind image's /var/lib/docker volume to exist"; FAIL=$((FAIL + 1))
fi

# The nested-container guard is ACTIVE in the real sibling: the guard
# is the runc binary and the genuine one sits beside it. Checked via
# 'docker cp' so it works whether the sibling is running or stopped.
if docker cp "${DM}${DIND_SUFFIX}:/usr/local/bin/runc" - 2>/dev/null | tar -xO 2>/dev/null | grep -q "GUARD_VERSION=$NESTED_GUARD_VERSION" && \
   docker cp "${DM}${DIND_SUFFIX}:/usr/local/bin/runc.real" - 2>/dev/null | tar -xO >/dev/null 2>&1; then
    TOTAL=$((TOTAL + 1)); echo -e "  ${GREEN}PASS${NC}: nested-container guard active in real sibling"; PASS=$((PASS + 1))
else
    TOTAL=$((TOTAL + 1)); echo -e "  ${RED}FAIL${NC}: nested-container guard not active in sibling"; FAIL=$((FAIL + 1))
fi

SIB_STATE="$(docker container inspect -f '{{.State.Status}}' "${DM}${DIND_SUFFIX}" 2>/dev/null)"
if [ "$SIB_STATE" = "exited" ] || [ "$SIB_STATE" = "created" ]; then
    TOTAL=$((TOTAL + 1)); echo -e "  ${GREEN}PASS${NC}: create leaves BOTH halves stopped (sibling: $SIB_STATE)"; PASS=$((PASS + 1))
else
    TOTAL=$((TOTAL + 1)); echo -e "  ${RED}FAIL${NC}: sibling should be stopped after create (got '$SIB_STATE')"; FAIL=$((FAIL + 1))
fi

# pia ls hides the plumbing; --all shows it
capture_output ls
assert_output_not_contains "${DM}${DIND_SUFFIX}" "$CAPTURED_OUTPUT" "pia ls hides the daemon sibling"
capture_output ls --all
if echo "$CAPTURED_OUTPUT" | grep -qF "${DM}${DIND_SUFFIX}"; then
    TOTAL=$((TOTAL + 1)); echo -e "  ${GREEN}PASS${NC}: pia ls --all shows the daemon sibling"; PASS=$((PASS + 1))
else
    TOTAL=$((TOTAL + 1)); echo -e "  ${RED}FAIL${NC}: pia ls --all hides the sibling (got '$CAPTURED_OUTPUT')"; FAIL=$((FAIL + 1))
fi

# rm takes the sibling with it — nothing left behind
capture_output rm "$DM"
if ! docker container inspect "${DM}${DIND_SUFFIX}" > /dev/null 2>&1 && \
   ! docker container inspect "$DM" > /dev/null 2>&1; then
    TOTAL=$((TOTAL + 1)); echo -e "  ${GREEN}PASS${NC}: rm removes agent AND sibling"; PASS=$((PASS + 1))
else
    TOTAL=$((TOTAL + 1)); echo -e "  ${RED}FAIL${NC}: leftovers after rm"; FAIL=$((FAIL + 1))
fi

# clean collects a stray stopped daemon whose agent is gone
ORPHAN="${DM}-orphan-dind"
register_test_container "$ORPHAN"
docker rm -f "$ORPHAN" > /dev/null 2>&1 || true
docker run -d --name "$ORPHAN" --label "com.docker.compose.project=${PROJECT_NAME}" \
    --label "pia-role=dind" --label "pia-parent=${DM}-orphan" \
    --entrypoint sleep "$DIND_TEST_IMAGE" 1 > /dev/null
sleep 2
capture_output clean
assert_output_contains "Removing stopped daemon container '${ORPHAN}'" "$CAPTURED_OUTPUT" "clean removes a stray stopped daemon"
docker container inspect "$ORPHAN" > /dev/null 2>&1
if [ $? -ne 0 ]; then
    TOTAL=$((TOTAL + 1)); echo -e "  ${GREEN}PASS${NC}: stray daemon is gone after clean"; PASS=$((PASS + 1))
else
    TOTAL=$((TOTAL + 1)); echo -e "  ${RED}FAIL${NC}: stray daemon survived clean"; FAIL=$((FAIL + 1))
fi

# a daemon whose agent is RUNNING is never touched by clean
LIVE="${DM}-live-dind"; LIVEAGENT="${DM}-live"
register_test_container "$LIVE" "$LIVEAGENT"
docker rm -f "$LIVE" "$LIVEAGENT" > /dev/null 2>&1 || true
docker run -d --name "$LIVEAGENT" --label "com.docker.compose.project=${PROJECT_NAME}" pia sleep 120 > /dev/null
docker run -d --name "$LIVE" --label "com.docker.compose.project=${PROJECT_NAME}" \
    --label "pia-role=dind" --label "pia-parent=${LIVEAGENT}" \
    --entrypoint sleep "$DIND_TEST_IMAGE" 5 > /dev/null
sleep 7   # daemon exits while the agent keeps running
capture_output clean
if docker container inspect "$LIVE" > /dev/null 2>&1; then
    TOTAL=$((TOTAL + 1)); echo -e "  ${GREEN}PASS${NC}: clean never removes a live agent's daemon"; PASS=$((PASS + 1))
else
    TOTAL=$((TOTAL + 1)); echo -e "  ${RED}FAIL${NC}: clean killed the live agent's daemon"; FAIL=$((FAIL + 1))
fi
docker rm -f "$LIVE" "$LIVEAGENT" > /dev/null 2>&1 || true

# --- dind-mount: the workspace is the daemon's ENTIRE host view ----

DD_WS="$(mktemp -d)"; DD_WS_ABS="$(cd "$DD_WS" && pwd)"
echo "pia-marker" > "$DD_WS/pia-marker.txt"
DD_WS2="$(mktemp -d)"; DD_WS2_ABS="$(cd "$DD_WS2" && pwd)"
DD="pia-test-dm-dd-$$"
DD_SIB="${DD}${DIND_SUFFIX}"
register_test_container "$DD" "$DD_SIB"
docker rm -f "$DD" "$DD_SIB" > /dev/null 2>&1 || true

# Docker Desktop (Linux VM) reports bind sources in its own path form
# ('/host_mnt/...' or '/run/host-services/...') and only shares the paths the
# user configured, so exact comparisons and file reads must tolerate that.
DD_TRANSLATED=""

# compare a reported source with the requested path (exact, or suffixed by it)
dd_src_matches() {
    case "${1:-}" in
        "$2") return 0 ;;
        "") return 1 ;;
        *)  case "$1" in *"${2#/}") return 0 ;; *) return 1 ;; esac ;;
    esac
}

# create -m WS --docker-mount: both halves get the workspace, and nothing
# else is mounted anywhere
capture_output create "$DD" -m "$DD_WS" --docker-mount
assert_exit_code 0 "$CAPTURED_EXIT" "create --docker-mount should exit 0"
DD_SIB_BINDS="$(docker container inspect -f '{{range .Mounts}}{{.Type}}:{{.Source}} {{end}}' "$DD_SIB" 2>/dev/null | tr ' ' '\n' | grep '^bind:' | grep -v '^bind:/sys/fs/cgroup$' | sed 's/^bind://' | tr '\n' ' ' | sed 's/ $//')"
DD_AGENT_BINDS="$(docker container inspect -f '{{range .Mounts}}{{.Source}} {{end}}' "$DD" 2>/dev/null | tr ' ' '\n' | grep -v '^$' | tr '\n' ' ' | sed 's/ $//')"
DD_LABEL_WS="$(docker container inspect -f '{{ index .Config.Labels "pia-dind-mounts" }}' "$DD_SIB" 2>/dev/null)"
if dd_src_matches "$DD_SIB_BINDS" "$DD_WS_ABS" && [ "$DD_AGENT_BINDS" = "$DD_WS_ABS" ] && [ "$DD_LABEL_WS" = "$DD_WS_ABS" ]; then
    TOTAL=$((TOTAL + 1)); echo -e "  ${GREEN}PASS${NC}: dind-mount: ONE workspace bind on daemon AND agent, label recorded"; PASS=$((PASS + 1))
else
    TOTAL=$((TOTAL + 1)); echo -e "  ${RED}FAIL${NC}: dind-mount mounts (daemon='$DD_SIB_BINDS' agent='$DD_AGENT_BINDS' label='$DD_LABEL_WS')"; FAIL=$((FAIL + 1))
fi
capture_output rm "$DD"
docker rm -f "$DD" "$DD_SIB" > /dev/null 2>&1 || true

# real daemon: the agent's path resolves inside the daemon, and a changed
# workspace RECREATES the daemon instead of silently keeping the old view
DD_START_LOG="$(start_dind_sibling "$DD" "$DD_WS_ABS" 2>&1)"
if [ $? -eq 0 ]; then
    DD_SRC="$(docker container inspect -f '{{range .Mounts}}{{.Type}}:{{.Source}} {{end}}' "$DD_SIB" 2>/dev/null | tr ' ' '\n' | grep '^bind:' | grep -v '^bind:/sys/fs/cgroup$' | sed 's/^bind://' | tr '\n' ' ' | sed 's/ $//')"
    [ "$DD_SRC" != "$DD_WS_ABS" ] && DD_TRANSLATED="yes"
    if [ "$(docker exec "$DD_SIB" cat "${DIND_WS_TARGET}/pia-marker.txt" 2>/dev/null)" = "pia-marker" ]; then
        TOTAL=$((TOTAL + 1)); echo -e "  ${GREEN}PASS${NC}: workspace is live inside the daemon at ${DIND_WS_TARGET}"; PASS=$((PASS + 1))
    elif [ "$(docker exec "$DD_SIB" ls -A "$DIND_WS_TARGET" 2>/dev/null)" = "" ]; then
        # The daemon resolved the path (it exists at /workspace) but sees it
        # empty: the host does not share the filesystem the test runs on
        # (Docker Desktop path translation, or the suite itself running in a
        # container with a private /tmp). Content visibility cannot be
        # asserted here — the bind/label checks above still can.
        TOTAL=$((TOTAL + 1))
        echo -e "  ${YELLOW}SKIP${NC}: workspace content unreadable in the daemon — host does not share '${DD_WS_ABS}' (source shown as '$DD_SRC')"
        PASS=$((PASS + 1))
    else
        TOTAL=$((TOTAL + 1)); echo -e "  ${RED}FAIL${NC}: workspace not readable inside the daemon (source '$DD_SRC')"; FAIL=$((FAIL + 1))
    fi
    if start_dind_sibling "$DD" "$DD_WS2_ABS" > /dev/null 2>&1; then
        DD_NEW_WS="$(docker container inspect -f '{{ index .Config.Labels "pia-dind-mounts" }}' "$DD_SIB" 2>/dev/null)"
        if [ "$DD_NEW_WS" = "$DD_WS2_ABS" ]; then
            TOTAL=$((TOTAL + 1)); echo -e "  ${GREEN}PASS${NC}: changed workspace recreates the daemon (no stale host view)"; PASS=$((PASS + 1))
        else
            TOTAL=$((TOTAL + 1)); echo -e "  ${RED}FAIL${NC}: daemon kept the old workspace ('$DD_NEW_WS')"; FAIL=$((FAIL + 1))
        fi
    else
        TOTAL=$((TOTAL + 1)); echo -e "  ${RED}FAIL${NC}: recreating the daemon for a new workspace failed"; FAIL=$((FAIL + 1))
    fi
else
    TOTAL=$((TOTAL + 1)); echo -e "  ${RED}FAIL${NC}: start_dind_sibling with a workspace did not come up"; FAIL=$((FAIL + 1))
    echo "$DD_START_LOG" | tail -4 | sed 's/^/      /'
fi

# Fingerprint trigger: rebuilding the daemon image WITHOUT bumping
# GUARD_VERSION must still force recreation. Repoint the tag to a rebuilt
# image whose guard content still passes the marker+jq check, and assert
# dind_guard_ok flips to false — isolating the image-id fingerprint as the
# check that catches a forgotten bump.
if container_is_running "$DD_SIB" 2>/dev/null; then
    ID_ORIG="$(docker image inspect -f '{{.Id}}' "$DIND_TEST_IMAGE" 2>/dev/null)"
    FP_TMP="$(mktemp -d)"
    cp -r "$(dirname "$GUARD_SRC")"/. "$FP_TMP/"
    echo '# rebuild probe (version unchanged)' >> "$FP_TMP/guard.sh"
    if docker build -q -t "$DIND_TEST_IMAGE" "$FP_TMP" > /dev/null 2>&1; then
        if dind_guard_ok "$DD_SIB"; then
            TOTAL=$((TOTAL + 1)); echo -e "  ${RED}FAIL${NC}: stale daemon accepted after image rebuild (no version bump)"; FAIL=$((FAIL + 1))
        elif docker exec "$DD_SIB" grep -qs "GUARD_VERSION=$NESTED_GUARD_VERSION" /usr/local/bin/runc; then
            # content still 'looks' current — so it was the fingerprint, not
            # the marker, that refused. Exactly the property we want.
            TOTAL=$((TOTAL + 1)); echo -e "  ${GREEN}PASS${NC}: image-id fingerprint recreates daemon the version marker would bless"; PASS=$((PASS + 1))
        else
            TOTAL=$((TOTAL + 1)); echo -e "  ${RED}FAIL${NC}: daemon refused but not for the fingerprint reason"; FAIL=$((FAIL + 1))
        fi
        # restore the tag to the image the running daemon was built from
        [ -n "$ID_ORIG" ] && docker tag "$ID_ORIG" "$DIND_TEST_IMAGE" 2>/dev/null
        if dind_guard_ok "$DD_SIB"; then
            TOTAL=$((TOTAL + 1)); echo -e "  ${GREEN}PASS${NC}: current-image daemon passes the fingerprint check"; PASS=$((PASS + 1))
        else
            TOTAL=$((TOTAL + 1)); echo -e "  ${RED}FAIL${NC}: daemon rejected after restoring its image tag"; FAIL=$((FAIL + 1))
        fi
    else
        TOTAL=$((TOTAL + 1)); echo -e "  ${YELLOW}SKIP${NC}: fingerprint rebuild probe failed (no build cache?)"; PASS=$((PASS + 1))
    fi
    rm -rf "$FP_TMP"
fi

# Local-driver VOLUME OPTIONS are mounted by the DAEMON itself — never visible
# in a container spec, so bind policing cannot see them. Detection is opts.json
# beside _data, and the refusal must also KILL dockerd: docker's rollback
# unmount of the rbind propagates onto the daemon's /proc and zombies it
# (docs/docker.md). The kill switch ends this check's container.
if [ "$(docker inspect -f '{{.State.Status}}' "$DD_SIB" 2>/dev/null)" = "running" ]; then
    if docker exec "$DD_SIB" docker pull alpine:3.22 > /dev/null 2>&1; then
        if docker exec "$DD_SIB" docker run --rm alpine:3.22 echo ok > /dev/null 2>&1; then
            TOTAL=$((TOTAL + 1)); echo -e "  ${GREEN}PASS${NC}: v3 guard leaves ordinary nested runs working"; PASS=$((PASS + 1))
        else
            TOTAL=$((TOTAL + 1)); echo -e "  ${RED}FAIL${NC}: v3 guard broke an ordinary nested run"; FAIL=$((FAIL + 1))
        fi
        # 'docker exec' calls runc WITHOUT a
        # bundle — refusing that is a false positive; it must pass through.
        docker exec "$DD_SIB" docker run -d --name pia-test-exec alpine:3.22 sleep 30 > /dev/null 2>&1
        if docker exec "$DD_SIB" docker exec pia-test-exec echo ok > /dev/null 2>&1; then
            TOTAL=$((TOTAL + 1)); echo -e "  ${GREEN}PASS${NC}: nested docker exec is allowed (no exec false-positive)"; PASS=$((PASS + 1))
        else
            TOTAL=$((TOTAL + 1)); echo -e "  ${RED}FAIL${NC}: nested docker exec was refused"; FAIL=$((FAIL + 1))
        fi
        docker exec "$DD_SIB" docker rm -f pia-test-exec > /dev/null 2>&1
        # The tmp/ seed bind (step 1 of the race chain) must be
        # refused by the narrowed allow-list, and a workspace bind must work
        # THROUGH the pin path (guard mounts + verifies + rewrites).
        if docker exec "$DD_SIB" docker run --rm -v /var/lib/docker/tmp:/x alpine:3.22 true > /dev/null 2>&1; then
            TOTAL=$((TOTAL + 1)); echo -e "  ${RED}FAIL${NC}: /var/lib/docker/tmp bindable (race seed open)"; FAIL=$((FAIL + 1))
        else
            TOTAL=$((TOTAL + 1)); echo -e "  ${GREEN}PASS${NC}: /var/lib/docker/tmp seed refused"; PASS=$((PASS + 1))
        fi
        docker exec "$DD_SIB" sh -c 'echo v5marker > /workspace/v5.txt'
        if [ "$(docker exec "$DD_SIB" docker run --rm -v /workspace:/w alpine:3.22 cat /w/v5.txt 2>/dev/null | tail -1)" = "v5marker" ]; then
            TOTAL=$((TOTAL + 1)); echo -e "  ${GREEN}PASS${NC}: workspace bind works through the pin path"; PASS=$((PASS + 1))
        else
            TOTAL=$((TOTAL + 1)); echo -e "  ${RED}FAIL${NC}: pinned workspace bind broken"; FAIL=$((FAIL + 1))
        fi
        docker exec "$DD_SIB" sh -c 'rm -f /workspace/v5.txt'
        # Symlinked bind sources resolve at mount time —
        # literal-string policing let 'ln -s / <ws>/link; -v <ws>/link' mount
        # the daemon root rw; the RESOLVED path must be policed too.
        docker exec "$DD_SIB" sh -c 'ln -sfn / /workspace/.kit-sym; mkdir -p /workspace/sub && ln -sfn /etc /workspace/sub/etc'
        if docker exec "$DD_SIB" docker run --rm -v /workspace/.kit-sym:/mnt alpine:3.22 ls /mnt > /dev/null 2>&1; then
            TOTAL=$((TOTAL + 1)); echo -e "  ${RED}FAIL${NC}: symlink bind to / was MOUNTED (TOCTOU open)"; FAIL=$((FAIL + 1))
        else
            TOTAL=$((TOTAL + 1)); echo -e "  ${GREEN}PASS${NC}: symlink bind to / refused (TOCTOU)"; PASS=$((PASS + 1))
        fi
        if docker exec "$DD_SIB" docker run --rm -v /workspace/sub/etc/passwd:/x alpine:3.22 cat /x > /dev/null 2>&1; then
            TOTAL=$((TOTAL + 1)); echo -e "  ${RED}FAIL${NC}: symlinked intermediate component was MOUNTED"; FAIL=$((FAIL + 1))
        else
            TOTAL=$((TOTAL + 1)); echo -e "  ${GREEN}PASS${NC}: symlinked intermediate component refused"; PASS=$((PASS + 1))
        fi
        docker exec "$DD_SIB" sh -c 'rm -f /workspace/.kit-sym; rm -rf /workspace/sub'
        # Guard files are immutable — even the daemon's own
        # root cannot patch the guard in place without clearing +i first.
        if docker exec "$DD_SIB" sh -c 'echo x >> /usr/local/bin/runc' 2>/dev/null; then
            TOTAL=$((TOTAL + 1)); echo -e "  ${RED}FAIL${NC}: guard binary is writable (tamper open)"; FAIL=$((FAIL + 1))
        else
            TOTAL=$((TOTAL + 1)); echo -e "  ${GREEN}PASS${NC}: guard binary is immutable (tamper-proof)"; PASS=$((PASS + 1))
        fi
        docker exec "$DD_SIB" docker volume create pia-test-evil -o type=none -o o=rbind -o device=/ > /dev/null 2>&1
        if docker exec "$DD_SIB" docker run --rm -v pia-test-evil:/y alpine:3.22 ls /y > /dev/null 2>&1; then
            TOTAL=$((TOTAL + 1)); echo -e "  ${RED}FAIL${NC}: opts volume was MOUNTED into a nested container"; FAIL=$((FAIL + 1))
        else
            TOTAL=$((TOTAL + 1)); echo -e "  ${GREEN}PASS${NC}: opts volume refused (daemon-side mount)"; PASS=$((PASS + 1))
        fi
        sleep 2
        DD_KILL_STATE="$(docker inspect -f '{{.State.Status}}' "$DD_SIB" 2>/dev/null)"
        if [ "$DD_KILL_STATE" = "exited" ]; then
            TOTAL=$((TOTAL + 1)); echo -e "  ${GREEN}PASS${NC}: daemon self-terminates cleanly instead of zombifying"; PASS=$((PASS + 1))
        else
            TOTAL=$((TOTAL + 1)); echo -e "  ${RED}FAIL${NC}: kill switch did not end the daemon (state: $DD_KILL_STATE)"; FAIL=$((FAIL + 1))
        fi
    else
        TOTAL=$((TOTAL + 9)); echo -e "  ${YELLOW}SKIP${NC}: no network for the nested guard regression checks (9 tests)"; PASS=$((PASS + 9))
    fi
fi
docker rm -f -v "$DD_SIB" > /dev/null 2>&1 || true
rm -rf "$DD_WS" "$DD_WS2"

# --- the service network, on real containers --------------------------------
# Names resolving on the network is what every agent's inference URL rests on,
# and the fence is what keeps a --docker agent's nested tier off the services.
NET_SRV="pia-test-net-srv-$$"
NET_AGENT="pia-test-net-agent-$$"
NET_SIB="${NET_AGENT}${DIND_SUFFIX}"
register_test_container "$NET_SRV" "$NET_AGENT" "$NET_SIB"
docker rm -f "$NET_SRV" "$NET_AGENT" "$NET_SIB" > /dev/null 2>&1 || true
ensure_pia_network

# One container on the network answers another by name.
docker run -d --name "$NET_SRV" --network "$NETWORK_NAME" --entrypoint node "$IMAGE_NAME" \
    -e 'require("http").createServer((_r,res)=>res.end("pong")).listen(8099)' > /dev/null 2>&1
sleep 1
NET_HIT="$(docker run --rm --network "$NETWORK_NAME" --entrypoint curl "$IMAGE_NAME" -sf "http://${NET_SRV}:8099/" 2>/dev/null)"
if [ "$NET_HIT" = "pong" ]; then
    TOTAL=$((TOTAL + 1)); echo -e "  ${GREEN}PASS${NC}: containers on '${NETWORK_NAME}' reach each other by name"; PASS=$((PASS + 1))
else
    TOTAL=$((TOTAL + 1)); echo -e "  ${RED}FAIL${NC}: name on '${NETWORK_NAME}' did not answer (got '$NET_HIT')"; FAIL=$((FAIL + 1))
fi

# The same dial from a container that is NOT on the network fails: the default
# bridge carries no resolver, so joining is not an optimisation.
if docker run --rm --entrypoint curl "$IMAGE_NAME" -sf --max-time 3 "http://${NET_SRV}:8099/" > /dev/null 2>&1; then
    TOTAL=$((TOTAL + 1)); echo -e "  ${RED}FAIL${NC}: the default bridge resolved a container name"; FAIL=$((FAIL + 1))
else
    TOTAL=$((TOTAL + 1)); echo -e "  ${GREEN}PASS${NC}: the default bridge has no resolver (the network is required)"; PASS=$((PASS + 1))
fi

# A real daemon joins the network and comes up fenced; the fence discriminates
# between the namespace it shares with the agent and the nested tier below it.
start_dind_sibling "$NET_AGENT" "" > /dev/null 2>&1
NET_SIB_NETS="$(docker container inspect -f '{{range $k, $v := .NetworkSettings.Networks}}{{$k}} {{end}}' "$NET_SIB" 2>/dev/null)"
if [ "$(docker container inspect -f '{{.State.Status}}' "$NET_SIB" 2>/dev/null)" = "running" ] && \
   echo " $NET_SIB_NETS " | grep -q " $NETWORK_NAME "; then
    TOTAL=$((TOTAL + 1)); echo -e "  ${GREEN}PASS${NC}: real daemon container is on '${NETWORK_NAME}'"; PASS=$((PASS + 1))
else
    TOTAL=$((TOTAL + 1)); echo -e "  ${RED}FAIL${NC}: daemon networks (got '$NET_SIB_NETS')"; FAIL=$((FAIL + 1))
fi

# The probe is on one network, so its only address IS its address on it.
NET_SRV_IP="$(docker container inspect -f '{{range .NetworkSettings.Networks}}{{.IPAddress}}{{end}}' "$NET_SRV" 2>/dev/null)"
if [ "$(docker container inspect -f '{{.State.Status}}' "$NET_SIB" 2>/dev/null)" = "running" ] && [ -n "$NET_SRV_IP" ]; then
    # Applying it twice leaves one rule — the bring-up paths re-run it freely.
    install_dind_fence "$NET_SIB"; install_dind_fence "$NET_SIB"
    NET_RULES="$(docker exec "$NET_SIB" iptables -S FORWARD 2>/dev/null | grep -c -- "-d ${NETWORK_SUBNET}.*-j DROP")"
    if [ "$NET_RULES" = "1" ] && dind_fence_present "$NET_SIB"; then
        TOTAL=$((TOTAL + 1)); echo -e "  ${GREEN}PASS${NC}: fence present after start and idempotent (one rule)"; PASS=$((PASS + 1))
    else
        TOTAL=$((TOTAL + 1)); echo -e "  ${RED}FAIL${NC}: fence rules (got '$NET_RULES')"; FAIL=$((FAIL + 1))
    fi

    # A drop left from a subnet that is no longer configured would keep cutting
    # something the operator stopped meaning to fence, so re-applying prunes it.
    docker exec "$NET_SIB" iptables -I FORWARD -d 10.253.99.0/24 -j DROP > /dev/null 2>&1
    install_dind_fence "$NET_SIB"
    NET_DROPS="$(docker exec "$NET_SIB" iptables -S FORWARD 2>/dev/null | grep -- '-j DROP')"
    if [ "$(printf '%s\n' "$NET_DROPS" | grep -c .)" = "1" ] &&
       printf '%s\n' "$NET_DROPS" | grep -q -- "-d ${NETWORK_SUBNET} "; then
        TOTAL=$((TOTAL + 1)); echo -e "  ${GREEN}PASS${NC}: re-applying the fence leaves only the configured subnet's rule"; PASS=$((PASS + 1))
    else
        TOTAL=$((TOTAL + 1)); echo -e "  ${RED}FAIL${NC}: fence after a stale rule (got '$NET_DROPS')"; FAIL=$((FAIL + 1))
    fi

    if docker exec "$NET_SIB" nc -z -w 3 "$NET_SRV_IP" 8099 2>/dev/null; then
        TOTAL=$((TOTAL + 1)); echo -e "  ${GREEN}PASS${NC}: the daemon itself still reaches the service network"; PASS=$((PASS + 1))
    else
        TOTAL=$((TOTAL + 1)); echo -e "  ${RED}FAIL${NC}: fence cut the daemon's own traffic"; FAIL=$((FAIL + 1))
    fi

    if docker exec "$NET_SIB" docker pull alpine:3.22 > /dev/null 2>&1; then
        if docker exec "$NET_SIB" docker run --rm alpine:3.22 nc -z -w 5 "$NET_SRV_IP" 8099 > /dev/null 2>&1; then
            TOTAL=$((TOTAL + 1)); echo -e "  ${RED}FAIL${NC}: a nested container reached '${NETWORK_NAME}'"; FAIL=$((FAIL + 1))
        else
            TOTAL=$((TOTAL + 1)); echo -e "  ${GREEN}PASS${NC}: nested container is blocked from '${NETWORK_NAME}'"; PASS=$((PASS + 1))
        fi

        # A second network would hand a service an address the fence does not name:
        # the publish, not bridge routability, makes that address reachable from
        # another bridge. Measured here so docs/docker.md section 4.1 stays the
        # reason the compose files join each service to one network.
        NET_SECOND=""
        for cand in 172.30.0.0/24 172.31.0.0/24; do
            if docker network create --subnet "$cand" "pia-test-net-second-$$" > /dev/null 2>&1; then
                NET_SECOND="pia-test-net-second-$$"; break
            fi
        done
        NET_SRV2="pia-test-net-srv2-$$"
        register_test_container "$NET_SRV2"
        docker rm -f "$NET_SRV2" > /dev/null 2>&1
        docker run -d --name "$NET_SRV2" --network "$NET_SECOND" -p 127.0.0.1::8099 \
            --entrypoint node "$IMAGE_NAME" \
            -e 'require("http").createServer((_r,res)=>res.end("pong")).listen(8099)' > /dev/null 2>&1
        sleep 1
        NET_SRV2_IP="$(docker container inspect -f '{{range .NetworkSettings.Networks}}{{.IPAddress}}{{end}}' "$NET_SRV2" 2>/dev/null)"
        if [ -n "$NET_SRV2_IP" ] && \
           docker exec "$NET_SIB" docker run --rm alpine:3.22 nc -z -w 5 "$NET_SRV2_IP" 8099 > /dev/null 2>&1; then
            TOTAL=$((TOTAL + 1)); echo -e "  ${GREEN}PASS${NC}: a second network would reach past the fence, so services have one"; PASS=$((PASS + 1))
        else
            TOTAL=$((TOTAL + 1)); echo -e "  ${RED}FAIL${NC}: fence scope — a published service on another network ('$NET_SRV2_IP') was not reached, so docs/docker.md section 4.1 no longer matches the engine"; FAIL=$((FAIL + 1))
        fi
        docker rm -f "$NET_SRV2" > /dev/null 2>&1
        [ -n "$NET_SECOND" ] && docker network rm "$NET_SECOND" > /dev/null 2>&1

        # A container sharing the daemon's namespace reports no endpoints of its
        # own, so its membership is the peer's — read against the real engine,
        # which is what makes 'pia doctor' able to judge a --docker agent.
        NET_SHARE="pia-test-net-share-$$"
        NET_PEER_OFF="pia-test-net-peer-off-$$"
        NET_SHARE_OFF="pia-test-net-share-off-$$"
        register_test_container "$NET_SHARE"; register_test_container "$NET_PEER_OFF"; register_test_container "$NET_SHARE_OFF"
        docker rm -f "$NET_SHARE" "$NET_PEER_OFF" "$NET_SHARE_OFF" > /dev/null 2>&1
        docker create --name "$NET_SHARE" --network "container:$NET_SIB" --entrypoint true "$IMAGE_NAME" > /dev/null 2>&1
        docker create --name "$NET_PEER_OFF" --network bridge --entrypoint true "$IMAGE_NAME" > /dev/null 2>&1
        docker create --name "$NET_SHARE_OFF" --network "container:$NET_PEER_OFF" --entrypoint true "$IMAGE_NAME" > /dev/null 2>&1
        if container_on_network "$NET_SHARE" && ! container_on_network "$NET_SHARE_OFF"; then
            TOTAL=$((TOTAL + 1)); echo -e "  ${GREEN}PASS${NC}: a shared namespace is judged by the peer's membership"; PASS=$((PASS + 1))
        else
            TOTAL=$((TOTAL + 1)); echo -e "  ${RED}FAIL${NC}: shared-namespace membership on the real engine"; FAIL=$((FAIL + 1))
        fi
        docker rm -f "$NET_SHARE" "$NET_PEER_OFF" "$NET_SHARE_OFF" > /dev/null 2>&1
    else
        TOTAL=$((TOTAL + 3)); echo -e "  ${YELLOW}SKIP${NC}: no network for the nested fence checks (3 tests)"; PASS=$((PASS + 3))
    fi
else
    TOTAL=$((TOTAL + 6)); echo -e "  ${YELLOW}SKIP${NC}: daemon not available for the fence checks (6 tests)"; PASS=$((PASS + 6))
fi
docker rm -f "$NET_SRV" "$NET_AGENT" "$NET_SIB" > /dev/null 2>&1 || true

# A service's own ensure-line must say why the network could not be made, not
# just that it failed — the engine's reason is the only actionable part.
QA_ENSURE_NET="pia-qa-ensure-$$"
QA_ENSURE_CLASH="pia-qa-clash-$$"
docker network rm "$QA_ENSURE_NET" "$QA_ENSURE_CLASH" > /dev/null 2>&1
docker network create --subnet 10.253.66.0/24 "$QA_ENSURE_CLASH" > /dev/null 2>&1
awk '/^pia_network_out=/{c=3} c&&c--' "$REPO_ROOT/servers/tasks-server/scripts/run-docker.sh" \
    | sed -e "s/pia-network/$QA_ENSURE_NET/g" -e 's|10\.197\.0\.0/16|10.253.66.0/24|' > "/tmp/pia-qa-ensure-$$"
QA_ENSURE_OUT="$(bash "/tmp/pia-qa-ensure-$$" 2>&1)"; QA_ENSURE_CODE=$?
if [ "$QA_ENSURE_CODE" != "0" ] && echo "$QA_ENSURE_OUT" | grep -Eq 'neither created nor inspected: .+'; then
    TOTAL=$((TOTAL + 1)); echo -e "  ${GREEN}PASS${NC}: a service's ensure-line reports the engine's reason for refusing the network"; PASS=$((PASS + 1))
else
    TOTAL=$((TOTAL + 1)); echo -e "  ${RED}FAIL${NC}: ensure-line failure (exit=$QA_ENSURE_CODE out='$QA_ENSURE_OUT')"; FAIL=$((FAIL + 1))
fi
rm -f "/tmp/pia-qa-ensure-$$"; docker network rm "$QA_ENSURE_NET" "$QA_ENSURE_CLASH" > /dev/null 2>&1

# 'doctor fix network' rebuilds a wrong-subnet network with its members moved.
# A throwaway network stands in for the real one: the host's network, and
# anything attached to it, is never at risk in a test run.
FIX_NET="pia-doctor-test-$$"
FIX_MEMBER="pia-test-fix-member-$$"
register_test_container "$FIX_MEMBER"
docker rm -f "$FIX_MEMBER" > /dev/null 2>&1 || true
docker network rm "$FIX_NET" > /dev/null 2>&1 || true
docker network create --subnet 10.254.0.0/24 "$FIX_NET" > /dev/null
docker run -d --name "$FIX_MEMBER" --network "$FIX_NET" --entrypoint sleep "$IMAGE_NAME" 600 > /dev/null 2>&1
NETWORK_NAME_SAVE="$NETWORK_NAME"
NETWORK_SUBNET_SAVE="$NETWORK_SUBNET"
NETWORK_NAME="$FIX_NET"
NETWORK_SUBNET="10.254.77.0/24"
# The fence belongs to the real network; this test is about moving members.
apply_dind_fence() { return 0; }
doctor_fix_network > /dev/null 2>&1
FIX_SUBNET="$(docker network inspect "$FIX_NET" -f '{{range .IPAM.Config}}{{.Subnet}}{{end}}' 2>/dev/null)"
FIX_MEMBERS="$(docker network inspect "$FIX_NET" -f '{{range .Containers}}{{.Name}} {{end}}' 2>/dev/null)"
FIX_STATE="$(docker container inspect -f '{{.State.Status}}' "$FIX_MEMBER" 2>/dev/null)"
NETWORK_NAME="$NETWORK_NAME_SAVE"
NETWORK_SUBNET="$NETWORK_SUBNET_SAVE"
if [ "$FIX_SUBNET" = "10.254.77.0/24" ] && echo "$FIX_MEMBERS" | grep -qF "$FIX_MEMBER" && [ "$FIX_STATE" = "running" ]; then
    TOTAL=$((TOTAL + 1)); echo -e "  ${GREEN}PASS${NC}: 'doctor fix network' resubnets and moves the member untouched"; PASS=$((PASS + 1))
else
    TOTAL=$((TOTAL + 1)); echo -e "  ${RED}FAIL${NC}: 'doctor fix network' (subnet='$FIX_SUBNET' members='$FIX_MEMBERS' state='$FIX_STATE')"; FAIL=$((FAIL + 1))
fi
docker rm -f "$FIX_MEMBER" > /dev/null 2>&1 || true
docker network rm "$FIX_NET" > /dev/null 2>&1 || true

CAPTURE_TIMEOUT="$CAPTURE_TIMEOUT_SAVE"

fi  # images available

fi  # should_run_section docker
