"""Generate original 32-bit uncompressed TGA UI icons and compass art for WorldTerrain.

All artwork is procedurally drawn from vector shapes at 4x supersampling and
downsampled with Lanczos filtering to power-of-two RGBA TGA textures compatible
with World of Warcraft: Forever (interface 16001).
"""
import argparse
import math
from pathlib import Path

from PIL import Image, ImageDraw

ROOT = Path(__file__).resolve().parents[1] / "WorldTerrain" / "Media"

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
)


def _canvas(size, scale=4):
    side = size * scale
    return Image.new("RGBA", (side, side), (0, 0, 0, 0)), side, scale


def _finish(image, size):
    return image.resize((size, size), Image.Resampling.LANCZOS)


def _save_tga(image, path):
    path.parent.mkdir(parents=True, exist_ok=True)
    # Write standard uncompressed 32-bit RGBA TGA deterministically.
    image.convert("RGBA").save(path, format="TGA", compression=None)


def _draw_medallion(draw, side, scale, fill, outer_ring, inner_ring):
    pad = 4 * scale
    draw.ellipse((pad, pad, side - pad, side - pad), fill=(10, 12, 16, 225))
    pad2 = 6 * scale
    draw.ellipse((pad2, pad2, side - pad2, side - pad2), fill=outer_ring)
    pad3 = 9 * scale
    draw.ellipse((pad3, pad3, side - pad3, side - pad3), fill=fill)
    pad4 = 11 * scale
    draw.ellipse(
        (pad4, pad4, side - pad4, side - pad4),
        outline=inner_ring,
        width=max(2, int(1.5 * scale)),
    )


def make_compass_ring(size=128):
    img, side, s = _canvas(size)
    draw = ImageDraw.Draw(img)
    cx = cy = side / 2.0

    # Translucent dark slate cartographic dial + brass bevel
    draw.ellipse((4 * s, 4 * s, side - 4 * s, side - 4 * s), fill=(14, 20, 26, 210))
    draw.ellipse((4 * s, 4 * s, side - 4 * s, side - 4 * s), outline=(72, 54, 28, 255), width=3 * s)
    draw.ellipse((7 * s, 7 * s, side - 7 * s, side - 7 * s), outline=(214, 174, 96, 255), width=3 * s)
    draw.ellipse((11 * s, 11 * s, side - 11 * s, side - 11 * s), outline=(120, 92, 48, 220), width=2 * s)
    draw.ellipse((19 * s, 19 * s, side - 19 * s, side - 19 * s), outline=(232, 195, 114, 95), width=max(2, s))

    # 16 compass ticks around the inner dial
    for idx in range(16):
        angle = math.radians(idx * 22.5)
        major = idx % 4 == 0
        mid = idx % 2 == 0 and not major
        r_out = 51 * s
        r_in = (38 if major else (43 if mid else 46)) * s
        width = (3 if major else 2) * s
        color = (242, 206, 124, 245) if major else (178, 146, 88, 175)
        x0, y0 = cx + math.sin(angle) * r_in, cy - math.cos(angle) * r_in
        x1, y1 = cx + math.sin(angle) * r_out, cy - math.cos(angle) * r_out
        draw.line((x0, y0, x1, y1), fill=color, width=width)

    # Subtle 4-point inner star
    for angle_deg in (45, 135, 225, 315):
        a = math.radians(angle_deg)
        tip = (cx + math.sin(a) * 27 * s, cy - math.cos(a) * 27 * s)
        left = (cx + math.sin(a - 0.35) * 9 * s, cy - math.cos(a - 0.35) * 9 * s)
        right = (cx + math.sin(a + 0.35) * 9 * s, cy - math.cos(a + 0.35) * 9 * s)
        draw.polygon([tip, left, (cx, cy), right], fill=(160, 132, 78, 125))

    return _finish(img, size)


def make_compass_needle(size=128):
    img, side, s = _canvas(size)
    draw = ImageDraw.Draw(img)
    cx = cy = side / 2.0

    # North pointer (gold + bright highlight half)
    north_left = [(cx, 16 * s), (cx - 10 * s, cy), (cx, cy - 6 * s)]
    north_right = [(cx, 16 * s), (cx + 10 * s, cy), (cx, cy - 6 * s)]
    draw.polygon(north_left, fill=(252, 220, 126, 255))
    draw.polygon(north_right, fill=(214, 164, 68, 255))

    # South counterweight (muted bronze)
    south_left = [(cx, side - 18 * s), (cx - 8 * s, cy), (cx, cy + 6 * s)]
    south_right = [(cx, side - 18 * s), (cx + 8 * s, cy), (cx, cy + 6 * s)]
    draw.polygon(south_left, fill=(134, 114, 86, 235))
    draw.polygon(south_right, fill=(92, 76, 56, 235))

    # Center brass cap
    draw.ellipse((cx - 8 * s, cy - 8 * s, cx + 8 * s, cy + 8 * s), fill=(36, 26, 16, 255), outline=(245, 206, 118, 255), width=2 * s)
    draw.ellipse((cx - 3 * s, cy - 3 * s, cx + 3 * s, cy + 3 * s), fill=(252, 226, 150, 255))

    return _finish(img, size)


def make_portal_pin(raid=False, size=64):
    img, side, s = _canvas(size)
    draw = ImageDraw.Draw(img)
    if raid:
        _draw_medallion(draw, side, s, (18, 56, 36, 255), (104, 230, 152, 255), (242, 212, 124, 170))
        arch_outer = (52, 208, 122, 255)
        arch_inner = (224, 255, 236, 255)
        crest = (250, 222, 126, 255)
    else:
        _draw_medallion(draw, side, s, (20, 48, 78, 255), (112, 194, 255, 255), (186, 228, 255, 145))
        arch_outer = (84, 180, 255, 255)
        arch_inner = (232, 247, 255, 255)
        crest = (198, 234, 255, 255)

    # Stone portal arch
    draw.pieslice((18 * s, 17 * s, 46 * s, 45 * s), 180, 360, fill=arch_outer)
    draw.rectangle((18 * s, 31 * s, 46 * s, 47 * s), fill=arch_outer)
    # Inner glowing vortex
    draw.pieslice((24 * s, 23 * s, 40 * s, 39 * s), 180, 360, fill=arch_inner)
    draw.rectangle((24 * s, 31 * s, 40 * s, 47 * s), fill=arch_inner)
    # Keystone / raid crown diamond
    if raid:
        draw.polygon([(32 * s, 12 * s), (38 * s, 18 * s), (32 * s, 24 * s), (26 * s, 18 * s)], fill=crest)
    else:
        draw.polygon([(32 * s, 14 * s), (36 * s, 18 * s), (32 * s, 22 * s), (28 * s, 18 * s)], fill=crest)
    return _finish(img, size)


def make_flight_pin(faction="neutral", size=64):
    img, side, s = _canvas(size)
    draw = ImageDraw.Draw(img)
    palettes = {
        "alliance": ((22, 46, 86, 255), (235, 196, 108, 255), (124, 192, 255, 255), (232, 246, 255, 255)),
        "horde": ((84, 24, 24, 255), (235, 196, 108, 255), (255, 126, 122, 255), (255, 232, 224, 255)),
        "neutral": ((62, 48, 26, 255), (235, 196, 108, 255), (242, 214, 140, 255), (255, 248, 224, 255)),
    }
    fill, ring, wing_main, wing_hi = palettes[faction]
    _draw_medallion(draw, side, s, fill, ring, (255, 236, 178, 120))

    # Stylized swept wing emblem (3 layered feathers)
    draw.polygon(
        [(16 * s, 38 * s), (25 * s, 24 * s), (48 * s, 18 * s), (42 * s, 29 * s), (28 * s, 35 * s)],
        fill=wing_hi,
    )
    draw.polygon(
        [(18 * s, 42 * s), (30 * s, 32 * s), (46 * s, 28 * s), (39 * s, 38 * s), (24 * s, 43 * s)],
        fill=wing_main,
    )
    draw.polygon(
        [(22 * s, 46 * s), (33 * s, 39 * s), (42 * s, 38 * s), (34 * s, 46 * s)],
        fill=wing_hi,
    )
    return _finish(img, size)


def make_boat_pin(size=64):
    img, side, s = _canvas(size)
    draw = ImageDraw.Draw(img)
    _draw_medallion(draw, side, s, (24, 50, 68, 255), (156, 212, 244, 255), (218, 242, 255, 120))
    ink = (232, 246, 255, 255)
    # Anchor ring, shaft, crossbar, and curved flukes
    draw.ellipse((27 * s, 14 * s, 37 * s, 24 * s), outline=ink, width=3 * s)
    draw.line((32 * s, 23 * s, 32 * s, 47 * s), fill=ink, width=4 * s)
    draw.line((22 * s, 27 * s, 42 * s, 27 * s), fill=ink, width=3 * s)
    draw.arc((17 * s, 28 * s, 47 * s, 48 * s), 15, 165, fill=ink, width=4 * s)
    # Anchor tips
    draw.polygon([(17 * s, 37 * s), (22 * s, 34 * s), (22 * s, 41 * s)], fill=ink)
    draw.polygon([(47 * s, 37 * s), (42 * s, 34 * s), (42 * s, 41 * s)], fill=ink)
    return _finish(img, size)


def make_zeppelin_pin(size=64):
    img, side, s = _canvas(size)
    draw = ImageDraw.Draw(img)
    _draw_medallion(draw, side, s, (68, 40, 22, 255), (242, 174, 96, 255), (255, 226, 176, 120))
    # Tail fins
    draw.polygon([(14 * s, 22 * s), (24 * s, 26 * s), (22 * s, 32 * s), (14 * s, 34 * s)], fill=(214, 126, 56, 255))
    # Hull
    draw.ellipse((17 * s, 19 * s, 49 * s, 37 * s), fill=(248, 196, 126, 255), outline=(120, 62, 22, 255), width=2 * s)
    draw.line((20 * s, 28 * s, 46 * s, 28 * s), fill=(196, 118, 52, 255), width=2 * s)
    # Gondola + rigging
    draw.line((27 * s, 36 * s, 28 * s, 42 * s), fill=(235, 200, 150, 255), width=2 * s)
    draw.line((39 * s, 36 * s, 38 * s, 42 * s), fill=(235, 200, 150, 255), width=2 * s)
    draw.rounded_rectangle((25 * s, 40 * s, 41 * s, 47 * s), radius=2 * s, fill=(198, 114, 48, 255), outline=(252, 220, 168, 255), width=s)
    return _finish(img, size)


def make_cave_pin(size=64):
    img, side, s = _canvas(size)
    draw = ImageDraw.Draw(img)
    _draw_medallion(draw, side, s, (46, 38, 30, 255), (202, 180, 152, 255), (235, 220, 198, 110))
    # Rocky mound silhouette
    draw.polygon(
        [(15 * s, 45 * s), (22 * s, 25 * s), (31 * s, 20 * s), (41 * s, 24 * s), (49 * s, 45 * s)],
        fill=(158, 138, 114, 255),
    )
    # Highlight ridge
    draw.polygon(
        [(22 * s, 25 * s), (31 * s, 20 * s), (36 * s, 28 * s), (27 * s, 31 * s)],
        fill=(196, 176, 148, 255),
    )
    # Dark cave opening
    draw.pieslice((24 * s, 31 * s, 40 * s, 47 * s), 180, 360, fill=(18, 14, 10, 255))
    draw.rectangle((24 * s, 39 * s, 40 * s, 46 * s), fill=(18, 14, 10, 255))
    return _finish(img, size)


def make_player_arrow(size=64):
    img, side, s = _canvas(size)
    draw = ImageDraw.Draw(img)
    # Outer dark halo for contrast over snow, grass, or dark rock
    outer = [(32 * s, 8 * s), (52 * s, 52 * s), (32 * s, 42 * s), (12 * s, 52 * s)]
    draw.polygon(outer, fill=(24, 18, 10, 240))
    # Bright golden arrow split into two shaded facets
    left = [(32 * s, 13 * s), (32 * s, 38 * s), (18 * s, 46 * s)]
    right = [(32 * s, 13 * s), (46 * s, 46 * s), (32 * s, 38 * s)]
    draw.polygon(left, fill=(255, 224, 112, 255))
    draw.polygon(right, fill=(224, 168, 52, 255))
    return _finish(img, size)


def build_all(output_dir=ROOT):
    output_dir = Path(output_dir)
    generators = {
        "compass_ring.tga": lambda: make_compass_ring(128),
        "compass_needle.tga": lambda: make_compass_needle(128),
        "pin_dungeon.tga": lambda: make_portal_pin(False, 64),
        "pin_raid.tga": lambda: make_portal_pin(True, 64),
        "pin_flight_alliance.tga": lambda: make_flight_pin("alliance", 64),
        "pin_flight_horde.tga": lambda: make_flight_pin("horde", 64),
        "pin_flight_neutral.tga": lambda: make_flight_pin("neutral", 64),
        "pin_boat.tga": lambda: make_boat_pin(64),
        "pin_zeppelin.tga": lambda: make_zeppelin_pin(64),
        "pin_cave.tga": lambda: make_cave_pin(64),
        "player_arrow.tga": lambda: make_player_arrow(64),
    }
    written = []
    for filename in ASSET_NAMES:
        target = output_dir / filename
        _save_tga(generators[filename](), target)
        written.append(target)
    return written


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output", type=Path, default=ROOT, help="Directory for generated .tga UI assets")
    args = parser.parse_args()
    paths = build_all(args.output)
    print(f"Generated {len(paths)} UI assets in {args.output}")
