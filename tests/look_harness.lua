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
-- Isolde names no main and her guild has no rule on ranks yet: her player
-- goes by its main by default (1.0.13), her first character to record, the
-- alt that hunted first.
check("my player is chosen, its card open with its name", players.selected == myKey and Shown(board.sheet)
	and board.sheet.titleText.text == "Isolde Marrow", board.sheet.titleText.text)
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
	-- Our players under their names: Isolde's is her alt's, her main by default.
	check("its victims count the deaths its pets dealt, named by tail or by name", Said(board.sheet.written, "Isolde Marrow")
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
local altRow, herRow
for _, item in ipairs(Rows(me.view)) do
	if item.row.data.guid == Alt.guid then altRow = item.row end
	if item.row.data.guid == S.guid then herRow = item.row end
end
-- Naming none, Isolde still sees her main by default (1.0.13): her alt,
-- her first character to record, there being no rule on ranks yet. Its
-- star grey but whole, hers faint, its tooltip says which.
local function StarTip(row)
	row.cells[6].star:GetScript("OnEnter")(row.cells[6].star)
	return (S.env.GameTooltip.tooltipLines or {})[1]
end
check("my main by default: its star grey but whole, the other faint, the tooltip says which", altRow.cells[6].star.byDefault == true
	and altRow.cells[6].star.selected == false and herRow.cells[6].star.byDefault == false and herRow.cells[6].star.selected == false
	and StarTip(altRow) == L.ME_MAIN_DEFAULT and StarTip(herRow) == L.ME_MAIN)
Click(altRow.cells[6].star)
check("the star names my main", ns.Identity.Main() == Alt.guid and altRow.cells[6].star.selected == true
	and altRow.cells[6].star.byDefault == false and herRow.cells[6].star.byDefault == false and StarTip(altRow) == L.ME_MAIN)
Click(altRow.cells[6].star)
check("clicked again, it names none: the main by default again", ns.Identity.Main() == nil and altRow.cells[6].star.selected == false
	and altRow.cells[6].star.byDefault == true)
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

-- An enemy whose newest kill does not say its level (the game hid it from
-- that member): both looks keep the highest the guild noted (1.0.14), not
-- one's own older one, on the Hunt tab and among one's own enemies (under
-- the name there, in the Savages look); so do the card of the one and the
-- bounty form a click opens in the other.
do
	local foe = { guid = Guid(151), name = "Karn Duskmaul", class = "WARRIOR", race = "Orc", level = 55, faction = "Horde" }
	Mock.AddPlayer(foe.guid, foe)
	local tail = ns.Util.Tail(foe.guid)
	KillingBlow(U, foe)
	KillingBlow(S, foe)
	foe.level = 57
	KillingBlow(S, foe)
	foe.effective = -1
	KillingBlow(T, foe)
	advance(30)
	local newest = Stats.LastMet(tail)
	local levels, wrong = {}, ""
	for _, player in ipairs({ { look = "Savages", ui = UI, board = board }, { look = "Classic", ui = U.ns.UI, board = classicBoard } }) do
		for _, tab in ipairs({ "hunt", "me" }) do
			player.ui.SelectTab(tab)
			player.ui.Refresh()
			local frame = player.board.tabFrames[tab]
			local row = RowFor(tab == "me" and frame.boards.victims or frame.victims, function(data) return data.tail == tail end)
			levels[#levels + 1] = tostring(row and row.data.level)
			if row and player.look == "Classic" then
				local open, target = player.ui.OpenBountyForm, nil
				player.ui.OpenBountyForm = function(given) target = given end
				Click(row)
				player.ui.OpenBountyForm = open
				levels[#levels + 1] = tostring(target and target.tail == tail and target.level)
			elseif row then
				if tab == "hunt" and not row.data.subText:find(" 57|r", 1, true) then wrong = wrong .. row.data.subText end
				local under = row.cells[1].sub
				if tab == "me" and not (Shown(under) and under.text == L.LOOK_LEVEL:format(57)) then wrong = wrong .. tostring(under.text) end
				Click(row)
				if not Said(board.sheet.written, L.LOOK_CLASS_LEVEL:format(Look.ClassName(foe.class), 57)) then
					wrong = wrong .. table.concat(board.sheet.written, " | ")
				end
			end
		end
	end
	check("an enemy whose newest kill says no level: the highest the guild noted, in both looks, on the rows, the card and the bounty form",
		newest ~= nil and newest.vlevel == nil and newest.vcon == "S" and table.concat(levels, " ") == "57 57 57 57 57 57" and wrong == "",
		("newest %s, %s; %s"):format(tostring(newest and newest.vlevel), table.concat(levels, " "), wrong))
end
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

--------------------------------------------------------------------------------
section("The chevron of a rank to give (1.0.12)")
--------------------------------------------------------------------------------

-- The first rank sets the rule: a main at Blade (2) or above, alts at Squire
-- (4), seen from Blade. Corin names his main and goes down to Scout (3): a
-- rank more. Isolde names herself: her alt, at Scout, is above the rank of
-- alts, a rank less, the only one of her player. Then she names her alt: the
-- alt under Blade (a rank more), Isolde above the rank of alts (a rank less),
-- both on her player's row, which points up. Isolde's board is Savages,
-- Ysolde's (Blade, who sees) Classic. Everything is put back after.
local function RankChevrons()
	local function SetRank(client, rank)
		local roster = Mock.GuildRoster()
		for _, entry in ipairs(roster) do
			if entry.guid == client.guid then entry.rank = rank end
		end
		Mock.SetGuildRoster(roster)
		client.state.rank = rank
		advance(11)
		for _, member in ipairs(Mock.clients) do
			if member.online then member.fire("GUILD_ROSTER_UPDATE") end
		end
		advance(2)
	end
	-- Which way a row's chevron points: "none" without one.
	local function Chevron(viewer, row)
		local mark = row and row.cells[1].mark
		if not (mark and mark.on and Shown(mark)) then return "none" end
		if mark.texturePath ~= viewer.ns.Look.ART.rankUp or mark.width ~= 12 or mark.height ~= 9 then return "square" end
		local coords = mark.texCoord or {}
		if coords[1] == 0 and coords[2] == 1 and coords[3] == 0.125 and coords[4] == 0.875 then return "up" end
		if coords[1] == 0 and coords[2] == 1 and coords[3] == 0.875 and coords[4] == 0.125 then return "down" end
		return "coords " .. table.concat(coords, ",")
	end
	local function KeyOf(viewer, guid) return viewer.ns.Stats.AuthorInfo(guid).playerKey or ("char:" .. guid) end
	local function PlayerRowOf(viewer, client)
		local key = KeyOf(viewer, client.guid)
		viewer.ns.UI.SelectTab("players")
		return RowFor(viewer.env.KilledBySavagesFrame.tabFrames.players.view, function(data) return data.key == key end)
	end
	-- On a viewer's board: Isolde's player, Corin's, Ysolde's on the players'
	-- list; Isolde, her alt, Corin on the characters'.
	local function Ways(viewer)
		local ways = {}
		for _, client in ipairs({ S, T, U }) do ways[#ways + 1] = Chevron(viewer, PlayerRowOf(viewer, client)) end
		viewer.ns.UI.SelectTab("characters")
		local view = viewer.env.KilledBySavagesFrame.tabFrames.characters.view
		for _, client in ipairs({ S, Alt, T }) do
			ways[#ways + 1] = Chevron(viewer, RowFor(view, function(data) return data.guid == client.guid end))
		end
		return table.concat(ways, " ")
	end
	local function TipLines(viewer, row)
		row:GetScript("OnEnter")(row)
		return viewer.env.GameTooltip.tooltipLines or {}
	end

	for _, viewer in ipairs({ S, U }) do
		viewer.ns.UI.Show()
		viewer.ns.UI.SetBucket("all")
		viewer.ns.UI.SetPeriod("all")
	end
	local onSavages, onClassic = Ways(S), Ways(U)
	check("no rule yet: no chevron on Isolde's board (Savages) nor on Ysolde's (Classic)", S.env.KilledBySavagesFrame.savages == true
		and U.env.KilledBySavagesFrame.savages == nil and onSavages == "none none none none none none"
		and onClassic == "none none none none none none", onSavages .. " / " .. onClassic)

	S.ns.Ranks.Set(2, 4, 2)
	advance(5)
	T.ns.Identity.SetMain(T.guid)
	S.ns.Identity.SetMain(S.guid)
	advance(5)
	SetRank(T, 3)
	onSavages, onClassic = Ways(S), Ways(U)
	check("Savages: up for a rank more (Corin under Blade), down for an alt above the rank of alts, down on its player's row too",
		onSavages == "down up none none down up", onSavages)
	check("Classic: the same chevrons", onClassic == "down up none none down up", onClassic)

	-- Where it sits: in the Savages look clear of the medal of the first
	-- three, in Classic before a place of three figures.
	local row = PlayerRowOf(S, S)
	local cell = row and row.cells[1]
	local cache = {}
	local markAt = cell and Mock.Rect(cell.mark, cache, row)
	local medalAt = cell and Mock.Rect(cell.medal, cache, row)
	check("Savages: the chevron, 12 x 9, ends 2 units before the medal", markAt ~= nil and medalAt ~= nil and Shown(cell.medal)
		and markAt.right - markAt.left == 12 and markAt.top - markAt.bottom == 9 and medalAt.left - markAt.right >= 2,
		markAt and medalAt and ("%s to %s, medal from %s"):format(markAt.left, markAt.right, medalAt.left))
	row = PlayerRowOf(U, S)
	cell = row and row.cells[1]
	cache = {}
	markAt = cell and Mock.Rect(cell.mark, cache, row)
	local textAt = cell and Mock.Rect(cell.text, cache, row)
	local threeFigures = Mock.TextWidth("999", 12)
	check("Classic: the chevron ends before a place of three figures, right-aligned", markAt ~= nil and textAt ~= nil
		and markAt.right - markAt.left == 12 and textAt.right - threeFigures - markAt.right >= 1.5,
		markAt and textAt and ("%s to %s, text from %s"):format(markAt.left, markAt.right, textAt.right - threeFigures))

	S.ns.Identity.SetMain(Alt.guid)
	advance(5)
	onSavages, onClassic = Ways(S), Ways(U)
	check("Savages: her alt named main (under Blade) and Isolde above the rank of alts: up on her player's row, each its own way on the characters'",
		onSavages == "up up none down up up", onSavages)
	check("Classic: the same chevrons", onClassic == "up up none down up up", onClassic)
	local lines = {}
	for _, said in ipairs(TipLines(S, PlayerRowOf(S, S))) do lines[said] = true end
	check("Savages: that row's tooltip says both, as before", lines[S.ns.L.RANKS_TOOLTIP] == true
		and lines[S.ns.Ranks.Line(S.ns.Ranks.Issue(S.guid))] == true and lines[S.ns.Ranks.Line(S.ns.Ranks.Issue(Alt.guid))] == true)

	-- The ranks to give (1.0.13), on Isolde's: a list of their own, a
	-- line per character, the chevron alone before it (no medal, no place),
	-- the character's face and name, its player under it when another name;
	-- the period and the zone greyed while it is open; a line clicked opens
	-- its player's card.
	do
		S.ns.UI.SelectTab("players")
		local isolde = S.env.KilledBySavagesFrame
		local tab = isolde.tabFrames.players
		Click(tab.filters.ranksButton)
		local view = tab.ranksView
		local issues = S.ns.Ranks.Issues()
		local names = {}
		for _, player in ipairs(S.ns.Stats.Players("all", "all", true)) do names[player.key] = player.name end
		local plain, faces, subs, subShown = true, true, true, 0
		for _, entry in ipairs(Rows(view)) do
			local data = entry.row.data
			local first, who = entry.row.cells[1], entry.row.cells[2]
			if Shown(first.medal) or first.text.text ~= "" or not (first.mark.on and Shown(first.mark)) then plain = false end
			-- The face drawn from its profile (the mock has no art to show).
			local info = S.ns.Stats.AuthorInfo(data.guid)
			if info.race == nil or data.faceRace ~= info.race or data.faceSex ~= info.sex or who.text.text ~= data.name then faces = false end
			local player = data.playerKey and names[data.playerKey]
			local sub = player ~= data.name and player or nil
			if sub then
				subShown = subShown + 1
				if not Shown(who.sub) or who.sub.text ~= sub then subs = false end
			elseif Shown(who.sub) then
				subs = false
			end
		end
		check("Savages: the ranks to give, a list of their own: a line per character, the chevron alone first, no medal",
			#Rows(view) == #issues and #issues == 3 and plain and Shown(view.panel) and not Shown(tab.view.panel)
			and view.caption.text == S.ns.L.RANKS_TITLE_MANY:format(3), #Rows(view))
		local corinWho = RowFor(view, function(data) return data.guid == T.guid end)
		local isoldeWho = RowFor(view, function(data) return data.guid == S.guid end)
		check("Savages: each line has its character's face and name, its player's name under it when another one",
			faces and subs and subShown == 2 and isoldeWho ~= nil and isoldeWho.cells[2].sub.text == "Isolde la Rouge"
			and corinWho ~= nil and not Shown(corinWho.cells[2].sub), ("faces %s, players %s, %d under"):format(tostring(faces), tostring(subs),
			subShown))
		-- The search, on lines to be made again: dressed all the same.
		tab.rankRows = nil
		tab.filters.searchBox:SetText("Isolde")
		local searched, dressed = Rows(view), true
		for _, entry in ipairs(searched) do
			if not Shown(entry.row.cells[2].sub) or entry.row.cells[2].sub.text ~= "Isolde la Rouge" then dressed = false end
		end
		check("Savages: the search narrows the list to her two characters, each with her name under it", #searched == 2 and dressed,
			#searched)
		tab.filters.searchBox:SetText("")
		local period = S.ns.UI.State().period
		Click(isolde.head.periods.buttons[1])
		Click(isolde.head.periods.buttons[2])
		check("Savages: the period and the zone greyed and deaf while it is open", isolde.head.periods.disabled == true
			and isolde.head.buckets.disabled == true and isolde.head.periods.buttons[1].enabled == false
			and S.ns.UI.State().period == period, S.ns.UI.State().period)
		local corinLine = RowFor(view, function(data) return data.guid == T.guid end)
		corinLine:GetScript("OnClick")(corinLine, "LeftButton")
		check("Savages: a line clicked opens its player's card, the list still open", corinLine ~= nil
			and tab.selected == corinLine.data.playerKey and Shown(isolde.sheet) and isolde.sheet.titleText.text == "Corin Vale"
			and Shown(view.panel), isolde.sheet.titleText.text)
		Click(tab.filters.ranksButton)
		check("Savages: shut, the ranking back, the period and the zone with it", Shown(tab.view.panel) and not Shown(view.panel)
			and isolde.head.periods.disabled ~= true and isolde.head.buckets.disabled ~= true)
	end

	S.ns.Identity.SetMain(nil)
	T.ns.Identity.SetMain(nil)
	SetRank(T, 1)
	S.ns.Ranks.Set(nil)
	advance(5)
	onSavages, onClassic = Ways(S), Ways(U)
	check("the rule taken back, the ranks and mains as they were: no chevron left", onSavages == "none none none none none none"
		and onClassic == "none none none none none none", onSavages .. " / " .. onClassic)
	for _, viewer in ipairs({ S, U }) do viewer.ns.UI.Hide() end
	for _, client in ipairs({ S, T, U }) do
		check(client.name .. ": no error recorded", #client.db().errors == 0,
			client.db().errors[1] and (tostring(client.db().errors[1].where) .. ": " .. tostring(client.db().errors[1].message)))
	end
end
RankChevrons()

--------------------------------------------------------------------------------
section("The nemesis' line on my own cards (1.0.14)")
--------------------------------------------------------------------------------

-- Isolde's alt, on another game account of her Battle.net one, comes back in
-- English and dies once, as Corin did on the first night. On Isolde's board
-- (French) her player's card, hers and her alt's are said to her ("t'a tué",
-- "t'a tuée" for the alt, a woman there), Corin's stay "l'a tué" ("l'a tuée"
-- once a woman); on her alt's (English) "killed you" on her player's card,
-- Isolde's and her own, "killed him" on Corin's.
local function NemesisLine()
	-- A card opened from its row, its nemesis' line: the pattern with the
	-- count of the card's own nemesis, and that enemy's name. (A line writes
	-- what it counts, then the name.)
	local function Says(client, tab, field, value, filter, pattern)
		local ui, window = client.ns.UI, client.env.KilledBySavagesFrame
		ui.SelectTab(tab)
		local row = RowFor(window.tabFrames[tab].view, function(data) return data[field] == value end)
		if not row then return false, "no row" end
		Click(row)
		local state = ui.State()
		local nemesis = client.ns.Stats.Killers(state.period, state.bucket, filter, 1)[1]
		local texts = window.sheet.written or {}
		local said, name
		for index, text in ipairs(texts) do
			if text == client.ns.L.LOOK_NEMESIS then said, name = texts[index + 1], texts[index + 2] end
		end
		return nemesis ~= nil and said == pattern:format(nemesis.count) and name == nemesis.name, tostring(said) .. " / " .. tostring(name)
	end

	Alt.state.locale = "enUS"
	Alt.login()
	advance(30)
	DiedTo(Alt, HORDE[2])
	local function Deaths(client, guid)
		local count = 0
		for _, row in ipairs(client.ns.Stats.Killers("all", "all", { guid = guid })) do count = count + row.count end
		return count
	end
	local synced = Mock.advanceUntil(function()
		return Deaths(S, Alt.guid) == 1 and Deaths(Alt, S.guid) >= 1 and Deaths(Alt, T.guid) >= 1
	end, 120)
	for _, client in ipairs({ S, Alt }) do
		client.ns.UI.Show()
		client.ns.UI.SetBucket("all")
		client.ns.UI.SetPeriod("all")
	end
	-- The roster a board asks for as it opens comes now, not in what follows.
	advance(1)
	-- Women in the profile the other board holds of them: the alt on
	-- Isolde's, Isolde on the alt's (and Corin, further down). No time passes
	-- before all is put back, so nothing of it is sent.
	local altHeld, isoldeHeld = S.db().authors[Alt.guid].profile, Alt.db().authors[S.guid].profile
	local corinHeld = S.db().authors[T.guid].profile
	local altSex, isoldeSex, corinSex = altHeld.sex, isoldeHeld.sex, corinHeld.sex
	local function Redraw(client)
		client.ns.Stats.Invalidate()
		client.ns.UI.Refresh()
	end
	altHeld.sex, isoldeHeld.sex = 3, 3
	Redraw(S)
	Redraw(Alt)
	local key, corinKey = S.ns.Identity.me.playerKey, S.ns.Stats.AuthorInfo(T.guid).playerKey
	check("the alt's board is in English, the same player as Isolde's, both hold each other's deaths", synced and Alt.ns.L.LOOK_NEMESIS == "Nemesis"
		and Alt.env.KilledBySavagesFrame.savages == true and key ~= nil and Alt.ns.Identity.me.playerKey == key and corinKey ~= nil
		and S.ns.Identity.IsOwn(Alt.guid) == false and Alt.ns.Identity.IsOwn(S.guid) == false)

	-- Isolde's board: her player goes by her alt, her main by default, whose
	-- sex the card takes.
	local ok, said = Says(S, "players", "key", key, { playerKey = key }, "t'a tuée %d fois")
	check("French, my player's card: \"t'a tuée\"", ok, said)
	ok, said = Says(S, "characters", "guid", S.guid, { guid = S.guid }, "t'a tué %d fois")
	check("French, the card of the character I play: \"t'a tué\"", ok, said)
	ok, said = Says(S, "characters", "guid", Alt.guid, { guid = Alt.guid }, "t'a tuée %d fois")
	check("French, the card of my alt on another game account: \"t'a tuée 1 fois\"", ok and said:sub(1, 16) == "t'a tuée 1 fois", said)
	ok, said = Says(S, "characters", "guid", T.guid, { guid = T.guid }, "l'a tué %d fois")
	check("French, another member's card: still \"l'a tué\"", ok, said)
	ok, said = Says(S, "players", "key", corinKey, { playerKey = corinKey }, "l'a tué %d fois")
	check("French, another player's card: still \"l'a tué\"", ok, said)
	corinHeld.sex = 3
	Redraw(S)
	ok, said = Says(S, "characters", "guid", T.guid, { guid = T.guid }, "l'a tuée %d fois")
	check("French, another member's card, a woman: still \"l'a tuée\"", ok, said)

	-- Her alt's board, her player by the alt too.
	ok, said = Says(Alt, "players", "key", key, { playerKey = key }, "killed you %d time(s)")
	check("English, my player's card: \"killed you\"", ok, said)
	ok, said = Says(Alt, "characters", "guid", Alt.guid, { guid = Alt.guid }, "killed you %d time(s)")
	check("English, the card of the character I play: \"killed you\"", ok, said)
	ok, said = Says(Alt, "characters", "guid", S.guid, { guid = S.guid }, "killed you %d time(s)")
	check("English, the card of my character on another game account: \"killed you\"", ok, said)
	ok, said = Says(Alt, "characters", "guid", T.guid, { guid = T.guid }, "killed him %d time(s)")
	check("English, another member's card: still \"killed him\"", ok, said)
	ok, said = Says(Alt, "players", "key", corinKey, { playerKey = corinKey }, "killed him %d time(s)")
	check("English, another player's card: still \"killed him\"", ok, said)

	-- A character of this game account whose last profile went out under an
	-- older key (a BattleTag not readable then): mine all the same, on its
	-- card and on the card of the player it makes alone.
	local OLD = "acc:0ddba11e"
	altHeld.playerKey = OLD
	S.db().characters[Alt.guid] = { createdAt = 0 }
	Redraw(S)
	ok, said = Says(S, "characters", "guid", Alt.guid, { guid = Alt.guid }, "t'a tuée %d fois")
	local okPlayer, saidPlayer = Says(S, "players", "key", OLD, { playerKey = OLD }, "t'a tuée %d fois")
	check("French, a character of this game account under an older player key: \"t'a tuée\" on its card and its player's",
		ok and okPlayer, said .. " | " .. saidPlayer)
	altHeld.playerKey, S.db().characters[Alt.guid] = key, nil
	altHeld.sex, isoldeHeld.sex, corinHeld.sex = altSex, isoldeSex, corinSex
	Redraw(S)
	Redraw(Alt)

	for _, client in ipairs({ S, Alt }) do
		client.ns.UI.Hide()
		check(client.name .. ": no error recorded", #client.db().errors == 0,
			client.db().errors[1] and (tostring(client.db().errors[1].where) .. ": " .. tostring(client.db().errors[1].message)))
	end
	Alt.logout()
end
NemesisLine()

--------------------------------------------------------------------------------
section("Every text whole and inside its panel (1.0.12)")
--------------------------------------------------------------------------------

-- From here on the fake client measures (Mock.MEASURE): a text's width is an
-- estimate, a little wide, and places come from the anchors it keeps.
-- tests/layout.lua tells a text cut (one line wider than its room, more lines
-- than its height) or out of the panel it is drawn in. Four new players of
-- the guild's first rank (who may publish and set who may): the two looks in
-- the two languages. The guild's ranks become ten names of 15 letters, the
-- game's longest: the news form's rank buttons take five lines in the
-- Savages look. Last of the file: the ranks and the measures stay so.
local function TextsInPanels()
	local Layout = dofile("tests/layout.lua")(Mock)
	Mock.MEASURE = true
	local LONG_RANKS = { "Seigneur guerre", "Héraut d'ombres", "Lame de l'élite", "Éclaireur alpha", "Écuyer de garde",
		"Proie favorite", "Recrue en essai", "Vétéran marches", "Champion arènes", "Banni de meute" }
	local function LongRanks(count)
		for index = #Mock.RANKS, 1, -1 do Mock.RANKS[index] = nil end
		for index = 1, count do Mock.RANKS[index] = LONG_RANKS[index] end
	end
	LongRanks(10)
	local cast = {
		{ label = "Savages fr", spec = { name = "Aldric Venn", guid = Guid(811), class = "WARRIOR", race = "Human", battleTag = "Aldric#1101" } },
		{ label = "Savages en", spec = { name = "Brena Holt", guid = Guid(812), class = "PRIEST", race = "Dwarf", battleTag = "Brena#1202",
			locale = "enUS" } },
		{ label = "Classic fr", classic = true, spec = { name = "Cassel Dorn", guid = Guid(813), class = "ROGUE", race = "Gnome",
			battleTag = "Cassel#1303" } },
		{ label = "Classic en", classic = true, spec = { name = "Dalia Rook", guid = Guid(814), class = "MAGE", race = "Human",
			battleTag = "Dalia#1404", locale = "enUS" } },
	}
	local roster = { { guid = S.guid, rank = 0 }, { guid = T.guid, rank = 1 }, { guid = Alt.guid, rank = 3 }, { guid = U.guid, rank = 2 } }
	for _, player in ipairs(cast) do
		player.spec.lifetime, player.spec.rank = 20, 0
		if player.classic then player.spec.saved = { settings = { look = "classic" } } end
		player.client = NewClient(player.spec)
		roster[#roster + 1] = { guid = player.client.guid, rank = 0 }
	end
	Mock.SetGuildRoster(roster)
	for _, player in ipairs(cast) do player.client.login() end
	advance(30)
	KillingBlow(cast[1].client, HORDE[6])
	KillingBlow(cast[3].client, HORDE[6])
	-- Two announcements, the first with the link of its Discord message: the
	-- line under the title is at its longest while some wait to be read.
	local first = cast[1].client
	local linked = first.ns.News.Publish({ title = "Sortie au Bastion", when = Mock.Server() + 2 * 86400,
		text = "Rendez-vous devant la porte.\nDeux groupes, départ 21 h.",
		link = "https://discord.com/channels/1234567890123456789/1234567890123456789/1234567890123456789" })
	advance(5)
	first.ns.News.Publish({ title = "Raid du soir", when = Mock.Server() + 3 * 86400, text = "Potions et réparations." })
	-- A price on a head, the longest one member's form takes, paid at each of
	-- ten kills: the Bounties tab opens on its card (1.0.14).
	local function Wanted(number, name)
		Mock.AddPlayer(Guid(number), { name = name, class = "ROGUE", race = "Orc", faction = "Horde" })
		return { guid = Guid(number), tail = first.ns.Util.Tail(Guid(number)), name = name, class = "ROGUE", race = "Orc", level = 60 }
	end
	local dearId = first.ns.Bounty.Post(Wanted(823, "Zulgarath"), first.ns.Records.MAX_COPPER - 100, 30, "k", 10)
	advance(30)

	-- Every text of the board: every tab and the four option pages, the
	-- announcement read, the form new and correcting one (its error shown),
	-- the Bug / Suggestion panel.
	local function Audit(client)
		local ui, window, troubles = client.ns.UI, client.env.KilledBySavagesFrame, {}
		local function Add(where, list)
			for _, entry in ipairs(list) do troubles[#troubles + 1] = where .. ": " .. entry end
		end
		for _, key in ipairs(ui.tabOrder) do
			Click(window.tabButtons[key])
			Add(key, Layout.Problems(window, client.frames, window))
			if key == "bounties" and window.savages and not (Shown(window.sheet)
				and Said(window.sheet.written, client.ns.L.LOOK_EACH_SMALL:format(10, 0))) then
				Add(key, { "no card of a bounty paid at each kill" })
			end
		end
		Click(window.tabButtons.options)
		for _, key in ipairs({ "general", "animations", "bounties", "tests" }) do
			ui.SelectOptionPage(window.tabFrames.options, key)
			Add("options " .. key, Layout.Problems(window, client.frames, window))
		end
		ui.SelectOptionPage(window.tabFrames.options, "general")
		Click(window.tabButtons.news)
		local tab = window.tabFrames.news
		tab.selected = linked.id
		ui.Refresh()
		Add("news read", Layout.Problems(window, client.frames, tab))
		Click(tab.newButton)
		Add("news form", Layout.Problems(window, client.frames, tab))
		Click(tab.form.cancel)
		Click(tab.edit)
		tab.form.error:SetText(client.ns.L.NEWS_ERROR_RIGHT)
		Add("news form correcting", Layout.Problems(window, client.frames, tab))
		tab.form.error:SetText("")
		Click(tab.form.cancel)
		Click(window.bugButton)
		Add("Bug panel", Layout.Problems(window, client.frames, window.bugPanel))
		window.bugPanel:Hide()
		return troubles
	end
	for _, player in ipairs(cast) do
		player.client.slash("")
		local troubles = Audit(player.client)
		check(player.label .. ": every text of the board whole and inside its panel (tabs, option pages, news form, Bug panel)",
			#troubles == 0, table.concat(troubles, " | "):sub(1, 400))
	end

	for _, player in ipairs(cast) do
		local client, label = player.client, player.label
		local texts = client.ns.L
		local window = client.env.KilledBySavagesFrame
		local function Whole(region, under) return #Layout.Problems(window, { region }, under or window) == 0 end
		local function Where(region) return Layout.Where(region, window) or { left = 0, right = 0, top = 0, bottom = 0 } end
		local function Lines(holder) return math.floor((Where(holder).top - Where(holder).bottom + 3) / 23 + 0.5) end
		Click(window.tabButtons.news)
		local tab = window.tabFrames.news
		Click(tab.newButton)
		local newsForm = tab.form
		-- The line on whom it is for clear of the error and the buttons at the
		-- panel's foot, an error shown.
		local function Clear()
			newsForm.error:SetText(texts.NEWS_ERROR_RIGHT)
			local foot = math.max(Where(newsForm.error).top, Where(newsForm.publish).top, Where(newsForm.cancel).top)
			local clear = Where(newsForm.hint).bottom >= foot + 4 and Whole(newsForm.hint)
			newsForm.error:SetText("")
			return clear
		end
		local level, ranks = Where(newsForm.level), Where(newsForm.rankHolder)
		check(label .. ": the level and its box sit under For in the labels' column, inside the panel", Whole(newsForm.levelLabel)
			and level.right <= ranks.left - 4 and level.top <= Where(newsForm.forLabel).bottom and level.left >= Where(tab.detail).left + 4
			and level.bottom >= Where(tab.detail).bottom + 4, ("%d / %d"):format(level.right, ranks.left))
		if not player.classic then
			check(label .. ": the form's date note is one line inside the panel", Whole(newsForm.dateHint))
			local lines, well = Lines(newsForm.rankHolder), Where(newsForm.well)
			check(label .. ": ten long ranks take five lines: the description gives up their room, the line on whom stays clear",
				lines == 5 and well.top - well.bottom == 32 and Clear(), ("%d lines, well %d"):format(lines, well.top - well.bottom))
			LongRanks(6)
			newsForm.FillRanks()
			lines, well = Lines(newsForm.rankHolder), Where(newsForm.well)
			check(label .. ": six take three lines: the description keeps its height, the line on whom stays clear",
				lines == 3 and well.top - well.bottom == 60 and Clear(), ("%d lines, well %d"):format(lines, well.top - well.bottom))
			LongRanks(10)
			newsForm.FillRanks()
		else
			check(label .. ": ten long ranks: the line on whom stays clear of the error and the buttons", Clear())
		end
		Click(newsForm.cancel)
		tab.selected = linked.id
		client.ns.UI.Refresh()
		local hint = tab.view.linkHint
		if not player.classic then
			local link, copyLine, edit = Where(tab.view.link), Where(hint), Where(tab.edit)
			check(label .. ": the line on copying the link is under its box, inside the panel, the buttons further down",
				Shown(hint) and Whole(hint) and copyLine.top <= link.bottom and math.abs(copyLine.left - link.left) <= 1 and edit.top <= copyLine.bottom - 8,
				("%d %d %d"):format(link.bottom, copyLine.bottom, edit.top))
			local sub, list = Where(tab.subText), Where(tab.list)
			check(label .. ": the line under the news title is whole, in the head above the list",
				tab.subText.text:find(texts.LOOK_NEWS_FROM, 1, true) ~= nil and Whole(tab.subText) and sub.bottom >= list.top + 4)
			Click(window.tabButtons.me)
			local meTab = window.tabFrames.me
			local aliasAt, summaryAt = Where(meTab.aliasHint), Where(meTab.summary)
			check(label .. ": the line on my display name is whole beside its box, above the summary",
				Whole(meTab.aliasHint) and aliasAt.bottom >= summaryAt.top + 2, ("%s %d / %d"):format(tostring(Whole(meTab.aliasHint)),
				aliasAt.bottom, summaryAt.top))
		else
			check(label .. ": the line on copying the link ends inside the panel", Shown(hint) and Whole(hint))
			Click(window.tabButtons.options)
			client.ns.UI.SelectOptionPage(window.tabFrames.options, "bounties")
			local follow
			for _, box in ipairs(window.tabFrames.options.prefBoxes or {}) do
				if box.key == "followInstances" then follow = box end
			end
			check(label .. ": the option on following in dungeons has its label whole on one line",
				follow ~= nil and Shown(follow) and Whole(follow.label))
			client.ns.UI.SelectOptionPage(window.tabFrames.options, "general")
		end
	end

	-- The price on a bounty's card (1.0.14), whatever the form takes: no
	-- gold, silver alone, gold of one figure to the seven a pot has when a
	-- thousand members give the most, with silver or without; paid once, or
	-- at each of 3 or 10 kills, none or all of them paid. The amount and the
	-- words after it are whole and in the card, no text is on another; the
	-- words are beside the amount, the next line where it always was, when
	-- both fit in the card, else under it.
	local function PriceCards(client)
		local sheet, texts, bounty = client.env.KilledBySavagesFrame.sheet, client.ns.L, {}
		for key, value in pairs(client.ns.Bounty.Get(dearId)) do bounty[key] = value end
		local pool, room = sheet.pools.text, client.ns.Look.CARD_W - 40
		local seen, troubles = { beside = 0, under = 0, lines = 0 }, {}
		local function Price(copper, mode, max, paid)
			bounty.pot = { [first.ns.Identity.me.tail] = copper > 0 and copper or nil }
			bounty.mode, bounty.max, bounty.paidKills = mode, max, paid
			client.ns.UI.BountyCard(sheet, bounty)
			local words = copper == 0 and texts.LOOK_NO_GOLD or mode == "k" and texts.LOOK_EACH_SMALL:format(max, paid) or texts.LOOK_ONCE_SMALL
			-- The amount, the only text at 30; the words come next, then "Posted by".
			local at
			for index, region in ipairs(pool) do
				if region.shown and region.font.size == 30 then at = index end
			end
			local amount, after, below = Layout.Where(pool[at], sheet), Layout.Where(pool[at + 1], sheet), Layout.Where(pool[at + 2], sheet)
			local where = Mock.TextWidth(pool[at].text, 30) + 6 + Mock.TextWidth(words, 11) <= room and "beside" or "under"
			local placed
			if where == "beside" then
				placed = after.left == amount.right + 6 and after.bottom == amount.bottom + 5 and below.top == amount.top - 36
			else
				placed = after.left == amount.left and after.top <= amount.bottom and below.top <= after.bottom - 4
			end
			local wrong = Layout.Problems(sheet, pool)
			for _, overlap in ipairs(Layout.Overlaps(sheet, pool)) do wrong[#wrong + 1] = overlap end
			if pool[at + 1].text ~= words then wrong[#wrong + 1] = "its words are " .. tostring(pool[at + 1].text) end
			if not placed then wrong[#wrong + 1] = "its words not " .. where .. " it" end
			if #wrong > 0 then troubles[#troubles + 1] = ("%s, %s: %s"):format(pool[at].text, words, table.concat(wrong, " ; ")) end
			seen[where] = seen[where] + 1
			if amount.top - amount.bottom > 30 then seen.lines = seen.lines + 1 end
		end
		for figures = 0, 7 do
			local gold = (tonumber(("8"):rep(figures)) or 0) * GOLD
			for _, silver in ipairs({ 0, 5, 88 }) do
				for _, paying in ipairs({ { "1", 1, 0 }, { "k", 3, 0 }, { "k", 10, 0 }, { "k", 10, 10 } }) do
					Price(gold + silver * 100, unpack(paying))
				end
			end
		end
		return troubles, seen
	end
	for _, player in ipairs(cast) do
		if not player.classic then
			player.client.ns.UI.SelectBounty(dearId)
			local troubles, seen = PriceCards(player.client)
			check(player.label .. ": a bounty's card at any price: every text whole, inside, clear of the others; the words beside the amount or under it",
				#troubles == 0 and seen.beside > 0 and seen.under > 0, ("%d wrong of %d beside and %d under; %s"):format(#troubles, seen.beside,
				seen.under, table.concat(troubles, " | "):sub(1, 400)))
			-- "88888 po 88 pa" and more, in French: wider than the card by the
			-- mock's widths only, the game's own letters are narrower.
			if player.client.state.locale == "frFR" then
				check(player.label .. ": an amount wider than the card goes on two lines", seen.lines > 0, seen.lines)
			end
		end
	end

	-- The bounties of 1.0.12 on the board: a kill two members hold, its
	-- "Shares" list open on two names of twelve letters, and a kill alone a
	-- member saw die, its witness by name in the kill's line. The four are
	-- heralds, and none of them is paid by these kills. What 1.0.12 adds is
	-- looked at: the list and the witness's line, in the Savages look inside
	-- the card's scroll child (placed by the fake client, SetScrollChild).
	-- (The Classic detail cuts a kill's line with two long names, its whole
	-- text in the tooltip: so since before 1.0.12.)
	local function Member(number, name, class)
		local member = NewClient({ name = name, guid = Guid(number), class = class, race = "Human", lifetime = 20, rank = 3,
			battleTag = name:sub(1, 6) .. "#" .. number })
		roster[#roster + 1] = { guid = member.guid, rank = 3 }
		return member
	end
	local hunter = Member(815, "Wolfhartbane", "WARRIOR")
	local partner = Member(816, "Silverbrooke", "HUNTER")
	local seer = Member(817, "Thornewhisle", "DRUID")
	Mock.SetGuildRoster(roster)
	for _, member in ipairs({ hunter, partner, seer }) do member.login() end
	advance(30)
	local together, watched = Wanted(821, "Grukmalthar"), Wanted(822, "Vexalindra")
	local togetherId = first.ns.Bounty.Post(together, 4 * GOLD, 30, "1")
	local watchedId = first.ns.Bounty.Post(watched, 2 * GOLD, 30, "1")
	advance(10)
	-- The partner's assist and the hunter's killing blow: one death.
	partner.state.target = together.guid
	partner.fire("UNIT_DIED", together.guid)
	GainHK(partner)
	KillingBlow(hunter, together)
	KillingBlow(hunter, watched)
	seer.ns.Bounty.Witness(watched.tail, 1424, 0.45, 0.62)
	local function Ready(client)
		local a, b = client.ns.Bounty.Get(togetherId), client.ns.Bounty.Get(watchedId)
		return a ~= nil and a.claims[1] ~= nil and #a.claims[1].beneficiaries == 2 and b ~= nil and b.claims[1] ~= nil
			and b.claims[1].witness ~= nil
	end
	local claimsIn = Mock.advanceUntil(function()
		for _, player in ipairs(cast) do
			if not Ready(player.client) then return false end
		end
		return true
	end, 120)
	local function Visible(region, root)
		local depth = 0
		while region and depth < 64 do
			if region.shown == false then return false end
			if region == root then return true end
			region, depth = region.parent, depth + 1
		end
		return false
	end
	local function Saying(client, window, fragment)
		for _, region in ipairs(client.frames) do
			if region.kind == "FontString" and type(region.text) == "string" and region.text:find(fragment, 1, true) and Visible(region, window) then
				return region
			end
		end
		return nil
	end
	for _, player in ipairs(cast) do
		local client, label, texts = player.client, player.label, player.client.ns.L
		local window = client.env.KilledBySavagesFrame
		client.ns.UI.SelectBounty(togetherId)
		local opener
		if player.classic then
			opener = window.tabFrames.bounties.detail.claims[1].shares
		else
			local said = Saying(client, window, texts.CLAIM_SHARES)
			opener = said and said.parent
			while opener and not (opener.GetScript and opener:GetScript("OnClick")) do opener = opener.parent end
		end
		if opener then Click(opener) end
		local owner = player.classic and window.tabFrames.bounties.detail or window.sheet
		local rows = 0
		for _, row in ipairs(owner and owner.shareList and owner.shareList.rows or {}) do
			if Visible(row, window) then rows = rows + 1 end
		end
		local listTroubles = owner and owner.shareList and Layout.Problems(window, client.frames, owner.shareList) or { "no list" }
		client.ns.UI.SelectBounty(watchedId)
		local witnessLine = Saying(client, window, texts.CLAIM_WITNESSED_BY:format("Thornewhisle"))
		local witnessTroubles = witnessLine and Layout.Problems(window, { witnessLine }, window) or {}
		check(label .. ": a kill's Shares list open on two long names, a witness by name: every text whole and inside its panel", claimsIn
			and opener ~= nil and rows == 2 and witnessLine ~= nil and #listTroubles == 0 and #witnessTroubles == 0,
			("%s %s %d %s | %s | %s"):format(tostring(claimsIn), tostring(opener ~= nil), rows, tostring(witnessLine ~= nil),
			table.concat(listTroubles, " ; "):sub(1, 200), table.concat(witnessTroubles, " ; "):sub(1, 200)))
	end

	-- The checker itself: a text wider than its line is cut, one with more
	-- lines than its height too, one past its panel's edge is out, a hidden
	-- one is not looked at.
	local probeBoard = first.env.KilledBySavagesFrame
	local probe = probeBoard:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	probe:SetPoint("TOPLEFT", probeBoard, "TOPLEFT", 10, -10)
	probe:SetWidth(40)
	probe:SetWordWrap(false)
	probe:SetText("A line far wider than its forty pixels")
	local cut = Layout.Problems(probeBoard, { probe })
	probe:SetWordWrap(true)
	probe:SetHeight(12)
	local tall = Layout.Problems(probeBoard, { probe })
	probe:ClearAllPoints()
	probe:SetPoint("TOPLEFT", probeBoard, "TOPRIGHT", -20, -10)
	probe:SetWidth(0)
	local out = Layout.Problems(probeBoard, { probe })
	probe:Hide()
	local hidden = Layout.Problems(probeBoard, { probe })
	check("the checker sees a line cut, lines cut in their height, a text out of its panel, and passes a hidden one",
		#cut == 1 and cut[1]:find("cut: one line", 1, true) ~= nil and #tall == 1 and tall[1]:find("line(s)", 1, true) ~= nil
		and #out == 1 and out[1]:find("out of board", 1, true) ~= nil and #hidden == 0,
		table.concat(cut, ";") .. " / " .. table.concat(tall, ";") .. " / " .. table.concat(out, ";"))
	-- A list's cell is told cut by the width it is held to alone (1.0.14): the
	-- mock knows no place for a row.
	local lone = Look.Text(probeBoard, 11, "bone")
	lone:SetWidth(40)
	lone:SetText("Wider than forty pixels")
	local tight = Layout.CellTrouble(lone)
	lone:SetWidth(400)
	check("the checker sees a list's cell cut at its width, and passes it in a wider one", tight ~= nil and Layout.CellTrouble(lone) == nil, tostring(tight))
	lone:Hide()
	-- In the card, what passes the side of its scroll frame is cut there by
	-- the game, short of the card's own edge (1.0.14); two texts one on
	-- another are seen, side by side they pass.
	local sheet = probeBoard.sheet
	local past, under = Look.Text(sheet.child, 11, "bone"), Look.Text(sheet.child, 11, "bone")
	past:SetPoint("TOPRIGHT", sheet.child, "TOPRIGHT", 5, 0)
	past:SetText("Past the side")
	under:SetPoint("TOPRIGHT", sheet.child, "TOPRIGHT", 0, -6)
	under:SetText("Under it")
	sheet:Show()
	local side, over = Layout.Problems(sheet, { past, under }), Layout.Overlaps(sheet, { past, under })
	under:SetPoint("TOPRIGHT", past, "TOPLEFT", -2, 0)
	local apart = Layout.Overlaps(sheet, { past, under })
	past:Hide()
	under:Hide()
	check("the checker sees a text past the side of the card's scroll frame, and two texts one on another", #side == 1
		and side[1]:find("Past the side", 1, true) ~= nil and side[1]:find("by about 5 px", 1, true) ~= nil and #over == 1 and #apart == 0,
		table.concat(side, ";") .. " / " .. table.concat(over, ";") .. " / " .. table.concat(apart, ";"))

	-- The ranks to give (1.0.13): the list empty, then with a rule and a
	-- member without the addon whose note, 29 letters long, calls it an alt,
	-- its rank and the one expected two of the long ones.
	local function RanksAudit(client)
		local window = client.env.KilledBySavagesFrame
		Click(window.tabButtons.players)
		local tab = window.tabFrames.players
		Click(tab.filters.ranksButton)
		local problems, lines = Layout.Problems(window, client.frames, window), #Rows(tab.ranksView)
		Click(tab.filters.ranksButton)
		return problems, lines
	end
	for _, player in ipairs(cast) do
		local problems, lines = RanksAudit(player.client)
		check(player.label .. ": the ranks to give, empty: every text whole and inside its panel", lines == 0 and #problems == 0,
			table.concat(problems, " | "):sub(1, 400))
	end
	Mock.AddPlayer(Guid(815), { name = "Corvin Ashdale", class = "HUNTER", race = "Dwarf", faction = "Alliance", guild = GUILD })
	roster[#roster + 1] = { guid = Guid(815), rank = 6, note = "Reroll de Aldric Venn le Sage" }
	Mock.SetGuildRoster(roster)
	first.ns.Ranks.Set(2, 4, 0)
	advance(11)
	for _, member in ipairs(Mock.clients) do
		if member.online then member.fire("GUILD_ROSTER_UPDATE") end
	end
	advance(5)
	for _, player in ipairs(cast) do
		local problems, lines = RanksAudit(player.client)
		check(player.label .. ": the ranks to give, a line with two long ranks and a long note: every text whole and inside its panel",
			lines >= 1 and #problems == 0, lines .. " lines; " .. table.concat(problems, " | "):sub(1, 400))
	end

	-- The prices in the lists (1.0.14), whatever a bounty takes: no gold,
	-- silver alone, gold of one figure to six, with silver or without; given
	-- by one member, by twelve, by more; paid once or at each kill; at the
	-- mock's widths, with letters a tenth wider (another interface scale),
	-- then with letters that make one of these texts as wide as its cell to
	-- the px, where the game may cut it. A cell writes its price whole, in the
	-- first way its column holds: on one line, where it always was; "/ kill"
	-- under the amount; the silver under the gold. A Classic row has one line:
	-- the honor in one word, "8 po 88", the givers in brackets; on its hunting
	-- boards the price starts over the end of the name's room first, when the
	-- name leaves it free, and shortens the name only when no way fits. The
	-- rest of the row stays as it was, and every head is whole, with its arrow
	-- when its column is the sorted one. The bounties of the boards are on an
	-- enemy with a short name and on one with a name of 25 letters.
	local hunted = { Wanted(824, "Grukk Ash"), Wanted(825, "Morgathianes Ebonwhispers") }
	for index, enemy in ipairs(hunted) do
		KillingBlow(first, enemy)
		DiedTo(first, enemy)
		hunted[index] = first.ns.Bounty.Post(enemy, 5 * GOLD, 30, "1")
	end
	advance(30)
	local function PriceLists(player)
		local client = player.client
		local ui, texts, window = client.ns.UI, client.ns.L, client.env.KilledBySavagesFrame
		local copper, givers, each
		local used, troubles = {}, {}
		local function Kill(text) return each and texts.LOOK_PER_KILL:format(text) or text end
		-- The ways a column may write the price, the best first: a line, or
		-- one and what goes under it.
		local function Amount(honor)
			local kill = each and "/ kill" or nil
			if copper == 0 then return { { Kill(honor) }, { honor, kill }, { texts.LOOK_HONOR, kill } } end
			local silver = copper % GOLD
			local ways = { { Kill(ui.Money(copper)) }, { ui.Money(copper), kill } }
			if silver > 0 and copper > silver then ways[3] = { ui.Money(copper - silver), Kill(ui.Money(silver)) } end
			return ways
		end
		local WAYS = {
			["list price"] = function() return copper > 0 and Amount() or { { texts.LOOK_HONOR } } end,
			["list pot"] = function()
				if copper == 0 then return { { texts.LOOK_POT_NONE } } end
				local count = (givers == 1 and texts.LOOK_GIVERS_ONE or texts.LOOK_GIVERS_MANY):format(givers)
				return { { count }, { count:match("^(%d+) (.+)$") } }
			end,
			["board price"] = function() return Amount(texts.MONEY_HONOR) end,
		}
		if player.classic then
			local function OneLine(amount, honor)
				local silver = amount % GOLD
				local ways = { { amount > 0 and ui.Money(amount) or honor } }
				if amount == 0 then ways[2] = { texts.LOOK_HONOR } end
				if silver > 0 and amount > silver then ways[2] = { ("%s %d"):format(ui.Money(amount - silver), silver / 100) } end
				return ways
			end
			-- The poster's own price, at most what one form takes; then the pot.
			WAYS["list price"] = function() return OneLine(math.min(copper, first.ns.Records.MAX_COPPER), texts.MONEY_HONOR) end
			WAYS["list pot"] = function()
				local money, count = ui.Money(copper), copper > 0 and givers or 0
				return { { texts.BOUNTY_GIVERS:format(money, count) }, { count > 0 and ("%s (%d)"):format(money, count) or money }, { money } }
			end
			WAYS["board price"] = function() return OneLine(copper, texts.LOOK_HONOR) end
		end
		-- What is wrong with a cell, or nil: a price is written in the way
		-- expected, whole and in its place; another cell is as it was at rest.
		local function Wrong(where, row, index, column, x, rest)
			local cell, text = row.cells[index], row.cells[index].text
			local what = column.key == "bountyText" and " price" or column.key == "potText" and " pot"
			local name = player.classic and where == "board" and row.cells[1].text or nil
			if not what then
				local held = text == name and column.width - 28 or text.width
				return (text.text ~= rest[index].text or held ~= rest[index].width) and ("its %s changed"):format(column.key) or nil
			end
			local room, size, ways, number = column.width - 8, Mock.FontSize(text), WAYS[where .. what](), nil
			local free = name and math.max(0, rest[1].width - math.ceil(Mock.TextWidth(name.text, Mock.FontSize(name))) - 3) or 0
			for at, way in ipairs(ways) do
				if not number and Mock.TextWidth(way[1], size) <= room + free - 0.1 then number = at end
			end
			number = number or #ways
			used[where .. what .. " " .. number] = true
			local sub = cell.sub and Shown(cell.sub) and cell.sub or nil
			local second = sub and sub.text:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "") or nil
			if text.text ~= ways[number][1] or second ~= ways[number][2] then return ("says %s / %s"):format(tostring(text.text), tostring(second)) end
			local trouble = Layout.CellTrouble(text) or sub and Layout.CellTrouble(sub)
			if trouble then return trouble end
			if player.classic then
				-- The name gives nothing to a price that fits, else what it
				-- lacks and a px or two to spare, from its free end first.
				local lack, given = Mock.TextWidth(text.text, size) - room, name and rest[1].width - name.width or 0
				local held = text.width == room + given and text.points[1].point == "RIGHT"
				if lack <= -0.1 then
					held = held and given == 0
				else
					used[lack <= free and "board name whole" or "board name shortened"] = true
					held = held and given > lack and given <= lack + 2 and not (free > 0 and lack <= free and Layout.CellTrouble(name))
				end
				return not held and ("held to %d px, %d off the name"):format(text.width, given) or nil
			end
			-- As a name over the line under it; alone, in the middle of the row.
			local function At(region, point, y)
				local anchor = region.points[1]
				return #region.points == 1 and anchor.point == point and anchor.relativeTo == row and anchor.relativePoint == "LEFT"
					and anchor.x == x + 2 and anchor.y == y and region.width == room
			end
			local placed = sub and At(text, "BOTTOMLEFT", 1) and At(sub, "TOPLEFT", -1) or not sub and At(text, "LEFT", 0)
			local sized = size == (where .. what == "list price" and (copper > 0 and 13 or 10) or 11) and (not sub or Mock.FontSize(sub) == 10)
			-- The silver under the gold is gold too, as the amount it ends.
			local toned = number < 3 or copper == 0 or sub.text:find(client.ns.Look.Code("gold") .. ui.Money(copper % GOLD) .. "|r", 1, true) == 1
			return not (placed and sized and toned) and ("%s / %s: not in its place, its size or its colour"):format(text.text, tostring(second)) or nil
		end
		for _, place in ipairs({ { tab = "bounties", where = "list", views = { "list" }, ids = { dearId } },
			{ tab = "hunt", where = "board", views = { "victims", "killers" }, ids = hunted } }) do
			local tab, kept, rest = window.tabFrames[place.tab], {}, {}
			for _, id in ipairs(place.ids) do
				local bounty = client.ns.Bounty.Get(id)
				kept[id] = { pot = bounty.pot, copper = bounty.copper, mode = bounty.mode, max = bounty.max }
			end
			ui.SelectTab(place.tab)
			-- The card stays closed: it has its own sweep above.
			tab.sheetClosed = true
			local function Cells(name, id)
				local row, x = RowFor(tab[name], function(data) return data.id == id or data.bountyId == id end), 8
				rest[name .. id] = rest[name .. id] or {}
				for index, column in ipairs(tab[name].columns) do
					local text = row.cells[index].text
					rest[name .. id][index] = rest[name .. id][index] or { text = text.text, width = text.width }
					local wrong = Wrong(place.where, row, index, column, x, rest[name .. id])
					if wrong then troubles[#troubles + 1] = ("%s, %s"):format(name, wrong) end
					x = x + column.width
				end
			end
			local function Price(gold, silver, mode, count)
				copper, each, givers = gold * GOLD + silver * 100, mode == "k", gold > 0 and count or 1
				for _, id in ipairs(place.ids) do
					local bounty = client.ns.Bounty.Get(id)
					bounty.pot = { [first.ns.Identity.me.tail] = copper > 0 and copper - (givers - 1) * 100 or nil }
					for giver = 2, givers do bounty.pot["9-" .. giver] = 100 end
					bounty.copper, bounty.mode, bounty.max = math.min(copper, first.ns.Records.MAX_COPPER), mode, each and 10 or 1
				end
				ui.Refresh()
				for _, name in ipairs(place.views) do
					for _, id in ipairs(place.ids) do Cells(name, id) end
				end
			end
			Price(5, 0, "1", 1)
			-- The widest pot (Classic) or price (Savages) of the list that fits
			-- in its cell, made as wide as it.
			local even
			for figures = 1, 6 do
				local money = ui.Money(tonumber(("8"):rep(figures)) * GOLD)
				local share = player.classic and 132 / Mock.TextWidth(texts.BOUNTY_GIVERS:format(money, 1), 12)
					or 80 / Mock.TextWidth(texts.LOOK_PER_KILL:format(money), 13)
				if share > 1 then even = share end
			end
			for _, stretch in ipairs({ 1, 1.1, even }) do
				Mock.STRETCH = stretch
				for figures = 0, 6 do
					local gold = tonumber(("8"):rep(figures)) or 0
					for _, silver in ipairs({ 0, 5, 88 }) do
						for _, count in ipairs({ 1, 12, 120 }) do
							Price(gold, silver, "1", count)
							Price(gold, silver, "k", count)
						end
					end
				end
			end
			Mock.STRETCH = nil
			for _, name in ipairs(place.views) do
				local view = tab[name]
				local key, desc, field = view.sortKey, view.sortDesc, view.sortField
				for _, header in ipairs(view.headers) do
					if header.column.sort then Click(header) end
					local box, label = Layout.Where(header, window), Layout.Where(header.label, window)
					local arrow = header.arrow and Shown(header.arrow) and Layout.Where(header.arrow, window) or label
					if math.min(label.left, arrow.left) < box.left or math.max(label.right, arrow.right) > box.right then
						troubles[#troubles + 1] = ("%s, the head %s out of its column"):format(name, header.label.text)
					end
				end
				view.sortKey, view.sortDesc, view.sortField = key, desc, field
			end
			for id, was in pairs(kept) do
				local bounty = client.ns.Bounty.Get(id)
				bounty.pot, bounty.copper, bounty.mode, bounty.max = was.pot, was.copper, was.mode, was.max
			end
			tab.sheetClosed = false
			ui.Refresh()
		end
		local list = {}
		for way in pairs(used) do list[#list + 1] = way end
		table.sort(list)
		return troubles, table.concat(list, ", ")
	end
	-- Every way is met where the language's words are long enough for it.
	local WAYS_MET = {
		["Savages fr"] = "board price 1, board price 2, board price 3, list pot 1, list pot 2, list price 1, list price 2, list price 3",
		["Savages en"] = "board price 1, board price 2, list pot 1, list price 1, list price 2, list price 3",
		["Classic fr"] = "board name shortened, board name whole, board price 1, board price 2, list pot 1, list pot 2, list pot 3, list price 1, list price 2",
		["Classic en"] = "board name shortened, board name whole, board price 1, board price 2, list pot 1, list pot 2, list price 1",
	}
	for _, player in ipairs(cast) do
		local troubles, ways = PriceLists(player)
		check(player.label .. ": at any price, its cells in the list of bounties and on the hunting boards are whole, the rest of the row and the heads as they were",
			#troubles == 0 and ways == WAYS_MET[player.label], ("%d wrong: %s; met %s"):format(#troubles, table.concat(troubles, " | "):sub(1, 300), ways))
	end

	-- The Me tab's boards (1.0.14): the level of an enemy under its name, whole
	-- in its column, on nothing else, both lines in the height of the row; the
	-- name alone, in the middle, when the guild knows no level. Two digits, and
	-- letters a tenth wider, as some scales of the interface make them.
	for number, player in ipairs(cast) do
		if not player.classic then
			local client, texts = player.client, player.client.ns.L
			local window = client.env.KilledBySavagesFrame
			local skulled = { guid = Guid(860 + number), name = "Vok Nightmantle", class = "WARLOCK", race = "Orc", faction = "Horde", effective = -1 }
			Mock.AddPlayer(skulled.guid, skulled)
			for _, enemy in ipairs({ HORDE[6], skulled }) do
				KillingBlow(client, enemy)
				DiedTo(client, enemy)
			end
			Click(window.tabButtons.me)
			client.ns.UI.Refresh()
			local boards, level, alone, troubles = window.tabFrames.me.boards, 0, 0, {}
			for _, stretch in ipairs({ 1, 1.1 }) do
				Mock.STRETCH = stretch
				for _, view in ipairs({ boards.victims, boards.killers }) do
					for _, held in ipairs(Rows(view)) do
						local row = held.row
						local name, sub, class = row.cells[1].text, row.cells[1].sub, row.cells[2].text
						local at = Layout.Where(name, row)
						if row.data.level then
							level = level + 1
							local below = Layout.Where(sub, row) or at
							if not Shown(sub) or sub.text ~= texts.LOOK_LEVEL:format(row.data.level) then troubles[#troubles + 1] = "no level under " .. name.text end
							troubles[#troubles + 1] = Layout.CellTrouble(sub)
							for _, entry in ipairs(Layout.Overlaps(row, { name, sub, class })) do troubles[#troubles + 1] = entry end
							local middle = -row.height / 2
							if math.max(at.top - middle, middle - below.bottom) > 16 then troubles[#troubles + 1] = "out of its row: " .. sub.text end
						else
							alone = alone + 1
							if Shown(sub) or math.abs((at.top + at.bottom) / 2 + row.height / 2) > 0.5 then troubles[#troubles + 1] = "not alone: " .. name.text end
						end
					end
				end
			end
			Mock.STRETCH = nil
			check(player.label .. ": the Me tab's boards have the level under the name, whole, clear of the rest; the name alone where none is known",
				#troubles == 0 and level >= 4 and alone >= 4, ("%d with, %d without; %s"):format(level, alone, table.concat(troubles, " | "):sub(1, 400)))
		end
	end

	for _, player in ipairs(cast) do
		local errors = player.client.db().errors
		check(player.label .. ": no error recorded", #errors == 0, errors[1] and (tostring(errors[1].where) .. ": " .. tostring(errors[1].message)))
	end
end
TextsInPanels()

Mock.finish()
