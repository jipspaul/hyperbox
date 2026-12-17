#!/usr/bin/env python3
"""The Windows app icons, from the rendered PNGs of ../build.py (one image per size, so no size is
scaled from another):

- hyperbox.ico: the app icon (hicolor/<px>x<px>/apps/email.hyperbox.Hyperbox.png).
- hyperbox-dev.ico: a dev profile's icon, with the "DEV" pill (dev/<px>.png).

crates/app/build.rs puts one of them in the executable as IDI_ICON1, which Explorer, the taskbar
and Qt's windows show. Run after ../build.py: python3 crates/desktop/data/icons/windows/build.py
Needs Pillow."""
import pathlib

from PIL import Image

HERE = pathlib.Path(__file__).resolve().parent
ICONS = HERE.parent


def ico(out: pathlib.Path, pngs: list[pathlib.Path]) -> None:
    images = [Image.open(p).convert('RGBA') for p in pngs]
    images.sort(key=lambda i: i.width)
    images[-1].save(out, format='ICO', sizes=[i.size for i in images],
                    append_images=images[:-1])
    print(out.name, [i.width for i in images])


ico(HERE / 'hyperbox.ico',
    [ICONS / f'hicolor/{px}x{px}/apps/email.hyperbox.Hyperbox.png'
     for px in (16, 24, 32, 48, 64, 96, 128, 256)])
ico(HERE / 'hyperbox-dev.ico',
    [ICONS / f'dev/{px}.png' for px in (16, 24, 32, 48, 64, 128, 256)])
