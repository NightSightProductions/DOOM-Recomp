#!/bin/bash
#
# Opt-in build of KosmicKrisp (Mesa's Vulkan driver for Metal) combining:
#   - Pinned upstream Mesa (commit matching HedgehogWSI v0.6.2)
#   - Pinned HedgehogWSI v0.6.2 decoupled Metal WSI patch series (includes
#     minImageCount=2 support on decoupled IMMEDIATE swapchains)
#   - All Recomp-Framework KosmicKrisp patches (safe VS math, Steam overlay fallback,
#     fillModeNonSolid, on-disk shader cache, device pipeline cache)
#   - Compatibility patch preserving MESA_KK_LEGACY_PRESENT fallback behavior
#
# The decoupled presenter defaults to OFF (MESA_VK_WSI_METAL_DECOUPLED=false).
# Enable it at runtime with MESA_VK_WSI_METAL_DECOUPLED=true (for IMMEDIATE / Adaptive VSync).
#
# Usage:
#   make kosmickrisp-hedgehog
#   # or stage directly into build/kosmickrisp for `make app`:
#   make kosmickrisp-hedgehog KK_HEDGEHOG_STAGE=build/kosmickrisp
#
# Requirements on Apple Silicon macOS 26+:
#   brew install llvm libclc spirv-llvm-translator ninja bison pkg-config
#   Vulkan SDK in /usr/local (recommended for static SPIRV-Tools portability),
#   or Homebrew spirv-tools + vulkan-loader for local developer builds.

set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd -P)"
PATCH_DIR="$ROOT/scripts/kosmickrisp-hedgehog"
FW_PATCH_DIR="$ROOT/framework/patches/mesa"

MESA_REPO="${MESA_REPO:-https://gitlab.freedesktop.org/mesa/mesa.git}"
MESA_PIN="${MESA_PIN:-cad5ef5553b83009f6e5c805011b653bd72a46db}"
HEDGEHOG_REPO="${HEDGEHOG_REPO:-https://github.com/masterhej/HedgehogWSI.git}"
HEDGEHOG_REF="${HEDGEHOG_REF:-v0.6.2}"
HEDGEHOG_PIN="${HEDGEHOG_PIN:-6e23634eb583f58debe2e1729dc7b5fba7b535d7}"

MACOS_MIN="${MACOS_MIN:-26.0}"
MESA_DIR="${MESA_DIR:-$ROOT/external/mesa-hedgehog}"
MESA_BUILD_DIR="${MESA_BUILD_DIR:-$ROOT/external/mesa-hedgehog-build}"
HEDGEHOG_DIR="${HEDGEHOG_DIR:-$ROOT/external/hedgehogwsi}"
VENV_DIR="${VENV_DIR:-$ROOT/external/mesa-hedgehog-venv}"
INSTALL_DIR="${INSTALL_DIR:-$ROOT/external/kk-hedgehog-install}"
STAGE_DIR="${STAGE_DIR:-$ROOT/build/kosmickrisp-hedgehog}"

die() { echo "error: $*" >&2; exit 1; }

[[ "$(uname -s)" == "Darwin" ]] || die "KosmicKrisp must be built on macOS 26+ (Metal 4 SDK)"
[[ "$(uname -m)" == "arm64" ]] || die "KosmicKrisp targets Apple Silicon (arm64)"
[[ -d "$FW_PATCH_DIR" ]] || die "framework patches not found at $FW_PATCH_DIR (run: git submodule update --init)"

export PATH="/opt/homebrew/opt/llvm/bin:/opt/homebrew/opt/bison/bin:$VENV_DIR/bin:/opt/homebrew/bin:/usr/local/bin:$PATH"

for tool in git ninja pkg-config; do
    command -v "$tool" >/dev/null 2>&1 || die "'$tool' not found on PATH"
done

PYTHON_BIN="${PYTHON_BIN:-}"
if [[ -z "$PYTHON_BIN" ]]; then
    if [[ -x /opt/homebrew/bin/python3 ]]; then
        PYTHON_BIN=/opt/homebrew/bin/python3
    else
        PYTHON_BIN="$(command -v python3 || true)"
    fi
fi
[[ -n "$PYTHON_BIN" ]] || die "python3 not found"

VULKAN_LOADER="${VULKAN_LOADER:-}"
if [[ -z "$VULKAN_LOADER" ]]; then
    if [[ -f /usr/local/lib/libvulkan.1.dylib ]]; then
        VULKAN_LOADER=/usr/local/lib/libvulkan.1.dylib
    elif [[ -f /opt/homebrew/lib/libvulkan.1.dylib ]]; then
        VULKAN_LOADER=/opt/homebrew/lib/libvulkan.1.dylib
    else
        die "libvulkan.1.dylib not found in /usr/local/lib or /opt/homebrew/lib (set VULKAN_LOADER)"
    fi
fi

PKG_PATHS=""
for d in /usr/local/lib/pkgconfig /opt/homebrew/lib/pkgconfig /opt/homebrew/share/pkgconfig /opt/homebrew/opt/llvm/lib/pkgconfig; do
    if [[ -d "$d" ]]; then
        PKG_PATHS="${PKG_PATHS:+$PKG_PATHS:}$d"
    fi
done
if [[ -n "${PKG_CONFIG_PATH:-}" ]]; then
    PKG_PATHS="${PKG_PATHS:+$PKG_PATHS:}$PKG_CONFIG_PATH"
fi

echo "==> [1/6] Fetching HedgehogWSI ($HEDGEHOG_REF @ ${HEDGEHOG_PIN:0:12})"
mkdir -p "$(dirname "$HEDGEHOG_DIR")" "$(dirname "$MESA_DIR")"
if [[ ! -d "$HEDGEHOG_DIR/.git" ]]; then
    git clone --no-checkout --no-hardlinks --depth 1 --branch "$HEDGEHOG_REF" "$HEDGEHOG_REPO" "$HEDGEHOG_DIR" 2>/dev/null || \
        git clone --no-checkout --no-hardlinks --depth 1 "$HEDGEHOG_REPO" "$HEDGEHOG_DIR"
fi
if ! git -C "$HEDGEHOG_DIR" cat-file -e "${HEDGEHOG_PIN}^{commit}" 2>/dev/null; then
    git -C "$HEDGEHOG_DIR" fetch --depth 1 origin "$HEDGEHOG_PIN" || \
        git -C "$HEDGEHOG_DIR" fetch --depth 1 origin "refs/tags/$HEDGEHOG_REF"
fi
git -C "$HEDGEHOG_DIR" checkout --force --detach "$HEDGEHOG_PIN"
[[ "$(git -C "$HEDGEHOG_DIR" rev-parse HEAD)" == "$HEDGEHOG_PIN" ]] || die "HedgehogWSI commit mismatch"

echo "==> [2/6] Fetching Mesa (${MESA_PIN:0:12})"
if [[ ! -d "$MESA_DIR/.git" ]]; then
    git clone --no-checkout --no-hardlinks --depth 1 --branch main "$MESA_REPO" "$MESA_DIR" 2>/dev/null || \
        git clone --no-checkout --no-hardlinks "$MESA_REPO" "$MESA_DIR"
fi
if ! git -C "$MESA_DIR" cat-file -e "${MESA_PIN}^{commit}" 2>/dev/null; then
    git -C "$MESA_DIR" fetch --depth 1 origin "$MESA_PIN"
fi
git -C "$MESA_DIR" checkout --force --detach "$MESA_PIN"
git -C "$MESA_DIR" reset --hard "$MESA_PIN"
git -C "$MESA_DIR" clean -fd
[[ "$(git -C "$MESA_DIR" rev-parse HEAD)" == "$MESA_PIN" ]] || die "Mesa commit mismatch"

echo "==> [3/6] Applying HedgehogWSI + Recomp-Framework + compatibility patches"
shopt -s nullglob
hh_patches=("$HEDGEHOG_DIR"/upstream/kosmickrisp/patches/*.patch)
[[ ${#hh_patches[@]} -gt 0 ]] || die "no HedgehogWSI patches found in $HEDGEHOG_DIR/upstream/kosmickrisp/patches"
for p in "${hh_patches[@]}"; do
    git -C "$MESA_DIR" apply --whitespace=error-all "$p"
    echo "    applied hedgehog/$(basename "$p")"
done

fw_patches=("$FW_PATCH_DIR"/*.patch)
[[ ${#fw_patches[@]} -gt 0 ]] || die "no framework patches found in $FW_PATCH_DIR"
for p in "${fw_patches[@]}"; do
    case "$(basename "$p")" in
        0002-*)
            git -C "$MESA_DIR" apply -C2 --exclude=src/vulkan/wsi/wsi_common_metal.c "$p"
            ;;
        *)
            git -C "$MESA_DIR" apply "$p"
            ;;
    esac
    echo "    applied framework/$(basename "$p")"
done

compat_patches=("$PATCH_DIR"/*.patch)
[[ ${#compat_patches[@]} -gt 0 ]] || die "no compatibility patches found in $PATCH_DIR"
for p in "${compat_patches[@]}"; do
    git -C "$MESA_DIR" apply --whitespace=error-all "$p"
    echo "    applied compat/$(basename "$p")"
done

git -C "$MESA_DIR" diff --check

echo "==> [4/6] Preparing Python/Meson build environment"
if [[ ! -x "$VENV_DIR/bin/meson" ]]; then
    "$PYTHON_BIN" -m venv "$VENV_DIR"
    "$VENV_DIR/bin/pip" install --quiet --disable-pip-version-check meson mako packaging pyyaml
fi

KK_MIN="-mmacosx-version-min=$MACOS_MIN"
MESON_ARGS=(
    "--prefix=$INSTALL_DIR"
    "--buildtype=release"
    "-Db_ndebug=true"
    "-Dplatforms=macos"
    "-Dvulkan-drivers=kosmickrisp"
    "-Dgallium-drivers="
    "-Dopengl=false"
    "-Dzstd=disabled"
    "--prefer-static"
    "-Dc_args=$KK_MIN"
    "-Dcpp_args=$KK_MIN"
    "-Dobjc_args=$KK_MIN"
    "-Dc_link_args=$KK_MIN"
    "-Dcpp_link_args=$KK_MIN"
    "-Dobjc_link_args=$KK_MIN"
)
if [[ -n "$PKG_PATHS" ]]; then
    MESON_ARGS+=("--pkg-config-path=$PKG_PATHS")
fi

echo "==> [5/6] Configuring and building KosmicKrisp (MACOS_MIN=$MACOS_MIN)"
export MACOSX_DEPLOYMENT_TARGET="$MACOS_MIN"
export PKG_CONFIG_PATH="$PKG_PATHS"
export CMAKE_PREFIX_PATH="/opt/homebrew/opt/llvm:/opt/homebrew:${CMAKE_PREFIX_PATH:-}"

if [[ ! -f "$MESA_BUILD_DIR/build.ninja" ]]; then
    "$VENV_DIR/bin/meson" setup "$MESA_BUILD_DIR" "$MESA_DIR" "${MESON_ARGS[@]}"
fi
ninja -C "$MESA_BUILD_DIR" install

echo "==> [6/6] Staging driver and metadata into $STAGE_DIR"
DYLIB="$INSTALL_DIR/lib/libvulkan_kosmickrisp.dylib"
[[ -f "$DYLIB" ]] || die "libvulkan_kosmickrisp.dylib was not produced at $DYLIB"
xcrun lipo "$DYLIB" -verify_arch arm64

rm -rf "$STAGE_DIR"
mkdir -p "$STAGE_DIR/drirc.d"
cp "$DYLIB" "$STAGE_DIR/libvulkan_kosmickrisp.dylib"
install_name_tool -id @loader_path/libvulkan_kosmickrisp.dylib "$STAGE_DIR/libvulkan_kosmickrisp.dylib"
cp "$VULKAN_LOADER" "$STAGE_DIR/libvulkan.1.dylib"

cat > "$STAGE_DIR/kosmickrisp_icd.json" << 'EOF'
{
    "file_format_version": "1.0.1",
    "ICD": { "library_path": "./libvulkan_kosmickrisp.dylib", "api_version": "1.4.0" }
}
EOF

cp "$MESA_DIR/src/util/00-mesa-defaults.conf" "$MESA_DIR/src/kosmickrisp/vulkan/00-kk-defaults.conf" "$STAGE_DIR/drirc.d/"
FW_REV="unknown"
if [[ -e "$ROOT/framework/.git" ]]; then
    FW_REV="$(git -C "$ROOT/framework" rev-parse HEAD 2>/dev/null || echo unknown)"
elif git -C "$ROOT" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
    FW_REV="$(git -C "$ROOT" ls-tree HEAD framework 2>/dev/null | awk '{print $3}')"
    FW_REV="${FW_REV:-unknown}"
fi
{
    git -C "$MESA_DIR" log -1 --format='mesa %H (%cd)'
    echo "hedgehogwsi $HEDGEHOG_REF ($HEDGEHOG_PIN)"
    echo "framework-patches $FW_REV"
} > "$STAGE_DIR/VERSION"

cp "$MESA_DIR/docs/license.rst" "$STAGE_DIR/LICENSE-mesa.rst"
if [[ -f "$HEDGEHOG_DIR/LICENSE" ]]; then
    cp "$HEDGEHOG_DIR/LICENSE" "$STAGE_DIR/LICENSE-hedgehogwsi"
fi
cat > "$STAGE_DIR/THIRD_PARTY.txt" << 'EOF'
libvulkan_kosmickrisp.dylib: KosmicKrisp from Mesa (https://mesa3d.org), MIT license, see LICENSE-mesa.rst;
  with HedgehogWSI decoupled Metal WSI patches (https://github.com/masterhej/HedgehogWSI), MIT license, see LICENSE-hedgehogwsi.
libvulkan.1.dylib: the Khronos Vulkan loader (https://github.com/KhronosGroup/Vulkan-Loader), Apache-2.0 license.
EOF

echo "--- Staged VERSION ---"
cat "$STAGE_DIR/VERSION"
echo "--- otool -L libvulkan_kosmickrisp.dylib ---"
otool -L "$STAGE_DIR/libvulkan_kosmickrisp.dylib"
if otool -L "$STAGE_DIR/libvulkan_kosmickrisp.dylib" | grep -q '/opt/homebrew/'; then
    echo "note: libvulkan_kosmickrisp.dylib links Homebrew shared libraries (fine for local use; install the Vulkan SDK in /usr/local for a portable app bundle)." >&2
fi
echo "Built: $STAGE_DIR"
