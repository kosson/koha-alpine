#!/usr/bin/env bash
# Static guard against operator-documentation drift (G8).
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
PASS=0; FAIL=0; _N=0
ok() { _N=$((_N + 1)); echo "ok ${_N} - $1"; PASS=$((PASS + 1)); }
not_ok() { _N=$((_N + 1)); echo "not ok ${_N} - $1"; FAIL=$((FAIL + 1)); }

# 1. Operator-facing files must not tell operators to run the removed stack.sh.
stale=$(grep -nE '(^|[^-a-z])\./stack\.sh' \
  "${ROOT_DIR}/netcheck.sh" "${ROOT_DIR}/README.md" \
  "${ROOT_DIR}/HELP-STACK-ALPINE-SCRIPT.md" \
  "${ROOT_DIR}/docs/Alpine-migration/operator-handbook.md" \
  "${ROOT_DIR}/docs/Alpine-migration/koha-version-migration-runbook.md" || true)
if [[ -z "${stale}" ]]; then ok "no ./stack.sh references in operator-facing files"
else not_ok "stale ./stack.sh references:"; echo "${stale}"; fi

# 2. Every command in the script help is documented in the help doc.
cmds=$("${ROOT_DIR}/stack-alpine.sh" --help 2>&1 | sed -n '/^Commands:/,/^Options/p' | { grep -oE '^  [a-z][a-z-]+' || true; } | tr -d ' ' | sort -u)
missing=""
for c in ${cmds}; do
  grep -q "\`${c}\`" "${ROOT_DIR}/HELP-STACK-ALPINE-SCRIPT.md" || missing+=" ${c}"
done
if [[ -z "${missing}" && -n "${cmds}" ]]; then ok "all stack-alpine.sh commands documented in help doc"
else not_ok "commands missing from help doc:${missing}"; fi

# 3. README links the operator documentation set.
for target in operator-handbook.md koha-version-migration-runbook.md \
  End-to-end-migration-acceptance.md Phase-F-release-operations.md \
  2026-10-roadmap-and-state-assessment.md; do
  if grep -q "${target}" "${ROOT_DIR}/README.md"; then ok "README links ${target}"
  else not_ok "README missing link to ${target}"; fi
done

echo "# pass=${PASS} fail=${FAIL}"
[[ "${FAIL}" -eq 0 ]]
