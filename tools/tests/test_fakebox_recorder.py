"""The bridge event-stream recorder (tools/fakebox/recorder.py, #586) against a fake bridge.

The recorder is the read-only half of the resync probe's record (docs/syncbox-resync-design.md 13.0): one
GET /eventstream/clip/v2 with the application key from a 0600 file outside the repository, the entertainment
area's status and streamer and the lamps' mode with this VM's clock. Here a small TLS server under the fake CA
plays the bridge: it sends server-sent events, closes a stream, refuses a key, or presents the wrong
certificate, and the tests read what it was sent.

What is checked: the rows (kind, values, the clock, the target area); that the recorder sends one GET of
that path and nothing else, with the key only in the hue-application-key header of that GET and only after
the chain (and the bridge id, when pinned) verified; the reconnect with a Last-Event-ID; a refused key
stopping it for good; the key file's rules (0600, outside the repository, a bare key or JSON); that the key
never reaches an error, an output file, stdout or stderr, and that the bridge's address, id and every UUID
are placeholders in what is written; and the command line under python3 -I.

Nothing leaves 127.0.0.1; ports are picked free. Without the fake CA's openssl the server tests skip.

Run: python3 -m unittest discover -s tools/tests -p test_fakebox_recorder.py -v
"""

import json
import os
import re
import shutil
import socket
import ssl
import subprocess
import sys
import tempfile
import threading
import time
import unittest

TOOLS = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
ROOT = os.path.dirname(TOOLS)
sys.path.insert(0, TOOLS)

from fakebox import recorder  # noqa: E402

try:
    from fakebox import ca  # noqa: E402
except ImportError as error:
    ca = None
    SERVER_MISSING = "tools/fakebox/ca.py cannot be imported: %s" % error
else:
    SERVER_MISSING = None if shutil.which("openssl") else "the openssl command is not installed"

SCRIPT = os.path.join(TOOLS, "fakebox", "recorder.py")
KEY = "TEST-APP-KEY-NOT-REAL-0123456789"
BRIDGE_ID = "001788123ABC"  # a leaf's common name is 12 hex digits in the fake CA
AREA = "11111111-2222-4333-8444-555555555555"
LIGHT = "66666666-7777-4888-8999-aaaaaaaaaaaa"
UNSET = object()
CERTS = None


def setUpModule():
    global CERTS
    if SERVER_MISSING:
        return
    CERTS = tempfile.mkdtemp(prefix="recorder-certs-")
    ca.ensure_ca(CERTS)


def tearDownModule():
    if CERTS:
        shutil.rmtree(CERTS, ignore_errors=True)


def container(item, kind="update"):
    return json.dumps([{"creationtime": "2026-12-03T10:00:00Z", "data": [item], "id": "x", "type": kind}])


def area_event(status=UNSET, streamer=UNSET, rid=AREA):
    item = {"type": "entertainment_configuration", "id": rid}
    if status is not UNSET:
        item["status"] = status
    if streamer is not UNSET:
        item["active_streamer"] = streamer
    return container(item)


def light_event(mode, rid=LIGHT):
    return container({"type": "light", "id": rid, "mode": mode, "on": {"on": True}})


class Plan:
    """What the fake bridge does with one connection: its status, the events (id, payload) it sends, and
    whether it then closes the stream or holds it open."""

    def __init__(self, events=(), status=200, close=False, gap_s=0.02):
        self.events, self.status, self.close, self.gap_s = list(events), status, close, gap_s


class FakeBridge:
    """The bridge's event stream over TLS under the fake CA (leaf CN = the bridge id)."""

    def __init__(self, plans, bridge_id=BRIDGE_ID, wrong_ca=False):
        make = ca.ensure_wrong_box_cert if wrong_ca else ca.ensure_box_cert
        cert, key = make(bridge_id, "BSB003", CERTS)
        self.context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
        self.context.load_cert_chain(cert, key)
        self.plans = list(plans)
        self.requests = []
        self.connections = 0
        self.stopped = threading.Event()
        self.sock = socket.socket()
        self.sock.bind(("127.0.0.1", 0))
        self.sock.listen(5)
        self.sock.settimeout(0.1)
        self.port = self.sock.getsockname()[1]
        self.thread = threading.Thread(target=self._accept, daemon=True)
        self.thread.start()

    def stop(self):
        self.stopped.set()
        self.thread.join(2)
        self.sock.close()

    def _accept(self):
        while not self.stopped.is_set():
            try:
                raw, _ = self.sock.accept()
            except OSError:
                continue
            plan = self.plans[min(self.connections, len(self.plans) - 1)]
            self.connections += 1
            threading.Thread(target=self._handle, args=(raw, plan), daemon=True).start()

    def _handle(self, raw, plan):
        try:
            tls = self.context.wrap_socket(raw, server_side=True)
        except (ssl.SSLError, OSError):
            raw.close()
            return
        try:
            head = b""
            while b"\r\n\r\n" not in head:
                chunk = tls.recv(4096)
                if not chunk:
                    return
                head += chunk
            lines = head.decode("latin-1").split("\r\n")
            method, path, _ = lines[0].split(" ", 2)
            headers = {k.lower(): v.strip() for k, _, v in (line.partition(":") for line in lines[1:] if line)}
            self.requests.append((method, path, headers))
            if plan.status != 200:
                tls.sendall(b"HTTP/1.1 %d No\r\nContent-Length: 0\r\nConnection: close\r\n\r\n" % plan.status)
                return
            tls.sendall(b"HTTP/1.1 200 OK\r\nContent-Type: text/event-stream\r\nConnection: close\r\n\r\n: hi\n\n")
            for event_id, payload in plan.events:
                time.sleep(plan.gap_s)
                tls.sendall(("id: %s\ndata: %s\n\n" % (event_id, payload)).encode())
            if not plan.close:
                self.stopped.wait(10)
        except (OSError, ssl.SSLError):
            pass
        finally:
            try:
                tls.close()
            except OSError:
                pass


def wait_for(predicate, timeout=5.0):
    end = time.monotonic() + timeout
    while time.monotonic() < end:
        if predicate():
            return True
        time.sleep(0.02)
    return predicate()


def make_recorder(bridge, **kwargs):
    kwargs.setdefault("cafile", ca.ensure_ca(CERTS))
    kwargs.setdefault("backoff_s", (0.05,))
    return recorder.BridgeRecorder("127.0.0.1", KEY, port=bridge.port, **kwargs)


@unittest.skipIf(SERVER_MISSING, SERVER_MISSING or "")
class TestAgainstTheBridge(unittest.TestCase):
    def setUp(self):
        self.addCleanup(self._cleanup)
        self.stoppers = []

    def _cleanup(self):
        for stop in reversed(self.stoppers):
            stop()

    def bridge(self, *plans, **kwargs):
        bridge = FakeBridge(plans, **kwargs)
        self.stoppers.append(bridge.stop)
        return bridge

    def recording(self, bridge, **kwargs):
        rec = make_recorder(bridge, **kwargs)
        self.stoppers.append(rec.stop)
        rec.start()
        return rec

    def test_records_the_areas_status_and_streamer_and_the_lamps_mode(self):
        events = [
            ("1:0", area_event(status="active", streamer={"rid": "x", "rtype": "auth_v1"})),
            ("2:0", light_event("streaming")),
            ("3:0", area_event(status="inactive", streamer=None)),
            ("4:0", area_event(status="active", rid="99999999-0000-4000-8000-000000000000")),
            ("5:0", container({"type": "light", "id": LIGHT, "on": {"on": False}})),  # no mode: its on is kept
            ("6:0", container({"type": "grouped_light", "id": LIGHT, "mode": "x"})),  # not a light: not kept
        ]
        bridge = self.bridge(Plan(events))
        rec = self.recording(bridge, areas=[AREA])
        # An event is counted once its rows are written, so at the last one no row is still to come.
        self.assertTrue(wait_for(lambda: rec.summary()["events"] == len(events)))
        rows = [r for r in rec.rows() if r["kind"] != "note"]
        self.assertEqual(["area", "light", "area", "area", "light"], [r["kind"] for r in rows])
        self.assertEqual(("active", "auth_v1"), (rows[0]["status"], rows[0]["streamer"]))
        self.assertEqual("streaming", rows[1]["mode"])
        self.assertEqual(("inactive", None), (rows[2]["status"], rows[2]["streamer"]))
        self.assertTrue(rows[0]["target"] and rows[2]["target"])
        self.assertFalse(rows[3]["target"], "another area is recorded but not the target")
        self.assertEqual("<unchanged>", rows[3]["streamer"], "an update without active_streamer says nothing of it")
        self.assertEqual((LIGHT, False), (rows[4]["id"], rows[4]["on"]))
        self.assertNotIn("mode", rows[4], "an update without a mode says nothing of it")
        times = [r["t"] for r in rows]
        self.assertEqual(sorted(times), times)
        self.assertTrue(all(t >= 0 for t in times))
        self.assertTrue(all(re.fullmatch(r"\d{4}-\d\d-\d\dT[\d:.]+Z", r["wall"]) for r in rows))
        self.assertEqual(("inactive", None), rec.area_at(10**6))
        self.assertEqual((None, None), rec.area_at(-1))

    def test_the_clock_is_the_callers(self):
        ticks = {"now": 100.0}
        bridge = self.bridge(Plan([("1:0", area_event(status="active"))]))
        rec = self.recording(bridge, clock=lambda: ticks["now"], origin=90.0)
        self.assertTrue(wait_for(lambda: any(r["kind"] == "area" for r in rec.rows())))
        self.assertEqual(10.0, [r for r in rec.rows() if r["kind"] == "area"][0]["t"])

    def test_it_sends_one_get_with_the_key_header_and_nothing_else(self):
        bridge = self.bridge(Plan([("1:0", area_event(status="active"))]))
        rec = self.recording(bridge)
        self.assertTrue(wait_for(lambda: any(r["kind"] == "area" for r in rec.rows())))
        rec.stop()
        self.assertEqual(1, len(bridge.requests))
        method, path, headers = bridge.requests[0]
        self.assertEqual(("GET", "/eventstream/clip/v2"), (method, path))
        self.assertEqual(KEY, headers["hue-application-key"])
        self.assertEqual("text/event-stream", headers["accept"])
        self.assertEqual([("GET", "/eventstream/clip/v2")], rec.requests)
        for name, value in headers.items():
            if name != "hue-application-key":
                self.assertNotIn(KEY, value, "the key is in the one header and nowhere else")

    def test_the_module_has_no_way_to_write(self):
        with open(SCRIPT, encoding="utf-8") as handle:
            source = handle.read()
        for verb in ('"PUT"', '"POST"', '"DELETE"', '"PATCH"', "'PUT'", "'POST'", "'DELETE'", "'PATCH'"):
            self.assertNotIn(verb, source)
        self.assertEqual(1, len(re.findall(r"\.request\(", source)), "one request call")

    def test_it_reconnects_with_the_last_event_id(self):
        first = Plan([("7:0", area_event(status="active"))], close=True)
        second = Plan([("8:0", area_event(status="inactive"))])
        bridge = self.bridge(first, second)
        rec = self.recording(bridge)
        self.assertTrue(wait_for(lambda: len([r for r in rec.rows() if r["kind"] == "area"]) == 2))
        self.assertEqual(2, len(bridge.requests))
        self.assertNotIn("last-event-id", bridge.requests[0][2])
        self.assertEqual("7:0", bridge.requests[1][2]["last-event-id"])
        notes = " ".join(r["note"] for r in rec.rows() if r["kind"] == "note")
        self.assertIn("reconnecting", notes)
        self.assertEqual(1, rec.summary()["reconnects"])

    def test_a_refused_key_stops_it_for_good(self):
        bridge = self.bridge(Plan(status=403))
        rec = self.recording(bridge)
        self.assertTrue(wait_for(lambda: rec.stopped_for is not None))
        self.assertIn("refused the application key", rec.stopped_for)
        self.assertIn("403", rec.stopped_for)
        time.sleep(0.3)
        self.assertEqual(1, len(bridge.requests), "no second try with the same key")
        self.assertNotIn(KEY, json.dumps(rec.rows()))
        self.assertNotIn(KEY, rec.stopped_for)

    def test_a_certificate_of_another_root_gets_no_request_and_no_key(self):
        bridge = self.bridge(Plan(), wrong_ca=True)
        rec = self.recording(bridge)
        self.assertTrue(wait_for(lambda: rec.stopped_for is not None))
        self.assertIn("does not chain", rec.stopped_for)
        self.assertEqual([], bridge.requests, "the key never left: the chain failed before the request")
        self.assertEqual([], rec.requests)

    def test_a_pinned_bridge_id_is_checked_before_the_key_is_sent(self):
        bridge = self.bridge(Plan())
        rec = self.recording(bridge, bridge_id="001788FFFFFF")
        self.assertTrue(wait_for(lambda: rec.stopped_for is not None))
        self.assertIn("another bridge", rec.stopped_for)
        self.assertEqual([], bridge.requests)
        bridge2 = self.bridge(Plan([("1:0", area_event(status="active"))]))
        rec2 = self.recording(bridge2, bridge_id=BRIDGE_ID.lower())
        self.assertTrue(wait_for(lambda: any(r["kind"] == "area" for r in rec2.rows())))
        self.assertIsNone(rec2.stopped_for)

    def test_the_output_holds_no_key_no_address_no_id_and_placeholder_uuids(self):
        bridge = self.bridge(Plan([("1:0", area_event(status="active")), ("2:0", light_event("streaming"))]))
        rec = self.recording(bridge, areas=[AREA], bridge_id=BRIDGE_ID)
        self.assertTrue(wait_for(lambda: len([r for r in rec.rows() if r["kind"] != "note"]) >= 2))
        rec.stop()
        with tempfile.TemporaryDirectory() as tmp:
            out = os.path.join(tmp, "sub", "record.json")
            data = recorder.write_out(out, rec, {"seconds": 1})
            with open(out, encoding="utf-8") as handle:
                text = handle.read()
        self.assertEqual(1, data["version"])
        for secret in (KEY, "127.0.0.1", AREA, LIGHT, BRIDGE_ID, BRIDGE_ID.lower()):
            self.assertNotIn(secret, text)
        self.assertIn("6a7b8c9d-0000-4000-8000-0000000eb001", text)
        self.assertEqual("6a7b8c9d-0000-4000-8000-0000000eb001", data["rows"][1]["id"])

    def test_the_command_line_records_and_prints_counts_only(self):
        bridge = self.bridge(Plan([("1:0", area_event(status="active")), ("2:0", light_event("streaming"))]))
        with tempfile.TemporaryDirectory() as tmp:
            key_file = os.path.join(tmp, "bridge.key")
            with open(key_file, "w", encoding="utf-8") as handle:
                handle.write(KEY + "\n")
            os.chmod(key_file, 0o600)
            out = os.path.join(tmp, "out.json")
            result = subprocess.run(
                [sys.executable, "-I", SCRIPT, "--address", "127.0.0.1", "--port", str(bridge.port),
                 "--key-file", key_file, "--out", out, "--seconds", "1", "--cafile", ca.ensure_ca(CERTS),
                 "--area", AREA, "--bridge-id", BRIDGE_ID],
                capture_output=True, text=True, timeout=60, check=False,
            )  # fmt: skip
            self.assertEqual(0, result.returncode, result.stdout + result.stderr)
            self.assertIn("recorded 1 area rows, 1 light rows", result.stdout)
            for secret in (KEY, "127.0.0.1", AREA):
                self.assertNotIn(secret, result.stdout + result.stderr)
            with open(out, encoding="utf-8") as handle:
                data = json.load(handle)
            self.assertEqual(["area", "light"], [r["kind"] for r in data["rows"] if r["kind"] != "note"])
            written = json.dumps(data)
            for secret in (KEY, "127.0.0.1", AREA, LIGHT, BRIDGE_ID):
                self.assertNotIn(secret, written)

    def test_the_command_line_refuses_a_key_file_others_can_read(self):
        with tempfile.TemporaryDirectory() as tmp:
            key_file = os.path.join(tmp, "bridge.key")
            with open(key_file, "w", encoding="utf-8") as handle:
                handle.write(KEY)
            os.chmod(key_file, 0o644)
            result = subprocess.run(
                [sys.executable, "-I", SCRIPT, "--address", "127.0.0.1", "--key-file", key_file,
                 "--out", os.path.join(tmp, "out.json"), "--seconds", "0"],
                capture_output=True, text=True, timeout=60, check=False,
            )  # fmt: skip
        self.assertEqual(1, result.returncode)
        self.assertIn("chmod 600", result.stderr)
        self.assertNotIn(KEY, result.stdout + result.stderr)


class TestPieces(unittest.TestCase):
    def test_the_key_file_rules(self):
        with tempfile.TemporaryDirectory() as tmp, tempfile.TemporaryDirectory() as repo:

            def write(name, text, mode=0o600, folder=tmp):
                path = os.path.join(folder, name)
                with open(path, "w", encoding="utf-8") as handle:
                    handle.write(text)
                os.chmod(path, mode)
                return path

            self.assertEqual(KEY, recorder.read_key(write("bare", KEY + "\n"), repo=repo))
            self.assertEqual(KEY, recorder.read_key(write("json", json.dumps({"key": KEY})), repo=repo))
            self.assertEqual(KEY, recorder.read_key(write("user", json.dumps({"username": KEY})), repo=repo))
            for name, text, mode, why in (
                ("open", KEY, 0o640, "read by others"),
                ("world", KEY, 0o604, "read by others"),
                ("spaces", "two words here", 0o600, "no application key"),
                ("empty", "", 0o600, "no application key"),
                ("badjson", "{not json", 0o600, "not JSON"),
                ("nokey", json.dumps({"other": KEY}), 0o600, "no application key"),
            ):
                with self.subTest(name=name):
                    with self.assertRaises(recorder.RecorderError) as caught:
                        recorder.read_key(write(name, text, mode), repo=repo)
                    self.assertIn(why, str(caught.exception))
                    self.assertNotIn(KEY, str(caught.exception))
            inside = write("inside", KEY, folder=repo)
            with self.assertRaisesRegex(recorder.RecorderError, "inside the repository"):
                recorder.read_key(inside, repo=repo)
            link = os.path.join(tmp, "link")
            os.symlink(inside, link)
            with self.assertRaisesRegex(recorder.RecorderError, "inside the repository"):
                recorder.read_key(link, repo=repo)
            with self.assertRaisesRegex(recorder.RecorderError, "cannot be read"):
                recorder.read_key(os.path.join(tmp, "missing"), repo=repo)
            with self.assertRaises(recorder.RecorderError):
                recorder.read_key(tmp, repo=repo)  # a directory

    def test_the_real_repository_is_refused(self):
        path = os.path.join(ROOT, "README.md")
        with self.assertRaisesRegex(recorder.RecorderError, "inside the repository"):
            recorder.read_key(path)

    def test_the_sse_parser(self):
        parser = recorder.SSEParser()
        raw = b': hi\n\nid: 1:0\ndata: {"a": 1}\n\nid: 2:0\r\ndata: line1\r\ndata: line2\r\n\r\nevent: x\ndata: y\n\n'
        out = []
        for i in range(0, len(raw), 5):  # in chunks that cut lines
            out += parser.feed(raw[i : i + 5])
        self.assertEqual(['{"a": 1}', "line1\nline2", "y"], [e["data"] for e in out])
        self.assertEqual(["1:0", "2:0", None], [e["id"] for e in out])
        self.assertEqual("x", out[2]["event"])
        self.assertEqual("2:0", parser.last_id)
        self.assertEqual([], parser.feed(b"data: unfinished\n"))
        self.assertEqual([], parser.feed(b"id: 9"))

    def test_rows_of_keeps_only_status_streamer_and_mode(self):
        rows = recorder.rows_of(json.loads(area_event(status="active", streamer={"rtype": "auth_v1"}))[0], 1.0, "w")
        self.assertEqual(1, len(rows))
        self.assertEqual(
            {"area", "active", "auth_v1", True},
            {rows[0]["kind"], rows[0]["status"], rows[0]["streamer"], rows[0]["target"]},
        )
        self.assertEqual(
            [], recorder.rows_of({"type": "update", "data": [{"type": "room", "id": "x", "mode": "y"}]}, 1.0, "w")
        )
        self.assertEqual([], recorder.rows_of("not a container", 1.0, "w"))
        self.assertEqual([], recorder.rows_of({"data": "no"}, 1.0, "w"))

    def test_rows_of_keeps_a_lamps_state_and_scene_recalls(self):
        container = {"type": "update", "data": [
            {"type": "light", "id": "l1", "on": {"on": False}, "dimming": {"brightness": 50.2},
             "color": {"xy": {"x": 0.5, "y": 0.4}}},
            {"type": "light", "id": "l2", "mode": "streaming"},
            {"type": "light", "id": "l3", "owner": {"rid": "x"}},
            {"type": "smart_scene", "id": "s1", "state": "active"},
            {"type": "scene", "id": "s2", "status": {"active": "static"}},
        ]}  # fmt: skip
        rows = recorder.rows_of(container, 2.0, "w")
        self.assertEqual(["l1", "l2", "s1", "s2"], [r["id"] for r in rows])
        self.assertEqual((False, 50.2, [0.5, 0.4]), (rows[0]["on"], rows[0]["brightness"], rows[0]["xy"]))
        self.assertNotIn("mode", rows[0], "a field the event does not name is not written")
        self.assertEqual("streaming", rows[1]["mode"])
        self.assertEqual(("smart_scene", "active"), (rows[2]["kind"], rows[2]["status"]))
        self.assertEqual(("scene", "static"), (rows[3]["kind"], rows[3]["status"]))

    def test_scrub_replaces_the_house(self):
        scrub = recorder.Scrub("198.51.100.9", KEY, "001788ABCDEF")
        text = scrub.text("GET https://198.51.100.9/x key %s bridge 001788abcdef %s 203.0.113.5" % (KEY, AREA))
        for gone in ("198.51.100.9", KEY, "001788abcdef", AREA, "203.0.113.5"):
            self.assertNotIn(gone, text)
        self.assertIn("10.0.2.143", text)
        self.assertIn("001788fffe123abc", text)
        self.assertIn("<redacted>", text)
        self.assertEqual(scrub.uuid(AREA), scrub.uuid(AREA.upper()), "one placeholder per id")

    def test_the_command_line_runs_under_python_isolated(self):
        result = subprocess.run([sys.executable, "-I", SCRIPT, "--help"], capture_output=True, text=True, check=False)
        self.assertEqual(0, result.returncode, result.stderr)
        self.assertIn("--key-file", result.stdout)
        result = subprocess.run([sys.executable, "-I", SCRIPT], capture_output=True, text=True, check=False)
        self.assertEqual(2, result.returncode)

    def test_a_cafile_that_is_missing_is_refused(self):
        with self.assertRaises(recorder.RecorderError):
            recorder.pinned_context("/nonexistent/hue_ca_bundle.pem")
        recorder.pinned_context(recorder.DEFAULT_CAFILE)


if __name__ == "__main__":
    unittest.main()
