#!/usr/bin/env python3
"""The rules of docs/syncbox-behaviour.md checked against a real Hue Play HDMI Sync Box (#547).

Both fake boxes (tools/fakebox/model.py and the Lua fake) keep the rules of docs/syncbox-behaviour.md;
57 of them were [assumed]. This probe settles every one it can from this VM with no hands, against the
owner's box, in one run of a few minutes, and walks the owner through the few that need a physical
action (§16 of that document lists them: table A the probe's, table B the hands-on steps, table C
those no one can practically test).

  register --address A [--twice]
      POST /api/v1/registrations (appName c4-hue-probe, instanceName conformance) once a second for
      up to 60 s while the owner holds the box's button (about 3 s, until the LED blinks green). Right
      after a registration it posts once more, which must be refused (one registration per press,
      SB82). --twice then waits for a second press and registers again under the same names (SB85,
      SB86). The tokens go to ~/.config/c4-hue-driver/fakebox/probe.json (mode 0600), never to the
      screen, a log or a report.
  run --address A [--only SB2 SB42 ...] [--report PATH]
      Proves the box's identity, snapshots its whole state, runs every check that needs no hands and
      is safe, restores the snapshot's settings after each step and everything at the end, verifies the
      restore by reading the box again, and writes the report (Markdown) and the redacted answers as
      candidate fixtures.
  hands --address A --step N [--input inputK]
      Hands-on step N (2 to 6; step 1 is `register --twice`): sets the box up, says what to do, reads
      the box meanwhile, records the verdicts and restores the box. `hands --list` prints the steps.
  hands --address A --step 6 [--phase no-hands|visit1|visit2|all] [--input inputK] [--window S]
      [--bridge-key-file F [--bridge-address A]]
      The resync probe of docs/syncbox-resync-design.md section 13 (#586): what a real box reads while an HDMI
      resync ends its sync, so the Resume Guard's constants and default can be fixed. Phase no-hands
      (phase 0, read-only, then phase H, hands-free) needs nobody; visit1 and visit2 are the owner's two
      visits (the box syncing the Apple TV's input, a trigger every 60 s: screensaver, format, frame rate,
      receiver, source asleep, app stop; the second round with linkAutoSync 1 and no trial PUT). The probe
      records the box every 500 ms (1 s once an answer took over 400 ms), marks every trigger and every
      write of its own on the same clock, runs the restart trial (one start PUT 0.25, 1, 2, 5 and 11 s
      after the link reads linked again), replays the record at every phase offset of the driver's 2 s and
      5 s cadences, and prints the decisions of 13.4. --bridge-key-file names a 0600 file outside the
      repository holding a Hue application key: the read-only recorder of tools/fakebox/recorder.py then
      records the bridge's event stream beside the box (the key is never printed or written). Step 6 is
      the one step that asks for the box's button itself, once, when probe.json holds no registration.
  measure --address A --step AMn [--wired inputB] [--away inputA] [--variant V]
      One opt-in measurement of docs/syncbox-awake-design.md section 14 (#602), never part of `run`: AM24
      and AM25 (the box's own settings written one key at a time: do they land, read back and change
      nothing at once; is a partial inputN object merged), AM30 and AM32 (the cure on a box stuck with no
      picture: SR3's short seat, the asleep read, linkAutoSync 0, the AF17 route), AM31 (auto-sync at a
      wake, 8.4's stop, linkAutoSync 0), and with the owner AM6 (Room off and on: variants a, b, c), AM8
      (the idle timer at 1 minute: variants off, linked) and AM13's box half (the settings across a
      restart). `measure --list` prints them. Each reads the box once a second, writes
      build/conformance/measure.json and measure-report.md (with the decision it settles), merges its
      verdicts into the report and restores the box. AM2 to AM5, AM20, AM22's first half and AM23 ran on
      2026-12-04 from one-off VM scripts and have no step.
  forget --address A [--discard-pending]
      Put the box back from a pending restore first (--discard-pending drops one that cannot be applied),
      then DELETE the probe's own registrations (each with its own token) and remove probe.json's entry.
  report
      Writes the report again from the last run and the hands-on steps.

VISIBLE CHANGES. `run`, `hands` and `measure` switch the box between powersave, passthrough and the three
sync modes, change inputs, areas, brightness and intensities: the lights and the TV picture change while
it runs. Everything it changed is put back at the end and checked.

THE RESTORE (#602, docs/syncbox-awake-design.md section 14): the box ends awake on its wired input (--wired,
default the input the snapshot shows) with a picture, never asleep on another input, and every behavior
key at its first value. A box asleep is woken by {"hdmiActive": true} alone, a snapshot in powersave comes
back as passthrough, and where the wired input shows no picture the cure runs there (AF20): {"mode":
"powersave"}, a read that shows it asleep, 3 s, {"hdmiActive": true} alone, a read that shows it awake, 2 s,
the start when the box was syncing; twice at most where the snapshot had a picture there, once where it had
none (the source off). A wired input whose first linkAutoSync is 1 is held at 0 while a box that is not to
sync is woken (it would sync by itself, AF16) and gets its value back once the input reads linked.

Identity before any token: TLS pinned to Signify's root src/hue_syncbox/certs/hsb_ca.pem (the chain is
verified, the host name is not: a box's leaf names its id, not its address), then the unkeyed GET
/api/v1/device, whose uniqueId must be the leaf's common name, as syncbox/identity.lua does; a box
already registered must also be the one probe.json names. Only then does a token leave this VM.

PENDING RESTORE. Before the first write `run` and `hands` save pending-restore.json (mode 0600, beside
probe.json, never in the repository) with everything a visit can change; `forget`, `run` and `hands` apply it
first (a visit that was killed leaves the box changed) and delete it once a read confirms. SIGTERM and SIGHUP
end a run as Ctrl-C does (restore, then exit 130).

Never sent: PUT /hue with a bridge (bridgeUniqueId, username, clientKey); a device action, update or
bluetooth change (no restart, no firmware); anything under /ir or /presets but a GET; a DELETE of a
registration the box lists that is not the probe's own; a behavior key the box lacks, except the one
SB62 probe of a key of another model with the value 0 (off). A guard refuses each of these before it
reaches the network.

Pace: one request at a time on one kept-alive connection, at least 250 ms apart; HTTP 503, and code 16
on a request that prepares a check, are retried after 1, 2 and 4 s; the run stops starting checks
after its time budget (290 s) and still restores.

Privacy: the box's address and id, the bridge's, the Wi-Fi name, every name in the state and every
token are replaced in everything written (placeholders 10.0.2.150, 0A1B2C3D4E5F, 10.0.2.143,
001788fffe123abc; generic names); keys, tokens and secrets read "<redacted>". Files go to
build/conformance/ (gitignored): report.md, run.json, hands.json, fixtures/*.json, and for step 6
resync.json (what each phase measured), resync-report.md (with the decisions of 13.4) and
fixtures/resync_<phase>_record.json (the record, rows and marks).

Test options (tools/tests/test_fakebox_conformance.py runs the probe against the Python fake box):
--cafile trusts another root (the fake's CA), --probe-file and --out move the files, --pace-ms 0.

Exit codes: 0 done (a contradicted rule is a finding, not a failure), 1 the probe could not run
(identity, TLS, no registration, a refused restore), 2 usage, 130 interrupted. Standard library only;
runs under python3 -I.
"""

import argparse
import bisect
import contextlib
import copy
import datetime
import http.client
import importlib.util
import json
import math
import os
import re
import signal
import socket
import ssl
import sys
import tempfile
import threading
import time

TOOLS = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
ROOT = os.path.dirname(TOOLS)
DEFAULT_CAFILE = os.path.join(ROOT, "src", "hue_syncbox", "certs", "hsb_ca.pem")
BEHAVIOUR = os.path.join(ROOT, "docs", "syncbox-behaviour.md")
DEFAULT_OUT = os.path.join(ROOT, "build", "conformance")
DEFAULT_PROBE_FILE = os.path.join(os.path.expanduser("~"), ".config", "c4-hue-driver", "fakebox", "probe.json")

APP_NAME = "c4-hue-probe"
INSTANCE_NAME = "conformance"
WRONG_TOKEN = "WRONG-TOKEN-NOT-REAL"
PACE_S = 0.25
TIMEOUT_S = 10.0
BUDGET_S = 290.0
REGISTER_WAIT_S = 60.0
REGISTER_EVERY_S = 1.0
SETTLE_S = 8.0  # a sync start reaching the bridge, a stream moving
STEADY_S = 1.0  # how long "nothing changes" is watched
POLL_S = 0.5
HANDS_WAIT_S = 180.0  # an owner's physical action, relayed
RESTART_SILENCE_S = (15.0, 45.0)  # SB120's 30 s, give or take half
BACKOFF_S = (1.0, 2.0, 4.0)

SYNC_MODES = ("video", "game", "music")
SYNC_CYCLE = ("video", "music", "game")  # SB38
INTENSITIES = ("subtle", "moderate", "high", "intense")
CONNECTION_STATES = (
    "uninitialized", "disconnected", "connecting", "unauthorized", "connected", "invalidgroup", "streaming", "busy",
)  # fmt: skip
CODE_STATUS = {2: 401, 10: 404, 12: 400, 13: 400, 15: 400, 16: 400}  # SB10
# Model-specific behavior keys (SB62): a key another model has, sent only with 0 (off) to see it refused.
SB62_CANDIDATES = ("forceDoviNative", "usbPowersave", "hpdInputSwitch", "soloMode")
VOLATILE = frozenset({"lastUsed", "temperature", "strength", "lastCheckedUpdate"})

PLACEHOLDER_ID = "0A1B2C3D4E5F"
PLACEHOLDER_OTHER_ID = "0A1B2C3D4E60"
PLACEHOLDER_ADDRESS = "10.0.2.150"
PLACEHOLDER_BRIDGE_ADDRESS = "10.0.2.143"
PLACEHOLDER_BRIDGE_ID = "001788fffe123abc"
PLACEHOLDERS = frozenset({PLACEHOLDER_ADDRESS, PLACEHOLDER_BRIDGE_ADDRESS, "192.0.2.7"})
REDACTED = "<redacted>"
SAFE_APP_NAMES = frozenset({"huesync", "hue sync", "philips hue", "c4-hue", APP_NAME})

# Why a rule is not checked by `run` (shown in the report when nothing else settled it).
HANDS = {
    "SB56": "its refusal by state needs the bridge link down: hands-on step 4",
    "SB63": "the event half: hands-on step 2",
    "SB70": "a source sending CEC Active Source: hands-on step 2",
    "SB71": "a source plugged in: hands-on step 3",
    "SB73": "a link appearing: hands-on step 2",
    "SB74": "a source going off while syncing: hands-on step 2",
    "SB78": "an input of each kind (linked and not): hands-on step 2",
    "SB82": "a button press: hands-on step 1 (register)",
    "SB85": "a second press: hands-on step 1 (register --twice)",
    "SB86": "another registration's token needs the second press of hands-on step 1",
    "SB91": "the bridge link down: hands-on step 4",
    "SB93": "the bridge link down while syncing: hands-on step 4",
    "SB120": "a restart: hands-on step 5",
}
NOT_PROBED = {
    "SB64": "what the two flags do is the fakes' convention",
    "SB72": "needs an input that reads linked; hands-on step 2 reads it too",
    "SB75": "needs the TV's CEC standby; shown by its sources",
    "SB76": "needs the TV's USB power to drop; shown by its sources",
    "SB77": "needs inactivePowersave minutes of idle time; shown by its sources",
    "SB83": "a convention of the fakes",
    "SB87": "needs a registration deleted in the Hue Sync app; shown by its sources",
    "SB92": "needs another app streaming to the bridge; shown by its sources",
    "SB95": "the refusal is for a box below API level 10: table C",
    "SB96": "a convention of the fakes; the probe never sends a bridge change",
    "SB97": "the box runs with a bridge: table C",
    "SB98": "needs the link in invalidgroup; shown by its sources",
    "SB112": "needs a rename in the Hue Sync app; shown by its sources",
    "SB114": "needs the router to move the box: table C",
    "SB121": "needs a firmware update: table C",
    "SB122": "needs a firmware update that raises the API level: table C",
}

# The resync probe (#586, docs/syncbox-resync-design.md section 13): its rules are those of section 11.
PENDING_NAME = "pending-restore.json"
PHASES = ("no-hands", "visit1", "visit2", "all")
RESYNC_RULES = ("SB123", "SB124", "SB125", "SB126", "SB127", "SB128", "SB129")
HANDS.update(
    {
        "SB123": "an HDMI resync: hands-on step 6, visit 1 and 2",
        "SB124": "an output-port loss: hands-on step 6, visit 1 (the TV or receiver side)",
        "SB125": "a start with no link: hands-on step 6, phase no-hands (or visit 1's source asleep)",
        "SB126": "another app stopping sync: hands-on step 6, visit 1 (the Hue Sync app)",
        "SB127": "a re-link with linkAutoSync 1: hands-on step 6, visit 2",
        "SB128": "the area after the box's own stop: hands-on step 6, phase no-hands",
        "SB129": "the box on a receiver's second output: hands-on step 6 cannot show it (Q9)",
    }
)
# The contract's numbers (13.0 to 13.2); a test shrinks them through `resync=` of Run.
RESYNC_DEFAULTS = {
    "record_ms": 500,  # the record's pace; the floor of the probe is 250 ms between requests
    "slow_ms": 400,  # an answer slower than this backs the record off ...
    "backoff_ms": 1000,  # ... to this, and it stays there
    "phase0_s": 20.0,  # phase 0's reads
    "window_s": 60.0,  # one trigger
    "ready_s": 30.0,  # a visit's wait before its first trigger
    "lead_s": 10.0,  # the wait before each trigger's prompt
    "trial_delays_s": (0.25, 1.0, 2.0, 5.0, 11.0),  # the restart trial, one delay per flap, rotating
    "late_s": 5.0,  # a trial start that is not syncing this long after its PUT is late
    "flip_s": 10.0,  # a sync that ends again inside this long after a trial start flipped back
    "recover_s": 15.0,  # after a refused or late trial, a start this long after the link read linked
    "ensure_s": 20.0,  # how long the end of a trigger waits for sync to be back
    "q4_watch_s": 4.0,  # a start with no link is watched this long
    "q4_asleep_s": 5.0,  # the Apple TV's sleep: link absent this long before the one extra PUT of Q4
    "q5_runs": 10,
    "q5_gap_s": 0.25,  # stop, then start this much later
    "q5_look_s": 1.0,  # and the state this long after the stop
    "q5_free_s": 15.0,  # how long a refused start waits for the area to be freed
    "cadences_s": (2.0, 5.0),  # the driver's armed cadence (with the bridge hint) and its regular one
    "hold_s": 1.0,  # the guard's fast read after a stop without evidence (READ_HOLD_MS)
    "horizon_s": 6.0,  # a flap the probe's own start cut short is replayed as lasting this long
    "poller_window_s": 10.0,  # a registration whose lastUsed moved this recently is "a poller"
    "quiet_s": 10.0,  # rung 6: a registration that had not moved this long before the stop discriminates
}

# The cure of docs/syncbox-awake-design.md 7.4 (AF20), as the restore and the measurements send it; a test
# shrinks these through `cure=` of Run. The constants of seat.lua (16.2) in seconds.
CURE_DEFAULTS = {
    "sleep_s": 3.0,  # CURE_SLEEP_MS: from the read that shows the box asleep to the wake
    "step_s": 5.0,  # CURE_STEP_MS: the wake goes this long after the sleep's answer when no read shows it asleep
    "start_s": 2.0,  # CURE_START_MS: from the wake's answer to the start
    "wait_s": 15.0,  # CURE_WAIT_MS: a picture within this long of the start (of the wake, with no start)
    "picture_s": 15.0,  # how long the restore waits for a picture on the wired input before it cures
    "tries": 2,  # REMEDY_TRIES
}
# The opt-in measurements of section 14 (#602), timed as the VM probe's runs of 2026-12-04 were; a test
# shrinks them through `measure=` of Run.
MEASURE_DEFAULTS = {
    "every_s": 1.0,  # one read a second
    "away_s": 4.5,  # "power save on input n": {"hdmiSource": n}, 4 to 5 s, ...
    "asleep_s": 30.0,  # ... {"mode": "powersave"}, 30 s
    "stuck_s": 11.0,  # AF20's stuck boxes sat 10 to 12 s on the input before the cure
    "readback_s": 5.0,  # AM24, AM25: a setting read back once a second for 5 s
    "autosync_s": 20.0,  # AM31: the box synced by itself 13.0 s after the wake (AF16)
    "idle_s": 75.0,  # AM8: inactivePowersave 1 should sleep the box at about 60 s
    "room_s": 60.0,  # AM6: after Room On, how long a picture is waited for
    "at_risk_s": 10.0,  # AM6 (c): the cure this long after the start (NO_PICTURE_AT_RISK_MS)
    "restart_s": 300.0,  # AM13: how long the box may stay silent after its restart
}
MEASURE_MODE = "video"  # the start of the night's runs: {"mode": "video", "syncActive": true}
BOX_WIDE = ("inactivePowersave", "cecPowersave", "usbPowersave", "hpdInputSwitch")  # own.BOX_WIDE (4.9)
PER_INPUT = ("cecInputSwitch", "hpdInputPortSwitch", "linkAutoSync")  # own.PER_INPUT (4.9)


class ProbeError(Exception):
    """The probe cannot go on (identity, TLS, no registration, a guard): exit 1."""


class Precondition(Exception):
    """A check's setup failed: its rules read "not checked" with this reason."""


# -- small helpers ------------------------------------------------------------------------------------


def dig(node, path, default=None):
    """The value at a dotted path, or default."""
    for part in [p for p in str(path).split(".") if p]:
        if isinstance(node, dict) and part in node:
            node = node[part]
        else:
            return default
    return node


def mode_of(state):
    return dig(state, "execution.mode")


def is_awake(state):
    return isinstance(state, dict) and mode_of(state) not in (None, "powersave")


def is_asleep(state):
    return mode_of(state) == "powersave"


def picture_of(state, source=None):
    """The picture on the selected input as the driver reads it (model.picture, docs/syncbox-awake-design.md
    16.2): True for specs that are not "no signal" with videoSyncSupported true, False for "no signal" specs
    without it (and for a box asleep, or on another input than `source`), None when the box does not say."""
    if not isinstance(state, dict):
        return None
    if mode_of(state) == "powersave" or (source and dig(state, "execution.hdmiSource") != source):
        return False
    specs, video = specs_of(dig(state, "hdmi.contentSpecs")), dig(state, "hdmi.videoSyncSupported")
    if specs is None:
        return None
    if specs == "none":
        return False if video is not True else None
    return True if video is True else None


def inputs_of(state):
    hdmi = (state or {}).get("hdmi") or {}
    names = [k for k in hdmi if re.fullmatch(r"input\d+", k) and isinstance(hdmi[k], dict)]
    return sorted(names, key=lambda k: int(k[5:]))


def similar(a, b):
    """Equal, but for the volatile keys (lastUsed, temperature, ...)."""
    if isinstance(a, dict) and isinstance(b, dict):
        keys = set(a) | set(b)
        return all(k in VOLATILE or (k in a and k in b and similar(a[k], b[k])) for k in keys)
    if isinstance(a, bool) or isinstance(b, bool):
        return a is b
    return a == b


def other_intensity(current):
    """An intensity two steps from `current` (never a neighbour a cycle could reach by accident)."""
    if current in INTENSITIES:
        return INTENSITIES[(INTENSITIES.index(current) + 2) % len(INTENSITIES)]
    return "moderate"


def cycle(values, current, direction):
    values = list(values)
    if current not in values:
        return values[0]
    return values[(values.index(current) + (1 if direction == "next" else -1)) % len(values)]


def describe(method, path, body=None, raw=None):
    text = "%s /api/v1%s" % (method, path)
    if raw is not None:
        text += " (a body that is not JSON)"
    elif body is not None:
        text += " " + json.dumps(body, sort_keys=True, separators=(",", ":"))
    return text


def iso_now():
    return datetime.datetime.now(datetime.UTC).strftime("%Y-%m-%dT%H:%M:%SZ")


def split_address(address, port=None):
    """host[:port] -> (host, port); the port defaults to 443."""
    host, sep, rest = str(address).rpartition(":")
    if sep and rest.isdigit() and host and ":" not in host:
        return host, int(rest)
    return str(address), int(port or 443)


# -- privacy -----------------------------------------------------------------------------------------

SECRET_KEY_RE = re.compile(r"(token|secret|passw|username|psk|(^|[a-z])key$)", re.I)
IPV4_RE = re.compile(r"\b(?:\d{1,3}\.){3}\d{1,3}\b")
MAC_RE = re.compile(r"\b[0-9A-Fa-f]{2}(?::[0-9A-Fa-f]{2}){5}\b")
UUID_RE = re.compile(r"\b[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}\b")
NAME_KEYS = frozenset({"name", "instanceName", "ssid"})
# Words of the protocol that a user's name might also be: never replaced inside the probe's own text.
PROTOCOL_WORDS = frozenset(
    {"video", "game", "music", "passthrough", "powersave", "linked", "plugged", "unplugged", "output", "input"}
)


class Redactor:
    """Replaces what identifies the house in anything the probe writes (see the module's text)."""

    def __init__(self):
        self.exact = {}  # sensitive text -> placeholder (ids, addresses, names, tokens)
        self.names = {}  # a name -> its generic name (replaced at word boundaries)
        self._uuids = {}
        self._apps = {}

    def secret(self, value):
        if isinstance(value, str) and value:
            self.exact[value] = REDACTED

    def _map(self, value, placeholder):
        if isinstance(value, str) and value and value not in PLACEHOLDERS:
            self.exact.setdefault(value, placeholder)
            if value.upper() != value:
                self.exact.setdefault(value.upper(), placeholder)
            if value.lower() != value:
                self.exact.setdefault(value.lower(), placeholder)

    def _name(self, value, generic):
        if isinstance(value, str) and value.strip() and value not in self.names:
            self.names[value] = generic

    def learn(self, state, address=None, box_id=None):
        """Every identifying value of a GET /api/v1 (or GET /device) answer and the address used."""
        state = state if isinstance(state, dict) else {}
        device = state.get("device") if isinstance(state.get("device"), dict) else state
        if address:
            self._map(address, PLACEHOLDER_ADDRESS)
        self._map(box_id, PLACEHOLDER_ID)
        self._map(device.get("uniqueId"), PLACEHOLDER_ID)
        self._map(device.get("ipAddress"), PLACEHOLDER_ADDRESS)
        self._name(device.get("name"), "Sync Box")
        self._name(dig(device, "wifi.ssid"), "ExampleNet")
        hue = state.get("hue") if isinstance(state.get("hue"), dict) else {}
        self._map(hue.get("bridgeUniqueId"), PLACEHOLDER_BRIDGE_ID)
        self._map(hue.get("bridgeIpAddress"), PLACEHOLDER_BRIDGE_ADDRESS)
        for n, (gid, group) in enumerate(sorted((hue.get("groups") or {}).items()), 1):
            self._uuid(gid)
            if isinstance(group, dict):
                self._name(group.get("name"), "Area %d" % n)
        hdmi = state.get("hdmi") if isinstance(state.get("hdmi"), dict) else {}
        for port, info in hdmi.items():
            if isinstance(info, dict):
                generic = "TV" if port == "output" else "HDMI %s" % port[5:]
                self._name(info.get("name"), generic)
        regs = state.get("registrations") if isinstance(state.get("registrations"), dict) else {}
        for n, (_, reg) in enumerate(sorted(regs.items()), 1):
            if isinstance(reg, dict):
                if reg.get("instanceName") != INSTANCE_NAME:
                    self._name(reg.get("instanceName"), "Instance %d" % n)
                self._app(reg.get("appName"))
        for section, label in (("presets", "Preset"),):
            for n, (_, item) in enumerate(sorted((state.get(section) or {}).items()), 1):
                if isinstance(item, dict):
                    self._name(item.get("name"), "%s %d" % (label, n))
        for n, (_, code) in enumerate(sorted((dig(state, "ir.codes") or {}).items()), 1):
            if isinstance(code, dict):
                self._name(code.get("name"), "Code %d" % n)

    def _uuid(self, value):
        if isinstance(value, str) and UUID_RE.fullmatch(value) and value.lower() not in self._uuids:
            self._uuids[value.lower()] = "6a7b8c9d-0000-4000-8000-0000000ea%03d" % (len(self._uuids) + 1)
        return self._uuids.get(str(value).lower())

    def _app(self, value):
        if isinstance(value, str) and value.lower() not in SAFE_APP_NAMES and value not in self._apps:
            self._apps[value] = "App %d" % (len(self._apps) + 1)
            self.names[value] = self._apps[value]

    def text(self, value):
        """A string with every known value replaced, then any address, MAC, UUID left."""
        if not isinstance(value, str):
            return value
        for key in sorted(self.exact, key=len, reverse=True):
            if key in value:
                value = value.replace(key, self.exact[key])
        for name in sorted(self.names, key=len, reverse=True):
            if len(name) >= 3 and name.lower() not in PROTOCOL_WORDS and name in value:
                value = re.sub(r"(?<!\w)%s(?!\w)" % re.escape(name), lambda _m, n=name: self.names[n], value)
        value = UUID_RE.sub(lambda m: self._uuid(m.group(0)), value)
        value = IPV4_RE.sub(lambda m: m.group(0) if m.group(0) in PLACEHOLDERS else PLACEHOLDER_ADDRESS, value)
        return MAC_RE.sub("02:00:00:00:00:00", value)

    def json(self, value, key=None):
        """A copy of a decoded answer: secrets "<redacted>", names generic, the rest through text()."""
        if isinstance(value, dict):
            out = {}
            for k, v in value.items():
                nk = self.text(k) if isinstance(k, str) else k
                if isinstance(k, str) and SECRET_KEY_RE.search(k) and isinstance(v, (str, int, float)):
                    out[nk] = REDACTED
                else:
                    out[nk] = self.json(v, k)
            return out
        if isinstance(value, list):
            return [self.json(v, key) for v in value]
        if isinstance(value, str):
            if key in NAME_KEYS and value not in self.names and value != INSTANCE_NAME and value.strip():
                return "Name"
            if key == "appName" and value in self.names:
                return self.names[value]
            return self.text(value)
        return value


# -- the connection ----------------------------------------------------------------------------------


class Answer:
    """One answer: status (None when none came), the decoded body, its text, and why none came."""

    __slots__ = ("status", "body", "text", "error")

    def __init__(self, status, body=None, text="", error=None):
        self.status, self.body, self.text, self.error = status, body, text, error

    @property
    def code(self):
        return self.body.get("code") if isinstance(self.body, dict) else None


def pinned_context(cafile):
    """TLS that trusts only `cafile`'s roots and checks the chain, not the host name (a box's leaf names
    its id). X.509 strict mode is off, as for curl in Director."""
    if not os.path.isfile(cafile):
        raise ProbeError("no root certificate at %s" % cafile)
    ctx = ssl.SSLContext(ssl.PROTOCOL_TLS_CLIENT)
    ctx.minimum_version = ssl.TLSVersion.TLSv1_2
    ctx.check_hostname = False
    ctx.verify_mode = ssl.CERT_REQUIRED
    ctx.load_verify_locations(cafile)
    ctx.verify_flags &= ~getattr(ssl, "VERIFY_X509_STRICT", 0)
    return ctx


class BoxClient:
    """One kept-alive HTTPS connection to the box, one request at a time, paced. Every new connection's
    leaf must name the expected id once one is known."""

    def __init__(
        self, host, port=443, cafile=DEFAULT_CAFILE, pace_s=PACE_S, timeout_s=TIMEOUT_S, sleep=None, clock=None
    ):
        self.host, self.port = host, int(port)
        self.context = pinned_context(cafile)
        self.pace_s, self.timeout_s = pace_s, timeout_s
        self.sleep = sleep or time.sleep
        self.clock = clock or time.monotonic
        self.expected_id = None
        self.peer = {}
        self.count = 0
        self.observers = []
        self._conn = None
        self._last = None

    def close(self):
        conn, self._conn = self._conn, None
        if conn is not None:
            try:
                conn.close()
            except OSError:
                pass

    def _pace(self):
        if self._last is not None:
            wait = self._last + self.pace_s - self.clock()
            if wait > 0:
                self.sleep(wait)

    def _connect(self):
        conn = http.client.HTTPSConnection(self.host, self.port, context=self.context, timeout=self.timeout_s)
        try:
            conn.connect()
        except ssl.SSLCertVerificationError as error:
            conn.close()
            raise ProbeError(
                "the certificate at the box's address does not chain to the pinned root (%s)"
                % (error.verify_message or "verify failed")
            ) from None
        cert = conn.sock.getpeercert() or {}
        subject = {}
        for rdn in cert.get("subject", ()):
            for name, value in rdn:
                subject[name] = value
        self.peer = {"cn": subject.get("commonName"), "ou": subject.get("organizationalUnitName")}
        if self.expected_id and str(self.peer["cn"] or "").upper() != self.expected_id:
            conn.close()
            raise ProbeError("the certificate at the box's address names another box than the one expected")
        self._conn = conn

    def handshake(self):
        """Connect (if not connected) and return the leaf's common name and unit."""
        if self._conn is None:
            self._pace()
            try:
                self._connect()
            finally:
                self._last = self.clock()
        return dict(self.peer)

    def request(self, method, path, body=None, token=None, raw=None):
        """method /api/v1<path>; body JSON (or raw text); token a Bearer token or None. An Answer."""
        headers = {"Accept": "application/json"}
        if token:
            headers["Authorization"] = "Bearer " + token
        data = None
        if raw is not None:
            data = raw.encode("utf-8")
        elif body is not None:
            data = json.dumps(body).encode("utf-8")
        if data is not None:
            headers["Content-Type"] = "application/json"
        answer = None
        for attempt in range(len(BACKOFF_S) + 1):
            answer = self._once(method, "/api/v1" + path, headers, data)
            if answer.status == 503 and attempt < len(BACKOFF_S):
                self.sleep(BACKOFF_S[attempt])
                continue
            break
        for observer in self.observers:
            observer(method, path, body, answer)
        return answer

    def _quick_ack(self):
        """Acknowledge the answer's first segment at once. A box that sends the headers and the body in two
        segments waits for that acknowledgement, and a client that delays it (Linux does, 40 ms) would add 40
        ms to every request: the service time the record keeps would be that and not the box's. A no-op where
        the option does not exist."""
        quick = getattr(socket, "TCP_QUICKACK", None)
        sock = getattr(self._conn, "sock", None)
        if quick is not None and sock is not None:
            with contextlib.suppress(OSError):
                sock.setsockopt(socket.IPPROTO_TCP, quick, 1)

    def _once(self, method, url, headers, data, retried=False):
        self._pace()
        reused = self._conn is not None
        try:
            if self._conn is None:
                self._connect()
            self._conn.request(method, url, body=data, headers=headers)
            self._quick_ack()
            response = self._conn.getresponse()
            payload = response.read()
            status = response.status
            if response.will_close:
                self.close()
        except ProbeError:
            raise
        except (http.client.RemoteDisconnected, ConnectionResetError, BrokenPipeError) as error:
            self.close()
            if reused and not retried:  # a kept-alive connection the box had closed: once more, fresh
                return self._once(method, url, headers, data, retried=True)
            return Answer(None, error=type(error).__name__)
        except (OSError, http.client.HTTPException) as error:
            self.close()
            return Answer(None, error=type(error).__name__)
        finally:
            self._last = self.clock()
        self.count += 1
        text = payload.decode("utf-8", "replace")
        try:
            body = json.loads(text) if text.strip() else None
        except ValueError:
            body = None
        return Answer(status, body, text)


# -- the probe's own files ----------------------------------------------------------------------------


def _write_private(path, data):
    directory = os.path.dirname(path)
    os.makedirs(directory, mode=0o700, exist_ok=True)
    fd, tmp = tempfile.mkstemp(dir=directory, prefix=".tmp-")
    try:
        os.fchmod(fd, 0o600)
        with os.fdopen(fd, "w", encoding="utf-8") as handle:
            json.dump(data, handle, indent=1, sort_keys=True)
            handle.write("\n")
        os.replace(tmp, path)
    except BaseException:
        if os.path.exists(tmp):
            os.unlink(tmp)
        raise


class Store:
    """probe.json: {"version": 1, "boxes": {ID: {"registration", "token", "second": {...}, "created"}}}."""

    def __init__(self, path=DEFAULT_PROBE_FILE):
        self.path = path

    def load(self):
        try:
            with open(self.path, encoding="utf-8") as handle:
                data = json.load(handle)
        except FileNotFoundError:
            return {"version": 1, "boxes": {}}
        except ValueError as error:
            raise ProbeError("%s is not JSON: %s" % (self.path, error)) from None
        if not isinstance(data, dict) or not isinstance(data.get("boxes"), dict):
            raise ProbeError("%s holds no boxes" % self.path)
        return data

    def box(self, box_id):
        return self.load()["boxes"].get(box_id)

    def boxes(self):
        return sorted(self.load()["boxes"])

    def put(self, box_id, entry):
        data = self.load()
        if entry is None:
            data["boxes"].pop(box_id, None)
        else:
            data["boxes"][box_id] = entry
        if data["boxes"]:
            _write_private(self.path, data)
        elif os.path.exists(self.path):
            os.unlink(self.path)


def _write_json(path, data):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "w", encoding="utf-8") as handle:
        json.dump(data, handle, indent=1, sort_keys=True)
        handle.write("\n")


def _read_json(path, default):
    try:
        with open(path, encoding="utf-8") as handle:
            return json.load(handle)
    except (FileNotFoundError, ValueError):
        return default


# -- verdicts -----------------------------------------------------------------------------------------


class Verdicts:
    """Each rule's observations: confirmed, contradicted or not checked, each with its detail (redacted
    when written) and where it came from."""

    def __init__(self, redactor, source="run", log=None):
        self.redactor = redactor
        self.source = source
        self.log = log
        self.items = {}

    def add(self, rule, verdict, detail):
        detail = self.redactor.text(str(detail))
        self.items.setdefault(rule, []).append({"verdict": verdict, "detail": detail, "source": self.source})
        if verdict == "contradicted" and self.log:
            self.log("  %s contradicted: %s" % (rule, detail))

    def confirm(self, rule, detail):
        self.add(rule, "confirmed", detail)

    def contra(self, rule, detail):
        self.add(rule, "contradicted", detail)

    def skip(self, rule, detail):
        self.add(rule, "not checked", detail)

    def check(self, rule, ok, detail, real=None):
        if ok:
            self.confirm(rule, detail)
        else:
            self.contra(rule, "%s; the box: %s" % (detail, real) if real is not None else detail)
        return ok


def combine(entries):
    """One verdict from a rule's observations: contradicted if any, else confirmed if any, else not
    checked."""
    verdicts = {e["verdict"] for e in entries}
    for verdict in ("contradicted", "confirmed"):
        if verdict in verdicts:
            return verdict
    return "not checked"


# -- restoring ----------------------------------------------------------------------------------------


def restore_target(snapshot, wired=None):
    """What the restore brings back (#602): the snapshot at rest awake on its wired input. A snapshot in
    powersave is passthrough (hdmiActive true, syncActive false); `wired`, when named, is the input (and takes
    the sync mode's lastSyncMode, as a sync entered there does, SB5)."""
    target = copy.deepcopy(snapshot or {})
    e = target.get("execution")
    if not isinstance(e, dict):
        return target
    if e.get("mode") == "powersave":
        e["mode"] = "passthrough"
        for key, value in (("hdmiActive", True), ("syncActive", False)):
            if key in e:
                e[key] = value
    if wired and wired != e.get("hdmiSource"):
        e["hdmiSource"] = wired
        port = dig(target, "hdmi.%s" % wired)
        if e.get("mode") in SYNC_MODES and isinstance(port, dict) and "lastSyncMode" in port:
            port["lastSyncMode"] = e["mode"]
    return target


def plan_restore(snapshot, now, inputs, wired=None):
    """The PUT /execution bodies that bring back the mode, the input and every lastSyncMode of
    `snapshot` from `now`, under SB5 and SB39 (a sync entered sets the box's and the input's
    lastSyncMode; changing the input in passthrough or powersave sets none), with the box at rest awake
    (#602, restore_target): a box asleep is woken first by {"hdmiActive": true} alone (AR2), a snapshot in
    powersave comes back as passthrough, the input is `wired` (default the snapshot's), and no body puts the
    box in powersave."""
    snapshot = restore_target(snapshot, wired)
    e0, e1 = snapshot.get("execution") or {}, now.get("execution") or {}
    s0, m0, l0 = e0.get("hdmiSource"), e0.get("mode"), e0.get("lastSyncMode")
    want = {k: dig(snapshot, "hdmi.%s.lastSyncMode" % k) for k in inputs}
    have = {k: dig(now, "hdmi.%s.lastSyncMode" % k) for k in inputs}
    needed = [(k, want[k]) for k in inputs if want[k] in SYNC_MODES and have[k] != want[k]]
    order = []
    if m0 in SYNC_MODES:
        order = [(k, m) for k, m in needed if k != s0] + [(s0, m0)]
    else:
        order = list(needed)
        if l0 in SYNC_MODES and (order or e1.get("lastSyncMode") != l0) and (not order or order[-1][1] != l0):
            last = next((item for item in order if item[1] == l0), None)
            if last is None and want.get(s0) == l0:
                last = (s0, l0)
            if last is None:
                last = next(((k, l0) for k in inputs if want[k] == l0), None)
            if last is not None:
                order = [item for item in order if item != last] + [last]
    bodies = []
    cur_input, cur_mode = e1.get("hdmiSource"), e1.get("mode")
    if cur_mode == "powersave":
        bodies.append({"hdmiActive": True})  # the wake alone, never with an input or a start (AR2)
        cur_mode = "passthrough"
    for k, m in order:
        if k == cur_input and m == cur_mode:
            continue
        body = {"mode": m}
        if k != cur_input:
            body = {"hdmiSource": k, "mode": m}
        bodies.append(body)
        cur_input, cur_mode = k, m
    if m0 not in SYNC_MODES:
        if cur_mode in SYNC_MODES:
            bodies.append({"mode": "passthrough"})
        if s0 and cur_input != s0:
            bodies.append({"hdmiSource": s0})
    return bodies


def restore_paths(snapshot):
    paths = [
        "execution.mode", "execution.syncActive", "execution.hdmiActive", "execution.hdmiSource",
        "execution.hueTarget", "execution.brightness", "execution.lastSyncMode", "execution.video",
        "execution.game", "execution.music", "behavior", "device.name", "device.ledMode", "hue.groupId",
    ]  # fmt: skip
    for port in inputs_of(snapshot) + ["output"]:
        paths += ["hdmi.%s.name" % port, "hdmi.%s.type" % port]
        if port != "output":
            paths.append("hdmi.%s.lastSyncMode" % port)
    return paths


def restore_diff(snapshot, now, wired=None, rest_awake=True):
    """[(path, before, now)] for every restored path that differs from what the restore brings back
    (restore_target: awake, on `wired`); `rest_awake` False compares with the snapshot as it was."""
    missing = object()
    out = []
    want = restore_target(snapshot, wired) if rest_awake else snapshot
    for path in restore_paths(snapshot):
        a, b = dig(want, path, missing), dig(now, path, missing)
        if a is missing:
            continue
        if not similar(a, b):
            out.append((path, None if a is missing else a, None if b is missing else b))
    return out


# -- the pending restore and signals ------------------------------------------------------------------

_MISSING = object()


def _nest(root, path, value):
    parts = path.split(".")
    for part in parts[:-1]:
        root = root.setdefault(part, {})
    root[parts[-1]] = value


def pending_snapshot(snapshot):
    """What a visit can change (restore_paths, plus what restoring reads), as a document shaped like the
    box's state: each input's linkAutoSync (all of behavior), hdmiSource, mode, lastSyncMode, the three
    modes' intensity and background, brightness, hueTarget, names and types, and whether the selected input
    showed a picture (its specs and videoSyncSupported: the restore's cure, #602)."""
    out = {}
    extra = ["hue.operatingMode", "device.apiLevel", "hdmi.contentSpecs", "hdmi.videoSyncSupported"]
    for path in restore_paths(snapshot) + extra:
        value = dig(snapshot, path, _MISSING)
        if value is not _MISSING:
            _nest(out, path, copy.deepcopy(value))
    return out


def pending_path(store):
    """pending-restore.json, beside probe.json."""
    return os.path.join(os.path.dirname(os.path.abspath(store.path)), PENDING_NAME) if store else None


@contextlib.contextmanager
def orderly_signals():
    """SIGTERM and SIGHUP end a run as Ctrl-C does (KeyboardInterrupt: the run restores the box, then
    exits 130), once: a second one while it restores is ignored. Only the main thread can ask for it."""
    if threading.current_thread() is not threading.main_thread():
        yield
        return
    fired, old = [], {}

    def handler(_signum, _frame):
        if not fired:
            fired.append(True)
            raise KeyboardInterrupt

    for name in ("SIGTERM", "SIGHUP"):
        number = getattr(signal, name, None)
        if number is not None:
            old[number] = signal.signal(number, handler)
    try:
        yield
    finally:
        for number, previous in old.items():
            signal.signal(number, previous)


# -- the run ------------------------------------------------------------------------------------------

CHECKS = []


def check(title, *rules):
    """A check of the run: its title and the rules it settles (for --only)."""

    def deco(fn):
        CHECKS.append((fn.__name__, title, rules, fn))
        return fn

    return deco


OWN = object()


class Run:
    """One session with the box: identity, snapshot, checks, restore. `run` and `hands` share it."""

    def __init__(
        self,
        client,
        store,
        *,
        out_dir=DEFAULT_OUT,
        log=print,
        settle_s=SETTLE_S,
        steady_s=STEADY_S,
        poll_s=POLL_S,
        budget_s=BUDGET_S,
        hands_wait_s=HANDS_WAIT_S,
        restart_silence_s=RESTART_SILENCE_S,
        on_prompt=None,
        address=None,
        phase="all",
        bridge=None,
        resync=None,
        wired=None,
        cure=None,
        measure=None,
    ):
        self.client = client
        self.store = store
        self.out_dir = out_dir
        self.say = log or (lambda *_: None)
        self.settle_s, self.steady_s, self.poll_s = settle_s, steady_s, poll_s
        self.budget_s = budget_s
        self.hands_wait_s = hands_wait_s
        self.restart_silence_s = restart_silence_s
        self.on_prompt = on_prompt
        self.address = address
        self.phase = phase  # step 6: no-hands, visit1, visit2 or all
        self.bridge = bridge  # step 6: {"address", "port", "key_file", "cafile", "bridge_id"} or None
        self.resync = dict(RESYNC_DEFAULTS, **(resync or {}))
        self.wired_input = wired  # the input the restore leaves the box awake on (#602); else the snapshot's
        self.cure_cfg = dict(CURE_DEFAULTS, **(cure or {}))
        self.measure = dict(MEASURE_DEFAULTS, **(measure or {}))
        self.redactor = Redactor()
        self.v = Verdicts(self.redactor, log=self._log)
        self.started = client.clock()
        self.state = None
        self.snapshot = None
        self.box_id = None
        self.model = None
        self.reg = None
        self.second = None
        self.own_ids = set()
        self.known_ids = set()
        self.samples = {}
        self.errors = {}
        self.inv = {rule: [0, 0, None] for rule in ("SB3", "SB4", "SB8", "SB10", "SB11", "SB90", "SB113")}
        self.lastused0, self.lastused0_at = None, client.clock()
        self.unkeyed_device = {}
        client.observers.append(self._observe)

    # -- output ------------------------------------------------------------------------------------

    def _log(self, text):
        """A progress line, redacted like everything the probe writes."""
        self.say("[%6.1fs] %s" % (self.client.clock() - self.started, self.redactor.text(str(text))))

    def show(self, answer):
        """An answer for a report line, redacted and cut."""
        if answer is None:
            return "nothing"
        if answer.status is None:
            return "no answer (%s)" % answer.error
        body = (
            json.dumps(answer.body, sort_keys=True, separators=(",", ":")) if answer.body is not None else answer.text
        )
        body = self.redactor.text(body if len(body) <= 240 else body[:240] + "...")
        return "HTTP %s %s" % (answer.status, body)

    def sample(self, name, state):
        if name not in self.samples and isinstance(state, dict):
            self.samples[name] = copy.deepcopy(state)

    # -- identity ----------------------------------------------------------------------------------

    def identify(self, require_registration=True):
        """TLS pinned, the leaf's name against the unkeyed GET /device's uniqueId, and against probe.json's
        box; then the registration. Nothing keyed is sent before this passes."""
        peer = self.client.handshake()
        answer = self.client.request("GET", "/device")
        if answer.status != 200 or not isinstance(answer.body, dict):
            raise ProbeError("no box answers GET /api/v1/device at that address: %s" % self.show(answer))
        box_id = str(answer.body.get("uniqueId") or "").upper()
        if not re.fullmatch(r"[0-9A-F]{12}", box_id):
            raise ProbeError("the device at that address names no 12-digit box id")
        if str(peer.get("cn") or "").upper() != box_id:
            raise ProbeError("the certificate names another box than the one answering GET /device")
        self.client.expected_id = box_id
        self.box_id = box_id
        self.model = answer.body.get("deviceType")
        self.unkeyed_device = answer.body
        self.redactor.learn(answer.body, address=self.address or self.client.host, box_id=box_id)
        entry = self.store.box(box_id) if self.store else None
        if entry is None and self.store and self.store.boxes() and require_registration:
            raise ProbeError("probe.json holds another box than the one at that address: run register here first")
        if require_registration:
            if not entry or not entry.get("token"):
                raise ProbeError("the probe is not registered with this box: run `register` first")
            self.use_registration(entry)
        self._log(
            "the box answers as %s (firmware %s, API level %s); its certificate chains to the pinned root and"
            " names it" % (self.model, answer.body.get("firmwareVersion"), answer.body.get("apiLevel"))
        )
        return box_id

    def use_registration(self, entry):
        """The probe's tokens from its probe.json entry (and their ids as the probe's own)."""
        self.reg = {"id": str(entry.get("registration")), "token": entry["token"]}
        self.redactor.secret(entry["token"])
        self.own_ids.add(self.reg["id"])
        second = entry.get("second")
        if isinstance(second, dict) and second.get("token"):
            self.second = {"id": str(second.get("registration")), "token": second["token"]}
            self.redactor.secret(second["token"])
            self.own_ids.add(self.second["id"])

    # -- the pending restore (docs/syncbox-resync-design.md 13.0) -----------------------------------

    @property
    def pending_file(self):
        return pending_path(self.store)

    def save_pending(self):
        """Before the first write: what a visit can change, in a 0600 file beside probe.json, so a visit
        that is killed (or whose machine goes down) leaves a way back."""
        path = self.pending_file
        if path is None or self.snapshot is None:
            return
        held = _read_json(path, None)
        if isinstance(held, dict) and str(held.get("box") or "").upper() != self.box_id:
            raise ProbeError(
                "%s holds the visit of another box: put that box back (run `forget` there), or delete the file"
                % PENDING_NAME
            )
        _write_private(
            path,
            {
                "version": 1, "box": self.box_id, "saved": iso_now(), "snapshot": pending_snapshot(self.snapshot),
                "wired": self.wired,
            },
        )  # fmt: skip

    def clear_pending(self):
        path = self.pending_file
        if path and os.path.exists(path):
            os.unlink(path)

    def apply_pending(self):
        """A pending restore of this box, applied first and deleted once a read confirms; False when there
        is none (or it names another box). ProbeError when the box does not read as saved afterwards."""
        path = self.pending_file
        data = _read_json(path, None) if path else None
        if not isinstance(data, dict):
            return False
        snapshot = data.get("snapshot")
        if str(data.get("box") or "").upper() != self.box_id or not isinstance(snapshot, dict):
            self._log("%s names another box: left alone" % PENDING_NAME)
            return False
        current = self.read()
        if current is not None:
            self.redactor.learn(current, address=self.address or self.client.host, box_id=self.box_id)
        self._log("a visit that did not finish left a pending restore: putting the box back first")
        self.snapshot = snapshot
        wired, self.wired_input = self.wired_input, data.get("wired") or self.wired_input
        try:
            diffs = self.restore_all()
        finally:
            self.snapshot, self.wired_input = None, wired
        if diffs:
            raise ProbeError(
                "the pending restore did not bring the box back (%s): look at it, then try again, or `forget "
                "--discard-pending`" % "; ".join("%s %s -> %s" % d for d in diffs[:4])
            )
        self.clear_pending()
        self._log("the box reads as saved; the pending restore is deleted")
        return True

    # -- requests ----------------------------------------------------------------------------------

    def _guard(self, method, path, body):
        """Refuses, before the network, every request the probe must never send (module's text)."""
        p = path.split("?", 1)[0]
        body = body if isinstance(body, dict) else {}
        if method != "GET" and (p.startswith("/ir") or p.startswith("/presets")):
            raise ProbeError("guard: %s %s is never sent" % (method, p))
        if method == "PUT" and p == "/hue" and set(body) - {"groupId"}:
            raise ProbeError("guard: a bridge change is never sent")
        if method in ("PUT", "POST") and p == "/device" and set(body) & {"action", "update", "bluetooth"}:
            raise ProbeError("guard: a device action, update or bluetooth change is never sent")
        if method == "DELETE":
            match = re.fullmatch(r"/registrations/([^/]+)", p)
            if not match or (match.group(1) in self.known_ids and match.group(1) not in self.own_ids):
                raise ProbeError("guard: DELETE %s is never sent" % p)
        if method == "PUT" and p == "/behavior" and self.snapshot is not None:
            have = self.snapshot.get("behavior") or {}
            for key, value in body.items():
                if isinstance(have.get(key), dict) and isinstance(value, dict):
                    if set(value) - set(have[key]):
                        raise ProbeError("guard: a behavior key the box lacks is never sent")
                elif key not in have and not (key in SB62_CANDIDATES and value == 0):
                    raise ProbeError("guard: a behavior key the box lacks is never sent")

    def req(self, method, path, body=None, token=OWN, raw=None):
        if token is OWN:
            token = self.reg["token"]
        self._guard(method, path, body)
        return self.client.request(method, path, body=body, token=token, raw=raw)

    def put(self, body, path="/execution", token=OWN):
        """A PUT whose answer should be 200: code 16 (the box busy with its bridge a moment) is retried
        after 1, 2 and 4 s; the last answer either way. Refusal checks go through refuse(), never here."""
        answer = self.req("PUT", path, body, token=token)
        for wait in BACKOFF_S:
            if answer.code != 16:
                break
            self.client.sleep(wait)
            answer = self.req("PUT", path, body, token=token)
        return answer

    def _observe(self, method, path, body, answer):
        """SB8, SB10, SB11 on every answer; the error fixtures."""
        if answer.status is None:
            return
        tokens = [r["token"] for r in (self.reg, self.second) if r]
        self._inv("SB8", not any(t and t in answer.text for t in tokens), "%s answered a token" % method)
        if answer.status != 200:
            ok = (
                isinstance(answer.body, dict)
                and isinstance(answer.code, int)
                and isinstance(answer.body.get("message"), str)
            )
            ok = ok and CODE_STATUS.get(answer.code, answer.status) == answer.status
            self._inv("SB10", ok, "%s → %s" % (describe(method, path), self.show(answer)))
            if isinstance(answer.body, dict) and "code" in answer.body:
                key = "code %s" % answer.body.get("code")
                if key not in self.errors:
                    self.errors[key] = {
                        "request": "%s /api/v1%s" % (method, path),
                        "status": answer.status,
                        "body": self.redactor.json(answer.body),
                    }
        else:
            self._inv("SB10", answer.body is not None, "%s → %s" % (describe(method, path), self.show(answer)))
            if method in ("PUT", "DELETE"):
                self._inv("SB11", answer.body == {}, "%s → %s" % (describe(method, path, body), self.show(answer)))

    def _inv(self, rule, ok, sample):
        counts = self.inv[rule]
        counts[0 if ok else 1] += 1
        if not ok and counts[2] is None:
            counts[2] = sample

    def read(self):
        """GET /api/v1 with the token: the state, or None. SB3, SB4, SB90, SB113 on every read."""
        answer = self.req("GET", "")
        if answer.status != 200 or not isinstance(answer.body, dict):
            return None
        st = answer.body
        self.state = st
        e = st.get("execution") or {}
        m = e.get("mode")
        if "syncActive" in e:
            self._inv(
                "SB3", (e["syncActive"] is True) == (m in SYNC_MODES), "mode %s, syncActive %s" % (m, e["syncActive"])
            )
        if "hdmiActive" in e:
            self._inv(
                "SB4", (e["hdmiActive"] is True) == (m != "powersave"), "mode %s, hdmiActive %s" % (m, e["hdmiActive"])
            )
        cs = dig(st, "hue.connectionState")
        if cs is not None:
            self._inv("SB90", cs in CONNECTION_STATES, "connectionState %s" % cs)
        dev = st.get("device") or {}
        self._inv(
            "SB113",
            str(dev.get("uniqueId", "")).upper() == self.box_id and dev.get("deviceType") == self.model,
            "uniqueId or deviceType changed",
        )
        for reg_id in st.get("registrations") or {}:
            self.known_ids.add(str(reg_id))
        return st

    def wait_for(self, pred, timeout=None):
        """Read until pred(state) holds or `timeout` passes: (held, last state)."""
        deadline = self.client.clock() + (self.settle_s if timeout is None else timeout)
        st = None
        while True:
            st = self.read()
            if st is not None and pred(st):
                return True, st
            if self.client.clock() >= deadline:
                return False, st
            self.client.sleep(self.poll_s)

    def steady(self, pred, hold=None):
        """pred holds now and still after `hold` (STEADY_S): (held, last state)."""
        st = self.read()
        if st is None or not pred(st):
            return False, st
        hold = self.steady_s if hold is None else hold
        if hold > 0:
            self.client.sleep(hold)
            st = self.read()
            return st is not None and pred(st), st
        return True, st

    def prep(self, body, path="/execution", until=None, timeout=None, what=None):
        """A PUT that prepares a check: 200, retried on 16 or 503; then `until` (a predicate, or for an
        execution body the mode or input it names). Precondition when it does not happen."""
        answer = self.put(body, path)
        if answer.status != 200:
            raise Precondition("%s was refused: %s" % (what or describe("PUT", path, body), self.show(answer)))
        if until is None and path == "/execution" and isinstance(body, dict):
            if "mode" in body:
                until = lambda s, m=body["mode"]: mode_of(s) == m  # noqa: E731
            elif "hdmiSource" in body:
                until = lambda s, k=body["hdmiSource"]: dig(s, "execution.hdmiSource") == k  # noqa: E731
        if until is not None:
            held, st = self.wait_for(until, timeout)
            if not held:
                raise Precondition(
                    "after %s the box read mode %s on %s"
                    % (what or describe("PUT", path, body), mode_of(st), dig(st, "execution.hdmiSource"))
                )
            return st
        return self.read()

    def refused(self, rule, answer, status, code, what):
        self.v.check(
            rule,
            answer.status == status and answer.code == code,
            "%s → HTTP %d code %d" % (what, status, code),
            None if answer.status == status and answer.code == code else self.show(answer),
        )
        if answer.status == 200 and isinstance(answer.body, dict) and answer.body.get("accessToken"):
            self._drop_stray(answer.body)
        return answer

    def refuse(self, rule, body, status, code, path="/execution", token=OWN, method="PUT", raw=None):
        answer = self.req(method, path, body, token=token, raw=raw)
        return self.refused(rule, answer, status, code, describe(method, path, body, raw))

    def _drop_stray(self, body):
        """A registration a refusal check made by accident: deleted at once with its own token."""
        reg_id, token = str(body.get("registrationId")), body.get("accessToken")
        self.redactor.secret(token)
        self.own_ids.add(reg_id)
        answer = self.client.request("DELETE", "/registrations/%s" % reg_id, token=token)
        self._log("a registration was made by accident and deleted again: %s" % self.show(answer))

    # -- box facts ---------------------------------------------------------------------------------

    @property
    def inputs(self):
        return inputs_of(self.snapshot)

    @property
    def level(self):
        level = dig(self.snapshot, "device.apiLevel")
        return level if isinstance(level, int) else 0

    @property
    def bridge_mode(self):
        hue = (self.snapshot or {}).get("hue")
        return isinstance(hue, dict) and hue.get("operatingMode") != "standalone"

    @property
    def areas(self):
        return sorted(dig(self.snapshot, "hue.groups") or {})

    @property
    def area0(self):
        return dig(self.snapshot, "execution.hueTarget") or dig(self.snapshot, "hue.groupId")

    @property
    def area2(self):
        return next((a for a in self.areas if a != self.area0), None)

    @property
    def source0(self):
        return dig(self.snapshot, "execution.hdmiSource")

    @property
    def wired(self):
        """The box's wired input (#602): --wired, else the input the snapshot shows."""
        return self.wired_input or self.source0

    def other_input(self, than, prefer_status=None):
        others = [k for k in self.inputs if k != than]
        if prefer_status:
            same = [k for k in others if dig(self.state, "hdmi.%s.status" % k) == prefer_status]
            if same:
                return same[0]
        return others[0] if others else None

    def ensure(self, mode, source=None):
        """The box in `mode` (on `source` when given), waiting for a sync to reach the bridge."""
        st = self.read()
        if st is None:
            raise Precondition("the box did not answer GET /api/v1")
        if source and dig(st, "execution.hdmiSource") != source:
            if mode_of(st) in SYNC_MODES:
                st = self.prep({"mode": "passthrough"})
            st = self.prep({"hdmiSource": source})
        if mode_of(st) != mode:
            st = self.prep({"mode": mode})
        if mode in SYNC_MODES and self.bridge_mode:
            self.wait_for(lambda s: dig(s, "hue.connectionState") == "streaming")
        return self.state

    def streaming_to(self, area):
        return lambda s: dig(s, "hue.connectionState") == "streaming" and dig(s, "hue.groups.%s.active" % area) is True

    def stopped(self, area):
        return lambda s: dig(s, "hue.connectionState") == "connected" and dig(s, "hue.groups.%s.active" % area) is False

    # -- restoring ---------------------------------------------------------------------------------

    def restore_settings(self, hold=None):
        """The snapshot's behavior, port names and types, device name and LED, brightness, the three modes'
        settings and the area: each PUT only for what differs. An input's behavior goes back as its whole
        object, right whether the box merges a partial one or not (AM25). `hold` ({input: {key: value}}) puts
        those keys at that value for now instead (the restore's linkAutoSync, #602)."""
        st = self.read()
        snap = self.snapshot
        if st is None or snap is None:
            return
        b0, b1 = copy.deepcopy(snap.get("behavior") or {}), st.get("behavior") or {}
        for key, inner in (hold or {}).items():
            if isinstance(b0.get(key), dict):
                b0[key].update(inner)
        body = {}
        for key, value in b0.items():
            if isinstance(value, dict):
                whole = {k: v for k, v in value.items() if not isinstance(v, dict)}
                if any(dig(b1, "%s.%s" % (key, k)) != v for k, v in whole.items()):
                    body[key] = whole
            elif b1.get(key) != value:
                body[key] = value
        if body:
            self._restore_put(body, "/behavior")
        for port in self.inputs + ["output"]:
            p0, p1 = dig(snap, "hdmi.%s" % port) or {}, dig(st, "hdmi.%s" % port) or {}
            body = {k: p0[k] for k in ("name", "type") if k in p0 and p1.get(k) != p0[k]}
            if body:
                self._restore_put(body, "/hdmi/%s" % port)
        d0, d1 = snap.get("device") or {}, st.get("device") or {}
        body = {k: d0[k] for k in ("name", "ledMode") if k in d0 and d1.get(k) != d0[k]}
        if body:
            self._restore_put(body, "/device")
        e0, e1 = snap.get("execution") or {}, st.get("execution") or {}
        body = {}
        if "brightness" in e0 and e1.get("brightness") != e0["brightness"]:
            body["brightness"] = e0["brightness"]
        for m, keys in (
            ("video", ("intensity", "backgroundLighting")),
            ("game", ("intensity", "backgroundLighting")),
            ("music", ("intensity", "palette")),
        ):
            diff = {k: e0[m][k] for k in keys if k in (e0.get(m) or {}) and (e1.get(m) or {}).get(k) != e0[m][k]}
            if diff:
                body[m] = diff
        if self.bridge_mode and e0.get("hueTarget") and e1.get("hueTarget") != e0["hueTarget"]:
            body["hueTarget"] = e0["hueTarget"]
        if body:
            self._restore_put(body, "/execution")

    def _restore_put(self, body, path):
        try:
            self.prep(body, path, what="restoring %s" % path)
        except Precondition as error:
            self._log("restore: %s" % error)

    def restore_all(self):
        """Everything back, the box left awake on its wired input with a picture (#602; the module's text):
        restore_settings, the modes and inputs of plan_restore (a box asleep woken first, alone; never a
        power save), the picture (restore_picture: the cure there when it has none), then read again:
        [(path, before, now)] for whatever still differs from restore_target, and a picture the snapshot
        had there and the end has not."""
        hold = self._autosync_hold()
        self.restore_settings(hold)
        st = self.read()
        missing = []
        if st is not None:
            for body in plan_restore(self.snapshot, st, self.inputs, wired=self.wired):
                try:
                    if body == {"hdmiActive": True}:
                        self.prep(body, until=lambda s: mode_of(s) != "powersave", what="restoring: the wake")
                    else:
                        self.prep(body, what="restoring %s" % json.dumps(body, sort_keys=True))
                    if body.get("mode") in SYNC_MODES and self.bridge_mode:
                        self.wait_for(lambda s: dig(s, "hue.connectionState") == "streaming")
                except Precondition as error:
                    self._log("restore: %s" % error)
            self.restore_settings(hold)
            missing = self.restore_picture()
            if hold:
                self._release_hold(picture=picture_of(self.state, self.wired) is True)
        final = self.read()
        if final is None:
            return [("everything", "read", "no answer")]
        return restore_diff(self.snapshot, final, wired=self.wired) + missing

    def _autosync_hold(self):
        """{input: {"linkAutoSync": 0}} while the restore wakes a box that is not to sync on a wired input
        whose first linkAutoSync is 1: a wake there syncs by itself once the input links (AF16); None
        otherwise."""
        k = self.wired
        if not k or self.snapshot is None or mode_of(restore_target(self.snapshot, k)) in SYNC_MODES:
            return None
        if dig(self.snapshot, "behavior.%s.linkAutoSync" % k) == 1:
            return {k: {"linkAutoSync": 0}}
        return None

    def _release_hold(self, picture):
        """The held linkAutoSync back at its first value once the input reads linked (or at once with no
        picture to wait for); a sync the box then starts by itself is stopped once (8.4's stop)."""
        k = self.wired
        if picture:
            self.wait_for(lambda s: dig(s, "hdmi.%s.status" % k) == "linked", timeout=self.cure_cfg["wait_s"])
        self.restore_settings()
        watch = max(2 * self.steady_s, self.cure_cfg["wait_s"] / 3.0)  # AF16's sync came 4.4 s after the link
        held, st = self.steady(lambda s: mode_of(s) not in SYNC_MODES, hold=watch)
        if not held and mode_of(st) in SYNC_MODES:
            self._log("restore: the box synced by itself once %s's linkAutoSync was back (AF16): stopped once" % k)
            self._restore_put({"syncActive": False}, "/execution")

    def restore_picture(self):
        """The box awake on its wired input with a picture (#602): none within picture_s, the cure there
        (AF20), with the start when the box is to sync; twice at most where the snapshot had a picture on that
        input, once where it had none (the source off: the sleep and wake still leave the box having slept
        on it, 5.3). [(path, before, now)] for a picture the snapshot had there and the end has not."""
        k = self.wired
        if not k or k not in self.inputs:
            return []
        target = mode_of(restore_target(self.snapshot, k))
        start = target if target in SYNC_MODES else None
        expect = picture_of(self.snapshot, k) if self.source0 == k else None
        held, st = self.wait_for(lambda s: picture_of(s, k) is not False, timeout=self.cure_cfg["picture_s"])
        tries = 0
        while not held and tries < (self.cure_cfg["tries"] if expect else 1):
            tries += 1
            self._log("restore: no picture on %s: the cure there (try %d)" % (k, tries))
            try:
                seen = self.cure(k, start=start)
            except Precondition as error:
                self._log("restore: the cure could not run: %s" % error)
                break
            held = seen["picture"] is not False
            self._log(
                "restore: the cure on %s: %s"
                % (k, "a picture %.1f s after its sleep" % seen["picture_at"] if seen["picture"] else "no picture")
            )
        st = self.read()
        if expect and picture_of(st, k) is not True:
            return [("picture on %s" % k, "a picture", "none")]
        return []

    def cure(self, k, start=None, wait=True, trace=None):
        """The cure of docs/syncbox-awake-design.md 7.4 on input k (AF20, R7), each PUT alone: a box asleep
        woken and one elsewhere put on k (a read that shows it), {"mode": "powersave"}, a read that shows it
        asleep (else the wake goes step_s after the sleep's answer), sleep_s, {"hdmiActive": true}, a read
        that shows it awake, start_s after the wake's answer {"mode": start, "syncActive": true} when `start`
        is a sync mode, then (`wait`) a picture on k within wait_s. What it saw, in seconds from the sleep's
        PUT: {"asleep", "wake", "awake", "start", "picture_at"} (None where it did not happen), "picture"
        (True, False, or None when not waited for) and "at" (the sleep's PUT on the trace's clock). Once the
        sleep is out its wake goes, even when a later step fails (R7)."""
        c = self.cure_cfg
        tr = trace or Trace(self, every_s=self.poll_s)
        st = tr.read()
        if st is None:
            raise Precondition("the box did not answer GET /api/v1")
        if mode_of(st) == "powersave":
            tr.put({"hdmiActive": True}, what="wake")
            _, st = tr.until(is_awake, c["step_s"])
        if dig(st, "execution.hdmiSource") != k:
            tr.put({"hdmiSource": k}, what="cure: input %s" % k)
            t, st = tr.until(lambda s: is_awake(s) and dig(s, "execution.hdmiSource") == k, c["step_s"])
            if t is None:
                raise Precondition("the box did not read %s awake for the cure" % k)
        sleep = tr.put({"mode": "powersave"}, what="cure: sleep")
        try:
            asleep, _ = tr.until(is_asleep, c["step_s"])
            if asleep is not None and c["sleep_s"] > 0:
                self.client.sleep(c["sleep_s"])
            wake = tr.put({"hdmiActive": True}, what="cure: wake")
            woke, _ = tr.until(is_awake, c["step_s"])
        except Precondition:
            self.put({"hdmiActive": True})  # the cure's wake goes even when its try fails (R7): never left asleep
            raise
        seen = {"asleep": asleep, "wake": wake, "awake": woke, "start": None, "picture_at": None, "picture": None}
        if start in SYNC_MODES:
            left = c["start_s"] - (tr.now() - wake)
            if left > 0:
                self.client.sleep(left)
            seen["start"] = tr.put({"mode": start, "syncActive": True}, what="cure: start")
        if wait:
            seen["picture_at"], _ = tr.until(lambda s: picture_of(s, k) is True, c["wait_s"])
            seen["picture"] = seen["picture_at"] is not None
        for key in ("asleep", "wake", "awake", "start", "picture_at"):
            if seen[key] is not None:
                seen[key] = round(seen[key] - sleep, 2)
        seen["at"] = sleep  # the sleep's PUT on the trace's clock
        return seen

    def seat(self, k):
        """The box awake on k having slept there while awake on it (the cure's sleep and wake, no start, no
        wait): what a check that slept the box elsewhere leaves for the next one (AF20, 5.3)."""
        self.cure(k, wait=False)

    # -- the checks --------------------------------------------------------------------------------

    @check("the state", "SB1", "SB12", "SB14", "SB62", "SB64", "SB84", "SB85", "SB88")
    def c_state(self):
        st = self.snapshot
        need = ["device", "execution", "hdmi", "behavior", "hue", "registrations", "presets"]
        missing = [k for k in need if k not in st]
        ir_ok = ("ir" not in st) if self.model == "HSB3" else ("ir" in st)
        self.v.check(
            "SB1",
            not missing and ir_ok,
            "GET /api/v1 holds device, execution, hdmi, behavior, hue, registrations, presets%s"
            % (" and no ir (HSB3)" if self.model == "HSB3" else " and ir"),
            "missing %s%s" % (", ".join(missing) or "nothing", "" if ir_ok else "; ir is the other way"),
        )
        unkeyed = self.unkeyed_device
        leaked = [k for k in ("wifi", "update", "ledMode", "action", "pushlink") if k in unkeyed]
        lacking = [k for k in ("name", "deviceType", "uniqueId", "apiLevel", "firmwareVersion") if k not in unkeyed]
        self.v.check(
            "SB12",
            not leaked and not lacking,
            "GET /device without a token answers the identifying fields only (keys: %s)" % ", ".join(sorted(unkeyed)),
            "also %s; lacks %s" % (", ".join(leaked) or "nothing", ", ".join(lacking) or "nothing"),
        )
        answer = self.req("GET", "/device")
        body = answer.body if isinstance(answer.body, dict) else {}
        more = sorted(set(body) - set(unkeyed))
        self.v.check(
            "SB14",
            answer.status == 200 and set(unkeyed) <= set(body) and bool(more),
            "GET /device with the token answers the whole device (also %s)" % ", ".join(more),
            self.show(answer),
        )
        # SB62 and SB64: the behavior keys of this model and level.
        behavior = st.get("behavior") or {}
        top = {"arcBypassMode", "cecPowersave", "inactivePowersave"}
        per_input = {"cecInputSwitch", "linkAutoSync"}
        if self.model in ("HSB1", "HSB2"):
            top |= {"usbPowersave", "hpdInputSwitch"}
        if self.model == "HSB1":
            top.add("forceDoviNative")
            per_input.add("hdrMode")
        if self.level >= 14:
            top.add("soloMode")
        if self.level >= 10:
            per_input.add("hpdInputPortSwitch")
        foreign = {"forceDoviNative", "hdrMode"} if self.model != "HSB1" else set()
        if self.model == "HSB3":
            foreign |= {"usbPowersave", "hpdInputSwitch"}
        have_top = {k for k, v in behavior.items() if not isinstance(v, dict)}
        lacks = sorted(top - have_top)
        for k in self.inputs:
            lacks += ["%s.%s" % (k, f) for f in sorted(per_input - set(behavior.get(k) or {}))]
        wrong = sorted(have_top & foreign)
        for k in self.inputs:
            wrong += ["%s.%s" % (k, f) for f in sorted(set(behavior.get(k) or {}) & foreign)]
        extra = sorted(have_top - top - foreign)
        self.v.check(
            "SB62",
            not lacks and not wrong,
            "the behavior keys of %s at level %d%s"
            % (self.model, self.level, "; also: %s" % ", ".join(extra) if extra else ""),
            "lacks %s; has another model's %s" % (", ".join(lacks) or "nothing", ", ".join(wrong) or "nothing"),
        )
        want64 = ["arcBypassMode"] + (["soloMode"] if self.level >= 14 else [])
        self.v.check(
            "SB64",
            all(k in behavior for k in want64),
            "%s stored and shown" % " and ".join(want64),
            "lacks %s" % ", ".join(k for k in want64 if k not in behavior),
        )
        # SB84: the probe's registration as the box lists it.
        regs = st.get("registrations") or {}
        for reg in [r for r in (self.reg, self.second) if r]:
            entry = regs.get(reg["id"])
            if not isinstance(entry, dict):
                self.v.contra("SB84", "registration %s is not listed by GET /api/v1" % reg["id"])
                continue
            want = {"appName": APP_NAME, "instanceName": INSTANCE_NAME, "role": "user"}
            if self.level >= 10:
                want["verified"] = False
            bad = {k: entry.get(k) for k, v in want.items() if entry.get(k) != v}
            bad.update({k: "absent" for k in ("created", "lastUsed") if k not in entry})
            self.v.check(
                "SB84",
                not bad,
                "a new registration lists role user%s, created and lastUsed"
                % (", verified false" if self.level >= 10 else ""),
                json.dumps(bad, sort_keys=True),
            )
        self.lastused0 = dig(regs, "%s.lastUsed" % self.reg["id"])
        self.lastused0_at = self.client.clock()
        if self.second:
            first, second = regs.get(self.reg["id"]), regs.get(self.second["id"])
            same = (
                isinstance(first, dict)
                and isinstance(second, dict)
                and self.reg["id"] != self.second["id"]
                and first.get("appName") == second.get("appName")
                and first.get("instanceName") == second.get("instanceName")
            )
            answer = self.req("GET", "/registrations", token=self.second["token"])
            mine = self.req("GET", "/registrations")
            self.v.check(
                "SB85",
                same and answer.status == 200 and mine.status == 200,
                "the same names registered twice are two registrations, each token working on its own",
                "listed %s and %s; the second token: %s" % (bool(first), bool(second), self.show(answer)),
            )
        else:
            self.v.skip("SB85", HANDS["SB85"])

    @check("paths", "SB2")
    def c_paths(self):
        st = self.read()
        k = self.inputs[0]
        objects = [("/execution", "execution"), ("/hdmi/%s" % k, "hdmi.%s" % k)]
        if isinstance(dig(st, "behavior.%s" % k), dict):
            objects.append(("/behavior/%s" % k, "behavior.%s" % k))
        if self.area0 and dig(st, "hue.groups.%s" % self.area0) is not None:
            objects.append(("/hue/groups/%s" % self.area0, "hue.groups.%s" % self.area0))
        objects.append(("/registrations/%s" % self.reg["id"], "registrations.%s" % self.reg["id"]))
        for path, dotted in objects:
            answer = self.req("GET", path)
            self.v.check(
                "SB2",
                answer.status == 200 and similar(answer.body, dig(st, dotted)),
                "GET %s answers %s as GET /api/v1 shows it" % (path, dotted),
                self.show(answer),
            )
        for path in ("/nothing", "/execution/mode", "/hdmi/input%d" % (len(self.inputs) + 1)):
            self.refuse("SB2", None, 404, 10, path=path, method="GET")

    @check("tokens", "SB12", "SB13")
    def c_auth(self):
        b = dig(self.read(), "execution.brightness", 100)
        for method, path, body in (
            ("GET", "", None),
            ("GET", "/execution", None),
            ("PUT", "/execution", {"brightness": b}),
        ):
            self.refuse("SB12", body, 401, 2, path=path, token=None, method=method)
        stray = {"appName": APP_NAME, "instanceName": INSTANCE_NAME + "-stray"}
        for method, path, body in (("GET", "/device", None), ("GET", "", None), ("POST", "/registrations", stray)):
            self.refuse("SB13", body, 401, 2, path=path, token=WRONG_TOKEN, method=method)

    @check("methods", "SB15")
    def c_methods(self):
        st = self.read()
        b, name = dig(st, "execution.brightness", 100), dig(st, "device.name", "Sync Box")
        self.refuse("SB15", {"brightness": b}, 404, 10, method="POST")
        self.refuse("SB15", {"execution": {"brightness": b}}, 404, 10, path="")
        self.refuse("SB15", {"name": name}, 404, 10, path="/device", method="POST")

    @check("bodies", "SB16", "SB17", "SB18", "SB19", "SB20", "SB21", "SB56")
    def c_bodies(self):
        st = self.read()
        b = dig(st, "execution.brightness", 100)
        nb = b + 20 if b <= 180 else b - 20
        self.refuse("SB16", None, 400, 12, raw='{"brightness": ')
        self.refuse("SB17", {}, 400, 13)
        self.refuse("SB17", {}, 400, 13, path="/behavior")
        self.refuse("SB18", {"colour": 1}, 400, 13)
        self.refuse("SB18", {"lastSyncMode": dig(st, "execution.lastSyncMode", "video")}, 400, 13)
        self.refuse("SB18", {"uniqueId": dig(st, "device.uniqueId")}, 400, 13, path="/device")
        self.refuse("SB19", {"brightness": 300}, 400, 15)
        self.refuse("SB19", {"syncActive": "yes"}, 400, 15)
        self.refuse("SB19", {"brightness": "100"}, 400, 15)
        for body in ({"brightness": nb, "intensity": "bogus"}, {"brightness": nb, "hdmiSource": "input9"}):
            self.refuse("SB20", body, 400, 15)
            after = dig(self.read(), "execution.brightness")
            self.v.check(
                "SB20",
                after == b,
                "after the refused %s brightness still reads %s" % (json.dumps(body), b),
                "brightness %s" % after,
            )
        other = self.other_input(dig(st, "execution.hdmiSource"))
        if other:
            # SB56: a valid field applied early (the input, step 3) with a bad one applied late (step 9).
            self.refuse("SB56", {"hdmiSource": other, "brightness": 300}, 400, 15)
            now = dig(self.read(), "execution.hdmiSource")
            self.v.check(
                "SB56",
                now == dig(st, "execution.hdmiSource"),
                "the whole PUT is checked before any of it applies: the input did not change",
                "the input changed to %s" % now,
            )
        self.refuse("SB21", {"colour": 1, "brightness": 300}, 400, 13)
        self.refuse("SB21", None, 400, 12, raw='{"colour": 1, "brightness": 300')
        self.refuse(
            "SB21",
            {"appName": "", "instanceName": INSTANCE_NAME},
            400,
            15,
            path="/registrations",
            token=None,
            method="POST",
        )

    @check("values", "SB40", "SB42", "SB43", "SB47", "SB48", "SB49", "SB51")
    def c_values(self):
        st = self.read()
        before = mode_of(st)
        self.refuse("SB40", {"hdmiSource": "input%d" % (len(self.inputs) + 1)}, 400, 15)
        self.refuse("SB40", {"hdmiSource": "hdmi1"}, 400, 15)
        for value in (201, -1):
            self.refuse("SB42", {"brightness": value}, 400, 15)
        for value in (201, -201):
            self.refuse("SB43", {"incrementBrightness": value}, 400, 15)
        self.refuse("SB47", {"music": {"colour": 1}}, 400, 13)
        self.refuse("SB47", {"music": {"palette": "x"}}, 400, 15)
        self.refuse("SB47", {"video": {"palette": "neutral"}}, 400, 13)
        if self.bridge_mode:
            self.refuse("SB48", {"hueTarget": "00000000-0000-4000-8000-00000000d0d0"}, 400, 15)
        presets = dig(st, "presets") or {}
        numbers = [int(k) for k in presets if str(k).isdigit()]
        self.refuse("SB49", {"preset": str(max(numbers + [0]) + 900)}, 400, 15)
        for value in ("ambient", "off"):
            answer = self.refuse("SB51", {"mode": value}, 400, 15)
            if answer.status == 200 and before:
                self._restore_put({"mode": before}, "/execution")

    @check("settings refused", "SB60", "SB61", "SB62", "SB80", "SB81", "SB86", "SB94", "SB100", "SB110", "SB111")
    def c_refusals(self):
        st = self.read()
        before = mode_of(st)
        behavior = st.get("behavior") or {}
        k0 = self.inputs[0]
        self.refuse("SB60", {"cecPowersave": True}, 400, 15, path="/behavior")
        if isinstance(behavior.get(k0), dict) and "cecInputSwitch" in behavior[k0]:
            self.refuse("SB60", {"cecInputSwitch": behavior[k0]["cecInputSwitch"]}, 404, 10, path="/behavior/%s" % k0)
        for value in (10001, -1):
            self.refuse("SB61", {"inactivePowersave": value}, 400, 15, path="/behavior")
        lacking = next((k for k in SB62_CANDIDATES if k not in behavior), None)
        if lacking:
            self.refuse("SB62", {lacking: 0}, 400, 13, path="/behavior")
        self.refuse("SB80", {"appName": APP_NAME}, 400, 15, path="/registrations", token=None, method="POST")
        self.refuse(
            "SB80",
            {"appName": "", "instanceName": INSTANCE_NAME},
            400,
            15,
            path="/registrations",
            token=None,
            method="POST",
        )
        self.refuse(
            "SB81",
            {"appName": APP_NAME, "instanceName": INSTANCE_NAME + "-stray"},
            400,
            16,
            path="/registrations",
            token=None,
            method="POST",
        )
        numbers = [int(k) for k in (st.get("registrations") or {}) if str(k).isdigit()]
        self.refuse("SB86", None, 404, 10, path="/registrations/%d" % (max(numbers + [0]) + 1000), method="DELETE")
        if self.bridge_mode and self.area0:
            answer = self.refuse("SB94", {"active": True}, 400, 15, path="/hue/groups/%s" % self.area0)
            if answer.status == 200 and before:
                self._restore_put({"mode": before}, "/execution")
            self.refuse("SB94", {"active": False}, 404, 10, path="/hue/groups/00000000-0000-4000-8000-00000000d0d0")
        last = self.inputs[-1]
        port = "/hdmi/%s" % last
        self.refuse("SB100", {"status": "linked"}, 400, 13, path=port)
        self.refuse("SB100", {"lastSyncMode": "video"}, 400, 13, path=port)
        self.refuse("SB100", {"type": "bogus"}, 400, 15, path=port)
        self.refuse("SB100", {"name": ""}, 400, 15, path=port)
        self.refuse("SB100", {"name": "HDMI"}, 404, 10, path="/hdmi/input%d" % (len(self.inputs) + 1))
        self.refuse("SB100", {last: {"name": dig(st, "hdmi.%s.name" % last, "HDMI")}}, 404, 10, path="/hdmi")
        self.refuse("SB110", {"name": ""}, 400, 15, path="/device")
        self.refuse("SB110", {"ledMode": 3}, 400, 15, path="/device")
        self.refuse("SB111", {"apiLevel": dig(st, "device.apiLevel", 0)}, 400, 13, path="/device")

    @check("settings", "SB42", "SB43", "SB47", "SB60", "SB61", "SB100", "SB110")
    def c_settings(self):
        st = self.read()
        before = copy.deepcopy(st.get("execution") or {})
        for value in (0, 200):
            self.prep({"brightness": value})
            got = dig(self.read(), "execution.brightness")
            self.v.check("SB42", got == value, "brightness %d is taken and reads back" % value, "reads %s" % got)
        for start, step, want in ((150, 100, 200), (50, -100, 0), (0, 30, 30)):
            self.prep({"brightness": start})
            self.prep({"incrementBrightness": step})
            got = dig(self.read(), "execution.brightness")
            self.v.check(
                "SB43",
                got == want,
                "brightness %d, incrementBrightness %+d → %d" % (start, step, want),
                "reads %s" % got,
            )
        target = next(
            (m for m in ("game", "music", "video") if m != mode_of(st) and m != before.get("lastSyncMode")), "game"
        )
        x = other_intensity(dig(before, "%s.intensity" % target))
        self.prep({target: {"intensity": x}})
        st2 = self.read()
        self.v.check(
            "SB47",
            dig(st2, "execution.%s.intensity" % target) == x and mode_of(st2) == mode_of(st),
            "{%s: {intensity: %s}} sets that mode's setting and keeps the mode %s" % (target, x, mode_of(st)),
            "%s.intensity %s, mode %s" % (target, dig(st2, "execution.%s.intensity" % target), mode_of(st2)),
        )
        cec = dig(st, "behavior.cecPowersave")
        if cec in (0, 1):
            answer = self.put({"cecPowersave": cec}, "/behavior")
            self.v.check("SB60", answer.status == 200, "a flag sent as the number %d is taken" % cec, self.show(answer))
        for value in (10000, 0):
            self.prep({"inactivePowersave": value}, "/behavior")
            got = dig(self.read(), "behavior.inactivePowersave")
            self.v.check("SB61", got == value, "inactivePowersave %d is taken" % value, "reads %s" % got)
        last = self.inputs[-1]
        name = "HDMI %s probe" % last[5:]
        self.prep({"name": name}, "/hdmi/%s" % last)
        st3 = self.read()
        self.v.check(
            "SB100",
            dig(st3, "hdmi.%s.name" % last) == name,
            "PUT /hdmi/%s {name} renames the port" % last,
            "reads %r" % dig(st3, "hdmi.%s.name" % last),
        )
        answer = self.put({"type": dig(st3, "hdmi.%s.type" % last, "generic")}, "/hdmi/%s" % last)
        self.v.check("SB100", answer.status == 200, "PUT /hdmi/%s {type} is taken" % last, self.show(answer))
        for key in ("name", "ledMode"):
            if key in (st.get("device") or {}):
                answer = self.put({key: st["device"][key]}, "/device")
                self.v.check("SB110", answer.status == 200, "PUT /device {%s} is taken" % key, self.show(answer))

    @check("passthrough", "SB6", "SB30", "SB33", "SB34", "SB36")
    def c_passthrough(self):
        st = self.read()
        was = mode_of(st)
        st = self.prep({"mode": "passthrough"})
        self.v.confirm("SB30", "{mode: passthrough} from %s → passthrough" % was)
        self.sample("passthrough", st)
        if was in SYNC_MODES and self.bridge_mode and self.area0:
            held, st = self.wait_for(self.stopped(self.area0))
            self.v.check(
                "SB6",
                held,
                "stopping a sync makes the link connected and the area inactive",
                "connectionState %s, area active %s"
                % (dig(st, "hue.connectionState"), dig(st, "hue.groups.%s.active" % self.area0)),
            )
        for rule, body in (
            ("SB33", {"syncActive": False}),
            ("SB36", {"toggleSyncActive": False}),
            ("SB36", {"toggleHdmiActive": False}),
            ("SB34", {"hdmiActive": True}),
        ):
            answer = self.put(body)
            held, st = self.steady(lambda s: mode_of(s) == "passthrough")
            self.v.check(
                rule,
                answer.status == 200 and held,
                "in passthrough %s → 200 and no change" % json.dumps(body),
                "%s, then mode %s" % (self.show(answer), mode_of(st)),
            )

    @check("behavior writes", "SB63")
    def c_behavior_quiet(self):
        st = self.ensure("passthrough", self.source0)
        behavior = st.get("behavior") or {}
        body = {}
        if "hpdInputSwitch" in behavior:
            body["hpdInputSwitch"] = 1
        for k in self.inputs:
            flags = behavior.get(k) or {}
            inner = {f: 1 for f in ("cecInputSwitch", "linkAutoSync") if f in flags}
            if inner:
                body[k] = inner
        before = (mode_of(st), dig(st, "execution.hdmiSource"))
        self.prep(body, "/behavior")
        held, st = self.steady(lambda s: (mode_of(s), dig(s, "execution.hdmiSource")) == before, hold=2 * self.steady_s)
        self.v.check(
            "SB63",
            held,
            "behavior writes (CEC, hot-plug and auto-sync on) change nothing until an event",
            "mode %s on %s" % (mode_of(st), dig(st, "execution.hdmiSource")),
        )

    @check("settings outside sync", "SB44", "SB45", "SB46")
    def c_settings_mode(self):
        st = self.ensure("passthrough")
        last = dig(st, "execution.lastSyncMode")
        last = last if last in SYNC_MODES else "video"
        e = st["execution"]
        x = other_intensity(dig(e, "%s.intensity" % last))
        others = {m: dig(e, "%s.intensity" % m) for m in SYNC_MODES if m != last}
        self.prep({"intensity": x})
        st = self.read()
        got = {m: dig(st, "execution.%s.intensity" % m) for m in SYNC_MODES}
        self.v.check(
            "SB44",
            got[last] == x and all(got[m] == v for m, v in others.items()) and mode_of(st) == "passthrough",
            "{intensity: %s} in passthrough writes lastSyncMode %s's and nothing else" % (x, last),
            json.dumps(got, sort_keys=True),
        )
        self.prep({"intensity": "intense"})
        for direction, want in (("next", "subtle"), ("previous", "intense")):
            self.prep({"cycleIntensity": direction})
            got = dig(self.read(), "execution.%s.intensity" % last)
            self.v.check("SB45", got == want, "cycleIntensity %s wraps to %s" % (direction, want), "reads %s" % got)
        if last != "music":
            bl = dig(st, "execution.%s.backgroundLighting" % last)
            if isinstance(bl, bool):
                self.prep({"backgroundLighting": not bl})
                got = dig(self.read(), "execution.%s.backgroundLighting" % last)
                self.v.check(
                    "SB46", got is (not bl), "backgroundLighting goes on lastSyncMode %s's" % last, "reads %s" % got
                )
                self.prep({"toggleBackgroundLighting": True})
                got = dig(self.read(), "execution.%s.backgroundLighting" % last)
                self.v.check("SB46", got is bl, "toggleBackgroundLighting flips it back", "reads %s" % got)
        else:
            self.refuse("SB46", {"backgroundLighting": True}, 400, 15)

    def _sample78(self):
        """SB78 on the selected input: linked → specs and true, true; otherwise "", false, false."""

        def consistent(s):
            port = dig(s, "execution.hdmiSource")
            linked = dig(s, "hdmi.%s.status" % port) == "linked"
            specs, video, audio = (
                dig(s, "hdmi.%s" % k) for k in ("contentSpecs", "videoSyncSupported", "audioSyncSupported")
            )
            if linked:
                return isinstance(specs, str) and bool(specs) and video is True and audio is True
            return specs == "" and video is False and audio is False

        st = self.read()
        if dig(st, "hdmi.contentSpecs") is None:
            self.v.skip("SB78", "this box shows no hdmi.contentSpecs")
            return
        held, st = self.wait_for(consistent, timeout=4.0 if self.settle_s else 0)
        port = dig(st, "execution.hdmiSource")
        status = dig(st, "hdmi.%s.status" % port)
        self.v.check(
            "SB78",
            held,
            "%s reads %s: contentSpecs %r, videoSyncSupported %s, audioSyncSupported %s"
            % (
                port,
                status,
                dig(st, "hdmi.contentSpecs"),
                dig(st, "hdmi.videoSyncSupported"),
                dig(st, "hdmi.audioSyncSupported"),
            ),
            "inconsistent for 4 s",
        )

    @check("inputs", "SB41", "SB78")
    def c_inputs(self):
        if len(self.inputs) < 2:
            self.v.skip("SB41", "a one-input box")
            self._sample78()
            return
        self.ensure("passthrough")
        first, last = self.inputs[0], self.inputs[-1]
        self.prep({"hdmiSource": last})
        self._sample78()
        for direction, want in (("next", first), ("previous", last)):
            answer = self.put({"cycleHdmiSource": direction})
            held, st = self.wait_for(lambda s, w=want: dig(s, "execution.hdmiSource") == w, timeout=4.0)
            self.v.check(
                "SB41",
                answer.status == 200 and held,
                "cycleHdmiSource %s wraps to %s" % (direction, want),
                "%s, then %s" % (self.show(answer), dig(st, "execution.hdmiSource")),
            )
            if direction == "next":
                self._sample78()
        for k in self.inputs[1:-1]:
            self.prep({"hdmiSource": k})
            self._sample78()
        self.prep({"hdmiSource": self.source0})

    @check("linked input", "SB72", "SB73")
    def c_linked(self):
        st = self.ensure("passthrough")
        linked = [k for k in self.inputs if dig(st, "hdmi.%s.status" % k) == "linked"]
        if not linked or dig(st, "hdmi.output.status") != "linked":
            for rule in ("SB72", "SB73"):
                self.v.skip(rule, "no input and output read linked (no source on): " + HANDS["SB73"])
            return
        k = self.source0 if self.source0 in linked else linked[0]
        self.prep({"hdmiSource": k})
        if isinstance(dig(st, "behavior.%s.linkAutoSync" % k), int):
            self.prep({k: {"linkAutoSync": 1}}, "/behavior")
        self.prep({"hdmiActive": False}, until=lambda s: mode_of(s) == "powersave")
        held, st = self.wait_for(lambda s: dig(s, "hdmi.%s.status" % k) == "plugged", timeout=4.0)
        self.sample("powersave", st)
        self.v.check(
            "SB72", held, "in powersave the linked %s reads plugged" % k, "reads %s" % dig(st, "hdmi.%s.status" % k)
        )
        self.prep({"hdmiActive": True}, until=lambda s: mode_of(s) != "powersave")
        held, st = self.steady(lambda s: mode_of(s) == "passthrough", hold=3 * self.steady_s)
        self.v.check(
            "SB73",
            held,
            "waking onto the linked %s with linkAutoSync 1 by a request starts no sync at once (the house box"
            " synced by itself 13 s later, AF16: SB139, measure --step AM31)" % k,
            "mode %s" % mode_of(st),
        )
        held, st = self.wait_for(lambda s: dig(s, "hdmi.%s.status" % k) == "linked", timeout=4.0)
        self.v.check("SB72", held, "awake again, %s reads linked" % k, "reads %s" % dig(st, "hdmi.%s.status" % k))

    @check("sync", "SB3", "SB4", "SB5", "SB6", "SB30", "SB32", "SB37", "SB38")
    def c_sync(self):
        self.ensure("passthrough", self.source0)
        answer = self.put({"mode": "game"})
        if answer.status != 200:
            raise Precondition(
                "the box would not sync: {mode: game} → %s (link %s)"
                % (self.show(answer), dig(self.state, "hue.connectionState"))
            )
        held, st = self.wait_for(lambda s: mode_of(s) == "game")
        if not self.v.check("SB30", held, "{mode: game} from passthrough → game", "mode %s" % mode_of(st)):
            raise Precondition("the box took {mode: game} but did not sync")
        self.sample("syncing", st)
        s0 = self.source0
        self.v.check(
            "SB5",
            dig(st, "execution.lastSyncMode") == "game" and dig(st, "hdmi.%s.lastSyncMode" % s0) == "game",
            "entering game sets execution.lastSyncMode and %s's to game" % s0,
            "%s and %s" % (dig(st, "execution.lastSyncMode"), dig(st, "hdmi.%s.lastSyncMode" % s0)),
        )
        if self.bridge_mode and self.area0:
            held, st = self.wait_for(self.streaming_to(self.area0))
            self.v.check(
                "SB6",
                held,
                "syncing makes the link streaming and the area active",
                "connectionState %s" % dig(st, "hue.connectionState"),
            )
        answer = self.put({"syncActive": True})
        held, st = self.steady(lambda s: mode_of(s) == "game")
        self.v.check(
            "SB32",
            answer.status == 200 and held,
            "{syncActive: true} while syncing changes nothing",
            "mode %s" % mode_of(st),
        )
        self.put({"toggleSyncMode": "game"})
        held, st = self.wait_for(lambda s: mode_of(s) == "passthrough")
        self.v.check("SB37", held, "{toggleSyncMode: game} while syncing game → passthrough", "mode %s" % mode_of(st))
        if held and self.bridge_mode and self.area0:
            held, st = self.wait_for(self.stopped(self.area0))
            self.v.check(
                "SB6",
                held,
                "stopping a sync makes the link connected and the area inactive",
                "connectionState %s" % dig(st, "hue.connectionState"),
            )
        self.put({"toggleSyncMode": "video"})
        held, st = self.wait_for(lambda s: mode_of(s) == "video")
        self.v.check("SB37", held, "{toggleSyncMode: video} from passthrough → video", "mode %s" % mode_of(st))
        seen, current = [], mode_of(st)
        for direction in ("next", "next", "next", "previous"):
            self.put({"cycleSyncMode": direction})
            held, st = self.wait_for(
                lambda s, c=current: mode_of(s) != c and mode_of(s) in SYNC_MODES, timeout=self.settle_s
            )
            want = cycle(SYNC_CYCLE, current, direction)
            seen.append("%s %s→%s" % (direction, current, mode_of(st)))
            self.v.check(
                "SB38",
                mode_of(st) == want,
                "cycleSyncMode %s from %s → %s" % (direction, current, want),
                "; ".join(seen),
            )
            current = mode_of(st)
        st = self.prep({"mode": "passthrough"})
        last = dig(st, "execution.lastSyncMode")
        want = cycle(SYNC_CYCLE, last, "next")
        self.put({"cycleSyncMode": "next"})
        held, st = self.wait_for(lambda s: mode_of(s) in SYNC_MODES)
        self.v.check(
            "SB38",
            mode_of(st) == want,
            "cycleSyncMode next from passthrough counts from lastSyncMode %s → %s" % (last, want),
            "mode %s" % mode_of(st),
        )

    @check("music", "SB46", "SB55")
    def c_music(self):
        self.ensure("music")
        self.refuse("SB46", {"backgroundLighting": True}, 400, 15)
        self.refuse("SB46", {"toggleBackgroundLighting": True}, 400, 15)
        st = self.read()
        x = other_intensity(dig(st, "execution.game.intensity"))
        music = dig(st, "execution.music.intensity")
        self.put({"mode": "game", "intensity": x})
        held, st = self.wait_for(lambda s: mode_of(s) == "game")
        self.v.check(
            "SB55",
            held and dig(st, "execution.game.intensity") == x and dig(st, "execution.music.intensity") == music,
            "{mode: game, intensity: %s} puts the intensity on game" % x,
            "mode %s, game %s, music %s"
            % (mode_of(st), dig(st, "execution.game.intensity"), dig(st, "execution.music.intensity")),
        )

    @check("areas", "SB7", "SB48", "SB95")
    def c_area(self):
        if not self.bridge_mode or not self.area0:
            raise Precondition("the box has no bridge area")
        a0, a2 = self.area0, self.area2
        if self.level < 10:
            self.refuse("SB95", {"groupId": a0}, 400, 13, path="/hue")
        if a2 is None:
            st = self.read()
            if "groupId" in (st.get("hue") or {}):
                self.v.check(
                    "SB7",
                    dig(st, "hue.groupId") == dig(st, "execution.hueTarget"),
                    "hue.groupId names the hueTarget area (one area: no change tried)",
                    dig(st, "hue.groupId"),
                )
            self.v.skip("SB48", "the bridge has one entertainment area")
            if self.level >= 10:
                self.v.skip("SB95", "the bridge has one entertainment area")
            return
        self.ensure("game")
        answer = self.put({"hueTarget": a2})
        st = self.read()
        self.v.check(
            "SB48",
            answer.status == 200 and dig(st, "execution.hueTarget") == a2,
            "{hueTarget: <the other area>} is taken and reads as sent",
            self.show(answer),
        )
        if "groupId" in (st.get("hue") or {}):
            self.v.check("SB7", dig(st, "hue.groupId") == a2, "hue.groupId follows hueTarget", dig(st, "hue.groupId"))
        held, st = self.wait_for(lambda s: self.streaming_to(a2)(s) and dig(s, "hue.groups.%s.active" % a0) is False)
        self.v.check(
            "SB48",
            held,
            "while syncing the stream moves: the old area inactive, the new one active",
            "old %s, new %s" % (dig(st, "hue.groups.%s.active" % a0), dig(st, "hue.groups.%s.active" % a2)),
        )
        if self.level >= 10 and "groupId" in (st.get("hue") or {}):
            answer = self.put({"groupId": a0}, "/hue")
            st = self.read()
            self.v.check(
                "SB95",
                answer.status == 200 and dig(st, "execution.hueTarget") == a0,
                "PUT /hue {groupId} selects the area as hueTarget does (level %d)" % self.level,
                "%s, hueTarget %s" % (self.show(answer), dig(st, "execution.hueTarget")),
            )
            self.v.check(
                "SB7",
                dig(st, "hue.groupId") == dig(st, "execution.hueTarget") == a0,
                "hueTarget follows hue.groupId",
                dig(st, "execution.hueTarget"),
            )
        else:
            self.prep({"hueTarget": a0}, until=lambda s: dig(s, "execution.hueTarget") == a0)
        self.wait_for(self.streaming_to(a0))

    @check("input while syncing", "SB39")
    def c_input_sync(self):
        if len(self.inputs) < 2:
            raise Precondition("a one-input box")
        s0 = self.source0
        st = self.ensure("game", s0)
        s2 = self.other_input(s0, prefer_status=dig(st, "hdmi.%s.status" % s0))
        answer = self.put({"hdmiSource": s2})
        self.wait_for(lambda s: dig(s, "execution.hdmiSource") == s2, timeout=4.0)
        held, st = self.steady(
            lambda s: dig(s, "execution.hdmiSource") == s2 and mode_of(s) == "game", hold=2 * self.steady_s
        )
        self.v.check(
            "SB39",
            answer.status == 200 and held,
            "{hdmiSource: %s} while syncing game keeps syncing game (%s reads %s)"
            % (s2, s2, dig(st, "hdmi.%s.status" % s2)),
            "mode %s on %s" % (mode_of(st), dig(st, "execution.hdmiSource")),
        )
        self.v.check(
            "SB39",
            dig(st, "hdmi.%s.lastSyncMode" % s2) == "game",
            "game becomes %s's lastSyncMode" % s2,
            dig(st, "hdmi.%s.lastSyncMode" % s2),
        )
        self.put({"hdmiSource": s0})
        self.wait_for(lambda s: dig(s, "execution.hdmiSource") == s0, timeout=4.0)

    @check("stopping an area's stream", "SB94")
    def c_stop_area(self):
        if not self.bridge_mode or not self.area0:
            raise Precondition("the box has no bridge area")
        a0 = self.area0
        self.ensure("game", self.source0)
        held, _ = self.wait_for(self.streaming_to(a0))
        if not held:
            raise Precondition("the box did not stream to its area")
        answer = self.put({"active": False}, "/hue/groups/%s" % a0)
        held, st = self.wait_for(lambda s: mode_of(s) == "passthrough" and self.stopped(a0)(s))
        self.v.check(
            "SB94",
            answer.status == 200 and held,
            "PUT /hue/groups/<its area> {active: false} → passthrough, connected, the area inactive",
            "%s, then mode %s, link %s" % (self.show(answer), mode_of(st), dig(st, "hue.connectionState")),
        )
        answer = self.put({"active": False}, "/hue/groups/%s" % a0)
        held, st = self.steady(lambda s: mode_of(s) == "passthrough" and dig(s, "hue.groups.%s.active" % a0) is False)
        self.v.check(
            "SB94",
            answer.status == 200 and held,
            "the same on an inactive area → 200 and nothing",
            "%s, mode %s" % (self.show(answer), mode_of(st)),
        )

    @check("sync on and off", "SB32", "SB33", "SB36")
    def c_resume(self):
        st = self.ensure("passthrough", self.source0)
        want = dig(st, "hdmi.%s.lastSyncMode" % self.source0)
        self.put({"syncActive": True})
        held, st = self.wait_for(lambda s: mode_of(s) in SYNC_MODES)
        self.v.check(
            "SB32",
            mode_of(st) == want,
            "{syncActive: true} in passthrough syncs in %s's lastSyncMode %s" % (self.source0, want),
            "mode %s" % mode_of(st),
        )
        self.put({"syncActive": False})
        held, st = self.wait_for(lambda s: mode_of(s) == "passthrough")
        self.v.check("SB33", held, "{syncActive: false} while syncing → passthrough", "mode %s" % mode_of(st))
        for body, want_mode in (
            ({"toggleSyncActive": True}, "sync"),
            ({"toggleSyncActive": True}, "passthrough"),
            ({"toggleHdmiActive": True}, "powersave"),
            ({"toggleHdmiActive": True}, "passthrough"),
        ):
            self.put(body)
            held, st = self.wait_for(
                lambda s, w=want_mode: (mode_of(s) in SYNC_MODES) if w == "sync" else (mode_of(s) == w)
            )
            self.v.check("SB36", held, "%s → %s" % (json.dumps(body), want_mode), "mode %s" % mode_of(st))

    @check("powersave", "SB31", "SB32", "SB33", "SB34", "SB35", "SB36", "SB38", "SB39", "SB50", "SB55")
    def c_powersave(self):
        s0 = self.source0
        st = self.ensure("passthrough", s0)
        self.prep({"syncActive": True}, until=lambda s: mode_of(s) in SYNC_MODES)
        self.put({"hdmiActive": False})
        held, st = self.wait_for(lambda s: mode_of(s) == "powersave")
        self.v.check("SB35", held, "{hdmiActive: false} while syncing → powersave", "mode %s" % mode_of(st))
        if not held:
            raise Precondition("the box did not go to powersave")
        self.sample("powersave", st)
        powersave = lambda s: mode_of(s) == "powersave"  # noqa: E731
        b = dig(st, "execution.brightness", 100)
        nb = b + 30 if b <= 170 else b - 30
        x = other_intensity(dig(st, "execution.video.intensity"))
        settings = [
            ({"brightness": nb}, "execution.brightness", nb),
            ({"video": {"intensity": x}}, "execution.video.intensity", x),
        ]
        if self.bridge_mode and self.area2:
            settings.append(({"hueTarget": self.area2}, "execution.hueTarget", self.area2))
        for body, path, want in settings:
            answer = self.put(body)
            held, st = self.steady(lambda s, p=path, w=want: powersave(s) and dig(s, p) == w)
            self.v.check(
                "SB50",
                answer.status == 200 and held,
                "in powersave %s applies and does not wake" % json.dumps(body),
                "%s, mode %s, %s %s" % (self.show(answer), mode_of(st), path, dig(st, path)),
            )
        if self.bridge_mode and self.area2:
            self.prep({"hueTarget": self.area0}, until=lambda s: dig(s, "execution.hueTarget") == self.area0)
        s2 = self.other_input(s0)
        if s2:
            answer = self.put({"hdmiSource": s2})
            held, st = self.steady(lambda s: powersave(s) and dig(s, "execution.hdmiSource") == s2)
            self.v.check(
                "SB39",
                answer.status == 200 and held,
                "{hdmiSource: %s} in powersave selects it and does not wake" % s2,
                "mode %s on %s" % (mode_of(st), dig(st, "execution.hdmiSource")),
            )
            self.prep({"hdmiSource": s0})
        for rule, body in (("SB33", {"syncActive": False}), ("SB36", {"toggleSyncActive": False})):
            answer = self.put(body)
            held, st = self.steady(powersave)
            self.v.check(
                rule,
                answer.status == 200 and held,
                "in powersave %s → 200 and no change" % json.dumps(body),
                "mode %s" % mode_of(st),
            )
        self.put({"hdmiActive": True})
        held, st = self.wait_for(lambda s: mode_of(s) == "passthrough")
        self.v.check("SB34", held, "{hdmiActive: true} in powersave → passthrough", "mode %s" % mode_of(st))
        self.prep({"hdmiActive": False}, until=powersave)
        want = dig(self.state, "hdmi.%s.lastSyncMode" % s0)
        self.put({"syncActive": True})
        held, st = self.wait_for(lambda s: mode_of(s) in SYNC_MODES)
        self.v.check(
            "SB32",
            mode_of(st) == want,
            "{syncActive: true} in powersave wakes and syncs in %s" % want,
            "mode %s" % mode_of(st),
        )
        self.prep({"hdmiActive": False}, until=powersave)
        self.put({"mode": "video"})
        held, st = self.wait_for(lambda s: mode_of(s) == "video")
        self.v.check("SB31", held, "{mode: video} in powersave wakes and syncs", "mode %s" % mode_of(st))
        st = self.prep({"hdmiActive": False}, until=powersave)
        last = dig(st, "execution.lastSyncMode")
        want = cycle(SYNC_CYCLE, last, "next")
        self.put({"cycleSyncMode": "next"})
        held, st = self.wait_for(lambda s: mode_of(s) in SYNC_MODES)
        self.v.check(
            "SB38",
            mode_of(st) == want,
            "cycleSyncMode next in powersave wakes and syncs in %s (after %s)" % (want, last),
            "mode %s" % mode_of(st),
        )
        st = self.prep({"hdmiActive": False}, until=powersave)
        if s2:
            want = dig(st, "hdmi.%s.lastSyncMode" % s2)
            self.put({"hdmiActive": True, "hdmiSource": s2, "syncActive": True})
            held, st = self.wait_for(lambda s: mode_of(s) in SYNC_MODES and dig(s, "execution.hdmiSource") == s2)
            self.v.check(
                "SB55",
                held and mode_of(st) == want,
                "{hdmiActive: true, hdmiSource: %s, syncActive: true} in powersave wakes, selects %s and syncs"
                " in its %s" % (s2, s2, want),
                "mode %s on %s" % (mode_of(st), dig(st, "execution.hdmiSource")),
            )
            self.prep({"mode": "passthrough"})
            self.prep({"hdmiSource": s0})
        # Never left asleep, nor awake on s0 after a wake elsewhere (#602, AF18): the box sleeps and wakes on
        # s0 while awake on it, so the checks after this one find it as a box at rest would be.
        self.seat(s0)

    @check("standalone", "SB97")
    def c_standalone(self):
        if dig(self.snapshot, "hue.operatingMode") != "standalone":
            self.v.skip("SB97", NOT_PROBED["SB97"])
            return
        hue = copy.deepcopy(self.read().get("hue"))
        self.refuse("SB97", {"hueTarget": self.area0 or "groups/1"}, 400, 16)
        self.v.check("SB97", similar(self.read().get("hue"), hue), "hue is untouched", "hue changed")

    @check("registrations", "SB85", "SB86", "SB88")
    def c_registrations(self):
        own = self.reg["id"]
        a = dig(self.read(), "registrations.%s.lastUsed" % own)
        self.client.sleep(max(2.0, self.steady_s * 2) if self.steady_s else 0)
        b = dig(self.read(), "registrations.%s.lastUsed" % own)
        if a is None or b is None:
            self.v.contra("SB88", "the registration lists no lastUsed")
        elif a != b:
            self.v.confirm("SB88", "lastUsed moved between two reads %s s apart" % (2 if self.steady_s else 0))
        else:
            since = "and since the first read %.0f s earlier" % (self.client.clock() - self.lastused0_at)
            moved = self.lastused0 != b
            self.v.contra(
                "SB88",
                "lastUsed did not move between two reads 2 s apart%s %s"
                % ("" if not moved else ", but did", since if moved else "(nor %s)" % since),
            )
        if not self.second:
            self.v.skip("SB86", HANDS["SB86"])
            return
        sid = self.second["id"]
        self.refuse("SB86", None, 401, 2, path="/registrations/%s" % sid, method="DELETE")
        self.v.check(
            "SB86",
            sid in (self.read().get("registrations") or {}),
            "another registration's token removes nothing",
            "registration %s is gone" % sid,
        )
        answer = self.req("DELETE", "/registrations/%s" % sid, token=self.second["token"])
        self.v.check(
            "SB86", answer.status == 200 and answer.body == {}, "DELETE with its own token → 200 {}", self.show(answer)
        )
        if answer.status == 200:
            self.refuse("SB86", None, 401, 2, path="/registrations", token=self.second["token"], method="GET")
            entry = self.store.box(self.box_id) or {}
            entry.pop("second", None)
            self.store.put(self.box_id, entry)

    # -- the whole run -----------------------------------------------------------------------------

    def begin(self):
        """The snapshot: GET /api/v1 with the token, learnt by the redactor and saved."""
        st = self.read()
        if st is None:
            raise ProbeError("GET /api/v1 with the probe's token was refused: run `forget`, then `register` again")
        self.snapshot = copy.deepcopy(st)
        self.redactor.learn(st, address=self.address or self.client.host, box_id=self.box_id)
        self.known_ids |= {str(k) for k in st.get("registrations") or {}}
        self.sample("start", st)
        if self.wired_input and self.wired_input not in self.inputs:
            raise ProbeError("no input %s on this box (it has %s)" % (self.wired_input, ", ".join(self.inputs)))
        return st

    def run_checks(self, only=None):
        only = set(only or ())
        for name, title, rules, fn in CHECKS:
            if only and not only & set(rules):
                continue
            if self.client.clock() - self.started > self.budget_s:
                for rule in rules:
                    self.v.skip(rule, "the run's time budget (%.0f s) ran out before %s" % (self.budget_s, title))
                continue
            before = {r: len(self.v.items.get(r, ())) for r in rules}
            try:
                fn(self)
            except Precondition as error:
                for rule in rules:
                    if len(self.v.items.get(rule, ())) == before[rule]:
                        self.v.skip(rule, "%s: %s" % (title, error))
            except ProbeError:
                raise
            finally:
                if name not in ("c_state", "c_paths", "c_auth", "c_methods"):
                    self.restore_settings()
            counts = {}
            for rule in rules:
                for entry in self.v.items.get(rule, ())[before[rule] :]:
                    counts[entry["verdict"]] = counts.get(entry["verdict"], 0) + 1
            self._log(
                "%s (%s): %s"
                % (title, " ".join(rules), ", ".join("%d %s" % (n, k) for k, n in sorted(counts.items())) or "nothing")
            )

    def finish_invariants(self):
        texts = {
            "SB3": "syncActive is true exactly in a sync mode",
            "SB4": "hdmiActive is false exactly in powersave",
            "SB8": "no answer carried a token",
            "SB10": "every answer was JSON; each refusal had code, message and its code's status",
            "SB11": "every accepted PUT and DELETE answered {}",
            "SB90": "connectionState was one of the eight",
            "SB113": "uniqueId and deviceType never changed",
        }
        for rule, (good, bad, sample) in self.inv.items():
            if good + bad == 0:
                continue
            if bad:
                self.v.contra(rule, "%s: not in %d of %d, e.g. %s" % (texts[rule], bad, good + bad, sample))
            else:
                self.v.confirm(rule, "%s (%d answers or reads)" % (texts[rule], good))

    def save_fixtures(self, extra=None):
        out = os.path.join(self.out_dir, "fixtures")
        r = self.redactor
        files = {"device_unkeyed.json": getattr(self, "unkeyed_device", None), "errors.json": self.errors or None}
        for name, state in self.samples.items():
            files["state_%s.json" % name] = state
        if self.snapshot:
            files["registrations.json"] = self.snapshot.get("registrations")
            files["device.json"] = self.snapshot.get("device")
        files.update(extra or {})
        for name, data in files.items():
            if data is not None:
                _write_json(os.path.join(out, name), r.json(data))
        return out

    def prompt(self, step, phase, text):
        self._log(">>> %s" % text)
        if self.on_prompt:
            self.on_prompt(step, phase)


# -- hands-on steps ----------------------------------------------------------------------------------

HANDS_STEPS = {
    1: (
        "Hold the box's button about 3 s (LED blinks green), and again when the probe asks, about 10 s later",
        "register --twice",
        ("SB82", "SB85", "SB84", "SB86"),
    ),
    2: (
        "Turn the source on input K off with its own remote, then on again when the probe asks",
        "hands --step 2",
        ("SB63", "SB70", "SB72", "SB73", "SB74", "SB78"),
    ),
    3: (
        "Pull the HDMI cable of the source on input K out of the box, then push it back when the probe asks",
        "hands --step 3",
        ("SB71", "SB72"),
    ),
    4: (
        "Pull the Hue Bridge's network cable (power stays on) while the box syncs, plug it back when the probe asks",
        "hands --step 4",
        ("SB56", "SB91", "SB93"),
    ),
    5: ("Restart the box from the Hue Sync app", "hands --step 5", ("SB120",)),
    6: (
        "The resync probe: phase no-hands needs nobody; in visit 1 and visit 2 the source syncs and the owner "
        "triggers each HDMI change in turn (screensaver, format, frame rate, receiver, source asleep, app stop)",
        "hands --step 6 [--phase no-hands|visit1|visit2|all]",
        RESYNC_RULES,
    ),
}


def _linked_input(run, st, given=None, want="linked"):
    if given:
        if given not in run.inputs:
            raise ProbeError("no %s on this box (it has %s)" % (given, ", ".join(run.inputs)))
        return given
    statuses = {k: dig(st, "hdmi.%s.status" % k) for k in run.inputs}
    order = [run.source0] + [k for k in run.inputs if k != run.source0]
    for k in order:
        if statuses.get(k) == want:
            return k
    raise ProbeError("no input reads %s: switch a source on (its picture on the TV) or name one with --input" % want)


def hands_source(run, given=None):
    """Step 2: a source's CEC Active Source and its link going and coming."""
    st = run.ensure("passthrough")
    k = _linked_input(run, st, given)
    other = run.other_input(k)
    behavior = st.get("behavior") or {}
    flags = {
        f: v
        for f, v in (("cecInputSwitch", 1), ("linkAutoSync", 1), ("hpdInputPortSwitch", 0))
        if f in (behavior.get(k) or {})
    }
    body = {k: flags}
    if "hpdInputSwitch" in behavior:
        body["hpdInputSwitch"] = 0
    run.prep(body, "/behavior")
    run.prep({"hdmiSource": k})
    last = dig(run.state, "hdmi.%s.lastSyncMode" % k)
    synced = True
    try:
        run.ensure(last if last in SYNC_MODES else "video", k)
    except Precondition as error:
        synced = False
        run.v.skip("SB74", "the box would not sync on %s: %s" % (k, error))
    run.prompt(2, "off", "Turn the source on %s OFF with its own remote now (standby)." % k)
    held, st = run.wait_for(lambda s: dig(s, "hdmi.%s.status" % k) != "linked", timeout=run.hands_wait_s)
    if not held:
        for rule in ("SB74", "SB78"):
            run.v.skip(rule, "%s still read linked after %.0f s" % (k, run.hands_wait_s))
    else:
        run.v.confirm("SB72", "%s went from linked to %s as its source went off" % (k, dig(st, "hdmi.%s.status" % k)))
        if synced:
            held, st = run.wait_for(lambda s: mode_of(s) == "passthrough", timeout=10.0)
            run.v.check(
                "SB74", held, "the sync on %s ended when it stopped reading linked" % k, "mode %s" % mode_of(st)
            )
        run._sample78()
    if other:
        run.prep({"hdmiActive": False, "hdmiSource": other}, until=lambda s: mode_of(s) == "powersave")
        where = "in powersave on %s" % other
    else:
        run.prep({"hdmiActive": False}, until=lambda s: mode_of(s) == "powersave")
        where = "in powersave"
    run.prompt(2, "on", "Now turn the source on %s ON again with its remote (the box waits %s)." % (k, where))
    held, st = run.wait_for(
        lambda s: dig(s, "execution.hdmiSource") == k and mode_of(s) != "powersave", timeout=run.hands_wait_s
    )
    if held:
        run.v.confirm(
            "SB70", "CEC Active Source from %s: the box %s selected it and woke (%s)" % (k, where, mode_of(st))
        )
        run.v.confirm("SB63", "the switch followed cecInputSwitch 1 written just before the event")
        held, st = run.wait_for(
            lambda s: mode_of(s) in SYNC_MODES and dig(s, "hdmi.%s.status" % k) == "linked", timeout=20.0
        )
        run.v.check(
            "SB73",
            held,
            "with linkAutoSync 1 the box synced once %s and the output linked" % k,
            "mode %s, %s %s, output %s"
            % (mode_of(st), k, dig(st, "hdmi.%s.status" % k), dig(st, "hdmi.output.status")),
        )
        held, st = run.wait_for(lambda s: dig(s, "hdmi.%s.status" % k) == "linked", timeout=10.0)
        if held:
            run.v.confirm("SB72", "%s reads linked again once awake" % k)
            run._sample78()
    else:
        why = "no switch to %s within %.0f s (box %s on %s, %s reads %s): does the source send CEC Active Source?" % (
            k,
            run.hands_wait_s,
            mode_of(st),
            dig(st, "execution.hdmiSource"),
            k,
            dig(st, "hdmi.%s.status" % k),
        )
        for rule in ("SB70", "SB63", "SB73"):
            run.v.skip(rule, why)


def hands_hotplug(run, given=None):
    """Step 3: a source's cable out and in (hot plug)."""
    st = run.ensure("passthrough")
    try:
        k = _linked_input(run, st, given)
    except ProbeError:
        k = _linked_input(run, st, given, want="plugged")
    other = run.other_input(k)
    behavior = st.get("behavior") or {}
    flags = {
        f: v
        for f, v in (("cecInputSwitch", 0), ("linkAutoSync", 0), ("hpdInputPortSwitch", 1))
        if f in (behavior.get(k) or {})
    }
    body = {k: flags}
    if "hpdInputPortSwitch" not in flags:
        if "hpdInputSwitch" not in behavior:
            raise ProbeError("this box has no hot-plug switching (hpdInputSwitch, hpdInputPortSwitch)")
        body["hpdInputSwitch"] = 1
    run.prep(body, "/behavior")
    if other is None:
        raise ProbeError("a one-input box cannot show a switch to the plugged input")
    run.prep({"hdmiActive": False, "hdmiSource": other}, until=lambda s: mode_of(s) == "powersave")
    run.prompt(3, "out", "Pull the HDMI cable of the source on %s OUT of the box now." % k)
    held, st = run.wait_for(lambda s: dig(s, "hdmi.%s.status" % k) == "unplugged", timeout=run.hands_wait_s)
    if not held:
        run.v.skip("SB71", "%s never read unplugged within %.0f s" % (k, run.hands_wait_s))
        return
    run.v.confirm("SB72", "%s reads unplugged with its cable out" % k)
    run.prompt(3, "in", "Push the cable back IN to %s now (the box waits in powersave on %s)." % (k, other))
    held, st = run.wait_for(lambda s: dig(s, "hdmi.%s.status" % k) in ("plugged", "linked"), timeout=run.hands_wait_s)
    if not held:
        run.v.skip("SB71", "%s did not read plugged within %.0f s" % (k, run.hands_wait_s))
        return
    run.v.confirm("SB71", "%s reads %s once plugged in" % (k, dig(st, "hdmi.%s.status" % k)))
    held, st = run.wait_for(lambda s: dig(s, "execution.hdmiSource") == k and mode_of(s) != "powersave", timeout=20.0)
    run.v.check(
        "SB71",
        held,
        "with hot-plug switching on, the box selected %s and woke" % k,
        "mode %s on %s" % (mode_of(st), dig(st, "execution.hdmiSource")),
    )


def hands_bridge(run, given=None):
    """Step 4: the bridge link lost while syncing, then back."""
    del given
    if not run.bridge_mode:
        raise ProbeError("this box runs without a bridge")
    run.ensure("video", run.source0)
    held, _ = run.wait_for(lambda s: dig(s, "hue.connectionState") == "streaming")
    if not held:
        raise ProbeError("the box does not stream to its area: nothing to lose")
    run.prompt(4, "pull", "Pull the Hue Bridge's NETWORK cable now (leave its power on).")
    held, st = run.wait_for(
        lambda s: dig(s, "hue.connectionState") not in ("streaming", "connected"), timeout=run.hands_wait_s
    )
    if not held:
        for rule in ("SB56", "SB91", "SB93"):
            run.v.skip(rule, "the link still read %s after %.0f s" % (dig(st, "hue.connectionState"), run.hands_wait_s))
        return
    state = dig(st, "hue.connectionState")
    held, st = run.wait_for(lambda s: mode_of(s) == "passthrough", timeout=10.0)
    groups = dig(st, "hue.groups") or {}
    inactive = all(not (g or {}).get("active") for g in groups.values()) or state == "busy"
    run.v.check(
        "SB93",
        held and inactive,
        "link %s while syncing: the sync ended (passthrough), every area inactive" % state,
        "mode %s, active areas %d" % (mode_of(st), sum(1 for g in groups.values() if (g or {}).get("active"))),
    )
    run.refuse("SB91", {"syncActive": True}, 400, 16)
    b = dig(run.read(), "execution.brightness", 100)
    nb = b + 10 if b <= 190 else b - 10
    run.refuse("SB56", {"brightness": nb, "syncActive": True}, 400, 16)
    got = dig(run.read(), "execution.brightness")
    run.v.check("SB56", got == b, "the refused PUT applied none of its fields", "brightness %s" % got)
    answer = run.put({"mode": "video", "syncActive": False})
    st = run.read()
    run.v.check(
        "SB56",
        answer.status == 200 and mode_of(st) == "passthrough",
        "{mode: video, syncActive: false} is judged on its result (passthrough) and taken",
        "%s, mode %s" % (run.show(answer), mode_of(st)),
    )
    run.prompt(4, "plug", "Plug the bridge's network cable back IN now.")
    held, st = run.wait_for(
        lambda s: dig(s, "hue.connectionState") in ("connected", "streaming"), timeout=run.hands_wait_s
    )
    if not held:
        run.v.skip("SB91", "the link did not come back within %.0f s" % run.hands_wait_s)
        return
    groups = dig(st, "hue.groups") or {}
    run.v.check(
        "SB93",
        mode_of(st) == "passthrough" and not any((g or {}).get("active") for g in groups.values()),
        "link connected again: the box stays in passthrough, no area active",
        "mode %s" % mode_of(st),
    )
    run.put({"syncActive": True})
    held, st = run.wait_for(lambda s: mode_of(s) in SYNC_MODES and dig(s, "hue.connectionState") == "streaming")
    run.v.check("SB91", held, "once connected again {syncActive: true} syncs and streams", "mode %s" % mode_of(st))


def await_restart(run, step, text, limit_s=300.0):
    """The owner's restart of the box: the prompt, then how long nothing answers. ("back", silence in s),
    ("kept", s) when the box kept answering for the hands' wait, or ("gone", s) when it did not answer again
    within `limit_s`."""
    clock = run.client.clock
    run.prompt(step, "restart", text)
    start, down = clock(), None
    while clock() - start < run.hands_wait_s:
        answer = run.client.request("GET", "/device")
        if answer.status is None:
            down = clock()
            break
        run.client.sleep(run.poll_s)
    if down is None:
        return "kept", run.hands_wait_s
    run.client.close()
    while clock() - down < limit_s:
        answer = run.client.request("GET", "/device")
        if answer.status == 200:
            return "back", clock() - down
        run.client.sleep(run.poll_s)
    return "gone", limit_s


def hands_restart(run, given=None):
    """Step 5: a restart from the Hue Sync app: how long nothing answers, and what is kept."""
    del given
    before = copy.deepcopy(run.read())
    how, silence = await_restart(run, 5, "Restart the box from the Hue Sync app now.")
    if how == "kept":
        run.v.skip("SB120", "the box kept answering for %.0f s" % silence)
        return
    if how == "gone":
        run.v.contra("SB120", "the box did not answer again within %.0f s" % silence)
        return
    lo, hi = run.restart_silence_s
    run.v.check(
        "SB120",
        lo <= silence <= hi,
        "nothing answered for %.0f s (the fakes: 30 s)" % silence,
        "measured %.1f s" % silence,
    )
    after = run.read()
    if after is None:
        run.v.contra("SB120", "the probe's token is refused after the restart")
        return
    diffs = restore_diff(before, after, rest_awake=False)
    regs = sorted(before.get("registrations") or {}) == sorted(after.get("registrations") or {})
    run.v.check(
        "SB120",
        not diffs and regs,
        "after the restart the state, registrations and token are as before",
        "; ".join("%s %s → %s" % d for d in diffs[:6]) + ("" if regs else "; registrations changed"),
    )


# -- hands-on step 6: the resync probe (#586, docs/syncbox-resync-design.md section 13) ------------------
#
# Part 1: reading a record (pure). A row is one GET /api/v1 of the record; marks (every trigger, every write
# of the probe) are on the same clock; episodes are the flaps found in the rows; the replay asks what the
# driver's own cadence would have seen of each.

SPECS_RE = re.compile(r"^\s*(\d+)\s*x\s*(\d+)\s*@\s*(\d+(?:\.\d+)?)\s*(?:-\s*(\S.*?))?\s*$")
LOST_CONNECTIONS = ("disconnected", "connecting")  # rung 4's bridge states (3.2)


def specs_of(text):
    """A contentSpecs text as (width, height, whole hertz, SDR/HDR/Dolby Vision), "none" for no signal ("" or
    0 x 0 @ 0), None when the box does not report it or the text cannot be read."""
    if not isinstance(text, str):
        return None
    if not text.strip():
        return "none"
    match = SPECS_RE.match(text)
    if not match:
        return None
    width, height, rate = int(match.group(1)), int(match.group(2)), float(match.group(3))
    if not width or not height or not rate:
        return "none"
    hertz = int(round(rate / 1000.0)) if rate >= 1000 else int(round(rate))
    kind = (match.group(4) or "").strip().lower().replace(" ", "")
    if "dolby" in kind or kind in ("dv", "dovi"):
        kind = "dv"
    elif "sdr" in kind or not kind:
        kind = "sdr"
    elif any(word in kind for word in ("hdr", "hlg", "pq")):
        kind = "hdr"
    return (width, height, hertz, kind)


def median(values):
    ordered = sorted(values)
    n = len(ordered)
    if not n:
        return None
    return ordered[n // 2] if n % 2 else (ordered[n // 2 - 1] + ordered[n // 2]) / 2.0


def stats_ms(values):
    ordered = sorted(v for v in values if v is not None)
    if not ordered:
        return None
    p95 = ordered[min(len(ordered) - 1, int(math.ceil(0.95 * len(ordered))) - 1)]
    return {
        "n": len(ordered), "min": round(ordered[0], 1), "median": round(median(ordered), 1),
        "p95": round(p95, 1), "max": round(ordered[-1], 1),
    }  # fmt: skip


def wiring_of(state):
    """The wiring the guard judges the link by (3.5): the output counts unless soloMode (a second output)."""
    return "second_output" if dig(state, "behavior.soloMode") == 1 else "in_line"


def link_ok(row, wiring):
    """The selected input reads linked, and the output where it counts (3.2 rung 4, gate 3)."""
    return row.get("in") == "linked" and (wiring == "second_output" or row.get("out") in (None, "linked"))


def specs_ok(row):
    return specs_of(row.get("specs")) != "none"


def disturbed(row, wiring):
    """Not the box of a sync that runs: not syncing, a link lost, no signal, or the bridge link lost."""
    return not (
        row.get("sync") is True and link_ok(row, wiring) and specs_ok(row) and row.get("conn") not in LOST_CONNECTIONS
    )


def starts_sync(mark):
    """A write mark that asks for sync."""
    body = mark.get("body") or {}
    return (
        mark.get("kind") == "write"
        and mark.get("method") == "PUT"
        and mark.get("path") == "/execution"
        and (body.get("syncActive") is True or body.get("mode") in SYNC_MODES)
    )


def numbers_of(row):
    """The numeric settings of a row: what must be the same before and after a flap (K15)."""
    return {"brightness": row.get("bright"), "modes": row.get("modes")}


def _episode(rows, before, end, starts, wiring):
    first = rows[0]
    everything = rows + ([end] if end else [])
    ep = {
        "start": first["t"],
        "end": end["t"] if end else None,
        "open": end is None,
        "modes": sorted({r.get("mode") for r in rows if r.get("mode")}),
        "modes_down": sorted({r.get("mode") for r in rows if r.get("in") != "linked" and r.get("mode")}),
        "powersave": any(r.get("mode") == "powersave" for r in rows),
        "hdmi_active_false": any(r.get("active") is False for r in rows if r.get("in") != "linked"),
        "input_lost": any(r.get("in") != "linked" for r in rows),
        "output_lost": any(r.get("out") not in (None, "linked") for r in rows),
        "conn_lost": any(r.get("conn") in LOST_CONNECTIONS for r in rows),
        "sync_ended": any(r.get("sync") is not True for r in rows),
        "down_status": sorted({r.get("in") for r in rows if r.get("in") != "linked"}),
        "last_kept": all(r.get("last") == before.get("last") for r in rows if r.get("last")),
        "specs_before": before.get("specs"),
        "specs_during": sorted({r.get("specs") for r in rows if r.get("specs") is not None}),
        "specs_down": sorted({r.get("specs") for r in rows if r.get("in") != "linked" and r.get("specs") is not None}),
        "before": before,
        "stream_stopped": any(
            r.get("conn") not in (None, "streaming", "busy") or (r.get("area") or {}).get("active") is False
            for r in rows
        ),
    }  # fmt: skip
    ep["link_lost"] = ep["input_lost"] or (wiring != "second_output" and ep["output_lost"])
    back = next((r for r in everything if link_ok(r, wiring) and specs_ok(r)), None)
    ep["link_back"] = back["t"] if back else None
    ep["specs_after"] = (back or everything[-1]).get("specs")
    a, b = specs_of(before.get("specs")), specs_of(ep["specs_after"]) if back else None
    ep["specs_changed"] = a not in (None, "none") and b not in (None, "none") and a != b
    ep["evidence"] = (
        "+".join(w for w, on in (("link", ep["link_lost"] or ep["conn_lost"]), ("specs", ep["specs_changed"])) if on)
        or None
    )
    ep["duration_s"] = round(end["t"] - first["t"], 3) if end else None
    ep["healed_by"], ep["probe_start"] = None, None
    if end:
        until = end["t"] + (end.get("rt") or 0) / 1000.0
        mine = [m["t"] for m in starts if first["t"] - 1e-9 <= m["t"] <= until]
        ep["healed_by"] = "probe" if mine else "box"
        ep["probe_start"] = mine[0] if mine else None
        if not mine and ep["link_back"] is not None:
            ep["heal_after_link_s"] = round(max(0.0, end["t"] - ep["link_back"]), 3)
    ep["numbers_before"] = numbers_of(before)
    if end:
        ep["numbers_after"] = numbers_of(end)
        ep["numbers_kept"] = ep["numbers_before"] == ep["numbers_after"]
    return ep


def episodes(rows, marks, wiring):
    """The flaps of a record, in order: each run of disturbed rows after a row of a running sync, with what
    the rows show of it (links, specs, modes, who ended it)."""
    starts = [m for m in marks if starts_sync(m)]
    out, cur, base = [], None, None
    for row in rows:
        if not row.get("ok"):
            continue
        if cur is None:
            if not disturbed(row, wiring):
                base = row
            elif base is not None:
                cur = [row]
            continue
        if disturbed(row, wiring):
            cur.append(row)
        else:
            out.append(_episode(cur, base, row, starts, wiring))
            base, cur = row, None
    if cur is not None:
        out.append(_episode(cur, base, None, starts, wiring))
    return out


def windows_of(marks):
    """[{trigger, start, end}] from the trigger marks."""
    out, opened = [], {}
    for mark in marks:
        if mark.get("kind") != "trigger":
            continue
        if mark.get("edge") == "start":
            opened[mark["trigger"]] = mark["t"]
        elif mark["trigger"] in opened:
            out.append({"trigger": mark["trigger"], "start": opened.pop(mark["trigger"]), "end": mark["t"]})
    for trigger, start in opened.items():
        out.append({"trigger": trigger, "start": start, "end": None})
    return out


def rung_of(row, before, wiring):
    """The evidence of 3.2's ladder on one read of a stopped sync: 4 (a link or the bridge lost), 5 (the
    specs differ from the last read taken while syncing), or None."""
    if not link_ok(row, wiring) or row.get("conn") in LOST_CONNECTIONS:
        return 4
    now, was = specs_of(row.get("specs")), specs_of(before.get("specs"))
    if now is not None and was is not None and now != was:
        return 5
    return None


def _view_at(rows, times, t, ep):
    """The row the box showed at `t`; for a flap the probe's own start cut short, a box that stayed off."""
    i = bisect.bisect_right(times, t) - 1
    if i < 0:
        return None
    row = rows[i]
    if ep.get("healed_by") == "probe" and ep["end"] is not None and t >= ep["end"]:
        row = dict(row, sync=False, mode="passthrough")
    return row


def replay_episode(ep, rows, times, cadence_s, offset_s, wiring, hold_s, horizon_s):
    """What a guard reading every `cadence_s`, its reads falling at `offset_s` past the record's zero, would
    make of this flap: "evidence" (rung 4 or 5 on the first stop read or on the one fast read after it),
    "unexplained" (neither), "power" (rung 0: the box read powersave) or "healed" (the box was back before
    a read could see a stop: nothing to resume)."""
    start = ep["start"]
    if ep["end"] is None:
        stop = times[-1] + 1e-6
    elif ep.get("healed_by") == "probe":
        stop = max(ep["end"], start + horizon_s)
    else:
        stop = ep["end"]
    n = max(0, int(math.ceil((start - offset_s) / cadence_s - 1e-9)))
    first = offset_s + n * cadence_s
    if first >= stop:
        return "healed"
    for t in (first, first + hold_s):
        if t >= stop:
            return "healed"
        row = _view_at(rows, times, t, ep)
        if row is None:
            return "healed"
        if row.get("mode") == "powersave":
            return "power"
        if rung_of(row, ep["before"], wiring):
            return "evidence"
    return "unexplained"


def replay(eps, rows, wiring, step_s, cfg):
    """Per cadence: every phase offset the record's step allows, and what each makes of every flap."""
    rows = [r for r in rows if r.get("ok")]
    times = [r["t"] for r in rows]
    out = {}
    if not rows:
        return out
    for cadence in cfg["cadences_s"]:
        offsets = max(1, int(round(cadence / step_s)))
        per = []
        for j in range(offsets):
            counts = {"evidence": 0, "unexplained": 0, "healed": 0, "power": 0}
            for ep in eps:
                counts[
                    replay_episode(ep, rows, times, cadence, j * step_s, wiring, cfg["hold_s"], cfg["horizon_s"])
                ] += 1
            per.append(counts)
        out["%g" % cadence] = {
            "offsets": offsets,
            **{k: [min(c[k] for c in per), max(c[k] for c in per)] for k in counts},
        }  # fmt: skip
    return out


def reliable(n, replays):
    """13.4: evidence is reliable when every flap of a trigger shows rung 4 or 5 evidence at every replay
    offset, at both cadences, with n of at least 2 (a flap the box healed first needs no resume and does not
    count against). None when n is too small to say."""
    if n < 2:
        return None
    for cadence in replays.values():
        if cadence["unexplained"][1] or cadence["power"][1]:
            return False
    return True


def lastused_report(rows, ep, step_s, cfg):
    """Rung 6: the other registrations whose lastUsed moved at the stop and had been quiet before it."""
    moves, prev, apps = {}, {}, {}
    for row in rows:
        if not row.get("ok"):
            continue
        for rid, item in (row.get("others") or {}).items():
            apps[rid] = item.get("appName")
            if rid in prev and prev[rid] != item.get("used"):
                moves.setdefault(rid, []).append(row["t"])
            prev[rid] = item.get("used")
    lo, hi = ep["start"] - 2 * step_s - 1.0, ep["start"] + 1.0
    traced = []
    for rid, times in sorted(moves.items()):
        inside = [t for t in times if lo <= t <= hi]
        before = [t for t in times if lo - cfg["quiet_s"] <= t < lo]
        if inside and not before:
            traced.append({"appName": apps.get(rid), "moves": len(times)})
    return {
        "moved": sorted(apps.get(rid) or "?" for rid, ts in moves.items() if any(lo <= t <= hi for t in ts)),
        "traced": traced,
    }


def own_used(rows):
    """Q6, SB88: how the probe's own lastUsed ticks, from the record."""
    values = [r["own"] for r in rows if r.get("ok") and r.get("own") is not None]
    out = {"reads": len(values), "ticks": sum(1 for a, b in zip(values, values[1:], strict=False) if a != b)}
    out["ticks_per_read"] = round(out["ticks"] / max(1, len(values) - 1), 3)
    numbers, scale, kind = [], 1.0, "other"
    if values and all(isinstance(v, (int, float)) and not isinstance(v, bool) for v in values):
        kind, numbers = "number", [float(v) for v in values]
        scale = 1000.0 if numbers[-1] >= 1e11 else 1.0
        out["unit"] = "ms" if scale == 1000.0 else ("s" if numbers[-1] >= 1e9 else "unknown (raw)")
    elif values and all(isinstance(v, str) for v in values):
        try:
            numbers = [datetime.datetime.fromisoformat(v.replace("Z", "+00:00")).timestamp() for v in values]
            kind, out["unit"] = "iso", "s"
        except ValueError:
            kind = "other"
    out["kind"] = kind
    steps = [b - a for a, b in zip(numbers, numbers[1:], strict=False) if b - a > 0]
    if steps:
        out["min_step"] = round(min(steps), 6)
        seconds = min(steps) / scale if out.get("unit") != "unknown (raw)" else None
        out["finer_than_1s"] = None if seconds is None else seconds < 1.0
    else:
        out["finer_than_1s"] = None
    return out


def classify_no_link_start(answer, samples):
    """Q4, SB125: what a start with no link on the selected input did: "refused16", "refused" (another
    code), "ignored" (syncActive never true), "reverts" (true, then false again) or "syncs" (stays true).
    `samples` are the syncActive reads after the PUT, in order."""
    if answer.status != 200:
        return "refused16" if answer.code == 16 else "refused"
    seen = [bool(s) for s in samples]
    if not any(seen):
        return "ignored"
    return "reverts" if seen[-1] is False else "syncs"


# Part 2: the record and the visit's engine.


def _recorder_module():
    """tools/fakebox/recorder.py: as a sibling module of the package, or by its path when this file runs as
    a script (python3 -I does not put the script's folder on sys.path)."""
    if __package__:
        from . import recorder

        return recorder
    path = os.path.join(os.path.dirname(os.path.abspath(__file__)), "recorder.py")
    spec = importlib.util.spec_from_file_location("fakebox_recorder", path)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


class BoxRecord:
    """The record of a phase: one GET /api/v1 every `record_ms` (every `backoff_ms` for good once an answer
    took more than `slow_ms`), each row with its service time, and the marks of the triggers and of every
    write the probe makes, all on one clock (docs/syncbox-resync-design.md 13.0)."""

    def __init__(self, run, t0, wiring):
        self.run, self.cfg, self.wiring = run, run.resync, wiring
        self.clock = run.client.clock
        self.t0 = t0
        self.rows, self.marks = [], []
        self.step_s = self.cfg["record_ms"] / 1000.0
        self.backed_off = False
        self.next_read = self.clock()
        self._prev, self._moved = {}, {}
        self._regs = set()
        run.client.observers.append(self._watch)

    def close(self):
        with contextlib.suppress(ValueError):
            self.run.client.observers.remove(self._watch)

    def mark(self, kind, **data):
        self.marks.append(dict({"t": round(self.clock() - self.t0, 3), "kind": kind}, **data))

    def _watch(self, method, path, body, answer):
        if method in ("PUT", "POST", "DELETE"):
            self.mark("write", method=method, path=path, body=body, status=answer.status, code=answer.code)

    def read(self):
        """One row, and when the next one is due."""
        start = self.clock()
        state = self.run.read()
        rt = (self.clock() - start) * 1000.0
        row = self._row(state, start - self.t0, rt)
        self.rows.append(row)
        if rt > self.cfg["slow_ms"] and not self.backed_off:
            self.backed_off = True
            self.step_s = self.cfg["backoff_ms"] / 1000.0
            self.mark(
                "note", text="an answer took %.0f ms: the record backs off to %d ms" % (rt, self.cfg["backoff_ms"])
            )
        self.next_read = start + self.step_s
        return row

    def _row(self, st, t, rt):
        if st is None:
            return {"t": round(t, 3), "rt": round(rt, 1), "ok": False}
        run = self.run
        e, hdmi = st.get("execution") or {}, st.get("hdmi") or {}
        source, mode = e.get("hdmiSource"), e.get("mode")
        ports = {p: (hdmi.get(p) or {}).get("status") for p in inputs_of(st) + ["output"]}
        target = e.get("hueTarget") or dig(st, "hue.groupId")
        group = dig(st, "hue.groups.%s" % target) if target else None
        regs = st.get("registrations") or {}
        if set(regs) - self._regs:
            self._regs |= set(regs)
            run.redactor.learn(st, address=run.address or run.client.host, box_id=run.box_id)
        others = {
            str(rid): {"appName": reg.get("appName"), "used": reg.get("lastUsed")}
            for rid, reg in regs.items()
            if str(rid) not in run.own_ids and isinstance(reg, dict)
        }
        for rid, item in others.items():
            if rid in self._prev and self._prev[rid] != item["used"]:
                self._moved[rid] = t
            self._prev[rid] = item["used"]
        return {
            "t": round(t, 3), "rt": round(rt, 1), "ok": True, "mode": mode,
            "sync": bool(e["syncActive"]) if "syncActive" in e else mode in SYNC_MODES,
            "active": e.get("hdmiActive"), "source": source, "last": e.get("lastSyncMode"),
            "bright": e.get("brightness"),
            "modes": {m: dict(e[m]) for m in SYNC_MODES if isinstance(e.get(m), dict)},
            "in": ports.get(source), "out": ports.get("output"), "ports": ports,
            "specs": hdmi.get("contentSpecs"), "vs": hdmi.get("videoSyncSupported"),
            "as": hdmi.get("audioSyncSupported"),
            "conn": dig(st, "hue.connectionState"),
            "area": {"active": group.get("active"), "owner": group.get("owner")} if isinstance(group, dict) else None,
            "own": (regs.get(run.reg["id"]) or {}).get("lastUsed"), "others": others,
            "shared": any(t - self._moved.get(rid, -1e9) <= self.cfg["poller_window_s"] for rid in others),
        }  # fmt: skip


class Live:
    """The probe's own view of the flap in progress, from the rows as they come (the rule of episodes())."""

    def __init__(self, wiring):
        self.wiring, self.base, self.cur = wiring, None, None

    def feed(self, row):
        """The events this row brings: "start", "linked" (the link reads linked again after it was lost),
        "end" (the box syncs and every link holds)."""
        events = []
        if not row.get("ok"):
            return events
        bad = disturbed(row, self.wiring)
        if self.cur is None:
            if not bad:
                self.base = row
                return events
            if self.base is None:
                return events
            self.cur = {"start": row["t"], "lost_at": None, "linked": False}
            events.append("start")
        if not link_ok(row, self.wiring):
            if self.cur["lost_at"] is None:
                self.cur["lost_at"] = row["t"]
            self.cur["linked"] = False
        elif self.cur["lost_at"] is not None and not self.cur["linked"] and specs_ok(row):
            self.cur["linked"] = True
            events.append("linked")
        if not bad:
            events.append("end")
            self.base, self.cur = row, None
        return events


class ResyncVisit:
    """The engine of a visit (or of a part of one): one loop that records, prints the owner's prompts when
    they are due and acts on what the record shows: the restart trial (13.2), the start that brings sync
    back after a refused or late trial and at the end of a trigger, and Q4's one extra start with the source
    asleep."""

    def __init__(self, run, rec, wiring, *, trials=True, q4_wanted=False, bridge=None):
        self.run, self.rec, self.cfg, self.wiring = run, rec, run.resync, wiring
        self.trials_on, self.q4_wanted, self.bridge = trials, q4_wanted, bridge
        self.clock = run.client.clock
        self.delays = tuple(self.cfg["trial_delays_s"])
        self.live = Live(wiring)
        self.last = None
        self.trigger = None
        self.prompts = []
        self.pending = None  # a trial waiting for its delay
        self.trial = None  # a trial sent and not yet resolved
        self.recover_at = None  # when a start brings sync back after a refused or late trial
        self.sent = 0  # trials sent: the rotation of the delays
        self.trials = []  # resolved (and void) ones
        self.q4 = None
        self.q4_result = None
        self.link_since = None  # when the link (or a sleeping box, whose link is hidden) was last seen to be up

    # -- the loop ---------------------------------------------------------------------------------

    def pump(self, until):
        """Read, and act on what is due, until the clock reaches `until`."""
        sleep = self.run.client.sleep
        while True:
            now = self.clock()
            if now >= until:
                return
            wake = min([until, self.rec.next_read] + [t for t in self._wakes() if t > now])
            if wake > now:
                sleep(wake - now)
                now = self.clock()
            self._due(now)
            if now >= self.rec.next_read - 1e-3:
                self._on_row(self.rec.read())

    def _wakes(self):
        times = [p[0] for p in self.prompts]
        if self.pending:
            times.append(self.pending["due"])
        if self.recover_at is not None:
            times.append(self.recover_at)
        if self.q4:
            times.append(self.q4["until"])
        cur = self.live.cur
        if self.q4_wanted and self._asleep_trigger() and cur and cur.get("lost_at") is not None:
            times.append(self.rec.t0 + cur["lost_at"] + self.cfg["q4_asleep_s"])
        return times

    def _link_known_ok(self, row):
        """The link reads linked, or the box sleeps: a sleeping box shows every port as plugged (SB72), so
        the link cannot be judged and a start is the only way to see it."""
        return link_ok(row, self.wiring) or row.get("mode") == "powersave"

    def _link_is_down(self):
        """A flap whose link has not read linked again: its trial is still to come."""
        cur = self.live.cur
        return bool(self.trials_on and cur and cur.get("lost_at") is not None and not cur["linked"])

    def _asleep_trigger(self):
        return bool(self.trigger and self.trigger.get("q4"))

    def _due(self, now):
        while self.prompts and self.prompts[0][0] <= now + 1e-3:
            _, trigger, i, text = self.prompts.pop(0)
            self.run.prompt(6, "trigger:%s:%d" % (trigger, i), text)
        if self.pending and now >= self.pending["due"]:
            self._send_trial()
        if self.recover_at is not None and now >= self.recover_at:
            self._recover()
        if self.q4:
            if now >= self.q4["until"]:
                self._finish_q4()
        elif self.q4_wanted and self._asleep_trigger():
            cur = self.live.cur
            asleep = cur and cur.get("lost_at") is not None and not cur["linked"]
            if asleep and self.last and self.last.get("in") != "linked":
                if now - (self.rec.t0 + cur["lost_at"]) >= self.cfg["q4_asleep_s"]:
                    self._start_q4()

    # -- what a row brings ---------------------------------------------------------------------------

    def _on_row(self, row):
        if not row.get("ok"):
            return
        self.last = row
        t_ans = row["t"] + (row.get("rt") or 0) / 1000.0
        if self._link_known_ok(row):
            if self.link_since is None:
                self.link_since = self.rec.t0 + t_ans
        else:
            self.link_since = None
        events = self.live.feed(row)
        trial_on = self.trials_on and self.trigger and self.trigger.get("trial")
        if "linked" in events and trial_on and self.pending is None and self.trial is None:
            delay = self.delays[self.sent % len(self.delays)]
            self.pending = {"delay_s": delay, "linked_t": round(t_ans, 3), "due": self.rec.t0 + t_ans + delay}
        if self.pending is not None:
            if "end" in events or row.get("sync") is True:
                self._void("the box started sync itself first")
            elif not link_ok(row, self.wiring):
                self._void("the link dropped again")
        if self.trial is not None:
            self._trial_row(row, t_ans)
        if self.q4 is not None:
            self.q4["samples"].append(row.get("sync"))

    def _area_view(self, t):
        row = self.last or {}
        view = {"conn": row.get("conn"), "area": row.get("area")}
        if self.bridge is not None:
            status, streamer = self.bridge.area_at(t)
            view["bridge"] = {"status": status, "streamer": streamer}
        return view

    def _void(self, why):
        pending, self.pending = self.pending, None
        self.trials.append(
            {"trigger": self.trigger["id"] if self.trigger else None, "delay_s": pending["delay_s"],
             "linked_t": pending["linked_t"], "void": why}
        )  # fmt: skip

    def _send_trial(self):
        pending, self.pending = self.pending, None
        sent_t = round(self.clock() - self.rec.t0, 3)
        answer = self.run.req("PUT", "/execution", {"syncActive": True})
        self.rec.mark("note", text="trial start, %.2f s after the link read linked" % pending["delay_s"])
        self.sent += 1
        self.trial = {
            "trigger": self.trigger["id"] if self.trigger else None, "delay_s": pending["delay_s"],
            "linked_t": pending["linked_t"], "sent_t": sent_t, "status": answer.status, "code": answer.code,
            "synced_s": None, "flip": False, "area_send": self._area_view(sent_t),
        }  # fmt: skip
        self.recover_at = self.rec.t0 + pending["linked_t"] + self.cfg["recover_s"]

    def _trial_row(self, row, t_ans):
        tr = self.trial
        if "area_after" not in tr and t_ans >= tr["sent_t"] + 1.0:
            tr["area_after"] = self._area_view(t_ans)
        if tr["synced_s"] is None:
            if row.get("sync") is True:
                tr["synced_s"], tr["synced_t"] = round(t_ans - tr["sent_t"], 3), t_ans
            elif not link_ok(row, self.wiring) and row["t"] > tr["sent_t"]:
                # a new flap came before the box showed sync: the start tells nothing about the delay
                self.trial = None
                self.recover_at = None
                self.sent -= 1  # it gave no answer: the next flap tries this delay again
                self.trials.append(
                    {"trigger": tr["trigger"], "delay_s": tr["delay_s"], "linked_t": tr["linked_t"],
                     "status": tr["status"], "code": tr["code"],
                     "void": "a new flap came before the box showed sync"}
                )  # fmt: skip
        elif row.get("sync") is not True:
            if link_ok(row, self.wiring) and row.get("conn") not in LOST_CONNECTIONS:
                tr["flip"] = True  # the box ended the sync again with every link steady
            else:
                tr["interrupted"] = True  # a new flap, not the box's answer to the start
            self._resolve_trial()
        elif t_ans - tr["synced_t"] >= self.cfg["flip_s"]:
            self._resolve_trial()

    def _resolve_trial(self):
        tr, self.trial = self.trial, None
        late = self.cfg["late_s"]
        tr["accepted"] = (
            tr["status"] == 200 and tr["synced_s"] is not None and tr["synced_s"] <= late and not tr["flip"]
        )
        tr["late"] = tr["status"] == 200 and (tr["synced_s"] is None or tr["synced_s"] > late)
        tr.pop("synced_t", None)
        tr.setdefault("area_after", self._area_view(tr["sent_t"] + 1.0))
        self.trials.append(tr)
        if tr["accepted"]:
            self.recover_at = None

    def _recover(self):
        """After a refused, late or flipped trial: a start, so that sync is back for the next trigger."""
        now = self.clock()
        if self.trial is not None:
            self._resolve_trial()
        if self.last and self.last.get("sync") is not True:
            if not self._link_known_ok(self.last):
                self.recover_at = now + 1.0  # no link yet: ask again in a second
                return
            self.run.req("PUT", "/execution", {"syncActive": True})
            self.rec.mark("note", text="start to bring sync back after the trial")
        self.recover_at = None

    def _start_q4(self):
        sent = self.clock()
        answer = self.run.req("PUT", "/execution", {"syncActive": True})
        self.rec.mark("note", text="Q4: a start with the source asleep")
        self.q4 = {
            "answer": answer, "sent_t": round(sent - self.rec.t0, 3), "samples": [],
            "until": sent + self.cfg["q4_watch_s"],
        }  # fmt: skip

    def _finish_q4(self):
        q4, self.q4 = self.q4, None
        self.q4_wanted = False
        answer = q4["answer"]
        self.q4_result = {
            "class": classify_no_link_start(answer, q4["samples"]), "status": answer.status, "code": answer.code,
            "reads": len(q4["samples"]), "source": "visit 1, the source asleep",
        }  # fmt: skip

    # -- a trigger -----------------------------------------------------------------------------------

    def run_trigger(self, trig):
        """The trigger's window, then whatever its trial and recovery still need, then sync back."""
        cfg = self.cfg
        if cfg["lead_s"] > 0:
            self.trigger = None
            self.run._log("next, in %.0f s: %s" % (cfg["lead_s"], trig["label"]))
            self.pump(self.clock() + cfg["lead_s"])
        start = self.clock()
        self.trigger = trig
        self.rec.mark("trigger", trigger=trig["id"], edge="start", window_s=round(trig["window_s"], 3))
        self.prompts = [(start + off, trig["id"], i, text) for i, (off, text) in enumerate(trig["prompts"])]
        self.pump(start + trig["window_s"])
        cap = self.clock() + cfg["recover_s"] + cfg["flip_s"] + cfg["late_s"]
        tick = max(self.rec.step_s, 0.05) * 4
        while self.clock() < cap and (
            self.pending or self.trial or self.q4 or self.recover_at is not None or self._link_is_down()
        ):
            self.pump(min(cap, self.clock() + tick))
        self.pending, self.recover_at = None, None
        if self.trial is not None:
            self._resolve_trial()
        if self.q4 is not None:
            self._finish_q4()
        self.rec.mark("trigger", trigger=trig["id"], edge="end")
        self.ensure_syncing()
        self.trigger = None

    def ensure_syncing(self):
        """Sync back for the next trigger. A start is sent once the link has read linked for `recover_s`: a
        box with linkAutoSync 1 starts by itself after a re-link (Q2), and an earlier start would hide it. A
        stop with the link steady (the app's) has nothing to wait for."""
        cfg = self.cfg
        deadline = self.clock() + cfg["ensure_s"] + cfg["recover_s"]
        sent_at = None
        while True:
            if self.last and self.last.get("sync") is True:
                return True
            now = self.clock()
            if now >= deadline:
                break
            cur = self.live.cur
            relinked = cur is not None and cur.get("lost_at") is not None
            waited = self.link_since is not None and now - self.link_since >= (cfg["recover_s"] if relinked else 0.0)
            if self.last and waited and (sent_at is None or now - sent_at >= cfg["late_s"]):
                sent_at = now
                self.run.req("PUT", "/execution", {"syncActive": True})
                self.rec.mark("note", text="start to bring sync back")
            self.pump(min(deadline, now + max(self.rec.step_s * 2, 0.05)))
        self.run._log("sync did not come back within %.0f s: the next trigger starts without it" % cfg["ensure_s"])
        return False


# Part 3: the triggers, the phases and what they settle.


def make_triggers(visit, cfg):
    """The owner's triggers of a visit, in turn (13.2). `window_s` is a multiple of cfg["window_s"]; a prompt's
    offset is a fraction of it. Visit 1 asks for the restart trial; visit 2 asks only whether a re-link fires
    linkAutoSync, so it sends no trial start."""
    w = cfg["window_s"]

    def trig(id_, group, label, factor, prompts, **extra):
        base = {
            "id": id_, "group": group, "label": label, "window_s": factor * w,
            "prompts": [(off * w, text) for off, text in prompts], "trial": visit == 1, "long": False, "q4": False,
        }  # fmt: skip
        return dict(base, **extra)

    start = trig(
        "screensaver_start", "screensaver_start", "the source's screensaver starts", 1 / 3,
        [(0, "On the source (tvOS): Settings, Screen Saver, Start Now. Then wait.")],
    )  # fmt: skip
    end = trig(
        "screensaver_end", "screensaver_end", "the source's screensaver ends", 2 / 3,
        [(0, "Now wake the source: any button on its remote.")],
    )  # fmt: skip

    def fmt(id_):
        return trig(
            id_, "format", "the picture's format changes", 2,
            [(0, "On the source (tvOS): Settings, Video and Audio, Format: 4K Dolby Vision (from 4K SDR 60 Hz)."),
             (1, "Now back to 4K SDR 60 Hz.")],
        )  # fmt: skip

    if visit == 2:
        return [start, end, fmt("format_1"), fmt("format_2")]
    return [
        start, end, fmt("format"),
        trig("frame_rate", "format", "a 24 Hz title with Match Frame Rate", 2,
             [(0, "Start a 24 Hz title with Match Frame Rate on."), (1, "Now stop it.")]),
        trig("receiver", "receiver", "the AV receiver changes input", 1,
             [(0, "On the AV receiver: another input."), (0.5, "And back to this one.")]),
        trig("source_asleep", "source_asleep", "the source goes to sleep", 2,
             [(0, "Put the source to sleep (Settings, Sleep Now)."), (1, "Wake it now.")], long=True, q4=True),
        trig("app_stop", "app_stop", "the Hue Sync app stops the sync", 1,
             [(0, "Open the Hue Sync app only now and stop the sync; leave the picture alone.")], trial=False),
    ]  # fmt: skip


class ResyncState:
    """What the phases of one `hands --step 6` share: the zero of the timeline, the bridge recorder, the
    records (for the fixtures) and Q4's answer."""

    def __init__(self, run):
        self.run = run
        self.t0 = run.client.clock()
        self.bridge = None
        self.records = {}
        self.q4 = None

    def q4_done(self):
        """Q4 is settled when phase H (this run, or an earlier one on file) classified a start with no link."""
        if self.q4 and self.q4.get("class"):
            return True
        hands = _read_json(os.path.join(self.run.out_dir, "hands.json"), {}).get("verdicts", {})
        return any(
            e.get("verdict") in ("confirmed", "contradicted") and "no-hands" in str(e.get("source"))
            for e in hands.get("SB125", ())
        )


def start_bridge(run, rs):
    """The bridge recorder of recorder.py, when --bridge-key-file names a key: read-only, on the probe's timeline."""
    config = run.bridge
    if not config:
        return None
    module = _recorder_module()
    try:
        key = module.read_key(config["key_file"])
    except module.RecorderError as error:
        raise ProbeError("the bridge recorder: %s" % error) from None
    address = config.get("address") or dig(run.snapshot, "hue.bridgeIpAddress")
    if not address:
        raise ProbeError("the bridge's address is not known: pass --bridge-address")
    run.redactor.secret(key)
    run.redactor._map(address, PLACEHOLDER_BRIDGE_ADDRESS)
    kwargs = {"cafile": config["cafile"]} if config.get("cafile") else {}
    bridge = module.BridgeRecorder(
        address, key, port=config.get("port") or 443, areas=[run.area0] if run.area0 else [],
        bridge_id=config.get("bridge_id"), clock=run.client.clock, origin=rs.t0, **kwargs,
    )  # fmt: skip
    bridge.start()
    bridge.connected.wait(5.0)
    run._log(
        "the bridge recorder %s (read-only; the key stays in its file)"
        % ("is listening" if bridge.connected.is_set() else "has not connected yet")
    )
    return bridge


def _stat_text(stats):
    if not stats:
        return "no reads"
    return "%d reads, %g ms median, %g ms at the 95th percentile, %g ms the slowest" % (
        stats["n"], stats["median"], stats["p95"], stats["max"],
    )  # fmt: skip


def _skipping(run, rules, title, fn):
    """A part of phase H: its setup failing reads "not checked" for its rules, never stops the phase."""
    try:
        return fn()
    except Precondition as error:
        for rule in rules:
            run.v.skip(rule, "%s: %s" % (title, error))
        return {"skipped": str(error)}
    finally:
        run.restore_settings()


def phase0(run, rs):
    """Phase 0, read-only (13.1): the box's identity facts, its behavior flags, and `phase0_s` of reads: the
    service time, who else polls and how the probe's own lastUsed ticks."""
    cfg = run.resync
    st = run.read()
    if st is None:
        raise ProbeError("phase 0: the box did not answer GET /api/v1")
    behavior = st.get("behavior") or {}
    regs = st.get("registrations") or {}
    facts = {
        "model": run.model, "firmware": dig(st, "device.firmwareVersion"), "apiLevel": run.level,
        "wiring": wiring_of(st),
        "flags": {
            k: behavior[k]
            for k in ("hpdInputSwitch", "arcBypassMode", "soloMode", "inactivePowersave", "cecPowersave")
            if k in behavior
        },
        "inputs": {
            k: {f: v for f, v in behavior[k].items() if f in ("linkAutoSync", "cecInputSwitch", "hpdInputPortSwitch")}
            for k in run.inputs
            if isinstance(behavior.get(k), dict)
        },
        "connectionState": dig(st, "hue.connectionState"), "source": dig(st, "execution.hdmiSource"),
        "registrations": {
            "count": len(regs),
            "apps": sorted(str(r.get("appName")) for r in regs.values() if isinstance(r, dict)),
        },
    }  # fmt: skip
    rec = BoxRecord(run, rs.t0, facts["wiring"])
    rs.records["phase0"] = rec
    clock, sleep = run.client.clock, run.client.sleep
    try:
        end = clock() + cfg["phase0_s"]
        while True:
            rec.read()
            if clock() >= end:
                break
            sleep(max(0.0, rec.next_read - clock()))
    finally:
        rec.close()
    rows = [r for r in rec.rows if r.get("ok")]
    facts["service_ms"] = {
        "all": stats_ms([r["rt"] for r in rows]),
        "shared": stats_ms([r["rt"] for r in rows if r.get("shared")]),
        "alone": stats_ms([r["rt"] for r in rows if not r.get("shared")]),
    }
    facts.update({"step_ms": round(rec.step_s * 1000), "backed_off": rec.backed_off, "rows": len(rows)})
    moves, prev, apps = {}, {}, {}
    for row in rows:
        for rid, item in row["others"].items():
            apps[rid] = item.get("appName")
            if rid in prev and prev[rid] != item["used"]:
                moves.setdefault(rid, []).append(row["t"])
            prev[rid] = item["used"]
    facts["pollers"] = [
        {
            "appName": apps.get(rid),
            "changes": len(ts),
            "every_s": round(median([b - a for a, b in zip(ts, ts[1:], strict=False)]), 2),
        }
        for rid, ts in sorted(moves.items())
        if len(ts) >= 2
    ]
    facts["own_used"] = own_used(rows)
    polling = "no other registration polls"
    if facts["pollers"]:
        polling = "another registration polls (%s)" % ", ".join(
            "%s every %s s" % (p["appName"], p["every_s"]) for p in facts["pollers"]
        )
    run._log(
        "phase 0: firmware %s, API level %s, service time %s; %s; the probe's lastUsed ticked on %.0f%% of the reads"
        % (
            facts["firmware"], facts["apiLevel"], _stat_text(facts["service_ms"]["all"]),
            polling,
            100 * facts["own_used"]["ticks_per_read"],
        )
    )  # fmt: skip
    return facts


def _sync_now(state):
    value = dig(state, "execution.syncActive")
    return bool(value) if value is not None else mode_of(state) in SYNC_MODES


def phase_q4(run, rs):
    """Q4 (13.1): a start with no link on the selected input: ignored, accepted and then off, or refused 16."""
    cfg = run.resync
    st = run.ensure("passthrough")
    cands = [k for k in run.inputs if dig(st, "hdmi.%s.status" % k) in ("plugged", "unplugged")]
    if not cands:
        run.v.skip("SB125", "every input reads linked: Q4 waits for visit 1's source asleep")
        return {"skipped": "every input reads linked"}
    k = sorted(cands, key=lambda p: (dig(st, "hdmi.%s.status" % p) != "plugged", p))[0]
    run.prep({"hdmiSource": k})
    status = dig(run.state, "hdmi.%s.status" % k)
    answer = run.req("PUT", "/execution", {"syncActive": True})
    samples, end = [], run.client.clock() + cfg["q4_watch_s"]
    while True:
        st = run.read()
        samples.append(_sync_now(st) if st is not None else None)
        if run.client.clock() >= end:
            break
        run.client.sleep(run.poll_s)
    cls = classify_no_link_start(answer, samples)
    if _sync_now(run.state):
        run.put({"syncActive": False})
    result = {"class": cls, "status": answer.status, "code": answer.code, "input": status, "reads": len(samples),
              "source": "phase H"}  # fmt: skip
    words = {
        "ignored": "ignored: syncActive stays false", "reverts": "accepted, then syncActive goes false again",
        "refused16": "refused with code 16", "refused": "refused (HTTP %s, code %s)" % (answer.status, answer.code),
        "syncs": "taken: the box syncs a blank source",
    }  # fmt: skip
    run.v.check(
        "SB125", cls == "ignored",
        "a start with no link (%s reads %s) is ignored: syncActive stays false for %g s"
        % (k, status, cfg["q4_watch_s"]),
        words[cls],
    )  # fmt: skip
    return result


def phase_q5(run, rs, given):
    """Q5 (13.1): stop, then start 0.25 s later, ten times: code 16 or not, and what the link and the area read
    one second after each stop."""
    cfg = run.resync
    if not run.bridge_mode or not run.area0:
        run.v.skip("SB128", "the box has no bridge area")
        return {"skipped": "no bridge area"}
    st = run.ensure("passthrough")
    try:
        k = _linked_input(run, st, given)
    except ProbeError as error:
        raise Precondition(str(error)) from None
    run.ensure("video", k)
    area, clock, sleep = run.area0, run.client.clock, run.client.sleep
    runs = []
    for _ in range(cfg["q5_runs"]):
        held, _ = run.wait_for(run.streaming_to(area))
        if not held:
            break
        stop = clock()
        run.req("PUT", "/execution", {"syncActive": False})
        sleep(max(0.0, stop + cfg["q5_gap_s"] - clock()))
        started = run.req("PUT", "/execution", {"syncActive": True})
        sleep(max(0.0, stop + cfg["q5_look_s"] - clock()))
        look = run.read()
        item = {
            "start": started.status, "code": started.code, "conn": dig(look, "hue.connectionState"),
            "area_active": dig(look, "hue.groups.%s.active" % area), "mode": mode_of(look),
        }  # fmt: skip
        if started.code == 16:
            freed, _ = run.wait_for(run.stopped(area), timeout=cfg["q5_free_s"])
            item["stale_s"] = round(clock() - stop, 2) if freed else None
            run.put({"syncActive": True})
        runs.append(item)
    refused = sum(1 for r in runs if r["code"] == 16)
    busy = sum(1 for r in runs if r["conn"] == "busy")
    stale = [r["stale_s"] for r in runs if r.get("stale_s") is not None]
    result = {"runs": len(runs), "refused16": refused, "busy": busy, "stale_s": stale,
              "max_stale_s": max(stale) if stale else None, "source": "phase H"}  # fmt: skip
    if not runs:
        raise Precondition("the box did not stream to its area: nothing to stop")
    run.v.check(
        "SB128", refused == 0 and busy == 0,
        "after the box's own stop the area is free at once: %d starts 0.25 s later all accepted, the link never "
        "read busy" % len(runs),
        "%d of %d starts refused 16 (the area stale for up to %s s), the link read busy %d times"
        % (refused, len(runs), max(stale) if stale else "?", busy),
    )  # fmt: skip
    return result


def phase_q7(run, rs):
    """Q7 (13.1): each input in turn, contentSpecs and the two flags with and without a link (SB78)."""
    st = run.ensure("passthrough")
    if dig(st, "hdmi.contentSpecs") is None:
        run.v.skip("SB78", "this box shows no hdmi.contentSpecs")
        return {"skipped": "no contentSpecs"}
    table = {}
    for k in run.inputs:
        run.prep({"hdmiSource": k})
        _, st = run.wait_for(lambda s, p=k: dig(s, "execution.hdmiSource") == p, timeout=4.0)
        status, specs = dig(st, "hdmi.%s.status" % k), dig(st, "hdmi.contentSpecs")
        video, audio = dig(st, "hdmi.videoSyncSupported"), dig(st, "hdmi.audioSyncSupported")
        if status == "linked":
            good = isinstance(specs, str) and bool(specs) and video is True and audio is True
        else:
            good = specs == "" and video is False and audio is False
        table[k] = {"status": status, "specs": specs, "video": video, "audio": audio, "consistent": good}
    bad = {k: v for k, v in table.items() if not v["consistent"]}
    linked = next((v["specs"] for v in table.values() if v["status"] == "linked"), None)
    unlinked = next((v["specs"] for v in table.values() if v["status"] != "linked"), None)
    run.v.check(
        "SB78", not bad,
        "contentSpecs and the flags follow the link on every input (linked: %r; no link: %r)" % (linked, unlinked),
        "; ".join(
            "%s reads %s: %r, %s, %s" % (k, v["status"], v["specs"], v["video"], v["audio"]) for k, v in bad.items()
        ),
    )  # fmt: skip
    return {"table": table, "linked_text": linked, "no_link_text": unlinked}


def phase_nohands(run, rs, given, data):
    """Phase 0 and phase H: needs nobody. `data` is filled as the parts finish, so an interrupt keeps them."""
    data["facts"] = phase0(run, rs)
    data["q4"] = rs.q4 = _skipping(run, ("SB125",), "Q4", lambda: phase_q4(run, rs))
    data["q5"] = _skipping(run, ("SB128",), "Q5", lambda: phase_q5(run, rs, given))
    data["q7"] = _skipping(run, ("SB78",), "Q7", lambda: phase_q7(run, rs))


def _compact(ep):
    """An episode as kept in resync.json (without its rows), with the length of the flap: the box healed
    it (its whole length), or the link was out (until it read linked again); None for a stop with the link
    steady, which is not a flap."""
    out = {k: v for k, v in ep.items() if k != "before"}
    out["flap_s"] = None
    if ep.get("healed_by") == "box" and ep.get("duration_s") is not None and ep["link_lost"]:
        out["flap_s"] = ep["duration_s"]
    elif ep["link_lost"] and ep.get("link_back") is not None:
        out["flap_s"] = round(max(0.0, ep["link_back"] - ep["start"]), 3)
    return out


def analyse_visit(run, rec, engine, triggers, wiring):
    """The visit's record read: per trigger the flaps found, the replay at every phase offset, whether the
    evidence is reliable; the trials, Q4's extra start, the probe's own lastUsed."""
    cfg = run.resync
    rows, step_s = rec.rows, rec.step_s
    eps = episodes(rows, rec.marks, wiring)
    wins = {w["trigger"]: w for w in windows_of(rec.marks)}
    claimed, out = set(), []
    for trig in triggers:
        win = wins.get(trig["id"])
        mine = []
        if win:
            limit = win["end"] if win["end"] is not None else float("inf")
            mine = [ep for ep in eps if win["start"] <= ep["start"] <= limit]
        claimed.update(id(ep) for ep in mine)
        rep = replay(mine, rows, wiring, step_s, cfg)
        item = {
            "id": trig["id"], "group": trig["group"], "label": trig["label"], "long": trig["long"],
            "window_s": round(trig["window_s"], 3), "ran": win is not None, "n": len(mine),
            "episodes": [_compact(ep) for ep in mine], "replay": rep, "reliable": reliable(len(mine), rep),
        }  # fmt: skip
        if trig["group"] == "app_stop" and mine:
            item["lastused"] = lastused_report(rows, mine[0], step_s, cfg)
        out.append(item)
    ok_rows = [r for r in rows if r.get("ok")]
    return {
        "wiring": wiring, "step_ms": round(step_s * 1000), "backed_off": rec.backed_off, "rows": len(ok_rows),
        "out_while_sync": sorted({str(r.get("out")) for r in ok_rows if r.get("sync")}),
        "syncing_rows": sum(1 for r in ok_rows if r.get("sync")),
        "triggers": out, "unassigned": len(eps) - len(claimed), "trials": list(engine.trials),
        "q4": engine.q4_result, "own_used": own_used(ok_rows),
        "service_ms": stats_ms([r["rt"] for r in ok_rows]),
        "bridge": engine.bridge.summary() if engine.bridge is not None else None,
    }  # fmt: skip


def visit_verdicts(run, data, visit):
    """What a visit settles of SB123 to SB127."""
    v = run.v
    eps = [(t["id"], ep) for t in data["triggers"] for ep in t["episodes"]]
    # SB123: a resync, as the fakes model it.
    lost = [(tid, ep) for tid, ep in eps if ep["input_lost"] and ep["end"] is not None and tid != "app_stop"]
    if not lost:
        v.skip("SB123", "visit %d: no HDMI resync (a link lost and back) was seen" % visit)
    else:
        issues = []
        for tid, ep in lost:
            bad = []
            if set(ep["down_status"]) - {"plugged"}:
                bad.append("the dropped port read %s" % "/".join(sorted(set(ep["down_status"]) - {"plugged"})))
            if set(ep["modes_down"]) - {"passthrough"}:
                bad.append("the box read %s" % "/".join(sorted(set(ep["modes_down"]) - {"passthrough"})))
            if ep["hdmi_active_false"]:
                bad.append("hdmiActive read false")
            if not ep["last_kept"]:
                bad.append("lastSyncMode changed")
            if set(ep.get("specs_down", [])) - {"", "0 x 0 @ 0 - SDR"}:
                bad.append(
                    "contentSpecs read %s with no link" % sorted(set(ep["specs_down"]) - {"", "0 x 0 @ 0 - SDR"})
                )
            if not ep["stream_stopped"]:
                bad.append("the stream did not stop")
            if bad:
                issues.append("%s at %.1f s: %s" % (tid, ep["start"], ", ".join(bad)))
        texts = sorted({s for _, ep in lost for s in ep.get("specs_down", [])})
        v.check(
            "SB123", not issues,
            "visit %d, %d resyncs: the dropped port read plugged, the box read passthrough with hdmiActive true and "
            "lastSyncMode kept, contentSpecs read %s with no link, the stream stopped" % (visit, len(lost), texts),
            "%d of %d differ: %s" % (len(issues), len(lost), "; ".join(issues[:4])),
        )  # fmt: skip
    # SB124: an output-only flap.
    if data.get("wiring") == "second_output":
        v.skip("SB124", "visit %d: the box is on a second output: the output is ignored (SB129)" % visit)
    else:
        only = [(tid, ep) for tid, ep in eps if ep["output_lost"] and not ep["input_lost"] and ep["end"] is not None]
        if not only:
            v.skip("SB124", "visit %d: the output never flapped alone (Q8)" % visit)
        else:
            kept = [tid for tid, ep in only if not ep["sync_ended"]]
            v.check(
                "SB124", not kept,
                "visit %d: an output-port loss ended the sync (%d flaps)" % (visit, len(only)),
                "the sync kept running through %d of %d output-only flaps" % (len(kept), len(only)),
            )  # fmt: skip
    # SB125: Q4 with the source asleep.
    q4 = data.get("q4")
    if q4:
        words = {"ignored": "ignored", "reverts": "accepted, then off", "refused16": "refused 16", "syncs": "taken"}
        v.check(
            "SB125", q4["class"] == "ignored",
            "visit %d: a start with the source asleep is ignored: syncActive stays false" % visit,
            words.get(q4["class"], "refused (HTTP %s, code %s)" % (q4["status"], q4["code"])),
        )  # fmt: skip
    # SB126: the Hue Sync app's stop.
    stop = next((t for t in data["triggers"] if t["group"] == "app_stop"), None)
    if stop is not None:
        mine = stop["episodes"][0] if stop["episodes"] else None
        if mine is None or not mine["sync_ended"]:
            v.skip("SB126", "visit %d: no app stop was seen: the sync never ended in the trigger's window" % visit)
        else:
            steady = not mine["link_lost"] and not mine["conn_lost"]
            traced = (stop.get("lastused") or {}).get("traced") or []
            v.check(
                "SB126", steady and bool(traced),
                "visit %d: another registration's stop ended the sync with the link steady and moved its lastUsed (%s)"
                % (visit, ", ".join(str(t["appName"]) for t in traced)),
                "the sync ended %s, and %s"
                % (
                    "with the link steady" if steady else "with a link lost",
                    "no registration that had been quiet moved its lastUsed at the stop (moved: %s)"
                    % (", ".join((stop.get("lastused") or {}).get("moved") or []) or "none"),
                ),
            )  # fmt: skip
    # SB127: a re-link with linkAutoSync 1 (visit 2 only).
    if visit == 2:
        relinks = [(tid, ep) for tid, ep in eps if ep["link_lost"] and ep["sync_ended"] and ep["end"] is not None]
        if not relinks:
            v.skip("SB127", "visit 2: no re-link of a sync that had ended was seen")
        else:
            silent = [tid for tid, ep in relinks if ep["healed_by"] != "box"]
            v.check(
                "SB127", not silent,
                "visit 2: a re-link with linkAutoSync 1 started sync by itself (%d re-links)" % len(relinks),
                "silent in %d of %d re-links (%s): the probe's own start brought sync back"
                % (len(silent), len(relinks), ", ".join(sorted(set(silent)))),
            )  # fmt: skip
    # SB129: the box on a receiver's second output (Q9).
    if data.get("wiring") == "second_output":
        outputs = data.get("out_while_sync") or []
        v.check(
            "SB129", "linked" not in outputs and data.get("syncing_rows", 0) > 0,
            "visit %d: on a second output the output reads %s and a sync needs only the input" % (visit, outputs),
            "the output read %s while the box synced" % outputs,
        )  # fmt: skip
    else:
        v.skip("SB129", "visit %d: the box is not on a receiver's second output (Q9)" % visit)


def phase_visit(run, rs, given, visit, data):
    """Visit 1 or 2 (13.2): the box syncing the source's input; each trigger in turn, the record running."""
    cfg = run.resync
    st = run.ensure("passthrough")
    k = _linked_input(run, st, given)
    wiring = wiring_of(st)
    if wiring != "second_output" and dig(st, "hdmi.output.status") != "linked":
        raise ProbeError("visit %d: the output does not read linked (is the TV on?)" % visit)
    if visit == 2 and "linkAutoSync" not in (dig(st, "behavior.%s" % k) or {}):
        raise ProbeError("visit 2: %s has no linkAutoSync on this box" % k)
    run.ensure("video", k)
    if visit == 2:
        run.prep({k: {"linkAutoSync": 1}}, "/behavior")
    triggers = make_triggers(visit, cfg)
    rec = BoxRecord(run, rs.t0, wiring)
    rs.records["visit%d" % visit] = rec
    engine = ResyncVisit(
        run, rec, wiring, trials=visit == 1, q4_wanted=visit == 1 and not rs.q4_done(), bridge=rs.bridge
    )
    data.update({"visit": visit, "input": k})
    run.prompt(
        6, "visit%d:ready" % visit,
        "Visit %d: the source on %s playing a film, the box syncing video; keep the Hue Sync app closed until its "
        "own trigger. In turn, %.0f s apart: %s. The first in %.0f s."
        % (visit, k, cfg["window_s"], "; ".join(t["label"] for t in triggers), cfg["ready_s"]),
    )  # fmt: skip
    try:
        engine.pump(run.client.clock() + cfg["ready_s"])
        for trig in triggers:
            engine.run_trigger(trig)
    finally:
        rec.close()
        data.update(analyse_visit(run, rec, engine, triggers, wiring))
        visit_verdicts(run, data, visit)


PHASE_FNS = {
    "no-hands": lambda run, rs, given, data: phase_nohands(run, rs, given, data),
    "visit1": lambda run, rs, given, data: phase_visit(run, rs, given, 1, data),
    "visit2": lambda run, rs, given, data: phase_visit(run, rs, given, 2, data),
}


def save_phase(run, rs, phase, data):
    """resync.json (one entry per phase) and the redacted record as a candidate fixture."""
    path = os.path.join(run.out_dir, "resync.json")
    store = _read_json(path, {"version": 1, "phases": {}})
    store["phases"][phase] = run.redactor.json(dict(data, time=iso_now()))
    _write_json(path, store)
    keys = {"no-hands": ("phase0",), "visit1": ("visit1",), "visit2": ("visit2",)}[phase]
    rows = {}
    for key in keys:
        rec = rs.records.get(key)
        if rec is not None:
            rows[key] = {"rows": rec.rows, "marks": rec.marks, "step_ms": round(rec.step_s * 1000)}
    if rs.bridge is not None and phase != "no-hands":
        rows["bridge"] = rs.bridge.rows()
    if rows:
        _write_json(os.path.join(run.out_dir, "fixtures", "resync_%s_record.json" % phase), run.redactor.json(rows))


def hands_resync(run, given=None):
    """Step 6: the phases asked for, in order; each phase's results are saved as it ends (or is interrupted)."""
    if run.phase not in PHASES:
        raise ProbeError("--phase is one of %s" % ", ".join(PHASES))
    phases = ("no-hands", "visit1", "visit2") if run.phase == "all" else (run.phase,)
    rs = ResyncState(run)
    rs.bridge = start_bridge(run, rs)
    run._log("step 6, the resync probe: %s" % ", ".join(phases))
    try:
        for phase in phases:
            run.v.source = "hands step 6 %s" % phase
            data = {}
            try:
                PHASE_FNS[phase](run, rs, given, data)
            finally:
                save_phase(run, rs, phase, data)
            if phase != phases[-1]:
                diffs = run.restore_all()
                if diffs:
                    run._log(
                        "restore after %s INCOMPLETE: %s" % (phase, "; ".join("%s %s -> %s" % d for d in diffs[:4]))
                    )
    finally:
        if rs.bridge is not None:
            rs.bridge.stop()
        _, printout = write_resync_report(run.out_dir)
        for line in printout:
            run._log(line)


# Part 4: from the results to the constants and the default (13.4), and the report.

GROUP_ORDER = ("screensaver_start", "screensaver_end", "format", "receiver", "source_asleep", "app_stop")
GROUP_TEXT = {
    "screensaver_start": "screensaver start",
    "screensaver_end": "screensaver end",
    "format": "format change (the 24 Hz title included)",
    "receiver": "receiver input",
    "source_asleep": "source asleep",
    "app_stop": "app stop",
}
NO_GO = (
    "NO-GO: rung 0 would release every resync and waking blind is forbidden; "
    "the contract is reopened and the owner decides"
)
NOT_RELIABLE = (
    "not reliable: goes into the owner's question issue with the house counters (widen the default, set \"Resume "
    'unless someone stopped it" for his house, or leave the screensaver off); the shipped default stays'
)


def _trial_state(tr):
    if tr.get("accepted"):
        return "accepted"
    if tr["status"] != 200:
        return "refused (HTTP %s, code %s)" % (tr["status"], tr["code"])
    if tr.get("flip"):
        return "flipped back"
    return "interrupted by a new flap" if tr.get("interrupted") else "late"


def _trial_text(trials):
    return "; ".join(
        "%g s: %s" % (tr["delay_s"], _trial_state(tr)) for tr in sorted(trials, key=lambda t: t["delay_s"])
    )


def _group_rows(triggers):
    """One row per trigger group: is the evidence reliable (13.4), with its n."""
    groups = {}
    for _, t in triggers:
        g = groups.setdefault(t["group"], {"n": 0, "unexplained": 0, "power": 0, "no_sign": 0, "cadences": set()})
        g["n"] += t["n"]
        g["no_sign"] += sum(1 for ep in t["episodes"] if not ep.get("evidence"))
        for cadence, r in t["replay"].items():
            g["unexplained"] = max(g["unexplained"], r["unexplained"][1])
            g["power"] = max(g["power"], r["power"][1])
            g["cadences"].add("%s s: %d offsets" % (cadence, r["offsets"]))
    rows = []
    for name in [g for g in GROUP_ORDER if g in groups]:
        g, label = groups[name], "Per trigger: " + GROUP_TEXT[name]
        if name == "app_stop":
            rows.append((label, "n=%d; a person's stop, released by design" % g["n"], "rung 6 (below) could tell it"))
        elif g["n"] == 0:
            rows.append((label, "no flap seen", "not observed"))
        elif g["n"] < 2:
            result = "n=%d, %d with no sign of a link or spec change" % (g["n"], g["no_sign"])
            rows.append((label, result, "too few to call it reliable; reported with n"))
        elif not g["unexplained"] and not g["power"]:
            result = "n=%d: every flap showed rung 4 or 5 evidence at every offset (%s)"
            result %= (g["n"], ", ".join(sorted(g["cadences"])))
            rows.append((label, result, 'reliable; the default stays "Resume after an HDMI change only"'))
        else:
            result = "n=%d: %d flaps with no sign (no link or spec change); at the worst offset %d were unexplained"
            rows.append((label, result % (g["n"], g["no_sign"], g["unexplained"]), NOT_RELIABLE))
    return rows


def _timing_rows(triggers, visits, constants):
    """L and HOLD_MS, d and STABLE_MS."""
    rows = []
    lengths = [
        ep["flap_s"]
        for _, t in triggers
        if not t.get("long") and t["group"] != "app_stop"
        for ep in t["episodes"]
        if ep.get("flap_s") is not None
    ]
    if lengths:
        longest = max(lengths)
        hold = min(30, max(10, int(math.ceil(1.5 * longest))))
        constants.update({"HOLD_MS": hold * 1000, "KEEP_CAP_S": hold + 5})
        result = "%.1f s of %d flaps (a source asleep is a dropout, not counted)" % (longest, len(lengths))
        decision = "HOLD_MS = %d s (shipped 20 s); the bridge's KEEP_CAP_S = %d s follows" % (hold, hold + 5)
        rows.append(("L, the longest flap", result, decision))
    else:
        rows.append(("L, the longest flap", "no flap measured", "HOLD_MS stays 20 s"))
    trials = [tr for _, p in visits for tr in p.get("trials", []) if "void" not in tr]
    accepted = [tr for tr in trials if tr.get("accepted")]
    topic = "d, the shortest accepted start delay"
    if accepted:
        d = min(tr["delay_s"] for tr in accepted)
        stable = max(2000, int(round(d * 1000 + 1000)))
        constants["STABLE_MS"] = stable
        rows.append(
            (
                topic,
                "%g s (%d trials: %s)" % (d, len(trials), _trial_text(trials)),
                "STABLE_MS = %d (shipped 3000)" % stable,
            )
        )
    elif trials:
        result = "no start accepted in %d trials: %s" % (len(trials), _trial_text(trials))
        rows.append((topic, result, "STABLE_MS stays 3000; the coordinator reads the trials"))
    else:
        rows.append((topic, "no trial ran", "STABLE_MS stays 3000"))
    return rows


def _lastused_row(phases, triggers):
    own = (phases.get("visit1") or {}).get("own_used")
    own = own or ((phases.get("no-hands") or {}).get("facts") or {}).get("own_used")
    if not own:
        return None
    stop = next((t for _, t in triggers if t["group"] == "app_stop"), None)
    traced = ((stop or {}).get("lastused") or {}).get("traced") or []
    text = "the probe's lastUsed ticked on %.0f%% of the reads (unit %s, smallest step %s)" % (
        100 * own.get("ticks_per_read", 0),
        own.get("unit", "?"),
        own.get("min_step", "none"),
    )
    if stop is not None:
        who = ", ".join(str(t["appName"]) for t in traced)
        text += "; at the app stop: %s" % (
            "%s moved after being quiet" % who if traced else "no quiet registration moved"
        )
    if own.get("finer_than_1s") and traced:
        return ("lastUsed (Q6, Q11)", text, "finer than 1 s and it moves for the app stop: build step 2 (rung 6)")
    return ("lastUsed (Q6, Q11)", text, "rung 6 (build step 2) is skipped" if stop is not None else "waits for visit 1")


def _q2_row(triggers):
    relinks = [
        (t["id"], ep)
        for i, t in triggers
        if i == 2
        for ep in t["episodes"]
        if ep.get("link_lost") and ep.get("sync_ended") and ep.get("end") is not None
    ]
    if not relinks:
        return None
    causes = {}
    for tid, ep in relinks:
        c = causes.setdefault("format" if tid.startswith("format") else tid, [0, 0])
        c[0] += ep.get("healed_by") == "box"
        c[1] += 1
    fired = sum(c[0] for c in causes.values())
    per = ", ".join("%s %d/%d" % (k, a, b) for k, (a, b) in sorted(causes.items()))
    decision = "n per cause reported; the candidate for the later offer (17); no change to the guard"
    return ("Q2, a re-link with linkAutoSync 1", "fired in %d of %d (%s)" % (fired, len(relinks), per), decision)


def _q5_row(q5, constants):
    if not q5.get("runs"):
        return None
    topic = "Q5, the area after the box's own stop"
    if not (q5["refused16"] or q5["busy"]):
        return (
            topic,
            "0 of %d starts refused, never busy" % q5["runs"],
            "neither shows: the transient retry stays as a safety",
        )
    stale = q5.get("max_stale_s")
    s = stale if stale is not None else 15.0
    constants.update(
        {"TRANSIENT_16_MS": int(round((s + 1) * 1000)), "BUSY_RELEASE_MS": int(max(12000, round((s + 2) * 1000)))}
    )
    result = "%d of %d starts refused 16, busy %d times, stale up to %s s"
    result %= (q5["refused16"], q5["runs"], q5["busy"], stale if stale is not None else "?")
    decision = "TRANSIENT_16_MS = %d, BUSY_RELEASE_MS = %d" % (
        constants["TRANSIENT_16_MS"],
        constants["BUSY_RELEASE_MS"],
    )
    return (topic, result, decision)


def decide(phases):
    """The decisions of 13.4 from whichever phases have run: [(topic, result, decision)] and the candidate
    constants. Every result carries its n: a round has too few flaps for a percentage."""
    rows, constants = [], {}
    visits = [(i, phases[k]) for i, k in ((1, "visit1"), (2, "visit2")) if phases.get(k)]
    nohands = phases.get("no-hands") or {}
    triggers = [(i, t) for i, p in visits for t in p.get("triggers", []) if t.get("ran")]
    flaps = sum(t["n"] for _, t in triggers)
    topic = "Q13, the mode a resync leaves"
    power = sorted({t["id"] for _, t in triggers if any(ep.get("powersave") for ep in t["episodes"])})
    if power:
        rows.append((topic, "powersave during %s" % ", ".join(power), NO_GO))
    elif flaps:
        rows.append((topic, "passthrough in all %d flaps seen" % flaps, "go"))
    else:
        rows.append((topic, "no flap seen yet", "go or no-go waits for visit 1"))
    rows += _group_rows(triggers)
    rows += _timing_rows(triggers, visits, constants)
    for row in (_lastused_row(phases, triggers), _q2_row(triggers)):
        if row:
            rows.append(row)
    q4 = nohands.get("q4") if (nohands.get("q4") or {}).get("class") else (phases.get("visit1") or {}).get("q4")
    if q4 and q4.get("class"):
        rows.append(
            ("Q4, a start with no link", "%s (%s)" % (q4["class"], q4.get("source")), "SB125's default is fixed to it")
        )
    row = _q5_row(nohands.get("q5") or {}, constants)
    if row:
        rows.append(row)
    receiver = next((t for _, t in triggers if t["group"] == "receiver"), None)
    if receiver is not None:
        starts = ", ".join("%.1f s" % ep["start"] for ep in receiver["episodes"]) or "no flap"
        decision = "recorded; the room's variables are read on the controller, not here; the design is safe either way"
        rows.append(("Q14, which moves first on a receiver change", "the box's link flapped at %s" % starts, decision))
    return rows, constants


def _cell(text):
    return str(text).replace("|", "\\|").replace("\n", " ")


def _replay_cell(t, cadence):
    r = t["replay"].get(cadence)
    if not r:
        return "-"
    return "evidence %d-%d, unexplained %d-%d, healed %d-%d (%d offsets)" % (
        r["evidence"][0], r["evidence"][1], r["unexplained"][0], r["unexplained"][1],
        r["healed"][0], r["healed"][1], r["offsets"],
    )  # fmt: skip


def _facts_lines(facts):
    reg = facts.get("registrations") or {}
    svc = facts.get("service_ms") or {}
    pollers = facts.get("pollers") or []
    seen = ", ".join("%s: %d changes, about every %s s" % (p["appName"], p["changes"], p["every_s"]) for p in pollers)
    return [
        "## Phase 0, read-only",
        "",
        "- Box: %s, firmware %s, API level %s, wiring %s"
        % (facts.get("model"), facts.get("firmware"), facts.get("apiLevel"), facts.get("wiring")),
        "- Behavior: %s; inputs: %s"
        % (json.dumps(facts.get("flags"), sort_keys=True), json.dumps(facts.get("inputs"), sort_keys=True)),
        "- Link to the bridge: %s; selected input: %s; registrations: %s (%s)"
        % (facts.get("connectionState"), facts.get("source"), reg.get("count"), ", ".join(reg.get("apps") or [])),
        "- Service time: %s (shared with a poller: %s; alone: %s); the record's step %s ms%s"
        % (
            _stat_text(svc.get("all")),
            _stat_text(svc.get("shared")),
            _stat_text(svc.get("alone")),
            facts.get("step_ms"),
            ", backed off" if facts.get("backed_off") else "",
        ),  # fmt: skip
        "- Other registrations that poll: %s" % (seen or "none seen"),
        "- The probe's own lastUsed: %s" % json.dumps(facts.get("own_used"), sort_keys=True),
        "",
    ]


def _visit_lines(p, title):
    found = sorted({c for t in p.get("triggers", []) for c in t["replay"]}, key=float)
    cadences = tuple((found + ["-", "-"])[:2])
    lines = [
        "## %s" % title,
        "",
        "The box on %s (%s), the record's step %s ms%s, %s rows."
        % (
            p.get("input"),
            p.get("wiring"),
            p.get("step_ms"),
            ", backed off" if p.get("backed_off") else "",
            p.get("rows"),
        ),
        "",
        "| Trigger | n | Link lost | Specs changed | No sign | Longest flap (s) | Replay %s s | Replay %s s "
        "| Reliable |" % cadences,
        "| --- | --- | --- | --- | --- | --- | --- | --- | --- |",
    ]
    for t in p.get("triggers", []):
        eps = t["episodes"]
        flap = [e["flap_s"] for e in eps if e.get("flap_s") is not None]
        verdict = {True: "yes", False: "no", None: "n too small"}[t["reliable"]] if t["ran"] else "not run"
        lines.append(
            "| %s | %d | %d | %d | %d | %s | %s | %s | %s |"
            % (
                t["id"],
                t["n"],
                sum(1 for e in eps if e["link_lost"]),
                sum(1 for e in eps if e["specs_changed"]),
                sum(1 for e in eps if not e.get("evidence")),
                "%.1f" % max(flap) if flap else "-",
                _replay_cell(t, cadences[0]),
                _replay_cell(t, cadences[1]),
                verdict,
            )  # fmt: skip
        )
    if p.get("unassigned"):
        lines += ["", "%d flaps fell outside every trigger's window." % p["unassigned"]]
    trials = p.get("trials") or []
    if trials:
        lines += [
            "",
            "### Restart trial",
            "",
            "| Trigger | Delay (s) | HTTP | Code | To sync (s) | Flipped | Accepted | Area (box) | Area (bridge) |",
            "| --- | --- | --- | --- | --- | --- | --- | --- | --- |",
        ]
        for tr in trials:
            if "void" in tr:
                lines.append(
                    "| %s | %g | - | - | - | - | void | %s | |" % (tr.get("trigger"), tr["delay_s"], _cell(tr["void"]))
                )
                continue
            after = tr.get("area_after") or {}
            box = json.dumps({"conn": after.get("conn"), "area": after.get("area")}, sort_keys=True)
            lines.append(
                "| %s | %g | %s | %s | %s | %s | %s | %s | %s |"
                % (
                    tr.get("trigger"),
                    tr["delay_s"],
                    tr["status"],
                    tr["code"],
                    tr.get("synced_s"),
                    "yes" if tr.get("flip") else "no",
                    "yes" if tr.get("accepted") else "no",
                    _cell(box),
                    _cell(json.dumps(after.get("bridge"), sort_keys=True)),
                )  # fmt: skip
            )
    numbers = [e for t in p.get("triggers", []) for e in t["episodes"] if e.get("numbers_kept") is not None]
    if numbers:
        kept = sum(1 for e in numbers if e["numbers_kept"])
        lines += [
            "",
            "Brightness and the three modes' intensity and background (K15): the same before and after "
            "%d of %d flaps." % (kept, len(numbers)),
        ]
    return lines + [""]


def write_resync_report(out_dir):
    """resync-report.md from resync.json (what each phase measured, and 13.4's decisions); returns its path
    and the decisions as lines for the log. (None, []) when no phase has run."""
    phases = _read_json(os.path.join(out_dir, "resync.json"), {}).get("phases") or {}
    if not phases:
        return None, []
    rows, constants = decide(phases)
    lines = [
        "# The resync probe (#586)",
        "",
        "docs/syncbox-resync-design.md section 13 against a real box (`conformance.py hands --step 6`). Every",
        "address, id, name and token is replaced by a placeholder. The shipped default stays",
        '"Resume after an HDMI change only" whatever this shows; the decisions below are the candidates of 13.4.',
        "",
    ]
    nohands = phases.get("no-hands") or {}
    if nohands.get("facts"):
        lines += _facts_lines(nohands["facts"])
    parts = (("q4", "Q4, a start with no link"), ("q5", "Q5, the area after the box's own stop"))
    parts += (("q7", "Q7, contentSpecs with and without a link"),)
    shown = [(label, nohands[key]) for key, label in parts if nohands.get(key)]
    lines += ["- **%s**: %s" % (label, json.dumps(item, sort_keys=True)) for label, item in shown]
    lines += [""] if shown else []
    for key, title in (
        ("visit1", "Visit 1, linkAutoSync as found, with the restart trial"),
        ("visit2", "Visit 2, linkAutoSync 1, no trial start"),
    ):
        if phases.get(key):
            lines += _visit_lines(phases[key], title)
    lines += ["## Decisions (13.4)", "", "| Topic | Result | Decision |", "| --- | --- | --- |"]
    lines += ["| %s | %s | %s |" % (_cell(a), _cell(b), _cell(c)) for a, b, c in rows]
    text = ", ".join("%s = %s" % kv for kv in sorted(constants.items()))
    if constants:
        lines += ["", "Candidate constants: %s." % text]
    path = os.path.join(out_dir, "resync-report.md")
    os.makedirs(out_dir, exist_ok=True)
    with open(path, "w", encoding="utf-8") as handle:
        handle.write("\n".join(lines + [""]))
    printout = ["13.4, from results to constants and the default (n per trigger, not percentages):"]
    printout += ["  %s: %s -> %s" % row for row in rows]
    printout += ["  candidate constants: %s" % (text or "none changed"), "  the report: %s" % path]
    return path, printout


HANDS_FNS = {2: hands_source, 3: hands_hotplug, 4: hands_bridge, 5: hands_restart, 6: hands_resync}


# -- the opt-in measurements of #602 (docs/syncbox-awake-design.md section 14) ------------------------------
#
# Each is one `measure --step AMn`: never part of `run`, a minute or two of the box, the owner only where
# the step names him (AM6, AM8, AM13), one ask at a time. The sequences are the night of 2026-12-04's:
# "power save on input n" is {"hdmiSource": n}, 4 to 5 s, {"mode": "powersave"}, 30 s; "the start" is
# {"mode": "video", "syncActive": true}; "the one-PUT start" wakes, selects and starts in one PUT, as the
# driver's start from power save did; a picture is model.picture (picture_of). Every PUT goes alone.


def row_of(st, t):
    """One read of a measurement: the time, the mode, the input, its status, the specs and the picture."""
    if not isinstance(st, dict):
        return {"t": t, "read": False}
    source = dig(st, "execution.hdmiSource")
    return {
        "t": t, "mode": mode_of(st), "source": source, "in": dig(st, "hdmi.%s.status" % source) if source else None,
        "specs": dig(st, "hdmi.contentSpecs"), "picture": picture_of(st),
    }  # fmt: skip


class Trace:
    """One measurement on the probe's clock: a row a read, a mark a write, reads `every_s` apart (the
    measurement's once a second, the restore's poll)."""

    def __init__(self, run, every_s=None):
        self.run = run
        self.every_s = run.measure["every_s"] if every_s is None else every_s
        self.t0 = run.client.clock()
        self.rows, self.marks = [], []

    def now(self):
        return round(self.run.client.clock() - self.t0, 2)

    def put(self, body, path="/execution", what=None):
        """One write of the sequence, alone: its answer's time; Precondition when it is refused."""
        answer = self.run.put(body, path)
        t = self.now()
        self.marks.append({"t": t, "what": what or "write", "path": path, "body": body, "status": answer.status})
        if answer.status != 200:
            raise Precondition("%s was refused: %s" % (what or describe("PUT", path, body), self.run.show(answer)))
        return t

    def read(self):
        st = self.run.read()
        self.rows.append(row_of(st, self.now()))
        return st

    def until(self, pred, timeout):
        """Reads until pred(state) holds or `timeout` passes: (the time of the read it held at, else None;
        the last state)."""
        deadline = self.run.client.clock() + timeout
        while True:
            st = self.read()
            if st is not None and pred(st):
                return self.rows[-1]["t"], st
            if self.run.client.clock() >= deadline:
                return None, st
            self.run.client.sleep(self.every_s)

    def hold(self, seconds, each=None):
        """A wait that keeps the record: reads for `seconds`, `each(state)` at every read; the last state."""
        deadline = self.run.client.clock() + seconds
        while True:
            st = self.read()
            if each is not None and st is not None:
                each(st)
            left = deadline - self.run.client.clock()
            if left <= 0:
                return st
            self.run.client.sleep(min(self.every_s, left))

    def record(self):
        return {"rows": self.rows, "marks": self.marks}


def _rest_of(st):
    return (mode_of(st), dig(st, "execution.hdmiSource"), dig(st, "execution.syncActive"))


def _on(k):
    return lambda s: is_awake(s) and dig(s, "execution.hdmiSource") == k


def _shows(k):
    return lambda s: picture_of(s, k) is True


def m_awake_on(tr, k):
    """The box awake on k: woken alone if asleep, then {"hdmiSource": k} alone and a read that shows it."""
    step = tr.run.cure_cfg["step_s"]
    st = tr.read()
    if is_asleep(st):
        tr.put({"hdmiActive": True}, what="wake")
        _, st = tr.until(is_awake, step)
    if dig(st, "execution.hdmiSource") != k:
        tr.put({"hdmiSource": k}, what="input %s" % k)
        t, st = tr.until(_on(k), step)
        if t is None:
            raise Precondition("the box did not read %s awake" % k)
    return st


def m_power_save_on(tr, k):
    """Power save on input k, as the night's runs did it: the box awake on k, away_s, {"mode": "powersave"},
    a read that shows it asleep, asleep_s."""
    cfg = tr.run.measure
    m_awake_on(tr, k)
    tr.hold(cfg["away_s"])
    tr.put({"mode": "powersave"}, what="power save on %s" % k)
    t, st = tr.until(is_asleep, tr.run.cure_cfg["step_s"])
    if t is None:
        raise Precondition("the box did not go to power save on %s" % k)
    tr.hold(cfg["asleep_s"])


def m_wake(tr):
    """{"hdmiActive": true} alone and a read that shows the box awake: the wake's time."""
    t = tr.put({"hdmiActive": True}, what="the wake alone")
    woke, _ = tr.until(is_awake, tr.run.cure_cfg["step_s"])
    if woke is None:
        raise Precondition("the box did not wake")
    return t


def m_stop(tr):
    """A box that syncs stopped: {"syncActive": false} and a read in passthrough."""
    st = tr.read()
    if mode_of(st) in SYNC_MODES:
        tr.put({"syncActive": False}, what="stop")
        t, st = tr.until(lambda s: mode_of(s) == "passthrough", tr.run.cure_cfg["step_s"])
        if t is None:
            raise Precondition("the box did not stop syncing")
    return st


def m_picture_first(tr, step, k):
    """The steps that need the source playing: the box awake on k with a picture, else Precondition."""
    st = tr.read()
    if picture_of(st, k) is not True:
        raise Precondition(
            "%s needs a picture on %s (the receiver on and playing, the box awake on it): the box reads %s on %s, "
            "specs %r" % (step, k, mode_of(st), dig(st, "execution.hdmiSource"), dig(st, "hdmi.contentSpecs"))
        )
    return st


def m_room(tr, step, phase, k, on, always=False):
    """The owner's room (one ask, then the probe reads): no ask when k already reads as wanted (linked or a
    picture for on; neither for off), unless `always` (a dark input may be a stuck one, AF6, with the
    receiver on). The box is put awake on k first: only the selected input reads linked (AF3)."""
    run = tr.run
    m_awake_on(tr, k)

    def wanted(s):
        linked = dig(s, "hdmi.%s.status" % k) == "linked" or picture_of(s, k) is True
        return linked if on else not linked

    st = tr.read()
    if st is not None and wanted(st) and not always:
        return st
    run.prompt(
        step,
        phase,
        "Turn the room %s now (the receiver %s); the probe watches %s for up to %.0f s."
        % ("ON" if on else "OFF", "on and playing" if on else "off", k, run.hands_wait_s),
    )
    t, st = tr.until(wanted, run.hands_wait_s)
    if t is None:
        raise Precondition("%s did not read %s within %.0f s" % (k, "linked" if on else "dark", run.hands_wait_s))
    return st


def _secs(value):
    return "%.1f s" % value if isinstance(value, (int, float)) else "none"


def am24(run, opts):
    """AM24: each box-wide key at 0 (already 0: at 1, then 0), read back once a second for 5 s with mode,
    input and syncActive watched, inactivePowersave also at 10000, then its first value."""
    tr, cfg = Trace(run), run.measure
    behavior = (tr.read() or {}).get("behavior") or {}
    result = {"absent": [key for key in BOX_WIDE if key not in behavior], "keys": {}, "runs": []}
    for key in BOX_WIDE:  # SB62: usbPowersave and hpdInputSwitch on HSB1 and HSB2 only, the other two everywhere
        expected = key in ("inactivePowersave", "cecPowersave") or run.model in ("HSB1", "HSB2")
        run.v.check(
            "SB62",
            (key in behavior) == expected,
            "a %s %s %s" % (run.model, "has" if expected else "lacks", key),
            "it %s" % ("has it" if key in behavior else "lacks it"),
        )
    good = True
    for key in BOX_WIDE:
        first = behavior.get(key)
        if not isinstance(first, int) or isinstance(first, bool):
            continue
        values = [0] if first != 0 else [1, 0]
        if key == "inactivePowersave":
            values.append(10000)  # SB61's range
        if values[-1] != first:
            values.append(first)
        writes = []
        for value in values:
            before = _rest_of(tr.read())
            t = tr.put({key: value}, "/behavior", what="%s %d" % (key, value))
            seen, still = [], [True]

            def each(st, key=key, value=value, seen=seen, still=still, before=before):
                if not seen and dig(st, "behavior.%s" % key) == value:
                    seen.append(tr.rows[-1]["t"])
                if _rest_of(st) != before:
                    still[0] = False

            st = tr.hold(cfg["readback_s"], each)
            back = round(seen[0] - t, 2) if seen else None
            writes.append({"value": value, "read_back_s": back, "unchanged": still[0]})
            rule = "SB61" if key == "inactivePowersave" else "SB60"
            run.v.check(
                rule,
                back is not None,
                "%s %d is taken and reads back" % (key, value),
                "reads %s" % dig(st, "behavior.%s" % key),
            )
            run.v.check(
                "SB63",
                still[0],
                "PUT /behavior {%s: %d} changes nothing at once (mode, input and syncActive for %.0f s)"
                % (key, value, cfg["readback_s"]),
                "they read %s, then %s" % (before, _rest_of(st)),
            )
            good = good and back is not None and still[0]
        result["keys"][key] = {"first": first, "writes": writes}
        said = [
            "%d read back %s%s" % (w["value"], _secs(w["read_back_s"]), "" if w["unchanged"] else ", the box changed")
            for w in writes
        ]
        result["runs"].append({"text": "%s (first %s): %s" % (key, first, ", ".join(said))})
    if result["absent"]:
        result["runs"].append({"text": "absent on this box (not sent): %s" % ", ".join(result["absent"])})
    result["decision"] = (
        "the box-wide writes land, read back and change nothing at once: 4.9's settings write as built"
        if good
        else "a box-wide write did not land or changed the box: 4.9's settings write needs another look"
    )
    result.update(tr.record())
    return result


def am25(run, opts):
    """AM25: {"input<B>": {"linkAutoSync": 0}} alone (already 0: 1), read back; did that input's other keys
    keep their values? The same for each key of the away input; each input then back as its whole object."""
    tr, cfg = Trace(run), run.measure
    k, k2 = opts["wired"], opts["away"]
    behavior = (tr.read() or {}).get("behavior") or {}
    plan = [(k, "linkAutoSync")] + [(k2, flag) for flag in PER_INPUT if k2]
    result = {"writes": [], "runs": []}
    for port, flag in plan:
        if not isinstance(behavior.get(port), dict) or flag not in behavior[port]:
            result["runs"].append({"text": "%s has no %s: not sent" % (port, flag)})
            continue
        before = copy.deepcopy((tr.read() or {}).get("behavior") or {})
        first = before[port][flag]
        value = 0 if first != 0 else 1
        tr.put({port: {flag: value}}, "/behavior", what="%s.%s %d alone" % (port, flag, value))
        t, st = tr.until(lambda s, p=port, f=flag, v=value: dig(s, "behavior.%s.%s" % (p, f)) == v, cfg["readback_s"])
        after = (st or {}).get("behavior") or {}
        changed = {
            f: [v, dig(after, "%s.%s" % (port, f))]
            for f, v in before[port].items()
            if f != flag and dig(after, "%s.%s" % (port, f)) != v
        }
        others = sorted(p for p in before if p != port and not similar(before[p], after.get(p)))
        merged = t is not None and not changed and not others
        run.v.check(
            "SB60",
            merged,
            "{%s: {%s: %d}} alone lands and the input's other keys keep their values (a partial object is merged)"
            % (port, flag, value),
            "landed %s, changed %s, other keys changed in %s" % (t is not None, changed or "nothing", others or "none"),
        )
        whole = {f: v for f, v in before[port].items() if not isinstance(v, dict)}
        tr.put({port: whole}, "/behavior", what="%s back, its whole object" % port)
        tr.until(lambda s, p=port, w=whole: similar(dig(s, "behavior.%s" % p), w), cfg["readback_s"])
        entry = {"input": port, "key": flag, "value": value, "landed": t is not None, "changed": changed}
        result["writes"].append(dict(entry, others=others, merged=merged))
        how = "merged" if merged else "NOT merged (%s)" % (changed or others or "it did not land")
        result["runs"].append({"text": "%s.%s %d: %s" % (port, flag, value, how)})
    merged = [w["merged"] for w in result["writes"]]
    result["merged"] = all(merged) if merged else None
    result["decision"] = (
        "nothing to write on this box"
        if not merged
        else "a partial inputN object is merged: own.WHOLE_INPUT stays false (4.9 as built)"
        if all(merged)
        else "a partial inputN object is not merged: own.WHOLE_INPUT = true (each input's whole object, as read)"
    )
    result.update(tr.record())
    return result


def am30(run, opts):
    """AM30: receiver playing; power save on the away input; the wake alone; the wired input; a read that
    shows it; then at once the cure (sleep, 3 s, wake, start): a picture within 15 s? Twice."""
    tr = Trace(run)
    k, k2 = opts["wired"], opts["away"]
    m_picture_first(tr, "AM30", k)
    result = {"runs": []}
    for n in (1, 2):
        m_power_save_on(tr, k2)
        m_wake(tr)
        m_awake_on(tr, k)
        seen = run.cure(k, start=MEASURE_MODE, trace=tr)
        after = seen["picture_at"] - seen["start"] if seen["picture"] and seen["start"] is not None else None
        run.v.check(
            "SB135",
            seen["picture"],
            "a box only a read on %s before the cure's sleep wakes there with a picture (AM30 run %d)" % (k, n),
            "no picture within %.0f s of the start" % run.cure_cfg["wait_s"],
        )
        how = "no picture"
        if seen["picture"]:
            how = "a picture %s after the start, %s after the sleep" % (_secs(after), _secs(seen["picture_at"]))
        result["runs"].append(dict(seen, run=n, after_start_s=after, text="run %d: %s" % (n, how)))
    holds = all(r["picture"] for r in result["runs"])
    result["sr3"] = holds
    result["decision"] = (
        "SR3 holds: seat.RECIPE may be SR3, and SR0's at-risk bound (10 s, 6.2) may be shortened"
        if holds
        else "SR3 does not hold: seat.RECIPE stays SR0, its at-risk bound 10 s"
    )
    result.update(tr.record())
    return result


def am32(run, opts):
    """AM32: with linkAutoSync 0 on the wired input, a box stuck by the one-PUT start after a sleep on the
    away input, then the cure with a read that shows it asleep before the wake: a picture? Twice; a third
    time stuck by AF17's route (the wired input selected while asleep, the wake, the start)."""
    tr, cfg = Trace(run), run.measure
    k, k2 = opts["wired"], opts["away"]
    st = m_picture_first(tr, "AM32", k)
    if dig(st, "behavior.%s.linkAutoSync" % k) not in (None, 0):
        tr.put({k: {"linkAutoSync": 0}}, "/behavior", what="%s linkAutoSync 0" % k)
    result = {"runs": []}
    for n, route in ((1, "one_put"), (2, "one_put"), (3, "asleep_select")):
        m_power_save_on(tr, k2)
        if route == "one_put":
            start = tr.put(
                {"hdmiActive": True, "hdmiSource": k, "mode": MEASURE_MODE, "syncActive": True},
                what="the one-PUT start on %s" % k,
            )
        else:
            tr.put({"hdmiSource": k}, what="%s selected while asleep" % k)
            t, st = tr.until(lambda s: dig(s, "execution.hdmiSource") == k, run.cure_cfg["step_s"])
            run.v.check(
                "SB140",
                t is not None and is_asleep(st),
                "{hdmiSource: %s} in power save answers 200, the source reads it and the box stays asleep" % k,
                "mode %s on %s" % (mode_of(st), dig(st, "execution.hdmiSource")),
            )
            m_wake(tr)
            start = tr.put({"mode": MEASURE_MODE, "syncActive": True}, what="the start")
        t, st = tr.until(_shows(k), cfg["stuck_s"])
        stuck = t is None
        entry = {"run": n, "route": route, "stuck": stuck, "syncing": mode_of(st) in SYNC_MODES, "picture": None}
        run.v.check(
            "SB132",
            stuck,
            "after a sleep on %s the start on %s (%s) syncs with no picture" % (k2, k, route.replace("_", " ")),
            "a picture %s after the start" % _secs(None if t is None else t - start),
        )
        if stuck:
            seen = run.cure(k, start=MEASURE_MODE, trace=tr)
            entry.update(seen)
            run.v.check(
                "SB138",
                seen["picture"],
                "the cure (a read that shows it asleep before the wake) gives %s a picture (run %d, %s)"
                % (k, n, route.replace("_", " ")),
                "no picture within %.0f s of the start" % run.cure_cfg["wait_s"],
            )
        if not stuck:
            how = "not stuck (a picture %s after the start): the cure was not tried" % _secs(t - start)
        elif entry["picture"]:
            how = "stuck, then the cure: a picture %s after its sleep" % _secs(entry.get("picture_at"))
        else:
            how = "stuck, then the cure: no picture"
        entry["text"] = "run %d (%s): %s" % (n, route.replace("_", " "), how)
        result["runs"].append(entry)
    cured = [r for r in result["runs"] if r["stuck"]]
    result["decision"] = (
        "the box did not get stuck: the cure was not tried (SB132 does not hold here)"
        if not cured
        else "the cure holds under the driver's own settings (linkAutoSync 0), with the asleep read%s"
        % (", and on the AF17 route" if any(r["route"] == "asleep_select" for r in cured) else "")
        if all(r["picture"] for r in cured)
        else "the cure failed in %d of %d stuck runs: section 7 needs another look"
        % (sum(1 for r in cured if not r["picture"]), len(cured))
    )
    result.update(tr.record())
    return result


def am31(run, opts):
    """AM31: a source linked on the wired input and its linkAutoSync 1: power save there, the wake alone,
    does the box sync by itself (AF16)? Then {"syncActive": false} (8.4's stop): does it start again on the
    same link? Then linkAutoSync 0, power save, the same wake: no sync?"""
    tr, cfg = Trace(run), run.measure
    k = opts["wired"]
    st = m_picture_first(tr, "AM31", k)
    if dig(st, "behavior.%s.linkAutoSync" % k) is None:
        raise Precondition("%s has no linkAutoSync" % k)
    if dig(st, "behavior.%s.linkAutoSync" % k) != 1:
        tr.put({k: {"linkAutoSync": 1}}, "/behavior", what="%s linkAutoSync 1" % k)
    m_stop(tr)
    m_power_save_on(tr, k)
    wake = m_wake(tr)
    t, st = tr.until(lambda s: mode_of(s) in SYNC_MODES, cfg["autosync_s"])
    auto = None if t is None else round(t - wake, 2)
    run.v.check(
        "SB139",
        auto is not None,
        "with %s's linkAutoSync 1 the box woken alone syncs by itself once the input links (AF16: 13.0 s)" % k,
        "no sync within %.0f s of the wake" % cfg["autosync_s"],
    )
    again = None
    if auto is not None:
        tr.put({"syncActive": False}, what="the stop (8.4)")
        tr.until(lambda s: mode_of(s) == "passthrough", run.cure_cfg["step_s"])
        t2, st = tr.until(lambda s: mode_of(s) in SYNC_MODES, cfg["autosync_s"])
        again = t2 is not None
    tr.put({k: {"linkAutoSync": 0}}, "/behavior", what="%s linkAutoSync 0" % k)
    m_power_save_on(tr, k)
    wake0 = m_wake(tr)
    t0, st = tr.until(lambda s: mode_of(s) in SYNC_MODES, cfg["autosync_s"])
    run.v.check(
        "SB73",
        t0 is None,
        "with %s's linkAutoSync 0 the same wake starts no sync" % k,
        "a sync %s after the wake" % _secs(None if t0 is None else t0 - wake0),
    )
    first = "no sync within %.0f s" % cfg["autosync_s"]
    if auto is not None:
        first = "synced by itself %s after the wake" % _secs(auto)
    held = "not tried" if again is None else "started again on the same link" if again else "held (no new sync)"
    texts = (
        "linkAutoSync 1: " + first,
        "8.4's stop: " + held,
        "linkAutoSync 0: " + ("a sync anyway" if t0 is not None else "no sync"),
    )
    result = {"auto_s": auto, "again": again, "auto_off": t0 is not None, "runs": [{"text": t} for t in texts]}
    stop = (
        "no auto-sync at the wake, so 8.4's stop was not tried"
        if again is None
        else "the box started again on the same link after 8.4's stop: R3's once per link is needed"
        if again
        else "8.4's stop holds: no new sync on the same link"
    )
    off = (
        "with linkAutoSync 0 no sync at the wake: 8.4's backstop matters only while the setting is on (W2, N4)"
        if t0 is None
        else "a sync at the wake even with linkAutoSync 0: 8.4's stop is needed everywhere"
    )
    result["decision"] = "%s; %s" % (stop, off)
    result.update(tr.record())
    return result


def am6(run, opts):
    """AM6, with the owner (the room): Room off; power save on the away input; the wake; the wired input with
    no signal; then (a) nothing more, (b) the cure's sleep and wake there with no start (SR4), (c) at Room On
    the one-PUT start and the cure 10 s after it (SR0); Room On: a picture without a remedy (a, b)?"""
    tr, cfg = Trace(run), run.measure
    k, k2 = opts["wired"], opts["away"]
    result = {"runs": []}
    for v in opts.get("variant") or ("a", "b", "c"):
        m_room(tr, "AM6", "off:%s" % v, k, on=False, always=True)
        m_power_save_on(tr, k2)
        m_wake(tr)
        m_awake_on(tr, k)
        if v == "b":
            run.cure(k, wait=False, trace=tr)
        run.prompt(
            "AM6",
            "on:%s" % v,
            "Turn the room ON now (the receiver on, playing what %s shows); the probe watches %s for %.0f s."
            % (k, k, cfg["room_s"]),
        )
        entry = {"variant": v, "cured": False}
        if v == "c":
            start = tr.put(
                {"hdmiSource": k, "mode": MEASURE_MODE, "syncActive": True}, what="the one-PUT start at Room On"
            )
            t, _ = tr.until(_shows(k), cfg["at_risk_s"])
            entry["picture_at"] = None if t is None else round(t - start, 2)
            if t is None:
                seen = run.cure(k, start=MEASURE_MODE, trace=tr)
                entry.update(cured=True, cure=seen, picture=bool(seen["picture"]))
                if seen["picture"]:
                    entry["picture_at"] = round(seen["at"] + seen["picture_at"] - start, 2)
                run.v.check(
                    "SB138",
                    seen["picture"],
                    "the cure during the receiver's boot gives %s a picture" % k,
                    "no picture within %.0f s of its start" % run.cure_cfg["wait_s"],
                )
            else:
                entry["picture"] = True
        else:
            on = tr.now()
            t, _ = tr.until(_shows(k), cfg["room_s"])
            entry["picture"] = t is not None
            entry["picture_at"] = None if t is None else round(t - on, 2)
            rule, want, text = (
                ("SB132", False, "a box that woke on %s and moved to %s with no signal stays dark at Room On" % (k2, k))
                if v == "a"
                else ("SB135", True, "a box that slept and woke on %s with no signal links when the signal comes" % k)
            )
            run.v.check(rule, entry["picture"] is want, text, "a picture %s" % _secs(entry["picture_at"]))
        entry["text"] = "(%s) %s%s" % (
            v,
            "a picture %s after Room On" % _secs(entry["picture_at"]) if entry["picture"] else "no picture",
            ", after the cure" if entry["cured"] else "",
        )
        result["runs"].append(entry)
    by = {r["variant"]: r for r in result["runs"]}
    lines = []
    if "a" in by:
        lines.append(
            "(a) %s" % ("a box at risk links later by itself" if by["a"]["picture"] else "a box at risk stays dark")
        )
    if "b" in by:
        sr4 = "works: seat.SEAT_AT_REST may be true (with AM30)"
        lines.append("(b) SR4 %s" % (sr4 if by["b"]["picture"] else "gives no picture: seat.SEAT_AT_REST stays false"))
    if "c" in by:
        lines.append(
            "(c) SR0's cure during the receiver's boot %s" % ("gives the picture" if by["c"]["picture"] else "fails")
        )
    result["decision"] = "; ".join(lines)
    result.update(tr.record())
    return result


def am8(run, opts):
    """AM8: inactivePowersave 1, the box in passthrough on the wired input: once with the receiver off, once
    with the input linked; does it sleep at about 60 s (SB77, SB129)? The first value back at once."""
    tr, cfg = Trace(run), run.measure
    k = opts["wired"]
    first = dig(tr.read(), "behavior.inactivePowersave")
    if not isinstance(first, int):
        raise Precondition("this box has no inactivePowersave")
    result = {"runs": []}
    for v in opts.get("variant") or ("off", "linked"):
        m_room(tr, "AM8", v, k, on=v == "linked")
        st = m_stop(tr)
        solo = dig(st, "behavior.soloMode") == 1
        any_linked = any(dig(st, "hdmi.%s.status" % p) == "linked" for p in inputs_of(st))
        expect = not any_linked or (not solo and dig(st, "hdmi.output.status") != "linked")
        t = tr.put({"inactivePowersave": 1}, "/behavior", what="inactivePowersave 1")
        slept, _ = tr.until(is_asleep, cfg["idle_s"])
        tr.put({"inactivePowersave": first}, "/behavior", what="inactivePowersave %d again" % first)
        if slept is not None:
            m_wake(tr)
        after = None if slept is None else round(slept - t, 2)
        where = "the receiver off" if v == "off" else "the input linked"
        said = "a sleep" if expect else "no sleep"
        for rule in ("SB77",) + (("SB129",) if solo else ()):
            run.v.check(
                rule,
                (slept is not None) == expect,
                "inactivePowersave 1 in passthrough on %s, %s: %s within %.0f s" % (k, where, said, cfg["idle_s"]),
                "a sleep %s after the write" % _secs(after),
            )
        seen = "a sleep %s after the write" % _secs(after) if after is not None else "no sleep"
        text = "%s: %s (SB77 says %s)" % (v, seen, said)
        result["runs"].append({"variant": v, "slept_s": after, "expected": expect, "solo": solo, "text": text})
    slept = [r for r in result["runs"] if r["slept_s"] is not None]
    result["decision"] = (
        "a drifted idle timer sleeps the box %s here: AC65's re-assertion at the next read covers it"
        % ", ".join("%s after %s" % (r["variant"], _secs(r["slept_s"])) for r in slept)
        if slept
        else "the idle timer at 1 minute did not sleep the box: a drifted timer costs nothing before the next read"
    )
    result.update(tr.record())
    return result


def am13(run, opts):
    """AM13's box half: the box-wide keys at 0 (the probe's own write), the owner's restart from the Hue
    app, then mode, input and behavior: did the 0 values persist?"""
    tr, cfg = Trace(run), run.measure
    st = tr.read() or {}
    keys = [key for key in BOX_WIDE if isinstance(dig(st, "behavior.%s" % key), int)]
    if not keys:
        raise Precondition("this box has none of the box-wide keys")
    tr.put({key: 0 for key in keys}, "/behavior", what="the box-wide keys at 0")
    t, st = tr.until(lambda s: all(dig(s, "behavior.%s" % key) == 0 for key in keys), cfg["readback_s"])
    if t is None:
        raise Precondition("the box-wide keys did not read 0")
    before = {"mode": mode_of(st), "source": dig(st, "execution.hdmiSource")}
    how, silence = await_restart(
        run, "AM13", "Restart the box from the Hue Sync app now (Settings, the box, Restart).", cfg["restart_s"]
    )
    if how != "back":
        raise Precondition(
            "the box kept answering for %.0f s" % silence if how == "kept" else "no answer within %.0f s" % silence
        )
    t, st = tr.until(lambda s: isinstance(s, dict), cfg["readback_s"] + run.cure_cfg["step_s"])
    if st is None:
        raise Precondition("the probe's token is refused after the restart")
    kept = {key: dig(st, "behavior.%s" % key) for key in keys}
    persisted = all(value == 0 for value in kept.values())
    after = {"mode": mode_of(st), "source": dig(st, "execution.hdmiSource")}
    run.v.check(
        "SB120",
        persisted,
        "after a restart (%.0f s of silence) the box-wide keys written at 0 still read 0" % silence,
        "they read %s" % kept,
    )
    text = "the restart: %.0f s of silence; %s on %s before, %s on %s after; behavior %s" % (
        silence, before["mode"], before["source"], after["mode"], after["source"],
        "kept at 0" if persisted else "reset: %s" % kept,
    )  # fmt: skip
    result = {"silence_s": round(silence, 1), "before": before, "after": after, "kept": kept}
    result.update(persisted=persisted, runs=[{"text": text}])
    result["decision"] = (
        "the box keeps its settings across a restart: AC65's re-assertion is for the Hue app, not for restarts"
        if persisted
        else "a restart resets %s: the first reads after every restart write them again (AC9, AC65)"
        % ", ".join(key for key, value in kept.items() if value != 0)
    )
    result.update(tr.record())
    return result


# step -> (what, who, the rules its verdicts go to, the variants it takes, the function)
MEASURE_STEPS = {
    "AM6": (
        "Room off and on around a wake elsewhere: (a) nothing, (b) the sleep and wake on the wired input (SR4), "
        "(c) the start at Room On and the cure 10 s after it (SR0)",
        "the owner (the room) and the probe",
        ("SB132", "SB135", "SB138"),
        ("a", "b", "c"),
        am6,
    ),
    "AM8": (
        "inactivePowersave at 1 minute on the wired input: with the receiver off, and with the input linked",
        "the probe (the owner for the receiver)",
        ("SB77", "SB129"),
        ("off", "linked"),
        am8,
    ),
    "AM13": (
        "the box-wide keys at 0 across the owner's restart from the Hue app (AM13's box half)",
        "the owner (the restart) and the probe",
        ("SB120",),
        (),
        am13,
    ),
    "AM24": (
        "each box-wide key written, read back for 5 s with mode and input watched, then back",
        "the probe",
        ("SB60", "SB61", "SB62", "SB63"),
        (),
        am24,
    ),
    "AM25": ("each per-input key alone: is a partial inputN object merged?", "the probe", ("SB60",), (), am25),
    "AM30": (
        "SR3: a wake elsewhere, the wired input for one read, then at once the cure; a picture? Twice",
        "the probe (the receiver playing)",
        ("SB135",),
        (),
        am30,
    ),
    "AM31": (
        "auto-sync at a wake with linkAutoSync 1, 8.4's stop, then linkAutoSync 0",
        "the probe (the source playing)",
        ("SB73", "SB139"),
        (),
        am31,
    ),
    "AM32": (
        "the cure under linkAutoSync 0 with the asleep read, twice after the one-PUT start, once on AF17's route",
        "the probe (the receiver playing)",
        ("SB132", "SB138", "SB140"),
        (),
        am32,
    ),
}


def normalise_step(value):
    """--step's AM<n>: "am24", "24" and "AM24" alike; ProbeError for a step that is not one of MEASURE_STEPS."""
    digits = re.sub(r"^(?i:am)", "", str(value or "").strip())
    step = "AM%d" % int(digits) if digits.isdigit() else str(value)
    if step not in MEASURE_STEPS:
        raise ProbeError("no measurement %s (have %s)" % (value, ", ".join(MEASURE_STEPS)))
    return step


def save_measure(out_dir, step, result, redactor):
    """measure.json: {"version": 1, "steps": {AMn: the step's result, redacted, with its time}}."""
    path = os.path.join(out_dir, "measure.json")
    data = _read_json(path, {"version": 1, "steps": {}})
    data.setdefault("steps", {})[step] = redactor.json(dict(result or {}, time=iso_now()))
    _write_json(path, data)
    return path


def write_measure_report(out_dir):
    """measure-report.md from measure.json: per step what ran, each run's line and the decision. Its path
    and the decision lines to print."""
    steps = _read_json(os.path.join(out_dir, "measure.json"), {}).get("steps") or {}
    lines = [
        "# Sync box measurements (#602)",
        "",
        "The opt-in steps of `docs/syncbox-awake-design.md` section 14, run by `tools/fakebox/conformance.py "
        "measure`. Every address, id, name and token is replaced by a placeholder.",
        "",
    ]
    printout = []
    for step in sorted(steps, key=lambda s: int(s[2:]) if s[2:].isdigit() else 0):
        r = steps[step]
        what = MEASURE_STEPS.get(step, ("",))[0]
        lines += ["## %s: %s" % (step, what), "", "- Run: %s" % r.get("time")]
        if r.get("skipped"):
            lines.append("- Not done: %s" % r["skipped"])
        lines += ["- %s" % run_.get("text") for run_ in r.get("runs") or () if run_.get("text")]
        if r.get("decision"):
            lines.append("- **Decides:** %s" % r["decision"])
            printout.append("%s: %s" % (step, r["decision"]))
        lines.append("")
    path = os.path.join(out_dir, "measure-report.md")
    os.makedirs(out_dir, exist_ok=True)
    with open(path, "w", encoding="utf-8") as handle:
        handle.write("\n".join(lines))
    return path, printout


# -- the report ---------------------------------------------------------------------------------------


def behaviour_rules(path=BEHAVIOUR):
    """[(rule, assumed)] in the document's order."""
    try:
        with open(path, encoding="utf-8") as handle:
            text = handle.read()
    except FileNotFoundError:
        return []
    out = []
    for match in re.finditer(r"^- \*\*(SB\d+)\*\* (.*?)(?=^- \*\*SB|^#|\Z)", text, re.S | re.M):
        out.append((match.group(1), "assumed" in match.group(2)))
    return out


def merge_hands(out_dir, verdicts, source):
    """Replace `source`'s entries in hands.json with these (rule -> entries)."""
    path = os.path.join(out_dir, "hands.json")
    data = _read_json(path, {"version": 1, "verdicts": {}})
    for rule in list(data["verdicts"]):
        data["verdicts"][rule] = [e for e in data["verdicts"][rule] if e.get("source") != source]
        if not data["verdicts"][rule]:
            del data["verdicts"][rule]
    for rule, entries in verdicts.items():
        for entry in entries:
            data["verdicts"].setdefault(rule, []).append(dict(entry, source=source, time=iso_now()))
    _write_json(path, data)
    return data


def merge_step(out_dir, items, step):
    """Merge one hands-on step's verdicts. Step 6's carry the source of their phase ("hands step 6 visit1"),
    so a later phase never replaces an earlier one's."""
    sources = {}
    for rule, entries in items.items():
        for entry in entries:
            source = entry.get("source") or "hands step %d" % step
            sources.setdefault(source, {}).setdefault(rule, []).append(entry)
    for source in sources or {"hands step %d" % step: {}}:
        merge_hands(out_dir, sources.get(source, {}), source)


def write_report(out_dir, report_path=None):
    """report.md from run.json and hands.json; returns its path and the per-rule verdicts."""
    run = _read_json(os.path.join(out_dir, "run.json"), {})
    hands = _read_json(os.path.join(out_dir, "hands.json"), {}).get("verdicts", {})
    entries = {}
    for rule, items in (run.get("verdicts") or {}).items():
        entries.setdefault(rule, []).extend(items)
    for rule, items in hands.items():
        entries.setdefault(rule, []).extend(items)
    rules = behaviour_rules() or [(r, False) for r in sorted(entries, key=lambda r: int(r[2:]))]
    steps = {}
    for step, (_, _, step_rules, _, _) in MEASURE_STEPS.items():
        for rule in step_rules:
            steps.setdefault(rule, []).append(step)
    measured = {r: "an opt-in measurement (#602): measure --step %s" % " or ".join(s) for r, s in steps.items()}
    final = {}
    lines = [
        "# Sync box conformance (#547)",
        "",
        "The rules of `docs/syncbox-behaviour.md` against a real box: `tools/fakebox/conformance.py`.",
        "Every address, id, name and token is replaced by a placeholder.",
        "",
    ]
    meta = run.get("meta") or {}
    if meta:
        lines += [
            "- Box: %s, firmware %s, API level %s" % (meta.get("model"), meta.get("firmware"), meta.get("apiLevel")),
            "- Run: %s, %s requests in %.0f s%s"
            % (
                meta.get("time"),
                meta.get("requests"),
                meta.get("seconds", 0),
                ", only %s" % " ".join(meta["only"]) if meta.get("only") else "",
            ),
            "- Restore: %s" % (meta.get("restore") or "complete, checked by reading the box again"),
            "",
        ]
    counts = {}
    rows = []
    for rule, assumed in rules:
        items = entries.get(rule, [])
        verdict = combine(items)
        if verdict == "not checked" and not items:
            why = HANDS.get(rule) or NOT_PROBED.get(rule) or measured.get(rule) or "no check (shown by its sources)"
            items = [{"verdict": "not checked", "detail": why, "source": "-"}]
        final[rule] = verdict
        counts[verdict] = counts.get(verdict, 0) + 1
        wanted = [e for e in items if e["verdict"] == verdict] or items
        sources = sorted({e.get("source", "run") for e in wanted})
        detail = "; ".join(dict.fromkeys(e["detail"] for e in wanted))
        detail = detail if len(detail) <= 400 else detail[:400] + "..."
        rows.append(
            "| %s | %s | %s | %s | %s |"
            % (rule, "yes" if assumed else "", verdict, ", ".join(sources), detail.replace("|", "\\|"))
        )
    lines += ["%s: %s" % ("Verdicts", ", ".join("%d %s" % (n, k) for k, n in sorted(counts.items()))), ""]
    lines += ["| Rule | Assumed | Verdict | From | Detail |", "| --- | --- | --- | --- | --- |"] + rows + [""]
    path = report_path or os.path.join(out_dir, "report.md")
    os.makedirs(os.path.dirname(os.path.abspath(path)), exist_ok=True)
    with open(path, "w", encoding="utf-8") as handle:
        handle.write("\n".join(lines))
    return path, final


# -- the commands -------------------------------------------------------------------------------------


def register(
    client,
    store,
    *,
    twice=False,
    wait_s=REGISTER_WAIT_S,
    every_s=REGISTER_EVERY_S,
    log=print,
    on_wait=None,
    out_dir=DEFAULT_OUT,
):
    """`register`: the identity first, then POST /registrations until the button is pressed (once, or twice
    with --twice). Returns the box id."""
    run = Run(client, None, out_dir=out_dir, log=log)
    box_id = run.identify(require_registration=False)
    entry = store.box(box_id) or {}
    others = [b for b in store.boxes() if b != box_id]
    if others:
        log("probe.json also holds %d other box(es); this one is added" % len(others))
    if entry.get("token"):
        answer = client.request("GET", "/registrations", token=entry["token"])
        if answer.status == 200:
            if not twice or entry.get("second"):
                log("the probe is registered with this box already (forget first to register again)")
                return box_id
        else:
            log("the stored registration is refused (%s): registering again" % run.show(answer))
            entry = {}
    verdicts = Verdicts(run.redactor, source="hands step 1", log=run._log)
    wanted = ["first", "second"] if twice else ["first"]
    if entry.get("token"):
        wanted = ["second"]
    for which in wanted:
        log(
            ">>> Hold the box's button about 3 seconds, until its LED blinks green%s (the probe tries for %.0f s)."
            % (" (the second press: the same names again)" if which == "second" else "", wait_s)
        )
        if on_wait:
            on_wait(which)
        body = {"appName": APP_NAME, "instanceName": INSTANCE_NAME}
        start, answer = client.clock(), None
        while True:
            answer = client.request("POST", "/registrations", body=body)
            if answer.status == 200 or answer.code != 16 or client.clock() - start >= wait_s:
                break
            client.sleep(every_s)
        if answer.status != 200 or not isinstance(answer.body, dict) or not answer.body.get("accessToken"):
            raise ProbeError("no registration: %s" % run.show(answer))
        token, reg_id = answer.body["accessToken"], str(answer.body.get("registrationId"))
        run.redactor.secret(token)
        record = {"registration": reg_id, "token": token}
        if which == "first":
            entry = dict(record, created=iso_now())
        else:
            entry["second"] = record
        store.put(box_id, entry)
        log("registered (%s registration %s); the token is in %s" % (which, reg_id, store.path))
        again = client.request("POST", "/registrations", body=body)
        if again.status == 200 and isinstance(again.body, dict) and again.body.get("accessToken"):
            verdicts.contra("SB82", "one press made two registrations")
            run.own_ids.add(str(again.body.get("registrationId")))
            client.request(
                "DELETE", "/registrations/%s" % again.body.get("registrationId"), token=again.body["accessToken"]
            )
        else:
            verdicts.check(
                "SB82",
                again.status == 400 and again.code == 16,
                "a second POST right after the %s registration → 16: one per press" % which,
                run.show(again),
            )
    merge_hands(out_dir, verdicts.items, "hands step 1")
    write_report(out_dir)
    return box_id


def forget(client, store, *, log=print, out_dir=DEFAULT_OUT, discard_pending=False):
    """`forget`: put the box back from a pending restore (13.0), then DELETE the probe's registrations (each
    with its own token) and its probe.json entry. A pending restore that does not bring the box back stops
    it (the token is the only way back), unless --discard-pending says the owner will look at the box."""
    run = Run(client, store, out_dir=out_dir, log=log)
    box_id = run.identify(require_registration=False)
    entry = store.box(box_id)
    if not entry:
        log("the probe holds no registration for this box")
        return 0
    if discard_pending:
        if run.pending_file and os.path.exists(run.pending_file):
            run.clear_pending()
            log("the pending restore is discarded")
    elif entry.get("token") and run.pending_file and os.path.exists(run.pending_file):
        run.use_registration(entry)
        try:
            run.apply_pending()
        except ProbeError as error:
            log("forget: %s" % error)
            return 1
    for record in [entry.get("second"), entry]:
        if isinstance(record, dict) and record.get("token"):
            run.redactor.secret(record["token"])
            answer = client.request("DELETE", "/registrations/%s" % record.get("registration"), token=record["token"])
            log("registration %s: %s" % (record.get("registration"), run.show(answer)))
    store.put(box_id, None)
    log("removed this box from %s" % store.path)
    return 0


def run_probe(client, store, *, only=None, out_dir=DEFAULT_OUT, report=None, log=print, **options):
    """`run`: identity, snapshot, checks, restore, report. Returns (exit code, {rule: verdict}, Run)."""
    run = Run(client, store, out_dir=out_dir, log=log, **options)
    run.identify()
    run.apply_pending()
    snapshot = run.begin()
    run.save_pending()
    run._log(
        "snapshot taken: %s on %s, %d inputs, %d areas; the lights will change while it runs"
        % (mode_of(snapshot), dig(snapshot, "execution.hdmiSource"), len(run.inputs), len(run.areas))
    )
    restore, code = None, 0
    with orderly_signals():
        try:
            run.run_checks(only)
        except KeyboardInterrupt:
            code = 130
            client.close()
            run._log("interrupted: restoring")
        finally:
            diffs = run.restore_all()
            if not diffs:
                run.clear_pending()
            restore = None if not diffs else "INCOMPLETE: " + "; ".join("%s %s → %s" % d for d in diffs)
            run._log("restore %s" % ("checked: the box reads as before" if not diffs else run.redactor.text(restore)))
            run.finish_invariants()
            run.sample("end", run.read())
            run.save_fixtures()
            only_rules = sorted(set(only or ()), key=lambda r: int(r[2:]) if r[2:].isdigit() else 0)
            meta = {
                "model": run.model,
                "firmware": dig(snapshot, "device.firmwareVersion"),
                "apiLevel": run.level,
                "time": iso_now(),
                "requests": client.count,
                "seconds": round(client.clock() - run.started, 1),
                "only": only_rules,
                "restore": run.redactor.text(restore) if restore else None,
            }
            verdicts = run.v.items
            if only:
                verdicts = {r: e for r, e in verdicts.items() if r in set(only)}
            _write_json(os.path.join(out_dir, "run.json"), {"version": 1, "meta": meta, "verdicts": verdicts})
            path, final = write_report(out_dir, report)
            run._log("report: %s" % path)
    if restore and code == 0:
        code = 1
    return code, final, run


def hands_probe(
    client,
    store,
    step,
    *,
    given=None,
    out_dir=DEFAULT_OUT,
    log=print,
    on_wait=None,
    register_wait_s=REGISTER_WAIT_S,
    register_every_s=REGISTER_EVERY_S,
    **options,
):
    """`hands --step N`: one hands-on step. Returns (exit code, {rule: [entries]}, Run). Step 6 is the one
    that registers the probe itself when probe.json holds no registration for this box: the contract's one
    button press (13.2); the other steps ask for `register` first."""
    if step not in HANDS_FNS:
        raise ProbeError("hands-on steps are 2 to 6 here; step 1 is `register --twice`")
    if step == 6:
        register(
            client, store, wait_s=register_wait_s, every_s=register_every_s, log=log, on_wait=on_wait, out_dir=out_dir
        )
    run = Run(client, store, out_dir=out_dir, log=log, **options)
    run.v.source = "hands step %d" % step
    run.identify()
    run.apply_pending()
    run.begin()
    run.save_pending()
    run._log("hands-on step %d: %s" % (step, HANDS_STEPS[step][0]))
    code = 0
    with orderly_signals():
        try:
            HANDS_FNS[step](run, given)
        except Precondition as error:
            run._log("step %d could not be set up: %s" % (step, error))
            code = 1
        except KeyboardInterrupt:
            code = 130
            client.close()
            run._log("interrupted: restoring")
        finally:
            diffs = run.restore_all()
            if diffs:
                run._log("restore INCOMPLETE: %s" % run.redactor.text("; ".join("%s %s → %s" % d for d in diffs)))
                code = code or 1
            else:
                run._log("restore checked: the box reads as before")
                run.clear_pending()
            merge_step(out_dir, run.v.items, step)
            path, _ = write_report(out_dir)
            run._log("report: %s" % path)
    return code, run.v.items, run


def measure_probe(
    client, store, step, *, wired=None, away=None, variant=None, out_dir=DEFAULT_OUT, log=print, **options
):
    """`measure --step AMn`: one opt-in measurement of #602 (MEASURE_STEPS). Identity, the pending restore, the
    snapshot, the step, then the restore (the box awake on its wired input with a picture). Returns (exit
    code, the step's result, Run)."""
    step = normalise_step(step)
    what, who, _, variants, fn = MEASURE_STEPS[step]
    if variant is not None and variant not in variants:
        raise ProbeError(
            "%s takes %s" % (step, "the variants %s" % ", ".join(variants) if variants else "no --variant")
        )
    run = Run(client, store, out_dir=out_dir, log=log, wired=wired, **options)
    run.v.source = "measure %s" % step
    run.identify()
    run.apply_pending()
    run.begin()
    k = run.wired
    if k not in run.inputs:
        raise ProbeError("no wired input %s on this box (it has %s)" % (k, ", ".join(run.inputs)))
    if away is not None and (away not in run.inputs or away == k):
        raise ProbeError("--away names another input of this box than %s (it has %s)" % (k, ", ".join(run.inputs)))
    opts = {"wired": k, "away": away or run.other_input(k), "variant": (variant,) if variant else None}
    if opts["away"] is None and step in ("AM6", "AM25", "AM30", "AM32"):
        raise ProbeError("%s needs a second input: this box has one" % step)
    run.save_pending()
    run._log("measurement %s (%s): %s; the wired input %s, the other %s" % (step, who, what, k, opts["away"]))
    code, result = 0, None
    with orderly_signals():
        try:
            result = fn(run, opts)
            run._log("%s: %s" % (step, result.get("decision")))
        except Precondition as error:
            run._log("%s could not be done: %s" % (step, error))
            result, code = {"skipped": str(error)}, 1
        except KeyboardInterrupt:
            code = 130
            client.close()
            run._log("interrupted: restoring")
            result = {"skipped": "interrupted"}
        finally:
            diffs = run.restore_all()
            if diffs:
                run._log("restore INCOMPLETE: %s" % run.redactor.text("; ".join("%s %s → %s" % d for d in diffs)))
                code = code or 1
            else:
                run._log("restore checked: the box reads as before, awake on %s" % k)
                run.clear_pending()
            if result is not None:
                save_measure(out_dir, step, result, run.redactor)
            merge_hands(out_dir, run.v.items, run.v.source)
            write_report(out_dir)
            path, _ = write_measure_report(out_dir)
            run._log("report: %s" % path)
    return code, result, run


def normalise_only(values):
    """--only's rules as SB<n>: "sb42", "42" and "SB42" alike; None when not given."""
    if not values:
        return None
    out = []
    for value in values:
        for part in re.split(r"[,\s]+", str(value)):
            digits = re.sub(r"^(?i:sb)", "", part)
            if digits.isdigit():
                out.append("SB%d" % int(digits))
            elif part:
                raise ProbeError("--only takes rules like SB42, not %r" % part)
    return out


def build_parser():
    parser = argparse.ArgumentParser(
        prog="conformance.py",
        description="Check docs/syncbox-behaviour.md's rules against a real Hue Play HDMI Sync Box (#547). "
        "VISIBLE CHANGES: run and hands switch the box between powersave, passthrough and the sync modes, inputs "
        "and areas, so the lights and the TV picture change while they run (another entertainment area's lights may "
        "sync for a moment); everything is put back at the end and checked.",
    )
    sub = parser.add_subparsers(dest="cmd", required=True)

    def common(p, address=True):
        if address:
            p.add_argument("--address", required=True, help="the box's address (host or host:port)")
            p.add_argument("--port", type=int, default=None, help="the box's port (default 443)")
        tests = p.add_argument_group("test options (the Python fake box)")
        tests.add_argument("--cafile", default=DEFAULT_CAFILE, help="the root to trust (default the box's pinned root)")
        tests.add_argument("--probe-file", default=DEFAULT_PROBE_FILE, help="where the tokens are kept")
        tests.add_argument(
            "--out", default=DEFAULT_OUT, help="report, fixtures and verdicts (default build/conformance)"
        )
        tests.add_argument("--pace-ms", type=int, default=int(PACE_S * 1000), help="the least time between requests")

    p = sub.add_parser("register", help="register the probe while the owner presses the box's button")
    p.add_argument("--twice", action="store_true", help="then wait for a second press (SB85, SB86)")
    p.add_argument("--wait", type=float, default=REGISTER_WAIT_S, help="seconds to wait for each press")
    common(p)
    wired_help = "the box's wired input, where the restore leaves it awake (default the one it is on at the start)"
    p = sub.add_parser("run", help="every check that needs no hands (the lights change while it runs)")
    p.add_argument("--only", nargs="+", metavar="SB", help="only the checks of these rules")
    p.add_argument("--report", help="the report's path (default <out>/report.md)")
    p.add_argument("--budget", type=float, default=BUDGET_S, help="seconds after which no check starts")
    p.add_argument("--wired", metavar="inputN", help=wired_help)
    common(p)
    p = sub.add_parser("hands", help="one hands-on step (2 to 6): set up, say what to do, read the box")
    p.add_argument("--step", type=int, help="the step")
    p.add_argument("--list", action="store_true", help="list the steps")
    p.add_argument("--input", help="the input of the source for steps 2, 3 and 6 (default the one that reads linked)")
    p.add_argument("--wait", type=float, default=HANDS_WAIT_S, help="seconds to wait for each action")
    p.add_argument("--wired", metavar="inputN", help=wired_help)
    p.add_argument("--address", help="the box's address (host or host:port)")
    p.add_argument("--port", type=int, default=None, help="the box's port (default 443)")
    six = p.add_argument_group("step 6, the resync probe (docs/syncbox-resync-design.md 13)")
    six.add_argument("--phase", choices=PHASES, default="all", help="no-hands (phase 0 and H), visit1, visit2 or all")
    six.add_argument("--window", type=float, default=RESYNC_DEFAULTS["window_s"], help="seconds per trigger")
    six.add_argument("--bridge-key-file", help="a 0600 file outside the repository holding a Hue application key")
    six.add_argument("--bridge-address", help="the bridge's address (default: the one the box reports)")
    six.add_argument("--bridge-port", type=int, default=None, help="the bridge's port (default 443)")
    six.add_argument("--bridge-id", help="pin the bridge's id (the certificate's common name)")
    six.add_argument("--bridge-cafile", help="the root to trust for the bridge (a test option; default its bundle)")
    common(p, address=False)
    p = sub.add_parser(
        "measure", help="one opt-in measurement of #602 (docs/syncbox-awake-design.md 14): set up, read, restore"
    )
    p.add_argument("--step", help="the measurement (AM6, AM8, AM13, AM24, AM25, AM30, AM31, AM32)")
    p.add_argument("--list", action="store_true", help="list the measurements")
    p.add_argument("--wired", metavar="inputN", help="the wired input, B (default the one the box is on)")
    p.add_argument("--away", metavar="inputN", help="the other input, A ('input 2' of the runs; default the next)")
    p.add_argument("--variant", help="AM6: a, b or c; AM8: off or linked (default every variant)")
    p.add_argument("--wait", type=float, default=HANDS_WAIT_S, help="seconds to wait for each of the owner's actions")
    p.add_argument("--address", help="the box's address (host or host:port)")
    p.add_argument("--port", type=int, default=None, help="the box's port (default 443)")
    common(p, address=False)
    p = sub.add_parser("forget", help="put the box back from a pending restore, then delete the probe's registrations")
    p.add_argument("--discard-pending", action="store_true", help="drop a pending restore that cannot be applied")
    common(p)
    p = sub.add_parser("report", help="write the report again")
    p.add_argument("--report", help="the report's path (default <out>/report.md)")
    p.add_argument("--out", default=DEFAULT_OUT, help="report, fixtures and verdicts (default build/conformance)")
    return parser


def main(argv=None):
    args = build_parser().parse_args(argv)

    def log(text):
        print(text, flush=True)

    if args.cmd == "report":
        path, final = write_report(args.out, args.report)
        counts = {}
        for verdict in final.values():
            counts[verdict] = counts.get(verdict, 0) + 1
        log("%s: %s" % (path, ", ".join("%d %s" % (n, k) for k, n in sorted(counts.items()))))
        _, printout = write_resync_report(args.out)
        for line in printout:
            log(line)
        if os.path.exists(os.path.join(args.out, "measure.json")):
            for line in write_measure_report(args.out)[1]:
                log(line)
        return 0
    if args.cmd == "hands" and (args.list or not args.step):
        for n, (action, command, rules) in sorted(HANDS_STEPS.items()):
            log("%d. %s  [%s; settles %s]" % (n, action, command, " ".join(rules)))
        return 0 if args.list else 2
    if args.cmd == "measure" and (args.list or not args.step):
        for step, (what, who, rules, variants, _) in MEASURE_STEPS.items():
            log(
                "%s. %s  [%s; %s%s]"
                % (step, what, who, " ".join(rules), "; --variant %s" % "|".join(variants) if variants else "")
            )
        return 0 if args.list else 2
    if not getattr(args, "address", None):
        log("conformance.py: --address is needed")
        return 2
    host, port = split_address(args.address, args.port)
    try:
        client = BoxClient(host, port, cafile=args.cafile, pace_s=max(0, args.pace_ms) / 1000.0)
        store = Store(args.probe_file)
        if args.cmd == "register":
            register(client, store, twice=args.twice, wait_s=args.wait, log=log, out_dir=args.out)
            return 0
        if args.cmd == "forget":
            return forget(client, store, log=log, out_dir=args.out, discard_pending=args.discard_pending)
        if args.cmd == "run":
            code, final, _ = run_probe(
                client,
                store,
                only=normalise_only(args.only),
                out_dir=args.out,
                report=args.report,
                log=log,
                budget_s=args.budget,
                address=host,
                wired=args.wired,
            )
            counts = {}
            for verdict in final.values():
                counts[verdict] = counts.get(verdict, 0) + 1
            log("verdicts: %s" % ", ".join("%d %s" % (n, k) for k, n in sorted(counts.items())))
            return code
        if args.cmd == "measure":
            code, _, _ = measure_probe(
                client, store, args.step, wired=args.wired, away=args.away, variant=args.variant, out_dir=args.out,
                log=log, hands_wait_s=args.wait, address=host,
            )  # fmt: skip
            return code
        options = {}
        if args.step == 6:
            options = {
                "phase": args.phase,
                "resync": {"window_s": args.window},
                "bridge": {
                    "key_file": args.bridge_key_file, "address": args.bridge_address, "port": args.bridge_port,
                    "bridge_id": args.bridge_id, "cafile": args.bridge_cafile,
                } if args.bridge_key_file else None,
            }  # fmt: skip
        code, _, _ = hands_probe(
            client, store, args.step, given=args.input, out_dir=args.out, log=log, hands_wait_s=args.wait,
            address=host, wired=args.wired, **options,
        )  # fmt: skip
        return code
    except ProbeError as error:
        print("conformance.py: %s" % error, file=sys.stderr)
        return 1
    except KeyboardInterrupt:
        return 130


if __name__ == "__main__":
    sys.exit(main())
