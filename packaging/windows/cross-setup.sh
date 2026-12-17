#!/usr/bin/env bash
# Sets up the Windows build on Linux (x86_64): Rust's MSVC target, clang-cl and the Windows SDK
# through cargo-xwin, and Qt for Windows (MSVC) beside the Linux Qt of the same version. The
# build tools (moc, rcc, qmlcachegen) run from the Linux Qt; the headers, libraries, plugins
# and QML modules come from the Windows Qt. A `qmake-cross` script answers cxx-qt's queries
# with that split.
#
# Usage: cross-setup.sh <Linux Qt, e.g. ~/Qt/6.12.0/gcc_64> [<prefix>, default ~/qt-win]
# Then:  source <prefix>/env.sh
#        cargo xwin build --target x86_64-pc-windows-msvc -p hyperbox --bin hyperbox
#        packaging/windows/deploy.py target/x86_64-pc-windows-msvc/debug/hyperbox.exe \
#            <prefix>/msvc2022_64 dist/windows/Hyperbox
# Needs: clang, lld and LLVM's tools (clang-cl, lld-link, llvm-ar, llvm-lib, llvm-readobj;
# Ubuntu: `apt install clang lld llvm`), 7z, curl, rustup.
set -euo pipefail

HOST_QT=$(realpath "$1")
PREFIX=$(realpath -m "${2:-$HOME/qt-win}")
QT_VERSION=$("$HOST_QT/bin/qmake" -query QT_VERSION)
V=${QT_VERSION//./}
WIN=$PREFIX/msvc2022_64
REPO=https://download.qt.io/online/qtsdkrepository/windows_x86

rustup target add x86_64-pc-windows-msvc
command -v cargo-xwin >/dev/null || cargo install cargo-xwin --locked

# Qt for Windows, from Qt's online repository (aqtinstall does not know its layout since 6.12).
# Each package folder lists its archives; take the ones of the modules the app uses.
mkdir -p "$PREFIX/download" "$WIN"
fetch() { # <package folder URL> <archive name part>
    local name
    name=$(curl -sf "$1/" | grep -o "href=\"[^\"?]*$2[^\"]*\.7z\"" | head -1 | sed 's/href="//;s/"//')
    [ -n "$name" ] || { echo "no $2 archive in $1" >&2; exit 1; }
    [ -f "$PREFIX/download/$name" ] || curl -sfL -o "$PREFIX/download/$name" "$1/$name"
    7z x -y -o"$WIN" "$PREFIX/download/$name" >/dev/null
}
BASE=$REPO/desktop/qt6_$V/qt6_${V}_msvc2022_64
for part in qtbase qtdeclarative qtsvg qttools qttranslations d3dcompiler_47 opengl32sw; do
    fetch "$BASE/qt.qt6.$V.win64_msvc2022_64" "$part"
done
for addon in qtshadertools qtmultimedia qtimageformats; do
    fetch "$BASE/qt.qt6.$V.addons.$addon.win64_msvc2022_64" "$addon"
done
fetch "$REPO/extensions/qtpdf/$V/msvc2022_64/extensions.qtpdf.$V.win64_msvc2022_64" qtpdf
# The two run-time DLLs come at the archive's top; a Qt install has them in bin.
for dll in d3dcompiler_47.dll opengl32sw.dll; do
    [ -f "$WIN/$dll" ] && mv "$WIN/$dll" "$WIN/bin/"
done

# The Linux build tools, with rcc made to compress with zlib: Qt for Windows has no zstd, and a
# zstd resource does not link (qResourceFeatureZstd).
mkdir -p "$PREFIX/host-libexec"
for tool in "$HOST_QT"/libexec/*; do ln -sf "$tool" "$PREFIX/host-libexec/"; done
rm -f "$PREFIX/host-libexec/rcc"
cat >"$PREFIX/host-libexec/rcc" <<EOF
#!/bin/sh
exec "$HOST_QT/libexec/rcc" --no-zstd "\$@"
EOF
chmod +x "$PREFIX/host-libexec/rcc"

cat >"$PREFIX/qmake-cross" <<EOF
#!/bin/sh
# qmake for the Windows build: the tools from the Linux Qt (QT_HOST_*), the rest from the
# Windows Qt (QT_INSTALL_*).
all() {
    "$HOST_QT/bin/qmake" -query | sed \\
        -e "/^QT_INSTALL_/s#$HOST_QT#$WIN#" \\
        -e "s#^QT_HOST_LIBEXECS:.*#QT_HOST_LIBEXECS:$PREFIX/host-libexec#" \\
        -e "s/^QMAKE_XSPEC:.*/QMAKE_XSPEC:win32-msvc/"
}
if [ "\$1" = "-query" ] && [ -n "\$2" ]; then
    all | grep "^\${2%/get}:" | head -1 | cut -d: -f2-
else
    all
fi
EOF
chmod +x "$PREFIX/qmake-cross"

LLVM=$(dirname "$(realpath "$(command -v llvm-readobj || command -v clang)")")
cat >"$PREFIX/env.sh" <<EOF
# The Windows cross build (packaging/windows/cross-setup.sh). sccache is off: the cross build
# was not tried with it.
export PATH=$(printf '%q' "$LLVM"):\$PATH
export QMAKE=$(printf '%q' "$PREFIX/qmake-cross") XWIN_ACCEPT_LICENSE=1 RUSTC_WRAPPER=
EOF
echo "Ready: source $PREFIX/env.sh"
