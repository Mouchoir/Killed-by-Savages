local _, ns = ...

--------------------------------------------------------------------------------
-- Bounties
--
-- Any member puts a price on an enemy player's head; the members who kill it
-- share the prize. Everything is a line of its author's journal (Records: O1
-- U1 G1 V1 W1 Y1 R1), carried by the sync that carries the kills: there is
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
-- two journals hold the death, or a member wrote it as a witness, alone
-- otherwise; the poster or a herald validates or contests it, a herald
-- over the poster, the latest herald over another. Gold is owed from a
-- witnessed or validated claim; a contested one fills nothing. A bounty
-- paid each kill is filled again by each death ten minutes after the last,
-- up to its number of kills.
--
-- Each giver pays each beneficiary an equal part of its share of the pot;
-- what a division leaves goes to the hunter. Nobody pays itself, nor
-- another character of its own player.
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
local MAX_GOLD = Records.MAX_COPPER

local index = {}                  -- guid -> { [seq] = record }, every bounty record of the journals held
local indexed = false
local dirty = true
local state                       -- what the journals say, worked out (see Build)
local targets = {}                -- tail -> true, every target ever priced: their kills matter
local changeDue = false
local expiryToken                 -- the timer due when the next open bounty runs out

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

-- The player behind a character, when its profile says it.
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
	if record.type == "O" and record.ttail then targets[record.ttail] = true end
	return true
end

local function IndexAuthor(guid)
	index[guid] = nil
	Records.Each(guid, function(record, _, seq) Note(guid, seq, record) end)
end

local function IndexAll()
	index, targets = {}, {}
	for guid in pairs(ns.db.authors) do IndexAuthor(guid) end
	indexed = true
end

local function Changed()
	dirty = true
	if changeDue then return end
	changeDue = true
	Util.After(0.5, "bounty-changed", function()
		changeDue = false
		ns.Fire("BountiesChanged")
	end)
end

--------------------------------------------------------------------------------
-- Working the state out
--------------------------------------------------------------------------------

-- The deaths of priced targets the guild's journals hold, in the open world:
-- kills of one target this close together are one death, held by every
-- journal that has one of them.
local function Deaths(scope)
	local byTarget = {}
	if next(targets) == nil then return {} end
	for guid in pairs(scope) do
		local agg = ns.Stats.AuthorAggregate(guid)
		for _, item in ipairs(agg.kills) do
			local record = item.record
			local tail = record.vtail
			if tail and targets[tail] and record.bucket == "w" and record.how ~= "bg" and not record.backfill then
				local list = byTarget[tail]
				if not list then
					list = {}
					byTarget[tail] = list
				end
				list[#list + 1] = { author = Util.Tail(guid), seq = item.seq, t = record.t, how = record.how, record = record }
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

-- Whether a payer has owed gold for longer than the guild accepts, at a time.
local function Late(debts, tail, at)
	for _, debt in ipairs(debts[tail] or {}) do
		local due = debt.claim.dueAt
		if due and due < at - Bounty.REFUSED_AFTER and debt.paid < debt.copper then return true end
	end
	return false
end

local function Build()
	if not indexed then IndexAll() end
	local now = Now()
	local scope = Records.Scope()
	local events, decisions, witnesses = {}, {}, {}
	for guid, list in pairs(index) do
		if scope[guid] then
			local author = Util.Tail(guid)
			for seq, record in pairs(list) do
				if type(record.t) == "number" then
					local event = { author = author, seq = seq, t = record.t, record = record }
					if record.type == "V" then
						decisions[#decisions + 1] = event
					elseif record.type == "W" then
						witnesses[#witnesses + 1] = event
					end
					events[#events + 1] = event
				end
			end
		end
	end
	-- The deaths, and how sure each one is.
	local deaths = Deaths(scope)
	local deathsByKey = {}
	for _, death in ipairs(deaths) do
		for key in pairs(death.keys) do deathsByKey[key] = death end
		death.witnessed = #death.kills >= 2
		if not death.witnessed then
			for _, witness in ipairs(witnesses) do
				local record = witness.record
				if record.ttail == death.target and math.abs(record.t - death.t) <= Bounty.WITNESS_WINDOW and not death.by[witness.author] then
					death.witnessed = true
					death.witness = witness.author
					break
				end
			end
		end
	end
	-- Decisions: by the poster of the bounty they name, or a herald. A
	-- herald's beats the poster's; the latest of each kind wins.
	table.sort(decisions, function(a, b)
		if a.t ~= b.t then return a.t < b.t end
		if a.author ~= b.author then return a.author < b.author end
		return a.seq < b.seq
	end)
	for _, event in ipairs(decisions) do
		local record = event.record
		local death = ClaimKey(deathsByKey, record.ctail, record.cseq)
		local poster = SplitId(record.id)
		if death then
			local herald = HeraldTail(event.author)
			if herald then
				death.heraldDecision, death.heraldBy, death.heraldAt = record.v, event.author, event.t
			elseif event.author == poster then
				death.posterDecision, death.posterAt = record.v, event.t
			end
		end
	end
	for _, death in ipairs(deaths) do
		local decision = death.heraldDecision or death.posterDecision
		if decision == "x" then
			death.level = "contested"
		elseif decision == "v" then
			death.level = "validated"
			death.validatedAt = death.heraldDecision and death.heraldAt or death.posterAt
		elseif death.witnessed then
			death.level = "witnessed"
		else
			death.level = "alone"
		end
		events[#events + 1] = { t = death.t, death = death, order = 1 }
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
	for _, event in ipairs(events) do
		Expire(event.t)
		local record = event.record
		if event.death then
			local death = event.death
			local bounty = open[death.target]
			if bounty and death.t >= bounty.posted and death.level ~= "contested" then
				local last = bounty.claims[#bounty.claims]
				if bounty.mode ~= "k" or not last or death.t - last.t >= Bounty.EACH_GAP then
					local claim = {
						key = death.key, ctail = death.ctail, cseq = death.cseq, t = death.t, bounty = bounty,
						number = #bounty.claims + 1, level = death.level, hunter = death.hunter, witness = death.witness,
						pot = Copy(bounty.pot), beneficiaries = {},
					}
					for _, kill in ipairs(death.kills) do
						claim.beneficiaries[#claim.beneficiaries + 1] = { tail = kill.author, how = kill.how, hunter = kill.author == death.hunter }
					end
					claim.hunterOrFirst = death.hunter or death.kills[1].author
					if claim.level == "witnessed" then
						claim.dueAt = death.t
					elseif claim.level == "validated" then
						claim.dueAt = death.validatedAt or death.t
					end
					claim.owed = Owed(claim)
					for _, debt in ipairs(claim.owed) do
						debts[debt.from] = debts[debt.from] or {}
						table.insert(debts[debt.from], debt)
					end
					bounty.claims[#bounty.claims + 1] = claim
					claimsByKey[death.key] = claim
					bounty.paidKills = #bounty.claims
					if bounty.mode ~= "k" or bounty.paidKills >= bounty.max then Close(bounty, "filled", death.t) end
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
	table.sort(list, function(a, b)
		if a.changed ~= b.changed then return a.changed > b.changed end
		return a.id < b.id
	end)
	-- The next bounty to run out of time: the state is worked out again then.
	local nextEnd
	for _, bounty in pairs(open) do
		if bounty.ends and (not nextEnd or bounty.ends < nextEnd) then nextEnd = bounty.ends end
	end
	state = { at = now, bounties = bounties, open = open, list = list, debts = debts, claims = claimsByKey, refused = refused, nextEnd = nextEnd }
	dirty = false
	if nextEnd then
		local token = {}
		expiryToken = token
		Util.After(math.max(1, nextEnd - now + 1), "bounty-expiry", function()
			if expiryToken == token then Changed() end
		end)
	end
	return state
end

local function State()
	-- The Tests panel's demo stands in for the guild's bounties while it runs.
	if Bounty.demo then return Bounty.demo end
	if dirty or not state or (state.nextEnd and Now() >= state.nextEnd) then Build() end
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
	local claim = {
		key = "demo." .. bounty.id .. "." .. number, ctail = people[1].tail, cseq = number, t = t, bounty = bounty, number = number,
		level = level, hunter = people[1].tail, hunterOrFirst = people[1].tail, pot = Copy(bounty.pot), beneficiaries = {},
		dueAt = (level == "witnessed" or level == "validated") and t or nil, demo = true,
	}
	for position, person in ipairs(people) do
		claim.beneficiaries[position] = { tail = person.tail, how = position == 1 and "kb" or "ast", hunter = position == 1 }
	end
	claim.owed = Owed(claim)
	bounty.claims[#bounty.claims + 1] = claim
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
	local alone = New(3, "Vexa Cinderhorn", "HUNTER", "Tauren", 8 * 10000, "1", 1, now - 5 * 3600)
	DemoClaim(alone, now - 1800, { members[3] }, "alone", 1)
	alone.status, alone.closedAt = "filled", now - 1800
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
	return tail ~= nil and targets[tail] == true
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
				or (bounty.mode == "k" and #bounty.claims > 0 and bounty.status == "open")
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
	local me = Identity.me.tail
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
	local herald = me and HeraldTail(me)
	for _, bounty in pairs(s.bounties) do
		if herald or Bounty.Mine(bounty.poster) then
			for _, claim in ipairs(bounty.claims) do
				if claim.level == "alone" then toValidate = toValidate + 1 end
			end
		end
	end
	return { toPay = toPay, toValidate = toValidate, open = #Bounty.List("open") }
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
-- on it, or gives to the pot when another member's bounty is open on it.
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
	if open and open.poster ~= Identity.me.tail then
		local ok, why = Bounty.Share(open.id, copper)
		if not ok then return nil, why end
		return open.id
	end
	local seq, why = Append({
		type = "O", ttail = target.tail, tname = target.name, tclass = target.class, trace = target.race,
		tlevel = type(target.level) == "number" and target.level >= 1 and target.level or nil, tsex = Identity.Sex(target.sex),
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

-- Validates (v) or contests (x) a claim.
function Bounty.Decide(claim, decision)
	if decision ~= "v" and decision ~= "x" then return nil, "decision" end
	if not claim or not Bounty.MayDecide(claim.bounty) then return nil, "right" end
	if claim.demo then
		claim.level = decision == "v" and "validated" or "contested"
		claim.dueAt = decision == "v" and Now() or nil
		Changed()
		return true
	end
	local seq, why = Append({ type = "V", id = claim.bounty.id, ctail = claim.ctail, cseq = claim.cseq, v = decision })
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
			if not told[ckey] then
				told[ckey] = now
				if claim.t >= since and now - claim.t < Bounty.TOLD_MAX_AGE then ns.Fire("BountyFeed", "filled", claim) end
				if claim.t >= since and now - claim.t < Bounty.TOLD_MAX_AGE then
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
					-- A claim alone, for its poster and the heralds: a window
					-- that says what should make one doubt, to validate or contest.
					if claim.level == "alone" and not mine and Bounty.MayDecide(bounty) then
						ns.Fire("ClaimToValidate", { claim = claim, doubts = Bounty.Doubts(claim) })
					end
				end
			end
		end
	end
	-- Old marks go: a month is plenty.
	for key, at in pairs(told) do
		if type(at) ~= "number" or at < now - 30 * DAY then told[key] = nil end
	end
end

ns.Hook("BountiesChanged", function()
	if ns.db and Identity.RosterKnown() then Tell() end
end)

--------------------------------------------------------------------------------
-- Wiring
--------------------------------------------------------------------------------

ns.Hook("RecordAdded", function(guid, seq, _, record)
	if Note(guid, seq, record) then Changed() end
	if record and record.type == "K" and record.vtail and targets[record.vtail] then Changed() end
end)

ns.Hook("RecordStored", function(guid, seq, record)
	if Note(guid, seq, record) then Changed() end
	if record and record.type == "K" and record.vtail and targets[record.vtail] then Changed() end
end)

ns.Hook("JournalChanged", function(guid)
	if indexed then IndexAuthor(guid) end
	Changed()
end)

ns.Hook("RosterUpdated", Changed)
ns.Hook("GuildChanged", function()
	indexed = false
	Changed()
end)

ns.Hook("Login", function()
	indexed = false
	dirty = true
	-- Once the roster says who the members are, what came in meanwhile is told.
	Util.After(15, "bounty-login", Changed)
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
