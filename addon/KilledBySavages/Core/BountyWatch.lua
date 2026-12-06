local _, ns = ...

--------------------------------------------------------------------------------
-- What KBS sees of the bounties around the player
--
-- No radar: an addon sees what the game shows the player, and no distance to
-- an enemy. KBS reads the enemy nameplates (about 40 m, when enemy plates
-- always show), the target and the mouseover, and goes over the plates every
-- 2 s (a plate can show before its unit reads). An enemy player whose GUID
-- tail, else name, is an open bounty's target is in sight: BountyNear, at
-- most once every 2 minutes per target, and a short "seen" message to the
-- guild, at most once every 2 minutes per target for the whole guild (a
-- client that heard one for that target keeps quiet). Nothing in an
-- instance or a battleground, where enemies are secret.
--
-- From the guild, three signals of a target: a member saw it (its S
-- message), it killed a member (the member's death record), a member killed
-- it (the kill record). With them each open bounty has a presence: near
-- (on a plate here lately), in my zone (a signal from my zone, under 10
-- minutes), seen elsewhere. A signal fires BountySeen for a bounty this
-- account follows, wherever the player is (not in instances unless the
-- option says so), else BountyInZone when it comes from the player's zone,
-- each at most once every 5 minutes per target.
--
-- Also here: the proposal after being camped (3 deaths in one hour to the
-- same enemy, a pet counting for its master, each within 90 s of coming
-- back to life), the witness of a target dying close by unhit, the join
-- request to the member who saw a target, the map waypoint, and the
-- question about enemy nameplates.
--
--   S  seen       S^ttail^mapID^x^y    (GUILD; x and y in thousandths)
--   Z  join me    Z^ttail              (WHISPER, to the member who saw it)
--------------------------------------------------------------------------------

local Util = ns.Util
local Identity = ns.Identity
local Bounty = ns.Bounty
local Prefs = ns.Prefs
local L = ns.L
local Now, Get = Util.Now, Util.Get

local Watch = {}
ns.BountyWatch = Watch

Watch.NEAR_GAP = 300              -- the alert for one target in sight, at most this often (1.0.8: 120 came back too often)
Watch.SAY_GAP = 120               -- the guild's "seen" of one target, at most this often for everyone
Watch.SIGNAL_LIFE = 600           -- a signal says "in your zone" this long
Watch.ALERT_GAP = 300             -- a followed or in-zone alert, per target, at most this often
Watch.NEAR_LIFE = 30              -- a plate seen this lately is "near"
Watch.SCAN_EVERY = 2
Watch.CAMP_WINDOW = 3600
Watch.CAMP_DEATHS = 3
Watch.CAMP_ALIVE = 90
Watch.SNOOZE = 86400
Watch.JOIN_WAIT = 60
Watch.WITNESS_WAIT = 4
Watch.SEEN_KEEP = 30 * 86400      -- a target's last word is kept this long over a /reload
Watch.SEEN_MAX = 300              -- and for this many targets at most, the latest kept
local ID_TAIL = "^%d+%-%x+$"

local lastNear = {}               -- tail -> when its in-sight alert last fired
local quietUntil = {}             -- tail -> no "seen" before then (someone said it)
local signals = {}                -- tail -> the latest signal { how, by, byName, victim, t, mapID, x, y }
local nearAt = {}                 -- tail -> when a plate here last showed it
local lastAlert = {}              -- tail -> when a followed or in-zone alert last fired
local deathsBy = {}               -- killer tail -> times of camping deaths, last hour
local joinAsked = {}              -- member canon -> { at, name }
local scanning = false

local function InWorld()
	return Util.Bucket() == "world"
end

local function Store()
	local db = ns.db
	if type(db.bounties) ~= "table" then db.bounties = {} end
	local store = db.bounties
	if type(store.camp) ~= "table" then store.camp = {} end
	if type(store.snooze) ~= "table" then store.snooze = {} end
	if type(store.seen) ~= "table" then store.seen = {} end
	return store
end

-- A target's latest word, kept over a /reload (1.0.9: a /reload made every
-- bounty "not seen yet"): the guild's or the player's own, whichever is newer.
local function Keep(tail, signal)
	local store = Store()
	local kept = store.seen[tail]
	if type(kept) == "table" and type(kept.t) == "number" and kept.t > signal.t then return end
	store.seen[tail] = {
		how = signal.how, by = signal.by, byName = signal.byName, victim = signal.victim, t = signal.t,
		mapID = signal.mapID, x = signal.x, y = signal.y,
	}
end

local function MapName(mapID)
	if type(mapID) ~= "number" or not (C_Map and Util.Fn(C_Map.GetMapInfo)) then return nil end
	-- Not through Util.Get: it makes a returned table a type name.
	local ok, info = pcall(C_Map.GetMapInfo, mapID)
	if not ok or type(info) ~= "table" then return nil end
	local name = info.name
	if type(name) == "string" and not Util.IsSecret(name) and name ~= "" then return name end
	return nil
end
Watch.MapName = MapName

-- The test seam of the Essais panel: the character's real target, treated
-- as a bounty target for a while. Nothing goes to the guild for it.
Watch.testTail = nil

-- The open bounty on the player a unit shows, or nothing.
function Watch.BountyOfUnit(unit)
	if Get(UnitIsPlayer, unit) ~= true then return nil end
	local guid = Identity.PlainGuid(unit)
	local tail = Util.Tail(guid)
	if Watch.testTail and tail == Watch.testTail then
		local name = Get(GetUnitName, unit, true)
		return { id = "test", test = true, target = tail, name = type(name) == "string" and name or "?", copper = 30 * 10000,
			pot = {}, mode = "1", max = 1, claims = {}, status = "open", poster = Identity.me.tail }, tail
	end
	if not tail then return nil end
	local bounty = Bounty.ForTarget(tail)
	if bounty then return bounty, tail end
	local name = Get(GetUnitName, unit, true)
	if type(name) == "string" and name ~= Util.SECRET then
		bounty = Bounty.ForName(name)
		if bounty then return bounty, bounty.target end
	end
	return nil
end

--------------------------------------------------------------------------------
-- In sight
--------------------------------------------------------------------------------

local function SaySeen(tail)
	local now = Now()
	if (quietUntil[tail] or 0) > now then return false end
	quietUntil[tail] = now + Watch.SAY_GAP
	local position = Util.Position()
	local x = position.x and math.floor(position.x * 1000 + 0.5) or 0
	local y = position.y and math.floor(position.y * 1000 + 0.5) or 0
	if ns.Sync then ns.Sync.Say("S", ("S^%s^%d^%d^%d"):format(tail, position.mapID or 0, x, y), 2) end
	ns.Count("watch.said")
	return true
end

-- The player's own sight of a target is its last seen too (1.0.9: a target
-- seen again still said what the guild last said of it). Kept apart from
-- the guild's word, which alone may alert.
local function NoteSighting(tail, bounty, now)
	local store = Store()
	local kept = store.seen[tail]
	local again = type(kept) == "table" and kept.how == "seen" and kept.by == Identity.me.tail and type(kept.t) == "number"
		and now - kept.t < Watch.NEAR_LIFE
	local position = Util.Position()
	store.seen[tail] = {
		how = "seen", by = Identity.me.tail, byName = Identity.me.name, t = now, mapID = position.mapID, x = position.x, y = position.y,
	}
	if not again then ns.Fire("BountyPresenceChanged", bounty) end
end

-- Right after login the bounties wait for the journals (Bounty.Waiting). A
-- unit is not looked at meanwhile (its token may name another one later:
-- the scan of the plates takes them up once the bounties are ready); what
-- the journals and the guild say is kept and done then, in its order.
local deferred = {}
local function Waiting()
	return Bounty.Waiting ~= nil and Bounty.Waiting()
end

local function WhenReady(fn, ...)
	if not Waiting() then return fn(...) end
	deferred[#deferred + 1] = { fn = fn, args = { ... }, n = select("#", ...) }
end

-- An enemy unit to look at: a plate, the target, the mouseover.
function Watch.Look(unit, how)
	if not InWorld() or type(unit) ~= "string" or Waiting() then return nil end
	if Get(UnitExists, unit) ~= true then return nil end
	if Get(UnitIsDead, unit) == true or Get(UnitIsGhost, unit) == true then return nil end
	local bounty, tail = Watch.BountyOfUnit(unit)
	if not bounty then return nil end
	local now = Now()
	if not Prefs.Get("bountyNear") and not bounty.test then return nil end
	if how == "plate" then nearAt[tail] = now end
	if not bounty.test then NoteSighting(tail, bounty, now) end
	ns.Fire("BountyPlate", unit, bounty)
	-- In a fight the claw on its plate says it; the band would only cover
	-- the screen: the first look after the fight brings it (1.0.8). The
	-- guild still hears where it is.
	if not bounty.test and Get(InCombatLockdown) == true then
		nearAt[tail] = now
		SaySeen(tail)
		return bounty
	end
	if (lastNear[tail] or 0) > now - Watch.NEAR_GAP then return bounty end
	lastNear[tail] = now
	nearAt[tail] = now
	local facts = Identity.PlayerFacts(Identity.PlainGuid(unit))
	ns.Count("watch.near." .. tostring(how))
	ns.Fire("BountyNear", { bounty = bounty, unit = unit, how = how, level = facts.level, con = facts.con, sex = facts.sex,
		name = facts.name or bounty.name, class = facts.class or bounty.class, race = facts.race or bounty.race, test = bounty.test })
	if not bounty.test then SaySeen(tail) end
	return bounty
end

local function Scan()
	scanning = false
	if not InWorld() then return end
	if Waiting() then
		scanning = true
		Util.After(Watch.SCAN_EVERY, "watch-scan", Scan)
		return
	end
	local list = Bounty.List("open")
	if #list == 0 and not Watch.testTail then return end
	for index = 1, 40 do
		local unit = "nameplate" .. index
		if Get(UnitExists, unit) == true then Watch.Look(unit, "plate") end
	end
	scanning = true
	Util.After(Watch.SCAN_EVERY, "watch-scan", Scan)
end

local function KeepScanning()
	if scanning then return end
	scanning = true
	Util.After(Watch.SCAN_EVERY, "watch-scan", Scan)
end

--------------------------------------------------------------------------------
-- Signals from the guild
--------------------------------------------------------------------------------

local function MyMap()
	return Util.Position().mapID
end

-- A meeting a journal holds, as a signal: a kill of the target, a death to
-- it or its pet, a member who saw it die.
local function FromRecord(record, author)
	local info = ns.Stats.AuthorInfo(author)
	local name = info and info.name
	local how = record.type == "K" and "killedBy" or record.type == "D" and "killedUs" or "seen"
	return {
		how = how, by = Util.Tail(author), byName = name, victim = how == "killedUs" and name or nil, t = record.t,
		mapID = record.mapID, x = record.x, y = record.y,
	}
end

-- The latest word of a target, however old: the guild's heard this session,
-- the word kept over a /reload (the player's own sight included), and the
-- journals' last meeting with it, even from before its bounty (1.0.9).
function Watch.LastSignal(tail)
	local best = signals[tail]
	local kept = ns.db and Store().seen[tail]
	if type(kept) == "table" and type(kept.t) == "number" and (not best or kept.t > best.t) then best = kept end
	if ns.Stats then
		local record, author = ns.Stats.LastMet(tail)
		if record and type(record.t) == "number" and (not best or record.t > best.t) then best = FromRecord(record, author) end
	end
	return best
end

-- What the guild said of a target this session: what may alert (tests).
function Watch.Heard(tail)
	return signals[tail]
end

-- Where a bounty stands: "near" (on a plate here lately), "zone" (its last
-- word, under ten minutes, from my zone), "elsewhere", or nil when nothing
-- was heard lately; its last word; and when the answer changes with no new
-- word (nil: not before one comes), for what shows it.
function Watch.Presence(bounty)
	local tail = bounty.target
	local now = Now()
	local signal = Watch.LastSignal(tail)
	local near = nearAt[tail] or 0
	if near > now - Watch.NEAR_LIFE then return "near", signal, near + Watch.NEAR_LIFE end
	if not signal or now - signal.t > Watch.SIGNAL_LIFE then return nil, signal, nil end
	local untilAt = signal.t + Watch.SIGNAL_LIFE + 1
	if signal.mapID and signal.mapID == MyMap() then return "zone", signal, untilAt end
	return "elsewhere", signal, untilAt
end

local function Alert(bounty, signal)
	local now = Now()
	local tail = bounty.target
	if (lastAlert[tail] or 0) > now - Watch.ALERT_GAP then return end
	-- A target in sight right now: the guild's word on it tells nothing more.
	if (nearAt[tail] or 0) > now - Watch.NEAR_LIFE then return end
	local bucket = Util.Bucket()
	local sameZone = signal.mapID ~= nil and signal.mapID == MyMap()
	if Bounty.Follows(bounty) then
		if bucket ~= "world" and not Prefs.Get("followInstances") then return end
		lastAlert[tail] = now
		ns.Count("watch.followAlert")
		ns.Fire("BountySeen", { bounty = bounty, signal = signal, sameZone = sameZone, zone = MapName(signal.mapID) })
	elseif sameZone and bucket == "world" and Prefs.Get("bountyZone") then
		lastAlert[tail] = now
		ns.Count("watch.zoneAlert")
		ns.Fire("BountyInZone", { bounty = bounty, signal = signal })
	end
end

-- quiet: the player's own kill of it or death to it, which needs no alert
-- of its own (1.0.8: they came as "spotted by a member").
local function Signal(tail, signal, quiet)
	local bounty = Bounty.ForTarget(tail)
	if not bounty then return end
	local known = signals[tail]
	if known and known.t > signal.t then return end
	signals[tail] = signal
	Keep(tail, signal)
	ns.Count("watch.signal." .. signal.how)
	ns.Fire("BountyPresenceChanged", bounty)
	if not quiet and Now() - signal.t <= Watch.SIGNAL_LIFE then Alert(bounty, signal) end
end

-- at: when the word came (it may be done later, once the bounties are ready).
local function OnSeen(sender, text, at)
	local member = Identity.Member(sender)
	if not member then return end
	local tail, mapID, x, y = text:match("^S%^([%d%-%x]+)%^(%d+)%^(%d+)%^(%d+)$")
	if not tail or not tail:match(ID_TAIL) then
		ns.Count("watch.seenBad")
		return
	end
	at = at or Now()
	mapID, x, y = tonumber(mapID), tonumber(x), tonumber(y)
	quietUntil[tail] = at + Watch.SAY_GAP
	Signal(tail, {
		how = "seen", by = member.tail, byName = member.name, t = at,
		mapID = mapID ~= 0 and mapID or nil, x = x <= 1000 and x / 1000 or nil, y = y <= 1000 and y / 1000 or nil,
	})
end

-- A member's journal says it met a target: killed by it, or killing it.
local function OnRecord(guid, record)
	if type(record) ~= "table" or record.bucket ~= "w" or type(record.t) ~= "number" then return end
	if Now() - record.t > Watch.SIGNAL_LIFE then return end
	local tail = Util.Tail(guid)
	local info = ns.Stats and ns.Stats.AuthorInfo(guid)
	local name = info and info.name
	local mine = guid == Identity.me.guid
	if record.type == "D" then
		local killer = record.otail or record.ktail
		if killer and Bounty.ForTarget(killer) then
			Signal(killer, { how = "killedUs", by = tail, byName = name, victim = name, t = record.t, mapID = record.mapID, x = record.x, y = record.y },
				mine)
		end
	elseif record.type == "K" and record.vtail and Bounty.ForTarget(record.vtail) then
		Signal(record.vtail, { how = "killedBy", by = tail, byName = name, t = record.t, mapID = record.mapID, x = record.x, y = record.y }, mine)
	end
end

-- Entering a zone: a signal from there, under ten minutes, is said once.
local function OnZone()
	if not InWorld() then return end
	local map = MyMap()
	local now = Now()
	for tail, signal in pairs(signals) do
		local bounty = Bounty.ForTarget(tail)
		if bounty and signal.mapID == map and now - signal.t <= Watch.SIGNAL_LIFE then Alert(bounty, signal) end
	end
	KeepScanning()
	-- "In your zone" or not: what shows it reads it again.
	ns.Fire("BountyPresenceChanged")
end

--------------------------------------------------------------------------------
-- Being camped
--------------------------------------------------------------------------------

local function Day(at)
	return math.floor(at / 86400)
end

-- One of our own deaths: the third in an hour to the same enemy, each soon
-- after coming back, offers a bounty on it.
local function OnOwnDeath(record)
	if record.bucket ~= "w" or type(record.t) ~= "number" then return end
	local key = record.otail or record.ktail
	if not key or not key:match(ID_TAIL) then return end
	if type(record.alive) ~= "number" or record.alive > Watch.CAMP_ALIVE then return end
	local list = deathsBy[key] or {}
	local kept = {}
	for _, at in ipairs(list) do
		if record.t - at <= Watch.CAMP_WINDOW then kept[#kept + 1] = at end
	end
	kept[#kept + 1] = record.t
	deathsBy[key] = kept
	if #kept < Watch.CAMP_DEATHS then return end
	local store = Store()
	if not Prefs.Get("campOffer") then return end
	if store.camp[key] == Day(record.t) then return end
	if (store.snooze[key] or 0) > Now() then return end
	store.camp[key] = Day(record.t)
	-- Who else took part, the last hour.
	local others = {}
	for other, times in pairs(deathsBy) do
		if other ~= key then
			local count = 0
			for _, at in ipairs(times) do
				if record.t - at <= Watch.CAMP_WINDOW then count = count + 1 end
			end
			if count > 0 then others[#others + 1] = { tail = other, count = count } end
		end
	end
	local pet = record.otail ~= nil
	ns.Count("watch.campProposal")
	ns.Fire("CampProposal", {
		tail = key, name = pet and record.oname or record.kname, class = pet and record.oclass or record.kclass,
		race = pet and record.orace or record.krace, sex = record.ksex, guild = record.kguild, level = pet and record.olevel or record.klevel,
		deaths = #kept, minutes = math.max(1, math.ceil((kept[#kept] - kept[1]) / 60)), zone = MapName(record.mapID) or record.sub,
		others = others,
	})
end

function Watch.Snooze(tail)
	Store().snooze[tail] = Now() + Watch.SNOOZE
end

--------------------------------------------------------------------------------
-- A target dying close by
--------------------------------------------------------------------------------

local function Witnessed(tail, position, died)
	if not Bounty.IsTarget(tail) then return end
	Util.After(Watch.WITNESS_WAIT, "watch-witness", function()
		-- Our own kill of it says more than a witness: nothing to add.
		local author = ns.db.authors[Identity.me.guid]
		for seq = author and author.head or 0, math.max(1, (author and author.head or 0) - 5), -1 do
			local record = ns.Records.Get(Identity.me.guid, seq)
			if record and record.type == "K" and record.vtail == tail and math.abs(record.t - died) <= 10 then return end
		end
		if Bounty.Witness(tail, position.mapID, position.x, position.y) then ns.Count("watch.witness") end
	end)
end

-- Where and when it died are taken now; whether it was a target, once the
-- bounties are ready.
local function OnUnitDied(guid)
	if not InWorld() or Util.IsSecret(guid) or Util.GuidKind(guid) ~= "Player" then return end
	local tail = Util.Tail(guid)
	if not tail then return end
	WhenReady(Witnessed, tail, Util.Position(), Now())
end

--------------------------------------------------------------------------------
-- Going there: a waypoint, and joining the member who saw it
--------------------------------------------------------------------------------

-- A waypoint on the map; whether the game took it.
function Watch.Waypoint(mapID, x, y)
	if type(mapID) ~= "number" or type(x) ~= "number" or type(y) ~= "number" then return false end
	if not (C_Map and Util.Fn(C_Map.SetUserWaypoint) and UiMapPoint and Util.Fn(UiMapPoint.CreateFromCoordinates)) then return false end
	local ok, point = pcall(UiMapPoint.CreateFromCoordinates, mapID, x, y)
	if not ok or not point then return false end
	local set = pcall(C_Map.SetUserWaypoint, point)
	if set and C_SuperTrack and Util.Fn(C_SuperTrack.SetSuperTrackedUserWaypoint) then pcall(C_SuperTrack.SetSuperTrackedUserWaypoint, true) end
	ns.Count(set and "watch.waypoint" or "watch.waypointRefused")
	return set
end

-- Asks the member who saw a target to take us in its group: an addon may
-- not invite, so the member's own click does (see the join band).
function Watch.AskJoin(memberName, tail)
	if not ns.Sync or type(memberName) ~= "string" or not tail then return false end
	local canon = Identity.Canon(memberName)
	ns.Sync.Tell("Z", "Z^" .. tail, memberName, 1)
	joinAsked[canon] = { at = Now(), name = memberName }
	ns.Print(L.BOUNTY_JOIN_SENT:format(memberName))
	ns.Count("watch.joinAsked")
	Util.After(Watch.JOIN_WAIT, "watch-join", function()
		local asked = joinAsked[canon]
		if not asked or Now() - asked.at < Watch.JOIN_WAIT then return end
		joinAsked[canon] = nil
		if not (Get(UnitInParty, memberName) == true or Get(UnitInRaid, memberName) ~= nil) then
			ns.Print(L.BOUNTY_JOIN_NO_ANSWER:format(memberName))
		end
	end)
	return true
end

local function OnJoinAsk(sender, text)
	local member = Identity.Member(sender)
	local tail = text:match("^Z%^([%d%-%x]+)$")
	if not member or not tail or not tail:match(ID_TAIL) then return end
	local bounty = Bounty.ForTarget(tail)
	if not bounty then return end
	ns.Count("watch.joinAskHeard")
	ns.Fire("BountyJoinAsk", { from = member.name, fromTail = member.tail, class = member.class, bounty = bounty, signal = signals[tail] })
end

-- Every message of the watch, from Sync.
function Watch.OnMessage(kind, sender, text)
	if kind == "S" then
		WhenReady(OnSeen, sender, text, Now())
	elseif kind == "Z" then
		WhenReady(OnJoinAsk, sender, text)
	end
end

--------------------------------------------------------------------------------
-- Enemy nameplates
--------------------------------------------------------------------------------

local function CVar(name)
	local value = Get(Util.Fn(C_CVar and C_CVar.GetCVar) or GetCVar, name)
	return value
end

local function SetCVarValue(name, value)
	local fn = Util.Fn(C_CVar and C_CVar.SetCVar) or Util.Fn(SetCVar)
	if not fn then return false end
	return (pcall(fn, name, value))
end

-- Whether enemy nameplates always show.
function Watch.PlatesOn()
	return tostring(CVar("nameplateShowEnemies")) == "1" and tostring(CVar("nameplateShowAll")) == "1"
end

-- Turns enemy nameplates on, always shown, as far as the game lets them
-- reach. Out of combat only. Returns the distance kept.
function Watch.EnablePlates()
	if Get(InCombatLockdown) == true then return nil end
	SetCVarValue("nameplateShowEnemies", "1")
	SetCVarValue("nameplateShowAll", "1")
	for _, distance in ipairs({ "100", "60", "41" }) do
		SetCVarValue("nameplateMaxDistance", distance)
		if tonumber(CVar("nameplateMaxDistance")) == tonumber(distance) then break end
	end
	ns.Count("watch.platesOn")
	return tonumber(CVar("nameplateMaxDistance"))
end

-- The question, asked once, at the first open bounty, out of combat.
local function MaybeAskPlates()
	local store = Store()
	if Waiting() or store.platesAsked or not Prefs.Get("platesPrompt") or Watch.PlatesOn() then return end
	if #Bounty.List("open") == 0 or not InWorld() then return end
	if Get(InCombatLockdown) == true then return end
	store.platesAsked = Now()
	ns.Count("watch.platesAsked")
	ns.Fire("BountyPlatesPrompt")
end

--------------------------------------------------------------------------------
-- Wiring
--------------------------------------------------------------------------------

ns.On("NAME_PLATE_UNIT_ADDED", function(unit) Watch.Look(unit, "plate") end)
ns.On("PLAYER_TARGET_CHANGED", function() Watch.Look("target", "target") end)
ns.On("UPDATE_MOUSEOVER_UNIT", function() Watch.Look("mouseover", "mouseover") end)
ns.On("UNIT_DIED", OnUnitDied)
ns.On("ZONE_CHANGED_NEW_AREA", OnZone)
ns.On("PLAYER_REGEN_ENABLED", MaybeAskPlates)

ns.Hook("RecordStored", function(guid, _, record) WhenReady(OnRecord, guid, record) end)
ns.Hook("RecordAdded", function(guid, _, _, record)
	WhenReady(OnRecord, guid, record)
	if record and record.type == "D" and guid == Identity.me.guid then OnOwnDeath(record) end
end)
-- The bounties ready after login: what waited is done, in its order, and
-- the plates, the target and the mouseover are looked at (none was meanwhile).
ns.Hook("BountiesReady", function()
	local list = deferred
	deferred = {}
	for _, item in ipairs(list) do Util.Guard("watch-deferred", item.fn, unpack(item.args, 1, item.n)) end
	KeepScanning()
	Watch.Look("target", "target")
	Watch.Look("mouseover", "mouseover")
end)
ns.Hook("BountiesChanged", function()
	KeepScanning()
	MaybeAskPlates()
end)
ns.Hook("GuildChanged", function()
	signals, lastNear, quietUntil, nearAt, lastAlert = {}, {}, {}, {}, {}
end)

-- The words kept over a /reload: SEEN_KEEP at most, the SEEN_MAX latest.
ns.Hook("Login", function()
	local seen = Store().seen
	local now, list = Now(), {}
	for tail, signal in pairs(seen) do
		if type(tail) ~= "string" or type(signal) ~= "table" or type(signal.t) ~= "number" or now - signal.t > Watch.SEEN_KEEP then
			seen[tail] = nil
		else
			list[#list + 1] = { tail = tail, t = signal.t }
		end
	end
	if #list > Watch.SEEN_MAX then
		table.sort(list, function(a, b) return a.t > b.t end)
		for index = Watch.SEEN_MAX + 1, #list do seen[list[index].tail] = nil end
	end
end)

ns.Hook("Debug", function()
	local known, kept = 0, 0
	for _ in pairs(signals) do known = known + 1 end
	for _ in pairs(Store().seen) do kept = kept + 1 end
	ns.Print(("bounty watch: %d targets signalled, %d kept, plates %s, scanning %s"):format(known, kept, tostring(Watch.PlatesOn()),
		tostring(scanning)))
end)
