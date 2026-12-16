local _, ns = ...

--------------------------------------------------------------------------------
-- Bounties
--
-- Any member puts a price on an enemy player's head; the members who kill it
-- share the prize. Everything is a line of its author's journal (Records: O1
-- U1 G1 V1 W1 Y1 R1 S1), carried by the sync that carries the kills: there is
-- no other store, and every client works out the same state from the same
-- journals. Nothing here moves gold: a payer pays by mail or trade, the
-- addon prepares the mail and writes down what was sent and what came in.
--
-- A bounty opens with its first O1 and ends filled, withdrawn or out of
-- time. One bounty per target at a time: another member's O1 on a target
-- already priced is a share of its pot. A death of the target in the open
-- world, between the post and the end, held by a member's journal (a kill,
-- killing blow or assist), fills it: the members whose journals hold that
-- death share the prize, and the one with the killing blow (its own or its
-- pet's) is the hunter, the others contributors. A claim is witnessed when
-- two players' journals hold the death, or a member of another player than
-- those it pays wrote it as a witness (two characters of one player are one
-- word), alone otherwise; the poster or a herald validates or contests it, a herald
-- over the poster, the latest herald over another. Gold is owed from a
-- witnessed or validated claim; a contested one fills nothing. A bounty
-- paid each kill is filled again by each death ten minutes after the last,
-- up to its number of kills.
--
-- Since 1.0.11 nothing from before a bounty was posted counts for it: not a
-- death (as before), nor a witness written before the post; and a decision
-- counts only for the bounty it names, written after the death. Nobody
-- decides on a kill that pays it: a decision by one of the claim's
-- beneficiaries (or another character of the same player) counts for
-- nothing. The poster's own kill on a bounty of the poster's gold alone
-- (or none) does nothing: the bounty stays. A kill on which nobody owes
-- anything (a bounty for honour) is "free": nothing is at stake, nobody is
-- asked about it and no decision changes it.
--
-- Each giver pays each beneficiary an equal part of its share of the pot;
-- what a division leaves goes to the hunter. Nobody pays itself, nor
-- another character of its own player.
--
-- Since 1.0.12 (the user's choice of 06/12, against forged lines):
-- - A claim fills its bounty when it is proven: witnessed at the death, or
--   validated at the validation. A claim alone fills nothing: it waits for
--   a herald or the poster, the bounty stays open, and a claim proven first
--   takes the bounty; the one that waited counts for nothing then ("moot").
--   It may still be proven after the bounty ran out of time: the kill came
--   while it was open. A claim with nothing at stake fills it at once.
-- - The poster or a herald may contest one beneficiary's share (S1): the
--   others keep theirs, and a death left with one player's journals is a
--   claim alone. Contesting every share contests the claim.
-- - A bounty line (and a kill of a priced target) held on a relayer's word
--   only counts once its author's copy said it again, or two holders of
--   different players that each hold it sure said the same text
--   (Records.Unsure, Sync's U); a line above the head its author announced
--   waits too.
--------------------------------------------------------------------------------

local Util = ns.Util
local Identity = ns.Identity
local Records = ns.Records
local Now = Util.Now

local Bounty = {}
ns.Bounty = Bounty

local DAY = 86400
Bounty.DAY = DAY                  -- a bounty's day (a field, for the tests)
Bounty.SAME_DEATH = 5             -- kills of a target this close are one death (the guild's distinct rule)
Bounty.EACH_GAP = 600             -- two paid kills of one target, this far apart at least
Bounty.WITNESS_WINDOW = 30        -- a witness written this close to a death backs it
Bounty.UNPAID_AFTER = 48 * 3600   -- a debt this old is unpaid
Bounty.REFUSED_AFTER = 3 * DAY    -- a payer this late has its new bounties and shares refused
Bounty.FILLED_KEEP = 7 * DAY      -- a filled bounty stays in the "Filled" view this long
Bounty.TOLD_MAX_AGE = 7 * DAY     -- what happened longer ago is never told as news
local BEFORE_POST = 60            -- kills are kept from this long before the post: two seconds apart are one death (SAME_DEATH)
local MAX_GOLD = Records.MAX_COPPER

local index = {}                  -- guid -> { [seq] = record }, every bounty record of the journals held
local indexed = false
local targetKills = {}            -- guid -> { [seq] = record }, the kills of priced targets the journals hold, since they were priced
local sought = {}                 -- tail -> true, the targets just priced: their kills are still to be looked for
local waiting = false             -- after login, until the journals' aggregates are made (StatsWarmed)
local dirty = true
local state                       -- what the journals say, worked out (see Build)
local targets = {}                -- tail -> when it was first priced, every target ever: its kills matter from then on
local changeDue = false
local expiryToken                 -- the timer due when a bounty runs out, or a filled one leaves its view

--------------------------------------------------------------------------------
-- Who
--------------------------------------------------------------------------------

-- A herald or above: the guild's two first ranks.
function Bounty.IsHerald(rankIndex)
	return type(rankIndex) == "number" and rankIndex <= 1
end

local function HeraldTail(tail)
	local member = Identity.MemberByTail(tail)
	return member ~= nil and Bounty.IsHerald(member.rankIndex)
end

local function GuidOf(tail)
	return "Player-" .. tail
end

-- The player behind a character, when a profile held says it, relayed
-- ones included. Not only the character's own (D2, weighed for 1.0.12 and
-- left out): a relayed profile only fills a blank, a modified client lies
-- of its own characters anyway, and without it the two characters of one
-- player would make a witnessed claim on any board that never saw one of
-- them online.
local function PlayerOf(tail)
	local author = ns.db.authors[GuidOf(tail)]
	local profile = author and author.profile
	return profile and profile.playerKey or nil
end

local function SamePlayer(a, b)
	if a == b then return true end
	local pa, pb = PlayerOf(a), PlayerOf(b)
	return pa ~= nil and pa == pb
end

-- Whether a character is one of this account's.
function Bounty.Mine(tail)
	local author = tail and ns.db.authors[GuidOf(tail)]
	return tail == Identity.me.tail or (author ~= nil and author.own == true)
end

function Bounty.IdOf(tail, seq)
	return ("%s.%d"):format(tail, seq)
end

local function SplitId(id)
	local tail, seq = id:match("^(%d+%-%x+)%.(%d+)$")
	return tail, tonumber(seq)
end
Bounty.SplitId = SplitId

--------------------------------------------------------------------------------
-- The bounty records held
--------------------------------------------------------------------------------

local function Note(guid, seq, record)
	if not record or not Records.BOUNTY[record.type] then return false end
	local list = index[guid]
	if not list then
		list = {}
		index[guid] = list
	end
	if list[seq] == record then return false end
	list[seq] = record
	if record.type == "O" and record.ttail then
		-- A head priced for the first time, or earlier than was known: its
		-- kills held since then are looked for at the next look.
		local t, since = type(record.t) == "number" and record.t or 0, targets[record.ttail]
		if not since or t < since then
			targets[record.ttail], sought[record.ttail] = t, true
		end
	end
	return true
end

-- One kill of a priced target, kept by its journal and seq. One from before
-- its first price counts for nothing (Build): left out.
local function NoteKill(guid, seq, record)
	local since = record and record.type == "K" and record.vtail and targets[record.vtail]
	if not since or (record.t or 0) < since - BEFORE_POST then return false end
	local list = targetKills[guid]
	if not list then
		list = {}
		targetKills[guid] = list
	end
	list[seq] = record
	return true
end

-- The bounty lines of a journal, told by their first letters ("O1;" and
-- the like) before anything is decoded: the kills and deaths that make
-- most of a journal are skipped as text.
local KIND_OF_FIRST = {}
for _, kind in pairs(Records.BOUNTY) do KIND_OF_FIRST[kind:byte(1)] = kind .. ";" end

local function IndexAuthor(guid)
	index[guid] = nil
	Records.EachText(guid, function(text, seq)
		local prefix = KIND_OF_FIRST[text:byte(1)]
		if prefix and text:sub(1, 3) == prefix then Note(guid, seq, Records.Decode(text)) end
	end)
end

-- The kills of priced targets in one journal: a kill line's victim is read
-- from its text (the sixth field), and only a target's kill is decoded.
local KILL_VICTIM = "^K1;[^;]*;[^;]*;[^;]*;[^;]*;([^;]*);"
local function IndexKills(guid)
	targetKills[guid] = nil
	Records.EachText(guid, function(text, seq)
		if text:byte(1) == 75 and text:sub(1, 3) == "K1;" then          -- "K"
			local tail = text:match(KILL_VICTIM)
			if tail and targets[tail] then NoteKill(guid, seq, Records.Decode(text)) end
		end
	end)
end

-- One line of a journal, added, replaced or purged, read the same way: what
-- it said before goes first.
local function IndexLine(guid, seq)
	if index[guid] then index[guid][seq] = nil end
	if targetKills[guid] then targetKills[guid][seq] = nil end
	local text = Records.Line(guid, seq)
	if not text then return end
	local prefix = KIND_OF_FIRST[text:byte(1)]
	if prefix and text:sub(1, 3) == prefix then
		Note(guid, seq, Records.Decode(text))
	elseif text:byte(1) == 75 and text:sub(1, 3) == "K1;" then
		local tail = text:match(KILL_VICTIM)
		if tail and targets[tail] then NoteKill(guid, seq, Records.Decode(text)) end
	end
end

-- The kills of the targets just priced, in every journal. The journals'
-- scores say who killed one since, and which lines say so: those are read,
-- and no other (1.0.14: every journal gone through as text, with its packed
-- pages, was a frame of a third of a second and more, for each new head). A
-- journal whose scores are not ready is gone through.
local function SeekKills()
	local tails = sought
	sought = {}
	for guid in pairs(ns.db.authors) do
		local agg = ns.Stats.Ready(guid)
		if agg then
			local from
			for tail in pairs(tails) do
				local victim, since = agg.victims[tail], targets[tail] - BEFORE_POST
				if victim and victim.lastAt >= since and (not from or since < from) then from = since end
			end
			for week, list in pairs(from and agg.killWeeks or {}) do
				if week >= ns.Stats.WeekIndex(from) then
					for _, item in ipairs(list) do
						if item.v and tails[item.v] and item.t >= targets[item.v] - BEFORE_POST then NoteKill(guid, item.seq, item.record) end
					end
				end
			end
		else
			IndexKills(guid)
		end
	end
end

-- Every journal's bounty lines first (they say the targets), then their
-- targets' kills.
local function IndexAll()
	index, targets, targetKills, sought = {}, {}, {}, {}
	for guid in pairs(ns.db.authors) do IndexAuthor(guid) end
	SeekKills()
	indexed = true
	-- The pages the warm-up unpacked were held for this index (Records).
	if not waiting then Records.ReleasePages() end
end

-- What shows the bounties is told, once for a burst.
local function Notify()
	if changeDue then return end
	changeDue = true
	Util.After(0.5, "bounty-changed", function()
		changeDue = false
		ns.Fire("BountiesChanged")
	end)
end

local function Changed()
	dirty = true
	Notify()
end

--------------------------------------------------------------------------------
-- Working the state out
--------------------------------------------------------------------------------

-- Whether a line of a journal waits before it counts for the bounties
-- (1.0.12): held on one relayer's word, its page to be asked again (noted
-- in toConfirm), or above the head its author announced, until its author
-- says it again. What waits is counted by the bounty it names (waitingBy).
local function Waits(guid, seq, toConfirm)
	local author = ns.db.authors[guid]
	if not author or author.own then return false end
	if author.provisional and author.provisional[seq] then return true end
	local by = Records.Unsure(guid, seq)
	if not by then return false end
	if toConfirm then
		local tail = Util.Tail(guid)
		local page = Records.PageOf(seq)
		local key = tail .. ":" .. page
		if not toConfirm[key] then
			toConfirm[key] = { tail = tail, page = page, by = by, seq = seq }
			toConfirm[#toConfirm + 1] = toConfirm[key]
		end
	end
	return true
end

-- The deaths of priced targets the guild's journals hold, in the open world:
-- kills of one target this close together are one death, held by every
-- journal that has one of them. A kill that waits (Waits) is left out, and
-- counted by its target in waitingBy.
local function Deaths(scope, toConfirm, waitingBy)
	local byTarget = {}
	if next(targets) == nil then return {} end
	if next(sought) then SeekKills() end
	for guid in pairs(scope) do
		for seq, record in pairs(targetKills[guid] or {}) do
			local tail = record.vtail
			local usable = tail and targets[tail] and record.bucket == "w" and record.how ~= "bg" and not record.backfill
			if usable and Waits(guid, seq, toConfirm) then
				usable = false
				if waitingBy then waitingBy[#waitingBy + 1] = { key = tail, t = record.t } end
			end
			if usable then
				local list = byTarget[tail]
				if not list then
					list = {}
					byTarget[tail] = list
				end
				list[#list + 1] = { author = Util.Tail(guid), seq = seq, t = record.t, how = record.how, record = record }
			end
		end
	end
	local deaths = {}
	for tail, kills in pairs(byTarget) do
		table.sort(kills, function(a, b)
			if a.t ~= b.t then return a.t < b.t end
			if a.author ~= b.author then return a.author < b.author end
			return a.seq < b.seq
		end)
		local current
		for _, kill in ipairs(kills) do
			if not current or kill.t - current.t > Bounty.SAME_DEATH then
				current = { target = tail, t = kill.t, kills = {}, keys = {}, by = {} }
				deaths[#deaths + 1] = current
			end
			-- One kill per journal for a death: a journal that holds two (a
			-- killing blow and an assist written twice) counts once.
			if not current.by[kill.author] then
				current.by[kill.author] = kill
				current.kills[#current.kills + 1] = kill
			end
			current.keys[kill.author .. "." .. kill.seq] = true
		end
	end
	for _, death in ipairs(deaths) do
		local first = death.kills[1]
		death.key = first.author .. "." .. first.seq
		death.ctail, death.cseq = first.author, first.seq
		for _, kill in ipairs(death.kills) do
			if (kill.how == "kb" or kill.how == "pet") and not death.hunter then death.hunter = kill.author end
		end
	end
	return deaths
end

-- The claim of a decision or a payment: the death one of whose kill
-- records it names.
local function ClaimKey(deathsByKey, ctail, cseq)
	return deathsByKey[ctail .. "." .. cseq]
end

local function Copy(pot)
	local copy = {}
	for tail, copper in pairs(pot) do copy[tail] = copper end
	return copy
end

-- What each giver owes each beneficiary for one claim.
local function Owed(claim)
	local list = {}
	local people = claim.beneficiaries
	local count = #people
	if count == 0 then return list end
	for giver, copper in pairs(claim.pot) do
		if copper > 0 then
			local part = math.floor(copper / count)
			local left = copper - part * count
			for _, person in ipairs(people) do
				local amount = part
				if person.tail == claim.hunterOrFirst then amount = amount + left end
				if amount > 0 and not SamePlayer(giver, person.tail) then
					list[#list + 1] = { from = giver, to = person.tail, copper = amount, paid = 0, received = 0, claim = claim }
				end
			end
		end
	end
	table.sort(list, function(a, b)
		if a.from ~= b.from then return a.from < b.from end
		return a.to < b.to
	end)
	return list
end

local function NewBounty(author, seq, record)
	local days = record.days
	return {
		id = Bounty.IdOf(author, seq), poster = author, target = record.ttail,
		name = record.tname, class = record.tclass, race = record.trace, level = record.tlevel, sex = record.tsex,
		copper = record.copper, mode = record.mode, max = record.mode == "k" and record.max or 1, days = days,
		note = record.note, posted = record.t, changed = record.t, ends = days ~= 0 and (record.t + days * Bounty.DAY) or nil,
		pot = { [author] = record.copper > 0 and record.copper or nil }, status = "open", claims = {}, paidKills = 0,
	}
end

-- Whether a character is paid by a death: one of the journals that hold it
-- is its own player's.
local function Benefits(death, tail)
	for _, kill in ipairs(death.kills) do
		if SamePlayer(kill.author, tail) then return true end
	end
	return false
end

-- Whether a death is the poster's own kill on a bounty of the poster's gold
-- alone, or none: it does nothing, the bounty stays (1.0.11, the user's word).
local function PosterOwn(death, bounty)
	for _, kill in ipairs(death.kills) do
		if not SamePlayer(kill.author, bounty.poster) then return false end
	end
	for giver in pairs(bounty.pot) do
		if not SamePlayer(giver, bounty.poster) then return false end
	end
	return true
end

-- Whether journals of a death (its kills, or those its shares leave) are
-- two players' at least: two characters of one player are one word.
local function TwoPlayers(kills)
	local first = kills[1].author
	for position = 2, #kills do
		if not SamePlayer(kills[position].author, first) then return true end
	end
	return false
end

-- The kills of a death its bounty's poster or a herald left it (1.0.12): a
-- share contested (S1) leaves its beneficiary out. Per beneficiary, as for a
-- claim: a herald's latest word over the poster's latest, written after the
-- death, naming this bounty, by nobody the death pays (all its journals,
-- shares contested or not). Returns the kills left, in their order, and the
-- tails left out (nil when none).
local function SharesLeft(death, bounty)
	if #death.shares == 0 then return death.kills, nil end
	local herald, poster = {}, {}
	for _, event in ipairs(death.shares) do
		local record = event.record
		if record.id == bounty.id and event.t >= death.t and not Benefits(death, event.author) then
			if HeraldTail(event.author) then
				herald[record.ptail] = record.v
			elseif event.author == bounty.poster then
				poster[record.ptail] = record.v
			end
		end
	end
	local left, out = {}, nil
	for _, kill in ipairs(death.kills) do
		if (herald[kill.author] or poster[kill.author]) == "x" then
			out = out or {}
			out[#out + 1] = kill.author
		else
			left[#left + 1] = kill
		end
	end
	return left, out
end

-- How sure a death is for the bounty it fills, with what came at or after
-- the post only (1.0.11): a decision that names this bounty, written after
-- the death by its poster or a herald who is not paid by it (a herald's
-- over the poster's, the latest of each kind); else witnessed by another
-- player's journal among those its shares leave (kills), or a witness
-- written at or after the post by a player it does not pay; else alone.
-- Returns the level, the witness, and when a validation was written.
local function Judge(death, bounty, kills)
	local witness
	local second = TwoPlayers(kills or death.kills)
	if not second then
		for _, event in ipairs(death.witnesses) do
			if event.t >= bounty.posted and not Benefits(death, event.author) then
				witness = event.author
				break
			end
		end
	end
	local heraldDecision, heraldAt, posterDecision, posterAt
	for _, event in ipairs(death.decisions) do
		local record = event.record
		if record.id == bounty.id and event.t >= death.t and not Benefits(death, event.author) then
			if HeraldTail(event.author) then
				heraldDecision, heraldAt = record.v, event.t
			elseif event.author == bounty.poster then
				posterDecision, posterAt = record.v, event.t
			end
		end
	end
	local decision = heraldDecision or posterDecision
	if decision == "x" then return "contested", witness end
	if decision == "v" then return "validated", witness, heraldDecision and heraldAt or posterAt end
	if second or witness then return "witnessed", witness end
	return "alone"
end

-- Whether a payer has owed gold for longer than the guild accepts, at a time.
local function Late(debts, tail, at)
	for _, debt in ipairs(debts[tail] or {}) do
		local due = debt.claim.dueAt
		if due and due < at - Bounty.REFUSED_AFTER and debt.paid < debt.copper then return true end
	end
	return false
end

-- What a line that waits names, for the bounty it would count for: a
-- target (a bounty posted, a witness) or a bounty's id, with its time.
local function NoteWaiting(waitingBy, record)
	local key = (record.type == "O" or record.type == "W") and record.ttail or record.id
	if key then waitingBy[#waitingBy + 1] = { key = key, t = record.t } end
end

local function Build()
	if not indexed then IndexAll() end
	local now = Now()
	local scope = Records.Scope()
	local events, decisions, witnesses, shares = {}, {}, {}, {}
	-- The pages whose lines wait for a second word (Sync asks them again),
	-- and what waits, by target or bounty id (1.0.12).
	local toConfirm, waitingBy = {}, {}
	for guid, list in pairs(index) do
		if scope[guid] then
			local author = Util.Tail(guid)
			for seq, record in pairs(list) do
				if type(record.t) == "number" and Waits(guid, seq, toConfirm) then
					NoteWaiting(waitingBy, record)
				elseif type(record.t) == "number" then
					local event = { author = author, seq = seq, t = record.t, record = record }
					if record.type == "V" then
						decisions[#decisions + 1] = event
					elseif record.type == "W" then
						witnesses[#witnesses + 1] = event
					elseif record.type == "S" then
						shares[#shares + 1] = event
					end
					events[#events + 1] = event
				end
			end
		end
	end
	-- The deaths, each with the witnesses and the decisions that may back
	-- it: which of them count depends on the bounty it fills (Judge).
	local byTime = function(a, b)
		if a.t ~= b.t then return a.t < b.t end
		if a.author ~= b.author then return a.author < b.author end
		return a.seq < b.seq
	end
	table.sort(witnesses, byTime)
	table.sort(decisions, byTime)
	table.sort(shares, byTime)
	local deaths = Deaths(scope, toConfirm, waitingBy)
	local deathsByKey = {}
	for _, death in ipairs(deaths) do
		for key in pairs(death.keys) do deathsByKey[key] = death end
		death.witnesses, death.decisions, death.shares = {}, {}, {}
		for _, witness in ipairs(witnesses) do
			local record = witness.record
			if record.ttail == death.target and math.abs(record.t - death.t) <= Bounty.WITNESS_WINDOW and not death.by[witness.author] then
				death.witnesses[#death.witnesses + 1] = witness
			end
		end
		events[#events + 1] = { t = death.t, death = death, order = 1 }
	end
	for _, event in ipairs(decisions) do
		local death = ClaimKey(deathsByKey, event.record.ctail, event.record.cseq)
		if death then death.decisions[#death.decisions + 1] = event end
	end
	for _, event in ipairs(shares) do
		local death = ClaimKey(deathsByKey, event.record.ctail, event.record.cseq)
		if death then death.shares[#death.shares + 1] = event end
	end
	-- Then everything in the order it happened.
	table.sort(events, function(a, b)
		if a.t ~= b.t then return a.t < b.t end
		local oa, ob = a.order or 0, b.order or 0
		if oa ~= ob then return oa < ob end
		local ka, kb = a.author or "", b.author or ""
		if ka ~= kb then return ka < kb end
		return (a.seq or 0) < (b.seq or 0)
	end)
	local bounties, open, list = {}, {}, {}
	local debts = {}                 -- payer tail -> { debt, ... }
	local claimsByKey = {}           -- death key -> claim
	local proofs = {}                -- validated claims waiting for the time of their validation: { at, claim }
	local refused = 0
	local function Close(bounty, status, at)
		bounty.status, bounty.closedAt = status, at
		if open[bounty.target] == bounty then open[bounty.target] = nil end
	end
	local function Expire(at)
		for _, bounty in pairs(open) do
			if bounty.ends and bounty.ends <= at then Close(bounty, "expired", bounty.ends) end
		end
	end
	local function Owe(claim)
		for _, debt in ipairs(claim.owed) do
			debts[debt.from] = debts[debt.from] or {}
			table.insert(debts[debt.from], debt)
		end
	end
	-- Whether a kill paid on a bounty paid each kill is less than ten
	-- minutes from a time.
	local function TooClose(bounty, t)
		if bounty.mode ~= "k" then return false end
		for _, other in ipairs(bounty.claims) do
			if other.counted and math.abs(other.t - t) < Bounty.EACH_GAP then return true end
		end
		return false
	end
	-- A claim proven (witnessed, validated, or with nothing at stake) takes
	-- one of its bounty's paid kills at the time of its proof (1.0.12): if
	-- one is left, and none was paid ten minutes from it on a bounty paid
	-- each kill. Else it comes too late and counts for nothing. The last
	-- paid kill fills the bounty, and what still waits on it is too late.
	local function Prove(claim, at)
		local bounty = claim.bounty
		if bounty.paidKills >= bounty.max or TooClose(bounty, claim.t) then
			claim.moot = true
			return
		end
		claim.counted = true
		if claim.level == "witnessed" or claim.level == "validated" then claim.dueAt = at end
		Owe(claim)
		bounty.paidKills = bounty.paidKills + 1
		if bounty.paidKills >= bounty.max then
			Close(bounty, "filled", at)
			for _, other in ipairs(bounty.claims) do
				if not other.counted then other.moot = true end
			end
		end
	end
	-- The validations whose time has come, in their order.
	local function ProveDue(at)
		while proofs[1] and proofs[1].at <= at do
			local item = table.remove(proofs, 1)
			if not item.claim.moot then Prove(item.claim, item.at) end
		end
	end
	for _, event in ipairs(events) do
		Expire(event.t)
		ProveDue(event.t)
		local record = event.record
		if event.death then
			local death = event.death
			local bounty = open[death.target]
			-- Only after the post; the poster's own kill on a bounty of his
			-- gold alone does nothing (1.0.11).
			if bounty and death.t >= bounty.posted and not PosterOwn(death, bounty) and not TooClose(bounty, death.t) then
				-- The shares the poster or a herald left it (1.0.12): all
				-- contested, the claim is.
				local kills, out = SharesLeft(death, bounty)
				local hunter
				for _, kill in ipairs(kills) do
					if (kill.how == "kb" or kill.how == "pet") and not hunter then hunter = kill.author end
				end
				local claim = {
					key = death.key, ctail = death.ctail, cseq = death.cseq, t = death.t, bounty = bounty,
					number = #bounty.claims + 1, hunter = hunter, pot = Copy(bounty.pot), beneficiaries = {}, out = out,
				}
				for _, kill in ipairs(kills) do
					claim.beneficiaries[#claim.beneficiaries + 1] = { tail = kill.author, how = kill.how, hunter = kill.author == hunter }
				end
				-- Nothing owed (a bounty for honour): nothing at stake, nobody
				-- is asked about it and no decision changes it (1.0.11).
				local level, witness, validatedAt = "free", nil, nil
				if #kills == 0 then
					level = "contested"
				else
					claim.hunterOrFirst = hunter or kills[1].author
					claim.owed = Owed(claim)
					if #claim.owed > 0 then level, witness, validatedAt = Judge(death, bounty, kills) end
				end
				if level ~= "contested" then
					claim.level, claim.witness = level, witness
					bounty.claims[#bounty.claims + 1] = claim
					claimsByKey[death.key] = claim
					if level == "validated" then
						-- Proven when it was validated: a claim proven before
						-- takes the bounty first.
						local at = math.max(validatedAt or death.t, death.t)
						if at <= death.t then
							Prove(claim, death.t)
						else
							proofs[#proofs + 1] = { at = at, claim = claim }
							table.sort(proofs, function(a, b) return a.at < b.at end)
						end
					elseif level ~= "alone" then
						Prove(claim, death.t)
					end
				end
			end
		elseif record.type == "O" then
			local bounty = open[record.ttail]
			if Late(debts, event.author, event.t) then
				refused = refused + 1
			elseif bounty and bounty.poster == event.author then
				-- Its poster says it again: changed, and its time starts again.
				bounty.copper, bounty.note, bounty.changed = record.copper, record.note, record.t
				bounty.pot[event.author] = record.copper > 0 and record.copper or nil
				if #bounty.claims == 0 then
					bounty.mode = record.mode
					bounty.max = record.mode == "k" and record.max or 1
				end
				bounty.days = record.days
				bounty.ends = record.days ~= 0 and (record.t + record.days * Bounty.DAY) or nil
				bounty.name = record.tname or bounty.name
				bounty.level = record.tlevel or bounty.level
				bounty.sex = record.tsex or bounty.sex
			elseif bounty then
				-- Another member on a target already priced: a share of the pot.
				bounty.pot[event.author] = record.copper > 0 and record.copper or nil
				bounty.changed = math.max(bounty.changed, record.t)
			else
				bounty = NewBounty(event.author, event.seq, record)
				bounties[bounty.id] = bounty
				open[bounty.target] = bounty
				list[#list + 1] = bounty
			end
		elseif record.type == "G" then
			local bounty = bounties[record.id]
			if bounty and bounty.status == "open" then
				if Late(debts, event.author, event.t) and record.copper > 0 then
					refused = refused + 1
				else
					bounty.pot[event.author] = record.copper > 0 and record.copper or nil
					bounty.changed = math.max(bounty.changed, record.t)
				end
			end
		elseif record.type == "U" then
			local bounty = bounties[record.id]
			if bounty and bounty.status == "open" and (event.author == bounty.poster or HeraldTail(event.author)) then
				local due = false
				for _, claim in ipairs(bounty.claims) do
					if claim.level == "witnessed" or claim.level == "validated" then due = true end
				end
				if not due then
					Close(bounty, "withdrawn", record.t)
					bounty.withdrawnBy = event.author
				end
			end
		elseif record.type == "Y" or record.type == "R" then
			local claim = claimsByKey[(deathsByKey[record.ctail .. "." .. record.cseq] or {}).key or ""]
			if claim and claim.bounty.id == record.id then
				local from = record.type == "Y" and event.author or record.fromtail
				local to = record.type == "Y" and record.totail or event.author
				for _, debt in ipairs(claim.owed) do
					if debt.from == from and debt.to == to then
						if record.type == "Y" then
							debt.paid = debt.paid + record.copper
							debt.paidAt = math.max(debt.paidAt or 0, record.t)
							debt.how = record.how
						else
							debt.received = debt.received + record.copper
						end
					end
				end
			end
		end
	end
	Expire(now)
	ProveDue(math.huge)
	-- A claim alone that still waits owes nothing yet: its debts read
	-- pending. One that came too late owes nothing at all.
	for _, bounty in ipairs(list) do
		for _, claim in ipairs(bounty.claims) do
			if not claim.counted and not claim.moot and claim.level == "alone" then Owe(claim) end
		end
	end
	-- The pages to ask again in a set order, whatever the hash order.
	table.sort(toConfirm, function(a, b)
		if a.tail ~= b.tail then return a.tail < b.tail end
		return a.page < b.page
	end)
	-- What waits for a second word, by the bounty it would count for: its
	-- id, or its target while it was open (1.0.12).
	for _, item in ipairs(waitingBy) do
		local bounty = bounties[item.key]
		if bounty then
			bounty.unsure = (bounty.unsure or 0) + 1
		else
			for _, other in ipairs(list) do
				if other.target == item.key and item.t >= other.posted and item.t <= (other.closedAt or math.huge) then
					other.unsure = (other.unsure or 0) + 1
				end
			end
		end
	end
	table.sort(list, function(a, b)
		if a.changed ~= b.changed then return a.changed > b.changed end
		return a.id < b.id
	end)
	-- The next bounty to run out of time: the state is worked out again then.
	local nextEnd
	for _, bounty in pairs(open) do
		if bounty.ends and (not nextEnd or bounty.ends < nextEnd) then nextEnd = bounty.ends end
	end
	-- And the next filled bounty to leave the "Filled" view (1.0.11): what
	-- shows it is told then (BountiesChanged). A debt that turns unpaid
	-- shows nowhere as such: every view treats it as owed.
	local wake = nextEnd
	for _, bounty in ipairs(list) do
		local leaves = bounty.status == "filled" and bounty.closedAt and bounty.closedAt + Bounty.FILLED_KEEP
		if leaves and leaves > now and (not wake or leaves < wake) then wake = leaves end
	end
	state = {
		at = now, bounties = bounties, open = open, list = list, debts = debts, claims = claimsByKey, deaths = deathsByKey, refused = refused,
		nextEnd = nextEnd, wake = wake, toConfirm = toConfirm,
	}
	dirty = false
	expiryToken = nil
	if wake then
		local token = {}
		expiryToken = token
		Util.After(math.max(1, wake - now + 1), "bounty-expiry", function()
			if expiryToken == token then Changed() end
		end)
	end
	return state
end

local function State()
	-- The Tests panel's demo stands in for the guild's bounties while it runs.
	if Bounty.demo then return Bounty.demo end
	local now = Now()
	-- A time a view changes at went by (a bounty ran out, a filled one left
	-- its view) with nothing written: whoever asks first works the state out
	-- again, and what shows the bounties is told. Told by the timer alone
	-- before 1.0.12, which a state worked out in between silenced: a view
	-- could keep the price of a bounty run out.
	local due = state and state.wake and now >= state.wake
	if dirty or not state or (state.nextEnd and now >= state.nextEnd) or due then
		Build()
		if due then Notify() end
	end
	return state
end

--------------------------------------------------------------------------------
-- The demo of the Tests panel: invented bounties in place of the guild's,
-- open, filled, alone, unpaid, each kill. Its buttons work on it alone:
-- nothing is written, nothing is sent. It ends when asked, when the board
-- closes, or at the next /reload.
--------------------------------------------------------------------------------

local DEMO_NAMES = { "Garance Morvel", "Tibal Rouillard", "Brom Ferrecuir" }

local function DemoClaim(bounty, t, people, level, number)
	local proven = level == "witnessed" or level == "validated"
	local claim = {
		key = "demo." .. bounty.id .. "." .. number, ctail = people[1].tail, cseq = number, t = t, bounty = bounty, number = number,
		level = level, hunter = people[1].tail, hunterOrFirst = people[1].tail, pot = Copy(bounty.pot), beneficiaries = {},
		dueAt = proven and t or nil, counted = proven or nil, demo = true,
	}
	for position, person in ipairs(people) do
		claim.beneficiaries[position] = { tail = person.tail, how = position == 1 and "kb" or "ast", hunter = position == 1 }
	end
	claim.owed = Owed(claim)
	bounty.claims[#bounty.claims + 1] = claim
	if proven then bounty.paidKills = bounty.paidKills + 1 end
	return claim
end

function Bounty.Demo(on)
	if not on then
		if Bounty.demo then
			Bounty.demo = nil
			Changed()
		end
		return nil
	end
	local now = Now()
	local me = Identity.me.tail or "0000-00000000"
	local members = {}
	for position, name in ipairs(DEMO_NAMES) do members[position] = { tail = ("0000-0000DE%02X"):format(position), name = name } end
	local function New(number, name, class, race, copper, mode, max, posted, poster)
		local bounty = {
			id = "demo." .. number, demo = true, poster = poster or me, target = ("0000-0000AA%02X"):format(number), name = name, class = class,
			race = race, level = 60, copper = copper, mode = mode, max = max or 1, days = 7, posted = posted, changed = posted,
			ends = posted + 7 * 86400, pot = { [poster or me] = copper }, status = "open", claims = {}, paidKills = 0,
		}
		return bounty
	end
	local open = New(1, "Grokmar Sangfroid", "WARRIOR", "Orc", 30 * 10000, "1", 1, now - 3600)
	open.pot[members[1].tail] = 10 * 10000
	local each = New(2, "Zulkesh Mortecendre", "ROGUE", "Troll", 5 * 10000, "k", 5, now - 2 * 86400, members[2].tail)
	DemoClaim(each, now - 86400, { members[1], members[3] }, "witnessed", 1)
	-- A kill alone fills nothing yet (1.0.12): the bounty stays open.
	local alone = New(3, "Vexa Cinderhorn", "HUNTER", "Tauren", 8 * 10000, "1", 1, now - 5 * 3600)
	DemoClaim(alone, now - 1800, { members[3] }, "alone", 1)
	local unpaid = New(4, "Thrag Ironhide", "ROGUE", "Orc", 12 * 10000, "1", 1, now - 4 * 86400)
	DemoClaim(unpaid, now - 3 * 86400, { members[2] }, "witnessed", 1)
	unpaid.status, unpaid.closedAt = "filled", now - 3 * 86400
	local list = { open, each, alone, unpaid }
	local bounties, opened, debts, claims = {}, {}, {}, {}
	for _, bounty in ipairs(list) do
		bounties[bounty.id] = bounty
		if bounty.status == "open" then opened[bounty.target] = bounty end
		for _, claim in ipairs(bounty.claims) do
			claims[claim.key] = claim
			for _, debt in ipairs(claim.owed) do
				debts[debt.from] = debts[debt.from] or {}
				table.insert(debts[debt.from], debt)
			end
		end
	end
	Bounty.demoNames = {}
	for _, member in ipairs(members) do Bounty.demoNames[member.tail] = member.name end
	Bounty.demo = { at = now, bounties = bounties, open = opened, list = list, debts = debts, claims = claims, refused = 0, demo = true }
	ns.Count("bounty.demo")
	Changed()
	return Bounty.demo
end

--------------------------------------------------------------------------------
-- What the board and the alerts read
--------------------------------------------------------------------------------

function Bounty.Get(id)
	return State().bounties[id]
end

-- The open bounty on a target, by its tail.
function Bounty.ForTarget(tail)
	return tail and State().open[tail] or nil
end

-- The open bounty on a target, by its "First Last" name, for what is seen
-- without a GUID.
function Bounty.ForName(name)
	local canon = Identity.Canon(name)
	if not canon then return nil end
	for _, bounty in pairs(State().open) do
		if Identity.Canon(bounty.name) == canon then return bounty end
	end
	return nil
end

-- Whether a character was ever a bounty's target: its deaths matter.
function Bounty.IsTarget(tail)
	State()
	return tail ~= nil and targets[tail] ~= nil
end

-- The whole pot of a bounty, in copper, and how many give to it.
function Bounty.Pot(bounty)
	local total, givers = 0, 0
	for _, copper in pairs(bounty.pot) do
		total = total + copper
		givers = givers + 1
	end
	return total, givers
end

-- The level of a bounty's target, as every view shows it (1.0.14): the
-- highest the guild noted of it, when the price was put or since, whoever
-- did. nil when nobody ever read one.
function Bounty.Level(bounty)
	return ns.Stats.EnemyLevel(bounty.target, bounty.level)
end

-- The bounties of a view: "open", "filled" (filled lately), or "all",
-- the latest changed first.
function Bounty.List(view)
	local now = Now()
	local list = {}
	for _, bounty in ipairs(State().list) do
		local keep
		if view == "open" then
			keep = bounty.status == "open"
		elseif view == "filled" then
			keep = bounty.status == "filled" and (bounty.closedAt or 0) > now - Bounty.FILLED_KEEP
				or (bounty.mode == "k" and (bounty.paidKills or 0) > 0 and bounty.status == "open")
		else
			keep = true
		end
		if keep then list[#list + 1] = bounty end
	end
	return list
end

-- What a debt stands at: "paid", "unpaid" (owed for two days), "owed", or
-- "pending" while its claim waits for a witness or a validation.
function Bounty.DebtStatus(debt, now)
	if type(debt) ~= "table" or type(debt.claim) ~= "table" then return nil end
	now = now or Now()
	if not debt.claim.dueAt then return "pending" end
	if debt.paid >= debt.copper then return "paid" end
	if debt.claim.dueAt < now - Bounty.UNPAID_AFTER then return "unpaid" end
	return "owed"
end

-- What a character owes, claim by claim, and what is owed to it.
function Bounty.Debts(tail)
	local owes, owed = {}, {}
	local s = State()
	for _, debt in ipairs(s.debts[tail] or {}) do owes[#owes + 1] = debt end
	for _, list in pairs(s.debts) do
		for _, debt in ipairs(list) do
			if debt.to == tail then owed[#owed + 1] = debt end
		end
	end
	return owes, owed
end

-- What waits for this account: debts to pay, claims to validate (for the
-- poster and the heralds), open bounties, for the tab's count.
function Bounty.Attention()
	local s = State()
	local toPay, toValidate = 0, 0
	local now = Now()
	for tail, list in pairs(s.debts) do
		if Bounty.Mine(tail) then
			for _, debt in ipairs(list) do
				local status = Bounty.DebtStatus(debt, now)
				if status == "owed" or status == "unpaid" then toPay = toPay + 1 end
			end
		end
	end
	for _, bounty in pairs(s.bounties) do
		for _, claim in ipairs(bounty.claims) do
			if Bounty.IsWaiting(claim) and Bounty.MayDecideClaim(claim) then toValidate = toValidate + 1 end
		end
	end
	return { toPay = toPay, toValidate = toValidate, open = #Bounty.List("open") }
end

-- Whether a claim alone still waits for a word (1.0.12): neither validated
-- nor contested, and not too late, a claim proven first having taken the
-- bounty.
function Bounty.IsWaiting(claim)
	return type(claim) == "table" and claim.level == "alone" and not claim.moot
end

-- What should make one doubt a claim alone: nobody else saw the death; its
-- hunter never had a witness on any claim; the target was green or grey
-- for the hunter. Keys of the strings DOUBT_*.
function Bounty.Doubts(claim)
	local doubts = { "DOUBT_NO_WITNESS" }
	local hunter = claim.hunterOrFirst
	local ever = false
	for _, bounty in pairs(State().bounties) do
		for _, other in ipairs(bounty.claims) do
			if other.hunterOrFirst == hunter and other.key ~= claim.key and (other.level == "witnessed" or other.level == "validated") then
				ever = true
			end
		end
	end
	if not ever then doubts[#doubts + 1] = "DOUBT_NEVER_WITNESSED" end
	local record = ns.Records.Get(GuidOf(claim.ctail), claim.cseq)
	if record and (record.vcon == "E" or record.vcon == "T") then doubts[#doubts + 1] = "DOUBT_LOW_TARGET" end
	return doubts
end

-- Whether the character played may withdraw a bounty, or decide a claim.
function Bounty.MayWithdraw(bounty)
	local me = Identity.me.tail
	if not me or bounty.status ~= "open" then return false end
	for _, claim in ipairs(bounty.claims) do
		if claim.level == "witnessed" or claim.level == "validated" then return false end
	end
	return me == bounty.poster or HeraldTail(me)
end

function Bounty.MayDecide(bounty)
	local me = Identity.me.tail
	return me ~= nil and (me == bounty.poster or HeraldTail(me))
end

-- Whether the character played may validate or contest this claim (1.0.11):
-- as MayDecide, but never on a kill that pays one of its own characters or
-- its player, and never on one with nothing at stake, which nobody is asked
-- about.
function Bounty.MayDecideClaim(claim)
	if type(claim) ~= "table" or claim.level == "free" or not Bounty.MayDecide(claim.bounty) then return false end
	local me = Identity.me.tail
	for _, person in ipairs(claim.beneficiaries or {}) do
		if Bounty.Mine(person.tail) or SamePlayer(person.tail, me) then return false end
	end
	return true
end

-- The claim as the journals say it now, for one taken earlier (a window, a
-- line drawn a while ago): the same death filling the same bounty, or nil
-- when it fills nothing any more. A journal or a profile come since may
-- have changed who it pays, how sure it is, or whether it counts at all.
function Bounty.Current(claim)
	if type(claim) ~= "table" or type(claim.bounty) ~= "table" then return nil end
	local s = State()
	local current = s.claims[claim.key]
	if not current and s.deaths and claim.ctail and claim.cseq then
		-- An earlier kill of the same death came in: the death has a new key.
		local death = s.deaths[claim.ctail .. "." .. claim.cseq]
		current = death and s.claims[death.key]
	end
	if not current or current.bounty.id ~= claim.bounty.id then return nil end
	return current
end

-- Whether a claim still asks this character's word, as its card does:
-- alone and waiting now, and the character's to decide.
function Bounty.Asks(claim)
	local current = Bounty.Current(claim)
	return current ~= nil and Bounty.IsWaiting(current) and Bounty.MayDecideClaim(current)
end

-- The journals of a claim's death, each with whether its share counts
-- (1.0.12): its beneficiaries, then the tails whose share was contested.
function Bounty.Shares(claim)
	local list = {}
	if type(claim) ~= "table" then return list end
	for _, person in ipairs(claim.beneficiaries or {}) do list[#list + 1] = { tail = person.tail, hunter = person.hunter, out = false } end
	for _, tail in ipairs(claim.out or {}) do list[#list + 1] = { tail = tail, out = true } end
	return list
end

-- Whether the character played may contest one share of a claim, or give it
-- back (1.0.12): as for the claim, on a death two journals hold at least;
-- never the last share left (that is the claim: Contest). Not in the demo,
-- whose claims are made once and never worked out again.
function Bounty.MayDecideShare(claim, tail)
	if type(claim) ~= "table" or claim.demo or not Bounty.MayDecideClaim(claim) then return false end
	local shares = Bounty.Shares(claim)
	if #shares < 2 then return false end
	for _, share in ipairs(shares) do
		if share.tail == tail then return share.out or #claim.beneficiaries > 1 end
	end
	return false
end

-- The pages whose lines wait for a second word (1.0.12), as the last state
-- worked out says them: { tail, page, by, seq }. Never works the state out.
function Bounty.ToConfirm()
	return state and state.toConfirm or {}
end

--------------------------------------------------------------------------------
-- Writing
--------------------------------------------------------------------------------

local function Append(record)
	if Bounty.demo then return nil, "demo" end
	if not Identity.InGuild() or not Identity.me.guid then return nil, "guild" end
	record.t = Now()
	-- The count the chain stands at; AppendOwn puts the previous record's.
	local char = ns.Db.Character(Identity.me.guid)
	record.lifeHK = record.lifeHK or char.lifeHK or 0
	local seq, text = Records.AppendOwn(record)
	if not seq then return nil, "write" end
	Note(Identity.me.guid, seq, Records.Decode(text))
	ns.Count("bounty.wrote." .. record.type)
	Changed()
	return seq
end

local function Copper(value)
	value = tonumber(value)
	if not value or value ~= value or value < 0 or value > MAX_GOLD then return nil end
	return math.floor(value)
end

-- Puts a price on a target's head, or changes the price the character put
-- on it, or gives to the pot when another member's bounty is open on it;
-- never when another character of this account or player put it: that
-- character changes it (1.0.11), from here it would be a share of the
-- whole price on top of it ("poster").
-- target: { tail, name, class, race, level, sex }. Returns the bounty's id
-- (nil while the journal holds the record back) or nothing and why.
function Bounty.Post(target, copper, days, mode, max, note)
	if type(target) ~= "table" or type(target.tail) ~= "string" or not target.tail:match("^%d+%-%x+$") then return nil, "target" end
	if Bounty.demo then
		-- The demo takes it in memory, nothing written.
		local id = "demo." .. (#Bounty.demo.list + 1)
		local bounty = {
			id = id, demo = true, poster = Identity.me.tail, target = target.tail, name = target.name, class = target.class, race = target.race,
			level = target.level, copper = tonumber(copper) or 0, mode = mode or "1", max = mode == "k" and max or 1, days = days, note = note,
			posted = Now(), changed = Now(), ends = days ~= 0 and (Now() + (days or 7) * Bounty.DAY) or nil,
			pot = { [Identity.me.tail] = (tonumber(copper) or 0) > 0 and tonumber(copper) or nil }, status = "open", claims = {}, paidKills = 0,
		}
		Bounty.demo.bounties[id] = bounty
		Bounty.demo.open[target.tail] = bounty
		table.insert(Bounty.demo.list, 1, bounty)
		Changed()
		return id
	end
	if target.tail == Identity.me.tail then return nil, "target" end
	copper = Copper(copper)
	if not copper then return nil, "copper" end
	if not Records.BOUNTY_DAYS[days] then return nil, "days" end
	if mode ~= "1" and mode ~= "k" then return nil, "mode" end
	if mode == "k" and not Records.BOUNTY_MAX[max] then return nil, "max" end
	local open = Bounty.ForTarget(target.tail)
	local me = Identity.me.tail
	if open and open.poster ~= me then
		if Bounty.Mine(open.poster) or SamePlayer(open.poster, me) then return nil, "poster" end
		local ok, why = Bounty.Share(open.id, copper)
		if not ok then return nil, why end
		return open.id
	end
	local seq, why = Append({
		type = "O", ttail = target.tail, tname = target.name, tclass = target.class, trace = target.race,
		tlevel = ns.Stats.EnemyLevel(target.tail, target.level), tsex = Identity.Sex(target.sex),
		copper = copper, days = days, mode = mode, max = mode == "k" and max or nil, note = note,
	})
	if not seq then return nil, why end
	if open then return open.id end
	return Bounty.IdOf(Identity.me.tail, seq)
end

-- Gives to a bounty's pot, or changes or takes back (0) the share given.
function Bounty.Share(id, copper)
	local bounty = Bounty.Get(id)
	if not bounty or bounty.status ~= "open" then return nil, "closed" end
	copper = Copper(copper)
	if not copper then return nil, "copper" end
	if bounty.demo then
		bounty.pot[Identity.me.tail] = copper > 0 and copper or nil
		Changed()
		return true
	end
	local seq, why = Append({ type = "G", id = id, copper = copper })
	return seq ~= nil, why
end

function Bounty.Withdraw(id)
	local bounty = Bounty.Get(id)
	if not bounty or not Bounty.MayWithdraw(bounty) then return nil, "right" end
	if bounty.demo then
		bounty.status, bounty.closedAt = "withdrawn", Now()
		Bounty.demo.open[bounty.target] = nil
		Changed()
		return true
	end
	local seq, why = Append({ type = "U", id = id })
	return seq ~= nil, why
end

-- Validates (v) or contests (x) a claim, as it stands when the button is
-- clicked, not as it was when its window or its line was drawn (1.0.11).
function Bounty.Decide(claim, decision)
	if decision ~= "v" and decision ~= "x" then return nil, "decision" end
	claim = Bounty.Current(claim)
	if not claim or not Bounty.MayDecideClaim(claim) then return nil, "right" end
	if claim.demo then
		claim.level = decision == "v" and "validated" or "contested"
		claim.dueAt = decision == "v" and Now() or nil
		-- Validated, it fills its bounty in the demo as in the guild (1.0.12).
		local bounty = claim.bounty
		if decision == "v" and not claim.counted then
			claim.counted = true
			bounty.paidKills = (bounty.paidKills or 0) + 1
			if bounty.paidKills >= (bounty.max or 1) and bounty.status == "open" then
				bounty.status, bounty.closedAt = "filled", Now()
				if Bounty.demo and Bounty.demo.open[bounty.target] == bounty then Bounty.demo.open[bounty.target] = nil end
			end
		end
		Changed()
		return true
	end
	local seq, why = Append({ type = "V", id = claim.bounty.id, ctail = claim.ctail, cseq = claim.cseq, v = decision })
	return seq ~= nil, why
end

-- Contests (x) or gives back (v) the share of one of a claim's journals
-- (1.0.12), as the claim stands when the button is clicked.
function Bounty.DecideShare(claim, tail, decision)
	if decision ~= "v" and decision ~= "x" then return nil, "decision" end
	claim = Bounty.Current(claim)
	if not claim or type(tail) ~= "string" or not Bounty.MayDecideShare(claim, tail) then return nil, "right" end
	if claim.demo then return nil, "demo" end
	local seq, why = Append({ type = "S", id = claim.bounty.id, ctail = claim.ctail, cseq = claim.cseq, ptail = tail, v = decision })
	return seq ~= nil, why
end

-- A target ever priced seen dying close by, without having hit it. Its
-- bounty may read filled already: the killer's journal can come in first.
function Bounty.Witness(tail, mapID, x, y)
	State()
	if not tail or not targets[tail] then return nil, "target" end
	local seq, why = Append({ type = "W", ttail = tail, mapID = mapID, x = x, y = y })
	return seq ~= nil, why
end

-- Gold sent for a debt (how: m mail, t trade), and gold that came in.
function Bounty.Paid(debt, copper, how)
	copper = Copper(copper)
	if not debt or not copper or copper < 1 or (how ~= "m" and how ~= "t") then return nil, "paid" end
	if debt.from ~= Identity.me.tail then return nil, "right" end
	local claim = debt.claim
	if claim.demo then
		debt.paid = debt.paid + copper
		Changed()
		return true
	end
	local seq, why = Append({ type = "Y", id = claim.bounty.id, ctail = claim.ctail, cseq = claim.cseq, totail = debt.to, copper = copper, how = how })
	return seq ~= nil, why
end

function Bounty.Received(debt, copper)
	copper = Copper(copper)
	if not debt or not copper or copper < 1 then return nil, "received" end
	if debt.to ~= Identity.me.tail then return nil, "right" end
	local claim = debt.claim
	local seq, why = Append({ type = "R", id = claim.bounty.id, ctail = claim.ctail, cseq = claim.cseq, fromtail = debt.from, copper = copper })
	return seq ~= nil, why
end

--------------------------------------------------------------------------------
-- News for this account: a bounty posted, a claim it shares, a target of
-- its own taken. Each told once, kept in the saved data; the first time
-- the addon runs, everything already there counts as told.
--------------------------------------------------------------------------------

local function Told()
	local db = ns.db
	if type(db.bounties) ~= "table" then db.bounties = {} end
	local store = db.bounties
	if type(store.told) ~= "table" then store.told = {} end
	if type(store.follow) ~= "table" then store.follow = {} end
	return store
end

-- Whether this account follows a bounty: as set in its detail, else yes for
-- a bounty it posted or gives to.
function Bounty.Follows(bounty)
	local store = Told()
	local set = store.follow[bounty.id]
	if set ~= nil then return set == true end
	if not ns.Prefs.Get("followMine") then return false end
	if Bounty.Mine(bounty.poster) then return true end
	for tail in pairs(bounty.pot) do
		if Bounty.Mine(tail) then return true end
	end
	return false
end

function Bounty.SetFollow(bounty, on)
	Told().follow[bounty.id] = on and true or false
	Changed()
end

local function Tell()
	local s = State()
	local store = Told()
	local told = store.told
	local now = Now()
	-- What happened before this account first looked is history, not news:
	-- a member who just joined is not told of every bounty the guild had.
	store.started = store.started or now
	local since = store.started
	for _, bounty in ipairs(s.list) do
		local key = "b:" .. bounty.id
		if not told[key] then
			told[key] = now
			if bounty.posted >= since and now - bounty.posted < Bounty.TOLD_MAX_AGE then ns.Fire("BountyFeed", "posted", bounty) end
			if bounty.status == "open" and bounty.posted >= since and now - bounty.posted < Bounty.TOLD_MAX_AGE
				and not Bounty.Mine(bounty.poster) then
				ns.Fire("BountyPosted", bounty)
			end
		end
		for _, claim in ipairs(bounty.claims) do
			local ckey = "c:" .. claim.key
			local fresh = claim.t >= since and now - claim.t < Bounty.TOLD_MAX_AGE
			local wkey = "w:" .. claim.key
			if not told[ckey] then
				told[ckey] = now
				-- A claim a kill proven first beat is no news (1.0.12): before,
				-- such a death made no claim at all. One alone waits for a word:
				-- the feed says so, and that it filled once it is proven.
				if fresh and not claim.moot then
					if Bounty.IsWaiting(claim) then
						told[wkey] = now
						ns.Fire("BountyFeed", "alone", claim)
					else
						ns.Fire("BountyFeed", "filled", claim)
					end
					local mine
					for _, person in ipairs(claim.beneficiaries) do
						if Bounty.Mine(person.tail) then mine = person end
					end
					-- The poster and every giver hear of each death that fills it.
					local funded = Bounty.Mine(bounty.poster)
					for tail in pairs(claim.pot) do
						if Bounty.Mine(tail) then funded = true end
					end
					if mine then
						ns.Fire("BountyKill", claim, mine)
					elseif funded then
						ns.Fire("BountyTargetDown", claim)
					end
				end
			elseif told[wkey] and claim.counted then
				-- Heard while it waited, proven since: now it fills.
				told[wkey] = nil
				if fresh then ns.Fire("BountyFeed", "filled", claim) end
			end
			-- A claim alone, for its poster and the heralds not paid by it: a
			-- window that says what should make one doubt, to validate or
			-- contest. As soon as it is alone (1.0.11): when first heard, or
			-- later, when a journal or a profile come since makes it so (heard
			-- free or witnessed first). Once while it stays alone; again if it
			-- is alone again after it was not. None when nothing is at stake.
			local akey = "a:" .. claim.key
			if not Bounty.IsWaiting(claim) then
				told[akey] = nil
			elseif not told[akey] and fresh and Bounty.MayDecideClaim(claim) then
				told[akey] = now
				ns.Fire("ClaimToValidate", { claim = claim, doubts = Bounty.Doubts(claim) })
			end
		end
	end
	-- Old marks go: a month is plenty.
	for key, at in pairs(told) do
		if type(at) ~= "number" or at < now - 30 * DAY then told[key] = nil end
	end
end

ns.Hook("BountiesChanged", function()
	if ns.db and Identity.RosterKnown() and not waiting then Tell() end
end)

-- After login the bounties wait for the journals' aggregates, made a slice
-- at a time (Stats): their packed pages are unpacked by then, and the first
-- index of the bounties costs a few milliseconds instead of a long frame.
-- What asks for the bounties meanwhile has them made at once.
function Bounty.Waiting()
	return waiting
end

local function Ready()
	if not waiting then return end
	waiting = false
	-- Indexed already (asked for meanwhile): the pages held for it can go.
	if indexed then Records.ReleasePages() end
	Changed()
	ns.Fire("BountiesReady")
end

ns.Hook("StatsWarmed", Ready)

--------------------------------------------------------------------------------
-- Wiring
--------------------------------------------------------------------------------

ns.Hook("RecordAdded", function(guid, seq, _, record)
	if Note(guid, seq, record) then Changed() end
	if NoteKill(guid, seq, record) then Changed() end
end)

ns.Hook("RecordStored", function(guid, seq, record, _, replaced)
	-- A line replaced by its author's copy may be anything now.
	if replaced and indexed then
		IndexLine(guid, seq)
		Changed()
		return
	end
	if Note(guid, seq, record) then Changed() end
	if NoteKill(guid, seq, record) then Changed() end
end)

-- The lines touched are read (a page, a purge), none when only the marks
-- changed (Waits reads them); the whole journal when nothing says which
-- (a repair of our own).
ns.Hook("JournalChanged", function(guid, seqs, how)
	if indexed and type(seqs) == "table" then
		for _, seq in ipairs(seqs) do IndexLine(guid, seq) end
	elseif indexed and how ~= "marks" then
		IndexAuthor(guid)
		IndexKills(guid)
	end
	Changed()
end)

-- Lines held on a relayer's word said again by their author or a second
-- holder (1.0.12): they count now.
ns.Hook("SureChanged", Changed)
ns.Hook("RosterUpdated", Changed)
-- A profile says which player a character is: who pays whom, the poster's
-- own kill and who may decide all read it, and the names shown.
ns.Hook("ProfileChanged", Changed)
ns.Hook("GuildChanged", function()
	indexed = false
	Changed()
end)

ns.Hook("Login", function()
	indexed = false
	dirty = true
	waiting = true
	-- Once the roster says who the members are, what came in meanwhile is
	-- told; by then at the latest, waiting or not.
	Util.After(15, "bounty-login", function()
		Ready()
		Changed()
	end)
end)

ns.Hook("Debug", function()
	local s = State()
	local open, claims = 0, 0
	for _, bounty in pairs(s.bounties) do
		if bounty.status == "open" then open = open + 1 end
		claims = claims + #bounty.claims
	end
	local attention = Bounty.Attention()
	ns.Print(("bounties: %d known, %d open, %d claims, %d refused; to pay %d, to validate %d"):format(#s.list, open, claims, s.refused,
		attention.toPay, attention.toValidate))
end)
