local _, ns = ...

--------------------------------------------------------------------------------
-- What each moment draws
--
-- One view per kind of alert, built once and shown again and again: a frame
-- laid out like the mockups (dist/design/ui/animations), filled with the
-- moment's names and numbers, played with the game's animation system
-- (translation, scale, rotation, alpha, additive glow). Every region rests
-- in its final state; its animation group takes it there from its start. A
-- client that plays no animation (the test client, or a call the game
-- refuses) still shows the whole moment, only without motion. Every client
-- call that may not exist is guarded.
--
-- The banner is the game's own art (atlas BossBanner-*). Our art (La Meute:
-- claws, seal, purse, coin, femur, teddy bear, metal claw, leather strips,
-- rings) is TGA files in Media/Alerts, every path in TEXTURES: a key whose
-- file is not shipped is false, and its regions get a flat colour instead
-- (the game draws a missing file as a green square). Strokes at an angle are
-- the game's Line regions, which lay a texture between two points.
--
-- Coordinates are the mockups': the centre banners on a canvas 760 wide (x
-- from its left, y down from its top, CX its middle), the bands and the
-- windows from their top left. A view's texts are kept in view.texts too,
-- for the tests.
--------------------------------------------------------------------------------

local Util = ns.Util
local Theme = ns.Theme
local L = ns.L

local Views = ns.AlertViews or {}
ns.AlertViews = Views

local MEDIA = "Interface\\AddOns\\KilledBySavages\\Media\\Alerts\\"
Views.MEDIA = MEDIA

-- Every texture of our own, by key; false while its file is not shipped.
Views.TEXTURES = {
	clawStroke = MEDIA .. "claw-stroke",
	slashes = MEDIA .. "slashes",
	metalStroke = MEDIA .. "metal-stroke",
	metalGlow = MEDIA .. "metal-stroke-glow",
	metalSpec = MEDIA .. "metal-stroke-spec",
	sealDisc = MEDIA .. "seal-disc",
	logoClaw1 = MEDIA .. "logo-claw-1",
	logoClaw2 = MEDIA .. "logo-claw-2",
	logoClaw3 = MEDIA .. "logo-claw-3",
	rays = MEDIA .. "rays",
	femur = MEDIA .. "femur",
	teddyBody = MEDIA .. "teddy-body",
	teddyHeadRoll = MEDIA .. "teddy-head-roll",   -- the head, moved down to the middle of its texture: it turns about it
	teddyNeck = MEDIA .. "teddy-neck",
	stuffing = MEDIA .. "stuffing",
	tuft = MEDIA .. "tuft",
	purseBody = MEDIA .. "purse-body",
	purseTop = MEDIA .. "purse-top",
	purseMouth = MEDIA .. "purse-mouth",
	coin = MEDIA .. "coin",
	hide = MEDIA .. "hide",
	windowBorder = MEDIA .. "window-border",
	seam = MEDIA .. "seam",
	stripNear = MEDIA .. "strip-near",
	stripSeen = MEDIA .. "strip-seen",
	stripZone = MEDIA .. "strip-zone",
	stripJoin = MEDIA .. "strip-join",
	pin = MEDIA .. "pin",
	placeFrame = MEDIA .. "place-frame",
	grip = MEDIA .. "grip",
	faceRingBone = MEDIA .. "face-ring-bone",
	faceRingBlood = MEDIA .. "face-ring-blood",
	circleMask = MEDIA .. "circle-mask",
	tallyMark = MEDIA .. "tally-mark",
	tallyStrike = MEDIA .. "tally-strike",
	logo = "Interface\\AddOns\\KilledBySavages\\Media\\Logo",   -- the addon's own logo, shipped already
}
-- The game's own round mask, should circle-mask not be shipped.
Views.GAME_MASK = "Interface\\CharacterFrame\\TempPortraitAlphaMask"

-- What stands in for a texture not shipped: a flat colour, or nothing.
local CLEAR = { 0, 0, 0, 0 }
local PLACEHOLDER = {
	default = { 0.5, 0.1, 0.1, 0.8 },
	clawStroke = { 0.6, 0.06, 0.08, 0.9 }, slashes = { 0.6, 0.06, 0.08, 0.5 },
	metalStroke = { 0.8, 0.8, 0.8, 0.9 }, metalGlow = CLEAR, metalSpec = CLEAR,
	sealDisc = { 0.6, 0.1, 0.12, 1 }, logoClaw1 = CLEAR, logoClaw2 = CLEAR, logoClaw3 = CLEAR, rays = CLEAR,
	femur = { 0.9, 0.86, 0.78, 1 },
	teddyBody = { 0.55, 0.36, 0.2, 1 }, teddyHeadRoll = { 0.6, 0.4, 0.22, 1 }, teddyNeck = CLEAR,
	stuffing = { 0.95, 0.95, 0.9, 1 }, tuft = { 0.95, 0.95, 0.9, 1 },
	purseBody = { 0.5, 0.3, 0.15, 1 }, purseTop = { 0.45, 0.28, 0.14, 1 }, purseMouth = { 0.85, 0.7, 0.2, 1 },
	coin = { 0.95, 0.78, 0.2, 1 },
	hide = { 0.2, 0.14, 0.09, 0.97 }, windowBorder = CLEAR, seam = CLEAR,
	stripNear = { 0.2, 0.14, 0.09, 0.95 }, stripSeen = { 0.2, 0.14, 0.09, 0.95 },
	stripZone = { 0.2, 0.14, 0.09, 0.95 }, stripJoin = { 0.2, 0.14, 0.09, 0.95 },
	pin = { 0.6, 0.1, 0.12, 1 }, placeFrame = { 0.9, 0.75, 0.3, 0.25 }, grip = { 0.9, 0.77, 0.44, 1 },
	faceRingBone = CLEAR, faceRingBlood = CLEAR, tallyMark = { 0.94, 0.89, 0.8, 1 }, tallyStrike = { 0.94, 0.89, 0.8, 1 },
}

local C = {
	bone = { 0.937, 0.894, 0.8 }, sand = { 0.788, 0.718, 0.588 }, muted = { 0.584, 0.518, 0.404 },
	gold = { 0.91, 0.769, 0.439 }, blood = { 0.878, 0.416, 0.4 }, rose = { 0.941, 0.843, 0.784 },
	dim = { 0.812, 0.769, 0.69 }, claw = { 1, 0.1, 0.16 }, clawDull = { 0.9, 0.09, 0.15 },
	lastMark = { 1, 0.604, 0.541 }, sealClaw = { 0.949, 0.914, 0.863 }, rays = { 0.914, 0.863, 0.753 },
}
Views.COLORS = C

local METAL = {
	gold = { body = { 0.933, 0.765, 0.353 }, glow = { 1, 0.788, 0.302 }, spec = { 1, 0.957, 0.8 } },
	silver = { body = { 0.827, 0.859, 0.894 }, glow = { 0.788, 0.863, 1 }, spec = { 1, 1, 1 } },
	bronze = { body = { 0.894, 0.62, 0.376 }, glow = { 1, 0.624, 0.333 }, spec = { 1, 0.886, 0.769 } },
	tarnished = { body = { 0.631, 0.51, 0.404 }, glow = { 0.55, 0.42, 0.33 }, spec = { 0.8, 0.72, 0.64 } },
}
local PLACE_METAL = { "gold", "silver", "bronze" }

local CX = 380                    -- the middle of the banners' canvas
Views.CX = CX

-- The families of alerts and their size: the frames the placing moves.
Views.SIZES = { banner = { 460, 240 }, band = { 500, 110 }, window = { 480, 230 }, claim = { 300, 104 } }
Views.FAMILY = {
	kill = "banner", spree = "banner", nemesis = "banner", prey = "banner", podiumUp = "banner", podiumDown = "banner",
	bountyWon = "banner", stamp = "banner", targetFallen = "banner",
	near = "band", seen = "band", zone = "band",
	camp = "window", join = "window", plates = "window",
	claim = "claim",
}

--------------------------------------------------------------------------------
-- Words
--------------------------------------------------------------------------------

-- Gold as the board writes it; 0 is "for honour".
function Views.Money(copper)
	copper = math.floor(tonumber(copper) or 0)
	if copper <= 0 then return L.ALERT_FOR_HONOR end
	if ns.UI and Util.Fn(ns.UI.Money) then
		local ok, text = pcall(ns.UI.Money, copper)
		if ok and type(text) == "string" then return text end
	end
	local gold, silver = math.floor(copper / 10000), math.floor(copper % 10000 / 100)
	local parts = {}
	if gold > 0 then parts[#parts + 1] = L.ALERT_GOLD:format(gold) end
	if silver > 0 then parts[#parts + 1] = L.ALERT_SILVER:format(silver) end
	if #parts == 0 then parts[1] = L.ALERT_COPPER:format(copper % 100) end
	return table.concat(parts, " ")
end

-- A span of time, "20 s", "2 min", and "il y a 2 min".
function Views.Span(seconds)
	seconds = math.max(0, math.floor(tonumber(seconds) or 0))
	if ns.UI and Util.Fn(ns.UI.Ago) then
		local ok, text = pcall(ns.UI.Ago, seconds)
		if ok and type(text) == "string" then return text end
	end
	if seconds < 60 then return L.ALERT_SECONDS:format(seconds) end
	if seconds < 3600 then return L.ALERT_MINUTES:format(math.floor(seconds / 60)) end
	return L.ALERT_HOURS:format(math.floor(seconds / 3600))
end

function Views.Ago(seconds)
	return L.ALERT_AGO:format(Views.Span(seconds))
end

-- "1st", "2nd"; in French "1er", "1re" (feminine: a place, a time), "2e".
function Views.Ordinal(n, feminine)
	n = math.floor(tonumber(n) or 0)
	if n == 1 then return feminine and L.ALERT_ORD_FIRST_F or L.ALERT_ORD_FIRST_M end
	local tens = n % 100
	if tens >= 11 and tens <= 13 then return L.ALERT_ORD_TH:format(n) end
	local last = n % 10
	if last == 1 then return L.ALERT_ORD_ST:format(n) end
	if last == 2 then return L.ALERT_ORD_ND:format(n) end
	if last == 3 then return L.ALERT_ORD_RD:format(n) end
	return L.ALERT_ORD_TH:format(n)
end

-- "A", "A et B", "A, B et C", "A, B, C et 2 autres" (one more is named).
function Views.List(names, max)
	local count = #names
	if count == 0 then return "" end
	if count == 1 then return names[1] end
	max = max or 3
	if count > max + 1 then
		return L.ALERT_AND_MORE:format(table.concat(names, L.ALERT_LIST_SEP, 1, max), count - max)
	end
	return L.ALERT_AND:format(table.concat(names, L.ALERT_LIST_SEP, 1, count - 1), names[count])
end

-- The first name of "First Last".
function Views.First(name)
	if type(name) ~= "string" then return "?" end
	return name:match("^(%S+)") or name
end

function Views.Capitalize(text)
	return (tostring(text or ""):gsub("^%l", string.upper))
end

-- The words of a key that has a male, a female and an unknown form.
function Views.Sexed(base, sex)
	if sex == 3 then return L[base .. "_F"] end
	if sex == 2 then return L[base .. "_M"] end
	return L[base .. "_X"]
end

-- The score between me and an enemy, my kills first: "tu mènes 3 - 1",
-- "4 - 4, à égalité", "elle mène 1 - 3"; past: "elle menait 3 - 4".
function Views.Score(kills, deaths, sex, past)
	kills, deaths = kills or 0, deaths or 0
	if kills > deaths then return (past and L.ALERT_SCORE_LED or L.ALERT_SCORE_LEAD):format(kills, deaths) end
	if kills == deaths then return L.ALERT_SCORE_TIE:format(kills, deaths) end
	local key
	if sex == 3 then
		key = past and "ALERT_SCORE_SHE_LED" or "ALERT_SCORE_SHE_LEADS"
	elseif sex == 2 then
		key = past and "ALERT_SCORE_HE_LED" or "ALERT_SCORE_HE_LEADS"
	else
		key = past and "ALERT_SCORE_THEY_LED" or "ALERT_SCORE_THEY_LEAD"
	end
	return L[key]:format(kills, deaths)
end

-- A position on its zone's map, as the map shows it: 45, 62.
function Views.Coords(x, y)
	if type(x) ~= "number" or type(y) ~= "number" or x < 0 or x > 1 or y < 0 or y > 1 then return nil end
	return math.floor(x * 100 + 0.5), math.floor(y * 100 + 0.5)
end

-- "30/11 à 21:47", in the player's own time.
function Views.When(t, year)
	if type(t) ~= "number" or not Util.Fn(date) then return "" end
	return L.ALERT_DATE_AT:format(date(year and "%d/%m/%Y" or "%d/%m", t), date("%H:%M", t))
end

-- A name in its class colour, and the level after it as the kill feed writes
-- them (UI/Killfeed.lua): the enemy's in the colour the game rated it with,
-- its skull for a level the game hid.
local function Coloured(name, classFile)
	if type(classFile) ~= "string" then return name end
	local r, g, b = Theme.ClassColor(classFile)
	return ("|cff%02x%02x%02x%s|r"):format(r * 255 + 0.5, g * 255 + 0.5, b * 255 + 0.5, name)
end
Views.Coloured = Coloured

local CON_COLOR = {
	T = { "trivial", 0.50, 0.50, 0.50 }, E = { "standard", 0.25, 0.75, 0.25 }, F = { "difficult", 1.00, 0.82, 0.00 },
	D = { "verydifficult", 1.00, 0.50, 0.25 }, I = { "impossible", 1.00, 0.10, 0.10 },
}
local SKULL_ATLAS = "UI-HUD-UnitFrame-Target-HighLevelTarget_Icon"

local function LevelText(level, con)
	if con == "S" then
		local skull = Theme.HasAtlas(SKULL_ATLAS) and ("|A:%s:14:14|a"):format(SKULL_ATLAS) or L.KILLFEED_SKULL
		return " (" .. skull .. ")"
	end
	if type(level) ~= "number" or level < 1 then return "" end
	local spec = CON_COLOR[con]
	if not spec then return (" (%d)"):format(level) end
	local r, g, b = spec[2], spec[3], spec[4]
	local color = type(QuestDifficultyColors) == "table" and QuestDifficultyColors[spec[1]]
	if type(color) == "table" and type(color.r) == "number" and type(color.g) == "number" and type(color.b) == "number" then
		r, g, b = color.r, color.g, color.b
	end
	return (" (|cff%02x%02x%02x%d|r)"):format(r * 255 + 0.5, g * 255 + 0.5, b * 255 + 0.5, level)
end
Views.LevelText = LevelText

local function Amount(count, one, many)
	return (count == 1 and one or many):format(count)
end

-- A line of the kill feed: "kill", "death" or "match", from plain data
-- (member, memberClass, memberLevel, name, class, level, con, kills,
-- deaths, zone; hk, kb, deaths for a match).
function Views.FeedLine(kind, data)
	local member = Coloured(data.member or "?", data.memberClass) .. LevelText(data.memberLevel)
	if kind == "match" then
		local kills = Amount(data.hk or 0, L.KILLFEED_ONE_KILL, L.KILLFEED_N_KILLS)
		local blows = Amount(data.kb or 0, L.KILLFEED_ONE_BLOW, L.KILLFEED_N_BLOWS)
		local deaths = Amount(data.deaths or 0, L.KILLFEED_ONE_DEATH, L.KILLFEED_N_DEATHS)
		if data.zone then return L.KILLFEED_MATCH:format(member, data.zone, kills, blows, deaths) end
		return L.KILLFEED_MATCH_NOZONE:format(member, kills, blows, deaths)
	end
	local enemy = Coloured(data.name or "?", data.class) .. LevelText(data.level, data.con)
	local score = data.kills and ("%d-%d"):format(data.kills, data.deaths or 0) or nil
	local died = kind == "death"
	if score and data.zone then return (died and L.KILLFEED_DEATH or L.KILLFEED_KILL):format(member, enemy, score, data.zone) end
	if score then return (died and L.KILLFEED_DEATH_NOZONE or L.KILLFEED_KILL_NOZONE):format(member, enemy, score) end
	if data.zone then return (died and L.KILLFEED_DEATH_NOSCORE or L.KILLFEED_KILL_NOSCORE):format(member, enemy, data.zone) end
	return (died and L.KILLFEED_DEATH_BARE or L.KILLFEED_KILL_BARE):format(member, enemy)
end

--------------------------------------------------------------------------------
-- Animation: steps, and the groups made of them
--
-- A step starts at `at` seconds after the group plays and lasts `d`. All the
-- steps of a region run in one group, in parallel, each from its own delay:
-- the effect of a step that ended stays until the group ends (a jump and a
-- move back leave the region where it was), and the group keeps the alpha
-- of its last alpha step. Before playing, a region takes the alpha of its
-- first alpha step, so it is hidden until its delay is over.
--------------------------------------------------------------------------------

local function Fade(at, d, from, to, smooth)
	return { kind = "Alpha", at = at, d = d, from = from, to = to, smooth = smooth }
end

local function Grow(at, d, fx, fy, tx, ty, point, ox, oy, smooth)
	return { kind = "Scale", at = at, d = d, fx = fx, fy = fy, tx = tx, ty = ty, point = point, ox = ox, oy = oy, smooth = smooth }
end

local function Move(at, d, x, y, smooth)
	return { kind = "Translation", at = at, d = d, x = x, y = y, smooth = smooth }
end

local function Path(at, d, points, smooth)
	return { kind = "Path", at = at, d = d, points = points, smooth = smooth }
end

-- Nothing but time: the group lasts until then, and what moved stays moved.
local function Hold(at)
	return Move(at, 0.01, 0, 0)
end

local function PopIn(at, d)
	d = d or 0.3
	return { Fade(at, d * 0.6, 0, 1), Grow(at, d, 1.7, 1.7, 1, 1, nil, nil, nil, "OUT") }
end

local function Slam(at, d)
	d = d or 0.3
	return { Fade(at, d * 0.5, 0, 1), Grow(at, d, 2.2, 2.2, 1, 1, nil, nil, nil, "OUT") }
end

local function RiseIn(at)
	return { Fade(at, 0.25, 0, 1), Move(at, 0.01, 0, -12), Move(at + 0.01, 0.25, 0, 12, "OUT") }
end

local function FadeIn(at, d)
	return { Fade(at, d or 0.25, 0, 1) }
end

local function Slide(at, dx, dy, d)
	d = d or 0.3
	return { Fade(at, d, 0, 1), Move(at, 0.01, dx, dy), Move(at + 0.01, d, -dx, -dy, "OUT") }
end

local function Shake(at, amp)
	return {
		Move(at, 0.045, -amp, amp / 2), Move(at + 0.045, 0.06, 2 * amp, -amp), Move(at + 0.105, 0.06, -1.75 * amp, 0.75 * amp),
		Move(at + 0.165, 0.06, 1.25 * amp, -0.5 * amp), Move(at + 0.225, 0.075, -0.5 * amp, 0.25 * amp),
	}
end

local function NewGroup(region)
	if type(region) ~= "table" or not Util.Fn(region.CreateAnimationGroup) then return nil end
	local ok, group = pcall(region.CreateAnimationGroup, region)
	if not ok or type(group) ~= "table" then return nil end
	pcall(group.SetToFinalAlpha, group, true)
	return group
end

local function AddStep(group, step)
	local ok, anim = pcall(group.CreateAnimation, group, step.kind)
	if not ok or type(anim) ~= "table" then return nil end
	pcall(anim.SetDuration, anim, math.max(step.d or 0, 0.01))
	if (step.at or 0) > 0 then pcall(anim.SetStartDelay, anim, step.at) end
	if step.smooth then pcall(anim.SetSmoothing, anim, step.smooth) end
	local kind = step.kind
	if kind == "Alpha" then
		pcall(anim.SetFromAlpha, anim, step.from)
		pcall(anim.SetToAlpha, anim, step.to)
	elseif kind == "Scale" then
		pcall(anim.SetScaleFrom, anim, step.fx, step.fy)
		pcall(anim.SetScaleTo, anim, step.tx, step.ty)
		if step.point then pcall(anim.SetOrigin, anim, step.point, step.ox or 0, step.oy or 0) end
	elseif kind == "Translation" then
		pcall(anim.SetOffset, anim, step.x or 0, step.y or 0)
	elseif kind == "Rotation" then
		pcall(anim.SetDegrees, anim, step.deg or 0)
		if step.point then pcall(anim.SetOrigin, anim, step.point, step.ox or 0, step.oy or 0) end
	elseif kind == "Path" then
		pcall(anim.SetCurveType, anim, "SMOOTH")
		for index, point in ipairs(step.points or {}) do
			local made, control = pcall(anim.CreateControlPoint, anim)
			if made and type(control) == "table" then
				pcall(control.SetOffset, control, point[1], point[2])
				pcall(control.SetOrder, control, index)
			end
		end
	end
	return anim
end

local function Flatten(out, item)
	if type(item) ~= "table" then return out end
	if item.kind then
		out[#out + 1] = item
	else
		for _, sub in ipairs(item) do Flatten(out, sub) end
	end
	return out
end

-- The group of a region; the region rests at the alpha its steps end at.
local function Animate(region, steps)
	local group = NewGroup(region)
	if not group then return nil end
	local first, last
	for _, step in ipairs(steps) do
		AddStep(group, step)
		if step.kind == "Alpha" then
			if not first or step.at < first.at then first = step end
			if not last or step.at + step.d >= last.at + last.d then last = step end
		end
	end
	region.kbsStartAlpha = first and first.from or nil
	region.kbsEndAlpha = last and last.to or nil
	if region.kbsEndAlpha then pcall(region.SetAlpha, region, region.kbsEndAlpha) end
	return group
end

--------------------------------------------------------------------------------
-- Regions
--------------------------------------------------------------------------------

local function Tex(parent, key, layer, sub)
	local texture = parent:CreateTexture(nil, layer or "ARTWORK", nil, sub or 0)
	local path = Views.TEXTURES[key]
	if type(path) == "string" then
		texture:SetTexture(path)
	else
		local color = PLACEHOLDER[key] or PLACEHOLDER.default
		texture:SetColorTexture(color[1], color[2], color[3], color[4])
	end
	texture.kbsKey = key
	return texture
end

local function Atlas(parent, atlas, layer, sub, fallback)
	local texture = parent:CreateTexture(nil, layer or "ARTWORK", nil, sub or 0)
	if Theme.HasAtlas(atlas) then
		texture:SetAtlas(atlas)
	else
		local color = fallback or CLEAR
		texture:SetColorTexture(color[1], color[2], color[3], color[4])
	end
	texture.kbsAtlas = atlas
	return texture
end

-- A region at x, y (its top left), w by h, on a banner's canvas.
local function At(region, parent, x, y, w, h)
	region:SetSize(w, h)
	region:ClearAllPoints()
	region:SetPoint("CENTER", parent, "TOP", x + w / 2 - CX, -(y + h / 2))
end

-- A region at x, y from the top left of its parent.
local function TL(region, parent, x, y, w, h)
	if w and h then region:SetSize(w, h) end
	region:ClearAllPoints()
	region:SetPoint("TOPLEFT", parent, "TOPLEFT", x, -y)
end

-- A stroke from (x1, y1) to (x2, y2) on a banner's canvas: a Line of the
-- game, else a texture lying along its middle, turned as the client allows.
local function Stroke(parent, key, x1, y1, x2, y2, thickness, layer, sub)
	local line
	if Util.Fn(parent.CreateLine) then
		local ok, made = pcall(parent.CreateLine, parent, nil, layer or "ARTWORK", nil, sub or 0)
		if ok and type(made) == "table" then line = made end
	end
	if line then
		local path = Views.TEXTURES[key]
		if type(path) == "string" then
			line:SetTexture(path)
		else
			local color = PLACEHOLDER[key] or PLACEHOLDER.default
			line:SetColorTexture(color[1], color[2], color[3], color[4])
		end
		pcall(line.SetThickness, line, thickness)
		pcall(line.SetStartPoint, line, "TOP", parent, x1 - CX, -y1)
		pcall(line.SetEndPoint, line, "TOP", parent, x2 - CX, -y2)
		line.kbsKey = key
		return line
	end
	local texture = Tex(parent, key, layer, sub)
	local length = math.sqrt((x2 - x1) ^ 2 + (y2 - y1) ^ 2)
	texture:SetSize(length, thickness)
	texture:SetPoint("CENTER", parent, "TOP", (x1 + x2) / 2 - CX, -(y1 + y2) / 2)
	pcall(texture.SetRotation, texture, -math.atan2(y2 - y1, x2 - x1))
	return texture
end

local function Font(text, size, display)
	if display then
		Theme.DisplayFont(text, size)
		return
	end
	-- The face follows the letters of the text: a Cyrillic name gets the
	-- Cyrillic file (1.0.10). Refused, the template's font stays.
	Theme.Face(text, size, false)
	pcall(text.SetShadowColor, text, 0, 0, 0, 1)
	pcall(text.SetShadowOffset, text, 1, -1)
end

local function Text(parent, size, color, display, width, justify)
	local text = parent:CreateFontString(nil, "OVERLAY", display and "GameFontNormalLarge" or "GameFontHighlight")
	Font(text, size, display)
	text:SetTextColor(color[1], color[2], color[3], color[4] or 1)
	text:SetJustifyH(justify or "CENTER")
	if width then text:SetWidth(width) end
	pcall(text.SetWordWrap, text, false)
	return text
end

-- A text that wraps on lines of its own, from the top left of its parent.
local function Para(parent, x, y, width, size, color)
	local text = Text(parent, size, color, false, width, "LEFT")
	pcall(text.SetWordWrap, text, true)
	pcall(text.SetJustifyV, text, "TOP")
	TL(text, parent, x, y)
	return text
end

local function Border(frame, r, g, b, a)
	local edges = {}
	for index, spec in ipairs({ { "TOPLEFT", "TOPRIGHT", nil, 1 }, { "BOTTOMLEFT", "BOTTOMRIGHT", nil, 1 },
		{ "TOPLEFT", "BOTTOMLEFT", 1, nil }, { "TOPRIGHT", "BOTTOMRIGHT", 1, nil } }) do
		local edge = frame:CreateTexture(nil, "BORDER")
		edge:SetColorTexture(r, g, b, a)
		edge:SetPoint(spec[1])
		edge:SetPoint(spec[2])
		if spec[3] then edge:SetWidth(spec[3]) end
		if spec[4] then edge:SetHeight(spec[4]) end
		edges[index] = edge
	end
	return edges
end

-- Nine parts of a texture, its middle tiled, when the client knows how.
local function Slice(texture, margin)
	if not Util.Fn(texture.SetTextureSliceMargins) then return false end
	pcall(texture.SetTextureSliceMargins, texture, margin, margin, margin, margin)
	local mode = Enum and Enum.UITextureSliceMode and Enum.UITextureSliceMode.Tiled
	if mode ~= nil then pcall(texture.SetTextureSliceMode, texture, mode) end
	return true
end

-- The look of a button of the alerts, the protected ones included: dark red
-- for the main choice, dark leather for the others.
function Views.StyleButton(button, label, main, width, height)
	button:SetSize(width or 76, height or 22)
	local fill = button:CreateTexture(nil, "BACKGROUND")
	fill:SetAllPoints()
	local top = main and { 0.48, 0.1, 0.13 } or { 0.23, 0.14, 0.09 }
	local bottom = main and { 0.29, 0.05, 0.07 } or { 0.14, 0.09, 0.05 }
	local graded = false
	if Util.Fn(fill.SetGradient) and Util.Fn(CreateColor) then
		fill:SetColorTexture(1, 1, 1, 1)
		graded = pcall(fill.SetGradient, fill, "VERTICAL", CreateColor(bottom[1], bottom[2], bottom[3], 0.97),
			CreateColor(top[1], top[2], top[3], 0.97))
	end
	if not graded then fill:SetColorTexture(bottom[1], bottom[2], bottom[3], 0.97) end
	Border(button, 0.85, 0.78, 0.64, main and 0.6 or 0.35)
	local text = button:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	Font(text, (height or 22) < 20 and 10 or 11)
	text:SetPoint("CENTER", 0, 0)
	text:SetText(label or "")
	local color = main and C.bone or C.sand
	text:SetTextColor(color[1], color[2], color[3])
	button.kbsText, button.kbsLabel = text, label
	local light = button:CreateTexture(nil, "HIGHLIGHT")
	light:SetAllPoints()
	light:SetColorTexture(1, 0.86, 0.6, 0.12)
	return button
end

--------------------------------------------------------------------------------
-- Faces: the game's race portraits, round, in a ring of ours
--------------------------------------------------------------------------------

local RACE_KEYS = {
	Human = { "human" }, Dwarf = { "dwarf" }, NightElf = { "nightelf" }, Gnome = { "gnome" }, Draenei = { "draenei" },
	Worgen = { "worgen" }, Orc = { "orc" }, Scourge = { "scourge", "undead" }, Tauren = { "tauren" }, Troll = { "troll" },
	BloodElf = { "bloodelf" }, Goblin = { "goblin" },
}
local SEX_WORD = { [2] = "male", [3] = "female" }
local faceAtlas = {}

-- The portrait atlas of a race and a sex: raceicon128-<race>-<sex>, else the
-- small raceicon-, else the other sex. Asked once per pair.
function Views.RaceAtlas(race, sex)
	local key = tostring(race) .. "/" .. tostring(sex)
	local known = faceAtlas[key]
	if known ~= nil then return known or nil end
	local found = false
	local names = RACE_KEYS[race]
	if names then
		local word = SEX_WORD[sex] or "male"
		for _, which in ipairs({ word, word == "male" and "female" or "male" }) do
			for _, prefix in ipairs({ "raceicon128-", "raceicon-" }) do
				for _, name in ipairs(names) do
					local atlas = prefix .. name .. "-" .. which
					if not found and Theme.HasAtlas(atlas) then found = atlas end
				end
			end
		end
	end
	faceAtlas[key] = found
	return found or nil
end

local function Face(parent, size, ring)
	local face = CreateFrame("Frame", nil, parent)
	face:SetSize(size, size)
	local inner = math.floor(size * 0.875 + 0.5)
	local back = face:CreateTexture(nil, "ARTWORK", nil, 0)
	back:SetSize(inner, inner)
	back:SetPoint("CENTER")
	back:SetColorTexture(0.1, 0.05, 0.03, 1)
	local portrait = face:CreateTexture(nil, "ARTWORK", nil, 1)
	portrait:SetSize(inner, inner)
	portrait:SetPoint("CENTER")
	if Util.Fn(face.CreateMaskTexture) then
		local ok, mask = pcall(face.CreateMaskTexture, face)
		if ok and type(mask) == "table" then
			local path = type(Views.TEXTURES.circleMask) == "string" and Views.TEXTURES.circleMask or Views.GAME_MASK
			pcall(mask.SetTexture, mask, path, "CLAMPTOBLACKADDITIVE", "CLAMPTOBLACKADDITIVE")
			mask:SetAllPoints(portrait)
			pcall(portrait.AddMaskTexture, portrait, mask)
			pcall(back.AddMaskTexture, back, mask)
		end
	end
	if ring ~= false then
		local rim = Tex(face, ring or "faceRingBone", "ARTWORK", 3)
		rim:SetAllPoints()
	end
	face.portrait = portrait
	return face
end

function Views.SetFace(face, race, sex, class)
	local atlas = Views.RaceAtlas(race, sex)
	if not atlas and type(class) == "string" and Theme.HasAtlas("classicon-" .. class:lower()) then
		atlas = "classicon-" .. class:lower()
	end
	if atlas then
		face.portrait:SetAtlas(atlas)
	else
		face.portrait:SetColorTexture(0.42, 0.1, 0.1, 1)
	end
	face.kbsShows = atlas or "none"
end

--------------------------------------------------------------------------------
-- A view
--------------------------------------------------------------------------------

local View = {}
View.__index = View

function View:Anim(region, ...)
	local steps = {}
	for index = 1, select("#", ...) do Flatten(steps, (select(index, ...))) end
	if #steps == 0 then return nil end
	local group = Animate(region, steps)
	if group then self.anims[#self.anims + 1] = { region = region, group = group } end
	return group
end

-- A region moved by hand, frame by frame, from `at` seconds for `d`
-- seconds, for a motion the game's animation groups do not make well
-- together (a head that rolls: it turns about its own middle as it goes).
-- place(region, k) puts it at k (0 to 1) of its course; at rest it is at 1.
function View:Drive(region, at, d, place)
	local drive = { region = region, at = at, d = math.max(d, 0.01), place = place, frame = CreateFrame("Frame", nil, self.frame) }
	self.drives = self.drives or {}
	self.drives[#self.drives + 1] = drive
	place(region, 1)
	return drive
end

local function RunDrive(drive)
	local spent = 0
	drive.place(drive.region, 0)
	drive.frame:SetScript("OnUpdate", function(frame, elapsed)
		spent = spent + (tonumber(elapsed) or 0)
		local k = (spent - drive.at) / drive.d
		if k >= 1 then
			frame:SetScript("OnUpdate", nil)
			drive.place(drive.region, 1)
		elseif k > 0 then
			drive.place(drive.region, k)
		end
	end)
end

local function RestDrive(drive)
	drive.frame:SetScript("OnUpdate", nil)
	drive.place(drive.region, 1)
end

function View:Set(key, region, text)
	text = text or ""
	region:SetText(text)
	self.texts[key] = text
end

function View:Fill(data)
	data = data or {}
	self.texts = {}
	self.data = data
	if self.fill then self.fill(self, data) end
	if self.tag then
		if data.test then self.tag:Show() else self.tag:Hide() end
		self.texts.tag = data.test and L.ALERT_TEST_TAG or nil
	end
end

function View:Play()
	for _, entry in ipairs(self.anims) do
		pcall(entry.group.Stop, entry.group)
		if entry.region.kbsStartAlpha then pcall(entry.region.SetAlpha, entry.region, entry.region.kbsStartAlpha) end
		pcall(entry.group.Play, entry.group)
	end
	for _, drive in ipairs(self.drives or {}) do RunDrive(drive) end
end

-- Every region at rest, in its final state.
function View:Still()
	for _, entry in ipairs(self.anims) do
		pcall(entry.group.Stop, entry.group)
		if entry.region.kbsEndAlpha then pcall(entry.region.SetAlpha, entry.region, entry.region.kbsEndAlpha) end
	end
	for _, drive in ipairs(self.drives or {}) do RestDrive(drive) end
end

function View:StopFade()
	for _, group in pairs(self.fades or {}) do pcall(group.Stop, group) end
end

function View:Show(data, still)
	self:Fill(data)
	self:StopFade()
	pcall(self.frame.SetAlpha, self.frame, 1)
	self.frame:Show()
	if still then self:Still() else self:Play() end
	self.shown = true
end

function View:Hide()
	self:Still()
	self:StopFade()
	self.frame:Hide()
	self.shown = false
	if self.onHide then self.onHide(self) end
end

-- The whole view fades away (its frame); Show brings it back.
function View:FadeOut(duration)
	duration = duration or 0.45
	self.fades = self.fades or {}
	local group = self.fades[duration]
	if not group then
		group = NewGroup(self.frame)
		if group then
			AddStep(group, Fade(0, duration, 1, 0))
			self.fades[duration] = group
		end
	end
	if group then
		pcall(group.Play, group)
	else
		pcall(self.frame.SetAlpha, self.frame, 0)
	end
end

local function NewView(kind, parent, width, height)
	local frame = CreateFrame("Frame", nil, parent)
	frame:SetSize(width, height)
	frame:SetPoint("TOP", parent, "TOP", 0, 0)
	frame:Hide()
	return setmetatable({ kind = kind, frame = frame, anims = {}, texts = {}, buttons = {} }, View)
end

-- A button of a view: its click goes to view.onAction(action).
local function Button(view, parent, action, label, main, x, y, width, height)
	local button = CreateFrame("Button", nil, parent)
	Views.StyleButton(button, label, main, width, height)
	TL(button, parent, x, y)
	button:SetScript("OnClick", function()
		if view.onAction then Util.Guard("alerts-action", view.onAction, action, view) end
	end)
	button.kbsAction = action
	view.buttons[action] = button
	return button
end

-- The "Test" mark of a moment played as a test.
local function Tag(view, point, relative, x, y)
	local tag = CreateFrame("Frame", nil, view.frame)
	tag:SetSize(48, 16)
	tag:SetPoint(point, view.frame, relative, x, y)
	local back = tag:CreateTexture(nil, "BACKGROUND")
	back:SetAllPoints()
	back:SetColorTexture(0.1, 0.06, 0.03, 0.85)
	Border(tag, C.gold[1], C.gold[2], C.gold[3], 0.6)
	local text = tag:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	Font(text, 10)
	text:SetPoint("CENTER")
	text:SetText(L.ALERT_TEST_TAG)
	text:SetTextColor(C.gold[1], C.gold[2], C.gold[3])
	tag:Hide()
	view.tag = tag
	return tag
end

--------------------------------------------------------------------------------
-- Pieces of the banners
--------------------------------------------------------------------------------

local BAND_FILL = { 0.05, 0.02, 0.01, 0.55 }

-- The game's boss banner, opening: two dark bands with their red edges.
local function BossBand(view, y, at, dull)
	local band = CreateFrame("Frame", nil, view.frame)
	At(band, view.frame, CX - 230, y, 460, 164)
	local top = Atlas(band, "BossBanner-BgBanner-Top", "BACKGROUND", 0, BAND_FILL)
	TL(top, band, 0, 0, 460, 112)
	local bottom = Atlas(band, "BossBanner-BgBanner-Bottom", "BACKGROUND", 1, BAND_FILL)
	TL(bottom, band, 0, 52, 460, 112)
	if dull then
		for _, texture in ipairs({ top, bottom }) do
			pcall(texture.SetDesaturated, texture, true)
			texture:SetVertexColor(0.85, 0.85, 0.85)
		end
	end
	if at then view:Anim(band, Fade(at, 0.2, 0, 1), Grow(at, 0.2, 1, 0.05, 1, 1, nil, nil, nil, "OUT")) end
	return band
end

-- The game's red flash, added light, around a point.
local function Flash(view, parent, cx, cy, size, at, duration)
	local flash = Atlas(parent, "BossBanner-RedFlash", "OVERLAY", 4, { 0.85, 0.1, 0.08, 0.45 })
	pcall(flash.SetBlendMode, flash, "ADD")
	At(flash, parent, cx - size / 2, cy - size / 2, size, size)
	duration = duration or 0.4
	view:Anim(flash, Fade(at, duration * 0.25, 0, 1), Fade(at + duration * 0.25, duration * 0.75, 1, 0),
		Grow(at, duration, 0.5, 0.5, 1.7, 1.7))
	return flash
end

-- A claw's strike over a face: three red slashes, drawn from their start.
local function Slashes(view, parent, x, y, size, at, color)
	local slash = Tex(parent, "slashes", "OVERLAY", 5)
	At(slash, parent, x, y, size, size)
	if color then slash:SetVertexColor(color[1], color[2], color[3]) end
	view:Anim(slash, Fade(at, 0.05, 0, 1), Grow(at, 0.18, 0.05, 0.05, 1, 1, "TOPLEFT", 0, 0, "OUT"))
	return slash
end

-- Three claw strokes side by side, lying flat, each drawn from its thin end.
local function Claws(view, parent, x, y, length, at, gap, fadeAt)
	local strokes = {}
	for index = 0, 2 do
		local stroke = Tex(parent, "clawStroke", "OVERLAY", 5)
		At(stroke, parent, x + index * 6, y + index * gap, length, math.max(8, length / 8))
		stroke:SetVertexColor(C.claw[1], C.claw[2], C.claw[3])
		local start = at + index * 0.05
		view:Anim(stroke, Fade(start, 0.03, 0, 1), Grow(start, 0.11, 0.02, 1, 1, 1, "LEFT", 0, 0),
			fadeAt and Fade(fadeAt, 0.3, 1, 0) or nil)
		strokes[#strokes + 1] = stroke
	end
	return strokes
end

-- The texts of a banner are on a layer of their own, over its band and its
-- art: a child frame draws over its parent's regions whatever their layer,
-- so a text made on the banner's own frame sat under the band's dark
-- (1.0.8). The layer follows its parent: shaken, faded with it.
local TEXT_LEVEL = 20

local function TextLayer(parent)
	if parent.kbsTextLayer then return parent.kbsTextLayer end
	local layer = CreateFrame("Frame", nil, parent)
	layer:SetAllPoints(parent)
	local level = Util.Get(parent.GetFrameLevel, parent)
	if type(level) == "number" then pcall(layer.SetFrameLevel, layer, level + TEXT_LEVEL) end
	parent.kbsTextLayer = layer
	return layer
end
Views.TextLayer = TextLayer

local function Title(view, parent, y, size, color, width)
	local text = Text(TextLayer(parent), size, color or C.bone, true, width or 700)
	text:SetPoint("TOP", view.frame, "TOP", 0, -y)
	return text
end

local function Line(view, parent, y, size, color, width)
	local text = Text(TextLayer(parent), size, color or C.sand, false, width or 700)
	text:SetPoint("TOP", view.frame, "TOP", 0, -y)
	return text
end

-- A tally scratched as on a wall: groups of four marks and a fifth across.
local TALLY_MAX = 30

local function Tally(view, parent, y, at)
	local tally = { marks = {}, parent = parent, y = y }
	for index = 1, TALLY_MAX do
		local across = index % 5 == 0
		local mark = Tex(parent, across and "tallyStrike" or "tallyMark", "ARTWORK", 3)
		mark:SetSize(across and 36.6 or 18.3, 18.3)
		mark:SetVertexColor(C.bone[1], C.bone[2], C.bone[3])
		view:Anim(mark, Fade(at, 0.2, 0, 1))
		mark:Hide()
		tally.marks[index] = mark
	end
	return tally
end

-- Where the mark of a tally of `count` goes, by its number.
local function TallyPoint(tally, count, index)
	local groups = math.ceil(count / 5)
	local left = CX - (groups * 34 + 6) / 2
	local k = index - 1
	local group, rank = math.floor(k / 5), k % 5
	if rank == 4 then return left + 34 * group + 9, tally.y + 9.5 end
	return left + 4 + 34 * group + 5 * rank + 1, tally.y + 9.5
end

local function SetTally(tally, count, last)
	count = math.max(0, math.min(TALLY_MAX, math.floor(count or 0)))
	for index, mark in ipairs(tally.marks) do
		if index <= count and not (last and index == count) then
			local x, y = TallyPoint(tally, count, index)
			mark:ClearAllPoints()
			mark:SetPoint("CENTER", tally.parent, "TOP", x - CX, -y)
			mark:Show()
		else
			mark:Hide()
		end
	end
	tally.count = count
	if last then
		-- the newest mark, apart, in light red
		for _, extra in ipairs({ last.mark, last.strike }) do extra:Hide() end
		if count > 0 then
			local mark = count % 5 == 0 and last.strike or last.mark
			local x, y = TallyPoint(tally, count, count)
			mark:ClearAllPoints()
			mark:SetPoint("CENTER", tally.parent, "TOP", x - CX, -y)
			mark:Show()
		end
	end
end

--------------------------------------------------------------------------------
-- The centre banners
--------------------------------------------------------------------------------

local BUILD, FILL = {}, {}

-- 1. My kill: the banner opens, the face pops, three claws strike it with
-- a red flash, then the name, the score and the zone.
BUILD.kill = function(view)
	local f = view.frame
	BossBand(view, 40, 0)
	local fillTop = Atlas(f, "BossBanner-TopFillagree", "ARTWORK", 0)
	At(fillTop, f, CX - 88, 10, 176, 74)
	view:Anim(fillTop, PopIn(0.06))
	view.face = Face(f, 38, "faceRingBlood")
	At(view.face, f, CX - 19, 28, 38, 38)
	view:Anim(view.face, PopIn(0.12, 0.25))
	Flash(view, f, CX, 47, 110, 0.3, 0.4)
	Slashes(view, f, CX - 24, 22, 50, 0.3)
	view.title = Title(view, f, 86, 26, C.bone)
	view:Anim(view.title, RiseIn(0.36))
	view.line = Line(view, f, 120, 13, C.gold)
	view:Anim(view.line, RiseIn(0.46))
	view.zone = Line(view, f, 140, 11, C.sand)
	view:Anim(view.zone, RiseIn(0.54))
	local fillBottom = Atlas(f, "BossBanner-BottomFillagree", "ARTWORK", 0)
	At(fillBottom, f, CX - 33, 158, 66, 28)
	view:Anim(fillBottom, FadeIn(0.5, 0.3))
	Tag(view, "TOP", "TOP", 190, -50)
end

FILL.kill = function(view, data)
	local victims = data.victims or {}
	local count = #victims
	local first = victims[1] or {}
	local last = victims[count] or first
	Views.SetFace(view.face, first.race, first.sex, first.class)
	if count <= 1 then
		view:Set("title", view.title, first.name or "?")
		local line
		if (first.kills or 0) > 0 then
			line = (first.blow and L.ALERT_KILL_BLOW or L.ALERT_KILL_ASSIST):format(Views.Score(first.kills, first.deaths, first.sex))
		else
			line = first.blow and L.ALERT_KILL_BLOW_BARE or L.ALERT_KILL_ASSIST_BARE
		end
		view:Set("line", view.line, line)
	else
		view:Set("title", view.title, L.ALERT_MULTI:format(count))
		local names = {}
		for index, victim in ipairs(victims) do names[index] = Views.First(victim.name) end
		view:Set("line", view.line, Views.List(names, 4))
	end
	view:Set("zone", view.zone, last.zone)
end

-- 2. A spree: the guild's seal falls, its three claws are drawn one by one,
-- the tier's name slams down and shakes; the longer the spree, the bigger
-- the seal and the stronger the glow.
local SEAL_TIPS = { { 62.5, 21.3 }, { 84, 25.1 }, { 96, 46.5 } }
local SEAL_SIZE = { 84, 96, 106, 116, 128 }
local GLOW = { 0.55, 0.7, 0.8, 0.9, 1 }

BUILD.spree = function(view)
	local f = view.frame
	view.glow = Flash(view, f, CX, 92, 300, 0.05, 0.7)
	BossBand(view, 84, 0.12)
	local shake = CreateFrame("Frame", nil, f)
	shake:SetAllPoints(f)
	view:Anim(shake, Shake(0.62, 4))
	local seal = CreateFrame("Frame", nil, shake)
	seal:SetSize(128, 128)
	seal:SetPoint("CENTER", f, "TOP", 0, -89)
	view.seal = seal
	local rays = Tex(seal, "rays", "BACKGROUND", 2)
	rays:SetSize(227, 227)
	rays:SetPoint("CENTER")
	rays:SetVertexColor(C.rays[1], C.rays[2], C.rays[3])
	view:Anim(rays, Fade(0.42, 0.14, 0, 0.7), Grow(0.42, 0.35, 0.15, 0.15, 1, 1, nil, nil, nil, "OUT"), Fade(1.2, 0.5, 0.7, 0))
	local disc = Tex(seal, "sealDisc", "ARTWORK", 1)
	disc:SetAllPoints()
	view:Anim(disc, Slam(0.08, 0.32))
	for index, tip in ipairs(SEAL_TIPS) do
		local claw = Tex(seal, "logoClaw" .. index, "ARTWORK", 2)
		claw:SetAllPoints()
		claw:SetVertexColor(C.sealClaw[1], C.sealClaw[2], C.sealClaw[3])
		local start = 0.33 + (index - 1) * 0.08
		view:Anim(claw, Fade(start, 0.06, 0, 1), Grow(start, 0.16, 0.15, 0.15, 1, 1, "TOPLEFT", tip[1], -tip[2], "OUT"))
	end
	view.title = Title(view, shake, 142, 40, C.bone)
	view:Anim(view.title, Slam(0.5, 0.3))
	view.line = Line(view, f, 190, 13, C.gold)
	view:Anim(view.line, RiseIn(0.75))
	view.tally = Tally(view, f, 212, 0.85)
	Tag(view, "TOP", "TOP", 190, -94)
end

FILL.spree = function(view, data)
	local tier = math.max(1, math.min(5, data.tier or 1))
	view.seal:SetScale(SEAL_SIZE[tier] / 128)
	view.glow:SetVertexColor(1, 1, 1, GLOW[tier])
	view:Set("title", view.title, L["ALERT_TIER_" .. tier])
	view:Set("line", view.line, L.ALERT_SPREE_LINE:format(data.count or 0))
	SetTally(view.tally, data.count or 0)
	view.texts.tier = tier
end

-- 3. My nemesis down: its face in a ring of bone; at the claws' strike two
-- femurs fall and cross under it, a small shock; then the score turns.
local function Femur(view, parent, angle, at, fromX)
	local bone = CreateFrame("Frame", nil, parent)
	bone:SetAllPoints(view.frame)
	local r = math.rad(angle)
	local dx, dy = math.cos(r) * 76, math.sin(r) * 76
	Stroke(bone, "femur", CX - dx, 66 - dy, CX + dx, 66 + dy, 38, "ARTWORK", 1)
	view:Anim(bone, Fade(at, 0.06, 0, 1), Move(at, 0.01, fromX, 120), Move(at + 0.01, 0.35, -fromX, -123, "IN"),
		Move(at + 0.36, 0.07, 0, 7), Move(at + 0.43, 0.07, 0, -4, "OUT"))
	return bone
end

BUILD.nemesis = function(view)
	local f = view.frame
	BossBand(view, 84, 0.05)
	local shake = CreateFrame("Frame", nil, f)
	shake:SetAllPoints(f)
	view:Anim(shake, Shake(0.86, 3))
	Femur(view, shake, 32, 0.42, -36)
	Femur(view, shake, -32, 0.5, 36)
	view.face = Face(shake, 66, "faceRingBone")
	At(view.face, f, CX - 33, 14, 66, 66)
	view:Anim(view.face, PopIn(0.08, 0.32))
	Flash(view, f, CX, 47, 160, 0.42, 0.4)
	Slashes(view, f, CX - 30, 18, 60, 0.42, C.clawDull)
	view.title = Title(view, f, 140, 26, C.bone)
	view:Anim(view.title, RiseIn(0.72))
	view.name = Line(view, f, 174, 14, C.rose)
	view:Anim(view.name, RiseIn(0.82))
	view.before = Line(view, f, 196, 13, C.blood)
	view:Anim(view.before, Fade(0.85, 0.2, 0, 1), Fade(1.3, 0.25, 1, 0), Move(1.3, 0.25, 0, 14), Hold(3.4))
	view.after = Line(view, f, 196, 13, C.gold)
	view:Anim(view.after, Fade(1.4, 0.22, 0, 1), Move(1.4, 0.01, 0, -14), Move(1.41, 0.22, 0, 14, "OUT"))
	Tag(view, "TOP", "TOP", 190, -94)
end

FILL.nemesis = function(view, data)
	Views.SetFace(view.face, data.race, data.sex, data.class)
	view:Set("title", view.title, L.ALERT_NEMESIS)
	view:Set("name", view.name, data.name or "?")
	local deaths = data.deaths or 0
	local before = data.killsBefore or math.max(0, (data.kills or 1) - 1)
	-- The week's score, when the week made it my nemesis (1.0.10): said so.
	local led = Views.Score(before, deaths, data.sex, true)
	if data.week then led = L.ALERT_WEEK_SCORE:format(led) end
	view:Set("before", view.before, Views.Capitalize(led))
	view:Set("after", view.after, Views.Capitalize(Views.Score(data.kills or before + 1, deaths, data.sex)))
end

-- 4. My favourite prey: a whole teddy bear with the prey's face on its
-- belly; the claw cuts its neck, the head falls, bounces and rolls away,
-- the stuffing bursts out of the torn neck; one more mark on the tally.
local TEDDY = 140
local TEDDY_K = TEDDY / 256

-- The head's course after the cut: { k, x, y, ease of x, ease of y }, k from
-- 0 to 1 of its time, x, y from its place on the neck (up positive): a hop,
-- the fall, a bounce, then it rolls on, slowing. It turns as it goes right,
-- HEAD_TURN degrees over the whole way.
local HEAD_SHIFT = 61                 -- pixels added above the head in its texture, its middle now the texture's
local HEAD_X, HEAD_Y = 128 * TEDDY_K, -(128 - HEAD_SHIFT) * TEDDY_K
local HEAD_COURSE = {
	{ 0, 0, 0 }, { 0.1, 14, 18, nil, "out" }, { 0.36, 60, -74, nil, "in" }, { 0.47, 70, -62, nil, "out" },
	{ 0.57, 80, -74, nil, "in" }, { 1, 130, -74, "out", nil },
}
local HEAD_TURN = -320

local function Ease(u, kind)
	if kind == "in" then return u * u end
	if kind == "out" then return 1 - (1 - u) * (1 - u) end
	return u
end

function Views.HeadAt(k)
	k = math.max(0, math.min(1, k))
	for index = 2, #HEAD_COURSE do
		local from, to = HEAD_COURSE[index - 1], HEAD_COURSE[index]
		if k <= to[1] then
			local u = (k - from[1]) / (to[1] - from[1])
			local x = from[2] + (to[2] - from[2]) * Ease(u, to[4])
			local y = from[3] + (to[3] - from[3]) * Ease(u, to[5])
			return x, y, HEAD_TURN * x / 130
		end
	end
	local last = HEAD_COURSE[#HEAD_COURSE]
	return last[2], last[3], HEAD_TURN * last[2] / 130
end

BUILD.prey = function(view)
	local f = view.frame
	BossBand(view, 116, 0.05)
	local teddy = CreateFrame("Frame", nil, f)
	At(teddy, f, CX - TEDDY / 2, 6, TEDDY, TEDDY)
	view:Anim(teddy, PopIn(0.08, 0.32))
	local body = CreateFrame("Frame", nil, teddy)
	body:SetAllPoints(teddy)
	view:Anim(body, Grow(0.46, 0.09, 1, 1, 1.06, 0.93, "BOTTOM"), Grow(0.55, 0.09, 1, 1, 0.97 / 1.06, 1.04 / 0.93, "BOTTOM"),
		Grow(0.64, 0.12, 1, 1, 1 / 0.97, 1 / 1.04, "BOTTOM"))
	local belly = Tex(body, "teddyBody", "ARTWORK", 0)
	belly:SetAllPoints()
	local size = math.floor(52.3 * 2 * TEDDY_K + 0.5)
	view.face = Face(body, size, false)
	view.face:SetPoint("CENTER", teddy, "TOPLEFT", 128 * TEDDY_K, -173.1 * TEDDY_K)
	local neck = Tex(body, "teddyNeck", "ARTWORK", 4)
	neck:SetAllPoints()
	view:Anim(neck, Fade(0.53, 0.05, 0, 1))
	local neckX, neckY = 128 * TEDDY_K, 110.9 * TEDDY_K
	local stuffing = Tex(body, "stuffing", "ARTWORK", 5)
	stuffing:SetSize(40, 40)
	stuffing:SetPoint("BOTTOM", teddy, "TOPLEFT", neckX, -neckY - 3)
	view:Anim(stuffing, Fade(0.55, 0.06, 0, 1), Grow(0.55, 0.4, 0.1, 0.1, 1, 1, "BOTTOM", 0, 0, "OUT"))
	-- The head turns about its own middle, frame by frame: a turn and a path
	-- of the game's animations on one texture did not roll it in game (1.0.8).
	local head = Tex(teddy, "teddyHeadRoll", "ARTWORK", 6)
	head:SetSize(TEDDY, TEDDY)
	view.head = head
	view:Drive(head, 0.5, 1.1, function(region, k)
		local x, y, turn = Views.HeadAt(k)
		region:ClearAllPoints()
		region:SetPoint("CENTER", teddy, "TOPLEFT", HEAD_X + x, HEAD_Y + y)
		region.kbsCourse = { k = k, x = x, y = y, turn = turn }
		pcall(region.SetRotation, region, math.rad(turn))
	end)
	view:Anim(head, Fade(2.2, 0.4, 1, 0))
	local tufts = { { { -26, 34 }, { -42, -8 } }, { { 22, 42 }, { 34, -2 } }, { { -8, 50 }, { -14, 6 } }, { { 36, 22 }, { 54, -22 } } }
	for index, path in ipairs(tufts) do
		local tuft = Tex(f, "tuft", "OVERLAY", 2)
		At(tuft, f, CX - 6, 6 + neckY - 8, 12, 12)
		local start = 0.57 + (index - 1) * 0.03
		view:Anim(tuft, Fade(start, 0.07, 0, 1), Path(start, 0.7, path), Fade(start + 0.45, 0.25, 1, 0))
	end
	Flash(view, f, CX, 6 + neckY, 130, 0.43, 0.4)
	Claws(view, f, CX - 56, 6 + neckY - 12, 112, 0.43, 3, 0.75)
	view.title = Title(view, f, 166, 26, C.bone)
	view:Anim(view.title, RiseIn(0.62))
	view.line = Line(view, f, 200, 13, C.gold)
	view:Anim(view.line, RiseIn(0.72))
	view.tally = Tally(view, f, 220, 0.82)
	local lastMark = Tex(f, "tallyMark", "ARTWORK", 4)
	lastMark:SetSize(18.3, 18.3)
	local lastStrike = Tex(f, "tallyStrike", "ARTWORK", 4)
	lastStrike:SetSize(36.6, 18.3)
	for _, mark in ipairs({ lastMark, lastStrike }) do
		mark:SetVertexColor(C.lastMark[1], C.lastMark[2], C.lastMark[3])
		view:Anim(mark, Fade(1.2, 0.12, 0, 1))
		mark:Hide()
	end
	view.lastMark = { mark = lastMark, strike = lastStrike }
	Tag(view, "TOP", "TOP", 190, -126)
end

FILL.prey = function(view, data)
	Views.SetFace(view.face, data.race, data.sex, data.class)
	view:Set("title", view.title, data.name or "?")
	view:Set("line", view.line, (data.week and L.ALERT_PREY_LINE_WEEK or L.ALERT_PREY_LINE):format(Views.Ordinal(data.count or 0, true)))
	SetTally(view.tally, data.count or 0, view.lastMark)
end

-- 5. and 6. The podium: six swipes of shiny metal (gold, silver or bronze
-- by the place), all the way the logo's claws go, round the place in big;
-- a light runs along them, left to right. Off the podium they are dull, a
-- red claw strikes them, they crumble left and right and the place falls.
local FLURRY = { { -50, 0, 118, 118 }, { 128, 4, 118, 120 }, { -160, 10, 90, 114 }, { 232, 18, 88, 122 }, { -218, 64, 52, 120 }, { 176, 64, 52, 120 } }
local ALONG, SHARE = { 8, 0, 14 }, { 0.86, 1, 0.78 }

-- The three strokes of a swipe: { x1, y1, x2, y2, length } on the canvas.
local function Swipe(x, y, length, angle)
	local r = math.rad(angle)
	local dx, dy = math.cos(r), math.sin(r)
	local nx, ny = -dy, dx
	local strokes = {}
	for index = 1, 3 do
		local offset = (index - 2) * 12
		local sx, sy = x + nx * offset + dx * ALONG[index], y + ny * offset + dy * ALONG[index]
		local len = math.floor(length * SHARE[index] + 0.5)
		strokes[index] = { sx, sy, sx + dx * len, sy + dy * len, len }
	end
	return strokes
end

local function Swipes(view, parent, draw, shine, which)
	local list = {}
	for index, spec in ipairs(FLURRY) do
		if not which or which[index] then
			local body = CreateFrame("Frame", nil, parent)
			body:SetAllPoints(view.frame)
			local light = CreateFrame("Frame", nil, parent)
			light:SetAllPoints(view.frame)
			local swipe = { body = body, light = light, glow = {}, metal = {}, spec = {} }
			for _, stroke in ipairs(Swipe(CX + spec[1], spec[2], spec[3], spec[4])) do
				local thick = stroke[5] / 4
				local glow = Stroke(body, "metalGlow", stroke[1], stroke[2], stroke[3], stroke[4], thick, "ARTWORK", 1)
				pcall(glow.SetBlendMode, glow, "ADD")
				swipe.glow[#swipe.glow + 1] = glow
				swipe.metal[#swipe.metal + 1] = Stroke(body, "metalStroke", stroke[1], stroke[2], stroke[3], stroke[4], thick, "ARTWORK", 2)
				swipe.spec[#swipe.spec + 1] = Stroke(light, "metalSpec", stroke[1], stroke[2], stroke[3], stroke[4], thick, "ARTWORK", 3)
			end
			if draw then
				local at = draw + (index - 1) * 0.08
				view:Anim(body, Fade(at, 0.1, 0, 1))
				local runs = shine and shine + (spec[1] + 200) / 400 * 0.35 or nil
				view:Anim(light, Fade(at, 0.1, 0, 0.6), runs and Fade(runs, 0.15, 0.6, 1) or nil, runs and Fade(runs + 0.15, 0.3, 1, 0.75) or nil)
			end
			list[#list + 1] = swipe
		end
	end
	return list
end

local function SetMetal(swipes, metal, dull)
	local colors = METAL[metal] or METAL.bronze
	for _, swipe in ipairs(swipes) do
		for _, line in ipairs(swipe.glow) do line:SetVertexColor(colors.glow[1], colors.glow[2], colors.glow[3], dull and 0.25 or 0.55) end
		for _, line in ipairs(swipe.metal) do
			line:SetVertexColor(colors.body[1], colors.body[2], colors.body[3], 1)
			pcall(line.SetDesaturated, line, dull and true or false)
		end
		for _, line in ipairs(swipe.spec) do line:SetVertexColor(colors.spec[1], colors.spec[2], colors.spec[3], dull and 0.4 or 0.8) end
	end
end

local function MetalOf(place)
	return PLACE_METAL[place] or "bronze"
end

BUILD.podiumUp = function(view)
	local f = view.frame
	BossBand(view, 84, 0.04)
	view.swipes = Swipes(view, f, 0.12, 0.95)
	view.numeral = Text(f, 60, C.bone, true, 120)
	view.numeral:SetPoint("TOP", f, "TOP", 0, -26)
	view:Anim(view.numeral, Slam(0.6, 0.3))
	view.title = Title(view, f, 134, 28, C.bone)
	view:Anim(view.title, RiseIn(0.7))
	view.before = Line(view, f, 170, 15, C.sand)
	view:Anim(view.before, Fade(0.7, 0.2, 0, 1), Fade(0.95, 0.22, 1, 0), Move(0.95, 0.22, 0, 14), Hold(3.2))
	view.after = Line(view, f, 170, 15, C.bone)
	view:Anim(view.after, Fade(1.05, 0.22, 0, 1), Move(1.05, 0.01, 0, -14), Move(1.06, 0.22, 0, 14, "OUT"))
	view.pass = Line(view, f, 196, 12, C.sand)
	view:Anim(view.pass, RiseIn(1.2))
	Tag(view, "TOP", "TOP", 190, -94)
end

FILL.podiumUp = function(view, data)
	local place = data.place or 3
	local metal = MetalOf(place)
	SetMetal(view.swipes, metal)
	local color = METAL[metal].body
	view.numeral:SetTextColor(color[1], color[2], color[3])
	view.after:SetTextColor(color[1], color[2], color[3])
	view:Set("numeral", view.numeral, tostring(place))
	view:Set("title", view.title, L.ALERT_PODIUM_UP)
	view:Set("before", view.before, data.old and L.ALERT_WEEK_PLACE:format(Views.Ordinal(data.old, true)) or L.ALERT_UNRANKED)
	view:Set("after", view.after, L.ALERT_WEEK_PLACE:format(Views.Ordinal(place, true)))
	local passed = data.passed or {}
	view:Set("pass", view.pass, #passed > 0 and L.ALERT_PODIUM_PASS:format(Views.List(passed, 3)) or "")
	view.texts.metal = metal
end

BUILD.podiumDown = function(view)
	local f = view.frame
	BossBand(view, 84, 0.04, true)
	local left = CreateFrame("Frame", nil, f)
	left:SetAllPoints(f)
	local right = CreateFrame("Frame", nil, f)
	right:SetAllPoints(f)
	view.swipes = {}
	for _, swipe in ipairs(Swipes(view, left, nil, nil, { true, false, true, false, true, false })) do view.swipes[#view.swipes + 1] = swipe end
	for _, swipe in ipairs(Swipes(view, right, nil, nil, { false, true, false, true, false, true })) do view.swipes[#view.swipes + 1] = swipe end
	view:Anim(left, Fade(0.06, 0.2, 0, 1), Move(0.62, 0.6, -34, -70, "IN"), Fade(0.62, 0.6, 1, 0))
	view:Anim(right, Fade(0.06, 0.2, 0, 1), Move(0.66, 0.6, 34, -70, "IN"), Fade(0.66, 0.6, 1, 0))
	view.numeral = Text(f, 60, METAL.tarnished.body, true, 120)
	view.numeral:SetPoint("TOP", f, "TOP", 0, -26)
	view:Anim(view.numeral, PopIn(0.1, 0.3), Move(0.7, 0.6, 0, -46, "IN"), Fade(0.7, 0.6, 1, 0))
	Flash(view, f, CX, 64, 150, 0.42, 0.4)
	Slashes(view, f, CX - 44, 14, 96, 0.42, { 0.54, 0.06, 0.09 })
	view.title = Title(view, f, 134, 26, C.dim)
	view:Anim(view.title, RiseIn(0.62))
	view.line = Line(view, f, 170, 13, C.sand)
	view:Anim(view.line, RiseIn(0.75))
	view.missing = Line(view, f, 190, 12, C.muted)
	view:Anim(view.missing, RiseIn(0.9))
	Tag(view, "TOP", "TOP", 190, -94)
end

FILL.podiumDown = function(view, data)
	local old = data.old or 3
	SetMetal(view.swipes, "tarnished", true)
	view:Set("numeral", view.numeral, tostring(old))
	view:Set("title", view.title, L.ALERT_PODIUM_DOWN)
	local now = data.place and Views.Ordinal(data.place) or nil
	local line
	if now and data.by then
		line = L.ALERT_PODIUM_PASSED_BY:format(data.by, now)
	elseif now then
		line = L.ALERT_PODIUM_NOW:format(now)
	else
		line = L.ALERT_UNRANKED
	end
	view:Set("line", view.line, line)
	local missing = data.missing
	view:Set("missing", view.missing, missing and (missing == 1 and L.ALERT_PODIUM_MISSING_ONE or L.ALERT_PODIUM_MISSING:format(missing)) or "")
end

-- 7. A head with a price on it, taken: its face; a leather purse falls on it,
-- crushes it and takes its place; at the shock its top sags and opens, a few
-- coins roll out each side. No claw here: the purse is the blow.
local PURSE = 80
local COINS = {
	{ 0.86, { { -20, 20 }, { -56, -54 }, { -60, -48 }, { -64, -55 } } },
	{ 0.89, { { 16, 24 }, { 46, -54 }, { 50, -49 }, { 54, -54 } } },
	{ 0.92, { { -8, 14 }, { -42, -54 }, { -46, -55 } } },
	{ 0.95, { { 26, 18 }, { 70, -54 }, { 75, -50 }, { 84, -55 } } },
	{ 0.99, { { -30, 12 }, { -84, -54 }, { -90, -54 } } },
}
local SAG_BASE = (128 - 48.9) / 128 * PURSE   -- the top's base, from the purse's bottom

-- The purse on its ground (y 108), its mouth at the top; animated, or at rest
-- the way the stamp shows it.
local function Purse(view, parent, animated)
	local purse = CreateFrame("Frame", nil, parent)
	At(purse, view.frame, CX - PURSE / 2, 108 - PURSE, PURSE, PURSE)
	local body = Tex(purse, "purseBody", "ARTWORK", 1)
	body:SetAllPoints()
	local mouth = Tex(purse, "purseMouth", "ARTWORK", 2)
	mouth:SetAllPoints()
	local top = Tex(purse, "purseTop", "ARTWORK", 3)
	local mouthX, mouthY = CX, 108 - PURSE + 31.1 / 128 * PURSE
	local coins = {}
	for index, spec in ipairs(COINS) do
		local coin = Tex(parent, "coin", "OVERLAY", 1)
		coins[index] = coin
		if animated then
			At(coin, view.frame, mouthX - 7.5, mouthY - 7.5, 15, 15)
			view:Anim(coin, Fade(spec[1], 0.05, 0, 1), Path(spec[1], 0.62, spec[2]), Hold(3.6))
		else
			local rest = spec[2][#spec[2]]
			At(coin, view.frame, mouthX + rest[1] - 7.5, mouthY - rest[2] - 7.5, 15, 15)
		end
	end
	if animated then
		top:SetAllPoints()
		view:Anim(purse, Fade(0.45, 0.06, 0, 1), Move(0.45, 0.01, 0, 120), Move(0.46, 0.34, 0, -120, "IN"),
			Grow(0.8, 0.08, 1, 1, 1.16, 0.8, "BOTTOM"), Grow(0.88, 0.14, 1, 1, 1 / 1.16, 1 / 0.8, "BOTTOM", 0, 0, "OUT"))
		view:Anim(top, Grow(0.8, 0.14, 1, 1, 1.14, 0.5, "BOTTOM", 0, SAG_BASE),
			Grow(0.94, 0.16, 1, 1, 1.1 / 1.14, 0.6 / 0.5, "BOTTOM", 0, SAG_BASE, "OUT"), Hold(3.6))
		view:Anim(mouth, Fade(0.84, 0.12, 0, 1))
	else
		-- sagged: 1.1 wide, 0.6 high, from its base
		local width, height = PURSE * 1.1, PURSE * 0.6
		top:SetSize(width, height)
		top:SetPoint("TOPLEFT", purse, "TOPLEFT", -(width - PURSE) / 2, -(PURSE - SAG_BASE - 48.9 / 128 * height))
	end
	return purse, coins
end

BUILD.bountyWon = function(view)
	local f = view.frame
	BossBand(view, 84, 0.05)
	local shake = CreateFrame("Frame", nil, f)
	shake:SetAllPoints(f)
	view:Anim(shake, Shake(0.8, 3))
	view.face = Face(shake, 80, "faceRingBone")
	At(view.face, f, CX - 40, 20, 80, 80)
	view:Anim(view.face, PopIn(0.06, 0.3), Grow(0.7, 0.1, 1, 1, 1.2, 0.08, "BOTTOM"), Fade(0.7, 0.1, 1, 0))
	Purse(view, shake, true)
	-- Every line inside the band: its lower red edge is about 137 under its
	-- top (1.0.8: the place sat on it, in its dark).
	view.title = Title(view, f, 128, 30, C.gold)
	view:Anim(view.title, Slam(0.95, 0.3))
	view.prize = Line(view, f, 164, 13, C.bone)
	view:Anim(view.prize, RiseIn(1.05))
	view.share = Line(view, f, 182, 12, C.sand)
	view:Anim(view.share, RiseIn(1.15))
	view.place = Line(view, f, 199, 11, C.sand)
	view:Anim(view.place, RiseIn(1.25))
	Tag(view, "TOP", "TOP", 190, -94)
end

local function PrizeLine(data)
	if (data.total or 0) > 0 then return L.ALERT_WON_PRIZE:format(data.name or "?", Views.Money(data.total)) end
	return L.ALERT_WON_HONOR:format(data.name or "?")
end

local function WhereWhen(data, year)
	local when = Views.When(data.t, year)
	if data.zone and data.zone ~= "" then return L.ALERT_WHERE_WHEN:format(data.zone, when) end
	return when
end

FILL.bountyWon = function(view, data)
	Views.SetFace(view.face, data.race, data.sex, data.class)
	view:Set("title", view.title, L.ALERT_WON)
	view:Set("prize", view.prize, PrizeLine(data))
	local mode = data.mode == "k" and L.ALERT_EACH_KILL or L.ALERT_ONCE
	local share
	if (data.total or 0) <= 0 then
		share = L.ALERT_WON_HONOR_SHARE:format(mode)
	elseif #(data.others or {}) == 0 then
		share = L.ALERT_WON_SHARE_ALONE:format(Views.Money(data.share), mode)
	else
		local names = { L.ALERT_YOU }
		for _, name in ipairs(data.others) do names[#names + 1] = name end
		share = L.ALERT_WON_SHARE:format(Views.Money(data.share), Views.List(names, 3), mode)
	end
	view:Set("share", view.share, share)
	local place = WhereWhen(data)
	if data.proof then
		place = (data.combat and L.ALERT_WON_SHOT_LATER or L.ALERT_WON_SHOT_NOW):format(place)
	else
		place = L.ALERT_WON_PLACE:format(place)
	end
	view:Set("place", view.place, place)
end

-- The stamp of a head taken: the banner's last image, still, for the
-- screenshot. It names the character who took the head (a proof: never
-- "you"), the target, the zone, the date and the time, and for a bounty
-- paid each kill which kill this is.
BUILD.stamp = function(view)
	local f = view.frame
	local content = CreateFrame("Frame", nil, f)
	content:SetAllPoints(f)
	view:Anim(content, Fade(0, 0.15, 0, 1))
	BossBand(view, 84)
	Purse(view, content, false)
	view.title = Title(view, content, 128, 26, C.gold)
	view.by = Line(view, content, 158, 13, C.bone)
	view.prize = Line(view, content, 174, 12, C.sand)
	view.place = Line(view, content, 189, 11, C.sand)
	view.nth = Line(view, content, 203, 12, C.gold)
	Tag(view, "TOP", "TOP", 190, -94)
end

FILL.stamp = function(view, data)
	view:Set("title", view.title, L.ALERT_WON)
	view:Set("by", view.by, L.ALERT_STAMP_BY:format(Views.List(data.people or { "?" }, 3)))
	view:Set("prize", view.prize, PrizeLine(data))
	view:Set("place", view.place, WhereWhen(data, true))
	local nth = ""
	if data.mode == "k" and data.number then nth = L.ALERT_STAMP_NTH:format(Views.Ordinal(data.number), data.max or data.number) end
	view:Set("nth", view.nth, nth)
end

-- 13. My target fallen: its face in the middle, the members' faces come in
-- from three sides, each with its strike; who did it, then what I owe.
-- Each face: x, y on the canvas, where it comes from (dx, dy, up positive), when.
local FALLEN = {
	{ CX - 130, 50, -40, 0, 0.3 }, { CX - 20, 104, 0, -30, 0.4 }, { CX + 90, 50, 40, 0, 0.5 },
	{ CX - 100, 100, -40, 0, 0.45 }, { CX + 60, 100, 40, 0, 0.55 },
}
local FALLEN_SLOTS = { { 2 }, { 1, 3 }, { 1, 2, 3 }, { 1, 2, 3, 4 }, { 1, 2, 3, 4, 5 } }

BUILD.targetFallen = function(view)
	local f = view.frame
	BossBand(view, 84, 0.04)
	view.face = Face(f, 72, "faceRingBone")
	At(view.face, f, CX - 36, 24, 72, 72)
	view:Anim(view.face, PopIn(0.08, 0.3))
	view.members = {}
	for index, spec in ipairs(FALLEN) do
		local face = Face(f, 40, "faceRingBone")
		At(face, f, spec[1], spec[2], 40, 40)
		view:Anim(face, Slide(spec[5], spec[3], spec[4]))
		face:Hide()
		view.members[index] = face
	end
	Slashes(view, f, CX - 34, 26, 64, 0.42, C.clawDull)
	Flash(view, f, CX, 60, 150, 0.55, 0.4)
	view.title = Title(view, f, 146, 26, C.bone)
	view:Anim(view.title, RiseIn(0.65))
	view.line = Line(view, f, 178, 13, C.gold)
	view:Anim(view.line, RiseIn(0.8))
	view.owe = Line(view, f, 196, 12, C.sand)
	view:Anim(view.owe, RiseIn(0.95))
	Tag(view, "TOP", "TOP", 190, -94)
end

FILL.targetFallen = function(view, data)
	Views.SetFace(view.face, data.race, data.sex, data.class)
	local members = data.members or {}
	local slots = FALLEN_SLOTS[math.max(1, math.min(5, #members))]
	local shownSlots = {}
	for position, slot in ipairs(slots) do
		local member = members[position]
		if member then
			Views.SetFace(view.members[slot], member.race, member.sex, member.class)
			shownSlots[slot] = true
		end
	end
	for index, face in ipairs(view.members) do
		if shownSlots[index] then face:Show() else face:Hide() end
	end
	view:Set("title", view.title, L.ALERT_FALLEN)
	local line
	if #members <= 1 then
		line = L.ALERT_FALLEN_ONE:format(members[1] and members[1].name or "?", data.name or "?")
	else
		local names = {}
		for index, member in ipairs(members) do names[index] = Views.First(member.name) end
		line = L.ALERT_FALLEN_MANY:format(Views.List(names, 3), data.name or "?")
	end
	view:Set("line", view.line, line)
	local owe = ""
	local owed = data.owed or {}
	if data.level == "alone" then
		owe = L.ALERT_TO_VALIDATE
	elseif #owed > 0 then
		local same, total = true, 0
		for _, copper in ipairs(owed) do
			total = total + copper
			if copper ~= owed[1] then same = false end
		end
		if #owed == 1 then
			owe = L.ALERT_OWE_ONE:format(Views.Money(owed[1]))
		elseif same then
			owe = L.ALERT_OWE_EACH:format(Views.Money(owed[1]))
		else
			owe = L.ALERT_OWE_TOTAL:format(Views.Money(total))
		end
	end
	view:Set("owe", view.owe, owe)
	view.texts.members = #members
end

--------------------------------------------------------------------------------
-- The bands at the top
--------------------------------------------------------------------------------

-- A torn leather strip, its seam inside. It fades in where it stands: a
-- band moves nothing and grows nothing (1.0.9: its slide read as a brown
-- flash, the claw's beat as a zoom over the screen).
Views.BAND_IN = 0.4

local function Strip(view, key, width, height, u, v)
	local strip = CreateFrame("Frame", nil, view.frame)
	strip:SetSize(width, height)
	strip:SetPoint("TOP", view.frame, "TOP", 0, 0)
	local leather = Tex(strip, key, "BACKGROUND", 0)
	leather:SetAllPoints()
	if type(Views.TEXTURES[key]) == "string" then pcall(leather.SetTexCoord, leather, 0, u, 0, v) end
	view:Anim(strip, FadeIn(0, Views.BAND_IN))
	view.strip = strip
	return strip
end

-- What the band shows of the button of its secure slot: the look alone in a
-- test, nothing when the protected button sits there or cannot.
local function SlotButton(view, action, shown)
	local button = view.buttons[action]
	if not button then return end
	if shown then button:Show() else button:Hide() end
end

local function BountyAmount(data)
	if (data.total or 0) <= 0 then return L.ALERT_FOR_HONOR end
	if data.mode == "k" then return L.ALERT_PER_KILL:format(Views.Money(data.total)) end
	return Views.Money(data.total)
end

-- 8. A head with a price on it, in sight: the strip, the claw by its face;
-- its name, level and bounty, where to look; Cibler.
BUILD.near = function(view)
	local strip = Strip(view, "stripNear", 470, 92, 0.918, 0.7188)
	view.face = Face(strip, 48, "faceRingBone")
	TL(view.face, strip, 24, 22)
	local claw = Tex(strip, "logo", "OVERLAY", 2)
	TL(claw, strip, 56, 50, 22, 22)
	view.title = Text(strip, 17, C.gold, true, 270, "LEFT")
	TL(view.title, strip, 90, 21)
	view.line = Text(strip, 11, C.bone, false, 270, "LEFT")
	TL(view.line, strip, 90, 45)
	view.hint = Text(strip, 10, C.muted, false, 280, "LEFT")
	TL(view.hint, strip, 90, 61)
	local button = Button(view, strip, "target", L.ALERT_TARGET_BUTTON, true, 372, 34, 74, 24)
	view:Anim(button, FadeIn(0.45))
	-- the protected button's place, from the middle of the band's frame
	view.slot = { x = 174, y = 9, w = 74, h = 24 }
	Tag(view, "TOPRIGHT", "TOPRIGHT", -40, -8)
end

FILL.near = function(view, data)
	Views.SetFace(view.face, data.race, data.sex, data.class)
	view:Set("title", view.title, L.ALERT_NEAR_TITLE)
	view:Set("line", view.line, (data.name or "?") .. LevelText(data.level, data.con) .. ", " .. BountyAmount(data))
	view:Set("hint", view.hint, L.ALERT_NEAR_HINT)
	SlotButton(view, "target", data.button == "fake")
	view.texts.button = data.button
end

-- 9. Spotted by a member: a pin on the strip; the target's face and the
-- member's; who sees it where, how long ago; Repère and Rejoindre.
BUILD.seen = function(view)
	local strip = Strip(view, "stripSeen", 500, 110, 0.9766, 0.8594)
	view.face = Face(strip, 52, "faceRingBone")
	TL(view.face, strip, 24, 26)
	view.member = Face(strip, 24, "faceRingBone")
	TL(view.member, strip, 58, 58)
	view:Anim(view.member, FadeIn(Views.BAND_IN, 0.25))
	local pin = Tex(strip, "pin", "OVERLAY", 3)
	TL(pin, strip, 4, 10, 22, 22)
	view.title = Text(strip, 17, C.gold, true, 280, "LEFT")
	TL(view.title, strip, 94, 21)
	view.text = Para(strip, 94, 43, 290, 11, C.bone)
	view.hint = Text(strip, 10, C.muted, false, 290, "LEFT")
	TL(view.hint, strip, 94, 79)
	local waypoint = Button(view, strip, "waypoint", L.ALERT_WAYPOINT, true, 398, 30, 76, 22)
	view:Anim(waypoint, FadeIn(0.55))
	local join = Button(view, strip, "join", L.ALERT_JOIN, false, 398, 58, 76, 22)
	view:Anim(join, FadeIn(0.65))
	Tag(view, "TOPRIGHT", "TOPRIGHT", -26, -8)
end

local function Place(data)
	local x, y = Views.Coords(data.x, data.y)
	if data.zone and x then return L.ALERT_IN_ZONE_AT:format(data.zone, x, y) end
	if data.zone then return L.ALERT_IN_ZONE:format(data.zone) end
	if x then return L.ALERT_AT:format(x, y) end
	return ""
end

FILL.seen = function(view, data)
	Views.SetFace(view.face, data.race, data.sex, data.class)
	Views.SetFace(view.member, data.byRace, data.bySex, data.byClass)
	view:Set("title", view.title, L.ALERT_SEEN_TITLE)
	local by = data.by or L.ALERT_A_MEMBER
	local text
	if data.how == "killedUs" then
		text = L.ALERT_SEEN_KILLED:format(data.name or "?", data.victim or by, Place(data))
	elseif data.how == "killedBy" then
		text = L.ALERT_SEEN_KILLED:format(by, data.name or "?", Place(data))
	else
		text = L.ALERT_SEEN_SEES:format(by, data.name or "?", Place(data))
	end
	view:Set("text", view.text, text)
	local ago = Views.Capitalize(Views.Ago(data.ago or 0))
	view:Set("hint", view.hint, data.same and L.ALERT_SEEN_SAME:format(ago) or L.ALERT_SEEN_JOIN:format(ago))
	local canPoint = data.test or (data.mapID and Views.Coords(data.x, data.y)) ~= nil
	local canJoin = not data.same and (data.test or data.by ~= nil)
	local waypoint, join = view.buttons.waypoint, view.buttons.join
	if canPoint then waypoint:Show() else waypoint:Hide() end
	if canJoin then join:Show() else join:Hide() end
	TL(waypoint, view.strip, 398, canJoin and 30 or 44)
	view.texts.waypoint, view.texts.join = canPoint and true or nil, canJoin and true or nil
end

-- 10. In your zone: lighter, a slim strip, a sand title, no pin, no claw;
-- the zone is not said again (it is mine); Repère.
BUILD.zone = function(view)
	local strip = Strip(view, "stripZone", 500, 76, 0.9766, 0.5938)
	view.face = Face(strip, 38, "faceRingBone")
	TL(view.face, strip, 22, 19)
	view.title = Text(strip, 15, C.sand, true, 320, "LEFT")
	TL(view.title, strip, 74, 20)
	view.line = Text(strip, 11, C.bone, false, 330, "LEFT")
	TL(view.line, strip, 74, 42)
	local waypoint = Button(view, strip, "waypoint", L.ALERT_WAYPOINT, false, 410, 27, 70, 22)
	view:Anim(waypoint, FadeIn(0.45))
	Tag(view, "TOPRIGHT", "TOPRIGHT", -26, -6)
end

FILL.zone = function(view, data)
	Views.SetFace(view.face, data.race, data.sex, data.class)
	view:Set("title", view.title, L.ALERT_ZONE_TITLE:format(data.name or "?"))
	local ago = Views.Ago(data.ago or 0)
	local x, y = Views.Coords(data.x, data.y)
	local at = x and L.ALERT_ZONE_AT:format(x, y) or ""
	local by = data.by or L.ALERT_A_MEMBER
	local text
	if data.how == "killedUs" then
		text = Views.Sexed("ALERT_ZONE_KILLED_US", data.sex):format(data.victim or by, ago, at)
	elseif data.how == "killedBy" then
		text = Views.Sexed("ALERT_ZONE_KILLED_BY", data.sex):format(by, ago, at)
	else
		text = Views.Sexed("ALERT_ZONE_SEEN", data.sex):format(by, ago, at)
	end
	if (data.total or 0) > 0 then
		text = L.ALERT_ZONE_PRIZE:format(text, Views.Money(data.total))
	else
		text = L.ALERT_ZONE_HONOR:format(text)
	end
	view:Set("line", view.line, text)
	local canPoint = data.test or (data.mapID ~= nil and x ~= nil)
	if canPoint then view.buttons.waypoint:Show() else view.buttons.waypoint:Hide() end
	view.texts.waypoint = canPoint and true or nil
end

--------------------------------------------------------------------------------
-- The windows: they wait for the end of a fight
--------------------------------------------------------------------------------

-- A window of tanned leather, a bronze edge, a seam inside; it pops in,
-- unless another way in is given.
local function Panel(view, width, height, comeIn)
	local panel = CreateFrame("Frame", nil, view.frame)
	panel:SetSize(width, height)
	panel:SetPoint("TOP", view.frame, "TOP", 0, 0)
	pcall(panel.EnableMouse, panel, true)
	local leather = Tex(panel, "hide", "BACKGROUND", 0)
	leather:SetPoint("TOPLEFT", 4, -4)
	leather:SetPoint("BOTTOMRIGHT", -4, 4)
	if type(Views.TEXTURES.hide) == "string" then
		pcall(leather.SetTexture, leather, Views.TEXTURES.hide, "REPEAT", "REPEAT")
		pcall(leather.SetTexCoord, leather, 0, (width - 8) / 256, 0, (height - 8) / 256)
	end
	local border = Tex(panel, "windowBorder", "BORDER", 0)
	border:SetAllPoints()
	local seam = Tex(panel, "seam", "BORDER", 1)
	seam:SetPoint("TOPLEFT", 8, -8)
	seam:SetPoint("BOTTOMRIGHT", -8, 8)
	if not (Slice(border, 12) and Slice(seam, 16)) then
		border:Hide()
		seam:Hide()
		Border(panel, 0.48, 0.35, 0.21, 1)
	end
	view:Anim(panel, comeIn or PopIn(0, 0.3))
	view.panel = panel
	return panel
end

-- 12. Camped: three red claw marks, one per death; put a price on its head?
BUILD.camp = function(view)
	local panel = Panel(view, 440, 230)
	view.face = Face(panel, 56, "faceRingBone")
	TL(view.face, panel, 24, 26)
	view.title = Text(panel, 22, C.blood, true, 320, "LEFT")
	TL(view.title, panel, 96, 22)
	view.text = Para(panel, 96, 52, 320, 12, C.bone)
	view.marks = {}
	for index = 1, 5 do
		local mark = Tex(panel, "slashes", "OVERLAY", 2)
		TL(mark, panel, 96 + (index - 1) * 34, 100, 26, 26)
		local at = 0.35 + (index - 1) * 0.22
		view:Anim(mark, Fade(at, 0.05, 0, 1), Grow(at, 0.18, 0.05, 0.05, 1, 1, "TOPLEFT", 0, 0, "OUT"))
		view.marks[index] = mark
	end
	view.ask = Text(panel, 13, C.gold, false, 392)
	TL(view.ask, panel, 24, 132)
	view:Anim(view.ask, RiseIn(1.05))
	for _, spec in ipairs({ { "post", L.ALERT_CAMP_POST, true, 53, 110 }, { "later", L.ALERT_LATER, false, 175, 90 },
		{ "notThis", L.ALERT_CAMP_NOT_THIS, false, 277, 110 } }) do
		local button = Button(view, panel, spec[1], spec[2], spec[3], spec[4], 156, spec[5], 24)
		view:Anim(button, FadeIn(1.2))
	end
	local never = Button(view, panel, "never", L.ALERT_CAMP_NEVER, false, 310, 196, 106, 18)
	view:Anim(never, FadeIn(1.35))
	view.extra = Text(panel, 10, C.muted, false, 270, "LEFT")
	TL(view.extra, panel, 24, 199)
	Tag(view, "TOPRIGHT", "TOPRIGHT", -40, -12)
end

FILL.camp = function(view, data)
	Views.SetFace(view.face, data.race, data.sex, data.class)
	view:Set("title", view.title, L.ALERT_CAMP_TITLE)
	local minutes = (data.minutes or 1) <= 1 and L.ALERT_MINUTES_ONE or L.ALERT_MINUTES_MANY:format(data.minutes)
	local text
	if data.zone and data.zone ~= "" then
		text = L.ALERT_CAMP_TEXT:format(data.name or "?", data.deaths or 3, minutes, data.zone)
	else
		text = L.ALERT_CAMP_TEXT_NOZONE:format(data.name or "?", data.deaths or 3, minutes)
	end
	view:Set("text", view.text, text)
	local shown = math.max(1, math.min(5, data.deaths or 3))
	for index, mark in ipairs(view.marks) do
		if index <= shown then mark:Show() else mark:Hide() end
	end
	view:Set("ask", view.ask, L.ALERT_CAMP_ASK)
	local extra = {}
	if data.guild then extra[#extra + 1] = L.ALERT_CAMP_GUILD:format(data.guild) end
	if (data.others or 0) == 1 then
		extra[#extra + 1] = L.ALERT_CAMP_OTHERS_ONE
	elseif (data.others or 0) > 1 then
		extra[#extra + 1] = L.ALERT_CAMP_OTHERS:format(data.others)
	end
	view:Set("extra", view.extra, table.concat(extra, " "))
end

-- 11. A join request, at the member who saw the target: drawn as a strip,
-- kept as a window (it waits for the end of a fight, 60 s or a choice).
BUILD.join = function(view)
	local strip = Strip(view, "stripJoin", 480, 96, 0.9375, 0.75)
	pcall(strip.EnableMouse, strip, true)
	view.face = Face(strip, 46, "faceRingBone")
	TL(view.face, strip, 22, 25)
	view.target = Face(strip, 22, "faceRingBone")
	TL(view.target, strip, 52, 51)
	view.title = Text(strip, 16, C.gold, true, 290, "LEFT")
	TL(view.title, strip, 84, 20)
	view.line = Text(strip, 11, C.bone, false, 290, "LEFT")
	TL(view.line, strip, 84, 44)
	view.hint = Text(strip, 10, C.muted, false, 290, "LEFT")
	TL(view.hint, strip, 84, 61)
	Button(view, strip, "invite", L.ALERT_INVITE, true, 382, 24, 76, 22)
	Button(view, strip, "refuse", L.ALERT_REFUSE, false, 382, 54, 76, 22)
	view.slot = { x = 180, y = 80, w = 76, h = 22 }
	Tag(view, "TOPRIGHT", "TOPRIGHT", -16, -8)
end

FILL.join = function(view, data)
	Views.SetFace(view.face, data.race, data.sex, data.class)
	Views.SetFace(view.target, data.targetRace, data.targetSex, data.targetClass)
	view:Set("title", view.title, L.ALERT_JOIN_TITLE:format(data.from or "?"))
	local why
	if data.ago then
		why = L.ALERT_JOIN_WHY:format(data.name or "?", Views.Ago(data.ago))
	else
		why = L.ALERT_JOIN_WHY_BARE:format(data.name or "?")
	end
	view:Set("line", view.line, why)
	view:Set("hint", view.hint, Views.Sexed("ALERT_JOIN_HINT", data.sex))
	SlotButton(view, "invite", data.button == "fake")
	view.texts.button = data.button
end

-- The question about enemy nameplates, asked once.
BUILD.plates = function(view)
	local panel = Panel(view, 400, 170)
	view.title = Text(panel, 20, C.gold, true, 352, "LEFT")
	TL(view.title, panel, 24, 22)
	view.text = Para(panel, 24, 50, 352, 12, C.bone)
	view.note = Text(panel, 10, C.muted, false, 352, "LEFT")
	TL(view.note, panel, 24, 92)
	Button(view, panel, "on", L.ALERT_PLATES_ON, true, 84, 118, 104, 24)
	Button(view, panel, "no", L.ALERT_PLATES_NO, false, 212, 118, 104, 24)
	Tag(view, "TOPRIGHT", "TOPRIGHT", -56, -12)
end

FILL.plates = function(view)
	view:Set("title", view.title, L.ALERT_PLATES_TITLE)
	view:Set("text", view.text, L.ALERT_PLATES_TEXT)
	view:Set("note", view.note, L.ALERT_PLATES_NOTE)
end

--------------------------------------------------------------------------------
-- The claim card: small, in the bottom right corner by default, never shown
-- during a fight (1.0.12; a window of 420 x 200 above the middle before)
--------------------------------------------------------------------------------

-- The card in full, on hover: who claims which head, when, and each doubt
-- as a sentence. Above the card: it stands at the bottom of the screen.
local function ClaimTip(view)
	local data = view.data or {}
	if not Theme.TooltipStart(view.panel, L.CLAIM_TO_VALIDATE, "ANCHOR_TOP") then return end
	Theme.TooltipLine(L.ALERT_CLAIM_TEXT:format(data.hunter or "?", data.name or "?"), C.bone[1], C.bone[2], C.bone[3])
	if data.t then Theme.TooltipLine(L.ALERT_CLAIM_WHEN:format(Views.When(data.t)), C.sand[1], C.sand[2], C.sand[3]) end
	for _, doubt in ipairs(data.doubts or {}) do Theme.TooltipLine(doubt, C.blood[1], C.blood[2], C.blood[3]) end
	Theme.TooltipShow()
end

local function ClaimTipOff(view)
	if not view.tipOn then return end
	view.tipOn = false
	Theme.TooltipHide()
end

-- A claim to validate, for its poster and the heralds: who claims which
-- head and when, the doubts in a few words (in full on hover); Valider,
-- Contester, Plus tard. It slides in from the right.
BUILD.claim = function(view)
	local panel = Panel(view, 300, 104, Slide(0, 30, 0, 0.3))
	view.title = Text(panel, 13, C.gold, true, 180, "LEFT")
	TL(view.title, panel, 14, 11)
	view.when = Text(panel, 10, C.sand, false, 88, "RIGHT")
	view.when:SetPoint("TOPRIGHT", panel, "TOPRIGHT", -14, -13)
	view.text = Para(panel, 14, 29, 272, 11, C.bone)
	view.text:SetHeight(26)
	view.doubts = Text(panel, 10, C.blood, false, 272, "LEFT")
	TL(view.doubts, panel, 14, 57)
	Button(view, panel, "validate", L.CLAIM_VALIDATE, true, 14, 74, 84, 20)
	Button(view, panel, "contest", L.CLAIM_CONTEST, false, 108, 74, 84, 20)
	Button(view, panel, "later", L.ALERT_LATER, false, 202, 74, 84, 20)
	-- "Essai" where the date goes: a test has none.
	Tag(view, "TOPRIGHT", "TOPRIGHT", -12, -9)
	panel:SetScript("OnEnter", function()
		view.tipOn = true
		Util.Guard("alerts-claim-tip", ClaimTip, view)
	end)
	panel:SetScript("OnLeave", function() ClaimTipOff(view) end)
	view.onHide = ClaimTipOff
end

FILL.claim = function(view, data)
	view:Set("title", view.title, L.CLAIM_TO_VALIDATE)
	view:Set("when", view.when, (data.t and not data.test) and Views.When(data.t) or "")
	view:Set("text", view.text, L.ALERT_CLAIM_TEXT:format(data.hunter or "?", data.name or "?"))
	local short = {}
	for _, doubt in ipairs(data.short or {}) do short[#short + 1] = doubt end
	view:Set("doubts", view.doubts, Views.Capitalize(table.concat(short, ", ")))
	-- The tooltip open on the card says the claim as it stands.
	if view.tipOn then Util.Guard("alerts-claim-tip", ClaimTip, view) end
end

--------------------------------------------------------------------------------
-- The views, made once each
--------------------------------------------------------------------------------

local views = {}

function Views.Get(kind, holder)
	local view = views[kind]
	if view then return view end
	local build = BUILD[kind]
	if not build then error("no view for " .. tostring(kind)) end
	local family = Views.FAMILY[kind]
	local width, height = 760, 260
	if family ~= "banner" then width, height = Views.SIZES[family][1], Views.SIZES[family][2] end
	view = NewView(kind, holder, width, height)
	build(view)
	view.fill = FILL[kind]
	views[kind] = view
	return view
end

-- The view of a kind, if it was ever made (tests).
function Views.Peek(kind)
	return views[kind]
end

-- A small card on the side: another member's kill, as the feed says it.
function Views.Side(parent)
	local view = setmetatable({ kind = "side", anims = {}, texts = {}, buttons = {} }, View)
	local frame = CreateFrame("Frame", nil, parent)
	frame:SetSize(360, 30)
	frame:Hide()
	view.frame = frame
	local back = frame:CreateTexture(nil, "BACKGROUND")
	back:SetAllPoints()
	back:SetColorTexture(0.05, 0.03, 0.02, 0.72)
	local edge = frame:CreateTexture(nil, "BORDER")
	edge:SetPoint("TOPLEFT")
	edge:SetPoint("BOTTOMLEFT")
	edge:SetWidth(2)
	edge:SetColorTexture(0.6, 0.06, 0.09, 1)
	local claw = Tex(frame, "logo", "ARTWORK")
	claw:SetSize(22, 22)
	claw:SetPoint("LEFT", 6, 0)
	view.line = Text(frame, 11, C.bone, false, 318, "LEFT")
	view.line:SetPoint("LEFT", claw, "RIGHT", 6, 0)
	view:Anim(frame, Slide(0, 40, 0))
	Tag(view, "TOPRIGHT", "TOPRIGHT", 0, 16)
	view.fill = function(self, data)
		self:Set("line", self.line, Views.FeedLine("kill", data))
	end
	return view
end

-- The claw above the nameplate of a bounty target: the logo, still, fading
-- in (1.0.9: its beat read as a zoom).
function Views.Claw(parent)
	local view = setmetatable({ kind = "claw", anims = {}, texts = {}, buttons = {} }, View)
	local frame = CreateFrame("Frame", nil, parent)
	frame:SetSize(28, 28)
	pcall(frame.SetFrameStrata, frame, "BACKGROUND")
	frame:Hide()
	view.frame = frame
	local logo = Tex(frame, "logo", "ARTWORK")
	logo:SetAllPoints()
	view:Anim(logo, FadeIn(0, 0.25))
	return view
end

--------------------------------------------------------------------------------
-- The placing of the alerts
--------------------------------------------------------------------------------

-- Around a family's frame: the dotted gold frame, its name, "Default", its
-- size and the grip in the corner. The frame itself catches the mouse.
function Views.PlaceDecor(holder, name)
	local decor = CreateFrame("Frame", nil, holder)
	decor:SetPoint("TOPLEFT", holder, "TOPLEFT", -6, 6)
	decor:SetPoint("BOTTOMRIGHT", holder, "BOTTOMRIGHT", 6, -6)
	local level = Util.Get(holder.GetFrameLevel, holder)
	if type(level) == "number" then pcall(decor.SetFrameLevel, decor, level + 40) end
	pcall(decor.EnableMouse, decor, true)
	local border = Tex(decor, "placeFrame", "OVERLAY", 0)
	border:SetAllPoints()
	if not Slice(border, 16) then
		border:Hide()
		Border(decor, C.gold[1], C.gold[2], C.gold[3], 0.8)
	end
	local label = CreateFrame("Frame", nil, decor)
	label:SetSize(150, 20)
	label:SetPoint("BOTTOMLEFT", decor, "TOPLEFT", 4, 1)
	local back = label:CreateTexture(nil, "BACKGROUND")
	back:SetAllPoints()
	back:SetColorTexture(0.12, 0.08, 0.04, 0.95)
	Border(label, C.gold[1], C.gold[2], C.gold[3], 0.7)
	local text = Text(label, 13, C.gold, true, 146)
	text:SetPoint("CENTER")
	text:SetText(name)
	local default = CreateFrame("Button", nil, decor)
	Views.StyleButton(default, L.ALERT_PLACE_DEFAULT, false, 86, 18)
	default:SetPoint("BOTTOMRIGHT", decor, "TOPRIGHT", -4, 1)
	local percent = Text(decor, 11, C.gold, false, 60, "RIGHT")
	percent:SetPoint("BOTTOMRIGHT", decor, "BOTTOMRIGHT", -22, 6)
	local grip = CreateFrame("Button", nil, decor)
	grip:SetSize(16, 16)
	grip:SetPoint("BOTTOMRIGHT", decor, "BOTTOMRIGHT", -2, 2)
	local gripTexture = Tex(grip, "grip", "OVERLAY", 1)
	gripTexture:SetAllPoints()
	gripTexture:SetVertexColor(C.gold[1], C.gold[2], C.gold[3])
	decor.label, decor.default, decor.percent, decor.grip = text, default, percent, grip
	decor:Hide()
	return decor
end

-- The bar at the bottom of the screen while placing: its title, the hint,
-- and "Done".
function Views.PlaceBar(parent)
	local bar = CreateFrame("Frame", nil, parent, "BackdropTemplate")
	bar:SetSize(820, 50)
	bar:SetPoint("BOTTOM", parent, "BOTTOM", 0, 40)
	pcall(bar.SetFrameStrata, bar, "DIALOG")
	pcall(bar.EnableMouse, bar, true)
	Theme.Panel(bar, 14, 4)
	local title = Text(bar, 17, C.gold, true, 190, "LEFT")
	title:SetPoint("LEFT", bar, "LEFT", 18, 0)
	title:SetText(L.ALERT_PLACE_TITLE)
	local hint = Text(bar, 12, C.bone, false, 470, "LEFT")
	hint:SetPoint("LEFT", bar, "LEFT", 210, 0)
	hint:SetText(L.ALERT_PLACE_HINT)
	local done = CreateFrame("Button", nil, bar)
	Views.StyleButton(done, L.ALERT_PLACE_DONE, true, 104, 26)
	done:SetPoint("RIGHT", bar, "RIGHT", -14, 0)
	bar.done = done
	bar:Hide()
	return bar
end

-- The screen darkened behind the families while placing.
function Views.PlaceOverlay(parent)
	local overlay = CreateFrame("Frame", nil, parent)
	overlay:SetAllPoints(parent)
	pcall(overlay.SetFrameStrata, overlay, "HIGH")
	pcall(overlay.SetFrameLevel, overlay, 1)
	local shade = overlay:CreateTexture(nil, "BACKGROUND")
	shade:SetAllPoints()
	shade:SetColorTexture(0, 0, 0, 0.45)
	overlay:Hide()
	return overlay
end
