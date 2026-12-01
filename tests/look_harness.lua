-- Headless test of the Savages look of the board (1.0.7): the shell, the
-- rail and its counts, the header, the lists of every tab, the card of what
-- is chosen, the forms, the Bug / Suggestion button, the look selector and
-- its reload line, the art the look ships, against fake Forever clients.
-- Run from the repo root with LuaJIT (Lua 5.1, like the game):
--
--   luajit tests/look_harness.lua
--
-- Members of the guild named Savages get this look by default: no look is
-- seeded here (tests/addon_harness.lua seeds Classic for its checks). The
-- fake client draws nothing: what is checked is what the board holds and
-- says. Names are fictional.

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

-- One HK on a client. Forever fires the event twice for it.
local function GainHK(client, amount)
	local st = client.state
	st.lifetime, st.session = st.lifetime + (amount or 1), st.session + (amount or 1)
	client.fire("PLAYER_PVP_KILLS_CHANGED", "player")
	client.fire("PLAYER_PVP_KILLS_CHANGED", "player")
end

-- A killing blow on an enemy, the way the game tells it.
local function KillingBlow(client, enemy)
	client.state.target = enemy.guid
	client.fire("PARTY_KILL", client.guid, enemy.guid)
	client.fire("UNIT_DIED", enemy.guid)
	GainHK(client)
	advance(5)
end

-- An assist: the enemy dies on a nameplate, the HK comes a moment later.
local function Assist(client, enemy)
	client.state.nameplates = { nameplate1 = enemy.guid }
	client.fire("UNIT_DIED", enemy.guid)
	advance(0.24)
	GainHK(client)
	advance(5)
	client.state.nameplates = nil
end

-- A death to an enemy, read from the death recap.
local function DiedTo(client, enemy)
	client.state.recap = { {
		sourceName = enemy.name, sourceGUID = enemy.guid, sourceFlags = 0x548, destName = client.name, destGUID = client.guid,
		spellName = "Frappe mortelle", spellId = 12294, amount = 1450, overkill = 120, hideCaster = false, timestamp = 1, event = "SPELL_DAMAGE",
	} }
	client.state.recapReadyAt = Mock.Now() + 1.2
	client.fire("PLAYER_DEAD")
	advance(6)
end

local function Rows(view)
	return view and view.scrollBox and view.scrollBox.rows or {}
end

local function Data(view)
	local list = {}
	for index, item in ipairs(Rows(view)) do list[index] = item.row and item.row.data end
	return list
end

local function Click(button, ...)
	button:GetScript("OnClick")(button, ...)
end

local function Said(list, fragment)
	for _, text in ipairs(list or {}) do
		if type(text) == "string" and text:find(fragment, 1, true) then return true end
	end
	return false
end

local function Shown(region)
	return region ~= nil and region:IsShown() == true
end

-- The row of a list whose data passes test.
local function RowFor(view, test)
	for _, item in ipairs(Rows(view)) do
		if item.row and item.row.data and test(item.row.data) then return item.row end
	end
	return nil
end

-- Whether every row of a list has the faint red of the viewer's own row
-- exactly when it is the viewer's and not the one chosen.
local function MineRight(view, chosen)
	for _, item in ipairs(Rows(view)) do
		local data = item.row and item.row.data
		local mine = data ~= nil and data.me == true and not chosen(data)
		if Shown(item.row.mine) ~= mine then return false end
	end
	return #Rows(view) > 0
end

-- Every string of a table, nested ones too.
local function Strings(value, out)
	out = out or {}
	if type(value) == "string" then
		out[#out + 1] = value
	elseif type(value) == "table" then
		for _, item in pairs(value) do Strings(item, out) end
	end
	return out
end

--------------------------------------------------------------------------------
-- The cast: two members of Savages, an alt of the first, a guild of their own
--------------------------------------------------------------------------------

local S = NewClient({ name = "Isolde Brandt", guid = Guid(801), class = "WARRIOR", race = "Human", lifetime = 300,
	battleTag = "Isolde#1001", rank = 0 })
local T = NewClient({ name = "Corin Vale", guid = Guid(802), class = "PRIEST", race = "Dwarf", lifetime = 200,
	battleTag = "Corin#2002", rank = 1 })
local Alt = NewClient({ name = "Isolde Marrow", guid = Guid(803), class = "MAGE", race = "Human", lifetime = 40,
	battleTag = "Isolde#1001", rank = 3 })
-- A member who chose Classic: the same lists, the look of 1.0.6.
local U = NewClient({ name = "Ysolde Fenn", guid = Guid(804), class = "ROGUE", race = "Gnome", lifetime = 90,
	battleTag = "Ysolde#4004", rank = 2, saved = { settings = { look = "classic" } } })
Mock.SetGuildRoster({ { guid = S.guid, rank = 0 }, { guid = T.guid, rank = 1 }, { guid = Alt.guid, rank = 3 }, { guid = U.guid, rank = 2 } })
-- The Herald runs a release ahead: the others are told.
T.version = "9.9.0"

--------------------------------------------------------------------------------
section("A night of hunting")
--------------------------------------------------------------------------------

-- The alt hunts first while the others are around, then logs out.
S.login()
T.login()
U.login()
Alt.login()
advance(30)
KillingBlow(Alt, HORDE[3])
advance(60)
Alt.logout()
advance(5)
KillingBlow(S, HORDE[1])
KillingBlow(S, HORDE[2])
Assist(S, HORDE[6])
KillingBlow(T, HORDE[1])
KillingBlow(T, HORDE[4])
DiedTo(S, HORDE[1])
DiedTo(T, HORDE[5])
advance(90)

local ns = S.ns
local L, Stats, Look, UI = ns.L, ns.Stats, ns.Look, ns.UI
check("the members hold each other's journals", S.db().authors[T.guid] ~= nil and T.db().authors[S.guid] ~= nil
	and U.db().authors[S.guid] ~= nil and U.db().authors[T.guid] ~= nil)
check("the alt's journal came with its player", S.db().authors[Alt.guid] ~= nil)
check("a member of Savages gets the Savages look by default, nothing seeded", ns.Prefs.Get("look") == "savages"
	and ns.Prefs.Touched("look") == false, ns.Prefs.Get("look"))

--------------------------------------------------------------------------------
section("The shell")
--------------------------------------------------------------------------------

S.slash("")
local board = S.env.KilledBySavagesFrame
check("/kbs opens the board in the Savages look", board ~= nil and board.shown == true and board.savages == true
	and Look.Active() == true and Look.built == true)
check("the board registers for Escape", S.env.UISpecialFrames[1] == "KilledBySavagesFrame")
local update = board.updateDialog
check("a newer release heard of: its dialog comes up, in the look", update ~= nil and update.shown == true
	and rawget(update.later, "Paint") ~= nil and update.text.text == L.UPDATE_DIALOG_TEXT:format("9.9.0", tostring(ns.VERSION)),
	update and update.text.text)
Click(update.later)
check("\"Later\" closes it", update.shown == false)
check("the rail holds the logo and the board's name", board.rail ~= nil and board.rail.name.text == L.LOOK_BRAND
	and board.rail.tagline.text == L.LOOK_BRAND_SUB)
local railCount = 0
for _ in pairs(board.tabButtons) do railCount = railCount + 1 end
check("one rail entry per tab, each with its label", railCount == #UI.tabOrder and board.tabButtons.players.label.text == L.TAB_PLAYERS
	and board.tabButtons.bounties.label.text == L.TAB_BOUNTIES and board.tabButtons.options.options == true, railCount)
check("the home tab is lit on the rail, with its claw marks", board.tabButtons.players.selected == true
	and Shown(board.tabButtons.players.slash) and board.tabButtons.hunt.selected == false and not Shown(board.tabButtons.hunt.slash))

-- Every rail entry opens its tab; the header shows for the tabs without a
-- head of their own.
local opened = true
local heads = true
for _, key in ipairs(UI.tabOrder) do
	Click(board.tabButtons[key])
	local tab = board.tabFrames[key]
	if UI.State().tab ~= key or not tab or tab.shown ~= true or board.tabButtons[key].selected ~= true then opened = false end
	for other, item in pairs(board.tabButtons) do
		if other ~= key and item.selected then opened = false end
		if other ~= key and board.tabFrames[other] and board.tabFrames[other].shown then opened = false end
	end
	if Shown(board.head) == (UI.tabs[key].ownHead == true) then heads = false end
	if tab and tab.savages ~= true then opened = false end
end
check("every rail entry opens its tab, built in the look, and lights it alone", opened)
check("the header shows for the lists, a tab with its own head hides it", heads)

-- The header: the count of the period, since when, the milestone.
Click(board.tabButtons.players)
local function HeaderMatches()
	local state = UI.State()
	local guild = Stats.Guild(state.period, state.bucket)
	local milestone = Stats.Milestone()
	local since = UI.PeriodText(state.period)
	return board.head.number.text == ns.Theme.Number(guild.distinct)
		and board.head.since.text == (since ~= "" and since or L.PERIOD_ALL)
		and board.head.bar.text.text == L.LOOK_MILESTONE:format(ns.Theme.Number(milestone.distinct), ns.Theme.Number(milestone.next))
		and board.head.periods.value == state.period and board.head.buckets.value == state.bucket
end
local headerOk = HeaderMatches()
UI.SetPeriod("all")
local headerAll = HeaderMatches()
UI.SetBucket("w")
local headerWorld = HeaderMatches()
Click(board.head.periods.buttons[1])
Click(board.head.buckets.buttons[3])
check("the header's numbers are the stats', whatever the period and the zone", headerOk and headerAll and headerWorld
	and HeaderMatches() and UI.State().period == "week" and UI.State().bucket == "all", board.head.number.text)
check("the enemies killed this week are counted", tonumber(board.head.number.text) ~= nil and tonumber(board.head.number.text) >= 1,
	board.head.number.text)

--------------------------------------------------------------------------------
section("The lists")
--------------------------------------------------------------------------------

-- Players: the same rows as the stats, my player chosen, its card open.
local players = board.tabFrames.players
local statsPlayers = Stats.Players("week", "all")
local playerRows = Data(players.view)
local sameNames = #playerRows == #statsPlayers
for index, row in ipairs(playerRows) do
	if not statsPlayers[index] or row.key ~= statsPlayers[index].key then sameNames = false end
end
check("the players list holds the stats' players, in their order", sameNames and #playerRows == 2, #playerRows)
local myKey
for _, row in ipairs(statsPlayers) do
	if row.me then myKey = row.key end
end
check("my player is chosen, its card open with its name", players.selected == myKey and Shown(board.sheet)
	and board.sheet.titleText.text == "Isolde Brandt", board.sheet.titleText.text)
check("the card says its numbers for the week and all time, its preys, its nemesis, its characters",
	Said(board.sheet.written, L.LOOK_WEEK) and Said(board.sheet.written, L.LOOK_ALWAYS) and Said(board.sheet.written, L.LOOK_PREYS)
	and Said(board.sheet.written, "Gruk Bonecrusher") and Said(board.sheet.written, L.LOOK_NEMESIS)
	and Said(board.sheet.written, "Isolde Marrow") and Said(board.sheet.written, L.TOOLTIP_CHARACTERS))
local firstRow = Rows(players.view)[1].row
check("a row leads with the sorted column, the name over its line", firstRow.cells[3].text.text == tostring(playerRows[1].kills)
	and firstRow.cells[2].sub.text ~= nil and firstRow.cells[2].sub.text:find("2", 1, true) ~= nil, firstRow.cells[2].sub.text)
check("the first player wears the gold medal", Shown(firstRow.cells[1].medal) and firstRow.cells[1].text.text == "")
-- My own row (1.0.10): the choice's red while chosen, a fainter red after.
local function PlayerChosen(data) return data.key == players.selected end
local ownRow = RowFor(players.view, function(data) return data.key == myKey end)
check("my own row, chosen, has the choice's red alone", ownRow ~= nil and Shown(ownRow.chosen) and not Shown(ownRow.mine)
	and MineRight(players.view, PlayerChosen))
-- Another player clicked: its card.
local corin
for _, item in ipairs(Rows(players.view)) do
	if item.row.data.name == "Corin Vale" then corin = item.row end
end
Click(corin)
check("another player clicked shows its card, its row lit", players.selected == corin.data.key and board.sheet.titleText.text == "Corin Vale"
	and Shown(corin.chosen))
ownRow = RowFor(players.view, function(data) return data.key == myKey end)
check("another player chosen, my own row keeps a fainter red, his the choice's alone", ownRow ~= nil and Shown(ownRow.mine)
	and not Shown(ownRow.chosen) and not Shown(corin.mine) and MineRight(players.view, PlayerChosen))
local mineColor, chosenColor = ownRow and ownRow.mine.colorTexture, corin.chosen.colorTexture
check("the fainter red is the choice's red, less strong at both ends", mineColor ~= nil and chosenColor ~= nil
	and mineColor[1] == chosenColor[1] and mineColor[2] == chosenColor[2] and mineColor[3] == chosenColor[3]
	and mineColor[4] < chosenColor[4] and Look.C.rowMineFade[4] < Look.C.rowFade[4], mineColor and mineColor[4])
Click(board.sheet.close)
check("the card's cross puts it away", not Shown(board.sheet) and players.sheetClosed == true)
UI.Refresh()
check("and it stays away at the next refresh", not Shown(board.sheet))
Click(corin)
check("a row clicked brings it back", Shown(board.sheet) and board.sheet.titleText.text == "Corin Vale")
-- Sorting by another column moves the lead there.
Click(players.view.headers[4])
local sortedRows = Data(players.view)
check("a column clicked sorts the list and leads it", players.view.sortKey == "kb" and #sortedRows == 2
	and sortedRows[1].kb >= sortedRows[2].kb and Shown(players.view.headers[4].arrow) and not Shown(players.view.headers[3].arrow))
check("sorted again, the fainter red stays with my row", MineRight(players.view, PlayerChosen)
	and Shown((RowFor(players.view, function(data) return data.key == myKey end) or {}).mine))
Click(players.view.headers[3])

-- Characters: the stats' characters, mine chosen.
Click(board.tabButtons.characters)
local characters = board.tabFrames.characters
local characterRows = Data(characters.view)
check("the characters list holds the stats' characters, the alt's too", #characterRows == #Stats.Characters("week", "all") and #characterRows == 3,
	#characterRows)
check("my character is chosen, its card open", characters.selected == S.guid and Shown(board.sheet)
	and board.sheet.titleText.text == "Isolde Brandt" and Said(board.sheet.written, "Isolde Marrow"))
-- The faint red marks the character playing, not its player's other ones.
local function Mine(data) return data.guid == S.guid end
local function MyAlt(data) return data.guid == Alt.guid end
local function CharacterChosen(data) return data.guid == characters.selected end
check("the character I play, chosen, has the choice's red alone; my alt has no red",
	Shown((RowFor(characters.view, Mine) or {}).chosen) and not Shown((RowFor(characters.view, Mine) or {}).mine)
	and RowFor(characters.view, MyAlt) ~= nil and not Shown(RowFor(characters.view, MyAlt).mine) and MineRight(characters.view, CharacterChosen))
Click(RowFor(characters.view, function(data) return data.guid == T.guid end))
check("another character chosen: the one I play keeps a fainter red, my alt still none", characters.selected == T.guid
	and Shown((RowFor(characters.view, Mine) or {}).mine) and not Shown((RowFor(characters.view, Mine) or {}).chosen)
	and not Shown((RowFor(characters.view, MyAlt) or {}).mine) and MineRight(characters.view, CharacterChosen))
local search = characters.filters.searchBox
search:SetText("corin")
check("the search keeps the characters that match", #Data(characters.view) == 1 and Data(characters.view)[1].name == "Corin Vale"
	and Shown(characters.filters.reset))
Click(characters.filters.reset)
check("Clear brings them all back", #Data(characters.view) == 3 and search:GetText() == "")
check("cleared, the fainter red is back on the character I play alone", MineRight(characters.view, CharacterChosen)
	and Shown((RowFor(characters.view, Mine) or {}).mine))
Click(RowFor(characters.view, Mine))
check("the character I play chosen again: the choice's red alone", characters.selected == S.guid
	and Shown((RowFor(characters.view, Mine) or {}).chosen) and not Shown((RowFor(characters.view, Mine) or {}).mine))

-- Guild: the feed, no card until a name is clicked.
Click(board.tabButtons.guild)
local guild = board.tabFrames.guild
local feed = Stats.Feed(300, "all", "week")
check("the guild's feed holds the stats' feed", #Data(guild.view) == #feed and #feed >= 6, #Data(guild.view))
check("no card on the feed until a name is clicked", not Shown(board.sheet))
local line = Rows(guild.view)[1].row
Click(line)
check("a line clicked opens its member's card", Shown(board.sheet) and guild.card ~= nil and guild.card.kind == "member"
	and Shown(line.chosen), guild.card and guild.card.kind)
check("the totals line says the guild's numbers", guild.totals.text:find(ns.Theme.Number(Stats.Guild("week", "all").kills), 1, true) ~= nil,
	guild.totals.text)

-- Hunt: one board at a time, the first enemy chosen.
Click(board.tabButtons.hunt)
local hunt = board.tabFrames.hunt
check("the hunt's boards hold the stats' enemies", #Data(hunt.victims) == #Stats.Victims("week", "all")
	and #Data(hunt.killers) == #Stats.Killers("week", "all") and #Data(hunt.victims) >= 3)
check("the most killed show, our killers wait", Shown(hunt.victims.panel) and not Shown(hunt.killers.panel) and hunt.views.value == "victims")
check("the first enemy is chosen, its card open", hunt.selected ~= nil and Shown(board.sheet)
	and board.sheet.titleText.text == Data(hunt.victims)[1].name and Said(board.sheet.written, L.LOOK_KILLED_BY_US)
	and Said(board.sheet.written, L.LOOK_HUNTERS), board.sheet.titleText.text)
check("an enemy without a price offers to put one", Said(board.sheet.written, L.LOOK_NO_BOUNTY) and Said(board.sheet.written, L.BOUNTY_POST))
-- Under its name its guild, as the game writes one; its race alone, the
-- faction going without saying (1.0.9).
check("an enemy's card: its guild under its name, its race without its faction", Data(hunt.victims)[1].name == HORDE[1].name
	and Said(board.sheet.written, "<Blood Pact>") and Said(board.sheet.written, L.LOOK_RACE_ORC_M) and not Said(board.sheet.written, "Horde")
	and Stats.EnemyGuild(ns.Util.Tail(HORDE[1].guid)) == "Blood Pact", table.concat(board.sheet.written, " | "))
check("a member who never saw it has its guild from the journals", U.ns.Identity.BookedGuild(ns.Util.Tail(HORDE[1].guid)) == nil
	and U.ns.Stats.EnemyGuild(ns.Util.Tail(HORDE[1].guid)) == "Blood Pact")
local guildless
for _, item in ipairs(Rows(hunt.victims)) do
	if item.row.data.name == HORDE[2].name then guildless = item.row end
end
Click(guildless)
check("no guild seen, no guild line", board.sheet.titleText.text == HORDE[2].name and not Said(board.sheet.written, "<"),
	table.concat(board.sheet.written, " | "))
Click(hunt.views.buttons[2])
check("our killers on the other side, the first one chosen", Shown(hunt.killers.panel) and not Shown(hunt.victims.panel)
	and hunt.selected.list == "killers" and board.sheet.titleText.text == Data(hunt.killers)[1].name)
Click(hunt.views.buttons[1])

-- A Cyrillic name (1.0.10): the client's face has none of its letters (a
-- row of squares in game), so its row and its card take the Cyrillic file;
-- a Latin name keeps the client's face. The name is made up.
do
	local Theme, Faces = ns.Theme, ns.Theme.FACES
	local CYRILLIC = "Мирон Пеплов"
	-- The files Forever's own fonts name for Cyrillic; both hold every Latin
	-- letter too (read from the game files, 1.0.10).
	check("the Cyrillic files are the game's own", Faces.plain.russian == "Fonts\\FRIZQT___CYR.TTF"
		and Faces.display.russian == "Fonts\\MORPHEUS_CYR.TTF" and Faces.plain.roman == "Fonts\\FRIZQT__.TTF")
	check("the alphabet a text needs, from its letters", Theme.Alphabet(CYRILLIC) == "russian"
		and Theme.Alphabet("Élodie Brûlée, Mort-vivant") == nil and Theme.Alphabet("Мирон <Blood Pact>") == "russian"
		and Theme.Alphabet("늑대") == "korean" and Theme.Alphabet("野蛮人") == "chinese" and Theme.Alphabet(nil) == nil)
	local enemy = { guid = Guid(150), name = CYRILLIC, class = "WARLOCK", race = "Scourge" }
	Mock.AddPlayer(enemy.guid, { name = enemy.name, class = enemy.class, race = enemy.race, faction = "Horde" })
	KillingBlow(S, enemy)
	UI.Refresh()
	local cyrRow = RowFor(hunt.victims, function(data) return data.name == CYRILLIC end)
	local latinRow = RowFor(hunt.victims, function(data) return data.name == HORDE[2].name end)
	local function Path(text) return text and text.font and text.font.path end
	check("a Cyrillic name in a list: the Cyrillic file; a Latin one: the client's face", cyrRow ~= nil and latinRow ~= nil
		and Path(cyrRow.cells[2].text) == Faces.plain.russian and Path(latinRow.cells[2].text) == Faces.plain.roman,
		cyrRow and Path(cyrRow.cells[2].text))
	Click(cyrRow)
	local first, last
	for _, text in ipairs(board.sheet.pools.text) do
		if text.shown and text.text == "Мирон" then first = text end
		if text.shown and text.text == "Пеплов" then last = text end
	end
	check("its card: the name in the display face's Cyrillic file", board.sheet.titleText.text == CYRILLIC
		and Path(first) == Faces.display.russian and first.font.size == 21 and Path(last) == Faces.display.russian,
		Path(first))
	-- A text follows its letters: resized it keeps the Cyrillic file, given
	-- a Latin name (a pooled text, a row the list hands back) it goes back.
	local probe = Look.Text(board, 12, "bone")
	probe:SetText(CYRILLIC)
	local wasCyrillic = Path(probe) == Faces.plain.russian
	Look.Font(probe, 14)
	local resized = Path(probe) == Faces.plain.russian and probe.font.size == 14
	probe:SetText(HORDE[1].name)
	check("a text follows its letters: Cyrillic, resized, Latin again", wasCyrillic and resized
		and Path(probe) == Faces.plain.roman and probe.font.size == 14, Path(probe))
	probe:Hide()
	-- The display face of the header and the alerts' titles too.
	local big = board:CreateFontString(nil, "OVERLAY")
	Theme.DisplayFont(big, 30)
	local before = Path(big)
	big:SetText(CYRILLIC)
	check("the display face takes the Cyrillic file for a Cyrillic text", before == Faces.display.roman
		and Path(big) == Faces.display.russian and big.font.size == 30, Path(big))
	big:Hide()
end

-- A pet's blows are its owner's (1.0.10): the owner's row holds them, one
-- its tooltip named without a tail joins that row by the name, and its card
-- says how many its pet dealt; a pet nobody named stays apart.
do
	local owner = HORDE[6]
	local ownerTail = ns.Util.Tail(owner.guid)
	local now = Mock.Server()
	local function Died(t, fields)
		local record = { type = "D", t = t, bucket = "w", mapID = 1424, x = 0.5, y = 0.5, lifeHK = S.state.lifetime }
		for key, value in pairs(fields) do record[key] = value end
		ns.Records.AppendOwn(record)
	end
	Died(now - 30, { kkind = "p", ktail = ownerTail, kname = owner.name, kclass = "HUNTER", krace = "Tauren" })
	Died(now - 20, { kkind = "e", kname = "Ronron", otail = ownerTail, oname = owner.name, oclass = "HUNTER", orace = "Tauren" })
	Died(now - 10, { kkind = "e", kname = "Griffe", oname = owner.name })
	Died(now, { kkind = "e", kname = "Cat" })
	advance(1)
	local ownerRow, stray, apart
	for _, row in ipairs(Stats.Killers("all", "all")) do
		if row.tail == ownerTail then ownerRow = row end
		if row.key == "pet:Cat" then stray = row end
		if row.key == "name:" .. owner.name then apart = row end
	end
	check("a pet's deaths go on its owner's row, by tail or by name; a pet nobody named stays apart", ownerRow ~= nil
		and ownerRow.count == 3 and ownerRow.byPet == 2 and ownerRow.petName == "Griffe" and ownerRow.kind == "p"
		and ownerRow.name == owner.name and ownerRow.class == "HUNTER" and apart == nil and stray ~= nil and stray.kind == "e"
		and stray.byPet == nil, ownerRow and ("%d %s %s"):format(ownerRow.count, tostring(ownerRow.byPet), tostring(ownerRow.petName)))
	UI.Refresh()
	Click(hunt.views.buttons[2])
	local row = RowFor(hunt.killers, function(data) return data.tail == ownerTail end)
	check("the owner's row is a player's: its race and class", row ~= nil and row.data.classFile == "HUNTER"
		and row.data.subText ~= ns.L.TOOLTIP_PET, row and row.data.subText)
	if row then Click(row) end
	check("its card says how many of our deaths its pet dealt, and the pet", board.sheet.titleText.text == owner.name
		and Said(board.sheet.written, L.LOOK_BY_PET:format(2, "Griffe")), table.concat(board.sheet.written, " | "))
	check("its victims count the deaths its pets dealt, named by tail or by name", Said(board.sheet.written, "Isolde Brandt")
		and Said(board.sheet.written, L.LOOK_TIME_MANY:format(3)), table.concat(board.sheet.written, " | "))
	Click(hunt.views.buttons[1])
end

-- Me: my characters, my boards; no card.
Click(board.tabButtons.me)
local me = board.tabFrames.me
local mine = Data(me.view)
check("the Me tab lists my characters, both of them, and has no card", #mine == 2 and not Shown(board.sheet), #mine)
check("my boards hold my enemies", #Data(me.boards.victims) == #Stats.Victims("week", "all", { playerKey = S.ns.Identity.me.playerKey })
	and #Data(me.boards.victims) >= 2 and me.boards.victims.caption.text == L.HUNT_MOST_KILLED)
local alias = me.box
alias:SetText("Isolde la Rouge")
check("a name typed wakes Apply up", me.apply:IsEnabled() == true)
Click(me.apply)
advance(5)
check("Apply takes the name", ns.Identity.Alias() == "Isolde la Rouge" and me.apply:IsEnabled() == false, ns.Identity.Alias())
local altRow
for _, item in ipairs(Rows(me.view)) do
	if item.row.data.guid == Alt.guid then altRow = item.row end
end
Click(altRow.cells[6].star)
check("the star names my main", ns.Identity.Main() == Alt.guid)
Click(altRow.cells[6].star)
check("clicked again, it names none", ns.Identity.Main() == nil)
local myRow
for _, item in ipairs(Rows(me.view)) do
	if item.row.data.guid == S.guid then myRow = item.row end
end
Click(myRow.cells[8].toggles[1])
check("a role toggle sets my character's role", ns.Identity.Role(S.guid) == "T")
Click(Rows(me.boards.victims)[1].row)
check("an enemy of my boards opens its card on the Hunt tab", UI.State().tab == "hunt" and Shown(board.sheet)
	and hunt.selected.list == "victims")

--------------------------------------------------------------------------------
section("The same rows as Classic")
--------------------------------------------------------------------------------

-- A member who chose Classic sees the same rows, in its own look.
U.slash("")
local classicBoard = U.env.KilledBySavagesFrame
check("the member who chose Classic has the Classic board", classicBoard.savages == nil and U.ns.Look.Active() == false)
local function Keys(view, field)
	local list = {}
	for _, data in ipairs(Data(view)) do list[#list + 1] = tostring(data[field]) end
	table.sort(list)
	return table.concat(list, ",")
end
local same = {}
for _, spec in ipairs({
	{ tab = "players", field = "key" }, { tab = "characters", field = "guid" }, { tab = "guild", field = "t" },
	{ tab = "hunt", field = "tail", list = "victims" }, { tab = "hunt", field = "name", list = "killers" },
}) do
	UI.SelectTab(spec.tab)
	U.ns.UI.SelectTab(spec.tab)
	local mineView = spec.list and board.tabFrames[spec.tab][spec.list] or board.tabFrames[spec.tab].view
	local theirView = spec.list and classicBoard.tabFrames[spec.tab][spec.list] or classicBoard.tabFrames[spec.tab].view
	local a, b = Keys(mineView, spec.field), Keys(theirView, spec.field)
	same[#same + 1] = a == b and a ~= "" and (spec.tab .. (spec.list or "") .. " ok") or (spec.tab .. (spec.list or "") .. ": " .. a .. " / " .. b)
end
local allSame = true
for _, entry in ipairs(same) do
	if not entry:find(" ok$") then allSame = false end
end
check("players, characters, the feed and both hunting boards hold the same rows in both looks", allSame, table.concat(same, "; "))
U.slash("")
UI.SelectTab("me")

--------------------------------------------------------------------------------
section("Bounties and news")
--------------------------------------------------------------------------------

-- A price on a head, from the board's form in the look.
local target = { tail = ns.Util.Tail(HORDE[5].guid), name = HORDE[5].name, class = HORDE[5].class, race = HORDE[5].race, level = 30 }
local dialog = UI.OpenBountyForm(target, { copper = 25 * GOLD, days = 7, mode = "k", max = 5, note = "Campe le moulin" })
check("the form to put a price opens in the look, its fields filled", dialog.savages == true and dialog.titleText.text == L.BOUNTY_POST_TITLE
	and dialog.name:GetText() == HORDE[5].name and dialog.gold:GetText() == "25" and dialog.days.value == 7 and dialog.mode.value == "k"
	and Shown(dialog.max.frame))
Click(dialog.mode.buttons[1])
check("paid once, the number of kills hides", not Shown(dialog.max.frame))
Click(dialog.mode.buttons[2])
local posted = UI.SubmitBountyForm()
advance(10)
check("submitted, the bounty is posted and its tab opens on it", posted ~= nil and UI.State().tab == "bounties"
	and #ns.Bounty.List("open") == 1, posted)
local bounties = board.tabFrames.bounties
check("the Bounties tab lists it, with its head", #Data(bounties.list) == 1 and bounties.count.text == "1"
	and bounties.countSub.text ~= "" and not Shown(board.head))
check("its card says the target, the price, the pot, my share", Shown(board.sheet) and board.sheet.titleText.text == HORDE[5].name
	and Said(board.sheet.written, L.BOUNTY_POT_TITLE) and Said(board.sheet.written, L.BOUNTY_FOLLOW)
	and Said(board.sheet.written, L.BOUNTY_WITHDRAW))
-- Its last seen: Corin's death to it. The mouse on the cell gives the date
-- and the time; a click there chooses the row (1.0.9).
local met = Stats.LastMet(ns.Util.Tail(HORDE[5].guid)) or {}
local bountyRow = Rows(bounties.list)[1].row
local seenHover = bountyRow.cells[6].hover
local when = ns.Theme.DayTime(met.t or 0):gsub("^%l", string.upper)
local seenTip, rowClicked = {}, false
if seenHover then
	S.env.GameTooltip:ClearLines()
	seenHover:GetScript("OnEnter")(seenHover)
	seenTip = S.env.GameTooltip.tooltipLines or {}
	local rowClick = bountyRow:GetScript("OnClick")
	bountyRow:SetScript("OnClick", function(...)
		rowClicked = true
		return rowClick(...)
	end)
	Click(seenHover, "LeftButton")
	bountyRow:SetScript("OnClick", rowClick)
end
check("its last seen gives its date and time on the mouse, and the cell's click is the row's", met.type == "D"
	and bountyRow.data.seenText ~= L.LOOK_NOT_SEEN and seenTip[1] == when and rowClicked,
	tostring(seenTip[1]) .. " / " .. tostring(when) .. " / " .. tostring(bountyRow.data.seenText))
UI.OpenPotForm(ns.Bounty.Get(bounties.selected))
check("the pot form in the look, my share in it", dialog.kind == "pot" and dialog.titleText.text == L.BOUNTY_POT_FORM_TITLE
	and dialog.shareGold:GetText() == "25" and Shown(dialog.takeBack))
dialog:Hide()
Click(board.tabButtons.hunt)
local priced
for _, row in ipairs(hunt.killerRows or {}) do
	if row.tail == target.tail then priced = row end
end
check("the Hunt tab shows the price on the enemy's head", priced ~= nil and priced.bountyId ~= nil
	and priced.bountyText:find(L.LOOK_PER_KILL:format(""), 1, true) ~= nil, priced and priced.bountyText)

-- An announcement from the Herald: a count on the rail until looked at.
local item = T.ns.News.Publish({ title = "Raid on the mill", when = Mock.Server() + 3 * 86400, text = "Bring bandages." })
advance(30)
UI.Refresh()
check("an announcement waiting puts a red count on its rail entry", item ~= nil and #ns.News.Unseen() == 1
	and board.tabButtons.news.badge.count == 1 and Shown(board.tabButtons.news.badge), #ns.News.Unseen())
Click(board.tabButtons.news)
local news = board.tabFrames.news
check("its tab shows it, looked at, and the count goes", news.view.title:GetText() == "Raid on the mill"
	and #ns.News.Unseen() == 0 and not Shown(board.tabButtons.news.badge) and not Shown(board.head)
	and news.subText.text:find(L.LOOK_NEWS_FROM, 1, true) ~= nil)
check("the guild's first rank sees who may publish, and may publish and correct", Shown(news.limit) and Shown(news.newButton) and Shown(news.edit))
Click(news.newButton)
local form = news.form
check("the form takes the reading panel's place", Shown(form) and not Shown(news.view) and form.heading.text == L.NEWS_NEW)
local eventAt = Mock.Server() + 4 * 86400
form.title:SetText("Written in the look")
form.day:SetText(os.date("%d", eventAt))
form.month:SetText(os.date("%m", eventAt))
form.hour:SetText(os.date("%H", eventAt))
form.minute:SetText(os.date("%M", eventAt))
Click(form.classButtons.WARRIOR)
Click(form.publish)
advance(10)
local written = ns.News.Get(news.selected)
check("it publishes what it holds", written ~= nil and written.title == "Written in the look" and written.classes.WARRIOR == true
	and not Shown(form) and Shown(news.view))

--------------------------------------------------------------------------------
section("The Bug / Suggestion button")
--------------------------------------------------------------------------------

local bug, panel = board.bugButton, board.bugPanel
check("the button is the close button's twin, the bubble's art on it", bug ~= nil and bug.talk ~= nil and UI.TALK_ART == true
	and not Shown(bug.icon) and panel ~= nil and panel.link:GetText() == ns.DISCORD_URL)
Click(bug)
local openedPanel = Shown(panel)
-- The fake client runs no OnShow: the panel's own, by hand.
panel:GetScript("OnShow")(panel)
check("a click opens the panel, its link selected", openedPanel and panel.link:HasFocus() and panel.link.highlight == true)
panel.link:GetScript("OnEscapePressed")(panel.link)
check("Escape closes the panel, the board stays", not Shown(panel) and board.shown == true)
Click(bug)
Click(bug)
check("a second click closes it too", not Shown(panel))
Click(board.close)
check("the board's cross closes it", board.shown == false)

--------------------------------------------------------------------------------
section("The Options and the look selector")
--------------------------------------------------------------------------------

S.slash("options")
local options = board.tabFrames.options
check("the Options open in the look, the General page first", board.shown == true and options.savages == true
	and Shown(options.pages.general) and options.pageBar.value == "general" and not Shown(board.head))
local spree
for _, box in ipairs(options.prefBoxes or {}) do
	if box.key == "animSpree" then spree = box end
end
check("the Animations page has the kill sprees' box, off by default", spree ~= nil and spree:GetChecked() == false
	and ns.Prefs.Get("animSpree") == false)
Click(options.pageBar.buttons[2])
ns.Prefs.Set("animSpree", true)
Click(options.allOff)
check("\"Turn all off\" turns the sprees off too", ns.Prefs.Get("animSpree") == false and ns.Prefs.Get("animOwn") == false
	and ns.Prefs.Get("animPodium") == false, ns.Prefs.Get("animSpree"))
for _, key in ipairs({ "animSpree", "animOwn", "animPodium", "animGuild" }) do ns.Prefs.Set(key, nil) end
-- The nemesis's and the favourite prey's period (1.0.10): the week, all
-- time or both, the week first.
local rivals = options.rivalGroup
check("the Animations page offers the nemesis's and the prey's period, the week chosen", rivals ~= nil and #rivals.buttons == 3
	and rivals.value == "week" and rivals.buttons[1].value == "week" and rivals.buttons[3].value == "both")
Click(rivals.buttons[2])
check("all time chosen, the setting says so", ns.Prefs.Get("rivalPeriod") == "all" and rivals.value == "all")
ns.Prefs.Set("rivalPeriod", "both")
UI.Refresh()
check("the selector follows the setting", rivals.value == "both", rivals.value)
ns.Prefs.Set("rivalPeriod", nil)
UI.Refresh()
-- The minima (1.0.10): 3, 5, 7 or 10; 3 deaths and 5 kills first.
check("the minima offered, 3 deaths and 5 kills chosen", options.nemesisMinGroup ~= nil and options.preyMinGroup ~= nil
	and #options.nemesisMinGroup.buttons == 4 and options.nemesisMinGroup.value == 3 and options.preyMinGroup.value == 5)
Click(options.nemesisMinGroup.buttons[3])
Click(options.preyMinGroup.buttons[4])
check("7 deaths and 10 kills chosen, the settings say so", ns.Prefs.Get("nemesisMin") == 7 and ns.Prefs.Get("preyMin") == 10)
ns.Prefs.Set("nemesisMin", 5)
UI.Refresh()
check("the minima follow the settings", options.nemesisMinGroup.value == 5, options.nemesisMinGroup.value)
ns.Prefs.Set("nemesisMin", nil)
ns.Prefs.Set("preyMin", nil)
UI.Refresh()
Click(options.pageBar.buttons[1])
check("the look selector says Savages, no reload wanted", options.lookGroup.value == "savages" and not Shown(options.reloadLine))
Click(options.lookGroup.buttons[2])
check("Classic chosen: a line says it takes a reload, with its button", ns.Prefs.Get("look") == "classic"
	and Shown(options.reloadLine) and Look.ReloadNeeded() == true and board.savages == true)
Click(options.reloadButton)
check("the button reloads the interface", S.reloadAsked == 1, S.reloadAsked)

-- After the reload: the board in Classic, its selector offering the way back.
S.logout()
advance(5)
S.login()
advance(20)
S.slash("options")
local classic = S.env.KilledBySavagesFrame
local classicOptions = classic.tabFrames.options
check("reloaded, the board is Classic", classic.savages == nil and S.ns.Look.Active() == false and classic.band.number ~= nil
	and classicOptions.lookGroup.value == "classic" and not Shown(classicOptions.reloadButton))
check("Classic keeps its tabs as buttons, the kill sprees' box among the animations", rawget(classic.tabButtons.players, "SetBadge") == nil
	and (function()
		for _, box in ipairs(classicOptions.prefBoxes) do
			if box.key == "animSpree" then return true end
		end
		return false
	end)())
check("Classic offers the period too, the week chosen", classicOptions.rivalGroup ~= nil and classicOptions.rivalGroup.value == "week")
Click(classicOptions.rivalGroup.buttons[3])
check("both chosen in Classic, the setting says so", S.ns.Prefs.Get("rivalPeriod") == "both")
S.ns.Prefs.Set("rivalPeriod", nil)
check("Classic offers the minima too", classicOptions.nemesisMinGroup ~= nil and classicOptions.preyMinGroup ~= nil
	and classicOptions.preyMinGroup.value == 5)
Click(classicOptions.preyMinGroup.buttons[3])
check("7 kills chosen in Classic, the setting says so", S.ns.Prefs.Get("preyMin") == 7)
S.ns.Prefs.Set("preyMin", nil)
Click(classicOptions.lookGroup.buttons[1])
check("Savages chosen in Classic: the hint says it takes a reload, the button shows", S.ns.Prefs.Get("look") == "savages"
	and classicOptions.lookHint.text == S.ns.L.LOOK_RELOAD_LINE and Shown(classicOptions.reloadButton))
S.ns.Prefs.Set("look", nil)
S.logout()
advance(5)
S.login()
advance(20)
S.slash("")
check("reloaded again, the Savages look is back", S.env.KilledBySavagesFrame.savages == true and S.ns.Look.Active() == true)
S.slash("")

--------------------------------------------------------------------------------
section("The art and the words")
--------------------------------------------------------------------------------

-- Every texture of the look that is the addon's own is shipped: WoW shows
-- a missing file as a green square.
local missing = {}
local prefix = "Interface\\AddOns\\KilledBySavages\\"
local files = 0
for _, path in ipairs(Strings(S.ns.Look.ART)) do
	if path:sub(1, #prefix) == prefix then
		local file = "addon/KilledBySavages/" .. path:sub(#prefix + 1):gsub("\\", "/") .. ".tga"
		local handle = io.open(file, "rb")
		if handle then
			local header = handle:read(18) or ""
			handle:close()
			-- A 32-bit uncompressed TGA, power-of-two sides.
			local width = (header:byte(13) or 0) + (header:byte(14) or 0) * 256
			local height = (header:byte(15) or 0) + (header:byte(16) or 0) * 256
			local function Power(n) return n > 0 and math.floor(math.log(n) / math.log(2) + 0.5) == math.log(n) / math.log(2) end
			if header:byte(3) ~= 2 or header:byte(17) ~= 32 or not Power(width) or not Power(height) then missing[#missing + 1] = file .. " (format)" end
			files = files + 1
		else
			missing[#missing + 1] = file
		end
	end
end
check("every texture of the look is in the addon, a 32-bit TGA of power-of-two sides", #missing == 0 and files >= 15,
	table.concat(missing, ", "))

-- The words: every Savages string in French too, and no special glyph.
local keys = S.ns.LocaleKeys
local untranslated = {}
for key in pairs(keys.enUS) do
	if key:find("^LOOK_") and not keys.frFR[key] then untranslated[#untranslated + 1] = key end
end
check("every string of the look has its French", #untranslated == 0, table.concat(untranslated, ", "))
local source = io.open("addon/KilledBySavages/Locales/Look.lua", "rb"):read("*a")
local glyphs = { "\226\128\148", "\226\128\147", "\226\128\166", "\194\183", "\226\128\156", "\226\128\157", "\226\128\153" }
local found = {}
for _, glyph in ipairs(glyphs) do
	if source:find(glyph, 1, true) then found[#found + 1] = glyph end
end
check("no dash, ellipsis, middle dot or typographic quote in the look's strings", #found == 0, #found)
for _, client in ipairs({ S, T }) do
	check(client.name .. ": no error recorded", #client.db().errors == 0,
		client.db().errors[1] and (tostring(client.db().errors[1].where) .. ": " .. tostring(client.db().errors[1].message)))
end

Mock.finish()
