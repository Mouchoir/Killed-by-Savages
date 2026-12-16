local _, ns = ...

--------------------------------------------------------------------------------
-- Bounties tab: the prices the guild put on enemy heads (see Bounty).
-- Open, filled lately, or all; under the list, the one chosen: who put it,
-- how it pays, its pot, its kills with their proof, what this account owes
-- or is owed for it. Any member puts a price from here, from the Hunt tab
-- or from the camp proposal; any member gives to a pot.
--
-- In the Savages look the tab has its own head (how many heads are priced,
-- the gold promised, the views, "Put a price"), the list in the board's
-- type, and what Classic shows under the list goes to the card on the
-- right. The forms are drawn in that look too.
--
-- Buttons and edit boxes only, as everywhere in the addon.
--------------------------------------------------------------------------------

local Util = ns.Util
local Theme = ns.Theme
local Identity = ns.Identity
local Bounty = ns.Bounty
local Watch = ns.BountyWatch
local ListView = ns.ListView
local Look = ns.Look
local L = ns.L
local UI = ns.UI

local GOLD = 10000
local INNER = 12
local LIST_HEIGHT = 176
local DIALOG = "KilledBySavagesBountyDialog"
local DURATIONS = {
	{ value = 1, key = "BOUNTY_DAYS_1" }, { value = 3, key = "BOUNTY_DAYS_3" }, { value = 7, key = "BOUNTY_DAYS_7" },
	{ value = 30, key = "BOUNTY_MONTH" }, { value = 0, key = "BOUNTY_FOREVER" },
}
local CLAIM_TEXT = { alone = "CLAIM_ALONE", witnessed = "CLAIM_WITNESSED", validated = "CLAIM_VALIDATED", contested = "CLAIM_CONTESTED",
	free = "CLAIM_FREE" }
local STATUS_TEXT = { filled = "BOUNTY_STATUS_FILLED", withdrawn = "BOUNTY_STATUS_WITHDRAWN", expired = "BOUNTY_STATUS_EXPIRED" }

--------------------------------------------------------------------------------
-- Words
--------------------------------------------------------------------------------

-- Gold as the board writes it: "30 po", "5 po 50 pa", or "for honor".
function UI.Money(copper)
	copper = tonumber(copper) or 0
	if copper <= 0 then return L.MONEY_HONOR end
	local gold = math.floor(copper / GOLD)
	local silver = math.floor((copper % GOLD) / 100)
	if gold > 0 and silver > 0 then return L.MONEY_GOLD_SILVER:format(gold, silver) end
	if gold > 0 then return L.MONEY_GOLD:format(gold) end
	return L.MONEY_SILVER:format(silver)
end

-- A price in a cell too narrow to write it on one line (1.0.14, ListView's
-- shorter): "/ kill" goes under the amount, small and grey; an amount too
-- wide alone puts its silver under its gold too, in gold all the same.
function UI.PriceLines(copper, perKill)
	local each = perKill and L.LOOK_PER_KILL or "%s"
	local kill = each:format(""):match("%S.*")
	local lines = { { UI.Money(copper), kill } }
	local silver = copper % GOLD
	if copper <= 0 then
		lines[2] = { L.LOOK_HONOR, kill }
	elseif copper > GOLD and silver >= 100 then
		lines[2] = { UI.Money(copper - silver), each:format(Look.Code("gold") .. UI.Money(silver) .. "|r") }
	end
	return lines
end

-- The same where a row has one line (the Classic look): the honor in one
-- word, gold and silver as they are said, "5 po 50".
function UI.PriceSaid(copper)
	local silver = copper % GOLD
	if copper <= 0 then return { { L.LOOK_HONOR } } end
	if copper < GOLD or silver < 100 then return {} end
	return { { UI.Money(copper - silver) .. " " .. math.floor(silver / 100) } }
end

function UI.Ago(seconds)
	seconds = math.max(0, math.floor(tonumber(seconds) or 0))
	if seconds < 60 then return L.AGO_SECONDS:format(seconds) end
	if seconds < 3600 then return L.AGO_MINUTES:format(math.floor(seconds / 60)) end
	if seconds < 86400 then return L.AGO_HOURS:format(math.floor(seconds / 3600)) end
	return L.AGO_DAYS:format(math.floor(seconds / 86400))
end

-- In how many seconds UI.Ago's text for an age changes: at its next whole
-- second, minute, hour or day.
function UI.AgoNext(seconds)
	seconds = math.max(0, math.floor(tonumber(seconds) or 0))
	local step = seconds < 60 and 1 or seconds < 3600 and 60 or seconds < 86400 and 3600 or 86400
	return step - seconds % step
end

local function NameOf(tail)
	if not tail then return "?" end
	if Bounty.demoNames and Bounty.demoNames[tail] then return Bounty.demoNames[tail] end
	local member = Identity.MemberByTail(tail)
	if member and member.name then return member.name end
	local info = ns.Stats.AuthorInfo("Player-" .. tail)
	return info and info.name or tail
end
UI.NameOfTail = NameOf

local function Label(parent, text, font, color)
	local label = parent:CreateFontString(nil, "OVERLAY", font or "GameFontHighlightSmall")
	label:SetTextColor(Theme.Color(color or "head"))
	label:SetJustifyH("LEFT")
	if text then label:SetText(text) end
	return label
end

local function Box(parent, width, letters, numeric)
	local box = Theme.TryCreate("EditBox", nil, parent, { "InputBoxTemplate" })
	box:SetSize(width, 20)
	box:SetAutoFocus(false)
	box:SetMaxLetters(letters)
	if numeric then
		if box.SetNumeric then box:SetNumeric(true) end
		if box.SetJustifyH then box:SetJustifyH("CENTER") end
	elseif box.SetTextInsets then
		box:SetTextInsets(4, 4, 0, 0)
	end
	box:SetScript("OnEnterPressed", function(self) self:ClearFocus() end)
	box:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
	return box
end

local function Leather(parent)
	local panel = CreateFrame("Frame", nil, parent, "BackdropTemplate")
	Theme.Panel(panel, 14, 4)
	Theme.Parchment(panel, 0.16)
	return panel
end

local function Status(bounty)
	if bounty.status == "open" then
		if not bounty.ends then return L.BOUNTY_ENDS_NEVER end
		return Theme.Time(bounty.ends)
	end
	return L[STATUS_TEXT[bounty.status] or "BOUNTY_STATUS_EXPIRED"]
end

-- The last word of a target, as the list and the card write it; the board
-- is drawn again when it reads differently: "near" or "in your zone" that
-- gets old, an age that moves on (UI.Due).
local function SeenText(bounty)
	local presence, signal, untilAt = Watch.Presence(bounty)
	UI.Due(untilAt)
	if presence == "near" then return L.BOUNTY_PRESENCE_NEAR end
	signal = signal or Watch.LastSignal(bounty.target)
	if not signal then return "" end
	local where = presence == "zone" and L.BOUNTY_PRESENCE_ZONE or (Watch.MapName(signal.mapID) or L.BOUNTY_PRESENCE_ELSEWHERE)
	local now = Util.Now()
	UI.Due(now + UI.AgoNext(now - signal.t))
	return L.BOUNTY_SEEN_AGO:format(where, UI.Ago(now - signal.t))
end

--------------------------------------------------------------------------------
-- The dialog: a price on a head, or a share of a pot
--------------------------------------------------------------------------------

local dialog

-- The enemies of the journals whose name holds the text typed.
local function Enemies(text)
	local list, seen = {}, {}
	local wanted = (text or ""):lower()
	if #wanted < 2 then return list end
	local sources = { ns.Stats.Victims("all", "w"), ns.Stats.Killers("all", "w") }
	for _, source in ipairs(sources) do
		for _, enemy in ipairs(source) do
			local tail, name = enemy.tail, enemy.name
			if tail and type(name) == "string" and not seen[tail] and name:lower():find(wanted, 1, true) then
				seen[tail] = true
				list[#list + 1] = { tail = tail, name = name, class = enemy.class, race = enemy.race, level = enemy.level, count = enemy.count or 0 }
			end
		end
	end
	table.sort(list, function(a, b)
		if a.count ~= b.count then return a.count > b.count end
		return a.name < b.name
	end)
	for index = #list, 4, -1 do list[index] = nil end
	return list
end

-- The player in target, when it is an enemy player.
local function TargetOf(unit)
	if Util.Get(UnitIsPlayer, unit) ~= true then return nil end
	local guid = Identity.PlainGuid(unit)
	local facts = guid and Identity.PlayerFacts(guid)
	if not facts or not facts.tail or not Identity.IsEnemy(facts) then return nil end
	-- The game may raise a player's level in a battleground: none is taken there.
	local level = Util.Bucket() ~= "bg" and facts.level or nil
	return { tail = facts.tail, name = facts.name, class = facts.class, race = facts.race, level = level, sex = facts.sex }
end
UI.BountyTargetOf = TargetOf

local function Copper(goldBox, silverBox)
	local gold = tonumber(goldBox:GetText()) or 0
	local silver = tonumber(silverBox:GetText()) or 0
	return math.floor(gold) * GOLD + math.floor(silver) * 100
end

local function SetCopper(goldBox, silverBox, copper)
	copper = tonumber(copper) or 0
	goldBox:SetText(tostring(math.floor(copper / GOLD)))
	silverBox:SetText(tostring(math.floor((copper % GOLD) / 100)))
end

local function ShowError(text)
	dialog.error:SetText(text or "")
end

local function ChooseTarget(target)
	dialog.target = target
	dialog.name:SetText(target and target.name or "")
	for _, button in ipairs(dialog.suggestions) do button:Hide() end
	ShowError()
end

local function Suggest()
	local typed = dialog.name:GetText() or ""
	if dialog.target and dialog.target.name == typed then return end
	dialog.target = nil
	local list = Enemies(typed)
	for index, button in ipairs(dialog.suggestions) do
		local enemy = list[index]
		if enemy then
			button.enemy = enemy
			local level = type(enemy.level) == "number" and (" (" .. enemy.level .. ")") or ""
			button:SetLabel(enemy.name .. level)
			if button.SetEnemy then button:SetEnemy(enemy) end
			button:Show()
		else
			button:Hide()
		end
	end
end

local function BuildPost(parent)
	local post = CreateFrame("Frame", nil, parent)
	post:SetAllPoints()
	local title = Label(post, L.BOUNTY_POST_TITLE, "GameFontNormalLarge", "gold")
	title:SetPoint("TOP", 0, -14)

	Label(post, L.BOUNTY_TARGET):SetPoint("TOPLEFT", INNER + 4, -50)
	dialog.name = Box(post, 250, 40)
	dialog.name:SetPoint("TOPLEFT", 110, -46)
	dialog.name:SetScript("OnTextChanged", function(_, userInput) if userInput then Suggest() end end)
	local mine = Theme.DarkButton(post, L.BOUNTY_MY_TARGET, 130, 22)
	mine:SetPoint("LEFT", dialog.name, "RIGHT", 12, 0)
	mine:SetScript("OnClick", function()
		local target = TargetOf("target")
		if target then ChooseTarget(target) else ShowError(L.BOUNTY_ERR_TARGET) end
	end)
	dialog.suggestions = {}
	for index = 1, 3 do
		local button = Theme.DarkButton(post, "", 250, 20)
		button:SetPoint("TOPLEFT", 110, -46 - index * 22)
		button:SetScript("OnClick", function(self) ChooseTarget(self.enemy) end)
		button:Hide()
		dialog.suggestions[index] = button
	end
	local hint = Label(post, L.BOUNTY_TARGET_HINT, nil, "muted")
	hint:SetPoint("TOPLEFT", 110, -70)
	dialog.targetHint = hint

	Label(post, L.BOUNTY_REWARD):SetPoint("TOPLEFT", INNER + 4, -142)
	dialog.gold = Box(post, 60, 4, true)
	dialog.gold:SetPoint("TOPLEFT", 110, -138)
	Label(post, "po", nil, "gold"):SetPoint("LEFT", dialog.gold, "RIGHT", 6, 0)
	dialog.silver = Box(post, 34, 2, true)
	dialog.silver:SetPoint("LEFT", dialog.gold, "RIGHT", 34, 0)
	Label(post, "pa", nil, "muted"):SetPoint("LEFT", dialog.silver, "RIGHT", 6, 0)
	local rewardHint = Label(post, L.BOUNTY_REWARD_HINT, nil, "muted")
	rewardHint:SetPoint("LEFT", dialog.silver, "RIGHT", 30, 0)
	rewardHint:SetPoint("RIGHT", post, "RIGHT", -INNER, 0)

	Label(post, L.BOUNTY_DURATION):SetPoint("TOPLEFT", INNER + 4, -176)
	local durations = {}
	for _, duration in ipairs(DURATIONS) do durations[#durations + 1] = { value = duration.value, text = L[duration.key], width = 80 } end
	dialog.days = Theme.ButtonGroup(post, durations, 80, function(value) dialog.daysValue = value end)
	dialog.days.buttons[1]:SetPoint("TOPLEFT", 110, -172)

	Label(post, L.BOUNTY_PAYMENT):SetPoint("TOPLEFT", INNER + 4, -208)
	dialog.mode = Theme.ButtonGroup(post, {
		{ value = "1", text = L.BOUNTY_ONCE, width = 96 }, { value = "k", text = L.BOUNTY_EACH_KILL, width = 120 },
	}, 96, function(value)
		dialog.modeValue = value
		for _, button in ipairs(dialog.max.buttons) do button:SetEnabled(value == "k") end
	end)
	dialog.mode.buttons[1]:SetPoint("TOPLEFT", 110, -204)
	local atMost = Label(post, L.BOUNTY_MAX_KILLS, nil, "muted")
	atMost:SetPoint("TOPLEFT", 342, -208)
	dialog.max = Theme.ButtonGroup(post, {
		{ value = 3, text = "3", width = 34 }, { value = 5, text = "5", width = 34 }, { value = 10, text = "10", width = 34 },
	}, 34, function(value) dialog.maxValue = value end)
	dialog.max.buttons[1]:SetPoint("TOPLEFT", 392, -204)
	Label(post, L.BOUNTY_KILLS, nil, "muted"):SetPoint("TOPLEFT", 512, -208)

	Label(post, L.BOUNTY_NOTE):SetPoint("TOPLEFT", INNER + 4, -240)
	dialog.note = Box(post, 400, ns.Records.NOTE_MAX)
	dialog.note:SetPoint("TOPLEFT", 110, -236)

	local rule = Label(post, L.BOUNTY_RULE, nil, "muted")
	rule:SetPoint("TOPLEFT", INNER + 4, -268)
	rule:SetPoint("RIGHT", post, "RIGHT", -INNER, 0)
	rule:SetWordWrap(true)

	local confirm = Theme.DarkButton(post, L.BOUNTY_POST, 130, 22)
	confirm:SetPoint("BOTTOMRIGHT", -INNER, INNER)
	confirm:SetScript("OnClick", function() UI.SubmitBountyForm() end)
	local cancel = Theme.DarkButton(post, L.BOUNTY_CANCEL, 100, 22)
	cancel:SetPoint("RIGHT", confirm, "LEFT", -8, 0)
	cancel:SetScript("OnClick", function() dialog:Hide() end)
	dialog.post = post
end

local function BuildPot(parent)
	local pot = CreateFrame("Frame", nil, parent)
	pot:SetAllPoints()
	local title = Label(pot, L.BOUNTY_POT_FORM_TITLE, "GameFontNormalLarge", "gold")
	title:SetPoint("TOP", 0, -14)
	dialog.potText = Label(pot, nil, "GameFontHighlight", "text")
	dialog.potText:SetPoint("TOPLEFT", INNER + 4, -50)
	dialog.potText:SetPoint("RIGHT", pot, "RIGHT", -INNER, 0)
	Label(pot, L.BOUNTY_MY_SHARE):SetPoint("TOPLEFT", INNER + 4, -86)
	dialog.shareGold = Box(pot, 60, 4, true)
	dialog.shareGold:SetPoint("TOPLEFT", 110, -82)
	Label(pot, "po", nil, "gold"):SetPoint("LEFT", dialog.shareGold, "RIGHT", 6, 0)
	dialog.shareSilver = Box(pot, 34, 2, true)
	dialog.shareSilver:SetPoint("LEFT", dialog.shareGold, "RIGHT", 34, 0)
	Label(pot, "pa", nil, "muted"):SetPoint("LEFT", dialog.shareSilver, "RIGHT", 6, 0)
	local rule = Label(pot, L.BOUNTY_POT_RULE, nil, "muted")
	rule:SetPoint("TOPLEFT", INNER + 4, -120)
	rule:SetPoint("RIGHT", pot, "RIGHT", -INNER, 0)
	rule:SetWordWrap(true)
	local confirm = Theme.DarkButton(pot, L.BOUNTY_CONFIRM, 110, 22)
	confirm:SetPoint("BOTTOMRIGHT", -INNER, INNER)
	confirm:SetScript("OnClick", function() UI.SubmitPotForm(false) end)
	local takeBack = Theme.DarkButton(pot, L.BOUNTY_TAKE_BACK, 150, 22)
	takeBack:SetPoint("RIGHT", confirm, "LEFT", -8, 0)
	takeBack:SetScript("OnClick", function() UI.SubmitPotForm(true) end)
	local cancel = Theme.DarkButton(pot, L.BOUNTY_CANCEL, 100, 22)
	cancel:SetPoint("RIGHT", takeBack, "LEFT", -8, 0)
	cancel:SetScript("OnClick", function() dialog:Hide() end)
	dialog.pot = pot
end

--------------------------------------------------------------------------------
-- The same dialog in the Savages look: the client's frame with the form's
-- name in its title bar, a label column and the fields beside it.
--------------------------------------------------------------------------------

local S_LABEL, S_FIELD = 24, 126   -- the labels' left, the fields' left
local S_POST = { 520, 312 }
local S_POT = { 420, 236 }

local function SLabel(parent, text, y)
	local label = Look.Text(parent, 12, "gold")
	label:SetPoint("TOPLEFT", S_LABEL, y)
	label:SetText(text)
	return label
end

-- A candidate under the target's box: its face, its name, its class and
-- level, and what the guild knows of it.
local function Candidate(parent, index)
	local button = CreateFrame("Button", nil, parent, "BackdropTemplate")
	button:SetSize(340, 24)
	button:SetPoint("TOPLEFT", S_FIELD, -40 - 24 - (index - 1) * 24)
	Look.Box(button, { 0.07, 0.055, 0.045, 0.98 }, "lineStrong")
	local light = button:CreateTexture(nil, "HIGHLIGHT")
	light:SetPoint("TOPLEFT", 1, -1)
	light:SetPoint("BOTTOMRIGHT", -1, 1)
	light:SetColorTexture(0.549, 0.086, 0.118, 0.4)
	button.face = Look.Face(button, 18)
	button.face:SetPoint("LEFT", 6, 0)
	button.label = Look.Text(button, 11, "bone")
	button.label:SetPoint("LEFT", 32, 0)
	button.class = Look.Text(button, 10, "sand")
	button.class:SetPoint("LEFT", button.label, "RIGHT", 8, 0)
	button.note = Look.Text(button, 10, "muted")
	button.note:SetPoint("RIGHT", -8, 0)
	button.note:SetJustifyH("RIGHT")
	function button:SetLabel(value) self.label:SetText(value or "") end
	function button:SetEnemy(enemy)
		self.face:Set(enemy.race, enemy.sex, enemy.class)
		self.label:SetText(enemy.name or "")
		local className = Look.ClassName(enemy.class, enemy.sex)
		if className then
			local r, g, b = Theme.ClassColor(enemy.class)
			self.class:SetText(className .. (type(enemy.level) == "number" and (" " .. enemy.level) or ""))
			self.class:SetTextColor(r, g, b)
		else
			self.class:SetText("")
		end
		self.note:SetText(enemy.count and enemy.count > 0 and L.LOOK_KILLED_TIMES:format(enemy.count) or "")
	end
	button:SetFrameLevel(parent:GetFrameLevel() + 10)
	button:Hide()
	return button
end

local function BuildSavagesPost(parent)
	local post = CreateFrame("Frame", nil, parent)
	post:SetAllPoints()

	SLabel(post, L.BOUNTY_TARGET, -44)
	dialog.name = Look.Input(post, 260, 24, 40, false, L.BOUNTY_TARGET_HINT)
	dialog.name:SetPoint("TOPLEFT", S_FIELD, -40)
	dialog.name.onText = function(_, userInput) if userInput then Suggest() end end
	local mine = Look.Button(post, L.BOUNTY_MY_TARGET, nil, 22)
	mine:SetPoint("LEFT", dialog.name, "RIGHT", 8, 0)
	mine:SetScript("OnClick", function()
		local target = TargetOf("target")
		if target then ChooseTarget(target) else ShowError(L.BOUNTY_ERR_TARGET) end
	end)
	dialog.suggestions = {}
	for index = 1, 3 do
		local button = Candidate(post, index)
		button:SetScript("OnClick", function(self) ChooseTarget(self.enemy) end)
		dialog.suggestions[index] = button
	end

	SLabel(post, L.BOUNTY_REWARD, -80)
	dialog.gold = Look.Input(post, 56, 22, 4, true)
	dialog.gold:SetPoint("TOPLEFT", S_FIELD, -76)
	local po = Look.Text(post, 10, "gold")
	po:SetPoint("LEFT", dialog.gold, "RIGHT", 6, 0)
	po:SetText(L.LOOK_GOLD_SHORT)
	dialog.silver = Look.Input(post, 40, 22, 2, true)
	dialog.silver:SetPoint("LEFT", po, "RIGHT", 8, 0)
	local pa = Look.Text(post, 10, "sand")
	pa:SetPoint("LEFT", dialog.silver, "RIGHT", 6, 0)
	pa:SetText(L.LOOK_SILVER_SHORT)
	local rewardHint = Look.Text(post, 10, "muted")
	rewardHint:SetPoint("LEFT", pa, "RIGHT", 12, 0)
	rewardHint:SetPoint("RIGHT", post, "RIGHT", -22, 0)
	rewardHint:SetWordWrap(true)
	rewardHint:SetText(L.BOUNTY_REWARD_HINT)

	SLabel(post, L.BOUNTY_DURATION, -116)
	local durations = {}
	for _, duration in ipairs(DURATIONS) do durations[#durations + 1] = { value = duration.value, text = L[duration.key] } end
	dialog.days = Look.Seg(post, durations, function(value) dialog.daysValue = value end, true)
	dialog.days.frame:SetPoint("TOPLEFT", S_FIELD, -110)

	SLabel(post, L.BOUNTY_PAYMENT, -152)
	dialog.mode = Look.Seg(post, {
		{ value = "1", text = L.BOUNTY_ONCE }, { value = "k", text = L.BOUNTY_EACH_KILL },
	}, function(value)
		dialog.modeValue = value
		for _, button in ipairs(dialog.max.buttons) do button:SetEnabled(value == "k") end
		dialog.ShowMode(value)
	end, true)
	dialog.mode.frame:SetPoint("TOPLEFT", S_FIELD, -146)
	local atMost = Look.Text(post, 10, "muted")
	atMost:SetPoint("LEFT", dialog.mode.frame, "RIGHT", 10, 0)
	atMost:SetText(L.BOUNTY_MAX_KILLS)
	dialog.max = Look.Seg(post, {
		{ value = 3, text = "3" }, { value = 5, text = "5" }, { value = 10, text = "10" },
	}, function(value) dialog.maxValue = value end)
	dialog.max.frame:SetPoint("LEFT", atMost, "RIGHT", 8, 0)
	local kills = Look.Text(post, 10, "muted")
	kills:SetPoint("LEFT", dialog.max.frame, "RIGHT", 8, 0)
	kills:SetText(L.BOUNTY_KILLS)
	-- How many kills it pays shows only for a bounty paid at each kill.
	function dialog.ShowMode(value)
		local each = value == "k"
		atMost:SetShown(each)
		kills:SetShown(each)
		dialog.max.frame:SetShown(each)
	end

	SLabel(post, L.BOUNTY_NOTE, -188)
	dialog.note = Look.Input(post, 300, 24, ns.Records.NOTE_MAX)
	dialog.note:SetPoint("TOPLEFT", S_FIELD, -184)
	local count = Look.Text(post, 10, "muted")
	count:SetPoint("LEFT", dialog.note, "RIGHT", 8, 0)
	dialog.noteCount = count
	dialog.note.onText = function(self)
		count:SetText(("%d / %d"):format(#(self:GetText() or ""), ns.Records.NOTE_MAX))
	end
	dialog.note.onText(dialog.note)

	local rule = Look.Text(post, 10, "muted")
	rule:SetPoint("TOPLEFT", S_LABEL, -222)
	rule:SetPoint("RIGHT", post, "RIGHT", -22, 0)
	rule:SetWordWrap(true)
	rule:SetText(L.BOUNTY_RULE)

	local confirm = Look.Button(post, L.BOUNTY_POST, nil, 24, "main")
	confirm:SetPoint("BOTTOMRIGHT", -22, 16)
	confirm:SetScript("OnClick", function() UI.SubmitBountyForm() end)
	local cancel = Look.Button(post, L.BOUNTY_CANCEL, nil, 24)
	cancel:SetPoint("RIGHT", confirm, "LEFT", -8, 0)
	cancel:SetScript("OnClick", function() dialog:Hide() end)
	dialog.post = post
end

local function BuildSavagesPot(parent)
	local pot = CreateFrame("Frame", nil, parent)
	pot:SetAllPoints()
	dialog.potText = Look.Text(pot, 12, "sand")
	dialog.potText:SetPoint("TOPLEFT", S_LABEL, -40)
	dialog.potText:SetPoint("RIGHT", pot, "RIGHT", -22, 0)
	dialog.potText:SetWordWrap(true)
	SLabel(pot, L.BOUNTY_MY_SHARE, -84)
	dialog.shareGold = Look.Input(pot, 56, 22, 4, true)
	dialog.shareGold:SetPoint("TOPLEFT", S_FIELD - 20, -80)
	local po = Look.Text(pot, 10, "gold")
	po:SetPoint("LEFT", dialog.shareGold, "RIGHT", 6, 0)
	po:SetText(L.LOOK_GOLD_SHORT)
	dialog.shareSilver = Look.Input(pot, 40, 22, 2, true)
	dialog.shareSilver:SetPoint("LEFT", po, "RIGHT", 8, 0)
	local pa = Look.Text(pot, 10, "sand")
	pa:SetPoint("LEFT", dialog.shareSilver, "RIGHT", 6, 0)
	pa:SetText(L.LOOK_SILVER_SHORT)
	local rule = Look.Text(pot, 10, "muted")
	rule:SetPoint("TOPLEFT", S_LABEL, -116)
	rule:SetPoint("RIGHT", pot, "RIGHT", -22, 0)
	rule:SetWordWrap(true)
	rule:SetText(L.BOUNTY_POT_RULE)
	local confirm = Look.Button(pot, L.BOUNTY_CONFIRM, nil, 24, "main")
	confirm:SetPoint("BOTTOMRIGHT", -22, 16)
	confirm:SetScript("OnClick", function() UI.SubmitPotForm(false) end)
	local takeBack = Look.Button(pot, L.BOUNTY_TAKE_BACK, nil, 24)
	takeBack:SetPoint("RIGHT", confirm, "LEFT", -8, 0)
	takeBack:SetScript("OnClick", function() UI.SubmitPotForm(true) end)
	local cancel = Look.Button(pot, L.BOUNTY_CANCEL, nil, 24)
	cancel:SetPoint("RIGHT", takeBack, "LEFT", -8, 0)
	cancel:SetScript("OnClick", function() dialog:Hide() end)
	dialog.takeBack = takeBack
	dialog.pot = pot
end

local function SavagesDialog()
	dialog = CreateFrame("Frame", DIALOG, UIParent, "BackdropTemplate")
	dialog.savages = true
	dialog:SetSize(S_POST[1], S_POST[2])
	dialog:SetPoint("CENTER", 0, 40)
	dialog:SetFrameStrata("DIALOG")
	dialog:SetToplevel(true)
	dialog:EnableMouse(true)
	dialog:SetMovable(true)
	dialog:RegisterForDrag("LeftButton")
	dialog:SetScript("OnDragStart", function(self) self:StartMoving() end)
	dialog:SetScript("OnDragStop", function(self) self:StopMovingOrSizing() end)
	Look.Frame(dialog)
	local title = dialog:CreateFontString(nil, "OVERLAY", "GameFontNormal")
	title:SetPoint("TOPLEFT", 26, -4)
	title:SetPoint("TOPRIGHT", -26, -4)
	title:SetJustifyH("CENTER")
	dialog.titleText = title
	local close = Theme.TryCreate("Button", nil, dialog, { "UIPanelCloseButton" })
	close:SetPoint("TOPRIGHT", 1, 0)
	close:SetFrameLevel(dialog:GetFrameLevel() + 20)
	close:SetScript("OnClick", function() dialog:Hide() end)
	dialog.error = Look.Text(dialog, 11, "blood")
	dialog.error:SetPoint("BOTTOMLEFT", S_LABEL, 21)
	dialog.error:SetPoint("RIGHT", dialog, "RIGHT", -240, 0)
	dialog.error:SetWordWrap(true)
	BuildSavagesPost(dialog)
	BuildSavagesPot(dialog)
	-- Each form at its size, its name in the title bar.
	function dialog.Fit(kind, bounty)
		local size = kind == "pot" and S_POT or S_POST
		dialog:SetSize(size[1], size[2])
		title:SetText(kind == "pot" and L.BOUNTY_POT_FORM_TITLE or L.BOUNTY_POST_TITLE)
		if kind == "pot" and bounty then dialog.takeBack:SetShown(bounty.pot[Identity.me.tail] ~= nil) end
	end
	dialog:Hide()
	if type(UISpecialFrames) == "table" then table.insert(UISpecialFrames, DIALOG) end
	return dialog
end

local function Dialog()
	if dialog then return dialog end
	if Look.Active() then return SavagesDialog() end
	dialog = CreateFrame("Frame", DIALOG, UIParent, "BackdropTemplate")
	dialog:SetSize(580, 340)
	dialog:SetPoint("CENTER", 0, 40)
	dialog:SetFrameStrata("DIALOG")
	dialog:SetToplevel(true)
	dialog:EnableMouse(true)
	dialog:SetMovable(true)
	dialog:RegisterForDrag("LeftButton")
	dialog:SetScript("OnDragStart", function(self) self:StartMoving() end)
	dialog:SetScript("OnDragStop", function(self) self:StopMovingOrSizing() end)
	Theme.Panel(dialog, 16, 4, { 0.07, 0.06, 0.05, 0.97 })
	Theme.Parchment(dialog, 0.12)
	dialog.error = dialog:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	dialog.error:SetPoint("BOTTOMLEFT", INNER + 4, INNER + 30)
	dialog.error:SetTextColor(1, 0.35, 0.3)
	BuildPost(dialog)
	BuildPot(dialog)
	dialog:Hide()
	if type(UISpecialFrames) == "table" then table.insert(UISpecialFrames, DIALOG) end
	return dialog
end

-- Opens the form to put a price on a head. target: { tail, name, class,
-- race, level, sex } or nil; preset: { copper, days, mode, max, note }.
function UI.OpenBountyForm(target, preset)
	Dialog()
	preset = preset or {}
	dialog.kind = "post"
	if dialog.Fit then dialog.Fit("post") end
	dialog.pot:Hide()
	dialog.post:Show()
	ChooseTarget(target)
	SetCopper(dialog.gold, dialog.silver, preset.copper or 0)
	dialog.daysValue = preset.days or 7
	dialog.days:Select(dialog.daysValue)
	dialog.modeValue = preset.mode or "1"
	dialog.mode:Select(dialog.modeValue)
	dialog.maxValue = preset.max or 5
	dialog.max:Select(dialog.maxValue)
	for _, button in ipairs(dialog.max.buttons) do button:SetEnabled(dialog.modeValue == "k") end
	if dialog.ShowMode then dialog.ShowMode(dialog.modeValue) end
	dialog.note:SetText(preset.note or "")
	ShowError()
	dialog:Show()
	return dialog
end

function UI.SubmitBountyForm()
	if not dialog or dialog.kind ~= "post" then return nil end
	local target = dialog.target
	if not target then
		ShowError(L.BOUNTY_ERR_TARGET)
		return nil
	end
	local copper = Copper(dialog.gold, dialog.silver)
	if copper > ns.Records.MAX_COPPER then
		ShowError(L.BOUNTY_ERR_COPPER)
		return nil
	end
	local id, why = Bounty.Post(target, copper, dialog.daysValue, dialog.modeValue, dialog.modeValue == "k" and dialog.maxValue or nil,
		dialog.note:GetText())
	if not id and why == "poster" then
		local open = Bounty.ForTarget(target.tail)
		ShowError(L.BOUNTY_ERR_POSTER:format(open and NameOf(open.poster) or "?"))
		return nil
	elseif not id and why then
		ShowError(L.BOUNTY_ERR_OTHER:format(tostring(why)))
		return nil
	end
	ns.Print(L.BOUNTY_POSTED_CHAT:format(target.name or "?", UI.Money(copper)))
	dialog:Hide()
	if UI.SelectBounty and id then UI.SelectBounty(id) end
	return id or true
end

-- Opens the form to give to a bounty's pot.
function UI.OpenPotForm(bounty)
	Dialog()
	dialog.kind = "pot"
	dialog.bounty = bounty
	if dialog.Fit then dialog.Fit("pot", bounty) end
	dialog.post:Hide()
	dialog.pot:Show()
	local total, givers = Bounty.Pot(bounty)
	dialog.potText:SetText(L.BOUNTY_POT_FORM_TEXT:format(bounty.name or "?", UI.Money(total), givers))
	SetCopper(dialog.shareGold, dialog.shareSilver, bounty.pot[Identity.me.tail] or 0)
	ShowError()
	dialog:Show()
	return dialog
end

function UI.SubmitPotForm(takeBack)
	if not dialog or dialog.kind ~= "pot" or not dialog.bounty then return nil end
	local copper = takeBack and 0 or Copper(dialog.shareGold, dialog.shareSilver)
	if copper > ns.Records.MAX_COPPER then
		ShowError(L.BOUNTY_ERR_COPPER)
		return nil
	end
	local ok, why = Bounty.Share(dialog.bounty.id, copper)
	if not ok then
		ShowError(L.BOUNTY_ERR_OTHER:format(tostring(why)))
		return nil
	end
	ns.Print(L.BOUNTY_SHARED_CHAT:format(dialog.bounty.name or "?", UI.Money(copper)))
	dialog:Hide()
	return true
end

--------------------------------------------------------------------------------
-- The tab
--------------------------------------------------------------------------------

local tabFrame

local function Rows(view)
	local rows = {}
	for _, bounty in ipairs(Bounty.List(view)) do
		local total, givers = Bounty.Pot(bounty)
		local level = Bounty.Level(bounty)
		rows[#rows + 1] = {
			id = bounty.id, name = bounty.name or bounty.target, race = bounty.race, classFile = bounty.class,
			level = level, levelText = level and tostring(level) or "?",
			copper = bounty.copper, bountyText = UI.Money(bounty.copper), potCopper = total, givers = givers,
			potText = L.BOUNTY_GIVERS:format(UI.Money(total), givers), by = NameOf(bounty.poster),
			endsAt = bounty.ends or math.huge, endsText = Status(bounty), seenText = SeenText(bounty), changed = bounty.changed,
		}
	end
	return rows
end

-- How sure a claim is, in a few words (1.0.12): beaten by a kill proven
-- first; witnessed, by whom when a witness's line made it so; else its level.
local function ClaimState(claim)
	if claim.moot then return L.CLAIM_MOOT end
	if claim.level == "witnessed" and claim.witness then return L.CLAIM_WITNESSED_BY:format(NameOf(claim.witness)) end
	return L[CLAIM_TEXT[claim.level]] or ""
end

-- Whom a claim pays, then the shares contested (1.0.12), greyed in a line.
local function ClaimNames(claim, grey)
	local names = {}
	for _, person in ipairs(claim.beneficiaries) do
		local name = NameOf(person.tail)
		names[#names + 1] = person.hunter and L.BOUNTY_CLAIM_HUNTER:format(name) or name
	end
	for _, tail in ipairs(claim.out or {}) do
		local text = L.CLAIM_SHARE_OUT:format(NameOf(tail))
		names[#names + 1] = grey and ("|cff888888" .. text .. "|r") or text
	end
	return names
end

-- A claim's line: when, who, how sure.
local function ClaimText(claim)
	return L.BOUNTY_CLAIM_LINE:format(Theme.Time(claim.t), table.concat(ClaimNames(claim, true), ", ")) .. "  |cffbbaa88" .. ClaimState(claim)
		.. "|r"
end

-- The whole of it, for the tooltip of its line in the Classic look, which
-- a long list of names cuts: a name a line, then why it counts for nothing.
local function ClaimTip(claim)
	local text = table.concat(ClaimNames(claim, false), "\n")
	if claim.moot then text = text .. "\n" .. L.CLAIM_MOOT_TIP end
	return text
end

-- Lines held on one member's word for a bounty (1.0.12), or nil.
local function UnsureText(bounty)
	local count = bounty.unsure or 0
	if count <= 0 then return nil end
	return count == 1 and L.BOUNTY_UNSURE_ONE or L.BOUNTY_UNSURE_MANY:format(count)
end

--------------------------------------------------------------------------------
-- The shares of a claim (1.0.12): a small list under the button that opens
-- it, a row for each journal of the death whose share the character may
-- contest or give back; a click writes the word and closes it. Made of the
-- addon's own buttons, as the Options' pickers: the client's menus trip an
-- assertion on Forever. One list per panel; drawing the panel again closes
-- it, the button it hangs from being drawn again too.
--------------------------------------------------------------------------------

local function SharesToDecide(claim)
	for _, share in ipairs(Bounty.Shares(claim)) do
		if Bounty.MayDecideShare(claim, share.tail) then return true end
	end
	return false
end

local function CloseShares(owner)
	if owner and owner.shareList then owner.shareList:Hide() end
end

local function OpenShares(owner, anchor, claim, width)
	local list = owner.shareList
	if list and list:IsShown() and list.key == claim.key then
		list:Hide()
		return
	end
	local rows = {}
	for _, share in ipairs(Bounty.Shares(claim)) do
		if Bounty.MayDecideShare(claim, share.tail) then
			rows[#rows + 1] = { text = (share.out and L.CLAIM_SHARE_RESTORE or L.CLAIM_SHARE_CONTEST):format(NameOf(share.tail)), tail = share.tail,
				decision = share.out and "v" or "x" }
		end
	end
	if #rows == 0 then return end
	local savages = Look.Active()
	if not list then
		list = CreateFrame("Frame", nil, owner, "BackdropTemplate")
		if savages then
			Look.Box(list, { 0.07, 0.055, 0.045, 0.98 }, "button")
		else
			Theme.Panel(list, 12, 3, { 0.08, 0.06, 0.04, 0.98 }, Theme.COLORS.lit)
		end
		list:SetFrameLevel(owner:GetFrameLevel() + 30)
		list:EnableMouse(true)
		list.rows = {}
		owner.shareList = list
	end
	for position, spec in ipairs(rows) do
		local row = list.rows[position]
		if not row then
			row = savages and Look.Button(list, "", width - 8, 20) or ns.Filters.SmallButton(list, "", width - 8)
			row:SetPoint("TOPLEFT", 4, -4 - (position - 1) * 22)
			row:SetScript("OnClick", function(self)
				list:Hide()
				if self.claim and Bounty.DecideShare(self.claim, self.tail, self.decision) then UI.Refresh() end
			end)
			list.rows[position] = row
		end
		row:SetLabel(spec.text)
		row.claim, row.tail, row.decision = claim, spec.tail, spec.decision
		row:Show()
	end
	for position = #rows + 1, #list.rows do list.rows[position]:Hide() end
	list:SetSize(width, #rows * 22 + 6)
	list:ClearAllPoints()
	list:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 0, -2)
	list.key = claim.key
	list:Show()
end

local function BuildDetail(frame)
	local detail = Leather(frame)
	detail:SetPoint("TOPLEFT", frame.list.panel, "BOTTOMLEFT", 0, -6)
	detail:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", 0, 0)
	frame.detail = detail
	detail.pick = Label(detail, L.BOUNTY_PICK, "GameFontHighlight", "muted")
	detail.pick:SetPoint("CENTER")
	detail.title = Label(detail, nil, "GameFontNormalLarge", "gold")
	detail.title:SetPoint("TOPLEFT", INNER, -INNER)
	detail.posted = Label(detail, nil, nil, "text")
	detail.posted:SetPoint("TOPLEFT", detail.title, "BOTTOMLEFT", 0, -4)
	detail.mode = Label(detail, nil, nil, "muted")
	detail.mode:SetPoint("TOPLEFT", detail.posted, "BOTTOMLEFT", 0, -2)
	detail.note = Label(detail, nil, nil, "muted")
	detail.note:SetPoint("TOPLEFT", detail.mode, "BOTTOMLEFT", 0, -2)
	detail.note:SetWidth(360)
	detail.note:SetWordWrap(false)
	detail.claimsTitle = Label(detail, L.BOUNTY_CLAIMS_TITLE, "GameFontNormal", "head")
	detail.claimsTitle:SetPoint("TOPLEFT", INNER, -86)
	detail.claims = {}
	for index = 1, 3 do
		local line = Label(detail, nil, nil, "text")
		line:SetPoint("TOPLEFT", INNER, -86 - index * 22)
		line:SetWidth(330)
		line:SetWordWrap(false)
		-- The whole claim on hover: a long list of names cuts the line.
		local hover = CreateFrame("Frame", nil, detail)
		hover:SetPoint("TOPLEFT", line, "TOPLEFT", 0, 2)
		hover:SetPoint("BOTTOMRIGHT", line, "BOTTOMRIGHT", 0, -2)
		hover:EnableMouse(true)
		Theme.Tip(hover, function(self) return self.claim and ClaimState(self.claim) end, function(self) return self.claim and ClaimTip(self.claim) end)
		local validate = Theme.DarkButton(detail, L.CLAIM_VALIDATE, 70, 20)
		validate:SetPoint("TOPLEFT", INNER + 336, -83 - index * 22)
		local contest = Theme.DarkButton(detail, L.CLAIM_CONTEST, 76, 20)
		contest:SetPoint("LEFT", validate, "RIGHT", 4, 0)
		validate:SetScript("OnClick", function(self) if self.claim and Bounty.Decide(self.claim, "v") then UI.Refresh() end end)
		contest:SetScript("OnClick", function(self) if self.claim and Bounty.Decide(self.claim, "x") then UI.Refresh() end end)
		-- One share contested, the others kept (1.0.12): before the two,
		-- the line shorter when it shows.
		local shares = Theme.DarkButton(detail, L.CLAIM_SHARES, 56, 20)
		shares:SetPoint("RIGHT", validate, "LEFT", -4, 0)
		shares:SetScript("OnClick", function(self) if self.claim then OpenShares(detail, self, self.claim, 230) end end)
		Theme.Tip(shares, L.CLAIM_SHARES, L.CLAIM_SHARES_TIP)
		detail.claims[index] = { line = line, hover = hover, validate = validate, contest = contest, shares = shares }
	end
	local right = 410
	detail.potTitle = Label(detail, nil, "GameFontNormal", "head")
	detail.potTitle:SetPoint("TOPLEFT", right, -INNER)
	detail.givers = {}
	for index = 1, 4 do
		local line = Label(detail, nil, nil, "text")
		line:SetPoint("TOPLEFT", right, -INNER - 4 - index * 16)
		line:SetWidth(350)
		line:SetWordWrap(false)
		detail.givers[index] = line
	end
	detail.debts = {}
	for index = 1, 3 do
		local line = Label(detail, nil, nil, "gold")
		line:SetPoint("TOPLEFT", right, -100 - index * 20)
		line:SetWidth(220)
		line:SetWordWrap(false)
		local trade = Theme.DarkButton(detail, L.BOUNTY_PAID_TRADE, 150, 20)
		trade:SetPoint("LEFT", line, "RIGHT", 4, 0)
		trade:SetScript("OnClick", function(self)
			local debt = self.debt
			if debt and Bounty.Paid(debt, debt.copper - debt.paid, "t") then UI.Refresh() end
		end)
		detail.debts[index] = { line = line, trade = trade }
	end
	detail.add = Theme.DarkButton(detail, L.BOUNTY_ADD, 160, 22)
	detail.add:SetPoint("BOTTOMLEFT", INNER, INNER)
	detail.add:SetScript("OnClick", function() if frame.bounty then UI.OpenPotForm(frame.bounty) end end)
	detail.withdraw = Theme.DarkButton(detail, L.BOUNTY_WITHDRAW, 160, 22)
	detail.withdraw:SetPoint("LEFT", detail.add, "RIGHT", 8, 0)
	detail.withdraw:SetScript("OnClick", function() if frame.bounty and Bounty.Withdraw(frame.bounty.id) then UI.Refresh() end end)
	local follow = Theme.TryCreate("CheckButton", nil, detail, { "UICheckButtonTemplate", "InterfaceOptionsCheckButtonTemplate" })
	follow:SetSize(24, 24)
	follow:SetPoint("BOTTOMRIGHT", -INNER - 150, INNER - 2)
	local followText = Label(detail, L.BOUNTY_FOLLOW, nil, "text")
	followText:SetPoint("LEFT", follow, "RIGHT", 4, 0)
	follow:SetScript("OnClick", function(self)
		if frame.bounty then Bounty.SetFollow(frame.bounty, self:GetChecked() == true) end
	end)
	Theme.Tip(follow, L.BOUNTY_FOLLOW, L.BOUNTY_FOLLOW_TIP)
	detail.follow, detail.followText = follow, followText
end

local function ShowDetail(frame, bounty)
	local detail = frame.detail
	frame.bounty = bounty
	local shown = bounty ~= nil
	detail.pick:SetShown(not shown)
	for _, region in ipairs({ detail.title, detail.posted, detail.mode, detail.note, detail.claimsTitle, detail.potTitle, detail.add,
		detail.withdraw, detail.follow, detail.followText }) do
		region:SetShown(shown)
	end
	CloseShares(detail)
	for _, item in ipairs(detail.claims) do
		item.line:Hide()
		item.hover:Hide()
		item.validate:Hide()
		item.contest:Hide()
		item.shares:Hide()
	end
	for _, line in ipairs(detail.givers) do line:Hide() end
	for _, item in ipairs(detail.debts) do
		item.line:Hide()
		item.trade:Hide()
	end
	if not bounty then return end
	detail.title:SetText(L.BOUNTY_DETAIL_TITLE:format(bounty.name or "?", tostring(Bounty.Level(bounty) or "?")))
	if bounty.class then
		detail.title:SetTextColor(Theme.ClassColor(bounty.class))
	else
		detail.title:SetTextColor(Theme.Color("gold"))
	end
	detail.posted:SetText(L.BOUNTY_DETAIL_POSTED:format(NameOf(bounty.poster), Theme.Day(bounty.posted)) .. "  " .. UI.Money(bounty.copper))
	-- The kills paid (1.0.12): a claim alone that waits, or one a kill proven
	-- first beat, pays none.
	detail.mode:SetText(bounty.mode == "k" and L.BOUNTY_DETAIL_MODE_EACH:format(bounty.paidKills or 0, bounty.max) or L.BOUNTY_DETAIL_MODE_ONCE)
	detail.note:SetText(bounty.note and L.BOUNTY_DETAIL_NOTE:format(bounty.note) or "")
	local unsure = UnsureText(bounty)
	detail.claimsTitle:SetText(unsure and (L.BOUNTY_CLAIMS_TITLE .. "  |cff999999" .. unsure .. "|r") or L.BOUNTY_CLAIMS_TITLE)
	local first = math.max(1, #bounty.claims - #detail.claims + 1)
	for index = first, #bounty.claims do
		local claim = bounty.claims[index]
		local item = detail.claims[index - first + 1]
		local shares = SharesToDecide(claim)
		item.line:SetWidth(shares and 270 or 330)
		item.line:SetText(ClaimText(claim))
		item.line:Show()
		item.hover.claim = claim
		item.hover:Show()
		-- Never on a kill that pays the player, nor on one with nothing at stake (1.0.11).
		if Bounty.MayDecideClaim(claim) then
			item.validate.claim, item.contest.claim, item.shares.claim = claim, claim, claim
			item.validate:SetShown(claim.level ~= "validated")
			item.contest:SetShown(claim.level ~= "contested")
			item.shares:SetShown(shares)
		end
	end
	local total, givers = Bounty.Pot(bounty)
	detail.potTitle:SetText(L.BOUNTY_POT_TITLE .. " : " .. L.BOUNTY_GIVERS:format(UI.Money(total), givers))
	local list = {}
	for tail, copper in pairs(bounty.pot) do list[#list + 1] = { tail = tail, copper = copper } end
	table.sort(list, function(a, b)
		if a.copper ~= b.copper then return a.copper > b.copper end
		return a.tail < b.tail
	end)
	for index, line in ipairs(detail.givers) do
		local giver = list[index]
		if giver then
			line:SetText(NameOf(giver.tail) .. " : " .. UI.Money(giver.copper))
			line:Show()
		end
	end
	-- What this character owes, or is owed, for this bounty.
	local me = Identity.me.tail
	local owes, owed = Bounty.Debts(me)
	local mine = {}
	for _, debt in ipairs(owes) do
		local status = Bounty.DebtStatus(debt)
		if debt.claim.bounty.id == bounty.id and (status == "owed" or status == "unpaid") then
			mine[#mine + 1] = { text = L.BOUNTY_OWE_LINE:format(UI.Money(debt.copper - debt.paid), NameOf(debt.to)), debt = debt }
		end
	end
	for _, debt in ipairs(owed) do
		local status = Bounty.DebtStatus(debt)
		if debt.claim.bounty.id == bounty.id and (status == "owed" or status == "unpaid") then
			mine[#mine + 1] = { text = L.BOUNTY_OWED_LINE:format(NameOf(debt.from), UI.Money(debt.copper - debt.paid)) }
		end
	end
	for index, item in ipairs(detail.debts) do
		local entry = mine[index]
		if entry then
			item.line:SetText(entry.text)
			item.line:Show()
			item.trade.debt = entry.debt
			item.trade:SetShown(entry.debt ~= nil)
		end
	end
	detail.add:SetShown(bounty.status == "open")
	detail.withdraw:SetShown(Bounty.MayWithdraw(bounty))
	detail.follow:SetChecked(Bounty.Follows(bounty))
end

local function PriceSaid(data)
	return UI.PriceSaid(data.copper)
end

-- A pot with how many gave in brackets, else its amount alone.
local function PotSaid(data)
	local money = UI.Money(data.potCopper)
	if data.givers == 0 then return { { money } } end
	return { { ("%s (%d)"):format(money, data.givers) }, { money } }
end

local function Build(frame)
	tabFrame = frame
	frame.view = "open"
	frame.views = Theme.ButtonGroup(frame, {
		{ value = "open", text = L.BOUNTY_VIEW_OPEN, width = 100 }, { value = "filled", text = L.BOUNTY_VIEW_FILLED, width = 100 },
		{ value = "all", text = L.BOUNTY_VIEW_ALL, width = 100 },
	}, 100, function(value)
		frame.view = value
		UI.Refresh()
	end)
	frame.views.buttons[1]:SetPoint("TOPLEFT", 0, 0)
	-- The demo of the Tests panel says so, with a way out.
	frame.demoMark = Label(frame, L.TEST_NOTICE, "GameFontNormal", "warn")
	frame.demoMark:SetPoint("TOP", 40, -4)
	frame.demoLeave = Theme.DarkButton(frame, L.TEST_LEAVE, 120, 22)
	frame.demoLeave:SetPoint("TOPRIGHT", -150, 0)
	frame.demoLeave:SetScript("OnClick", function() Bounty.Demo(false) end)
	frame.postButton = Theme.DarkButton(frame, L.BOUNTY_POST, 140, 22)
	frame.postButton:SetPoint("TOPRIGHT", 0, 0)
	frame.postButton:SetScript("OnClick", function() UI.OpenBountyForm(TargetOf("target")) end)
	frame.list = ListView.New(frame, {
		{ key = "name", title = L.COL_TARGET, width = 170, icon = "race", sort = "text", classColor = "classFile" },
		{ key = "levelText", title = L.COL_LEVEL_SHORT, width = 36, align = "RIGHT", sort = "number", sortBy = "level" },
		{ key = "bountyText", title = L.COL_BOUNTY, width = 90, align = "RIGHT", sort = "number", sortBy = "copper", shorter = PriceSaid },
		{ key = "potText", title = L.COL_POT, width = 140, align = "RIGHT", sort = "number", sortBy = "potCopper", shorter = PotSaid },
		{ key = "by", title = L.COL_POSTED_BY, width = 130, sort = "text" },
		{ key = "endsText", title = L.COL_ENDS, width = 90, sort = "number", sortBy = "endsAt" },
		{ key = "seenText", title = L.COL_LAST_SEEN, width = 110, muted = true },
	}, {
		emptyText = L.BOUNTY_EMPTY_OPEN, sortKey = "changed",
		onClick = function(data)
			frame.selected = data.id
			UI.Refresh()
		end,
	})
	frame.list.panel:SetPoint("TOPLEFT", 0, -28)
	frame.list.panel:SetPoint("TOPRIGHT", 0, -28)
	frame.list.panel:SetHeight(LIST_HEIGHT)
	BuildDetail(frame)
end

local function EmptyText(view)
	return view == "open" and L.BOUNTY_EMPTY_OPEN or view == "filled" and L.BOUNTY_EMPTY_FILLED or L.BOUNTY_EMPTY_ALL
end

local function Refresh(frame)
	frame.views:Select(frame.view)
	frame.demoMark:SetShown(Bounty.demo ~= nil)
	frame.demoLeave:SetShown(Bounty.demo ~= nil)
	frame.list:SetEmptyText(EmptyText(frame.view))
	frame.list:SetData(Rows(frame.view))
	local bounty = frame.selected and Bounty.Get(frame.selected) or nil
	ShowDetail(frame, bounty)
end

--------------------------------------------------------------------------------
-- The tab in the Savages look
--------------------------------------------------------------------------------

-- What is left of a bounty, as the list writes it: "4 d", "5 h", "for life",
-- or how it ended. The board is drawn again when the count goes down.
local function Left(bounty)
	if bounty.status == "filled" then return L.LOOK_FILLED end
	if bounty.status ~= "open" then return L[STATUS_TEXT[bounty.status] or "BOUNTY_STATUS_EXPIRED"] end
	if not bounty.ends then return L.LOOK_FOR_LIFE end
	local now = Util.Now()
	local seconds = math.max(0, bounty.ends - now)
	if seconds >= 86400 then
		-- "4 d" while 4 days and more are left: 3 from the second after.
		UI.Due(now + seconds % 86400 + 1)
		return L.LOOK_LEFT_DAYS:format(math.floor(seconds / 86400))
	end
	-- "5 h" while more than 4 hours are left (at least "1 h"; the end
	-- itself comes from the bounties).
	local hours = math.max(1, math.ceil(seconds / 3600))
	UI.Due(now + math.max(1, seconds - (hours - 1) * 3600))
	return L.LOOK_LEFT_HOURS:format(hours)
end

-- The price as the list and the card write it: the whole pot, per kill
-- for a bounty paid at each kill, the honor alone without gold.
local function Price(bounty)
	local total = Bounty.Pot(bounty)
	if total <= 0 then return L.LOOK_HONOR, total end
	local money = UI.Money(total)
	if bounty.mode == "k" then return L.LOOK_PER_KILL:format(money), total end
	return money, total
end

local function SavagesRows(view)
	local rows = {}
	for _, bounty in ipairs(Bounty.List(view)) do
		local total, givers = Bounty.Pot(bounty)
		local price = Price(bounty)
		local presence, signal = Watch.Presence(bounty)
		local seen = SeenText(bounty)
		local level = Bounty.Level(bounty)
		rows[#rows + 1] = {
			id = bounty.id, name = bounty.name or bounty.target, race = bounty.race, sex = bounty.sex, classFile = bounty.class,
			level = level, copper = bounty.copper, potCopper = total, bountyText = price, perKill = bounty.mode == "k",
			subText = Look.EnemyLine(bounty.race, bounty.class, level, bounty.sex),
			potText = givers > 0 and Look.Plural(givers, L.LOOK_GIVERS_ONE, L.LOOK_GIVERS_MANY) or L.LOOK_POT_NONE,
			by = NameOf(bounty.poster), endsAt = bounty.ends or math.huge, endsText = Left(bounty),
			seenText = seen ~= "" and seen or L.LOOK_NOT_SEEN, fresh = presence == "near" or presence == "zone",
			seenAt = signal and signal.t, seenZone = signal and Watch.MapName(signal.mapID) or nil,
			honor = total <= 0, changed = bounty.changed,
		}
	end
	return rows
end

-- On the last seen's cell, its date and time, and the zone in full (1.0.9).
local function SeenTip(data)
	if type(data.seenAt) ~= "number" then return nil end
	local when = Theme.DayTime(data.seenAt):gsub("^%l", string.upper)
	return when, data.seenZone
end

local function PriceTone(data)
	local r, g, b = Look.Rgb(data.honor and "muted" or "gold")
	return r, g, b, data.honor and 10 or 13
end

local function PriceShorter(data)
	return UI.PriceLines(data.potCopper, data.perKill)
end

-- "12 givers" on two lines: the number over its word.
local function GiversShorter(data)
	local count, word = data.potText:match("^(%S+)%s+(.+)$")
	return { { count or data.potText, word } }
end

local function SeenTone(data)
	if data.fresh then
		local r, g, b = Look.Rgb("late")
		return r, g, b, 11
	end
	local r, g, b = Look.Rgb("muted")
	return r, g, b, 10
end

-- The head of the tab: the heads priced, the gold promised and by how many.
local function RefreshHead(frame)
	local open = Bounty.List("open")
	local gold, givers = 0, {}
	for _, bounty in ipairs(open) do
		gold = gold + Bounty.Pot(bounty)
		for tail in pairs(bounty.pot) do givers[tail] = true end
	end
	local count = 0
	for _ in pairs(givers) do count = count + 1 end
	frame.count:SetText(tostring(#open))
	if gold > 0 and count > 0 then
		frame.countSub:SetText((count == 1 and L.LOOK_PROMISED_ONE or L.LOOK_PROMISED_MANY):format(UI.Money(gold), count))
	else
		frame.countSub:SetText("")
	end
end

local function BuildSavages(frame)
	tabFrame = frame
	frame.savages = true
	frame.view = "open"
	local head = CreateFrame("Frame", nil, frame)
	head:SetPoint("TOPLEFT", 8, 0)
	head:SetPoint("TOPRIGHT", 0, 0)
	head:SetHeight(66)
	frame.head = head
	frame.count = Look.Text(head, 34, "bone", true)
	frame.count:SetPoint("TOPLEFT", 0, -1)
	local label = Look.Text(head, 13, "label")
	label:SetPoint("TOPLEFT", frame.count, "TOPRIGHT", 10, -6)
	label:SetText(L.LOOK_BOUNTIES_LABEL)
	frame.countSub = Look.Text(head, 10, "muted")
	frame.countSub:SetPoint("TOPLEFT", label, "BOTTOMLEFT", 0, -3)
	frame.views = Look.Seg(head, {
		{ value = "open", text = L.BOUNTY_VIEW_OPEN }, { value = "filled", text = L.BOUNTY_VIEW_FILLED }, { value = "all", text = L.BOUNTY_VIEW_ALL },
	}, function(value)
		frame.view = value
		frame.selected = nil
		UI.Refresh()
	end)
	frame.views.frame:SetPoint("TOPRIGHT", head, "TOPRIGHT", 0, -4)
	frame.postButton = Look.Button(head, L.BOUNTY_POST, nil, 22, "main")
	frame.postButton:SetPoint("TOPRIGHT", frame.views.frame, "BOTTOMRIGHT", 0, -6)
	frame.postButton:SetScript("OnClick", function() UI.OpenBountyForm(TargetOf("target")) end)

	-- The rule, and the demo of the Tests panel with its way out.
	local rule = Look.Text(frame, 10, "muted")
	rule:SetPoint("LEFT", frame, "TOPLEFT", 8, -84)
	rule:SetText(L.LOOK_BOUNTY_RULE)
	frame.rule = rule
	frame.demoMark = Look.Text(frame, 11, "warn")
	frame.demoMark:SetPoint("LEFT", frame, "TOPLEFT", 8, -84)
	frame.demoMark:SetText(L.TEST_NOTICE)
	frame.demoLeave = Look.Button(frame, L.TEST_LEAVE, nil, 22)
	frame.demoLeave:SetPoint("RIGHT", frame, "TOPRIGHT", 0, -84)
	frame.demoLeave:SetScript("OnClick", function() Bounty.Demo(false) end)

	frame.list = ListView.New(frame, {
		{ key = "name", title = L.COL_TARGET, width = 196, kind = "who", sort = "text",
			face = function(data) return data.race, data.sex, data.classFile end, sub = function(data) return data.subText end },
		{ key = "bountyText", title = L.COL_BOUNTY, width = 88, kind = "text", sort = "number", sortBy = "potCopper", tone = PriceTone,
			shorter = PriceShorter },
		{ key = "potText", title = L.COL_POT, width = 82, kind = "text", sort = "number", sortBy = "potCopper", shorter = GiversShorter },
		{ key = "by", title = L.COL_POSTED_BY, width = 118, kind = "text", sort = "text" },
		{ key = "endsText", title = L.COL_ENDS, width = 44, kind = "text", sort = "number", sortBy = "endsAt" },
		{ key = "seenText", title = L.COL_LAST_SEEN, width = 144, kind = "text", tone = SeenTone, cellTip = SeenTip },
	}, {
		savages = true, emptyText = L.BOUNTY_EMPTY_OPEN, sortKey = "changed",
		selected = function(data) return data.id == frame.selected end,
		onClick = function(data)
			frame.selected, frame.sheetClosed = data.id, false
			UI.Refresh()
		end,
	})
	frame.list.panel:SetPoint("TOPLEFT", 0, -102)
	frame.list.panel:SetPoint("BOTTOMRIGHT", 0, 0)
end

local function RefreshSavages(frame)
	frame.views:Select(frame.view)
	RefreshHead(frame)
	local demo = Bounty.demo ~= nil
	frame.demoMark:SetShown(demo)
	frame.demoLeave:SetShown(demo)
	frame.rule:SetShown(not demo)
	frame.list:SetEmptyText(EmptyText(frame.view))
	local rows = SavagesRows(frame.view)
	frame.list:SetData(rows)
	-- The first of the list is chosen until another is clicked.
	if not (frame.selected and Bounty.Get(frame.selected)) then frame.selected = rows[1] and rows[1].id or nil end
end

-- The card of a bounty: its target and what the guild knows of it, the
-- price and its rules, its kills and what is owed for them, its pot.
local function ShowCard(card, bounty)
	local Stats = ns.Stats
	CloseShares(card)
	card:Begin(bounty.name or bounty.target)
	card:Section(L.COL_TARGET)
	local className, level = Look.ClassName(bounty.class, bounty.sex), Bounty.Level(bounty)
	local cr, cg, cb = Theme.ClassColor(bounty.class)
	card:Portrait({ race = bounty.race, sex = bounty.sex, class = bounty.class, name = bounty.name or bounty.target,
		guild = Stats.EnemyGuild(bounty.target),
		line = className and (className .. (level and (", " .. level) or "")), lineColor = { cr, cg, cb, 1 } })
	local function Count(list, tail)
		for _, row in ipairs(list) do
			if row.tail == tail then return row.count or 0 end
		end
		return 0
	end
	local week, all = Count(Stats.Victims("week", "w"), bounty.target), Count(Stats.Victims("all", "w"), bounty.target)
	local deaths = Count(Stats.Killers("all", "w"), bounty.target)
	card.y = card.y - 8
	card:Para((bounty.sex == 3 and L.LOOK_BOUNTY_SCORE_F or L.LOOK_BOUNTY_SCORE_M):format(week, all, deaths), "sand")
	local seen = SeenText(bounty)
	if seen ~= "" then
		local presence = Watch.Presence(bounty)
		card:Para(L.LOOK_SEEN:format(seen), (presence == "near" or presence == "zone") and "late" or "sand")
	end

	card:Section(L.COL_BOUNTY)
	local total = Bounty.Pot(bounty)
	local small
	if total <= 0 then
		small = L.LOOK_NO_GOLD
	elseif bounty.mode == "k" then
		small = L.LOOK_EACH_SMALL:format(bounty.max or 1, bounty.paidKills or 0)
	else
		small = L.LOOK_ONCE_SMALL
	end
	card:Big(total > 0 and UI.Money(total) or L.LOOK_HONOR_BIG, small)
	card:Para(L.LOOK_POSTED:format(NameOf(bounty.poster), Theme.DayTime(bounty.posted)), "sand")
	if bounty.status == "open" then
		card:Para(bounty.ends and L.LOOK_ENDS:format(Theme.DayTime(bounty.ends)) or L.LOOK_FOR_LIFE_LONG, "sand")
	else
		card:Para(L[STATUS_TEXT[bounty.status] or "BOUNTY_STATUS_EXPIRED"], "gold")
	end
	if bounty.note and bounty.note ~= "" then card:Para(L.BOUNTY_DETAIL_NOTE:format(bounty.note), "bone") end
	if bounty.status == "open" then
		card:Check(L.BOUNTY_FOLLOW, Bounty.Follows(bounty), function(on) Bounty.SetFollow(bounty, on) end, L.BOUNTY_FOLLOW_TIP)
		local actions = {}
		-- Changed from the character that put it only: from another one of
		-- the account it would be a share of the whole price (1.0.11).
		if bounty.poster == Identity.me.tail and not bounty.demo then
			actions[#actions + 1] = { text = L.LOOK_EDIT_BOUNTY, onClick = function()
				UI.OpenBountyForm({ tail = bounty.target, name = bounty.name, class = bounty.class, race = bounty.race, level = level,
					sex = bounty.sex }, { copper = bounty.copper, days = bounty.days, mode = bounty.mode, max = bounty.max, note = bounty.note })
			end }
		end
		if Bounty.MayWithdraw(bounty) then
			actions[#actions + 1] = { text = L.BOUNTY_WITHDRAW, onClick = function()
				if Bounty.Withdraw(bounty.id) then UI.Refresh() end
			end }
		end
		if #actions > 0 then card:Buttons(actions, 6) end
	end

	-- Its kills, the latest three, and what the poster or a herald decides;
	-- then the lines held on one member's word, to confirm (1.0.12).
	local unsure = UnsureText(bounty)
	if #bounty.claims > 0 or unsure then
		card:Section(L.BOUNTY_CLAIMS_TITLE)
		for index = math.max(1, #bounty.claims - 2), #bounty.claims do
			local claim = bounty.claims[index]
			local buttons = {}
			-- One share contested, the others kept (1.0.12): first, so that
			-- its list opens inside the card.
			if SharesToDecide(claim) then
				buttons[#buttons + 1] = { text = L.CLAIM_SHARES, onClick = function(button)
					OpenShares(card, button, claim, Look.CARD_W - 40)
				end }
			end
			-- Never on a kill that pays the player, nor on one with nothing at stake (1.0.11).
			local decide = Bounty.MayDecideClaim(claim)
			if decide and claim.level ~= "validated" then
				buttons[#buttons + 1] = { text = L.CLAIM_VALIDATE, onClick = function() if Bounty.Decide(claim, "v") then UI.Refresh() end end }
			end
			if decide and claim.level ~= "contested" then
				buttons[#buttons + 1] = { text = L.CLAIM_CONTEST, onClick = function() if Bounty.Decide(claim, "x") then UI.Refresh() end end }
			end
			card:Line(ClaimText(claim), buttons)
		end
		if unsure then card:Para(unsure .. ". " .. L.BOUNTY_UNSURE_TIP, "muted") end
	end
	-- What this character owes, or is owed, for this bounty.
	local me = Identity.me.tail
	local owes, owed = Bounty.Debts(me)
	for _, debt in ipairs(owes) do
		local status = Bounty.DebtStatus(debt)
		if debt.claim.bounty.id == bounty.id and (status == "owed" or status == "unpaid") then
			card:Line(L.BOUNTY_OWE_LINE:format(UI.Money(debt.copper - debt.paid), NameOf(debt.to)), {
				{ text = L.BOUNTY_PAID_TRADE, onClick = function()
					if Bounty.Paid(debt, debt.copper - debt.paid, "t") then UI.Refresh() end
				end },
			}, "gold")
		end
	end
	for _, debt in ipairs(owed) do
		local status = Bounty.DebtStatus(debt)
		if debt.claim.bounty.id == bounty.id and (status == "owed" or status == "unpaid") then
			card:Line(L.BOUNTY_OWED_LINE:format(NameOf(debt.from), UI.Money(debt.copper - debt.paid)), nil, "gold")
		end
	end

	card:Section(L.BOUNTY_POT_TITLE)
	local list = {}
	for tail, copper in pairs(bounty.pot) do list[#list + 1] = { tail = tail, copper = copper } end
	table.sort(list, function(a, b)
		if a.copper ~= b.copper then return a.copper > b.copper end
		return a.tail < b.tail
	end)
	if #list == 0 then card:Para(L.LOOK_POT_EMPTY, "muted") end
	for _, giver in ipairs(list) do
		local info = Stats.AuthorInfo("Player-" .. giver.tail)
		card:Row({ face = true, race = info.race, sex = info.sex, class = info.class }, NameOf(giver.tail), UI.Money(giver.copper), "gold")
	end
	if #list > 1 then card:Row(nil, L.LOOK_TOTAL, UI.Money(total), "gold") end
	if bounty.status == "open" then
		local share = bounty.pot[me]
		card:Para(L.LOOK_MY_SHARE:format(share and UI.Money(share) or L.LOOK_POT_NONE), "sand", 6)
		card:Buttons({ { text = share and L.LOOK_CHANGE_SHARE or L.BOUNTY_ADD, onClick = function() UI.OpenPotForm(bounty) end } }, 2)
	end
	card:Finish()
end

-- The tests fill a card of their own with it.
UI.BountyCard = ShowCard

local function Sheet(frame, sheet)
	if not frame.savages or not frame.selected then return false end
	local bounty = Bounty.Get(frame.selected)
	if not bounty then return false end
	ShowCard(sheet, bounty)
	return true
end

-- Opens the tab on one bounty.
function UI.SelectBounty(id)
	if tabFrame then
		tabFrame.selected = id
		tabFrame.sheetClosed = false
	end
	if UI.Show then UI.Show() end
	UI.SelectTab("bounties")
	if tabFrame then
		tabFrame.selected = id
		tabFrame.sheetClosed = false
		UI.Refresh()
	end
end

UI.RegisterTab({
	key = "bounties",
	title = L.TAB_BOUNTIES,
	ownHead = true,
	Build = function(frame)
		if Look.Active() then return BuildSavages(frame) end
		return Build(frame)
	end,
	Refresh = function(frame)
		if frame.savages then return RefreshSavages(frame) end
		return Refresh(frame)
	end,
	Sheet = Sheet,
	Badge = function()
		local attention = Bounty.Attention()
		return attention.toPay + attention.toValidate
	end,
})

--------------------------------------------------------------------------------
-- An enemy with a price on its head, in the world: two lines of KBS under
-- the game's in its tooltip.
--------------------------------------------------------------------------------

local function OnUnitTooltip(tooltip)
	if tooltip ~= GameTooltip or not Util.Fn(tooltip.GetUnit) then return end
	local ok, _, unit = pcall(tooltip.GetUnit, tooltip)
	if not ok or type(unit) ~= "string" or Util.IsSecret(unit) then return end
	local bounty = Watch.BountyOfUnit(unit)
	if not bounty or bounty.test then return end
	local total = Bounty.Pot(bounty)
	tooltip:AddLine(L.BOUNTY_TOOLTIP:format(UI.Money(bounty.copper), UI.Money(total)), 1, 0.82, 0.27)
	local seen = SeenText(bounty)
	tooltip:AddLine(L.BOUNTY_TOOLTIP_BY:format(NameOf(bounty.poster)) .. (seen ~= "" and (", " .. seen) or ""), 0.8, 0.75, 0.6)
	ns.Count("bounty.tooltip")
end

ns.Hook("Login", function()
	local hook = function(tooltip) Util.Guard("bounty-tooltip", OnUnitTooltip, tooltip) end
	if type(TooltipDataProcessor) == "table" and Util.Fn(TooltipDataProcessor.AddTooltipPostCall) and Enum and Enum.TooltipDataType
		and Enum.TooltipDataType.Unit ~= nil then
		pcall(TooltipDataProcessor.AddTooltipPostCall, Enum.TooltipDataType.Unit, hook)
	elseif type(GameTooltip) == "table" and Util.Fn(GameTooltip.HookScript) then
		pcall(GameTooltip.HookScript, GameTooltip, "OnTooltipSetUnit", hook)
	end
end)

-- The feed's lines of the bounties: posted, claimed alone, filled.
ns.Hook("BountyFeed", function(kind, item)
	if not ns.Killfeed then return end
	if kind == "posted" then
		ns.Killfeed.Say(L.BOUNTY_FEED_POSTED:format(NameOf(item.poster), item.name or "?", UI.Money(item.copper)))
	elseif kind == "filled" or kind == "alone" then
		-- Alone, it waits for a word and fills nothing yet (1.0.12).
		local names = {}
		for _, person in ipairs(item.beneficiaries) do names[#names + 1] = NameOf(person.tail) end
		local text = kind == "alone" and L.BOUNTY_FEED_ALONE or L.BOUNTY_FEED_FILLED
		ns.Killfeed.Say(text:format(item.bounty.name or "?", table.concat(names, ", ")))
	end
end)

-- Through the board's one queued refresh, with whatever comes with it.
ns.Hook("BountiesChanged", function() if UI.QueueRefresh then UI.QueueRefresh() end end)
ns.Hook("BountyPresenceChanged", function() if tabFrame and tabFrame:IsShown() then UI.Refresh() end end)
