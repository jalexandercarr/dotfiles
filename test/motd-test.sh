#!/bin/bash
# motd-test.sh - Exercise motd's user line, cache display, and background refresh.
#
# Usage: ./test/motd-test.sh [path-to-motd]
#
# Defaults to the repo's home/dot_local/bin/executable_motd. Runs on the host
# (no container needed) and never touches the network or real package
# managers: chezmoi is stubbed, and tests that would refresh package updates
# hold the refresh lock so the spawned refresh exits immediately.

set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DOTFILES_DIR="$(dirname "$SCRIPT_DIR")"
MOTD="${1:-$DOTFILES_DIR/home/dot_local/bin/executable_motd}"

# How long to wait for a background refresh to write its cache
REFRESH_TIMEOUT_SECONDS=10
HOUR_SECONDS=3600
DAY_SECONDS=86400

PASSED=0
FAILED=0

WORK_DIR="$(mktemp -d)"
trap 'rm -rf "$WORK_DIR"' EXIT

STUB_DIR="$WORK_DIR/bin"
mkdir -p "$STUB_DIR"
# chezmoi stub: 2 upstream commits, 3 locally changed files
cat > "$STUB_DIR/chezmoi" <<'STUB'
#!/bin/sh
case "$1" in
    git)
        case "$3" in
            rev-list) echo 2 ;;
        esac
        ;;
    status) printf ' M .bashrc\n M .zshrc\n M .profile\n' ;;
esac
STUB
chmod +x "$STUB_DIR/chezmoi"

pass() { echo "[PASS] $1"; ((PASSED++)); }
fail() { echo "[FAIL] $1"; ((FAILED++)); }

# Fresh cache directory per scenario
new_cache() {
    CACHE_HOME="$(mktemp -d "$WORK_DIR/cache.XXXXXX")"
    CACHE_DIR="$CACHE_HOME/motd"
    mkdir -p "$CACHE_DIR"
}

# Usage: write_cache <name> <key=value>...
write_cache() {
    local name="$1"
    shift
    printf '%s\n' "$@" > "$CACHE_DIR/$name"
}

# Hold the refresh lock as this (live) test process
hold_lock() {
    mkdir -p "$CACHE_DIR/refresh.lock"
    echo "$$" > "$CACHE_DIR/refresh.lock/pid"
}

# Run motd with the scenario's cache and stubs, colors stripped
run_motd() {
    XDG_CACHE_HOME="$CACHE_HOME" PATH="$STUB_DIR:$PATH" bash "$MOTD" "$@" 2>&1 |
        sed -E $'s/\x1b\\[[0-9;]*m//g'
}

# Usage: assert_contains <description> <haystack> <needle>
assert_contains() {
    if [[ "$2" == *"$3"* ]]; then
        pass "$1"
    else
        fail "$1 (expected to find '$3')"
        printf '%s\n' "$2" | sed 's/^/    | /'
    fi
}

# Wait until FILE's checked_at differs from OLD_VALUE
wait_for_refresh() {
    local file="$1" old_value="$2" i
    for ((i = 0; i < REFRESH_TIMEOUT_SECONDS * 10; i++)); do
        if [[ -f "$file" ]] && ! grep -qx "checked_at=$old_value" "$file"; then
            return 0
        fi
        sleep 0.1
    done
    return 1
}

now=$(date +%s)

echo "== user line =="
new_cache
hold_lock
output=$(run_motd)
assert_contains "TestMotd_UserLine_ShowsInvokingUser" "$output" "User         $(id -un)"

echo "== cached results =="
new_cache
write_cache updates "checked_at=$((now - 3 * HOUR_SECONDS))" has_pkg_manager=1 count=12
write_cache chezmoi "checked_at=$now" installed=1 local_changes=3 upstream_commits=0
output=$(run_motd)
assert_contains "TestMotd_FreshUpdatesCache_ShowsCountAndAge" "$output" "12 packages available (checked 3h ago)"
assert_contains "TestMotd_LocalChezmoiChanges_SuggestsApply" "$output" "3 files need update (run: chezmoi apply) (checked just now)"

new_cache
write_cache updates "checked_at=$now" has_pkg_manager=0 count=0
write_cache chezmoi "checked_at=$now" installed=1 local_changes=3 upstream_commits=2
output=$(run_motd)
assert_contains "TestMotd_NoPackageManager_ShowsNA" "$output" "Updates      N/A"
assert_contains "TestMotd_UpstreamCommits_SuggestsUpdate" "$output" "2 upstream commits (run: chezmoi update)"

new_cache
write_cache updates "checked_at=$now" has_pkg_manager=1 count=0
write_cache chezmoi "checked_at=$now" installed=0 local_changes=0 upstream_commits=0
output=$(run_motd)
assert_contains "TestMotd_ChezmoiMissing_ShowsNotInstalled" "$output" "Chezmoi      not installed"

new_cache
write_cache updates "checked_at=$((now - 2 * DAY_SECONDS))" has_pkg_manager=1 count=5
write_cache chezmoi "checked_at=$now" installed=1 local_changes=0 upstream_commits=0
hold_lock
output=$(run_motd)
assert_contains "TestMotd_UpToDate_ShowsCheckmark" "$output" "✓ Up to date"
assert_contains "TestMotd_StaleCache_StillShowsLastResult" "$output" "5 packages available (checked 2d ago)"

echo "== missing or corrupt cache =="
new_cache
hold_lock
output=$(run_motd)
assert_contains "TestMotd_NoCache_ShowsChecking" "$output" "Updates      checking…"

new_cache
hold_lock
marker="$WORK_DIR/injected"
write_cache updates "checked_at=$now" "has_pkg_manager=\$(touch $marker)" count=1
output=$(run_motd)
assert_contains "TestMotd_CorruptCache_ShowsChecking" "$output" "Updates      checking…"
if [[ ! -e "$marker" ]]; then
    pass "TestMotd_CorruptCache_IsNotExecuted"
else
    fail "TestMotd_CorruptCache_IsNotExecuted (cache contents ran as code)"
fi

echo "== background refresh =="
new_cache
write_cache updates "checked_at=$now" has_pkg_manager=1 count=0
stale_checked_at=$((now - 2 * HOUR_SECONDS))
write_cache chezmoi "checked_at=$stale_checked_at" installed=1 local_changes=0 upstream_commits=0
run_motd >/dev/null
if wait_for_refresh "$CACHE_DIR/chezmoi" "$stale_checked_at"; then
    pass "TestMotd_StaleCache_RefreshesInBackground"
    assert_contains "TestMotd_BackgroundRefresh_RecordsStubResults" "$(cat "$CACHE_DIR/chezmoi")" "upstream_commits=2"
else
    fail "TestMotd_StaleCache_RefreshesInBackground (cache not refreshed within ${REFRESH_TIMEOUT_SECONDS}s)"
fi

new_cache
hold_lock
run_motd --refresh chezmoi >/dev/null
if [[ ! -f "$CACHE_DIR/chezmoi" ]]; then
    pass "TestMotdRefresh_LockHeldByLiveProcess_Skips"
else
    fail "TestMotdRefresh_LockHeldByLiveProcess_Skips (refresh ran despite the lock)"
fi

new_cache
mkdir -p "$CACHE_DIR/refresh.lock"
# A PID that can't be running: above the kernel's maximum on Linux and macOS
echo 99999999 > "$CACHE_DIR/refresh.lock/pid"
run_motd --refresh chezmoi >/dev/null
if [[ -f "$CACHE_DIR/chezmoi" && ! -d "$CACHE_DIR/refresh.lock" ]]; then
    pass "TestMotdRefresh_LockFromDeadProcess_TakesOverAndReleases"
else
    fail "TestMotdRefresh_LockFromDeadProcess_TakesOverAndReleases"
fi
assert_contains "TestMotdRefresh_Chezmoi_CountsLocalChanges" "$(cat "$CACHE_DIR/chezmoi" 2>/dev/null)" "local_changes=3"

echo "== usage =="
new_cache
XDG_CACHE_HOME="$CACHE_HOME" bash "$MOTD" --refresh bogus >/dev/null 2>&1
status=$?
if [[ "$status" -eq 2 ]]; then
    pass "TestMotdRefresh_UnknownCheck_ExitsWithUsageError"
else
    fail "TestMotdRefresh_UnknownCheck_ExitsWithUsageError (exit $status)"
fi

echo ""
echo "Passed: $PASSED  Failed: $FAILED"
(( FAILED == 0 ))
