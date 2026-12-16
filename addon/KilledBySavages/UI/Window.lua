local _, ns = ...

--------------------------------------------------------------------------------
-- The window
--
-- The client's bronze nine-slice frame over tiled dark rock, a title bar,
-- a row of tabs under a bronze hairline, then the band: the enemies killed
-- over the period, the guild's progress to its next milestone, and the
-- period and bucket filters. Each tab fills the content area below.
--
-- In the Savages look (UI/Look.lua) the board is another shell: the rail on
-- the left (the logo, one icon and label per tab, their counts, Options at
-- the bottom), the header where the count of the period leads, the content
-- right of the rail, and the card docked outside on the right. A tab whose
-- head is its own (ownHead) takes the header's room too. The look is read
-- when the board is built (Look.Freeze), once a session.
--------------------------------------------------------------------------------

local Util = ns.Util
local Theme = ns.Theme
local Stats = ns.Stats
local Look = ns.Look
local L = ns.L

local UI = {}
ns.UI = UI

local WIDTH, HEIGHT = 820, 560
local S_WIDTH, S_HEIGHT = 880, 580  -- the Savages board
local TITLE_BAR = 21
local PAD = Theme.PAD
local BAND = 48
local FOOTER = 14
local NAME = "KilledBySavagesFrame"
local ROSTER_REFRESH = 60         -- seconds between guild roster requests while the board is open
local OUTDATED_REFRESH = 15       -- seconds between two looks at who is outdated, when nothing said it changed

UI.tabs = {}
UI.tabOrder = {}
local frame
local state = { tab = "players", period = "week", bucket = "all" }

function UI.RegisterTab(definition)
	UI.tabs[definition.key] = definition
	UI.tabOrder[#UI.tabOrder + 1] = definition.key
end

--------------------------------------------------------------------------------
-- Shell
--------------------------------------------------------------------------------

local function Settings()
	return ns.db and ns.db.settings or {}
end

local function SavePosition()
	if not frame then return end
	local point, _, relativePoint, x, y = frame:GetPoint(1)
	if point then
		Settings().window = { point = point, relativePoint = relativePoint, x = x, y = y }
	end
end

local function RestorePosition()
	local saved = Settings().window
	frame:ClearAllPoints()
	if type(saved) == "table" and saved.point then
		frame:SetPoint(saved.point, UIParent, saved.relativePoint or saved.point, saved.x or 0, saved.y or 0)
	else
		frame:SetPoint("CENTER", UIParent, "CENTER", 0, 20)
	end
end

-- One line on where the sync with the guild stands, for the footer and
-- /kbs status: what is coming, what is here, who is around.
function UI.SyncText(status)
	if status.phase == "noguild" then return L.SYNC_NO_GUILD end
	if status.phase == "recovery" then return L.SYNC_RECOVERY end
	if status.phase == "paused" then return L.SYNC_PAUSED end
	if status.phase == "waiting" then return L.SYNC_WAITING:format(math.ceil(status.helloIn or 0)) end
	if status.phase == "busy" then return L.SYNC_BUSY:format(status.pagesIn or 0, status.requests or 0) end
	if (status.peers or 0) == 0 and (status.held or 0) == 0 then return L.SYNC_ALONE end
	return L.SYNC_IDLE:format(status.held or 0, status.peers or 0)
end

-- The reset is known from the seconds the client says are left before it,
-- which lands a second short of the hour now and then: shown to the minute
-- nearest, so "04:59" reads "05:00".
local function Minute(t)
	return type(t) == "number" and math.floor((t + 30) / 60) * 60 or nil
end

-- The period shown, in a few words next to the big number: since when this
-- week runs, from when to when last week ran. Nothing for all time.
function UI.PeriodText(period)
	local from, to = Stats.PeriodRange(period)
	if period == "week" then return L.PERIOD_SINCE:format(Theme.DayTime(Minute(from))) end
	if period == "last" then return L.PERIOD_RANGE:format(Theme.Day(Minute(from)), Theme.Day(Minute(to))) end
	return ""
end

-- The same in full, on hover of a period's button, with the next reset.
function UI.PeriodTip(period)
	local from, to, reset = Stats.PeriodRange(period)
	if period == "week" then return L.PERIOD_WEEK_TIP:format(Theme.DayTime(Minute(from)), Theme.DayTime(Minute(reset))) end
	if period == "last" then return L.PERIOD_LAST_TIP:format(Theme.DayTime(Minute(from)), Theme.DayTime(Minute(to))) end
	return L.PERIOD_ALL_TIP
end

-- What an empty list says. This week with nothing in it yet, in a guild
-- that has a history, is a week that just started again: said so, with
-- where the rest went, rather than "no kill yet".
function UI.EmptyText(text, period)
	if period ~= "week" then return text end
	local ever = Stats.Guild("all", "all")
	if (ever.kills or 0) + (ever.deaths or 0) == 0 then return text end
	return L.EMPTY_NEW_WEEK:format(Theme.DayTime(Minute((Stats.PeriodRange("week")))), L.PERIOD_LAST, L.PERIOD_ALL)
end

-- The players on an older addon than the newest release, on hover of the
-- notice: name, version, and online or when last heard from.
local function ShowOutdated(self)
	local data = self.data
	if not data or #data.players == 0 then return end
	if not Theme.TooltipStart(self, L.OUTDATED_TITLE:format(data.newest or "?")) then return end
	local silent = false
	for _, player in ipairs(data.players) do
		local when = player.online and L.OUTDATED_ONLINE
			or (player.seen and L.OUTDATED_SEEN:format(Theme.Time(player.seen))) or L.OUTDATED_NEVER
		local right = player.version .. "   " .. when
		if player.silent then
			-- In orange, the whole line: a version too old to tell its player,
			-- someone to tell in person.
			local r, g, b = Theme.Color("warn")
			Theme.TooltipDouble(player.name, right, r, g, b, r, g, b)
		else
			Theme.TooltipDouble(player.name, right, Theme.Color(player.online and "text" or "muted"))
		end
		silent = silent or player.silent
	end
	if silent then Theme.TooltipLine(L.OUTDATED_SILENT, Theme.Color("muted")) end
	Theme.TooltipShow()
end

-- Bottom right: "6 players have an outdated addon", the number underlined
-- with dots, the footer's line ending before it. Hidden when everyone is
-- up to date. Our own player is never among them: when our own addon is the
-- one behind, a dialog says so (below).
local function RefreshOutdated()
	local notice = frame.outdated
	local data = ns.Sync.Outdated()
	notice.data = data
	local n = #data.players
	if n == 0 then
		notice:Hide()
		if frame.savages then
			frame.footer:SetPoint("BOTTOMRIGHT", frame.footerArea, "BOTTOMRIGHT", 0, 0)
		else
			frame.footer:SetPoint("BOTTOMRIGHT", -PAD - 2, PAD - 7)
		end
		return
	end
	notice.count:SetText(tostring(n))
	notice.rest:SetText(n == 1 and L.OUTDATED_ONE or L.OUTDATED_MANY)
	local width = notice.count:GetStringWidth()
	notice:SetWidth(width + 3 + notice.rest:GetStringWidth())
	local dots = math.max(1, math.floor((width + 1) / 3))
	for index = 1, math.max(dots, #notice.dots) do
		local dot = notice.dots[index]
		if index <= dots then
			if not dot then
				dot = notice:CreateTexture(nil, "OVERLAY")
				dot:SetSize(2, 1)
				local r, g, b = Theme.Color("title")
				dot:SetColorTexture(r, g, b, 0.85)
				dot:SetPoint("TOPLEFT", notice.count, "BOTTOMLEFT", (index - 1) * 3, -1)
				notice.dots[index] = dot
			end
			dot:Show()
		elseif dot then
			dot:Hide()
		end
	end
	notice:Show()
	frame.footer:SetPoint("BOTTOMRIGHT", notice, "BOTTOMLEFT", -12, 0)
end

-- The sync line every time; the outdated notice, a pass over the whole
-- roster, only when something said it may have changed (now), or once in a
-- while: the footer ticks every second while the board is open.
local outdatedAt
local function RefreshFooter(now)
	if not frame or not frame.footer or not ns.Sync then return end
	local status = ns.Sync.Status()
	frame.footer:SetText(UI.SyncText(status))
	if frame.savages then
		frame.footer:SetTextColor(Look.Rgb(status.phase == "busy" and "gold" or "muted"))
	else
		frame.footer:SetTextColor(Theme.Color(status.phase == "busy" and "title" or "muted"))
	end
	local clock = Util.Clock()
	if now or not outdatedAt or clock - outdatedAt >= OUTDATED_REFRESH then
		outdatedAt = clock
		Util.Guard("outdated", RefreshOutdated)
	end
end

-- The time that passes, with no event to say it: what the board shows of
-- it (an age, a time left, a sighting that gets old, a time written "today")
-- says when its text next changes (UI.Due, as it is drawn); the board is
-- drawn again then, while it is open (1.0.11). UI.Refresh starts the count
-- again: what it draws says the next one.
function UI.Due(at)
	if type(at) ~= "number" or at ~= at then return end
	if not UI.dueAt or at < UI.dueAt then UI.dueAt = at end
end

-- Once a second while the board is open: the footer, and the board when due.
local function Tick()
	Util.Guard("footer", RefreshFooter)
	if UI.dueAt and Util.Now() >= UI.dueAt then
		UI.dueAt = nil
		UI.Refresh()
	end
end

local function BuildShell()
	frame = CreateFrame("Frame", NAME, UIParent, "BackdropTemplate")
	frame:SetSize(WIDTH, HEIGHT)
	frame:SetToplevel(true)
	frame:SetClampedToScreen(true)
	frame:SetMovable(true)
	frame:EnableMouse(true)
	frame:RegisterForDrag("LeftButton")
	frame:SetScript("OnDragStart", function(self) self:StartMoving() end)
	frame:SetScript("OnDragStop", function(self)
		self:StopMovingOrSizing()
		SavePosition()
	end)
	frame:Hide()

	-- The bronze metal frame of the client, or a gold dialog border.
	local framed = false
	if type(NineSliceUtil) == "table" and Util.Fn(NineSliceUtil.ApplyLayoutByName) then
		local ok, nine = pcall(CreateFrame, "Frame", nil, frame, "NineSlicePanelTemplate")
		if ok and nine and pcall(NineSliceUtil.ApplyLayoutByName, nine, "ButtonFrameTemplateNoPortrait") then
			nine:SetAllPoints()
			nine:SetFrameLevel(frame:GetFrameLevel())
			framed = true
		end
	end
	if not framed and frame.SetBackdrop then
		frame:SetBackdrop({
			bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background-Dark",
			edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Gold-Border",
			tile = true, tileSize = 32, edgeSize = 32, insets = { left = 11, right = 12, top = 12, bottom = 11 },
		})
	end

	-- Dark rock under everything, darkened so small print reads.
	local rock = frame:CreateTexture(nil, "BACKGROUND")
	rock:SetPoint("TOPLEFT", 6, -TITLE_BAR)
	rock:SetPoint("BOTTOMRIGHT", -2, 3)
	if rock:SetTexture("Interface\\FrameGeneral\\UI-Background-Rock", "REPEAT", "REPEAT") == false then
		rock:SetColorTexture(unpack(Theme.COLORS.rock))
	end
	rock:SetHorizTile(true)
	rock:SetVertTile(true)
	local shade = frame:CreateTexture(nil, "BACKGROUND", nil, 1)
	shade:SetAllPoints(rock)
	shade:SetColorTexture(0, 0, 0, 0.45)

	-- Title
	local title = frame:CreateFontString(nil, "OVERLAY", "GameFontNormal")
	title:SetPoint("TOPLEFT", 30, -4)
	title:SetPoint("TOPRIGHT", -30, -4)
	title:SetJustifyH("CENTER")
	frame.title = title

	local close = Theme.TryCreate("Button", nil, frame, { "UIPanelCloseButton" })
	close:SetPoint("TOPRIGHT", 1, 0)
	close:SetFrameLevel(frame:GetFrameLevel() + 20)
	close:SetHitRectInsets(-4, -4, -4, -4)
	-- HideUIPanel is blocked in combat; a plain Hide is not.
	close:SetScript("OnClick", function() UI.Hide() end)
	-- Bug / Suggestion, its twin on its left (see BugPanel).
	if UI.BuildBugButton then Util.Guard("bug-button", UI.BuildBugButton, frame, close) end
	if not close.GetNormalTexture or not close:GetNormalTexture() then
		close:SetSize(22, 22)
		local x = close:CreateFontString(nil, "OVERLAY", "GameFontNormal")
		x:SetPoint("CENTER")
		x:SetText("x")
	end

	-- Tabs: the boards from the left; a tab that sets the addon up sits at
	-- the right end, in a colour of its own, so it never reads as a board.
	frame.tabButtons = {}
	local previous, previousRight
	for _, key in ipairs(UI.tabOrder) do
		local definition = UI.tabs[key]
		-- Eight tabs since the bounties: 94 px each fit the window.
		local button = Theme.DarkButton(frame, definition.title, 94, 22)
		if definition.side == "right" then
			if previousRight then
				button:SetPoint("RIGHT", previousRight, "LEFT", -4, 0)
			else
				button:SetPoint("TOPRIGHT", -PAD, -(TITLE_BAR + 10))
			end
			previousRight = button
		else
			if previous then
				button:SetPoint("LEFT", previous, "RIGHT", 4, 0)
			else
				button:SetPoint("TOPLEFT", PAD, -(TITLE_BAR + 10))
			end
			previous = button
		end
		if definition.accent and Theme.COLORS[definition.accent] then button:SetAccent(Theme.COLORS[definition.accent]) end
		button:SetScript("OnClick", function() UI.SelectTab(key) end)
		frame.tabButtons[key] = button
	end
	local rule = Theme.Rule(frame, 0.5)
	rule:SetPoint("TOPLEFT", PAD, -(TITLE_BAR + 10 + 22 + 6))
	rule:SetPoint("TOPRIGHT", -PAD, -(TITLE_BAR + 10 + 22 + 6))

	-- Band: the number, the milestone bar, the filters
	local band = CreateFrame("Frame", nil, frame)
	band:SetPoint("TOPLEFT", PAD, -(TITLE_BAR + 10 + 22 + 6 + 12))
	band:SetPoint("TOPRIGHT", -PAD, -(TITLE_BAR + 10 + 22 + 6 + 12))
	band:SetHeight(BAND)
	frame.band = band

	local number = band:CreateFontString(nil, "OVERLAY")
	Theme.DisplayFont(number, 24)
	number:SetPoint("TOPLEFT", 2, 0)
	number:SetTextColor(Theme.Color("gold"))
	number:SetText("0")
	band.number = number
	local label = band:CreateFontString(nil, "OVERLAY", "GameFontNormal")
	label:SetPoint("BOTTOMLEFT", number, "BOTTOMRIGHT", 8, 3)
	label:SetTextColor(Theme.Color("head"))
	label:SetText(L.HEADER_ENEMIES_KILLED)
	band.label = label
	-- Since when the period shown runs: the week starts again at the
	-- server's weekly reset, and a board back at zero has to say so.
	local since = band:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	since:SetPoint("BOTTOMLEFT", label, "BOTTOMRIGHT", 8, 1)
	since:SetTextColor(Theme.Color("muted"))
	band.since = since

	-- The milestone bar: the honor bar of the PvP queue when the client has
	-- it, else a leather box with the same gold fill.
	local bar = CreateFrame("Frame", nil, band, "BackdropTemplate")
	bar:SetPoint("TOPLEFT", number, "BOTTOMLEFT", 0, -6)
	bar:SetSize(280, 14)
	local barBg = bar:CreateTexture(nil, "BACKGROUND")
	local fill = bar:CreateTexture(nil, "ARTWORK")
	local barFrame = bar:CreateTexture(nil, "OVERLAY")
	if Theme.HasAtlas("pvpqueue-conquestbar-background") and Theme.HasAtlas("pvpqueue-conquestbar-frame") then
		barBg:SetAtlas("pvpqueue-conquestbar-background")
		barBg:SetAllPoints()
		barFrame:SetAtlas("pvpqueue-conquestbar-frame")
		barFrame:SetPoint("TOPLEFT", -2, 2)
		barFrame:SetPoint("BOTTOMRIGHT", 2, -2)
		fill:SetPoint("TOPLEFT", 1, -1)
		fill:SetPoint("BOTTOMLEFT", 1, 1)
	else
		Theme.Panel(bar, 8, 2, { 0.06, 0.05, 0.04, 0.95 }, Theme.COLORS.leatherBorder)
		barBg:Hide()
		barFrame:Hide()
		fill:SetPoint("TOPLEFT", 3, -3)
		fill:SetPoint("BOTTOMLEFT", 3, 3)
	end
	fill:SetColorTexture(Theme.COLORS.selected[1], Theme.COLORS.selected[2], Theme.COLORS.selected[3], 0.9)
	fill:SetWidth(1)
	bar.fill = fill
	local barText = bar:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	barText:SetPoint("CENTER")
	bar.text = barText
	bar:SetScript("OnEnter", function(self)
		local milestone = Stats.Milestone()
		if Theme.TooltipStart(self, L.MILESTONE_TITLE) then
			Theme.TooltipLine(L.MILESTONE_NEXT:format(milestone.next))
			Theme.TooltipLine(L.MILESTONE_DISTINCT:format(milestone.distinct))
			Theme.TooltipLine(L.MILESTONE_SCOPE)
			Theme.TooltipShow()
		end
	end)
	bar:SetScript("OnLeave", Theme.TooltipHide)
	band.bar = bar

	local periods = Theme.ButtonGroup(band, {
		{ value = "week", text = L.PERIOD_WEEK, width = 96 },
		{ value = "last", text = L.PERIOD_LAST, width = 116 },
		{ value = "all", text = L.PERIOD_ALL, width = 108 },
	}, 100, function(value) UI.SetPeriod(value) end)
	periods.buttons[1]:SetPoint("TOPRIGHT", band, "TOPRIGHT", -(periods:Width() - periods.buttons[1]:GetWidth()), 0)
	band.periods = periods
	for _, button in ipairs(periods.buttons) do
		Theme.Tip(button, function(self) return self.label:GetText() end, function(self)
			return periods.disabled and L.RANKS_PERIOD_TIP or UI.PeriodTip(self.value)
		end)
	end
	local buckets = Theme.ButtonGroup(band, {
		{ value = "w", text = L.BUCKET_WORLD, width = 96 },
		{ value = "b", text = L.BUCKET_BG, width = 116 },
		{ value = "all", text = L.BUCKET_ALL, width = 108 },
	}, 100, function(value) UI.SetBucket(value) end)
	buckets.buttons[1]:SetPoint("TOPRIGHT", band, "TOPRIGHT", -(buckets:Width() - buckets.buttons[1]:GetWidth()), -26)
	band.buckets = buckets

	-- Content
	local content = CreateFrame("Frame", nil, frame)
	content:SetPoint("TOPLEFT", band, "BOTTOMLEFT", 0, -10)
	content:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -PAD, PAD - 4 + FOOTER)
	frame.content = content
	frame.tabFrames = {}

	-- Footer: where the sync with the guild stands, kept current while shown.
	local footer = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	footer:SetPoint("BOTTOMLEFT", PAD + 2, PAD - 7)
	footer:SetPoint("BOTTOMRIGHT", -PAD - 2, PAD - 7)
	footer:SetJustifyH("LEFT")
	footer:SetWordWrap(false)
	footer:SetTextColor(Theme.Color("muted"))
	frame.footer = footer
	local notice = CreateFrame("Frame", nil, frame)
	notice:SetPoint("BOTTOMRIGHT", -PAD - 2, PAD - 7)
	notice:SetHeight(14)
	notice:EnableMouse(true)
	notice.rest = notice:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	notice.rest:SetPoint("BOTTOMRIGHT", 0, 0)
	notice.rest:SetTextColor(Theme.Color("title"))
	notice.count = notice:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	notice.count:SetPoint("BOTTOMRIGHT", notice.rest, "BOTTOMLEFT", -3, 0)
	notice.count:SetTextColor(Theme.Color("title"))
	notice.dots = {}
	notice:SetScript("OnEnter", ShowOutdated)
	notice:SetScript("OnLeave", Theme.TooltipHide)
	notice:Hide()
	frame.outdated = notice
	local sinceTick, sinceRoster = 0, 0
	frame:SetScript("OnUpdate", function(_, elapsed)
		elapsed = tonumber(elapsed) or 0
		sinceTick = sinceTick + elapsed
		sinceRoster = sinceRoster + elapsed
		-- Who is online comes from the guild roster, which the client only
		-- refreshes on request: once a minute while the board is open.
		if sinceRoster >= ROSTER_REFRESH then
			sinceRoster = 0
			Util.Guard("roster", ns.Identity.RequestRoster)
		end
		if sinceTick >= 1 then
			sinceTick = 0
			Tick()
		end
	end)

	if type(UISpecialFrames) == "table" then
		table.insert(UISpecialFrames, NAME)
	end
	frame:SetScript("OnShow", function()
		if Util.Fn(PlaySound) and type(SOUNDKIT) == "table" and SOUNDKIT.IG_CHARACTER_INFO_OPEN then
			pcall(PlaySound, SOUNDKIT.IG_CHARACTER_INFO_OPEN)
		end
		-- The feed wants its tab and this character has none: said again.
		if ns.Killfeed then Util.Guard("killfeed-remind", ns.Killfeed.Remind) end
	end)
	frame:SetScript("OnHide", function()
		if Util.Fn(PlaySound) and type(SOUNDKIT) == "table" and SOUNDKIT.IG_CHARACTER_INFO_CLOSE then
			pcall(PlaySound, SOUNDKIT.IG_CHARACTER_INFO_CLOSE)
		end
		-- What only the board reads goes with it (the hunting board's lists).
		ns.Fire("BoardHidden")
	end)
	RestorePosition()
	frame:SetScale(tonumber(Settings().scale) or 1)
	return frame
end

--------------------------------------------------------------------------------
-- The Savages shell
--------------------------------------------------------------------------------

local RAIL_WIDTH, RAIL_ITEM = 160, 32
local HEAD_LEFT, HEAD_TOP, HEAD_WIDTH = 180, 30, 684
local MS_WIDTH = 168              -- the milestone's thin bar

-- One tab of the rail: its icon and label, its count, the claw marks and
-- the red light of the tab chosen. The Options' in green.
local function RailItem(parent, key)
	local item = CreateFrame("Button", nil, parent)
	item:SetSize(RAIL_WIDTH - 4, RAIL_ITEM)
	item.key = key
	item.rail = true
	item.options = key == "options"
	local lit = item:CreateTexture(nil, "BACKGROUND", nil, 0)
	lit:SetPoint("TOPLEFT")
	lit:SetPoint("BOTTOMLEFT")
	lit:SetWidth(math.floor((RAIL_WIDTH - 4) * 0.8))
	Look.Gradient(lit, "HORIZONTAL", "railOn", "railMid")
	local fade = item:CreateTexture(nil, "BACKGROUND", nil, 0)
	fade:SetPoint("TOPLEFT", lit, "TOPRIGHT")
	fade:SetPoint("BOTTOMRIGHT")
	Look.Gradient(fade, "HORIZONTAL", "railMid", "railOff")
	item.lit, item.fade = lit, fade
	local light = item:CreateTexture(nil, "HIGHLIGHT")
	light:SetAllPoints()
	light:SetColorTexture(1, 0.92, 0.78, 0.05)
	local icon = item:CreateTexture(nil, "ARTWORK")
	icon:SetSize(18, 18)
	icon:SetPoint("LEFT", 12, 0)
	local path = Look.ART.icons[key]
	if path then icon:SetTexture(path) else icon:Hide() end
	item.icon = icon
	local label = Look.Text(item, 12, item.options and "teal" or "sand")
	label:SetPoint("LEFT", icon, "RIGHT", 10, 0)
	label:SetText(UI.tabs[key] and UI.tabs[key].title or key)
	item.label = label
	local badge = Look.Badge(item)
	badge:SetPoint("LEFT", label, "RIGHT", 12, 0)
	item.badge = badge
	local slash = item:CreateTexture(nil, "OVERLAY")
	slash:SetSize(24, 20)
	slash:SetPoint("TOPRIGHT", -4, -6)
	slash:SetTexture(Look.ART.slashes)
	slash:SetAlpha(0.9)
	slash:Hide()
	item.slash = slash
	function item:SetSelected(on)
		self.selected = on and true or false
		if on then
			self.lit:Show()
			self.fade:Show()
			self.slash:Show()
		else
			self.lit:Hide()
			self.fade:Hide()
			self.slash:Hide()
		end
		local color = on and "bone" or (self.options and "teal" or "sand")
		self.label:SetTextColor(Look.Rgb(color))
		self.icon:SetVertexColor(Look.Rgb(color))
		self.icon:SetAlpha((on or self.options) and 1 or 0.75)
	end
	function item:SetBadge(count)
		self.badge:SetCount(count)
	end
	item:SetScript("OnClick", function() UI.SelectTab(key) end)
	item:SetSelected(false)
	return item
end

-- The rail: the guild's logo and the board's name, the tabs, Options at
-- the bottom.
local function BuildRail()
	local rail = CreateFrame("Frame", nil, frame)
	rail:SetPoint("TOPLEFT", 6, -28)
	rail:SetSize(RAIL_WIDTH, S_HEIGHT - 34)
	local shade = rail:CreateTexture(nil, "BACKGROUND", nil, 2)
	shade:SetAllPoints()
	shade:SetColorTexture(0, 0, 0, 0.30)
	local edge = rail:CreateTexture(nil, "BORDER")
	edge:SetWidth(1)
	edge:SetPoint("TOPRIGHT")
	edge:SetPoint("BOTTOMRIGHT")
	edge:SetColorTexture(0.847, 0.78, 0.64, 0.12)
	frame.rail = rail

	-- The logo in its ring: bone outside, ink inside.
	local brand = CreateFrame("Frame", nil, rail)
	brand:SetPoint("TOPLEFT", 12, -12)
	brand:SetSize(RAIL_WIDTH - 16, 46)
	local ring = Look.Disc(brand, 54, "ring", "ARTWORK", 0)
	ring:SetPoint("CENTER", brand, "LEFT", 23, 0)
	local ink = Look.Disc(brand, 50, "ink", "ARTWORK", 1)
	ink:SetPoint("CENTER", brand, "LEFT", 23, 0)
	local logo = brand:CreateTexture(nil, "ARTWORK", nil, 2)
	logo:SetSize(46, 46)
	logo:SetPoint("LEFT", 0, 0)
	logo:SetTexture(Look.ART.logo)
	local name = Look.Text(brand, 21, "bone", true)
	name:SetPoint("BOTTOMLEFT", brand, "LEFT", 56, -1)
	name:SetText(L.LOOK_BRAND)
	local tagline = Look.Text(brand, 10, "muted")
	tagline:SetPoint("TOPLEFT", brand, "LEFT", 57, -3)
	tagline:SetText(L.LOOK_BRAND_SUB)
	rail.brand, rail.name, rail.tagline = brand, name, tagline

	frame.tabButtons = {}
	local y = -80
	for _, key in ipairs(UI.tabOrder) do
		local item = RailItem(rail, key)
		if UI.tabs[key].side == "right" then
			item:SetPoint("BOTTOMLEFT", 2, 14)
		else
			item:SetPoint("TOPLEFT", 2, y)
			y = y - RAIL_ITEM
		end
		frame.tabButtons[key] = item
	end
end

-- The header: the count of the period and since when, the milestone as a
-- thin bar, the period and zone filters on the right, more discreet.
local function BuildHeader()
	local head = CreateFrame("Frame", nil, frame)
	head:SetPoint("TOPLEFT", HEAD_LEFT, -HEAD_TOP)
	head:SetSize(HEAD_WIDTH, 66)
	frame.head = head
	-- The Classic band's name: what looks at the numbers finds them there too.
	frame.band = head

	local number = Look.Text(head, 34, "bone", true)
	number:SetPoint("TOPLEFT", 0, -1)
	number:SetText("0")
	head.number = number
	local label = Look.Text(head, 13, "label")
	label:SetPoint("TOPLEFT", number, "TOPRIGHT", 10, -6)
	label:SetText(L.HEADER_ENEMIES_KILLED)
	head.label = label
	local since = Look.Text(head, 10, "muted")
	since:SetPoint("TOPLEFT", label, "BOTTOMLEFT", 0, -3)
	head.since = since

	-- The milestone: a thin bar, the count and the next step after it.
	local bar = CreateFrame("Frame", nil, head)
	bar:SetPoint("TOPLEFT", 2, -46)
	bar:SetSize(420, 10)
	local back = bar:CreateTexture(nil, "BACKGROUND")
	back:SetPoint("LEFT", 0, 0)
	back:SetSize(MS_WIDTH, 4)
	back:SetColorTexture(Look.Rgb("msBack"))
	local fill = bar:CreateTexture(nil, "ARTWORK")
	fill:SetPoint("LEFT", back, "LEFT", 0, 0)
	fill:SetSize(1, 4)
	Look.Gradient(fill, "HORIZONTAL", "msFrom", "msTo")
	local text = Look.Text(bar, 10, "muted")
	text:SetPoint("LEFT", back, "RIGHT", 10, 0)
	bar.back, bar.fill, bar.text = back, fill, text
	bar:EnableMouse(true)
	bar:SetScript("OnEnter", function(self)
		local milestone = Stats.Milestone()
		if Theme.TooltipStart(self, L.MILESTONE_TITLE) then
			Theme.TooltipLine(L.MILESTONE_NEXT:format(milestone.next))
			Theme.TooltipLine(L.MILESTONE_DISTINCT:format(milestone.distinct))
			Theme.TooltipLine(L.MILESTONE_SCOPE)
			Theme.TooltipShow()
		end
	end)
	bar:SetScript("OnLeave", Theme.TooltipHide)
	head.bar = bar

	local periods = Look.Seg(head, {
		{ value = "week", text = L.PERIOD_WEEK }, { value = "last", text = L.PERIOD_LAST }, { value = "all", text = L.PERIOD_ALL },
	}, function(value) UI.SetPeriod(value) end)
	periods.frame:SetPoint("TOPRIGHT", head, "TOPRIGHT", 0, -6)
	for _, button in ipairs(periods.buttons) do
		Theme.Tip(button, function(self) return self.label:GetText() end, function(self)
			return periods.disabled and L.RANKS_PERIOD_TIP or UI.PeriodTip(self.value)
		end)
	end
	head.periods = periods
	local buckets = Look.Seg(head, {
		{ value = "w", text = L.BUCKET_WORLD }, { value = "b", text = L.BUCKET_BG }, { value = "all", text = L.BUCKET_ALL },
	}, function(value) UI.SetBucket(value) end)
	buckets.frame:SetPoint("TOPRIGHT", periods.frame, "BOTTOMRIGHT", 0, -6)
	head.buckets = buckets
end

-- The footer, under the content: the sync on the left, the outdated notice
-- on the right, as in Classic.
local function BuildSavagesFooter()
	local area = CreateFrame("Frame", nil, frame)
	area:SetPoint("TOPLEFT", HEAD_LEFT, -(S_HEIGHT - 26))
	area:SetSize(HEAD_WIDTH, 14)
	frame.footerArea = area
	local footer = Look.Text(frame, 10, "muted")
	footer:SetPoint("BOTTOMLEFT", area, "BOTTOMLEFT", 0, 0)
	footer:SetPoint("BOTTOMRIGHT", area, "BOTTOMRIGHT", 0, 0)
	frame.footer = footer
	local notice = CreateFrame("Frame", nil, frame)
	notice:SetPoint("BOTTOMRIGHT", area, "BOTTOMRIGHT", 0, 0)
	notice:SetHeight(14)
	notice:EnableMouse(true)
	notice.rest = Look.Text(notice, 10, "gold")
	notice.rest:SetPoint("BOTTOMRIGHT", 0, 0)
	notice.count = Look.Text(notice, 10, "gold")
	notice.count:SetPoint("BOTTOMRIGHT", notice.rest, "BOTTOMLEFT", -3, 0)
	notice.dots = {}
	notice:SetScript("OnEnter", ShowOutdated)
	notice:SetScript("OnLeave", Theme.TooltipHide)
	notice:Hide()
	frame.outdated = notice
end

local function BuildSavagesShell()
	frame = CreateFrame("Frame", NAME, UIParent, "BackdropTemplate")
	frame.savages = true
	frame:SetSize(S_WIDTH, S_HEIGHT)
	frame:SetToplevel(true)
	frame:SetClampedToScreen(true)
	frame:SetMovable(true)
	frame:EnableMouse(true)
	frame:RegisterForDrag("LeftButton")
	frame:SetScript("OnDragStart", function(self) self:StartMoving() end)
	frame:SetScript("OnDragStop", function(self)
		self:StopMovingOrSizing()
		SavePosition()
	end)
	frame:Hide()
	-- The client's frame and title bar; the plain background inside.
	Look.Frame(frame)

	local title = frame:CreateFontString(nil, "OVERLAY", "GameFontNormal")
	title:SetPoint("TOPLEFT", 30, -4)
	title:SetPoint("TOPRIGHT", -60, -4)
	title:SetJustifyH("CENTER")
	frame.title = title
	local close = Theme.TryCreate("Button", nil, frame, { "UIPanelCloseButton" })
	close:SetPoint("TOPRIGHT", 1, 0)
	close:SetFrameLevel(frame:GetFrameLevel() + 20)
	close:SetHitRectInsets(-4, -4, -4, -4)
	close:SetScript("OnClick", function() UI.Hide() end)
	frame.close = close
	if UI.BuildBugButton then Util.Guard("bug-button", UI.BuildBugButton, frame, close) end
	if not close.GetNormalTexture or not close:GetNormalTexture() then
		close:SetSize(22, 22)
		local x = close:CreateFontString(nil, "OVERLAY", "GameFontNormal")
		x:SetPoint("CENTER")
		x:SetText("x")
	end

	BuildRail()
	BuildHeader()

	-- Content: right of the rail, under the header; for a tab whose head is
	-- its own, from the header's top.
	local content = CreateFrame("Frame", nil, frame)
	content:SetPoint("TOPLEFT", HEAD_LEFT - 8, -102)
	content:SetPoint("BOTTOMRIGHT", -16, 34)
	frame.content = content
	local full = CreateFrame("Frame", nil, frame)
	full:SetPoint("TOPLEFT", HEAD_LEFT - 8, -HEAD_TOP)
	full:SetPoint("BOTTOMRIGHT", -16, 34)
	frame.contentFull = full
	frame.tabFrames = {}

	BuildSavagesFooter()

	-- The card of what is chosen, docked on the right; its cross puts it
	-- away until a row is chosen again.
	frame.sheet = Look.NewCard(frame, function()
		local tabFrame = frame.tabFrames[state.tab]
		if tabFrame then tabFrame.sheetClosed = true end
	end)

	local sinceTick, sinceRoster = 0, 0
	frame:SetScript("OnUpdate", function(_, elapsed)
		elapsed = tonumber(elapsed) or 0
		sinceTick = sinceTick + elapsed
		sinceRoster = sinceRoster + elapsed
		if sinceRoster >= ROSTER_REFRESH then
			sinceRoster = 0
			Util.Guard("roster", ns.Identity.RequestRoster)
		end
		if sinceTick >= 1 then
			sinceTick = 0
			Tick()
		end
	end)
	if type(UISpecialFrames) == "table" then
		table.insert(UISpecialFrames, NAME)
	end
	frame:SetScript("OnShow", function()
		if Util.Fn(PlaySound) and type(SOUNDKIT) == "table" and SOUNDKIT.IG_CHARACTER_INFO_OPEN then
			pcall(PlaySound, SOUNDKIT.IG_CHARACTER_INFO_OPEN)
		end
		if ns.Killfeed then Util.Guard("killfeed-remind", ns.Killfeed.Remind) end
	end)
	frame:SetScript("OnHide", function()
		if Util.Fn(PlaySound) and type(SOUNDKIT) == "table" and SOUNDKIT.IG_CHARACTER_INFO_CLOSE then
			pcall(PlaySound, SOUNDKIT.IG_CHARACTER_INFO_CLOSE)
		end
		-- What only the board reads goes with it (the hunting board's lists).
		ns.Fire("BoardHidden")
	end)
	RestorePosition()
	frame:SetScale(tonumber(Settings().scale) or 1)
	return frame
end

--------------------------------------------------------------------------------
-- Our own addon behind: a small dialog over the board
--------------------------------------------------------------------------------

-- When a guildmate runs a newer release than ours, the board says so the
-- first time it opens in the session, or at once when it is open: which
-- version is out, which one runs, how to update. "Later" closes it until
-- the next session; the two other buttons stop the reminders for that
-- release, or for good (the Options tab's box turns them back on). A child
-- of the board: it moves, scales and hides with it, and one left unanswered
-- is still there when the board opens again.
local DIALOG_WIDTH, DIALOG_HEIGHT = 500, 152
local updateShownFor              -- the release the dialog came up for, this session

local function BuildUpdateDialog()
	local dialog = CreateFrame("Frame", nil, frame, "BackdropTemplate")
	dialog:SetSize(DIALOG_WIDTH, DIALOG_HEIGHT)
	dialog:SetPoint("CENTER", frame, "CENTER", 0, 40)
	dialog:SetFrameLevel(frame:GetFrameLevel() + 60)
	dialog:EnableMouse(true)
	local savages = frame.savages
	local Button = savages and function(parent, text, width, height) return Look.Button(parent, text, width, height) end or Theme.DarkButton
	if savages then
		Look.Dialog(dialog)
	else
		Theme.Panel(dialog, 14, 4, { 0.10, 0.075, 0.05, 0.98 }, Theme.COLORS.lit)
		Theme.Parchment(dialog, 0.12)
	end
	local title = dialog:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
	title:SetPoint("TOP", 0, -14)
	title:SetTextColor(Theme.Color("gold"))
	if savages then
		Look.Font(title, 19, true)
		title:SetTextColor(Look.Rgb("bone"))
	end
	title:SetText(L.UPDATE_DIALOG_TITLE)
	local text = dialog:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
	text:SetPoint("TOPLEFT", 18, -42)
	text:SetPoint("TOPRIGHT", -18, -42)
	text:SetJustifyH("CENTER")
	text:SetTextColor(Theme.Color("text"))
	dialog.text = text
	local how = dialog:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	how:SetPoint("TOPLEFT", text, "BOTTOMLEFT", 0, -8)
	how:SetPoint("TOPRIGHT", text, "BOTTOMRIGHT", 0, -8)
	how:SetJustifyH("CENTER")
	how:SetTextColor(Theme.Color("muted"))
	how:SetText(L.UPDATE_DIALOG_HOW)

	-- Three buttons in a row, centred: 100 + 8 + 160 + 8 + 180 px.
	local skip = Button(dialog, L.UPDATE_SKIP, 160, 22)
	skip:SetPoint("BOTTOM", dialog, "BOTTOM", -40, 14)
	local later = Button(dialog, L.UPDATE_LATER, 100, 22)
	later:SetPoint("RIGHT", skip, "LEFT", -8, 0)
	local never = Button(dialog, L.UPDATE_NEVER, 180, 22)
	never:SetPoint("LEFT", skip, "RIGHT", 8, 0)
	later:SetScript("OnClick", function() dialog:Hide() end)
	skip:SetScript("OnClick", function()
		ns.Sync.SkipVersion(dialog.version)
		dialog:Hide()
	end)
	never:SetScript("OnClick", function()
		ns.Sync.SetReminders(false)
		dialog:Hide()
		ns.Print(L.UPDATE_NEVER_DONE)
	end)
	Theme.Tip(later, L.UPDATE_LATER, L.UPDATE_LATER_TIP)
	Theme.Tip(skip, L.UPDATE_SKIP, function() return L.UPDATE_SKIP_TIP:format(tostring(dialog.version)) end)
	Theme.Tip(never, L.UPDATE_NEVER, L.UPDATE_NEVER_TIP)
	dialog.later, dialog.skip, dialog.never = later, skip, never
	dialog:Hide()
	return dialog
end

-- Once per session and release, and only while the player wants to hear
-- of it.
local function ShowUpdateDialog()
	if not frame or not frame:IsShown() then return end
	local newer = ns.Sync.Reminder()
	if not newer or updateShownFor == newer then return end
	updateShownFor = newer
	if not frame.updateDialog then frame.updateDialog = BuildUpdateDialog() end
	local dialog = frame.updateDialog
	dialog.version = newer
	dialog.text:SetText(L.UPDATE_DIALOG_TEXT:format(newer, tostring(ns.VERSION)))
	dialog:Show()
end

--------------------------------------------------------------------------------
-- State and refresh
--------------------------------------------------------------------------------

local function TabFrame(key)
	local definition = UI.tabs[key]
	if not definition then return nil end
	local tabFrame = frame.tabFrames[key]
	if not tabFrame then
		-- In the Savages look a tab with a head of its own takes the header's room.
		local area = (frame.savages and definition.ownHead) and frame.contentFull or frame.content
		tabFrame = CreateFrame("Frame", nil, area)
		tabFrame:SetAllPoints()
		tabFrame.savages = frame.savages
		tabFrame:Hide()
		Util.Guard("tab-build:" .. key, definition.Build, tabFrame)
		frame.tabFrames[key] = tabFrame
	end
	return tabFrame
end

-- A count on the button of a tab that has something waiting (the
-- announcements not looked at yet): white on red, at its top right corner.
local function RefreshBadges()
	if not frame then return end
	for key, button in pairs(frame.tabButtons) do
		local definition = UI.tabs[key]
		local count = definition.Badge and definition.Badge() or 0
		if button.rail then
			-- The rail of the Savages look: a red pill after the label.
			button:SetBadge(count)
		elseif count > 0 then
			local badge = button.badge
			if not badge then
				badge = CreateFrame("Frame", nil, button, "BackdropTemplate")
				badge:SetSize(20, 16)
				badge:SetPoint("TOPRIGHT", 6, 6)
				badge:SetFrameLevel(button:GetFrameLevel() + 5)
				Theme.Panel(badge, 8, 2, { 0.72, 0.13, 0.10, 1 }, { 1, 0.55, 0.42, 1 })
				badge.text = badge:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
				badge.text:SetPoint("CENTER", 0, 0)
				badge.text:SetTextColor(1, 1, 1)
				button.badge = badge
			end
			badge.count = count
			badge.text:SetText(count > 9 and "9+" or tostring(count))
			badge:Show()
		elseif button.badge then
			button.badge.count = 0
			button.badge:Hide()
		end
	end
end
UI.RefreshBadges = RefreshBadges

-- The guild's name after the board's, unless the board's already says it.
local function TitleText()
	local guildName = ns.Identity.me.guild
	if type(guildName) ~= "string" or guildName == "" or L.ADDON_NAME:lower():find(guildName:lower(), 1, true) then
		guildName = nil
	end
	return L.ADDON_NAME .. (guildName and (" |cff998866" .. guildName .. "|r") or "")
end

-- Whether what the tab shows now ignores the period and the zone (the
-- ranks to give): their buttons are greyed while it does. Read after the
-- tab is filled, which may have closed what ignored them.
function UI.Timeless()
	local definition = UI.tabs[state.tab]
	local tabFrame = frame and frame.tabFrames[state.tab]
	return definition ~= nil and definition.Timeless ~= nil and tabFrame ~= nil and definition.Timeless(tabFrame) == true
end

local function GreyPeriods()
	local timeless = UI.Timeless()
	local holder = frame.savages and frame.head or frame.band
	if not holder or not holder.periods then return end
	holder.periods:SetEnabled(not timeless)
	holder.buckets:SetEnabled(not timeless)
end

-- The Savages header: the count of the period, since when, the milestone.
-- A tab with a head of its own hides it.
local function RefreshHeader()
	local head = frame.head
	local guild = Stats.Guild(state.period, state.bucket)
	head.number:SetText(Theme.Number(guild.distinct))
	local since = UI.PeriodText(state.period)
	head.since:SetText(since ~= "" and since or L.PERIOD_ALL)
	local milestone = Stats.Milestone()
	head.bar.fill:SetWidth(math.max(1, math.floor(MS_WIDTH * milestone.progress)))
	head.bar.text:SetText(L.LOOK_MILESTONE:format(Theme.Number(milestone.distinct), Theme.Number(milestone.next)))
	head.periods:Select(state.period)
	head.buckets:Select(state.bucket)
	local definition = UI.tabs[state.tab]
	if definition and definition.ownHead then head:Hide() else head:Show() end
	frame.title:SetText(TitleText())
end

-- The card of the Savages look: what the tab shown says of its choice, or
-- nothing (the tab has no card, nothing is chosen, or its cross was clicked).
local function RefreshSheet()
	local sheet = frame.sheet
	if not sheet then return end
	local definition = UI.tabs[state.tab]
	local tabFrame = frame.tabFrames[state.tab]
	local shown = false
	if definition and definition.Sheet and tabFrame and tabFrame:IsShown() and not tabFrame.sheetClosed then
		shown = definition.Sheet(tabFrame, sheet, state.period, state.bucket) == true
	end
	if shown then sheet:Show() else sheet:Hide() end
end

function UI.RefreshSheet()
	if frame and frame.savages and frame:IsShown() then Util.Guard("sheet", RefreshSheet) end
end

local function RefreshBand()
	if frame.savages then return RefreshHeader() end
	local guild = Stats.Guild(state.period, state.bucket)
	frame.band.number:SetText(Theme.Number(guild.distinct))
	local milestone = Stats.Milestone()
	local bar = frame.band.bar
	local width = math.max(1, math.floor((bar:GetWidth() - 6) * milestone.progress))
	bar.fill:SetWidth(width)
	bar.text:SetText(L.MILESTONE_FORMAT:format(milestone.distinct, milestone.next))
	frame.band.periods:Select(state.period)
	frame.band.buckets:Select(state.bucket)
	frame.band.since:SetText(UI.PeriodText(state.period))
	-- The guild's name follows the title, unless the title already says it.
	local guildName = ns.Identity.me.guild
	if type(guildName) ~= "string" or guildName == "" or L.ADDON_NAME:lower():find(guildName:lower(), 1, true) then
		guildName = nil
	end
	frame.title:SetText(L.ADDON_NAME .. (guildName and (" |cff998866" .. guildName .. "|r") or ""))
end

function UI.Refresh()
	if not frame or not frame:IsShown() then return end
	UI.dueAt = nil
	Util.Guard("band", RefreshBand)
	Util.Guard("footer", RefreshFooter, true)
	local tabFrame = TabFrame(state.tab)
	local definition = UI.tabs[state.tab]
	if tabFrame and definition then
		Util.Guard("tab-refresh:" .. state.tab, definition.Refresh, tabFrame, state.period, state.bucket)
	end
	Util.Guard("periods", GreyPeriods)
	if frame.savages then Util.Guard("sheet", RefreshSheet) end
	Util.Guard("badges", RefreshBadges)
	-- The dialog about a newer release leaves when the player no longer
	-- wants to hear of it: the Options tab's box, unticked while it is up.
	local dialog = frame.updateDialog
	if dialog and dialog:IsShown() and not ns.Sync.Reminder() then dialog:Hide() end
end

-- passing: for this time only, the tab the board opens on next stays the
-- one the player chose.
function UI.SelectTab(key, passing)
	if not UI.tabs[key] then return end
	state.tab = key
	if not passing then Settings().tab = key end
	if not frame then return end
	for tabKey, button in pairs(frame.tabButtons) do
		button:SetSelected(tabKey == key)
		local tabFrame = frame.tabFrames[tabKey]
		if tabFrame and tabKey ~= key then tabFrame:Hide() end
	end
	local tabFrame = TabFrame(key)
	if tabFrame then tabFrame:Show() end
	UI.Refresh()
end

function UI.SetPeriod(period)
	state.period = period
	Settings().period = period
	UI.Refresh()
end

function UI.SetBucket(bucket)
	state.bucket = bucket
	Settings().bucket = bucket
	UI.Refresh()
end

function UI.State()
	return state
end

function UI.Show()
	if not frame then
		local settings = Settings()
		if UI.tabs[settings.tab] then state.tab = settings.tab end
		if settings.period == "week" or settings.period == "last" or settings.period == "all" then state.period = settings.period end
		if settings.bucket == "w" or settings.bucket == "b" or settings.bucket == "all" then state.bucket = settings.bucket end
		-- The look is read here, once: another one chosen later waits for a reload.
		if Look.Freeze() then
			if not Util.Guard("window-build", BuildSavagesShell) then
				-- A board that could not be built in its look opens in Classic.
				if frame then frame:Hide() end
				frame = nil
				Look.built = false
				Util.Guard("window-build", BuildShell)
			end
		else
			Util.Guard("window-build", BuildShell)
		end
		if not frame then return end
	end
	Util.Guard("roster", ns.Identity.RequestRoster)
	frame:Show()
	frame:Raise()
	-- An announcement waits: the board opens on it.
	if ns.News and UI.tabs.news and #ns.News.Unseen() > 0 then
		UI.SelectTab("news", true)
	else
		UI.SelectTab(state.tab)
	end
	Util.Guard("update-dialog", ShowUpdateDialog)
end

function UI.Hide()
	if frame then frame:Hide() end
	-- A demo of the Tests panel ends with the board.
	if ns.Bounty and ns.Bounty.demo then ns.Bounty.Demo(false) end
end

function UI.Toggle()
	if frame and frame:IsShown() then
		UI.Hide()
	else
		UI.Show()
	end
end

function UI.SetScale(scale)
	scale = math.max(0.6, math.min(1.4, tonumber(scale) or 1))
	Settings().scale = scale
	if frame then frame:SetScale(scale) end
	return scale
end

function UI.Frame()
	return frame
end

--------------------------------------------------------------------------------
-- Live updates (the kill lines in the chat are the kill feed's, UI/Killfeed.lua)
--------------------------------------------------------------------------------

local refreshQueued = false
local function QueueRefresh()
	if refreshQueued or not frame or not frame:IsShown() then return end
	refreshQueued = true
	Util.After(0.5, "window-refresh", function()
		refreshQueued = false
		UI.Refresh()
	end)
end
-- One refresh for whatever comes together (the bounties use it too).
UI.QueueRefresh = QueueRefresh

local function ClassName(classFile)
	local names = LOCALIZED_CLASS_NAMES_MALE
	if type(names) == "table" and type(classFile) == "string" and names[classFile] then return names[classFile] end
	return classFile or "?"
end
UI.ClassName = ClassName

local function FooterNow()
	if frame and frame:IsShown() then Util.Guard("footer", RefreshFooter) end
end

-- A hello, a profile or a presence message: who is outdated may have changed.
local function OutdatedNow()
	if frame and frame:IsShown() then Util.Guard("footer", RefreshFooter, true) end
end

ns.Hook("StatsChanged", QueueRefresh)
-- An enemy's level read in passing: its rows and its sheet show it.
ns.Hook("LevelsChanged", QueueRefresh)
ns.Hook("RosterUpdated", QueueRefresh)
-- Who is online alone changed: the footer (members around, who is behind).
ns.Hook("RosterOnline", OutdatedNow)
ns.Hook("SettingsChanged", QueueRefresh)
-- An announcement came, went or was looked at: the count on its tab at
-- once, the rest with the next refresh.
ns.Hook("NewsChanged", function()
	if frame and frame:IsShown() then Util.Guard("badges", RefreshBadges) end
	QueueRefresh()
end)
ns.Hook("SyncChanged", FooterNow)
ns.Hook("PeerSeen", OutdatedNow)
ns.Hook("PresenceChanged", OutdatedNow)
-- A newer release heard of: the dialog comes up if the board is open, and
-- the Options tab's version line follows.
ns.Hook("NewerVersion", function()
	ShowUpdateDialog()
	QueueRefresh()
end)
