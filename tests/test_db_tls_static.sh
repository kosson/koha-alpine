#!/usr/bin/env bash
# Static checks for the MariaDB TLS driver integration.

set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
PASS=0
FAIL=0
N=0

ok() {
    N=$((N + 1))
    echo "ok ${N} - $1"
    PASS=$((PASS + 1))
}

not_ok() {
    N=$((N + 1))
    echo "not ok ${N} - $1"
    FAIL=$((FAIL + 1))
}

assert_contains() {
    local desc="$1"
    local file="$2"
    local pattern="$3"
    if grep -qF -- "${pattern}" "${file}"; then
        ok "${desc}"
    else
        not_ok "${desc}"
    fi
}

assert_not_contains() {
    local desc="$1"
    local file="$2"
    local pattern="$3"
    if grep -qF -- "${pattern}" "${file}"; then
        not_ok "${desc}"
    else
        ok "${desc}"
    fi
}

assert_count() {
    local desc="$1"
    local file="$2"
    local pattern="$3"
    local expected="$4"
    local actual
    actual="$(grep -cF -- "${pattern}" "${file}" || true)"
    if [[ "${actual}" == "${expected}" ]]; then
        ok "${desc}"
    else
        not_ok "${desc} (expected ${expected}, found ${actual})"
    fi
}

echo "TAP version 14"
echo "# Static checks for MariaDB TLS integration"

assert_contains "Dockerfile pins the DBD::mysql release archive" \
    "${ROOT}/Dockerfile-Alpine" "DBD-mysql-4.052.tar.gz"
assert_contains "Dockerfile verifies the DBD::mysql source checksum" \
    "${ROOT}/Dockerfile-Alpine" "7dd04209e656cc0221a757fa79bb979f4baf7834c2235b43754346792b416db"
assert_contains "Dockerfile builds patched DBD::mysql into the Koha local Perl library" \
    "${ROOT}/Dockerfile-Alpine" "Makefile.PL INSTALL_BASE=/opt/koha-perl"
assert_contains "MariaDB Connector/C uses server-enforced TLS in DBD::mysql patch" \
    "${ROOT}/patches/DBD-mysql-mariadb-connector-tls.patch" "ssl_enforce = 0"
assert_contains "DBD::mysql verifies server identity by default for MariaDB" \
    "${ROOT}/patches/DBD-mysql-mariadb-connector-tls.patch" "ssl_verify = 1"
assert_contains "Compose requires transport encryption by default" \
    "${ROOT}/docker-compose-alpinekoha.yml" '--require-secure-transport=${KOHA_DB_REQUIRE_TLS:-ON}'
assert_contains "environment defaults enable Koha TLS" \
    "${ROOT}/env/defaults.env" "KOHA_DB_USE_TLS=yes"
assert_contains "environment defaults require MariaDB TLS" \
    "${ROOT}/env/defaults.env" "KOHA_DB_REQUIRE_TLS=ON"
assert_contains "Koha client config requires TLS in production mode" \
    "${ROOT}/stack-alpine.sh" "Production mode requires KOHA_DB_USE_TLS=yes and KOHA_DB_REQUIRE_TLS=ON."
assert_contains "MariaDB CLI config verifies server certificates" \
    "${ROOT}/files-alpine/lib/run-sh-alpine.sh" "ssl-verify-server-cert = on"
assert_contains "production refuses repository-local MariaDB TLS files" \
    "${ROOT}/stack-alpine.sh" "Production MariaDB TLS materials must be outside the Git repository"
assert_contains "production Compose requires a deployment-specific TLS directory" \
    "${ROOT}/docker-compose.prod.yml" 'KOHA_PROD_TLS_DIR:?KOHA_PROD_TLS_DIR must point to deployment-specific TLS files outside the repository'
assert_contains "production validates TLS chain and hostname" \
    "${ROOT}/stack-alpine.sh" "openssl verify -purpose sslserver -verify_hostname db"
assert_contains "MariaDB server mounts only its runtime TLS files" \
    "${ROOT}/docker-compose-alpinekoha.yml" "server-key.pem:/etc/mysql/ssl/server-key.pem:ro"
assert_contains "Koha mounts only its client TLS files" \
    "${ROOT}/docker-compose-alpinekoha.yml" "client-key.pem:/etc/mysql/ssl/client-key.pem:ro"
assert_contains "Koha site account joins the runtime TLS-key group" \
    "${ROOT}/files-alpine/run.sh" "addgroup kohadev-koha kohadev"
assert_contains "generated development client keys are group-readable only" \
    "${ROOT}/stack-alpine.sh" 'chmod 640 "${client_key}"'
assert_contains "production client keys require runtime-group-only access" \
    "${ROOT}/stack-alpine.sh" 'client-key.pem must be readable by the Koha site account through GID 1000'
assert_not_contains "Koha Compose does not mount the CA signing key" \
    "${ROOT}/docker-compose-alpinekoha.yml" "ca-key.pem"
assert_contains "Koha and MariaDB logs are capped" \
    "${ROOT}/docker-compose-alpinekoha.yml" 'max-size: "10m"'
assert_not_contains "OpenSearch Compose does not mount the CA signing key" \
    "${ROOT}/OpenSearch-3.6/docker-compose.yml" "root-ca-key.pem:/usr/share/"
assert_count "OpenSearch Compose mounts the admin private key only for its healthcheck node" \
    "${ROOT}/OpenSearch-3.6/docker-compose.yml" "admin-key.pem:/usr/share/opensearch/config/admin-key.pem" "1"
assert_contains "OpenSearch log output is capped" \
    "${ROOT}/OpenSearch-3.6/docker-compose.yml" 'max-size: "10m"'
assert_contains "Dashboards uses its own client private key" \
    "${ROOT}/OpenSearch-3.6/assets/dashboards/opensearch_dashboards.yml" "dashboards-key.pem"
assert_contains "Dashboards config regeneration migrates old admin-key mounts" \
    "${ROOT}/stack-alpine.sh" 'admin(-key)?\.pem'

echo ""
echo "1..${N}"
echo "# Passed: ${PASS}  Failed: ${FAIL}"
[[ ${FAIL} -eq 0 ]] && exit 0 || exit 1
