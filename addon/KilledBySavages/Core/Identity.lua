local _, ns = ...

--------------------------------------------------------------------------------
-- Who we are, who the guild is
--
-- A character is its GUID. A player is the salted hash of their BattleTag,
-- which every character of the account reads the same; the tag itself is
-- never kept. The guild roster maps "First Last" names to GUIDs and ranks.
--------------------------------------------------------------------------------

local Util = ns.Util
local Get, Safe, SECRET, Fn = Util.Get, Util.Safe, Util.SECRET, Util.Fn

local Identity = {}
ns.Identity = Identity

local me = {}
Identity.me = me

-- at: when the roster was last read; listAt: when the list it was read from
-- came from the server.
local roster = { byCanon = {}, byTail = {}, count = 0, at = 0, listAt = 0 }
Identity.roster = roster
local listCame = 0                -- when the server's last list came

local ROSTER_MIN_GAP = 10
-- Index of "speak in officer chat" in the rank permission table of the retail
-- guild control UI. Checked against C_GuildInfo.IsGuildOfficer at login; when
-- they disagree the addon falls back to the two top ranks.
local OFFICER_SPEAK_FLAG = 4
local officerFlagTrusted = true

local RACE_FACTION = {
	Human = "Alliance", Dwarf = "Alliance", NightElf = "Alliance", Gnome = "Alliance",
	Draenei = "Alliance", Worgen = "Alliance",
	Orc = "Horde", Scourge = "Horde", Tauren = "Horde", Troll = "Horde",
	BloodElf = "Horde", Goblin = "Horde",
}
Identity.RACE_FACTION = RACE_FACTION

-- A player's sex as the client numbers it, in UnitSex and the fifth value
-- of GetPlayerInfoByGUID: 2 male, 3 female. Anything else, the 1 of a sex
-- not known included, is none.
local SEXES = { [2] = true, [3] = true }
function Identity.Sex(value)
	if type(value) ~= "number" then return nil end
	return SEXES[value] and value or nil
end

-- A guild name the client gave, plain; nil for none, a secret or nothing.
local function GuildName(value)
	if type(value) ~= "string" or value == "" or value == SECRET then return nil end
	return value
end

local function PlainGuid(unit)
	if not Fn(UnitGUID) then return nil end
	local ok, guid = pcall(UnitGUID, unit)
	if not ok or Util.IsSecret(guid) or type(guid) ~= "string" then return nil end
	return guid
end
Identity.PlainGuid = PlainGuid

-- The realm names a name may end with, kept between calls: Canon runs once
-- per roster member and several times per addon message.
local realms = {}

function Identity.Canon(name)
	return Util.Canon(name, realms)
end

-- Whether the BattleTag is readable, and its salted hash. Only the hash is
-- ever kept or sent.
local function BattleTagHash()
	if not Fn(BNGetInfo) then return "missing", nil end
	local ok, _, tag = pcall(BNGetInfo)
	if not ok then return "error", nil end
	if Util.IsSecret(tag) then return "secret", nil end
	if type(tag) ~= "string" or tag == "" then return "nil", nil end
	return "ok", Util.Hash("KBS:" .. tag)
end

function Identity.Refresh()
	me.guid = PlainGuid("player")
	me.tail = Util.Tail(me.guid)
	-- On Forever UnitName returns the first name and the surname, not a realm.
	local first, surname = Get(UnitName, "player")
	local hasSurname = type(surname) == "string" and surname ~= "" and surname ~= SECRET
	local full = Get(GetUnitName, "player", true)
	if type(full) ~= "string" or full == "" or full == SECRET then
		full = hasSurname and (tostring(first) .. " " .. surname) or tostring(first)
	end
	me.name = full
	me.first = Safe(first)
	me.surname = hasSurname and surname or nil
	me.realm = Get(GetNormalizedRealmName) or Get(GetRealmName)
	me.realmName = Get(GetRealmName)
	for index = #realms, 1, -1 do realms[index] = nil end
	for _, realm in ipairs({ me.realm or false, me.realmName or false }) do
		if type(realm) == "string" and realm ~= SECRET then realms[#realms + 1] = realm end
	end
	me.key = Util.Clean(tostring(me.name) .. "-" .. tostring(me.realm))
	local _, classFile = Get(UnitClass, "player")
	me.class = classFile
	local _, raceFile = Get(UnitRace, "player")
	me.race = raceFile
	me.sex = Identity.Sex(Get(UnitSex, "player"))
	me.faction = Get(UnitFactionGroup, "player")
	if me.faction == "Alliance" then
		me.enemyFaction = "Horde"
	elseif me.faction == "Horde" then
		me.enemyFaction = "Alliance"
	else
		me.enemyFaction = nil
	end
	-- A level never goes down: one gained a moment ago (PLAYER_LEVEL_UP says
	-- it) stays while the client still gives the one before.
	local level = Get(UnitLevel, "player")
	if type(me.level) ~= "number" or (type(level) == "number" and level > me.level) then me.level = level end
	me.guild, me.rankName, me.rankIndex = Get(GetGuildInfo, "player")
	if me.guild == SECRET then me.guild = nil end
	me.bnet, me.bnetHash = BattleTagHash()
	me.playerKey = me.bnetHash or (ns.db and ("acc:" .. ns.db.accountId)) or nil
	return me
end

function Identity.IsMe(name, guid)
	if guid ~= nil and guid ~= SECRET and me.guid ~= nil and guid == me.guid then return true end
	local canon = Identity.Canon(name)
	return canon ~= nil and canon == Identity.Canon(me.name)
end

function Identity.InGuild()
	return Get(IsInGuild) == true and type(me.guild) == "string" and me.guild ~= ""
end

--------------------------------------------------------------------------------
-- Roster
--------------------------------------------------------------------------------

function Identity.RequestRoster()
	if C_GuildInfo and Fn(C_GuildInfo.GuildRoster) then
		pcall(C_GuildInfo.GuildRoster)
	elseif Fn(GuildRoster) then
		pcall(GuildRoster)
	end
end

-- What a roster read changed: whether anything but who is online (a
-- member in or out, a name, a GUID, a rank, a level, a class, a public
-- note), and whether who is online did.
local function RosterChanges(old, new)
	local changed, online = false, false
	for canon, entry in pairs(new) do
		local was = old[canon]
		if not was or was.guid ~= entry.guid or was.name ~= entry.name or was.rankIndex ~= entry.rankIndex
			or was.rankName ~= entry.rankName or was.level ~= entry.level or was.class ~= entry.class
			or was.note ~= entry.note then
			changed = true
		elseif was.online ~= entry.online then
			online = true
		end
	end
	for canon in pairs(old) do
		if not new[canon] then changed = true end
	end
	return changed, online
end

-- The event says whether the list is out of date and may be asked for again
-- (outdated true) or has just come from the server (false), as the game's
-- own guild window reads it: a level read in a list was true when it came.
-- GUILD_ROSTER_UPDATE fires often; the roster is rebuilt at most every few
-- seconds. An update that comes too soon is not lost: the roster is read
-- once more when the gap is over, or a member who just joined or logged in
-- would stay unknown until the client fires the event again.
-- GetGuildRosterInfo gives the GUID as its 17th return on Forever.
-- Each read fires RosterRead (what works on a beat: the sync, the guild
-- log); RosterUpdated only when something but who is online changed (the
-- bounties, the stats, the board, the podium, the news, the ranks, the
-- journals in scope), RosterOnline when who is online alone did (the sync's
-- footer, who has an outdated addon).
function Identity.UpdateRoster(force, outdated)
	local now = Util.Now()
	if outdated == false then listCame = now end
	if not force and now - roster.at < ROSTER_MIN_GAP then
		if not roster.pending then
			roster.pending = true
			Util.After(ROSTER_MIN_GAP - (now - roster.at) + 0.5, "roster", function()
				roster.pending = false
				Identity.UpdateRoster(true)
			end)
		end
		return false
	end
	local count = Get(GetNumGuildMembers)
	if type(count) ~= "number" or count <= 0 then
		if not Identity.InGuild() and (roster.count or 0) > 0 then
			-- The guild was left: whoever shows its members is told.
			roster.byCanon, roster.byTail, roster.count = {}, {}, 0
			if ns.Fire then ns.Fire("RosterUpdated") end
		end
		return false
	end
	roster.at, roster.listAt = now, listCame
	local byCanon, byTail = {}, {}
	for index = 1, count do
		local values = Util.Call(GetGuildRosterInfo, index)
		local name = values[1]
		local canon = Identity.Canon(name)
		if canon then
			local guid = values[17]
			local note = values[7]
			local entry = {
				name = name, canon = canon, rankName = values[2], rankIndex = values[3],
				level = values[4], class = values[11], online = values[9] == true,
				guid = type(guid) == "string" and guid or nil,
				-- The public note, when the client gives one to read.
				note = type(note) == "string" and note ~= "" and note ~= SECRET and note or nil,
			}
			entry.tail = Util.Tail(entry.guid)
			byCanon[canon] = entry
			if entry.tail then byTail[entry.tail] = entry end
		end
	end
	local changed, online = RosterChanges(roster.byCanon, byCanon)
	if count ~= roster.count then changed = true end
	roster.byCanon, roster.byTail, roster.count = byCanon, byTail, count
	-- A promotion changes the roster and our own rank together.
	local guild, rankName, rankIndex = Get(GetGuildInfo, "player")
	if guild ~= nil and guild ~= SECRET then
		if me.rankName ~= rankName or me.rankIndex ~= rankIndex then changed = true end
		me.rankName, me.rankIndex = rankName, rankIndex
	end
	if ns.Fire then
		ns.Fire("RosterRead")
		if changed then
			ns.Fire("RosterUpdated")
		elseif online then
			ns.Fire("RosterOnline")
		end
	end
	return true
end

-- A member's public note when it says the member is an alt: it starts
-- with "reroll", whatever the case, after any spaces ("Reroll de X",
-- "reroll X"). nil for any other note, and for none. The word later in the
-- note does not count: "main, no reroll" says nothing of the kind.
function Identity.RerollNote(member)
	local note = type(member) == "table" and member.note or nil
	if type(note) ~= "string" or not note:find("^%s*[Rr][Ee][Rr][Oo][Ll][Ll]") then return nil end
	return (note:gsub("^%s+", ""):gsub("%s+$", ""))
end

-- Whether the roster has been read at least once, with members in it.
function Identity.RosterKnown()
	return (roster.count or 0) > 0 and next(roster.byCanon) ~= nil
end

function Identity.Member(name)
	local canon = Identity.Canon(name)
	return canon and roster.byCanon[canon] or nil
end

function Identity.MemberByTail(tail)
	return tail and roster.byTail[tail] or nil
end

-- The guild's ranks, the first one first: { index, name }, the index
-- counted from 0 as the roster counts. From the client's own list, else
-- from the ranks the roster's members hold.
function Identity.Ranks()
	local list = {}
	local count = Get(GuildControlGetNumRanks)
	if type(count) == "number" and count > 0 and Fn(GuildControlGetRankName) then
		for order = 1, math.min(count, 20) do
			local name = Get(GuildControlGetRankName, order)
			if type(name) == "string" and name ~= "" and name ~= SECRET then
				list[#list + 1] = { index = order - 1, name = name }
			end
		end
		if #list > 0 then return list end
	end
	local seen = {}
	for _, member in pairs(roster.byCanon) do
		local index, name = member.rankIndex, member.rankName
		if type(index) == "number" and type(name) == "string" and name ~= SECRET and not seen[index] then
			seen[index] = true
			list[#list + 1] = { index = index, name = name }
		end
	end
	table.sort(list, function(a, b) return a.index < b.index end)
	return list
end

-- The rank of the character played now, 0 for the guild's first. The
-- roster and the client each say it: when they differ, a promotion or a
-- demotion is on its way, and the lower rank is the one believed.
function Identity.MyRankIndex()
	local member = me.tail and roster.byTail[me.tail]
	local listed = member and type(member.rankIndex) == "number" and member.rankIndex or nil
	local own = type(me.rankIndex) == "number" and me.rankIndex or nil
	if listed and own then return math.max(listed, own) end
	return listed or own
end

-- The permission table of a guild rank, 0-based index like the roster gives.
function Identity.RankFlags(rankIndex)
	if type(rankIndex) ~= "number" then return nil end
	local fn = C_GuildInfo and Fn(C_GuildInfo.GuildControlGetRankFlags) or Fn(GuildControlGetRankFlags)
	if not fn then return nil end
	local ok, flags = pcall(fn, rankIndex + 1)
	if not ok or type(flags) ~= "table" or Util.IsSecretTable(flags) then return nil end
	return flags
end

-- Officers are the ranks allowed to speak in officer chat, whatever their
-- names, so the addon works for any guild without settings.
function Identity.IsOfficerRank(rankIndex)
	if type(rankIndex) ~= "number" then return false end
	if officerFlagTrusted then
		local flags = Identity.RankFlags(rankIndex)
		if flags then
			local flag = Safe(flags[OFFICER_SPEAK_FLAG])
			if type(flag) == "boolean" then return flag end
		end
	end
	return rankIndex <= 1
end

function Identity.IsOfficer()
	if C_GuildInfo and Fn(C_GuildInfo.IsGuildOfficer) then
		local value = Get(C_GuildInfo.IsGuildOfficer)
		if type(value) == "boolean" then return value end
	end
	return Identity.IsOfficerRank(me.rankIndex)
end

-- Compares the flag reading with the client's own answer for our rank, once
-- per login, and records what the rank table looks like for the developer.
function Identity.CheckOfficerFlag()
	if not ns.db or type(me.rankIndex) ~= "number" then return end
	local flags = Identity.RankFlags(me.rankIndex)
	local answer = C_GuildInfo and Fn(C_GuildInfo.IsGuildOfficer) and Get(C_GuildInfo.IsGuildOfficer) or nil
	local trueFlags = {}
	if flags then
		for index = 1, 32 do
			if Safe(flags[index]) == true then trueFlags[#trueFlags + 1] = index end
		end
	end
	local byFlag = flags and Safe(flags[OFFICER_SPEAK_FLAG]) or nil
	ns.db.debug.officerFlag = {
		at = Util.Now(), rankIndex = me.rankIndex, rankName = me.rankName,
		isOfficer = answer, byFlag = byFlag, trueFlags = table.concat(trueFlags, " "),
	}
	if type(answer) == "boolean" and type(byFlag) == "boolean" and answer ~= byFlag then
		officerFlagTrusted = false
		ns.Count("officerFlagMismatch")
	end
end

--------------------------------------------------------------------------------
-- Other players
--------------------------------------------------------------------------------

-- How the game itself rates a unit against the character played, the way
-- it colours a level on the target frame: T trivial (grey), E easy (green),
-- F fair (yellow), D difficult (orange), I impossible (red), and S when the
-- level is hidden, too high to be told (the skull). nil when the client
-- does not say: the addon rates nothing by itself.
local CON_LETTER = { Trivial = "T", Easy = "E", Fair = "F", Difficult = "D", Impossible = "I" }
Identity.CONS = { T = true, E = true, F = true, D = true, I = true, S = true }

function Identity.Con(token, level)
	if type(level) == "number" and level < 0 then return "S" end
	local rate = type(C_PlayerInfo) == "table" and Fn(C_PlayerInfo.GetContentDifficultyCreatureForPlayer)
	local names = type(Enum) == "table" and Enum.RelativeContentDifficulty
	if not rate or type(names) ~= "table" then return nil end
	local value = Get(rate, token)
	if type(value) ~= "number" then return nil end
	for name, letter in pairs(CON_LETTER) do
		if names[name] == value then return letter end
	end
	return nil
end

-- A unit's level as the target frame shows it. Forever's TargetFrame reads
-- UnitEffectiveLevel and shows the skull when it is below 1; UnitLevel
-- still gives the true level of a player far above the character (seen in
-- game 2026-11-15: 42 and 47 in the feed of a level 32 member, skulls on
-- screen), so it is never the one read. -1 for a level the game hides.
local function LevelOf(unit)
	local level = Fn(UnitEffectiveLevel) and Get(UnitEffectiveLevel, unit)
	if type(level) ~= "number" then level = Get(UnitLevel, unit) end
	-- 0 is a unit the client knows nothing of yet: no level, not a hidden one.
	if type(level) ~= "number" or level == 0 then return nil end
	if level < 0 then return -1 end
	return level
end
Identity.LevelOf = LevelOf

-- The level of an enemy player as last seen, and how the game rated it:
-- read on its target, mouseover, focus or nameplate as they show. When the
-- recap of a death is read the killer is often no unit any more (a rogue
-- back in stealth, a nameplate gone), and only this says its level.
local SEEN_FOR = 300             -- seconds a level seen stays good to use
local SEEN_CAP = 200             -- players kept
local SEEN_AGAIN = 2             -- seconds before a player seen is read again
local seen = {}                  -- guid -> { level, con, at, guild, sex, battle }
local seenCount = 0

-- The guild of an enemy player, kept from one session to the next: the
-- client says it only while the player is a unit (a target, a nameplate,
-- the mouse over it), and a kill or a death is often written once it no
-- longer is, or days after it was last seen. Kept by GUID tail in
-- db.enemyGuilds, { g = guild, t = server time last seen in it }, a week
-- after that, for GUILD_BOOK_CAP players at most. Only a guild seen is
-- kept: the client gives none either for a player out of any guild or
-- for one whose guild it has not heard yet.
local GUILD_BOOK_FOR = 7 * 86400
local GUILD_BOOK_CAP = 3000
local GUILD_BOOK_TRIM = 2700     -- what a full book is cut down to, the latest seen kept
local bookCount                  -- entries, counted at the first write of the session
Identity.GUILD_BOOK_FOR, Identity.GUILD_BOOK_CAP = GUILD_BOOK_FOR, GUILD_BOOK_CAP

local function GuildBook()
	local db = ns.db
	if type(db) ~= "table" then return nil end
	if type(db.enemyGuilds) ~= "table" then db.enemyGuilds = {} end
	return db.enemyGuilds
end

-- Drops what is too old or malformed, then the oldest beyond keep entries.
-- Returns how many are left.
local function PruneBook(book, now, keep)
	local tails, count = {}, 0
	for tail, entry in pairs(book) do
		if type(entry) ~= "table" or GuildName(entry.g) == nil or type(entry.t) ~= "number"
			or now - entry.t > GUILD_BOOK_FOR then
			book[tail] = nil
		else
			count = count + 1
			tails[count] = tail
		end
	end
	if count > keep then
		table.sort(tails, function(a, b) return book[a].t > book[b].t end)
		for index = keep + 1, count do book[tails[index]] = nil end
		count = keep
	end
	return count
end

function Identity.BookGuild(tail, guild)
	guild = GuildName(guild)
	local book = GuildBook()
	if not (book and guild and type(tail) == "string") then return end
	local now = Util.Now()
	if bookCount == nil then bookCount = PruneBook(book, now, GUILD_BOOK_CAP) end
	local entry = book[tail]
	if entry then
		entry.g, entry.t = guild, now
		return
	end
	if bookCount >= GUILD_BOOK_CAP then bookCount = PruneBook(book, now, GUILD_BOOK_TRIM) end
	book[tail] = { g = guild, t = now }
	bookCount = bookCount + 1
end

-- The guild a player was last seen in, within the week, and when; nil otherwise.
function Identity.BookedGuild(tail)
	local book = GuildBook()
	local entry = book and type(tail) == "string" and book[tail]
	if type(entry) ~= "table" or type(entry.t) ~= "number" or Util.Now() - entry.t > GUILD_BOOK_FOR then return nil end
	local guild = GuildName(entry.g)
	if not guild then return nil end
	return guild, entry.t
end

local function Remember(unit)
	if type(unit) ~= "string" or Get(UnitIsPlayer, unit) ~= true then return end
	local guid = PlainGuid(unit)
	if not guid then return end
	-- Seen a moment ago: nothing more to ask the client. Nameplates come
	-- and go by the dozen in a fight.
	local known = seen[guid]
	if known and Util.Clock() - known.at < SEEN_AGAIN then return end
	if me.enemyFaction == nil or Get(UnitFactionGroup, unit) ~= me.enemyFaction then return end
	local level = LevelOf(unit)
	if level == nil then return end
	if not seen[guid] then
		if seenCount >= SEEN_CAP then
			local now = Util.Clock()
			for key, entry in pairs(seen) do
				if now - entry.at > SEEN_FOR then
					seen[key] = nil
					seenCount = seenCount - 1
				end
			end
			if seenCount >= SEEN_CAP then
				seen, seenCount = {}, 0
			end
		end
		seenCount = seenCount + 1
	end
	-- Its guild, as soon as the client has heard it, and its sex; what an
	-- earlier look found stays when this one finds nothing.
	local guild = GuildName(Get(GetGuildInfo, unit))
	if guild then Identity.BookGuild(Util.Tail(guid), guild) end
	-- The game may raise a player's level in a battleground: one read there
	-- (battle) says nothing outside.
	local place = Util.Bucket()
	seen[guid] = { level = level, con = Identity.Con(unit, level), at = Util.Clock(), battle = place == "bg",
		guild = guild or (known and known.guild), sex = Identity.Sex(Get(UnitSex, unit)) or (known and known.sex) }
	-- One that shows in the open world may be news for the guild (Levels).
	if level > 0 and place == "world" then ns.Fire("EnemySeen", Util.Tail(guid), level) end
end

--------------------------------------------------------------------------------
-- Enemy pets and their owners
--
-- A death recap names a pet and gives its GUID, which says nothing of who
-- controls it. While the pet is a unit the client knows (a target, a
-- nameplate), two things can tell: a player unit shown at the same time
-- that the client says owns or controls it, or the second line of the
-- pet's tooltip ("Familier de %s"). What is learned is kept by the pet's
-- GUID for a while, so the recap, read seconds after the death, finds it
-- even when the pet is gone. Neither read is proven on Forever yet: the
-- counters and db.debug.petOwner say which one answers.
--------------------------------------------------------------------------------

local OWNER_FOR = 600            -- seconds an owner learned stays good to use
local OWNER_CAP = 200            -- pets kept
local OWNER_UNITS = { "target", "focus", "mouseover", "softenemy" }
for index = 1, 40 do OWNER_UNITS[#OWNER_UNITS + 1] = "nameplate" .. index end
-- The client's own lines under a pet's name, "%s" being the owner.
local OWNER_TITLES = { "UNITNAME_TITLE_PET", "UNITNAME_TITLE_MINION", "UNITNAME_TITLE_GUARDIAN",
	"UNITNAME_TITLE_CREATION", "UNITNAME_TITLE_CHARM" }
local owners = {}                -- pet guid -> { guid, name, how, at }
local ownersCount = 0
local ownerAsked = {}            -- pet guid -> clock of the last look that found nothing

local function IsEnemyPet(unit)
	if Get(UnitIsPlayer, unit) ~= false then return false end
	if Get(UnitIsOtherPlayersPet, unit) ~= true then return false end
	return me.enemyFaction ~= nil and Get(UnitFactionGroup, unit) == me.enemyFaction
end

-- A player unit shown now that owns or controls the pet unit, by its GUID.
local function OwnerByUnit(pet)
	local secret = false
	for _, unit in ipairs(OWNER_UNITS) do
		if Get(UnitIsPlayer, unit) == true then
			local owns = Get(UnitIsOwnerOrControllerOfUnit, unit, pet)
			if owns == SECRET then
				secret = true
			elseif owns == true then
				local guid = PlainGuid(unit)
				if guid then
					Remember(unit)
					return guid
				end
			end
		end
	end
	if secret then ns.Count("identity.petOwner.unitSecret") end
	return nil
end

-- The owner's name from the pet's tooltip, the client's own words.
local function OwnerByTooltip(pet)
	local tooltips = C_TooltipInfo
	if type(tooltips) ~= "table" or not Fn(tooltips.GetUnit) then return nil end
	-- Called as is: Get would make the table a type name.
	local ok, data = pcall(tooltips.GetUnit, pet)
	if not ok then return nil end
	if Util.IsSecret(data) or (type(data) == "table" and Util.IsSecretTable(data)) then
		ns.Count("identity.petOwner.tooltipSecret")
		return nil
	end
	if type(data) ~= "table" or type(data.lines) ~= "table" then return nil end
	for index = 2, math.min(#data.lines, 4) do
		local line = data.lines[index]
		local text = type(line) == "table" and Safe(line.leftText)
		if type(text) == "string" and text ~= SECRET then
			for _, key in ipairs(OWNER_TITLES) do
				local format = _G[key]
				local before, after
				if type(format) == "string" then before, after = format:match("^(.-)%%s(.*)$") end
				if before and #text > #before + #after and text:sub(1, #before) == before
					and (after == "" or text:sub(-#after) == after) then
					local name = text:sub(#before + 1, #text - #after)
					if name:find("%S") then return name end
				end
			end
		end
	end
	return nil
end

local function Keep(petGuid, entry)
	if not owners[petGuid] then
		if ownersCount >= OWNER_CAP then
			local now = Util.Clock()
			for key, known in pairs(owners) do
				if now - known.at > OWNER_FOR then
					owners[key] = nil
					ownersCount = ownersCount - 1
				end
			end
			if ownersCount >= OWNER_CAP then owners, ownersCount = {}, 0 end
		end
		ownersCount = ownersCount + 1
	end
	owners[petGuid] = entry
end

-- Looks at an enemy pet unit for its owner, once the owner is not known
-- yet, and not again within a moment when nothing was found.
local function RememberPet(unit, petGuid)
	local known = owners[petGuid]
	if known and known.guid then
		known.at = Util.Clock()
		return known
	end
	local asked = ownerAsked[petGuid]
	if asked and Util.Clock() - asked < SEEN_AGAIN then return known end
	if not IsEnemyPet(unit) then return known end
	local guid = OwnerByUnit(unit)
	-- A line of the tooltip may be a table the client keeps secret: any
	-- error there is a tooltip that says nothing.
	local name
	if not guid then
		local read, said = pcall(OwnerByTooltip, unit)
		if read then name = said end
	end
	if not guid and not name then
		ownerAsked[petGuid] = Util.Clock()
		ns.Count("identity.petOwner.none")
		return known
	end
	ownerAsked[petGuid] = nil
	local entry = { guid = guid, name = name, how = guid and "unit" or "tooltip", at = Util.Clock() }
	ns.Count("identity.petOwner." .. entry.how)
	Keep(petGuid, entry)
	return entry
end

-- Called by Init on target, mouseover, focus and nameplate events.
function Identity.RememberUnit(unit)
	if type(unit) ~= "string" then return end
	if Get(UnitIsPlayer, unit) == true then return Remember(unit) end
	local guid = PlainGuid(unit)
	if guid and Util.GuidKind(guid) == "Pet" then RememberPet(unit, guid) end
end

-- The GUID of an enemy player read lately whose name is this one: a pet's
-- tooltip names its owner and nothing else, and names are unique on
-- Forever (1.0.10). nil when none of them bears it.
function Identity.GuidOfName(name)
	if type(name) ~= "string" or name == "" or name == SECRET then return nil end
	for guid in pairs(seen) do
		local _, _, _, _, _, seenName = Get(GetPlayerInfoByGUID, guid)
		if seenName == name then return guid end
	end
	return nil
end

-- What is known of the owner of an enemy pet, by the pet's GUID: { guid,
-- name, how } with guid when a unit told (its facts then come from
-- PlayerFacts), name alone when only the tooltip did. Looked at once more
-- now when the pet is still a unit. nil when nothing is known.
function Identity.PetOwner(petGuid)
	if type(petGuid) ~= "string" or petGuid == SECRET then return nil end
	local token = Get(UnitTokenFromGUID, petGuid)
	local known
	if type(token) == "string" and token ~= SECRET then
		ownerAsked[petGuid] = nil
		known = RememberPet(token, petGuid)
	else
		known = owners[petGuid]
	end
	if not known or Util.Clock() - known.at > OWNER_FOR then return nil end
	return known
end

-- What the client tells about a player GUID we are allowed to read.
function Identity.PlayerFacts(guid)
	local facts = { kind = Util.GuidKind(guid) }
	if facts.kind ~= "Player" then return facts end
	facts.guid = guid
	facts.tail = Util.Tail(guid)
	local _, class, _, race, sex, name, realm = Get(GetPlayerInfoByGUID, guid)
	facts.class, facts.race, facts.name, facts.realm = class, race, name, realm
	facts.sex = Identity.Sex(sex)
	facts.factionGuess = type(race) == "string" and RACE_FACTION[race] or nil
	local token = Get(UnitTokenFromGUID, guid)
	if type(token) == "string" and token ~= SECRET then
		facts.token = token
		facts.level = LevelOf(token)
		facts.con = Identity.Con(token, facts.level)
		facts.faction = Get(UnitFactionGroup, token)
		facts.guild = GuildName(Get(GetGuildInfo, token))
		if facts.guild then facts.guildFrom = "unit" end
		facts.sex = facts.sex or Identity.Sex(Get(UnitSex, token))
	end
	-- No unit to read now: the level seen a moment ago, when there is one.
	local last = seen[guid]
	local recent = last and Util.Clock() - last.at <= SEEN_FOR
	if type(facts.level) ~= "number" or facts.level == 0 then
		if recent and (not last.battle or Util.Bucket() == "bg") then
			facts.level, facts.con, facts.levelSeen = last.level, last.con, true
		end
	end
	-- The guild of an enemy: seen a moment ago, else in the book of the
	-- week (kept there when seen on a unit, now included).
	if Identity.IsEnemy(facts) then
		if facts.guild then
			Identity.BookGuild(facts.tail, facts.guild)
		elseif recent and last.guild then
			facts.guild, facts.guildFrom = last.guild, "seen"
		else
			facts.guild = Identity.BookedGuild(facts.tail)
			if facts.guild then facts.guildFrom = "book" end
		end
	end
	if facts.sex == nil and recent then facts.sex = last.sex end
	return facts
end

-- The faction a GUID belongs to, from a unit token when one exists, else from
-- the race. nil when unknown.
function Identity.FactionOf(facts)
	if type(facts) ~= "table" then return nil end
	if type(facts.faction) == "string" and facts.faction ~= SECRET then return facts.faction end
	return facts.factionGuess
end

function Identity.IsEnemy(facts)
	local faction = Identity.FactionOf(facts)
	return faction ~= nil and me.enemyFaction ~= nil and faction == me.enemyFaction
end

--------------------------------------------------------------------------------
-- Role of a character
--
-- Tank, healer or damage: what the character's player says it plays, chosen
-- in the Me tab. Forever's talents are one free tree, with nothing in the
-- client that names a role for it, so the addon does not guess one.
--------------------------------------------------------------------------------

Identity.ROLES = { "T", "H", "D" }
local IS_ROLE = { T = true, H = true, D = true }

function Identity.IsRole(value)
	return IS_ROLE[value] == true
end

-- Whether a character is one of this game account's: its state is kept here.
function Identity.IsOwn(guid)
	return type(guid) == "string" and ns.db ~= nil and ns.db.characters[guid] ~= nil
end

-- The role of one of this account's characters, the one played now when
-- none is named; nil until one is chosen.
function Identity.Role(guid)
	guid = guid or me.guid
	if not (guid and ns.db) then return nil end
	local character = ns.db.characters[guid]
	local role = character and character.role
	return IS_ROLE[role] and role or nil
end

-- Takes effect at once; nil removes it. The role of the character played
-- now goes out with its profile. Another character of the account cannot
-- speak while it is offline: the one played says its role for it.
function Identity.SetRole(role, guid)
	guid = guid or me.guid
	if not (guid and ns.db) then return nil end
	role = IS_ROLE[role] and role or nil
	local character = guid == me.guid and ns.Db.Character(guid) or ns.db.characters[guid]
	if not character then return nil end
	if character.role == role then return role end
	character.role = role
	if ns.Fire then
		if guid == me.guid then
			ns.Fire("RoleChanged", role)
		else
			ns.Fire("CharacterRoleChanged", guid, role)
		end
	end
	return role
end

--------------------------------------------------------------------------------
-- Display name of a player
--------------------------------------------------------------------------------

function Identity.Alias()
	local alias = ns.db and ns.db.settings.alias
	if type(alias) == "string" and alias ~= "" then return alias end
	return nil
end

-- A display name as it is kept: trimmed, cleaned, at most 24 letters ("" for none).
function Identity.CleanAlias(text)
	if type(text) ~= "string" then return "" end
	text = text:gsub("^%s+", ""):gsub("%s+$", "")
	text = Util.Clean(text)
	if #text > 24 then text = (Util.Cut(text, 24)) end
	return text
end

-- Takes effect at once and goes out with the profile; the same name again does nothing.
function Identity.SetAlias(text)
	text = Identity.CleanAlias(text)
	local alias = text ~= "" and text or nil
	if alias == Identity.Alias() then return alias end
	ns.db.settings.alias = alias
	if ns.Fire then ns.Fire("AliasChanged", alias) end
	return alias
end

--------------------------------------------------------------------------------
-- Main character of a player
--
-- Which of its characters a player calls its main: chosen in the Me tab,
-- kept for the account, and said to the guild in the profile of whichever
-- of its characters is played. The others are then its alts.
--------------------------------------------------------------------------------

function Identity.Main()
	local guid = ns.db and ns.db.settings.main
	if type(guid) == "string" and Util.Tail(guid) then return guid end
	return nil
end

-- Takes effect at once and goes out with the profile; nil says none.
function Identity.SetMain(guid)
	if type(guid) ~= "string" or not Util.Tail(guid) then guid = nil end
	if guid == Identity.Main() then return guid end
	ns.db.settings.main = guid
	if ns.Fire then ns.Fire("MainChanged", guid) end
	return guid
end
