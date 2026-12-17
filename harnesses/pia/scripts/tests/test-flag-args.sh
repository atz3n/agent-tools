#!/bin/bash

if should_run_section "flags"; then
echo ""
echo -e "${YELLOW}=== SECTION: exec_flag_args (PIA_CONTAINER_FLAGS injection) ===${NC}"

eval "$(sed -n '/^exec_flag_args/,/^}/p' "$AGENTS")"
eval "$(sed -n '/^container_run_config/,/^}/p' "$AGENTS")"
eval "$(sed -n '/^container_ssh_mount/,/^}/p' "$AGENTS")"
eval "$(sed -n '/^dind_siblings_for/,/^}/p' "$AGENTS")"
eval "$(sed -n '/^dind_name_for/,/^}/p' "$AGENTS")"
eval "$(sed -n '/^container_exists/,/^}/p' "$AGENTS")"
DIND_SUFFIX="-dind"

FA_DIR="/tmp/pia-test-flagargs-$$"
rm -rf "$FA_DIR"; mkdir -p "$FA_DIR"

# One shim per scenario, driven by value files: mount source, ssh-mount
# source, container env, mount destinations, dind siblings, sibling labels,
# and an exists-fail marker for the bare container inspect.
FA_SHIM='#!/bin/bash
d="$(dirname "$0")"
if [ "$1" = "ps" ]; then
    cat "$d/siblings" 2>/dev/null; exit 0
fi
if [ "$1" = "container" ] && [ "$2" = "inspect" ] && [ "$3" = "-f" ]; then
    case "$4" in
        *ssh-agent*)      cat "$d/sshmount" 2>/dev/null; exit 0 ;;
        */workspace*)     cat "$d/mount" 2>/dev/null; exit 0 ;;
        *Config.Env*)     cat "$d/envf" 2>/dev/null; exit 0 ;;
        *Destination*)    cat "$d/dests" 2>/dev/null; exit 0 ;;
        *pia-dind-mounts*) cat "$d/dindmounts" 2>/dev/null; exit 0 ;;
        *pia-role*)       cat "$d/role" 2>/dev/null; exit 0 ;;
        *pia-parent*)     cat "$d/parent" 2>/dev/null; exit 0 ;;
    esac
fi
[ -f "$d/exists_fail" ] && exit 1
exit 0'

fa_setup() {
    local dir="$FA_DIR/$1"
    rm -rf "$dir"; mkdir -p "$dir"
    printf '%s\n' "$FA_SHIM" > "$dir/docker"
    chmod +x "$dir/docker"
    printf '%s' "$2" > "$dir/mount"
    printf '%s' "$3" > "$dir/sshmount"
    printf '%s' "$4" > "$dir/envf"
    printf '%s' "$5" > "$dir/dests"
    printf '%s' "$6" > "$dir/siblings"
    printf '%s' "$7" > "$dir/role"
    printf '%s' "$8" > "$dir/parent"
    printf '%s' "$9" > "$dir/dindmounts"
    [ -n "${10:-}" ] && : > "$dir/exists_fail"
    printf '%s\n' "$dir"
}

fa_run() {
    PATH="$1:$PATH" exec_flag_args pia-x
}

fa_check() {
    local description="$1" dir="$2" expected="$3"
    local out rc
    out="$(fa_run "$dir")"; rc=$?
    TOTAL=$((TOTAL + 1))
    if [ "$rc" -eq 0 ] && { [ -z "$expected" ] && [ -z "$out" ] || [ "$out" = "$(printf '%s\n' "-e" "PIA_CONTAINER_FLAGS=$expected")" ]; }; then
        PASS=$((PASS + 1))
        echo -e "  ${GREEN}PASS${NC}: $description"
    else
        FAIL=$((FAIL + 1))
        echo -e "  ${RED}FAIL${NC}: $description (rc=$rc, got '${out}')"
    fi
}

FA_ALL="$(fa_setup all "/host/ws" "/host/agent.sock" "PATH=/usr/bin" "/workspace
/tmp/ssh-agent.sock
/var/run/docker.sock" "" "" "" "")"
fa_check "canonical order mount,ssh,docker-host" "$FA_ALL" "mount,ssh,docker-host"

FA_DIND="$(fa_setup dind "" "" "DOCKER_HOST=tcp://127.0.0.1:2375" "" "" "" "" "" gone)"
fa_check "dind env without sibling yields docker" "$FA_DIND" "docker"

FA_DINDM="$(fa_setup dindmount "/host/ws" "" "DOCKER_HOST=tcp://127.0.0.1:2375" "/workspace" "pia-x-dind" "dind" "pia-x" "/workspace")"
fa_check "dind sibling with mounts label yields docker-mount" "$FA_DINDM" "mount,docker-mount"

FA_NONE="$(fa_setup none "" "" "PATH=/usr/bin" "" "" "" "" "")"
fa_check "no flags emits nothing, exit 0" "$FA_NONE" ""

FA_GONE_DIR="$FA_DIR/gone"
rm -rf "$FA_GONE_DIR"; mkdir -p "$FA_GONE_DIR"
printf '#!/bin/bash\nexit 1\n' > "$FA_GONE_DIR/docker"
chmod +x "$FA_GONE_DIR/docker"
fa_check "vanished container emits nothing, exit 0" "$FA_GONE_DIR" ""

FA_SESSION_SITES="$(grep -E '^[[:space:]]*(exec )?docker exec ' "$AGENTS" | grep -E '(^|[ "])pi( |$)|/bin/bash|bash -c')"
FA_UNPATCHED="$(printf '%s\n' "$FA_SESSION_SITES" | grep -v 'flag_args')"
if [ -n "$FA_SESSION_SITES" ] && [ -z "$FA_UNPATCHED" ]; then
    TOTAL=$((TOTAL + 1)); PASS=$((PASS + 1))
    echo -e "  ${GREEN}PASS${NC}: every session/shell docker exec site injects flag_args"
else
    TOTAL=$((TOTAL + 1)); FAIL=$((FAIL + 1))
    echo -e "  ${RED}FAIL${NC}: docker exec site(s) launch pi/bash without flag_args:${FA_UNPATCHED:- (none found at all)}"
fi

rm -rf "$FA_DIR"
fi
