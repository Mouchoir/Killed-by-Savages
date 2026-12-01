local _, ns = ...

--------------------------------------------------------------------------------
-- Settings that follow the guild
--
-- KBS is public: other guilds use it. What is new since 1.0.7 is on by
-- default for the members of Savages only (the guild of the character
-- played, by its exact name); other guilds keep what they had and turn it
-- on in the Options. A setting the player never touched follows the guild
-- of the character; one the player touched stays the player's, for the
-- whole account. Prefs.Get reads it, Prefs.Set touches it.
--------------------------------------------------------------------------------

local Identity = ns.Identity

local Prefs = {}
ns.Prefs = Prefs

Prefs.SAVAGES = "Savages"

-- key -> { for Savages, for other guilds }
Prefs.DEFAULTS = {
	look = { "savages", "classic" },       -- the board's look
	animOwn = { true, false },             -- my moments: kills, sprees, nemesis, prey, podium
	animGuild = { false, false },          -- the other members' kills
	animPodium = { true, false },          -- entering and leaving the podium
	animSpree = { false, false },          -- kill sprees (Curée to Sauvage): off by default, the user's word (1/12)
	animInCombat = { true, true },         -- banners while fighting
	rivalPeriod = { "week", "week" },      -- nemesis and favourite prey of the "week", "all" time or "both" (1.0.10, the user's word)
	nemesisMin = { 3, 3 },                 -- deaths to an enemy before it can be my nemesis (1.0.10, as before)
	preyMin = { 5, 5 },                    -- kills of an enemy before it can be my favourite prey (1.0.10, as before)
	animSounds = { true, true },
	bountyNear = { true, false },          -- look for bounty targets around me
	bountyZone = { true, false },          -- warn me when one is in my zone
	bountyProof = { true, false },         -- stamp and screenshot at each bounty kill
	campOffer = { true, false },           -- offer a bounty after being camped
	followMine = { true, true },           -- follow the bounties I post or give to
	followInstances = { false, false },    -- follow alerts in dungeons and battlegrounds
	platesPrompt = { true, false },        -- ask once to show enemy nameplates
}

function Prefs.IsSavages()
	return Identity.InGuild() and Identity.me.guild == Prefs.SAVAGES
end

function Prefs.Default(key)
	local pair = Prefs.DEFAULTS[key]
	if not pair then return nil end
	if Prefs.IsSavages() then return pair[1] end
	return pair[2]
end

function Prefs.Get(key)
	local settings = ns.db and ns.db.settings
	local value = settings and settings[key]
	if value ~= nil then return value end
	return Prefs.Default(key)
end

function Prefs.Touched(key)
	return ns.db ~= nil and ns.db.settings[key] ~= nil
end

-- Touches a setting. nil gives it back to the guild's default.
function Prefs.Set(key, value)
	if not ns.db then return end
	ns.db.settings[key] = value
	ns.Count("prefs.set." .. tostring(key))
	ns.Fire("SettingsChanged")
end
