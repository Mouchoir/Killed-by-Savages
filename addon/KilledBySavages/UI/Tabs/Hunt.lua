local _, ns = ...

--------------------------------------------------------------------------------
-- Hunt tab: the enemies the guild kills the most, and those who kill us.
-- One bar above both boards finds an enemy by its name and keeps the
-- classes chosen, among every enemy of the period: the boards hold them all,
-- so that one far down the list is found too. No bounds of level there: the
-- guild knows none for most of its killers. Where it knows one, both boards
-- have it: the highest it ever noted (Stats.EnemyLevels).
--
-- In the Savages look one board at a time, chosen on the left of the bar
-- (the most killed, our killers), the face, race, class and level of each
-- enemy, and the card of the one chosen: its numbers against the guild, its
-- hunters, its victims, its bounty or a button to put one.
--------------------------------------------------------------------------------

local Theme = ns.Theme
local Stats = ns.Stats
local ListView = ns.ListView
local Filters = ns.Filters
local Look = ns.Look
local L = ns.L

-- A board's rows are made again only when Stats hands another list (it
-- keeps one until anything it reads changes); the price on each head is
-- set again at every refresh, from the bounties as they stand.
local boards = setmetatable({}, { __mode = "k" })   -- the frames that keep rows

local function Rows(frame, field, list, make)
	boards[frame] = true
	frame.rowsMade = frame.rowsMade or {}
	local made = frame.rowsMade[field]
	if made and made.source == list then return made.rows end
	local rows = make(list)
	frame.rowsMade[field] = { source = list, rows = rows }
	return rows
end

local function VictimRows(list)
	local rows = {}
	for _, victim in ipairs(list) do
		rows[#rows + 1] = {
			rank = #rows + 1, name = victim.name or victim.tail, race = victim.race, class = ns.UI.ClassName(victim.class), classFile = victim.class,
			count = victim.count, kb = victim.kb, by = victim.byCount, tail = victim.tail, level = victim.level,
		}
	end
	return rows
end

local function KillerRows(list)
	local rows = {}
	for _, killer in ipairs(list) do
		rows[#rows + 1] = {
			rank = #rows + 1, name = killer.name or killer.key, race = killer.race,
			class = killer.kind == "e" and L.TOOLTIP_PET or ns.UI.ClassName(killer.class),
			classFile = killer.kind ~= "e" and killer.class or nil, level = killer.level,
			count = killer.count, victims = killer.victimCount, tail = killer.kind ~= "e" and killer.tail or nil,
		}
	end
	return rows
end

-- Both boards through the bar, when the tab has one.
local function ShowBoards(frame)
	local victims, killers = frame.victimRows or {}, frame.killerRows or {}
	local bar = frame.filters
	local noVictims = ns.UI.EmptyText(L.EMPTY_HUNT, frame.period)
	local noKillers = ns.UI.EmptyText(L.EMPTY_KILLERS, frame.period)
	if not bar then
		frame.victims:SetEmptyText(noVictims)
		frame.killers:SetEmptyText(noKillers)
		frame.victims:SetData(victims)
		frame.killers:SetData(killers)
		return
	end
	local all = {}
	for _, row in ipairs(victims) do all[#all + 1] = row end
	for _, row in ipairs(killers) do all[#all + 1] = row end
	bar:SetClasses(all)
	local shownVictims = Filters.Fill(bar, frame.victims, victims, noVictims)
	local shownKillers = Filters.Fill(bar, frame.killers, killers, noKillers)
	bar:SetCount(#shownVictims + #shownKillers, #all)
end

local function PriceSaid(data)
	return ns.UI.PriceSaid(data.bountyCopper)
end

-- filterFn narrows the boards to a player or a character (the Me tab);
-- searchable puts the bar above them (the Hunt tab).
local function BuildBoards(frame, filterFn, searchable)
	local top = 0
	if searchable then
		frame.filters = Filters.New(frame, { search = true, classes = true, searchTip = L.FILTER_SEARCH_TIP_ENEMIES },
			{ class = function(row) return row.classFile end }, function() ShowBoards(frame) end)
		frame.filters.frame:SetPoint("TOPLEFT", 0, 0)
		frame.filters.frame:SetPoint("TOPRIGHT", 0, 0)
		top = Filters.HEIGHT + 6
	end
	local half = (frame:GetWidth() > 0 and frame:GetWidth() or 788) / 2
	local leftTitle = Theme.Divider(frame, L.HUNT_MOST_KILLED, half - 12)
	leftTitle:SetPoint("TOPLEFT", 0, -2 - top)
	-- Each board is half the tab wide: 352 px of columns fit beside its
	-- scrollbar in the 820 px window.
	-- Since the bounties, the class is the name's colour and its column
	-- shows the price on the enemy's head; a click puts one, or shows it.
	local function Hunted(data)
		if data.bountyId then
			ns.UI.SelectBounty(data.bountyId)
		elseif data.tail and ns.UI.OpenBountyForm then
			ns.UI.OpenBountyForm({ tail = data.tail, name = data.name, class = data.classFile, race = data.race, level = data.level })
		end
	end
	frame.victims = ListView.New(frame, {
		{ key = "name", title = L.COL_ENEMY, width = 158, icon = "race", sort = "text", classColor = "classFile" },
		{ key = "bountyText", title = L.COL_BOUNTY, width = 62, align = "RIGHT", sort = "number", sortBy = "bountyCopper", shorter = PriceSaid, grows = true },
		{ key = "count", title = L.COL_KILLS, width = 46, align = "RIGHT", sort = "number", format = Theme.Number, tip = L.COL_HUNT_KILLS_TIP },
		{ key = "kb", title = L.COL_KB_SHORT, width = 42, align = "RIGHT", sort = "number", format = Theme.Number },
		{ key = "by", title = L.COL_BY, width = 44, align = "RIGHT", sort = "number", format = Theme.Number, tip = L.COL_BY_TIP },
	}, { emptyText = L.EMPTY_HUNT, sortKey = "count", onClick = Hunted })
	frame.victims.panel:SetPoint("TOPLEFT", 0, -24 - top)
	frame.victims.panel:SetPoint("BOTTOMRIGHT", frame, "BOTTOM", -6, 0)
	local rightTitle = Theme.Divider(frame, L.HUNT_KILLERS, half - 12)
	rightTitle:SetPoint("TOPRIGHT", 0, -2 - top)
	frame.killers = ListView.New(frame, {
		{ key = "name", title = L.COL_ENEMY, width = 170, icon = "race", sort = "text", classColor = "classFile" },
		{ key = "bountyText", title = L.COL_BOUNTY, width = 62, align = "RIGHT", sort = "number", sortBy = "bountyCopper", shorter = PriceSaid, grows = true },
		{ key = "count", title = L.COL_DEATHS, width = 56, align = "RIGHT", sort = "number", format = Theme.Number, tip = L.COL_HUNT_DEATHS_TIP },
		{ key = "victims", title = L.COL_VICTIMS, width = 56, align = "RIGHT", sort = "number", format = Theme.Number, tip = L.COL_VICTIMS_TIP },
	}, { emptyText = L.EMPTY_KILLERS, sortKey = "count", onClick = Hunted })
	frame.killers.panel:SetPoint("TOPLEFT", frame, "TOP", 6, -24 - top)
	frame.killers.panel:SetPoint("BOTTOMRIGHT", 0, 0)
	frame.filterFn = filterFn
end

-- The price on each enemy's head, when one is open; the honor in one word,
-- the column has no room for more.
local function Priced(rows)
	for _, row in ipairs(rows) do
		local bounty = row.tail and ns.Bounty.ForTarget(row.tail)
		row.bountyCopper = bounty and ns.Bounty.Pot(bounty) or -1
		row.bountyText = bounty and (row.bountyCopper > 0 and ns.UI.Money(row.bountyCopper) or L.LOOK_HONOR) or ""
		row.bountyId = bounty and bounty.id or nil
	end
	return rows
end

local function RefreshBoards(frame, period, bucket)
	local filter = frame.filterFn and frame.filterFn() or nil
	frame.victimRows = Priced(Rows(frame, "victims", Stats.Victims(period, bucket, filter), VictimRows))
	frame.killerRows = Priced(Rows(frame, "killers", Stats.Killers(period, bucket, filter), KillerRows))
	frame.period = period
	ShowBoards(frame)
end

--------------------------------------------------------------------------------
-- Savages
--------------------------------------------------------------------------------

-- The rows of the Savages boards: the same, with the face, the sex, the
-- line under the name and the price as the list writes it.
local function SavagesVictimRows(list)
	local victims = {}
	for _, victim in ipairs(list) do
		victims[#victims + 1] = {
			rank = #victims + 1, name = victim.name or victim.tail, race = victim.race, sex = victim.sex, class = ns.UI.ClassName(victim.class),
			classFile = victim.class, count = victim.count, kb = victim.kb, by = victim.byCount, tail = victim.tail, key = victim.tail,
			level = victim.level, subText = Look.EnemyLine(victim.race, victim.class, victim.level, victim.sex),
		}
	end
	return victims
end

local function SavagesKillerRows(list)
	local killers = {}
	for _, killer in ipairs(list) do
		local pet = killer.kind == "e"
		killers[#killers + 1] = {
			rank = #killers + 1, name = killer.name or killer.key, race = killer.race, sex = killer.sex,
			class = pet and L.TOOLTIP_PET or ns.UI.ClassName(killer.class), classFile = not pet and killer.class or nil,
			count = killer.count, victims = killer.victimCount, tail = not pet and killer.tail or nil, key = killer.key,
			level = killer.level, subText = pet and L.TOOLTIP_PET or Look.EnemyLine(killer.race, killer.class, killer.level, killer.sex),
		}
	end
	return killers
end

local function SavagesRows(frame, period, bucket, filter)
	local victims = Rows(frame, "victims", Stats.Victims(period, bucket, filter), SavagesVictimRows)
	local killers = Rows(frame, "killers", Stats.Killers(period, bucket, filter), SavagesKillerRows)
	for _, rows in ipairs({ victims, killers }) do
		for _, row in ipairs(rows) do
			local bounty = row.tail and ns.Bounty.ForTarget(row.tail)
			row.bountyCopper = bounty and ns.Bounty.Pot(bounty) or -1
			row.bountyId = bounty and bounty.id or nil
			row.bountyText = ""
			if bounty then
				row.bountyText, row.perKill = ns.UI.Money(row.bountyCopper), bounty.mode == "k"
				if row.perKill then row.bountyText = L.LOOK_PER_KILL:format(row.bountyText) end
			end
		end
	end
	return victims, killers
end

local function Gold()
	local r, g, b = Look.Rgb("gold")
	return r, g, b, 11
end

local function PriceShorter(data)
	return ns.UI.PriceLines(data.bountyCopper, data.perKill)
end

local function EnemyColumn(width)
	return { key = "name", title = L.COL_ENEMY, width = width, kind = "who", sort = "text",
		face = function(data) return data.race, data.sex, data.classFile end, sub = function(data) return data.subText end }
end

-- Both boards in the same place, one shown: the bar applies to both.
local function ShowBoardsSavages(frame)
	ShowBoards(frame)
	local list = frame.list or "victims"
	if list == "killers" then
		frame.victims.panel:Hide()
		frame.killers.panel:Show()
	else
		frame.killers.panel:Hide()
		frame.victims.panel:Show()
	end
	if frame.views then frame.views:Select(list) end
end

local function BuildSavages(frame)
	frame.savages = true
	frame.list = "victims"
	frame.views = Look.Seg(frame, {
		{ value = "victims", text = L.HUNT_MOST_KILLED }, { value = "killers", text = L.HUNT_KILLERS },
	}, function(value)
		frame.list = value
		frame.sheetClosed = false
		ns.UI.Refresh()
	end)
	frame.views.frame:SetPoint("TOPLEFT", 8, -2)
	frame.filters = Filters.New(frame, { search = true, classes = true, searchTip = L.FILTER_SEARCH_TIP_ENEMIES,
		placeholder = L.LOOK_SEARCH_ENEMIES, searchWidth = 170 }, { class = function(row) return row.classFile end },
		function() ShowBoardsSavages(frame) end)
	frame.filters.frame:SetPoint("TOPLEFT", frame.views.frame, "TOPRIGHT", 10, 2)
	frame.filters.frame:SetPoint("TOPRIGHT", 0, 0)
	local function Chosen(list)
		return function(data) return frame.selected and frame.selected.list == list and frame.selected.key == data.key end
	end
	local function Choose(list)
		return function(data)
			frame.selected, frame.sheetClosed = { list = list, key = data.key }, false
			ns.UI.Refresh()
		end
	end
	frame.victims = ListView.New(frame, {
		{ key = "rank", title = L.COL_RANK, width = 40, kind = "rank" },
		EnemyColumn(250),
		{ key = "bountyText", title = L.COL_BOUNTY, width = 96, kind = "text", sort = "number", sortBy = "bountyCopper", tone = Gold, shorter = PriceShorter },
		{ key = "count", title = L.COL_KILLS, width = 80, align = "RIGHT", kind = "num", sort = "number", format = Theme.Number, tip = L.COL_HUNT_KILLS_TIP },
		{ key = "kb", title = L.COL_KB, width = 100, align = "RIGHT", kind = "num", sort = "number", format = Theme.Number },
		{ key = "by", title = L.COL_BY, width = 80, align = "RIGHT", kind = "num", sort = "number", format = Theme.Number, tip = L.COL_BY_TIP },
	}, { savages = true, emptyText = L.EMPTY_HUNT, sortKey = "count", selected = Chosen("victims"), onClick = Choose("victims") })
	frame.killers = ListView.New(frame, {
		{ key = "rank", title = L.COL_RANK, width = 40, kind = "rank" },
		EnemyColumn(250),
		{ key = "bountyText", title = L.COL_BOUNTY, width = 96, kind = "text", sort = "number", sortBy = "bountyCopper", tone = Gold, shorter = PriceShorter },
		{ key = "count", title = L.COL_DEATHS, width = 110, align = "RIGHT", kind = "num", sort = "number", format = Theme.Number, tip = L.COL_HUNT_DEATHS_TIP },
		{ key = "victims", title = L.COL_VICTIMS, width = 110, align = "RIGHT", kind = "num", sort = "number", format = Theme.Number, tip = L.COL_VICTIMS_TIP },
	}, { savages = true, emptyText = L.EMPTY_KILLERS, sortKey = "count", selected = Chosen("killers"), onClick = Choose("killers") })
	for _, view in ipairs({ frame.victims, frame.killers }) do
		view.panel:SetPoint("TOPLEFT", 0, -30)
		view.panel:SetPoint("BOTTOMRIGHT", 0, 0)
	end
	frame.killers.panel:Hide()
end

local function RefreshSavages(frame, period, bucket)
	local filter = frame.filterFn and frame.filterFn() or nil
	frame.victimRows, frame.killerRows = SavagesRows(frame, period, bucket, filter)
	frame.period = period
	local list = frame.list or "victims"
	local rows = list == "killers" and frame.killerRows or frame.victimRows
	-- The first of the board shown is chosen until another is clicked.
	if not frame.selected or frame.selected.list ~= list then
		frame.selected = rows[1] and { list = list, key = rows[1].key } or nil
	end
	ShowBoardsSavages(frame)
end

local function Sheet(frame, sheet, period, bucket)
	local chosen = frame.savages and frame.selected
	if not chosen then return false end
	local rows = chosen.list == "killers" and frame.killerRows or frame.victimRows
	for _, row in ipairs(rows or {}) do
		if row.key == chosen.key then
			Look.ShowEnemy(sheet, { tail = row.tail, name = row.name, race = row.race, sex = row.sex, class = row.classFile, level = row.level },
				period, bucket)
			return true
		end
	end
	return false
end

-- An enemy of the Me tab's boards, on the Hunt tab with its card.
function ns.UI.ShowHuntEnemy(list, key)
	ns.UI.SelectTab("hunt")
	local hunt = ns.UI.Frame() and ns.UI.Frame().tabFrames.hunt
	if not (hunt and hunt.savages) then return end
	hunt.list = list
	hunt.selected = { list = list, key = key }
	hunt.sheetClosed = false
	if hunt.filters and hunt.filters:Active() then hunt.filters:Reset() end
	ns.UI.Refresh()
end

-- The Me tab's two boards, side by side, each its own title inside it: the
-- enemies I kill most, those who kill me, the level the guild knows of each
-- under its name (the class column has no room beside the class). A click
-- shows the enemy's card on the Hunt tab.
local function BuildBoardsSavages(frame, filterFn)
	frame.savages = true
	frame.filterFn = filterFn
	local function ClassColumn()
		return { key = "class", title = L.COL_CLASS, width = 68, kind = "text", sort = "text",
			tone = function(data)
				if not data.classFile then return Look.Rgb("muted") end
				local r, g, b = Theme.ClassColor(data.classFile)
				return r, g, b, 11
			end }
	end
	local function Name(width)
		return { key = "name", title = L.COL_ENEMY, width = width, kind = "who", sort = "text", faceSize = 18,
			face = function(data) return data.race, data.sex, data.classFile end,
			sub = function(data) return data.level and L.LOOK_LEVEL:format(data.level) end }
	end
	frame.victims = ListView.New(frame, {
		Name(162), ClassColumn(),
		{ key = "count", title = L.COL_KILLS, width = 42, align = "RIGHT", kind = "num", sort = "number", format = Theme.Number },
		{ key = "kb", title = L.COL_KB_SHORT, width = 44, align = "RIGHT", kind = "num", sort = "number", format = Theme.Number },
	}, { savages = true, caption = L.HUNT_MOST_KILLED, emptyText = L.EMPTY_HUNT, sortKey = "count",
		onClick = function(data) ns.UI.ShowHuntEnemy("victims", data.key) end })
	frame.victims.panel:SetPoint("TOPLEFT", 0, 0)
	frame.victims.panel:SetPoint("BOTTOMRIGHT", frame, "BOTTOM", -6, 0)
	frame.killers = ListView.New(frame, {
		Name(176), ClassColumn(),
		{ key = "count", title = L.COL_DEATHS, width = 70, align = "RIGHT", kind = "num", sort = "number", format = Theme.Number },
	}, { savages = true, caption = L.LOOK_MY_KILLERS, emptyText = L.EMPTY_KILLERS, sortKey = "count",
		onClick = function(data) ns.UI.ShowHuntEnemy("killers", data.key) end })
	frame.killers.panel:SetPoint("TOPLEFT", frame, "TOP", 6, 0)
	frame.killers.panel:SetPoint("BOTTOMRIGHT", 0, 0)
end

local function RefreshBoardsSavages(frame, period, bucket)
	local filter = frame.filterFn and frame.filterFn() or nil
	frame.victimRows, frame.killerRows = SavagesRows(frame, period, bucket, filter)
	frame.period = period
	ShowBoards(frame)
end

-- The boards for the Me tab, in the look of the board.
function ns.UI.BuildBoards(frame, filterFn, searchable)
	if Look.Active() then return BuildBoardsSavages(frame, filterFn) end
	return BuildBoards(frame, filterFn, searchable)
end

function ns.UI.RefreshBoards(frame, period, bucket)
	if frame.savages then return RefreshBoardsSavages(frame, period, bucket) end
	return RefreshBoards(frame, period, bucket)
end

-- The board closed: the rows kept for it go, with Stats' lists.
ns.Hook("BoardHidden", function()
	for frame in pairs(boards) do frame.rowsMade = nil end
end)

ns.UI.RegisterTab({
	key = "hunt",
	title = L.TAB_HUNT,
	Build = function(frame)
		if Look.Active() then return BuildSavages(frame) end
		return BuildBoards(frame, nil, true)
	end,
	Refresh = function(frame, period, bucket)
		if frame.savages then return RefreshSavages(frame, period, bucket) end
		return RefreshBoards(frame, period, bucket)
	end,
	Sheet = Sheet,
})
