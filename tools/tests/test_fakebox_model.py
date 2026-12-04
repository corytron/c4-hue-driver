"""Unit tests for tools/fakebox/model.py: the fake sync box's state machine (#547).

The rules are docs/syncbox-behaviour.md's (SB<n>); tests/fixtures/syncbox_scenarios.json runs every one
of them through tools/tests/test_fakebox_scenarios.py. These tests cover the model's own API (fixtures,
clocks, paths, headers, bodies, registrations given at start, set/unset/get, status, history) and the
rules where an interaction is easy to get wrong (the order inside one PUT, 16 judged on the result,
auto-sync's moments, the powersave masking, levels after a firmware update). Pure: no network, no
files but the fixtures JSON.

Placeholders only: box 0A1B2C3D4E5F, bridge 001788fffe123abc, token TEST-TOKEN-NOT-REAL.

Run: python3 -m unittest discover -s tools/tests -p test_fakebox_model.py -v
"""

import copy
import json
import os
import sys
import unittest

TOOLS = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, TOOLS)

from fakebox import model  # noqa: E402

FIXTURES = model.load_fixtures()
TV = FIXTURES["AREA"]["tv"]
OFFICE = FIXTURES["AREA"]["office"]


def paired(name="HSB2", given=None, **options):
    """A box from a fixture (with `given` dotted paths set first), paired as registration 7."""
    state = copy.deepcopy(FIXTURES["state"][name])
    for path, value in (given or {}).items():
        node = state
        parts = path.split(".")
        for part in parts[:-1]:
            node = node[part]
        node[parts[-1]] = value
    box = model.Box(state, model.ManualClock(), fixtures=FIXTURES, **options)
    box.event("button")
    status, body = box.request("POST", "/registrations", {}, {"appName": "c4-hue", "instanceName": "Test"})
    assert status == 200, body
    return box, model.auth(body["accessToken"])


def put(box, headers, path, body):
    return box.request("PUT", path, headers, json.dumps(body))


class TestFixturesAndConstruction(unittest.TestCase):
    def test_every_fixture_model_builds_and_its_view_is_the_fixture(self):
        for name in FIXTURES["models"]:
            with self.subTest(model=name):
                box = model.Box(name, fixtures=FIXTURES)
                self.assertEqual(FIXTURES["state"][name], box.state())

    def test_a_name_the_fixtures_lack_is_refused(self):
        with self.assertRaises(ValueError):
            model.Box("HSB9", fixtures=FIXTURES)
        with self.assertRaises(ValueError):
            model.Box({"execution": {}})

    def test_the_fixture_is_copied_not_shared(self):
        state = copy.deepcopy(FIXTURES["state"]["HSB2"])
        box, headers = paired(given={})
        model.Box(state, fixtures=FIXTURES).set("execution.brightness", 7)
        self.assertEqual(100, state["execution"]["brightness"])
        self.assertEqual(100, box.get("execution.brightness"))
        del headers

    def test_box_id_and_address_options(self):
        box = model.Box("HSB2", box_id="0a1b2c3d4e60", address="10.0.2.151", fixtures=FIXTURES)
        self.assertEqual("0A1B2C3D4E60", box.box_id)
        status, device = box.request("GET", "/device")
        self.assertEqual(200, status)
        self.assertEqual("0A1B2C3D4E60", device["uniqueId"])
        self.assertEqual("10.0.2.151", device["ipAddress"])

    def test_unkeyed_device_is_the_fixtures_and_follows_a_rename(self):
        box = model.Box("HSB1", fixtures=FIXTURES)
        self.assertEqual((200, FIXTURES["device"]["HSB1"]), box.request("GET", "/api/v1/device"))
        box.event("rename", name="Cinema Box")
        self.assertEqual("Cinema Box", box.request("GET", "/device")[1]["name"])

    def test_a_device_override_answers_the_unkeyed_get(self):
        box = model.Box("HSB2", device=FIXTURES["device"]["HSC001"], fixtures=FIXTURES)
        self.assertEqual("HSC001", box.request("GET", "/device")[1]["deviceType"])

    def test_registrations_given_at_start_are_paired_and_never_listed_with_tokens(self):
        box = model.Box("HSB2", registrations={"7": model.TOKEN}, fixtures=FIXTURES)
        status, body = box.request("GET", "", model.auth(model.TOKEN))
        self.assertEqual(200, status)
        self.assertNotIn(model.TOKEN, json.dumps(body))
        self.assertEqual({"1", "7"}, set(body["registrations"]))
        self.assertEqual(["7"], box.status()["paired"])
        with self.assertRaises(ValueError):
            model.Box("HSB2", registrations={"7": ""}, fixtures=FIXTURES)

    def test_events_list(self):
        for name in ("button", "cec_active_source", "hotplug", "signal", "tv_standby", "usb_power_lost", "idle"):
            self.assertIn(name, model.EVENTS)
        for name in ("bridge", "rename", "app_deletes", "firmware", "reboot", "advance", "address"):
            self.assertIn(name, model.EVENTS)


class TestClocks(unittest.TestCase):
    def test_manual_clock(self):
        clock = model.ManualClock()
        self.assertEqual(0, clock.now())
        clock.advance(1500)
        self.assertEqual(1500, clock.now())

    def test_scaled_clock_runs_faster_and_takes_advance(self):
        ticks = iter([100.0, 102.0, 102.0])
        clock = model.ScaledClock(10, monotonic=lambda: next(ticks))
        self.assertAlmostEqual(20000.0, clock.now())
        clock.advance(500)
        self.assertAlmostEqual(20500.0, clock.now())
        with self.assertRaises(ValueError):
            model.ScaledClock(0)

    def test_the_pairing_window_and_the_restart_follow_the_clock(self):
        box = model.Box("HSB2", model.ManualClock(), fixtures=FIXTURES)
        box.event("button")
        self.assertTrue(box.status()["pairing_open"])
        box.event("advance", ms=4999)
        self.assertTrue(box.status()["pairing_open"])
        box.event("advance", ms=1)
        self.assertFalse(box.status()["pairing_open"])
        body = {"appName": "c4-hue", "instanceName": "Late"}
        self.assertEqual(16, box.request("POST", "/registrations", {}, body)[1]["code"])
        box.event("button", window=60)
        box.event("advance", ms=30000)
        self.assertEqual(200, box.request("POST", "/registrations", {}, body)[0])


class TestRequests(unittest.TestCase):
    def test_paths_with_and_without_the_api_prefix(self):
        box, headers = paired()
        self.assertEqual(box.request("GET", "/api/v1/execution", headers), box.request("GET", "/execution", headers))
        self.assertEqual(200, box.request("GET", "/api/v1", headers)[0])
        self.assertEqual(200, box.request("GET", "/api/v1/", headers)[0])
        self.assertEqual(200, box.request("GET", "/api/v1/hdmi/input1?x=1", headers)[0])
        self.assertEqual(404, box.request("GET", "/api/v2", headers)[0])
        self.assertEqual(404, box.request("GET", "/api/v1x", headers)[0])

    def test_headers_any_case_and_a_list_of_pairs(self):
        box, headers = paired()
        token = headers["Authorization"].split()[1]
        self.assertEqual(200, box.request("GET", "", {"authorization": "bearer " + token})[0])
        self.assertEqual(200, box.request("GET", "", [("AUTHORIZATION", "Bearer " + token)])[0])
        self.assertEqual(401, box.request("GET", "", {"Authorization": token})[0])
        self.assertEqual(401, box.request("GET", "/device", {"Authorization": "Bearer " + model.WRONG_TOKEN})[0])

    def test_bodies_as_text_bytes_or_objects(self):
        box, headers = paired()
        for body in ('{"brightness": 120}', b'{"brightness": 121}', {"brightness": 122}):
            self.assertEqual((200, {}), box.request("PUT", "/execution", headers, body))
        self.assertEqual(122, box.get("execution.brightness"))
        self.assertEqual(12, box.request("PUT", "/execution", headers, "{nope")[1]["code"])
        self.assertEqual(12, box.request("PUT", "/execution", headers, "[1]")[1]["code"])
        self.assertEqual(12, box.request("PUT", "/execution", headers, "5")[1]["code"])
        self.assertEqual(13, box.request("PUT", "/execution", headers, "{}")[1]["code"])

    def test_no_body_and_an_empty_list_are_an_empty_put(self):
        """As the Lua fake: R1 §2.6's empty PUT is 13, and an empty Lua table encodes as []."""
        box, headers = paired()
        for body in (None, "", "  ", b"", "[]", []):
            with self.subTest(body=body):
                self.assertEqual((400, 13), self._code(box.request("PUT", "/execution", headers, body)))
                self.assertEqual((400, 13), self._code(box.request("POST", "/registrations", {}, body)))
        self.assertEqual((400, 12), self._code(box.request("PUT", "/behavior", headers, [1])))
        self.assertEqual((400, 13), self._code(box.request("PUT", "/execution", headers, {"palette": "neutral"})))

    @staticmethod
    def _code(answer):
        return answer[0], answer[1]["code"]

    def test_error_bodies_are_the_fixtures(self):
        box, headers = paired()
        for name, (method, path, body) in {
            "unauthorized": ("GET", "/execution", None),
            "invalid_json": ("PUT", "/execution", "x"),
            "invalid_key": ("PUT", "/execution", "{}"),
            "invalid_value": ("PUT", "/execution", '{"brightness": 201}'),
            "not_found": ("GET", "/nothing", None),
        }.items():
            with self.subTest(error=name):
                status, answer = box.request(method, path, headers if name != "unauthorized" else {}, body)
                self.assertEqual(FIXTURES["error_status"][name], status)
                self.assertEqual(FIXTURES["error"][name], answer)

    def test_a_refused_put_changes_nothing(self):
        box, headers = paired()
        before = box.state()
        self.assertEqual(15, put(box, headers, "/execution", {"brightness": 50, "mode": "ambient"})[1]["code"])
        self.assertEqual(13, put(box, headers, "/execution", {"brightness": 300, "colour": 1})[1]["code"])
        after = box.state()
        for state in (before, after):
            state["registrations"]["7"].pop("lastUsed")
        self.assertEqual(before, after)

    def test_lastused_moves_with_each_keyed_request(self):
        box, headers = paired()
        box.event("advance", ms=60000)
        box.request("GET", "/hue", headers)
        self.assertEqual(60000, box.get("registrations.7.lastUsed"))
        self.assertEqual(0, box.get("registrations.7.created"))
        self.assertFalse(box.get("registrations.7.verified"))


class TestExecution(unittest.TestCase):
    def test_one_put_wakes_selects_and_syncs_in_that_inputs_mode(self):
        box, headers = paired("HSB2", given={"execution.mode": "powersave", "execution.syncActive": False})
        box.set("execution.hdmiActive", False)
        box.set("hue.connectionState", "connected")
        body = {"hdmiActive": True, "hdmiSource": "input2", "syncActive": True}
        self.assertEqual(200, put(box, headers, "/execution", body)[0])
        self.assertEqual("game", box.get("execution.mode"))
        self.assertEqual("input2", box.get("execution.hdmiSource"))
        self.assertTrue(box.get("execution.hdmiActive"))

    def test_mode_and_intensity_together_put_the_intensity_on_the_new_mode(self):
        box, headers = paired()
        put(box, headers, "/execution", {"mode": "game", "intensity": "subtle"})
        self.assertEqual("subtle", box.get("execution.game.intensity"))
        self.assertEqual("high", box.get("execution.video.intensity"))

    def test_mode_applies_before_syncactive(self):
        box, headers = paired()
        put(box, headers, "/execution", {"mode": "passthrough", "syncActive": True})
        self.assertEqual("video", box.get("execution.mode"))

    def test_sixteen_is_judged_on_the_result(self):
        box, headers = paired()
        put(box, headers, "/execution", {"syncActive": False})
        box.event("bridge", state="busy")
        self.assertEqual(16, put(box, headers, "/execution", {"brightness": 50, "syncActive": True})[1]["code"])
        self.assertEqual(100, box.get("execution.brightness"))
        # mode applies before syncActive (SB55): video then off is passthrough, which needs no stream
        self.assertEqual(200, put(box, headers, "/execution", {"mode": "video", "syncActive": False})[0])
        self.assertEqual("passthrough", box.get("execution.mode"))
        self.assertEqual("busy", box.get("hue.connectionState"))

    def test_choosing_the_area_in_the_same_put_clears_invalidgroup_first(self):
        box, headers = paired()
        put(box, headers, "/execution", {"syncActive": False})
        box.event("bridge", state="invalidgroup")
        self.assertEqual(200, put(box, headers, "/execution", {"hueTarget": OFFICE, "mode": "music"})[0])
        self.assertEqual("streaming", box.get("hue.connectionState"))
        self.assertTrue(box.get("hue.groups.%s.active" % OFFICE))

    def test_toggles_and_cycles(self):
        box, headers = paired()
        put(box, headers, "/execution", {"cycleSyncMode": "next"})
        self.assertEqual("music", box.get("execution.mode"))
        put(box, headers, "/execution", {"cycleSyncMode": "next"})
        self.assertEqual("game", box.get("execution.mode"))
        put(box, headers, "/execution", {"toggleSyncMode": "game"})
        self.assertEqual("passthrough", box.get("execution.mode"))
        put(box, headers, "/execution", {"toggleSyncActive": False})
        self.assertEqual("passthrough", box.get("execution.mode"))
        put(box, headers, "/execution", {"toggleHdmiActive": True})
        self.assertEqual("powersave", box.get("execution.mode"))
        put(box, headers, "/execution", {"cycleHdmiSource": "previous"})
        self.assertEqual("input4", box.get("execution.hdmiSource"))
        self.assertEqual("powersave", box.get("execution.mode"))
        put(box, headers, "/execution", {"cycleIntensity": "next"})
        self.assertEqual("subtle", box.get("execution.game.intensity"))

    def test_brightness_increment_is_clamped(self):
        box, headers = paired()
        put(box, headers, "/execution", {"brightness": 150, "incrementBrightness": 100})
        self.assertEqual(200, box.get("execution.brightness"))
        self.assertEqual(15, put(box, headers, "/execution", {"incrementBrightness": -201})[1]["code"])
        self.assertEqual(15, put(box, headers, "/execution", {"brightness": True})[1]["code"])

    def test_background_lighting_on_music_is_refused(self):
        box, headers = paired()
        put(box, headers, "/execution", {"mode": "music"})
        self.assertEqual(15, put(box, headers, "/execution", {"backgroundLighting": True})[1]["code"])
        self.assertEqual(200, put(box, headers, "/execution", {"video": {"backgroundLighting": True}})[0])
        self.assertTrue(box.get("execution.video.backgroundLighting"))
        self.assertEqual(13, put(box, headers, "/execution", {"music": {"colour": 1}})[1]["code"])

    def test_a_preset_runs_as_if_sent_in_the_same_put(self):
        presets = {"p1": {"name": "Movie", "execution": {"mode": "game", "brightness": 60}}}
        box, headers = paired(given={"presets": presets})
        box.event("advance", ms=2500)
        self.assertEqual(200, put(box, headers, "/execution", {"preset": "p1", "brightness": 80})[0])
        self.assertEqual("game", box.get("execution.mode"))
        self.assertEqual(80, box.get("execution.brightness"))
        self.assertEqual(2500, box.get("presets.p1.lastUsed"))
        self.assertEqual(15, put(box, headers, "/execution", {"preset": "p2"})[1]["code"])

    def test_the_area_moves_the_stream_and_groups_form(self):
        box, headers = paired()
        put(box, headers, "/execution", {"hueTarget": "groups/" + OFFICE})
        self.assertFalse(box.get("hue.groups.%s.active" % TV))
        self.assertTrue(box.get("hue.groups.%s.active" % OFFICE))
        self.assertEqual(15, put(box, headers, "/execution", {"hueTarget": "nowhere"})[1]["code"])

    def test_a_one_input_box_refuses_other_inputs(self):
        box, headers = paired("HSB3")
        self.assertEqual(15, put(box, headers, "/execution", {"hdmiSource": "input2"})[1]["code"])
        put(box, headers, "/execution", {"cycleHdmiSource": "next"})
        self.assertEqual("input1", box.get("execution.hdmiSource"))
        self.assertEqual(404, box.request("GET", "/hdmi/input2", headers)[0])

    def test_standalone_syncs_without_a_bridge_and_refuses_an_area(self):
        box, headers = paired("HSB3_standalone")
        hue = box.get("hue")
        self.assertEqual(200, put(box, headers, "/execution", {"mode": "video"})[0])
        self.assertEqual(hue, box.get("hue"))
        self.assertEqual(16, put(box, headers, "/execution", {"hueTarget": "anything"})[1]["code"])
        self.assertEqual(16, put(box, headers, "/hue", {"groupId": OFFICE})[1]["code"])


class TestOtherResources(unittest.TestCase):
    def test_behavior_keys_follow_model_and_level(self):
        cases = [
            ("HSB3", {"usbPowersave": 0}, 13),
            ("HSB2", {"forceDoviNative": 0}, 13),
            ("HSB1", {"input1": {"hpdInputPortSwitch": 1}}, 13),
            ("HSB1", {"input1": {"hdrMode": 3}}, 15),
            ("HSB2", {"cecPowersave": True}, 15),
            ("HSB2", {"inactivePowersave": 10001}, 15),
            ("HSB3", {"input2": {"cecInputSwitch": 1}}, 13),
        ]
        for name, body, code in cases:
            with self.subTest(model=name, body=body):
                box, headers = paired(name)
                self.assertEqual(code, put(box, headers, "/behavior", body)[1]["code"])
        box, headers = paired("HSB1")
        self.assertEqual(200, put(box, headers, "/behavior", {"input4": {"hdrMode": 1}, "inactivePowersave": 0})[0])
        self.assertEqual(1, box.get("behavior.input4.hdrMode"))

    def test_hdmi_device_and_hue_writes(self):
        box, headers = paired()
        self.assertEqual(200, put(box, headers, "/hdmi/input3", {"name": "Switch", "type": "nintendoswitch"})[0])
        self.assertEqual("Switch", box.get("hdmi.input3.name"))
        self.assertEqual(13, put(box, headers, "/hdmi/input3", {"status": "linked"})[1]["code"])
        self.assertEqual(404, put(box, headers, "/hdmi", {"input3": {"name": "x"}})[0])
        self.assertEqual(200, put(box, headers, "/device", {"name": "Den", "ledMode": 2})[0])
        self.assertEqual(13, put(box, headers, "/device", {"action": "doSoftwareRestart"})[1]["code"])
        bridge = {"bridgeUniqueId": "001788fffe123abc", "username": "x", "clientKey": "0" * 32}
        self.assertEqual(13, put(box, headers, "/hue", bridge)[1]["code"])
        self.assertEqual(404, box.request("POST", "/execution", headers, "{}")[0])

    def test_stopping_another_apps_stream(self):
        box, headers = paired()
        box.event("bridge", state="busy")
        self.assertEqual("other-app", box.get("hue.groups.%s.owner" % TV))
        self.assertEqual(200, put(box, headers, "/hue/groups/" + TV, {"active": False})[0])
        self.assertEqual("connected", box.get("hue.connectionState"))
        self.assertNotIn("owner", box.get("hue.groups.%s" % TV))
        self.assertEqual(15, put(box, headers, "/hue/groups/" + TV, {"active": True})[1]["code"])


class TestRegistrations(unittest.TestCase):
    def test_ids_are_never_reused_and_tokens_are_placeholders(self):
        box, headers = paired()
        self.assertEqual(200, box.request("DELETE", "/registrations/7", headers)[0])
        self.assertEqual(401, box.request("GET", "", headers)[0])
        box.event("button")
        status, body = box.request("POST", "/registrations", {}, {"appName": "c4-hue", "instanceName": "Again"})
        self.assertEqual((200, "8", model.TOKEN + "-8"), (status, body["registrationId"], body["accessToken"]))

    def test_a_token_factory_gives_the_tokens(self):
        box = model.Box("HSB2", fixtures=FIXTURES, token_factory=lambda reg: "RANDOM-%s" % reg)
        box.event("button")
        body = box.request("POST", "/registrations", {}, {"appName": "a", "instanceName": "b"})[1]
        self.assertEqual("RANDOM-7", body["accessToken"])

    def test_another_registrations_token_cannot_delete_it(self):
        box, headers = paired()
        self.assertEqual(401, box.request("DELETE", "/registrations/1", headers)[0])
        self.assertEqual(404, box.request("DELETE", "/registrations/999", headers)[0])
        box.event("app_deletes", registration="1")
        self.assertNotIn("1", box.get("registrations"))
        with self.assertRaises(ValueError):
            box.event("app_deletes", registration="1")

    def test_registration_body_checks_come_before_the_button(self):
        box = model.Box("HSB2", fixtures=FIXTURES)
        self.assertEqual(15, box.request("POST", "/registrations", {}, {"appName": "a"})[1]["code"])
        self.assertEqual(13, box.request("POST", "/registrations", {}, {"appName": "a", "x": 1})[1]["code"])
        names = {"appName": "a", "instanceName": "b"}
        self.assertEqual(16, box.request("POST", "/registrations", {}, names)[1]["code"])


class TestEvents(unittest.TestCase):
    def test_powersave_masks_linked_ports_and_the_signal(self):
        box, headers = paired()
        put(box, headers, "/execution", {"mode": "powersave"})
        self.assertEqual("plugged", box.get("hdmi.input1.status"))
        self.assertEqual("", box.get("hdmi.contentSpecs"))
        self.assertFalse(box.get("hdmi.videoSyncSupported"))
        put(box, headers, "/execution", {"hdmiActive": True})
        self.assertEqual("linked", box.get("hdmi.input1.status"))
        self.assertEqual("3840 x 2160 @ 60000 - HDR10", box.get("hdmi.contentSpecs"))

    def test_autosync_on_a_new_link_but_never_on_a_request(self):
        box, headers = paired()
        put(box, headers, "/execution", {"mode": "powersave"})
        put(box, headers, "/execution", {"hdmiActive": True})
        self.assertEqual("passthrough", box.get("execution.mode"))  # a request never auto-syncs
        box.event("signal", input=1, status="plugged")
        box.event("signal", input=1, status="linked")
        self.assertEqual("video", box.get("execution.mode"))

    def test_cec_wake_onto_a_linked_input_autosyncs(self):
        box, headers = paired()
        put(box, headers, "/execution", {"mode": "powersave"})
        box.event("cec_active_source", input=1)
        self.assertEqual("video", box.get("execution.mode"))
        box.event("cec_active_source", input=3)  # cecInputSwitch 0 there
        self.assertEqual("input1", box.get("execution.hdmiSource"))
        box.event("cec_active_source", input=9)  # an input the model lacks: nothing
        self.assertEqual("input1", box.get("execution.hdmiSource"))

    def test_hotplug_plugs_and_switches_with_the_flags(self):
        box, headers = paired("HSB1")
        box.event("hotplug", input="input3")
        self.assertEqual("plugged", box.get("hdmi.input3.status"))
        self.assertEqual("input3", box.get("execution.hdmiSource"))  # HSB1's hpdInputSwitch is 1
        del headers

    def test_losing_the_link_ends_a_sync_and_idle_powers_down(self):
        box, headers = paired()
        box.event("signal", input="input1", status="unplugged")
        self.assertEqual("passthrough", box.get("execution.mode"))
        box.event("idle", minutes=19)
        self.assertEqual("passthrough", box.get("execution.mode"))
        box.event("idle", minutes=20)
        self.assertEqual("powersave", box.get("execution.mode"))
        with self.assertRaises(ValueError):
            box.event("signal", input=1, status="glowing")
        del headers

    def test_tv_standby_and_usb_power(self):
        box, _ = paired("HSB2")  # usbPowersave 0
        box.event("usb_power_lost")
        self.assertEqual("video", box.get("execution.mode"))
        box.event("tv_standby")
        self.assertEqual("powersave", box.get("execution.mode"))

    def test_bridge_events(self):
        box, headers = paired()
        box.event("bridge", state="connected")
        self.assertEqual("streaming", box.get("hue.connectionState"))
        box.event("bridge", state="disconnected")
        self.assertEqual(("passthrough", "disconnected"), (box.get("execution.mode"), box.get("hue.connectionState")))
        self.assertEqual(16, put(box, headers, "/execution", {"syncActive": True})[1]["code"])
        with self.assertRaises(ValueError):
            box.event("bridge", state="sideways")

    def test_reboot_and_firmware(self):
        box, headers = paired("HSB1")
        box.event("button")
        box.event("firmware", version="2.6.1", api_level=14)
        self.assertEqual((None, None), box.request("GET", "", headers))
        self.assertFalse(box.available())
        box.event("advance", ms=30000)
        self.assertTrue(box.available())
        self.assertFalse(box.status()["pairing_open"])
        state = box.request("GET", "", headers)[1]
        self.assertEqual((2060100, 14), (state["device"]["buildNumber"], state["device"]["apiLevel"]))
        self.assertEqual(TV, state["hue"]["groupId"])
        self.assertEqual(0, state["behavior"]["input2"]["hpdInputPortSwitch"])
        self.assertEqual(0, state["behavior"]["soloMode"])
        self.assertNotIn("operatingMode", state["hue"])  # HSB1 has no bridge-free mode
        self.assertFalse(state["registrations"]["1"]["verified"])

    def test_address_and_operating_mode(self):
        box, _ = paired("HSB3")
        box.event("address", address="10.0.2.152", port=8444)
        self.assertEqual("10.0.2.152", box.get("device.ipAddress"))
        box.event("operating_mode", mode="standalone")
        self.assertEqual("standalone", box.get("hue.operatingMode"))
        with self.assertRaises(ValueError):
            model.Box("HSB1", fixtures=FIXTURES).event("operating_mode", mode="standalone")

    def test_unknown_events_and_arguments(self):
        box = model.Box("HSB2", fixtures=FIXTURES)
        with self.assertRaises(ValueError):
            box.event("explode")
        with self.assertRaises(ValueError):
            box.event("rename")
        with self.assertRaises(ValueError):
            box.event("tv_standby", now=True)


NEW_SPECS = "3840 x 2160 @ 24000 - Dolby Vision"


class TestResync(unittest.TestCase):
    """SB123 to SB129 (#586, docs/syncbox-resync-design.md §11): the resync, an app's stop and the options.
    tests/fixtures/syncbox_scenarios.json holds the behaviours both fakes share; these are the model's own."""

    def test_the_ports_drop_and_the_sync_ends_now_and_the_link_returns_later(self):
        box, headers = paired()
        box.event("resync", input="input1", down_ms=3000, specs=NEW_SPECS)
        self.assertEqual("passthrough", box.get("execution.mode"))
        self.assertTrue(box.get("execution.hdmiActive"))
        self.assertEqual("video", box.get("execution.lastSyncMode"))
        self.assertEqual("plugged", box.get("hdmi.input1.status"))
        self.assertEqual("linked", box.get("hdmi.output.status"))
        self.assertEqual("", box.get("hdmi.contentSpecs"))
        self.assertEqual("connected", box.get("hue.connectionState"))
        box.event("advance", ms=2999)
        self.assertEqual("plugged", box.get("hdmi.input1.status"))
        self.assertEqual(200, box.request("GET", "", headers)[0], "the box answers during a resync")
        box.event("advance", ms=1)
        self.assertEqual("linked", box.get("hdmi.input1.status"))
        self.assertEqual(NEW_SPECS, box.get("hdmi.contentSpecs"))
        self.assertTrue(box.get("hdmi.videoSyncSupported"))
        self.assertEqual("passthrough", box.get("execution.mode"), "heals none: the box does not start again")
        self.assertTrue(any("resync" in item["text"] for item in box.history))

    def test_the_time_is_lazy_and_a_reboot_does_not_stop_a_return(self):
        box, _ = paired()
        box.event("resync", down_s=4, ports="both")
        box.event("resync", input="input2", down_ms=1000)
        box.event("reboot")
        box.event("advance", ms=3999)
        self.assertEqual("plugged", box.get("hdmi.input1.status"))
        box.event("advance", ms=1)
        self.assertEqual(("linked", "linked"), (box.get("hdmi.input1.status"), box.get("hdmi.output.status")))

    def test_the_arguments_are_checked_before_anything_changes(self):
        box, _ = paired()
        for bad in (
            {"ports": "sideways"},
            {"heals": "maybe"},
            {"mode": "video"},
            {"down_ms": -1},
            {"down_ms": "soon"},
            {"down_s": "soon"},
            {"specs": ""},
            {"specs": 5},
        ):
            with self.subTest(bad=bad), self.assertRaises(ValueError):
                box.event("resync", **bad)
        self.assertEqual("video", box.get("execution.mode"))
        self.assertEqual("linked", box.get("hdmi.input1.status"))
        box.event("resync", input="input9", down_ms=1000)  # an input the box lacks: nothing
        box.event("resync", input="input9", ports="both", down_ms=1000)
        self.assertEqual("video", box.get("execution.mode"))
        self.assertEqual([], box._timed)

    def test_heals_box_flag_and_the_silent_option(self):
        box, _ = paired()
        box.event("resync", down_ms=1000, heals="box")
        box.event("advance", ms=1000)
        self.assertEqual("video", box.get("execution.mode"))
        self.assertEqual("streaming", box.get("hue.connectionState"))
        box.event("option", name="relink_auto_sync", value="silent")
        box.event("resync", down_ms=1000, heals="flag")
        box.event("advance", ms=1000)
        self.assertEqual("passthrough", box.get("execution.mode"), "silent: a re-link starts nothing")
        box.event("option", name="relink_auto_sync", value="fires")
        box.event("resync", down_ms=1000, heals="flag")
        box.event("advance", ms=1000)
        self.assertEqual("video", box.get("execution.mode"), "linkAutoSync 1 and fires")

    def test_heals_box_restarts_nothing_when_no_sync_was_ended_and_flag_needs_the_flag(self):
        box, headers = paired()
        put(box, headers, "/execution", {"syncActive": False})
        box.event("resync", down_ms=500, heals="box")
        box.event("advance", ms=500)
        self.assertEqual("passthrough", box.get("execution.mode"))
        box.set("behavior.input1.linkAutoSync", 0)
        box.event("resync", down_ms=500, heals="flag")
        box.event("advance", ms=500)
        self.assertEqual("passthrough", box.get("execution.mode"))

    def test_a_resync_that_leaves_powersave_wakes_nothing(self):
        box, _ = paired()
        box.event("resync", down_ms=1000, mode="powersave", heals="box")
        self.assertEqual(("powersave", False), (box.get("execution.mode"), box.get("execution.hdmiActive")))
        box.event("advance", ms=1000)
        self.assertEqual("powersave", box.get("execution.mode"))
        self.assertEqual("plugged", box.get("hdmi.input1.status"), "linked reads plugged in powersave (SB72)")

    def test_a_signal_event_or_a_later_resync_takes_a_dropped_port_over(self):
        box, _ = paired()
        box.event("resync", down_ms=3000, specs="1280 x 720 @ 50000 - SDR")
        box.event("signal", input="input1", status="unplugged")
        box.event("advance", ms=3000)
        self.assertEqual("unplugged", box.get("hdmi.input1.status"))
        box.event("signal", input="input1", status="linked")
        box.event("resync", down_ms=5000, specs="1280 x 720 @ 50000 - SDR")
        box.event("advance", ms=500)
        box.event("resync", down_ms=1000, specs=NEW_SPECS)
        box.event("advance", ms=1000)
        self.assertEqual(NEW_SPECS, box.get("hdmi.contentSpecs"))
        box.event("advance", ms=4000)
        self.assertEqual(NEW_SPECS, box.get("hdmi.contentSpecs"), "the first return no longer applies")

    def test_the_support_flags_come_with_the_return_and_a_box_without_specs_gets_the_default(self):
        box, _ = paired()
        box.event("resync", down_ms=100, video_supported=False)
        box.event("advance", ms=100)
        self.assertEqual((False, True), (box.get("hdmi.videoSyncSupported"), box.get("hdmi.audioSyncSupported")))
        bare, headers = paired("HSB3")
        put(bare, headers, "/execution", {"hdmiActive": True})
        bare.event("signal", input="output", status="linked")
        bare.event("signal", input="input1", status="linked")
        bare.event("resync", down_ms=100, audio_supported=False)
        bare.event("advance", ms=100)
        self.assertEqual("1920 x 1080 @ 60000 - SDR", bare.get("hdmi.contentSpecs"))
        self.assertEqual((True, False), (bare.get("hdmi.videoSyncSupported"), bare.get("hdmi.audioSyncSupported")))

    def test_a_start_with_no_link_follows_the_option_but_only_for_a_lost_link(self):
        box, headers = paired(given={"behavior.input1.linkAutoSync": 0})
        box.event("resync", down_ms=3000)
        self.assertEqual(200, put(box, headers, "/execution", {"syncActive": True})[0])
        self.assertEqual("passthrough", box.get("execution.mode"), "ignored")
        box.event("advance", ms=3000)
        self.assertEqual(200, put(box, headers, "/execution", {"syncActive": True})[0])
        self.assertEqual("video", box.get("execution.mode"))
        # reverts: true for REVERT_MS, then back; a link that never was is not lost
        box.event("option", name="start_without_link", value="reverts")
        box.event("signal", input="input1", status="plugged")
        put(box, headers, "/execution", {"syncActive": True})
        self.assertEqual("video", box.get("execution.mode"))
        box.event("advance", ms=model.REVERT_MS - 1)
        self.assertEqual("video", box.get("execution.mode"))
        box.event("advance", ms=1)
        self.assertEqual("passthrough", box.get("execution.mode"))
        put(box, headers, "/execution", {"syncActive": False})
        put(box, headers, "/execution", {"hdmiSource": "input2", "syncActive": True})
        self.assertEqual("game", box.get("execution.mode"), "input2 reads plugged but never had a link")

    def test_a_refused_start_takes_back_what_it_armed(self):
        box, headers = paired(given={"behavior.input1.linkAutoSync": 0})
        box.event("option", name="start_without_link", value="reverts")
        box.event("signal", input="input1", status="plugged")
        box.event("bridge", state="disconnected")
        status, body = put(box, headers, "/execution", {"syncActive": True, "brightness": 150})
        self.assertEqual((400, 16), (status, body["code"]))
        self.assertEqual([], box._timed, "the revert it armed is taken back")
        self.assertEqual(100, box.get("execution.brightness"))
        box.event("bridge", state="connected")
        box.event("option", name="start_without_link", value="refused16")
        status, body = put(box, headers, "/execution", {"syncActive": True, "brightness": 150})
        self.assertEqual((400, 16), (status, body["code"]))
        self.assertEqual(("passthrough", 100), (box.get("execution.mode"), box.get("execution.brightness")))
        box.event("signal", input="input1", status="linked")
        self.assertEqual(200, put(box, headers, "/execution", {"syncActive": True})[0])

    def test_the_output_leaving_linked_ends_a_sync_unless_the_option_or_solo_says_otherwise(self):
        box, _ = paired()
        box.event("signal", input="output", status="unplugged")
        self.assertEqual("passthrough", box.get("execution.mode"))
        box, _ = paired()
        box.event("option", name="output_loss_ends_sync", value=False)
        box.event("signal", input="output", status="plugged")
        box.event("resync", ports="output", down_ms=100)
        self.assertEqual("video", box.get("execution.mode"))
        solo, _ = paired("HSB2_second_output")
        solo.event("signal", input="output", status="plugged")
        solo.event("resync", ports="output", down_ms=100)
        self.assertEqual("video", solo.get("execution.mode"))
        solo.event("resync", ports="both", down_ms=100)
        self.assertEqual("passthrough", solo.get("execution.mode"), "the input's loss ends it")

    def test_app_stop_picks_the_hue_sync_apps_registration_not_the_drivers(self):
        box, headers = paired()
        box.event("advance", ms=5000)
        before = box.state()["registrations"]["7"]["lastUsed"]
        box.event("app_stop")
        self.assertEqual(
            ("passthrough", "linked", "linked"),
            (box.get("execution.mode"), box.get("hdmi.input1.status"), box.get("hdmi.output.status")),
        )
        self.assertEqual("3840 x 2160 @ 60000 - HDR10", box.get("hdmi.contentSpecs"))
        first = box.state()["registrations"]["1"]["lastUsed"]
        self.assertEqual(before, box.state()["registrations"]["7"]["lastUsed"], "the drivers' own is not it")
        box.event("advance", ms=1000)
        box.event("app_stop")
        self.assertEqual(first + 1000, box.state()["registrations"]["1"]["lastUsed"])
        box.event("button")
        status, made = box.request("POST", "/registrations", {}, {"appName": "huesync", "instanceName": "Tablet"})
        self.assertEqual(200, status)
        box.event("advance", ms=2000)
        box.event("app_stop", registration=made["registrationId"])
        self.assertEqual(int(box.status()["now_ms"]), box.state()["registrations"][made["registrationId"]]["lastUsed"])
        with self.assertRaises(ValueError):
            box.event("app_stop", registration="42")
        box.event("app_deletes", registration="1")
        box.event("advance", ms=500)
        box.event("app_stop")  # the tablet's is the lowest that is not the drivers': picked now
        self.assertEqual(int(box.status()["now_ms"]), box.state()["registrations"][made["registrationId"]]["lastUsed"])
        self.assertTrue(headers)

    def test_app_stop_has_nothing_to_pick_and_is_ignored_while_the_box_restarts(self):
        box, _ = paired()
        box.event("app_deletes", registration="1")
        with self.assertRaises(ValueError):
            box.event("app_stop")
        self.assertEqual("video", box.get("execution.mode"))
        box.event("reboot")
        box.event("app_stop")  # ignored: nothing is raised, nothing changes
        box.event("advance", ms=30000)
        self.assertEqual("video", box.get("execution.mode"))

    def test_options_are_given_at_the_start_set_by_event_and_checked(self):
        box = model.Box("HSB2", fixtures=FIXTURES, options={"hold_ms": 1500, "relink_auto_sync": "silent"})
        self.assertEqual(1500, box.options["hold_ms"])
        self.assertEqual("ignored", box.options["start_without_link"])
        self.assertEqual(
            (True, True, "busy", "empty"),
            (
                box.options["output_loss_ends_sync"],
                box.options["never_linked_syncs"],
                box.options["hold_state"],
                box.options["no_signal"],
            ),
        )
        with self.assertRaises(ValueError):
            model.Box("HSB2", fixtures=FIXTURES, options={"bogus": 1})
        box.event("option", name="hold_state", value="connected")
        self.assertEqual("connected", box.options["hold_state"])
        for name, value in (
            ("hold_state", "maybe"),
            ("hold_ms", -1),
            ("hold_ms", True),
            ("output_loss_ends_sync", "yes"),
            ("never_linked_syncs", 1),
            ("bogus", 1),
        ):
            with self.subTest(name=name, value=value), self.assertRaises(ValueError):
                box.event("option", name=name, value=value)
        self.assertEqual("connected", box.options["hold_state"])

    def test_a_held_area_stays_active_refuses_a_start_and_lets_go_on_the_clock_or_an_event(self):
        box, headers = paired()
        box.event("option", name="hold_ms", value=2000)
        put(box, headers, "/execution", {"syncActive": False})
        tv = "hue.groups.%s." % TV
        self.assertEqual(("busy", True), (box.get("hue.connectionState"), box.get(tv + "active")))
        with self.assertRaises(KeyError):
            box.get(tv + "owner")
        self.assertEqual(16, put(box, headers, "/execution", {"syncActive": True})[1]["code"])
        box.event("advance", ms=2000)
        self.assertEqual(("connected", False), (box.get("hue.connectionState"), box.get(tv + "active")))
        self.assertEqual(200, put(box, headers, "/execution", {"syncActive": True})[0])
        # a bridge event and a stop of the area end it at once
        put(box, headers, "/execution", {"syncActive": False})
        box.event("bridge", state="connected")
        self.assertEqual(("connected", False), (box.get("hue.connectionState"), box.get(tv + "active")))
        put(box, headers, "/execution", {"syncActive": True})
        put(box, headers, "/execution", {"syncActive": False})
        self.assertEqual(200, box.request("PUT", "/hue/groups/%s" % TV, headers, {"active": False})[0])
        self.assertEqual(("connected", False), (box.get("hue.connectionState"), box.get(tv + "active")))

    def test_hold_state_connected_and_the_default_of_no_hold(self):
        box, headers = paired()
        put(box, headers, "/execution", {"syncActive": False})
        self.assertEqual(("connected", False), (box.get("hue.connectionState"), box.get("hue.groups.%s.active" % TV)))
        put(box, headers, "/execution", {"syncActive": True})
        box.event("option", name="hold_ms", value=3000)
        box.event("option", name="hold_state", value="connected")
        put(box, headers, "/execution", {"syncActive": False})
        self.assertEqual(("connected", True), (box.get("hue.connectionState"), box.get("hue.groups.%s.active" % TV)))
        self.assertEqual(16, put(box, headers, "/execution", {"syncActive": True})[1]["code"])
        self.assertEqual("passthrough", box.get("execution.mode"))

    def test_a_solo_box_reads_its_output_unplugged_and_stores_it_as_it_was(self):
        box, _ = paired()
        box.set("behavior.soloMode", 1)
        self.assertEqual("unplugged", box.get("hdmi.output.status"))
        self.assertEqual("linked", box._doc["hdmi"]["output"]["status"], "stored as it was")
        self.assertEqual("linked", box.get("hdmi.input1.status"))
        box.set("behavior.soloMode", 0)
        self.assertEqual("linked", box.get("hdmi.output.status"))
        solo, headers = paired("HSB2_second_output", given={"behavior.input1.linkAutoSync": 1})
        put(box, headers, "/execution", {"syncActive": True})
        put(solo, headers, "/execution", {"syncActive": False})
        solo.event("signal", input="input1", status="plugged")
        solo.event("signal", input="input1", status="linked")
        self.assertEqual("video", solo.get("execution.mode"), "a sync needs the input only")
        put(solo, headers, "/execution", {"syncActive": False})
        solo.event("idle", minutes=25)
        self.assertEqual("passthrough", solo.get("execution.mode"), "idle time leaves the output out")

    def test_no_signal_zeros_reads_the_other_text_for_a_missing_link(self):
        box, _ = paired()
        box.event("signal", input="input1", status="plugged")
        self.assertEqual("", box.get("hdmi.contentSpecs"))
        box.event("option", name="no_signal", value="zeros")
        self.assertEqual("0 x 0 @ 0 - SDR", box.get("hdmi.contentSpecs"))
        self.assertFalse(box.get("hdmi.videoSyncSupported"))
        box.event("signal", input="input1", status="linked")
        self.assertEqual("3840 x 2160 @ 60000 - HDR10", box.get("hdmi.contentSpecs"))

    def test_the_events_are_listed(self):
        for name in ("resync", "app_stop", "option", "button_press", "app_power", "app_behavior"):
            self.assertIn(name, model.EVENTS)


HDR10 = "3840 x 2160 @ 60000 - HDR10"
ZEROS = "0 x 0 @ 0 - SDR"
ONE_PUT = {"hdmiActive": True, "hdmiSource": "input1", "mode": "video", "syncActive": True}
# The house box's own settings (AF15 of docs/syncbox-awake-design.md) on a receiver's second output.
HOUSE = {
    "behavior.inactivePowersave": 0,
    "behavior.cecPowersave": 0,
    "behavior.usbPowersave": 0,
    "behavior.hpdInputSwitch": 0,
    "behavior.input2.cecInputSwitch": 0,
}


def house(options=None):
    """The house box, asleep on input 2 for 30 s; stuck_input on unless `options` say otherwise."""
    box, headers = paired(
        "HSB2_second_output", given=HOUSE, options={"stuck_input": True} if options is None else options
    )
    put(box, headers, "/execution", {"hdmiSource": "input2"})
    put(box, headers, "/execution", {"mode": "powersave"})
    box.event("advance", ms=30000)
    return box, headers


class TestStuckInputAndCure(unittest.TestCase):
    """#602 (docs/syncbox-behaviour.md §11B): the stuck input, the cure, the re-seat, the link's lag, the
    wake's auto-sync, the button and the two app events, and reset_behavior."""

    def test_the_new_options_have_their_defaults_and_are_checked(self):
        box = model.Box("HSB2", fixtures=FIXTURES)
        self.assertEqual(
            (False, True, False, 0, False),
            tuple(
                box.options[name]
                for name in ("stuck_input", "reseat_heals", "reset_behavior", "link_lag_ms", "wake_auto_sync")
            ),
        )
        for name, value in (
            ("stuck_input", 1),
            ("reseat_heals", "yes"),
            ("reset_behavior", 0),
            ("link_lag_ms", -5),
            ("link_lag_ms", True),
            ("wake_auto_sync", "on"),
        ):
            with self.subTest(name=name, value=value), self.assertRaises(ValueError):
                box.event("option", name=name, value=value)

    def test_the_stuck_input_is_stored_linked_and_read_plugged_with_the_zeros(self):
        box, headers = house()
        self.assertEqual("input2", box._seat["slept_on"])
        self.assertEqual(200, put(box, headers, "/execution", ONE_PUT)[0])
        self.assertEqual("linked", box._doc["hdmi"]["input1"]["status"], "the source still plays")
        self.assertEqual("plugged", box.request("GET", "/hdmi/input1", headers)[1]["status"])
        self.assertEqual(
            (ZEROS, False, True, "video", "streaming"),
            (
                box.get("hdmi.contentSpecs"),
                box.get("hdmi.videoSyncSupported"),
                box.get("hdmi.audioSyncSupported"),
                box.get("execution.mode"),
                box.get("hue.connectionState"),
            ),
        )
        box.event("advance", ms=720000)
        self.assertEqual((ZEROS, "video"), (box.get("hdmi.contentSpecs"), box.get("execution.mode")))

    def test_a_refused_put_leaves_the_seat_as_it_was(self):
        box, headers = house()
        box.event("bridge", state="disconnected")
        status, body = put(box, headers, "/execution", ONE_PUT)
        self.assertEqual((400, 16), (status, body["code"]))
        self.assertEqual(
            ("powersave", 0, "input2"), (box.get("execution.mode"), box._seat["wake"], box._seat["slept_on"])
        )

    def test_the_cure_and_the_input_at_risk_after_it(self):
        box, headers = house()
        put(box, headers, "/execution", ONE_PUT)
        box.event("advance", ms=10000)
        put(box, headers, "/execution", {"mode": "powersave"})
        self.assertEqual("input1", box._seat["slept_on"], "slept while awake on input 1")
        box.event("advance", ms=3000)
        put(box, headers, "/execution", {"hdmiActive": True})
        self.assertEqual(("linked", HDR10), (box.get("hdmi.input1.status"), box.get("hdmi.contentSpecs")))
        box.event("advance", ms=2000)
        put(box, headers, "/execution", {"mode": "video", "syncActive": True})
        self.assertTrue(box.get("hdmi.videoSyncSupported"))
        box.event("signal", input="input2", status="linked")
        put(box, headers, "/execution", {"hdmiSource": "input2"})
        self.assertEqual("plugged", box.get("hdmi.input2.status"), "input 2 is another input now")
        put(box, headers, "/execution", {"hdmiSource": "input1"})
        self.assertEqual(HDR10, box.get("hdmi.contentSpecs"), "input 1 had its picture since the wake")

    def test_a_reseat_heals_after_the_settle_only_and_only_when_the_option_says(self):
        box, headers = house()
        put(box, headers, "/execution", ONE_PUT)
        box.event("advance", ms=2000)
        put(box, headers, "/execution", {"hdmiSource": "input2"})
        self.assertEqual({"input": "input1", "stuck_ms": 2000}, box._seat["away"])
        box.event("advance", ms=3000)
        put(box, headers, "/execution", {"hdmiSource": "input1"})
        self.assertEqual(ZEROS, box.get("hdmi.contentSpecs"), "AM5's at-once re-seat never heals")
        box.event("advance", ms=model.RESEAT_SETTLE_MS)
        put(box, headers, "/execution", {"hdmiSource": "input3"})
        put(box, headers, "/execution", {"hdmiSource": "input4"})
        put(box, headers, "/execution", {"hdmiSource": "input1"})
        self.assertEqual((HDR10, "video"), (box.get("hdmi.contentSpecs"), box.get("execution.mode")))
        no, headers = house({"stuck_input": True, "reseat_heals": False})
        put(no, headers, "/execution", ONE_PUT)
        no.event("advance", ms=10000)
        put(no, headers, "/execution", {"hdmiSource": "input2"})
        put(no, headers, "/execution", {"hdmiSource": "input1"})
        self.assertEqual(ZEROS, no.get("hdmi.contentSpecs"))

    def test_no_stuck_input_before_a_sleep_or_with_the_option_off(self):
        box, headers = paired(options={"stuck_input": True})
        self.assertIsNone(box._seat["slept_on"], "a box that starts awake")
        put(box, headers, "/execution", {"hdmiSource": "input2"})
        box.event("signal", input="input2", status="linked")
        self.assertEqual("linked", box.get("hdmi.input2.status"))
        off, headers = house({})
        put(off, headers, "/execution", ONE_PUT)
        self.assertEqual(HDR10, off.get("hdmi.contentSpecs"))
        self.assertEqual("input1", model.Box("HSB3", fixtures=FIXTURES)._seat["slept_on"], "it starts asleep")

    def test_the_link_lag_shows_in_the_view_only_and_auto_sync_hears_the_link_at_once(self):
        box, headers = house({"link_lag_ms": 3000})
        box.set("hdmi.input1.status", "plugged")
        put(box, headers, "/execution", {"hdmiActive": True, "hdmiSource": "input1"})
        box.event("signal", input="input1", status="linked")
        self.assertEqual("video", box.get("execution.mode"), "auto-sync heard the link (SB73)")
        self.assertEqual(("plugged", HDR10), (box.get("hdmi.input1.status"), box.get("hdmi.contentSpecs")))
        self.assertEqual("linked", box._doc["hdmi"]["input1"]["status"])
        box.event("advance", ms=3000)
        self.assertEqual("linked", box.get("hdmi.input1.status"))

    def test_the_wakes_auto_sync_comes_13_s_later_for_that_wake_only(self):
        box, headers = house({"wake_auto_sync": True})
        put(box, headers, "/execution", {"hdmiSource": "input1"})
        put(box, headers, "/execution", {"hdmiActive": True})
        box.event("advance", ms=model.WAKE_AUTO_SYNC_MS - 1)
        self.assertEqual("passthrough", box.get("execution.mode"))
        box.event("advance", ms=1)
        self.assertEqual("video", box.get("execution.mode"))
        put(box, headers, "/execution", {"mode": "powersave"})
        put(box, headers, "/execution", {"hdmiActive": True})
        box.event("advance", ms=5000)
        put(box, headers, "/execution", {"mode": "powersave"})
        put(box, headers, "/execution", {"hdmiActive": True})
        put(box, headers, "/execution", {"syncActive": True})
        put(box, headers, "/execution", {"syncActive": False})
        box.event("advance", ms=20000)
        self.assertEqual("passthrough", box.get("execution.mode"))

    def test_app_power_turns_the_box_off_and_on_and_moves_its_last_use(self):
        box, headers = house()
        put(box, headers, "/execution", ONE_PUT)
        box.event("advance", ms=4000)
        box.event("app_power", state="off")
        self.assertEqual("powersave", box.get("execution.mode"))
        self.assertEqual(box.clock.now(), box.get("registrations.1.lastUsed"))
        box.event("app_power", state="on")
        self.assertEqual(HDR10, box.get("hdmi.contentSpecs"), "a wake on the input it slept on")
        with self.assertRaises(ValueError):
            box.event("app_power", state="sideways")
        with self.assertRaises(ValueError):
            box.event("app_power", state="off", registration="42")
        box.event("reboot")
        box.event("app_power", state="off")  # ignored while the box restarts
        box.event("advance", ms=30000)
        self.assertEqual("passthrough", box.get("execution.mode"))

    def test_app_behavior_is_merged_checked_whole_and_refused_with_nothing_changed(self):
        box, _ = paired()
        box.event("app_behavior", body={"input1": {"linkAutoSync": 0}})
        self.assertEqual((0, 1), (box.get("behavior.input1.linkAutoSync"), box.get("behavior.input1.cecInputSwitch")))
        self.assertIsInstance(box.get("registrations.1.lastUsed"), int)
        for bad in ({"input1": {"linkAutoSync": True}}, {"colour": 1, "cecPowersave": 0}, {"input9": {"x": 1}}, {}):
            with self.subTest(body=bad), self.assertRaises(ValueError):
                box.event("app_behavior", body=bad)
        self.assertEqual(1, box.get("behavior.cecPowersave"))

    def test_button_press_moves_to_the_next_input_and_is_ignored_asleep_restarting_or_with_one_input(self):
        box, headers = paired()
        box.event("button_press")
        self.assertEqual(("input2", "video"), (box.get("execution.hdmiSource"), box.get("execution.mode")))
        put(box, headers, "/execution", {"mode": "powersave"})
        box.event("button_press")
        self.assertEqual("input2", box.get("execution.hdmiSource"))
        put(box, headers, "/execution", {"hdmiActive": True})
        box.event("reboot")
        box.event("button_press")
        self.assertEqual("input2", box.get("execution.hdmiSource"))
        one, headers = paired("HSB3")
        put(one, headers, "/execution", {"hdmiActive": True})
        one.event("button_press")
        self.assertEqual("input1", one.get("execution.hdmiSource"))

    def test_reset_behavior_puts_the_automations_back_on_the_keys_the_box_has(self):
        box, headers = paired("HSB3", options={"reset_behavior": True})
        put(
            box,
            headers,
            "/behavior",
            {"inactivePowersave": 0, "cecPowersave": 0, "input1": {"linkAutoSync": 0, "cecInputSwitch": 0}},
        )
        box.event("firmware", version="3.6.0", api_level=14)
        behavior = box.state()["behavior"]
        self.assertEqual((20, 1, 0), (behavior["inactivePowersave"], behavior["cecPowersave"], behavior["soloMode"]))
        self.assertNotIn("usbPowersave", behavior, "HSB3 has none: not added")
        self.assertEqual({"cecInputSwitch": 1, "linkAutoSync": 1, "hpdInputPortSwitch": 1}, behavior["input1"])
        kept, headers = paired()
        put(kept, headers, "/behavior", {"cecPowersave": 0})
        kept.event("firmware", version="2.6.0")
        self.assertEqual(0, kept.state()["behavior"]["cecPowersave"], "off by default: kept (SB121)")
        loaded = model.Box(copy.deepcopy(FIXTURES["state"]["HSB2"]), options={"reset_behavior": True})
        loaded.event("firmware", version="2.6.0")
        self.assertEqual(1, loaded.state()["behavior"]["usbPowersave"], "the defaults loaded from the JSON")


class TestSetGetStatusHistory(unittest.TestCase):
    def test_set_unset_get(self):
        box = model.Box("HSB2", fixtures=FIXTURES)
        box.set("hue.connectionState", "busy")
        self.assertEqual("busy", box.get("hue.connectionState"))
        box.set("hdmi.contentSpecs", "1280 x 720 @ 50000 - SDR")
        self.assertEqual("1280 x 720 @ 50000 - SDR", box.get("hdmi.contentSpecs"))
        box.unset("device.undervolt")
        with self.assertRaises(KeyError):
            box.get("device.undervolt")
        with self.assertRaises(KeyError):
            box.set("nothing.here", 1)
        with self.assertRaises(ValueError):
            box.set("registrations.1.role", "user")

    def test_status_and_history(self):
        box, _ = paired()
        status = box.status()
        self.assertEqual(["1", "7"], status["registrations"])
        self.assertEqual(["7"], status["paired"])
        self.assertFalse(status["restarting"])
        box.event("tv_standby")
        self.assertTrue(any("powersave" in item["text"] for item in box.history))
        self.assertNotIn(model.TOKEN, json.dumps(box.history))


if __name__ == "__main__":
    unittest.main()
