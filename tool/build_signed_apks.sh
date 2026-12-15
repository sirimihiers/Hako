#!/usr/bin/env bash
# Build and verify signed split release APKs for Hako.
# Never enable xtrace or print secret values. Runs `make apk` (three ABIs).
set -euo pipefail

fail() {
  echo "release build: $*" >&2
  exit 1
}

for required in \
  HAKO_KEYSTORE_BASE64 \
  HAKO_KEYSTORE_PASSWORD \
  HAKO_KEY_ALIAS \
  HAKO_KEY_PASSWORD \
  HAKO_EXPECTED_CERT_SHA256; do
  if [ -z "${!required:-}" ]; then
    fail "missing required release configuration: $required"
  fi
done

if [ -e android/key.properties ]; then
  fail "android/key.properties must not be present in the build checkout"
fi

expected="$(python3 tool/android_release.py normalize-fingerprint "$HAKO_EXPECTED_CERT_SHA256")" \
  || fail "HAKO_EXPECTED_CERT_SHA256 is not a valid SHA-256 fingerprint"

umask 077
workdir="$(mktemp -d "${RUNNER_TEMP:-${TMPDIR:-/tmp}}/hako-signing.XXXXXX")"
trap 'rm -rf "$workdir"' EXIT
keystore="$workdir/release.jks"

python3 - "$keystore" <<'PY' \
  || fail "HAKO_KEYSTORE_BASE64 could not be decoded"
import base64
import os
import sys

target = sys.argv[1]
raw = os.environ.get("HAKO_KEYSTORE_BASE64", "")
data = raw.encode("ascii", "ignore").replace(b"\n", b"").replace(b"\r", b"").strip()
if not data:
    sys.exit(1)
try:
    decoded = base64.b64decode(data, validate=True)
except Exception:
    sys.exit(1)
if not decoded:
    sys.exit(1)
with open(target, "wb") as handle:
    handle.write(decoded)
PY
[ -s "$keystore" ] || fail "decoded release keystore is empty"

export HAKO_KEYSTORE_PATH="$keystore"
unset DEVIANTART_CLIENT_ID DEVIANTART_CLIENT_SECRET || true

# Release channel only; no private API credentials are passed to the build.
make apk HAKO_BUILD_FLAGS="--dart-define=HAKO_CHANNEL=release"

sdk="${ANDROID_HOME:-${ANDROID_SDK_ROOT:-}}"
[ -n "$sdk" ] || fail "ANDROID_HOME or ANDROID_SDK_ROOT is required"
apksigner="$(find "$sdk/build-tools" -maxdepth 2 -type f -name apksigner 2>/dev/null | sort | tail -n 1 || true)"
[ -n "$apksigner" ] && [ -x "$apksigner" ] || fail "apksigner not found in Android SDK"

for abi in arm64-v8a armeabi-v7a x86_64; do
  apk="build/app/outputs/flutter-apk/app-$abi-release.apk"
  [ -f "$apk" ] || fail "missing release APK for $abi"
  got="$(unzip -Z1 "$apk" 'lib/*' | cut -d/ -f2 | sort -u)"
  [ "$got" = "$abi" ] || fail "APK ABI mismatch for $abi"
  certs="$("$apksigner" verify --print-certs "$apk")" \
    || fail "APK signature verification failed for $abi"
  printf '%s\n' "$certs" \
    | python3 tool/android_release.py verify-signer --expected "$expected" \
    || fail "release signer verification failed for $abi"
  echo "OK $apk (ABI=$abi, release signing verified)"
done

python3 - <<'PY'
import hashlib
import os

names = [
    "app-arm64-v8a-release.apk",
    "app-armeabi-v7a-release.apk",
    "app-x86_64-release.apk",
]
directory = "build/app/outputs/flutter-apk"
lines = []
for name in names:
    path = os.path.join(directory, name)
    digest = hashlib.sha256()
    with open(path, "rb") as handle:
        for chunk in iter(lambda: handle.read(1024 * 1024), b""):
            digest.update(chunk)
    lines.append("%s  %s\n" % (digest.hexdigest(), name))
with open(os.path.join(directory, "SHA256SUMS.txt"), "w", encoding="utf-8") as handle:
    handle.writelines(lines)
PY
echo "release build: OK (3 split APKs verified, SHA256SUMS.txt written)"
