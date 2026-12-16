-- Headless test of the enemies' levels of 1.0.14: a member meets again an
-- enemy the guild knows, its own board shows the level at once, its journal
-- says it soon after (Core/Levels.lua), and every other member has it, those
-- on an older version unharmed; then every view that shows an enemy with its
-- class says that level, in both looks. And of the levels a kill or a death
-- keeps, the member's own and its enemy's: those of that moment, on its line
-- of the history for good. Run from the repo root with LuaJIT (Lua 5.1, like
-- the game), with another number for other random draws:
--
--   luajit tests/levels_harness.lua [number]
--
-- The older versions are the released ones, read from this repo's history
-- with git (Mock.Released): in a copy without it, set GIT_DIR to the repo's.
-- The fake client is tests/forever_mock.lua. The members, the enemies and
-- the bounties are fictional.

local Mock = dofile("tests/forever_mock.lua")

math.randomseed(tonumber(arg and arg[1]) or 5)

local check, section, advance, Until = Mock.check, Mock.section, Mock.advance, Mock.advanceUntil
local Guid = Mock.Guid
local GUILD, GOLD = "Savages", 10000

local function Tail(guid) return guid:match("^Player%-(.+)$") end

--------------------------------------------------------------------------------
-- The cast, and what happens to it
--------------------------------------------------------------------------------

local numbers = 2000
local function NextGuid()
	numbers = numbers + 1
	return Guid(numbers)
end

-- A member's client, not logged in. more: an older addon, a rank, a save.
local function Member(name, class, more)
	local spec = { name = name, guid = NextGuid(), class = class, race = "Human", guild = GUILD, lifetime = 300, rank = 3,
		battleTag = ("%s#%d"):format(name:match("^%S+"), 1000 + numbers), addon = Mock.ADDON }
	for key, value in pairs(more or {}) do spec[key] = value end
	local client = Mock.NewClient(spec)
	client.version = "1.0.14"
	return client
end

local function Enemy(name, class, race)
	local guid = NextGuid()
	Mock.AddPlayer(guid, { name = name, class = class, race = race or "Orc", faction = "Horde" })
	return { guid = guid, tail = Tail(guid), name = name, class = class, race = race or "Orc" }
end

-- As many enemies as asked, for what needs a crowd.
local CROWD = { { "Grakk", "Shenza", "Morgu", "Tazrin", "Vulka" }, { "Ashbraid", "Coldtusk", "Duskhide", "Fellhoof", "Gravewind", "Ironbarb" } }
local crowd = 0
local function Crowd(count)
	local list = {}
	for index = 1, count do
		local first, last = CROWD[1][crowd % 5 + 1], CROWD[2][math.floor(crowd / 5) % 6 + 1]
		crowd = crowd + 1
		list[index] = Enemy(("%s %s"):format(first, last), index % 2 == 0 and "WARRIOR" or "MAGE")
	end
	return list
end

-- The guild of a section: these members, the first its guild master.
-- Whoever was still playing has left the game.
local function Guildmates(...)
	for _, client in ipairs(Mock.clients) do
		if client.online then client.logout() end
	end
	local list = {}
	for index, client in ipairs({ ... }) do list[index] = { guid = client.guid, rank = index == 1 and 0 or 3 } end
	Mock.SetGuildRoster(list)
end

-- The level the game shows of an enemy from now on; nil: the skull.
local function Shows(enemy, level)
	local facts = Mock.players[enemy.guid]
	facts.level, facts.effective = level or 60, level or -1
end

-- A member meets an enemy: a nameplate unless told otherwise.
local MEET = {
	plate = function(client, guid)
		client.state.nameplates = { nameplate1 = guid }
		client.fire("NAME_PLATE_UNIT_ADDED", "nameplate1")
		client.state.nameplates = nil
	end,
	target = function(client, guid)
		client.state.target = guid
		client.fire("PLAYER_TARGET_CHANGED")
		client.state.target = nil
	end,
	mouse = function(client, guid)
		client.state.mouseover = guid
		client.fire("UPDATE_MOUSEOVER_UNIT")
		client.state.mouseover = nil
	end,
}
local function Meets(client, enemy, level, how)
	Shows(enemy, level)
	MEET[how or "plate"](client, enemy.guid)
end

local function GainHK(client)
	local st = client.state
	st.lifetime, st.session = st.lifetime + 1, st.session + 1
	client.fire("PLAYER_PVP_KILLS_CHANGED", "player")
end

-- A member's killing blow on an enemy, the way the game tells it: its
-- journal says the level shown then, none for the skull.
local function Blow(client, enemy, level)
	Shows(enemy, level)
	client.state.target = enemy.guid
	client.fire("PARTY_KILL", client.guid, enemy.guid)
	client.fire("UNIT_DIED", enemy.guid)
	GainHK(client)
end
local function Kills(client, enemy, level)
	Blow(client, enemy, level)
	advance(5)
	client.state.target = nil
end

-- A member's death to an enemy, its level shown at the time or not.
-- meanwhile: what happens before its recap can be read.
local function DiesTo(client, enemy, level, meanwhile)
	Shows(enemy, level)
	client.state.target = enemy.guid
	client.state.recap = { { sourceName = enemy.name, sourceGUID = enemy.guid, sourceFlags = 0x548, destName = client.name, destGUID = client.guid,
		spellName = "Frappe mortelle", spellId = 12294, amount = 1450, overkill = 120, hideCaster = false, timestamp = 1, event = "SPELL_DAMAGE" } }
	client.state.recapReadyAt = Mock.Now() + 0.4
	client.fire("PLAYER_DEAD")
	if meanwhile then meanwhile() end
	advance(6)
	client.state.recap, client.state.target = nil, nil
end

-- A member's own level from now on, as its client says it and the guild's
-- list the next time it comes.
local function Reaches(client, level)
	Mock.players[client.guid].level = level
	if client.online then client.fire("PLAYER_LEVEL_UP", level) end
end

local function Priced(client, enemy, copper, level)
	return client.ns.Bounty.Post({ tail = enemy.tail, name = enemy.name, class = enemy.class, race = enemy.race, level = level }, copper, 30, "1")
end

--------------------------------------------------------------------------------
-- What is read back
--------------------------------------------------------------------------------

-- The level a member's board knows of an enemy.
local function Level(client, enemy)
	return client.ns.Stats.EnemyLevel(enemy.tail)
end

-- A journal as a client holds it, in order: { seq, text, record }.
local function Journal(client, guid)
	local list = {}
	client.ns.Records.Each(guid or client.guid, function(record, text, seq) list[#list + 1] = { seq = seq, text = text, record = record } end)
	return list
end

-- The lines of levels a member wrote, in order: { seq, text, record }.
local function Lines(client)
	local list = {}
	for _, line in ipairs(Journal(client)) do
		if line.record.type == "L" then list[#list + 1] = line end
	end
	return list
end

-- The messages of a kind since a mark (Mark), of one member or of all.
local function Mark() return #Mock.network.sent end
local function Sent(mark, kind, client)
	local list = {}
	for index = mark + 1, #Mock.network.sent do
		local message = Mock.network.sent[index]
		if message.text:sub(1, 2) == kind .. "^" and (not client or message.from == client.name) then list[#list + 1] = message end
	end
	return list
end

local function Errors(...)
	local count, first = 0, nil
	for _, client in ipairs({ ... }) do
		for _, entry in ipairs(client.db().errors) do
			count, first = count + 1, first or client.name .. ": " .. Mock.Serialize(entry)
		end
	end
	return count, first
end

local function Waiting(client)
	local count = 0
	for _ in pairs(client.ns.Levels.Unwritten()) do count = count + 1 end
	return count
end

-- A member's board on a tab, over all time and everywhere.
local function Board(client, tab)
	local UI = client.ns.UI
	local frame = client.env.KilledBySavagesFrame
	if not (frame and frame:IsShown()) then
		client.slash("")
		frame = client.env.KilledBySavagesFrame
	end
	UI.SelectTab(tab)
	if UI.State().period ~= "all" then UI.SetPeriod("all") end
	if UI.State().bucket ~= "all" then UI.SetBucket("all") end
	return frame
end

local function RowOf(view, enemy)
	for _, item in ipairs(view and view.scrollBox and view.scrollBox.rows or {}) do
		local data = item.row and item.row.data
		if data and (data.tail == enemy.tail or data.name == enemy.name) then return data, item.row end
	end
	return nil
end

-- A member's login without what it says every ten minutes from then on, that
-- it is here: it would now and then take the turn of a word timed by a test.
local function LoginQuiet(client)
	client.login()
	client.ns.Sync.SendPresence = function() return false end
end

-- Two members' writes at a time of the test's: the wait before a line.
local function WaitsExactly(client, seconds)
	client.ns.Levels.WRITE_SOONEST, client.ns.Levels.WRITE_LATEST = seconds, seconds
end

--------------------------------------------------------------------------------
section("An enemy met again: its own board at once, its journal soon after, every other member then")
--------------------------------------------------------------------------------

local function MetAgain()
	local A, B, C = Member("Maud Hollis", "HUNTER"), Member("Perrin Gale", "MAGE"), Member("Sable Thorne", "PRIEST")
	Guildmates(A, B, C)
	local killed = Enemy("Korgath Splitfang", "WARRIOR")
	local slayer = Enemy("Zulmara Duskfeather", "SHAMAN", "Troll")
	local priced = Enemy("Thessan Rotgrave", "WARLOCK", "Scourge")
	local stranger = Enemy("Hagra Mudfist", "ROGUE")
	local later = Enemy("Jorun Palehoof", "DRUID", "Tauren")
	A.login()
	B.login()
	C.login()
	advance(30)
	Kills(B, killed, 50)
	DiesTo(A, slayer, nil)
	local bountyId = Priced(B, priced, 3 * GOLD)
	advance(10)
	C.logout()
	local hunt, hisHunt = Board(A, "hunt").tabFrames.hunt, Board(B, "hunt").tabFrames.hunt
	advance(120)
	check("before: the level its kill said, and none for one who only killed us or one with a price on its head",
		Level(A, killed) == 50 and RowOf(hunt.victims, killed).level == 50 and Level(A, slayer) == nil and RowOf(hunt.killers, slayer).level == nil
		and Level(A, priced) == nil and Level(B, priced) == nil and A.ns.Bounty.Get(bountyId) ~= nil)

	-- A level higher than the one known.
	local mark, metAt = Mark(), Mock.Server()
	Meets(A, killed, 52)
	advance(1)
	check("met two levels higher: its own board says it within a second, its row too, with nothing written and nothing said", Level(A, killed) == 52
		and RowOf(hunt.victims, killed).level == 52 and RowOf(hunt.victims, killed).subText:find(" 52", 1, true) ~= nil and #Lines(A) == 0
		and #Sent(mark, "R") == 0 and Level(B, killed) == 50, tostring(RowOf(hunt.victims, killed).level))
	local wrote = Until(function() return #Lines(A) == 1 end, 120, 0.5)
	local waited = Mock.Server() - metAt
	check("its journal says it 20 to 80 seconds later", wrote and waited >= 19 and waited <= 82, waited)
	advance(2)
	check("the others have it then: on their board, with no click", #Sent(mark, "R", A) == 1 and Level(B, killed) == 52
		and RowOf(hisHunt.victims, killed).level == 52, tostring(Level(B, killed)))
	C.login()
	check("one who was not playing has it when it comes back", (Until(function() return Level(C, killed) == 52 end, 300)), tostring(Level(C, killed)))

	-- A first level: for a killer, for a bounty's target.
	mark = Mark()
	Meets(B, slayer, 57, "mouse")
	Meets(B, priced, 43, "target")
	advance(1)
	check("a first level for one who only killed us and for a bounty's target: its own board at once", Level(B, slayer) == 57
		and RowOf(hisHunt.killers, slayer).level == 57 and B.ns.Bounty.Level(B.ns.Bounty.Get(bountyId)) == 43 and #Lines(B) == 0)
	wrote = Until(function() return #Lines(B) == 1 end, 120, 0.5)
	advance(2)
	check("then one line for both, and the others' boards", wrote and #Sent(mark, "R", B) == 1 and Level(A, slayer) == 57 and Level(C, slayer) == 57
		and RowOf(hunt.killers, slayer).level == 57 and A.ns.Bounty.Level(A.ns.Bounty.Get(bountyId)) == 43 and C.ns.Bounty.Level(C.ns.Bounty.Get(bountyId)) == 43)

	-- What is no news.
	local written = #Lines(A)
	mark = Mark()
	for _, nothing in ipairs({
		{ "one the guild does not know", stranger, 44 },
		{ "the level known", killed, 52 },
		{ "a lower one", killed, 51 },
		{ "the skull", killed, nil },
		{ "one above the highest a player has", killed, 61 },
		{ "one read in a battleground", killed, 60, "bg" },
		{ "one read in a dungeon", killed, 60, "instance" },
	}) do
		local label, enemy, level, bucket = nothing[1], nothing[2], nothing[3], nothing[4]
		local before = Level(A, enemy)
		A.state.bucket = bucket or "world"
		Meets(A, enemy, level)
		advance(3)
		A.state.bucket = "world"
		check(("%s: no news, its own board does not move"):format(label), Level(A, enemy) == before and Waiting(A) == 0, tostring(Level(A, enemy)))
	end
	-- The enemy's pet: a unit of its own, and no player.
	A.state.petOwners = { ["Pet-0-1234-1-0000AB12"] = killed.guid }
	Mock.players["Pet-0-1234-1-0000AB12"] = { name = "Rasp", level = 60, faction = "Horde", realm = "", class = "HUNTER", race = "Orc" }
	MEET.plate(A, "Pet-0-1234-1-0000AB12")
	advance(400)
	check("nor its pet's level; and nothing of all that is ever written or said", Level(A, killed) == 52 and #Lines(A) == written
		and #Sent(mark, "R") == 0, ("%s, %d lines"):format(tostring(Level(A, killed)), #Lines(A)))

	-- Met before the guild knew it: its level was no news then, it is once a
	-- member kills it, whatever that kill says.
	Meets(A, later, 44)
	advance(3)
	local unknown = Level(A, later) == nil
	Kills(B, later, nil)
	advance(2)
	check("met before the guild knew it, then killed under the skull by another member: its level is news from then on", unknown
		and Level(A, later) == 44 and RowOf(hunt.victims, later).level == 44 and Level(B, later) == nil, tostring(Level(A, later)))
	Until(function() return Level(B, later) == 44 end, 400)
	check("and the other member has it", Level(B, later) == 44)

	-- It goes up again and again, and never down.
	advance(320)
	Meets(A, killed, 55)
	advance(3)
	Meets(A, killed, 53)
	advance(3)
	Meets(A, killed, 56)
	Until(function() return Level(B, killed) == 56 end, 400)
	advance(400)
	check("seen at 55, 53 then 56 before the line goes: one line, 56", Level(A, killed) == 56 and Level(B, killed) == 56 and Level(C, killed) == 56
		and Lines(A)[#Lines(A)].record.levels[killed.tail] == 56 and #Lines(A) == written + 2, #Lines(A) - written)
	WaitsExactly(A, 60)            -- nothing is written before the checks that follow are done
	A.ns.Fire("EnemySeen", killed.tail, 58)
	A.ns.Fire("EnemySeen", killed.tail, 57)
	advance(3)
	check("two readings before the first is looked for: the higher one", Level(A, killed) == 58, tostring(Level(A, killed)))

	-- Met before the guild knew it, whatever it then comes to know it by.
	local slayer2, tamer, wanted = Enemy("Ragnok Sourblade", "WARRIOR"), Enemy("Yazra Beastcaller", "HUNTER", "Troll"), Enemy("Lokmar Hexbinder", "SHAMAN", "Troll")
	for _, case in ipairs({
		{ "then killing another member", slayer2, function() DiesTo(B, slayer2, nil) end },
		{ "then its pet killing another member", tamer, function()
			B.ns.Records.AppendOwn({ type = "D", t = Mock.Server(), bucket = "w", kname = "Snaggle", kkind = "e", spell = "Morsure", mapID = 1424, x = 0.5, y = 0.5,
				via = "n", otail = tamer.tail, oname = tamer.name, oclass = tamer.class, orace = tamer.race })
		end },
		{ "then with a price put on its head by another member", wanted, function() Priced(B, wanted, GOLD) end },
	}) do
		local label, enemy, happens = case[1], case[2], case[3]
		Meets(A, enemy, 46)
		advance(3)
		local before = Level(A, enemy)
		happens()
		advance(3)
		check(("met before the guild knew it, %s: its level is news from then on"):format(label), before == nil and Level(A, enemy) == 46
			and Level(B, enemy) == nil, ("%s, %s"):format(tostring(before), tostring(Level(A, enemy))))
	end
	-- Known by a journal that only comes now: a member plays again whose kill
	-- nobody else was there to hear.
	local far = Enemy("Dragha Mirefoot", "ROGUE")
	A.logout()
	B.logout()
	Kills(C, far, nil)
	C.logout()
	A.login()
	advance(40)
	Meets(A, far, 47)
	advance(3)
	local before = Level(A, far)
	C.login()
	Until(function() return #Journal(A, C.guid) == #Journal(C) end, 300)
	local held = #Journal(A, C.guid) == #Journal(C)
	local known = Until(function() return Level(A, far) == 47 end, 30)
	check("met before the guild knew it, then known by the pages of a member who comes back: its level is news too", before == nil and held and known,
		("%s, %s, %s"):format(tostring(before), tostring(held), tostring(Level(A, far))))
	check("no error on the way", Errors(A, B, C) == 0, select(2, Errors(A, B, C)))
end
MetAgain()

--------------------------------------------------------------------------------
section("Few words: several enemies to a line, minutes between two lines, one member for all")
--------------------------------------------------------------------------------

local function FewWords()
	local A, B = Member("Orla Finch", "ROGUE"), Member("Tobin Marsh", "WARRIOR")
	Guildmates(A, B)
	A.login()
	B.login()
	advance(30)
	local foes = Crowd(12)
	for index, foe in ipairs(foes) do Kills(B, foe, 40 + index) end
	local training = Enemy("Uzgar Dimeye", "PRIEST")
	Kills(A, training, nil)
	advance(120)
	local mark = Mark()
	for index, foe in ipairs(foes) do Meets(A, foe, 41 + index) end
	advance(2)
	local all = true
	for index, foe in ipairs(foes) do all = all and Level(A, foe) == 41 + index end
	check("a dozen enemies met at once, each a level higher: its own board says the twelve at once", all and Waiting(A) == 12, Waiting(A))
	advance(1200)
	local lines, longest, said = Lines(A), 0, 0
	for _, line in ipairs(lines) do
		longest = math.max(longest, #("R^%s^%d^%s"):format(Tail(A.guid), line.seq, line.text))
		for _ in pairs(line.record.levels) do said = said + 1 end
	end
	local right = true
	for index, foe in ipairs(foes) do right = right and Level(B, foe) == 41 + index end
	check("in two lines, five minutes or more apart, each within one message, and nothing more in twenty minutes", #lines == 2 and said == 12
		and lines[2].record.t - lines[1].record.t >= 300 and longest <= 255 and #Sent(mark, "R", A) == 2 and right and Waiting(A) == 0,
		("%d lines, %d levels, %d bytes"):format(#lines, said, longest))

	-- The same enemy met by ten members: the first whose wait is over says it.
	local crew = {}
	local names = { "Alia Wren", "Bo Tarrant", "Cleo Hask", "Dorian Pell", "Enid Sorrel", "Flint Osmer", "Greta Lund", "Hale Cobb", "Isa Morrow", "Jory Vance" }
	for index, name in ipairs(names) do crew[index] = Member(name, "HUNTER") end
	Guildmates(B, unpack(crew))
	B.login()
	for _, client in ipairs(crew) do LoginQuiet(client) end
	advance(160)
	for _, client in ipairs(crew) do Until(function() return Level(client, foes[1]) ~= nil end, 300) end
	-- A journal does not begin with such a line: each has a kill of its own.
	for _, client in ipairs(crew) do Kills(client, training, nil) end
	advance(130)
	for index, client in ipairs(crew) do WaitsExactly(client, 20 + 3 * index) end
	mark = Mark()
	for _, client in ipairs(crew) do Meets(client, foes[1], 58) end
	advance(1)
	local shown = 0
	for _, client in ipairs(crew) do
		if Level(client, foes[1]) == 58 and Waiting(client) == 1 then shown = shown + 1 end
	end
	check("ten members meet the same enemy: each board says its level at once", shown == 10, shown)
	advance(600)
	local written, waits, knows = 0, 0, Level(B, foes[1]) == 58
	for _, client in ipairs(crew) do
		written, waits = written + #Lines(client), waits + Waiting(client)
		knows = knows and Level(client, foes[1]) == 58
	end
	check("one of them says it to the guild, the nine others have nothing left to say", written == 1 and #Sent(mark, "R") == 1 and waits == 0 and knows,
		("%d lines, %d waiting"):format(written, waits))

	-- The line of the first arrives a moment before the second's is written,
	-- too late for the look at what came in: only the last look sees it.
	local first, second = crew[1], crew[2]
	WaitsExactly(first, 20)
	WaitsExactly(second, 20.35)
	local before = #Lines(first) + #Lines(second)
	first.ns.Levels.WRITE_GAP, second.ns.Levels.WRITE_GAP = 0, 0
	Meets(first, foes[2], 59)
	Meets(second, foes[2], 59)
	advance(60)
	check("two members a third of a second apart: the second looks once more before it writes, and has nothing to say", #Lines(first) + #Lines(second) == before + 1
		and second.counter("levels.saidByOthers") == 1, ("%d lines, %d said by others"):format(#Lines(first) + #Lines(second) - before,
			second.counter("levels.saidByOthers")))

	-- Two who write in the very same moment, more to say than a line takes:
	-- what each says is drawn at random, so that they seldom say the same: one
	-- time in 43,758, ten out of eighteen (seed 4150 does, now and then).
	WaitsExactly(first, 20)
	WaitsExactly(second, 20)
	local crowded = Crowd(18)
	for _, foe in ipairs(crowded) do Kills(B, foe, nil) end
	advance(5)
	local from1, from2 = #Lines(first), #Lines(second)
	for _, foe in ipairs(crowded) do
		Shows(foe, 45)
		MEET.plate(first, foe.guid)
		MEET.plate(second, foe.guid)
	end
	advance(22)
	local one, two = Lines(first)[from1 + 1], Lines(second)[from2 + 1]
	local count, together = 0, 0
	for tail in pairs(one and one.record.levels or {}) do
		count = count + 1
		if two and two.record.levels[tail] then together = together + 1 end
	end
	check("two members who write in the very same moment do not say the same enemies", one ~= nil and two ~= nil and one.record.t == two.record.t
		and count >= 8 and together < count, ("%d, %d of them twice"):format(count, together))
	advance(200)

	-- The waits as they are: each its own, between 20 and 80 seconds.
	for _, client in ipairs(crew) do
		client.ns.Levels.WRITE_SOONEST, client.ns.Levels.WRITE_LATEST, client.ns.Levels.WRITE_GAP = 20, 80, 0
	end
	local start, from, least, most = {}, Mock.Now(), math.huge, 0
	for index, client in ipairs(crew) do
		start[index] = #Lines(client)
		Meets(client, foes[2 + index], 60)
	end
	local pending = #crew
	while pending > 0 and Mock.Now() - from < 200 do
		advance(0.5)
		for index, client in ipairs(crew) do
			if start[index] and #Lines(client) > start[index] then
				least, most = math.min(least, Mock.Now() - from), math.max(most, Mock.Now() - from)
				start[index], pending = nil, pending - 1
			end
		end
	end
	check("ten members, ten enemies: each writes after a wait of its own, 20 to 80 seconds", pending == 0 and least >= 20 and most <= 82 and most - least > 5,
		("%.1f to %.1f s, %d left"):format(least, most, pending))
	check("no error on the way", Errors(B, unpack(crew)) == 0, select(2, Errors(B, unpack(crew))))
end
FewWords()

--------------------------------------------------------------------------------
section("Never in the way of a kill or a death, and only at a quiet moment")
--------------------------------------------------------------------------------

local function QuietMoments()
	local A, B = Member("Wilda Crane", "HUNTER"), Member("Emeric Stroud", "PALADIN")
	Guildmates(A, B)
	LoginQuiet(A)
	B.login()
	advance(30)
	local foes = Crowd(15)
	for index, foe in ipairs(foes) do Kills(B, foe, 30 + index) end
	local prey = Enemy("Mokrash Gutter", "WARRIOR")
	Kills(A, prey, nil)
	advance(130)
	WaitsExactly(A, 20)

	-- The kill comes a moment before the line's time: the kill goes first, as
	-- soon as it would have with no level waiting.
	local function SentAfter(text, mark)
		for _, message in ipairs(Sent(mark, "R", A)) do
			if message.text:find(text, 1, true) then return message.at end
		end
		return nil
	end
	local function KillAt(delay, waiting)
		if waiting then Meets(A, foes[1], 50) end
		advance(delay)
		local mark, at = Mark(), Mock.Now()
		Kills(A, prey, nil)
		advance(5)
		local went = SentAfter(prey.name, mark)
		advance(60)
		return went and went - at, went
	end
	local alone = KillAt(19.5, false)
	local lines = #Lines(A)
	local mark = Mark()
	local among, went = KillAt(19.5, true)
	local lineAt
	for _, message in ipairs(Sent(mark, "R", A)) do
		if not message.text:find(prey.name, 1, true) then lineAt = message.at end
	end
	check("a kill whose HK comes a moment before the line's time: it goes as soon as with nothing waiting, the line after it", alone ~= nil
		and among ~= nil and math.abs(among - alone) < 0.11 and #Lines(A) == lines + 1 and lineAt ~= nil and lineAt > went,
		("%s then %s s"):format(tostring(alone), tostring(among)))
	-- And just after it: the line has left before the kill's own is written.
	A.ns.Levels.WRITE_GAP = 0
	Meets(A, foes[2], 50)
	lines = #Lines(A)
	Until(function() return #Lines(A) > lines end, 60, 0.05)
	mark = Mark()
	local at = Mock.Now()
	Kills(A, prey, nil)
	advance(3)
	went = SentAfter(prey.name, mark)
	check("a kill in the same moment as the line: it goes as soon all the same", went ~= nil and math.abs(went - at - alone) < 0.11,
		("%s s"):format(tostring(went and went - at)))

	-- Each moment that does not do: nothing is written while it lasts, the line
	-- goes soon after it: at the next try, or at the one after when a word of
	-- its own was still to be sent.
	local st = A.state
	local BUSY = {
		{ "in combat", function(on) st.combat = on end },
		{ "dead", function(on) st.dead = on end },
		{ "a ghost", function(on) st.ghost = on end },
		{ "with the chat closed to addons", function(on) st.chatLocked = on end },
		{ "in a battleground", function(on) st.bucket = on and "bg" or "world" end },
		{ "in a dungeon", function(on) st.bucket = on and "instance" or "world" end },
		{ "with its records held back (a crash being repaired)", function(on)
			if on then A.ns.Records.HoldOwn(true) else A.ns.Records.ReleaseOwn() end
		end },
		{ "with an HK of its own still waiting for its enemy", function(on) A.ns.db.pending[1] = on and { guid = A.guid, at = Mock.Server() } or nil end },
	}
	for index, case in ipairs(BUSY) do
		local foe = foes[2 + index]
		lines = #Lines(A)
		Meets(A, foe, 51)
		advance(1)
		case[2](true)
		advance(200)
		local held = #Lines(A) == lines and Level(A, foe) == 51 and Level(B, foe) == 32 + index
		case[2](false)
		local soon = 2 * A.ns.Levels.RETRY
		local wrote, waited = Until(function() return #Lines(A) == lines + 1 end, soon + 10)
		advance(2)
		check(("%s: nothing written for three minutes, then the line within %d seconds"):format(case[1], soon), held and wrote
			and waited <= soon + 1 and Level(B, foe) == 51, ("%s, %s s"):format(tostring(held), tostring(waited)))
	end
	lines = #Lines(A)
	A.ns.db.pending[1] = { guid = B.guid, at = Mock.Server() }
	Meets(A, foes[11], 52)
	advance(30)
	A.ns.db.pending[1] = nil
	check("an HK another character of the account still waits for holds nothing back", #Lines(A) == lines + 1 and Level(B, foes[11]) == 52)

	-- Live words wait in its queue, a minute of them: the line is not put behind.
	lines = #Lines(A)
	Meets(A, foes[15], 52)
	advance(1)
	for _ = 1, 50 do A.ns.Sync.Say("z", "z^") end
	advance(50)
	local held = #Lines(A) == lines
	local wrote = Until(function() return #Lines(A) == lines + 1 end, 40)
	check("with live words of its own still to be sent: nothing written until they are", held and wrote, ("%s, %s"):format(tostring(held), tostring(wrote)))

	-- No room left among what waits: the enemy is looked for again the next
	-- time it shows, once there is some.
	WaitsExactly(A, 20)
	A.ns.Levels.WAITING_CAP = 1
	Meets(A, foes[12], 53)
	advance(1)
	Meets(A, foes[13], 53)
	advance(1)
	local full = Level(A, foes[12]) == 53 and Level(A, foes[13]) == 43 and Waiting(A) == 1
	advance(40)
	Meets(A, foes[13], 53)
	advance(40)
	check("no room left for one more: it is taken the next time it shows", full and Level(A, foes[13]) == 53 and Level(B, foes[13]) == 53
		and Level(B, foes[12]) == 53, ("%s, %s"):format(tostring(full), tostring(Level(B, foes[13]))))
	-- More enemies met than a session holds: it starts again, and goes on.
	A.ns.Levels.WAITING_CAP, A.ns.Levels.MET_CAP = 200, 2
	for index = 11, 14 do
		Meets(A, foes[index], 56)
		advance(1)
	end
	advance(60)
	local right = true
	for index = 11, 14 do right = right and Level(B, foes[index]) == 56 end
	check("more enemies met than a session holds: each level is said all the same", right)
	check("no error on the way", Errors(A, B) == 0, select(2, Errors(A, B)))
end
QuietMoments()

--------------------------------------------------------------------------------
section("What waits outlives a /reload and a logout; nothing is looked for before the journals are read")
--------------------------------------------------------------------------------

local function Survives()
	local A, B = Member("Rhea Dunmore", "DRUID"), Member("Silas Orme", "WARLOCK")
	Guildmates(A, B)
	A.login()
	B.login()
	advance(30)
	local foes = Crowd(6)
	for index, foe in ipairs(foes) do Kills(B, foe, 20 + index) end
	Kills(A, foes[6], nil)
	advance(130)
	Meets(A, foes[1], 33)
	advance(2)
	A.logout()
	local saved = A.saved.levels[GUILD]
	check("the level waits in the saved data, under the guild's name", saved ~= nil and saved.waiting[foes[1].tail] == 33)

	-- Back at once, and an enemy on a nameplate before anything was read.
	local asked, warmed = 0, nil
	A.onBoot = function(ns)
		local noted = ns.Stats.NotedLevel
		ns.Stats.NotedLevel = function(...)
			if not warmed then asked = asked + 1 end
			return noted(...)
		end
		ns.Hook("StatsWarmed", function() warmed = Mock.Now() end)
	end
	A.login()
	local loginAt = Mock.Now()
	Meets(A, foes[2], 34)
	Until(function() return warmed ~= nil end, 60, 0.1)
	check("an enemy met before the journals are read: nothing is looked for until they are", asked == 0 and warmed ~= nil and warmed > loginAt, asked)
	advance(1)
	check("then its own board says its level, and the one that waited since before", Level(A, foes[2]) == 34 and Level(A, foes[1]) == 33
		and Level(B, foes[1]) == 21 and Waiting(A) == 2)
	local wrote = Until(function() return #Lines(A) == 1 end, 260, 0.5)
	local waited = Mock.Now() - warmed
	advance(2)
	check("and its journal says both, no sooner than two minutes after it came in", wrote and waited >= 140 and waited <= 202 and Level(B, foes[1]) == 33
		and Level(B, foes[2]) == 34, waited)
	A.onBoot = nil

	-- Five minutes between two lines, a /reload between them.
	local first = Lines(A)[1].record.t
	Meets(A, foes[3], 35)
	advance(2)
	A.logout()
	A.login()
	wrote = Until(function() return #Lines(A) == 2 end, 500)
	check("a /reload shortens nothing: five minutes between two lines", wrote and Lines(A)[2].record.t - first >= 300, wrote and Lines(A)[2].record.t - first)

	-- The guild's name comes a moment after the character at a cold login.
	Meets(A, foes[4], 36)
	advance(2)
	A.logout()
	A.state.guildNameHidden = true
	A.login()
	advance(6)
	Meets(A, foes[5], 25)
	advance(2)
	local nowhere = A.db().levels[""]
	local nameless = Level(A, foes[4])
	A.state.guildNameHidden = nil
	A.fire("PLAYER_GUILD_UPDATE", "player")
	advance(6)
	local named = Level(A, foes[4])
	wrote = Until(function() return Level(B, foes[4]) == 36 end, 700)
	check("the guild's name known late after a login: what waits for it shows then, and is written; nothing is kept for no guild meanwhile", named == 36
		and wrote and nowhere == nil, ("%s, %s, %s, %s"):format(tostring(nameless), tostring(named), tostring(wrote), tostring(nowhere)))

	-- A crash writes nothing: the level comes back the next time it shows.
	Meets(A, foes[5], 37)
	advance(2)
	A.crash()
	A.login()
	WaitsExactly(A, 600)
	advance(140)
	local lost = Level(A, foes[5])
	Meets(A, foes[5], 37)
	advance(2)
	check("a crash loses what waited, the next meeting brings it back", lost == 25 and Level(A, foes[5]) == 37, ("%s %s"):format(tostring(lost), tostring(Level(A, foes[5]))))

	-- What waits is the guild's it was read for.
	A.state.guild = nil
	A.fire("PLAYER_GUILD_UPDATE", "player")
	advance(30)
	local out = A.ns.Levels.Unwritten()[foes[5].tail]
	A.state.guild = GUILD
	A.fire("PLAYER_GUILD_UPDATE", "player")
	advance(30)
	check("out of the guild its levels are not shown, back in it they are", out == nil and Level(A, foes[5]) == 37, ("%s %s"):format(tostring(out), tostring(Level(A, foes[5]))))
	check("no error on the way", Errors(A, B) == 0, select(2, Errors(A, B)))

	-- What waited for a guild not played for a month goes, what does not read too.
	A.logout()
	A.saved.levels["Elsewhere"] = { at = Mock.Server() - 31 * 86400, wrote = 0, waiting = { [foes[1].tail] = 60 } }
	A.saved.levels["Nowhere"] = { at = Mock.Server() - 86400, wrote = 0, waiting = { [foes[1].tail] = 60 } }
	A.saved.levels["Broken"] = 7
	A.saved.levels[GUILD].waiting[foes[1].tail] = "sixty"
	A.login()
	advance(3)
	local kept = A.db().levels
	check("at login, what waits for a guild not played for a month goes, what does not read too", kept["Elsewhere"] == nil and kept["Broken"] == nil
		and kept["Nowhere"] ~= nil and kept[GUILD].waiting[foes[1].tail] == nil and kept[GUILD].waiting[foes[5].tail] == 37)
end
Survives()

--------------------------------------------------------------------------------
section("A journal's scores dropped while the player plays: made again out of the way, never in one go")
--------------------------------------------------------------------------------

-- A page that fills a hole under what was read drops the scores of a whole
-- journal. An enemy on a nameplate a moment later must not have its hundreds
-- or thousands of lines read again in that frame.
local function Dropped()
	local A, B, C = Member("Tamsin Grove", "MAGE"), Member("Ulric Vane", "WARRIOR"), Member("Wilf Corder", "PALADIN")
	Guildmates(A, B, C)
	local foes = Crowd(9)
	A.login()
	B.login()
	advance(5)
	-- B's journal: 900 kills, each enemy at level 30. A holds it but for the
	-- second page, and of C's, long too, one line.
	local log, t0 = {}, Mock.Server() - 3 * 86400
	local function Kill(seq)
		local foe = foes[seq % 9 + 1]
		return B.ns.Records.Encode({ type = "K", seq = seq, t = t0 + seq, bucket = "w", how = "kb", vtail = foe.tail, vname = foe.name,
			vclass = foe.class, vrace = foe.race, vlevel = 30, mapID = 1424, x = 0.5, y = 0.5, lifeHK = seq })
	end
	for seq = 1, 900 do log[seq] = Kill(seq) end
	A.logout()
	B.logout()
	local function Copy(first, last)
		local lines, count = {}, 0
		for seq, text in pairs(log) do
			if seq < first or seq > last then lines[seq], count = text, count + 1 end
		end
		return { log = lines, head = 900, count = count, guild = GUILD }
	end
	B.saved.authors[B.guid] = Copy(0, 0)
	B.state.lifetime = 900
	A.saved.authors[B.guid] = Copy(201, 400)
	A.saved.authors[C.guid] = { log = { [5000] = Kill(5000) }, head = 5000, count = 1, guild = GUILD }
	-- A frame is a hundredth of a second: the fake clock runs what has no
	-- delay in the same instant.
	A.onBoot = function(_, env)
		local after = env.C_Timer.After
		env.C_Timer.After = function(delay, fn) return after(delay == 0 and 0.01 or delay, fn) end
	end
	A.login()
	B.login()
	-- The look at the week's podium, a few seconds after any change, has the
	-- missing scores made too: not here.
	A.ns.Moments.PODIUM_DELAY = 1e6
	local Records, Stats, Levels = A.ns.Records, A.ns.Stats, A.ns.Levels
	local whole, read, told = {}, 0, nil     -- journals read in one go; lines read since the last frame; when a level was news
	local each, line = Records.Each, Records.Line
	Records.Each = function(guid, ...)
		whole[guid] = (whole[guid] or 0) + 1
		return each(guid, ...)
	end
	Records.Line = function(...)
		read = read + 1
		return line(...)
	end
	A.ns.Hook("LevelsChanged", function() told = Mock.Now() end)
	local function Made(guid)
		for index = 1, 255 do
			local name, value = debug.getupvalue(Stats.AuthorAggregate, index)
			if name == "cache" then return value.authors[guid] ~= nil end
			if not name then return nil end
		end
	end
	-- Frame by frame until something is so: whether it was, after how long,
	-- and the most lines read in one of them.
	local function Frames(fn, timeout, collect)
		local from, most = Mock.Now(), 0
		read, told = 0, nil
		local came = Until(function()
			most = math.max(most, read)
			if collect and read > 0 then collectgarbage("collect") end
			read = 0
			return fn()
		end, timeout, 0.01)
		return came, Mock.Now() - from, most
	end
	local function Told() return told ~= nil end

	Kills(A, foes[9], nil)
	local held = A.db().authors[B.guid]
	local full = Until(function() return held.count == 900 end, 300)
	local kept = full and Made(B.guid)
	advance(130)
	check("a page came that fills a hole in the middle of a journal: its lines put in their place, the scores kept, the journal not read again", kept
		and Made(B.guid) and A.counter("stats.pageInserted") == 1 and whole[B.guid] == nil,
		("%s, %s, %d put in their place, %s"):format(tostring(full), tostring(kept), A.counter("stats.pageInserted"), tostring(whole[B.guid])))
	A.ns.Fire("JournalChanged", B.guid)          -- as a purge of either says
	A.ns.Fire("JournalChanged", C.guid)
	local dropped = not Made(B.guid) and not Made(C.guid)
	whole = {}
	advance(30)
	check("their scores dropped, nobody around: nothing is read again for nothing", dropped and not Made(B.guid) and whole[B.guid] == nil,
		tostring(dropped))

	WaitsExactly(A, 30)
	local metAt = Mock.Now()
	Meets(A, foes[1], 45)
	-- Asked for again at every frame, the making goes on all the same.
	local came, took, most = Frames(function()
		Stats.Made()
		return Told()
	end, 30)
	check("an enemy met then: the journal is read again a hundred lines a frame at most, and the level shows within three seconds", came and took <= 3
		and whole[B.guid] == nil and most > 0 and most <= 100 and Made(B.guid) and Made(C.guid) and Level(A, foes[1]) == 45,
		("%s, %.2f s, %d lines, %s"):format(tostring(came), took, most, tostring(whole[B.guid])))

	-- Dropped again at once: made again at once too (1.0.14), so that nobody
	-- who needs them meanwhile reads the journal in one go.
	A.ns.Fire("JournalChanged", B.guid)
	Meets(A, foes[2], 46)
	came, took, most = Frames(Told, 60)
	check("dropped again at once: made again at once, a hundred lines a frame at most", came and took <= 3
		and whole[B.guid] == nil and most > 0 and most <= 100 and Level(A, foes[2]) == 46, ("%s, %.2f s, %d lines"):format(tostring(came), took, most))
	local wrote = Until(function() return #Lines(A) == 1 end, 300, 0.5)
	check("the making puts no wait of a login before the line", wrote and Mock.Now() - metAt <= 60, Mock.Now() - metAt)

	-- Dropped a moment before a line's time.
	advance(320)
	WaitsExactly(A, 20)
	Meets(A, foes[3], 47)
	came, took = Frames(Told, 10)
	local soon = came and took <= 1
	advance(15)
	A.ns.Fire("JournalChanged", B.guid)
	local lines = #Lines(A)
	came, took, most = Frames(function() return A.db().authors[A.guid].head > 0 and #Lines(A) == lines + 1 end, 60)
	check("dropped a moment before a line's time: made again first, the line a quarter of a minute later", soon and came and took >= 4 and took <= 25
		and whole[B.guid] == nil and most <= 100, ("%s, %s, %.2f s, %d lines, %s"):format(tostring(soon), tostring(came), took, most, tostring(whole[B.guid])))

	-- Two of its pages packed: each is unpacked once, whatever the collector
	-- does between two frames.
	local packed = Records.PackPage(B.guid, 1) and Records.PackPage(B.guid, 2)
	advance(30)
	A.ns.Fire("JournalChanged", B.guid)
	collectgarbage("collect")
	local base = A.counter("records.unpacked")
	Meets(A, foes[4], 48)
	came, took, most = Frames(Told, 30, true)
	local unpacks = A.counter("records.unpacked") - base
	check("packed pages among them: each unpacked once, a collection between two frames or not", packed and came and took <= 3 and unpacks == 2
		and whole[B.guid] == nil and most <= 100 and Level(A, foes[4]) == 48, ("%s, %.2f s, %d unpacks, %d lines"):format(tostring(came), took, unpacks, most))
	Records.Each, Records.Line = each, line
	advance(400)
	local right = true
	for index, level in ipairs({ 45, 46, 47, 48 }) do right = right and Level(B, foes[index]) == level end
	check("and every one of them reached the guild", right and Waiting(A) == 0 and Levels.Unwritten()[foes[1].tail] == nil)
	A.onBoot = nil
	check("no error on the way", Errors(A, B) == 0, select(2, Errors(A, B)))
end
Dropped()

--------------------------------------------------------------------------------
section("A character with nothing to say yet: another of the account says it")
--------------------------------------------------------------------------------

local function EmptyJournal()
	local Main = Member("Oda Brandt", "WARRIOR", { battleTag = "Oda#4242" })
	local Alt = Member("Nell Brandt", "ROGUE", { battleTag = "Oda#4242" })
	local B = Member("Casper Voll", "MAGE")
	Guildmates(B, Main, Alt)
	B.login()
	Main.login()
	advance(30)
	local foes = Crowd(3)
	for index, foe in ipairs(foes) do Kills(B, foe, 50 + index) end
	Kills(Main, foes[3], nil)
	advance(10)
	Main.logout()
	Alt.saved = Main.saved
	Alt.login()
	advance(140)
	Meets(Alt, foes[1], 57)
	advance(2)
	local own = Level(Alt, foes[1]) == 57
	advance(900)
	local author = Alt.db().authors[Alt.guid]
	check("its own board says the level, its journal does not begin with it", own and Level(Alt, foes[1]) == 57 and (author == nil or (author.head or 0) == 0)
		and Level(B, foes[1]) == 51)
	Alt.logout()
	Main.saved = Alt.saved
	Main.login()
	local wrote = Until(function() return #Lines(Main) == 1 end, 260)
	advance(2)
	check("the account's other character, whose journal has begun, says it", wrote and Level(B, foes[1]) == 57, tostring(Level(B, foes[1])))
	Main.logout()
	Alt.saved = Main.saved
	Alt.login()
	advance(140)
	Meets(Alt, foes[2], 58)
	advance(400)
	local silent = #Lines(Alt) == 0
	Kills(Alt, foes[2], nil)
	wrote = Until(function() return #Lines(Alt) == 1 end, 60)
	advance(2)
	check("and itself, once it has a kill of its own", silent and wrote and Journal(Alt)[1].record.type == "K" and Level(B, foes[2]) == 58)
	check("no error on the way", Errors(Alt, B) == 0, select(2, Errors(Alt, B)))
end
EmptyJournal()

--------------------------------------------------------------------------------
section("Nothing else moves: no kill, no death, no line of the feed, no last meeting")
--------------------------------------------------------------------------------

-- What a member's board and bounties say, in one text: the same before and
-- after a line of levels. Asked of every version: only what all of them have.
local function Digest(client, authors, levels, noBounties)
	local Stats, Bounty, R = client.ns.Stats, client.ns.Bounty, client.ns.Records
	local out = {}
	local function Say(...)
		local parts = { ... }
		for index = 1, select("#", ...) do parts[index] = tostring(parts[index]) end
		out[#out + 1] = table.concat(parts, " ")
	end
	local function Plain(label, value)
		local keys = {}
		for key, item in pairs(value or {}) do
			if type(item) == "number" or type(item) == "boolean" or type(item) == "string" then keys[#keys + 1] = tostring(key) .. "=" .. tostring(item) end
		end
		table.sort(keys)
		Say(label, table.concat(keys, ","))
	end
	for _, bucket in ipairs({ "all", "w", "b" }) do
		for _, period in ipairs({ "week", "all" }) do
			Plain(("guild %s %s"):format(period, bucket), Stats.Guild(period, bucket))
			for _, guid in ipairs(authors) do Plain(("character %s %s %s"):format(guid, period, bucket), Stats.Character(guid, period, bucket)) end
			for _, list in ipairs({ "Victims", "Killers" }) do
				local rows = {}
				for _, row in ipairs(Stats[list](period, bucket)) do
					rows[#rows + 1] = ("%s %s %s %s"):format(tostring(row.tail or row.name), row.count, tostring(row.lastAt), levels and tostring(row.level) or "")
				end
				table.sort(rows)
				Say(list, period, bucket, table.concat(rows, "; "))
			end
			Say("feed", period, bucket, #Stats.Feed(1000, bucket, period))
		end
	end
	for _, guid in ipairs(authors) do
		local list = {}
		R.Each(guid, function(record) list[#list + 1] = record end)
		Say("chain", guid, (R.CheckChain(list)), R.LifeAfter(list[#list]))
	end
	if noBounties then return table.concat(out, "\n") end
	local bounties = {}
	for index, bounty in ipairs(Bounty.List("all")) do bounties[index] = bounty end
	table.sort(bounties, function(a, b) return a.id < b.id end)
	for _, bounty in ipairs(bounties) do
		Say("bounty", bounty.id, bounty.status, bounty.target, bounty.copper, (Bounty.Pot(bounty)), bounty.paidKills, #bounty.claims)
		for _, claim in ipairs(bounty.claims) do Say("claim", claim.ctail, claim.cseq, claim.level, claim.counted, claim.moot, #(claim.owed or {})) end
	end
	for _, guid in ipairs(authors) do Say("debts", guid, #Bounty.Debts(Tail(guid))) end
	return table.concat(out, "\n")
end

-- The first line two digests do not share.
local function Differ(a, b)
	if a == b then return nil end
	local left, right = {}, {}
	for line in (a .. "\n"):gmatch("([^\n]*)\n") do left[#left + 1] = line end
	for line in (b .. "\n"):gmatch("([^\n]*)\n") do right[#right + 1] = line end
	for index = 1, math.max(#left, #right) do
		if left[index] ~= right[index] then return (tostring(left[index]) .. "  <>  " .. tostring(right[index])):sub(1, 400) end
	end
	return "?"
end

local function NothingElse()
	local A, B = Member("Lorne Hadley", "PRIEST"), Member("Ysolde Kerr", "SHAMAN")
	Guildmates(A, B)
	A.login()
	B.login()
	advance(30)
	local foes = Crowd(3)
	local bountyId = Priced(A, foes[1], 2 * GOLD)
	advance(5)
	Kills(B, foes[1], nil)
	Kills(B, foes[2], 40)
	DiesTo(B, foes[3], nil)
	Kills(A, foes[2], 41)
	DiesTo(A, foes[2], nil)
	advance(140)
	local function State(client)
		local met = {}
		for index, foe in ipairs(foes) do
			local last = client.ns.Stats.LastMet(foe.tail)
			met[index] = last and ("%s %s %s"):format(last.t, tostring(last.guid), tostring(last.seq)) or "never"
		end
		return Digest(client, { A.guid, B.guid }) .. "\n" .. table.concat(met, "\n") .. "\nchat " .. #client.chat
	end
	local before, hisBefore = State(A), State(B)
	local claims = #B.ns.Bounty.Get(bountyId).claims
	for index, foe in ipairs(foes) do Meets(A, foe, 50 + index) end
	advance(2)
	check("levels on its own board alone: nothing else of it moves", State(A) == before, Differ(before, State(A)))
	local wrote = Until(function() return #Lines(A) == 1 end, 120)
	advance(5)
	check("the line written: no kill, no death, no line of the feed or of the chat, no last meeting, no bounty moves, on its board nor on another's",
		wrote and Level(B, foes[3]) == 53 and State(A) == before and State(B) == hisBefore and claims == 1,
		Differ(before, State(A)) or Differ(hisBefore, State(B)))
	check("no error on the way", Errors(A, B) == 0, select(2, Errors(A, B)))
end
NothingElse()

--------------------------------------------------------------------------------
section("The line itself")
--------------------------------------------------------------------------------

local function TheLine()
	local A = Member("Ansel Grieve", "HUNTER")
	Guildmates(A)
	A.login()
	advance(5)
	local R = A.ns.Records
	local now = Mock.Server()
	local own = Tail(A.guid)
	local record = { type = "L", seq = 12, t = now, tail = own, lifeHK = 345, levels = { ["5821-00BBBBBB"] = 60, ["1234-0000ABCD"] = 41 } }
	local text = R.Encode(record)
	check("a death in shape, to its author's own blow in a battleground, the levels in its 30th field",
		text == ("D1;12;%d;b;%s;;;;p;;;;;345"):format(now, own) .. (";"):rep(16) .. "1234-0000ABCD:41,5821-00BBBBBB:60", text)
	local back = R.Decode(text)
	check("read back as what it is, and written again the same", back.type == "L" and back.seq == 12 and back.t == now and back.tail == own
		and back.lifeHK == 345 and back.levels["1234-0000ABCD"] == 41 and back.levels["5821-00BBBBBB"] == 60 and R.Encode(back) == text
		and R.Validate(back, now) == true)
	local function With(list) return R.Decode((text:gsub("1234%-0000ABCD.*$", list))) end
	local odd = With("1234-0000ABCD:61,1234-0000ABCE:0,x:12,1234-0000ABCF:7,1234-0000ABCF:9,1234-0000ABCF:8")
	local count = 0
	for _ in pairs(odd.levels) do count = count + 1 end
	check("a level no player has and a name that is none are left out, the higher of two stays", count == 1 and odd.levels["1234-0000ABCF"] == 9)
	local garbled = With("hello")
	check("a list that does not read leaves the line what an older version sees: a death to its author's own blow, counted nowhere",
		garbled.type == "D" and R.NotPvp(garbled, A.guid) == true)
	local pairs_ = {}
	for index = 1, R.MAX_LEVELS + 3 do pairs_[index] = ("1234-%08X:%d"):format(index, 50) end
	local many = With(table.concat(pairs_, ","))
	count = 0
	for _ in pairs(many.levels) do count = count + 1 end
	check("a line says so many levels at most", count == R.MAX_LEVELS, count)
	local death = R.EncodeDeath({ seq = 8, t = now, bucket = "w", ktail = "6938-00AA00BB", kname = "Walter Zorn", kclass = "HUNTER", krace = "Orc", kkind = "e",
		spell = "Morsure", mapID = 52, x = 0.1, y = 0.2, lifeHK = 12, sub = "Moulin", klevel = 60, kcon = "F", alive = 3, via = "n", after = 2,
		otail = "6938-00AA00CC", oname = "Ulga Vex", oclass = "HUNTER", orace = "Orc", olevel = 59, ocon = "F", ksex = 2, kguild = "Blood Pact", alevel = 58 })
	local read = R.Decode(death)
	check("a death with every field it can have is still a death", read.type == "D" and read.levels == nil and read.olevel == 59 and read.kguild == "Blood Pact"
		and read.alevel == 58 and R.Encode(read) == death, death)

	local crowded = { type = "L", seq = 13, t = now, tail = own, lifeHK = 345, levels = {} }
	for index = 1, 12 do crowded.levels[("1234-%08X"):format(index * 7919 % 65536)] = 20 + index end
	local order = {}
	for tail in R.Encode(crowded):gmatch("(%d+%-%x+):%d+") do order[#order + 1] = tail end
	local sorted = #order == 12
	for index = 2, #order do sorted = sorted and order[index - 1] < order[index] end
	check("its pairs are always in the same order", sorted, table.concat(order, " "))
	local function Refused(field, value)
		local wrong = {}
		for key, item in pairs(back) do wrong[key] = item end
		wrong[field] = value
		return R.Validate(wrong, now) == false
	end
	check("a line with no author is refused, and one whose HK count is none, negative or beyond any", Refused("tail", nil) and Refused("lifeHK", nil)
		and Refused("lifeHK", -1) and Refused("lifeHK", 1e9) and not Refused("lifeHK", 346))
	check("its HK count must follow the chain, as a death's", R.CheckChain({ R.Decode(("K1;11;%d;w;unk;;;;;;;;;;345"):format(now)), back })
		and not R.CheckChain({ R.Decode(("K1;11;%d;w;unk;;;;;;;;;;344"):format(now)), back }))
end
TheLine()

-- The author's own level at that moment, last on the line of a kill and of a
-- death.
local function OwnLevel()
	local A = Member("Nora Whitlock", "PRIEST")
	Guildmates(A)
	A.login()
	advance(5)
	local R = A.ns.Records
	local now = Mock.Server()
	local kill = { type = "K", seq = 7, t = 1793973100, bucket = "w", how = "kb", vtail = "6938-00ABCDEF", vname = "Grol Ashtusk", vclass = "WARRIOR",
		vrace = "Orc", vlevel = 16, mapID = 52, x = 0.4321, y = 0.6789, guild = GUILD, lifeHK = 12, vcon = "F", alevel = 45 }
	local plain = "K1;7;1793973100;w;kb;6938-00ABCDEF;Grol Ashtusk;WARRIOR;Orc;16;52;0.4321;0.6789;Savages;12;;F"
	check("a kill: its author's level is the 20th field, after the victim's sex and guild, empty", R.Encode(kill) == plain .. ";;;45"
		and R.Decode(R.Encode(kill)).alevel == 45, R.Encode(kill))
	kill.vsex, kill.vguild = 2, "Blood Pact"
	local read = R.Decode(R.Encode(kill))
	check("or known", R.Encode(kill) == plain .. ";2;Blood Pact;45" and read.alevel == 45 and read.vsex == 2 and read.vguild == "Blood Pact", R.Encode(kill))
	local fell = { type = "D", seq = 8, t = 1793973200, bucket = "w", ktail = "6938-00AA00BB", kname = "Vex Marrowind", kclass = "DRUID", krace = "Tauren",
		kkind = "p", spell = "Colère", mapID = 52, x = 0.4, y = 0.6, lifeHK = 12, klevel = 44, kcon = "D", alevel = 41 }
	local short = "D1;8;1793973200;w;6938-00AA00BB;Vex Marrowind;DRUID;Tauren;p;Colère;52;0.4;0.6;12;;44;D"
	local apart = (";"):rep(12)
	read = R.Decode(R.Encode(fell))
	check("a death: its author's level is the 29th field, whatever is empty before it", R.Encode(fell) == short .. apart .. "41" and read.type == "D"
		and read.alevel == 41 and read.klevel == 44 and read.kcon == "D" and read.alive == nil and read.via == nil and read.otail == nil
		and read.ksex == nil and read.kguild == nil, R.Encode(fell))
	kill.vsex, kill.vguild, kill.alevel, fell.alevel = nil, nil, nil, nil
	check("with no level of its own, each keeps the text it always had", R.Encode(kill) == plain and R.Encode(fell) == short
		and R.Decode(plain).alevel == nil and R.Decode(short).alevel == nil)
	local whole = true
	for _, odd in ipairs({ "0", "61", "4.5", "-3", "x", "" }) do
		local one, other = R.Decode(plain .. ";;;" .. odd), R.Decode(short .. apart .. odd)
		whole = whole and one.type == "K" and one.alevel == nil and one.vname == "Grol Ashtusk" and R.Validate(one, now) == true
			and other.type == "D" and other.alevel == nil and other.klevel == 44 and R.Validate(other, now) == true
	end
	check("a level no player has is none, and the line stays what it is", whole)

	-- A line is cut by the pattern that cut the last one of its kind: lines of
	-- every length there is, one after the other, are each read whole.
	local levels = ("D1;12;1793973300;b;%s;;;;p;;;;;12"):format(Tail(A.guid)) .. (";"):rep(16) .. "1234-0000ABCD:41"
	local lines = { plain, plain .. ";;;45", plain .. ";3;", plain .. ";;;45", plain .. ";3;Blood Pact", plain, short, short .. ";12", short .. apart .. "41",
		levels, short, short .. ";12;n;2", levels, plain .. ";3;Blood Pact;45" }
	whole = true
	for round = 1, 3 do
		for index, line in ipairs(lines) do
			line = line:gsub(";%d+;", (";%d;"):format(100 * round + index), 1)
			local record = R.Decode(line)
			whole = whole and record ~= nil and R.Encode(record) == line
		end
	end
	check("lines of every length one after the other are each read whole", whole)

	-- The longest names there are.
	local tail, guild = "6938-00ABCDEF", "Twentyfour Letters Long "
	local long = ("Abcdefghijkl"):rep(2, " ")
	local far = { type = "K", seq = 99999, t = now, bucket = "w", how = "pet", vtail = tail, vname = long, vclass = "WARRIOR", vrace = "Scourge", vlevel = 60,
		mapID = 2597, x = 0.1234, y = 0.5678, guild = guild, lifeHK = 999999, vcon = "T", vsex = 3, vguild = guild, alevel = 60 }
	local deep = { type = "D", seq = 99999, t = now, bucket = "w", kname = "Abcdefghijkl", kclass = "HUNTER", krace = "Scourge", kkind = "e",
		spell = "Morsure de loup", mapID = 2597, x = 0.1234, y = 0.5678, lifeHK = 999999, klevel = 60, kcon = "T", alive = 3600, via = "n", after = 10,
		otail = tail, oname = long, oclass = "HUNTER", orace = "Scourge", olevel = 60, ocon = "T", ksex = 3, kguild = guild, alevel = 60 }
	local function Bytes(record) return #("R^%s^%d^%s"):format(Tail(A.guid), 99999, R.Encode(record)) end
	check("the longest names there are: a kill and a death still go out live, whole", A.ns.Sync.FitsLive(99999, R.Encode(far))
		and A.ns.Sync.FitsLive(99999, R.Encode(deep)), ("%d and %d bytes"):format(Bytes(far), Bytes(deep)))
end
OwnLevel()

--------------------------------------------------------------------------------
section("Members on an older version: not a page asked more, no error, nothing of theirs moves")
--------------------------------------------------------------------------------

-- The released code of an older version in the guild, its journal and its
-- bounties going on. A line of levels is for it a death to its author's own
-- blow, which it counts nowhere: it must take it as it comes, keep it, pass
-- it on, and say nothing of it.
local function Older(tag)
	local release = Mock.Released(tag)
	check(("%s: its code is read from the history (git, GIT_DIR)"):format(tag), release ~= nil)
	if not release then return end
	local New, Old = Member("Iver Castell", "HUNTER"), Member("Juna Aldous", "MAGE", { addon = release })
	local Late = Member("Rolf Emmerich", "PRIEST", { addon = release })
	local Fresh = Member("Tilda Moreau", "WARLOCK")
	Old.version, Late.version = tag:sub(2), tag:sub(2)
	Guildmates(New, Old, Late, Fresh)
	New.login()
	Old.login()
	Late.login()
	advance(40)
	local foes = Crowd(6)
	Priced(New, foes[1], 5 * GOLD)
	Priced(Old, foes[2], 2 * GOLD)
	advance(5)
	Kills(Old, foes[1], nil)
	Kills(Old, foes[3], 41)
	DiesTo(Old, foes[4], nil)
	Kills(New, foes[3], 42)
	DiesTo(New, foes[5], nil)
	advance(140)
	local authors = { New.guid, Old.guid }
	local before, chat, received = Digest(Old, authors, true), #Old.chat, Old.counter("sync.recordReceived")
	local mark = Mark()
	for index, foe in ipairs(foes) do Meets(New, foe, 50 + index) end
	local wrote = Until(function() return #Lines(New) == 1 end, 120)
	advance(3)
	local line = Lines(New)[1]
	check(("%s: the line is taken live and kept as it was written"):format(tag), wrote and Old.ns.Db ~= nil
		and Old.counter("sync.recordReceived") == received + 1 and Old.db().authors[New.guid].head == line.seq
		and Old.db().authors[New.guid].log[line.seq] == line.text, tostring(line and line.text))
	local after = Digest(Old, authors, true)
	check(("%s: its counts, its lists, its feed, its bounties, its debts and the chain of HKs are the ones before"):format(tag), after == before,
		Differ(before, after))
	check(("%s: and its chat says nothing of it"):format(tag), #Old.chat == chat, Old.chat[#Old.chat])
	-- The next kill and the next death follow the line with no hole, and half an
	-- hour of hellos and inventories brings no request for a page.
	Kills(New, foes[6], nil)
	DiesTo(New, foes[4], nil)
	Kills(Old, foes[6], 44)
	advance(1800)
	local held, own = Journal(Old, New.guid), Journal(New)
	local same = #held == #own
	for index, entry in ipairs(own) do same = same and held[index] ~= nil and held[index].text == entry.text end
	check(("%s: half an hour later, the kill and the death after it in their place, and not one page asked by anyone"):format(tag), same
		and #Sent(mark, "Q") == 0 and Old.counter("sync.recordChainBroken") == 0 and Old.counter("sync.recordBad") == 0,
		("%d asked, %d of %d lines"):format(#Sent(mark, "Q"), #held, #own))
	check(("%s: both versions count the same kills and deaths"):format(tag), Digest(Old, authors, false, true) == Digest(New, authors, false, true),
		Differ(Digest(Old, authors, false, true), Digest(New, authors, false, true)))

	-- One of the same version, away all along, takes it by page.
	Late.logout()
	Late.saved = nil
	Late.login()
	-- Since 1.0.12 a line passed on counts for the bounties once its author, or
	-- two holders, said it: a moment more.
	Until(function()
		return #Journal(Late, New.guid) == #own and #Journal(Late, Old.guid) == #Journal(Old) and Digest(Late, authors) == Digest(Old, authors)
	end, 1800, 5)
	check(("%s: a member of that version who comes in takes it by page, and counts the same"):format(tag), Digest(Late, authors) == Digest(Old, authors)
		and Errors(Late) == 0, Differ(Digest(Late, authors), Digest(Old, authors)) or select(2, Errors(Late)))
	Late.logout()
	-- Its author gone, the older version alone passes it on: to one of this
	-- version, who reads the levels.
	New.logout()
	Fresh.login()
	Until(function() return #Journal(Fresh, New.guid) == #own end, 600)
	local right = true
	for index, foe in ipairs(foes) do right = right and Level(Fresh, foe) == 50 + index end
	check(("%s: passed on by that version alone, the line gives its levels to a newcomer of this one"):format(tag), right, tostring(Level(Fresh, foes[1])))
	check(("%s: no error on the way, for anyone"):format(tag), Errors(Old, Fresh) == 0, select(2, Errors(Old, Fresh)))
	-- It updates: the levels are in the journals it kept.
	Old.logout()
	local Updated = Mock.NewClient({ name = Old.name, guid = Old.guid, class = "MAGE", race = "Human", guild = GUILD, lifetime = Old.state.lifetime, rank = 3,
		battleTag = Old.state.battleTag, addon = Mock.ADDON, saved = Old.saved })
	Updated.version = "1.0.14"
	Updated.login()
	advance(5)
	right = true
	for index, foe in ipairs(foes) do right = right and Level(Updated, foe) == 50 + index end
	check(("%s: once updated it has them all, from the journals it kept"):format(tag), right and Errors(Updated) == 0, select(2, Errors(Updated)))

	-- The same play with a kind of its own for the line, which that version does
	-- not know: the hole it would leave, and the page asked for it. What the
	-- checks above would see if the line were not read as it comes.
	Guildmates(New, Old)
	New.login()
	Old.login()
	advance(160)
	mark = Mark()
	New.ns.Records.EncodeLevels = function(r) return ("L1;%d;%d"):format(r.seq, r.t) end
	for _, foe in ipairs(foes) do Meets(New, foe, 59) end
	local head = New.db().authors[New.guid].head
	Until(function() return New.db().authors[New.guid].head > head end, 400)
	advance(3)
	Kills(New, foes[6], nil)
	advance(60)
	check(("%s: a kind of line of its own would have made it ask for a page (the way not taken)"):format(tag), #Sent(mark, "Q", Old) > 0, #Sent(mark, "Q", Old))
end
for _, tag in ipairs({ "v1.0.13", "v1.0.12", "v1.0.11", "v1.0.10", "v1.0.9", "v1.0.8", "v1.0.7" }) do Older(tag) end

--------------------------------------------------------------------------------
section("Every view that shows an enemy with its class says its level, in both looks")
--------------------------------------------------------------------------------

local function Written(card, fragment)
	for _, text in ipairs(card and card.written or {}) do
		if type(text) == "string" and text:find(fragment, 1, true) then return true end
	end
	return false
end

-- The texts a row shows, its hidden ones left out.
local function RowSays(client, row, fragment)
	for _, region in ipairs(client.frames) do
		if region.kind == "FontString" and region.shown and type(region.text) == "string" and region.text:find(fragment, 1, true) then
			local parent = region.parent
			while parent do
				if parent == row then return true end
				parent = parent.parent
			end
		end
	end
	return false
end

local function Views(look)
	local A = Member("Edmund Sayer", "WARRIOR", look == "classic" and { saved = { settings = { look = "classic" } } } or nil)
	local B = Member("Faye Harrow", "ROGUE")
	Guildmates(A, B)
	A.login()
	B.login()
	advance(30)
	local killed, slayer, hidden, priced, old = Enemy("Garmok Redspear", "WARRIOR"), Enemy("Nezira Blackfern", "WARLOCK", "Scourge"),
		Enemy("Ulvak Stormcaller", "SHAMAN", "Tauren"), Enemy("Sazrin Hollowbone", "PRIEST", "Troll"), Enemy("Drenna Windlash", "HUNTER")
	Kills(A, killed, nil)
	DiesTo(A, slayer, nil)
	DiesTo(A, slayer, nil)
	DiesTo(A, hidden, nil)
	local pricedId, oldId = Priced(B, priced, 4 * GOLD), Priced(A, old, 3 * GOLD, 48)
	advance(140)
	local ns = A.ns
	local L, UI, Bounty = ns.L, ns.UI, ns.Bounty
	local savages = look ~= "classic"

	-- What the bounty form opens with, from an enemy's row: in the Savages look
	-- by the button of its card, in Classic by a click on the row.
	local function Form(view, enemy)
		local opens, target = UI.OpenBountyForm, nil
		UI.OpenBountyForm = function(given) target = given end
		if savages then
			local hunt = A.env.KilledBySavagesFrame.tabFrames.hunt
			hunt.list = view == hunt.killers and "killers" or "victims"
			hunt.selected, hunt.sheetClosed = { list = hunt.list, key = enemy.tail }, false
			UI.Refresh()
			for _, button in ipairs(A.env.KilledBySavagesFrame.sheet.pools.button) do
				if button:IsShown() and button.label.text == L.BOUNTY_POST then button:GetScript("OnClick")(button) end
			end
		else
			local _, row = RowOf(view, enemy)
			row:GetScript("OnClick")(row, "LeftButton")
		end
		UI.OpenBountyForm = opens
		return target
	end
	-- Every place at once: those that do not say this level, by name.
	local function Everywhere(level)
		local wrong = {}
		local function Say(label, right) if not right then wrong[#wrong + 1] = label end end
		local board = Board(A, "hunt")
		local hunt = board.tabFrames.hunt
		advance(1)
		for _, case in ipairs({ { hunt.victims, killed }, { hunt.killers, slayer }, { hunt.killers, hidden } }) do
			local view, enemy = case[1], case[2]
			local known = enemy ~= hidden and level or nil
			local data = RowOf(view, enemy)
			Say("the row of " .. enemy.name, data ~= nil and data.level == known
				and (not savages or data.subText == ns.Look.EnemyLine(enemy.race, enemy.class, known)))
			local target = Form(view, enemy)
			Say("the form opened from " .. enemy.name, target ~= nil and target.tail == enemy.tail and target.level == known)
			if savages then
				local class = ns.Look.ClassName(enemy.class)
				Say("the card of " .. enemy.name, known and Written(board.sheet, L.LOOK_CLASS_LEVEL:format(class, known)) or not known and Written(board.sheet, class)
					and not Written(board.sheet, class .. ","))
			end
		end
		-- The Me tab: under the name in the Savages look; Classic's boards there
		-- have no class and no level.
		local me = Board(A, "me").tabFrames.me
		advance(1)
		for _, case in ipairs({ { me.boards.victims, killed }, { me.boards.killers, slayer }, { me.boards.killers, hidden } }) do
			local enemy = case[2]
			local known = enemy ~= hidden and level or nil
			local data, row = RowOf(case[1], enemy)
			Say("the Me tab's row of " .. enemy.name, data ~= nil and data.level == known)
			if savages and row then
				Say("the Me tab's line of " .. enemy.name, known and RowSays(A, row, L.LOOK_LEVEL:format(known)) or not known and not RowSays(A, row, "Niveau"))
			end
		end
		-- The bounties: the list, the card or the detail, the form that edits mine.
		for _, case in ipairs({ { pricedId, priced, level }, { oldId, old, level and math.max(level, 48) or 48 } }) do
			local id, enemy, known = case[1], case[2], case[3]
			local bounties = Board(A, "bounties").tabFrames.bounties
			bounties.view = "open"
			UI.SelectBounty(id)
			advance(1)
			local data = RowOf(bounties.list, enemy)
			local class = ns.Look.ClassName(enemy.class)
			if savages then
				Say("the bounty's row of " .. enemy.name, data ~= nil and data.level == known and data.subText == ns.Look.EnemyLine(enemy.race, enemy.class, known))
				Say("the bounty's card of " .. enemy.name, known and Written(board.sheet, class .. ", " .. known) or not known and not Written(board.sheet, class .. ", "))
				if enemy == old then
					local opens, target = UI.OpenBountyForm, nil
					UI.OpenBountyForm = function(given) target = given end
					for _, button in ipairs(board.sheet.pools.button) do
						if button:IsShown() and button.label.text == L.LOOK_EDIT_BOUNTY then button:GetScript("OnClick")(button) end
					end
					UI.OpenBountyForm = opens
					Say("the form that edits the bounty of " .. enemy.name, target ~= nil and target.level == known)
				end
			else
				Say("the bounty's row of " .. enemy.name, data ~= nil and data.level == known and data.levelText == tostring(known or "?"))
				Say("the bounty's detail of " .. enemy.name, bounties.detail.title.text == L.BOUNTY_DETAIL_TITLE:format(enemy.name, tostring(known or "?")))
			end
			Say("the bounty of " .. enemy.name, Bounty.Level(Bounty.Get(id)) == known)
		end
		return #wrong == 0, table.concat(wrong, "; ")
	end

	local right, where = Everywhere(nil)
	check(("%s: no level known: the class alone on the Hunt and Me tabs, a question mark or the one the bounty was put with elsewhere"):format(look), right, where)
	-- Another member meets them all: the level of each comes in with its line.
	local function Seen(level)
		for _, enemy in ipairs({ killed, slayer, priced, old }) do Meets(B, enemy, level) end
		Until(function() return Level(A, killed) == level end, 500)
	end
	Seen(45)
	right, where = Everywhere(45)
	check(("%s: met at 45 by another member: every place says it, and the bounty put at 48 stays at 48"):format(look), right, where)
	Seen(53)
	right, where = Everywhere(53)
	check(("%s: met at 53: every place says it, the bounties put with no level or an older one too"):format(look), right, where)
	-- The line of a kill of before, in the guild's feed, keeps that day's level.
	local kept = true
	for _, line in ipairs(Journal(A)) do
		if line.record.type == "K" and line.record.vlevel ~= nil then kept = false end
	end
	check(("%s: the journal's kill keeps what the game showed that day"):format(look), kept)
	-- A price put now carries the level known, for the members who have not updated.
	local id = Priced(A, slayer, GOLD)
	local text
	for _, line in ipairs(Journal(A)) do
		if line.record.type == "O" and line.record.ttail == slayer.tail then text = line.record.tlevel end
	end
	check(("%s: a price put with no level on screen carries the one the guild knows"):format(look), id ~= nil and text == 53, tostring(text))
	check(("%s: no error on the way"):format(look), Errors(A, B) == 0, select(2, Errors(A, B)))
end
Views("savages")
Views("classic")

--------------------------------------------------------------------------------
section("A battleground's levels stay there: the game may raise a player's level in one")
--------------------------------------------------------------------------------

local function Battlegrounds()
	local A, B = Member("Greta Falk", "ROGUE"), Member("Osric Lund", "MAGE")
	Guildmates(A, B)
	A.login()
	B.login()
	advance(30)
	local known, unknown = Enemy("Rokhan Ashtusk", "WARRIOR", "Troll"), Enemy("Vexna Thornhoof", "DRUID", "Tauren")
	local there, after, outside = Enemy("Murgosh Fleshrend", "ROGUE"), Enemy("Kezrin Bleakmaw", "HUNTER"), Enemy("Oshka Dustwind", "SHAMAN")
	Kills(B, known, 54)
	DiesTo(B, unknown, nil)
	advance(10)
	-- A kill with the enemy no longer on screen: the level seen a moment before.
	local function Unseen(enemy)
		A.fire("PARTY_KILL", A.guid, enemy.guid)
		A.fire("UNIT_DIED", enemy.guid)
		GainHK(A)
		advance(5)
		local list = Journal(A)
		local record = list[#list].record
		return record.type == "K" and record.vtail == enemy.tail and record or {}
	end
	-- A price put on the enemy on screen, by the form.
	local function Put(enemy, level)
		Shows(enemy, level)
		A.state.target = enemy.guid
		A.ns.UI.OpenBountyForm(A.ns.UI.BountyTargetOf("target"))
		A.state.target = nil
		local id = A.ns.UI.SubmitBountyForm()
		local list = Journal(A)
		local record = list[#list].record
		return id ~= nil and record.type == "O" and record.ttail == enemy.tail and record or {}
	end
	A.state.bucket = "bg"
	Kills(A, known, 60)
	local kill = Journal(A)[#Journal(A)].record
	local dear, cheap = Put(known, 60), Put(unknown, 60)
	check("a price put there on the enemy on screen: the level the guild knows, none when it knows none", dear.type == "O" and dear.tlevel == 54
		and cheap.type == "O" and cheap.tlevel == nil, ("%s, %s"):format(tostring(dear.tlevel), tostring(cheap.tlevel)))
	Meets(A, there, 60)
	Meets(A, after, 60)
	advance(60)
	local inside = Unseen(there)
	A.state.bucket = "world"
	advance(60)
	local leaving = Unseen(after)
	Meets(A, outside, 47)
	advance(60)
	local seen = Unseen(outside)
	check("a level seen there a moment ago goes on the line of a kill there, on none outside; one seen outside does", inside.bucket == "b"
		and inside.vlevel == 60 and leaving.bucket == "w" and leaving.vlevel == nil and seen.vlevel == 47, ("%s, %s, %s"):format(tostring(inside.vlevel),
			tostring(leaving.vlevel), tostring(seen.vlevel)))
	-- The feed keeps that day's level on its line; the card it opens has the guild's.
	local board = Board(A, "guild")
	local feed, spec = board.tabFrames.guild, nil
	for _, item in ipairs(feed.view.scrollBox.rows) do
		local data = item.row and item.row.data
		if data and data.enemySpec.tail == known.tail and data.enemySpec.level == 60 then spec = data.enemySpec end
	end
	feed.card, feed.sheetClosed = spec and { kind = "enemy", spec = spec }, false
	A.ns.UI.Refresh()
	local class = A.ns.Look.ClassName(known.class)
	check("the card opened from the line of a kill there has the guild's level, not that line's", kill.bucket == "b" and kill.vlevel == 60 and spec ~= nil
		and Written(board.sheet, A.ns.L.LOOK_CLASS_LEVEL:format(class, 54)) and not Written(board.sheet, A.ns.L.LOOK_CLASS_LEVEL:format(class, 60)),
		table.concat(board.sheet.written or {}, " | "):sub(1, 200))
	advance(400)
	check("and nothing of it is ever the enemy's level, nor said to the guild", Level(A, known) == 54 and Level(B, known) == 54 and Level(A, unknown) == nil
		and Level(A, there) == nil and Level(A, after) == nil and Level(B, outside) == 47 and #Lines(A) == 0 and Waiting(A) == 0)
	-- Known by the battlegrounds alone, one killed there and one who killed
	-- there: met in the world, their level is news.
	local slayer = Enemy("Brukk Gorehide", "WARRIOR", "Tauren")
	B.state.bucket = "bg"
	DiesTo(B, slayer, 60)
	B.state.bucket = "world"
	advance(5)
	local before = Level(A, slayer)
	Meets(A, there, 50)
	Meets(A, slayer, 51)
	advance(2)
	check("one known by the battlegrounds alone, met in the world: its level is news", before == nil and Level(A, there) == 50 and Level(A, slayer) == 51,
		("%s, %s, %s"):format(tostring(before), tostring(Level(A, there)), tostring(Level(A, slayer))))
	check("no error on the way", Errors(A, B) == 0, select(2, Errors(A, B)))
end
Battlegrounds()

--------------------------------------------------------------------------------
section("The history: each line keeps the two levels of that moment, the cards and the prices show today's")
--------------------------------------------------------------------------------

-- The number written after a name, "Maud (40)" or a number alone; nil for none.
local function Figure(text)
	text = (text or ""):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")
	return tonumber(text:match("%((%d+)%)$") or text:match("^(%d+)$"))
end

-- A member's line about an enemy, as a board's history shows it: the level
-- written after each name, what the row holds and the row. Empty for none.
local function LineOf(feed, author, enemy, died)
	for _, item in ipairs(feed.view.scrollBox.rows) do
		local row = item.row
		local data = row and row.data
		if data and data.member == author.name and data.enemy == enemy.name and (data.event == feed.deathText) == (died == true) then
			local function Says(index)
				local cell = row.cells[index]
				if feed.savages then return Figure(cell.level.text) end
				return Figure(type(cell.text) == "table" and cell.text.text or cell.text)
			end
			return { member = Says(2), enemy = Says(4), data = data, row = row }
		end
	end
	return {}
end
local function Feed(client)
	local feed = Board(client, "guild").tabFrames.guild
	feed.deathText = client.ns.L.EVENT_DEATH
	return feed
end
local function Two(line) return ("%s and %s"):format(tostring(line.member), tostring(line.enemy)) end

-- What the chat said of an enemy since a mark, without its colours: the kill
-- feed goes to the main chat (Fed), and the alert of a kill keeps its levels.
local function Fed(client)
	client.db().settings.killfeedTab = false
	local told = {}
	client.ns.Hook("GuildKill", function(p) told.member, told.enemy = p.memberLevel, p.level end)
	return told
end
local function SaidOf(client, enemy, from)
	for index = #client.chat, from + 1, -1 do
		local text = client.chat[index]:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")
		if text:find(enemy.name, 1, true) then return text end
	end
	return ""
end

-- A click on a line of the history, on its enemy's name or on the member's.
local function Click(client, line, onEnemy)
	local cell = line.row.cells[4]
	local text = type(cell.text) == "table" and cell.text or cell
	text.GetLeft, text.GetRight = function() return 400 end, function() return 500 end
	line.row.GetEffectiveScale = function() return 1 end
	client.env.GetCursorPosition = function() return onEnemy and 450 or 120, 300 end
	line.row:GetScript("OnClick")(line.row, "LeftButton")
end

local function ThatMoment(look)
	local classic = look == "classic"
	local function Watcher(name, class) return Member(name, class, classic and { saved = { settings = { look = "classic" } } } or nil) end
	local A, B, C = Watcher("Hadley Penrose", "WARRIOR"), Watcher("Corwin Blythe", "PRIEST"), Watcher("Isolde Marsh", "MAGE")
	Guildmates(A, B, C)
	Reaches(A, 40)
	A.login()
	B.login()
	C.login()
	advance(30)
	C.logout()
	local prey, priced = Enemy("Gorrak Flintmaul", "WARRIOR"), Enemy("Sindri Palewhisper", "MAGE", "Scourge")
	local slayer, hidden = Enemy("Tarkan Gloomhoof", "DRUID", "Tauren"), Enemy("Zenda Nightfang", "ROGUE", "Troll")
	Kills(A, prey, 38)
	Kills(A, priced, 39)
	Kills(A, hidden, nil)
	DiesTo(A, slayer, 43)
	local id = Priced(B, priced, 3 * GOLD, 39)
	advance(200)
	-- Later the member has gained levels, and the enemies are met again.
	Reaches(A, 45)
	local enemies = { prey, priced, slayer, hidden }
	for _, enemy in ipairs(enemies) do Meets(B, enemy, 47) end
	local function AllKnow(client)
		for _, enemy in ipairs(enemies) do if Level(client, enemy) ~= 47 then return false end end
		return client.ns.Bounty.Get(id) ~= nil
	end
	Until(function() return AllKnow(A) end, 600)
	C.login()
	Until(function() return AllKnow(C) end, 900)
	advance(70)
	for _, case in ipairs({ { A, "the member's own board" }, { B, "one who was playing" }, { C, "one who was not" } }) do
		local client, who = case[1], case[2]
		local ns = client.ns
		local L, UI = ns.L, ns.UI
		local feed = Feed(client)
		local kill, dear, under, death = LineOf(feed, A, prey), LineOf(feed, A, priced), LineOf(feed, A, hidden), LineOf(feed, A, slayer, true)
		check(("%s, %s: the line of each kill and of the death keeps the member's level and its enemy's of that moment"):format(look, who), kill.member == 40
			and kill.enemy == 38 and dear.member == 40 and dear.enemy == 39 and death.member == 40 and death.enemy == 43,
			("%s; %s; %s"):format(Two(kill), Two(dear), Two(death)))
		check(("%s, %s: the enemy's level that day was hidden: its line says none, whatever is known since"):format(look, who), under.member == 40
			and under.enemy == nil and Level(client, hidden) == 47, Two(under))
		-- What the line opens shows today's.
		local opens, target = UI.OpenBountyForm, nil
		UI.OpenBountyForm = function(given) target = given end
		local right, member = true, nil
		for _, one in ipairs({ { kill, prey }, { death, slayer }, { under, hidden } }) do
			local line, enemy = one[1], one[2]
			target = nil
			Click(client, line, true)
			advance(1)
			local board = client.env.KilledBySavagesFrame
			if classic then
				local hunt = board.tabFrames.hunt
				local view = enemy == slayer and hunt.killers or hunt.victims
				local data, row = RowOf(view, enemy)
				if row then row:GetScript("OnClick")(row, "LeftButton") end
				right = right and UI.State().tab == "hunt" and data ~= nil and data.level == 47
			else
				for _, button in ipairs(board.sheet.pools.button) do
					if button:IsShown() and button.label.text == L.BOUNTY_POST then button:GetScript("OnClick")(button) end
				end
				right = right and Written(board.sheet, L.LOOK_CLASS_LEVEL:format(ns.Look.ClassName(enemy.class), 47))
					and not (line.enemy and Written(board.sheet, L.LOOK_CLASS_LEVEL:format(ns.Look.ClassName(enemy.class), line.enemy)))
			end
			right = right and target ~= nil and target.tail == enemy.tail and target.level == 47
			feed = Feed(client)
		end
		check(("%s, %s: the card a line opens and the price put from it have the enemy's level of today"):format(look, who), right,
			("%s at %s"):format(tostring(target and target.name), tostring(target and target.level)))
		UI.OpenBountyForm = opens
		Click(client, LineOf(feed, A, prey), false)
		advance(1)
		if classic then
			for _, item in ipairs(client.env.KilledBySavagesFrame.tabFrames.characters.view.scrollBox.rows) do
				if item.row and item.row.data and item.row.data.name == A.name then member = item.row.data.level end
			end
		else
			local info = ns.Stats.AuthorInfo(A.guid)
			member = Written(client.env.KilledBySavagesFrame.sheet,
				L.LOOK_CLASS_LEVEL:format(ns.Look.ClassRace(info.class, info.race, info.sex), 45)) and 45 or nil
		end
		check(("%s, %s: the member's card has its level of today"):format(look, who), member == 45, tostring(member))
		check(("%s, %s: and the price on the enemy killed that day has today's"):format(look, who), ns.Bounty.Level(ns.Bounty.Get(id)) == 47)
		kill, death = LineOf(Feed(client), A, prey), LineOf(Feed(client), A, slayer, true)
		check(("%s, %s: the lines have not moved for all that"):format(look, who), kill.member == 40 and kill.enemy == 38 and death.member == 40 and death.enemy == 43)
	end
	check(("%s: no error on the way"):format(look), Errors(A, B, C) == 0, select(2, Errors(A, B, C)))
end
ThatMoment("savages")
ThatMoment("classic")

-- A line is written a moment after what it tells: its author's level is the
-- one of what it tells.
local function WhenItHappens()
	local A, B = Member("Lorna Fairbank", "HUNTER"), Member("Quentin Ashby", "ROGUE")
	Guildmates(A, B)
	Reaches(A, 40)
	A.login()
	B.login()
	advance(30)
	local foes = Crowd(8)
	local function Last()
		local list = Journal(A)
		return list[#list].record, list[#list].text
	end
	Blow(A, foes[1], 38)
	Reaches(A, 41)
	advance(5)
	A.state.target = nil
	local record = Last()
	check("a level gained before the line of a kill is written: it says the one of the kill", record.type == "K" and record.vtail == foes[1].tail
		and record.alevel == 40, tostring(record.alevel))
	DiesTo(A, foes[2], 44, function() Reaches(A, 42) end)
	record = Last()
	check("the same for a death", record.type == "D" and record.ktail == foes[2].tail and record.alevel == 41, tostring(record.alevel))
	Blow(A, foes[3], 38)
	A.logout()
	Reaches(A, 43)
	A.login()
	advance(10)
	record = Last()
	check("and for a kill whose line a /reload put off", record.type == "K" and record.how == "unk" and record.alevel == 42, tostring(record.alevel))
	A.ns.Records.HoldOwn(true)
	Kills(A, foes[4], 39)
	Reaches(A, 44)
	A.ns.Records.ReleaseOwn()
	record = Last()
	check("and for one held back (a crash being repaired)", record.type == "K" and record.vtail == foes[4].tail and record.alevel == 43, tostring(record.alevel))

	-- What a member's line says at once: the chat's feed and the alerts, while
	-- the guild's list still has the level before.
	advance(130)
	B.ns.Identity.RequestRoster()
	advance(12)
	local known = B.ns.Stats.AuthorInfo(A.guid).level
	local told = Fed(B)
	Reaches(A, 45)
	local chat = #B.chat
	Kills(A, foes[5], 41)
	advance(3)
	local said = SaidOf(B, foes[5], chat)
	check("a kill told live: the chat's line and the alert say the level it was made at, not the list's", known == 44
		and B.ns.Stats.AuthorInfo(A.guid).level == 44 and told.member == 45 and said:find("Lorna Fairbank (45)", 1, true) ~= nil,
		("%s; %s"):format(tostring(told.member), said))

	-- A battleground hides the enemy's level, never the member's own.
	local st = A.state
	local out = { bucket = st.bucket, zone = st.zone, subzone = st.subzone, mapID = st.mapID }
	st.bucket, st.zone, st.subzone, st.mapID = "bg", "Vallée d'Alterac", "Pic de Dun Baldar", 1459
	st.secretIdentity, st.chatLocked = true, true
	A.fire("PLAYER_ENTERING_WORLD", false, false)
	GainHK(A)
	advance(5)
	record = Last()
	local there = record.type == "K" and record.how == "bg" and record.bucket == "b" and record.vtail == nil and record.vlevel == nil and record.alevel == 45
	st.recap, st.recapReadyAt = { { sourceName = foes[6].name, sourceGUID = foes[6].guid, sourceFlags = 0x548, spellName = "Morsure de serpent" } }, Mock.Now()
	A.fire("PLAYER_DEAD")
	advance(6)
	st.recap = nil
	record = Last()
	check("in a battleground a kill and a death say the member's level, and none for the enemy", there and record.type == "D" and record.bucket == "b"
		and record.kname == foes[6].name and record.klevel == nil and record.alevel == 45, ("%s, %s, %s"):format(tostring(there), tostring(record.klevel),
			tostring(record.alevel)))
	for key, value in pairs(out) do st[key] = value end
	st.secretIdentity, st.chatLocked = false, false
	A.fire("PLAYER_ENTERING_WORLD", false, false)
	advance(130)

	-- The game tells a level gained before its own count of it moves.
	A.fire("PLAYER_LEVEL_UP", 46)
	A.fire("PLAYER_GUILD_UPDATE", "player")
	Kills(A, foes[8], 40)
	record = Last()
	check("a level just gained is not lost to a client that still says the one before", record.vtail == foes[8].tail and record.alevel == 46,
		tostring(record.alevel))

	-- A client that does not say the level, or not yet, and an imported kill:
	-- none.
	local text
	local silent = true
	for _, value in ipairs({ A.ns.Util.SECRET, 0 }) do
		A.ns.Identity.me.level = value
		Kills(A, foes[7], 40)
		record, text = Last()
		silent = silent and record.type == "K" and record.vtail == foes[7].tail and record.alevel == nil and select(2, text:gsub(";", "")) < 19
	end
	A.ns.Identity.Refresh()
	A.ns.Records.AppendOwn({ type = "K", t = Mock.Server() - 86400, backfill = true, bucket = "w", how = "kb", vtail = foes[7].tail, vname = foes[7].name,
		vclass = foes[7].class, vrace = foes[7].race, vlevel = 33, lifeHK = record.lifeHK }, "import")
	record, text = Last()
	check("a level the client hides is none, and an imported kill says none", silent and record.backfill == true and record.alevel == nil
		and select(2, text:gsub(";", "")) == 16, text)
	local same, theirs = true, Journal(B, A.guid)
	for index, line in ipairs(Journal(A)) do
		if line.record.backfill ~= true then same = same and theirs[index] ~= nil and theirs[index].text == line.text end
	end
	check("another member holds every line as it was written", same, ("%d of %d"):format(#theirs, #Journal(A)))
	check("no error on the way", Errors(A, B) == 0, select(2, Errors(A, B)))
end
WhenItHappens()

--------------------------------------------------------------------------------
section("A line that does not say its author's level: the one known only when it was surely that one")
--------------------------------------------------------------------------------

local function NotSaid(look)
	local release = Mock.Released("v1.0.13")
	check(("%s: the code of v1.0.13 is read from the history (git, GIT_DIR)"):format(look), release ~= nil)
	if not release then return end
	local Old = Member("Barnaby Quill", "HUNTER", { addon = release })
	local A = Member("Sylvie Norcross", "PALADIN", look == "classic" and { saved = { settings = { look = "classic" } } } or nil)
	Old.version = "1.0.13"
	Guildmates(A, Old)
	Reaches(Old, 40)
	Old.login()
	advance(30)
	local foes = Crowd(8)
	Kills(Old, foes[1], 35)
	DiesTo(Old, foes[2], 44)
	advance(60)
	A.login()
	advance(90)
	local feed = Feed(A)
	advance(70)
	local kill, death = LineOf(feed, Old, foes[1]), LineOf(feed, Old, foes[2], true)
	check(("%s: lines of before this client first saw the member at its level: none on them, the enemy's of that day stays"):format(look),
		kill.data ~= nil and kill.member == nil and kill.enemy == 35 and death.data ~= nil and death.member == nil and death.enemy == 44,
		("%s; %s"):format(Two(kill), Two(death)))

	-- From here the guild's list comes when the test says so.
	local function Hold() A.env.C_GuildInfo.GuildRoster = function() end end
	local function List(outdated)
		A.fire("GUILD_ROSTER_UPDATE", outdated)
		advance(12)
	end
	Hold()
	List(false)
	local told, chat = Fed(A), #A.chat
	local asked, again = 0, A.ns.UI.QueueRefresh
	A.ns.UI.QueueRefresh = function()
		asked = asked + 1
		return again()
	end
	Kills(Old, foes[3], 36)
	advance(20)
	local at = LineOf(feed, Old, foes[3])
	check(("%s: told live, its line in the chat and its alert say the level the list gives"):format(look), told.member == 40 and told.enemy == 36
		and SaidOf(A, foes[3], chat):find("Barnaby Quill (40)", 1, true) ~= nil, ("%s; %s"):format(tostring(told.member), SaidOf(A, foes[3], chat)))
	List(true)
	local still, before = LineOf(feed, Old, foes[3]), asked
	List(false)
	local sure = LineOf(feed, Old, foes[3])
	check(("%s: a kill at 40 by one known at 40: its line says it once a list of the guild come after it says 40 too, with no click"):format(look),
		at.data ~= nil and at.member == nil and still.member == nil and sure.member == 40 and sure.enemy == 36,
		("%s, %s, %s"):format(tostring(at.member), tostring(still.member), tostring(sure.member)))
	local fresh = Mock.Server()
	List(false)
	List(true)
	check(("%s: each list is waited for while a line has no answer, and no more after it"):format(look), before == 1 and asked == 2, ("%d then %d"):format(before, asked))
	chat = #A.chat
	A.slash("debug")
	local dated = false
	for index = chat + 1, #A.chat do
		if A.chat[index]:find("as the server's list of " .. A.ns.Util.Stamp(fresh, true), 1, true) then dated = true end
	end
	check(("%s: the debug command says when the last list from the server came, not one out of date"):format(look), dated)

	-- It gains a level, then kills; the next list is one of before.
	local info = A.env.GetGuildRosterInfo
	A.env.GetGuildRosterInfo = function(index)
		local values = { info(index) }
		if values[17] == Old.guid then values[4] = 40 end
		return unpack(values, 1, 17)
	end
	Reaches(Old, 41)
	Kills(Old, foes[4], 36)
	advance(2)
	List(true)
	local stale = LineOf(feed, Old, foes[4])
	A.env.GetGuildRosterInfo = info
	List(false)
	local first, second = LineOf(feed, Old, foes[3]), LineOf(feed, Old, foes[4])
	check(("%s: a level gained before its next kill: that line never says 40, the one before never 41"):format(look), stale.data ~= nil and stale.member == nil
		and second.data ~= nil and second.member == nil and first.data ~= nil and first.member == nil and first.enemy == 36,
		("%s, %s, %s"):format(tostring(stale.member), tostring(second.member), tostring(first.member)))
	Kills(Old, foes[5], 37)
	DiesTo(Old, foes[6], 43)
	List(false)
	local third, fourth = LineOf(feed, Old, foes[5]), LineOf(feed, Old, foes[6], true)
	check(("%s: the kill and the death after it say 41"):format(look), third.member == 41 and third.enemy == 37 and fourth.member == 41 and fourth.enemy == 43,
		("%s; %s"):format(Two(third), Two(fourth)))

	-- A night later, another session: since when is kept.
	A.logout()
	advance(30)
	Kills(Old, foes[7], 38)
	advance(7200)
	A.login()
	advance(60)
	feed = Feed(A)
	local fifth = Until(function() return LineOf(feed, Old, foes[7]).member == 41 end, 400) and LineOf(feed, Old, foes[7]) or {}
	check(("%s: in another session, the line of a kill made while away too, the member at the same level before and after"):format(look), fifth.member == 41
		and LineOf(feed, Old, foes[5]).member == 41 and LineOf(feed, Old, foes[4]).member == nil and LineOf(feed, Old, foes[3]).member == nil
		and LineOf(feed, Old, foes[1]).member == nil, tostring(fifth.member))

	-- Gone from the guild, nothing says its level any more.
	Hold()
	Mock.SetGuildRoster({ { guid = A.guid, rank = 0 } })
	List(false)
	advance(2)
	local gone = LineOf(feed, Old, foes[5])
	check(("%s: one who left the guild: its lines stay, with no level that is not sure"):format(look), gone.data ~= nil and gone.member == nil and gone.enemy == 37,
		Two(gone))

	-- The same member once it has this version: its own lines say it.
	Guildmates(A, Old)
	local New = Mock.NewClient({ name = Old.name, guid = Old.guid, class = "HUNTER", race = "Human", guild = GUILD, lifetime = Old.state.lifetime, rank = 3,
		battleTag = Old.state.battleTag, addon = Mock.ADDON, saved = Old.saved })
	New.version = "1.0.14"
	Mock.players[New.guid].level = 41
	A.login()
	New.login()
	advance(60)
	Kills(New, foes[8], 39)
	Reaches(New, 42)
	advance(90)
	feed = Feed(A)
	advance(70)
	local own = LineOf(feed, New, foes[8])
	check(("%s: once it has this version, its line says the level itself, whatever the list says since"):format(look), own.member == 41 and own.enemy == 39
		and LineOf(feed, New, foes[5]).member == nil, Two(own))
	check(("%s: no error on the way"):format(look), Errors(A, Old, New) == 0, select(2, Errors(A, Old, New)))
end
NotSaid("savages")
NotSaid("classic")

Mock.finish()
