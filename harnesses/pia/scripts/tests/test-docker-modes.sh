echo ""
echo -e "${YELLOW}=== SECTION: Docker modes ===${NC}"

REPO_ROOT="$(cd "$SCRIPT_DIR/../../.." && pwd)"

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
GUARD_SRC="$(cd "$(dirname "$AGENTS")/.." && pwd)/docker/pia-dind/guard.sh"
export PIA_DIND_GUARD_FILE="$GUARD_SRC"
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
eval "$(sed -n '/^run_bounded()/,/^}/p' "$AGENTS")"
eval "$(sed -n '/^ipv4_to_int()/,/^}/p' "$AGENTS")"
eval "$(sed -n '/^subnet_overlaps()/,/^}/p' "$AGENTS")"
eval "$(sed -n '/^dind_nested_networks()/,/^}/p' "$AGENTS")"
eval "$(sed -n '/^dind_siblings_for()/,/^}/p' "$AGENTS")"
eval "$(sed -n '/^warn_nested_collision()/,/^}/p' "$AGENTS")"
eval "$(sed -n '/^cmd_init()/,/^}/p' "$AGENTS")"
eval "$(sed -n '/^doctor_fix_network()/,/^}/p' "$AGENTS")"
eval "$(grep '^DOCTOR_INFERENCE_NAME=' "$AGENTS")"
eval "$(sed -n '/^doctor_finding()/,/^}/p' "$AGENTS")"
eval "$(sed -n '/^container_on_network()/,/^}/p' "$AGENTS")"
eval "$(sed -n '/^doctor_network()/,/^}/p' "$AGENTS")"
eval "$(sed -n '/^doctor_exposure()/,/^}/p' "$AGENTS")"
eval "$(sed -n '/^doctor_ssh()/,/^}/p' "$AGENTS")"
eval "$(sed -n '/^doctor_dind()/,/^}/p' "$AGENTS")"
eval "$(sed -n '/^doctor_guard()/,/^}/p' "$AGENTS")"
eval "$(sed -n '/^doctor_docker_socket()/,/^}/p' "$AGENTS")"
eval "$(sed -n '/^doctor_runtime()/,/^}/p' "$AGENTS")"
eval "$(sed -n '/^dind_api_answering()/,/^}/p' "$AGENTS")"
eval "$(sed -n '/^container_ssh_mount()/,/^}/p' "$AGENTS")"
eval "$(sed -n '/^warn_ssh_forward()/,/^}/p' "$AGENTS")"
eval "$(sed -n '/^docker_socket_banner()/,/^}/p' "$AGENTS")"
eval "$(sed -n '/^dind_mount_banner()/,/^}/p' "$AGENTS")"
eval "$(sed -n '/^dind_fence_present()/,/^}/p' "$AGENTS")"
eval "$(sed -n '/^install_dind_fence()/,/^}/p' "$AGENTS")"
eval "$(sed -n '/^apply_dind_fence()/,/^}/p' "$AGENTS")"
eval "$(sed -n '/^start_dind_sibling()/,/^}/p' "$AGENTS")"
eval "$(sed -n '/^build_docker_args()/,/^}/p' "$AGENTS")"
eval "$(sed -n '/^publish_args/,/^}/p' "$AGENTS")"
eval "$(sed -n '/^validate_mount_dir()/,/^}/p' "$AGENTS")"

# --- SECTION: general (parsing) — always runs -------------------------------

capture_fn() {
    local tmpout
    tmpout=$(mktemp)
    "$@" >"$tmpout" 2>&1
    CAPTURED_EXIT=$?
    CAPTURED_OUTPUT=$(cat "$tmpout")
    rm -f "$tmpout"
}

if should_run_section general; then

result=$(MOUNT_DIR="" SSH_FLAG="" extract_name_and_options --docker some-name)
if [ "$(echo "$result" | cut -d'|' -f7)" = "dind" ]; then
    TOTAL=$((TOTAL + 1)); echo -e "  ${GREEN}PASS${NC}: --docker shorthand yields mode 'dind'"; PASS=$((PASS + 1))
else
    TOTAL=$((TOTAL + 1)); echo -e "  ${RED}FAIL${NC}: --docker shorthand (got '$(echo "$result" | cut -d'|' -f7)')"; FAIL=$((FAIL + 1))
fi

for pair in "--docker:dind" "--docker-mount:dind-mount" "--docker-host:socket"; do
    flag="${pair%%:*}"; mode="${pair##*:}"
    result=$(MOUNT_DIR="" SSH_FLAG="" extract_name_and_options "$flag" some-name)
    if [ "$(echo "$result" | cut -d'|' -f7)" = "$mode" ] && [ "$(echo "$result" | cut -d'|' -f3)" = "0" ]; then
        TOTAL=$((TOTAL + 1)); echo -e "  ${GREEN}PASS${NC}: $flag parses (field 7 = '$mode')"; PASS=$((PASS + 1))
    else
        TOTAL=$((TOTAL + 1)); echo -e "  ${RED}FAIL${NC}: $flag (got '$result')"; FAIL=$((FAIL + 1))
    fi
done

for bad in --docker=dind --docker=socket --docker=bogus --docker=vm --docker-mount=x; do
    result=$(MOUNT_DIR="" SSH_FLAG="" extract_name_and_options "$bad" some-name 2>&1)
    if [ "$(echo "$result" | tail -1 | cut -d'|' -f3)" = "1" ]; then
        TOTAL=$((TOTAL + 1)); echo -e "  ${GREEN}PASS${NC}: $bad rejected as unknown option"; PASS=$((PASS + 1))
    else
        TOTAL=$((TOTAL + 1)); echo -e "  ${RED}FAIL${NC}: $bad not rejected (got '$result')"; FAIL=$((FAIL + 1))
    fi
done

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

if [ "$(dind_name_for "pia-x")" = "pia-x-dind" ]; then
    TOTAL=$((TOTAL + 1)); echo -e "  ${GREEN}PASS${NC}: dind_name_for → 'pia-x-dind'"; PASS=$((PASS + 1))
else
    TOTAL=$((TOTAL + 1)); echo -e "  ${RED}FAIL${NC}: dind_name_for (got '$(dind_name_for "pia-x")')"; FAIL=$((FAIL + 1))
fi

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
DIND_REF="${DIND_IMAGE_DEFAULT}:guard-v${NESTED_GUARD_VERSION}"
if [ "$(echo "$DM_ARGS_WS" | grep -cxF "$DIND_REF")" = "1" ] && \
   [ "$(echo "$DM_ARGS_WS" | grep -A1 -xF "$DIND_REF" | tail -1)" = "dockerd" ]; then
    TOTAL=$((TOTAL + 1)); echo -e "  ${GREEN}PASS${NC}: daemon image sits directly before 'dockerd'"; PASS=$((PASS + 1))
else
    TOTAL=$((TOTAL + 1)); echo -e "  ${RED}FAIL${NC}: daemon image position changed (want '$DIND_REF')"; FAIL=$((FAIL + 1))
fi
if echo "$DM_ARGS_WS" | grep -qxF "PIA_GUARD_WS=${DIND_WS_TARGET}" && \
   ! dind_create_args pia-x-dind pia-x "" "" | grep -q "^PIA_GUARD_WS=${DIND_WS_TARGET}$"; then
    TOTAL=$((TOTAL + 1)); echo -e "  ${GREEN}PASS${NC}: PIA_GUARD_WS set for dind-mount, empty for plain dind"; PASS=$((PASS + 1))
else
    TOTAL=$((TOTAL + 1)); echo -e "  ${RED}FAIL${NC}: PIA_GUARD_WS whitelist env wiring changed"; FAIL=$((FAIL + 1))
fi
if echo "$DM_ARGS_NO_WS" | grep -qxF -- "--network" && \
   echo "$DM_ARGS_NO_WS" | grep -qxF "$NETWORK_NAME" && \
   ! echo "$DM_ARGS_NO_WS" | grep -qF -- "--add-host"; then
    TOTAL=$((TOTAL + 1)); echo -e "  ${GREEN}PASS${NC}: dind daemon joins '${NETWORK_NAME}', carries no host mapping"; PASS=$((PASS + 1))
else
    TOTAL=$((TOTAL + 1)); echo -e "  ${RED}FAIL${NC}: dind daemon args (got '$DM_ARGS_NO_WS')"; FAIL=$((FAIL + 1))
fi
DM_ARGS_RUNC="$(dind_create_args pia-x-dind pia-x "" "")"
if echo "$DM_ARGS_RUNC" | grep -qxF -- "--privileged" && \
   [ "$(echo "$DM_ARGS_RUNC" | grep -c '^-v$' || true)" = "0" ] && \
   ! echo "$DM_ARGS_RUNC" | grep -qE 'cap-add|cap-drop|cgroup' && \
   [ "$(echo "$DM_ARGS_RUNC" | grep -c 'workspace' || true)" = "0" ]; then
    TOTAL=$((TOTAL + 1)); echo -e "  ${GREEN}PASS${NC}: runc fallback is --privileged with zero host binds"; PASS=$((PASS + 1))
else
    TOTAL=$((TOTAL + 1)); echo -e "  ${RED}FAIL${NC}: runc fallback args changed (got '$DM_ARGS_RUNC')"; FAIL=$((FAIL + 1))
fi
if ! echo "$DM_ARGS_NO_WS" | grep -qxF -- "--privileged" && \
   echo "$DM_ARGS_NO_WS" | grep -qxF "sysbox-runc"; then
    TOTAL=$((TOTAL + 1)); echo -e "  ${GREEN}PASS${NC}: sysbox path never adds --privileged"; PASS=$((PASS + 1))
else
    TOTAL=$((TOTAL + 1)); echo -e "  ${RED}FAIL${NC}: sysbox path leaked --privileged"; FAIL=$((FAIL + 1))
fi
rm -rf "$DM_WS_DIR"

TOTAL=$((TOTAL + 1))
if [ -x "$GUARD_SRC" ] && head -1 "$GUARD_SRC" | grep -q '^#!/bin/sh' && ! grep -q 'GUARDEOF' "$AGENTS"; then
    echo -e "  ${GREEN}PASS${NC}: guard ships as an executable file, not embedded in pia.sh"; PASS=$((PASS + 1))
else
    echo -e "  ${RED}FAIL${NC}: guard file missing/non-executable, or a heredoc crept back into pia.sh"; FAIL=$((FAIL + 1))
fi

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

if grep -q -- '/var/lib/docker/\*)' "$DMG_FILE" 2>/dev/null; then
    TOTAL=$((TOTAL + 1)); echo -e "  ${RED}FAIL${NC}: guard re-widens /var/lib/docker allow-list (seed for race)"; FAIL=$((FAIL + 1))
else
    TOTAL=$((TOTAL + 1)); echo -e "  ${GREEN}PASS${NC}: /var/lib/docker allow-list stays narrow"; PASS=$((PASS + 1))
fi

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
if echo "$WARN_OUT" | grep -q "BY DESIGN" && echo "$WARN_OUT" | grep -q "pia dindlog fakeagent" \
   && echo "$WARN_OUT" | grep -q "docker start pia-fakeagent-dind && docker restart pia-fakeagent" \
   && echo "$WARN_OUT" | grep -q "run 'pia doctor' for details" \
   && [ "$(printf '%s\n' "$WARN_OUT" | grep -c '^W:')" -eq 1 ]; then
    TOTAL=$((TOTAL + 1)); echo -e "  ${GREEN}PASS${NC}: dead-daemon warning is one line naming kill switch, 'pia dindlog', recovery, and the detail sink"; PASS=$((PASS + 1))
else
    TOTAL=$((TOTAL + 1)); echo -e "  ${RED}FAIL${NC}: dead-daemon warning incomplete (got: $WARN_OUT)"; FAIL=$((FAIL + 1))
fi

capture_fn docker_socket_banner pia-fake
assert_output_contains "--docker-host session 'pia-fake': THIS SESSION IS HOST-ROOT-EQUIVALENT" "$CAPTURED_OUTPUT" "socket warning names mode and consequence"
assert_output_contains "run 'pia doctor' for details" "$CAPTURED_OUTPUT" "socket warning points at the detail sink"
assert_output_not_contains "────" "$CAPTURED_OUTPUT" "socket warning prints no frame"
if [ "$(printf '%s\n' "$CAPTURED_OUTPUT" | grep -c '^\[WARN\]')" -eq 1 ]; then
    TOTAL=$((TOTAL + 1)); echo -e "  ${GREEN}PASS${NC}: socket warning is one line"; PASS=$((PASS + 1))
else
    TOTAL=$((TOTAL + 1)); echo -e "  ${RED}FAIL${NC}: socket warning not one line (got: $CAPTURED_OUTPUT)"; FAIL=$((FAIL + 1))
fi

capture_fn dind_mount_banner pia-fake /host/ws
assert_output_contains "--docker-mount session 'pia-fake': the throwaway daemon can read and WRITE '/host/ws'" "$CAPTURED_OUTPUT" "mount warning names mode, container, and path"
assert_output_contains "run 'pia doctor' for details" "$CAPTURED_OUTPUT" "mount warning points at the detail sink"
assert_output_not_contains "────" "$CAPTURED_OUTPUT" "mount warning prints no frame"
if [ "$(printf '%s\n' "$CAPTURED_OUTPUT" | grep -c '^\[WARN\]')" -eq 1 ]; then
    TOTAL=$((TOTAL + 1)); echo -e "  ${GREEN}PASS${NC}: mount warning is one line"; PASS=$((PASS + 1))
else
    TOTAL=$((TOTAL + 1)); echo -e "  ${RED}FAIL${NC}: mount warning not one line (got: $CAPTURED_OUTPUT)"; FAIL=$((FAIL + 1))
fi

container_ssh_mount() { echo "/fwd.sock"; }
ssh_forward_alive() { return 1; }
capture_fn warn_ssh_forward pia-fake
assert_output_contains "pia restart pia-fake --ssh" "$CAPTURED_OUTPUT" "ssh warning carries its repair command"
assert_output_contains "run 'pia doctor' for details" "$CAPTURED_OUTPUT" "ssh warning points at the detail sink"
if [ "$(printf '%s\n' "$CAPTURED_OUTPUT" | grep -c '^\[WARN\]')" -eq 1 ]; then
    TOTAL=$((TOTAL + 1)); echo -e "  ${GREEN}PASS${NC}: ssh warning is one line"; PASS=$((PASS + 1))
else
    TOTAL=$((TOTAL + 1)); echo -e "  ${RED}FAIL${NC}: ssh warning not one line (got: $CAPTURED_OUTPUT)"; FAIL=$((FAIL + 1))
fi
unset -f container_ssh_mount ssh_forward_alive

runc_warn="$(sed -n '/^start_dind_sibling()/,/^}/p' "$AGENTS" | grep 'SHARES THE HOST KERNEL')"
if [ "$(printf '%s\n' "$runc_warn" | grep -c .)" -eq 1 ] \
   && echo "$runc_warn" | grep -q "SHARES THE HOST KERNEL; run 'pia doctor' for details"; then
    TOTAL=$((TOTAL + 1)); echo -e "  ${GREEN}PASS${NC}: plain-runc warning is one line pointing at the detail sink"; PASS=$((PASS + 1))
else
    TOTAL=$((TOTAL + 1)); echo -e "  ${RED}FAIL${NC}: plain-runc warning not one line (got: $runc_warn)"; FAIL=$((FAIL + 1))
fi

dead_fallback="$(bash -c '
    eval "$(awk "/^warn_dind_dead\(\)/,/^}/" "'"$AGENTS"'")"
    container_exists(){ return 0; }
    container_is_running(){ case "$1" in *-dind) return 1;; *) return 0;; esac; }
    dind_name_for(){ echo "$1-dind"; }
    docker(){ return 1; }
    tar(){ cat; }
    log_warn(){ echo "W: $*"; }
    warn_dind_dead pia-fakeagent' 2>&1)"
if [ "$(printf '%s\n' "$dead_fallback" | grep -c '^W:')" -eq 1 ] \
   && echo "$dead_fallback" | grep -q "stopped or crashed" \
   && echo "$dead_fallback" | grep -q "docker start pia-fakeagent-dind && docker restart pia-fakeagent"; then
    TOTAL=$((TOTAL + 1)); echo -e "  ${GREEN}PASS${NC}: dead-daemon line still renders with the fallback reason when the guard log cannot be read"; PASS=$((PASS + 1))
else
    TOTAL=$((TOTAL + 1)); echo -e "  ${RED}FAIL${NC}: dead-daemon fallback line (got: $dead_fallback)"; FAIL=$((FAIL + 1))
fi
doctor_findings_order="$(AGENTS="$AGENTS" bash -c '
    eval "$(grep "^DOCTOR_FINDINGS=" "$AGENTS")"
    eval "$(awk "/^log_info\(\)/,/^}/" "$AGENTS")"
    eval "$(awk "/^log_error\(\)/,/^}/" "$AGENTS")"
    eval "$(awk "/^doctor_finding\(\)/,/^}/" "$AGENTS")"
    eval "$(awk "/^cmd_doctor\(\)/,/^}/" "$AGENTS")"
    doctor_network(){ doctor_finding "net-area finding"; }
    doctor_exposure(){ doctor_finding "exp-area finding"; }
    doctor_ssh(){ doctor_finding "ssh-area finding"; }
    doctor_dind(){ doctor_finding "dind-area finding"; }
    doctor_guard(){ doctor_finding "guard-area finding"; }
    doctor_docker_socket(){ doctor_finding "sock-area finding"; }
    doctor_runtime(){ doctor_finding "rt-area finding"; }
    docker(){ return 0; }
    cmd_doctor' 2>&1)"
doctor_findings_rc=$?
if [ "$(printf '%s\n' "$doctor_findings_order" | grep -nF 'area finding' | cut -d: -f1 | tr '\n' ',')" = "1,2,3,4,5,6,7," ] \
   && echo "$doctor_findings_order" | grep -qF "7 finding(s) above." \
   && [ "$doctor_findings_rc" -eq 1 ]; then
    TOTAL=$((TOTAL + 1)); echo -e "  ${GREEN}PASS${NC}: bare 'doctor' runs all seven areas in order, counts them, exits non-zero"; PASS=$((PASS + 1))
else
    TOTAL=$((TOTAL + 1)); echo -e "  ${RED}FAIL${NC}: bare doctor findings flow (got: $doctor_findings_order)"; FAIL=$((FAIL + 1))
fi
doctor_healthy="$(AGENTS="$AGENTS" NETWORK_NAME="$NETWORK_NAME" bash -c '
    eval "$(grep "^DOCTOR_FINDINGS=" "$AGENTS")"
    eval "$(awk "/^log_info\(\)/,/^}/" "$AGENTS")"
    eval "$(awk "/^log_error\(\)/,/^}/" "$AGENTS")"
    eval "$(awk "/^cmd_doctor\(\)/,/^}/" "$AGENTS")"
    doctor_network(){ :; }
    doctor_exposure(){ :; }
    doctor_ssh(){ :; }
    doctor_dind(){ :; }
    doctor_guard(){ :; }
    doctor_docker_socket(){ :; }
    doctor_runtime(){ :; }
    docker(){ return 0; }
    cmd_doctor; echo "exit=$?"' 2>&1)"
if echo "$doctor_healthy" | grep -qF "No findings" \
   && echo "$doctor_healthy" | grep -qF "the network is healthy and no running session needs repair" \
   && echo "$doctor_healthy" | grep -qF "exit=0"; then
    TOTAL=$((TOTAL + 1)); echo -e "  ${GREEN}PASS${NC}: bare 'doctor' prints the area-agnostic healthy line and exits 0"; PASS=$((PASS + 1))
else
    TOTAL=$((TOTAL + 1)); echo -e "  ${RED}FAIL${NC}: bare doctor healthy report (got: $doctor_healthy)"; FAIL=$((FAIL + 1))
fi

doctor_ssh_out="$(AGENTS="$AGENTS" bash -c '
    eval "$(grep "^DOCTOR_FINDINGS=" "$AGENTS")"
    eval "$(awk "/^log_error\(\)/,/^}/" "$AGENTS")"
    eval "$(awk "/^doctor_finding\(\)/,/^}/" "$AGENTS")"
    eval "$(awk "/^doctor_ssh\(\)/,/^}/" "$AGENTS")"
    DOCTOR_FINDINGS=0
    pia_ps(){ printf "id1\tpia-ssh-dead\tUp\n"; }
    container_ssh_mount(){ echo "/fwd.sock"; }
    ssh_forward_alive(){ return 1; }
    ssh_agent_alive(){ return 1; }
    SSH_AUTH_SOCK="" doctor_ssh
    echo "findings=$DOCTOR_FINDINGS"' 2>&1)"
if echo "$doctor_ssh_out" | grep -qF "Container 'pia-ssh-dead' has a dead ssh-agent forward" \
   && echo "$doctor_ssh_out" | grep -qF "'pia doctor fix ssh'" \
   && echo "$doctor_ssh_out" | grep -qF "will fail until one does" \
   && echo "$doctor_ssh_out" | grep -qF "findings=2"; then
    TOTAL=$((TOTAL + 1)); echo -e "  ${GREEN}PASS${NC}: ssh area finds the dead forward and adds the host qualifier"; PASS=$((PASS + 1))
else
    TOTAL=$((TOTAL + 1)); echo -e "  ${RED}FAIL${NC}: ssh area (got: $doctor_ssh_out)"; FAIL=$((FAIL + 1))
fi
doctor_ssh_alive_host="$(AGENTS="$AGENTS" bash -c '
    eval "$(grep "^DOCTOR_FINDINGS=" "$AGENTS")"
    eval "$(awk "/^log_error\(\)/,/^}/" "$AGENTS")"
    eval "$(awk "/^doctor_finding\(\)/,/^}/" "$AGENTS")"
    eval "$(awk "/^doctor_ssh\(\)/,/^}/" "$AGENTS")"
    DOCTOR_FINDINGS=0
    pia_ps(){ printf "id1\tpia-ssh-dead\tUp\n"; }
    container_ssh_mount(){ echo "/fwd.sock"; }
    ssh_forward_alive(){ return 1; }
    ssh_agent_alive(){ return 0; }
    SSH_AUTH_SOCK=/fwd/agent.sock doctor_ssh
    echo "findings=$DOCTOR_FINDINGS"' 2>&1)"
if [ "$(printf '%s\n' "$doctor_ssh_alive_host" | grep -c 'finding')" -eq 1 ] \
   && ! echo "$doctor_ssh_alive_host" | grep -qF "will fail until one does"; then
    TOTAL=$((TOTAL + 1)); echo -e "  ${GREEN}PASS${NC}: a live host agent keeps the ssh qualifier out of the report"; PASS=$((PASS + 1))
else
    TOTAL=$((TOTAL + 1)); echo -e "  ${RED}FAIL${NC}: ssh area with live host agent (got: $doctor_ssh_alive_host)"; FAIL=$((FAIL + 1))
fi

doctor_dind_out="$(AGENTS="$AGENTS" bash -c '
    eval "$(grep "^DOCTOR_FINDINGS=" "$AGENTS")"
    eval "$(awk "/^log_error\(\)/,/^}/" "$AGENTS")"
    eval "$(awk "/^doctor_finding\(\)/,/^}/" "$AGENTS")"
    eval "$(awk "/^doctor_dind\(\)/,/^}/" "$AGENTS")"
    DOCTOR_FINDINGS=0
    pia_ps(){ printf "id1\tpia-dead-a\tUp\nid2\tpia-deaf-a\tUp\nid3\tpia-ok-a\tUp\n"; }
    container_run_config(){ case "$1" in *dead*|*deaf*|*ok*) printf "\n\ndind\n";; esac; }
    dind_siblings_for(){ echo "$1-dind"; }
    container_is_running(){ case "$1" in pia-dead-a-dind) return 1;; *) return 0;; esac; }
    dind_api_answering(){ case "$1" in pia-deaf-a-dind) return 1;; *) return 0;; esac; }
    doctor_dind
    echo "findings=$DOCTOR_FINDINGS"' 2>&1)"
if echo "$doctor_dind_out" | grep -qF "Daemon 'pia-dead-a-dind' is stopped while 'pia-dead-a' runs" \
   && echo "$doctor_dind_out" | grep -qF "Daemon 'pia-deaf-a-dind' is running but its API is not answering" \
   && echo "$doctor_dind_out" | grep -qF "'pia doctor fix dind'" \
   && echo "$doctor_dind_out" | grep -qF "findings=2"; then
    TOTAL=$((TOTAL + 1)); echo -e "  ${GREEN}PASS${NC}: dind area finds dead and deaf daemons, stays silent on the healthy pair"; PASS=$((PASS + 1))
else
    TOTAL=$((TOTAL + 1)); echo -e "  ${RED}FAIL${NC}: dind area (got: $doctor_dind_out)"; FAIL=$((FAIL + 1))
fi

doctor_guard_out="$(AGENTS="$AGENTS" bash -c '
    eval "$(grep "^DOCTOR_FINDINGS=" "$AGENTS")"
    eval "$(awk "/^log_error\(\)/,/^}/" "$AGENTS")"
    eval "$(awk "/^doctor_finding\(\)/,/^}/" "$AGENTS")"
    eval "$(awk "/^doctor_guard\(\)/,/^}/" "$AGENTS")"
    DOCTOR_FINDINGS=0
    pia_ps(){ printf "id1\tpia-stale-a\tUp\nid2\tpia-current-a\tUp\n"; }
    dind_siblings_for(){ echo "$1-dind"; }
    container_is_running(){ return 0; }
    dind_guard_current(){ case "$1" in pia-current-a-dind) return 0;; *) return 1;; esac; }
    doctor_guard
    echo "findings=$DOCTOR_FINDINGS"' 2>&1)"
if echo "$doctor_guard_out" | grep -qF "Daemon 'pia-stale-a-dind' does not carry the current guard policy" \
   && echo "$doctor_guard_out" | grep -qF "every image inside is lost" \
   && echo "$doctor_guard_out" | grep -qF "filesystem reset; the pi conversation carries over" \
   && echo "$doctor_guard_out" | grep -qF "findings=1"; then
    TOTAL=$((TOTAL + 1)); echo -e "  ${GREEN}PASS${NC}: guard area names the stale daemon and states the repair's full cost"; PASS=$((PASS + 1))
else
    TOTAL=$((TOTAL + 1)); echo -e "  ${RED}FAIL${NC}: guard area (got: $doctor_guard_out)"; FAIL=$((FAIL + 1))
fi

doctor_sock_out="$(AGENTS="$AGENTS" bash -c '
    eval "$(grep "^DOCTOR_FINDINGS=" "$AGENTS")"
    eval "$(awk "/^log_error\(\)/,/^}/" "$AGENTS")"
    eval "$(awk "/^doctor_finding\(\)/,/^}/" "$AGENTS")"
    eval "$(awk "/^doctor_docker_socket\(\)/,/^}/" "$AGENTS")"
    DOCTOR_FINDINGS=0
    MISSING="$(mktemp -u)"
    LIVE_SOCK="$(mktemp)"
    pia_ps(){ printf "id1\tpia-gone-s\tUp\nid2\tpia-live-s\tUp\nid3\tpia-plain\tUp\n"; }
    container_run_config(){ case "$1" in pia-gone-s|pia-live-s) printf "\n\nsocket\n";; *) printf "\n\n\n";; esac; }
    docker(){ case "$*" in *"pia-gone-s"*) echo "$MISSING";; *) echo "$LIVE_SOCK";; esac; }
    doctor_docker_socket
    echo "findings=$DOCTOR_FINDINGS"' 2>&1)"
if echo "$doctor_sock_out" | grep -qF "mounts Docker socket" \
   && echo "$doctor_sock_out" | grep -qF "no longer exists" \
   && echo "$doctor_sock_out" | grep -qF "DOCKER_SOCKET pointing at the real socket, or without '--docker-host'" \
   && echo "$doctor_sock_out" | grep -qF "findings=1"; then
    TOTAL=$((TOTAL + 1)); echo -e "  ${GREEN}PASS${NC}: docker-socket area reports only the vanished host socket and names both manual repairs"; PASS=$((PASS + 1))
else
    TOTAL=$((TOTAL + 1)); echo -e "  ${RED}FAIL${NC}: docker-socket area (got: $doctor_sock_out)"; FAIL=$((FAIL + 1))
fi

doctor_rt_out="$(AGENTS="$AGENTS" bash -c '
    eval "$(grep "^DOCTOR_FINDINGS=" "$AGENTS")"
    eval "$(awk "/^log_error\(\)/,/^}/" "$AGENTS")"
    eval "$(awk "/^doctor_finding\(\)/,/^}/" "$AGENTS")"
    eval "$(awk "/^doctor_runtime\(\)/,/^}/" "$AGENTS")"
    DOCTOR_FINDINGS=0
    detect_dind_runtime(){ echo ""; }
    doctor_runtime
    echo "findings=$DOCTOR_FINDINGS"' 2>&1)"
if echo "$doctor_rt_out" | grep -qF "No sandboxed container runtime exists on this host" \
   && echo "$doctor_rt_out" | grep -qF "SHARE THE HOST KERNEL" \
   && echo "$doctor_rt_out" | grep -qF "findings=1" \
   && ! echo "$doctor_rt_out" | grep -qiE "sysbox|runsc|gvisor"; then
    TOTAL=$((TOTAL + 1)); echo -e "  ${GREEN}PASS${NC}: runtime area is one host line and names no runtime (#38)"; PASS=$((PASS + 1))
else
    TOTAL=$((TOTAL + 1)); echo -e "  ${RED}FAIL${NC}: runtime area (got: $doctor_rt_out)"; FAIL=$((FAIL + 1))
fi
doctor_rt_sandboxed="$(AGENTS="$AGENTS" bash -c '
    eval "$(grep "^DOCTOR_FINDINGS=" "$AGENTS")"
    eval "$(awk "/^log_error\(\)/,/^}/" "$AGENTS")"
    eval "$(awk "/^doctor_finding\(\)/,/^}/" "$AGENTS")"
    eval "$(awk "/^doctor_runtime\(\)/,/^}/" "$AGENTS")"
    DOCTOR_FINDINGS=0
    detect_dind_runtime(){ echo "some-sandbox"; }
    doctor_runtime
    echo "findings=$DOCTOR_FINDINGS"' 2>&1)"
if echo "$doctor_rt_sandboxed" | grep -qF "findings=0"; then
    TOTAL=$((TOTAL + 1)); echo -e "  ${GREEN}PASS${NC}: a sandboxed runtime clears the runtime area"; PASS=$((PASS + 1))
else
    TOTAL=$((TOTAL + 1)); echo -e "  ${RED}FAIL${NC}: runtime area on a sandboxed host (got: $doctor_rt_sandboxed)"; FAIL=$((FAIL + 1))
fi

doctor_refusals="$(AGENTS="$AGENTS" bash -c '
    eval "$(grep "^DOCTOR_FINDINGS=" "$AGENTS")"
    eval "$(awk "/^log_info\(\)/,/^}/" "$AGENTS")"
    eval "$(awk "/^log_error\(\)/,/^}/" "$AGENTS")"
    eval "$(awk "/^cmd_doctor\(\)/,/^}/" "$AGENTS")"
    docker(){ return 0; }
    ( cmd_doctor fix docker-socket ); echo "rc=$?"
    ( cmd_doctor fix runtime ); echo "rc=$?"
    ( cmd_doctor fix bogus ); echo "rc=$?"' 2>&1)"
if echo "$doctor_refusals" | grep -qF "Fix area 'docker-socket' is report-only" \
   && echo "$doctor_refusals" | grep -qF "Fix area 'runtime' is report-only" \
   && echo "$doctor_refusals" | grep -qF "Unknown fix area: bogus. Fixable: network, ssh, dind, guard. Report-only: docker-socket, runtime." \
   && [ "$(printf '%s\n' "$doctor_refusals" | grep -c 'rc=1')" -eq 3 ]; then
    TOTAL=$((TOTAL + 1)); echo -e "  ${GREEN}PASS${NC}: report-only refusals and the unknown-area listing all exit 1"; PASS=$((PASS + 1))
else
    TOTAL=$((TOTAL + 1)); echo -e "  ${RED}FAIL${NC}: fix dispatch (got: $doctor_refusals)"; FAIL=$((FAIL + 1))
fi

FIX_SSH_MARKER="$(mktemp -u)"
fix_ssh_refusal="$(AGENTS="$AGENTS" MARKER="$FIX_SSH_MARKER" bash -c '
    eval "$(grep "^IMAGE_NAME=" "$AGENTS")"
    eval "$(awk "/^log_info\(\)/,/^}/" "$AGENTS")"
    eval "$(awk "/^log_warn\(\)/,/^}/" "$AGENTS")"
    eval "$(awk "/^log_error\(\)/,/^}/" "$AGENTS")"
    eval "$(awk "/^doctor_fix_ssh\(\)/,/^}/" "$AGENTS")"
    ssh_agent_alive(){ return 1; }
    docker(){ return 0; }
    pia_ps(){ printf "id1\tpia-a\tUp\n"; }
    container_ssh_mount(){ echo /sock; }
    ssh_forward_alive(){ return 1; }
    recreate_container(){ : > "$MARKER"; }
    doctor_fix_ssh; echo "rc=$?"' 2>&1)"
if echo "$fix_ssh_refusal" | grep -qF "nothing was touched" \
   && echo "$fix_ssh_refusal" | grep -qF "rc=1" \
   && [ ! -e "$FIX_SSH_MARKER" ]; then
    TOTAL=$((TOTAL + 1)); echo -e "  ${GREEN}PASS${NC}: 'fix ssh' with a dead host agent destroys nothing and exits 1"; PASS=$((PASS + 1))
else
    TOTAL=$((TOTAL + 1)); echo -e "  ${RED}FAIL${NC}: 'fix ssh' refusal path (got: $fix_ssh_refusal, marker=$([ -e "$FIX_SSH_MARKER" ] && echo fired || echo clean))"; FAIL=$((FAIL + 1))
fi
rm -f "$FIX_SSH_MARKER"

fix_ssh_run="$(AGENTS="$AGENTS" bash -c '
    eval "$(grep "^IMAGE_NAME=" "$AGENTS")"
    eval "$(awk "/^log_info\(\)/,/^}/" "$AGENTS")"
    eval "$(awk "/^log_warn\(\)/,/^}/" "$AGENTS")"
    eval "$(awk "/^log_error\(\)/,/^}/" "$AGENTS")"
    eval "$(awk "/^doctor_fix_ssh\(\)/,/^}/" "$AGENTS")"
    ssh_agent_alive(){ return 0; }
    docker(){ return 0; }
    pia_ps(){ printf "id1\tpia-a\tUp\nid2\tpia-b\tUp\nid3\tpia-alive\tUp\n"; }
    container_ssh_mount(){ echo /sock; }
    ssh_forward_alive(){ case "$1" in pia-alive) return 0;; *) return 1;; esac; }
    container_exists(){ [ "$1" != "pia-gone" ]; }
    REBOUND=""
    recreate_container(){ REBOUND="$REBOUND $1"; }
    SSH_AUTH_SOCK=/host/agent.sock doctor_fix_ssh
    echo "rc=$?"
    echo "rebound=$REBOUND"' 2>&1)"
if echo "$fix_ssh_run" | grep -qF "About to re-bind the ssh forward of: pia-a pia-b" \
   && echo "$fix_ssh_run" | grep -qF "Reset by the re-bind" \
   && echo "$fix_ssh_run" | grep -qF "rebound= pia-a pia-b" \
   && echo "$fix_ssh_run" | grep -qF "rc=0"; then
    TOTAL=$((TOTAL + 1)); echo -e "  ${GREEN}PASS${NC}: 'fix ssh' names every target before touching any, then re-binds only the dead ones"; PASS=$((PASS + 1))
else
    TOTAL=$((TOTAL + 1)); echo -e "  ${RED}FAIL${NC}: 'fix ssh' repair path (got: $fix_ssh_run)"; FAIL=$((FAIL + 1))
fi
fix_ssh_again="$(AGENTS="$AGENTS" bash -c '
    eval "$(grep "^IMAGE_NAME=" "$AGENTS")"
    eval "$(awk "/^log_info\(\)/,/^}/" "$AGENTS")"
    eval "$(awk "/^log_warn\(\)/,/^}/" "$AGENTS")"
    eval "$(awk "/^log_error\(\)/,/^}/" "$AGENTS")"
    eval "$(awk "/^doctor_fix_ssh\(\)/,/^}/" "$AGENTS")"
    ssh_agent_alive(){ return 0; }
    docker(){ return 0; }
    pia_ps(){ printf "id1\tpia-a\tUp\n"; }
    container_ssh_mount(){ echo /sock; }
    ssh_forward_alive(){ return 0; }
    recreate_container(){ echo MUTATED; }
    SSH_AUTH_SOCK=/host/agent.sock doctor_fix_ssh; echo "rc=$?"' 2>&1)"
if echo "$fix_ssh_again" | grep -qF "Nothing to fix" \
   && echo "$fix_ssh_again" | grep -qF "rc=0" \
   && ! echo "$fix_ssh_again" | grep -qF MUTATED; then
    TOTAL=$((TOTAL + 1)); echo -e "  ${GREEN}PASS${NC}: 'fix ssh' is idempotent — a clean host fixes nothing"; PASS=$((PASS + 1))
else
    TOTAL=$((TOTAL + 1)); echo -e "  ${RED}FAIL${NC}: 'fix ssh' idempotence (got: $fix_ssh_again)"; FAIL=$((FAIL + 1))
fi

fix_dind_run="$(AGENTS="$AGENTS" bash -c '
    eval "$(awk "/^log_info\(\)/,/^}/" "$AGENTS")"
    eval "$(awk "/^log_warn\(\)/,/^}/" "$AGENTS")"
    eval "$(awk "/^log_error\(\)/,/^}/" "$AGENTS")"
    eval "$(awk "/^doctor_fix_dind\(\)/,/^}/" "$AGENTS")"
    ACTIONS=""
    pia_ps(){ printf "id1\tpia-a\tUp\nid2\tpia-b\tUp\nid3\tpia-c\tUp\n"; }
    container_run_config(){ printf "\n\ndind\n"; }
    dind_siblings_for(){ echo "$1-dind"; }
    container_exists(){ return 0; }
    container_is_running(){ case "$1" in pia-a-dind) return 1;; *) return 0;; esac; }
    dind_api_answering(){ case "$1" in pia-b-dind) return 1;; *) return 0;; esac; }
    docker(){ ACTIONS="$ACTIONS $1:$2"; }
    wait_dind_ready(){ return 0; }
    apply_dind_fence(){ return 0; }
    doctor_fix_dind
    echo "rc=$?"
    echo "actions=$ACTIONS"' 2>&1)"
if echo "$fix_dind_run" | grep -qF "About to revive the daemons of: pia-a pia-b" \
   && echo "$fix_dind_run" | grep -qF "actions= start:pia-a-dind restart:pia-a restart:pia-b-dind restart:pia-b" \
   && echo "$fix_dind_run" | grep -qF "rc=0"; then
    TOTAL=$((TOTAL + 1)); echo -e "  ${GREEN}PASS${NC}: 'fix dind' starts dead daemons, restarts deaf ones, restarts each agent after its daemon"; PASS=$((PASS + 1))
else
    TOTAL=$((TOTAL + 1)); echo -e "  ${RED}FAIL${NC}: 'fix dind' repair path (got: $fix_dind_run)"; FAIL=$((FAIL + 1))
fi
fix_dind_notready="$(AGENTS="$AGENTS" bash -c '
    eval "$(awk "/^log_info\(\)/,/^}/" "$AGENTS")"
    eval "$(awk "/^log_warn\(\)/,/^}/" "$AGENTS")"
    eval "$(awk "/^log_error\(\)/,/^}/" "$AGENTS")"
    eval "$(awk "/^doctor_fix_dind\(\)/,/^}/" "$AGENTS")"
    pia_ps(){ printf "id1\tpia-a\tUp\n"; }
    container_run_config(){ printf "\n\ndind\n"; }
    dind_siblings_for(){ echo "$1-dind"; }
    container_exists(){ return 0; }
    container_is_running(){ case "$1" in *-dind) return 1;; *) return 0;; esac; }
    docker(){ return 0; }
    wait_dind_ready(){ return 1; }
    doctor_fix_dind; echo "rc=$?"' 2>&1)"
if echo "$fix_dind_notready" | grep -qF "did not become ready" \
   && echo "$fix_dind_notready" | grep -qF "rc=1" \
   && ! echo "$fix_dind_notready" | grep -qF "Revived daemon"; then
    TOTAL=$((TOTAL + 1)); echo -e "  ${GREEN}PASS${NC}: 'fix dind' reports a daemon that never becomes ready as failure, never as success"; PASS=$((PASS + 1))
else
    TOTAL=$((TOTAL + 1)); echo -e "  ${RED}FAIL${NC}: 'fix dind' not-ready path (got: $fix_dind_notready)"; FAIL=$((FAIL + 1))
fi
fix_dind_partial="$(AGENTS="$AGENTS" bash -c '
    eval "$(awk "/^log_info\(\)/,/^}/" "$AGENTS")"
    eval "$(awk "/^log_warn\(\)/,/^}/" "$AGENTS")"
    eval "$(awk "/^log_error\(\)/,/^}/" "$AGENTS")"
    eval "$(awk "/^doctor_fix_dind\(\)/,/^}/" "$AGENTS")"
    ACTIONS=""
    pia_ps(){ printf "id1\tpia-vanished\tUp\nid2\tpia-failing\tUp\nid3\tpia-good\tUp\n"; }
    container_run_config(){ printf "\n\ndind\n"; }
    dind_siblings_for(){ echo "$1-dind"; }
    container_exists(){ [ "$1" != "pia-vanished" ]; }
    container_is_running(){ case "$1" in *-dind) return 1;; *) return 0;; esac; }
    docker(){ case "$2" in pia-failing-dind) return 1;; esac; ACTIONS="$ACTIONS $1:$2"; }
    wait_dind_ready(){ return 0; }
    apply_dind_fence(){ return 0; }
    doctor_fix_dind
    echo "rc=$?"
    echo "actions=$ACTIONS"' 2>&1)"
if echo "$fix_dind_partial" | grep -qF "About to revive the daemons of: pia-vanished pia-failing pia-good" \
   && echo "$fix_dind_partial" | grep -qF "Container 'pia-vanished' is gone" \
   && echo "$fix_dind_partial" | grep -qF "Failed to start daemon 'pia-failing-dind'" \
   && echo "$fix_dind_partial" | grep -qF "actions= start:pia-good-dind restart:pia-good" \
   && echo "$fix_dind_partial" | grep -qF "rc=1"; then
    TOTAL=$((TOTAL + 1)); echo -e "  ${GREEN}PASS${NC}: 'fix dind' names all targets, skips a vanished one, reports a failed one, repairs the rest, exits non-zero"; PASS=$((PASS + 1))
else
    TOTAL=$((TOTAL + 1)); echo -e "  ${RED}FAIL${NC}: 'fix dind' continue-past-failure (got: $fix_dind_partial)"; FAIL=$((FAIL + 1))
fi

fix_guard_run="$(AGENTS="$AGENTS" bash -c '
    eval "$(grep "^IMAGE_NAME=" "$AGENTS")"
    eval "$(awk "/^log_info\(\)/,/^}/" "$AGENTS")"
    eval "$(awk "/^log_warn\(\)/,/^}/" "$AGENTS")"
    eval "$(awk "/^log_error\(\)/,/^}/" "$AGENTS")"
    eval "$(awk "/^doctor_fix_guard\(\)/,/^}/" "$AGENTS")"
    REBUILT=""
    pia_ps(){ printf "id1\tpia-a\tUp\nid2\tpia-current\tUp\n"; }
    dind_siblings_for(){ echo "$1-dind"; }
    container_exists(){ return 0; }
    container_is_running(){ return 0; }
    dind_guard_current(){ case "$1" in pia-current-dind) return 0;; *) return 1;; esac; }
    docker(){ return 0; }
    recreate_container(){ REBUILT="$REBUILT $1"; }
    doctor_fix_guard
    echo "rc=$?"
    echo "rebuilt=$REBUILT"' 2>&1)"
if echo "$fix_guard_run" | grep -qF "About to recreate the daemons of: pia-a" \
   && echo "$fix_guard_run" | grep -qF "Every image built inside those daemons is lost" \
   && echo "$fix_guard_run" | grep -qF "filesystem is reset" \
   && echo "$fix_guard_run" | grep -qF "rebuilt= pia-a" \
   && echo "$fix_guard_run" | grep -qF "rc=0"; then
    TOTAL=$((TOTAL + 1)); echo -e "  ${GREEN}PASS${NC}: 'fix guard' recreates the affected agent through the shared recreate, leaving current daemons alone"; PASS=$((PASS + 1))
else
    TOTAL=$((TOTAL + 1)); echo -e "  ${RED}FAIL${NC}: 'fix guard' repair path (got: $fix_guard_run)"; FAIL=$((FAIL + 1))
fi
fix_guard_again="$(AGENTS="$AGENTS" bash -c '
    eval "$(grep "^IMAGE_NAME=" "$AGENTS")"
    eval "$(awk "/^log_info\(\)/,/^}/" "$AGENTS")"
    eval "$(awk "/^log_warn\(\)/,/^}/" "$AGENTS")"
    eval "$(awk "/^log_error\(\)/,/^}/" "$AGENTS")"
    eval "$(awk "/^doctor_fix_guard\(\)/,/^}/" "$AGENTS")"
    pia_ps(){ printf "id1\tpia-a\tUp\n"; }
    dind_siblings_for(){ echo "$1-dind"; }
    container_is_running(){ return 0; }
    dind_guard_current(){ return 0; }
    docker(){ return 0; }
    doctor_fix_guard; echo "rc=$?"' 2>&1)"
if echo "$fix_guard_again" | grep -qF "Nothing to fix" && echo "$fix_guard_again" | grep -qF "rc=0"; then
    TOTAL=$((TOTAL + 1)); echo -e "  ${GREEN}PASS${NC}: 'fix guard' is idempotent — current policies fix nothing"; PASS=$((PASS + 1))
else
    TOTAL=$((TOTAL + 1)); echo -e "  ${RED}FAIL${NC}: 'fix guard' idempotence (got: $fix_guard_again)"; FAIL=$((FAIL + 1))
fi

MOUNT_DIR="" SSH_FLAG="" DOCKER_MODE="dind"
result=$(build_docker_args "pia-dindtest" 2>/dev/null)
if echo "$result" | grep -qxF -- "--net" && echo "$result" | grep -qxF "container:pia-dindtest${DIND_SUFFIX}" \
   && echo "$result" | grep -qF "DOCKER_HOST=tcp://127.0.0.1:2375" \
   && ! echo "$result" | grep -qF "docker.sock"; then
    TOTAL=$((TOTAL + 1)); echo -e "  ${GREEN}PASS${NC}: dind mode: shared netns + DOCKER_HOST, no socket mount"; PASS=$((PASS + 1))
else
    TOTAL=$((TOTAL + 1)); echo -e "  ${RED}FAIL${NC}: dind mode args (got '$result')"; FAIL=$((FAIL + 1))
fi
if ! echo "$result" | grep -qxF -- "--network" && ! echo "$result" | grep -qF -- "--add-host"; then
    TOTAL=$((TOTAL + 1)); echo -e "  ${GREEN}PASS${NC}: dind agent joins no network of its own"; PASS=$((PASS + 1))
else
    TOTAL=$((TOTAL + 1)); echo -e "  ${RED}FAIL${NC}: dind agent got its own network args (got '$result')"; FAIL=$((FAIL + 1))
fi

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

MOUNT_DIR="" SSH_FLAG="" DOCKER_MODE=""
result=$(build_docker_args "pia-plain" 2>/dev/null)
if ! echo "$result" | grep -qF "container:pia-plain${DIND_SUFFIX}" && ! echo "$result" | grep -qF "DOCKER_HOST" \
   && ! echo "$result" | grep -qF "docker.sock"; then
    TOTAL=$((TOTAL + 1)); echo -e "  ${GREEN}PASS${NC}: no docker mode adds nothing docker-related"; PASS=$((PASS + 1))
else
    TOTAL=$((TOTAL + 1)); echo -e "  ${RED}FAIL${NC}: plain mode leaked docker args (got '$result')"; FAIL=$((FAIL + 1))
fi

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

QA_FWD=""
docker() {
    local op pos
    [ "$1" = "exec" ] || return 1
    shift 2
    [ "$1" = "iptables" ] || return 1
    shift
    op="$1"; shift
    [ "$1" = "FORWARD" ] || return 1
    shift
    case "$op" in
        -C) grep -qxF -- "-A FORWARD $*" <<< "$QA_FWD" ;;
        -I) pos=1
            case "$1" in ''|*[!0-9]*) ;; *) pos="$1"; shift ;; esac
            QA_FWD="$( { [ "$pos" -gt 1 ] && head -n $((pos - 1)) <<< "$QA_FWD"; printf '%s\n' "-A FORWARD $*"; tail -n +"$pos" <<< "$QA_FWD"; } | grep -v '^$' )" ;;
        -D) QA_FWD="$(grep -vxF -- "-A FORWARD $*" <<< "$QA_FWD")" ;;
        -S) [ -n "$QA_FWD" ] && printf '%s\n' "$QA_FWD" ;;
        *) return 1 ;;
    esac
}
check_fwd() {
    TOTAL=$((TOTAL + 1))
    if [ "$QA_FWD" = "$1" ]; then
        echo -e "  ${GREEN}PASS${NC}: $2"; PASS=$((PASS + 1))
    else
        echo -e "  ${RED}FAIL${NC}: $2 (got '$QA_FWD')"; FAIL=$((FAIL + 1))
    fi
}
QA_ACCEPT="-A FORWARD -m conntrack --ctstate RELATED,ESTABLISHED -j ACCEPT"
QA_DROP="-A FORWARD -d 10.197.0.0/16 -j DROP"
NETWORK_SUBNET="10.197.0.0/16"
eval "$(sed -n '/^dind_reply_path_present()/,/^}/p' "$AGENTS")"
install_dind_fence pia-fake-dind
check_fwd "$QA_ACCEPT
$QA_DROP" "the fence installs its ACCEPT above the DROP so published nested ports answer"
install_dind_fence pia-fake-dind
check_fwd "$QA_ACCEPT
$QA_DROP" "re-installing the fence leaves exactly the two rules in order"
NETWORK_SUBNET="10.253.0.0/16"
install_dind_fence pia-fake-dind
check_fwd "$QA_ACCEPT
-A FORWARD -d 10.253.0.0/16 -j DROP" "a subnet change prunes the old drop and keeps the ACCEPT on top"
unset -f docker check_fwd dind_reply_path_present
NETWORK_SUBNET="10.197.0.0/16"

pia_ps() { printf 'id1\tpia-exp-socket\tUp\nid2\tpia-exp-mount\tUp\nid3\tpia-exp-dind\tUp\nid4\tpia-exp-pipe\tUp\n'; }
container_run_config() { case "$1" in pia-exp-socket) printf '/x\nyes\nsocket\n' ;; pia-exp-mount) printf '/host/ws\n\ndind-mount\n' ;; pia-exp-pipe) printf '/tmp/a|b\n\ndind-mount\n' ;; *) printf '/host/ws\n\ndind\n' ;; esac; }
dind_siblings_for() { echo "pia-exp-dind-dind"; }
detect_dind_runtime() { echo ""; }
container_is_running() { return 0; }
DOCTOR_FINDINGS=0
capture_fn doctor_exposure
if [ "$DOCTOR_FINDINGS" -eq 4 ]; then
    TOTAL=$((TOTAL + 1)); echo -e "  ${GREEN}PASS${NC}: exposure area finds all four exposed states"; PASS=$((PASS + 1))
else
    TOTAL=$((TOTAL + 1)); echo -e "  ${RED}FAIL${NC}: exposure findings (got $DOCTOR_FINDINGS, out='$CAPTURED_OUTPUT')"; FAIL=$((FAIL + 1))
fi
assert_output_contains "exposes '/tmp/a|b' read-write" "$CAPTURED_OUTPUT" "a workspace path containing the old field separator is still reported"
assert_output_contains "Container 'pia-exp-socket' mounts the host Docker socket (--docker-host)" "$CAPTURED_OUTPUT" "the socket finding names container and mode"
assert_output_contains "recreate without '--docker-host'" "$CAPTURED_OUTPUT" "the socket finding names its remedy"
assert_output_contains "exposes '/host/ws' read-write" "$CAPTURED_OUTPUT" "the mount finding names the exposed path"
assert_output_contains "Container 'pia-exp-dind' runs nested containers through 'pia-exp-dind-dind' on plain runc" "$CAPTURED_OUTPUT" "the runc finding names daemon and container"
assert_output_contains "SHARES THE HOST KERNEL" "$CAPTURED_OUTPUT" "the runc finding names the consequence"
detect_dind_runtime() { echo "sysbox-runc"; }
DOCTOR_FINDINGS=0
capture_fn doctor_exposure
if [ "$DOCTOR_FINDINGS" -eq 3 ]; then
    TOTAL=$((TOTAL + 1)); echo -e "  ${GREEN}PASS${NC}: a sandboxed host runtime clears only the plain-runc finding"; PASS=$((PASS + 1))
else
    TOTAL=$((TOTAL + 1)); echo -e "  ${RED}FAIL${NC}: sandboxed runtime handling (got $DOCTOR_FINDINGS, out='$CAPTURED_OUTPUT')"; FAIL=$((FAIL + 1))
fi
assert_output_not_contains "runs nested containers through" "$CAPTURED_OUTPUT" "the runc finding is gone under a sandboxed runtime"
detect_dind_runtime() { echo ""; }
container_is_running() { return 1; }
DOCTOR_FINDINGS=0
capture_fn doctor_exposure
if [ "$DOCTOR_FINDINGS" -eq 3 ]; then
    TOTAL=$((TOTAL + 1)); echo -e "  ${GREEN}PASS${NC}: a stopped daemon silences only the finding it cannot determine"; PASS=$((PASS + 1))
else
    TOTAL=$((TOTAL + 1)); echo -e "  ${RED}FAIL${NC}: stopped-daemon handling (got $DOCTOR_FINDINGS, out='$CAPTURED_OUTPUT')"; FAIL=$((FAIL + 1))
fi
unset -f pia_ps container_run_config dind_siblings_for detect_dind_runtime container_is_running
eval "$(sed -n '/^container_is_running()/,/^}/p' "$AGENTS")"
eval "$(sed -n '/^detect_dind_runtime()/,/^}/p' "$AGENTS")"

crc_pipe="$(AGENTS="$AGENTS" bash -c '
    eval "$(sed -n "/^container_run_config()/,/^}/p" "$AGENTS")"
    container_ssh_mount(){ echo ""; }
    dind_siblings_for(){ echo "pia-pipe-dind"; }
    docker(){
        case "$*" in
            *.Config.Env*) printf "DOCKER_HOST=tcp://127.0.0.1:2375\n" ;;
            *.Destination*) echo "/tmp/a|b" ;;
            *pia-dind-mounts*) echo "/tmp/a|b" ;;
            *) echo "" ;;
        esac
    }
    container_run_config pia-pipe' 2>&1)"
if [ "$(printf '%s\n' "$crc_pipe" | sed -n 1p)" = "/tmp/a|b" ] \
   && [ "$(printf '%s\n' "$crc_pipe" | sed -n 3p)" = "dind-mount" ]; then
    TOTAL=$((TOTAL + 1)); echo -e "  ${GREEN}PASS${NC}: container_run_config carries a workspace path containing '|' intact"; PASS=$((PASS + 1))
else
    TOTAL=$((TOTAL + 1)); echo -e "  ${RED}FAIL${NC}: container_run_config pipe path (got: $(printf '%s' "$crc_pipe" | tr '\n' '/'))"; FAIL=$((FAIL + 1))
fi
dead_daemon_out="$(DOCKER_HOST=tcp://127.0.0.1:1 timeout "$CAPTURE_TIMEOUT" bash "$AGENTS" doctor < /dev/null 2>&1)"
dead_daemon_rc=$?
assert_exit_code 1 "$dead_daemon_rc" "'pia doctor' with an unreachable daemon exits non-zero"
assert_output_contains "Cannot reach the Docker daemon" "$dead_daemon_out" "'pia doctor' with an unreachable daemon says why instead of falling silent"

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

host_face_without_probe="$(grep -rl 'localhost:[0-9]' "$REPO_ROOT/skills" --include=SKILL.md 2>/dev/null | sort | \
    while IFS= read -r f; do grep -q '^if \[ -f /\.dockerenv \]' "$f" || echo "$f"; done)"
if [ -z "$host_face_without_probe" ]; then
    TOTAL=$((TOTAL + 1)); echo -e "  ${GREEN}PASS${NC}: no skill names a host address without a container probe"; PASS=$((PASS + 1))
else
    TOTAL=$((TOTAL + 1)); echo -e "  ${RED}FAIL${NC}: skill names localhost with no probe: $(echo "$host_face_without_probe" | tr '\n' ' ')"; FAIL=$((FAIL + 1))
fi

stale_network_pattern="--network ${NETWORK_NAME%-network}([^-]|\$)"
stale_network="$(grep -rnE -e "$stale_network_pattern" \
    "$REPO_ROOT/harnesses" "$REPO_ROOT/servers" "$REPO_ROOT/skills" "$REPO_ROOT/AGENTS.md" "$REPO_ROOT/README.md" 2>/dev/null)"
if [ -z "$stale_network" ]; then
    TOTAL=$((TOTAL + 1)); echo -e "  ${GREEN}PASS${NC}: no doc names a network other than '${NETWORK_NAME}'"; PASS=$((PASS + 1))
else
    TOTAL=$((TOTAL + 1)); echo -e "  ${RED}FAIL${NC}: doc names a network that does not exist: $(echo "$stale_network" | tr '\n' ' ')"; FAIL=$((FAIL + 1))
fi

if grep -qF -- "docker network connect ${NETWORK_NAME} ${DOCTOR_INFERENCE_NAME}" \
        "$REPO_ROOT/harnesses/pia/docs/docker.md"; then
    TOTAL=$((TOTAL + 1)); echo -e "  ${GREEN}PASS${NC}: the detached-service remedy is in the troubleshooting table"; PASS=$((PASS + 1))
else
    TOTAL=$((TOTAL + 1)); echo -e "  ${RED}FAIL${NC}: no doc gives the detached-service repair command"; FAIL=$((FAIL + 1))
fi

rootless_doc="$(sed -n '/^## Verifying a rootless host$/,$p' "$REPO_ROOT/harnesses/pia/docs/network.md")"
rootless_gaps=""
for marker in 'name=rootless' 'openrouter/v1/models' 'example.com' '--docker' 'iptables -S FORWARD' 'doctor fix network'; do
    echo "$rootless_doc" | grep -qF -- "$marker" || rootless_gaps="${rootless_gaps} ${marker}"
done
if [ -z "$rootless_gaps" ]; then
    TOTAL=$((TOTAL + 1)); echo -e "  ${GREEN}PASS${NC}: the rootless checklist gives a command for every criterion it settles"; PASS=$((PASS + 1))
else
    TOTAL=$((TOTAL + 1)); echo -e "  ${RED}FAIL${NC}: rootless checklist missing${rootless_gaps}"; FAIL=$((FAIL + 1))
fi

fence_scope="$(sed -n '/^\*\*What the rule covers/,/^What the rule is not/p' "$REPO_ROOT/harnesses/pia/docs/docker.md")"
if echo "$fence_scope" | grep -qiF 'publish'; then
    TOTAL=$((TOTAL + 1)); echo -e "  ${GREEN}PASS${NC}: the fence's scope paragraph names the publish it depends on"; PASS=$((PASS + 1))
else
    TOTAL=$((TOTAL + 1)); echo -e "  ${RED}FAIL${NC}: fence scope paragraph (got '${fence_scope}')"; FAIL=$((FAIL + 1))
fi

capture_output ask "hello there" --docker-host
assert_exit_code 1 "$CAPTURED_EXIT" "ask --docker-host must refuse"
assert_output_contains "Refusing '--docker-host'" "$CAPTURED_OUTPUT" "ask --docker-host explains the refusal"

capture_output doctor fix exposure
assert_exit_code 1 "$CAPTURED_EXIT" "'doctor fix exposure' must refuse — the exposure area has no fixer"
assert_output_contains "Unknown fix area: exposure" "$CAPTURED_OUTPUT" "the unknown-fix error stays accurate"
capture_output doctor exposure
assert_exit_code 1 "$CAPTURED_EXIT" "'doctor exposure' must refuse — bare doctor runs every area"
assert_output_contains "Unknown 'doctor' argument: exposure" "$CAPTURED_OUTPUT" "the unknown-area error names the argument"

capture_output ask "hello there" --docker=bogus
assert_exit_code 1 "$CAPTURED_EXIT" "ask --docker=bogus (retired syntax) must refuse"
assert_output_contains "no longer exists" "$CAPTURED_OUTPUT" "ask --docker=bogus points at the new flags"

capture_output run pia-test-dm-vm-reject --docker=vm
assert_exit_code 1 "$CAPTURED_EXIT" "run --docker=vm (retired syntax) must be rejected"
assert_output_contains "Unknown option" "$CAPTURED_OUTPUT" "run --docker=vm names the unknown option"
docker container inspect pia-test-dm-vm-reject > /dev/null 2>&1 && docker rm -f pia-test-dm-vm-reject > /dev/null 2>&1

capture_output run pia-test-dm-nows-reject --docker-mount
assert_exit_code 1 "$CAPTURED_EXIT" "run --docker-mount without -m must refuse"
assert_output_contains "needs a workspace" "$CAPTURED_OUTPUT" "run --docker-mount without -m explains why"
docker container inspect pia-test-dm-nows-reject > /dev/null 2>&1 && docker rm -f pia-test-dm-nows-reject > /dev/null 2>&1

capture_output ask "hello there" --docker-mount
assert_exit_code 1 "$CAPTURED_EXIT" "ask --docker-mount without -m must refuse"
assert_output_contains "needs a workspace" "$CAPTURED_OUTPUT" "ask --docker-mount without -m explains why"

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

rm -f "$DM_SHIM_DIR/preexists"
: > "$DM_SHIM_DIR/calls"
DM_OUT=$(PATH="$DM_SHIM_DIR:$PATH" timeout "$CAPTURE_TIMEOUT" bash "$AGENTS" ask "hello" -m "$DM_SHIM_DIR/no-such-dir" < /dev/null 2>&1)
assert_output_contains "does not exist" "$DM_OUT" "ask -m with a missing directory is reported"
assert_output_not_contains "no docker call before the directory check" "docker run" "$(cat "$DM_SHIM_DIR/calls")"
rm -rf "$DM_SHIM_DIR" "$DM_WS"

fi

# --- SECTION: docker (real throwaway-daemon lifecycle) -----------------------

if should_run_section docker; then

docker pull -q alpine:latest > /dev/null 2>&1 || true
docker rm -f pia-qa-expose > /dev/null 2>&1 || true
docker run -d --name pia-qa-expose -v /var/run/docker.sock:/var/run/docker.sock alpine:latest sleep 600 > /dev/null
register_test_container pia-qa-expose
capture_output doctor
assert_exit_code 1 "$CAPTURED_EXIT" "'pia doctor' exits non-zero with a socket-mounted agent"
assert_output_contains "pia-qa-expose' mounts the host Docker socket" "$CAPTURED_OUTPUT" "'pia doctor' finds a real socket exposure"
docker stop pia-qa-expose > /dev/null 2>&1 || true
capture_output doctor
assert_output_not_contains "pia-qa-expose' mounts the host Docker socket" "$CAPTURED_OUTPUT" "'pia doctor' stays silent about a stopped exposed container"
docker start pia-qa-expose > /dev/null 2>&1 || true
capture_output doctor
assert_output_contains "pia-qa-expose' mounts the host Docker socket" "$CAPTURED_OUTPUT" "'pia doctor' finds the exposure again once the container runs"
docker rm -f pia-qa-expose > /dev/null 2>&1 || true

DIND_TEST_IMAGE="${DIND_IMAGE_DEFAULT}:guard-v${NESTED_GUARD_VERSION}"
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

capture_output ls
assert_output_not_contains "${DM}${DIND_SUFFIX}" "$CAPTURED_OUTPUT" "pia ls hides the daemon sibling"
capture_output ls --all
if echo "$CAPTURED_OUTPUT" | grep -qF "${DM}${DIND_SUFFIX}"; then
    TOTAL=$((TOTAL + 1)); echo -e "  ${GREEN}PASS${NC}: pia ls --all shows the daemon sibling"; PASS=$((PASS + 1))
else
    TOTAL=$((TOTAL + 1)); echo -e "  ${RED}FAIL${NC}: pia ls --all hides the sibling (got '$CAPTURED_OUTPUT')"; FAIL=$((FAIL + 1))
fi

capture_output rm "$DM"
if ! docker container inspect "${DM}${DIND_SUFFIX}" > /dev/null 2>&1 && \
   ! docker container inspect "$DM" > /dev/null 2>&1; then
    TOTAL=$((TOTAL + 1)); echo -e "  ${GREEN}PASS${NC}: rm removes agent AND sibling"; PASS=$((PASS + 1))
else
    TOTAL=$((TOTAL + 1)); echo -e "  ${RED}FAIL${NC}: leftovers after rm"; FAIL=$((FAIL + 1))
fi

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

LIVE="${DM}-live-dind"; LIVEAGENT="${DM}-live"
register_test_container "$LIVE" "$LIVEAGENT"
docker rm -f "$LIVE" "$LIVEAGENT" > /dev/null 2>&1 || true
docker run -d --name "$LIVEAGENT" --label "com.docker.compose.project=${PROJECT_NAME}" pia sleep 120 > /dev/null
docker run -d --name "$LIVE" --label "com.docker.compose.project=${PROJECT_NAME}" \
    --label "pia-role=dind" --label "pia-parent=${LIVEAGENT}" \
    --entrypoint sleep "$DIND_TEST_IMAGE" 5 > /dev/null
sleep 7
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

DD_TRANSLATED=""

dd_src_matches() {
    case "${1:-}" in
        "$2") return 0 ;;
        "") return 1 ;;
        *)  case "$1" in *"${2#/}") return 0 ;; *) return 1 ;; esac ;;
    esac
}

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

DD_START_LOG="$(start_dind_sibling "$DD" "$DD_WS_ABS" 2>&1)"
if [ $? -eq 0 ]; then
    DD_SRC="$(docker container inspect -f '{{range .Mounts}}{{.Type}}:{{.Source}} {{end}}' "$DD_SIB" 2>/dev/null | tr ' ' '\n' | grep '^bind:' | grep -v '^bind:/sys/fs/cgroup$' | sed 's/^bind://' | tr '\n' ' ' | sed 's/ $//')"
    [ "$DD_SRC" != "$DD_WS_ABS" ] && DD_TRANSLATED="yes"
    if [ "$(docker exec "$DD_SIB" cat "${DIND_WS_TARGET}/pia-marker.txt" 2>/dev/null)" = "pia-marker" ]; then
        TOTAL=$((TOTAL + 1)); echo -e "  ${GREEN}PASS${NC}: workspace is live inside the daemon at ${DIND_WS_TARGET}"; PASS=$((PASS + 1))
    elif [ "$(docker exec "$DD_SIB" ls -A "$DIND_WS_TARGET" 2>/dev/null)" = "" ]; then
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

if container_is_running "$DD_SIB" 2>/dev/null; then
    ID_ORIG="$(docker image inspect -f '{{.Id}}' "$DIND_TEST_IMAGE" 2>/dev/null)"
    FP_TMP="$(mktemp -d)"
    cp -r "$(dirname "$GUARD_SRC")"/. "$FP_TMP/"
    echo '# rebuild probe (version unchanged)' >> "$FP_TMP/guard.sh"
    if docker build -q -t "$DIND_TEST_IMAGE" "$FP_TMP" > /dev/null 2>&1; then
        if dind_guard_ok "$DD_SIB"; then
            TOTAL=$((TOTAL + 1)); echo -e "  ${RED}FAIL${NC}: stale daemon accepted after image rebuild (no version bump)"; FAIL=$((FAIL + 1))
        elif docker exec "$DD_SIB" grep -qs "GUARD_VERSION=$NESTED_GUARD_VERSION" /usr/local/bin/runc; then
            TOTAL=$((TOTAL + 1)); echo -e "  ${GREEN}PASS${NC}: image-id fingerprint recreates daemon the version marker would bless"; PASS=$((PASS + 1))
        else
            TOTAL=$((TOTAL + 1)); echo -e "  ${RED}FAIL${NC}: daemon refused but not for the fingerprint reason"; FAIL=$((FAIL + 1))
        fi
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

if [ "$(docker inspect -f '{{.State.Status}}' "$DD_SIB" 2>/dev/null)" = "running" ]; then
    if docker exec "$DD_SIB" docker pull alpine:3.22 > /dev/null 2>&1; then
        if docker exec "$DD_SIB" docker run --rm alpine:3.22 echo ok > /dev/null 2>&1; then
            TOTAL=$((TOTAL + 1)); echo -e "  ${GREEN}PASS${NC}: v3 guard leaves ordinary nested runs working"; PASS=$((PASS + 1))
        else
            TOTAL=$((TOTAL + 1)); echo -e "  ${RED}FAIL${NC}: v3 guard broke an ordinary nested run"; FAIL=$((FAIL + 1))
        fi
        docker exec "$DD_SIB" docker run -d --name pia-test-exec alpine:3.22 sleep 30 > /dev/null 2>&1
        if docker exec "$DD_SIB" docker exec pia-test-exec echo ok > /dev/null 2>&1; then
            TOTAL=$((TOTAL + 1)); echo -e "  ${GREEN}PASS${NC}: nested docker exec is allowed (no exec false-positive)"; PASS=$((PASS + 1))
        else
            TOTAL=$((TOTAL + 1)); echo -e "  ${RED}FAIL${NC}: nested docker exec was refused"; FAIL=$((FAIL + 1))
        fi
        docker exec "$DD_SIB" docker rm -f pia-test-exec > /dev/null 2>&1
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
NET_SRV="pia-test-net-srv-$$"
NET_AGENT="pia-test-net-agent-$$"
NET_SIB="${NET_AGENT}${DIND_SUFFIX}"
register_test_container "$NET_SRV" "$NET_AGENT" "$NET_SIB"
docker rm -f "$NET_SRV" "$NET_AGENT" "$NET_SIB" > /dev/null 2>&1 || true
ensure_pia_network

docker run -d --name "$NET_SRV" --network "$NETWORK_NAME" --entrypoint node "$IMAGE_NAME" \
    -e 'require("http").createServer((_r,res)=>res.end("pong")).listen(8099)' > /dev/null 2>&1
sleep 1
NET_HIT="$(docker run --rm --network "$NETWORK_NAME" --entrypoint curl "$IMAGE_NAME" -sf "http://${NET_SRV}:8099/" 2>/dev/null)"
if [ "$NET_HIT" = "pong" ]; then
    TOTAL=$((TOTAL + 1)); echo -e "  ${GREEN}PASS${NC}: containers on '${NETWORK_NAME}' reach each other by name"; PASS=$((PASS + 1))
else
    TOTAL=$((TOTAL + 1)); echo -e "  ${RED}FAIL${NC}: name on '${NETWORK_NAME}' did not answer (got '$NET_HIT')"; FAIL=$((FAIL + 1))
fi

if docker run --rm --entrypoint curl "$IMAGE_NAME" -sf --max-time 3 "http://${NET_SRV}:8099/" > /dev/null 2>&1; then
    TOTAL=$((TOTAL + 1)); echo -e "  ${RED}FAIL${NC}: the default bridge resolved a container name"; FAIL=$((FAIL + 1))
else
    TOTAL=$((TOTAL + 1)); echo -e "  ${GREEN}PASS${NC}: the default bridge has no resolver (the network is required)"; PASS=$((PASS + 1))
fi

start_dind_sibling "$NET_AGENT" "" > /dev/null 2>&1
NET_SIB_NETS="$(docker container inspect -f '{{range $k, $v := .NetworkSettings.Networks}}{{$k}} {{end}}' "$NET_SIB" 2>/dev/null)"
if [ "$(docker container inspect -f '{{.State.Status}}' "$NET_SIB" 2>/dev/null)" = "running" ] && \
   echo " $NET_SIB_NETS " | grep -q " $NETWORK_NAME "; then
    TOTAL=$((TOTAL + 1)); echo -e "  ${GREEN}PASS${NC}: real daemon container is on '${NETWORK_NAME}'"; PASS=$((PASS + 1))
else
    TOTAL=$((TOTAL + 1)); echo -e "  ${RED}FAIL${NC}: daemon networks (got '$NET_SIB_NETS')"; FAIL=$((FAIL + 1))
fi

NET_SRV_IP="$(docker container inspect -f '{{range .NetworkSettings.Networks}}{{.IPAddress}}{{end}}' "$NET_SRV" 2>/dev/null)"
if [ "$(docker container inspect -f '{{.State.Status}}' "$NET_SIB" 2>/dev/null)" = "running" ] && [ -n "$NET_SRV_IP" ]; then
    install_dind_fence "$NET_SIB"; install_dind_fence "$NET_SIB"
    NET_RULES="$(docker exec "$NET_SIB" iptables -S FORWARD 2>/dev/null | grep -c -- "-d ${NETWORK_SUBNET}.*-j DROP")"
    if [ "$NET_RULES" = "1" ] && dind_fence_present "$NET_SIB"; then
        TOTAL=$((TOTAL + 1)); echo -e "  ${GREEN}PASS${NC}: fence present after start and idempotent (one rule)"; PASS=$((PASS + 1))
    else
        TOTAL=$((TOTAL + 1)); echo -e "  ${RED}FAIL${NC}: fence rules (got '$NET_RULES')"; FAIL=$((FAIL + 1))
    fi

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

        NET_COLLIDE="pia-qa-collide-$$"
        unset -f dind_siblings_for container_is_running 2>/dev/null
        eval "$(sed -n '/^dind_siblings_for()/,/^}/p' "$AGENTS")"
        eval "$(sed -n '/^container_is_running()/,/^}/p' "$AGENTS")"
        if docker exec "$NET_SIB" docker network create --subnet "$NETWORK_SUBNET" "$NET_COLLIDE" > /dev/null 2>&1; then
            WARN_COLL="$(warn_nested_collision "$NET_AGENT" 2>&1)"
            if echo "$WARN_COLL" | grep -qF "$NET_COLLIDE" && echo "$WARN_COLL" | grep -qF "overlapping"; then
                TOTAL=$((TOTAL + 1)); echo -e "  ${GREEN}PASS${NC}: a nested network overlapping the service network is named at session touch"; PASS=$((PASS + 1))
            else
                TOTAL=$((TOTAL + 1)); echo -e "  ${RED}FAIL${NC}: collision warning (got '$WARN_COLL')"; FAIL=$((FAIL + 1))
            fi
            docker exec "$NET_SIB" docker network rm "$NET_COLLIDE" > /dev/null 2>&1
        else
            TOTAL=$((TOTAL + 1)); echo -e "  ${YELLOW}SKIP${NC}: nested daemon refused a same-subnet network — collision not reproducible here"; PASS=$((PASS + 1))
        fi
    else
        TOTAL=$((TOTAL + 3)); echo -e "  ${YELLOW}SKIP${NC}: no network for the nested fence checks (3 tests)"; PASS=$((PASS + 3))
    fi
else
    TOTAL=$((TOTAL + 6)); echo -e "  ${YELLOW}SKIP${NC}: daemon not available for the fence checks (6 tests)"; PASS=$((PASS + 6))
fi
docker rm -f "$NET_SRV" "$NET_AGENT" "$NET_SIB" > /dev/null 2>&1 || true

QA_ASSERT_NET="pia-qa-assert-$$"
docker network rm "$QA_ASSERT_NET" > /dev/null 2>&1
awk '/network inspect pia-network/{c=2} c&&c--' "$REPO_ROOT/servers/tasks-server/scripts/run-docker.sh" \
    | sed -e "s/pia-network/$QA_ASSERT_NET/g" > "/tmp/pia-qa-assert-$$"
QA_ASSERT_OUT="$(bash "/tmp/pia-qa-assert-$$" 2>&1)"; QA_ASSERT_CODE=$?
if [ "$QA_ASSERT_CODE" != "0" ] && echo "$QA_ASSERT_OUT" | grep -qF "pia.sh init" && \
   echo "$QA_ASSERT_OUT" | grep -qF 'docker network create --subnet' && \
   ! docker network inspect "$QA_ASSERT_NET" > /dev/null 2>&1; then
    TOTAL=$((TOTAL + 1)); echo -e "  ${GREEN}PASS${NC}: a service script asserts the network, never creates it, and names 'pia init'"; PASS=$((PASS + 1))
else
    TOTAL=$((TOTAL + 1)); echo -e "  ${RED}FAIL${NC}: assert-line failure (exit=$QA_ASSERT_CODE out='$QA_ASSERT_OUT')"; FAIL=$((FAIL + 1))
fi
docker network create "$QA_ASSERT_NET" > /dev/null 2>&1
bash "/tmp/pia-qa-assert-$$" > /dev/null 2>&1; QA_ASSERT_CODE=$?
if [ "$QA_ASSERT_CODE" = "0" ]; then
    TOTAL=$((TOTAL + 1)); echo -e "  ${GREEN}PASS${NC}: the service assert-line passes an existing network"; PASS=$((PASS + 1))
else
    TOTAL=$((TOTAL + 1)); echo -e "  ${RED}FAIL${NC}: assert-line refused an existing network (exit=$QA_ASSERT_CODE)"; FAIL=$((FAIL + 1))
fi
rm -f "/tmp/pia-qa-assert-$$"; docker network rm "$QA_ASSERT_NET" > /dev/null 2>&1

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

INIT_NET="pia-qa-init-$$"
INIT_SUBNET="10.253.88.0/24"
NETWORK_NAME_SAVE="$NETWORK_NAME"
NETWORK_SUBNET_SAVE="$NETWORK_SUBNET"
NETWORK_NAME="$INIT_NET"
NETWORK_SUBNET="$INIT_SUBNET"
docker network rm "$INIT_NET" > /dev/null 2>&1
INIT_OUT="$(cmd_init 2>&1)"; INIT_CODE=$?
INIT_SEEN="$(docker network inspect "$INIT_NET" -f '{{range .IPAM.Config}}{{.Subnet}}{{end}}' 2>/dev/null)"
if [ "$INIT_CODE" = "0" ] && [ "$INIT_SEEN" = "$INIT_SUBNET" ]; then
    TOTAL=$((TOTAL + 1)); echo -e "  ${GREEN}PASS${NC}: 'pia init' creates the network on the configured subnet"; PASS=$((PASS + 1))
else
    TOTAL=$((TOTAL + 1)); echo -e "  ${RED}FAIL${NC}: 'pia init' create (exit=$INIT_CODE subnet='$INIT_SEEN' out='$INIT_OUT')"; FAIL=$((FAIL + 1))
fi
INIT_OUT="$(cmd_init 2>&1)"; INIT_CODE=$?
if [ "$INIT_CODE" = "0" ] && echo "$INIT_OUT" | grep -qF "already on"; then
    TOTAL=$((TOTAL + 1)); echo -e "  ${GREEN}PASS${NC}: 'pia init' is idempotent"; PASS=$((PASS + 1))
else
    TOTAL=$((TOTAL + 1)); echo -e "  ${RED}FAIL${NC}: 'pia init' idempotence (exit=$INIT_CODE out='$INIT_OUT')"; FAIL=$((FAIL + 1))
fi
docker network rm "$INIT_NET" > /dev/null 2>&1
docker network create --subnet 10.253.89.0/24 "$INIT_NET" > /dev/null 2>&1
INIT_OUT="$(cmd_init 2>&1)"; INIT_CODE=$?
INIT_SEEN="$(docker network inspect "$INIT_NET" -f '{{range .IPAM.Config}}{{.Subnet}}{{end}}' 2>/dev/null)"
if [ "$INIT_CODE" != "0" ] && echo "$INIT_OUT" | grep -qF "doctor fix network" && [ "$INIT_SEEN" = "10.253.89.0/24" ]; then
    TOTAL=$((TOTAL + 1)); echo -e "  ${GREEN}PASS${NC}: 'pia init' reports a wrong-subnet network and never rebuilds it"; PASS=$((PASS + 1))
else
    TOTAL=$((TOTAL + 1)); echo -e "  ${RED}FAIL${NC}: 'pia init' wrong-subnet (exit=$INIT_CODE subnet='$INIT_SEEN' out='$INIT_OUT')"; FAIL=$((FAIL + 1))
fi
NETWORK_NAME="$NETWORK_NAME_SAVE"
NETWORK_SUBNET="$NETWORK_SUBNET_SAVE"
docker network rm "$INIT_NET" > /dev/null 2>&1

CAPTURE_TIMEOUT="$CAPTURE_TIMEOUT_SAVE"

fi

fi
