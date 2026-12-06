local _, ns = ...

--------------------------------------------------------------------------------
-- The guild's event log, kept and shared by the officers
--
-- Who invited whom, who joined, left, was promoted, demoted or removed: the
-- game writes it in the guild's event log only, and the server keeps its
-- last hundred lines, four or five days of a busy guild. An officer's client
-- reads it while the officer plays and keeps every line; the officers'
-- clients then hand each other what they lack, so a line read by one
-- officer reaches the others, the guild master's among them, even when they
-- are never online together: a third officer carries it.
--
-- Officers only, both ways: only an officer's client reads the log, asks
-- for lines and answers; a client takes lines only from a member the roster
-- says is an officer now. Officers are the ranks allowed to speak in
-- officer chat (see Identity). Nothing is shown: the merged log is in the
-- SavedVariables, KilledBySavagesDB.guildLog["<guild>"].lines, oldest
-- first, each line one string (see "What is kept": its type, player, by,
-- other, rank, dates, gap and rough-date marks, and the journals' numbers).
--
-- The client dates a line by its age in whole hours: `at` is the time of a
-- read minus that age, so the event took place in the hour before `at`, and
-- `seen` is when it was first read. Two clients read one line at different
-- times and their dates differ by up to an hour: the earliest of each is
-- kept. `gap` marks a line before which events may be missing, where no
-- officer's reads join up.
--
-- A name the client has not resolved yet comes empty, and the right name at
-- a later read. At a line's own place (a read set against the last one, a
-- journal running on) an empty name matches any, and the line takes the
-- name a read gives it; anywhere else names must match, so two members who
-- join unnamed in the same hour stay two lines. The first line of a read
-- that starts our journal (its very first, or one after a hole) has no line
-- before it to say where it goes: while it comes unnamed, the log is read
-- again a few seconds later, three times at most, before the read goes in
-- as it is.
--
-- What travels: each account that reads the log keeps a journal of the
-- lines it read, numbered 1, 2, 3 in reading order; a line read by several
-- accounts carries each one's number (`ids`), so it is kept once. Officers
-- compare, account by account, the numbers they hold and fetch the missing
-- ones from whoever has them. A journal never changes once written, so
-- every copy ends up the same whatever the order things arrive in. Where a
-- journal skips (more happened between two of its reads than the server
-- keeps), its next line is a new start (`starts`). Up to 1.0.10 an empty
-- name made a whole read look new: it went in again as a new start, every
-- line twice. Each login puts such reads back together (Tidy): the numbers
-- of the older copies are dropped (`merged`), a journal runs on across them,
-- and its head stays, so nothing is asked again.
--
--   J  what an officer holds   J^acc^part^parts^acc=low.head,...   GUILD
--   E  lines wanted            E^acc^from                          WHISPER
--   F  lines                   F^acc^seq^m|e^line^line...          WHISPER
--
-- acc is an account's random id (KilledBySavagesDB.accountId), never a name.
-- A line is code;player;by;other;rank;at;seen;flags, its text escaped, with
-- flags g (a new start in that journal) and a (a rough date). F ends with e
-- on the last message of an answer.
--------------------------------------------------------------------------------

local Util = ns.Util
local Identity = ns.Identity
local Now, SECRET = Util.Now, Util.SECRET

local GuildLog = {}
ns.GuildLog = GuildLog

local HOUR, DAY = 3600, 86400
GuildLog.MAX_EVENTS = 20000       -- per guild: past it copies go, then the oldest (see "Lines past the cap")
GuildLog.TRIM_STEP = 2000         -- the work of a frame when the log is past the cap (about a line looked at each)
GuildLog.TRIM_ROOM = 0.01         -- the oldest go down to this share under the cap
local TRIM_FRAME = 0.01           -- seconds between two steps of that work: the next frame
local READ_LINES = 100            -- the server's log: two numbers of a journal closer than this may be one read
local READ_GAP = 120              -- seconds between two questions to the server
local READ_MAX = 200              -- lines read at most (the server keeps 100)
local LOGIN_READ = 20             -- the first question, after login
local UNNAMED_WAIT = 5            -- before a read that starts our journal unnamed is read again
local LOGIN_SAY = 60              -- what we hold is said after this, plus up to 30 s by account
local SAY_TRIES = 6
local ANSWER_MIN, ANSWER_MAX = 2, 20
local LIST_BYTES = 200
local MAX_PARTS = 8
local PARTIAL_LIFE = 90
local HOLDER_LIFE = 1800          -- what a holder said is believed this long
local BATCH = 30                  -- lines in one answer
local OUT_CAP = 30                -- messages of answers waiting to go out
local OUT_LIFE = 300              -- an answer not out by then is dropped
local WANT_TIMEOUT = 60           -- an answer that stops coming
local FRUITLESS_GAP = 600         -- before asking a holder again what it could not give
local SERVE_GAP = 20
local MAX_SEQ = 10000000
local MAX_FUTURE = 300
local OLDEST = 3 * 365 * DAY
local TEXT_MAX = 48               -- bytes of a name or a rank
local APPROXIMATE_SLACK = 10 * DAY
local ACC = "^%x%x%x%x%x%x%x%x$"

-- The client's word for a line, and one letter for it on the wire.
local CODES = { invite = "i", join = "j", promote = "p", demote = "d", remove = "r", quit = "q" }
local WORDS = {}
for word, code in pairs(CODES) do WORDS[code] = word end

-- In these the first name is who acted and the second whom it happened to;
-- a join and a quit have one name, the member's (Blizzard's own log window
-- reads them so, CommunitiesGuildLogFrame_Update).
local ACTED_ON = { invite = true, promote = true, demote = true, remove = true }
-- The rank is the one a promotion or a demotion led to, the one a member
-- held when quitting. An invite answers the first rank's name whoever was
-- invited, a join an empty string: neither is kept.
local NO_RANK = { invite = true, join = true }
local NAMES = { "player", "by", "other" }

-- False: names must match even at a line's own place, as up to 1.0.10 (the
-- tests play an officer who has not updated with it).
GuildLog.LOOSE = true
-- How many times a read that starts our journal is read again while its
-- first line comes unnamed, before it goes in as it is (0: at once, as up
-- to 1.0.10).
GuildLog.UNNAMED_TRIES = 3

local indexes = setmetatable({}, { __mode = "k" }) -- store -> { byId = acc -> seq -> event, range = acc -> { low, head } }
local edits = setmetatable({}, { __mode = "k" })   -- store -> how many times reads, answers or the tidying changed it
local askedAt, askWaiting
local lists = {}                  -- sender canon -> the parts of its list heard so far
local holders = {}                -- acc -> { [canon] = { name, head, at } }
local wants = {}                  -- acc -> the answer awaited for that journal
local fruitless = {}              -- "canon:acc:from" -> when that holder gave nothing from there
local served = {}                 -- "canon:acc:from" -> when it was answered
local heard = { at = 0, heads = {} } -- the heads said lately, for an answer not to repeat them
local answerDue = false
local out, outAt = 0, 0           -- answer messages queued and not gone yet
local sayTries = 0
local unnamedTries, unnamedDue = 0, false -- reads put off for a name, and whether the next one is set

local function Jitter(low, high)
	return low + math.random() * (high - low)
end

local function Guild()
	return Identity.InGuild() and Identity.me.guild or nil
end

-- Only an officer's client reads the log; sharing also needs the roster,
-- which says who else is an officer.
local function MayRead()
	return ns.db ~= nil and Guild() ~= nil and Identity.IsOfficer()
end

local function MayShare()
	return MayRead() and Identity.RosterKnown()
end

-- Whether the roster says a sender is an officer now.
local function Officer(sender)
	local member = Identity.Member(sender)
	return member ~= nil and Identity.IsOfficerRank(member.rankIndex)
end

local function Account()
	return ns.db and ns.db.accountId
end

-- The log changed by anything but its trim (see "Lines past the cap").
local function Edited(store)
	edits[store] = (edits[store] or 0) + 1
end

--------------------------------------------------------------------------------
-- What is kept
--
-- Each line is one string, oldest first in `lines`: the line as it goes on
-- the wire (Encode, below) and the journals' numbers,
--   code;player;by;other;rank;at;seen;flags;ids
-- with flags a (a rough date) and x (a gap before the line), and ids
-- acc=seq,... Up to 1.0.10 the lines were tables, in `events`: a version
-- that knows only those finds that list empty and fills it again, the lines
-- kept here untouched, and what it wrote is taken in at the next login with
-- this one (Migrate). The new starts, the numbers dropped as copies
-- (`merged`) and the heads are kept as they were.
--
-- An operation (a read, lines received, an answer, the tidying) decodes the
-- lines it looks at, once each, and writes back those it changed before it
-- ends (Flush): between operations the log is strings, and until then a
-- line's old string names it, in the log and in the index.
--------------------------------------------------------------------------------

local function Escape(text)
	return (tostring(text or ""):gsub("~", "~t"):gsub("%^", "~c"):gsub(";", "~s"))
end

local UNESCAPE = { t = "~", c = "^", s = ";" }
local function Unescape(text)
	return (text:gsub("~([tcs])", UNESCAPE))
end

-- A date or a number as text, read back the same.
local function Number(value)
	if value % 1 == 0 and value > -2147483648 and value < 2147483648 then return ("%d"):format(value) end
	return ("%.17g"):format(value)
end

local SEMICOLON, COMMA, ZERO, NINE = 59, 44, 48, 57
-- Eight fields before the numbers, the dates plain numbers, the flags a and x.
local SHAPE = "^[^;]*;[^;]*;[^;]*;[^;]*;[^;]*;%-?%d+%.?%d*;%-?%d+%.?%d*;[ax]*;"
local FIELDS = "^([^;]*);([^;]*);([^;]*);([^;]*);([^;]*);([^;]*);([^;]*);([^;]*);"
local DATE = "^[^;]*;[^;]*;[^;]*;[^;]*;[^;]*;()[^;]*();[^;]*;([ax]*);"
local GAP = "^[^;]*;[^;]*;[^;]*;[^;]*;[^;]*;[^;]*;[^;]*;[ax]*x"

-- A kept line's type, read in place: one letter, or = and the client's word.
local function KindOf(text)
	if text:byte(2) == SEMICOLON then return WORDS[text:sub(1, 1)] end
	return text:match("^=(%a+);")
end

-- The numbers of a kept line, from where they start: fn(a, b, c, acc, seq)
-- for each when fn is given. Whether they read: acc=seq,... an account
-- without ; , or = and a number of digits. Nothing is made but the accounts'
-- names, which the log holds already.
local function EachId(text, position, fn, a, b, c)
	local length = #text
	while position <= length do
		local _, equals = text:find("^[^;,=]+=", position)
		if not equals then return false end
		local _, last = text:find("^%d+", equals + 1)
		if not last then return false end
		local after = text:byte(last + 1)
		if after and (after ~= COMMA or last + 1 == length) then return false end
		if fn then
			local seq = 0
			for cursor = equals + 1, last do seq = seq * 10 + text:byte(cursor) - ZERO end
			fn(a, b, c, text:sub(position, equals - 1), seq)
		end
		position = last + 2
	end
	return true
end

-- Where a kept line's numbers start, or nil for a string that is no line.
local function IdsAt(text)
	if type(text) ~= "string" then return nil end
	local _, last = text:find(SHAPE)
	if not last or not KindOf(text) or not EachId(text, last + 1) then return nil end
	return last + 1
end

-- A number written by Number, read in place.
local function ReadNumber(text, first, last)
	local value = 0
	for position = first, last do
		local byte = text:byte(position)
		if byte < ZERO or byte > NINE then return tonumber(text:sub(first, last)) end
		value = value * 10 + byte - ZERO
	end
	return value
end

-- A kept line's date and whether it is a rough one, read in place; nil for
-- a string that is no line.
local function Peek(text)
	if type(text) ~= "string" then return nil end
	local first, after, flags = text:match(DATE)
	if not first or after == first then return nil end
	return ReadNumber(text, first, after - 1), flags:find("a", 1, true) ~= nil
end

local function Into(ids, _, _, acc, seq)
	ids[acc] = seq
end

-- A kept line as a table, the fields 1.0.10 kept; nil for a string that is
-- no line.
local function DecodeLine(text)
	local from = IdsAt(text)
	if not from then return nil end
	local _, player, by, other, rank, at, seen, flags = text:match(FIELDS)
	local event = { type = KindOf(text), at = tonumber(at), seen = tonumber(seen), ids = {} }
	if player ~= "" then event.player = Unescape(player) end
	if by ~= "" then event.by = Unescape(by) end
	if other ~= "" then event.other = Unescape(other) end
	if rank ~= "" then event.localizedRank = Unescape(rank) end
	if flags:find("a", 1, true) then event.approximate = true end
	if flags:find("x", 1, true) then event.gap = true end
	EachId(text, from, Into, event.ids)
	return event
end
GuildLog.DecodeLine = DecodeLine   -- for the tests and the tools

local function EncodeLine(event)
	local accs = {}
	for acc in pairs(event.ids) do accs[#accs + 1] = acc end
	table.sort(accs)
	for position, acc in ipairs(accs) do accs[position] = acc .. "=" .. Number(event.ids[acc]) end
	return table.concat({
		CODES[event.type] or ("=" .. event.type), Escape(event.player), Escape(event.by), Escape(event.other),
		Escape(event.localizedRank), Number(event.at), Number(event.seen),
		(event.approximate and "a" or "") .. (event.gap and "x" or ""), table.concat(accs, ","),
	}, ";")
end
GuildLog.EncodeLine = EncodeLine

-- The log as tables, oldest first, each line decoded anew (tests, tools).
function GuildLog.Decoded(store)
	local events = {}
	for position, text in ipairs(type(store) == "table" and type(store.lines) == "table" and store.lines or {}) do
		events[position] = DecodeLine(text)
	end
	return events
end

-- The operation under way: the lines it decoded (event: line -> table, line:
-- table -> line), those it changed (dirty), those whose numbers changed or
-- that it added (touched), those whose line before changed (after: kept
-- lines, by their string), and whether the oldest lines went (trimmed).
local op
local function Op()
	if not op then op = { event = {}, line = {}, dirty = {}, touched = {}, after = {}, trimmed = false } end
	return op
end

-- A line of the log as a table, decoded once for the whole operation.
local function Ev(text)
	local current = Op()
	local event = current.event[text]
	if not event then
		event = assert(DecodeLine(text), "guild log: a kept line that does not read")
		current.event[text], current.line[event] = event, text
	end
	return event
end

-- A line changed: written back when the operation ends. Touched: its
-- numbers changed, so its gap and the next line's are looked at again.
local function Mark(event, touched)
	local current = Op()
	current.dirty[event] = true
	if touched then current.touched[event] = true end
end

-- A new line: its first string names it until the operation ends.
local function NewLine(event)
	local current = Op()
	local text = EncodeLine(event)
	current.event[text], current.line[event] = event, text
	current.dirty[event], current.touched[event] = true, true
	return text
end

local function LineOf(event)
	return op and op.line[event]
end

-- A line's type: a table's, or a kept line's read in place.
local function TypeOf(item)
	if type(item) == "table" then return item.type end
	if item:byte(2) == SEMICOLON then return WORDS[item:sub(1, 1)] end
	return Ev(item).type
end

-- Logs whose gap marks are all to be looked at again: lines taken in or
-- dropped since.
local fullGaps = setmetatable({}, { __mode = "k" })

local Migrate

-- The guild's log, made only once there is a line to keep.
local function Store(create)
	local guild = Guild()
	if not guild or not ns.db then return nil end
	local all = ns.db.guildLog
	if type(all) ~= "table" then
		if not create then return nil end
		all = {}
		ns.db.guildLog = all
	end
	local store = all[guild]
	if type(store) ~= "table" then
		if not create then return nil end
		store = {}
		all[guild] = store
	end
	if type(store.lines) ~= "table" then store.lines = {} end
	if type(store.starts) ~= "table" then store.starts = {} end
	if type(store.heads) ~= "table" then store.heads = {} end
	if store.events ~= nil then Migrate(store) end
	return store
end

-- The numbers of a journal dropped as copies of lines kept (Tidy), as runs:
-- first, last, first, last, sorted. The run that holds a number, or nothing.
local function Within(runs, seq)
	if type(runs) ~= "table" then return nil end
	local low, high = 1, math.floor(#runs / 2)
	while low <= high do
		local middle = math.floor((low + high) / 2)
		local first, last = runs[2 * middle - 1], runs[2 * middle]
		if seq < first then
			high = middle - 1
		elseif seq > last then
			low = middle + 1
		else
			return first, last
		end
	end
	return nil
end

-- Whether a journal goes on from one number to a later one: the next
-- number, or past numbers all dropped as copies.
local function RunsOn(runs, from, to)
	if to == from + 1 then return true end
	local first, last = Within(runs, from + 1)
	return first ~= nil and last >= to - 1
end

local copies -- set by Hold: a number this very line holds already

local function Hold(byId, range, text, acc, seq)
	local journal = byId[acc]
	if not journal then
		journal = {}
		byId[acc] = journal
	end
	if journal[seq] == text then copies = true end
	journal[seq] = text
	local held = range[acc]
	if not held then
		range[acc] = { low = seq, head = seq }
	else
		if seq < held.low then held.low = seq end
		if seq > held.head then held.head = seq end
	end
end

-- Which line holds which number of which journal, rebuilt from the saved
-- lines once a session and after a tidying, kept up to date in between. A
-- string that is no line goes, and a second copy of a line.
local function Rebuild(store)
	local lines, byId, range = store.lines, {}, {}
	local current, kept, bare = op, nil, nil
	for position, text in ipairs(lines) do
		local event = current and current.event[text]
		local from = not event and IdsAt(text)
		local keep = false
		if event or from then
			copies = false
			if event then
				for acc, seq in pairs(event.ids) do Hold(byId, range, text, acc, seq) end
			else
				EachId(text, from, Hold, byId, range, text)
			end
			keep = not copies
			-- A line no journal holds: its copies are told by its string.
			if keep and (event and next(event.ids) == nil or not event and from > #text) then
				bare = bare or {}
				keep = not bare[text]
				bare[text] = true
			end
		end
		if keep then
			if kept then kept[#kept + 1] = text end
		elseif not kept then
			kept = {}
			for earlier = 1, position - 1 do kept[earlier] = lines[earlier] end
		end
	end
	if kept then
		ns.Count("glog.dropped", #lines - #kept)
		store.lines = kept
		fullGaps[store] = true
		Edited(store)
	end
	for acc, head in pairs(store.heads) do
		if type(acc) ~= "string" or type(head) ~= "number" then store.heads[acc] = nil end
	end
	if type(store.merged) ~= "table" then store.merged = nil end
	for acc, runs in pairs(store.merged or {}) do
		local fine = type(acc) == "string" and type(runs) == "table" and #runs % 2 == 0
		for position = 1, fine and #runs or 0 do
			if type(runs[position]) ~= "number" then fine = false end
		end
		if not fine then store.merged[acc] = nil end
	end
	for acc, held in pairs(range) do
		if (store.heads[acc] or 0) < held.head then store.heads[acc] = held.head end
	end
	local index = { byId = byId, range = range }
	indexes[store] = index
	return index
end

local function Index(store)
	return indexes[store] or Rebuild(store)
end

-- The highest number of a journal ever held, trimmed lines included: what
-- is asked for starts after it.
local function HeadOf(store, acc)
	local held = Index(store).range[acc]
	return math.max(store.heads[acc] or 0, held and held.head or 0)
end

local function Text(value)
	return type(value) == "string" and value ~= "" and value or nil
end

local function Finite(value)
	return type(value) == "number" and value == value and value > -1e15 and value < 1e15
end

-- A line kept as a table, as this version keeps one, or nil: no type the
-- log takes, or only numbers a line holds already.
local function Legacy(event, held)
	if type(event) ~= "table" or not Finite(event.at) or not Finite(event.seen) or type(event.type) ~= "string" then return nil end
	local kind = event.type
	if not (CODES[kind] or kind:match("^%a+$")) then return nil end
	local ids, had = {}, false
	if type(event.ids) == "table" then
		for acc, seq in pairs(event.ids) do
			if type(acc) == "string" and acc ~= "" and not acc:find("[;,=]") and type(seq) == "number" and seq >= 1
				and seq % 1 == 0 and seq < 2147483648 then
				had = true
				if not (held[acc] and held[acc][seq]) then ids[acc] = seq end
			end
		end
	end
	if had and next(ids) == nil then return nil end
	return {
		type = kind, player = Text(event.player), by = Text(event.by), other = Text(event.other),
		localizedRank = Text(event.localizedRank), at = event.at, seen = event.seen,
		approximate = event.approximate and true or nil, gap = event.gap and true or nil, ids = ids,
	}
end

local function Held(held, _, _, acc, seq)
	local journal = held[acc]
	if not journal then
		journal = {}
		held[acc] = journal
	end
	journal[seq] = true
end

-- Lines kept as tables (`events`: up to 1.0.10, or by it after this version
-- ran), taken in as strings: alone, in their order; beside lines kept
-- already, by date, the kept ones first within a second, and a number a
-- line holds already is not taken twice. The copies a read made go at the
-- tidying, as any. How many came in.
function Migrate(store)
	local legacy = store.events
	store.events = nil
	indexes[store] = nil
	if type(store.lines) ~= "table" then store.lines = {} end
	if type(legacy) ~= "table" then return 0 end
	local lines, held = store.lines, {}
	for _, text in ipairs(lines) do
		local from = IdsAt(text)
		if from then EachId(text, from, Held, held) end
	end
	local taken, dropped = {}, 0
	for _, event in ipairs(legacy) do
		local line = Legacy(event, held)
		if line then taken[#taken + 1] = line else dropped = dropped + 1 end
	end
	if #lines == 0 then
		for position, line in ipairs(taken) do lines[position] = EncodeLine(line) end
	elseif #taken > 0 then
		local merged, mine = {}, 1
		for _, line in ipairs(taken) do
			while mine <= #lines and (Peek(lines[mine]) or -math.huge) <= line.at do
				merged[#merged + 1] = lines[mine]
				mine = mine + 1
			end
			merged[#merged + 1] = EncodeLine(line)
		end
		for rest = mine, #lines do merged[#merged + 1] = lines[rest] end
		store.lines = merged
	end
	if #taken > 0 then
		fullGaps[store] = true
		Edited(store)
		ns.Count("glog.migrated", #taken)
	end
	if dropped > 0 then ns.Count("glog.migrateDropped", dropped) end
	return #taken
end

-- A line is marked when no journal goes from the line before to it: no
-- officer's reads join up there, and events may be missing.
local function GapAt(lines, position, starts, merged)
	if position <= 1 then return nil end
	local ids, before = Ev(lines[position]).ids, Ev(lines[position - 1]).ids
	for acc, seq in pairs(ids) do
		local was = before[acc]
		if was and was < seq and RunsOn(merged[acc], was, seq) and not (starts[acc] and starts[acc][seq]) then return nil end
	end
	return true
end

local function Remark(lines, position, starts, merged)
	local event = Ev(lines[position])
	local gap = GapAt(lines, position, starts, merged)
	if event.gap ~= gap then
		event.gap = gap
		Mark(event)
	end
end

-- The gap marks of every line (full), or of the lines the operation added
-- or renumbered and of the lines right after them, of the lines whose line
-- before changed (after), and of the first when the oldest went: a line's
-- mark depends on it and the line before only.
local function MarkGaps(store, full)
	local lines, starts, merged = store.lines, store.starts, store.merged or {}
	local current = Op()
	if full then
		for position = 1, #lines do Remark(lines, position, starts, merged) end
	else
		-- 2: the line and the next one; 1: the line alone.
		local wanted, left, positions = {}, 0, {}
		for event in pairs(current.touched) do
			local text = current.line[event]
			if text and wanted[text] ~= 2 then
				if not wanted[text] then left = left + 1 end
				wanted[text] = 2
			end
		end
		for text in pairs(current.after) do
			if not wanted[text] then
				wanted[text] = 1
				left = left + 1
			end
		end
		if current.trimmed then positions[1] = true end
		for position = #lines, 1, -1 do
			if left == 0 then break end
			local want = wanted[lines[position]]
			if want then
				positions[position] = true
				if want == 2 then positions[position + 1] = true end
				left = left - 1
			end
		end
		for position in pairs(positions) do
			if position <= #lines then Remark(lines, position, starts, merged) end
		end
	end
	current.touched, current.after, current.trimmed = {}, {}, false
end

-- The operation's changed lines, written into the log and its index; the
-- lines it decoded let go. What was renamed: old string -> new, or nil.
local function Flush(store)
	local current = op
	op = nil
	if not current or type(store) ~= "table" or type(store.lines) ~= "table" or next(current.dirty) == nil then return nil end
	local index = indexes[store]
	local renamed
	for event in pairs(current.dirty) do
		local old = current.line[event]
		local new = EncodeLine(event)
		if new ~= old then
			renamed = renamed or {}
			renamed[old] = new
			for acc, seq in pairs(event.ids) do
				local journal = index and index.byId[acc]
				if journal and journal[seq] == old then journal[seq] = new end
			end
		end
	end
	if not renamed then return nil end
	local lines = store.lines
	for position = 1, #lines do
		local new = renamed[lines[position]]
		if new then lines[position] = new end
	end
	return renamed
end

-- An operation's end: the gap marks, the count, the lines written back.
-- What was renamed, as Flush says.
local function Finish(store, full)
	MarkGaps(store, full or fullGaps[store])
	fullGaps[store] = nil
	store.count = #store.lines
	store.asOf = Now()
	local renamed = Flush(store)
	ns.Fire("GuildLogChanged")
	return renamed
end

local StartTrim

-- The end of an operation that read, received or tidied lines: past the
-- cap, the trim starts (see "Lines past the cap").
local function Changed(store, full)
	Edited(store)
	Finish(store, full)
	if #store.lines > GuildLog.MAX_EVENTS then StartTrim(store) end
end

--------------------------------------------------------------------------------
-- One line, read twice
--------------------------------------------------------------------------------

-- Whether a line was under a day old when either copy was read: its date is
-- then to the hour.
local function Young(a, b)
	return not (a.approximate or b.approximate) and math.max(a.seen - a.at, b.seen - b.at) < DAY
end

-- How far apart two dates of one line may be: an hour of rounding on each
-- read, and a day of margin past a day of age in case a client stops
-- counting hours at some age (seen: an old line read twice, 25 hours apart).
-- Past a month the date is a rough one.
local function Slack(a, b)
	if a.approximate or b.approximate then return APPROXIMATE_SLACK end
	return Young(a, b) and 2 * HOUR or 26 * HOUR
end

local function SameEvent(a, b)
	if a.type ~= b.type or a.player ~= b.player or a.by ~= b.by or a.other ~= b.other
		or a.localizedRank ~= b.localizedRank then
		return false
	end
	return math.abs(a.at - b.at) <= Slack(a, b)
end

-- Whether two lines are one, met at the line's own place: as SameEvent,
-- except that a name empty on one side matches any (the client had not
-- resolved it), and then a young line's two dates are less than an hour
-- apart, as two reads of one line always are. Also tells whether a name was
-- empty on one side only (loose), and whether one was there on both (named).
local function Fits(a, b)
	if a.type ~= b.type or a.localizedRank ~= b.localizedRank then return false end
	local loose, named = false, false
	for _, key in ipairs(NAMES) do
		local mine, theirs = a[key], b[key]
		if mine ~= theirs then
			if mine ~= nil and theirs ~= nil or not GuildLog.LOOSE then return false end
			loose = true
		elseif mine ~= nil then
			named = true
		end
	end
	local slack = loose and Young(a, b) and HOUR or Slack(a, b)
	if math.abs(a.at - b.at) > slack then return false end
	return true, loose, named
end

-- The names a line lacked, from the same line read again. How many.
local function Complete(event, line)
	local added = 0
	for _, key in ipairs(NAMES) do
		if event[key] == nil and line[key] ~= nil then
			event[key] = line[key]
			added = added + 1
		end
	end
	return added
end

-- Fits for lines as tables or kept: a kept line is decoded only when the
-- types agree.
local function Fit(a, b)
	if TypeOf(a) ~= TypeOf(b) then return false end
	return Fits(type(a) == "string" and Ev(a) or a, type(b) == "string" and Ev(b) or b)
end

-- How many lines at the start of a read are the last ones of a journal: a
-- read is the end of the guild's history, so the lines known to both are
-- the longest run that ends one and starts the other. A run that needs an
-- empty name to match must also hold a line whose names all match and say
-- something: a line next to an unnamed one is no proof, after a hole.
local function Overlap(stored, read)
	for length = math.min(#stored, #read), 1, -1 do
		local offset, same, loose, sure = #stored - length, true, false, false
		for index = 1, length do
			local fits, looseHere, named = Fit(stored[offset + index], read[index])
			if not fits then
				same = false
				break
			end
			if looseHere then
				loose = true
			elseif named then
				sure = true
			end
		end
		if same and (sure or not loose) then return length end
	end
	return 0
end

local function Position(lines, text)
	for index = #lines, 1, -1 do
		if lines[index] == text then return index end
	end
	return nil
end

-- The nearest earlier line of a journal held, below a number.
local function Earlier(journal, seq, low)
	for number = seq - 1, low, -1 do
		if journal[number] then return journal[number] end
	end
	return nil
end

-- One line of an account's journal into the guild's log: the same line
-- read by another account, else a new line. A line never goes before an
-- earlier line of its own journal: right after the one before it when the
-- journal runs on, else the closest in time after the last one held. So
-- two real lines alike in the same hour stay two, and a member who joins
-- again an hour later is not taken for the first join. A line never takes
-- two numbers of one journal either, whatever state the log is in.
local function Place(store, index, acc, seq, line, start)
	local journal = index.byId[acc]
	if not journal then
		journal = {}
		index.byId[acc] = journal
	end
	if journal[seq] then return nil end
	local lines = store.lines
	local held = index.range[acc]
	local anchor = not start and journal[seq - 1] or nil
	local floor = anchor or (held and held.low < seq and Earlier(journal, seq, held.low)) or nil
	local from = floor and Position(lines, floor) or nil
	local reach = line.approximate and math.huge or (Slack(line, line) + 2 * HOUR)
	local match
	if anchor and from then
		-- The journal runs on: what follows the line before is the line itself.
		-- An empty name matches only right there, at the first line after the
		-- one before that this journal does not hold yet.
		local first = true
		for position = from + 1, #lines do
			local event = Ev(lines[position])
			if event.ids[acc] == nil then
				if SameEvent(event, line) or first and Fits(event, line) then
					match = event
					break
				end
				first = false
			end
			if not event.approximate and event.at > line.at + reach then break end
		end
	else
		-- A line is decoded only when its date is close enough to be the same.
		local closest
		for position = #lines, (from or 0) + 1, -1 do
			local text = lines[position]
			local at, approximate = Peek(text)
			if approximate or line.approximate or math.abs(at - line.at) <= 26 * HOUR then
				local event = Ev(text)
				if event.ids[acc] == nil and SameEvent(event, line) then
					local apart = math.abs(event.at - line.at)
					if not match or apart < closest then match, closest = event, apart end
				end
			end
			if not approximate and at < line.at - reach then break end
		end
	end
	local text
	if match then
		Complete(match, line)
		-- Each read bounds the date: the earliest one is the closest.
		if match.approximate and not line.approximate then
			match.at, match.approximate = line.at, nil
		elseif (line.approximate == true) == (match.approximate == true) and line.at < match.at then
			match.at = line.at
		end
		if line.seen < match.seen then match.seen = line.seen end
		match.ids[acc] = seq
		Mark(match, true)
		text = LineOf(match)
	else
		match = {
			type = line.type, player = line.player, by = line.by, other = line.other,
			localizedRank = line.localizedRank, at = line.at, seen = line.seen,
			approximate = line.approximate or nil, ids = { [acc] = seq },
		}
		text = NewLine(match)
		local position
		if anchor and from then
			position = from + 1
		else
			position = #lines + 1
			while position > (from or 0) + 1 and Peek(lines[position - 1]) > line.at do position = position - 1 end
		end
		table.insert(lines, position, text)
	end
	journal[seq] = text
	if not held then
		index.range[acc] = { low = seq, head = seq }
	else
		if seq < held.low then held.low = seq end
		if seq > held.head then held.head = seq end
	end
	if seq > (store.heads[acc] or 0) then store.heads[acc] = seq end
	if start then
		local seqs = store.starts[acc]
		if type(seqs) ~= "table" then
			seqs = {}
			store.starts[acc] = seqs
		end
		seqs[seq] = true
	end
	return match
end

--------------------------------------------------------------------------------
-- Reads that went in twice, put back together
--------------------------------------------------------------------------------

local TIDY_ROUNDS = 10

-- Up to `count` lines of a journal from a number on, going down (step -1)
-- or up (1) but below `stop`, oldest first, as kept; a number not held
-- ends them. A read's alignment never needs more: a read is the newest end
-- of the server's log, so it never reaches before the read that came
-- before it.
local function Run(journal, from, step, count, stop)
	local lines, seq = {}, from
	while #lines < count and seq >= 1 and not (stop and seq >= stop) do
		local line = journal[seq]
		if not line then break end
		lines[#lines + 1] = line
		seq = seq + step
	end
	if step < 0 then
		for low = 1, math.floor(#lines / 2) do
			lines[low], lines[#lines - low + 1] = lines[#lines - low + 1], lines[low]
		end
	end
	return lines
end

-- A journal's numbers dropped as copies, added to its runs.
local function AddRuns(runs, seqs)
	local all = {}
	for position = 1, runs and #runs or 0, 2 do all[#all + 1] = { runs[position], runs[position + 1] } end
	for _, seq in ipairs(seqs) do all[#all + 1] = { seq, seq } end
	table.sort(all, function(a, b) return a[1] < b[1] end)
	local joined = {}
	for _, run in ipairs(all) do
		local count = #joined
		if count > 0 and run[1] <= joined[count] + 1 then
			if run[2] > joined[count] then joined[count] = run[2] end
		else
			joined[count + 1], joined[count + 2] = run[1], run[2]
		end
	end
	return joined
end

-- Copies of one line, put in groups: a copy joins the first group it agrees
-- with, one type and rank, one name for each part, dates close enough, and
-- never two numbers from one read of a journal (two lines of one read are
-- two events). Copies that agree with no group start one: two stay two.
local function Joins(group, event, ReadOf)
	if event.type ~= group.type or event.localizedRank ~= group.rank then return false end
	for _, key in ipairs(NAMES) do
		local name = event[key]
		if name ~= nil and group.names[key] ~= nil and group.names[key] ~= name then return false end
	end
	for acc, seq in pairs(event.ids) do
		if group.reads[acc .. ":" .. ReadOf(acc, seq)] then return false end
	end
	local early = event.at < group.early.at and event or group.early
	local late = event.at > group.late.at and event or group.late
	return late.at - early.at <= Slack(early, late)
end

local function Group(groups, event, ReadOf)
	local group
	for _, candidate in ipairs(groups) do
		if Joins(candidate, event, ReadOf) then
			group = candidate
			break
		end
	end
	if not group then
		group = { type = event.type, rank = event.localizedRank, names = {}, reads = {}, early = event, late = event, members = {} }
		groups[#groups + 1] = group
	end
	for _, key in ipairs(NAMES) do
		if event[key] ~= nil then group.names[key] = event[key] end
	end
	for acc, seq in pairs(event.ids) do group.reads[acc .. ":" .. ReadOf(acc, seq)] = true end
	if event.at < group.early.at then group.early = event end
	if event.at > group.late.at then group.late = event end
	group.members[#group.members + 1] = event
end

-- One copy into the one kept: every name, the earliest dates, and each
-- journal's latest number, so a journal's newest read stays whole. The
-- other number goes to `dropped`.
local function Absorb(keep, other, dropped)
	Complete(keep, other)
	if keep.approximate and not other.approximate then
		keep.at, keep.approximate = other.at, nil
	elseif (keep.approximate == true) == (other.approximate == true) and other.at < keep.at then
		keep.at = other.at
	end
	if other.seen < keep.seen then keep.seen = other.seen end
	for acc, seq in pairs(other.ids) do
		local mine = keep.ids[acc]
		if mine then
			keep.ids[acc] = math.max(mine, seq)
			dropped[acc] = dropped[acc] or {}
			dropped[acc][#dropped[acc] + 1] = math.min(mine, seq)
		else
			keep.ids[acc] = seq
		end
	end
	Mark(keep, true)
end

-- One pass over a guild's log: each new start of each journal is set
-- against the lines that journal held before it, as a read is; where they
-- line up, the journal ran on there (the start goes) and the copies of each
-- line become one. How many lines went, and whether anything changed.
local function TidyOnce(store)
	local index = Rebuild(store)
	local lines = store.lines
	local accs, reads, links = {}, {}, {}
	for acc in pairs(index.byId) do accs[#accs + 1] = acc end
	table.sort(accs)
	for _, acc in ipairs(accs) do
		local journal, list = index.byId[acc], {}
		for seq in pairs(type(store.starts[acc]) == "table" and store.starts[acc] or {}) do
			if type(seq) == "number" then list[#list + 1] = seq end
		end
		table.sort(list)
		reads[acc] = list
		for position, start in ipairs(list) do
			if journal[start] then
				local before = Run(journal, start - 1, -1, READ_MAX)
				local after = Run(journal, start, 1, READ_MAX, list[position + 1])
				local length = Overlap(before, after)
				if length > 0 then
					local link = { acc = acc, start = start }
					for offset = 1, length do
						link[#link + 1] = before[#before - length + offset]
						link[#link + 1] = after[offset]
					end
					links[#links + 1] = link
				end
			end
		end
	end
	if #links == 0 then return 0, false end
	Edited(store)

	-- Which read of its journal a number came in: the new starts at or before it.
	local function ReadOf(acc, seq)
		local list = reads[acc] or {}
		local low, high = 1, #list
		while low <= high do
			local middle = math.floor((low + high) / 2)
			if list[middle] <= seq then low = middle + 1 else high = middle - 1 end
		end
		return high
	end

	-- The copies of one line, through every read that lines them up.
	local parent = {}
	local function Root(text)
		local root = text
		while parent[root] do root = parent[root] end
		while text ~= root do
			local up = parent[text]
			parent[text] = root
			text = up
		end
		return root
	end
	for _, link in ipairs(links) do
		for offset = 1, #link, 2 do
			local a, b = Root(link[offset]), Root(link[offset + 1])
			if a ~= b then parent[b] = a end
		end
	end
	local classes, held = {}, {}
	for _, link in ipairs(links) do
		for offset = 1, #link do
			local text = link[offset]
			if not held[text] then
				held[text] = true
				local root = Root(text)
				classes[root] = classes[root] or {}
				local members = classes[root]
				members[#members + 1] = text
			end
		end
	end

	-- Each line stays at its earliest place; copies that do not agree stay apart.
	local position = {}
	for number, text in ipairs(lines) do
		if held[text] then position[text] = number end
	end
	local gone, dropped, went, apart = {}, {}, 0, 0
	for _, members in pairs(classes) do
		table.sort(members, function(a, b) return position[a] < position[b] end)
		local groups = {}
		for _, text in ipairs(members) do Group(groups, Ev(text), ReadOf) end
		apart = apart + #groups - 1
		for _, group in ipairs(groups) do
			local keep = group.members[1]
			for number = 2, #group.members do
				local other = group.members[number]
				Absorb(keep, other, dropped)
				gone[LineOf(other)] = true
				went = went + 1
			end
		end
	end
	for _, link in ipairs(links) do
		local seqs = store.starts[link.acc]
		if seqs then
			seqs[link.start] = nil
			if next(seqs) == nil then store.starts[link.acc] = nil end
		end
	end
	if went > 0 then
		local kept = {}
		for _, text in ipairs(lines) do
			if not gone[text] then kept[#kept + 1] = text end
		end
		store.lines = kept
		store.merged = store.merged or {}
		for acc, seqs in pairs(dropped) do store.merged[acc] = AddRuns(store.merged[acc], seqs) end
		ns.Count("glog.tidied", went)
	end
	indexes[store] = nil
	if apart > 0 then ns.Count("glog.tidyApart", apart) end
	return went, true
end

-- Every guild's log kept on this account, lines kept as tables taken in,
-- each put back together until nothing more goes: at login, before anything
-- is read or shared. How many lines went.
function GuildLog.Tidy()
	local all = ns.db and ns.db.guildLog
	if type(all) ~= "table" then return 0 end
	local total = 0
	for _, store in pairs(all) do
		if type(store) == "table" and (type(store.lines) == "table" or store.events ~= nil) then
			if type(store.lines) ~= "table" then store.lines = {} end
			if type(store.starts) ~= "table" then store.starts = {} end
			if type(store.heads) ~= "table" then store.heads = {} end
			if store.events ~= nil then Migrate(store) end
			local went, touched = 0, false
			for _ = 1, TIDY_ROUNDS do
				local merged, changed = TidyOnce(store)
				if not changed then break end
				went, touched = went + merged, true
			end
			if touched or fullGaps[store] then Changed(store, true) end
			Flush(store)
			-- A log saved past the cap (a session that ended before its trim did).
			if #store.lines > GuildLog.MAX_EVENTS then StartTrim(store) end
			total = total + went
		end
	end
	return total
end

--------------------------------------------------------------------------------
-- Lines past the cap
--
-- Past MAX_EVENTS lines the copies go first: a line whose event another one
-- holds already. One event: one type and rank, the same names or only some
-- of them (those of one line then: a name that two lines could give is no
-- proof), dates within the margin of one line read twice (Slack). In doubt
-- both stay, wherever a journal holds them both: less than a read apart
-- (READ_LINES: maybe two lines of one read), no new start between them (a
-- journal that runs on never holds one line twice), or the lines next to
-- them in that journal, inside their reads, not alike as a read made again
-- has them (two real lines alike, on either side of a hole). Where no
-- journal holds them both, they stay two unless two journals line them up
-- that way: two officers who read the same stretch of the log. A history
-- that repeats itself, three lines in a row alike within the margin, looks
-- like a read made again: the one case taken wrongly. Of one event's
-- lines the one with the most names stays, with the earliest dates and each
-- journal's latest number; the other numbers are dropped as copies
-- (`merged`), as the tidying does. Only once no copy is left do the oldest
-- go, a little under the cap (TRIM_ROOM), so that the next line in does not
-- start it all again. How reads go in is untouched.
--
-- The work is spread over frames, TRIM_STEP a frame: the log as it was when
-- it went past the cap is looked at, then its copies go, a few at a time,
-- each only if neither it nor the line kept changed meanwhile. The oldest go
-- only if no read, answer or tidying changed the log meanwhile: else it is
-- looked at again.
--------------------------------------------------------------------------------

local trims = setmetatable({}, { __mode = "k" }) -- store -> the trim under way

-- A kept line's type, names and rank as written, its dates and its marks.
local LIGHT = "^([^;]*;[^;]*;[^;]*;[^;]*;[^;]*;)([^;]*);([^;]*);([ax]*);"
local KEY_PARTS = "^([^;]*);([^;]*);([^;]*);([^;]*);([^;]*);$"
local FIRST_ID = "^[^;]*;[^;]*;[^;]*;[^;]*;[^;]*;[^;]*;[^;]*;[ax]*;([^;,=]+)=(%d+)"

-- Slack, for dates and rough-date marks read in place.
local function Margin(atA, seenA, roughA, atB, seenB, roughB)
	if roughA or roughB then return APPROXIMATE_SLACK end
	return math.max(seenA - atA, seenB - atB) < DAY and 2 * HOUR or 26 * HOUR
end

-- Whether two kept lines may be one line read twice: one type and rank, no
-- name that differs, dates within the margin.
local function Alike(x, y)
	local codeX, playerX, byX, otherX, rankX, atX, seenX, flagsX = x:match(FIELDS)
	local codeY, playerY, byY, otherY, rankY, atY, seenY, flagsY = y:match(FIELDS)
	if not codeX or not codeY or codeX ~= codeY or rankX ~= rankY then return false end
	if playerX ~= "" and playerY ~= "" and playerX ~= playerY or byX ~= "" and byY ~= "" and byX ~= byY
		or otherX ~= "" and otherY ~= "" and otherX ~= otherY then
		return false
	end
	atX, seenX, atY, seenY = tonumber(atX), tonumber(seenX), tonumber(atY), tonumber(seenY)
	return math.abs(atX - atY) <= Margin(atX, seenX, flagsX:find("a", 1, true) ~= nil, atY, seenY,
		flagsY:find("a", 1, true) ~= nil)
end

local NONE = {}

-- Whether the line at number a of one journal and the line at number b of
-- another (or the same) journal stand among the same lines, as one stretch
-- of the server's log read twice: the lines next to them, inside their
-- reads, alike, and at least one such pair held.
local function LinedUp(job, accA, a, accB, b)
	local byId = Index(job.store).byId
	local journalA, journalB = byId[accA], byId[accB]
	if not journalA or not journalB then return false end
	local marksA, marksB = job.isStart[accA] or NONE, job.isStart[accB] or NONE
	local held = false
	-- The lines before them, unless one of them starts its read.
	if not marksA[a] and not marksB[b] then
		local x, y = journalA[a - 1], journalB[b - 1]
		if x and y then
			if not Alike(x, y) then return false end
			held = true
		end
	end
	-- The lines after them, unless the next one starts a read.
	if not marksA[a + 1] and not marksB[b + 1] then
		local x, y = journalA[a + 1], journalB[b + 1]
		if x and y then
			if not Alike(x, y) then return false end
			held = true
		end
	end
	return held
end

-- Whether a journal that holds two lines, at numbers a and b, says they may
-- be two events: closer than a read, no new start between them, or not
-- lined up.
local function Doubt(job, acc, a, b)
	if a > b then a, b = b, a end
	if b - a < READ_LINES then return true end
	local list = job.starts[acc]
	if not list then return true end
	local low, high = 1, #list
	while low <= high do
		local middle = math.floor((low + high) / 2)
		if list[middle] <= a then low = middle + 1 else high = middle - 1 end
	end
	if not list[low] or list[low] > b then return true end
	return not LinedUp(job, acc, a, acc, b)
end

-- Of lines that no journal holds both (numbers by journal: nums, and a
-- line's ids as acc, seq pairs), whether two officers' journals have one
-- of each lined up: the only proof they are one event. Returns it and the
-- pairs looked at.
local function Across(job, nums, ids)
	local looked = 0
	for index = 1, #ids, 2 do
		for acc, list in pairs(nums) do
			for _, seq in ipairs(list) do
				looked = looked + 1
				if LinedUp(job, ids[index], ids[index + 1], acc, seq) then return true, looked end
			end
		end
	end
	return false, looked
end

-- Whether a line holding number seq of a journal may be another event than
-- lines holding numbers of it (nums): the nearest on either side tell.
local function Clash(job, nums, acc, seq)
	local list = nums[acc]
	if not list then return false end
	local below, above
	for _, other in ipairs(list) do
		if other < seq then
			if not below or other > below then below = other end
		elseif not above or other < above then
			above = other
		end
	end
	return below ~= nil and Doubt(job, acc, below, seq) or above ~= nil and Doubt(job, acc, seq, above)
end

-- Whether a group may be another event than the group it would be part of:
-- a journal that holds lines of both says so, or none holds both and no two
-- journals line them up. Returns it and the work done.
local function GroupClash(job, into, group)
	local shared, used = false, 0
	for acc, list in pairs(group.nums) do
		if into.nums[acc] then
			shared = true
			for _, seq in ipairs(list) do
				used = used + 1
				if Clash(job, into.nums, acc, seq) then return true, used end
			end
		end
	end
	if shared then return false, used end
	local ids = {}
	for acc, list in pairs(group.nums) do
		for _, seq in ipairs(list) do ids[#ids + 1], ids[#ids + 2] = acc, seq end
	end
	local lined, looked = Across(job, into.nums, ids)
	return not lined, used + looked
end

-- Whether two lines of the log as it was, by place, are dated within the margin.
local function Close(job, early, late)
	local at, seen, rough = job.at, job.seen, job.rough
	if at[early] > at[late] then early, late = late, early end
	return at[late] - at[early] <= Margin(at[early], seen[early], rough[early], at[late], seen[late], rough[late])
end

-- Of two lines with the same names, whether the first is the one to keep: a
-- date to the hour before a rough one, then the earliest, then the first.
local function Better(job, i, j)
	if job.rough[i] ~= job.rough[j] then return not job.rough[i] end
	if job.at[i] ~= job.at[j] then return job.at[i] < job.at[j] end
	return i < j
end

local function Join(job, group, position, ids)
	local at = job.at
	group.members[#group.members + 1] = position
	if at[position] < at[group.early] then group.early = position end
	if at[position] > at[group.late] then group.late = position end
	if Better(job, position, group.keep) then group.keep = position end
	for index = 1, #ids, 2 do
		local list = group.nums[ids[index]]
		if not list then
			list = {}
			group.nums[ids[index]] = list
		end
		list[#list + 1] = ids[index + 1]
	end
end

-- A group's lines become another's, whose line kept stays.
local function Take(job, into, group)
	local at = job.at
	group.absorbed = true
	for _, position in ipairs(group.members) do
		into.members[#into.members + 1] = position
		if at[position] < at[into.early] then into.early = position end
		if at[position] > at[into.late] then into.late = position end
	end
	for acc, list in pairs(group.nums) do
		local mine = into.nums[acc]
		if not mine then
			mine = {}
			into.nums[acc] = mine
		end
		for _, seq in ipairs(list) do mine[#mine + 1] = seq end
	end
end

local function Collect(ids, _, _, acc, seq)
	ids[#ids + 1] = acc
	ids[#ids + 1] = seq
end

-- A line of the log as it was, as it is now: renamed by the trim itself.
local function Resolve(job, text)
	local alias = job.alias
	while alias[text] do text = alias[text] end
	return text
end

-- Whether a line is in the log as it was read: its first number names it.
local function Current(index, text)
	local acc, seq = text:match(FIRST_ID)
	local journal = acc and index.byId[acc]
	return journal ~= nil and journal[tonumber(seq)] == text
end

-- Each line's type, names and rank, dates and rough-date mark, by place;
-- how many lines share each type, names and rank.
local function Keys(job, budget)
	local lines, key, at, seen, rough, count, keys = job.lines, job.key, job.at, job.seen, job.rough, job.count, job.keys
	local first = job.next
	local last = math.min(#lines, first + budget - 1)
	for position = first, last do
		local kind, made, read, flags = lines[position]:match(LIGHT)
		made, read = tonumber(made), tonumber(read)
		if kind and made and read then
			key[position], at[position], seen[position], rough[position] = kind, made, read, flags:find("a", 1, true) ~= nil
			if not count[kind] then keys[#keys + 1] = kind end
			count[kind] = (count[kind] or 0) + 1
		else
			key[position], at[position], seen[position], rough[position] = false, 0, 0, false
		end
	end
	job.next = last + 1
	if job.next > #lines then job.phase, job.next = "names", 1 end
	return math.max(1, last - first + 1)
end

-- For each type, names and rank met: how many names, and the ones with
-- more names it could be part of (the same with names emptied). The lines
-- looked at further: those that share theirs, or that one could be part of
-- another.
local function Names(job, budget)
	local keys, count, used = job.keys, job.count, 0
	while used < budget and job.next <= #keys do
		local kind = keys[job.next]
		job.next = job.next + 1
		local fields, present = { kind:match(KEY_PARTS) }, {}
		for slot = 2, 4 do
			if fields[slot] ~= nil and fields[slot] ~= "" then present[#present + 1] = slot end
		end
		job.names[kind] = #present
		if count[kind] > 1 then job.wanted[kind] = true end
		for mask = 1, 2 ^ #present - 1 do
			local parts, bits = { fields[1], fields[2], fields[3], fields[4], fields[5] }, mask
			for _, slot in ipairs(present) do
				if bits % 2 == 1 then parts[slot] = "" end
				bits = math.floor(bits / 2)
			end
			local fewer = table.concat(parts, ";") .. ";"
			if count[fewer] then
				local list = job.supers[fewer]
				if not list then
					list = {}
					job.supers[fewer] = list
				end
				list[#list + 1] = kind
				job.wanted[fewer], job.wanted[kind] = true, true
			end
		end
		used = used + 2 ^ #present
	end
	if job.next > #keys then job.phase, job.next = "groups", 1 end
	return math.max(1, used)
end

-- Groups whose names another could fill, the most named first.
local function Candidates(job)
	local list = {}
	for serial, group in ipairs(job.order) do
		if job.supers[group.key] then
			group.serial = serial
			list[#list + 1] = group
		end
	end
	table.sort(list, function(a, b)
		local fewer, more = job.names[a.key], job.names[b.key]
		if fewer ~= more then return fewer > more end
		return a.serial < b.serial
	end)
	return list
end

-- Lines of one type, names and rank, in groups of one event each: a line
-- joins the first group whose dates it fits and that no journal says is
-- another event.
local function Groups(job, budget)
	local lines, key, at, ids, used = job.lines, job.key, job.at, job.ids, 0
	while used < budget and job.next <= #lines do
		local position = job.next
		job.next = position + 1
		used = used + 1
		local kind = key[position]
		if kind and job.wanted[kind] then
			local text = lines[position]
			for index = #ids, 1, -1 do ids[index] = nil end
			local _, last = text:find(SHAPE)
			if last then EachId(text, last + 1, Collect, ids) end
			local groups = job.groupsOf[kind]
			if not groups then
				groups = {}
				job.groupsOf[kind] = groups
			end
			local into
			for _, group in ipairs(groups) do
				local early = at[position] < at[group.early] and position or group.early
				local late = at[position] > at[group.late] and position or group.late
				if Close(job, early, late) then
					local clash, shared = false, false
					for index = 1, #ids, 2 do
						used = used + 1
						if group.nums[ids[index]] then shared = true end
						if Clash(job, group.nums, ids[index], ids[index + 1]) then
							clash = true
							break
						end
					end
					-- No journal holds both: only two journals lined up tell they are one.
					if not clash and not shared then
						local lined, looked = Across(job, group.nums, ids)
						clash, used = not lined, used + looked
					end
					if not clash then
						into = group
						break
					end
				end
			end
			if not into then
				into = { key = kind, members = {}, keep = position, early = position, late = position, nums = {} }
				groups[#groups + 1] = into
				job.order[#job.order + 1] = into
			end
			Join(job, into, position, ids)
		end
	end
	if job.next > #lines then job.phase, job.next, job.candidates = "subsets", 1, Candidates(job) end
	return math.max(1, used)
end

-- A group whose names another could fill is part of it when every group it
-- could be part of has the same names, and no journal says it is another
-- event. The most named first: a group of fewer names then finds the one
-- that took a group between.
local function Subsets(job, budget)
	local list, at, used = job.candidates, job.at, 0
	while used < budget and job.next <= #list do
		local group = list[job.next]
		job.next = job.next + 1
		used = used + 1
		if not group.absorbed then
			local fitting, names, distinct = {}, {}, 0
			for _, fuller in ipairs(job.supers[group.key]) do
				for _, other in ipairs(job.groupsOf[fuller] or {}) do
					used = used + 1
					if not other.absorbed then
						local early = at[other.early] < at[group.early] and other.early or group.early
						local late = at[other.late] > at[group.late] and other.late or group.late
						if Close(job, early, late) then
							fitting[#fitting + 1] = other
							if not names[fuller] then
								names[fuller] = true
								distinct = distinct + 1
							end
						end
					end
				end
			end
			if distinct == 1 then
				for _, other in ipairs(fitting) do
					local clash, work = GroupClash(job, other, group)
					used = used + work
					if not clash then
						Take(job, other, group)
						break
					end
				end
			end
		end
	end
	if job.next > #list then job.phase, job.next = "apply", 1 end
	return math.max(1, used)
end

-- The copies out of the log, their numbers dropped as copies, and the
-- operation's end: the gap marks they touch looked at again (the lines
-- after them, and the first line each journal holds after a number dropped).
local function Drop(job, gone, dropped, went)
	local store = job.store
	local index, current = Index(store), Op()
	store.merged = store.merged or {}
	for acc, seqs in pairs(dropped) do
		local journal, held = index.byId[acc], index.range[acc]
		if journal and held then
			table.sort(seqs)
			local reached = 0
			for _, seq in ipairs(seqs) do
				if seq >= reached then
					reached = seq + 1
					while reached <= held.head and not journal[reached] do reached = reached + 1 end
					if journal[reached] then current.after[journal[reached]] = true end
				end
			end
			local low = held.low
			while low < held.head and not journal[low] do low = low + 1 end
			held.low = low
		end
		store.merged[acc] = AddRuns(store.merged[acc], seqs)
		local marks = store.starts[acc]
		if type(marks) == "table" and next(marks) == nil then store.starts[acc] = nil end
	end
	local kept, cut = {}, false
	for _, text in ipairs(store.lines) do
		if gone[text] then
			cut = true
		else
			kept[#kept + 1] = text
			if cut then current.after[text] = true end
			cut = false
		end
	end
	store.lines = kept
	ns.Count("glog.trimCopies", went)
	for old, new in pairs(Finish(store) or {}) do
		job.alias[old], job.alias[new] = new, nil
	end
end

-- One event's lines into the one kept, a few groups a frame, each frame a
-- whole operation. A line changed since it was looked at stays as it is.
local function Apply(job, budget)
	local store, lines, order = job.store, job.lines, job.order
	local index = Index(store)
	local gone, dropped, went, skipped, used = {}, {}, 0, 0, 0
	while used < budget and job.next <= #order do
		local group = order[job.next]
		job.next = job.next + 1
		if not group.absorbed and #group.members > 1 then
			used = used + 4 * #group.members
			local keepText = Resolve(job, lines[group.keep])
			if Current(index, keepText) then
				local keep, texts, lost = Ev(keepText), { [keepText] = true }, {}
				for _, position in ipairs(group.members) do
					if position ~= group.keep then
						local text = Resolve(job, lines[position])
						if Current(index, text) then
							-- Its names are all the kept line's already: only its dates and numbers count.
							local copy = { at = job.at[position], seen = job.seen[position], approximate = job.rough[position] or nil, ids = {} }
							local _, last = text:find(SHAPE)
							EachId(text, last + 1, Into, copy.ids)
							Absorb(keep, copy, lost)
							texts[text], gone[text] = true, true
							went = went + 1
						else
							skipped = skipped + 1
						end
					end
				end
				-- Each number kept names the line kept; a number dropped, nothing.
				for acc, seqs in pairs(lost) do
					local journal, marks, all = index.byId[acc], store.starts[acc], dropped[acc] or {}
					dropped[acc] = all
					for _, seq in ipairs(seqs) do
						if journal and texts[journal[seq]] then journal[seq] = nil end
						if type(marks) == "table" then marks[seq] = nil end
						all[#all + 1] = seq
					end
				end
				for acc, seq in pairs(keep.ids) do index.byId[acc][seq] = keepText end
			else
				skipped = skipped + #group.members
			end
		end
	end
	if went > 0 then Drop(job, gone, dropped, went) else Flush(store) end
	if skipped > 0 then ns.Count("glog.trimSkipped", skipped) end
	if job.next > #order then job.phase = "oldest" end
	return budget
end

-- The oldest lines go, down to a little under the cap, and what pointed at
-- them: only once no copy is left.
local function TrimOldest(store)
	local lines = store.lines
	local excess = #lines - math.floor(GuildLog.MAX_EVENTS * (1 - GuildLog.TRIM_ROOM))
	if excess <= 0 then return 0 end
	local index = Index(store)
	local emptied = {}
	for position = 1, excess do
		local text = lines[position]
		for acc, seq in pairs(Ev(text).ids) do
			local journal = index.byId[acc]
			if journal and journal[seq] == text then
				journal[seq] = nil
				emptied[acc] = true
			end
		end
	end
	local kept = {}
	for position = excess + 1, #lines do kept[#kept + 1] = lines[position] end
	store.lines = kept
	store.trimmed = (store.trimmed or 0) + excess
	-- What the journals that lost numbers hold now.
	for acc in pairs(emptied) do
		local low, head
		for seq in pairs(index.byId[acc]) do
			if not low or seq < low then low = seq end
			if not head or seq > head then head = seq end
		end
		if low then
			index.range[acc].low, index.range[acc].head = low, head
		else
			index.byId[acc], index.range[acc] = nil, nil
		end
	end
	Op().trimmed = true
	for acc, seqs in pairs(store.starts) do
		local held = index.range[acc]
		if type(seqs) ~= "table" or not held then
			store.starts[acc] = nil
		else
			for seq in pairs(seqs) do
				if type(seq) ~= "number" or seq < held.low then seqs[seq] = nil end
			end
		end
	end
	for acc, runs in pairs(store.merged or {}) do
		local held, left = index.range[acc], {}
		for position = 1, held and #runs or 0, 2 do
			if runs[position + 1] >= held.low then left[#left + 1], left[#left + 2] = runs[position], runs[position + 1] end
		end
		store.merged[acc] = #left > 0 and left or nil
	end
	ns.Count("glog.trimmed", excess)
	Finish(store)
	return excess
end

-- The oldest go when no copy is left: when nothing but the trim changed the
-- log since it was looked at.
local function Oldest(job)
	local store = job.store
	if #store.lines > GuildLog.MAX_EVENTS and (edits[store] or 0) == job.edits then TrimOldest(store) end
	job.phase = "done"
	return GuildLog.TRIM_STEP
end

local STEPS = { keys = Keys, names = Names, groups = Groups, subsets = Subsets, apply = Apply, oldest = Oldest }

local function Step(store)
	local job = trims[store]
	if not job then return end
	local budget = GuildLog.TRIM_STEP
	while budget > 0 and job.phase ~= "done" do
		budget = budget - STEPS[job.phase](job, budget)
	end
	if job.phase ~= "done" then
		Util.After(TRIM_FRAME, "glog-trim", Step, store)
		return
	end
	trims[store] = nil
	-- Changed meanwhile, and still past the cap: looked at again.
	if #store.lines > GuildLog.MAX_EVENTS then
		ns.Count("glog.trimAgain")
		StartTrim(store)
	end
end

function StartTrim(store)
	if trims[store] or #store.lines <= GuildLog.MAX_EVENTS then return end
	local lines, starts, isStart = {}, {}, {}
	for position, text in ipairs(store.lines) do lines[position] = text end
	for acc, marks in pairs(store.starts) do
		if type(marks) == "table" then
			local list, set = {}, {}
			for seq in pairs(marks) do
				if type(seq) == "number" then list[#list + 1], set[seq] = seq, true end
			end
			table.sort(list)
			starts[acc], isStart[acc] = list, set
		end
	end
	trims[store] = {
		store = store, lines = lines, edits = edits[store] or 0, phase = "keys", next = 1, starts = starts, isStart = isStart,
		key = {}, at = {}, seen = {}, rough = {}, count = {}, keys = {}, names = {}, supers = {}, wanted = {},
		groupsOf = {}, order = {}, ids = {}, alias = {},
	}
	ns.Count("glog.trimJobs")
	Util.After(TRIM_FRAME, "glog-trim", Step, store)
end

--------------------------------------------------------------------------------
-- Reading the server's log
--------------------------------------------------------------------------------

-- Plain text the client gave, or nil: no escape code, cut to a bound.
local function Short(value)
	if value == SECRET or type(value) ~= "string" then return nil end
	value = value:gsub("[%z\1-\31\127|]", " "):gsub("^%s+", ""):gsub("%s+$", "")
	if value == "" then return nil end
	return (Util.Cut(value, TEXT_MAX))
end

local function Whole(value)
	return type(value) == "number" and value >= 0 and math.floor(value) or 0
end

-- The log as the client holds it now, oldest first, or nil when it holds
-- none or withholds any part of it: half a log cannot be merged.
local function ReadServer()
	local total = Util.Get(GetNumGuildEvents)
	if type(total) ~= "number" or total < 1 then return nil end
	local now = Now()
	local read = {}
	for position = 1, math.min(total, READ_MAX) do
		local values = Util.Call(GetGuildEventInfo, position)
		for field = 1, 8 do
			if values[field] == SECRET then
				ns.Count("glog.secret")
				return nil
			end
		end
		local kind = Short(values[1])
		if kind and #kind <= 16 and kind:match("^%a+$") then
			local years, months, days, hours = Whole(values[5]), Whole(values[6]), Whole(values[7]), Whole(values[8])
			local event = {
				type = kind, at = now - (((years * 365 + months * 30 + days) * 24) + hours) * HOUR, seen = now,
				localizedRank = not NO_RANK[kind] and Short(values[4]) or nil,
			}
			if ACTED_ON[kind] then
				event.by, event.player = Short(values[2]), Short(values[3])
			else
				event.player, event.other = Short(values[2]), Short(values[3])
			end
			if years > 0 or months > 0 then event.approximate = true end
			read[#read + 1] = event
		end
	end
	if #read == 0 then return nil end
	-- Index 1 is the oldest; the ages say so themselves whenever the log
	-- spans more than an hour, and they are believed.
	if read[1].at > read[#read].at then
		local first, last = 1, #read
		while first < last do
			read[first], read[last] = read[last], read[first]
			first, last = first + 1, last - 1
		end
	end
	return read, now
end

-- Whether a line lacks a name it always has: whom it happened to, and who
-- acted when someone did.
local function Unnamed(line)
	return line.player == nil or ACTED_ON[line.type] and line.by == nil or false
end

-- What the server answered goes into our own journal: the lines it already
-- has are skipped, the others follow, and a read that does not join the
-- last one starts again.
local function ReadLog()
	if not MayRead() or not Account() then return 0 end
	-- Whoever asked (another addon, the guild window), the answer is fresh.
	askedAt = Now()
	local read, now = ReadServer()
	if not read then return 0 end
	local acc = Account()
	local store = Store()
	local head = store and HeadOf(store, acc) or 0
	-- Our journal's last lines. Numbers dropped as copies (Tidy) are always
	-- older than its newest read, which stays whole: they never cut it.
	local stored = {}
	if store then
		local journal = Index(store).byId[acc] or {}
		for seq = math.max(1, head - #read + 1), head do
			if journal[seq] then stored[#stored + 1] = journal[seq] end
		end
	end
	local known = Overlap(stored, read)
	-- A read that starts our journal places its first line by date alone,
	-- where an empty name matches nothing: that line would stay apart from
	-- the other officers' copies, and the rest of the read after it. The
	-- client resolves names in a moment: such a read is read again first, a
	-- few times at most, then taken as it is.
	if known == 0 and Unnamed(read[1]) then
		if unnamedTries < GuildLog.UNNAMED_TRIES then
			unnamedTries = unnamedTries + 1
			ns.Count("glog.unnamedWait")
			if not unnamedDue then
				unnamedDue = true
				Util.After(UNNAMED_WAIT, "glog-unnamed", function()
					unnamedDue = false
					if Util.Fn(QueryGuildEventLog) then pcall(QueryGuildEventLog) else GuildLog.Read() end
				end)
			end
			return 0
		end
		ns.Count("glog.unnamedKept")
	end
	unnamedTries = 0
	store = store or Store(true)
	local index = Index(store)
	local named = 0
	for position = 1, known do
		local event = Ev(stored[#stored - known + position])
		local added = Complete(event, read[position])
		if added > 0 then
			named = named + added
			Mark(event)
		end
	end
	local added = 0
	for position = known + 1, #read do
		head = head + 1
		Place(store, index, acc, head, read[position], position == known + 1 and known == 0 and head > 1)
		added = added + 1
	end
	store.readAt = now
	ns.Count("glog.read")
	if named > 0 then ns.Count("glog.named", named) end
	if added > 0 then ns.Count("glog.added", added) end
	if added > 0 or named > 0 then Changed(store) end
	return added
end

function GuildLog.Read()
	local added = ReadLog()
	Flush(Store())
	return added
end

-- Asks the server for its log, at most once per interval. A question that
-- comes too early waits: a roster change is often a line of the log too.
function GuildLog.Ask()
	if not MayRead() or not Util.Fn(QueryGuildEventLog) then return false end
	local now = Now()
	local wait = askedAt and READ_GAP - (now - askedAt) or 0
	if wait > 0 then
		if not askWaiting then
			askWaiting = true
			Util.After(wait + 0.5, "glog-ask", function()
				askWaiting = false
				GuildLog.Ask()
			end)
		end
		return false
	end
	askedAt = now
	pcall(QueryGuildEventLog)
	ns.Count("glog.asked")
	return true
end

--------------------------------------------------------------------------------
-- Lines on the wire
--------------------------------------------------------------------------------

local function Encode(event, start)
	local code = CODES[event.type] or ("=" .. event.type)
	local flags = (start and "g" or "") .. (event.approximate and "a" or "")
	return table.concat({
		code, Escape(event.player), Escape(event.by), Escape(event.other), Escape(event.localizedRank),
		("%d"):format(event.at), ("%d"):format(event.seen), flags,
	}, ";")
end

-- A line as an officer sent it, or nothing and why.
local function Decode(text)
	local fields = {}
	for field in (text .. ";"):gmatch("([^;]*);") do fields[#fields + 1] = field end
	if #fields ~= 8 then return nil, "fields" end
	local code = fields[1]
	local kind = WORDS[code] or code:match("^=(%a+)$")
	if not kind or #kind > 16 then return nil, "type" end
	local line = { type = kind }
	for slot, key in ipairs({ "player", "by", "other", "localizedRank" }) do
		local value = Unescape(fields[slot + 1])
		if #value > TEXT_MAX then return nil, "long" end
		if value ~= "" then line[key] = value end
	end
	local at, seen = tonumber(fields[6]), tonumber(fields[7])
	local now = Now()
	if not at or not seen or at % 1 ~= 0 or seen % 1 ~= 0 or at > seen or seen > now + MAX_FUTURE or at < now - OLDEST then
		return nil, "date"
	end
	line.at, line.seen = at, seen
	local flags = fields[8]
	if flags:find("[^ga]") then return nil, "flags" end
	if flags:find("a", 1, true) then line.approximate = true end
	return line, nil, flags:find("g", 1, true) ~= nil
end

--------------------------------------------------------------------------------
-- What an officer holds, said to the guild
--------------------------------------------------------------------------------

local function Entries(store)
	local list = {}
	if not store then return list end
	for acc, held in pairs(Index(store).range) do
		if acc:match(ACC) then list[#list + 1] = ("%s=%d.%d"):format(acc, held.low, held.head) end
	end
	table.sort(list)
	return list
end

-- What this officer holds, journal by journal: once after login, and to
-- answer an officer who holds less.
function GuildLog.Say()
	if not MayShare() or not ns.Sync or not Account() then return 0 end
	local entries = Entries(Store())
	if #entries == 0 then return 0 end
	local parts, text = {}, ""
	for _, entry in ipairs(entries) do
		if text ~= "" and #text + #entry + 1 > LIST_BYTES then
			parts[#parts + 1] = text
			text = ""
		end
		text = text .. (text == "" and "" or ",") .. entry
	end
	parts[#parts + 1] = text
	for position = #parts, MAX_PARTS + 1, -1 do parts[position] = nil end
	for position, part in ipairs(parts) do
		ns.Sync.Say("J", ("J^%s^%d^%d^%s"):format(Account(), position, #parts, part), 2)
	end
	ns.Count("glog.said")
	return #parts
end

local Want

-- An answer to an officer who holds less than we do, after a pause, unless
-- another officer said as much meanwhile.
local function Answer()
	answerDue = false
	local store = Store()
	if not store or not MayShare() then return end
	local behind = false
	for acc, held in pairs(Index(store).range) do
		if (heard.heads[acc] or 0) < held.head then behind = true end
	end
	if behind then
		GuildLog.Say()
	else
		ns.Count("glog.answerSuppressed")
	end
end

-- The holder to ask for a journal: the one that said the highest head
-- lately, not one that just gave nothing from there.
local function BestHolder(acc, from, except)
	local best
	local now = Now()
	for canon, holder in pairs(holders[acc] or {}) do
		local key = canon .. ":" .. acc .. ":" .. from
		if canon ~= except and now - holder.at < HOLDER_LIFE and holder.head >= from
			and not (fruitless[key] and now - fruitless[key] < FRUITLESS_GAP) and Officer(holder.name) then
			if not best or holder.head > best.head or (holder.head == best.head and canon < best.canon) then
				best = { canon = canon, name = holder.name, head = holder.head }
			end
		end
	end
	return best
end

-- An answer that stops coming is given up, and another holder tried.
local function Watch(acc, want)
	Util.After(WANT_TIMEOUT + 1, "glog-want", function()
		if wants[acc] ~= want then return end
		if Now() - want.at >= WANT_TIMEOUT then
			wants[acc] = nil
			ns.Count("glog.wantTimeout")
			Want(acc, want.canon)
		else
			Watch(acc, want)
		end
	end)
end

-- Asks one holder for a journal's lines from a number on. One answer at a
-- time per journal.
function Want(acc, except)
	local store = Store(true)
	if not store then return false end
	local now = Now()
	local waiting = wants[acc]
	if waiting and now - waiting.at < WANT_TIMEOUT then return false end
	local from = HeadOf(store, acc) + 1
	local holder = BestHolder(acc, from, except)
	if not holder then
		wants[acc] = nil
		return false
	end
	local want = { canon = holder.canon, name = holder.name, from = from, next = from, head = holder.head, at = now, got = 0 }
	wants[acc] = want
	ns.Sync.Tell("E", ("E^%s^%d"):format(acc, from), holder.name, 2)
	ns.Count("glog.wanted")
	Watch(acc, want)
	return true
end

-- An officer's list, whole: what it has that we lack is asked of it, and
-- what we have that it lacks is said to the guild.
local function Compare(sender, theirs)
	local store = Store(true)
	if not store then return end
	local now = Now()
	if now - heard.at > ANSWER_MAX + 10 and not answerDue then heard = { at = now, heads = {} } end
	heard.at = now
	local canon = Identity.Canon(sender)
	for acc, held in pairs(theirs) do
		if held.head > (heard.heads[acc] or 0) then heard.heads[acc] = held.head end
		holders[acc] = holders[acc] or {}
		holders[acc][canon] = { name = sender, head = held.head, at = now }
		if held.head > HeadOf(store, acc) then Want(acc) end
	end
	local ahead = false
	for acc, held in pairs(Index(store).range) do
		if not theirs[acc] or theirs[acc].head < held.head then ahead = true end
	end
	if ahead and not answerDue then
		answerDue = true
		Util.After(Jitter(ANSWER_MIN, ANSWER_MAX), "glog-answer", Answer)
	end
end

local function OnList(sender, text)
	local _, part, parts, body = text:match("^J%^(%x+)%^(%d+)%^(%d+)%^(.*)$")
	part, parts = tonumber(part), tonumber(parts)
	if not part or not (parts >= 1 and parts <= MAX_PARTS and part >= 1 and part <= parts) then
		ns.Count("glog.listBad")
		return
	end
	local canon = Identity.Canon(sender)
	local now = Now()
	local list = lists[canon]
	if not list or list.parts.total ~= parts or now - list.at > PARTIAL_LIFE or part == 1 then
		list = { at = now, parts = { total = parts } }
		lists[canon] = list
	end
	list.parts[part] = body
	for index = 1, parts do
		if not list.parts[index] then return end
	end
	lists[canon] = nil
	local theirs = {}
	for index = 1, parts do
		for acc, low, head in list.parts[index]:gmatch("(%x+)=(%d+)%.(%d+)") do
			low, head = tonumber(low), tonumber(head)
			if acc:match(ACC) and low >= 1 and head >= low and head <= MAX_SEQ then theirs[acc] = { low = low, head = head } end
		end
	end
	ns.Count("glog.listHeard")
	Compare(sender, theirs)
end

--------------------------------------------------------------------------------
-- Handing lines over
--------------------------------------------------------------------------------

local function Sent()
	out, outAt = math.max(0, out - 1), Now()
end

-- An officer asks for a journal from a number on: the lines we hold from
-- there, in a few messages, a hole in our copy skipped.
local function OnWant(sender, text)
	local acc, from = text:match("^E%^(%x+)%^(%d+)$")
	from = tonumber(from)
	if not acc or not acc:match(ACC) or not from or from < 1 or from > MAX_SEQ then
		ns.Count("glog.wantBad")
		return
	end
	local now = Now()
	if out > 0 and now - outAt > OUT_LIFE + 60 then out = 0 end
	local key = Identity.Canon(sender) .. ":" .. acc .. ":" .. from
	if served[key] and now - served[key] < SERVE_GAP then
		ns.Count("glog.serveSkipped")
		return
	end
	if out >= OUT_CAP then
		ns.Count("glog.serveBusy")
		return
	end
	served[key] = now
	local store = Store()
	local index = store and Index(store)
	local journal = index and index.byId[acc]
	local held = index and index.range[acc]
	local messages, current = {}, nil
	if journal and held then
		local seq = from
		while seq <= held.head and not journal[seq] do seq = seq + 1 end
		local count = 0
		while seq <= held.head and journal[seq] and count < BATCH do
			local line = Encode(Ev(journal[seq]), store.starts[acc] and store.starts[acc][seq])
			local header = #("F^" .. acc .. "^" .. seq .. "^m^")
			if current and #("F^" .. acc .. "^" .. current.seq .. "^m^") + current.bytes + 1 + #line > 255 then
				messages[#messages + 1] = current
				current = nil
			end
			if not current then
				if header + #line > 255 then break end
				current = { seq = seq, lines = {}, bytes = -1 }
			end
			current.lines[#current.lines + 1] = line
			current.bytes = current.bytes + 1 + #line
			seq, count = seq + 1, count + 1
		end
	end
	if current then messages[#messages + 1] = current end
	if #messages == 0 then messages[1] = { seq = from, lines = {} } end
	for position, message in ipairs(messages) do
		local text_ = ("F^%s^%d^%s^%s"):format(acc, message.seq, position == #messages and "e" or "m", table.concat(message.lines, "^"))
		if ns.Sync.Tell("F", text_, sender, 3, now + OUT_LIFE, Sent, Sent) then
			out, outAt = out + 1, now
		end
	end
	ns.Count("glog.served")
end

-- Lines of a journal, from the officer we asked. They must follow on from
-- what came before; only the first message of an answer may skip ahead, past
-- lines that holder no longer has.
local function OnLines(sender, text)
	local acc, seq, flag, body = text:match("^F%^(%x+)%^(%d+)%^([me])%^(.*)$")
	seq = tonumber(seq)
	if not acc or not acc:match(ACC) or not seq or seq < 1 or seq > MAX_SEQ then
		ns.Count("glog.linesBad")
		return
	end
	local want = wants[acc]
	if not want or want.canon ~= Identity.Canon(sender) then
		ns.Count("glog.unasked")
		return
	end
	if seq ~= want.next and not (want.got == 0 and seq > want.next) then
		ns.Count("glog.outOfStep")
		return
	end
	local store = Store(true)
	local index = Index(store)
	local now = Now()
	local placed = 0
	if body ~= "" then
		local number = seq
		for text_ in (body .. "^"):gmatch("([^%^]*)%^") do
			local line, why, start = Decode(text_)
			if not line then
				-- What follows a bad line cannot be placed: the answer ends here.
				ns.Count("glog.bad." .. tostring(why))
				wants[acc] = nil
				fruitless[want.canon .. ":" .. acc .. ":" .. want.from] = now
				if placed > 0 then Changed(store) end
				return
			end
			if number > HeadOf(store, acc) and Place(store, index, acc, number, line, start) then placed = placed + 1 end
			number = number + 1
		end
		want.next = number
	end
	want.got, want.at = want.got + 1, now
	if placed > 0 then
		ns.Count("glog.received", placed)
		Changed(store)
	end
	if flag == "e" then
		wants[acc] = nil
		if body == "" or HeadOf(store, acc) < want.from then
			fruitless[want.canon .. ":" .. acc .. ":" .. want.from] = now
			Want(acc, want.canon)
		elseif HeadOf(store, acc) < want.head then
			Want(acc)
		end
	end
end

-- Every message of the log, from Sync. Officers only, both ways.
function GuildLog.OnMessage(kind, sender, text)
	if not MayShare() then return end
	if not Officer(sender) then
		ns.Count("glog.notOfficer")
		return
	end
	if kind == "J" then
		OnList(sender, text)
	elseif kind == "E" then
		OnWant(sender, text)
	elseif kind == "F" then
		OnLines(sender, text)
	end
	Flush(Store())
end

--------------------------------------------------------------------------------
-- Wiring
--------------------------------------------------------------------------------

-- After login, once the log is read: said when there is anything to say.
-- The delay is the account's own, so logins that line up do not all speak
-- at once (and no die is rolled for it).
local function LoginSay()
	if MayShare() then
		GuildLog.Say()
		return
	end
	sayTries = sayTries + 1
	if sayTries < SAY_TRIES and Guild() then Util.After(10, "glog-say", LoginSay) end
end

local function Reset()
	lists, holders, wants, fruitless, served = {}, {}, {}, {}, {}
	heard = { at = 0, heads = {} }
	answerDue = false
	unnamedTries = 0
end

ns.On("GUILD_EVENT_LOG_UPDATE", function() GuildLog.Read() end)

ns.Hook("Login", function()
	sayTries = 0
	-- Reads kept twice by an older version, or sent so by an officer on one.
	GuildLog.Tidy()
	Util.After(LOGIN_READ, "glog-ask", GuildLog.Ask)
	local acc = Account()
	local spread = acc and (tonumber(acc:sub(1, 4), 16) or 0) % 30 or 0
	Util.After(LOGIN_SAY + spread, "glog-say", LoginSay)
end)

-- Roster updates come with members logging in and out, and with the very
-- invitations and promotions the log records: every read, as before (the
-- questions are spaced by READ_GAP).
ns.Hook("RosterRead", function()
	if MayRead() then GuildLog.Ask() end
end)

-- What an operation left unwritten, if one ever stopped half way.
ns.Hook("Logout", function() Flush(Store()) end)

ns.Hook("GuildChanged", function()
	Reset()
	if MayRead() then Util.After(LOGIN_READ, "glog-ask", GuildLog.Ask) end
end)

ns.Hook("Debug", function()
	local store = Store()
	if not store then
		ns.Print(("guild log: nothing held, reads %s"):format(tostring(MayRead())))
		return
	end
	local index = Index(store)
	local journals = {}
	for acc, held in pairs(index.range) do
		journals[#journals + 1] = ("%s %d-%d%s"):format(acc, held.low, held.head, acc == Account() and " (ours)" or "")
	end
	table.sort(journals)
	local gaps, merged = 0, 0
	for _, text in ipairs(store.lines) do
		if text:find(GAP) then gaps = gaps + 1 end
	end
	for _, runs in pairs(store.merged or {}) do
		for position = 1, #runs, 2 do merged = merged + runs[position + 1] - runs[position] + 1 end
	end
	ns.Print(("guild log: %d lines, %d gaps, %d trimmed, %d numbers merged as copies, last read %s, reads %s, shares %s, waiting answers %d, out %d"):format(
		#store.lines, gaps, store.trimmed or 0, merged, store.readAt and Util.Stamp(store.readAt) or "never", tostring(MayRead()),
		tostring(MayShare()), (function()
			local n = 0
			for _ in pairs(wants) do n = n + 1 end
			return n
		end)(), out))
	ns.Print("  journals: " .. (#journals > 0 and table.concat(journals, ", ") or "none"))
	local trim = trims[store]
	if trim then ns.Print(("  past the cap (%d lines): trim under way, %s"):format(GuildLog.MAX_EVENTS, trim.phase)) end
end)
