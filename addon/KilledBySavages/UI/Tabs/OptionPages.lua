local _, ns = ...

--------------------------------------------------------------------------------
-- The Options tab's four pages (1.0.7): General, Animations, Bounties and
-- Tests. General holds the look and what the tab always had (the window,
-- the chat, the help); the others the settings of the moments, of the
-- bounties, and the buttons that play each moment as a test. Each setting
-- follows the guild until the player touches it (see Prefs).
--
-- The look is read when the board is built: one chosen afterwards says it
-- takes a reload, with the button that reloads.
--
-- In the Savages look the four pages are chosen in the tab's head, and
-- each page is two columns of sections, the game's checkboxes with one
-- line of help under them at most.
--------------------------------------------------------------------------------

local Theme = ns.Theme
local Prefs = ns.Prefs
local Look = ns.Look
local L = ns.L
local UI = ns.UI

local BAR = 30
local PANEL_TOP = 40
local ANIM_OFF = { "animOwn", "animPodium", "animSpree", "animGuild" }   -- what "Turn all off" turns off

local function Panel(parent, title)
	local panel = CreateFrame("Frame", nil, parent, "BackdropTemplate")
	Theme.Panel(panel, 14, 4)
	Theme.Parchment(panel, 0.16)
	local divider = Theme.Divider(panel, title, 220)
	divider:SetPoint("TOP", 0, -12)
	return panel
end

-- A box for one setting of Prefs, with its label on one line.
local function PrefBox(parent, key, label, anchor, gap)
	local box = Theme.TryCreate("CheckButton", nil, parent, { "UICheckButtonTemplate", "InterfaceOptionsCheckButtonTemplate" })
	box:SetSize(26, 26)
	if anchor then
		box:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 0, -(gap or 2))
	else
		box:SetPoint("TOPLEFT", 12, -PANEL_TOP)
	end
	local text = box:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
	text:SetPoint("LEFT", box, "RIGHT", 4, 0)
	text:SetPoint("RIGHT", parent, "RIGHT", -12, 0)
	text:SetJustifyH("LEFT")
	text:SetWordWrap(false)
	text:SetTextColor(Theme.Color("text"))
	text:SetText(label)
	box.label, box.key = text, key
	box:SetScript("OnClick", function(self) Prefs.Set(key, self:GetChecked() and true or false) end)
	return box
end

local function Halves(page, leftTitle, rightTitle, height)
	local left = Panel(page, leftTitle)
	left:SetPoint("TOPLEFT", 0, 0)
	left:SetPoint("RIGHT", page, "CENTER", -6, 0)
	left:SetHeight(height)
	local right = Panel(page, rightTitle)
	right:SetPoint("TOPLEFT", page, "TOP", 6, 0)
	right:SetPoint("TOPRIGHT", 0, 0)
	right:SetHeight(height)
	return left, right
end

local function AllOff()
	for _, key in ipairs(ANIM_OFF) do Prefs.Set(key, false) end
	UI.Refresh()
end

local function Place()
	if ns.Alerts and ns.Alerts.StartPlacement then ns.Alerts.StartPlacement() else ns.Print(L.TEST_UNAVAILABLE) end
end

-- What the nemesis and the favourite prey are judged on (1.0.10): the
-- week, all time, or both.
local function RivalItems(width)
	return {
		{ value = "week", text = L.OPTIONS_RIVALS_WEEK, width = width },
		{ value = "all", text = L.OPTIONS_RIVALS_ALL, width = width },
		{ value = "both", text = L.OPTIONS_RIVALS_BOTH, width = width },
	}
end

local function SetRivals(value)
	Prefs.Set("rivalPeriod", value)
end

-- How many deaths make a nemesis, how many kills a favourite prey, at
-- least (1.0.10): the choices of Moments.MINIMA.
local function MinimumItems(width)
	local items = {}
	for index, count in ipairs(ns.Moments.MINIMA) do items[index] = { value = count, text = tostring(count), width = width } end
	return items
end

local MINIMUM_ROWS = {
	{ key = "nemesisMin", label = "OPTIONS_NEMESIS_MIN", unit = "OPTIONS_NEMESIS_MIN_UNIT", field = "nemesisMinGroup" },
	{ key = "preyMin", label = "OPTIONS_PREY_MIN", unit = "OPTIONS_PREY_MIN_UNIT", field = "preyMinGroup" },
}

local function BuildAnimations(frame, page)
	local left, right = Halves(page, L.OPTIONS_TAB_ANIMATIONS, L.OPTIONS_ANIM_SOUNDS, 290)
	local own = PrefBox(left, "animOwn", L.OPTIONS_ANIM_OWN)
	local podium = PrefBox(left, "animPodium", L.OPTIONS_ANIM_PODIUM, own)
	local spree = PrefBox(left, "animSpree", L.OPTIONS_ANIM_SPREE, podium)
	local guild = PrefBox(left, "animGuild", L.OPTIONS_ANIM_GUILD, spree)
	local combat = PrefBox(left, "animInCombat", L.OPTIONS_ANIM_COMBAT, guild)
	local allOff = Theme.DarkButton(left, L.OPTIONS_ANIM_ALL_OFF, 140, 22)
	allOff:SetPoint("TOPLEFT", combat, "BOTTOMLEFT", 4, -8)
	allOff:SetScript("OnClick", AllOff)
	local sounds = PrefBox(right, "animSounds", L.OPTIONS_ANIM_SOUNDS)
	local place = Theme.DarkButton(right, L.OPTIONS_MOVE_ALERTS, 300, 22)
	place:SetPoint("TOPLEFT", sounds, "BOTTOMLEFT", 4, -14)
	place:SetScript("OnClick", Place)
	local rivalsLabel = right:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
	rivalsLabel:SetPoint("TOPLEFT", place, "BOTTOMLEFT", 0, -16)
	rivalsLabel:SetTextColor(Theme.Color("text"))
	rivalsLabel:SetText(L.OPTIONS_RIVALS)
	local rivals = Theme.ButtonGroup(right, RivalItems(96), 96, SetRivals)
	rivals.buttons[1]:SetPoint("TOPLEFT", rivalsLabel, "BOTTOMLEFT", 0, -6)
	local rivalsHint = right:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	rivalsHint:SetPoint("TOPLEFT", rivals.buttons[1], "BOTTOMLEFT", 0, -6)
	rivalsHint:SetTextColor(Theme.Color("muted"))
	rivalsHint:SetText(L.OPTIONS_RIVALS_HINT)
	frame.rivalGroup = rivals
	-- The two minima, a row each: the label, the counts, the unit.
	local above = rivalsHint
	for _, row in ipairs(MINIMUM_ROWS) do
		local label = right:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
		label:SetPoint("TOPLEFT", above, "BOTTOMLEFT", 0, -16)
		label:SetTextColor(Theme.Color("text"))
		label:SetText(L[row.label])
		local group = Theme.ButtonGroup(right, MinimumItems(34), 34, function(value) Prefs.Set(row.key, value) end)
		group.buttons[1]:SetPoint("LEFT", label, "LEFT", 130, 0)
		local unit = right:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
		unit:SetPoint("LEFT", group.buttons[#group.buttons], "RIGHT", 6, 0)
		unit:SetTextColor(Theme.Color("text"))
		unit:SetText(L[row.unit])
		frame[row.field] = group
		above = label
	end
	frame.prefBoxes = frame.prefBoxes or {}
	for _, box in ipairs({ own, podium, spree, guild, combat, sounds }) do table.insert(frame.prefBoxes, box) end
	frame.allOff = allOff
end

local function BuildBounties(frame, page)
	local left, right = Halves(page, L.OPTIONS_TAB_BOUNTIES, L.BOUNTY_FOLLOW, 220)
	local near = PrefBox(left, "bountyNear", L.OPTIONS_BOUNTY_NEAR)
	local zone = PrefBox(left, "bountyZone", L.OPTIONS_BOUNTY_ZONE, near)
	local proof = PrefBox(left, "bountyProof", L.OPTIONS_BOUNTY_PROOF, zone)
	local camp = PrefBox(left, "campOffer", L.OPTIONS_CAMP, proof)
	local plates = Theme.DarkButton(left, L.OPTIONS_NAMEPLATES, 200, 22)
	plates:SetPoint("TOPLEFT", camp, "BOTTOMLEFT", 4, -12)
	plates:SetScript("OnClick", function()
		ns.BountyWatch.EnablePlates()
		UI.Refresh()
	end)
	local platesHint = left:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	platesHint:SetPoint("TOPLEFT", plates, "BOTTOMLEFT", 0, -6)
	platesHint:SetPoint("RIGHT", left, "RIGHT", -12, 0)
	platesHint:SetJustifyH("LEFT")
	platesHint:SetTextColor(Theme.Color("muted"))
	frame.platesHint = platesHint
	local mine = PrefBox(right, "followMine", L.OPTIONS_FOLLOW_MINE)
	local instances = PrefBox(right, "followInstances", L.OPTIONS_FOLLOW_INSTANCES, mine)
	frame.prefBoxes = frame.prefBoxes or {}
	for _, box in ipairs({ near, zone, proof, camp, mine, instances }) do table.insert(frame.prefBoxes, box) end
end

local function BuildTests(_, page)
	local hint = page:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	hint:SetPoint("TOPLEFT", 4, 0)
	hint:SetPoint("RIGHT", page, "RIGHT", -4, 0)
	hint:SetJustifyH("LEFT")
	hint:SetTextColor(Theme.Color("muted"))
	hint:SetText(L.OPTIONS_TESTS_HINT .. "\n" .. L.OPTIONS_TESTS_REAL)
	local names = ns.Alerts and ns.Alerts.TestNames and ns.Alerts.TestNames() or nil
	if type(names) ~= "table" or #names == 0 then
		local none = page:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
		none:SetPoint("TOPLEFT", hint, "BOTTOMLEFT", 0, -20)
		none:SetTextColor(Theme.Color("text"))
		none:SetText(L.TEST_UNAVAILABLE)
		return
	end
	-- Two columns of groups, two buttons a line.
	local groups, order = {}, {}
	for _, test in ipairs(names) do
		if not groups[test.group] then
			groups[test.group] = {}
			order[#order + 1] = test.group
		end
		table.insert(groups[test.group], test)
	end
	local width = 186
	local columnY = { -36, -36 }
	for index, group in ipairs(order) do
		local column = (index - 1) % 2 + 1
		local x = (column - 1) * (2 * width + 24)
		local title = page:CreateFontString(nil, "OVERLAY", "GameFontNormal")
		title:SetPoint("TOPLEFT", x + 4, columnY[column])
		title:SetTextColor(Theme.Color("head"))
		title:SetText(group)
		columnY[column] = columnY[column] - 18
		for position, test in ipairs(groups[group]) do
			local button = Theme.DarkButton(page, test.label or test.name, width, 20)
			local slot = (position - 1) % 2
			button:SetPoint("TOPLEFT", x + slot * (width + 6), columnY[column])
			if slot == 1 or position == #groups[group] then columnY[column] = columnY[column] - 23 end
			button:SetScript("OnClick", function() ns.Alerts.Test(test.name) end)
			if test.real then
				local dot = button:CreateTexture(nil, "OVERLAY")
				dot:SetSize(6, 6)
				dot:SetPoint("RIGHT", -6, 0)
				dot:SetColorTexture(1, 0.82, 0.27, 1)
			end
		end
		columnY[column] = columnY[column] - 8
	end
end

local function Reload()
	if not Look.Reload() then ns.Print(L.LOOK_RELOAD_SLASH) end
end

-- The bar of the four pages over the tab, and the pages under it. Returns
-- the General page's area, where Options.lua builds what the tab always had.
function UI.BuildOptionPages(frame)
	local pages = {}
	frame.pages = pages
	local bar = Theme.ButtonGroup(frame, {
		{ value = "general", text = L.OPTIONS_TAB_GENERAL, width = 120 }, { value = "animations", text = L.OPTIONS_TAB_ANIMATIONS, width = 120 },
		{ value = "bounties", text = L.OPTIONS_TAB_BOUNTIES, width = 120 }, { value = "tests", text = L.OPTIONS_TAB_TESTS, width = 120 },
	}, 120, function(value) UI.SelectOptionPage(frame, value) end)
	bar.buttons[1]:SetPoint("TOPLEFT", 0, 0)
	frame.pageBar = bar
	for _, key in ipairs({ "general", "animations", "bounties", "tests" }) do
		local page = CreateFrame("Frame", nil, frame)
		page:SetPoint("TOPLEFT", 0, -BAR)
		page:SetPoint("BOTTOMRIGHT", 0, 0)
		page:Hide()
		pages[key] = page
	end
	-- The look, on top of General.
	local general = pages.general
	local lookLabel = general:CreateFontString(nil, "OVERLAY", "GameFontNormal")
	lookLabel:SetPoint("TOPLEFT", 4, -4)
	lookLabel:SetTextColor(Theme.Color("head"))
	lookLabel:SetText(L.OPTIONS_LOOK)
	local look = Theme.ButtonGroup(general, {
		{ value = "savages", text = L.OPTIONS_LOOK_SAVAGES, width = 100 }, { value = "classic", text = L.OPTIONS_LOOK_CLASSIC, width = 100 },
	}, 100, function(value)
		Prefs.Set("look", value)
		UI.Refresh()
	end)
	look.buttons[1]:SetPoint("LEFT", lookLabel, "RIGHT", 12, 0)
	local lookHint = general:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	lookHint:SetPoint("LEFT", look.buttons[#look.buttons], "RIGHT", 12, 0)
	lookHint:SetTextColor(Theme.Color("muted"))
	lookHint:SetText(L.OPTIONS_LOOK_HINT)
	frame.lookGroup = look
	frame.lookHint = lookHint
	-- Another look than the board's: it takes a reload, said in place of the hint.
	local reload = Theme.DarkButton(general, L.LOOK_RELOAD, 100, 22)
	reload:SetPoint("LEFT", lookHint, "RIGHT", 10, 0)
	reload:SetScript("OnClick", Reload)
	reload:Hide()
	frame.reloadButton = reload
	local area = CreateFrame("Frame", nil, general)
	area:SetPoint("TOPLEFT", 0, -30)
	area:SetPoint("BOTTOMRIGHT", 0, 0)
	BuildAnimations(frame, pages.animations)
	BuildBounties(frame, pages.bounties)
	BuildTests(frame, pages.tests)
	UI.SelectOptionPage(frame, frame.page or "general")
	return area
end

function UI.SelectOptionPage(frame, key)
	if not frame.pages or not frame.pages[key] then return end
	frame.page = key
	for name, page in pairs(frame.pages) do page:SetShown(name == key) end
	frame.pageBar:Select(key)
end

function UI.RefreshOptionPages(frame)
	if not frame.pages then return end
	for _, box in ipairs(frame.prefBoxes or {}) do box:SetChecked(Prefs.Get(box.key) and true or false) end
	if frame.lookGroup then frame.lookGroup:Select(Prefs.Get("look")) end
	if frame.rivalGroup and ns.Moments then frame.rivalGroup:Select(ns.Moments.RivalPeriod()) end
	if frame.nemesisMinGroup and ns.Moments then frame.nemesisMinGroup:Select(ns.Moments.NemesisMin()) end
	if frame.preyMinGroup and ns.Moments then frame.preyMinGroup:Select(ns.Moments.PreyMin()) end
	if frame.platesHint then
		frame.platesHint:SetText(ns.BountyWatch.PlatesOn() and L.OPTIONS_NAMEPLATES_ON or L.OPTIONS_NAMEPLATES_HINT)
	end
	-- The look chosen is not the board's: a reload changes it.
	local reload = Look.ReloadNeeded()
	if frame.reloadButton then frame.reloadButton:SetShown(reload) end
	if frame.savages then
		if frame.reloadLine then frame.reloadLine:SetShown(reload) end
	elseif frame.lookHint then
		frame.lookHint:SetText(reload and L.LOOK_RELOAD_LINE or L.OPTIONS_LOOK_HINT)
	end
end

--------------------------------------------------------------------------------
-- The pages in the Savages look
--------------------------------------------------------------------------------

local COLUMN = 330                 -- a column of a page
local RIGHT = COLUMN + 24          -- the right column's left

-- A section title of a page, in a column, as wide as the column.
local function Section(page, text, x, y, width)
	local section = Look.Section(page, text, 15)
	section:SetPoint("TOPLEFT", x, y)
	section:SetWidth(width or COLUMN)
	return section
end

-- A box for one setting of Prefs, with a line of help under it.
local function PrefCheck(frame, page, key, label, hint, x, y)
	local box = Look.Check(page, label, hint, nil, function(value) Prefs.Set(key, value) end)
	box:SetPoint("TOPLEFT", x, y)
	box.key = key
	frame.prefBoxes = frame.prefBoxes or {}
	table.insert(frame.prefBoxes, box)
	return box
end

local function BuildAnimationsSavages(frame, page)
	local allOff = Look.Button(page, L.OPTIONS_ANIM_ALL_OFF, nil, 22)
	allOff:SetPoint("TOPRIGHT", page, "TOPLEFT", COLUMN, 1)
	allOff:SetScript("OnClick", AllOff)
	frame.allOff = allOff
	Section(page, L.LOOK_SEC_MOMENTS, 0, 0, COLUMN - (allOff:GetWidth() or 90) - 10)
	PrefCheck(frame, page, "animOwn", L.OPTIONS_ANIM_OWN, nil, 0, -30)
	PrefCheck(frame, page, "animPodium", L.OPTIONS_ANIM_PODIUM, nil, 0, -60)
	PrefCheck(frame, page, "animSpree", L.OPTIONS_ANIM_SPREE, nil, 0, -90)
	Section(page, L.OPTIONS_RIVALS, 0, -128)
	local rivals = Look.Seg(page, RivalItems(), SetRivals, true)
	rivals.frame:SetPoint("TOPLEFT", 0, -158)
	local rivalsHint = Look.Text(page, 10, "muted")
	rivalsHint:SetPoint("TOPLEFT", 0, -190)
	rivalsHint:SetText(L.OPTIONS_RIVALS_HINT)
	frame.rivalGroup = rivals
	-- The two minima, a row each: the label, the counts, the unit.
	for index, row in ipairs(MINIMUM_ROWS) do
		local y = -212 - (index - 1) * 30
		local label = Look.Text(page, 12, "bone")
		label:SetPoint("TOPLEFT", 0, y - 4)
		label:SetText(L[row.label])
		local group = Look.Seg(page, MinimumItems(), function(value) Prefs.Set(row.key, value) end)
		group.frame:SetPoint("TOPLEFT", 130, y)
		local unit = Look.Text(page, 12, "bone")
		unit:SetPoint("LEFT", group.frame, "RIGHT", 8, 0)
		unit:SetText(L[row.unit])
		frame[row.field] = group
	end

	Section(page, L.LOOK_SEC_GUILD, RIGHT, 0)
	PrefCheck(frame, page, "animGuild", L.OPTIONS_ANIM_GUILD, L.LOOK_HINT_ANIM_GUILD, RIGHT, -30)
	Section(page, L.LOOK_SEC_SOUND, RIGHT, -88)
	PrefCheck(frame, page, "animSounds", L.OPTIONS_ANIM_SOUNDS, nil, RIGHT, -118)
	PrefCheck(frame, page, "animInCombat", L.OPTIONS_ANIM_COMBAT, L.LOOK_HINT_ANIM_COMBAT, RIGHT, -148)
	local place = Look.Button(page, L.OPTIONS_MOVE_ALERTS, nil, 24)
	place:SetPoint("TOPLEFT", RIGHT + 28, -192)
	place:SetScript("OnClick", Place)
	frame.placeButton = place
end

local function BuildBountiesSavages(frame, page)
	Section(page, L.LOOK_SEC_SPOT, 0, 0)
	PrefCheck(frame, page, "bountyNear", L.OPTIONS_BOUNTY_NEAR, L.LOOK_HINT_NEAR, 0, -30)
	local plates = Look.Button(page, L.OPTIONS_NAMEPLATES, nil, 24)
	plates:SetPoint("TOPLEFT", 28, -74)
	plates:SetScript("OnClick", function()
		ns.BountyWatch.EnablePlates()
		UI.Refresh()
	end)
	frame.platesButton = plates
	local platesHint = Look.Text(page, 10, "muted")
	platesHint:SetPoint("LEFT", plates, "RIGHT", 10, 0)
	platesHint:SetPoint("RIGHT", page, "LEFT", COLUMN, 0)
	platesHint:SetWordWrap(true)
	frame.platesHint = platesHint
	PrefCheck(frame, page, "bountyZone", L.OPTIONS_BOUNTY_ZONE, L.LOOK_HINT_ZONE, 0, -112)
	PrefCheck(frame, page, "followMine", L.OPTIONS_FOLLOW_MINE, L.LOOK_HINT_FOLLOW, 0, -152)
	PrefCheck(frame, page, "followInstances", L.OPTIONS_FOLLOW_INSTANCES, nil, 26, -192)

	Section(page, L.LOOK_SEC_TAKE, RIGHT, 0)
	PrefCheck(frame, page, "bountyProof", L.OPTIONS_BOUNTY_PROOF, L.LOOK_HINT_PROOF, RIGHT, -30)
	Section(page, L.LOOK_SEC_OFFER, RIGHT, -88)
	PrefCheck(frame, page, "campOffer", L.OPTIONS_CAMP, L.LOOK_HINT_CAMP, RIGHT, -118)
end

local function BuildTestsSavages(frame, page)
	local intro = Look.Text(page, 11, "sand")
	intro:SetPoint("TOPLEFT", 0, 0)
	intro:SetWidth(640)
	intro:SetWordWrap(true)
	intro:SetText(L.OPTIONS_TESTS_HINT)
	frame.testsIntro = intro
	local names = ns.Alerts and ns.Alerts.TestNames and ns.Alerts.TestNames() or nil
	if type(names) ~= "table" or #names == 0 then
		local none = Look.Text(page, 12, "bone")
		none:SetPoint("TOPLEFT", 0, -36)
		none:SetText(L.TEST_UNAVAILABLE)
		return
	end
	-- Two columns of groups, two buttons a line; a gold dot on the tests
	-- that go through the real game.
	local groups, order = {}, {}
	for _, test in ipairs(names) do
		if not groups[test.group] then
			groups[test.group] = {}
			order[#order + 1] = test.group
		end
		table.insert(groups[test.group], test)
	end
	local width, gap = 164, 8
	local columnY = { -34, -34 }
	frame.testButtons = {}
	for index, group in ipairs(order) do
		local column = (index - 1) % 2 + 1
		local x = (column - 1) * (2 * width + gap + 20)
		local title = Look.Section(page, group, 14)
		title:SetPoint("TOPLEFT", x, columnY[column])
		title:SetWidth(2 * width + gap)
		columnY[column] = columnY[column] - 24
		for position, test in ipairs(groups[group]) do
			local button = Look.Button(page, test.label or test.name, width, 20)
			local slot = (position - 1) % 2
			button:SetPoint("TOPLEFT", x + slot * (width + gap), columnY[column])
			if slot == 1 or position == #groups[group] then columnY[column] = columnY[column] - 24 end
			button:SetScript("OnClick", function() ns.Alerts.Test(test.name) end)
			if test.real then
				local dot = Look.Disc(button, 6, "gold", "OVERLAY", 0)
				dot:SetPoint("RIGHT", -6, 0)
			end
			frame.testButtons[#frame.testButtons + 1] = button
		end
		columnY[column] = columnY[column] - 6
	end
	local real = Look.Text(page, 10, "muted")
	real:SetPoint("TOPLEFT", 2 * width + gap + 20, columnY[2] - 4)
	real:SetWidth(2 * width + gap)
	real:SetWordWrap(true)
	real:SetText(L.OPTIONS_TESTS_REAL)
	local slash = Look.Text(page, 10, "muted")
	slash:SetPoint("TOPLEFT", 0, math.min(columnY[1], columnY[2]) - 26)
	slash:SetText(L.LOOK_TESTS_SLASH)
end

-- The head of the tab (its title and the bar of the four pages) and the
-- pages under it. Returns the General page, where Options.lua builds the
-- window's and the chat's settings.
function UI.BuildOptionPagesSavages(frame)
	local pages = {}
	frame.pages = pages
	local title = Look.Text(frame, 30, "bone", true)
	title:SetPoint("TOPLEFT", 8, -2)
	title:SetText(L.TAB_OPTIONS)
	local sub = Look.Text(frame, 10, "muted")
	sub:SetPoint("TOPLEFT", 8, -42)
	sub:SetText(L.LOOK_OPTIONS_SUB)
	frame.pageBar = Look.Seg(frame, {
		{ value = "general", text = L.OPTIONS_TAB_GENERAL }, { value = "animations", text = L.OPTIONS_TAB_ANIMATIONS },
		{ value = "bounties", text = L.OPTIONS_TAB_BOUNTIES }, { value = "tests", text = L.OPTIONS_TAB_TESTS },
	}, function(value) UI.SelectOptionPage(frame, value) end, true)
	frame.pageBar.frame:SetPoint("TOPRIGHT", 0, -10)
	for _, key in ipairs({ "general", "animations", "bounties", "tests" }) do
		local page = CreateFrame("Frame", nil, frame)
		page:SetPoint("TOPLEFT", 8, key == "tests" and -74 or -86)
		page:SetPoint("BOTTOMRIGHT", 0, 0)
		page:Hide()
		pages[key] = page
	end

	-- The look, on top of General's left column, and the line that says a
	-- reload is wanted, with its button.
	local general = pages.general
	Section(general, L.OPTIONS_LOOK, 0, 0)
	local look = Look.Seg(general, {
		{ value = "savages", text = L.OPTIONS_LOOK_SAVAGES }, { value = "classic", text = L.OPTIONS_LOOK_CLASSIC },
	}, function(value)
		Prefs.Set("look", value)
		UI.Refresh()
	end, true)
	look.frame:SetPoint("TOPLEFT", 0, -30)
	frame.lookGroup = look
	local note = Look.Text(general, 10, "muted")
	note:SetPoint("TOPLEFT", 0, -62)
	note:SetText(L.OPTIONS_LOOK_HINT)
	frame.lookHint = note
	local line = CreateFrame("Frame", nil, general)
	line:SetPoint("TOPLEFT", 0, -76)
	line:SetSize(COLUMN, 24)
	line.text = Look.Text(line, 11, "gold")
	line.text:SetPoint("LEFT", 0, 0)
	line.text:SetText(L.LOOK_RELOAD_LINE)
	local reload = Look.Button(line, L.LOOK_RELOAD, nil, 22, "main")
	reload:SetPoint("LEFT", line.text, "RIGHT", 10, 0)
	reload:SetScript("OnClick", Reload)
	line:Hide()
	frame.reloadLine, frame.reloadButton = line, reload

	BuildAnimationsSavages(frame, pages.animations)
	BuildBountiesSavages(frame, pages.bounties)
	BuildTestsSavages(frame, pages.tests)
	UI.SelectOptionPage(frame, frame.page or "general")
	return general
end
