#!/usr/bin/env bash
# Bring OpenSearch-3.6 up from zero, then validate cluster/auth state.
#
# Flow:
# 1) Clean reset (containers/networks for this project + bind data + certs + local image tag)
# 2) Regenerate certs and internal user hashes
# 3) Rebuild image
# 4) Start os01-os05
# 5) Validate health/auth; auto-apply initial_api_calls.sh if auth drift is detected
# 6) Start dashboards
# 7) Run end-of-flow tests

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "${SCRIPT_DIR}"

OS_ENV_FILE="${SCRIPT_DIR}/.env"
AUTH_TEST_SCRIPT="${SCRIPT_DIR}/../tests/test_opensearch_os01_auth_integration.sh"
DATA_ROOT_DIR="${SCRIPT_DIR}/assets/opensearch/data"
NODE_DATA_DIRS=(
    "${DATA_ROOT_DIR}/os01data"
    "${DATA_ROOT_DIR}/os02data"
    "${DATA_ROOT_DIR}/os03data"
    "${DATA_ROOT_DIR}/os04data"
    "${DATA_ROOT_DIR}/os05data"
)

SCRIPT_START_EPOCH="$(date +%s)"
LAST_PROBE_CODE=""
LAST_PROBE_BODY=""

elapsed() {
    echo $(( $(date +%s) - SCRIPT_START_EPOCH ))
}

log() {
    printf '[%s] [raise-from-ground-up] [+%04ds] %s\n' \
        "$(date '+%Y-%m-%d %H:%M:%S')" "$(elapsed)" "$*"
}

die() {
    printf '[%s] [raise-from-ground-up] [+%04ds] ERROR: %s\n' \
        "$(date '+%Y-%m-%d %H:%M:%S')" "$(elapsed)" "$*" >&2
    exit 1
}

require_cmd() {
    command -v "$1" >/dev/null 2>&1 || die "Missing required command: $1"
}

prepare_node_data_dirs() {
    local dir
    for dir in "${NODE_DATA_DIRS[@]}"; do
        mkdir -p "${dir}"
    done
}

fix_node_data_permissions() {
    local image_tag
    image_tag="kosson/opensearch-icu:${OPEN_SEARCH_VERSION:-3.6.0}"

    prepare_node_data_dirs

    # Use a root process in the freshly built OpenSearch image to ensure bind mounts
    # are writable by the runtime user (uid:gid 1000:1000) on all hosts.
    docker run --rm --user 0 \
        -v "${DATA_ROOT_DIR}:/data" \
        "${image_tag}" \
        bash -lc 'chown -R 1000:1000 /data && chmod -R u+rwX,g+rwX,o-rwx /data'
}

snapshot_opensearch_debug_state() {
    local node

    log "---- container states ----"
    docker compose ps -a os01 os02 os03 os04 os05 dashboards || true
    for node in os01 os02 os03 os04 os05; do
        docker inspect "${node}" \
            --format "${node}: state={{.State.Status}} health={{if .State.Health}}{{.State.Health.Status}}{{else}}none{{end}} restarts={{.RestartCount}} exit={{.State.ExitCode}}" \
            2>/dev/null || log "${node}: container is absent"
    done

    log "---- recent OpenSearch errors from all nodes ----"
    for node in os01 os02 os03 os04 os05; do
        log "${node}: last 60 log lines containing startup/security/transport errors"
        docker logs --tail 600 "${node}" 2>/dev/null \
            | grep -Ei 'error|exception|timeout|security|master|cluster|initialized|started' \
            | tail -60 || true
    done

    log "---- cluster health via admin certificate ----"
    curl -ksS --connect-timeout 5 --max-time 15 \
        --cert assets/ssl/admin.pem --key assets/ssl/admin-key.pem \
        https://localhost:9200/_cluster/health?pretty || true

    log "---- Security API health via admin certificate ----"
    curl -ksS --connect-timeout 5 --max-time 15 \
        --cert assets/ssl/admin.pem --key assets/ssl/admin-key.pem \
        https://localhost:9200/_plugins/_security/api/internalusers || true

    log "---- cluster health via configured admin password ----"
    curl -ksS --connect-timeout 5 --max-time 15 \
        -u "admin:${OPENSEARCH_INITIAL_ADMIN_PASSWORD}" \
        https://localhost:9200/_cluster/health?pretty || true

    log "---- security index and node list ----"
    curl -ksS --connect-timeout 5 --max-time 15 \
        --cert assets/ssl/admin.pem --key assets/ssl/admin-key.pem \
        https://localhost:9200/_cat/indices/.opendistro_security?v || true
    curl -ksS --connect-timeout 5 --max-time 15 \
        --cert assets/ssl/admin.pem --key assets/ssl/admin-key.pem \
        https://localhost:9200/_cat/nodes?v || true
}

wait_for_os01_healthy() {
    local timeout_s="${1:-300}"
    local start now waited status previous_status="" last_report=0
    local health_output state exit_code restarts
    start="$(date +%s)"

    log "Waiting for os01 health (timeout ${timeout_s}s, poll 5s)..."
    while true; do
        status="$(docker inspect os01 --format '{{if .State.Health}}{{.State.Health.Status}}{{else}}{{.State.Status}}{{end}}' 2>/dev/null || true)"
        state="$(docker inspect os01 --format '{{.State.Status}}' 2>/dev/null || true)"
        exit_code="$(docker inspect os01 --format '{{.State.ExitCode}}' 2>/dev/null || echo unknown)"
        restarts="$(docker inspect os01 --format '{{.RestartCount}}' 2>/dev/null || echo unknown)"

        if [[ "${status}" != "${previous_status}" ]]; then
            log "os01 state transition: '${previous_status:-absent}' -> '${status:-unknown}' (container=${state:-absent}, restarts=${restarts}, exit=${exit_code})"
            previous_status="${status}"
        fi

        if [[ "${status}" == "healthy" ]]; then
            log "os01 Docker healthcheck passed after $(( $(date +%s) - start ))s."
            return 0
        fi

        if [[ "${state}" == "exited" || "${state}" == "dead" ]]; then
            snapshot_opensearch_debug_state
            die "os01 stopped before becoming healthy (state=${state}, exit=${exit_code})."
        fi

        if docker logs --tail 120 os01 2>/dev/null | grep -q 'AccessDeniedException: /usr/share/opensearch/data/nodes'; then
            snapshot_opensearch_debug_state
            die "os01 cannot write to bind-mounted data path. Check assets/opensearch/data ownership."
        fi

        if docker logs --since 30s os01 2>/dev/null | grep -Eq 'TimeoutException.*INTERNALUSERS|failed to load security configuration|Security not initialized'; then
            log "Observed OpenSearch Security initialization lag in the latest 30s of os01 logs; continuing to monitor."
        fi

        now="$(date +%s)"
        waited=$(( now - start ))
        if (( waited - last_report >= 15 )); then
            health_output="$(docker inspect os01 --format '{{json .State.Health.Log}}' 2>/dev/null || true)"
            log "Health progress: ${waited}/${timeout_s}s, status=${status:-unknown}. Latest health output: ${health_output:0:300}"
            docker compose ps os01 os02 os03 os04 os05 || true
            last_report="${waited}"
        fi

        if (( waited >= timeout_s )); then
            snapshot_opensearch_debug_state
            die "Timed out waiting for os01 to become healthy (${timeout_s}s; last status=${status:-unknown})."
        fi
        sleep 5
    done
}

probe_admin_auth() {
    local body_file
    body_file="$(mktemp)"
    LAST_PROBE_CODE="$(curl -ksS --connect-timeout 5 --max-time 20 \
        -o "${body_file}" -w '%{http_code}' \
        -u "admin:${OPENSEARCH_INITIAL_ADMIN_PASSWORD}" \
        https://localhost:9200/_cat/nodes?pretty || true)"
    LAST_PROBE_BODY="$(tr '\n' ' ' < "${body_file}" | sed -E 's/[[:space:]]+/ /g' | cut -c1-300)"
    rm -f "${body_file}"
    [[ "${LAST_PROBE_CODE}" == "200" ]]
}

wait_for_http_200_with_admin() {
    local timeout_s="${1:-180}"
    local start now waited consecutive=0 required=3 last_report=0 last_code="__unset__"
    start="$(date +%s)"

    log "Waiting for stable admin authentication (timeout ${timeout_s}s, poll 3s, require ${required} consecutive HTTP 200 responses)..."
    while true; do
        if probe_admin_auth; then
            consecutive=$(( consecutive + 1 ))
            log "Admin auth result: HTTP 200 (${consecutive}/${required} consecutive)."
            if (( consecutive >= required )); then
                log "Admin authentication is stable."
                return 0
            fi
        else
            consecutive=0
            if [[ "${LAST_PROBE_CODE}" != "${last_code}" ]]; then
                log "Admin auth transition: HTTP ${LAST_PROBE_CODE:-000}. Body: ${LAST_PROBE_BODY:-<empty>}"
                last_code="${LAST_PROBE_CODE}"
            fi
        fi

        now="$(date +%s)"
        waited=$(( now - start ))
        if (( waited - last_report >= 15 )); then
            log "Admin auth progress: ${waited}/${timeout_s}s, last HTTP ${LAST_PROBE_CODE:-000}."
            docker compose ps os01 os02 os03 os04 os05 || true
            last_report="${waited}"
        fi
        if (( waited >= timeout_s )); then
            log "Admin auth did not stabilize within ${timeout_s}s (last HTTP ${LAST_PROBE_CODE:-000}). Capturing diagnostics."
            snapshot_opensearch_debug_state
            return 1
        fi
        sleep 3
    done
}

wait_for_dashboards_ready() {
    local timeout_s="${1:-240}"
    local start now waited code state last_report=0 last_code="__unset__"
    start="$(date +%s)"

    log "Waiting for Dashboards HTTP readiness (timeout ${timeout_s}s, poll 5s)..."
    while true; do
        state="$(docker inspect dashboards --format '{{.State.Status}}' 2>/dev/null || true)"
        code="$(curl -sS --connect-timeout 5 --max-time 15 -o /dev/null -w '%{http_code}' \
            http://localhost:5601/ || true)"

        if [[ "${state}" == "exited" || "${state}" == "dead" ]]; then
            docker logs --tail 200 dashboards 2>/dev/null || true
            die "Dashboards stopped before becoming ready (state=${state})."
        fi
        if [[ "${code}" =~ ^(200|302)$ ]]; then
            log "Dashboards is ready (HTTP ${code})."
            return 0
        fi
        if [[ "${code}" != "${last_code}" ]]; then
            log "Dashboards readiness transition: HTTP ${code:-000}, container=${state:-absent}."
            last_code="${code}"
        fi

        now="$(date +%s)"
        waited=$(( now - start ))
        if (( waited - last_report >= 15 )); then
            log "Dashboards progress: ${waited}/${timeout_s}s, HTTP=${code:-000}, container=${state:-absent}."
            docker logs --since 30s dashboards 2>/dev/null \
                | grep -Ei 'error|warn|server running|ready|listening' | tail -20 || true
            last_report="${waited}"
        fi
        if (( waited >= timeout_s )); then
            docker compose ps dashboards || true
            docker logs --tail 200 dashboards || true
            die "Dashboards did not become HTTP-ready within ${timeout_s}s (last HTTP ${code:-000})."
        fi
        sleep 5
    done
}

wait_for_green_cluster() {
    local timeout_s="${1:-300}"
    local start now waited response status previous_status="__unset__"
    local active_shards unassigned initializing relocating pending last_report=0
    start="$(date +%s)"

    log "Waiting for cluster status=green (timeout ${timeout_s}s, poll 5s)..."
    while true; do
        response="$(curl -ksS --connect-timeout 5 --max-time 20 \
            -u "admin:${OPENSEARCH_INITIAL_ADMIN_PASSWORD}" \
            https://localhost:9200/_cluster/health?pretty || true)"
        status="$(grep -o '"status"[[:space:]]*:[[:space:]]*"[a-z]*"' <<< "${response}" \
            | cut -d'"' -f4 | head -1 || true)"

        if [[ "${status}" != "${previous_status}" ]]; then
            log "Cluster health transition: '${previous_status:-unknown}' -> '${status:-unavailable}'."
            previous_status="${status}"
        fi
        if [[ "${status}" == "green" ]]; then
            log "Cluster reached green status after $(( $(date +%s) - start ))s."
            return 0
        fi

        now="$(date +%s)"
        waited=$(( now - start ))
        if (( waited - last_report >= 15 || waited == 0 )); then
            active_shards="$(grep -o '"active_shards"[[:space:]]*:[[:space:]]*[0-9]*' <<< "${response}" | grep -o '[0-9]*' | head -1 || true)"
            unassigned="$(grep -o '"unassigned_shards"[[:space:]]*:[[:space:]]*[0-9]*' <<< "${response}" | grep -o '[0-9]*' | head -1 || true)"
            initializing="$(grep -o '"initializing_shards"[[:space:]]*:[[:space:]]*[0-9]*' <<< "${response}" | grep -o '[0-9]*' | head -1 || true)"
            relocating="$(grep -o '"relocating_shards"[[:space:]]*:[[:space:]]*[0-9]*' <<< "${response}" | grep -o '[0-9]*' | head -1 || true)"
            pending="$(grep -o '"number_of_pending_tasks"[[:space:]]*:[[:space:]]*[0-9]*' <<< "${response}" | grep -o '[0-9]*' | head -1 || true)"
            log "Green progress: ${waited}/${timeout_s}s, status=${status:-unknown}, active=${active_shards:-?}, unassigned=${unassigned:-?}, initializing=${initializing:-?}, relocating=${relocating:-?}, pending_tasks=${pending:-?}."
            last_report="${waited}"
        fi

        if (( waited >= timeout_s )); then
            log "Cluster did not reach green within ${timeout_s}s; collecting shard allocation diagnostics."
            curl -ksS -u "admin:${OPENSEARCH_INITIAL_ADMIN_PASSWORD}" \
                'https://localhost:9200/_cat/shards?v&h=index,shard,prirep,state,unassigned.reason,node' || true
            curl -ksS -u "admin:${OPENSEARCH_INITIAL_ADMIN_PASSWORD}" \
                'https://localhost:9200/_cluster/allocation/explain?pretty' \
                -H 'Content-Type: application/json' -d '{}' || true
            snapshot_opensearch_debug_state
            die "Cluster remained '${status:-unavailable}' with ${unassigned:-unknown} unassigned shards."
        fi
        sleep 5
    done
}

require_cmd docker
require_cmd curl
require_cmd bash

[[ -f "${OS_ENV_FILE}" ]] || die "Missing ${OS_ENV_FILE}. Create/configure it before running this script."

set -a
# shellcheck disable=SC1091
source "${OS_ENV_FILE}"
set +a

[[ -n "${OPENSEARCH_INITIAL_ADMIN_PASSWORD:-}" ]] || die "OPENSEARCH_INITIAL_ADMIN_PASSWORD is not set in ${OS_ENV_FILE}."

on_unhandled_error() {
    local rc=$?
    local line="${BASH_LINENO[0]:-unknown}"
    trap - ERR
    log "Unhandled failure at script line ${line} (exit ${rc}); capturing cluster state."
    snapshot_opensearch_debug_state
    exit "${rc}"
}
trap on_unhandled_error ERR

log "Step 1/8 BEGIN: Reset OpenSearch project to zero state."
bash ./restart-to-clear-cluster.sh
log "Step 1/8 COMPLETE: Containers, generated data, certs, and old local image removed."

log "Step 2/8 BEGIN: Regenerate certificates and internal user hashes."
bash ./opensearch_local_certificates_creator.sh
log "Step 2/8 COMPLETE: Certificates and password hashes regenerated."

log "Step 3/8 BEGIN: Build os01 image (shared by os01-os05)."
docker compose build os01
log "Step 3/8 COMPLETE: OpenSearch image is available for all nodes."

log "Step 3b/8 BEGIN: Ensure bind-mounted data directories are writable by uid 1000."
fix_node_data_permissions
log "Step 3b/8 COMPLETE: Data directory ownership and modes corrected."

log "Step 4/8 BEGIN: Start OpenSearch nodes os01-os05."
docker compose up -d os01 os02 os03 os04 os05
for node in os01 os02 os03 os04 os05; do
    docker inspect "${node}" --format "${node}: state={{.State.Status}}, health={{if .State.Health}}{{.State.Health.Status}}{{else}}none{{end}}" 2>/dev/null || true
done
log "Step 4/8 COMPLETE: All requested containers accepted by Docker; now monitoring readiness."

log "Step 5/8 BEGIN: Wait for os01 healthcheck and report startup transitions."
wait_for_os01_healthy 360
log "Step 5/8 COMPLETE: os01 reports healthy."

log "Step 6/8 BEGIN: Validate admin authentication and Security API state."
if wait_for_http_200_with_admin 180; then
    log "Auth was already usable with the configured .env password."
else
    log "Initial auth did not stabilize. Waiting for the Security API and applying live configuration idempotently."
    set -a
    # shellcheck disable=SC1091
    source .env
    set +a
    if ! bash ./initial_api_calls.sh; then
        snapshot_opensearch_debug_state
        die "initial_api_calls.sh could not repair the live security state."
    fi
    if ! wait_for_http_200_with_admin 240; then
        snapshot_opensearch_debug_state
        die "Security API updates completed, but admin password authentication remained unstable."
    fi
fi
log "Step 6/8 COMPLETE: Admin authentication is stable."

log "Step 7/8 BEGIN: Start OpenSearch Dashboards after node/auth validation."
docker compose up -d dashboards
wait_for_dashboards_ready 240
log "Step 7/8 COMPLETE: Dashboards container is running and HTTP-ready."

log "Step 8/8 BEGIN: Run final container, cluster, and auth checks."
if ! docker compose ps os01 os02 os03 os04 os05 dashboards; then
    die "docker compose ps failed."
fi

wait_for_green_cluster 300
health_response="$(curl -ksS --connect-timeout 5 --max-time 30 \
    -u "admin:${OPENSEARCH_INITIAL_ADMIN_PASSWORD}" \
    https://localhost:9200/_cluster/health?pretty || true)"
node_count="$(grep -o '"number_of_nodes"[[:space:]]*:[[:space:]]*[0-9]*' <<< "${health_response}" \
    | grep -o '[0-9]*' | head -1 || true)"
cluster_status="$(grep -o '"status"[[:space:]]*:[[:space:]]*"[a-z]*"' <<< "${health_response}" \
    | cut -d'"' -f4 | head -1 || true)"
log "Final cluster response: status=${cluster_status:-unknown}, nodes=${node_count:-unknown}."
[[ "${node_count:-}" == "5" ]] || {
    snapshot_opensearch_debug_state
    die "Expected number_of_nodes=5, got '${node_count:-unknown}'."
}
if [[ "${cluster_status}" != "green" ]]; then
    snapshot_opensearch_debug_state
    die "Cluster must be green before success, got '${cluster_status:-unknown}'."
fi

if [[ -x "${AUTH_TEST_SCRIPT}" || -f "${AUTH_TEST_SCRIPT}" ]]; then
    if ! bash "${AUTH_TEST_SCRIPT}"; then
        snapshot_opensearch_debug_state
        die "Authentication integration test failed."
    fi
else
    die "Missing auth test script at ${AUTH_TEST_SCRIPT}."
fi
log "Step 8/8 COMPLETE: Final checks and tests passed."

log "SUCCESS: OpenSearch cluster raised from zero and validation tests passed."
log "Cluster status=${cluster_status}, nodes=${node_count}"
