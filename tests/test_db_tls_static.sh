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

echo ""
echo "1..${N}"
echo "# Passed: ${PASS}  Failed: ${FAIL}"
[[ ${FAIL} -eq 0 ]] && exit 0 || exit 1
