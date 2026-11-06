#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"

python3 - "${ROOT_DIR}/stack-alpine.sh" <<'PY'
import os
from pathlib import Path
import subprocess
import sys
import tempfile

source = Path(sys.argv[1]).read_text()

def function(name, next_name):
    return source[source.index(name + "() {"):source.index(next_name + "() {")]

health = function("wait_opensearch_green", "stop_opensearch")
auth = function("ensure_opensearch_auth", "start_traefik")
sync = function("sync_koha_opensearch_credentials", "ensure_opensearch_auth")
passed = failed = 0

def check(name, condition):
    global passed, failed
    if condition:
        passed += 1
        print(f"ok {passed + failed} - {name}")
    else:
        failed += 1
        print(f"not ok {passed + failed} - {name}")

print("TAP version 14")
print("# OpenSearch readiness and authentication")
with tempfile.TemporaryDirectory() as temp:
    counter = Path(temp) / "calls"
    setup = r'''
set -euo pipefail
OPENSEARCH_DIR=/fixture
OS_ADMIN_PASS=dummy
KOHA_ELASTICSEARCH=yes
log() { :; }
warn() { :; }
ok() { printf '%s\n' "$*"; }
die() { printf '%s\n' "$*" >&2; exit 1; }
sleep() { :; }
sync_koha_opensearch_credentials() { :; }
curl() {
  echo call >> "$COUNTER"
  case "$SCENARIO" in
    green) printf '{"status": "green"}\n200';;
    yellow) printf '{"status":"yellow"}\n200';;
    cert403) printf 'forbidden\n403';;
    auth401) printf '401';;
    auth503) printf '503';;
    auth200) printf '200';;
  esac
}
'''

    def run(body, scenario):
        counter.write_text("")
        env = dict(os.environ, COUNTER=str(counter), SCENARIO=scenario)
        result = subprocess.run(["bash", "-c", setup + body], env=env,
                                text=True, capture_output=True)
        return result, len(counter.read_text().splitlines())

    result, calls = run(health + "\nwait_opensearch_green\n", "green")
    check("green health is accepted with JSON whitespace",
          result.returncode == 0 and calls == 1)
    result, calls = run(health + "\nwait_opensearch_green\n", "yellow")
    check("yellow health retries and fails with the last HTTP status",
          result.returncode != 0 and calls == 72 and "last HTTP 200" in result.stderr)
    result, calls = run(health + "\nwait_opensearch_green\n", "cert403")
    check("certificate authorization failure is reported without waiting",
          result.returncode != 0 and calls == 1 and "certificate authentication failed" in result.stderr)
    result, calls = run(auth + "\nensure_opensearch_auth\n", "auth401")
    check("admin authentication failure reports credential drift without retrying",
          result.returncode != 0 and calls == 1 and "HTTP 401" in result.stderr)
    result, calls = run(auth + "\nensure_opensearch_auth\n", "auth503")
    check("other authentication probe failures stop startup",
          result.returncode != 0 and calls == 1 and "HTTP 503" in result.stderr)
    result, calls = run(auth + "\nensure_opensearch_auth\n", "auth200")
    check("successful admin authentication is accepted",
          result.returncode == 0 and calls == 1)
    result, _ = run(sync + r'''
ok() { :; }
OS_ADMIN_PASS='a\1&<b>9'
KOHA_ELASTIC_OPTIONS='<userinfo>admin:old</userinfo>'
sync_koha_opensearch_credentials
printf '%s' "$ELASTIC_OPTIONS"
''', "auth200")
    check("credential synchronization preserves backslashes and XML-escapes special characters",
          result.returncode == 0 and
          result.stdout == r"<userinfo>admin:a\1&amp;&lt;b&gt;9</userinfo>")

print(f"1..{passed + failed}")
print(f"# Passed: {passed}  Failed: {failed}")
raise SystemExit(1 if failed else 0)
PY
