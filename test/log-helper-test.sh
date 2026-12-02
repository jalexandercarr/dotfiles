#!/bin/bash
# log-helper-test.sh - Verify with_spinner reports results under `set -e`,
# which every install script that uses it turns on.
#
# Usage: ./test/log-helper-test.sh

set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DOTFILES_DIR="$(dirname "$SCRIPT_DIR")"
HELPER="$DOTFILES_DIR/home/dot_local/bin/executable_chezmoi-log-helper.sh"

TEST_HOME="$(mktemp -d)"
trap 'rm -rf "$TEST_HOME"' EXIT
LOG="$TEST_HOME/.local/log/chezmoi/latest.log"
FAILURE_LOG_PREFIX="Command failed with exit code"

PASSED=0
FAILED=0

# Usage: check <description> <haystack> <needle> <present|absent>
check() {
    local desc="$1" haystack="$2" needle="$3" expected="$4"
    local actual="absent"
    [[ "$haystack" == *"$needle"* ]] && actual="present"
    if [[ "$actual" == "$expected" ]]; then
        echo "[PASS] $desc"
        PASSED=$((PASSED + 1))
    else
        echo "[FAIL] $desc (expected '$needle' to be $expected)"
        FAILED=$((FAILED + 1))
    fi
}

# command exit code | ✓ | ✗ | failure logged | caller continues
CASES=(
    "0|present|absent|absent|present"
    "1|absent|present|present|absent"
    "7|absent|present|present|absent"
)

for row in "${CASES[@]}"; do
    IFS='|' read -r code done_mark fail_mark logged continues <<< "$row"
    rm -rf "$TEST_HOME/.local"

    # CHEZMOI_LOG_INITIALIZED is unset so the helper always creates its log here.
    output=$(env -u CHEZMOI_LOG_INITIALIZED HOME="$TEST_HOME" bash -c '
        source "$1"
        set -euo pipefail
        with_spinner "step" bash -c "exit $2"
        echo "caller continued"
    ' _ "$HELPER" "$code" 2>&1)
    status=$?

    check "exit $code: status is propagated" "status=$status;" "status=$code;" present
    check "exit $code: ✓ is $done_mark" "$output" "✓" "$done_mark"
    check "exit $code: ✗ is $fail_mark" "$output" "✗" "$fail_mark"
    check "exit $code: failure log entry is $logged" "$(cat "$LOG")" "$FAILURE_LOG_PREFIX $code:" "$logged"
    check "exit $code: code after with_spinner is $continues" "$output" "caller continued" "$continues"
done

echo ""
echo "Passed: $PASSED, Failed: $FAILED"
[[ $FAILED -eq 0 ]]
