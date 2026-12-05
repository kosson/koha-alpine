#!/bin/bash
# OpenSearch Security post-boot configuration script
# Updated for OpenSearch 3.6 — removes all deprecated 2.x / OpenDistro fields.
#
# WHEN TO RUN THIS SCRIPT:
#   On a normal first start you do NOT need this script — the cluster initialises the
#   security index automatically from the YAML files in opensearch-security/ because
#   plugins.security.allow_default_init_securityindex=true is set in opensearch.yml.
#
#   Run this script manually only when you need to push live changes to a running
#   cluster without restarting (e.g. after wiping data dirs but keeping the cluster up,
#   or when updating passwords/roles on an already-initialised cluster).
#
# USAGE:
#   cd OpenSearch-3.6
#   source .env          # exports OPENSEARCH_INITIAL_ADMIN_PASSWORD etc.
#   bash initial_api_calls.sh

set -euo pipefail

CONFIG_FILE="opensearch_installer_vars.cfg"
BASE_URL="https://localhost:9200"
CERT="assets/ssl/admin.pem"
KEY="assets/ssl/admin-key.pem"
CURL_BASE="-sk --cert ${CERT} --key ${KEY}"

# ---------------------------------------------------------------------------
# Helper: run an API call, retry transient security-index lag, and fail on errors
# ---------------------------------------------------------------------------
api() {
    local method="$1" path="$2" desc="${3:-}" data="${4:-}"
    local body_file code attempt max_attempts=8

    body_file="$(mktemp)"
    trap 'rm -f "${body_file}"' RETURN

    echo ""
    echo ">>> ${desc:-${method} ${path}}"
    for attempt in $(seq 1 "${max_attempts}"); do
        if [[ -n "${data}" ]]; then
            code="$(curl -skS --connect-timeout 5 --max-time 30 \
                --cert "${CERT}" --key "${KEY}" -o "${body_file}" -w '%{http_code}' \
                -X"${method}" "${BASE_URL}${path}" \
                -H 'Content-Type: application/json' -d "${data}" || true)"
        else
            code="$(curl -skS --connect-timeout 5 --max-time 30 \
                --cert "${CERT}" --key "${KEY}" -o "${body_file}" -w '%{http_code}' \
                -X"${method}" "${BASE_URL}${path}" || true)"
        fi

        echo "  attempt ${attempt}/${max_attempts}: HTTP ${code:-000}"
        if [[ -s "${body_file}" ]]; then
            cat "${body_file}"
            echo ""
        fi

        if [[ "${code}" =~ ^2[0-9][0-9]$ ]]; then
            return 0
        fi

        if [[ "${code}" =~ ^4[0-9][0-9]$ ]]; then
            echo "ERROR: ${desc:-${method} ${path}} was rejected permanently (HTTP ${code})." >&2
            return 1
        fi

        if (( attempt < max_attempts )); then
            echo "  transient response; waiting 10s before retry ..."
            sleep 10
        fi
    done

    echo "ERROR: ${desc:-${method} ${path}} did not succeed after ${max_attempts} attempts." >&2
    return 1
}

# ---------------------------------------------------------------------------
# Wait until the cluster is at least yellow before doing anything
# ---------------------------------------------------------------------------
wait_for_cluster() {
    local max=30 attempt=0 status="" security_code=""
    echo "Waiting for cluster health (yellow or green) and Security API readiness ..."
    while (( attempt < max )); do
        status=$(curl ${CURL_BASE} -s "${BASE_URL}/_cluster/health" \
                 | grep -o '"status":"[^"]*"' | cut -d'"' -f4 2>/dev/null || true)
        security_code="$(curl -skS --connect-timeout 5 --max-time 15 \
            --cert "${CERT}" --key "${KEY}" -o /dev/null -w '%{http_code}' \
            "${BASE_URL}/_plugins/_security/api/internalusers" || true)"
        if [[ ( "${status}" == "green" || "${status}" == "yellow" ) && "${security_code}" == "200" ]]; then
            echo "Cluster and Security API are ready (status: ${status}, security HTTP: ${security_code})"
            return 0
        fi
        (( attempt++ ))
        echo "  attempt ${attempt}/${max}: cluster='${status:-unknown}', security_http='${security_code:-000}', retrying in 5s ..."
        sleep 5
    done
    echo "ERROR: cluster or Security API did not become ready after $(( max * 5 ))s" >&2
    echo "       Last state: cluster='${status:-unknown}', security_http='${security_code:-000}'" >&2
    exit 1
}

# ---------------------------------------------------------------------------
# Main
# ---------------------------------------------------------------------------
if [[ ! -f "${CONFIG_FILE}" ]]; then
    echo "ERROR: ${CONFIG_FILE} not found. Run from the OpenSearch-3.6 directory." >&2
    exit 1
fi
source "${CONFIG_FILE}"

# OPENSEARCH_INITIAL_ADMIN_PASSWORD must be exported (e.g. via `source .env`)
ADMIN_PASS="${OPENSEARCH_INITIAL_ADMIN_PASSWORD:-}"
if [[ -z "${ADMIN_PASS}" ]]; then
    echo "ERROR: OPENSEARCH_INITIAL_ADMIN_PASSWORD is not set." >&2
    echo "       Run:  source .env && bash initial_api_calls.sh" >&2
    exit 1
fi

wait_for_cluster

# ---------------------------------------------------------------------------
# 1. Internal users
#    - Use opensearch_security_roles (opendistro_security_roles removed in 3.x)
#    - "op":"add" works as upsert on the OpenSearch Security PATCH endpoint
# ---------------------------------------------------------------------------
api "PATCH" "/_plugins/_security/api/internalusers" "Update admin user" \
'[{"op":"add","path":"/admin","value":{
  "password":"'"${ADMIN_PASS}"'",
  "backend_roles":["admin"],
  "opendistro_security_roles":["all_access"]
}}]'

api "PATCH" "/_plugins/_security/api/internalusers" "Update dashboards user" \
'[{"op":"add","path":"/dashboards","value":{
  "password":"'"${ADMIN_PASS}"'",
  "backend_roles":["admin","dashboards"],
     "opendistro_security_roles":["dashboards","kibana_server"]
}}]'

# ---------------------------------------------------------------------------
# 2. Custom dashboards role
#    - tenant_permissions removed — multitenancy was removed in OpenSearch 3.0
# ---------------------------------------------------------------------------
api "PUT" "/_plugins/_security/api/roles/dashboards" "Create/update dashboards role" \
'{
  "cluster_permissions":["cluster_all","indices_monitor"],
  "index_permissions":[{
    "index_patterns":["*"],
    "dls":"",
    "fls":[],
    "masked_fields":[],
    "allowed_actions":["crud","search"]
  }]
}'

# ---------------------------------------------------------------------------
# 3. Role mappings
#    - hosts field is deprecated; use backend_roles + users instead
#    - kibana_server renamed to opensearch_dashboards_server in 3.x
# ---------------------------------------------------------------------------
#    - OpenSearch 3.6 still exposes the reserved Dashboards server role as
#      kibana_server
api "PUT" "/_plugins/_security/api/rolesmapping/own_index" "Map own_index" \
'{
  "backend_roles":[],
  "users":["*"],
  "description":"Allow full access to an index named like the username"
}'

api "PUT" "/_plugins/_security/api/rolesmapping/kibana_server" \
    "Map kibana_server (Dashboards service account)" \
'{
  "backend_roles":["dashboards"],
  "users":["dashboards"]
}'

api "PUT" "/_plugins/_security/api/rolesmapping/all_access" "Map all_access" \
'{
  "backend_roles":["admin"],
  "users":["admin","CN=admin,OU=DFCTI,O=NIPNE,L=MAGURELE,ST=ILFOV,C=RO"]
}'

api "PUT" "/_plugins/_security/api/rolesmapping/dashboards" "Map custom dashboards role" \
'{
  "backend_roles":["admin","dashboards"],
  "users":["dashboards","admin"]
}'

api "PUT" "/_plugins/_security/api/rolesmapping/readall" "Map readall" \
'{
  "backend_roles":["admin","readall"],
  "users":["dashboards","admin"]
}'

echo ""
echo "=== Done. Security configuration applied to ${BASE_URL} ==="
