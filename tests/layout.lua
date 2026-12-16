-- Whether the texts a fake client shows stay whole and in their box: not cut
-- (one line wider than its room, or more lines than its height) and not out
-- of the box they are drawn in (the nearest frame they hang in that draws a
-- backdrop or cuts what it holds, else the board; and the sides of a scroll
-- frame on the way), nor one on another (Overlaps); and whether a list's
-- cell is whole in its column (CellTrouble). Places come from the anchors and
-- sizes the mock keeps (Mock.Rect); the widths of texts are estimates
-- (Mock.TextWidth), a little wide. Read only: nothing here changes a frame.
-- Used by tests/look_harness.lua:
--   local Layout = dofile("tests/layout.lua")(Mock)
return function(Mock)
	local Layout = {}
	local SLACK = 1 -- px a text may pass an edge by: rounding

	local function HasText(region)
		return region.kind == "FontString" and type(region.text) == "string" and region.text:find("%S") ~= nil
	end

	-- A name for each region the root holds, by the fields that lead to it
	-- ("board.tabFrames.news.view.linkHint"); lists of regions by their index.
	function Layout.Names(root)
		local names, queue, head = { [root] = "board" }, { root }, 1
		local SKIP = { parent = true, points = true, scripts = true, events = true, children = true, font = true, color = true }
		while queue[head] do
			local frame = queue[head]
			head = head + 1
			local base = names[frame]
			local _, depth = base:gsub("[%.%[]", "")
			if depth < 8 then
				local keys = {}
				for key in pairs(frame) do
					if type(key) == "string" and not SKIP[key] then keys[#keys + 1] = key end
				end
				table.sort(keys)
				for _, key in ipairs(keys) do
					local value = rawget(frame, key)
					if type(value) == "table" and value.kind then
						if not names[value] then
							names[value] = base .. "." .. key
							queue[#queue + 1] = value
						end
					elseif type(value) == "table" then
						for index, item in pairs(value) do
							if type(item) == "table" and item.kind and not names[item] then
								names[item] = ("%s.%s[%s]"):format(base, key, tostring(index))
								queue[#queue + 1] = item
							end
						end
					end
				end
			end
		end
		return names
	end

	-- Whether a region and every frame it hangs in up to the root are shown.
	local function Visible(region, root)
		local seen = 0
		while region and seen < 64 do
			if region.shown == false then return false end
			if region == root then return true end
			region = region.parent
			seen = seen + 1
		end
		return false
	end

	local function Within(region, frame)
		local seen = 0
		while region and seen < 64 do
			if region == frame then return true end
			region = region.parent
			seen = seen + 1
		end
		return false
	end

	-- The box a region is drawn in, and the scroll frame that lies between,
	-- if any: the game cuts what it holds at its sides; past it up and down
	-- is by design.
	local function BoxOf(region, root)
		local frame, scroll, seen = region.parent, nil, 0
		while frame and seen < 64 do
			if frame == root or frame.backdrop or frame.clips then return frame, scroll end
			if frame.kind == "ScrollFrame" then scroll = scroll or frame end
			frame = frame.parent
			seen = seen + 1
		end
		return root, scroll
	end

	-- What is wrong with a text shown, or nil: cut, or out of its box.
	local function Trouble(region, rect, root, cache, Name)
		local size = Mock.FontSize(region)
		local width, height = rect.right - rect.left, rect.top - rect.bottom
		if region.wordWrap == false then
			local wide = Mock.TextWidth(region.text, size)
			if wide > width + SLACK then
				return ("cut: one line of about %d px in %d px"):format(wide, math.floor(width + 0.5))
			end
		else
			local lines, _, overlong = Mock.Lines(region.text, size, math.max(width, 1))
			if overlong then return ("a word wider than its %d px"):format(math.floor(width + 0.5)) end
			local need = Mock.TextHeight(lines, size, region.spacing)
			if need > height + SLACK then
				return ("cut: %d line(s), %d px high, in %d px"):format(lines, need, math.floor(height + 0.5))
			end
		end
		local box, scroll = BoxOf(region, root)
		local edges = Mock.Rect(box, cache, root)
		local sides = scroll and Mock.Rect(scroll, cache, root) or edges
		if edges then
			local out = math.max(edges.left - rect.left, rect.right - edges.right, sides.left - rect.left, rect.right - sides.right)
			if not scroll then out = math.max(out, rect.top - edges.top, edges.bottom - rect.bottom) end
			if out > SLACK then
				return ("out of %s by about %d px"):format(Name(box), math.floor(out + 0.5))
			end
		end
		return nil
	end

	-- The texts shown under a frame (under: the root when nil) that are cut or
	-- run out of their box, each as 'name "text": what'. regions: every region
	-- of the client (client.frames).
	function Layout.Problems(root, regions, under)
		local cache, names, problems = {}, Layout.Names(root), {}
		local function Name(region)
			if names[region] then return names[region] end
			return ("a %s under %s"):format(region.kind or "region", region.parent and Name(region.parent) or "?")
		end
		for _, region in ipairs(regions) do
			if HasText(region) and Visible(region, root) and Within(region, under or root) then
				local rect = Mock.Rect(region, cache, root)
				if rect then
					local trouble = Trouble(region, rect, root, cache, Name)
					if trouble then
						local shown = region.text:gsub("\n", " ")
						problems[#problems + 1] = ('%s "%s": %s'):format(Name(region), shown:sub(1, 60), trouble)
					end
				end
			end
		end
		table.sort(problems)
		return problems
	end

	-- The texts shown, of the regions given, that are drawn one on another,
	-- each pair as '"text" on "text"'.
	function Layout.Overlaps(root, regions)
		local cache, drawn, problems = {}, {}, {}
		for _, region in ipairs(regions) do
			local rect = HasText(region) and Visible(region, root) and Mock.Rect(region, cache, root)
			if rect then
				for _, other in ipairs(drawn) do
					if math.min(rect.right, other.rect.right) - math.max(rect.left, other.rect.left) > SLACK
						and math.min(rect.top, other.rect.top) - math.max(rect.bottom, other.rect.bottom) > SLACK then
						problems[#problems + 1] = ('"%s" on "%s"'):format(region.text:sub(1, 60), other.text:sub(1, 60))
					end
				end
				drawn[#drawn + 1] = { rect = rect, text = region.text }
			end
		end
		return problems
	end

	-- What is wrong with a list's cell, or nil: its line cut at the width it is
	-- held to. The game's scroll box places the rows, no anchor does: Problems
	-- sees none of them (1.0.14).
	function Layout.CellTrouble(text)
		local wide, width = Mock.TextWidth(text.text, Mock.FontSize(text)), text.width or 0
		if not HasText(text) or width <= 0 or wide <= width then return nil end
		return ('"%s" cut: one line of about %d px in %d px'):format(text.text, wide, width)
	end

	-- Where one region is drawn, for a test to look at.
	function Layout.Where(region, root)
		return Mock.Rect(region, {}, root)
	end

	return Layout
end
