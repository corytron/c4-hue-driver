-- The Sync Box Settings offers of the Hue Sync Box driver (2.0 beta stage 4,
-- #568; docs/hdmi-sync-stage4-design.md §1.4 and §5, design
-- docs/hdmi-sync-design.md §5.8, contracts C1.5 and C2 in
-- docs/hdmi-sync-contracts.md, owner's answer O17; #602,
-- docs/syncbox-awake-design.md 4.9, 7.2, 4.6 and 16.2): the clicks Sync Box
-- Settings lists. The box's wiring setting (in line, behind a receiver, on a
-- receiver's second output) is shown by the driver's Wiring row and changed
-- only by a click here; the rest are the driver's own repairs, offered where
-- the driver does not act by itself.
--
-- Since #602 the box's own automations (its power-save triggers, its input
-- switching and its auto-sync) are no click any more: syncbox/own.lua turns
-- them off by itself and keeps them off for the box's deployment, by the
-- owner's answers AQ1 and AQ5 of 2026-12-04 (#606). "Let Control4 choose
-- inputs" and "Restore the box's input switching" are gone with their row and
-- their Attention; their record (offers.KEY) is no longer written or read
-- here: own.lua reads it once for the migration and deletes it.
--
--   local o = offers.new{ client, poller, persist_get, persist_set,
--                         persist_delete, now, log, resume_offer, resume,
--                         remedy_offer, remedy, cure_watch_offer,
--                         cure_watch_clear, sink_offer, sink_clear,
--                         behavior_busy }
--   o:observe(model)     every good read (syncbox/state.lua's model)
--   o:choices()          -> { { text, value } }: the Sync Box Settings items,
--                        in this order: OFFER_RESUME while resume_offer()
--                        gives a text (#586); the remedy's click while
--                        remedy_offer() gives one (OFFER_REMEDY .. n); the
--                        cure watch's while cure_watch_offer() is true
--                        (OFFER_CURE_WATCH); the sink watch's while
--                        sink_offer() is true (OFFER_SINK); then each wiring
--                        the box can be set to and is not in now
--                        (OFFER_WIRING[w], in WIRING_ORDER); then
--                        OFFER_WIRING_RESTORE while a wiring change of ours can
--                        be put back
--   o:choose(value, done) -> true when `value` is one of them (else false,
--                        done not called); done(ok, text) once, `text` for
--                        Last Action. One PUT /behavior at most, and only for
--                        the wiring; the other choices send none here
--   o:hint()             -> the words for a Sync Box Settings run with no
--                        What picked
--   o:record([kind])     -> a copy of the wiring's recorded previous values,
--                        or nil (kind "wiring", the default and the only one)
--   o:stop()             a PUT still out is forgotten (OnDriverDestroyed)
--
-- The wiring (design 5.8, O17; docs/syncbox-wirings-research.md, W22): the
-- box's arcBypassMode and soloMode (SB62, SB64; soloMode from API level 14),
-- read as syncbox/state.lua does (solo mode first, then ARC bypass, else in
-- line). Each choice sets the keys the box has:
--   wiring:in_line          arcBypassMode 0, soloMode 0
--   wiring:behind_receiver  arcBypassMode 1, soloMode 0 (needs arcBypassMode)
--   wiring:second_output    soloMode 1, arcBypassMode 0 (needs soloMode)
-- offered only when the box is in another wiring and has the key it needs;
-- only the keys that differ are sent. Its Last Action says what the box now
-- does and how Control4's connections must match the cables (the manual's
-- wiring section, wirings research §7.3). The wiring keys describe the
-- cables, not an automation, so they stay a click (design 4.9, AR5).
--   - Never written by itself: only o:choose writes, and only on a click.
--   - Reversible: the values a click changes are recorded before the PUT
--     goes (a lost answer must not lose them), keyed by the box's id, and
--     Restore puts back exactly those values. A second wiring click keeps the
--     values recorded first, so its Restore goes back to the wiring the box
--     had before Control4 first changed it. A refused PUT changed nothing on
--     the box (SB20), so its record is rolled back; a PUT that got no answer
--     may have landed, so its record stays.
--   - Restore sends only the recorded settings the box still has (a key the
--     box lacks is refused whole with 13, SB18, SB62) and says which it
--     skipped; nothing differing means nothing sent. The record goes once
--     the box accepted the PUT, and only then.
--   - A record of another box (the box was replaced, edge cases B7) is never
--     put on this one: it is not offered.
--
-- Resume Sync Now (2.0 beta 5, #586; docs/syncbox-resync-design.md 6.2,
-- 7.4 and 8): when the Resume Guard (syncbox/guard.lua) let a sync go that
-- Control4's plan still wants, resume_offer() returns its short reason ("sync
-- ended with no sign of an HDMI change"), and OFFER_RESUME is listed with
-- it. A pick asks resume() (the driver's: the guard's check, then the
-- wiring's own sync start) -> ok, text, and says that text.
--
-- The driver's repairs (#602), each listed only while its dep says so, each
-- a pick that asks the driver and says its answer (dep() -> ok, text), none a
-- write of this module, so a wiring PUT on its way holds none of them up:
--   - "Wake the box again on HDMI n now" (design 6.4, 7.2): the seat module's
--     cure, offered where it does not run by itself (a sync Control4 did not
--     start, a plan that is not sync, the guard not ARMED, over the budget,
--     the cure watch latched, a music start into an input at risk);
--     "Re-seat HDMI n now" under seat.REMEDY "reseat". remedy_offer() -> {
--     input = n, remedy = "cure" | "reseat", why = text or nil } or nil;
--     remedy(n) -> ok, text. The click is a Control4 start-type intent: the
--     driver sets Control4's last word to start (8.4). A pick of a list opened
--     before the offer moved to another input, or ended, asks nothing.
--   - "Repair a sync with no picture by itself again" (design 7.2): the cure
--     watch latched for this box in line or behind a receiver;
--     cure_watch_offer() -> true while latched; cure_watch_clear() -> ok, text.
--   - "Wake the box while the room is off again" (design 4.6): keep-awake's
--     sink watch latched; sink_offer() -> true while latched; sink_clear() ->
--     ok, text.
--
-- The wiring's record is persisted plain (no secret in it) under WIRING_KEY:
-- { v, box_id, at, values = { arcBypassMode = 0, soloMode = 0 } } [verified:
-- SDK docs-driverworks-api 26.5_persistence/_4-PersistSetValue.md: a table
-- value, nested tables allowed]. PersistSetValue is called without the
-- encrypted argument: the flag goes only when true, and an explicit nil
-- raises on the controller (syncbox/store.lua, #547). PersistGetValue may lag
-- a write made moments before (same page), so the record is read from the
-- storage only once a run and kept in memory. One PUT /behavior is out at a
-- time (design 4.9, the wiring offer's included): a wiring click waits while
-- o.busy or behavior_busy() (the driver's: syncbox/own.lua's PUT out, own.busy)
-- holds, and the driver gates own.lua's settings PUT on o.busy.
--
-- DriverWorks calls: none but the defaults of persist_get, persist_set and
-- persist_delete (C4:PersistGetValue, PersistSetValue, PersistDeleteValue)
-- and of now (C4:GetTime). `client` is syncbox/client.lua's (c:put(path,
-- body, cb), cb(ok, status, decoded, err)), `poller` syncbox/poller.lua's
-- (p:soon(reason), optional).

local num = require("common.num")
local https = require("common.https")

local offers = {}
offers.__index = offers

-- The inputs offer's record before #602: no longer written or read here
-- (syncbox/own.lua migrates it, own.LEGACY_KEY).
offers.KEY = "syncbox_input_offer"
offers.VERSION = 1
offers.PATH = "/behavior"
offers.INPUTS = 4
offers.WIRING_KEY = "syncbox_wiring_offer"
offers.OFFER_WIRING_RESTORE = "wiring:restore"
offers.LABEL_WIRING_RESTORE = "Restore the box's wiring"
offers.OFFER_RESUME = "resume:now"     -- #586
offers.LABEL_RESUME = "Resume Sync Now"
-- #602 (design 6.4, 7.2, 4.6): the driver's repairs.
offers.OFFER_REMEDY = "remedy:"        -- .. the input's number
offers.LABEL_CURE = "Wake the box again on HDMI %d now"
offers.LABEL_RESEAT = "Re-seat HDMI %d now"
offers.OFFER_CURE_WATCH = "cure_watch:clear"
offers.LABEL_CURE_WATCH = "Repair a sync with no picture by itself again"
offers.OFFER_SINK = "sink_watch:clear"
offers.LABEL_SINK = "Wake the box while the room is off again"
offers.UNKNOWN = "\226\128\148" -- an em dash: nothing known (as syncbox/state.lua)
offers.ROW_MAX = https.TEXT_ROW
offers.TEXT_MAX = 400          -- a Last Action text, before its wrap onto (2) to (6)
offers.REASON_MAX = 120        -- the box's own words in a refusal

-- The wirings (design 5.8): the values each sets, the key it needs, and what
-- the box then does with Control4's connections.
offers.WIRING_ORDER = { "in_line", "behind_receiver", "second_output" }
offers.WIRINGS = {
	in_line = {
		name = "In line",
		values = { arcBypassMode = 0, soloMode = 0 },
		does = "Director switches it to each source's HDMI input",
		connect = "connect each source to its HDMI input on the box and the box's HDMI Out to the TV or receiver",
	},
	behind_receiver = {
		name = "Behind a receiver",
		values = { arcBypassMode = 1, soloMode = 0 },
		needs = "arcBypassMode",
		does = "every source reaches it from the receiver on HDMI 1",
		connect = "connect the receiver's HDMI output to the box's HDMI 1 and the box's HDMI Out to the TV",
	},
	second_output = {
		name = "From a receiver's second output",
		values = { soloMode = 1, arcBypassMode = 0 },
		needs = "soloMode",
		does = "it follows a room (Follow Room) and Director routes nothing through it",
		connect = "connect the receiver's second HDMI output to the box's HDMI 1 if its driver offers one, and never "
			.. "connect the box's HDMI Out",
	},
}
offers.OFFER_WIRING = {}
for _, w in ipairs(offers.WIRING_ORDER) do
	offers.OFFER_WIRING[w] = "wiring:" .. w
end
-- The wiring keys: the box's name and the model's (syncbox/state.lua).
offers.WIRING_FIELDS = { { key = "arcBypassMode", field = "arc_bypass" }, { key = "soloMode", field = "solo" } }

-- The client's own refusals: nothing reached the box (syncbox/client.lua).
local NOT_SENT = { ["not paired"] = true, ["no box address"] = true, busy = true,
	["invalid request path"] = true }

-- Per kind of record: its storage key and the keys it may hold (the wiring
-- only since #602).
local RECORDS = {
	wiring = { key = offers.WIRING_KEY, known = { arcBypassMode = true, soloMode = true }, what = "wiring" },
}

local function default_get(name)
	return C4:PersistGetValue(name)
end

local function default_set(name, value)
	return C4:PersistSetValue(name, value)
end

local function default_delete(name)
	return C4:PersistDeleteValue(name)
end

local function default_now()
	local ok, ms = pcall(C4.GetTime, C4)
	if ok and type(ms) == "number" then
		return ms
	end
	return os.time() * 1000
end

function offers.new(deps)
	deps = deps or {}
	return setmetatable({
		client = deps.client,
		poller = deps.poller,
		persist_get = deps.persist_get or default_get,
		persist_set = deps.persist_set or default_set,
		persist_delete = deps.persist_delete or default_delete,
		now = deps.now or default_now,
		log = deps.log or require("common.log"),
		resume_offer = deps.resume_offer,
		resume = deps.resume,
		deps = deps,
		model = nil,
		recs = {},       -- kind -> the record in memory (false: none)
		busy = false,    -- a PUT of ours is out
		gen = 0,         -- bumped by stop(): a late answer changes nothing
	}, offers)
end

-- The settings ---------------------------------------------------------------------

-- The wiring keys the box has in `model`: { { key, on } }; nil when the read
-- carried no behavior.
function offers.wiring_settings(model)
	local b = type(model) == "table" and type(model.behavior) == "table" and model.behavior or nil
	if not b then
		return nil
	end
	local out = {}
	for _, s in ipairs(offers.WIRING_FIELDS) do
		if b[s.field] ~= nil then
			out[#out + 1] = { key = s.key, kind = s.key, on = b[s.field] == true }
		end
	end
	return out
end

local function settings_of(_, model)
	return offers.wiring_settings(model)
end

-- The wiring the flags make, as syncbox/state.lua reads them.
local function wiring_of(flags)
	if flags.soloMode == 1 then
		return "second_output"
	elseif flags.arcBypassMode == 1 then
		return "behind_receiver"
	end
	return "in_line"
end

-- "ARC bypass and solo mode off", "ARC bypass on, solo mode off": what a
-- wiring sets, for the keys `have` holds.
local function flags_text(w, have)
	local v = offers.WIRINGS[w].values
	local arc, solo = have.arcBypassMode ~= nil, have.soloMode ~= nil
	if w == "in_line" then
		return arc and solo and "ARC bypass and solo mode off" or arc and "ARC bypass off" or "solo mode off"
	end
	local parts = {}
	for _, s in ipairs(w == "second_output" and { "soloMode", "arcBypassMode" } or { "arcBypassMode", "soloMode" }) do
		if have[s] ~= nil then
			parts[#parts + 1] = (s == "soloMode" and "solo mode " or "ARC bypass ") .. (v[s] == 1 and "on" or "off")
		end
	end
	return table.concat(parts, ", ")
end

local function by_key(list)
	local out = {}
	for _, s in ipairs(list or {}) do
		out[s.key] = s
	end
	return out
end

-- { [key] = 0 | 1 } of the settings `list` holds.
local function flags_of(list)
	local out = {}
	for _, s in ipairs(list or {}) do
		out[s.key] = s.on and 1 or 0
	end
	return out
end

-- "ARC bypass, solo mode": the wiring keys in words.
local function wiring_keys_text(keys)
	local parts = {}
	for _, key in ipairs(keys) do
		parts[#parts + 1] = key == "soloMode" and "solo mode" or "ARC bypass"
	end
	return table.concat(parts, ", ")
end

-- The PUT /behavior body of `values` ({ [key] = 0 | 1 }): box-wide keys at the
-- top, an input's under "inputN" (SB60: no /behavior/inputN path).
function offers.body(values)
	local body, count = {}, 0
	for key, v in pairs(values) do
		local n, kind = tostring(key):match("^(input%d)%.(%a+)$")
		if n then
			body[n] = body[n] or {}
			body[n][kind] = v
		else
			body[key] = v
		end
		count = count + 1
	end
	return body, count
end

-- The record ---------------------------------------------------------------------------

-- A stored record as it may be used, or nil (an older build, a bug, a
-- hand-edited store): the box id 12 hex digits, values 0 or 1 under known
-- keys only, at least one.
local function check_record(r, known)
	if type(r) ~= "table" or r.v ~= offers.VERSION then
		return nil
	end
	local id = type(r.box_id) == "string" and #r.box_id == 12 and not r.box_id:find("%X") and r.box_id:upper()
	if not id or type(r.values) ~= "table" then
		return nil
	end
	local values, any = {}, false
	for key, v in pairs(r.values) do
		local flag = num.int(v, 0, 1)
		if known[key] and flag ~= nil and num.finite(v) == flag then
			values[key] = flag
			any = true
		end
	end
	if not any then
		return nil
	end
	return { v = offers.VERSION, box_id = id, at = num.int(r.at, 0), values = values }
end

local function copy_record(r)
	if not r then
		return nil
	end
	local values = {}
	for k, v in pairs(r.values) do
		values[k] = v
	end
	return { v = r.v, box_id = r.box_id, at = r.at, values = values }
end

function offers:load(kind)
	kind = kind or "wiring"
	local r = RECORDS[kind]
	if not r then
		return nil
	end
	if self.recs[kind] == nil then
		local ok, value = pcall(self.persist_get, r.key)
		local rec = ok and check_record(value, r.known) or nil
		if ok and value ~= nil and rec == nil then
			self.log.warn("Sync box: the recorded %s are not usable; Restore has nothing to put back", r.what)
		end
		self.recs[kind] = rec or false
	end
	return self.recs[kind] or nil
end

function offers:save(rec, kind)
	kind = kind or "wiring"
	local r = RECORDS[kind]
	self.recs[kind] = rec or false
	local ok, err
	if rec then
		ok, err = pcall(self.persist_set, r.key, copy_record(rec))
	else
		ok, err = pcall(self.persist_delete, r.key)
	end
	if not ok then
		self.log.warn("Sync box: could not store the %s: %s", r.what, tostring(err))
	end
end

function offers:record(kind)
	return copy_record(self:load(kind))
end

-- The record of the box read last, or nil.
function offers:own_record(kind)
	local rec = self:load(kind)
	local id = type(self.model) == "table" and self.model.id or nil
	if rec and id and rec.box_id == id then
		return rec
	end
	return nil
end

-- The recorded keys whose value differs from the box's now (the box has
-- them), and the recorded keys the box lacks now.
function offers:restorable(kind)
	local rec = self:own_record(kind)
	if not rec then
		return nil
	end
	local have = by_key(settings_of(kind, self.model))
	local differ, missing = {}, {}
	for key, v in pairs(rec.values) do
		local s = have[key]
		if not s then
			missing[#missing + 1] = key
		elseif (s.on and 1 or 0) ~= v then
			differ[#differ + 1] = key
		end
	end
	table.sort(differ)
	table.sort(missing)
	return differ, missing
end

-- The surface -----------------------------------------------------------------------------

function offers:observe(model)
	if type(model) == "table" then
		self.model = model
	end
end

local function cap(s, max)
	return https.peer_text(s, max or offers.TEXT_MAX)
end

-- A dep of the driver's, under pcall: its answers, or nil (absent, or it
-- raised, which the log says).
function offers:ask(name, ...)
	local f = self.deps[name]
	if type(f) ~= "function" then
		return nil
	end
	local res = { pcall(f, ...) }
	if not res[1] then
		self.log.warn("Sync box: Sync Box Settings: %s failed: %s", name, tostring(res[2]))
		return nil
	end
	return unpack(res, 2)
end

-- The remedy's click while the driver offers it: { input = n, remedy =
-- "cure" | "reseat", why } with n 1 to INPUTS, else nil.
function offers:remedy_now_offer()
	local o = self:ask("remedy_offer")
	if type(o) ~= "table" then
		return nil
	end
	local n = num.int(o.input, 1, offers.INPUTS)
	if not n or num.finite(o.input) ~= n then
		return nil
	end
	return { input = n, remedy = o.remedy == "reseat" and "reseat" or "cure",
		why = type(o.why) == "string" and o.why ~= "" and o.why or nil }
end

local function remedy_label(o)
	return string.format(o.remedy == "reseat" and offers.LABEL_RESEAT or offers.LABEL_CURE, o.input)
end

function offers:choices()
	local out = {}
	local resume = self:resume_text()
	if resume then
		out[1] = { text = cap(string.format("%s (%s)", offers.LABEL_RESUME, resume), 240), value = offers.OFFER_RESUME }
	end
	local remedy = self:remedy_now_offer()
	if remedy then
		local label = remedy_label(remedy)
		out[#out + 1] = { text = cap(remedy.why and string.format("%s (%s)", label, remedy.why) or label, 240),
			value = offers.OFFER_REMEDY .. remedy.input }
	end
	if self:ask("cure_watch_offer") == true then
		out[#out + 1] = { text = offers.LABEL_CURE_WATCH, value = offers.OFFER_CURE_WATCH }
	end
	if self:ask("sink_offer") == true then
		out[#out + 1] = { text = offers.LABEL_SINK, value = offers.OFFER_SINK }
	end
	local have = flags_of(offers.wiring_settings(self.model))
	for _, w in ipairs(offers.WIRING_ORDER) do
		if self:wiring_changes(w) then
			out[#out + 1] = { text = cap(string.format("Set the box to %s (%s)", offers.WIRINGS[w].name,
				flags_text(w, have)), 240), value = offers.OFFER_WIRING[w] }
		end
	end
	local back = self:restorable("wiring")
	if back and #back > 0 then
		out[#out + 1] = { text = cap(string.format("%s (back to %s)", offers.LABEL_WIRING_RESTORE,
			offers.WIRINGS[self:restored_wiring(back)].name), 240), value = offers.OFFER_WIRING_RESTORE }
	end
	return out
end

-- The words for a Sync Box Settings run with no What picked.
function offers:hint()
	local labels = {}
	for _, item in ipairs(self:choices()) do
		labels[#labels + 1] = item.text
	end
	if #labels == 0 then
		return "Sync Box Settings: nothing is offered now"
	end
	return cap("Sync Box Settings: pick one under What (" .. table.concat(labels, "; ") .. ")")
end

-- The changes setting wiring `w` makes on the box read last ({ [key] = {
-- from, to } }), or nil and why it is not offered: not read, the key it
-- needs missing, or the box already in that wiring.
function offers:wiring_changes(w)
	local list = offers.wiring_settings(self.model)
	if not list or not (type(self.model) == "table" and self.model.id) then
		return nil, "unread"
	end
	local have, def = flags_of(list), offers.WIRINGS[w]
	if def.needs and have[def.needs] == nil then
		return nil, "lacks"
	end
	if wiring_of(have) == w then
		return nil, "same"
	end
	local changes, any = {}, false
	for key, to in pairs(def.values) do
		if have[key] ~= nil and have[key] ~= to then
			changes[key] = { from = have[key], to = to }
			any = true
		end
	end
	if not any then
		return nil, "same"
	end
	return changes
end

-- The wiring the box would have with the recorded values of `keys` put back.
function offers:restored_wiring(keys)
	local flags = flags_of(offers.wiring_settings(self.model))
	local rec = self:own_record("wiring")
	for _, key in ipairs(keys) do
		flags[key] = rec and rec.values[key] or flags[key]
	end
	return wiring_of(flags)
end

-- The clicks --------------------------------------------------------------------------------

-- done(ok, text), once, under pcall.
function offers:say(done, ok, text)
	if done then
		local okc, err = pcall(done, ok, cap(text))
		if not okc then
			self.log.warn("Sync box: Sync Box Settings' answer failed: %s", tostring(err))
		end
	end
end

-- The box's words in a refusal: its message, else the client's text.
local function reason_of(decoded, err)
	local msg = type(decoded) == "table" and decoded.message or nil
	return https.peer_text(msg ~= nil and msg or err or "no reason given", offers.REASON_MAX)
end

-- One PUT /behavior; then(outcome, why) with outcome "ok", "refused" (the
-- box answered 4xx: nothing changed, SB20), "not sent" (the client refused
-- it) or "unknown" (no answer or a 5xx: it may have landed).
function offers:put(values, after)
	local body = offers.body(values)
	local gen = self.gen
	self.busy = true
	local ok, err = pcall(self.client.put, self.client, offers.PATH, body, function(okp, status, decoded, perr)
		if gen ~= self.gen then
			return
		end
		self.busy = false
		local code = num.int(status, 100, 599)
		if okp then
			return after("ok")
		end
		if code and code >= 400 and code < 500 then
			return after("refused", reason_of(decoded, perr))
		end
		if code == nil and NOT_SENT[tostring(perr)] then
			return after("not sent", tostring(perr))
		end
		return after("unknown", code and ("HTTP " .. code) or https.peer_text(perr or "no answer", offers.REASON_MAX))
	end)
	if not ok then
		self.busy = false
		self.log.warn("Sync box: the wiring write could not be sent: %s", tostring(err))
		after("not sent", "the request could not be made")
	end
end

function offers:soon()
	if self.poller and self.poller.soon then
		pcall(self.poller.soon, self.poller, "command")
	end
end

-- Record the values `changes` replaces ({ [key] = { from, to } }; a key
-- already recorded keeps the value recorded first), then send the `to`
-- values in one PUT. Record first: an answer that never comes must not lose
-- the box's values; a refusal changed nothing (SB20), so the record is
-- rolled back.
function offers:change(kind, changes, done, sent_text, row)
	local before = self:load(kind)
	local rec = copy_record(self:own_record(kind)) or { v = offers.VERSION, box_id = self.model.id, values = {} }
	rec.at = num.int(self.now(), 0)
	local values = {}
	for key, c in pairs(changes) do
		if rec.values[key] == nil then
			rec.values[key] = c.from
		end
		values[key] = c.to
	end
	self:save(rec, kind)
	self:put(values, function(outcome, why)
		if outcome == "ok" then
			self:soon()
			return self:say(done, true, sent_text)
		end
		if outcome == "refused" or outcome == "not sent" then
			self:save(before and copy_record(before) or nil, kind)
			return self:say(done, false, string.format("Not changed: %s (%s)", outcome == "refused"
				and "the box refused the change" or "nothing was sent to the box", why))
		end
		self:soon()
		self:say(done, false, string.format("Not confirmed: the box did not answer (%s); %s shows what it does after "
			.. "the next read", why, row))
	end)
end

-- What the box does in wiring `w`, and how Control4's connections must match.
local function wiring_words(w, have)
	local def = offers.WIRINGS[w]
	return string.format("the box is now %s (%s): %s. Control4's connections must match the cables: %s", def.name,
		flags_text(w, have), def.does, def.connect)
end

function offers:set_wiring(w, done)
	local changes, why = self:wiring_changes(w)
	local def = offers.WIRINGS[w]
	if why == "unread" then
		return self:say(done, false, "Not changed: the box's settings have not been read yet; try again in a moment")
	elseif why == "lacks" then
		return self:say(done, false, string.format("Not changed: this box has no %s setting, so it cannot be set to %s",
			wiring_keys_text({ def.needs }), def.name))
	elseif why == "same" then
		return self:say(done, true, string.format("Nothing to change: the box is already %s", def.name))
	end
	local have = flags_of(offers.wiring_settings(self.model))
	self.log.info("Sync box: setting the box's wiring to %s (%s)", def.name, flags_text(w, have))
	self:change("wiring", changes, done, string.format("Sent: %s (Sync Box Settings: %s puts it back)",
		wiring_words(w, have), offers.LABEL_WIRING_RESTORE), "the Wiring row")
end

-- The texts of the wiring's Restore.
local RESTORE_TEXTS = {
	wiring = {
		none = "Nothing to restore: Sync Box Settings has not changed this box's wiring",
		same = function(self)
			return string.format("Nothing to put back: the box already has its own wiring (%s)",
				offers.WIRINGS[self:restored_wiring({})].name)
		end,
		done = function(self, differ)
			local w = self:restored_wiring(differ)
			local flags = flags_of(offers.wiring_settings(self.model))
			return "Restored the box's wiring: " .. wiring_words(w, flags)
		end,
		missing = wiring_keys_text,
	},
}

function offers:restore(done, kind)
	kind = kind or "wiring"
	local texts = RESTORE_TEXTS[kind]
	local differ, missing = self:restorable(kind)
	if not differ then
		return self:say(done, false, texts.none)
	end
	local skipped = #missing > 0 and string.format(" (not on the box any more: %s)", texts.missing(missing)) or ""
	if #differ == 0 then
		self:save(nil, kind)
		return self:say(done, true, texts.same(self) .. skipped)
	end
	local rec = self:own_record(kind)
	local values = {}
	for _, key in ipairs(differ) do
		values[key] = rec.values[key]
	end
	local done_text = texts.done(self, differ) .. skipped
	self.log.info("Sync box: %s", done_text)
	self:put(values, function(outcome, why)
		if outcome == "ok" then
			self:save(nil, kind)
			self:soon()
			return self:say(done, true, done_text)
		end
		if outcome == "unknown" then
			self:soon()
			return self:say(done, false, string.format("Not confirmed: the box did not answer (%s); Restore can be run "
				.. "again", why))
		end
		self:say(done, false, string.format("Not restored: %s (%s)", outcome == "refused" and "the box refused the change"
			or "nothing was sent to the box", why))
	end)
end

-- value -> the wiring it sets.
local WIRING_OF_VALUE = {}
for w, v in pairs(offers.OFFER_WIRING) do
	WIRING_OF_VALUE[v] = w
end

-- Resume Sync Now (#586) -------------------------------------------------------------------

-- The guard's short reason while it offers Resume Sync Now, else nil.
function offers:resume_text()
	if type(self.resume_offer) ~= "function" then
		return nil
	end
	local ok, text = pcall(self.resume_offer)
	if not ok then
		self.log.warn("Sync box: whether to offer Resume Sync Now could not be told: %s", tostring(text))
		return nil
	end
	return type(text) == "string" and text ~= "" and text or nil
end

function offers:resume_now(done)
	if not self:resume_text() or type(self.resume) ~= "function" then
		return self:say(done, false, "Resume Sync Now: nothing to resume any more (Control4 started or stopped "
			.. "the sync meanwhile, or its plan changed); open the What list again")
	end
	local ok, fine, text = pcall(self.resume)
	if not ok then
		self.log.warn("Sync box: Resume Sync Now failed: %s", tostring(fine))
		return self:say(done, false, "Resume Sync Now: not started (an error; see the Lua output)")
	end
	fine = fine == true
	if type(text) ~= "string" or text == "" then
		text = fine and "Resume Sync Now: starting sync again" or "Resume Sync Now: not started"
	end
	return self:say(done, fine, text)
end

-- The driver's repairs (#602) ----------------------------------------------------------------

-- A pick of a repair: the driver's dep `name`(...) -> ok, text, said as
-- its answer; `default` the words of each outcome when it gives none.
function offers:repair(done, name, label, default_ok, ...)
	if type(self.deps[name]) ~= "function" then
		return self:say(done, false, label .. ": not offered any more; open the What list again")
	end
	local res = { pcall(self.deps[name], ...) }
	if not res[1] then
		self.log.warn("Sync box: %s failed: %s", label, tostring(res[2]))
		return self:say(done, false, label .. ": not done (an error; see the Lua output)")
	end
	local fine, text = res[2] == true, res[3]
	if type(text) ~= "string" or text == "" then
		text = fine and default_ok or (label .. ": not done")
	end
	return self:say(done, fine, text)
end

-- The remedy's click: "remedy:<n>", asked only while the driver still
-- offers it on that input.
function offers:remedy_pick(value, done)
	local n = num.int(value:sub(#offers.OFFER_REMEDY + 1), 1, offers.INPUTS)
	local o = self:remedy_now_offer()
	if not (o and n and o.input == n) then
		return self:say(done, false, "Nothing to repair any more on that input (the sync has its picture, or Control4 "
			.. "acted meanwhile); open the What list again")
	end
	local label = remedy_label(o)
	self.log.info("Sync box: Sync Box Settings: %s", label)
	return self:repair(done, "remedy", label, o.remedy == "reseat" and string.format("Re-seating HDMI %d", n)
		or string.format("Waking the box again on HDMI %d", n), n)
end

function offers:choose(value, done)
	if value == offers.OFFER_RESUME then
		self:resume_now(done)
		return true
	end
	if type(value) == "string" and value:sub(1, #offers.OFFER_REMEDY) == offers.OFFER_REMEDY then
		self:remedy_pick(value, done)
		return true
	end
	if value == offers.OFFER_CURE_WATCH then
		if self:ask("cure_watch_offer") ~= true then
			self:say(done, true, "Nothing to change: the driver already repairs a sync with no picture by itself")
		else
			self:repair(done, "cure_watch_clear", offers.LABEL_CURE_WATCH,
				"The driver repairs a sync with no picture by itself again on this box")
		end
		return true
	end
	if value == offers.OFFER_SINK then
		if self:ask("sink_offer") ~= true then
			self:say(done, true, "Nothing to change: the driver already wakes the box while the room is off")
		else
			self:repair(done, "sink_clear", offers.LABEL_SINK, "The driver wakes the box again while the room is off")
		end
		return true
	end
	local w = WIRING_OF_VALUE[value]
	if value ~= offers.OFFER_WIRING_RESTORE and not w then
		return false
	end
	if self.busy or self:ask("behavior_busy") == true then
		self:say(done, false, "Not changed: the last Sync Box Settings change is still on its way to the box")
		return true
	end
	if value == offers.OFFER_WIRING_RESTORE then
		self:restore(done, "wiring")
	else
		self:set_wiring(w, done)
	end
	return true
end

function offers:stop()
	self.gen = self.gen + 1
	self.busy = false
end

return offers
