#!/usr/bin/env python3
"""Turn the Claude Design layer pack into DietHUD's in-game textures.

Reads the PNG layers from the design zip (docs/DietHUD_layers_v2.zip by
default) and writes 32-bit uncompressed TGAs to DietHUD/Textures/, plus the
generated Lua data file DietHUD/Slices.lua.

Adjustments made on the way:

1. Each bar's fill and sheen are cropped to that bar's own vertical span
   (the design's per-bar inset), so the StatusBar can be inset to the same
   span and 0% and 100% land exactly on the bar's ends. Cropping the image is
   used instead of SetTexCoord because a StatusBar manages its own texture
   coordinates as it fills.
2. Every layer is resampled to a power-of-two size. The game stretches a
   texture to its frame anyway, so the art displays at its designed shape;
   this just avoids depending on non-power-of-two texture support.
3. The 25/50/75% tick marks are removed from the frames: the angled-edge
   slices give the health fill dividers of their own, and the two clashed.
4. The druid mana arc is moved from outside the power arc to inside the
   health arc (radius 598-606 to 549-557 units), by remapping its fill, track
   and sheen radially and redrawing its outline (see "Design adjustments").
5. A cast bar is added in two lanes, built from the mana art the same way:
   just inside the mana arc (used while the mana arc shows) and in the mana
   arc's own place (used otherwise). The target's cast bar uses the second
   lane, mirrored, just inside its health arc.
6. The health, power and mana fills are cut into wedge-shaped slices along
   radial lines, each with a mask whose slanted top edge follows the arc's
   angle there, and a faint divider at each seam, shown only with a target
   (see "Angled fill edge and segment dividers" below and HUD.lua).
   The cast bar is not sliced: it is driven by a timer, which a StatusBar
   cannot split across slices.
7. Two pet arcs (health, then power) are added outside the player's power
   arc, built from the mana art the same way. They are 80% of the player's
   bars' width and 40% of their length, their lowest point level with the
   power arc's (PET_LENGTH, PET_ENDS). Each is drawn on a canvas of its own,
   moved down so the arc sits in its middle, because at their radius the
   bottom corner is below the canvas's bottom. They are sliced like the
   mana arc, with fewer slices.

Needs ImageMagick's `convert`. Run from the repository root:

    python3 tools/import_design.py [path/to/DietHUD_layers_v2.zip]
"""

import math
import shutil
import struct
import subprocess
import sys
import tempfile
import zipfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
DEFAULT_ZIP = ROOT / "docs" / "DietHUD_layers_v2.zip"
OUT_DIR = ROOT / "DietHUD" / "Textures"
SLICE_DATA = ROOT / "DietHUD" / "Slices.lua"

ART_WIDTH, ART_HEIGHT = 256, 768  # design art, 2x the 128 x 384 unit canvas
PX_PER_UNIT = 2
OUT_WIDTH, OUT_HEIGHT = 256, 1024

# Rows cropped from the top and the bottom of each bar's fill and sheen: the
# design's insets (19.01 px health, 6.97 px power) rounded to whole pixels.
# HUD.lua insets the StatusBars by half these (2x art), in UI units.
# The thin bars' (mana, cast) come from their radii; see thin_bar_crop_px.
BAR_CROP_PX = {"health": 19, "power": 7}

SIDES = {"L": "left", "R": "right"}

PIP_SIZE_PX = 64  # the pack's 56 px pips, resampled to a power of two


def layers():
    """Yield (zip member stem, output stem, rows to crop top and bottom,
    adjustment applied to the art first or None)."""
    for suffix, side in SIDES.items():
        for bar in ("health", "power"):
            yield f"{bar}_fill_{suffix}", f"{bar}_fill_{side}", BAR_CROP_PX[bar], None
            yield f"{bar}_track_{suffix}", f"{bar}_track_{side}", 0, None
        yield f"frame_{suffix}", f"frame_{side}", 0, lambda rgba, side=side: remove_ticks(rgba, side)
    # Thin bars on the player side, all built from the pack's mana art: druid
    # mana moved inside the health arc, and the two cast bar lanes.
    # The target's cast bar uses cast_outer's lane, mirrored onto the right.
    for name, (inner, outer, shift) in THIN_BARS.items():
        radii = (inner, outer)
        sides = ("left", "right") if name in THIN_BARS_ON_BOTH_SIDES else ("left",)
        for side in sides:
            finish = mirror if side == "right" else (lambda rgba: rgba)
            for kind in ("fill", "sheen", "track"):
                if name == "mana" and kind == "sheen":
                    continue  # written with its dividers in main()
                crop = thin_bar_crop_px(radii) if kind in ("fill", "sheen") else 0
                yield (
                    f"mana_{kind}_L", f"{name}_{kind}_{side}", crop,
                    lambda rgba, radii=radii, shift=shift, finish=finish:
                        finish(remap_band(rgba, DESIGN_MANA_RADII_PX, radii, shift)),
                )
            yield (
                "mana_frame_L", f"{name}_frame_{side}", 0,
                lambda rgba, radii=radii, shift=shift, finish=finish: finish(draw_outline(*radii, shift)),
            )
    # The pet's bars, player side only, from the mana art too, each on its
    # own canvas (pet_canvas); their sheens are written with their dividers
    # in main(), like the mana arc's.
    for name, radii in PET_BARS.items():
        vshift, crop = pet_canvas(radii)
        for kind in ("fill", "track"):
            yield (
                f"mana_{kind}_L", f"{name}_{kind}_left", crop if kind == "fill" else 0,
                lambda rgba, radii=radii, vshift=vshift:
                    remap_band(rgba, DESIGN_MANA_RADII_PX, radii, ends=PET_ENDS, vshift=vshift),
            )
        yield (
            "mana_frame_L", f"{name}_frame_left", 0,
            lambda rgba, radii=radii, vshift=vshift: draw_outline(*radii, ends=PET_ENDS, vshift=vshift),
        )


def mirror(rgba):
    """Flip art left to right (a left-side layer into a right-side one)."""
    out = bytearray(len(rgba))
    stride = ART_WIDTH * 4
    for row in range(ART_HEIGHT):
        for px in range(ART_WIDTH):
            source = row * stride + px * 4
            target = row * stride + (ART_WIDTH - 1 - px) * 4
            out[target:target + 4] = rgba[source:source + 4]
    return out


def next_power_of_two(value):
    return 1 << max(0, math.ceil(math.log2(value)))


def run_convert(arguments, stdin=None):
    """Run ImageMagick and return raw RGBA bytes (top row first).

    ImageMagick is only used to read and resample. Its TGA writer flags rows
    as bottom-left origin without reordering raw input, which flips images,
    so TGAs are written by write_tga below instead."""
    result = subprocess.run(
        ["convert", *arguments, "-depth", "8", "RGBA:-"],
        input=stdin, check=True, capture_output=True,
    )
    return result.stdout


def write_tga(target, rgba, width, height):
    """32-bit uncompressed TGA, bottom-left origin (the format the first,
    hand-written placeholder textures used, proven in game)."""
    header = struct.pack(
        "<BBBHHBHHHHBB",
        0, 0, 2,  # no ID, no colour map, uncompressed true-colour
        0, 0, 0,  # colour map spec
        0, 0, width, height,
        32, 0x08,  # 8 alpha bits, bottom-left origin
    )
    body = bytearray()
    stride = width * 4
    for row in range(height - 1, -1, -1):
        line = rgba[row * stride:(row + 1) * stride]
        for offset in range(0, stride, 4):
            red, green, blue, alpha = line[offset:offset + 4]
            body += bytes((blue, green, red, alpha))
    Path(target).write_bytes(header + bytes(body))


def resample(rgba, width, height, out_width, out_height):
    return run_convert(
        ["-size", f"{width}x{height}", "-depth", "8", "RGBA:-",
         "-filter", "Lanczos", "-resize", f"{out_width}x{out_height}!"],
        stdin=bytes(rgba),
    )


def convert(source, target, crop_rows, adjust=None):
    rgba = read_rgba(source)
    if adjust:
        rgba = adjust(rgba)
    height = ART_HEIGHT - 2 * crop_rows
    cropped = rgba[crop_rows * ART_WIDTH * 4:(crop_rows + height) * ART_WIDTH * 4]
    write_tga(target, resample(cropped, ART_WIDTH, height, OUT_WIDTH, OUT_HEIGHT), OUT_WIDTH, OUT_HEIGHT)


def convert_pip(source, target):
    rgba = run_convert([
        str(source), "-filter", "Lanczos", "-resize", f"{PIP_SIZE_PX}x{PIP_SIZE_PX}!",
    ])
    write_tga(target, rgba, PIP_SIZE_PX, PIP_SIZE_PX)


def read_rgba(source):
    """Raw RGBA bytes of an image, top row first."""
    return bytearray(run_convert([str(source)]))


def write_rgba_tga(rgba, width, height, target, out_width, out_height):
    if (out_width, out_height) != (width, height):
        rgba = resample(rgba, width, height, out_width, out_height)
    write_tga(target, rgba, out_width, out_height)


# Design adjustments ----------------------------------------------------------------
#
# Geometry in art pixels (2x units): every arc is centred on a point 1289 px
# in from the canvas's outer edge, at mid-height, and every bar ends on the
# same radial line (sin of its angle END_SIN).

CENTRE_PX_FROM_OUTER, CENTRE_PX_Y = 1289.0, 384.0
END_SIN = (384.0 - 19.01) / 1152.0  # health's outer corner: inset 19.01 px at radius 1152
HEALTH_RADII_PX = (1120.0, 1152.0)
TICK_ROWS_PX = (201.5, 384.0, 566.5)  # the frame's 25/50/75% ticks (2 px strokes)
TICK_CLEAR_ROWS = 4  # rows either side of a tick to rebuild
DESIGN_MANA_RADII_PX = (1196.0, 1212.0)
# Thin bars on the player side: (inner radius, outer radius, canvas shift),
# in art pixels. Gaps are the pack's 3 units between bars. A bar this far in
# would cross the canvas's inner edge at its ends, so cast_inner is drawn on
# its own canvas shifted inwards (towards the character); HUD.lua shifts its
# frames by the same amount (half, in units).
THIN_BARS = {
    "mana": (1098.0, 1114.0, 0),  # 549-557 units, inside health
    "cast_outer": (1102.0, 1114.0, 0),  # 551-557: the pack's cast lane, when no mana arc shows
    "cast_inner": (1080.0, 1092.0, 32),  # 540-546: inside the mana arc
}
THIN_BARS_ON_BOTH_SIDES = {"cast_outer"}  # the target's cast bar
# The pet's bars, outside the player's power arc (579-595 units): (inner
# radius, outer radius) in art pixels, each 80% of the player's bars' width
# (12.8 of 16 units), 11 units out from the power arc and the pack's 3 units
# apart. They run PET_LENGTH of the player's bars' length (as a share of the
# angle the bars cover) upwards from a shared bottom end line (PET_ENDS),
# set so their lowest point (pet_power's outer corner) is level with the
# lowest point of the player's bars (the power arc's outer corner). Ending
# them on the bars' own end line put them about 12.5 units lower, crowding
# the text beneath. At this radius the bottom corner is still below the
# canvas, so each is drawn on a canvas of its own moved down (pet_canvas).
# Auras.lua moves the player's aura icons that sit beside them out past
# PET_BARS's outer radius and works out their top end; keep its numbers in
# step with these.
PET_BARS = {
    "pet_health": (1212.0, 1237.6),  # 606-618.8 units
    "pet_power": (1243.6, 1269.2),  # 621.8-634.6 units
}
PET_LENGTH = 0.4
END_ANGLE = math.asin(END_SIN)
POWER_OUTER_RADIUS_PX = 1190.0  # the player's power arc, 595 units
PET_OUTER_RADIUS_PX = max(outer for _, outer in PET_BARS.values())
PET_BOTTOM_ANGLE = -math.asin(POWER_OUTER_RADIUS_PX * END_SIN / PET_OUTER_RADIUS_PX)
PET_ENDS = (PET_BOTTOM_ANGLE, PET_BOTTOM_ANGLE + 2 * END_ANGLE * PET_LENGTH)  # (bottom end, top end): angles, up positive
PET_SLICE_COUNT = 6  # about the player's bars' divider spacing (16 over the full length)
OUTLINE_DARK_WIDTH, OUTLINE_DARK_ALPHA = 5.0, 0.85  # the pack's outline: black under grey
OUTLINE_LIGHT_WIDTH, OUTLINE_LIGHT_GREY = 3.0, 0x6B
OUTLINE_SUPERSAMPLE = 4


def centre_x(side):
    """Circle centre x in art pixels from the canvas's left edge."""
    return CENTRE_PX_FROM_OUTER if side == "left" else ART_WIDTH - CENTRE_PX_FROM_OUTER


def sample(rgba, x, y):
    """Bilinear sample of premultiplied RGBA at (x, y) pixel centres; 0 outside."""
    x -= 0.5
    y -= 0.5
    x0, y0 = math.floor(x), math.floor(y)
    fx, fy = x - x0, y - y0
    total = [0.0, 0.0, 0.0, 0.0]
    for dy, wy in ((0, 1 - fy), (1, fy)):
        for dx, wx in ((0, 1 - fx), (1, fx)):
            px, py = x0 + dx, y0 + dy
            weight = wx * wy
            if weight == 0 or not (0 <= px < ART_WIDTH and 0 <= py < ART_HEIGHT):
                continue
            offset = (py * ART_WIDTH + px) * 4
            alpha = rgba[offset + 3] / 255
            total[0] += rgba[offset] * alpha * weight
            total[1] += rgba[offset + 1] * alpha * weight
            total[2] += rgba[offset + 2] * alpha * weight
            total[3] += alpha * weight
    if total[3] <= 0:
        return (0, 0, 0, 0)
    return (
        round(total[0] / total[3]),
        round(total[1] / total[3]),
        round(total[2] / total[3]),
        round(255 * total[3]),
    )


def remove_ticks(rgba, side):
    """Rebuild the rows around each tick from the same radius a little further
    along the arc, where the frame is only the band's outline."""
    out = bytearray(rgba)
    cx, cy = centre_x(side), CENTRE_PX_Y
    radius_low, radius_high = HEALTH_RADII_PX[0] - 4, HEALTH_RADII_PX[1] + 4
    for tick in TICK_ROWS_PX:
        for py in range(math.floor(tick - TICK_CLEAR_ROWS), math.ceil(tick + TICK_CLEAR_ROWS) + 1):
            for px in range(ART_WIDTH):
                x, y = px + 0.5, py + 0.5
                radius = math.hypot(x - cx, y - cy)
                if not (radius_low <= radius <= radius_high):
                    continue
                # Rotate about the centre so the sample sits 3 tick-widths lower.
                step = 3 * (2 * TICK_CLEAR_ROWS + 1) / radius
                step = step if side == "left" else -step
                angle = math.atan2(y - cy, x - cx) + step
                pixel = sample(rgba, cx + radius * math.cos(angle), cy + radius * math.sin(angle))
                offset = (py * ART_WIDTH + px) * 4
                out[offset:offset + 4] = bytes(pixel)
    return out


def thin_bar_crop_px(radii):  # radii: (inner, outer)
    """Rows above the bar's highest point (its outer corner on the end line),
    cropped from the top and bottom of its fill and sheen."""
    return round(CENTRE_PX_Y - radii[1] * END_SIN)


def pet_canvas(radii):
    """(vshift, crop) in art px for a pet bar's own canvas: moved down by
    vshift so the bar's vertical span sits in its middle, and the rows above
    and below that span, cropped from the top and bottom of its fill and
    sheen. The span runs from the bar's highest corner to its lowest."""
    ys = [CENTRE_PX_Y - radius * math.sin(angle) for radius in radii for angle in PET_ENDS]
    top, bottom = min(ys), max(ys)
    vshift = round((top + bottom) / 2 - CENTRE_PX_Y)
    crop = round(CENTRE_PX_Y - (bottom - top) / 2)
    return vshift, crop


def remap_band(rgba, source_radii, target_radii, shift=0, ends=None, vshift=0):
    """Move (and squeeze or stretch) a band of art radially from source_radii
    to target_radii, keeping each point's angle, so the ends stay on the
    shared end line. The output canvas sits `shift` px inwards of the
    source's, and `vshift` px below it.

    ends: the target's own (bottom, top) end angles (radians, up positive),
    if they are not the shared end line's. Each half of the target then takes
    the source's art at the same distance (in angle) from the source's
    nearer end, so both ends keep the pack's antialiasing; the art in
    between is the same all along the arc."""
    scale = (source_radii[1] - source_radii[0]) / (target_radii[1] - target_radii[0])
    cx, cy = centre_x("left"), CENTRE_PX_Y
    out = bytearray(len(rgba))
    for py in range(ART_HEIGHT):
        for px in range(ART_WIDTH):
            x, y = px + 0.5 + shift, py + 0.5 + vshift
            radius = math.hypot(x - cx, y - cy)
            if not (target_radii[0] - 4 <= radius <= target_radii[1] + 4):
                continue
            source_radius = source_radii[0] + (radius - target_radii[0]) * scale
            if ends is None:
                factor = source_radius / radius
                pixel = sample(rgba, cx + (x - cx) * factor, cy + (y - cy) * factor)
            else:
                angle = math.atan2(cy - y, cx - x)  # 0 at mid-height, up positive
                bottom, top = ends
                if angle - bottom <= top - angle:
                    source_angle = -END_ANGLE + (angle - bottom)
                else:
                    source_angle = END_ANGLE - (top - angle)
                pixel = sample(rgba, cx - source_radius * math.cos(source_angle),
                               cy - source_radius * math.sin(source_angle))
            offset = (py * ART_WIDTH + px) * 4
            out[offset:offset + 4] = bytes(pixel)
    return out


def distance_to_band_outline(x, y, cx, cy, inner, outer, ends=None):
    """Distance from (x, y) to the closed outline of the band between radii
    inner and outer, ending on the end lines at the (bottom, top) angles
    `ends` (radians, up positive; the shared end line if None), left side."""
    radius = math.hypot(x - cx, y - cy)
    angle = math.atan2(cy - y, cx - x)
    bottom, top = ends or (-END_ANGLE, END_ANGLE)
    distances = []
    if bottom <= angle <= top:
        distances += [abs(radius - inner), abs(radius - outer)]
    for end_angle in (top, bottom):
        ux, uy = -math.cos(end_angle), -math.sin(end_angle)  # along the end line, outwards
        ax, ay = cx + inner * ux, cy + inner * uy
        bx, by = cx + outer * ux, cy + outer * uy
        length = outer - inner
        t = max(0.0, min(length, (x - ax) * ux + (y - ay) * uy))
        distances.append(math.hypot(x - (ax + t * ux), y - (ay + t * uy)))
    return min(distances)


def draw_outline(inner, outer, shift=0, ends=None, vshift=0):
    """The pack's outline style (5 px black at 0.85 under 3 px grey) around a
    band on the left side, antialiased by supersampling, on a canvas sitting
    `shift` px inwards of the pack's and `vshift` px below it, ending on the
    end lines `ends` (see distance_to_band_outline)."""
    cx, cy = centre_x("left"), CENTRE_PX_Y
    rgba = bytearray(ART_WIDTH * ART_HEIGHT * 4)
    step = 1.0 / OUTLINE_SUPERSAMPLE
    total = OUTLINE_SUPERSAMPLE * OUTLINE_SUPERSAMPLE
    for py in range(ART_HEIGHT):
        for px in range(ART_WIDTH):
            radius = math.hypot(px + 0.5 + shift - cx, py + 0.5 + vshift - cy)
            if not (inner - 6 <= radius <= outer + 6):
                continue
            dark = light = 0
            for sy in range(OUTLINE_SUPERSAMPLE):
                for sx in range(OUTLINE_SUPERSAMPLE):
                    distance = distance_to_band_outline(
                        px + shift + (sx + 0.5) * step, py + vshift + (sy + 0.5) * step, cx, cy, inner, outer, ends
                    )
                    if distance <= OUTLINE_LIGHT_WIDTH / 2:
                        light += 1
                    elif distance <= OUTLINE_DARK_WIDTH / 2:
                        dark += 1
            light_alpha = light / total
            dark_alpha = dark / total * OUTLINE_DARK_ALPHA
            alpha = light_alpha + dark_alpha
            if alpha <= 0:
                continue
            grey = round(OUTLINE_LIGHT_GREY * light_alpha / alpha)
            offset = (py * ART_WIDTH + px) * 4
            rgba[offset:offset + 4] = bytes((grey, grey, grey, round(255 * min(1.0, alpha))))
    return rgba


# Angled fill edge and segment dividers ---------------------------------------
#
# A StatusBar crops its fill with a horizontal line, but the bars' ends are
# radial. Each fill is cut into SLICE_COUNT wedges along radial lines through
# the circle centre, each its own StatusBar covering just its wedge's rows,
# with a mask pinned to the top of its fill whose slanted edge follows the
# radial line at that slice. A full wedge's top is radial in the art itself,
# so the slices meet along radial seams, with a faint divider at each. The
# slices (and the divided sheen) are only shown with a target; see
# SLICE_OVERLAP_UNITS.
#
# Geometry in UI units, canvas origin top-left, y down, x in from the
# canvas's outer edge (from the design README and the SVG paths).

SLICE_COUNT = 16
CENTRE_X, CENTRE_Y = 644.5, 192.0
CANVAS_WIDTH_UNITS = ART_WIDTH / PX_PER_UNIT
MASK_HEIGHT_UNITS = 64  # taller than any slice, so the mask covers a full one
MASK_SUPERSAMPLE = 4
# Each slice overdraws this much of the slice below its seam, so neither
# texture filtering nor the masks' approximate angle can open a gap of track
# at a seam. That doubled strip reads as a light line, and the dividers shown
# with a target are that line plus DIVIDER_STRENGTH's darkening. Doubled translucent
# layers compound when the HUD fades, so HUD.lua shows the slices only with a
# target, and a plain fill (no seams, no dividers) otherwise.
SLICE_OVERLAP_UNITS = 1.5
# The second, "smooth" slice set, shown with no target: no overlap (so nothing
# is drawn twice and a faded HUD has no bright seams) and no dividers. With no
# overlap to hide it, a full slice's own mask must not trim its top seam, so
# its masks are built "no trim" (see Band.mask_line) and sit this much higher
# than the ideal edge, so the mask's soft edge never dims the seam's pixels.
SMOOTH_MASK_MARGIN_UNITS = 0.75
DIVIDER_WIDTH_UNITS = 1.0
DIVIDER_STRENGTH = 0.12  # how much a divider darkens the fill (and dims the sheen): a hint
DIVIDER_SUPERSAMPLE = 3


class Band:
    """One bar's radial band and vertical span (its fill's crop)."""

    def __init__(self, inner, outer, crop_px, centre_y=CENTRE_Y, slice_count=SLICE_COUNT):
        """centre_y: the circle centre's y on the bar's canvas (lower on a
        canvas moved down); slice_count: how many wedge slices."""
        self.inner, self.outer = inner, outer
        self.centre_y, self.slice_count = centre_y, slice_count
        self.span_top = crop_px / PX_PER_UNIT
        self.span_bottom = (ART_HEIGHT - crop_px) / PX_PER_UNIT
        self.span = self.span_bottom - self.span_top

    def crop_line(self, value):
        """Canvas y of the horizontal crop for a bar value (0-1)."""
        return self.span_bottom - self.span * value

    def high_radius(self, crop_y):
        """The band corner that is highest on a radial line: the outer one
        above the circle's centre line, the inner one below it."""
        return self.outer if crop_y <= self.centre_y else self.inner

    def edge_angle(self, crop_y):
        """Angle (radians, up positive) of the radial edge whose highest point
        across the band sits on the crop line."""
        radius = self.high_radius(crop_y)
        return math.asin(max(-1.0, min(1.0, (self.centre_y - crop_y) / radius)))

    def value_at(self, x_from_outer, y):
        """The bar value (0-1) at which the radial edge reaches this point."""
        angle = math.atan2(self.centre_y - y, CENTRE_X - x_from_outer)
        radius = self.outer if angle >= 0 else self.inner
        return (self.span_bottom - (self.centre_y - radius * math.sin(angle))) / self.span

    def mask_line(self, slice_index, no_trim=False):
        """(x_ref, slope) in x-from-outer units: the slice's mask edge, below
        the crop line at the top of the mask, is depth = (x - x_ref) * slope,
        the radial line at the middle of the slice.

        Below the circle's centre line the middle line is steeper than the
        slice's own top seam, so on a full slice it trims a sliver off the top
        seam's outer end (the dark notches seen in game without the overlap).
        no_trim uses the top seam's line there instead; above the centre line
        the middle line already clears the top seam."""
        reference_crop = self.crop_line((slice_index + 0.5) / self.slice_count)
        if no_trim and reference_crop > self.centre_y:
            reference_crop = self.crop_line((slice_index + 1) / self.slice_count)
        angle = self.edge_angle(reference_crop)
        x_ref = CENTRE_X - self.high_radius(reference_crop) * math.cos(angle)
        return x_ref, math.tan(angle)


# name: (zip member of the left fill and sheen stem, band, sides). Mana's art
# is remapped inside the health arc first (see THIN_BARS), and the pet's bars
# are remapped from it to theirs (see PET_BARS).
SLICED_BARS = {
    "health": ("health", Band(560.0, 576.0, BAR_CROP_PX["health"]), ("left", "right")),
    "power": ("power", Band(579.0, 595.0, BAR_CROP_PX["power"]), ("left", "right")),
    "mana": (
        "mana",
        Band(THIN_BARS["mana"][0] / PX_PER_UNIT, THIN_BARS["mana"][1] / PX_PER_UNIT,
             thin_bar_crop_px(THIN_BARS["mana"][:2])),
        ("left",),
    ),
    **{
        name: (
            "mana",
            Band(radii[0] / PX_PER_UNIT, radii[1] / PX_PER_UNIT, pet_canvas(radii)[1],
                 centre_y=CENTRE_Y - pet_canvas(radii)[0] / PX_PER_UNIT, slice_count=PET_SLICE_COUNT),
            ("left",),
        )
        for name, radii in PET_BARS.items()
    },
}


def x_from_outer(px_centre, side):
    x = px_centre / PX_PER_UNIT
    return x if side == "left" else CANVAS_WIDTH_UNITS - x


def add_dividers(rgba, band, side, dim_alpha=False):
    """Darken the fill (or, for the additive sheen, dim its alpha) in a thin
    line just below each internal seam."""
    out = bytearray(rgba)
    width = DIVIDER_WIDTH_UNITS / band.span
    seams = [index / band.slice_count for index in range(1, band.slice_count)]
    step = 1.0 / DIVIDER_SUPERSAMPLE
    total = DIVIDER_SUPERSAMPLE * DIVIDER_SUPERSAMPLE
    for py in range(ART_HEIGHT):
        for px in range(ART_WIDTH):
            offset = (py * ART_WIDTH + px) * 4
            if rgba[offset + 3] == 0:
                continue
            covered = 0
            for sy in range(DIVIDER_SUPERSAMPLE):
                for sx in range(DIVIDER_SUPERSAMPLE):
                    value = band.value_at(x_from_outer(px + (sx + 0.5) * step, side),
                                          (py + (sy + 0.5) * step) / PX_PER_UNIT)
                    if any(seam - width <= value < seam for seam in seams):
                        covered += 1
            if covered == 0:
                continue
            factor = 1 - DIVIDER_STRENGTH * covered / total
            if dim_alpha:
                out[offset + 3] = round(rgba[offset + 3] * factor)
            else:
                for channel in range(3):
                    out[offset + channel] = round(rgba[offset + channel] * factor)
    return out


def write_mask(band, side, slice_index, target, smooth=False, inverse=False):
    """White below the slanted edge, transparent above.

    inverse: the complement, for the incoming-heal overlay, which starts where
    the health fill's angled edge stops. White above the same slanted edge,
    transparent below, with the crop line across the middle of the mask
    instead of at its top, so the mask covers a slice's rows both above and
    below the edge."""
    width = ART_WIDTH
    height = MASK_HEIGHT_UNITS * PX_PER_UNIT
    x_ref, slope = band.mask_line(slice_index, no_trim=smooth)
    margin = SMOOTH_MASK_MARGIN_UNITS if smooth else 0.0
    crop_depth = MASK_HEIGHT_UNITS / 2 if inverse else 0.0
    rgba = bytearray(width * height * 4)
    step = 1.0 / MASK_SUPERSAMPLE
    total = MASK_SUPERSAMPLE * MASK_SUPERSAMPLE
    for py in range(height):
        for px in range(width):
            covered = 0
            for sy in range(MASK_SUPERSAMPLE):
                for sx in range(MASK_SUPERSAMPLE):
                    x = x_from_outer(px + (sx + 0.5) * step, side)
                    depth = (py + (sy + 0.5) * step) / PX_PER_UNIT - crop_depth
                    if (depth >= (x - x_ref) * slope - margin) != inverse:
                        covered += 1
            level = round(255 * covered / total)
            offset = (py * width + px) * 4
            rgba[offset:offset + 4] = bytes((level, level, level, level))
    write_tga(target, rgba, width, height)


def write_slices(name, band, side, layers, smooth=False):
    """Cut a bar's layers (full canvas, {"fill": rgba}) into wedge slices,
    each slice's box covering all of them; return the placement, which the
    layers share.

    Each slice also takes the pixels just below its lower radial seam
    (SLICE_OVERLAP_UNITS). Those pixels belong to slightly lower values, so
    showing them is still correct.

    Each slice's box is padded with transparent rows to a power-of-two height,
    so the art is used pixel for pixel, never resampled.

    smooth: the no-target set (no overlap, no-trim masks), written with a
    "_smooth" suffix."""
    width, height = ART_WIDTH, ART_HEIGHT
    overlap = 0.0 if smooth else SLICE_OVERLAP_UNITS / band.span
    variant = "_smooth" if smooth else ""
    pixel_values = [
        band.value_at(x_from_outer(px + 0.5, side), (py + 0.5) / PX_PER_UNIT)
        for py in range(height)
        for px in range(width)
    ]
    slices = []
    for index in range(band.slice_count):
        low_value = index / band.slice_count - overlap
        high_value = (index + 1) / band.slice_count if index < band.slice_count - 1 else math.inf
        cut = {}
        rows = []
        for kind, art in layers.items():
            rgba = bytearray(art)
            for pixel, value in enumerate(pixel_values):
                if not (low_value <= value < high_value):
                    rgba[pixel * 4 + 3] = 0
                elif rgba[pixel * 4 + 3] > 0:
                    rows.append(pixel // width)
            cut[kind] = rgba
        top_row, bottom_row = min(rows), max(rows) + 1
        padded_height = next_power_of_two(bottom_row - top_row)
        bottom_row = top_row + padded_height  # transparent rows below, past the art if need be
        art_rows = min(bottom_row, height) - top_row
        number = index + 1
        for kind, rgba in cut.items():
            box = bytearray(width * padded_height * 4)
            box[:art_rows * width * 4] = rgba[top_row * width * 4:(top_row + art_rows) * width * 4]
            write_tga(OUT_DIR / f"{name}_{kind}_{side}{variant}_slice{number:02d}.tga", box, width, padded_height)
        write_mask(band, side, index, OUT_DIR / f"{name}_mask_{side}{variant}_slice{number:02d}.tga", smooth)
        top, bottom = top_row / PX_PER_UNIT, bottom_row / PX_PER_UNIT
        slices.append({
            "top": top,
            "bottom": bottom,
            # The slice's StatusBar range, as bar values (0-1): its crop line
            # reaches the bottom of the box at `low` and the top at `high`.
            "low": (band.span_bottom - bottom) / band.span,
            "high": (band.span_bottom - top) / band.span,
        })
    print(f"wrote {name} {side}{variant} slices and masks")
    return slices


def write_slice_data(slice_sets):
    """slice_sets: {lua table name: {bar name: placement}}. Also writes the
    pet bars' canvases (pet_canvas), for HUD.lua to place them."""
    lines = [
        "-- Generated by tools/import_design.py; do not edit by hand.",
        "-- Fill slices for the angled fill edge and segment dividers (see HUD.lua).",
        "-- Both sides share each bar's placement. top/bottom: canvas units from",
        "-- the canvas top; low/high: the bar values (0-1) at which the slice",
        "-- starts and finishes filling. slices: with a target (overlapping, with",
        "-- dividers); smoothSlices: with none (no overlap, no dividers).",
        "",
        "local _, ns = ...",
        "",
        f"ns.sliceMaskHeight = {MASK_HEIGHT_UNITS}",
    ]
    lines.append("-- Bars on a canvas of their own, moved down by shiftY units, with their")
    lines.append("-- fill and sheen inset by inset units at the top and bottom of it.")
    lines.append("ns.barCanvas = {")
    for name, radii in PET_BARS.items():
        vshift, crop = pet_canvas(radii)
        lines.append(f"\t{name} = {{ shiftY = {vshift / PX_PER_UNIT:.1f}, inset = {crop / PX_PER_UNIT:.1f} }},")
    lines.append("}")
    for table, slices_by_bar in slice_sets.items():
        lines.append(f"ns.{table} = {{")
        for name, slices in slices_by_bar.items():
            lines.append(f"\t{name} = {{")
            for item in slices:
                lines.append(
                    f"\t\t{{ top = {item['top']:.2f}, bottom = {item['bottom']:.2f}, "
                    f"low = {item['low']:.5f}, high = {item['high']:.5f} }},"
                )
            lines.append("\t},")
        lines.append("}")
    SLICE_DATA.write_text("\n".join(lines) + "\n")
    print(f"wrote {SLICE_DATA.relative_to(ROOT)}")


def sliced_bar_art(extract, stem, side_suffix, name):
    """A sliced bar's fill or sheen art (full canvas), before dividers."""
    rgba = read_rgba(extract(f"{stem}_{side_suffix}"))
    if name == "mana":
        rgba = remap_band(rgba, DESIGN_MANA_RADII_PX, THIN_BARS["mana"][:2])
    elif name in PET_BARS:
        rgba = remap_band(rgba, DESIGN_MANA_RADII_PX, PET_BARS[name], ends=PET_ENDS,
                          vshift=pet_canvas(PET_BARS[name])[0])
    return rgba


def main():
    if shutil.which("convert") is None:
        sys.exit("ImageMagick's convert is required")
    zip_path = Path(sys.argv[1]) if len(sys.argv) > 1 else DEFAULT_ZIP
    OUT_DIR.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory() as work, zipfile.ZipFile(zip_path) as archive:
        members = {Path(name).stem: name for name in archive.namelist() if name.endswith(".png")}

        def extract(stem):
            if stem not in members:
                sys.exit(f"{zip_path.name} has no {stem}.png")
            return Path(archive.extract(members[stem], work))

        for member_stem, out_stem, crop_rows, adjust in layers():
            target = OUT_DIR / f"{out_stem}.tga"
            convert(extract(member_stem), target, crop_rows, adjust)
            print(f"wrote {target.relative_to(ROOT)}")
        for kind in ("empty", "fill"):
            target = OUT_DIR / f"pip_{kind}.tga"
            convert_pip(extract(f"pip_{kind}"), target)
            print(f"wrote {target.relative_to(ROOT)}")
        slices_by_bar, smooth_by_bar = {}, {}
        for name, (stem, band, sides) in SLICED_BARS.items():
            for side in sides:
                suffix = "L" if side == "left" else "R"
                fill = sliced_bar_art(extract, f"{stem}_fill", suffix, name)
                sheen = sliced_bar_art(extract, f"{stem}_sheen", suffix, name)
                # One sheen StatusBar, in two versions: plain (no target) and
                # with the dividers dimmed into it (with a target).
                crop = round(band.span_top * PX_PER_UNIT)
                height = ART_HEIGHT - 2 * crop
                for variant, art in (("", sheen), ("_divided", add_dividers(sheen, band, side, dim_alpha=True))):
                    cropped = art[crop * ART_WIDTH * 4:(crop + height) * ART_WIDTH * 4]
                    target = OUT_DIR / f"{name}_sheen_{side}{variant}.tga"
                    write_tga(target, resample(cropped, ART_WIDTH, height, OUT_WIDTH, OUT_HEIGHT), OUT_WIDTH, OUT_HEIGHT)
                    print(f"wrote {target.relative_to(ROOT)}")
                slices = write_slices(name, band, side, {"fill": add_dividers(fill, band, side)})
                slices_by_bar.setdefault(name, slices)  # both sides share placement
                smooth = write_slices(name, band, side, {"fill": fill}, smooth=True)
                smooth_by_bar.setdefault(name, smooth)
                # The angled incoming-heal overlay sits on the player's health arc
                # (HUD.lua explains why the target's cannot have one).
                if name == "health" and side == "left":
                    for index in range(band.slice_count):
                        write_mask(band, side, index,
                                   OUT_DIR / f"{name}_mask_{side}_inverse_slice{index + 1:02d}.tga",
                                   smooth=True, inverse=True)
                    print(f"wrote {name} {side} inverse masks")
        write_slice_data({"slices": slices_by_bar, "smoothSlices": smooth_by_bar})


if __name__ == "__main__":
    main()
