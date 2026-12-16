local _, ns = ...

-- luacheck: read globals GetCursorPosition

--------------------------------------------------------------------------------
-- The alerts
--
-- When and where the animations show (spec: dist/design/ui/animations/
-- animations.md, "Les règles communes"). Four families, each in a place of
-- its own that the player moves and resizes (the placing mode):
--
--   the centre banner  one at a time, by priority: a head taken, the nemesis,
--                      a spree, the podium, my target fallen, the favourite
--                      prey, a kill; 0.3 s between two; at most 3 waiting,
--                      the least important dropped (the kill feed keeps
--                      everything). Kills within 2 s make one banner; in a
--                      group of 6 or more only killing blows have one.
--   the top band       a head in sight (8 s, the protected Cibler button),
--                      spotted by a member, in my zone (6 s): one at a time,
--                      the more urgent first.
--   the windows        camped, a join request, the nameplates question: they
--                      wait for the end of a fight.
--   the claim card     a claim to validate, for its poster and the heralds
--                      (1.0.12): small, in the bottom right corner, under the
--                      game's frames; one at a time, never during a fight
--                      (hidden as one starts, back after it).
--
-- Plus a small card on the side for another member's kill (off by default),
-- the claw above a bounty target's nameplate, and the stamp of a bounty kill
-- with its screenshot, taken out of combat.
--
-- No animation in an instance or a battleground: the identity of enemies is
-- hidden there. Banners pass during a fight unless the option says no. Every
-- step of a queue runs on a timer, never only on an animation's end, so no
-- stuck animation ever holds the queue. A protected button (Cibler, Inviter)
-- is a frame of its own over its alert, set up out of combat only, from a
-- name checked to letters, spaces, apostrophes and hyphens; a fight can
-- neither hide nor move it, so its alert stays until the fight ends.
--
-- Tests (the Essais tab, /kbs essai): each plays a moment with made-up names
-- and numbers, marked "Essai", even when its animation is off; nothing is
-- written to a journal or sent to the guild. Three go through the real game:
-- the real target, a real screenshot, the real mailbox.
--------------------------------------------------------------------------------

local Util = ns.Util
local Identity = ns.Identity
local Prefs = ns.Prefs
local L = ns.L
local Get, Now = Util.Get, Util.Now

local Alerts = ns.Alerts or {}
ns.Alerts = Alerts

Alerts.GAP = 0.3                -- between two banners, two bands, two windows
Alerts.WAITING = 3              -- banners waiting, at most
Alerts.MERGE = 2                -- kills this close make one banner
Alerts.MERGE_KEEP = 1.8         -- a kill merged into the banner shown keeps it this long more
Alerts.RAID = 6                 -- a group this big: only killing blows have a banner
Alerts.FADE = 0.45
Alerts.FADES = { kill = 0.5 }
Alerts.SHOWN = {                -- seconds in full view, before the fade
	kill = 2.3, spree = 2.8, nemesis = 2.8, prey = 2.8, podiumUp = 2.6, podiumDown = 2.6, bountyWon = 3, targetFallen = 2.8,
	stamp = 1.5,
}
Alerts.SHOT_AT = 0.5            -- the screenshot, this long into the stamp
Alerts.STAMP_LIFE = 3600        -- a stamp waits this long for the end of a fight, at most
Alerts.SHOTS_KEPT = 200
Alerts.PRIORITY = { stamp = 8, bountyWon = 7, nemesis = 6, spree = 5, podiumUp = 4, podiumDown = 4, targetFallen = 3, prey = 2, kill = 1 }
Alerts.BAND_PRIORITY = { near = 3, seen = 2, zone = 1 }
Alerts.BAND_SHOWN = { near = 8, seen = 8, zone = 6 }
Alerts.BAND_FADE = 0.4          -- a band fades out this long as it goes
Alerts.BAND_WAIT = 30           -- a band waits this long at most
Alerts.BAND_WAIT_NEAR = 10      -- a head in sight, this long
Alerts.WINDOW_PRIORITY = { join = 4, camp = 2, plates = 1 }
Alerts.WINDOWS_WAITING = 5
Alerts.CLAIMS_WAITING = 5
Alerts.JOIN_LIFE = 60
Alerts.SIDE_SHOWN = 4
Alerts.SIDE_MAX = 3
Alerts.CLAW_LIFE = 3            -- the claw on a plate, unless the watch says it again
Alerts.TEST_TARGET_LIFE = 60
Alerts.SCALE_MIN, Alerts.SCALE_MAX, Alerts.SCALE_STEP = 0.5, 2, 0.05
Alerts.FAMILIES = { "banner", "band", "window", "claim" }

-- The settings each kind of alert follows (ns.Prefs; off when one says no).
-- Keys Prefs does not know read as on: a switch of its own for each moment
-- may come to the Options later.
Alerts.SETTINGS = {
	kill = { "animOwn", "animKill" }, spree = { "animOwn", "animSpree" }, nemesis = { "animOwn", "animNemesis" },
	prey = { "animOwn", "animPrey" }, podiumUp = { "animOwn", "animPodium" }, podiumDown = { "animOwn", "animPodium" },
	bountyWon = { "animOwn", "animBountyWon" }, targetFallen = { "animOwn", "animTargetFallen" },
	near = { "animBountyNear" }, seen = { "animBountySeen" }, zone = { "animBountyZone" }, guildKill = { "animGuild" },
}

-- One game sound per animation, the first the client knows.
Alerts.SOUNDS = {
	kill = { "UI_PERSONAL_LOOT_BANNER", "IG_QUEST_LIST_COMPLETE" },
	spree = { "UI_EPICLOOT_TOAST", "RAID_WARNING" },
	nemesis = { "UI_LEGENDARY_LOOT_TOAST", "UI_EPICLOOT_TOAST" },
	prey = { "UI_EPICLOOT_TOAST", "IG_QUEST_LIST_COMPLETE" },
	podiumUp = { "UI_WORLDQUEST_COMPLETE", "LFG_REWARDS" },
	podiumDown = { "IG_QUEST_LOG_ABANDON_QUEST", "IG_MAINMENU_CLOSE" },
	bountyWon = { "LOOT_WINDOW_COIN_SOUND", "UI_LEGENDARY_LOOT_TOAST" },
	targetFallen = { "LOOT_WINDOW_COIN_SOUND", "IG_QUEST_LIST_COMPLETE" },
	near = { "RAID_WARNING", "READY_CHECK" },
	seen = { "MAP_PING", "TELL_MESSAGE" },
	zone = { "MAP_PING", "TELL_MESSAGE" },
	camp = { "UI_RAID_BOSS_WHISPER_WARNING", "RAID_WARNING" },
	join = { "IG_PLAYER_INVITE", "TELL_MESSAGE" },
	plates = { "IG_MAINMENU_OPEN" },
	claim = { "IG_MAINMENU_OPEN" },
	guildKill = { "MAP_PING" },
}

local function Views()
	return ns.AlertViews
end

local function Clock()
	return Util.Clock()
end

local function InCombat()
	return Get(InCombatLockdown) == true
end

local function InWorld()
	return Util.Bucket() == "world"
end

local sequence = 0
local function NextSeq()
	sequence = sequence + 1
	return sequence
end

local function Clamp(value, low, high)
	return math.max(low, math.min(high, value))
end

local placing = false

function Alerts.Enabled(kind)
	for _, key in ipairs(Alerts.SETTINGS[kind] or {}) do
		if Prefs.Get(key) == false then return false end
	end
	return true
end

-- The kind's game sound, when sounds are on. Returns the sound's name.
function Alerts.Sound(kind)
	if Prefs.Get("animSounds") == false then return nil end
	local kit = type(SOUNDKIT) == "table" and SOUNDKIT or nil
	if not kit or not Util.Fn(PlaySound) then return nil end
	for _, name in ipairs(Alerts.SOUNDS[kind] or {}) do
		local id = kit[name]
		if type(id) == "number" then
			pcall(PlaySound, id)
			Alerts.lastSound = name
			return name
		end
	end
	return nil
end

-- A name fit for a macro: letters (Latin, accents included, and Cyrillic
-- since 1.0.10), single spaces, apostrophes and hyphens, nothing else; nil
-- for anything else.
function Alerts.SafeName(name)
	if type(name) ~= "string" or Util.IsSecret(name) or name == "" or #name > 48 then return nil end
	local index, length = 1, #name
	while index <= length do
		local byte = name:byte(index)
		if (byte >= 65 and byte <= 90) or (byte >= 97 and byte <= 122) or byte == 32 or byte == 39 or byte == 45 then
			index = index + 1
		elseif byte == 195 or byte == 196 or byte == 197 then
			local next = name:byte(index + 1)
			-- U+00C0 to U+017F, the multiplication and division signs excepted
			if not next or next < 128 or next > 191 or (byte == 195 and (next == 151 or next == 183)) then return nil end
			index = index + 2
		elseif byte >= 208 and byte <= 211 then
			-- Cyrillic, U+0400 to U+04FF
			local next = name:byte(index + 1)
			if not next or next < 128 or next > 191 then return nil end
			index = index + 2
		else
			return nil
		end
	end
	if name:find("^[ '%-]") or name:find("[ '%-]$") or name:find("  ", 1, true) then return nil end
	return name
end

-- The name of a member by its tail, as the board writes it.
local function NameOfTail(tail)
	if type(tail) ~= "string" then return nil end
	if ns.UI and Util.Fn(ns.UI.NameOfTail) then
		local ok, name = pcall(ns.UI.NameOfTail, tail)
		if ok and type(name) == "string" and name ~= tail and name ~= "?" then return name end
	end
	local member = Identity.MemberByTail(tail)
	return member and member.name or nil
end

-- A member's race, sex and class, from its profile.
local function LooksOf(tail)
	if type(tail) ~= "string" or not ns.Stats then return nil end
	local info = ns.Stats.AuthorInfo("Player-" .. tail)
	local member = Identity.MemberByTail(tail)
	return info.race, info.sex, info.class or (member and member.class)
end

local function Mine(tail)
	if ns.Bounty and Util.Fn(ns.Bounty.Mine) then return ns.Bounty.Mine(tail) == true end
	return tail ~= nil and tail == Identity.me.tail
end

local function PotTotal(pot, fallback)
	local total = 0
	for _, copper in pairs(type(pot) == "table" and pot or {}) do
		if type(copper) == "number" then total = total + copper end
	end
	if total <= 0 and type(fallback) == "number" then total = fallback end
	return total
end

local function MapName(mapID)
	local name = ns.Theme and ns.Theme.ZoneName(mapID)
	if type(name) == "string" and not Util.IsSecret(name) and name ~= "" then return name end
	return nil
end

--------------------------------------------------------------------------------
-- Places
--
-- A family's frame is placed by its middle, in UIParent units from the
-- middle of the screen, and its size (50 to 200 %), saved for the account in
-- settings.alertPlaces. One pushed off the screen by a smaller screen comes
-- back to its edge; what was saved stays.
--------------------------------------------------------------------------------

local holders = {}
local secure = {}                -- "target", "invite" -> the protected button
local secureDue = {}             -- which -> to hide once out of combat
local RefreshDecor

-- The saved places; the table is made only when a place is saved.
local function Places(create)
	local settings = ns.db and ns.db.settings
	if type(settings) ~= "table" then return {} end
	if type(settings.alertPlaces) ~= "table" then
		if not create then return {} end
		settings.alertPlaces = {}
	end
	return settings.alertPlaces
end

local function Screen()
	local width = Get(UIParent.GetWidth, UIParent)
	local height = Get(UIParent.GetHeight, UIParent)
	if type(width) ~= "number" or width <= 0 then width = 1024 end
	if type(height) ~= "number" or height <= 0 then height = 768 end
	return width, height
end

local function Size(family)
	local size = Views().SIZES[family]
	return size[1], size[2]
end

local function Fit(family, x, y, scale)
	local width, height = Screen()
	local w, h = Size(family)
	local maxX = math.max(0, width / 2 - w * scale / 2)
	local maxY = math.max(0, height / 2 - h * scale / 2)
	return Clamp(x, -maxX, maxX), Clamp(y, -maxY, maxY)
end

-- Where a family goes by default: the band at the top, EDGE from the edge;
-- the banner's top BANNER_TOP of the screen's height under the top edge;
-- the windows above the middle. BANNER_TOP is a player's own place: 73
-- under the top of a screen 1200 high (1.0.8; a quarter of the screen down
-- was too central). The banner may cover the band's place: a band waits
-- while a banner shows, and a banner sends the band shown away.
local EDGE = 8
Alerts.BANNER_TOP = 73 / 1200

-- The claim card goes in the bottom right corner, CLAIM_EDGE from both
-- edges, beside the game's action bars: in the middle of the bottom edge,
-- BARS_WIDTH wide with their gryphons and BARS_TOP high with their second
-- row (Forever's own bars, measured on a player's screen for 1.0.12). On a
-- screen too narrow to hold the card beside them, it goes above them.
Alerts.CLAIM_EDGE = 12
Alerts.BARS_WIDTH, Alerts.BARS_TOP = 1330, 125

function Alerts.DefaultPlace(family)
	local width, height = Screen()
	local w, h = Size(family)
	if family == "band" then return 0, height / 2 - EDGE - h / 2, 1 end
	if family == "banner" then return 0, height / 2 - math.floor(height * Alerts.BANNER_TOP + 0.5) - h / 2, 1 end
	if family == "claim" then
		local bottom = Alerts.CLAIM_EDGE
		if (width - Alerts.BARS_WIDTH) / 2 < w + Alerts.CLAIM_EDGE then bottom = Alerts.BARS_TOP end
		return math.floor(width / 2 - Alerts.CLAIM_EDGE - w / 2), math.floor(bottom + h / 2 - height / 2), 1
	end
	return 0, math.floor(height * 0.08), 1
end

-- Where a family goes now: x, y, scale.
function Alerts.Place(family)
	local saved = Places()[family]
	local x, y, scale
	if type(saved) == "table" and type(saved.x) == "number" and type(saved.y) == "number" and type(saved.scale) == "number" then
		x, y, scale = saved.x, saved.y, saved.scale
	else
		x, y, scale = Alerts.DefaultPlace(family)
	end
	scale = Clamp(scale, Alerts.SCALE_MIN, Alerts.SCALE_MAX)
	x, y = Fit(family, x, y, scale)
	return x, y, scale
end

-- A protected button follows its alert, out of combat.
local function PlaceSecure(which)
	local button = secure[which]
	if not button or not button.kbsShown or InCombat() then return end
	local holder = holders[button.kbsFamily]
	local place = holder and holder.kbsPlace
	local slot = button.kbsSlot
	if not place or not slot then return end
	local scale = place.scale
	button:SetScale(scale)
	button:SetSize(slot.w, slot.h)
	button:ClearAllPoints()
	button:SetPoint("CENTER", UIParent, "CENTER", (place.x + slot.x * scale) / scale, (place.y + slot.y * scale) / scale)
	-- Over its alert, whose leather takes the mouse.
	local level = Get(holder.GetFrameLevel, holder)
	if type(level) == "number" then pcall(button.SetFrameLevel, button, level + 50) end
end

function Alerts.ApplyPlace(family)
	local holder = holders[family]
	if not holder then return nil end
	local x, y, scale = Alerts.Place(family)
	holder:SetScale(scale)
	holder:ClearAllPoints()
	holder:SetPoint("CENTER", UIParent, "CENTER", x / scale, y / scale)
	holder.kbsPlace = { x = x, y = y, scale = scale }
	for which, button in pairs(secure) do
		if button.kbsFamily == family then PlaceSecure(which) end
	end
	if placing and RefreshDecor then RefreshDecor(family) end
	return holder.kbsPlace
end

-- The windows above the game's frames; the claim card under them (open
-- bags, menus, tooltips), in no hurry. The others in between.
local STRATA = { window = "DIALOG", claim = "MEDIUM" }

local function Holder(family)
	local holder = holders[family]
	if holder then return holder end
	holder = CreateFrame("Frame", nil, UIParent)
	local w, h = Size(family)
	holder:SetSize(w, h)
	pcall(holder.SetFrameStrata, holder, STRATA[family] or "HIGH")
	pcall(holder.EnableMouse, holder, false)
	pcall(holder.SetMovable, holder, true)
	holder.family = family
	holders[family] = holder
	Alerts.ApplyPlace(family)
	return holder
end
Alerts.Holder = Holder

-- Saves a family's place (rounded, kept on the screen) and puts it there.
function Alerts.SetPlace(family, x, y, scale)
	scale = Clamp(math.floor((scale or 1) * 100 + 0.5) / 100, Alerts.SCALE_MIN, Alerts.SCALE_MAX)
	x, y = Fit(family, x or 0, y or 0, scale)
	Places(true)[family] = { x = math.floor(x + 0.5), y = math.floor(y + 0.5), scale = scale }
	Holder(family)
	return Alerts.ApplyPlace(family)
end

-- A new size, the middle where it was.
function Alerts.ScalePlace(family, scale)
	local x, y = Alerts.Place(family)
	return Alerts.SetPlace(family, x, y, scale)
end

function Alerts.ResetPlace(family)
	Places()[family] = nil
	Holder(family)
	return Alerts.ApplyPlace(family)
end

-- Where a family's frame stands now: { x, y, scale }, or nil before its first use.
function Alerts.Applied(family)
	local holder = holders[family]
	return holder and holder.kbsPlace or nil
end

-- What the screen measures in UIParent's units, where the places are, and
-- its scale: kept with the debug data (saved, never sent) on entering the
-- world and at each change of the screen, and printed by /kbs debug, for a
-- report of an alert out of place.
local function NoteScreen()
	local debug = ns.db and ns.db.debug
	if type(debug) ~= "table" then return end
	local pw, ph = Get(GetPhysicalScreenSize)
	debug.screen = {
		width = Get(UIParent.GetWidth, UIParent), height = Get(UIParent.GetHeight, UIParent),
		scale = Get(UIParent.GetScale, UIParent), effective = Get(UIParent.GetEffectiveScale, UIParent),
		physicalWidth = pw, physicalHeight = ph, at = Now(),
	}
end
Alerts.NoteScreen = NoteScreen

local function ReplaceAll()
	NoteScreen()
	for family in pairs(holders) do Alerts.ApplyPlace(family) end
end

--------------------------------------------------------------------------------
-- The protected buttons: Cibler (/targetexact) and Inviter (/invite)
--------------------------------------------------------------------------------

local SECURE_LABEL = { target = "ALERT_TARGET_BUTTON", invite = "ALERT_INVITE" }

local function SecureButton(which)
	local button = secure[which]
	if button then return button end
	if InCombat() then return nil end
	local ok, made = pcall(CreateFrame, "Button", nil, UIParent, "SecureActionButtonTemplate")
	if not ok or type(made) ~= "table" then return nil end
	button = made
	pcall(button.RegisterForClicks, button, "AnyUp", "AnyDown")
	pcall(button.SetAttribute, button, "type", "macro")
	pcall(button.SetFrameStrata, button, "DIALOG")
	Views().StyleButton(button, L[SECURE_LABEL[which]], true)
	-- Registered for both, the game runs the macro on one press (down or up
	-- as ActionButtonUseKeyDown says): the alert closes on the release only,
	-- or a press on the way down would hide the button before its macro ran.
	button:SetScript("PostClick", function(_, _, down)
		if down then return end
		Util.Guard("alerts-secure", Alerts.OnSecureClick, which)
	end)
	button:Hide()
	button.kbsWhich = which
	secure[which] = button
	return button
end

-- Sets a protected button up over its alert: out of combat only.
local function ArmSecure(which, macro, family, slot)
	if InCombat() or type(macro) ~= "string" or type(slot) ~= "table" then return false end
	local button = SecureButton(which)
	if not button then return false end
	if not pcall(button.SetAttribute, button, "macrotext", macro) then return false end
	button.kbsMacro, button.kbsFamily, button.kbsSlot, button.kbsShown = macro, family, slot, true
	secureDue[which] = nil
	PlaceSecure(which)
	pcall(button.SetAlpha, button, 1)
	button:Show()
	ns.Count("alerts.secure." .. which)
	return true
end

-- Takes a protected button down; during a fight, once it ends. Whether it is down.
local function DisarmSecure(which)
	local button = secure[which]
	if not button or not button.kbsShown then return true end
	if InCombat() then
		secureDue[which] = true
		return false
	end
	button:Hide()
	pcall(button.SetAttribute, button, "macrotext", nil)
	button.kbsMacro, button.kbsShown = nil, false
	secureDue[which] = nil
	return true
end

-- What a protected button holds (tests, /kbs debug): { macro, shown }.
function Alerts.Secure(which)
	local button = secure[which]
	if not button then return nil end
	return { macro = button.kbsMacro, shown = button.kbsShown == true, family = button.kbsFamily, frame = button }
end

--------------------------------------------------------------------------------
-- The centre banner
--------------------------------------------------------------------------------

local queue = {}                 -- banners waiting: { kind, data, prio, seq, test }
local showing                    -- the banner shown: { kind, item, data, view, token, fadeAt }
local pumpDue = false
local Pump
local BandGivesWay, BandsMayCome -- the top band's side of a banner (see the top band)

local function SchedulePump(delay)
	if pumpDue then return end
	pumpDue = true
	Util.After(delay or 0, "alerts-pump", Pump)
end

local function Drop(item)
	item.dropped = true
	if item.stamp then item.stamp.free = true end
end

-- At most WAITING waiting (one more while nothing shows: it starts at
-- once); the least important go, the newest of equals first.
local function Trim()
	local limit = Alerts.WAITING + (showing and 0 or 1)
	while #queue > limit do
		local index
		for position, item in ipairs(queue) do
			local low = index and queue[index]
			if not low or item.prio < low.prio or (item.prio == low.prio and item.seq > low.seq) then index = position end
		end
		Drop(table.remove(queue, index))
	end
end

local function Ready(item)
	if item.kind == "stamp" then
		return item.free == true and not InCombat() and (item.test or InWorld())
	end
	if InCombat() and not item.test and Prefs.Get("animInCombat") == false then return false end
	return true
end

local function Timers(entry, shown)
	local token = {}
	entry.token = token
	entry.fadeAt = Clock() + shown
	local fade = Alerts.FADES[entry.kind] or Alerts.FADE
	Util.After(shown, "alerts-fade", function()
		if showing == entry and entry.token == token then entry.view:FadeOut(fade) end
	end)
	Util.After(shown + fade, "alerts-end", function()
		if showing == entry and entry.token == token then Alerts.EndBanner() end
	end)
end

local function Play(item)
	local view = Views().Get(item.kind, Holder("banner"))
	local entry = { kind = item.kind, item = item, data = item.data, view = view, startedAt = Clock() }
	showing = entry
	if BandGivesWay then BandGivesWay() end
	view:Show(item.data)
	Alerts.Sound(item.kind)
	Timers(entry, Alerts.SHOWN[item.kind] or 2.5)
	if item.kind == "stamp" then
		local token = entry.token
		Util.After(Alerts.SHOT_AT, "alerts-shot", function()
			if showing == entry and entry.token == token then Alerts.TakeShot(entry) end
		end)
	end
end

Pump = function()
	pumpDue = false
	if showing or placing then return end
	local world, now = InWorld(), Clock()
	for index = #queue, 1, -1 do
		local item = queue[index]
		if (not item.test and not world and item.kind ~= "stamp") or (item.expires and item.expires < now) then
			Drop(table.remove(queue, index))
		end
	end
	local best, bestIndex
	for index, item in ipairs(queue) do
		if Ready(item) and (not best or item.prio > best.prio or (item.prio == best.prio and item.seq < best.seq)) then
			best, bestIndex = item, index
		end
	end
	if not best then return end
	table.remove(queue, bestIndex)
	Play(best)
end

-- Whether a banner waits that the pump would play now: a band starting then
-- would only blink before it (1.0.9: one came between a head taken and its
-- stamp, a brown flash).
local function BannerDue()
	if placing then return false end
	local world, now = InWorld(), Clock()
	for _, item in ipairs(queue) do
		local gone = (not item.test and not world and item.kind ~= "stamp") or (item.expires and item.expires < now)
		if not gone and Ready(item) then return true end
	end
	return false
end

-- The banner shown is done: the next one comes GAP seconds later.
function Alerts.EndBanner()
	local entry = showing
	if not entry then return end
	showing = nil
	entry.token = nil
	entry.view:Hide()
	if entry.item.stamp then entry.item.stamp.free = true end
	SchedulePump(Alerts.GAP)
	if BandsMayCome then BandsMayCome() end
end

-- A banner to show when its turn comes. Returns its item.
function Alerts.Banner(kind, data)
	data = data or {}
	local item = { kind = kind, data = data, prio = Alerts.PRIORITY[kind] or 0, seq = NextSeq(), test = data.test == true }
	queue[#queue + 1] = item
	Trim()
	SchedulePump(0)
	return item
end

local function Queued(item)
	if showing and showing.item == item then return true end
	for _, other in ipairs(queue) do
		if other == item then return true end
	end
	return false
end

-- A kill of mine: one banner for kills within MERGE seconds, none for an
-- assist in a raid, none when a spree, the nemesis or the favourite prey
-- takes its place.
function Alerts.QueueKill(p, test)
	if type(p) ~= "table" or type(p.name) ~= "string" or p.name == "" then return false end
	if (p.groupSize or 0) >= Alerts.RAID and not p.blow then return false end
	test = test == true or p.test == true
	if not test then
		if not Alerts.Enabled("kill") or not InWorld() then return false end
		if (p.tier and Alerts.Enabled("spree")) or (p.nemesis and Alerts.Enabled("nemesis")) or (p.prey and Alerts.Enabled("prey")) then
			return false
		end
	end
	local now = Clock()
	local victim = {
		name = p.name, tail = p.tail, race = p.race, sex = p.sex, class = p.class, level = p.level, con = p.con,
		blow = p.blow, kills = p.kills, deaths = p.deaths, zone = p.zone,
	}
	if showing and showing.kind == "kill" and (showing.data.test == true) == test and now - showing.data.firstAt <= Alerts.MERGE then
		table.insert(showing.data.victims, victim)
		showing.view:Fill(showing.data)
		Timers(showing, math.max(showing.fadeAt - now, Alerts.MERGE_KEEP))
		return true
	end
	for _, item in ipairs(queue) do
		if item.kind == "kill" and item.test == test and now - item.data.firstAt <= Alerts.MERGE then
			table.insert(item.data.victims, victim)
			return true
		end
	end
	Alerts.Banner("kill", { firstAt = now, victims = { victim }, test = test or nil })
	return true
end

-- A kill waiting for its banner gives way to the head taken of the same enemy.
local function GiveWay(tail)
	if not tail then return end
	for index = #queue, 1, -1 do
		local item = queue[index]
		if item.kind == "kill" and not item.test then
			local kept = {}
			for _, victim in ipairs(item.data.victims) do
				if victim.tail ~= tail then kept[#kept + 1] = victim end
			end
			if #kept == 0 then
				table.remove(queue, index)
			else
				item.data.victims = kept
			end
		end
	end
end

--------------------------------------------------------------------------------
-- A head taken: its banner, then its stamp and the screenshot
--------------------------------------------------------------------------------

local function Shots()
	local db = ns.db
	if type(db.bounties) ~= "table" then db.bounties = {} end
	if type(db.bounties.shots) ~= "table" then db.bounties.shots = {} end
	return db.bounties.shots
end

local function KeepShot(key, at)
	local shots = Shots()
	shots[key] = at
	local list = {}
	for other, when in pairs(shots) do list[#list + 1] = { key = other, at = type(when) == "number" and when or 0 } end
	if #list <= Alerts.SHOTS_KEPT then return end
	table.sort(list, function(a, b)
		if a.at ~= b.at then return a.at < b.at end
		return a.key < b.key
	end)
	for index = 1, #list - Alerts.SHOTS_KEPT do shots[list[index].key] = nil end
end

-- The screenshot, while the stamp shows; never during a fight: the stamp
-- then comes back after it.
function Alerts.TakeShot(entry)
	local data = entry.data
	if InCombat() then
		showing = nil
		entry.token = nil
		entry.view:Hide()
		table.insert(queue, 1, entry.item)
		SchedulePump(Alerts.GAP)
		return false
	end
	if not data.shot then return false end
	local shoot = Util.Fn(Screenshot)
	local ok = shoot ~= nil and pcall(shoot)
	if not ok then
		ns.Count("alerts.shotFailed")
		ns.Print(L.ALERT_SHOT_FAILED)
		return false
	end
	local when = Util.Fn(date) and date("%d/%m %H:%M:%S") or tostring(Now())
	ns.Count("alerts.shot")
	Alerts.lastShot = { key = data.key, at = Now(), test = data.test }
	if data.test then
		ns.Print(L.TEST_SHOT:format(when))
		return true
	end
	if data.key then KeepShot(data.key, Now()) end
	ns.Print(L.ALERT_SHOT_SAVED:format(when))
	if data.level == "alone" then ns.Print(L.ALERT_SHOT_ALONE) end
	return true
end

local function WonData(claim, me, test)
	local bounty = type(claim.bounty) == "table" and claim.bounty or {}
	local names = type(claim.names) == "table" and claim.names or {}
	local people, others = {}, {}
	for _, person in ipairs(claim.beneficiaries or {}) do
		local mine = me and person.tail == me.tail or Mine(person.tail)
		people[#people + 1] = { name = names[person.tail] or NameOfTail(person.tail) or "?", hunter = person.hunter == true, mine = mine }
	end
	table.sort(people, function(a, b)
		if a.hunter ~= b.hunter then return a.hunter end
		return a.name < b.name
	end)
	local list = {}
	for _, person in ipairs(people) do
		list[#list + 1] = person.name
		if not person.mine then others[#others + 1] = person.name end
	end
	local total = PotTotal(claim.pot, bounty.copper)
	local zone = claim.zone
	if not zone and claim.ctail and claim.cseq and ns.Records then
		local record = ns.Records.Get("Player-" .. claim.ctail, claim.cseq)
		zone = type(record) == "table" and MapName(record.mapID) or nil
	end
	if not zone then
		local here = Get(GetRealZoneText)
		zone = type(here) == "string" and here ~= Util.SECRET and here ~= "" and here or nil
	end
	return {
		test = test or nil, key = claim.key, t = claim.t, level = claim.level,
		target = bounty.target, name = bounty.name or "?", race = bounty.race, sex = bounty.sex, class = bounty.class,
		total = total, share = math.floor(total / math.max(1, #people)), others = others, people = list,
		mode = bounty.mode, number = claim.number, max = bounty.max, zone = zone,
	}
end

-- A bounty filled by this account: the banner (with the animations of my
-- moments), then the stamp and the screenshot (with the proof). opts, for
-- the tests: test, shot (a real screenshot), banner, stamp (false: without).
function Alerts.OnBountyKill(claim, me, opts)
	if type(claim) ~= "table" then return false end
	opts = opts or {}
	local test = opts.test == true
	if not test and claim.key and Shots()[claim.key] then return false end
	local data = WonData(claim, me, test)
	local proof = test and opts.stamp ~= false or (not test and Prefs.Get("bountyProof") == true)
	data.proof = proof and (not test or opts.shot == true) or nil
	data.combat = InCombat() or nil
	local won
	if opts.banner ~= false and (test or (Alerts.Enabled("bountyWon") and InWorld())) then
		if not test then GiveWay(data.target) end
		won = Alerts.Banner("bountyWon", data)
	end
	if proof then
		local stamp = {}
		for key, value in pairs(data) do stamp[key] = value end
		stamp.shot = not test or opts.shot == true
		local item = Alerts.Banner("stamp", stamp)
		item.expires = Clock() + Alerts.STAMP_LIFE
		if won and Queued(won) then won.stamp = item else item.free = true end
	end
	return true
end

-- My target fallen to other members: who, and what I owe them.
function Alerts.OnTargetDown(claim, test)
	if type(claim) ~= "table" then return false end
	if not test and not (Alerts.Enabled("targetFallen") and InWorld()) then return false end
	local bounty = type(claim.bounty) == "table" and claim.bounty or {}
	local members = {}
	for _, person in ipairs(claim.beneficiaries or {}) do
		local race, sex, class = LooksOf(person.tail)
		members[#members + 1] = { name = NameOfTail(person.tail) or "?", race = race, sex = sex, class = class, hunter = person.hunter == true }
	end
	table.sort(members, function(a, b)
		if a.hunter ~= b.hunter then return a.hunter end
		return a.name < b.name
	end)
	local owed = {}
	for _, debt in ipairs(claim.owed or {}) do
		if Mine(debt.from) and type(debt.copper) == "number" then owed[#owed + 1] = debt.copper end
	end
	Alerts.Banner("targetFallen", {
		test = test or nil, name = bounty.name or "?", race = bounty.race, sex = bounty.sex, class = bounty.class,
		members = members, owed = owed, level = claim.level,
	})
	return true
end

--------------------------------------------------------------------------------
-- The top band
--------------------------------------------------------------------------------

local bandQueue = {}
local band                       -- the band shown: { kind, item, data, view, prio, token, secure, closing }
local NextBand

local function BandAllowed(item)
	if item.test or InWorld() then return true end
	return item.kind == "seen" and Prefs.Get("followInstances") == true
end

local function NextBandSoon()
	Util.After(Alerts.GAP, "alerts-band-next", NextBand)
end

-- A band's view goes: it fades out, then hides, unless shown again
-- meanwhile (1.0.9: a band gone at once read as a flash).
local function BandAway(view)
	view.shown = false
	view:FadeOut(Alerts.BAND_FADE)
	local token = {}
	view.kbsAway = token
	Util.After(Alerts.BAND_FADE, "alerts-band-away", function()
		if view.kbsAway == token and not view.shown then view:Hide() end
	end)
end

-- The band shown goes; a protected button on it during a fight keeps it
-- until the fight ends.
local function EndBand()
	local entry = band
	if not entry then return end
	if entry.secure and not DisarmSecure(entry.secure) then
		entry.closing = true
		return
	end
	band = nil
	entry.token = nil
	BandAway(entry.view)
	NextBandSoon()
end

-- The age of the word a band or a window shows, from when it shows: it may
-- have waited its turn (a fight, another one shown).
local function AgeNow(data)
	if type(data.seenAt) == "number" then data.ago = math.max(0, Now() - data.seenAt) end
end

local function ShowBand(item)
	local view = Views().Get(item.kind, Holder("band"))
	local data = item.data
	local entry = { kind = item.kind, item = item, data = data, view = view, prio = item.prio }
	band = entry
	data.button = nil
	AgeNow(data)
	if item.kind == "near" and not data.combat then
		if data.fake then
			data.button = "fake"
		elseif not InCombat() then
			local name = Alerts.SafeName(data.name)
			if name and ArmSecure("target", "/cleartarget\n/targetexact " .. name, "band", view.slot) then
				data.button = "secure"
				entry.secure = "target"
			end
		end
	end
	view.onAction = function(action) Alerts.BandAction(entry, action) end
	view:Show(data)
	Alerts.Sound(item.kind)
	local token = {}
	entry.token = token
	Util.After(Alerts.BAND_SHOWN[item.kind] or 6, "alerts-band", function()
		if band == entry and entry.token == token then EndBand() end
	end)
end

-- A band starts neither during a fight (but a test's) nor while a banner
-- shows or is about to: the banner may cover its place, and a fight wants
-- the screen (1.0.8: bands one after another during a fight took it all).
local function BandFree(item)
	return not showing and not BannerDue() and (item.test or not InCombat())
end

NextBand = function()
	if band or placing then return end
	local now = Clock()
	for index = #bandQueue, 1, -1 do
		local item = bandQueue[index]
		if not BandAllowed(item) or item.expires < now then table.remove(bandQueue, index) end
	end
	local best, bestIndex
	for index, item in ipairs(bandQueue) do
		if BandFree(item) and (not best or item.prio > best.prio or (item.prio == best.prio and item.seq < best.seq)) then
			best, bestIndex = item, index
		end
	end
	if not best then return end
	table.remove(bandQueue, bestIndex)
	ShowBand(best)
end

-- A banner comes: the band shown goes, but for a protected button a fight
-- holds; once the banner is done, the bands waiting may come.
BandGivesWay = function()
	if band then EndBand() end
end

BandsMayCome = function()
	NextBandSoon()
end

-- A band to show: at once when nothing shows, or in place of a less urgent
-- one; else it waits (the newest word on a target replaces the one waiting).
-- A head in sight waits less: later, it may be gone.
function Alerts.Band(kind, data)
	data = data or {}
	local wait = kind == "near" and Alerts.BAND_WAIT_NEAR or Alerts.BAND_WAIT
	local item = { kind = kind, data = data, prio = Alerts.BAND_PRIORITY[kind] or 0, seq = NextSeq(), test = data.test == true,
		expires = Clock() + wait }
	if not BandAllowed(item) then return nil end
	for index = #bandQueue, 1, -1 do
		local other = bandQueue[index]
		if other.test == item.test and other.data.target ~= nil and other.data.target == data.target then table.remove(bandQueue, index) end
	end
	if not placing then
		local free = BandFree(item)
		if not band and free then
			ShowBand(item)
			return item
		end
		-- a lighter word on the target the band shows tells nothing more
		if band and data.target ~= nil and band.data.target == data.target and band.item.test == item.test and item.prio < band.prio then
			return nil
		end
		-- a band with its protected button cannot go during a fight
		if band and free and item.prio >= band.prio and not band.closing and not (band.secure and InCombat()) then
			local old = band
			if old.secure then DisarmSecure(old.secure) end
			band = nil
			old.token = nil
			BandAway(old.view)
			ShowBand(item)
			return item
		end
	end
	bandQueue[#bandQueue + 1] = item
	while #bandQueue > Alerts.WAITING do
		local index
		for position, other in ipairs(bandQueue) do
			local low = index and bandQueue[index]
			if not low or other.prio < low.prio or (other.prio == low.prio and other.seq > low.seq) then index = position end
		end
		table.remove(bandQueue, index)
	end
	return item
end

function Alerts.BandAction(entry, action)
	if band ~= entry then return end
	local data = entry.data
	if data.test and data.fake then
		ns.Print(L.TEST_BUTTON)
		if action ~= "waypoint" then EndBand() end
		return
	end
	if action == "waypoint" then
		local watch = ns.BountyWatch
		local set = watch and Util.Fn(watch.Waypoint) and watch.Waypoint(data.mapID, data.x, data.y)
		ns.Print(set and L.ALERT_WAYPOINT_SET or L.ALERT_WAYPOINT_REFUSED)
	elseif action == "join" then
		local watch = ns.BountyWatch
		if watch and Util.Fn(watch.AskJoin) and data.by and data.target then watch.AskJoin(data.by, data.target) end
		EndBand()
	else
		EndBand()
	end
end

--------------------------------------------------------------------------------
-- The windows
--------------------------------------------------------------------------------

local windowQueue = {}
local window                     -- the window shown
local NextWindow

local function NextWindowSoon()
	Util.After(Alerts.GAP, "alerts-window-next", NextWindow)
end

local function EndWindow()
	local entry = window
	if not entry then return end
	if entry.secure and not DisarmSecure(entry.secure) then
		entry.closing = true
		pcall(entry.view.frame.SetAlpha, entry.view.frame, 0.5)
		return
	end
	window = nil
	entry.token = nil
	entry.view:Hide()
	NextWindowSoon()
end

local function ShowWindow(item)
	local view = Views().Get(item.kind, Holder("window"))
	local data = item.data
	local entry = { kind = item.kind, item = item, data = data, view = view }
	window = entry
	data.button = nil
	AgeNow(data)
	if item.kind == "join" then
		if data.fake then
			data.button = "fake"
		else
			local name = Alerts.SafeName(data.from)
			if name and ArmSecure("invite", "/invite " .. name, "window", view.slot) then
				data.button = "secure"
				entry.secure = "invite"
			end
		end
	end
	view.onAction = function(action) Alerts.WindowAction(entry, action) end
	view:Show(data)
	Alerts.Sound(item.kind)
	if item.expires then
		local token = {}
		entry.token = token
		Util.After(math.max(0.1, item.expires - Clock()), "alerts-window-expire", function()
			if window == entry and entry.token == token then EndWindow() end
		end)
	end
end

NextWindow = function()
	if window or placing or InCombat() then return end
	local now, world = Clock(), InWorld()
	for index = #windowQueue, 1, -1 do
		local item = windowQueue[index]
		if item.expires and item.expires <= now then table.remove(windowQueue, index) end
	end
	local best, bestIndex
	for index, item in ipairs(windowQueue) do
		if (item.test or world) and (not best or item.prio > best.prio or (item.prio == best.prio and item.seq < best.seq)) then
			best, bestIndex = item, index
		end
	end
	if not best then return end
	table.remove(windowQueue, bestIndex)
	ShowWindow(best)
end

-- A window: shown out of combat, in the world, one at a time, the newest
-- word on a subject (data.key) in place of the one waiting.
function Alerts.Window(kind, data)
	data = data or {}
	local item = { kind = kind, data = data, prio = Alerts.WINDOW_PRIORITY[kind] or 0, seq = NextSeq(), test = data.test == true }
	if kind == "join" then item.expires = Clock() + Alerts.JOIN_LIFE end
	for index = #windowQueue, 1, -1 do
		local other = windowQueue[index]
		if other.kind == kind and other.test == item.test and other.data.key == data.key then table.remove(windowQueue, index) end
	end
	windowQueue[#windowQueue + 1] = item
	while #windowQueue > Alerts.WINDOWS_WAITING do
		local index
		for position, other in ipairs(windowQueue) do
			local low = index and windowQueue[index]
			if not low or other.prio < low.prio or (other.prio == low.prio and other.seq > low.seq) then index = position end
		end
		table.remove(windowQueue, index)
	end
	NextWindow()
	return item
end

-- The form to put a price on an enemy's head, filled from a camping.
local function PostForm(data)
	local minutes = (data.minutes or 1) <= 1 and L.ALERT_MINUTES_ONE or L.ALERT_MINUTES_MANY:format(data.minutes)
	local note
	if data.zone then
		note = L.ALERT_CAMP_NOTE:format(data.deaths or 3, minutes, data.zone)
	else
		note = L.ALERT_CAMP_NOTE_NOZONE:format(data.deaths or 3, minutes)
	end
	note = Util.Cut(note, (ns.Records and ns.Records.NOTE_MAX) or 80)
	local target = { tail = data.tail, name = data.name, class = data.class, race = data.race, level = data.level, sex = data.sex }
	if ns.UI and Util.Fn(ns.UI.OpenBountyForm) then
		Util.Guard("alerts-form", ns.UI.OpenBountyForm, target, { mode = "k", note = note })
	else
		ns.Print(L.ALERT_CAMP_NO_FORM:format(data.name or "?"))
	end
end

function Alerts.WindowAction(entry, action)
	if window ~= entry then return end
	local data, kind = entry.data, entry.kind
	if action == "later" or action == "refuse" or action == "no" then
		EndWindow()
		return
	end
	if data.test then
		ns.Print(L.TEST_BUTTON)
		EndWindow()
		return
	end
	if kind == "camp" then
		if action == "post" then
			PostForm(data)
		elseif action == "notThis" then
			if ns.BountyWatch and Util.Fn(ns.BountyWatch.Snooze) and data.tail then ns.BountyWatch.Snooze(data.tail) end
			ns.Print(L.ALERT_CAMP_SNOOZED:format(data.name or "?"))
		elseif action == "never" then
			Prefs.Set("campOffer", false)
			ns.Print(L.ALERT_CAMP_OFF)
			-- and the offers that wait go with it
			for index = #windowQueue, 1, -1 do
				if windowQueue[index].kind == "camp" and not windowQueue[index].test then table.remove(windowQueue, index) end
			end
		end
		EndWindow()
	elseif kind == "plates" and action == "on" then
		local distance = ns.BountyWatch and Util.Fn(ns.BountyWatch.EnablePlates) and ns.BountyWatch.EnablePlates() or nil
		if not distance then
			ns.Print(L.ALERT_PLATES_COMBAT)
			return
		end
		ns.Print(L.ALERT_PLATES_DONE:format(distance))
		EndWindow()
	else
		EndWindow()
	end
end

-- A protected button was clicked: its alert is done (once out of combat).
function Alerts.OnSecureClick(which)
	if which == "target" and band and band.secure == "target" then
		EndBand()
		if band and band.closing then pcall(band.view.frame.SetAlpha, band.view.frame, 0.5) end
	elseif which == "invite" and window and window.secure == "invite" then
		EndWindow()
	end
end

--------------------------------------------------------------------------------
-- The claim card (1.0.12)
--
-- A claim to validate, for its poster and the heralds (ClaimToValidate):
-- one card at a time, in a place of its own (the bottom right corner by
-- default), out of combat and in the world. A fight hides the card shown at
-- once: it waits first in line and comes back after the fight, without its
-- sound. Valider and Contester decide the claim of now; the Bounties tab of
-- the board offers the same for every claim.
--------------------------------------------------------------------------------

local claimQueue = {}            -- cards waiting, the oldest first: { kind, data, seq, test }
local claimCard                  -- the card shown: { kind, item, data, view }
local NextClaim

local function NextClaimSoon()
	Util.After(Alerts.GAP, "alerts-claim-next", NextClaim)
end

-- The doubts of a claim (keys of the strings DOUBT_*), each as a sentence
-- and in a few words for the card.
local function DoubtLines(keys)
	local full, short = {}, {}
	for _, key in ipairs(keys or {}) do
		if type(key) == "string" then
			full[#full + 1] = L[key]
			short[#short + 1] = L[key .. "_SHORT"]
		end
	end
	return full, short
end

-- What a claim's card shows: who claims which head, when, and the doubts.
local function ClaimData(claim, doubts)
	local full, short = DoubtLines(doubts)
	return {
		key = claim.key, claim = claim, hunter = NameOfTail(claim.hunterOrFirst or claim.hunter) or "?",
		name = type(claim.bounty) == "table" and claim.bounty.name or "?", t = claim.t, doubts = full, short = short,
	}
end

-- A claim's card lasts while its claim still asks this character's word
-- (Bounty.Asks, 1.0.11), and shows the claim as it stands: a journal or a
-- profile come since may have made it witnessed, decided, free, or one that
-- pays this player, or changed its doubts. False for one that has no reason
-- to be any more; the Tests panel's are left as they are.
local function ClaimStands(item)
	if item.test then return true end
	local Bounty = ns.Bounty
	if not (Bounty and Util.Fn(Bounty.Asks) and Util.Fn(Bounty.Current)) then return true end
	if not Bounty.Asks(item.data.claim) then return false end
	local claim = Bounty.Current(item.data.claim)
	item.data = ClaimData(claim, Util.Fn(Bounty.Doubts) and Bounty.Doubts(claim) or nil)
	return true
end

local function EndClaim()
	local entry = claimCard
	if not entry then return end
	claimCard = nil
	entry.view:Hide()
	NextClaimSoon()
end

-- The card shown goes back to wait, first in line: a fight, the placing, an
-- instance.
local function ShelveClaim()
	local entry = claimCard
	if not entry then return end
	claimCard = nil
	entry.view:Hide()
	table.insert(claimQueue, 1, entry.item)
end

local function ShowClaim(item)
	local view = Views().Get("claim", Holder("claim"))
	local entry = { kind = "claim", item = item, data = item.data, view = view }
	claimCard = entry
	view.onAction = function(action) Alerts.ClaimAction(entry, action) end
	view:Show(item.data)
	-- Its sound once, not again when it comes back after a fight.
	if not item.heard then
		item.heard = true
		Alerts.Sound("claim")
	end
end

NextClaim = function()
	if claimCard or placing or InCombat() then return end
	local world = InWorld()
	for index = #claimQueue, 1, -1 do
		if not ClaimStands(claimQueue[index]) then table.remove(claimQueue, index) end
	end
	for index, item in ipairs(claimQueue) do
		if item.test or world then
			table.remove(claimQueue, index)
			ShowClaim(item)
			return
		end
	end
end

-- A claim to validate: the newest word on a claim (data.key) in place of
-- the one waiting, or said by the card shown. At most CLAIMS_WAITING wait,
-- the newest let go first.
function Alerts.Claim(data)
	data = data or {}
	local item = { kind = "claim", data = data, seq = NextSeq(), test = data.test == true }
	local entry = claimCard
	if entry and entry.item.test == item.test and entry.data.key == data.key then
		item.heard = entry.item.heard
		entry.item, entry.data = item, data
		entry.view:Fill(data)
		return item
	end
	for index = #claimQueue, 1, -1 do
		local other = claimQueue[index]
		if other.test == item.test and other.data.key == data.key then table.remove(claimQueue, index) end
	end
	claimQueue[#claimQueue + 1] = item
	while #claimQueue > Alerts.CLAIMS_WAITING do table.remove(claimQueue) end
	NextClaim()
	return item
end

function Alerts.ClaimAction(entry, action)
	if claimCard ~= entry then return end
	local data = entry.data
	if action == "validate" or action == "contest" then
		if data.test then
			ns.Print(L.TEST_BUTTON)
		elseif ns.Bounty and Util.Fn(ns.Bounty.Decide) and data.claim then
			Util.Guard("alerts-decide", ns.Bounty.Decide, data.claim, action == "validate" and "v" or "x")
		end
	end
	EndClaim()
end

--------------------------------------------------------------------------------
-- Cards on the side: the other members' kills
--------------------------------------------------------------------------------

local sideHolder
local sides = {}                 -- shown, the oldest first: { view, token }
local sidePool = {}

local function SideHolder()
	if sideHolder then return sideHolder end
	sideHolder = CreateFrame("Frame", nil, UIParent)
	sideHolder:SetSize(360, 120)
	sideHolder:SetPoint("RIGHT", UIParent, "RIGHT", -24, 120)
	pcall(sideHolder.SetFrameStrata, sideHolder, "HIGH")
	return sideHolder
end

local function Restack()
	for index, side in ipairs(sides) do
		side.view.frame:ClearAllPoints()
		side.view.frame:SetPoint("TOPRIGHT", SideHolder(), "TOPRIGHT", 0, -(index - 1) * 36)
	end
end

local function EndSide(entry)
	for index, other in ipairs(sides) do
		if other == entry then
			table.remove(sides, index)
			break
		end
	end
	entry.token = nil
	entry.view:Hide()
	sidePool[#sidePool + 1] = entry.view
	Restack()
end

function Alerts.Side(data)
	if placing then return nil end
	while #sides >= Alerts.SIDE_MAX do EndSide(sides[1]) end
	local view = table.remove(sidePool) or Views().Side(SideHolder())
	local token = {}
	local entry = { view = view, token = token, data = data }
	sides[#sides + 1] = entry
	Restack()
	view:Show(data)
	Alerts.Sound("guildKill")
	Util.After(Alerts.SIDE_SHOWN, "alerts-side-fade", function()
		if entry.token == token then view:FadeOut(0.4) end
	end)
	Util.After(Alerts.SIDE_SHOWN + 0.4, "alerts-side-end", function()
		if entry.token == token then EndSide(entry) end
	end)
	return entry
end

--------------------------------------------------------------------------------
-- The claw above a bounty target's nameplate
--------------------------------------------------------------------------------

local claws = setmetatable({}, { __mode = "k" })   -- plate frame -> its claw

local function PlateOf(unit)
	if type(unit) ~= "string" or type(C_NamePlate) ~= "table" or not Util.Fn(C_NamePlate.GetNamePlateForUnit) then return nil end
	local ok, plate = pcall(C_NamePlate.GetNamePlateForUnit, unit)
	if not ok or type(plate) ~= "table" then return nil end
	return plate
end

-- BountyPlate: the watch says it every 2 s while the plate shows; the claw
-- stays CLAW_LIFE seconds after the last word.
function Alerts.PlateClaw(unit, bounty)
	local plate = PlateOf(unit)
	if not plate then return false end
	local claw = claws[plate]
	if not claw then
		claw = Views().Claw(UIParent)
		claws[plate] = claw
	end
	if not claw.frame:IsShown() then
		claw.frame:ClearAllPoints()
		if not pcall(claw.frame.SetPoint, claw.frame, "BOTTOM", plate, "TOP", 0, 2) then return false end
		claw.frame:Show()
		claw:Play()
	end
	claw.unit, claw.untilAt = unit, Clock() + Alerts.CLAW_LIFE
	Alerts.lastClaw = { unit = unit, plate = plate, test = type(bounty) == "table" and bounty.test or nil }
	Util.After(Alerts.CLAW_LIFE + 0.05, "alerts-claw", function()
		if (claw.untilAt or 0) <= Clock() then claw.frame:Hide() end
	end)
	return true
end

-- A plate gone: its claw goes, found by the plate or, should the game no
-- longer tell the plate, by the unit it was set for.
function Alerts.PlateGone(unit)
	local plate = PlateOf(unit)
	for frame, claw in pairs(claws) do
		if frame == plate or claw.unit == unit then
			claw.untilAt = 0
			claw.frame:Hide()
		end
	end
end

-- Whether a claw shows on the plate of a unit (tests).
function Alerts.ClawShown(unit)
	local plate = PlateOf(unit)
	local claw = plate and claws[plate]
	return claw ~= nil and claw.frame:IsShown() == true
end

--------------------------------------------------------------------------------
-- From the events to the alerts
--------------------------------------------------------------------------------

local nearHeard = 0

function Alerts.OnNear(p)
	if type(p) ~= "table" or type(p.bounty) ~= "table" then return end
	nearHeard = nearHeard + 1
	if not p.test and not Alerts.Enabled("near") then return end
	local bounty = p.bounty
	-- The level the guild knows when the game shows none; the skull of one
	-- it hides stays (Views.LevelText).
	Alerts.Band("near", {
		test = p.test or nil, target = bounty.target, name = p.name or bounty.name, level = ns.Stats.EnemyLevel(bounty.target, p.level), con = p.con,
		race = p.race or bounty.race, sex = p.sex or bounty.sex, class = p.class or bounty.class,
		total = PotTotal(bounty.pot, bounty.copper), mode = bounty.mode,
	})
end

local function SignalData(bounty, signal)
	local race, sex, class = LooksOf(signal.by)
	return {
		target = bounty.target, name = bounty.name, race = bounty.race, sex = bounty.sex, class = bounty.class,
		how = signal.how, by = signal.byName, byTail = signal.by, byRace = race, bySex = sex, byClass = class,
		victim = signal.victim, ago = math.max(0, Now() - (type(signal.t) == "number" and signal.t or Now())),
		seenAt = type(signal.t) == "number" and signal.t or nil,
		mapID = signal.mapID, x = signal.x, y = signal.y, total = PotTotal(bounty.pot, bounty.copper), mode = bounty.mode,
	}
end

function Alerts.OnSeen(p)
	if type(p) ~= "table" or type(p.bounty) ~= "table" or type(p.signal) ~= "table" then return end
	if not Alerts.Enabled("seen") then return end
	local data = SignalData(p.bounty, p.signal)
	data.zone, data.same = p.zone, p.sameLayer
	Alerts.Band("seen", data)
end

function Alerts.OnInZone(p)
	if type(p) ~= "table" or type(p.bounty) ~= "table" or type(p.signal) ~= "table" then return end
	if not Alerts.Enabled("zone") then return end
	Alerts.Band("zone", SignalData(p.bounty, p.signal))
end

function Alerts.OnCamp(p)
	if type(p) ~= "table" or not p.tail or Prefs.Get("campOffer") == false then return end
	Alerts.Window("camp", {
		key = p.tail, tail = p.tail, name = p.name, class = p.class, race = p.race, sex = p.sex, guild = p.guild,
		level = ns.Stats.EnemyLevel(p.tail, p.level),
		deaths = p.deaths, minutes = p.minutes, zone = p.zone, others = type(p.others) == "table" and #p.others or 0,
	})
end

function Alerts.OnJoinAsk(p)
	if type(p) ~= "table" or type(p.from) ~= "string" then return end
	local bounty = type(p.bounty) == "table" and p.bounty or {}
	local race, sex = LooksOf(p.fromTail)
	local signal = type(p.signal) == "table" and p.signal or nil
	Alerts.Window("join", {
		key = p.fromTail or p.from, from = p.from, fromTail = p.fromTail, race = race, sex = sex, class = p.class,
		target = bounty.target, name = bounty.name, targetRace = bounty.race, targetSex = bounty.sex, targetClass = bounty.class,
		ago = signal and type(signal.t) == "number" and math.max(0, Now() - signal.t) or nil,
		seenAt = signal and type(signal.t) == "number" and signal.t or nil,
	})
end

function Alerts.OnClaim(p)
	if type(p) ~= "table" or type(p.claim) ~= "table" then return end
	Alerts.Claim(ClaimData(p.claim, p.doubts))
end

-- The bounties changed: a claim's card with no reason to be any more goes,
-- shown or waiting; the one shown says the claim as it stands now.
function Alerts.OnBountiesChanged()
	for index = #claimQueue, 1, -1 do
		if not ClaimStands(claimQueue[index]) then table.remove(claimQueue, index) end
	end
	local entry = claimCard
	if not entry or entry.item.test then return end
	if not ClaimStands(entry.item) then
		EndClaim()
		return
	end
	entry.data = entry.item.data
	entry.view:Fill(entry.data)
end

--------------------------------------------------------------------------------
-- Where the player is, and fights
--------------------------------------------------------------------------------

-- Out of the world: what shows of it goes, the rest waits or is dropped.
local function OnWhere()
	ReplaceAll()
	if not InWorld() then
		if showing and not showing.item.test and showing.kind ~= "stamp" then Alerts.EndBanner() end
		if band and not band.item.test and not BandAllowed(band.item) then EndBand() end
		if claimCard and not claimCard.item.test then ShelveClaim() end
	end
	SchedulePump(0)
	NextBandSoon()
	NextWindowSoon()
	NextClaimSoon()
end

local function OnCombatStart()
	if placing then
		Alerts.StopPlacement()
		ns.Print(L.ALERT_PLACE_CLOSED)
	end
	-- The claim card makes way for the fight; it comes back after it.
	ShelveClaim()
end

local function OnCombatEnd()
	local due = {}
	for which in pairs(secureDue) do due[#due + 1] = which end
	for _, which in ipairs(due) do DisarmSecure(which) end
	if band and band.closing then
		band.closing = nil
		EndBand()
	end
	if window and window.closing then
		window.closing = nil
		EndWindow()
	end
	SchedulePump(0)
	NextBandSoon()
	NextWindowSoon()
	NextClaimSoon()
end

--------------------------------------------------------------------------------
-- Placing the alerts
--------------------------------------------------------------------------------

local SAMPLE = { banner = "kill", band = "near", window = "camp", claim = "claim" }
local FAMILY_LABEL = { banner = "ALERT_PLACE_BANNER", band = "ALERT_PLACE_BAND", window = "ALERT_PLACE_WINDOWS",
	claim = "ALERT_PLACE_CLAIMS" }
local decors = {}
local placeUI
local gripping

local function SampleData(family)
	if family == "banner" then
		return { victims = { { name = "Grokmar Sangfroid", race = "Orc", sex = 2, class = "WARRIOR", blow = true, kills = 3, deaths = 1,
			zone = L.TEST_ZONE_NAME } } }
	elseif family == "band" then
		return { name = "Grokmar Sangfroid", level = 51, con = "D", race = "Orc", sex = 2, class = "WARRIOR", total = 50 * 10000,
			mode = "k", button = "fake", fake = true }
	elseif family == "claim" then
		local full, short = DoubtLines({ "DOUBT_NO_WITNESS", "DOUBT_NEVER_WITNESSED" })
		return { hunter = "Brom Ferrecuir", name = "Grokmar Sangfroid", t = Now(), doubts = full, short = short }
	end
	return { name = "Grokmar Sangfroid", race = "Orc", sex = 2, class = "WARRIOR", deaths = 3, minutes = 6, zone = L.TEST_ZONE_OTHER }
end

local function Cursor()
	local x, y = Get(GetCursorPosition)
	if type(x) ~= "number" or type(y) ~= "number" then return nil end
	local scale = Get(UIParent.GetEffectiveScale, UIParent)
	if type(scale) ~= "number" or scale <= 0 then scale = 1 end
	return x / scale, y / scale
end

local function GripMove()
	if not gripping or not placing then return end
	local x = Cursor()
	if not x then return end
	local family = gripping.family
	local w, h = Size(family)
	local scale = Clamp((x - gripping.left) / w, Alerts.SCALE_MIN, Alerts.SCALE_MAX)
	local width, height = Screen()
	Alerts.SetPlace(family, gripping.left + w * scale / 2 - width / 2, gripping.top - h * scale / 2 - height / 2, scale)
end

local function GripStop()
	if not gripping then return end
	local decor = decors[gripping.family]
	if decor then decor.grip:SetScript("OnUpdate", nil) end
	gripping = nil
end

-- The grip held: the frame grows or shrinks from its top left corner.
local function GripStart(family)
	local holder = holders[family]
	local place = holder and holder.kbsPlace
	if not place or not placing then return end
	local w, h = Size(family)
	local width, height = Screen()
	gripping = {
		family = family,
		left = width / 2 + place.x - w * place.scale / 2,
		top = height / 2 + place.y + h * place.scale / 2,
	}
	decors[family].grip:SetScript("OnUpdate", function() Util.Guard("alerts-grip", GripMove) end)
end

-- A family dropped where the mouse left it.
local function Dropped(family)
	local holder = holders[family]
	local place = holder and holder.kbsPlace
	if not place then return end
	local cx, cy = Get(holder.GetCenter, holder)
	if type(cx) ~= "number" or type(cy) ~= "number" then
		Alerts.ApplyPlace(family)
		return
	end
	local width, height = Screen()
	Alerts.SetPlace(family, cx * place.scale - width / 2, cy * place.scale - height / 2, place.scale)
end

RefreshDecor = function(family)
	local decor = decors[family]
	local holder = holders[family]
	if not decor or not holder or not holder.kbsPlace then return end
	decor.percent:SetText(L.ALERT_PERCENT:format(math.floor(holder.kbsPlace.scale * 100 + 0.5)))
end

local function Decor(family)
	local decor = decors[family]
	if decor then return decor end
	local holder = Holder(family)
	decor = Views().PlaceDecor(holder, L[FAMILY_LABEL[family]])
	pcall(decor.RegisterForDrag, decor, "LeftButton")
	decor:SetScript("OnDragStart", function()
		if placing then pcall(holder.StartMoving, holder) end
	end)
	decor:SetScript("OnDragStop", function()
		pcall(holder.StopMovingOrSizing, holder)
		if placing then Util.Guard("alerts-drop", Dropped, family) end
	end)
	pcall(decor.EnableMouseWheel, decor, true)
	decor:SetScript("OnMouseWheel", function(_, delta)
		if not placing or type(delta) ~= "number" then return end
		local _, _, scale = Alerts.Place(family)
		Alerts.ScalePlace(family, scale + delta * Alerts.SCALE_STEP)
	end)
	decor.default:SetScript("OnClick", function() Alerts.ResetPlace(family) end)
	decor.grip:SetScript("OnMouseDown", function() Util.Guard("alerts-grip", GripStart, family) end)
	decor.grip:SetScript("OnMouseUp", function() Util.Guard("alerts-grip", GripStop) end)
	decors[family] = decor
	return decor
end

-- What shows goes back to wait, for the placing.
local function Pause()
	if showing then
		local entry = showing
		showing = nil
		entry.token = nil
		entry.view:Hide()
		table.insert(queue, 1, entry.item)
	end
	if band then
		local entry = band
		if entry.secure then DisarmSecure(entry.secure) end
		band = nil
		entry.token = nil
		entry.view:Hide()
		table.insert(bandQueue, 1, entry.item)
	end
	if window then
		local entry = window
		if entry.secure then DisarmSecure(entry.secure) end
		window = nil
		entry.token = nil
		entry.view:Hide()
		table.insert(windowQueue, 1, entry.item)
	end
	ShelveClaim()
	while #sides > 0 do EndSide(sides[1]) end
end

function Alerts.Placing()
	return placing
end

-- The placing mode: out of combat, the screen darkened, an example of each
-- family where it goes, to drag, and to resize by its corner or the wheel.
function Alerts.StartPlacement()
	if placing then return true end
	if InCombat() then
		ns.Print(L.ALERT_PLACE_COMBAT)
		return false
	end
	Pause()
	placing = true
	if not placeUI then
		placeUI = { overlay = Views().PlaceOverlay(UIParent), bar = Views().PlaceBar(UIParent) }
		placeUI.bar.done:SetScript("OnClick", function() Alerts.StopPlacement() end)
	end
	placeUI.overlay:Show()
	placeUI.bar:Show()
	for _, family in ipairs(Alerts.FAMILIES) do
		local holder = Holder(family)
		-- Over the darkened screen, the claim card too while it is placed;
		-- its level back after, among the game's frames.
		if STRATA[family] == "MEDIUM" then
			if holder.kbsLevel == nil then holder.kbsLevel = Get(holder.GetFrameLevel, holder) end
			pcall(holder.SetFrameStrata, holder, "HIGH")
		end
		pcall(holder.SetFrameLevel, holder, 20)
		Views().Get(SAMPLE[family], holder):Show(SampleData(family), true)
		Decor(family):Show()
		RefreshDecor(family)
	end
	ns.Count("alerts.placing")
	return true
end

-- Done (or a fight): what was done is kept (it is saved as it goes).
function Alerts.StopPlacement()
	if not placing then return false end
	placing = false
	GripStop()
	for _, family in ipairs(Alerts.FAMILIES) do
		if decors[family] then decors[family]:Hide() end
		local view = Views().Peek(SAMPLE[family])
		if view then view:Hide() end
		local holder = holders[family]
		if holder then
			pcall(holder.SetFrameStrata, holder, STRATA[family] or "HIGH")
			if type(holder.kbsLevel) == "number" then pcall(holder.SetFrameLevel, holder, holder.kbsLevel) end
		end
	end
	if placeUI then
		placeUI.overlay:Hide()
		placeUI.bar:Hide()
	end
	SchedulePump(Alerts.GAP)
	NextBandSoon()
	NextWindowSoon()
	NextClaimSoon()
	return true
end

Alerts.StartPlacing, Alerts.StopPlacing = Alerts.StartPlacement, Alerts.StopPlacement

--------------------------------------------------------------------------------
-- Tests (Essais)
--
-- Made-up names and numbers; nothing written, nothing sent; marked "Essai";
-- played even when the animation is off. Those with real = true go through
-- the real game. The bounty demo and the mailbox test belong to the bounty
-- screens: Alerts.SetTestAction gives them their action.
--------------------------------------------------------------------------------

local GOLD = 10000
local GROKMAR = { name = "Grokmar Sangfroid", race = "Orc", sex = 2, class = "WARRIOR", level = 51, con = "D" }
local ZULKESH = { name = "Zul'kesh Lamevive", race = "Troll", sex = 2, class = "SHAMAN", level = 49, con = "F" }
local KRAGGA = { name = "Kragga Dentfendue", race = "Orc", sex = 3, class = "ROGUE", level = 50, con = "F" }
local MEMBERS = {
	{ name = "Garance Morvel", race = "Human", sex = 3, class = "MAGE" },
	{ name = "Brom Ferrecuir", race = "Dwarf", sex = 2, class = "WARRIOR" },
	{ name = "Tibal Rouillard", race = "Gnome", sex = 2, class = "WARLOCK" },
	{ name = "Ysolde Valbrune", race = "NightElf", sex = 3, class = "DRUID" },
	{ name = "Odo Farrow", race = "Human", sex = 2, class = "PRIEST" },
}
-- A raid: ten kills in twenty seconds, killing blows or not.
local RAID = {
	{ 0, true, GROKMAR }, { 1.5, false, ZULKESH },
	{ 1.9, true, { name = "Thaurok Brisecrane", race = "Tauren", sex = 2, class = "WARRIOR" } },
	{ 4.2, false, { name = "Morbec Ronceval", race = "Scourge", sex = 2, class = "ROGUE" } },
	{ 6, false, { name = "Vesperine Noirval", race = "BloodElf", sex = 3, class = "PRIEST" } },
	{ 7.5, true, { name = "Elandor Cendrelune", race = "BloodElf", sex = 2, class = "MAGE" } },
	{ 10, false, { name = "Bakou Tranchefer", race = "Troll", sex = 2, class = "HUNTER" } },
	{ 12.4, false, { name = "Nefra Sombreval", race = "Scourge", sex = 3, class = "WARLOCK" } },
	{ 15.8, true, { name = "Murgoth Crocdur", race = "Orc", sex = 2, class = "WARRIOR" } },
	{ 19, false, { name = "Tarzhul Mordelame", race = "Orc", sex = 2, class = "SHAMAN" } },
}

local function Copy(source, extra)
	local copy = {}
	for key, value in pairs(source) do copy[key] = value end
	for key, value in pairs(extra or {}) do copy[key] = value end
	return copy
end

local function TestKill(enemy, blow, kills, deaths, groupSize)
	return Copy(enemy, { test = true, blow = blow, kills = kills, deaths = deaths, zone = L.TEST_ZONE_NAME, groupSize = groupSize or 0 })
end

local function TestClaim(mode, level)
	local me = Identity.me.tail or "test-me"
	return {
		key = "test." .. mode, t = Now(), number = mode == "k" and 2 or 1, level = level or "witnessed", zone = L.TEST_ZONE_NAME,
		hunter = me, hunterOrFirst = me,
		beneficiaries = { { tail = me, how = "kb", hunter = true }, { tail = "test-brom", how = "ast", hunter = false } },
		names = { [me] = Identity.me.name or "?", ["test-brom"] = MEMBERS[2].name },
		pot = { ["test-odo"] = 30 * GOLD, ["test-rhea"] = 20 * GOLD }, owed = {},
		bounty = { id = "test", target = "test-grokmar", name = GROKMAR.name, race = GROKMAR.race, sex = GROKMAR.sex,
			class = GROKMAR.class, copper = 30 * GOLD, mode = mode, max = mode == "k" and 5 or 1, poster = "test-odo" },
	}
end

local function TestFallen(count)
	local members = {}
	if count == 1 then
		members[1] = MEMBERS[2]
	else
		for index = 1, count do members[index] = MEMBERS[index] end
	end
	local owed = {}
	for index = 1, count do owed[index] = math.floor(45 * GOLD / count) end
	return Copy(KRAGGA, { test = true, members = members, owed = owed })
end

local function TestBand(kind, extra)
	return Copy(GROKMAR, Copy({ test = true, fake = true, target = "test-grokmar", total = 50 * GOLD, mode = "k" }, extra))
end

local function Feed(kind, data)
	ns.Print(("|cff999999[%s]|r %s"):format(L.TEST_FEED_TAG, Views().FeedLine(kind, data)))
end

local function Me()
	local me = Identity.me
	return { member = me.name or "?", memberClass = me.class, memberLevel = type(me.level) == "number" and me.level or nil }
end

-- The real target, treated as a bounty target for a minute: the real claw on
-- its plate, the real band, the real Cibler; nothing goes to the guild.
local function RealTarget()
	if not InWorld() then
		ns.Print(L.TEST_NOT_WORLD)
		return false
	end
	local watch = ns.BountyWatch
	local tail = Util.Tail(Identity.PlainGuid("target"))
	if not watch or not tail or Get(UnitIsPlayer, "target") ~= true then
		ns.Print(L.TEST_NO_TARGET)
		return false
	end
	watch.testTail = tail
	local name = Get(GetUnitName, "target", true)
	ns.Print(L.TEST_TARGET_ON:format(type(name) == "string" and name ~= Util.SECRET and name or "?"))
	local untilAt = Clock() + Alerts.TEST_TARGET_LIFE
	local before = nearHeard
	watch.Look("target", "target")
	if nearHeard == before then ns.Print(L.TEST_TARGET_GAP) end
	local function Keep()
		if watch.testTail ~= tail then return end
		if Clock() >= untilAt then
			watch.testTail = nil
			return
		end
		if Util.Tail(Identity.PlainGuid("target")) == tail then watch.Look("target", "target") end
		Util.After(2, "alerts-test-target", Keep)
	end
	Util.After(2, "alerts-test-target", Keep)
	return true
end

-- A claim alone: its stamp with a real screenshot, then the card that asks
-- to validate it.
local function ClaimTest()
	Alerts.OnBountyKill(TestClaim("1", "alone"), nil, { test = true, shot = true, banner = false })
	Util.After(Alerts.SHOWN.stamp + 1, "alerts-test-claim", function()
		local full, short = DoubtLines({ "DOUBT_NO_WITNESS", "DOUBT_NEVER_WITNESSED" })
		Alerts.Claim({
			test = true, key = "test-claim", hunter = MEMBERS[2].name, name = GROKMAR.name, t = Now(), doubts = full, short = short,
		})
	end)
	return true
end

local TESTS = {}
local extraActions = {}

local function Def(group, column, name, label, run, real)
	TESTS[#TESTS + 1] = { group = group, column = column, name = name, label = label, run = run, real = real }
end

-- The left column: my kills, the podium, the banner queue, the kill feed;
-- the right one: the bounty heads and the bounty circuit. Groups come in
-- that order, left and right in turn.
Def("TEST_GROUP_KILLS", 1, "kill", "TEST_KILL", function() return Alerts.QueueKill(TestKill(GROKMAR, true, 3, 1), true) end)
Def("TEST_GROUP_KILLS", 1, "assist", "TEST_ASSIST", function() return Alerts.QueueKill(TestKill(GROKMAR, false, 3, 1), true) end)
Def("TEST_GROUP_KILLS", 1, "double", "TEST_DOUBLE", function()
	Alerts.QueueKill(TestKill(GROKMAR, true, 3, 1), true)
	return Alerts.QueueKill(TestKill(ZULKESH, true, 1, 0), true)
end)
for _, count in ipairs({ 3, 5, 7, 10, 15 }) do
	Def("TEST_GROUP_KILLS", 1, "spree" .. count, { "TEST_SPREE", count }, function()
		Alerts.Banner("spree", { test = true, count = count, tier = ns.Moments.Tier(count) })
		return true
	end)
end
-- The nemesis and the prey of a test speak as the setting would: of the
-- week when the week is what counts (1.0.10).
local function TestWeek()
	return ns.Moments ~= nil and ns.Moments.RivalPeriod() == "week" or nil
end
Def("TEST_GROUP_KILLS", 1, "nemesis", "TEST_NEMESIS", function()
	Alerts.Banner("nemesis", Copy(KRAGGA, { test = true, killsBefore = 3, kills = 4, deaths = 4, week = TestWeek() }))
	return true
end)
Def("TEST_GROUP_KILLS", 1, "prey", "TEST_PREY", function()
	Alerts.Banner("prey", Copy(ZULKESH, { test = true, count = 7, week = TestWeek() }))
	return true
end)

Def("TEST_GROUP_BOUNTIES", 2, "wononce", "TEST_WON_ONCE", function()
	return Alerts.OnBountyKill(TestClaim("1"), nil, { test = true })
end)
Def("TEST_GROUP_BOUNTIES", 2, "woneach", "TEST_WON_EACH", function()
	return Alerts.OnBountyKill(TestClaim("k"), nil, { test = true })
end)
Def("TEST_GROUP_BOUNTIES", 2, "near", "TEST_NEAR", function() return Alerts.Band("near", TestBand("near", { level = 51 })) ~= nil end)
Def("TEST_GROUP_BOUNTIES", 2, "zone", "TEST_ZONE", function()
	return Alerts.Band("zone", TestBand("zone", { how = "killedUs", victim = MEMBERS[5].name, ago = 120, mapID = 0, x = 0.45, y = 0.62,
		mode = "1" })) ~= nil
end)
for _, spec in ipairs({ { "seen", "TEST_SEEN", true }, { "seenlayer", "TEST_SEEN_LAYER", false } }) do
	Def("TEST_GROUP_BOUNTIES", 2, spec[1], spec[2], function()
		local member = MEMBERS[3]
		return Alerts.Band("seen", TestBand("seen", { how = "seen", by = member.name, byRace = member.race, bySex = member.sex,
			byClass = member.class, ago = 20, zone = L.TEST_ZONE_OTHER, mapID = 0, x = 0.45, y = 0.62, same = spec[3] or nil })) ~= nil
	end)
end
Def("TEST_GROUP_BOUNTIES", 2, "plates", "TEST_PLATES", function()
	Alerts.Window("plates", { test = true, key = "test-plates" })
	return true
end)
for _, count in ipairs({ 1, 3, 5 }) do
	Def("TEST_GROUP_BOUNTIES", 2, "fallen" .. count, count == 1 and "TEST_FALLEN_ONE" or { "TEST_FALLEN_MANY", count }, function()
		Alerts.Banner("targetFallen", TestFallen(count))
		return true
	end)
end
Def("TEST_GROUP_BOUNTIES", 2, "camp", "TEST_CAMP", function()
	Alerts.Window("camp", Copy(GROKMAR, { test = true, key = "test-camp", tail = "test-grokmar", deaths = 3, minutes = 6,
		zone = L.TEST_ZONE_OTHER, others = 0 }))
	return true
end)

Def("TEST_GROUP_PODIUM", 1, "podium1", "TEST_PODIUM_1", function()
	Alerts.Banner("podiumUp", { test = true, place = 1, old = 2, passed = { MEMBERS[2].name } })
	return true
end)
Def("TEST_GROUP_PODIUM", 1, "podium2", "TEST_PODIUM_2", function()
	Alerts.Banner("podiumUp", { test = true, place = 2, old = 4, passed = { MEMBERS[4].name, MEMBERS[3].name } })
	return true
end)
Def("TEST_GROUP_PODIUM", 1, "podium3", "TEST_PODIUM_3", function()
	Alerts.Banner("podiumUp", { test = true, place = 3, old = 5, passed = { "Aubin Corbelac" } })
	return true
end)
Def("TEST_GROUP_PODIUM", 1, "podiumdown", "TEST_PODIUM_DOWN", function()
	Alerts.Banner("podiumDown", { test = true, old = 3, place = 4, by = MEMBERS[3].name, missing = 2 })
	return true
end)

Def("TEST_GROUP_CIRCUIT", 2, "demo", "TEST_DEMO", nil)
Def("TEST_GROUP_CIRCUIT", 2, "mytarget", "TEST_MY_TARGET", RealTarget, true)
Def("TEST_GROUP_CIRCUIT", 2, "claim", "TEST_CLAIM", ClaimTest, true)
Def("TEST_GROUP_CIRCUIT", 2, "mail", "TEST_MAIL", nil, true)
Def("TEST_GROUP_CIRCUIT", 2, "join", "TEST_JOIN", function()
	local asker = MEMBERS[1]
	Alerts.Window("join", { test = true, fake = true, key = "test-join", from = asker.name, race = asker.race, sex = asker.sex,
		class = asker.class, target = "test-grokmar", name = GROKMAR.name, targetRace = GROKMAR.race, targetSex = GROKMAR.sex,
		targetClass = GROKMAR.class, ago = 60 })
	return true
end)

Def("TEST_GROUP_QUEUE", 1, "five", "TEST_FIVE", function()
	Alerts.QueueKill(TestKill(GROKMAR, true, 3, 1), true)
	Alerts.Banner("prey", Copy(ZULKESH, { test = true, count = 7, week = TestWeek() }))
	Alerts.Banner("spree", { test = true, count = 5, tier = ns.Moments.Tier(5) })
	Alerts.Banner("nemesis", Copy(KRAGGA, { test = true, killsBefore = 3, kills = 4, deaths = 4, week = TestWeek() }))
	return Alerts.OnBountyKill(TestClaim("k"), nil, { test = true, stamp = false })
end)
Def("TEST_GROUP_QUEUE", 1, "raid", "TEST_RAID", function()
	local member = MEMBERS[1]
	for _, step in ipairs(RAID) do
		Util.After(step[1], "alerts-test-raid", function()
			Feed("kill", { member = member.name, memberClass = member.class, memberLevel = 52, name = step[3].name, class = step[3].class,
				kills = 1, deaths = 0, zone = L.TEST_ZONE_NAME })
			Alerts.QueueKill(TestKill(step[3], step[2], 1, 0, 10), true)
		end)
	end
	return true
end)

Def("TEST_GROUP_FEED", 1, "feedkill", "TEST_FEED_KILL", function()
	Feed("kill", Copy(Me(), { name = GROKMAR.name, class = GROKMAR.class, level = GROKMAR.level, con = GROKMAR.con, kills = 3, deaths = 1,
		zone = L.TEST_ZONE_NAME }))
	return true
end)
Def("TEST_GROUP_FEED", 1, "feeddeath", "TEST_FEED_DEATH", function()
	Feed("death", Copy(Me(), { name = KRAGGA.name, class = KRAGGA.class, level = KRAGGA.level, con = KRAGGA.con, kills = 1, deaths = 4,
		zone = L.TEST_ZONE_NAME }))
	return true
end)
Def("TEST_GROUP_FEED", 1, "feedmatch", "TEST_FEED_MATCH", function()
	Feed("match", Copy(Me(), { zone = L.TEST_ZONE_BG, hk = 12, kb = 3, deaths = 4 }))
	return true
end)
Def("TEST_GROUP_FEED", 1, "guildkill", "TEST_GUILD_KILL", function()
	local member = MEMBERS[1]
	local data = { test = true, member = member.name, memberClass = member.class, memberLevel = 52, name = ZULKESH.name,
		class = ZULKESH.class, level = ZULKESH.level, con = ZULKESH.con, kills = 2, deaths = 0, zone = L.TEST_ZONE_NAME }
	Feed("kill", data)
	Alerts.Side(data)
	return true
end)

local function Label(label)
	if type(label) == "table" then return L[label[1]]:format(label[2]) end
	return L[label]
end

-- The tests, for the Essais tab and /kbs essai: { group, column, name,
-- label, real } in the panel's order.
function Alerts.TestNames()
	local list = {}
	for _, test in ipairs(TESTS) do
		list[#list + 1] = { group = L[test.group], column = test.column, name = test.name, label = Label(test.label), real = test.real }
	end
	return list
end

-- An action for a test this file leaves to another ("demo", "mail").
function Alerts.SetTestAction(name, fn)
	extraActions[name] = Util.Fn(fn)
end

local function FindTest(name)
	if type(name) ~= "string" then return nil end
	local wanted = name:lower():gsub("^%s+", ""):gsub("%s+$", "")
	local folded = Util.Fold(wanted)
	for _, test in ipairs(TESTS) do
		if test.name == wanted or Util.Fold(Label(test.label)) == folded then return test end
	end
	return nil
end

-- Plays a test. True for a test known (played, or told why not), false for
-- a name no test has; the second value says whether it played.
function Alerts.Test(name)
	local test = FindTest(name)
	if not test then return false, false end
	local run = extraActions[test.name] or test.run
	if not run then
		ns.Print(L.TEST_NOT_READY)
		return true, false
	end
	local ok, played = pcall(run)
	if not ok then
		if ns.Error then pcall(ns.Error, "alerts-test:" .. test.name, played) end
		return true, false
	end
	return true, played ~= false
end

--------------------------------------------------------------------------------
-- What shows and what waits (tests, /kbs debug)
--------------------------------------------------------------------------------

local function Shown(entry)
	if not entry then return nil end
	return { kind = entry.kind, data = entry.data, texts = entry.view.texts, secure = entry.secure, closing = entry.closing }
end

local function Kinds(list)
	local kinds = {}
	for index, item in ipairs(list) do kinds[index] = item.kind end
	return kinds
end

function Alerts.Current()
	return { banner = Shown(showing), band = Shown(band), window = Shown(window), claim = Shown(claimCard), sides = #sides }
end

function Alerts.Waiting()
	local order = {}
	for _, item in ipairs(queue) do order[#order + 1] = item end
	table.sort(order, function(a, b)
		if a.prio ~= b.prio then return a.prio > b.prio end
		return a.seq < b.seq
	end)
	return { banner = Kinds(order), band = Kinds(bandQueue), window = Kinds(windowQueue), claim = Kinds(claimQueue) }
end

--------------------------------------------------------------------------------
-- Wiring
--------------------------------------------------------------------------------

ns.Hook("OwnKill", function(p) Alerts.QueueKill(p) end)

ns.Hook("KillSpree", function(p)
	if type(p) ~= "table" or not (Alerts.Enabled("spree") and InWorld()) then return end
	Alerts.Banner("spree", { count = p.count, tier = p.tier })
end)

ns.Hook("NemesisKill", function(p)
	if type(p) ~= "table" or not (Alerts.Enabled("nemesis") and InWorld()) then return end
	Alerts.Banner("nemesis", { tail = p.tail, name = p.name, race = p.race, sex = p.sex, class = p.class, kills = p.kills,
		killsBefore = p.killsBefore, deaths = p.deaths, week = p.week })
end)

ns.Hook("FavoritePreyKill", function(p)
	if type(p) ~= "table" or not (Alerts.Enabled("prey") and InWorld()) then return end
	Alerts.Banner("prey", { tail = p.tail, name = p.name, race = p.race, sex = p.sex, class = p.class, count = p.count, week = p.week })
end)

ns.Hook("PodiumEnter", function(p)
	if type(p) ~= "table" or not (Alerts.Enabled("podiumUp") and InWorld()) then return end
	Alerts.Banner("podiumUp", { place = p.place, old = p.old, passed = p.passed })
end)

ns.Hook("PodiumLeave", function(p)
	if type(p) ~= "table" or not (Alerts.Enabled("podiumDown") and InWorld()) then return end
	Alerts.Banner("podiumDown", { old = p.old, place = p.place, by = p.by, missing = p.missing })
end)

ns.Hook("GuildKill", function(p)
	if type(p) ~= "table" or not (Alerts.Enabled("guildKill") and InWorld()) or not p.name then return end
	if InCombat() and Prefs.Get("animInCombat") == false then return end
	Alerts.Side(p)
end)

ns.Hook("BountyKill", function(claim, me) Alerts.OnBountyKill(claim, me) end)
ns.Hook("BountyTargetDown", function(claim) Alerts.OnTargetDown(claim) end)
ns.Hook("BountyNear", Alerts.OnNear)
ns.Hook("BountyPlate", function(unit, bounty) Alerts.PlateClaw(unit, bounty) end)
ns.Hook("BountySeen", Alerts.OnSeen)
ns.Hook("BountyInZone", Alerts.OnInZone)
ns.Hook("CampProposal", Alerts.OnCamp)
ns.Hook("BountyJoinAsk", Alerts.OnJoinAsk)
ns.Hook("BountyPlatesPrompt", function() Alerts.Window("plates", { key = "plates" }) end)
ns.Hook("ClaimToValidate", Alerts.OnClaim)
ns.Hook("BountiesChanged", function() Alerts.OnBountiesChanged() end)

-- The protected buttons are made at login, out of combat as a rule.
ns.Hook("Login", function()
	if not InCombat() then
		SecureButton("target")
		SecureButton("invite")
	end
end)

ns.Hook("EnteringWorld", OnWhere)
ns.On("ZONE_CHANGED_NEW_AREA", OnWhere)
ns.On("PLAYER_REGEN_DISABLED", OnCombatStart)
ns.On("PLAYER_REGEN_ENABLED", OnCombatEnd)
ns.On("NAME_PLATE_UNIT_REMOVED", function(unit) Alerts.PlateGone(unit) end)
ns.On("UI_SCALE_CHANGED", ReplaceAll)
ns.On("DISPLAY_SIZE_CHANGED", ReplaceAll)

ns.Hook("Debug", function()
	local waiting = Alerts.Waiting()
	local function Of(entry) return entry and entry.kind or "none" end
	local target, invite = Alerts.Secure("target"), Alerts.Secure("invite")
	ns.Print(("alerts: banner %s, %d waiting; band %s, %d waiting; window %s, %d waiting; claim %s, %d waiting; side cards %d; placing %s"):format(
		Of(showing), #waiting.banner, Of(band), #waiting.band, Of(window), #waiting.window, Of(claimCard), #waiting.claim, #sides,
		tostring(placing)))
	ns.Print(("alerts: secure target %s, invite %s, last sound %s"):format(target and tostring(target.shown) or "none",
		invite and tostring(invite.shown) or "none", tostring(Alerts.lastSound)))
	NoteScreen()
	local screen = ns.db and type(ns.db.debug) == "table" and ns.db.debug.screen or {}
	local x, y, scale = Alerts.Place("banner")
	ns.Print(("alerts: screen %s x %s, scale %s (effective %s), physical %s x %s; banner at %d, %d, %d %% (%s)"):format(
		tostring(screen.width), tostring(screen.height), tostring(screen.scale), tostring(screen.effective),
		tostring(screen.physicalWidth), tostring(screen.physicalHeight), x, y, scale * 100,
		Places().banner and "moved" or "default"))
end)
