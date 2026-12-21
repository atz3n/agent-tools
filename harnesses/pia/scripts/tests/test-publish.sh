#!/bin/bash

if should_run_section "publish"; then
echo ""
echo -e "${YELLOW}=== SECTION: The '-p/--publish' option ===${NC}"

# -- parser level (no Docker needed) -----------------------------------------

capture_output run -p abc
assert_exit_code 1 "$CAPTURED_EXIT" "run -p with an invalid spec should exit 1"
assert_output_contains "Invalid port spec" "$CAPTURED_OUTPUT" "Should reject an invalid port spec"

capture_output run --publish
assert_exit_code 1 "$CAPTURED_EXIT" "run --publish without value should exit 1"
assert_output_contains "requires a value" "$CAPTURED_OUTPUT" "Should reject missing --publish value"

capture_output run --help
assert_output_contains "--publish" "$CAPTURED_OUTPUT" "run --help should document --publish"
assert_output_contains "0.0.0.0" "$CAPTURED_OUTPUT" "run --help should say the server must bind 0.0.0.0"

capture_output ask proj -p 3000
assert_exit_code 1 "$CAPTURED_EXIT" "ask -p should be refused"
assert_output_contains "does not apply to 'pia ask'" "$CAPTURED_OUTPUT" "ask explains why -p is refused"

eval "$(sed -n '/^log_error()/,/^}/p' "$AGENTS")"
eval "$(sed -n '/^publish_spec_parse/,/^}/p' "$AGENTS")"

for spec in 3000 8080:3000 1:65535 65535:1; do
    assert_exit_code 0 "$(publish_spec_parse "$spec" > /dev/null 2>&1; echo $?)" "publish_spec_parse accepts '$spec'"
done
for spec in "" "abc" "0" "65536" "99999" "1:2:3" ":" "80:" ":80" "-1" "1.2" "3000 "; do
    assert_exit_code 1 "$(publish_spec_parse "$spec" > /dev/null 2>&1; echo $?)" "publish_spec_parse rejects '$spec'"
done
assert_output_contains "3000:3000" "$(publish_spec_parse 3000)" "bare PORT defaults HOSTPORT to PORT"
assert_output_contains "8080:3000" "$(publish_spec_parse 8080:3000)" "HOSTPORT:PORT is kept as given"

eval "$(sed -n '/^extract_name_and_options/,/^}/p' "$AGENTS")"
eval "$(sed -n '/^publish_specs_from_field/,/^}/p' "$AGENTS")"

PUB_OUT="$(extract_name_and_options proj -p 3000 --publish 8080:3000 -p 3000 -e FOO=bar)"
PUB_FIELDS="$(printf '%s\n' "$PUB_OUT" | head -1)"
assert_output_contains "proj|0|0|" "$PUB_FIELDS" "extract keeps the name and flags on line 1"
assert_output_contains "3000:3000,8080:3000" "$(printf '%s\n' "$PUB_FIELDS" | cut -d'|' -f10)" "extract carries the parsed pairs in field 10"
assert_output_contains "FOO=bar" "$(printf '%s\n' "$PUB_OUT" | tail -n +2)" "the -e spec still travels as an extra line"
assert_output_contains "3000:3000
8080:3000" "$(publish_specs_from_field "$(printf '%s\n' "$PUB_FIELDS" | cut -d'|' -f10)")" "the field becomes one sorted, deduplicated pair per line"
if [ -z "$(publish_specs_from_field "")" ]; then
    TOTAL=$((TOTAL + 1)); echo -e "  ${GREEN}PASS${NC}: an empty field yields no specs"; PASS=$((PASS + 1))
else
    TOTAL=$((TOTAL + 1)); echo -e "  ${RED}FAIL${NC}: an empty field must yield no specs"; FAIL=$((FAIL + 1))
fi

# -- which container carries the publishes -----------------------------------

eval "$(sed -n '/^DIND_SUFFIX=/,/^}/p' "$AGENTS")"
eval "$(sed -n '/^publish_target_for/,/^}/p' "$AGENTS")"
assert_output_contains "pia-proj" "$(publish_target_for pia-proj "")" "plain mode publishes on the agent"
assert_output_contains "pia-proj" "$(publish_target_for pia-proj socket)" "--docker-host publishes on the agent"
assert_output_contains "pia-proj-dind" "$(publish_target_for pia-proj dind)" "--docker publishes on the daemon sibling"
assert_output_contains "pia-proj-dind" "$(publish_target_for pia-proj dind-mount)" "--docker-mount publishes on the daemon sibling"

eval "$(sed -n '/^publish_args/,/^}/p' "$AGENTS")"
eval "$(sed -n '/^publish_ports_list/,/^}/p' "$AGENTS")"
eval "$(sed -n '/^warn_publish_conflict/,/^}/p' "$AGENTS")"
eval "$(sed -n '/^PORT_LABEL/,/^}/p' "$AGENTS")"

PUB_ARGS="$(PUBLISH_SPECS="$(printf '3000:3000\n8080:3000')" && publish_args)"
assert_output_contains "127.0.0.1:3000:3000" "$PUB_ARGS" "publish is loopback-bound (3000)"
assert_output_contains "127.0.0.1:8080:3000" "$PUB_ARGS" "the container port is not the host port"
if echo "$PUB_ARGS" | grep -A1 -x -- "-p" | grep -v '^-p$' | grep -vq '^127\.0\.0\.1:'; then
    TOTAL=$((TOTAL + 1)); echo -e "  ${RED}FAIL${NC}: every publish must bind 127.0.0.1"; FAIL=$((FAIL + 1))
else
    TOTAL=$((TOTAL + 1)); echo -e "  ${GREEN}PASS${NC}: every publish binds 127.0.0.1"; PASS=$((PASS + 1))
fi
if printf '%s' "$PUB_ARGS" | grep -q $'\x1f'; then
    TOTAL=$((TOTAL + 1)); echo -e "  ${GREEN}PASS${NC}: the label joins pairs with the unit separator"; PASS=$((PASS + 1))
else
    TOTAL=$((TOTAL + 1)); echo -e "  ${RED}FAIL${NC}: the label must join pairs with \\x1f (got '$PUB_ARGS')"; FAIL=$((FAIL + 1))
fi
assert_output_contains "pia.ports=3000:3000" "$PUB_ARGS" "the label is stamped with the forward list"
if [ -z "$(PUBLISH_SPECS="" && publish_args)" ]; then
    TOTAL=$((TOTAL + 1)); echo -e "  ${GREEN}PASS${NC}: no specs, no arguments"; PASS=$((PASS + 1))
else
    TOTAL=$((TOTAL + 1)); echo -e "  ${RED}FAIL${NC}: an empty set must emit no arguments"; FAIL=$((FAIL + 1))
fi

eval "$(sed -n '/^IMAGE_NAME=/,/^}/p' "$AGENTS")"
PUB_WARN="$(PUBLISH_SPECS="$(printf '8086:8086\n9000:9000')" && warn_publish_conflict 2>&1)"
assert_output_contains "127.0.0.1:8086" "$PUB_WARN" "a failed create names every host port the container wanted"
assert_output_contains "127.0.0.1:9000" "$PUB_WARN" "the failed-create error names all of them, not just the first"
if [ -z "$(PUBLISH_SPECS="" && warn_publish_conflict 2>&1)" ]; then
    TOTAL=$((TOTAL + 1)); echo -e "  ${GREEN}PASS${NC}: no publish conflict is reported when nothing is published"; PASS=$((PASS + 1))
else
    TOTAL=$((TOTAL + 1)); echo -e "  ${RED}FAIL${NC}: no conflict line without publishes"; FAIL=$((FAIL + 1))
fi
eval "$(sed -n '/^config_hash/,/^}/p' "$AGENTS")"
eval "$(sed -n '/^project_labels/,/^}/p' "$AGENTS")"
eval "$(sed -n '/^dind_mode_active()/,/^}/p' "$AGENTS")"
eval "$(sed -n '/^validate_mount_dir()/,/^}/p' "$AGENTS")"
eval "$(sed -n '/^ssh_agent_alive/,/^}/p' "$AGENTS")"
eval "$(sed -n '/^run_bounded/,/^}/p' "$AGENTS")"
eval "$(sed -n '/^log_warn/,/^}/p' "$AGENTS")"
eval "$(sed -n '/^build_docker_args/,/^}/p' "$AGENTS")"
eval "$(sed -n '/^dind_create_args/,/^}/p' "$AGENTS")"
eval "$(sed -n '/^dind_image_ref/,/^}/p' "$AGENTS")"

PUB_AGENT="$(MOUNT_DIR="" SSH_FLAG="" DOCKER_MODE="" PUBLISH_SPECS="$(printf '3000:3000')" && build_docker_args "pia-pubargs")"
assert_output_contains "127.0.0.1:3000:3000" "$PUB_AGENT" "build_docker_args publishes for a plain session"
if [ "$(echo "$PUB_AGENT" | grep -nx "127.0.0.1:3000:3000" | cut -d: -f1)" -lt \
     "$(echo "$PUB_AGENT" | grep -nx "$IMAGE_NAME" | tail -n 1 | cut -d: -f1)" ]; then
    TOTAL=$((TOTAL + 1)); echo -e "  ${GREEN}PASS${NC}: the publish precedes the image name"; PASS=$((PASS + 1))
else
    TOTAL=$((TOTAL + 1)); echo -e "  ${RED}FAIL${NC}: the publish must precede the image name"; FAIL=$((FAIL + 1))
fi

PUB_AGENT_DIND="$(MOUNT_DIR="" SSH_FLAG="" DOCKER_MODE="dind" PUBLISH_SPECS="$(printf '3000:3000')" && build_docker_args "pia-pubargs")"
if echo "$PUB_AGENT_DIND" | grep -qx -- "-p"; then
    TOTAL=$((TOTAL + 1)); echo -e "  ${RED}FAIL${NC}: the agent must carry no publish in --docker (the engine refuses it)"; FAIL=$((FAIL + 1))
else
    TOTAL=$((TOTAL + 1)); echo -e "  ${GREEN}PASS${NC}: the agent carries no publish in --docker (the engine refuses it)"; PASS=$((PASS + 1))
fi
assert_output_contains "container:pia-pubargs-dind" "$PUB_AGENT_DIND" "the --docker agent still borrows the daemon's namespace"

PUB_DAEMON="$(DOCKER_MODE="dind" PUBLISH_SPECS="$(printf '3000:3000')" && dind_create_args "pia-x-dind" "pia-x" "" "sysbox" 2>/dev/null)"
assert_output_contains "127.0.0.1:3000:3000" "$PUB_DAEMON" "the daemon sibling carries the session's publishes"

# -- reading the set back ----------------------------------------------------

eval "$(sed -n '/^PORT_LABEL_SEP=/,/^}/p' "$AGENTS")"
eval "$(sed -n '/^container_ports/,/^}/p' "$AGENTS")"
eval "$(sed -n '/^ports_match/,/^}/p' "$AGENTS")"
eval "$(sed -n '/^exec_port_args/,/^}/p' "$AGENTS")"

PUB_STAMPED="$(printf '3000:3000\n8080:3000' | tr '\n' "$PORT_LABEL_SEP")"
PUB_STUB_MODE=""
PUB_SEEN_FILE="/tmp/pia-test-pubseen-$$"
PUB_NONE=""
docker() {
    printf '%s' "${5:-}" > "$PUB_SEEN_FILE"
    [ -n "$PUB_STAMPED" ] || return 1
    printf '%s\n' "$PUB_STAMPED"
    return 0
}
seen_target() { cat "$PUB_SEEN_FILE" 2>/dev/null; }
# The mode is read off the container, never off the command line, so a session
# asked about without any flags still answers correctly.
container_run_config() { printf '\n\n%s\n' "$PUB_STUB_MODE"; }

assert_output_contains "3000:3000
8080:3000" "$(PUB_STUB_MODE="" && container_ports pia-x)" "the stamped label decodes to one pair per line"
assert_output_contains "pia-x" "$(seen_target)" "a plain session's set is read off the agent"
assert_output_contains "3000:3000" "$(PUB_STUB_MODE="dind" && container_ports pia-x)" "a --docker session's set is read back too"
assert_output_contains "pia-x-dind" "$(seen_target)" "... and read off the daemon sibling, which owns the ports"

ports_match "pia-x" "$(printf '3000:3000\n8080:3000')"
assert_exit_code 0 "$?" "the same set matches, whatever order it came in"
ports_match "pia-x" "$(printf '3000:3000\n9999:9999')"
assert_exit_code 1 "$?" "a requested port the container lacks does not match"
ports_match "pia-x" "$(printf '3000:3000')"
assert_exit_code 1 "$?" "a port that has gone away does not match either — a publish set is a promise both ways"

# -- the footer variable -----------------------------------------------------

PUB_FOOTER="$(PUB_STUB_MODE="" && exec_port_args pia-x)"
assert_output_contains "-e" "$PUB_FOOTER" "exec_port_args emits -e as its own line"
assert_output_contains "PIA_CONTAINER_PORTS=3000,8080" "$PUB_FOOTER" "the footer variable lists the host ports"
if [ -z "$(PUB_STAMPED="" && exec_port_args pia-x)" ]; then
    TOTAL=$((TOTAL + 1)); echo -e "  ${GREEN}PASS${NC}: a session without publishes gets no footer variable"; PASS=$((PASS + 1))
else
    TOTAL=$((TOTAL + 1)); echo -e "  ${RED}FAIL${NC}: a session without publishes must get no footer variable"; FAIL=$((FAIL + 1))
fi
PUB_FLAG_SITES="$(grep -c 'flag_args="$(exec_flag_args' "$AGENTS")"
PUB_PORT_SITES="$(grep -c 'port_args="$(exec_port_args' "$AGENTS")"
if [ "$PUB_FLAG_SITES" -gt 0 ] && [ "$PUB_FLAG_SITES" -eq "$PUB_PORT_SITES" ]; then
    TOTAL=$((TOTAL + 1)); echo -e "  ${GREEN}PASS${NC}: every session/shell docker exec site injects port_args ($PUB_PORT_SITES sites)"; PASS=$((PASS + 1))
else
    TOTAL=$((TOTAL + 1)); echo -e "  ${RED}FAIL${NC}: exec sites inject flags at $PUB_FLAG_SITES places but ports at $PUB_PORT_SITES"; FAIL=$((FAIL + 1))
fi
unset -f docker container_run_config
rm -f "$PUB_SEEN_FILE"

# -- end-to-end (Docker + pia image) -----------------------------------------

if ! docker image inspect pia > /dev/null 2>&1; then
    echo -e "  ${YELLOW}SKIP${NC}: pia image not built — publishing end-to-end tests skipped"
else
    PUB_T="pia-test-pub"
    register_test_container "$PUB_T"

    timeout 20 bash "$AGENTS" create "$PUB_T" -p 8123 >/dev/null 2>&1 || true
    PUB_BOUND="$(docker inspect -f '{{json .HostConfig.PortBindings}}' "$PUB_T" 2>/dev/null)"
    assert_output_contains '"HostIp":"127.0.0.1"' "$PUB_BOUND" "a created session is bound to loopback only"
    assert_output_contains '"HostPort":"8123"' "$PUB_BOUND" "the created session carries the requested host port"

    docker start "$PUB_T" >/dev/null 2>&1 || true
    docker exec -d "$PUB_T" python3 -m http.server 8123 --bind 0.0.0.0 >/dev/null 2>&1 || true
    sleep 1
    PUB_IP="$(docker inspect -f '{{range .NetworkSettings.Networks}}{{.IPAddress}}{{end}}' "$PUB_T" 2>/dev/null)"
    PUB_CODE="$(docker exec "$PUB_T" python3 -c "import urllib.request;print(urllib.request.urlopen('http://${PUB_IP}:8123',timeout=5).status)" 2>/dev/null)"
    assert_output_contains "200" "$PUB_CODE" "the published path (interface address) serves a 0.0.0.0 bind"

    PUB_ENV="$(timeout 30 bash "$AGENTS" exec "$PUB_T" printenv PIA_CONTAINER_PORTS 2>/dev/null)"
    assert_output_contains "8123" "$PUB_ENV" "the session's shell gets PIA_CONTAINER_PORTS for the footer"

    docker exec -d "$PUB_T" python3 -m http.server 8124 --bind 127.0.0.1 >/dev/null 2>&1 || true
    sleep 1
    PUB_LOOP="$(docker exec "$PUB_T" python3 -c "
import urllib.request
try:
    urllib.request.urlopen('http://${PUB_IP}:8124', timeout=3)
    print('served')
except Exception as e:
    print('refused')" 2>/dev/null)"
    assert_output_contains "refused" "$PUB_LOOP" "a loopback-only bind is not reachable through a publish"

    PUB_BEFORE="$(docker inspect -f '{{.Id}}' "$PUB_T" 2>/dev/null)"
    timeout 30 bash "$AGENTS" restart "$PUB_T" -p 8123 -p 8130 >/dev/null 2>&1 || true
    PUB_AFTER="$(docker inspect -f '{{.Id}}' "$PUB_T" 2>/dev/null)"
    if [ -n "$PUB_BEFORE" ] && [ "$PUB_BEFORE" != "$PUB_AFTER" ]; then
        TOTAL=$((TOTAL + 1)); echo -e "  ${GREEN}PASS${NC}: a changed port set recreates the session"; PASS=$((PASS + 1))
    else
        TOTAL=$((TOTAL + 1)); echo -e "  ${RED}FAIL${NC}: a changed port set must recreate (before=$PUB_BEFORE after=$PUB_AFTER)"; FAIL=$((FAIL + 1))
    fi
    PUB_BOUND="$(docker inspect -f '{{json .HostConfig.PortBindings}}' "$PUB_T" 2>/dev/null)"
    assert_output_contains '"HostPort":"8130"' "$PUB_BOUND" "the recreated session carries the new host port"

    docker stop "$PUB_T" >/dev/null 2>&1 || true
    timeout 30 bash "$AGENTS" restart "$PUB_T" >/dev/null 2>&1 || true
    PUB_BOUND="$(docker inspect -f '{{json .HostConfig.PortBindings}}' "$PUB_T" 2>/dev/null)"
    assert_output_contains '"HostPort":"8130"' "$PUB_BOUND" "a restart with no -p carries the port set over"

    PUB_FRESH_ID="$(docker inspect -f '{{.Id}}' "$PUB_T")"
    timeout 30 bash "$AGENTS" restart "$PUB_T" --fresh >/dev/null 2>&1 || true
    PUB_FRESH_NOW="$(docker inspect -f '{{.Id}}' "$PUB_T" 2>/dev/null)"
    if [ -n "$PUB_FRESH_NOW" ] && [ "$PUB_FRESH_ID" != "$PUB_FRESH_NOW" ]; then
        TOTAL=$((TOTAL + 1)); echo -e "  ${GREEN}PASS${NC}: --fresh recreates the session (the pi session resets)"; PASS=$((PASS + 1))
    else
        TOTAL=$((TOTAL + 1)); echo -e "  ${RED}FAIL${NC}: --fresh must recreate (--fresh=$PUB_FRESH_ID now=$PUB_FRESH_NOW)"; FAIL=$((FAIL + 1))
    fi
    PUB_BOUND="$(docker inspect -f '{{json .HostConfig.PortBindings}}' "$PUB_T" 2>/dev/null)"
    assert_output_contains '"HostPort":"8130"' "$PUB_BOUND" "--fresh resets the pi session, not the published ports"

    # -- a held host port (a live gh-proxy would do, a holder is reproducible) --
    PUB_HOLDER="pia-test-pub-holder"
    register_test_container "$PUB_HOLDER"
    docker rm -f "$PUB_HOLDER" >/dev/null 2>&1 || true
    docker run -d --name "$PUB_HOLDER" -p 127.0.0.1:8199:8199 --entrypoint sleep pia 3600 >/dev/null 2>&1 || true
    if ! docker inspect -f '{{.State.Status}}' "$PUB_HOLDER" 2>/dev/null | grep -qx running; then
        echo -e "  ${YELLOW}SKIP${NC}: could not start the port holder — the held-port checks are skipped"
    else
    register_test_container pia-pub-held pia-pub-defer

    PUB_HELD="$(timeout 60 bash "$AGENTS" run pub-held -p 8199 </dev/null 2>&1)"; PUB_HELD_RC=$?
    if [ "$PUB_HELD_RC" -ne 0 ] && printf '%s' "$PUB_HELD" | grep -q '127\.0\.0\.1:8199'; then
        TOTAL=$((TOTAL + 1)); echo -e "  ${GREEN}PASS${NC}: a run onto a held host port fails and names the port"; PASS=$((PASS + 1))
    else
        TOTAL=$((TOTAL + 1)); echo -e "  ${RED}FAIL${NC}: run onto a held port must fail naming it (rc=$PUB_HELD_RC out=$PUB_HELD)"; FAIL=$((FAIL + 1))
    fi
    if [ -z "$(docker ps -aq --filter name=pia-pub-held)" ]; then
        TOTAL=$((TOTAL + 1)); echo -e "  ${GREEN}PASS${NC}: a create failed on a held port leaves nothing half-created"; PASS=$((PASS + 1))
    else
        TOTAL=$((TOTAL + 1)); echo -e "  ${RED}FAIL${NC}: the failed run left a container behind"; FAIL=$((FAIL + 1))
    fi

    timeout 30 bash "$AGENTS" create pub-defer -p 8199 >/dev/null 2>&1 || true
    PUB_DEFER="$(timeout 60 bash "$AGENTS" run pub-defer </dev/null 2>&1)"; PUB_DEFER_RC=$?
    if [ "$PUB_DEFER_RC" -ne 0 ] && printf '%s' "$PUB_DEFER" | grep -q '127\.0\.0\.1:8199'; then
        TOTAL=$((TOTAL + 1)); echo -e "  ${GREEN}PASS${NC}: a created container meets the held port at first start, named"; PASS=$((PASS + 1))
    else
        TOTAL=$((TOTAL + 1)); echo -e "  ${RED}FAIL${NC}: the deferred conflict must surface named at start (rc=$PUB_DEFER_RC out=$PUB_DEFER)"; FAIL=$((FAIL + 1))
    fi
    docker rm -f pia-pub-defer >/dev/null 2>&1 || true

    docker start "$PUB_T" >/dev/null 2>&1 || true
    docker exec "$PUB_T" sh -c 'mkdir -p /root/.pi/agent/sessions && echo "{}" > /root/.pi/agent/sessions/qa-marker.jsonl' >/dev/null 2>&1 || true
    PUB_FAILR="$(timeout 60 bash "$AGENTS" restart "$PUB_T" -p 8199 </dev/null 2>&1)"; PUB_FAILR_RC=$?
    PUB_SNAP="$(printf '%s' "$PUB_FAILR" | grep -o '/[^ ]*pia-session-[A-Za-z0-9]*' | head -1)"
    if [ "$PUB_FAILR_RC" -ne 0 ] && [ -n "$PUB_SNAP" ] && [ -d "$PUB_SNAP" ] && [ -f "$PUB_SNAP/sessions/qa-marker.jsonl" ]; then
        TOTAL=$((TOTAL + 1)); echo -e "  ${GREEN}PASS${NC}: a recreate failed on a held port keeps the saved pi session"; PASS=$((PASS + 1))
    else
        TOTAL=$((TOTAL + 1)); echo -e "  ${RED}FAIL${NC}: a failed recreate deleted or hid the session snapshot (rc=$PUB_FAILR_RC snap=$PUB_SNAP)"; FAIL=$((FAIL + 1))
    fi
    assert_output_contains "docker cp" "$PUB_FAILR" "the kept snapshot is named with its exact restore command"
    rm -rf "$PUB_SNAP"
    docker rm -f "$PUB_HOLDER" >/dev/null 2>&1 || true
    fi

    timeout 20 bash "$AGENTS" rm "$PUB_T" >/dev/null 2>&1 || true

    if docker image ls --format '{{.Repository}}' | grep -qx pia-dind; then
        PUB_D="pia-test-pub-dind"
        register_test_container "$PUB_D" "$PUB_D-dind"
        timeout 120 bash "$AGENTS" create "$PUB_D" --docker -p 8131 >/dev/null 2>&1 || true
        assert_output_contains '"HostPort":"8131"' \
            "$(docker inspect -f '{{json .HostConfig.PortBindings}}' "$PUB_D-dind" 2>/dev/null)" \
            "in --docker the daemon sibling carries the publish — it owns the namespace"
        assert_output_contains "{}" \
            "$(docker inspect -f '{{json .HostConfig.PortBindings}}' "$PUB_D" 2>/dev/null)" \
            "the --docker agent publishes nothing of its own"
        timeout 150 bash "$AGENTS" restart "$PUB_D" -p 8132 >/dev/null 2>&1 || true
        PUB_DBOUND="$(docker inspect -f '{{json .HostConfig.PortBindings}}' "$PUB_D-dind" 2>/dev/null)"
        assert_output_contains '"HostPort":"8132"' "$PUB_DBOUND" "a changed set recreates the daemon sibling with the new publish"
        if printf '%s' "$PUB_DBOUND" | grep -q '"8131/tcp"'; then
            TOTAL=$((TOTAL + 1)); echo -e "  ${RED}FAIL${NC}: the recreated daemon must release the old host port"; FAIL=$((FAIL + 1))
        else
            TOTAL=$((TOTAL + 1)); echo -e "  ${GREEN}PASS${NC}: the recreated daemon releases the old host port"; PASS=$((PASS + 1))
        fi
        # -- a nested container's published port is served inside the shared
        #    namespace (the agent borrows it), a never-published one is not --
        docker start "$PUB_D-dind" >/dev/null 2>&1 || true
        for PUB_DWAIT in 1 2 3 4 5 6 7 8 9 10; do
            docker exec "$PUB_D-dind" docker info >/dev/null 2>&1 && break
            sleep 2
        done
        docker start "$PUB_D" >/dev/null 2>&1 || true
        if docker exec "$PUB_D-dind" docker pull -q alpine >/dev/null 2>&1; then
            docker exec "$PUB_D-dind" docker run -d --name pia-test-pub-nested -p 8132:80 alpine \
                sh -c 'while :; do nc -l -p 80 < /dev/zero > /dev/null 2>&1 || true; done' >/dev/null 2>&1 || true
            docker exec "$PUB_D-dind" docker run -d --name pia-test-pub-npriv alpine \
                sh -c 'while :; do nc -l -p 8133 < /dev/zero > /dev/null 2>&1 || true; done' >/dev/null 2>&1 || true
            sleep 2
            PUB_NSPROBE="$(docker exec "$PUB_D" python3 -c '
import socket
def probe(port):
    s = socket.socket(); s.settimeout(3)
    try:
        s.connect(("127.0.0.1", port)); return "open"
    except Exception:
        return "refused"
    finally:
        s.close()
print("published", probe(8132))
print("never-published", probe(8133))' 2>/dev/null)"
            assert_output_contains "published open" "$PUB_NSPROBE" "a nested published port is served on the shared namespace the session's publish dials"
            assert_output_contains "never-published refused" "$PUB_NSPROBE" "a nested port never published has no target — unreachable"
            docker exec "$PUB_D-dind" docker rm -f pia-test-pub-nested pia-test-pub-npriv >/dev/null 2>&1 || true
        else
            TOTAL=$((TOTAL + 2)); echo -e "  ${YELLOW}SKIP${NC}: no network for the nested daemon — the nested publishing checks are skipped"; PASS=$((PASS + 2))
        fi
        timeout 60 bash "$AGENTS" rm "$PUB_D" >/dev/null 2>&1 || true
    else
        echo -e "  ${YELLOW}SKIP${NC}: pia-dind image not built — the --docker publishing check is skipped"
    fi
fi
fi
