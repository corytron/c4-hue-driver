-- The sources a Hue Sync Box carries, and the sync mode each calls for (2.0
-- beta stage 3, #557): docs/hdmi-sync-stage3-design.md §4, research
-- docs/syncbox-wirings-research.md §2 (a source's kind; Listen), §3.2 (the
-- bindings upstream), §5 W21 and §7.2 (the precedence, Source Sync Modes,
-- the action Set Source Sync Mode). #609, docs/syncbox-restore-design.md
-- section 3 and 5.8: the lifecycle of a stored mode (SL1 to SL15, SC1 to
-- SC40): a fingerprint per entry, one classifier, offers that are
-- re-validated at the click, holds, declines and Forget gone sources.
--
--   local s = sources.new{ get_devices, bound_provider, display_name,
--                          persist_get, persist_set, log, time }
--                    time() → os.time() (the default): the `at` of an entry.
--   s:describe(id)   → { id, name, proxy_kind, driver_file, room_id,
--                    room_name, protocol_id, ids, unnamed } | nil, "gone" |
--                    "error"
--                    proxy_kind: the proxy's driver file without its
--                    extension, lower case ("tv", "dvd", "tuner"); nil for a
--                    combo driver. driver_file: the protocol driver's file
--                    ("sony_ps5.c4z"), lower case; the combo driver's own.
--                    ids: the id, its protocol's and its proxies' ids (a
--                    room path may name either). room_name: GetDevices'
--                    roomName, capped (nil when empty). unnamed: true when
--                    neither name read answered and `name` is the fallback
--                    "device N", which is never stored (SC5).
--   s:upstream(box_id)  → { inputs = { [n] = description }, sources = {
--                    description with via = n, via_binding = b }, ids = {
--                    [id] = true }, connected = { n, ... }, first_input = n }:
--                    what feeds the box's HDMI n (video 1000 + n − 1,
--                    contracts C1.2) and, behind it, what feeds that device's
--                    inputs 1000 to 1099 (research §3.2: the candidates, not
--                    the current source); via_binding is the input b of the
--                    receiver the source feeds. connected: the sorted inputs
--                    that have a provider (absent with no box id);
--                    first_input only when exactly one does (SL9, SC20:
--                    several connections give no target). `box_id` is the
--                    box's avswitch proxy id: the SDK asks for the proxy's id
--                    on a device with proxies [verified: API
--                    32_serial_network_device/_4-GetBoundProviderDevice].
--   s:mode_for(selection, wiring, input)  → mode, how. mode "video" |
--                    "game" | "music" | "none" (Do not sync), or nil when
--                    nothing is selected. The precedence (research §7.2):
--                    in line (`input` = { n, setting, type, audio_only }):
--                      HDMI n Sync Mode ("set") > an audio-only route
--                      ("route") > the box's input type ("type") > Video
--                      ("default");
--                    behind a receiver and on the second output (`selection`
--                    = the room's state { selected, kind }, or { id, kind },
--                    or an id): the source's Source Sync Mode ("set", never
--                    a held one) > Listen → Music ("listen") > Game guessed
--                    from the driver's file name ("guess", GAME_GUESS) > a
--                    tuner, CD or disc changer proxy → Music ("kind") > Video
--                    ("default").
--   s:setting(id)    the stored mode of a source, or nil (Automatic, or a
--                    held entry): by the id, else by another id of the same
--                    device that the last pass described (SL1). No request.
--   s:held(id)       nil | { mode, stored_name, name }: the entry is held
--                    (SL3): the id now names another device.
--   s:set_mode(id, text)  the action Set Source Sync Mode: text one of
--                    SETTINGS → true, Last Action text | false, reason.
--                    Stored by device id with its fingerprint (SL2;
--                    PersistSetValue, a table [verified: API
--                    26.5_persistence/_4-PersistSetValue]); an entry of the
--                    same device under another of its ids moves to this id;
--                    Automatic removes it. The refusal at the cap names the
--                    gone entries (SC15).
--   s:saw(id)        a source seen selected in the followed room (this run)
--   s:classify(id, entry, d, present)  → "same" | "renamed" |
--                    "driver_changed" | "held" | "gone" (SL3, the one
--                    classifier); `d` the device now at the id (nil: gone),
--                    `present` the pass's described devices (for twins).
--   s:reconcile(box_id, up)  → { kept, renamed, held, gone, changed,
--                    unknown, offers, saved, line }: one pass (below) and the
--                    log line of 3.5 ("source modes: 5 kept, 1 renamed, 1
--                    held, 2 gone; connected: 1,2"); changed counts the
--                    entries whose driver changed. The caller logs `line`.
--   s:candidates(box_id, up)  → { { id, name, setting, gone, description,
--                    held, stored, slot, room, duplicate } } sorted by name:
--                    the sources upstream, the ones seen, the ones stored
--                    (one item per device); for the action's Source list.
--                    held: the held record; setting is nil for it.
--                    duplicate: another item has the same name (SC10).
--   s:summary(box_id, up)  the Source Sync Modes row: "Apple TV: Video; PS5:
--                    Game (guessed from its driver); Turntable: Music";
--                    a stored source whose device is gone reads "(device
--                    gone)" (W21), a held one "Turntable: Video (the Game
--                    stored for Game Console is held)"
--   s:entry_text(item)  one row or Source list item (3.5), 96 bytes at most
--   s:keep_text(item)   the Source list item of a held entry ("Held: ...")
--   s:offers(box_id, up)  SL5: → { { from_id, to_id, name, mode, signal =
--                    "name" | "slot", slot, stored_name, text, list_text,
--                    decline_text } }. text is the Last Action text (W21's
--                    wording), list_text the Source list item ("Offer:
--                    ..."), decline_text the "Not this one" item. Offered
--                    only; a declined one is left out until the next start.
--   s:accept(from_id, to_id[, box_id, up])  the offer taken (one click),
--                    re-validated against a fresh pass (SL6): → true |
--                    false, "that offer is gone". box_id defaults to the
--                    last pass's.
--   s:keep(id)       the click on a held entry: → true, Last Action text |
--                    false; the fingerprint is refreshed, the mode applies.
--   s:decline(from_id)  SL5: → true, Last Action text | false; memory only.
--   s:forget_gone([box_id, up])  the click: every gone entry with no waiting
--                    offer is forgotten (SL15) → n, Last Action text.
--   s:gone_count()   → n, offered_n (the last pass's)
--   s:forget_text()  the Source list item, or nil when nothing is gone
--   s:attention(box_id, short)  the Status tail of 3.5 from the last pass's
--                    cache, no request: "sources: 1 offer waits, 1 mode
--                    held"; the long form ("Source Sync Modes: ... (see Set
--                    Source Sync Mode)") only when `short` is false.
--   s:source_list(box_id, up)  the Source list as { { text, value } }:
--                    offers ("offer:<from>:<to>") each with its decline
--                    ("decline:<from>"), held entries ("keep:<id>"), every
--                    candidate ("source:<id>"), "forget:gone".
--
-- One pass (SL11, SL14): candidates, summary, offers, reconcile,
-- source_list, accept and forget_gone each describe every stored and seen
-- source once, classify every stored entry by SL3, refresh the fingerprint
-- of a same, renamed or driver changed entry (never on sight, never to
-- "device N"), keep the held ones in memory, and cache the offers and the
-- counts for attention. `up` (an upstream() answer) saves the walk of the
-- box's bindings; nil walks once. A lookup that errors is "unknown" and
-- changes nothing (SL4); nothing is ever pruned but by a click.
--
-- Control4 has no game console proxy [verified: the proxy guide's folder
-- list, ~/c4-tools/reference/docs-driverworks-proxyprotocol/source/
-- includes/], so outside the in-line wiring Game comes from the dealer's
-- setting or from a hint in the protocol driver's file name (GAME_HINTS).
-- The display name is the dealer's text and is never used for it. The proxy
-- names tv, tuner, tunerXM, receiver, dvd and discchanger are the SDK's
-- [verified: docs-driverworks-fundamentals 8_proxies_and_proxy_types/
-- _1-SINGLEANDMULTIPROXIES]; that a proxy's driver file is "<proxy>.c4i" is
-- the house's reading for light_v2 [house: docs/design.md "Project APIs"]
-- and assumed for the others; "cdplayer" is [assumed].
--
-- GetDevices' shapes [verified: API 22_miscellaneous/_9-GetDevices examples
-- 1 to 3; house: roomId a number, the filter a string]: from a proxy id,
-- the proxy's driverFileName and a `protocol` table { [id] = {
-- driverFileName, deviceName } }; from a protocol id, its driverFileName and
-- a `proxies` table; a combo driver neither; roomName the room's name
-- [verified: the same page]. Every value is checked: ids through
-- common/num.lua, names capped with https.peer_text (NAME_MAX), file names
-- lower case, at most FILE_MAX bytes of [%w_.-].

local num = require("common.num")
local https = require("common.https")

local sources = {}

sources.NAME_MAX = 64
sources.FILE_MAX = 64
sources.ID_MAX = 2147483647
sources.INPUTS = 4                -- HDMI 1 to 4 (contracts C1.2)
sources.VIDEO_INPUT_FIRST = 1000  -- the box's video inputs 1000 to 1003
sources.UPSTREAM_INPUTS = 100     -- a receiver's inputs walked: 1000 to 1099 (research §3.2)
sources.STORE_KEY = "syncbox_source_modes"
sources.STORE_MAX = 64            -- sources with a setting of their own
sources.SEEN_MAX = 64
sources.SUMMARY_MAX = 16          -- entries in Source Sync Modes before "and N more"
sources.PROXIES_READ = 16         -- entries of a device's proxies table looked at
sources.ENTRY_MAX = 96            -- a Source list item (3.5)
sources.SLOT_MAX = 16             -- "<n>:<binding>" (3.2, the slot)

-- Provisional owner answer 3 (#536, contract §2): Game guessed from a source
-- driver's file name is applied as part of Automatic and shown as a guess.
-- "offer" shows the guess without applying it. One line.
sources.GAME_GUESS = "apply"
sources.GAME_HINTS = { "xbox", "playstation", "nintendo" }   -- research §2.1
-- "cd" and the CD player's other names: probe P10/P11 showed a Denon CD player
-- listed as Video in Source Sync Modes (#557).
sources.MUSIC_PROXIES = { tuner = true, tunerxm = true, discchanger = true, cdplayer = true, cd = true,
	cd_player = true, digital_audio = true }
-- The box's input types (docs/syncbox-api-research.md §2.7; design 5.3).
sources.GAME_TYPES = { game = true, xbox = true, playstation = true, nintendoswitch = true }
sources.MUSIC_TYPES = { music = true, avreceiver = true, soundbar = true, speaker = true }

-- The action's Mode list and the HDMI n Sync Mode values (contracts C1.4).
sources.SETTINGS = { "Automatic", "Video", "Game", "Music", "Do not sync" }
local SETTING_MODE = { video = "video", game = "game", music = "music", ["do not sync"] = "none" }
sources.LABEL = { video = "Video", game = "Game", music = "Music", none = "Do not sync" }
local MODES = { video = true, game = true, music = true, none = true }

sources.OFFER_GONE = "that offer is gone"

-- The verdicts of SL3 and the counts reconcile gives for them.
local COUNT_OF = { same = "kept", renamed = "renamed", driver_changed = "changed", held = "held", gone = "gone",
	unknown = "unknown" }

local function cap(text)
	if text == nil then
		return nil
	end
	return https.peer_text(text, sources.NAME_MAX)
end

local function fit(text)
	return https.peer_text(text, sources.ENTRY_MAX)
end

local function check_file(v)
	if type(v) ~= "string" or #v < 1 or #v > sources.FILE_MAX then
		return nil
	end
	v = v:lower()
	if not v:match("^[%w_%.%-]+$") then
		return nil
	end
	return v
end

-- A driver file's name as Control4 gives it, without its one extension; nil
-- when nothing is left. Only for a name fresh from Control4: a stored kind is
-- a base name already, and its own name may end in an extension.
local function base_of(file)
	file = check_file(file)
	return file and check_file((file:gsub("%.c4[iz]$", ""))) or nil
end

local function check_slot(v)
	if type(v) ~= "string" or #v > sources.SLOT_MAX or not v:match("^%d+:%d+$") then
		return nil
	end
	return v
end

local function check_room(v)
	if type(v) ~= "string" or v == "" then
		return nil
	end
	local room = cap(v)
	return room ~= "" and room or nil
end

local function check_at(v)
	v = num.finite(v)
	if v == nil or v < 0 or v > num.TIME_MAX or v ~= math.floor(v) then
		return nil
	end
	return v
end

-- A setting's text ("Game", "do not sync") → "game", "none"; "automatic" →
-- false; anything else nil.
local function setting_mode(text)
	if type(text) ~= "string" then
		return nil
	end
	local key = text:sub(1, 32):lower():match("^%s*(.-)%s*$")
	if key == "automatic" then
		return false
	end
	return SETTING_MODE[key]
end
sources.setting_mode = setting_mode

local S = {}
S.__index = S

function sources.new(deps)
	deps = deps or {}
	return setmetatable({
		get_devices = deps.get_devices or function(filter)
			return C4:GetDevices(filter)
		end,
		bound_provider = deps.bound_provider or function(device, binding)
			return C4:GetBoundProviderDevice(device, binding)
		end,
		display_name = deps.display_name or function(id)
			return C4:GetDeviceDisplayName(id)
		end,
		get = deps.persist_get or function(name)
			return C4:PersistGetValue(name)
		end,
		set = deps.persist_set or function(name, value)
			return C4:PersistSetValue(name, value)
		end,
		time = deps.time or os.time,
		log = deps.log or require("common.log"),
		memory = nil,
		seen = {},
		seen_count = 0,
		holds = {},        -- stored id → { mode, stored_name, name }: held by the last pass (SL3)
		alias = {},        -- another id of a stored entry's device → the stored id (SL1)
		slots = {},        -- id → "<n>:<binding>" of the last pass's upstream sources
		declined = {},     -- gone stored id → true: its offer declined until the next start (SL5)
		offer_cache = {},  -- the last pass's waiting offers
		counts = nil,      -- the last pass's counts (attention, gone_count)
		last_box = nil,    -- the box id of the last pass that had one (accept, forget_gone)
		held_said = {},    -- stored id → true: its hold was logged
	}, S)
end

local function id_of(v)
	return num.int(v, 1, sources.ID_MAX)
end

function S:now()
	local ok, t = pcall(self.time)
	return ok and check_at(math.floor(tonumber(t) or 0)) or 0
end

-- Describing a device ---------------------------------------------------------------

function S:describe(id)
	id = id_of(id)
	if not id then
		return nil, "error"
	end
	local ok, t = pcall(self.get_devices, { DeviceIds = tostring(id) })
	if not ok or type(t) ~= "table" then
		return nil, "error"
	end
	local e = t[id]
	if e == nil then
		e = t[tostring(id)]
	end
	if type(e) ~= "table" then
		return nil, "gone"
	end
	local d = { id = id, ids = { [id] = true }, room_id = num.int(e.roomId, 1, sources.ID_MAX),
		room_name = check_room(e.roomName) }
	local name = e.deviceName
	if type(name) ~= "string" or name == "" then
		local got, display = pcall(self.display_name, id)
		name = got and type(display) == "string" and display ~= "" and display or nil
	end
	d.name = cap(name)
	if d.name == nil or d.name == "" then
		d.name, d.unnamed = string.format("device %d", id), true
	end
	local proxy_file, driver_file
	if type(e.protocol) == "table" then
		proxy_file = e.driverFileName
		local n = 0
		for pid, p in pairs(e.protocol) do
			n = n + 1
			if n > sources.PROXIES_READ then
				break
			end
			pid = id_of(pid)
			if pid and type(p) == "table" and (d.protocol_id == nil or pid < d.protocol_id) then
				d.protocol_id, driver_file = pid, p.driverFileName
			end
		end
		if d.protocol_id then
			d.ids[d.protocol_id] = true
		end
	elseif type(e.proxies) == "table" then
		driver_file = e.driverFileName
		local main, n = nil, 0
		for pid, p in pairs(e.proxies) do
			n = n + 1
			if n > sources.PROXIES_READ then
				break
			end
			pid = id_of(pid)
			if pid and type(p) == "table" then
				d.ids[pid] = true
				if main == nil or pid < main then
					main, proxy_file = pid, p.driverFileName
				end
			end
		end
	else
		driver_file = e.driverFileName   -- a combo driver
	end
	d.proxy_kind = proxy_file and base_of(proxy_file) or nil
	d.driver_file = check_file(driver_file)
	return d
end

-- The device bound to `binding` of `device`: a number, 0 when nothing is
-- bound [house: OS 3.4.2], or a table of id → name as the SDK's Returns says
-- [verified: API 32/_4, which shows a number in its example].
function S:provider(device, binding)
	local ok, v = pcall(self.bound_provider, device, binding)
	if not ok then
		return nil
	end
	if type(v) == "table" then
		local best
		for k in pairs(v) do
			k = id_of(k)
			if k and (best == nil or k < best) then
				best = k
			end
		end
		return best
	end
	return id_of(v)
end

function S:upstream(box_id)
	local out = { inputs = {}, sources = {}, ids = {} }
	box_id = id_of(box_id)
	if not box_id then
		return out
	end
	out.connected = {}
	local seen = { [box_id] = true }
	for n = 1, sources.INPUTS do
		local p = self:provider(box_id, sources.VIDEO_INPUT_FIRST + n - 1)
		if p then
			local d = self:describe(p) or { id = p, ids = { [p] = true }, name = string.format("device %d", p),
				unnamed = true }
			out.inputs[n] = d
			out.connected[#out.connected + 1] = n
			for x in pairs(d.ids) do
				out.ids[x] = true
			end
			seen[p] = true
			for b = sources.VIDEO_INPUT_FIRST, sources.VIDEO_INPUT_FIRST + sources.UPSTREAM_INPUTS - 1 do
				local src = self:provider(p, b)
				if src and not seen[src] then
					seen[src] = true
					local sd = self:describe(src)
					if sd then
						sd.via, sd.via_binding = n, b
						out.sources[#out.sources + 1] = sd
					end
				end
			end
		end
	end
	if #out.connected == 1 then
		out.first_input = out.connected[1]   -- SL9: several connections give no target
	end
	return out
end

-- The per-source settings ----------------------------------------------------------

-- A stored entry as loaded (SL2): mode and name as before; the fingerprint's
-- fields each checked, anything else dropped (5.8).
local function load_entry(e)
	if type(e) ~= "table" or not MODES[e.mode] then
		return nil
	end
	return {
		mode = e.mode,
		name = type(e.name) == "string" and cap(e.name) or nil,
		file = check_file(e.file),
		kind = check_file(e.kind),
		slot = check_slot(e.slot),
		room = check_room(e.room),
		at = check_at(e.at),
	}
end

function S:modes()
	if self.memory then
		return self.memory
	end
	local m = {}
	local ok, t = pcall(self.get, sources.STORE_KEY)
	if ok and type(t) == "table" then
		local n, kept = 0, 0
		for k, e in pairs(t) do
			n = n + 1
			if n > sources.STORE_MAX * 4 or kept >= sources.STORE_MAX then
				break
			end
			local id = id_of(k)
			local entry = id and load_entry(e)
			if entry then
				m[id] = entry
				kept = kept + 1
			end
		end
	elseif not ok then
		self.log.warn("Sync box: could not read the stored source sync modes")
	end
	self.memory = m
	return m
end

function S:save()
	local t = {}
	for id, e in pairs(self:modes()) do
		t[tostring(id)] = { mode = e.mode, name = e.name, file = e.file, kind = e.kind, slot = e.slot, room = e.room,
			at = e.at }
	end
	local ok = pcall(self.set, sources.STORE_KEY, t)
	if not ok then
		self.log.warn("Sync box: could not store the source sync modes; they are kept for this run")
	end
end

-- The stored id that holds `id`'s setting: the id itself, else another id of
-- the same device that the last pass described (SL1). No request.
function S:_key(id)
	id = id_of(id)
	if not id then
		return nil
	end
	local m = self:modes()
	if m[id] then
		return id
	end
	local k = self.alias[id]
	if k and m[k] then
		return k
	end
	return nil
end

function S:setting(id)
	local key = self:_key(id)
	if not key or self.holds[key] then
		return nil
	end
	return self:modes()[key].mode
end

function S:held(id)
	local key = self:_key(id)
	local h = key and self.holds[key]
	if not h then
		return nil
	end
	return { mode = h.mode, stored_name = h.stored_name, name = h.name }
end

local function count(t)
	local n = 0
	for _ in pairs(t) do
		n = n + 1
	end
	return n
end

local function plural(n, one, many)
	return string.format("%d %s", n, n == 1 and one or many)
end

-- The fingerprint of `d` written into `e` (SL2): the name unless it is the
-- fallback, the file, the kind, the room and the slot where known. → true
-- when something changed (and `at` is then this write's time).
function S:_fingerprint(e, d, slot)
	local changed = false
	local function put(k, v)
		if v ~= nil and e[k] ~= v then
			e[k] = v
			changed = true
		end
	end
	if not d.unnamed then
		put("name", d.name)
	end
	put("file", d.driver_file)
	put("kind", d.proxy_kind)
	put("room", d.room_name)
	put("slot", slot)
	if changed then
		e.at = self:now()
	end
	return changed
end

-- The stored ids that describe says are gone, now (a refusal's text).
function S:_gone_now()
	local n = 0
	for id in pairs(self:modes()) do
		local d, why = self:describe(id)
		if not d and why == "gone" then
			n = n + 1
		end
	end
	return n
end

function S:set_mode(id, text)
	id = id_of(id)
	if not id then
		return false, "no source"
	end
	local mode = setting_mode(text)
	if mode == nil then
		return false, "not a sync mode"
	end
	local m = self:modes()
	local d = self:describe(id)
	-- SL1: an entry of the same device under another of its ids moves to this id.
	local other
	for x in pairs(d and d.ids or {}) do
		if x ~= id and m[x] and (other == nil or x < other) then
			other = x
		end
	end
	local old = m[id] or (other and m[other])
	local stored_name = (d and not d.unnamed and d.name) or (old and old.name) or nil
	local name = stored_name or (d and d.name) or string.format("device %d", id)
	if mode then
		if not old and count(m) >= sources.STORE_MAX then
			local gone = self:_gone_now()
			if gone > 0 then
				return false, string.format("too many sources with a sync mode of their own; %d of them %s gone: "
					.. "Forget gone sources in the Source list", gone, gone == 1 and "is" or "are")
			end
			return false, "too many sources with a sync mode of their own"
		end
		local e = { mode = mode, name = stored_name }
		if old then
			e.file, e.kind, e.slot, e.room = old.file, old.kind, old.slot, old.room
		end
		if d then
			self:_fingerprint(e, d, self.slots[id])
		end
		e.at = self:now()
		m[id] = e
		if d then
			for x in pairs(d.ids) do
				if x ~= id then
					self.alias[x] = id
				end
			end
		end
	else
		m[id] = nil
	end
	if other then
		m[other] = nil
		self.holds[other] = nil
	end
	self.holds[id] = nil
	self:save()
	return true, string.format("Source Sync Mode of %s: %s", name, mode and sources.LABEL[mode] or "Automatic")
end

function S:saw(id)
	id = id_of(id)
	if not id or self.seen[id] then
		return
	end
	if self.seen_count >= sources.SEEN_MAX then
		return
	end
	self.seen[id] = true
	self.seen_count = self.seen_count + 1
end

-- The mode -------------------------------------------------------------------------

local function guessed_game(d)
	local file = d and d.driver_file
	if not file then
		return false
	end
	for _, hint in ipairs(sources.GAME_HINTS) do
		if file:find(hint, 1, true) then
			return true
		end
	end
	return false
end

local function selection_of(selection)
	if type(selection) == "table" then
		return id_of(selection.selected or selection.id), selection.kind
	end
	return id_of(selection), nil
end

function S:mode_for(selection, wiring, input)
	if wiring == "in_line" then
		input = type(input) == "table" and input or {}
		local set = setting_mode(input.setting)
		if set then
			return set, "set"
		end
		if input.audio_only then
			return "music", "route"
		end
		local kind = type(input.type) == "string" and input.type:sub(1, 32):lower() or nil
		if kind and sources.GAME_TYPES[kind] then
			return "game", "type"
		end
		if kind and sources.MUSIC_TYPES[kind] then
			return "music", "type"
		end
		return "video", "default"
	end
	local id, kind = selection_of(selection)
	if not id or kind == "off" then
		return nil, "nothing selected"
	end
	local set = self:setting(id)
	if set then
		return set, "set"
	end
	if kind == "listen" then
		return "music", "listen"
	end
	local d = self:describe(id)
	if guessed_game(d) and sources.GAME_GUESS == "apply" then
		return "game", "guess"
	end
	if d and d.proxy_kind and sources.MUSIC_PROXIES[d.proxy_kind] then
		return "music", "kind"
	end
	return "video", "default"
end

-- The classifier (SL3) ---------------------------------------------------------------

-- Another present device (not `d` under another of its ids) whose driver
-- file is `file`.
local function twin_of(d, file, present)
	for _, o in ipairs(present or {}) do
		if type(o) == "table" and o.id ~= d.id and not (d.ids and d.ids[o.id]) and o.driver_file == file then
			return true
		end
	end
	return false
end

function S.classify(_self, _, entry, d, present)
	if type(entry) ~= "table" then
		return nil
	end
	if type(d) ~= "table" then
		return "gone"
	end
	local file_known = entry.file ~= nil and d.driver_file ~= nil
	local file_eq = file_known and entry.file == d.driver_file
	if d.unnamed then
		-- SC5: no name to compare; the file alone, and a twin cannot be told apart.
		if (file_known and not file_eq) or (file_known and twin_of(d, entry.file, present)) then
			return "held"
		end
		return "same"
	end
	local name_eq = entry.name ~= nil and entry.name == d.name
	if not file_known then
		-- A legacy entry (SC38): today's behaviour, by its name alone.
		return name_eq and "same" or "renamed"
	end
	if twin_of(d, entry.file, present)
		and (not name_eq or (entry.room ~= nil and d.room_name ~= nil and entry.room ~= d.room_name)) then
		return "held"   -- SC37: twins whose ids a restore may have swapped
	end
	if name_eq and file_eq then
		return "same"
	elseif file_eq then
		return "renamed"
	elseif name_eq then
		return "driver_changed"
	end
	return "held"
end

-- One pass (the header): → { look, upstream, seen, verdicts, slots, offers,
-- counts, up, saved }.
function S:_pass(box_id, up)
	local m = self:modes()
	box_id = id_of(box_id)
	if box_id then
		self.last_box = box_id
	end
	if type(up) ~= "table" then
		up = box_id and self:upstream(box_id) or nil
	end
	local pass = { upstream = {}, seen = {}, verdicts = {}, slots = {}, up = up }
	local memo = {}
	local function look(id)
		local hit = memo[id]
		if hit == nil then
			local d, why = self:describe(id)
			hit = d or why or "error"
			memo[id] = hit
		end
		if type(hit) == "table" then
			return hit
		end
		return nil, hit
	end
	pass.look = look
	for _, d in ipairs(type(up) == "table" and type(up.sources) == "table" and up.sources or {}) do
		local id = type(d) == "table" and id_of(d.id)
		if id and type(d.ids) == "table" then
			memo[id] = memo[id] or d
			pass.upstream[#pass.upstream + 1] = d
			if d.via and d.via_binding then
				local slot = check_slot(string.format("%d:%d", d.via, d.via_binding))
				for x in pairs(d.ids) do
					pass.slots[x] = slot
				end
			end
		end
	end
	for id in pairs(self.seen) do
		local d = look(id)
		if d then
			pass.seen[#pass.seen + 1] = d
		end
	end
	for id in pairs(m) do
		look(id)
	end
	local present = {}
	for _, v in pairs(memo) do
		if type(v) == "table" then
			present[#present + 1] = v
		end
	end
	local holds, alias, dirty = {}, {}, false
	local counts = { kept = 0, renamed = 0, changed = 0, held = 0, gone = 0, unknown = 0 }
	for id, e in pairs(m) do
		local d, why = look(id)
		local verdict
		if d then
			verdict = self:classify(id, e, d, present)
		else
			verdict = why == "gone" and "gone" or "unknown"
		end
		pass.verdicts[id] = verdict
		counts[COUNT_OF[verdict]] = counts[COUNT_OF[verdict]] + 1
		if verdict == "held" then
			holds[id] = { mode = e.mode, stored_name = e.name, name = d.name }
			if not self.held_said[id] then
				self.held_said[id] = true
				self.log.info("Sync box: the %s stored for %s is held: device %d is now %s (Set Source Sync Mode "
					.. "keeps it for this device)", sources.LABEL[e.mode], tostring(e.name or "a source"), id, d.name)
			end
		elseif verdict == "unknown" then
			holds[id] = self.holds[id]   -- SL4: a failed lookup changes nothing
		elseif verdict ~= "gone" then
			self.held_said[id] = nil
			if verdict == "driver_changed" then
				self.log.info("Sync box: %s (device %d) has another driver (%s, was %s): its Source Sync Mode still "
					.. "applies", d.name, id, tostring(d.driver_file), tostring(e.file))
			end
			local slot
			for x in pairs(d.ids) do
				slot = slot or pass.slots[x]
			end
			dirty = self:_fingerprint(e, d, slot) or dirty
		end
		if d and verdict ~= "gone" then
			for x in pairs(d.ids) do
				if x ~= id and not m[x] then
					alias[x] = id
				end
			end
		end
	end
	self.holds, self.alias, self.slots = holds, alias, pass.slots
	pass.offers = self:_offers(pass, m)
	counts.offers = #pass.offers
	counts.gone_offered = #pass.offers   -- one offer per gone entry at most
	self.offer_cache, self.counts = pass.offers, counts
	pass.counts = counts
	if dirty then
		self:save()
		pass.saved = true
	end
	return pass
end

-- The offer of gone entry `g` ({ id, e, signal }) to candidate `c` ({ d,
-- slot }); `several`: other gone entries wanted it too (SC11).
local function offer_of(g, c, several)
	local mode = sources.LABEL[g.e.mode]
	local body
	if g.signal == "name" then
		body = string.format("%s (device %d) replaces a source set to %s%s: give it %s", c.d.name, c.d.id, mode,
			several and string.format(" (was device %d)", g.id) or "", mode)
	else
		body = string.format("%s (device %d) is connected where %s (device %d, gone) was: give it %s", c.d.name,
			c.d.id, tostring(g.e.name or ("device " .. g.id)), g.id, mode)
	end
	return {
		from_id = g.id, to_id = c.d.id, name = c.d.name, mode = g.e.mode, signal = g.signal, slot = c.slot,
		stored_name = g.e.name,
		text = https.peer_text(body .. " with Set Source Sync Mode", https.TEXT_ROW),
		list_text = fit("Offer: " .. body),
		decline_text = fit(string.format("Not this one: keep %s (device %d) as it is", c.d.name, c.d.id)),
	}
end

-- SL5: a candidate is a present, unset source upstream or seen; a gone entry
-- matches it by name (case-insensitive) or by slot; an offer only when
-- exactly one candidate matches, and per candidate the gone entry with the
-- latest `at` (then the highest id). Declined entries are left out.
function S:_offers(pass, m)
	local cands, taken = {}, {}
	local function consider(d)
		for x in pairs(d.ids) do
			if taken[x] or m[x] then
				return
			end
		end
		for x in pairs(d.ids) do
			taken[x] = true
		end
		cands[#cands + 1] = { d = d, slot = pass.slots[d.id] }
	end
	for _, d in ipairs(pass.upstream) do
		consider(d)
	end
	for _, d in ipairs(pass.seen) do
		consider(d)
	end
	local wanted = {}
	for id, verdict in pairs(pass.verdicts) do
		if verdict == "gone" and not self.declined[id] then
			local e = m[id]
			local lname = e.name and e.name:lower()
			local hit, n = nil, 0
			for i, c in ipairs(cands) do
				local by_name = lname ~= nil and not c.d.unnamed and c.d.name:lower() == lname
				local by_slot = e.slot ~= nil and c.slot ~= nil and e.slot == c.slot
				if by_name or by_slot then
					n = n + 1
					hit = { i = i, signal = by_name and "name" or "slot" }
				end
			end
			if n == 1 then
				wanted[hit.i] = wanted[hit.i] or {}
				table.insert(wanted[hit.i], { id = id, e = e, signal = hit.signal })
			end
		end
	end
	local out = {}
	for i, list in pairs(wanted) do
		table.sort(list, function(a, b)
			local ta, tb = a.e.at or 0, b.e.at or 0
			if ta ~= tb then
				return ta > tb
			end
			return a.id > b.id
		end)
		out[#out + 1] = offer_of(list[1], cands[i], #list > 1)
	end
	table.sort(out, function(a, b)
		local na, nb = a.name:lower(), b.name:lower()
		if na ~= nb then
			return na < nb
		end
		return a.from_id < b.from_id
	end)
	return out
end

-- The counts the caches carry after a click changed them.
function S:_recount()
	if not self.counts then
		return
	end
	self.counts.offers = #self.offer_cache
	self.counts.gone_offered = #self.offer_cache
end

function S:reconcile(box_id, up)
	local pass = self:_pass(box_id, up)
	local c = pass.counts
	local connected = {}
	for _, n in ipairs(type(pass.up) == "table" and type(pass.up.connected) == "table" and pass.up.connected or {}) do
		connected[#connected + 1] = tostring(n)
	end
	local line = string.format("source modes: %d kept, %d renamed%s, %d held, %d gone%s; connected: %s", c.kept,
		c.renamed, c.changed > 0 and string.format(", %d driver changed", c.changed) or "", c.held, c.gone,
		c.unknown > 0 and string.format(", %d unknown", c.unknown) or "",
		#connected > 0 and table.concat(connected, ",") or "none")
	return { kept = c.kept, renamed = c.renamed, held = c.held, gone = c.gone, changed = c.changed,
		unknown = c.unknown, offers = c.offers, saved = pass.saved == true, line = line }
end

-- Lists and the row --------------------------------------------------------------------

function S:candidates(box_id, up)
	local pass = self:_pass(box_id, up)
	local m = self:modes()
	local list, listed = {}, {}
	local function add(id, d, gone)
		if listed[id] then
			return
		end
		for x in pairs(d and d.ids or {}) do
			if listed[x] then
				return
			end
		end
		local key = self:_key(id)
		local e = key and m[key]
		local held = key and self.holds[key] or nil
		local slot
		for x in pairs(d and d.ids or {}) do
			slot = slot or pass.slots[x]
		end
		local item = { id = id, name = d and d.name or (e and e.name) or string.format("device %d", id),
			setting = (e and not held) and e.mode or nil, gone = gone or false, description = d, held = held,
			stored = e ~= nil, slot = slot or (e and e.slot) or nil,
			room = d and d.room_name or (e and e.room) or nil }
		listed[id] = item
		for x in pairs(d and d.ids or {}) do
			listed[x] = item
		end
		list[#list + 1] = item
	end
	for _, d in ipairs(pass.upstream) do
		add(d.id, d)
	end
	for _, d in ipairs(pass.seen) do
		add(d.id, d)
	end
	for id in pairs(m) do
		local d, why = pass.look(id)
		add(id, d, d == nil and why == "gone")
	end
	local names = {}
	for _, item in ipairs(list) do
		local k = item.name:lower()
		names[k] = (names[k] or 0) + 1
	end
	for _, item in ipairs(list) do
		item.duplicate = names[item.name:lower()] > 1   -- SC10
	end
	table.sort(list, function(a, b)
		local na, nb = a.name:lower(), b.name:lower()
		if na ~= nb then
			return na < nb
		end
		return a.id < b.id
	end)
	return list
end

-- An item's name, with its id and room when another item shares it (SC10).
local function label_of(item)
	if not item.duplicate then
		return item.name
	end
	if item.room then
		return string.format("%s (device %d, %s)", item.name, item.id, item.room)
	end
	return string.format("%s (device %d)", item.name, item.id)
end

function S:entry_text(item)
	local mode, how
	if item.setting then
		mode, how = item.setting, "set"
	else
		mode, how = self:mode_for({ selected = item.id, kind = "watch" }, "second_output")
	end
	local text = string.format("%s: %s", label_of(item), sources.LABEL[mode] or "Video")
	if item.held then
		return fit(string.format("%s (the %s stored for %s is held)", text, sources.LABEL[item.held.mode] or "mode",
			tostring(item.held.stored_name or "another device")))
	end
	if item.gone then
		return fit(text .. " (device gone)")
	end
	if how == "guess" then
		return fit(text .. " (guessed from its driver)")
	end
	if how == "default" and guessed_game(item.description) then
		return fit(text .. " (Game guessed from its driver)")   -- GAME_GUESS "offer"
	end
	return fit(text)
end

function S.keep_text(_self, item)
	local held = item and item.held
	if not held then
		return nil
	end
	return fit(string.format("Held: %s has %s stored for %s: keep it", label_of(item),
		sources.LABEL[held.mode] or "a mode", tostring(held.stored_name or "another device")))
end

function S:summary(box_id, up)
	local list = self:candidates(box_id, up)
	if #list == 0 then
		return "No sources found yet"
	end
	local parts = {}
	for i, item in ipairs(list) do
		if i > sources.SUMMARY_MAX then
			parts[#parts + 1] = string.format("and %d more", #list - sources.SUMMARY_MAX)
			break
		end
		parts[#parts + 1] = self:entry_text(item)
	end
	return table.concat(parts, "; ")
end

function S:offers(box_id, up)
	return self:_pass(box_id, up).offers
end

-- The clicks (re-validated, SL6) -----------------------------------------------------

function S:accept(from_id, to_id, box_id, up)
	local from, to = id_of(from_id), id_of(to_id)
	local m = self:modes()
	if not from or not to or not m[from] or self:_key(to) then
		return false, sources.OFFER_GONE
	end
	local pass = self:_pass(box_id or self.last_box, up)
	local offer
	for _, o in ipairs(pass.offers) do
		if o.from_id == from and o.to_id == to then
			offer = o
		end
	end
	local d = offer and pass.look(to)
	if not d then
		return false, sources.OFFER_GONE
	end
	local e = { mode = m[from].mode, name = m[from].name }
	self:_fingerprint(e, d, offer.slot)
	e.at = self:now()
	m[to] = e
	m[from] = nil
	self.declined[from], self.holds[from], self.held_said[from] = nil, nil, nil
	for x in pairs(d.ids) do
		if x ~= to and not m[x] then
			self.alias[x] = to
		end
	end
	local kept = {}
	for _, o in ipairs(self.offer_cache) do
		if o.from_id ~= from and o.to_id ~= to then
			kept[#kept + 1] = o
		end
	end
	self.offer_cache = kept
	if self.counts then
		self.counts.gone = math.max(0, self.counts.gone - 1)
	end
	self:_recount()
	self:save()
	return true
end

function S:keep(id)
	local key = self:_key(id)
	if not key then
		return false
	end
	local d = self:describe(key)
	if not d then
		return false   -- SL6: checked present at the click
	end
	local e = self:modes()[key]
	self:_fingerprint(e, d, self.slots[key])
	e.at = self:now()
	if self.holds[key] and self.counts then
		self.counts.held = math.max(0, self.counts.held - 1)
	end
	self.holds[key], self.held_said[key] = nil, nil
	self:save()
	return true, string.format("Source Sync Mode of %s: %s (kept for this device)", d.name,
		sources.LABEL[e.mode] or "Automatic")
end

function S:decline(from_id)
	local from = id_of(from_id)
	local m = self:modes()
	if not from or not m[from] then
		return false
	end
	local d, why = self:describe(from)
	if d or why ~= "gone" then
		return false   -- present again, or not known: there is no offer to decline
	end
	self.declined[from] = true
	local name = m[from].name
	local kept = {}
	for _, o in ipairs(self.offer_cache) do
		if o.from_id == from then
			name = o.name
		else
			kept[#kept + 1] = o
		end
	end
	self.offer_cache = kept
	self:_recount()
	return true, string.format("Source Sync Modes: offer for %s declined until the next start",
		tostring(name or ("device " .. from)))
end

function S:forget_gone(box_id, up)
	local pass = self:_pass(box_id or self.last_box, up)
	local waiting = {}
	for _, o in ipairs(pass.offers) do
		waiting[o.from_id] = true
	end
	local m, n = self:modes(), 0
	for id, verdict in pairs(pass.verdicts) do
		if verdict == "gone" and not waiting[id] then
			m[id] = nil
			self.declined[id], self.held_said[id] = nil, nil
			n = n + 1
		end
	end
	if n == 0 then
		return 0, "Source Sync Modes: nothing forgotten (no gone source without an offer)"
	end
	if self.counts then
		self.counts.gone = math.max(0, self.counts.gone - n)
	end
	self:save()
	return n, string.format("Source Sync Modes: forgot %s that %s gone", plural(n, "source", "sources"),
		n == 1 and "is" or "are")
end

function S:gone_count()
	local c = self.counts
	if not c then
		return 0, 0
	end
	return c.gone or 0, c.gone_offered or 0
end

function S:forget_text()
	local n, offered = self:gone_count()
	if n == 0 then
		return nil
	end
	if offered > 0 then
		return string.format("Forget gone sources (%d gone, %d %s an offer)", n, offered,
			offered == 1 and "has" or "have")
	end
	return string.format("Forget gone sources (%d)", n)
end

-- The Status tail (SL7, 3.5), from the last pass's cache.
function S:attention(_, short)
	local c = self.counts
	if not c then
		return nil
	end
	local offers, held = c.offers or 0, c.held or 0
	if offers == 0 and held == 0 then
		return nil
	end
	local long = short == false
	local parts = {}
	if offers > 0 then
		parts[#parts + 1] = offers == 1 and "1 offer waits" or string.format("%d offers wait", offers)
	end
	if held > 0 then
		if long then
			parts[#parts + 1] = held == 1 and "1 stored mode is held" or string.format("%d stored modes are held", held)
		else
			parts[#parts + 1] = plural(held, "mode", "modes") .. " held"
		end
	end
	if long then
		return "Source Sync Modes: " .. table.concat(parts, ", ") .. " (see Set Source Sync Mode)"
	end
	return "sources: " .. table.concat(parts, ", ")
end

function S:source_list(box_id, up)
	if type(up) ~= "table" and id_of(box_id) then
		up = self:upstream(box_id)
	end
	local list = self:candidates(box_id, up)
	local out = {}
	for _, o in ipairs(self.offer_cache) do
		out[#out + 1] = { text = o.list_text, value = string.format("offer:%d:%d", o.from_id, o.to_id) }
		out[#out + 1] = { text = o.decline_text, value = "decline:" .. o.from_id }
	end
	for _, item in ipairs(list) do
		if item.held then
			out[#out + 1] = { text = self:keep_text(item), value = "keep:" .. item.id }
		end
	end
	for _, item in ipairs(list) do
		out[#out + 1] = { text = self:entry_text(item), value = "source:" .. item.id }
	end
	local forget = self:forget_text()
	if forget then
		out[#out + 1] = { text = forget, value = "forget:gone" }
	end
	return out
end

return sources
