local _, ns = ...

--------------------------------------------------------------------------------
-- List view
--
-- A leather panel with a band of sortable column headers and dense rows of
-- 22 px. The rows come from the client's ScrollBox when it has one (the
-- 12.x list that SimpleGuildHerald and SkillUp Forever use on this client);
-- otherwise a fixed pool of rows scrolled by the mouse wheel.
--------------------------------------------------------------------------------

local Util = ns.Util
local Theme = ns.Theme
local L = ns.L

local ListView = {}
ns.ListView = ListView

local ROW = Theme.ROW
local HEADER = 22
local GUTTER = 18
ListView.HEADER = HEADER

-- The mark of a rank to give, in both looks: an orange chevron edged in
-- dark (Media\Look\rank-up), 12 x 9, the middle band of its texture. Up for
-- a rank more; turned down for a rank less (an alt above the rank of alts).
-- The row's tooltip says what is missing.
local MARK_W, MARK_H = 12, 9
local MARK_UP, MARK_DOWN = { 0, 1, 0.125, 0.875 }, { 0, 1, 0.875, 0.125 }

local function NewMark(row)
	local mark = row:CreateTexture(nil, "ARTWORK")
	mark:SetSize(MARK_W, MARK_H)
	mark:SetTexture(ns.Look.ART.rankUp)
	mark:SetTexCoord(unpack(MARK_UP))
	mark:Hide()
	return mark
end

local function ShowMark(mark, column, data)
	mark.on = data[column.mark] and true or false
	mark.down = mark.on and column.markDown ~= nil and data[column.markDown] == true
	mark:SetTexCoord(unpack(mark.down and MARK_DOWN or MARK_UP))
	if mark.on then mark:Show() else mark:Hide() end
end

-- How wide a text is by itself. The client may measure one no wider than the
-- width it is held to: that width comes off first.
local function Natural(text, value)
	text:SetWidth(0)
	if value then text:SetText(value) end
	return text:GetStringWidth() or 0
end

-- Writes a value in its cell: as it is when it fits, else the first way of
-- column.shorter that does, or the last. Returns what goes under it, if
-- anything. before (column.grows) is the cell on its left: the value may
-- start over what that cell's text leaves free, and shortens that text only
-- when no way fits even so. A text as wide as its cell does not fit: the game
-- may cut one held to its very width.
local function Write(cell, value, column, data, before)
	local text, room, under = cell.text, cell.room - 0.1, nil
	local wide, most = Natural(text, value), room
	if before and wide > room then
		most = room + math.max(0, before.room - math.ceil(Natural(before.text)) - 3)
	end
	if wide > most then
		for _, way in ipairs(column.shorter(data)) do
			wide, under = Natural(text, way[1]), way[2]
			if wide <= most then break end
		end
	end
	local more = before and wide > room and math.ceil(wide - cell.room) + 1 or 0
	text:SetWidth(cell.room + more)
	if before then before.text:SetWidth(before.room - more) end
	return under
end

local function HasScrollBox()
	return Util.Fn(CreateScrollBoxListLinearView) ~= nil and Util.Fn(CreateDataProvider) ~= nil
		and type(ScrollUtil) == "table" and Util.Fn(ScrollUtil.InitScrollBoxListWithScrollBar) ~= nil
end

-- Column: { key, title, width, align = "LEFT"|"RIGHT", sort = "number"|"text", icon = "class"|"race",
--   sortBy = the row field to sort on when it is not the one shown (a time shown as text),
--   classColor = true (the row's class) or the row field holding the class file to colour the cell with,
--   tip = a line under the header's name when the mouse rests on it,
--   shorter = fn(data) -> { { text, under }, ... }: other ways to write a value too wide for its column, the
--   best first (1.0.14: a price is never cut); under goes on a second line, in the Savages look alone (a
--   Classic row has room for one),
--   grows = true: a value on the right too wide for its column may start over the free end of the one before,
--   mark = the row field that, when set, puts the orange chevron of a rank to give before the text,
--   markDown = the row field that turns it down (a rank less),
--   button = { text, onClick = fn(data), selected = fn(data), selectedText }: an action on the row's
--   item, a dark button lit and inert on the rows where it is already done, saying selectedText there;
--   again = true lets a lit button act once more (to undo), enabled = fn(data) rests it on the rows
--   it cannot act on, tip = fn(data) gives its tooltip's title and line, byDefault = fn(data) and
--   defaultText say defaultText, unlit, on a row where it is done by default (a main by default) }
-- fill(row, data) is the caller's; rows carry one FontString per column.
-- options.caption: a title inside the border, over the heads (view.caption).
-- options.savages: the list of the Savages look (see SavagesView below).
function ListView.New(parent, columns, options)
	options = options or {}
	if options.savages then return ListView.NewSavages(parent, columns, options) end
	local view = { columns = columns, rows = {}, data = {}, sortKey = options.sortKey, sortDesc = options.sortDesc ~= false }
	local panel = CreateFrame("Frame", nil, parent, "BackdropTemplate")
	Theme.Panel(panel, 12, 3)
	Theme.Parchment(panel, 0.14)
	-- Whatever would run past the panel stays inside it, never over a neighbour.
	if panel.SetClipsChildren then panel:SetClipsChildren(true) end
	view.panel = panel

	-- A title inside the border, over the column heads.
	local top = 0
	if options.caption then
		top = 20
		local caption = panel:CreateFontString(nil, "OVERLAY", "GameFontNormal")
		caption:SetPoint("TOPLEFT", 10, -7)
		caption:SetText(options.caption)
		view.caption = caption
	end

	-- Column header band
	local band = CreateFrame("Frame", nil, panel)
	band:SetPoint("TOPLEFT", 4, -4 - top)
	band:SetPoint("TOPRIGHT", -4, -4 - top)
	band:SetHeight(HEADER)
	local bandBg = band:CreateTexture(nil, "BACKGROUND")
	bandBg:SetAllPoints()
	bandBg:SetColorTexture(unpack(Theme.COLORS.band))
	view.band = band
	view.headers = {}
	local x = 6
	for index, column in ipairs(columns) do
		local header = CreateFrame("Button", nil, band)
		header:SetPoint("TOPLEFT", x, 0)
		header:SetSize(column.width, HEADER)
		local label = header:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
		label:SetPoint(column.align == "RIGHT" and "RIGHT" or "LEFT", column.align == "RIGHT" and -4 or 4, 0)
		label:SetText(column.title)
		label:SetTextColor(Theme.Color("title"))
		header.label = label
		header.column = column
		if column.sort then
			Theme.Highlight(header)
			header:SetScript("OnClick", function()
				if view.sortKey == column.key then
					view.sortDesc = not view.sortDesc
				else
					view.sortKey = column.key
					view.sortDesc = column.sort == "number"
				end
				view.sortField = column.sortBy or column.key
				view:Refresh()
			end)
		end
		if column.tip then
			header:SetScript("OnEnter", function(self)
				if Theme.TooltipStart(self, column.title) then
					Theme.TooltipLine(column.tip)
					Theme.TooltipShow()
				end
			end)
			header:SetScript("OnLeave", function() Theme.TooltipHide() end)
		end
		view.headers[index] = header
		if column.key == view.sortKey then view.sortField = column.sortBy or column.key end
		x = x + column.width
	end

	-- Empty state
	local empty = panel:CreateFontString(nil, "OVERLAY", "GameFontDisable")
	empty:SetPoint("TOP", band, "BOTTOM", 0, -40)
	empty:SetPoint("LEFT", panel, "LEFT", 24, 0)
	empty:SetPoint("RIGHT", panel, "RIGHT", -24, 0)
	empty:SetJustifyH("CENTER")
	empty:SetWordWrap(true)
	empty:SetText(options.emptyText or L.LIST_EMPTY)
	empty:Hide()
	view.empty = empty

	-- Rows: one frame per visible line
	local function NewRow(rowParent)
		local row = CreateFrame("Button", nil, rowParent)
		row:SetHeight(ROW)
		local stripe = row:CreateTexture(nil, "BACKGROUND")
		stripe:SetAllPoints()
		stripe:SetColorTexture(Theme.COLORS.selected[1], Theme.COLORS.selected[2], Theme.COLORS.selected[3], 0.25)
		stripe:Hide()
		row.stripe = stripe
		local line = row:CreateTexture(nil, "ARTWORK")
		line:SetColorTexture(Theme.COLORS.bronze[1], Theme.COLORS.bronze[2], Theme.COLORS.bronze[3], 0.15)
		line:SetHeight(1)
		line:SetPoint("BOTTOMLEFT", 2, 0)
		line:SetPoint("BOTTOMRIGHT", -2, 0)
		Theme.Highlight(row)
		row.cells = {}
		local cx = 6
		for index, column in ipairs(columns) do
			if column.button then
				local spec = column.button
				local button = Theme.DarkButton(row, spec.text, column.width - 8, ROW - 2)
				-- A thinner border than the filters': its corners fit the row.
				Theme.Panel(button, 10, 3, Theme.COLORS.buttonBg, Theme.COLORS.buttonBorder)
				button:SetPoint("LEFT", cx + 4, 0)
				button.label:SetFontObject("GameFontHighlightSmall")
				button:SetScript("OnClick", function()
					local data = row.data
					if not data or (spec.enabled and not spec.enabled(data)) then return end
					if spec.selected and spec.selected(data) and not spec.again then return end
					Util.Guard("list-button", spec.onClick, data)
				end)
				if spec.tip then
					button:SetScript("OnEnter", function(self)
						local data = row.data
						if not data then return end
						local head, body = spec.tip(data)
						if head and Theme.TooltipStart(self, head) then
							if body then Theme.TooltipLine(body) end
							Theme.TooltipShow()
						end
					end)
					button:SetScript("OnLeave", function() Theme.TooltipHide() end)
				end
				row.cells[index] = { button = button }
			elseif column.icon then
				local icon = row:CreateTexture(nil, "ARTWORK")
				icon:SetSize(16, 16)
				icon:SetPoint("LEFT", cx + 4, 0)
				row.cells[index] = { icon = icon, text = row:CreateFontString(nil, "OVERLAY", "GameFontHighlight") }
				row.cells[index].text:SetPoint("LEFT", cx + 24, 0)
				row.cells[index].text:SetWidth(column.width - 28)
				row.cells[index].text:SetJustifyH("LEFT")
			else
				local text = row:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
				if column.align == "RIGHT" then
					text:SetPoint("RIGHT", row, "LEFT", cx + column.width - 4, 0)
					text:SetJustifyH("RIGHT")
				else
					text:SetPoint("LEFT", cx + 4, 0)
					text:SetJustifyH("LEFT")
				end
				text:SetWidth(column.width - 8)
				row.cells[index] = { text = text }
				if column.mark then
					local mark = NewMark(row)
					mark:SetPoint("LEFT", cx + 2, 0)
					row.cells[index].mark = mark
				end
			end
			local text = row.cells[index].text
			if text then
				row.cells[index].room = column.width - (column.icon and 28 or 8)
				-- One line per row: a long value is cut, never wrapped over the next row.
				text:SetWordWrap(false)
				text:SetTextColor(Theme.Color("text"))
			end
			cx = cx + column.width
		end
		row:SetScript("OnEnter", function(self)
			if self.data and options.tooltip then Util.Guard("list-tooltip", options.tooltip, self, self.data) end
		end)
		row:SetScript("OnLeave", function() Theme.TooltipHide() end)
		if options.onClick then
			row:SetScript("OnClick", function(self)
				if self.data then Util.Guard("list-click", options.onClick, self.data, self) end
			end)
		end
		return row
	end

	local function Fill(row, data)
		row.data = data
		for index, column in ipairs(columns) do
			local cell = row.cells[index]
			if cell.button then
				local spec = column.button
				local done = spec.selected ~= nil and spec.selected(data) == true
				local byDefault = not done and spec.byDefault ~= nil and spec.byDefault(data) == true
				cell.button:SetSelected(done)
				cell.button:SetLabel(done and spec.selectedText or byDefault and spec.defaultText or spec.text)
				-- A button that cannot act on this row rests, dimmed.
				cell.button.resting = spec.enabled ~= nil and spec.enabled(data) ~= true
				if cell.button.SetAlpha then cell.button:SetAlpha(cell.button.resting and 0.35 or 1) end
			else
				local value = data[column.key]
				if column.format then value = column.format(value, data) end
				value = value == nil and "" or tostring(value)
				if column.shorter then
					Write(cell, value, column, data, column.grows and row.cells[index - 1])
				else
					cell.text:SetText(value)
				end
				if cell.mark then ShowMark(cell.mark, column, data) end
				if column.icon == "class" then
					Theme.ClassIcon(cell.icon, data.class)
				elseif column.icon == "race" then
					-- A column can name the row fields of its face: two faces on a row.
					Theme.RaceIcon(cell.icon, data[column.raceField or "race"], data[column.sexField or "sex"])
				end
				local classFile = column.classColor and data[column.classColor == true and "class" or column.classColor]
				if type(classFile) == "string" then
					cell.text:SetTextColor(Theme.ClassColor(classFile))
				elseif column.muted then
					cell.text:SetTextColor(Theme.Color("muted"))
				else
					cell.text:SetTextColor(Theme.Color("text"))
				end
			end
		end
		if data.me then
			row.stripe:Show()
		else
			row.stripe:Hide()
		end
	end

	local function GuardedFill(row, data)
		local ok, message = pcall(Fill, row, data)
		if not ok then ns.Error("list-fill", message) end
	end

	if HasScrollBox() then
		local scrollBox = Theme.TryCreate("Frame", nil, panel, { "WowScrollBoxList" })
		scrollBox:SetPoint("TOPLEFT", band, "BOTTOMLEFT", 0, -2)
		scrollBox:SetPoint("BOTTOMRIGHT", panel, "BOTTOMRIGHT", -GUTTER - 4, 4)
		local scrollBar = Theme.TryCreate("EventFrame", nil, panel, { "MinimalScrollBar" })
		scrollBar:SetPoint("TOPLEFT", scrollBox, "TOPRIGHT", 4, 0)
		scrollBar:SetPoint("BOTTOMLEFT", scrollBox, "BOTTOMRIGHT", 4, 0)
		if scrollBar.SetHideIfUnscrollable then scrollBar:SetHideIfUnscrollable(true) end
		local linear = CreateScrollBoxListLinearView(0, 0, 0, 0, 0)
		linear:SetElementExtent(ROW)
		linear:SetElementInitializer("Button", function(button, data)
			if not button.row then
				-- The ScrollBox hands us bare buttons, and hands them again with
				-- other data when the list scrolls or refreshes: dress each once.
				local dressed = NewRow(button)
				dressed:SetAllPoints(button)
				button.row = dressed
			end
			GuardedFill(button.row, data)
		end)
		ScrollUtil.InitScrollBoxListWithScrollBar(scrollBox, scrollBar, linear)
		view.scrollBox = scrollBox
		view.mode = "scrollbox"
	else
		local holder = CreateFrame("Frame", nil, panel)
		holder:SetPoint("TOPLEFT", band, "BOTTOMLEFT", 0, -2)
		holder:SetPoint("BOTTOMRIGHT", panel, "BOTTOMRIGHT", -4, 4)
		holder:EnableMouseWheel(true)
		holder:SetScript("OnMouseWheel", function(_, delta)
			view.offset = math.max(0, math.min(math.max(0, #view.data - #view.rows), (view.offset or 0) - delta))
			view:Layout()
		end)
		view.holder = holder
		view.offset = 0
		view.mode = "pool"
		function view:Layout()
			local visible = math.max(1, math.floor((self.holder:GetHeight() or ROW * 10) / ROW))
			for index = 1, visible do
				local row = self.rows[index]
				if not row then
					row = NewRow(self.holder)
					row:SetPoint("TOPLEFT", 0, -(index - 1) * ROW)
					row:SetPoint("TOPRIGHT", 0, -(index - 1) * ROW)
					self.rows[index] = row
				end
				local data = self.data[index + (self.offset or 0)]
				if data then
					GuardedFill(row, data)
					row:Show()
				else
					row.data = nil
					row:Hide()
				end
			end
			for index = visible + 1, #self.rows do
				self.rows[index]:Hide()
			end
		end
	end

	function view:SetData(list)
		-- A copy: the list is sorted here, by the column the player chose,
		-- and the caller's own (a ranking the stats keep) must stay as it is.
		local data = {}
		for index, item in ipairs(list or {}) do data[index] = item end
		self.data = data
		self:Refresh()
	end

	function view:Refresh()
		local list = self.data
		if self.sortKey then
			local key, desc = self.sortField or self.sortKey, self.sortDesc
			table.sort(list, function(a, b)
				local va, vb = a[key], b[key]
				if type(va) == "number" and type(vb) == "number" then
					if va ~= vb then return (va > vb) == desc end
				else
					va, vb = tostring(va or ""), tostring(vb or "")
					if va ~= vb then return (va < vb) ~= desc end
				end
				return (a.rank or 0) < (b.rank or 0)
			end)
		end
		for _, header in ipairs(self.headers) do
			if header.column.key == self.sortKey then
				header.label:SetTextColor(Theme.Color("lit"))
			else
				header.label:SetTextColor(Theme.Color("title"))
			end
		end
		if #list == 0 then self.empty:Show() else self.empty:Hide() end
		if self.mode == "scrollbox" then
			local provider = CreateDataProvider()
			for _, item in ipairs(list) do provider:Insert(item) end
			self.scrollBox:SetDataProvider(provider, ScrollBoxConstants and ScrollBoxConstants.RetainScrollPosition or nil)
		else
			self.offset = 0
			self:Layout()
		end
	end

	function view:SetEmptyText(text)
		self.empty:SetText(text)
	end

	return view
end

--------------------------------------------------------------------------------
-- The Savages look's list
--
-- A thin border on a darker ground, the column heads in small muted type
-- (the sorted one in bone, with its arrow), rows of 32 px (26 for the
-- feed), every other one a shade lighter, the one chosen lit in red, the
-- viewer's own (where the list says which) in a fainter red. One
-- column leads: the one the list is sorted on, in bone and larger, while
-- the other numbers stay muted. The columns are those above, plus kind:
--   "rank"    the place: the clawed medal of the first three, a number
--             after; mark = the row field that puts the orange chevron first,
--             markDown the one that turns it down
--   "who"     a face in its ring, a name, a line under it:
--             face = fn(data) -> race, sex, class (crest = true puts the
--             class crest at its foot), name = fn(data) -> text, r, g, b (the
--             column's field in bone by default), sub = fn(data) -> text
--   "num"     a number on the right; it leads while the list is sorted on it
--   "text"    tone = "sec" | "ter", or fn(data) -> r, g, b, size; cellTip =
--             fn(data) -> title, line: a tooltip when the mouse rests on
--             the cell (a click there is the row's)
--   "feed"    feed = fn(data) -> { race, sex, class, name, level, con }:
--             a face of 18, the name in its class colour, then the level,
--             in grey or in the colour the game rated it with; con "S" is the
--             skull of a level the game hid
--   "button"  button = { ... } as above; doneText = true writes selectedText
--             in gold in place of a lit button
--   "star"    star = { selected = fn(data), onClick = fn(data), tip = fn(data), byDefault = fn(data) }:
--             gold where selected, grey but whole where byDefault, faint elsewhere
--   "toggles" toggles = { { role, selected = fn(data), enabled = fn(data),
--             onClick = fn(data), tip = fn(data) }, ... }
-- options as above, plus rowHeight, selected = fn(data) (the row lit),
-- mine = fn(data) (the viewer's own row, faintly lit while not chosen) and
-- caption (a title inside the border, over the heads).
--------------------------------------------------------------------------------

local S_HEAD = 24
local S_GUTTER = 12
local SKULL_ATLAS = "UI-HUD-UnitFrame-Target-HighLevelTarget_Icon"

local function PlaceHead(header, sorted)
	local column = header.column
	header.label:ClearAllPoints()
	header.arrow:ClearAllPoints()
	if column.align == "RIGHT" then
		if sorted then
			header.arrow:SetPoint("RIGHT", header, "RIGHT", -6, 0)
			header.label:SetPoint("RIGHT", header.arrow, "LEFT", -4, 0)
		else
			header.label:SetPoint("RIGHT", header, "RIGHT", -6, 0)
		end
	else
		header.label:SetPoint("LEFT", header, "LEFT", 2, 0)
		header.arrow:SetPoint("LEFT", header.label, "RIGHT", 4, 0)
	end
end

local starAtlas
local function StarAtlas()
	if starAtlas == nil then
		starAtlas = false
		for _, atlas in ipairs(ns.Look.ART.game.stars) do
			if not starAtlas and Theme.HasAtlas(atlas) then starAtlas = atlas end
		end
	end
	return starAtlas or nil
end

local function ShowTip(owner, tip, data)
	if not data then return end
	local head, body = tip(data)
	if head and Theme.TooltipStart(owner, head) then
		if body then Theme.TooltipLine(body) end
		Theme.TooltipShow()
	end
end

-- What a cell is made of, once per row.
local function MakeCell(row, column, cx)
	local Look = ns.Look
	local cell = {}
	local kind = column.kind or "text"
	if kind == "rank" then
		if column.mark then
			-- Clear of the medal, which starts at cx + 15.
			local mark = NewMark(row)
			mark:SetPoint("LEFT", row, "LEFT", cx + 1, 0)
			cell.mark = mark
		end
		local medal = row:CreateTexture(nil, "ARTWORK")
		medal:SetSize(20, 20)
		medal:SetPoint("CENTER", row, "LEFT", cx + 25, 0)
		medal:Hide()
		cell.medal = medal
		cell.text = Look.Text(row, 11, "muted")
		cell.text:SetPoint("CENTER", row, "LEFT", cx + 25, 0)
		cell.text:SetJustifyH("CENTER")
	elseif kind == "who" then
		local size = column.faceSize or 24
		cell.face = Look.Face(row, size, column.crest)
		cell.face:SetPoint("LEFT", row, "LEFT", cx + 4, 0)
		cell.nx = cx + 4 + size + 10
		cell.room = column.width - (cell.nx - cx) - 6
		cell.text = Look.Text(row, 12, "bone")
		cell.text:SetWidth(cell.room)
		cell.sub = Look.Text(row, 10, "muted")
		cell.sub:SetWidth(cell.room)
	elseif kind == "feed" then
		cell.face = Look.Face(row, 18)
		cell.face:SetPoint("LEFT", row, "LEFT", cx + 4, 0)
		cell.text = Look.Text(row, 12, "bone")
		cell.text:SetPoint("LEFT", row, "LEFT", cx + 4 + 18 + 8, 0)
		cell.room = column.width - (4 + 18 + 8) - 6 - 26
		cell.level = Look.Text(row, 10, "muted")
		cell.level:SetPoint("LEFT", cell.text, "RIGHT", 5, 0)
		local skull = row:CreateTexture(nil, "ARTWORK")
		skull:SetSize(14, 14)
		skull:SetPoint("LEFT", cell.text, "RIGHT", 4, 0)
		skull:Hide()
		cell.skull = skull
	elseif kind == "button" then
		local spec = column.button
		local button = Look.Button(row, spec.text, column.width - 8, 20)
		button:SetPoint("LEFT", row, "LEFT", cx + 2, 0)
		button:SetScript("OnClick", function()
			local data = row.data
			if not data or (spec.enabled and not spec.enabled(data)) then return end
			if spec.selected and spec.selected(data) and not spec.again then return end
			Util.Guard("list-button", spec.onClick, data)
		end)
		if spec.tip then
			button:SetScript("OnEnter", function(self) ShowTip(self, spec.tip, row.data) end)
			button:SetScript("OnLeave", function() Theme.TooltipHide() end)
		end
		cell.button = button
		cell.done = Look.Text(row, 10, "gold")
		cell.done:SetPoint("LEFT", row, "LEFT", cx + 4, 0)
		cell.done:Hide()
	elseif kind == "star" then
		local spec = column.star
		local star = CreateFrame("Button", nil, row)
		star:SetSize(20, 20)
		star:SetPoint("LEFT", row, "LEFT", cx + 4, 0)
		local atlas = StarAtlas()
		if atlas then
			star.icon = star:CreateTexture(nil, "ARTWORK")
			star.icon:SetAllPoints()
			star.icon:SetAtlas(atlas)
		else
			star.label = Look.Text(star, 10, "gold")
			star.label:SetPoint("LEFT", 0, 0)
			star.label:SetText(L.ME_MAIN)
			star:SetWidth(column.width - 8)
		end
		star:SetScript("OnClick", function()
			if row.data then Util.Guard("list-star", spec.onClick, row.data) end
		end)
		if spec.tip then
			star:SetScript("OnEnter", function(self) ShowTip(self, spec.tip, row.data) end)
			star:SetScript("OnLeave", function() Theme.TooltipHide() end)
		end
		-- byDefault: a main by default, its player naming none: the star
		-- grey, but whole.
		function star:SetSelected(on, byDefault)
			self.selected = on and true or false
			self.byDefault = not on and byDefault == true
			if self.icon then
				self.icon:SetAlpha(on and 1 or self.byDefault and 0.9 or 0.28)
				if self.icon.SetDesaturated then self.icon:SetDesaturated(not on) end
			else
				self.label:SetTextColor(Look.Rgb(on and "gold" or self.byDefault and "sec" or "muted"))
				self:SetAlpha((on or self.byDefault) and 1 or 0.6)
			end
		end
		cell.star = star
	elseif kind == "toggles" then
		cell.toggles = {}
		local tx = cx + 2
		for position, spec in ipairs(column.toggles) do
			local toggle = Look.Toggle(row, spec.role)
			toggle:SetPoint("LEFT", row, "LEFT", tx, 0)
			tx = tx + (toggle:GetWidth() or 22) + 3
			toggle:SetScript("OnClick", function()
				local data = row.data
				if not data or (spec.enabled and not spec.enabled(data)) then return end
				Util.Guard("list-toggle", spec.onClick, data)
			end)
			if spec.tip then
				toggle:SetScript("OnEnter", function(self) ShowTip(self, spec.tip, row.data) end)
				toggle:SetScript("OnLeave", function() Theme.TooltipHide() end)
			end
			cell.toggles[position] = toggle
		end
	else
		local text = Look.Text(row, 11, "sec")
		if column.align == "RIGHT" then
			text:SetPoint("RIGHT", row, "LEFT", cx + column.width - 6, 0)
			text:SetJustifyH("RIGHT")
		else
			text:SetPoint("LEFT", row, "LEFT", cx + 2, 0)
		end
		text:SetWidth(column.width - 8)
		cell.text = text
		if column.shorter then
			-- For a value too wide for one line (columns on the left).
			cell.nx, cell.room = cx + 2, column.width - 8
			cell.sub = Look.Text(row, 10, "muted")
			cell.sub:SetWidth(cell.room)
		end
		if column.cellTip then
			-- The cell's own tooltip (1.0.9: the date of a last seen): a zone
			-- over it, the row kept lit, its click the row's.
			local hover = CreateFrame("Button", nil, row)
			hover:SetPoint("TOPLEFT", row, "TOPLEFT", cx, 0)
			hover:SetPoint("BOTTOMLEFT", row, "BOTTOMLEFT", cx, 0)
			hover:SetWidth(column.width)
			hover:SetScript("OnEnter", function(self)
				if row.LockHighlight then row:LockHighlight() end
				ShowTip(self, column.cellTip, row.data)
			end)
			hover:SetScript("OnLeave", function()
				if row.UnlockHighlight then row:UnlockHighlight() end
				Theme.TooltipHide()
			end)
			hover:SetScript("OnClick", function(_, button)
				local click = row:GetScript("OnClick")
				if click then click(row, button) end
			end)
			cell.hover = hover
		end
	end
	return cell
end

local function Value(column, data)
	local value = data[column.key]
	if column.format then value = column.format(value, data) end
	return value == nil and "" or tostring(value)
end

-- A cell's text over the line under it, or alone in the middle of the row.
local function PlaceLines(cell, sub)
	cell.text:ClearAllPoints()
	cell.sub:ClearAllPoints()
	if sub and sub ~= "" then
		cell.text:SetPoint("BOTTOMLEFT", cell.row, "LEFT", cell.nx, 1)
		cell.sub:SetPoint("TOPLEFT", cell.row, "LEFT", cell.nx, -1)
		cell.sub:SetText(sub)
		cell.sub:Show()
	else
		cell.text:SetPoint("LEFT", cell.row, "LEFT", cell.nx, 0)
		cell.sub:SetText("")
		cell.sub:Hide()
	end
end

local function FillCell(view, cell, column, data)
	local Look = ns.Look
	local kind = column.kind or "text"
	if kind == "rank" then
		local rank = data[column.key]
		if cell.mark then ShowMark(cell.mark, column, data) end
		if Look.Medal(cell.medal, rank) then
			cell.text:SetText("")
		else
			cell.text:SetText(type(rank) == "number" and tostring(rank) or "")
		end
	elseif kind == "who" then
		local race, sex, class
		if column.face then race, sex, class = column.face(data) end
		cell.face:Set(race, sex, class)
		local name, r, g, b
		if column.name then name, r, g, b = column.name(data) else name = data[column.key] end
		local sub = column.sub and column.sub(data) or nil
		cell.text:SetText(name == nil and "" or tostring(name))
		if r then cell.text:SetTextColor(r, g, b) else cell.text:SetTextColor(Look.Rgb("bone")) end
		PlaceLines(cell, sub)
	elseif kind == "feed" then
		local spec = column.feed(data) or {}
		cell.face:Set(spec.race, spec.sex, spec.class)
		Look.Fit(cell.text, spec.name or "?", cell.room)
		if type(spec.class) == "string" then
			cell.text:SetTextColor(Theme.ClassColor(spec.class))
		else
			cell.text:SetTextColor(Look.Rgb("bone"))
		end
		cell.skull:Hide()
		cell.level:SetText("")
		if spec.con == "S" then
			if Theme.HasAtlas(SKULL_ATLAS) then
				cell.skull:SetAtlas(SKULL_ATLAS)
				cell.skull:Show()
			else
				cell.level:SetText(L.KILLFEED_SKULL)
				cell.level:SetTextColor(Look.Rgb("muted"))
			end
		elseif type(spec.level) == "number" and spec.level > 0 then
			cell.level:SetText(tostring(spec.level))
			local r, g, b = Look.ConColor(spec.con)
			if r then cell.level:SetTextColor(r, g, b) else cell.level:SetTextColor(Look.Rgb("muted")) end
		end
	elseif kind == "button" then
		local spec = column.button
		local done = spec.selected ~= nil and spec.selected(data) == true
		cell.button:SetSelected(done)
		cell.button:SetLabel(done and spec.selectedText or spec.text)
		cell.button.resting = spec.enabled ~= nil and spec.enabled(data) ~= true
		cell.button:SetResting(cell.button.resting)
		if column.doneText and done then
			cell.button:Hide()
			cell.done:SetText(spec.selectedText or "")
			cell.done:Show()
		else
			cell.button:Show()
			cell.done:Hide()
		end
	elseif kind == "star" then
		local spec = column.star
		cell.star:SetSelected(spec.selected(data) == true, spec.byDefault ~= nil and spec.byDefault(data) == true)
	elseif kind == "toggles" then
		for position, spec in ipairs(column.toggles) do
			local toggle = cell.toggles[position]
			toggle.resting = spec.enabled ~= nil and spec.enabled(data) ~= true
			toggle:SetSelected(spec.selected(data) == true)
		end
	elseif kind == "num" then
		local lead = view.sortKey == column.key
		Look.Font(cell.text, lead and 13 or 11)
		cell.text:SetTextColor(Look.Rgb(lead and "bone" or "sec"))
		cell.text:SetText(Value(column, data))
	else
		local tone = column.tone
		local r, g, b, size
		if type(tone) == "function" then r, g, b, size = tone(data) end
		if not r then
			if tone == "ter" then
				r, g, b = Look.Rgb("muted")
				size = 10
			else
				r, g, b = Look.Rgb("sec")
				size = 11
			end
		end
		Look.Font(cell.text, size or 11)
		cell.text:SetTextColor(r, g, b)
		if column.shorter then
			PlaceLines(cell, Write(cell, Value(column, data), column, data))
		else
			cell.text:SetText(Value(column, data))
		end
	end
end

function ListView.NewSavages(parent, columns, options)
	local Look = ns.Look
	local rowHeight = options.rowHeight or 32
	local view = { columns = columns, rows = {}, data = {}, sortKey = options.sortKey, sortDesc = options.sortDesc ~= false,
		savages = true, order = {} }
	local panel = CreateFrame("Frame", nil, parent, "BackdropTemplate")
	Look.Box(panel, { 0, 0, 0, 0.18 }, "line")
	if panel.SetClipsChildren then panel:SetClipsChildren(true) end
	view.panel = panel

	-- A title inside the border, over the column heads (the Me tab's boards).
	local top = 0
	if options.caption then
		top = 22
		local caption = Look.Text(panel, 14, "gold", true)
		caption:SetPoint("TOPLEFT", 10, -5)
		caption:SetText(options.caption)
		view.caption = caption
	end

	-- Column heads
	local band = CreateFrame("Frame", nil, panel)
	band:SetPoint("TOPLEFT", 1, -1 - top)
	band:SetPoint("TOPRIGHT", -1, -1 - top)
	band:SetHeight(S_HEAD)
	local rule = Look.Line(band, "lineStrong")
	rule:SetPoint("BOTTOMLEFT", 0, 0)
	rule:SetPoint("BOTTOMRIGHT", 0, 0)
	view.band = band
	view.headers = {}
	local x = 8
	for index, column in ipairs(columns) do
		local header = CreateFrame("Button", nil, band)
		header:SetPoint("TOPLEFT", x, 0)
		header:SetSize(column.width, S_HEAD)
		header.column = column
		header.label = Look.Text(header, 10, "muted")
		header.label:SetText(column.title or "")
		if column.align == "RIGHT" then header.label:SetJustifyH("RIGHT") end
		header.arrow = Look.Arrow(header)
		header.arrow:Hide()
		PlaceHead(header, false)
		if column.sort then
			header:SetScript("OnClick", function()
				if view.sortKey == column.key then
					view.sortDesc = not view.sortDesc
				else
					view.sortKey = column.key
					view.sortDesc = column.sort == "number"
				end
				view.sortField = column.sortBy or column.key
				view:Refresh()
			end)
		end
		header:SetScript("OnEnter", function(self)
			if column.sort and not self.sorted then self.label:SetTextColor(Look.Rgb("sand")) end
			if column.tip and Theme.TooltipStart(self, column.title) then
				Theme.TooltipLine(column.tip)
				Theme.TooltipShow()
			end
		end)
		header:SetScript("OnLeave", function(self)
			self.label:SetTextColor(Look.Rgb(self.sorted and "bone" or "muted"))
			Theme.TooltipHide()
		end)
		view.headers[index] = header
		if column.key == view.sortKey then view.sortField = column.sortBy or column.key end
		x = x + column.width
	end

	-- Empty state
	local empty = Look.Text(panel, 11, "muted")
	empty:SetPoint("TOP", band, "BOTTOM", 0, -30)
	empty:SetPoint("LEFT", panel, "LEFT", 24, 0)
	empty:SetPoint("RIGHT", panel, "RIGHT", -24, 0)
	empty:SetJustifyH("CENTER")
	empty:SetWordWrap(true)
	empty:SetText(options.emptyText or L.LIST_EMPTY)
	empty:Hide()
	view.empty = empty

	local function NewRow(rowParent)
		local row = CreateFrame("Button", nil, rowParent)
		row:SetHeight(rowHeight)
		local stripe = row:CreateTexture(nil, "BACKGROUND", nil, 0)
		stripe:SetAllPoints()
		stripe:SetColorTexture(Look.Rgb("stripe"))
		stripe:Hide()
		row.stripe = stripe
		-- The viewer's own row (1.0.10): the chosen row's red, fainter.
		local mine = row:CreateTexture(nil, "BACKGROUND", nil, 1)
		mine:SetAllPoints()
		Look.Gradient(mine, "HORIZONTAL", "rowMine", "rowMineFade")
		mine:Hide()
		row.mine = mine
		local chosen = row:CreateTexture(nil, "BACKGROUND", nil, 2)
		chosen:SetAllPoints()
		Look.Gradient(chosen, "HORIZONTAL", "rowOn", "rowFade")
		chosen:Hide()
		row.chosen = chosen
		local light = row:CreateTexture(nil, "HIGHLIGHT")
		light:SetAllPoints()
		light:SetColorTexture(Look.Rgb("hover"))
		row.cells = {}
		local cx = 8
		for index, column in ipairs(columns) do
			local cell = MakeCell(row, column, cx)
			cell.row = row
			row.cells[index] = cell
			cx = cx + column.width
		end
		row:SetScript("OnEnter", function(self)
			if self.data and options.tooltip then Util.Guard("list-tooltip", options.tooltip, self, self.data) end
		end)
		row:SetScript("OnLeave", function() Theme.TooltipHide() end)
		if options.onClick then
			row:SetScript("OnClick", function(self)
				if self.data then Util.Guard("list-click", options.onClick, self.data, self) end
			end)
		end
		return row
	end

	local function Fill(row, data)
		row.data = data
		local position = view.order[data]
		if position and position % 2 == 0 then row.stripe:Show() else row.stripe:Hide() end
		local chosen = options.selected ~= nil and options.selected(data) and true or false
		if chosen then row.chosen:Show() else row.chosen:Hide() end
		-- Chosen, the viewer's own row has the chosen red alone.
		if not chosen and options.mine ~= nil and options.mine(data) then row.mine:Show() else row.mine:Hide() end
		for index, column in ipairs(columns) do FillCell(view, row.cells[index], column, data) end
	end

	local function GuardedFill(row, data)
		local ok, message = pcall(Fill, row, data)
		if not ok then ns.Error("list-fill", message) end
	end

	if HasScrollBox() then
		local scrollBox = Theme.TryCreate("Frame", nil, panel, { "WowScrollBoxList" })
		scrollBox:SetPoint("TOPLEFT", band, "BOTTOMLEFT", 0, -2)
		scrollBox:SetPoint("BOTTOMRIGHT", panel, "BOTTOMRIGHT", -S_GUTTER, 2)
		local scrollBar = Theme.TryCreate("EventFrame", nil, panel, { "MinimalScrollBar" })
		scrollBar:SetPoint("TOPLEFT", scrollBox, "TOPRIGHT", 2, 0)
		scrollBar:SetPoint("BOTTOMLEFT", scrollBox, "BOTTOMRIGHT", 2, 0)
		if scrollBar.SetHideIfUnscrollable then scrollBar:SetHideIfUnscrollable(true) end
		local linear = CreateScrollBoxListLinearView(0, 0, 0, 0, 0)
		linear:SetElementExtent(rowHeight)
		linear:SetElementInitializer("Button", function(button, data)
			if not button.row then
				-- Dressed once: the list hands the same buttons back with other data.
				local dressed = NewRow(button)
				dressed:SetAllPoints(button)
				button.row = dressed
			end
			GuardedFill(button.row, data)
		end)
		ScrollUtil.InitScrollBoxListWithScrollBar(scrollBox, scrollBar, linear)
		view.scrollBox = scrollBox
		view.mode = "scrollbox"
	else
		local holder = CreateFrame("Frame", nil, panel)
		holder:SetPoint("TOPLEFT", band, "BOTTOMLEFT", 0, -2)
		holder:SetPoint("BOTTOMRIGHT", panel, "BOTTOMRIGHT", -4, 2)
		holder:EnableMouseWheel(true)
		holder:SetScript("OnMouseWheel", function(_, delta)
			view.offset = math.max(0, math.min(math.max(0, #view.data - #view.rows), (view.offset or 0) - delta))
			view:Layout()
		end)
		view.holder = holder
		view.offset = 0
		view.mode = "pool"
		function view:Layout()
			local visible = math.max(1, math.floor((self.holder:GetHeight() or rowHeight * 10) / rowHeight))
			for index = 1, visible do
				local row = self.rows[index]
				if not row then
					row = NewRow(self.holder)
					row:SetPoint("TOPLEFT", 0, -(index - 1) * rowHeight)
					row:SetPoint("TOPRIGHT", 0, -(index - 1) * rowHeight)
					self.rows[index] = row
				end
				local data = self.data[index + (self.offset or 0)]
				if data then
					GuardedFill(row, data)
					row:Show()
				else
					row.data = nil
					row:Hide()
				end
			end
			for index = visible + 1, #self.rows do
				self.rows[index]:Hide()
			end
		end
	end

	function view:SetData(list)
		local data = {}
		for index, item in ipairs(list or {}) do data[index] = item end
		self.data = data
		self:Refresh()
	end

	function view:Refresh()
		local list = self.data
		if self.sortKey then
			local key, desc = self.sortField or self.sortKey, self.sortDesc
			table.sort(list, function(a, b)
				local va, vb = a[key], b[key]
				if type(va) == "number" and type(vb) == "number" then
					if va ~= vb then return (va > vb) == desc end
				else
					va, vb = tostring(va or ""), tostring(vb or "")
					if va ~= vb then return (va < vb) ~= desc end
				end
				return (a.rank or 0) < (b.rank or 0)
			end)
		end
		local order = setmetatable({}, { __mode = "k" })
		for index, item in ipairs(list) do order[item] = index end
		self.order = order
		for _, header in ipairs(self.headers) do
			local sorted = header.column.key == self.sortKey
			header.sorted = sorted
			header.label:SetTextColor(Look.Rgb(sorted and "bone" or "muted"))
			PlaceHead(header, sorted)
			if sorted then
				header.arrow:Point(self.sortDesc)
				header.arrow:Show()
			else
				header.arrow:Hide()
			end
		end
		if #list == 0 then self.empty:Show() else self.empty:Hide() end
		if self.mode == "scrollbox" then
			local provider = CreateDataProvider()
			for _, item in ipairs(list) do provider:Insert(item) end
			self.scrollBox:SetDataProvider(provider, ScrollBoxConstants and ScrollBoxConstants.RetainScrollPosition or nil)
		else
			self.offset = 0
			self:Layout()
		end
	end

	function view:SetEmptyText(text)
		self.empty:SetText(text)
	end

	return view
end
