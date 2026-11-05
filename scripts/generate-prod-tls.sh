#!/usr/bin/env bash
# Generate deployment-specific MariaDB TLS material for --image-mode prod.
# Usage: scripts/generate-prod-tls.sh /absolute/dir/outside/repo
# Creates a new CA, a server cert (SAN: db) and a client cert. The CA signing
# key is written to <dir>.ca-private/ (keep it offline; never mount it).
# Key groups need GID 999 (server) / 1000 (client); set through a throwaway
# container so the invoking user can still read the keys for validation.
set -euo pipefail

dir="${1:-}"
[[ "${dir}" == /* ]] || { echo "Usage: $0 /absolute/path/outside/repo" >&2; exit 1; }
root="$(cd "$(dirname "$0")/.." && pwd)"
case "${dir}/" in "${root}/"*) echo "Refusing a directory inside the repository." >&2; exit 1;; esac
[[ ! -e "${dir}" ]] || { echo "Already exists: ${dir}" >&2; exit 1; }
image="${KOHA_TLS_HELPER_IMAGE:-mariadb:10.11}"

ca_dir="${dir}.ca-private"
mkdir -p "${dir}" "${ca_dir}"
chmod 700 "${ca_dir}"
umask 077

openssl req -x509 -newkey rsa:4096 -nodes -days 3650 -subj "/O=Koha Alpine/CN=Koha DB CA" \
  -keyout "${ca_dir}/ca-key.pem" -out "${dir}/ca-cert.pem" 2>/dev/null

issue() { # name CN usage SAN
  openssl req -newkey rsa:4096 -nodes -subj "/O=Koha Alpine/CN=$2" \
    -keyout "${dir}/$1-key.pem" -out "${ca_dir}/$1.csr" 2>/dev/null
  printf 'basicConstraints=CA:FALSE\nextendedKeyUsage=%s\n%s\n' "$3" "$4" > "${ca_dir}/$1.ext"
  openssl x509 -req -in "${ca_dir}/$1.csr" -CA "${dir}/ca-cert.pem" -CAkey "${ca_dir}/ca-key.pem" \
    -CAserial "${ca_dir}/ca.srl" -CAcreateserial -days 825 -extfile "${ca_dir}/$1.ext" -out "${dir}/$1-cert.pem" 2>/dev/null
}
issue server db serverAuth "subjectAltName=DNS:db"
issue client koha clientAuth "subjectAltName=DNS:koha"

chmod 644 "${dir}"/*-cert.pem
chmod 640 "${dir}/server-key.pem" "${dir}/client-key.pem"
chmod 755 "${dir}"
docker run --rm --user root -v "${dir}:/tls" --entrypoint sh "${image}" -c \
  'chown 1000:999 /tls/server-key.pem && chown 1000:1000 /tls/client-key.pem'
echo "Production TLS material written to ${dir}"
echo "CA signing key kept in ${ca_dir} (store offline)."
