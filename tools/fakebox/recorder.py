#!/usr/bin/env python3
"""A read-only recorder of the Hue bridge's event stream (#586, docs/syncbox-resync-design.md 13.0).

The resync probe (tools/fakebox/conformance.py, `hands --step 6`) records the sync box's own readings
every half second. This is the other half of that record: what the bridge says about the entertainment
area the box streams to and about the lamps, with this VM's clock beside the box's rows, so Q5 (is the
bridge's stream slot freed at once after the box stops?) and the put-back and keep window of the
bridge driver (7.5) can be read against the same timeline.

It reads one thing and writes nothing: one GET /eventstream/clip/v2 (server-sent events), on one
connection, reconnected with a Last-Event-ID after a break. It records only

  area   an entertainment_configuration's `status` and `active_streamer` (who streams: the rtype)
  light  a light's `mode` (normal or streaming)

each with the VM's timestamp (seconds on the caller's clock, and the wall time). Nothing else of an
event is kept.

THE KEY. The bridge's application key comes from a file outside the repository (--key-file, mode 0600:
a file that group or others can read is refused, and so is one under the repository) holding the key
alone or a JSON object with a "key". It is read once, sent only as the hue-application-key header of that one
GET and only after the TLS chain has been verified, and never printed, logged, put in an error or in
any output: every output passes through a scrubber that turns the key into <redacted>, the bridge's
address and id into placeholders (10.0.2.143, 001788fffe123abc) and every UUID into a placeholder.

TLS. The chain must verify against Signify's roots that the bridge driver pins
(src/hue_bridge/certs/hue_ca_bundle.pem); the host name is not checked (the leaf names the bridge's id,
not its address). --bridge-id also pins that id, as the box's identity check does. A bridge that
answers 401 or 403 is refusing the key: the recorder stops for good and says so.

  python3 -I tools/fakebox/recorder.py --address A --key-file F --out PATH [--seconds N] [--area ID ...]
      [--bridge-id ID] [--port P] [--cafile PATH]

records for --seconds (default 600) or until SIGINT, SIGTERM or SIGHUP, writes PATH (JSON, scrubbed) and
prints counts only. Exit codes: 0 done, 1 it could not run (key file, TLS, refused key), 2 usage, 130
interrupted. Standard library only; runs under python3 -I.

As a module (conformance.py uses it): BridgeRecorder(address, key, ...).start() / .stop() / .rows() /
.area_at(t) / .summary(); read_key(path); Scrub(address, key, bridge_id).
"""

import argparse
import contextlib
import datetime
import http.client
import json
import os
import re
import signal
import socket
import ssl
import sys
import threading
import time

TOOLS = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
ROOT = os.path.dirname(TOOLS)
DEFAULT_CAFILE = os.path.join(ROOT, "src", "hue_bridge", "certs", "hue_ca_bundle.pem")

STREAM_PATH = "/eventstream/clip/v2"
KEY_HEADER = "hue-application-key"
CONNECT_TIMEOUT_S = 10.0
IDLE_S = 90.0  # the bridge sends no keepalive; a silent stream is opened again after this
BACKOFF_S = (1.0, 2.0, 4.0)
DEFAULT_SECONDS = 600.0

PLACEHOLDER_BRIDGE_ADDRESS = "10.0.2.143"
PLACEHOLDER_BRIDGE_ID = "001788fffe123abc"
REDACTED = "<redacted>"

UUID_RE = re.compile(r"\b[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}\b")
IPV4_RE = re.compile(r"\b(?:\d{1,3}\.){3}\d{1,3}\b")
KEY_RE = re.compile(r"^[\x21-\x7e]{8,200}$")  # printable, no space: nothing that could split a header
KEY_FIELDS = ("key", "hue-application-key", "application_key", "applicationKey", "username")


class RecorderError(Exception):
    """The recorder cannot go on (key file, TLS, a refused key): exit 1. Its text never holds the key."""


# -- the key ------------------------------------------------------------------------------------------


def _inside(path, folder):
    path, folder = os.path.realpath(path), os.path.realpath(folder)
    return path == folder or path.startswith(folder + os.sep)


def read_key(path, repo=ROOT):
    """The application key held by `path` (mode 0600, outside the repository). The key is returned,
    never named in an error."""
    path = os.path.abspath(os.path.expanduser(str(path)))
    if _inside(path, repo):
        raise RecorderError("the key file is inside the repository (%s): keep it outside" % repo)
    try:
        info = os.stat(path)
    except OSError as error:
        raise RecorderError("the key file cannot be read (%s)" % type(error).__name__) from None
    if (info.st_mode & 0o170000) != 0o100000:
        raise RecorderError("the key file is not a regular file")
    if info.st_mode & 0o077:
        raise RecorderError("the key file can be read by others: chmod 600 it")
    try:
        with open(path, encoding="utf-8") as handle:
            text = handle.read(4096)
    except (OSError, UnicodeDecodeError) as error:
        raise RecorderError("the key file cannot be read (%s)" % type(error).__name__) from None
    text = text.strip()
    key = text
    if text.startswith("{"):
        try:
            data = json.loads(text)
        except ValueError:
            raise RecorderError("the key file is not JSON or a bare key") from None
        key = next((data[f] for f in KEY_FIELDS if isinstance(data, dict) and isinstance(data.get(f), str)), "")
    if not KEY_RE.fullmatch(key or ""):
        raise RecorderError("the key file holds no application key")
    return key


# -- what is written ----------------------------------------------------------------------------------


class Scrub:
    """Replaces what identifies the house in anything the recorder writes."""

    def __init__(self, address=None, key=None, bridge_id=None):
        self.address, self.key, self.bridge_id = address, key, bridge_id
        self._uuids = {}

    def uuid(self, value):
        low = str(value).lower()
        if low not in self._uuids:
            self._uuids[low] = "6a7b8c9d-0000-4000-8000-0000000eb%03d" % (len(self._uuids) + 1)
        return self._uuids[low]

    def text(self, value):
        if not isinstance(value, str):
            return value
        if self.key:
            value = value.replace(self.key, REDACTED)
        if self.address:
            value = value.replace(str(self.address), PLACEHOLDER_BRIDGE_ADDRESS)
        if self.bridge_id:
            for form in {self.bridge_id, self.bridge_id.upper(), self.bridge_id.lower()}:
                value = value.replace(form, PLACEHOLDER_BRIDGE_ID)
        value = UUID_RE.sub(lambda m: self.uuid(m.group(0)), value)
        return IPV4_RE.sub(PLACEHOLDER_BRIDGE_ADDRESS, value)

    def json(self, value):
        if isinstance(value, dict):
            return {self.text(k) if isinstance(k, str) else k: self.json(v) for k, v in value.items()}
        if isinstance(value, list):
            return [self.json(v) for v in value]
        return self.text(value)


# -- server-sent events -------------------------------------------------------------------------------


class SSEParser:
    """An incremental parser of a text/event-stream: feed(bytes) -> [{"id", "event", "data"}]. Comments
    (": hi") are skipped; lines end with LF, CRLF or CR; several data lines join with a newline."""

    def __init__(self):
        self._buffer = b""
        self._event = {"id": None, "event": None, "data": []}
        self.last_id = None

    def feed(self, chunk):
        out = []
        self._buffer += chunk
        text = self._buffer
        while True:
            match = re.search(rb"\r\n|\n|\r(?!$)", text)
            if match is None:
                break
            line, text = text[: match.start()], text[match.end() :]
            event = self._line(line.decode("utf-8", "replace"))
            if event is not None:
                out.append(event)
        self._buffer = text
        return out

    def _line(self, line):
        if line == "":
            event, self._event = self._event, {"id": None, "event": None, "data": []}
            if not event["data"]:
                return None
            event["data"] = "\n".join(event["data"])
            return event
        if line.startswith(":"):
            return None
        name, _, value = line.partition(":")
        value = value[1:] if value.startswith(" ") else value
        if name == "data":
            self._event["data"].append(value)
        elif name == "id":
            self._event["id"] = value
            self.last_id = value
        elif name == "event":
            self._event["event"] = value
        return None


def rows_of(container, t, wall, areas=()):
    """The rows of one decoded container ({"type", "data": [...]}): an entertainment_configuration's
    status or active_streamer, a light's mode, on, brightness and colour (#598), a scene's or
    smart scene's status; nothing else is kept."""
    rows = []
    if not isinstance(container, dict) or not isinstance(container.get("data"), list):
        return rows
    for item in container["data"]:
        if not isinstance(item, dict):
            continue
        kind = item.get("type")
        if kind == "entertainment_configuration" and ("status" in item or "active_streamer" in item):
            streamer = item.get("active_streamer")
            row = {
                "t": t, "wall": wall, "kind": "area", "id": item.get("id"), "event": container.get("type"),
                "status": item.get("status"),
                "streamer": (streamer.get("rtype") if isinstance(streamer, dict) else None)
                if "active_streamer" in item else "<unchanged>",
                "target": (not areas) or item.get("id") in areas,
            }  # fmt: skip
            rows.append(row)
        elif kind == "light" and any(k in item for k in ("mode", "on", "dimming", "color")):
            # #598: the lamp's on, brightness and colour beside its mode, to see what Hue
            # does to a lamp while a stream stops and starts again; only the fields an event
            # names are written, so a missing one means "unchanged".
            row = {"t": t, "wall": wall, "kind": "light", "id": item.get("id"), "event": container.get("type")}
            if "mode" in item:
                row["mode"] = item.get("mode")
            if isinstance(item.get("on"), dict):
                row["on"] = item["on"].get("on")
            if isinstance(item.get("dimming"), dict):
                row["brightness"] = item["dimming"].get("brightness")
            xy = item.get("color", {}).get("xy") if isinstance(item.get("color"), dict) else None
            if isinstance(xy, dict):
                row["xy"] = [xy.get("x"), xy.get("y")]
            rows.append(row)
        elif kind in ("scene", "smart_scene") and ("status" in item or "state" in item):
            # #598: a scene or smart scene recalled while a lamp streams.
            status = item.get("status")
            rows.append(
                {"t": t, "wall": wall, "kind": kind, "id": item.get("id"), "event": container.get("type"),
                 "status": status.get("active") if isinstance(status, dict) else item.get("state")}
            )  # fmt: skip
    return rows


def pinned_context(cafile):
    """TLS that trusts only `cafile`'s roots and checks the chain, not the host name (the leaf names the
    bridge's id). X.509 strict mode is off, as for curl in Director."""
    if not os.path.isfile(cafile):
        raise RecorderError("no root certificate at %s" % cafile)
    ctx = ssl.SSLContext(ssl.PROTOCOL_TLS_CLIENT)
    ctx.minimum_version = ssl.TLSVersion.TLSv1_2
    ctx.check_hostname = False
    ctx.verify_mode = ssl.CERT_REQUIRED
    ctx.load_verify_locations(cafile)
    ctx.verify_flags &= ~getattr(ssl, "VERIFY_X509_STRICT", 0)
    return ctx


def _wall():
    return datetime.datetime.now(datetime.UTC).strftime("%Y-%m-%dT%H:%M:%S.%f")[:-3] + "Z"


class BridgeRecorder:
    """The recorder: one thread holding the stream open. `clock` is the caller's monotonic clock and
    `origin` its zero, so a row's `t` is on the timeline of whatever else the caller records."""

    def __init__(
        self,
        address,
        key,
        *,
        port=443,
        cafile=DEFAULT_CAFILE,
        areas=(),
        bridge_id=None,
        clock=None,
        origin=None,
        sleep=None,
        idle_s=IDLE_S,
        connect_timeout_s=CONNECT_TIMEOUT_S,
        backoff_s=BACKOFF_S,
    ):
        self.address, self.port = address, int(port)
        self._key = key
        self.context = pinned_context(cafile)
        self.areas = frozenset(areas or ())
        self.bridge_id = bridge_id
        self.clock = clock or time.monotonic
        self.origin = origin
        self.sleep = sleep or time.sleep
        self.idle_s, self.connect_timeout_s, self.backoff_s = idle_s, connect_timeout_s, tuple(backoff_s)
        self.scrub = Scrub(address, key, bridge_id)
        self.stopped_for = None  # why the recorder ended by itself, key-free
        self.requests = []  # [(method, path)]: what was ever sent (a test reads it)
        self._rows = []
        self._lock = threading.Lock()
        self._stop = threading.Event()
        self._thread = None
        self._sock = None  # the stream's socket: http.client hands it to the response, so it is kept here
        self._parser = SSEParser()
        self._last_id = None
        self._counts = {"events": 0, "reconnects": 0, "connects": 0}
        self.connected = threading.Event()

    # -- the timeline ----------------------------------------------------------------------------

    def _t(self):
        if self.origin is None:
            self.origin = self.clock()
        return round(self.clock() - self.origin, 3)

    def _note(self, text):
        with self._lock:
            self._rows.append({"t": self._t(), "wall": _wall(), "kind": "note", "note": self.scrub.text(text)})

    # -- control ---------------------------------------------------------------------------------

    def start(self):
        if self._thread is not None:
            return
        if self.origin is None:
            self.origin = self.clock()
        self._thread = threading.Thread(target=self._run, name="bridge-recorder", daemon=True)
        self._thread.start()

    def stop(self, join_s=5.0):
        self._stop.set()
        sock = self._sock
        if sock is not None:
            with contextlib.suppress(OSError):
                sock.shutdown(socket.SHUT_RDWR)
        if self._thread is not None:
            self._thread.join(join_s)

    def rows(self):
        with self._lock:
            return [dict(r) for r in self._rows]

    def summary(self):
        rows = self.rows()
        return {
            **self._counts,
            "area_rows": sum(1 for r in rows if r["kind"] == "area"),
            "light_rows": sum(1 for r in rows if r["kind"] == "light"),
            "notes": sum(1 for r in rows if r["kind"] == "note"),
            "stopped_for": self.stopped_for,
        }

    def area_at(self, t, area=None):
        """The area's last status and streamer on or before `t` (None, None before any row)."""
        status, streamer = None, None
        for row in self.rows():
            if row["kind"] != "area" or row["t"] > t:
                continue
            if row.get("id") != area if area is not None else not row.get("target"):
                continue
            if row.get("status") is not None:
                status = row["status"]
            if row.get("streamer") != "<unchanged>":
                streamer = row["streamer"]
        return status, streamer

    # -- the thread ------------------------------------------------------------------------------

    def _run(self):
        failures = 0
        while not self._stop.is_set():
            opened = self._counts["connects"]
            try:
                refused = self._stream_once()
            except RecorderError as error:
                self.stopped_for = str(error)
                self._note("stopped: %s" % error)
                return
            except KeyboardInterrupt:
                return
            if self._stop.is_set():
                return
            if refused:
                self.stopped_for = "the bridge refused the application key (HTTP %s)" % refused
                self._note("stopped: %s" % self.stopped_for)
                return
            failures = 0 if self._counts["connects"] > opened else failures + 1  # a stream that opened was healthy
            self._counts["reconnects"] += 1
            wait = self.backoff_s[max(0, min(failures - 1, len(self.backoff_s) - 1))]
            self._note("the stream ended; reconnecting in %.0f s" % wait)
            self._stop.wait(wait)

    def _stream_once(self):
        """One connection until it ends: None (it ended), or the HTTP status of a refused key."""
        conn = http.client.HTTPSConnection(
            self.address, self.port, context=self.context, timeout=self.connect_timeout_s
        )
        try:
            try:
                conn.connect()
            except ssl.SSLCertVerificationError:
                raise RecorderError(
                    "the certificate at the bridge's address does not chain to the pinned root"
                ) from None
            except (OSError, http.client.HTTPException) as error:
                self._note("connect failed (%s)" % type(error).__name__)
                return None
            self._sock = conn.sock
            if self.bridge_id:
                cert = conn.sock.getpeercert() or {}
                names = [value for rdn in cert.get("subject", ()) for name, value in rdn if name == "commonName"]
                if not any(str(n).lower() == str(self.bridge_id).lower() for n in names):
                    raise RecorderError("the certificate names another bridge than the one expected")
            headers = {KEY_HEADER: self._key, "Accept": "text/event-stream"}
            if self._last_id:
                headers["Last-Event-ID"] = self._last_id
            self.requests.append(("GET", STREAM_PATH))
            try:
                conn.request("GET", STREAM_PATH, headers=headers)
                response = conn.getresponse()
            except (OSError, http.client.HTTPException) as error:
                self._note("the stream did not open (%s)" % type(error).__name__)
                return None
            if response.status in (401, 403):
                return response.status
            if response.status != 200:
                self._note("the stream answered HTTP %s" % response.status)
                return None
            self._counts["connects"] += 1
            self._note("stream open")
            self.connected.set()
            self._sock.settimeout(self.idle_s)
            self._parser = SSEParser()
            while not self._stop.is_set():
                try:
                    chunk = response.read1(4096)
                except (OSError, http.client.HTTPException):
                    break
                if not chunk:
                    break
                for event in self._parser.feed(chunk):
                    self._event(event)
            return None
        finally:
            self._sock = None
            with contextlib.suppress(OSError):
                conn.close()

    def _event(self, event):
        if event.get("id"):
            self._last_id = event["id"]
        try:
            containers = json.loads(event["data"])
        except ValueError:
            return
        if isinstance(containers, dict):
            containers = [containers]
        t, wall = self._t(), _wall()
        for container in containers if isinstance(containers, list) else []:
            rows = rows_of(container, t, wall, self.areas)
            if rows:
                with self._lock:
                    self._rows.extend(rows)
            self._counts["events"] += 1


# -- the command line ---------------------------------------------------------------------------------


def write_out(path, recorder, meta=None):
    """The scrubbed record as JSON at `path`."""
    scrub = recorder.scrub
    data = {
        "version": 1,
        "meta": dict(meta or {}, summary=recorder.summary()),
        "rows": scrub.json(recorder.rows()),
    }
    os.makedirs(os.path.dirname(os.path.abspath(path)), exist_ok=True)
    with open(path, "w", encoding="utf-8") as handle:
        json.dump(data, handle, indent=1, sort_keys=True)
        handle.write("\n")
    return data


def build_parser():
    parser = argparse.ArgumentParser(
        prog="recorder.py",
        description="Record the Hue bridge's event stream, read-only: the entertainment area's status and "
        "streamer and the lamps' mode, with this VM's clock (docs/syncbox-resync-design.md 13.0).",
    )
    parser.add_argument("--address", required=True, help="the bridge's address (host)")
    parser.add_argument("--port", type=int, default=443)
    parser.add_argument("--key-file", required=True, help="a file outside the repository, mode 0600, holding the key")
    parser.add_argument("--out", required=True, help="where the scrubbed record goes (JSON)")
    parser.add_argument("--seconds", type=float, default=DEFAULT_SECONDS, help="how long to record")
    parser.add_argument("--area", action="append", default=[], help="an entertainment area's id to mark as the target")
    parser.add_argument("--bridge-id", help="pin the bridge's id (the certificate's common name)")
    parser.add_argument(
        "--cafile", default=DEFAULT_CAFILE, help="the root to trust (default the bridge driver's bundle)"
    )
    return parser


def main(argv=None):
    args = build_parser().parse_args(argv)
    interrupted = threading.Event()

    def handler(_signum, _frame):
        interrupted.set()

    for name in ("SIGINT", "SIGTERM", "SIGHUP"):
        if hasattr(signal, name):
            signal.signal(getattr(signal, name), handler)
    try:
        key = read_key(args.key_file)
        recorder = BridgeRecorder(
            args.address, key, port=args.port, cafile=args.cafile, areas=args.area, bridge_id=args.bridge_id
        )
        recorder.start()
        deadline = time.monotonic() + max(0.0, args.seconds)
        while time.monotonic() < deadline and not interrupted.is_set() and recorder.stopped_for is None:
            time.sleep(0.2)
        recorder.stop()
        meta = {"seconds": round(time.monotonic() - (deadline - args.seconds), 1), "areas": len(args.area)}
        write_out(args.out, recorder, meta)
        summary = recorder.summary()
        print(
            "recorded %(area_rows)d area rows, %(light_rows)d light rows, %(notes)d notes (%(events)d events, "
            "%(reconnects)d reconnects)" % summary,
            flush=True,
        )
        if recorder.stopped_for:
            print("recorder.py: %s" % recorder.stopped_for, file=sys.stderr)
            return 1
        return 130 if interrupted.is_set() else 0
    except RecorderError as error:
        print("recorder.py: %s" % error, file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main())
