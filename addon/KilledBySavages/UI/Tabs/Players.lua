local _, ns = ...

--------------------------------------------------------------------------------
-- Players tab: every member's characters together, ranked. The home view.
-- A player is the name it chose, with no class to show: its characters
-- are in the tooltip. The search box finds a player by its name or by the
-- name of any of its characters. For the members the guild lets see it, a
-- mark before the rank says one of its characters lacks the guild rank
-- expected, a player so marked is listed after the ranking when it has
-- nothing to show for the period (an addon just installed is seen before
-- its first kill), and a button keeps only those players: the ranks to give.
--
-- In the Savages look: the face of its main and its rank under the name,
-- the medals of the first three, and the card of the player chosen (mine
-- until another is clicked; then my row stays faintly lit).
--------------------------------------------------------------------------------

local Theme = ns.Theme
local Stats = ns.Stats
local ListView = ns.ListView
local Filters = ns.Filters
local Look = ns.Look
local L = ns.L

-- The names a player answers to: the one shown, and its characters'.
local function Names(row)
	local names = { row.name }
	for _, character in ipairs(row.characters or {}) do
		names[#names + 1] = character.name
	end
	return names
end

local function Tooltip(row, data)
	if not Theme.TooltipStart(row, data.name) then return end
	Theme.TooltipLine(L.TOOLTIP_CHARACTERS, Theme.Color("head"))
	for _, character in ipairs(data.characters or {}) do
		local r, g, b = Theme.ClassColor(character.class)
		Theme.TooltipDouble(character.name, L.TOOLTIP_KILLS_FORMAT:format(character.kills), r, g, b)
	end
	if data.before and data.before > 0 then
		Theme.TooltipLine(L.TOOLTIP_BEFORE_ADDON:format(data.before), Theme.Color("muted"))
	end
	if data.rankIssues then
		Theme.TooltipLine(L.RANKS_TOOLTIP, Theme.Color("head"))
		for _, issue in ipairs(data.rankIssues) do
			Theme.TooltipLine(ns.Ranks.Line(issue), Theme.Color("warn"))
		end
	end
	Theme.TooltipShow()
end

--------------------------------------------------------------------------------
-- Classic
--------------------------------------------------------------------------------

local function Build(frame)
	frame.Fill = function()
		local rows = frame.rows or {}
		local shown = Filters.Fill(frame.filters, frame.view, rows, ns.UI.EmptyText(L.EMPTY_PLAYERS, frame.period))
		frame.filters:SetCount(#shown, #rows)
	end
	frame.filters = Filters.New(frame, { search = true, ranks = true, searchTip = L.FILTER_SEARCH_TIP_PLAYERS }, { names = Names },
		function() frame.Fill() end)
	frame.filters.frame:SetPoint("TOPLEFT", 0, 0)
	frame.filters.frame:SetPoint("TOPRIGHT", 0, 0)
	frame.view = ListView.New(frame, {
		{ key = "rank", title = L.COL_RANK, width = 44, align = "RIGHT", muted = true, mark = "rankMark", markDown = "rankDown" },
		{ key = "name", title = L.COL_PLAYER, width = 250, sort = "text" },
		{ key = "kills", title = L.COL_KILLS, width = 90, align = "RIGHT", sort = "number", format = Theme.Number },
		{ key = "kb", title = L.COL_KB, width = 110, align = "RIGHT", sort = "number", format = Theme.Number },
		{ key = "assists", title = L.COL_ASSISTS, width = 90, align = "RIGHT", sort = "number", format = Theme.Number },
		{ key = "deaths", title = L.COL_DEATHS, width = 80, align = "RIGHT", sort = "number", format = Theme.Number },
		{ key = "kd", title = L.COL_KD, width = 70, align = "RIGHT", sort = "number", format = Theme.Ratio },
	}, { emptyText = L.EMPTY_PLAYERS, tooltip = Tooltip })
	frame.view.panel:SetPoint("TOPLEFT", 0, -(Filters.HEIGHT + 6))
	frame.view.panel:SetPoint("BOTTOMRIGHT", 0, 0)
end

-- The players of the period, with what the guild lets see of their ranks.
local function Rows(frame, period, bucket)
	-- The button and the marks come and go with the right to see them,
	-- read from the rank held now.
	frame.filters:SetRanksShown(ns.Ranks.CanSee())
	local rows = Stats.Players(period, bucket)
	-- A player that falls short is on the list with or without a kill in
	-- the period, for who may see it. Nobody falls short for anyone else.
	if #ns.Ranks.Issues() > 0 then
		rows = Stats.WithIdle(rows, Stats.Players(period, bucket, true), "key",
			function(row) return ns.Ranks.PlayerIssues(row.key) ~= nil end)
	end
	local marked = 0
	for _, row in ipairs(rows) do
		row.rankIssues = ns.Ranks.PlayerIssues(row.key)
		row.rankMark = row.rankIssues ~= nil
		-- The chevron points down only when every rank to give is a lower
		-- one; with a rank more among them, up. The tooltip lists each.
		row.rankDown = row.rankMark
		for _, issue in ipairs(row.rankIssues or {}) do
			if not issue.down then row.rankDown = false end
		end
		if row.rankMark then marked = marked + 1 end
	end
	-- The button says how many players it would keep.
	frame.filters:SetRanksCount(marked)
	return rows
end

local function Refresh(frame, period, bucket)
	frame.rows, frame.period = Rows(frame, period, bucket), period
	frame.Fill()
end

--------------------------------------------------------------------------------
-- Savages
--------------------------------------------------------------------------------

-- What the list writes under a player's name: its main's rank, how many
-- characters; and the face of its main.
local function Dress(row)
	local main = row.mainGuid and Stats.AuthorInfo(row.mainGuid) or {}
	row.faceRace, row.faceSex = main.race, main.sex
	local characters = Look.Plural(#(row.characters or {}), L.LOOK_CHARACTERS_ONE, L.LOOK_CHARACTERS_MANY)
	row.subText = type(main.rankName) == "string" and main.rankName ~= "" and (main.rankName .. ", " .. characters) or characters
end

-- A player's own row, whatever the period: mine opens the card.
local function MyKey()
	for _, row in ipairs(Stats.Players("all", "all", true)) do
		if row.me then return row.key end
	end
	return nil
end

-- Only a marked row has something to say on hover: what its ranks lack.
local function RankTip(row, data)
	if not data.rankIssues or not Theme.TooltipStart(row, data.name) then return end
	Theme.TooltipLine(L.RANKS_TOOLTIP, Theme.Color("head"))
	for _, issue in ipairs(data.rankIssues) do
		Theme.TooltipLine(ns.Ranks.Line(issue), Theme.Color("warn"))
	end
	Theme.TooltipShow()
end

local function BuildSavages(frame)
	frame.savages = true
	frame.Fill = function()
		local rows = frame.rows or {}
		local shown = Filters.Fill(frame.filters, frame.view, rows, ns.UI.EmptyText(L.EMPTY_PLAYERS, frame.period))
		frame.filters:SetCount(#shown, #rows)
	end
	frame.filters = Filters.New(frame, { search = true, ranks = true, searchTip = L.FILTER_SEARCH_TIP_PLAYERS,
		placeholder = L.LOOK_SEARCH_PLAYERS, searchWidth = 290 }, { names = Names }, function() frame.Fill() end)
	frame.filters.frame:SetPoint("TOPLEFT", 8, 0)
	frame.filters.frame:SetPoint("TOPRIGHT", 0, 0)
	frame.view = ListView.New(frame, {
		{ key = "rank", title = L.COL_RANK, width = 40, kind = "rank", mark = "rankMark", markDown = "rankDown" },
		{ key = "name", title = L.COL_PLAYER, width = 252, kind = "who", sort = "text", crest = true,
			face = function(data) return data.faceRace, data.faceSex, data.class end,
			sub = function(data) return data.subText end },
		{ key = "kills", title = L.COL_KILLS, width = 76, align = "RIGHT", kind = "num", sort = "number", format = Theme.Number },
		{ key = "kb", title = L.COL_KB, width = 92, align = "RIGHT", kind = "num", sort = "number", format = Theme.Number },
		{ key = "assists", title = L.COL_ASSISTS, width = 76, align = "RIGHT", kind = "num", sort = "number", format = Theme.Number },
		{ key = "deaths", title = L.COL_DEATHS, width = 70, align = "RIGHT", kind = "num", sort = "number", format = Theme.Number },
		{ key = "kd", title = L.COL_KD, width = 60, align = "RIGHT", kind = "num", sort = "number", format = Theme.Ratio },
	}, {
		savages = true, sortKey = "kills", emptyText = L.EMPTY_PLAYERS, tooltip = RankTip,
		selected = function(data) return data.key == frame.selected end,
		mine = function(data) return data.me == true end,
		onClick = function(data)
			frame.selected, frame.sheetClosed = data.key, false
			ns.UI.Refresh()
		end,
	})
	frame.view.panel:SetPoint("TOPLEFT", 0, -30)
	frame.view.panel:SetPoint("BOTTOMRIGHT", 0, 0)
end

local function RefreshSavages(frame, period, bucket)
	local rows = Rows(frame, period, bucket)
	for _, row in ipairs(rows) do Dress(row) end
	frame.selected = frame.selected or MyKey() or (rows[1] and rows[1].key)
	frame.rows, frame.period, frame.bucket = rows, period, bucket
	frame.Fill()
end

-- The card of the player chosen, from the period's list or the list of all.
local function Sheet(frame, sheet, period, bucket)
	if not frame.savages or not frame.selected then return false end
	local row
	for _, candidate in ipairs(frame.rows or {}) do
		if candidate.key == frame.selected then row = candidate end
	end
	if not row then
		for _, candidate in ipairs(Stats.Players(period, bucket, true)) do
			if candidate.key == frame.selected then row = candidate end
		end
	end
	if not row then return false end
	Look.ShowPlayer(sheet, row, period, bucket)
	return true
end

ns.UI.RegisterTab({
	key = "players",
	title = L.TAB_PLAYERS,
	Build = function(frame)
		if Look.Active() then return BuildSavages(frame) end
		return Build(frame)
	end,
	Refresh = function(frame, period, bucket)
		if frame.savages then return RefreshSavages(frame, period, bucket) end
		return Refresh(frame, period, bucket)
	end,
	Sheet = Sheet,
})
