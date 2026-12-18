#!/bin/bash

if should_run_section "fwd"; then
echo ""
echo -e "${YELLOW}=== SECTION: port forwarding (expose/unexpose) ===${NC}"

# -- pure logic (no Docker needed) -------------------------------------------

eval "$(sed -n '/^portfwd_spec_parse()/,/^}/p' "$AGENTS")"

for spec in 3000 8080:3000 1:65535 65535:1; do
    OUT="$(portfwd_spec_parse "$spec")"
    CODE=$?
    assert_exit_code 0 "$CODE" "portfwd_spec_parse accepts '$spec'"
done
assert_output_contains "3000:3000" "$(portfwd_spec_parse 3000)" "bare PORT defaults HOSTPORT to PORT"
assert_output_contains "8080:3000" "$(portfwd_spec_parse 8080:3000)" "HOSTPORT:PORT is kept as given"

for spec in "" "abc" "0" "65536" "99999" "1:2:3" ":" "80:" ":80" "-1" "1.2" "3000 "; do
    portfwd_spec_parse "$spec" > /dev/null 2>&1
    assert_exit_code 1 "$?" "portfwd_spec_parse rejects '$spec'"
done

eval "$(sed -n '/^portfwd_name_for()/,/^}/p' "$AGENTS")"
assert_output_contains "pia-x-fwd" "$(portfwd_name_for pia-x)" "sidecar name derives from the agent name"

eval "$(sed -n '/^portfwd_encode()/,/^}/p' "$AGENTS")"
eval "$(sed -n '/^portfwd_decode()/,/^}/p' "$AGENTS")"

FWD_ENC="$(printf '3000:3000\n8080:3000\n' | portfwd_encode)"
if printf '%s' "$FWD_ENC" | grep -q $'\x1f'; then
    TOTAL=$((TOTAL + 1)); echo -e "  ${GREEN}PASS${NC}: encode joins with the unit separator"; PASS=$((PASS + 1))
else
    TOTAL=$((TOTAL + 1)); echo -e "  ${RED}FAIL${NC}: encode must join with \\x1f (got '$FWD_ENC')"; FAIL=$((FAIL + 1))
fi
FWD_DEC="$(portfwd_decode "$FWD_ENC" | sort | tr '\n' ' ')"
assert_output_contains "3000:3000 8080:3000" "$(echo $FWD_DEC)" "decode returns the pairs one per line"

# -- sidecar docker-run args (docker shimmed) ---------------------------------

eval "$(sed -n '/^IMAGE_NAME=/,/^}/p' "$AGENTS")"
eval "$(sed -n '/^config_hash/,/^}/p' "$AGENTS")"
eval "$(sed -n '/^project_labels/,/^}/p' "$AGENTS")"

docker() {
    if [ "$1" = "container" ] && [ "$2" = "inspect" ]; then
        echo "sha256:shimmedimage"
        return 0
    fi
    return 0
}
eval "$(sed -n '/^portfwd_sidecar_args()/,/^}/p' "$AGENTS")"

FWD_ARGS="$(portfwd_sidecar_args pia-fwdargs pia-fwdargs 3000:3000 8080:3000)"

assert_output_contains "--name" "$FWD_ARGS" "sidecar args name the container"
assert_output_contains "pia-fwdargs-fwd" "$FWD_ARGS" "sidecar container name follows the agent"
assert_output_contains "pia-role=portfwd" "$FWD_ARGS" "sidecar carries the portfwd role label"
assert_output_contains "pia-parent=pia-fwdargs" "$FWD_ARGS" "sidecar carries the parent label"
assert_output_contains "pia.forwards=3000:3000" "$FWD_ARGS" "sidecar stamps the forward list label"
assert_output_contains "127.0.0.1:3000:3000" "$FWD_ARGS" "publish is loopback-bound (3000)"
assert_output_contains "127.0.0.1:8080:8080" "$FWD_ARGS" "publish is loopback-bound (8080)"
assert_output_contains "--entrypoint" "$FWD_ARGS" "sidecar overrides the image entrypoint"
assert_output_contains "/usr/local/bin/pia-portfwd" "$FWD_ARGS" "sidecar runs the baked forwarder script"
assert_output_contains "sha256:shimmedimage" "$FWD_ARGS" "sidecar runs the session's own image"

if echo "$FWD_ARGS" | grep '^-p$' -A1 | grep '^[^-]' | grep -vq '^127\.0\.0\.1:'; then
    TOTAL=$((TOTAL + 1)); echo -e "  ${RED}FAIL${NC}: every publish must bind 127.0.0.1 (AC-7)"; FAIL=$((FAIL + 1))
else
    TOTAL=$((TOTAL + 1)); echo -e "  ${GREEN}PASS${NC}: every publish binds 127.0.0.1 (AC-7)"; PASS=$((PASS + 1))
fi

unset -f docker

# -- command surface ----------------------------------------------------------

capture_output expose
assert_exit_code 1 "$CAPTURED_EXIT" "expose without arguments exits 1"
assert_output_contains "Usage" "$CAPTURED_OUTPUT" "expose without arguments prints usage"

capture_output expose pia-no-such-container
assert_exit_code 1 "$CAPTURED_EXIT" "expose without a port spec exits 1"
assert_output_contains "Usage" "$CAPTURED_OUTPUT" "expose bare name never lists"

capture_output unexpose pia-no-such-container
assert_exit_code 1 "$CAPTURED_EXIT" "unexpose without a port spec exits 1"

capture_output expose no-such-container-xyz 3000
assert_exit_code 1 "$CAPTURED_EXIT" "expose of a missing container exits 1"
assert_output_contains "does not exist" "$CAPTURED_OUTPUT" "missing container is named"

capture_output unexpose no-such-container-xyz all
assert_exit_code 1 "$CAPTURED_EXIT" "unexpose all of a missing container exits 1"

capture_output expose --help
assert_output_contains "expose ls" "$CAPTURED_OUTPUT" "expose --help documents the listing form"

capture_output unexpose --help
assert_output_contains "all" "$CAPTURED_OUTPUT" "unexpose --help documents 'all'"

capture_output --help
assert_output_contains "expose" "$CAPTURED_OUTPUT" "usage lists the expose command"

# -- end-to-end (Docker + pia image) ------------------------------------------

if ! docker image inspect pia > /dev/null 2>&1; then
    echo -e "  ${YELLOW}SKIP${NC}: pia image not built — port-forwarding end-to-end tests skipped"
else
    FWD_T="pia-test-fwd"
    register_test_container "$FWD_T" "$FWD_T-fwd"

    timeout 10 bash "$AGENTS" create "$FWD_T" < /dev/null > /dev/null 2>&1 || true
    docker start "$FWD_T" > /dev/null 2>&1 || true
    docker exec -d "$FWD_T" python3 -m http.server 80 > /dev/null 2>&1 || true
    sleep 1

    timeout 15 bash "$AGENTS" expose "$FWD_T" 8123 < /dev/null > /dev/null 2>&1
    assert_exit_code 0 "$?" "expose of a running session succeeds"

    HTTP_CODE=$(curl -s -m 5 -o /dev/null -w '%{http_code}' http://127.0.0.1:8123 2>/dev/null) || true
    assert_output_contains "200" "$HTTP_CODE" "host loopback reaches the session's server"

    FWD_PORTS=$(docker port "${FWD_T}-fwd" 2>/dev/null | awk '{print $NF}' | cut -d: -f1 | sort -u | tr '\n' ' ')
    assert_output_contains "127.0.0.1" "$FWD_PORTS" "forwarder publishes loopback only"

    timeout 10 bash "$AGENTS" expose ls "$FWD_T" < /dev/null 2>&1 | grep -q "127.0.0.1:8123"
    assert_exit_code 0 "$?" "expose ls lists the forward"

    timeout 10 bash "$AGENTS" expose "$FWD_T" 8123 < /dev/null > /dev/null 2>&1
    assert_exit_code 1 "$?" "duplicate host port is refused"

    timeout 10 bash "$AGENTS" expose "$FWD_T" abc < /dev/null > /dev/null 2>&1
    assert_exit_code 1 "$?" "invalid port spec is refused"

    timeout 10 bash "$AGENTS" unexpose "$FWD_T" 8123 < /dev/null > /dev/null 2>&1
    assert_exit_code 0 "$?" "unexpose removes the forward"

    curl -s -m 3 -o /dev/null http://127.0.0.1:8123 2>/dev/null
    assert_exit_code 0 "$([ $? -ne 0 ] && echo 0 || echo 1)" "host port is released after unexpose"

    docker container inspect "${FWD_T}-fwd" > /dev/null 2>&1
    assert_exit_code 1 "$?" "sidecar is gone when no forwards remain"

    timeout 10 bash "$AGENTS" expose "$FWD_T" 8124 < /dev/null > /dev/null 2>&1 || true
    timeout 10 bash "$AGENTS" rm "$FWD_T" < /dev/null > /dev/null 2>&1 || true
    docker container inspect "${FWD_T}-fwd" > /dev/null 2>&1
    assert_exit_code 1 "$?" "pia rm removes the sidecar with the session"
fi
fi
