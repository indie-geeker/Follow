# Build stage
FROM mcr.microsoft.com/dotnet/sdk:10.0.401@sha256:e70cdb7f80b0348f5cb85f19a8f670fca061f033d57eed12fa003d58b0e06317 AS build
WORKDIR /src

# Copy solution and project files
COPY src/Follow.Api/Follow.Api.csproj src/Follow.Api/
COPY src/Follow.Core/Follow.Core.csproj src/Follow.Core/
COPY src/Follow.Infrastructure/Follow.Infrastructure.csproj src/Follow.Infrastructure/
COPY src/Follow.Shared/Follow.Shared.csproj src/Follow.Shared/

# Restore dependencies
RUN dotnet restore src/Follow.Api/Follow.Api.csproj

# Copy remaining source code
COPY src/ src/

# Build and publish
WORKDIR /src/src/Follow.Api
RUN dotnet publish -c Release -o /app/publish --no-restore

# Runtime stage
FROM mcr.microsoft.com/dotnet/aspnet:10.0.12@sha256:222759b391a1aaf241166672c8f99b2d4ada452e7b5319f3c6e8f265a37b5ad4 AS final
WORKDIR /app

ARG TARGETARCH
ARG CHROMAPRINT_VERSION=1.6.1
ARG CHROMAPRINT_AMD64_SHA256=fc16cd37a70168040bc9ceb45f1d4d1216f5a75bc4c9cf8564bea70ac6a45733
ARG CHROMAPRINT_ARM64_SHA256=7eaf5d655c4aa172ab28e3c870b8bb61dd2c327ac94de145676f88842cf6215a

# curl serves the health check and downloads the checksum-pinned official
# Chromaprint release. FFmpeg is pinned to the Ubuntu package version in this
# digest-pinned runtime image so decoding support cannot silently change.
RUN apt-get update \
    && apt-get install -y --no-install-recommends \
        curl \
        'ffmpeg=7:6.1.*' \
    && case "$TARGETARCH" in \
        amd64) fpcalc_arch='x86_64'; fpcalc_sha256="$CHROMAPRINT_AMD64_SHA256" ;; \
        arm64) fpcalc_arch='arm64'; fpcalc_sha256="$CHROMAPRINT_ARM64_SHA256" ;; \
        *) echo "Unsupported fpcalc architecture: $TARGETARCH" >&2; exit 1 ;; \
    esac \
    && fpcalc_url="https://github.com/acoustid/chromaprint/releases/download/v${CHROMAPRINT_VERSION}/chromaprint-fpcalc-${CHROMAPRINT_VERSION}-linux-${fpcalc_arch}.tar.gz" \
    && curl --proto '=https' --tlsv1.2 -fsSLo /tmp/fpcalc.tar.gz "$fpcalc_url" \
    && echo "$fpcalc_sha256  /tmp/fpcalc.tar.gz" | sha256sum -c - \
    && mkdir -p /tmp/fpcalc \
    && tar -xzf /tmp/fpcalc.tar.gz -C /tmp/fpcalc \
    && install -m 0755 "$(find /tmp/fpcalc -type f -name fpcalc -print -quit)" /usr/local/bin/fpcalc \
    && fpcalc -version \
    && ffmpeg -version \
    && rm -rf /tmp/fpcalc /tmp/fpcalc.tar.gz \
    && rm -rf /var/lib/apt/lists/*

LABEL org.follow.fpcalc.version="${CHROMAPRINT_VERSION}"

# Copy published app and prepare writable local storage & transcode cache roots for non-root runtime
COPY --from=build --chown=$APP_UID:$APP_UID /app/publish .
RUN mkdir -p /var/lib/follow/storage /var/cache/follow/transcode \
    && chown -R $APP_UID:$APP_UID /var/lib/follow/storage /var/cache/follow/transcode

# Set environment variables
ENV ASPNETCORE_URLS=http://+:5000
ENV AudioFingerprint__ExecutablePath=/usr/local/bin/fpcalc
ENV AudioFingerprint__RequiredVersionPrefix=1.6.1

EXPOSE 5000

USER $APP_UID

CMD ["dotnet", "Follow.Api.dll"]
