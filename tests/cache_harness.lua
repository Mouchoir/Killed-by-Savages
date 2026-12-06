-- Headless test that no view shows a stale number once a cache keeps it.
-- For each cache the board's views read, every path that changes what it
-- holds, then the views at the next refresh: the header's count, the Hunt
-- tab's rows and their price, the enemy's card, the Bounties tab. What the
-- views say is held against the journals read directly, past every cache.
-- Run from the repo root with LuaJIT (Lua 5.1, like the game):
--
--   luajit tests/cache_harness.lua
--
-- Members of Savages, the Savages look. Names are fictional.

local Mock = dofile("tests/forever_mock.lua")

local check, section, advance = Mock.check, Mock.section, Mock.advance
local Guid, HORDE = Mock.Guid, Mock.HORDE

local GUILD = "Savages"
local GOLD = 10000

local function NewClient(spec)
	spec.addon = Mock.ADDON
	spec.guild = spec.guild or GUILD
	return Mock.NewClient(spec)
end

local function GainHK(client)
	local st = client.state
	st.lifetime, st.session = st.lifetime + 1, st.session + 1
	client.fire("PLAYER_PVP_KILLS_CHANGED", "player")
	client.fire("PLAYER_PVP_KILLS_CHANGED", "player")
end

local function KillingBlow(client, enemy)
	client.state.target = enemy.guid
	client.fire("PARTY_KILL", client.guid, enemy.guid)
	client.fire("UNIT_DIED", enemy.guid)
	GainHK(client)
	advance(5)
end

local function DiedTo(client, enemy)
	client.state.recap = { {
		sourceName = enemy.name, sourceGUID = enemy.guid, sourceFlags = 0x548, destName = client.name, destGUID = client.guid,
		spellName = "Frappe mortelle", spellId = 12294, amount = 1450, overkill = 120, hideCaster = false, timestamp = 1, event = "SPELL_DAMAGE",
	} }
	client.state.recapReadyAt = Mock.Now() + 1.2
	client.fire("PLAYER_DEAD")
	advance(6)
end

-- A member pays what it owes on the kills proven, once it knows of them
-- (1.0.12: a kill proven by a validation is due at once). A payer three days
-- late has its new bounties refused, and the bounties here are days apart.
local function PaysAll(client)
	local function Unpaid()
		local left = {}
		for _, debt in ipairs((client.ns.Bounty.Debts(client.ns.Identity.me.tail))) do
			if debt.claim.dueAt and debt.paid < debt.copper then left[#left + 1] = debt end
		end
		return left
	end
	Mock.advanceUntil(function() return #Unpaid() > 0 end, 30)
	for _, debt in ipairs(Unpaid()) do client.ns.Bounty.Paid(debt, debt.copper - debt.paid, "m") end
	advance(2)
end

local function Rows(view)
	return view and view.scrollBox and view.scrollBox.rows or {}
end

local function Said(list, fragment)
	for _, text in ipairs(list or {}) do
		if type(text) == "string" and text:find(fragment, 1, true) then return true end
	end
	return false
end

local function Data(view)
	local list = {}
	for index, item in ipairs(Rows(view)) do list[index] = item.row and item.row.data end
	return list
end

--------------------------------------------------------------------------------
-- The cast: two members, a third to come
--------------------------------------------------------------------------------

local S = NewClient({ name = "Ilda Vorne", guid = Guid(901), class = "WARRIOR", race = "Human", lifetime = 100,
	battleTag = "Ilda#1101", rank = 0 })
local T = NewClient({ name = "Bran Tollow", guid = Guid(902), class = "PRIEST", race = "Dwarf", lifetime = 100,
	battleTag = "Bran#1202", rank = 3 })
local U = NewClient({ name = "Cass Wendel", guid = Guid(903), class = "MAGE", race = "Gnome", lifetime = 100,
	battleTag = "Cass#1303", rank = 3 })
Mock.SetGuildRoster({ { guid = S.guid, rank = 0 }, { guid = T.guid, rank = 3 } })
S.login()
T.login()
advance(30)
local ns = S.ns
local L, Stats, UI, Bounty = ns.L, ns.Stats, ns.UI, ns.Bounty
local Tail = ns.Util.Tail

-- Whether Ilda holds all of a member's journal: its head and every line
-- before it (a line missed live leaves a hole under the head).
local function Holds(client)
	local held, own = S.db().authors[client.guid], client.db().authors[client.guid]
	return held ~= nil and own ~= nil and (held.head or 0) == (own.head or 0) and (held.count or 0) == (own.count or 0)
end

-- The truth, from the journals themselves: an enemy's kills and the deaths
-- it dealt, of a period, past every cache of Stats.
local function Truth(tail, period)
	local kills, deaths = 0, 0
	local current = Stats.CurrentWeek()
	for guid in pairs(ns.Records.Scope()) do
		ns.Records.Each(guid, function(record)
			local within = period == "all" or Stats.WeekIndex(record.t) == current
			if within and record.type == "K" and record.vtail == tail then kills = kills + 1 end
			if within and record.type == "D" and (record.otail or record.ktail) == tail and not ns.Records.NotPvp(record, guid) then
				deaths = deaths + 1
			end
		end)
	end
	return kills, deaths
end

-- The board, on the Hunt tab, the period and zone as given.
S.slash("")
local board = S.env.KilledBySavagesFrame
local function OnHunt(period)
	UI.SelectTab("hunt")
	if UI.State().period ~= period then UI.SetPeriod(period) end
	if UI.State().bucket ~= "all" then UI.SetBucket("all") end
end

-- After anything happens: the board's queued refresh and the bounties' own.
local function NextRefresh()
	advance(1.2)
end

local function HuntRow(tail, list)
	local hunt = board.tabFrames.hunt
	for _, data in ipairs(Data(list == "killers" and hunt.killers or hunt.victims)) do
		if data.tail == tail then return data end
	end
	return nil
end

-- The enemy's card, its numbers: killed by us and our deaths, week and all.
local function Card(tail, list)
	local hunt = board.tabFrames.hunt
	hunt.list = list or "victims"
	hunt.selected, hunt.sheetClosed = { list = hunt.list, key = tail }, false
	UI.Refresh()
	local written = board.sheet.written or {}
	local found = {}
	for index, text in ipairs(written) do
		if text == L.LOOK_KILLED_BY_US then found.weekKills, found.allKills = tonumber(written[index + 1]), tonumber(written[index + 2]) end
		if text == L.LOOK_OUR_DEATHS then found.weekDeaths, found.allDeaths = tonumber(written[index + 1]), tonumber(written[index + 2]) end
	end
	found.written = written
	return found
end

local function HeaderCount()
	return tonumber(board.head.number.text)
end

-- Whether the Hunt row, the card and the truth agree on an enemy's kills.
local function Agrees(enemy, period)
	local tail = Tail(enemy.guid)
	local kills = Truth(tail, period)
	local weekKills = Truth(tail, "week")
	local allKills = Truth(tail, "all")
	local row = HuntRow(tail)
	local card = Card(tail)
	return row ~= nil and row.count == kills and card.weekKills == weekKills and card.allKills == allKills,
		("row %s truth %d, card %s/%s truth %d/%d"):format(tostring(row and row.count), kills, tostring(card.weekKills),
			tostring(card.allKills), weekKills, allKills)
end

--------------------------------------------------------------------------------
section("The hunting board's lists and rows: every path that changes them")
--------------------------------------------------------------------------------

OnHunt("week")
KillingBlow(S, HORDE[1])
NextRefresh()
local header = HeaderCount()
local ok, detail = Agrees(HORDE[1], "week")
check("a kill of my own: the Hunt row and the card say it", ok, detail)
KillingBlow(S, HORDE[1])
NextRefresh()
ok, detail = Agrees(HORDE[1], "week")
check("a second one: both say it again, nothing kept from before", ok and HuntRow(Tail(HORDE[1].guid)).count == 2, detail)
KillingBlow(S, HORDE[2])
NextRefresh()
check("a new enemy killed: the header counts it", HeaderCount() == header + 2, ("%s, was %s"):format(tostring(HeaderCount()), tostring(header)))

-- A member's kill, come live.
KillingBlow(T, HORDE[1])
NextRefresh()
ok, detail = Agrees(HORDE[1], "week")
check("a member's kill come live: the row and the card count it", ok and HuntRow(Tail(HORDE[1].guid)).count == 3, detail)

-- A member's kill that comes in a page: the client hears nothing of it
-- live, then the sync brings the journal.
local deaf = S.prefixes.KBS
S.prefixes.KBS = nil
KillingBlow(T, HORDE[3])
KillingBlow(T, HORDE[3])
NextRefresh()
local missed = HuntRow(Tail(HORDE[3].guid)) == nil
S.prefixes.KBS = deaf
-- The next live line shows the gap: the client asks for the page.
KillingBlow(T, HORDE[6])
Mock.advanceUntil(function() return Holds(T) end, 900)
NextRefresh()
ok, detail = Agrees(HORDE[3], "week")
check("a member's kills come in a page: the row and the card count them", missed and ok and HuntRow(Tail(HORDE[3].guid)).count == 2, detail)

-- A record purged from a journal: the row and the card lose it.
do
	local author = S.db().authors[T.guid]
	local purged
	for seq, text in pairs(author.log) do
		local record = ns.Records.Decode(text)
		if record and record.type == "K" and record.vtail == Tail(HORDE[3].guid) then purged = seq end
	end
	author.log[purged] = nil
	ns.Records.Recount(author)
	ns.Fire("JournalChanged", T.guid)
	NextRefresh()
	ok, detail = Agrees(HORDE[3], "week")
	check("a record purged: the row and the card lose it", ok and HuntRow(Tail(HORDE[3].guid)).count == 1, detail)
end

-- A death: the killers' board and the card's deaths.
DiedTo(S, HORDE[4])
NextRefresh()
do
	local tail = Tail(HORDE[4].guid)
	local _, deaths = Truth(tail, "week")
	local row = HuntRow(tail, "killers")
	local card = Card(tail, "killers")
	check("a death to an enemy: the killers' row and the card count it", row ~= nil and row.count == deaths and deaths == 1
		and card.weekDeaths == 1 and card.allDeaths == 1, ("%s %s"):format(tostring(row and row.count), tostring(card.weekDeaths)))
end

-- The period changed, then the filter of the Me tab.
OnHunt("all")
NextRefresh()
ok, detail = Agrees(HORDE[1], "all")
check("the period changed: the rows of all time", ok, detail)
OnHunt("week")

-- A member arrives with a journal: the guild's lists count it.
Mock.SetGuildRoster({ { guid = S.guid, rank = 0 }, { guid = T.guid, rank = 3 }, { guid = U.guid, rank = 3 } })
S.fire("GUILD_ROSTER_UPDATE")
T.fire("GUILD_ROSTER_UPDATE")
U.login()
advance(30)
KillingBlow(U, HORDE[5])
Mock.advanceUntil(function() return S.db().authors[U.guid] ~= nil and (S.db().authors[U.guid].head or 0) >= 1 end, 900)
NextRefresh()
ok, detail = Agrees(HORDE[5], "week")
local held = S.db().authors[U.guid]
check("a member who arrives: its kills are on the board", ok and HuntRow(Tail(HORDE[5].guid)) ~= nil,
	("%s; held %s head %s, in scope %s, member %s"):format(detail, tostring(held ~= nil), tostring(held and held.head),
		tostring(ns.Records.Scope()[U.guid] ~= nil), tostring(ns.Identity.MemberByTail(Tail(U.guid)) ~= nil)))

--------------------------------------------------------------------------------
section("The price on each head: every path that changes a bounty")
--------------------------------------------------------------------------------

local enemy = { tail = Tail(HORDE[1].guid), name = HORDE[1].name, class = HORDE[1].class, race = HORDE[1].race, level = 60 }
local function Price(list)
	local row = HuntRow(enemy.tail, list)
	return row and row.bountyText or nil
end
-- What the card says of the bounty: the price and its poster, or none.
local function CardSays(copper)
	local written = Card(enemy.tail).written
	if not copper then return Said(written, L.LOOK_NO_BOUNTY) end
	return Said(written, L.LOOK_BOUNTY_BY:format(UI.Money(copper), UI.NameOfTail(Tail(S.guid))))
end
local function BountiesListed(id)
	for _, bounty in ipairs(Bounty.List("open")) do
		if bounty.id == id then return true end
	end
	return false
end

-- A new bounty.
local id = Bounty.Post(enemy, 5 * GOLD, 30, "1")
NextRefresh()
check("a new bounty: its price in the Hunt row and on the card, open on the Bounties tab", Price() == UI.Money(5 * GOLD)
	and CardSays(5 * GOLD) and BountiesListed(id), tostring(Price()))

-- A share of the pot.
T.ns.Bounty.Share(id, 2 * GOLD)
Mock.advanceUntil(function() local b = Bounty.Get(id) return b and Bounty.Pot(b) == 7 * GOLD end, 120)
NextRefresh()
check("a share of the pot: the price follows", Price() == UI.Money(7 * GOLD) and CardSays(7 * GOLD), tostring(Price()))

-- A kill alone: it waits for a word, the price stays (1.0.12: a bounty
-- fills at its first proven kill).
KillingBlow(T, HORDE[1])
Mock.advanceUntil(function() local b = Bounty.Get(id) return b and #b.claims == 1 end, 120)
NextRefresh()
check("a kill alone: it waits for a word, the price stays in the row and on the card", Price() == UI.Money(7 * GOLD)
	and CardSays(7 * GOLD) and BountiesListed(id) and Bounty.IsWaiting(Bounty.Get(id).claims[1]), tostring(Price()))

-- Its poster validates the kill: filled, no price any more.
Bounty.Decide(Bounty.Get(id).claims[1], "v")
NextRefresh()
check("a validation that fills it: no price any more, nor on the card", Price() == "" and CardSays(nil) and not BountiesListed(id),
	tostring(Price()))

-- Its poster contests the kill: the bounty is open again, its price back.
Bounty.Decide(Bounty.Get(id).claims[1], "x")
NextRefresh()
check("a decision that contests it: the price is back", Price() == UI.Money(7 * GOLD) and BountiesListed(id), tostring(Price()))

-- Withdrawn: no price.
Bounty.Withdraw(id)
NextRefresh()
check("withdrawn: no price", Price() == "" and not BountiesListed(id), tostring(Price()))

-- One that runs out of time.
for _, client in ipairs({ S, T, U }) do client.ns.Bounty.DAY = 60 end
local short = Bounty.Post(enemy, GOLD, 1, "1")
NextRefresh()
local priced = Price() == UI.Money(GOLD)
advance(70)
NextRefresh()
check("out of time: the price goes when it ends", priced and Price() == "" and not BountiesListed(short), tostring(Price()))
for _, client in ipairs({ S, T, U }) do client.ns.Bounty.DAY = 86400 end

-- One share contested (1.0.12): a death two players hold fills a bounty;
-- its poster contests the only other player's share, the claim is alone:
-- the bounty opens again, its price back. The share given back: gone again.
do
	Mock.AddPlayer(Guid(161), { name = "Grizzek Rotmaw", class = "WARLOCK", race = "Scourge", faction = "Horde" })
	local spoils = { guid = Guid(161), tail = Tail(Guid(161)), name = "Grizzek Rotmaw", class = "WARLOCK", race = "Scourge", level = 60 }
	local function PriceOn()
		local row = HuntRow(spoils.tail)
		return row and row.bountyText or nil
	end
	local function CardOn(copper)
		local written = Card(spoils.tail).written
		if not copper then return Said(written, L.LOOK_NO_BOUNTY) end
		return Said(written, L.LOOK_BOUNTY_BY:format(UI.Money(copper), UI.NameOfTail(Tail(S.guid))))
	end
	local spoilsId = Bounty.Post(spoils, 4 * GOLD, 30, "1")
	NextRefresh()
	-- Bran's assist (an HK without the killing blow), then Cass's killing
	-- blow in the same second: one death. As the game says them, the counter
	-- moving with them: a client whose counter moved behind its back takes it
	-- for a crash at its next login.
	T.state.target = spoils.guid
	T.fire("UNIT_DIED", spoils.guid)
	GainHK(T)
	KillingBlow(U, spoils)
	local filledAtOnce = Mock.advanceUntil(function()
		local b = Bounty.Get(spoilsId)
		return b and b.status == "filled" and b.claims[1] and #b.claims[1].beneficiaries == 2
	end, 120)
	NextRefresh()
	local gone = PriceOn() == "" and CardOn(nil) and not BountiesListed(spoilsId)
	Bounty.DecideShare(Bounty.Get(spoilsId).claims[1], Tail(T.guid), "x")
	NextRefresh()
	check("a share contested that leaves the claim alone: the bounty opens again, its price back in the row and on the card",
		filledAtOnce and gone and PriceOn() == UI.Money(4 * GOLD) and CardOn(4 * GOLD) and BountiesListed(spoilsId)
		and Bounty.IsWaiting(Bounty.Get(spoilsId).claims[1]), ("%s %s %s"):format(tostring(filledAtOnce), tostring(gone), tostring(PriceOn())))
	Bounty.DecideShare(Bounty.Get(spoilsId).claims[1], Tail(T.guid), "v")
	NextRefresh()
	check("the share given back: the bounty filled again, its price gone", PriceOn() == "" and CardOn(nil) and not BountiesListed(spoilsId),
		tostring(PriceOn()))
	PaysAll(S)
end

--------------------------------------------------------------------------------
section("A new week")
--------------------------------------------------------------------------------

-- Past the weekly reset, the week's lists start again.
local untilReset = Stats.WeekStart(Stats.CurrentWeek() + 1) - Mock.Server()
advance(untilReset + 60)
NextRefresh()
local fresh = Truth(Tail(HORDE[1].guid), "week")
check("a new week: the week's board starts again", fresh == 0 and HuntRow(Tail(HORDE[1].guid)) == nil, tostring(fresh))
OnHunt("all")
NextRefresh()
ok, detail = Agrees(HORDE[1], "all")
check("and all time keeps everything", ok, detail)

--------------------------------------------------------------------------------
section("The roster: what changes, and who is only online")
--------------------------------------------------------------------------------

local updates, onlines = 0, 0
ns.Hook("RosterUpdated", function() updates = updates + 1 end)
ns.Hook("RosterOnline", function() onlines = onlines + 1 end)
local function PlayersRow(name)
	UI.SelectTab("players")
	for _, data in ipairs(Data(board.tabFrames.players.view)) do
		if data.name == name then return data end
	end
	return nil
end
local function RosterRead()
	S.fire("GUILD_ROSTER_UPDATE")
	advance(15)
	NextRefresh()
end

-- A promotion: the rank shows at the next refresh.
local roster = Mock.GuildRoster()
for _, entry in ipairs(roster) do
	if entry.guid == T.guid then entry.rank = 1 end
end
Mock.SetGuildRoster(roster)
local before = updates
RosterRead()
local rankName = ns.Identity.MemberByTail(Tail(T.guid)).rankName
local row = PlayersRow(T.name)
check("a promotion: the roster tells it, the Players row says the new rank", updates > before and row ~= nil
	and type(row.subText) == "string" and row.subText:find(rankName, 1, true) == 1, row and row.subText)

-- A member who logs out: who is online alone changed; nothing is rebuilt
-- for it, the footer follows.
local updatesBefore, onlinesBefore = updates, onlines
U.logout()
RosterRead()
check("a member who logs out: only who is online changed, the footer says it", updates == updatesBefore
	and onlines > onlinesBefore and board.footer.text == UI.SyncText(ns.Sync.Status()), board.footer.text)

-- A read that changes nothing tells nothing.
updatesBefore, onlinesBefore = updates, onlines
RosterRead()
check("a read that changes nothing: neither is told", updates == updatesBefore and onlines == onlinesBefore)

-- A member who leaves: the Players tab no longer lists it.
Mock.SetGuildRoster({ { guid = S.guid, rank = 0 }, { guid = T.guid, rank = 1 } })
before = updates
RosterRead()
check("a member who leaves: the roster tells it, the Players tab no longer lists it", updates > before and PlayersRow(U.name) == nil)

--------------------------------------------------------------------------------
section("After login: the aggregates made a slice at a time")
--------------------------------------------------------------------------------

-- A long journal of a former member (1,000 kills), so that its aggregate
-- takes several slices; each slice is one timer of the fake client,
-- spaced by a hundredth of a second so that the test sees between them.
local FORMER, FORMER2 = Guid(950), Guid(951)
local function KillLine(seq, t)
	return ns.Records.EncodeKill({ type = "K", seq = seq, t = t, bucket = "w", how = "kb", vtail = Tail(HORDE[6].guid),
		vname = HORDE[6].name, vclass = "HUNTER", vrace = "Tauren", vlevel = 60, mapID = 1424, x = 0.5, y = 0.5, lifeHK = seq })
end
S.logout()
advance(5)
for _, guid in ipairs({ FORMER, FORMER2 }) do
	local log = {}
	local t0 = Mock.Server() - 3 * 86400
	for seq = 1, 1000 do log[seq] = KillLine(seq, t0 + seq) end
	-- What the next login reads: the saved data kept at logout.
	S.saved.authors[guid] = { log = log, head = 1000, count = 1000 }
end
S.onBoot = function(_, env)
	local after = env.C_Timer.After
	env.C_Timer.After = function(delay, fn) return after(delay == 0 and 0.01 or delay, fn) end
end
S.login()
ns = S.ns
Stats, Bounty = ns.Stats, ns.Bounty
local function Upvalue(fn, name)
	for index = 1, 255 do
		local key, value = debug.getupvalue(fn, index)
		if not key then return nil end
		if key == name then return value end
	end
end
local function Warm() return Upvalue(Stats.AuthorAggregate, "warm") end
local function Making(guid)
	local warm = Warm()
	return warm ~= nil and warm.job ~= nil and warm.job.guid == guid
end
local function Midway(guid)
	return Mock.advanceUntil(function() return Making(guid) and Warm().job.seq > 1 end, 30, 0.01)
end
-- A kill of a long journal that comes in while its aggregate is made.
local function Arrives(guid, seq)
	local line = KillLine(seq, Mock.Server() - 3600)
	ns.Records.Store(guid, seq, line, "author")
	ns.Fire("RecordStored", guid, seq, ns.Records.Decode(line), line, false)
end
check("right after login the bounties wait for the aggregates", Bounty.Waiting() == true and Warm() == nil)
-- The journals are made in pairs' order: the two long ones are put first.
Mock.advanceUntil(function() return Warm() ~= nil end, 5, 0.01)
do
	local queue = Warm().queue
	for index = #queue, 1, -1 do
		if queue[index] == FORMER or queue[index] == FORMER2 then table.remove(queue, index) end
	end
	queue[#queue + 1] = FORMER2
	queue[#queue + 1] = FORMER
end
local settings = S.db().settings
local feed = settings.killfeed
-- The kill feed off: the line that comes is dropped with the part made, and
-- the aggregate is made again from nothing; asked for while it is, it is
-- finished at once.
settings.killfeed = false
local midway = Midway(FORMER)
Arrives(FORMER, 1001)
local dropped = not Making(FORMER)
local remade = Midway(FORMER)
local kills = remade and Stats.Character(FORMER, "all", "all").kills or nil
check("a line come while its journal's aggregate is being made starts it again", midway and dropped)
check("asked for in the middle of being made, an aggregate is finished at once, the new line in it: never a part of it",
	remade and kills == 1001 and not Making(FORMER), tostring(kills))
-- The kill feed on: its line for that kill gives the score against the
-- enemy, from the aggregate, made at once with the line in it.
settings.killfeed = true
local midway2 = Midway(FORMER2)
Arrives(FORMER2, 1001)
local made = Upvalue(Stats.AuthorAggregate, "cache").authors[FORMER2]
local score = made and made.kills and #made.kills or nil
check("the kill feed's line asks for the aggregate being made: made at once, the new line in it",
	midway2 and score == 1001 and not Making(FORMER2) and Stats.Character(FORMER2, "all", "all").kills == 1001, tostring(score))
settings.killfeed = feed
Mock.advanceUntil(function() return Warm() == nil end, 60, 0.01)
advance(2)
check("once they are made, the bounties are ready", Bounty.Waiting() == false)

-- Every aggregate made a slice at a time is the one made at once.
do
	local warmed = {}
	for guid in pairs(S.db().authors) do warmed[guid] = Stats.Character(guid, "all", "all") end
	Stats.Invalidate()
	local same = true
	for guid, numbers in pairs(warmed) do
		local again = Stats.Character(guid, "all", "all")
		if again.kills ~= numbers.kills or again.deaths ~= numbers.deaths or again.kb ~= numbers.kb then same = false end
	end
	check("each aggregate made in slices is the one made at once", same)
end
S.onBoot = nil
S.db().authors[FORMER], S.db().authors[FORMER2] = nil, nil
Stats.Invalidate()

--------------------------------------------------------------------------------
section("Right after login: the bounties wait, nothing is lost")
--------------------------------------------------------------------------------

-- While this client waits for its aggregates (the first seconds after a
-- login), what a member does is held, and told once they are made: a new
-- bounty is news once, its price on the board; a kill of its target alone
-- in a page waits for a word, then fills it once validated (1.0.12); a kill
-- of before it was posted never does.
Mock.SetGuildRoster({ { guid = S.guid, rank = 0 }, { guid = T.guid, rank = 3 }, { guid = U.guid, rank = 3 } })
for _, client in ipairs({ S, T }) do client.fire("GUILD_ROSTER_UPDATE") end
U.login()
advance(30)
S.logout()
advance(5)
do
	-- A long journal again, so that the wait lasts a few slices.
	local log = {}
	local t0 = Mock.Server() - 3 * 86400
	for seq = 1, 1000 do log[seq] = KillLine(seq, t0 + seq) end
	S.saved.authors[FORMER] = { log = log, head = 1000, count = 1000 }
end
S.onBoot = function(_, env)
	local after = env.C_Timer.After
	env.C_Timer.After = function(delay, fn) return after(delay == 0 and 0.01 or delay, fn) end
end
S.login()
ns = S.ns
Stats, Bounty, UI, L = ns.Stats, ns.Bounty, ns.UI, ns.L
local news = { posted = 0, feed = 0 }
ns.Hook("BountyPosted", function() news.posted = news.posted + 1 end)
ns.Hook("BountyFeed", function(kind) if kind == "posted" then news.feed = news.feed + 1 end end)
local function PriceOf(tail, list)
	local found = HuntRow(tail, list)
	return found and found.bountyText or nil
end
-- HORDE[5] was killed by Cass before: that kill never fills a bounty posted after it.
local quarry = { tail = Tail(HORDE[5].guid), name = HORDE[5].name, class = HORDE[5].class, race = HORDE[5].race, level = 60 }
-- A live line read before the roster says who sends it is dropped, and
-- comes with the sync later: the bounty is posted once it is read.
Mock.advanceUntil(function() return ns.Identity.RosterKnown() and ns.Identity.MemberByTail(Tail(T.guid)) ~= nil end, 5, 0.01)
local quarryId = T.ns.Bounty.Post(quarry, 3 * GOLD, 30, "1")
local come = Mock.advanceUntil(function() return Holds(T) end, 5, 0.01)
local waited = Bounty.Waiting() == true
local untold = news.posted == 0
check("a bounty posted while this client waits for its aggregates: held, not told yet", quarryId ~= nil and come and waited and untold,
	("id %s, come %s, waiting %s, told %d"):format(tostring(quarryId), tostring(come), tostring(waited), news.posted))
check("the Bounties tab opened meanwhile lists it: made at once", BountiesListed(quarryId))
Mock.advanceUntil(function() return not Bounty.Waiting() end, 30, 0.01)
NextRefresh()
S.slash("")
board = S.env.KilledBySavagesFrame
OnHunt("all")
NextRefresh()
check("once they are made, the new bounty is news once, open, its price on the board", news.posted == 1 and news.feed == 1
	and BountiesListed(quarryId) and PriceOf(quarry.tail) == UI.Money(3 * GOLD),
	("told %d, feed %d, price %s"):format(news.posted, news.feed, tostring(PriceOf(quarry.tail))))

-- A kill of the target that comes in a page: heard of nothing live.
S.prefixes.KBS = nil
KillingBlow(U, HORDE[5])
NextRefresh()
local open = BountiesListed(quarryId)
S.prefixes.KBS = deaf
-- The next live line shows the gap: the client asks for the page.
KillingBlow(U, HORDE[6])
Mock.advanceUntil(function() return Holds(U) end, 900)
NextRefresh()
local paged = Bounty.Get(quarryId)
check("a kill of the target alone come in a page: the claim waits for a word, the bounty open, its price kept", open and paged ~= nil
	and #paged.claims == 1 and Bounty.IsWaiting(paged.claims[1]) and BountiesListed(quarryId) and PriceOf(quarry.tail) == UI.Money(3 * GOLD),
	tostring(PriceOf(quarry.tail)))
-- Its poster validates it: filled, the price gone.
T.ns.Bounty.Decide(T.ns.Bounty.Get(quarryId).claims[1], "v")
Mock.advanceUntil(function() return Holds(T) end, 30)
NextRefresh()
check("its poster's validation, come live: the bounty filled, its price gone", not BountiesListed(quarryId)
	and PriceOf(quarry.tail) == "" and Bounty.Get(quarryId).status == "filled", tostring(PriceOf(quarry.tail)))
PaysAll(T)

-- A line replaced by its author's copy: it now says a kill of a target.
local second = { tail = Tail(HORDE[2].guid), name = HORDE[2].name, class = HORDE[2].class, race = HORDE[2].race, level = 60 }
local secondId = T.ns.Bounty.Post(second, 2 * GOLD, 30, "1")
Mock.advanceUntil(function() return Holds(T) end, 30)
advance(2)
KillingBlow(U, HORDE[3])
Mock.advanceUntil(function() return Holds(U) end, 30)
NextRefresh()
local secondPriced = PriceOf(second.tail) == UI.Money(2 * GOLD) and BountiesListed(secondId)
do
	local seq = S.db().authors[U.guid].head
	local record = ns.Records.Get(U.guid, seq)
	record.vtail, record.vname, record.vclass, record.vrace = second.tail, HORDE[2].name, HORDE[2].class, HORDE[2].race
	local text = ns.Records.EncodeKill(record)
	ns.Records.Store(U.guid, seq, text, "author")
	ns.Fire("RecordStored", U.guid, seq, ns.Records.Decode(text), text, true)
end
NextRefresh()
local ok2, detail2 = Agrees(HORDE[2], "all")
local ok3, detail3 = Agrees(HORDE[3], "all")
local replacedClaim = Bounty.Get(secondId) and Bounty.Get(secondId).claims[1]
check("a line replaced by its author's copy, a kill of the target alone now: its claim waits, the price kept, the rows and cards follow",
	secondPriced and replacedClaim ~= nil and Bounty.IsWaiting(replacedClaim) and BountiesListed(secondId)
	and PriceOf(second.tail) == UI.Money(2 * GOLD) and ok2 and ok3, detail2 .. "; " .. detail3)
-- That claim validated by this client, a herald (Bran's copy of the line
-- still says the other target): filled, the price gone.
Bounty.Decide(Bounty.Get(secondId).claims[1], "v")
NextRefresh()
check("the replaced line's claim validated: the bounty filled, its price gone", not BountiesListed(secondId) and PriceOf(second.tail) == "",
	tostring(PriceOf(second.tail)))
S.onBoot = nil
S.db().authors[FORMER] = nil
Stats.Invalidate()

--------------------------------------------------------------------------------
section("A bounty held on one member's word: shown once its author says it (1.0.12)")
--------------------------------------------------------------------------------

-- Bran prices a head while this client is away, and leaves; this client
-- comes back and takes Bran's journal from Cass alone: the bounty counts
-- for nothing yet, no price on the board. Bran back, asked again for the
-- page, his copy says the same: the price shows, the Bounties tab lists it.
do
	local vexa = { tail = Tail(HORDE[6].guid), name = HORDE[6].name, class = HORDE[6].class, race = HORDE[6].race, level = 60 }
	S.logout()
	advance(5)
	local heldId = T.ns.Bounty.Post(vexa, 2 * GOLD, 30, "1")
	local relayed = Mock.advanceUntil(function()
		local cassCopy = U.db().authors[T.guid]
		return cassCopy ~= nil and cassCopy.head == T.db().authors[T.guid].head
	end, 60)
	T.logout()
	advance(5)
	S.login()
	ns = S.ns
	Stats, Bounty, UI, L = ns.Stats, ns.Bounty, ns.UI, ns.L
	local taken = Mock.advanceUntil(function() return Holds(T) end, 600)
	Mock.advanceUntil(function() return not Bounty.Waiting() end, 60)
	S.slash("")
	board = S.env.KilledBySavagesFrame
	OnHunt("all")
	NextRefresh()
	local oSeq = S.db().authors[T.guid].head
	local unsureBy = ns.Records.Unsure(T.guid, oSeq)
	check("a bounty whose line came from one member alone: not shown, no price on the board", relayed and taken and unsureBy ~= nil
		and Bounty.Get(heldId) == nil and not BountiesListed(heldId) and PriceOf(vexa.tail) == "",
		("%s %s %s %s"):format(tostring(relayed), tostring(taken), tostring(unsureBy ~= nil), tostring(PriceOf(vexa.tail))))
	T.login()
	local said = Mock.advanceUntil(function() return ns.Records.Unsure(T.guid, oSeq) == nil end, 300)
	NextRefresh()
	check("its author back, his copy says the same: the bounty shows, its price on the board", said and BountiesListed(heldId)
		and PriceOf(vexa.tail) == UI.Money(2 * GOLD), ("%s %s"):format(tostring(said), tostring(PriceOf(vexa.tail))))
	-- Withdrawn, so that what follows sees the board it saw before.
	T.ns.Bounty.Withdraw(heldId)
	Mock.advanceUntil(function() return Holds(T) end, 30)
	NextRefresh()
end

--------------------------------------------------------------------------------
section("A page received: folded when it comes after what was read, made again otherwise")
--------------------------------------------------------------------------------

-- The aggregate a journal has in the cache, held against the one made from
-- nothing: every number and every list the same.
local function Same(a, b, path, seen)
	if type(a) ~= "table" or type(b) ~= "table" then
		if a == b then return true end
		return false, ("%s: %s / %s"):format(path, tostring(a), tostring(b))
	end
	seen = seen or {}
	if seen[a] == b then return true end
	seen[a] = b
	for key, value in pairs(a) do
		local same, where = Same(value, b[key], path .. "." .. tostring(key), seen)
		if not same then return false, where end
	end
	for key in pairs(b) do
		if a[key] == nil then return false, path .. "." .. tostring(key) .. " only in the one made from nothing" end
	end
	return true
end
local function MadeRight(guid)
	local statsCache = Upvalue(Stats.AuthorAggregate, "cache")
	local kept = statsCache.authors[guid]
	if not kept then return false, "nothing cached" end
	statsCache.authors[guid] = nil
	local anew = Stats.AuthorAggregate(guid)
	statsCache.authors[guid] = kept
	return Same(kept, anew, "aggregate")
end
local function DeathsAgree(foe)
	local tail = Tail(foe.guid)
	local _, deaths = Truth(tail, "all")
	local found = HuntRow(tail, "killers")
	return found ~= nil and found.count == deaths, ("killers' row %s truth %d"):format(tostring(found and found.count), deaths)
end
-- The seq of the newest kill of an enemy in a journal Ilda holds.
local function LastKillOf(guid, foe)
	local tail, last = Tail(foe.guid), nil
	ns.Records.Each(guid, function(record, _, seq)
		if record.type == "K" and record.vtail == tail then last = seq end
	end)
	return last
end

-- Ilda away while Bran plays and posts a bounty, and Cass kills its target
-- alone: at her next login her copies of their journals are caught up by
-- pages, all of them after what her aggregates of them read.
S.logout()
advance(5)
KillingBlow(T, HORDE[4])
KillingBlow(T, HORDE[4])
DiedTo(T, HORDE[3])
T.state.lifetime = T.state.lifetime + 5
T.ns.Records.AppendOwn({ type = "M", t = Mock.Server(), instanceID = 30, duration = 900, winner = 1, hk = 5, kb = 1, deaths = 2,
	honor = 120, lifeHK = T.state.lifetime, live = 0, mapID = 1459, lines = {} })
local away = { tail = Tail(HORDE[1].guid), name = HORDE[1].name, class = HORDE[1].class, race = HORDE[1].race, level = 60 }
local awayId = T.ns.Bounty.Post(away, 4 * GOLD, 30, "1")
advance(5)
KillingBlow(U, HORDE[1])
advance(5)
S.login()
ns = S.ns
Stats, Bounty, UI, L = ns.Stats, ns.Bounty, ns.UI, ns.L
-- A view right after login asks for their aggregates: made from the copies held.
local behind = Stats.Character(T.guid, "all", "b").kills
Stats.Character(U.guid, "all", "all")
-- Which journals had a page folded (Cass's own page replaces the line
-- forged above, on Ilda's copy: that one is read again).
local foldedFor = {}
local pageStored = Stats.PageStored
Stats.PageStored = function(guid, seqs)
	local folds = S.counter("stats.pageFolded")
	pageStored(guid, seqs)
	if S.counter("stats.pageFolded") > folds then foldedFor[guid] = true end
end
Mock.advanceUntil(function() return Holds(T) and Holds(U) end, 300)
Stats.PageStored = pageStored
NextRefresh()
S.slash("")
board = S.env.KilledBySavagesFrame
OnHunt("all")
NextRefresh()
do
	local killsOk, killsSay = Agrees(HORDE[4], "all")
	local deaths, deathsSay = DeathsAgree(HORDE[3])
	local rightT, whereT = MadeRight(T.guid)
	local rightU, whereU = MadeRight(U.guid)
	local match = Stats.Character(T.guid, "all", "b").kills
	check("pages of after what the aggregates read: folded, the rows, the cards and the match's count say them, the same as made from nothing",
		foldedFor[T.guid] and killsOk and deaths and rightT and rightU and match == behind + 5,
		("folded %s; %s; %s; %s; %s; match %d was %d"):format(tostring(foldedFor[T.guid]), killsSay, deathsSay, tostring(whereT),
			tostring(whereU), match, behind))
	local claimed = Bounty.Get(awayId)
	check("a bounty and a kill alone of its target, both come in pages: the claim waits for a word, the price on the board",
		claimed ~= nil and claimed.status == "open" and #claimed.claims == 1 and Bounty.IsWaiting(claimed.claims[1])
		and BountiesListed(awayId) and PriceOf(away.tail) == UI.Money(4 * GOLD),
		("%s, price %s"):format(tostring(claimed and claimed.status), tostring(PriceOf(away.tail))))
	-- Its poster validates it, live: filled, no price any more.
	T.ns.Bounty.Decide(T.ns.Bounty.Get(awayId).claims[1], "v")
	Mock.advanceUntil(function() return Holds(T) end, 30)
	NextRefresh()
	local filled = Bounty.Get(awayId)
	check("then its poster's validation: filled, no price on the board",
		filled ~= nil and filled.status == "filled" and not BountiesListed(awayId) and PriceOf(away.tail) == "",
		("%s, price %s"):format(tostring(filled and filled.status), tostring(PriceOf(away.tail))))
	PaysAll(T)
end

-- A page that fills a hole under what the aggregate read: made again.
do
	local author = S.db().authors[T.guid]
	local seq = LastKillOf(T.guid, HORDE[4])
	local line = author.log[seq]
	author.log[seq] = nil
	ns.Records.Recount(author)
	ns.Fire("JournalChanged", T.guid)
	NextRefresh()
	local without = HuntRow(Tail(HORDE[4].guid)).count
	local folded = S.counter("stats.pageFolded")
	ns.Records.Store(T.guid, seq, line, "page")
	ns.Fire("JournalChanged", T.guid, { seq })
	NextRefresh()
	local killsOk, killsSay = Agrees(HORDE[4], "all")
	local right, where = MadeRight(T.guid)
	check("a page that fills a hole under what the aggregate read: made again, the row and the card say it, the same as made from nothing",
		S.counter("stats.pageFolded") == folded and killsOk and HuntRow(Tail(HORDE[4].guid)).count == without + 1 and right,
		killsSay .. "; " .. tostring(where))
end

-- A page from its author that replaces a line: no seqs come with it, the
-- journal is read again.
do
	local seq = LastKillOf(T.guid, HORDE[4])
	local record = ns.Records.Get(T.guid, seq)
	record.vtail, record.vname, record.vclass, record.vrace = Tail(HORDE[1].guid), HORDE[1].name, HORDE[1].class, HORDE[1].race
	local text = ns.Records.EncodeKill(record)
	local stored, how = ns.Records.Store(T.guid, seq, text, "author")
	ns.Fire("JournalChanged", T.guid)
	NextRefresh()
	local four, fourSay = Agrees(HORDE[4], "all")
	local one, oneSay = Agrees(HORDE[1], "all")
	local right, where = MadeRight(T.guid)
	check("a page from its author that replaces a line: made again, the rows and the cards say it", stored and how == "replaced"
		and four and one and right, fourSay .. "; " .. oneSay .. "; " .. tostring(where))
end

--------------------------------------------------------------------------------
section("The lists of all time from each journal's scores; records read when asked for")
--------------------------------------------------------------------------------

-- A battleground death of Ilda's: the lists of all time keep it apart from
-- the world's, as a week's do.
ns.Records.AppendOwn({ type = "D", t = Mock.Server(), bucket = "b", ktail = Tail(HORDE[2].guid), kname = HORDE[2].name,
	kclass = HORDE[2].class, krace = HORDE[2].race, kkind = "p", spell = "Frappe mortelle", sub = "Pic de Dun Baldar",
	lifeHK = S.state.lifetime })
advance(1)

-- The lists of all time as they were made before: every kill and death of
-- every journal read, one by one.
local function ReadVictims(bucket)
	local byTail = {}
	for guid in pairs(ns.Records.Scope()) do
		for _, item in ipairs(Stats.AuthorAggregate(guid).kills) do
			local record = item.record
			if record.vtail and (bucket == "all" or record.bucket == bucket) then
				local victim = byTail[record.vtail]
				if not victim then
					victim = { count = 0, kb = 0, by = {}, byCount = 0 }
					byTail[record.vtail] = victim
				end
				victim.count = victim.count + 1
				if record.how == "kb" or record.how == "pet" then victim.kb = victim.kb + 1 end
				if not victim.by[guid] then victim.by[guid], victim.byCount = true, victim.byCount + 1 end
				if not victim.lastAt or record.t >= victim.lastAt then victim.lastAt, victim.name, victim.level = record.t, record.vname, record.vlevel end
			end
		end
	end
	return byTail
end
local function ReadKillers(bucket)
	local byKey = {}
	for guid in pairs(ns.Records.Scope()) do
		for _, item in ipairs(Stats.AuthorAggregate(guid).deaths) do
			local record = item.record
			local key, _, name = Stats.Culprit(record)
			if key and (bucket == "all" or record.bucket == bucket) then
				local killer = byKey[key]
				if not killer then
					killer = { count = 0, victims = {}, victimCount = 0 }
					byKey[key] = killer
				end
				killer.count = killer.count + 1
				if not killer.victims[guid] then killer.victims[guid], killer.victimCount = true, killer.victimCount + 1 end
				if not killer.lastAt or record.t >= killer.lastAt then killer.lastAt, killer.name = record.t, name or killer.name end
			end
		end
	end
	return byKey
end
local function Size(set)
	local n = 0
	for _ in pairs(set) do n = n + 1 end
	return n
end
for _, bucket in ipairs({ "all", "w", "b" }) do
	local read, rows = ReadVictims(bucket), Stats.Victims("all", bucket)
	local same, where = #rows == Size(read), ("%d rows, %d read"):format(#rows, Size(read))
	for _, entry in ipairs(rows) do
		local truth = read[entry.tail]
		if not truth or truth.count ~= entry.count or truth.kb ~= entry.kb or truth.byCount ~= entry.byCount
			or truth.lastAt ~= entry.lastAt or truth.name ~= entry.name or truth.level ~= entry.level then
			same, where = false, ("%s: %s/%s"):format(tostring(entry.name), tostring(entry.count), tostring(truth and truth.count))
		end
	end
	check(("the enemies most killed of all time, bucket %s: what reading every kill says"):format(bucket), same and (#rows > 0 or bucket == "b"), where)
	local readK, rowsK = ReadKillers(bucket), Stats.Killers("all", bucket)
	same, where = #rowsK == Size(readK), ("%d rows, %d read"):format(#rowsK, Size(readK))
	for _, culprit in ipairs(rowsK) do
		local truth = readK[culprit.key]
		if not truth or truth.count ~= culprit.count or truth.victimCount ~= culprit.victimCount or truth.lastAt ~= culprit.lastAt
			or truth.name ~= culprit.name then
			same, where = false, ("%s: %s/%s"):format(tostring(culprit.name), tostring(culprit.count), tostring(truth and truth.count))
		end
	end
	check(("who kills us the most of all time, bucket %s: what reading every death says"):format(bucket), same and #rowsK > 0, where)
end

-- No aggregate keeps a record: what its lists need is in the items and the
-- scores of the week, and the record is read again when asked for.
do
	local OLD = Guid(960)
	local line = ns.Records.EncodeKill({ type = "K", seq = 1, t = Mock.Server() - 5 * 7 * 86400, bucket = "w", how = "kb",
		vtail = Tail(HORDE[6].guid), vname = HORDE[6].name, vclass = "HUNTER", vrace = "Tauren", vlevel = 60, mapID = 1424,
		x = 0.5, y = 0.5, lifeHK = 1 })
	ns.Records.Store(OLD, 1, line, "page")
	local oldItem = Stats.AuthorAggregate(OLD).kills[1]
	local from = Stats.CurrentWeek() - 1
	local old, recent = 0, 0
	for _, agg in pairs(Upvalue(Stats.AuthorAggregate, "cache").authors) do
		for _, list in ipairs({ agg.kills, agg.deaths }) do
			for _, item in ipairs(list) do
				if rawget(item, "record") ~= nil then
					if Stats.WeekIndex(item.t) < from then old = old + 1 else recent = recent + 1 end
				end
			end
		end
		-- The last meetings as two numbers by enemy, the matches as their lines.
		for tail, at in pairs(agg.metAt) do
			if type(at) ~= "number" or type(agg.metSeq[tail]) ~= "number" then old = old + 1 end
		end
		for _, text in ipairs(agg.matches) do
			if type(text) ~= "string" then old = old + 1 end
		end
	end
	check("no aggregate keeps a decoded record, this week's nor an older one's; one is read again when asked for", old == 0 and recent == 0
		and oldItem ~= nil and rawget(oldItem, "record") == nil and oldItem.record.vtail == Tail(HORDE[6].guid),
		("old %d, recent %d"):format(old, recent))
	S.db().authors[OLD] = nil
	Stats.Invalidate(OLD)
end

-- Read when asked for: the feed's rows, the last kills, the last meeting.
do
	local right = true
	for _, said in ipairs(Stats.Feed(10, "all", "all")) do
		if type(said.record) ~= "table" or said.record.t ~= said.t or (said.record.type ~= "K" and said.record.type ~= "D") then right = false end
	end
	for _, kill in ipairs(Stats.LastKills(T.guid, 3)) do
		local record = ns.Records.Get(T.guid, kill.seq)
		if not record or kill.record.vtail ~= record.vtail or kill.record.t ~= kill.t then right = false end
	end
	local tail, newest = Tail(HORDE[4].guid), nil
	for guid in pairs(ns.Records.Scope()) do
		ns.Records.Each(guid, function(record)
			local meets = (record.type == "K" and record.vtail == tail) or (record.type == "D" and (record.ktail == tail or record.otail == tail))
			if meets and record.bucket ~= "b" and (not newest or record.t > newest) then newest = record.t end
		end)
	end
	local met = Stats.LastMet(tail)
	check("the feed's rows, the last kills and the last meeting: their records read when asked for, the journals' own", right
		and met ~= nil and met.t == newest, ("%s / %s"):format(tostring(met and met.t), tostring(newest)))
end

-- A record gone under an item still held (a purge, before the views are
-- made again): what the item knows, no error.
do
	local item = Stats.AuthorAggregate(T.guid).kills[1]
	local author = S.db().authors[T.guid]
	local line = author.log[item.seq]
	author.log[item.seq] = nil
	local read, stand = pcall(function() return item.record end)
	author.log[item.seq] = line
	check("a record gone under an item still held: what the item knows, no error", read and type(stand) == "table" and stand.t == item.t)
end

--------------------------------------------------------------------------------
section("Packed pages: held for the login's walks, then only while read")
--------------------------------------------------------------------------------

-- A former member's old journal, two pages of 200 kills packed before the
-- logout. The next login unpacks each page once for the warm-up and the
-- bounties' first index together, whatever the garbage collector does
-- between two slices; once that index is made, a page is kept only while
-- something reads it, and read again when asked for.
do
	local OLDP = Guid(970)
	local t0 = Mock.Server() - 4 * 7 * 86400
	for seq = 1, 400 do ns.Records.Store(OLDP, seq, KillLine(seq, t0 + seq), "page") end
	local packedBefore = ns.Records.PackPage(OLDP, 1) and ns.Records.PackPage(OLDP, 2)
	S.logout()
	advance(5)
	S.onBoot = function(_, env)
		local after = env.C_Timer.After
		env.C_Timer.After = function(delay, fn) return after(delay == 0 and 0.01 or delay, fn) end
	end
	S.login()
	ns = S.ns
	Stats, Bounty = ns.Stats, ns.Bounty
	local Records = ns.Records
	local function Unpacks() return S.counter("records.unpacked") end
	local function Held() return Upvalue(Records.UnpackPage, "heldPages") end
	local base = Unpacks()
	local heldAtLogin = type(Held()) == "table"
	local collections = 0
	local done = Mock.advanceUntil(function()
		collectgarbage("collect")
		collections = collections + 1
		return Warm() == nil and not Bounty.Waiting() and ns.Identity.RosterKnown()
	end, 60, 0.01)
	Bounty.List()
	local author = S.db().authors[OLDP]
	check("after login each packed page is unpacked once for the warm-up and the bounties' index, a collection between slices or not",
		packedBefore and heldAtLogin and done and collections > 10 and Unpacks() - base == 2
		and Stats.Character(OLDP, "all", "all").kills == 400,
		("%d unpacks, %d collections"):format(Unpacks() - base, collections))
	collectgarbage("collect")
	collectgarbage("collect")
	check("once the bounties are indexed, the pages held for it go, and a page nothing reads is let go", Held() == nil
		and author.pages[1] and not Records.Unpacked(author, 1) and not Records.Unpacked(author, 2))
	local record = Records.Get(OLDP, 150)
	check("a record of a page let go reads right: the page unpacked again", record ~= nil and record.lifeHK == 150
		and record.t == t0 + 150 and Unpacks() - base == 3)

	-- A walk keeps the page it reads, whatever the collector does meanwhile.
	local function Walk(label)
		collectgarbage("collect")
		collectgarbage("collect")
		local first, lines, right = Unpacks(), 0, true
		Records.EachText(OLDP, function(text, seq)
			lines = lines + 1
			if seq % 50 == 0 then
				collectgarbage("collect")
				collectgarbage("collect")
			end
			if seq <= 400 and text ~= KillLine(seq, t0 + seq) then right = false end
		end)
		check(label, right and lines == author.count and Unpacks() - first == 2,
			("%d lines of %d, %d unpacks"):format(lines, author.count, Unpacks() - first))
	end
	Walk("a walk of a journal unpacks each page once and keeps it while it reads it, every line right")
	-- A journal with far more room than records is walked by what it holds.
	Records.Store(OLDP, 5000, KillLine(5000, t0 + 5000), "page")
	Walk("a sparse journal's walk too: each page unpacked once, read twice")
	check("that journal is walked as a sparse one", Records.Sparse(author))

	-- A page read from the journal, then packed: the same records.
	for seq = 401, 600 do Records.Store(OLDP, seq, KillLine(seq, t0 + seq), "page") end
	local plain = Records.Get(OLDP, 450)
	local packedNow = Records.PackPage(OLDP, 3)
	local again = Records.Get(OLDP, 450)
	check("a page packed after it was read gives the same records", packedNow and author.pages[3] ~= nil and author.log[450] == nil
		and plain ~= nil and again ~= nil and again.lifeHK == plain.lifeHK and again.t == plain.t)
	S.onBoot = nil
	S.db().authors[OLDP] = nil
	Stats.Invalidate(OLDP)
end

--------------------------------------------------------------------------------
section("The board closed")
--------------------------------------------------------------------------------

-- The board of this session (the login made new ones).
UI, L = ns.UI, ns.L
KillingBlow(S, HORDE[1])
S.slash("")
board = S.env.KilledBySavagesFrame
UI.Hide()
KillingBlow(S, HORDE[1])
S.slash("")
OnHunt("all")
NextRefresh()
ok, detail = Agrees(HORDE[1], "all")
check("reopened after a kill made while it was closed: the board says it", ok, detail)

-- Closed, the board lets its hunting lists go: they are made again at the
-- next opening, though nothing came in between.
do
	local victims = Stats.Victims("all", "all")
	local kept = Stats.Victims("all", "all") == victims
	-- The game runs the frame's OnHide when it hides; the mock leaves it to us.
	UI.Hide()
	if board.scripts.OnHide then board.scripts.OnHide(board) end
	S.slash("")
	OnHunt("all")
	NextRefresh()
	check("closed, the board lets its hunting lists go: made again at the next opening", kept and Stats.Victims("all", "all") ~= victims)
end

--------------------------------------------------------------------------------
section("The time that passes, the board open: every age and time left it shows")
--------------------------------------------------------------------------------

-- The game's frames while the board is open: its OnUpdate each step, the
-- timers between. Nothing else happens meanwhile: what the board shows of
-- the time must change by itself.
local function Live(seconds, step)
	step = step or 1
	local lived = 0
	while lived < seconds do
		local slice = math.min(step, seconds - lived)
		advance(slice)
		lived = lived + slice
		if board:IsShown() and board.scripts.OnUpdate then board.scripts.OnUpdate(board, slice) end
	end
end
-- Until an instant of the server's clock, the last seconds one at a time.
local function LiveUntil(at, step)
	local left = at - Mock.Server()
	if left > 5 then Live(left - 5, step or 60) end
	Live(math.max(0, at - Mock.Server()), 1)
end

-- Bran's count of honorable kills moved with the battleground forged above,
-- unknown to his addon (in game the match's kills come with it): his addon
-- is told, so that his kills below are one line each, and his journal's
-- counts follow each other.
do
	local fn = T.ns.Detect.OnKillsChanged
	for index = 1, 255 do
		local key = debug.getupvalue(fn, index)
		if not key then break end
		if key == "lastHK" then debug.setupvalue(fn, index, T.state.lifetime) end
	end
	T.ns.Db.Character(T.guid).lifeHK = T.state.lifetime
end

-- Enemies of their own, so that nothing the journals hold of the others
-- moves the board meanwhile.
local function Stranger(n, name, class, race)
	Mock.AddPlayer(Guid(n), { name = name, class = class, race = race, faction = "Horde" })
	return { guid = Guid(n), tail = Tail(Guid(n)), name = name, class = class, race = race, level = 60 }
end
local function BountyRow(bountyId)
	for _, data in ipairs(Data(board.tabFrames.bounties.list)) do
		if data.id == bountyId then return data end
	end
	return nil
end
local function SeenOf(bountyId)
	local found = BountyRow(bountyId)
	return found and found.seenText
end
local function OnBounties(view, bountyId)
	UI.SelectTab("bounties")
	local frame = board.tabFrames.bounties
	frame.view, frame.selected, frame.sheetClosed = view, bountyId, false
	UI.Refresh()
end
local function SheetSays(fragment)
	return Said(board.sheet and board.sheet.written, fragment)
end

-- Seen on a plate: "near" for 30 seconds, then "in your zone" with its age,
-- which moves on, then where it was seen once ten minutes have passed.
do
	local orrin = Stranger(141, "Orrin Blackfen", "WARLOCK", "Scourge")
	ns.Prefs.Set("bountyNear", true)
	local orrinId = Bounty.Post(orrin, 3 * GOLD, 7, "1")
	NextRefresh()
	OnBounties("open", orrinId)
	S.state.nameplates = { nameplate1 = orrin.guid }
	S.fire("NAME_PLATE_UNIT_ADDED", "nameplate1")
	S.state.nameplates = {}
	local seenAt = Mock.Server()
	local function Says(where, age) return L.BOUNTY_SEEN_AGO:format(where, UI.Ago(age)) end
	local near = SeenOf(orrinId) == L.BOUNTY_PRESENCE_NEAR and SheetSays(L.LOOK_SEEN:format(L.BOUNTY_PRESENCE_NEAR))
	LiveUntil(seenAt + 35)
	local zone = SeenOf(orrinId) == Says(L.BOUNTY_PRESENCE_ZONE, Mock.Server() - seenAt)
		and SheetSays(L.LOOK_SEEN:format(Says(L.BOUNTY_PRESENCE_ZONE, Mock.Server() - seenAt)))
	check("seen on a plate: near you, then in your zone 30 seconds later, on the list and its card, with no event",
		near and zone, tostring(SeenOf(orrinId)))
	LiveUntil(seenAt + 90)
	local minute = SeenOf(orrinId) == Says(L.BOUNTY_PRESENCE_ZONE, 90)
	LiveUntil(seenAt + 150)
	local minutes = SeenOf(orrinId) == Says(L.BOUNTY_PRESENCE_ZONE, 150)
		and SheetSays(L.LOOK_SEEN:format(Says(L.BOUNTY_PRESENCE_ZONE, 150)))
	check("its age moves on by itself: 1 min, then 2 min", minute and minutes, tostring(SeenOf(orrinId)))
	LiveUntil(seenAt + 610)
	local where = ns.BountyWatch.MapName(S.state.mapID) or L.BOUNTY_PRESENCE_ELSEWHERE
	check("ten minutes later, no longer in your zone: where it was seen, and when", SeenOf(orrinId) == Says(where, 610)
		and not SeenOf(orrinId):find(L.BOUNTY_PRESENCE_ZONE, 1, true), tostring(SeenOf(orrinId)))
	-- Its sighting moves on each minute: the next ones are alone on the list.
	Bounty.Withdraw(orrinId)
	NextRefresh()
end

-- The time left: days while there is a day and more, then hours.
do
	local kael = Stranger(142, "Kael Duskmere", "PALADIN", "BloodElf")
	local kaelId = Bounty.Post(kael, 2 * GOLD, 3, "1")
	NextRefresh()
	OnBounties("open", kaelId)
	local ends = Bounty.Get(kaelId).ends
	local two = BountyRow(kaelId).endsText == L.LOOK_LEFT_DAYS:format(2)
	LiveUntil(ends - 2 * 86400 + 3, 300)
	local one = BountyRow(kaelId).endsText == L.LOOK_LEFT_DAYS:format(1)
	LiveUntil(ends - 86400 + 3, 300)
	local hours = BountyRow(kaelId).endsText == L.LOOK_LEFT_HOURS:format(24)
	check("the time left: 2 d, 1 d a day later, then 24 h once less than a day is left, with no event", two and one and hours,
		("%s %s %s"):format(tostring(two), tostring(one), tostring(BountyRow(kaelId).endsText)))
	LiveUntil(ends - 23 * 3600 + 3)
	check("an hour later: 23 h", BountyRow(kaelId).endsText == L.LOOK_LEFT_HOURS:format(23), tostring(BountyRow(kaelId).endsText))
	Bounty.Withdraw(kaelId)
	NextRefresh()
end

-- A filled bounty leaves the "Filled" view when its time there is over.
do
	local varok = Stranger(143, "Varok Hollowthorn", "ROGUE", "Orc")
	Bounty.FILLED_KEEP = 90
	local varokId = Bounty.Post(varok, GOLD, 7, "1")
	Mock.advanceUntil(function() return T.ns.Bounty.ForTarget(varok.tail) ~= nil end, 60)
	-- A kill in the second of the posting is not one of its kills. Alone, it
	-- waits for a word (1.0.12): its poster validates it.
	advance(5)
	KillingBlow(T, varok)
	Mock.advanceUntil(function() local b = Bounty.Get(varokId) return b and #b.claims == 1 end, 60)
	Bounty.Decide(Bounty.Get(varokId).claims[1], "v")
	Mock.advanceUntil(function() local b = Bounty.Get(varokId) return b and b.status == "filled" end, 60)
	OnBounties("filled", varokId)
	local closedAt = Bounty.Get(varokId).closedAt or Mock.Server()
	local listed = BountyRow(varokId) ~= nil
	LiveUntil(closedAt + 85)
	local stays = BountyRow(varokId) ~= nil
	LiveUntil(closedAt + 100)
	check("a filled bounty leaves the Filled view when its time there is over, with no event", listed and stays
		and BountyRow(varokId) == nil, ("%s %s %s"):format(tostring(listed), tostring(stays), tostring(BountyRow(varokId) ~= nil)))
	Bounty.FILLED_KEEP = 7 * 86400
	PaysAll(S)
	NextRefresh()
end

-- Seen elsewhere, then the player walks into that zone: the board says so
-- at once, not when the age next moves on.
do
	local nyx = Stranger(144, "Nyx Ashgrove", "PRIEST", "Scourge")
	local nyxId = Bounty.Post(nyx, GOLD, 7, "1")
	Mock.advanceUntil(function() return T.ns.Bounty.ForTarget(nyx.tail) ~= nil end, 60)
	T.ns.Prefs.Set("bountyNear", true)
	local home = S.state.mapID
	T.state.mapID = home + 1
	T.state.nameplates = { nameplate1 = nyx.guid }
	T.fire("NAME_PLATE_UNIT_ADDED", "nameplate1")
	T.state.nameplates = {}
	local saidAt = Mock.Server()
	advance(1)
	OnBounties("open", nyxId)
	LiveUntil(saidAt + 302)
	local function Says(where) return L.BOUNTY_SEEN_AGO:format(where, UI.Ago(Mock.Server() - saidAt)) end
	local elsewhere = SeenOf(nyxId) == Says(ns.BountyWatch.MapName(home + 1) or L.BOUNTY_PRESENCE_ELSEWHERE)
	S.state.mapID = home + 1
	S.fire("ZONE_CHANGED_NEW_AREA")
	local at = SeenOf(nyxId) == Says(L.BOUNTY_PRESENCE_ZONE)
	Live(5)
	check("seen elsewhere, then walked into that zone: in your zone at once", elsewhere and at
		and SeenOf(nyxId) == Says(L.BOUNTY_PRESENCE_ZONE), tostring(SeenOf(nyxId)))
	S.state.mapID, T.state.mapID = home, home
	S.fire("ZONE_CHANGED_NEW_AREA")
	Bounty.Withdraw(nyxId)
	NextRefresh()
end

-- An announcement whose event comes to pass: past on the News tab, and out
-- of the count on its button, with no event.
do
	local NewsT = T.ns.News
	-- Bran publishes: an officer for it.
	local ranks = Mock.GuildRoster()
	for _, entry in ipairs(ranks) do
		if entry.guid == T.guid then entry.rank = 1 end
	end
	Mock.SetGuildRoster(ranks)
	T.state.rank = 1
	T.fire("GUILD_ROSTER_UPDATE")
	S.fire("GUILD_ROSTER_UPDATE")
	advance(15)
	local first = NewsT.Publish({ title = "Raid at the mill", when = Mock.Server() + 90 })
	Mock.advanceUntil(function() return ns.News.Get(first.id) ~= nil end, 30)
	UI.SelectTab("guild")
	NextRefresh()
	local badge = board.tabButtons.news.badge
	local counted = badge and badge.count == 1
	LiveUntil(first.when + 2)
	check("an announcement whose event passes leaves the count on its button, with no event", counted and badge.count == 0,
		("%s then %s"):format(tostring(counted), tostring(badge and badge.count)))
	local duel = NewsT.Publish({ title = "Duel night", when = Mock.Server() + 90 })
	Mock.advanceUntil(function() return #ns.News.Unseen() > 0 end, 30)
	UI.SelectTab("news")
	local function WhenOf(newsId)
		for _, newsRow in ipairs(board.tabFrames.news.rows or {}) do
			if newsRow.id == newsId and newsRow:IsShown() then return newsRow.when.text end
		end
		return nil
	end
	local coming = WhenOf(duel.id) == ns.Theme.DayTime(duel.when)
	LiveUntil(duel.when + 2)
	check("on the News tab, an event that comes to pass is written past, with no event", coming
		and WhenOf(duel.id) == L.NEWS_WHEN_PAST:format(ns.Theme.DayTime(duel.when)), tostring(WhenOf(duel.id)))
end

-- A time written today, its hour alone: from midnight on, its day.
do
	UI.SelectTab("guild")
	UI.SetPeriod("all")
	KillingBlow(S, HORDE[2])
	NextRefresh()
	local function Newest()
		local best
		for _, data in ipairs(Data(board.tabFrames.guild.view)) do
			if data.author == S.guid and (not best or data.t > best.t) then best = data end
		end
		return best
	end
	local newest = Newest()
	local parts = os.date("*t", newest.t)
	local midnight = os.time({ year = parts.year, month = parts.month, day = parts.day + 1, hour = 0, min = 0, sec = 0 })
	local today = newest.time == os.date("%H:%M", newest.t)
	LiveUntil(midnight + 3, 600)
	check("a kill of today, its hour alone on the Guild tab, then its day from midnight on, with no event", today
		and Newest().time == os.date("%d/%m", newest.t), ("%s then %s"):format(newest.time, tostring(Newest().time)))
end

--------------------------------------------------------------------------------
section("Who a member is: a profile that changes, and every view that shows it")
--------------------------------------------------------------------------------

-- A profile of a member's as its author says it: its own, changed as given.
local function SaysProfile(client, change)
	local profile = {}
	for key, value in pairs(client.ns.Records.OwnProfile()) do profile[key] = value end
	for key, value in pairs(change or {}) do profile[key] = value end
	S.fire("CHAT_MSG_ADDON", "KBS", ("P^%s^%s"):format(Tail(client.guid), client.ns.Records.EncodeProfile(profile)), "GUILD", client.key)
end
UI.SetPeriod("all")
UI.SetBucket("all")

-- A new alias: the Players tab names the player by it.
do
	local named = PlayersRow(T.name) ~= nil
	T.ns.Identity.SetAlias("Le Gris")
	Mock.advanceUntil(function() return (S.db().authors[T.guid].profile or {}).alias == "Le Gris" end, 30)
	NextRefresh()
	check("a member's new alias: the Players tab names its player by it", named and PlayersRow("Le Gris") ~= nil
		and PlayersRow(T.name) == nil)
	T.ns.Identity.SetAlias("")
	Mock.advanceUntil(function() return (S.db().authors[T.guid].profile or {}).alias == nil end, 30)
	NextRefresh()
end

-- A new name in the profile (a character renamed): the Guild tab's feed.
do
	UI.SelectTab("guild")
	local function FeedNames(guid)
		local names = {}
		for _, data in ipairs(Data(board.tabFrames.guild.view)) do
			if data.author == guid then names[data.member] = true end
		end
		return names
	end
	local namesBefore = FeedNames(T.guid)[T.name]
	SaysProfile(T, { name = "Brann Tollow" })
	NextRefresh()
	local renamed = FeedNames(T.guid)
	SaysProfile(T)
	NextRefresh()
	check("a member's profile under a new name: the Guild tab's feed says it, and the old one again after", namesBefore
		and renamed["Brann Tollow"] and not renamed[T.name] and FeedNames(T.guid)[T.name])
end

-- A profile that says another player: the Me tab of that player counts the
-- character, its kills on its boards, then no longer.
local function Mine(guid)
	for _, data in ipairs(Data(board.tabFrames.me.view)) do
		if data.guid == guid then return true end
	end
	return false
end
local function OnMyBoard(foe)
	for _, data in ipairs(Data(board.tabFrames.me.boards.victims)) do
		if data.tail == Tail(foe.guid) then return true end
	end
	return false
end
do
	UI.SelectTab("me")
	local apart = not Mine(T.guid) and not OnMyBoard(HORDE[3])
	SaysProfile(T, { playerKey = ns.Identity.me.playerKey })
	NextRefresh()
	local joined = Mine(T.guid) and OnMyBoard(HORDE[3])
	SaysProfile(T)
	NextRefresh()
	check("a member's profile says my player: its character and its kills on my Me tab, then no longer", apart and joined
		and not Mine(T.guid) and not OnMyBoard(HORDE[3]), ("%s %s"):format(tostring(apart), tostring(joined)))
end

-- The bounties read who is whom: a kill by the poster's own player, on the
-- poster's gold alone, does nothing. Alone, the kill waits for a word
-- (1.0.12): its poster validates it, which fills the bounty.
local rhun = Stranger(145, "Rhun Ashfall", "SHAMAN", "Orc")
local rhunId = Bounty.Post(rhun, GOLD, 7, "1")
Mock.advanceUntil(function() return T.ns.Bounty.ForTarget(rhun.tail) ~= nil end, 60)
advance(5)
KillingBlow(T, rhun)
Mock.advanceUntil(function() local b = Bounty.Get(rhunId) return b and #b.claims == 1 end, 60)
Bounty.Decide(Bounty.Get(rhunId).claims[1], "v")
Mock.advanceUntil(function() local b = Bounty.Get(rhunId) return b and b.status == "filled" end, 60)
do
	local filled = Bounty.Get(rhunId).status == "filled"
	SaysProfile(T, { playerKey = ns.Identity.me.playerKey })
	advance(1)
	local own = Bounty.Get(rhunId).status == "open" and #Bounty.Get(rhunId).claims == 0
	SaysProfile(T)
	advance(1)
	check("the killer's profile says the poster's player: its kill on the poster's gold alone does nothing, its own profile again fills it",
		filled and own and Bounty.Get(rhunId).status == "filled", ("%s %s"):format(tostring(filled), tostring(own)))
end

-- A payment: the debt leaves the card (the kill validated above).
do
	NextRefresh()
	OnBounties("filled", rhunId)
	local line = L.BOUNTY_OWE_LINE:format(UI.Money(GOLD), UI.NameOfTail(Tail(T.guid)))
	local owing = SheetSays(line)
	local owes = Bounty.Debts(ns.Identity.me.tail)
	local debt
	for _, item in ipairs(owes) do
		if item.claim.bounty.id == rhunId then debt = item end
	end
	local paid = debt and Bounty.Paid(debt, debt.copper - debt.paid, "t")
	NextRefresh()
	check("a payment: what I owed for the bounty leaves its card", owing and paid and not SheetSays(line), ("%s %s"):format(tostring(owing),
		tostring(paid)))
end

-- A kill's hour on the bounty's card: the hour alone today, its day from
-- midnight on, with no event.
do
	OnBounties("filled", rhunId)
	local claimAt = Bounty.Get(rhunId).claims[1].t
	local hourOnly = L.BOUNTY_CLAIM_LINE:format(os.date("%H:%M", claimAt), "")
	local withDay = L.BOUNTY_CLAIM_LINE:format(os.date("%d/%m %H:%M", claimAt), "")
	local today = SheetSays(hourOnly) and not SheetSays(withDay)
	local parts = os.date("*t", claimAt)
	local midnight = os.time({ year = parts.year, month = parts.month, day = parts.day + 1, hour = 0, min = 0, sec = 0 })
	LiveUntil(midnight + 2, 600)
	check("a kill's line on a bounty's card: its hour alone today, then its day from midnight on, with no event", today
		and SheetSays(withDay), ("%s %s"):format(tostring(today), tostring(SheetSays(withDay))))
end

-- A profile change missed live, then a page of the journal, all of whose
-- lines were held already: it adds none, and brings the profile. The player
-- it says is another: that player's Me tab counts the character from then on.
do
	UI.SelectTab("me")
	local apartFirst = not Mine(T.guid) and not OnMyBoard(HORDE[3])
	local tTail = Tail(T.guid)
	-- Page 1 of Bran's journal, asked as the client asks it: the holder by its
	-- name, the whisper from Ilda's.
	local function AskPage()
		S.ns.Sync.State().requests[tTail .. ":1"] = { tail = tTail, page = 1, holder = T.name, sentAt = Mock.Server(),
			deadline = Mock.Server() + 45 }
		local stored = S.counter("sync.pageStored")
		T.fire("CHAT_MSG_ADDON", "KBS", ("Q^%s^1"):format(tTail), "WHISPER", S.name)
		return Mock.advanceUntil(function() return S.counter("sync.pageStored") > stored end, 60)
	end
	-- A line replaced above by a copy that is not Bran's is put back by a first
	-- page: then every line of the page is held as Bran writes it.
	AskPage()
	NextRefresh()
	local function AsBranWrites()
		local copy = S.db().authors[T.guid].log
		for seq, text in pairs(T.db().authors[T.guid].log) do
			if copy[seq] ~= text then return false end
		end
		return true
	end
	local alike = AsBranWrites()
	local heardP = S.counter("sync.in.P")
	local journals = 0
	S.ns.Hook("JournalChanged", function(guid) if guid == T.guid then journals = journals + 1 end end)
	-- Said to no one: only Bran's own copy of its profile knows it.
	T.ns.Identity.me.playerKey = ns.Identity.me.playerKey
	T.ns.Records.OwnProfile()
	advance(5)
	NextRefresh()
	local unheard = not Mine(T.guid) and S.counter("sync.in.P") == heardP
	local heldCount = S.db().authors[T.guid].count
	local served = AskPage()
	NextRefresh()
	check("a page that adds no line brings its author's profile: the Me tab of the player it says counts the character and its kills",
		apartFirst and alike and unheard and served and journals == 0 and S.counter("sync.in.P") == heardP
		and S.db().authors[T.guid].count == heldCount and Mine(T.guid) and OnMyBoard(HORDE[3]), ("%s %s %s %s %d %s"):format(
		tostring(apartFirst), tostring(alike), tostring(unheard), tostring(served), journals, tostring(Mine(T.guid))))
	T.ns.Identity.Refresh()
	SaysProfile(T)
	NextRefresh()
	check("its own profile said again: the character leaves that Me tab", not Mine(T.guid) and not OnMyBoard(HORDE[3]))
end

--------------------------------------------------------------------------------
section("The board's filters, the roster, the guild, a journal's head said by its author")
--------------------------------------------------------------------------------

local function RosterNow()
	S.fire("GUILD_ROSTER_UPDATE")
	advance(15)
	NextRefresh()
end
local function Hunted(foe)
	for _, huntRow in ipairs(board.tabFrames.hunt.victimRows or {}) do
		if huntRow.tail == Tail(foe.guid) then return huntRow end
	end
	return nil
end

-- World, battlegrounds, both, the board open: each list what the journals say.
do
	OnHunt("all")
	local hunt = board.tabFrames.hunt
	local function Shown(rows)
		local set = {}
		for _, shownRow in ipairs(rows or {}) do
			if shownRow.tail then set[shownRow.tail] = shownRow.count end
		end
		return set
	end
	local right, where = true, ""
	for _, bucket in ipairs({ "w", "b", "all", "b", "w", "all" }) do
		UI.SetBucket(bucket)
		local victims, killers = Shown(hunt.victimRows), Shown(hunt.killerRows)
		local readV, readK = ReadVictims(bucket), ReadKillers(bucket)
		for tail, victim in pairs(readV) do
			if victims[tail] ~= victim.count then right, where = false, bucket .. " victims" end
		end
		for key, killer in pairs(readK) do
			if killers[key] ~= killer.count then right, where = false, bucket .. " killers" end
		end
		if Size(victims) ~= Size(readV) or Size(killers) ~= Size(readK) then right, where = false, bucket .. " sizes" end
	end
	check("world, battlegrounds, both, back and forth with the board open: each list what the journals say", right, where)
end

-- A character of my player who leaves the guild while my Me tab is shown.
do
	UI.SelectTab("me")
	SaysProfile(T, { playerKey = ns.Identity.me.playerKey })
	NextRefresh()
	local mine = Mine(T.guid) and OnMyBoard(HORDE[3])
	local ranks = Mock.GuildRoster()
	local left = {}
	for _, entry in ipairs(ranks) do
		if entry.guid ~= T.guid then left[#left + 1] = entry end
	end
	Mock.SetGuildRoster(left)
	RosterNow()
	local gone = not Mine(T.guid) and not OnMyBoard(HORDE[3])
	Mock.SetGuildRoster(ranks)
	RosterNow()
	SaysProfile(T)
	NextRefresh()
	check("a character of my player leaves the guild, my Me tab shown: its row and its kills leave it at once", mine and gone,
		("%s %s"):format(tostring(mine), tostring(gone)))
end

-- A character renamed: the roster says it, the card of a bounty it filled too.
do
	OnBounties("filled", rhunId)
	local was = SheetSays(T.name)
	Mock.AddPlayer(T.guid, { name = "Brann Tollow", class = "PRIEST", race = "Dwarf", faction = "Alliance", guild = GUILD, lifetime = 100 })
	RosterNow()
	local renamed = SheetSays("Brann Tollow")
	Mock.AddPlayer(T.guid, { name = T.name, class = "PRIEST", race = "Dwarf", faction = "Alliance", guild = GUILD, lifetime = 100 })
	RosterNow()
	check("a character renamed: the card of the bounty it filled names it as the roster does, at the next refresh", was and renamed
		and SheetSays(T.name), ("%s %s"):format(tostring(was), tostring(renamed)))
end

-- Out of the guild, then back in it, the board open.
do
	local sorn = Stranger(146, "Sorn Vale", "HUNTER", "Troll")
	local sornId = T.ns.Bounty.Post(sorn, GOLD, 7, "1")
	Mock.advanceUntil(function() return Bounty.Get(sornId) ~= nil end, 60)
	local function Listed()
		for _, bounty in ipairs(Bounty.List("open")) do
			if bounty.id == sornId then return true end
		end
		return false
	end
	-- The Guild tab's totals and the count of the header: the guild's, or the
	-- character's own out of it.
	local function GuildCounts()
		UI.SelectTab("guild")
		NextRefresh()
		local said = ("%s / %s"):format(tostring(board.tabFrames.guild.totals:GetText()), tostring(board.head.number:GetText()))
		OnHunt("all")
		return said
	end
	OnHunt("all")
	local inside = Listed() and Hunted(HORDE[3]) ~= nil
	local countsInside = GuildCounts()
	S.state.guild = nil
	S.fire("PLAYER_GUILD_UPDATE", "player")
	advance(15)
	NextRefresh()
	local outside = not Listed() and Hunted(HORDE[3]) == nil
	local countsOutside = GuildCounts()
	S.state.guild = GUILD
	S.fire("PLAYER_GUILD_UPDATE", "player")
	advance(15)
	NextRefresh()
	check("out of the guild its members' bounties and kills leave the board, back in it they are there again", inside and outside
		and Listed() and Hunted(HORDE[3]) ~= nil, ("%s %s"):format(tostring(inside), tostring(outside)))
	check("out of the guild the Guild tab's totals and the header's count are the character's own, back in it the guild's again",
		countsOutside ~= countsInside and GuildCounts() == countsInside, ("%s | %s"):format(countsInside, countsOutside))
	T.ns.Bounty.Withdraw(sornId)
	advance(5)
end

-- A line held above what its author says its journal holds.
local function Above(guid, change)
	local author = S.db().authors[guid]
	local seq = author.head + 1
	local record = { type = "K", seq = seq, t = Mock.Server() - 60, bucket = "w", how = "kb", vtail = Tail(HORDE[1].guid),
		vname = HORDE[1].name, vclass = HORDE[1].class, vrace = HORDE[1].race, vlevel = 60, mapID = 1424, x = 0.5, y = 0.5 }
	for key, value in pairs(change) do record[key] = value end
	ns.Records.Store(guid, seq, ns.Records.EncodeKill(record), "page")
	ns.Fire("JournalChanged", guid, { seq })
	NextRefresh()
	return seq
end
-- More than its counter allows: purged at the author's hello.
do
	OnHunt("all")
	local seq = Above(T.guid, { lifeHK = T.state.lifetime + 40 })
	local counted = Hunted(HORDE[1]) and Hunted(HORDE[1]).count
	T.ns.Sync.SendHello("test")
	advance(5)
	NextRefresh()
	ok, detail = Agrees(HORDE[1], "all")
	check("a line above its author's head that its counter does not allow: purged at the author's hello, the board loses it",
		S.db().authors[T.guid].log[seq] == nil and ok and Hunted(HORDE[1]).count == counted - 1, detail)
end
-- Within its counter (a session its author lost): kept, marked, and counted
-- as not confirmed.
do
	-- Its next hello, past the ten minutes a hello keeps from the one before.
	advance(601)
	local seq = Above(T.guid, { lifeHK = T.state.lifetime - 1 })
	local provisionalBefore = Stats.Character(T.guid, "all", "all").provisional
	T.ns.Sync.SendHello("test")
	advance(5)
	local author = S.db().authors[T.guid]
	check("a line above its author's head that its counter allows: kept at the hello, marked, and the stats count it as not confirmed",
		author.log[seq] ~= nil and (author.provisional or {})[seq] == true and Stats.Character(T.guid, "all", "all").provisional == provisionalBefore + 1,
		("%s %s"):format(tostring(provisionalBefore), tostring(Stats.Character(T.guid, "all", "all").provisional)))
	author.log[seq] = nil
	author.provisional = nil
	ns.Records.Recount(author)
	ns.Fire("JournalChanged", T.guid)
	NextRefresh()
end

--------------------------------------------------------------------------------
section("A page that comes while its journal's aggregate is made after login")
--------------------------------------------------------------------------------

-- A long journal with a hole low in it; the page brings the hole's line,
-- under what the aggregate read already, and lines above its head.
do
	local LATE = Guid(980)
	S.logout()
	advance(5)
	local log = {}
	local t0 = Mock.Server() - 2 * 86400
	for seq = 1, 1000 do
		if seq ~= 5 then log[seq] = KillLine(seq, t0 + seq) end
	end
	S.saved.authors[LATE] = { log = log, head = 1000, count = 999 }
	S.onBoot = function(_, env)
		local after = env.C_Timer.After
		env.C_Timer.After = function(delay, fn) return after(delay == 0 and 0.01 or delay, fn) end
	end
	S.login()
	ns = S.ns
	Stats, Bounty, UI, L = ns.Stats, ns.Bounty, ns.UI, ns.L
	Mock.advanceUntil(function() return Warm() ~= nil end, 5, 0.01)
	local queue = Warm().queue
	for index = #queue, 1, -1 do
		if queue[index] == LATE then table.remove(queue, index) end
	end
	queue[#queue + 1] = LATE
	local lateMidway = Mock.advanceUntil(function() return Making(LATE) and Warm().job.seq > 5 end, 30, 0.01)
	-- What a page does (Sync's StorePage): its lines stored, then told with their seqs.
	local seqs = { 5 }
	ns.Records.Store(LATE, 5, KillLine(5, t0 + 5), "page")
	for seq = 1001, 1010 do
		ns.Records.Store(LATE, seq, KillLine(seq, t0 + seq), "page")
		seqs[#seqs + 1] = seq
	end
	ns.Fire("JournalChanged", LATE, seqs)
	Mock.advanceUntil(function() return Warm() == nil end, 60, 0.01)
	local right, where = MadeRight(LATE)
	local lateKills = Stats.Character(LATE, "all", "all").kills
	check("a page come while its journal's aggregate is made, a line under what it read and lines above: the aggregate holds them all",
		lateMidway and right and lateKills == 1010, ("%s %s %s"):format(tostring(lateMidway), tostring(where), tostring(lateKills)))
	S.onBoot = nil
end

--------------------------------------------------------------------------------
section("The scores of a week: every path that changes them")
--------------------------------------------------------------------------------

-- Three members' journals, come as pages: two characters of one player and
-- a character of another, kills and deaths of this week, last week and the
-- week before, in the world and in battlegrounds; several members on one
-- enemy in the same second; culprits that are players, pets named with
-- their owner's tail, with its name alone, a pet nobody named; a death that
-- only repeats the one before, one to the member's own blow, deaths that
-- leave a culprit's class or race unsaid, records older than the one before
-- them; two culprits only two members met, one for each order of their
-- journals: the second member's deaths to them say a name before the
-- first member's newest and leave it unsaid twice after, say a class
-- before, leave it unsaid, say another after, say a race in the very
-- second of the first member's newest; and a culprit that kills both in the
-- same second, said under other names. The names, classes and races the
-- lists show must be those the deaths read one by one leave. After each path that
-- changes them, every list of this week and of last week, of each bucket,
-- for the guild, each character and each player, the enemies' cards and
-- the rivals' scores of a week are held against the journals read one
-- record at a time, past every cache.
S.slash("")
board = S.env.KilledBySavagesFrame
local WA, WB, WC = Guid(970), Guid(971), Guid(972)
local FENN, LISK = "Fenn#2002", "Lisk#3003"
local W = { [WA] = { name = "Aldo Fenn", key = FENN }, [WB] = { name = "Bryn Fenn", key = FENN }, [WC] = { name = "Corra Lisk", key = LISK } }
local WLIST = { WA, WB, WC }
local E1, E2, E3, E5 = HORDE[1], HORDE[2], HORDE[3], HORDE[5]
local E8, E9 = Stranger(147, "Dask Mirefang", "WARRIOR", "Orc"), Stranger(148, "Ulna Thornbrew", "DRUID", "Tauren")
local E10, E11 = Stranger(149, "Brak Emberfist", "SHAMAN", "Orc"), Stranger(150, "Fenra Ashveil", "HUNTER", "Troll")
do
	local ranks = Mock.GuildRoster()
	for _, guid in ipairs(WLIST) do
		Mock.AddPlayer(guid, { name = W[guid].name, class = "ROGUE", race = "Human", faction = "Alliance", guild = GUILD })
		ranks[#ranks + 1] = { guid = guid, rank = 3 }
	end
	Mock.SetGuildRoster(ranks)
	RosterNow()
end
local WEEK_S = 7 * 86400
local wk0 = Stats.WeekStart(Stats.CurrentWeek())
if Mock.Server() - wk0 < 3600 then advance(3600) end
local tw, tl, tOld = wk0 + 100, wk0 - WEEK_S + 100, wk0 - 2 * WEEK_S + 100

-- Fields given false are left unsaid.
local function Fill(r, more)
	for key, value in pairs(more or {}) do
		if value == false then r[key] = nil else r[key] = value end
	end
	return r
end
local function Kill(seq, t, foe, how, bucket, more)
	return ns.Records.EncodeKill(Fill({ type = "K", seq = seq, t = t, bucket = bucket, how = how, vtail = Tail(foe.guid), vname = foe.name,
		vclass = foe.class, vrace = foe.race, vlevel = 60, mapID = 1424, x = 0.4, y = 0.6, lifeHK = 500 + seq }, more))
end
local function Death(seq, t, bucket, more)
	return ns.Records.EncodeDeath(Fill({ type = "D", seq = seq, t = t, bucket = bucket, spell = "Frappe mortelle", mapID = 1424,
		x = 0.4, y = 0.6, lifeHK = 500 + seq }, more))
end
local function By(foe, more)
	return Fill({ ktail = Tail(foe.guid), kname = foe.name, kclass = foe.class, krace = foe.race, kkind = "p" }, more)
end
local function PetOf(foe, pet, byName)
	return { kname = pet, kkind = "e", otail = not byName and Tail(foe.guid) or nil, oname = foe.name, oclass = foe.class, orace = foe.race }
end
-- A battleground's scoreboard, its author's own numbers and the rows of
-- the other members on it; with no row, damage nor killing blow, a match
-- written with no scoreboard read.
local function Match(seq, t, instanceID, hk, rows)
	local scored = rows ~= nil
	return ns.Records.EncodeMatch({ seq = seq, t = t, instanceID = instanceID, duration = 600, winner = 1, hk = hk, kb = scored and 2 or 0,
		deaths = 1, honor = scored and 150 or 0, damage = scored and 40000 or nil, healing = scored and 2000 or nil, lifeHK = 500 + seq,
		live = 1, mapID = 1460, lines = rows })
end
local function Row(guid, hk, kb, deaths)
	return { tail = Tail(guid), name = W[guid].name, hk = hk, kb = kb, deaths = deaths, honor = 100 }
end
local lines = {
	[WA] = {
		Kill(1, tw + 10, E1, "kb", "w", { vsex = 2, vguild = "Blood Pact" }),
		Kill(2, tw + 20, E1, "assist", "w", { vlevel = false }),
		Kill(3, tw + 30, E2, "kb", "b"),
		Death(4, tw + 40, "w", By(E1, { ksex = 2, kguild = "Blood Pact" })),
		Death(5, tw + 42, "w", By(E1)),
		Death(6, tw + 60, "w", PetOf(E3, "Wolf")),
		Death(7, tw + 80, "b", By(E2)),
		Death(8, tw + 100, "w", { kname = "Imp", kkind = "e" }),
		Death(9, tw + 120, "w", PetOf(E5, "Cat", true)),
		Kill(10, tw + 130, E5, "kb", "w"),
		Death(11, tw + 140, "w", { ktail = Tail(WA), kname = "Aldo Fenn", kclass = "ROGUE", krace = "Human", kkind = "p" }),
		Kill(12, tl + 10, E1, "kb", "w", { vlevel = 58 }),
		Death(13, tl + 20, "w", By(E2)),
		Kill(14, tOld + 10, E1, "kb", "w"),
		Death(15, tOld + 20, "w", By(E1)),
		Kill(16, tw + 50, E3, "kb", "w"),
		Match(17, tw + 160, 30, 12, { Row(WB, 8, 1, 2), Row(WC, 7, 0, 3) }),
		Match(18, tl + 50, 31, 6, { Row(WC, 5, 1, 0) }),
	},
	[WB] = {
		Kill(1, tw + 10, E1, "assist", "w"),
		Kill(2, tw + 20, E1, "kb", "w", { vlevel = 61, vsex = 3 }),
		Death(3, tw + 60, "w", By(E5)),
		Death(4, tw + 70, "w", By(E1, { kname = "Gruk", kclass = "PALADIN", krace = "Troll" })),
		Death(5, tw + 90, "b", By(E1)),
		Death(6, tw + 95, "w", By(E1, { kname = false, kclass = false, krace = false, kguild = "Blood Pact" })),
		Kill(7, tw + 200, E1, "kb", "b"),
		Kill(8, tl + 15, E2, "kb", "w"),
		Death(9, tl + 25, "w", By(E1, { kclass = false, krace = false })),
		Death(10, tw + 400, "w", By(E3, { kname = "Moro", kclass = "MAGE", krace = "Scourge" })),
		Death(11, tw + 440, "w", By(E3, { kname = false, kclass = false, krace = false })),
		Death(12, tw + 500, "w", By(E8, { kname = "Dask", kclass = "SHAMAN", krace = "Troll" })),
		Death(13, tw + 520, "w", By(E8, { kname = false, kclass = false, krace = false })),
		Death(14, tw + 605, "w", By(E9, { kclass = "PRIEST", krace = "Goblin" })),
		Death(15, tw + 610, "w", By(E9, { kname = false, kclass = false, krace = false })),
		Death(16, tw + 620, "w", By(E9, { kname = false, kclass = false })),
		Death(17, tw + 630, "w", By(E9, { kname = false, krace = false })),
		Death(18, tw + 640, "w", By(E9, { kname = false, kclass = false, krace = false })),
		Death(19, tw + 650, "w", By(E9, { kname = false, kclass = false, krace = false })),
		Death(20, tw + 700, "w", By(E10, { kname = "Brak", kclass = "WARRIOR", krace = "Troll" })),
		Match(21, tw + 170, 30, 9, { Row(WA, 12, 2, 1) }),
	},
	[WC] = {
		Kill(1, tw + 10, E1, "kb", "w", { vguild = "Iron Horde" }),
		Death(2, tw + 80, "w", By(E1)),
		Death(3, tw + 300, "w", By(E1, { kname = false, kclass = false, krace = false })),
		Kill(4, tl + 10, E1, "assist", "w"),
		Death(5, tl + 30, "w", PetOf(E3, "Wolf")),
		Death(6, tw + 405, "b", By(E3)),
		Death(7, tw + 410, "w", By(E3)),
		Death(8, tw + 430, "w", By(E3, { kname = false, kclass = false, krace = false })),
		Death(9, tw + 510, "w", By(E8, { kclass = "PRIEST", krace = "Goblin" })),
		Death(10, tw + 515, "w", By(E8, { kname = false, kclass = false, krace = false })),
		Death(11, tw + 520, "w", By(E8, { kname = false, kclass = false })),
		Death(12, tw + 530, "w", By(E8, { kname = false, krace = false })),
		Death(13, tw + 540, "w", By(E8, { kname = false, kclass = false, krace = false })),
		Death(14, tw + 545, "w", By(E8, { kname = false, kclass = false, krace = false })),
		Death(15, tw + 600, "w", By(E9, { kname = "Ulna", kclass = "HUNTER", krace = "Orc" })),
		Death(16, tw + 620, "w", By(E9, { kname = false, kclass = false, krace = false })),
		Death(17, tw + 700, "w", By(E10)),
		Match(18, tw + 165, 30, 7),
		Death(19, tw + 720, "w", By(E11)),
		Kill(20, tw + 720, E11, "kb", "w"),
	},
}

-- A page of a journal: its lines stored, then told with their seqs.
local function Page(guid, from, upTo)
	local seqs = {}
	for seq = from, upTo do
		ns.Records.Store(guid, seq, lines[guid][seq], "page")
		seqs[#seqs + 1] = seq
	end
	local author = S.db().authors[guid]
	author.guild = GUILD
	author.profile = author.profile or { name = W[guid].name, class = "ROGUE", race = "Human", level = 60, playerKey = W[guid].key }
	ns.Fire("JournalChanged", guid, seqs)
end
-- A line come live from its author.
local function LiveLine(guid, seq, text, replaced)
	lines[guid][seq] = text
	ns.Records.Store(guid, seq, text, "author")
	ns.Fire("RecordStored", guid, seq, ns.Records.Decode(text), text, replaced or false)
end

-- The journals read one record at a time: the kills and the deaths of a
-- week, those that repeat the death before them and those to the member's
-- own blow left out, as the stats leave them out.
local Scoped = Upvalue(Upvalue(Stats.Victims, "MakeVictims"), "Scoped")
local function WeekRecords(guid, week, fn)
	local lastDeath
	ns.Records.Each(guid, function(record)
		if record.type == "D" and not ns.Records.NotPvp(record, guid) then
			local key = Stats.Culprit(record)
			if lastDeath and key and key == lastDeath.key and math.abs(record.t - lastDeath.t) <= 3 then return end
			lastDeath = { t = record.t, key = key }
			if Stats.WeekIndex(record.t) == week then fn(record) end
		elseif record.type == "K" and Stats.WeekIndex(record.t) == week then
			fn(record)
		end
	end)
end
-- The lists of a week as the board made them before it kept the scores of
-- a week: every record of every journal, one by one.
local function ReadWeek(week, bucket, filter)
	local victims, killers = {}, {}
	for _, guid in ipairs(Scoped(filter)) do
		WeekRecords(guid, week, function(record)
			if bucket ~= "all" and record.bucket ~= bucket then return end
			if record.type == "K" and record.vtail then
				local v = victims[record.vtail]
				if not v then
					v = { count = 0, kb = 0, by = {}, byCount = 0 }
					victims[record.vtail] = v
				end
				v.count = v.count + 1
				if record.how == "kb" or record.how == "pet" then v.kb = v.kb + 1 end
				if not v.by[guid] then v.by[guid], v.byCount = true, v.byCount + 1 end
				if not v.lastAt or record.t >= v.lastAt then
					v.lastAt, v.name, v.class, v.race, v.level = record.t, record.vname, record.vclass, record.vrace, record.vlevel
				end
				if record.vsex ~= nil and (not v.sexAt or record.t >= v.sexAt) then v.sex, v.sexAt = record.vsex, record.t end
				if record.vguild ~= nil and (not v.guildAt or record.t >= v.guildAt) then v.guild, v.guildAt = record.vguild, record.t end
			elseif record.type == "D" then
				local key, tail, name, class, race, kind, byPet = Stats.Culprit(record)
				if not key then return end
				local k = killers[key]
				if not k then
					k = { key = key, tail = tail, kind = kind, count = 0, victims = {}, victimCount = 0 }
					killers[key] = k
				end
				k.count = k.count + 1
				if not k.victims[guid] then k.victims[guid], k.victimCount = true, k.victimCount + 1 end
				if byPet then
					k.byPet = (k.byPet or 0) + 1
					if not k.petAt or record.t >= k.petAt then k.petAt, k.petName = record.t, record.kname end
				end
				if not k.lastAt or record.t >= k.lastAt then
					k.lastAt = record.t
					k.name, k.class, k.race = name or k.name, class or k.class, race or k.race
				end
				if record.ksex ~= nil and (not k.sexAt or record.t >= k.sexAt) then k.sex, k.sexAt = record.ksex, record.t end
				if record.kguild ~= nil and (not k.guildAt or record.t >= k.guildAt) then k.guild, k.guildAt = record.kguild, record.t end
			end
		end)
	end
	-- An owner named alone, into the player of that name, as the board does.
	local byName = {}
	for _, k in pairs(killers) do
		if k.tail and k.name then byName[k.name] = k end
	end
	for key, k in pairs(killers) do
		local into = key:sub(1, 5) == "name:" and byName[key:sub(6)] or nil
		if into then
			into.count, into.byPet = into.count + k.count, (into.byPet or 0) + (k.byPet or 0)
			for guid in pairs(k.victims) do
				if not into.victims[guid] then into.victims[guid], into.victimCount = true, into.victimCount + 1 end
			end
			if (k.lastAt or 0) > (into.lastAt or 0) then into.lastAt = k.lastAt end
			if k.petAt and (not into.petAt or k.petAt > into.petAt) then into.petAt, into.petName = k.petAt, k.petName end
			killers[key] = nil
		end
	end
	return victims, killers
end
local VFIELDS = { "count", "kb", "byCount", "lastAt", "name", "class", "race", "level", "sex", "sexAt", "guild", "guildAt" }
local KFIELDS = { "tail", "kind", "count", "victimCount", "lastAt", "name", "class", "race", "byPet", "petAt", "petName", "sex", "sexAt",
	"guild", "guildAt" }
local function RowsAgree(rows, read, fields, keyOf, label)
	if #rows ~= Size(read) then return false, ("%s: %d rows, %d read"):format(label, #rows, Size(read)) end
	for _, shown in ipairs(rows) do
		local truth = read[shown[keyOf]]
		if not truth then return false, ("%s: %s not read"):format(label, tostring(shown.name)) end
		for _, field in ipairs(fields) do
			if truth[field] ~= shown[field] then
				return false, ("%s: %s %s %s, read %s"):format(label, tostring(shown.name), field, tostring(shown[field]), tostring(truth[field]))
			end
		end
	end
	return true
end
-- The card's numbers of a week, per character: as Look's Score gives them.
local function ReadScore(tail, week, bucket, name)
	local killed, died = {}, {}
	for guid in pairs(ns.Records.Scope()) do
		WeekRecords(guid, week, function(record)
			if bucket ~= "all" and record.bucket ~= bucket then return end
			if record.type == "K" and record.vtail == tail then killed[guid] = (killed[guid] or 0) + 1 end
			if record.type == "D" then
				local key = Stats.Culprit(record)
				if key == tail or key == "name:" .. name then died[guid] = (died[guid] or 0) + 1 end
			end
		end)
	end
	return killed, died
end
local function SameCounts(a, b)
	for key, value in pairs(a) do
		if b[key] ~= value then return false end
	end
	return Size(a) == Size(b)
end
-- A character's rivals' scores of a week: as Moments' WeekScores gives them.
local function ReadRivals(guid, week)
	local byVictim, byCulprit, topKills, topDeaths = {}, {}, 0, 0
	WeekRecords(guid, week, function(record)
		if record.bucket == "b" then return end
		if record.type == "K" and record.vtail then
			byVictim[record.vtail] = (byVictim[record.vtail] or 0) + 1
			topKills = math.max(topKills, byVictim[record.vtail])
		elseif record.type == "D" then
			local key, tail = Stats.Culprit(record)
			if tail then
				byCulprit[key] = (byCulprit[key] or 0) + 1
				topDeaths = math.max(topDeaths, byCulprit[key])
			end
		end
	end)
	return byVictim, byCulprit, topKills, topDeaths
end
local FILTERS = { { label = "the guild" }, { label = "Aldo", filter = { guid = WA } }, { label = "Bryn", filter = { guid = WB } },
	{ label = "Corra", filter = { guid = WC } }, { label = "the Fenn player", filter = { playerKey = FENN } },
	{ label = "the Lisk player", filter = { playerKey = LISK } } }
-- Every list of this week and of last week, the cards, the rivals, the Hunt
-- tab's rows as shown: what the journals say.
local function WeekRight()
	local current = Stats.CurrentWeek()
	for _, period in ipairs({ "week", "last" }) do
		local week = period == "week" and current or current - 1
		for _, bucket in ipairs({ "w", "b", "all" }) do
			for _, f in ipairs(FILTERS) do
				local victims, killers = ReadWeek(week, bucket, f.filter)
				local label = ("%s %s %s"):format(period, bucket, f.label)
				local agree, where = RowsAgree(Stats.Victims(period, bucket, f.filter), victims, VFIELDS, "tail", "victims " .. label)
				if not agree then return false, where end
				agree, where = RowsAgree(Stats.Killers(period, bucket, f.filter), killers, KFIELDS, "key", "killers " .. label)
				if not agree then return false, where end
			end
			for _, foe in ipairs({ E1, E2, E3, E5, E8, E9, E10 }) do
				local scoreKills, scoreDeaths = ns.Look.Score(Tail(foe.guid), period, bucket, foe.name)
				local readKills, readDeaths = ReadScore(Tail(foe.guid), week, bucket, foe.name)
				if not (SameCounts(scoreKills, readKills) and SameCounts(scoreDeaths, readDeaths)) then
					return false, ("card of %s, %s %s"):format(foe.name, period, bucket)
				end
			end
		end
	end
	for _, guid in ipairs(WLIST) do
		local agg = Stats.AuthorAggregate(guid)
		for _, week in ipairs({ current, current - 1, current - 2 }) do
			local k1, d1, tk1, td1 = ns.Moments.WeekScores(agg, week)
			local k2, d2, tk2, td2 = ReadRivals(guid, week)
			if not (SameCounts(k1, k2) and SameCounts(d1, d2) and tk1 == tk2 and td1 == td2) then
				return false, ("rivals of %s, week %d"):format(W[guid].name, week - current)
			end
		end
	end
	for _, period in ipairs({ "week", "last" }) do
		OnHunt(period)
		NextRefresh()
		local victims = ReadWeek(period == "week" and current or current - 1, "all")
		local truth, huntRow = victims[Tail(E1.guid)], HuntRow(Tail(E1.guid))
		if (truth and truth.count) ~= (huntRow and huntRow.count) then
			return false, ("Hunt tab, %s: %s shown, %s read"):format(period, tostring(huntRow and huntRow.count), tostring(truth and truth.count))
		end
	end
	return true
end
local function AllMadeRight()
	for _, guid in ipairs(WLIST) do
		local right, where = MadeRight(guid)
		if not right then return false, W[guid].name .. ": " .. tostring(where) end
	end
	return true
end
-- The last meeting with each enemy, the journals read one record at a time:
-- a kill of it, a PvP death to it or its pet that does not only repeat the
-- one before, outside the battlegrounds; the newest of each journal, the
-- later one in the same second, and of the guild the first journal's of
-- the newest second. As Stats.LastMet tells it, journal and seq.
local MET_FOES = { E1, E2, E3, E5, E8, E9, E10, E11, HORDE[4], HORDE[6] }
local function MetRight()
	for _, foe in ipairs(MET_FOES) do
		local tail = Tail(foe.guid)
		local best, bestAuthor, bestSeq
		for guid in pairs(ns.Records.Scope()) do
			local at, atSeq, lastDeath
			ns.Records.Each(guid, function(record, _, seq)
				local meets
				if record.type == "K" then
					meets = record.vtail == tail
				elseif record.type == "D" and not ns.Records.NotPvp(record, guid) then
					local key = Stats.Culprit(record)
					if lastDeath and key and key == lastDeath.key and math.abs(record.t - lastDeath.t) <= 3 then return end
					lastDeath = { t = record.t, key = key }
					meets = record.ktail == tail or record.otail == tail
				elseif record.type == "W" then
					meets = record.ttail == tail
				end
				if meets and record.bucket ~= "b" and (not at or record.t >= at) then at, atSeq = record.t, seq end
			end)
			if at and (not best or at > best) then best, bestAuthor, bestSeq = at, guid, atSeq end
		end
		local record, author = Stats.LastMet(tail)
		if (record ~= nil) ~= (best ~= nil) or (record and (author ~= bestAuthor or record.seq ~= bestSeq or record.t ~= best)) then
			return false, ("last meeting of %s: seq %s of %s, read seq %s of %s"):format(foe.name, tostring(record and record.seq),
				tostring(author and W[author] and W[author].name or author), tostring(bestSeq),
				tostring(bestAuthor and W[bestAuthor] and W[bestAuthor].name or bestAuthor))
		end
	end
	return true
end
-- The scoreboards' credits as the board keeps them, against those made
-- again from every journal read anew: matches, rows taken, and the numbers
-- of each member by week and bucket.
local function CreditsDigest(credits)
	local rows = {}
	for tail, byWeek in pairs(credits.byTail) do
		for week, weekly in pairs(byWeek) do
			for _, bucket in ipairs({ "b", "w" }) do
				local counts = weekly[bucket]
				rows[#rows + 1] = ("%s %d %s %d %d %d"):format(tail, week, bucket, counts.hk, counts.kb, counts.deaths)
			end
		end
	end
	table.sort(rows)
	return ("%d matches, %d taken; %s"):format(#credits.matches, credits.absorbed, table.concat(rows, "; "))
end
local function CreditsRight()
	local statsCache = Upvalue(Stats.AuthorAggregate, "cache")
	local kept = CreditsDigest(Stats.MatchCredits())
	local authors, credits = statsCache.authors, statsCache.credits
	statsCache.authors, statsCache.credits = {}, nil
	local anew = CreditsDigest(Stats.MatchCredits())
	statsCache.authors, statsCache.credits = authors, credits
	if kept ~= anew then return false, ("credits kept: %s / read anew: %s"):format(kept, anew) end
	return true
end
-- A member's credits of a week in battlegrounds: hk, kb, deaths.
local function Credited(guid, week)
	local byWeek = Stats.MatchCredits().byTail[Tail(guid)]
	local counts = byWeek and byWeek[week] and byWeek[week].b
	return counts and ("%d %d %d"):format(counts.hk, counts.kb, counts.deaths) or "none"
end
-- What the aggregates keep besides the scores: the last meetings, and the
-- match lines the scoreboards are made from.
local function KeptRight()
	local right, where = MetRight()
	if not right then return false, where end
	return CreditsRight()
end

-- Pages of after what the aggregates read: folded.
for _, guid in ipairs(WLIST) do Page(guid, 1, 4) end
NextRefresh()
for _, guid in ipairs(WLIST) do Stats.AuthorAggregate(guid) end
do
	local folds = S.counter("stats.pageFolded")
	Page(WA, 5, #lines[WA])
	Page(WB, 5, #lines[WB])
	Page(WC, 5, #lines[WC])
	NextRefresh()
	local right, where = WeekRight()
	local rebuilt, madeWhere = AllMadeRight()
	local kept, keptWhere = KeptRight()
	local current = Stats.CurrentWeek()
	local boards = ("%s / %s / %s"):format(Credited(WB, current), Credited(WC, current), Credited(WC, current - 1))
	check("the scores of a week, pages of after what the aggregates read: folded, every list of this week and last week, the cards and the rivals say the journals, so do the last meetings and the scoreboards' credits",
		S.counter("stats.pageFolded") == folds + 3 and right and rebuilt and kept and boards == "9 2 1 / 7 0 3 / 5 1 0",
		("%d folds; %s; %s; %s; %s"):format(S.counter("stats.pageFolded") - folds, tostring(where), tostring(madeWhere), tostring(keptWhere), boards))
end

-- A kill and a death come live: folded.
do
	local folds = S.counter("stats.folded")
	LiveLine(WA, #lines[WA] + 1, Kill(#lines[WA] + 1, Mock.Server() - 5, E2, "kb", "w", { vsex = 2 }))
	LiveLine(WC, #lines[WC] + 1, Death(#lines[WC] + 1, Mock.Server() - 3, "w", By(E2, { kguild = "Kor'kron" })))
	LiveLine(WB, #lines[WB] + 1, Match(#lines[WB] + 1, Mock.Server() - 4, 32, 4, { Row(WA, 3, 0, 1) }))
	NextRefresh()
	local right, where = WeekRight()
	local rebuilt, madeWhere = AllMadeRight()
	local kept, keptWhere = KeptRight()
	local credit = Credited(WB, Stats.CurrentWeek())
	check("the scores of a week, a kill, a death and a match come live: folded, the lists, the cards, the rivals, the last meetings and the scoreboards' credits say them",
		S.counter("stats.folded") == folds + 3 and right and rebuilt and kept and credit == "13 4 2", ("%d folds; %s; %s; %s; %s"):format(
			S.counter("stats.folded") - folds, tostring(where), tostring(madeWhere), tostring(keptWhere), credit))
end

-- A line purged: the journal read again.
do
	local author = S.db().authors[WB]
	author.log[6], author.log[21] = nil, nil
	ns.Records.Recount(author)
	ns.Fire("JournalChanged", WB)
	NextRefresh()
	local right, where = WeekRight()
	local kept, keptWhere = KeptRight()
	local credit = Credited(WB, Stats.CurrentWeek())
	check("the scores of a week, a death and a match purged: the lists, the cards, the rivals, the last meetings and the scoreboards' credits lose them",
		right and kept and credit == "12 3 3", ("%s; %s; %s"):format(tostring(where), tostring(keptWhere), credit))
end

-- A line replaced by its author's copy, in a page and live, then a whole
-- journal replaced.
do
	local stored, how = ns.Records.Store(WC, 1, Kill(1, tw + 10, E3, "kb", "w"), "author")
	ns.Fire("JournalChanged", WC)
	NextRefresh()
	local right, where = WeekRight()
	local kept, keptWhere = KeptRight()
	LiveLine(WA, 2, Kill(2, tw + 20, E5, "kb", "w", { vlevel = 59 }), true)
	NextRefresh()
	local rightLive, whereLive = WeekRight()
	local keptLive, keptWhereLive = KeptRight()
	local replacement = { log = {}, head = 5, count = 5, guild = GUILD, profile = S.db().authors[WB].profile }
	replacement.log[1] = Kill(1, tw + 15, E2, "kb", "w")
	replacement.log[2] = Death(2, tw + 25, "w", By(E2))
	replacement.log[3] = Kill(3, tl + 40, E3, "assist", "w")
	replacement.log[4] = Death(4, tw + 35, "b", By(E3, { krace = false }))
	replacement.log[5] = Match(5, tw + 45, 33, 6, { Row(WC, 2, 0, 0) })
	S.db().authors[WB] = replacement
	ns.Fire("JournalChanged", WB)
	NextRefresh()
	local rightWhole, whereWhole = WeekRight()
	local keptWhole, keptWhereWhole = KeptRight()
	local credit = Credited(WB, Stats.CurrentWeek())
	check("the scores of a week, a line replaced by its author's copy (a page, a live line) and a journal replaced: the lists, the cards, the rivals, the last meetings and the scoreboards' credits say the new ones",
		stored and how == "replaced" and right and rightLive and rightWhole and kept and keptLive and keptWhole and credit == "14 3 3",
		("%s; %s; %s; %s; %s; %s; %s"):format(tostring(where), tostring(whereLive), tostring(whereWhole), tostring(keptWhere),
			tostring(keptWhereLive), tostring(keptWhereWhole), credit))
end

-- A new week: this week's scores are last week's, the week before last's go.
do
	for _, guid in ipairs(WLIST) do Stats.AuthorAggregate(guid) end
	local toReset = Stats.WeekStart(Stats.CurrentWeek() + 1) - Mock.Server()
	advance(toReset + 60)
	NextRefresh()
	local current = Stats.CurrentWeek()
	local statsCache = Upvalue(Stats.AuthorAggregate, "cache")
	local gone, kept = true, true
	for _, guid in ipairs(WLIST) do
		local agg = statsCache.authors[guid]
		if not agg then kept = false elseif agg.weekScores[current - 2] ~= nil then gone = false end
	end
	local right, where = WeekRight()
	local rebuilt, madeWhere = AllMadeRight()
	local stays, staysWhere = KeptRight()
	local credit = Credited(WB, current - 1)
	check("the scores of a week, past the weekly reset: last week's lists are the week's before, the scores of the week before last go; the last meetings and the scoreboards' credits stay",
		kept and gone and right and rebuilt and stays and credit == "14 3 3", ("%s %s; %s; %s; %s; %s"):format(tostring(kept), tostring(gone),
			tostring(where), tostring(madeWhere), tostring(staysWhere), credit))
	LiveLine(WC, #lines[WC] + 1, Kill(#lines[WC] + 1, Mock.Server() - 2, E1, "kb", "w", { vlevel = 60 }))
	NextRefresh()
	right, where = WeekRight()
	stays, staysWhere = KeptRight()
	check("the scores of a week, a kill of the new week come live: the new week's lists and the last meeting say it",
		right and stays and HuntRow(Tail(E1.guid)) ~= nil, ("%s; %s"):format(tostring(where), tostring(staysWhere)))
end

-- A profile that says another player, then a character who leaves the roster.
do
	S.db().authors[WB].profile.playerKey = LISK
	ns.Fire("ProfileChanged", WB)
	NextRefresh()
	local right, where = WeekRight()
	local kept, keptWhere = KeptRight()
	local moved = #Stats.Victims("last", "all", { playerKey = LISK }) > 0
	check("the scores of a week, a character's profile says another player: that player's lists of the week count its scores; the last meetings and the scoreboards' credits stay",
		right and kept and moved, ("%s; %s"):format(tostring(where), tostring(keptWhere)))
	local ranks, left = Mock.GuildRoster(), {}
	for _, entry in ipairs(ranks) do
		if entry.guid ~= WC then left[#left + 1] = entry end
	end
	Mock.SetGuildRoster(left)
	RosterNow()
	right, where = WeekRight()
	kept, keptWhere = KeptRight()
	check("the scores of a week, a character who leaves the roster: its player's lists of the week no longer count it; the last meetings and the scoreboards' credits say the journals",
		right and kept, ("%s; %s"):format(tostring(where), tostring(keptWhere)))
end

-- Out of the guild and back: the journals the board reads are the
-- character's own, then the guild's again.
do
	local last = Stats.CurrentWeek() - 1
	S.state.guild = nil
	S.fire("PLAYER_GUILD_UPDATE", "player")
	advance(15)
	NextRefresh()
	local kept, keptWhere = KeptRight()
	local outside = Credited(WB, last)
	S.state.guild = GUILD
	S.fire("PLAYER_GUILD_UPDATE", "player")
	advance(15)
	NextRefresh()
	local back, backWhere = KeptRight()
	local inside = Credited(WB, last)
	check("out of the guild and back: the last meetings and the scoreboards' credits are the character's own, then the guild's again",
		kept and back and outside == "none" and inside == "14 3 3", ("%s; %s; %s / %s"):format(tostring(keptWhere), tostring(backWhere),
			outside, inside))
end

Mock.finish()
