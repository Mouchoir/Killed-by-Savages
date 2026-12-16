local _, ns = ...

--------------------------------------------------------------------------------
-- Guild tab: the totals, the milestones reached, and the feed of the
-- latest kills and deaths. Since 1.0.7 each side of a line shows a face
-- and the name in its class colour followed by the level, as the kill feed
-- writes it in the chat (the member's in grey, the enemy's in the colour
-- the game rated it with, or the skull of a level it hid); no class column.
-- Both levels are those of that moment, and stay: a card shows today's.
-- A click on the enemy's name shows its numbers in the Hunt tab, anywhere
-- else on the line the member's in the Characters tab.
--
-- In the Savages look the same feed in the board's type, lines of 26 px,
-- and a name opens its card in place: the enemy's, or anywhere else on the
-- line the member's.
--------------------------------------------------------------------------------

local Util = ns.Util
local Theme = ns.Theme
local Stats = ns.Stats
local ListView = ns.ListView
local Look = ns.Look
local L = ns.L

local GREY = "|cff9d9d9d"
local COLUMNS = {
	{ key = "time", width = 70 }, { key = "memberText", width = 210 }, { key = "event", width = 96 },
	{ key = "enemyText", width = 226 }, { key = "zone", width = 158 },
}

-- A line just come from a member on a version before 1.0.14: the next list
-- of the guild may say its author's level then. The board is drawn again
-- when it is read.
local awaited = false
ns.Hook("RosterRead", function()
	if not awaited then return end
	awaited = false
	ns.UI.QueueRefresh()
end)

-- The level the author of a line had then, nil when nothing says it.
local function LevelThen(item)
	local level, later = Stats.LevelThen(item.author, item.record)
	if later then awaited = true end
	return level
end

local function MemberText(info, level)
	local name = ns.Killfeed.Coloured(info.name or "?", info.class)
	if level then name = name .. (" %s(%d)|r"):format(GREY, level) end
	return name
end

local function EnemyText(record)
	if record.type == "K" then
		return ns.Killfeed.Coloured(record.vname or L.EVENT_UNKNOWN_VICTIM, record.vclass) .. ns.Killfeed.LevelText(record.vlevel, record.vcon)
	end
	local name = record.kname or "?"
	if record.kkind == "e" then
		local pet = record.oname and L.TOOLTIP_PET_OF:format(record.oname) or L.TOOLTIP_PET
		return name .. (" %s(%s)|r"):format(GREY, pet)
	end
	return ns.Killfeed.Coloured(name, record.kclass) .. ns.Killfeed.LevelText(record.klevel, record.kcon)
end

local function FeedRows(period, bucket)
	local rows = {}
	-- The feed comes newest first; rank keeps that order between two events
	-- of the same second, whatever column the list is sorted on.
	for index, item in ipairs(Stats.Feed(300, bucket, period)) do
		local record = item.record
		local info = item.info
		local row = {
			t = item.t, time = Theme.Time(item.t), member = info.name, memberText = MemberText(info, LevelThen(item)),
			memberRace = info.race, memberSex = info.sex, provisional = item.provisional, rank = index,
		}
		if record.type == "K" then
			row.event = ns.UI.EventLabel(record)
			row.enemy = record.vname or L.EVENT_UNKNOWN_VICTIM
			row.race, row.sex = record.vrace, record.vsex
		else
			row.event = L.EVENT_DEATH
			row.enemy = record.kname or "?"
			row.race, row.sex = record.krace, record.ksex
		end
		row.enemyText = EnemyText(record)
		row.zone = record.sub or Theme.ZoneName(record.mapID) or ""
		rows[#rows + 1] = row
	end
	return rows
end

-- The numbers of an enemy: the Hunt tab, searched for its name.
function ns.UI.ShowEnemy(name)
	ns.UI.SelectTab("hunt")
	local hunt = ns.UI.Frame() and ns.UI.Frame().tabFrames.hunt
	if hunt and hunt.filters and hunt.filters.searchBox then hunt.filters.searchBox:SetText(name or "") end
end

-- A member's numbers: the Characters tab, searched for its name.
function ns.UI.ShowMember(name)
	ns.UI.SelectTab("characters")
	local characters = ns.UI.Frame() and ns.UI.Frame().tabFrames.characters
	if characters and characters.filters and characters.filters.searchBox then characters.filters.searchBox:SetText(name or "") end
end

-- Whether the cursor is over the enemy's cell of a line.
local function OnEnemy(row)
	local cell = row and row.cells and row.cells[4]
	local text = cell and (cell.text or cell)
	if not (text and Util.Fn(text.GetLeft) and Util.Fn(GetCursorPosition)) then return false end
	local left, right = text:GetLeft(), text:GetRight()
	local scale = Util.Fn(row.GetEffectiveScale) and row:GetEffectiveScale() or 1
	local x = GetCursorPosition()
	if type(left) ~= "number" or type(right) ~= "number" or type(x) ~= "number" or scale == 0 then return false end
	x = x / scale
	return x >= left - 20 and x <= right
end

--------------------------------------------------------------------------------
-- Classic
--------------------------------------------------------------------------------

local function Build(frame)
	local totals = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
	totals:SetPoint("TOPLEFT", 4, -2)
	totals:SetTextColor(Theme.Color("text"))
	frame.totals = totals
	local milestones = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	milestones:SetPoint("TOPRIGHT", -4, -4)
	milestones:SetTextColor(Theme.Color("muted"))
	frame.milestones = milestones
	local divider = Theme.Divider(frame, L.GUILD_FEED, 300)
	divider:SetPoint("TOP", 0, -24)
	frame.view = ListView.New(frame, {
		{ key = "time", title = L.COL_TIME, width = COLUMNS[1].width, muted = true, sort = "number", sortBy = "t" },
		{ key = "memberText", title = L.COL_MEMBER, width = COLUMNS[2].width, icon = "race", raceField = "memberRace",
			sexField = "memberSex", sort = "text", sortBy = "member" },
		{ key = "event", title = L.COL_EVENT, width = COLUMNS[3].width, muted = true, sort = "text" },
		{ key = "enemyText", title = L.COL_ENEMY, width = COLUMNS[4].width, icon = "race", sort = "text", sortBy = "enemy" },
		{ key = "zone", title = L.COL_ZONE, width = COLUMNS[5].width, muted = true, sort = "text" },
	}, {
		emptyText = L.EMPTY_FEED, sortKey = "time",
		onClick = function(data, row)
			if OnEnemy(row) then ns.UI.ShowEnemy(data.enemy) else ns.UI.ShowMember(data.member) end
		end,
	})
	frame.view.panel:SetPoint("TOPLEFT", 0, -46)
	frame.view.panel:SetPoint("BOTTOMRIGHT", 0, 0)
end

local function Refresh(frame, period, bucket)
	local guild = Stats.Guild(period, bucket)
	frame.totals:SetText(L.GUILD_TOTALS:format(guild.kills, guild.kb, guild.assists, guild.deaths, Theme.Ratio(guild.kd)))
	local reached = {}
	local milestone = Stats.Milestone()
	for _, step in ipairs(Stats.MILESTONES) do
		if milestone.distinct >= step then reached[#reached + 1] = Theme.Number(step) end
	end
	frame.milestones:SetText(#reached > 0 and L.GUILD_MILESTONES_REACHED:format(table.concat(reached, ", ")) or L.GUILD_NO_MILESTONE)
	frame.view:SetEmptyText(ns.UI.EmptyText(L.EMPTY_FEED, period))
	frame.view:SetData(FeedRows(period, bucket))
end

--------------------------------------------------------------------------------
-- Savages
--------------------------------------------------------------------------------

local function Blow(record)
	if record.how == "kb" or record.how == "pet" then return "kb" end
	if record.how == "bg" then return "bg" end
	return "assist"
end

-- The feed's lines with both faces, names, levels, and what the card needs.
local function SavagesRows(period, bucket)
	local rows = {}
	for index, item in ipairs(Stats.Feed(300, bucket, period)) do
		local record, info = item.record, item.info
		local row = {
			t = item.t, time = Look.ShortTime(item.t), member = info.name, author = item.author, rank = index,
			memberSpec = { race = info.race, sex = info.sex, class = info.class, name = info.name or "?", level = LevelThen(item) },
		}
		if record.type == "K" then
			row.kind = Blow(record)
			row.event = ns.UI.EventLabel(record)
			row.enemy = record.vname or L.EVENT_UNKNOWN_VICTIM
			row.enemySpec = { race = record.vrace, sex = record.vsex, class = record.vclass, name = row.enemy, level = record.vlevel,
				con = record.vcon, tail = record.vtail }
		else
			row.kind = "death"
			row.event = L.EVENT_DEATH
			row.enemy = record.kname or "?"
			if record.kkind == "e" then
				local pet = record.oname and L.TOOLTIP_PET_OF:format(record.oname) or L.TOOLTIP_PET
				row.enemySpec = { name = row.enemy .. " (" .. pet .. ")" }
			else
				row.enemySpec = { race = record.krace, sex = record.ksex, class = record.kclass, name = row.enemy, level = record.klevel,
					con = record.kcon, tail = record.ktail }
			end
		end
		row.zone = record.sub or Theme.ZoneName(record.mapID) or ""
		row.key = ("%s:%s:%s"):format(tostring(item.t), tostring(item.author), tostring(row.enemySpec.tail or row.enemy))
		rows[#rows + 1] = row
	end
	return rows
end

local function EventTone(data)
	local tone = data.kind == "death" and "blood" or data.kind == "kb" and "sec" or "muted"
	local r, g, b = Look.Rgb(tone)
	return r, g, b, (data.kind == "death" or data.kind == "kb") and 11 or 10
end

local function BuildSavages(frame)
	frame.savages = true
	local totals = Look.Text(frame, 12, "sand")
	totals:SetPoint("LEFT", frame, "TOPLEFT", 8, -12)
	frame.totals = totals
	local hint = Look.Text(frame, 10, "muted")
	hint:SetPoint("RIGHT", frame, "TOPRIGHT", 0, -12)
	hint:SetJustifyH("RIGHT")
	hint:SetText(L.LOOK_NAME_OPENS)
	frame.hint = hint
	frame.view = ListView.New(frame, {
		{ key = "time", title = L.COL_TIME, width = 50, kind = "text", tone = "ter", sort = "number", sortBy = "t" },
		{ key = "member", title = L.COL_MEMBER, width = 214, kind = "feed", sort = "text", feed = function(data) return data.memberSpec end },
		{ key = "event", title = L.COL_EVENT, width = 76, kind = "text", sort = "text", tone = EventTone },
		{ key = "enemy", title = L.COL_ENEMY, width = 214, kind = "feed", sort = "text", feed = function(data) return data.enemySpec end },
		{ key = "zone", title = L.COL_ZONE, width = 118, kind = "text", tone = "ter", sort = "text" },
	}, {
		savages = true, rowHeight = 26, emptyText = L.EMPTY_FEED, sortKey = "time",
		selected = function(data) return data.key == frame.selectedKey end,
		onClick = function(data, row)
			frame.selectedKey, frame.sheetClosed = data.key, false
			if OnEnemy(row) and data.enemySpec.tail then
				frame.card = { kind = "enemy", spec = data.enemySpec }
			else
				frame.card = { kind = "member", guid = data.author }
			end
			ns.UI.Refresh()
		end,
	})
	frame.view.panel:SetPoint("TOPLEFT", 0, -30)
	frame.view.panel:SetPoint("BOTTOMRIGHT", 0, 0)
end

local function RefreshSavages(frame, period, bucket)
	local guild = Stats.Guild(period, bucket)
	local bone = Look.Code("bone")
	local function Lead(value) return bone .. Theme.Number(value) .. "|r" end
	frame.totals:SetText(L.LOOK_GUILD_TOTALS:format(Lead(guild.kills), Theme.Number(guild.kb), Theme.Number(guild.assists),
		Lead(guild.deaths), Theme.Ratio(guild.kd)))
	frame.view:SetEmptyText(ns.UI.EmptyText(L.EMPTY_FEED, period))
	frame.view:SetData(SavagesRows(period, bucket))
end

-- Nothing chosen, no card: a name of the feed opens one.
local function Sheet(frame, sheet, period, bucket)
	local card = frame.savages and frame.card
	if not card then return false end
	if card.kind == "enemy" then
		Look.ShowEnemy(sheet, card.spec, period, bucket)
	else
		Look.ShowCharacter(sheet, card.guid, period, bucket)
	end
	return true
end

ns.UI.RegisterTab({
	key = "guild",
	title = L.TAB_GUILD,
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
