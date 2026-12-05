#!/usr/bin/env bash
# tests/test_run_sh_static.sh
#
# Static analysis tests for the current files-alpine/run.sh database flow.
# No Docker, no database, no network required. The restored entrypoint performs
# direct, idempotent schema initialization instead of the removed
# do_all_you_can_do.pl path.
#
# Exit code: 0 = all tests passed, 1 = at least one failure.

set -euo pipefail

RUN_SH="$(cd "$(dirname "$0")/.." && pwd)/files-alpine/run.sh"

# ── tiny TAP-style helper ────────────────────────────────────────────────────
PASS=0; FAIL=0; _N=0
ok() {
    _N=$(( _N + 1 ))
    echo "ok ${_N} - $1"
    PASS=$(( PASS + 1 ))
}
not_ok() {
    _N=$(( _N + 1 ))
    echo "not ok ${_N} - $1"
    FAIL=$(( FAIL + 1 ))
}
assert_contains() {
    local desc="$1"; local pattern="$2"
    if grep -qF -- "${pattern}" "${RUN_SH}"; then
        ok "${desc}"
    else
        not_ok "${desc} (pattern not found: ${pattern})"
    fi
}
assert_not_contains() {
    local desc="$1"; local pattern="$2"
    if ! grep -qF -- "${pattern}" "${RUN_SH}"; then
        ok "${desc}"
    else
        not_ok "${desc} (unexpected pattern found: ${pattern})"
    fi
}
# ─────────────────────────────────────────────────────────────────────────────

echo "TAP version 14"
echo "# Static checks on files-alpine/run.sh"
echo "# Verifying idempotent Alpine database bootstrap behavior"
echo ""

assert_contains "run.sh waits for the configured database" 'Waiting for database...'
assert_contains "run.sh authenticates through the Koha DB user" 'mysql -h ${DB_HOST} -u ${DB_USER}'
assert_contains "run.sh detects the systempreferences table" 'systempreferences LIMIT 1'
assert_contains "run.sh identifies an empty database" 'Database appears to be empty. Initializing schema...'
assert_contains "run.sh loads the base schema" 'installer/data/mysql/kohastructure.sql'
assert_contains "run.sh loads mandatory data" 'installer/data/mysql/mandatory/*.sql'
assert_contains "run.sh runs schema upgrades idempotently" 'installer/data/mysql/updatedatabase.pl'
assert_contains "run.sh writes the current-run completion marker" '.alpine-bootstrap-complete'
assert_contains "run.sh clears a stale completion marker at start" 'rm -f /kohadevbox/koha/.alpine-bootstrap-complete'
assert_contains "run.sh reaches service startup after database work" '# --- Apache + Plack + supervision'

# ── summary ──────────────────────────────────────────────────────────────────
echo ""
echo "1..${_N}"
echo "# Passed: ${PASS}  Failed: ${FAIL}"
[[ ${FAIL} -eq 0 ]] && exit 0 || exit 1
