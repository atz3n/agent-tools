#!/bin/bash

if should_run_section "name"; then
echo ""
echo -e "${YELLOW}=== SECTION: exec_name_args (PIA_CONTAINER_NAME injection) ===${NC}"

eval "$(sed -n '/^exec_name_args/,/^}/p' "$AGENTS")"

NA_DIR="/tmp/pia-test-nameargs-$$"
rm -rf "$NA_DIR"; mkdir -p "$NA_DIR"

cat > "$NA_DIR/docker" <<'SHIM'
#!/bin/bash
if [ "$1 $2 $3" = "inspect -f {{.Name}}" ]; then
    [ "$4" = "id-gone" ] && exit 1
    echo "/pia-test-name"
    exit 0
fi
exit 0
SHIM
chmod +x "$NA_DIR/docker"

NA_OUT="$(PATH="$NA_DIR:$PATH" exec_name_args some-container-id)"

if echo "$NA_OUT" | grep -qx -- "-e"; then
    TOTAL=$((TOTAL + 1)); PASS=$((PASS + 1))
    echo -e "  ${GREEN}PASS${NC}: exec_name_args emits -e as its own line"
else
    TOTAL=$((TOTAL + 1)); FAIL=$((FAIL + 1))
    echo -e "  ${RED}FAIL${NC}: exec_name_args missing exact -e line (got '$NA_OUT')"
fi

if echo "$NA_OUT" | grep -qx "PIA_CONTAINER_NAME=pia-test-name"; then
    TOTAL=$((TOTAL + 1)); PASS=$((PASS + 1))
    echo -e "  ${GREEN}PASS${NC}: exec_name_args emits the live name with the leading slash stripped"
else
    TOTAL=$((TOTAL + 1)); FAIL=$((FAIL + 1))
    echo -e "  ${RED}FAIL${NC}: exec_name_args missing PIA_CONTAINER_NAME line (got '$NA_OUT')"
fi

if [ "$(echo "$NA_OUT" | grep -nx -- "-e" | cut -d: -f1)" -lt \
     "$(echo "$NA_OUT" | grep -nx "PIA_CONTAINER_NAME=pia-test-name" | cut -d: -f1)" ]; then
    TOTAL=$((TOTAL + 1)); PASS=$((PASS + 1))
    echo -e "  ${GREEN}PASS${NC}: -e comes before the variable"
else
    TOTAL=$((TOTAL + 1)); FAIL=$((FAIL + 1))
    echo -e "  ${RED}FAIL${NC}: -e must precede the variable (got '$NA_OUT')"
fi

NA_GONE="$(PATH="$NA_DIR:$PATH" exec_name_args id-gone)"
NA_GONE_RC=$?
assert_exit_code 0 "$NA_GONE_RC" "exec_name_args exits 0 when the container is gone"
if [ -z "$NA_GONE" ]; then
    TOTAL=$((TOTAL + 1)); PASS=$((PASS + 1))
    echo -e "  ${GREEN}PASS${NC}: exec_name_args emits nothing when the container is gone"
else
    TOTAL=$((TOTAL + 1)); FAIL=$((FAIL + 1))
    echo -e "  ${RED}FAIL${NC}: exec_name_args should emit nothing for a gone container (got '$NA_GONE')"
fi

NA_SESSION_SITES="$(grep -E '^[[:space:]]*(exec )?docker exec ' "$AGENTS" | grep -E '(^|[ "])pi( |$)|/bin/bash|bash -c')"
NA_UNPATCHED="$(printf '%s\n' "$NA_SESSION_SITES" | grep -v 'name_args')"
if [ -n "$NA_SESSION_SITES" ] && [ -z "$NA_UNPATCHED" ]; then
    TOTAL=$((TOTAL + 1)); PASS=$((PASS + 1))
    echo -e "  ${GREEN}PASS${NC}: every session/shell docker exec site injects name_args"
else
    TOTAL=$((TOTAL + 1)); FAIL=$((FAIL + 1))
    echo -e "  ${RED}FAIL${NC}: docker exec site(s) launch pi/bash without name_args:${NA_UNPATCHED:- (none found at all)}"
fi

rm -rf "$NA_DIR"
fi
