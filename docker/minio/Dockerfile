# Build the official community source because the published MinIO images are
# no longer publicly pullable. Both base images and the source are pinned.
FROM --platform=$BUILDPLATFORM golang:1.26.8-alpine3.24@sha256:8ac98ca534ac3f51e1f420a1dd2c15e74c75cfa0f23f3ad27eb5d7236c349a0c AS build

ARG MINIO_RELEASE=RELEASE.2025-10-15T17-29-55Z
ARG MINIO_SOURCE_SHA256=be6d0bd3696c3a13a35f02d3a0280b64319c67918b4501c5c3d87f96d000085c
ARG TARGETOS
ARG TARGETARCH

WORKDIR /src
RUN apk add --no-cache curl \
    && curl --proto '=https' --tlsv1.2 -fsSLo /tmp/minio.tar.gz \
        "https://codeload.github.com/minio/minio/tar.gz/refs/tags/${MINIO_RELEASE}" \
    && echo "$MINIO_SOURCE_SHA256  /tmp/minio.tar.gz" | sha256sum -c - \
    && tar -xzf /tmp/minio.tar.gz --strip-components=1 -C /src \
    && rm /tmp/minio.tar.gz

RUN --mount=type=cache,target=/go/pkg/mod \
    --mount=type=cache,target=/root/.cache/go-build \
    CGO_ENABLED=0 GOOS="$TARGETOS" GOARCH="$TARGETARCH" \
    go build -trimpath -tags kqueue \
        -ldflags "-s -w \
            -X github.com/minio/minio/cmd.Version=2025-10-15T17:29:55Z \
            -X github.com/minio/minio/cmd.ReleaseTag=${MINIO_RELEASE} \
            -X github.com/minio/minio/cmd.CommitID=9e49d5e7a648f00e26f2246f4dc28e6b07f8c84a \
            -X github.com/minio/minio/cmd.ShortCommitID=9e49d5e7a648f \
            -X github.com/minio/minio/cmd.CopyrightYear=2025" \
        -o /out/minio . \
    && go mod verify

FROM alpine:3.24@sha256:294b683cb724975bec92580e1e685676bd4b50bda910ddb8c51d4cabeaec77e6 AS final

RUN apk add --no-cache ca-certificates curl
COPY --from=build /out/minio /usr/local/bin/minio
COPY --from=build /src/LICENSE /src/NOTICE /usr/share/licenses/minio/
RUN minio --version

LABEL org.opencontainers.image.source="https://github.com/minio/minio" \
    org.opencontainers.image.version="RELEASE.2025-10-15T17-29-55Z" \
    org.opencontainers.image.revision="9e49d5e7a648f00e26f2246f4dc28e6b07f8c84a" \
    org.opencontainers.image.licenses="AGPL-3.0-or-later"

EXPOSE 9000 9001
ENTRYPOINT ["minio"]
CMD ["server", "/data"]
