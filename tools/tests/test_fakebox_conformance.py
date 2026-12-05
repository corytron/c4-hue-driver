"""The conformance probe (tools/fakebox/conformance.py) against the Python fake box (#547).

The probe settles docs/syncbox-behaviour.md's rules against a real box; here it runs against the fake
of tools/fakebox/server.py, which keeps those rules, so every rule the probe checks must read
"confirmed", and a fake answer altered on purpose must read "contradicted". The hands-on steps run
too, the owner's physical actions played by the fake's events (a source's CEC and link, a cable, the
bridge's link, a restart). The probe trusts the fake's CA (its --cafile test option) instead of
Signify's root.

Also: what the probe writes holds no box id, address, name or token (the fake's box id and address
here are not the placeholders, so the redaction is seen to work); the restore brings the box back;
the identity check refuses another CA and another box; plan_restore, the redactor, and §16 of the
behaviour document against the probe's checks and steps.

Nothing leaves 127.0.0.1; ports are picked free; files go to temporary folders. Without the fake
(tools/fakebox/server.py) or the openssl command the probe tests skip with that reason.

Step 6, the resync probe of docs/syncbox-resync-design.md section 13 (#586): the pure parts (specs, the flaps
of a record, the replay at every phase offset, the decisions of 13.4), the pending-restore file and the signals
(in this process, and as a real subprocess killed with SIGTERM, SIGHUP and SIGKILL), phase no-hands (phase 0 and
Q4, Q5, Q7 under each of the fake's options), visit 1 (with the restart trial and the bridge recorder beside the
box) and visit 2, the owner's triggers played by the fake's events (resync, signal, app_stop), and that nothing
written holds a token, an id, an address, a name or the bridge key.

#602 (docs/syncbox-awake-design.md section 14): the restore leaves the box awake on its wired input with a
picture (the cure's sleep and wake there when it has none, never asleep, every behavior key at its first value,
the wired input's linkAutoSync held through the restore's wake), the power-save check leaves the box seated on
its input, and the opt-in measurements AM6, AM8, AM13, AM24, AM25, AM30, AM31 and AM32 run against the fake.
Until the fake has the stuck input of SB132 itself (agent G's option), the class Stuck plays it on the fake:
after a sleep while awake on input A, an input selected later stays dark while the box is awake, until the box
sleeps while awake on it and wakes there (SB138); an input that had a picture since the last wake keeps it.

Run: python3 -m unittest discover -s tools/tests -p test_fakebox_conformance.py -v
"""

import json
import os
import queue
import re
import shutil
import signal
import stat
import subprocess
import sys
import tempfile
import threading
import time
import unittest
from unittest import mock

HERE = os.path.dirname(os.path.abspath(__file__))
TOOLS = os.path.dirname(HERE)
ROOT = os.path.dirname(TOOLS)
sys.path.insert(0, TOOLS)
sys.path.insert(0, HERE)

import test_fakebox_recorder as recorder_tests  # noqa: E402
from fakebox import conformance  # noqa: E402

try:
    from fakebox import ca, model, server  # noqa: E402
except ImportError as error:  # agent F1's or F2's modules are not there yet
    ca = model = server = None
    FAKE_MISSING = "tools/fakebox/server.py, model.py or ca.py cannot be imported yet: %s" % error
else:
    FAKE_MISSING = None if shutil.which("openssl") else "the openssl command is not installed"

SCRIPT = os.path.join(TOOLS, "fakebox", "conformance.py")
BEHAVIOUR = os.path.join(ROOT, "docs", "syncbox-behaviour.md")
BOX_ID = "ABCDEF012345"  # not a placeholder: nothing written may hold it
ADDRESS = "192.168.1.77"  # the device.ipAddress the fake reports; never written either
# The cure's numbers (7.4) shrunk: the restore's cure takes a fraction of a second here.
CURE_FAST = {"sleep_s": 0.02, "step_s": 1.0, "start_s": 0.02, "wait_s": 0.5, "picture_s": 0.3, "tries": 2}
FAST = {
    "settle_s": 1.0, "steady_s": 0.0, "poll_s": 0.01, "hands_wait_s": 5.0, "restart_silence_s": (0.3, 20.0),
    "cure": CURE_FAST,
}  # fmt: skip
# The measurements' numbers (section 14) shrunk the same way.
MEASURE_FAST = {
    "every_s": 0.01, "away_s": 0.02, "asleep_s": 0.05, "stuck_s": 0.3, "readback_s": 0.05, "autosync_s": 0.3,
    "idle_s": 0.3, "room_s": 0.3, "at_risk_s": 0.15, "restart_s": 20.0,
}  # fmt: skip
# What the fake cannot show: SB97 needs a standalone box; the rest are the rules no check covers.
EXPECT_NOT_CHECKED = {"SB97"}
HANDS_RULES = {"SB56", "SB63", "SB70", "SB71", "SB72", "SB73", "SB74", "SB78", "SB82", "SB91", "SB93", "SB120"}

CERTS = None


def setUpModule():
    global CERTS
    if FAKE_MISSING:
        return
    CERTS = tempfile.mkdtemp(prefix="conformance-certs-")
    ca.ensure_ca(CERTS)
    recorder_tests.CERTS = CERTS  # the fake bridge of the recorder's tests uses the same fake CA


def tearDownModule():
    if CERTS:
        shutil.rmtree(CERTS, ignore_errors=True)


def start_fake(fixture="HSB2", box_id=BOX_ID, time_scale=20.0):
    box = server.make_box(fixture, box_id, fixtures=model.load_fixtures(), time_scale=time_scale, address=ADDRESS)
    fake = server.BoxServer(box, port=0, cert_base=CERTS, log=lambda *_: None)
    fake.start()
    return fake


def client_for(fake):
    return conformance.BoxClient("127.0.0.1", fake.port, cafile=ca.ensure_ca(CERTS), pace_s=0.0, timeout_s=5.0)


def press(fake):
    return lambda _which: fake.call(lambda box: box.event("button"))


class Quiet:
    """A log that keeps every line (to search for secrets) and prints nothing."""

    def __init__(self):
        self.lines = []

    def __call__(self, text):
        self.lines.append(str(text))

    @property
    def text(self):
        return "\n".join(self.lines)


def files_under(folder):
    for base, _, names in os.walk(folder):
        for name in names:
            yield os.path.join(base, name)


@unittest.skipIf(FAKE_MISSING, FAKE_MISSING or "")
class TestAgainstTheFake(unittest.TestCase):
    """register --twice, run, the four hands-on steps and forget, on one fake HSB2."""

    def setUp(self):
        self.tmp = tempfile.mkdtemp(prefix="conformance-")
        self.addCleanup(shutil.rmtree, self.tmp, True)
        self.out = os.path.join(self.tmp, "out")
        self.store = conformance.Store(os.path.join(self.tmp, "cfg", "probe.json"))
        self.fake = start_fake()
        self.addCleanup(self.fake.stop)
        self.log = Quiet()

    def events(self, step, phase):
        """The owner's physical action of each hands-on step, as the fake's events."""
        plays = {
            (2, "off"): [("signal", {"input": "input1", "status": "plugged"})],
            (2, "on"): [
                ("cec_active_source", {"input": "input1"}),
                ("signal", {"input": "input1", "status": "linked"}),
            ],
            (3, "out"): [("signal", {"input": "input1", "status": "unplugged"})],
            (3, "in"): [("hotplug", {"input": "input1"}), ("signal", {"input": "input1", "status": "linked"})],
            (4, "pull"): [("bridge", {"state": "disconnected"})],
            (4, "plug"): [("bridge", {"state": "connected"})],
            (5, "restart"): [("reboot", {})],
        }
        for name, args in plays[(step, phase)]:
            self.fake.call(lambda box, n=name, a=args: box.event(n, **a))

    def test_every_check_confirms_and_the_box_is_restored(self):
        start = self.fake.call(lambda box: box.state())
        conformance.register(
            client_for(self.fake), self.store, twice=True, wait_s=2.0, every_s=0.01, log=self.log,
            on_wait=press(self.fake), out_dir=self.out,
        )  # fmt: skip
        entry = self.store.box(BOX_ID)
        self.assertTrue(entry and entry.get("token") and entry["second"].get("token"), "two registrations stored")
        tokens = [entry["token"], entry["second"]["token"]]
        self.assertEqual(0o600, stat.S_IMODE(os.stat(self.store.path).st_mode))
        self.assertEqual(0o700, stat.S_IMODE(os.stat(os.path.dirname(self.store.path)).st_mode))

        code, final, run = conformance.run_probe(
            client_for(self.fake), self.store, out_dir=self.out, log=self.log, **FAST
        )
        self.assertEqual(0, code, self.log.text)
        checked = set()
        for _, _, rules, _ in conformance.CHECKS:
            checked |= set(rules)
        checked |= {"SB3", "SB4", "SB8", "SB10", "SB11", "SB90", "SB113"}
        verdicts = run.v.items
        wrong = {
            r: [e["detail"] for e in verdicts.get(r, ())]
            for r in sorted(checked - EXPECT_NOT_CHECKED)
            if conformance.combine(verdicts.get(r, [])) != "confirmed"
        }
        self.assertEqual({}, wrong, "rules the run did not confirm on the fake")
        self.assertEqual("not checked", final["SB97"])
        # The restore: what the probe changed reads as before.
        now = self.fake.call(lambda box: box.state())
        self.assertEqual([], conformance.restore_diff(start, now))
        self.assertNotIn("second", self.store.box(BOX_ID), "the second registration was deleted by SB86's check")

        for step in (2, 3, 4, 5):
            code, items, _ = conformance.hands_probe(
                client_for(self.fake), self.store, step, out_dir=self.out, log=self.log,
                on_prompt=self.events, **FAST,
            )  # fmt: skip
            self.assertEqual(0, code, "step %d\n%s" % (step, self.log.text))
            bad = {r: e for r, e in items.items() if conformance.combine(e) != "confirmed"}
            self.assertEqual({}, bad, "hands-on step %d" % step)
        now = self.fake.call(lambda box: box.state())
        self.assertEqual([], conformance.restore_diff(start, now))

        path, final = conformance.write_report(self.out)
        unsettled = sorted(r for r in HANDS_RULES if final.get(r) != "confirmed")
        self.assertEqual([], unsettled, "hands-on rules not confirmed")
        contradicted = sorted(r for r, v in final.items() if v == "contradicted")
        self.assertEqual([], contradicted)
        with open(path, encoding="utf-8") as handle:
            report = handle.read()
        self.assertIn("| SB2 | yes | confirmed |", report)

        # Nothing written or printed holds a token, the box's id or address, or a name of the house.
        secrets = tokens + [BOX_ID, BOX_ID.lower(), ADDRESS, "127.0.0.1", "Living Room Sync Box", "Apple TV"]
        for name in files_under(self.out):
            with open(name, encoding="utf-8") as handle:
                text = handle.read()
            for secret in secrets:
                self.assertNotIn(secret, text, "%s holds %r" % (name, secret[:6]))
        for token in tokens:
            self.assertNotIn(token, self.log.text)
        fixtures = os.listdir(os.path.join(self.out, "fixtures"))
        for name in ("device_unkeyed.json", "device.json", "errors.json", "registrations.json", "state_start.json"):
            self.assertIn(name, fixtures)
        with open(os.path.join(self.out, "fixtures", "state_start.json"), encoding="utf-8") as handle:
            state = json.load(handle)
        self.assertEqual("0A1B2C3D4E5F", state["device"]["uniqueId"])
        self.assertEqual("10.0.2.150", state["device"]["ipAddress"])

        # forget through the command line, under python3 -I.
        result = subprocess.run(
            [sys.executable, "-I", SCRIPT, "forget", "--address", "127.0.0.1:%d" % self.fake.port,
             "--cafile", ca.ensure_ca(CERTS), "--probe-file", self.store.path, "--out", self.out, "--pace-ms", "0"],
            capture_output=True, text=True, timeout=60, check=False,
        )  # fmt: skip
        self.assertEqual(0, result.returncode, result.stdout + result.stderr)
        for token in tokens:
            self.assertNotIn(token, result.stdout + result.stderr)
        self.assertFalse(os.path.exists(self.store.path))
        regs = self.fake.call(lambda box: box.state()["registrations"])
        self.assertEqual(["1"], sorted(regs), "only the Hue Sync app's registration is left")


@unittest.skipIf(FAKE_MISSING, FAKE_MISSING or "")
class TestContradictionsAndIdentity(unittest.TestCase):
    """An altered fake reads contradicted; another CA or another box stops the probe."""

    def setUp(self):
        self.tmp = tempfile.mkdtemp(prefix="conformance-")
        self.addCleanup(shutil.rmtree, self.tmp, True)
        self.out = os.path.join(self.tmp, "out")
        self.store = conformance.Store(os.path.join(self.tmp, "probe.json"))
        self.fake = start_fake()
        self.addCleanup(self.fake.stop)
        self.log = Quiet()
        conformance.register(
            client_for(self.fake), self.store, wait_s=2.0, every_s=0.01, log=self.log, on_wait=press(self.fake),
            out_dir=self.out,
        )  # fmt: skip

    def test_an_altered_answer_reads_contradicted(self):
        box = self.fake.box
        real = box.request

        def altered(method, path, headers=None, body=None):
            if method == "GET" and str(path).endswith("/nothing"):
                return 404, {"code": 99, "message": "Elsewhere"}
            if method == "PUT" and str(path).endswith("/execution") and body in (b"{}", "{}"):
                return 200, {}
            return real(method, path, headers, body)

        box.request = altered
        code, final, run = conformance.run_probe(
            client_for(self.fake), self.store, only=["SB2", "SB17"], out_dir=self.out, log=self.log, **FAST
        )
        self.assertEqual(0, code)
        self.assertEqual("contradicted", final["SB2"])
        self.assertEqual("contradicted", final["SB17"])
        details = " ".join(e["detail"] for e in run.v.items["SB2"] if e["verdict"] == "contradicted")
        self.assertIn('"code":99', details)
        self.assertEqual("confirmed", conformance.combine(run.v.items["SB10"]))
        self.assertNotIn("SB42", run.v.items, "--only leaves the other checks out")

    def test_another_ca_stops_the_probe_before_any_token(self):
        self.fake.faults.add("wrong_cert")
        with self.assertRaisesRegex(conformance.ProbeError, "does not chain"):
            conformance.run_probe(client_for(self.fake), self.store, out_dir=self.out, log=self.log, **FAST)

    def test_another_box_at_the_address_stops_the_probe(self):
        self.fake.faults.add("other_id")
        with self.assertRaisesRegex(conformance.ProbeError, "another box"):
            conformance.run_probe(client_for(self.fake), self.store, out_dir=self.out, log=self.log, **FAST)
        self.assertFalse(any(e.get("keyed") for e in self.fake.recent(50) if e.get("path") != "/api/v1/registrations"))

    def test_the_guard_refuses_what_is_never_sent(self):
        run = conformance.Run(client_for(self.fake), self.store, out_dir=self.out, log=self.log)
        run.identify()
        run.begin()
        for method, path, body in (
            ("PUT", "/hue", {"bridgeUniqueId": "x", "username": "y", "clientKey": "z"}),
            ("PUT", "/device", {"action": "doSoftwareRestart"}),
            ("PUT", "/device", {"update": {"autoUpdateEnabled": False}}),
            ("PUT", "/ir/scan", {"active": True}),
            ("POST", "/presets", {"name": "x"}),
            ("DELETE", "/registrations/1", None),
            ("PUT", "/behavior", {"hpdOutputEnableMs": 1}),
            ("PUT", "/behavior", {"input1": {"hdrMode": 1}}),
        ):
            with self.subTest(method=method, path=path):
                before = self.fake.recent(1)
                with self.assertRaisesRegex(conformance.ProbeError, "guard"):
                    run.req(method, path, body)
                self.assertEqual(before, self.fake.recent(1), "nothing reached the box")


class TestPieces(unittest.TestCase):
    """The probe's pure parts."""

    def test_plan_restore_brings_back_mode_input_and_last_sync_modes(self):
        inputs = ["input1", "input2"]

        def state(mode, source, last, l1, l2):
            return {
                "execution": {"mode": mode, "hdmiSource": source, "lastSyncMode": last},
                "hdmi": {"input1": {"lastSyncMode": l1}, "input2": {"lastSyncMode": l2}},
            }

        snap = state("video", "input1", "video", "video", "game")
        self.assertEqual(
            [{"hdmiSource": "input2", "mode": "game"}, {"hdmiSource": "input1", "mode": "video"}],
            conformance.plan_restore(snap, state("passthrough", "input1", "music", "music", "video"), inputs),
        )
        # #602: a snapshot in powersave comes back awake (passthrough), and a box asleep is woken first, alone.
        snap = state("powersave", "input2", "video", "video", "game")
        plan = conformance.plan_restore(snap, state("game", "input1", "game", "game", "game"), inputs)
        self.assertEqual([{"mode": "video"}, {"mode": "passthrough"}, {"hdmiSource": "input2"}], plan)
        self.assertEqual([{"hdmiActive": True}], conformance.plan_restore(snap, snap, inputs))
        moved = state("passthrough", "input2", "video", "video", "game")
        self.assertEqual([], conformance.plan_restore(snap, moved, inputs))
        asleep = state("powersave", "input1", "video", "video", "game")
        self.assertEqual(
            [{"hdmiActive": True}, {"hdmiSource": "input2"}], conformance.plan_restore(snap, asleep, inputs)
        )
        # The wired input, when named, is where the box ends: syncing there in the snapshot's mode.
        snap = state("video", "input2", "video", "video", "video")
        self.assertEqual(
            [{"hdmiActive": True}, {"hdmiSource": "input1", "mode": "video"}],
            conformance.plan_restore(snap, state("powersave", "input2", "video", "video", "video"), inputs, "input1"),
        )
        for plan in (conformance.plan_restore(s, n, inputs, wired=w) for s, n, w in (
            (state("powersave", "input1", "game", "game", "game"), state("music", "input2", "music", "music", "music"),
             None),
            (state("powersave", "input2", "video", "game", "video"), asleep, "input1"),
        )):  # fmt: skip
            self.assertNotIn({"mode": "powersave"}, plan, "the restore never puts the box to sleep")
            for body in plan:
                if "hdmiActive" in body:
                    self.assertEqual({"hdmiActive": True}, body, "a wake goes alone (AR2)")

    def test_the_restore_target_is_the_snapshot_at_rest_awake_on_its_wired_input(self):
        snap = {
            "execution": {"mode": "powersave", "hdmiActive": False, "syncActive": False, "hdmiSource": "input2"},
            "hdmi": {"input1": {"lastSyncMode": "game"}, "input2": {"lastSyncMode": "video"}},
        }
        target = conformance.restore_target(snap)
        self.assertEqual(
            {"mode": "passthrough", "hdmiActive": True, "syncActive": False, "hdmiSource": "input2"},
            target["execution"],
        )
        self.assertEqual("powersave", snap["execution"]["mode"], "the snapshot itself is left alone")
        self.assertEqual("input1", conformance.restore_target(snap, "input1")["execution"]["hdmiSource"])
        syncing = {"execution": {"mode": "video", "hdmiSource": "input2"}, "hdmi": snap["hdmi"]}
        self.assertEqual("video", conformance.restore_target(syncing, "input1")["hdmi"]["input1"]["lastSyncMode"])
        awake = {
            "execution": {"mode": "passthrough", "hdmiActive": True, "syncActive": False, "hdmiSource": "input2"},
            "hdmi": snap["hdmi"],
        }
        self.assertEqual([], conformance.restore_diff(snap, awake))
        self.assertEqual(
            [("execution.mode", "powersave", "passthrough"), ("execution.hdmiActive", False, True)],
            conformance.restore_diff(snap, awake, rest_awake=False),
        )
        self.assertEqual(
            [("execution.hdmiSource", "input1", "input2")], conformance.restore_diff(snap, awake, wired="input1")
        )

    def test_the_picture_is_read_as_the_driver_reads_it(self):
        def st(specs, video, mode="video", source="input1"):
            return {"execution": {"mode": mode, "hdmiSource": source},
                    "hdmi": {"contentSpecs": specs, "videoSyncSupported": video}}  # fmt: skip

        p = conformance.picture_of
        self.assertIs(True, p(st("3840 x 2160 @ 60000 - HDR10", True)))
        self.assertIs(False, p(st("", False)))
        self.assertIs(False, p(st("0 x 0 @ 0 - SDR", False)), "AF4: the house box's no signal")
        self.assertIs(False, p(st("3840 x 2160 @ 60000 - HDR10", True, mode="powersave")))
        self.assertIs(False, p(st("3840 x 2160 @ 60000 - HDR10", True), "input2"), "on another input")
        self.assertIs(True, p(st("3840 x 2160 @ 60000 - HDR10", True), "input1"))
        self.assertIsNone(p({"execution": {"mode": "video"}, "hdmi": {}}), "a box that does not say")
        self.assertIsNone(p(st("3840 x 2160 @ 60000 - HDR10", False)), "specs without the flag")
        self.assertIsNone(p(None))

    def test_the_redactor_replaces_ids_addresses_names_and_secrets(self):
        r = conformance.Redactor()
        r.learn(
            {
                "device": {"uniqueId": "AB12CD000000", "ipAddress": "192.168.4.20", "name": "Den Box",
                           "wifi": {"ssid": "HomeNet5"}},
                "hue": {"bridgeUniqueId": "ab12cdfffe000000", "bridgeIpAddress": "192.168.4.2",
                        "groups": {"11111111-2222-4333-8444-555555555555": {"name": "Den TV"}}},
                "hdmi": {"input1": {"name": "Shield"}, "output": {"name": "OLED"}},
                "registrations": {"3": {"appName": "HomeHub", "instanceName": "Kitchen iPad"}},
            },
            address="192.168.4.20",
        )  # fmt: skip
        r.secret("SECRET-TOKEN-VALUE")
        text = r.text("box AB12CD000000 at 192.168.4.20 (bridge 192.168.4.2, ab12cdfffe000000), Den Box, "
                      "Den TV, Shield, SECRET-TOKEN-VALUE, 11111111-2222-4333-8444-555555555555, "
                      "198.51.100.77")  # fmt: skip
        for gone in ("AB12CD000000", "192.168.4.20", "192.168.4.2", "ab12cdfffe000000", "Den Box", "Den TV",
                     "Shield", "SECRET-TOKEN-VALUE", "11111111-2222", "198.51.100.77"):  # fmt: skip
            self.assertNotIn(gone, text)
        for placeholder in ("0A1B2C3D4E5F", "10.0.2.150", "10.0.2.143", "001788fffe123abc", "<redacted>"):
            self.assertIn(placeholder, text)
        body = r.json(
            {"accessToken": "abc", "clientKey": "k", "registrations": {"3": {"appName": "HomeHub",
             "instanceName": "Kitchen iPad"}}, "name": "Unknown Name", "wifi": {"ssid": "HomeNet5"}}
        )  # fmt: skip
        self.assertEqual("<redacted>", body["accessToken"])
        self.assertEqual("<redacted>", body["clientKey"])
        self.assertNotIn("HomeHub", json.dumps(body))
        self.assertNotIn("Kitchen iPad", json.dumps(body))
        self.assertEqual("Name", body["name"])
        self.assertEqual("ExampleNet", body["wifi"]["ssid"])

    def test_split_address_combine_and_cycle(self):
        self.assertEqual(("10.0.2.150", 443), conformance.split_address("10.0.2.150"))
        self.assertEqual(("127.0.0.1", 8450), conformance.split_address("127.0.0.1:8450"))
        self.assertEqual(("10.0.2.150", 8443), conformance.split_address("10.0.2.150", 8443))
        c = conformance.combine
        self.assertEqual("contradicted", c([{"verdict": "confirmed"}, {"verdict": "contradicted"}]))
        self.assertEqual("confirmed", c([{"verdict": "not checked"}, {"verdict": "confirmed"}]))
        self.assertEqual("not checked", c([]))
        self.assertEqual("music", conformance.cycle(conformance.SYNC_CYCLE, "video", "next"))
        self.assertEqual("game", conformance.cycle(conformance.SYNC_CYCLE, "video", "previous"))

    def test_store_keeps_tokens_private_and_removes_the_file_when_empty(self):
        with tempfile.TemporaryDirectory() as tmp:
            store = conformance.Store(os.path.join(tmp, "cfg", "probe.json"))
            store.put("0A1B2C3D4E5F", {"registration": "7", "token": "TEST-TOKEN-NOT-REAL"})
            self.assertEqual(0o600, stat.S_IMODE(os.stat(store.path).st_mode))
            self.assertEqual("7", store.box("0A1B2C3D4E5F")["registration"])
            store.put("0A1B2C3D4E5F", None)
            self.assertFalse(os.path.exists(store.path))

    def test_the_command_line_runs_under_python_isolated(self):
        result = subprocess.run([sys.executable, "-I", SCRIPT, "--help"], capture_output=True, text=True, check=False)
        self.assertEqual(0, result.returncode, result.stderr)
        self.assertIn("VISIBLE CHANGES", result.stdout)
        result = subprocess.run([sys.executable, "-I", SCRIPT, "hands", "--list"], capture_output=True, text=True,
                                check=False)  # fmt: skip
        self.assertEqual(0, result.returncode, result.stderr)
        self.assertEqual(len(conformance.HANDS_STEPS), len(result.stdout.strip().splitlines()))

    def test_a_cafile_that_is_missing_is_refused(self):
        with self.assertRaises(conformance.ProbeError):
            conformance.pinned_context("/nonexistent/hsb_ca.pem")
        conformance.pinned_context(os.path.join(ROOT, "src", "hue_syncbox", "certs", "hsb_ca.pem"))


# -- step 6: the resync probe (#586) -------------------------------------------------------------------

# The contract's numbers, shrunk so that a visit takes seconds: the record every 25 ms, a trigger 0.9 s, the
# restart trial's delays 20 to 250 ms, the flip, late and recovery times in the same proportion.
RESYNC_FAST = {
    "record_ms": 25, "slow_ms": 400, "backoff_ms": 50, "phase0_s": 0.4, "window_s": 0.5, "ready_s": 0.1,
    "lead_s": 0.0, "trial_delays_s": (0.02, 0.06, 0.1, 0.15, 0.2), "late_s": 0.4, "flip_s": 0.2,
    "recover_s": 0.5, "ensure_s": 3.0, "q4_watch_s": 0.25, "q4_asleep_s": 0.2, "q5_runs": 4, "q5_gap_s": 0.02,
    "q5_look_s": 0.08, "q5_free_s": 1.5, "cadences_s": (0.1, 0.25), "hold_s": 0.05, "horizon_s": 0.3,
    "poller_window_s": 0.5, "quiet_s": 0.5,
}  # fmt: skip
HAS_RESYNC = hasattr(model.Box, "_ev_resync") if model else False
NO_RESYNC = "tools/fakebox/model.py has no resync event yet (agent F's SB123)"
DV = "3840 x 2160 @ 24000 - DolbyVision"
SDR = "3840 x 2160 @ 60000 - HDR10"
AREA0 = "6a7b8c9d-0000-4000-8000-0000000ea001"  # the fake HSB2's area


def synthetic_row(t, *, sync=True, source="linked", output="linked", specs=SDR, mode=None, conn="streaming", **extra):
    """A row of a record, as BoxRecord makes it, for the pure tests."""
    mode = mode or ("video" if sync else "passthrough")
    row = {
        "t": t, "rt": 20.0, "ok": True, "mode": mode, "sync": sync, "active": True, "source": "input1",
        "last": "video", "bright": 100, "modes": {"video": {"intensity": "high"}}, "in": source, "out": output,
        "specs": specs, "conn": conn, "area": {"active": sync, "owner": None}, "own": int(t * 1000), "others": {},
        "shared": False,
    }  # fmt: skip
    row.update(extra)
    return row


def flap_rows(*, flap=(3.0, 4.0), back_at=None, end=5.0, until=9.0, after_specs=DV, step=0.5, steady=False):
    """Rows every `step` s: syncing; a flap of the link from flap[0] to flap[1] (sync off, port plugged, no
    specs); the link back from flap[1] on with `after_specs`; syncing again at `end` (None: never)."""
    rows, t = [], 0.0
    while t <= until + 1e-9:
        if t < flap[0]:
            rows.append(synthetic_row(t))
        elif t < flap[1] and not steady:
            rows.append(synthetic_row(t, sync=False, source="plugged", specs=""))
        elif end is None or t < end:
            rows.append(synthetic_row(t, sync=False, specs=after_specs if not steady else SDR))
        else:
            rows.append(synthetic_row(t, specs=after_specs if not steady else SDR))
        t += step
    return rows


class Player:
    """The owner's triggers as the fake's events: a script of (delay s, event, args), run on a thread."""

    def __init__(self, fake):
        self.fake, self.threads = fake, []

    def play(self, plays):
        def run():
            for delay, name, args in plays:
                time.sleep(delay)
                try:
                    self.fake.call(lambda box, n=name, a=args: box.event(n, **a))
                except (ValueError, OSError):
                    return

        thread = threading.Thread(target=run, daemon=True)
        thread.start()
        self.threads.append(thread)

    def join(self):
        for thread in self.threads:
            thread.join(5)


def resync(delay=0.05, **args):
    """A resync of the selected input that lasts 0.15 s of the test's time (6000 box ms at time scale 40)."""
    return (delay, "resync", dict({"down_ms": 6000}, **args))


def visit1_script(player):
    plays = {
        "trigger:screensaver_start:0": [resync()],
        "trigger:screensaver_end:0": [resync()],
        "trigger:format:0": [resync(specs=DV)],
        "trigger:format:1": [resync(specs=SDR)],
        "trigger:frame_rate:0": [resync(specs=DV)],
        "trigger:frame_rate:1": [resync(delay=0.1, ports="output")],  # the output alone, after the flap is over
        "trigger:receiver:0": [resync(ports="input")],
        "trigger:receiver:1": [resync(delay=0.15, ports="input")],
        "trigger:source_asleep:0": [(0.05, "signal", {"input": "input1", "status": "plugged"})],
        "trigger:source_asleep:1": [(0.05, "signal", {"input": "input1", "status": "linked"})],
        "trigger:app_stop:0": [(0.05, "app_stop", {})],
    }
    return lambda _step, phase: player.play(plays[phase]) if phase in plays else None


def visit2_script(player):
    plays = {
        "trigger:screensaver_start:0": [resync(heals="flag")],
        "trigger:screensaver_end:0": [resync(heals="flag")],
        "trigger:format_1:0": [resync(specs=DV, heals="flag")],
        "trigger:format_1:1": [resync(specs=SDR, heals="flag")],
        "trigger:format_2:0": [resync(specs=DV, heals="flag")],
        "trigger:format_2:1": [resync(specs=SDR, heals="flag")],
    }
    return lambda _step, phase: player.play(plays[phase]) if phase in plays else None


class TestResyncPieces(unittest.TestCase):
    """The pure parts of step 6: nothing here talks to a box."""

    def test_specs_are_read_as_size_whole_hertz_and_range(self):
        of = conformance.specs_of
        self.assertEqual("none", of(""))
        self.assertEqual("none", of("   "))
        self.assertEqual("none", of("0 x 0 @ 0 - SDR"))
        self.assertEqual("none", of("0 x 0 @ 0"))
        self.assertIsNone(of(None))
        self.assertIsNone(of("a picture"))
        self.assertEqual((3840, 2160, 60, "hdr"), of("3840 x 2160 @ 60000 - HDR10"))
        self.assertEqual((3840, 2160, 60, "sdr"), of("3840 x 2160 @ 59940 - SDR"))
        self.assertEqual((1920, 1080, 24, "dv"), of("1920 x 1080 @ 23976 - Dolby Vision"))
        self.assertEqual((1920, 1080, 24, "dv"), of("1920 x 1080 @ 24 - DV"))
        self.assertEqual(of("3840 x 2160 @ 60000 - HDR10"), of("3840 x 2160 @ 60000 - HLG"), "HDR is one kind")
        self.assertNotEqual(of("3840 x 2160 @ 60000 - SDR"), of("3840 x 2160 @ 24000 - SDR"))

    def test_a_flap_the_box_healed(self):
        rows = flap_rows(end=5.0)
        (ep,) = conformance.episodes(rows, [], "in_line")
        self.assertEqual((3.0, 5.0, 2.0), (ep["start"], ep["end"], ep["duration_s"]))
        self.assertTrue(ep["input_lost"] and ep["link_lost"] and not ep["output_lost"])
        self.assertEqual(["plugged"], ep["down_status"])
        self.assertEqual(["passthrough"], ep["modes"])
        self.assertFalse(ep["powersave"])
        self.assertEqual(4.0, ep["link_back"])
        self.assertTrue(ep["specs_changed"])
        self.assertEqual("link+specs", ep["evidence"])
        self.assertEqual(("box", None, 1.0), (ep["healed_by"], ep["probe_start"], ep["heal_after_link_s"]))
        self.assertTrue(ep["numbers_kept"] and ep["last_kept"] and ep["stream_stopped"])
        self.assertEqual([""], ep["specs_down"])
        compact = conformance._compact(ep)
        self.assertNotIn("before", compact)
        self.assertEqual(2.0, compact["flap_s"])
        json.dumps(compact)  # nothing but plain data

    def test_a_flap_the_probe_ended_and_one_still_open(self):
        marks = [{"t": 4.2, "kind": "write", "method": "PUT", "path": "/execution", "body": {"syncActive": True}}]
        (ep,) = conformance.episodes(flap_rows(end=4.5), marks, "in_line")
        self.assertEqual(("probe", 4.2), (ep["healed_by"], ep["probe_start"]))
        self.assertNotIn("heal_after_link_s", ep)
        self.assertEqual(1.0, conformance._compact(ep)["flap_s"], "the flap ends where the link read linked")
        stop = {"t": 4.2, "kind": "write", "method": "PUT", "path": "/execution", "body": {"syncActive": False}}
        (ep,) = conformance.episodes(flap_rows(end=4.5), [stop], "in_line")
        self.assertEqual("box", ep["healed_by"], "a write that stops is not a start")
        (open_ep,) = conformance.episodes(flap_rows(end=None), [], "in_line")
        self.assertTrue(open_ep["open"] and open_ep["end"] is None and open_ep["healed_by"] is None)

    def test_a_stop_with_the_link_steady_has_no_evidence(self):
        (ep,) = conformance.episodes(flap_rows(steady=True, end=7.0), [], "in_line")
        self.assertFalse(ep["link_lost"] or ep["specs_changed"] or ep["conn_lost"])
        self.assertIsNone(ep["evidence"])
        self.assertIsNone(conformance._compact(ep)["flap_s"], "a person's stop is not a flap")

    def test_the_output_counts_unless_the_box_is_on_a_second_output(self):
        rows = []
        for i in range(12):
            t = i * 0.5
            if 2.0 <= t < 3.5:
                rows.append(synthetic_row(t, sync=False, output="plugged"))
            else:
                rows.append(synthetic_row(t))
        (ep,) = conformance.episodes(rows, [], "in_line")
        self.assertTrue(ep["output_lost"] and not ep["input_lost"] and ep["link_lost"])
        self.assertEqual([], conformance.episodes([dict(r, sync=True) for r in rows], [], "second_output"))
        self.assertEqual("second_output", conformance.wiring_of({"behavior": {"soloMode": 1}}))
        self.assertEqual("in_line", conformance.wiring_of({"behavior": {"soloMode": 0}}))

    def test_a_bridge_link_lost_is_evidence_and_powersave_is_seen(self):
        rows = [synthetic_row(t * 0.5) for t in range(4)]
        rows += [synthetic_row(2.0 + t * 0.5, sync=False, conn="connecting", mode="powersave") for t in range(2)]
        rows += [synthetic_row(3.0 + t * 0.5) for t in range(4)]
        (ep,) = conformance.episodes(rows, [], "in_line")
        self.assertTrue(ep["conn_lost"] and ep["powersave"])
        self.assertEqual("link", ep["evidence"])

    def test_the_replay_at_every_phase_offset(self):
        cfg = dict(conformance.RESYNC_DEFAULTS)  # the contract's cadences 2 s and 5 s, the 1 s fast read
        rows = flap_rows(flap=(3.0, 4.0), end=None, until=30.0, after_specs=SDR)  # the link back, same specs, no sync
        eps = conformance.episodes(rows, [], "in_line")
        out = conformance.replay(eps, rows, "in_line", 0.5, cfg)
        self.assertEqual(4, out["2"]["offsets"], "four offsets of a 2 s cadence at 500 ms")
        self.assertEqual(10, out["5"]["offsets"], "ten offsets of a 5 s cadence at 500 ms")
        for cadence in ("2", "5"):
            self.assertEqual([0, 1], out[cadence]["evidence"], "some offsets read the link down")
            self.assertEqual([0, 1], out[cadence]["unexplained"], "the others read a link already back, same specs")
        self.assertFalse(conformance.reliable(2, out))
        self.assertIsNone(conformance.reliable(1, out), "one flap is too few")

    def test_specs_that_changed_catch_a_flap_between_two_reads(self):
        cfg = dict(conformance.RESYNC_DEFAULTS)
        rows = flap_rows(flap=(3.0, 3.5), end=None, until=30.0, after_specs=DV)
        eps = conformance.episodes(rows, [], "in_line")
        out = conformance.replay(eps, rows, "in_line", 0.5, cfg)
        for cadence in ("2", "5"):
            self.assertEqual([1, 1], out[cadence]["evidence"], "rung 5 or rung 4 at every offset")
            self.assertEqual([0, 0], out[cadence]["unexplained"])
        self.assertTrue(conformance.reliable(2, out))
        same = flap_rows(flap=(3.0, 3.5), end=None, until=30.0, after_specs=SDR)
        out = conformance.replay(conformance.episodes(same, [], "in_line"), same, "in_line", 0.5, cfg)
        self.assertGreaterEqual(out["2"]["unexplained"][1], 1, "no spec change and a link back: unexplained")

    def test_a_flap_the_box_healed_before_a_read_needs_no_resume(self):
        cfg = dict(conformance.RESYNC_DEFAULTS)
        rows = flap_rows(flap=(3.0, 3.5), end=3.5, until=30.0, after_specs=SDR)
        out = conformance.replay(conformance.episodes(rows, [], "in_line"), rows, "in_line", 0.5, cfg)
        self.assertEqual([0, 1], out["2"]["healed"], "a read inside the flap, or none")
        self.assertEqual([0, 0], out["2"]["unexplained"])
        self.assertTrue(conformance.reliable(2, {"2": dict(out["2"])}))

    def test_a_flap_the_probe_cut_short_is_replayed_as_the_box_staying_off(self):
        cfg = dict(conformance.RESYNC_DEFAULTS)
        marks = [{"t": 4.2, "kind": "write", "method": "PUT", "path": "/execution", "body": {"syncActive": True}}]
        rows = flap_rows(flap=(3.0, 4.0), end=4.5, until=30.0, after_specs=SDR)
        eps = conformance.episodes(rows, marks, "in_line")
        self.assertEqual("probe", eps[0]["healed_by"])
        out = conformance.replay(eps, rows, "in_line", 0.5, cfg)
        self.assertEqual(
            [0, 0], out["5"]["healed"], "the start the probe sent hides nothing: the stop is read for up to the horizon"
        )
        self.assertGreaterEqual(out["2"]["unexplained"][1], 1)

    def test_powersave_is_counted_apart(self):
        cfg = dict(conformance.RESYNC_DEFAULTS)
        rows = [synthetic_row(t * 0.5) for t in range(6)]
        rows += [
            synthetic_row(3.0 + t * 0.5, sync=False, source="plugged", specs="", mode="powersave") for t in range(8)
        ]
        rows += [synthetic_row(7.0 + t * 0.5) for t in range(20)]
        eps = conformance.episodes(rows, [], "in_line")
        out = conformance.replay(eps, rows, "in_line", 0.5, cfg)
        self.assertGreaterEqual(out["2"]["power"][1], 1)
        self.assertFalse(conformance.reliable(2, out))

    def test_rung_6_wants_a_registration_that_had_been_quiet(self):
        cfg = dict(conformance.RESYNC_DEFAULTS, quiet_s=3.0)
        rows = []
        for i in range(40):
            t = i * 0.5
            used = None if t < 10.0 else 77  # the Hue app's registration moves once, at the stop
            poll = int(t // 1)  # a poller moves every second
            rows.append(
                synthetic_row(
                    t, others={"1": {"appName": "huesync", "used": used}, "2": {"appName": "c4-hue", "used": poll}}
                )
            )
        ep = {"start": 10.5}
        report = conformance.lastused_report(rows, ep, 0.5, cfg)
        self.assertEqual(["huesync"], [t["appName"] for t in report["traced"]], "the poller moved before: no trace")
        self.assertEqual(["c4-hue", "huesync"], report["moved"])

    def test_the_probes_own_lastused_ticks(self):
        rows = [synthetic_row(i * 0.5, own=1_700_000_000_000 + i * 500) for i in range(6)]
        info = conformance.own_used(rows)
        self.assertEqual(
            ("number", "ms", 500.0, True), (info["kind"], info["unit"], info["min_step"], info["finer_than_1s"])
        )
        self.assertEqual(1.0, info["ticks_per_read"])
        iso = [synthetic_row(i, own="2026-12-03T10:00:%02d.000Z" % i) for i in range(5)]
        info = conformance.own_used(iso)
        self.assertEqual(
            ("iso", "s", 1.0, False), (info["kind"], info["unit"], info["min_step"], info["finer_than_1s"])
        )
        coarse = [synthetic_row(i, own="2026-12-03T10:00:%02d.250Z" % (i * 2)) for i in range(5)]
        self.assertEqual(2.0, conformance.own_used(coarse)["min_step"])
        small = [synthetic_row(i, own=i * 100) for i in range(5)]
        self.assertIsNone(conformance.own_used(small)["finer_than_1s"], "a unit that cannot be told")
        flat = conformance.own_used([synthetic_row(i, own=5) for i in range(4)])
        self.assertEqual((0, 0.0), (flat["ticks"], flat["ticks_per_read"]))

    def test_a_start_with_no_link_is_one_of_four_things(self):
        class Answer:
            def __init__(self, status, code=None):
                self.status, self.code = status, code

        ok, classify = Answer(200), conformance.classify_no_link_start
        self.assertEqual("ignored", classify(ok, [False, False, False]))
        self.assertEqual("reverts", classify(ok, [False, True, True, False]))
        self.assertEqual("syncs", classify(ok, [False, True, True]))
        self.assertEqual("ignored", classify(ok, []))
        self.assertEqual("refused16", classify(Answer(400, 16), [False]))
        self.assertEqual("refused", classify(Answer(400, 15), [False]))

    def test_the_triggers_of_each_visit(self):
        cfg = dict(conformance.RESYNC_DEFAULTS)
        one = conformance.make_triggers(1, cfg)
        self.assertEqual(
            ["screensaver_start", "screensaver_end", "format", "frame_rate", "receiver", "source_asleep", "app_stop"],
            [t["id"] for t in one],
        )
        self.assertEqual(["app_stop"], [t["id"] for t in one if not t["trial"]], "the trial runs on every flap")
        self.assertEqual(["source_asleep"], [t["id"] for t in one if t["long"]])
        self.assertEqual(["source_asleep"], [t["id"] for t in one if t["q4"]])
        two = conformance.make_triggers(2, cfg)
        self.assertEqual(["screensaver_start", "screensaver_end", "format_1", "format_2"], [t["id"] for t in two])
        self.assertFalse(any(t["trial"] for t in two), "no trial PUT in visit 2: it would hide Q2")
        for t in one + two:
            self.assertTrue(all(0 <= off < t["window_s"] for off, _ in t["prompts"]), t["id"])
            self.assertTrue(t["prompts"][0][0] == 0 and all(text for _, text in t["prompts"]))
        self.assertAlmostEqual(60.0, one[0]["window_s"] + one[1]["window_s"], msg="the screensaver is one 60 s round")
        self.assertEqual(60.0, one[4]["window_s"])
        for t in one + two:  # nothing the owner is told names the house
            for _, text in t["prompts"]:
                self.assertNotIn("Apple TV", text)

    def test_the_decisions_of_13_4(self):
        def episode(flap, **extra):
            return dict(
                {"flap_s": flap, "powersave": False, "evidence": "link", "link_lost": True, "end": 1.0}, **extra
            )

        def trigger(id_, group, eps, unexplained=0, long=False, **extra):
            replay = {"2": {"offsets": 4, "unexplained": [0, unexplained], "power": [0, 0]}}
            replay["5"] = dict(replay["2"], offsets=10)
            return dict(
                {
                    "id": id_,
                    "group": group,
                    "long": long,
                    "ran": True,
                    "n": len(eps),
                    "episodes": eps,
                    "replay": replay,
                },
                **extra,
            )

        def visit(triggers, trials=(), **extra):
            return dict({"triggers": triggers, "trials": list(trials)}, **extra)

        trial = lambda d, ok=True, **x: dict({"delay_s": d, "accepted": ok, "status": 200, "code": None}, **x)  # noqa: E731
        phases = {
            "visit1": visit(
                [
                    trigger("screensaver_start", "screensaver_start", [episode(1.0)], 0),
                    trigger("screensaver_end", "screensaver_end", [episode(2.0, evidence=None), episode(3.0)], 1),
                    trigger("format", "format", [episode(9.2), episode(4.0)], 0),
                    trigger("source_asleep", "source_asleep", [episode(70.0)], 0, long=True),
                    trigger("app_stop", "app_stop", [episode(None, evidence=None, link_lost=False)], 1,
                            lastused={"traced": [{"appName": "huesync"}]}),
                ],
                [trial(0.25, False, status=400, code=16), trial(1.0, False, flip=True), trial(2.0), trial(5.0),
                 {"delay_s": 0.25, "void": "the link dropped again"}],
                own_used={"ticks_per_read": 1.0, "finer_than_1s": True, "unit": "ms", "min_step": 250.0},
            ),
            "no-hands": {
                "q4": {"class": "ignored", "source": "phase H"},
                "q5": {"runs": 10, "refused16": 3, "busy": 2, "max_stale_s": 4.0},
            },
        }  # fmt: skip
        rows, constants = conformance.decide(phases)
        text = {topic: (result, decision) for topic, result, decision in rows}
        self.assertEqual("go", text["Q13, the mode a resync leaves"][1])
        self.assertIn("too few", text["Per trigger: screensaver start"][1])
        self.assertIn("not reliable", text["Per trigger: screensaver end"][1])
        self.assertIn("question issue", text["Per trigger: screensaver end"][1])
        self.assertIn("1 flaps with no sign", text["Per trigger: screensaver end"][0])
        self.assertIn("reliable;", text["Per trigger: format change (the 24 Hz title included)"][1])
        self.assertIn("n=2", text["Per trigger: format change (the 24 Hz title included)"][0])
        self.assertEqual(
            {"HOLD_MS": 14000, "KEEP_CAP_S": 19, "STABLE_MS": 3000, "TRANSIENT_16_MS": 5000, "BUSY_RELEASE_MS": 12000},
            constants,
            "L 9.2 s (the sleep is a dropout and the app stop no flap): ceil(1.5 L) = 14; d 2 s: 3 s; s 4 s",
        )
        self.assertIn("build step 2", text["lastUsed (Q6, Q11)"][1])
        q5 = text["Q5, the area after the box's own stop"][0]
        self.assertIn("3 of 10 starts refused 16", q5)
        self.assertIn("busy 2 times", q5)
        self.assertIn("stale up to 4.0 s", q5)
        # the bounds of HOLD_MS and STABLE_MS, the stale slot's other values, and the no-go
        for longest, hold in ((1.0, 10000), (6.7, 11000), (25.0, 30000)):
            got = conformance.decide({"visit1": visit([trigger("f", "format", [episode(longest)])])})[1]
            self.assertEqual(hold, got["HOLD_MS"], longest)
        got = conformance.decide({"visit1": visit([], [trial(11.0), trial(0.25, False)])})[1]
        self.assertEqual(12000, got["STABLE_MS"], "d 11 s: 12 s")
        got = conformance.decide({"no-hands": {"q5": {"runs": 10, "refused16": 1, "busy": 0, "max_stale_s": 11.0}}})[1]
        self.assertEqual((12000, 13000), (got["TRANSIENT_16_MS"], got["BUSY_RELEASE_MS"]))
        rows, _ = conformance.decide({"visit1": visit([trigger("f", "format", [episode(1.0, powersave=True)])])})
        self.assertIn("NO-GO", rows[0][2])
        rows, constants = conformance.decide({})
        self.assertEqual({}, constants)
        self.assertIn("no flap seen yet", rows[0][1])

    def test_a_box_record_backs_off_once_and_stays(self):
        class Clock:
            now = 100.0

        class Client:
            clock = staticmethod(lambda: Clock.now)
            sleep = staticmethod(lambda s: None)
            host = "x"
            observers = []

        class Run:
            client = Client()
            resync = dict(conformance.RESYNC_DEFAULTS)
            redactor = conformance.Redactor()
            own_ids = set()
            reg = {"id": "9"}
            address = None
            box_id = "0A1B2C3D4E5F"
            service = [0.1, 0.1, 0.45, 0.1, 0.1]  # the third answer takes 450 ms: over the 400 ms

            def read(self):
                Clock.now += self.service.pop(0)
                return {"execution": {"mode": "video", "syncActive": True, "hdmiSource": "input1"}, "hdmi": {}}

        rec = conformance.BoxRecord(Run(), 100.0, "in_line")
        self.assertIn(rec._watch, Client.observers)
        starts, steps = [], []
        for _ in range(5):
            starts.append(Clock.now)
            rec.read()
            steps.append(rec.step_s)
            self.assertAlmostEqual(starts[-1] + rec.step_s, rec.next_read, 6, "the next read: one step from this start")
        self.assertEqual([0.5, 0.5, 1.0, 1.0, 1.0], steps, "500 ms until an answer takes over 400 ms, 1 s from then on")
        self.assertTrue(rec.backed_off)
        self.assertEqual([0.0, 0.1, 0.2, 0.65, 0.75], [r["t"] for r in rec.rows])
        self.assertEqual([100.0, 100.0, 450.0, 100.0, 100.0], [r["rt"] for r in rec.rows], "every service time is kept")
        notes = [m for m in rec.marks if m["kind"] == "note"]
        self.assertEqual(1, len(notes), "said once")
        self.assertIn("backs off", notes[0]["text"])
        rec.close()
        self.assertNotIn(rec._watch, Client.observers)

    def test_the_command_line_takes_the_phases_and_the_bridge_key_file(self):
        parser = conformance.build_parser()
        args = parser.parse_args(
            ["hands", "--address", "10.0.2.150", "--step", "6", "--phase", "visit1", "--window", "5",
             "--bridge-key-file", "/home/x/bridge.key", "--bridge-address", "10.0.2.143", "--input", "input1"]
        )  # fmt: skip
        self.assertEqual(
            ("visit1", 5.0, "/home/x/bridge.key", "10.0.2.143"),
            (args.phase, args.window, args.bridge_key_file, args.bridge_address),
        )
        self.assertEqual("all", parser.parse_args(["hands", "--address", "x", "--step", "6"]).phase)
        with self.assertRaises(SystemExit):
            parser.parse_args(["hands", "--address", "x", "--step", "6", "--phase", "visit3"])
        self.assertTrue(parser.parse_args(["forget", "--address", "x", "--discard-pending"]).discard_pending)
        self.assertIn(6, conformance.HANDS_STEPS)
        self.assertEqual(set(conformance.RESYNC_RULES), set(conformance.HANDS_STEPS[6][2]))
        self.assertEqual(("SB123", "SB124", "SB125", "SB126", "SB127", "SB128", "SB129"), conformance.RESYNC_RULES)

    def test_signals_end_a_run_like_ctrl_c_once_and_the_handlers_come_back(self):
        before = {n: signal.getsignal(n) for n in (signal.SIGTERM, signal.SIGHUP)}
        for number in (signal.SIGTERM, signal.SIGHUP):
            with self.subTest(signal=signal.Signals(number).name):
                with conformance.orderly_signals():
                    self.assertNotEqual(before[number], signal.getsignal(number))
                    with self.assertRaises(KeyboardInterrupt):
                        os.kill(os.getpid(), number)
                    os.kill(os.getpid(), number)  # a second one while the run restores is ignored
                self.assertEqual(before[number], signal.getsignal(number))

    def test_the_pending_snapshot_holds_what_a_visit_changes_and_nothing_secret(self):
        state = model.Box("HSB2", box_id=BOX_ID, fixtures=model.load_fixtures()).state() if model else {}
        if not state:
            self.skipTest(FAKE_MISSING)
        pending = conformance.pending_snapshot(state)
        for path in (
            "behavior.input1.linkAutoSync", "execution.hdmiSource", "execution.mode", "execution.lastSyncMode",
            "execution.brightness", "execution.hueTarget", "execution.video.intensity",
            "execution.video.backgroundLighting", "execution.game.intensity", "execution.music.palette",
            "hdmi.input1.lastSyncMode", "hue.operatingMode",
        ):  # fmt: skip
            self.assertIsNotNone(conformance.dig(pending, path), path)
        self.assertNotIn("registrations", pending)
        self.assertNotIn("wifi", json.dumps(pending))
        self.assertEqual([], conformance.restore_diff(pending, state), "a state restored from it reads as the original")


class StepCase(unittest.TestCase):
    """A fake HSB2 with the probe registered: linkAutoSync 0 on input1 (visit 1's world), an input that never
    linked counted as no link (SB125's option), the state it started in kept for the restore checks."""

    linkauto = 0
    fixture = "HSB2"
    time_scale = 20.0

    def setUp(self):
        self.tmp = tempfile.mkdtemp(prefix="conformance-")
        self.addCleanup(shutil.rmtree, self.tmp, True)
        self.out = os.path.join(self.tmp, "out")
        self.store = conformance.Store(os.path.join(self.tmp, "cfg", "probe.json"))
        self.fake = start_fake(self.fixture, time_scale=self.time_scale)
        self.addCleanup(self.fake.stop)
        self.log = Quiet()
        self.player = Player(self.fake)
        self.addCleanup(self.player.join)
        conformance.register(
            client_for(self.fake), self.store, wait_s=2.0, every_s=0.01, log=self.log, on_wait=press(self.fake),
            out_dir=self.out,
        )  # fmt: skip
        self.fake.call(lambda box: box.set("behavior.input1.linkAutoSync", self.linkauto))
        self.fake.call(lambda box: box.event("option", name="never_linked_syncs", value=False))
        self.start = self.fake.call(lambda box: box.state())

    @property
    def pending(self):
        return os.path.join(os.path.dirname(self.store.path), conformance.PENDING_NAME)

    def state(self):
        return self.fake.call(lambda box: box.state())

    def assertRestored(self):
        self.assertEqual([], conformance.restore_diff(self.start, self.state()))

    def probe(self, step, **options):
        opts = dict(FAST, **options)
        return conformance.hands_probe(
            client_for(self.fake), self.store, step, out_dir=self.out, log=self.log, **opts
        )  # fmt: skip

    def direct(self, fn, *args):
        """One part of phase H on its own: (what it returns, the Run, the verdicts)."""
        run = conformance.Run(
            client_for(self.fake), self.store, out_dir=self.out, log=self.log, resync=RESYNC_FAST, **FAST
        )  # fmt: skip
        run.identify()
        run.begin()
        rs = conformance.ResyncState(run)
        try:
            return fn(run, rs, *args), run
        finally:
            run.restore_all()

    def option(self, name, value):
        self.fake.call(lambda box: box.event("option", name=name, value=value))

    def resync_json(self):
        with open(os.path.join(self.out, "resync.json"), encoding="utf-8") as handle:
            return json.load(handle)["phases"]


@unittest.skipIf(FAKE_MISSING, FAKE_MISSING or "")
class TestPendingRestoreAndSignals(StepCase):
    """13.0: a pending-restore file (0600, beside probe.json) before the first write, applied by forget, run and
    hands, deleted once a read confirms; SIGTERM and SIGHUP end a run as Ctrl-C does."""

    def drift(self):
        """A visit that changed the box and was lost: its pending file written, the box changed, nothing restored."""
        run = conformance.Run(client_for(self.fake), self.store, out_dir=self.out, log=self.log, **FAST)
        run.identify()
        run.begin()
        run.save_pending()
        run.put({"brightness": 40})
        run.put({"video": {"intensity": "subtle"}})
        run.prep({"input1": {"linkAutoSync": 1, "cecInputSwitch": 0}}, "/behavior")
        run.prep({"mode": "passthrough"})
        run.prep({"hdmiSource": "input2"})
        self.assertNotEqual([], conformance.restore_diff(self.start, self.state()), "the box was changed")

    def test_the_file_is_written_before_the_first_write_and_is_private(self):
        seen = []
        client = client_for(self.fake)

        def spy(method, path, body, answer):
            if method != "GET" and not seen:
                path_ = self.pending
                seen.append(
                    (os.path.exists(path_), stat.S_IMODE(os.stat(path_).st_mode) if os.path.exists(path_) else None)
                )

        client.observers.append(spy)
        code, final, run = conformance.run_probe(
            client, self.store, only=["SB30"], out_dir=self.out, log=self.log, **FAST
        )
        self.assertEqual(0, code, self.log.text)
        self.assertEqual([(True, 0o600)], seen, "there before the first PUT, mode 0600")
        self.assertFalse(os.path.exists(self.pending), "deleted once a read confirmed the restore")
        self.assertRestored()
        self.assertEqual(os.path.dirname(self.store.path), os.path.dirname(self.pending), "beside probe.json")

    def test_hands_writes_it_too_and_keeps_it_when_the_restore_fails(self):
        self.fake.call(lambda box: box.set("hdmi.input4.name", "Garage"))
        self.start = self.state()
        seen = []
        client = client_for(self.fake)
        client.observers.append(
            lambda method, path, body, answer: seen.append(os.path.exists(self.pending)) if method != "GET" else None
        )
        real = self.fake.box.request

        def stubborn(method, path, headers=None, body=None):  # the box will not take the input's name back
            if method == "PUT" and str(path).endswith("/hdmi/input4"):
                return 400, {"code": 15, "message": "Invalid Value"}
            return real(method, path, headers, body)

        self.fake.box.request = stubborn

        def renamed(_step, phase):  # the name is changed behind the probe's back, as the Hue Sync app would
            if phase == "off":
                self.fake.call(lambda box: box.set("hdmi.input4.name", "Changed"))

        code, items, run = conformance.hands_probe(
            client, self.store, 2, out_dir=self.out, log=self.log, on_prompt=renamed, **dict(FAST, hands_wait_s=0.3)
        )  # fmt: skip
        self.assertTrue(seen and all(seen), "the file was there at every write")
        self.assertEqual(1, code, "the restore is incomplete")
        self.assertTrue(os.path.exists(self.pending), "a restore that no read confirmed leaves the file")
        self.assertIn("restore INCOMPLETE", self.log.text)

    def test_run_applies_a_lost_visit_first(self):
        self.drift()
        code, final, run = conformance.run_probe(
            client_for(self.fake), self.store, only=["SB2"], out_dir=self.out, log=self.log, **FAST
        )  # fmt: skip
        self.assertEqual(0, code, self.log.text)
        self.assertEqual([], conformance.restore_diff(self.start, run.snapshot), "the snapshot was taken after it")
        self.assertIn("putting the box back first", self.log.text)
        self.assertFalse(os.path.exists(self.pending))
        self.assertRestored()

    def test_hands_applies_a_lost_visit_first(self):
        self.drift()
        code, items, run = self.probe(6, phase="no-hands", resync=dict(RESYNC_FAST, phase0_s=0.05, q5_runs=1))
        self.assertEqual(0, code, self.log.text)
        self.assertEqual([], conformance.restore_diff(self.start, run.snapshot))
        self.assertFalse(os.path.exists(self.pending))
        self.assertRestored()

    def test_forget_applies_it_then_forgets(self):
        self.drift()
        tokens = [self.store.box(BOX_ID)["token"]]
        self.assertEqual(0, conformance.forget(client_for(self.fake), self.store, log=self.log, out_dir=self.out))
        self.assertRestored()
        self.assertFalse(os.path.exists(self.pending))
        self.assertFalse(os.path.exists(self.store.path), "the registration is forgotten")
        self.assertNotIn(tokens[0], self.log.text)

    def test_forget_stops_when_the_box_cannot_be_put_back(self):
        self.drift()
        with open(self.pending, encoding="utf-8") as handle:
            data = json.load(handle)
        data["snapshot"]["hdmi"]["input1"]["type"] = "bogus"  # the box refuses it (15): it cannot be put back
        with open(self.pending, "w", encoding="utf-8") as handle:
            json.dump(data, handle)
        self.assertEqual(1, conformance.forget(client_for(self.fake), self.store, log=self.log, out_dir=self.out))
        self.assertIn("did not bring the box back", self.log.text)
        self.assertTrue(os.path.exists(self.pending) and os.path.exists(self.store.path), "nothing was forgotten")
        self.assertEqual(
            0,
            conformance.forget(client_for(self.fake), self.store, log=self.log, out_dir=self.out, discard_pending=True),
        )
        self.assertFalse(os.path.exists(self.pending))
        self.assertFalse(os.path.exists(self.store.path))

    def test_another_boxs_file_is_left_alone_and_never_overwritten(self):
        with open(self.pending, "w", encoding="utf-8") as handle:
            json.dump({"version": 1, "box": "0A1B2C3D4E60", "snapshot": {"execution": {"mode": "powersave"}}}, handle)
        with self.assertRaisesRegex(conformance.ProbeError, "another box"):
            conformance.run_probe(
                client_for(self.fake), self.store, only=["SB2"], out_dir=self.out, log=self.log, **FAST
            )
        with open(self.pending, encoding="utf-8") as handle:
            self.assertEqual("0A1B2C3D4E60", json.load(handle)["box"])
        self.assertRestored()

    def test_sigterm_and_sighup_end_a_run_with_the_box_put_back(self):
        for number in (signal.SIGTERM, signal.SIGHUP):
            with self.subTest(signal=signal.Signals(number).name):
                before = signal.getsignal(number)
                self.fake.call(lambda box: box.set("behavior.input1.linkAutoSync", 0))
                self.log.lines.clear()
                code, items, run = conformance.hands_probe(
                    client_for(self.fake), self.store, 2, out_dir=self.out, log=self.log, **FAST,
                    on_prompt=lambda step, phase, n=number: os.kill(os.getpid(), n),
                )  # fmt: skip
                self.assertEqual(130, code, self.log.text)
                self.assertIn("interrupted: restoring", self.log.text)
                self.assertIn("restore checked", self.log.text)
                self.assertRestored()
                self.assertFalse(os.path.exists(self.pending))
                self.assertEqual(before, signal.getsignal(number), "the handler is back")

    def test_run_is_restored_after_a_sigterm_too(self):
        client = client_for(self.fake)
        sent = []

        def kill_at_first_write(method, path, body, answer):
            if method != "GET" and not sent:
                sent.append(True)
                os.kill(os.getpid(), signal.SIGTERM)

        client.observers.append(kill_at_first_write)
        code, final, run = conformance.run_probe(
            client, self.store, only=["SB30", "SB5"], out_dir=self.out, log=self.log, **FAST
        )
        self.assertEqual(130, code, self.log.text)
        self.assertRestored()
        self.assertFalse(os.path.exists(self.pending))

    # -- as a real process, over the command line ----------------------------------------------------

    def spawn(self):
        command = [
            sys.executable, "-I", SCRIPT, "hands", "--step", "2", "--address", "127.0.0.1:%d" % self.fake.port,
            "--cafile", ca.ensure_ca(CERTS), "--probe-file", self.store.path, "--out", self.out, "--pace-ms", "0",
            "--wait", "60",
        ]  # fmt: skip
        proc = subprocess.Popen(command, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
        self.addCleanup(lambda: proc.poll() is None and proc.kill())
        lines = queue.Queue()
        threading.Thread(target=lambda: [lines.put(line) for line in proc.stdout], daemon=True).start()
        seen = []
        end = time.monotonic() + 30
        while time.monotonic() < end:
            try:
                line = lines.get(timeout=0.2)
            except queue.Empty:
                continue
            seen.append(line)
            if ">>>" in line:
                return proc, lines, seen
        self.fail("the probe never asked for the owner's action:\n" + "".join(seen))

    def finish(self, proc, lines, seen):
        proc.wait(timeout=60)
        while not lines.empty():
            seen.append(lines.get())
        return "".join(seen)

    def test_a_real_process_killed_with_sigterm_or_sighup_puts_the_box_back(self):
        for number in (signal.SIGTERM, signal.SIGHUP):
            with self.subTest(signal=signal.Signals(number).name):
                self.fake.call(lambda box: box.set("behavior.input1.linkAutoSync", 0))
                proc, lines, seen = self.spawn()
                self.assertTrue(os.path.exists(self.pending), "written before the first change")
                self.assertEqual(0o600, stat.S_IMODE(os.stat(self.pending).st_mode))
                self.assertNotEqual([], conformance.restore_diff(self.start, self.state()), "the step changed the box")
                proc.send_signal(number)
                text = self.finish(proc, lines, seen)
                self.assertEqual(130, proc.returncode, text)
                self.assertIn("restore checked", text)
                self.assertRestored()
                self.assertFalse(os.path.exists(self.pending))
                self.assertNotIn(self.store.box(BOX_ID)["token"], text)

    def test_a_real_process_killed_with_sigkill_leaves_a_file_the_next_run_applies(self):
        proc, lines, seen = self.spawn()
        proc.kill()
        self.finish(proc, lines, seen)
        self.assertTrue(os.path.exists(self.pending), "a kill leaves the file")
        self.assertEqual(0o600, stat.S_IMODE(os.stat(self.pending).st_mode))
        self.assertNotEqual([], conformance.restore_diff(self.start, self.state()), "and the box changed")
        code, final, run = conformance.run_probe(
            client_for(self.fake), self.store, only=["SB2"], out_dir=self.out, log=self.log, **FAST
        )  # fmt: skip
        self.assertEqual(0, code, self.log.text)
        self.assertEqual([], conformance.restore_diff(self.start, run.snapshot))
        self.assertFalse(os.path.exists(self.pending))
        self.assertRestored()


@unittest.skipIf(FAKE_MISSING, FAKE_MISSING or "")
class TestPhaseNoHands(StepCase):
    """Phase 0 (read-only) and phase H (hands-free): Q4, Q5 and Q7 under each of the fake's options."""

    def test_phase_0_and_phase_h_on_the_fake(self):
        code, items, run = self.probe(6, phase="no-hands", resync=RESYNC_FAST)
        self.assertEqual(0, code, self.log.text)
        self.assertRestored()
        for rule in ("SB125", "SB128", "SB78"):
            self.assertEqual("confirmed", conformance.combine(items[rule]), (rule, items.get(rule)))
            self.assertEqual({"hands step 6 no-hands"}, {e["source"] for e in items[rule]})
        data = self.resync_json()["no-hands"]
        facts = data["facts"]
        self.assertEqual(("HSB2", 14, "in_line"), (facts["model"], facts["apiLevel"], facts["wiring"]))
        self.assertEqual("2.5.4", facts["firmware"])
        self.assertEqual({"linkAutoSync": 0, "cecInputSwitch": 1, "hpdInputPortSwitch": 0}, facts["inputs"]["input1"])
        self.assertEqual(1, facts["flags"]["cecPowersave"])
        self.assertEqual(("streaming", "input1"), (facts["connectionState"], facts["source"]))
        self.assertEqual(2, facts["registrations"]["count"])
        self.assertGreaterEqual(facts["rows"], 5)
        self.assertEqual(facts["rows"], facts["service_ms"]["all"]["n"])
        self.assertEqual([], facts["pollers"])
        self.assertEqual(1.0, facts["own_used"]["ticks_per_read"], "the probe's lastUsed moves with every read (SB88)")
        self.assertEqual("ignored", data["q4"]["class"])
        self.assertEqual((4, 0, 0), (data["q5"]["runs"], data["q5"]["refused16"], data["q5"]["busy"]))
        self.assertEqual("", data["q7"]["no_link_text"])
        self.assertEqual("3840 x 2160 @ 60000 - HDR10", data["q7"]["linked_text"])
        self.assertTrue(all(v["consistent"] for v in data["q7"]["table"].values()))
        with open(os.path.join(self.out, "resync-report.md"), encoding="utf-8") as handle:
            report = handle.read()
        for text in ("Phase 0, read-only", "Q4, a start with no link", "Q5, the area after", "## Decisions (13.4)"):
            self.assertIn(text, report)
        self.assertIn("13.4, from results to constants and the default", self.log.text)

    def test_a_poller_is_seen_and_marks_the_rows(self):
        self.fake.call(
            lambda box: box.add_registration("9", "POLLER-TOKEN-NOT-REAL", app_name="c4-hue", instance_name="Control4")
        )
        stop = threading.Event()

        def poll():
            while not stop.is_set():
                self.fake.call(
                    lambda box: box.request("GET", "/api/v1", {"Authorization": "Bearer POLLER-TOKEN-NOT-REAL"})
                )
                time.sleep(0.04)

        thread = threading.Thread(target=poll, daemon=True)
        thread.start()
        self.addCleanup(thread.join, 2)
        self.addCleanup(stop.set)
        facts, run = self.direct(lambda run, rs: conformance.phase0(run, rs))
        self.assertEqual(["c4-hue"], [p["appName"] for p in facts["pollers"]])
        self.assertGreaterEqual(facts["pollers"][0]["changes"], 3)
        self.assertLess(facts["pollers"][0]["every_s"], 0.5)
        self.assertGreater(facts["service_ms"]["shared"]["n"], 0, "rows carry the mark")

    def test_a_start_with_no_link_in_each_of_the_fakes_worlds(self):
        worlds = (
            ({"start_without_link": "ignored"}, "ignored", True),
            ({"start_without_link": "reverts"}, "reverts", False),
            ({"start_without_link": "refused16"}, "refused16", False),
            ({"never_linked_syncs": True}, "syncs", False),
        )
        for options, want, confirmed in worlds:
            with self.subTest(options=options):
                for name, value in options.items():
                    self.option(name, value)
                result, run = self.direct(lambda run, rs: conformance.phase_q4(run, rs))
                self.assertEqual(want, result["class"])
                self.assertEqual("plugged", result["input"], "an input that reads plugged is tried first")
                verdict = conformance.combine(run.v.items["SB125"])
                self.assertEqual("confirmed" if confirmed else "contradicted", verdict, run.v.items["SB125"])
                self.assertRestored()
                self.option("start_without_link", "ignored")
                self.option("never_linked_syncs", False)

    def test_q4_waits_when_every_input_reads_linked(self):
        for k in ("input2", "input3", "input4"):
            self.fake.call(lambda box, k=k: box.set("hdmi.%s.status" % k, "linked"))
        self.start = self.state()
        result, run = self.direct(lambda run, rs: conformance.phase_q4(run, rs))
        self.assertEqual({"skipped": "every input reads linked"}, result)
        self.assertEqual("not checked", conformance.combine(run.v.items["SB125"]))
        self.assertIn("visit 1's source asleep", run.v.items["SB125"][0]["detail"])

    def test_q5_with_a_stale_slot(self):
        self.option("hold_ms", 3000)  # 3 s of the box's clock: 0.15 s here
        self.option("hold_state", "busy")
        result, run = self.direct(lambda run, rs: conformance.phase_q5(run, rs, None))
        self.assertGreaterEqual(result["refused16"], 1, "a start inside the window reads 16")
        self.assertTrue(result["stale_s"], "how long the area stayed")
        self.assertLess(result["max_stale_s"], 1.5)
        self.assertEqual("contradicted", conformance.combine(run.v.items["SB128"]))
        rows, constants = conformance.decide({"no-hands": {"q5": result}})
        s = result["max_stale_s"]
        self.assertEqual(int(round((s + 1) * 1000)), constants["TRANSIENT_16_MS"])
        self.assertEqual(max(12000, int(round((s + 2) * 1000))), constants["BUSY_RELEASE_MS"])
        self.assertRestored()

    def test_q5_skips_without_a_bridge_area(self):
        self.fake.call(lambda box: box.set("hue.operatingMode", "standalone"))
        self.start = self.state()
        result, run = self.direct(lambda run, rs: conformance.phase_q5(run, rs, None))
        self.assertEqual({"skipped": "no bridge area"}, result)

    def test_q7_with_the_no_signal_text_of_zeros(self):
        self.option("no_signal", "zeros")
        result, run = self.direct(lambda run, rs: conformance.phase_q7(run, rs))
        self.assertEqual("0 x 0 @ 0 - SDR", result["no_link_text"])
        self.assertEqual("contradicted", conformance.combine(run.v.items["SB78"]), "SB78 says the text is empty")
        self.assertIn("0 x 0 @ 0 - SDR", run.v.items["SB78"][0]["detail"])
        self.assertEqual("none", conformance.specs_of(result["no_link_text"]), "the parser reads both as no signal")

    def test_a_visit_that_cannot_be_set_up_stops_with_the_reason_and_the_box_is_restored(self):
        self.fake.call(lambda box: box.event("signal", input="input1", status="plugged"))
        self.start = self.state()
        with self.assertRaisesRegex(conformance.ProbeError, "no input reads linked"):
            self.probe(6, phase="visit1", resync=RESYNC_FAST)
        self.assertRestored()
        self.assertFalse(os.path.exists(self.pending))


@unittest.skipIf(FAKE_MISSING, FAKE_MISSING or "")
@unittest.skipUnless(HAS_RESYNC, NO_RESYNC)
class TestVisits(unittest.TestCase):
    """Visit 1 and then visit 2 against the fake, run once for the whole class (they take seconds): the owner's
    triggers are the fake's events, the box's own readings are recorded every 25 ms, and a fake bridge streams
    to the read-only recorder beside it."""

    @classmethod
    def setUpClass(cls):
        cls.tmp = tempfile.mkdtemp(prefix="conformance-visits-")
        cls.out = os.path.join(cls.tmp, "out")
        cls.store = conformance.Store(os.path.join(cls.tmp, "cfg", "probe.json"))
        cls.fake = start_fake(time_scale=40.0)
        cls.log = Quiet()
        conformance.register(
            client_for(cls.fake), cls.store, wait_s=2.0, every_s=0.01, log=cls.log, on_wait=press(cls.fake),
            out_dir=cls.out,
        )  # fmt: skip
        cls.fake.call(lambda box: box.set("behavior.input1.linkAutoSync", 0))
        cls.fake.call(lambda box: box.event("option", name="never_linked_syncs", value=False))
        cls.start = cls.fake.call(lambda box: box.state())
        cls.token = cls.store.box(BOX_ID)["token"]
        cls.pending = os.path.join(os.path.dirname(cls.store.path), conformance.PENDING_NAME)
        cls.key_file = os.path.join(cls.tmp, "bridge.key")
        with open(cls.key_file, "w", encoding="utf-8") as handle:
            handle.write(recorder_tests.KEY + "\n")
        os.chmod(cls.key_file, 0o600)
        events = [
            ("1:0", recorder_tests.area_event(status="active", rid=AREA0)),
            ("2:0", recorder_tests.light_event("streaming")),
            ("3:0", recorder_tests.area_event(status="inactive", streamer=None, rid=AREA0)),
        ]
        cls.bridge = recorder_tests.FakeBridge([recorder_tests.Plan(events, gap_s=0.3)])
        cls.player = Player(cls.fake)
        bridge = {
            "key_file": cls.key_file, "address": "127.0.0.1", "port": cls.bridge.port,
            "cafile": ca.ensure_ca(CERTS), "bridge_id": None,
        }  # fmt: skip
        cls.log1, cls.log2 = Quiet(), Quiet()
        cls.run1 = conformance.hands_probe(
            client_for(cls.fake), cls.store, 6, out_dir=cls.out, log=cls.log1, on_prompt=visit1_script(cls.player),
            phase="visit1", resync=RESYNC_FAST, bridge=bridge, **FAST,
        )  # fmt: skip
        cls.after1 = cls.fake.call(lambda box: box.state())
        cls.run2 = conformance.hands_probe(
            client_for(cls.fake), cls.store, 6, out_dir=cls.out, log=cls.log2, on_prompt=visit2_script(cls.player),
            phase="visit2", resync=RESYNC_FAST, **FAST,
        )  # fmt: skip
        cls.after2 = cls.fake.call(lambda box: box.state())
        cls.player.join()
        with open(os.path.join(cls.out, "resync.json"), encoding="utf-8") as handle:
            cls.phases = json.load(handle)["phases"]

    @classmethod
    def tearDownClass(cls):
        cls.bridge.stop()
        cls.fake.stop()
        shutil.rmtree(cls.tmp, ignore_errors=True)

    def triggers(self, visit):
        return {t["id"]: t for t in self.phases[visit]["triggers"]}

    def test_both_visits_ran_and_put_the_box_back(self):
        self.assertEqual(0, self.run1[0], self.log1.text)
        self.assertEqual(0, self.run2[0], self.log2.text)
        self.assertEqual([], conformance.restore_diff(self.start, self.after1))
        self.assertEqual([], conformance.restore_diff(self.start, self.after2))
        self.assertFalse(os.path.exists(self.pending))
        self.assertIn("restore checked: the box reads as before", self.log1.text)

    def test_visit_1_settles_the_resync_rules(self):
        items = self.run1[1]
        for rule in ("SB123", "SB124", "SB125", "SB126"):
            self.assertEqual("confirmed", conformance.combine(items[rule]), (rule, items.get(rule)))
            self.assertEqual({"hands step 6 visit1"}, {e["source"] for e in items[rule]})
        self.assertEqual("not checked", conformance.combine(items["SB129"]))
        self.assertNotIn("SB127", items, "visit 2's rule")
        self.assertRegex(items["SB123"][0]["detail"], r"visit 1, \d+ resyncs")
        self.assertIn("huesync", items["SB126"][0]["detail"])

    def test_visit_1_triggers_and_what_each_flap_showed(self):
        triggers = self.triggers("visit1")
        self.assertEqual(
            ["screensaver_start", "screensaver_end", "format", "frame_rate", "receiver", "source_asleep", "app_stop"],
            list(triggers),
        )
        for name in ("screensaver_start", "screensaver_end", "receiver", "source_asleep", "app_stop"):
            self.assertGreaterEqual(triggers[name]["n"], 1, name)
        for name in ("format", "frame_rate"):
            self.assertGreaterEqual(triggers[name]["n"], 2, name)
        self.assertTrue(triggers["source_asleep"]["long"])
        for name, trigger in triggers.items():
            if name == "app_stop":
                continue
            for ep in trigger["episodes"]:
                self.assertTrue(ep["link_lost"], name)
                if ep["input_lost"]:
                    self.assertEqual(["passthrough"], ep["modes_down"], "Q13: a resync leaves passthrough")
                self.assertTrue(ep["last_kept"] and ep["numbers_kept"], "K15: the numbers survive")
        stop = triggers["app_stop"]["episodes"][0]
        self.assertIsNone(stop["evidence"], "a stop with the link steady leaves no sign")
        self.assertFalse(stop["link_lost"])
        self.assertTrue(triggers["format"]["episodes"][0]["specs_changed"])

    def test_the_replay_at_every_offset_and_what_is_reliable(self):
        visit = self.phases["visit1"]
        self.assertEqual(25, visit["step_ms"])
        fmt = self.triggers("visit1")["format"]
        self.assertEqual(4, fmt["replay"]["0.1"]["offsets"], "a 0.1 s cadence at a 25 ms step")
        self.assertEqual(10, fmt["replay"]["0.25"]["offsets"])
        self.assertTrue(fmt["reliable"], "n of 2 or more, every flap read as a resync at every offset")
        self.assertEqual([0, 0], fmt["replay"]["0.1"]["unexplained"])
        stop = self.triggers("visit1")["app_stop"]
        self.assertGreaterEqual(stop["replay"]["0.1"]["unexplained"][1], 1, "no sign: unexplained")
        self.assertIsNone(stop["reliable"], "n of 1")

    def test_the_restart_trial_rotates_its_delays(self):
        trials = self.phases["visit1"]["trials"]
        sent = [t for t in trials if "void" not in t]
        self.assertGreaterEqual(len(sent), 6, "one trial per flap that came back")
        delays = RESYNC_FAST["trial_delays_s"]
        self.assertEqual([delays[i % len(delays)] for i in range(len(sent))], [t["delay_s"] for t in sent])
        for t in sent:
            self.assertEqual(200, t["status"])
            self.assertIsNotNone(t["synced_s"], "the time to syncActive true")
            self.assertIn("conn", t["area_after"])
            self.assertIn("area", t["area_send"])
        self.assertTrue(all(t["accepted"] for t in sent), "this box takes a start after any delay")
        self.assertFalse(any(t["flip"] for t in sent))
        self.assertTrue(all(isinstance(t["void"], str) for t in trials if "void" in t))

    def test_the_trial_waits_for_the_link_and_never_runs_in_visit_2(self):
        for trial in self.phases["visit1"]["trials"]:
            if "void" not in trial:
                self.assertGreater(trial["sent_t"], trial["linked_t"], "after the link read linked")
        self.assertEqual([], self.phases["visit2"]["trials"], "a start at +0.02 s would hide Q2")

    def test_q4_with_the_source_asleep_and_the_apps_stop_is_traced(self):
        q4 = self.phases["visit1"]["q4"]
        self.assertEqual(("ignored", 200), (q4["class"], q4["status"]))
        traced = self.triggers("visit1")["app_stop"]["lastused"]["traced"]
        self.assertEqual(["huesync"], [t["appName"] for t in traced], "a registration that had been quiet moved")

    def test_the_decisions_are_printed_and_written(self):
        log = self.log1.text
        for text in (
            "13.4, from results to constants and the default",
            "Q13, the mode a resync leaves: passthrough in all",
            "Per trigger: format change (the 24 Hz title included): n=",
            "d, the shortest accepted start delay: 0.02 s",
            "STABLE_MS = 2000",
            "HOLD_MS = 10 s",
            "Q14, which moves first on a receiver change",
            "candidate constants: HOLD_MS = 10000, KEEP_CAP_S = 15, STABLE_MS = 2000",
        ):
            self.assertIn(text, log)
        with open(os.path.join(self.out, "resync-report.md"), encoding="utf-8") as handle:
            report = handle.read()
        for text in (
            "## Visit 1, linkAutoSync as found",
            "## Visit 2, linkAutoSync 1",
            "### Restart trial",
            "## Decisions (13.4)",
        ):
            self.assertIn(text, report)

    def test_the_bridge_recorder_sits_beside_the_box_and_reads_only(self):
        self.assertEqual(1, len(self.bridge.requests))
        method, path, headers = self.bridge.requests[0]
        self.assertEqual(("GET", "/eventstream/clip/v2"), (method, path))
        self.assertEqual(recorder_tests.KEY, headers["hue-application-key"])
        with open(os.path.join(self.out, "fixtures", "resync_visit1_record.json"), encoding="utf-8") as handle:
            record = json.load(handle)
        kinds = {r["kind"] for r in record["bridge"]}
        self.assertTrue({"area", "light"} <= kinds, kinds)
        trial = next(t for t in reversed(self.phases["visit1"]["trials"]) if "void" not in t)
        self.assertEqual(
            "inactive", trial["area_after"]["bridge"]["status"], "the bridge's own view, on the same clock"
        )
        summary = self.phases["visit1"]["bridge"]
        self.assertEqual((3, 1), (summary["events"], summary["connects"]))
        self.assertIsNone(self.phases["visit2"]["bridge"], "no bridge asked for in visit 2")

    def test_the_record_and_its_marks(self):
        with open(os.path.join(self.out, "fixtures", "resync_visit1_record.json"), encoding="utf-8") as handle:
            record = json.load(handle)["visit1"]
        rows, marks = record["rows"], record["marks"]
        self.assertGreaterEqual(len(rows), 100)
        times = [r["t"] for r in rows]
        self.assertEqual(sorted(times), times)
        for key in (
            "t",
            "rt",
            "ok",
            "mode",
            "sync",
            "active",
            "last",
            "bright",
            "modes",
            "in",
            "out",
            "specs",
            "conn",
            "area",
            "own",
            "others",
            "shared",
        ):
            self.assertIn(key, rows[0])
        stop_at = next(m["t"] for m in marks if m["kind"] == "trigger" and m["trigger"] == "app_stop")
        shared = [r for r in rows if r["shared"]]
        self.assertTrue(shared and all(r["t"] >= stop_at for r in shared), "only the Hue app's own stop marks rows")
        edges = [(m["trigger"], m["edge"]) for m in marks if m["kind"] == "trigger"]
        self.assertEqual(14, len(edges))
        self.assertEqual(("screensaver_start", "start"), edges[0])
        self.assertEqual(("app_stop", "end"), edges[-1])
        writes = [m for m in marks if m["kind"] == "write"]
        self.assertTrue(
            any(m["body"] == {"syncActive": True} and m["path"] == "/execution" for m in writes), "the trial's starts"
        )
        self.assertTrue(all(w["status"] == 200 for w in writes))
        notes = " ".join(m["text"] for m in marks if m["kind"] == "note")
        self.assertIn("trial start", notes)

    def test_visit_2_settles_the_relink(self):
        items = self.run2[1]
        self.assertEqual("confirmed", conformance.combine(items["SB127"]), items.get("SB127"))
        self.assertEqual("confirmed", conformance.combine(items["SB123"]))
        self.assertEqual({"hands step 6 visit2"}, {e["source"] for e in items["SB127"]})
        triggers = self.triggers("visit2")
        self.assertEqual(["screensaver_start", "screensaver_end", "format_1", "format_2"], list(triggers))
        for name, trigger in triggers.items():
            for ep in trigger["episodes"]:
                self.assertEqual("box", ep["healed_by"], "%s: linkAutoSync started it, the probe sent nothing" % name)
                self.assertIn("heal_after_link_s", ep)
        self.assertIn("Q2, a re-link with linkAutoSync 1: fired in", self.log2.text)
        self.assertEqual(0, self.after2["behavior"]["input1"]["linkAutoSync"], "put back as found")

    def test_the_phases_accumulate_in_the_hands_report(self):
        with open(os.path.join(self.out, "hands.json"), encoding="utf-8") as handle:
            verdicts = json.load(handle)["verdicts"]
        sources = {e["source"] for entries in verdicts.values() for e in entries}
        self.assertTrue({"hands step 6 visit1", "hands step 6 visit2"} <= sources, sources)
        with open(os.path.join(self.out, "report.md"), encoding="utf-8") as handle:
            report = handle.read()
        self.assertRegex(report, r"\| SB126 \| yes \| confirmed \| hands step 6 visit1 \|")
        self.assertRegex(report, r"\| SB127 \| yes \| confirmed \| hands step 6 visit2 \|")

    def test_nothing_written_or_printed_holds_a_secret(self):
        secrets = [
            self.token, BOX_ID, BOX_ID.lower(), ADDRESS, "127.0.0.1", recorder_tests.KEY, "Living Room Sync Box",
            "Apple TV", "PlayStation", "Phone",
        ]  # fmt: skip
        for name in files_under(self.out):
            with open(name, encoding="utf-8") as handle:
                text = handle.read()
            for secret in secrets:
                self.assertNotIn(secret, text, "%s holds %r" % (name, secret[:6]))
        for log in (self.log1.text, self.log2.text):
            for secret in (self.token, recorder_tests.KEY):
                self.assertNotIn(secret, log)
        names = os.listdir(os.path.join(self.out, "fixtures"))
        self.assertIn("resync_visit1_record.json", names)
        self.assertIn("resync_visit2_record.json", names)


@unittest.skipIf(FAKE_MISSING, FAKE_MISSING or "")
@unittest.skipUnless(HAS_RESYNC, NO_RESYNC)
class TestVisitOptions(StepCase):
    time_scale = 40.0
    """The fake's other worlds through one visit 2 (a shorter round: 0.5 s a trigger): what the probe finds when the
    box answers the open questions the other way: a resync that leaves powersave (Q13), an output flap that ends
    nothing (SB124), a re-link that fires nothing (Q2)."""

    def test_the_other_answers_to_the_open_questions(self):
        self.option("relink_auto_sync", "silent")
        self.option("output_loss_ends_sync", False)
        plays = {
            "trigger:screensaver_start:0": [resync(mode="powersave", heals="flag")],
            "trigger:screensaver_end:0": [resync(ports="output", heals="flag")],
            "trigger:format_1:0": [resync(specs=DV, heals="flag")],
        }
        code, items, run = self.probe(
            6, phase="visit2", resync=dict(RESYNC_FAST, window_s=0.4, recover_s=0.3),
            on_prompt=lambda _step, phase: self.player.play(plays[phase]) if phase in plays else None,
        )  # fmt: skip
        self.assertEqual(0, code, self.log.text)
        self.assertEqual("contradicted", conformance.combine(items["SB123"]))
        self.assertIn("the box read powersave", items["SB123"][0]["detail"])
        self.assertIn("hdmiActive read false", items["SB123"][0]["detail"])
        self.assertEqual("contradicted", conformance.combine(items["SB124"]))
        self.assertIn("kept running through 1 of 1 output-only flaps", items["SB124"][0]["detail"])
        self.assertEqual("contradicted", conformance.combine(items["SB127"]))
        self.assertRegex(items["SB127"][0]["detail"], r"silent in 2 of 2 re-links")
        self.assertIn("Q13, the mode a resync leaves: powersave during screensaver_start -> NO-GO", self.log.text)
        self.assertIn("Q2, a re-link with linkAutoSync 1: fired in 0 of 2", self.log.text)
        data = self.resync_json()["visit2"]
        self.assertTrue(data["triggers"][0]["episodes"][0]["powersave"])
        self.assertGreaterEqual(data["triggers"][0]["replay"]["0.1"]["power"][1], 1)
        self.assertEqual("probe", data["triggers"][2]["episodes"][0]["healed_by"], "silent: the probe's own start")
        self.assertRestored()


@unittest.skipIf(FAKE_MISSING, FAKE_MISSING or "")
@unittest.skipUnless(HAS_RESYNC, NO_RESYNC)
class TestSecondOutput(StepCase):
    time_scale = 40.0
    """SB129: a box wired on a receiver's second output reads its output unplugged and syncs on the input alone."""

    fixture = "HSB2_second_output"

    def test_the_output_is_ignored_and_sb129_is_settled(self):
        plays = {
            "trigger:screensaver_start:0": [resync(heals="flag")],
            "trigger:format_1:0": [resync(specs=DV, heals="flag")],
        }
        code, items, run = self.probe(
            6, phase="visit2", resync=dict(RESYNC_FAST, window_s=0.3),
            on_prompt=lambda _step, phase: self.player.play(plays[phase]) if phase in plays else None,
        )  # fmt: skip
        self.assertEqual(0, code, self.log.text)
        self.assertEqual("second_output", self.resync_json()["visit2"]["wiring"])
        self.assertEqual("confirmed", conformance.combine(items["SB129"]), items.get("SB129"))
        self.assertIn("['unplugged']", items["SB129"][0]["detail"])
        self.assertEqual("not checked", conformance.combine(items["SB124"]))
        self.assertIn("second output", items["SB124"][0]["detail"])
        self.assertEqual("confirmed", conformance.combine(items["SB123"]), items.get("SB123"))
        self.assertRestored()


@unittest.skipIf(FAKE_MISSING, FAKE_MISSING or "")
class TestStep6Command(StepCase):
    """The one button press, and the command line of step 6 under python3 -I."""

    def test_step_6_asks_for_the_one_press_only_when_probe_json_holds_no_registration(self):
        self.store.put(BOX_ID, None)
        presses = []
        quick = dict(RESYNC_FAST, phase0_s=0.05, q5_runs=1)

        def on_wait(which):
            presses.append(which)
            press(self.fake)(which)

        code, items, run = self.probe(
            6, phase="no-hands", resync=quick, on_wait=on_wait, register_wait_s=2.0, register_every_s=0.01
        )
        self.assertEqual(0, code, self.log.text)
        self.assertEqual(["first"], presses, "one press")
        self.assertIn(">>> Hold the box's button about 3 seconds", self.log.text)
        self.assertTrue(self.store.box(BOX_ID).get("token"))
        self.assertNotIn("second", self.store.box(BOX_ID), "register --twice is dropped")
        conformance.register(
            client_for(self.fake), self.store, wait_s=2.0, every_s=0.01, log=self.log, on_wait=on_wait, out_dir=self.out
        )
        self.assertEqual(["first"], presses, "registered already: no second press")
        self.assertIn("registered with this box already", self.log.text)

    def test_the_command_line_opens_the_bridge_recorder_under_python_isolated_and_a_sigterm_ends_it(self):
        bridge = recorder_tests.FakeBridge(
            [recorder_tests.Plan([("1:0", recorder_tests.area_event(status="active", rid=AREA0))])]
        )
        self.addCleanup(bridge.stop)
        key_file = os.path.join(self.tmp, "bridge.key")
        with open(key_file, "w", encoding="utf-8") as handle:
            handle.write(recorder_tests.KEY)
        os.chmod(key_file, 0o600)
        command = [
            sys.executable, "-I", SCRIPT, "hands", "--step", "6", "--phase", "visit1", "--window", "1",
            "--address", "127.0.0.1:%d" % self.fake.port, "--cafile", ca.ensure_ca(CERTS),
            "--probe-file", self.store.path, "--out", self.out, "--pace-ms", "0",
            "--bridge-key-file", key_file, "--bridge-address", "127.0.0.1", "--bridge-port", str(bridge.port),
            "--bridge-cafile", ca.ensure_ca(CERTS),
        ]  # fmt: skip
        proc = subprocess.Popen(command, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
        self.addCleanup(lambda: proc.poll() is None and proc.kill())
        lines = queue.Queue()
        threading.Thread(target=lambda: [lines.put(line) for line in proc.stdout], daemon=True).start()
        seen, end = [], time.monotonic() + 30
        while time.monotonic() < end and not any("the bridge recorder is listening" in line for line in seen):
            try:
                seen.append(lines.get(timeout=0.2))
            except queue.Empty:
                pass
        self.assertTrue(any("the bridge recorder is listening" in line for line in seen), "".join(seen))
        proc.send_signal(signal.SIGTERM)
        proc.wait(timeout=60)
        while not lines.empty():
            seen.append(lines.get())
        text = "".join(seen)
        self.assertEqual(130, proc.returncode, text)
        self.assertEqual(1, len(bridge.requests))
        self.assertEqual(recorder_tests.KEY, bridge.requests[0][2]["hue-application-key"])
        for secret in (recorder_tests.KEY, "127.0.0.1", self.store.box(BOX_ID)["token"]):
            self.assertNotIn(secret, text)
            for name in files_under(self.out):
                with open(name, encoding="utf-8") as handle:
                    self.assertNotIn(secret, handle.read(), name)
        self.assertRestored()
        self.assertFalse(os.path.exists(self.pending))


# -- #602: the restore at rest awake, and the opt-in measurements --------------------------------------


class Stuck:
    """SB132 and SB138 on the fake (the module's text), wrapping its request(). `autosync` plays AF16 as well:
    a wake by a request onto an input with a picture whose linkAutoSync is 1 starts a sync by itself. Runs under
    the fake's lock: from its request(), or through fake.call."""

    def __init__(self, fake, autosync=False):
        self.box = fake.box
        self.real = fake.box.request
        self.autosync = autosync
        st = self.box.state()
        self.truth = {k: v["status"] for k, v in st["hdmi"].items() if k.startswith("input")}  # the sources
        self.shown = dict(self.truth)
        self.slept_on = st["execution"]["hdmiSource"]
        self.good = {self.slept_on}  # the inputs with a picture since the last wake
        self.box.request = self.request

    def _now(self):
        e = self.box.state()["execution"]
        return e["mode"], e["hdmiSource"]

    def _apply(self):
        for k, truth in self.truth.items():
            status = truth if truth != "linked" or k in self.good else "plugged"
            if self.shown.get(k) != status:
                self.box.set("hdmi.%s.status" % k, status)
                self.shown[k] = status
                if status == "linked":
                    getattr(self.box, "_lost", set()).discard(k)

    def request(self, method, path, headers=None, body=None):
        before = self._now()
        out = self.real(method, path, headers, body)
        after = self._now()
        if before[0] != "powersave" and after[0] == "powersave":
            self.slept_on, self.good = before[1], set()  # asleep after being awake on before[1]
        elif before[0] == "powersave" and after[0] != "powersave":
            self.good = {after[1]} if after[1] == self.slept_on else set()
            self._apply()
            auto = self.box.state()["behavior"].get(after[1], {}).get("linkAutoSync") == 1
            if self.autosync and auto and after[0] == "passthrough" and self.shown.get(after[1]) == "linked":
                self.real("PUT", "/api/v1/execution", headers, {"syncActive": True})  # the box's own (AF16)
        self._apply()
        return out

    def signal(self, k, status):
        """The source on k on (linked) or off (plugged), as the room turns it: a dark input stays dark."""
        self.truth[k] = status
        if status == "linked" and k not in self.good:
            return
        self.box.event("signal", input=k, status=status)
        self.shown[k] = status


class AwakeCase(StepCase):
    """A fake HSB2 with the probe registered, the stuck input of Stuck on (unless `stuck` is false), starts with
    no link syncing as the fake's default; every PUT the probe sends is kept in self.puts."""

    stuck = True
    autosync = False

    def setUp(self):
        super().setUp()
        self.option("never_linked_syncs", True)
        self.token = self.store.box(BOX_ID)["token"]
        self.emulation = None
        if self.stuck:
            self.emulation = self.fake.call(lambda box: Stuck(self.fake, autosync=self.autosync))
        self.puts = []
        self.start = self.state()

    def client(self, *observers):
        c = client_for(self.fake)
        c.observers.append(lambda m, p, b, a: self.puts.append((p, b, a.status)) if m == "PUT" else None)
        c.observers.extend(observers)
        return c

    def put_box(self, body, path="/execution"):
        """A write from another client (the Hue Sync app), to set the box up."""
        status, answer = self.fake.call(lambda box: box.request("PUT", path, model.auth(self.token), body))
        self.assertEqual(200, status, answer)

    def signal(self, k, status):
        self.fake.call(lambda box: self.emulation.signal(k, status))

    def asleep_on(self, k):
        self.put_box({"hdmiSource": k})
        self.put_box({"mode": "powersave"})

    def picture(self):
        return conformance.picture_of(self.state(), "input1")

    def executions(self):
        return [b for p, b, s in self.puts if p == "/execution"]

    def measure(self, step, *observers, **options):
        opts = dict(FAST, measure=MEASURE_FAST)
        opts.update(options)
        return conformance.measure_probe(
            self.client(*observers), self.store, step, out_dir=self.out, log=self.log, **opts
        )  # fmt: skip

    def assertAlone(self, bodies):
        for body in bodies:
            if "hdmiActive" in body:
                self.assertEqual({"hdmiActive": True}, body, "a wake goes alone (AR2)")

    def assertNoSecret(self):
        secrets = [self.token, BOX_ID, BOX_ID.lower(), ADDRESS, "127.0.0.1"]
        for name in files_under(self.out):
            with open(name, encoding="utf-8") as handle:
                text = handle.read()
            for secret in secrets:
                self.assertNotIn(secret, text, "%s holds %r" % (name, secret[:6]))
        self.assertNotIn(self.token, self.log.text)


@unittest.skipIf(FAKE_MISSING, FAKE_MISSING or "")
class TestRestoreAwake(AwakeCase):
    """The restore ends with the box awake on its wired input with a picture, by the cure there when it has none,
    never asleep on another input; the power-save check leaves the box seated on its input."""

    def test_a_sync_with_no_picture_at_the_start_is_cured_by_the_restore(self):
        self.asleep_on("input2")
        self.put_box({"hdmiActive": True, "hdmiSource": "input1", "mode": "video", "syncActive": True})
        self.assertIs(False, self.picture(), "stuck: the one-PUT start after a sleep elsewhere (AF18)")
        self.assertEqual("video", conformance.mode_of(self.state()), "and syncing (AF6)")
        self.start = self.state()
        code, final, run = conformance.run_probe(self.client(), self.store, only=["SB2"], out_dir=self.out,
                                                 log=self.log, **FAST)  # fmt: skip
        self.assertEqual(0, code, self.log.text)
        self.assertIs(True, self.picture(), self.log.text)
        self.assertEqual("video", conformance.mode_of(self.state()))
        self.assertIn("restore: no picture on input1: the cure there", self.log.text)
        bodies = self.executions()
        sleep = bodies.index({"mode": "powersave"})
        self.assertEqual([{"hdmiActive": True}, {"mode": "video", "syncActive": True}], bodies[sleep + 1 : sleep + 3])
        self.assertAlone(bodies)
        self.assertRestored()

    def test_a_snapshot_in_power_save_comes_back_awake_on_its_input(self):
        self.asleep_on("input2")
        self.start = self.state()
        code, final, run = conformance.run_probe(self.client(), self.store, only=["SB2"], out_dir=self.out,
                                                 log=self.log, **FAST)  # fmt: skip
        self.assertEqual(0, code, self.log.text)
        st = self.state()
        self.assertEqual(("passthrough", "input2"), (conformance.mode_of(st), st["execution"]["hdmiSource"]))
        self.assertEqual({"hdmiActive": True}, self.executions()[-1], "the last power write is a wake")
        self.assertNotIn({"hdmiSource": "input2", "hdmiActive": True}, self.executions())
        self.assertRestored()

    def test_the_wired_input_named_is_where_the_box_ends_with_a_picture(self):
        self.asleep_on("input2")
        self.start = self.state()
        code, final, run = conformance.run_probe(self.client(), self.store, only=["SB2"], out_dir=self.out,
                                                 log=self.log, wired="input1", **FAST)  # fmt: skip
        self.assertEqual(0, code, self.log.text)
        st = self.state()
        self.assertEqual(("passthrough", "input1"), (conformance.mode_of(st), st["execution"]["hdmiSource"]))
        self.assertIs(True, self.picture(), "woken on input2, moved to input1 (at risk), then cured there")
        bodies = self.executions()
        self.assertEqual([{"hdmiActive": True}, {"hdmiSource": "input1"}], bodies[:2])
        self.assertIn({"mode": "powersave"}, bodies[2:])
        self.assertAlone(bodies)
        self.assertEqual([], conformance.restore_diff(self.start, st, wired="input1"))
        with self.assertRaisesRegex(conformance.ProbeError, "no input input9"):
            conformance.run_probe(self.client(), self.store, only=["SB2"], out_dir=self.out, log=self.log,
                                  wired="input9", **FAST)  # fmt: skip

    def test_the_power_save_check_leaves_the_box_seated_on_its_input(self):
        code, final, run = conformance.run_probe(self.client(), self.store, only=["SB35"], out_dir=self.out,
                                                 log=self.log, **FAST)  # fmt: skip
        self.assertEqual(0, code, self.log.text)
        for rule in ("SB31", "SB32", "SB34", "SB35", "SB38", "SB39", "SB50", "SB55"):
            self.assertEqual("confirmed", conformance.combine(run.v.items[rule]), (rule, run.v.items[rule]))
        bodies = self.executions()
        sb55 = bodies.index({"hdmiActive": True, "hdmiSource": "input2", "syncActive": True})
        self.assertEqual([{"mode": "powersave"}, {"hdmiActive": True}], bodies[sb55 + 3 : sb55 + 5], bodies[sb55:])
        self.assertNotIn("restore: no picture", self.log.text, "the check left a picture behind it")
        self.assertIs(True, self.picture())
        self.assertRestored()


@unittest.skipIf(FAKE_MISSING, FAKE_MISSING or "")
class TestRestoreHoldsAutoSync(AwakeCase):
    """A wired input whose first linkAutoSync is 1 is held at 0 while the restore wakes a box that is not to sync
    (it would sync by itself, AF16), and gets its 1 back once the input reads linked."""

    autosync = True
    linkauto = 1

    def setUp(self):
        super().setUp()
        self.asleep_on("input2")
        self.put_box({"hdmiActive": True})
        self.put_box({"hdmiSource": "input1"})
        self.start = self.state()
        self.assertEqual("passthrough", conformance.mode_of(self.start))
        self.assertIs(False, self.picture(), "at risk: woken on input2, then input1")

    def test_the_wired_inputs_auto_sync_is_held_through_the_restores_wake(self):
        code, final, run = conformance.run_probe(self.client(), self.store, only=["SB2"], out_dir=self.out,
                                                 log=self.log, **FAST)  # fmt: skip
        self.assertEqual(0, code, self.log.text)
        st = self.state()
        self.assertEqual("passthrough", conformance.mode_of(st), "no sync by itself")
        self.assertIs(True, self.picture())
        self.assertEqual(1, st["behavior"]["input1"]["linkAutoSync"])
        order = [(p, b) for p, b, s in self.puts]
        dig = conformance.dig
        held = next(i for i, (p, b) in enumerate(order) if p == "/behavior" and dig(b, "input1.linkAutoSync") == 0)
        sleep = order.index(("/execution", {"mode": "powersave"}))
        back = max(i for i, (p, b) in enumerate(order) if p == "/behavior" and dig(b, "input1.linkAutoSync") == 1)
        self.assertLess(held, sleep)
        self.assertGreater(back, sleep)
        self.assertEqual(0, order[held][1]["input1"]["linkAutoSync"])
        self.assertEqual(sorted(self.start["behavior"]["input1"]), sorted(order[held][1]["input1"]), "whole")
        self.assertRestored()

    def test_without_the_hold_the_box_would_end_syncing(self):
        with mock.patch.object(conformance.Run, "_autosync_hold", return_value=None):
            code, final, run = conformance.run_probe(self.client(), self.store, only=["SB2"], out_dir=self.out,
                                                     log=self.log, **FAST)  # fmt: skip
        self.assertEqual(1, code, "the restore reads incomplete")
        self.assertEqual("video", conformance.mode_of(self.state()))


@unittest.skipIf(FAKE_MISSING, FAKE_MISSING or "")
class TestMeasure(AwakeCase):
    """The opt-in measurements against the fake, the stuck input played by Stuck, the owner's room by its events."""

    def room(self, step, phase):
        if step == "AM6" or step == "AM8":
            self.signal("input1", "plugged" if phase.startswith("off") else "linked")
        elif step == "AM13":
            self.fake.call(lambda box: box.event("reboot"))

    def done(self, step, code, result, run):
        self.assertEqual(0, code, self.log.text)
        self.assertRestored()
        self.assertFalse(os.path.exists(self.pending))
        with open(os.path.join(self.out, "measure.json"), encoding="utf-8") as handle:
            self.assertIn(step, json.load(handle)["steps"])
        with open(os.path.join(self.out, "measure-report.md"), encoding="utf-8") as handle:
            report = handle.read()
        self.assertIn("## %s:" % step, report)
        self.assertIn("**Decides:** %s" % result["decision"], report)
        self.assertNoSecret()
        return report

    def test_am24_the_box_wide_keys_land_read_back_and_change_nothing(self):
        code, result, run = self.measure("am24")
        self.done("AM24", code, result, run)
        for rule in ("SB60", "SB61", "SB62", "SB63"):
            self.assertEqual("confirmed", conformance.combine(run.v.items[rule]), run.v.items[rule])
        writes = {key: [w["value"] for w in r["writes"]] for key, r in result["keys"].items()}
        self.assertEqual(
            {"inactivePowersave": [0, 10000, 20], "cecPowersave": [0, 1], "usbPowersave": [1, 0],
             "hpdInputSwitch": [1, 0]}, writes,
        )  # fmt: skip
        self.assertIn("4.9's settings write as built", result["decision"])
        self.assertEqual([], [p for p, b, s in self.puts if p == "/execution"], "no execution write")

    def test_am25_a_partial_input_object_is_merged(self):
        code, result, run = self.measure("AM25")
        self.done("AM25", code, result, run)
        self.assertTrue(result["merged"])
        self.assertEqual(
            [("input1", "linkAutoSync", 1), ("input2", "cecInputSwitch", 0), ("input2", "hpdInputPortSwitch", 1),
             ("input2", "linkAutoSync", 1)],
            [(w["input"], w["key"], w["value"]) for w in result["writes"]],
        )  # fmt: skip
        self.assertIn("own.WHOLE_INPUT stays false", result["decision"])

    def test_am25_a_box_that_replaces_the_input_object(self):
        real = self.fake.box.request

        def replaces(method, path, headers=None, body=None):
            data = json.loads(body) if isinstance(body, (bytes, str)) and body else body
            out = real(method, path, headers, body)
            if method == "PUT" and str(path).endswith("/behavior") and out[0] == 200 and isinstance(data, dict):
                for port, inner in data.items():
                    if isinstance(inner, dict) and len(inner) == 1:
                        for key in self.fake.box.state()["behavior"][port]:
                            if key not in inner:
                                self.fake.box.set("behavior.%s.%s" % (port, key), 0)
            return out

        self.fake.box.request = replaces
        code, result, run = self.measure("AM25")
        self.done("AM25", code, result, run)
        self.assertFalse(result["merged"])
        self.assertEqual("contradicted", conformance.combine(run.v.items["SB60"]))
        self.assertIn("own.WHOLE_INPUT = true", result["decision"])

    def test_am30_sr3_a_box_only_a_read_on_its_input_is_cured(self):
        code, result, run = self.measure("AM30")
        self.done("AM30", code, result, run)
        self.assertTrue(result["sr3"])
        self.assertEqual([True, True], [r["picture"] for r in result["runs"]])
        self.assertEqual("confirmed", conformance.combine(run.v.items["SB135"]))
        self.assertIn("SR3 holds", result["decision"])
        self.assertAlone(self.executions())

    def test_am32_the_cure_after_each_stuck_route(self):
        code, result, run = self.measure("AM32")
        self.done("AM32", code, result, run)
        self.assertEqual(["one_put", "one_put", "asleep_select"], [r["route"] for r in result["runs"]])
        self.assertEqual([True] * 3, [r["stuck"] for r in result["runs"]])
        self.assertEqual([True] * 3, [r["picture"] for r in result["runs"]])
        for rule in ("SB132", "SB138", "SB140"):
            self.assertEqual("confirmed", conformance.combine(run.v.items[rule]), run.v.items[rule])
        self.assertIn("the cure holds", result["decision"])
        self.assertIn("AF17 route", result["decision"])
        bodies = self.executions()
        one_put = {"hdmiActive": True, "hdmiSource": "input1", "mode": "video", "syncActive": True}
        self.assertEqual(2, bodies.count(one_put), "the measured stuck PUT, sent on purpose")
        self.assertAlone([b for b in bodies if b != one_put])
        for entry in result["runs"]:
            self.assertGreaterEqual(entry["wake"], entry["asleep"], "the wake after the read that shows it asleep")
        with open(os.path.join(self.out, "measure.json"), encoding="utf-8") as handle:
            rows = json.load(handle)["steps"]["AM32"]["rows"]
        self.assertTrue(rows and all("mode" in r for r in rows if r.get("read", True)))

    def test_am6_the_room_off_and_on_around_a_wake_elsewhere(self):
        code, result, run = self.measure("AM6", on_prompt=self.room)
        report = self.done("AM6", code, result, run)
        by = {r["variant"]: r for r in result["runs"]}
        self.assertFalse(by["a"]["picture"], "at risk: dark at Room On")
        self.assertTrue(by["b"]["picture"], "SR4: the sleep and wake on input1 first")
        self.assertTrue(by["c"]["picture"] and by["c"]["cured"], "SR0: the cure after the start")
        self.assertIn("SR4 works", result["decision"])
        self.assertEqual(6, self.log.text.count(">>> Turn the room"), "one ask at a time: off and on, three times")
        self.assertIn("(c) a picture", report)
        code, result, run = self.measure("AM6", on_prompt=self.room, variant="b")
        self.assertEqual(["b"], [r["variant"] for r in result["runs"]])

    def test_am8_the_idle_timer_at_one_minute(self):
        def idle(method, path, body, answer):  # the fake has no idle timer: its minute passes at once
            if method == "PUT" and path == "/behavior" and body == {"inactivePowersave": 1} and answer.status == 200:
                self.fake.call(lambda box: box.event("idle", minutes=1))

        code, result, run = self.measure("AM8", idle, on_prompt=self.room)
        self.done("AM8", code, result, run)
        by = {r["variant"]: r for r in result["runs"]}
        self.assertTrue(by["off"]["expected"] and by["off"]["slept_s"] is not None)
        self.assertFalse(by["linked"]["expected"] or by["linked"]["slept_s"] is not None)
        self.assertEqual("confirmed", conformance.combine(run.v.items["SB77"]))
        self.assertEqual(20, self.state()["behavior"]["inactivePowersave"])

    def test_am13_the_settings_across_a_restart(self):
        code, result, run = self.measure("AM13", on_prompt=self.room)
        self.done("AM13", code, result, run)
        self.assertTrue(result["persisted"])
        self.assertEqual({"inactivePowersave": 0, "cecPowersave": 0, "usbPowersave": 0, "hpdInputSwitch": 0},
                         result["kept"])  # fmt: skip
        self.assertEqual("confirmed", conformance.combine(run.v.items["SB120"]))
        self.assertGreater(result["silence_s"], 0)

    def test_a_step_that_needs_a_picture_says_why_and_restores(self):
        self.signal("input1", "plugged")
        self.start = self.state()
        code, result, run = self.measure("AM30")
        self.assertEqual(1, code)
        self.assertIn("AM30 needs a picture on input1", result["skipped"])
        self.assertRestored()
        with open(os.path.join(self.out, "measure-report.md"), encoding="utf-8") as handle:
            self.assertIn("Not done: AM30 needs a picture", handle.read())

    def test_the_measurements_go_into_the_report_and_bad_arguments_stop_before_the_box(self):
        code, result, run = self.measure("AM24")
        path, final = conformance.write_report(self.out)
        with open(path, encoding="utf-8") as handle:
            self.assertIn("measure AM24", handle.read())
        before = len(self.fake.recent(1000))
        for step, kwargs, text in (
            ("AM99", {}, "no measurement"), ("AM24", {"variant": "a"}, "no --variant"),
            ("AM6", {"variant": "d"}, "the variants a, b, c"),
        ):  # fmt: skip
            with self.subTest(step=step), self.assertRaisesRegex(conformance.ProbeError, text):
                self.measure(step, **kwargs)
        self.assertEqual(before, len(self.fake.recent(1000)), "nothing reached the box")
        with self.assertRaisesRegex(conformance.ProbeError, "--away"):
            self.measure("AM30", away="input1")


@unittest.skipIf(FAKE_MISSING, FAKE_MISSING or "")
class TestMeasureAutoSync(AwakeCase):
    """AM31 with the box's own auto-sync at a wake played (AF16)."""

    autosync = True

    def test_am31_auto_sync_at_a_wake_the_stop_and_linkautosync_0(self):
        code, result, run = self.measure("AM31")
        self.assertEqual(0, code, self.log.text)
        self.assertIsNotNone(result["auto_s"])
        self.assertIs(False, result["again"])
        self.assertIs(False, result["auto_off"])
        for rule in ("SB139", "SB73"):
            self.assertEqual("confirmed", conformance.combine(run.v.items[rule]), run.v.items[rule])
        self.assertIn("8.4's stop holds", result["decision"])
        self.assertIn("matters only while the setting is on", result["decision"])
        self.assertEqual(0, self.state()["behavior"]["input1"]["linkAutoSync"], "its first value")
        self.assertRestored()


@unittest.skipIf(FAKE_MISSING, FAKE_MISSING or "")
class TestMeasurePlainFake(AwakeCase):
    """The fake as it is (no stuck input): AM32 finds nothing to cure and says so."""

    stuck = False

    def test_am32_on_a_box_that_never_gets_stuck(self):
        code, result, run = self.measure("AM32")
        self.assertEqual(0, code, self.log.text)
        self.assertEqual([False] * 3, [r["stuck"] for r in result["runs"]])
        self.assertEqual("contradicted", conformance.combine(run.v.items["SB132"]))
        self.assertNotIn("SB138", run.v.items)
        self.assertIn("did not get stuck", result["decision"])
        self.assertRestored()

    @unittest.skipUnless(model and "stuck_input" in getattr(model, "OPTIONS", {}), "the fake has no stuck_input yet")
    def test_the_fakes_own_stuck_input_is_cured_by_the_restore(self):
        try:
            self.option("stuck_input", True)
        except ValueError as error:
            self.skipTest("the fake's stuck_input takes another value: %s" % error)
        self.asleep_on("input2")
        self.put_box({"hdmiActive": True, "hdmiSource": "input1", "mode": "video", "syncActive": True})
        # The cure's real numbers on the fake's clock (its time_scale), in case the fake times the cure.
        cure = {k: v / self.time_scale for k, v in conformance.CURE_DEFAULTS.items() if k != "tries"}
        code, final, run = conformance.run_probe(self.client(), self.store, only=["SB2"], out_dir=self.out,
                                                 log=self.log, **dict(FAST, cure=dict(cure, tries=2)))  # fmt: skip
        self.assertIs(True, self.picture(), self.log.text)


FAKE_602 = bool(model) and {"stuck_input", "wake_auto_sync"} <= set(getattr(model, "OPTIONS", {}))


@unittest.skipIf(FAKE_MISSING, FAKE_MISSING or "")
@unittest.skipUnless(FAKE_602, "the fake has no stuck_input or wake_auto_sync yet (agent G's #602 options)")
class TestMeasureOnTheFakesOwnOptions(StepCase):
    """The measurements against the fake's own SB132 to SB139 (stuck_input, wake_auto_sync), the probe's real
    numbers on the fake's clock, so the box's times are the house's."""

    time_scale = 40.0

    def setUp(self):
        super().setUp()
        self.option("never_linked_syncs", True)
        self.option("stuck_input", True)
        self.start = self.state()

    def measure(self, step, **options):
        scale = self.time_scale
        measure = {k: v / scale for k, v in conformance.MEASURE_DEFAULTS.items()}
        cure = {k: v / scale for k, v in conformance.CURE_DEFAULTS.items() if k != "tries"}
        opts = dict(FAST, measure=dict(measure, every_s=0.01), cure=dict(cure, tries=2))
        opts.update(options)
        return conformance.measure_probe(client_for(self.fake), self.store, step, out_dir=self.out, log=self.log,
                                         **opts)  # fmt: skip

    def room(self, _step, phase):
        status = "plugged" if phase.startswith("off") else "linked"
        self.fake.call(lambda box: box.event("signal", input="input1", status=status))

    def test_am32_and_am30_cure_the_fakes_stuck_input(self):
        code, result, run = self.measure("AM32")
        self.assertEqual(0, code, self.log.text)
        self.assertEqual([True] * 3, [r["stuck"] for r in result["runs"]], result["runs"])
        self.assertEqual([True] * 3, [r["picture"] for r in result["runs"]])
        self.assertIn("the cure holds", result["decision"])
        self.assertRestored()
        code, result, run = self.measure("AM30")
        self.assertEqual(0, code, self.log.text)
        self.assertTrue(result["sr3"], result["runs"])
        self.assertRestored()

    def test_am6_on_the_fake(self):
        code, result, run = self.measure("AM6", on_prompt=self.room)
        self.assertEqual(0, code, self.log.text)
        by = {r["variant"]: r for r in result["runs"]}
        self.assertEqual((False, True, True), (by["a"]["picture"], by["b"]["picture"], by["c"]["picture"]))
        self.assertRestored()

    def test_am31_with_the_fakes_auto_sync_at_a_wake(self):
        self.option("wake_auto_sync", True)
        code, result, run = self.measure("AM31")
        self.assertEqual(0, code, self.log.text)
        self.assertIsNotNone(result["auto_s"], result)
        self.assertEqual("confirmed", conformance.combine(run.v.items["SB139"]))
        self.assertEqual("confirmed", conformance.combine(run.v.items["SB73"]), "linkAutoSync 0: no sync")
        self.assertRestored()


class TestMeasureCommand(unittest.TestCase):
    """measure on the command line, under python3 -I; nothing reaches an address."""

    def run_script(self, *args):
        return subprocess.run([sys.executable, "-I", SCRIPT, "measure", *args], capture_output=True, text=True,
                              timeout=60, check=False)  # fmt: skip

    def test_list_usage_and_a_step_that_does_not_exist(self):
        result = self.run_script("--list")
        self.assertEqual(0, result.returncode, result.stderr)
        lines = result.stdout.strip().splitlines()
        self.assertEqual(list(conformance.MEASURE_STEPS), [line.split(".", 1)[0] for line in lines])
        self.assertIn("--variant a|b|c", result.stdout)
        self.assertEqual(2, self.run_script().returncode, "no step: the list, and usage")
        result = self.run_script("--step", "AM99", "--address", "127.0.0.1:9")
        self.assertEqual(1, result.returncode)
        self.assertIn("no measurement AM99", result.stderr)

    def test_steps_are_named_as_the_contract_names_them(self):
        self.assertEqual("AM24", conformance.normalise_step("am24"))
        self.assertEqual("AM6", conformance.normalise_step("6"))
        with self.assertRaises(conformance.ProbeError):
            conformance.normalise_step("AM2")  # ran on 2026-12-04 from a one-off script: no step
        self.assertEqual(
            ["AM13", "AM24", "AM25", "AM30", "AM31", "AM32", "AM6", "AM8"], sorted(conformance.MEASURE_STEPS)
        )
        with open(os.path.join(ROOT, "docs", "syncbox-awake-design.md"), encoding="utf-8") as handle:
            contract = handle.read()
        for step in conformance.MEASURE_STEPS:
            self.assertRegex(contract, r"\| %s \|" % step, "section 14 has a row for %s" % step)

    def test_the_report_of_measurements_reads_measure_json(self):
        with tempfile.TemporaryDirectory() as tmp:
            conformance._write_json(os.path.join(tmp, "measure.json"), {"version": 1, "steps": {
                "AM25": {"time": "t", "runs": [{"text": "input1.linkAutoSync 0: merged"}], "decision": "D25"},
                "AM6": {"time": "t", "skipped": "AM6 needs the owner"},
            }})  # fmt: skip
            path, printout = conformance.write_measure_report(tmp)
            with open(path, encoding="utf-8") as handle:
                text = handle.read()
        self.assertLess(text.index("## AM6:"), text.index("## AM25:"), "in the steps' order")
        self.assertIn("- input1.linkAutoSync 0: merged", text)
        self.assertIn("Not done: AM6 needs the owner", text)
        self.assertEqual(["AM25: D25"], printout)


class TestSection16(unittest.TestCase):
    """docs/syncbox-behaviour.md §16 against the probe: table A's rules are checked by `run`, table B's
    steps are the probe's hands-on steps (at most 10) and settle the rules they name, every [assumed]
    rule is in A, B or C."""

    @classmethod
    def setUpClass(cls):
        with open(BEHAVIOUR, encoding="utf-8") as handle:
            text = handle.read()
        cls.section = text.split("## 16.", 1)[1]
        cls.rules = dict(conformance.behaviour_rules(BEHAVIOUR))

    def table(self, letter):
        part = re.split(r"^### ", self.section, flags=re.M)
        found = [p for p in part if p.startswith("%s." % letter)]
        self.assertEqual(1, len(found), "§16 has one table %s" % letter)
        return found[0]

    def test_table_a_rules_are_the_runs(self):
        checked = {"SB3", "SB4", "SB8", "SB10", "SB11", "SB90", "SB113"}
        for _, _, rules, _ in conformance.CHECKS:
            checked |= set(rules)
        a = set(re.findall(r"^\| (SB\d+) \|", self.table("A"), re.M))
        self.assertTrue(a)
        self.assertEqual(set(), a - checked, "table A names rules no check of `run` covers")

    def test_table_b_steps_are_the_probes(self):
        b = self.table("B")
        steps = [int(n) for n in re.findall(r"^\| (\d+) \|", b, re.M)]
        self.assertEqual(sorted(conformance.HANDS_STEPS), steps)
        self.assertLessEqual(len(steps), 10)
        for rule, step in re.findall(r"^\| (SB\d+) \| (\d+) \|", b, re.M):
            self.assertIn(rule, conformance.HANDS_STEPS[int(step)][2], "%s is not settled by step %s" % (rule, step))

    def test_every_assumed_rule_is_in_a_table(self):
        found = set(re.findall(r"^\| (SB\d+) \|", self.section, re.M))
        missing = sorted(r for r, assumed in self.rules.items() if assumed and r not in found)
        self.assertEqual([], missing)


if __name__ == "__main__":
    unittest.main()
