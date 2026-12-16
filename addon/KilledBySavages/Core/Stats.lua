local _, ns = ...

--------------------------------------------------------------------------------
-- Statistics
--
-- Everything the window shows is computed here from the journals: per
-- character, per player (the characters of one Battle.net account that are
-- still in the guild), for the whole guild (every journal held, departed
-- members included, each enemy death counted once), the hunting board and
-- the kill feed. Periods are weeks aligned on the server's weekly reset.
--
-- A journal is read once into an aggregate, kept until that journal
-- changes: its numbers by week, and its kills, deaths and matches, in one
-- list and by week. Everything else is put together from the aggregates,
-- week by week, so that what a new record costs is its own journal and its
-- own week, however long the guild's history grows.
--------------------------------------------------------------------------------

local Util = ns.Util
local Records = ns.Records
local Identity = ns.Identity

local Stats = {}
ns.Stats = Stats

local WEEK = Util.WEEK
local FALLBACK_ANCHOR = 1793764800     -- 2026-11-04 04:00 UTC, a weekly reset
local DEDUPE_WINDOW = 5                -- seconds between two reports of one enemy death
local DEDUPE_DISTANCE = 0.03           -- map units between two unnamed kills counted once
local REPEAT_WINDOW = 3                -- seconds within which one killer's second death record is the same death
local COMPACT_DELAY = 20
local COMPACT_GAP = 2                  -- seconds between two pages packed
local NONE = {}
local MATCH_LATE = 300                 -- seconds after a teammate's scoreboard within which a match left with none is still that match

Stats.MILESTONES = { 100, 250, 500, 1000, 2500, 5000, 10000, 25000, 50000, 100000 }
Stats.PERIODS = { "week", "last", "all" }
Stats.BUCKETS = { "w", "b", "all" }

-- authors: each journal's aggregate. distinct: the enemy deaths of each
-- week, by week index. The others are what the window asks for, by period.
-- enemies: the hunting board's lists, by kind, period, bucket, filter and
-- week, and every enemy's level (EnemyLevels), emptied wherever the
-- players' lists are and when a level seen is added to them. mains: each
-- player's main (Stats.Mains), dropped wherever the players' lists are,
-- and when the rule on ranks or my own main changes.
local cache = { authors = {}, guild = {}, players = {}, feed = {}, credits = nil, distinct = {}, enemies = {}, mains = nil }
local WarmForget                       -- the aggregate being made after login, dropped (below)
local keepFrom, keepUntil = nil, 0     -- the aggregates keep a week's scores from this week on, until then (KeepFrom)

--------------------------------------------------------------------------------
-- Weeks
--------------------------------------------------------------------------------

function Stats.Anchor()
	local anchor = ns.db and ns.db.weekAnchor
	return type(anchor) == "number" and anchor or FALLBACK_ANCHOR
end

-- Any instant at which a weekly reset happens is a valid anchor; the client
-- says when the next one is.
function Stats.RefreshAnchor()
	if not (C_DateAndTime and Util.Fn(C_DateAndTime.GetSecondsUntilWeeklyReset)) then return end
	local seconds = Util.Get(C_DateAndTime.GetSecondsUntilWeeklyReset)
	if type(seconds) == "number" and seconds >= 0 and seconds <= WEEK then
		ns.db.weekAnchor = Util.Now() + seconds
		-- Weeks are counted from the anchor: nothing worked out before holds.
		cache.authors, cache.guild, cache.players, cache.feed, cache.credits, cache.distinct = {}, {}, {}, {}, nil, {}
		cache.enemies, cache.mains = {}, nil
		keepFrom = nil
		if WarmForget then WarmForget(nil) end
	end
end

function Stats.WeekIndex(t)
	return math.floor((t - Stats.Anchor()) / WEEK)
end

function Stats.CurrentWeek()
	return Stats.WeekIndex(Util.Now())
end

function Stats.WeekStart(index)
	return Stats.Anchor() + index * WEEK
end

-- When a period starts and ends, in server time, and for the running week
-- when its counts start again. All time has neither start nor end.
function Stats.PeriodRange(period)
	local current = Stats.CurrentWeek()
	if period == "week" then return Stats.WeekStart(current), nil, Stats.WeekStart(current + 1) end
	if period == "last" then return Stats.WeekStart(current - 1), Stats.WeekStart(current), nil end
	return nil, nil, nil
end

local function InPeriod(period, week, current)
	if period == "all" then return true end
	if period == "week" then return week == current end
	if period == "last" then return week == current - 1 end
	return false
end

--------------------------------------------------------------------------------
-- Per author
--------------------------------------------------------------------------------

local function NewCounts()
	return { hk = 0, kb = 0, deaths = 0 }
end

local function NewWeek()
	return { w = NewCounts(), b = NewCounts(), u = NewCounts() }
end

local function Bump(week, bucket, field, amount)
	local counts = week[bucket] or week.u
	counts[field] = (counts[field] or 0) + (amount or 1)
end

local function IsKillingBlow(record)
	return record.how == "kb" or record.how == "pet"
end

-- The sex and the guild of an enemy, from the latest record that says
-- them: one that knows nothing of either leaves what an earlier one said.
local function KeepLooks(entry, t, sex, guild)
	if sex ~= nil and (entry.sexAt == nil or t >= entry.sexAt) then entry.sex, entry.sexAt = sex, t end
	if guild ~= nil and (entry.guildAt == nil or t >= entry.guildAt) then entry.guild, entry.guildAt = guild, t end
end

-- One kill or death of a journal as the lists hold it: whose it is, its seq
-- and its time, its bucket, and for a kill what the count of enemy deaths
-- reads (its victim and its place), so a list made of many journals sorts
-- and counts without one more table per item. The record itself is read
-- again when asked for (item.record), by what shows a few items (the feed,
-- the last kills): the history held decoded was most of the addon's memory.
-- The board's lists of a week read the week's scores instead (WeekScores).
-- Kept in the journal's order and by week: a period is then read without
-- going through the whole history.
local ItemMeta = {
	__index = function(item, key)
		if key ~= "record" then return nil end
		local record = Records.Get(item.author, item.seq)
		if record then return record end
		-- Gone since (a purge): what the item knows, until the views made
		-- from it are made again (the purge drops them).
		return { seq = item.seq, t = item.t, bucket = item.b, vtail = item.v, mapID = item.m, x = item.x, y = item.y }
	end,
}

-- The first week whose scores the aggregates keep: last week's. The board's
-- lists of this week and of last week, a card's, the rivals of a kill read
-- them; reading those weeks' records again each time would cost what not
-- keeping the records saves. An older week is read from its items.
local function KeepFrom()
	local now = Util.Now()
	if not keepFrom or now >= keepUntil then
		local current = Stats.CurrentWeek()
		keepFrom, keepUntil = current - 1, Stats.WeekStart(current + 1)
	end
	return keepFrom
end

local function Item(list, byWeek, week, guid, seq, record, provisional)
	local item = { seq = seq, author = guid, t = record.t, b = record.bucket }
	if record.type == "K" then item.v, item.m, item.x, item.y = record.vtail, record.mapID, record.x, record.y end
	if provisional then item.provisional = true end
	setmetatable(item, ItemMeta)
	list[#list + 1] = item
	local weekly = byWeek[week]
	if not weekly then
		weekly = {}
		byWeek[week] = weekly
	end
	weekly[#weekly + 1] = item
end

-- Everything one journal says, by week and bucket, plus the lists the
-- hunting board and the feed need. victims and killers hold the score
-- between the author and each enemy, in the world (victimsB and killersB:
-- the battlegrounds', for the board's lists of all time); weekScores the
-- same scores for each of the last two weeks (WeekScores); levels the
-- highest level the journal says of an enemy otherwise than by a kill of it
-- (Noted), that one being on its entry in victims; repeats holds the seq
-- of the death records that only repeat the death before them, notPvp those
-- of deaths to the character's own blow (Records.NotPvp). The rest is
-- what folding one more record in needs: the seq the journal was read up
-- to, the lifetime counts of its kills, its counter records, its last death.
-- first is the time of the journal's first record (seq 1), once held: when
-- its character started recording (Stats.Mains). held is how many lines the
-- journal held when the aggregate last took some: what tells, when a page
-- comes, that it lacks these lines and no other (Stats.PageStored).
local function NewAggregate()
	return {
		weeks = {}, kills = {}, deaths = {}, victims = {}, killers = {}, victimsB = {}, killersB = {}, levels = {}, repeats = {}, notPvp = {},
		metAt = {}, metSeq = {}, killWeeks = {}, deathWeeks = {}, matches = {}, weekScores = {},
		provisional = 0, records = 0, backfilled = 0, repeated = 0, selfDeaths = 0,
		maxSeq = 0, held = 0, lifeKs = {}, counters = {}, anchor = Stats.Anchor(),
	}
end

-- A counter record covers HKs the server counted with no detail; kills
-- recovered later inside its range are not counted twice. What it adds is
-- set again each time a kill falls inside it.
local function Settle(agg, counter)
	local net = math.max(0, (counter.to - counter.from) - counter.inside)
	if net == counter.applied then return end
	local weekly = agg.weeks[counter.week]
	if not weekly then
		weekly = NewWeek()
		agg.weeks[counter.week] = weekly
	end
	Bump(weekly, counter.bucket, "hk", net - counter.applied)
	counter.applied = net
end

-- The last time the author met an enemy, by its tail: a kill of it, or a
-- PvP death to it or to its pet, outside the battlegrounds (they hide
-- whom). Where a bounty's "last seen" comes from when nobody saw it since.
-- Its time and the record's seq, read again when asked for (Stats.LastMet):
-- two numbers by tail, no table per enemy. Of two in one second, the later
-- in the journal.
local function Met(agg, tail, record, seq)
	if type(tail) ~= "string" or record.bucket == "b" then return end
	local at = agg.metAt[tail]
	if not at or record.t > at or (record.t == at and seq > agg.metSeq[tail]) then
		agg.metAt[tail], agg.metSeq[tail] = record.t, seq
	end
end

-- Whom a death is put on: its killer; for a pet's blow, the player behind
-- the pet when the record names one, by its tail or else by its name
-- (1.0.10); a pet nobody named stays itself, by its name. Returns the key,
-- then what to show of the culprit (tail, name, class, race, kind) and
-- whether its pet dealt the death.
local function Culprit(record)
	if record.otail or record.oname then
		return record.otail or ("name:" .. record.oname), record.otail, record.oname, record.oclass, record.orace, "p", true
	end
	if record.ktail then return record.ktail, record.ktail, record.kname, record.kclass, record.krace, record.kkind, false end
	if record.kname then return "pet:" .. record.kname, nil, record.kname, record.kclass, record.krace, record.kkind, false end
	return nil
end
Stats.Culprit = Culprit

-- When a culprit's name, class or race was said, if not by its newest death
-- (that one: nil): a death that does not say it leaves the one said before.
-- What a list adding up several journals' entries needs to take each as
-- their deaths read one by one would (AddKiller).
local function Said(killer, value, field, at, was)
	if value ~= nil then
		killer[at] = nil
	elseif killer[field] ~= nil and killer[at] == nil then
		killer[at] = was
	end
end

-- What a death put in its place under newer ones (Insert) says of its
-- culprit: it stands where none of the newer ones said it.
local function SaidBefore(killer, value, field, at, t)
	if value ~= nil and (killer[field] == nil or (killer[at] ~= nil and killer[at] < t)) then
		killer[field], killer[at] = value, t
	end
end

-- One more death on a culprit's entry: the count, the deaths its pet dealt
-- and that pet's name, and its looks from the newest record that says them.
-- late: a death that comes after newer ones were read (Insert).
local function Charge(killer, record, name, class, race, byPet, late)
	killer.count = killer.count + 1
	if byPet then
		killer.byPet = (killer.byPet or 0) + 1
		if not killer.petAt or record.t >= killer.petAt then killer.petAt, killer.petName = record.t, record.kname end
	end
	if not killer.lastAt or record.t >= killer.lastAt then
		local was = killer.lastAt
		Said(killer, name, "name", "nameAt", was)
		Said(killer, class, "class", "classAt", was)
		Said(killer, race, "race", "raceAt", was)
		killer.lastAt = record.t
		killer.name, killer.class, killer.race = name or killer.name, class or killer.class, race or killer.race
	elseif late then
		SaidBefore(killer, name, "name", "nameAt", record.t)
		SaidBefore(killer, class, "class", "classAt", record.t)
		SaidBefore(killer, race, "race", "raceAt", record.t)
	end
	KeepLooks(killer, record.t, record.ksex, record.kguild)
end

local function NewKiller(key, tail, kind)
	return { key = key, tail = tail, kind = kind, count = 0 }
end

local function NewVictim(tail)
	return { tail = tail, count = 0, kb = 0 }
end

-- One more kill of an enemy on its entry: the count, the killing blows, and
-- what it looked like at the newest. Not its level, which only goes up and
-- which many kills do not say (the game hides it at times): see Victim.
local function CountKill(victim, record)
	victim.count = victim.count + 1
	if IsKillingBlow(record) then victim.kb = victim.kb + 1 end
	if not victim.lastAt or record.t >= victim.lastAt then
		victim.lastAt = record.t
		victim.name, victim.class, victim.race = record.vname, record.vclass, record.vrace
	end
	KeepLooks(victim, record.t, record.vsex, record.vguild)
end

-- A level a record says of an enemy, kept when it is the highest the
-- journal said so (1.0.14): a character never loses a level, so the highest
-- is the last one, whatever the order the journals are read in. The killer's
-- of a death, never its pet's; the owner's of a pet; a bounty's target's;
-- one read in passing (Levels). One said in a battleground is left out: the
-- game may raise a character's there, and too high a level would stay. An
-- enemy priced with no level is kept with 0: the guild knows it all the same.
local function Noted(agg, tail, level)
	if type(tail) ~= "string" then return end
	local known = agg.levels[tail]
	if not known or (level or 0) > known then agg.levels[tail] = level or 0 end
end

-- A kill on the author's score of all time with its victim, and for one of
-- the world the highest level its kills say (level): the entry has room
-- for it, a table of its own for each enemy killed would not be free.
local function Victim(byTail, record)
	local victim = byTail[record.vtail]
	if not victim then
		victim = NewVictim(record.vtail)
		byTail[record.vtail] = victim
	end
	CountKill(victim, record)
	if record.vlevel and record.bucket ~= "b" and record.vlevel > (victim.level or 0) then victim.level = record.vlevel end
end

--------------------------------------------------------------------------------
-- The scores of a week
--
-- What the board's lists of this week and of last week read (the enemies
-- killed, the culprits), a card's numbers and the rivals of a kill: for
-- each of those two weeks (KeepFrom), each journal's score with each enemy,
-- by bucket (victims, killers) and of every bucket together (allVictims,
-- allKillers), folded with the rest from the week's records in the
-- journal's order. A list made of many journals adds the entries up as the
-- records read one by one would (AddVictim, AddKiller): the same numbers,
-- names and looks, without the records.
--------------------------------------------------------------------------------

local function NewWeekScores()
	return { victims = {}, killers = {}, allVictims = {}, allKillers = {} }
end

local function Copy(entry)
	local copy = {}
	for key, value in pairs(entry) do copy[key] = value end
	return copy
end

-- Where one record counts: the entry of its bucket, made the first time
-- (make(a, b, c)), and the entry of every bucket. While an enemy is met in
-- one bucket only, both are one table (the second returned nil); from its
-- first record in another bucket on, every bucket's is a copy of its own,
-- that record and the next counted on both.
local function WeekEntries(byBucket, whole, bucket, key, make, a, b, c)
	local own = byBucket[bucket]
	if not own then
		own = {}
		byBucket[bucket] = own
	end
	local entry, all = own[key], whole[key]
	if not entry then
		entry = make(a, b, c)
		own[key] = entry
		if not all then
			whole[key] = entry
			return entry, nil
		end
		for _, other in pairs(byBucket) do
			if other ~= own and other[key] == all then
				all = Copy(all)
				whole[key] = all
				break
			end
		end
	end
	if all == entry then return entry, nil end
	return entry, all
end

local function WeekKill(scores, record)
	local tail = record.vtail
	local entry, all = WeekEntries(scores.victims, scores.allVictims, record.bucket or "", tail, NewVictim, tail)
	CountKill(entry, record)
	if all then CountKill(all, record) end
end

local function WeekDeath(scores, record, key, tail, kind, name, class, race, byPet, late)
	local entry, all = WeekEntries(scores.killers, scores.allKillers, record.bucket or "", key, NewKiller, key, tail, kind)
	Charge(entry, record, name, class, race, byPet, late)
	if all then Charge(all, record, name, class, race, byPet, late) end
end

local function WeekScoresOf(agg, week)
	local scores = agg.weekScores[week]
	if not scores then
		scores = NewWeekScores()
		agg.weekScores[week] = scores
	end
	return scores
end

-- One more record of the journal, after those the aggregate holds, and its
-- line when the caller has it. late: one that comes before some of them
-- (Insert puts it in its place in the lists).
local function Fold(agg, author, guid, record, seq, text, late)
	agg.records = agg.records + 1
	if seq > agg.maxSeq then agg.maxSeq = seq end
	if seq == 1 then agg.first = record.t end
	local provisional = author.provisional ~= nil and author.provisional[seq] == true
	if provisional then agg.provisional = agg.provisional + 1 end
	if record.type == "L" then
		-- Levels read in passing: nothing happened, nobody was met.
		for tail, level in pairs(record.levels) do Noted(agg, tail, level) end
		return
	end
	local week = math.floor((record.t - agg.anchor) / WEEK)
	local weekly = agg.weeks[week]
	if not weekly then
		weekly = NewWeek()
		agg.weeks[week] = weekly
	end
	if record.type == "K" then
		-- Battleground kills are counted from the match's scoreboard, not
		-- one by one; here they only feed the timeline.
		if record.bucket ~= "b" then
			Bump(weekly, record.bucket, "hk")
			if IsKillingBlow(record) then Bump(weekly, record.bucket, "kb") end
		end
		-- A backfill kill sits outside the chain: it never falls inside
		-- a counter record's range, and in the world it takes one HK off
		-- the count the addon started from (in a battleground its match
		-- does, below).
		if record.backfill then
			if record.bucket ~= "b" then agg.backfilled = agg.backfilled + 1 end
		elseif type(record.lifeHK) == "number" then
			local life = record.lifeHK
			agg.lifeKs[#agg.lifeKs + 1] = life
			for _, counter in ipairs(agg.counters) do
				if life > counter.from and life <= counter.to then
					counter.inside = counter.inside + 1
					Settle(agg, counter)
				end
			end
		end
		Item(agg.kills, agg.killWeeks, week, guid, seq, record, provisional)
		Met(agg, record.vtail, record, seq)
		-- The score between a member and an enemy counts the world only:
		-- a battleground hides whom the member kills there, so the
		-- deaths there stay out of it too (below). A battleground kill
		-- that names its victim all the same is kept apart, for the
		-- hunting board's lists of all time (Stats.Victims).
		if record.vtail then
			Victim(record.bucket ~= "b" and agg.victims or agg.victimsB, record)
			if week >= KeepFrom() then WeekKill(WeekScoresOf(agg, week), record) end
		end
	elseif record.type == "D" and Records.NotPvp(record, guid) then
		-- The character's own blow: no PvP death, counted nowhere.
		agg.selfDeaths = agg.selfDeaths + 1
		agg.notPvp[seq] = true
	elseif record.type == "D" then
		local key, tail, name, class, race, kind, byPet = Culprit(record)
		if record.bucket ~= "b" then
			if record.klevel and record.kkind ~= "e" then Noted(agg, record.ktail, record.klevel) end
			if record.olevel then Noted(agg, record.otail, record.olevel) end
		end
		-- The client fires PLAYER_DEAD twice at times; a journal written
		-- before 0.1.13 can hold the same death twice in a row. Once,
		-- and the feed skips the copy too. Seconds apart either way: a
		-- backfilled death, older than the one before it in the journal,
		-- is a death of its own.
		local lastDeath = agg.lastDeath
		if lastDeath and key and key == lastDeath.key and math.abs(record.t - lastDeath.t) <= REPEAT_WINDOW then
			agg.repeated = agg.repeated + 1
			agg.repeats[seq] = true
		else
			if record.bucket ~= "b" then Bump(weekly, record.bucket, "deaths") end
			Item(agg.deaths, agg.deathWeeks, week, guid, seq, record, provisional)
			Met(agg, record.ktail, record, seq)
			if record.otail ~= record.ktail then Met(agg, record.otail, record, seq) end
			-- The world's in the score, a battleground's apart (as kills).
			if key then
				local byKey = record.bucket ~= "b" and agg.killers or agg.killersB
				local killer = byKey[key]
				if not killer then
					killer = NewKiller(key, tail, kind)
					byKey[key] = killer
				end
				Charge(killer, record, name, class, race, byPet, late)
				if week >= KeepFrom() then WeekDeath(WeekScoresOf(agg, week), record, key, tail, kind, name, class, race, byPet, late) end
			end
			agg.lastDeath = { t = record.t, key = key }
		end
	elseif record.type == "X" then
		local counter = { week = week, bucket = record.bucket, from = record.fromHK, to = record.toHK, inside = 0, applied = 0 }
		for _, life in ipairs(agg.lifeKs) do
			if life > counter.from and life <= counter.to then counter.inside = counter.inside + 1 end
		end
		agg.counters[#agg.counters + 1] = counter
		Settle(agg, counter)
	elseif record.type == "M" then
		-- Its line, not the record: the scoreboards read it again when they
		-- are made (MatchCredits). The journal holds the same string.
		local line = text or Records.Line(guid, seq)
		if line then agg.matches[#agg.matches + 1] = line end
		if record.backfill then agg.backfilled = agg.backfilled + (record.hk or 0) end
	elseif record.type == "O" then
		Noted(agg, record.ttail, record.tlevel)
	elseif record.type == "W" then
		-- A bounty target seen dying close by: met too.
		Met(agg, record.ttail, record, seq)
	end
end

local function Aggregate(guid)
	local author = ns.db.authors[guid]
	local agg = NewAggregate()
	if not author then return agg end
	agg.held = author.count or 0
	Records.Each(guid, function(record, text, seq) Fold(agg, author, guid, record, seq, text) end)
	return agg
end

--------------------------------------------------------------------------------
-- Lines that come before some of those read (1.0.14)
--
-- A page that fills a hole, a line come live after the next one: each is
-- folded in and put in its place, for the cost of those lines, and the
-- aggregate is the one a reading of the whole journal would make. Before,
-- the aggregate went, and the first thing to ask for it, the look at the
-- podium a second later or that member's next kill, read the whole journal
-- again in one frame, however long.
--
-- Nearly everything the aggregate holds is the same in whatever order the
-- records come: counts, highest levels, last times. What the order decides
-- is looked at first (Fits); when the records held and those that come
-- could tell it otherwise, the journal is read again, as before.
--------------------------------------------------------------------------------

-- Where a seq goes in a list in the journal's order: the index of the first
-- entry that comes after it.
local function Place(list, seq, seqOf)
	local low, high = 1, #list
	while low <= high do
		local middle = math.floor((low + high) / 2)
		if (seqOf and seqOf(list[middle]) or list[middle].seq) < seq then low = middle + 1 else high = middle - 1 end
	end
	return low
end

-- The seq of a line, from its text.
local function SeqOf(text)
	return tonumber(text:match("^[^;]*;(%d+)")) or 0
end

-- Whether a score says something of an enemy from a kill of that very
-- second: which of the two is the later in the journal, it cannot tell.
local function SameSecond(entry, t)
	return entry ~= nil and (entry.lastAt == t or entry.sexAt == t or entry.guildAt == t)
end

local function KillFits(agg, record)
	local tail, t = record.vtail, record.t
	if not tail then return true end
	if SameSecond((record.bucket ~= "b" and agg.victims or agg.victimsB)[tail], t) then return false end
	local scores = agg.weekScores[math.floor((t - agg.anchor) / WEEK)]
	return not scores or not (SameSecond((scores.victims[record.bucket or ""] or NONE)[tail], t) or SameSecond(scores.allVictims[tail], t))
end

-- The deaths, in the journal's order: each of those that come later than
-- every death before it and earlier than every one after it, by more than
-- what makes one of two (REPEAT_WINDOW): none then repeats another, and
-- what they say of their culprits stands by its time. And none between a
-- death held and one that only repeats it.
local function DeathsFit(agg, late)
	local list, count, at = agg.deaths, #late, 1
	local held, come = -math.huge, -math.huge        -- the latest time so far: of those held, of those that come
	for index = 1, #list + 1 do
		local item = list[index]
		while at <= count and (item == nil or late[at].seq < item.seq) do
			local t = late[at].record.t
			if t <= come or t - held <= REPEAT_WINDOW then return false end
			come = t
			at = at + 1
		end
		if item then
			if item.t - come <= REPEAT_WINDOW then return false end
			if item.t > held then held = item.t end
		end
	end
	for seq in pairs(agg.repeats) do
		local first = list[Place(list, seq) - 1]
		for _, line in ipairs(late) do
			if line.seq < seq and (first == nil or line.seq > first.seq) then return false end
		end
	end
	return true
end

-- Whether the records that come (late: { seq, record, text } by seq) can be
-- put in their place.
local function Fits(agg, guid, late)
	local deaths = {}
	for _, line in ipairs(late) do
		local record = line.record
		if record.type == "K" then
			if not KillFits(agg, record) then return false end
		elseif record.type == "D" and not Records.NotPvp(record, guid) then
			deaths[#deaths + 1] = line
		end
	end
	return deaths[1] == nil or DeathsFit(agg, deaths)
end

-- The entries of a list past its first `count`, just added, each put back in
-- its place by seq: both runs are in the journal's order already.
local function InPlace(list, count)
	local added = {}
	for index = count + 1, #list do added[#added + 1] = list[index] end
	local at = #list
	for index = #added, 1, -1 do
		local item = added[index]
		while count > 0 and list[count].seq > item.seq do
			list[at] = list[count]
			count, at = count - 1, at - 1
		end
		list[at] = item
		at = at - 1
	end
end

-- The records that come (late, as in Fits), folded in and put in their place.
local function Insert(agg, author, guid, late)
	-- How long each list is, by the list.
	local lengths = { [agg.kills] = #agg.kills, [agg.deaths] = #agg.deaths }
	for _, line in ipairs(late) do
		local week = math.floor((line.record.t - agg.anchor) / WEEK)
		for _, byWeek in ipairs({ agg.killWeeks, agg.deathWeeks }) do
			local list = byWeek[week]
			if list and not lengths[list] then lengths[list] = #list end
		end
	end
	local newest, lastDeath = agg.deaths[#agg.deaths], agg.lastDeath
	for _, line in ipairs(late) do
		local matches = #agg.matches
		Fold(agg, author, guid, line.record, line.seq, line.text, true)
		if #agg.matches > matches then
			local text = table.remove(agg.matches)
			table.insert(agg.matches, Place(agg.matches, line.seq, SeqOf), text)
		end
	end
	-- What the next death may repeat is the last of the journal.
	if newest and newest.seq > agg.deaths[#agg.deaths].seq then agg.lastDeath = lastDeath end
	for list, count in pairs(lengths) do InPlace(list, count) end
end

-- The lines above the head their author announced changed, the records did
-- not: the marks the items carry, and how many there are.
local function Remark(agg, author, guid)
	local marks = author.provisional or NONE
	for _, list in ipairs({ agg.kills, agg.deaths }) do
		for _, item in ipairs(list) do
			local marked = marks[item.seq] == true or nil
			if item.provisional ~= marked then item.provisional = marked end
		end
	end
	local count = 0
	for seq, marked in pairs(marks) do
		if marked == true and Records.Get(guid, seq) then count = count + 1 end
	end
	agg.provisional = count
end

local NO_SCORES = NewWeekScores()      -- read only

-- The scores of one week of a journal, from its aggregate: those it keeps,
-- for this week and last week; for an older week, made from its items,
-- their records read again, and not kept. Read, never changed.
function Stats.WeekScores(agg, week)
	if week >= KeepFrom() then return agg.weekScores[week] or NO_SCORES end
	local scores = NewWeekScores()
	for _, item in ipairs(agg.killWeeks[week] or NONE) do
		local record = item.record
		if record.vtail then WeekKill(scores, record) end
	end
	for _, item in ipairs(agg.deathWeeks[week] or NONE) do
		local record = item.record
		local key, tail, name, class, race, kind, byPet = Culprit(record)
		if key then WeekDeath(scores, record, key, tail, kind, name, class, race, byPet) end
	end
	return scores
end

--------------------------------------------------------------------------------
-- After login, the aggregates made a slice at a time
--
-- The first look at the bounties wants every journal's aggregate: made at
-- once, that is a third of a second in one frame. Made here instead,
-- WARM_STEP records a frame, the same records in the same order as
-- Aggregate. An aggregate is published only whole: whatever asks for one
-- that is not ready has it finished at once (AuthorAggregate), so no view
-- ever reads a part of a journal as if it were all of it; a journal that
-- changes meanwhile is started again from nothing.
--
-- Those dropped later (a line purged or replaced, a page that could not be
-- put in its place: rare) are made when a view asks. What asks while the
-- player plays and can wait has them made the same way, in smaller slices:
-- Stats.Made.
--------------------------------------------------------------------------------

local WARM_STEP = 300               -- records folded a frame
local WARM_UNPACK = 150             -- a packed page to unpack counts as this many, and starts a slice
local WARM_DELAY = 1                -- seconds after login before the first slice
local AGAIN_STEP = 100              -- records folded a frame while the player plays (Stats.Made)
local warm                          -- { queue = { guid, ... }, job = { guid, agg, author, seq, head, lines }, again }
local warmed = false                -- the login's making ended

-- Whether the aggregates are still being made after login. The bounties wait
-- for the end (StatsWarmed): the packed pages are unpacked by then.
function Stats.Warming()
	return warm ~= nil and not warm.again
end

-- Folds up to budget records of the job's journal; true once it is whole.
-- A packed page not unpacked yet starts a slice of its own (all: finish it
-- now, whatever it costs).
local function Advance(job, budget, all)
	local author, guid, head = job.author, job.guid, job.head
	local used = 0
	while job.seq <= head and used < budget do
		local seq = job.seq
		local pages = author.pages
		if pages and not all then
			local page = Records.PageOf(seq)
			if pages[page] and not Records.Unpacked(author, page) then
				if used > 0 then break end
				used = used + WARM_UNPACK
				-- Held while it is read, over as many slices as that takes.
				job.lines = Records.UnpackPage(author, page)
			end
		end
		job.seq = seq + 1
		local text = Records.Line(guid, seq)
		local record = text and Records.Decode(text)
		if record then
			Fold(job.agg, author, guid, record, seq, text)
			used = used + 1
		end
	end
	return job.seq > head, used
end

local function WarmStep()
	if not warm then return end
	local budget = warm.again and AGAIN_STEP or WARM_STEP
	while budget > 0 do
		local job = warm.job
		if not job then
			local guid = table.remove(warm.queue)
			if not guid then
				local again = warm.again
				warm, warmed = nil, true
				ns.Count(again and "stats.warmedAgain" or "stats.warmed")
				if not again then ns.Fire("StatsWarmed") end
				return
			end
			local author = ns.db.authors[guid]
			if author and not cache.authors[guid] then
				if Records.Sparse(author) then
					-- Walked by what it holds, a small part of it: made at once.
					cache.authors[guid] = Aggregate(guid)
					budget = budget - math.max(1, author.count or 0)
				else
					job = { guid = guid, author = author, agg = NewAggregate(), seq = 1, head = author.head or 0 }
					job.agg.held = author.count or 0
					warm.job = job
				end
			end
		end
		if job then
			local done, used = Advance(job, budget)
			budget = budget - math.max(1, used)
			if done then
				cache.authors[job.guid] = job.agg
				warm.job = nil
			end
		end
	end
	Util.After(0, "stats-warm", WarmStep)
end

local function StartWarm(again)
	local queue = {}
	for guid in pairs(ns.db.authors) do
		if not cache.authors[guid] then queue[#queue + 1] = guid end
	end
	warm = { queue = queue, again = again }
	Util.After(0, "stats-warm", WarmStep)
end

-- Whether every journal of the guild has its aggregate, for what reads them
-- all in the middle of a fight and can wait (Levels): a long journal read
-- again at once is a frame of 60 ms or more. When one is missing the answer
-- is no, and those missing are made out of the way from now on.
function Stats.Made()
	if warm or not warmed then return false end
	for guid in pairs(Records.Scope()) do
		if not cache.authors[guid] then
			StartWarm(true)
			return false
		end
	end
	return true
end

-- A journal's aggregate when it is ready, never made here: for what can do
-- without (Bounty).
function Stats.Ready(guid)
	return cache.authors[guid]
end

-- A journal changed while its aggregate was being made: started again.
WarmForget = function(guid)
	if not warm then return end
	local job = warm.job
	if job and (guid == nil or job.guid == guid) then
		warm.job = nil
		warm.queue[#warm.queue + 1] = job.guid
	end
end

function Stats.AuthorAggregate(guid)
	local agg = cache.authors[guid]
	if not agg then
		local job = warm and warm.job
		if job and job.guid == guid then
			-- Being made: finished now, never read in part.
			Advance(job, math.huge, true)
			warm.job = nil
			agg = job.agg
		else
			agg = Aggregate(guid)
		end
		cache.authors[guid] = agg
	end
	return agg
end

-- The guild an enemy was last seen in: the latest a journal wrote of it (a
-- kill of it, a death to it), or the account's book of the week when newer;
-- and when. nil when none was ever seen: the client gives no guild for a
-- player out of any guild, so none is said.
function Stats.EnemyGuild(tail)
	if type(tail) ~= "string" then return nil end
	local guild, at
	local function Take(entry)
		if entry and entry.guild and type(entry.guildAt) == "number" and (not at or entry.guildAt > at) then
			guild, at = entry.guild, entry.guildAt
		end
	end
	for guid in pairs(Records.Scope()) do
		local agg = Stats.AuthorAggregate(guid)
		Take(agg.victims[tail])
		Take(agg.killers[tail])
	end
	local booked, bookedAt = Identity.BookedGuild(tail)
	if booked and (not at or (bookedAt or 0) >= at) then guild, at = booked, bookedAt end
	return guild, at
end

-- The levels of enemies this member read in passing and has not written in
-- its journal yet (Levels), by tail: its own board shows them already.
local function Unwritten()
	return ns.Levels and ns.Levels.Unwritten() or NONE
end

-- An enemy as the journals held say it: the highest level any of them ever
-- noted (nil when none did), and whether the guild knows it at all: killed,
-- a killer, or a price on its head.
function Stats.NotedLevel(tail)
	if type(tail) ~= "string" then return nil, false end
	local level, known = 0, false
	for guid in pairs(Records.Scope()) do
		local agg = Stats.AuthorAggregate(guid)
		local victim, said = agg.victims[tail], agg.levels[tail]
		if victim then
			known = true
			if victim.level and victim.level > level then level = victim.level end
		end
		if said then
			known = true
			if said > level then level = said end
		end
		if not known and (agg.killers[tail] or agg.victimsB[tail] or agg.killersB[tail]) then known = true end
	end
	return level > 0 and level or nil, known
end

-- The one level of an enemy, for every view (1.0.14): the highest the guild
-- ever noted, whoever did and however, or the one given with it when that
-- one is higher (a unit on screen, a bounty of the Tests panel). nil when
-- nothing says one.
function Stats.EnemyLevel(tail, said)
	local level = type(said) == "number" and said > 0 and said or 0
	if type(tail) == "string" then
		local levels = cache.enemies.levels
		local known
		if levels then
			known = levels[tail]
		else
			known = math.max(Stats.NotedLevel(tail) or 0, Unwritten()[tail] or 0)
		end
		if known and known > level then level = known end
	end
	return level > 0 and level or nil
end

-- When the guild last met an enemy, from every journal held: the record (a
-- kill of it, or a death to it or its pet) and its author; nil if never.
function Stats.LastMet(tail)
	if type(tail) ~= "string" then return nil end
	local best, author, seq
	for guid in pairs(Records.Scope()) do
		local agg = Stats.AuthorAggregate(guid)
		local at = agg.metAt[tail]
		if at and (not best or at > best) then best, author, seq = at, guid, agg.metSeq[tail] end
	end
	if not best then return nil end
	local record = Records.Get(author, seq)
	if not record then return nil end
	return record, author
end

--------------------------------------------------------------------------------
-- Battlegrounds: the scoreboards
--
-- Every match record held, from any journal, names the guild members who
-- were on the board and what they did. The same match seen by several
-- members counts once; a member's own row beats a teammate's copy of it.
-- The match records come from the journals' aggregates, as their lines
-- (read again here, kept by cache.credits until a match comes in), and a
-- match is looked for among those of its own battleground, closed around
-- the same time, only: with every match the guild ever played, what this
-- costs grew as their square.
--------------------------------------------------------------------------------

local function MatchCredits()
	if cache.credits then return cache.credits end
	local credits = { matches = {}, byTail = {}, absorbed = 0 }
	-- The matches known, by battleground and by slot of time, as wide as the
	-- scoreboards of one match may be apart: those of a match are in one slot
	-- or in two next to each other. In the order they were made.
	local byInstance = {}
	local function Slot(record)
		return math.floor((record.t or 0) / Records.MATCH_TOLERANCE)
	end
	-- The first of them that is the record's match and has no row of that
	-- member yet (own: none of its own).
	local function Known(record, tail, own)
		local slots, slot, found = byInstance[record.instanceID or false] or NONE, Slot(record), nil
		for at = slot - 1, slot + 1 do
			for _, candidate in ipairs(slots[at] or NONE) do
				if found and candidate.place > found.place then break end
				local line = tail and candidate.lines[tail]
				if Records.SameMatch(candidate, record) and not (line and (line.own or not own)) then
					found = candidate
					break
				end
			end
		end
		return found
	end
	local function NewMatch(record)
		-- A scoreboard outside any instance (instanceID 0) is a guild raid
		-- in the world, written by hand: its lines credit world kills
		-- instead of battleground ones.
		local match = {
			t = record.t, week = Stats.WeekIndex(record.t), instanceID = record.instanceID,
			world = record.instanceID == 0, lines = {}, from = record.t, to = record.t, place = #credits.matches + 1,
		}
		credits.matches[match.place] = match
		local slots, slot = byInstance[record.instanceID or false], Slot(record)
		if not slots then
			slots = {}
			byInstance[record.instanceID or false] = slots
		end
		slots[slot] = slots[slot] or {}
		slots[slot][#slots[slot] + 1] = match
		return match
	end
	-- The scoreboards first. Never two rows of one member's own in a match:
	-- its second scoreboard is another match.
	local bare = {}
	for guid in pairs(Records.Scope()) do
		local authorTail = Util.Tail(guid)
		for _, text in ipairs(Stats.AuthorAggregate(guid).matches) do
			-- Folded once, so it reads (nil: nothing to credit).
			local record = Records.Decode(text)
			if record and Records.NoScoreboard(record) then
				if authorTail then bare[#bare + 1] = { record = record, tail = authorTail } end
			elseif record then
				local match = Known(record, authorTail, true) or NewMatch(record)
				-- How long members were in it, for the records below.
				local from = record.t - (record.duration or 0)
				if from < match.from then match.from = from end
				if record.t > match.to then match.to = record.t end
				if authorTail then
					match.lines[authorTail] = { tail = authorTail, hk = record.hk or 0, kb = record.kb or 0, deaths = record.deaths or 0, own = true }
				end
				for _, line in ipairs(record.lines or NONE) do
					if line.tail and not match.lines[line.tail] then
						match.lines[line.tail] = { tail = line.tail, name = line.name, hk = line.hk, kb = line.kb, deaths = line.deaths }
					end
				end
			end
		end
	end
	-- Then the records written with no scoreboard, the latest first. When a
	-- teammate's scoreboard of that battleground has the member's row, and
	-- the record falls while the teammate was in the match or as the
	-- battleground shut, it is that match: the row of the scoreboard stands
	-- (it has the killing blows and the deaths) and the record adds nothing.
	-- One record a row: an earlier one is an earlier match of the member.
	-- Anything else is a match of its own, or joins one closed at the same
	-- time in which the member has no row yet.
	-- The matches where a member has a row on a teammate's scoreboard.
	local rows = {}
	for _, match in ipairs(credits.matches) do
		for tail, line in pairs(match.world and NONE or match.lines) do
			if not line.own then
				rows[tail] = rows[tail] or {}
				table.insert(rows[tail], match)
			end
		end
	end
	table.sort(bare, function(a, b)
		if a.record.t ~= b.record.t then return a.record.t > b.record.t end
		if a.tail ~= b.tail then return a.tail < b.tail end
		return (a.record.seq or 0) > (b.record.seq or 0)
	end)
	for _, entry in ipairs(bare) do
		local record, tail = entry.record, entry.tail
		local best, bestGap
		for _, match in ipairs(rows[tail] or NONE) do
			if not match.lines[tail].taken and (record.instanceID == nil or match.instanceID == record.instanceID)
				and record.t >= match.from and record.t <= match.to + MATCH_LATE then
				local gap = math.abs(match.to - record.t)
				if not best or gap < bestGap or (gap == bestGap and match.t < best.t) then best, bestGap = match, gap end
			end
		end
		if best then
			best.lines[tail].taken = true
			credits.absorbed = credits.absorbed + 1
		else
			local match = Known(record, tail, false) or NewMatch(record)
			match.lines[tail] = { tail = tail, hk = record.hk or 0, kb = record.kb or 0, deaths = record.deaths or 0, own = true }
		end
	end
	for _, match in pairs(credits.matches) do
		for tail, line in pairs(match.lines) do
			local byWeek = credits.byTail[tail]
			if not byWeek then
				byWeek = {}
				credits.byTail[tail] = byWeek
			end
			local weekly = byWeek[match.week]
			if not weekly then
				weekly = { b = NewCounts(), w = NewCounts() }
				byWeek[match.week] = weekly
			end
			local counts = weekly[match.world and "w" or "b"]
			counts.hk = counts.hk + (line.hk or 0)
			counts.kb = counts.kb + (line.kb or 0)
			counts.deaths = counts.deaths + (line.deaths or 0)
		end
	end
	cache.credits = credits
	return credits
end
Stats.MatchCredits = MatchCredits

-- Every character the board knows: journals held, plus members credited by
-- a scoreboard without a journal of their own.
local function KnownGuids()
	local set = {}
	for guid in pairs(Records.Scope()) do set[guid] = true end
	for tail in pairs(MatchCredits().byTail) do set["Player-" .. tail] = true end
	return set
end

local function Add(into, counts)
	into.kills = into.kills + (counts.hk or 0)
	into.kb = into.kb + (counts.kb or 0)
	into.deaths = into.deaths + (counts.deaths or 0)
end

local function Finish(sum)
	sum.assists = sum.kills - sum.kb
	if sum.deaths > 0 then
		sum.kd = sum.kills / sum.deaths
	else
		sum.kd = sum.kills
	end
	return sum
end

-- The numbers of one character for a period and a bucket.
function Stats.Character(guid, period, bucket)
	local agg = Stats.AuthorAggregate(guid)
	local sum = { kills = 0, kb = 0, deaths = 0 }
	local current = Stats.CurrentWeek()
	if bucket ~= "b" then
		for week, weekly in pairs(agg.weeks) do
			if InPeriod(period, week, current) then
				if bucket == "all" then
					Add(sum, weekly.w)
					Add(sum, weekly.u)
				else
					Add(sum, weekly[bucket] or NewCounts())
				end
			end
		end
	end
	-- Scoreboard credits: battleground boards, and the hand-written world
	-- ones, each in its bucket.
	local byWeek = MatchCredits().byTail[Util.Tail(guid) or ""]
	for week, weekly in pairs(byWeek or {}) do
		if InPeriod(period, week, current) then
			if bucket == "all" then
				Add(sum, weekly.b)
				Add(sum, weekly.w)
			elseif weekly[bucket] then
				Add(sum, weekly[bucket])
			end
		end
	end
	sum.provisional = agg.provisional
	return Finish(sum)
end

--------------------------------------------------------------------------------
-- Who is who, for display
--------------------------------------------------------------------------------

function Stats.AuthorInfo(guid)
	local author = ns.db.authors[guid]
	local profile = author and author.profile
	local member = Identity.MemberByTail(Util.Tail(guid))
	-- Honorable kills the server counted before the addon's first count,
	-- less those the probe's backfill placed: real, but with no time, victim
	-- or guild to go with them.
	local baseline = profile and profile.baselineHK or nil
	local before = type(baseline) == "number" and math.max(0, baseline - Stats.AuthorAggregate(guid).backfilled) or nil
	return {
		guid = guid,
		name = (profile and profile.name) or (member and member.name) or Util.Tail(guid) or "?",
		class = (profile and profile.class) or (member and member.class) or nil,
		race = profile and profile.race or nil,
		sex = profile and profile.sex or nil,
		level = (member and member.level) or (profile and profile.level) or nil,
		playerKey = profile and profile.playerKey or nil,
		role = profile and profile.role or nil,
		alias = profile and profile.alias or nil,
		-- The player's main as this character states it: a tail, false for
		-- none, nil when its version says nothing of it.
		main = profile and profile.main,
		tail = Util.Tail(guid),
		rankIndex = member and member.rankIndex or nil,
		rankName = member and member.rankName or nil,
		-- When the character itself last stated its profile: a hello, or a
		-- profile of its own. One relayed with a page states nothing.
		statedAt = author and math.max(author.profileAt or 0, author.lastHello or 0) or 0,
		before = before,
		inGuild = member ~= nil,
		verified = author and author.profileVerified == true,
		own = author and author.own == true,
	}
end

-- The level a member had when it wrote a line of its journal: the one the
-- line says (since 1.0.14). A line that says none (an older version's, an
-- imported one) gets the level the member has now only when the member
-- surely had it then: a level never goes down, so one this client had seen
-- before the line and that a list of the guild come after it still gives
-- was the level in between. Else nil, and whether the next list may tell.
function Stats.LevelThen(guid, record)
	if record.alevel then return record.alevel end
	local author = ns.db.authors[guid]
	if not (author and author.levelAt and type(record.t) == "number" and author.levelAt <= record.t
		and Identity.MemberByTail(Util.Tail(guid))) then return nil end
	if record.t < Identity.roster.listAt then return author.level end
	return nil, true
end

--------------------------------------------------------------------------------
-- Each player's main (1.0.13)
--
-- One answer for every view and every member: the names on the boards, the
-- cards, the Me tab, the list of outdated addons and the ranks to hand out
-- (Ranks). The main a player names (see Identity): the last word of its
-- characters, mine the one set here. Named none, or one no longer in the
-- guild, a main by default: among its characters not at the rule's rank
-- of alts and with no public note that calls them an alt ("Reroll de X",
-- see Identity.RerollNote), one already at the rank a main must hold or
-- above, else any of them; of those, the first to start recording, which
-- is when its journal begins (its first record, the same in every copy of
-- the journal), those with nothing held yet after them, then by guid: the
-- same answer whatever order the data is read in. A player whose
-- characters all hold the rank of alts or a note of an alt is told by
-- alts: the board names it after the first of them, and the ranks judge
-- each by its rank and its note (Ranks).
-- Characters in the roster that ran the addon (a profile), as Ranks sees
-- them.
--------------------------------------------------------------------------------

-- When a character started recording: the time of its journal's first
-- record, nil while none is held (nothing recorded yet, or that page still
-- to come).
local function Started(guid)
	return Stats.AuthorAggregate(guid).first
end

local function StartedFirst(a, b)
	if (a.started ~= nil) ~= (b.started ~= nil) then return a.started ~= nil end
	if a.started ~= nil and a.started ~= b.started then return a.started < b.started end
	return a.guid < b.guid
end

-- The first of some characters to start recording; with one, nothing read.
local function Earliest(list)
	if #list == 1 then return list[1] end
	for _, character in ipairs(list) do character.started = Started(character.guid) end
	local best = list[1]
	for index = 2, #list do
		if StartedFirst(list[index], best) then best = list[index] end
	end
	return best
end

-- Every such player by its key: { guid = its main, named = whether its
-- player named it, alts = every character at the rank of alts or noted as
-- an alt, none named }.
function Stats.Mains()
	if cache.mains then return cache.mains end
	local rule = ns.Ranks and ns.Ranks.Rule() or nil
	local alts = rule and rule.reroll and rule.reroll.index or nil
	local expected = rule and rule.expected and rule.expected.index or nil
	local players = {}
	for tail, member in pairs(Identity.roster.byTail) do
		local guid = member.guid or ("Player-" .. tail)
		local author = ns.db.authors[guid]
		local profile = author and author.profile
		if type(profile) == "table" then
			local key = profile.playerKey or ("char:" .. guid)
			local list = players[key]
			if not list then
				list = {}
				players[key] = list
			end
			list[#list + 1] = { guid = guid, tail = tail, rank = type(member.rankIndex) == "number" and member.rankIndex or nil,
				main = profile.main, at = math.max(author.profileAt or 0, author.lastHello or 0),
				noted = Identity.RerollNote(member) ~= nil }
		end
	end
	local mains = {}
	for key, list in pairs(players) do
		-- The main its characters named last; mine is the one set here.
		local word, wordAt, wordGuid, mine
		for _, character in ipairs(list) do
			if character.guid == Identity.me.guid then mine = true end
			if character.main ~= nil and (not wordAt or character.at > wordAt or (character.at == wordAt and character.guid < wordGuid)) then
				word, wordAt, wordGuid = character.main, character.at, character.guid
			end
		end
		if mine then word = Util.Tail(Identity.Main()) end
		local named
		for _, character in ipairs(list) do
			if word and character.tail == word then named = character end
		end
		if named then
			mains[key] = { guid = named.guid, named = true }
		else
			local open, reached = {}, {}
			for _, character in ipairs(list) do
				if (character.rank == nil or character.rank ~= alts) and not character.noted then
					open[#open + 1] = character
					if expected and character.rank and character.rank <= expected then reached[#reached + 1] = character end
				end
			end
			if #open == 0 then
				mains[key] = { guid = Earliest(list).guid, named = false, alts = true }
			else
				mains[key] = { guid = Earliest(#reached > 0 and reached or open).guid, named = false }
			end
		end
	end
	cache.mains = mains
	return mains
end

--------------------------------------------------------------------------------
-- Characters and players
--------------------------------------------------------------------------------

local function SortRows(rows)
	table.sort(rows, function(a, b)
		if a.kills ~= b.kills then return a.kills > b.kills end
		if a.kb ~= b.kb then return a.kb > b.kb end
		if a.deaths ~= b.deaths then return a.deaths < b.deaths end
		return (a.name or "") < (b.name or "")
	end)
	for index, row in ipairs(rows) do row.rank = index end
	return rows
end

-- Every guild member whose journal, or whose scoreboards, say something
-- for the period, ranked; with everyone, those with nothing to show too.
function Stats.Characters(period, bucket, everyone)
	local rows = {}
	local known = KnownGuids()
	for tail, member in pairs(Identity.roster.byTail) do
		local guid = member.guid or ("Player-" .. tail)
		if known[guid] then
			local sum = Stats.Character(guid, period, bucket)
			if everyone or sum.kills > 0 or sum.deaths > 0 then
				local info = Stats.AuthorInfo(guid)
				sum.guid, sum.name, sum.class, sum.level, sum.role = guid, info.name, info.class, info.level, info.role
				sum.playerKey, sum.me, sum.before = info.playerKey, guid == Identity.me.guid, info.before
				rows[#rows + 1] = sum
			end
		end
	end
	return SortRows(rows)
end

-- Whether the word of character a on the name of its player beats that of
-- b: the one that stated its profile last, since the name belongs to the
-- account and an alt that has not logged in since still carries the old
-- one. Profiles from before 1.0.1 have no date: one with a name first,
-- then always the same one.
local function StatedLater(a, b)
	if a.at ~= b.at then return a.at > b.at end
	if (a.alias ~= nil) ~= (b.alias ~= nil) then return a.alias ~= nil end
	return a.guid < b.guid
end

-- Characters grouped by Battle.net account: a player. Only characters still
-- in the guild count. The name is the alias the player chose, else that of
-- its main (Stats.Mains): the character it named so, else the one by
-- default. With everyone, the players with nothing to show for the period
-- too.
function Stats.Players(period, bucket, everyone)
	-- The week is part of the key: at the weekly reset "this week" is another.
	local key = period .. ":" .. bucket .. (everyone and ":everyone:" or ":") .. Stats.CurrentWeek()
	if cache.players[key] then return cache.players[key] end
	local mains = Stats.Mains()
	local groups = {}
	local known = KnownGuids()
	for tail, member in pairs(Identity.roster.byTail) do
		local guid = member.guid or ("Player-" .. tail)
		if known[guid] then
			local info = Stats.AuthorInfo(guid)
			local groupKey = info.playerKey or ("char:" .. guid)
			local group = groups[groupKey]
			if not group then
				group = { key = groupKey, kills = 0, kb = 0, deaths = 0, before = 0, characters = {}, me = false }
				groups[groupKey] = group
			end
			local sum = Stats.Character(guid, period, bucket)
			local ever = Stats.Character(guid, "all", "all")
			group.kills = group.kills + sum.kills
			group.kb = group.kb + sum.kb
			group.deaths = group.deaths + sum.deaths
			group.before = group.before + (info.before or 0)
			group.characters[#group.characters + 1] = { guid = guid, tail = info.tail, name = info.name, class = info.class,
				kills = sum.kills, ever = ever.kills, deaths = sum.deaths }
			local word = { guid = guid, alias = info.alias, at = info.statedAt or 0 }
			if not group.word or StatedLater(word, group.word) then group.word = word end
			if guid == Identity.me.guid then group.me = true end
		end
	end
	local rows = {}
	for _, group in pairs(groups) do
		if everyone or group.kills > 0 or group.deaths > 0 then
			table.sort(group.characters, function(a, b)
				if a.ever ~= b.ever then return a.ever > b.ever end
				return a.name < b.name
			end)
			-- The main the ranks hold to the expected rank, named or by
			-- default, even with nothing on the board yet; a character
			-- that never ran the addon is its own.
			local chosen = mains[group.key]
			local main
			if chosen then
				for _, character in ipairs(group.characters) do
					if character.guid == chosen.guid then main = character end
				end
				main = main or Stats.AuthorInfo(chosen.guid)
			end
			group.mainDeclared = chosen ~= nil and chosen.named == true
			main = main or group.characters[1]
			-- My own name is the one set here, whatever the profiles of
			-- my other characters still say.
			if group.me then
				group.alias = Identity.Alias()
			else
				group.alias = group.word and group.word.alias or nil
			end
			group.word = nil
			group.name = group.alias or main.name
			group.class = main.class
			group.mainGuid = main.guid
			rows[#rows + 1] = Finish(group)
		end
	end
	SortRows(rows)
	cache.players[key] = rows
	return rows
end

-- A ranking, then the rows that keep(row) names among those with nothing
-- to show for the period, taken from the same list made with everyone: for
-- a member the board has something to say about before its first kill.
-- field tells a row from another (a character's guid, a player's key). The
-- ranking is what it is without them, places included: the rows added come
-- after it, numbered on from its last place. A list of its own, and copies
-- of the rows added, so what the stats keep stays as it is.
function Stats.WithIdle(ranked, everyone, field, keep)
	local rows, listed = {}, {}
	for index, row in ipairs(ranked) do
		rows[index] = row
		listed[row[field]] = true
	end
	for _, row in ipairs(everyone) do
		if not listed[row[field]] and keep(row) then
			local idle = {}
			for key, value in pairs(row) do idle[key] = value end
			idle.rank = #rows + 1
			rows[#rows + 1] = idle
		end
	end
	return rows
end

--------------------------------------------------------------------------------
-- The guild
--------------------------------------------------------------------------------

local function Oldest(a, b)
	if a.t ~= b.t then return a.t < b.t end
	return a.author < b.author
end

local function Newest(a, b)
	if a.t ~= b.t then return a.t > b.t end
	return a.author < b.author
end

-- The world kills of one week, from every journal, sorted by time, with
-- those of the two weeks next to it that fall within the window of its
-- ends: a death reported twice across a weekly reset is still one death.
-- Battleground kills name nobody and carry no position, so they would each
-- count as an enemy death of their own: matches count them instead (see
-- Stats.Guild). Returns the list and the week's start and end.
local function WeekKills(week)
	local from = Stats.WeekStart(week)
	local to = from + WEEK
	local list = {}
	for guid in pairs(Records.Scope()) do
		local byWeek = Stats.AuthorAggregate(guid).killWeeks
		for _, kill in ipairs(byWeek[week] or NONE) do
			if kill.b ~= "b" then list[#list + 1] = kill end
		end
		for _, kill in ipairs(byWeek[week - 1] or NONE) do
			if kill.t >= from - DEDUPE_WINDOW and kill.b ~= "b" then list[#list + 1] = kill end
		end
		for _, kill in ipairs(byWeek[week + 1] or NONE) do
			if kill.t <= to + DEDUPE_WINDOW and kill.b ~= "b" then list[#list + 1] = kill end
		end
	end
	table.sort(list, Oldest)
	return list, from, to
end

-- Two kill items (Item: m, x, y) close enough to be one death.
local function Near(a, b)
	if a.m == nil or a.m ~= b.m then return false end
	if a.x == nil or b.x == nil or a.y == nil or b.y == nil then return true end
	return math.abs(a.x - b.x) <= DEDUPE_DISTANCE and math.abs(a.y - b.y) <= DEDUPE_DISTANCE
end

-- Enemy deaths counted once: a named kill repeats one reported within the
-- window by another member; an unnamed kill is absorbed by any named one
-- near it in time, or by another unnamed one from someone else next to it.
-- The list is sorted by time; only the kills from `from` up to `to` are
-- counted, the others are there to be compared with. Read from the items
-- alone (victim, place): no record is decoded.
local function DistinctKills(list, from, to)
	local distinct = 0
	local lastSeen = {}
	for index, item in ipairs(list) do
		local counted = item.t >= from and item.t < to
		if item.v then
			local last = lastSeen[item.v]
			if counted and (not last or item.t - last > DEDUPE_WINDOW) then distinct = distinct + 1 end
			lastSeen[item.v] = item.t
		elseif counted then
			local absorbed = false
			local j = index - 1
			while j >= 1 and item.t - list[j].t <= DEDUPE_WINDOW do
				local other = list[j]
				if other.v or (other.author ~= item.author and Near(other, item)) then
					absorbed = true
					break
				end
				j = j - 1
			end
			j = index + 1
			while not absorbed and j <= #list and list[j].t - item.t <= DEDUPE_WINDOW do
				if list[j].v then absorbed = true end
				j = j + 1
			end
			if not absorbed then distinct = distinct + 1 end
		end
	end
	return distinct
end

-- The enemy deaths of one week in the world, kept until a kill of that
-- week comes in.
local function WeekDistinct(week)
	local known = cache.distinct[week]
	if not known then
		known = DistinctKills(WeekKills(week))
		cache.distinct[week] = known
	end
	return known
end

-- Those of a period: the sum of its weeks, so all time costs what the
-- weeks not counted yet cost.
local function Distinct(period, current)
	if period == "week" then return WeekDistinct(current) end
	if period == "last" then return WeekDistinct(current - 1) end
	if period ~= "all" then return 0 end
	local seen, total = {}, 0
	for guid in pairs(Records.Scope()) do
		for week in pairs(Stats.AuthorAggregate(guid).killWeeks) do
			if not seen[week] then
				seen[week] = true
				total = total + WeekDistinct(week)
			end
		end
	end
	return total
end

-- A kill stored at a time changes the count of its week, and of the week
-- next to it when it falls within the window of that end.
local function DropDistinct(t)
	local week = Stats.WeekIndex(t)
	local from = Stats.WeekStart(week)
	cache.distinct[week] = nil
	if t - from <= DEDUPE_WINDOW then cache.distinct[week - 1] = nil end
	if from + WEEK - t <= DEDUPE_WINDOW then cache.distinct[week + 1] = nil end
end

function Stats.Guild(period, bucket)
	local current = Stats.CurrentWeek()
	local key = period .. ":" .. bucket .. ":" .. current
	if cache.guild[key] then return cache.guild[key] end
	local sum = { kills = 0, kb = 0, deaths = 0, authors = 0, provisional = 0 }
	for guid in pairs(KnownGuids()) do
		local character = Stats.Character(guid, period, bucket)
		sum.kills = sum.kills + character.kills
		sum.kb = sum.kb + character.kb
		sum.deaths = sum.deaths + character.deaths
		sum.provisional = sum.provisional + character.provisional
		if ns.db.authors[guid] then sum.authors = sum.authors + 1 end
	end
	Finish(sum)
	-- Enemy deaths. In the world each victim once, from the kill records.
	-- In a battleground victims are secret, so each match counts the
	-- guild's killing blows on its scoreboard or, when higher, the
	-- honorable kills of the member who took part in the most deaths: a
	-- floor, never the members' sum, since their honorable kills overlap
	-- when they fight together.
	sum.distinct = bucket == "b" and 0 or Distinct(period, current)
	if bucket ~= "w" then
		for _, match in pairs(MatchCredits().matches) do
			-- A world scoreboard's deaths are already counted from the
			-- witnesses' kill records.
			if not match.world and InPeriod(period, match.week, current) then
				local blows, most = 0, 0
				for _, line in pairs(match.lines) do
					blows = blows + (line.kb or 0)
					most = math.max(most, line.hk or 0)
				end
				sum.distinct = sum.distinct + math.max(blows, most)
			end
		end
	end
	cache.guild[key] = sum
	return sum
end

-- The next milestone of the guild, on enemy deaths of all time.
function Stats.Milestone()
	local distinct = Stats.Guild("all", "all").distinct
	local previous, nextOne = 0, nil
	for _, milestone in ipairs(Stats.MILESTONES) do
		if distinct >= milestone then
			previous = milestone
		elseif not nextOne then
			nextOne = milestone
		end
	end
	nextOne = nextOne or Stats.MILESTONES[#Stats.MILESTONES]
	return { distinct = distinct, previous = previous, next = nextOne, progress = math.min(1, (distinct - previous) / math.max(1, nextOne - previous)) }
end

--------------------------------------------------------------------------------
-- The hunting board
--------------------------------------------------------------------------------

local function Scoped(filter)
	local guids = {}
	if filter and filter.guid then
		guids[#guids + 1] = filter.guid
	elseif filter and filter.playerKey then
		for tail, member in pairs(Identity.roster.byTail) do
			local guid = member.guid or ("Player-" .. tail)
			local info = ns.db.authors[guid] and Stats.AuthorInfo(guid)
			if info and info.playerKey == filter.playerKey then guids[#guids + 1] = guid end
		end
	else
		for guid in pairs(Records.Scope()) do guids[#guids + 1] = guid end
	end
	return guids
end

-- The lists below are made once per period, bucket, filter and week, and
-- kept in cache.enemies until anything they read changes (see the wiring).
-- The whole list is shared: callers read it, never change it; a limit
-- gives a copy of its head.
local function FilterKey(filter)
	if filter and filter.guid then return "g:" .. filter.guid end
	if filter and filter.playerKey then return "p:" .. filter.playerKey end
	return "*"
end

local function Kept(kind, period, bucket, filter, limit, make)
	local key = ("%s|%s|%s|%s|%d"):format(kind, tostring(period), tostring(bucket), FilterKey(filter), Stats.CurrentWeek())
	local rows = cache.enemies[key]
	if not rows then
		rows = make(period, bucket, filter)
		cache.enemies[key] = rows
	end
	if not limit or #rows <= limit then return rows end
	local head = {}
	for index = 1, limit do head[index] = rows[index] end
	return head
end

-- The scores of all time each journal keeps (world, battlegrounds), for a
-- bucket.
local function AllTime(world, battlegrounds, bucket)
	if bucket == "w" then return { world } end
	if bucket == "b" then return { battlegrounds } end
	return { world, battlegrounds }
end

-- The level of every enemy that has one (as Stats.EnemyLevel), by its tail.
-- Every list reads its levels here, a week's or a player's too: an enemy has
-- no level only when nothing the guild wrote ever said one, and the same
-- one on every list. Kept with the lists.
local function EnemyLevels()
	local levels = cache.enemies.levels
	if levels then return levels end
	levels = {}
	for guid in pairs(Records.Scope()) do
		local agg = Stats.AuthorAggregate(guid)
		for tail, entry in pairs(agg.victims) do
			local level = entry.level
			if level and level > (levels[tail] or 0) then levels[tail] = level end
		end
		for tail, level in pairs(agg.levels) do
			if level > (levels[tail] or 0) then levels[tail] = level end
		end
	end
	for tail, level in pairs(Unwritten()) do
		if level > (levels[tail] or 0) then levels[tail] = level end
	end
	cache.enemies.levels = levels
	return levels
end
Stats.EnemyLevels = EnemyLevels

-- A journal's score with an enemy, added to the list's entry: the same
-- numbers as its kills read one by one.
local function AddVictim(byTail, entry, guid)
	local victim = byTail[entry.tail]
	if not victim then
		victim = { tail = entry.tail, count = 0, kb = 0, by = {}, byCount = 0 }
		byTail[entry.tail] = victim
	end
	victim.count, victim.kb = victim.count + entry.count, victim.kb + entry.kb
	if not victim.by[guid] then
		victim.by[guid] = true
		victim.byCount = victim.byCount + 1
	end
	if not victim.lastAt or entry.lastAt >= victim.lastAt then
		victim.lastAt = entry.lastAt
		victim.name, victim.class, victim.race = entry.name, entry.class, entry.race
	end
	KeepLooks(victim, entry.sexAt, entry.sex, nil)
	KeepLooks(victim, entry.guildAt, nil, entry.guild)
end

-- The week whose scores a period reads: this week's, last week's; none for
-- all time.
local function PeriodWeek(period, current)
	if period == "week" then return current end
	if period == "last" then return current - 1 end
	return nil
end

-- The enemies most killed, by the guild, a player or a character. All time
-- is read from the scores each journal keeps, a week from its scores of
-- that week.
local function MakeVictims(period, bucket, filter)
	local current = Stats.CurrentWeek()
	local week = PeriodWeek(period, current)
	local byTail = {}
	for _, guid in ipairs(Scoped(filter)) do
		local agg = Stats.AuthorAggregate(guid)
		if period == "all" then
			for _, scores in ipairs(AllTime(agg.victims, agg.victimsB, bucket)) do
				for _, entry in pairs(scores) do AddVictim(byTail, entry, guid) end
			end
		elseif week then
			local scores = Stats.WeekScores(agg, week)
			for _, entry in pairs(bucket == "all" and scores.allVictims or scores.victims[bucket] or NONE) do
				AddVictim(byTail, entry, guid)
			end
		end
	end
	local rows, levels = {}, EnemyLevels()
	for tail, victim in pairs(byTail) do
		-- Kept in the cache: the members counted, not their set.
		victim.by = nil
		victim.level = levels[tail]
		rows[#rows + 1] = victim
	end
	table.sort(rows, function(a, b)
		if a.count ~= b.count then return a.count > b.count end
		if a.lastAt ~= b.lastAt then return (a.lastAt or 0) > (b.lastAt or 0) end
		return (a.name or "") < (b.name or "")
	end)
	return rows
end

function Stats.Victims(period, bucket, filter, limit)
	return Kept("v", period, bucket, filter, limit, MakeVictims)
end

-- A journal's score with a culprit, added to the list's entry (as Charge).
-- exact (a week's lists): a name, a class or a race the journal said before
-- the list's newest death so far leaves the list's, as the deaths read one
-- by one would (Said); all time keeps its own way of adding them up.
local function AddKiller(byKey, entry, guid, exact)
	local killer = byKey[entry.key]
	if not killer then
		killer = { key = entry.key, tail = entry.tail, kind = entry.kind, count = 0, victims = {}, victimCount = 0 }
		byKey[entry.key] = killer
	end
	if not killer.victims[guid] then
		killer.victims[guid] = true
		killer.victimCount = killer.victimCount + 1
	end
	killer.count = killer.count + entry.count
	if entry.byPet then
		killer.byPet = (killer.byPet or 0) + entry.byPet
		if not killer.petAt or entry.petAt >= killer.petAt then killer.petAt, killer.petName = entry.petAt, entry.petName end
	end
	local was = killer.lastAt
	if not was or entry.lastAt >= was then
		killer.lastAt = entry.lastAt
		if exact and was then
			if entry.name ~= nil and (entry.nameAt or entry.lastAt) >= was then killer.name = entry.name end
			if entry.class ~= nil and (entry.classAt or entry.lastAt) >= was then killer.class = entry.class end
			if entry.race ~= nil and (entry.raceAt or entry.lastAt) >= was then killer.race = entry.race end
		else
			killer.name, killer.class, killer.race = entry.name or killer.name, entry.class or killer.class, entry.race or killer.race
		end
	end
	KeepLooks(killer, entry.sexAt, entry.sex, nil)
	KeepLooks(killer, entry.guildAt, nil, entry.guild)
end

-- Who kills us the most. All time from the scores each journal keeps, a
-- week from its scores of that week.
local function MakeKillers(period, bucket, filter)
	local current = Stats.CurrentWeek()
	local week = PeriodWeek(period, current)
	local byKey = {}
	for _, guid in ipairs(Scoped(filter)) do
		local agg = Stats.AuthorAggregate(guid)
		if period == "all" then
			for _, scores in ipairs(AllTime(agg.killers, agg.killersB, bucket)) do
				for _, entry in pairs(scores) do AddKiller(byKey, entry, guid) end
			end
		elseif week then
			local scores = Stats.WeekScores(agg, week)
			for _, entry in pairs(bucket == "all" and scores.allKillers or scores.killers[bucket] or NONE) do
				AddKiller(byKey, entry, guid, true)
			end
		end
	end
	-- An owner its pet's tooltip named, with no tail: the player of that
	-- name when the list has one (names are unique on Forever).
	local byName = {}
	for _, killer in pairs(byKey) do
		if killer.tail and killer.name then byName[killer.name] = killer end
	end
	for key, killer in pairs(byKey) do
		local into = key:sub(1, 5) == "name:" and byName[key:sub(6)] or nil
		if into then
			into.count, into.byPet = into.count + killer.count, (into.byPet or 0) + (killer.byPet or 0)
			for guid in pairs(killer.victims) do
				if not into.victims[guid] then
					into.victims[guid] = true
					into.victimCount = into.victimCount + 1
				end
			end
			if (killer.lastAt or 0) > (into.lastAt or 0) then into.lastAt = killer.lastAt end
			if killer.petAt and (not into.petAt or killer.petAt > into.petAt) then into.petAt, into.petName = killer.petAt, killer.petName end
			byKey[key] = nil
		end
	end
	local rows, levels = {}, EnemyLevels()
	for _, killer in pairs(byKey) do
		-- Kept in the cache: the members counted, not their set.
		killer.victims = nil
		killer.level = killer.kind ~= "e" and killer.tail and levels[killer.tail] or nil
		rows[#rows + 1] = killer
	end
	table.sort(rows, function(a, b)
		if a.count ~= b.count then return a.count > b.count end
		return (a.lastAt or 0) > (b.lastAt or 0)
	end)
	return rows
end

function Stats.Killers(period, bucket, filter, limit)
	return Kept("k", period, bucket, filter, limit, MakeKillers)
end

--------------------------------------------------------------------------------
-- The feed
--------------------------------------------------------------------------------

-- The latest kills and deaths of the guild, newest first: those of a period
-- when one is given, cut to the limit after the period is applied.
function Stats.Feed(limit, bucket, period)
	period = period or "all"
	local current = Stats.CurrentWeek()
	local key = tostring(limit) .. ":" .. tostring(bucket) .. ":" .. period .. ":" .. current
	if cache.feed[key] then return cache.feed[key] end
	-- The weeks of the period, the newest first. All time stops at the week
	-- that fills the limit: nothing older can come before what it holds.
	local weeks = {}
	if period == "week" then
		weeks[1] = current
	elseif period == "last" then
		weeks[1] = current - 1
	elseif period == "all" then
		local seen = {}
		for guid in pairs(Records.Scope()) do
			local agg = Stats.AuthorAggregate(guid)
			for _, byWeek in ipairs({ agg.killWeeks, agg.deathWeeks }) do
				for week in pairs(byWeek) do
					if not seen[week] then
						seen[week] = true
						weeks[#weeks + 1] = week
					end
				end
			end
		end
		table.sort(weeks, function(a, b) return a > b end)
	end
	local list = {}
	local function Take(items)
		for index = 1, #items do
			local item = items[index]
			if bucket == "all" or item.b == bucket then list[#list + 1] = item end
		end
	end
	for _, week in ipairs(weeks) do
		for guid in pairs(Records.Scope()) do
			local agg = Stats.AuthorAggregate(guid)
			Take(agg.killWeeks[week] or NONE)
			Take(agg.deathWeeks[week] or NONE)
		end
		if limit and #list >= limit then break end
	end
	table.sort(list, Newest)
	-- The rows are the feed's own: the items belong to the aggregates.
	local rows = {}
	for index = 1, math.min(limit or #list, #list) do
		local item = list[index]
		rows[index] = {
			t = item.t, record = item.record, author = item.author, provisional = item.provisional,
			info = Stats.AuthorInfo(item.author),
		}
	end
	cache.feed[key] = rows
	return rows
end

-- The last kills of one character, newest first.
function Stats.LastKills(guid, limit)
	local agg = Stats.AuthorAggregate(guid)
	local list = {}
	for index = #agg.kills, math.max(1, #agg.kills - (limit or 5) + 1), -1 do
		list[#list + 1] = agg.kills[index]
	end
	return list
end

--------------------------------------------------------------------------------
-- Cache and wiring
--------------------------------------------------------------------------------

-- A journal changed: its aggregate goes, and what is put together from the
-- aggregates. With the one record that was appended or received live, what
-- that record cannot touch stays: the enemy deaths of the other weeks, the
-- scoreboards unless it is a match. Anything else (a purge, a repair, a
-- copy replaced) may have changed any week.
function Stats.Invalidate(guid, record, replaced, seq)
	local one = guid and type(record) == "table" and type(record.t) == "number" and not replaced
	-- That one record, when it comes after everything the journal's
	-- aggregate was made from, is folded into it: a kill then costs its own
	-- count, not a reading of the whole journal. The journal's copy is what
	-- is folded. One that comes before some of it is put in its place, as a
	-- page's are. Anything else, and the aggregate is made again when asked.
	local agg = one and cache.authors[guid] or nil
	if agg and type(seq) == "number" and seq < agg.maxSeq then return Stats.PageStored(guid, { seq }) end
	local author = agg and ns.db.authors[guid] or nil
	local kept = author and type(seq) == "number" and seq > agg.maxSeq and agg.anchor == Stats.Anchor() and Records.Get(guid, seq) or nil
	if kept then
		agg.held = agg.held + 1
		Fold(agg, author, guid, kept, seq)
		ns.Count("stats.folded")
	elseif guid then
		cache.authors[guid] = nil
		WarmForget(guid)
	else
		cache.authors = {}
		WarmForget(nil)
	end
	cache.guild, cache.players, cache.feed, cache.enemies, cache.mains = {}, {}, {}, {}, nil
	if one then
		if record.type == "K" then DropDistinct(record.t) end
		if record.type == "M" then cache.credits = nil end
	else
		cache.distinct, cache.credits = {}, nil
	end
	ns.Fire("StatsChanged", guid)
end

-- A page stored, with the seqs it added (none replaced): they are folded
-- into the journal's aggregate in the journal's order, those that fill a
-- hole under what was read put in their place: the aggregate a reading of
-- the whole journal would make, for the cost of the page. The journal is
-- read again for anything else: another anchor, a line held that the
-- aggregate was not told of, lines whose order alone decides what they say
-- (Fits).
function Stats.PageStored(guid, seqs)
	local agg = guid and type(seqs) == "table" and seqs[1] ~= nil and cache.authors[guid] or nil
	local author = agg and agg.anchor == Stats.Anchor() and ns.db.authors[guid] or nil
	if not author or (author.count or 0) ~= agg.held + #seqs then return Stats.Invalidate(guid) end
	local sorted = {}
	for index, seq in ipairs(seqs) do sorted[index] = seq end
	table.sort(sorted)
	-- Every line read first: one with no time, and the journal is read again.
	local late, after = {}, {}
	for _, seq in ipairs(sorted) do
		local record, text = Records.Get(guid, seq)
		if record then
			if type(record.t) ~= "number" then return Stats.Invalidate(guid) end
			local list = seq < agg.maxSeq and late or after
			list[#list + 1] = { seq = seq, record = record, text = text }
		end
	end
	if late[1] then
		if not Fits(agg, guid, late) then
			ns.Count("stats.pageApart")
			return Stats.Invalidate(guid)
		end
		Insert(agg, author, guid, late)
	end
	for _, line in ipairs(after) do Fold(agg, author, guid, line.record, line.seq, line.text) end
	agg.held = agg.held + #seqs
	-- A relayed page marks what it says again, too (Sync).
	if author.provisional then Remark(agg, author, guid) end
	for _, list in ipairs({ late, after }) do
		for _, line in ipairs(list) do
			if line.record.type == "K" then DropDistinct(line.record.t) end
			if line.record.type == "M" then cache.credits = nil end
		end
	end
	ns.Count(late[1] and "stats.pageInserted" or "stats.pageFolded")
	cache.guild, cache.players, cache.feed, cache.enemies, cache.mains = {}, {}, {}, {}, nil
	ns.Fire("StatsChanged", guid)
end

-- The lines of a journal above the head its author announced are others
-- than before (Sync), and no line changed: what shows them follows, nothing
-- is read again.
function Stats.Remarked(guid)
	local agg, author = cache.authors[guid], ns.db.authors[guid]
	if not agg or not author then return Stats.Invalidate(guid) end
	Remark(agg, author, guid)
	ns.Count("stats.remarked")
	cache.guild, cache.players, cache.feed, cache.enemies, cache.mains = {}, {}, {}, {}, nil
	ns.Fire("StatsChanged", guid)
end

ns.Hook("RecordAdded", function(guid, seq, _, record) Stats.Invalidate(guid, record, nil, seq) end)
ns.Hook("RecordStored", function(guid, seq, record, _, replaced) Stats.Invalidate(guid, record, replaced, seq) end)
-- seqs: the lines touched, nil when they are not known. how: nil, they were
-- added; "changed", some were replaced or purged; "marks", no line changed,
-- only which of them wait for their author's word.
ns.Hook("JournalChanged", function(guid, seqs, how)
	if how == "marks" then
		Stats.Remarked(guid)
	elseif seqs and not how then
		Stats.PageStored(guid, seqs)
	else
		Stats.Invalidate(guid)
	end
end)
-- Another set of journals is the guild's (a guild joined or left, a member's journal just come): what one journal says stays, what is put together from them is made again.
ns.Hook("ScopeChanged", function()
	cache.guild, cache.players, cache.feed, cache.distinct, cache.credits = {}, {}, {}, {}, nil
	cache.enemies, cache.mains = {}, nil
	ns.Fire("StatsChanged")
end)
-- A profile says who a character is, not what it did: the journals'
-- aggregates stay, only the lists that show names are made again.
ns.Hook("ProfileChanged", function(guid)
	cache.players, cache.feed, cache.enemies, cache.mains = {}, {}, {}, nil
	ns.Fire("StatsChanged", guid)
end)
-- The roster says who is a member and what they are called: the guild's
-- totals read neither, and stay.
ns.Hook("RosterUpdated", function() cache.players, cache.feed, cache.enemies, cache.mains = {}, {}, {}, nil end)
-- The rule on ranks says which characters may be a main by default: the
-- players' names and mains are made again, and whatever shows them told.
ns.Hook("RanksChanged", function()
	cache.players, cache.feed, cache.enemies, cache.mains = {}, {}, {}, nil
	ns.Fire("StatsChanged")
end)
-- My own main, set here: my profile goes out with it (ProfileChanged) when
-- this character is known; here even when it is not yet.
ns.Hook("MainChanged", function() cache.players, cache.feed, cache.enemies, cache.mains = {}, {}, {}, nil end)
-- The hunting board's lists serve the board alone: they go when it closes.
ns.Hook("BoardHidden", function() cache.enemies = {} end)
-- A level read in passing (Levels): the lists that show it are made again.
ns.Hook("LevelsChanged", function() cache.enemies = {} end)

-- Old complete pages are packed after login, out of the way and one at a
-- time: packing is the heaviest thing the addon does, tens of milliseconds
-- a page, and a member who just caught up with a guild has hundreds to
-- pack. Never in combat. Packing changes no record: the stats stay.
local function CompactStep()
	if Util.Get(InCombatLockdown) == true then
		Util.After(COMPACT_GAP * 5, "compact", CompactStep)
		return
	end
	local olderThan = Stats.WeekStart(Stats.CurrentWeek() - 1)
	if Records.Compact(olderThan, 1) > 0 then Util.After(COMPACT_GAP, "compact", CompactStep) end
end

-- The weekly reset: what is counted by week starts again, and every view
-- that shows the week is told, the board open or not. Each list is kept by
-- its week already; this is what makes an open board show the new one.
-- The scores of the week before last go: nothing reads them any more
-- (Stats.WeekScores makes an older week's from its items).
local function DropOldScores(agg, from)
	for week in pairs(agg.weekScores) do
		if week < from then agg.weekScores[week] = nil end
	end
end

local weekToken
local function WatchWeek()
	local token = {}
	weekToken = token
	local next = Stats.WeekStart(Stats.CurrentWeek() + 1)
	Util.After(math.max(1, next - Util.Now() + 1), "stats-week", function()
		if weekToken ~= token then return end
		cache.guild, cache.players, cache.feed, cache.enemies, cache.mains = {}, {}, {}, {}, nil
		local from = KeepFrom()
		for _, agg in pairs(cache.authors) do DropOldScores(agg, from) end
		if warm and warm.job then DropOldScores(warm.job.agg, from) end
		ns.Fire("StatsChanged")
		WatchWeek()
	end)
end

ns.Hook("Login", function()
	Stats.RefreshAnchor()
	WatchWeek()
	Util.After(WARM_DELAY, "stats-warm-start", StartWarm)
	Util.After(COMPACT_DELAY, "compact", CompactStep)
end)
ns.Hook("Debug", function()
	local guild = Stats.Guild("all", "all")
	ns.Print(("stats: %d journal(s), %d kills, %d distinct enemy deaths, %d deaths, week %d since anchor %s"):format(
		guild.authors, guild.kills, guild.distinct, guild.deaths, Stats.CurrentWeek(), Util.Stamp(Stats.Anchor())))
	local named, byDefault, alts = 0, 0, 0
	for _, main in pairs(Stats.Mains()) do
		if main.named then
			named = named + 1
		elseif main.alts then
			alts = alts + 1
		else
			byDefault = byDefault + 1
		end
	end
	ns.Print(("mains: %d named, %d by default, %d players with every character at the rank of alts"):format(named, byDefault, alts))
end)
