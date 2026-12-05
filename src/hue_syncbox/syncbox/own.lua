-- The box's own automations, kept off while Control4 runs the box (#602,
-- docs/syncbox-awake-design.md 4.9 and 4.10; the owner's answers AQ1 and AQ5
-- of 2026-12-04, #606; the nearest behaviour N4 for W2; corner cases AC1,
-- AC16, AC29, AC32, AC65 to AC72, AC78, AC95, AC96). AUTOMATIC, no click:
-- once the box is learned the driver turns its power-save triggers, its input
-- switching and its auto-sync off by itself, and keeps them off for as long
-- as the box is deployed in Control4, writing a key again whenever a read
-- shows it on. The values the box had are recorded once, so that Forget
-- Pairing (o:restore), and on a best-effort basis the device's deletion
-- (o:restore_blind), can put them back. This replaces rule 5 and B24 of
-- docs/edge-cases-syncbox.md for the sync box; the wiring keys (arcBypassMode,
-- soloMode) stay offers.lua's click, and the picture settings (hdrMode,
-- forceDoviNative) are never written.
--
--   local o = own.new{ client, now, log, persist_get, persist_set,
--                      persist_delete, box_id, gated, autosync_own, notify,
--                      name }
--   o:observe(model)   every good read (syncbox/state.lua's model): the first
--                      write, then the re-assertion and its back-off
--   o:record()         -> a copy of the record of the box's own values for
--                      the box now ({ v, box_id, at, values = {
--                      ["inactivePowersave"] = 20, ["input1.linkAutoSync"] =
--                      1, ... } }), or nil
--   o:restore(done)    Forget Pairing: one PUT of the recorded values (the
--                      keys the box still has and that differ), a read that
--                      shows them, then done(ok, text) once; `text` is a
--                      clause for the driver's Last Action ("put back its own
--                      settings (idle power save 20 min, auto-sync on HDMI 1)")
--   o:restore_blind()  OnDriverRemovedFromProject: the same PUT once, as the
--                      client's `final` request, with no callback and no read
--   o:row()            -> the Input Switching row (contracts C1.4): "Kept off
--                      by Control4", naming any key the box refused
--   o:attention()      -> the Attention text (a setting fight, a refused key),
--                      or nil
--   o:reset(why)       a new box id, Forget Pairing done, a new pairing:
--                      everything in memory goes; the record of a box starts
--                      at its next first sight
--
-- deps:
--   client           syncbox/client.lua's: c:put(path, body, cb[, opts]) with
--                    cb(ok, status, decoded, err), c:get(path, cb)
--   now()            ms (default C4:GetTime)
--   box_id()         the paired box's id (records are keyed by it); a read
--                    whose own id differs writes nothing
--   gated()          true while 4.9's gates hold that the driver knows: a
--                    firmware action or one in the last FIRMWARE_SETTLE_MS, a
--                    take-over asking or waiting, a PUT /behavior of the
--                    wiring offer out, a Control4 write waiting in the queue.
--                    This module adds its own firmware gate (model.action not
--                    idle, a build change in the last FIRMWARE_SETTLE_MS) and
--                    its own PUT out. model.action is gate 5 as amended on
--                    2026-12-04 (syncbox/state.lua's action_gate): a known
--                    firmware action holds while it reads, any other value
--                    not "none" for FIRMWARE_SETTLE_MS from its first read
--   autosync_own()   true on a receiver's second output with Follow Room None
--                    (W2, N4): linkAutoSync is then the box's own
--   notify(what, ...)  "say", text (Last Action); "attention", text or nil;
--                    "row", text (the Input Switching row changed);
--                    "wrote", kind (a settings PUT landed: the driver may ask
--                    the poller for a read, design 4.8)
--   name()           optional: the device's name for the texts (default the
--                    box's own name from the read, else "the sync box")
--   persist_get, persist_set, persist_delete  default C4:PersistGetValue,
--                    C4:PersistSetValue (no encrypted argument, #547),
--                    C4:PersistDeleteValue
--
-- The keys (design 4.9, each only where the box has it, SB62): box-wide
-- inactivePowersave (minutes, 0 is off, SB61), cecPowersave, usbPowersave,
-- hpdInputSwitch; per input cecInputSwitch, hpdInputPortSwitch (API level
-- 10), linkAutoSync [verified per the design: S1 models/behavior.py]. Flags
-- travel as 0 and 1 (SB60). Only the keys the last read showed are sent, so a
-- model or firmware without one is never sent it; a 13 all the same (a key
-- the box lacks after all [assumed: SB62, SB18, SB20]) splits the write into
-- one PUT per key, once, which finds it: that key is remembered for the box
-- and its firmware build and not sent again on that build. A per-input object
-- carries only the keys it changes [assumed: AM25]; own.WHOLE_INPUT sends
-- each input's whole object instead, as the last read showed it (the input's
-- `raw` object when syncbox/state.lua gives one, else the three keys of the
-- table), with the keys to turn off at 0.
--
-- When it writes (design 4.9):
--   1. First write: at the first good reads once the box is learned (after
--      Register, or the first reads after an update), after two good reads at
--      least CONTACT_GAP_MS apart (4.7): one PUT /behavior with every key the
--      read shows not 0, set to 0. Nothing on, nothing sent. The record of the
--      box's own values is written just before, once per box id.
--   2. Re-assertion for the box's deployment: any later good read that shows
--      a key not 0 sends the same PUT with those keys. A read with no
--      behavior, or a value this module does not know, writes nothing (AR3).
--   3. Gates: the driver's gated(), a firmware action (model.action other
--      than "none": one of the known firmware actions while it reads, any
--      other value for FIRMWARE_SETTLE_MS from its first read, then idle
--      while the same value reads, 4.5 amended 2026-12-04) or a build change
--      in the last FIRMWARE_SETTLE_MS, and one PUT of ours out at a time. A
--      gate delays a write; the next read after it opens sends it.
--   4. Refusals: 13 as above; 15 is logged and the key tried again at the
--      next read, counting toward the back-off; no answer counts too, so a box
--      that never answers a settings PUT meets the back-off (AC96).
--   5. Back-off (AR8): a key written again SETTING_FIGHT_MAX times in a
--      rolling SETTING_FIGHT_WINDOW_MS is then written at most once per
--      SETTING_BACKOFF_MS, with Attention naming it, until a whole window
--      passes in which fewer than SETTING_FIGHT_MAX reads showed it on and the
--      key reads off. It is never left on for good.
--   6. W2 (N4): with autosync_own() true, linkAutoSync is never written;
--      when autosync_own() turns true (Follow Room set back to None), one PUT
--      puts the recorded linkAutoSync values back, the keys that differ from
--      the last read only. When a room is followed again the next read turns
--      them off.
--
-- The record: before the first PUT for a box id, the values the read shows
-- for every key of the table, persisted plain under own.KEY as { v, box_id,
-- at, values } [verified: SDK docs-driverworks-api 26.5_persistence/
-- _4-PersistSetValue.md: a table value, nested tables allowed]. It is written
-- once per box id and never replaced while it exists (a re-assertion, a
-- firmware reset, a factory reset of the same box leave it); another box's
-- record is never applied and is replaced by this box's at its first sight.
-- Migration: offers.lua's record of "Let Control4 choose inputs" (before
-- #602, own.LEGACY_KEY) is read once, when this box's record is made; for the
-- same box id it holds the values from before that click and takes
-- precedence over what the box reads now (Control4's own 0); it is deleted
-- then, whichever box it was for. PersistGetValue may lag a write made
-- moments before (same page), so the record is read from the storage once a
-- run and kept in memory.
--
-- The put-back sends exactly the recorded keys the box still has and that
-- differ from its last read (all recorded keys when no read is known), and
-- parks the module: nothing more is written until o:reset(). Forget Pairing's
-- record goes once a read shows every value back; the blind send's is kept.
-- OnDriverRemovedFromProject is called when a driver is removed or deleted
-- from a project, for final commands to a device [verified: SDK
-- docs-driverworks-api 22_miscellaneous/_26-OnDriverRemovedFromProject.md];
-- whether the request leaves the controller before the driver is unloaded is
-- [assumed: unknown; AM27].
--
-- DriverWorks calls: none but the defaults of persist_get, persist_set,
-- persist_delete (C4:PersistGetValue, PersistSetValue, PersistDeleteValue)
-- and of now (C4:GetTime), all already used by this driver's modules.

local num = require("common.num")
local https = require("common.https")
local state = require("syncbox.state")

local own = {}
own.__index = own

own.KEY = "syncbox_box_own"
own.LEGACY_KEY = "syncbox_input_offer" -- offers.KEY: the inputs offer's record before #602
own.VERSION = 1
own.PATH = "/behavior"
own.INPUTS = 4
own.BOX_WIDE = { "inactivePowersave", "cecPowersave", "usbPowersave", "hpdInputSwitch" }
own.PER_INPUT = { "cecInputSwitch", "hpdInputPortSwitch", "linkAutoSync" }
own.C = {
	SETTING_FIGHT_MAX = 3, SETTING_FIGHT_WINDOW_MS = 3600000, SETTING_BACKOFF_MS = 3600000,
	-- Beside the contract's three (16.2): the contact rule of 4.7 and gate 5's
	-- settle, the values of awake.C.CONTACT_GAP_MS and FIRMWARE_SETTLE_MS; and
	-- "once an hour per key" for the Last Action of a setting back on (4.10).
	CONTACT_GAP_MS = 10000, FIRMWARE_SETTLE_MS = 120000, SAY_GAP_MS = 3600000,
}
own.WHOLE_INPUT = false
own.UNKNOWN = "\226\128\148" -- an em dash: nothing known (as syncbox/state.lua)
own.ROW_MAX = https.TEXT_ROW
own.TEXT_MAX = 400 -- a Last Action text
own.REASON_MAX = 120
own.ISSUE = "#602"

-- The model's names (syncbox/state.lua's behavior) of the box's keys.
local FIELD = {
	inactivePowersave = "inactive_powersave", cecPowersave = "cec_powersave", usbPowersave = "usb_powersave",
	hpdInputSwitch = "hpd_input_switch", cecInputSwitch = "cec_input_switch",
	hpdInputPortSwitch = "hpd_input_port_switch", linkAutoSync = "link_auto_sync",
}

-- The order of the texts (design 4.10's example) and the words of each.
local ORDER = { "inactivePowersave", "cecPowersave", "usbPowersave", "linkAutoSync", "cecInputSwitch",
	"hpdInputSwitch", "hpdInputPortSwitch" }
local WORDS = {
	inactivePowersave = "idle power save", cecPowersave = "CEC power save", usbPowersave = "USB power save",
	hpdInputSwitch = "hot-plug switching", linkAutoSync = "auto-sync", cecInputSwitch = "CEC switching",
	hpdInputPortSwitch = "hot-plug switching",
}
local CONSEQUENCE = {
	inactivePowersave = "it may go to power save when it is idle",
	cecPowersave = "it may sleep when the TV turns off",
	usbPowersave = "it may sleep when the TV's USB power drops",
	hpdInputSwitch = "it may switch inputs when a source is plugged in or turned on",
	hpdInputPortSwitch = "it may switch inputs when a source is plugged in or turned on",
	cecInputSwitch = "it may switch inputs when a source asks for the TV over CEC",
	linkAutoSync = "it may start syncing by itself when a source links",
}

-- The client's own refusals: nothing reached the box (syncbox/client.lua).
local NOT_SENT = { ["not paired"] = true, ["no box address"] = true, busy = true,
	["invalid request path"] = true }

local KNOWN = {}
for _, k in ipairs(own.BOX_WIDE) do
	KNOWN[k] = k
end
for n = 1, own.INPUTS do
	for _, k in ipairs(own.PER_INPUT) do
		KNOWN["input" .. n .. "." .. k] = k
	end
end

local function default_now()
	local ok, ms = pcall(C4.GetTime, C4)
	if ok and type(ms) == "number" then
		return ms
	end
	return os.time() * 1000
end

-- "input2.linkAutoSync" -> 2, "linkAutoSync"; "cecPowersave" -> nil, "cecPowersave".
local function split_key(key)
	local n, kind = tostring(key):match("^input(%d+)%.(%a+)$")
	if n then
		return tonumber(n), kind
	end
	return nil, key
end

local function kind_of(key)
	local _, kind = split_key(key)
	return kind
end

-- A value fit for a key: inactivePowersave a whole number of minutes 0 to
-- 10000 (SB61), every other key 0 or 1; else nil.
local function valid_value(key, v)
	local n = num.int(v, 0, KNOWN[key] == "inactivePowersave" and 10000 or 1)
	if n == nil or num.finite(v) ~= n then
		return nil
	end
	return n
end

local function hex_id(v)
	if type(v) == "string" and #v == 12 and not v:find("%X") then
		return v:upper()
	end
	return nil
end

local function cap(s, max)
	return https.peer_text(s, max or own.TEXT_MAX)
end

local function sorted_keys(map)
	local out = {}
	for k in pairs(map) do
		out[#out + 1] = k
	end
	table.sort(out)
	return out
end

local function copy(t)
	local out = {}
	for k, v in pairs(t) do
		out[k] = type(v) == "table" and copy(v) or v
	end
	return out
end

-- Drop the times before `from` from a list kept in order.
local function prune(list, from)
	while list[1] ~= nil and list[1] < from do
		table.remove(list, 1)
	end
end

-- Add a time to a list kept in order, keeping only the last `max` (all that
-- the back-off's counts ever need).
local function push(list, t, max)
	list[#list + 1] = t
	while #list > max do
		table.remove(list, 1)
	end
end

-- The settings ------------------------------------------------------------------------

-- Every key of the table the read shows with a value this module knows:
-- { [key] = number }; nil when the read carried no behavior.
function own.values(model)
	local b = type(model) == "table" and type(model.behavior) == "table" and model.behavior or nil
	if not b then
		return nil
	end
	local out = {}
	for _, key in ipairs(own.BOX_WIDE) do
		local v = b[FIELD[key]]
		if key == "inactivePowersave" then
			out[key] = valid_value(key, v)
		elseif type(v) == "boolean" then
			out[key] = v and 1 or 0
		end
	end
	for _, i in ipairs(type(b.inputs) == "table" and b.inputs or {}) do
		local n = num.int(i.n, 1, own.INPUTS)
		if n and num.finite(i.n) == n then
			for _, key in ipairs(own.PER_INPUT) do
				local v = i[FIELD[key]]
				if type(v) == "boolean" then
					out["input" .. n .. "." .. key] = v and 1 or 0
				end
			end
		end
	end
	return out
end

-- "HDMI 1", "HDMI 1 and 2", "HDMI 1, 2 and 3".
local function inputs_text(ns)
	table.sort(ns)
	local parts = {}
	for i, n in ipairs(ns) do
		parts[i] = tostring(n)
	end
	if #parts == 1 then
		return "HDMI " .. parts[1]
	end
	local last = table.remove(parts)
	return "HDMI " .. table.concat(parts, ", ") .. " and " .. last
end

-- The keys in words, in the order of design 4.10: "idle power save (20 min),
-- CEC power save, USB power save, auto-sync on HDMI 1 and 2, CEC switching on
-- HDMI 1". `values` gives the idle minutes; `inside` words them for a text
-- already in parentheses ("idle power save 20 min").
function own.describe(keys, values, inside)
	local box, per = {}, {}
	for _, key in ipairs(keys or {}) do
		local n, kind = split_key(key)
		if n then
			per[kind] = per[kind] or {}
			per[kind][#per[kind] + 1] = n
		else
			box[kind] = true
		end
	end
	local parts = {}
	for _, kind in ipairs(ORDER) do
		if box[kind] then
			local minutes = kind == "inactivePowersave" and values and num.int(values[kind], 1, 10000) or nil
			if minutes then
				parts[#parts + 1] = inside and string.format("idle power save %d min", minutes)
					or string.format("idle power save (%d min)", minutes)
			else
				parts[#parts + 1] = WORDS[kind]
			end
		end
		if per[kind] then
			parts[#parts + 1] = WORDS[kind] .. " on " .. inputs_text(per[kind])
		end
	end
	return table.concat(parts, ", ")
end

-- The PUT /behavior body of `values` ({ [key] = number }): box-wide keys at
-- the top, an input's in its "inputN" object (SB60: no /behavior/inputN path).
-- With own.WHOLE_INPUT, each input object sent is the input's whole object as
-- `model` showed it, the values given on top.
function own.body(values, model)
	local body = {}
	for key, v in pairs(values) do
		local n, kind = split_key(key)
		if n then
			local name = "input" .. n
			body[name] = body[name] or {}
			body[name][kind] = v
		else
			body[key] = v
		end
	end
	if not own.WHOLE_INPUT then
		return body
	end
	local b = type(model) == "table" and type(model.behavior) == "table" and model.behavior or {}
	for _, i in ipairs(type(b.inputs) == "table" and b.inputs or {}) do
		local name = "input" .. tostring(i.n)
		if body[name] then
			local whole = {}
			if type(i.raw) == "table" then
				for k, v in pairs(i.raw) do
					if type(v) ~= "table" then
						whole[k] = v
					end
				end
			else
				for _, key in ipairs(own.PER_INPUT) do
					local v = i[FIELD[key]]
					if type(v) == "boolean" then
						whole[key] = v and 1 or 0
					end
				end
			end
			for k, v in pairs(body[name]) do
				whole[k] = v
			end
			body[name] = whole
		end
	end
	return body
end

-- A stored record as it may be used, or nil.
local function check_record(r, version)
	if type(r) ~= "table" or r.v ~= version or type(r.values) ~= "table" then
		return nil
	end
	local id = hex_id(r.box_id)
	if not id then
		return nil
	end
	local values = {}
	for key, v in pairs(r.values) do
		if KNOWN[key] then
			values[key] = valid_value(key, v)
		end
	end
	return { v = own.VERSION, box_id = id, at = num.int(r.at, 0) or 0, values = values }
end

-- The object ------------------------------------------------------------------------------

function own.new(deps)
	deps = deps or {}
	return setmetatable({
		client = deps.client,
		now = deps.now or default_now,
		log = deps.log or require("common.log"),
		persist_get = deps.persist_get or function(k) return C4:PersistGetValue(k) end,
		persist_set = deps.persist_set or function(k, v) return C4:PersistSetValue(k, v) end,
		persist_delete = deps.persist_delete or function(k) return C4:PersistDeleteValue(k) end,
		box_id = deps.box_id,
		gated_fn = deps.gated,
		autosync_own = deps.autosync_own,
		notify_fn = deps.notify,
		name_fn = deps.name,
		rec = nil,           -- the record in memory (false: none stored)
		legacy_done = false, -- the inputs offer's record looked at this run
		gen = 0,             -- bumped by reset and the put-back: a late answer changes nothing
	}, own):_fresh()
end

-- Everything in memory about the box now (o:reset, a new box id).
function own:_fresh()
	self.id = nil          -- the box the state below is about
	self.model = nil       -- its last good read
	self.sent = {}         -- key -> the value a PUT of ours landed since that read
	self.first_at = nil    -- the first good read since the start or a reset
	self.contacted = false -- two good reads CONTACT_GAP_MS apart (4.7)
	self.wrote_first = false
	self.busy = false      -- a PUT of ours is out
	self.parked = false    -- the put-back ran: nothing more is written
	self.keys = {}         -- key -> { writes, last, held, held_at, held_count, on_reads, said }
	self.refused = {}      -- key -> true: refused with 13 on this build
	self.build_key = nil
	self.build_at = nil    -- a build or firmware change seen then
	self.act = state.action_gate(own.C.FIRMWARE_SETTLE_MS) -- gate 5's device action (4.5, amended 2026-12-04)
	self.w2_seen = nil     -- autosync_own() at the last read
	self.w2_restore = false
	self.row_said, self.att_said = nil, nil
	return self
end

function own:_notify(what, ...)
	if type(self.notify_fn) == "function" then
		local ok, err = pcall(self.notify_fn, what, ...)
		if not ok then
			self.log.warn("Sync box: own settings: the driver's notify (%s) failed: %s", tostring(what), tostring(err))
		end
	end
end

function own:_say(text)
	text = cap(text)
	self.log.info("Sync box: %s", text)
	self:_notify("say", text)
end

function own:_name()
	if type(self.name_fn) == "function" then
		local ok, n = pcall(self.name_fn)
		if ok and type(n) == "string" and n ~= "" then
			return https.peer_text(n, 64)
		end
	end
	local n = self.model and self.model.name
	if type(n) == "string" and n ~= "" then
		return https.peer_text(n, 64)
	end
	return "the sync box"
end

function own:_paired_id()
	if type(self.box_id) == "function" then
		local ok, id = pcall(self.box_id)
		return ok and hex_id(id) or nil
	end
	return nil
end

-- The box id a read is for: the paired one; nil when the read's own id
-- differs (a read of another box writes nothing).
function own:_id_of(model)
	local paired, read = self:_paired_id(), hex_id(model.id)
	if paired and read and paired ~= read then
		self.log.debug("Sync box: own settings: a read of %s, not the paired %s: nothing written", read, paired)
		return nil
	end
	return paired or read
end

function own:_id_now()
	return self:_paired_id() or self.id or (self.model and hex_id(self.model.id))
end

function own:_w2()
	if type(self.autosync_own) ~= "function" then
		return false
	end
	local ok, v = pcall(self.autosync_own)
	return ok and v == true
end

function own:_gated(model, t)
	if type(self.gated_fn) == "function" then
		local ok, g = pcall(self.gated_fn)
		if not ok or g then
			return true
		end
	end
	if self.act:busy(model.action, t) then
		return true
	end
	return self.build_at ~= nil and t - self.build_at < own.C.FIRMWARE_SETTLE_MS
end

function own:_key(key)
	local st = self.keys[key]
	if not st then
		st = { writes = {}, on_reads = {} }
		self.keys[key] = st
	end
	return st
end

-- The record ---------------------------------------------------------------------------

function own:_load()
	if self.rec == nil then
		local ok, value = pcall(self.persist_get, own.KEY)
		local rec = ok and check_record(value, own.VERSION) or nil
		if ok and value ~= nil and rec == nil then
			self.log.warn("Sync box: the recorded own settings of the box are not usable; they are recorded again "
				.. "at its next first read")
		end
		self.rec = rec or false
	end
	return self.rec or nil
end

function own:_record_for(id)
	local rec = self:_load()
	if rec and id and rec.box_id == id then
		return rec
	end
	return nil
end

function own:_save(rec)
	self.rec = rec or false
	local ok, err
	if rec then
		ok, err = pcall(self.persist_set, own.KEY, copy(rec))
	else
		ok, err = pcall(self.persist_delete, own.KEY)
	end
	if not ok then
		self.log.warn("Sync box: could not store the record of the box's own settings: %s", tostring(err))
	end
end

function own:record()
	local rec = self:_record_for(self:_id_now())
	return rec and copy(rec) or nil
end

-- The inputs offer's record (before #602) for box `id`: its values, or nil.
-- Read once a run, and deleted whichever box it was for.
function own:_legacy(id)
	if self.legacy_done then
		return nil
	end
	self.legacy_done = true
	local ok, value = pcall(self.persist_get, own.LEGACY_KEY)
	if not ok or value == nil then
		return nil
	end
	local fine, err = pcall(self.persist_delete, own.LEGACY_KEY)
	if not fine then
		self.log.warn("Sync box: could not delete the old input switching record: %s", tostring(err))
	end
	local rec = check_record(value, 1)
	if not rec then
		self.log.info("Sync box: the old input switching record (Let Control4 choose inputs) is not usable; deleted")
		return nil
	end
	if rec.box_id ~= id then
		self.log.info("Sync box: the old input switching record is of box %s, not %s; deleted, never applied",
			rec.box_id, id)
		return nil
	end
	return rec.values
end

-- The record of box `id`, made from `values` (the read before the first
-- PUT) if it has none: once per box id, never replaced while it exists.
function own:_ensure_record(id, values, t)
	if self:_record_for(id) then
		self:_legacy(id) -- an old offers record goes all the same
		return
	end
	local recorded = copy(values)
	local legacy = self:_legacy(id)
	if legacy then
		for key, v in pairs(legacy) do
			recorded[key] = v
		end
		self.log.info("Sync box: carried over the box's own settings recorded by Let Control4 choose inputs (%s)",
			own.describe(sorted_keys(legacy), legacy, true))
	end
	local old = self:_load()
	if old then
		self.log.info("Sync box: the record of box %s's own settings is dropped: this is box %s", old.box_id, id)
	end
	self:_save({ v = own.VERSION, box_id = id, at = num.int(t, 0) or 0, values = recorded })
	local on = {}
	for key, v in pairs(recorded) do
		if v ~= 0 then
			on[#on + 1] = key
		end
	end
	if #on > 0 then
		self.log.info("Sync box: recorded the box's own settings before Control4 turns them off: %s on, the rest off",
			own.describe(on, recorded, true))
	else
		self.log.info("Sync box: recorded the box's own settings: all off (if Control4 turned them off before, "
			.. "Forget Pairing leaves them off)")
	end
end

-- The writes ------------------------------------------------------------------------------

-- The box's words in a refusal: its message, else the client's text.
local function reason_of(decoded, err)
	local msg = type(decoded) == "table" and decoded.message or nil
	return https.peer_text(msg ~= nil and msg or err or "no reason given", own.REASON_MAX)
end

-- One PUT /behavior; cb(outcome, code, why): "ok"; "refused" (4xx: nothing
-- changed, SB20; code the box's error code); "not sent" (the client refused
-- it); "unknown" (no answer or a 5xx: it may have landed).
function own:_put(values, cb, opts)
	local body = own.body(values, self.model)
	local client = self.client
	local ok, err = pcall(client.put, client, own.PATH, body, function(fine, status, decoded, perr)
		local code = num.int(status, 100, 599)
		if fine then
			return cb("ok")
		end
		if code and code >= 400 and code < 500 then
			return cb("refused", type(decoded) == "table" and num.int(decoded.code, 0, 100000) or nil,
				reason_of(decoded, perr))
		end
		if code == nil and NOT_SENT[tostring(perr)] then
			return cb("not sent", nil, tostring(perr))
		end
		return cb("unknown", nil, code and ("HTTP " .. code) or https.peer_text(perr or "no answer", own.REASON_MAX))
	end, opts)
	if not ok then
		self.log.warn("Sync box: the box's own settings could not be sent: %s", tostring(err))
		cb("not sent", nil, "the request could not be made")
	end
end

-- `values` in one PUT; on a 13 with more than one key, one PUT per key, in
-- order, which finds the key the box lacks. done(results) once, results[key]
-- = { outcome, code, why }. `checked`: an answer after a reset or a put-back
-- (self.gen moved on) is dropped.
function own:_send(values, done, checked)
	local gen = self.gen
	local keys = sorted_keys(values)
	local function live()
		return not checked or gen == self.gen
	end
	self:_put(values, function(outcome, code, why)
		if not live() then
			return
		end
		local results = {}
		if outcome == "refused" and code == 13 and #keys > 1 then
			self.log.info("Sync box: the box refused a key it lacks (13): one PUT per key to find it")
			local i = 0
			local function step()
				if not live() then
					return
				end
				i = i + 1
				local key = keys[i]
				if key == nil then
					return done(results)
				end
				self:_put({ [key] = values[key] }, function(o, c, w)
					results[key] = { outcome = o, code = c, why = w }
					step()
				end)
			end
			return step()
		end
		for _, key in ipairs(keys) do
			results[key] = { outcome = outcome, code = code, why = why }
		end
		done(results)
	end)
end

-- A write of ours from a read: `kind` "first", "again" or "w2"; `before` the
-- read's values (for the words).
function own:_write(values, kind, before)
	self.busy = true
	self.log.info("Sync box: own settings (%s): %s", kind, own.describe(sorted_keys(values), before, true))
	self:_send(values, function(results)
		self.busy = false
		self:_finished(kind, results, before, values)
	end, true)
end

-- The box's values as they are now: the last read's, with what a PUT of ours
-- landed since (the client sends one request at a time, so the next read
-- shows it).
function own:_values_now()
	local values = self.model and own.values(self.model)
	if values then
		for key, v in pairs(self.sent) do
			if values[key] ~= nil then
				values[key] = v
			end
		end
	end
	return values
end

local function plural(keys, one, many)
	return #keys > 1 and many or one
end

function own:_finished(kind, results, before, values)
	local t = self.now()
	local landed, refused13, any_sent = {}, {}, false
	for _, key in ipairs(sorted_keys(results)) do
		local r = results[key]
		local is13 = r.outcome == "refused" and r.code == 13
		if r.outcome ~= "not sent" then
			any_sent = true
		end
		if r.outcome == "ok" then
			landed[#landed + 1] = key
			self.sent[key] = values[key]
		elseif is13 then
			refused13[#refused13 + 1] = key
			self.refused[key] = true
		elseif r.outcome == "refused" then
			self.log.warn("Sync box: the box refused turning off its %s (%s%s); tried again at the next read",
				own.describe({ key }, before), r.code and ("code " .. r.code .. ", ") or "", tostring(r.why))
		elseif r.outcome == "unknown" then
			self.log.warn("Sync box: no answer to turning off its %s (%s); the next read tells", own.describe({ key }, before),
				tostring(r.why))
		end
		-- What counts toward the back-off (design 4.9 items 4 and 5): every
		-- write again that reached the box, and a first write that did not land;
		-- never a 13, a W2 put-back or a write the client never sent.
		local counts = kind ~= "w2" and not is13 and r.outcome ~= "not sent" and (kind == "again" or r.outcome ~= "ok")
		if counts then
			local st = self:_key(key)
			push(st.writes, t, own.C.SETTING_FIGHT_MAX)
			st.last = t
		end
	end
	if kind == "first" and any_sent then
		self.wrote_first = true
	end
	if #refused13 > 0 then
		self.log.warn("Sync box: the box refuses to turn off its %s (code 13); not sent again on this build",
			own.describe(refused13, before))
	end
	if #landed > 0 then
		self:_notify("wrote", kind)
		local name = self:_name()
		if kind == "first" then
			self:_say(string.format("Turned off %s's own automations so Control4 decides: %s (%s)", name,
				own.describe(landed, before), own.ISSUE))
		elseif kind == "w2" then
			self:_say(string.format("Gave %s its own %s back (Follow Room is None, so the box syncs by itself)", name,
				own.describe(landed, before, true)))
		else
			local say = {}
			for _, key in ipairs(landed) do
				local st = self:_key(key)
				if not st.said or t - st.said >= own.C.SAY_GAP_MS then
					st.said = t
					say[#say + 1] = key
				end
			end
			if #say > 0 then
				self:_say(string.format("Turned %s's %s off again (%s turned on outside Control4)", name,
					own.describe(say, before), plural(say, "it was", "they were")))
			else
				self.log.info("Sync box: turned its %s off again", own.describe(landed, before))
			end
		end
	end
	self:_refresh()
end

-- The back-off (design 4.9 item 5) ------------------------------------------------------

-- A read shows `key` on: may it be written again now?
function own:_allowed(key, t)
	local st = self:_key(key)
	local c = own.C
	prune(st.writes, t - c.SETTING_FIGHT_WINDOW_MS)
	if st.held then
		push(st.on_reads, t, c.SETTING_FIGHT_MAX)
		return st.last == nil or t - st.last >= c.SETTING_BACKOFF_MS
	end
	if #st.writes >= c.SETTING_FIGHT_MAX then
		st.held, st.held_at, st.held_count, st.on_reads = true, t, #st.writes, { t }
		self.log.warn("Sync box: something keeps turning its %s back on (%d times in the last hour): written once an "
			.. "hour from now", own.describe({ key }), #st.writes)
		return st.last == nil or t - st.last >= c.SETTING_BACKOFF_MS
	end
	return true
end

-- A read shows `key` off: the back-off ends once a whole window passed in
-- which fewer than SETTING_FIGHT_MAX reads showed it on.
function own:_settled(key, t)
	local st = self.keys[key]
	if not (st and st.held) then
		return
	end
	local c = own.C
	prune(st.on_reads, t - c.SETTING_FIGHT_WINDOW_MS)
	if t - st.held_at >= c.SETTING_FIGHT_WINDOW_MS and #st.on_reads < c.SETTING_FIGHT_MAX then
		st.held, st.held_at, st.held_count, st.writes, st.on_reads = false, nil, nil, {}, {}
		self.log.info("Sync box: its %s stayed off for an hour: written at once again when it comes back on",
			own.describe({ key }))
	end
end

-- The surface -----------------------------------------------------------------------------

function own:_track(model, t)
	local key = (model.firmware or model.build) and (tostring(model.firmware) .. "/" .. tostring(model.build)) or nil
	if key then
		if self.build_key ~= nil and key ~= self.build_key then
			self.build_at = t
			self.refused = {} -- "not sent again on that build": a new build may take it
			self.log.info("Sync box: own settings: a firmware or build change; nothing written for %d s",
				math.floor(own.C.FIRMWARE_SETTLE_MS / 1000))
		end
		self.build_key = key
	end
	if self.act:see(model.action, t) then
		self.log.debug("Sync box: own settings: device action \"%s\" is not one the driver knows; it read the same "
			.. "for %d s: no longer a gate", tostring(self.act:value()), math.floor(own.C.FIRMWARE_SETTLE_MS / 1000))
	end
	local w2 = self:_w2()
	if self.w2_seen == false and w2 then
		self.w2_restore = true
		self.log.info("Sync box: Follow Room is None on a receiver's second output: the box's own auto-sync goes back")
	elseif not w2 then
		self.w2_restore = false
	end
	self.w2_seen = w2
end

-- W2's put-back: the recorded linkAutoSync values that differ from `values`.
function own:_w2_values(values)
	local rec, out = self:_record_for(self.id), {}
	for key, v in pairs(rec and rec.values or {}) do
		if kind_of(key) == "linkAutoSync" and values[key] ~= nil and values[key] ~= v and not self.refused[key] then
			out[key] = v
		end
	end
	return out
end

function own:_act(values, t)
	if not self.wrote_first then
		self:_ensure_record(self.id, values, t)
	end
	if self.w2_restore then
		self.w2_restore = false
		local back = self:_w2_values(values)
		if next(back) ~= nil then
			return self:_write(back, "w2", values)
		end
	end
	local w2 = self:_w2()
	local want = {}
	for key, v in pairs(values) do
		if v ~= 0 and not self.refused[key] and not (w2 and kind_of(key) == "linkAutoSync") then
			want[key] = 0
		end
	end
	if not self.wrote_first then
		if next(want) == nil then
			self.wrote_first = true
			self.log.info("Sync box: the box's own automations are off already; nothing to write")
			return
		end
		return self:_write(want, "first", values)
	end
	local send = {}
	for key, v in pairs(values) do
		if want[key] then
			if self:_allowed(key, t) then
				send[key] = 0
			end
		elseif v == 0 then
			self:_settled(key, t)
		end
	end
	if next(send) ~= nil then
		self:_write(send, "again", values)
	end
end

function own:observe(model)
	if type(model) ~= "table" then
		return false
	end
	local id = self:_id_of(model)
	if not id then
		return false
	end
	if id ~= self.id then
		if self.id ~= nil then
			self.log.info("Sync box: own settings: box %s, not %s: its record starts at this first sight", id, self.id)
		end
		local parked = self.parked
		self:_fresh()
		self.parked = parked
		self.id = id
	end
	self.model, self.sent = model, {}
	local t = self.now()
	self:_track(model, t)
	if not self.parked then
		if not self.first_at then
			self.first_at = t
		elseif not self.contacted and t - self.first_at >= own.C.CONTACT_GAP_MS then
			self.contacted = true
		end
		local values = own.values(model)
		if self.contacted and values and not self.busy and not self:_gated(model, t) then
			self:_act(values, t)
		end
	end
	self:_refresh()
	return true
end

function own:row()
	local values = self:_values_now()
	if not values then
		return own.UNKNOWN
	end
	if self.parked then
		return "The box's own settings: put back for the box to leave Control4"
	end
	local w2 = self:_w2()
	local pending, held, refused, kept = {}, {}, {}, {}
	for _, key in ipairs(sorted_keys(values)) do
		local v = values[key]
		if self.refused[key] then
			refused[#refused + 1] = key
		elseif w2 and kind_of(key) == "linkAutoSync" then
			if v ~= 0 then
				kept[#kept + 1] = key
			end
		elseif v ~= 0 then
			local st = self.keys[key]
			if st and st.held then
				held[#held + 1] = key
			else
				pending[#pending + 1] = key
			end
		end
	end
	local parts = { "Kept off by Control4" }
	if #pending > 0 then
		parts[#parts + 1] = "turning off " .. own.describe(pending, values)
	end
	if #held > 0 then
		parts[#parts + 1] = own.describe(held, values) .. " keeps coming back on (turned off once an hour)"
	end
	if #refused > 0 then
		parts[#parts + 1] = "the box refuses to turn off its " .. own.describe(refused, values)
	end
	if w2 then
		parts[#parts + 1] = (#kept > 0 and own.describe(kept) or "auto-sync") .. " stays the box's own (Follow Room is None)"
	end
	return cap(table.concat(parts, "; "), own.ROW_MAX)
end

function own:attention()
	if not self.model or self.parked then
		return nil
	end
	local name, parts = self:_name(), {}
	local held, count = {}, own.C.SETTING_FIGHT_MAX
	for _, key in ipairs(sorted_keys(self.keys)) do
		local st = self.keys[key]
		if st.held then
			held[#held + 1] = key
			count = math.max(count, st.held_count or 0)
		end
	end
	if #held > 0 then
		parts[#parts + 1] = string.format("Something keeps turning %s's %s back on (%d times in the last hour; the Hue "
			.. "Sync app or another controller): the driver turns %s off once an hour", name, own.describe(held), count,
			plural(held, "it", "them"))
	end
	local refused = sorted_keys(self.refused)
	if #refused > 0 then
		local seen, why = {}, {}
		for _, key in ipairs(refused) do
			local c = CONSEQUENCE[kind_of(key)]
			if c and not seen[c] then
				seen[c] = true
				why[#why + 1] = c
			end
		end
		parts[#parts + 1] = string.format("%s refuses to turn off its %s (code 13): %s", name, own.describe(refused),
			table.concat(why, "; "))
	end
	return #parts > 0 and cap(table.concat(parts, "; "), own.ROW_MAX) or nil
end

function own:_refresh()
	local row = self:row()
	if row ~= self.row_said then
		self.row_said = row
		self:_notify("row", row)
	end
	local att = self:attention()
	if att ~= self.att_said then
		self.att_said = att
		self:_notify("attention", att)
	end
	return true
end

-- The put-back ------------------------------------------------------------------------------

-- The recorded keys to send back: those the box still has (its last read)
-- and that differ from it; every recorded key when no read is known.
function own:_restorable(rec)
	local values = self:_values_now()
	local out = {}
	for key, v in pairs(rec.values) do
		if not values then
			out[key] = v
		elseif values[key] ~= nil and values[key] ~= v then
			out[key] = v
		end
	end
	return out
end

-- Park: nothing more is written, a PUT of ours still out is forgotten.
function own:_park()
	self.parked = true
	self.gen = self.gen + 1
	self.busy = false
end

-- Does a GET /behavior answer show every value of `values`? Returns the
-- keys it does not show.
local function not_shown(decoded, values)
	local missing = {}
	for _, key in ipairs(sorted_keys(values)) do
		local n, kind = split_key(key)
		local holder = type(decoded) == "table" and (n and decoded["input" .. n] or decoded) or nil
		local v = type(holder) == "table" and holder[kind] or nil
		if num.finite(v) ~= values[key] then
			missing[#missing + 1] = key
		end
	end
	return missing
end

function own:restore(done)
	local answered = false
	local function answer(ok, text)
		if answered then
			return
		end
		answered = true
		text = cap(text)
		self.log.info("Sync box: Forget Pairing: %s", text)
		if type(done) == "function" then
			local fine, err = pcall(done, ok, text)
			if not fine then
				self.log.warn("Sync box: Forget Pairing's answer failed: %s", tostring(err))
			end
		end
	end
	self:_park()
	self:_refresh()
	local rec = self:_record_for(self:_id_now())
	if not rec then
		return answer(true, "no settings of its own were recorded to put back")
	end
	local values = self:_restorable(rec)
	if next(values) == nil then
		self:_save(nil)
		return answer(true, "its own settings were in place already")
	end
	local keys = sorted_keys(values)
	self:_send(values, function(results)
		local sent, left = {}, {}
		for _, key in ipairs(keys) do
			if results[key] and results[key].outcome == "ok" then
				sent[#sent + 1] = key
			else
				left[#left + 1] = key
			end
		end
		if #sent == 0 then
			return answer(false, string.format("left its own %s off (the Hue Sync app can turn them on)",
				own.describe(left, values, true)))
		end
		local shown_values = {}
		for _, key in ipairs(sent) do
			shown_values[key] = values[key]
		end
		local ok_get, err = pcall(self.client.get, self.client, own.PATH, function(fine, _, decoded)
			local missing = fine and not_shown(decoded, shown_values) or sent
			for _, key in ipairs(missing) do
				left[#left + 1] = key
			end
			local back = {}
			local miss = {}
			for _, key in ipairs(missing) do
				miss[key] = true
			end
			for _, key in ipairs(sent) do
				if not miss[key] then
					back[#back + 1] = key
				end
			end
			if #left == 0 then
				self:_save(nil)
				return answer(true, string.format("put back its own settings (%s)", own.describe(back, values, true)))
			end
			local text = #back > 0 and string.format("put back its own settings (%s), but not its %s", own.describe(back,
				values, true), own.describe(left, values, true)) or string.format("sent its own settings back, but a "
				.. "read did not show its %s", own.describe(left, values, true))
			answer(false, text .. " (the Hue Sync app can turn them on)")
		end)
		if not ok_get then
			self.log.warn("Sync box: Forget Pairing: the read could not be sent: %s", tostring(err))
			answer(false, string.format("sent its own settings back (%s), but could not read them back",
				own.describe(sent, values, true)))
		end
	end, false)
end

function own:restore_blind()
	self:_park()
	local rec = self:_record_for(self:_id_now())
	if not rec then
		self.log.info("Sync box: the device leaves the project: no settings of the box's own recorded")
		return false
	end
	local values = self:_restorable(rec)
	if next(values) == nil then
		self.log.info("Sync box: the device leaves the project: the box's own settings are in place already")
		return false
	end
	local body = own.body(values, self.model)
	local client = self.client
	local ok, err = pcall(client.put, client, own.PATH, body, function() end, { final = true })
	if not ok then
		self.log.warn("Sync box: the device leaves the project: its own settings could not be sent: %s", tostring(err))
		return false
	end
	self.log.info("Sync box: the device leaves the project: sent the box's own settings back once, unconfirmed (%s)",
		own.describe(sorted_keys(values), values, true))
	return true
end

function own:reset(why)
	self.log.info("Sync box: own settings reset (%s)", tostring(why or "reset"))
	local had = self.att_said
	self.gen = self.gen + 1
	self:_fresh()
	self.rec = nil -- read again from the storage at the next first sight
	self.legacy_done = false
	if had then
		self:_notify("attention", nil)
	end
	self.row_said = own.UNKNOWN
	self:_notify("row", own.UNKNOWN)
end

return own
