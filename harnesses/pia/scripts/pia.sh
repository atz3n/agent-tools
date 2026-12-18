#!/bin/bash
set -euo pipefail


###################################################################################################
# CONFIGURATION
###################################################################################################

IMAGE_NAME="pia"
PREFIX="pia-"
KEEP_PREFIX="pia-keep-"
RANDOM_SUFFIX_LENGTH=8
PROJECT_NAME="pia"
MONITOR_CYCLE_SECONDS="1"
MONITOR_RAW_CHUNK="5"
DIND_SUFFIX="-dind"
DIND_IMAGE_DEFAULT="pia-dind"
DIND_WS_TARGET="/workspace"
NETWORK_NAME="pia-network"
NETWORK_SUBNET="${PIA_NETWORK_SUBNET:-10.197.0.0/16}"
ENV_SPECS=""
ENV_LABEL="pia.user-env"
ENV_LABEL_SEP=$'\x1f'
PORTFWD_SUFFIX="-fwd"
PORTFWD_LABEL="pia.forwards"
PORTFWD_LABEL_SEP=$'\x1f'
PORTFWD_MUX_PORT=38117
PORTFWD_SCRIPT="/usr/local/bin/pia-portfwd"


###################################################################################################
# HELPERS
###################################################################################################

generate_random_name() {
    local chars="abcdefghijklmnopqrstuvwxyz0123456789"
    local name="${PREFIX}"
    for i in $(seq 1 $RANDOM_SUFFIX_LENGTH); do
        name+="${chars:RANDOM%${#chars}:1}"
    done
    echo "$name"
}

log_info() {
    echo "[INFO] $*"
}

config_hash() {
    local input="${1}|${RANDOM}|$(date +%s%N 2>/dev/null || date +%s)"
    if command -v sha256sum > /dev/null 2>&1; then
        printf '%s' "$input" | sha256sum | cut -c1-40
    elif command -v shasum > /dev/null 2>&1; then
        printf '%s' "$input" | shasum -a 256 | cut -c1-40
    else
        printf '%s' "$input" | cksum | tr ' ' '-'
    fi
}

project_labels() {
    local name="$1"
    local service hash

    service="${name#${PREFIX}}"
    service="${service//[^a-zA-Z0-9._-]/-}"
    [ -n "$service" ] || service="instance"

    hash="$(config_hash "$name")"

    echo "--label"
    echo "com.docker.compose.project=${PROJECT_NAME}"
    echo "--label"
    echo "com.docker.compose.service=${service}"
    echo "--label"
    echo "com.docker.compose.oneoff=False"
    echo "--label"
    echo "com.docker.compose.config-hash=${hash}"
}

log_warn() {
    echo "[WARN] $*" >&2
}

log_error() {
    echo "[ERROR] $*" >&2
}

pia_ps_all() {
    local fmt='{{.ID}}\t{{.Names}}\t{{.Status}}\t{{.CreatedAt}}'
    {
        docker ps -a --filter "name=^${PREFIX}" --format "$fmt" "$@" 2>/dev/null
        docker ps -a --filter "label=com.docker.compose.project=${PROJECT_NAME}" --format "$fmt" "$@" 2>/dev/null
    } | awk -F'\t' '!seen[$1]++'
}

pia_ps() {
    local dind_names
    dind_names="$(docker ps -a --filter "label=pia-role=dind" --format '{{.Names}}' 2>/dev/null)
$(docker ps -a --filter "label=pia-role=portfwd" --format '{{.Names}}' 2>/dev/null)"
    pia_ps_all "$@" | PIA_DIND_NAMES="$dind_names" awk -F'\t' '
        BEGIN { n = split(ENVIRON["PIA_DIND_NAMES"], a, "\n"); for (i = 1; i <= n; i++) if (a[i] != "") skip[a[i]] = 1 }
        !skip[$2]
    '
}

pia_last_stopped() {
    local ids
    ids=$(pia_ps --filter "status=exited" | cut -f1)
    [ -n "$ids" ] || return 0

    docker inspect --format $'{{.State.FinishedAt}}\t{{.Name}}' $ids 2>/dev/null | awk -F'\t' '{
        ts = $1; sub(/Z$/, "", ts)
        name = $2; sub(/^\//, "", name)
        frac = ""
        if (ts ~ /\./) { frac = ts; sub(/^[^.]*\./, "", frac); sub(/\..*$/, "", ts) }
        # zero-pad the (variable-length) nanosecond fraction so a plain
        # string sort orders the timestamps correctly
        printf "%s\t%s\t%s\n", ts, substr(frac "000000000", 1, 9), name
    }' | sort -t$'\t' -k1,1 -k2,2 | tail -1 | cut -f3
}

log_cmd() {
    if [ "${DEBUG_FLAG:-}" = "yes" ]; then
        tput setaf 8
        printf '[DEBUG] %s\n' "$*"
        tput sgr0
    fi
}

usage() {
    cat <<EOF
Usage: $(basename "$0") <COMMAND> [ARGS]

Multi-instance Pi Agent Container Manager.

Commands:
  run [NAME] [OPTIONS]     Start a new agent container
  create [NAME] [OPTIONS]  Create a stopped agent container without starting it
  stop  [NAME]               Stop a named container
  remove [NAME]              Remove a named container
  rm    [NAME]               Alias for remove
  list  [OPTIONS]              List all agent containers (-a/--all also shows
                               the throwaway 'dind' daemons and the
                               port-forwarding sidecars)
  ls                           Alias for list
  clean                      Remove all stopped agent containers (except kept pia-keep-*)
  resume                     Start the most recently stopped agent container and continue its last pi session
                             (takes no NAME — use 'run <NAME>' to continue a specific container)
  rs                         Alias for resume
  restart [NAME] [OPTIONS]   Restart a named container, continuing its last pi session.
                             Unchanged (or omitted) flags → plain resume in place; changed
                             flags → re-create WITH the session carried over; --fresh → recreate
                             with a clean session. Options you do not pass keep the
                             container's current values.
  ask     [NAME] [PROMPT]    One-shot non-interactive pi prompt (pi --print); omit NAME if ephemeral
  exec    [NAME] [CMD]       Execute a command in a running container
  sh      [NAME]             Open an interactive bash shell in a running container (alias: shell)
                             (NAME may be omitted when exactly one container is running)
  dindlog [NAME]             Nested-container guard log of the agent's throwaway Docker
                             daemon — the refusal reasons behind opaque 'runc did not
                             terminate successfully' errors from nested docker runs
  monitor [NAME] [OPTIONS]   Live view of a running container: where its requests go
                             (TLS SNI / cleartext HTTP URLs) + CPU, memory, net I/O.
                             Charts on a terminal, one line per sample when piped
                             (terminal only, nothing is logged; Ctrl-C to stop)
  urls    [NAME] [OPTIONS]   Every destination (TLS SNI) and cleartext HTTP URL the
                             container has called since it was created, with counts
                             (read from the container's own request log)
  keep    [NAME] [SUFFIX]    Protect a container from 'pia clean' (rename to pia-keep-*)
  unkeep  [NAME]             Remove the keep protection (rename back to pia-*)
  rename  [NAME] [NEW]       Rename a container
  expose  [NAME] [HOSTPORT:]PORT
                            Forward the host loopback port HOSTPORT (default:
                            PORT) to the session's own localhost:PORT — a dev
                            server inside the session (or inside its --docker
                            daemon) becomes reachable at 127.0.0.1:HOSTPORT on
                            the host; the session must be running
  expose  ls [NAME]          List port forwards (all sessions, or NAME's)
  unexpose [NAME] ([HOSTPORT:]PORT | all)
                            Remove one forward (by host port) or all of a
                            session's forwards
  doctor                  Report what is wrong with the setup (network, host
                            exposure, ssh forwards, throwaway daemons, guard
                            policy, docker socket, sandboxed runtime, port
                            forwards) and exit
                            non-zero when anything is found; changes nothing
  doctor fix network      Rebuild the 'pia-network' network on the configured subnet,
                            moving its containers without stopping any of them
  doctor fix ssh|dind|guard
                            Repair the sessions the named area reports — every
                            repair states what it destroys; 'docker-socket',
                            'runtime' and 'ports' are report-only

If NAME is omitted, a random name is generated (pia-XXXXXXXX).

All containers are labelled with the project 'pia' (com.docker.compose.project=pia),
so Docker groups them together — like the tasks-server containers. The labels are
applied with plain 'docker create/run --label'; compose is never called and no
compose file is used.

Global options (any command):
  -d, --debug        Show debug output (docker commands)

Command options (run/create/restart):
  -m, --mount <dir>  Mount the specified directory into /workspace
  -e, --env <spec>   Set an environment variable in the container (repeatable).
                     NAME=VALUE sets it directly; NAME alone forwards the
                     host's value (like 'docker run -e NAME'). Survives
                     'pia restart' (unchanged specs resume, changed ones
                     recreate, omitted specs carry over).
  -s, --ssh          Forward the host SSH agent socket into the container at
                     /tmp/ssh-agent.sock. The mount is frozen to the socket the
                     host path pointed at when the container was created, so it
                     can outlive its agent: 'pia' checks an agent actually
                     answers it (at creation and before every session), and
                     'pia restart NAME --ssh' re-binds it when it does not
      --docker       Give the container a throwaway sibling Docker daemon
                     (sibling container 'NAME-dind', NO host mounts, host
                     socket never visible; the agent talks to it over the
                     shared network namespace at tcp://127.0.0.1:2375)
      --docker-mount Like --docker, but also mount the '-m' workspace into
                     the daemon at the same path, so nested bind mounts
                     (compose configs, live source) work. Requires -m. The
                     daemon — and every container it runs — can then read
                     and write that one directory as root; nothing else on
                     the host becomes visible.
      --docker-host  Mount the HOST Docker socket; this is
                     host-root-equivalent by design: a one-line warning
                     is shown on every such session and 'pia ask' refuses
                     the mode
  -h, --help         Display this help message

Command options (restart):
      --fresh        Force a recreate and start a FRESH pi session
                     (alias: --no-continue). Without it, 'restart' continues
                     the container's last pi session ('pi --continue') and
                     re-creates the container only when the given flags
                     actually differ from its current config, or when its
                     forwarded SSH agent socket went stale. The -e/--env
                     environment carries over on every recreate — --fresh
                     resets the pi session, not the environment.

Command options (monitor):
  -i, --interval <sec>  Seconds per resource sample (default: 1)
      --raw             Stream destinations continuously, no resource summary
      --chart           Draw the chart dashboard even when stdout is not a terminal
      --no-chart        One line per sample, even on a terminal

Command options (urls):
  -a, --all             Every logged request in order, no aggregation
  -h, --help            Display help message

Command options (ls):
  -a, --all             Also list the throwaway 'dind' daemon containers and
                        the port-forwarding sidecars (plumbing, hidden by
                        default)

Examples:
  $(basename "$0") run                  # Start with auto-generated name
  $(basename "$0") run my-project       # Start with custom name
  $(basename "$0") run -m /path/to/proj # Start with mount, auto name
  $(basename "$0") run proj -m . --ssh  # Start with name, mount, and SSH
  $(basename "$0") run mail -e THUNDERBIRD_PROXY_TOKEN # ... forwarding a host env var
  $(basename "$0") run proj --docker    # Start with a throwaway sibling Docker daemon
  $(basename "$0") run proj -m . --docker-mount # ... daemon sees /workspace (bind mounts work)
  $(basename "$0") run proj --docker-host # Host socket (host-root-equivalent!)
  $(basename "$0") create proj -m /path # Create stopped container for a later 'pia ask'
  $(basename "$0") --debug run proj     # Show debug output (global flag)
  $(basename "$0") list                   # List all containers
  $(basename "$0") ls                     # Alias for list
  $(basename "$0") stop my-project        # Stop named container
  $(basename "$0") remove my-project      # Remove named container
  $(basename "$0") rm my-project          # Alias for remove
  $(basename "$0") clean                  # Remove all stopped containers
  $(basename "$0") resume                 # Start the most recently stopped container, continue its last session
  $(basename "$0") rs                     # Alias for resume
  $(basename "$0") restart my-project -m . # Restart with a new mount, keeping the pi session
  $(basename "$0") restart my-project       # Flags unchanged — plain resume (pi --continue)
  $(basename "$0") restart my-project --fresh # Recreate with a clean pi session
  $(basename "$0") exec my-project ls /   # Run command in container
  $(basename "$0") sh my-project          # Open a bash shell in the container
  $(basename "$0") sh                     # Shell in the only running container
  $(basename "$0") monitor                 # Watch the only running container (3s cycles)
  $(basename "$0") monitor proj -i 10      # Watch 'proj' with 10s resource samples
  $(basename "$0") monitor proj --raw      # Just the destination lines, no summaries
  $(basename "$0") urls                    # What has the only running container called?
  $(basename "$0") urls proj --all         # Every logged request of 'proj', in order
  $(basename "$0") ask my-project List the open tasks   # One-shot pi prompt
  $(basename "$0") ask -m . What TODOs are in this repo? # ... on a folder (ephemeral)
  $(basename "$0") keep my-project         # Protect from 'pia clean' (→ pia-keep-my-project)
  $(basename "$0") keep zzz my-session     # Keep with explicit name (→ pia-keep-my-session)
  $(basename "$0") unkeep my-project       # Remove protection (→ pia-my-project)
  $(basename "$0") rename old-name new-name # Rename a container
  $(basename "$0") expose myproj 3000       # host 127.0.0.1:3000 -> the session's dev server on :3000
  $(basename "$0") expose myproj 8080:3000  # ... under a different host port
  $(basename "$0") expose ls                 # what is forwarded right now?
  $(basename "$0") unexpose myproj 3000      # release the host port again
EOF
}

extract_name_and_options() {
    local name=""
    local in_mount_value=0
    local in_env_value=0
    local help_requested=0
    local invalid_option=0
    local mount_dir=""
    local env_specs=""
    local ssh_flag=""
    local debug_flag=""
    local docker_mode=""
    local missing_value=0
    local fresh_flag=""

    for arg in "$@"; do
        if [ "$in_mount_value" -eq 1 ]; then
            mount_dir="$arg"
            in_mount_value=0
            continue
        fi

        if [ "$in_env_value" -eq 1 ]; then
            local env_key="${arg%%=*}"
            if [[ ! "$env_key" =~ ^[A-Za-z_][A-Za-z0-9_]*$ ]]; then
                log_error "Invalid environment variable name: '${arg}' (expected NAME or NAME=VALUE)."
                invalid_option=1
            else
                env_specs="${env_specs:+$env_specs$'\n'}$arg"
            fi
            in_env_value=0
            continue
        fi

        case "$arg" in
            -m|--mount)
                in_mount_value=1
                ;;
            -e|--env)
                in_env_value=1
                ;;
            -s|--ssh)
                ssh_flag="yes"
                ;;
            --docker)
                docker_mode="dind"
                ;;
            --docker-mount)
                docker_mode="dind-mount"
                ;;
            --docker-host)
                docker_mode="socket"
                ;;
            --fresh|--no-continue)
                fresh_flag="yes"
                ;;
            -h|--help)
                help_requested=1
                ;;
            -d|--debug)
                debug_flag="yes"
                ;;
            -*)
                if [[ "$arg" == --* ]] || [[ "$arg" =~ ^-[a-z]$ ]]; then
                    invalid_option=1
                elif [ -z "$name" ]; then
                    name="$arg"
                else
                    invalid_option=1
                fi
                ;;
            *)
                if [ -z "$name" ]; then
                    name="$arg"
                fi
                ;;
        esac
    done

    if [ "$in_mount_value" -eq 1 ]; then
        log_error "Option '--mount' requires a value."
        missing_value=1
    fi
    if [ "$in_env_value" -eq 1 ]; then
        log_error "Option '--env' requires a value (NAME or NAME=VALUE)."
        missing_value=1
    fi

    printf '%s\n' "${name}|${help_requested}|${invalid_option}|${mount_dir:-}|${ssh_flag:-}|${debug_flag:-}|${docker_mode:-}|${missing_value}|${fresh_flag:-}"
    if [ -n "$env_specs" ]; then
        printf '%s\n' "$env_specs"
    fi
}


run_bounded() {
    local secs="$1"
    shift

    local tmo=""
    if command -v timeout > /dev/null 2>&1; then
        tmo="timeout"
    elif command -v gtimeout > /dev/null 2>&1; then
        tmo="gtimeout"
    fi
    if [ -n "$tmo" ]; then
        "$tmo" "$secs" "$@"
        return $?
    fi

    "$@" &
    local pid=$! rc=0
    ( sleep "$secs" && kill "$pid" 2>/dev/null ) > /dev/null 2>&1 &
    local watchdog=$!
    wait "$pid" || rc=$?
    kill "$watchdog" 2>/dev/null || true
    wait "$watchdog" 2>/dev/null || true
    return $rc
}

ssh_agent_alive() {
    local sock="${1:-}"
    [ -n "$sock" ] && [ -S "$sock" ] || return 1
    command -v ssh-add > /dev/null 2>&1 || return 0

    local out rc=0
    out="$(run_bounded 2 env SSH_AUTH_SOCK="$sock" ssh-add -l 2>&1)" || rc=$?
    [ "$rc" -eq 0 ] && return 0
    if [ "$rc" -eq 1 ]; then
        case "$out" in
            *"Error connecting to agent"*|*"Could not open a connection"*|*"communication with agent failed"*|*"error fetching identities"*)
                return 1 ;;
        esac
        return 0
    fi
    return 1
}

container_ssh_mount() {
    local name="$1"
    local src=""
    src="$(docker container inspect -f '{{range .Mounts}}{{if eq .Destination "/tmp/ssh-agent.sock"}}{{.Source}}{{end}}{{end}}' "$name" 2>/dev/null)" || true
    printf '%s\n' "$src"
}

ssh_forward_alive() {
    local name="$1"
    container_is_running "$name" || return 0

    local out rc=0
    out="$(run_bounded 10 docker exec "$name" sh -c 'command -v ssh-add >/dev/null 2>&1 || echo pia-no-ssh-add; ssh-add -l 2>&1')" || rc=$?
    case "$out" in
        *pia-no-ssh-add*) return 0 ;;
    esac
    if [ "$rc" -le 1 ]; then
        case "$out" in
            *"Error connecting to agent"*|*"Could not open a connection"*|*"communication with agent failed"*|*"error fetching identities"*)
                return 1 ;;
        esac
        return 0
    fi
    return 1
}

ssh_needs_rebind() {
    local name="$1"
    local src
    src="$(container_ssh_mount "$name")"
    [ -n "$src" ] || return 1

    if ! ssh_agent_alive "$src"; then
        if [ -n "${SSH_AUTH_SOCK:-}" ] && ssh_agent_alive "${SSH_AUTH_SOCK}"; then
            return 0
        fi
        return 1
    fi

    if container_is_running "$name"; then
        ssh_forward_alive "$name" && return 1
        return 0
    fi
    return 1
}

warn_ssh_forward() {
    local name="$1"
    [ -n "$(container_ssh_mount "$name")" ] || return 0
    ssh_forward_alive "$name" && return 0
    log_warn "The ssh-agent forwarded to '${name}' is not answering — ssh and git-over-ssh will fail; re-bind: pia restart ${name} --ssh; run 'pia doctor' for details"
}

validate_mount_dir() {
    [ -z "${MOUNT_DIR:-}" ] && return 0
    if [ ! -d "$MOUNT_DIR" ]; then
        log_error "Mount directory '${MOUNT_DIR}' does not exist."
        return 1
    fi
}


pia_network_subnet() {
    docker network inspect "$NETWORK_NAME" \
        -f '{{range .IPAM.Config}}{{.Subnet}}{{end}}' 2>/dev/null | head -n 1 || true
}

pia_network_members() {
    docker network inspect "$NETWORK_NAME" \
        -f '{{range .Containers}}{{.Name}} {{end}}' 2>/dev/null || true
}

ensure_pia_network() {
    local out
    [ -n "$(pia_network_subnet)" ] && return 0
    if out="$(docker network create --subnet "$NETWORK_SUBNET" "$NETWORK_NAME" 2>&1)"; then
        return 0
    fi
    [ -n "$(pia_network_subnet)" ] && return 0
    log_error "Cannot create network '${NETWORK_NAME}': ${out}"
    return 1
}

pia_net_warned=""
check_pia_network() {
    local observed
    observed="$(pia_network_subnet)"
    if [ -z "$observed" ] || [ "$observed" = "$NETWORK_SUBNET" ]; then
        return 0
    fi
    if dind_mode_active; then
        log_error "Network '${NETWORK_NAME}' is on ${observed}; PIA_NETWORK_SUBNET expects ${NETWORK_SUBNET}."
        log_error "Nested containers would route around their fence. Attached: $(pia_network_members)"
        log_error "Repair it without stopping anything: $(basename "$0") doctor fix network"
        return 1
    fi
    if [ -z "$pia_net_warned" ]; then
        pia_net_warned="yes"
        log_warn "Network '${NETWORK_NAME}' is on ${observed}, not ${NETWORK_SUBNET} — names still resolve; see '$(basename "$0") doctor'."
    fi
    return 0
}

prepare_agent_network() {
    ensure_pia_network || return 1
    check_pia_network || return 1
    return 0
}

build_docker_args() {
    local name="$1"
    local spec

    echo "--name"
    echo "$name"

    local label
    while IFS= read -r label; do
        echo "$label"
    done < <(project_labels "$name")

    if [ -n "$SSH_FLAG" ]; then
        if [ -n "${SSH_AUTH_SOCK:-}" ] && [ -S "${SSH_AUTH_SOCK:-}" ]; then
            echo "-v"
            echo "${SSH_AUTH_SOCK}:/tmp/ssh-agent.sock"
            printf '%s\n' "-e"
            echo "SSH_AUTH_SOCK=/tmp/ssh-agent.sock"
            ssh_agent_alive "${SSH_AUTH_SOCK}" || {
                log_warn "No ssh-agent answers ${SSH_AUTH_SOCK} — the container gets a socket with nobody behind it."
                log_warn "Check the host: SSH_AUTH_SOCK=${SSH_AUTH_SOCK} ssh-add -l"
            }
        else
            log_warn "SSH_AUTH_SOCK is not set or socket not found — SSH agent is not available."
        fi
    fi

    if [ -n "$MOUNT_DIR" ]; then
        validate_mount_dir || exit 1
        echo "-v"
        echo "$(cd "${MOUNT_DIR}" && pwd):/workspace"
        echo "-w"
        echo "/workspace"
    fi

    case "${DOCKER_MODE:-}" in
        socket)
            local docker_socket="${DOCKER_SOCKET:-/var/run/docker.sock}"
            if [ -S "$docker_socket" ]; then
                echo "-v"
                echo "${docker_socket}:/var/run/docker.sock"
            else
                log_warn "Docker socket '${docker_socket}' not found — Docker is not available in the container."
            fi
            ;;
        dind|dind-mount)
            echo "--net"
            echo "container:${name}${DIND_SUFFIX}"
            printf '%s\n' "-e" "DOCKER_HOST=tcp://127.0.0.1:2375"
            ;;
    esac

    if ! dind_mode_active; then
        printf '%s\n' "--network" "$NETWORK_NAME"
    fi

    if [ -n "${ENV_SPECS:-}" ]; then
        while IFS= read -r spec; do
            [ -n "$spec" ] && printf '%s\n' "-e" "$spec"
        done <<< "$ENV_SPECS"
        printf '%s\n' "--label" \
            "${ENV_LABEL}=$(printf '%s' "$ENV_SPECS" | tr '\n' "$ENV_LABEL_SEP")"
    fi

    echo "$IMAGE_NAME"
}

container_exists() {
    docker container inspect "$1" > /dev/null 2>&1
}

container_is_running() {
    docker container inspect -f '{{.State.Running}}' "$1" 2>/dev/null | grep -q "true"
}

container_id() {
    docker container inspect -f '{{.Id}}' "$1" 2>/dev/null
}

add_keep() {
    local name="$1"
    if [[ "$name" == ${KEEP_PREFIX}* ]]; then
        echo "$name"
    else
        echo "${KEEP_PREFIX}${name#${PREFIX}}"
    fi
}

strip_keep() {
    local name="$1"
    if [[ "$name" == ${KEEP_PREFIX}* ]]; then
        echo "${PREFIX}${name#${KEEP_PREFIX}}"
    else
        echo "$name"
    fi
}

to_keep_name() {
    local target="$1"
    if [[ "$target" == ${KEEP_PREFIX}* ]]; then
        echo "$target"
        return
    fi
    echo "${KEEP_PREFIX}${target#${PREFIX}}"
}


wait_running() {
    local name="$1" i
    for i in 1 2 3 4 5 6 7 8 9 10; do
        container_is_running "$name" && return 0
        sleep 0.2
    done
    return 1
}

###################################################################################################
# DOCKER MODES (--docker / --docker-mount / --docker-host)
###################################################################################################

validate_docker_mode() {
    case "${1:-}" in
        ""|dind|dind-mount|socket) return 0 ;;
        *)
            log_error "INVALID_DOCKER_MODE: '${1}' — use one of --docker, --docker-mount or --docker-host."
            return 1 ;;
    esac
}

dind_mode_active() {
    case "${1:-${DOCKER_MODE:-}}" in
        dind|dind-mount) return 0 ;;
        *) return 1 ;;
    esac
}

docker_socket_banner() {
    log_warn "--docker-host session '${1}': THIS SESSION IS HOST-ROOT-EQUIVALENT — the agent controls the host Docker daemon; run 'pia doctor' for details"
}

dind_mount_banner() {
    log_warn "--docker-mount session '${1}': the throwaway daemon can read and WRITE '${2}' — nested containers reach it as root and leave root-owned files there; run 'pia doctor' for details"
}

resolve_dind_workspace() {
    if [ -z "${MOUNT_DIR:-}" ]; then
        log_error "--docker-mount needs a workspace: pass -m <dir>."
        return 1
    fi
    if [ ! -d "$MOUNT_DIR" ]; then
        log_error "Mount directory '${MOUNT_DIR}' does not exist."
        return 1
    fi
    (cd "$MOUNT_DIR" && pwd)
}

dind_name_for() {
    echo "${1}${DIND_SUFFIX}"
}

detect_dind_runtime() {
    local runtimes
    runtimes="$(docker info --format '{{range $k, $v := .Runtimes}}{{$k}} {{end}}' 2>/dev/null || true)"
    case " ${runtimes} " in
        *" sysbox-runc "*) echo "sysbox-runc" ;;
        *" runsc "*)       echo "runsc" ;;
        *)                 echo "" ;;
    esac
}

wait_dind_ready() {
    local dind="$1" i
    for i in $(seq 1 60); do
        container_is_running "$dind" || return 1
        if docker exec "$dind" docker version > /dev/null 2>&1; then
            return 0
        fi
        sleep 0.5
    done
    return 1
}

# ── nested-container guard ───────────────────────────────────────
pia_script_dir() {
    local self
    self="$(readlink -f -- "${BASH_SOURCE[0]:-$0}" 2>/dev/null)" || self="${BASH_SOURCE[0]:-$0}"
    dirname -- "$self"
}

dind_guard_file() {
    local cand
    if [ -n "${PIA_DIND_GUARD_FILE:-}" ] && [ -r "$PIA_DIND_GUARD_FILE" ]; then
        printf '%s\n' "$PIA_DIND_GUARD_FILE"
        return 0
    fi
    for cand in "$(pia_script_dir)/../docker/pia-dind/guard.sh" "$HOME/.pia/lib/pia-dind/guard.sh"; do
        if [ -r "$cand" ]; then
            printf '%s\n' "$cand"
            return 0
        fi
    done
    return 1
}

dind_guard_version() {
    local f
    f="$(dind_guard_file)" || return 1
    sed -n 's/^# pia-dind-guard GUARD_VERSION=\(.*\)/\1/p' "$f" | head -1
}

dind_image_ref() {
    if [ -n "${PIA_DIND_IMAGE:-}" ]; then
        printf '%s\n' "$PIA_DIND_IMAGE"
        return 0
    fi
    local v
    v="$(dind_guard_version)" || return 1
    [ -n "$v" ] || return 1
    printf '%s\n' "${DIND_IMAGE_DEFAULT}:guard-v$v"
}

ensure_dind_image() {
    local ref
    ref="$(dind_image_ref)" || {
        log_error "Cannot determine the guard policy version — is docker/pia-dind/guard.sh installed?"
        log_error "Reinstall the CLI: bash harnesses/pia/scripts/install-pia.sh"
        return 1
    }
    docker image inspect "$ref" > /dev/null 2>&1 && return 0
    if [ -n "${PIA_DIND_IMAGE:-}" ]; then
        log_info "Pulling daemon image '${ref}'..."
        if ! docker pull "$ref" > /dev/null 2>&1; then
            log_error "Failed to pull daemon image '${ref}' (override with PIA_DIND_IMAGE)."
            return 1
        fi
        return 0
    fi
    log_error "Daemon image '${ref}' not found locally."
    log_error "Build it (together with the agent image): bash harnesses/pia/scripts/build-docker.sh"
    return 1
}

dind_guard_ok() {
    local v
    v="$(dind_guard_version)" || return 1
    [ -n "$v" ] || return 1
    docker exec "$1" grep -qs "GUARD_VERSION=$v" /usr/local/bin/runc > /dev/null 2>&1 && \
        docker exec "$1" test -x /usr/bin/jq > /dev/null 2>&1 && \
        dind_daemon_image_current "$1"
}

dind_api_answering() {
    run_bounded 5 docker exec "$1" docker version > /dev/null 2>&1
}

dind_guard_current() {
    local v
    v="$(dind_guard_version)" || return 1
    [ -n "$v" ] || return 1
    run_bounded 5 docker exec "$1" grep -qs "GUARD_VERSION=$v" /usr/local/bin/runc > /dev/null 2>&1 && \
        run_bounded 5 docker exec "$1" test -x /usr/bin/jq > /dev/null 2>&1 && \
        dind_daemon_image_current "$1"
}

dind_daemon_image_current() {
    [ -n "${PIA_DIND_IMAGE:-}" ] && return 0
    local want have
    want="$(docker image inspect -f '{{.Id}}' "$(dind_image_ref)" 2>/dev/null)" || return 1
    have="$(docker container inspect -f '{{.Image}}' "$1" 2>/dev/null)" || return 1
    [ -n "$want" ] && [ "$want" = "$have" ]
}

harden_dind_toolchain() {
    docker exec "$1" sh -c '
        for d in /proc/[0-9]*; do
            e=$(readlink "$d/exe" 2>/dev/null) || continue
            case "$e" in *dockerd*|*containerd*|*docker-proxy*) ;; *) continue ;; esac
            [ -f "$e" ] || continue
            chattr +i "$e" 2>/dev/null || true
        done
        for t in dockerd containerd containerd-shim-runc-v2 docker-init docker-proxy docker docker-entrypoint.sh; do
            [ -e "/usr/local/bin/$t" ] && chattr +i "/usr/local/bin/$t" 2>/dev/null || true
        done
    ' > /dev/null 2>&1 || true
}

dind_create_args() {
    local dind="$1" agent="$2" workspace="$3" runtime="$4"
    local label

    echo "--name"
    echo "$dind"
    while IFS= read -r label; do echo "$label"; done < <(project_labels "$dind")
    echo "--label"; echo "pia-role=dind"
    echo "--label"; echo "pia-parent=${agent}"
    echo "--label"; echo "pia-dind-mounts=${workspace}"

    if [ -n "$runtime" ]; then
        echo "--runtime"; echo "$runtime"
    else
        echo "--privileged"
    fi

    if [ -n "$workspace" ]; then
        echo "-v"
        echo "${workspace}:${DIND_WS_TARGET}:rprivate"
    fi

    printf '%s\n' "--network" "$NETWORK_NAME"

    printf '%s\n' "-e"
    echo "DOCKER_TLS_CERTDIR="
    printf '%s\n' "-e"
    echo "PIA_GUARD_WS=${workspace:+$DIND_WS_TARGET}"
    echo "$(dind_image_ref)"
    echo "dockerd"
    echo "--host=unix:///var/run/docker.sock"
    echo "--host=tcp://127.0.0.1:2375"
    echo "--tls=false"
}

dind_fence_present() {
    docker exec "$1" iptables -C FORWARD -d "$NETWORK_SUBNET" -j DROP > /dev/null 2>&1
}

install_dind_fence() {
    local dind="$1" dest
    dind_fence_present "$dind" ||
        docker exec "$dind" iptables -I FORWARD -d "$NETWORK_SUBNET" -j DROP > /dev/null 2>&1
    for dest in $(docker exec "$dind" iptables -S FORWARD 2>/dev/null | awk '$1=="-A" && $2=="FORWARD" && $3=="-d" && $5=="-j" && $6=="DROP"{print $4}'); do
        [ "$dest" = "$NETWORK_SUBNET" ] ||
            docker exec "$dind" iptables -D FORWARD -d "$dest" -j DROP > /dev/null 2>&1
    done
    dind_fence_present "$dind"
}

apply_dind_fence() {
    local dind="$1" runtime
    install_dind_fence "$dind" && return 0
    runtime="$(detect_dind_runtime)"
    if [ -n "$runtime" ]; then
        log_warn "Nested-container fence not installed on '${dind}' — the ${runtime} runtime is the boundary there."
        return 0
    fi
    log_error "Cannot install the nested-container fence on '${dind}' (iptables refused)."
    log_error "Containers built inside that daemon can reach every service on '${NETWORK_NAME}'."
    return 1
}

start_dind_sibling() {
    local name="$1"
    local workspace="${2:-}"
    local dind image runtime existing_ws
    dind="$(dind_name_for "$name")"
    if ! image="$(dind_image_ref)"; then
        log_error "Cannot determine the daemon image — guard policy version unavailable."
        log_error "Reinstall the CLI: bash harnesses/pia/scripts/install-pia.sh"
        return 1
    fi

    if container_exists "$dind"; then
        if [ "$(docker container inspect -f '{{ index .Config.Labels "pia-role" }}' "$dind" 2>/dev/null)" != "dind" ]; then
            log_error "Container '${dind}' exists but is not a pia daemon sibling — refusing to touch it."
            return 1
        fi
        existing_ws="$(docker container inspect -f '{{ index .Config.Labels "pia-dind-mounts" }}' "$dind" 2>/dev/null)"
        if [ "$existing_ws" != "$workspace" ]; then
            log_info "Daemon '${dind}' has a different workspace ('${existing_ws:-none}'); recreating it."
            log_cmd "docker rm -f -v ${dind}"
            docker rm -f -v "$dind" > /dev/null 2>&1 || true
        else
            if ! container_is_running "$dind"; then
                log_cmd "docker start ${dind}"
                if ! docker start "$dind" > /dev/null 2>&1; then
                    log_error "Failed to start daemon container '${dind}'."
                    return 1
                fi
            fi
            if wait_dind_ready "$dind"; then
                if dind_guard_ok "$dind"; then
                    apply_dind_fence "$dind" || return 1
                    return 0
                fi
                log_info "Daemon '${dind}' is not the current guarded daemon — recreating it."
                log_cmd "docker rm -f -v ${dind}"
                docker rm -f -v "$dind" > /dev/null 2>&1 || true
            else
                log_error "Daemon '${dind}' is running but its API never answered — see 'docker logs ${dind}'."
                return 1
            fi
        fi
    fi

    if ! ensure_dind_image; then
        return 1
    fi

    runtime="$(detect_dind_runtime)"
    if [ -n "$runtime" ]; then
        log_info "Throwaway daemon '${dind}' using runtime '${runtime}'."
    else
        log_warn "No sandboxed runtime found — the throwaway daemon runs PRIVILEGED on plain runc and SHARES THE HOST KERNEL; run 'pia doctor' for details"
    fi

    local args=()
    local a
    while IFS= read -r a; do args+=("$a"); done < <(dind_create_args "$dind" "$name" "$workspace" "$runtime")

    log_cmd "docker run -d ${args[*]}"
    if ! docker run -d "${args[@]}" > /dev/null; then
        log_error "Failed to create daemon container '${dind}'."
        return 1
    fi

    if ! wait_dind_ready "$dind"; then
        log_error "Daemon '${dind}' did not become ready — see 'docker logs ${dind}'."
        docker stop "$dind" > /dev/null 2>&1 || true
        docker rm "$dind" > /dev/null 2>&1 || true
        return 1
    fi
    harden_dind_toolchain "$dind"
    if ! dind_guard_ok "$dind"; then
        log_error "Daemon '${dind}' does not carry guard v$(dind_guard_version) — refusing to use it."
        log_error "Image '${image}' is not a built pia-dind image (PIA_DIND_IMAGE override?)."
        docker stop "$dind" > /dev/null 2>&1 || true
        docker rm "$dind" > /dev/null 2>&1 || true
        return 1
    fi
    if ! apply_dind_fence "$dind"; then
        docker stop "$dind" > /dev/null 2>&1 || true
        docker rm "$dind" > /dev/null 2>&1 || true
        return 1
    fi
    return 0
}

validate_docker_request() {
    validate_docker_mode "${DOCKER_MODE:-}" || return 1
    DIND_WS=""
    if [ "${DOCKER_MODE:-}" = "dind-mount" ]; then
        DIND_WS="$(resolve_dind_workspace)" || return 1
    fi
    return 0
}

prepare_dind_daemon() {
    local name="$1"
    if [ "${DOCKER_MODE:-}" = "socket" ]; then
        docker_socket_banner "$name"
        return 0
    fi
    if [ "${DOCKER_MODE:-}" = "dind-mount" ]; then
        dind_mount_banner "$name" "$DIND_WS"
    fi
    if dind_mode_active; then
        start_dind_sibling "$name" "$DIND_WS" || return 1
    fi
    return 0
}

dind_siblings_for() {
    local name="$1"
    local cand role parent
    for cand in "$(dind_name_for "$name")" \
                "$(docker ps -a --filter "label=pia-parent=${name}" --format '{{.Names}}' 2>/dev/null)"; do
        [ -n "$cand" ] || continue
        container_exists "$cand" || continue
        role="$(docker container inspect -f '{{ index .Config.Labels "pia-role" }}' "$cand" 2>/dev/null || true)"
        [ "$role" = "dind" ] || continue
        parent="$(docker container inspect -f '{{ index .Config.Labels "pia-parent" }}' "$cand" 2>/dev/null || true)"
        if [ "$parent" = "$name" ] || [ "$cand" = "$(dind_name_for "$name")" ]; then
            echo "$cand"
        fi
    done | sort -u
}

stop_dind_siblings() {
    local s
    for s in $(dind_siblings_for "$1"); do
        log_cmd "docker stop ${s}"
        docker stop "$s" > /dev/null 2>&1 || true
    done
}

remove_dind_siblings() {
    local s
    for s in $(dind_siblings_for "$1"); do
        log_cmd "docker rm -f -v ${s}"
        docker rm -f -v "$s" > /dev/null 2>&1 || true
    done
}

ensure_dind_siblings_started() {
    local name="$1" s ready
    for s in $(dind_siblings_for "$name"); do
        ready=""
        if ! container_is_running "$s"; then
            log_info "Starting daemon container '${s}'..."
            log_cmd "docker start ${s}"
            docker start "$s" > /dev/null 2>&1 || { log_warn "Failed to start daemon '${s}'."; continue; }
        fi
        wait_dind_ready "$s" && ready="yes"
        if [ -n "$ready" ] && ! dind_guard_ok "$s"; then
            local ws
            ws="$(docker container inspect -f '{{ index .Config.Labels "pia-dind-mounts" }}' "$s" 2>/dev/null)"
            log_warn "Daemon '${s}' lacks the current guard policy — recreating it (images in it are lost)."
            docker rm -f -v "$s" > /dev/null 2>&1 || true
            start_dind_sibling "$name" "$ws" || return 1
            continue
        fi
        [ -n "$ready" ] || log_warn "Daemon '${s}' is running but its API is not answering."
        if [ -n "$ready" ] && dind_guard_ok "$s"; then
            apply_dind_fence "$s" || return 1
        fi
    done
    if [ -z "$(dind_siblings_for "$name")" ] && \
       docker container inspect -f '{{range .Config.Env}}{{println .}}{{end}}' "$name" 2>/dev/null | \
       grep -q '^DOCKER_HOST=tcp://127\.0\.0\.1:2375$'; then
        log_warn "Container '${name}' expects a throwaway daemon but has none — docker calls will fail."
        log_warn "Recreate it with 'pia restart ${name} --docker' (or --docker-mount with a workspace)."
    fi
}

warn_dind_dead() {
    local name="$1" dind why
    dind="$(dind_name_for "$name")"
    container_exists "$dind" || return 0
    container_is_running "$dind" && return 0
    container_is_running "$name" || return 0
    why="the daemon was stopped or crashed"
    if docker cp "${dind}:/var/log/pia-dind-guard.log" - 2>/dev/null | tar -xO 2>/dev/null | \
        grep -q "killing dockerd"; then
        why="the guard kill switch fired on a daemon-side mount refusal — BY DESIGN"
    fi
    log_warn "Daemon '${dind}' is stopped while the agent runs: nested docker AND the agent's network are dead (${why}) — investigate: pia dindlog ${name#pia-}; recover: docker start ${dind} && docker restart ${name}; run 'pia doctor' for details"
}

###################################################################################################
# PORT FORWARDING
###################################################################################################

portfwd_name_for() {
    echo "${1}${PORTFWD_SUFFIX}"
}

# "PORT" or "HOSTPORT:PORT" -> "HOSTPORT:PORT"; invalid specs return non-zero.
portfwd_spec_parse() {
    local spec="$1" host target
    case "$spec" in
        "") return 1 ;;
        *:*)
            host="${spec%%:*}"; target="${spec#*:}"
            case "$target" in *:*) return 1 ;; esac
            ;;
        *) host="$spec"; target="$spec" ;;
    esac
    case "$host" in ""|*[!0-9]*) return 1 ;; esac
    case "$target" in ""|*[!0-9]*) return 1 ;; esac
    [ "$host" -ge 1 ] && [ "$host" -le 65535 ] || return 1
    [ "$target" -ge 1 ] && [ "$target" -le 65535 ] || return 1
    echo "$host:$target"
}

portfwd_encode() {
    local out="" line
    while IFS= read -r line; do
        [ -n "$line" ] || continue
        out="${out:+${out}${PORTFWD_LABEL_SEP}}${line}"
    done
    printf '%s' "$out"
}

portfwd_decode() {
    [ -n "${1:-}" ] || return 0
    printf '%s\n' "$1" | tr "$PORTFWD_LABEL_SEP" '\n'
}

portfwd_siblings_for() {
    local name="$1" cand role
    for cand in "$(portfwd_name_for "$name")" \
                "$(docker ps -a --filter "label=pia-role=portfwd" --filter "label=pia-parent=${name}" --format '{{.Names}}' 2>/dev/null)"; do
        [ -n "$cand" ] || continue
        container_exists "$cand" || continue
        role="$(docker container inspect -f '{{ index .Config.Labels "pia-role" }}' "$cand" 2>/dev/null || true)"
        [ "$role" = "portfwd" ] || continue
        echo "$cand"
    done | sort -u
}

# The container whose network namespace holds the session's localhost: the agent
# itself, or its dind sibling when the agent shares the daemon's namespace. The
# sidecar dials this name; the multiplexer is exec'd into the AGENT regardless,
# because a shared namespace is reachable from either container's processes and
# only the pia image is guaranteed to carry python3.
portfwd_upstream_for() {
    local name="$1" mode dind
    { IFS= read -r _; IFS= read -r _; IFS= read -r mode; } < <(container_run_config "$name")
    case "$mode" in
        dind|dind-mount)
            dind="$(dind_siblings_for "$name" | head -1)"
            echo "${dind:-$(dind_name_for "$name")}"
            ;;
        *) echo "$name" ;;
    esac
}

portfwd_list_get() {
    local sidecar value
    sidecar="$(portfwd_siblings_for "$1" | head -1)"
    [ -n "$sidecar" ] || return 0
    value="$(docker container inspect -f "{{ index .Config.Labels \"${PORTFWD_LABEL}\" }}" "$sidecar" 2>/dev/null)" || true
    [ -n "$value" ] && [ "$value" != "<no value>" ] || return 0
    portfwd_decode "$value"
}

# Args for the sidecar's docker run, one per line: every publish bound to
# loopback, the forward list stamped as the label callers read back.
portfwd_sidecar_args() {
    local agent="$1" upstream="$2"
    shift 2
    local image sidecar encoded pair label
    image="$(docker container inspect -f '{{.Image}}' "$agent" 2>/dev/null)" || return 1
    [ -n "$image" ] || return 1
    sidecar="$(portfwd_name_for "$agent")"

    echo "--name"; echo "$sidecar"
    while IFS= read -r label; do echo "$label"; done < <(project_labels "$sidecar")
    echo "--label"; echo "pia-role=portfwd"
    echo "--label"; echo "pia-parent=${agent}"
    encoded="$(printf '%s\n' "$@" | portfwd_encode)"
    echo "--label"; echo "${PORTFWD_LABEL}=${encoded}"
    for pair in "$@"; do
        echo "-p"; echo "127.0.0.1:${pair%%:*}:${pair%%:*}"
    done
    printf '%s\n' "--network" "$NETWORK_NAME"
    echo "--entrypoint"; echo "python3"
    echo "$image"
    echo "$PORTFWD_SCRIPT"
    echo "sidecar"
    echo "$upstream"
    echo "$PORTFWD_MUX_PORT"
    for pair in "$@"; do echo "$pair"; done
}

portfwd_mux_alive() {
    run_bounded 5 docker exec "$1" python3 -c "
import socket
s = socket.create_connection(('127.0.0.1', ${PORTFWD_MUX_PORT}), 2)
s.sendall(b'PING\n')
assert s.recv(8) == b'PONG\n'
s.close()
" > /dev/null 2>&1
}

portfwd_mux_ensure() {
    local upstream="$1"
    portfwd_mux_alive "$upstream" && return 0
    log_cmd "docker exec -d ${upstream} python3 ${PORTFWD_SCRIPT} multiplex ${PORTFWD_MUX_PORT}"
    docker exec -d "$upstream" python3 "$PORTFWD_SCRIPT" multiplex "$PORTFWD_MUX_PORT" > /dev/null 2>&1 || true
    portfwd_mux_alive "$upstream"
}

# The sidecar must outlive its first breath: a missing script or a bad
# argument exits 2 within milliseconds, and 'expose' must not call that up.
portfwd_sidecar_settles() {
    local i
    for i in 1 2 3 4 5 6 7 8 9 10; do
        container_is_running "$1" || return 1
        sleep 0.2
    done
    container_is_running "$1"
}

# Recreate the session's sidecar with exactly the given HOST:PORT pairs (none =
# remove it). A failed publish is rolled back to the previous sidecar so the
# session never ends up with less than it had.
portfwd_rebuild() {
    local agent="$1"; shift
    local old_list sidecar upstream rollback_file
    old_list="$(portfwd_list_get "$agent")"
    upstream="$(portfwd_upstream_for "$agent")"
    sidecar="$(portfwd_name_for "$agent")"

    rollback_file="$(mktemp)"
    if [ -n "$old_list" ]; then
        portfwd_sidecar_args "$agent" "$upstream" $old_list > "$rollback_file" || true
    fi

    log_cmd "docker rm -f ${sidecar}"
    docker rm -f "$sidecar" > /dev/null 2>&1 || true

    if [ "$#" -eq 0 ]; then
        rm -f "$rollback_file"
        return 0
    fi

    local args=() a
    while IFS= read -r a; do args+=("$a"); done < <(portfwd_sidecar_args "$agent" "$upstream" "$@")
    log_cmd "docker run -d ${args[*]}"
    if ! docker run -d "${args[@]}" > /dev/null 2>&1 || ! portfwd_sidecar_settles "$sidecar"; then
        docker rm -f "$sidecar" > /dev/null 2>&1 || true
        if [ -s "$rollback_file" ]; then
            local old_args=()
            while IFS= read -r a; do old_args+=("$a"); done < "$rollback_file"
            docker run -d "${old_args[@]}" > /dev/null 2>&1 ||
                log_error "Rollback of forwarder '${sidecar}' failed — recreate it with 'pia expose'."
        fi
        rm -f "$rollback_file"
        return 1
    fi
    rm -f "$rollback_file"
    return 0
}

remove_portfwd_siblings() {
    local s
    for s in $(portfwd_siblings_for "$1"); do
        log_cmd "docker rm -f -v ${s}"
        docker rm -f -v "$s" > /dev/null 2>&1 || true
    done
}

portfwd_follow_rename() {
    local old="$1" new="$2" list
    list="$(portfwd_list_get "$old")"
    [ -n "$list" ] || return 0
    remove_portfwd_siblings "$old"
    if ! portfwd_rebuild "$new" $list; then
        log_warn "Forwards of '${old}' could not be re-created under '${new}' — re-run 'pia expose ${new#pia-} <port>'."
    fi
}

# Bring-up hook: sessions start, forwards come back. Never fails the session.
ensure_forwards_established() {
    local name="$1" list sidecar
    list="$(portfwd_list_get "$name")"
    [ -n "$list" ] || return 0
    sidecar="$(portfwd_name_for "$name")"
    if ! container_is_running "$sidecar"; then
        log_info "Restoring port forwards for '${name}'..."
        portfwd_rebuild "$name" $list || \
            log_warn "Forwarder for '${name}' could not be restored — re-run 'pia expose ${name#pia-} <port>'."
    fi
    portfwd_mux_ensure "$name" || \
        log_warn "Forwarder endpoint in '${name}' is not answering — forwarded ports refuse; rebuild the image and restart the session if this persists."
    return 0
}

# Some engines publish a port that a foreign process already listens on and
# silently keep the old bind — the forward would look alive and never serve.
# A host-side bind probe catches that before the engine is touched; without
# python3 the probe is skipped and the engine's own conflict check still
# guards engine-allocated ports.
portfwd_host_port_free() {
    command -v python3 > /dev/null 2>&1 || return 0
    python3 -c "import socket,sys; s=socket.socket(); s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1); s.bind(('127.0.0.1', $1))" > /dev/null 2>&1
}

portfwd_ls() {
    local only="${1:-}" sidecar agent state agent_state value pair found=""
    if [ -n "$only" ]; then
        only="$(ensure_prefix "$only")"
        container_exists "$only" || { log_error "Container '${only}' does not exist."; return 1; }
    fi
    while IFS= read -r sidecar; do
        [ -n "$sidecar" ] || continue
        agent="$(docker container inspect -f '{{ index .Config.Labels "pia-parent" }}' "$sidecar" 2>/dev/null)"
        [ -n "$only" ] && [ "$agent" != "$only" ] && continue
        value="$(docker container inspect -f "{{ index .Config.Labels \"${PORTFWD_LABEL}\" }}" "$sidecar" 2>/dev/null)" || true
        [ -n "$value" ] && [ "$value" != "<no value>" ] || continue
        found="yes"
        state="$(docker container inspect -f '{{.State.Status}}' "$sidecar" 2>/dev/null)"
        agent_state="missing"
        if container_exists "$agent"; then
            if container_is_running "$agent"; then agent_state="running"; else agent_state="stopped"; fi
        fi
        while IFS= read -r pair; do
            [ -n "$pair" ] || continue
            printf '%-30s 127.0.0.1:%-6s -> localhost:%-6s forwarder:%-8s agent:%s\n' \
                "$agent" "${pair%%:*}" "${pair#*:}" "$state" "$agent_state"
        done < <(portfwd_decode "$value")
    done < <(docker ps -a --filter "label=pia-role=portfwd" --format '{{.Names}}' | sort)
    return 0
}

cmd_expose() {
    local name="" spec="" listing=""

    while [[ $# -gt 0 ]]; do
        case "$1" in
            -h|--help)
                echo "Usage: $(basename "$0") expose [NAME] [HOSTPORT:]PORT"
                echo "       $(basename "$0") expose ls [NAME]"
                echo ""
                echo "Forwards a host loopback port to the session's own localhost:PORT —"
                echo "a dev server started inside the session (or inside its --docker"
                echo "daemon) becomes reachable at 127.0.0.1:HOSTPORT on the host."
                echo "HOSTPORT defaults to PORT. The session must be running."
                echo "'expose ls' lists forwards (all sessions, or just NAME's)."
                echo "Remove forwards with 'pia unexpose'."
                exit 0 ;;
            ls)
                listing="yes"; shift ;;
            *)
                if [ -z "$name" ]; then
                    name="$1"
                elif [ -z "$spec" ]; then
                    spec="$1"
                fi
                shift ;;
        esac
    done

    if [ -n "$listing" ]; then
        portfwd_ls "$name"
        exit 0
    fi

    if [ -z "$name" ] || [ -z "$spec" ]; then
        log_error "Usage: $(basename "$0") expose <NAME> [HOSTPORT:]PORT — or 'expose ls [NAME]' to list."
        exit 1
    fi

    name="$(ensure_prefix "$name")"
    if ! container_exists "$name"; then
        log_error "Container '${name}' does not exist."
        exit 1
    fi
    if ! container_is_running "$name"; then
        log_error "Container '${name}' is not running — expose needs a running session."
        exit 1
    fi

    local parsed
    parsed="$(portfwd_spec_parse "$spec")" || {
        log_error "Invalid port spec: '${spec}' — expected PORT or HOSTPORT:PORT (1-65535)."
        exit 1
    }

    local list
    list="$(portfwd_list_get "$name")"
    if [ -n "$list" ] && printf '%s\n' "$list" | cut -d: -f1 | grep -Fxq "${parsed%%:*}"; then
        log_error "Host port ${parsed%%:*} is already forwarded for '${name}' — unexpose it first."
        exit 1
    fi
    if ! portfwd_host_port_free "${parsed%%:*}"; then
        log_error "Host port ${parsed%%:*} is already in use on this machine — nothing was changed."
        exit 1
    fi

    if ! portfwd_mux_ensure "$name"; then
        log_error "Cannot start the forwarder endpoint in '${name}' — port ${PORTFWD_MUX_PORT} is occupied inside the session, or the image predates 'pia expose' (rebuild the image, then 'pia restart ${name#pia-}')."
        exit 1
    fi

    if ! portfwd_rebuild "$name" $list "$parsed"; then
        log_error "Failed to publish 127.0.0.1:${parsed%%:*} — the port is taken on the host, or the forwarder died at once ('docker logs ${name}-fwd'); the previous forwards were left as they were."
        exit 1
    fi
    log_info "Forwarding host 127.0.0.1:${parsed%%:*} -> '${name}' localhost:${parsed#*:}"
}

cmd_unexpose() {
    local name="" spec=""

    while [[ $# -gt 0 ]]; do
        case "$1" in
            -h|--help)
                echo "Usage: $(basename "$0") unexpose NAME ([HOSTPORT:]PORT | all)"
                echo ""
                echo "Removes one forward (matched by its host port) or all forwards of a"
                echo "session. The host port is released; the session itself is untouched."
                exit 0 ;;
            *)
                if [ -z "$name" ]; then
                    name="$1"
                elif [ -z "$spec" ]; then
                    spec="$1"
                fi
                shift ;;
        esac
    done

    if [ -z "$name" ] || [ -z "$spec" ]; then
        log_error "Usage: $(basename "$0") unexpose <NAME> ([HOSTPORT:]PORT | all)"
        exit 1
    fi

    name="$(ensure_prefix "$name")"
    if ! container_exists "$name"; then
        log_error "Container '${name}' does not exist."
        exit 1
    fi

    local list
    list="$(portfwd_list_get "$name")"
    if [ -z "$list" ]; then
        log_error "Container '${name}' has no port forwards."
        exit 1
    fi

    local new_list="" removed="" pair host
    if [ "$spec" = "all" ]; then
        removed="yes"
    else
        local parsed
        parsed="$(portfwd_spec_parse "$spec")" || {
            log_error "Invalid port spec: '${spec}' — expected PORT, HOSTPORT:PORT or 'all'."
            exit 1
        }
        host="${parsed%%:*}"
        while IFS= read -r pair; do
            [ -n "$pair" ] || continue
            if [ -z "$removed" ] && [ "${pair%%:*}" = "$host" ]; then
                removed="yes"
                continue
            fi
            new_list="${new_list:+${new_list}$'\n'}${pair}"
        done <<< "$list"
        [ -n "$removed" ] || { log_error "No forward on host port ${host} for '${name}'."; exit 1; }
    fi

    if ! portfwd_rebuild "$name" $new_list; then
        log_error "Failed to rebuild the forwarder for '${name}' — nothing was changed."
        exit 1
    fi
    if [ -z "$new_list" ]; then
        log_info "All port forwards of '${name}' removed."
    else
        log_info "Forward removed; the remaining forwards were rebuilt."
    fi
}

exec_tty_args() {
    if [ -t 0 ] && [ -t 2 ]; then
        echo "-it"
    else
        echo "-i"
    fi
}

# Callers expand this unquoted: the daemon enforces the container-name charset,
# so the output can never contain whitespace.
exec_name_args() {
    local name
    name="$(docker inspect -f '{{.Name}}' "$1" 2>/dev/null)" || return 0
    [ -n "$name" ] || return 0
    printf '%s\n' "-e" "PIA_CONTAINER_NAME=${name#/}"
}

# The wire format is comma-separated so the value can never contain whitespace
# — callers expand this unquoted, exactly like exec_name_args's output. Flags
# mirror container_run_config's derivation; nothing is emitted when no flag is
# active or the inspection fails, so the variable is absent, never empty.
exec_flag_args() {
    local mount ssh mode flags=""
    { IFS= read -r mount; IFS= read -r ssh; IFS= read -r mode; } < <(container_run_config "$1")
    [ -n "$mount" ] && flags="mount"
    [ -n "$ssh" ] && flags="${flags:+${flags},}ssh"
    case "$mode" in
        dind)       flags="${flags:+${flags},}docker" ;;
        dind-mount) flags="${flags:+${flags},}docker-mount" ;;
        socket)     flags="${flags:+${flags},}docker-host" ;;
    esac
    [ -n "$flags" ] || return 0
    printf '%s\n' "-e" "PIA_CONTAINER_FLAGS=$flags"
}

trap_session_signals() {
    local cleanup="$1"
    trap "$cleanup; exit 1" HUP INT TERM
}

start_session() {
    local name="$1"

    local id
    id="$(container_id "$name")"
    if [ -z "$id" ]; then
        log_error "Container '${name}' does not exist."
        return 1
    fi

    if ! wait_running "$id"; then
        log_warn "Container '${name}' did not report running — trying to attach anyway."
    fi

    ensure_forwards_established "$name"

    local exec_args
    exec_args="$(exec_tty_args)"
    local name_args
    name_args="$(exec_name_args "$id")"
    local flag_args
    flag_args="$(exec_flag_args "$name")"
    log_cmd "docker exec ${exec_args} ${name_args} ${flag_args} ${name} pi"
    local rc=0
    trap_session_signals "docker stop '$id' > /dev/null 2>&1"
    docker exec ${exec_args} ${name_args} ${flag_args} "$id" pi || rc=$?
    trap - HUP INT TERM

    if container_is_running "$id"; then
        log_cmd "docker stop ${name}"
        docker stop "$id" > /dev/null 2>&1
    fi

    return $rc
}

attach_session() {
    local name="$1"

    log_cmd "docker start ${name}"
    if ! docker start "$name" > /dev/null 2>&1; then
        log_error "Failed to start container '${name}'."
        exit 1
    fi

    local id
    id="$(container_id "$name")"
    if [ -z "$id" ]; then
        log_error "Container '${name}' disappeared after starting."
        exit 1
    fi

    ensure_forwards_established "$name"

    local exec_args
    exec_args="$(exec_tty_args)"
    local name_args
    name_args="$(exec_name_args "$id")"
    local flag_args
    flag_args="$(exec_flag_args "$name")"

    warn_ssh_forward "$name"

    log_cmd "docker exec ${exec_args} ${name_args} ${flag_args} ${name} pi --continue"
    local rc=0
    trap_session_signals "docker stop '$id' > /dev/null 2>&1"
    docker exec ${exec_args} ${name_args} ${flag_args} "$id" pi --continue || rc=$?
    trap - HUP INT TERM

    case "$rc" in
        125|126|127) ;;
        *)
            if container_is_running "$id"; then
                log_cmd "docker stop ${name}"
                docker stop "$id" > /dev/null 2>&1
            fi
            ;;
    esac

    return $rc
}

###################################################################################################
# SESSION-PRESERVING RESTART
###################################################################################################

PI_SESSIONS_DIR="/root/.pi/agent/sessions"
PI_URLS_LOG="/var/log/pia-urls.log"

container_run_config() {
    local name="$1"
    local mount ssh="" mode="" dind ws

    mount="$(docker container inspect -f '{{range .Mounts}}{{if eq .Destination "/workspace"}}{{.Source}}{{end}}{{end}}' "$name" 2>/dev/null || true)"

    if [ -n "$(container_ssh_mount "$name")" ]; then
        ssh="yes"
    fi

    if docker container inspect -f '{{range .Config.Env}}{{println .}}{{end}}' "$name" 2>/dev/null | \
       grep -q '^DOCKER_HOST=tcp://127\.0\.0\.1:2375$'; then
        mode="dind"
        dind="$(dind_siblings_for "$name" | head -1)"
        if [ -n "$dind" ]; then
            ws="$(docker container inspect -f '{{ index .Config.Labels "pia-dind-mounts" }}' "$dind" 2>/dev/null || true)"
            if [ -n "$ws" ] && [ "$ws" != "<no value>" ]; then mode="dind-mount"; fi
        fi
    elif docker container inspect -f '{{range .Mounts}}{{.Destination}}{{println}}{{end}}' "$name" 2>/dev/null | \
         grep -qx '/var/run/docker.sock'; then
        mode="socket"
    fi

    printf '%s\n%s\n%s\n' "${mount:-}" "$ssh" "$mode"
}

container_user_env() {
    local stamped
    stamped="$(docker container inspect -f "{{ index .Config.Labels \"${ENV_LABEL}\" }}" "$1" 2>/dev/null)" || true
    if [ -z "$stamped" ] || [ "$stamped" = "<no value>" ]; then
        return 0
    fi
    printf '%s\n' "$stamped" | tr "$ENV_LABEL_SEP" '\n'
}

env_specs_match() {
    local name="$1" specs="$2" spec key cur_env
    cur_env="$(docker container inspect -f '{{range .Config.Env}}{{println .}}{{end}}' "$name" 2>/dev/null)"
    while IFS= read -r spec; do
        [ -n "$spec" ] || continue
        key="${spec%%=*}"
        if [ "$key" = "$spec" ]; then
            spec="${key}=${!key:-}"
        fi
        printf '%s\n' "$cur_env" | grep -Fxq -- "$spec" || return 1
    done <<< "$specs"
}

save_session_state() {
    local name="$1"
    local tmp
    tmp="$(mktemp -d "${TMPDIR:-/tmp}/pia-session-XXXXXX")" || return 0
    if ! docker cp "${name}:${PI_SESSIONS_DIR}" "${tmp}/sessions" > /dev/null 2>&1; then
        rm -rf "$tmp"
        return 0
    fi
    docker cp "${name}:${PI_URLS_LOG}" "${tmp}/pia-urls.log" > /dev/null 2>&1 || true
    echo "$tmp"
}

restore_session_state() {
    local name="$1" tmp="$2"
    [ -n "$tmp" ] && [ -d "$tmp" ] || return 1

    local rc=0
    if docker exec "$name" mkdir -p "$PI_SESSIONS_DIR" > /dev/null 2>&1; then
        docker cp "${tmp}/sessions/." "${name}:${PI_SESSIONS_DIR}/" > /dev/null 2>&1 || rc=1
    else
        rc=1
    fi
    if [ -f "${tmp}/pia-urls.log" ]; then
        docker cp "${tmp}/pia-urls.log" "${name}:${PI_URLS_LOG}" > /dev/null 2>&1 || true
    fi
    rm -rf "$tmp"
    return $rc
}

###################################################################################################
# COMMANDS
###################################################################################################

ensure_prefix() {
    local name="$1"
    if [ -n "$name" ] && [[ "$name" != ${PREFIX}* ]]; then
        name="${PREFIX}${name}"
    fi
    echo "$name"
}

do_rename() {
    local old="$1" new="$2"

    if [ "$old" = "$new" ]; then
        log_info "Container '${old}' already has that name."
        return 0
    fi

    if ! container_exists "$old"; then
        log_error "Container '${old}' does not exist."
        exit 1
    fi

    if container_exists "$new"; then
        log_error "Container '${new}' already exists."
        exit 1
    fi

    log_info "Renaming container '${old}' to '${new}'..."
    log_cmd "docker rename ${old} ${new}"
    if docker rename "$old" "$new"; then
        log_info "Container renamed to '${new}'."
        portfwd_follow_rename "$old" "$new"
    else
        log_error "Failed to rename container '${old}' to '${new}'."
        exit 1
    fi
}

cmd_create() {
    local name help_req invalid_opt
    local result
    result="$(extract_name_and_options "$@")"
    ENV_SPECS="$(printf '%s\n' "$result" | tail -n +2)"
    result="$(printf '%s\n' "$result" | head -1)"
    name="$(echo "$result" | cut -d'|' -f1)"
    help_req="$(echo "$result" | cut -d'|' -f2)"
    invalid_opt="$(echo "$result" | cut -d'|' -f3)"
    MOUNT_DIR="$(echo "$result" | cut -d'|' -f4)"
    SSH_FLAG="$(echo "$result" | cut -d'|' -f5)"
    DEBUG_FLAG="${DEBUG_FLAG:-$(echo "$result" | cut -d'|' -f6)}"
    DOCKER_MODE="$(echo "$result" | cut -d'|' -f7)"

    if [ "$help_req" -eq 1 ]; then
        usage
        exit 0
    fi

    if [ "$invalid_opt" -eq 1 ]; then
        log_error "Unknown option: $(echo "$*" | grep -oE '(-[^ ]|--[^ ])' | head -1)"
        log_error "Run '$(basename "$0") create --help' for usage."
        exit 1
    fi

    if [ "$(echo "$result" | cut -d'|' -f8)" -eq 1 ]; then
        log_error "Run '$(basename "$0") create --help' for usage."
        exit 1
    fi

    if [ "$(echo "$result" | cut -d'|' -f9)" = "yes" ]; then
        log_error "Option '--fresh' applies to 'restart' only."
        exit 1
    fi

    validate_docker_request || exit 1
    validate_mount_dir || exit 1

    if [ -z "$name" ]; then
        name="$(generate_random_name)"
    else
        name="$(ensure_prefix "$name")"
    fi

    if container_exists "$name"; then
        log_error "Container '${name}' already exists."
        if container_is_running "$name"; then
            log_error "Stop it with 'pia stop ${name}' or use 'pia restart ${name}'."
        else
            log_error "Start it with 'pia run ${name}' or use 'pia ask ${name} <PROMPT>'."
        fi
        exit 1
    fi

    if ! docker image inspect "$IMAGE_NAME" > /dev/null 2>&1; then
        log_error "Image '${IMAGE_NAME}' not found."
        log_error "Build it first: cd ../docker && ./build-docker.sh"
        exit 1
    fi

    prepare_agent_network || exit 1
    prepare_dind_daemon "$name" || exit 1

    log_info "Creating agent container '${name}' from image '${IMAGE_NAME}' (not started)..."
    local docker_args=()
    while IFS= read -r arg; do
        docker_args+=("$arg")
    done < <(build_docker_args "$name")

    local docker_cmd="docker create ${docker_args[*]}"
    log_cmd "$docker_cmd"
    if ! docker create "${docker_args[@]}" > /dev/null; then
        if dind_mode_active; then remove_dind_siblings "$name"; fi
        log_error "Failed to create container '${name}'."
        log_error "Make sure the image '${IMAGE_NAME}' exists. Run './scripts/build-docker.sh' first."
        exit 1
    fi

    if dind_mode_active; then stop_dind_siblings "$name"; fi

    log_info "Container '${name}' created but not started."
    log_info "Start it later with 'pia run ${name}', or run a prompt with 'pia ask ${name} <PROMPT>'."
}

cmd_run() {
    local name help_req invalid_opt
    local result
    result="$(extract_name_and_options "$@")"
    ENV_SPECS="$(printf '%s\n' "$result" | tail -n +2)"
    result="$(printf '%s\n' "$result" | head -1)"
    name="$(echo "$result" | cut -d'|' -f1)"
    help_req="$(echo "$result" | cut -d'|' -f2)"
    invalid_opt="$(echo "$result" | cut -d'|' -f3)"
    MOUNT_DIR="$(echo "$result" | cut -d'|' -f4)"
    SSH_FLAG="$(echo "$result" | cut -d'|' -f5)"
    DEBUG_FLAG="${DEBUG_FLAG:-$(echo "$result" | cut -d'|' -f6)}"
    DOCKER_MODE="$(echo "$result" | cut -d'|' -f7)"

    if [ "$help_req" -eq 1 ]; then
        usage
        exit 0
    fi

    if [ "$invalid_opt" -eq 1 ]; then
        log_error "Unknown option: $(echo "$*" | grep -oE '(-[^ ]|--[^ ])' | head -1)"
        log_error "Run '$(basename "$0") run --help' for usage."
        exit 1
    fi

    if [ "$(echo "$result" | cut -d'|' -f8)" -eq 1 ]; then
        log_error "Run '$(basename "$0") run --help' for usage."
        exit 1
    fi

    if [ "$(echo "$result" | cut -d'|' -f9)" = "yes" ]; then
        log_error "Option '--fresh' applies to 'restart' only."
        exit 1
    fi

    validate_docker_request || exit 1
    validate_mount_dir || exit 1

    if [ -z "$name" ]; then
        name="$(generate_random_name)"
    else
        name="$(ensure_prefix "$name")"
    fi

    if container_exists "$name"; then
        if container_is_running "$name"; then
            log_error "Container '${name}' is already running."
            log_error "Use 'pia exec ${name}' to interact, or 'pia restart ${name}' to restart."
            warn_dind_dead "$name"
            exit 1
        else
            log_info "Container '${name}' exists but is stopped. Starting it..."
            if [ -n "${DOCKER_MODE:-}" ]; then
                local created_dind=""
                if docker container inspect -f '{{range .Config.Env}}{{println .}}{{end}}' "$name" 2>/dev/null | \
                   grep -q '^DOCKER_HOST=tcp://127\.0\.0\.1:2375$'; then
                    created_dind="yes"
                fi
                if { [ -n "$created_dind" ] && ! dind_mode_active; } || \
                   { [ -z "$created_dind" ] && [ -n "${DOCKER_MODE:-}" ]; }; then
                    log_warn "Container '${name}' was created with a different --docker mode — it is unchanged."
                    local mode_flag="--docker"
                    case "${DOCKER_MODE:-}" in
                        dind-mount) mode_flag="--docker-mount" ;;
                        socket)   mode_flag="--docker-host" ;;
                    esac
                    log_warn "Recreate it with 'pia restart ${name} ${mode_flag}'."
                fi
            fi
            if [ -n "${SSH_FLAG:-}" ] && [ -z "$(container_ssh_mount "$name")" ]; then
                log_warn "Container '${name}' was created without an SSH socket — --ssh cannot be applied to it."
                log_warn "Re-create it with 'pia restart ${name} --ssh'."
            fi
            if [ -n "${ENV_SPECS:-}" ] && ! env_specs_match "$name" "$ENV_SPECS"; then
                log_warn "Container '${name}' was created with a different environment — -e/--env is unchanged."
                log_warn "Recreate it with 'pia restart ${name} -e ...'."
            fi
            ensure_dind_siblings_started "$name"
            local exit_code=0
            attach_session "$name" || exit_code=$?
            stop_dind_siblings "$name"
            exit $exit_code
        fi
    fi

    if ! docker image inspect "$IMAGE_NAME" > /dev/null 2>&1; then
        log_error "Image '${IMAGE_NAME}' not found."
        log_error "Build it first: cd ../docker && ./build-docker.sh"
        exit 1
    fi

    prepare_agent_network || exit 1
    prepare_dind_daemon "$name" || exit 1

    log_info "Starting agent container '${name}' from image '${IMAGE_NAME}'..."
    local docker_args=()
    while IFS= read -r arg; do
        docker_args+=("$arg")
    done < <(build_docker_args "$name")

    local docker_cmd="docker run -d ${docker_args[*]}"
    log_cmd "$docker_cmd"
    if ! docker run -d "${docker_args[@]}" > /dev/null; then
        if dind_mode_active; then remove_dind_siblings "$name"; fi
        log_error "Failed to create container '${name}'."
        log_error "Make sure the image '${IMAGE_NAME}' exists. Run './scripts/build-docker.sh' first."
        exit 1
    fi

    local exit_code=0
    start_session "$name" || exit_code=$?

    stop_dind_siblings "$name"

    if [ $exit_code -eq 0 ]; then
        log_info "Container '${name}' started successfully."
    else
        log_error "Container '${name}' exited with code ${exit_code}."
    fi

    exit $exit_code
}

cmd_stop() {
    local name=""

    while [[ $# -gt 0 ]]; do
        case "$1" in
            -h|--help)
                echo "Usage: $(basename "$0") stop [NAME]"
                echo ""
                echo "Stops a named agent container."
                echo ""
                echo "If NAME is omitted, shows available containers."
                exit 0 ;;
            *)
                if [ -z "$name" ]; then
                    name="$1"
                fi
                shift ;;
        esac
    done

    name="$(ensure_prefix "$name")"

    if [ -z "$name" ]; then
        log_error "Please provide a container name."
        log_error "Run '$(basename "$0") stop --help' for usage."
        exit 1
    fi

    if ! container_exists "$name"; then
        log_error "Container '${name}' does not exist."
        exit 1
    fi

    if container_is_running "$name"; then
        log_info "Stopping container '${name}'..."
        log_cmd "docker stop ${name}"
        docker stop "$name" > /dev/null 2>&1 || true
    else
        log_info "Container '${name}' is already stopped."
    fi

    stop_dind_siblings "$name"

    log_info "Container '${name}' stopped."
}

cmd_rm() {
    local name=""

    while [[ $# -gt 0 ]]; do
        case "$1" in
            -h|--help)
                echo "Usage: $(basename "$0") remove [NAME]"
                echo ""
                echo "Removes a named agent container."
                echo ""
                echo "If NAME is omitted, shows available containers."
                exit 0 ;;
            *)
                if [ -z "$name" ]; then
                    name="$1"
                fi
                shift ;;
        esac
    done

    name="$(ensure_prefix "$name")"

    if [ -z "$name" ]; then
        log_error "Please provide a container name."
        log_error "Run '$(basename "$0") remove --help' for usage."
        exit 1
    fi

    if ! container_exists "$name"; then
        log_error "Container '${name}' does not exist."
        exit 1
    fi

    if container_is_running "$name"; then
        log_info "Stopping container '${name}' before removing..."
        log_cmd "docker stop ${name}"
        docker stop "$name" > /dev/null 2>&1 || true
    fi

    log_info "Removing container '${name}'..."
    log_cmd "docker rm ${name}"
    docker rm "$name" > /dev/null 2>&1 || true

    remove_dind_siblings "$name"
    remove_portfwd_siblings "$name"

    log_info "Container '${name}' removed."
}

cmd_ls() {
    local extra=""
    local all=""
    while [[ $# -gt 0 ]]; do
        case "$1" in
            -h|--help)
                echo "Usage: $(basename "$0") list [OPTIONS]"
                echo ""
                echo "Lists every agent container (running and stopped)."
                echo ""
                echo "Options:"
                echo "  -a, --all   Also show the throwaway 'dind' daemons and the port-"
                echo "              forwarding sidecars (plumbing, hidden by default)"
                echo ""
                echo "Takes no other arguments. For a single container use:"
                echo "  docker ps -a --filter name=^pia-<NAME>"
                exit 0 ;;
            -a|--all)
                all="yes"
                shift ;;
            *)
                if [ -z "$extra" ]; then
                    extra="$1"
                fi
                shift ;;
        esac
    done

    if [ -n "$extra" ]; then
        log_error "'list' does not take arguments (got '${extra}')."
        log_error "It always lists every agent container; for one container use 'docker ps -a --filter name=^pia-${extra}'."
        exit 1
    fi

    echo ""
    echo "Pi Agent Containers:"
    echo "────────────────────────────────────────────────────────────────"
    printf "%-30s %-10s %s\n" "NAME" "STATUS" "CREATED"
    echo "────────────────────────────────────────────────────────────────"

    local found=0

    while IFS=$'\t' read -r id name state created; do
        if [ -z "$id" ]; then continue; fi

        found=1
        printf "%-30s %-10s %s\n" "$name" "$state" "$created"
    done < <(if [ -n "$all" ]; then pia_ps_all; else pia_ps; fi)

    if [ $found -eq 0 ]; then
        echo "(no agent containers found)"
    fi

    echo "────────────────────────────────────────────────────────────────"
    echo ""
}

recreate_container() {
    local name="$1" fresh="${2:-}"
    RECREATE_SESSION_RESTORED=""

    local cur_mount cur_ssh cur_mode cur_user_env
    { IFS= read -r cur_mount; IFS= read -r cur_ssh; IFS= read -r cur_mode; } < <(container_run_config "$name")
    cur_user_env="$(container_user_env "$name")"

    log_info "Stopping container '${name}'..."
    log_cmd "docker stop ${name}"
    docker stop "$name" > /dev/null 2>&1 || true

    local session_tmp=""
    if [ "$fresh" != "yes" ]; then
        session_tmp="$(save_session_state "$name")"
        if [ -n "$session_tmp" ]; then
            log_info "Pi session state saved — the new container will continue it."
        else
            log_info "No pi session to preserve in '${name}' — the new container starts clean."
        fi
    fi

    log_info "Removing container '${name}'..."
    log_cmd "docker rm ${name}"
    docker rm "$name" > /dev/null 2>&1 || true

    remove_dind_siblings "$name"

    if [ "$fresh" != "yes" ]; then
        if [ -z "$MOUNT_DIR" ] && [ -n "$cur_mount" ]; then MOUNT_DIR="$cur_mount"; fi
        if [ -z "$SSH_FLAG" ]; then SSH_FLAG="$cur_ssh"; fi
        if [ -z "$DOCKER_MODE" ] && [ -n "$cur_mode" ]; then
            DOCKER_MODE="$cur_mode"
            validate_docker_request || { [ -n "$session_tmp" ] && rm -rf "$session_tmp"; return 1; }
        fi
    fi
    if [ -z "${ENV_SPECS:-}" ] && [ -n "$cur_user_env" ]; then ENV_SPECS="$cur_user_env"; fi

    if ! prepare_agent_network; then
        if [ -n "$session_tmp" ]; then rm -rf "$session_tmp"; fi
        return 1
    fi
    if ! prepare_dind_daemon "$name"; then
        if [ -n "$session_tmp" ]; then rm -rf "$session_tmp"; fi
        return 1
    fi

    log_info "Starting fresh agent container '${name}' from image '${IMAGE_NAME}'..."
    local docker_args=()
    local arg
    while IFS= read -r arg; do
        docker_args+=("$arg")
    done < <(build_docker_args "$name")

    local docker_cmd="docker run -d ${docker_args[*]}"
    log_cmd "$docker_cmd"
    if ! docker run -d "${docker_args[@]}" > /dev/null; then
        if [ -n "$session_tmp" ]; then rm -rf "$session_tmp"; fi
        if dind_mode_active; then remove_dind_siblings "$name"; fi
        log_error "Failed to create container '${name}'."
        log_error "Make sure the image '${IMAGE_NAME}' exists. Run './scripts/build-docker.sh' first."
        return 1
    fi

    if [ -n "$session_tmp" ] && restore_session_state "$name" "$session_tmp"; then
        RECREATE_SESSION_RESTORED="yes"
        log_info "Pi session restored — continuing it with 'pi --continue'."
    fi
    return 0
}

cmd_restart() {
    local name help_req invalid_opt
    local result
    result="$(extract_name_and_options "$@")"
    ENV_SPECS="$(printf '%s\n' "$result" | tail -n +2)"
    result="$(printf '%s\n' "$result" | head -1)"
    name="$(echo "$result" | cut -d'|' -f1)"
    help_req="$(echo "$result" | cut -d'|' -f2)"
    invalid_opt="$(echo "$result" | cut -d'|' -f3)"
    MOUNT_DIR="$(echo "$result" | cut -d'|' -f4)"
    SSH_FLAG="$(echo "$result" | cut -d'|' -f5)"
    DEBUG_FLAG="${DEBUG_FLAG:-$(echo "$result" | cut -d'|' -f6)}"
    DOCKER_MODE="$(echo "$result" | cut -d'|' -f7)"
    local fresh_flag
    fresh_flag="$(echo "$result" | cut -d'|' -f9)"

    if [ "$help_req" -eq 1 ]; then
        usage
        exit 0
    fi

    if [ "$invalid_opt" -eq 1 ]; then
        log_error "Unknown option: $(echo "$*" | grep -oE '(-[^ ]|--[^ ])' | head -1)"
        log_error "Run '$(basename "$0") restart --help' for usage."
        exit 1
    fi

    if [ "$(echo "$result" | cut -d'|' -f8)" -eq 1 ]; then
        log_error "Run '$(basename "$0") restart --help' for usage."
        exit 1
    fi

    validate_docker_request || exit 1
    validate_mount_dir || exit 1

    name="$(ensure_prefix "$name")"

    if [ -z "$name" ]; then
        log_error "Please provide a container name to restart."
        log_error "Run '$(basename "$0") restart --help' for usage."
        exit 1
    fi

    if ! container_exists "$name"; then
        log_error "Container '${name}' does not exist."
        exit 1
    fi

    if ! docker image inspect "$IMAGE_NAME" > /dev/null 2>&1; then
        log_error "Image '${IMAGE_NAME}' not found."
        log_error "Build it first: cd ../docker && ./build-docker.sh"
        exit 1
    fi

    local cur_mount cur_ssh cur_mode
    { IFS= read -r cur_mount; IFS= read -r cur_ssh; IFS= read -r cur_mode; } < <(container_run_config "$name")
    local cur_user_env
    cur_user_env="$(container_user_env "$name")"

    local flags_changed="" changed_list=""
    if [ -n "$MOUNT_DIR" ]; then
        local req_mount
        req_mount="$(cd "$MOUNT_DIR" && pwd)"
        if [ "$req_mount" != "$cur_mount" ]; then
            flags_changed="yes"; changed_list="mount"
        fi
    fi
    if [ -n "$SSH_FLAG" ] && [ -z "$cur_ssh" ]; then
        flags_changed="yes"; changed_list="${changed_list:+$changed_list, }ssh"
    fi
    if [ -n "$DOCKER_MODE" ] && [ "$DOCKER_MODE" != "$cur_mode" ]; then
        flags_changed="yes"; changed_list="${changed_list:+$changed_list, }--docker mode"
    fi
    if [ -n "${ENV_SPECS:-}" ] && ! env_specs_match "$name" "$ENV_SPECS"; then
        flags_changed="yes"; changed_list="${changed_list:+$changed_list, }env"
    fi
    if [ -n "$cur_ssh" ] && ssh_needs_rebind "$name"; then
        flags_changed="yes"; changed_list="${changed_list:+$changed_list, }ssh (stale agent socket)"
    fi

    if [ "$fresh_flag" != "yes" ] && [ -z "$flags_changed" ]; then
        if container_is_running "$name"; then
            log_info "Run flags unchanged — bouncing container '${name}' and continuing its last pi session..."
            log_cmd "docker stop ${name}"
            docker stop "$name" > /dev/null 2>&1 || true
            stop_dind_siblings "$name"
        else
            log_info "Run flags unchanged — resuming container '${name}' in place (no recreate)..."
        fi
        ensure_dind_siblings_started "$name"
        local exit_code=0
        attach_session "$name" || exit_code=$?
        stop_dind_siblings "$name"
        if [ $exit_code -eq 0 ]; then
            log_info "Container '${name}' restarted successfully."
        else
            log_error "Container '${name}' exited with code ${exit_code}."
        fi
        exit $exit_code
    fi

    # ---- Recreate path ----
    if [ "$fresh_flag" = "yes" ]; then
        log_info "Re-creating container '${name}' with a FRESH pi session (--fresh)..."
    else
        log_info "Run flags changed (${changed_list}) — container '${name}' must be re-created..."
        log_info "Preserved across the recreate: the pi conversation ('pi --continue') and the 'pia urls' request log."
        log_warn "Reset by the recreate: the container filesystem (packages, edits outside the mount)"
        log_warn "and any throwaway Docker daemon — images built inside it are lost."
    fi

    recreate_container "$name" "$fresh_flag" || exit 1

    local exit_code=0
    if [ -n "$RECREATE_SESSION_RESTORED" ]; then
        attach_session "$name" || exit_code=$?
    else
        start_session "$name" || exit_code=$?
    fi

    stop_dind_siblings "$name"

    if [ $exit_code -eq 0 ]; then
        log_info "Container '${name}' restarted successfully."
    else
        log_error "Container '${name}' exited with code ${exit_code}."
    fi

    exit $exit_code
}

cmd_exec() {
    local name=""
    local cmd=""

    while [[ $# -gt 0 ]]; do
        case "$1" in
            -h|--help)
                echo "Usage: $(basename "$0") exec [NAME] [CMD]"
                echo ""
                echo "Execute a command in a running agent container."
                echo ""
                echo "If CMD is omitted, opens an interactive shell."
                exit 0 ;;
            *)
                if [ -z "$name" ]; then
                    name="$1"
                else
                    cmd="${cmd:+$cmd }$1"
                fi
                shift ;;
        esac
    done

    name="$(ensure_prefix "$name")"

    if [ -z "$name" ]; then
        log_error "Please provide a container name."
        log_error "Run '$(basename "$0") exec --help' for usage."
        exit 1
    fi

    if ! container_exists "$name"; then
        log_error "Container '${name}' does not exist."
        exit 1
    fi

    if ! container_is_running "$name"; then
        log_error "Container '${name}' is not running. Start it with 'pia run ${name}'."
        exit 1
    fi
    warn_dind_dead "$name"

    local name_args
    name_args="$(exec_name_args "$name")"
    local flag_args
    flag_args="$(exec_flag_args "$name")"
    if [ -n "$cmd" ]; then
        log_cmd "docker exec ${name_args} ${flag_args} ${name} bash -c \"${cmd}\""
        docker exec ${name_args} ${flag_args} "$name" bash -c "$cmd"
    else
        log_cmd "docker exec -it ${name_args} ${flag_args} ${name} /bin/bash"
        docker exec -it ${name_args} ${flag_args} "$name" /bin/bash
    fi
}

monitor_stop_sampler() {
    local name="$1" rc i
    for i in 1 2 3; do
        rc=0
        docker exec "$name" pkill -f 'pia-monitor (cycle|raw)' > /dev/null 2>&1 || rc=$?
        [ "$rc" -ne 0 ] && return 0
        sleep 0.2
    done
    log_warn "A 'pia-monitor' helper is still running in '${name}' — stop it with: docker exec ${name} pkill -f 'pia-monitor (cycle|raw)'"
    return 0
}


CHART_HISTORY="240"
CHART_ROWS="10"
CHART_LABEL_WIDTH="30"

chart_init() {
    [ -n "${CHART_GLYPHS[*]:-}" ] && return 0
    case "$(locale charmap 2>/dev/null || echo '')" in
        (UTF-8 | utf8)
            CHART_GLYPHS=(▁ ▂ ▃ ▄ ▅ ▆ ▇ █)
            CHART_EMPTY='░'
            CHART_RULE='─'
            CHART_MID='·'
            CHART_DOWN='↓'
            CHART_UP='↑'
            ;;
        (*)
            CHART_GLYPHS=('_' '.' ':' '-' '=' '+' '*' '#')
            CHART_EMPTY='-'
            CHART_RULE='-'
            CHART_MID='-'
            CHART_DOWN='v'
            CHART_UP='^'
            ;;
    esac
}

chart_term_size() {
    CHART_COLS="$(tput cols 2>/dev/null || echo 0)"
    CHART_LINES="$(tput lines 2>/dev/null || echo 0)"
    [[ "$CHART_COLS" =~ ^[0-9]+$ ]] && [ "$CHART_COLS" -ge 48 ] || CHART_COLS=80
    [[ "$CHART_LINES" =~ ^[0-9]+$ ]] && [ "$CHART_LINES" -ge 14 ] || CHART_LINES=24
    if [ "$CHART_COLS" -gt 100 ]; then CHART_COLS=100; fi
}

human_bytes() {
    awk -v b="${1:-0}" 'BEGIN {
        if (b < 0) { printf "-"; b = -b }
        if (b >= 1073741824)   printf "%.1fGiB", b / 1073741824
        else if (b >= 1048576) printf "%.1fMiB", b / 1048576
        else if (b >= 1024)    printf "%.1fKiB", b / 1024
        else                   printf "%dB", b
    }'
}

human_count() {
    awk -v n="${1:-0}" 'BEGIN {
        if (n >= 1000000) printf "%.1fM", n / 1000000
        else if (n >= 1000) printf "%.1fk", n / 1000
        else printf "%d", n
    }'
}

chart_pad() {
    local s="$1" w="$2"
    [ "$w" -gt 0 ] || return 0
    if [ "${#s}" -gt "$w" ]; then
        printf '%s~' "${s:0:w - 1}"
    else
        printf '%s%*s' "$s" "$(( w - ${#s} ))" ''
    fi
}

sparkline() {
    local width="${1:-20}" out="" lv
    shift
    [ $# -gt 0 ] || { printf '%*s' "$width" '' | tr ' ' '.'; return 0; }
    for lv in $(printf '%s\n' "$@" | awk -v w="$width" '
        { v[++n] = $1 + 0; if (v[n] < 0) v[n] = 0 }
        END {
            if (n == 0) exit
            s = (n > w) ? n - w + 1 : 1
            m = 0
            for (i = s; i <= n; i++) if (v[i] > m) m = v[i]
            for (i = s; i <= n; i++) printf "%d ", (m > 0) ? int(v[i] / m * 6 + 0.5) : 0
        }'); do
        out+="${CHART_GLYPHS[$lv]}"
    done
    while [ "${#out}" -lt "$width" ]; do out+="."; done
    printf '%s' "$out"
}

bar() {
    local width="${1:-20}" pct="${2:-0}" filled out="" i
    [[ "$width" =~ ^[0-9]+$ ]] || width=20
    filled="$(awk -v p="$pct" -v w="$width" 'BEGIN {
        f = int(p * w / 100 + 0.5); if (f < 0) f = 0; if (f > w) f = w; print f
    }')"
    for ((i = 0; i < width; i++)); do
        if [ "$i" -lt "$filled" ]; then out+="${CHART_GLYPHS[6]}"; else out+="$CHART_EMPTY"; fi
    done
    printf '%s' "$out"
}

# --- chart state -------------------------------------------------------------

CPU_SERIES=()
MEM_SERIES=()
RX_SERIES=()
TX_SERIES=()
declare -a DEST_LIST=()
declare -a DEST_TOTAL=()
declare -a DEST_LAST=()
declare -a DEST_CUR=()
declare -a DEST_CUR_N=()
CHART_IDX="-1"

RE_SIGNED_NUM='^-?[0-9]+(\.[0-9]+)?$'
RE_COUNT='^[0-9]+(\.[0-9]+)?$'
RE_FLOW_COUNT=' x([0-9]+)$'

series_push() {
    local __name="$1" __val="${2:-0}" __len
    [[ "$__val" =~ $RE_SIGNED_NUM ]] || __val=0
    eval "${__name}+=(\"\$__val\")"
    eval "__len=\${#${__name}[@]}"
    if [ "$__len" -gt "$CHART_HISTORY" ]; then
        eval "${__name}=(\"\${${__name}[@]: -$CHART_HISTORY}\")"
    fi
}

series_spark() {
    local __name="$1" __w="${2:-20}" __n
    eval "__n=\${#${__name}[@]}"
    [ "${__n:-0}" -gt 0 ] || { printf '%*s' "$__w" '' | tr ' ' '.'; return 0; }
    eval "sparkline \"\$__w\" \"\${${__name}[@]}\""
}

series_max() {
    local __name="$1" __fmt="${2:-%d}" __n
    eval "__n=\${#${__name}[@]}"
    [ "${__n:-0}" -gt 0 ] || { printf '0'; return 0; }
    eval "printf '%s\n' \"\${${__name}[@]}\"" | awk -v f="$__fmt" 'BEGIN { m = 0 } $1 + 0 > m { m = $1 + 0 } END { printf f, m }'
}

chart_index() {
    local __list="$1" __key="$2" __i=0 __n=0 __val
    eval "__n=\${#${__list}[@]}"
    while [ "$__i" -lt "$__n" ]; do
        eval "__val=\"\${${__list}[__i]}\""
        if [ "$__val" = "$__key" ]; then
            CHART_IDX="$__i"
            return 0
        fi
        __i=$(( __i + 1 ))
    done
    CHART_IDX="-1"
    return 0
}

monitor_ingest() {
    local out="$1" line dest n kv stats_line="" value i seq
    local -a words

    DEST_CUR=()
    DEST_CUR_N=()
    seq=$(( ${CHART_SAMPLES:-0} + 1 ))
    while IFS= read -r line; do
        case "$line" in
            ('#stats '*) stats_line="$line"; continue ;;
            ('-- cpu '* | '') continue ;;
        esac
        dest="${line#*  }"
        [ "$dest" != "$line" ] || continue
        n=1
        if [[ "$dest" =~ $RE_FLOW_COUNT ]]; then
            n="${BASH_REMATCH[1]}"
            dest="${dest%"${BASH_REMATCH[0]}"}"
        fi
        dest="${dest%"${dest##*[![:space:]]}"}"
        chart_index DEST_CUR "$dest"
        if [ "$CHART_IDX" -ge 0 ]; then
            DEST_CUR_N[$CHART_IDX]=$(( ${DEST_CUR_N[$CHART_IDX]} + n ))
        else
            DEST_CUR+=("$dest")
            DEST_CUR_N+=("$n")
        fi
        chart_index DEST_LIST "$dest"
        if [ "$CHART_IDX" -ge 0 ]; then
            DEST_TOTAL[$CHART_IDX]=$(( ${DEST_TOTAL[$CHART_IDX]} + n ))
            DEST_LAST[$CHART_IDX]="$seq"
        else
            DEST_LIST+=("$dest")
            DEST_TOTAL+=("$n")
            DEST_LAST+=("$seq")
        fi
    done <<< "$out"

    [ -n "$stats_line" ] || return 1

    read -r -a words <<< "${stats_line#'\#stats '}"
    i=0
    while [ "$i" -lt "${#words[@]}" ]; do
        kv="${words[i]}"
        value="${kv#*=}"
        case "$kv" in
            (cpu=*)     CHART_CPU="$value" ;;
            (cores=*)   CHART_CORES="$value" ;;
            (mem=*)     CHART_MEM="$value" ;;
            (mem_max=*) CHART_MEM_MAX="$value" ;;
            (pids=*)    CHART_PIDS="$value" ;;
            (rx=*)      CHART_RX="$value" ;;
            (tx=*)      CHART_TX="$value" ;;
            (secs=*)    CHART_SECS="$value" ;;
            (tok_in=*)  CHART_TOK_IN="$value" ;;
            (tok_cache=*) CHART_TOK_CACHE="$value" ;;
            (tok_out=*) CHART_TOK_OUT="$value" ;;
            (tok_cost=*) CHART_TOK_COST="$value" ;;
        esac
        i=$(( i + 1 ))
    done

    series_push CPU_SERIES "${CHART_CPU:-0}"
    series_push MEM_SERIES "${CHART_MEM:-0}"
    series_push RX_SERIES "$(chart_positive "${CHART_RX:-0}")"
    series_push TX_SERIES "$(chart_positive "${CHART_TX:-0}")"
    CHART_SAMPLES=$(( ${CHART_SAMPLES:-0} + 1 ))
    return 0
}

chart_positive() {
    local v="${1:-0}"
    [[ "$v" =~ $RE_COUNT ]] && { printf '%s' "$v"; return 0; }
    printf '0'
}

monitor_start_epoch() {
    local started
    started="$(docker inspect --format '{{.State.StartedAt}}' "$1" 2>/dev/null || echo '')"
    [ -n "$started" ] || { printf '0'; return 0; }
    date -u -d "$started" +%s 2>/dev/null \
        || date -ju -f '%Y-%m-%dT%H:%M:%SZ' "${started%%.*}Z" +%s 2>/dev/null \
        || printf '0'
}

monitor_uptime() {
    local base="${1:-0}" now secs
    [[ "$base" =~ ^[0-9]+$ ]] && [ "$base" -gt 0 ] || return 0
    now="$(date +%s)"; secs=$(( now - base ))
    [ "$secs" -ge 0 ] || secs=0
    if [ "$secs" -ge 359600 ]; then
        printf 'up %dd %02d:%02d' "$(( secs / 86400 ))" "$(( secs % 86400 / 3600 ))" "$(( secs % 3600 / 60 ))"
    else
        printf 'up %02d:%02d:%02d' "$(( secs / 3600 ))" "$(( secs % 3600 / 60 ))" "$(( secs % 60 ))"
    fi
}

monitor_dashboard() {
    local name="$1" interval="$2"
    local w lw="$CHART_LABEL_WIDTH" rule spark_w half_w bar_w rows
    local frame="" line dest hits=0 cycle_hits=0 shown=0 mem_field mem_pct mem_peak cpu_peak up tok_disp
    local i n rest
    local -a ranked=()

    chart_term_size
    w="$CHART_COLS"
    rule=""
    while [ "${#rule}" -lt "$(( w - 1 ))" ]; do rule+="$CHART_RULE"; done
    spark_w=$(( w - lw - 2 )); [ "$spark_w" -lt 8 ] && spark_w=8
    half_w=$(( (spark_w - 7) / 2 )); [ "$half_w" -lt 4 ] && half_w=4
    bar_w=$(( spark_w / 2 )); [ "$bar_w" -lt 8 ] && bar_w=8
    [ "$bar_w" -gt 24 ] && bar_w=24

    rows=$(( CHART_LINES - 11 ))
    [ "$rows" -lt 1 ] && rows=1
    [ "$rows" -gt "$CHART_ROWS" ] && rows="$CHART_ROWS"

    i=0
    n=0
    while [ "$i" -lt "${#DEST_CUR_N[@]}" ]; do
        cycle_hits=$(( cycle_hits + DEST_CUR_N[i] ))
        i=$(( i + 1 ))
    done
    i=0
    while [ "$i" -lt "${#DEST_TOTAL[@]}" ]; do
        hits=$(( hits + DEST_TOTAL[i] ))
        i=$(( i + 1 ))
    done

    up="$(monitor_uptime "${CHART_STARTED_EPOCH:-0}")"
    mem_peak="$(human_bytes "$(series_max MEM_SERIES)")"
    cpu_peak="$(series_max CPU_SERIES '%.1f')"
    if [ -z "${CHART_TOK_IN:-}" ] || [ "${CHART_TOK_IN:-}" = "-1" ]; then
        tok_disp="tok ?"
    elif [ -z "${CHART_TOK_CACHE:-}" ]; then
        tok_disp="tok $(human_count "${CHART_TOK_IN:-0}")/$(human_count "${CHART_TOK_OUT:-0}")"
    else
        tok_disp="tok in $(human_count "$(awk -v i="${CHART_TOK_IN:-0}" -v c="${CHART_TOK_CACHE:-0}" 'BEGIN { printf "%d", i + c }')") (in $(human_count "${CHART_TOK_IN:-0}") + cached $(human_count "${CHART_TOK_CACHE:-0}"))  out $(human_count "${CHART_TOK_OUT:-0}")"
    fi
    [ "$(awk -v c="${CHART_TOK_COST:-0}" 'BEGIN { print (c + 0 > 0) ? 1 : 0 }')" = "1" ] &&\
        tok_disp+="  $(printf '$%.2f' "${CHART_TOK_COST}")"
    frame+=" $(chart_pad "$name" 24)$(chart_pad "${up:-up ?}" 17)$(chart_pad "pids ${CHART_PIDS:-?}   peak cpu ${cpu_peak}%/mem ${mem_peak}" "$(( w - 43 ))")"
    frame+=$'\n'"$rule"$'\n'

    frame+=" $(chart_pad "cpu  ${CHART_CPU:-0}% of ${CHART_CORES:-?} cores" "$lw")$(series_spark CPU_SERIES "$spark_w")"$'\n'

    if [ "${CHART_MEM_MAX:-max}" = "max" ]; then
        mem_field="mem  $(human_bytes "${CHART_MEM:-0}")/unlimited"
        frame+=" $(chart_pad "$mem_field" "$lw")$(series_spark MEM_SERIES "$spark_w")"$'\n'
    else
        mem_pct="$(awk -v u="${CHART_MEM:-0}" -v l="${CHART_MEM_MAX}" 'BEGIN { printf "%.1f", (l + 0 > 0) ? u * 100 / (l + 0) : 0 }')"
        mem_field="mem  $(human_bytes "${CHART_MEM:-0}")/$(human_bytes "${CHART_MEM_MAX}") (${mem_pct}%)"
        frame+=" $(chart_pad "$mem_field" "$lw")$(bar "$bar_w" "$mem_pct")"$'\n'
    fi

    frame+=" $(chart_pad "net  ${CHART_DOWN}$(human_bytes "${CHART_RX:-0}") ${CHART_UP}$(human_bytes "${CHART_TX:-0}")" "$lw")"
    frame+="rx $(series_spark RX_SERIES "$half_w") tx $(series_spark TX_SERIES "$half_w")"$'\n'

    frame+=" $(chart_pad "$tok_disp" "$(( w - 2 ))")"$'\n'

    frame+=$'\n'"$(printf 'destinations  this cycle: %d   total: %d   targets: %d' "$cycle_hits" "$hits" "${#DEST_LIST[@]}")"$'\n'

    i=0
    while [ "$i" -lt "${#DEST_LIST[@]}" ]; do
        ranked+=("$(printf '%s\t%s\t%s' "${DEST_LAST[$i]}" "${DEST_TOTAL[$i]}" "${DEST_LIST[$i]}")")
        i=$(( i + 1 ))
    done
    local tab
    tab=$'\t'
    if [ "${#ranked[@]}" -eq 0 ]; then
        frame+=$'\n'"    (nothing requested since the monitor started)"$'\n'
    else
        while IFS=$'\t' read -r n rest dest && [ "$shown" -lt "$rows" ]; do
            frame+=" $(chart_pad "$(printf 'x%-4s %s' "$rest" "$dest")" "$(( w - 2 ))")"$'\n'
            shown=$(( shown + 1 ))
        done < <(printf '%s\n' "${ranked[@]}" | sort -t$'\t' -k1,1nr -k2,2nr)
        [ "${#ranked[@]}" -gt "$rows" ] &&\
            frame+=" $(printf '... %d more destination(s) — the line view shows them all' "$(( ${#ranked[@]} - rows ))")"$'\n'
    fi

    line="Ctrl-C to stop ${CHART_MID} every ${interval}s"
    [ "$w" -ge 80 ] &&\
        line+=" ${CHART_MID} -i 5 for a calmer chart ${CHART_MID} --no-chart for the line view"
    line="$(chart_pad "$line" "$(( w - 1 ))")"
    if [ "${#ranked[@]}" -eq 0 ] || [ "${#ranked[@]}" -le "$rows" ]; then
        frame+="$line"$'\n'
    else
        frame+=$'\n'"$line"$'\n'
    fi

    printf '\e[H\e[2J%s\e[K' "$frame"
}

monitor_screen_on() {
    printf '\e[?1049h\e[?25l'
    CHART_ACTIVE="yes"
}

monitor_screen_off() {
    [ "${CHART_ACTIVE:-no}" = "yes" ] || return 0
    CHART_ACTIVE="no"
    printf '\e[?25h\e[?1049l'
}

sole_running_container() {
    local names count
    names="$(pia_ps --filter status=running | cut -f2 | sed 's|^/||')"
    count="$(printf '%s\n' "$names" | grep -c . || true)"
    if [ "${count:-0}" -eq 1 ]; then
        printf '%s\n' "$names"
    fi
}

cmd_sh() {
    local name=""

    while [[ $# -gt 0 ]]; do
        case "$1" in
            -h|--help)
                echo "Usage: $(basename "$0") sh [NAME]"
                echo ""
                echo "Open an interactive bash shell in a running agent container."
                echo ""
                echo "If NAME is omitted and exactly one agent container is running,"
                echo "that container is used. To run a single command instead, use"
                echo "'$(basename "$0") exec [NAME] [CMD]'."
                exit 0 ;;
            *)
                if [ -z "$name" ]; then
                    name="$1"
                    shift
                else
                    log_error "Unexpected argument: $1"
                    log_error "Run '$(basename "$0") sh --help' for usage."
                    exit 1
                fi ;;
        esac
    done

    name="$(ensure_prefix "$name")"

    if [ -z "$name" ]; then
        name="$(sole_running_container)"
        if [ -n "$name" ]; then
            log_info "Using the only running container: ${name}"
        else
            log_error "Please provide a container name."
            log_error "Run '$(basename "$0") list' to see containers, or 'sh --help' for usage."
            exit 1
        fi
    fi

    if ! container_exists "$name"; then
        log_error "Container '${name}' does not exist."
        exit 1
    fi

    if ! container_is_running "$name"; then
        log_error "Container '${name}' is not running. Start it with 'pia run ${name}'."
        exit 1
    fi
    warn_dind_dead "$name"

    local exec_args
    exec_args="$(exec_tty_args)"
    local name_args
    name_args="$(exec_name_args "$name")"
    local flag_args
    flag_args="$(exec_flag_args "$name")"
    log_cmd "docker exec ${exec_args} ${name_args} ${flag_args} ${name} /bin/bash"
    exec docker exec ${exec_args} ${name_args} ${flag_args} "$name" /bin/bash
}

cmd_dindlog() {
    local name=""

    while [[ $# -gt 0 ]]; do
        case "$1" in
            -h|--help)
                echo "Usage: $(basename "$0") dindlog [NAME]"
                echo ""
                echo "Show the nested-container guard log of an agent's throwaway Docker"
                echo "daemon — the refusal reasons behind opaque 'runc did not terminate"
                echo "successfully' errors from nested 'docker run' calls."
                echo ""
                echo "A daemon that self-terminated via the guard's kill switch (opts-volume"
                echo "refusal) shows as not running; recreate it with 'pia restart'."
                exit 0 ;;
            *)
                if [ -z "$name" ]; then
                    name="$1"
                fi
                shift ;;
        esac
    done

    name="$(ensure_prefix "$name")"

    if [ -z "$name" ]; then
        log_error "Please provide a container name."
        log_error "Run '$(basename "$0") dindlog --help' for usage."
        exit 1
    fi

    local dind
    dind="$(dind_name_for "$name")"

    if ! container_exists "$dind"; then
        log_error "No throwaway daemon for '${name}' — was it started with --docker?"
        exit 1
    fi

    log_cmd "docker exec ${dind} cat /var/log/pia-dind-guard.log"
    if container_is_running "$dind"; then
        docker exec "$dind" cat /var/log/pia-dind-guard.log 2>/dev/null \
            || echo "(guard log is empty — no refusals yet)"
    else
        docker cp "${dind}:/var/log/pia-dind-guard.log" - 2>/dev/null | tar -xO 2>/dev/null \
            || echo "(guard log is empty or unreadable — daemon is stopped)"
    fi
}

cmd_monitor() {
    local name="" interval="" mode="cycle" chart=""

    while [[ $# -gt 0 ]]; do
        case "$1" in
            -h|--help)
                echo "Usage: $(basename "$0") monitor [NAME] [OPTIONS]"
                echo ""
                echo "Watch a running agent container: request destinations (TLS SNI hostnames"
                echo "and full cleartext HTTP URLs) plus CPU, memory, pids, net I/O and the"
                echo "agent's LLM token usage across all sessions stored in the container (in/out,"
                echo "and cost when the provider reports one)."
                echo ""
                echo "On a terminal the sample is drawn as a chart dashboard (sparklines for"
                echo "cpu/net history, a gauge for memory, the current pids in the header, a"
                echo "ranked destination pane) that redraws one frame per sample. Piped or"
                echo "redirected, it prints the line view instead: destinations, then one resource"
                echo "line per sample."
                echo ""
                echo "Output goes to the terminal only — no log files are written by the monitor."
                echo "For the full request history since container creation, use 'urls'."
                echo "Press Ctrl-C to stop."
                echo ""
                echo "Options:"
                echo "  -i, --interval <sec>  Seconds per sample cycle (default: 1); with --raw"
                echo "                        it is the length of one capture chunk (default: 5)."
                echo "                        '-i 5' makes for a calmer chart."
                echo "      --raw             Stream destinations continuously, no resource summary"
                echo "      --chart           Draw the dashboard even when stdout is not a terminal"
                echo "                        (the escape codes then go into the pipe too — mostly"
                echo "                        for testing it; charts need cycle mode, not --raw)"
                echo "      --no-chart        The line view, even on a terminal"
                echo ""
                echo "Notes:"
                echo "  * HTTPS hides the URL path — only the hostname (SNI) is visible. Full"
                echo "    URLs are shown for cleartext HTTP (the local proxy servers, etc.)."
                echo "  * NAME may be omitted when exactly one container is running."
                echo "  * Ctrl-C, or the container stopping, also stops the capture inside"
                echo "    the container — nothing is left running behind us."
                echo "  * The dashboard uses the alternate screen, so the terminal is exactly as"
                echo "    it was afterwards; the sparklines live in memory and end with the monitor."
                exit 0 ;;
            -i|--interval)
                shift
                if [ $# -eq 0 ] || [[ "$1" == -* ]]; then
                    log_error "Option '--interval' requires a value (seconds)."
                    log_error "Run '$(basename "$0") monitor --help' for usage."
                    exit 1
                fi
                interval="$1" ;;
            --raw)
                mode="raw" ;;
            --chart)
                chart="yes" ;;
            --no-chart)
                chart="no" ;;
            *)
                if [ -z "$name" ]; then
                    name="$1"
                else
                    log_error "Unexpected argument: $1"
                    log_error "Run '$(basename "$0") monitor --help' for usage."
                    exit 1
                fi ;;
        esac
        shift
    done

    if [ -z "$interval" ]; then
        if [ "$mode" = "raw" ]; then
            interval="$MONITOR_RAW_CHUNK"
        else
            interval="$MONITOR_CYCLE_SECONDS"
        fi
    fi

    if ! [[ "$interval" =~ ^[0-9]+$ ]] || [ "$interval" -lt 1 ]; then
        log_error "Interval must be a whole number of seconds (got '${interval}')."
        exit 1
    fi

    if [ "$mode" = "raw" ]; then
        if [ "$chart" = "yes" ]; then
            log_error "--chart needs cycle mode: --raw streams destinations and has no sample to chart."
            log_error "Drop --raw, or drop --chart."
            exit 1
        fi
        chart="no"
    elif [ -z "$chart" ]; then
        [ -t 1 ] && chart="yes" || chart="no"
    fi

    name="$(ensure_prefix "$name")"

    if [ -z "$name" ]; then
        name="$(sole_running_container)"
        if [ -n "$name" ]; then
            log_info "Using the only running container: ${name}"
        else
            log_error "Please provide a container name."
            log_error "Run '$(basename "$0") list' to see containers, or 'monitor --help' for usage."
            exit 1
        fi
    fi

    if ! container_exists "$name"; then
        log_error "Container '${name}' does not exist."
        exit 1
    fi

    if ! container_is_running "$name"; then
        log_error "Container '${name}' is not running. Start it with 'pia run ${name}'."
        exit 1
    fi

    log_cmd "docker exec ${name} sh -c 'command -v pia-monitor'"
    if ! docker exec "$name" sh -c 'command -v pia-monitor > /dev/null 2>&1'; then
        log_error "The image used by '${name}' has no 'pia-monitor' helper."
        log_error "Rebuild it (bash scripts/build-docker.sh), then recreate the container"
        log_error "with 'pia restart ${name}'."
        exit 1
    fi

    trap 'monitor_screen_off || true; printf "\n" 2>/dev/null || true; log_info "Monitor stopped."; exit 0' HUP INT TERM PIPE
    trap "monitor_screen_off; monitor_stop_sampler '$name'" EXIT

    local sampler_mode="$mode" sampler_seconds="$interval"
    if [ "$mode" = "raw" ]; then
        log_info "Streaming destinations from '${name}' — Ctrl-C to stop."
    elif [ "$chart" = "yes" ]; then
        log_info "Monitoring '${name}' — dashboard, one frame every ${interval}s. Ctrl-C to stop."
    else
        log_info "Monitoring '${name}' — destinations every cycle, resources every ${interval}s. Ctrl-C to stop."
    fi
    if [ "$chart" != "yes" ]; then
        log_info "Legend: 'TLS host (ip)' = HTTPS peer, path stays encrypted · 'HTTP <method> <url>' = cleartext request"
    fi

    if [ "$chart" = "yes" ]; then
        chart_init
        chart_term_size
        CHART_STARTED_EPOCH="$(monitor_start_epoch "$name")"
        CHART_SAMPLES=0
        monitor_screen_on
    fi

    local rc=0 cycle_out=""
    while container_is_running "$name"; do
        rc=0
        if [ "$chart" = "yes" ]; then
            cycle_out="$(docker exec "$name" pia-monitor cycle "$interval" stats)" || rc=$?
            if [ "$rc" -eq 0 ] && ! monitor_ingest "$cycle_out"; then
                chart="no"
                monitor_screen_off
                log_warn "The image used by '${name}' has no chart sample line — using the line view."
                log_warn "Rebuild it (bash scripts/build-docker.sh), then 'pia restart ${name}' for charts."
                printf '%s\n' "$cycle_out"
            elif [ "$rc" -eq 0 ]; then
                monitor_dashboard "$name" "$interval"
            fi
        else
            docker exec "$name" pia-monitor "$sampler_mode" "$sampler_seconds" || rc=$?
        fi
        if [ "$rc" -ne 0 ] && container_is_running "$name"; then
            monitor_screen_off
            log_warn "Monitor stopped — the sampler exited with code ${rc}."
            exit 1
        fi
    done

    monitor_screen_off
    log_warn "Container '${name}' is no longer running — monitor ended."
}

cmd_urls() {
    local name="" all=""

    while [[ $# -gt 0 ]]; do
        case "$1" in
            -h|--help)
                echo "Usage: $(basename "$0") urls [NAME] [OPTIONS]"
                echo ""
                echo "List every destination (TLS SNI hostnames) and cleartext HTTP URL the"
                echo "container has called since it was created, with first-seen time and"
                echo "hit count per destination."
                echo ""
                echo "The container's entrypoint keeps a small tshark logger running from"
                echo "the moment it is created, so the history covers the container's whole"
                echo "life — it survives 'pia stop' and 'pia run', and is lost only when the"
                echo "container is removed. HTTPS hides the URL path: for https:// requests"
                echo "only the hostname (SNI) is visible in the clear."
                echo ""
                echo "Options:"
                echo "  -a, --all   Every logged request in order, no aggregation"
                echo ""
                echo "Notes:"
                echo "  * NAME may be omitted when exactly one container is running."
                echo "  * The log lives inside the container; the container must be running"
                echo "    (start it with 'pia run NAME' — the history is still there)."
                exit 0 ;;
            -a|--all)
                all="yes" ;;
            *)
                if [ -z "$name" ]; then
                    name="$1"
                else
                    log_error "Unexpected argument: $1"
                    log_error "Run '$(basename "$0") urls --help' for usage."
                    exit 1
                fi ;;
        esac
        shift
    done

    name="$(ensure_prefix "$name")"

    if [ -z "$name" ]; then
        name="$(sole_running_container)"
        if [ -n "$name" ]; then
            log_info "Using the only running container: ${name}"
        else
            log_error "Please provide a container name."
            log_error "Run '$(basename "$0") list' to see containers, or 'urls --help' for usage."
            exit 1
        fi
    fi

    if ! container_exists "$name"; then
        log_error "Container '${name}' does not exist."
        exit 1
    fi

    if ! container_is_running "$name"; then
        log_error "Container '${name}' is not running. Start it with 'pia run ${name}'."
        exit 1
    fi
    warn_dind_dead "$name"

    log_cmd "docker exec ${name} sh -c 'command -v pia-monitor'"
    if ! docker exec "$name" sh -c 'command -v pia-monitor > /dev/null 2>&1'; then
        log_error "The image used by '${name}' has no 'pia-monitor' helper."
        log_error "Rebuild it (bash scripts/build-docker.sh), then recreate the container"
        log_error "with 'pia restart ${name}'."
        exit 1
    fi

    if [ -n "$all" ]; then
        log_cmd "docker exec ${name} pia-monitor urls all"
        exec docker exec "$name" pia-monitor urls all
    fi
    log_cmd "docker exec ${name} pia-monitor urls"
    exec docker exec "$name" pia-monitor urls
}

cmd_ask() {
    local name=""
    local prompt_parts=()
    local ask_docker_mode=""
    local ask_mount=""

    MOUNT_DIR=""
    SSH_FLAG=""
    DOCKER_MODE=""

    while [[ $# -gt 0 ]]; do
        case "$1" in
            -h|--help)
                echo "Usage: $(basename "$0") ask [NAME] [OPTIONS] [PROMPT...]"
                echo ""
                echo "Run a one-shot non-interactive pi prompt (pi --print)."
                echo ""
                echo "The first argument is the container NAME only if such a"
                echo "container exists. If it does not: a lone first argument is"
                echo "the prompt of an ephemeral ask, and one followed by more"
                echo "prompt words is reported as a missing container rather than"
                echo "swallowed into the prompt — so quote the prompt."
                echo "With NAME the prompt runs inside that container; if it is"
                echo "stopped it is started and stopped again afterwards."
                echo "Without NAME an ephemeral container is created and removed."
                echo ""
                echo "Options:"
                echo "  --docker        Run the prompt against a throwaway sibling"
                echo "                  Docker daemon (same isolation as 'pia run --docker')"
                echo "  --docker-mount  ... and (ephemeral asks only) let that daemon"
                echo "                  see the '-m' workspace, so nested bind mounts work"
                echo "  -m, --mount <dir>  Host directory to mount as /workspace in"
                echo "                  an ephemeral ask; a named container already"
                echo "                  has its own workspace (recreate it instead)"
                echo "  --docker-host REFUSED: unattended sessions never get the"
                echo "                  host Docker socket (host-root-equivalent)"
                exit 0 ;;
            --docker)
                ask_docker_mode="dind"
                shift ;;
            --docker=*)
                log_error "Option '--docker=…' no longer exists: use '--docker', '--docker-mount' or '--docker-host'."
                exit 1 ;;
            --docker-mount)
                ask_docker_mode="dind-mount"
                shift ;;
            --docker-host)
                log_error "Refusing '--docker-host' for 'pia ask': an unattended"
                log_error "session with the host Docker socket is host-root-equivalent"
                log_error "and nobody is watching it. Use '--docker' (throwaway"
                log_error "daemon), or 'pia run' for an interactive socket session."
                exit 1 ;;
            -m|--mount)
                if [ $# -lt 2 ]; then
                    log_error "Option '$1' requires a value."
                    exit 1
                fi
                ask_mount="$2"
                shift 2 ;;
            *)
                if [ -z "$name" ]; then
                    name="$1"
                else
                    prompt_parts+=("$1")
                fi
                shift ;;
        esac
    done

    if [ ${#prompt_parts[@]} -eq 0 ] && [ -n "$name" ] && ! container_exists "$(ensure_prefix "$name")"; then
        prompt_parts=("$name")
        name=""
    fi

    if [ ${#prompt_parts[@]} -eq 0 ]; then
        log_error "Please provide a prompt."
        log_error "Run '$(basename "$0") ask --help' for usage."
        exit 1
    fi
    local prompt="${prompt_parts[*]}"

    DOCKER_MODE="$ask_docker_mode"
    validate_docker_mode "$DOCKER_MODE" || exit 1

    local ephemeral=""
    if [ -z "$name" ]; then
        name="$(generate_random_name)"
        ephemeral="yes"
    else
        name="$(ensure_prefix "$name")"
    fi

    if [ -z "$ephemeral" ] && ! container_exists "$name"; then
        log_error "Container '${name}' does not exist."
        log_error "Use 'pia run ${name}' first, or omit NAME for a one-shot container."
        exit 1
    fi

    DIND_WS=""
    if [ -n "$ask_mount" ] && [ -z "$ephemeral" ]; then
        log_error "Container '${name}' already has its own workspace — '-m' would be ignored."
        log_error "Recreate it instead: 'pia restart <NAME> -m <dir> --docker-mount'."
        exit 1
    fi
    if [ -n "$ask_mount" ]; then
        MOUNT_DIR="$ask_mount"
        validate_mount_dir || exit 1
    fi
    if [ "${DOCKER_MODE:-}" = "dind-mount" ] && [ -n "$ephemeral" ]; then
        DIND_WS="$(resolve_dind_workspace)" || exit 1
        dind_mount_banner "$name" "$DIND_WS"
    fi

    if [ -n "$ephemeral" ] && ! docker image inspect "$IMAGE_NAME" > /dev/null 2>&1; then
        log_error "Image '${IMAGE_NAME}' not found."
        log_error "Build it first: cd ../docker && ./build-docker.sh"
        exit 1
    fi

    local started_by_us=""
    if [ -n "$ephemeral" ]; then
        log_info "Creating one-shot container '${name}'..."
        prepare_agent_network || exit 1
        if dind_mode_active; then
            start_dind_sibling "$name" "$DIND_WS" || exit 1
        fi
        local docker_args=()
        while IFS= read -r arg; do
            docker_args+=("$arg")
        done < <(build_docker_args "$name")
        log_cmd "docker run -d ${docker_args[*]}"
        if ! docker run -d "${docker_args[@]}" > /dev/null; then
            if dind_mode_active; then remove_dind_siblings "$name"; fi
            log_error "Failed to create container '${name}'."
            exit 1
        fi
        wait_running "$name" || log_warn "Container '${name}' did not report running — trying anyway."
    elif ! container_is_running "$name"; then
        log_info "Starting stopped container '${name}'..."
        log_cmd "docker start ${name}"
        if ! docker start "$name" > /dev/null 2>&1; then
            log_error "Failed to start container '${name}'."
            exit 1
        fi
        started_by_us="yes"
    fi

    if dind_mode_active; then
        ensure_dind_siblings_started "$name"
    fi

    local id
    id="$(container_id "$name")"
    if [ -z "$id" ]; then
        log_error "Container '${name}' disappeared before the session could run."
        exit 1
    fi

    local ask_cleanup="true"
    if [ -n "$ephemeral" ]; then
        ask_cleanup="docker rm -f '$id' > /dev/null 2>&1; remove_dind_siblings '$name'"
    elif [ -n "$started_by_us" ]; then
        ask_cleanup="docker stop '$id' > /dev/null 2>&1; stop_dind_siblings '$name'"
    fi

    warn_dind_dead "$name"
    warn_ssh_forward "$name"
    local name_args
    name_args="$(exec_name_args "$id")"
    local flag_args
    flag_args="$(exec_flag_args "$name")"
    log_cmd "docker exec ${name_args} ${flag_args} ${name} pi --print <prompt>"
    local rc=0
    trap_session_signals "$ask_cleanup"
    docker exec ${name_args} ${flag_args} "$id" pi --print "$prompt" || rc=$?
    trap - HUP INT TERM

    if [ -n "$ephemeral" ]; then
        log_cmd "docker rm -f ${name}"
        docker rm -f "$id" > /dev/null 2>&1
        remove_dind_siblings "$name"
    elif [ -n "$started_by_us" ] && container_is_running "$id"; then
        log_cmd "docker stop ${name}"
        docker stop "$id" > /dev/null 2>&1
        stop_dind_siblings "$name"
    fi

    exit $rc
}

cmd_clean() {
    local extra=""
    while [[ $# -gt 0 ]]; do
        case "$1" in
            -h|--help)
                echo "Usage: $(basename "$0") clean"
                echo ""
                echo "Removes every stopped agent container."
                echo ""
                echo "Takes no arguments. Kept containers (pia-keep-*) are never removed;"
                echo "to remove a single container use: $(basename "$0") rm <NAME>"
                exit 0 ;;
            *)
                if [ -z "$extra" ]; then
                    extra="$1"
                fi
                shift ;;
        esac
    done

    if [ -n "$extra" ]; then
        log_error "'clean' does not take arguments (got '${extra}')."
        log_error "It always removes every stopped agent container; for one container use 'pia rm <NAME>'."
        exit 1
    fi

    log_info "Removing all stopped agent containers..."
    local count=0

    while IFS= read -r name; do
        if [ -z "$name" ]; then continue; fi
        if [[ "$name" == ${KEEP_PREFIX}* ]]; then
            log_info "Skipping protected container '${name}'."
            continue
        fi
        log_info "Removing stopped container '${name}'..."
        log_cmd "docker rm ${name}"
        docker rm "$name" > /dev/null 2>&1 || true
        count=$((count + 1))
    done < <(pia_ps --filter "status=exited" | cut -f2)

    local parent
    while IFS=$'\t' read -r id name state created; do
        if [ -z "$id" ]; then continue; fi
        if [[ "$name" == ${KEEP_PREFIX}* ]]; then
            log_info "Skipping protected container '${name}'."
            continue
        fi
        parent="$(docker container inspect -f '{{ index .Config.Labels "pia-parent" }}' "$name" 2>/dev/null)"
        if [ -n "$parent" ] && container_is_running "$parent"; then
            log_info "Skipping daemon '${name}' — its agent '${parent}' is still running."
            continue
        fi
        log_info "Removing stopped daemon container '${name}'..."
        log_cmd "docker rm -f -v ${name}"
        docker rm -f -v "$name" > /dev/null 2>&1 || true
        count=$((count + 1))
    done < <(pia_ps_all --filter "status=exited" --filter "label=pia-role=dind")

    while IFS= read -r name; do
        [ -n "$name" ] || continue
        parent="$(docker container inspect -f '{{ index .Config.Labels "pia-parent" }}' "$name" 2>/dev/null)"
        if [ -n "$parent" ] && container_exists "$parent"; then
            continue
        fi
        log_info "Removing orphaned forwarder '${name}'..."
        log_cmd "docker rm -f -v ${name}"
        docker rm -f -v "$name" > /dev/null 2>&1 || true
        count=$((count + 1))
    done < <(docker ps -a --filter "label=pia-role=portfwd" --format '{{.Names}}' 2>/dev/null)

    if [ $count -eq 0 ]; then
        log_info "No stopped agent containers to remove."
    else
        log_info "Removed ${count} stopped container(s)."
    fi
}

cmd_keep() {
    local name=""
    local target=""

    while [[ $# -gt 0 ]]; do
        case "$1" in
            -h|--help)
                echo "Usage: $(basename "$0") keep [NAME] [SUFFIX]"
                echo ""
                echo "Protects a container from 'pia clean' by renaming it to pia-keep-*."
                echo ""
                echo "Without SUFFIX, 'pia-zzz' is renamed to 'pia-keep-zzz'."
                echo "With SUFFIX, the container is renamed to 'pia-keep-<SUFFIX>'."
                echo "Works on running and stopped containers."
                exit 0 ;;
            *)
                if [ -z "$name" ]; then
                    name="$1"
                elif [ -z "$target" ]; then
                    target="$1"
                fi
                shift ;;
        esac
    done

    if [ -z "$name" ]; then
        log_error "Please provide a container name."
        log_error "Run '$(basename "$0") keep --help' for usage."
        exit 1
    fi

    name="$(ensure_prefix "$name")"

    if ! container_exists "$name" && [[ "$name" != ${KEEP_PREFIX}* ]]; then
        if container_exists "$(add_keep "$name")"; then
            name="$(add_keep "$name")"
        fi
    fi

    if ! container_exists "$name"; then
        log_error "Container '${name}' does not exist."
        exit 1
    fi

    local new_name
    if [ -n "$target" ]; then
        new_name="$(to_keep_name "$target")"
    elif [[ "$name" == ${KEEP_PREFIX}* ]]; then
        log_info "Container '${name}' is already kept."
        exit 0
    else
        new_name="$(add_keep "$name")"
    fi

    do_rename "$name" "$new_name"
}

cmd_unkeep() {
    local name=""

    while [[ $# -gt 0 ]]; do
        case "$1" in
            -h|--help)
                echo "Usage: $(basename "$0") unkeep [NAME]"
                echo ""
                echo "Removes the keep protection from a container,"
                echo "renaming it from pia-keep-* back to pia-*."
                echo ""
                echo "Accepts 'zzz', 'pia-zzz', or 'pia-keep-zzz' — all resolve to the kept container."
                exit 0 ;;
            *)
                if [ -z "$name" ]; then
                    name="$1"
                fi
                shift ;;
        esac
    done

    if [ -z "$name" ]; then
        log_error "Please provide a container name."
        log_error "Run '$(basename "$0") unkeep --help' for usage."
        exit 1
    fi

    if [[ "$name" != ${KEEP_PREFIX}* ]]; then
        name="$(ensure_prefix "$name")"
        if ! container_exists "$name" && container_exists "$(add_keep "$name")"; then
            name="$(add_keep "$name")"
        fi
    fi

    if ! container_exists "$name"; then
        log_error "Container '${name}' does not exist."
        exit 1
    fi

    if [[ "$name" != ${KEEP_PREFIX}* ]]; then
        log_error "Container '${name}' is not kept. Nothing to unkeep."
        exit 1
    fi

    do_rename "$name" "$(strip_keep "$name")"
}

cmd_rename() {
    local name=""
    local new_name=""

    while [[ $# -gt 0 ]]; do
        case "$1" in
            -h|--help)
                echo "Usage: $(basename "$0") rename [NAME] [NEW]"
                echo ""
                echo "Renames a container."
                echo ""
                echo "Both names get the 'pia-' prefix automatically unless they"
                echo "already start with 'pia-' or 'pia-keep-'."
                echo "Works on running and stopped containers."
                exit 0 ;;
            *)
                if [ -z "$name" ]; then
                    name="$1"
                elif [ -z "$new_name" ]; then
                    new_name="$1"
                fi
                shift ;;
        esac
    done

    if [ -z "$name" ] || [ -z "$new_name" ]; then
        log_error "Please provide the current name and the new name."
        log_error "Run '$(basename "$0") rename --help' for usage."
        exit 1
    fi

    name="$(ensure_prefix "$name")"
    if [[ "$new_name" != ${KEEP_PREFIX}* ]]; then
        new_name="$(ensure_prefix "$new_name")"
    fi

    do_rename "$name" "$new_name"
}


DOCTOR_FINDINGS=0

DOCTOR_INFERENCE_NAME="llm-proxy"

container_on_network() {
    local name="$1" mode
    mode="$(docker container inspect -f '{{.HostConfig.NetworkMode}}' "$name" 2>/dev/null)"
    case "$mode" in
        container:*) name="${mode#container:}" ;;
    esac
    docker container inspect -f '{{with index .NetworkSettings.Networks "'"$NETWORK_NAME"'"}}yes{{end}}' \
        "$name" 2>/dev/null | grep -qx yes
}

doctor_finding() {
    log_error "$*"
    DOCTOR_FINDINGS=$((DOCTOR_FINDINGS + 1))
}

doctor_network() {
    local observed name

    observed="$(pia_network_subnet)"
    if [ -z "$observed" ]; then
        doctor_finding "Network '${NETWORK_NAME}' does not exist — 'pia doctor fix network'."
    elif [ "$observed" != "$NETWORK_SUBNET" ]; then
        doctor_finding "Network '${NETWORK_NAME}' is on ${observed}, PIA_NETWORK_SUBNET says ${NETWORK_SUBNET} — 'pia doctor fix network'."
    fi

    if [ -n "$observed" ] && ! pia_network_members | tr ' ' '\n' | grep -qx "$DOCTOR_INFERENCE_NAME"; then
        doctor_finding "No container named '${DOCTOR_INFERENCE_NAME}' is on '${NETWORK_NAME}' — an agent cannot resolve inference: 'docker network connect ${NETWORK_NAME} ${DOCTOR_INFERENCE_NAME}', or servers/llm-proxy/scripts/run-docker.sh if it is not running."
    fi

    while IFS= read -r name; do
        [ -n "$name" ] || continue
        dind_fence_present "$name" \
            || doctor_finding "Daemon '${name}' has no nested-container fence — 'pia doctor fix network'."
    done < <(docker ps --filter "label=pia-role=dind" --format '{{.Names}}' 2>/dev/null)

    while IFS=$'\t' read -r _ name _; do
        [ -n "$name" ] || continue
        container_on_network "$name" \
            || doctor_finding "Container '${name}' is not on '${NETWORK_NAME}' — recreate it: 'pia rm ${name}' then 'pia run ${name} ...'."
    done < <(pia_ps --filter status=running)
}

doctor_exposure() {
    local name mount ssh mode dind runtime
    runtime="$(detect_dind_runtime)"
    while IFS=$'\t' read -r _ name _; do
        [ -n "$name" ] || continue
        { IFS= read -r mount; IFS= read -r ssh; IFS= read -r mode; } < <(container_run_config "$name")
        case "$mode" in
            socket) doctor_finding "Container '${name}' mounts the host Docker socket (--docker-host) — the agent is host-root-equivalent; recreate without '--docker-host' to remove the exposure." ;;
            dind-mount) doctor_finding "Container '${name}' exposes '${mount}' read-write to nested containers as root (--docker-mount); recreate without '--docker-mount' to remove the exposure." ;;
            dind)
                [ -n "$runtime" ] && continue
                dind="$(dind_siblings_for "$name" | head -1)"
                { [ -n "$dind" ] && container_is_running "$dind"; } || continue
                doctor_finding "Container '${name}' runs nested containers through '${dind}' on plain runc — the daemon SHARES THE HOST KERNEL; recreate without '--docker'." ;;
        esac
    done < <(pia_ps --filter status=running)
}

doctor_ssh() {
    local name dead=""

    while IFS=$'\t' read -r _ name _; do
        [ -n "$name" ] || continue
        [ -n "$(container_ssh_mount "$name")" ] || continue
        ssh_forward_alive "$name" && continue
        doctor_finding "Container '${name}' has a dead ssh-agent forward — ssh and git-over-ssh will fail: 'pia doctor fix ssh'."
        dead="yes"
    done < <(pia_ps --filter status=running)

    [ -n "$dead" ] || return 0
    if [ -z "${SSH_AUTH_SOCK:-}" ] || ! ssh_agent_alive "${SSH_AUTH_SOCK}"; then
        doctor_finding "No ssh-agent answers on the host (${SSH_AUTH_SOCK:-SSH_AUTH_SOCK is not set}) — 'pia doctor fix ssh' will fail until one does."
    fi
}

doctor_dind() {
    local name dind mode

    while IFS=$'\t' read -r _ name _; do
        [ -n "$name" ] || continue
        { IFS= read -r _; IFS= read -r _; IFS= read -r mode; } < <(container_run_config "$name")
        case "$mode" in
            dind|dind-mount) ;;
            *) continue ;;
        esac
        dind="$(dind_siblings_for "$name" | head -1)"
        [ -n "$dind" ] || continue
        if ! container_is_running "$dind"; then
            doctor_finding "Daemon '${dind}' is stopped while '${name}' runs — nested docker and the agent's network are dead: 'pia doctor fix dind'."
        elif ! dind_api_answering "$dind"; then
            doctor_finding "Daemon '${dind}' is running but its API is not answering — nested docker is dead: 'pia doctor fix dind'."
        fi
    done < <(pia_ps --filter status=running)
}

doctor_guard() {
    local name dind

    while IFS=$'\t' read -r _ name _; do
        [ -n "$name" ] || continue
        dind="$(dind_siblings_for "$name" | head -1)"
        { [ -n "$dind" ] && container_is_running "$dind"; } || continue
        dind_guard_current "$dind" && continue
        doctor_finding "Daemon '${dind}' does not carry the current guard policy — 'pia doctor fix guard' recreates it (every image inside is lost) and rebuilds '${name}' (filesystem reset; the pi conversation carries over)."
    done < <(pia_ps --filter status=running)
}

doctor_docker_socket() {
    local name mode sock

    while IFS=$'\t' read -r _ name _; do
        [ -n "$name" ] || continue
        { IFS= read -r _; IFS= read -r _; IFS= read -r mode; } < <(container_run_config "$name")
        [ "$mode" = "socket" ] || continue
        sock="$(docker container inspect -f '{{range .Mounts}}{{if eq .Destination "/var/run/docker.sock"}}{{.Source}}{{end}}{{end}}' "$name" 2>/dev/null)"
        [ -n "$sock" ] && [ ! -e "$sock" ] || continue
        doctor_finding "Container '${name}' mounts Docker socket '${sock}', which no longer exists — Docker is dead inside it: recreate it with DOCKER_SOCKET pointing at the real socket, or without '--docker-host'."
    done < <(pia_ps --filter status=running)
}

doctor_runtime() {
    [ -n "$(detect_dind_runtime)" ] && return 0
    doctor_finding "No sandboxed container runtime exists on this host — throwaway daemons run on the plain runtime and SHARE THE HOST KERNEL: install a sandboxed runtime, or run untrusted workloads without '--docker'."
}

doctor_fix_network() {
    local observed members name

    observed="$(pia_network_subnet)"
    if [ "$observed" = "$NETWORK_SUBNET" ]; then
        log_info "Network '${NETWORK_NAME}' is already on ${NETWORK_SUBNET}."
    elif [ -z "$observed" ]; then
        ensure_pia_network || return 1
        log_info "Created network '${NETWORK_NAME}' on ${NETWORK_SUBNET}."
    else
        members="$(pia_network_members)"
        log_info "Rebuilding '${NETWORK_NAME}' on ${NETWORK_SUBNET}; moving: ${members:-nothing}"
        for name in $members; do
            if ! docker network disconnect "$NETWORK_NAME" "$name" > /dev/null 2>&1; then
                log_error "Cannot disconnect '${name}' — it may hold no other network. Stop it and run this again."
                return 1
            fi
        done
        if ! docker network rm "$NETWORK_NAME" > /dev/null 2>&1; then
            log_error "Cannot remove network '${NETWORK_NAME}'."
            return 1
        fi
        ensure_pia_network || return 1
        for name in $members; do
            if ! docker network connect "$NETWORK_NAME" "$name" > /dev/null 2>&1; then
                log_error "Cannot reconnect '${name}' to '${NETWORK_NAME}'."
                return 1
            fi
        done
    fi

    for name in $(docker ps --filter "label=pia-role=dind" --format '{{.Names}}' 2>/dev/null); do
        apply_dind_fence "$name" || return 1
    done
}

doctor_fix_ssh() {
    local name rc=0 affected=()

    if [ -z "${SSH_AUTH_SOCK:-}" ] || ! ssh_agent_alive "${SSH_AUTH_SOCK}"; then
        log_error "No ssh-agent answers on the host (${SSH_AUTH_SOCK:-SSH_AUTH_SOCK is not set}) — nothing was touched."
        log_error "Bring an agent up on the host first: SSH_AUTH_SOCK=\$SSH_AUTH_SOCK ssh-add -l"
        return 1
    fi
    if ! docker image inspect "$IMAGE_NAME" > /dev/null 2>&1; then
        log_error "Image '${IMAGE_NAME}' not found."
        log_error "Build it first: cd ../docker && ./build-docker.sh"
        return 1
    fi

    while IFS=$'\t' read -r _ name _; do
        [ -n "$name" ] || continue
        [ -n "$(container_ssh_mount "$name")" ] || continue
        ssh_forward_alive "$name" && continue
        affected+=("$name")
    done < <(pia_ps --filter status=running)

    if [ ${#affected[@]} -eq 0 ]; then
        log_info "Nothing to fix: no running session has a dead ssh forward."
        return 0
    fi

    log_info "About to re-bind the ssh forward of: ${affected[*]}"
    log_warn "Reset by the re-bind: each container's filesystem (packages, edits outside the mount)"
    log_warn "and any throwaway Docker daemon — images built inside it are lost. The pi conversation is carried over."

    for name in "${affected[@]}"; do
        if ! container_exists "$name"; then
            log_warn "Container '${name}' is gone — skipped."
            rc=1
            continue
        fi
        if [ -z "$(container_ssh_mount "$name")" ]; then
            log_warn "Container '${name}' no longer carries an ssh mount — skipped."
            continue
        fi
        MOUNT_DIR="" SSH_FLAG="yes" DOCKER_MODE="" ENV_SPECS=""
        if ! recreate_container "$name" ""; then
            log_error "Failed to re-bind '${name}'."
            rc=1
            continue
        fi
        log_info "Re-bound '${name}' — idle and ready; continue with: pia run ${name}"
    done
    return $rc
}

doctor_fix_dind() {
    local name dind rc=0 affected=()

    while IFS=$'\t' read -r _ name _; do
        [ -n "$name" ] || continue
        { IFS= read -r _; IFS= read -r _; IFS= read -r mode; } < <(container_run_config "$name")
        case "$mode" in
            dind|dind-mount) ;;
            *) continue ;;
        esac
        dind="$(dind_siblings_for "$name" | head -1)"
        [ -n "$dind" ] || continue
        if ! container_is_running "$dind" || ! dind_api_answering "$dind"; then
            affected+=("$name")
        fi
    done < <(pia_ps --filter status=running)

    if [ ${#affected[@]} -eq 0 ]; then
        log_info "Nothing to fix: every running session's daemon answers."
        return 0
    fi

    log_info "About to revive the daemons of: ${affected[*]}"
    log_warn "Each agent is then restarted: running processes die; container filesystems survive."

    for name in "${affected[@]}"; do
        if ! container_exists "$name"; then
            log_warn "Container '${name}' is gone — skipped."
            rc=1
            continue
        fi
        dind="$(dind_siblings_for "$name" | head -1)"
        if [ -z "$dind" ]; then
            log_warn "Daemon of '${name}' is gone — recreate the pair: 'pia restart ${name} --docker'."
            rc=1
            continue
        fi
        if ! container_is_running "$dind"; then
            log_info "Starting daemon '${dind}'..."
            if ! docker start "$dind" > /dev/null 2>&1; then
                log_error "Failed to start daemon '${dind}'."
                rc=1
                continue
            fi
        else
            log_info "Restarting daemon '${dind}'..."
            if ! docker restart "$dind" > /dev/null 2>&1; then
                log_error "Failed to restart daemon '${dind}'."
                rc=1
                continue
            fi
        fi
        if ! wait_dind_ready "$dind"; then
            log_error "Daemon '${dind}' did not become ready — see 'docker logs ${dind}'."
            rc=1
            continue
        fi
        if ! apply_dind_fence "$dind"; then
            log_error "Failed to fence daemon '${dind}'."
            rc=1
            continue
        fi
        log_info "Restarting agent '${name}'..."
        if ! docker restart "$name" > /dev/null 2>&1; then
            log_error "Failed to restart agent '${name}'."
            rc=1
            continue
        fi
        log_info "Revived daemon '${dind}' and restarted agent '${name}'."
    done
    return $rc
}

doctor_fix_guard() {
    local name dind rc=0 affected=()

    if ! docker image inspect "$IMAGE_NAME" > /dev/null 2>&1; then
        log_error "Image '${IMAGE_NAME}' not found."
        log_error "Build it first: cd ../docker && ./build-docker.sh"
        return 1
    fi

    while IFS=$'\t' read -r _ name _; do
        [ -n "$name" ] || continue
        dind="$(dind_siblings_for "$name" | head -1)"
        { [ -n "$dind" ] && container_is_running "$dind"; } || continue
        dind_guard_current "$dind" && continue
        affected+=("$name")
    done < <(pia_ps --filter status=running)

    if [ ${#affected[@]} -eq 0 ]; then
        log_info "Nothing to fix: every running daemon carries the current guard policy."
        return 0
    fi

    log_info "About to recreate the daemons of: ${affected[*]}"
    log_warn "Every image built inside those daemons is lost; each agent is recreated too —"
    log_warn "its filesystem is reset (packages, edits outside the mount) while the pi conversation carries over."

    for name in "${affected[@]}"; do
        if ! container_exists "$name"; then
            log_warn "Container '${name}' is gone — skipped."
            rc=1
            continue
        fi
        MOUNT_DIR="" SSH_FLAG="" DOCKER_MODE="" ENV_SPECS=""
        if ! recreate_container "$name" ""; then
            log_error "Failed to repair '${name}'."
            rc=1
            continue
        fi
        log_info "Rebuilt '${name}' and its daemon — idle and ready; continue with: pia run ${name}"
    done
    return $rc
}

doctor_ports() {
    local sidecar agent parent want have

    while IFS= read -r sidecar; do
        [ -n "$sidecar" ] || continue
        parent="$(docker container inspect -f '{{ index .Config.Labels "pia-parent" }}' "$sidecar" 2>/dev/null)"
        if [ -z "$parent" ] || ! container_exists "$parent"; then
            doctor_finding "Forwarder '${sidecar}' has no agent container — 'pia clean' removes it."
            continue
        fi
        if ! container_is_running "$parent"; then
            doctor_finding "Forwarder '${sidecar}' serves stopped agent '${parent}' — the forwarded host ports refuse until it runs again."
            continue
        fi
        portfwd_mux_alive "$parent" \
            || doctor_finding "Forwarder endpoint in '${parent}' is not answering — forwarded ports refuse: restart the session."
        want="$(portfwd_list_get "$parent" | cut -d: -f1 | sort -u)"
        have="$(docker port "$sidecar" 2>/dev/null | awk '{print $NF}' | cut -d: -f2 | sort -u)"
        [ "$want" = "$have" ] \
            || doctor_finding "Forwarder '${sidecar}' publishes [$(echo $have)] but declares [$(echo $want)] — re-run 'pia expose' for '${parent}'."
    done < <(docker ps -a --filter "label=pia-role=portfwd" --format '{{.Names}}' 2>/dev/null)
}

cmd_doctor() {
    if ! docker info > /dev/null 2>&1; then
        log_error "Cannot reach the Docker daemon — 'pia doctor' has nothing to report without it."
        exit 1
    fi
    case "${1:-}" in
        "")
            doctor_network
            doctor_exposure
            doctor_ssh
            doctor_dind
            doctor_guard
            doctor_docker_socket
            doctor_runtime
            doctor_ports
            if [ "$DOCTOR_FINDINGS" -gt 0 ]; then
                log_error "${DOCTOR_FINDINGS} finding(s) above."
                exit 1
            fi
            log_info "No findings: the network is healthy and no running session needs repair."
            ;;
        fix)
            case "${2:-}" in
                network) doctor_fix_network ;;
                ssh) doctor_fix_ssh ;;
                dind) doctor_fix_dind ;;
                guard) doctor_fix_guard ;;
                docker-socket)
                    log_error "Fix area 'docker-socket' is report-only: recreate the session with DOCKER_SOCKET pointing at the real socket, or without '--docker-host'."
                    exit 1 ;;
                runtime)
                    log_error "Fix area 'runtime' is report-only: install a sandboxed container runtime, or run untrusted workloads without '--docker'."
                    exit 1 ;;
                ports)
                    log_error "Fix area 'ports' is report-only: the repairs are existing commands — 'pia clean' removes orphaned forwarders, starting a stopped session serves its forwards again, and re-running 'pia expose' rebuilds the rest."
                    exit 1 ;;
                *)
                    log_error "Unknown fix area: ${2:-<none>}. Fixable: network, ssh, dind, guard. Report-only: docker-socket, runtime, ports."
                    exit 1 ;;
            esac ;;
        *)
            log_error "Unknown 'doctor' argument: $1"
            exit 1 ;;
    esac
}


cmd_resume() {
    local requested=""

    while [[ $# -gt 0 ]]; do
        case "$1" in
            -h|--help)
                echo "Usage: $(basename "$0") resume"
                echo ""
                echo "Starts the most recently stopped agent container and continues its last pi session."
                echo ""
                echo "This command takes no container name. To continue a specific"
                echo "container, use: $(basename "$0") run <NAME>"
                exit 0 ;;
            *)
                if [ -z "$requested" ]; then
                    requested="$1"
                fi
                shift ;;
        esac
    done

    if [ -n "$requested" ]; then
        log_error "'resume' does not take a container name (got '${requested}')."
        log_error "It always continues the most recently stopped container; to continue a specific one use 'pia run ${requested}'."
        exit 1
    fi

    log_info "Resuming the latest stopped agent container..."

    local name
    name=$(pia_last_stopped)

    if [ -z "$name" ]; then
        log_info "No stopped agent containers found to resume."
        exit 0
    fi

    if ! container_exists "$name"; then
        log_error "Container '${name}' does not exist."
        exit 1
    fi

    if container_is_running "$name"; then
        log_info "Container '${name}' is already running."
        warn_dind_dead "$name"
        exit 0
    fi

    log_info "Starting stopped container '${name}'..."
    ensure_dind_siblings_started "$name"
    local rc=0
    attach_session "$name" || rc=$?
    stop_dind_siblings "$name"
    exit $rc
}


###################################################################################################
# MAIN
###################################################################################################

if [ $# -eq 0 ]; then
    usage
    exit 1
fi

for arg in "$@"; do
    case "$arg" in
        -d|--debug)
            DEBUG_FLAG="yes"
            ;;
    esac
done

CLEAN_ARGS=()
for arg in "$@"; do
    case "$arg" in
        -d|--debug) ;;
        *) CLEAN_ARGS+=("$arg") ;;
    esac
done

COMMAND="${CLEAN_ARGS[0]}"
shift "${#CLEAN_ARGS[@]}"
set -- "${CLEAN_ARGS[@]:1}"

case "$COMMAND" in
    run)
        cmd_run "$@" ;;
    create)
        cmd_create "$@" ;;
    stop)
        cmd_stop "$@" ;;
    remove)
        cmd_rm "$@" ;;
    rm)
        cmd_rm "$@" ;;
    list)
        cmd_ls "$@" ;;
    ls)
        cmd_ls "$@" ;;
    clean)
        cmd_clean "$@" ;;
    resume)
        cmd_resume "$@" ;;
    rs)
        cmd_resume "$@" ;;
    restart)
        cmd_restart "$@" ;;
    ask)
        cmd_ask "$@" ;;
    exec)
        cmd_exec "$@" ;;
    sh)
        cmd_sh "$@" ;;
    shell)
        cmd_sh "$@" ;;
    monitor)
        cmd_monitor "$@" ;;
    dindlog)
        cmd_dindlog "$@" ;;
    urls)
        cmd_urls "$@" ;;
    keep)
        cmd_keep "$@" ;;
    unkeep)
        cmd_unkeep "$@" ;;
    rename)
        cmd_rename "$@" ;;
    expose)
        cmd_expose "$@" ;;
    unexpose)
        cmd_unexpose "$@" ;;
    doctor)
        cmd_doctor "$@" ;;
    -h|--help|help)
        usage ;;
    *)
        log_error "Unknown command: ${COMMAND}"
        log_error "Run '$(basename "$0") --help' for usage."
        exit 1 ;;
esac
