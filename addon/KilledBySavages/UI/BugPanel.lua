local _, ns = ...

--------------------------------------------------------------------------------
-- Bug / Suggestion (1.0.7)
--
-- In the board's title bar, left of the close button: a twin of it, the
-- game's own close button with the cross covered by its background and a
-- golden speech bubble in its place, 2 px from the cross, on its row (the
-- design's sim-buttons.png). Its tooltip says "Bug / Suggestion". A click
-- opens a small panel under it with the link of the addon's Discord in a
-- box, selected, to copy: an addon cannot open a browser. A second click, a
-- click elsewhere or Escape closes it. The link left the Options tab for it.
-- In the Savages look the panel has the board's plain background.
--------------------------------------------------------------------------------

local Util = ns.Util
local Theme = ns.Theme
local Look = ns.Look
local L = ns.L
local UI = ns.UI

local PANEL = "KilledBySavagesBugPanel"
-- The bubble's art (Media\Look\icon-talk, white to tint), in the look's table.
local TALK = Look.ART.talk
UI.TALK_ART = true
local COVER = { 58 / 255, 21 / 255, 6 / 255 }   -- the close button's background, over its cross
local GAP = 2                                    -- from the close button
-- The copy shortcut, as the player's keyboard names it.
local COPY_KEY = (Util.Fn(IsMacClient) and Util.Get(IsMacClient)) and "Cmd+C" or "Ctrl+C"

-- A link to copy. The box keeps its text whatever is typed in it and
-- selects it whole when it takes the keyboard or is clicked, so the copy
-- shortcut takes the link. savages: the box of that look.
local function LinkBox(parent, url, width, savages)
	local box
	if savages then
		box = Look.Input(parent, width, 24)
	else
		box = Theme.TryCreate("EditBox", nil, parent, { "InputBoxTemplate" })
		box:SetSize(width, 24)
		box:SetAutoFocus(false)
		if box.SetTextInsets then box:SetTextInsets(6, 6, 0, 0) end
	end
	box:SetText(url)
	box:SetCursorPosition(0)
	box:SetScript("OnTextChanged", function(self, userInput)
		if userInput and self:GetText() ~= url then
			self:SetText(url)
			self:HighlightText()
		end
	end)
	box:SetScript("OnEditFocusGained", function(self) self:HighlightText() end)
	box:SetScript("OnEditFocusLost", function(self) self:HighlightText(0, 0) end)
	box:SetScript("OnMouseUp", function(self)
		if self:HasFocus() then self:HighlightText() end
	end)
	box:SetScript("OnEscapePressed", function(self)
		self:ClearFocus()
		if self.panel then self.panel:Hide() end
	end)
	box:SetScript("OnEnterPressed", function(self) self:ClearFocus() end)
	return box
end
UI.LinkBox = LinkBox

local function BuildPanel(board, button)
	local savages = board.savages
	local panel = CreateFrame("Frame", PANEL, board, "BackdropTemplate")
	panel:SetSize(300, 112)
	panel:SetPoint("TOPRIGHT", board, "TOPRIGHT", savages and -8 or -6, savages and -30 or -24)
	panel:SetFrameLevel(board:GetFrameLevel() + 30)
	panel:EnableMouse(true)
	if savages then
		Look.Dialog(panel)
	else
		Theme.Panel(panel, 14, 4, { 0.07, 0.06, 0.05, 0.97 })
		Theme.Parchment(panel, 0.12)
	end
	local head = panel:CreateFontString(nil, "OVERLAY")
	Theme.DisplayFont(head, savages and 16 or 15)
	head:SetPoint("TOPLEFT", 14, -12)
	head:SetTextColor(Theme.Color("gold"))
	if savages then head:SetTextColor(Look.Rgb("gold")) end
	head:SetText(L.BUG_HEAD)
	local text = panel:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
	text:SetPoint("TOPLEFT", head, "BOTTOMLEFT", 0, -6)
	text:SetTextColor(Theme.Color("text"))
	if savages then
		Look.Font(text, 12)
		text:SetTextColor(Look.Rgb("bone"))
	end
	text:SetText(L.BUG_TEXT)
	local link = LinkBox(panel, ns.DISCORD_URL, 270, savages)
	link:SetPoint("TOPLEFT", text, "BOTTOMLEFT", savages and 0 or 4, savages and -8 or -6)
	link.panel = panel
	local hint = panel:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	hint:SetPoint("TOPLEFT", link, "BOTTOMLEFT", savages and 0 or -4, savages and -6 or -4)
	hint:SetPoint("RIGHT", panel, "RIGHT", -12, 0)
	hint:SetJustifyH("LEFT")
	hint:SetTextColor(Theme.Color("muted"))
	if savages then
		Look.Font(hint, 10)
		hint:SetTextColor(Look.Rgb("muted"))
	end
	hint:SetText(L.BUG_COPY:format(COPY_KEY))
	panel.link = link
	panel:SetScript("OnShow", function()
		button:LockHighlight()
		link:SetFocus()
		link:HighlightText()
	end)
	panel:SetScript("OnHide", function()
		button:UnlockHighlight()
		link:ClearFocus()
	end)
	-- A click anywhere else closes it.
	panel:RegisterEvent("GLOBAL_MOUSE_DOWN")
	panel:SetScript("OnEvent", function(self)
		if not self:IsShown() then return end
		local over = Util.Fn(self.IsMouseOver) and self:IsMouseOver()
		local onButton = Util.Fn(button.IsMouseOver) and button:IsMouseOver()
		if not over and not onButton then self:Hide() end
	end)
	-- Escape closes it before the board: the link box has the keyboard while
	-- it is open, and its Escape closes the panel alone. Listed with the
	-- special frames, it would close with the board on the same key.
	panel:Hide()
	return panel
end

-- The button, made by the window next to its close button: the same frame,
-- the same size, the same row.
function UI.BuildBugButton(board, close)
	local button = Theme.TryCreate("Button", nil, board, { "UIPanelCloseButton" })
	local width, height = close:GetWidth() or 22, close:GetHeight() or 22
	button:SetSize(width, height)
	button:SetPoint("RIGHT", close, "LEFT", -GAP, 0)
	button:SetFrameLevel(close:GetFrameLevel())
	-- The cross covered by the button's own background, the bubble over it.
	local cover = button:CreateTexture(nil, "OVERLAY", nil, 1)
	cover:SetPoint("TOPLEFT", 6, -6)
	cover:SetPoint("BOTTOMRIGHT", -6, 6)
	cover:SetColorTexture(COVER[1], COVER[2], COVER[3], 1)
	button.cover = cover
	local icon = button:CreateFontString(nil, "OVERLAY")
	Theme.DisplayFont(icon, 13)
	icon:SetPoint("CENTER", 0, 0)
	icon:SetTextColor(1, 0.82, 0.27)
	icon:SetText("!")
	button.icon = icon
	-- The bubble's own art, golden like the cross.
	if UI.TALK_ART and TALK then
		local talk = button:CreateTexture(nil, "OVERLAY", nil, 2)
		local size = math.floor(math.min(width, height) * 0.5 + 0.5)
		talk:SetSize(size, size)
		talk:SetPoint("CENTER", 0, 0)
		talk:SetTexture(TALK)
		talk:SetVertexColor(245 / 255, 200 / 255, 66 / 255, 1)
		button.talk = talk
		icon:Hide()
	end
	local panel = BuildPanel(board, button)
	button:SetScript("OnClick", function()
		if panel:IsShown() then panel:Hide() else panel:Show() end
	end)
	Theme.Tip(button, L.BUG_TITLE, L.BUG_TIP)
	board.bugButton, board.bugPanel = button, panel
	return button
end

-- The panel open, its link selected (/kbs discord).
function UI.ShowBugPanel()
	if UI.Show then UI.Show() end
	local board = UI.Frame()
	if not (board and board.bugPanel) then return false end
	board.bugPanel:Show()
	board.bugPanel.link:SetFocus()
	board.bugPanel.link:HighlightText()
	return true
end
