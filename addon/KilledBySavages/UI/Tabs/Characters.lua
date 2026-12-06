local _, ns = ...

--------------------------------------------------------------------------------
-- Characters tab: one line per character, ranked. The bar above the list
-- finds a character by its name or its player's, and keeps the classes,
-- the levels and the roles chosen. For the members the guild lets see it,
-- a mark before the rank says a character lacks the guild rank expected,
-- and a character so marked is listed after the ranking when it has
-- nothing to show for the period: an addon just installed is seen before
-- its first kill.
--
-- In the Savages look: the face and crest, the name in its class colour,
-- the role, level and player under it, and the card of the character
-- chosen (mine until another is clicked; then my row stays faintly lit).
--------------------------------------------------------------------------------

local Theme = ns.Theme
local Stats = ns.Stats
local ListView = ns.ListView
local Filters = ns.Filters
local Identity = ns.Identity
local Look = ns.Look
local L = ns.L

-- A character answers to its name and to the name of its player.
local function Names(row)
	return { row.name, row.player }
end

local function EventLabel(record)
	if record.how == "kb" or record.how == "pet" then return L.EVENT_KB end
	if record.how == "bg" then return L.EVENT_BG end
	return L.EVENT_ASSIST
end
ns.UI.EventLabel = EventLabel

local function Tooltip(row, data)
	if not Theme.TooltipStart(row, data.name) then return end
	if data.rankIssue then
		Theme.TooltipLine(ns.Ranks.Line(data.rankIssue), Theme.Color("warn"))
	end
	if data.provisional and data.provisional > 0 then
		Theme.TooltipLine(L.TOOLTIP_UNCONFIRMED:format(data.provisional), Theme.Color("disabled"))
	end
	if data.before and data.before > 0 then
		Theme.TooltipLine(L.TOOLTIP_BEFORE_ADDON:format(data.before), Theme.Color("muted"))
	end
	Theme.TooltipLine(L.TOOLTIP_LAST_KILLS, Theme.Color("head"))
	for _, kill in ipairs(Stats.LastKills(data.guid, 5)) do
		local record = kill.record
		local victim = record.vname or L.EVENT_UNKNOWN_VICTIM
		local where = record.sub or Theme.ZoneName(record.mapID)
		Theme.TooltipDouble(("%s  %s"):format(EventLabel(record), victim), (where and (where .. "  ") or "") .. Theme.Time(record.t))
	end
	Theme.TooltipShow()
end
ns.UI.CharacterTooltip = Tooltip

--------------------------------------------------------------------------------
-- Classic
--------------------------------------------------------------------------------

local function Build(frame)
	frame.Fill = function()
		local rows = frame.rows or {}
		frame.filters:SetClasses(rows)
		local shown = Filters.Fill(frame.filters, frame.view, rows, ns.UI.EmptyText(L.EMPTY_PLAYERS, frame.period))
		frame.filters:SetCount(#shown, #rows)
	end
	frame.filters = Filters.New(frame, { search = true, classes = true, levels = true, roles = true,
		searchTip = L.FILTER_SEARCH_TIP_CHARACTERS }, { names = Names }, function() frame.Fill() end)
	frame.filters.frame:SetPoint("TOPLEFT", 0, 0)
	frame.filters.frame:SetPoint("TOPRIGHT", 0, 0)
	-- 724 px of columns, as before the role had one: the name gave it room.
	frame.view = ListView.New(frame, {
		{ key = "rank", title = L.COL_RANK, width = 44, align = "RIGHT", muted = true, mark = "rankMark", markDown = "rankDown" },
		{ key = "name", title = L.COL_CHARACTER, width = 186, icon = "class", classColor = true, sort = "text" },
		{ key = "level", title = L.COL_LEVEL, width = 46, align = "RIGHT", muted = true, sort = "number" },
		{ key = "roleText", title = L.COL_ROLE, width = 58, muted = true, sort = "text", tip = L.COL_ROLE_TIP },
		{ key = "kills", title = L.COL_KILLS, width = 76, align = "RIGHT", sort = "number", format = Theme.Number },
		{ key = "kb", title = L.COL_KB, width = 96, align = "RIGHT", sort = "number", format = Theme.Number },
		{ key = "assists", title = L.COL_ASSISTS, width = 76, align = "RIGHT", sort = "number", format = Theme.Number },
		{ key = "deaths", title = L.COL_DEATHS, width = 76, align = "RIGHT", sort = "number", format = Theme.Number },
		{ key = "kd", title = L.COL_KD, width = 66, align = "RIGHT", sort = "number", format = Theme.Ratio },
	}, { emptyText = L.EMPTY_PLAYERS, tooltip = Tooltip })
	frame.view.panel:SetPoint("TOPLEFT", 0, -(Filters.HEIGHT + 6))
	frame.view.panel:SetPoint("BOTTOMRIGHT", 0, 0)
end

-- The characters of the period, each with its player's name, its role and
-- what the guild lets see of its rank.
local function Rows(period, bucket)
	-- The name each character's player shows under, as on the players tab:
	-- of every player, a character listed below may have no kill at all.
	local players = {}
	for _, player in ipairs(Stats.Players("all", "all", true)) do players[player.key] = player.name end
	local rows = Stats.Characters(period, bucket)
	-- A character that falls short is on the list with or without a kill
	-- in the period, for who may see it. None falls short for anyone else.
	if #ns.Ranks.Issues() > 0 then
		rows = Stats.WithIdle(rows, Stats.Characters(period, bucket, true), "guid",
			function(row) return ns.Ranks.Issue(row.guid) ~= nil end)
	end
	for _, row in ipairs(rows) do
		row.player = players[row.playerKey or ("char:" .. row.guid)]
		row.roleText = Filters.ROLE_TEXT[row.role] or ""
		-- The guild rank it lacks, for the members allowed to see it.
		row.rankIssue = ns.Ranks.Issue(row.guid)
		row.rankMark = row.rankIssue ~= nil
		-- Its chevron down for an alt above the rank of alts, up otherwise.
		row.rankDown = row.rankMark and row.rankIssue.down == true
	end
	return rows
end

local function Refresh(frame, period, bucket)
	frame.rows, frame.period = Rows(period, bucket), period
	frame.Fill()
end

--------------------------------------------------------------------------------
-- Savages
--------------------------------------------------------------------------------

-- Under the name: the role, the level, the player.
local function Dress(row)
	local info = Stats.AuthorInfo(row.guid)
	row.faceRace, row.faceSex = info.race, info.sex
	local parts = {}
	if Filters.ROLE_TEXT[row.role] then parts[#parts + 1] = Look.RoleMark(row.role) .. Filters.ROLE_TEXT[row.role] end
	if type(row.level) == "number" then parts[#parts + 1] = L.LOOK_LEVEL_SHORT:format(row.level) end
	if row.player and row.player ~= row.name then parts[#parts + 1] = row.player end
	row.subText = table.concat(parts, ", ")
end

local function RankTip(row, data)
	if not data.rankIssue or not Theme.TooltipStart(row, data.name) then return end
	Theme.TooltipLine(ns.Ranks.Line(data.rankIssue), Theme.Color("warn"))
	Theme.TooltipShow()
end

local function BuildSavages(frame)
	frame.savages = true
	frame.Fill = function()
		local rows = frame.rows or {}
		frame.filters:SetClasses(rows)
		local shown = Filters.Fill(frame.filters, frame.view, rows, ns.UI.EmptyText(L.EMPTY_PLAYERS, frame.period))
		frame.filters:SetCount(#shown, #rows)
	end
	frame.filters = Filters.New(frame, { search = true, classes = true, levels = true, roles = true,
		searchTip = L.FILTER_SEARCH_TIP_CHARACTERS, placeholder = L.FILTER_SEARCH, searchWidth = 156 }, { names = Names },
		function() frame.Fill() end)
	frame.filters.frame:SetPoint("TOPLEFT", 8, 0)
	frame.filters.frame:SetPoint("TOPRIGHT", 0, 0)
	frame.view = ListView.New(frame, {
		{ key = "rank", title = L.COL_RANK, width = 40, kind = "rank", mark = "rankMark", markDown = "rankDown" },
		{ key = "name", title = L.COL_CHARACTER, width = 252, kind = "who", sort = "text", crest = true,
			face = function(data) return data.faceRace, data.faceSex, data.class end,
			name = function(data)
				if type(data.class) ~= "string" then return data.name end
				local r, g, b = Theme.ClassColor(data.class)
				return data.name, r, g, b
			end,
			sub = function(data) return data.subText end },
		{ key = "kills", title = L.COL_KILLS, width = 76, align = "RIGHT", kind = "num", sort = "number", format = Theme.Number },
		{ key = "kb", title = L.COL_KB, width = 92, align = "RIGHT", kind = "num", sort = "number", format = Theme.Number },
		{ key = "assists", title = L.COL_ASSISTS, width = 76, align = "RIGHT", kind = "num", sort = "number", format = Theme.Number },
		{ key = "deaths", title = L.COL_DEATHS, width = 70, align = "RIGHT", kind = "num", sort = "number", format = Theme.Number },
		{ key = "kd", title = L.COL_KD, width = 60, align = "RIGHT", kind = "num", sort = "number", format = Theme.Ratio },
	}, {
		savages = true, sortKey = "kills", emptyText = L.EMPTY_PLAYERS, tooltip = RankTip,
		selected = function(data) return data.guid == frame.selected end,
		-- The character playing, not its player's other ones.
		mine = function(data) return data.me == true end,
		onClick = function(data)
			frame.selected, frame.sheetClosed = data.guid, false
			ns.UI.Refresh()
		end,
	})
	frame.view.panel:SetPoint("TOPLEFT", 0, -30)
	frame.view.panel:SetPoint("BOTTOMRIGHT", 0, 0)
end

local function RefreshSavages(frame, period, bucket)
	local rows = Rows(period, bucket)
	for _, row in ipairs(rows) do Dress(row) end
	frame.selected = frame.selected or Identity.me.guid or (rows[1] and rows[1].guid)
	frame.rows, frame.period = rows, period
	frame.Fill()
end

local function Sheet(frame, sheet, period, bucket)
	if not frame.savages or not frame.selected then return false end
	Look.ShowCharacter(sheet, frame.selected, period, bucket)
	return true
end

ns.UI.RegisterTab({
	key = "characters",
	title = L.TAB_CHARACTERS,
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
