#!/bin/bash


PASS=0
FAIL=0
TOTAL=0

RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m'

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
AGENTS="$SCRIPT_DIR/pia.sh"

# ─── Assertion helpers ───────────────────────────────────────────────

assert_exit_code() {
    local expected="$1"
    local actual="$2"
    local description="$3"
    TOTAL=$((TOTAL + 1))
    if [ "$actual" -eq "$expected" ]; then
        echo -e "  ${GREEN}PASS${NC}: $description (exit=$actual)"
        PASS=$((PASS + 1))
    else
        echo -e "  ${RED}FAIL${NC}: $description (expected exit=$expected, got exit=$actual)"
        FAIL=$((FAIL + 1))
    fi
}

assert_output_contains() {
    local expected="$1"
    local actual="$2"
    local description="$3"
    TOTAL=$((TOTAL + 1))
    if echo "$actual" | grep -qF -- "$expected"; then
        echo -e "  ${GREEN}PASS${NC}: $description"
        PASS=$((PASS + 1))
    else
        echo -e "  ${RED}FAIL${NC}: $description (output does not contain '$expected')"
        echo "       Output: $actual"
        FAIL=$((FAIL + 1))
    fi
}

assert_output_not_contains() {
    local not_expected="$1"
    local actual="$2"
    local description="$3"
    TOTAL=$((TOTAL + 1))
    if ! echo "$actual" | grep -qF -- "$not_expected"; then
        echo -e "  ${GREEN}PASS${NC}: $description"
        PASS=$((PASS + 1))
    else
        echo -e "  ${RED}FAIL${NC}: $description (output should NOT contain '$not_expected')"
        FAIL=$((FAIL + 1))
    fi
}

assert_stderr_contains() {
    local expected="$1"
    local actual="$2"
    local description="$3"
    TOTAL=$((TOTAL + 1))
    if echo "$actual" | grep -qF -- "$expected"; then
        echo -e "  ${GREEN}PASS${NC}: $description"
        PASS=$((PASS + 1))
    else
        echo -e "  ${RED}FAIL${NC}: $description (stderr does not contain '$expected')"
        echo "       Stderr: $actual"
        FAIL=$((FAIL + 1))
    fi
}

# ─── Bounded runs ────────────────────────────────────────────────────
# BSD/macOS hosts ship no timeout(1); every call the suite makes is bounded.
install_timeout_shim() {
    unset -f timeout 2>/dev/null || true
    if type -P timeout > /dev/null 2>&1; then
        return 0
    fi
    if type -P gtimeout > /dev/null 2>&1; then
        timeout() { gtimeout "$@"; }
        return 0
    fi
    # Not run_bounded: it resolves 'timeout' by name, and finds this function.
    timeout() {
        local secs="$1"
        shift
        "$@" &
        local pid=$! rc=0
        ( sleep "$secs" && kill "$pid" 2>/dev/null ) > /dev/null 2>&1 &
        local watchdog=$!
        wait "$pid" || rc=$?
        kill "$watchdog" 2>/dev/null || true
        wait "$watchdog" 2>/dev/null || true
        return $rc
    }
}
install_timeout_shim

# Some captured commands do real Docker work (create, start, session bring-up);
# the bound has to clear the slowest of them on a slow engine.
CAPTURE_TIMEOUT=15
capture_output() {
    local tmpout
    tmpout=$(mktemp)
    timeout "$CAPTURE_TIMEOUT" bash "$AGENTS" "$@" < /dev/null >"$tmpout" 2>&1
    CAPTURED_EXIT=$?
    CAPTURED_OUTPUT=$(cat "$tmpout")
    rm -f "$tmpout"
    if [ "$CAPTURED_EXIT" -eq 124 ] || [ "$CAPTURED_EXIT" -eq 143 ]; then
        echo -e "  ${YELLOW}TIMEOUT${NC}: 'pia $*' exceeded ${CAPTURE_TIMEOUT}s" >&2
    fi
}

extract_name_only() {
    echo "$1" | cut -d'|' -f1
}

# ─── Command filter ──────────────────────────────────────────────────

FILTERED_COMMANDS=()
for arg in "$@"; do
    FILTERED_COMMANDS+=("$arg")
done

should_run_section() {
    local section_cmd="$1"

    if [ ${#FILTERED_COMMANDS[@]} -eq 0 ]; then
        return 0
    fi

    if [ "$section_cmd" = "general" ]; then
        return 0
    fi

    for cmd in "${FILTERED_COMMANDS[@]}"; do
        if [ "$cmd" = "$section_cmd" ]; then
            return 0
        fi
    done

    return 1
}

# ─── Cleanup ─────────────────────────────────────────────────────────

TEST_CONTAINERS_FILE="/tmp/pia-test-containers-$$"
: > "$TEST_CONTAINERS_FILE"

register_test_container() {
    local n
    for n in "$@"; do
        [ -n "$n" ] && printf '%s\n' "$n" >> "$TEST_CONTAINERS_FILE"
    done
}

cleanup_test_containers() {
    local names
    names=$(cat "$TEST_CONTAINERS_FILE" 2>/dev/null | sort -u || true)
    names="$names
$(docker ps -a --format '{{.Names}}' 2>/dev/null \
    | grep -E '^(pia-test-|pia-keep-test-|pia-keep-renamed-|pia-keep-conflict-|pia-my-test-container|not-pia-container)' \
    || true)"
    names=$(printf '%s\n' "$names" | grep -v '^$' | sort -u || true)
    if [ -n "$names" ]; then
        echo ""
        echo "Cleaning up leftover test containers:"
        echo "$names" | sed 's/^/  /'
        echo "$names" | xargs -r docker rm -f > /dev/null 2>&1 || true
    fi
    rm -rf "/tmp/pia-test-sshsock-$$" "/tmp/test-build-docker-args-$$" \
           "/tmp/pia-test-monshim-$$" "/tmp/pia-test-monlive-$$" \
           "/tmp/pia-test-urlshim-$$" "/tmp/pia-test-sessiontrap-$$" \
           "$TEST_CONTAINERS_FILE"
}
trap cleanup_test_containers EXIT

# ─── Extension unit tests (node --test) ────────────────────────────


if should_run_section "extensions"; then
    echo ""
    echo "═══ extensions: provider extension unit tests ═══"
    UNIT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)/extensions/__test__"
    shopt -s nullglob
    UNIT_FILES=("$UNIT_DIR"/*.mjs)
    shopt -u nullglob
    if ! command -v node > /dev/null 2>&1; then
        echo -e "  ${RED}FAIL${NC}: node not found — extension unit tests could not run"
        TOTAL=$((TOTAL + 1)); FAIL=$((FAIL + 1))
    elif [ ${#UNIT_FILES[@]} -eq 0 ]; then
        echo -e "  ${YELLOW}SKIP${NC}: no test files in $UNIT_DIR"
    else
        UNIT_OUTPUT=$(node --test "${UNIT_FILES[@]}" 2>&1)
        UNIT_CODE=$?
        echo "$UNIT_OUTPUT" | grep -E '^(✔|✖|ℹ (tests|pass|fail) )' || true
        UNIT_PASS=$(echo "$UNIT_OUTPUT" | sed -n 's/^ℹ pass \([0-9]*\).*/\1/p' | tail -1)
        UNIT_FAIL=$(echo "$UNIT_OUTPUT" | sed -n 's/^ℹ fail \([0-9]*\).*/\1/p' | tail -1)
        if [ -z "$UNIT_PASS" ] || [ -z "$UNIT_FAIL" ]; then
            if [ "$UNIT_CODE" -eq 0 ]; then UNIT_PASS=1; UNIT_FAIL=0; else UNIT_PASS=0; UNIT_FAIL=1; fi
        fi
        PASS=$((PASS + UNIT_PASS))
        FAIL=$((FAIL + UNIT_FAIL))
        TOTAL=$((TOTAL + UNIT_PASS + UNIT_FAIL))
        if [ "$UNIT_FAIL" -gt 0 ]; then
            echo ""
            echo "$UNIT_OUTPUT" | tail -40
        fi
    fi
fi

# ─── Source test modules ─────────────────────────────────────────────


# ─── Port forwarder script unit tests (python3 stdlib unittest) ─────────

if should_run_section "fwd"; then
    echo ""
    echo "═══ fwd: portfwd.py unit tests ═══"
    PORTFWD_TEST="$SCRIPT_DIR/tests/test-portfwd-py.py"
    if ! command -v python3 > /dev/null 2>&1; then
        echo -e "  ${RED}FAIL${NC}: python3 not found — portfwd unit tests could not run"
        TOTAL=$((TOTAL + 1)); FAIL=$((FAIL + 1))
    else
        PF_OUTPUT=$(python3 "$PORTFWD_TEST" 2>&1)
        PF_CODE=$?
        echo "$PF_OUTPUT" | grep -E '^(OK|FAILED|Ran )' || true
        PF_RAN=$(echo "$PF_OUTPUT" | sed -n 's/^Ran \([0-9]*\) tests.*/\1/p' | tail -1)
        if [ "$PF_CODE" -eq 0 ]; then
            [ -n "$PF_RAN" ] || PF_RAN=1
            PASS=$((PASS + PF_RAN)); TOTAL=$((TOTAL + PF_RAN))
        else
            PF_BAD=$(echo "$PF_OUTPUT" | sed -n 's/^FAILED (.*failures=\([0-9]*\).*/\1/p' | tail -1)
            PF_RAN=${PF_RAN:-1}; PF_BAD=${PF_BAD:-$PF_RAN}
            PASS=$((PASS + PF_RAN - PF_BAD)); FAIL=$((FAIL + PF_BAD)); TOTAL=$((TOTAL + PF_RAN))
            echo "$PF_OUTPUT" | tail -40
        fi
    fi
fi

source "$SCRIPT_DIR/tests/test-commands.sh"
source "$SCRIPT_DIR/tests/test-functions.sh"
source "$SCRIPT_DIR/tests/test-env.sh"
source "$SCRIPT_DIR/tests/test-name-args.sh"
source "$SCRIPT_DIR/tests/test-flag-args.sh"
source "$SCRIPT_DIR/tests/test-debug-flag.sh"
source "$SCRIPT_DIR/tests/test-session-trap.sh"
source "$SCRIPT_DIR/tests/test-docker-modes.sh"
source "$SCRIPT_DIR/tests/test-portfwd.sh"

# ─── Summary ─────────────────────────────────────────────────────────

echo ""
echo "═══════════════════════════════════════════════════════════"
echo -e "  Test Results: ${GREEN}$PASS passed${NC}, ${RED}$FAIL failed${NC}, $TOTAL total"
echo "═══════════════════════════════════════════════════════════"

if [ "$FAIL" -gt 0 ]; then
    echo -e "\n${RED}Some tests FAILED.${NC}"
    exit 1
else
    echo -e "\n${GREEN}All tests PASSED!${NC}"
    exit 0
fi
