local _, ns = ...

--------------------------------------------------------------------------------
-- The player's moments, worked out from the journals for the animations
--
-- As records come in, this module says what just happened to the player,
-- each as an event (ns.Fire); the alerts (UI/Alerts.lua) decide what shows.
-- Nothing here writes a record or sends a message.
--
--   OwnKill           a kill of my own in the world, killing blow or assist,
--                     with the score between me and the victim
--   KillSpree         my world kills since my last death reach 3 (Curée),
--                     5 (Carnage), 7 (Massacre), 10 (Hécatombe), 15 (Sauvage),
--                     then every 5
--   NemesisKill       I kill the enemy who killed me most, 3 times at least
--   FavoritePreyKill  I kill the enemy I killed most, 5 times at least
--                     (both of the week by default, as the board's card
--                     shows them; of all time, or either, by the setting
--                     rivalPeriod; the 3 and the 5 are the settings
--                     nemesisMin and preyMin; all since 1.0.10)
--   PodiumEnter       my player climbs to 1st, 2nd or 3rd of the week's
--                     players (the Players tab, everywhere)
--   PodiumLeave       my player is pushed out of the first three
--   GuildKill         another member's world kill, as it comes
--
-- Scores are those of the kill feed: the character's kills on an enemy and
-- the enemy's on the character, in the world, from its own journal (Stats
-- has folded the record in before this module hears of it: its hooks are
-- registered first). A kill that reaches a spree tier, or falls on the
-- nemesis or the favourite prey, says so in its OwnKill: its own banner
-- gives way to theirs.
--
-- The podium is looked at a moment after the stats change, once every
-- journal has its scores: one whose scores went (a line purged or replaced,
-- rare) has them made again out of the way first, half a minute at most
-- (1.0.14). At most one podium event per 10 minutes; nothing at the weekly
-- reset, and nothing for what the guild's journals bring in during the
-- minute after login (that is what happened while the player was away, not
-- news).
--------------------------------------------------------------------------------

local Util = ns.Util
local Identity = ns.Identity
local Records = ns.Records
local Stats = ns.Stats
local Now, Get = Util.Now, Util.Get

local Moments = ns.Moments or {}
ns.Moments = Moments

Moments.SPREE_TIERS = { [3] = 1, [5] = 2, [7] = 3, [10] = 4, [15] = 5 }
Moments.SPREE_TOP = 15          -- past it, a tier every SPREE_EVERY kills, the top one
Moments.SPREE_EVERY = 5
Moments.SPREE_LOOK = 2000       -- records looked back for the last death
Moments.NEMESIS_MIN = 3         -- unless the setting nemesisMin says otherwise (1.0.10)
Moments.PREY_MIN = 5            -- unless the setting preyMin says otherwise
Moments.MINIMA = { 3, 5, 7, 10 } -- what the Options offer for either
Moments.PODIUM = 3              -- the places of the podium
Moments.PODIUM_GAP = 600        -- one podium event at most this often
Moments.PODIUM_SETTLE = 60      -- seconds after login (or a guild joined) the podium only takes note
Moments.PODIUM_DELAY = 1        -- the ranking is looked at this long after the stats change
Moments.PODIUM_WAIT = 30        -- the longest it waits then for the journals' scores
Moments.LIVE = 120              -- a record this recent is news; older ones only count

local spree                     -- my world kills since my last death; nil until counted
local podium                    -- what the last look at the week's ranking saw
local podiumDue = false
local podiumSince                -- since when the look waits for the journals' scores
local settleUntil = 0
local PodiumDue
local lastPodiumAt

local function IsWorldKill(record)
	return type(record) == "table" and record.type == "K" and record.bucket == "w" and not record.backfill and record.how ~= "bg"
end
Moments.IsWorldKill = IsWorldKill

local function Blow(how)
	return how == "kb" or how == "pet"
end

-- The name of a zone. Its map info is a table: Util.Get would hand back
-- its marker, so the call is made here.
local function MapName(mapID)
	if type(mapID) ~= "number" or not (C_Map and Util.Fn(C_Map.GetMapInfo)) then return nil end
	local ok, info = pcall(C_Map.GetMapInfo, mapID)
	if not ok or type(info) ~= "table" then return nil end
	local name = info.name
	if type(name) == "string" and not Util.IsSecret(name) and name ~= "" then return name end
	return nil
end

local function Zone(record)
	return MapName(record.mapID) or (type(record.sub) == "string" and record.sub ~= "" and record.sub) or nil
end

local function GroupSize()
	return tonumber(Get(GetNumGroupMembers)) or 0
end

local function Live(record)
	return type(record.t) == "number" and math.abs(Now() - record.t) <= Moments.LIVE
end

--------------------------------------------------------------------------------
-- Sprees
--------------------------------------------------------------------------------

-- My world kills since my last PvP death, read from the journal.
function Moments.CountSpree()
	local guid = Identity.me.guid
	if not guid or not ns.db then return 0 end
	local author = ns.db.authors[guid]
	local head = author and author.head or 0
	local count = 0
	for seq = head, math.max(1, head - Moments.SPREE_LOOK), -1 do
		local record = Records.Get(guid, seq)
		if record then
			if record.type == "D" and not Records.NotPvp(record, guid) then break end
			if IsWorldKill(record) then count = count + 1 end
		end
	end
	return count
end

function Moments.Spree()
	if spree == nil then spree = Moments.CountSpree() end
	return spree
end

-- The tier a spree of that many kills reaches (1 Curée to 5 Sauvage), or nil.
function Moments.Tier(count)
	if type(count) ~= "number" then return nil end
	local tier = Moments.SPREE_TIERS[count]
	if tier then return tier end
	if count > Moments.SPREE_TOP and (count - Moments.SPREE_TOP) % Moments.SPREE_EVERY == 0 then return 5 end
	return nil
end

--------------------------------------------------------------------------------
-- My kills
--------------------------------------------------------------------------------

-- The highest count of a list of the aggregate (victims or killers); only
-- players when the list holds pets too.
local function Top(list)
	local top = 0
	for _, entry in pairs(list) do
		if entry.tail and entry.count > top then top = entry.count end
	end
	return top
end

Moments.RIVAL_PERIODS = { week = true, all = true, both = true }

-- What the nemesis and the favourite prey are judged on: "week" (the
-- default since 1.0.10), "all" time (before it), or "both".
function Moments.RivalPeriod()
	local period = ns.Prefs and ns.Prefs.Get("rivalPeriod")
	if type(period) == "string" and Moments.RIVAL_PERIODS[period] then return period end
	return "week"
end

-- How many deaths to an enemy make it a nemesis at least, how many kills a
-- favourite prey: the player's settings (1.0.10), so that the first fights
-- of a week do not crown anyone; a whole number from 1 to 100, else the
-- default.
local function Minimum(key, default)
	local value = ns.Prefs and ns.Prefs.Get(key)
	if type(value) == "number" and value >= 1 and value <= 100 and value % 1 == 0 then return value end
	return default
end

function Moments.NemesisMin()
	return Minimum("nemesisMin", Moments.NEMESIS_MIN)
end

function Moments.PreyMin()
	return Minimum("preyMin", Moments.PREY_MIN)
end

-- The score with each enemy over one week, as the all-time one counts
-- (the world only, a death on its culprit): kills by victim, deaths by
-- culprit, and the highest of each, players only for the culprits. From
-- the week's scores the journal's aggregate keeps (Stats.WeekScores).
local function WeekScores(agg, week)
	local scores = Stats.WeekScores(agg, week)
	local kills, deaths, topKills, topDeaths = {}, {}, 0, 0
	for bucket, byTail in pairs(scores.victims) do
		if bucket ~= "b" then
			for tail, entry in pairs(byTail) do
				local count = (kills[tail] or 0) + entry.count
				kills[tail] = count
				if count > topKills then topKills = count end
			end
		end
	end
	for bucket, byKey in pairs(scores.killers) do
		if bucket ~= "b" then
			for key, entry in pairs(byKey) do
				if entry.tail then
					local count = (deaths[key] or 0) + entry.count
					deaths[key] = count
					if count > topDeaths then topDeaths = count end
				end
			end
		end
	end
	return kills, deaths, topKills, topDeaths
end
Moments.WeekScores = WeekScores    -- for the tests

-- Whether the victim of my kill is my nemesis, my favourite prey, by the
-- period chosen: for each, the score that made it so ({ kills, deaths,
-- week = true when the week's }), or nil. With "both", all time first: its
-- numbers say more.
local function Rivals(agg, record, kills, deaths)
	local tail = record.vtail
	if not tail then return nil, nil end
	local period = Moments.RivalPeriod()
	local nemesisMin, preyMin = Moments.NemesisMin(), Moments.PreyMin()
	local nemesis, prey
	if period ~= "week" then
		if deaths >= nemesisMin and deaths >= Top(agg.killers) then nemesis = { kills = kills, deaths = deaths } end
		if kills >= preyMin and kills >= Top(agg.victims) then prey = { kills = kills, deaths = deaths } end
	end
	if period ~= "all" and not (nemesis and prey) then
		local weekKills, weekDeaths, topKills, topDeaths = WeekScores(agg, Stats.WeekIndex(record.t))
		local k, d = weekKills[tail] or 0, weekDeaths[tail] or 0
		if not nemesis and d >= nemesisMin and d >= topDeaths then nemesis = { kills = k, deaths = d, week = true } end
		if not prey and k >= preyMin and k >= topKills then prey = { kills = k, deaths = d, week = true } end
	end
	return nemesis, prey
end

local function Victim(record, extra)
	local p = {
		record = record, t = record.t, tail = record.vtail, name = record.vname, class = record.vclass, race = record.vrace,
		sex = record.vsex, level = record.vlevel, con = record.vcon, zone = Zone(record), mapID = record.mapID,
	}
	for key, value in pairs(extra or {}) do p[key] = value end
	return p
end

local function OnOwnKill(seq, record)
	local guid = Identity.me.guid
	local agg = Stats.AuthorAggregate(guid)
	local tail = record.vtail
	local victim = tail and agg.victims[tail] or nil
	local killer = tail and agg.killers[tail] or nil
	local kills = victim and victim.count or 0
	local deaths = killer and killer.count or 0
	local p = Victim(record, {
		seq = seq, how = record.how, blow = Blow(record.how), kills = kills, deaths = deaths,
		groupSize = GroupSize(), count = spree,
	})
	local tier = Moments.Tier(spree)
	if tier then
		p.tier = tier
		ns.Fire("KillSpree", { count = spree, tier = tier, record = record, kill = p })
	end
	local nemesis, prey = Rivals(agg, record, kills, deaths)
	if nemesis then
		p.nemesis = true
		ns.Fire("NemesisKill", Victim(record, { kills = nemesis.kills, killsBefore = math.max(0, nemesis.kills - 1),
			deaths = nemesis.deaths, week = nemesis.week, kill = p }))
	end
	if prey then
		p.prey = true
		ns.Fire("FavoritePreyKill", Victim(record, { count = prey.kills, deaths = prey.deaths, week = prey.week, kill = p }))
	end
	ns.Fire("OwnKill", p)
end

local function OnOwnRecord(seq, record, source)
	if type(record) ~= "table" then return end
	if source == "import" then
		-- Old kills put in the journal: the spree is counted again when asked.
		spree = nil
		return
	end
	if record.type == "D" then
		if not Records.NotPvp(record, Identity.me.guid) then spree = 0 end
		return
	end
	if not IsWorldKill(record) then return end
	-- The journal already holds this kill: counted from it, or one more.
	if spree == nil then spree = Moments.CountSpree() else spree = spree + 1 end
	if Live(record) then OnOwnKill(seq, record) end
end

--------------------------------------------------------------------------------
-- The other members' kills
--------------------------------------------------------------------------------

local function OnStored(guid, seq, record)
	if guid == Identity.me.guid or not IsWorldKill(record) or not Live(record) then return end
	if not Records.InGuild(guid) then return end
	local author = ns.db.authors[guid]
	if author and author.own then return end      -- another character of this account
	local info = Stats.AuthorInfo(guid)
	local agg = Stats.AuthorAggregate(guid)
	local tail = record.vtail
	ns.Fire("GuildKill", Victim(record, {
		guid = guid, seq = seq, how = record.how, blow = Blow(record.how),
		member = info.name, memberClass = info.class, memberLevel = record.alevel or info.level, memberRace = info.race,
		memberSex = info.sex,
		kills = tail and agg.victims[tail] and agg.victims[tail].count or nil,
		deaths = tail and agg.killers[tail] and agg.killers[tail].count or 0,
	}))
end

--------------------------------------------------------------------------------
-- The podium
--------------------------------------------------------------------------------

-- My player's row of the week's ranking (Players tab, everywhere), and the
-- ranking.
function Moments.Standing()
	local rows = Stats.Players("week", "all")
	local mine
	for _, row in ipairs(rows) do
		if row.me then mine = row end
	end
	return mine, rows
end

-- What the last look saw: { place, week, above = { [player key] = true } }.
function Moments.Podium()
	return podium
end

local function Names(list)
	local names = {}
	for index, row in ipairs(list) do names[index] = row.name end
	return names
end

function Moments.LookAtPodium()
	podiumDue = false
	if not ns.db or not Identity.me.guid or not Identity.RosterKnown() then return end
	-- The minute after login tells nothing: the ranking is first looked at
	-- when it ends (Settle), not made at the first roster read, while the
	-- journals' aggregates are still being made a slice at a time.
	if Now() < settleUntil then return end
	-- A journal without its scores would be read whole in this very frame.
	if Stats.Made() then
		podiumSince = nil
	else
		podiumSince = podiumSince or Now()
		if Now() - podiumSince < Moments.PODIUM_WAIT then return PodiumDue() end
		ns.Count("moments.podiumWaited")
		podiumSince = nil
	end
	local week = Stats.CurrentWeek()
	local mine, rows = Moments.Standing()
	local place = mine and mine.rank or nil
	local above = {}
	for _, row in ipairs(rows) do
		if not row.me and (place == nil or row.rank < place) then above[row.key] = true end
	end
	local before = podium
	podium = { place = place, week = week, above = above, at = Now() }
	-- A first look, a new week, the minute after login: only taken note of.
	if not before or before.week ~= week or Now() < settleUntil then return end
	if lastPodiumAt and Now() - lastPodiumAt < Moments.PODIUM_GAP then return end
	local old = before.place
	local top = Moments.PODIUM
	if place and place <= top and (old == nil or place < old) then
		local passed = {}
		for _, row in ipairs(rows) do
			if row.rank > place and before.above[row.key] then passed[#passed + 1] = row end
		end
		lastPodiumAt = Now()
		ns.Fire("PodiumEnter", { old = old, place = place, kills = mine.kills, passed = Names(passed) })
	elseif old and old <= top and (place == nil or place > top) then
		local by
		for _, row in ipairs(rows) do
			if not row.me and (place == nil or row.rank < place) and not before.above[row.key] and (not by or row.rank < by.rank) then by = row end
		end
		local third = rows[top]
		local missing = third and math.max(1, (third.kills or 0) - (mine and mine.kills or 0) + 1) or nil
		lastPodiumAt = Now()
		ns.Fire("PodiumLeave", { old = old, place = place, by = by and by.name or nil, missing = missing })
	end
end

function PodiumDue()
	if podiumDue then return end
	podiumDue = true
	Util.After(Moments.PODIUM_DELAY, "moments-podium", Moments.LookAtPodium)
end

-- A fresh start: the next look only takes note.
local function Settle()
	settleUntil = Now() + Moments.PODIUM_SETTLE
	podium, podiumSince = nil, nil
	Util.After(Moments.PODIUM_SETTLE + 1, "moments-settled", PodiumDue)
end

--------------------------------------------------------------------------------
-- Wiring
--------------------------------------------------------------------------------

ns.Hook("RecordAdded", function(guid, seq, _, record, source)
	if guid ~= Identity.me.guid then return end
	OnOwnRecord(seq, record, source)
end)

ns.Hook("RecordStored", OnStored)

ns.Hook("JournalChanged", function(guid)
	if guid == Identity.me.guid then spree = nil end
end)

ns.Hook("StatsChanged", PodiumDue)
ns.Hook("RosterUpdated", PodiumDue)

ns.Hook("Login", function()
	spree = nil
	Settle()
end)

ns.Hook("GuildChanged", Settle)

ns.Hook("Debug", function()
	local look = podium
	ns.Print(("moments: spree %s, podium place %s (week %s), last podium event %s"):format(tostring(spree),
		tostring(look and look.place), tostring(look and look.week),
		lastPodiumAt and ("%d s ago"):format(Now() - lastPodiumAt) or "never"))
end)
