#!/usr/bin/env bash
# Build the offline shader tools under external/ (never part of the
# repository):
#   external/bin/o2n-uam      uam (devkitPro, MIT) at a pinned commit with
#                             tools/shaders/uam/o2n-uam.patch applied
#   external/xlate/           the translator front end (tools/shaders/xlate)
#                             with the vendored Ryujinx shader library
#   external/shader-venv/     Python with lz4 for the shader extractor
# Needs git, meson, ninja, bison, flex, a C++ compiler, Python 3 with mako, and the .NET 10
# SDK. A part is rebuilt when its sources changed since it was built (a stamp
# beside each output); pass --force to rebuild everything. --uam-only builds
# uam alone (the runtime's build compiles its upscaler shaders with it;
# needs no .NET).
#
# O2N_XLATE_SELF_CONTAINED=1 publishes the translator with the .NET runtime
# beside it (external/xlate/o2n_xlate runs on its own, with the runtime's
# licence texts in external/xlate/licenses/): the prebuilt tools and the
# AppImage carry that one, so a user needs no .NET.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

UAM_URL=https://github.com/devkitPro/uam
UAM_COMMIT=5a5afc2bae8b55409ab36ba45be63fcb73f68993
UAM_SRC="$ROOT/external/uam-src"
UAM_BIN="$ROOT/external/bin/o2n-uam"
PATCH="$ROOT/tools/shaders/uam/o2n-uam.patch"
XLATE_OUT="$ROOT/external/xlate"
VENV="$ROOT/external/shader-venv"
FORCE=0
UAM_ONLY=0
for a in "$@"; do
    case "$a" in
        --force) FORCE=1 ;;
        --uam-only) UAM_ONLY=1 ;;
        *) echo "usage: $0 [--force] [--uam-only]" >&2; exit 2 ;;
    esac
done

fail() {
    echo "shader-tools: $*" >&2
    exit 1
}

need() {
    command -v "$1" >/dev/null 2>&1 || fail "$1 is required ($2)"
}

mkdir -p "$ROOT/external/bin"

# A hash of the files a part is built from.
stamp_of() {
    { echo "$UAM_COMMIT"; find "$@" -type f -not -path '*/bin/*' -not -path '*/obj/*' \
          -not -name '*.pyc' -print0 | sort -z | xargs -0 sha256sum | sed "s|$ROOT/||"; } |
        sha256sum | cut -c1-16
}
stale() { # <output> <stamp file> <stamp>
    [ "$FORCE" = 1 ] || [ ! -e "$1" ] || [ "$(cat "$2" 2>/dev/null)" != "$3" ]
}
UAM_STAMP=$(stamp_of "$PATCH")
XLATE_SC="${O2N_XLATE_SELF_CONTAINED:-0}"
XLATE_STAMP="$(stamp_of "$ROOT/tools/shaders/xlate" "$ROOT/third_party/ryujinx-shader")-sc$XLATE_SC"

# --- uam ---------------------------------------------------------------------
if stale "$UAM_BIN" "$UAM_BIN.stamp" "$UAM_STAMP"; then
    need git "to fetch uam"
    need meson "to build uam"
    need ninja "to build uam"
    need c++ "to build uam"
    need bison "to build uam"
    need flex "to build uam"
    python3 -c 'import mako' 2>/dev/null || fail "Python's mako module is required to build uam"
    if [ ! -d "$UAM_SRC/.git" ]; then
        echo "shader-tools: cloning uam into external/uam-src"
        git clone --quiet "$UAM_URL" "$UAM_SRC"
    fi
    git -C "$UAM_SRC" fetch --quiet origin
    git -C "$UAM_SRC" checkout --quiet --force "$UAM_COMMIT"
    git -C "$UAM_SRC" clean --quiet -fdx -e build
    git -C "$UAM_SRC" apply "$PATCH"
    if [ ! -f "$UAM_SRC/build/build.ninja" ]; then
        # meson writes its errors to stdout: shown only when it fails.
        if ! out="$(meson setup --buildtype=release "$UAM_SRC/build" "$UAM_SRC" 2>&1)"; then
            echo "$out" >&2
            fail "meson could not set up uam's build"
        fi
    fi
    # The same binary from the same source at any time: shader packs remember
    # uam by its hash and compile everything again for another one (a new
    # app version's toolkit, for one). GCC's __DATE__ and __TIME__ take this.
    SOURCE_DATE_EPOCH="$(git -C "$UAM_SRC" show -s --format=%ct HEAD)" ninja -C "$UAM_SRC/build"
    # Renamed into place: a running compile keeps the old file.
    cp "$UAM_SRC/build/uam" "$UAM_BIN.tmp"
    mv -f "$UAM_BIN.tmp" "$UAM_BIN"
    echo "$UAM_STAMP" > "$UAM_BIN.stamp"
    echo "shader-tools: built $UAM_BIN"
else
    echo "shader-tools: uam already built at $UAM_BIN"
fi
[ "$UAM_ONLY" = 1 ] && exit 0

# --- translator ----------------------------------------------------------------
if stale "$XLATE_OUT/o2n_xlate.dll" "$XLATE_OUT/.o2n-stamp" "$XLATE_STAMP"; then
    need dotnet "the .NET 10 SDK, to build the translator"
    sc=()
    if [ "$XLATE_SC" = 1 ]; then
        case "$(uname -m)" in
            x86_64) rid=linux-x64 ;;
            aarch64) rid=linux-arm64 ;;
            *) fail "no .NET runtime for $(uname -m)" ;;
        esac
        # No ICU on the user's system needed: the translator formats no text
        # by culture.
        sc=(-r "$rid" --self-contained true -p:InvariantGlobalization=true)
    fi
    # One kind at a time: a self-contained build leaves the runtime's files.
    rm -rf "${XLATE_OUT:?}"
    # No shared build servers: they outlive the build and hold the tree.
    # Without the commit in the assembly's version: the same translator from
    # the same source at every commit (packs translate again for another).
    dotnet publish "$ROOT/tools/shaders/xlate/o2n_xlate.csproj" -c Release --nologo \
        -o "$XLATE_OUT" --artifacts-path "$ROOT/external/xlate-build" "${sc[@]}" \
        -nodeReuse:false -p:UseSharedCompilation=false \
        -p:IncludeSourceRevisionInInformationalVersion=false
    if [ "$XLATE_SC" = 1 ]; then
        # The runtime's LTTng trace provider links liblttng-ust, which few
        # systems have; .NET runs without it.
        rm -f "$XLATE_OUT/libcoreclrtraceptprovider.so"
        dn="$(dirname "$(readlink -f "$(command -v dotnet)")")"
        mkdir -p "$XLATE_OUT/licenses"
        for f in LICENSE.txt ThirdPartyNotices.txt; do
            src=""
            for d in "$dn" /usr/share/licenses/dotnet-runtime; do
                if [ -f "$d/$f" ]; then src="$d/$f"; break; fi
            done
            [ -n "$src" ] || fail "no $f of the .NET runtime: its licence goes with it"
            cp "$src" "$XLATE_OUT/licenses/dotnet-$f"
        done
    fi
    echo "$XLATE_STAMP" > "$XLATE_OUT/.o2n-stamp"
    echo "shader-tools: built $XLATE_OUT/o2n_xlate.dll"
else
    echo "shader-tools: translator already built at $XLATE_OUT/o2n_xlate.dll"
fi

# --- extractor's Python ------------------------------------------------------
if [ "$FORCE" = 1 ] || [ ! -x "$VENV/bin/python3" ]; then
    python3 -m venv "$VENV"
    # lz4, and backports.zstd before Python 3.14, at pinned versions.
    "$VENV/bin/python3" -m pip install --quiet -r "$ROOT/tools/shaders/requirements.txt" ||
        echo "shader-tools: warning: tools/shaders/requirements.txt was not installed; the extractor falls back to a slow pure-Python LZ4 and skips zstd-compressed files (and lists them)" >&2
    echo "shader-tools: Python for the extractor in $VENV"
else
    echo "shader-tools: extractor Python already in $VENV"
fi
