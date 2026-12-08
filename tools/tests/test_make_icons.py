"""Unit tests for tools/make_icons.py (issue #627): choosing the path (--device), the comparison behind
--diff, and, where the Python has them, the Pillow path and the torch path drawing the same pixels.

What runs depends on the Python: the standard library parts everywhere (CI); the numpy SSIM where numpy
imports; the Pillow drawing where Pillow imports; the torch path where torch imports too (the GPU toolkit's
venv), on the GPU when gpu_toolkit.gpu.acquire() grants it, else torch on the CPU (the Composer icons only:
the 2048 px button masters take minutes there). Nothing here writes under src/.

Run: python3 -m unittest discover -s tools/tests -v
     ~/projects/gpu-toolkit/.venv/bin/python -m unittest tools/tests/test_make_icons.py -v
"""

import contextlib
import io
import os
import sys
import unittest
from unittest import mock

TOOLS = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, TOOLS)

import make_icons  # noqa: E402

try:
    import numpy
except ImportError:
    numpy = None

HAVE_PIL = make_icons.Image is not None
TORCH = make_icons.optional_torch() if HAVE_PIL and numpy is not None else None
NEEDS_NUMPY = unittest.skipUnless(numpy is not None, "numpy is not installed")
NEEDS_PIL = unittest.skipUnless(HAVE_PIL and numpy is not None, "Pillow (and numpy) not installed")
NEEDS_TORCH = unittest.skipUnless(TORCH is not None, "torch is not installed (the GPU toolkit's venv has it)")


CUDA = TORCH is not None and TORCH.cuda.is_available()


def take_gpu():
    """cuda once this process holds the host-wide GPU turn (gpu_toolkit.gpu.acquire, which queues), or
    when there is no toolkit to queue through; else cpu (no CUDA, the card busy, GPU_TOOLKIT_DEVICE=cpu).
    Each class that takes it gives it back in tearDownClass (make_icons.give_back_gpu)."""
    if not CUDA:
        return "cpu"
    gpu = make_icons.toolkit("gpu")
    return "cuda" if gpu is None else gpu.acquire(make_icons.NEED_MB, quiet=True)


@contextlib.contextmanager
def drawing_with(ops):
    """make_icons draws with ops inside the block (build_all() does this for a whole set)."""
    saved = make_icons.OPS
    make_icons.OPS = ops
    try:
        yield
    finally:
        make_icons.OPS = saved


class Arguments(unittest.TestCase):
    def test_defaults(self):
        args = make_icons.parse_args([])
        self.assertEqual(args.device, "auto")
        self.assertFalse(args.diff)
        self.assertFalse(args.bench)
        self.assertEqual(args.threshold, 0.999)
        self.assertEqual(args.max_mean, 1.0)
        self.assertIsNone(args.inspect)

    def test_options(self):
        args = make_icons.parse_args(["--device", "cuda", "--diff", "--threshold", "0.99", "--inspect", "out"])
        self.assertEqual((args.device, args.diff, args.threshold, args.inspect), ("cuda", True, 0.99, "out"))

    def test_unknown_device_is_refused(self):
        with contextlib.redirect_stderr(io.StringIO()), self.assertRaises(SystemExit):
            make_icons.parse_args(["--device", "gpu"])

    def test_main_without_pillow_says_so(self):
        with mock.patch.object(make_icons, "Image", None), self.assertRaises(SystemExit) as caught:
            make_icons.main(["make_icons.py", "--diff"])
        self.assertIn("needs Pillow", str(caught.exception))


class FakeCuda:
    def __init__(self, available):
        self.available = available

    def is_available(self):
        return self.available


class FakeTorch:
    def __init__(self, cuda):
        self.cuda = FakeCuda(cuda)
        self.uint8 = "uint8"


class FakeGpu:
    def __init__(self, answer):
        self.answer = answer
        self.asked = []

    def acquire(self, need_mb, quiet=False):
        self.asked.append(need_mb)
        return self.answer


class ChoosingThePath(unittest.TestCase):
    """--device: auto takes the GPU only through the toolkit's acquire(); cpu is always Pillow."""

    def choose(self, device, torch, gpu):
        with (
            mock.patch.object(make_icons, "optional_torch", return_value=torch),
            mock.patch.object(make_icons, "toolkit", return_value=gpu),
        ):
            return make_icons.choose_ops(device)

    def test_cpu_is_pillow_whatever_is_installed(self):
        ops, what = self.choose("cpu", FakeTorch(True), FakeGpu("cuda"))
        self.assertIs(ops, make_icons.PIL_OPS)
        self.assertIn("Pillow", what)

    def test_auto_without_torch_is_pillow(self):
        ops, what = self.choose("auto", None, FakeGpu("cuda"))
        self.assertIs(ops, make_icons.PIL_OPS)
        self.assertIn("no torch", what)

    def test_auto_without_cuda_is_pillow(self):
        ops, _ = self.choose("auto", FakeTorch(False), FakeGpu("cuda"))
        self.assertIs(ops, make_icons.PIL_OPS)

    def test_auto_takes_the_gpu_only_through_acquire(self):
        gpu = FakeGpu("cuda")
        ops, what = self.choose("auto", FakeTorch(True), gpu)
        self.assertIsInstance(ops, make_icons.TorchOps)
        self.assertEqual(ops.device, "cuda")
        self.assertEqual(gpu.asked, [make_icons.NEED_MB])
        self.assertEqual(what, "torch on cuda")

    def test_auto_with_the_card_busy_is_pillow(self):
        ops, what = self.choose("auto", FakeTorch(True), FakeGpu("cpu"))
        self.assertIs(ops, make_icons.PIL_OPS)
        self.assertIn("busy", what)

    def test_auto_without_the_toolkit_is_pillow(self):
        ops, _ = self.choose("auto", FakeTorch(True), None)
        self.assertIs(ops, make_icons.PIL_OPS)

    def test_cuda_without_torch_exits(self):
        with self.assertRaises(SystemExit):
            self.choose("cuda", None, FakeGpu("cuda"))

    def test_cuda_with_the_card_busy_exits(self):
        with self.assertRaises(SystemExit):
            self.choose("cuda", FakeTorch(True), FakeGpu("cpu"))


class PillowArithmetic(unittest.TestCase):
    """The parts of the emulation that need no Pillow: the box blur's radius and weights, LANCZOS taps."""

    def test_box_radius_is_single_precision_and_keeps_the_variance(self):
        for radius in (0.96, 3.3, 20.48, 86.016):
            r = make_icons.box_radius(radius)
            self.assertEqual(r, make_icons._f32(r))
            # three passes of the extended box (whole taps at ww, the two outer ones at fw) have the
            # Gaussian's variance, radius squared
            whole, ww, fw = make_icons.box_weights(r)
            variance = (ww * sum(x * x for x in range(-whole, whole + 1)) + 2 * fw * (whole + 1) ** 2) / (1 << 24)
            self.assertAlmostEqual(3 * variance, radius * radius, delta=0.01 * radius * radius + 0.01)

    def test_box_weights_sum_to_one_in_fixed_point(self):
        for radius in (0.2, 1.0, 7.37, 85.5):
            whole, ww, fw = make_icons.box_weights(radius)
            self.assertEqual(whole, int(radius))
            total = (2 * whole + 1) * ww + 2 * fw
            self.assertLessEqual(total, 1 << 24)
            self.assertGreater(total, (1 << 24) - (2 * whole + 3))

    def test_lanczos_taps_cover_the_input_and_sum_to_one(self):
        for in_size, out_size in ((2048, 1024), (2048, 70), (512, 16), (100, 30)):
            taps, firsts, weights = make_icons.lanczos_taps(in_size, out_size)
            self.assertEqual(len(firsts), out_size)
            for first, k in zip(firsts, weights, strict=True):
                self.assertEqual(len(k), taps)
                self.assertGreaterEqual(first, 0)
                self.assertLess(first, in_size)
                self.assertLessEqual(abs(sum(k) - (1 << make_icons.RESAMPLE_BITS)), taps)

    def test_sum_in_order_is_the_plain_loop(self):
        # sum() of floats compensates since Python 3.12; Pillow's C loop does not
        values = [1e16, 1.0, -1e16]
        self.assertEqual(make_icons.sum_in_order(values), 0.0)


@NEEDS_NUMPY
class NumpyComparison(unittest.TestCase):
    """ssim_numpy() and premultiplied(), the fallback --diff uses without torch."""

    def setUp(self):
        self.rng = numpy.random.default_rng(627)

    def image(self, h=40, w=48, opaque=False):
        a = self.rng.integers(0, 256, (h, w, 4), dtype=numpy.uint8)
        if opaque:
            a[..., 3] = 255
        return a

    def test_premultiplied_hides_colour_under_transparency(self):
        a = numpy.array([[[200, 100, 50, 0], [200, 100, 50, 255], [255, 255, 255, 128]]], dtype=numpy.uint8)
        p = make_icons.premultiplied(numpy, a)
        self.assertEqual(p[0, 0].tolist(), [0, 0, 0, 0])
        self.assertEqual(p[0, 1].tolist(), [200, 100, 50, 255])
        self.assertEqual(p[0, 2].tolist(), [128, 128, 128, 128])

    def test_identical_images(self):
        a = self.image()
        m = make_icons.ssim_numpy(numpy, a, a.copy())
        self.assertAlmostEqual(m["ssim"], 1.0, places=9)
        self.assertEqual((m["max_abs"], m["mean_abs"]), (0, 0.0))

    def test_a_changed_pixel_shows(self):
        a = self.image(opaque=True)
        b = a.copy()
        b[10, 10, 0] = (int(b[10, 10, 0]) + 40) % 256
        m = make_icons.ssim_numpy(numpy, a, b)
        self.assertLess(m["ssim"], 1.0)
        self.assertEqual(m["max_abs"], abs(int(a[10, 10, 0]) - int(b[10, 10, 0])))
        self.assertAlmostEqual(m["mean_abs"], m["max_abs"] / (40 * 48 * 3))  # opaque: R, G, B count

    def test_tiny_images_shrink_the_window(self):
        a = self.image(h=5, w=7)
        self.assertAlmostEqual(make_icons.ssim_numpy(numpy, a, a)["ssim"], 1.0, places=9)

    def test_agrees_with_gpu_toolkit_imgdiff(self):
        imgdiff = make_icons.toolkit("imgdiff")
        if imgdiff is None:
            self.skipTest("gpu_toolkit.imgdiff does not import here")
        pairs = [(self.image(), self.image()), (self.image(opaque=True), self.image(opaque=True))]
        a = self.image(h=64, w=64)
        b = a.copy()
        b[20:30, 20:30] //= 2
        pairs.append((a, b))
        # imgdiff's arithmetic on the CPU, one thread (tiny images; no GPU turn for a check of formulas)
        threads = imgdiff.torch.get_num_threads()
        imgdiff.torch.set_num_threads(1)
        try:
            for x, y in pairs:
                want, _heat = imgdiff.compare_batch(numpy.stack([x]), numpy.stack([y]), "cpu")
                got = make_icons.ssim_numpy(numpy, x, y)
                self.assertAlmostEqual(got["ssim"], want[0]["ssim"], places=4)
                self.assertEqual(got["max_abs"], want[0]["max_abs"])
                self.assertAlmostEqual(got["mean_abs"], want[0]["mean_abs"], places=4)
        finally:
            imgdiff.torch.set_num_threads(threads)


@NEEDS_PIL
class PillowPath(unittest.TestCase):
    def test_a_composer_icon(self):
        master, icon = make_icons.render_one(make_icons.COMPOSER_ICONS[0])
        self.assertEqual((master.size, master.mode), ((512, 512), "RGBA"))
        self.assertEqual((icon.size, icon.mode), ((16, 16), "RGBA"))

    def test_an_icon_saved_under_two_names_is_saved_from_two_objects(self):
        icon = make_icons.Image.new("RGBA", (8, 8), (1, 2, 3, 4))
        saved = []
        with mock.patch.object(make_icons, "save", side_effect=lambda img, path, root: saved.append(img) or path):
            lines = make_icons.write_files([("a.png", icon), ("b.png", icon)], "/nowhere")
        self.assertEqual(lines, ["a.png", "b.png"])
        self.assertIsNot(saved[0], saved[1])
        self.assertEqual(saved[0].tobytes(), saved[1].tobytes())


@NEEDS_PIL
class Diff(unittest.TestCase):
    """--diff against the committed Composer icons, with build_all() standing in: the committed files
    themselves compare as equal, a changed one fails. The numpy comparison and, where it imports,
    gpu_toolkit.imgdiff."""

    def committed(self):
        results = []
        for driver, name, size, _render, _args in make_icons.COMPOSER_ICONS:
            with make_icons.Image.open(make_icons.out_path(driver, name, size)) as img:
                results.append((driver, name, size, None, img.convert("RGBA")))
        return results

    def run_diff(self, results, use_toolkit):
        out = io.StringIO()
        toolkit = make_icons.toolkit if use_toolkit else (lambda name: None)
        with (
            mock.patch.object(make_icons, "build_all", return_value=(results, [])),
            mock.patch.object(make_icons, "toolkit", side_effect=toolkit),
            contextlib.redirect_stdout(out),
        ):
            status = make_icons.diff_committed(make_icons.PIL_OPS, "test", 0.999, 1.0)
        return status, out.getvalue()

    def test_committed_icons_pass(self):
        for use_toolkit in (False, True):
            status, text = self.run_diff(self.committed(), use_toolkit)
            self.assertEqual(status, 0, text)
            self.assertIn("8 files:", text)
            self.assertNotIn("FAIL", text)

    def test_a_changed_icon_fails(self):
        results = self.committed()
        driver, name, size, master, icon = results[3]
        changed = icon.copy()
        changed.paste((255, 0, 0, 255), (0, 0, size, size // 2))
        results[3] = (driver, name, size, master, changed)
        status, text = self.run_diff(results, False)
        self.assertEqual(status, 1)
        failing = [line for line in text.splitlines() if line.startswith("FAIL")]
        self.assertEqual(len(failing), 1)
        self.assertIn("%s_%d.png" % (name, size), failing[0])


@NEEDS_TORCH
class TorchPrimitives(unittest.TestCase):
    """Every TorchOps operation gives Pillow's bytes exactly, on small random images."""

    RADIALS = ((256.0, 256.0, 160.0, 0.0), (123.37, 301.5, 77.7, 12.25), (40.0, 500.0, 600.0, 30.0))

    @classmethod
    def setUpClass(cls):
        cls.pil = make_icons.PIL_OPS
        cls.radials = [cls.pil.radial(*args) for args in cls.RADIALS]  # Pillow's, before taking the GPU
        rng = numpy.random.default_rng(456)
        Image = make_icons.Image

        def grey(h, w):
            return Image.frombytes("L", (w, h), rng.integers(0, 256, (h, w), dtype=numpy.uint8).tobytes())

        def colour(h, w):
            a = rng.integers(0, 256, (h, w, 4), dtype=numpy.uint8)
            a[..., 3][rng.random((h, w)) < 0.2] = 0
            a[..., 3][rng.random((h, w)) < 0.2] = 255
            return Image.frombytes("RGBA", (w, h), a.tobytes())

        cls.shapes = [(37, 53), (64, 64), (5, 120)]
        cls.grey = {s: (grey(*s), grey(*s), grey(*s)) for s in cls.shapes}
        cls.colour = {s: (colour(*s), colour(*s)) for s in cls.shapes}
        cls.ops = make_icons.TorchOps(TORCH, take_gpu())

    @classmethod
    def tearDownClass(cls):
        make_icons.give_back_gpu()

    def same(self, got, want):
        self.assertEqual(self.ops.image(got).tobytes(), want.tobytes())

    def test_chops_and_points(self):
        T, P = self.ops, self.pil
        for a, b, _m in self.grey.values():
            ta, tb = T.adopt(a), T.adopt(b)
            self.same(T.add(ta, tb), P.add(a, b))
            self.same(T.add(ta, tb, -256), P.add(a, b, -256))
            self.same(T.subtract(ta, tb), P.subtract(a, b))
            self.same(T.subtract(ta, tb, 128), P.subtract(a, b, 128))
            self.same(T.multiply(ta, tb), P.multiply(a, b))
            self.same(T.lighter(ta, tb), P.lighter(a, b))
            for dx, dy in ((3, 3), (-5, -5), (0, 7), (70, -2)):
                self.same(T.offset(ta, dx, dy), P.offset(a, dx, dy))
            lut = [min(255, int(v * 1.37)) for v in range(256)]
            self.same(T.point(ta, lut), P.point(a, lut))

    def test_blur(self):
        for a, _b, _m in self.grey.values():
            for radius in (0.3, 0.96, 3.3, 7.04, 13.12, 41.0, 150.0):
                self.same(self.ops.gaussian_blur(self.ops.adopt(a), radius), self.pil.gaussian_blur(a, radius))

    def test_composites(self):
        T, P = self.ops, self.pil
        for shape, (x, y) in self.colour.items():
            m = self.grey[shape][2]
            tx, ty, tm = T.adopt(x), T.adopt(y), T.adopt(m)
            self.same(T.composite(tx, ty, tm), P.composite(x, y, m))
            self.same(T.over(tx, ty), P.over(x, y))
            self.same(T.putalpha(tx, tm), P.putalpha(x.copy(), m))
            self.same(T.alpha(tx), P.alpha(x))
            self.same(T.premultiplied_blur(tx, 2.7), P.premultiplied_blur(x, 2.7))

    def test_radial(self):
        for args, want in zip(self.RADIALS, self.radials, strict=True):
            self.same(self.ops.radial(*args), want)

    def test_downsample_and_unsharp(self):
        master = self.pil.gaussian_blur(
            make_icons.Image.frombytes(
                "RGBA", (256, 256), numpy.random.default_rng(1).integers(0, 256, (256, 256, 4), numpy.uint8).tobytes()
            ),
            3.0,
        )
        t = self.ops.adopt(master)
        for size in (128, 90, 70, 16):
            got = self.ops.finish_button(t, size)
            self.assertEqual(got.tobytes(), make_icons.finish_button(master, size).tobytes(), size)


@NEEDS_TORCH
class TorchIcons(unittest.TestCase):
    """The real icons: the torch path draws what the Pillow path draws (the contract asks SSIM >= 0.999;
    the emulation is exact, so the bytes are asserted equal and the SSIM is checked too). Pillow draws
    first; the GPU turn is held only while torch draws."""

    BUTTON = make_icons.BUTTON_ICONS[6]  # intensity_moderate: halos, bars, glows, strokes

    @classmethod
    def setUpClass(cls):
        jobs = make_icons.COMPOSER_ICONS if CUDA else make_icons.COMPOSER_ICONS[:1]
        cls.pil_composer = []
        for job in jobs:
            master, icon = make_icons.render_one(job)
            cls.pil_composer += [("%s_%d master" % (job[1], job[2]), master), ("%s_%d" % (job[1], job[2]), icon)]
        cls.pil_button = make_icons.render_button(cls.BUTTON) if CUDA else None
        cls.device = take_gpu()
        try:
            ops = make_icons.TorchOps(TORCH, cls.device)
            if cls.device != "cuda":  # torch on the CPU: one Composer icon (the rest take seconds each)
                jobs, cls.pil_composer = jobs[:1], cls.pil_composer[:2]
            cls.torch_composer, cls.torch_button = [], None
            with drawing_with(ops):
                for job in jobs:
                    cls.torch_composer += list(make_icons.render_one(job))
                if cls.device == "cuda":
                    cls.torch_button = make_icons.render_button(cls.BUTTON)
        finally:
            make_icons.give_back_gpu()

    def compare(self, pil_icons, torch_icons):
        for (label, a), b in zip(pil_icons, torch_icons, strict=True):
            self.assertEqual(a.tobytes(), b.tobytes(), label)
        measures, _how = make_icons.compare_images([(a, b) for (_l, a), b in zip(pil_icons, torch_icons, strict=True)])
        for (label, _a), m in zip(pil_icons, measures, strict=True):
            self.assertGreaterEqual(m["ssim"], 0.999, label)
            self.assertEqual(m["max_abs"], 0, label)

    def test_composer_icons(self):
        self.compare(self.pil_composer, self.torch_composer)

    def test_a_button_design(self):
        if self.torch_button is None:
            self.skipTest("the 2048 px button masters take minutes in torch on the CPU")
        labels = ["%s_%d" % (self.BUTTON[0][0], s) for s in make_icons.BUTTON_SIZES]
        self.compare(list(zip(labels, self.pil_button, strict=True)), self.torch_button)


if __name__ == "__main__":
    unittest.main()
