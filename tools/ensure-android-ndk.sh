#!/usr/bin/env bash
# Install the exact NDK used by Flutter 3.47.0 on disposable Linux CI runners.
set -Eeuo pipefail

REVISION=28.2.13676358
SDK="${ANDROID_HOME:-${ANDROID_SDK_ROOT:-}}"
[[ -n "$SDK" && -d "$SDK" ]] || { echo "Android SDK is missing" >&2; exit 1; }
MANAGER="$SDK/cmdline-tools/latest/bin/sdkmanager"
[[ -x "$MANAGER" ]] || { echo "sdkmanager is missing" >&2; exit 1; }
NDK="$SDK/ndk/$REVISION"

ready() {
  [[ -s "$NDK/source.properties" ]] &&
    grep -Eq '^Pkg.Revision[[:space:]]*=[[:space:]]*28\.2\.13676358[[:space:]]*$' "$NDK/source.properties" &&
    [[ -x "$NDK/toolchains/llvm/prebuilt/linux-x86_64/bin/clang" ]]
}

if ready; then
  echo "NDK $REVISION already verified"
  exit 0
fi

DELAY="${DESKSUITE_NDK_RETRY_DELAY_SECONDS:-10}"
[[ "$DELAY" =~ ^[0-9]{1,2}$ ]] || { echo "Invalid retry delay" >&2; exit 1; }
for attempt in 1 2 3; do
  echo "NDK $REVISION installation attempt $attempt of 3"
  if "$MANAGER" --sdk_root="$SDK" --install "ndk;$REVISION" && ready; then
    echo "NDK $REVISION verified"
    exit 0
  fi
  if [[ "$attempt" -lt 3 ]]; then
    sleep "$((10#$DELAY * attempt))"
  fi
done
echo "NDK $REVISION installation did not complete after three attempts" >&2
exit 1
