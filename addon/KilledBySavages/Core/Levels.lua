local _, ns = ...

--------------------------------------------------------------------------------
-- Enemies' levels read in passing (1.0.14)
--
-- A member meets again an enemy the guild knows: one it killed, one that
-- killed a member, one with a price on its head. When the game shows a level
-- above the highest the guild ever noted, or one where it had none, this
-- member's own board shows it at once (Unwritten, read by Stats), and its
-- journal says it soon after, a few enemies to a line (Records, type L): the
-- others get it the way they get a kill, those offline when they come back.
--
-- A level never goes down, so one read too high would stay for good. It is
-- read in the open world only, where the game raises nobody's, and the way
-- the target frame shows it (Identity.LevelOf): one the game hides is none.
--
-- Few words: one line every WRITE_GAP at most, after a wait drawn at random
-- by each member, and every level looked for once more just before. Of ten
-- members who meet the same enemy one says it, the others have it by then. A
-- line waits for a quiet moment: no kill and no death is ever behind it.
-- What waits is kept in the saved data, guild by guild.
--
-- Nameplates come by the dozen in a fight: the level one shows is only set
-- down then, and looked for in the journals a moment later, a few enemies at
-- a time, once for each level an enemy shows in a session. A journal whose
-- scores are to be made again is never read in one go for that: all this
-- waits until they are (Stats.Made).
--------------------------------------------------------------------------------

local Util = ns.Util
local Get = Util.Get
local Identity = ns.Identity
local Records = ns.Records
local Stats = ns.Stats

local Levels = {}
ns.Levels = Levels

Levels.WRITE_GAP = 300            -- seconds between two lines, at least
Levels.WRITE_SOONEST = 20         -- a level that is news waits from this long
Levels.WRITE_LATEST = 80          -- to this long before it is written, at random
Levels.SETTLE = 120               -- and none is this soon after login: the guild's pages come first
Levels.RETRY = 15                 -- the next try, when the moment does not do
Levels.MET_CAP = 1000             -- enemies met whose level a session holds; full, it starts again
Levels.WAITING_CAP = 200          -- levels waiting to be written, for one guild
local KEEP = 30 * 86400           -- what waits for a guild not played since goes after this
local STEP, STEP_GAP = 10, 0.1    -- enemies looked for at a time, and the seconds between two times
local LOOK_DELAY = 0.3            -- from an enemy met to the first look
local MADE_DELAY = 1              -- from one look to the next while scores of the journals are missing
local WALK_DELAY = 20             -- from a change of the journals to a look at all those met
local NONE = {}

local met, metCount = {}, 0       -- tail -> the highest level it showed this session, in the open world
local due = {}                    -- tail -> true: to be looked for in the journals
local ready = false               -- the journals' aggregates are made (StatsWarmed)
local readyAt = 0
local looking, walking, armed = false, false, false

--------------------------------------------------------------------------------
-- What waits to be written
--------------------------------------------------------------------------------

-- The guild whose journals are read: its name, "" out of any, nil while the
-- client has not told which one.
local function Key()
	if Identity.InGuild() then return Identity.me.guild end
	if Get(IsInGuild) == true then return nil end
	return ""
end

-- { at = when a level last came in, wrote = when a line was last written,
-- waiting = { [tail] = level } }, of the guild played now.
local function Store(make)
	local all = ns.db and ns.db.levels
	local key = all and Key()
	if not key then return nil end
	local store = all[key]
	if type(store) ~= "table" or type(store.waiting) ~= "table" then
		if not make then return nil end
		store = { at = Util.Now(), wrote = 0, waiting = {} }
		all[key] = store
	end
	return store
end

-- The levels this account read and has not written yet, by tail.
function Levels.Unwritten()
	local store = Store()
	return store and store.waiting or NONE
end

--------------------------------------------------------------------------------
-- Writing them
--------------------------------------------------------------------------------

-- Whether a line can go now: nothing of a fight is being written or about to
-- be, and nothing live waits to be sent.
local function Quiet()
	local me = Identity.me
	local author = me.guid and ns.db.authors[me.guid]
	-- A journal begins with something that happened: the time of its first
	-- line says when its character started recording, which picks a player's
	-- main by default (Stats.Mains). Another character of the account may
	-- write them before this one has anything to say.
	if not author or (author.head or 0) == 0 then return false end
	if Records.Holding() or Util.Bucket() ~= "world" then return false end
	if Get(InCombatLockdown) == true or Get(UnitIsDead, "player") == true or Get(UnitIsGhost, "player") == true then return false end
	for _, pending in ipairs(ns.db.pending) do
		if pending.guid == nil or pending.guid == me.guid then return false end
	end
	return ns.Sync.Quiet()
end

-- The line to write: as many of them as one live message takes, whichever
-- come first in an order drawn at random. Two members who write at the same
-- moment seldom say the same ones.
local function Line(waiting, list)
	for index = #list, 2, -1 do
		local other = math.random(index)
		list[index], list[other] = list[other], list[index]
	end
	local me = Identity.me
	local head = ns.db.authors[me.guid].head
	local last = Records.Get(me.guid, head)
	local record = {
		type = "L", seq = head + 1, t = Util.Now(), tail = me.tail, levels = {},
		lifeHK = last and Records.LifeAfter(last) or ns.Db.Character(me.guid).lifeHK or 0,
	}
	local count = 0
	for _, tail in ipairs(list) do
		record.levels[tail] = waiting[tail]
		if count >= Records.MAX_LEVELS or not ns.Sync.FitsLive(record.seq, Records.Encode(record)) then
			record.levels[tail] = nil
			break
		end
		count = count + 1
	end
	return count > 0 and record or nil, count
end

local Arm

local function Write()
	local store = Store()
	if not store or next(store.waiting) == nil then return end
	if not Quiet() or not Stats.Made() then return Arm(Levels.RETRY) end
	-- Looked for once more: another member may have said it meanwhile, and
	-- an enemy whose journals left with their members is nobody's any more.
	local list = {}
	for tail, level in pairs(store.waiting) do
		local noted, known = Stats.NotedLevel(tail)
		if known and (noted or 0) < level then
			list[#list + 1] = tail
		else
			store.waiting[tail] = nil
			ns.Count("levels.saidByOthers")
		end
	end
	if #list == 0 then return end
	local record, count = Line(store.waiting, list)
	if not record or not Records.AppendOwn(record) then return Arm(Levels.RETRY) end
	for tail in pairs(record.levels) do store.waiting[tail] = nil end
	store.wrote = Util.Now()
	ns.Count("levels.lines")
	ns.Count("levels.written", count)
	Arm()
end

-- The next line, if anything waits: at its time, or after `delay`.
function Arm(delay)
	if armed or not ready then return end
	local store = Store()
	if not store or next(store.waiting) == nil then return end
	armed = true
	if not delay then
		local now = Util.Now()
		local wrote = math.min(tonumber(store.wrote) or 0, now)
		delay = math.max(0, wrote + Levels.WRITE_GAP - now, readyAt + Levels.SETTLE - now)
			+ Levels.WRITE_SOONEST + math.random() * (Levels.WRITE_LATEST - Levels.WRITE_SOONEST)
	end
	Util.After(delay, "levels-write", function()
		armed = false
		Write()
	end)
end

--------------------------------------------------------------------------------
-- Looking for the enemies met in the journals
--------------------------------------------------------------------------------

-- Whether the level this enemy showed is news for the guild: it waits then.
local function IsNews(tail)
	local level = met[tail]
	local store = level and Store(true)
	if not store then return false end
	local noted, known = Stats.NotedLevel(tail)
	local waiting = store.waiting
	if not known or (noted or 0) >= level then
		waiting[tail] = nil
		return false
	end
	if (waiting[tail] or 0) >= level then return false end
	if waiting[tail] == nil then
		local count = 0
		for _ in pairs(waiting) do count = count + 1 end
		if count >= Levels.WAITING_CAP then
			-- No room: as if not met, it is looked for again the next time it shows.
			met[tail], metCount = nil, metCount - 1
			ns.Count("levels.full")
			return false
		end
	end
	waiting[tail] = level
	store.at = Util.Now()
	ns.Count(noted and "levels.higher" or "levels.first")
	return true
end

local function LookIn(delay)
	if looking or not ready or next(due) == nil then return end
	looking = true
	Util.After(delay, "levels-look", function()
		looking = false
		if not Stats.Made() then return LookIn(MADE_DELAY) end
		local news = false
		for _ = 1, STEP do
			local tail = next(due)
			if tail == nil then break end
			due[tail] = nil
			if IsNews(tail) then news = true end
		end
		if news then
			ns.Fire("LevelsChanged")
			Arm()
		end
		LookIn(STEP_GAP)
	end)
end

-- The journals or the guild changed: an enemy met earlier may be known by
-- now, and the guild whose levels wait since another session may only have
-- been told now. Once for all that changes within WALK_DELAY.
local function WalkSoon()
	if walking or not ready then return end
	walking = true
	Util.After(WALK_DELAY, "levels-walk", function()
		walking = false
		for tail in pairs(met) do due[tail] = true end
		LookIn(0)
		Arm()
	end)
end

-- An enemy player on screen in the open world, with the level it shows
-- (Identity.Remember).
local function OnSeen(tail, level)
	if type(tail) ~= "string" or type(level) ~= "number" or level < 1 or level > Records.MAX_LEVEL then return end
	local before = met[tail]
	if before and before >= level then return end
	if not before then
		if metCount >= Levels.MET_CAP then met, metCount = {}, 0 end
		metCount = metCount + 1
	end
	met[tail] = level
	due[tail] = true
	LookIn(LOOK_DELAY)
end

local function Again(tail)
	if tail and met[tail] then due[tail] = true end
end

-- One more line in a journal of the guild: the enemies it names, if met.
local function OnRecord(record)
	if type(record) ~= "table" then return end
	if record.type == "L" then
		for tail in pairs(record.levels) do Again(tail) end
	else
		Again(record.vtail)
		Again(record.ktail)
		Again(record.otail)
		Again(record.ttail)
	end
	LookIn(LOOK_DELAY)
end

--------------------------------------------------------------------------------
-- Wiring
--------------------------------------------------------------------------------

ns.Hook("EnemySeen", OnSeen)
ns.Hook("RecordAdded", function(_, _, _, record) OnRecord(record) end)
ns.Hook("RecordStored", function(_, _, record) OnRecord(record) end)
ns.Hook("JournalChanged", WalkSoon)
ns.Hook("ScopeChanged", WalkSoon)
ns.Hook("GuildChanged", WalkSoon)

-- The enemies met while the journals were being read after login wait for
-- this: before it, a journal asked for would be read in one go.
ns.Hook("StatsWarmed", function()
	ready, readyAt = true, Util.Now()
	for tail in pairs(met) do due[tail] = true end
	LookIn(0)
	Arm()
end)

ns.Hook("Login", function()
	local all, now = ns.db.levels, Util.Now()
	for key, store in pairs(all) do
		if type(store) ~= "table" or type(store.waiting) ~= "table" or type(store.at) ~= "number" or now - store.at > KEEP then
			all[key] = nil
		else
			for tail, level in pairs(store.waiting) do
				if type(tail) ~= "string" or type(level) ~= "number" then store.waiting[tail] = nil end
			end
		end
	end
end)

ns.Hook("Debug", function()
	local store = Store()
	local waiting = 0
	for _ in pairs(Levels.Unwritten()) do waiting = waiting + 1 end
	local wrote = store and tonumber(store.wrote) or 0
	ns.Print(("levels: %d enemies met this session, %d levels waiting to be written, last line %s"):format(metCount, waiting,
		wrote > 0 and Util.Stamp(wrote) or "never"))
end)
