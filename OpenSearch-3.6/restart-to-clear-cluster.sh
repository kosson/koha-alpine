#!/usr/bin/env bash
# Reset OpenSearch-3.6 to a clean bootstrap state.
#
# What it does:
# 1) Stops/removes only this compose project's containers/networks.
# 2) Removes bind-mounted node data (os01-os05).
# 3) Removes generated TLS materials under assets/ssl.
# 4) Removes the shared OpenSearch image and stale per-node image tags.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "${SCRIPT_DIR}"

echo "[1/4] Bringing down OpenSearch compose project..."
docker compose down --remove-orphans || true

echo "[2/4] Removing bind-mounted OpenSearch node data..."
rm -rf assets/opensearch/data/os0{1,2,3,4,5}data/*

echo "[3/4] Removing generated TLS credentials..."
rm -rf assets/ssl/*

echo "[4/4] Removing shared and legacy OpenSearch image tags (if present)..."
if [[ -f .env ]]; then
	set -a
	# shellcheck disable=SC1091
	source .env
	set +a
fi

OPEN_SEARCH_VERSION="${OPEN_SEARCH_VERSION:-3.6.0}"
IMAGE_TAG="kosson/opensearch-icu:${OPEN_SEARCH_VERSION}"
docker image rm "${IMAGE_TAG}" >/dev/null 2>&1 || true

# Older Compose files created one service-named image per node. They are not
# referenced by the current single-image configuration and can remain in the
# local image store indefinitely after migration.
COMPOSE_PROJECT_NAME_EFFECTIVE="${COMPOSE_PROJECT_NAME:-$(basename "${SCRIPT_DIR}" \
    | tr '[:upper:]' '[:lower:]' \
    | tr -d '.' \
    | sed -E 's/[^a-z0-9_-]+/-/g; s/^[^a-z0-9]+//; s/[^a-z0-9]+$//')}"
for node in os01 os02 os03 os04 os05; do
    legacy_tag="${COMPOSE_PROJECT_NAME_EFFECTIVE}-${node}:latest"
    if docker image inspect "${legacy_tag}" >/dev/null 2>&1; then
        echo "  Removing legacy image ${legacy_tag}"
        docker image rm "${legacy_tag}" >/dev/null 2>&1 || \
            echo "  Could not remove ${legacy_tag}; it may still be used by a stopped container."
    fi
done

echo ""
echo "OpenSearch cluster reset complete."
echo "Next steps:"
echo "  1) ./opensearch_local_certificates_creator.sh"
echo "  2) docker compose build os01"
echo "  3) docker compose up -d os01 os02 os03 os04 os05"