local _, ns = ...

--------------------------------------------------------------------------------
-- Theme
--
-- The window is the Forever client's own bronze frame over dark rock
-- (the OpenMap shell), with brown leather panels grained like parchment,
-- gold hairlines and gold titles inside (the DungeonJournal recipe). Only
-- game textures and fonts are used; every atlas and template is checked
-- before use and has a fallback, so the window never fails to open.
--------------------------------------------------------------------------------

local Util = ns.Util
local L = ns.L

local Theme = {}
ns.Theme = Theme

Theme.COLORS = {
	bronze = { 0.66, 0.49, 0.28 },
	lit = { 1, 0.82, 0.3 },
	gold = { 1, 0.82, 0 },
	title = { 1, 0.80, 0.34 },
	head = { 0.96, 0.80, 0.50 },
	text = { 0.93, 0.84, 0.66 },
	muted = { 0.82, 0.74, 0.60 },
	disabled = { 0.6, 0.53, 0.4 },
	leather = { 0.17, 0.12, 0.07, 0.96 },
	leatherBorder = { 0.52, 0.36, 0.16, 1 },
	band = { 0.26, 0.18, 0.09, 0.94 },
	buttonBg = { 0.12, 0.115, 0.105, 0.98 },
	buttonBorder = { 0.48, 0.40, 0.27, 1 },
	selected = { 0.75, 0.55, 0.1 },
	patina = { 0.52, 0.80, 0.70 },     -- verdigris on the bronze: what is not a board
	rock = { 0.1, 0.09, 0.08, 1 },
	horde = { 0.749, 0.29, 0.29 },
	alliance = { 0.29, 0.478, 0.749 },
	green = { 0.12, 1, 0.25 },
	warn = { 1, 0.55, 0.15 },          -- orange: someone to act on
}

Theme.PAD = 16
Theme.ROW = 22
Theme.FONT_PATH = "Fonts\\MORPHEUS.TTF"

--------------------------------------------------------------------------------
-- Faces by alphabet
--
-- A face set by its file draws only the letters that file has: on a French
-- client a Cyrillic name was a row of squares (1.0.10). Forever's own fonts
-- name a file per alphabet (Blizzard_Fonts_Shared, Fonts.xml), so a text
-- whose letters the client's face lacks takes the file that has them. The
-- Cyrillic files hold every Latin letter too: a name mixing both reads whole.
--------------------------------------------------------------------------------

Theme.FACES = {
	plain = { roman = "Fonts\\FRIZQT__.TTF", russian = "Fonts\\FRIZQT___CYR.TTF", korean = "Fonts\\2002.TTF",
		simplifiedchinese = "Fonts\\ARKai_T.ttf", traditionalchinese = "Fonts\\blei00d.TTF" },
	display = { roman = Theme.FONT_PATH, russian = "Fonts\\MORPHEUS_CYR.TTF", korean = "Fonts\\K_Pagetext.TTF",
		simplifiedchinese = "Fonts\\ARKai_T.ttf", traditionalchinese = "Fonts\\blei00d.TTF" },
}

local CLIENT_ALPHABET = { ruRU = "russian", koKR = "korean", zhCN = "simplifiedchinese", zhTW = "traditionalchinese" }
local clientAlphabet

local function ClientAlphabet()
	if not clientAlphabet then
		local locale = Util.Fn(GetLocale) and GetLocale() or nil
		clientAlphabet = CLIENT_ALPHABET[locale] or "roman"
	end
	return clientAlphabet
end

-- From the UTF-8 lead bytes: Cyrillic (U+0400-04FF), Hangul (U+A000-DFFF),
-- Chinese (U+4000-9FFF).
local function Scan(text)
	if text:find("[\208-\211][\128-\191]") then return "russian" end
	if text:find("[\234-\237][\128-\191][\128-\191]") then return "korean" end
	if text:find("[\228-\233][\128-\191][\128-\191]") then return "chinese" end
	return false
end

-- The alphabet a text needs beyond the Latin one, or nil.
function Theme.Alphabet(text)
	if type(text) ~= "string" then return nil end
	local ok, found = pcall(Scan, text)
	return ok and found or nil
end

-- The file to draw a text with: the client's own face, or the one that has
-- the text's letters.
function Theme.FaceFile(display, text)
	local client = ClientAlphabet()
	local wanted = Theme.Alphabet(text)
	if wanted == "chinese" then wanted = client == "traditionalchinese" and client or "simplifiedchinese" end
	local faces = Theme.FACES[display and "display" or "plain"]
	if wanted == nil or wanted == client then
		if not display and type(STANDARD_TEXT_FONT) == "string" and STANDARD_TEXT_FONT ~= "" then return STANDARD_TEXT_FONT end
		return faces[client]
	end
	return faces[wanted]
end

-- Draws the text with its face now, if it changed.
function Theme.FitFace(region, text)
	local face = region.kbsFace
	if not face then return false end
	local file = Theme.FaceFile(face.display, text)
	if region.kbsFaceSet == file .. "|" .. face.size .. "|" .. face.flags then return true end
	local called, ok = pcall(region.SetFont, region, file, face.size, face.flags)
	if not (called and ok) then
		-- A file the client refused: its own face, as before 1.0.10.
		file = Theme.FaceFile(face.display, nil)
		called, ok = pcall(region.SetFont, region, file, face.size, face.flags)
	end
	region.kbsFaceSet = called and ok and (file .. "|" .. face.size .. "|" .. face.flags) or nil
	return region.kbsFaceSet ~= nil
end

-- A text's face at a size (display: Morpheus), kept on the text: whenever
-- its text changes, the face follows the letters it holds. False when the
-- client takes no file.
function Theme.Face(region, size, display, flags)
	region.kbsFace = { size = size or 12, display = display and true or false, flags = flags or "" }
	if not region.kbsFaceHooked then
		region.kbsFaceHooked = true
		local SetText = region.SetText
		region.SetText = function(self, text, ...)
			Theme.FitFace(self, text)
			return SetText(self, text, ...)
		end
	end
	return Theme.FitFace(region, region:GetText())
end

local WHITE = "Interface\\Buttons\\WHITE8X8"
local TOOLTIP_BORDER = "Interface\\Tooltips\\UI-Tooltip-Border"
local PARCHMENT = "Interface\\QuestFrame\\QuestBG"
local HIGHLIGHT = "Interface\\QuestFrame\\UI-QuestTitleHighlight"

local function Color(name)
	return unpack(Theme.COLORS[name])
end
Theme.Color = Color

-- Asked once per atlas: the client's art does not change during a session,
-- and every icon of every row asks.
local atlasKnown = {}
function Theme.HasAtlas(name)
	if name == nil then return false end
	local known = atlasKnown[name]
	if known ~= nil then return known end
	if not (C_Texture and Util.Fn(C_Texture.GetAtlasInfo)) then return false end
	local ok, info = pcall(C_Texture.GetAtlasInfo, name)
	known = ok and type(info) == "table"
	atlasKnown[name] = known
	return known
end

-- A frame from the first template the client knows, with the name of the
-- template that worked.
function Theme.TryCreate(kind, name, parent, templates)
	for _, template in ipairs(templates) do
		local ok, frame = pcall(CreateFrame, kind, name, parent, template)
		if ok and frame then return frame, template end
	end
	local frame = CreateFrame(kind, name, parent, "BackdropTemplate")
	return frame, nil
end

--------------------------------------------------------------------------------
-- Panels
--------------------------------------------------------------------------------

-- A leather panel: flat fill with the tooltip border tinted brown, and the
-- quest parchment laid over it at low alpha for the paper grain.
function Theme.Panel(frame, edge, inset, fill, border)
	if not frame.SetBackdrop then return frame end
	frame:SetBackdrop({
		bgFile = WHITE, edgeFile = TOOLTIP_BORDER, tile = true, tileSize = 16,
		edgeSize = edge or 14, insets = { left = inset or 4, right = inset or 4, top = inset or 4, bottom = inset or 4 },
	})
	frame:SetBackdropColor(unpack(fill or Theme.COLORS.leather))
	frame:SetBackdropBorderColor(unpack(border or Theme.COLORS.leatherBorder))
	return frame
end

function Theme.Parchment(frame, alpha)
	local texture = frame:CreateTexture(nil, "BACKGROUND", nil, -2)
	texture:SetPoint("TOPLEFT", 3, -3)
	texture:SetPoint("BOTTOMRIGHT", -3, 3)
	texture:SetTexture(PARCHMENT)
	texture:SetTexCoord(0, 1, 0, 1)
	texture:SetVertexColor(1, 0.95, 0.83)
	texture:SetAlpha(alpha or 0.16)
	return texture
end

-- A 1 px bronze hairline.
function Theme.Rule(parent, alpha)
	local line = parent:CreateTexture(nil, "ARTWORK")
	line:SetColorTexture(Theme.COLORS.bronze[1], Theme.COLORS.bronze[2], Theme.COLORS.bronze[3], alpha or 0.5)
	line:SetHeight(1)
	return line
end

-- A gold title with a hairline on each side.
function Theme.Divider(parent, text, width)
	local holder = CreateFrame("Frame", nil, parent)
	holder:SetSize(width or 200, 16)
	local label = holder:CreateFontString(nil, "OVERLAY", "GameFontNormal")
	label:SetPoint("CENTER")
	label:SetText(text)
	label:SetTextColor(Color("title"))
	local left = holder:CreateTexture(nil, "ARTWORK")
	left:SetColorTexture(0.54, 0.39, 0.17, 0.72)
	left:SetHeight(1)
	left:SetPoint("LEFT", holder, "LEFT", 0, 0)
	left:SetPoint("RIGHT", label, "LEFT", -8, 0)
	local right = holder:CreateTexture(nil, "ARTWORK")
	right:SetColorTexture(0.54, 0.39, 0.17, 0.72)
	right:SetHeight(1)
	right:SetPoint("RIGHT", holder, "RIGHT", 0, 0)
	right:SetPoint("LEFT", label, "RIGHT", 8, 0)
	holder.label = label
	return holder
end

function Theme.Highlight(frame)
	local highlight = frame:CreateTexture(nil, "HIGHLIGHT")
	highlight:SetAllPoints()
	highlight:SetTexture(HIGHLIGHT)
	highlight:SetBlendMode("ADD")
	highlight:SetAlpha(0.6)
	return highlight
end

--------------------------------------------------------------------------------
-- Buttons
--------------------------------------------------------------------------------

-- The dark button: tooltip border, near-black fill, gold text; lit when
-- selected.
function Theme.DarkButton(parent, text, width, height)
	local button = CreateFrame("Button", nil, parent, "BackdropTemplate")
	button:SetSize(width or 90, height or 22)
	Theme.Panel(button, 12, 4, Theme.COLORS.buttonBg, Theme.COLORS.buttonBorder)
	local label = button:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
	label:SetPoint("CENTER", 0, 0)
	label:SetText(text)
	label:SetTextColor(1, 0.82, 0.27)
	button.label = label
	Theme.Highlight(button)
	function button:SetSelected(selected)
		self.selected = selected
		local r, g, b = Color("lit")
		local textR, textG, textB = 1, 0.82, 0.27
		if self.accent then
			r, g, b = self.accent[1], self.accent[2], self.accent[3]
			textR, textG, textB = r, g, b
		end
		if selected then
			self:SetBackdropBorderColor(r, g, b)
			self.label:SetTextColor(1, 1, 1)
		else
			self:SetBackdropBorderColor(unpack(Theme.COLORS.buttonBorder))
			self.label:SetTextColor(textR, textG, textB)
		end
	end
	-- A colour of its own, for a button that is not one of a kind.
	function button:SetAccent(color)
		self.accent = color
		self:SetSelected(self.selected)
	end
	function button:SetLabel(value)
		self.label:SetText(value)
	end
	return button
end

-- A row of dark buttons where one is selected at a time.
function Theme.ButtonGroup(parent, options, width, onSelect)
	local group = { buttons = {}, value = nil }
	local previous
	for _, option in ipairs(options) do
		local button = Theme.DarkButton(parent, option.text, option.width or width)
		button.value = option.value
		if previous then
			button:SetPoint("LEFT", previous, "RIGHT", 4, 0)
		end
		button:SetScript("OnClick", function()
			if group.disabled then return end
			group:Select(option.value)
			if onSelect then onSelect(option.value) end
		end)
		group.buttons[#group.buttons + 1] = button
		previous = button
	end
	function group:Select(value)
		self.value = value
		for _, button in ipairs(self.buttons) do
			button:SetSelected(button.value == value)
		end
	end
	-- Greyed and deaf while what it chooses does not apply to what is shown.
	function group:SetEnabled(on)
		self.disabled = not on or nil
		for _, button in ipairs(self.buttons) do
			if button.SetEnabled then button:SetEnabled(on and true or false) end
			button:SetAlpha(on and 1 or 0.4)
		end
	end
	function group:Width()
		local total = 0
		for _, button in ipairs(self.buttons) do total = total + button:GetWidth() + 4 end
		return total - 4
	end
	return group
end

--------------------------------------------------------------------------------
-- Text, icons, colours
--------------------------------------------------------------------------------

function Theme.ClassColor(classFile)
	if type(classFile) ~= "string" then return 0.9, 0.9, 0.9 end
	if C_ClassColor and Util.Fn(C_ClassColor.GetClassColor) then
		local ok, color = pcall(C_ClassColor.GetClassColor, classFile)
		if ok and type(color) == "table" and color.r then return color.r, color.g, color.b end
	end
	local colors = RAID_CLASS_COLORS and RAID_CLASS_COLORS[classFile]
	if type(colors) == "table" and colors.r then return colors.r, colors.g, colors.b end
	return 0.9, 0.9, 0.9
end

function Theme.ClassIcon(texture, classFile)
	if type(classFile) == "string" then
		local atlas = "classicon-" .. classFile:lower()
		if Theme.HasAtlas(atlas) then
			texture:SetTexCoord(0, 1, 0, 1)
			texture:SetAtlas(atlas)
			texture:Show()
			return true
		end
	end
	texture:Hide()
	return false
end

local RACE_ATLAS = {
	Scourge = "undead", NightElf = "nightelf", BloodElf = "bloodelf", Human = "human", Dwarf = "dwarf", Gnome = "gnome",
	Draenei = "draenei", Worgen = "worgen", Orc = "orc", Tauren = "tauren", Troll = "troll", Goblin = "goblin",
}

function Theme.RaceIcon(texture, raceFile, sex)
	local race = type(raceFile) == "string" and RACE_ATLAS[raceFile] or nil
	if race then
		-- A woman's face when the sex is known (3, as the client numbers it).
		local atlas = "raceicon-" .. race .. (sex == 3 and "-female" or "-male")
		if sex == 3 and not Theme.HasAtlas(atlas) then atlas = "raceicon-" .. race .. "-male" end
		if Theme.HasAtlas(atlas) then
			texture:SetTexCoord(0, 1, 0, 1)
			texture:SetAtlas(atlas)
			texture:Show()
			return true
		end
	end
	texture:Hide()
	return false
end

-- The big number of the header, in the game's display face.
function Theme.DisplayFont(fontString, size)
	if not Theme.Face(fontString, size or 24, true) then
		fontString:SetFontObject(GameFontNormalHuge or GameFontNormalLarge)
	end
	fontString:SetShadowColor(0, 0, 0, 1)
	fontString:SetShadowOffset(1, -1)
	return fontString
end

-- Numbers read better aligned on the right; the K/D keeps one decimal.
function Theme.Number(value)
	if type(value) ~= "number" then return "" end
	return ("%d"):format(value)
end

function Theme.Ratio(value)
	if type(value) ~= "number" then return "" end
	if value >= 100 then return ("%d"):format(value) end
	return ("%.1f"):format(value)
end

-- The next local midnight after an instant: a time written "today" (its
-- hour alone) is written with its day from then.
function Theme.NextMidnight(now)
	local format = Util.Fn(date)
	local parts = format and format("*t", now)
	if type(parts) ~= "table" then return nil end
	if Util.Fn(time) then
		local at = time({ year = parts.year, month = parts.month, day = parts.day + 1, hour = 0, min = 0, sec = 0 })
		if type(at) == "number" and at > now then return at end
	end
	return now + 86400 - ((parts.hour or 0) * 3600 + (parts.min or 0) * 60 + (parts.sec or 0))
end

-- A time that reads differently from the next midnight on: the board is
-- drawn again then (UI.Due).
function Theme.DueAtMidnight()
	local UI = ns.UI
	if UI and Util.Fn(UI.Due) then UI.Due(Theme.NextMidnight(Util.Now())) end
end

-- The hour alone today, the day and the hour another day.
function Theme.Time(t)
	if type(t) ~= "number" then return "" end
	local format = Util.Fn(date)
	if not format then return tostring(t) end
	Theme.DueAtMidnight()
	local today = format("%Y-%m-%d", Util.Now())
	if format("%Y-%m-%d", t) == today then return format("%H:%M", t) end
	return format("%d/%m %H:%M", t)
end

-- A day as the board writes it, and a day with its name and the time:
-- "Wednesday 11/11 at 04:59", in the client's language and the player's
-- local time. The weekly reset is a server instant; said this way it reads
-- the same for everyone in the guild's time zone.
local WEEKDAYS = { "SUNDAY", "MONDAY", "TUESDAY", "WEDNESDAY", "THURSDAY", "FRIDAY", "SATURDAY" }

function Theme.Day(t)
	local format = Util.Fn(date)
	if type(t) ~= "number" or not format then return "" end
	return format("%d/%m", t)
end

function Theme.DayTime(t)
	local format = Util.Fn(date)
	if type(t) ~= "number" or not format then return "" end
	local name = _G["WEEKDAY_" .. tostring(WEEKDAYS[(tonumber(format("%w", t)) or 0) + 1])]
	if type(name) ~= "string" or name == "" then name = format("%A", t) end
	if L.DATE_WEEKDAY_LOWER == "1" then name = name:lower() end
	return L.DATE_DAY_TIME:format(name, format("%d/%m", t), format("%H:%M", t))
end

function Theme.ZoneName(mapID)
	if type(mapID) ~= "number" or not (C_Map and Util.Fn(C_Map.GetMapInfo)) then return nil end
	local ok, info = pcall(C_Map.GetMapInfo, mapID)
	if ok and type(info) == "table" and type(info.name) == "string" then return info.name end
	return nil
end

--------------------------------------------------------------------------------
-- Tooltips
--------------------------------------------------------------------------------

-- On the right of its owner, unless another anchor is given.
function Theme.TooltipStart(owner, title, anchor)
	if not GameTooltip then return false end
	GameTooltip:SetOwner(owner, anchor or "ANCHOR_RIGHT")
	GameTooltip:ClearLines()
	GameTooltip:AddLine(title, Color("gold"))
	return true
end

function Theme.TooltipLine(text, r, g, b)
	if not GameTooltip then return end
	GameTooltip:AddLine(text, r or 0.8, g or 0.8, b or 0.8, true)
end

-- The right side in sand unless a colour is given for it too.
function Theme.TooltipDouble(left, right, r, g, b, rr, rg, rb)
	if not GameTooltip then return end
	GameTooltip:AddDoubleLine(left, right, r or 0.8, g or 0.8, b or 0.8, rr or 0.93, rg or 0.84, rb or 0.66)
end

function Theme.TooltipShow()
	if GameTooltip then GameTooltip:Show() end
end

function Theme.TooltipHide()
	if GameTooltip then GameTooltip:Hide() end
end

-- A tooltip on hover: a title and a line under it, each a text or a
-- function of the region that gives one when the mouse comes.
function Theme.Tip(region, title, text)
	region:SetScript("OnEnter", function(self)
		local name = type(title) == "function" and title(self) or title
		if name and Theme.TooltipStart(self, name) then
			local line = type(text) == "function" and text(self) or text
			if line then Theme.TooltipLine(line) end
			Theme.TooltipShow()
		end
	end)
	region:SetScript("OnLeave", function() Theme.TooltipHide() end)
end
