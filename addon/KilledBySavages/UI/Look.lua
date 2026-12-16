local _, ns = ...

--------------------------------------------------------------------------------
-- The Savages look of the board (1.0.7)
--
-- The design session's "La Meute", as the guild validated it: a plain dark
-- board, a rail on the left with the guild's logo and one icon per tab, a
-- header where the count of the period leads, lists where one column leads
-- (the one sorted on, lighter and larger), faces in a thin ring, and a card
-- ("fiche") docked on the board's right for the player, the character, the
-- enemy or the bounty chosen. Spec: dist/design/ui/animations/animations.md;
-- sizes, colours and texts: the simulation (dist/design/ui/tools/sim-app.js,
-- sim.css).
--
-- Here: which look the board has, the colours, the art (every texture path
-- in Look.ART), the pieces the shell and the tabs are made of in this look,
-- and the card. Classic, the look of 1.0.6, is the Theme's, left as it was.
-- Buttons and edit boxes only: no dropdown, no menu (Forever).
--------------------------------------------------------------------------------

local Util = ns.Util
local Theme = ns.Theme
local L = ns.L

local Look = ns.Look or {}
ns.Look = Look

--------------------------------------------------------------------------------
-- Which look
--------------------------------------------------------------------------------

-- The look chosen in the Options: Savages by default in the guild Savages.
function Look.Wanted()
	local prefs = ns.Prefs
	return prefs ~= nil and prefs.Get("look") == "savages"
end

-- The look the board was built with. It is read once, when the board is
-- built: a look chosen afterwards waits for a reload of the interface.
function Look.Active()
	if Look.built ~= nil then return Look.built end
	return Look.Wanted()
end

function Look.Freeze()
	if Look.built == nil then Look.built = Look.Wanted() end
	return Look.built
end

-- The look chosen is not the board's: a reload would change it.
function Look.ReloadNeeded()
	return Look.built ~= nil and Look.built ~= Look.Wanted()
end

-- The interface reloads; false when the client has no way to.
function Look.Reload()
	if type(C_UI) == "table" and Util.Fn(C_UI.Reload) then
		return (pcall(C_UI.Reload))
	end
	if Util.Fn(ReloadUI) then return (pcall(ReloadUI)) end
	return false
end

--------------------------------------------------------------------------------
-- Colours and art
--------------------------------------------------------------------------------

local function Hex(hex, alpha)
	return { tonumber(hex:sub(1, 2), 16) / 255, tonumber(hex:sub(3, 4), 16) / 255, tonumber(hex:sub(5, 6), 16) / 255, alpha or 1 }
end

-- The simulation's palette (sim.css).
Look.C = {
	bone = Hex("EFE4CC"), sand = Hex("C9B796"), muted = Hex("958467"), gold = Hex("DDBB6E"), blood = Hex("E06A66"),
	teal = Hex("85CCB3"), sec = Hex("B3A182"), label = Hex("E3D4B4"), late = Hex("E8A05C"), title = Hex("FFD100"),
	placeholder = Hex("8B8170"), white = { 1, 1, 1, 1 }, warn = { 1, 0.55, 0.15, 1 }, ink = Hex("120804"),
	ring = Hex("CBBD9F"),
	bgTop = Hex("18130F"), bgBottom = Hex("120F0C"),
	line = Hex("D8C7A3", 0.13), lineStrong = Hex("D8C7A3", 0.18), field = Hex("D8C7A3", 0.28), seg = Hex("D8C7A3", 0.24),
	button = Hex("D8C7A3", 0.36), buttonMain = Hex("D8C7A3", 0.55),
	redTop = Hex("6E171D"), redBottom = Hex("4E0F14"), mainTop = Hex("7A1A20"), mainBottom = Hex("4A0E12"),
	brownTop = Hex("3A2416"), brownBottom = Hex("24160D"), badge = Hex("9B1B24"),
	railOn = Hex("78141C", 0.85), railMid = Hex("78141C", 0.25), railOff = Hex("78141C", 0),
	rowOn = Hex("8C161E", 0.55), rowFade = Hex("8C161E", 0.16), stripe = Hex("FFEBC8", 0.022), hover = Hex("FFEBC8", 0.055),
	-- The viewer's own row: the chosen row's red, under half as strong.
	rowMine = Hex("8C161E", 0.24), rowMineFade = Hex("8C161E", 0.07),
	msFrom = Hex("8C1A22"), msTo = Hex("C94A4F"), msBack = Hex("D8C7A3", 0.16),
}

local MEDIA = "Interface\\AddOns\\KilledBySavages\\Media\\Look\\"

-- Every texture of the look, in one table. The addon's own files are in
-- Media\Look (from the design session's TGA, dist\design\ui\tga); game is
-- what the client itself has, each atlas checked before use.
Look.ART = {
	logo = "Interface\\AddOns\\KilledBySavages\\Media\\Logo",
	circle = MEDIA .. "circle-mask",
	boneRing = MEDIA .. "bone-ring",
	slashes = MEDIA .. "slashes",
	talk = MEDIA .. "icon-talk",
	medals = { MEDIA .. "medal-gold", MEDIA .. "medal-silver", MEDIA .. "medal-bronze" },
	-- The chevron of a rank to give, in the lists of both looks (ListView).
	rankUp = MEDIA .. "rank-up",
	icons = {
		players = MEDIA .. "icon-players", characters = MEDIA .. "icon-characters", guild = MEDIA .. "icon-guild",
		hunt = MEDIA .. "icon-hunt", bounties = MEDIA .. "icon-primes", me = MEDIA .. "icon-me", news = MEDIA .. "icon-news",
		options = MEDIA .. "icon-options",
	},
	game = {
		white = "Interface\\Buttons\\WHITE8X8",
		search = "Interface\\Common\\UI-Searchbox-Icon",
		searchAtlas = "common-search-magnifyingglass",
		skull = "UI-HUD-UnitFrame-Target-HighLevelTarget_Icon",
		roles = {
			T = { "roleicon-tiny-tank", "groupfinder-icon-role-large-tank" },
			H = { "roleicon-tiny-healer", "groupfinder-icon-role-large-heal" },
			D = { "roleicon-tiny-dps", "groupfinder-icon-role-large-dps" },
		},
		stars = { "auctionhouse-icon-favorite", "PetJournal-FavoritesIcon" },
	},
}
local ART = Look.ART
local WHITE = ART.game.white

local function Rgb(color)
	if type(color) == "string" then color = Look.C[color] or Look.C.bone end
	return color[1], color[2], color[3], color[4] or 1
end
Look.Rgb = Rgb

-- A colour as the client writes it inside a text: |cffRRGGBB.
function Look.Code(color)
	local r, g, b = Rgb(color)
	return ("|cff%02x%02x%02x"):format(r * 255 + 0.5, g * 255 + 0.5, b * 255 + 0.5)
end

--------------------------------------------------------------------------------
-- Text
--------------------------------------------------------------------------------

-- The game's face at a size, or Morpheus for the display texts, with the
-- one pixel shadow every text of the board has. The face follows the
-- letters of the text (Theme.Face): a Cyrillic name gets the Cyrillic file.
function Look.Font(region, size, display)
	local ok = Theme.Face(region, size or 12, display)
	if not ok and region.SetFontObject then
		region:SetFontObject((size or 12) >= 14 and "GameFontNormalLarge" or "GameFontHighlightSmall")
	end
	if region.SetShadowColor then
		region:SetShadowColor(0, 0, 0, 0.95)
		region:SetShadowOffset(1, -1)
	end
	return region
end

function Look.Text(parent, size, color, display, layer)
	local text = parent:CreateFontString(nil, layer or "OVERLAY")
	Look.Font(text, size, display)
	text:SetTextColor(Rgb(color or "bone"))
	text:SetJustifyH("LEFT")
	text:SetWordWrap(false)
	return text
end

-- A text that stops at a width: shorter, it takes the room it needs.
function Look.Fit(text, value, width)
	text:SetWidth(0)
	text:SetText(value or "")
	local wide = text.GetStringWidth and text:GetStringWidth()
	if type(wide) == "number" and width and wide > width then text:SetWidth(width) end
end

--------------------------------------------------------------------------------
-- Surfaces
--------------------------------------------------------------------------------

-- A gradient on a texture, from the bottom (or the left) colour to the top
-- (or the right) one; a flat colour where the client cannot.
function Look.Gradient(texture, orientation, from, to)
	texture:SetColorTexture(1, 1, 1, 1)
	if Util.Fn(CreateColor) and Util.Fn(texture.SetGradient) then
		local ok = pcall(texture.SetGradient, texture, orientation, CreateColor(Rgb(from)), CreateColor(Rgb(to)))
		if ok then return texture end
	end
	texture:SetColorTexture(Rgb(from))
	return texture
end

-- A fill and a one pixel border, on a frame made with BackdropTemplate.
function Look.Box(frame, fill, border)
	if not frame.SetBackdrop then return frame end
	frame:SetBackdrop({ bgFile = WHITE, edgeFile = WHITE, tile = false, edgeSize = 1, insets = { left = 1, right = 1, top = 1, bottom = 1 } })
	frame:SetBackdropColor(Rgb(fill or { 0, 0, 0, 0 }))
	frame:SetBackdropBorderColor(Rgb(border or "line"))
	return frame
end

-- A one pixel line.
function Look.Line(parent, color, layer)
	local line = parent:CreateTexture(nil, layer or "ARTWORK")
	line:SetColorTexture(Rgb(color or "lineStrong"))
	line:SetHeight(1)
	return line
end

-- The board's plain background: brown almost black, a light gradient.
function Look.Background(texture)
	return Look.Gradient(texture, "VERTICAL", "bgBottom", "bgTop")
end

-- The client's bronze frame with its title bar, as the Classic board has
-- it, or a plain border; the plain background inside.
function Look.Frame(frame)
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
		frame:SetBackdrop({ edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Gold-Border", tile = true, tileSize = 32, edgeSize = 32,
			insets = { left = 11, right = 12, top = 12, bottom = 11 } })
	end
	local back = frame:CreateTexture(nil, "BACKGROUND")
	back:SetPoint("TOPLEFT", 6, -21)
	back:SetPoint("BOTTOMRIGHT", -2, 3)
	Look.Background(back)
	frame.back = back
	return frame
end

-- A dialog over the board: the plain background in a thin border.
function Look.Dialog(frame)
	Look.Box(frame, "bgBottom", "button")
	local back = frame:CreateTexture(nil, "BACKGROUND", nil, 1)
	back:SetPoint("TOPLEFT", 1, -1)
	back:SetPoint("BOTTOMRIGHT", -1, 1)
	Look.Background(back)
	return frame
end

--------------------------------------------------------------------------------
-- Buttons
--------------------------------------------------------------------------------

-- The board's button: dark brown with gold text, red with bone text for
-- the one main action of a place ("main"), red and bone once chosen.
-- height 24 or more is the big one. A width of nil fits the text.
function Look.Button(parent, text, width, height, style)
	local button = CreateFrame("Button", nil, parent, "BackdropTemplate")
	height = height or 22
	button.style = style
	local back = button:CreateTexture(nil, "BACKGROUND")
	back:SetPoint("TOPLEFT", 1, -1)
	back:SetPoint("BOTTOMRIGHT", -1, 1)
	button.back = back
	if button.SetBackdrop then button:SetBackdrop({ edgeFile = WHITE, edgeSize = 1 }) end
	local label = Look.Text(button, height >= 24 and 11 or 10, style == "main" and "bone" or "gold")
	label:SetPoint("CENTER", 0, 0)
	label:SetJustifyH("CENTER")
	label:SetText(text or "")
	button.label = label
	local light = button:CreateTexture(nil, "HIGHLIGHT")
	light:SetPoint("TOPLEFT", 1, -1)
	light:SetPoint("BOTTOMRIGHT", -1, 1)
	light:SetColorTexture(1, 0.92, 0.78, 0.08)
	function button:Paint()
		local on = self.selected
		if self.style == "main" or on then
			Look.Gradient(self.back, "VERTICAL", on and "redBottom" or "mainBottom", on and "redTop" or "mainTop")
			if self.SetBackdropBorderColor then self:SetBackdropBorderColor(Rgb(on and "bone" or "buttonMain")) end
			self.label:SetTextColor(Rgb("bone"))
		else
			Look.Gradient(self.back, "VERTICAL", "brownBottom", "brownTop")
			if self.SetBackdropBorderColor then self:SetBackdropBorderColor(Rgb("button")) end
			self.label:SetTextColor(Rgb(self.accent or "gold"))
		end
		self:SetAlpha(self.resting and 0.45 or 1)
	end
	function button:SetSelected(on)
		self.selected = on and true or false
		self:Paint()
	end
	-- A colour of its own for the text, for a button that is not one of a kind.
	function button:SetAccent(color)
		self.accent = color
		self:Paint()
	end
	function button:SetLabel(value)
		self.label:SetText(value or "")
		if self.fits then self:Fit() end
	end
	-- A button that cannot act here and now: dimmed, and its click does nothing.
	function button:SetResting(resting)
		self.resting = resting and true or false
		self:Paint()
	end
	function button:Fit()
		local wide = self.label.GetStringWidth and self.label:GetStringWidth()
		self:SetWidth(math.max(self.least or 0, math.ceil((type(wide) == "number" and wide or 40) + (height >= 24 and 28 or 20))))
	end
	button:SetHeight(height)
	if width then
		button:SetWidth(width)
	else
		button.fits = true
		button:Fit()
	end
	button:Paint()
	return button
end

-- A row of buttons in one box where one is chosen at a time; the period and
-- zone filters, the views of a tab. items: { value, text, width? }. big: 24
-- high, 12 px text. Same use as Theme.ButtonGroup: buttons, Select, value.
function Look.Seg(parent, items, onSelect, big)
	local group = { buttons = {}, value = nil }
	local height = big and 24 or 20
	local holder = CreateFrame("Frame", nil, parent, "BackdropTemplate")
	Look.Box(holder, { 0, 0, 0, 0.25 }, "seg")
	group.frame = holder
	local x = 1
	for index, item in ipairs(items) do
		local button = CreateFrame("Button", nil, holder)
		local label = Look.Text(button, big and 12 or 10, "muted")
		label:SetPoint("CENTER", 0, 0)
		label:SetJustifyH("CENTER")
		label:SetText(item.text or "")
		local wide = label.GetStringWidth and label:GetStringWidth()
		local width = item.width or math.ceil((type(wide) == "number" and wide or 40) + (big and 28 or 20))
		button:SetSize(width, height - 2)
		button:SetPoint("TOPLEFT", holder, "TOPLEFT", x, -1)
		local back = button:CreateTexture(nil, "BACKGROUND")
		back:SetAllPoints()
		Look.Gradient(back, "VERTICAL", "redBottom", "redTop")
		back:Hide()
		local light = button:CreateTexture(nil, "HIGHLIGHT")
		light:SetAllPoints()
		light:SetColorTexture(1, 0.92, 0.78, 0.04)
		button.back, button.label, button.value = back, label, item.value
		function button:SetSelected(on)
			self.selected = on and true or false
			if on then self.back:Show() else self.back:Hide() end
			self.label:SetTextColor(Rgb(on and "bone" or "muted"))
		end
		function button:SetLabel(value) self.label:SetText(value or "") end
		button:SetScript("OnClick", function()
			if group.disabled then return end
			group:Select(item.value)
			if onSelect then onSelect(item.value) end
		end)
		button:SetSelected(false)
		group.buttons[index] = button
		x = x + width
		if index < #items then
			local divider = holder:CreateTexture(nil, "ARTWORK")
			divider:SetColorTexture(0.847, 0.78, 0.64, 0.16)
			divider:SetSize(1, height - 2)
			divider:SetPoint("TOPLEFT", holder, "TOPLEFT", x, -1)
			x = x + 1
		end
	end
	holder:SetSize(x + 1, height)
	function group:Select(value)
		self.value = value
		for _, button in ipairs(self.buttons) do button:SetSelected(button.value == value) end
	end
	-- Greyed and deaf while what it chooses does not apply to what is shown.
	function group:SetEnabled(on)
		self.disabled = not on or nil
		holder:SetAlpha(on and 1 or 0.4)
		for _, button in ipairs(self.buttons) do
			if button.SetEnabled then button:SetEnabled(on and true or false) end
		end
	end
	function group:Width() return x + 1 end
	return group
end

--------------------------------------------------------------------------------
-- Fields
--------------------------------------------------------------------------------

-- A greyed text inside an empty field that does not have the keyboard.
local function Placeholder(box, text)
	local hint = Look.Text(box, 11, "placeholder")
	hint:SetPoint("LEFT", box.inset or 8, 0)
	hint:SetPoint("RIGHT", -6, 0)
	hint:SetText(text or "")
	box.placeholder = hint
	function box:UpdatePlaceholder()
		local empty = (self:GetText() or "") == ""
		if empty and not self:HasFocus() and (self.placeholder:GetText() or "") ~= "" then self.placeholder:Show() else self.placeholder:Hide() end
	end
end

-- The board's edit box: dark, a thin border, white text. Its scripts are
-- its own: what the caller wants on a change goes in box.onText, on Enter
-- in box.onEnter.
function Look.Input(parent, width, height, letters, numeric, placeholder)
	local box = CreateFrame("EditBox", nil, parent, "BackdropTemplate")
	box:SetSize(width, height or 22)
	box:SetAutoFocus(false)
	-- A font first: an edit box without one refuses its text.
	if box.SetFontObject then box:SetFontObject("GameFontHighlightSmall") end
	Look.Font(box, (height or 22) >= 24 and 12 or 11)
	box:SetTextColor(1, 1, 1, 1)
	if letters then box:SetMaxLetters(letters) end
	box.inset = numeric and 4 or 8
	if box.SetTextInsets then box:SetTextInsets(box.inset, box.inset, 0, 0) end
	if numeric then
		if box.SetNumeric then box:SetNumeric(true) end
		if box.SetJustifyH then box:SetJustifyH("CENTER") end
	end
	Look.Box(box, { 0, 0, 0, 0.45 }, "field")
	Placeholder(box, placeholder)
	if numeric then box.placeholder:SetJustifyH("CENTER") end
	box:SetScript("OnEnterPressed", function(self)
		if self.onEnter then self.onEnter(self) end
		self:ClearFocus()
	end)
	box:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
	box:SetScript("OnEditFocusGained", function(self) self:UpdatePlaceholder() end)
	box:SetScript("OnEditFocusLost", function(self) self:UpdatePlaceholder() end)
	box:SetScript("OnTextChanged", function(self, userInput)
		self:UpdatePlaceholder()
		if self.onText then self.onText(self, userInput) end
	end)
	box:UpdatePlaceholder()
	return box
end

-- The search box of a toolbar: the field with a magnifier on its left.
function Look.Search(parent, width, placeholder)
	local box = Look.Input(parent, width, 22, 24, false, placeholder)
	box.inset = 24
	if box.SetTextInsets then box:SetTextInsets(24, 8, 0, 0) end
	box.placeholder:SetPoint("LEFT", 24, 0)
	local glass = box:CreateTexture(nil, "OVERLAY")
	glass:SetSize(13, 13)
	glass:SetPoint("LEFT", 7, 0)
	-- The client's magnifier: its atlas when it has one, else the file the
	-- game's own search box has always used.
	if Theme.HasAtlas(ART.game.searchAtlas) then
		glass:SetAtlas(ART.game.searchAtlas)
	else
		glass:SetTexture(ART.game.search)
	end
	glass:SetVertexColor(0.55, 0.53, 0.5, 1)
	box.glass = glass
	return box
end

-- The game's checkbox, its label in the board's type, and the one line of
-- help under it when there is one. get() says whether it is ticked.
function Look.Check(parent, label, hint, get, set)
	local box = Theme.TryCreate("CheckButton", nil, parent, { "UICheckButtonTemplate", "InterfaceOptionsCheckButtonTemplate" })
	box:SetSize(24, 24)
	local text = Look.Text(box, 12, "bone")
	text:SetPoint("LEFT", box, "RIGHT", 4, 0)
	text:SetText(label or "")
	box.label = text
	if hint and hint ~= "" then
		local help = Look.Text(box, 10, "muted")
		help:SetPoint("TOPLEFT", text, "BOTTOMLEFT", 0, -3)
		help:SetText(hint)
		box.hint = help
	end
	box.get = get
	if set then box:SetScript("OnClick", function(self) set(self:GetChecked() and true or false) end) end
	return box
end

-- A section title: Morpheus in gold and a hairline that fades to its right.
function Look.Section(parent, text, size)
	local holder = CreateFrame("Frame", nil, parent)
	holder:SetHeight(20)
	local label = Look.Text(holder, size or 15, "gold", true)
	label:SetPoint("LEFT", 0, 0)
	label:SetText(text or "")
	local line = holder:CreateTexture(nil, "ARTWORK")
	line:SetHeight(1)
	line:SetPoint("LEFT", label, "RIGHT", 12, 0)
	line:SetPoint("RIGHT", holder, "RIGHT", 0, 0)
	Look.Gradient(line, "HORIZONTAL", { 0.847, 0.78, 0.64, 0.32 }, { 0.847, 0.78, 0.64, 0 })
	holder.label, holder.line = label, line
	function holder:SetLabel(value) self.label:SetText(value or "") end
	return holder
end

--------------------------------------------------------------------------------
-- Faces, crests, medals, toggles
--------------------------------------------------------------------------------

local RACE_ATLAS = {
	Human = { "human" }, Dwarf = { "dwarf" }, NightElf = { "nightelf" }, Gnome = { "gnome" }, Draenei = { "draenei" },
	Worgen = { "worgen" }, Orc = { "orc" }, Scourge = { "scourge", "undead" }, Tauren = { "tauren" }, Troll = { "troll" },
	BloodElf = { "bloodelf" }, Goblin = { "goblin" },
}
local faceAtlas = {}

-- The race portrait of the client for a race and a sex: the large one, else
-- the small one, else the other sex's. Asked once per pair.
function Look.FaceAtlas(race, sex)
	local key = tostring(race) .. "/" .. tostring(sex)
	local known = faceAtlas[key]
	if known ~= nil then return known or nil end
	local found = false
	local names = RACE_ATLAS[race]
	if names then
		local word = sex == 3 and "female" or "male"
		for _, which in ipairs({ word, word == "male" and "female" or "male" }) do
			for _, prefix in ipairs({ "raceicon128-", "raceicon-" }) do
				for _, name in ipairs(names) do
					local atlas = prefix .. name .. "-" .. which
					if not found and Theme.HasAtlas(atlas) then found = atlas end
				end
			end
		end
	end
	faceAtlas[key] = found
	return found or nil
end

local function Round(texture, parent)
	if not Util.Fn(parent.CreateMaskTexture) then return end
	local ok, mask = pcall(parent.CreateMaskTexture, parent)
	if not ok or type(mask) ~= "table" then return end
	pcall(mask.SetTexture, mask, ART.circle, "CLAMPTOBLACKADDITIVE", "CLAMPTOBLACKADDITIVE")
	mask:SetAllPoints(texture)
	pcall(texture.AddMaskTexture, texture, mask)
end

-- A disc of a colour, from the round mask: rings and badges are discs.
local function Disc(parent, size, color, layer, sub)
	local disc = parent:CreateTexture(nil, layer or "BACKGROUND", nil, sub or 0)
	disc:SetTexture(ART.circle)
	disc:SetVertexColor(Rgb(color))
	disc:SetSize(size, size)
	return disc
end
Look.Disc = Disc

-- A class crest, round, in a black ring.
function Look.Crest(parent, size)
	local crest = CreateFrame("Frame", nil, parent)
	crest:SetSize(size, size)
	local edge = Disc(crest, size + 2, { 0, 0, 0, 1 }, "ARTWORK", 0)
	edge:SetPoint("CENTER")
	local icon = crest:CreateTexture(nil, "ARTWORK", nil, 1)
	icon:SetAllPoints()
	crest.icon, crest.edge = icon, edge
	function crest:Set(class)
		self.class = class
		if Theme.ClassIcon(self.icon, class) then
			self:Show()
			return true
		end
		self:Hide()
		return false
	end
	return crest
end

-- A face: the client's race portrait made round, in a thin ring (sand on
-- black), the class crest at its foot when asked for.
function Look.Face(parent, size, withCrest)
	local face = CreateFrame("Frame", nil, parent)
	face:SetSize(size, size)
	local ring = Disc(face, size + 4, { 0.796, 0.741, 0.624, 0.55 }, "BACKGROUND", 1)
	ring:SetPoint("CENTER")
	local edge = Disc(face, size + 2, { 0, 0, 0, 1 }, "BACKGROUND", 2)
	edge:SetPoint("CENTER")
	local portrait = face:CreateTexture(nil, "ARTWORK")
	portrait:SetAllPoints()
	Round(portrait, face)
	face.portrait, face.ring, face.edge = portrait, ring, edge
	if withCrest then
		local small = math.floor(size * 0.46 + 0.5)
		face.crest = Look.Crest(face, small)
		face.crest:SetPoint("BOTTOMRIGHT", face, "BOTTOMRIGHT", 4, -3)
		face.crest:SetFrameLevel(face:GetFrameLevel() + 2)
	end
	function face:Set(race, sex, class)
		local atlas = Look.FaceAtlas(race, sex)
		self.shows = atlas or "none"
		if atlas then
			self.portrait:SetTexCoord(0, 1, 0, 1)
			self.portrait:SetAtlas(atlas)
		elseif type(class) == "string" and Theme.ClassIcon(self.portrait, class) then
			self.shows = "class"
		else
			self.portrait:SetColorTexture(0.165, 0.114, 0.078, 1)
		end
		self.portrait:Show()
		if self.crest then
			if atlas and type(class) == "string" then self.crest:Set(class) else self.crest:Hide() end
		end
	end
	return face
end

-- The clawed medal of the first three places, on a texture; false past them.
function Look.Medal(texture, rank)
	local path = type(rank) == "number" and ART.medals[rank] or nil
	if path then
		texture:SetTexture(path)
		texture:Show()
		return true
	end
	texture:Hide()
	return false
end

local roleAtlas = {}
local function RoleAtlas(role)
	if roleAtlas[role] ~= nil then return roleAtlas[role] or nil end
	local found = false
	for _, atlas in ipairs(ART.game.roles[role] or {}) do
		if not found and Theme.HasAtlas(atlas) then found = atlas end
	end
	roleAtlas[role] = found
	return found or nil
end
Look.RoleAtlas = RoleAtlas

-- A role as a small icon inside a text, or nothing.
function Look.RoleMark(role)
	local atlas = role and RoleAtlas(role)
	return atlas and ("|A:%s:11:11|a "):format(atlas) or ""
end

-- A toggle of a role: the client's role icon in a small box, lit when
-- chosen; the role's word where the client has no icon for it.
function Look.Toggle(parent, role)
	local button = CreateFrame("Button", nil, parent, "BackdropTemplate")
	button.role = role
	local atlas = RoleAtlas(role)
	if atlas then
		button:SetSize(22, 20)
		local icon = button:CreateTexture(nil, "ARTWORK")
		icon:SetSize(15, 15)
		icon:SetPoint("CENTER")
		icon:SetAtlas(atlas)
		button.icon = icon
	else
		local label = Look.Text(button, 10, "sand")
		label:SetPoint("CENTER")
		label:SetJustifyH("CENTER")
		label:SetText(ns.Filters and ns.Filters.ROLE_TEXT[role] or role)
		button.label = label
		local wide = label.GetStringWidth and label:GetStringWidth()
		button:SetSize(math.max(22, math.ceil((type(wide) == "number" and wide or 20) + 10)), 20)
	end
	local light = button:CreateTexture(nil, "HIGHLIGHT")
	light:SetPoint("TOPLEFT", 1, -1)
	light:SetPoint("BOTTOMRIGHT", -1, 1)
	light:SetColorTexture(1, 0.92, 0.78, 0.08)
	function button:SetSelected(on)
		self.selected = on and true or false
		Look.Box(self, on and { 0.549, 0.086, 0.118, 0.45 } or { 0, 0, 0, 0.35 }, on and "bone" or { 0.847, 0.78, 0.64, 0.3 })
		if self.icon then self.icon:SetAlpha(on and 1 or 0.4) end
		if self.label then self.label:SetTextColor(Rgb(on and "bone" or "muted")) end
		self:SetAlpha(self.resting and 0.35 or 1)
	end
	function button:SetResting(resting)
		self.resting = resting and true or false
		self:SetSelected(self.selected)
	end
	button:SetSelected(false)
	return button
end

-- A count in a red pill, for a tab of the rail.
function Look.Badge(parent)
	local badge = CreateFrame("Frame", nil, parent)
	badge:SetSize(16, 16)
	local edge = badge:CreateTexture(nil, "ARTWORK", nil, 0)
	edge:SetTexture(ART.circle)
	edge:SetVertexColor(0, 0, 0, 1)
	edge:SetPoint("TOPLEFT", -1, 1)
	edge:SetPoint("BOTTOMRIGHT", 1, -1)
	local pill = badge:CreateTexture(nil, "ARTWORK", nil, 1)
	pill:SetTexture(ART.circle)
	pill:SetVertexColor(Rgb("badge"))
	pill:SetAllPoints()
	local text = Look.Text(badge, 10, "bone")
	text:SetPoint("CENTER", 0, 0)
	text:SetJustifyH("CENTER")
	badge.text = text
	badge.count = 0
	function badge:SetCount(count)
		self.count = count or 0
		self.text:SetText(self.count > 9 and "9+" or tostring(self.count))
		self:SetWidth(self.count > 9 and 22 or 16)
		if self.count > 0 then self:Show() else self:Hide() end
	end
	badge:Hide()
	return badge
end

-- A small triangle drawn with lines: the sorted column's arrow.
function Look.Arrow(parent)
	local arrow = CreateFrame("Frame", nil, parent)
	arrow:SetSize(7, 5)
	arrow.lines = {}
	for step, width in ipairs({ 7, 5, 3, 1 }) do
		local line = arrow:CreateTexture(nil, "OVERLAY")
		line:SetColorTexture(Rgb("bone"))
		line:SetSize(width, 1)
		arrow.lines[step] = line
	end
	function arrow:Point(down)
		for step, line in ipairs(self.lines) do
			line:ClearAllPoints()
			line:SetPoint("CENTER", self, "CENTER", 0, down and (2 - step) or (step - 3))
		end
	end
	arrow:Point(true)
	return arrow
end

--------------------------------------------------------------------------------
-- Words
--------------------------------------------------------------------------------

local RACE_KEY = {
	Human = "HUMAN", Dwarf = "DWARF", NightElf = "NIGHTELF", Gnome = "GNOME", Draenei = "DRAENEI", Worgen = "WORGEN",
	Orc = "ORC", Scourge = "UNDEAD", Tauren = "TAUREN", Troll = "TROLL", BloodElf = "BLOODELF", Goblin = "GOBLIN",
}

-- A race's name, as said of a man or a woman.
function Look.RaceName(race, sex)
	local key = RACE_KEY[race]
	if not key then return nil end
	return L["LOOK_RACE_" .. key .. (sex == 3 and "_F" or "_M")]
end

-- A class's name, as said of a man or a woman.
function Look.ClassName(class, sex)
	if type(class) ~= "string" then return nil end
	local female = sex == 3 and _G["LOCALIZED_CLASS_NAMES_FEMALE"]
	if type(female) == "table" and type(female[class]) == "string" then return female[class] end
	return ns.UI and ns.UI.ClassName and ns.UI.ClassName(class) or class
end

-- "Warrior, human" in French order (class first) or "Human Warrior": the class and the race together.
function Look.ClassRace(class, race, sex)
	local className, raceName = Look.ClassName(class, sex), Look.RaceName(race, sex)
	if not raceName then return className end
	if not className then return raceName end
	if L.LOOK_RACE_FIRST == "1" then return raceName .. " " .. className end
	return className .. " " .. raceName:lower()
end

-- What the board writes after an enemy's name: its race, then its class and
-- level in the class's colour.
function Look.EnemyLine(race, class, level, sex)
	local parts = {}
	local raceName = Look.RaceName(race, sex)
	if raceName then parts[#parts + 1] = raceName end
	local className = Look.ClassName(class, sex)
	if className then
		local lvl = type(level) == "number" and level > 0 and (" " .. level) or ""
		local r, g, b = Theme.ClassColor(class)
		parts[#parts + 1] = Look.Code({ r, g, b }) .. className .. lvl .. "|r"
	end
	return table.concat(parts, ", ")
end

-- The colours the game gives a level by how it rates it (QuestDifficultyColors
-- when the client has it), as the kill feed writes them.
local CON = {
	T = { "trivial", 0.50, 0.50, 0.50 }, E = { "standard", 0.25, 0.75, 0.25 }, F = { "difficult", 1.00, 0.82, 0.00 },
	D = { "verydifficult", 1.00, 0.50, 0.25 }, I = { "impossible", 1.00, 0.10, 0.10 },
}
function Look.ConColor(con)
	local spec = CON[con]
	if not spec then return nil end
	local color = type(QuestDifficultyColors) == "table" and QuestDifficultyColors[spec[1]]
	if type(color) == "table" and type(color.r) == "number" and type(color.g) == "number" and type(color.b) == "number" then
		return color.r, color.g, color.b
	end
	return spec[2], spec[3], spec[4]
end

-- A time in a list: the hour today, the day before that.
function Look.ShortTime(t)
	local format = Util.Fn(date)
	if type(t) ~= "number" or not format then return "" end
	Theme.DueAtMidnight()
	if format("%Y-%m-%d", t) == format("%Y-%m-%d", Util.Now()) then return format("%H:%M", t) end
	return format("%d/%m", t)
end

-- "Garance Morvel" into "Garance" and "Morvel"; a single word stays whole.
function Look.SplitName(name)
	name = tostring(name or "?")
	local first, rest = name:match("^(%S+)%s+(.+)$")
	if first then return first, rest end
	return name, nil
end

--------------------------------------------------------------------------------
-- The card ("fiche")
--
-- Docked on the board's right, outside it: the frame of the client with
-- the name in its title bar, and inside, from the top, what the tab says of
-- what was chosen. Filled again at each refresh: Begin, then its pieces in
-- order, then Finish. Every text written is kept in card.written, for the
-- tests and the curious.
--------------------------------------------------------------------------------

local CARD_W, CARD_H = 268, 522
local INNER = 228                 -- the content's width, inside the padding
local LEFT = 12                   -- the content's left, from the scroll child's
local COL_WEEK, COL_ALL = 164, 228   -- the right ends of the two numbers of a table
Look.CARD_W, Look.CARD_H = CARD_W, CARD_H

local Card = {}
Card.__index = Card

local function Take(card, kind, make)
	local pool = card.pools[kind]
	card.used[kind] = (card.used[kind] or 0) + 1
	local item = pool[card.used[kind]]
	if not item then
		item = make(card.child)
		pool[#pool + 1] = item
	end
	item:ClearAllPoints()
	item:Show()
	return item
end

local function Write(card, text, value)
	text:SetText(value or "")
	if value and value ~= "" then card.written[#card.written + 1] = value end
end

local function NewText(child) return Look.Text(child, 11, "bone") end

function Card:Text(value, size, color, display, x, width, wrap)
	local text = Take(self, "text", NewText)
	Look.Font(text, size or 11, display)
	text:SetTextColor(Rgb(color or "bone"))
	text:SetJustifyH("LEFT")
	text:SetWordWrap(wrap and true or false)
	if text.SetSpacing then text:SetSpacing(wrap and 2 or 0) end
	text:SetWidth(width or 0)
	text:SetPoint("TOPLEFT", self.child, "TOPLEFT", LEFT + (x or 0), self.y)
	Write(self, text, value)
	return text
end

local function Height(text, least)
	local height = text.GetStringHeight and text:GetStringHeight()
	return math.max(least or 0, type(height) == "number" and height or least or 12)
end

function Card:Begin(title)
	self.used = {}
	self.written = {}
	for _, pool in pairs(self.pools) do
		for _, item in ipairs(pool) do item:Hide() end
	end
	self.portrait:Hide()
	self.y = -10
	self.titleText:SetText(title or "")
	self.title = title
	if self.scroll.SetVerticalScroll then self.scroll:SetVerticalScroll(0) end
	if title and title ~= "" then self.written[#self.written + 1] = title end
end

-- The big portrait in its bone ring, the name in the display face, its
-- guild under it as the game writes one (<Guild>, 1.0.9), then the line
-- under them (a rank, a race, a class).
function Card:Portrait(spec)
	local portrait = self.portrait
	portrait:ClearAllPoints()
	portrait:SetPoint("TOPLEFT", self.child, "TOPLEFT", LEFT, self.y)
	portrait.face:Set(spec.race, spec.sex, spec.class)
	if spec.class and portrait.face.shows ~= "class" then portrait.crest:Set(spec.class) else portrait.crest:Hide() end
	if not Look.Medal(portrait.medal, spec.medal) then portrait.medal:Hide() end
	if spec.slashes then portrait.slashes:Show() else portrait.slashes:Hide() end
	portrait:Show()
	local first, rest = Look.SplitName(spec.name)
	local x = 74 + 14
	local width = INNER - x
	local y = self.y
	self.y = y - 4
	-- The texts are pooled: no fixed height, the cursor makes the room.
	self:Text(first, 21, "bone", true, x, width)
	self.y = self.y - 24
	if rest then
		self:Text(rest, 15, "sand", true, x, width)
		self.y = self.y - 18
	end
	if type(spec.guild) == "string" and spec.guild ~= "" then
		self.y = self.y - 3
		self:Text(L.LOOK_GUILD_TAG:format(spec.guild), 11, "sand", false, x, width)
		self.y = self.y - 11
	end
	if spec.line and spec.line ~= "" then
		self.y = self.y - 3
		self:Text(spec.line, 11, spec.lineColor or "gold", false, x, width)
	end
	self.y = y - 74
end

-- A short line in grey under the portrait.
function Card:Note(value, color)
	self.y = self.y - 10
	self:Text(value, 10, color or "muted", false, 0, INNER)
	self.y = self.y - 13 - 8
end

-- The numbers: a column for the week and one for all time, the first row
-- larger. rows: { { label, week, all }, ... }.
function Card:Stats(heads, rows)
	local function Cell(value, right, size, color)
		local text = self:Text(value, size, color, false, 0, 0)
		text:ClearAllPoints()
		text:SetJustifyH("RIGHT")
		text:SetPoint("TOPRIGHT", self.child, "TOPLEFT", LEFT + right, self.y)
		return text
	end
	Cell(heads[1], COL_WEEK, 10, "muted")
	Cell(heads[2], COL_ALL, 10, "muted")
	self.y = self.y - 16
	for index, row in ipairs(rows) do
		local lead = index == 1
		local height = lead and 17 or 15
		local label = self:Text(row[1], 11, "sand", false, 0, 110)
		if lead then label:SetPoint("TOPLEFT", self.child, "TOPLEFT", LEFT, self.y - 3) end
		Cell(row[2], COL_WEEK, lead and 14 or 11, lead and "bone" or "sec")
		Cell(row[3], COL_ALL, lead and 14 or 11, lead and "bone" or "sec")
		self.y = self.y - height
	end
end

function Card:Section(value)
	self.y = self.y - 14
	local section = Take(self, "section", function(child) return Look.Section(child, "", 14) end)
	section:SetPoint("TOPLEFT", self.child, "TOPLEFT", LEFT, self.y)
	section:SetWidth(INNER)
	section:SetLabel(value)
	if value and value ~= "" then self.written[#self.written + 1] = value end
	self.y = self.y - 20 - 6
end

-- One line of a list: a face ({ face = true, race, sex, class }), a crest
-- ({ crest = class }) or nothing, a name, a number at the right end.
function Card:Row(left, name, value, valueColor, nameColor)
	local y = self.y
	local x = 0
	if left and left.face then
		local face = Take(self, "face", function(child) return Look.Face(child, 18) end)
		face:SetPoint("LEFT", self.child, "TOPLEFT", LEFT + 1, y - 11)
		face:Set(left.race, left.sex, left.class)
		x = 26
	elseif left and left.crest then
		local crest = Take(self, "crest", function(child) return Look.Crest(child, 14) end)
		crest:SetPoint("LEFT", self.child, "TOPLEFT", LEFT + 1, y - 11)
		if not crest:Set(left.crest) then crest:Hide() end
		x = 22
	end
	local valueText
	if value and value ~= "" then
		valueText = self:Text(value, 11, valueColor or "sec", false, 0, 0)
		valueText:ClearAllPoints()
		valueText:SetJustifyH("RIGHT")
		valueText:SetPoint("RIGHT", self.child, "TOPLEFT", LEFT + INNER, y - 11)
	end
	local nameText = self:Text(name, 11, nameColor or "bone", false, x, 0)
	nameText:ClearAllPoints()
	nameText:SetPoint("LEFT", self.child, "TOPLEFT", LEFT + x, y - 11)
	local room = INNER - x - 8 - (valueText and math.ceil(valueText:GetStringWidth() or 40) or 0)
	Look.Fit(nameText, name, room)
	self.y = y - 22
	return nameText, valueText
end

-- A paragraph that wraps.
function Card:Para(value, color, gap)
	if not value or value == "" then return end
	self.y = self.y - (gap or 0)
	local text = self:Text(value, 11, color or "sand", false, 0, INNER, true)
	self.y = self.y - Height(text, 14) - 4
	return text
end

-- A big amount in the display face, a few small words after it: beside it
-- when both fit in the card, else on a line of their own under it (1.0.14).
-- An amount wider than the card goes on two lines.
function Card:Big(value, small)
	local big = self:Text(value, 30, "gold", true, 0, 0)
	local wide, tall = big:GetStringWidth() or INNER, 30
	if wide > INNER then
		big:SetWordWrap(true)
		big:SetWidth(INNER)
		tall = Height(big, 30)
	end
	self.y = self.y - tall - 2
	if small and small ~= "" then
		local after = self:Text(small, 11, "muted", false, 0, 0)
		if wide + 6 + (after:GetStringWidth() or INNER) <= INNER then
			after:ClearAllPoints()
			after:SetPoint("BOTTOMLEFT", big, "BOTTOMRIGHT", 6, 5)
		else
			self.y = self.y - 14
		end
	end
	self.y = self.y - 4
end

-- Buttons in a row: { text, onClick, main, resting }.
function Card:Buttons(list, gap)
	self.y = self.y - (gap or 10)
	local x = 0
	local made = {}
	for _, spec in ipairs(list) do
		local button = Take(self, "button", function(child)
			local new = Look.Button(child, "", nil, 22)
			new:SetScript("OnClick", function(clicked)
				if clicked.resting or not clicked.onClick then return end
				Util.Guard("card-button", clicked.onClick, clicked)
			end)
			return new
		end)
		button.style = spec.main and "main" or nil
		button:SetLabel(spec.text)
		button:SetSelected(false)
		button:SetResting(spec.resting)
		button.onClick = spec.onClick
		local wide = button:GetWidth() or 80
		if x > 0 and x + wide > INNER then
			x = 0
			self.y = self.y - 26
		end
		button:SetPoint("TOPLEFT", self.child, "TOPLEFT", LEFT + x, self.y)
		x = x + wide + 6
		if spec.text and spec.text ~= "" then self.written[#self.written + 1] = spec.text end
		made[#made + 1] = button
	end
	self.y = self.y - 22
	return made
end

-- A line of text with small buttons after it (a claim to decide, a debt).
-- Their onClick, as the row's, gets the button clicked: a list may hang
-- from it (a claim's shares, 1.0.12).
function Card:Line(value, buttons, color)
	local y = self.y
	local text = self:Text(value, 11, color or "bone", false, 0, INNER, true)
	self.y = self.y - Height(text, 14) - 2
	if buttons and #buttons > 0 then
		local x = 0
		for _, spec in ipairs(buttons) do
			local button = Take(self, "small", function(child)
				local new = Look.Button(child, "", nil, 18)
				new:SetScript("OnClick", function(clicked)
					if clicked.resting or not clicked.onClick then return end
					Util.Guard("card-button", clicked.onClick, clicked)
				end)
				return new
			end)
			button:SetLabel(spec.text)
			button:SetResting(spec.resting)
			button.onClick = spec.onClick
			button:SetPoint("TOPLEFT", self.child, "TOPLEFT", LEFT + x, self.y)
			x = x + (button:GetWidth() or 60) + 4
			if spec.text and spec.text ~= "" then self.written[#self.written + 1] = spec.text end
		end
		self.y = self.y - 22
	end
	self.y = self.y - 2
	return text, y
end

-- The game's checkbox with a small label.
function Card:Check(value, checked, onClick, tip)
	self.y = self.y - 8
	local box = Take(self, "check", function(child)
		local new = Theme.TryCreate("CheckButton", nil, child, { "UICheckButtonTemplate", "InterfaceOptionsCheckButtonTemplate" })
		new:SetSize(22, 22)
		new.text = Look.Text(new, 11, "bone")
		new.text:SetPoint("LEFT", new, "RIGHT", 3, 0)
		new:SetScript("OnClick", function(clicked)
			if clicked.onClick then Util.Guard("card-check", clicked.onClick, clicked:GetChecked() and true or false) end
		end)
		return new
	end)
	box:SetPoint("TOPLEFT", self.child, "TOPLEFT", LEFT - 3, self.y)
	box.text:SetText(value or "")
	box:SetChecked(checked and true or false)
	box.onClick = onClick
	if tip then Theme.Tip(box, value, tip) end
	if value and value ~= "" then self.written[#self.written + 1] = value end
	self.y = self.y - 22
	return box
end

function Card:Finish()
	local height = math.max(10, -self.y + 12)
	self.child:SetHeight(height)
	self.contentHeight = height
	self:UpdateThumb()
end

function Card:Scroll(delta)
	local scroll = self.scroll
	local range = math.max(0, (self.contentHeight or 0) - (scroll:GetHeight() or 0))
	local now = (scroll.GetVerticalScroll and scroll:GetVerticalScroll()) or 0
	local target = math.max(0, math.min(range, (tonumber(now) or 0) - delta * 40))
	if scroll.SetVerticalScroll then scroll:SetVerticalScroll(target) end
	self:UpdateThumb()
end

-- A thin thumb on the right while the content is taller than the card.
function Card:UpdateThumb()
	local scroll, thumb = self.scroll, self.thumb
	local view = scroll:GetHeight() or 0
	local total = self.contentHeight or 0
	if total <= view + 1 or view <= 0 then
		thumb:Hide()
		return
	end
	local now = tonumber(scroll.GetVerticalScroll and scroll:GetVerticalScroll()) or 0
	local size = math.max(20, view * view / total)
	local travel = view - size
	thumb:SetHeight(size)
	thumb:ClearAllPoints()
	thumb:SetPoint("TOPRIGHT", scroll, "TOPRIGHT", 2, -(travel * now / math.max(1, total - view)))
	thumb:Show()
end

-- The card, docked to the board. onClose runs when its cross is clicked.
function Look.NewCard(board, onClose)
	local card = CreateFrame("Frame", nil, board, "BackdropTemplate")
	-- The frame keeps its own methods: Card's are copied onto it.
	for name, fn in pairs(Card) do
		if name ~= "__index" then card[name] = fn end
	end
	card:SetSize(CARD_W, CARD_H)
	card:SetPoint("TOPLEFT", board, "TOPLEFT", 876, -30)
	card:SetFrameLevel(board:GetFrameLevel() + 8)
	card:EnableMouse(true)
	Look.Frame(card)
	local title = card:CreateFontString(nil, "OVERLAY", "GameFontNormal")
	title:SetPoint("TOPLEFT", 26, -4)
	title:SetPoint("TOPRIGHT", -26, -4)
	title:SetJustifyH("CENTER")
	title:SetWordWrap(false)
	card.titleText = title
	local close = Theme.TryCreate("Button", nil, card, { "UIPanelCloseButton" })
	close:SetPoint("TOPRIGHT", 1, 0)
	close:SetFrameLevel(card:GetFrameLevel() + 20)
	close:SetScript("OnClick", function()
		card:Hide()
		if onClose then Util.Guard("card-close", onClose) end
	end)
	card.close = close
	local scroll = CreateFrame("ScrollFrame", nil, card)
	scroll:SetPoint("TOPLEFT", 8, -30)
	scroll:SetPoint("BOTTOMRIGHT", -8, 8)
	local child = CreateFrame("Frame", nil, scroll)
	child:SetSize(INNER + 2 * LEFT, 10)
	if scroll.SetScrollChild then scroll:SetScrollChild(child) end
	scroll:EnableMouseWheel(true)
	scroll:SetScript("OnMouseWheel", function(_, delta) card:Scroll(delta) end)
	card.scroll, card.child = scroll, child
	local thumb = card:CreateTexture(nil, "OVERLAY")
	thumb:SetWidth(3)
	thumb:SetColorTexture(0.847, 0.78, 0.64, 0.25)
	thumb:Hide()
	card.thumb = thumb
	-- The portrait: a face, the bone ring, the crest, the medal, the claw marks.
	local portrait = CreateFrame("Frame", nil, child)
	portrait:SetSize(74, 74)
	local face = Look.Face(portrait, 62)
	face:SetPoint("TOPLEFT", 6, -6)
	face.ring:Hide()
	face.edge:Hide()
	local ring = portrait:CreateTexture(nil, "OVERLAY", nil, 1)
	ring:SetTexture(ART.boneRing)
	ring:SetPoint("TOPLEFT", -2, 2)
	ring:SetPoint("BOTTOMRIGHT", 2, -2)
	local slashes = portrait:CreateTexture(nil, "OVERLAY", nil, 2)
	slashes:SetTexture(ART.slashes)
	slashes:SetAlpha(0.55)
	slashes:SetPoint("TOPLEFT", 10, -10)
	slashes:SetPoint("BOTTOMRIGHT", -10, 10)
	slashes:Hide()
	local crest = Look.Crest(portrait, 26)
	crest:SetPoint("BOTTOMRIGHT", 2, -2)
	crest:SetFrameLevel(portrait:GetFrameLevel() + 3)
	local medal = portrait:CreateTexture(nil, "OVERLAY", nil, 3)
	medal:SetSize(26, 26)
	medal:SetPoint("TOPRIGHT", 8, 6)
	medal:Hide()
	portrait.face, portrait.ring, portrait.slashes, portrait.crest, portrait.medal = face, ring, slashes, crest, medal
	portrait:Hide()
	card.portrait = portrait
	card.pools = { text = {}, face = {}, crest = {}, button = {}, small = {}, check = {}, section = {} }
	card.used, card.written, card.y = {}, {}, -10
	card:Hide()
	return card
end

--------------------------------------------------------------------------------
-- What the card says of a player, a character, an enemy
--------------------------------------------------------------------------------

local function Plural(count, one, many)
	return ((count == 1) and one or many):format(count)
end
Look.Plural = Plural

local function Kills(count)
	return Plural(count, L.KILLFEED_ONE_KILL, L.KILLFEED_N_KILLS)
end

local function Times(count)
	return Plural(count, L.LOOK_TIME_ONE, L.LOOK_TIME_MANY)
end

-- The name the board shows for each player, by its key, and its row of all
-- time: who killed what, as the guild sees it.
local function PlayersByKey(bucket)
	local byKey = {}
	for _, row in ipairs(ns.Stats.Players("all", bucket or "all", true)) do byKey[row.key] = row end
	return byKey
end

local function PlayerKeyOf(guid)
	local info = ns.Stats.AuthorInfo(guid)
	return info.playerKey or ("char:" .. guid), info
end

-- The kills and deaths of the period, per character, between the guild and
-- one enemy: { [guid] = kills }, { [guid] = deaths }. All time is read from
-- the scores each journal keeps; a week from its scores of that week. Its
-- pet's blows are its own (1.0.10), those whose record names it by its
-- name alone too.
local function Score(tail, period, bucket, name)
	local byName = type(name) == "string" and ("name:" .. name) or nil
	local Stats = ns.Stats
	local kills, deaths = {}, {}
	local week
	if period == "week" then week = Stats.CurrentWeek() elseif period == "last" then week = Stats.CurrentWeek() - 1 end
	for guid in pairs(ns.Records.Scope()) do
		local agg = Stats.AuthorAggregate(guid)
		if week then
			local scores = Stats.WeekScores(agg, week)
			local victims = bucket == "all" and scores.allVictims or scores.victims[bucket] or {}
			local killers = bucket == "all" and scores.allKillers or scores.killers[bucket] or {}
			local victim, killer = victims[tail], killers[tail]
			local named = byName and killers[byName] or nil
			if victim then kills[guid] = victim.count end
			local count = (killer and killer.count or 0) + (named and named.count or 0)
			if count > 0 then deaths[guid] = count end
		elseif bucket ~= "b" then
			-- The scores count the world only: the battlegrounds hide whom one kills.
			local victim, killer = agg.victims[tail], agg.killers[tail]
			local named = byName and agg.killers[byName] or nil
			if victim and victim.count > 0 then kills[guid] = victim.count end
			local count = (killer and killer.count or 0) + (named and named.count or 0)
			if count > 0 then deaths[guid] = count end
		end
	end
	return kills, deaths
end
Look.Score = Score                 -- for the tests

-- Characters' counts gathered by player, the most first: { name, count,
-- race, sex, class }.
local function ByPlayer(counts)
	local players = PlayersByKey("all")
	local groups, list = {}, {}
	for guid, count in pairs(counts) do
		local key, info = PlayerKeyOf(guid)
		local group = groups[key]
		if not group then
			local player = players[key]
			local main = player and player.mainGuid and ns.Stats.AuthorInfo(player.mainGuid) or info
			group = { key = key, name = player and player.name or info.name, count = 0, race = main.race, sex = main.sex, class = main.class }
			groups[key] = group
			list[#list + 1] = group
		end
		group.count = group.count + count
	end
	table.sort(list, function(a, b)
		if a.count ~= b.count then return a.count > b.count end
		return tostring(a.name) < tostring(b.name)
	end)
	return list
end

-- When and where an enemy was last met by the guild: a kill or a death.
local function LastMet(tail)
	local record = ns.Stats.LastMet(tail)
	if not record then return nil end
	local where = record.sub or Theme.ZoneName(record.mapID)
	return (where and (where .. ", ") or "") .. Theme.Time(record.t)
end

local function NumberRows(week, all, withKd)
	local rows = {
		{ L.COL_KILLS, Theme.Number(week.kills), Theme.Number(all.kills) },
		{ L.COL_KB, Theme.Number(week.kb), Theme.Number(all.kb) },
		{ L.COL_ASSISTS, Theme.Number(week.assists), Theme.Number(all.assists) },
		{ L.COL_DEATHS, Theme.Number(week.deaths), Theme.Number(all.deaths) },
	}
	if withKd then rows[#rows + 1] = { L.COL_KD, Theme.Ratio(week.kd), Theme.Ratio(all.kd) } end
	return rows
end

-- Whether a character is the reader's: one of this game account's, or one
-- whose profile has the reader's player key (on another game account of the
-- same Battle.net one).
local function Mine(guid, playerKey)
	local Identity = ns.Identity
	return Identity.IsOwn(guid) or (playerKey ~= nil and playerKey == Identity.me.playerKey)
end

-- Favourite preys and nemesis of a filter ({ guid } or { playerKey }). On a
-- card of the reader's own (mine), the nemesis' line speaks to them:
-- "killed you", not "killed him" (1.0.14).
local function Preys(card, filter, period, bucket, sex, mine)
	card:Section(L.LOOK_PREYS)
	local victims = ns.Stats.Victims(period, bucket, filter, 3)
	if #victims == 0 then
		card:Para(L.LOOK_NOTHING_PERIOD, "muted")
	end
	for _, victim in ipairs(victims) do
		card:Row({ face = true, race = victim.race, sex = victim.sex, class = victim.class }, victim.name or victim.tail, Kills(victim.count))
	end
	card:Section(L.LOOK_NEMESIS)
	local killers = ns.Stats.Killers(period, bucket, filter, 1)
	local nemesis = killers[1]
	if nemesis then
		local killed
		if mine then
			killed = sex == 3 and L.LOOK_KILLED_YOU_F or L.LOOK_KILLED_YOU_M
		else
			killed = sex == 3 and L.LOOK_KILLED_HER or L.LOOK_KILLED_HIM
		end
		card:Row({ face = true, race = nemesis.race, sex = nemesis.sex, class = nemesis.class }, nemesis.name or nemesis.key,
			killed:format(nemesis.count), "blood")
	else
		card:Para(L.LOOK_NOTHING_PERIOD, "muted")
	end
end

local function PeriodRow(rows, field, value)
	for _, row in ipairs(rows) do
		if row[field] == value then return row end
	end
	return nil
end

local EMPTY = { kills = 0, kb = 0, assists = 0, deaths = 0, kd = 0 }

-- A player: its numbers this week and of all time, its preys, its nemesis,
-- its characters. row: a row of Stats.Players.
function Look.ShowPlayer(card, row, period, bucket)
	local Stats = ns.Stats
	local main = row.mainGuid and Stats.AuthorInfo(row.mainGuid) or {}
	card:Begin(row.name)
	card:Portrait({ race = main.race, sex = main.sex, class = row.class or main.class, name = row.name,
		medal = (row.kills or 0) > 0 and row.rank or nil, line = main.rankName })
	local classLine = Look.ClassRace(row.class or main.class, main.race, main.sex)
	if classLine and type(main.level) == "number" then classLine = L.LOOK_CLASS_LEVEL:format(classLine, main.level) end
	if classLine then card:Note(classLine) else card.y = card.y - 12 end
	local week = PeriodRow(Stats.Players("week", bucket, true), "key", row.key) or EMPTY
	local all = PeriodRow(Stats.Players("all", bucket, true), "key", row.key) or EMPTY
	card:Stats({ L.LOOK_WEEK, L.LOOK_ALWAYS }, NumberRows(week, all, true))
	local filter = row.key:sub(1, 5) == "char:" and { guid = row.key:sub(6) } or { playerKey = row.key }
	local mine = false
	for _, character in ipairs(row.characters or {}) do mine = mine or Mine(character.guid, row.key) end
	Preys(card, filter, period, bucket, main.sex, mine)
	card:Section(L.TOOLTIP_CHARACTERS)
	for _, character in ipairs(row.characters or {}) do
		local r, g, b = Theme.ClassColor(character.class)
		card:Row({ crest = character.class }, character.name, Kills(character.kills or 0), nil, { r, g, b, 1 })
	end
	if row.rankIssues then
		card:Section(L.RANKS_TOOLTIP)
		for _, issue in ipairs(row.rankIssues) do card:Para(ns.Ranks.Line(issue), "warn") end
	end
	card:Finish()
end

-- A character: as a player, its own numbers, and its player's characters.
function Look.ShowCharacter(card, guid, period, bucket)
	local Stats = ns.Stats
	local info = Stats.AuthorInfo(guid)
	card:Begin(info.name)
	local ranked = PeriodRow(Stats.Characters(period, bucket), "guid", guid)
	card:Portrait({ race = info.race, sex = info.sex, class = info.class, name = info.name,
		medal = ranked and (ranked.kills or 0) > 0 and ranked.rank or nil, line = info.rankName })
	local classLine = Look.ClassRace(info.class, info.race, info.sex)
	if classLine and type(info.level) == "number" then classLine = L.LOOK_CLASS_LEVEL:format(classLine, info.level) end
	if classLine then card:Note(classLine) else card.y = card.y - 12 end
	card:Stats({ L.LOOK_WEEK, L.LOOK_ALWAYS }, NumberRows(Stats.Character(guid, "week", bucket), Stats.Character(guid, "all", bucket), true))
	Preys(card, { guid = guid }, period, bucket, info.sex, Mine(guid, info.playerKey))
	local key = info.playerKey or ("char:" .. guid)
	local player = PlayersByKey("all")[key]
	card:Section(L.TOOLTIP_CHARACTERS)
	for _, character in ipairs(player and player.characters or { { guid = guid, name = info.name, class = info.class } }) do
		local r, g, b = Theme.ClassColor(character.class)
		local kills = Stats.Character(character.guid, period, bucket).kills
		card:Row({ crest = character.class }, character.name, Kills(kills), character.guid == guid and "bone" or nil, { r, g, b, 1 })
	end
	local issue = ns.Ranks.Issue(guid)
	if issue then
		card:Section(L.RANKS_TOOLTIP)
		card:Para(ns.Ranks.Line(issue), "warn")
	end
	card:Finish()
end

-- An enemy: { tail, name, race, sex, class, level }. Its numbers against the
-- guild, where it was last met, its hunters, its victims, its bounty. Its
-- level is the one the guild knows now, also from the line of an old kill or
-- of a battleground's.
function Look.ShowEnemy(card, enemy, period, bucket)
	local Stats = ns.Stats
	local tail = enemy.tail
	local level = Stats.EnemyLevel(tail)
	card:Begin(enemy.name or tail or "?")
	-- Its race alone: the faction goes without saying (1.0.9).
	card:Portrait({ race = enemy.race, sex = enemy.sex, class = enemy.class, name = enemy.name or tail, slashes = true,
		guild = enemy.guild or Stats.EnemyGuild(tail), line = Look.RaceName(enemy.race, enemy.sex), lineColor = "blood" })
	local className = Look.ClassName(enemy.class, enemy.sex)
	if className then
		local r, g, b = Theme.ClassColor(enemy.class)
		card:Note(level and L.LOOK_CLASS_LEVEL:format(className, level) or className, { r, g, b, 1 })
	else
		card.y = card.y - 12
	end
	if not tail then
		card:Finish()
		return
	end
	local function Find(list, wanted)
		for _, row in ipairs(list) do
			if row.tail == wanted then return row end
		end
		return nil
	end
	local weekVictim = Find(Stats.Victims("week", bucket), tail) or {}
	local allVictim = Find(Stats.Victims("all", bucket), tail) or {}
	local weekKiller = Find(Stats.Killers("week", bucket), tail) or {}
	local allKiller = Find(Stats.Killers("all", bucket), tail) or {}
	card:Stats({ L.LOOK_WEEK, L.LOOK_ALWAYS }, {
		{ L.LOOK_KILLED_BY_US, Theme.Number(weekVictim.count or 0), Theme.Number(allVictim.count or 0) },
		{ L.COL_KB, Theme.Number(weekVictim.kb or 0), Theme.Number(allVictim.kb or 0) },
		{ L.LOOK_HUNTERS, Theme.Number(weekVictim.byCount or 0), Theme.Number(allVictim.byCount or 0) },
		{ L.LOOK_OUR_DEATHS, Theme.Number(weekKiller.count or 0), Theme.Number(allKiller.count or 0) },
	})
	-- Of our deaths, those its pet dealt (1.0.10), and the pet's name.
	if (allKiller.byPet or 0) > 0 then
		card:Note(L.LOOK_BY_PET:format(allKiller.byPet, allKiller.petName or "?"), "muted")
	end
	card:Section(L.LOOK_LAST_SEEN)
	card:Para(LastMet(tail) or L.LOOK_NEVER_SEEN, "sand")
	local kills, deaths = Score(tail, period, bucket, enemy.name)
	card:Section(L.LOOK_HUNTERS)
	local hunters = ByPlayer(kills)
	if #hunters == 0 then card:Para(L.LOOK_NOBODY, "muted") end
	for index = 1, math.min(3, #hunters) do
		local hunter = hunters[index]
		card:Row({ face = true, race = hunter.race, sex = hunter.sex, class = hunter.class }, hunter.name, Kills(hunter.count))
	end
	card:Section(L.LOOK_VICTIMS)
	local victims = ByPlayer(deaths)
	if #victims == 0 then card:Para(L.LOOK_NONE, "muted") end
	for index = 1, math.min(3, #victims) do
		local victim = victims[index]
		card:Row({ face = true, race = victim.race, sex = victim.sex, class = victim.class }, victim.name, Times(victim.count), "blood")
	end
	card:Section(L.COL_BOUNTY)
	local bounty = ns.Bounty and ns.Bounty.ForTarget(tail)
	if bounty then
		local total = ns.Bounty.Pot(bounty)
		local price = ns.UI.Money(total)
		if bounty.mode == "k" then price = L.LOOK_PER_KILL:format(price) end
		card:Para(L.LOOK_BOUNTY_BY:format(price, ns.UI.NameOfTail(bounty.poster)), "sand")
		card:Buttons({ { text = L.LOOK_SEE_BOUNTY, onClick = function() ns.UI.SelectBounty(bounty.id) end } }, 4)
	else
		card:Para(L.LOOK_NO_BOUNTY, "sand")
		card:Buttons({ { text = L.BOUNTY_POST, main = true, onClick = function()
			ns.UI.OpenBountyForm({ tail = tail, name = enemy.name, class = enemy.class, race = enemy.race, level = level, sex = enemy.sex })
		end } }, 4)
	end
	card:Finish()
end
