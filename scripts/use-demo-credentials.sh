#!/usr/bin/env bash
# Fill the credential lines of an env file with the PUBLIC demo values from
# env/demo-credentials.env (test sessions only). Default target: env/.env
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
target="${1:-${KOHA_ENV_FILE:-${root}/env/.env}}"
[[ -f "${target}" || "${target}" != "${root}/env/.env" ]] || cp "${root}/env/template.env" "${target}"
[[ -f "${target}" ]] || { echo "Not found: ${target}" >&2; exit 1; }
while IFS='=' read -r key value; do
  if grep -q "^${key}=" "${target}"; then
    sed -i "s|^${key}=.*|${key}=${value}|" "${target}"
  else
    echo "${key}=${value}" >> "${target}"
  fi
done < <(grep -E '^[A-Z_]+=' "${root}/env/demo-credentials.env")
echo "Demo credentials written to ${target} (public values; not for production)."
