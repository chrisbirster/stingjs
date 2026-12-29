#!/usr/bin/env bash
set -euo pipefail

readonly QUICKJS_VERSION="2026-06-04"
readonly QUICKJS_URL="https://bellard.org/quickjs/quickjs-${QUICKJS_VERSION}.tar.xz"
readonly QUICKJS_SHA256="b376e839b322978313d929fd20663b11ba58b75df5a46c126dd19ea2fa70ad2a"
readonly MIN_IOS_VERSION="16.0"
readonly SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
readonly CACHE_ROOT="${STING_RUNTIME_CACHE:-${TMPDIR:-/tmp}/stingjs-runtime}"
readonly ARCHIVE="${CACHE_ROOT}/quickjs-${QUICKJS_VERSION}.tar.xz"
readonly SOURCE_DIR="${CACHE_ROOT}/quickjs-${QUICKJS_VERSION}"
readonly NATIVE_DIR="${SCRIPT_DIR}/native"
readonly OUTPUT_DIR="${1:-${SCRIPT_DIR}/build/simulator}"
readonly PLATFORM="${2:-simulator}"
readonly REQUESTED_ARCH="${3:-$(uname -m)}"

if [[ "$(uname -s)" != "Darwin" ]]; then
  echo "error: official QuickJS iOS runtime must be built on macOS" >&2
  exit 1
fi

if [[ "$(zig version 2>/dev/null || true)" != "0.17.1" ]]; then
  echo "error: Zig 0.17.1 is required to build the Sting QuickJS iOS runtime from source" >&2
  exit 1
fi

case "${PLATFORM}" in
  simulator)
    readonly SDK_NAME="iphonesimulator"
    readonly VERSION_FLAG="-mios-simulator-version-min=${MIN_IOS_VERSION}"
    case "${REQUESTED_ARCH}" in
      arm64)
        readonly CLANG_ARCH="arm64"
        readonly ZIG_TARGET="aarch64-ios-simulator"
        ;;
      x86_64)
        readonly CLANG_ARCH="x86_64"
        readonly ZIG_TARGET="x86_64-ios-simulator"
        ;;
      *)
        echo "error: unsupported iOS Simulator architecture: ${REQUESTED_ARCH}" >&2
        exit 1
        ;;
    esac
    ;;
  device)
    readonly SDK_NAME="iphoneos"
    readonly VERSION_FLAG="-miphoneos-version-min=${MIN_IOS_VERSION}"
    if [[ "${REQUESTED_ARCH}" != "arm64" ]]; then
      echo "error: production iOS device builds currently support arm64 only" >&2
      exit 1
    fi
    readonly CLANG_ARCH="arm64"
    readonly ZIG_TARGET="aarch64-ios"
    ;;
  *)
    echo "error: platform must be 'simulator' or 'device', got ${PLATFORM}" >&2
    exit 1
    ;;
esac

readonly SDK="$(xcrun --sdk "${SDK_NAME}" --show-sdk-path)"
readonly CC="$(xcrun --sdk "${SDK_NAME}" --find clang)"
readonly LIBTOOL="$(xcrun --find libtool)"

mkdir -p "${CACHE_ROOT}" "${OUTPUT_DIR}"

if [[ ! -f "${ARCHIVE}" ]]; then
  curl --fail --location --silent --show-error "${QUICKJS_URL}" --output "${ARCHIVE}"
fi

actual_sha256="$(shasum -a 256 "${ARCHIVE}" | awk '{print $1}')"
if [[ "${actual_sha256}" != "${QUICKJS_SHA256}" ]]; then
  echo "error: QuickJS archive checksum mismatch" >&2
  exit 1
fi

if [[ ! -f "${SOURCE_DIR}/quickjs.c" ]]; then
  rm -rf "${SOURCE_DIR}"
  tar -xJf "${ARCHIVE}" -C "${CACHE_ROOT}"
fi

readonly WORK="${CACHE_ROOT}/build/official-quickjs-ios/${PLATFORM}/${REQUESTED_ARCH}"
rm -rf "${WORK}"
mkdir -p "${WORK}" "${OUTPUT_DIR}"

common_cflags=(
  -arch "${CLANG_ARCH}"
  -isysroot "${SDK}"
  "${VERSION_FLAG}"
  -fPIC
  -O2
  -D_GNU_SOURCE
  "-DCONFIG_VERSION=\"${QUICKJS_VERSION}\""
  -I"${SOURCE_DIR}"
)

objects=()
for source in quickjs.c libregexp.c libunicode.c cutils.c dtoa.c; do
  object="${WORK}/${source%.c}.o"
  "${CC}" "${common_cflags[@]}" -c "${SOURCE_DIR}/${source}" -o "${object}"
  objects+=("${object}")
done
"${LIBTOOL}" -static -o "${WORK}/libquickjs.a" "${objects[@]}"

# Let the SDK compiler resolve platform headers before Zig translates the ABI.
"${CC}" \
  -E \
  -P \
  -x c \
  -arch "${CLANG_ARCH}" \
  -isysroot "${SDK}" \
  "${VERSION_FLAG}" \
  -D_GNU_SOURCE \
  -I"${SOURCE_DIR}" \
  -I"${NATIVE_DIR}" \
  "${SCRIPT_DIR}/../../shared/quickjs_bindings.h" \
  > "${WORK}/quickjs_preprocessed.c"

# translate-c selects the frontend from the input extension.
# Keep the already-preprocessed translation unit named as C instead of `.i` so
# Aro parses the resolved declarations without trying to rediscover SDK headers.
zig translate-c \
  -target "${ZIG_TARGET}" \
  "${WORK}/quickjs_preprocessed.c" \
  > "${WORK}/quickjs_c.zig"

cp "${NATIVE_DIR}/runtime.zig" "${WORK}/runtime.zig"

zig build-lib \
  "${WORK}/runtime.zig" \
  -static \
  -fPIC \
  -target "${ZIG_TARGET}" \
  -OReleaseFast \
  -lc \
  --sysroot "${SDK}" \
  -femit-bin="${WORK}/libsting_quickjs_zig.a"

# Keep the app-facing link input to one archive. QuickJS and the Sting/Zig
# runtime remain independently built above, then libtool combines their object
# members without introducing a C/C++ runtime layer.
"${LIBTOOL}" -static \
  -o "${OUTPUT_DIR}/libsting_quickjs_ios.a" \
  "${WORK}/libsting_quickjs_zig.a" \
  "${WORK}/libquickjs.a"

printf 'built %s for %s (%s, %s/%s)\n' \
  "${OUTPUT_DIR}/libsting_quickjs_ios.a" \
  "${ZIG_TARGET}" \
  "${QUICKJS_VERSION}" \
  "${PLATFORM}" \
  "${REQUESTED_ARCH}"
