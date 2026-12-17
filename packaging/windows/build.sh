#!/usr/bin/env bash
# The Windows release build (x86_64), made on Linux: one cross cargo build, Qt next to the
# binary, and from that folder (docs/adr/0017):
#   dist/windows/Hyperbox-<version>-windows-x86_64-Setup.exe
#                                             the installer people download: it installs for the
#                                             person only (no administrator), with the Microsoft
#                                             C++ runtime when the PC lacks it, and a Start menu
#                                             and desktop shortcut
#   dist/windows/Hyperbox-*-windows-x86_64-full.nupkg, releases.windows-x86_64.json, assets…
#                                             the app's own updates (Velopack), as on Linux and macOS
# Needs: the cross toolchain (packaging/windows/cross-setup.sh; CROSS names its prefix, default
# ~/qt-win) and vpk (dotnet tool install -g vpk --version 1.3.39-g8d2844f).
# Signing: with WINDOWS_SIGN_PFX (a code signing certificate and key, PKCS #12) and
# WINDOWS_SIGN_PASSWORD_FILE, vpk signs every file through packaging/windows/sign.sh
# (osslsigncode). Without them the release is unsigned, and SmartScreen warns before the first
# start. A self-signed certificate signs too, but only a PC that trusts it sees a publisher.
# The OAuth clients and the logo key come from the environment (see docs/release.md).
set -euo pipefail
cd "$(dirname "$0")/../.."

version=${HYPERBOX_VERSION:-$(sed -n 's/^version = "\(.*\)"/\1/p' Cargo.toml | head -n1)}
export HYPERBOX_VERSION=$version
cross=${CROSS:-$HOME/qt-win}
out=${OUT:-dist/windows}
target=${CARGO_TARGET_DIR:-target}/x86_64-pc-windows-msvc/release
channel=windows-x86_64

# shellcheck source=/dev/null
source "$cross/env.sh"
cargo xwin build --release --locked --target x86_64-pc-windows-msvc -p hyperbox --bin hyperbox
# The line tables are in the PDB beside the binary, for the release workflow's symbol upload
# (docs/adr/0026); the binary keeps none.
rm -rf dist/symbols
mkdir -p dist/symbols
cp "$target/hyperbox.pdb" dist/symbols/

work=$(mktemp -d)
python3 packaging/windows/deploy.py "$target/hyperbox.exe" "$cross/msvc2022_64" "$work/Hyperbox"

mkdir -p "$out"
# vpk adds its updater (Update.exe) and makes the installer, the portable zip, the full package,
# a delta from the last release when that release's full package is in the folder, and the feed
# releases.windows-x86_64.json. The pack ID and the channels name the packages and the updater's
# folders: never change them.
if [ -n "${PREVIOUS_RELEASES:-}" ]; then
  vpk "[win]" download github --repoUrl "$PREVIOUS_RELEASES" --channel "$channel" \
    --outputDir "$out" || echo "no earlier release in $PREVIOUS_RELEASES: no delta package"
fi
sign_args=()
if [ -n "${WINDOWS_SIGN_PFX:-}" ]; then
  export WINDOWS_SIGN_PFX WINDOWS_SIGN_PASSWORD_FILE
  sign_args+=(--signTemplate "$PWD/packaging/windows/sign.sh {{file}}")
fi
vpk "[win]" pack --yes --packId Hyperbox --packTitle Hyperbox --packAuthors Hyperbox \
  --packVersion "$version" --channel "$channel" --packDir "$work/Hyperbox" \
  --mainExe hyperbox.exe --icon crates/desktop/data/icons/windows/hyperbox.ico \
  --framework vcredist143-x64 --shortcuts Desktop,StartMenuRoot --outputDir "$out" \
  ${sign_args[@]+"${sign_args[@]}"}
# Every file people download names its version (owner, 2026-12-05).
mv -f "$out/Hyperbox-$channel-Setup.exe" "$out/Hyperbox-$version-$channel-Setup.exe"
rm -rf "$work"
echo "built $out/Hyperbox-$version-$channel-Setup.exe"
