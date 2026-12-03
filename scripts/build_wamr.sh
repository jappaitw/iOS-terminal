#!/bin/sh
# Builds WAMR (interpreter + WASI) as iOS static libraries for PocketCode —
# same pattern as build_libgit2.sh. Produces:
#   ThirdParty/wamr/device/libiwasm.a      (iphoneos, arm64)
#   ThirdParty/wamr/simulator/libiwasm.a   (iphonesimulator, arm64)
#   ThirdParty/wamr/include/               (wasm_export.h …)
#
#   sh scripts/build_wamr.sh [path-to-wamr-source]   # default ~/wamr
set -e
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
WAMR_SRC="${1:-$HOME/wamr}"
OUT="$ROOT/ThirdParty/wamr"
CMAKE_DIR="$ROOT/scripts/wamr-static"

[ -d "$WAMR_SRC/core/iwasm" ] || {
    echo "WAMR source not found at $WAMR_SRC"
    echo "  git clone --depth 1 https://github.com/bytecodealliance/wasm-micro-runtime.git ~/wamr"
    exit 1
}

build() { # $1 = sdk (iphoneos|iphonesimulator)  $2 = outdir name
    sdk="$1"; name="$2"
    builddir="$ROOT/build/wamr-$name"
    rm -rf "$builddir"
    echo "==> WAMR for $sdk"
    cmake -S "$CMAKE_DIR" -B "$builddir" -G "Unix Makefiles" \
        -DWAMR_ROOT_DIR="$WAMR_SRC" \
        -DCMAKE_C_COMPILER="$(xcrun -f clang)" \
        -DCMAKE_CXX_COMPILER="$(xcrun -f clang++)" \
        -DCMAKE_OSX_SYSROOT="$(xcrun --sdk "$sdk" --show-sdk-path)" \
        -DCMAKE_OSX_ARCHITECTURES=arm64 \
        -DCMAKE_SYSTEM_NAME=iOS \
        -DCMAKE_SYSTEM_PROCESSOR=arm64 \
        -DCMAKE_OSX_DEPLOYMENT_TARGET=16.0 \
        -DCMAKE_BUILD_TYPE=Release \
        > /dev/null
    cmake --build "$builddir" -j 8 | tail -2
    mkdir -p "$OUT/$name"
    cp "$builddir/libiwasm.a" "$OUT/$name/libiwasm.a"
}

build iphoneos device
build iphonesimulator simulator

mkdir -p "$OUT/include"
cp "$WAMR_SRC"/core/iwasm/include/*.h "$OUT/include/"
echo "OK:"
ls -la "$OUT/device/libiwasm.a" "$OUT/simulator/libiwasm.a"
ls "$OUT/include" | head
