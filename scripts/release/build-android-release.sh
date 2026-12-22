#!/usr/bin/env bash

set -euo pipefail

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
repository_dir="$(cd "$script_dir/../.." && pwd)"
flutter_dir="$repository_dir/follow"
signing_properties="$flutter_dir/android/key.properties"
release_apk="$flutter_dir/build/app/outputs/flutter-apk/app-release.apk"

if [[ ! -f "$signing_properties" ]]; then
  echo "Missing $signing_properties" >&2
  echo "Copy android/key.properties.example to android/key.properties and configure a production keystore outside the repository." >&2
  exit 1
fi

cd "$flutter_dir"
fvm flutter build apk --release --no-pub

if [[ ! -f "$release_apk" ]]; then
  echo "Expected release APK was not produced: $release_apk" >&2
  exit 1
fi

sdk_dir=""
if [[ -f android/local.properties ]]; then
  sdk_dir="$(sed -n 's/^sdk\.dir=//p' android/local.properties | tail -n 1)"
fi
if [[ -z "$sdk_dir" && -n "${ANDROID_HOME:-}" ]]; then
  sdk_dir="$ANDROID_HOME"
fi

apksigner_path=""
if command -v apksigner >/dev/null 2>&1; then
  apksigner_path="$(command -v apksigner)"
elif [[ -n "$sdk_dir" && -d "$sdk_dir/build-tools" ]]; then
  apksigner_path="$(find "$sdk_dir/build-tools" -type f -name apksigner -perm -111 | sort -V | tail -n 1)"
fi

if [[ -z "$apksigner_path" ]]; then
  echo "Unable to locate apksigner; install Android SDK Build-Tools or add apksigner to PATH." >&2
  exit 1
fi

"$apksigner_path" verify --verbose --print-certs "$release_apk"
shasum -a 256 "$release_apk"

echo "Verified signed APK: $release_apk"
