-- Headless test of the animations of 1.0.7: the player's moments worked out
-- from the journals (Core/Moments.lua), the alerts engine (UI/Alerts.lua)
-- and what each moment draws (UI/AlertViews.lua), against the fake Forever
-- client. Run from the repo root with LuaJIT (Lua 5.1, like the game):
--
--   luajit tests/alerts_harness.lua
--
-- The fake client plays no animation (AnimationGroup:Play does nothing) and
-- keeps no attribute of a frame: what each alert shows and the macros of the
-- protected buttons are read from the alerts' own state. Names and the
-- guild are fictional.

local Mock = dofile("tests/forever_mock.lua")

local check, section, advance = Mock.check, Mock.section, Mock.advance
local Guid = Mock.Guid

local GUILD = "Ashen Wardens"
local GOLD = 10000

--------------------------------------------------------------------------------
-- The cast
--------------------------------------------------------------------------------

local MEMBERS = {
	{ guid = Guid(602), name = "Tamsin Corvel", class = "MAGE", race = "Human", sex = 3 },
	{ guid = Guid(603), name = "Bertrand Ossaine", class = "WARRIOR", race = "Dwarf", sex = 2 },
	{ guid = Guid(604), name = "Ilse Varrow", class = "PRIEST", race = "NightElf", sex = 3 },
	{ guid = Guid(605), name = "Corentin Daumal", class = "ROGUE", race = "Gnome", sex = 2 },
}
local ENEMIES = {
	{ guid = Guid(701), name = "Durgash Vellmaw", class = "WARRIOR", race = "Orc", sex = 2 },
	{ guid = Guid(702), name = "Sarnai Lowtide", class = "SHAMAN", race = "Troll", sex = 3 },
	{ guid = Guid(703), name = "Krolk Ashmantle", class = "DRUID", race = "Tauren", sex = 2 },
	{ guid = Guid(704), name = "Velith Duskmourn", class = "MAGE", race = "Scourge", sex = 2 },
	{ guid = Guid(705), name = "Ozruk Stonefang", class = "ROGUE", race = "Orc", sex = 2 },
	{ guid = Guid(706), name = "Teshka Brightfur", class = "HUNTER", race = "Tauren", sex = 3 },
	{ guid = Guid(707), name = "Grashnak Ironjaw", class = "WARLOCK", race = "Orc", sex = 2 },
}
for _, member in ipairs(MEMBERS) do
	Mock.AddPlayer(member.guid, { name = member.name, class = member.class, race = member.race, faction = "Alliance", guild = GUILD, sex = member.sex })
end
for _, enemy in ipairs(ENEMIES) do
	Mock.AddPlayer(enemy.guid, { name = enemy.name, class = enemy.class, race = enemy.race, faction = "Horde", sex = enemy.sex })
end

local Me = Mock.NewClient({
	name = "Maelis Brandcourt", guid = Guid(601), class = "HUNTER", race = "Human", guild = GUILD, lifetime = 50, rank = 0,
	battleTag = "Maelis#4410", addon = Mock.ADDON,
})
local Podium = Mock.NewClient({
	name = "Aubrey Kestrel", guid = Guid(611), class = "PALADIN", race = "Human", guild = GUILD, lifetime = 20, rank = 3,
	battleTag = "Aubrey#7731", addon = Mock.ADDON,
})
local roster = { { guid = Me.guid, rank = 0 }, { guid = Podium.guid, rank = 3 } }
for _, member in ipairs(MEMBERS) do roster[#roster + 1] = { guid = member.guid, rank = 3 } end
Mock.SetGuildRoster(roster)

local function Tail(guid) return guid:match("^Player%-(.+)$") end

-- One kill of the client's own, as Detect writes it.
local function Kill(client, enemy, how, t, extra)
	client.state.lifetime = client.state.lifetime + 1
	local record = {
		type = "K", t = t or Mock.Server(), bucket = "w", how = how or "kb", vtail = Tail(enemy.guid), vname = enemy.name,
		vclass = enemy.class, vrace = enemy.race, vlevel = 58, vcon = "F", vsex = enemy.sex, mapID = 1424, x = 0.45, y = 0.62,
		guild = GUILD, lifeHK = client.state.lifetime,
	}
	for key, value in pairs(extra or {}) do record[key] = value end
	client.db().characters[client.guid].lifeHK = client.state.lifetime
	return client.ns.Records.AppendOwn(record, extra and extra.source or nil)
end

-- One death of the client's own to an enemy player, a few seconds after the
-- last one: two deaths to one killer within 3 s are one death (Stats).
local lastDeath = 0
local function Death(client, enemy)
	local t = math.max(Mock.Server(), lastDeath + 5)
	lastDeath = t
	return client.ns.Records.AppendOwn({
		type = "D", t = t, bucket = "w", ktail = Tail(enemy.guid), kname = enemy.name, kclass = enemy.class,
		krace = enemy.race, kkind = "p", mapID = 1424, x = 0.4, y = 0.6, lifeHK = client.state.lifetime,
	})
end

-- A kill of another member's, come in by the sync.
local stored = {}
local function StoreKill(client, member, enemy, t)
	local ns = client.ns
	stored[client] = stored[client] or {}
	local seq = (stored[client][member.guid] or 0) + 1
	stored[client][member.guid] = seq
	local record = {
		type = "K", seq = seq, t = t or Mock.Server() - 3600, bucket = "w", how = "kb", vtail = Tail(enemy.guid), vname = enemy.name,
		vclass = enemy.class, vrace = enemy.race, vlevel = 55, mapID = 1424, x = 0.3, y = 0.4, guild = GUILD, lifeHK = 100 + seq,
	}
	local text = ns.Records.Encode(record)
	ns.Records.Store(member.guid, seq, text, "author")
	ns.Fire("RecordStored", member.guid, seq, ns.Records.Decode(text), text, false)
end

-- The events of the moments a client fired, in order.
local function Listen(client)
	local heard = {}
	for _, name in ipairs({ "OwnKill", "KillSpree", "NemesisKill", "FavoritePreyKill", "PodiumEnter", "PodiumLeave", "GuildKill" }) do
		client.ns.Hook(name, function(p) heard[#heard + 1] = { name = name, p = p } end)
	end
	return heard
end

local function Since(heard, from, name)
	local list = {}
	for index = from + 1, #heard do
		if not name or heard[index].name == name then list[#list + 1] = heard[index].p end
	end
	return list
end

local function Said(client, fragment, from)
	for index = (from or 0) + 1, #client.chat do
		if client.chat[index]:find(fragment, 1, true) then return true end
	end
	return false
end

--------------------------------------------------------------------------------
section("Moments: my kills, sprees, nemesis, favourite prey")
--------------------------------------------------------------------------------

Me.login()
local ns, L = Me.ns, Me.ns.L                -- the strings are the same at every login
local heard = Listen(Me)
advance(2)
check("the roster is known", ns.Identity.RosterKnown())
local E = ENEMIES

local mark = #heard
Kill(Me, E[1], "kb")
local kill = Since(heard, mark, "OwnKill")[1]
check("my killing blow in the world is an OwnKill", kill ~= nil and kill.blow == true and kill.how == "kb" and kill.name == E[1].name
	and kill.tail == Tail(E[1].guid) and kill.race == "Orc" and kill.sex == 2)
check("with the score between us, after the kill", kill and kill.kills == 1 and kill.deaths == 0, kill and kill.kills)
check("with its zone and the size of my group", kill and kill.zone == "Contreforts de Hautebrande" and kill.groupSize == 0)
check("the first kill reaches no tier", kill and kill.tier == nil and kill.count == 1 and #Since(heard, mark, "KillSpree") == 0)

mark = #heard
Kill(Me, E[2], "ast")
kill = Since(heard, mark, "OwnKill")[1]
check("an assist is an OwnKill without the killing blow", kill ~= nil and kill.blow == false and kill.count == 2)

-- A spree: world kills since my last death.
local fodder = {}
for index = 1, 30 do
	fodder[index] = { guid = ("Player-1234-0000F%03X"):format(index), name = "Fodder " .. index, class = "WARRIOR", race = "Orc", sex = 2 }
end
mark = #heard
for index = 1, 18 do Kill(Me, fodder[index], "kb") end
local tiers = {}
for _, spree in ipairs(Since(heard, mark, "KillSpree")) do tiers[#tiers + 1] = spree.count .. ":" .. spree.tier end
check("sprees at 3, 5, 7, 10, 15 and 20 kills: Curée to Sauvage, then every 5", table.concat(tiers, ",") == "3:1,5:2,7:3,10:4,15:5,20:5",
	table.concat(tiers, ","))
local reached = 0
for _, p in ipairs(Since(heard, mark, "OwnKill")) do
	if p.tier then reached = reached + 1 end
end
check("the kill that reaches a tier says so", reached == 6, reached)
check("the spree count is the journal's", ns.Moments.Spree() == 20 and ns.Moments.CountSpree() == 20, ns.Moments.Spree())
check("tiers: 3, 5, 7, 10, 15, then every 5, none between",
	ns.Moments.Tier(3) == 1 and ns.Moments.Tier(4) == nil and ns.Moments.Tier(10) == 4 and ns.Moments.Tier(15) == 5
	and ns.Moments.Tier(17) == nil and ns.Moments.Tier(25) == 5 and ns.Moments.Tier(30) == 5)

-- A death ends it.
Death(Me, E[3])
mark = #heard
Kill(Me, fodder[19], "kb")
Kill(Me, fodder[20], "kb")
check("a death ends the spree", ns.Moments.Spree() == 2 and #Since(heard, mark, "KillSpree") == 0, ns.Moments.Spree())
Kill(Me, fodder[21], "kb")
check("and a new one starts again from the death", Since(heard, mark, "KillSpree")[1] and Since(heard, mark, "KillSpree")[1].count == 3)

-- What is not a live world kill of mine.
mark = #heard
local spreeBefore = ns.Moments.Spree()
Kill(Me, fodder[22], "bg", nil, { bucket = "b", vtail = false, vname = false })
check("a battleground kill is no moment and no part of a spree", #Since(heard, mark) == 0 and ns.Moments.Spree() == spreeBefore)
Kill(Me, fodder[23], "kb", nil, { source = "import" })
check("a kill put in by the import is no moment", #Since(heard, mark) == 0)
Kill(Me, fodder[24], "kb", Mock.Server() - 900)
check("a kill written long after it happened counts, but is no news", #Since(heard, mark) == 0)
ns.Records.AppendOwn({ type = "K", t = Mock.Server(), bucket = "w", how = "kb", vtail = Tail(fodder[25].guid), vname = fodder[25].name,
	lifeHK = Me.state.lifetime, backfill = true })
check("a backfilled kill is no moment", #Since(heard, mark) == 0)
check("the spree is counted again from the journal after an import", ns.Moments.Spree() == ns.Moments.CountSpree(), ns.Moments.Spree())

-- The nemesis: the enemy who killed me most, three times at least.
Death(Me, E[5])
Death(Me, E[5])
mark = #heard
Kill(Me, E[5], "kb")
check("two deaths to an enemy do not make it my nemesis", #Since(heard, mark, "NemesisKill") == 0)
Death(Me, E[5])
mark = #heard
Kill(Me, E[5], "kb")
local nemesis = Since(heard, mark, "NemesisKill")[1]
check("killing the enemy who killed me most, 3 times, is a nemesis kill", nemesis ~= nil and nemesis.name == E[5].name
	and nemesis.deaths == 3 and nemesis.killsBefore == 1 and nemesis.kills == 2, nemesis and nemesis.kills)
check("and its kill says so", Since(heard, mark, "OwnKill")[1] and Since(heard, mark, "OwnKill")[1].nemesis == true)
for _ = 1, 4 do Death(Me, E[6]) end
mark = #heard
Kill(Me, E[5], "kb")
check("an enemy who killed me more takes the place", #Since(heard, mark, "NemesisKill") == 0)
Kill(Me, E[6], "kb")
nemesis = Since(heard, mark, "NemesisKill")[1]
check("the new nemesis falls", nemesis ~= nil and nemesis.name == E[6].name and nemesis.deaths == 4 and nemesis.sex == 3)

-- The favourite prey: the enemy I killed most, five times at least.
mark = #heard
for _ = 1, 4 do Kill(Me, E[7], "kb") end
check("four kills do not make a favourite prey", #Since(heard, mark, "FavoritePreyKill") == 0)
Kill(Me, E[7], "ast")
local prey = Since(heard, mark, "FavoritePreyKill")[1]
check("the fifth kill of the enemy I killed most is my favourite prey", prey ~= nil and prey.name == E[7].name and prey.count == 5)
Kill(Me, E[7], "kb")
prey = Since(heard, mark, "FavoritePreyKill")[2]
check("and each kill after it, counted", prey ~= nil and prey.count == 6 and Since(heard, mark, "OwnKill")[6].prey == true)

-- Since 1.0.10 they are those of the week by default, as the board's card
-- shows them; the setting rivalPeriod says "all" for all time, "both" for
-- either, all time first. Last week, one enemy killed me five times and I
-- killed another nine times: of all time, they lead.
do
	local Prefs = ns.Prefs
	local OLD_NEM = { guid = Guid(720), name = "Morvash Gloomtusk", class = "ROGUE", race = "Orc", sex = 2 }
	local OLD_PREY = { guid = Guid(721), name = "Ishka Pale", class = "PRIEST", race = "Troll", sex = 3 }
	for _, enemy in ipairs({ OLD_NEM, OLD_PREY }) do
		Mock.AddPlayer(enemy.guid, { name = enemy.name, class = enemy.class, race = enemy.race, faction = "Horde", sex = enemy.sex })
	end
	local lastWeek = Mock.Server() - 8 * 86400
	for index = 1, 5 do
		ns.Records.AppendOwn({ type = "D", t = lastWeek + index * 60, bucket = "w", ktail = Tail(OLD_NEM.guid), kname = OLD_NEM.name,
			kclass = OLD_NEM.class, krace = OLD_NEM.race, kkind = "p", mapID = 1424, x = 0.4, y = 0.6, lifeHK = Me.state.lifetime })
	end
	for index = 1, 9 do Kill(Me, OLD_PREY, "kb", lastWeek + 1000 + index * 60) end
	local function Heard(name, from, nth) return Since(heard, from, name)[nth or 1] end
	check("the nemesis and the favourite prey are the week's by default", Prefs.Get("rivalPeriod") == "week"
		and ns.Moments.RivalPeriod() == "week")
	mark = #heard
	Kill(Me, E[6], "kb")
	nemesis = Heard("NemesisKill", mark)
	check("by the week, the enemy who killed me most this week is my nemesis, though another did more last week",
		nemesis ~= nil and nemesis.name == E[6].name and nemesis.week == true and nemesis.deaths == 4 and nemesis.kills == 2
		and nemesis.killsBefore == 1, nemesis and nemesis.deaths)
	mark = #heard
	Kill(Me, E[7], "kb")
	prey = Heard("FavoritePreyKill", mark)
	check("and the enemy I killed most this week my favourite prey", prey ~= nil and prey.name == E[7].name and prey.week == true
		and prey.count == 7, prey and prey.count)
	mark = #heard
	Kill(Me, OLD_NEM, "kb")
	Kill(Me, OLD_PREY, "kb")
	check("last week's leaders are nothing this week", Heard("NemesisKill", mark) == nil and Heard("FavoritePreyKill", mark) == nil)
	-- This week too, hours apart: four deaths to an enemy in a battleground
	-- and five to a pet nobody named; neither counts, as of all time.
	local function Died(hoursAgo, fields)
		local record = { type = "D", t = Mock.Server() - hoursAgo * 3600, bucket = "w", kkind = "p", mapID = 1424, x = 0.4, y = 0.6,
			lifeHK = Me.state.lifetime }
		for key, value in pairs(fields) do record[key] = value end
		ns.Records.AppendOwn(record)
	end
	for index = 1, 4 do
		Died(index, { bucket = "b", ktail = Tail(E[2].guid), kname = E[2].name, kclass = E[2].class, krace = E[2].race })
	end
	for index = 1, 5 do Died(index + 0.5, { kkind = "e", kname = "Cat" }) end
	mark = #heard
	Kill(Me, E[2], "kb")
	Kill(Me, E[6], "kb")
	nemesis = Heard("NemesisKill", mark)
	check("deaths in a battleground or to a nameless pet make no nemesis of the week", nemesis ~= nil and nemesis.name == E[6].name
		and Heard("NemesisKill", mark, 2) == nil, nemesis and nemesis.name)
	for _ = 1, 7 do Kill(Me, E[1], "kb", nil, { bucket = "b" }) end
	mark = #heard
	Kill(Me, E[1], "kb")
	check("nor kills in a battleground a prey of the week: no battleground kill of it counts", Heard("FavoritePreyKill", mark) == nil)

	Prefs.Set("rivalPeriod", "all")
	mark = #heard
	Kill(Me, E[6], "kb")
	Kill(Me, E[7], "kb")
	check("of all time, this week's leaders are not", Heard("NemesisKill", mark) == nil and Heard("FavoritePreyKill", mark) == nil)
	mark = #heard
	Kill(Me, OLD_NEM, "kb")
	Kill(Me, OLD_PREY, "kb")
	nemesis, prey = Heard("NemesisKill", mark), Heard("FavoritePreyKill", mark)
	check("of all time, last week's leaders are, with their whole score", nemesis ~= nil and nemesis.name == OLD_NEM.name
		and nemesis.week == nil and nemesis.deaths == 5 and nemesis.kills == 2 and prey ~= nil and prey.name == OLD_PREY.name
		and prey.week == nil and prey.count == 11, prey and prey.count)

	Prefs.Set("rivalPeriod", "both")
	mark = #heard
	Kill(Me, E[6], "kb")
	Kill(Me, OLD_NEM, "kb")
	local week, always = Heard("NemesisKill", mark), Heard("NemesisKill", mark, 2)
	check("with both, the week's nemesis and the one of all time", week ~= nil and week.name == E[6].name and week.week == true
		and always ~= nil and always.name == OLD_NEM.name and always.week == nil)
	mark = #heard
	Kill(Me, E[7], "kb")
	Kill(Me, OLD_PREY, "kb")
	week, always = Heard("FavoritePreyKill", mark), Heard("FavoritePreyKill", mark, 2)
	check("and the week's favourite prey and the one of all time", week ~= nil and week.name == E[7].name and week.week == true
		and week.count == 9 and always ~= nil and always.name == OLD_PREY.name and always.week == nil and always.count == 12)
	-- Leading both ways: all time first, its whole score. One who killed me
	-- twice last week and five times this week, hours apart; the prey of the
	-- week caught up with the one of all time.
	local BOTH = { guid = Guid(722), name = "Grenna Saltmire", class = "SHAMAN", race = "Orc", sex = 3 }
	Mock.AddPlayer(BOTH.guid, { name = BOTH.name, class = BOTH.class, race = BOTH.race, faction = "Horde", sex = BOTH.sex })
	local bothFields = { ktail = Tail(BOTH.guid), kname = BOTH.name, kclass = BOTH.class, krace = BOTH.race }
	for index = 1, 2 do Died(8 * 24 + index, bothFields) end
	for index = 1, 5 do Died(index + 0.25, bothFields) end
	mark = #heard
	Kill(Me, BOTH, "kb")
	nemesis = Heard("NemesisKill", mark)
	check("with both, a nemesis of the week and of all time is all time's, with its whole score", nemesis ~= nil
		and nemesis.name == BOTH.name and nemesis.week == nil and nemesis.deaths == 7, nemesis and nemesis.deaths)
	mark = #heard
	for _ = 1, 3 do Kill(Me, E[7], "kb") end
	prey = Heard("FavoritePreyKill", mark, 3)
	check("and a prey of the week that ties the one of all time is all time's", Heard("FavoritePreyKill", mark).week == true
		and prey ~= nil and prey.name == E[7].name and prey.week == nil and prey.count == 12, prey and prey.count)
	-- E[6] leads again both ways, as the checks after this block expect.
	for index = 1, 3 do Died(index + 0.75, { ktail = Tail(E[6].guid), kname = E[6].name, kclass = E[6].class, krace = E[6].race }) end
	Prefs.Set("rivalPeriod", "never")
	check("a period it does not know reads as the week", ns.Moments.RivalPeriod() == "week")
	Prefs.Set("rivalPeriod", nil)
end

-- The minima (1.0.10): 3 deaths and 5 kills by default, else the player's
-- settings nemesisMin and preyMin, of the week as of all time. E[6] leads
-- the week's deaths with 7, E[7] its kills with 12.
do
	local Prefs, Moments = ns.Prefs, ns.Moments
	check("a nemesis from 3 deaths and a prey from 5 kills by default", Moments.NemesisMin() == 3 and Moments.PreyMin() == 5
		and Prefs.Get("nemesisMin") == 3 and Prefs.Get("preyMin") == 5)
	Prefs.Set("nemesisMin", 10)
	Prefs.Set("preyMin", 20)
	mark = #heard
	Kill(Me, E[6], "kb")
	Kill(Me, E[7], "kb")
	check("leaders of the week under the minima are no nemesis and no prey", #Since(heard, mark, "NemesisKill") == 0
		and #Since(heard, mark, "FavoritePreyKill") == 0)
	Prefs.Set("nemesisMin", 7)
	Prefs.Set("preyMin", 10)
	mark = #heard
	Kill(Me, E[6], "kb")
	Kill(Me, E[7], "kb")
	nemesis, prey = Since(heard, mark, "NemesisKill")[1], Since(heard, mark, "FavoritePreyKill")[1]
	check("at the minima, they are", nemesis ~= nil and nemesis.name == E[6].name and nemesis.deaths == 7 and prey ~= nil
		and prey.name == E[7].name and prey.count == 14, prey and prey.count)
	Prefs.Set("rivalPeriod", "all")
	Prefs.Set("nemesisMin", 10)
	Prefs.Set("preyMin", 20)
	mark = #heard
	Kill(Me, E[6], "kb")
	Kill(Me, E[7], "kb")
	check("of all time, the minima hold too", #Since(heard, mark, "NemesisKill") == 0 and #Since(heard, mark, "FavoritePreyKill") == 0)
	Prefs.Set("nemesisMin", "ten")
	Prefs.Set("preyMin", 0)
	check("a minimum that is no whole number from 1 to 100 reads as the default", Moments.NemesisMin() == 3 and Moments.PreyMin() == 5)
	mark = #heard
	Kill(Me, E[6], "kb")
	Kill(Me, E[7], "kb")
	check("and of all time the leaders are again", #Since(heard, mark, "NemesisKill") == 1 and #Since(heard, mark, "FavoritePreyKill") == 1)
	for _, key in ipairs({ "rivalPeriod", "nemesisMin", "preyMin" }) do Prefs.Set(key, nil) end
end

-- In a raid.
Me.state.group = { kind = "raid", members = {} }
for index = 1, 8 do Me.state.group.members[index] = { guid = Guid(800 + index), subgroup = 1 } end
mark = #heard
Kill(Me, E[1], "ast")
kill = Since(heard, mark, "OwnKill")[1]
check("a kill in a group says its size", kill and kill.groupSize == 8 and kill.blow == false)
Me.state.group = nil

-- After a reload, the spree comes from the journal.
local spreeNow = ns.Moments.Spree()
Me.logout()
Me.login()
ns = Me.ns
advance(2)
check("after a reload the spree is read from the journal", ns.Moments.Spree() == spreeNow, ns.Moments.Spree())

--------------------------------------------------------------------------------
section("Moments: the podium of the week")
--------------------------------------------------------------------------------

Me.logout()
do
	local P = Podium
	P.login()
	local pns = P.ns
	local pheard = Listen(P)
	advance(70)
	local M = MEMBERS
	-- The week so far: 8, 6 and 4 kills.
	for index = 1, 8 do StoreKill(P, M[1], fodder[index]) end
	for index = 1, 6 do StoreKill(P, M[2], fodder[index]) end
	for index = 1, 4 do StoreKill(P, M[3], fodder[index]) end
	advance(2)
	local start = #pheard
	for index = 1, 3 do Kill(P, fodder[index], "kb") end
	advance(2)
	local mine = pns.Moments.Standing()
	check("three kills: 4th of the week, off the podium, no event", mine and mine.rank == 4 and #Since(pheard, start, "PodiumEnter") == 0,
		mine and mine.rank)
	Kill(P, fodder[4], "kb")
	Kill(P, fodder[5], "kb")
	advance(2)
	local enter = Since(pheard, start, "PodiumEnter")[1]
	check("five kills: on the podium, 3rd, past the one with 4", enter ~= nil and enter.old == 4 and enter.place == 3
		and #enter.passed == 1 and enter.passed[1] == M[3].name, enter and enter.place)
	-- Two minutes later, 2nd: within ten minutes of the last, no event.
	advance(120)
	start = #pheard
	Kill(P, fodder[6], "kb")
	Kill(P, fodder[7], "kb")
	advance(2)
	mine = pns.Moments.Standing()
	check("climbing to 2nd within ten minutes of the last podium event: nothing", mine.rank == 2 and #Since(pheard, start) == 3,
		#Since(pheard, start))
	-- Ten minutes on, two members pass: off the podium.
	advance(600)
	start = #pheard
	for index = 9, 11 do StoreKill(P, M[2], fodder[index]) end
	for index = 5, 9 do StoreKill(P, M[3], fodder[index]) end
	advance(2)
	local leave = Since(pheard, start, "PodiumLeave")[1]
	check("pushed out of the first three: off the podium", leave ~= nil and leave.old == 2 and leave.place == 4, leave and leave.place)
	check("with who passed me and what I miss to come back", leave and (leave.by == M[2].name or leave.by == M[3].name) and leave.missing == 2,
		leave and tostring(leave.by) .. " " .. tostring(leave.missing))
	-- The weekly reset: everyone back to nothing, no event.
	advance(700)
	start = #pheard
	P.db().weekAnchor = Mock.Server()
	pns.Stats.Invalidate()
	advance(2)
	check("nothing at the weekly reset", #Since(pheard, start, "PodiumLeave") == 0 and #Since(pheard, start, "PodiumEnter") == 0)
	-- The minute after login takes note only.
	P.logout()
	P.login()
	pns = P.ns
	pheard = Listen(P)
	advance(2)
	for index = 10, 14 do Kill(P, fodder[index], "kb") end
	advance(2)
	check("what changes the minute after login is only noted", #Since(pheard, 0, "PodiumEnter") == 0 and #Since(pheard, 0, "PodiumLeave") == 0)
	-- Looked at when the minute is over, not before: the journals'
	-- aggregates are made a slice at a time meanwhile.
	local early = pns.Moments.Podium()
	advance(62)
	check("the podium is looked at once that minute is over, and only then", early == nil and pns.Moments.Podium() ~= nil
		and pns.Moments.Podium().place == 1 and #Since(pheard, 0, "PodiumEnter") == 0, pns.Moments.Podium() and pns.Moments.Podium().place)

	-- A journal whose scores went (a purge, a page that cannot be put in its
	-- place): the look waits until they are made again, a hundred lines a
	-- frame, instead of reading it whole in one frame (1.0.14). What it had
	-- to tell is told all the same, and it never waits for ever. A frame is a
	-- hundredth of a second here: the fake clock runs what has no delay in
	-- the same instant.
	local long, old = M[4].guid, Mock.Server() - 40 * 86400
	for seq = 1, 900 do
		local foe = fodder[seq % #fodder + 1]
		pns.Records.Store(long, seq, pns.Records.Encode({ type = "K", seq = seq, t = old + seq * 60, bucket = "w", how = "kb", vtail = Tail(foe.guid),
			vname = foe.name, vclass = foe.class, vrace = foe.race, mapID = 1424, x = 0.3, y = 0.4, lifeHK = seq }), "author")
	end
	pns.Fire("JournalChanged", long)
	local whole, each, after = 0, pns.Records.Each, P.env.C_Timer.After
	advance(700)
	pns.Records.Each = function(guid, ...)
		if guid == long then whole = whole + 1 end
		return each(guid, ...)
	end
	P.env.C_Timer.After = function(delay, fn) return after(delay == 0 and 0.01 or delay, fn) end
	start = #pheard
	for index = 1, 3 do
		for foe = 1, 6 do StoreKill(P, M[index], fodder[foe], Mock.Server()) end
	end
	pns.Fire("JournalChanged", long)
	local pushedAt = Mock.Now()
	local told = Mock.advanceUntil(function() return #Since(pheard, start, "PodiumLeave") == 1 end, 10, 0.05)
	check("a long journal's scores gone as I am pushed out: told once they are made again, within three seconds, the journal never read in one go",
		told and Mock.Now() - pushedAt <= 3 and whole == 0 and P.counter("moments.podiumWaited") == 0,
		("%s, %.2f s, %d read whole"):format(tostring(told), Mock.Now() - pushedAt, whole))

	-- Gone again at every frame: half a minute, then it looks.
	advance(700)
	start = #pheard
	Kill(P, fodder[1], "kb")
	Kill(P, fodder[2], "kb")
	local climbedAt, toldAt = Mock.Now(), nil
	while Mock.Now() - climbedAt < 50 do
		pns.Fire("JournalChanged", long)
		advance(0.05)
		if not toldAt and #Since(pheard, start, "PodiumEnter") == 1 then toldAt = Mock.Now() end
	end
	local took = (toldAt or 0) - climbedAt
	check("gone again and again as I climb back: told after half a minute all the same, and the next look waits its own half minute", toldAt ~= nil
		and took >= 30 and took <= 33 and P.counter("moments.podiumWaited") == 1 and #Since(pheard, start, "PodiumEnter") == 1,
		("%.2f s, %d looks that waited"):format(took, P.counter("moments.podiumWaited")))

	-- Another guild while it waits: the minute that follows takes note, then
	-- the look waits as a first one.
	advance(5)
	local function Goes(seconds)
		local from = Mock.Now()
		while Mock.Now() - from < seconds do
			pns.Fire("JournalChanged", long)
			advance(0.05)
		end
	end
	Goes(10)
	pns.Fire("GuildChanged")
	local unknown = pns.Moments.Podium() == nil
	whole = 0
	Goes(70)
	local stillWaits = pns.Moments.Podium() == nil and whole == 0
	local noted = Mock.advanceUntil(function() return pns.Moments.Podium() ~= nil end, 10, 0.05)
	check("another guild while it waits: the first look after that minute waits for the scores too", unknown and stillWaits and noted and whole == 0
		and P.counter("moments.podiumWaited") == 1, ("%s %s %s, %d read whole"):format(tostring(unknown), tostring(stillWaits), tostring(noted), whole))
	pns.Records.Each, P.env.C_Timer.After = each, after
	P.logout()
end
Me.login()
ns = Me.ns
heard = Listen(Me)
advance(2)

--------------------------------------------------------------------------------
section("Moments: the other members' kills")
--------------------------------------------------------------------------------

do
	local start = #heard
	StoreKill(Me, MEMBERS[1], E[3], Mock.Server())
	local guildKill = Since(heard, start, "GuildKill")[1]
	check("another member's kill as it comes is a GuildKill", guildKill ~= nil and guildKill.member == MEMBERS[1].name
		and guildKill.name == E[3].name and guildKill.memberClass == "MAGE")
	StoreKill(Me, MEMBERS[1], E[4], Mock.Server() - 3600)
	check("an old one, come with a page, is not", #Since(heard, start, "GuildKill") == 1)
	check("its animation is off by default: no card", ns.Alerts.Current().sides == 0)
	ns.Prefs.Set("animGuild", true)
	StoreKill(Me, MEMBERS[2], E[4], Mock.Server())
	check("turned on, a card on the side", ns.Alerts.Current().sides == 1)
	local view = ns.AlertViews.Peek("kill")
	check("(the side card is no banner)", view == nil or not view.shown)
	advance(5)
	check("the card goes after 4 s", ns.Alerts.Current().sides == 0)
	ns.Prefs.Set("animGuild", nil)
end

--------------------------------------------------------------------------------
section("The centre banner: one at a time, by priority")
--------------------------------------------------------------------------------

local A = ns.Alerts
local function Kind(family)
	local shown = A.Current()[family]
	return shown and shown.kind or nil
end
local function Texts(family)
	local shown = A.Current()[family]
	return shown and shown.texts or {}
end
local function Waiting(family)
	return table.concat(A.Waiting()[family], ",")
end
local function Click(kind, action)
	local view = ns.AlertViews.Peek(kind)
	local button = view and view.buttons[action]
	if button and button.scripts.OnClick then button.scripts.OnClick(button) end
end
-- Every banner and band done, every window and claim card answered.
local function Drain()
	for _ = 1, 60 do
		local current = A.Current()
		if current.window then Click(current.window.kind, current.window.kind == "join" and "refuse" or (current.window.kind == "plates" and "no" or "later")) end
		if current.claim then Click("claim", "later") end
		local waiting = A.Waiting()
		if not current.banner and not current.band and not current.window and not current.claim and #waiting.banner == 0
			and #waiting.band == 0 and #waiting.window == 0 and #waiting.claim == 0 then
			break
		end
		advance(1)
	end
	advance(1)
end

ns.Prefs.Set("animOwn", true)
Drain()
local P1 = { name = E[1].name, tail = Tail(E[1].guid), race = "Orc", sex = 2, class = "WARRIOR", blow = true, kills = 3, deaths = 1, zone = "Zone A" }
local function Victim(index, extra)
	local enemy = E[index]
	local p = { name = enemy.name, tail = Tail(enemy.guid), race = enemy.race, sex = enemy.sex, class = enemy.class, blow = true, kills = 1,
		deaths = 0, zone = "Zone A" }
	for key, value in pairs(extra or {}) do p[key] = value end
	return p
end

-- Faces: the game's race portrait of the right sex.
Me.state.atlases = { ["raceicon128-troll-female"] = true, ["raceicon128-troll-male"] = true, ["raceicon-undead-male"] = true }
local Views = ns.AlertViews
check("the portrait of a race and a sex", Views.RaceAtlas("Troll", 3) == "raceicon128-troll-female"
	and Views.RaceAtlas("Troll", 2) == "raceicon128-troll-male")
check("an undead's, under the client's other name", Views.RaceAtlas("Scourge", 2) == "raceicon-undead-male")
check("none known: nothing", Views.RaceAtlas("Gnome", 2) == nil)
A.QueueKill(Victim(2))
advance(0)
check("the kill's face is the victim's", ns.AlertViews.Peek("kill").face.kbsShows == "raceicon128-troll-female")
Drain()
Me.state.atlases = nil

A.Banner("kill", { firstAt = Mock.Now(), victims = { P1 } })
A.Banner("prey", { name = E[7].name, race = "Orc", sex = 2, count = 6 })
A.Banner("nemesis", { name = E[6].name, race = "Tauren", sex = 3, kills = 2, killsBefore = 1, deaths = 4 })
advance(0)
check("the most important banner of those at once shows first", Kind("banner") == "nemesis" and Waiting("banner") == "prey,kill",
	tostring(Kind("banner")) .. " / " .. Waiting("banner"))
check("one at a time", A.Current().banner ~= nil and #A.Waiting().banner == 2)
check("the nemesis's score turns", Texts("banner").before == "Elle menait 1 - 4" and Texts("banner").after == "Elle mène 2 - 4"
	and Texts("banner").title == L.ALERT_NEMESIS, Texts("banner").before)
advance(2.8)
check("2.8 s in full view, then it fades", Kind("banner") == "nemesis")
advance(0.46)
check("then nothing for 0.3 s", Kind("banner") == nil)
advance(0.3)
check("then the next one", Kind("banner") == "prey" and Texts("banner").line == "Ta proie favorite, pour la 6e fois", Texts("banner").line)
-- The teddy's head, driven frame by frame: on its neck, then after the cut
-- it falls, bounces and rolls away, turning about its own middle.
local preyView = ns.AlertViews.Peek("prey")
local preyHead = preyView and preyView.head
local preyDrive = preyView and preyView.drives and preyView.drives[1]
local preyCourse = preyHead and preyHead.kbsCourse
check("the prey's head starts on its neck", preyCourse and preyCourse.k == 0 and preyCourse.x == 0 and preyCourse.y == 0
	and preyCourse.turn == 0)
local function PreyFrames(seconds)
	for _ = 1, math.floor(seconds / 0.02 + 0.5) do
		local step = preyDrive.frame.scripts.OnUpdate
		if step then step(preyDrive.frame, 0.02) end
	end
end
PreyFrames(0.9)
preyCourse = preyHead.kbsCourse
check("cut, it falls and already turns", preyCourse.k > 0.3 and preyCourse.y < -60 and preyCourse.turn < -100, preyCourse.k)
PreyFrames(1)
preyCourse = preyHead.kbsCourse
check("then lies on its side, 130 to the right, turned 320 degrees, still", preyCourse.k == 1 and preyCourse.x == 130
	and preyCourse.y == -74 and preyCourse.turn == -320 and preyDrive.frame.scripts.OnUpdate == nil)
Drain()
check("at rest, where its course ends", preyHead.kbsCourse.k == 1)

-- Of the week, by the setting (1.0.10): the nemesis's score and the prey's
-- count are the week's, and the banners say so; the moments' events bring
-- the week to them.
ns.Fire("NemesisKill", { name = E[6].name, race = "Tauren", sex = 3, kills = 2, killsBefore = 1, deaths = 4, week = true })
advance(0)
check("the week's nemesis: its score is the week's, said so", Kind("banner") == "nemesis" and A.Current().banner.data.week == true
	and Texts("banner").before == "Cette semaine, elle menait 1 - 4" and Texts("banner").after == "Elle mène 2 - 4", Texts("banner").before)
Drain()
ns.Fire("FavoritePreyKill", { name = E[7].name, race = "Orc", sex = 2, count = 6, week = true })
advance(0)
check("the week's favourite prey: its count is the week's, said so", Kind("banner") == "prey"
	and Texts("banner").line == "Ta proie favorite de la semaine, pour la 6e fois", Texts("banner").line)
Drain()

-- More than three waiting: the least important go.
A.Banner("kill", { firstAt = Mock.Now(), victims = { P1 } })
A.Banner("prey", { name = E[7].name, count = 6 })
A.Banner("spree", { count = 5, tier = 2 })
A.Banner("nemesis", { name = E[6].name, kills = 2, killsBefore = 1, deaths = 4 })
A.Banner("bountyWon", { name = E[1].name, total = 50 * GOLD, share = 25 * GOLD, others = {}, people = { "x" }, mode = "1", t = Mock.Server() })
advance(0)
check("five at once: the head taken first, three wait, the kill is dropped", Kind("banner") == "bountyWon"
	and Waiting("banner") == "nemesis,spree,prey", Waiting("banner"))
Drain()

-- Kills within 2 s make one banner.
A.QueueKill(Victim(1))
advance(1)
A.QueueKill(Victim(2))
check("two kills within 2 s: one banner", Kind("banner") == "kill" and #A.Waiting().banner == 0)
check("that names both", Texts("banner").title == "2 ennemis tués" and Texts("banner").line == "Durgash et Sarnai",
	tostring(Texts("banner").title) .. " / " .. tostring(Texts("banner").line))
advance(1.5)
A.QueueKill(Victim(3))
check("a kill 2.5 s after the first has a banner of its own", Waiting("banner") == "kill")
Drain()
A.Banner("nemesis", { name = E[6].name, kills = 2, killsBefore = 1, deaths = 4 })
advance(0)
A.QueueKill(Victim(4))
advance(0.5)
A.QueueKill(Victim(5))
advance(0.5)
A.QueueKill(Victim(1))
check("kills waiting merge too", Waiting("banner") == "kill")
advance(4)
check("three kills in a second: one banner for the three", Kind("banner") == "kill" and Texts("banner").title == "3 ennemis tués"
	and Texts("banner").line == "Velith, Ozruk et Durgash", tostring(Texts("banner").line))
Drain()

-- A single kill reads like the mockup.
A.QueueKill(Victim(1, { kills = 3, deaths = 1 }))
advance(0)
check("a killing blow: the name, the score and the zone", Texts("banner").title == E[1].name and Texts("banner").line == "Coup fatal, tu mènes 3 - 1"
	and Texts("banner").zone == "Zone A", Texts("banner").line)
Drain()
A.QueueKill(Victim(2, { blow = false, kills = 1, deaths = 3 }))
advance(0)
check("an assist, behind on the score", Texts("banner").line == "Assistance, elle mène 1 - 3", Texts("banner").line)
Drain()

-- In a raid, only killing blows.
check("an assist in a group of 6 or more has no banner", A.QueueKill(Victim(3, { blow = false, groupSize = 6 })) == false)
check("a killing blow there has one", A.QueueKill(Victim(3, { blow = true, groupSize = 10 })) == true)
Drain()
Me.state.group = { kind = "raid", members = {} }
for index = 1, 10 do Me.state.group.members[index] = { guid = Guid(820 + index), subgroup = 2 } end
Kill(Me, E[3], "ast")
advance(0)
check("my assist in a raid: no banner, from the journal", Kind("banner") == nil and #A.Waiting().banner == 0)
Kill(Me, E[3], "kb")
advance(0)
check("my killing blow in a raid: its banner", Kind("banner") == "kill")
Me.state.group = nil
Drain()

-- A spree, the nemesis, the favourite prey take the kill's place.
check("sprees are off by default", ns.Prefs.Get("animSpree") == false)
for index = 1, 3 do
	Kill(Me, fodder[index], "kb")
	Death(Me, E[4])
end
Kill(Me, fodder[26], "kb")
Kill(Me, fodder[27], "kb")
Drain()
local before = ns.Moments.Spree()
Kill(Me, fodder[28], "kb")
advance(0)
check("a kill reaching a spree tier while sprees are off keeps its banner", before == 2 and Kind("banner") == "kill"
	and #A.Waiting().banner == 0, before)
Drain()
Death(Me, E[4])
ns.Prefs.Set("animSpree", true)
Kill(Me, fodder[26], "kb")
Kill(Me, fodder[27], "kb")
Drain()
Kill(Me, fodder[28], "kb")
advance(0)
check("with sprees on, the spree's banner takes the kill's place", Kind("banner") == "spree" and #A.Waiting().banner == 0
	and Texts("banner").title == "CURÉE" and Texts("banner").line == "3 kills sans mourir, la série continue", Texts("banner").title)
Drain()
ns.Prefs.Set("animSpree", nil)
Kill(Me, E[6], "kb")
advance(0)
check("my nemesis's banner takes its kill's place", Kind("banner") == "nemesis" and #A.Waiting().banner == 0)
Drain()

-- A kill waiting gives way to the head taken of the same enemy.
A.Banner("nemesis", { name = E[6].name, kills = 3, killsBefore = 2, deaths = 4 })
advance(0)
A.QueueKill(Victim(1))
check("a kill waits", Waiting("banner") == "kill")
local function Claim(extra)
	local claim = {
		key = Tail(Me.guid) .. "." .. tostring(math.random(100000)), t = Mock.Server(), number = 1, level = "witnessed",
		hunter = Tail(Me.guid), hunterOrFirst = Tail(Me.guid),
		beneficiaries = { { tail = Tail(Me.guid), how = "kb", hunter = true }, { tail = Tail(MEMBERS[1].guid), how = "ast", hunter = false } },
		pot = { [Tail(MEMBERS[2].guid)] = 30 * GOLD, [Tail(MEMBERS[3].guid)] = 20 * GOLD },
		owed = {},
		bounty = { id = "b1", target = Tail(E[1].guid), name = E[1].name, class = E[1].class, race = E[1].race, sex = E[1].sex,
			copper = 30 * GOLD, mode = "1", max = 1, poster = Tail(MEMBERS[2].guid) },
	}
	for key, value in pairs(extra or {}) do claim[key] = value end
	return claim
end
ns.Prefs.Set("bountyProof", false)
ns.Fire("BountyKill", Claim(), { tail = Tail(Me.guid), how = "kb", hunter = true })
check("the kill of a head taken gives way to its banner", Waiting("banner") == "bountyWon", Waiting("banner"))
Drain()

-- Settings.
ns.Prefs.Set("animOwn", false)
Kill(Me, E[2], "kb")
advance(0)
check("my moments off: no banner of my kill", Kind("banner") == nil)
ns.Prefs.Set("animOwn", true)

-- Sounds: the game's, one per animation, all off with one setting.
Me.env.SOUNDKIT.UI_PERSONAL_LOOT_BANNER = 50893
Me.env.SOUNDKIT.RAID_WARNING = 8959
A.lastSound = nil
A.QueueKill(Victim(1))
advance(0)
check("a kill plays its sound", A.lastSound == "UI_PERSONAL_LOOT_BANNER", A.lastSound)
Drain()
ns.Prefs.Set("animSounds", false)
A.lastSound = nil
A.QueueKill(Victim(1))
advance(0)
check("sounds off: none", A.lastSound == nil and Kind("banner") == "kill")
ns.Prefs.Set("animSounds", nil)
Drain()


--------------------------------------------------------------------------------
section("Fights: banners pass, windows wait, protected buttons")
--------------------------------------------------------------------------------

local function Fight(on)
	Me.state.combat = on
	Me.fire(on and "PLAYER_REGEN_DISABLED" or "PLAYER_REGEN_ENABLED")
end

Fight(true)
A.QueueKill(Victim(1))
advance(0)
check("a banner passes during a fight", Kind("banner") == "kill")
Drain()
ns.Prefs.Set("animInCombat", false)
A.QueueKill(Victim(1))
advance(1)
check("not with the option off: it waits", Kind("banner") == nil and Waiting("banner") == "kill")
Fight(false)
advance(0)
check("and comes after the fight", Kind("banner") == "kill")
ns.Prefs.Set("animInCombat", nil)
Drain()

-- A head in sight: the band and its Cibler, set up out of combat.
local bounty = { id = "b2", target = Tail(E[1].guid), name = E[1].name, class = "WARRIOR", race = "Orc", sex = 2, copper = 50 * GOLD,
	pot = { [Tail(MEMBERS[2].guid)] = 50 * GOLD }, mode = "k", max = 5 }
ns.Fire("BountyNear", { bounty = bounty, unit = "target", how = "target", level = 58, con = "D", sex = 2, name = E[1].name,
	class = "WARRIOR", race = "Orc" })
check("a head in sight: the band at the top", Kind("band") == "near" and Texts("band").title == "Tête mise à prix en vue")
check("its name, level and bounty", Texts("band").line:find(E[1].name, 1, true) == 1 and Texts("band").line:find("50 po à chaque kill", 1, true) ~= nil,
	Texts("band").line)
local target = A.Secure("target")
check("its Cibler is the game's protected button, with the macro of its name", target and target.shown
	and target.macro == "/cleartarget\n/targetexact Durgash Vellmaw" and target.family == "band", target and target.macro)
check("the band's own button stays hidden under it", Texts("band").button == "secure")
local press = target.frame.scripts.PostClick
press(target.frame, "LeftButton", true)
check("pressed: the band stays until the button is released (the macro may run on the release)", Kind("band") == "near"
	and A.Secure("target").shown)
advance(8.1)
check("8 s, then the band goes and the button with it", Kind("band") == nil and not A.Secure("target").shown)

-- A name unfit for a macro: no button.
local bad = {}
for key, value in pairs(bounty) do bad[key] = value end
bad.target = "1234-0000BAD1"
ns.Fire("BountyNear", { bounty = bad, unit = "target", how = "target", name = "Durgash\n/run Logout()", race = "Orc" })
check("a name that is not letters, spaces, apostrophes, hyphens: no protected button", Kind("band") == "near" and not A.Secure("target").shown
	and Texts("band").button == nil)
check("names checked", A.SafeName("Zul'kesh Lamevive") and A.SafeName("Élodie Brûlée") and A.SafeName("Anne-Lise Dor")
	and not A.SafeName("Bob|cff") and not A.SafeName("Bob  Two") and not A.SafeName(" Bob") and not A.SafeName("Bob/run")
	and not A.SafeName("Bob×Two") and not A.SafeName(""))
Drain()

-- A Cyrillic name (1.0.10, made up): the band's line draws it with the
-- Cyrillic file (the client's face has none of its letters), the title
-- keeps the display face, and the Cibler button targets it.
local cyrillic = {}
for key, value in pairs(bounty) do cyrillic[key] = value end
cyrillic.target, cyrillic.name = "1234-0000C1A1", "Мирон Пеплов"
ns.Fire("BountyNear", { bounty = cyrillic, unit = "target", how = "target", level = 58, name = cyrillic.name, race = "Scourge" })
local nearView = ns.AlertViews.Peek("near")
check("a Cyrillic name on a band: its line whole, in the Cyrillic file", Kind("band") == "near"
	and Texts("band").line:find(cyrillic.name, 1, true) == 1 and nearView.line.font.path == ns.Theme.FACES.plain.russian
	and nearView.title.font.path == ns.Theme.FACES.display.roman, nearView.line.font and nearView.line.font.path)
check("its Cibler targets it", A.Secure("target") and A.Secure("target").shown
	and A.Secure("target").macro == "/cleartarget\n/targetexact Мирон Пеплов", A.Secure("target") and A.Secure("target").macro)
check("Cyrillic letters are fit for a macro, other scripts not yet", A.SafeName("Мирон Пеплов") and A.SafeName("Ёлка Щукина")
	and not A.SafeName("늑대") and not A.SafeName("Мирон\nПеплов"))
Drain()

-- In a fight: no band, it waits for the end of the fight, ten seconds at
-- most for a head in sight (it may be gone).
Fight(true)
ns.Fire("BountyNear", { bounty = bounty, unit = "target", how = "target", level = 58, name = E[1].name, race = "Orc" })
check("a head in sight during a fight: no band, it waits", Kind("band") == nil and Waiting("band") == "near")
Fight(false)
advance(0.4)
check("the fight over, it comes with its Cibler", Kind("band") == "near" and A.Secure("target").shown,
	tostring(Kind("band")) .. " / " .. Waiting("band") .. " / " .. tostring(Kind("banner")) .. " / " .. tostring(A.Secure("target").shown))
Drain()
Fight(true)
ns.Fire("BountyNear", { bounty = bounty, unit = "target", how = "target", level = 58, name = E[1].name, race = "Orc" })
advance(11)
Fight(false)
advance(0.4)
check("after a longer fight, nothing", Kind("band") == nil and Waiting("band") == "")
Drain()

-- Set up before the fight, it stays through it, and its band too.
ns.Fire("BountyNear", { bounty = bounty, unit = "target", how = "target", level = 58, name = E[1].name, race = "Orc" })
check("set up out of combat", A.Secure("target").shown)
Fight(true)
advance(9)
check("a fight cannot hide the protected button: its band stays past its 8 s", Kind("band") == "near" and A.Secure("target").shown
	and A.Current().band.closing == true)
ns.Fire("BountyInZone", { bounty = bounty, signal = { how = "seen", by = Tail(MEMBERS[1].guid), byName = MEMBERS[1].name,
	t = Mock.Server() - 60, mapID = 1424, x = 0.45, y = 0.62 } })
check("a lighter word on the head the band shows says nothing more: dropped", Kind("band") == "near" and Waiting("band") == "")
local other = { id = "b3", target = Tail(E[2].guid), name = E[2].name, class = "SHAMAN", race = "Troll", sex = 3, copper = 50 * GOLD,
	pot = { [Tail(MEMBERS[2].guid)] = 50 * GOLD }, mode = "1", max = 1 }
ns.Fire("BountyInZone", { bounty = other, signal = { how = "seen", by = Tail(MEMBERS[1].guid), byName = MEMBERS[1].name,
	t = Mock.Server() - 60, mapID = 1424, x = 0.45, y = 0.62 } })
check("another head's band waits behind it", Kind("band") == "near" and Waiting("band") == "zone")
Fight(false)
advance(0)
check("the fight over, both go", not A.Secure("target").shown and Kind("band") == nil)
advance(0.4)
check("and the next band comes", Kind("band") == "zone" and Texts("band").title == "Sarnai Lowtide est dans ta zone"
	and Texts("band").line == "Tamsin Corvel l'a vue il y a 1 min, en 45, 62. Prime de 50 po.", Texts("band").line)
Drain()

-- A word that waits its turn says its age when it shows (1.0.11): 1 min
-- when it came, 2 min when it shows.
ns.Fire("BountyNear", { bounty = bounty, unit = "target", how = "target", level = 58, name = E[1].name, race = "Orc" })
Fight(true)
advance(1)
ns.Fire("BountyInZone", { bounty = other, signal = { how = "seen", by = Tail(MEMBERS[1].guid), byName = MEMBERS[1].name,
	t = Mock.Server() - 110, mapID = 1424, x = 0.45, y = 0.62 } })
advance(12)
Fight(false)
advance(0.5)
check("a word that waited out a fight says its age when it shows, not when it came", Kind("band") == "zone"
	and Texts("band").line == "Tamsin Corvel l'a vue il y a 2 min, en 45, 62. Prime de 50 po.", Texts("band").line)
Drain()

-- Clicked out of combat, Cibler closes its band on the release.
ns.Fire("BountyNear", { bounty = bounty, unit = "target", how = "target", level = 58, name = E[1].name, race = "Orc" })
press(target.frame, "LeftButton", false)
check("Cibler released: its band goes, the button with it", Kind("band") == nil and not A.Secure("target").shown)
Drain()

-- Clicked in a fight, Cibler closes its band once the fight ends.
ns.Fire("BountyNear", { bounty = bounty, unit = "target", how = "target", level = 58, name = E[1].name, race = "Orc" })
Fight(true)
press(target.frame, "LeftButton", false)
check("Cibler clicked during a fight: the band waits for its end", Kind("band") == "near" and A.Current().band.closing == true)
Fight(false)
advance(0)
check("then goes", Kind("band") == nil and not A.Secure("target").shown)
Drain()

-- A more urgent band takes the place of a lighter one.
ns.Fire("BountyInZone", { bounty = bounty, signal = { how = "killedUs", by = Tail(MEMBERS[3].guid), byName = MEMBERS[3].name,
	victim = MEMBERS[3].name, t = Mock.Server() - 120, mapID = 1424, x = 0.45, y = 0.62 } })
check("in your zone: who it killed, when, where", Texts("band").line == "Il a tué Ilse Varrow il y a 2 min, en 45, 62. Prime de 50 po.",
	Texts("band").line)
ns.Fire("BountyNear", { bounty = bounty, unit = "target", how = "target", level = 58, name = E[1].name, race = "Orc" })
check("a head in sight replaces a zone band", Kind("band") == "near")
Drain()

-- A banner and a band never show together: the banner may cover the band's
-- place. The band waits for the banner; a banner sends the band away.
A.QueueKill(Victim(1))
advance(0)
ns.Fire("BountyInZone", { bounty = other, signal = { how = "seen", by = Tail(MEMBERS[1].guid), byName = MEMBERS[1].name,
	t = Mock.Server() - 60, mapID = 1424, x = 0.45, y = 0.62 } })
check("a band waits while a banner shows", Kind("banner") == "kill" and Kind("band") == nil and Waiting("band") == "zone")
Mock.advanceUntil(function() return Kind("banner") == nil end, 10, 0.1)
advance(0.4)
check("and comes once the banner is done", Kind("banner") == nil and Kind("band") == "zone")
A.QueueKill(Victim(2))
advance(0)
check("a banner sends the band shown away", Kind("banner") == "kill" and Kind("band") == nil)
Drain()

-- A banner on its way, a band asked the same moment: the band waits for the
-- banner instead of blinking before it (1.0.9: a brown flash).
A.QueueKill(Victim(1))
ns.Fire("BountyInZone", { bounty = other, signal = { how = "seen", by = Tail(MEMBERS[1].guid), byName = MEMBERS[1].name,
	t = Mock.Server() - 60, mapID = 1424, x = 0.45, y = 0.62 } })
local blinked = Kind("band") ~= nil
advance(0)
check("a band asked as a banner is on its way waits for it, no blink before it", not blinked and Kind("banner") == "kill"
	and Kind("band") == nil and Waiting("band") == "zone", tostring(blinked) .. " " .. tostring(Kind("band")))
Drain()

-- A band goes fading out, then hides; shown again meanwhile, it stays.
local zoneSignal = { how = "seen", by = Tail(MEMBERS[1].guid), byName = MEMBERS[1].name, t = Mock.Server() - 60, mapID = 1424, x = 0.45,
	y = 0.62 }
ns.Fire("BountyInZone", { bounty = other, signal = zoneSignal })
local zoneView = ns.AlertViews.Peek("zone")
advance(A.BAND_SHOWN.zone + 0.05)
local fading = Kind("band") == nil and zoneView.frame:IsShown()
advance(A.BAND_FADE + 0.05)
check("a band goes fading out, then hides", fading and not zoneView.frame:IsShown())
ns.Fire("BountyInZone", { bounty = other, signal = zoneSignal })
advance(A.BAND_SHOWN.zone + 0.05)
ns.Fire("BountyInZone", { bounty = other, signal = zoneSignal })
advance(A.BAND_FADE + 0.05)
check("shown again while it fades, it stays", Kind("band") == "zone" and zoneView.frame:IsShown() and zoneView.shown)
Drain()

-- The bands and the claw on a plate only fade: nothing on them moves or
-- grows (1.0.9: the strip's slide read as a flash, the claw's beat as a
-- zoom). The banners keep their motion.
local function Motions(view)
	local kinds = {}
	for _, entry in ipairs(view and view.anims or {}) do
		for _, anim in ipairs(entry.group.animations or {}) do
			if anim.animKind ~= "Alpha" then kinds[#kinds + 1] = anim.animKind end
		end
	end
	return kinds
end
local moving = {}
for _, kind in ipairs({ "near", "seen", "zone", "join" }) do
	local view = ns.AlertViews.Peek(kind) or ns.AlertViews.Get(kind, A.Holder(ns.AlertViews.FAMILY[kind]))
	for _, motion in ipairs(Motions(view)) do moving[#moving + 1] = kind .. ":" .. motion end
end
for _, motion in ipairs(Motions(ns.AlertViews.Claw(Me.env.UIParent))) do moving[#moving + 1] = "claw:" .. motion end
check("the bands and the claw on a plate only fade, the banners still move", #moving == 0
	and #Motions(ns.AlertViews.Peek("kill")) > 0, table.concat(moving, " "))

-- Spotted by a member, followed.
ns.Fire("BountySeen", { bounty = bounty, signal = { how = "seen", by = Tail(MEMBERS[2].guid), byName = MEMBERS[2].name, t = Mock.Server() - 20,
	mapID = 1424, x = 0.451, y = 0.623 }, sameZone = false, zone = "Contreforts de Hautebrande" })
check("spotted by a member: who sees it where", Kind("band") == "seen"
	and Texts("band").text == "Bertrand Ossaine voit Durgash Vellmaw à Contreforts de Hautebrande (45, 62)."
	and Texts("band").hint == "Il y a 20 s. Pour être sur sa couche, rejoins son groupe.", Texts("band").text)
Click("seen", "waypoint")
check("Repère puts a waypoint on the map", Me.state.waypoint and Me.state.waypoint.uiMapID == 1424 and Said(Me, "Repère posé"))
local whispers = #Mock.network.sent
Click("seen", "join")
check("Rejoindre asks the member, by an addon whisper", Kind("band") == nil and Said(Me, "Demande envoyée à Bertrand Ossaine")
	and #Mock.network.sent >= whispers)
Drain()

-- Windows wait for the end of a fight.
ns.Prefs.Set("campOffer", true)
Fight(true)
ns.Fire("CampProposal", { tail = Tail(E[5].guid), name = E[5].name, class = "ROGUE", race = "Orc", sex = 2, guild = "Blood Pact", level = 60,
	deaths = 3, minutes = 6, zone = "Contreforts de Hautebrande", others = { { tail = "1234-00000999", count = 1 } } })
advance(1)
check("camped during a fight: the window waits", Kind("window") == nil and Waiting("window") == "camp")
Fight(false)
advance(0.4)
check("and comes after it", Kind("window") == "camp")
check("with the deaths, the time, the place", Texts("window").text
	== "Ozruk Stonefang t'a tué 3 fois en 6 minutes à Contreforts de Hautebrande, chaque fois juste après ton retour."
	and Texts("window").extra == "Guilde : Blood Pact. Un autre ennemi s'est relayé avec lui.", Texts("window").extra)
local formTarget, formPreset
ns.UI.OpenBountyForm = function(targetArg, preset) formTarget, formPreset = targetArg, preset end
Click("camp", "post")
check("Mettre à prix opens the form, filled: the target, each kill, a note", formTarget and formTarget.tail == Tail(E[5].guid)
	and formTarget.name == E[5].name and formPreset.mode == "k" and formPreset.note == "M'a tué 3 fois en 6 minutes à Contreforts de Hautebrande."
	and Kind("window") == nil, formPreset and formPreset.note)
ns.Fire("CampProposal", { tail = Tail(E[5].guid), name = E[5].name, deaths = 3, minutes = 1 })
Click("camp", "notThis")
check("Pas cet ennemi: no offer about it for a day", Me.db().bounties.snooze[Tail(E[5].guid)] ~= nil and Said(Me, "pendant 24 h"))
ns.Fire("CampProposal", { tail = Tail(E[6].guid), name = E[6].name, deaths = 4, minutes = 12 })
Click("camp", "never")
check("Ne jamais proposer: the option off, and the chat says where to turn it back on", ns.Prefs.Get("campOffer") == false
	and Said(Me, "Options, onglet Têtes à prix"))
ns.Fire("CampProposal", { tail = Tail(E[7].guid), name = E[7].name, deaths = 3, minutes = 2 })
check("and no more offer", Kind("window") == nil and #A.Waiting().window == 0)
ns.Prefs.Set("campOffer", true)

-- A join request: Inviter, a protected button.
ns.Fire("BountyJoinAsk", { from = MEMBERS[1].name, fromTail = Tail(MEMBERS[1].guid), class = "MAGE", bounty = bounty,
	signal = { t = Mock.Server() - 60 } })
check("a join request: who wants to join, for which head", Kind("window") == "join" and Texts("window").title == "Tamsin Corvel veut te rejoindre"
	and Texts("window").line == "Prime sur Durgash Vellmaw, cible vue il y a 1 min", Texts("window").line)
local invite = A.Secure("invite")
check("Inviter is the game's protected button: /invite and the name", invite and invite.shown and invite.macro == "/invite Tamsin Corvel")
Click("join", "refuse")
check("Refuser closes it and takes the button down", Kind("window") == nil and not A.Secure("invite").shown)
advance(0.5)
ns.Fire("BountyJoinAsk", { from = MEMBERS[4].name, fromTail = Tail(MEMBERS[4].guid), bounty = bounty })
invite = A.Secure("invite")
check("(another asks)", Kind("window") == "join" and invite.shown and invite.macro == "/invite Corentin Daumal")
invite.frame.scripts.PostClick(invite.frame, "LeftButton", true)
check("Inviter pressed: still there", Kind("window") == "join")
invite.frame.scripts.PostClick(invite.frame, "LeftButton", false)
check("Inviter released: the window goes", Kind("window") == nil and not A.Secure("invite").shown)
ns.Fire("BountyJoinAsk", { from = MEMBERS[2].name, fromTail = Tail(MEMBERS[2].guid), bounty = bounty })
advance(61)
check("left alone, it goes after 60 s", Kind("window") == nil and not A.Secure("invite").shown)
Fight(true)
ns.Fire("BountyJoinAsk", { from = MEMBERS[3].name, fromTail = Tail(MEMBERS[3].guid), bounty = bounty })
advance(61)
Fight(false)
advance(0)
check("one that waited out a whole fight is gone", Kind("window") == nil)
Drain()

-- The question about enemy nameplates.
ns.Fire("BountyPlatesPrompt")
check("the nameplates question", Kind("window") == "plates" and Texts("window").text:find("plaques ennemies toujours affichées", 1, true) ~= nil)
Click("plates", "on")
check("Activer turns enemy nameplates on", Me.state.cvars.nameplateShowEnemies == "1" and Me.state.cvars.nameplateShowAll == "1"
	and Kind("window") == nil and Said(Me, "Plaques ennemies toujours affichées"))
ns.Fire("BountyPlatesPrompt")
Click("plates", "no")
check("Non merci closes it", Kind("window") == nil)

-- A claim to validate: a member's kill, alone, on a bounty of mine. The
-- claim card (a window before 1.0.12) asks from the bounties as they stand,
-- and Valider or Contester decides the claim of now (1.0.11).
local Bn = ns.Bounty
-- A record of another member's, come in by the sync (as StoreKill does).
local function StoreRecord(member, record)
	stored[Me] = stored[Me] or {}
	local seq = (stored[Me][member.guid] or 0) + 1
	stored[Me][member.guid] = seq
	record.seq, record.guild = seq, GUILD
	if record.type == "K" then record.lifeHK = 100 + seq end
	local text = ns.Records.Encode(record)
	ns.Records.Store(member.guid, seq, text, "author")
	ns.Fire("RecordStored", member.guid, seq, ns.Records.Decode(text), text, false)
	return seq
end
local function KillBy(member, enemy, how, t, extra)
	local record = { type = "K", t = t or Mock.Server(), bucket = "w", how = how or "kb", vtail = Tail(enemy.guid), vname = enemy.name,
		vclass = enemy.class, vrace = enemy.race, vlevel = 58, mapID = 1424, x = 0.3, y = 0.4 }
	for key, value in pairs(extra or {}) do record[key] = value end
	return StoreRecord(member, record)
end
local function Head(enemy)
	return { tail = Tail(enemy.guid), name = enemy.name, class = enemy.class, race = enemy.race, sex = enemy.sex, level = 58 }
end
local asked = 0
ns.Hook("ClaimToValidate", function() asked = asked + 1 end)

local first = Bn.Post(Head(E[5]), 20 * GOLD, 7, "1")
advance(2)
KillBy(MEMBERS[4], E[5], "kb", nil, { vcon = "E" })
advance(1)
local firstDoubts = A.Current().claim and A.Current().claim.data.doubts or {}
check("a member's kill alone on a bounty of mine: asked once, a claim card, who claims which head, and the doubts", asked == 1
	and Kind("claim") == "claim" and Kind("window") == nil and Texts("claim").title == "Réclamation à valider"
	and Texts("claim").text == "Corentin Daumal réclame la prime sur Ozruk Stonefang."
	and Texts("claim").doubts == "Sans témoin, chasseur toujours seul, cible verte", Texts("claim").doubts)
check("each doubt kept as a sentence too, for the card's tooltip", #firstDoubts == 3
	and firstDoubts[1] == "Personne d'autre n'a vu cette mort." and firstDoubts[2] == "Ce chasseur n'a jamais de témoin."
	and firstDoubts[3] == "La cible était verte pour le chasseur.", table.concat(firstDoubts, " | "))
Click("claim", "validate")
advance(1)
check("Valider writes the decision: the claim validated, the card gone", (Bn.Get(first).claims[1] or {}).level == "validated"
	and Kind("claim") == nil)

local second = Bn.Post(Head(E[6]), 20 * GOLD, 7, "1")
advance(2)
KillBy(MEMBERS[4], E[6])
advance(1)
local contestShown = Kind("claim") == "claim"
Click("claim", "contest")
advance(1)
check("Contester writes it too: the kill no longer counts, the bounty is open again", contestShown
	and Bn.Get(second).status == "open" and #Bn.Get(second).claims == 0 and Kind("claim") == nil)

-- A second player's journal holds the death while its card is up: there is
-- nothing to ask any more, the card goes.
local third = Bn.Post(Head(E[7]), 20 * GOLD, 7, "1")
advance(2)
local t3 = Mock.Server()
KillBy(MEMBERS[4], E[7], "kb", t3)
advance(1)
local asking = Kind("claim") == "claim"
KillBy(MEMBERS[1], E[7], "ast", t3 + 1)
advance(1)
check("the death held by a second player while its card is up: witnessed, the card goes", asking
	and (Bn.Get(third).claims[1] or {}).level == "witnessed" and Kind("claim") == nil)

-- The same while the card waits out a fight: dropped, never shown.
local fourth = Bn.Post(Head(E[3]), 20 * GOLD, 7, "1")
advance(2)
Fight(true)
local t4 = Mock.Server()
KillBy(MEMBERS[4], E[3], "kb", t4)
advance(1)
local waits = Kind("claim") == nil and Waiting("claim") == "claim"
KillBy(MEMBERS[2], E[3], "ast", t4 + 1)
advance(1)
local droppedInFight = Waiting("claim") == ""
Fight(false)
advance(1)
check("a claim card waiting out a fight while a second player came to hold the death: dropped, the fight still on", waits
	and droppedInFight and (Bn.Get(fourth).claims[1] or {}).level == "witnessed" and Kind("claim") == nil and Waiting("claim") == "",
	("%s %s"):format(tostring(droppedInFight), Waiting("claim")))

-- The second journal comes in as the fight ends: the card is picked before
-- the bounties say they changed, and dropped all the same.
local lastFight = Bn.Post(Head(E[4]), 20 * GOLD, 7, "1")
advance(2)
Fight(true)
local tLastFight = Mock.Server()
KillBy(MEMBERS[4], E[4], "kb", tLastFight)
advance(1)
local queued = Kind("claim") == nil and Waiting("claim") == "claim"
KillBy(MEMBERS[2], E[4], "ast", tLastFight + 1)
Fight(false)
advance(0.35)
local pickedNone = Kind("claim") == nil
advance(1)
check("a claim card waiting out a fight while a second player holds the death as it ends: never shown", queued and pickedNone
	and (Bn.Get(lastFight).claims[1] or {}).level == "witnessed" and Kind("claim") == nil and Waiting("claim") == "",
	("%s %s %s"):format(tostring(queued), tostring(pickedNone), Waiting("claim")))

-- A decision on a claim that pays me now (my own kill of that death came
-- in): refused, nothing written, its card gone.
local fifth = Bn.Post(Head(E[2]), 20 * GOLD, 7, "1")
advance(2)
local t5 = Mock.Server()
KillBy(MEMBERS[4], E[2], "kb", t5)
advance(1)
local fifthClaim = Bn.Get(fifth).claims[1]
local shownFifth = Kind("claim") == "claim"
Kill(Me, E[2], "ast", t5 + 1)
advance(1)
local refused, why = Bn.Decide(fifthClaim, "v")
advance(1)
check("a decision on a claim that pays me now: refused, nothing written, its card gone", shownFifth and refused == nil
	and why == "right" and (Bn.Get(fifth).claims[1] or {}).level ~= "validated" and Kind("claim") == nil, tostring(why))
Drain()

-- For honour, then gold given before the kill comes in after it: the claim,
-- alone now, is asked about (1.0.11).
local sixth = Bn.Post(Head(E[1]), 0, 7, "1")
advance(2)
local t6 = Mock.Server()
local askedBefore = asked
KillBy(MEMBERS[4], E[1], "kb", t6)
advance(1)
local free = (Bn.Get(sixth).claims[1] or {}).level == "free" and asked == askedBefore and Kind("claim") == nil
StoreRecord(MEMBERS[2], { type = "O", t = t6 - 1, ttail = Tail(E[1].guid), tname = E[1].name, tclass = E[1].class, trace = E[1].race,
	copper = 10 * GOLD, days = 7, mode = "1" })
advance(1)
check("a bounty for honour given gold before its kill: the claim, alone now, is asked about", free
	and (Bn.Get(sixth).claims[1] or {}).level == "alone" and asked == askedBefore + 1 and Kind("claim") == "claim",
	("%s %s %s"):format(tostring(free), tostring((Bn.Get(sixth).claims[1] or {}).level), tostring(asked - askedBefore)))
Drain()

--------------------------------------------------------------------------------
section("The claim card: small, bottom right, never during a fight (1.0.12)")
--------------------------------------------------------------------------------

-- The bounty Contester opened again takes a new kill each time: a claim
-- alone of a hunter never witnessed, on a target green for her.
local claimSound = 0
local realSound = A.Sound
A.Sound = function(kind, ...)
	if kind == "claim" then claimSound = claimSound + 1 end
	return realSound(kind, ...)
end
local screenWidth, screenHeight = Me.env.UIParent.width, Me.env.UIParent.height
Me.env.UIParent:SetSize(2133.33349609375, 1200)
Me.fire("DISPLAY_SIZE_CHANGED")
local tCard = Mock.Server()
KillBy(MEMBERS[3], E[6], "kb", tCard, { vcon = "E" })
advance(1)
local cardView = ns.AlertViews.Peek("claim")
local cardHolder = A.Holder("claim")
local cardPlace = A.Applied("claim")
check("a claim card: 300 x 104, no window", Kind("claim") == "claim" and Kind("window") == nil and cardView.frame.width == 300
	and cardView.frame.height == 104 and cardHolder.width == 300 and cardHolder.height == 104)
-- 2133 x 1200 (a player's screen): the corner holds it beside the game's bars.
check("by default in the bottom right corner, 12 from both edges", cardPlace.x == 904 and cardPlace.y == -536 and cardPlace.scale == 1
	and 2133.33349609375 / 2 - (cardPlace.x + 150) >= 12 and 2133.33349609375 / 2 - (cardPlace.x + 150) < 13
	and 600 + (cardPlace.y - 52) == 12, ("%s %s"):format(tostring(cardPlace.x), tostring(cardPlace.y)))
check("under the game's frames (open bags, menus, tooltips): MEDIUM, the windows DIALOG", cardHolder:GetFrameStrata() == "MEDIUM"
	and A.Holder("window"):GetFrameStrata() == "DIALOG" and A.Holder("banner"):GetFrameStrata() == "HIGH", tostring(cardHolder:GetFrameStrata()))
check("who claims which head, the kill's date and time, the doubts in a few words",
	Texts("claim").text == "Ilse Varrow réclame la prime sur Teshka Brightfur." and Texts("claim").when == os.date("%d/%m à %H:%M", tCard)
	and Texts("claim").doubts == "Sans témoin, chasseur toujours seul, cible verte" and Texts("claim").tag == nil,
	("%s | %s | %s"):format(tostring(Texts("claim").text), tostring(Texts("claim").when), tostring(Texts("claim").doubts)))
check("its sound, once", claimSound == 1, claimSound)
-- On hover, the card in full, above it; gone with the mouse.
local tip = Me.env.GameTooltip
cardView.panel.scripts.OnEnter(cardView.panel)
local tipLines = table.concat(tip.tooltipLines or {}, " | ")
check("on hover, the tooltip says it in full, above the card", tip.shown and tip.tooltipOwner == cardView.panel
	and tip.tooltipAnchor == "ANCHOR_TOP" and tipLines == "Réclamation à valider | Ilse Varrow réclame la prime sur Teshka Brightfur."
	.. " | Le kill : " .. os.date("%d/%m à %H:%M", tCard) .. ". | Personne d'autre n'a vu cette mort. | Ce chasseur n'a jamais de témoin."
	.. " | La cible était verte pour le chasseur.", tipLines)
cardView.panel.scripts.OnLeave(cardView.panel)
check("gone when the mouse leaves", not tip.shown)

-- A fight: the card goes at once, waits first in line, and comes back after
-- the fight as it was, without its sound.
cardView.panel.scripts.OnEnter(cardView.panel)
Fight(true)
check("a fight starts: the card goes at once and waits, its tooltip with it", Kind("claim") == nil and Waiting("claim") == "claim"
	and not cardView.shown and not tip.shown)
advance(30)
check("never during the fight", Kind("claim") == nil and Waiting("claim") == "claim")
Fight(false)
local backAt = Kind("claim")
advance(0.5)
check("back after the fight, as it was, without its sound", backAt == nil and Kind("claim") == "claim" and cardView.shown
	and Texts("claim").text == "Ilse Varrow réclame la prime sur Teshka Brightfur." and claimSound == 1, claimSound)

-- Beside a window: each in its own place, one does not wait for the other.
ns.Fire("BountyPlatesPrompt")
advance(0.5)
check("a window and the card at once, each in its place", Kind("window") == "plates" and Kind("claim") == "claim")
Click("plates", "no")
advance(0.5)
check("the window answered, the card stays", Kind("window") == nil and Kind("claim") == "claim")

-- The same claim heard again: the card says it, nothing more waits.
local cardItem = A.Current().claim
ns.Fire("ClaimToValidate", { claim = cardItem.data.claim, doubts = { "DOUBT_NO_WITNESS" } })
advance(0.5)
check("the same claim heard again: the card shown says the newest word, nothing waits, no sound",
	Kind("claim") == "claim" and Waiting("claim") == "" and Texts("claim").doubts == "Sans témoin" and claimSound == 1,
	("%s %s %d"):format(tostring(Texts("claim").doubts), Waiting("claim"), claimSound))
-- Its tooltip, open as the bounties change, says the claim as it stands.
cardView.panel.scripts.OnEnter(cardView.panel)
ns.Fire("BountiesChanged")
advance(0.5)
tipLines = table.concat(tip.tooltipLines or {}, " | ")
check("the tooltip open as the bounties change says the claim of now", tip.shown and tipLines:find("Ce chasseur n'a jamais de témoin.", 1, true) ~= nil
	and Texts("claim").doubts == "Sans témoin, chasseur toujours seul, cible verte", tipLines)
cardView.panel.scripts.OnLeave(cardView.panel)

-- Out of the world (an instance): the card goes, and comes back in it.
Me.state.bucket = "instance"
Me.fire("ZONE_CHANGED_NEW_AREA")
advance(0.5)
local inInstance = Kind("claim") == nil and Waiting("claim") == "claim"
Me.state.bucket = "world"
Me.fire("ZONE_CHANGED_NEW_AREA")
advance(0.5)
check("in an instance the card waits; back in the world, there it is", inInstance and Kind("claim") == "claim")

Click("claim", "later")
advance(0.5)
check("Plus tard: the card goes, the claim stays to decide on the board", Kind("claim") == nil and Waiting("claim") == ""
	and (Bn.Get(second).claims[1] or {}).level == "alone")

-- A fight while a card shows and another waits: the one shown waits first
-- in line and is the first back; a word on a claim that waits takes its
-- place in line.
A.Claim({ test = true, key = "line-1", hunter = MEMBERS[2].name, name = E[1].name, t = Mock.Server() })
A.Claim({ test = true, key = "line-2", hunter = MEMBERS[2].name, name = E[2].name, t = Mock.Server() })
A.Claim({ test = true, key = "line-2", hunter = MEMBERS[1].name, name = E[2].name, t = Mock.Server() })
local reworded = Waiting("claim")
Fight(true)
local inLine = Waiting("claim")
Fight(false)
advance(0.5)
check("a fight while a card shows and another waits: the one shown first back; a new word on the other in its place",
	reworded == "claim" and inLine == "claim,claim" and A.Current().claim and A.Current().claim.data.key == "line-1"
	and Waiting("claim") == "claim",
	("%s %s %s"):format(reworded, inLine, tostring(A.Current().claim and A.Current().claim.data.key)))
Click("claim", "later")
advance(0.5)
check("then the other, as last said", A.Current().claim and A.Current().claim.data.key == "line-2"
	and Texts("claim").text == "Tamsin Corvel réclame la prime sur Sarnai Lowtide.", tostring(Texts("claim").text))
Drain()

-- Claims come faster than they are answered: one card at a time, the next
-- after an answer; at most 5 wait, the newest let go.
for index = 1, 7 do
	A.Claim({ test = true, key = "cap-" .. index, hunter = MEMBERS[2].name, name = E[index].name, t = Mock.Server() })
end
local capWaiting = Waiting("claim")
local firstCap = A.Current().claim and A.Current().claim.data.key
Click("claim", "later")
advance(0.1)
local capGap = Kind("claim")
advance(0.5)
local nextCap = A.Current().claim and A.Current().claim.data.key
check("one card at a time, the next after an answer; at most 5 wait, the newest let go", firstCap == "cap-1"
	and capWaiting == "claim,claim,claim,claim,claim" and capGap == nil and nextCap == "cap-2",
	("%s %s %s"):format(tostring(firstCap), capWaiting, tostring(nextCap)))
Drain()
check("each answered in turn, none left", Kind("claim") == nil and Waiting("claim") == "")

-- A screen too narrow to hold the card beside the game's bars: above them.
Me.env.UIParent:SetSize(1920, 1080)
Me.fire("DISPLAY_SIZE_CHANGED")
cardPlace = A.Applied("claim")
check("1920 x 1080: above the bars, 125 up, 12 from the right edge", cardPlace.x == 798 and cardPlace.y == -363
	and 540 + (cardPlace.y - 52) == 125, ("%s %s"):format(tostring(cardPlace.x), tostring(cardPlace.y)))
Me.env.UIParent:SetSize(2560, 1440)
Me.fire("DISPLAY_SIZE_CHANGED")
cardPlace = A.Applied("claim")
check("2560 x 1440: the corner again", cardPlace.x == 1118 and cardPlace.y == -656, ("%s %s"):format(tostring(cardPlace.x), tostring(cardPlace.y)))
A.Sound = realSound
Me.env.UIParent:SetSize(screenWidth, screenHeight)
Me.fire("DISPLAY_SIZE_CHANGED")

--------------------------------------------------------------------------------
section("A head taken: the banner, the stamp, the screenshot")
--------------------------------------------------------------------------------

local shots = 0
Me.env.Screenshot = function() shots = shots + 1 end
ns.Prefs.Set("bountyProof", true)
local me = { tail = Tail(Me.guid), how = "kb", hunter = true }
Drain()

Fight(true)
local claim = Claim()
local chat = #Me.chat
ns.Fire("BountyKill", claim, me)
advance(0)
check("taken during a fight: the banner plays at once", Kind("banner") == "bountyWon" and Texts("banner").title == "TÊTE PRISE")
check("its head and bounty", Texts("banner").prize == "Durgash Vellmaw, prime de 50 po"
	and Texts("banner").share == "25 po chacun pour toi et Tamsin Corvel, une fois", Texts("banner").share)
check("the screenshot comes after the fight", Texts("banner").place:find("Capture d'écran à la fin du combat.", 1, true) ~= nil, Texts("banner").place)
advance(5)
check("the stamp waits for the end of the fight", Kind("banner") == nil and Waiting("banner") == "stamp" and shots == 0)
Fight(false)
advance(0)
check("then the stamp", Kind("banner") == "stamp" and Texts("banner").by == "Prise par Maelis Brandcourt et Tamsin Corvel"
	and Texts("banner").prize == "Durgash Vellmaw, prime de 50 po", Texts("banner").by)
check("it names the place, the date and the time", Texts("banner").place:find("Contreforts de Hautebrande, ", 1, true) == 1
	and Texts("banner").place:find(os.date("%d/%m/%Y", claim.t), 1, true) ~= nil, Texts("banner").place)
advance(0.6)
check("the screenshot is taken while it shows", shots == 1)
check("its time is kept with the claim", type(Me.db().bounties.shots[claim.key]) == "number")
check("and the chat says it", Said(Me, "Capture d'écran enregistrée", chat))
advance(2)
check("1.5 s, then it goes", Kind("banner") == nil)
ns.Fire("BountyKill", claim, me)
advance(10)
check("the same claim never twice", shots == 1 and Kind("banner") == nil)

-- Out of combat: the banner, then the stamp at once, a kill paid each time.
local each = Claim({ number = 2, level = "alone" })
each.bounty.mode, each.bounty.max = "k", 5
chat = #Me.chat
ns.Fire("BountyKill", each, me)
advance(0)
check("out of combat the banner says the screenshot is taken", Texts("banner").place:find("Capture d'écran prise.", 1, true) ~= nil
	and Texts("banner").share:find("à chaque kill", 1, true) ~= nil)
advance(3.75)
check("its stamp right after it", Kind("banner") == "stamp" and Texts("banner").nth == "2e sur 5", Texts("banner").nth)
advance(0.6)
check("a claim alone: the screenshot, and where to post it", shots == 2 and Said(Me, "Poste-la sur Discord", chat))
Drain()

-- A fight starting before the screenshot: the stamp comes back after it.
local late = Claim()
ns.Fire("BountyKill", late, me)
advance(3.8)
check("(the stamp shows)", Kind("banner") == "stamp")
Fight(true)
advance(0.6)
check("a fight before the screenshot: none, the stamp waits", shots == 2 and Kind("banner") == nil and Waiting("banner") == "stamp")
Fight(false)
advance(1.2)
check("after it, the stamp and the screenshot", shots == 3)
Drain()

-- My moments off, the proof on: the stamp alone.
ns.Prefs.Set("animOwn", false)
ns.Fire("BountyKill", Claim(), me)
advance(0)
check("my moments off: no banner, but the stamp and its screenshot", Kind("banner") == "stamp")
advance(1)
check("(taken)", shots == 4)
Drain()
ns.Prefs.Set("animOwn", true)
ns.Prefs.Set("bountyProof", false)
ns.Fire("BountyKill", Claim(), me)
advance(10)
check("the proof off: the banner and no stamp", shots == 4)
Drain()

-- My target fallen to others.
local down = Claim({ owed = { { from = Tail(Me.guid), to = Tail(MEMBERS[1].guid), copper = 25 * GOLD } },
	beneficiaries = { { tail = Tail(MEMBERS[1].guid), how = "kb", hunter = true } } })
ns.Fire("BountyTargetDown", down)
advance(0)
check("my target fallen: who killed it and what I owe", Kind("banner") == "targetFallen" and Texts("banner").title == "TA CIBLE EST TOMBÉE"
	and Texts("banner").line == "Tamsin Corvel a tué ta cible, Durgash Vellmaw" and Texts("banner").owe == "Tu lui dois 25 po", Texts("banner").owe)
Drain()
local many = Claim({ level = "alone", beneficiaries = {
	{ tail = Tail(MEMBERS[1].guid), how = "kb", hunter = true }, { tail = Tail(MEMBERS[2].guid), how = "ast" },
	{ tail = Tail(MEMBERS[3].guid), how = "ast" }, { tail = Tail(MEMBERS[4].guid), how = "ast" } } })
ns.Fire("BountyTargetDown", many)
advance(0)
check("several: their first names, and a claim alone is to validate", Texts("banner").line
	== "Tamsin, Bertrand, Corentin et Ilse se sont acharnés ensemble sur ta cible, Durgash Vellmaw"
	and Texts("banner").owe == "À valider : personne d'autre n'a vu ce kill.", Texts("banner").line)
Drain()

--------------------------------------------------------------------------------
section("No animation in an instance or a battleground")
--------------------------------------------------------------------------------

Me.state.bucket = "instance"
Me.fire("ZONE_CHANGED_NEW_AREA")
A.QueueKill(Victim(1))
A.Banner("nemesis", { name = E[6].name, kills = 3, killsBefore = 2, deaths = 4 })
advance(0)
check("in an instance: no banner", Kind("banner") == nil and #A.Waiting().banner == 0)
ns.Fire("BountyNear", { bounty = bounty, unit = "target", how = "target", name = E[1].name })
check("no band", Kind("band") == nil)
local seen = { bounty = bounty, signal = { how = "seen", by = Tail(MEMBERS[2].guid), byName = MEMBERS[2].name, t = Mock.Server() } }
ns.Fire("BountySeen", seen)
check("a followed head spotted: not unless the option says so", Kind("band") == nil)
ns.Prefs.Set("followInstances", true)
ns.Fire("BountySeen", seen)
check("with it, the band comes", Kind("band") == "seen")
ns.Prefs.Set("followInstances", nil)
Drain()
ns.Fire("BountyPlatesPrompt")
check("a window waits for the open world", Kind("window") == nil and Waiting("window") == "plates")
ns.Alerts.Test("kill")
advance(0)
check("a test plays anywhere", Kind("banner") == "kill" and A.Current().banner.data.test == true)
Drain()
Me.state.bucket = "bg"
Me.fire("ZONE_CHANGED_NEW_AREA")
Kill(Me, E[2], "bg", nil, { bucket = "b", vtail = false, vname = false })
advance(0)
check("in a battleground: nothing", Kind("banner") == nil and Kind("window") == nil)
Me.state.bucket = "world"
Me.fire("ZONE_CHANGED_NEW_AREA")
advance(0.5)
check("back in the world, the window that waited", Kind("window") == "plates")
Click("plates", "no")
A.QueueKill(Victim(1))
advance(0)
check("and banners again", Kind("banner") == "kill")
Me.fire("PLAYER_ENTERING_WORLD", false, false)
Me.state.bucket = "instance"
Me.fire("PLAYER_ENTERING_WORLD", false, false)
check("a banner of the world ends on entering an instance", Kind("banner") == nil)
Me.state.bucket = "world"
Me.fire("PLAYER_ENTERING_WORLD", false, false)
Drain()

--------------------------------------------------------------------------------
section("Placing the alerts")
--------------------------------------------------------------------------------

Me.env.UIParent:SetSize(1920, 1080)
A.Holder("banner")
A.Holder("band")
A.Holder("window")
Me.fire("DISPLAY_SIZE_CHANGED")
-- By default the banner's top 73/1200 of the screen's height under its top
-- edge, where a player put it on a screen 1200 high; the band 8 under the
-- top edge, 110 high. The banner is 240 high.
local function Defaults(width, height)
	Me.env.UIParent:SetSize(width, height)
	Me.fire("DISPLAY_SIZE_CHANGED")
	return A.Applied("banner"), A.Applied("band")
end
local default, band = Defaults(2133, 1200)
check("on a screen 1200 high, the banner by default where a player put it: 407 above the middle, its top 73 under the edge",
	default.x == 0 and default.y == 407 and default.scale == 1, default.y)
check("the band 8 under the top edge", band.y == 600 - 8 - 55, band.y)
default = Defaults(2560, 1440)
check("the same share of a screen 1440 high: its top 88 under the edge", default.y == 720 - 88 - 120, default.y)
default = Defaults(1920, 1080)
check("1080 high: 66", default.y == 540 - 66 - 120, default.y)
default = Defaults(1024, 768)
check("768 high: 47", default.y == 384 - 47 - 120, default.y)
local screen = Me.db().debug.screen
check("the screen noted with the debug data", screen and screen.width == 1024 and screen.height == 768 and screen.scale == 1,
	screen and screen.height)
local from = #Me.chat
Me.slash("debug")
check("and /kbs debug says it, with where the banner goes", Said(Me, "alerts: screen 1024 x 768, scale 1", from)
	and Said(Me, "banner at 0, 217, 100 % (default)", from))
default = Defaults(1920, 1080)
Fight(true)
check("not during a fight", A.StartPlacement() == false and not A.Placing() and Said(Me, "Pas pendant un combat"))
Fight(false)
A.Claim({ test = true, key = "placing", hunter = MEMBERS[2].name, name = E[1].name, t = Mock.Server() })
local cardBeforePlacing = Kind("claim")
check("out of combat: the placing mode", A.StartPlacement() == true and A.Placing())
check("an example of each family where it goes", ns.AlertViews.Peek("kill").shown and ns.AlertViews.Peek("near").shown
	and ns.AlertViews.Peek("camp").shown and ns.AlertViews.Peek("claim").shown)
local claimLabel = false
for _, region in ipairs(Me.frames) do
	if region.kind == "FontString" and region.text == "Réclamations" and region.shown then claimLabel = true end
end
check("the claim card shown waits while placing; its example, named, over the darkened screen", cardBeforePlacing == "claim"
	and Kind("claim") == nil and Waiting("claim") == "claim" and claimLabel and A.Holder("claim"):GetFrameStrata() == "HIGH"
	and A.Holder("claim"):GetFrameLevel() == 20
	and ns.AlertViews.Peek("claim").texts.text == "Brom Ferrecuir réclame la prime sur Grokmar Sangfroid.",
	tostring(ns.AlertViews.Peek("claim").texts.text))
A.SetPlace("claim", 0, 0, 1.2)
local claimMoved = A.Applied("claim").x == 0 and A.Applied("claim").scale == 1.2
A.ResetPlace("claim")
check("the claim card moved and resized, then Par défaut: back to the bottom right", claimMoved and A.Applied("claim").x == 798
	and A.Applied("claim").y == -363 and A.Applied("claim").scale == 1, tostring(A.Applied("claim").x))
A.Banner("nemesis", { name = E[6].name, kills = 3, killsBefore = 2, deaths = 4 })
advance(1)
check("alerts wait while placing", Kind("banner") == nil and Waiting("banner") == "nemesis")
A.SetPlace("banner", 300, -40, 1.5)
local places = Me.db().settings.alertPlaces
check("a family moved and resized is saved for the account", places.banner and places.banner.x == 300 and places.banner.y == -40
	and places.banner.scale == 1.5)
check("and stands there", A.Applied("banner").x == 300 and A.Applied("banner").scale == 1.5)
A.ScalePlace("band", 3)
check("200 % at most", A.Applied("band").scale == 2)
A.ScalePlace("band", 0.1)
check("50 % at least", A.Applied("band").scale == 0.5)
A.SetPlace("window", 5000, -5000, 1)
check("kept on the screen", A.Applied("window").x == 960 - 240 and A.Applied("window").y == -(540 - 115), A.Applied("window").x)
A.ResetPlace("window")
check("Par défaut: back to its place and size", places.window == nil and A.Applied("window").scale == 1 and A.Applied("window").x == 0)
A.ResetPlace("banner")
check("the banner's too, its default", places.banner == nil and A.Applied("banner").y == default.y and A.Applied("banner").scale == 1)
A.ScalePlace("window", 0.66)
Fight(true)
check("a fight closes the placing, keeping what was done", not A.Placing() and places.window and places.window.scale == 0.66
	and Said(Me, "Un combat a fermé le placement"))
Fight(false)
advance(0.5)
check("the alerts that waited come", Kind("banner") == "nemesis")
check("the claim card too, under the game's frames again", Kind("claim") == "claim" and A.Current().claim.data.key == "placing"
	and A.Holder("claim"):GetFrameStrata() == "MEDIUM" and A.Holder("claim"):GetFrameLevel() == 1
	and not ns.AlertViews.Peek("claim").texts.text:find("Brom", 1, true))
Drain()
check("Terminer closes it", A.StartPlacement() and A.StopPlacement() and not A.Placing())
-- A smaller screen: what is off it comes back to the edge, the saved place stays.
A.SetPlace("banner", 600, 0, 1.5)
Me.env.UIParent:SetSize(1280, 720)
Me.fire("DISPLAY_SIZE_CHANGED")
check("a smaller screen brings an alert back to its edge", A.Applied("banner").x == 640 - 345 and places.banner.x == 600, A.Applied("banner").x)
-- The protected button sits on its band, where the band is.
A.SetPlace("band", 0, 200, 2)
ns.Fire("BountyNear", { bounty = bounty, unit = "target", how = "target", name = E[1].name })
check("(the band with its button)", A.Secure("target").shown)
Drain()
-- Kept across a reload.
Me.logout()
Me.login()
ns = Me.ns
A = ns.Alerts
check("the screen noted at login", Me.db().debug.screen and Me.db().debug.screen.at == Mock.Server(),
	Me.db().debug.screen and Me.db().debug.screen.at)
-- (Detect closes, 8 s after login, the battleground kill written above with no match.)
advance(10)
Me.env.UIParent:SetSize(1920, 1080)
A.Holder("banner")
check("the places are the account's, after a reload", A.Applied("banner").x == 600 and A.Applied("banner").scale == 1.5
	and A.Place("window") == 0 and select(3, A.Place("window")) == 0.66, A.Applied("banner").x)

--------------------------------------------------------------------------------
section("Tests (Essais): every one plays, nothing written, nothing sent")
--------------------------------------------------------------------------------

Me.env.Screenshot = function() shots = shots + 1 end
Me.env.SOUNDKIT.UI_PERSONAL_LOOT_BANNER = 50893
local names = A.TestNames()
check("the tests of the Essais tab", #names == 36, #names)
local groups, order, real = {}, {}, {}
for _, test in ipairs(names) do
	if not groups[test.group] then
		groups[test.group] = 0
		order[#order + 1] = test.group
	end
	groups[test.group] = groups[test.group] + 1
	if test.real then real[#real + 1] = test.name end
	if type(test.label) ~= "string" or test.label == "" or (test.column ~= 1 and test.column ~= 2) then groups.bad = true end
end
check("in six groups, mine and the bounties' in turn", #order == 6 and order[1] == "Mes kills" and order[2] == "Têtes mises à prix"
	and order[3] == "Podium" and order[4] == "Le circuit des primes" and order[5] == "La file des bandeaux" and order[6] == "Fil des kills"
	and not groups.bad, table.concat(order, ","))
check("three go through the real game: the target, a screenshot, the mailbox", table.concat(real, ",") == "mytarget,claim,mail")

-- Everything off, nothing may be written or sent.
for _, key in ipairs({ "animOwn", "animPodium", "animGuild", "bountyNear", "bountyProof", "campOffer", "platesPrompt" }) do ns.Prefs.Set(key, false) end
local appended, said = 0, {}
local realAppend, realSay, realTell = ns.Records.AppendOwn, ns.Sync.Say, ns.Sync.Tell
local appendedTypes = {}
ns.Records.AppendOwn = function(record, ...)
	appended = appended + 1
	appendedTypes[#appendedTypes + 1] = tostring(record and record.type) .. " from " .. debug.traceback("", 2):gsub("%s+", " "):sub(1, 400)
	return realAppend(record, ...)
end
ns.Sync.Say = function(kind, ...) said[#said + 1] = kind return realSay(kind, ...) end
ns.Sync.Tell = function(kind, ...) said[#said + 1] = kind return realTell(kind, ...) end
local head = Me.db().authors[Me.guid].head
local sentBefore = #Mock.network.sent
local shotsKept = 0
for _ in pairs(Me.db().bounties.shots) do shotsKept = shotsKept + 1 end
local shotsBefore = shots
local played, failed = {}, {}
for _, test in ipairs(names) do
	local ok, didPlay = A.Test(test.name)
	if not ok then failed[#failed + 1] = test.name end
	advance(0)
	local current = A.Current()
	local shown = current.banner or current.band or current.window or current.claim
	-- The demo and the test payment are the bounty screens' (the Bounties tab, the mailbox), wired by UI/Mailbox.lua.
	if didPlay and test.name ~= "raid" and test.name ~= "claim" and not test.name:find("^feed") and test.name ~= "guildkill"
		and test.name ~= "demo" and test.name ~= "mail" then
		if not shown or not shown.data.test or shown.texts.tag ~= L.ALERT_TEST_TAG then failed[#failed + 1] = test.name .. "(no mark)" end
	end
	played[test.name] = didPlay
	advance(30)
	Drain()
end
-- The demo stands in for the guild's bounties until the board closes.
if Me.ns.Bounty.demo then Me.ns.Bounty.Demo(false) end
check("every test is known", #failed == 0, table.concat(failed, ","))
local notPlayed = {}
for _, test in ipairs(names) do
	if not played[test.name] then notPlayed[#notPlayed + 1] = test.name end
end
check("all play, even with every animation off, but the real target without a target",
	table.concat(notPlayed, ",") == "mytarget", table.concat(notPlayed, ","))
check("nothing written to a journal", appended == 0 and Me.db().authors[Me.guid].head == head, table.concat(appendedTypes, " ; "))
local sends = {}
for index = sentBefore + 1, #Mock.network.sent do
	local message = Mock.network.sent[index]
	if message.from == Me.name and (message.text:find("Grokmar", 1, true) or message.text:find("^S%^") or message.text:find("^Z%^")
		or message.text:find("test-", 1, true)) then
		sends[#sends + 1] = message.text
	end
end
local spoke = {}
for _, kind in ipairs(said) do
	if kind == "S" or kind == "Z" then spoke[#spoke + 1] = kind end
end
check("nothing sent to the guild", #sends == 0 and #spoke == 0, table.concat(sends, " | "))
local shotsAfter = 0
for _ in pairs(Me.db().bounties.shots) do shotsAfter = shotsAfter + 1 end
check("the claim test takes a real screenshot, and keeps nothing", shots == shotsBefore + 1 and shotsAfter == shotsKept)
check("the settings stayed as they were", ns.Prefs.Get("campOffer") == false and ns.Prefs.Get("animOwn") == false)
ns.Records.AppendOwn, ns.Sync.Say, ns.Sync.Tell = realAppend, realSay, realTell

-- Some tests, as the mockups read.
A.Test("spree15")
advance(0)
check("Série : 15, Sauvage", Texts("banner").title == "SAUVAGE" and Texts("banner").line == "15 kills sans mourir, la série continue")
Drain()
A.Test("nemesis")
advance(0)
check("Bête noire: of the week, as the setting says by default", (Texts("banner").before or ""):find("^Cette semaine, ") ~= nil,
	Texts("banner").before)
Drain()
ns.Prefs.Set("rivalPeriod", "all")
A.Test("prey")
advance(0)
check("Proie favorite: of all time when the setting says so", Texts("banner").line == "Ta proie favorite, pour la 7e fois",
	Texts("banner").line)
Drain()
ns.Prefs.Set("rivalPeriod", nil)
A.Test("podium2")
advance(0)
check("Entrée : 2e", Texts("banner").title == "SUR LE PODIUM" and Texts("banner").before == "4e de la semaine"
	and Texts("banner").after == "2e de la semaine" and Texts("banner").pass == "Tu passes devant Ysolde Valbrune et Tibal Rouillard")
Drain()
A.Test("podium1")
advance(0)
check("Entrée : 1re, in gold", Texts("banner").after == "1re de la semaine" and Texts("banner").metal == "gold")
Drain()
A.Test("podiumdown")
advance(0)
check("Sortie du podium", Texts("banner").title == "HORS DU PODIUM" and Texts("banner").line == "Tibal Rouillard te dépasse, tu es 4e"
	and Texts("banner").missing == "Il te manque 2 kills pour reprendre la 3e place")
Drain()
A.Test("fallen5")
advance(0)
check("Cible tombée : 5 membres", Texts("banner").line == "Garance, Brom, Tibal et 2 autres se sont acharnés ensemble sur ta cible, Kragga Dentfendue"
	and Texts("banner").owe == "Tu leur dois 9 po chacun" and Texts("banner").members == 5, Texts("banner").line)
Drain()
A.Test("seen")
advance(0)
check("Repérée par un membre, on my layer: no Rejoindre", Texts("band").hint == "Il y a 20 s, sur ta couche." and Texts("band").join == nil
	and Texts("band").waypoint == true)
Click("seen", "join")
Drain()
A.Test("near")
advance(0)
check("Tête en vue: its Cibler drawn, not the protected one", Texts("band").button == "fake" and not A.Secure("target").shown)
local chatMark = #Me.chat
Click("near", "target")
check("and a test's button does nothing", Said(Me, "Essai : ce bouton ne fait rien ici.", chatMark) and Kind("band") == nil)
Drain()
A.Test("five")
advance(0)
check("Cinq moments d'un coup: the head taken first, the kill dropped", Kind("banner") == "bountyWon" and Waiting("banner") == "nemesis,spree,prey")
Drain()
A.Test("raid")
advance(2.5)
check("Un raid: the first two killing blows in one banner", Kind("banner") == "kill" and Texts("banner").title == "2 ennemis tués")
advance(25)
Drain()
check("and the feed keeps every kill", Said(Me, "Tarzhul Mordelame"))
A.Test("claim")
advance(3)
check("Réclamation à valider: the card after its stamp, Essai where its date goes", Kind("claim") == "claim"
	and A.Current().claim.data.test == true and Texts("claim").tag == "Essai" and Texts("claim").when == ""
	and Texts("claim").text == "Brom Ferrecuir réclame la prime sur Grokmar Sangfroid."
	and Texts("claim").doubts == "Sans témoin, chasseur toujours seul", tostring(Texts("claim").text))
local chatClaim = #Me.chat
Click("claim", "validate")
check("and its Valider does nothing", Said(Me, "Essai : ce bouton ne fait rien ici.", chatClaim) and Kind("claim") == nil)
Drain()

-- The real target.
check("the real target: none, it says so", select(2, A.Test("mytarget")) == false and Said(Me, "Prends d'abord un joueur pour cible"))
Me.state.target = E[2].guid
local plate = Me.env.CreateFrame("Frame")
Me.env.C_NamePlate = { GetNamePlateForUnit = function(unit) if unit == "target" or unit == "nameplate3" then return plate end end }
check("with a player in target", select(2, A.Test("mytarget")) == true and ns.BountyWatch.testTail == Tail(E[2].guid))
check("the real band, marked, with the real Cibler on its name", Kind("band") == "near" and A.Current().band.data.test == true
	and A.Secure("target").macro == "/cleartarget\n/targetexact Sarnai Lowtide")
check("and the claw on its plate", A.ClawShown("target"))
check("nothing went to the guild for it", #Mock.network.sent == sentBefore or not Mock.network.sent[#Mock.network.sent].text:find("^S%^"))
advance(62)
check("a minute later it is over", ns.BountyWatch.testTail == nil)
Me.state.target = nil
Drain()

-- The claw: the watch's word every 2 s keeps it; the plate gone, it goes.
ns.Fire("BountyPlate", "nameplate3", bounty)
check("the claw above a bounty target's nameplate", A.ClawShown("nameplate3"))
advance(3.2)
check("gone 3 s after the last word", not A.ClawShown("nameplate3"))
ns.Fire("BountyPlate", "nameplate3", bounty)
Me.fire("NAME_PLATE_UNIT_REMOVED", "nameplate3")
check("gone with its plate", not A.ClawShown("nameplate3"))
Me.env.C_NamePlate = nil
check("no plate API: no claw, no error", A.PlateClaw("nameplate3", bounty) == false)

-- Tests left to other screens, and unknown names.
check("an unknown test", A.Test("nothing-like-it") == false)
local demo
A.SetTestAction("demo", function() demo = true end)
check("a test given its action elsewhere plays it", select(2, A.Test("demo")) == true and demo)
check("a test found by its label too", select(2, A.Test("Bête noire")) == true)
Drain()

--------------------------------------------------------------------------------
section("Strings and textures")
--------------------------------------------------------------------------------

do
	local source = assert(io.open("addon/KilledBySavages/Locales/Alerts.lua", "rb")):read("*a")
	local glyphs = {}
	for _, glyph in ipairs({ "\226\128\148", "\226\128\166", "\194\183", "\194\171", "\194\187", "\226\128\153", "\226\128\156", "\226\128\157" }) do
		if source:find(glyph, 1, true) then glyphs[#glyphs + 1] = glyph end
	end
	check("no em dash, ellipsis, middle dot or curly quote in the strings", #glyphs == 0)
	local en, fr = {}, {}
	local into = en
	for line in source:gmatch("[^\n]+") do
		if line:find("^local fr = {") then into = fr end
		local key = line:match("^%s+([A-Z][A-Z0-9_]+) = ")
		if key then into[key] = true end
	end
	local missing = {}
	for key in pairs(en) do
		if not fr[key] then missing[#missing + 1] = "fr:" .. key end
	end
	for key in pairs(fr) do
		if not en[key] then missing[#missing + 1] = "en:" .. key end
	end
	table.sort(missing)
	check("every string in English and in French", #missing == 0, table.concat(missing, ","))
	check("the French says tu", not source:find("[Vv]ous ") and not source:find(" votre ") and not source:find(" vos "))
	local absent = {}
	for key, path in pairs(ns.AlertViews.TEXTURES) do
		if type(path) == "string" then
			local file = "addon/KilledBySavages/" .. path:gsub("^Interface\\AddOns\\KilledBySavages\\", ""):gsub("\\", "/") .. ".tga"
			local handle = io.open(file, "rb")
			if handle then
				local header = handle:read(18)
				handle:close()
				if not header or #header < 18 or header:byte(3) ~= 2 or header:byte(17) ~= 32 then absent[#absent + 1] = key .. "(header)" end
			else
				absent[#absent + 1] = key
			end
		end
	end
	table.sort(absent)
	check("every texture of the views is shipped, 32-bit uncompressed TGA", #absent == 0, table.concat(absent, ","))
end

--------------------------------------------------------------------------------
section("The claim card: every text whole and inside it, in both languages")
--------------------------------------------------------------------------------

-- The fake client measures here (Mock.MEASURE, tests/layout.lua): a text is
-- cut when one line is wider than its room or its lines higher than its
-- height. The longest names (12 letters, the widest ones), the three doubts,
-- a card of a test (its mark) and one of a claim (its date), in French and
-- in English (a player of the guild who plays the game in English).
do
	local Layout = dofile("tests/layout.lua")(Mock)
	Mock.MEASURE = true
	local En = Mock.NewClient({
		name = "Brena Holt", guid = Guid(612), class = "PRIEST", race = "Dwarf", guild = GUILD, lifetime = 5, rank = 3,
		battleTag = "Brena#1202", addon = Mock.ADDON, locale = "enUS",
	})
	En.login()
	advance(5)
	local troubles = {}
	for _, client in ipairs({ Me, En }) do
		local strings = client.ns.L
		local language = client == Me and "fr" or "en"
		local view = client.ns.AlertViews.Get("claim", client.ns.Alerts.Holder("claim"))
		for _, test in ipairs({ false, true }) do
			view:Show({
				test = test or nil, key = "layout", hunter = "Mwmwmwmwmwmw", name = "Wmwmwmwmwmwm", t = Mock.Server(),
				doubts = { strings.DOUBT_NO_WITNESS, strings.DOUBT_NEVER_WITNESSED, strings.DOUBT_LOW_TARGET },
				short = { strings.DOUBT_NO_WITNESS_SHORT, strings.DOUBT_NEVER_WITNESSED_SHORT, strings.DOUBT_LOW_TARGET_SHORT },
			}, true)
			for _, entry in ipairs(Layout.Problems(view.frame, client.frames, view.frame)) do
				troubles[#troubles + 1] = language .. (test and " test: " or ": ") .. entry
			end
			view:Hide()
		end
		-- A button's word within its button.
		for action, button in pairs(view.buttons) do
			local wide = Mock.TextWidth(button.kbsText.text, Mock.FontSize(button.kbsText))
			if wide > button.width - 8 then troubles[#troubles + 1] = ("%s: button %s, %d px in %d"):format(language, action, wide, button.width) end
		end
		if view.texts.doubts == "" or view.texts.when == nil then troubles[#troubles + 1] = language .. ": (nothing measured)" end
	end
	check("the claim card: every text whole and inside it, the longest names, three doubts, in French and in English", #troubles == 0,
		table.concat(troubles, " | "))
	local enErrors = En.db().errors or {}
	check("(the English player's client: no error)", #enErrors == 0, #enErrors)
	Mock.MEASURE = nil
	En.logout()
end

--------------------------------------------------------------------------------
section("The level an alert says: the one on screen, or the highest the guild knows (1.0.14)")
--------------------------------------------------------------------------------

-- A head in sight and a camper's window say the enemy's level: the game shows
-- none at times, or the guild knows a higher one. The skull stays a skull: the
-- game says there that the enemy is far above the player.
do
	local known = { guid = Guid(791), name = "Brakka Thornhide", class = "WARRIOR", race = "Orc", sex = 2 }
	local unknown = { guid = Guid(792), name = "Ozzek Palefur", class = "HUNTER", race = "Tauren", sex = 2 }
	for _, enemy in ipairs({ known, unknown }) do
		Mock.AddPlayer(enemy.guid, { name = enemy.name, class = enemy.class, race = enemy.race, faction = "Horde", sex = enemy.sex })
	end
	StoreKill(Me, MEMBERS[1], known)                 -- another member's kill of it says 55
	Drain()
	for _, key in ipairs({ "bountyNear", "campOffer" }) do ns.Prefs.Set(key, true) end
	local function Band(enemy, level, con)
		ns.Fire("BountyNear", { bounty = { id = "level", target = Tail(enemy.guid), name = enemy.name, class = enemy.class, race = enemy.race,
			sex = enemy.sex, copper = 2 * GOLD, pot = {}, mode = "1", max = 1 }, unit = "target", how = "target", level = level, con = con,
			name = enemy.name, class = enemy.class, race = enemy.race })
		local line = Kind("band") == "near" and Texts("band").line or "no band"
		Drain()
		return line
	end
	local line = Band(known, nil, nil)
	check("a head in sight whose level the game does not show: the one the guild knows", line:find("Brakka Thornhide (55), ", 1, true) == 1, line)
	line = Band(known, 52, nil)
	check("one it shows lower than the guild knows: the guild's", line:find("Brakka Thornhide (55), ", 1, true) == 1, line)
	line = Band(known, 57, nil)
	check("one it shows higher: the one on screen", line:find("Brakka Thornhide (57), ", 1, true) == 1, line)
	line = Band(known, nil, "S")
	check("the skull stays a skull", line:find("Brakka Thornhide (", 1, true) == 1 and not line:find("55", 1, true), line)
	line = Band(unknown, nil, nil)
	check("none known at all: the name alone", line:find("Ozzek Palefur, ", 1, true) == 1, line)
	local opens, opened = ns.UI.OpenBountyForm, nil
	ns.UI.OpenBountyForm = function(given) opened = given end
	local function Camp(enemy, level)
		opened = nil
		ns.Fire("CampProposal", { tail = Tail(enemy.guid), name = enemy.name, class = enemy.class, race = enemy.race, sex = enemy.sex, level = level,
			deaths = 3, minutes = 2 })
		Click("camp", "post")
		local with = opened
		Drain()
		return with
	end
	local none, higher, nobody = Camp(known, nil), Camp(known, 60), Camp(unknown, nil)
	ns.UI.OpenBountyForm = opens
	check("the form opened from a camper's window has that level too", none ~= nil and none.level == 55 and higher ~= nil and higher.level == 60
		and nobody ~= nil and nobody.level == nil, ("%s %s %s"):format(tostring(none and none.level), tostring(higher and higher.level),
			tostring(nobody and nobody.level)))
	for _, key in ipairs({ "bountyNear", "campOffer" }) do ns.Prefs.Set(key, nil) end
end

--------------------------------------------------------------------------------
section("Nothing went wrong")
--------------------------------------------------------------------------------

local errors = Me.db().errors
local list = {}
for _, entry in ipairs(errors) do list[#list + 1] = tostring(entry.where) .. ": " .. tostring(entry.message) end
check("no error recorded", #errors == 0, table.concat(list, " | "))

Mock.finish()
