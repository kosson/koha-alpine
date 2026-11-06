#!/usr/bin/env bash
# Verifies that an Alpine test project gets its own named volumes and containers.

set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
COMPOSE_FILE="${ROOT_DIR}/docker-compose-alpinekoha.yml"
PROJECT_NAME="koha-alpine-isolation-test"
TEST_ENV_FILE="$(mktemp)"
trap 'rm -f "${TEST_ENV_FILE}"' EXIT
printf 'KOHA_COMPOSE_ISOLATION_SENTINEL=from-test-env\nKOHA_DB_ROOT_PASSWORD=local-test-root\nKOHA_DB_PASSWORD=local-test-db\nKOHA_RABBITMQ_PASS=local-test-rabbit\n' >"${TEST_ENV_FILE}"

PASS=0
FAIL=0
_N=0

ok() {
    _N=$((_N + 1))
    echo "ok ${_N} - $1"
    PASS=$((PASS + 1))
}

not_ok() {
    _N=$((_N + 1))
    echo "not ok ${_N} - $1"
    FAIL=$((FAIL + 1))
}

echo "TAP version 14"
echo "# Compose isolation checks; no containers are created"

if ! command -v docker >/dev/null 2>&1 || ! docker compose version >/dev/null 2>&1; then
    echo "# SKIP Docker Compose is unavailable"
    exit 0
fi

CONFIG="$(
    env \
        SYNC_REPO="${ROOT_DIR}/koha" \
        KOHA_CONTAINER_ENV_FILE="${TEST_ENV_FILE}" \
        KOHA_INSTANCE=kohadev \
        KOHA_DOMAIN=.example.invalid \
        KOHA_INTRANET_SUFFIX=-intra \
        KOHA_INTRANET_PREFIX= \
        KOHA_OPAC_PREFIX= \
        KOHA_OPAC_SUFFIX= \
        MANA_URL=https://mana-kb.koha-community.org \
        LOCAL_USER_ID=1000 \
        KOHA_DB_ROOT_PASSWORD=local-test-root \
        KOHA_DB_PASSWORD=local-test-db \
        KOHA_RABBITMQ_PASS=local-test-rabbit \
        docker compose \
            --project-name "${PROJECT_NAME}" \
            --env-file /dev/null \
            --file "${COMPOSE_FILE}" \
            config --format json 2>&1
)" || {
    echo "not ok 1 - Compose renders an isolated project"
    echo "${CONFIG}"
    exit 1
}

if grep -Fq "\"${PROJECT_NAME}_koha-db-data\"" <<<"${CONFIG}" &&
    grep -Fq "\"${PROJECT_NAME}_koha-rabbitmq-data\"" <<<"${CONFIG}"; then
    ok "named data volumes are scoped to the Compose project"
else
    not_ok "named data volumes are scoped to the Compose project"
fi

if ! grep -Fq '"container_name":' <<<"${CONFIG}"; then
    ok "services use Compose-generated container names"
else
    not_ok "services use Compose-generated container names"
fi

if grep -Fq '"KOHA_COMPOSE_ISOLATION_SENTINEL": "from-test-env"' <<<"${CONFIG}"; then
    ok "container env file can be overridden without editing env/.env"
else
    not_ok "container env file can be overridden without editing env/.env"
fi

EXTERNAL_ENV_CONFIG="$(
    env \
        KOHA_ENV_FILE="${TEST_ENV_FILE}" \
        SYNC_REPO="${ROOT_DIR}/koha" \
        KOHA_INSTANCE=kohadev \
        KOHA_DOMAIN=.example.invalid \
        KOHA_INTRANET_SUFFIX=-intra \
        LOCAL_USER_ID=1000 \
        docker compose \
            --project-name "${PROJECT_NAME}" \
            --env-file "${TEST_ENV_FILE}" \
            --file "${COMPOSE_FILE}" \
            config --format json 2>&1
)" || {
    echo "not ok - Compose renders with an external main environment file"
    echo "${EXTERNAL_ENV_CONFIG}"
    exit 1
}

if grep -Fq '"KOHA_COMPOSE_ISOLATION_SENTINEL": "from-test-env"' <<<"${EXTERNAL_ENV_CONFIG}"; then
    ok "main external env file is also used as the Koha container env file by default"
else
    not_ok "main external env file is also used as the Koha container env file by default"
fi

if PROD_CONFIG="$(
    env \
        SYNC_REPO="${ROOT_DIR}/koha" \
        KOHA_CONTAINER_ENV_FILE="${TEST_ENV_FILE}" \
        KOHA_DB_TLS_CA_CERTIFICATE= \
        KOHA_DB_TLS_CLIENT_CERTIFICATE= \
        KOHA_DB_TLS_CLIENT_KEY= \
        KOHA_PROD_TLS_DIR=/tmp/koha-test-tls \
        KOHA_INSTANCE=kohadev \
        KOHA_DOMAIN=.example.invalid \
        KOHA_INTRANET_PREFIX= \
        KOHA_INTRANET_SUFFIX=-intra \
        KOHA_OPAC_PREFIX= \
        KOHA_OPAC_SUFFIX= \
        MANA_URL=https://mana-kb.koha-community.org \
        LOCAL_USER_ID=1000 \
        KOHA_RELEASE_VERSION=test \
        KOHA_RELEASE_REF=test \
        docker compose \
            --project-name "${PROJECT_NAME}" \
            --env-file "${TEST_ENV_FILE}" \
            --file "${COMPOSE_FILE}" \
            --file "${ROOT_DIR}/docker-compose.prod.yml" \
            config --format json
)"; then
    if python3 -c '
import json, sys
service = json.load(sys.stdin)["services"]["koha"]
expected = {
    "KOHA_DB_TLS_CA_CERTIFICATE": "/etc/mysql/ssl/ca-cert.pem",
    "KOHA_DB_TLS_CLIENT_CERTIFICATE": "/etc/mysql/ssl/client-cert.pem",
    "KOHA_DB_TLS_CLIENT_KEY": "/etc/mysql/ssl/client-key.pem",
}
assert all(service["environment"].get(key) == value for key, value in expected.items())
assert all(any(mount.get("target") == value and mount.get("read_only") for mount in service["volumes"]) for value in expected.values())
' <<<"${PROD_CONFIG}"; then
        ok "production supplies and mounts all TLS client paths even when env values are empty"
    else
        not_ok "production supplies and mounts all TLS client paths even when env values are empty"
    fi
else
    not_ok "production Compose configuration renders"
    echo "${PROD_CONFIG}"
fi

if grep -Fq '"stop_grace_period": "1m0s"' <<<"${CONFIG}"; then
    ok "Koha receives a 60-second graceful-stop window"
else
    not_ok "Koha receives a 60-second graceful-stop window"
fi

CAP_ADD_BLOCK="$(sed -n '/"cap_add": \[/,/]/p' <<<"${CONFIG}")"
CAP_ADD_COUNT="$(grep -o '"[A-Z_]*"' <<<"${CAP_ADD_BLOCK}" | wc -l)"
if grep -Fq '"cap_drop": [' <<<"${CONFIG}" &&
    grep -Fq '"ALL"' <<<"${CONFIG}" &&
    [[ "${CAP_ADD_COUNT}" -eq 7 ]] &&
    grep -Fq '"CHOWN"' <<<"${CAP_ADD_BLOCK}" &&
    grep -Fq '"DAC_OVERRIDE"' <<<"${CAP_ADD_BLOCK}" &&
    grep -Fq '"FOWNER"' <<<"${CAP_ADD_BLOCK}" &&
    grep -Fq '"KILL"' <<<"${CAP_ADD_BLOCK}" &&
    grep -Fq '"NET_BIND_SERVICE"' <<<"${CAP_ADD_BLOCK}" &&
    grep -Fq '"SETGID"' <<<"${CAP_ADD_BLOCK}" &&
    grep -Fq '"SETUID"' <<<"${CAP_ADD_BLOCK}"; then
    ok "Koha drops all capabilities and adds only an explicit allowlist"
else
    not_ok "Koha drops all capabilities and adds only an explicit allowlist"
fi

if grep -Fq '/usr/sbin/koha-plack --status' <<<"${CONFIG}" &&
    grep -Fq 'plack.sock' <<<"${CONFIG}" &&
    grep -Fq '127.0.0.1:8080' <<<"${CONFIG}" &&
    grep -Fq '127.0.0.1:8081' <<<"${CONFIG}" &&
    grep -Fq '"start_period": "10m0s"' <<<"${CONFIG}"; then
    ok "Koha healthcheck requires Plack and both HTTP endpoints"
else
    not_ok "Koha healthcheck requires Plack and both HTTP endpoints"
fi

echo ""
echo "1..${_N}"
echo "# Passed: ${PASS}  Failed: ${FAIL}"
[[ ${FAIL} -eq 0 ]]
