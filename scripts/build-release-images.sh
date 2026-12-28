#!/usr/bin/env bash

set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PLATFORM="linux/amd64"
MODE="update"
TAG="v$(date +%Y%m%d-%H%M)"
REGISTRY=""
OUTPUT_DIR="$REPO_ROOT/tmp/release"
INCLUDE_POSTGRES="false"
MINIO_TAG="RELEASE.2025-10-15T17-29-55Z"
POSTGRES_DIGEST_IMAGE="postgres:18@sha256:6ffe8a1f493d046f17c6ba72238347d9b9c63bf90d1dd385ecee394942eaf8bc"

usage() {
  cat <<'EOF'
Usage: scripts/build-release-images.sh [options]

Build Follow Docker images locally for an x86_64 (linux/amd64) server.

Options:
  --mode <full|update>    full: build api + admin + minio (server lacks this MinIO image)
                          update: build api + admin only (default)
  --tag <tag>             Release image tag (default: vYYYYMMDD-HHMM)
  --platform <platform>   Target platform (default: linux/amd64)
  --output <dir>          Export gzip tarball to <dir> (default: tmp/release)
  --registry <prefix>     Tag and push images to registry prefix (e.g. registry.example.com/ns/)
                          Skips tarball export when set.
  --include-postgres      Also pull linux/amd64 postgres:18 and bundle as follow-postgres:18
                          (useful if the server cannot pull Docker Hub directly)
  -h, --help              Show this help message
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --mode)
      MODE="${2:?--mode requires full or update}"
      shift 2
      ;;
    --tag)
      TAG="${2:?--tag requires a value}"
      shift 2
      ;;
    --platform)
      PLATFORM="${2:?--platform requires a value}"
      shift 2
      ;;
    --output)
      OUTPUT_DIR="${2:?--output requires a directory}"
      shift 2
      ;;
    --registry)
      REGISTRY="${2:?--registry requires a prefix}"
      shift 2
      ;;
    --include-postgres)
      INCLUDE_POSTGRES="true"
      shift
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      echo "Unknown option: $1" >&2
      usage >&2
      exit 1
      ;;
  esac
done

if [[ "$MODE" != "full" && "$MODE" != "update" ]]; then
  echo "Invalid --mode: $MODE (expected full or update)" >&2
  exit 1
fi

if [[ -n "$REGISTRY" && "${REGISTRY: -1}" != "/" ]]; then
  REGISTRY="${REGISTRY}/"
fi

API_IMAGE="${REGISTRY}follow-api:${TAG}"
ADMIN_IMAGE="${REGISTRY}follow-admin:${TAG}"
MINIO_IMAGE="${REGISTRY}follow-minio:${MINIO_TAG}"
POSTGRES_BUNDLE_IMAGE="${REGISTRY}follow-postgres:18"

echo "==> Building Follow release images (mode=${MODE}, platform=${PLATFORM}, tag=${TAG})"

cd "$REPO_ROOT"

docker buildx build --platform "$PLATFORM" --load \
  -t "$API_IMAGE" \
  -f follow-server/Dockerfile \
  ./follow-server

docker buildx build --platform "$PLATFORM" --load \
  -t "$ADMIN_IMAGE" \
  -f follow-admin/Dockerfile \
  ./follow-admin

IMAGES=("$API_IMAGE" "$ADMIN_IMAGE")

if [[ "$MODE" == "full" ]]; then
  docker buildx build --platform "$PLATFORM" --load \
    -t "$MINIO_IMAGE" \
    -f docker/minio/Dockerfile \
    ./docker/minio
  IMAGES+=("$MINIO_IMAGE")
fi

if [[ "$INCLUDE_POSTGRES" == "true" ]]; then
  docker pull --platform "$PLATFORM" "$POSTGRES_DIGEST_IMAGE"
  docker tag "$POSTGRES_DIGEST_IMAGE" "$POSTGRES_BUNDLE_IMAGE"
  IMAGES+=("$POSTGRES_BUNDLE_IMAGE")
fi

if [[ -n "$REGISTRY" ]]; then
  echo "==> Pushing images to ${REGISTRY}"
  for image in "${IMAGES[@]}"; do
    docker push "$image"
  done
  echo "==> Pushed successfully. Update FOLLOW_IMAGE_TAG=${TAG} on the server and run:"
  echo "    docker compose -f docker-compose.release.yml pull"
  echo "    docker compose -f docker-compose.release.yml up -d --no-deps api"
  echo "    docker compose -f docker-compose.release.yml up -d --no-deps admin"
else
  mkdir -p "$OUTPUT_DIR"
  ARCHIVE_PATH="${OUTPUT_DIR}/follow-${MODE}-${TAG}.tar.gz"
  echo "==> Exporting archive: ${ARCHIVE_PATH}"
  docker save "${IMAGES[@]}" | gzip > "$ARCHIVE_PATH"
  ls -lh "$ARCHIVE_PATH"
  echo ""
  echo "==> Next steps:"
  echo "    1. Upload ${ARCHIVE_PATH} (and docker-compose.release.yml on first deploy) to /opt/follow/ on the server."
  echo "    2. On server: docker load -i $(basename "$ARCHIVE_PATH")"
  echo "    3. Set FOLLOW_IMAGE_TAG=${TAG} in /opt/follow/.env and restart api then admin."
fi
