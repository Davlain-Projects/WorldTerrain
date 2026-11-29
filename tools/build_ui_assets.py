"""Generate original 32-bit uncompressed TGA UI icons, compass art, and parchment backdrop for WorldTerrain.

Processes the project's original hand-painted source artwork in assets/ui/ with
clean alpha masking and Lanczos downsampling to power-of-two RGBA TGA textures
compatible with World of Warcraft: Forever (interface 16001).
"""
import argparse
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw, ImageFilter

REPO_ROOT = Path(__file__).resolve().parents[1]
ROOT = REPO_ROOT / "WorldTerrain" / "Media"
SOURCE_DIR = REPO_ROOT / "assets" / "ui"

ASSET_NAMES = (
    "compass_ring.tga",
    "compass_needle.tga",
    "pin_dungeon.tga",
    "pin_raid.tga",
    "pin_flight_alliance.tga",
    "pin_flight_horde.tga",
    "pin_flight_neutral.tga",
    "pin_boat.tga",
    "pin_zeppelin.tga",
    "pin_cave.tga",
    "player_arrow.tga",
    "panel_parchment.tga",
)


def _save_tga(image, path):
    path.parent.mkdir(parents=True, exist_ok=True)
    image.convert("RGBA").save(path, format="TGA", compression=None)


def _extract_circular_icon(src_img, size=64, pad_ratio=0.05):
    """Auto-crop a circular medallion on black background and apply a crisp anti-aliased alpha mask."""
    rgb = np.asarray(src_img.convert("RGB"), dtype=np.float32)
    lum = rgb.max(axis=2)
    mask = lum > 18.0
    ys, xs = np.where(mask)
    if len(xs) == 0:
        return Image.new("RGBA", (size, size), (0, 0, 0, 0))
    x0, x1 = int(xs.min()), int(xs.max())
    y0, y1 = int(ys.min()), int(ys.max())
    cx = (x0 + x1) * 0.5
    cy = (y0 + y1) * 0.5
    half = max(x1 - x0, y1 - y0) * 0.5
    # Crop tightly into a square around the detected circle center
    crop_r = half * (1.0 + pad_ratio)
    left = max(0, int(round(cx - crop_r)))
    top = max(0, int(round(cy - crop_r)))
    right = min(src_img.width, int(round(cx + crop_r)))
    bottom = min(src_img.height, int(round(cy + crop_r)))
    cropped = src_img.crop((left, top, right, bottom)).convert("RGBA")

    # Build a smooth alpha mask combining radial circle fit + dark background suppression
    arr = np.asarray(cropped, dtype=np.float32)
    h, w = arr.shape[:2]
    yy, xx = np.ogrid[:h, :w]
    ccx, ccy = (w - 1) * 0.5, (h - 1) * 0.5
    dist = np.sqrt((xx - ccx) ** 2 + (yy - ccy) ** 2)
    # The outer bezel sits near radius = min(w, h) * 0.485 / (1 + pad_ratio)
    r_inner = min(w, h) * 0.46 / (1.0 + pad_ratio)
    r_outer = min(w, h) * 0.505 / (1.0 + pad_ratio)

    # Interior is fully opaque; outer transition feathers softly where pixels are pitch black
    px_lum = arr[:, :, :3].max(axis=2)
    bg_alpha = np.clip((px_lum - 10.0) / 28.0, 0.0, 1.0)
    radial = np.clip((r_outer - dist) / max(1.0, (r_outer - r_inner) * 0.45), 0.0, 1.0)
    # Keep full opacity inside the medallion body (including dark shadows inside caves/portals)
    inside = dist <= r_inner * 0.96
    alpha = np.where(inside, 1.0, np.minimum(radial, np.where(dist > r_inner, bg_alpha, 1.0)))
    arr[:, :, 3] = np.clip(alpha * 255.0, 0.0, 255.0)

    masked = Image.fromarray(arr.astype(np.uint8), mode="RGBA")
    return masked.resize((size, size), Image.Resampling.LANCZOS)


def _crop_quadrant(img, col, row):
    w, h = img.size
    hw, hh = w // 2, h // 2
    return img.crop((col * hw, row * hh, (col + 1) * hw, (row + 1) * hh))


def make_compass_needle(size=128):
    scale = 4
    side = size * scale
    img = Image.new("RGBA", (side, side), (0, 0, 0, 0))
    draw = ImageDraw.Draw(img)
    cx = cy = side / 2.0

    # Soft drop shadow behind needle
    shadow = Image.new("RGBA", (side, side), (0, 0, 0, 0))
    sdraw = ImageDraw.Draw(shadow)
    sdraw.polygon(
        [(cx, 20 * scale), (cx + 11 * scale, cy), (cx, side - 22 * scale), (cx - 11 * scale, cy)],
        fill=(0, 0, 0, 165),
    )
    shadow = shadow.filter(ImageFilter.GaussianBlur(radius=3 * scale))
    img.alpha_composite(shadow, (0, 2 * scale))

    # Gilded North pointer (two metallic bevel facets)
    draw.polygon([(cx, 20 * scale), (cx - 10 * scale, cy), (cx, cy - 6 * scale)], fill=(255, 232, 146, 255))
    draw.polygon([(cx, 20 * scale), (cx + 10 * scale, cy), (cx, cy - 6 * scale)], fill=(208, 152, 54, 255))
    # Specular inner ridge
    draw.line((cx, 24 * scale, cx, cy - 6 * scale), fill=(255, 248, 208, 210), width=max(2, scale))

    # Antique bronze South counterweight
    draw.polygon([(cx, side - 22 * scale), (cx - 8 * scale, cy), (cx, cy + 6 * scale)], fill=(138, 114, 82, 245))
    draw.polygon([(cx, side - 22 * scale), (cx + 8 * scale, cy), (cx, cy + 6 * scale)], fill=(86, 68, 48, 245))

    # Embossed center brass rivet
    draw.ellipse(
        (cx - 9 * scale, cy - 9 * scale, cx + 9 * scale, cy + 9 * scale),
        fill=(42, 30, 18, 255),
        outline=(248, 208, 118, 255),
        width=2 * scale,
    )
    draw.ellipse((cx - 4 * scale, cy - 4 * scale, cx + 4 * scale, cy + 4 * scale), fill=(255, 236, 168, 255))
    return img.resize((size, size), Image.Resampling.LANCZOS)


def make_player_arrow(size=64):
    scale = 4
    side = size * scale
    img = Image.new("RGBA", (side, side), (0, 0, 0, 0))
    draw = ImageDraw.Draw(img)

    # Soft dark drop halo for visibility over snow, sand, and forest
    halo = Image.new("RGBA", (side, side), (0, 0, 0, 0))
    hdraw = ImageDraw.Draw(halo)
    hdraw.polygon(
        [(32 * scale, 6 * scale), (54 * scale, 54 * scale), (32 * scale, 43 * scale), (10 * scale, 54 * scale)],
        fill=(14, 10, 6, 235),
    )
    halo = halo.filter(ImageFilter.GaussianBlur(radius=2 * scale))
    img.alpha_composite(halo)

    # Outer antique bronze bevel
    draw.polygon(
        [(32 * scale, 9 * scale), (51 * scale, 51 * scale), (32 * scale, 41 * scale), (13 * scale, 51 * scale)],
        fill=(118, 78, 22, 255),
    )
    # Bright metallic gold faceted body
    draw.polygon([(32 * scale, 13 * scale), (32 * scale, 38 * scale), (17 * scale, 47 * scale)], fill=(255, 232, 132, 255))
    draw.polygon([(32 * scale, 13 * scale), (47 * scale, 47 * scale), (32 * scale, 38 * scale)], fill=(222, 162, 46, 255))
    draw.line((32 * scale, 14 * scale, 32 * scale, 37 * scale), fill=(255, 250, 220, 220), width=max(2, scale))
    return img.resize((size, size), Image.Resampling.LANCZOS)


def make_panel_parchment(src_img, size=256):
    # Center-crop square and downsample to a crisp 256x256 subtle dark parchment texture
    w, h = src_img.size
    side = min(w, h)
    left = (w - side) // 2
    top = (h - side) // 2
    cropped = src_img.crop((left, top, left + side, top + side)).convert("RGBA")
    resized = cropped.resize((size, size), Image.Resampling.LANCZOS)
    arr = np.asarray(resized, dtype=np.float32)
    # Keep slightly translucent dark parchment so map hints subtly beneath the card
    arr[:, :, 3] = 242.0
    return Image.fromarray(arr.astype(np.uint8), mode="RGBA")


def build_all(output_dir=ROOT, source_dir=SOURCE_DIR):
    output_dir = Path(output_dir)
    source_dir = Path(source_dir)

    compass_src = Image.open(source_dir / "compass_rose_classic.jpg")
    portals_src = Image.open(source_dir / "portal_crests_grid.jpg")
    flights_src = Image.open(source_dir / "flight_travel_grid.jpg")
    parchment_src = Image.open(source_dir / "parchment_ui_panel.jpg")

    assets = {
        "compass_ring.tga": _extract_circular_icon(compass_src, size=128, pad_ratio=0.04),
        "compass_needle.tga": make_compass_needle(128),
        "pin_dungeon.tga": _extract_circular_icon(_crop_quadrant(portals_src, 0, 0), size=64, pad_ratio=0.04),
        "pin_raid.tga": _extract_circular_icon(_crop_quadrant(portals_src, 1, 0), size=64, pad_ratio=0.04),
        "pin_cave.tga": _extract_circular_icon(_crop_quadrant(portals_src, 0, 1), size=64, pad_ratio=0.04),
        "pin_boat.tga": _extract_circular_icon(_crop_quadrant(portals_src, 1, 1), size=64, pad_ratio=0.04),
        "pin_flight_alliance.tga": _extract_circular_icon(_crop_quadrant(flights_src, 0, 0), size=64, pad_ratio=0.04),
        "pin_flight_horde.tga": _extract_circular_icon(_crop_quadrant(flights_src, 1, 0), size=64, pad_ratio=0.04),
        "pin_flight_neutral.tga": _extract_circular_icon(_crop_quadrant(flights_src, 0, 1), size=64, pad_ratio=0.04),
        "pin_zeppelin.tga": _extract_circular_icon(_crop_quadrant(flights_src, 1, 1), size=64, pad_ratio=0.04),
        "player_arrow.tga": make_player_arrow(64),
        "panel_parchment.tga": make_panel_parchment(parchment_src, 256),
    }

    written = []
    for filename in ASSET_NAMES:
        target = output_dir / filename
        _save_tga(assets[filename], target)
        written.append(target)
    return written


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output", type=Path, default=ROOT, help="Directory for generated .tga UI assets")
    parser.add_argument("--source", type=Path, default=SOURCE_DIR, help="Directory with painterly source artwork")
    args = parser.parse_args()
    paths = build_all(args.output, args.source)
    print(f"Generated {len(paths)} painterly UI assets in {args.output}")
