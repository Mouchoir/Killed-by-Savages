-- A fake WoW Forever client for headless tests, shared by the probe harness
-- and the addon harness. Run under LuaJIT (Lua 5.1, like the game) from the
-- repo root.
--
-- Every fake client loads the real addon files in its own environment, and a
-- fake guild channel carries hidden messages between clients (GUILD, PARTY,
-- RAID, INSTANCE_CHAT, WHISPER), so pings, records and relays are exercised
-- end to end. Secret values are a stand-in object that raises an error on
-- any read, and every SavedVariables write goes through a serializer that
-- refuses anything the game could not save.

local Mock = {}

--------------------------------------------------------------------------------
-- Secrets: any read of this object fails, like a secret value on Forever.
--------------------------------------------------------------------------------

local function refuse(what)
	return function() error("attempt to " .. what .. " a secret value", 2) end
end

local SECRET = setmetatable({}, {
	__tostring = refuse("tostring"), __concat = refuse("concatenate"), __index = refuse("index"),
	__newindex = refuse("write into"), __len = refuse("take the length of"), __call = refuse("call"),
	__lt = refuse("compare"), __le = refuse("compare"), __unm = refuse("negate"),
	__add = refuse("add"), __sub = refuse("subtract"), __mul = refuse("multiply"), __div = refuse("divide"),
})
Mock.SECRET = SECRET

--------------------------------------------------------------------------------
-- Time: GetTime and GetServerTime move only when the test advances them.
--------------------------------------------------------------------------------

local now = 1000
local server = 1793973600 -- 2026-11-06 14:00 UTC
local timers, sequence = {}, 0

local function schedule(delay, fn)
	sequence = sequence + 1
	timers[#timers + 1] = { at = now + delay, seq = sequence, fn = fn }
end
Mock.schedule = schedule

function Mock.advance(seconds)
	local target = now + seconds
	while true do
		local best
		for index, timer in ipairs(timers) do
			if timer.at <= target then
				local current = best and timers[best]
				if not current or timer.at < current.at or (timer.at == current.at and timer.seq < current.seq) then
					best = index
				end
			end
		end
		if not best then break end
		local timer = table.remove(timers, best)
		server = server + (timer.at - now)
		now = timer.at
		timer.fn()
	end
	server = server + (target - now)
	now = target
end

-- Lets time pass, a second at a time, until a condition holds or a limit
-- is reached: for what the fake guild settles in its own time, such as a
-- journal on its way. Returns whether it held, and the seconds waited. A
-- shorter step looks more often, for what only shows for a moment.
function Mock.advanceUntil(condition, limit, step)
	step = step or 1
	local waited = 0
	while not condition() do
		if waited >= limit then return false, waited end
		Mock.advance(step)
		waited = waited + step
	end
	return true, waited
end

function Mock.Now() return now end
function Mock.Server() return math.floor(server) end

--------------------------------------------------------------------------------
-- SavedVariables: written the way the game does, refused when it could not.
--------------------------------------------------------------------------------

local function Serialize(value, stack)
	if rawequal(value, SECRET) then error("a secret value reached the SavedVariables") end
	local kind = type(value)
	if kind == "string" then return ("%q"):format(value) end
	if kind == "number" then
		if value ~= value or value == math.huge or value == -math.huge then error("non-finite number") end
		return ("%.17g"):format(value)
	end
	if kind == "boolean" or kind == "nil" then return tostring(value) end
	if kind ~= "table" then error("cannot save a " .. kind) end
	if getmetatable(value) ~= nil then error("table with a metatable in the SavedVariables") end
	stack = stack or {}
	if stack[value] then error("cycle in the SavedVariables") end
	stack[value] = true
	local keys = {}
	for key in pairs(value) do keys[#keys + 1] = key end
	table.sort(keys, function(a, b)
		if type(a) == type(b) then return a < b end
		return type(a) == "number"
	end)
	local parts = {}
	for _, key in ipairs(keys) do
		local keyText
		if type(key) == "string" then
			keyText = ("[%q]"):format(key)
		elseif type(key) == "number" then
			keyText = ("[%s]"):format(("%.17g"):format(key))
		else
			error("cannot save a " .. type(key) .. " key")
		end
		parts[#parts + 1] = keyText .. " = " .. Serialize(value[key], stack)
	end
	stack[value] = nil
	return "{\n" .. table.concat(parts, ",\n") .. "\n}"
end
Mock.Serialize = Serialize

function Mock.Roundtrip(value)
	if value == nil then return nil end
	return assert(loadstring("return " .. Serialize(value)))()
end

--------------------------------------------------------------------------------
-- Addons: which files a fake client loads
--------------------------------------------------------------------------------

local sources = {}                   -- path -> the file's text, read once
local function ReadFile(path)
	if not sources[path] then
		local file = assert(io.open(path, "rb"), "cannot open " .. path)
		sources[path] = file:read("*a")
		file:close()
	end
	return sources[path]
end

local function Dir(path)
	return path:match("^(.*)/[^/]*$") or "."
end

-- The Lua files of a TOC, in load order, XML includes resolved to the
-- scripts they name.
function Mock.TocFiles(tocPath)
	local base = Dir(tocPath)
	local files = {}
	local function add(path)
		if path:match("%.xml$") then
			local xml = ReadFile(path)
			for script in xml:gmatch('<Script%s+file="([^"]+)"') do
				add(Dir(path) .. "/" .. script:gsub("\\", "/"))
			end
		else
			files[#files + 1] = path
		end
	end
	for line in ReadFile(tocPath):gmatch("[^\r\n]+") do
		if not line:match("^##") and line:match("%S") then
			add(base .. "/" .. line:gsub("%s+$", ""):gsub("\\", "/"))
		end
	end
	return files
end

Mock.PROBE = { name = "KBSProbe", savedName = "KBSProbeDB", slash = "KBSPROBE", files = { "probe/KBSProbe/KBSProbe.lua" } }
Mock.ADDON = {
	name = "KilledBySavages", savedName = "KilledBySavagesDB", slash = "KILLEDBYSAVAGES",
	files = Mock.TocFiles("addon/KilledBySavages/KilledBySavages.toc"),
}

-- The addon as released under a tag, its files read from this repo's
-- history with git: a member who has not updated yet, in the same guild.
-- nil when git or the tag is not there (a copy without the history; with
-- GIT_DIR set to the repo's, a copy finds it all the same).
function Mock.Released(tag)
	local windows = package.config:sub(1, 1) == "\\"
	local folder = "addon/KilledBySavages"
	local pipe = io.popen(('git archive --format=tar %s -- ":(glob)%s/**/*.lua" ":(glob)%s/**/*.xml" ":(glob)%s/*.toc" %s'):format(tag,
		folder, folder, folder, windows and "2>nul" or "2>/dev/null"), windows and "rb" or "r")
	local tar = pipe and pipe:read("*a") or ""
	if pipe then pipe:close() end
	-- A file in a tar: 512 bytes that say its path, its size in octal at 124
	-- and its kind at 156, then the file, filled up to 512.
	local at = 1
	while at + 511 <= #tar do
		local name, kind = tar:sub(at, at + 99):match("^%Z*"), tar:sub(at + 156, at + 156)
		if name == "" then break end
		local size = tonumber(tar:sub(at + 124, at + 135):match("%d+") or "0", 8)
		if kind == "0" then sources[tag .. "/" .. name] = tar:sub(at + 512, at + 511 + size) end
		at = at + 512 + math.ceil(size / 512) * 512
	end
	local toc = ("%s/%s/KilledBySavages.toc"):format(tag, folder)
	if not sources[toc] then return nil end
	return { name = Mock.ADDON.name, savedName = Mock.ADDON.savedName, slash = Mock.ADDON.slash, files = Mock.TocFiles(toc) }
end

--------------------------------------------------------------------------------
-- The world: players, the guild, Horde victims
--------------------------------------------------------------------------------

local REALM = "Ashbringer"
Mock.REALM = REALM
local RESULT = {
	Success = 0, InvalidPrefix = 1, InvalidMessage = 2, AddonMessageThrottle = 3, InvalidChatType = 4,
	NotInGroup = 5, TargetRequired = 6, InvalidChannel = 7, ChannelThrottle = 8, GeneralError = 9,
	NotInGuild = 10, AddOnMessageLockdown = 11,
}
Mock.RESULT = RESULT

-- Fictional guild ranks, like Forever's "First Last" world: rank 0 is the
-- guild master, ranks 0 to 2 may speak in officer chat.
local RANKS = { "Warlord", "Herald", "Blade", "Scout", "Squire", "Prey" }
local OFFICER_RANKS = { [0] = true, [1] = true, [2] = true }
Mock.RANKS = RANKS

local function Guid(number, server_)
	return ("Player-%d-%08X"):format(server_ or 1234, number)
end
Mock.Guid = Guid

local players = {}
local guildRoster = {}
local clients = {}
local network = { sent = {} }
Mock.players, Mock.clients, Mock.network = players, clients, network

function Mock.AddPlayer(guid, facts)
	facts.realm = facts.realm or ""
	facts.level = facts.level or 60
	players[guid] = facts
	return facts
end

-- A copy of the roster as it stands, to change a rank and set it again.
function Mock.GuildRoster()
	local copy = {}
	for index, entry in ipairs(guildRoster) do
		copy[index] = { guid = entry.guid, rank = entry.rank, note = entry.note }
	end
	return copy
end

-- Entries are GUIDs (rank 3, a member) or { guid = ..., rank = n, note =
-- its public note: a string, Mock.SECRET, or anything a test needs }.
function Mock.SetGuildRoster(list)
	guildRoster = {}
	for index, entry in ipairs(list) do
		if type(entry) == "string" then
			guildRoster[index] = { guid = entry, rank = 3 }
		else
			guildRoster[index] = entry
		end
	end
end

local HORDE = {
	{ guid = Guid(101), name = "Gruk Bonecrusher", class = "WARRIOR", race = "Orc", guild = "Blood Pact" },
	{ guid = Guid(102), name = "Zaljin Darkspear", class = "SHAMAN", race = "Troll" },
	{ guid = Guid(103), name = "Moro Stillwind", class = "DRUID", race = "Tauren" },
	{ guid = Guid(104), name = "Sylas Mournhollow", class = "MAGE", race = "Scourge" },
	{ guid = Guid(105), name = "Thrag Ironhide", class = "ROGUE", race = "Orc" },
	{ guid = Guid(106), name = "Vexa Cinderhorn", class = "HUNTER", race = "Tauren" },
}
for _, horde in ipairs(HORDE) do
	Mock.AddPlayer(horde.guid, { name = horde.name, class = horde.class, race = horde.race, faction = "Horde", guild = horde.guild })
end
Mock.HORDE = HORDE

-- The guild's event log as the server keeps it: per guild, its last hundred
-- lines, each with the server time it happened at.
local guildLogs = {}
Mock.guildLogs = guildLogs
Mock.GUILD_LOG_KEPT = 100

-- A line of a guild's log, now: "invite", "join", "promote", "demote",
-- "remove" or "quit", with the client's two names and rank.
function Mock.GuildEvent(guild, kind, player1, player2, rank)
	local log = guildLogs[guild]
	if not log then
		log = {}
		guildLogs[guild] = log
	end
	log[#log + 1] = { kind = kind, player1 = player1, player2 = player2, rank = rank, at = math.floor(server) }
	while #log > Mock.GUILD_LOG_KEPT do table.remove(log, 1) end
end

-- The French client's answer to a whisper nobody can receive.
local NOT_PLAYING = "Aucun joueur nommé '%s' ne joue actuellement."
Mock.NOT_PLAYING = NOT_PLAYING

local function deliver(from, prefix, text, channel, target)
	network.sent[#network.sent + 1] = { from = from.name, channel = channel, text = text, at = now, target = target }
	local found = false
	for _, client in ipairs(clients) do
		if channel == "WHISPER" and client.online and target == client.state.name then found = true end
		if client.online and client.prefixes[prefix] then
			local st, fs = client.state, from.state
			local reach = false
			if channel == "GUILD" then
				-- In game our own guild messages came back on some characters
				-- and not on others; the mock takes the harder case: no echo.
				reach = client ~= from and st.guild ~= nil and st.guild == fs.guild
			elseif channel == "WHISPER" then
				reach = target == st.name
			elseif channel == "INSTANCE_CHAT" then
				reach = st.bucket == "bg" and fs.bucket == "bg"
			elseif channel == "PARTY" or channel == "RAID" then
				reach = st.groupId ~= nil and st.groupId == fs.groupId
			end
			if reach then
				local generation = client.generation
				schedule(0.05, function()
					if client.online and client.generation == generation then
						-- The sender comes as "First Last", no realm (seen in game).
						client.fire("CHAT_MSG_ADDON", prefix, text, channel, fs.name)
					end
				end)
			end
		end
	end
	if channel == "WHISPER" and not found then
		-- The server tells the sender, as a system line in its chat.
		schedule(0.05, function()
			if from.online and from.system then from.system(NOT_PLAYING:format(target)) end
		end)
	end
end

--------------------------------------------------------------------------------
-- Frames: just enough widget API for the addons and their windows.
--------------------------------------------------------------------------------

-- Text sizes, for tests/layout.lua and the widths of Mock.MEASURE. The fake
-- client draws nothing: a text's width is an estimate from its letters, in
-- shares of its font's size, after Friz Quadrata, the game's face (a little
-- wide rather than narrow, so that a text found to fit does in game).
local FONT_OBJECT_SIZES = {
	GameFontHighlightSmall = 10, GameFontNormalSmall = 10, GameFontDisableSmall = 10, GameFontRedSmall = 10,
	GameFontHighlight = 12, GameFontNormal = 12, GameFontDisable = 12, GameFontRed = 12, GameFontGreen = 12,
	GameFontNormalLarge = 16, GameFontHighlightLarge = 16, GameFontDisableLarge = 16, GameFontNormalHuge = 20,
}
local NARROW = { i = 0.27, l = 0.27, j = 0.29, t = 0.34, f = 0.34, r = 0.4, I = 0.32, ["."] = 0.28, [","] = 0.28,
	[":"] = 0.28, [";"] = 0.28, ["'"] = 0.24, ["!"] = 0.3, ["|"] = 0.26, ["("] = 0.34, [")"] = 0.34, ["["] = 0.34,
	["]"] = 0.34, [" "] = 0.29, m = 0.84, w = 0.76, M = 0.9, W = 0.98, ["%"] = 0.82, ["@"] = 0.9 }

function Mock.FontSize(region)
	if type(region) ~= "table" then return 12 end
	if type(region.font) == "table" and type(region.font.size) == "number" then return region.font.size end
	return FONT_OBJECT_SIZES[region.fontObject] or 12
end

-- The letters a text shows, its markup left out: colours, links, textures
-- (a texture taken as one wide letter).
local function Visible(text)
	text = tostring(text or "")
	text = text:gsub("||", "\1")
	text = text:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")
	text = text:gsub("|H.-|h(.-)|h", "%1")
	text = text:gsub("|T.-|t", "M")
	return (text:gsub("\1", "|"))
end

-- The shares below, made wider to match the game: in the Savages look the
-- line under the news tab's title (Friz Quadrata, 10 px) is cut at 354 px
-- after "1 annonce. Elles viennent de Discord, écrites ici par les grades
-- qui", which the shares alone put at 313 px (a screenshot of 1.0.11).
local WIDER = 1.13

-- The width of one line of text at a size. Mock.STRETCH makes every letter
-- wider still by that factor: in game the same text is wider or narrower as
-- the interface scale rounds its letters to whole pixels.
local function LineWidth(text, size)
	local width = 0
	for char in text:gmatch("[%z\1-\127\194-\244][\128-\191]*") do
		local share = NARROW[char]
		if not share then
			if #char > 1 then
				share = 0.56
			elseif char:match("%u") then
				share = 0.68
			elseif char:match("%d") then
				share = 0.57
			elseif char:match("%l") then
				share = 0.54
			else
				share = 0.52
			end
		end
		width = width + share * size
	end
	return width * WIDER * (Mock.STRETCH or 1)
end

-- A text's width at a size: its longest line (a "\n" starts one).
function Mock.TextWidth(text, size)
	local widest = 0
	for line in (Visible(text) .. "\n"):gmatch("([^\n]*)\n") do
		widest = math.max(widest, LineWidth(line, size or 12))
	end
	return math.ceil(widest)
end

-- How many lines a text takes in a width, its words wrapped as the game does
-- (a word never cut: one wider than the width runs past it), the widest line
-- drawn, and whether a word alone was wider than the width.
function Mock.Lines(text, size, width)
	local lines, widest, overlong = 0, 0, false
	local space = LineWidth(" ", size or 12)
	for paragraph in (Visible(text) .. "\n"):gmatch("([^\n]*)\n") do
		local used = nil
		for word in paragraph:gmatch("%S+") do
			local wide = LineWidth(word, size or 12)
			if wide > width then overlong = true end
			if used and used + space + wide <= width then
				used = used + space + wide
			else
				if used then widest = math.max(widest, used) end
				lines = lines + 1
				used = wide
			end
		end
		if used then widest = math.max(widest, used) else lines = lines + 1 end
	end
	return lines, math.ceil(widest), overlong
end

-- The height of lines of text at a size, the gap set between lines (SetSpacing) included.
function Mock.TextHeight(lines, size, spacing)
	return lines * (size or 12) + math.max(0, lines - 1) * (spacing or 0)
end

-- Which side of a region each point names, across and up.
local ACROSS = { TOPLEFT = "L", LEFT = "L", BOTTOMLEFT = "L", TOP = "C", CENTER = "C", BOTTOM = "C",
	TOPRIGHT = "R", RIGHT = "R", BOTTOMRIGHT = "R" }
local UP = { TOPLEFT = "T", TOP = "T", TOPRIGHT = "T", LEFT = "M", CENTER = "M", RIGHT = "M",
	BOTTOMLEFT = "B", BOTTOM = "B", BOTTOMRIGHT = "B" }
local POINT_ORDER = { TOPLEFT = 0, TOP = 1, TOPRIGHT = 2, LEFT = 3, CENTER = 4, RIGHT = 5, BOTTOMLEFT = 6, BOTTOM = 7,
	BOTTOMRIGHT = 8 }

local function HasText(region)
	return region.kind == "FontString" and type(region.text) == "string" and region.text:find("%S") ~= nil
end

-- The frame a region's place is counted from: the highest it hangs in below
-- the screen (UIParent, or nothing).
function Mock.RootOf(region)
	local seen = 0
	while region.parent and region.parent.name ~= "UIParent" and seen < 64 do
		region = region.parent
		seen = seen + 1
	end
	return region
end

-- Where a region is drawn: left, right, top, bottom, y up from its root's
-- top left corner (Mock.RootOf, at its own size), from the anchors kept; nil
-- when it hangs on nothing placed. Two anchors across (or up) set its width
-- (height); else the size set, or for a text its text's width and the
-- height of its lines in that width. cache: one table per question asked.
function Mock.Rect(region, cache, root)
	cache = cache or {}
	root = root or Mock.RootOf(region)
	if cache[region] ~= nil then return cache[region] or nil end
	if region == root then
		local rect = { left = 0, right = region.width or 0, top = 0, bottom = -(region.height or 0) }
		cache[region] = rect
		return rect
	end
	cache[region] = false
	local points = region.points
	-- A scroll frame's child hangs at its top left corner, moved up by the
	-- scroll, as in game (its own points, if any, are kept).
	if (type(points) ~= "table" or #points == 0) and type(region.scrollFrame) == "table" then
		points = { { point = "TOPLEFT", relativeTo = region.scrollFrame, relativePoint = "TOPLEFT", x = 0,
			y = region.scrollFrame.verticalScroll or 0 } }
	end
	if type(points) ~= "table" or #points == 0 then return nil end
	-- Two points that set the same side (LEFT and RIGHT both set the middle
	-- up and down): the game keeps one, and a label hung LEFT on a box and
	-- RIGHT on its panel shows beside the box. Kept here: the first in the
	-- order of points (TOPLEFT, TOP, TOPRIGHT, LEFT, CENTER, RIGHT...).
	local ordered = {}
	for _, anchor in ipairs(points) do ordered[#ordered + 1] = anchor end
	table.sort(ordered, function(a, b) return (POINT_ORDER[a.point] or 9) < (POINT_ORDER[b.point] or 9) end)
	local left, right, middleX, top, bottom, middleY
	for _, anchor in ipairs(ordered) do
		local on = anchor.relativeTo or region.parent
		local base = type(on) == "table" and Mock.Rect(on, cache, root)
		if not base then return nil end
		local across, up = ACROSS[anchor.relativePoint], UP[anchor.relativePoint]
		local mine, mineUp = ACROSS[anchor.point], UP[anchor.point]
		if not (across and mine) then return nil end
		local x = (across == "L" and base.left or across == "R" and base.right or (base.left + base.right) / 2) + anchor.x
		local y = (up == "T" and base.top or up == "B" and base.bottom or (base.top + base.bottom) / 2) + anchor.y
		if mine == "L" then left = left or x elseif mine == "R" then right = right or x else middleX = middleX or x end
		if mineUp == "T" then top = top or y elseif mineUp == "B" then bottom = bottom or y else middleY = middleY or y end
	end
	local text = HasText(region)
	local size = Mock.FontSize(region)
	local width
	if left and right then
		width = right - left
	else
		width = (region.width or 0) > 0 and region.width or (text and Mock.TextWidth(region.text, size)) or 0
		if left then
			right = left + width
		elseif right then
			left = right - width
		elseif middleX then
			left, right = middleX - width / 2, middleX + width / 2
		else
			return nil
		end
	end
	if not (top and bottom) then
		local height = (region.height or 0) > 0 and region.height or nil
		if not height and text then
			local lines = 1
			if region.wordWrap ~= false and width > 0 then lines = Mock.Lines(region.text, size, width) end
			height = Mock.TextHeight(lines, size, region.spacing)
		end
		height = height or 0
		if top then
			bottom = top - height
		elseif bottom then
			top = bottom + height
		elseif middleY then
			top, bottom = middleY + height / 2, middleY - height / 2
		else
			return nil
		end
	end
	local rect = { left = left, right = right, top = top, bottom = bottom }
	cache[region] = rect
	return rect
end

local FIELD_KEYS = {
	Low = true, High = true, Text = true, Inset = true, TitleText = true, Bg = true, Icon = true, NineSlice = true, ScrollBar = true,
	Instructions = true,
}

local function NewFrame(client, kind, name)
	local frame = { kind = kind or "Frame", name = name, shown = true, scripts = {}, events = {}, text = "", children = {} }
	local methods = {}
	function methods.RegisterEvent(self, event)
		if client.forbidden[event] then error(("Frame:RegisterEvent(): %s is forbidden"):format(event)) end
		self.events[event] = true
	end
	function methods.UnregisterEvent(self, event) self.events[event] = nil end
	function methods.RegisterUnitEvent(self, event) self.events[event] = true end
	function methods.SetScript(self, handler, fn) self.scripts[handler] = fn end
	function methods.GetScript(self, handler) return self.scripts[handler] end
	function methods.HookScript(self, handler, fn) self.scripts[handler] = fn end
	function methods.Show(self) self.shown = true end
	function methods.Hide(self) self.shown = false end
	function methods.SetShown(self, shown) self.shown = shown and true or false end
	function methods.IsShown(self) return self.shown end
	function methods.IsVisible(self) return self.shown end
	function methods.SetText(self, text)
		local before = self.text
		self.text = text
		-- An edit box hears of every change of its text, typed or not (userInput false).
		if self.kind == "EditBox" and text ~= before and self.scripts.OnTextChanged then
			self.scripts.OnTextChanged(self, false)
		end
	end
	function methods.SetEnabled(self, enabled) self.enabled = enabled and true or false end
	function methods.Enable(self) self.enabled = true end
	function methods.Disable(self) self.enabled = false end
	function methods.IsEnabled(self) return self.enabled ~= false end
	function methods.SetTextColor(self, r, g, b, a) self.color = { r, g, b, a } end
	function methods.GetText(self) return self.text end
	function methods.GetName(self) return self.name end
	-- The size set, or 100; with Mock.MEASURE, the size it is drawn at when
	-- its anchors give one (Mock.Rect), as in game once laid out.
	function methods.GetWidth(self)
		if Mock.MEASURE and type(self.points) == "table" and #self.points > 0 then
			local rect = Mock.Rect(self)
			if rect then return rect.right - rect.left end
		end
		return self.width or 100
	end
	function methods.GetHeight(self)
		if Mock.MEASURE and type(self.points) == "table" and #self.points > 0 then
			local rect = Mock.Rect(self)
			if rect then return rect.top - rect.bottom end
		end
		return self.height or 100
	end
	function methods.SetSize(self, width, height) self.width, self.height = width, height end
	function methods.SetWidth(self, width) self.width = width end
	function methods.SetHeight(self, height) self.height = height end
	-- How wide a text is: 50 px, or with Mock.MEASURE set an estimate from its
	-- letters and its font's size (Mock.TextWidth), so that what sizes itself
	-- on its text does so as in game. Of a line held to a width, no more than
	-- that width, as the game may tell: nothing is to count on more (1.0.14).
	function methods.GetStringWidth(self)
		if not Mock.MEASURE then return 50 end
		local wide = Mock.TextWidth(self.text, Mock.FontSize(self))
		if self.wordWrap == false and (self.width or 0) > 0 then return math.min(wide, self.width) end
		return wide
	end
	-- The level and the strata a frame is drawn at, kept to be read back (1
	-- and MEDIUM unless set).
	function methods.GetFrameLevel(self) return self.frameLevel or 1 end
	function methods.SetFrameLevel(self, level) self.frameLevel = level end
	function methods.SetFrameStrata(self, strata) self.frameStrata = strata end
	function methods.GetFrameStrata(self) return self.frameStrata or "MEDIUM" end
	function methods.GetParent(self) return self.parent end
	function methods.SetParent(self, parent) self.parent = parent end
	function methods.SetID(self, id) self.id = id end
	function methods.GetID(self) return self.id or 0 end
	function methods.GetPoint() return nil end
	-- Where a region hangs, kept for tests/layout.lua (the addons read none of
	-- it back): each anchor's point, the region it hangs on (nil: its parent),
	-- that region's point and the offsets. A point set again replaces its
	-- anchor, as in game.
	function methods.SetPoint(self, point, relativeTo, relativePoint, x, y)
		if type(relativeTo) == "number" then
			relativeTo, relativePoint, x, y = nil, point, relativeTo, relativePoint
		elseif type(relativePoint) == "number" then
			relativePoint, x, y = point, relativePoint, x
		end
		if type(relativeTo) == "string" then relativeTo = client.env and client.env[relativeTo] end
		self.points = self.points or {}
		for index, anchor in ipairs(self.points) do
			if anchor.point == point then
				table.remove(self.points, index)
				break
			end
		end
		self.points[#self.points + 1] = { point = point, relativeTo = relativeTo, relativePoint = relativePoint or point,
			x = x or 0, y = y or 0 }
	end
	function methods.ClearAllPoints(self) self.points = {} end
	-- A scroll frame's child and its scroll, kept for Mock.Rect.
	function methods.SetScrollChild(self, child)
		self.scrollChild = child
		if type(child) == "table" then child.scrollFrame = self end
	end
	function methods.GetScrollChild(self) return self.scrollChild end
	function methods.SetVerticalScroll(self, value) self.verticalScroll = value end
	function methods.GetVerticalScroll(self) return self.verticalScroll or 0 end
	function methods.SetAllPoints(self, relativeTo)
		if type(relativeTo) ~= "table" then relativeTo = nil end
		self.points = {
			{ point = "TOPLEFT", relativeTo = relativeTo, relativePoint = "TOPLEFT", x = 0, y = 0 },
			{ point = "BOTTOMRIGHT", relativeTo = relativeTo, relativePoint = "BOTTOMRIGHT", x = 0, y = 0 },
		}
	end
	-- Whether a long text goes on more lines (a text's default in game), and
	-- the font object it is drawn with: kept to be read back.
	function methods.SetWordWrap(self, wrap) self.wordWrap = wrap and true or false end
	function methods.SetFontObject(self, object) self.fontObject = object end
	function methods.SetSpacing(self, spacing) self.spacing = spacing end
	-- A frame drawn as a box (a backdrop), or that cuts what it holds at its
	-- edges: what a text must stay in (tests/layout.lua).
	function methods.SetBackdrop(self, backdrop) self.backdrop = backdrop ~= nil end
	function methods.SetClipsChildren(self, clips) self.clips = clips and true or false end
	-- A text's height with Mock.MEASURE: its lines in its width (nil without).
	function methods.GetStringHeight(self)
		if not Mock.MEASURE then return nil end
		local size = Mock.FontSize(self)
		local lines = 1
		if self.wordWrap ~= false and (self.width or 0) > 0 then lines = Mock.Lines(self.text, size, self.width) end
		return Mock.TextHeight(lines, size, self.spacing)
	end
	function methods.GetValue(self) return self.value or 1 end
	function methods.SetValue(self, value)
		local before = self.value
		self.value = value
		-- A slider hears of every change of its value, dragged or not (userInput false).
		if self.kind == "Slider" and value ~= before and self.scripts.OnValueChanged then
			self.scripts.OnValueChanged(self, value, false)
		end
	end
	-- Tooltip lines, kept as text ("left | right" for a double line), and the
	-- colours of each line ({ r, g, b } or { lr, lg, lb, rr, rg, rb }).
	function methods.SetOwner(self, owner, anchor) self.tooltipOwner, self.tooltipAnchor = owner, anchor end
	function methods.ClearLines(self) self.tooltipLines, self.tooltipColors = {}, {} end
	function methods.AddLine(self, text, r, g, b)
		self.tooltipLines, self.tooltipColors = self.tooltipLines or {}, self.tooltipColors or {}
		self.tooltipLines[#self.tooltipLines + 1] = tostring(text)
		self.tooltipColors[#self.tooltipLines] = { r, g, b }
	end
	function methods.AddDoubleLine(self, left, right, lr, lg, lb, rr, rg, rb)
		self.tooltipLines, self.tooltipColors = self.tooltipLines or {}, self.tooltipColors or {}
		self.tooltipLines[#self.tooltipLines + 1] = tostring(left) .. " | " .. tostring(right)
		self.tooltipColors[#self.tooltipLines] = { lr, lg, lb, rr, rg, rb }
	end
	function methods.SetScale(self, scale) self.scale = scale end
	function methods.GetScale(self) return self.scale or 1 end
	function methods.GetChecked(self) return self.checked == true end
	function methods.SetChecked(self, checked) self.checked = checked end
	-- The keyboard goes to one edit box at a time; taking and losing it runs
	-- the box's scripts, as in game.
	function methods.SetFocus(self)
		if client.focus == self then return end
		if client.focus then client.focus:ClearFocus() end
		client.focus = self
		if self.scripts.OnEditFocusGained then self.scripts.OnEditFocusGained(self) end
	end
	function methods.ClearFocus(self)
		if client.focus ~= self then return end
		client.focus = nil
		if self.scripts.OnEditFocusLost then self.scripts.OnEditFocusLost(self) end
	end
	function methods.HasFocus(self) return client.focus == self end
	-- What is selected in an edit box: everything, or nothing with (0, 0).
	function methods.HighlightText(self, from, to) self.highlight = not (from == 0 and to == 0) end
	-- The file, size and flags a text is drawn with, kept to be read back.
	function methods.SetFont(self, path, size, flags)
		self.font = { path = path, size = size, flags = flags }
		return true
	end
	-- The file a texture shows and the part of it drawn (left, right, top,
	-- bottom: a top past the bottom turns it upside down), kept to be read back.
	function methods.SetTexture(self, path)
		self.texturePath = path
		return true
	end
	function methods.SetTexCoord(self, ...) self.texCoord = { ... } end
	-- A flat colour on a texture, kept to be read back: { r, g, b, a }.
	function methods.SetColorTexture(self, r, g, b, a) self.colorTexture = { r, g, b, a } end
	function methods.GetNormalTexture() return nil end
	local function Region(self, regionKind)
		local region = NewFrame(client, regionKind)
		region.parent = self
		return region
	end
	function methods.CreateTexture(self) return Region(self, "Texture") end
	function methods.CreateFontString(self, _, _, template)
		local region = Region(self, "FontString")
		region.fontObject = template
		return region
	end
	function methods.CreateMaskTexture(self) return Region(self, "MaskTexture") end
	function methods.CreateAnimationGroup(self) return Region(self, "AnimationGroup") end
	-- A group keeps its animations, each with its kind (Alpha, Scale...).
	function methods.CreateAnimation(self, animKind)
		local anim = Region(self, "Animation")
		anim.animKind = animKind
		self.animations = self.animations or {}
		self.animations[#self.animations + 1] = anim
		return anim
	end
	-- Unknown methods are no-ops; unknown fields (lower case, or the child
	-- regions templates add) are nil, as on a frame the game creates.
	setmetatable(frame, {
		__index = function(_, key)
			if methods[key] then return methods[key] end
			if type(key) == "string" and key:match("^%u") and not FIELD_KEYS[key] then
				return function() end
			end
			return nil
		end,
	})
	client.frames[#client.frames + 1] = frame
	return frame
end
Mock.NewFrame = NewFrame

--------------------------------------------------------------------------------
-- A fake Forever client
--------------------------------------------------------------------------------

function Mock.NewClient(spec)
	local addon = spec.addon or Mock.PROBE
	local client = {
		name = spec.name, guid = spec.guid, online = false, prefixes = {}, chat = {}, filters = {}, windows = {},
		frames = {}, forbidden = {}, saved = spec.saved, generation = 0, addon = addon,
	}
	local first, surname = spec.name:match("^(%S+) (.+)$")
	local st = {
		name = spec.name, first = first, surname = surname,
		realm = REALM, fullName = spec.name .. "-" .. REALM, guid = spec.guid,
		class = spec.class, race = spec.race or "Human", guild = spec.guild, pet = spec.pet,
		locale = spec.locale or "frFR", battleTag = spec.battleTag, rank = spec.rank or 3,
		bucket = "world", zone = "Contreforts de Hautebrande", subzone = "Moulin-de-Tarren",
		mapID = 1424, x = 0.6123, y = 0.2034,
		secretIdentity = false, secretStats = false, secretScore = false, chatLocked = false,
		restrictions = { Combat = false, Encounter = false, ChallengeMode = false, PvPMatch = false, Map = false, Chat = false },
		session = 0, lifetime = spec.lifetime or 100, recapReadyAt = 0, throttle = 0,
	}
	client.state = st
	client.key = st.fullName
	Mock.AddPlayer(spec.guid, {
		name = spec.name, class = spec.class, race = st.race, faction = "Alliance",
		guild = spec.guild, lifetime = spec.lifetime or 100,
	})

	local function unitGuid(unit)
		if unit == "player" then return st.guid end
		if unit == "pet" then return st.pet end
		if unit == "target" then return st.target end
		if unit == "mouseover" then return st.mouseover end
		if st.nameplates and st.nameplates[unit] then return st.nameplates[unit] end
		local group = st.group
		if group then
			local index = tonumber(unit:match("^party(%d)$") or "")
			if index and group.kind == "party" then return group.others[index] and group.others[index].guid end
			index = tonumber(unit:match("^partypet(%d)$") or "")
			if index and group.kind == "party" then return group.others[index] and group.others[index].pet end
			index = tonumber(unit:match("^raid(%d+)$") or "")
			if index and group.kind == "raid" then return group.members[index] and group.members[index].guid end
			index = tonumber(unit:match("^raidpet(%d+)$") or "")
			if index and group.kind == "raid" then return group.members[index] and group.members[index].pet end
		end
		return nil
	end

	local function playerOf(unit)
		local guid = unitGuid(unit)
		return guid and players[guid]
	end

	local function rankOf(guid)
		for _, entry in ipairs(guildRoster) do
			if entry.guid == guid then return entry.rank end
		end
		return nil
	end

	local function boot()
		client.generation = client.generation + 1
		local generation = client.generation
		client.frames = {}
		client.focus = nil
		local env = setmetatable({}, { __index = _G })
		env._G = env
		client.env = env

		local function later(delay, fn)
			schedule(delay, function()
				if client.online and client.generation == generation then fn() end
			end)
		end

		-- Lua as the game ships it
		env.date, env.time = os.date, os.time
		env.issecretvalue = function(value) return rawequal(value, SECRET) end
		-- st.secretTable: the one table the client keeps secret, when a test
		-- needs one (a death recap's hit).
		env.issecrettable = function(value) return st.secretTable ~= nil and rawequal(value, st.secretTable) end
		env.canaccessvalue = function(value) return not rawequal(value, SECRET) end
		env.WOW_PROJECT_ID = 18
		env.SlashCmdList = {}
		env.geterrorhandler = function() return function(message) error(message, 0) end end
		env.securecallfunction = function(fn, ...) return fn(...) end
		env.securecall = function(fn, ...) return fn(...) end
		-- A hook runs after the function it watches, with the same arguments,
		-- and what the function returned still reaches the caller.
		env.hooksecurefunc = function(owner, name, hook)
			if type(owner) == "string" then owner, name, hook = env, owner, name end
			local original = owner[name]
			if type(original) ~= "function" or type(hook) ~= "function" then error("hooksecurefunc(): nothing to hook") end
			owner[name] = function(...)
				local results = { original(...) }
				hook(...)
				return unpack(results, 1, table.maxn(results))
			end
		end
		-- The call stack, as a test sets it: where a chat whisper came from.
		env.debugstack = function() return client.stack end
		env.strsplit = function(delimiter, text) return unpack((function()
			local out = {}
			for piece in (text .. delimiter):gmatch("(.-)" .. delimiter:gsub("%p", "%%%0")) do out[#out + 1] = piece end
			return out
		end)()) end
		-- The global aliases the game adds to the string and table libraries.
		env.strmatch, env.strfind, env.strsub, env.strlower, env.strupper = string.match, string.find, string.sub, string.lower, string.upper
		env.strlen, env.strrep, env.strbyte, env.strchar, env.format, env.gsub = string.len, string.rep, string.byte, string.char, string.format, string.gsub
		env.strtrim = function(text) return (text:gsub("^%s+", ""):gsub("%s+$", "")) end
		env.strjoin = function(delimiter, ...) return table.concat({ ... }, delimiter) end
		env.tinsert, env.tremove, env.wipe = table.insert, table.remove, function(t) for k in pairs(t) do t[k] = nil end return t end
		env.tostringall = function(...)
			local out = {}
			for index = 1, select("#", ...) do out[index] = tostring((select(index, ...))) end
			return unpack(out)
		end
		env.max, env.min, env.floor, env.ceil, env.abs = math.max, math.min, math.floor, math.ceil, math.abs

		-- Client, frames, timers
		env.CreateFrame = function(kind, name, parent)
			local frame = NewFrame(client, kind, name)
			frame.parent = parent
			if type(parent) == "table" and type(parent.children) == "table" then
				parent.children[#parent.children + 1] = frame
			end
			if name then env[name] = frame end
			return frame
		end
		env.UIParent = NewFrame(client, "Frame", "UIParent")
		env.Minimap = NewFrame(client, "Frame", "Minimap")
		env.MinimapCluster = NewFrame(client, "Frame", "MinimapCluster")
		env.GameTooltip = NewFrame(client, "GameTooltip", "GameTooltip")
		env.UISpecialFrames = {}
		env.ChatFontNormal = {}
		env.LOCALIZED_CLASS_NAMES_MALE = { WARRIOR = "Guerrier", MAGE = "Mage", HUNTER = "Chasseur", ROGUE = "Voleur",
			PALADIN = "Paladin", PRIEST = "Prêtre", SHAMAN = "Chaman", WARLOCK = "Démoniste", DRUID = "Druide" }
		env.SOUNDKIT = { IG_CHARACTER_INFO_OPEN = 839, IG_CHARACTER_INFO_CLOSE = 840 }
		env.PlaySound = function() end
		-- The 12.x list: enough of it to run every row initializer once.
		env.ScrollBoxConstants = { RetainScrollPosition = 1, AlignNearest = 2 }
		env.CreateScrollBoxListLinearView = function()
			local view = {}
			function view:SetElementExtent(extent) self.extent = extent end
			function view:SetElementInitializer(_, fn) self.init = fn end
			function view:SetElementExtentCalculator() end
			function view:SetElementFactory() end
			function view:SetPadding() end
			return view
		end
		env.CreateDataProvider = function(list)
			local provider = { list = list or {} }
			function provider:Insert(item) self.list[#self.list + 1] = item end
			function provider:GetSize() return #self.list end
			return provider
		end
		env.ScrollUtil = {
			InitScrollBoxListWithScrollBar = function(box, _, view)
				box.view = view
				-- Like the game's, the list keeps its buttons and hands them to the
				-- initializer again with other data on every refresh or scroll.
				box.SetDataProvider = function(self, provider)
					self.provider = provider
					self.pool = self.pool or {}
					self.rows = {}
					for index, item in ipairs(provider.list) do
						local row = self.pool[index]
						if not row then
							row = NewFrame(client, "Button")
							self.pool[index] = row
						end
						view.init(row, item)
						self.rows[#self.rows + 1] = row
					end
				end
			end,
		}
		env.DEFAULT_CHAT_FRAME = { AddMessage = function(_, text) client.chat[#client.chat + 1] = text end }
		-- Chat windows, as Forever's chat code (1.60.1) keeps them: 1 to 3 are
		-- the client's own (general, combat log, voice), an addon opens 4 to
		-- 10. A closed window keeps its name, hidden and out of the dock; a
		-- docked tab behind another is hidden but docked. They outlive a
		-- reload, as the game's do; the general tab is selected at login.
		-- A window's frame carries its own docked flag and has a tab button,
		-- shown while the window is in use. A test can make one of these
		-- signs disagree with the window (frameDocked, frameShown, tabShown:
		-- true, false, or the secret value), or the frame refuse to say
		-- whether it is shown (frameShown = "fails").
		env.NUM_CHAT_WINDOWS = 10
		env.Constants = { ChatFrameConstants = { MaxChatWindows = 10 } }
		env.GENERAL_CHAT_DOCK = {}
		env.ChatFrame1 = env.DEFAULT_CHAT_FRAME
		env.DEFAULT_CHAT_FRAME.GetID = function() return 1 end
		client.selected = env.DEFAULT_CHAT_FRAME
		-- FCF_IsChatWindowIndexActive: the saved shown flag, or the frame
		-- docked. A window whose setup was written while its frame was not in
		-- use (setupOnly, below) has no docked frame before the next load.
		local function ChatActive(index)
			if index <= 3 then return true end
			local window = client.windows[index]
			return window ~= nil and (window.shown or (window.docked ~= nil and not window.setupOnly))
		end
		local function ChatFrameFor(index, window)
			local groups = {}
			for _, group in ipairs(window.groups or {}) do groups[#groups + 1] = group end
			window.frame = setmetatable({
				messageTypeList = groups, channelList = {},
				GetID = function() return index end,
				IsShown = function()
					if window.frameShown == "fails" then error("IsShown is not available now") end
					if window.setupOnly then return false end
					if window.frameShown ~= nil then return window.frameShown end
					return window.shown and true or false
				end,
				AddMessage = function(_, text) window.lines[#window.lines + 1] = text end,
			}, { __index = function(_, key)
				if key ~= "isDocked" then return nil end
				if window.setupOnly then return nil end
				if rawequal(window.frameDocked, SECRET) then return SECRET end
				if window.frameDocked ~= nil then return window.frameDocked and 1 or nil end
				return window.docked ~= nil and 1 or nil
			end })
			env["ChatFrame" .. index] = window.frame
			env["ChatFrame" .. index .. "Tab"] = {
				IsShown = function()
					if window.setupOnly then return false end
					if window.tabShown ~= nil then return window.tabShown end
					return (window.shown or window.docked ~= nil) and true or false
				end,
			}
		end
		-- A load builds every frame from the saved setup.
		for index, window in pairs(client.windows) do
			window.setupOnly = nil
			ChatFrameFor(index, window)
		end
		-- A test seam: the voice window closed (not shown, not docked), its
		-- frame there, as a client may have it; it stays the client's own.
		if client.voiceClosed then
			env.ChatFrame3 = { GetID = function() return 3 end, AddMessage = function() end, IsShown = function() return false end }
		end
		env.FCF_IsChatWindowIndexActive = ChatActive
		env.GetChatWindowInfo = function(index)
			-- A test seam: the client refuses to describe its chat windows.
			if client.chatInfoBroken then error("GetChatWindowInfo is not available now") end
			-- Test seams: the client's own windows say no dock position
			-- (chatInfoUndocked), or the voice window is closed (voiceClosed).
			local undocked = client.chatInfoUndocked
			if index == 1 then return "General", 14, 1, 1, 1, 1, true, false, not undocked and 1 or nil, false end
			if index == 2 then return "Combat Log", 14, 1, 1, 1, 1, false, false, not undocked and 2 or nil, false end
			if index == 3 then
				if client.voiceClosed or undocked then return "Voice", 14, 1, 1, 1, 1, false, false, nil, false end
				return "Voice", 14, 1, 1, 1, 1, false, false, 3, false
			end
			local window = client.windows[index]
			if not window then return "", 14, 1, 1, 1, 1, false, false, nil, false end
			-- Test seams: the saved setup lags behind the frames and calls the
			-- window neither shown nor docked, or the client keeps one of the
			-- two to itself (chatInfoSecret = "shown" or "docked"), or its name
			-- (chatInfoSecret = "name").
			if client.chatInfoStale then return window.name, 14, 1, 1, 1, 1, false, false, nil, false end
			local name, shown, docked = window.name, window.shown, window.docked
			if client.chatInfoSecret == "shown" then shown = SECRET end
			if client.chatInfoSecret == "docked" then docked = SECRET end
			if client.chatInfoSecret == "name" then name = SECRET end
			return name, 14, 1, 1, 1, 1, shown, false, docked, false
		end
		-- Opening, closing or selecting a chat window from an addon taints the
		-- game's chat edit box: only the player may (client.asPlayer), every
		-- other call is counted in client.addonChatWrites.
		local function ChatWrite(name)
			if client.playerActing then return end
			client.addonChatWrites = (client.addonChatWrites or 0) + 1
			client.addonChatWriteNames = client.addonChatWriteNames or {}
			client.addonChatWriteNames[#client.addonChatWriteNames + 1] = name
			-- The chat edit box is the addon's from now on, until a reload.
			client.chatMarked = true
		end
		-- A reload of the interface: the session ends, and the mark with it.
		-- A test that sees reloadAsked logs the client out and in again.
		env.C_UI = { Reload = function()
			client.reloadAsked = (client.reloadAsked or 0) + 1
			client.chatMarked = false
		end }
		env.NEW_CHAT_WINDOW = "New Window"
		-- The first window not in use, cleared, named, docked and selected;
		-- nothing when all ten are in use.
		env.FCF_OpenNewWindow = function(name, noDefaultChannels)
			for index = 4, env.NUM_CHAT_WINDOWS do
				if not ChatActive(index) then
					-- Only a window really opened writes to the chat's state.
					ChatWrite("FCF_OpenNewWindow")
					local window = client.windows[index] or {}
					local dock = 3
					for _, other in pairs(client.windows) do
						if other.docked then dock = math.max(dock, other.docked) end
					end
					window.name, window.lines, window.shown, window.docked = name, {}, true, dock + 1
					-- What it receives, in the saved setup too; the frame is built now.
					window.groups = noDefaultChannels and {} or { "SAY", "YELL", "GUILD" }
					window.channels, window.setupOnly = {}, nil
					client.windows[index] = window
					ChatFrameFor(index, window)
					client.selected = window.frame
					return window.frame, index
				end
			end
		end
		env.FCF_Close = function(frame)
			ChatWrite("FCF_Close")
			local window = client.windows[frame:GetID()]
			if not window then return end
			window.shown, window.docked = false, nil
			window.groups, window.channels = {}, {}
			frame.messageTypeList, frame.channelList = {}, {}
			if client.selected == frame then client.selected = env.DEFAULT_CHAT_FRAME end
		end
		-- The client's own setters of the saved chat setup, the ones Blizzard's
		-- chat code calls when the player changes a window: they write what
		-- the client keeps of a window (and saves in chat-cache.txt), not its
		-- frame, and run none of the chat code, so nothing is marked. A window
		-- written this way while not in use keeps its frame as it is until the
		-- next load builds it from the setup (setupOnly). Every call is listed
		-- in client.setupWrites; a test seam makes one refuse
		-- (client.chatSetupBroken = its name).
		local function SetupOf(name, index)
			client.setupWrites = client.setupWrites or {}
			client.setupWrites[#client.setupWrites + 1] = name
			if client.chatSetupBroken == name then error(name .. " is not available now") end
			-- Windows 1 to 3 are the client's own: no addon writes them.
			assert(type(index) == "number" and index > 3 and index <= env.NUM_CHAT_WINDOWS, "chat window " .. tostring(index))
			local window = client.windows[index]
			if not window then
				window = { name = "", lines = {} }
				client.windows[index] = window
				ChatFrameFor(index, window)
			end
			if window.setupOnly == nil and not ChatActive(index) then window.setupOnly = true end
			return window
		end
		env.SetChatWindowName = function(index, name) SetupOf("SetChatWindowName", index).name = name end
		env.SetChatWindowShown = function(index, shown) SetupOf("SetChatWindowShown", index).shown = shown and true or false end
		env.SetChatWindowDocked = function(index, docked) SetupOf("SetChatWindowDocked", index).docked = docked end
		env.SetChatWindowColor = function(index, r, g, b) SetupOf("SetChatWindowColor", index).color = { r, g, b } end
		env.SetChatWindowAlpha = function(index, alpha) SetupOf("SetChatWindowAlpha", index).alpha = alpha end
		env.GetChatWindowMessages = function(index)
			local window = client.windows[index]
			return unpack(window and window.groups or {})
		end
		env.RemoveChatWindowMessages = function(index, group)
			local window = SetupOf("RemoveChatWindowMessages", index)
			for position = #(window.groups or {}), 1, -1 do
				if window.groups[position] == group then table.remove(window.groups, position) end
			end
		end
		-- Channel names with their zone flags, in pairs, as the game gives them.
		env.GetChatWindowChannels = function(index)
			local window, out = client.windows[index], {}
			for _, channel in ipairs(window and window.channels or {}) do
				out[#out + 1], out[#out + 2] = channel, 0
			end
			return unpack(out)
		end
		env.RemoveChatWindowChannel = function(index, channel)
			local window = SetupOf("RemoveChatWindowChannel", index)
			for position = #(window.channels or {}), 1, -1 do
				if window.channels[position] == channel then table.remove(window.channels, position) end
			end
		end
		env.DEFAULT_CHATFRAME_COLOR = { r = 0, g = 0, b = 0 }
		env.DEFAULT_CHATFRAME_ALPHA = 0.25
		env.FCFDock_GetSelectedWindow = function() return client.selected end
		env.FCFDock_SelectWindow = function(_, frame)
			ChatWrite("FCFDock_SelectWindow")
			client.selected = frame
		end
		-- Chat filters, as the game's chat frame runs them on system lines.
		env.ChatFrame_AddMessageEventFilter = function(event, fn)
			local list = client.filters[event] or {}
			list[#list + 1] = fn
			client.filters[event] = list
		end
		env.ERR_CHAT_PLAYER_NOT_FOUND_S = NOT_PLAYING
		env.C_Timer = { After = function(delay, fn) later(delay, fn) end }
		env.GetTime = function() return now end
		env.GetServerTime = function() return math.floor(server) end
		env.GetBuildInfo = function() return "1.60.1", "70790", "Nov 4 2026", 16001 end
		env.GetLocale = function() return st.locale end
		env.C_AddOns = { GetAddOnMetadata = function(_, field) if field == "Version" then return client.version or "0.1.0-test" end end }
		-- Console variables: what was set, else "0". The game keeps an enemy
		-- nameplate distance of 60 at most here (a guess for Forever).
		st.cvars = st.cvars or {}
		env.C_CVar = {
			GetCVar = function(name) return st.cvars[name] or "0" end,
			GetCVarBool = function(name) return st.cvars[name] == "1" end,
			SetCVar = function(name, value)
				value = tostring(value)
				if name == "nameplateMaxDistance" and (tonumber(value) or 0) > 60 then return false end
				st.cvars[name] = value
				return true
			end,
		}
		env.GetCVar = env.C_CVar.GetCVar
		env.SetCVar = env.C_CVar.SetCVar
		env.InCombatLockdown = function() return st.combat == true end

		-- The honor sentences of the French Forever client, as read in game.
		env.COMBATLOG_HONORGAIN = "%s meurt (victoire honorable : %s). Vous gagnez %d points d’honneur."
		env.COMBATLOG_HONORGAIN_NO_RANK = "%s meurt (victoire honorable). Vous gagnez %d points d’honneur."
		env.COMBATLOG_HONORGAIN_EXHAUSTION1 = "%s meurt (victoire honorable : %s). Vous gagnez %d points d’honneur (bonus de %s de %s)."
		env.COMBATLOG_HONORGAIN_NO_RANK_EXHAUSTION1 = "%s meurt (victoire honorable). Vous gagnez %d points d’honneur (bonus de %s de %s)."
		env.COMBATLOG_HONORAWARD = "Vous avez reçu %d points d’honneur."
		env.COMBATLOG_DISHONORGAIN = "%s meurt, victoire déshonorante."

		env.Enum = {
			-- How the game rates a unit against the player, as its target frame colours a level.
			RelativeContentDifficulty = { Trivial = 0, Easy = 1, Fair = 2, Difficult = 3, Impossible = 4 },
			AddOnRestrictionType = { Combat = 0, Encounter = 1, ChallengeMode = 2, PvPMatch = 3, Map = 4, Chat = 5 },
			AddOnRestrictionState = { Inactive = 0, Activating = 1, Active = 2 },
			SendAddonMessageResult = RESULT,
		}
		local typeNames = {}
		for name, value in pairs(env.Enum.AddOnRestrictionType) do typeNames[value] = name end
		env.C_RestrictedActions = {
			IsAddOnRestrictionActive = function(kind) return st.restrictions[typeNames[kind]] == true end,
		}
		env.C_Secrets = {
			HasSecretRestrictions = function() return true end,
			ShouldUnitIdentityBeSecret = function(unit) return st.secretIdentity and unit ~= "player" end,
		}
		env.C_DateAndTime = {
			GetSecondsUntilWeeklyReset = function() return 30 * 3600 end,
			GetSecondsUntilDailyReset = function() return 5 * 3600 end,
		}

		-- Where we are
		env.IsInInstance = function()
			if st.bucket == "bg" then return true, "pvp" end
			if st.bucket == "instance" then return true, "party" end
			return false, "none"
		end
		env.GetInstanceInfo = function()
			if st.bucket == "bg" then return st.instanceName or "Vallée d'Alterac", "pvp", 0, "", 40, 0, false, st.instanceID or 30, 40, nil end
			return "Royaumes de l'est", "none", 0, "", 0, 0, false, 0, 0, nil
		end
		env.GetRealZoneText = function() return st.zone end
		env.GetSubZoneText = function() return st.subzone end
		env.C_Map = {
			GetBestMapForUnit = function(unit) if unit == "player" then return st.mapID end end,
			GetPlayerMapPosition = function(_, unit)
				if unit ~= "player" or st.noPosition then return nil end
				local vector = { x = st.x, y = st.y }
				function vector.GetXY(self) return self.x, self.y end
				return vector
			end,
			GetMapInfo = function(mapID) return { mapID = mapID, name = st.zone } end,
			SetUserWaypoint = function(point) st.waypoint = point end,
		}
		env.UiMapPoint = { CreateFromCoordinates = function(mapID, x, y) return { uiMapID = mapID, x = x, y = y } end }
		env.C_SuperTrack = { SetSuperTrackedUserWaypoint = function(on) st.superTracked = on end }
		env.UnitInParty = function() return false end
		env.UnitInRaid = function() return nil end

		-- Group
		env.IsInRaid = function() return st.group ~= nil and st.group.kind == "raid" end
		env.IsInGroup = function() return st.group ~= nil end
		env.GetNumGroupMembers = function()
			if not st.group then return 0 end
			if st.group.kind == "raid" then return #st.group.members end
			return #st.group.others + 1
		end
		env.GetRaidRosterInfo = function(index)
			local member = st.group and st.group.kind == "raid" and st.group.members[index]
			if not member then return nil end
			local facts = players[member.guid]
			return facts.name, 0, member.subgroup, 60, facts.class, facts.class, st.zone, true, false, nil, nil, false
		end

		-- Units and players
		env.UnitGUID = function(unit)
			local guid = unitGuid(unit)
			if guid and st.secretIdentity and unit ~= "player" then return SECRET end
			return guid
		end
		-- Seen in game: UnitName and UnitFullName give the first name and the
		-- surname; GetUnitName(unit, true) gives "First Last".
		env.UnitName = function(unit)
			if unit == "player" then return st.first, st.surname end
			local facts = playerOf(unit)
			if not facts then return nil end
			if st.secretIdentity then return SECRET end
			return facts.name:match("^(%S+) (.+)$")
		end
		env.UnitFullName = function(unit)
			if unit == "player" then return st.first, st.surname end
			return env.UnitName(unit)
		end
		env.GetUnitName = function(unit)
			if unit == "player" then return st.name end
			local facts = playerOf(unit)
			return facts and facts.name
		end
		env.UnitClass = function(unit)
			if unit == "player" then return "Chasseur", st.class, 3 end
		end
		env.UnitRace = function(unit)
			if unit == "player" then return st.race, st.race, 1 end
		end
		local function factsOf(unit)
			if unit:match("^nameplate") then
				local guid = st.nameplates and st.nameplates[unit]
				return guid and players[guid]
			end
			return playerOf(unit)
		end
		-- The player's own too: the level of its facts, 60 unless a test says.
		env.UnitLevel = function(unit)
			local facts = factsOf(unit)
			return facts and facts.level or 0
		end
		-- As on Forever: the level the target frame shows, -1 (the skull) for a
		-- player too far above, whose UnitLevel still says the true level.
		-- facts.effective when the test sets it, else the level itself.
		env.UnitEffectiveLevel = function(unit)
			local facts = factsOf(unit)
			if not facts then return 0 end
			if facts.effective ~= nil then return facts.effective end
			return facts.level or 0
		end
		-- Enemy pets: st.petOwners[petGuid] is the owner's GUID. A pet unit is
		-- of its owner's faction. The client tells the owner through a player
		-- unit shown with the pet (st.ownerSecret: secret) or the pet's
		-- tooltip (st.tooltipSecret: secret; st.noPetTooltip: no such line).
		local function ownerOfPet(unit)
			local guid = unitGuid(unit)
			return guid and st.petOwners and st.petOwners[guid]
		end
		env.UnitFactionGroup = function(unit)
			if unit == "player" then return "Alliance", "Alliance" end
			local facts = factsOf(unit)
			if facts then return facts.faction, facts.faction end
			local owner = ownerOfPet(unit)
			facts = owner and players[owner]
			if facts then return facts.faction, facts.faction end
		end
		env.UnitIsOtherPlayersPet = function(unit) return ownerOfPet(unit) ~= nil end
		env.UnitIsOwnerOrControllerOfUnit = function(owner, pet)
			if st.ownerSecret then return SECRET end
			local guid = ownerOfPet(pet)
			return guid ~= nil and unitGuid(owner) == guid
		end
		env.UNITNAME_TITLE_PET = "Familier de %s"
		env.UNITNAME_TITLE_MINION = "Serviteur de %s"
		env.C_TooltipInfo = { GetUnit = function(unit)
			local guid = unitGuid(unit)
			if not guid then return nil end
			if st.tooltipSecret then return SECRET end
			local lines = { { leftText = guid } }
			local owner = ownerOfPet(unit)
			if owner and not st.noPetTooltip then
				lines[2] = { leftText = env.UNITNAME_TITLE_PET:format(players[owner].name) }
			end
			return { lines = lines }
		end }
		env.UnitExists = function(unit) return unitGuid(unit) ~= nil end
		env.UnitIsPlayer = function(unit)
			local guid = unitGuid(unit)
			return guid ~= nil and guid:find("^Player") ~= nil
		end
		env.UnitIsPVP = function() return true end
		-- The character's own state after a death: st.dead (a corpse, the
		-- spirit not released), st.ghost (released).
		env.UnitIsDead = function(unit)
			if unit == "player" then return st.dead == true end
			-- Another unit: dead when its guid is in st.deadGuids.
			local guid = unitGuid(unit)
			return guid ~= nil and type(st.deadGuids) == "table" and st.deadGuids[guid] == true
		end
		env.UnitIsGhost = function(unit)
			if unit == "player" then return st.ghost == true end
			return false
		end
		-- The rating of a unit the client knows: what the test gave the player
		-- (facts.con, a number of the enum above), nothing otherwise.
		env.C_PlayerInfo = { GetContentDifficultyCreatureForPlayer = function(unit)
			local facts = factsOf(unit)
			return facts and facts.con or nil
		end }
		-- The art of the client: the atlases a test says it has.
		env.C_Texture = { GetAtlasInfo = function(atlas)
			if st.atlases and st.atlases[atlas] then return { width = 16, height = 16 } end
			return nil
		end }
		env.UnitTokenFromGUID = function(guid)
			if rawequal(guid, SECRET) then error("bad argument #1 to 'UnitTokenFromGUID' (secret)") end
			for _, unit in ipairs({ "player", "pet", "target" }) do
				if unitGuid(unit) == guid then return unit end
			end
			for unit, known in pairs(st.nameplates or {}) do
				if known == guid then return unit end
			end
			return nil
		end
		-- The sex as the client numbers it: facts.sex when the test sets it
		-- (1 for one the client does not know), else 2 (male). st.noSexByGuid:
		-- GetPlayerInfoByGUID says 1, only a unit tells.
		env.GetPlayerInfoByGUID = function(guid)
			if rawequal(guid, SECRET) then error("bad argument #1 to 'GetPlayerInfoByGUID' (secret)") end
			local facts = players[guid]
			if not facts then return nil end
			local sex = st.noSexByGuid and 1 or (facts.sex or 2)
			return facts.class:lower(), facts.class, facts.race, facts.race, sex, facts.name, facts.realm
		end
		env.UnitSex = function(unit)
			if unit == "player" then return st.sex or 2 end
			local facts = factsOf(unit)
			return facts and (facts.sex or 2) or nil
		end
		env.GetGuildInfo = function(unit)
			if unit == "player" then
				-- A test seam: at a cold login the guild's name can come a
				-- moment after the character.
				if not st.guild or st.guildNameHidden then return nil end
				return st.guild, RANKS[st.rank + 1], st.rank
			end
			local facts = factsOf(unit)
			return facts and facts.guild
		end
		env.GetRealmName = function() return REALM end
		env.GetNormalizedRealmName = function() return REALM end
		env.BNGetInfo = function() return 1, st.battleTag, 1, "", false, false, false end

		-- Guild
		env.IsInGuild = function() return st.guild ~= nil end
		env.GetNumGuildMembers = function()
			if not st.guild then return 0, 0, 0 end
			return #guildRoster, #guildRoster, 0
		end
		env.GetGuildRosterInfo = function(index)
			local entry = guildRoster[index]
			local facts = entry and players[entry.guid]
			if not facts then return nil end
			local online = false
			for _, other in ipairs(clients) do
				if other.guid == entry.guid and other.online then online = true end
			end
			local note = entry.note
			if note == nil then note = "" end
			return facts.name, RANKS[entry.rank + 1], entry.rank, facts.level, facts.class, st.zone, note, "", online, 0,
				facts.class, 0, 0, false, false, 0, entry.guid
		end
		-- The guild's ranks, the first one first, as the guild panel lists them.
		env.GuildControlGetNumRanks = function() return st.guild and #RANKS or 0 end
		env.GuildControlGetRankName = function(order) return st.guild and RANKS[order] or nil end
		env.C_GuildInfo = {
			-- The event says whether the list is out of date and may be asked for again: false, it has just come.
			GuildRoster = function() later(0.3, function() client.fire("GUILD_ROSTER_UPDATE", false) end) end,
			GuildControlGetRankFlags = function(rankOrder)
				local flags = {}
				for index = 1, 20 do flags[index] = false end
				flags[1], flags[2] = true, true
				if OFFICER_RANKS[rankOrder - 1] then flags[3], flags[4] = true, true end
				if rankOrder == 1 then for index = 1, 20 do flags[index] = true end end
				return flags
			end,
			IsGuildOfficer = function() return OFFICER_RANKS[rankOf(st.guid) or st.rank] == true end,
		}
		-- The event log: asked for, answered a moment later on an event, then
		-- read line by line, the oldest first, each dated by its age as the
		-- client gives it (whole years, months, days and hours). An invite
		-- answers the first rank's name whoever was invited, a join an empty
		-- string, as seen on Forever.
		env.QueryGuildEventLog = function()
			client.logAsks = (client.logAsks or 0) + 1
			later(0.3, function()
				local held = {}
				for index, line in ipairs(st.guild and guildLogs[st.guild] or {}) do held[index] = line end
				client.heldGuildLog, client.heldGuildLogAt = held, math.floor(server)
				client.fire("GUILD_EVENT_LOG_UPDATE")
			end)
		end
		env.GetNumGuildEvents = function() return client.heldGuildLog and #client.heldGuildLog or 0 end
		env.GetGuildEventInfo = function(index)
			local line = client.heldGuildLog and client.heldGuildLog[index]
			if not line then return nil end
			if st.secretGuildLog then return SECRET, SECRET, SECRET, SECRET, 0, 0, 0, 0 end
			local hours = math.floor(math.max(0, math.floor(server) - line.at) / 3600)
			local days = math.floor(hours / 24)
			hours = hours - days * 24
			local years = math.floor(days / 365)
			days = days - years * 365
			local months = math.floor(days / 30)
			days = days - months * 30
			local rank = line.rank or ""
			if line.kind == "invite" then rank = RANKS[1] elseif line.kind == "join" then rank = "" end
			-- A name this client has not resolved yet comes empty (st.unresolved:
			-- name -> true), the right one once it has.
			local unresolved = st.unresolved or {}
			local player1 = line.player1 and unresolved[line.player1] and "" or line.player1
			local player2 = line.player2 and unresolved[line.player2] and "" or line.player2
			return line.kind, player1, player2, rank, years, months, days, hours
		end

		-- PvP counters and the scoreboard
		env.GetPVPSessionStats = function()
			if st.secretStats then return SECRET, SECRET end
			return st.session, st.session * 100
		end
		env.GetPVPLifetimeStats = function()
			if st.secretStats then return SECRET, SECRET end
			return st.lifetime, 0
		end
		env.GetPVPYesterdayStats = function() return 0, 0 end
		env.GetNumBattlefieldScores = function() return st.score and #st.score or 0 end
		env.C_PvP = {
			IsBattleground = function() return st.bucket == "bg" end,
			GetActiveMatchState = function() return st.bucket == "bg" and 2 or 0 end,
		}
		env.C_PvP.GetScoreInfo = function(index)
			local row = st.score and st.score[index]
			if not row then return nil end
			local hidden = st.secretScore
			return {
				name = row.name, guid = hidden and SECRET or row.guid,
				killingBlows = hidden and SECRET or row.kb, honorableKills = hidden and SECRET or row.hk,
				deaths = hidden and SECRET or row.deaths, honorGained = hidden and SECRET or row.honor,
				faction = row.faction, raceName = row.race, classToken = row.class, className = row.class,
				damageDone = hidden and SECRET or 0, healingDone = hidden and SECRET or 0, stats = {},
			}
		end
		env.C_PvP.GetScoreInfoByPlayerGuid = function(guid)
			for index, row in ipairs(st.score or {}) do
				if row.guid == guid then return env.C_PvP.GetScoreInfo(index) end
			end
		end
		env.RequestBattlefieldScoreData = function()
			later(0.2, function() client.fire("UPDATE_BATTLEFIELD_SCORE") end)
		end
		env.GetBattlefieldWinner = function() return st.winner end

		-- Death recap
		env.C_DeathRecap = {
			HasRecapEvents = function() return st.recap ~= nil and now >= st.recapReadyAt end,
			GetRecapEvents = function() return st.recap end,
		}

		-- Inspect
		env.CanInspect = function(unit) return unit == "target" and st.target ~= nil and not st.outOfRange end
		env.NotifyInspect = function()
			local guid = st.target
			later(0.3, function() client.fire("INSPECT_READY", guid) end)
			later(0.6, function() client.fire("INSPECT_HONOR_UPDATE") end)
		end
		env.GetInspectHonorData = function()
			local facts = st.target and players[st.target]
			return 2, 0, 0, 0, facts and facts.lifetime or 0, 0, 7, 1200, 3000
		end
		env.ClearInspectPlayer = function() client.cleared = (client.cleared or 0) + 1 end

		-- Hidden messages
		env.C_ChatInfo = {
			RegisterAddonMessagePrefix = function(prefix)
				client.prefixes[prefix] = true
				return 0
			end,
			InChatMessagingLockdown = function() return st.chatLocked end,
			GetNumReservedChatWindows = function() return 3 end,
			SendAddonMessage = function(prefix, text, channel, target)
				if rawequal(text, SECRET) then error("secret argument") end
				if channel == "WHISPER" and not target then return RESULT.TargetRequired end
				assert(type(text) == "string", "message must be a string")
				if #text > 255 or text:find("%z") then return RESULT.InvalidMessage end
				if st.chatLocked then return RESULT.AddOnMessageLockdown end
				if st.throttle > 0 then
					st.throttle = st.throttle - 1
					return RESULT.AddonMessageThrottle
				end
				if channel == "GUILD" and not st.guild then return RESULT.NotInGuild end
				if (channel == "PARTY" or channel == "RAID") and not st.group then return RESULT.NotInGroup end
				-- A whisper the send call does not call a success, while the
				-- server still answers that nobody by that name is playing.
				if channel == "WHISPER" and st.whisperError then
					deliver(client, prefix, text, channel, target)
					return RESULT.GeneralError
				end
				if channel == "INSTANCE_CHAT" and st.bucket ~= "bg" then return RESULT.NotInGroup end
				deliver(client, prefix, text, channel, target)
				return RESULT.Success
			end,
			-- A chat whisper, of the player or of any addon: nobody by that
			-- name playing, and the server says so in the sender's chat.
			SendChatMessage = function(text, chatType, _, target)
				assert(type(text) == "string", "message must be a string")
				if chatType ~= "WHISPER" then return end
				for _, other in ipairs(clients) do
					if other.online and other.state.name == target then return end
				end
				later(0.05, function() client.system(NOT_PLAYING:format(target)) end)
			end,
		}

		-- Every file of the addon, in TOC order, with one shared namespace.
		local ns = {}
		for _, path in ipairs(addon.files) do
			local chunk = assert(loadstring(ReadFile(path), "@" .. path))
			setfenv(chunk, env)
			chunk(addon.name, ns)
		end
		client.ns = ns
	end

	function client.fire(event, ...)
		for _, frame in ipairs(client.frames) do
			if frame.events[event] and frame.scripts.OnEvent then
				frame.scripts.OnEvent(frame, event, ...)
			end
		end
	end

	-- A system line reaches the chat unless a filter of the addon hides it.
	-- Shown lines are kept apart from what the addon prints itself.
	client.systemLines = {}
	function client.system(text)
		for _, fn in ipairs(client.filters.CHAT_MSG_SYSTEM or {}) do
			if fn(nil, "CHAT_MSG_SYSTEM", text) then return false end
		end
		client.systemLines[#client.systemLines + 1] = text
		client.fire("CHAT_MSG_SYSTEM", text)
		return true
	end

	function client.sawSystem(fragment)
		for _, text in ipairs(client.systemLines) do
			if text:find(fragment, 1, true) then return true end
		end
		return false
	end

	function client.login()
		client.filters = {}
		-- A new session holds no answer of the server's event log yet.
		client.heldGuildLog = nil
		boot()
		client.online = true
		-- A test seam: runs once the files are loaded, before any event.
		if client.onBoot then client.onBoot(client.ns, client.env) end
		client.env[addon.savedName] = Mock.Roundtrip(client.saved)
		-- The probe's own SavedVariables, when the test installs some.
		if client.probe ~= nil then client.env.KBSProbeDB = Mock.Roundtrip(client.probe) end
		client.fire("ADDON_LOADED", addon.name)
		client.fire("PLAYER_LOGIN")
		client.fire("PLAYER_ENTERING_WORLD", true, false)
		client.fire("UPDATE_CHAT_WINDOWS")
	end

	function client.logout()
		client.fire("PLAYER_LOGOUT")
		client.saved = Mock.Roundtrip(client.env[addon.savedName])
		client.online = false
	end

	-- A crash: nothing is written, the next login starts from the last save.
	function client.crash()
		client.online = false
	end

	function client.slash(text)
		client.env.SlashCmdList[addon.slash](text)
	end

	-- What the player does by hand, such as opening or closing a chat window:
	-- not counted among the addon's chat window writes.
	function client.asPlayer(fn, ...)
		client.playerActing = true
		local ok, result, extra = pcall(fn, ...)
		client.playerActing = false
		if not ok then error(result, 2) end
		return result, extra
	end

	function client.db() return client.env[addon.savedName] end
	function client.log(name) return client.db().log[name] end
	function client.counter(key) return client.db().counters[key] or 0 end

	function client.said(fragment)
		for _, text in ipairs(client.chat) do
			if text:find(fragment, 1, true) then return true end
		end
		return false
	end

	clients[#clients + 1] = client
	return client
end

-- FNV-1a with the bit library, to check the addon's plain-arithmetic one.
local bit = require("bit")
function Mock.Fnv(text)
	local hash = bit.tobit(2166136261)
	for index = 1, #text do
		hash = bit.bxor(hash, text:byte(index))
		hash = bit.tobit(bit.tobit(hash * 403) + bit.lshift(hash, 24))
	end
	return bit.tohex(hash)
end

--------------------------------------------------------------------------------
-- Checks
--------------------------------------------------------------------------------

local failures, checks = 0, 0

function Mock.check(label, condition, extra)
	checks = checks + 1
	if condition then
		print("  ok    " .. label)
	else
		failures = failures + 1
		print("  FAIL  " .. label .. (extra ~= nil and ("   [" .. tostring(extra) .. "]") or ""))
	end
end

function Mock.section(title)
	print("")
	print("## " .. title)
end

function Mock.finish()
	print("")
	print(("%d checks, %d failed"):format(checks, failures))
	os.exit(failures == 0 and 0 or 1)
end

return Mock
