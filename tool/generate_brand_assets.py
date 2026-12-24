"""Generate deterministic platform assets from the Voidline vector mark.

The canonical artwork is a 64-unit vector path shared with Flutter's
``UsqueLogo`` painter (``voidline-logo.svg`` / ``voidline-mark.svg``) and
Android's vector drawables. This script rasterises it with Pillow for the OS
packaging slots that still require bitmaps (ICO, ICNS, macOS AppIcon, Windows
runner, TV banners and README/UI previews), using the Material 3 blue palette.

Run from the repository root::

    python3 tool/generate_brand_assets.py

Settings, widgets and colour tokens are not generated here.
"""

from __future__ import annotations

from pathlib import Path

from PIL import Image, ImageDraw, ImageFont

ROOT = Path(__file__).resolve().parents[1]
FLUTTER = ROOT / "apps" / "usque_gui"
FONTS = FLUTTER / "assets" / "fonts"

# Material 3 vibrant blue fallback palette (see voidline_theme.dart).
BRAND = (0, 86, 210)  # light primary #0056D2
BRAND_END = (46, 86, 185)  # primary -> tertiary blend #2E56B9
ON_BRAND = (255, 255, 255)
BRAND_DARK = (178, 197, 255)  # dark primary #B2C5FF
BRAND_DARK_END = (190, 195, 250)  # #BEC3FA
ON_BRAND_DARK = (0, 43, 114)  # #002B72
INK = (24, 27, 37)  # #181B25
CANVAS = (250, 248, 255)  # #FAF8FF
BRAND_SOFT = (218, 226, 255)  # #DAE2FF

# Lightning "V" polygon in the 64 x 64 design box.
GLYPH = (
    (7, 5),
    (21, 5),
    (34, 37),
    (39, 20),
    (31, 20),
    (39, 5),
    (56, 5),
    (43, 35),
    (52, 35),
    (30, 59),
    (24, 59),
)


def _gradient(size: int, start: tuple[int, int, int], end: tuple[int, int, int]) -> Image.Image:
    """Diagonal top-left to bottom-right gradient, built small and upscaled."""
    steps = 64
    small = Image.new("RGB", (steps, steps))
    pixels = small.load()
    for y in range(steps):
        for x in range(steps):
            t = (x + y) / (2 * (steps - 1))
            pixels[x, y] = tuple(
                round(a + (b - a) * t) for a, b in zip(start, end, strict=True)
            )
    return small.resize((size, size), Image.Resampling.BILINEAR).convert("RGBA")


def badge(
    size: int,
    start: tuple[int, int, int],
    end: tuple[int, int, int],
    glyph: tuple[int, int, int],
) -> Image.Image:
    """Round Voidline badge with the vector lightning "V"."""
    supersample = 4 if size <= 256 else 2
    side = size * supersample
    mask = Image.new("L", (side, side), 0)
    ImageDraw.Draw(mask).ellipse((0, 0, side - 1, side - 1), fill=255)
    canvas = Image.new("RGBA", (side, side), (0, 0, 0, 0))
    canvas.alpha_composite(_gradient(side, start, end))
    canvas.putalpha(mask)
    glyph_layer = Image.new("RGBA", (side, side), (0, 0, 0, 0))
    points = [(x * side / 64, y * side / 64) for x, y in GLYPH]
    ImageDraw.Draw(glyph_layer).polygon(points, fill=(*glyph, 255))
    canvas.alpha_composite(glyph_layer)
    if supersample > 1:
        canvas = canvas.resize((size, size), Image.Resampling.LANCZOS)
    return canvas


def glyph(size: int, color: tuple[int, int, int], coverage: float = 1.0) -> Image.Image:
    """Transparent glyph-only bitmap whose longest side fills ``coverage``."""
    supersample = 4 if size <= 512 else 2
    side = size * supersample
    min_x = min(x for x, _ in GLYPH)
    max_x = max(x for x, _ in GLYPH)
    min_y = min(y for _, y in GLYPH)
    max_y = max(y for _, y in GLYPH)
    span = max(max_x - min_x, max_y - min_y)
    scale = side * coverage / span
    offset_x = (side - (max_x - min_x) * scale) / 2 - min_x * scale
    offset_y = (side - (max_y - min_y) * scale) / 2 - min_y * scale
    layer = Image.new("RGBA", (side, side), (0, 0, 0, 0))
    points = [(x * scale + offset_x, y * scale + offset_y) for x, y in GLYPH]
    ImageDraw.Draw(layer).polygon(points, fill=(*color, 255))
    if supersample > 1:
        layer = layer.resize((size, size), Image.Resampling.LANCZOS)
    return layer


def resize(source: Image.Image, size: int) -> Image.Image:
    return source.resize((size, size), Image.Resampling.LANCZOS)


def save_android() -> None:
    """TV banners only; adaptive/notification/tile icons are vector drawables."""
    resources = FLUTTER / "android" / "app" / "src" / "main" / "res"
    foreground_sizes = {
        "mipmap-mdpi": 108,
        "mipmap-hdpi": 162,
        "mipmap-xhdpi": 216,
        "mipmap-xxhdpi": 324,
        "mipmap-xxxhdpi": 432,
    }
    banner = Image.new("RGB", (320, 180), CANVAS)
    draw = ImageDraw.Draw(banner)
    draw.ellipse((-70, -100, 170, 140), fill=BRAND_SOFT)
    icon = badge(112, BRAND, BRAND_END, ON_BRAND)
    banner.paste(icon, (28, 34), icon)
    title_font = ImageFont.truetype(str(FONTS / "SpaceGrotesk-Bold.ttf"), 38)
    subtitle_font = ImageFont.truetype(str(FONTS / "Manrope-Regular.ttf"), 14)
    draw.text((158, 56), "Voidline", fill=BRAND, font=title_font)
    draw.text((160, 105), "Native WARP client", fill=INK, font=subtitle_font)
    for folder, size in foreground_sizes.items():
        destination = resources / folder.replace("mipmap-", "drawable-")
        destination.mkdir(parents=True, exist_ok=True)
        banner.resize(
            (round(320 * size / 216), round(180 * size / 216)),
            Image.Resampling.LANCZOS,
        ).save(destination / "tv_banner.png", optimize=True)


def save_macos(source: Image.Image) -> None:
    destination = FLUTTER / "macos" / "Runner" / "Assets.xcassets" / "AppIcon.appiconset"
    destination.mkdir(parents=True, exist_ok=True)
    for size in (16, 32, 64, 128, 256, 512, 1024):
        resize(source, size).save(destination / f"app_icon_{size}.png", optimize=True)


def save_macos_menu_bar() -> None:
    destination = FLUTTER / "macos" / "Runner" / "Assets.xcassets" / "MenuBarMark.imageset"
    destination.mkdir(parents=True, exist_ok=True)
    mask = glyph(160, (0, 0, 0), coverage=0.86).getchannel("A")
    for scale in (1, 2):
        size = 20 * scale
        image = Image.new("RGBA", (size, size), (0, 0, 0, 0))
        image.putalpha(mask.resize((size, size), Image.Resampling.LANCZOS))
        image.save(destination / f"menu_bar_{scale}x.png", optimize=True)


def save_windows(source: Image.Image) -> None:
    windows_icon = FLUTTER / "windows" / "runner" / "resources" / "app_icon.ico"
    windows_icon.parent.mkdir(parents=True, exist_ok=True)
    source.save(
        windows_icon,
        format="ICO",
        sizes=[(size, size) for size in (16, 24, 32, 48, 64, 128, 256)],
    )


def save_distribution_icons(source: Image.Image) -> None:
    branding = ROOT / "assets" / "branding"
    source.save(
        branding / "usque-app-icon.ico",
        format="ICO",
        sizes=[(size, size) for size in (16, 24, 32, 48, 64, 128, 256)],
    )
    source.save(
        branding / "usque-app-icon.icns",
        format="ICNS",
        sizes=[(size, size) for size in (16, 32, 64, 128, 256, 512, 1024)],
    )


def save_flutter_ui_icon(source: Image.Image, dark: Image.Image) -> None:
    """Raster exports for README previews, fixtures and non-vector consumers."""
    destination = FLUTTER / "assets" / "branding" / "usque-ui-icon.png"
    destination.parent.mkdir(parents=True, exist_ok=True)
    resize(source, 256).save(destination, optimize=True)
    resize(dark, 256).save(destination.with_name("usque-ui-icon-dark.png"), optimize=True)


def main() -> None:
    source = badge(1024, BRAND, BRAND_END, ON_BRAND)
    dark = badge(512, BRAND_DARK, BRAND_DARK_END, ON_BRAND_DARK)
    master = ROOT / "assets" / "branding" / "usque-app-icon.png"
    master.parent.mkdir(parents=True, exist_ok=True)
    source.save(master, optimize=True)
    save_android()
    save_macos(source)
    save_macos_menu_bar()
    save_windows(source)
    save_distribution_icons(source)
    save_flutter_ui_icon(source, dark)


if __name__ == "__main__":
    main()
