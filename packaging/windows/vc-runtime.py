#!/usr/bin/env python3
"""Gets the Microsoft C++ runtime DLLs (vcruntime140.dll, msvcp140.dll, …) for the app folder.

Qt and the app need them. Setup.exe installs the runtime when the PC lacks it, but the portable
zip installs nothing, so the DLLs go next to hyperbox.exe (Microsoft's "app-local" deployment;
they are on the redistributable list of Visual Studio's license). They come from the current
CRT redist package of Visual Studio's own manifest, where cargo-xwin gets the CRT, and the
manifest's SHA-256 checks the download.

Usage: vc-runtime.py <x86_64 | arm64> <download folder> <out folder>
"""

import hashlib
import json
import shutil
import sys
import urllib.request
import zipfile
from pathlib import Path

CHANNEL = "https://aka.ms/vs/17/release/channel"
# The current CRT redist of each architecture (Visual Studio's name and folder); it depends on
# the package of its toolset version, which holds the DLLs (Microsoft.VC.14.xx.<vs>.CRT.Redist.
# <ARCH>.base).
ARCHES = {"x86_64": ("X64", "x64"), "arm64": ("ARM64", "arm64")}


def fetch_json(url: str) -> dict:
    with urllib.request.urlopen(url, timeout=60) as response:
        return json.load(response)


def main() -> None:
    arch = sys.argv[1]
    download, out = (Path(a) for a in sys.argv[2:4])
    name, folder = ARCHES[arch]
    redist = f"Microsoft.VisualCpp.CRT.Redist.{name}"
    channel = fetch_json(CHANNEL)
    manifest = next(
        item
        for item in channel["channelItems"]
        if item["id"] == "Microsoft.VisualStudio.Manifests.VisualStudio"
    )
    packages = {p["id"]: p for p in fetch_json(manifest["payloads"][0]["url"])["packages"]}
    base = next(d for d in packages[redist]["dependencies"] if d.endswith(f".CRT.Redist.{name}.base"))
    payload = packages[base]["payloads"][0]

    vsix = download / payload["fileName"]
    if not vsix.exists():
        download.mkdir(parents=True, exist_ok=True)
        partial = vsix.with_suffix(".part")
        with urllib.request.urlopen(payload["url"], timeout=300) as response:
            partial.write_bytes(response.read())
        if hashlib.sha256(partial.read_bytes()).hexdigest() != payload["sha256"].lower():
            partial.unlink()
            sys.exit(f"{payload['fileName']}: the SHA-256 does not match the manifest")
        partial.rename(vsix)

    if out.exists():
        shutil.rmtree(out)
    out.mkdir(parents=True)
    with zipfile.ZipFile(vsix) as archive:
        for name in archive.namelist():
            path = Path(name)
            crt = path.parent
            if path.suffix == ".dll" and crt.name == "Microsoft.VC143.CRT" and crt.parent.name == folder:
                (out / path.name).write_bytes(archive.read(name))
    if not (out / "vcruntime140.dll").exists():
        sys.exit(f"{payload['fileName']} has no Microsoft.VC143.CRT/vcruntime140.dll")
    print(f"{out}: the C++ runtime of {base}")


if __name__ == "__main__":
    main()
