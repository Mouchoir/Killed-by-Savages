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
-- SavedVariables, KilledBySavagesDB.guildLog["<guild>"].events, oldest
-- first, each line with its fields (type, player, by, other, localizedRank,
-- at, seen, gap, approximate).
--
-- The client dates a line by its age in whole hours: `at` is the time of a
-- read minus that age, so the event took place in the hour before `at`, and
-- `seen` is when it was first read. Two clients read one line at different
-- times and their dates differ by up to an hour: the earliest of each is
-- kept. `gap` marks a line before which events may be missing, where no
-- officer's reads join up.
--
-- What travels: each account that reads the log keeps a journal of the
-- lines it read, numbered 1, 2, 3 in reading order; a line read by several
-- accounts carries each one's number (`ids`), so it is kept once. Officers
-- compare, account by account, the numbers they hold and fetch the missing
-- ones from whoever has them. A journal never changes once written, so
-- every copy ends up the same whatever the order things arrive in. Where a
-- journal skips (more happened between two of its reads than the server
-- keeps), its next line is a new start (`starts`).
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
GuildLog.MAX_EVENTS = 5000        -- per guild, the oldest go past this: months of a busy guild
local READ_GAP = 120              -- seconds between two questions to the server
local READ_MAX = 200              -- lines read at most (the server keeps 100)
local LOGIN_READ = 20             -- the first question, after login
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

local indexes = setmetatable({}, { __mode = "k" }) -- store -> { byId = acc -> seq -> event, range = acc -> { low, head } }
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

--------------------------------------------------------------------------------
-- What is kept
--------------------------------------------------------------------------------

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
	if type(store.events) ~= "table" then store.events = {} end
	if type(store.starts) ~= "table" then store.starts = {} end
	if type(store.heads) ~= "table" then store.heads = {} end
	return store
end

local function Valid(event)
	return type(event) == "table" and type(event.type) == "string" and type(event.at) == "number"
		and type(event.seen) == "number"
end

-- Which line holds which number of which journal, rebuilt from the saved
-- lines once a session and after a trim, kept up to date in between.
local function Rebuild(store)
	local kept, byId, range = {}, {}, {}
	for _, event in ipairs(store.events) do
		if Valid(event) then
			kept[#kept + 1] = event
			if type(event.ids) ~= "table" then event.ids = {} end
			for acc, seq in pairs(event.ids) do
				if type(acc) == "string" and type(seq) == "number" then
					local journal = byId[acc]
					if not journal then
						journal = {}
						byId[acc] = journal
					end
					journal[seq] = event
					local held = range[acc]
					if not held then
						range[acc] = { low = seq, head = seq }
					else
						if seq < held.low then held.low = seq end
						if seq > held.head then held.head = seq end
					end
				else
					event.ids[acc] = nil
				end
			end
		end
	end
	if #kept ~= #store.events then store.events = kept end
	for acc, head in pairs(store.heads) do
		if type(acc) ~= "string" or type(head) ~= "number" then store.heads[acc] = nil end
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

-- The oldest lines go past the cap, and what pointed at them.
local function Trim(store)
	local events = store.events
	local excess = #events - GuildLog.MAX_EVENTS
	if excess <= 0 then return false end
	local kept = {}
	for index = excess + 1, #events do kept[#kept + 1] = events[index] end
	store.events = kept
	store.trimmed = (store.trimmed or 0) + excess
	local index = Rebuild(store)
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
	ns.Count("glog.trimmed", excess)
	return true
end

-- A line is marked when no journal goes from the line before to it: no
-- officer's reads join up there, and events may be missing.
local function MarkGaps(store)
	local events, starts = store.events, store.starts
	local gaps = 0
	for index, event in ipairs(events) do
		local gap
		if index > 1 then
			gap = true
			local before = events[index - 1].ids
			for acc, seq in pairs(event.ids) do
				if before[acc] == seq - 1 and not (starts[acc] and starts[acc][seq]) then
					gap = nil
					break
				end
			end
		end
		event.gap = gap
		if gap then gaps = gaps + 1 end
	end
	return gaps
end

local function Changed(store)
	Trim(store)
	MarkGaps(store)
	store.count = #store.events
	store.asOf = Now()
	ns.Fire("GuildLogChanged")
end

--------------------------------------------------------------------------------
-- One line, read twice
--------------------------------------------------------------------------------

-- How far apart two dates of one line may be: an hour of rounding on each
-- read, and a day of margin past a day of age in case a client stops
-- counting hours at some age. Past a month the date is a
-- rough one.
local function Slack(a, b)
	if a.approximate or b.approximate then return APPROXIMATE_SLACK end
	local age = math.max(a.seen - a.at, b.seen - b.at)
	return age < DAY and 2 * HOUR or 26 * HOUR
end

local function SameEvent(a, b)
	if a.type ~= b.type or a.player ~= b.player or a.by ~= b.by or a.other ~= b.other
		or a.localizedRank ~= b.localizedRank then
		return false
	end
	return math.abs(a.at - b.at) <= Slack(a, b)
end

-- How many lines at the start of a read are the last ones of our own
-- journal: a read is the end of the guild's history, so the lines known to
-- both are the longest run that ends one and starts the other.
local function Overlap(stored, read)
	for length = math.min(#stored, #read), 1, -1 do
		local offset, same = #stored - length, true
		for index = 1, length do
			if not SameEvent(stored[offset + index], read[index]) then
				same = false
				break
			end
		end
		if same then return length end
	end
	return 0
end

local function Position(events, event)
	for index = #events, 1, -1 do
		if events[index] == event then return index end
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
	local events = store.events
	local held = index.range[acc]
	local anchor = not start and journal[seq - 1] or nil
	local floor = anchor or (held and held.low < seq and Earlier(journal, seq, held.low)) or nil
	local from = floor and Position(events, floor) or nil
	local reach = line.approximate and math.huge or (Slack(line, line) + 2 * HOUR)
	local match
	if anchor and from then
		-- The journal runs on: what follows the line before is the line itself.
		for position = from + 1, #events do
			local event = events[position]
			if event.ids[acc] == nil and SameEvent(event, line) then
				match = event
				break
			end
			if not event.approximate and event.at > line.at + reach then break end
		end
	else
		local closest
		for position = #events, (from or 0) + 1, -1 do
			local event = events[position]
			if event.ids[acc] == nil and SameEvent(event, line) then
				local apart = math.abs(event.at - line.at)
				if not match or apart < closest then match, closest = event, apart end
			end
			if not event.approximate and event.at < line.at - reach then break end
		end
	end
	if match then
		-- Each read bounds the date: the earliest one is the closest.
		if match.approximate and not line.approximate then
			match.at, match.approximate = line.at, nil
		elseif (line.approximate == true) == (match.approximate == true) and line.at < match.at then
			match.at = line.at
		end
		if line.seen < match.seen then match.seen = line.seen end
		match.ids[acc] = seq
	else
		match = {
			type = line.type, player = line.player, by = line.by, other = line.other,
			localizedRank = line.localizedRank, at = line.at, seen = line.seen,
			approximate = line.approximate or nil, ids = { [acc] = seq },
		}
		local position
		if anchor and from then
			position = from + 1
		else
			position = #events + 1
			while position > (from or 0) + 1 and events[position - 1].at > line.at do position = position - 1 end
		end
		table.insert(events, position, match)
	end
	journal[seq] = match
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

-- What the server answered goes into our own journal: the lines it already
-- has are skipped, the others follow, and a read that does not join the
-- last one starts again.
function GuildLog.Read()
	if not MayRead() or not Account() then return 0 end
	-- Whoever asked (another addon, the guild window), the answer is fresh.
	askedAt = Now()
	local read, now = ReadServer()
	if not read then return 0 end
	local acc = Account()
	local store = Store(true)
	local index = Index(store)
	local head = HeadOf(store, acc)
	local journal = index.byId[acc] or {}
	local stored = {}
	for seq = math.max(1, head - #read + 1), head do
		if journal[seq] then stored[#stored + 1] = journal[seq] end
	end
	local known = Overlap(stored, read)
	local added = 0
	for position = known + 1, #read do
		head = head + 1
		Place(store, index, acc, head, read[position], position == known + 1 and known == 0 and head > 1)
		added = added + 1
	end
	store.readAt = now
	ns.Count("glog.read")
	if added > 0 then
		ns.Count("glog.added", added)
		Changed(store)
	end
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

local function Escape(text)
	return (tostring(text or ""):gsub("~", "~t"):gsub("%^", "~c"):gsub(";", "~s"))
end

local UNESCAPE = { t = "~", c = "^", s = ";" }
local function Unescape(text)
	return (text:gsub("~([tcs])", UNESCAPE))
end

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
			local line = Encode(journal[seq], store.starts[acc] and store.starts[acc][seq])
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
end

ns.On("GUILD_EVENT_LOG_UPDATE", function() GuildLog.Read() end)

ns.Hook("Login", function()
	sayTries = 0
	Util.After(LOGIN_READ, "glog-ask", GuildLog.Ask)
	local acc = Account()
	local spread = acc and (tonumber(acc:sub(1, 4), 16) or 0) % 30 or 0
	Util.After(LOGIN_SAY + spread, "glog-say", LoginSay)
end)

-- Roster updates come with members logging in and out, and with the very
-- invitations and promotions the log records.
ns.Hook("RosterUpdated", function()
	if MayRead() then GuildLog.Ask() end
end)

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
	local gaps = 0
	for _, event in ipairs(store.events) do
		if event.gap then gaps = gaps + 1 end
	end
	ns.Print(("guild log: %d lines, %d gaps, %d trimmed, last read %s, reads %s, shares %s, waiting answers %d, out %d"):format(
		#store.events, gaps, store.trimmed or 0, store.readAt and Util.Stamp(store.readAt) or "never", tostring(MayRead()),
		tostring(MayShare()), (function()
			local n = 0
			for _ in pairs(wants) do n = n + 1 end
			return n
		end)(), out))
	ns.Print("  journals: " .. (#journals > 0 and table.concat(journals, ", ") or "none"))
end)
