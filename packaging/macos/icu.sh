#!/usr/bin/env bash
# Builds ICU's static libraries for one macOS architecture into a prefix, once; build.sh points
# ICU_ROOT at it. Homebrew's icu4c serves arm64 on Apple silicon, but Homebrew has no Intel
# macOS bottles any more, so the x86_64 build makes its own. On Apple silicon the x86_64 build
# runs under Rosetta (`softwareupdate --install-rosetta`), so ICU's tools run while it builds.
#
# Usage: icu.sh <arm64 | x86_64> <prefix>
set -euo pipefail

arch=$1
prefix=$2
version=79.1
sha256=06fa63ecb521048f8082f12ad988f6b678d90cbd88aafce24cbc94902b191d99
# The oldest macOS of the app (build.sh).
min=${MACOSX_DEPLOYMENT_TARGET:-15.0}

if [ -f "$prefix/.done-$version-$min" ]; then
  exit 0
fi

src=${HOME}/Library/Caches/hyperbox/icu4c-$version-sources.tgz
if ! echo "$sha256  $src" | shasum -a 256 -c - >/dev/null 2>&1; then
  mkdir -p "$(dirname "$src")"
  curl -sfL -o "$src.part" \
    "https://github.com/unicode-org/icu/releases/download/release-$version/icu4c-$version-sources.tgz"
  echo "$sha256  $src.part" | shasum -a 256 -c - >/dev/null ||
    { rm -f "$src.part"; echo "icu4c-$version-sources.tgz: the SHA-256 does not match" >&2; exit 1; }
  mv "$src.part" "$src"
fi

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
tar xzf "$src" -C "$work"
rm -rf "$prefix"
flags="-arch $arch -mmacosx-version-min=$min -O2"
# -arch for every compile and link (Apple's clang keeps its own default under `arch`), and the
# whole build in the architecture's own process, so ICU's data tools run as it (Rosetta).
arch "-$arch" /bin/bash -c "
  set -euo pipefail
  cd '$work/icu/source'
  CFLAGS='$flags' CXXFLAGS='$flags' LDFLAGS='-arch $arch' ./runConfigureICU MacOSX --prefix='$prefix' \
    --enable-static --disable-shared --disable-tests --disable-samples --disable-extras >/dev/null
  make -j\"\$(sysctl -n hw.ncpu)\" >/dev/null
  make install >/dev/null
"
for lib in icuuc icui18n icudata; do
  [ "$(lipo -archs "$prefix/lib/lib$lib.a")" = "$arch" ] ||
    { echo "lib$lib.a is not $arch" >&2; exit 1; }
done
touch "$prefix/.done-$version-$min"
echo "ICU $version for $arch in $prefix"
