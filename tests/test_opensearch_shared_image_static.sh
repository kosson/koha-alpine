#!/usr/bin/env bash
# Guard the OpenSearch single-image topology and legacy cleanup path.

set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
COMPOSE_FILE="${ROOT_DIR}/OpenSearch-3.6/docker-compose.yml"
RESET_SCRIPT="${ROOT_DIR}/OpenSearch-3.6/restart-to-clear-cluster.sh"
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

check() {
    local desc="$1"
    shift
    if "$@"; then
        ok "${desc}"
    else
        not_ok "${desc}"
    fi
}

build_count="$(awk '/^[[:space:]]+build:/{count++} END{print count+0}' "${COMPOSE_FILE}")"
shared_refs="$(grep -c 'image: kosson/opensearch-icu:' "${COMPOSE_FILE}" || true)"

echo "TAP version 14"
echo "# OpenSearch shared-image topology"
check "only os01 owns a build block" test "${build_count}" -eq 1
check "all five OpenSearch nodes reference the shared image" test "${shared_refs}" -eq 5
check "os02 has no build block" bash -c '! awk "/^  os02:/{inside=1; next} /^  [a-zA-Z0-9_-]+:/{inside=0} inside && /^[[:space:]]+build:/{found=1} END{exit !found}" "$1"' _ "${COMPOSE_FILE}"
check "reset removes the shared image" grep -q 'docker image rm "${IMAGE_TAG}"' "${RESET_SCRIPT}"
check "reset removes legacy per-node tags" grep -q 'legacy_tag="${COMPOSE_PROJECT_NAME_EFFECTIVE}-${node}:latest"' "${RESET_SCRIPT}"
check "reset normalizes OpenSearch-3.6 like Compose" bash -c 'printf "%s" OpenSearch-3.6 | tr "[:upper:]" "[:lower:]" | tr -d "." | sed -E "s/[^a-z0-9_-]+/-/g; s/^[^a-z0-9]+//; s/[^a-z0-9]+$//" | grep -qx opensearch-36'

echo ""
echo "1..${_N}"
echo "# Passed: ${PASS}  Failed: ${FAIL}"
[[ ${FAIL} -eq 0 ]]
