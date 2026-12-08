#!/usr/bin/env python3
"""Draw the Composer icons for the Hue drivers (the motion sensor uses stock ones), and the Navigator
icons of the Hue Sync Box's four UI Buttons.

Composer shows a driver's icon at 16 px (the project tree and the Items
pane) and 32 px (List View), 96 DPI (Fundamentals 19, "Driver Icon
Management"). Both are too small for line art to look like anything, so
every icon is rendered as a lit, shaded object on a 512 px master canvas
(32x the 16 px icon, 16x the 32 px icon) and then downsampled:

  * a height map of the object (plate, remote, buttons, grooves, body)
    drives a directional light from the top-left: bevelled edges get a
    highlight on the lit side and a shadow on the far side, button pillows
    and grooves shade the same way, glossy parts get a specular term and
    dips get ambient occlusion;
  * every surface has a gradient albedo, matte plastic gets a touch of
    grain, and the object casts a soft drop shadow onto the transparent
    background;
  * the geometry is laid out in whole target pixels (plate outline, remote
    outline, groove rows, LED cells) so the strongest edges land on the
    pixel grid after the LANCZOS downsample, and each size gets its own
    unsharp mask and contrast tuning so the 16 px version still reads.

Designs (no logos, text or trademarks; the shapes are the hint):

Hue Light  the Philips Hue dimmer switch from the owner's photo: a white
           portrait wall plate with softly rounded corners and a thin
           bevel; inset in it a tall rounded rocker remote, proud of the
           plate, split by three grooves into four stacked buttons marked
           "I", a large sun, a small sun and "O".
Hue Scene  the same switch lit for a scene: each button glows a different
           colour from within and the glow bleeds out onto the plate.
Hue Bridge the Hue Bridge Pro from above: a flat near-black, slightly
           glossy rounded rectangle with a sheen band, a lighter rim and
           three small status LEDs (white, blue, white) with soft halos
           near the front edge.
Hue Sync Box a wide, low near-black box with one white LED, sitting in a
           soft glow of several hues spilling out behind it: the light it
           makes.

The Navigator button icons (1024, 512, 300, 90 and 70 px, drawn on their own
2048 px canvas; see "Navigator" below):

Hue Sync   a flat TV on a stand. On: its screen shows a picture in the sync
           hues and the same colours spill out behind it. Off (also the
           default): a dark screen, no light.
Brighter   the dimmer switch's large sun, lit warm white, with a soft glow
           and an arrow pointing up under it.
Dimmer     its small sun, dim amber, with an arrow pointing down.
Intensity  four bars rising left to right, lit in the sync hues up to the
           level (subtle one bar ... intense four); unlit bars are dark glass
           with a light rim. The default has every bar unlit.

Run from the repo root with no arguments:

    python3 tools/make_icons.py

Writes:
    src/hue_bridge/www/images/devices_sm/hue_bridge_pro_16.png
    src/hue_bridge/www/images/devices_lg/hue_bridge_pro_32.png
    src/hue_light/www/images/devices_sm/hue_light_16.png
    src/hue_light/www/images/devices_lg/hue_light_32.png
    src/hue_scene/www/images/devices_sm/hue_scene_16.png
    src/hue_scene/www/images/devices_lg/hue_scene_32.png
    src/hue_syncbox/www/images/devices_sm/hue_syncbox_16.png
    src/hue_syncbox/www/images/devices_lg/hue_syncbox_32.png
    src/hue_syncbox/www/icons/<name>_<size>.png, size 1024, 512, 300, 90 and 70, for
        the names sync, sync_on, sync_off, brighter, dimmer, intensity,
        intensity_subtle, intensity_moderate, intensity_high and
        intensity_intense (the files the box driver's driver.xml names)

    python3 tools/make_icons.py --inspect DIR

also writes the 512 px masters (icons_v2_master_<name>.png), a sheet
(icons_v2_sheet.png) showing each Composer icon at 1x, 4x and 8x on white and
on Composer's #f0f0f0, and a sheet of the button icons at their sizes on a
Navigator-like dark wallpaper, black, white and #f0f0f0
(icons_buttons_sheet.png), for eyeballing.

The eight Composer icons and the nine button designs are drawn at the same
time, one process each (up to JOBS, environment; default nproc, JOBS=1 one
after the other; issue #456).

Pillow (12.x) plus the standard library. Deterministic: the grain comes from
a seeded generator, and the PNGs carry no timestamps.

On the GPU (#627, docs/gpu-checks-design.md): when torch imports and the
shared card has room (gpu_toolkit.gpu.acquire() from ~/projects/gpu-toolkit,
the toolkit's venv being the Python that has torch), the pixel work runs in
torch on the GPU in this one process instead: every Pillow operation the
masters are made of (chops, composites, LUTs, the Gaussian blur's three box
passes, the button icons' LANCZOS downsample and unsharp mask) is redone in
integer arithmetic exactly as Pillow's C code does it, so the icons come out
pixel for pixel the same; Pillow still draws the shapes and finishes the
Composer icons. Without torch, or with the card busy, nothing changes: the
Pillow path above.

    python3 tools/make_icons.py [--device auto|cpu|cuda]

auto (the default) takes the GPU when it can, cpu is the Pillow path, cuda
insists on the GPU.

    python3 tools/make_icons.py --diff [--device ...] [--threshold 0.999] [--max-mean 1.0]

draws every icon into a temporary folder and compares each with the committed
PNG (through gpu_toolkit.imgdiff when it imports, else the same SSIM in
numpy), premultiplied so the colour under a fully transparent pixel does not
count: one line per file, exit 1 when one is under the SSIM threshold, over
the mean difference or a different size. Nothing in src/ is written.

    python3 tools/make_icons.py --bench [--repeat 3]

times the whole set in torch on the GPU and once on the Pillow path (every
core), under flock ~/projects/gpu-toolkit/.bench.lock (check uptime and
nvidia-smi first: a busy machine skews both), compares the two paths' icons
and prints the verdict.

The GPU is taken only through gpu_toolkit.gpu.acquire(), which queues for a
host-wide turn; the turn is given back (gpu.release(), after freeing torch's
cache) as soon as the drawing is done, before any PNG is written.
"""

import colorsys
import concurrent.futures
import contextlib
import functools
import importlib
import math
import multiprocessing
import os
import random
import re
import struct
import sys
import tempfile
import time

try:
    from PIL import Image, ImageChops, ImageDraw, ImageEnhance, ImageFilter
except ImportError:  # importable without Pillow (the unit tests of the parts that need none); main() says so
    Image = ImageChops = ImageDraw = ImageEnhance = ImageFilter = None

MASTER = 512
# The side of the canvas the helpers below draw on: MASTER for the Composer
# icons; the Navigator button icons set it to BUTTON_MASTER while they draw
# (button_canvas), in their own process.
CANVAS = MASTER
DPI = (96, 96)

REPO_ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))


def out_path(driver, name, size, root=REPO_ROOT):
    sub = "devices_sm" if size == 16 else "devices_lg"
    return os.path.join(root, "src", driver, "www", "images", sub, "%s_%d.png" % (name, size))


# --------------------------------------------------------------------------
# The pixel operations, on Pillow or in torch (#627).
#
# The drawing code below never touches pixels itself: it calls OPS, which is
# PIL_OPS (the Pillow calls the icons were always drawn with) or a TorchOps
# (the same operations in torch, on the GPU). A value is a Pillow image or a
# uint8 tensor, [H, W] for a mask ("L") and [H, W, 4] for colour ("RGBA").
# Shapes are drawn by Pillow in both cases and taken over with OPS.adopt().
# --------------------------------------------------------------------------


class PilOps:
    """Pillow, as make_icons.py has always drawn: each method is the call the drawing code made before #627."""

    name = "pil"

    def adopt(self, img):
        return img

    def image(self, img):
        return img

    def new(self, value=0):
        return Image.new("L", (CANVAS, CANVAS), value)

    def solid(self, colour):
        return Image.new("RGBA", (CANVAS, CANVAS), colour)

    def point(self, img, lut):
        return img.point(lut)

    def add(self, a, b, offset=0):
        return ImageChops.add(a, b, 1.0, offset)

    def subtract(self, a, b, offset=0):
        return ImageChops.subtract(a, b, 1.0, offset)

    def multiply(self, a, b):
        return ImageChops.multiply(a, b)

    def lighter(self, a, b):
        return ImageChops.lighter(a, b)

    def offset(self, img, dx, dy):
        return ImageChops.offset(img, dx, dy)

    def alpha(self, img):
        return img.getchannel("A")

    def putalpha(self, img, mask):
        img.putalpha(mask)
        return img

    def composite(self, a, b, mask):
        return Image.composite(a, b, mask)

    def over(self, dst, src):
        return Image.alpha_composite(dst, src)

    def gaussian_blur(self, img, radius):
        return img.filter(ImageFilter.GaussianBlur(radius))

    def premultiplied_blur(self, img, radius):
        return img.convert("RGBa").filter(ImageFilter.GaussianBlur(radius)).convert("RGBA")

    def gradient(self, xs, ys):
        """L: xs[x] + ys[y] - 256, clipped (lin_grad)."""
        # Each axis repeated across the canvas byte for byte (what a NEAREST
        # resize of a one-pixel strip does; Pillow 12.1 fails that resize).
        gx = Image.frombytes("L", (CANVAS, CANVAS), bytes(xs) * CANVAS)
        gy = Image.frombytes("L", (CANVAS, CANVAS), bytes(v for v in ys for _ in range(CANVAS)))
        return ImageChops.add(gx, gy, 1.0, -256)

    def radial(self, cx, cy, r, ri):
        """L: 255 within ri of (cx, cy) falling to 0 at r (smoothstep), in master pixels."""
        data = []
        for y in range(MASTER):
            dy = y + 0.5 - cy
            for x in range(MASTER):
                d = math.hypot(x + 0.5 - cx, dy)
                if d <= ri:
                    data.append(255)
                elif d >= r:
                    data.append(0)
                else:
                    t = (d - ri) / (r - ri)
                    data.append(int(255 * (1 - t * t * (3 - 2 * t))))
        m = Image.new("L", (MASTER, MASTER))
        m.putdata(data)
        return m

    def finish_button(self, master, size):
        return finish_button(master, size)

    def release(self):
        pass


PIL_OPS = PilOps()
OPS = PIL_OPS


def _f32(x):
    """x rounded to a C float (IEEE single), as Pillow's C code holds it."""
    return struct.unpack("f", struct.pack("f", x))[0]


def box_radius(radius, passes=3):
    """The box radius Pillow's GaussianBlur(radius) blurs with, three box passes a direction
    (_gaussian_blur_radius in libImaging/BoxBlur.c, Gwosdek et al.), in single precision as there."""
    radius = _f32(radius)
    sigma2 = _f32(_f32(radius * radius) / passes)
    length = _f32(math.sqrt(12.0 * sigma2 + 1.0))
    whole = _f32(math.floor((length - 1.0) / 2.0))
    part = _f32(_f32(2 * whole + 1) * _f32(_f32(whole * _f32(whole + 1)) - _f32(3 * sigma2)))
    part = _f32(part / _f32(6 * _f32(sigma2 - _f32(_f32(whole + 1) * _f32(whole + 1)))))
    return _f32(whole + part)


def box_weights(radius):
    """(whole radius, weight of each whole tap, weight of each of the two outer taps) of one box pass,
    in Pillow's 24-bit fixed point (ImagingHorizontalBoxBlur)."""
    whole = int(radius)
    ww = int(_f32(16777216.0 / _f32(_f32(radius * 2) + 1)))
    return whole, ww, ((1 << 24) - (whole * 2 + 1) * ww) // 2


def _lanczos(x):
    """Pillow's LANCZOS filter (libImaging/Resample.c): a sinc windowed by a sinc three times wider."""

    def sinc(v):
        if v == 0.0:
            return 1.0
        v = v * math.pi
        return math.sin(v) / v

    if -3.0 <= x < 3.0:
        return sinc(x) * sinc(x / 3)
    return 0.0


RESAMPLE_BITS = 22  # Resample.c's PRECISION_BITS for 8-bit images


@functools.cache
def lanczos_taps(in_size, out_size):
    """(taps, [first input index], [[weight] * taps]) per output pixel of a LANCZOS resize from in_size
    to out_size, the weights in Pillow's fixed point (precompute_coeffs, normalize_coeffs_8bpc)."""
    scale = filterscale = in_size / out_size
    if filterscale < 1.0:
        filterscale = 1.0
    support = 3.0 * filterscale
    taps = int(math.ceil(support)) * 2 + 1
    firsts, weights = [], []
    for xx in range(out_size):
        center = (xx + 0.5) * scale
        ss = 1.0 / filterscale
        xmin = max(0, int(center - support + 0.5))
        xmax = min(in_size, int(center + support + 0.5)) - xmin
        k = [_lanczos((x + xmin - center + 0.5) * ss) for x in range(xmax)]
        total = sum_in_order(k)
        if total != 0.0:
            k = [w / total for w in k]
        fixed = [int(-0.5 + w * (1 << RESAMPLE_BITS)) if w < 0 else int(0.5 + w * (1 << RESAMPLE_BITS)) for w in k]
        firsts.append(xmin)
        weights.append(tuple(fixed) + (0,) * (taps - len(fixed)))
    return taps, tuple(firsts), tuple(weights)


def sum_in_order(values):
    """The sum as a C loop adds it, left to right in doubles (sum() compensates since Python 3.12)."""
    total = 0.0
    for v in values:
        total += v
    return total


class TorchOps:
    """PilOps in torch, bit for bit: the integer arithmetic of Pillow's C code (libImaging Chops.c, Paste.c,
    AlphaComposite.c, BoxBlur.c, Resample.c, UnsharpMask.c, Convert.c), run on `device` (cuda, or cpu for the
    tests). A uint8 tensor stands for an image: [H, W] for "L", [H, W, 4] for "RGBA"."""

    name = "torch"

    def __init__(self, torch, device):
        self.torch = torch
        self.device = device
        self.u8 = torch.uint8
        self._taps = {}
        self._tables = {}

    # -- moving images in and out --------------------------------------------------

    def adopt(self, img):
        """A Pillow L or RGBA image as a tensor on the device."""
        bands = len(img.getbands())
        shape = (img.height, img.width) if bands == 1 else (img.height, img.width, bands)
        data = self.torch.frombuffer(bytearray(img.tobytes()), dtype=self.u8).view(shape)
        return data.to(self.device, copy=True)

    def image(self, x):
        """The tensor as a Pillow image."""
        h, w = x.shape[:2]
        mode = "L" if x.dim() == 2 else "RGBA"
        return Image.frombytes(mode, (w, h), x.contiguous().cpu().numpy().tobytes())

    def release(self):
        """No idle VRAM: give the cache back once the set is drawn."""
        if self.device == "cuda":
            self.torch.cuda.empty_cache()

    # -- the operations ------------------------------------------------------------

    def new(self, value=0):
        return self.torch.full((CANVAS, CANVAS), value, dtype=self.u8, device=self.device)

    def _table(self, values):
        """values as a uint8 tensor on the device, made once (a copy to the GPU waits for its queue)."""
        key = tuple(values)
        if key not in self._tables:
            self._tables[key] = self.torch.tensor(key, dtype=self.u8, device=self.device)
        return self._tables[key]

    def solid(self, colour):
        return self._table(colour).expand(CANVAS, CANVAS, len(colour))

    def point(self, img, lut):
        return self._table(lut)[img.int()]

    def add(self, a, b, offset=0):
        return (a.int() + b.int() + offset).clamp_(0, 255).to(self.u8)

    def subtract(self, a, b, offset=0):
        return (a.int() - b.int() + offset).clamp_(0, 255).to(self.u8)

    def multiply(self, a, b):
        return (a.int() * b.int() // 255).to(self.u8)

    def lighter(self, a, b):
        return self.torch.maximum(a, b)

    def offset(self, img, dx, dy):
        """ImageChops.offset: the image moved by (dx, dy), wrapping round."""
        return self.torch.roll(img, shifts=(dy, dx), dims=(0, 1))

    def alpha(self, img):
        return img[..., 3]

    def putalpha(self, img, mask):
        return self.torch.cat((img[..., :3], mask.unsqueeze(-1)), -1)

    def composite(self, a, b, mask):
        """Image.composite(a, b, mask): b with a pasted through mask, every band (Paste.c BLEND, DIV255)."""
        m = mask.int().unsqueeze(-1)
        v = b.int() * (255 - m) + a.int() * m + 128
        return (((v >> 8) + v) >> 8).to(self.u8)

    def over(self, dst, src):
        """Image.alpha_composite(dst, src) (AlphaComposite.c: 7 extra bits, divisions by 255 rounded)."""
        d, s = dst.int(), src.int()
        sa, da = s[..., 3:], d[..., 3:]
        outa255 = sa * 255 + da * (255 - sa)
        coef1 = sa * (255 * 255 * 128) // outa255.clamp(min=1)
        coef2 = 255 * 128 - coef1
        t = s[..., :3] * coef1 + d[..., :3] * coef2 + (0x80 << 7)
        rgb = (((t >> 8) + t) >> 8) >> 7
        a = outa255 + 0x80
        a = ((a >> 8) + a) >> 8
        return self.torch.where(sa == 0, d, self.torch.cat((rgb, a), -1)).to(self.u8)

    def _premultiply(self, img):
        """convert("RGBa") (Convert.c rgbA2rgba)."""
        x = img.int()
        a = x[..., 3:]
        v = x[..., :3] * a + 128
        return self.torch.cat(((((v >> 8) + v) >> 8), a), -1).to(self.u8)

    def _unpremultiply(self, img):
        """convert("RGBA") of an RGBa image (Convert.c rgba2rgbA: 255 * c / a, truncated)."""
        x = img.int()
        a = x[..., 3:]
        rgb = (255 * x[..., :3] // a.clamp(min=1)).clamp_(0, 255)
        rgb = self.torch.where((a == 0) | (a == 255), x[..., :3], rgb)
        return self.torch.cat((rgb, a), -1).to(self.u8)

    def _box_pass(self, lines, radius):
        """One box pass along the last axis (ImagingLineBoxBlur): the edge pixels extend, each output is
        the whole taps at ww and the two outer ones at fw, in 24-bit fixed point, rounded."""
        torch = self.torch
        whole, ww, fw = box_weights(radius)
        n = lines.shape[-1]
        span = 2 * whole + 2
        index = torch.arange(-whole - 1, n + whole + 1, device=lines.device).clamp_(0, n - 1)
        p = lines.index_select(-1, index).long()
        sums = torch.nn.functional.pad(torch.cumsum(p, -1), (1, 0))
        acc = sums[..., span : span + n] - sums[..., 1 : 1 + n]
        far = p[..., :n] + p[..., span : span + n]
        return ((acc * ww + far * fw + (1 << 23)) >> 24).to(self.u8)

    def gaussian_blur(self, img, radius):
        """GaussianBlur(radius): three box passes across, then three down (BoxBlur.c), each rounded to 8 bits."""
        r = box_radius(radius)
        if r == 0.0:
            return img
        colour = img.dim() == 3
        lines = img.permute(2, 0, 1) if colour else img
        for _ in range(3):
            lines = self._box_pass(lines, r)
        lines = lines.transpose(-1, -2)
        for _ in range(3):
            lines = self._box_pass(lines, r)
        lines = lines.transpose(-1, -2)
        return (lines.permute(1, 2, 0) if colour else lines).contiguous()

    def premultiplied_blur(self, img, radius):
        return self._unpremultiply(self.gaussian_blur(self._premultiply(img), radius))

    def gradient(self, xs, ys):
        torch = self.torch
        gx = torch.tensor(xs, dtype=torch.int32, device=self.device)
        gy = torch.tensor(ys, dtype=torch.int32, device=self.device)
        return (gx.unsqueeze(0) + gy.unsqueeze(1) - 256).clamp_(0, 255).to(self.u8)

    def radial(self, cx, cy, r, ri):
        """PilOps.radial in float64, the same operations in the same order. The distance is the square root
        of an exact sum (pixel centres and centres are short binary fractions), which is what math.hypot
        returns; the division is by a tensor, since torch divides by a Python number with its reciprocal."""
        torch = self.torch
        f64 = torch.float64
        centres = torch.arange(MASTER, dtype=f64, device=self.device) + 0.5
        dx = (centres - cx).unsqueeze(0)
        dy = (centres - cy).unsqueeze(1)
        d = torch.sqrt(dx * dx + dy * dy)
        t = (d - ri) / torch.tensor(r - ri, dtype=f64, device=self.device)
        v = (255 * (1 - t * t * (3 - 2 * t))).trunc()
        return torch.where(d <= ri, 255.0, torch.where(d >= r, 0.0, v)).to(self.u8)

    def _resample_pass(self, lines, out_size):
        """LANCZOS along the last axis (ImagingResampleHorizontal_8bpc): fixed-point taps, rounded, clipped."""
        torch = self.torch
        in_size = lines.shape[-1]
        key = (in_size, out_size)
        if key not in self._taps:
            taps, firsts, weights = lanczos_taps(in_size, out_size)
            first = torch.tensor(firsts, device=lines.device)
            self._taps[key] = taps, first, torch.tensor(weights, dtype=torch.int32, device=lines.device)
        taps, first, k = self._taps[key]
        acc = torch.full(
            lines.shape[:-1] + (out_size,), 1 << (RESAMPLE_BITS - 1), dtype=torch.int32, device=lines.device
        )
        for j in range(taps):
            column = lines.index_select(-1, (first + j).clamp_(max=in_size - 1)).int()
            acc += column * k[:, j]
        return (acc >> RESAMPLE_BITS).clamp_(0, 255).to(self.u8)

    def resize(self, img, size):
        """img.resize((size, size), LANCZOS) of an RGBA image: premultiplied, across then down. Pillow
        runs the vertical pass first only when that makes the smaller intermediate, never for a square."""
        lines = self._premultiply(img).permute(2, 0, 1)
        lines = self._resample_pass(lines, size)
        lines = self._resample_pass(lines.transpose(-1, -2), size).transpose(-1, -2)
        return self._unpremultiply(lines.permute(1, 2, 0).contiguous())

    def _unsharp(self, img, radius, percent):
        """UnsharpMask(radius, percent, 0) of an RGBa image, every band (UnsharpMask.c)."""
        x = img.int()
        diff = x - self.gaussian_blur(img, radius).int()
        scaled = diff * percent
        scaled = self.torch.where(scaled < 0, -((-scaled) // 100), scaled // 100)  # C's division truncates
        return (x + scaled).clamp_(0, 255).to(self.u8)

    def finish_button(self, master, size):
        out = self.resize(master, size)
        if size <= BUTTON_SHARPEN_UPTO:
            out = self._unpremultiply(self._unsharp(self._premultiply(out), *BUTTON_SHARPEN))
        return self.image(out)


# --------------------------------------------------------------------------
# Low-level helpers. Everything is drawn on a CANVAS x CANVAS canvas (MASTER
# for the Composer icons); S is the number of master pixels per target pixel
# (per design unit for the button icons), and all geometry arguments are in
# target pixels so the same drawing code serves both sizes.
# --------------------------------------------------------------------------


def nearest(img, size):
    """img scaled to size, nearest neighbour. Pillow 12.1.1 (Ubuntu 26.04) fails every NEAREST
    resize ("returned NULL without setting an exception"); an affine transform with NEAREST
    samples the same pixel centres."""
    w, h = size
    return img.transform(
        size, Image.Transform.AFFINE, (img.width / w, 0, 0, 0, img.height / h, 0), resample=Image.Resampling.NEAREST
    )


def _clamp(v):
    return 0 if v < 0 else 255 if v > 255 else int(v)


def _box(S, x0, y0, x1, y1):
    """Target-pixel box (x1/y1 exclusive) as an inclusive master box."""
    return (round(x0 * S), round(y0 * S), round(x1 * S) - 1, round(y1 * S) - 1)


def blank(value=0):
    """An L canvas of one value."""
    return OPS.new(value)


def rrect(S, box, radius, value=255):
    """L mask of a rounded rectangle; box/radius in target pixels."""
    m = Image.new("L", (CANVAS, CANVAS), 0)
    ImageDraw.Draw(m).rounded_rectangle(_box(S, *box), radius=radius * S, fill=value)
    return OPS.adopt(m)


def rect(S, box, value=255):
    m = Image.new("L", (CANVAS, CANVAS), 0)
    ImageDraw.Draw(m).rectangle(_box(S, *box), fill=value)
    return OPS.adopt(m)


def blur(img, r_px, S):
    if r_px <= 0:
        return img
    return OPS.gaussian_blur(img, r_px * S)


def shift(img, dx_px, dy_px, S):
    return OPS.offset(img, round(dx_px * S), round(dy_px * S))


def solid(colour):
    return OPS.solid(colour)


def scaled(mask, factor):
    """The mask times factor, clipped."""
    return OPS.point(mask, [_clamp(v * factor) for v in range(256)])


def layer(mask, colour, alpha=1.0):
    """RGBA layer of one colour whose alpha is the mask times alpha."""
    out = solid(colour[:3] + (0,))
    if alpha != 1.0:
        mask = scaled(mask, alpha)
    return OPS.putalpha(out, mask)


def over(dst, src):
    return OPS.over(dst, src)


def lin_grad(S, p0, p1):
    """L gradient, 0 at target point p0 rising to 255 at p1, clipped."""
    x0, y0 = p0[0] * S, p0[1] * S
    dx, dy = (p1[0] - p0[0]) * S, (p1[1] - p0[1]) * S
    n = dx * dx + dy * dy
    kx, ky = dx / n, dy / n
    # Each axis is stored offset by 128 so a negative share survives the
    # 8-bit image; the gradient removes both offsets and clips the sum to 0..255.
    xs = [_clamp(128 + 255 * kx * (x - x0)) for x in range(CANVAS)]
    ys = [_clamp(128 + 255 * ky * (y - y0)) for y in range(CANVAS)]
    return OPS.gradient(xs, ys)


def radial(S, centre, r_px, inner=0.0):
    """L: 255 at the centre falling to 0 at radius r (smoothstep)."""
    return OPS.radial(centre[0] * S, centre[1] * S, r_px * S, inner * S)


def grad_fill(mask, c0, c1, S, p0, p1):
    """RGBA: colour c0 at p0 shading to c1 at p1, cut out by mask."""
    g = lin_grad(S, p0, p1)
    col = OPS.composite(solid(c1 + (255,)), solid(c0 + (255,)), g)
    return OPS.putalpha(col, mask)


def modulate(img, signed, gain_hi, gain_lo, mask=None):
    """Lighten where signed > 128 and darken where < 128 (RGB only)."""
    hi = OPS.point(signed, [_clamp((v - 128) * gain_hi) for v in range(256)])
    lo = OPS.point(signed, [_clamp((128 - v) * gain_lo) for v in range(256)])
    if mask is not None:
        hi = OPS.multiply(hi, mask)
        lo = OPS.multiply(lo, mask)
    a = OPS.alpha(img)
    white = OPS.putalpha(solid((255, 255, 255, 0)), a)
    black = OPS.putalpha(solid((0, 0, 0, 0)), a)
    out = OPS.composite(white, img, hi)
    return OPS.composite(black, out, lo)


def light_map(H, S, d_px):
    """Directional derivative of the height map along the light (top-left
    to bottom-right), centred on 128: >128 faces the light."""
    d = max(1, round(d_px * S))
    return OPS.subtract(OPS.offset(H, -d, -d), OPS.offset(H, d, d), 128)


def shade(img, H, S, d_px=0.2, gain_hi=1.6, gain_lo=1.6, mask=None):
    return modulate(img, light_map(H, S, d_px), gain_hi, gain_lo, mask)


def specular(img, H, S, d_px, strength, gloss_mask, power=3, soften=0.0):
    L = light_map(H, S, d_px)
    lut = [_clamp(255 * strength * max(0.0, (v - 128) / 127.0) ** power) for v in range(256)]
    spec = OPS.multiply(OPS.point(L, lut), gloss_mask)
    spec = blur(spec, soften, S)
    white = OPS.putalpha(solid((255, 255, 255, 0)), OPS.alpha(img))
    return OPS.composite(white, img, spec)


def occlusion(img, H, S, r_px, gain, mask=None):
    """Darken dips: where the blurred height is above the local height."""
    ao = OPS.subtract(blur(H, r_px, S), H, 128)
    return modulate(img, ao, 0.0, gain, mask)


@functools.cache
def noise_bytes(seed):
    """MASTER x MASTER bytes from a generator seeded with seed (drawn once a seed and process)."""
    rng = random.Random(seed)
    return bytes(rng.getrandbits(8) for _ in range(MASTER * MASTER))


def grain(img, S, amount, seed, mask=None):
    """Matte-plastic grain, seeded so the output never changes."""
    noise = OPS.adopt(Image.frombytes("L", (MASTER, MASTER), noise_bytes(seed)))
    noise = blur(noise, 0.03, S)
    return modulate(img, noise, amount, amount, mask)


def drop_shadow(mask, S, dx, dy, r, alpha, colour=(0, 0, 0)):
    sh = blur(shift(mask, dx, dy, S), r, S)
    return layer(sh, colour + (0,), alpha)


def stroke(S, box, radius, width_px, c0, c1, alpha, p0, p1):
    """A gradient-coloured outline, c0 at p0 to c1 at p1, drawn just inside
    the rounded box (width in target pixels)."""
    outer = rrect(S, box, radius)
    inner = rrect(
        S, (box[0] + width_px, box[1] + width_px, box[2] - width_px, box[3] - width_px), max(radius - width_px, 0.1)
    )
    ring = OPS.subtract(outer, inner)
    col = grad_fill(ring, c0, c1, S, p0, p1)
    if alpha != 1.0:
        col = OPS.putalpha(col, scaled(ring, alpha))
    return col


def add_height(H, mask, amount, r_px, S):
    """Add (or subtract) a blurred mask to the height map."""
    m = blur(mask, r_px, S) if r_px else mask
    if amount >= 0:
        return OPS.add(H, OPS.point(m, [_clamp(v * amount / 255.0) for v in range(256)]))
    return OPS.subtract(H, OPS.point(m, [_clamp(v * -amount / 255.0) for v in range(256)]))


def hsv(h, s, v):
    r, g, b = colorsys.hsv_to_rgb(h % 1.0, s, v)
    return (int(r * 255 + 0.5), int(g * 255 + 0.5), int(b * 255 + 0.5))


# --------------------------------------------------------------------------
# Finishing: master -> target size.
# --------------------------------------------------------------------------


def finish(master, size, sharpen, contrast, gamma):
    out = master.resize((size, size), Image.Resampling.LANCZOS)
    if sharpen:
        radius, percent = sharpen
        # Sharpen premultiplied so transparent neighbours (black, alpha 0)
        # cannot ring dark fringes into the edge pixels.
        out = out.convert("RGBa").filter(ImageFilter.UnsharpMask(radius, percent, 0)).convert("RGBA")
    if contrast != 1.0:
        out = ImageEnhance.Contrast(out).enhance(contrast)
    if gamma != 1.0:
        lut = [_clamp(255 * (v / 255.0) ** gamma + 0.5) for v in range(256)]
        r, g, b, a = out.split()
        out = Image.merge("RGBA", (r.point(lut), g.point(lut), b.point(lut), a))
    return out


# --------------------------------------------------------------------------
# The dimmer switch (Hue Light, and Hue Scene with the colour flair).
# --------------------------------------------------------------------------

# Albedo. The plate is white in the photo; on Composer's white and light-grey
# backgrounds it needs a visible rim and a drop shadow to read, so the plate
# sits a touch below white and the remote a touch above it.
PLATE_TL, PLATE_BR = (251, 251, 248), (229, 229, 225)
REMOTE_TL, REMOTE_BR = (255, 255, 253), (240, 240, 237)
GROOVE = (172, 172, 168)
GLYPH = (108, 108, 112)
# The rims are the rounded edges themselves: lit on the top-left, in shadow
# on the bottom-right. The dark side plus the drop shadow give the white
# plate its silhouette on Composer's white and light-grey backgrounds.
REMOTE_RIM_TL, REMOTE_RIM_BR = (214, 214, 218), (140, 140, 144)

# Scene: the four buttons glow in a hue sweep (top to bottom).
SCENE_HUES = [0.07, 0.30, 0.55, 0.80]  # amber, green, azure, violet


def dimmer_geometry(size):
    """Whole-pixel layout per size. Button rows are (y0, y1) exclusive."""
    if size == 32:
        return dict(
            plate=(5, 1, 26, 30),
            plate_r=2.0,
            remote=(11, 5, 20, 26),
            remote_r=1.4,
            grooves=[10, 15, 20],
            buttons=[(5, 10), (11, 15), (16, 20), (21, 26)],
            cx=15.5,
            shadow=(0.9, 1.2, 1.1, 0.45),
            remote_shadow=(0.45, 0.7, 0.55, 0.42),
            rim=1.0,
            rim_tl=(200, 200, 204),
            rim_br=(98, 98, 102),
            remote_rim=0.5,
            remote_rim_alpha=0.8,
            groove_alpha=0.8,
            glyphs=True,
        )
    return dict(
        plate=(3, 0, 13, 15),
        plate_r=1.5,
        remote=(5, 2, 11, 13),
        remote_r=1.0,
        grooves=[4, 7, 10],
        buttons=[(2, 4), (5, 7), (8, 10), (11, 13)],
        cx=8.0,
        shadow=(0.8, 1.0, 0.9, 0.5),
        remote_shadow=(0.4, 0.6, 0.45, 0.45),
        rim=1.0,
        rim_tl=(178, 178, 182),
        rim_br=(96, 96, 100),
        remote_rim=0.4,
        remote_rim_alpha=0.6,
        groove_alpha=1.0,
        glyphs=False,
    )


def draw_glyphs(S, g):
    """L mask of the I, big sun, small sun and O marks, one per button."""
    glyph = Image.new("L", (MASTER, MASTER), 0)
    d = ImageDraw.Draw(glyph)
    cx = g["cx"]
    rows = g["buttons"]

    # "I": a 1 px bar, three pixels tall, in the top button.
    y0, y1 = rows[0]
    cy = (y0 + y1) / 2.0
    d.rounded_rectangle(_box(S, cx - 0.5, cy - 1.5, cx + 0.5, cy + 1.5), radius=0.2 * S, fill=255)

    def sun(cy, disc_r, ray_in, ray_out, ray_w, rays=8):
        d.ellipse(_box(S, cx - disc_r, cy - disc_r, cx + disc_r, cy + disc_r), fill=255)
        for i in range(rays):
            a = 2 * math.pi * i / rays
            d.line(
                [
                    ((cx + math.cos(a) * ray_in) * S, (cy + math.sin(a) * ray_in) * S),
                    ((cx + math.cos(a) * ray_out) * S, (cy + math.sin(a) * ray_out) * S),
                ],
                fill=255,
                width=max(1, round(ray_w * S)),
            )

    y0, y1 = rows[1]
    sun((y0 + y1) / 2.0, disc_r=0.62, ray_in=1.0, ray_out=1.75, ray_w=0.42)
    y0, y1 = rows[2]
    sun((y0 + y1) / 2.0, disc_r=0.46, ray_in=0.8, ray_out=1.35, ray_w=0.36)

    # "O": a ring in the bottom button.
    y0, y1 = rows[3]
    cy = (y0 + y1) / 2.0
    r = 1.45
    d.ellipse(_box(S, cx - r, cy - r, cx + r, cy + r), outline=255, width=max(1, round(0.6 * S)))
    return OPS.adopt(glyph)


def render_dimmer(size, scene):
    S = MASTER // size
    g = dimmer_geometry(size)
    px0, py0, px1, py1 = g["plate"]
    rx0, ry0, rx1, ry1 = g["remote"]
    far = (px1 + 2, py1 + 2)  # the gradient's dark end
    near = (px0 - 2, py0 - 2)  # the lit end

    plate_m = rrect(S, g["plate"], g["plate_r"])
    remote_m = rrect(S, g["remote"], g["remote_r"])
    groove_m = blank()
    for gy in g["grooves"]:
        groove_m = OPS.lighter(groove_m, rect(S, (rx0 + 0.35, gy, rx1 - 0.35, gy + 1)))
    groove_m = OPS.multiply(groove_m, remote_m)
    button_m = OPS.subtract(remote_m, groove_m)

    # ---- height map ----
    H = blank()
    H = add_height(H, plate_m, 140, 0.6, S)  # plate with a soft bevel
    H = add_height(H, remote_m, 60, 0.3, S)  # remote proud of the plate
    for y0, y1 in g["buttons"]:  # gentle pillow per button
        bm = OPS.multiply(rrect(S, (rx0, y0, rx1, y1), 0.8), remote_m)
        H = add_height(H, bm, 14, 1.2, S)
    H = add_height(H, groove_m, -34, 0.18, S)  # grooves cut in

    # ---- albedo ----
    img = solid((0, 0, 0, 0))
    sdx, sdy, sr, sa = g["shadow"]
    img = over(img, drop_shadow(plate_m, S, sdx, sdy, sr, sa))
    img = over(img, drop_shadow(plate_m, S, 0.15, 0.25, 0.25, 0.35))
    img = over(img, grad_fill(plate_m, PLATE_TL, PLATE_BR, S, near, far))
    img = grain(img, S, 0.09, seed=11, mask=plate_m)

    if scene:
        img = over(img, scene_glow(S, g, plate_m, remote_m))

    # Remote shadow and contact occlusion onto the plate.
    rdx, rdy, rr, ra = g["remote_shadow"]
    under = OPS.subtract(plate_m, remote_m)
    sh = drop_shadow(remote_m, S, rdx, rdy, rr, ra)
    sh = OPS.putalpha(sh, OPS.multiply(OPS.alpha(sh), under))
    img = over(img, sh)
    ao = drop_shadow(remote_m, S, 0, 0, 0.3, 0.3)
    ao = OPS.putalpha(ao, OPS.multiply(OPS.alpha(ao), under))
    img = over(img, ao)

    # Remote body, grooves and glyphs.
    img = over(img, grad_fill(remote_m, REMOTE_TL, REMOTE_BR, S, near, far))
    img = grain(img, S, 0.05, seed=23, mask=remote_m)
    img = over(img, layer(groove_m, GROOVE + (0,), g["groove_alpha"]))
    if scene:
        img = over(img, scene_buttons(S, g, button_m))
    if g["glyphs"]:
        glyph = draw_glyphs(S, g)
        colour = (60, 60, 64) if scene else GLYPH
        img = over(img, layer(glyph, colour + (0,), 0.55 if scene else 0.9))
        H = add_height(H, glyph, -6, 0.05, S)

    # ---- lighting ----
    obj = plate_m
    img = shade(img, H, S, d_px=0.22, gain_hi=1.4, gain_lo=1.5, mask=obj)
    img = occlusion(img, H, S, r_px=0.6, gain=1.1, mask=obj)
    img = specular(img, H, S, d_px=0.3, strength=0.9, gloss_mask=remote_m, power=2.5, soften=0.08)
    # A soft broad highlight across the top of the remote: glossy plastic
    # reflecting the room.
    hot = OPS.multiply(radial(S, ((rx0 + rx1) / 2.0 - 1.0, ry0 + 1.5), 5.0), remote_m)
    img = over(img, layer(hot, (255, 255, 255, 0), 0.22))

    # ---- outlines ----
    img = over(
        img,
        stroke(
            S,
            g["remote"],
            g["remote_r"],
            g["remote_rim"],
            REMOTE_RIM_TL,
            REMOTE_RIM_BR,
            g["remote_rim_alpha"],
            near,
            far,
        ),
    )
    img = over(img, stroke(S, g["plate"], g["plate_r"], g["rim"], g["rim_tl"], g["rim_br"], 0.95, near, far))
    return img


def scene_glow(S, g, plate_m, remote_m):
    """Coloured light bleeding from behind the remote onto the plate: a
    vertical hue sweep matching the button colours, strongest next to the
    remote and fading across the plate."""
    rx0, ry0, rx1, ry1 = g["remote"]
    rows = g["buttons"]
    # Colour field: hue follows the button centres top to bottom.
    centres = [(y0 + y1) / 2.0 for y0, y1 in rows]
    data = []
    for y in range(MASTER):
        ty = y / float(S)
        if ty <= centres[0]:
            h = SCENE_HUES[0]
        elif ty >= centres[-1]:
            h = SCENE_HUES[-1]
        else:
            for i in range(len(centres) - 1):
                if centres[i] <= ty <= centres[i + 1]:
                    t = (ty - centres[i]) / (centres[i + 1] - centres[i])
                    h = SCENE_HUES[i] + (SCENE_HUES[i + 1] - SCENE_HUES[i]) * t
                    break
        data.append(hsv(h, 0.86, 1.0))
    col = Image.new("RGB", (1, MASTER))
    col.putdata(data)
    col = OPS.adopt(nearest(col, (MASTER, MASTER)).convert("RGBA"))
    # Falloff: the remote silhouette grown and blurred, minus the remote.
    halo = blur(rrect(S, (rx0 - 0.6, ry0 - 0.6, rx1 + 0.6, ry1 + 0.6), g["remote_r"] + 0.6), 1.3, S)
    halo = OPS.lighter(halo, blur(rrect(S, (rx0 - 0.3, ry0 - 0.3, rx1 + 0.3, ry1 + 0.3), g["remote_r"] + 0.3), 0.5, S))
    halo = OPS.multiply(halo, OPS.subtract(plate_m, remote_m))
    halo = scaled(halo, 0.95)
    return OPS.putalpha(col, halo)


def scene_buttons(S, g, button_m):
    """Each button lit from within: saturated at the rim, a hot, whiter
    core towards the centre, like a backlit key."""
    rx0, _ry0, rx1, _ry1 = g["remote"]
    out = solid((0, 0, 0, 0))
    for (y0, y1), h in zip(g["buttons"], SCENE_HUES, strict=False):
        bm = OPS.multiply(rrect(S, (rx0, y0, rx1, y1), 0.6), button_m)
        base = layer(bm, hsv(h, 0.68, 1.0) + (0,), 0.92)
        core = radial(S, ((rx0 + rx1) / 2.0, (y0 + y1) / 2.0), max((rx1 - rx0) * 0.55, 1.2))
        core = OPS.multiply(core, bm)
        base = over(base, layer(core, hsv(h, 0.30, 1.0) + (0,), 0.85))
        fade = OPS.multiply(lin_grad(S, (0, y0), (0, y1)), bm)
        base = over(base, layer(fade, (40, 0, 60, 0), 0.22))
        out = over(out, base)
    # Bloom: the lit buttons spill a little light over the grooves and the
    # remote's edge, so they read as emitters rather than paint.
    bloom = OPS.premultiplied_blur(out, 0.45 * S)
    bloom = OPS.putalpha(bloom, scaled(OPS.alpha(bloom), 0.55))
    return over(bloom, out)


# --------------------------------------------------------------------------
# The Hue Bridge Pro.
# --------------------------------------------------------------------------

BRIDGE_TL, BRIDGE_BR = (72, 72, 78), (20, 20, 23)
BRIDGE_RIM_TL, BRIDGE_RIM_BR = (168, 168, 174), (84, 84, 90)
LED_WHITE = (240, 246, 255)
LED_BLUE = (96, 176, 255)


def bridge_geometry(size):
    if size == 32:
        return dict(
            body=(3, 5, 29, 26),
            r=3.0,
            leds=[((11, 22, 13, 24), LED_WHITE), ((15, 22, 17, 24), LED_BLUE), ((19, 22, 21, 24), LED_WHITE)],
            halo=1.9,
            rim=1.0,
            shadow=(0.9, 1.3, 1.3, 0.5),
        )
    return dict(
        body=(1, 3, 15, 14),
        r=1.8,
        leds=[((5, 11, 6, 12), LED_WHITE), ((7, 11, 8, 12), LED_BLUE), ((9, 11, 10, 12), LED_WHITE)],
        halo=1.2,
        rim=1.0,
        shadow=(0.7, 1.0, 0.9, 0.55),
    )


def render_bridge(size):
    S = MASTER // size
    g = bridge_geometry(size)
    bx0, by0, bx1, by1 = g["body"]
    near, far = (bx0 - 2, by0 - 2), (bx1 + 2, by1 + 2)
    body_m = rrect(S, g["body"], g["r"])

    # Height map: a flat slab with a rounded edge and the faintest dome so
    # the top catches the light unevenly.
    H = blank()
    H = add_height(H, body_m, 170, 0.5, S)
    H = add_height(H, body_m, 16, 3.0, S)

    img = solid((0, 0, 0, 0))
    sdx, sdy, sr, sa = g["shadow"]
    img = over(img, drop_shadow(body_m, S, sdx, sdy, sr, sa))
    img = over(img, drop_shadow(body_m, S, 0.2, 0.3, 0.3, 0.4))
    img = over(img, grad_fill(body_m, BRIDGE_TL, BRIDGE_BR, S, near, far))
    img = grain(img, S, 0.06, seed=37, mask=body_m)

    # Glossy top: a broad environment reflection in the upper-left and a
    # sharper diagonal sheen band across the upper third.
    env = OPS.multiply(radial(S, (bx0 + 2, by0 + 1), (bx1 - bx0) * 0.8), body_m)
    img = over(img, layer(env, (255, 255, 255, 0), 0.16))
    band = Image.new("L", (MASTER, MASTER), 0)
    h = by1 - by0
    ImageDraw.Draw(band).polygon(
        [
            ((bx0 - 1) * S, (by0 + h * 0.22) * S),
            ((bx1 + 1) * S, (by0 + h * 0.05) * S),
            ((bx1 + 1) * S, (by0 + h * 0.30) * S),
            ((bx0 - 1) * S, (by0 + h * 0.50) * S),
        ],
        fill=255,
    )
    band = OPS.multiply(blur(OPS.adopt(band), 0.9, S), body_m)
    img = over(img, layer(band, (255, 255, 255, 0), 0.20))

    # Lighting: bevel highlight on the lit edges, shadow on the far ones.
    img = shade(img, H, S, d_px=0.25, gain_hi=1.3, gain_lo=1.2, mask=body_m)
    img = specular(img, H, S, d_px=0.3, strength=0.75, gloss_mask=body_m, power=2.0, soften=0.1)
    # Rim: lighter all round so the near-black slab has a silhouette on
    # white, brightest where the light hits.
    img = over(img, stroke(S, g["body"], g["r"], g["rim"], BRIDGE_RIM_TL, BRIDGE_RIM_BR, 0.9, near, far))

    # Status LEDs: halo, then the pixel-aligned core.
    for box, colour in g["leds"]:
        cx, cy = (box[0] + box[2]) / 2.0, (box[1] + box[3]) / 2.0
        halo = OPS.multiply(radial(S, (cx, cy), g["halo"]), body_m)
        img = over(img, layer(halo, colour + (0,), 0.55))
    for box, colour in g["leds"]:
        core = rrect(S, box, (box[2] - box[0]) * 0.45)
        img = over(img, layer(core, colour + (0,), 1.0))
        glint = rrect(S, (box[0] + 0.15, box[1] + 0.1, box[2] - 0.45, box[3] - 0.55), 0.3)
        img = over(img, layer(glint, (255, 255, 255, 0), 0.6))
    return img


# --------------------------------------------------------------------------
# Hue Sync Box: a wide, low black box with one front LED, sitting in the
# coloured light it makes: a soft glow of several hues spills out behind it.
# --------------------------------------------------------------------------

SYNC_GLOW = [(0.95, (255, 64, 160)), (0.62, (64, 120, 255)), (0.38, (40, 220, 200)), (0.10, (255, 170, 40))]


def syncbox_geometry(size):
    if size == 32:
        return dict(
            body=(4, 12, 28, 22),
            r=2.0,
            led=(15, 19, 17, 20),
            glow_y=12.5,
            glow_r=7.5,
            rim=1.0,
            shadow=(0.6, 1.0, 1.0, 0.5),
        )
    return dict(
        body=(1, 6, 15, 12),
        r=1.2,
        led=(7, 10, 9, 11),
        glow_y=6.5,
        glow_r=4.2,
        rim=1.0,
        shadow=(0.5, 0.8, 0.7, 0.55),
    )


def render_syncbox(size):
    S = MASTER // size
    g = syncbox_geometry(size)
    bx0, by0, bx1, by1 = g["body"]
    near, far = (bx0 - 2, by0 - 2), (bx1 + 2, by1 + 2)
    body_m = rrect(S, g["body"], g["r"])

    H = blank()
    H = add_height(H, body_m, 170, 0.5, S)
    H = add_height(H, body_m, 16, 2.0, S)

    img = solid((0, 0, 0, 0))
    # The light it makes: a glow per hue, spread along the box's top edge.
    width = bx1 - bx0
    for frac, colour in SYNC_GLOW:
        cx = bx0 + width * frac
        glow = radial(S, (cx, g["glow_y"]), g["glow_r"])
        img = over(img, layer(glow, colour + (0,), 0.85))
    sdx, sdy, sr, sa = g["shadow"]
    img = over(img, drop_shadow(body_m, S, sdx, sdy, sr, sa))
    img = over(img, grad_fill(body_m, BRIDGE_TL, BRIDGE_BR, S, near, far))
    img = grain(img, S, 0.06, seed=41, mask=body_m)
    env = OPS.multiply(radial(S, (bx0 + 2, by0 + 1), width * 0.7), body_m)
    img = over(img, layer(env, (255, 255, 255, 0), 0.14))
    img = shade(img, H, S, d_px=0.25, gain_hi=1.3, gain_lo=1.2, mask=body_m)
    img = specular(img, H, S, d_px=0.3, strength=0.7, gloss_mask=body_m, power=2.0, soften=0.1)
    img = over(img, stroke(S, g["body"], g["r"], g["rim"], BRIDGE_RIM_TL, BRIDGE_RIM_BR, 0.9, near, far))
    box = g["led"]
    core = rrect(S, box, (box[2] - box[0]) * 0.3)
    img = over(img, layer(core, LED_WHITE + (0,), 1.0))
    return img


# --------------------------------------------------------------------------
# Navigator: the Hue Sync Box's four UI Buttons (#568).
#
# A UI Button's pictures are shown by Navigators (touch screens, the app) in
# a room's menus: a default and one set per icon state, each at 300, 90 and
# 70 px, the sizes for a driver that is not a Media Service Proxy (UIB
# 104_ui_button_proxy_capabilities/_1-UIBUTTONCAPABILITIES.md), and at 512
# and 1024 px, which the app takes on high-resolution screens (Snap One's
# SDK, github.com/snap-one/docs-driverworks: icon_templates/OS3/README.md,
# "Icon Sizing Requirements", 70 to 1024 for every driver with display_icons,
# Experience Buttons included; sample_drivers/uibutton_remote_icons/
# driver.xml declares the five). driver.xml's navigator_display_option names
# the files, www/icons/<name>_<size>.png, and driver.lua picks the state
# with ICON_CHANGED (UIB 106_ui_button_protocol_notifications/
# _1-ICONCHANGED.md). Each design is
# drawn once on a BUTTON_MASTER canvas in design units (0..100 across) and
# downsampled to every size. As Snap One's icon guidance for OS 3 asks
# (SDK icon_templates/OS3/README.md), the art is centred across and sits a
# little high, its soft shadow below; and it must read on a Navigator's dark
# wallpaper as on a light one: lit objects, light rims, no edge that is only
# near-black.
# --------------------------------------------------------------------------

BUTTON_MASTER = 2048
BUTTON_SIZES = (1024, 512, 300, 90, 70)
UNITS = 100.0


def button_path(name, size, root=REPO_ROOT):
    """www/icons/<name>_<size>.png of the box driver, as its driver.xml names them."""
    return os.path.join(root, "src", "hue_syncbox", "www", "icons", "%s_%d.png" % (name, size))


@contextlib.contextmanager
def button_canvas():
    """The helpers draw on a BUTTON_MASTER canvas inside the block; yields S (master pixels per unit)."""
    global CANVAS
    saved = CANVAS
    CANVAS = BUTTON_MASTER
    try:
        yield BUTTON_MASTER / UNITS
    finally:
        CANVAS = saved


def glow(S, centre, r, inner=0.0):
    """L: 255 at the centre falling to 0 at radius r (smoothstep), as radial(), but scaled from Pillow's
    256 px radial gradient instead of computed pixel by pixel, which a 2048 px canvas would make slow.
    That gradient's value is sqrt(2) times the distance from its centre (181 at its edges' middles,
    255 from there to its corners): scaled so its edges' middles lie at radius r."""
    size = max(2, round(2 * r * S))
    g = Image.radial_gradient("L").resize((size, size), Image.Resampling.BILINEAR)
    m = Image.new("L", (CANVAS, CANVAS), 255)
    m.paste(g, (round(centre[0] * S - size / 2.0), round(centre[1] * S - size / 2.0)))
    lut = []
    for v in range(256):
        d = v / (128 * math.sqrt(2)) * r
        if d <= inner:
            lut.append(255)
        elif d >= r:
            lut.append(0)
        else:
            t = (d - inner) / (r - inner)
            lut.append(int(255 * (1 - t * t * (3 - 2 * t))))
    return OPS.adopt(m.point(lut))


def hue_field(stops):
    """RGBA canvas whose colour sweeps across (left to right) through stops [(x in units, colour)]."""
    row = []
    for x in range(CANVAS):
        u = (x + 0.5) * UNITS / CANVAS
        if u <= stops[0][0]:
            row.append(stops[0][1])
            continue
        if u >= stops[-1][0]:
            row.append(stops[-1][1])
            continue
        for (u0, c0), (u1, c1) in zip(stops, stops[1:], strict=False):
            if u0 <= u <= u1:
                t = (u - u0) / (u1 - u0)
                row.append(tuple(int(a + (b - a) * t + 0.5) for a, b in zip(c0, c1, strict=True)))
                break
    strip = Image.new("RGB", (CANVAS, 1))
    strip.putdata(row)
    return OPS.adopt(nearest(strip, (CANVAS, CANVAS)).convert("RGBA"))


def capsule(draw, S, p0, p1, width, fill=255):
    """A line with round ends, in units."""
    draw.line([(p0[0] * S, p0[1] * S), (p1[0] * S, p1[1] * S)], fill=fill, width=max(1, round(width * S)))
    r = width / 2.0
    for x, y in (p0, p1):
        draw.ellipse(((x - r) * S, (y - r) * S, (x + r) * S, (y + r) * S), fill=fill)


def chevron(S, cx, cy, half_w, half_h, width, up):
    """L mask of a chevron (an arrow head of two round-ended strokes), pointing up or down."""
    m = Image.new("L", (CANVAS, CANVAS), 0)
    d = ImageDraw.Draw(m)
    tip = (cx, cy - half_h) if up else (cx, cy + half_h)
    foot = cy + half_h if up else cy - half_h
    ends = [(cx - half_w, foot), (cx + half_w, foot)]
    for end in ends:
        capsule(d, S, end, tip, width)
    return OPS.adopt(m)


# From this size up the icons are saved as 256-colour PNGs (with alpha),
# quantized and dithered by libimagequant: the glows' smooth gradients make
# full-colour PNGs large (3.5 MB for the 50 files, the box driver's package
# being 0.16 MB without them), and at these sizes the dithered palette is not
# told apart from the original on a Navigator's backgrounds. libimagequant
# runs on its own thread pool, and its result in a forked worker differs from
# the main process's (both repeat exactly), and a fork after it has run can
# hang: so the workers return full colour, and quantize_buttons() runs in the
# main process once the pool is closed, the same bytes whatever JOBS is. A
# Pillow without libimagequant keeps them full colour: larger, still correct.
QUANTIZE_FROM = 300


def can_quantize():
    try:
        from PIL import features

        return bool(features.check_feature("libimagequant"))
    except Exception:  # an older Pillow: no feature check
        return False


# A light unsharp mask, premultiplied (as finish()), so the sizes up to 90 px
# keep their edges after a 23x to 29x reduction: (radius, percent).
BUTTON_SHARPEN = (0.7, 55)
BUTTON_SHARPEN_UPTO = 90


def finish_button(master, size):
    out = master.resize((size, size), Image.Resampling.LANCZOS)
    if size <= BUTTON_SHARPEN_UPTO:
        out = out.convert("RGBa").filter(ImageFilter.UnsharpMask(*BUTTON_SHARPEN, 0)).convert("RGBA")
    return out


def quantize_buttons(buttons):
    """[(names, icons)] with the icons of QUANTIZE_FROM px and up as 256-colour images; in the main
    process only (see QUANTIZE_FROM)."""
    if not can_quantize():
        return buttons
    out = []
    for names, icons in buttons:
        done = []
        for size, icon in zip(BUTTON_SIZES, icons, strict=True):
            if size >= QUANTIZE_FROM:
                icon = icon.quantize(
                    colors=256, method=Image.Quantize.LIBIMAGEQUANT, dither=Image.Dither.FLOYDSTEINBERG
                )
            done.append(icon)
        out.append((names, done))
    return out


# The light the box makes, as on its Composer icon: the same four hues.
SYNC_MAGENTA, SYNC_BLUE, SYNC_TEAL, SYNC_AMBER = (255, 64, 160), (64, 120, 255), (40, 220, 200), (255, 170, 40)

# Hue Sync: a flat TV on a stand. Graphite lighter than the bridge's, with a
# light rim, so it keeps its outline on a dark wallpaper.
TV_BODY, TV_R = (12, 17, 88, 64), 3.6
TV_SCREEN, TV_SCREEN_R = (15.2, 20.2, 84.8, 60.8), 1.4
TV_NECK, TV_FOOT, TV_FOOT_R = (45.5, 63, 54.5, 72), (32, 71, 68, 76), 2.4
TV_TL, TV_BR = (104, 106, 116), (38, 39, 45)
TV_RIM_TL, TV_RIM_BR = (214, 216, 224), (112, 114, 124)


def render_tv(on):
    """Hue Sync's two states. On: the screen shows a picture in the sync hues and the same colours
    spill out behind the TV (the light the box makes). Off: a dark screen and no light."""
    with button_canvas() as S:
        body_m = rrect(S, TV_BODY, TV_R)
        screen_m = rrect(S, TV_SCREEN, TV_SCREEN_R)
        neck_m = rect(S, TV_NECK)
        foot_m = rrect(S, TV_FOOT, TV_FOOT_R)
        stand_m = OPS.lighter(neck_m, foot_m)
        sil = OPS.lighter(body_m, stand_m)
        near, far = (10, 15), (90, 78)

        img = solid((0, 0, 0, 0))
        if on:
            # The light behind it: the TV's outline grown and blurred, in a
            # sweep of the sync hues from left to right.
            halo = blur(rrect(S, (TV_BODY[0] - 3, TV_BODY[1] - 3, TV_BODY[2] + 3, TV_BODY[3] + 2), TV_R + 3), 4.2, S)
            halo = OPS.lighter(
                halo, blur(rrect(S, (TV_BODY[0] - 1, TV_BODY[1] - 1, TV_BODY[2] + 1, TV_BODY[3]), TV_R + 1), 1.6, S)
            )
            field = hue_field([(14, SYNC_MAGENTA), (38, SYNC_BLUE), (62, SYNC_TEAL), (86, SYNC_AMBER)])
            field = OPS.putalpha(field, scaled(halo, 0.95))
            img = over(img, field)

        H = blank()
        H = add_height(H, body_m, 150, 0.9, S)
        H = add_height(H, stand_m, 120, 0.7, S)
        H = add_height(H, screen_m, -40, 0.35, S)  # the screen sits in the bezel

        img = over(img, drop_shadow(sil, S, 0.5, 2.2, 2.2, 0.42))
        img = over(img, grad_fill(stand_m, TV_TL, TV_BR, S, near, far))
        img = over(img, grad_fill(body_m, TV_TL, TV_BR, S, near, far))

        # The screen.
        if on:
            pic = over(solid((24, 18, 52, 255)), layer(glow(S, (27, 30), 26), SYNC_MAGENTA + (0,), 0.95))
            pic = over(pic, layer(glow(S, (50, 24), 22), SYNC_BLUE + (0,), 0.9))
            pic = over(pic, layer(glow(S, (46, 58), 20), SYNC_TEAL + (0,), 0.8))
            pic = over(pic, layer(glow(S, (75, 44), 24), SYNC_AMBER + (0,), 0.95))
            pic = over(pic, layer(glow(S, (58, 40), 10), (255, 244, 230, 0), 0.35))
            pic = OPS.putalpha(pic, screen_m)
        else:
            pic = grad_fill(screen_m, (58, 62, 74), (16, 17, 22), S, (16, 21), (84, 61))
        img = over(img, pic)
        # Glass: a broad diagonal sheen across the upper left of the screen.
        band = Image.new("L", (CANVAS, CANVAS), 0)
        ImageDraw.Draw(band).polygon(
            [(14 * S, 20 * S), (52 * S, 20 * S), (30 * S, 62 * S), (14 * S, 62 * S)],
            fill=255,
        )
        band = OPS.multiply(blur(OPS.adopt(band), 2.5, S), screen_m)
        img = over(img, layer(band, (255, 255, 255, 0), 0.10 if on else 0.13))

        img = shade(img, H, S, d_px=0.35, gain_hi=1.2, gain_lo=1.3, mask=sil)
        img = specular(img, H, S, d_px=0.45, strength=0.6, gloss_mask=body_m, power=2.0, soften=0.15)
        img = over(img, stroke(S, TV_BODY, TV_R, 0.7, TV_RIM_TL, TV_RIM_BR, 0.9, near, far))
        img = over(img, stroke(S, TV_FOOT, TV_FOOT_R, 0.6, TV_RIM_TL, TV_RIM_BR, 0.8, near, far))
        return img


def render_sun(brighter):
    """Sync Brighter and Sync Dimmer: the large and the small sun of the Hue dimmer switch, lit, with
    an arrow under it: a big bright sun pointing up, a small dim one pointing down."""
    with button_canvas() as S:
        cx, cy = 50.0, 40.0
        if brighter:
            disc_r, ray_in, ray_out, ray_w, halo_r, halo_a = 13.5, 19.5, 29.0, 5.6, 40.0, 0.55
            core, edge, ray0, ray1 = (255, 253, 240), (255, 200, 80), (255, 236, 170), (255, 186, 60)
        else:
            disc_r, ray_in, ray_out, ray_w, halo_r, halo_a = 10.0, 15.0, 20.5, 4.8, 24.0, 0.22
            core, edge, ray0, ray1 = (238, 206, 150), (196, 128, 52), (226, 178, 104), (184, 120, 50)
        disc_m = Image.new("L", (CANVAS, CANVAS), 0)
        ImageDraw.Draw(disc_m).ellipse(
            ((cx - disc_r) * S, (cy - disc_r) * S, (cx + disc_r) * S, (cy + disc_r) * S), fill=255
        )
        rays_m = Image.new("L", (CANVAS, CANVAS), 0)
        d = ImageDraw.Draw(rays_m)
        for i in range(8):
            a = 2 * math.pi * i / 8 - math.pi / 2
            capsule(
                d,
                S,
                (cx + math.cos(a) * ray_in, cy + math.sin(a) * ray_in),
                (cx + math.cos(a) * ray_out, cy + math.sin(a) * ray_out),
                ray_w,
            )
        disc_m, rays_m = OPS.adopt(disc_m), OPS.adopt(rays_m)
        arrow_m = chevron(S, 50.0, 83.0, 9.0, 4.6, 4.4, brighter)
        sun_m = OPS.lighter(disc_m, rays_m)
        sil = OPS.lighter(sun_m, arrow_m)

        img = layer(glow(S, (cx, cy), halo_r, inner=disc_r * 0.6), edge, halo_a)
        img = over(img, drop_shadow(sil, S, 0.4, 1.8, 1.8, 0.38 if brighter else 0.32))

        H = blank()
        H = add_height(H, disc_m, 150, disc_r * 0.45, S)  # a dome
        H = add_height(H, rays_m, 110, 0.9, S)
        H = add_height(H, arrow_m, 110, 0.8, S)

        img = over(img, grad_fill(rays_m, ray0, ray1, S, (cx - ray_out, cy - ray_out), (cx + ray_out, cy + ray_out)))
        img = over(img, grad_fill(arrow_m, ray0, ray1, S, (41, 78), (59, 88)))
        disc = grad_fill(disc_m, edge, edge, S, (0, 0), (1, 1))
        disc = over(disc, layer(OPS.multiply(glow(S, (cx - 2, cy - 2), disc_r * 1.15), disc_m), core + (0,)))
        img = over(img, disc)

        img = shade(img, H, S, d_px=0.4, gain_hi=1.0, gain_lo=1.5, mask=sil)
        img = specular(img, H, S, d_px=0.5, strength=0.8, gloss_mask=disc_m, power=2.2, soften=0.3)
        return img


# Sync Intensity: four bars rising left to right, lit up to the level, in
# the sync hues from cool to hot; unlit bars are dark glass with a light rim.
BAR_BOXES = [(14, 62, 27, 82), (33, 49, 46, 82), (52, 36, 65, 82), (71, 23, 84, 82)]
BAR_R = 3.0
BAR_COLOURS = [SYNC_TEAL, SYNC_BLUE, SYNC_MAGENTA, SYNC_AMBER]
BAR_DARK_TL, BAR_DARK_BR = (92, 95, 106), (40, 42, 49)


def render_bars(level):
    """Sync Intensity at `level` 1 (subtle) to 4 (intense); 0, every bar unlit, is the default icon
    (shown until the driver knows the box's intensity)."""
    with button_canvas() as S:
        img = solid((0, 0, 0, 0))
        masks = [rrect(S, box, BAR_R) for box in BAR_BOXES]
        sil = blank()
        for m in masks:
            sil = OPS.lighter(sil, m)
        # The lit bars' light behind them.
        for i in range(level):
            x0, y0, x1, y1 = BAR_BOXES[i]
            halo = blur(rrect(S, (x0 - 2, y0 - 2, x1 + 2, y1 + 1), BAR_R + 2), 3.0, S)
            img = over(img, layer(halo, BAR_COLOURS[i] + (0,), 0.75))
        img = over(img, drop_shadow(sil, S, 0.4, 1.8, 1.8, 0.4))

        H = blank()
        H = add_height(H, sil, 150, 0.9, S)
        for i, (box, m) in enumerate(zip(BAR_BOXES, masks, strict=True)):
            x0, y0, x1, y1 = box
            if i < level:
                colour = BAR_COLOURS[i]
                top = tuple(_clamp(c + (255 - c) * 0.45) for c in colour)
                bar = grad_fill(m, top, colour, S, (x0, y0), (x0, y1))
                core = OPS.multiply(glow(S, ((x0 + x1) / 2.0, y0 + 4), (x1 - x0) * 0.9), m)
                bar = over(bar, layer(core, (255, 255, 255, 0), 0.45))
                img = over(img, bar)
            else:
                img = over(img, grad_fill(m, BAR_DARK_TL, BAR_DARK_BR, S, (x0, y0), (x1, y1)))
        img = shade(img, H, S, d_px=0.35, gain_hi=1.1, gain_lo=1.3, mask=sil)
        img = specular(img, H, S, d_px=0.45, strength=0.7, gloss_mask=sil, power=2.2, soften=0.15)
        for i, box in enumerate(BAR_BOXES):
            if i >= level:
                img = over(img, stroke(S, box, BAR_R, 0.6, (196, 198, 208), (104, 106, 116), 0.9, (10, 20), (90, 86)))
        return img


# (names, render, args): one design each, saved as www/icons/<name>_<size>.png
# under each of its names. The names are driver.xml's: a button's default
# icon is its bare name (Hue Sync's is the off design), a state's is the
# button's name and the state's (the state ids sync_on, sync_off,
# intensity_subtle ... intensity_intense).
BUTTON_ICONS = [
    (("sync_on",), render_tv, (True,)),
    (("sync", "sync_off"), render_tv, (False,)),
    (("brighter",), render_sun, (True,)),
    (("dimmer",), render_sun, (False,)),
    (("intensity",), render_bars, (0,)),
    (("intensity_subtle",), render_bars, (1,)),
    (("intensity_moderate",), render_bars, (2,)),
    (("intensity_high",), render_bars, (3,)),
    (("intensity_intense",), render_bars, (4,)),
]


# --------------------------------------------------------------------------
# Output.
# --------------------------------------------------------------------------

FINISH = {
    # size: (unsharp (radius, percent), contrast, gamma)
    32: ((0.7, 65), 1.06, 0.98),
    16: ((0.6, 90), 1.12, 0.96),
}


def job_count(environ=None):
    """JOBS when set (a whole number from 1), else the number of cores this process may use."""
    environ = os.environ if environ is None else environ
    text = environ.get("JOBS", "")
    if text:
        if not re.fullmatch(r"[1-9][0-9]*", text):
            sys.exit("make_icons.py: JOBS must be a whole number from 1 (JOBS=1 runs serially), not %r" % text)
        return int(text)
    try:
        return max(1, len(os.sched_getaffinity(0)))
    except AttributeError:  # not Linux
        return max(1, os.cpu_count() or 1)


def render_one(job):
    """(master, icon) of one (driver, name, size, render, args), both Pillow images (the Composer icons
    are finished by Pillow on either path: three small images)."""
    _driver, _name, size, render, args = job
    master = OPS.image(render(*args))
    sharpen, contrast, gamma = FINISH[size]
    return master, finish(master, size, sharpen, contrast, gamma)


def render_button(job):
    """[icon at each of BUTTON_SIZES] of one (names, render, args); the master is dropped here, in the
    worker, rather than sent back."""
    _names, render, args = job
    master = render(*args)
    return [OPS.finish_button(master, size) for size in BUTTON_SIZES]


COMPOSER_ICONS = [
    ("hue_bridge", "hue_bridge_pro", 16, render_bridge, (16,)),
    ("hue_bridge", "hue_bridge_pro", 32, render_bridge, (32,)),
    ("hue_light", "hue_light", 16, render_dimmer, (16, False)),
    ("hue_light", "hue_light", 32, render_dimmer, (32, False)),
    ("hue_scene", "hue_scene", 16, render_dimmer, (16, True)),
    ("hue_scene", "hue_scene", 32, render_dimmer, (32, True)),
    ("hue_syncbox", "hue_syncbox", 16, render_syncbox, (16,)),
    ("hue_syncbox", "hue_syncbox", 32, render_syncbox, (32,)),
]


def run_job(job):
    kind, spec = job
    return render_button(spec) if kind == "button" else render_one(spec)


def build_all(ops=PIL_OPS):
    """Returns ([(driver, name, size, master, icon)], [(names, [icon per BUTTON_SIZES])]) in
    output order. On Pillow every icon is drawn in a forked process, at most job_count() at once (the
    large button designs first, so the pool ends together), when the platform can fork; with a
    TorchOps they are drawn here one after the other (the device is the parallelism, and a forked
    worker could not use the parent's CUDA context), and its cache is emptied at the end."""
    global OPS
    jobs = [("button", spec) for spec in BUTTON_ICONS] + [("composer", spec) for spec in COMPOSER_ICONS]
    workers = min(job_count(), len(jobs))
    if ops is not PIL_OPS:
        OPS = ops
        try:
            rendered = [run_job(job) for job in jobs]
        finally:
            OPS = PIL_OPS
            ops.release()
    elif workers > 1 and "fork" in multiprocessing.get_all_start_methods():
        context = multiprocessing.get_context("fork")
        with concurrent.futures.ProcessPoolExecutor(max_workers=workers, mp_context=context) as pool:
            rendered = list(pool.map(run_job, jobs))
    else:
        rendered = [run_job(job) for job in jobs]
    buttons = rendered[: len(BUTTON_ICONS)]
    composer = rendered[len(BUTTON_ICONS) :]
    buttons = quantize_buttons(
        [(names, icons) for (names, _render, _args), icons in zip(BUTTON_ICONS, buttons, strict=True)]
    )
    return (
        [
            (driver, name, size, master, icon)
            for (driver, name, size, _render, _args), (master, icon) in zip(COMPOSER_ICONS, composer, strict=True)
        ],
        buttons,
    )


def save(img, path, root=REPO_ROOT):
    """Writes the PNG and returns the line that says so."""
    os.makedirs(os.path.dirname(path), exist_ok=True)
    img.save(path, format="PNG", dpi=DPI, optimize=True)
    with Image.open(path) as check:
        return "wrote %s (%dx%d, %s, dpi=%s)" % (
            os.path.relpath(path, root),
            check.width,
            check.height,
            check.mode,
            check.info.get("dpi"),
        )


def icon_files(results, buttons, root=REPO_ROOT):
    """[(path, icon)] of every file build_all()'s icons go to, under root, in output order."""
    files = [(out_path(driver, name, size, root), icon) for driver, name, size, _master, icon in results]
    for names, icons in buttons:
        for name in names:
            for size, icon in zip(BUTTON_SIZES, icons, strict=True):
                files.append((button_path(name, size, root), icon))
    return files


def write_files(files, root=REPO_ROOT):
    """Saves every (path, icon), up to job_count() at once (the PNG encoder lets go of the GIL; the same
    bytes as one at a time), and returns the lines saying so, in order. An icon saved under two names
    is copied first: Image.save keeps its options on the image, so one object saved by two threads at
    once can come out with the other's (or none)."""
    seen = set()
    own = []
    for path, icon in files:
        own.append((path, icon.copy() if id(icon) in seen else icon))
        seen.add(id(icon))
    with concurrent.futures.ThreadPoolExecutor(max_workers=job_count()) as pool:
        return list(pool.map(lambda file: save(file[1], file[0], root), own))


def inspection_sheet(results, out_dir):
    scales = (1, 4, 8)
    pad = 12
    cell = 32 * 8
    cols = len(results)
    row_h = sum(32 * s for s in scales) + pad * (len(scales) + 1)
    sheet = Image.new("RGB", (cols * (cell + pad) + pad, row_h * 2 + pad), (255, 255, 255))
    d = ImageDraw.Draw(sheet)
    for bi, bg in enumerate(((255, 255, 255), (240, 240, 240))):
        y_top = bi * row_h + pad
        d.rectangle((0, bi * row_h, sheet.width, (bi + 1) * row_h), fill=bg)
        for ci, (_driver, name, size, _master, icon) in enumerate(results):
            x = pad + ci * (cell + pad)
            y = y_top
            d.text((x, y - 10), "%s %d" % (name, size), fill=(90, 90, 90))
            for s in scales:
                big = nearest(icon, (size * s, size * s))
                sheet.paste(big, (x, y + pad), big)
                y += 32 * s + pad
    path = os.path.join(out_dir, "icons_v2_sheet.png")
    sheet.save(path)
    print("wrote", path)
    for _driver, name, size, master, _icon in results:
        mp = os.path.join(out_dir, "icons_v2_master_%s_%d.png" % (name, size))
        master.save(mp)
        print("wrote", mp)


def button_sheet(buttons, out_dir):
    """Each button icon at 300, 90 and 70 px on Navigator-like backgrounds: a dark wallpaper, black,
    white and Composer's #f0f0f0 (512 and 1024 are the 300's design, larger)."""
    shown = [i for i, size in enumerate(BUTTON_SIZES) if size <= 300]
    pad = 16
    cell = 300 + 90 + 70 + 4 * pad
    backgrounds = ((24, 30, 44), (0, 0, 0), (255, 255, 255), (240, 240, 240))
    row_h = 300 + 2 * pad + 12
    sheet = Image.new("RGB", (len(buttons) * cell + pad, len(backgrounds) * row_h), (255, 255, 255))
    d = ImageDraw.Draw(sheet)
    for bi, bg in enumerate(backgrounds):
        y0 = bi * row_h
        d.rectangle((0, y0, sheet.width, y0 + row_h), fill=bg)
        label = (200, 200, 200) if sum(bg) < 300 else (90, 90, 90)
        for ci, (names, icons) in enumerate(buttons):
            x = pad + ci * cell
            d.text((x, y0 + 4), " = ".join(names), fill=label)
            for i in shown:
                icon = icons[i].convert("RGBA")
                sheet.paste(icon, (x, y0 + 12 + pad), icon)
                x += icon.width + pad
    path = os.path.join(out_dir, "icons_buttons_sheet.png")
    sheet.save(path)
    print("wrote", path)


# --------------------------------------------------------------------------
# The GPU (#627): choosing the path, comparing icons, the benchmark.
# --------------------------------------------------------------------------

# The toolkit that hands out the shared GPU (gpu_toolkit.gpu.acquire) and compares images
# (gpu_toolkit.imgdiff); its venv is the Python with torch. Imported from here when it exists.
TOOLKIT = os.path.expanduser("~/projects/gpu-toolkit")
# VRAM asked of acquire() for drawing the set: the peak measured by --bench is about 0.5 GiB
# (the 2048 px button masters as int64 box-blur lines), with room to spare; well under the
# toolkit's cap of 4096 MiB a job.
NEED_MB = 1024
# For gpu_toolkit.imgdiff over the icons, in batches of at most DIFF_BATCH_PIXELS (imgdiff's own
# batches of 25 M pixels take about 2.5 GB; 4 M take about 0.4 GB).
DIFF_NEED_MB = 512
DIFF_BATCH_PIXELS = 4_000_000


def optional_torch():
    """torch, or None when it does not import (system Python, CI)."""
    try:
        import torch
    except (ImportError, OSError):
        return None
    return torch


def toolkit(name):
    """gpu_toolkit.<name>, from TOOLKIT when that checkout exists, or None when it does not import."""
    if os.path.isdir(os.path.join(TOOLKIT, "gpu_toolkit")) and TOOLKIT not in sys.path:
        sys.path.append(TOOLKIT)
    try:
        return importlib.import_module("gpu_toolkit." + name)
    except (ImportError, OSError):
        return None


def give_back_gpu():
    """Frees torch's cache and gives the host-wide GPU turn back (gpu_toolkit.gpu.release), as soon as
    the GPU part is done: before writing PNGs, comparing, or the Pillow half of the bench."""
    torch = sys.modules.get("torch")
    if torch is not None and torch.cuda.is_initialized():
        torch.cuda.empty_cache()
    gpu = toolkit("gpu")
    if gpu is not None and hasattr(gpu, "release"):
        gpu.release()


def choose_ops(device):
    """(ops, what draws) for --device. auto: torch on the GPU when torch imports with CUDA and the
    toolkit's acquire(NEED_MB) gives this process the host-wide GPU turn with room on the shared
    card (it queues behind other jobs), else Pillow; cpu: Pillow; cuda: the GPU or an exit
    (acquire() still asked when the toolkit is there). The turn is held until give_back_gpu()."""
    pillow = "Pillow on the CPU, %d processes" % min(job_count(), len(BUTTON_ICONS) + len(COMPOSER_ICONS))
    if device == "cpu":
        return PIL_OPS, pillow
    torch = optional_torch()
    if torch is None or not torch.cuda.is_available():
        if device == "cuda":
            sys.exit("make_icons.py: --device cuda needs torch with CUDA (%s/.venv/bin/python has it)" % TOOLKIT)
        return PIL_OPS, pillow + " (no torch with CUDA in this Python)"
    gpu = toolkit("gpu")
    if gpu is None:
        if device == "cuda":
            return TorchOps(torch, "cuda"), "torch on cuda"
        return PIL_OPS, pillow + " (no gpu_toolkit to take the GPU through)"
    if gpu.acquire(NEED_MB) != "cuda":
        if device == "cuda":
            sys.exit(
                "make_icons.py: gpu_toolkit.gpu.acquire(%d) gave the CPU (the card is busy or forced off)" % NEED_MB
            )
        return PIL_OPS, pillow + " (the GPU is busy)"
    return TorchOps(torch, "cuda"), "torch on cuda"


def premultiplied(np, arr):
    """uint8 RGBA [H, W, 4] with the colour premultiplied by alpha: what shows over any background, so
    the colour under a fully transparent pixel (which a palette PNG and a full-colour one store
    differently) does not count."""
    alpha = arr[..., 3:].astype(np.uint32)
    rgb = (arr[..., :3].astype(np.uint32) * alpha + 127) // 255
    return np.concatenate((rgb.astype(np.uint8), arr[..., 3:]), axis=-1)


def ssim_numpy(np, a, b):
    """gpu_toolkit.imgdiff's measures in numpy, for a Python without torch: SSIM per band with an
    11 x 11 Gaussian window (sigma 1.5, shrunk for images under 11 px; K1 0.01, K2 0.03) over 0..1,
    averaged over R, G, B and also A when either image has transparency; the largest absolute
    difference in levels over every band and the mean over the bands that count."""
    x, y = a.astype(np.float64) / 255, b.astype(np.float64) / 255
    h, w = x.shape[:2]
    win = min(11, h, w)
    if win % 2 == 0:
        win -= 1
    win = max(win, 1)
    sigma = 1.5 * win / 11 if win < 11 else 1.5
    k = np.arange(win, dtype=np.float64) - (win - 1) / 2
    g = np.exp(-(k * k) / (2 * sigma * sigma))
    g /= g.sum()

    def window(v):
        v = np.lib.stride_tricks.sliding_window_view(v, win, axis=1) @ g
        return np.lib.stride_tricks.sliding_window_view(v, win, axis=0) @ g

    bands = 4 if (x[..., 3] < 1).any() or (y[..., 3] < 1).any() else 3
    c1, c2 = 0.01**2, 0.03**2
    scores = []
    for c in range(bands):
        p, q = x[..., c], y[..., c]
        mp, mq = window(p), window(q)
        spp = window(p * p) - mp * mp
        sqq = window(q * q) - mq * mq
        spq = window(p * q) - mp * mq
        scores.append(
            float((((2 * mp * mq + c1) * (2 * spq + c2)) / ((mp * mp + mq * mq + c1) * (spp + sqq + c2))).mean())
        )
    diff = np.abs(a.astype(np.int16) - b.astype(np.int16))
    return {"ssim": sum(scores) / bands, "max_abs": int(diff.max()), "mean_abs": float(diff[..., :bands].mean())}


def compare_images(pairs):
    """([{ssim, max_abs, mean_abs} or {error}] per (Pillow image, Pillow image), how), compared
    premultiplied: through gpu_toolkit.imgdiff on the device its acquire() gives when the toolkit and
    torch import (a turn of its own, given back at the end: call it without holding one), else
    ssim_numpy() (numpy is needed either way)."""
    try:
        import numpy as np
    except ImportError:
        sys.exit("make_icons.py: comparing icons needs numpy")
    arrays = [
        (premultiplied(np, np.asarray(a.convert("RGBA"))), premultiplied(np, np.asarray(b.convert("RGBA"))))
        for a, b in pairs
    ]
    out = [None] * len(arrays)
    groups = {}
    for i, (x, y) in enumerate(arrays):
        if x.shape != y.shape:
            out[i] = {"error": "size %dx%d vs %dx%d" % (x.shape[1], x.shape[0], y.shape[1], y.shape[0])}
        else:
            groups.setdefault(x.shape, []).append(i)
    imgdiff = toolkit("imgdiff")
    if imgdiff is None:
        for indices in groups.values():
            for i in indices:
                out[i] = ssim_numpy(np, *arrays[i])
        return out, "numpy"
    device = toolkit("gpu").acquire(DIFF_NEED_MB, quiet=True)
    try:
        for shape, indices in groups.items():
            per = max(1, min(imgdiff.BATCH_PIXELS[device], DIFF_BATCH_PIXELS) // (shape[0] * shape[1]))
            for k in range(0, len(indices), per):
                chunk = indices[k : k + per]
                measures, _heat = imgdiff.compare_batch(
                    np.stack([arrays[i][0] for i in chunk]), np.stack([arrays[i][1] for i in chunk]), device
                )
                for i, m in zip(chunk, measures, strict=True):
                    out[i] = m
    finally:
        give_back_gpu()
    return out, "gpu_toolkit.imgdiff on " + device


def pillow_version():
    import PIL

    return PIL.__version__


def passes(measure, threshold, max_mean):
    return "error" not in measure and measure["ssim"] >= threshold and measure["mean_abs"] <= max_mean


def measure_line(status, measure, rest):
    if "error" in measure:
        return "%-5s %-24s  %s" % (status, measure["error"], rest)
    return "%-5s %9.6f %5d %8.4f  %s" % (status, measure["ssim"], measure["max_abs"], measure["mean_abs"], rest)


def diff_committed(ops, what, threshold, max_mean):
    """--diff: every icon drawn into a temporary folder and compared with the committed file. Returns
    the exit status: 1 when a file fails (SSIM under threshold, mean difference over max_mean, another
    size, or not committed), else 0."""
    import filecmp

    results, buttons = build_all(ops)
    if ops is not PIL_OPS:
        give_back_gpu()
    with tempfile.TemporaryDirectory(prefix="make_icons_diff_") as tmp:
        files = icon_files(results, buttons, tmp)
        write_files(files, tmp)
        rels, pairs, notes, missing = [], [], [], []
        for path, _icon in files:
            rel = os.path.relpath(path, tmp)
            committed = os.path.join(REPO_ROOT, rel)
            if not os.path.exists(committed):
                missing.append(rel)
                continue
            with Image.open(committed) as a, Image.open(path) as b:
                pairs.append((a.copy(), b.copy()))
                mode = a.mode if a.mode == b.mode else "%s>%s" % (a.mode, b.mode)
            same = filecmp.cmp(committed, path, shallow=False)
            rels.append(rel)
            notes.append("%-6s %-7s" % ("same" if same else "differ", mode))
    measures, how = compare_images(pairs)
    print(
        "make_icons.py --diff: %s (Pillow %s) against the committed icons; %s, premultiplied RGBA"
        % (what, pillow_version(), how)
    )
    print("%-5s %9s %5s %8s  %-6s %-7s %s" % ("", "ssim", "max", "mean", "bytes", "mode", "file"))
    failed = len(missing)
    for rel, note, measure in zip(rels, notes, measures, strict=True):
        ok = passes(measure, threshold, max_mean)
        failed += not ok
        print(measure_line("ok" if ok else "FAIL", measure, "%s %s" % (note, rel)))
    for rel in missing:
        print("FAIL  not committed: %s" % rel)
    identical = sum(note.startswith("same") for note in notes)
    print(
        "%d files: %d byte-identical, %d failed (ssim < %s or mean > %s)"
        % (len(rels) + len(missing), identical, failed, threshold, max_mean)
    )
    if not can_quantize() and any(">" in note for note in notes):
        print(
            "note: this Pillow has no libimagequant, so the button icons of %d px and up come out full colour"
            " (RGBA) where the committed ones are 256-colour (P): those differ by the palette's dithering"
            % QUANTIZE_FROM
        )
    return 1 if failed else 0


def timed(fn):
    """(fn(), wall seconds, CPU seconds of this process and of the children it waited for)."""
    import resource

    def cpu():
        own, kids = resource.getrusage(resource.RUSAGE_SELF), resource.getrusage(resource.RUSAGE_CHILDREN)
        return own.ru_utime + own.ru_stime + kids.ru_utime + kids.ru_stime

    c0, t0 = cpu(), time.perf_counter()
    value = fn()
    wall = time.perf_counter() - t0
    return value, wall, cpu() - c0


def unique_icons(results, buttons):
    """[(label, icon)]: the eight Composer icons and each button design once per size."""
    out = [("%s_%d" % (name, size), icon) for _driver, name, size, _master, icon in results]
    for names, icons in buttons:
        out.extend(("%s_%d" % (names[0], size), icon) for size, icon in zip(BUTTON_SIZES, icons, strict=True))
    return out


def bench(repeat):
    """--bench, under the toolkit's bench lock: the whole set in torch on the GPU (a cold run, then
    `repeat` timed runs, holding the host-wide GPU turn only for those), then once on Pillow (every
    core; one run only, since under GPU first the CPU half decides nothing and loads the shared cores),
    the two paths' icons compared, and the verdict. Returns the exit status. (Torch on the CPU draws the
    same icons but takes minutes for the 2048 px buttons: the tests use it, on the Composer icons.)"""
    import fcntl

    gpu = toolkit("gpu")
    torch = optional_torch()
    if gpu is None or torch is None:
        sys.exit("make_icons.py: --bench needs torch and %s (run it with %s/.venv/bin/python)" % (TOOLKIT, TOOLKIT))
    rows = {}

    def run(label, ops, runs):
        walls, cpus, value = [], [], None
        for _ in range(runs):
            value, wall, cpu = timed(lambda: build_all(ops))
            walls.append(wall)
            cpus.append(cpu)
        rows[label] = (min(walls), sorted(walls)[len(walls) // 2], sorted(cpus)[len(cpus) // 2])
        print("%-34s best %6.2f s  median %6.2f s  CPU %6.2f s" % ((label,) + rows[label]), flush=True)
        return value

    with open(os.path.join(TOOLKIT, ".bench.lock"), "a") as lock:
        print("waiting for %s/.bench.lock ..." % TOOLKIT, flush=True)
        fcntl.flock(lock, fcntl.LOCK_EX)
        load = os.getloadavg()
        print(
            "machine: load %.2f %.2f %.2f on %d cores; GPU %s MiB free" % (load + (job_count(), gpu.free_mb())),
            flush=True,
        )
        cuda = None
        if gpu.acquire(NEED_MB) == "cuda":
            try:
                ops = TorchOps(torch, "cuda")
                torch.cuda.reset_peak_memory_stats()
                run("torch cuda, first run (cold)", ops, 1)
                cuda = run("torch cuda", ops, repeat)
                peak = torch.cuda.max_memory_allocated() / 2**20
                print("torch cuda peak VRAM %.0f MiB (NEED_MB %d)" % (peak, NEED_MB), flush=True)
            finally:
                give_back_gpu()
        processes = min(job_count(), len(BUTTON_ICONS) + len(COMPOSER_ICONS))
        pil = run("Pillow, %d processes, one run" % processes, PIL_OPS, 1)
    if cuda is None:
        print("verdict: CPU (the GPU was not available)")
        return 0
    labels = unique_icons(*pil)
    measures, how = compare_images([(a, b) for (_l, a), (_m, b) in zip(labels, unique_icons(*cuda), strict=True)])
    print("torch cuda against Pillow, %s, premultiplied RGBA:" % how)
    for (label, _icon), measure in zip(labels, measures, strict=True):
        print(measure_line("ok" if passes(measure, 0.999, 1.0) else "FAIL", measure, label))
    pil_wall, cuda_wall = rows["Pillow, %d processes, one run" % processes][1], rows["torch cuda"][1]
    pil_cpu, cuda_cpu = rows["Pillow, %d processes, one run" % processes][2], rows["torch cuda"][2]
    right = all(passes(m, 0.999, 1.0) for m in measures)
    print(
        "torch vs Pillow: lowest SSIM %.6f, largest difference %d levels; wall %.2f s vs %.2f s (%.1fx);"
        " CPU %.2f s vs %.2f s"
        % (
            min(m["ssim"] for m in measures),
            max(m["max_abs"] for m in measures),
            cuda_wall,
            pil_wall,
            pil_wall / cuda_wall,
            cuda_cpu,
            pil_cpu,
        )
    )
    verdict = "GPU" if right and cuda_wall <= 2 * pil_wall else "CPU"
    print("verdict: %s (GPU unless its icons differ or it is much slower)" % verdict)
    return 0 if right else 1


def parse_args(argv):
    import argparse

    parser = argparse.ArgumentParser(prog="make_icons.py", description=__doc__.split("\n")[0])
    parser.add_argument("--inspect", metavar="DIR", help="also write the masters and the inspection sheets to DIR")
    parser.add_argument(
        "--device",
        choices=("auto", "cpu", "cuda"),
        default="auto",
        help="auto: torch on the GPU when it can be had, else Pillow (default); cpu: Pillow; cuda: the GPU or fail",
    )
    parser.add_argument("--diff", action="store_true", help="compare a fresh drawing with the committed icons")
    parser.add_argument("--threshold", type=float, default=0.999, help="--diff: lowest SSIM that passes (0.999)")
    parser.add_argument(
        "--max-mean", type=float, default=1.0, help="--diff: highest mean difference in levels that passes (1.0)"
    )
    parser.add_argument("--bench", action="store_true", help="time Pillow against torch and compare their icons")
    parser.add_argument("--repeat", type=int, default=3, help="--bench: timed runs a path (3)")
    return parser.parse_args(argv)


def main(argv):
    args = parse_args(argv[1:])
    if Image is None:
        sys.exit("make_icons.py: needs Pillow (python3-pil, or %s/.venv/bin/python)" % TOOLKIT)
    if args.bench:
        return bench(max(1, args.repeat))
    ops, what = choose_ops(args.device)
    if args.diff:
        return diff_committed(ops, what, args.threshold, args.max_mean)
    print("make_icons.py: drawing with %s" % what)
    if not can_quantize():
        print(
            "make_icons.py: warning: this Pillow has no libimagequant; the button icons of %d px and up are"
            " written full colour (larger files than the committed 256-colour ones)" % QUANTIZE_FROM,
            file=sys.stderr,
        )
    results, buttons = build_all(ops)
    if ops is not PIL_OPS:
        give_back_gpu()
    for line in write_files(icon_files(results, buttons)):
        print(line)
    if args.inspect:
        os.makedirs(args.inspect, exist_ok=True)
        inspection_sheet(results, args.inspect)
        button_sheet(buttons, args.inspect)
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
