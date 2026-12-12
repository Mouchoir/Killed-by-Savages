local _, ns = ...

--------------------------------------------------------------------------------
-- Players tab: every member's characters together, ranked. The home view.
-- A player is the name it chose, with no class to show: its characters
-- are in the tooltip. The search box finds a player by its name or by the
-- name of any of its characters. For the members the guild lets see it, a
-- mark before the rank says one of its characters lacks the guild rank
-- expected, a player so marked is listed after the ranking when it has
-- nothing to show for the period (an addon just installed is seen before
-- its first kill), and a button opens the ranks to give (1.0.13): a list
-- of its own, one line per character whose rank is not the one expected,
-- whatever the period, the zone and the kills, the members without the
-- addon whose note calls them an alt included (see Ranks). The period and
-- the zone are greyed while it is open; the search still narrows it.
--
-- In the Savages look: the face of its main and its rank under the name,
-- the medals of the first three, and the card of the player chosen (mine
-- until another is clicked; then my row stays faintly lit).
--------------------------------------------------------------------------------

local Theme = ns.Theme
local Stats = ns.Stats
local Identity = ns.Identity
local ListView = ns.ListView
local Filters = ns.Filters
local Look = ns.Look
local L = ns.L

-- The names a player answers to: the one shown, and its characters'. A
-- line of the ranks to give: its character's, and its player's.
local function Names(row)
	local names = { row.name }
	if row.player then names[#names + 1] = row.player end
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
-- The ranks to give
--------------------------------------------------------------------------------

-- One line per character whose rank is not the one expected, in the order
-- an officer goes through them: by the rank to give, the first rank first,
-- then by the rank held, then by name. Its player's name, when it has the
-- addon.
local function RankRows()
	local players = {}
	for _, player in ipairs(Stats.Players("all", "all", true)) do players[player.key] = player.name end
	local rows = {}
	for _, issue in ipairs(ns.Ranks.Issues()) do
		rows[#rows + 1] = {
			guid = issue.guid, name = issue.name, class = issue.class, level = issue.level, issue = issue,
			have = issue.have, want = issue.want, haveIndex = issue.haveIndex, wantIndex = issue.wantIndex,
			reason = ns.Ranks.Reason(issue), playerKey = issue.playerKey,
			player = issue.playerKey and players[issue.playerKey] or nil,
			rankMark = true, rankDown = issue.down == true, me = issue.guid == Identity.me.guid,
		}
	end
	table.sort(rows, function(a, b)
		if a.wantIndex ~= b.wantIndex then return (a.wantIndex or 99) < (b.wantIndex or 99) end
		if a.haveIndex ~= b.haveIndex then return (a.haveIndex or 99) < (b.haveIndex or 99) end
		if a.name ~= b.name then return a.name < b.name end
		return a.guid < b.guid
	end)
	-- Their place, which keeps that order among equals when a column sorts.
	for index, row in ipairs(rows) do row.rank = index end
	return rows
end

-- A line's tooltip: what is expected and why, whose character it is.
local function RankLineTip(row, data)
	if not data.issue or not Theme.TooltipStart(row, data.name) then return end
	Theme.TooltipLine(ns.Ranks.Line(data.issue), Theme.Color("warn"))
	if data.player and data.player ~= data.name then
		Theme.TooltipLine(L.RANKS_PLAYER:format(data.player), Theme.Color("muted"))
	elseif not data.playerKey then
		Theme.TooltipLine(L.RANKS_NO_ADDON, Theme.Color("muted"))
	end
	Theme.TooltipShow()
end

-- The tab's list, or the ranks to give while their button is lit.
local function Fill(frame)
	local bar = frame.filters
	if bar.ranks then
		frame.view.panel:Hide()
		frame.ranksView.panel:Show()
		frame.rankRows = frame.rankRows or RankRows()
		local rows = frame.rankRows
		local shown = Filters.Fill(bar, frame.ranksView, rows, L.RANKS_EMPTY)
		frame.ranksView.caption:SetText(#rows == 0 and L.RANKS_TITLE_NONE or Look.Plural(#rows, L.RANKS_TITLE_ONE, L.RANKS_TITLE_MANY))
		bar:SetCount(#shown, #rows)
	else
		frame.ranksView.panel:Hide()
		frame.view.panel:Show()
		local rows = frame.rows or {}
		local shown = Filters.Fill(bar, frame.view, rows, ns.UI.EmptyText(L.EMPTY_PLAYERS, frame.period))
		bar:SetCount(#shown, #rows)
	end
end

-- A change on the bar. Opening or closing the ranks to give refreshes the
-- whole window: the period and the zone grey or come back, the card follows.
-- Otherwise the look's own fill, which dresses the lines it makes.
local function Changed(frame)
	local open = frame.filters.ranks == true
	if open ~= (frame.ranksOpen == true) then
		frame.ranksOpen = open
		ns.UI.Refresh()
	else
		frame.Fill()
	end
end

--------------------------------------------------------------------------------
-- Classic
--------------------------------------------------------------------------------

local function Build(frame)
	frame.Fill = function() Fill(frame) end
	frame.filters = Filters.New(frame, { search = true, ranks = true, searchTip = L.FILTER_SEARCH_TIP_PLAYERS }, { names = Names },
		function() Changed(frame) end)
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
	-- The ranks to give: as wide as the ranking, the chevron first.
	frame.ranksView = ListView.New(frame, {
		{ key = "slot", title = "", width = 30, mark = "rankMark", markDown = "rankDown" },
		{ key = "name", title = L.COL_CHARACTER, width = 210, icon = "class", classColor = true, sort = "text" },
		{ key = "have", title = L.COL_RANK_HELD, width = 150, sort = "text", sortBy = "haveIndex" },
		{ key = "want", title = L.COL_RANK_WANTED, width = 150, sort = "text", sortBy = "wantIndex" },
		{ key = "reason", title = L.COL_REASON, width = 194, muted = true, sort = "text" },
	}, { emptyText = L.RANKS_EMPTY, tooltip = RankLineTip, caption = L.RANKS_TITLE_NONE })
	frame.ranksView.panel:SetPoint("TOPLEFT", 0, -(Filters.HEIGHT + 6))
	frame.ranksView.panel:SetPoint("BOTTOMRIGHT", 0, 0)
	frame.ranksView.panel:Hide()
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
	for _, row in ipairs(rows) do
		row.rankIssues = ns.Ranks.PlayerIssues(row.key)
		row.rankMark = row.rankIssues ~= nil
		-- The chevron points down only when every rank to give is a lower
		-- one; with a rank more among them, up. The tooltip lists each.
		row.rankDown = row.rankMark
		for _, issue in ipairs(row.rankIssues or {}) do
			if not issue.down then row.rankDown = false end
		end
	end
	-- The button says how many lines the ranks to give hold.
	frame.filters:SetRanksCount(#ns.Ranks.Issues())
	-- Made again when shown.
	frame.rankRows = nil
	frame.ranksOpen = frame.filters.ranks == true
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

-- What a line of the ranks to give writes under the character's name: its
-- player, or the note that put a member without the addon there; and its
-- face, when its profile tells.
local function DressRank(row)
	local info = row.playerKey and Stats.AuthorInfo(row.guid) or {}
	row.faceRace, row.faceSex = info.race, info.sex
	if row.player and row.player ~= row.name then
		row.subText = row.player
	elseif not row.playerKey then
		row.subText = row.issue.note or ""
	else
		row.subText = ""
	end
end

local function BuildSavages(frame)
	frame.savages = true
	frame.Fill = function()
		if frame.filters.ranks and not frame.rankRows then
			frame.rankRows = RankRows()
			for _, row in ipairs(frame.rankRows) do DressRank(row) end
		end
		Fill(frame)
	end
	frame.filters = Filters.New(frame, { search = true, ranks = true, searchTip = L.FILTER_SEARCH_TIP_PLAYERS,
		placeholder = L.LOOK_SEARCH_PLAYERS, searchWidth = 290 }, { names = Names }, function() Changed(frame) end)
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
	-- The ranks to give: as wide as the ranking, the chevron first; a line
	-- clicked opens its player's card, for a character with the addon.
	frame.ranksView = ListView.New(frame, {
		{ key = "slot", title = "", width = 40, kind = "rank", mark = "rankMark", markDown = "rankDown" },
		{ key = "name", title = L.COL_CHARACTER, width = 252, kind = "who", sort = "text", crest = true,
			face = function(data) return data.faceRace, data.faceSex, data.class end,
			name = function(data)
				if type(data.class) ~= "string" then return data.name end
				local r, g, b = Theme.ClassColor(data.class)
				return data.name, r, g, b
			end,
			sub = function(data) return data.subText end },
		{ key = "have", title = L.COL_RANK_HELD, width = 120, sort = "text", sortBy = "haveIndex" },
		{ key = "want", title = L.COL_RANK_WANTED, width = 120, sort = "text", sortBy = "wantIndex" },
		{ key = "reason", title = L.COL_REASON, width = 134, tone = "ter", sort = "text" },
	}, {
		savages = true, emptyText = L.RANKS_EMPTY, tooltip = RankLineTip, caption = L.RANKS_TITLE_NONE,
		selected = function(data) return data.playerKey ~= nil and data.playerKey == frame.selected end,
		mine = function(data) return data.me == true end,
		onClick = function(data)
			if not data.playerKey then return end
			frame.selected, frame.sheetClosed = data.playerKey, false
			ns.UI.Refresh()
		end,
	})
	frame.ranksView.panel:SetPoint("TOPLEFT", 0, -30)
	frame.ranksView.panel:SetPoint("BOTTOMRIGHT", 0, 0)
	frame.ranksView.panel:Hide()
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
	-- The ranks to give ignore the period and the zone.
	Timeless = function(frame) return frame.filters ~= nil and frame.filters.ranks == true end,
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
