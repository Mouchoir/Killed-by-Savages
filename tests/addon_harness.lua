-- Headless test of addon/KilledBySavages against fake Forever clients.
-- Run from the repo root with LuaJIT (Lua 5.1, like the game):
--
--   luajit tests/addon_harness.lua
--
-- The fake client is tests/forever_mock.lua. Names are fictional.

local Mock = dofile("tests/forever_mock.lua")

math.randomseed(11)

local check, section = Mock.check, Mock.section
local SECRET, advance, Serialize = Mock.SECRET, Mock.advance, Mock.Serialize
local Guid, HORDE = Mock.Guid, Mock.HORDE

local function NewClient(spec)
	spec.addon = Mock.ADDON
	-- These checks are the Classic look's: since 1.0.7 a member of Savages
	-- gets the Savages look by default (tests/look_harness.lua checks it).
	if spec.saved == nil then spec.saved = { settings = { look = "classic" } } end
	local client = Mock.NewClient(spec)
	-- These checks were written before 1.0.13, when no chat tab was made
	-- ready at login: for their characters that attempt counts as made, set
	-- at each login before its first look (25 s in). The section "the tab
	-- made ready at login" checks that path (spec.tabAtLogin).
	if not spec.tabAtLogin then
		local login = client.login
		function client.login()
			login()
			local ns = client.ns
			if ns and ns.db and ns.Db and ns.db.characters then
				local character = ns.Db.Character(client.guid)
				if character.feedTabPrepared == nil then character.feedTabPrepared = 0 end
			end
		end
	end
	return client
end

local function count(table_)
	local n = 0
	for _ in pairs(table_) do n = n + 1 end
	return n
end

-- The decoded records of a client's own journal, in seq order.
local function Journal(client)
	local ns = client.ns
	local author = client.db().authors[client.guid]
	local list = {}
	if not author then return list end
	for seq = 1, author.head or 0 do
		local text = author.log[seq]
		if text then list[#list + 1] = ns.Records.Decode(text) end
	end
	return list
end

local function Last(client)
	local list = Journal(client)
	return list[#list]
end

-- One HK on a client. Forever fires the event twice for it.
local function GainHK(client, amount)
	local st = client.state
	st.lifetime, st.session = st.lifetime + (amount or 1), st.session + (amount or 1)
	client.fire("PLAYER_PVP_KILLS_CHANGED", "player")
	client.fire("PLAYER_PVP_KILLS_CHANGED", "player")
end

--------------------------------------------------------------------------------
-- The cast
--------------------------------------------------------------------------------

local A = NewClient({
	name = "Aldric Stormhand", guid = Guid(1), class = "HUNTER", race = "Human", guild = "Savages",
	pet = "Pet-0-1234-1-0000AAA1", lifetime = 500, battleTag = "Aldric#2101", rank = 0,
})
local B = NewClient({
	name = "Brenna Ironvale", guid = Guid(2), class = "WARLOCK", race = "Dwarf", guild = "Savages",
	pet = "Pet-0-1234-1-0000BBB2", lifetime = 1200, battleTag = "Brenna#1188", rank = 2,
})
local C = NewClient({ name = "Corwin Ashdown", guid = Guid(3, 1235), class = "WARRIOR", guild = "Savages", lifetime = 80, rank = 4 })
Mock.AddPlayer(Guid(5), { name = "Edric Vale", class = "PALADIN", race = "Human", faction = "Alliance", guild = "Savages" })
Mock.SetGuildRoster({ { guid = A.guid, rank = 0 }, { guid = B.guid, rank = 2 }, { guid = C.guid, rank = 4 }, { guid = Guid(5), rank = 3 } })

--------------------------------------------------------------------------------
section("Records: codec, validation, chain")
--------------------------------------------------------------------------------

A.login()
advance(10)
local Records = A.ns.Records
local kill = {
	type = "K", seq = 7, t = 1794009143, bucket = "w", how = "kb", vtail = "6938-00ABCDEF", vname = "Grol Ashtusk",
	vclass = "WARRIOR", vrace = "Orc", vlevel = 16, mapID = 52, x = 0.4321, y = 0.6789, guild = "Savages", lifeHK = 12,
}
local text = Records.Encode(kill)
check("a kill encodes to one line", text == "K1;7;1794009143;w;kb;6938-00ABCDEF;Grol Ashtusk;WARRIOR;Orc;16;52;0.4321;0.6789;Savages;12;;", text)
local back = Records.Decode(text)
check("and decodes back", back.type == "K" and back.seq == 7 and back.vname == "Grol Ashtusk" and back.x == 0.4321 and back.lifeHK == 12)
check("decoding is cached", Records.Decode(text) == back)
check("fields with separators are flattened", Records.Encode({ type = "K", seq = 1, t = 1, bucket = "w", how = "unk",
	guild = "A;B^C", lifeHK = 1 }):find("A B C", 1, true) ~= nil)
local death = Records.Decode(Records.EncodeDeath({ seq = 8, t = 1794009577, bucket = "w", ktail = "6938-00AA00BB",
	kname = "Walter Zornickel", kclass = "HUNTER", krace = "Orc", kkind = "p", spell = "Tir des arcanes", mapID = 52, x = 0.1, y = 0.2, lifeHK = 12 }))
check("a death decodes", death.type == "D" and death.kname == "Walter Zornickel" and death.kkind == "p" and death.spell == "Tir des arcanes")
local match = Records.Decode("M1;9;1794010000;489;900;1;21;3;2;450;12000;300;523;21;1459;1234-00000005:Edric Vale:4:25:1:300,1234-00000002:Brenna Ironvale:1:9:3:80")
check("a match decodes with its scoreboard", match.type == "M" and match.bucket == "b" and match.hk == 21 and match.kb == 3 and match.live == 21
	and match.instanceID == 489 and match.lifeHK == 523 and #match.lines == 2 and match.lines[1].name == "Edric Vale" and match.lines[1].hk == 25
	and match.lines[2].tail == "1234-00000002")
check("a match round-trips through its encoder", Records.Encode(match) == "M1;9;1794010000;489;900;1;21;3;2;450;12000;300;523;21;1459;1234-00000005:Edric Vale:4:25:1:300,1234-00000002:Brenna Ironvale:1:9:3:80", Records.Encode(match))
check("the same match is recognised from every member's record", Records.SameMatch(match, Records.Decode("M1;2;1794010030;489;;;5;0;1;;;;10;0;;")) == true
	and Records.SameMatch(match, Records.Decode("M1;2;1794010030;529;;;5;0;1;;;;10;0;;")) == false
	and Records.SameMatch(match, Records.Decode("M1;2;1794010200;489;;;5;0;1;;;;10;0;;")) == false)
check("live HKs of a match do not count twice in the chain", Records.Gain(match) == 0 and Records.Gain(Records.Decode("M1;2;1794010030;489;;;5;0;1;;;;10;2;;")) == 3)
local counter = Records.Decode("X1;10;1794010100;u;19;24")
check("a counter record decodes", counter.type == "X" and counter.fromHK == 19 and counter.toHK == 24)
check("an unknown record type is ignored", Records.Decode("Z9;1;2;3") == nil and Records.Decode("K2;1;2") == nil)
local profile = Records.DecodeProfile(Records.EncodeProfile({ name = "Aldric Stormhand", class = "HUNTER", race = "Human",
	realm = "Ashbringer", playerKey = "5e7c1d90", alias = "Aldric", level = 60, baselineHK = 500, lifeHK = 512, version = "0.1.0" }))
check("a profile round-trips", profile.name == "Aldric Stormhand" and profile.playerKey == "5e7c1d90" and profile.baselineHK == 500)

local now = Mock.Server()
local plausible = Records.Decode((text:gsub("1794009143", tostring(now - 60))))
check("a plausible kill validates", Records.Validate(plausible, now) == true, select(2, Records.Validate(plausible, now)))
check("a kill from the future is refused", select(2, Records.Validate(Records.Decode(Records.Encode({ type = "K", seq = 1,
	t = now + 3600, bucket = "w", how = "unk", lifeHK = 1 })), now)) == "future")
check("a named kill needs a victim tail", select(2, Records.Validate(Records.Decode("K1;1;100;w;kb;;Someone;MAGE;Orc;;;;;;1"), now)) == "victim")
check("a level over 60 is refused", select(2, Records.Validate(Records.Decode("K1;1;100;w;kb;1-00000001;X Y;MAGE;Orc;99;;;;;1"), now)) == "level")
check("a counter record must go up", select(2, Records.Validate(Records.Decode("X1;1;100;u;5;5"), now)) == "range")

local chain = {
	Records.Decode("K1;1;100;w;unk;;;;;;;;;;501"),
	Records.Decode("K1;2;110;w;unk;;;;;;;;;;502"),
	Records.Decode("D1;3;120;w;;;;;p;;;;;502"),
	Records.Decode("M1;4;130;489;600;1;3;1;0;100;;;505;0;1459;"),
	Records.Decode("X1;5;140;u;505;509"),
	Records.Decode("K1;6;150;w;unk;;;;;;;;;;510"),
}
check("a consistent chain passes", Records.CheckChain(chain) == true)
chain[6] = Records.Decode("K1;6;150;w;unk;;;;;;;;;;512")
local okChain, breakAt = Records.CheckChain(chain)
check("a jump in the chain is caught at its seq", okChain == false and breakAt == 6, breakAt)
local gapped = { Records.Decode("K1;1;100;w;unk;;;;;;;;;;501"), Records.Decode("K1;5;150;w;unk;;;;;;;;;;540") }
check("a gap is not a break", Records.CheckChain(gapped) == true)

--------------------------------------------------------------------------------
section("Login: identity, baseline, roster, officers")
--------------------------------------------------------------------------------

local a = A.db()
local me = A.ns.Identity.me
check("the character is known by guid and tail", me.guid == Guid(1) and me.tail == "1234-00000001", me.tail)
check("the name carries the surname", me.name == "Aldric Stormhand" and me.surname == "Stormhand")
check("the enemy is the other faction", me.faction == "Alliance" and me.enemyFaction == "Horde")
check("the player key is the salted BattleTag hash", me.playerKey == Mock.Fnv("KBS:Aldric#2101"), me.playerKey)
check("the tag itself is nowhere in the saved data", not Serialize(a):find("Aldric#2101", 1, true))
local char = a.characters[Guid(1)]
check("the first run sets the HK baseline", char and char.baselineHK == 500 and char.lifeHK == 500)
check("the own profile is kept with the journal", a.authors[Guid(1)].own == true and a.authors[Guid(1)].profile.baselineHK == 500)
check("the roster maps names to guids and ranks", A.ns.Identity.Member("Brenna Ironvale").tail == "1234-00000002"
	and A.ns.Identity.MemberByTail("1235-00000003").rankIndex == 4)
check("a realm suffix or a dash still finds the member", A.ns.Identity.Member("Corwin-Ashdown-Ashbringer") ~= nil)
check("officers are the ranks with officer chat, not a fixed count",
	A.ns.Identity.IsOfficerRank(2) == true and A.ns.Identity.IsOfficerRank(3) == false)
check("the guild master is an officer", A.ns.Identity.IsOfficer() == true)
check("the officer flag check agreed with the client", a.debug.officerFlag and a.debug.officerFlag.byFlag == true and a.counter == nil
	and A.counter("officerFlagMismatch") == 0)
check("every frFR string has an English key", (function()
	for key in pairs(A.ns.LocaleKeys.frFR) do
		if not A.ns.LocaleKeys.enUS[key] then return false end
	end
	return true
end)())
check("the version comes from the TOC", A.ns.VERSION == "0.1.0-test", A.ns.VERSION)
A.slash("status")
check("/kbs status answers", A.said("Version 0.1.0-test") and A.said("Savages"))

--------------------------------------------------------------------------------
section("Kills in the world")
--------------------------------------------------------------------------------

-- My own killing blow: PARTY_KILL, the enemy's death, then the HK.
A.state.target = HORDE[1].guid
A.fire("PARTY_KILL", A.guid, HORDE[1].guid)
A.fire("UNIT_DIED", HORDE[1].guid)
GainHK(A)
advance(5)
local record = Last(A)
check("my killing blow becomes a kill record", record and record.type == "K" and record.how == "kb", record and record.how)
check("with the victim named from the GUID", record.vtail == "1234-00000065" and record.vname == "Gruk Bonecrusher" and record.vrace == "Orc" and record.vclass == "WARRIOR")
check("with level and position", record.vlevel == 60 and record.mapID == 1424 and record.x == 0.6123)
check("with the guild and the counter after the kill", record.guild == "Savages" and record.lifeHK == 501)
check("the counter is remembered for the next login", a.characters[Guid(1)].lifeHK == 501)
check("the pending HK was cleared", #a.pending == 0)

-- A groupmate's blow that gives me the HK too.
A.state.group = { kind = "party", others = { { guid = B.guid, pet = B.state.pet } } }
A.fire("PARTY_KILL", B.guid, HORDE[2].guid)
A.fire("UNIT_DIED", HORDE[2].guid)
GainHK(A)
advance(5)
check("a groupmate's blow with my HK is a group kill", Last(A).how == "grp" and Last(A).vname == "Zaljin Darkspear")

-- A groupmate's pet.
A.fire("PARTY_KILL", B.state.pet, HORDE[3].guid)
GainHK(A)
advance(5)
check("a groupmate's pet counts as the group's blow", Last(A).how == "grp" and Last(A).vname == "Moro Stillwind")

-- My own pet.
A.fire("PARTY_KILL", A.state.pet, HORDE[4].guid)
GainHK(A)
advance(5)
check("my pet's blow is a pet kill", Last(A).how == "pet")

-- A groupmate's blow with no HK for me is nothing for me.
local before = #Journal(A)
A.fire("PARTY_KILL", B.guid, HORDE[5].guid)
advance(5)
check("a group blow without my HK is not my kill", #Journal(A) == before)

-- An assist, as seen in game: the enemy dies next to us, the HK comes 0.24 s
-- later, nobody in the group landed the blow.
A.state.nameplates = { nameplate1 = HORDE[6].guid }
A.fire("UNIT_DIED", HORDE[6].guid)
advance(0.24)
GainHK(A)
advance(5)
record = Last(A)
check("an HK with no blow in the group names the enemy who died", record.how == "ast" and record.vname == "Vexa Cinderhorn" and record.vrace == "Tauren")
A.state.nameplates = nil

-- A friendly death at that moment is never the victim.
A.fire("UNIT_DIED", Guid(5))
GainHK(A)
advance(5)
check("a friendly death is not taken for the victim", Last(A).how == "unk" and Last(A).vtail == nil)

-- Two enemies die together for one HK: not guessed.
A.fire("UNIT_DIED", HORDE[1].guid)
A.fire("UNIT_DIED", HORDE[2].guid)
GainHK(A)
advance(5)
check("one HK for two enemy deaths stays unnamed", Last(A).how == "unk" and A.counter("detect.ambiguous") == 1)

-- Two HKs at once for two enemy deaths: both named, counters in order.
A.fire("UNIT_DIED", HORDE[3].guid)
A.fire("UNIT_DIED", HORDE[4].guid)
GainHK(A, 2)
advance(5)
local journal = Journal(A)
local penultimate, ultimate = journal[#journal - 1], journal[#journal]
check("two HKs for two enemy deaths name both", penultimate.how == "ast" and ultimate.how == "ast" and penultimate.vname ~= ultimate.vname)
check("and chain their counters", penultimate.lifeHK + 1 == ultimate.lifeHK and ultimate.lifeHK == A.state.lifetime)
check("the chain of the whole journal holds", Records.CheckChain(Journal(A)) == true)
A.state.group = nil

-- A death 4 s before the HK is not its victim.
A.fire("UNIT_DIED", HORDE[5].guid)
advance(4)
GainHK(A)
advance(5)
check("a death 4 s before the HK is not its victim", Last(A).how == "unk")


-- A kill by someone outside the group is not ours even with an HK nearby.
before = #Journal(A)
A.fire("PARTY_KILL", "Player-1234-0000FFFF", HORDE[6].guid)
advance(5)
check("a blow by a stranger records nothing", #Journal(A) == before and A.counter("detect.killByOther") == 1)

-- Every record so far was broadcast to the modules.
check("each record fired RecordAdded", A.counter("records.own.K") == #Journal(A))

--------------------------------------------------------------------------------
section("Deaths")
--------------------------------------------------------------------------------

A.state.recap = { {
	sourceName = "Gruk Bonecrusher", sourceGUID = HORDE[1].guid, sourceFlags = 0x548,
	destName = "Aldric Stormhand", destGUID = A.guid, spellName = "Frappe mortelle", spellId = 12294,
	amount = 1450, overkill = 120, hideCaster = false, timestamp = 12345.6, event = "SPELL_DAMAGE",
} }
A.state.recapReadyAt = Mock.Now() + 1.2
A.fire("PLAYER_DEAD")
advance(6)
record = Last(A)
check("a PvP death is recorded with its killer", record.type == "D" and record.kkind == "p" and record.kname == "Gruk Bonecrusher" and record.krace == "Orc")
check("with the spell and the position", record.spell == "Frappe mortelle" and record.mapID == 1424)
check("and the unchanged counter", record.lifeHK == A.state.lifetime)

A.state.recap = { { sourceName = "Schwarzesau", sourceGUID = "Pet-0-1234-1-0000CCC3", sourceFlags = 0x1148, spellName = "Morsure" } }
A.state.recapReadyAt = Mock.Now()
A.fire("PLAYER_DEAD")
advance(6)
check("a pet's blow is recorded as a pet with its name", Last(A).type == "D" and Last(A).kkind == "e" and Last(A).kname == "Schwarzesau")
check("a pet nobody saw has no owner, and the trail says none was found", Last(A).oname == nil and Last(A).otail == nil
	and A.counter("detect.petOwner.none") == 1 and A.db().debug.petOwner[#A.db().debug.petOwner].how == "none")
do
	local bare = {}
	for key, value in pairs(Last(A)) do bare[key] = value end
	bare.alevel = nil
	check("a death with no owner keeps the text it always had, its author's own level aside", Last(A).alevel == 60
		and not Records.EncodeDeath(bare):find(";;;;;;$") and select(2, Records.EncodeDeath(bare):gsub(";", "")) == 16)
end

do
-- A pet shown with its owner, as nameplates: the owner is learned then, and
-- found at the recap, though both are gone by that time.
local PET_A, PET_B = "Pet-0-1234-1-0000DDD4", "Pet-0-1234-1-0000EEE5"
A.state.petOwners = { [PET_A] = HORDE[6].guid, [PET_B] = HORDE[3].guid }
A.state.nameplates = { nameplate1 = PET_A, nameplate2 = HORDE[6].guid }
A.fire("NAME_PLATE_UNIT_ADDED", "nameplate1")
A.state.nameplates = nil
A.state.recap = { { sourceName = "Void", sourceGUID = PET_A, sourceFlags = 0x1148, spellName = "Tourment" } }
A.state.recapReadyAt = Mock.Now()
A.fire("PLAYER_DEAD")
advance(6)
record = Last(A)
check("a pet seen with its owner names the owner at the recap: name, class, race, level", record.kname == "Void"
	and record.oname == HORDE[6].name and record.otail == A.ns.Util.Tail(HORDE[6].guid) and record.oclass == "HUNTER"
	and record.orace == "Tauren" and record.olevel == 60 and A.counter("detect.petOwner.unit") == 1,
	("%s %s %s"):format(tostring(record.oname), tostring(record.otail), tostring(record.olevel)))
check("the owner travels in the record and is read back the same", Records.Validate(record) == true
	and Records.Decode(Records.EncodeDeath(record)).oname == HORDE[6].name
	and Records.Decode(Records.EncodeDeath(record)).olevel == 60 and Records.Decode(Records.EncodeDeath(record)).kcon == record.kcon)
local ownerless = Records.Decode(Records.EncodeDeath(record))
ownerless.kkind = "p"
check("an owner on a death that is no pet's is refused", select(2, Records.Validate(ownerless)) == "owner")

-- The client keeps the owning unit secret: the pet's tooltip still names
-- the owner, read as the recap comes while the pet is shown.
A.state.ownerSecret = true
A.state.nameplates = { nameplate1 = PET_B, nameplate2 = HORDE[3].guid }
A.state.recap = { { sourceName = "Grondin", sourceGUID = PET_B, sourceFlags = 0x1148, spellName = "Griffure" } }
A.state.recapReadyAt = Mock.Now()
A.fire("PLAYER_DEAD")
advance(6)
record = Last(A)
check("with the owning unit secret, the pet's tooltip names the owner, with nothing else", record.kname == "Grondin"
	and record.oname == HORDE[3].name and record.otail == nil and record.olevel == nil
	and A.counter("identity.petOwner.unitSecret") >= 1 and A.counter("detect.petOwner.tooltip") == 1, tostring(record.oname))
-- Both secret: nothing is said, and the trail notes it.
A.state.tooltipSecret = true
A.state.petOwners[PET_B], A.state.petOwners["Pet-0-1234-1-0000FFF6"] = nil, HORDE[3].guid
A.state.nameplates = { nameplate1 = "Pet-0-1234-1-0000FFF6", nameplate2 = HORDE[3].guid }
A.state.recap = { { sourceName = "Ombre", sourceGUID = "Pet-0-1234-1-0000FFF6", sourceFlags = 0x1148 } }
A.state.recapReadyAt = Mock.Now()
A.fire("PLAYER_DEAD")
advance(6)
check("with both secret, the pet has no owner and the trail says so", Last(A).kname == "Ombre" and Last(A).oname == nil
	and A.counter("identity.petOwner.tooltipSecret") >= 1 and A.counter("detect.petOwner.none") == 2
	and #A.db().debug.petOwner == 4)
-- Named by its tooltip alone, the owner is a player read lately: names are
-- unique on Forever, so the record takes its tail, class and race (1.0.10).
local PET_C = "Pet-0-1234-1-0000ABC7"
A.state.tooltipSecret = nil
A.state.petOwners[PET_C] = HORDE[5].guid
A.state.nameplates = { nameplate3 = HORDE[5].guid }
A.fire("NAME_PLATE_UNIT_ADDED", "nameplate3")
A.state.nameplates = { nameplate1 = PET_C }
A.state.recap = { { sourceName = "Ronron", sourceGUID = PET_C, sourceFlags = 0x1148, spellName = "Griffure" } }
A.state.recapReadyAt = Mock.Now()
A.fire("PLAYER_DEAD")
advance(6)
record = Last(A)
check("named by its tooltip alone, the owner read lately gives its tail, class and race", record.kname == "Ronron"
	and record.oname == HORDE[5].name and record.otail == A.ns.Util.Tail(HORDE[5].guid) and record.oclass == "ROGUE"
	and record.orace == "Orc" and A.counter("detect.petOwner.byName") == 1 and A.counter("detect.petOwner.tooltip") == 2,
	("%s %s"):format(tostring(record.oname), tostring(record.otail)))
A.state.ownerSecret, A.state.tooltipSecret, A.state.petOwners, A.state.nameplates = nil, nil, nil, nil

-- Nothing told the owner: the recap's lone hunter or warlock is taken for
-- it, and in any other case nobody is (1.0.10, the strict rule).
local Tail = A.ns.Util.Tail
local HUNTER, WARRIOR = HORDE[6], HORDE[1]
local WARLOCK = { guid = Guid(160), name = "Morgath Vilecaller" }
Mock.AddPlayer(WARLOCK.guid, { name = WARLOCK.name, class = "WARLOCK", race = "Orc", faction = "Horde" })
local PET_D, PET_E, PET_F = "Pet-0-1234-1-0000BCD8", "Pet-0-1234-1-0000CDE9", "Pet-0-1234-1-0000DEFA"
local CREATURE = "Creature-0-1234-0-1-2738-0000ABCD"
local function Hit(guid, name, at)
	return { sourceGUID = guid, sourceName = name, sourceFlags = 0x548, spellName = "Coup", amount = 300, timestamp = at }
end
local function Recap(...)
	A.state.recap = { ... }
	A.state.recapReadyAt = Mock.Now()
	A.fire("PLAYER_DEAD")
	advance(6)
	return Last(A)
end
local deduced, was = A.counter("detect.petOwner.recap"), {}
for _, why in ipairs({ "none", "players", "pet", "secret", "class" }) do was[why] = A.counter("detect.recapOwner." .. why) end
local function Declined(why) return A.counter("detect.recapOwner." .. why) - was[why] end

record = Recap(Hit(PET_D, "Cat"), Hit(HUNTER.guid, HUNTER.name), Hit(A.guid, A.state.name), Hit(PET_D, "Cat"),
	Hit(CREATURE, "Chok'sul"), { event = "ENVIRONMENTAL_DAMAGE", amount = 50 })
check("no owner known: the pet's death goes to the recap's lone hunter, past the character's own hit, a creature's and a fall",
	record.kname == "Cat" and record.otail == Tail(HUNTER.guid) and record.oname == HUNTER.name and record.oclass == "HUNTER"
	and record.orace == "Tauren" and A.counter("detect.petOwner.recap") == deduced + 1
	and A.db().debug.petOwner[#A.db().debug.petOwner].how == "recap", tostring(record.oname))
record = Recap(Hit(PET_E, "Diablotin"), Hit(WARLOCK.guid, WARLOCK.name), Hit(WARLOCK.guid, WARLOCK.name))
check("or to its lone warlock, however many hits", record.otail == Tail(WARLOCK.guid) and record.oclass == "WARLOCK"
	and A.counter("detect.petOwner.recap") == deduced + 2, tostring(record.oname))
-- The fall is the blow: the falls and the names below keep the checks of
-- "Our killers" and of the deaths after a hit as they were.
record = Recap({ event = "ENVIRONMENTAL_DAMAGE", amount = 50, timestamp = 500 }, Hit(PET_E, "Diablotin", 498),
	Hit(WARLOCK.guid, WARLOCK.name, 496))
check("a pet's hit before a fall: the pet killed, and the recap's warlock owns it", record.kname == "Diablotin"
	and record.via == "e" and record.after == 2 and record.otail == Tail(WARLOCK.guid), tostring(record.oname))
record = Recap(Hit(PET_D, "Pelote"), Hit(WARRIOR.guid, WARRIOR.name))
check("a lone player who is no hunter nor warlock is not taken", record.kname == "Pelote" and record.otail == nil
	and record.oname == nil and Declined("class") == 1)
record = Recap(Hit(PET_D, "Moustache"), Hit(HUNTER.guid, HUNTER.name), Hit(WARRIOR.guid, WARRIOR.name))
check("two players in the recap: no owner", record.otail == nil and Declined("players") == 1)
record = Recap(Hit(PET_D, "Minou"), Hit(HUNTER.guid, HUNTER.name), Hit(PET_E, "Diablotin"))
check("another pet in the recap: no owner", record.otail == nil and Declined("pet") == 1)
record = Recap(Hit(PET_D, "Tigrou"), Hit(HUNTER.guid, HUNTER.name), Hit(Mock.SECRET, "?"))
check("a hit whose source the client hides: no owner", record.otail == nil and Declined("secret") == 1)
local hidden = Hit(WARRIOR.guid, WARRIOR.name)
A.state.secretTable = hidden
record = Recap(Hit(PET_D, "Caramel"), Hit(HUNTER.guid, HUNTER.name), hidden)
A.state.secretTable = nil
check("a hit the client keeps secret whole: no owner", record.otail == nil and Declined("secret") == 2)
record = Recap(Hit(PET_D, "Filou"), Hit(PET_D, "Filou"))
check("the pet alone in the recap: no owner", record.otail == nil and Declined("none") == 1
	and A.counter("detect.petOwner.recap") == deduced + 3)
-- An owner the client told wins over the recap.
A.state.petOwners = { [PET_F] = HORDE[3].guid }
A.state.nameplates = { nameplate1 = PET_F, nameplate2 = HORDE[3].guid }
A.fire("NAME_PLATE_UNIT_ADDED", "nameplate1")
A.state.nameplates = nil
record = Recap(Hit(PET_F, "Plume"), Hit(HUNTER.guid, HUNTER.name))
check("an owner the client told wins over the recap's hunter", record.otail == Tail(HORDE[3].guid)
	and A.counter("detect.petOwner.recap") == deduced + 3, tostring(record.oname))
A.state.petOwners = nil
end

before = #Journal(A)
A.state.recap = { { sourceName = "Chok'sul", sourceGUID = "Creature-0-1234-0-1-2738-0000ABCD", sourceFlags = 0xA48, spellName = nil } }
A.fire("PLAYER_DEAD")
advance(6)
check("a death to a creature is not recorded", #Journal(A) == before and A.counter("detect.deathNotPvp") == 1)

-- A death in the seconds an HK still waits to be matched: the death is
-- written first and must carry the count the chain stands at, not the
-- counter already moved by the kill written after it.
local beforePending = A.state.lifetime
GainHK(A)
A.state.recap = { {
	sourceName = "Gruk Bonecrusher", sourceGUID = HORDE[1].guid, sourceFlags = 0x548,
	destName = "Aldric Stormhand", destGUID = A.guid, spellName = "Frappe mortelle", spellId = 12294,
} }
A.state.recapReadyAt = Mock.Now()
A.fire("PLAYER_DEAD")
advance(6)
local journalA = Journal(A)
local pendingDeath, pendingKill = journalA[#journalA - 1], journalA[#journalA]
check("a death during a pending kill comes first with the count before the kill", pendingDeath.type == "D" and pendingKill.type == "K"
	and pendingDeath.lifeHK == beforePending and pendingKill.lifeHK == beforePending + 1 and Records.CheckChain(journalA) == true,
	("%s %s / %s %s"):format(pendingDeath.type, tostring(pendingDeath.lifeHK), pendingKill.type, tostring(pendingKill.lifeHK)))

before = #Journal(A)
A.state.recap = nil
A.fire("PLAYER_DEAD")
advance(12)
check("no recap is counted, not recorded", #Journal(A) == before and A.counter("detect.deathNoRecap") == 1)

-- The client fires PLAYER_DEAD twice at times, within the same second: one
-- death, one record.
before = #Journal(A)
A.state.recap = { { sourceName = "Gruk Bonecrusher", sourceGUID = HORDE[1].guid, sourceFlags = 0x548, spellName = "Frappe mortelle" } }
A.state.recapReadyAt = Mock.Now()
A.fire("PLAYER_DEAD")
A.fire("PLAYER_DEAD")
advance(6)
check("a second PLAYER_DEAD in the same second is the same death", #Journal(A) == before + 1 and A.counter("detect.deathRepeated") == 1,
	#Journal(A) - before)
advance(10)
A.fire("PLAYER_DEAD")
advance(6)
check("a death seconds later is a new one", #Journal(A) == before + 2 and A.counter("detect.deathRepeated") == 1)

-- A journal written before that fix can hold the same death twice in a
-- row: the stats count it once.
-- In a guild of its own, so nothing of it reaches the others.
local Thane = NewClient({ name = "Thane Ironward", guid = Guid(41), class = "WARRIOR", race = "Dwarf", guild = "Ironward Company", lifetime = 40, rank = 3 })
Thane.login()
advance(5)
local twice = {
	type = "D", t = Mock.Server(), bucket = "w", ktail = Thane.ns.Util.Tail(HORDE[1].guid), kname = "Gruk Bonecrusher", kclass = "WARRIOR",
	krace = "Orc", kkind = "p", spell = "Frappe mortelle", mapID = 1424, x = 0.4, y = 0.5, lifeHK = 40,
}
for _ = 1, 2 do
	local copy = {}
	for key, value in pairs(twice) do copy[key] = value end
	Thane.ns.Records.AppendOwn(copy)
end
local tStats = Thane.ns.Stats.Character(Thane.guid, "all", "w")
check("the same death twice in a row counts once in the stats", #Journal(Thane) == 2 and tStats.deaths == 1
	and Thane.ns.Stats.AuthorAggregate(Thane.guid).repeated == 1, tStats.deaths)
check("and shows once in the feed", #Thane.ns.Stats.Feed(10, "w") == 1, #Thane.ns.Stats.Feed(10, "w"))

--------------------------------------------------------------------------------
section("Battlegrounds")
--------------------------------------------------------------------------------

-- As seen in game: the counter and the recap stay readable in a
-- battleground, enemies and the scoreboard are secret until the match ends,
-- and chat is in lockdown.
local function EnterBG(client)
	local st = client.state
	st.bucket, st.zone, st.subzone, st.mapID = "bg", "Vallée d'Alterac", "Pic de Dun Baldar", 1459
	st.secretIdentity, st.secretStats, st.secretScore, st.chatLocked = true, false, true, true
	st.score = nil
	client.fire("PLAYER_ENTERING_WORLD", false, false)
end

local function LeaveBG(client)
	local st = client.state
	st.bucket, st.zone, st.subzone, st.mapID = "world", "Contreforts de Hautebrande", "Moulin-de-Tarren", 1424
	st.secretIdentity, st.secretStats, st.secretScore, st.chatLocked = false, false, false, false
	st.score = nil
	client.fire("PLAYER_ENTERING_WORLD", false, false)
end

before = #Journal(A)
EnterBG(A)
A.fire("PARTY_KILL", SECRET, SECRET)
A.fire("UNIT_DIED", SECRET)
A.state.lifetime = A.state.lifetime + 3
A.fire("PLAYER_PVP_KILLS_CHANGED", "player")
advance(5)
check("HKs inside a battleground are kills with no victim, placed by subzone", #Journal(A) == before + 3 and Last(A).type == "K"
	and Last(A).how == "bg" and Last(A).bucket == "b" and Last(A).vtail == nil and Last(A).sub == "Pic de Dun Baldar", Last(A).how)
check("their counters chain", Last(A).lifeHK == A.state.lifetime and Records.CheckChain(Journal(A)) == true)
A.state.recap = { { sourceName = "Ren Steelfeather", sourceGUID = HORDE[6].guid, sourceFlags = 0x548, spellName = "Morsure de serpent" } }
A.state.recapReadyAt = Mock.Now()
A.fire("PLAYER_DEAD")
advance(6)
check("a death in a battleground is recorded with its killer", Last(A).type == "D" and Last(A).bucket == "b" and Last(A).kname == "Vexa Cinderhorn"
	and Last(A).sub == "Pic de Dun Baldar")
A.state.recap = nil

-- The match ends: the scoreboard opens up, with a guildmate who has no addon.
A.state.score = {
	{ name = "Aldric Stormhand", guid = A.guid, kb = 3, hk = 3, deaths = 1, honor = 120, faction = 1, class = "HUNTER", race = "Humain" },
	{ name = "Edric Vale", guid = Guid(5), kb = 4, hk = 25, deaths = 1, honor = 300, faction = 1, class = "PALADIN", race = "Humain" },
	{ name = "Gruk Bonecrusher", guid = HORDE[1].guid, kb = 6, hk = 30, deaths = 5, honor = 700, faction = 0, class = "WARRIOR", race = "Orc" },
}
A.state.secretScore = false
A.state.winner = 1
before = #Journal(A)
A.fire("PVP_MATCH_COMPLETE", 1, 905)
advance(8)
record = Last(A)
check("the end of the match writes the scoreboard", #Journal(A) == before + 1 and record.type == "M" and record.hk == 3 and record.kb == 3
	and record.deaths == 1 and record.honor == 120 and record.live == 3 and record.winner == 1, record and record.type)
check("with the guild teammates on the board, not the enemies", #record.lines == 1 and record.lines[1].tail == "1234-00000005"
	and record.lines[1].name == "Edric Vale" and record.lines[1].kb == 4 and record.lines[1].hk == 25)
check("the match adds nothing to the chain the live kills already counted", Records.Gain(record) == 0 and Records.CheckChain(Journal(A)) == true)
LeaveBG(A)
advance(1)
check("leaving a finished match records nothing more", #Journal(A) == before + 1)

-- A match whose scoreboard never came, in another battleground: the
-- counter's delta is kept.
A.state.instanceID, A.state.instanceName = 489, "Goulet des Chanteguerres"
EnterBG(A)
A.state.lifetime = A.state.lifetime + 2
A.fire("PLAYER_PVP_KILLS_CHANGED", "player")
advance(5)
LeaveBG(A)
advance(1)
record = Last(A)
check("without a scoreboard, leaving keeps the counter's delta", record.type == "M" and record.hk == 2 and record.live == 2 and #record.lines == 0
	and A.counter("detect.bgMatchFallback") == 1, record and record.type)
check("the chain still holds", Records.CheckChain(Journal(A)) == true)
A.state.instanceID, A.state.instanceName = nil, nil

-- A battleground that gave nothing records nothing.
before = #Journal(A)
EnterBG(A)
LeaveBG(A)
advance(1)
check("a battleground without HKs records nothing", #Journal(A) == before)

--------------------------------------------------------------------------------
section("Reload, crash, counter jumps")
--------------------------------------------------------------------------------

-- A /reload right after an HK: the match is done at the next login, with no
-- victim since the events around it are gone.
A.fire("UNIT_DIED", HORDE[1].guid)
GainHK(A)
A.logout()
check("the unmatched HK is saved as pending", #A.saved.pending == 1)
A.login()
advance(10)
check("it becomes a kill without a victim at login", Last(A).type == "K" and Last(A).how == "unk" and #A.db().pending == 0
	and A.counter("detect.pendingAtLogin") == 1)

-- A crash loses the session: the counter moved while nothing was saved.
local headBefore = A.db().authors[Guid(1)].head
GainHK(A, 2)
advance(5)
check("two kills were recorded before the crash", A.db().authors[Guid(1)].head == headBefore + 2)
A.crash()
A.login()
advance(5)
check("the jump is deferred while the guild may hold the lost records", A.ns.Records.Holding() == true and Last(A).type ~= "X")
-- Nobody else is online: the recovery times out.
advance(130)
check("the next login starts from the last save", A.db().authors[Guid(1)].head == headBefore + 1, A.db().authors[Guid(1)].head)
record = Last(A)
check("the lost HKs are kept as a counter record", record.type == "X" and record.toHK - record.fromHK == 2 and record.bucket == "u"
	and A.counter("detect.jump") == 1, record and record.type)
check("the HK left pending by the last session was settled before the jump", Journal(A)[#Journal(A) - 1].how == "unk")
check("the chain still holds after the jump", Records.CheckChain(Journal(A)) == true)

-- HKs earned in a dungeon are counted without a place.
A.state.bucket = "instance"
GainHK(A)
advance(5)
check("an HK outside world and battleground is a counter record", Last(A).type == "X" and Last(A).bucket == "u")
A.state.bucket = "world"

--------------------------------------------------------------------------------
section("Sync: hellos, live records, catch-up by whisper")
--------------------------------------------------------------------------------

local network = Mock.network

local function RefreshRosters()
	advance(11)
	for _, client in ipairs(Mock.clients) do
		if client.online then client.fire("GUILD_ROSTER_UPDATE") end
	end
end

local function SentSince(mark, channel, kind)
	local n = 0
	for index = mark + 1, #network.sent do
		local sent = network.sent[index]
		if sent.channel == channel and sent.text:sub(1, 1) == kind then n = n + 1 end
	end
	return n
end

local function Held(client, author)
	local entry = client.db().authors[author.guid]
	return entry and entry.head or 0, entry and entry.count or 0
end

local Atail = A.ns.Identity.me.tail
local aHead = A.db().authors[A.guid].head
check("A has a journal to share", aHead >= 10, aHead)

local mark = #network.sent
B.login()
C.login()
advance(70)
check("hellos go out on GUILD within a minute of login", SentSince(mark, "GUILD", "H") >= 2)
check("B and C know each other", B.ns.Sync.State().peers["corwin ashdown"] ~= nil and C.ns.Sync.State().peers["brenna ironvale"] ~= nil)
check("A, logged in long before, does not hello again", A.counter("sync.hello.login") == A.counter("sync.helloReceived") - A.counter("sync.helloReceived") + A.counter("sync.hello.login"))
advance(200)
local bHead, bCount = Held(B, A)
check("B caught up with A's whole journal", bHead == aHead and bCount == aHead, bHead .. "/" .. bCount)
local cHead = Held(C, A)
check("so did C", cHead == aHead, cHead)
check("pages travelled by whisper, not on the guild channel", SentSince(mark, "WHISPER", "B") > 0 and SentSince(mark, "GUILD", "B") == 0)
check("the copies are the same text", B.db().authors[A.guid].log[3] == A.db().authors[A.guid].log[3])
check("A's profile reached B from A itself", B.db().authors[A.guid].profile and B.db().authors[A.guid].profile.name == "Aldric Stormhand"
	and B.db().authors[A.guid].profileVerified == true)
check("B's copy of A is confirmed up to A's head", B.db().authors[A.guid].confirmedHead == aHead)

-- A live kill reaches everyone within seconds.
mark = #network.sent
A.fire("PARTY_KILL", A.guid, HORDE[1].guid)
A.fire("UNIT_DIED", HORDE[1].guid)
GainHK(A)
advance(8)
check("a live record goes out once on GUILD", SentSince(mark, "GUILD", "R") == 1)
check("and reaches B and C with the same text", B.db().authors[A.guid].log[aHead + 1] == A.db().authors[A.guid].log[aHead + 1]
	and C.db().authors[A.guid].log[aHead + 1] ~= nil)
check("B counts it as confirmed", B.db().authors[A.guid].confirmedHead == aHead + 1 and B.counter("sync.recordReceived") >= 1)
aHead = aHead + 1

-- A record claiming A's journal from someone else is refused.
B.ns.Sync.SendRaw(("R^%s^%d^K1;%d;%d;w;unk;;;;;;;;;;999"):format(Atail, aHead + 1, aHead + 1, Mock.Server()), "GUILD")
advance(3)
check("a record from someone who is not the author is refused", C.counter("sync.recordNotAuthor") == 1 and Held(C, A) == aHead)

-- A hole before a live record is asked back from the author.
B.db().authors[A.guid].log[aHead] = nil
B.db().authors[A.guid].head, B.db().authors[A.guid].count = aHead - 1, aHead - 1
GainHK(A)
advance(60)
check("a gap before a live record is filled from the author", B.db().authors[A.guid].log[aHead] ~= nil and Held(B, A) == aHead + 1)
aHead = aHead + 1

-- Throttled sends are retried, and the record still arrives.
A.state.throttle = 2
GainHK(A)
advance(15)
check("throttled sends are retried", A.counter("sync.out.R.AddonMessageThrottle") >= 1 and Held(C, A) == aHead + 1)
aHead = aHead + 1

--------------------------------------------------------------------------------
section("Sync: an offline author, relays, forgeries")
--------------------------------------------------------------------------------

A.logout()
local D = NewClient({ name = "Dalia Brightwater", guid = Guid(4), class = "PRIEST", race = "NightElf", guild = "Savages", lifetime = 300, rank = 3 })
Mock.SetGuildRoster({ { guid = A.guid, rank = 0 }, { guid = B.guid, rank = 2 }, { guid = C.guid, rank = 4 }, { guid = Guid(5), rank = 3 }, { guid = D.guid, rank = 3 } })
RefreshRosters()
mark = #network.sent
D.login()
advance(400)
check("a newcomer gets an offline author's journal from a holder", Held(D, A) == aHead, Held(D, A))
check("relayed by B or C, and marked so", D.db().authors[A.guid].relayed and D.db().authors[A.guid].relayed > 0)
check("holders answered the newcomer's inventory with what they had more of", SentSince(mark, "GUILD", "A") >= 1)
do
	-- A second holder serving a page sends each of its chunks again. (Counted
	-- against two chunks a page until 1.0.10, whose checks gave A's page a
	-- third chunk.)
	local seen, again = {}, 0
	for index = mark + 1, #network.sent do
		local sent = network.sent[index]
		local tail, page, part = sent.text:match("^B%^([^%^]+)%^(%d+)%^(%d+)%^")
		if sent.channel == "WHISPER" and part and part ~= "0" then
			local key = ("%s|%s|%s|%s"):format(tostring(sent.target), tail, page, part)
			if seen[key] then again = again + 1 end
			seen[key] = true
		end
	end
	check("only one holder served each page", SentSince(mark, "WHISPER", "B") >= 1 and again == 0,
		SentSince(mark, "WHISPER", "B") .. " chunks, " .. again .. " sent again, for " .. aHead)
end
check("B's and C's own journals reached D too", Held(D, B) == Held(B, B) and Held(D, C) == Held(C, C), Held(D, B) .. "/" .. Held(B, B))

-- A forged inventory: C claims a huge head for A; nobody has those pages.
local dCount = D.counter("sync.request")
C.ns.Sync.SendRaw(("I^%s=999/999"):format(Atail), "GUILD")
advance(120)
check("a forged inventory yields no records", Held(D, A) == aHead and B.counter("sync.pageEmpty") + C.counter("sync.pageEmpty") >= 1)
check("but it did cost a request", D.counter("sync.request") > dCount)

-- A forged page: C invents two records for A that chain correctly, and
-- advertises them. They spread, until A's own hello contradicts them.
local lastA = A.ns.Records.Decode(A.saved.authors[A.guid].log[aHead])
local forged1 = A.ns.Records.Encode({ type = "K", seq = aHead + 1, t = Mock.Server(), bucket = "w", how = "unk", lifeHK = lastA.lifeHK + 1 })
local forged2 = A.ns.Records.Encode({ type = "K", seq = aHead + 2, t = Mock.Server(), bucket = "w", how = "unk", lifeHK = lastA.lifeHK + 2 })
C.ns.Records.Store(A.guid, aHead + 1, forged1, "page")
C.ns.Records.Store(A.guid, aHead + 2, forged2, "page")
C.ns.Sync.SendRaw(("A^%s=%d/%d"):format(Atail, aHead + 2, aHead + 2), "GUILD")
advance(120)
check("a well-chained forged page is accepted for now", Held(D, A) == aHead + 2)
A.login()
advance(70)
check("the author's hello purges records its counter cannot cover", Held(D, A) == aHead and D.counter("sync.purged") == 2
	and Held(B, A) == aHead, Held(D, A))

--------------------------------------------------------------------------------
section("Sync: crash recovery, lockdown, timeouts")
--------------------------------------------------------------------------------

-- A makes two kills that everyone receives, then crashes: nothing saved.
advance(60)
A.fire("UNIT_DIED", HORDE[2].guid)
GainHK(A)
advance(5)
A.fire("UNIT_DIED", HORDE[3].guid)
GainHK(A)
advance(10)
check("two kills went out before the crash", Held(B, A) == aHead + 2)
local recoveries = A.counter("sync.recoveryStart")
local crashMark = #network.sent
A.crash()
A.login()
advance(1)
check("the lost session is detected and recovery starts", A.counter("sync.recoveryStart") == recoveries + 1 and A.ns.Records.Holding() == true)
-- A kill during the recovery (before the holders could answer) waits for
-- its number; the kill becomes a record 3 s later, once matched.
A.fire("UNIT_DIED", HORDE[4].guid)
GainHK(A)
advance(3.5)
local _, heldCount = A.ns.Records.Holding()
check("a kill during the recovery waits unnumbered", heldCount == 1, heldCount)
advance(131)
check("the lost records came back from a holder", Held(A, A) == aHead + 3 and A.counter("sync.recovered") == 1, Held(A, A))
check("the holders answered on the guild channel and served by whisper", SentSince(crashMark, "GUILD", "A") >= 1
	and SentSince(crashMark, "GUILD", "B") == 0 and SentSince(crashMark, "WHISPER", "B") >= 1)
check("no counter record was written", (function()
	for _, item in ipairs(Journal(A)) do
		if item.type == "X" and item.seq > aHead then return false end
	end
	return true
end)())
check("the kill made during the recovery got the next number", Last(A).type == "K" and Last(A).seq == aHead + 3 and Last(A).vname == "Sylas Mournhollow")
check("the chain holds through the recovery", Records.CheckChain(Journal(A)) == true)
check("and B holds the same journal", Held(B, A) == aHead + 3)
aHead = aHead + 3

-- Chat lockdown: in a battleground nothing is sent, and it goes out after.
EnterBG(B)
mark = #network.sent
B.ns.Sync.SendHello("recovery")
advance(40)
check("nothing is sent during the chat lockdown", SentSince(mark, "GUILD", "H") == 0 and B.counter("sync.wait.blocked") >= 1)
LeaveBG(B)
advance(40)
check("the queue drains after the battleground", SentSince(mark, "GUILD", "H") == 1)

-- A holder that never answers times out, and the next one is tried.
local E = NewClient({ name = "Elwyn Thornfield", guid = Guid(6), class = "WARRIOR", guild = "Savages", lifetime = 40, rank = 3 })
Mock.SetGuildRoster({ { guid = A.guid, rank = 0 }, { guid = B.guid, rank = 2 }, { guid = C.guid, rank = 4 }, { guid = Guid(5), rank = 3 },
	{ guid = D.guid, rank = 3 }, { guid = E.guid, rank = 3 } })
RefreshRosters()
A.logout()
EnterBG(B)
E.login()
advance(5)
local state = E.ns.Sync.State()
state.holders[Atail] = { ["brenna ironvale"] = { head = aHead, count = aHead, at = Mock.Server() } }
E.ns.Sync.Schedule()
advance(1)
local pending = 0
for _, request in pairs(state.requests) do
	if request.holder == "Brenna Ironvale" then pending = pending + 1 end
end
check("the request went to the silent holder", pending == 1)
advance(60)
check("it timed out", E.counter("sync.requestTimeout") == 1)
state.holders[Atail]["corwin ashdown"] = { head = aHead, count = aHead, at = Mock.Server() }
E.ns.Sync.Schedule()
advance(120)
check("and the next holder served the page", Held(E, A) == aHead, Held(E, A))
LeaveBG(B)
advance(5)

-- A holder that logged off since the roster was last read: the server
-- answers the whisper that nobody by that name is playing. The line stays
-- out of the chat, the holder is dropped at once, the next one serves.
A.login()
advance(30)
local Gc = NewClient({ name = "Garrick Stoneholm", guid = Guid(17), class = "PALADIN", guild = "Savages", lifetime = 12, rank = 3 })
Mock.SetGuildRoster({ { guid = A.guid, rank = 0 }, { guid = B.guid, rank = 2 }, { guid = C.guid, rank = 4 }, { guid = Guid(5), rank = 3 },
	{ guid = D.guid, rank = 3 }, { guid = E.guid, rank = 3 }, { guid = Gc.guid, rank = 3 } })
RefreshRosters()
Gc.login()
advance(5)
check("the newcomer's roster shows the author online", Gc.ns.Identity.Member("Aldric Stormhand") ~= nil
	and Gc.ns.Identity.Member("Aldric Stormhand").online == true)
A.logout()
local gState = Gc.ns.Sync.State()
gState.holders[Atail] = { ["aldric stormhand"] = { head = aHead, count = aHead, at = Mock.Server() } }
Gc.ns.Sync.Schedule()
advance(3)
check("the whisper to the departed member got the server's answer, hidden", Gc.counter("sync.notFoundHidden") == 1, Gc.counter("sync.notFoundHidden"))
check("the chat never showed it", not Gc.sawSystem("Aucun joueur nommé"))
check("the holder was dropped at once, not at the timeout", Gc.counter("sync.holderGone") == 1 and Gc.counter("sync.requestTimeout") == 0,
	Gc.counter("sync.holderGone"))
gState.holders[Atail]["corwin ashdown"] = { head = aHead, count = aHead, at = Mock.Server() }
Gc.ns.Sync.Schedule()
advance(120)
check("and the next holder served the page", Held(Gc, A) == aHead, Held(Gc, A))
check("no further whisper went to the departed member", Gc.counter("sync.notFoundHidden") == 1)

-- The answer can follow a whisper the send call did not call a success:
-- it is still ours to hide.
Gc.state.whisperError = true
Gc.ns.Sync.Tell("Z", "probe", "Bryn Halloway", 1)
advance(3)
Gc.state.whisperError = nil
check("a whisper the send call refused still has its answer hidden", Gc.counter("sync.notFoundHidden") == 2
	and not Gc.sawSystem("Bryn Halloway"), Gc.counter("sync.notFoundHidden"))
-- A line about a name the addon never whispered is another addon's: it stays
-- in the chat, and /kbs debug notes it once, with no whisper of ours before it.
Gc.system(Mock.NOT_PLAYING:format("Edda Morrow"))
local shownTrail = Gc.ns.db.debug.notFoundShown
check("a line about a whisper of another addon stays in the chat, noted once", Gc.sawSystem("Edda Morrow")
	and Gc.counter("sync.notFoundShown") == 1 and type(shownTrail) == "table" and #shownTrail == 1
	and shownTrail[1].sinceOurs == nil, Gc.counter("sync.notFoundShown"))

-- A development build also watches the whispers of everything else leave, so
-- a line left in the chat is noted with what it answers: another addon's
-- message by its prefix, a chat whisper by the folder it came from.
do
	local function Note() return shownTrail[#shownTrail] end
	local function Lines(name)
		local n = 0
		for _, shown in ipairs(Gc.systemLines) do
			if shown == Mock.NOT_PLAYING:format(name) then n = n + 1 end
		end
		return n
	end
	local chatInfo, errors = Gc.env.C_ChatInfo, #Gc.db().errors
	check("with no whisper seen for that name, the note says so", shownTrail[1].unseen == true and shownTrail[1].by == nil
		and Gc.counter("sync.notFoundShown.unseen") == 1)

	local result = chatInfo.SendAddonMessage("Other1", "ping", "WHISPER", "Odo Farrow")
	advance(1)
	check("a watched send still answers its caller", result == 0, result)
	check("another addon's whisper to an absent player: the line stays, noted with its prefix and the delay",
		Lines("Odo Farrow") == 1 and #shownTrail == 2 and Note().by == "Other1" and type(Note().late) == "number"
		and Note().late >= 0 and Note().late <= 1 and Note().sinceOurs == nil and Note().unseen == nil
		and Gc.counter("sync.notFoundShown.by.Other1") == 1, Note().by)

	-- The whisper is remembered for that answer only: a line much later is not its.
	advance(20)
	Gc.system(Mock.NOT_PLAYING:format("Odo Farrow"))
	check("a line long after that whisper is not put on it", #shownTrail == 3 and Note().by == nil and Note().unseen == true)

	-- Only whispers are looked at, and nothing the client keeps secret.
	chatInfo.SendAddonMessage("Other1", "to the guild", "GUILD")
	chatInfo.SendAddonMessage("Other1", "hidden", SECRET, "Odo Farrow")
	advance(1)
	Gc.system(Mock.NOT_PLAYING:format("Odo Farrow"))
	check("a guild message or a secret argument is no whisper to anyone", #shownTrail == 4 and Note().unseen == true
		and #Gc.db().errors == errors, #Gc.db().errors)

	-- A chat whisper: of another addon, by the folder its call came from.
	Gc.stack = "[Interface/AddOns/KilledBySavages/Core/Sync.lua]:900: in function <Interface/AddOns/KilledBySavages/Core/Sync.lua:898>\n"
		.. "[C]: in function 'SendChatMessage'\n[Interface/AddOns/OtherAddon/Core/Contact.lua]:42: in function 'Send'"
	chatInfo.SendChatMessage("hello", "WHISPER", nil, "Pell Harrow")
	advance(1)
	check("a chat whisper of another addon is noted as chat, with the folder it came from", Lines("Pell Harrow") == 1
		and Note().by == "chat:OtherAddon" and Gc.counter("sync.notFoundShown.by.chat:OtherAddon") == 1, Note().by)
	Gc.stack = "[Interface\\AddOns\\Blizzard_ChatFrameBase\\Mainline\\ChatFrameEditBox.lua]:700: in function 'SendText'"
	chatInfo.SendChatMessage("hello", "WHISPER", nil, "Pell Harrow")
	advance(1)
	check("one the player typed, by the game's own folder", Note().by == "chat:Blizzard_ChatFrameBase", Note().by)
	Gc.stack = nil
	chatInfo.SendChatMessage("hello", "WHISPER", nil, "Pell Harrow")
	chatInfo.SendChatMessage("hello", "SAY")
	advance(1)
	check("and with no stack to read, as chat alone", Note().by == "chat" and #Gc.db().errors == errors, Note().by)
	check("the folder is the first that is not ours, on either slash", Gc.ns.Sync.FolderOf(nil) == nil
		and Gc.ns.Sync.FolderOf("[Interface/AddOns/KilledBySavages/Core/Sync.lua]:1: in function 'x'") == nil
		and Gc.ns.Sync.FolderOf("[Interface\\AddOns\\Other-Addon_2\\a.lua]:1:") == "Other-Addon_2")

	-- /kbs debug says it: the sends watched, and each line with its source.
	local said = #Gc.chat
	Gc.slash("debug")
	local witnessLine, sourceLine = false, false
	for index = said + 1, #Gc.chat do
		local line = Gc.chat[index]
		if line:find("whisper witness SendAddonMessage, SendChatMessage", 1, true) then witnessLine = true end
		if line:find("s after a whisper by Other1", 1, true) then sourceLine = true end
	end
	check("/kbs debug lists the sends watched and what each line left in the chat answered", witnessLine and sourceLine)

	-- A release leaves the send functions alone: its note has no source.
	local R = NewClient({ name = "Rell Vantage", guid = Guid(18), class = "MAGE", lifetime = 0 })
	R.version = "0.1.0"
	R.login()
	advance(5)
	R.env.C_ChatInfo.SendAddonMessage("Other1", "ping", "WHISPER", "Odo Farrow")
	advance(1)
	local trail = R.ns.db.debug.notFoundShown
	check("a release build watches nothing: the line is noted, without a source", R.sawSystem("Odo Farrow")
		and type(trail) == "table" and #trail == 1 and trail[1].by == nil and trail[1].unseen == nil
		and R.counter("sync.notFoundShown.unseen") == 0 and R.counter("sync.notFoundShown.by.Other1") == 0)
	R.logout()
end

--------------------------------------------------------------------------------
section("Stats: characters, players, guild, hunting board, feed")
--------------------------------------------------------------------------------

A.login()
advance(70)
local Stats = A.ns.Stats

-- What a journal should add up to, computed here with the plain rules.
local function Expected(client, bucket)
	local sum = { kills = 0, kb = 0, deaths = 0 }
	local lifeKs, counters = {}, {}
	for _, r in ipairs(Journal(client)) do
		local wanted = bucket == "all" or r.bucket == bucket
		if r.type == "K" then
			lifeKs[#lifeKs + 1] = r.lifeHK
			-- Battleground kills are counted from the match's scoreboard.
			if wanted and r.bucket ~= "b" then
				sum.kills = sum.kills + 1
				if r.how == "kb" or r.how == "pet" then sum.kb = sum.kb + 1 end
			end
		elseif r.type == "D" and wanted and r.bucket ~= "b" then
			sum.deaths = sum.deaths + 1
		elseif r.type == "M" and wanted then
			sum.kills, sum.kb, sum.deaths = sum.kills + r.hk, sum.kb + r.kb, sum.deaths + r.deaths
		elseif r.type == "X" and wanted then
			counters[#counters + 1] = r
		end
	end
	for _, x in ipairs(counters) do
		local inside = 0
		for _, lifeHK in ipairs(lifeKs) do
			if lifeHK > x.fromHK and lifeHK <= x.toHK then inside = inside + 1 end
		end
		sum.kills = sum.kills + math.max(0, (x.toHK - x.fromHK) - inside)
	end
	return sum
end

local all = Stats.Character(A.guid, "all", "all")
local want = Expected(A, "all")
check("a character's totals match its journal", all.kills == want.kills and all.kb == want.kb and all.deaths == want.deaths,
	("%d/%d/%d vs %d/%d/%d"):format(all.kills, all.kb, all.deaths, want.kills, want.kb, want.deaths))
check("assists are the kills that were not killing blows", all.assists == all.kills - all.kb and all.assists > 0)
check("the K/D divides kills by deaths", math.abs(all.kd - all.kills / all.deaths) < 0.001)
local world, bg = Stats.Character(A.guid, "all", "w"), Stats.Character(A.guid, "all", "b")
check("the battleground bucket holds the matches' numbers", bg.kills == Expected(A, "b").kills and bg.kills == 5 and bg.kb == 3 and bg.deaths == 1, bg.kills)
check("counter records count in the total only", world.kills + bg.kills < all.kills and world.kills == Expected(A, "w").kills)
check("a guildmate without the addon is credited from the scoreboard", Stats.Character(Guid(5), "all", "b").kills == 25
	and Stats.Character(Guid(5), "all", "b").kb == 4)
local credited = false
for _, row in ipairs(Stats.Characters("all", "b")) do
	if row.guid == Guid(5) and row.name == "Edric Vale" and row.kills == 25 then credited = true end
end
check("and ranked with the others in the battleground view", credited)
-- The first board holds 7 killing blows of ours, but Edric took part in 25
-- deaths; the second battleground had 2 HKs and no blow.
check("battleground enemy deaths are the most honorable kills of one member on the board", Stats.Guild("all", "b").distinct == 27, Stats.Guild("all", "b").distinct)
check("live battleground kills never count as enemy deaths of their own", Stats.Guild("all", "all").distinct == Stats.Guild("all", "w").distinct + 27,
	Stats.Guild("all", "all").distinct .. "/" .. Stats.Guild("all", "w").distinct)
check("everything happened this week", Stats.Character(A.guid, "week", "all").kills == all.kills and Stats.Character(A.guid, "last", "all").kills == 0)
check("the week anchor came from the client", A.db().weekAnchor == Mock.Server() + 30 * 3600 or math.abs(A.db().weekAnchor - (Mock.Server() + 30 * 3600)) < 200)

local players = Stats.Players("all", "all")
check("players are ranked, A first", players[1] and players[1].name == "Aldric Stormhand" and players[1].me == true and players[1].rank == 1,
	players[1] and players[1].name)
check("a player's numbers are its characters' numbers", players[1].kills == all.kills and #players[1].characters == 1)
check("members without kills or deaths this period stay out of the ranking", #players == 2, #players)
A.ns.Identity.SetAlias("  Aldric^the;Bold  ")
advance(10)
check("an alias is cleaned and shown as the player's name", Stats.Players("all", "all")[1].name == "Aldric the Bold")
check("the new profile reached the others", B.db().authors[A.guid].profile.alias == "Aldric the Bold")

-- B kills the same enemy A assists on: two kills for the members, one
-- enemy death for the guild.
local guildBefore = Stats.Guild("all", "all")
B.fire("PARTY_KILL", B.guid, HORDE[5].guid)
B.fire("UNIT_DIED", HORDE[5].guid)
A.fire("UNIT_DIED", HORDE[5].guid)
GainHK(B)
advance(1)
GainHK(A)
advance(10)
local guildAfter = Stats.Guild("all", "all")
check("the guild total counts both members' kills", guildAfter.kills == guildBefore.kills + 2, guildAfter.kills - guildBefore.kills)
check("but the enemy died once", guildAfter.distinct == guildBefore.distinct + 1, guildAfter.distinct - guildBefore.distinct)
check("the guild total includes every journal held", guildAfter.authors >= 3, guildAfter.authors)
check("B's live kill is in A's view of B", Stats.Character(B.guid, "all", "all").kills == 1)

-- A character that leaves the guild drops out of the rankings, not of the total.
Mock.SetGuildRoster({ { guid = A.guid, rank = 0 }, { guid = C.guid, rank = 4 }, { guid = Guid(5), rank = 3 }, { guid = D.guid, rank = 3 }, { guid = E.guid, rank = 3 } })
RefreshRosters()
local found = false
for _, row in ipairs(Stats.Characters("all", "all")) do
	if row.guid == B.guid then found = true end
end
check("a departed character is out of the rankings", not found)
check("its kills stay in the guild total", Stats.Guild("all", "all").kills == guildAfter.kills)

local victims = Stats.Victims("all", "all", nil, 5)
check("the hunting board names the most killed enemy", victims[1] and victims[1].name == "Sylas Mournhollow" and victims[1].count >= 2, victims[1] and victims[1].name)
check("with how many members killed it", victims[1].byCount >= 1 and victims[1].class == "MAGE")
local mine = Stats.Victims("all", "all", { guid = A.guid })
check("a character's own board is a subset", #mine <= #Stats.Victims("all", "all"))
-- Gruk killed Aldric twice in the deaths section, then twice more around
-- the doubled PLAYER_DEAD.
local killers = Stats.Killers("all", "all", nil, 5)
check("our killers are listed from the deaths, battlegrounds included", #killers == 5 and killers[1].count == 4
	and killers[1].name == "Gruk Bonecrusher", #killers .. "/" .. tostring(killers[1] and killers[1].count))
local feed = Stats.Feed(10, "all")
check("the feed is newest first with the author's name", feed[1] and feed[1].t >= feed[2].t and feed[1].info and feed[1].info.name ~= nil)
local milestone = Stats.Milestone()
check("the next milestone is the first one not reached", milestone.next == 100 and milestone.previous == 0 and milestone.progress == milestone.distinct / 100)

-- B saw the same battleground as A: its record credits Edric once more,
-- which counts once; B's own row counts for B.
local matchTime
for _, r in ipairs(Journal(A)) do
	if r.type == "M" and #r.lines == 1 then matchTime = r.t end
end
Mock.SetGuildRoster({ { guid = A.guid, rank = 0 }, { guid = B.guid, rank = 2 }, { guid = C.guid, rank = 4 }, { guid = Guid(5), rank = 3 },
	{ guid = D.guid, rank = 3 }, { guid = E.guid, rank = 3 } })
RefreshRosters()
B.state.lifetime = B.state.lifetime + 5
B.ns.Records.AppendOwn({ type = "M", t = matchTime, instanceID = 30, hk = 5, kb = 1, deaths = 2, honor = 90,
	lifeHK = B.state.lifetime, live = 0,
	lines = { { tail = "1234-00000005", name = "Edric Vale", kb = 4, hk = 25, deaths = 1, honor = 300 } } })
advance(8)
check("a second member's record of the same match counts the teammate once", Stats.Character(Guid(5), "all", "b").kills == 25
	and Stats.Character(B.guid, "all", "b").kills == 5 and Stats.Character(B.guid, "all", "b").kb == 1,
	Stats.Character(Guid(5), "all", "b").kills .. "/" .. Stats.Character(B.guid, "all", "b").kills)
check("the guild's battleground deaths count once per match too", Stats.Guild("all", "b").distinct == 27, Stats.Guild("all", "b").distinct)

--------------------------------------------------------------------------------
section("Compaction: old pages packed, still served and counted")
--------------------------------------------------------------------------------

local synthGuid, synthTail = "Player-1234-00000AAA", "1234-00000AAA"
local old = Mock.Server() - 3 * 7 * 24 * 3600
for seq = 1, 450 do
	local line = A.ns.Records.Encode({ type = "K", seq = seq, t = old + seq, bucket = "w", how = "unk", lifeHK = 1000 + seq,
		guild = "Savages" })
	A.ns.Records.Store(synthGuid, seq, line, "page")
end
Stats.Invalidate()
local sizeBefore = #Serialize(A.db())
local countBefore = Stats.Character(synthGuid, "all", "all").kills
check("a 450-record journal counts 450 kills", countBefore == 450, countBefore)
local packed = A.ns.Records.Compact(Mock.Server() - 7 * 24 * 3600)
Stats.Invalidate()
local synth = A.db().authors[synthGuid]
check("two full old pages were packed, the partial one kept", packed == 2 and synth.pages[1] and synth.pages[2] and not synth.pages[3]
	and synth.log[401] ~= nil and synth.log[400] == nil)
check("the saved data shrank", #Serialize(A.db()) < sizeBefore - 10000, sizeBefore - #Serialize(A.db()))
check("a packed record still reads", A.ns.Records.Get(synthGuid, 150) and A.ns.Records.Get(synthGuid, 150).lifeHK == 1150)
check("and still counts", Stats.Character(synthGuid, "all", "all").kills == 450)
check("a store into a packed page is refused", select(2, A.ns.Records.Store(synthGuid, 10, "K1;10;1;w;unk;;;;;;;;;;1", "page")) == "packed")
check("recent pages are never packed", A.db().authors[A.guid].pages == nil or next(A.db().authors[A.guid].pages) == nil)

-- A packed page is served to a member who asks for it.
local eState = E.ns.Sync.State()
eState.holders[synthTail] = { ["aldric stormhand"] = { head = 450, count = 450, at = Mock.Server() } }
E.ns.Sync.Schedule()
advance(200)
check("packed pages are served and stored elsewhere", (E.db().authors[synthGuid] and E.db().authors[synthGuid].count or 0) == 450,
	E.db().authors[synthGuid] and E.db().authors[synthGuid].count)
check("the copy reads the same", E.ns.Records.Get(synthGuid, 150) and E.ns.Records.Get(synthGuid, 150).lifeHK == 1150)

--------------------------------------------------------------------------------
section("Import from the probe")
--------------------------------------------------------------------------------

-- A member who ran the probe before installing the addon: its file holds
-- another character's evening too, and must be read by session.
local F = NewClient({ name = "Fenwick Oakhollow", guid = Guid(7), class = "WARRIOR", guild = "Savages", lifetime = 42, rank = 3 })
local G = NewClient({ name = "Gaelan Rook", guid = Guid(8), class = "ROGUE", guild = "Savages", lifetime = 10, rank = 3 })
local H = NewClient({ name = "Hollis Marrow", guid = Guid(9), class = "MAGE", guild = "Savages", lifetime = 35, rank = 3 })
local I = NewClient({ name = "Isolde Thorne", guid = Guid(10), class = "HUNTER", guild = "Savages", lifetime = 26, rank = 3 })
Mock.SetGuildRoster({ { guid = A.guid, rank = 0 }, { guid = B.guid, rank = 2 }, { guid = C.guid, rank = 4 }, { guid = Guid(5), rank = 3 },
	{ guid = D.guid, rank = 3 }, { guid = E.guid, rank = 3 }, { guid = F.guid, rank = 3 }, { guid = G.guid, rank = 3 }, { guid = H.guid, rank = 3 },
	{ guid = I.guid, rank = 3 } })
RefreshRosters()

local T = Mock.Server() - 3600
local function Pos(x, y) return { mapID = 1424, mapName = "Contreforts de Hautebrande", status = "ok", x = x, y = y } end
local function Facts(h, level)
	return { kind = "Player", guid = h.guid, name = h.name, class = h.class, race = h.race, factionGuess = "Horde", faction = "Horde", level = level, realm = "" }
end
local function Hk(at, t, reason, bucket, lifetime, delta, matched, extra)
	local entry = { at = at, t = t, reason = reason, bucket = bucket, lifetime = { lifetime, 0, n = 2 }, session = { 0, 0, n = 2 }, secret = false }
	if delta then entry.lifetimeDelta = delta end
	if matched then entry.match = matched end
	for key, value in pairs(extra or {}) do entry[key] = value end
	return entry
end
local OTHER, MINE = "Someone Else-" .. Mock.REALM, "Fenwick Oakhollow-" .. Mock.REALM
local probe = {
	schema = 1,
	me = { guid = F.guid, key = MINE, name = "Fenwick Oakhollow" },
	guild = { name = "Savages", members = 9 },
	sessions = {
		{ at = T - 7200, key = OTHER, version = "0.1.2" },
		{ at = T, key = MINE, version = "0.1.3" },
		{ at = T + 1000, key = MINE, version = "0.1.3" },
	},
	log = {
		hk = {
			-- the other character's evening
			Hk(T - 7100, 100, "login", "world", 5),
			Hk(T - 7000, 200, "PLAYER_PVP_KILLS_CHANGED", "world", 6, 1, "kb:me", { pos = Pos(0.1, 0.1) }),
			-- Fenwick, first session
			Hk(T + 1, 1000, "login", "world", 30),
			Hk(T + 100, 1100, "PLAYER_PVP_KILLS_CHANGED", "world", 31, 1, "kb:me", { pos = Pos(0.31, 0.42), zone = "Contreforts de Hautebrande", subzone = "Moulin-de-Tarren" }),
			Hk(T + 100, 1100.05, "PLAYER_PVP_KILLS_CHANGED", "world", 31, 0),
			Hk(T + 200, 1200, "PLAYER_PVP_KILLS_CHANGED", "world", 32, 1, "assist:named", { pos = Pos(0.33, 0.44) }),
			Hk(T + 300, 1300, "PLAYER_PVP_KILLS_CHANGED", "world", 34, 2, "kb:party assist:unseen", { pos = Pos(0.35, 0.46) }),
			-- second session: one HK came in between, unseen
			Hk(T + 1000, 2000, "login", "world", 35),
			Hk(T + 1100, 2100, "enter-bg", "bg", 35, 0),
			Hk(T + 1200, 2200, "PLAYER_PVP_KILLS_CHANGED", "bg", 36, 1, "kb:secret", { zone = "Vallée d'Alterac", subzone = "Pic de Dun Baldar" }),
			Hk(T + 1300, 2300, "PLAYER_PVP_KILLS_CHANGED", "bg", 37, 1, "assist:unseen", { zone = "Vallée d'Alterac", subzone = "" }),
			Hk(T + 1400, 2400, "PLAYER_PVP_KILLS_CHANGED", "bg", 38, 1, "assist:unseen", { zone = "Vallée d'Alterac", subzone = "Cimetière des Stormpike" }),
			Hk(T + 1600, 2600, "match-complete", "bg", 38, 0),
			-- a second battleground, left before the end: no scoreboard
			Hk(T + 2000, 3000, "enter-bg", "bg", 38, 0),
			Hk(T + 2100, 3100, "PLAYER_PVP_KILLS_CHANGED", "bg", 39, 1, "assist:unseen", { zone = "Goulet des Chanteguerres", subzone = "Fort" }),
			Hk(T + 2200, 3200, "PLAYER_PVP_KILLS_CHANGED", "bg", 40, 1, "kb:secret", { zone = "Goulet des Chanteguerres", subzone = "Fort" }),
			Hk(T + 2300, 3300, "left-bg", "world", 40, 0),
		},
		kills = {
			{ at = T - 7000, t = 200, bucket = "world", role = "me", targetKind = "Player", hkMatched = true, hk = "hk", target = Facts(HORDE[5], 30), pos = Pos(0.1, 0.1) },
			-- a teammate's blow that gave Fenwick no HK: not his kill
			{ at = T + 50, t = 1050, bucket = "world", role = "party", targetKind = "Player", hk = "nohk", target = Facts(HORDE[6], 28), pos = Pos(0.30, 0.41) },
			{ at = T + 100, t = 1100, bucket = "world", role = "me", targetKind = "Player", hkMatched = true, hk = "hk", target = Facts(HORDE[1], 27), pos = Pos(0.31, 0.42) },
			{ at = T + 300, t = 1300, bucket = "world", role = "party", targetKind = "Player", hkMatched = true, hk = "hk", target = Facts(HORDE[3], 25), pos = Pos(0.35, 0.46) },
			{ at = T + 1200, t = 2200, bucket = "bg", role = "secret", targetKind = "secret", attackerSecret = true, targetSecret = true },
		},
		assists = {
			{ at = T + 200, t = 1200, bucket = "world", how = "named", victim = Facts(HORDE[2], 26), gap = 0.8, pos = Pos(0.33, 0.44) },
			{ at = T + 300, t = 1300, bucket = "world", how = "unseen", pos = Pos(0.35, 0.46) },
			{ at = T + 1300, t = 2300, bucket = "bg", how = "unseen" },
			{ at = T + 1400, t = 2400, bucket = "bg", how = "unseen" },
			{ at = T + 2100, t = 3100, bucket = "bg", how = "unseen" },
		},
		deaths = {
			-- by a creature: not a PvP death
			{ at = T + 150, t = 1150, bucket = "world", recapStatus = "ok", killer = { kind = "Creature" }, killerIsPlayer = false, pos = Pos(0.32, 0.43),
				recap = { { sourceName = "Loup des collines", sourceGUID = "Creature-0-1-2-3-4-5", sourceFlags = 0xa48, spellName = "Morsure" } } },
			{ at = T + 250, t = 1250, bucket = "world", recapStatus = "ok", killer = Facts(HORDE[4], 29), killerIsPlayer = true, pos = Pos(0.34, 0.45),
				recap = { { sourceName = HORDE[4].name, sourceGUID = HORDE[4].guid, sourceFlags = 0x548, spellName = "Boule de feu" } } },
			{ at = T + 350, t = 1350, bucket = "world", recapStatus = "ok", killer = { kind = "Pet" }, killerIsPlayer = false, pos = Pos(0.36, 0.47),
				recap = { { sourceName = "Crocs", sourceGUID = "Pet-0-1234-1-0000CCC3", sourceFlags = 0x1148, spellName = "Griffure" } } },
			{ at = T + 1350, t = 2350, bucket = "bg", recapStatus = "ok", killer = Facts(HORDE[6]), killerIsPlayer = true, pos = { mapID = 1459, status = "secret" },
				context = { bucket = "bg", instanceID = 30, subzone = "Pic de Dun Baldar" },
				recap = { { sourceName = HORDE[6].name, sourceGUID = HORDE[6].guid, sourceFlags = 0x548, spellName = "Tir des arcanes" } } },
			-- with no readable recap: dropped
			{ at = T + 1450, t = 2450, bucket = "bg", recapStatus = "secret", context = { bucket = "bg" } },
		},
		matches = {
			{ how = "active", startedAt = T + 1100, context = { bucket = "bg", instanceID = 30, instanceName = "Vallée d'Alterac" }, during = {} },
			{ how = "complete", startedAt = T + 1600, completeAt = T + 1600, duration = 480, winner = 1, battlefieldWinner = 1, inactiveAt = T + 1620,
				atEnd = { bucket = "bg", instanceID = 30, instanceName = "Vallée d'Alterac", subzone = "Pic de Dun Baldar" },
				mine = { honorableKills = 3, killingBlows = 1, deaths = 1, honorGained = 50, damageDone = 1000, healingDone = 0, name = "Fenwick Oakhollow", guid = F.guid },
				final = { at = T + 1600, count = 4, readable = 4, secret = 0, rows = {
					{ name = "Fenwick Oakhollow", guid = F.guid, kb = 1, hk = 3, deaths = 1, honor = 50, faction = 1, class = "WARRIOR", race = "Humain", me = true, guildmate = true },
					{ name = "Edric Vale", guid = Guid(5), kb = 2, hk = 10, deaths = 0, honor = 90, faction = 1, class = "PALADIN", race = "Humain", guildmate = true },
					{ name = "Random Ally", guid = Guid(900), kb = 4, hk = 12, deaths = 2, honor = 80, faction = 1, class = "MAGE", race = "Gnome" },
					{ name = HORDE[1].name, guid = HORDE[1].guid, kb = 5, hk = 9, deaths = 3, honor = 70, faction = 0, class = "WARRIOR", race = "Orc" },
				} },
				immediate = { count = 4, readable = 0, secret = 4, rows = {} },
			},
			{ how = "active", startedAt = T + 2000, context = { bucket = "bg", instanceID = 489, instanceName = "Goulet des Chanteguerres" }, during = {} },
		},
	},
}

F.probe = probe
mark = #network.sent
F.login()
advance(5)
local fStatus = F.ns.Sync.Status()
check("a newcomer is told the sync is coming", fStatus.phase == "waiting" and fStatus.helloIn > 2 and fStatus.helloIn <= 15
	and F.ns.UI.SyncText(fStatus):find("dans %d+ s") ~= nil, fStatus.phase)
local imported = Journal(F)
local fChar = F.db().characters[F.guid]
check("the probe's records of this character came in at login", #imported == 16 and F.said("repris de la sonde"), #imported)
check("the baseline is the count the probe first knew, the lifetime count the server's", fChar.baselineHK == 30 and fChar.lifeHK == 42)
check("the chain holds from the first record to the counter", F.ns.Records.CheckChain(Journal(F)) == true and Last(F).type == "X" and Last(F).toHK == 42)
check("the other character's kill stayed out", (function()
	for _, r in ipairs(imported) do
		if r.vtail == F.ns.Util.Tail(HORDE[5].guid) then return false end
	end
	return true
end)())
check("a killing blow keeps its victim and place", imported[1].type == "K" and imported[1].how == "kb" and imported[1].vname == HORDE[1].name
	and imported[1].vclass == HORDE[1].class and imported[1].vlevel == 27 and imported[1].mapID == 1424 and imported[1].x == 0.31 and imported[1].lifeHK == 31,
	imported[1].how)
check("an assist named by the enemy's death keeps it", imported[2].how == "ast" and imported[2].vname == HORDE[2].name and imported[2].lifeHK == 32)
check("a death keeps its killer and spell", imported[3].type == "D" and imported[3].kkind == "p" and imported[3].kname == HORDE[4].name
	and imported[3].spell == "Boule de feu" and imported[3].lifeHK == 32)
check("a teammate's blow is a group kill, the unseen HK a kill with no victim", imported[4].how == "grp" and imported[4].vname == HORDE[3].name
	and imported[5].how == "unk" and imported[5].vtail == nil and imported[5].lifeHK == 34)
check("a death to a pet keeps the pet's name", imported[6].type == "D" and imported[6].kkind == "e" and imported[6].kname == "Crocs")
check("HKs between two sessions are a counter record", imported[7].type == "X" and imported[7].fromHK == 34 and imported[7].toHK == 35)
check("battleground HKs are kills placed by subzone", imported[8].how == "bg" and imported[8].sub == "Pic de Dun Baldar" and imported[9].sub == nil
	and imported[11].sub == "Cimetière des Stormpike" and imported[11].lifeHK == 38)
check("a death in a battleground keeps its subzone", imported[10].type == "D" and imported[10].bucket == "b" and imported[10].kname == HORDE[6].name
	and imported[10].sub == "Pic de Dun Baldar" and imported[10].mapID == nil)
local fMatch = imported[12]
check("the final scoreboard is a match record with the guild teammate's line", fMatch.type == "M" and fMatch.hk == 3 and fMatch.kb == 1 and fMatch.deaths == 1
	and fMatch.honor == 50 and fMatch.damage == 1000 and fMatch.live == 3 and fMatch.lifeHK == 38 and fMatch.instanceID == 30 and fMatch.duration == 480
	and #fMatch.lines == 1 and fMatch.lines[1].name == "Edric Vale" and fMatch.lines[1].kb == 2 and fMatch.lines[1].hk == 10, #fMatch.lines)
check("a battleground left before the end is a match from the counter", imported[15].type == "M" and imported[15].hk == 2 and imported[15].kb == 0
	and imported[15].live == 2 and imported[15].instanceID == 489 and imported[15].lifeHK == 40)
local fStats = F.ns.Stats.Character(F.guid, "all", "all")
local fWanted = Expected(F, "all")
check("the stats add the imported records up", fStats.kills == 12 and fStats.kb == 2 and fStats.deaths == 3
	and fStats.kills == fWanted.kills and fStats.kb == fWanted.kb and fStats.deaths == fWanted.deaths, fStats.kills)
check("they fall in this week", F.ns.Stats.Character(F.guid, "week", "all").kills == 12)
check("imported records are not broadcast one by one", SentSince(mark, "GUILD", "R") == 0, SentSince(mark, "GUILD", "R"))
advance(70)
check("the hello after the import announces the head", SentSince(mark, "GUILD", "H") >= 1 and network.sent[#network.sent] ~= nil)
advance(120)
check("a member takes the imported journal by whisper", Held(A, F) == 16, Held(A, F))
-- The newcomer's inventory lists only its own journal: the others answer
-- with what it lacks, so it does not stay alone on its board.
check("and the newcomer takes the journals the others hold", Held(F, A) == Held(A, A) and Held(A, A) > 0 and Held(F, B) == Held(B, B),
	("A %d/%d B %d/%d, requests %d, timeouts %d, busy answers %d"):format(Held(F, A), Held(A, A), Held(F, B), Held(B, B),
		F.counter("sync.request"), F.counter("sync.requestTimeout"), F.counter("sync.pageBusy")))
-- It asks a holder for one page at a time, so a holder only answers that
-- it is busy when other members ask it too: that answer has a check of its
-- own, with the sync fixes of 1.0.3 at the end of this file.
check("none of its requests is left to time out", F.counter("sync.requestTimeout") == 0, F.counter("sync.requestTimeout"))
fStatus = F.ns.Sync.Status()
check("then that it is up to date, the first journals announced once in chat", fStatus.phase == "idle" and fStatus.held >= 2 and fStatus.pagesIn >= 2
	and F.said("Premiers journaux de guilde") and F.ns.UI.SyncText(fStatus):find("À jour") ~= nil, fStatus.phase .. "/" .. fStatus.held)
F.logout()
F.login()
advance(5)
check("a second login imports nothing twice", #Journal(F) == 16 and F.counter("import.records") == 16, F.counter("import.records"))
F.slash("import")
check("/kbs import says it is done", F.said("Déjà repris"))

-- The probe's file holds nothing of this character: nothing comes in.
G.probe = { schema = 1, me = { guid = Guid(99) }, sessions = { { at = T, key = OTHER, version = "0.1.3" } }, log = probe.log }
G.login()
advance(5)
check("another character's evening is not imported", #Journal(G) == 0 and G.db().characters[G.guid].imported == nil)
G.slash("import")
check("/kbs import says why", G.said("rien pour ce personnage") and G.counter("import.noData") == 1)

-- The probe's count runs past this character's counter: refused whole.
local wrong = Mock.Roundtrip(probe)
wrong.me.guid = H.guid
for _, session in ipairs(wrong.sessions) do
	if session.key == MINE then session.key = "Hollis Marrow-" .. Mock.REALM end
end
H.probe = wrong
H.login()
advance(5)
check("data past the counter is refused, nothing written", #Journal(H) == 0 and H.counter("import.mismatch") == 1
	and H.db().characters[H.guid].baselineHK == 35)
H.slash("import")
check("/kbs import says the counts do not fit", H.said("ne colle pas"))

-- A journal with records and a probe file of someone else: nothing to take.
A.probe = probe
A.logout()
A.login()
advance(5)
local aHeadBefore = Held(A, A)
A.slash("import")
check("a journal that already has records takes nothing from another character's probe", Held(A, A) == aHeadBefore
	and A.said("rien pour ce personnage") and A.db().characters[A.guid].imported == nil)
A.probe = nil

-- A member whose probe folder was gone when the addon first ran: its
-- journal has records by the time the probe's file is read again. What the
-- probe kept from before the addon's first count comes in as backfill,
-- appended after the head, outside the chain.
local J = NewClient({ name = "Jorund Blackbriar", guid = Guid(11), class = "PALADIN", guild = "Savages", lifetime = 40, rank = 3 })
local K = NewClient({ name = "Kestrel Vane", guid = Guid(12), class = "MAGE", guild = "Savages", lifetime = 35, rank = 3 })
Mock.SetGuildRoster({ { guid = A.guid, rank = 0 }, { guid = B.guid, rank = 2 }, { guid = C.guid, rank = 4 }, { guid = Guid(5), rank = 3 },
	{ guid = D.guid, rank = 3 }, { guid = E.guid, rank = 3 }, { guid = F.guid, rank = 3 }, { guid = G.guid, rank = 3 }, { guid = H.guid, rank = 3 },
	{ guid = I.guid, rank = 3 }, { guid = J.guid, rank = 3 }, { guid = K.guid, rank = 3 } })
RefreshRosters()
advance(1800)
J.login()
advance(20)
J.state.target = HORDE[2].guid
J.fire("PARTY_KILL", J.guid, HORDE[2].guid)
J.fire("UNIT_DIED", HORDE[2].guid)
GainHK(J)
advance(5)
check("the addon started on this character from the server's count", #Journal(J) == 1 and J.db().characters[J.guid].baselineHK == 40
	and Last(J).lifeHK == 41, #Journal(J))
J.logout()
local function ProbeOf(client, key)
	local copy = Mock.Roundtrip(probe)
	copy.me.guid = client.guid
	for _, session in ipairs(copy.sessions) do
		if session.key == MINE then session.key = key end
	end
	return copy
end
J.probe = ProbeOf(J, "Jorund Blackbriar-" .. Mock.REALM)
mark = #network.sent
J.login()
advance(5)
local jRecords = Journal(J)
check("the probe's data from before the addon came in as backfill", #jRecords == 15 and J.said("d'avant l'addon repris")
	and J.counter("import.backfill") == 14, #jRecords)
check("kills are backfill records at their own time, outside the chain", jRecords[2].type == "K" and jRecords[2].backfill == true
	and jRecords[2].how == "kb" and jRecords[2].vname == HORDE[1].name and jRecords[2].t < jRecords[1].t and jRecords[2].lifeHK == 41
	and jRecords[15].lifeHK == 41 and J.ns.Records.Encode(jRecords[2]):sub(1, 2) == "B1", jRecords[2].lifeHK)
check("none says the level its author had that day, which nothing tells; the kill the addon saw does", jRecords[1].alevel == 60 and (function()
	for index = 2, #jRecords do
		if jRecords[index].alevel ~= nil then return false end
	end
	return true
end)(), jRecords[1].alevel)
check("counter records stay out, a match keeps its board as a backfill match", (function()
	local matches = 0
	for _, r in ipairs(jRecords) do
		if r.type == "X" then return false end
		if r.type == "M" then
			matches = matches + 1
			if r.backfill ~= true or J.ns.Records.Encode(r):sub(1, 2) ~= "C1" or r.lifeHK ~= 41 then return false end
		end
	end
	return matches == 2
end)())
check("the chain still holds through the backfill", J.ns.Records.CheckChain(Journal(J)) == true)
local jStats = J.ns.Stats.Character(J.guid, "all", "all")
check("the stats count the backfill like kills", jStats.kills == 10 and jStats.kb == 3 and jStats.deaths == 3,
	("%d/%d/%d"):format(jStats.kills, jStats.kb, jStats.deaths))
check("the count before the addon shrinks by the kills the probe placed", J.ns.Stats.AuthorInfo(J.guid).before == 31,
	J.ns.Stats.AuthorInfo(J.guid).before)
check("the baseline and the counter are untouched", J.db().characters[J.guid].baselineHK == 40 and J.db().characters[J.guid].lifeHK == 41)
check("backfill is not broadcast one by one", SentSince(mark, "GUILD", "R") == 0)
advance(200)
check("a member takes the backfilled journal and reads it the same", Held(A, J) == 15 and A.ns.Stats.Character(J.guid, "all", "all").kills == 10
	and A.ns.Stats.AuthorInfo(J.guid).before == 31, ("%d held, before %s"):format(Held(A, J), tostring(A.ns.Stats.AuthorInfo(J.guid).before)))
J.logout()
J.login()
advance(5)
check("a second login backfills nothing twice", #Journal(J) == 15 and J.counter("import.backfill") == 14)
J.slash("import")
check("/kbs import says the backfill is done", J.said("Déjà repris"))

-- The probe numbered kills past the count the addon started from: they
-- cannot be from before it, so nothing is appended.
K.login()
advance(20)
K.state.target = HORDE[3].guid
K.fire("PARTY_KILL", K.guid, HORDE[3].guid)
K.fire("UNIT_DIED", HORDE[3].guid)
GainHK(K)
advance(5)
K.logout()
K.probe = ProbeOf(K, "Kestrel Vane-" .. Mock.REALM)
K.login()
advance(5)
check("backfill past the addon's first count is refused whole", #Journal(K) == 1 and K.counter("import.mismatch") == 1
	and K.db().characters[K.guid].imported == nil, #Journal(K))
K.slash("import")
check("/kbs import says the counts do not fit", K.said("ne colle pas"))

-- A scoreboard outside any instance (instanceID 0): a guild raid in the
-- world, written by hand for members who had neither the probe nor the
-- addon. Its lines credit world kills, by tail; the guild's distinct deaths
-- do not move, the witnesses' journals already count them.
Mock.AddPlayer(Guid(13), { name = "Maren Holt", class = "PRIEST", race = "Dwarf", faction = "Alliance" })
Mock.AddPlayer(Guid(14), { name = "Tobin Ashgrove", class = "WARLOCK", race = "Human", faction = "Alliance" })
Mock.SetGuildRoster({ { guid = A.guid, rank = 0 }, { guid = B.guid, rank = 2 }, { guid = C.guid, rank = 4 }, { guid = Guid(5), rank = 3 },
	{ guid = D.guid, rank = 3 }, { guid = E.guid, rank = 3 }, { guid = F.guid, rank = 3 }, { guid = G.guid, rank = 3 }, { guid = H.guid, rank = 3 },
	{ guid = I.guid, rank = 3 }, { guid = J.guid, rank = 3 }, { guid = K.guid, rank = 3 }, { guid = Guid(13), rank = 5 }, { guid = Guid(14), rank = 5 } })
RefreshRosters()
if not B.online then
	B.login()
	advance(20)
end
local distinctBefore = { w = A.ns.Stats.Guild("week", "w").distinct, b = A.ns.Stats.Guild("week", "b").distinct }
A.ns.Records.AppendOwn({
	type = "M", t = Mock.Server() - 600, instanceID = 0, duration = 9000, hk = 0, kb = 0, deaths = 0, honor = 0, live = 0, mapID = 1442,
	lifeHK = A.ns.Records.LifeAfter(Last(A)),
	lines = {
		{ tail = A.ns.Util.Tail(Guid(13)), name = "Maren Holt", kb = 0, hk = 7, deaths = 0, honor = 0 },
		{ tail = A.ns.Util.Tail(Guid(14)), name = "Tobin Ashgrove", kb = 0, hk = 7, deaths = 0, honor = 0 },
	},
})
advance(5)
check("a world scoreboard credits its lines in the world", A.ns.Stats.Character(Guid(13), "week", "w").kills == 7
	and A.ns.Stats.Character(Guid(13), "week", "b").kills == 0 and A.ns.Stats.Character(Guid(14), "week", "all").kills == 7
	and A.ns.Stats.Character(Guid(14), "week", "all").kb == 0, A.ns.Stats.Character(Guid(13), "week", "w").kills)
check("the credited members are listed under the world filter", (function()
	for _, row in ipairs(A.ns.Stats.Characters("week", "w")) do
		if row.guid == Guid(13) and row.kills == 7 and row.name == "Maren Holt" then return true end
	end
	return false
end)())
check("the chain holds and the guild's distinct deaths do not move", A.ns.Records.CheckChain(Journal(A)) == true
	and A.ns.Stats.Guild("week", "w").distinct == distinctBefore.w and A.ns.Stats.Guild("week", "b").distinct == distinctBefore.b,
	A.ns.Stats.Guild("week", "w").distinct .. "/" .. distinctBefore.w)
advance(10)
check("a member reads the raid credit the same", B.ns.Stats.Character(Guid(13), "week", "w").kills == 7
	and B.ns.Stats.Character(Guid(14), "week", "b").kills == 0, B.ns.Stats.Character(Guid(13), "week", "w").kills)

-- A journal written by a version that gave a death during a pending kill
-- the kill's count: its page failed every member's chain check. At login
-- the author repairs it; records that add HKs are never touched.
local Lc = NewClient({ name = "Lysander Crane", guid = Guid(15), class = "DRUID", guild = "Savages", lifetime = 12, rank = 3 })
local Mc = NewClient({ name = "Marcus Thorne", guid = Guid(16), class = "WARRIOR", guild = "Savages", lifetime = 8, rank = 3 })
Mock.SetGuildRoster({ { guid = A.guid, rank = 0 }, { guid = B.guid, rank = 2 }, { guid = C.guid, rank = 4 }, { guid = Guid(5), rank = 3 },
	{ guid = D.guid, rank = 3 }, { guid = E.guid, rank = 3 }, { guid = F.guid, rank = 3 }, { guid = G.guid, rank = 3 }, { guid = H.guid, rank = 3 },
	{ guid = I.guid, rank = 3 }, { guid = J.guid, rank = 3 }, { guid = K.guid, rank = 3 }, { guid = Guid(13), rank = 5 }, { guid = Guid(14), rank = 5 },
	{ guid = Lc.guid, rank = 3 }, { guid = Mc.guid, rank = 3 } })
RefreshRosters()
Lc.login()
advance(20)
Lc.state.target = HORDE[4].guid
Lc.fire("PARTY_KILL", Lc.guid, HORDE[4].guid)
Lc.fire("UNIT_DIED", HORDE[4].guid)
GainHK(Lc)
advance(5)
Lc.logout()
local lJournal = Lc.saved.authors[Lc.guid]
local brokenDeath = Lc.ns.Records.Encode({
	type = "D", seq = 2, t = Mock.Server() - 30, bucket = "w", kkind = "p", ktail = Lc.ns.Util.Tail(HORDE[1].guid), kname = HORDE[1].name,
	kclass = HORDE[1].class, krace = HORDE[1].race, lifeHK = 14,
})
lJournal.log[2] = brokenDeath
lJournal.head, lJournal.count, lJournal.confirmedHead = 2, 2, 2
Lc.login()
advance(5)
local healedDeath = Lc.ns.Records.Get(Lc.guid, 2)
check("the author repairs a death that carried the wrong count", healedDeath and healedDeath.lifeHK == 13 and Lc.counter("records.healed") == 1
	and Lc.ns.Records.CheckChain(Journal(Lc)) == true, healedDeath and healedDeath.lifeHK)
local badKill = Lc.ns.Records.Encode({ type = "K", seq = 3, t = Mock.Server(), bucket = "w", how = "unk", lifeHK = 20 })
Lc.db().authors[Lc.guid].log[3] = badKill
Lc.db().authors[Lc.guid].head, Lc.db().authors[Lc.guid].count = 3, 3
check("a kill with a wrong count is never rewritten", Lc.ns.Records.HealOwn() == 0 and Lc.db().authors[Lc.guid].log[3] == badKill)
Lc.db().authors[Lc.guid].log[3] = nil
Lc.db().authors[Lc.guid].head, Lc.db().authors[Lc.guid].count = 2, 2
advance(120)
check("the repaired page is taken by a member", Held(A, Lc) == 2 and A.ns.Records.Get(Lc.guid, 2).lifeHK == 13, Held(A, Lc))

-- A relayed page that breaks the chain: its holder is set aside for a
-- while, without error, the page comes from another holder, and the
-- records around the break are kept for /kbs debug.
Lc.logout()
advance(5)
B.db().authors[Lc.guid].log[2] = brokenDeath
local lTail = Lc.ns.Util.Tail(Lc.guid)
Mc.login()
advance(1)
Mc.ns.Sync.State().holders[lTail] = { ["brenna ironvale"] = { head = 2, count = 2, at = Mock.Server() } }
Mc.ns.Sync.Schedule()
-- Checked before Mc's hello: the members who answer it may name Brenna
-- again, and a holder that announces again gets another chance.
advance(4)
check("a page that breaks the chain is refused and its holder set aside", Mc.counter("sync.pageChainBroken") == 1
	and Mc.db().debug.lastChainBreak and Mc.db().debug.lastChainBreak.seq == 2 and #Mc.db().debug.lastChainBreak.around == 2,
	Mc.counter("sync.pageChainBroken"))
-- Another holder announces a sound copy. Left to the answers to Mc's
-- hello, Brenna may answer first and the others then stay quiet.
Mc.fire("CHAT_MSG_ADDON", "KBS", "A^" .. lTail .. "=2/2", "GUILD", "Aldric Stormhand")
advance(56)
Mc.fire("GUILD_ROSTER_UPDATE")
advance(120)
check("the journal comes from another holder and nothing errored", Held(Mc, Lc) == 2 and Mc.ns.Records.Get(Lc.guid, 2).lifeHK == 13
	and #Mc.db().errors == 0, ("%d held, %d errors"):format(Held(Mc, Lc), #Mc.db().errors))
B.db().authors[Lc.guid].log[2] = A.db().authors[Lc.guid].log[2]

-- A member whose probe was older than 0.1.3: its file matched nothing, has
-- no assists ring and no place or subzone on the HKs. The import matches
-- them itself, by the probe's rule, from the blows and the deaths it kept.
local OLD = "Isolde Thorne-" .. Mock.REALM
local function Died(at, t, facts)
	return { at = at, t = t, bucket = "world", target = facts, zone = "Contreforts de Hautebrande", subzone = "Moulin-de-Tarren" }
end
I.probe = {
	schema = 1,
	me = { guid = I.guid, key = OLD, name = "Isolde Thorne" },
	guild = { name = "Savages", members = 10 },
	sessions = { { at = T, key = OLD, version = "0.1.2" } },
	log = {
		hk = {
			Hk(T + 1, 1000, "login", "world", 20),
			Hk(T + 100, 1100, "PLAYER_PVP_KILLS_CHANGED", "world", 21, 1),
			Hk(T + 200, 1200, "PLAYER_PVP_KILLS_CHANGED", "world", 22, 1),
			Hk(T + 300, 1300, "PLAYER_PVP_KILLS_CHANGED", "world", 23, 1),
			Hk(T + 400, 1400, "PLAYER_PVP_KILLS_CHANGED", "world", 25, 2),
			Hk(T + 1000, 2000, "enter-bg", "bg", 25, 0),
			Hk(T + 1100, 2100, "PLAYER_PVP_KILLS_CHANGED", "bg", 26, 1),
			Hk(T + 1200, 2200, "left-bg", "world", 26, 0),
		},
		kills = {
			{ at = T + 100, t = 1099.5, bucket = "world", role = "me", targetKind = "Player", target = Facts(HORDE[1], 27), pos = Pos(0.41, 0.52) },
			{ at = T + 400, t = 1399.6, bucket = "world", role = "party", targetKind = "Player", target = Facts(HORDE[5], 30), pos = Pos(0.45, 0.56) },
			{ at = T + 1100, t = 2100, bucket = "bg", role = "secret", targetKind = "secret", attackerSecret = true, targetSecret = true },
		},
		unitDied = {
			-- the blow's own victim
			Died(T + 100, 1099.5, Facts(HORDE[1], 27)),
			-- alone next to an HK with no blow: names the assist
			Died(T + 200, 1199.2, Facts(HORDE[2], 26)),
			-- an ally who died at the same moment: never a candidate
			Died(T + 200, 1199.4, { kind = "Player", guid = Guid(5), name = "Edric Vale", class = "PALADIN", race = "Humain", faction = "Alliance", factionGuess = "Alliance" }),
			-- two enemies for one HK: nobody is guessed
			Died(T + 300, 1299.5, Facts(HORDE[3], 25)),
			Died(T + 300, 1299.8, Facts(HORDE[4], 29)),
			-- a move of two: one explained by the group's blow, the other by the enemy who died with him
			Died(T + 400, 1399.6, Facts(HORDE[5], 30)),
			Died(T + 400, 1399.9, Facts(HORDE[6], 28)),
		},
		deaths = {},
		matches = {
			{ how = "active", startedAt = T + 1000, context = { bucket = "bg", instanceID = 489, instanceName = "Goulet des Chanteguerres" }, during = {} },
		},
	},
}
I.login()
advance(5)
local legacy = Journal(I)
check("an older probe's file is matched by the import itself", #legacy == 7 and I.said("repris de la sonde")
	and I.ns.Records.CheckChain(Journal(I)) == true, #legacy)
check("its killing blow keeps the victim and the blow's place", legacy[1].how == "kb" and legacy[1].vname == HORDE[1].name and legacy[1].vlevel == 27
	and legacy[1].mapID == 1424 and legacy[1].x == 0.41 and legacy[1].lifeHK == 21, legacy[1].how)
check("an enemy who died alone next to an HK names the assist, an ally never does", legacy[2].how == "ast" and legacy[2].vname == HORDE[2].name
	and legacy[2].mapID == nil and legacy[2].lifeHK == 22, legacy[2].how)
check("two enemies dead for one HK name nobody", legacy[3].how == "unk" and legacy[3].vtail == nil and legacy[3].lifeHK == 23, legacy[3].how)
check("a move of two: the group's blow, then the other enemy who died", legacy[4].how == "grp" and legacy[4].vname == HORDE[5].name
	and legacy[5].how == "ast" and legacy[5].vname == HORDE[6].name and legacy[5].lifeHK == 25, tostring(legacy[4].how) .. "/" .. tostring(legacy[5].how))
check("its battleground HK has no subzone to keep, and its match comes from the counter", legacy[6].how == "bg" and legacy[6].sub == nil
	and legacy[6].lifeHK == 26 and legacy[7].type == "M" and legacy[7].hk == 1 and legacy[7].instanceID == 489, legacy[6].how)
local iStats = I.ns.Stats.Character(I.guid, "all", "all")
check("the stats add them up", iStats.kills == 6 and iStats.kb == 1 and iStats.deaths == 0 and iStats.kills == Expected(I, "all").kills, iStats.kills)

--------------------------------------------------------------------------------
section("The window")
--------------------------------------------------------------------------------

-- A logged in again since the stats alias was taken: its modules were reloaded.
Stats = A.ns.Stats
A.slash("")
local window = A.env.KilledBySavagesFrame
check("/kbs opens the window", window ~= nil and window.shown == true)
check("the window registers for ESC", A.env.UISpecialFrames[1] == "KilledBySavagesFrame")
check("the footer says where the sync stands", type(window.footer.text) == "string"
	and (window.footer.text:find("À jour") ~= nil or window.footer.text:find("Synchronisation") ~= nil), window.footer.text)
local UI = A.ns.UI
check("the players tab is the home view", UI.State().tab == "players" and UI.State().period == "week")
local function Rows(view)
	return view and view.scrollBox and view.scrollBox.rows or {}
end
local playersTab = window.tabFrames.players
check("the players list has one row per player", #Rows(playersTab.view) == #Stats.Players("week", "all") and #Rows(playersTab.view) >= 1,
	#Rows(playersTab.view))
check("the first row carries the first player's numbers", Rows(playersTab.view)[1].row.data.rank == 1 and Rows(playersTab.view)[1].row.cells[2].text.text == Stats.Players("week", "all")[1].name)
do
	-- Classic marks the viewer's own row with a light band: its player on
	-- the Players tab, the character it plays on the Characters tab.
	local function Banded(view, isOwn)
		local seen = false
		for _, item in ipairs(Rows(view)) do
			local data = item.row.data
			local own = data ~= nil and isOwn(data)
			if (item.row.stripe.shown == true) ~= own then return false end
			if own then seen = true end
		end
		return seen
	end
	local playersBanded = Banded(playersTab.view, function(data) return data.me == true end)
	UI.SelectTab("characters")
	local charactersBanded = Banded(window.tabFrames.characters.view, function(data) return data.guid == A.guid end)
	UI.SelectTab("players")
	check("Classic: a light band on my own row alone, my player's and the character I play", playersBanded and charactersBanded,
		tostring(playersBanded) .. " " .. tostring(charactersBanded))
end
for _, key in ipairs({ "characters", "guild", "hunt", "me", "options" }) do
	UI.SelectTab(key)
	check("the " .. key .. " tab builds and fills", window.tabFrames[key] ~= nil and window.tabFrames[key].shown == true)
end
-- Since 1.0.13 every player has the kill feed on by default, once (from
-- 1.0.7 the members of Savages only).
check("the options tab reads the settings: the kill feed is on by default", window.tabFrames.options.boxes[1].checked == true
	and window.tabFrames.options.boxes[2].checked == true and A.db().settings.killfeedDefaulted == true)
-- From here on A's player chose the feed off, as it was before 1.0.7.
A.db().settings.killfeed, A.db().settings.killfeedChosen = false, true
UI.Refresh()
local optionsTab = window.tabFrames.options
check("the feed's tab box sits under the feed: ticked by default, resting while the feed is off",
	optionsTab.boxes[3].checked == true and optionsTab.boxes[3].enabled == false)

-- The scale: scaling the window moves the slider under the cursor, so while
-- the thumb is held only the number follows, and the window takes the scale
-- when the button comes up.
local slider = optionsTab.slider
local scaleBefore = A.db().settings.scale
slider:GetScript("OnMouseDown")(slider, "LeftButton")
slider:SetValue(1.2)
check("while the scale slider is held, only its number moves", (window.scale or 1) == scaleBefore
	and A.db().settings.scale == scaleBefore and optionsTab.scaleValue.text == "120%", optionsTab.scaleValue.text)
UI.Refresh()
check("a refresh meanwhile leaves the number alone", optionsTab.scaleValue.text == "120%" and slider.value == 1.2)
slider:GetScript("OnMouseUp")(slider, "LeftButton")
check("released, the window takes the new scale", window.scale == 1.2 and A.db().settings.scale == 1.2
	and optionsTab.scaleValue.text == "120%")
slider:SetValue(1)
check("set without the mouse, the scale applies at once", window.scale == 1 and A.db().settings.scale == 1
	and optionsTab.scaleValue.text == "100%")
check("the guild feed shows the latest events", #Rows(window.tabFrames.guild.view) > 0 and Rows(window.tabFrames.guild.view)[1].row.data.event ~= nil)
check("a character's kills from before the addon travel with its profile", (function()
	for _, row in ipairs(Stats.Characters("all", "all")) do
		if row.guid == F.guid then return row.before == 30 end
	end
	return false
end)())
check("the hunt boards fill", #Rows(window.tabFrames.hunt.victims) > 0 and #Rows(window.tabFrames.hunt.killers) > 0)
UI.SelectTab("me")
check("the me tab lists my characters and shows my alias", #Rows(window.tabFrames.me.view) == 1 and window.tabFrames.me.box.text == "Aldric the Bold")

-- A player is the name it chose, with no class of its own to show. Next to
-- each of my characters, a button makes its name mine in one click.
local function ChosenNames()
	local nameCell = Rows(playersTab.view)[1] and Rows(playersTab.view)[1].row.cells[2]
	local sand = A.ns.Theme.COLORS.text
	check("a player shows its name alone: no class icon, no class colour", nameCell ~= nil and nameCell.icon == nil
		and nameCell.text.color ~= nil and nameCell.text.color[1] == sand[1] and nameCell.text.color[2] == sand[2]
		and nameCell.text.color[3] == sand[3])
	local meView = window.tabFrames.me.view
	local function UseButton()
		local first = Rows(meView)[1]
		return first and first.row.cells[7] and first.row.cells[7].button, first and first.row.data
	end
	local function MyPlayerName()
		for _, row in ipairs(Stats.Players("all", "all")) do
			if row.me then return row.name end
		end
		return nil
	end
	local button, character = UseButton()
	local box, apply = window.tabFrames.me.box, window.tabFrames.me.apply
	check("each of my characters has a button for its name, unlit while another name is shown", button ~= nil and character ~= nil
		and button.label.text == A.ns.L.ME_USE_NAME and button.selected ~= true and MyPlayerName() ~= character.name, MyPlayerName())
	check("Apply rests while the box shows the name in use", apply ~= nil and box.text == "Aldric the Bold" and apply:IsEnabled() == false)
	button:GetScript("OnClick")(button)
	advance(10)
	button = UseButton()
	check("the button makes that name mine: in the box, on the board, for the guild, and lit", A.db().settings.alias == character.name
		and box.text == character.name and MyPlayerName() == character.name
		and B.db().authors[A.guid].profile.alias == character.name and button.selected == true, A.db().settings.alias)
	check("chosen, the name needs nothing more: its button says it is the current one and Apply rests",
		button.label.text == A.ns.L.ME_NAME_IN_USE and apply:IsEnabled() == false, button.label.text)
	local profilesSent = A.counter("sync.out.P.Success")
	button:GetScript("OnClick")(button)
	advance(10)
	check("lit, it does nothing more", A.db().settings.alias == character.name and A.counter("sync.out.P.Success") == profilesSent,
		A.counter("sync.out.P.Success") - profilesSent)
	-- A name typed by hand wakes Apply up; Apply takes it and rests again.
	box:SetText("Grim Warden")
	check("a name typed in the box wakes Apply up", apply:IsEnabled() == true)
	box:SetText("  " .. character.name .. " ")
	check("the name in use typed again leaves Apply resting", apply:IsEnabled() == false)
	box:SetText("Grim Warden")
	apply:GetScript("OnClick")(apply)
	advance(10)
	button = UseButton()
	check("Apply takes the typed name and rests, the character's button offers its name again", A.db().settings.alias == "Grim Warden"
		and B.db().authors[A.guid].profile.alias == "Grim Warden" and apply:IsEnabled() == false
		and button.label.text == A.ns.L.ME_USE_NAME and button.selected ~= true, A.db().settings.alias)
	profilesSent = A.counter("sync.out.P.Success")
	box:GetScript("OnEnterPressed")(box)
	advance(10)
	check("Enter on the name in use sends nothing", A.counter("sync.out.P.Success") == profilesSent,
		A.counter("sync.out.P.Success") - profilesSent)
	A.ns.Identity.SetAlias("Aldric the Bold")
	A.ns.UI.Refresh()
	advance(10)
end
ChosenNames()
UI.SetPeriod("last")
check("a period without data still lists my characters, with nothing to their name", window.tabFrames.me.view.empty.shown ~= true
	and #Rows(window.tabFrames.me.view) >= 1 and Rows(window.tabFrames.me.view)[1].row.data.kills == 0)
UI.SetPeriod("all")
-- The list hands the same buttons back with other data: dressed once, so
-- refreshed or scrolled rows never draw over what they showed before.
local reused = Rows(window.tabFrames.guild.view)[1]
check("a row handed back by the list keeps one set of cells", reused ~= nil and #reused.children == 1 and reused.row == reused.children[1],
	reused and #reused.children)
UI.SetBucket("b")
check("the battleground bucket keeps the matches' HKs", Rows(window.tabFrames.me.view)[1] and Rows(window.tabFrames.me.view)[1].row.data.kills == 5,
	Rows(window.tabFrames.me.view)[1] and Rows(window.tabFrames.me.view)[1].row.data.kills)
UI.SetBucket("all")
UI.SelectTab("players")
A.slash("")
check("/kbs closes the window", window.shown == false)
A.logout()
A.login()
advance(5)
check("the window remembers its tab and filters", A.db().settings.tab == "players" and A.db().settings.period == "all" and A.db().settings.bucket == "all")
check("the minimap button registered", A.ns.MinimapButton.registered == true)

-- The icon is the guild's logo, drawn by scripts\make-icon.ps1: a 32-bit
-- TGA the game loads, a disc on transparent corners.
local function LogoIcon()
	local backslash = string.char(92)
	local object = A.env.LibStub("LibDataBroker-1.1"):GetDataObjectByName("KilledBySavages")
	local toc = io.open("addon/KilledBySavages/KilledBySavages.toc", "rb")
	local tocText = toc and toc:read("*a") or ""
	if toc then toc:close() end
	local tocIcon = tocText:match("## IconTexture: ([^\r\n]+)")
	local prefix = table.concat({ "Interface", "AddOns", "KilledBySavages", "" }, backslash)
	local icon = object and object.icon or ""
	local file = icon:sub(1, #prefix) == prefix and ("addon/KilledBySavages/" .. icon:sub(#prefix + 1):gsub(backslash, "/") .. ".tga") or nil
	check("the minimap button and the addon list show the guild's logo", file ~= nil and tocIcon == icon, icon)
	local tga = file and io.open(file, "rb")
	local data = tga and tga:read("*a") or ""
	if tga then tga:close() end
	local width = (data:byte(13) or 0) + (data:byte(14) or 0) * 256
	local height = (data:byte(15) or 0) + (data:byte(16) or 0) * 256
	local function Alpha(x, y) return data:byte(18 + (y * width + x) * 4 + 4) end
	check("the logo is a 64 px 32-bit TGA, a disc on transparent corners", data:byte(3) == 2 and width == 64 and height == 64
		and data:byte(17) == 32 and data:byte(18) == 8 and #data == 18 + 64 * 64 * 4 and Alpha(0, 0) == 0 and Alpha(63, 63) == 0
		and Alpha(32, 32) == 255, #data)
end
LogoIcon()
A.slash("options")
check("/kbs options opens the board on its options tab", A.env.KilledBySavagesFrame.shown == true and A.ns.UI.State().tab == "options"
	and A.env.KilledBySavagesFrame.tabFrames.options ~= nil and A.env.KilledBySavagesFrame.tabFrames.options.shown == true)
A.slash("")

--------------------------------------------------------------------------------
section("Kill feed")
--------------------------------------------------------------------------------

-- Off by default: no tab, and no kill line in the main chat. On, every kill
-- or death of the guild lands in a chat tab of its own with the score
-- between the two, and still nothing in the main chat. Records are appended
-- straight here, so each line is exact.
local function FeedWindow(client)
	for _, w in pairs(client.windows) do
		-- A window only written in the saved setup is no tab before the next load.
		if w.name == client.ns.L.KILLFEED_TAB and (w.shown or w.docked) and not w.setupOnly then return w end
	end
	return nil
end
local function CountSince(client, from, needle)
	local n = 0
	for index = from + 1, #client.chat do
		if client.chat[index]:find(needle, 1, true) then n = n + 1 end
	end
	return n
end
local function ChatSince(client, from, needle)
	return CountSince(client, from, needle) > 0
end
-- A new session. The kills here move the server's counter without the
-- client's event, so a login sees a jump and holds new records while the
-- guild is asked, up to 120 s: the wait covers it.
local function Relog(client, between)
	client.logout()
	if between then between() end
	client.login()
	advance(130)
end
local zaljin = A.ns.Util.Tail(HORDE[2].guid)
local function KillZaljin(client)
	client.state.lifetime = client.state.lifetime + 1
	client.ns.Records.AppendOwn({ type = "K", t = Mock.Server(), bucket = "w", how = "kb", vtail = zaljin, vname = "Zaljin Darkspear",
		vclass = "SHAMAN", vrace = "Troll", mapID = 1424, x = 0.4, y = 0.5, lifeHK = client.state.lifetime })
	advance(1)
end
-- A guildmate's kill as the sync hands it over when it arrives live.
local function MateKill(client, mate)
	client.ns.Fire("RecordStored", mate.guid, 1, { type = "K", seq = 1, t = Mock.Server(), bucket = "w", how = "kb",
		vtail = zaljin, vname = "Zaljin Darkspear", vclass = "SHAMAN", vrace = "Troll", mapID = 1424 }, "")
	advance(1)
end
local function FeedBox(client)
	client.slash("options")
	return client.env.KilledBySavagesFrame.tabFrames.options.boxes[2]
end
local function Tick(client, value)
	local box = FeedBox(client)
	box:SetChecked(value)
	box:GetScript("OnClick")(box)
	client.slash("")
	advance(1)
end

-- The main chat announcement of 0.1.13 is gone, its setting dropped.
A.db().settings.announce = true
Relog(A)
check("the kill feed stays off when its player chose so, the old announcement setting dropped", A.db().settings.killfeed == false
	and A.db().settings.announce == nil and FeedWindow(A) == nil)
local chatMark = #A.chat
KillZaljin(A)
MateKill(A, B)
check("off, neither my kills nor a guildmate's write anything in the chat", not ChatSince(A, chatMark, "Zaljin Darkspear") and FeedWindow(A) == nil)

-- Ticked with no tab of that name: the lines are not shown anywhere, and a
-- line in the main chat says how to make the tab, once, naming the button
-- of the Options tab, the General tab and its menu entry in the client's
-- words. The addon opens no chat window: run from an addon, the game's chat
-- window code taints the chat edit box.
local howTo = A.ns.L.KILLFEED_MAKE_TAB:format(A.ns.L.KILLFEED_TAB,
	A.ns.L.OPTIONS_KILLFEED_CREATE:format(A.ns.L.KILLFEED_TAB), "General", "New Window", A.ns.L.KILLFEED_TAB)
local windowsBefore = count(A.windows)
chatMark = #A.chat
Tick(A, true)
KillZaljin(A)
KillZaljin(A)
check("ticked with no Kills tab, the lines are not shown, told once how to make the tab, and no window opens",
	A.db().settings.killfeed == true and FeedWindow(A) == nil and count(A.windows) == windowsBefore
	and not ChatSince(A, chatMark, A.ns.L.KILLFEED_ON_MAIN) and CountSince(A, chatMark, "Zaljin Darkspear") == 0
	and CountSince(A, chatMark, howTo) == 1, CountSince(A, chatMark, howTo))

-- The player makes the tab: the lines land there from the next one on.
A.asPlayer(A.env.FCF_OpenNewWindow, A.ns.L.KILLFEED_TAB, true)
local feedTab = FeedWindow(A)

-- A named kill of mine: the line carries both names and my score on the enemy.
before = #feedTab.lines
chatMark = #A.chat
KillZaljin(A)
local feedAgg = A.ns.Stats.AuthorAggregate(A.guid)
local killScore = ("(%d-%d)"):format(feedAgg.victims[zaljin] and feedAgg.victims[zaljin].count or 0, feedAgg.killers[zaljin] and feedAgg.killers[zaljin].count or 0)
local feedLine = feedTab.lines[#feedTab.lines] or ""
check("a kill lands in the tab with the score between the two", #feedTab.lines == before + 1 and feedLine:find("Aldric Stormhand", 1, true) ~= nil
	and feedLine:find("Zaljin Darkspear", 1, true) ~= nil and feedLine:find(killScore, 1, true) ~= nil, feedLine)
before = #feedTab.lines
MateKill(A, B)
feedLine = feedTab.lines[#feedTab.lines] or ""
check("a guildmate's kill lands there too", #feedTab.lines == before + 1 and feedLine:find("Brenna Ironvale", 1, true) ~= nil
	and feedLine:find("Zaljin Darkspear", 1, true) ~= nil, feedLine)
check("on, nothing goes to the main chat", not ChatSince(A, chatMark, "Zaljin Darkspear"))

-- A death of mine: the member still comes first, "was killed by", and the
-- score keeps its order, the member's kills on the enemy then the enemy's.
before = #feedTab.lines
local gruk = A.ns.Util.Tail(HORDE[1].guid)
A.ns.Records.AppendOwn({ type = "D", t = Mock.Server(), bucket = "w", ktail = gruk, kname = "Gruk Bonecrusher", kclass = "WARRIOR",
	krace = "Orc", kkind = "p", spell = "Frappe mortelle", mapID = 1424, x = 0.4, y = 0.5, lifeHK = A.state.lifetime })
advance(1)
feedAgg = A.ns.Stats.AuthorAggregate(A.guid)
local deathScore = ("(%d-%d)"):format(feedAgg.victims[gruk] and feedAgg.victims[gruk].count or 0, feedAgg.killers[gruk] and feedAgg.killers[gruk].count or 0)
feedLine = feedTab.lines[#feedTab.lines] or ""
check("a death lands there too: the member first, killed by its killer, my kills on it then its kills on me", #feedTab.lines == before + 1
	and feedLine:find("Gruk Bonecrusher", 1, true) ~= nil and feedLine:find("Aldric Stormhand", 1, true) ~= nil
	and feedLine:find(deathScore, 1, true) ~= nil and feedLine:find(A.ns.L.KILLFEED_DEATH:match("^%%s (.-) %%s"), 1, true) ~= nil
	and feedLine:find("Aldric Stormhand", 1, true) < feedLine:find("Gruk Bonecrusher", 1, true), feedLine)

-- A battleground HK names nobody: its match is on the board, not the feed.
before = #feedTab.lines
A.state.lifetime = A.state.lifetime + 1
A.ns.Records.AppendOwn({ type = "K", t = Mock.Server(), bucket = "b", how = "bg", sub = "Pic de Dun Baldar", lifeHK = A.state.lifetime })
advance(1)
check("a battleground HK is not a feed line", #feedTab.lines == before)

-- A battleground hides whom a member kills: its deaths give no line either,
-- and the match gives one at its end, from the scoreboard. The score of a
-- line counts the world only.
local function BattlegroundFeed()
	local L = A.ns.L
	local function LastLine() return feedTab.lines[#feedTab.lines] or "" end
	local function Has(line, needle) return line:find(needle, 1, true) ~= nil end
	local agg = A.ns.Stats.AuthorAggregate(A.guid)
	local gruksBefore = agg.killers[gruk] and agg.killers[gruk].count or 0
	advance(5)
	before = #feedTab.lines
	A.ns.Records.AppendOwn({ type = "D", t = Mock.Server(), bucket = "b", ktail = gruk, kname = "Gruk Bonecrusher", kclass = "WARRIOR",
		krace = "Orc", kkind = "p", spell = "Frappe mortelle", sub = "Pic de Dun Baldar", lifeHK = A.state.lifetime })
	advance(1)
	A.ns.Fire("RecordStored", B.guid, 1, { type = "D", seq = 1, t = Mock.Server(), bucket = "b", ktail = gruk,
		kname = "Gruk Bonecrusher", kclass = "WARRIOR", krace = "Orc", kkind = "p", sub = "Pic de Dun Baldar" }, "")
	advance(1)
	check("a battleground death is no feed line either, mine or a guildmate's", #feedTab.lines == before)

	A.state.lifetime = A.state.lifetime + 2
	A.ns.Records.AppendOwn({ type = "M", t = Mock.Server(), instanceID = 30, duration = 900, winner = 1, hk = 3, kb = 1, deaths = 2,
		honor = 120, lifeHK = A.state.lifetime, live = 1, mapID = 1459, lines = {} })
	advance(1)
	local line = LastLine()
	check("the match gives one line at its end, with my kills, killing blows and deaths", #feedTab.lines == before + 1
		and Has(line, "Aldric Stormhand") and Has(line, L.KILLFEED_N_KILLS:format(3)) and Has(line, L.KILLFEED_ONE_BLOW:format(1))
		and not Has(line, L.KILLFEED_N_BLOWS:format(1)) and Has(line, L.KILLFEED_N_DEATHS:format(2)), line)

	before = #feedTab.lines
	A.ns.Fire("RecordStored", B.guid, 2, { type = "M", seq = 2, t = Mock.Server(), instanceID = 30, winner = 1, hk = 5, kb = 0,
		deaths = 1, honor = 90, live = 5, mapID = 1459, lines = {} }, "")
	advance(1)
	line = LastLine()
	check("a guildmate's match too, with its own numbers", #feedTab.lines == before + 1 and Has(line, "Brenna Ironvale")
		and Has(line, L.KILLFEED_N_KILLS:format(5)) and Has(line, L.KILLFEED_ONE_DEATH:format(1)), line)

	-- Left before the scoreboard was read: the record only has the HKs
	-- the counter moved by.
	before = #feedTab.lines
	A.ns.Fire("RecordStored", B.guid, 3, { type = "M", seq = 3, t = Mock.Server(), instanceID = 30, hk = 4, kb = 0, deaths = 0,
		honor = 0, live = 4, mapID = 1459, lines = {} }, "")
	advance(1)
	line = LastLine()
	check("a match left before its scoreboard gives its kills only", #feedTab.lines == before + 1 and Has(line, "Brenna Ironvale")
		and Has(line, L.KILLFEED_N_KILLS:format(4)) and not Has(line, L.KILLFEED_N_BLOWS:format(0))
		and not Has(line, L.KILLFEED_N_DEATHS:format(0)), line)

	before = #feedTab.lines
	A.ns.Fire("RecordStored", B.guid, 4, { type = "M", seq = 4, t = Mock.Server(), instanceID = 0, hk = 0, kb = 0, deaths = 0,
		honor = 0, live = 0, lines = {} }, "")
	advance(1)
	check("a scoreboard written by hand for a world raid gives no line", #feedTab.lines == before)

	-- Gruk's kill on me in the battleground stays out of the score.
	advance(5)
	before = #feedTab.lines
	A.ns.Records.AppendOwn({ type = "D", t = Mock.Server(), bucket = "w", ktail = gruk, kname = "Gruk Bonecrusher", kclass = "WARRIOR",
		krace = "Orc", kkind = "p", spell = "Frappe mortelle", mapID = 1424, x = 0.4, y = 0.5, lifeHK = A.state.lifetime })
	advance(1)
	agg = A.ns.Stats.AuthorAggregate(A.guid)
	local score = ("(%d-%d)"):format(agg.victims[gruk] and agg.victims[gruk].count or 0, gruksBefore + 1)
	line = LastLine()
	check("the score of a line counts the world only", #feedTab.lines == before + 1 and Has(line, score), line)
end
BattlegroundFeed()

-- A member on a version before 0.1.13 writes some deaths twice in the same
-- second (the client fires PLAYER_DEAD twice): the board counts the death
-- once, and the feed gives it one line. A death a while later is a line
-- again, its score one up.
local function RepeatedDeathFeed()
	if not B.online then
		B.login()
		advance(20)
	end
	local function Death()
		return { type = "D", t = Mock.Server(), bucket = "w", ktail = gruk, kname = "Gruk Bonecrusher", kclass = "WARRIOR",
			krace = "Orc", kkind = "p", spell = "Frappe mortelle", mapID = 1424, x = 0.4, y = 0.5, lifeHK = B.state.lifetime }
	end
	local function Lines(from)
		local hits = {}
		for index = from + 1, #feedTab.lines do
			local line = feedTab.lines[index]
			if line:find("Gruk Bonecrusher", 1, true) and line:find("Brenna Ironvale", 1, true) then hits[#hits + 1] = line end
		end
		return hits
	end
	local function Deaths()
		local agg = A.ns.Stats.AuthorAggregate(B.guid)
		return agg.killers[gruk] and agg.killers[gruk].count or 0
	end
	local function Score(deaths)
		local agg = A.ns.Stats.AuthorAggregate(B.guid)
		return ("(%d-%d)"):format(agg.victims[gruk] and agg.victims[gruk].count or 0, deaths)
	end
	advance(5)
	local deathsBefore = Deaths()
	local start = #feedTab.lines
	local first = B.ns.Records.AppendOwn(Death())
	local second = B.ns.Records.AppendOwn(Death())
	advance(6)
	local lines = Lines(start)
	check("both copies of a death written twice reach the guild", first ~= nil and second ~= nil
		and A.ns.Records.Get(B.guid, first) ~= nil and A.ns.Records.Get(B.guid, second) ~= nil, tostring(first) .. " " .. tostring(second))
	check("a death a guildmate's old version wrote twice gives one feed line, counted once", #lines == 1
		and Deaths() == deathsBefore + 1 and lines[1]:find(Score(deathsBefore + 1), 1, true) ~= nil,
		#lines .. ": " .. table.concat(lines, " | "))
	advance(10)
	start = #feedTab.lines
	B.ns.Records.AppendOwn(Death())
	advance(4)
	lines = Lines(start)
	check("a death a while later is a line again, its score one up", #lines == 1
		and lines[1]:find(Score(deathsBefore + 2), 1, true) ~= nil, #lines .. ": " .. table.concat(lines, " | "))
end
RepeatedDeathFeed()

-- The tab outlives a login: the lines find it again, nothing is opened.
before = #feedTab.lines
Relog(A)
KillZaljin(A)
local feedCount = 0
for _, w in pairs(A.windows) do
	if w.name == A.ns.L.KILLFEED_TAB then feedCount = feedCount + 1 end
end
check("at the next login the lines find the tab again, and no tab is opened", FeedWindow(A) == feedTab and feedCount == 1
	and #feedTab.lines == before + 1)

-- The option is account-wide, chat tabs belong to each character: one
-- without the tab shows no line, and is told once how to make it.
Relog(A, function() A.windows = {} end)
chatMark = #A.chat
KillZaljin(A)
KillZaljin(A)
check("a character without the tab shows no line, told once how to make the tab",
	FeedWindow(A) == nil and CountSince(A, chatMark, "Zaljin Darkspear") == 0 and CountSince(A, chatMark, howTo) == 1)

-- The player makes the tab, then closes it. One look at a closed tab
-- settles nothing: the line waits. What comes of it (the feed turns off
-- when the tab is seen closed again ten seconds later) is checked with the
-- other doubts, at the end of this file: no time passes here that the
-- sections below were not written with.
A.asPlayer(A.env.FCF_OpenNewWindow, A.ns.L.KILLFEED_TAB, true)
feedTab = FeedWindow(A)
KillZaljin(A)
A.asPlayer(A.env.FCF_Close, feedTab.frame)
before = #feedTab.lines
chatMark = #A.chat
KillZaljin(A)
check("a tab seen closed once turns nothing off: the line waits", A.db().settings.killfeed == true
	and not ChatSince(A, chatMark, A.ns.L.KILLFEED_CLOSED) and not ChatSince(A, chatMark, "Zaljin Darkspear")
	and #feedTab.lines == before)

-- Ticked again with the tab still closed: how to make the tab, and neither
-- the line that waited nor the next one shown; unticked, no line goes
-- anywhere.
chatMark = #A.chat
Tick(A, true)
KillZaljin(A)
check("ticked again with no tab, how to make it is said, and neither the line that waited nor the next is shown",
	A.db().settings.killfeed == true and FeedWindow(A) == nil and ChatSince(A, chatMark, howTo)
	and CountSince(A, chatMark, "Zaljin Darkspear") == 0, CountSince(A, chatMark, "Zaljin Darkspear"))
Tick(A, false)
chatMark = #A.chat
KillZaljin(A)
check("unticked, no line goes anywhere", A.db().settings.killfeed == false and not ChatSince(A, chatMark, "Zaljin Darkspear"))

-- The second box says where the lines go: the feed's own tab (ticked by
-- default) or the main chat. It only matters, and only wakes up, while the
-- feed is on.
local function OptionsBox(client, index)
	client.slash("options")
	local box = client.env.KilledBySavagesFrame.tabFrames.options.boxes[index]
	client.slash("")
	return box
end
local function TickTab(client, value)
	client.slash("options")
	local box = client.env.KilledBySavagesFrame.tabFrames.options.boxes[3]
	box:SetChecked(value)
	box:GetScript("OnClick")(box)
	client.slash("")
	advance(1)
end
local tabBox = OptionsBox(A, 3)
local restingR, restingG = A.ns.Theme.Color("disabled")
check("off, the feed's tab box rests, greyed", tabBox.enabled == false and tabBox.label.color[1] == restingR
	and tabBox.label.color[2] == restingG)
-- The player makes the tab again: ticked, the feed wakes its box up and
-- says so in the tab.
A.asPlayer(A.env.FCF_OpenNewWindow, A.ns.L.KILLFEED_TAB, true)
Tick(A, true)
feedTab = FeedWindow(A)
check("ticked, the feed wakes its tab box up at once and says so in the player's tab", tabBox.enabled == true
	and feedTab ~= nil and feedTab.lines[#feedTab.lines] == A.ns.L.KILLFEED_ON)
chatMark = #A.chat
before = #feedTab.lines
TickTab(A, false)
KillZaljin(A)
check("unticked, the lines go to the main chat, said there, and the player's tab stays as it is", FeedWindow(A) == feedTab
	and #feedTab.lines == before and A.db().settings.killfeed == true and A.db().settings.killfeedTab == false
	and ChatSince(A, chatMark, A.ns.L.KILLFEED_ON_MAIN) and ChatSince(A, chatMark, "Zaljin Darkspear"))
Relog(A)
chatMark = #A.chat
KillZaljin(A)
check("after a login the lines still go to the main chat", ChatSince(A, chatMark, "Zaljin Darkspear") and #feedTab.lines == before)
Tick(A, false)
chatMark = #A.chat
Tick(A, true)
check("ticked with the main chat chosen, the feed says so there", ChatSince(A, chatMark, A.ns.L.KILLFEED_ON_MAIN)
	and not ChatSince(A, chatMark, howTo))
TickTab(A, true)
chatMark = #A.chat
KillZaljin(A)
check("ticked again, the lines go back to the player's tab", (feedTab.lines[#feedTab.lines] or ""):find("Zaljin Darkspear", 1, true) ~= nil
	and not ChatSince(A, chatMark, "Zaljin Darkspear"))
Tick(A, false)

-- Closed with no line before the logout: nothing is settled on the way out.
-- The next login finds the tab the lines went to closed, looks again ten
-- seconds later, and turns the feed off, said in the main chat.
A.ns.Killfeed.Enable()
A.asPlayer(A.env.FCF_Close, FeedWindow(A).frame)
A.logout()
check("a tab closed before the logout turns nothing off on the way out", A.saved.settings.killfeed == true)
A.login()
chatMark = #A.chat
advance(130)
check("the next login finds it still closed and turns the feed off, said in the main chat", A.db().settings.killfeed == false
	and CountSince(A, chatMark, A.ns.L.KILLFEED_CLOSED) == 1, CountSince(A, chatMark, A.ns.L.KILLFEED_CLOSED))
check("and no tab opens at the next login", FeedWindow(A) == nil)

-- In a fight the lines go to the tab as ever: nothing waits.
A.asPlayer(A.env.FCF_OpenNewWindow, A.ns.L.KILLFEED_TAB, true)
feedTab = FeedWindow(A)
A.ns.Killfeed.Enable()
A.state.combat = true
KillZaljin(A)
check("in a fight the lines still go to the tab", (feedTab.lines[#feedTab.lines] or ""):find("Zaljin Darkspear", 1, true) ~= nil)
A.state.combat = false
A.ns.Killfeed.Disable()
check("unticked, the player's tab stays open", FeedWindow(A) == feedTab)
A.asPlayer(A.env.FCF_Close, feedTab.frame)

-- A tab that stops looking like the feed's is never judged on one look: in
-- game the feed once turned itself off while its tab sat docked under its
-- name. The lines wait while the windows are looked at again, ten seconds
-- apart; the feed turns off only for a tab seen closed twice. These checks
-- run last, from the end of this file.
local function FeedTabDoubts()
	local L = A.ns.L
	local function Has(hay, needle) return hay:find(needle, 1, true) ~= nil end
	local function Looks()
		local out = {}
		for _, entry in ipairs(A.db().debug.killfeed or {}) do out[#out + 1] = entry.text end
		return out
	end
	local function LastLooks(amount)
		local looks = Looks()
		local out = {}
		for index = math.max(1, #looks - amount + 1), #looks do out[#out + 1] = looks[index] end
		return table.concat(out, " | ")
	end
	local function Counter(name) return A.counter("killfeed." .. name) end
	local function FeedOn() return A.db().settings.killfeed == true end
	local function SaidClosed(since) return CountSince(A, since, L.KILLFEED_CLOSED) end
	local function InMain(since) return CountSince(A, since, "Zaljin Darkspear") end
	-- A guildmate's kill: a line for the feed, and nothing added to A's own
	-- journal (after a login its next records would wait two minutes).
	local function FireLine()
		A.ns.Fire("RecordStored", B.guid, 1, { type = "K", seq = 1, t = Mock.Server(), bucket = "w", how = "kb",
			vtail = zaljin, vname = "Zaljin Darkspear", vclass = "SHAMAN", vrace = "Troll", mapID = 1424 }, "")
	end
	local function FeedLine()
		FireLine()
		advance(1)
	end
	local pane, docked
	local function Lines() return #pane.lines end
	-- The player makes the feed's tab and ticks the option.
	local function NewTab()
		A.asPlayer(A.env.FCF_OpenNewWindow, L.KILLFEED_TAB, true)
		pane = FeedWindow(A)
		docked = pane.docked
		A.ns.Killfeed.Enable()
	end
	-- What the client shows between two setups of its chat windows: the tab
	-- closed and without a name. Then as it was.
	local function Vanish() pane.name, pane.shown, pane.docked = "", false, nil end
	local function Restore() pane.name, pane.shown, pane.docked = L.KILLFEED_TAB, true, docked end
	local function ClosePane() A.asPlayer(A.env.FCF_Close, pane.frame) end
	-- Every sign of the tab's frame says no, whatever the window is.
	local function FrameSaysNo() pane.frameDocked, pane.frameShown, pane.tabShown = false, false, false end
	local function FrameAsWindow() pane.frameDocked, pane.frameShown, pane.tabShown = nil, nil, nil end
	-- A new session; says where its chat starts.
	local function Relogin()
		if A.online then A.logout() end
		A.login()
		local start = #A.chat
		advance(30)
		return start
	end
	local from, lines, doubts, backs, gones

	-- A session of its own, the feed off and its tab closed by the player.
	A.ns.Killfeed.Disable()
	for _, candidate in pairs(A.windows) do
		if candidate.frame and (candidate.shown or candidate.docked) then A.asPlayer(A.env.FCF_Close, candidate.frame) end
	end
	Relogin()
	NewTab()
	FeedLine()

	-- The client between two setups of its chat windows: for a moment the
	-- tab is closed and has no name, then it is back as it was. The lines
	-- that come meanwhile wait together.
	from, lines, doubts, backs = #A.chat, Lines(), Counter("tabDoubt"), Counter("tabBack")
	Vanish()
	FeedLine()
	FeedLine()
	check("a tab that vanishes for a moment turns nothing off: its lines wait, on one doubt", FeedOn() and SaidClosed(from) == 0
		and InMain(from) == 0 and Lines() == lines and Counter("tabDoubt") == doubts + 1)
	Restore()
	advance(10)
	check("back at the next look, it gets the lines that waited, and the main chat heard nothing", FeedOn() and Lines() == lines + 2
		and Has(pane.lines[Lines()] or "", "Zaljin Darkspear") and SaidClosed(from) == 0 and InMain(from) == 0
		and not ChatSince(A, from, howTo) and Counter("tabBack") == backs + 1)
	check("both looks are kept in the saved data, with what the client said of the window and of itself",
		Has(LastLooks(2), "doubt, unclear; window") and Has(LastLooks(2), "name empty, shown n, docked -, frame docked -, frame shown n, tab n")
		and Has(LastLooks(1), "back; window") and Has(LastLooks(1), "name feed, shown y")
		and Has(LastLooks(1), "chat setups ") and Has(LastLooks(1), "no restriction"), LastLooks(2))

	-- Seen closed once under its name, in use again at the next look. The
	-- look says what restricted the client at that instant.
	from, lines = #A.chat, Lines()
	local wasIn = A.state.bucket
	A.state.combat, A.state.chatLocked, A.state.bucket = true, true, "instance"
	pane.shown, pane.docked = false, nil
	FireLine()
	A.state.combat, A.state.chatLocked, A.state.bucket = false, nil, wasIn
	advance(1)
	Restore()
	advance(10)
	check("a tab seen closed once and in use at the next look keeps the feed on, with its line", FeedOn() and SaidClosed(from) == 0
		and Lines() == lines + 1 and Has(LastLooks(2), "doubt, closed") and Has(LastLooks(1), "back; window"), LastLooks(2))
	check("the look says the client was in combat, under chat lockdown and in an instance",
		Has(LastLooks(2), "in combat, chat lockdown, instance party") and Has(LastLooks(1), "no restriction"), LastLooks(2))

	-- The client refuses to describe its chat windows: the tab the lines go
	-- to is still docked by its frame's own flag, so they keep going there.
	from, lines, doubts = #A.chat, Lines(), Counter("tabDoubt")
	A.chatInfoBroken = true
	FeedLine()
	check("while the client refuses to describe its chat windows, the lines keep going to the tab in use", Lines() == lines + 1
		and FeedOn() and Counter("tabDoubt") == doubts and InMain(from) == 0)
	-- With no sign from its frame either, nothing is known: the line waits,
	-- and the look says the read failed.
	FrameSaysNo()
	FeedLine()
	check("with no sign from its frame either, the line waits and the look says the read failed", Lines() == lines + 1
		and FeedOn() and Has(LastLooks(1), "doubt, unclear") and Has(LastLooks(1), "name none, shown -, docked -")
		and Has(LastLooks(1), "read failed: "), LastLooks(1))
	A.chatInfoBroken = nil
	FrameAsWindow()
	advance(10)
	check("described again, the tab gets that line", Lines() == lines + 2 and InMain(from) == 0)

	-- The saved setup calls the tab neither shown nor docked while its frame
	-- says otherwise: the frame's own signs count, each of them alone too.
	from, lines, doubts = #A.chat, Lines(), Counter("tabDoubt")
	A.chatInfoStale = true
	FeedLine()
	check("a tab the saved setup calls closed while its frame is docked keeps its lines", Lines() == lines + 1 and FeedOn()
		and Counter("tabDoubt") == doubts and InMain(from) == 0)
	for _, sign in ipairs({ "frameDocked", "frameShown", "tabShown" }) do
		FrameSaysNo()
		pane[sign] = true
		lines = Lines()
		FeedLine()
		check("in use by one sign of its frame alone, it keeps them too: " .. sign, Lines() == lines + 1
			and Counter("tabDoubt") == doubts)
	end
	A.chatInfoStale = nil
	-- And the saved setup's own signs, each alone, when the frame says no.
	FrameSaysNo()
	pane.shown, pane.docked = true, nil
	lines = Lines()
	FeedLine()
	check("in use by the saved setup's shown flag alone, it keeps them too", Lines() == lines + 1 and Counter("tabDoubt") == doubts)
	pane.shown, pane.docked = false, docked
	lines = Lines()
	FeedLine()
	check("in use by the saved setup's docked flag alone, it keeps them too", Lines() == lines + 1 and Counter("tabDoubt") == doubts)
	FrameAsWindow()
	Restore()

	-- A sign the client keeps to itself, or will not give, on a tab closed
	-- by every other sign: it says neither yes nor no, so the tab is not
	-- called closed, however many looks. Readable and in use again, the tab
	-- gets the line that waited.
	local function Withhold(sign, on)
		if sign == "shown" or sign == "docked" then
			A.chatInfoSecret = on and sign or nil
		elseif sign == "frameShown fails" then
			pane.frameShown = on and "fails" or nil
		else
			pane[sign] = on and Mock.SECRET or nil
		end
	end
	for _, sign in ipairs({ "shown", "docked", "frameDocked", "frameShown", "tabShown", "frameShown fails" }) do
		from, lines = #A.chat, Lines()
		pane.shown, pane.docked = false, nil
		Withhold(sign, true)
		FeedLine()
		advance(21)
		check("a tab closed by every sign but one the client withholds is never called closed: " .. sign, FeedOn()
			and SaidClosed(from) == 0 and Lines() == lines and Has(LastLooks(1), "doubt, unclear"), LastLooks(1))
		Withhold(sign, false)
		Restore()
		advance(10)
		check("readable and in use again, it gets the line that waited: " .. sign, Lines() == lines + 1 and InMain(from) == 0)
	end

	-- The client sets its floating chat windows up again just before the
	-- second look: that look waits for them to settle, the tab back or not.
	from, lines = #A.chat, Lines()
	Vanish()
	FeedLine()
	advance(7)
	A.fire("UPDATE_FLOATING_CHAT_WINDOWS")
	Restore()
	advance(3)
	check("a look right after the client set its floating chat windows up waits", FeedOn() and Lines() == lines)
	advance(10)
	check("the look after it finds the tab back and gives it the line", Lines() == lines + 1 and InMain(from) == 0)

	-- The same with the chat windows' own setup, on a tab the player closed:
	-- the look after it settles.
	from, lines = #A.chat, Lines()
	ClosePane()
	FeedLine()
	advance(7)
	A.fire("UPDATE_CHAT_WINDOWS")
	advance(3)
	check("a look right after the client set its chat windows up settles nothing", FeedOn() and SaidClosed(from) == 0)
	advance(10)
	check("the tab is still closed at the next look: the feed turns off, the line that waited dropped", not FeedOn()
		and SaidClosed(from) == 1 and InMain(from) == 0 and Lines() == lines
		and Has(LastLooks(2), "doubt, closed") and Has(LastLooks(1), "closed; window"), LastLooks(2))

	-- Chat setups every five seconds, without end: the look gives up waiting.
	NewTab()
	from = #A.chat
	ClosePane()
	FeedLine()
	for _ = 1, 16 do
		advance(5)
		A.fire("UPDATE_CHAT_WINDOWS")
	end
	check("chat setups that never stop do not make the look wait for ever", not FeedOn() and SaidClosed(from) == 1)

	-- Renamed: in use under another name. Seen so twice, the tab is the
	-- feed's no more: the feed stays on, its lines are not shown, and the
	-- player is told how to make a tab. The name itself stays out of the
	-- saved data.
	NewTab()
	FeedLine()
	from, lines, gones = #A.chat, Lines(), Counter("tabGone")
	pane.name = "Raid"
	FeedLine()
	check("a renamed tab: the line waits for a second look", FeedOn() and InMain(from) == 0 and Lines() == lines)
	advance(10)
	check("renamed at the second look too: the feed stays on, its lines are not shown, how to make a tab is said",
		FeedOn() and InMain(from) == 0 and CountSince(A, from, howTo) == 1 and SaidClosed(from) == 0 and Lines() == lines
		and Counter("tabGone") == gones + 1)
	check("the saved look says the name is another one, not which", Has(LastLooks(1), "gone, renamed")
		and Has(LastLooks(1), "name other, 4 bytes") and not Has(table.concat(Looks(), " | "), "Raid"), LastLooks(1))

	-- /kbs debug shows the state of the feed and the looks kept.
	from = #A.chat
	A.slash("debug")
	check("/kbs debug shows the feed's state and the looks kept", ChatSince(A, from, "kill feed: on true")
		and ChatSince(A, from, "doubt, closed") and ChatSince(A, from, "gone, renamed"))
	check("eight looks are kept, the oldest dropped", #Looks() == 8, #Looks())

	-- No tab is expected after that: a login looks at nothing again.
	doubts = Counter("tabDoubt")
	Relogin()
	check("a login after the tab was given up expects none: nothing is looked at again", FeedOn() and Counter("tabDoubt") == doubts)

	-- Named after the feed again, the tab gets the lines back, with no
	-- option ticked. Closed with no line since, then a logout: the next
	-- login finds it closed twice and turns the feed off, said once.
	Restore()
	from, lines = #A.chat, Lines()
	FeedLine()
	check("named after the feed again, the tab gets the lines back", Lines() == lines + 1 and InMain(from) == 0)
	ClosePane()
	from = Relogin()
	check("closed with no line since, a tab that only ever got lines turns the feed off at the next login, said once",
		not FeedOn() and SaidClosed(from) == 1, SaidClosed(from))
	from = Relogin()
	check("off already, the login after that says nothing more", not FeedOn() and SaidClosed(from) == 0)

	-- Nothing clear at the first look, closed at the second: one closed look
	-- is still not enough, the third settles it.
	NewTab()
	from, lines = #A.chat, Lines()
	Vanish()
	FeedLine()
	pane.name = L.KILLFEED_TAB
	advance(10)
	check("closed at one look, after a look that told nothing, turns nothing off", FeedOn() and SaidClosed(from) == 0)
	advance(10)
	check("closed at the next look too: the feed turns off", not FeedOn() and SaidClosed(from) == 1 and InMain(from) == 0
		and Lines() == lines)

	-- The line dropped then does not come back with the next tick. And the
	-- same two looks for a tab found renamed after a look that told nothing.
	NewTab()
	check("a line dropped when the feed turned off does not come back when it is ticked again", Lines() == 1
		and InMain(from) == 0)
	from, lines = #A.chat, Lines()
	Vanish()
	FeedLine()
	pane.name, pane.shown, pane.docked = "Raid", true, docked
	advance(10)
	check("renamed at one look, after a look that told nothing: the line still waits", FeedOn() and InMain(from) == 0
		and Lines() == lines)
	advance(10)
	check("renamed at the next look too: the line is not shown", FeedOn() and InMain(from) == 0 and Lines() == lines)

	-- Ticked with its tab there, then closed before any line: a tab is
	-- expected all the same, and the next login turns the feed off.
	Restore()
	A.ns.Killfeed.Enable()
	ClosePane()
	from = Relogin()
	check("ticked with its tab there, then closed before any line: the next login turns the feed off too",
		not FeedOn() and SaidClosed(from) == 1, SaidClosed(from))

	-- Ticked with no tab: the player is told the lines go to the main chat,
	-- and no tab is expected any more.
	A.ns.Killfeed.Enable()
	doubts = Counter("tabDoubt")
	from = Relogin()
	check("ticked with no tab, the feed expects none: the next login leaves it on and looks at nothing again",
		FeedOn() and SaidClosed(from) == 0 and Counter("tabDoubt") == doubts)

	-- A tab in use whose name the client will not give is not taken for the
	-- feed's: only the one the lines already go to gets that trust.
	A.asPlayer(A.env.FCF_OpenNewWindow, "Guild", true)
	local guildTab
	for _, candidate in pairs(A.windows) do
		if candidate.name == "Guild" then guildTab = candidate end
	end
	from = #A.chat
	A.chatInfoBroken = true
	FeedLine()
	A.chatInfoBroken = nil
	check("a tab in use whose name the client will not give is not taken for the feed's", guildTab ~= nil
		and #guildTab.lines == 0 and InMain(from) == 0)
	A.asPlayer(A.env.FCF_Close, guildTab.frame)

	-- A line waiting on a tab in doubt goes to the main chat when the player
	-- chooses the main chat, and the look that was due settles nothing.
	NewTab()
	from, lines = #A.chat, Lines()
	Vanish()
	FeedLine()
	local waited = InMain(from) == 0
	TickTab(A, false)
	check("a line waiting on a tab in doubt goes to the main chat when the player chooses the main chat", waited
		and InMain(from) == 1 and FeedOn())
	advance(12)
	check("and the look that was due settles nothing", FeedOn() and SaidClosed(from) == 0 and InMain(from) == 1 and Lines() == lines)
	-- With the main chat chosen, a closed tab matters to nobody: the next
	-- login leaves the feed on, its lines in the main chat.
	Restore()
	ClosePane()
	doubts = Counter("tabDoubt")
	from = Relogin()
	FeedLine()
	check("with the main chat chosen, a closed tab turns nothing off at the next login", FeedOn() and SaidClosed(from) == 0
		and InMain(from) == 1 and Counter("tabDoubt") == doubts)
	Restore()
	TickTab(A, true)

	-- Ticked again while a line waits on a tab that is back: the line lands
	-- at once. The look that was due for that doubt is not the next one's:
	-- a tab closed five seconds later is settled ten seconds after its own
	-- first look, not five.
	lines = Lines()
	Vanish()
	FeedLine()
	Restore()
	A.ns.Killfeed.Enable()
	check("ticked while a line waits on a tab that is back, the line lands at once", Lines() == lines + 2
		and Has(pane.lines[Lines()] or "", "Zaljin Darkspear"))
	advance(4)
	from = #A.chat
	ClosePane()
	FeedLine()
	advance(5)
	check("the look of a doubt that was lifted settles nothing for the next one", FeedOn() and SaidClosed(from) == 0)
	advance(5)
	check("which its own look settles, ten seconds after its first", not FeedOn() and SaidClosed(from) == 1)

	-- The tab renamed while another one carries the feed's name: the lines
	-- go to that one at once.
	NewTab()
	FeedLine()
	pane.name = "Old"
	A.asPlayer(A.env.FCF_OpenNewWindow, L.KILLFEED_TAB, true)
	local second = FeedWindow(A)
	from, doubts = #A.chat, Counter("tabDoubt")
	FeedLine()
	check("renamed while another tab carries the feed's name: the lines go to that one at once", second ~= nil and second ~= pane
		and #second.lines == 1 and Counter("tabDoubt") == doubts and InMain(from) == 0)

	-- The feed wants its tab and this character has none: 25 seconds after
	-- login, and each time the board opens, the main chat says how to make
	-- it. Not sooner, not with the tab there, not with the feed off or the
	-- main chat chosen. The game runs the board's OnShow as it opens.
	-- Each login builds the board anew, on its first opening.
	local function OpenBoard()
		if not A.env.KilledBySavagesFrame then A.slash("") end
		local board = A.env.KilledBySavagesFrame
		board.scripts.OnShow(board)
	end
	local function SaidHowTo(since) return CountSince(A, since, howTo) end
	local reminded = Counter("reminded")
	from = Relogin()
	OpenBoard()
	check("with the tab there, no reminder at login nor when the board opens", FeedOn() and SaidHowTo(from) == 0
		and Counter("reminded") == reminded, Counter("reminded") - reminded)
	-- A character that never had the tab, the feed on.
	A.ns.Killfeed.Disable()
	ClosePane()
	A.asPlayer(A.env.FCF_Close, second.frame)
	A.db().settings.killfeed, A.db().settings.killfeedTab = true, true
	A.logout()
	A.windows = {}
	A.saved.characters[A.guid].feedTabUsed = nil
	A.login()
	from = #A.chat
	advance(24)
	local early = SaidHowTo(from)
	advance(2)
	check("no tab: 25 seconds after login, the main chat says how to make it, not sooner", early == 0
		and SaidHowTo(from) == 1 and Counter("reminded") == reminded + 1, early .. " " .. SaidHowTo(from))
	FeedLine()
	check("and the line that finds no tab is not shown, nor the reminder said again", InMain(from) == 0
		and SaidHowTo(from) == 1)
	OpenBoard()
	OpenBoard()
	check("each opening of the board says it again", SaidHowTo(from) == 3 and Counter("reminded") == reminded + 3)
	TickTab(A, false)
	from = #A.chat
	OpenBoard()
	FeedLine()
	check("with the main chat chosen, no reminder, and the lines go there", SaidHowTo(from) == 0 and InMain(from) == 1)
	TickTab(A, true)
	A.ns.Killfeed.Disable()
	from = #A.chat
	OpenBoard()
	check("with the feed off, no reminder", SaidHowTo(from) == 0)
	-- The player makes the tab: no reminder any more, the lines land there.
	A.db().settings.killfeed = true
	A.asPlayer(A.env.FCF_OpenNewWindow, L.KILLFEED_TAB, true)
	pane = FeedWindow(A)
	second = pane
	from = #A.chat
	OpenBoard()
	FeedLine()
	check("once the player made the tab, no reminder, and the lines land in it", SaidHowTo(from) == 0 and InMain(from) == 0
		and Lines() == 1, Lines())

	-- The feed is left as it was found: off, its tabs closed by the player.
	A.ns.Killfeed.Disable()
	ClosePane()
	A.asPlayer(A.env.FCF_Close, second.frame)
end

-- Through all of it the addon opened, closed and selected no chat window,
-- and no file of it calls the game's code that does: run from an addon,
-- that code taints the chat edit box for the rest of the session (in game,
-- /invite was refused and group chat failed on a secret value).
check("the addon never opens, closes or selects a chat window by itself", (A.addonChatWrites or 0) == 0,
	table.concat(A.addonChatWriteNames or {}, ", "))
check("no addon file calls the game's chat window functions that write", (function()
	local offenders = {}
	for tocLine in io.lines("addon/KilledBySavages/KilledBySavages.toc") do
		local file = tocLine:match("^([%w_\\/%.%-]+%.lua)%s*$")
		if file then
			local handle = assert(io.open("addon/KilledBySavages/" .. file:gsub("\\", "/"), "rb"))
			local code = handle:read("*a")
			handle:close()
			code = code:gsub("%-%-%[%[.-%]%]", ""):gsub("%-%-[^\n]*", "")
			for _, name in ipairs({ "FCF_OpenNewWindow", "FCF_Close", "FCFDock_SelectWindow", "FCF_SelectDockFrame",
				"FCF_DockFrame", "SetLastActiveWindow" }) do
				-- One exception: the kill feed opens its tab when the player asks
				-- for it, in the function that reloads the interface right after.
				local _, uses = code:gsub(name, "")
				local allowed = (name == "FCF_OpenNewWindow" and file:gsub("\\", "/") == "UI/Killfeed.lua") and 2 or 0
				if uses > allowed then offenders[#offenders + 1] = file .. ": " .. name end
			end
		end
	end
	return #offenders == 0, table.concat(offenders, ", ")
end)())

-- Same reason for the game's Settings panel: HideUIPanel run by an addon
-- taints the panel manager, so the options close it only when it is open.
local panelHides = 0
A.env.HideUIPanel = function() panelHides = panelHides + 1 end
A.env.SettingsPanel = { shown = false, IsShown = function(self) return self.shown end }
A.slash("options")
A.slash("")
local hidesWhileClosed = panelHides
A.env.SettingsPanel.shown = true
A.slash("options")
A.slash("")
check("the options leave the game's Settings panel alone unless it is open", hidesWhileClosed == 0 and panelHides == 1, panelHides)
A.env.HideUIPanel, A.env.SettingsPanel = nil, nil

--------------------------------------------------------------------------------
section("Newer versions")
--------------------------------------------------------------------------------

-- Hellos and profiles state the version. A member is told of a newer release
-- once per session, one who logs in on an older version is answered by one
-- who runs the newer, and a dev build is never announced. Every other client
-- here runs "0.1.0-test", which answers nothing. In a function of its own:
-- the main chunk is near Lua's limit of locals.
local function NewerVersions()
	local function Told(client, from, version)
		local needle = client.ns.L.UPDATE_AVAILABLE:format(version)
		local n = 0
		for index = from + 1, #client.chat do
			if client.chat[index]:find(needle, 1, true) then n = n + 1 end
		end
		return n
	end
	local function SentBy(from, client, kind)
		local n = 0
		for index = from + 1, #network.sent do
			local sent = network.sent[index]
			if sent.from == client.name and sent.channel == "GUILD" and sent.text:sub(1, 1) == kind then n = n + 1 end
		end
		return n
	end
	-- A new session on a version. The login hello goes out again only 10 min
	-- after the last one: the wait is lifted here.
	local function Session(client, version, between)
		if client.online then client.logout() end
		client.version = version
		local own = client.saved and client.saved.characters and client.saved.characters[client.guid]
		if own then own.lastHello = 0 end
		if between then between() end
		client.login()
		advance(130)
	end
	-- The copy of a guildmate's profile a client holds, made older.
	local function OlderCopy(client, of)
		local entry = client.saved.authors[of.guid]
		if entry and entry.profile then entry.profile.version = "0.1.15" end
	end

	Session(B, "0.1.15")
	Session(C, "0.1.15")
	local chatB, chatC = #B.chat, #C.chat
	Session(A, "0.1.16")
	check("a hello from a newer release tells the member once, in the chat", Told(B, chatB, "0.1.16") == 1
		and Told(C, chatC, "0.1.16") == 1, Told(B, chatB, "0.1.16"))
	A.ns.Sync.SendHello("recovery")
	advance(10)
	check("the same version again says nothing more this session", Told(B, chatB, "0.1.16") == 1)

	-- B logs in again on 0.1.15. Its copy of A's profile is made older, so
	-- only A's answer can tell it.
	chatB = #B.chat
	local netMark = #network.sent
	Session(B, "0.1.15", function() OlderCopy(B, A) end)
	check("a member who logs in on an older version gets one answer, from the member on the newer one",
		SentBy(netMark, A, "V") == 1 and SentSince(netMark, "GUILD", "V") == 1, SentSince(netMark, "GUILD", "V"))
	check("and is told once", Told(B, chatB, "0.1.16") == 1)

	-- Two members on the newer version: one answers, the other hears it and
	-- keeps quiet. Both answer only when they send within the time an
	-- answer takes to arrive, which costs one message.
	Session(C, "0.1.16")
	chatB, netMark = #B.chat, #network.sent
	local quiet = A.counter("sync.versionAnswerSuppressed") + C.counter("sync.versionAnswerSuppressed")
		+ A.counter("sync.skipped.V") + C.counter("sync.skipped.V")
	Session(B, "0.1.15", function() OlderCopy(B, A) OlderCopy(B, C) end)
	local answeredAt = {}
	for index = netMark + 1, #network.sent do
		local message = network.sent[index]
		if message.channel == "GUILD" and message.text:sub(1, 2) == "V^" then answeredAt[#answeredAt + 1] = message.at end
	end
	local hushed = A.counter("sync.versionAnswerSuppressed") + C.counter("sync.versionAnswerSuppressed")
		+ A.counter("sync.skipped.V") + C.counter("sync.skipped.V") == quiet + 1
	check("with two members on the newer version, one answers, or both when they send at once",
		(#answeredAt == 1 and hushed) or (#answeredAt == 2 and math.abs(answeredAt[1] - answeredAt[2]) < 0.1), #answeredAt)
	check("and the member is told once", Told(B, chatB, "0.1.16") == 1)

	-- Nobody on the newer version online: the profiles held tell it at login.
	A.ns.Sync.SendHello("recovery")
	advance(10)
	A.logout()
	C.logout()
	chatB, netMark = #B.chat, #network.sent
	Session(B, "0.1.15")
	check("alone among older versions, the profiles held tell it at login", Told(B, chatB, "0.1.16") == 1
		and SentSince(netMark, "GUILD", "V") == 0)

	-- A dev build: never announced, and it answers nobody.
	chatB = #B.chat
	Session(A, "0.1.17-dev")
	check("a dev build is never announced", Told(B, chatB, "0.1.17-dev") == 0 and Told(B, chatB, "0.1.17") == 0)
	chatB, netMark = #B.chat, #network.sent
	Session(B, "0.1.15")
	check("and answers nobody", SentBy(netMark, A, "V") == 0 and Told(B, chatB, "0.1.17") == 0)

	-- A dev build hears of a newer release like anyone, and a newer one
	-- still in the same session is told too.
	local chatA = #A.chat
	Session(C, "0.1.18")
	check("a dev build hears of a newer release", Told(A, chatA, "0.1.18") == 1)
	check("so does an older one", Told(B, chatB, "0.1.18") == 1)
	chatA = #A.chat
	Session(A, "0.1.19")
	check("a newer one again in the same session is told too", Told(B, chatB, "0.1.19") == 1 and Told(B, chatB, "0.1.18") == 1)
	check("the member on the newest version is never told", not ChatSince(A, chatA, A.ns.L.UPDATE_AVAILABLE:match("^(.-)%(")))

	-- Only plain digits: the field goes to the chat.
	local bad = B.counter("sync.versionBad")
	chatB = #B.chat
	C.ns.Sync.SendRaw("V^0.2.0|cffff0000 now", "GUILD")
	C.ns.Sync.SendRaw("V^0.2.0.1", "GUILD")
	advance(2)
	check("a version that is not plain digits is ignored", not ChatSince(B, chatB, "0.2.0") and B.counter("sync.versionBad") == bad + 2)

	-- A version from before 0.1.15 cannot tell its player: no answer.
	netMark = #network.sent
	Session(B, "0.1.14")
	check("no answer to a version too old to tell its player", SentSince(netMark, "GUILD", "V") == 0)

	-- /kbs status says it again.
	chatB = #B.chat
	B.slash("status")
	check("/kbs status names the newer version", Told(B, chatB, "0.1.19") == 1)
end
NewerVersions()

--------------------------------------------------------------------------------
section("Members online with the addon")
--------------------------------------------------------------------------------

-- The footer counts the members online with the addon: those the roster
-- shows online whose profile we hold or who spoke to us this session. The
-- hellos heard since our own login are not enough: members already online
-- never say hello again.
local function OnlineMembers()
	local function MembersWithProfile()
		local online, offline = 0, 0
		for _, client in ipairs(Mock.clients) do
			local author = A.db().authors[client.guid]
			if client ~= A and author and author.profile and A.ns.Identity.MemberByTail(A.ns.Util.Tail(client.guid)) then
				if client.online then online = online + 1 else offline = offline + 1 end
			end
		end
		return online, offline
	end
	if C.online then C.logout() end
	A.logout()
	A.login()
	advance(30)
	A.ns.Identity.UpdateRoster(true)
	local expectedOnline, knownOffline = MembersWithProfile()
	local countedOnline = A.ns.Sync.Status().peers
	check("after a login every member online with the addon counts, not only the hellos heard since, and nobody offline",
		countedOnline == expectedOnline and expectedOnline >= 2 and knownOffline >= 1,
		("%d counted, %d online, %d offline"):format(countedOnline, expectedOnline, knownOffline))

	-- A member whose profile we lack counts once a message of theirs came in.
	local bProfile = A.db().authors[B.guid].profile
	A.db().authors[B.guid].profile = nil
	B.ns.Sync.SendRaw("Z^here", "GUILD")
	advance(1)
	check("a member we only heard from counts too", B.online and A.ns.Sync.Status().peers == expectedOnline,
		A.ns.Sync.Status().peers)
	A.db().authors[B.guid].profile = bProfile

	-- Who is online comes from the roster: asked again when the board opens,
	-- and once a minute while it stays open.
	local rosterAsked = 0
	local guildInfo = A.env.C_GuildInfo
	local askRoster = guildInfo.GuildRoster
	guildInfo.GuildRoster = function(...)
		rosterAsked = rosterAsked + 1
		return askRoster(...)
	end
	A.slash("")
	local board = A.env.KilledBySavagesFrame
	local askedAtOpening = rosterAsked
	board:GetScript("OnUpdate")(board, 61)
	check("the board asks for the roster when it opens, and once a minute while open", askedAtOpening >= 1
		and rosterAsked == askedAtOpening + 1, ("%d at opening, %d after a minute"):format(askedAtOpening, rosterAsked))
	A.slash("")
	guildInfo.GuildRoster = askRoster
	C.login()
	advance(20)
end
OnlineMembers()

--------------------------------------------------------------------------------
section("Players on an older addon")
--------------------------------------------------------------------------------

-- The players whose addon is older than the newest release, by player and
-- judged by the character heard from last. A hello goes out at the login
-- after an update however recent the last one, a presence message now and
-- then tells the version to those who missed it, and an alt that logs in
-- with the new addon clears its player. The board says how many, the
-- number underlined with dots, and names them on hover. Here A runs
-- 0.1.19, B 0.1.14, C 0.1.18 and the others 0.1.0-test.
local function OutdatedAddons()
	local Sync, L = A.ns.Sync, A.ns.L
	local function NameOf(client)
		local author = A.db().authors[client.guid]
		return author and author.profile and author.profile.alias or client.name
	end
	local function Listed(name)
		for _, player in ipairs(Sync.Outdated().players) do
			if player.name == name then return player end
		end
		return nil
	end
	local function NewSession(client, version)
		client.logout()
		client.version = version
		client.login()
		advance(30)
	end
	A.ns.Identity.UpdateRoster(true)
	local listB, listC = Listed(NameOf(B)), Listed(NameOf(C))
	check("the players on an older addon than the newest release are listed with their version, not ourselves",
		Sync.Outdated().newest == "0.1.19" and listB and listB.version == "0.1.14" and listB.silent == true
		and listC and listC.version == "0.1.18" and not listC.silent and Listed(NameOf(A)) == nil,
		listB and listB.version)

	-- C updates and logs in again two minutes after its last hello.
	local skipped = C.counter("sync.helloSkipped")
	NewSession(C, "0.1.19")
	check("an update is said at the next login however recent the last hello, and its player drops off",
		Listed(NameOf(C)) == nil and C.counter("sync.helloSkipped") == skipped)

	-- D updated while A was away: A's copy still says the old version, until
	-- D's next presence message.
	NewSession(D, "0.1.19")
	A.db().authors[D.guid].profile.version = "0.1.0-test"
	local wasListed = Listed(NameOf(D)) ~= nil
	local presences = A.counter("sync.presenceReceived")
	advance(600)
	check("a presence message brings the version a member runs now", wasListed and Listed(NameOf(D)) == nil
		and A.counter("sync.presenceReceived") > presences and A.db().authors[D.guid].profile.version == "0.1.19")

	-- B's alt logs in with the new addon: B's player is up to date, whatever
	-- B itself was last heard on.
	local alt = NewClient({ name = "Bryn Ironvale", guid = Guid(30), class = "PRIEST", race = "Dwarf", guild = "Savages",
		lifetime = 5, battleTag = "Brenna#1188", rank = 5 })
	Mock.SetGuildRoster({ { guid = A.guid, rank = 0 }, { guid = B.guid, rank = 2 }, { guid = C.guid, rank = 4 }, { guid = Guid(5), rank = 3 },
		{ guid = D.guid, rank = 3 }, { guid = E.guid, rank = 3 }, { guid = F.guid, rank = 3 }, { guid = G.guid, rank = 3 }, { guid = H.guid, rank = 3 },
		{ guid = I.guid, rank = 3 }, { guid = J.guid, rank = 3 }, { guid = K.guid, rank = 3 }, { guid = Guid(13), rank = 5 }, { guid = Guid(14), rank = 5 },
		{ guid = Lc.guid, rank = 3 }, { guid = Mc.guid, rank = 3 }, { guid = alt.guid, rank = 5 } })
	RefreshRosters()
	-- One account plays one character at a time: B logs out, its alt in.
	B.logout()
	advance(5)
	alt.version = "0.1.19"
	alt.login()
	advance(30)
	A.ns.Identity.UpdateRoster(true)
	local stillBehind = false
	for _, player in ipairs(Sync.Outdated().players) do
		if player.version == "0.1.14" or player.name == "Bryn Ironvale" or player.name == NameOf(B) then stillBehind = true end
	end
	check("an alt that logs in with the new addon clears its player", not stillBehind)
	alt.logout()
	advance(5)
	B.version = "0.1.19"
	B.login()
	advance(30)

	-- E on 0.1.16: behind, but its addon tells it of the new one.
	if E.online then E.logout() end
	E.version = "0.1.16"
	E.login()
	advance(30)

	-- The board: how many, the number dotted, the names on hover.
	local behind = #Sync.Outdated().players
	A.slash("")
	local board = A.env.KilledBySavagesFrame
	board:GetScript("OnUpdate")(board, 1)
	local notice = board.outdated
	check("the board says how many players have an outdated addon", behind >= 1 and notice.shown
		and notice.count.text == tostring(behind) and notice.rest.text == (behind == 1 and L.OUTDATED_ONE or L.OUTDATED_MANY)
		and #notice.dots >= 1, notice.count.text)
	notice:GetScript("OnEnter")(notice)
	local tip = A.env.GameTooltip.tooltipLines or {}
	local namesOld = false
	for index = 2, #tip do
		if tip[index]:find("0.1.0-test", 1, true) then namesOld = true end
	end
	check("hovering it lists them with their version", tip[1] == L.OUTDATED_TITLE:format("0.1.19") and namesOld, tip[1])
	-- Those too old to be told are in orange, the whole line; the others not.
	local warnR, warnG, warnB = A.ns.Theme.Color("warn")
	local colors = A.env.GameTooltip.tooltipColors or {}
	local lineE, oldInOrange = nil, false
	for index = 2, #tip do
		if tip[index]:find(NameOf(E) .. " | ", 1, true) == 1 then lineE = index end
		local c = colors[index]
		if tip[index]:find("0.1.0-test", 1, true) and c and c[1] == warnR and c[2] == warnG and c[3] == warnB
			and c[4] == warnR and c[5] == warnG and c[6] == warnB then
			oldInOrange = true
		end
	end
	local colorE = lineE and colors[lineE]
	check("the players too old to be told are in orange, the whole line, the others not, and the note says what orange means",
		oldInOrange and colorE ~= nil and colorE[1] ~= warnR and colorE[4] ~= warnR and tip[#tip] == L.OUTDATED_SILENT,
		lineE and tip[lineE])
	-- The footer ticks every second; who is outdated is a pass over the
	-- whole roster, looked at again when something says it changed or once
	-- in a while.
	local real = Sync.Outdated
	local asked = 0
	A.ns.UI.Refresh()
	Sync.Outdated = function()
		asked = asked + 1
		return { newest = "0.1.19", players = {} }
	end
	board:GetScript("OnUpdate")(board, 1)
	check("the footer's tick alone does not go through the roster again", asked == 0 and board.outdated.shown == true, asked)
	Mock.advance(16)
	board:GetScript("OnUpdate")(board, 1)
	check("it does once in a while", asked >= 1, asked)
	check("with everyone up to date there is no notice", not board.outdated.shown)
	Sync.Outdated = real
	A.slash("")
end
OutdatedAddons()

--------------------------------------------------------------------------------
section("Our own addon behind, and the Discord link")
--------------------------------------------------------------------------------

-- The member whose addon is behind is told by a small dialog on the board,
-- the first time it opens in the session, with three answers: later (it
-- comes back next session), not for this release, never (the Options tab's
-- box turns the reminders back on). The two last also quiet the chat line.
-- The Options tab's version line names the newer release whatever was
-- answered, the minimap button only while the reminders hold. The footer
-- keeps counting the others. The Discord link sits in a box of the Options
-- tab that keeps its text and selects it, and /kbs discord opens it
-- selected. Here E runs 0.1.16, A, C and D the newest, 0.1.19.
local function OwnUpdateAndDiscord()
	local warnR, warnG, warnB = A.ns.Theme.Color("warn")
	local function IsWarn(color)
		return color ~= nil and color[1] == warnR and color[2] == warnG and color[3] == warnB
	end
	-- The line the minimap button's tooltip gives for a newer release, if any.
	local function MinimapLine(client, version)
		local object = client.env.LibStub("LibDataBroker-1.1"):GetDataObjectByName("KilledBySavages")
		local color
		object.OnTooltipShow({ AddLine = function(_, line, r, g, b)
			if line == client.ns.L.UPDATE_NOTICE:format(version) then color = { r, g, b } end
		end })
		return color
	end
	local function Press(button)
		button:GetScript("OnClick")(button)
	end
	local function NewSession()
		E.logout()
		E.login()
		advance(30)
	end
	local function NoDialog(shell)
		return shell.updateDialog == nil or not shell.updateDialog.shown
	end

	local L = E.ns.L
	check("the member behind knows of the newer release", E.ns.Sync.NewerVersion() == "0.1.19" and E.ns.Sync.Reminder() == "0.1.19",
		E.ns.Sync.NewerVersion())
	check("the chat line that told it names the command for the Discord link",
		ChatSince(E, 0, L.UPDATE_AVAILABLE:format("0.1.19")) and L.UPDATE_AVAILABLE:find("/kbs discord", 1, true) ~= nil)
	E.slash("")
	local board = E.env.KilledBySavagesFrame
	local dialog = board.updateDialog
	check("its board opens with a dialog: the version that is out, the one that runs", dialog ~= nil and dialog.shown
		and dialog.text.text == L.UPDATE_DIALOG_TEXT:format("0.1.19", "0.1.16") and dialog.version == "0.1.19",
		dialog and dialog.text.text)
	local behind = #E.ns.Sync.Outdated().players
	check("the footer keeps counting the others", behind >= 1 and board.outdated.shown and board.outdated.count.text == tostring(behind)
		and board.outdated.rest.text == (behind == 1 and L.OUTDATED_ONE or L.OUTDATED_MANY), board.outdated.rest.text)
	E.slash("options")
	local options = board.tabFrames.options
	check("the Options tab's version line names the newer one, in orange, and its box for the reminders is ticked",
		options.version.text == L.OPTIONS_VERSION_OUTDATED:format("0.1.16", "0.1.19") and IsWarn(options.version.color)
		and options.boxes[4].checked == true, options.version.text)
	check("so does the minimap button's tooltip", IsWarn(MinimapLine(E, "0.1.19")))

	-- Later: gone for the session, back at the next one with the chat line.
	Press(dialog.later)
	local closed = not dialog.shown
	E.slash("")
	E.slash("")
	check("\"Later\" closes it for the session and sets nothing aside", closed and not dialog.shown
		and E.db().settings.updateSkip == nil and E.db().settings.updates == true)
	E.slash("")
	local chatE = #E.chat
	NewSession()
	L = E.ns.L
	E.slash("")
	board = E.env.KilledBySavagesFrame
	dialog = board.updateDialog
	check("it comes back at the next session, with the chat line", dialog ~= nil and dialog.shown
		and CountSince(E, chatE, L.UPDATE_AVAILABLE:format("0.1.19")) == 1)

	-- Skip this version: no more of it, here, in the chat or on the minimap
	-- button; the Options tab and /kbs status still name it.
	Press(dialog.skip)
	check("\"Skip this version\" closes it and sets that release aside", not dialog.shown and E.db().settings.updateSkip == "0.1.19"
		and E.db().settings.updates == true and E.ns.Sync.Reminder() == nil and MinimapLine(E, "0.1.19") == nil)
	E.slash("")
	chatE = #E.chat
	NewSession()
	L = E.ns.L
	E.slash("options")
	board = E.env.KilledBySavagesFrame
	options = board.tabFrames.options
	check("a release set aside is no longer said: no chat line, no dialog, nothing on the minimap button",
		E.ns.Sync.NewerVersion() == "0.1.19" and CountSince(E, chatE, L.UPDATE_AVAILABLE:format("0.1.19")) == 0
		and NoDialog(board) and MinimapLine(E, "0.1.19") == nil)
	chatE = #E.chat
	E.slash("status")
	check("the Options tab's version line and /kbs status still name it",
		options.version.text == L.OPTIONS_VERSION_OUTDATED:format("0.1.16", "0.1.19") and IsWarn(options.version.color)
		and CountSince(E, chatE, L.UPDATE_AVAILABLE:format("0.1.19")) == 1, options.version.text)

	-- The release after the one set aside is announced, at once on an open
	-- board. The roster asked for at the opening comes in and refreshes the
	-- board: that is let through first, so that what follows is the newer
	-- release's doing alone.
	advance(15)
	chatE = #E.chat
	C.ns.Sync.SendRaw("V^0.1.20", "WHISPER", E.name)
	advance(1)
	dialog = board.updateDialog
	check("the release after the one set aside is announced, at once on an open board",
		CountSince(E, chatE, L.UPDATE_AVAILABLE:format("0.1.20")) == 1 and dialog ~= nil and dialog.shown
		and dialog.text.text == L.UPDATE_DIALOG_TEXT:format("0.1.20", "0.1.16") and IsWarn(MinimapLine(E, "0.1.20"))
		and options.version.text == L.OPTIONS_VERSION_OUTDATED:format("0.1.16", "0.1.20"), dialog and dialog.text.text)

	-- Never: the reminders are off, said in the chat with the way back.
	chatE = #E.chat
	Press(dialog.never)
	local gone = not dialog.shown
	advance(1)
	check("\"Never remind me\" closes it, turns the reminders off and says where they come back",
		gone and not dialog.shown and E.db().settings.updates == false and E.ns.Sync.Reminder() == nil
		and ChatSince(E, chatE, L.UPDATE_NEVER_DONE) and options.boxes[4].checked == false)
	E.slash("")
	chatE = #E.chat
	NewSession()
	L = E.ns.L
	E.slash("options")
	board = E.env.KilledBySavagesFrame
	options = board.tabFrames.options
	check("with the reminders off nothing is said: no chat line, no dialog, the box unticked",
		E.ns.Sync.NewerVersion() == "0.1.19" and CountSince(E, chatE, L.UPDATE_AVAILABLE:match("^(.-)%(")) == 0
		and NoDialog(board) and options.boxes[4].checked == false and MinimapLine(E, "0.1.19") == nil)

	-- The Options tab's box brings them back, the release set aside
	-- included; unticked while the dialog is up, it takes the dialog away.
	local reminders = options.boxes[4]
	reminders:SetChecked(true)
	Press(reminders)
	check("ticking the box again brings the reminders back, the release set aside included",
		E.db().settings.updates == true and E.db().settings.updateSkip == nil and E.ns.Sync.Reminder() == "0.1.19" and NoDialog(board))
	E.slash("")
	E.slash("options")
	dialog = board.updateDialog
	check("and the dialog is there at the next opening", dialog ~= nil and dialog.shown)
	reminders:SetChecked(false)
	Press(reminders)
	advance(1)
	check("unticking the box while the dialog is up takes it away", not dialog.shown and E.db().settings.updates == false)
	-- E as it was: reminders on, nothing set aside, a session of its own.
	E.ns.Sync.SetReminders(true)
	E.slash("")
	NewSession()

	-- D runs the newest release: nothing says to update.
	D.slash("options")
	local boardD = D.env.KilledBySavagesFrame
	local optionsD = boardD.tabFrames.options
	check("on the newest release nothing says to update: no dialog, a plain version line, the count of the others",
		D.ns.Sync.NewerVersion() == nil and boardD.updateDialog == nil
		and optionsD.version.text == D.ns.L.OPTIONS_VERSION:format("0.1.19") and not IsWarn(optionsD.version.color)
		and MinimapLine(D, "0.1.19") == nil and boardD.outdated.shown and boardD.outdated.count.text ~= "", optionsD.version.text)
	D.slash("")

	-- The Discord link: since 1.0.7 a box of the Bug / Suggestion panel,
	-- opened by the title bar's button left of the close button.
	local url = A.ns.DISCORD_URL
	A.slash("options")
	local boardA = A.env.KilledBySavagesFrame
	local panel = boardA.bugPanel
	local box = panel and panel.link
	check("the Bug / Suggestion panel holds the Discord link in a box, no longer the Options tab", type(url) == "string"
		and url:find("^https://discord%.gg/%w+$") ~= nil and box ~= nil and box.text == url and boardA.tabFrames.options.discord == nil
		and boardA.bugButton ~= nil, url)
	boardA.bugButton:GetScript("OnClick")(boardA.bugButton)
	local opened = panel:IsShown()
	boardA.bugButton:GetScript("OnClick")(boardA.bugButton)
	check("the button opens the panel, and a second click closes it", opened and not panel:IsShown())
	box.text = url .. "x"
	box:GetScript("OnTextChanged")(box, true)
	check("the box keeps the link whatever is typed in it, and selects it", box.text == url and box.highlight == true, box.text)
	-- A click in the box selects the link again when it has the keyboard,
	-- and does nothing when it has not (the click that gives it comes first).
	box.highlight = false
	box:GetScript("OnMouseUp")(box)
	local idle = box.highlight
	box:SetFocus()
	box.highlight = false
	box:GetScript("OnMouseUp")(box)
	check("a click in the box selects the link again", idle == false and box.highlight == true)
	box:ClearFocus()
	A.slash("")
	local chatA = #A.chat
	A.slash("discord")
	check("/kbs discord says the link in the chat and opens the board's Bug panel with it selected",
		ChatSince(A, chatA, A.ns.L.DISCORD_CHAT:format(url)) and boardA.shown == true and panel:IsShown()
		and box:HasFocus() and box.highlight == true)
	box:GetScript("OnEscapePressed")(box)
	check("Escape gives the keyboard back and closes the panel", not box:HasFocus() and box.highlight == false and not panel:IsShown())
	chatA = #A.chat
	A.slash("help")
	check("the help lists the command", ChatSince(A, chatA, A.ns.L.HELP_DISCORD))
	chatA = #A.chat
	A.slash("status")
	check("on the newest release /kbs status says nothing of an update",
		not ChatSince(A, chatA, A.ns.L.UPDATE_AVAILABLE:match("^(.-)%(")))
	A.slash("")
end
OwnUpdateAndDiscord()

--------------------------------------------------------------------------------
section("Search, filters and roles")
--------------------------------------------------------------------------------

-- A bar above the lists: a search box that finds a name from any part of
-- it, and on the characters a toggle per class, level bounds and a toggle
-- per role. The role is what each player says its character plays, chosen
-- in the Me tab and sent with the profile.
local function Click(button)
	button:GetScript("OnClick")(button)
end

local function SearchAndFilters()
	local ns, L = A.ns, A.ns.L
	check("a name folds to lower case, its accents and ligatures off", ns.Util.Fold("Søren MÉLINÉ d'Œil") == "soren meline d'oeil",
		ns.Util.Fold("Søren MÉLINÉ d'Œil"))

	-- The bar on its own.
	local changes = 0
	local bar = ns.Filters.New(A.env.CreateFrame("Frame"), { search = true, classes = true, levels = true, roles = true }, nil,
		function() changes = changes + 1 end)
	local rows = {
		{ name = "Søren Åsgard", class = "MAGE", level = 34, role = "H" },
		{ name = "Elda Méliné", class = "WARRIOR", level = 12, role = "T" },
		{ name = "Mira Sorel", class = "MAGE", level = 60 },
		{ name = "Tobin Ashe", class = "ROGUE" },
	}
	local function Kept()
		local names = {}
		for index, row in ipairs(bar:Apply(rows)) do names[index] = row.name end
		return table.concat(names, ",")
	end
	check("with nothing set every row shows and no clear button", bar:Apply(rows) == rows and not bar:Active() and bar.reset.shown == false)
	bar.searchBox:SetText("  SOR ")
	check("a part of a name finds it, whatever the case or the accents", Kept() == "Søren Åsgard,Mira Sorel" and changes == 1, Kept())
	bar.searchBox:SetText("meline")
	check("an accent left out still finds the name", Kept() == "Elda Méliné", Kept())
	bar.searchBox:SetText("")
	bar:SetClasses(rows)
	local function ClassButton(classFile)
		for _, button in ipairs(bar.classButtons) do
			if button.classFile == classFile and button.shown then return button end
		end
		return nil
	end
	check("the bar shows one icon per class on the list, by class name", #bar.classButtons == 3 and bar.classButtons[1].classFile == "WARRIOR"
		and bar.classButtons[2].classFile == "MAGE" and bar.classButtons[3].classFile == "ROGUE", bar.classButtons[1].classFile)
	Click(ClassButton("MAGE"))
	check("a class chosen keeps its characters only, marked under its icon", Kept() == "Søren Åsgard,Mira Sorel"
		and ClassButton("MAGE").mark.shown == true and ClassButton("ROGUE").mark.shown == false, Kept())
	Click(ClassButton("ROGUE"))
	check("several classes add up", Kept() == "Søren Åsgard,Mira Sorel,Tobin Ashe", Kept())
	bar.minBox:SetText("30")
	check("a level bound leaves out the lower levels and the levels unknown", Kept() == "Søren Åsgard,Mira Sorel", Kept())
	bar.maxBox:SetText("40")
	check("both bounds keep the levels between them", Kept() == "Søren Åsgard", Kept())
	bar.minBox:SetText("60")
	check("bounds typed the wrong way round are read the right way", Kept() == "Mira Sorel", Kept())
	Click(bar.reset)
	check("the clear button takes every filter off and empties the boxes", not bar:Active() and bar.minBox:GetText() == ""
		and bar.maxBox:GetText() == "" and bar.reset.shown == false and bar:Apply(rows) == rows)
	Click(bar.roleButtons.T)
	check("a role chosen keeps the characters of that role, not those without one, and lights its button",
		Kept() == "Elda Méliné" and bar.roleButtons.T.selected == true and bar.roleButtons.H.selected ~= true and bar.reset.shown == true, Kept())
	Click(bar.roleButtons.H)
	check("several roles add up", Kept() == "Søren Åsgard,Elda Méliné", Kept())
	Click(bar.roleButtons.T)
	Click(bar.roleButtons.H)
	Click(ClassButton("ROGUE"))
	bar:SetClasses({ rows[1], rows[2] })
	check("a class chosen that left the list is dropped rather than hiding everything", not bar:Active() and #bar:Apply(rows) == 4)

	-- The role in the profile: one more field at the end, where versions
	-- before 1.0.1 never look.
	local sample = { name = "Aldric Stormhand", class = "HUNTER", race = "Human", realm = "Ashbringer", playerKey = "5e7c1d90",
		alias = "Aldric", level = 60, baselineHK = 500, lifeHK = 512, version = "1.0.1", role = "H", main = false }
	local line = ns.Records.EncodeProfile(sample)
	check("a profile carries the role, then the player's main, a dash when it names none",
		line == "P1;Aldric Stormhand;HUNTER;Human;Ashbringer;5e7c1d90;Aldric;60;500;512;1.0.1;H;-", line)
	-- A profile from a version that says nothing of a main, passed on by a
	-- holder: it must not come out saying "no main".
	sample.main = nil
	local silent = ns.Records.EncodeProfile(sample)
	check("a profile that says nothing of a main still says nothing once passed on", silent:sub(-3) == ";H;"
		and ns.Records.DecodeProfile(silent).main == nil, silent)
	check("the main reads back as a tail, as none, or as unknown from a version that says nothing of it",
		ns.Records.DecodeProfile(line).main == false
		and ns.Records.DecodeProfile("P1;Aldric Stormhand;HUNTER;Human;Ashbringer;5e7c1d90;Aldric;60;500;512;1.0.3;H;1234-0000AB12").main == "1234-0000AB12"
		and ns.Records.DecodeProfile("P1;Aldric Stormhand;HUNTER;Human;Ashbringer;5e7c1d90;Aldric;60;500;512;1.0.1;H").main == nil
		and ns.Records.DecodeProfile("P1;Aldric Stormhand;HUNTER;Human;Ashbringer;5e7c1d90;Aldric;60;500;512;1.0.3;H;not a tail").main == nil)
	check("and reads it back, a profile without one or with something else giving none", ns.Records.DecodeProfile(line).role == "H"
		and ns.Records.DecodeProfile("P1;Aldric Stormhand;HUNTER;Human;Ashbringer;5e7c1d90;Aldric;60;500;512;1.0.0").role == nil
		and ns.Records.DecodeProfile("P1;Aldric Stormhand;HUNTER;Human;Ashbringer;5e7c1d90;Aldric;60;500;512;1.0.1;Boss").role == nil)

	-- A member chooses the role of its character in the Me tab.
	local alt
	for _, client in ipairs(Mock.clients) do
		if client.name == "Bryn Ironvale" then alt = client end
	end
	-- One account plays one character at a time.
	if B.online then
		B.logout()
		advance(5)
	end
	if not alt.online then
		alt.login()
		advance(30)
	end
	GainHK(alt)
	advance(10)
	alt.ns.UI.Show()
	alt.ns.UI.SelectTab("me")
	local meTab = alt.ns.UI.Frame().tabFrames.me
	-- The three roles close the row of each character, in the order T, H, D.
	local function RoleButton(role)
		local at = { T = 8, H = 9, D = 10 }
		for _, item in ipairs(Rows(meTab.view)) do
			if item.row.data and item.row.data.guid == alt.guid then return item.row.cells[at[role]].button end
		end
		return nil
	end
	local profilesBefore = SentSince(0, "GUILD", "P")
	Click(RoleButton("H"))
	advance(5)
	check("a role chosen in the Me tab is kept for the character, lit, and goes out with its profile at once",
		alt.ns.Identity.Role() == "H" and alt.db().characters[alt.guid].role == "H" and RoleButton("H").selected == true
		and RoleButton("T").selected ~= true and ns.Stats.AuthorInfo(alt.guid).role == "H"
		and SentSince(0, "GUILD", "P") > profilesBefore, tostring(ns.Stats.AuthorInfo(alt.guid).role))
	Click(RoleButton("H"))
	advance(5)
	check("the chosen role clicked again removes it, for the guild too",
		alt.ns.Identity.Role() == nil and RoleButton("H").selected ~= true and ns.Stats.AuthorInfo(alt.guid).role == nil)
	Click(RoleButton("T"))
	advance(5)
	alt.ns.UI.Hide()

	-- On A's board.
	ns.UI.Show()
	ns.UI.SetPeriod("all")
	ns.UI.SetBucket("all")
	local board = ns.UI.Frame()
	local function Data(view)
		local list = {}
		for index, row in ipairs(Rows(view)) do list[index] = row.row.data end
		return list
	end

	-- Characters: the role column and filter, the search by the player's name.
	ns.UI.SelectTab("characters")
	local characters = board.tabFrames.characters
	local everyone = #Data(characters.view)
	local altRow
	for _, data in ipairs(Data(characters.view)) do
		if data.guid == alt.guid then altRow = data end
	end
	check("the characters ranking says the role of those who chose one", everyone == #ns.Stats.Characters("all", "all") and altRow ~= nil
		and altRow.roleText == L.ROLE_TANK, altRow and altRow.roleText)
	Click(characters.filters.roleButtons.T)
	local tanks = Data(characters.view)
	check("the role filter keeps the characters of that role, and says how many of how many",
		#tanks == 1 and tanks[1].guid == alt.guid and characters.filters.count.shown == true
		and characters.filters.count.text == L.FILTER_COUNT:format(1, everyone), #tanks)
	Click(characters.filters.roleButtons.T)
	local player
	for _, row in ipairs(ns.Stats.Players("all", "all")) do
		for _, character in ipairs(row.characters) do
			if character.guid == alt.guid then player = row end
		end
	end
	local expected = {}
	for _, character in ipairs(player.characters) do
		for _, row in ipairs(ns.Stats.Characters("all", "all")) do
			if row.guid == character.guid then expected[row.guid] = true end
		end
	end
	characters.filters.searchBox:SetText(player.name:upper())
	local hits, others = 0, 0
	for _, data in ipairs(Data(characters.view)) do
		if expected[data.guid] then hits = hits + 1 else others = others + 1 end
	end
	check("a character is found by the name of its player: all of that player's characters show",
		hits == count(expected) and hits >= 2 and others == 0, ("%d of %d, %d others"):format(hits, count(expected), others))
	characters.filters.searchBox:SetText("zzzz")
	check("a search that finds nothing says so, not that nobody killed anyone",
		#Data(characters.view) == 0 and characters.view.empty.shown == true and characters.view.empty.text == L.EMPTY_FILTERED)
	Click(characters.filters.reset)
	check("cleared, the whole ranking is back with its usual empty text", #Data(characters.view) == everyone
		and characters.view.empty.text == L.EMPTY_PLAYERS and characters.filters.searchBox:GetText() == "")
	characters.filters.minBox:SetText("1")
	local levelled = 0
	for _, row in ipairs(ns.Stats.Characters("all", "all")) do
		if type(row.level) == "number" and row.level >= 1 then levelled = levelled + 1 end
	end
	check("the level filter goes by the roster's levels", #Data(characters.view) == levelled, #Data(characters.view))
	Click(characters.filters.reset)

	-- Players: found by the name of any character.
	ns.UI.SelectTab("players")
	local playerList = board.tabFrames.players
	local everyPlayer = ns.Stats.Players("all", "all")
	local target, fragment
	for _, row in ipairs(everyPlayer) do
		for _, character in ipairs(row.characters) do
			local part = ns.Util.Fold(character.name):sub(3, 8)
			if not target and not ns.Util.Fold(row.name):find(part, 1, true) then target, fragment = row, part end
		end
	end
	check("the players tab has a search box and nothing else to filter by", playerList.filters.searchBox ~= nil and playerList.filters.minBox == nil
		and playerList.filters.classStrip == nil and next(playerList.filters.roleButtons) == nil and target ~= nil)
	local matching = 0
	for _, row in ipairs(everyPlayer) do
		local hit = ns.Util.Fold(row.name):find(fragment, 1, true) ~= nil
		for _, character in ipairs(row.characters) do
			if ns.Util.Fold(character.name):find(fragment, 1, true) then hit = true end
		end
		if hit then matching = matching + 1 end
	end
	playerList.filters.searchBox:SetText(fragment:upper())
	local shownTarget = false
	for _, data in ipairs(Data(playerList.view)) do
		if data.key == target.key then shownTarget = true end
	end
	check("a player is found by a part of the name of one of its characters, with its numbers and its rank",
		shownTarget and #Data(playerList.view) == matching and matching < #everyPlayer and Data(playerList.view)[1].rank ~= nil
		and Data(playerList.view)[1].kd ~= nil, ("%s: %d shown, %d expected"):format(fragment, #Data(playerList.view), matching))
	Click(playerList.filters.reset)
	check("cleared, every player is back", #Data(playerList.view) == #everyPlayer)

	-- Hunt: one bar for both boards, name and class; none on the Me tab's.
	ns.UI.SelectTab("hunt")
	local hunt = board.tabFrames.hunt
	local victim = hunt.victimRows[1]
	hunt.filters.searchBox:SetText(ns.Util.Fold(victim.name):sub(1, 5):upper())
	local allMatch = #Data(hunt.victims) >= 1
	for _, data in ipairs(Data(hunt.victims)) do
		if not ns.Util.Fold(data.name):find(ns.Util.Fold(victim.name):sub(1, 5), 1, true) then allMatch = false end
	end
	for _, data in ipairs(Data(hunt.killers)) do
		if not ns.Util.Fold(data.name):find(ns.Util.Fold(victim.name):sub(1, 5), 1, true) then allMatch = false end
	end
	check("the hunt tab finds an enemy by name on both boards, by name and class only", allMatch and #Data(hunt.victims) < #hunt.victimRows
		and hunt.filters.classStrip ~= nil and hunt.filters.minBox == nil and next(hunt.filters.roleButtons) == nil,
		#Data(hunt.victims))
	Click(hunt.filters.reset)
	local withClass
	for _, row in ipairs(hunt.victimRows) do
		if not withClass and row.classFile then withClass = row.classFile end
	end
	local classButton
	for _, button in ipairs(hunt.filters.classButtons) do
		if button.classFile == withClass then classButton = button end
	end
	Click(classButton)
	local sameClass = #Data(hunt.victims) >= 1
	for _, data in ipairs(Data(hunt.victims)) do
		if data.classFile ~= withClass then sameClass = false end
	end
	for _, data in ipairs(Data(hunt.killers)) do
		if data.classFile ~= withClass then sameClass = false end
	end
	check("and keeps the enemies of a class on both boards", sameClass, withClass)
	Click(hunt.filters.reset)
	ns.UI.SelectTab("me")
	check("my own boards on the Me tab have no bar", board.tabFrames.me.boards.filters == nil and board.tabFrames.me.boards.victims ~= nil)
	ns.UI.Hide()
end
SearchAndFilters()

--------------------------------------------------------------------------------
section("Review fixes of 1.0.1")
--------------------------------------------------------------------------------

local function ReviewFixes()
	local ns = A.ns
	local alt
	for _, client in ipairs(Mock.clients) do
		if client.name == "Bryn Ironvale" then alt = client end
	end
	local function PlayerOf(guid)
		for _, row in ipairs(ns.Stats.Players("all", "all")) do
			for _, character in ipairs(row.characters) do
				if character.guid == guid then return row end
			end
		end
		return nil
	end

	-- A player's name is the one its characters stated last: an alt that
	-- has not logged in since still carries the old one.
	local authors = A.db().authors
	local main, other = authors[B.guid], authors[alt.guid]
	local keep = { main.profile.alias, main.lastHello, main.profileAt, other.profile.alias, other.lastHello, other.profileAt }
	local nowAt = Mock.Server()
	main.profile.alias, main.lastHello, main.profileAt = "Old Name", nowAt - 5000, nil
	other.profile.alias, other.lastHello, other.profileAt = "New Name", nowAt - 9000, nowAt - 60
	ns.Stats.Invalidate()
	local first = PlayerOf(B.guid).name
	main.lastHello, other.profileAt = nowAt - 30, nowAt - 60
	ns.Stats.Invalidate()
	local second = PlayerOf(B.guid).name
	other.profile.alias, other.profileAt = nil, nowAt - 10
	ns.Stats.Invalidate()
	local third = PlayerOf(B.guid).name
	check("a player shows under the name its characters stated last, whichever the roster lists first",
		first == "New Name" and second == "Old Name", first .. " / " .. second)
	check("a name taken off on the character heard last is off, whatever an alt still says",
		third ~= "Old Name" and third ~= "New Name", third)
	main.profile.alias, main.lastHello, main.profileAt, other.profile.alias, other.lastHello, other.profileAt = unpack(keep, 1, 6)
	local own = authors[A.guid].profile
	local ownAlias = own.alias
	own.alias = "Stale Name"
	ns.Stats.Invalidate()
	check("my own name is the one set here, whatever my stored profile says", PlayerOf(A.guid).name ~= "Stale Name", PlayerOf(A.guid).name)
	own.alias = ownAlias
	ns.Stats.Invalidate()

	-- A death older than the one before it in the journal (the probe's
	-- backfill) by the same killer is a death of its own, and the feed of
	-- a period is cut to its limit after the period is applied.
	local killer = { kkind = "p", ktail = "6938-00CC00DD", kname = "Vorga Blackmaw", kclass = "ROGUE", krace = "Orc", bucket = "w", mapID = 52 }
	local function Death(t)
		local entry = { type = "D", t = t }
		for key, value in pairs(killer) do entry[key] = value end
		return ns.Records.AppendOwn(entry)
	end
	local lastWeek = ns.Stats.WeekStart(ns.Stats.CurrentWeek()) - 3600
	Death(nowAt - 100)
	local older = Death(lastWeek)
	advance(5)
	local byKiller
	for _, row in ipairs(ns.Stats.Killers("all", "all", { guid = A.guid })) do
		if row.tail == "6938-00CC00DD" then byKiller = row end
	end
	check("a death older than the one before it by the same killer still counts",
		byKiller ~= nil and byKiller.count == 2 and not ns.Stats.AuthorAggregate(A.guid).repeats[older], byKiller and byKiller.count)
	local lastFeed = ns.Stats.Feed(1, "all", "last")
	check("the feed of last week is cut to its limit after the week is taken, not before",
		#ns.Stats.Feed(1, "all") == 1 and ns.Stats.Feed(1, "all")[1].t > lastWeek and #lastFeed == 1 and lastFeed[1].t == lastWeek, #lastFeed)

	-- The feed's time column sorts on the time itself and keeps its order.
	ns.UI.Show()
	ns.UI.SetPeriod("all")
	ns.UI.SetBucket("all")
	ns.UI.SelectTab("guild")
	local view = ns.UI.Frame().tabFrames.guild.view
	local function Ordered(descending)
		local previous
		for _, row in ipairs(Rows(view)) do
			local t = row.row.data.t
			if previous and ((descending and t > previous) or (not descending and t < previous)) then return false end
			previous = t
		end
		return #Rows(view) >= 2
	end
	local newestFirst = Ordered(true)
	Click(view.headers[1])
	local oldestFirst = Ordered(false)
	ns.UI.Refresh()
	check("the feed lists the newest first, its time column sorts on the time, and a refresh keeps the order chosen",
		newestFirst and oldestFirst and Ordered(false) and view.sortField == "t", tostring(view.sortField))
	Click(view.headers[1])
	ns.UI.Hide()

	-- A roster update inside the gap after a rebuild is read when the gap ends.
	ns.Identity.UpdateRoster(true)
	local at = ns.Identity.roster.at
	advance(2)
	A.fire("GUILD_ROSTER_UPDATE")
	local waiting = ns.Identity.roster.at == at and ns.Identity.roster.pending == true
	advance(10)
	check("a roster update that comes too soon after a rebuild is read once the gap is over",
		waiting and ns.Identity.roster.at > at and not ns.Identity.roster.pending, ns.Identity.roster.at - at)

	-- A page whose chunks the queue refuses is not counted as going out.
	-- The count is of every page A is sending: one it is serving a member
	-- at this moment would be in it, so whatever it serves goes out first.
	local idle, served = Mock.advanceUntil(function() return ns.Sync.State().outPages == 0 end, 300)
	check("before its queue is filled, A has no page going out", idle, ("%d still out after %d s"):format(ns.Sync.State().outPages, served))
	local sync = ns.Sync.State()
	local queued = #sync.queue
	for _ = 1, 400 do
		sync.queue[#sync.queue + 1] = { kind = "pad", text = "", channel = "GUILD", priority = 9 }
	end
	local full = A.counter("sync.queueFull")
	A.fire("CHAT_MSG_ADDON", "KBS", ("Q^%s^1"):format(ns.Identity.me.tail), "WHISPER", C.name)
	local refused = A.counter("sync.queueFull") - full
	for index = #sync.queue, 1, -1 do
		if sync.queue[index].kind == "pad" then table.remove(sync.queue, index) end
	end
	check("a page whose chunks the full queue refuses does not stay counted as going out",
		refused >= 1 and ns.Sync.State().outPages == 0 and #sync.queue == queued, ("%d refused, %d out"):format(refused, ns.Sync.State().outPages))

	-- A killing blow on a player of our own faction is no candidate for an HK.
	Mock.AddPlayer(Guid(45), { name = "Perrin Holt", class = "MAGE", race = "Human", faction = "Alliance" })
	local notEnemy = A.counter("detect.killNotEnemy")
	A.fire("PARTY_KILL", A.guid, Guid(45))
	GainHK(A)
	advance(5)
	check("a killing blow on a player of our own faction is not the victim of the HK that comes with it",
		A.counter("detect.killNotEnemy") == notEnemy + 1 and Last(A).type == "K" and Last(A).vname == nil, tostring(Last(A).vname))
end
ReviewFixes()

--------------------------------------------------------------------------------
section("A new week")
--------------------------------------------------------------------------------

-- The week's counts start again at the server's weekly reset. The board
-- says since when the week runs next to its number, each period's button
-- says its dates on hover, and an empty week in a guild that has a history
-- says that the counts started again and where the rest is.
local function NewWeek()
	local ns, L = A.ns, A.ns.L
	local db = A.db()
	local keep = db.weekAnchor
	local week = 7 * 86400
	-- The reset is this very second: everything recorded is last week's or older.
	local reset = Mock.Server()
	db.weekAnchor = reset
	ns.Stats.Invalidate()
	ns.UI.Show()
	ns.UI.SetBucket("all")
	ns.UI.SetPeriod("week")
	ns.UI.SelectTab("players")
	local board = ns.UI.Frame()
	local day = os.date("%A", reset)
	if L.DATE_WEEKDAY_LOWER == "1" then day = day:lower() end
	check("an instant reads as a weekday, a date and a time",
		ns.Theme.DayTime(reset) == L.DATE_DAY_TIME:format(day, os.date("%d/%m", reset), os.date("%H:%M", reset)), ns.Theme.DayTime(reset))
	-- The board shows a reset to the nearest minute: the client's count of
	-- seconds left lands a second short of the hour now and then.
	local function Minute(t) return math.floor((t + 30) / 60) * 60 end
	local began = ns.Theme.DayTime(Minute(reset))
	local newWeek = L.EMPTY_NEW_WEEK:format(began, L.PERIOD_LAST, L.PERIOD_ALL)
	db.weekAnchor = Minute(reset) + 3600 - 1
	check("a reset a second short of the hour reads as the hour", ns.UI.PeriodText("week") == L.PERIOD_SINCE:format(ns.Theme.DayTime(Minute(reset) + 3600 - 7 * 86400)),
		ns.UI.PeriodText("week"))
	db.weekAnchor = reset
	local list = board.tabFrames.players.view
	check("a week that just began is empty, and says when the counts started again and where the rest is",
		#Rows(list) == 0 and list.empty.shown == true and list.empty.text == newWeek, list.empty.text)
	check("the header says since when the week runs", board.band.since.text == L.PERIOD_SINCE:format(began), board.band.since.text)
	local said = true
	for _, key in ipairs({ "characters", "guild", "me" }) do
		ns.UI.SelectTab(key)
		if board.tabFrames[key].view.empty.text ~= newWeek then said = false end
	end
	ns.UI.SelectTab("hunt")
	local hunt = board.tabFrames.hunt
	check("every list says it: characters, guild feed, my characters, the hunting boards and my own",
		said and hunt.victims.empty.text == newWeek and hunt.killers.empty.text == newWeek
		and board.tabFrames.me.boards.victims.empty.text == newWeek and board.tabFrames.me.boards.killers.empty.text == newWeek)

	-- On hover of the period buttons.
	local function TipOf(button)
		button:GetScript("OnEnter")(button)
		local lines = A.env.GameTooltip.tooltipLines or {}
		return lines[1], lines[2]
	end
	local title, body = TipOf(board.band.periods.buttons[1])
	check("the week's button says on hover since when it runs and when it starts again",
		title == L.PERIOD_WEEK and body == L.PERIOD_WEEK_TIP:format(began, ns.Theme.DayTime(Minute(reset + week))), body)
	ns.UI.SelectTab("players")
	ns.UI.SetPeriod("last")
	title, body = TipOf(board.band.periods.buttons[2])
	check("last week holds what came before the reset, with its dates in the header and on hover",
		#Rows(list) >= 1 and board.band.since.text == L.PERIOD_RANGE:format(ns.Theme.Day(Minute(reset - week)), ns.Theme.Day(Minute(reset)))
		and title == L.PERIOD_LAST and body == L.PERIOD_LAST_TIP:format(ns.Theme.DayTime(Minute(reset - week)), began),
		board.band.since.text)
	ns.UI.SetPeriod("all")
	title, body = TipOf(board.band.periods.buttons[3])
	check("all time has no dates", board.band.since.text == "" and title == L.PERIOD_ALL and body == L.PERIOD_ALL_TIP, board.band.since.text)

	-- A guild with nothing at all, or another period, keeps the plain words.
	local realGuild = ns.Stats.Guild
	ns.Stats.Guild = function() return { kills = 0, deaths = 0 } end
	local plain = ns.UI.EmptyText(L.EMPTY_PLAYERS, "week")
	ns.Stats.Guild = realGuild
	check("a guild with no history keeps the plain words, as does any other period",
		plain == L.EMPTY_PLAYERS and ns.UI.EmptyText(L.EMPTY_PLAYERS, "last") == L.EMPTY_PLAYERS
		and ns.UI.EmptyText(L.EMPTY_FEED, "week") == newWeek)
	db.weekAnchor = keep
	ns.Stats.Invalidate()
	ns.UI.SetPeriod("week")
	ns.UI.Hide()

	-- The count of a full bar: "2 of 4" when it fits between the last
	-- toggle and the clear button, else "2/4", else nothing, never a text
	-- that runs under a button.
	local bar = ns.Filters.New(A.env.CreateFrame("Frame"), { search = true, classes = true, levels = true, roles = true }, nil, nil)
	bar.searchBox:SetText("a")
	bar:SetCount(2, 4)
	local unmeasured = bar.count.text
	bar.lastPart.GetRight = function() return 700 end
	bar.count.GetStringWidth = function(self) return #self.text * 6 end
	local forms = {}
	for _, left in ipairs({ 760, 740, 720 }) do
		bar.reset.GetLeft = function() return left end
		bar:SetCount(2, 4)
		forms[#forms + 1] = bar.count.text
	end
	check("the count shortens, then goes, when the room before the clear button runs out",
		unmeasured == L.FILTER_COUNT:format(2, 4) and forms[1] == L.FILTER_COUNT:format(2, 4)
		and forms[2] == L.FILTER_COUNT_SHORT:format(2, 4) and forms[3] == "" and bar.count.shown == true,
		table.concat(forms, " | "))
end
NewWeek()

--------------------------------------------------------------------------------
section("Guild ranks to give, mains, a role for every character")
--------------------------------------------------------------------------------

-- The kill feed's tab made on request: the one time the addon opens a chat
-- window, and the interface reloads in the same breath, since a chat window
-- opened by an addon leaves the chat marked as the addon's for the session.
local function FeedTabOnRequest()
	local L = A.ns.L
	if not A.online then
		A.login()
		advance(30)
	end
	A.ns.Killfeed.Enable()
	TickTab(A, false)
	A.slash("options")
	local options = A.ns.UI.Frame().tabFrames.options
	local restsInMainChat = options.createTab.shown == false
	options.boxes[3]:SetChecked(true)
	Click(options.boxes[3])
	check("the offer comes with the second box: none while the lines go to the main chat, one as soon as the tab is wanted",
		restsInMainChat and options.createTab.shown == true)
	check("the feed on with no tab of its name: the Options tab offers to make it", A.ns.Killfeed.NeedsTab() == true
		and options.createTab.shown == true and options.createTab.label.text == L.OPTIONS_KILLFEED_CREATE:format(L.KILLFEED_TAB))
	local writes, spoken = A.addonChatWrites or 0, #A.chat
	Click(options.createTab)
	local made = FeedWindow(A)
	check("its button opens the tab, empty of chat channels, and reloads the interface at once: the chat is not left marked",
		made ~= nil and #made.frame.messageTypeList == 0 and (A.addonChatWrites or 0) == writes + 1 and A.reloadAsked == 1
		and A.chatMarked == false and ChatSince(A, spoken, L.KILLFEED_CREATED:format(L.KILLFEED_TAB))
		and A.db().settings.killfeed == true and A.db().settings.killfeedTab == true, tostring(A.reloadAsked))
	-- The reload the client was asked for.
	A.logout()
	A.login()
	advance(130)
	made = FeedWindow(A)
	local lines = made and #made.lines or 0
	KillZaljin(A)
	A.slash("options")
	options = A.ns.UI.Frame().tabFrames.options
	check("after the reload the lines go to the tab, and the button is gone", made ~= nil and #made.lines == lines + 1
		and A.ns.Killfeed.NeedsTab() == false and options.createTab.shown == false)
	check("asked again with the tab there, nothing is opened and nothing reloads", A.ns.Killfeed.CreateTab() == true
		and (A.addonChatWrites or 0) == writes + 1 and A.reloadAsked == 1)
	-- No chat window to spare: said, nothing opened, nothing reloaded.
	A.asPlayer(A.env.FCF_Close, made.frame)
	local others = {}
	for _ = 1, 10 do
		local frame = A.asPlayer(A.env.FCF_OpenNewWindow, "Other", true)
		if not frame then break end
		others[#others + 1] = frame
	end
	A.ns.Killfeed.Enable()
	spoken = #A.chat
	check("with no chat window to spare it says so, opens nothing and reloads nothing", #others >= 1 and A.ns.Killfeed.CreateTab() == false
		and ChatSince(A, spoken, L.KILLFEED_NO_WINDOW:format(L.KILLFEED_TAB)) and A.reloadAsked == 1 and A.chatMarked ~= true
		and (A.addonChatWrites or 0) == writes + 1 and FeedWindow(A) == nil)
	-- A client with no way to reload: the tab is the player's to make.
	local reload = A.env.C_UI
	A.env.C_UI = nil
	for _, frame in ipairs(others) do A.asPlayer(A.env.FCF_Close, frame) end
	spoken = #A.chat
	check("with no way to reload the interface nothing is opened: the tab stays the player's to make", A.ns.Killfeed.CreateTab() == false
		and ChatSince(A, spoken, L.KILLFEED_CANNOT_CREATE:format(L.KILLFEED_TAB)) and (A.addonChatWrites or 0) == writes + 1
		and FeedWindow(A) == nil)
	A.env.C_UI = reload
	-- As the next section expects the feed: off.
	A.ns.Killfeed.Disable()
	A.slash("")
end
FeedTabOnRequest()

-- The kill feed says the level of the member, and of the enemy when the
-- member's client knew it: in the colour the game rated it with against
-- the member, or as the game's skull when the game hid it.
local function FeedLevels()
	local L = A.ns.L
	if not A.online then
		A.login()
		advance(130)
	end
	local function Said(needle)
		for index = #A.chat, 1, -1 do
			if A.chat[index]:find(needle, 1, true) then return A.chat[index] end
		end
		return ""
	end
	local function Kill(fields)
		A.state.lifetime = A.state.lifetime + 1
		local fresh = { type = "K", t = Mock.Server(), bucket = "w", how = "kb", vtail = zaljin, vname = "Zaljin Darkspear",
			vclass = "SHAMAN", vrace = "Troll", mapID = 1424, x = 0.4, y = 0.5, lifeHK = A.state.lifetime }
		for key, value in pairs(fields) do fresh[key] = value end
		A.ns.Records.AppendOwn(fresh)
		advance(1)
		return Said("Zaljin Darkspear")
	end
	-- The lines in the main chat, where they are read back.
	A.ns.Killfeed.SetTab(false)
	A.ns.Killfeed.Enable()
	local line = Kill({ vlevel = 31, vcon = "I" })
	check("a kill line says the member's level, and the enemy's in the colour the game rated it with",
		line:find("Aldric Stormhand|r (60) ", 1, true) ~= nil and line:find("Zaljin Darkspear|r (|cffff1a1a31|r) ", 1, true) ~= nil, line)
	-- The member comes first in every line: "killed" for a kill, "was killed
	-- by" for a death.
	local diedBy = L.KILLFEED_DEATH:match("^%%s (.-) %%s")
	check("a kill line does not read as a death", line:find(" " .. diedBy .. " ", 1, true) == nil
		and line:find(" " .. L.KILLFEED_KILL:match("^%%s (.-) %%s") .. " ", 1, true) ~= nil, line)
	line = Kill({ vlevel = 24 })
	check("a level the game did not rate stays plain", line:find("Zaljin Darkspear|r (24) ", 1, true) ~= nil, line)
	line = Kill({})
	check("an enemy whose level is not known gets none", line:find("Zaljin Darkspear|r %(%d+%-%d+%)") ~= nil, line)
	line = Kill({ vcon = "S" })
	check("a level the game hid is the locale's word for the skull on a client without its art",
		line:find("Zaljin Darkspear|r (" .. L.KILLFEED_SKULL .. ") ", 1, true) ~= nil, line)
	A.env.QuestDifficultyColors = { standard = { r = 0, g = 1, b = 0 } }
	line = Kill({ vlevel = 20, vcon = "E" })
	check("the colours are the client's own when it has them", line:find("Zaljin Darkspear|r (|cff00ff0020|r) ", 1, true) ~= nil, line)
	A.env.QuestDifficultyColors = nil
	A.ns.Records.AppendOwn({ type = "D", t = Mock.Server(), bucket = "w", ktail = gruk, kname = "Gruk Bonecrusher", kclass = "WARRIOR",
		krace = "Orc", kkind = "p", spell = "Frappe mortelle", mapID = 1424, x = 0.4, y = 0.5, lifeHK = A.state.lifetime, klevel = 45, kcon = "D" })
	advance(4)
	line = Said("Gruk Bonecrusher")
	check("a death line says the member's level, then the killer's in its colour", line:find("Aldric Stormhand|r (60) ", 1, true) ~= nil
		and line:find("Gruk Bonecrusher|r (|cffff804045|r) ", 1, true) ~= nil, line)
	-- The other shapes of a death line: no zone known, a killer with no
	-- score to give (a pet has no kills of its own on the board), neither.
	local function Death(fields)
		advance(12)
		local fresh = { type = "D", t = Mock.Server(), bucket = "w", kkind = "p", spell = "Frappe mortelle", lifeHK = A.state.lifetime }
		for key, value in pairs(fields) do fresh[key] = value end
		local lines = #A.chat
		A.ns.Records.AppendOwn(fresh)
		advance(1)
		return #A.chat == lines + 1 and A.chat[#A.chat] or ""
	end
	line = Death({ ktail = gruk, kname = "Gruk Bonecrusher", kclass = "WARRIOR", krace = "Orc" })
	check("a death with no zone known still reads as one, the score last", line:find("Aldric Stormhand|r (60) " .. diedBy .. " ", 1, true) ~= nil
		and line:find("Gruk Bonecrusher|r %(%d+%-%d+%)%.") ~= nil, line)
	line = Death({ kkind = "e", kname = "Schwarzesau", mapID = 1424, x = 0.4, y = 0.5 })
	check("a death by a pet has no score, and still reads as a death", line:find(" " .. diedBy .. " Schwarzesau (" .. L.TOOLTIP_PET .. ") ", 1, true) ~= nil
		and line:find("%(%d+%-%d+%)") == nil, line)
	line = Death({ kkind = "e", kname = "Schwarzesau" })
	check("a death with neither zone nor score too", line:find(" " .. diedBy .. " Schwarzesau (" .. L.TOOLTIP_PET .. ").", 1, true) ~= nil, line)
	-- A new session on a client that has the skull's art.
	A.logout()
	A.state.atlases = { ["UI-HUD-UnitFrame-Target-HighLevelTarget_Icon"] = true }
	A.login()
	advance(130)
	-- What the member's client records: the level it reads, and the game's
	-- own rating of the enemy against the member.
	local victim, killer = Mock.players[HORDE[2].guid], Mock.players[HORDE[1].guid]
	victim.level, victim.con = 33, 3
	A.state.target = HORDE[2].guid
	A.fire("PARTY_KILL", A.guid, HORDE[2].guid)
	A.fire("UNIT_DIED", HORDE[2].guid)
	GainHK(A)
	advance(5)
	local kept = Last(A)
	check("a kill records the victim's level and how the game rated it", kept.type == "K" and kept.vlevel == 33 and kept.vcon == "D",
		tostring(kept.vlevel) .. " " .. tostring(kept.vcon))
	-- As the game does it: the true level still in UnitLevel, -1 in the
	-- effective level the target frame shows.
	victim.level, victim.effective, victim.con = 42, -1, 4
	A.fire("PARTY_KILL", A.guid, HORDE[2].guid)
	A.fire("UNIT_DIED", HORDE[2].guid)
	GainHK(A)
	advance(5)
	kept = Last(A)
	check("a victim whose level the game hides is recorded as such, with no level", kept.type == "K" and kept.vlevel == nil
		and kept.vcon == "S", tostring(kept.vlevel) .. " " .. tostring(kept.vcon))
	victim.level, victim.effective, victim.con = 60, nil, nil
	killer.level, killer.con = 48, 4
	A.state.target = HORDE[1].guid
	A.state.recap = { {
		sourceName = "Gruk Bonecrusher", sourceGUID = HORDE[1].guid, sourceFlags = 0x548, destName = "Aldric Stormhand", destGUID = A.guid,
		spellName = "Frappe mortelle", spellId = 12294, amount = 1450, overkill = 120, hideCaster = false, timestamp = 12345.6,
		event = "SPELL_DAMAGE",
	} }
	A.state.recapReadyAt = Mock.Now()
	A.fire("PLAYER_DEAD")
	advance(6)
	kept = Last(A)
	check("a death records the killer's level and rating while the client still knows it as a unit", kept.type == "D"
		and kept.klevel == 48 and kept.kcon == "I", tostring(kept.klevel) .. " " .. tostring(kept.kcon))
	-- A killer far above the member: the game hides its level. Nothing is
	-- written in its place, and the line shows the skull.
	advance(12)
	killer.level, killer.effective, killer.con = 47, -1, 4
	-- A death of its own: its recap is a new one, with its own time.
	A.state.recap[1].timestamp = 12363.1
	A.state.recapReadyAt = Mock.Now()
	A.fire("PLAYER_DEAD")
	advance(6)
	kept = Last(A)
	local own = A.db().authors[A.guid]
	local stored = own.log[own.head] or ""
	line = Said("Gruk Bonecrusher")
	check("a killer whose level the game hides is recorded as such, with no level, and its line shows the skull",
		kept.type == "D" and kept.klevel == nil and kept.kcon == "S"
		and stored:match("^" .. ("[^;]*;"):rep(15) .. "([^;]*)") == "" and stored:match("^" .. ("[^;]*;"):rep(16) .. "([^;]*)") == "S"
		and kept.ksex == 2 and kept.kguild == "Blood Pact"
		and line:find("Gruk Bonecrusher|r (|A:UI-HUD-UnitFrame-Target-HighLevelTarget_Icon:14:14|a) ", 1, true) ~= nil, stored .. " / " .. line)
	A.state.target, A.state.recap = nil, nil
	killer.level, killer.effective, killer.con = 60, nil, nil

	line = Kill({ vcon = "S" })
	check("with the client's art, a hidden level is the skull the target frame shows",
		line:find("Zaljin Darkspear|r (|A:UI-HUD-UnitFrame-Target-HighLevelTarget_Icon:14:14|a) ", 1, true) ~= nil, line)

	-- On the wire: at the end of the record, where older versions never look.
	local wire = A.ns.Records.Encode({ type = "D", seq = 3, t = 1794009577, bucket = "w", ktail = "6938-00AA00BB", kname = "Vex", kkind = "p",
		lifeHK = 4, klevel = 37, kcon = "F" })
	local read = A.ns.Records.Decode(wire)
	check("a death carries the killer's level and rating at its end", wire:sub(-5) == ";37;F" and read.klevel == 37 and read.kcon == "F", wire)
	local odd = "K1;7;1794009143;w;kb;6938-00ABCDEF;Grol Ashtusk;WARRIOR;Orc;16;52;0.4321;0.6789;Savages;12;;Q"
	check("a level out of range or a rating this version does not know reads as none, and the record stays good",
		A.ns.Records.Decode("D1;3;1794009577;w;6938-00AA00BB;Vex;;;p;;;;;4;;99;Z").klevel == nil
		and A.ns.Records.Decode("D1;3;1794009577;w;6938-00AA00BB;Vex;;;p;;;;;4;;99;Z").kcon == nil
		and A.ns.Records.Decode(odd).vcon == nil and A.ns.Records.Validate(A.ns.Records.Decode(odd), 1794009200) == true)
	check("a record from before the levels reads as it did",
		A.ns.Records.Decode("K1;7;1794009143;w;kb;6938-00ABCDEF;Grol Ashtusk;WARRIOR;Orc;16;52;0.4321;0.6789;Savages;12;").vcon == nil
		and A.ns.Records.Decode("D1;8;1794009577;w;6938-00AA00BB;Vex;;;p;;;;;4;").klevel == nil)

	-- As the next section expects the feed: off, its tab wanted.
	A.ns.Killfeed.Disable()
	A.db().settings.killfeedTab = true
end
FeedLevels()

-- Example lines on request, /kbs preview: how the feed reads on this client,
-- from the code of the real lines. Nothing is recorded, nothing is sent, no
-- setting moves, and the feed's tab is only looked for.
local function FeedPreview()
	local L = A.ns.L
	local tag = "[" .. L.KILLFEED_PREVIEW_TAG .. "]"
	local diedBy = L.KILLFEED_DEATH:match("^%%s (.-) %%s")
	local killed = L.KILLFEED_KILL:match("^%%s (.-) %%s")
	local function Since(list, from)
		local out = {}
		for index = from + 1, #list do out[#out + 1] = list[index] end
		return out
	end
	local function Tagged(lines)
		local n = 0
		for _, line in ipairs(lines) do
			if line:find(tag, 1, true) then n = n + 1 end
		end
		return n
	end
	local function Has(lines, needle, pattern)
		for _, line in ipairs(lines) do
			if line:find(needle, 1, not pattern) then return line end
		end
		return nil
	end
	local head, kept = Held(A, A)
	local records, sent, from = #Journal(A), #network.sent, #A.chat
	local doubts, used = A.counter("killfeed.tabDoubt"), A.db().characters[A.guid].feedTabUsed
	A.slash("preview")
	local said = Since(A.chat, from)
	check("the preview says what it is, gives thirteen example lines, each marked as one, and says the feed itself is off",
		#said == 15 and said[1]:find(L.KILLFEED_PREVIEW, 1, true) ~= nil and Tagged(said) == 13
		and said[15]:find(L.KILLFEED_PREVIEW_OFF, 1, true) ~= nil, #said .. " lines, " .. Tagged(said) .. " marked")
	check("the examples show each colour of the game's ratings around the member's level, the skull, a plain level and none",
		Has(said, "Gruk Bonecrusher|r (|cff80808048|r) (1-0) ") ~= nil and Has(said, "Zaljin Darkspear|r (|cff40bf4055|r) ") ~= nil
		and Has(said, "Morga Ashfang|r (|cffffd10060|r) ") ~= nil and Has(said, "Durz Blackmaw|r (|cffff804060|r) ") ~= nil
		and Has(said, "Kessa Nightreed|r (|cffff1a1a60|r) ") ~= nil
		and Has(said, "Ulma Dreadhollow|r (|A:UI-HUD-UnitFrame-Target-HighLevelTarget_Icon:14:14|a) ") ~= nil
		and Has(said, "Hoggar Flintjaw|r (60) (3-0) ") ~= nil and Has(said, "Durz Blackmaw|r (|cffff804060|r) (1-2) ") ~= nil and Has(said, "Vex Marrowind|r %(%d+%-%d+%)", true) ~= nil,
		table.concat(said, " / "))
	local memberFirst, kills, deaths = true, 0, 0
	for index = 2, 14 do
		local line = said[index] or ""
		if not line:find("%]|r |cff%x%x%x%x%x%xAldric Stormhand|r %(60%) ") then memberFirst = false end
		if line:find(" " .. diedBy .. " ", 1, true) then
			deaths = deaths + 1
		elseif line:find(" " .. killed .. " ", 1, true) then
			kills = kills + 1
		end
	end
	check("the character played comes first in each, with its level: eight kills, four deaths, then a match", memberFirst
		and kills == 8 and deaths == 4 and (said[14] or ""):find(L.KILLFEED_N_KILLS:format(12), 1, true) ~= nil,
		kills .. " kills, " .. deaths .. " deaths")
	local zone = A.ns.Theme.ZoneName(A.ns.Util.Position().mapID)
	local pet = Has(said, "Snarl (" .. L.TOOLTIP_PET .. ")")
	check("the examples take place where the character stands, and the death by a pet has no score", zone ~= nil
		and (said[2] or ""):find(zone, 1, true) ~= nil and pet ~= nil and pet:find("%(%d+%-%d+%)") == nil, tostring(zone))
	local owned = Has(said, L.KILLFEED_PET_OF:format("|cffe6e6e6Durz Blackmaw|r (|cffff804060|r)"))
	check("a death by a pet whose owner is known names the owner, with its level, and has no score", owned ~= nil
		and owned:find("Grimfang", 1, true) == nil and owned:find("%(%d+%-%d+%)") == nil, table.concat(said, " / "))
	advance(3)
	local headNow, keptNow = Held(A, A)
	check("nothing is recorded, nothing is sent to the guild, no setting moves and the tab is not doubted",
		headNow == head and keptNow == kept and #Journal(A) == records and SentSince(sent, "GUILD", "R") == 0
		and A.db().settings.killfeed == false and A.db().settings.killfeedTab == true
		and A.counter("killfeed.tabDoubt") == doubts and A.db().characters[A.guid].feedTabUsed == used)

	-- With the feed's tab there and wanted, the examples go to it, and the
	-- main chat says so in one line.
	A.asPlayer(A.env.FCF_OpenNewWindow, L.KILLFEED_TAB, true)
	local pane = FeedWindow(A)
	local inPane = pane and #pane.lines or 0
	from = #A.chat
	A.ns.Killfeed.Preview()
	said = Since(A.chat, from)
	check("with the feed's tab there the examples go to it, the main chat says where, and the tab is not counted as used",
		pane ~= nil and #pane.lines == inPane + 15 and Tagged(Since(pane.lines, inPane)) == 13 and #said == 1
		and said[1]:find(L.KILLFEED_PREVIEW_IN_TAB:format(L.KILLFEED_TAB), 1, true) ~= nil
		and A.db().characters[A.guid].feedTabUsed == used, #said)

	-- The second box unticked: the main chat, tab or no tab. The feed on:
	-- no word about it being off.
	A.db().settings.killfeedTab, A.db().settings.killfeed = false, true
	inPane, from = #pane.lines, #A.chat
	A.ns.Killfeed.Preview()
	said = Since(A.chat, from)
	check("with the second box unticked the examples go to the main chat, and with the feed on nothing says it is off",
		#pane.lines == inPane and #said == 14 and Tagged(said) == 13 and Has(said, L.KILLFEED_PREVIEW_OFF) == nil, #said)
	A.db().settings.killfeedTab, A.db().settings.killfeed = true, false
	A.asPlayer(A.env.FCF_Close, pane.frame)

	from = #A.chat
	A.slash("help")
	check("the help lists the command", Has(Since(A.chat, from), L.HELP_PREVIEW) ~= nil)
end
FeedPreview()

-- The guild's first rank sets which rank a main needs, which rank alts
-- hold, and from which rank the members see who falls short. The ranks
-- here: Warlord 0 (A), Herald 1, Blade 2 (B), Scout 3 (D), Squire 4 (C),
-- Prey 5 (B's other character, on another game account).
local function RanksToGive()
	local L = A.ns.L
	local alt
	for _, client in ipairs(Mock.clients) do
		if client.name == "Bryn Ironvale" then alt = client end
	end
	-- One account plays one character at a time: B here, its alt after.
	local wasOnline = {}
	for _, client in ipairs({ A, B, D, alt }) do wasOnline[client] = client.online end
	if alt.online then
		alt.logout()
		advance(5)
	end
	for _, client in ipairs({ A, B, D }) do
		if not client.online then client.login() end
	end
	advance(60)
	-- A rank changes in the roster and for the character itself, as a
	-- promotion does in game.
	local function SetRank(guid, rank)
		local roster = Mock.GuildRoster()
		for _, entry in ipairs(roster) do
			if entry.guid == guid then entry.rank = rank end
		end
		Mock.SetGuildRoster(roster)
		for _, client in ipairs(Mock.clients) do
			if client.guid == guid then client.state.rank = rank end
		end
		RefreshRosters()
		advance(2)
	end
	local function Rule(client) return client.db().rules.Savages end
	local function Within(whole, needle) return tostring(whole):find(needle, 1, true) ~= nil end
	local function RowOf(view, wanted)
		for _, item in ipairs(Rows(view)) do
			if item.row.data and wanted(item.row.data) then return item.row end
		end
		return nil
	end
	local function Marks(tab)
		local marks = 0
		for _, item in ipairs(Rows(tab.view)) do
			if item.row.cells[1].mark.on then marks = marks + 1 end
		end
		return marks
	end
	local function PlayerKey(guid)
		return A.ns.Stats.AuthorInfo(guid).playerKey or ("char:" .. guid)
	end
	-- The player a character belongs to, as a client's players' list has it.
	local function PlayerRow(client, guid)
		for _, row in ipairs(client.ns.Stats.Players("all", "all", true)) do
			for _, character in ipairs(row.characters) do
				if character.guid == guid then return row end
			end
		end
		return {}
	end
	SetRank(D.guid, 3)

	-- Whose rule it is.
	A.slash("options")
	local board = A.ns.UI.Frame()
	B.slash("options")
	check("the first rank sets the rule: its Options tab has the button, another rank's has none",
		A.ns.Ranks.IsMaster() == true and B.ns.Ranks.IsMaster() == false and board.tabFrames.options.ranksButton.shown == true
		and B.ns.UI.Frame().tabFrames.options.ranksButton.shown == false)
	B.slash("")
	check("another rank can neither open the dialog nor set a rule", B.ns.UI.ShowRanksDialog() == false
		and B.ns.Ranks.Set(3, 4, 2) == false and Rule(B) == nil and Rule(A) == nil)
	check("with no rule nobody sees anything, the first rank included", A.ns.Ranks.CanSee() == false and #A.ns.Ranks.Issues() == 0)
	check("the first rank opens the dialog", A.ns.UI.ShowRanksDialog() == true)
	local dialog = A.ns.UI.RanksDialog()
	check("it names the guild's own first rank and offers its ranks: the lowest for a main and the officers' to see, until told otherwise",
		Within(dialog.intro.text, "Warlord") and dialog.expected:Value() == 5 and dialog.reroll:Value() == false
		and dialog.view:Value() == 2 and dialog.state.text == L.RANKS_STATE_NONE, dialog.intro.text)
	-- Each choice drops a list of the guild's ranks, the first rank first.
	local function Pick(picker, value)
		Click(picker.button)
		for position, option in ipairs(picker.options) do
			if option.value == value then Click(picker.rows[position]) end
		end
	end
	Click(dialog.expected.button)
	local listed = {}
	for position, row in ipairs(dialog.expected.rows) do
		if row.shown then listed[position] = row.label.text .. (row.selected and "*" or "") end
	end
	check("a click drops the guild's ranks under the choice, numbered from the first to the last, the one chosen lit",
		dialog.expected.list.shown == true and table.concat(listed, ", ") == "1. Warlord, 2. Herald, 3. Blade, 4. Scout, 5. Squire, 6. Prey*",
		table.concat(listed, ", "))
	Click(dialog.reroll.button)
	check("another list dropped folds the first, and offers not to look at alts before the ranks",
		dialog.expected.list.shown == false and dialog.reroll.list.shown == true
		and dialog.reroll.rows[1].label.text == L.RANKS_NONE and dialog.reroll.rows[2].label.text == "1. Warlord")
	Click(dialog.reroll.button)
	check("the choice clicked again folds its list", dialog.reroll.list.shown == false)
	Pick(dialog.expected, 3)
	check("the list folds as soon as a rank is clicked in it", dialog.expected.list.shown == false)
	Pick(dialog.reroll, 4)
	check("a rank clicked in the list is chosen, shown on the choice, and the list folds", dialog.expected:Value() == 3
		and dialog.expected.button.label.text == "4. Scout" and dialog.expected.list.shown == false
		and dialog.reroll:Value() == 4 and dialog.reroll.button.label.text == "5. Squire")
	local spoken = #A.chat
	Click(dialog.send)
	advance(5)
	check("sent, the rule is kept with the names of its ranks, and said in the chat", Rule(A) ~= nil and Rule(A).expected.index == 3
		and Rule(A).expected.name == "Scout" and Rule(A).reroll.index == 4 and Rule(A).reroll.name == "Squire"
		and Rule(A).view.index == 2 and ChatSince(A, spoken, L.RANKS_SENT) and Within(dialog.state.text, "Scout"), dialog.state.text)
	check("the guild gets it", Rule(B) ~= nil and Rule(B).expected.index == 3 and Rule(B).reroll.index == 4 and Rule(B).view.index == 2
		and Rule(D) ~= nil and Rule(D).at == Rule(A).at)
	Click(dialog.close)

	-- Only the roster's first rank is believed, and only on a newer rule.
	local refused = D.counter("ranks.notMaster")
	B.ns.Sync.Say("G", ("G^%d^5^Prey^-^^5^Prey"):format(Mock.Server() + 60))
	advance(5)
	check("a rule from another rank is refused", Rule(D).expected.index == 3 and Rule(A).expected.index == 3
		and D.counter("ranks.notMaster") == refused + 1)
	local kept = Rule(D).at
	A.ns.Sync.Say("G", ("G^%d^5^Prey^-^^5^Prey"):format(kept - 10))
	A.ns.Sync.Say("G", ("G^%d^5^Prey^-^^5^Prey"):format(Mock.Server() + 3600))
	advance(5)
	check("an older rule, or one dated far ahead, changes nothing", Rule(D).at == kept and Rule(D).expected.index == 3)

	-- Who sees.
	check("the first rank and the ranks from the one chosen see who falls short; a rank under it sees nothing",
		A.ns.Ranks.CanSee() == true and B.ns.Ranks.CanSee() == true and D.ns.Ranks.CanSee() == false
		and #D.ns.Ranks.Issues() == 0 and D.ns.Ranks.Issue(C.guid) == nil)

	-- No main named: a main by default (1.0.13), held to the expected rank,
	-- the player's other characters to the rank of alts. C plays one
	-- character, at the rank of alts: no main, as before 1.0.13.
	local issue = A.ns.Ranks.Issue(C.guid)
	check("no main named, every character at the rank of alts: no main, a player none of whose characters holds the expected rank falls short, a rank more",
		issue ~= nil and issue.kind == "nomain" and issue.have == "Squire" and issue.want == "Scout" and issue.down == false
		and issue.byDefault == nil and A.ns.Ranks.Line(issue) == L.RANKS_ISSUE_NOMAIN:format(issue.name, "Squire", "Scout"),
		issue and issue.kind)
	issue = A.ns.Ranks.Issue(alt.guid)
	check("no main named: its character at the expected rank is its main by default, fine; its other one an alt that must hold the rank of alts, a rank more",
		A.db().authors[alt.guid].profile ~= nil and A.ns.Ranks.Issue(B.guid) == nil and issue ~= nil and issue.kind == "reroll"
		and issue.have == "Prey" and issue.want == "Squire" and issue.down == false and issue.byDefault == "Brenna Ironvale"
		and A.ns.Ranks.Line(issue) == L.RANKS_ISSUE_REROLL_DEFAULT:format("Bryn Ironvale", "Prey", "Squire", "Brenna Ironvale")
		and PlayerRow(A, B.guid).mainGuid == B.guid and PlayerRow(A, B.guid).mainDeclared == false, issue and A.ns.Ranks.Line(issue))
	SetRank(B.guid, 5)
	SetRank(alt.guid, 4)
	issue = A.ns.Ranks.Issue(B.guid)
	check("no main named, none at the expected rank: the character at the rank of alts is left alone, the other is the main by default and falls short",
		A.ns.Ranks.Issue(alt.guid) == nil and issue ~= nil and issue.kind == "main" and issue.have == "Prey" and issue.want == "Scout"
		and issue.down == false and A.ns.Ranks.Line(issue) == L.RANKS_ISSUE_MAIN_DEFAULT:format("Brenna Ironvale", "Prey", "Scout")
		and PlayerRow(A, B.guid).mainGuid == B.guid, issue and A.ns.Ranks.Line(issue))
	SetRank(B.guid, 2)
	SetRank(alt.guid, 5)

	-- A main named: held to the expected rank, the others to the rank of alts.
	B.ns.Identity.SetMain(B.guid)
	advance(5)
	issue = A.ns.Ranks.Issue(alt.guid)
	check("a main named goes out with the profile, and the player's other character must hold the rank of alts, a rank more from under it",
		A.db().authors[B.guid].profile.main == A.ns.Util.Tail(B.guid) and A.ns.Ranks.Issue(B.guid) == nil
		and issue ~= nil and issue.kind == "reroll" and issue.have == "Prey" and issue.want == "Squire" and issue.down == false
		and A.ns.Ranks.Line(issue) == L.RANKS_ISSUE_REROLL:format(issue.name, "Prey", "Squire"), issue and issue.kind)
	SetRank(alt.guid, 4)
	check("given the rank of alts, it falls short no more", A.ns.Ranks.Issue(alt.guid) == nil)
	SetRank(alt.guid, 3)
	issue = A.ns.Ranks.Issue(alt.guid)
	check("an alt ranked above the rank of alts falls short too: the rank is the one named, a lower one", issue ~= nil and issue.kind == "reroll"
		and issue.have == "Scout" and issue.down == true)
	SetRank(alt.guid, 5)
	D.ns.Identity.SetMain(D.guid)
	advance(5)
	check("a main at the expected rank is fine", A.ns.Ranks.Issue(D.guid) == nil)
	SetRank(D.guid, 5)
	issue = A.ns.Ranks.Issue(D.guid)
	check("a main under the expected rank falls short, a rank more", issue ~= nil and issue.kind == "main" and issue.have == "Prey"
		and issue.want == "Scout" and issue.down == false
		and A.ns.Ranks.Line(issue) == L.RANKS_ISSUE_MAIN:format(issue.name, "Prey", "Scout"), issue and issue.kind)

	-- The main is the last word of a player's characters: its other
	-- character, on its own game account, names itself later.
	B.logout()
	advance(5)
	alt.login()
	advance(30)
	alt.ns.Identity.SetMain(alt.guid)
	advance(5)
	check("the main a player's characters named last is the one held to the expected rank, the one before it an alt now",
		(A.ns.Ranks.Issue(alt.guid) or {}).kind == "main" and (A.ns.Ranks.Issue(B.guid) or {}).kind == "reroll"
		and PlayerRow(A, B.guid).mainGuid == alt.guid and PlayerRow(A, B.guid).mainDeclared == true)
	alt.ns.Identity.SetMain(nil)
	advance(5)
	local lastWord = A.ns.Ranks.Issue(alt.guid)
	check("none named last, the player has its main by default again: the character at the expected rank, the other an alt",
		A.ns.Ranks.Issue(B.guid) == nil and lastWord ~= nil and lastWord.kind == "reroll" and lastWord.byDefault == "Brenna Ironvale"
		and PlayerRow(A, B.guid).mainDeclared == false and PlayerRow(A, B.guid).mainGuid == B.guid,
		lastWord and A.ns.Ranks.Line(lastWord))
	alt.logout()
	advance(5)
	B.login()
	advance(30)
	B.ns.Identity.SetMain(nil)
	B.ns.Identity.SetMain(B.guid)
	advance(5)

	-- On the board.
	GainHK(D)
	advance(10)
	A.ns.UI.SetPeriod("all")
	A.ns.UI.SetBucket("all")
	A.ns.UI.SelectTab("characters")
	local marked = RowOf(board.tabFrames.characters.view, function(data) return data.guid == D.guid end)
	local plain = RowOf(board.tabFrames.characters.view, function(data) return data.guid == A.guid end)
	check("on the characters' ranking a mark sits before the rank of a character that falls short, and nowhere else",
		marked ~= nil and marked.cells[1].mark.on == true and marked.cells[1].mark.shown == true
		and plain ~= nil and plain.cells[1].mark.on == false and plain.cells[1].mark.shown == false)
	local function TipHas(row, wanted)
		row:GetScript("OnEnter")(row)
		for _, line in ipairs(A.env.GameTooltip.tooltipLines or {}) do
			if line == wanted then return true end
		end
		return false
	end
	check("its tooltip says the rank it holds and the one expected", marked ~= nil and TipHas(marked, A.ns.Ranks.Line(issue))
		and plain ~= nil and not TipHas(plain, A.ns.Ranks.Line(issue)))
	A.ns.UI.SetPeriod("week")
	A.ns.UI.SelectTab("players")
	local playerList = board.tabFrames.players
	local rowsBefore = #Rows(playerList.view)
	check("the players' bar offers the ranks to give to who may see them", playerList.filters.ranksButton.shown == true
		and playerList.filters.ranks ~= true and Marks(playerList) >= 1, Marks(playerList))
	local flagged = RowOf(playerList.view, function(data) return data.key == PlayerKey(D.guid) end)
	check("a player's tooltip lists the ranks to give among its characters", flagged ~= nil and TipHas(flagged, L.RANKS_TOOLTIP)
		and TipHas(flagged, A.ns.Ranks.Line(issue)))
	-- The ranks to give (1.0.13): a list of their own, one line per
	-- character, whatever the period and the zone, and no filter.
	local function RankLines(list)
		local shownLines, everyIssue, chevrons, onList = Rows(list.ranksView), true, true, {}
		for _, item in ipairs(shownLines) do
			local data = item.row.data
			onList[data.guid] = true
			if A.ns.Ranks.Issue(data.guid) ~= data.issue then everyIssue = false end
			if not item.row.cells[1].mark.on or (item.row.cells[1].mark.down == true) ~= (data.issue.down == true) then chevrons = false end
		end
		for _, entry in ipairs(A.ns.Ranks.Issues()) do
			if not onList[entry.guid] then everyIssue = false end
		end
		return shownLines, everyIssue and chevrons
	end
	Click(playerList.filters.ranksButton)
	local issues = A.ns.Ranks.Issues()
	local rankLines, faithful = RankLines(playerList)
	check("its button opens the ranks to give: one line per character, its chevron each way, the ranking put away",
		#rankLines == #issues and #issues >= 3 and faithful and playerList.ranksView.panel.shown == true
		and playerList.view.panel.shown == false and playerList.filters.ranksButton.selected == true,
		#rankLines .. " lines, " .. #issues .. " to give, " .. rowsBefore .. " ranked")
	check("the list says how many, the button too; no clear button and no count for that button alone",
		playerList.ranksView.caption.text == L.RANKS_TITLE_MANY:format(#issues)
		and playerList.filters.ranksButton.label.text == L.FILTER_RANKS_COUNT:format(#issues)
		and playerList.filters.reset.shown ~= true and playerList.filters.count.shown ~= true, playerList.ranksView.caption.text)
	local band = board.band
	check("the period and the zone are greyed and deaf while it is open", band.periods.disabled == true and band.buckets.disabled == true
		and band.periods.buttons[1].enabled == false and band.buckets.buttons[3].enabled == false)
	Click(band.periods.buttons[3])
	check("a greyed period clicked changes nothing", A.ns.UI.State().period == "week" and #Rows(playerList.ranksView) == #issues,
		A.ns.UI.State().period)
	local order = {}
	for index, item in ipairs(rankLines) do order[index] = item.row.data.guid end
	local same = true
	for _, period in ipairs({ "all", "last", "week" }) do
		for _, bucket in ipairs({ "w", "b", "all" }) do
			A.ns.UI.SetPeriod(period)
			A.ns.UI.SetBucket(bucket)
			for index, item in ipairs(Rows(playerList.ranksView)) do
				if item.row.data.guid ~= order[index] then same = false end
			end
			if #Rows(playerList.ranksView) ~= #order then same = false end
		end
	end
	check("the same lines in the same order whatever the period and the zone", same)
	local line = RowOf(playerList.ranksView, function(data) return data.guid == D.guid end)
	check("a line's tooltip says the rank it holds and the one expected", line ~= nil and TipHas(line, A.ns.Ranks.Line(issue)))
	playerList.filters.searchBox:SetText(D.name:sub(1, 4):upper())
	local narrowed = Rows(playerList.ranksView)
	check("the search narrows it, with the count and the clear button for the search", #narrowed >= 1 and #narrowed < #issues
		and narrowed[1].row.data.guid == D.guid and playerList.filters.reset.shown == true
		and playerList.filters.count.text == L.FILTER_COUNT:format(#narrowed, #issues), #narrowed)
	Click(playerList.filters.reset)
	check("the clear button clears the search and leaves the list open", playerList.filters.ranks == true
		and #Rows(playerList.ranksView) == #issues and playerList.filters.reset.shown ~= true)
	Click(playerList.filters.ranksButton)
	check("the button again brings the ranking back, the period and the zone with it", #Rows(playerList.view) == rowsBefore
		and playerList.filters.ranks ~= true and playerList.view.panel.shown == true and playerList.ranksView.panel.shown == false
		and band.periods.disabled ~= true and band.buckets.disabled ~= true and band.periods.buttons[1].enabled ~= false,
		#Rows(playerList.view))

	-- The mark is a chevron (1.0.12), here in Classic: up for a rank more,
	-- turned down for an alt above the rank of alts; on a player's row down
	-- only when every rank to give there is a lower one.
	local function Chevron(row)
		local chevron = row and row.cells[1].mark
		if not (chevron and chevron.on and chevron.shown) then return "none" end
		if chevron.texturePath ~= A.ns.Look.ART.rankUp or chevron.width ~= 12 or chevron.height ~= 9 then return "square" end
		local coords = chevron.texCoord or {}
		if coords[1] == 0 and coords[2] == 1 and coords[3] == 0.125 and coords[4] == 0.875 then return "up" end
		if coords[1] == 0 and coords[2] == 1 and coords[3] == 0.875 and coords[4] == 0.125 then return "down" end
		return "coords " .. table.concat(coords, ",")
	end
	-- B, B's alt, D on the characters' list, then B's player on the players'.
	local function Ways()
		A.ns.UI.SelectTab("characters")
		local characters = board.tabFrames.characters.view
		local ways = {}
		for _, guid in ipairs({ B.guid, alt.guid, D.guid }) do
			ways[#ways + 1] = Chevron(RowOf(characters, function(data) return data.guid == guid end))
		end
		A.ns.UI.SelectTab("players")
		ways[#ways + 1] = Chevron(RowOf(playerList.view, function(data) return data.key == PlayerKey(B.guid) end))
		return table.concat(ways, " ")
	end
	local ways = Ways()
	check("Classic: the mark is the chevron, up for a rank more (B's alt under the rank of alts, D under the rank expected)",
		ways == "none up up up", ways)
	SetRank(alt.guid, 3)
	ways = Ways()
	check("Classic: an alt above the rank of alts has it down, and so has its player, with no other rank to give",
		ways == "none down up down", ways)
	SetRank(B.guid, 5)
	ways = Ways()
	check("Classic: a rank more and a rank less among a player's characters: up on its row, each its own way on theirs",
		ways == "up down up up", ways)
	local mixed = RowOf(playerList.view, function(data) return data.key == PlayerKey(B.guid) end)
	check("Classic: that row's tooltip says both", mixed ~= nil and TipHas(mixed, A.ns.Ranks.Line(A.ns.Ranks.Issue(B.guid)))
		and TipHas(mixed, A.ns.Ranks.Line(A.ns.Ranks.Issue(alt.guid))))
	SetRank(B.guid, 2)
	SetRank(alt.guid, 5)
	ways = Ways()
	check("Classic: ranks given back, the chevrons as before", ways == "none up up up", ways)

	-- Two members who run the addon with nothing to their name yet: no kill,
	-- no death, only the profile their first hello left with the guild. The
	-- one under the rank expected is on the board of who may see the ranks to
	-- give, in every period, in the world and in battlegrounds, after the
	-- ranking. The one at that rank has no row, and a viewer under the rank
	-- the marks show from sees neither. B holds that very rank.
	do
		local short, fine = Guid(43), Guid(44)
		local cast = {
			[short] = { name = "Tamsin Reedwater", class = "PRIEST", race = "Human", alias = "Willowmere" },
			[fine] = { name = "Oswin Harrowgate", class = "MAGE", race = "Gnome" },
		}
		local grown = Mock.GuildRoster()
		grown[#grown + 1] = { guid = short, rank = 5 }
		grown[#grown + 1] = { guid = fine, rank = 3 }
		for guid, facts in pairs(cast) do
			Mock.AddPlayer(guid, { name = facts.name, class = facts.class, race = facts.race, faction = "Alliance", guild = "Savages" })
		end
		Mock.SetGuildRoster(grown)
		RefreshRosters()
		for _, client in ipairs({ A, B }) do
			for guid, facts in pairs(cast) do
				local author = client.ns.Records.Author(guid)
				author.profile = { name = facts.name, class = facts.class, race = facts.race, playerKey = Mock.Fnv("KBS:" .. facts.name),
					alias = facts.alias, level = 12, baselineHK = 0, lifeHK = 0, main = false, version = client.ns.VERSION }
				author.profileVerified = true
			end
			client.ns.Stats.Invalidate()
		end
		B.ns.UI.Show()
		local theirBoard = B.ns.UI.Frame()
		local TABS, PERIODS, BUCKETS = { "characters", "players" }, { "week", "last", "all" }, { "w", "b", "all" }
		-- What a tab of B's board ranks for a period, with nobody added, or
		-- with everyone.
		local function Ranking(tabKey, period, bucket, everyone)
			if tabKey == "characters" then return B.ns.Stats.Characters(period, bucket or "all", everyone) end
			return B.ns.Stats.Players(period, bucket or "all", everyone)
		end
		-- The row of a character, or of its player, on a tab of B's board for
		-- a period, with its place on the list and the list.
		local function Row(tabKey, period, guid, bucket)
			B.ns.UI.SetBucket(bucket or "all")
			B.ns.UI.SetPeriod(period)
			B.ns.UI.SelectTab(tabKey)
			local list = Rows(theirBoard.tabFrames[tabKey].view)
			for place, item in ipairs(list) do
				local data = item.row.data
				local isIt = data.guid == guid
				for _, character in ipairs(data.characters or {}) do
					if character.guid == guid then isIt = true end
				end
				if isIt then return item.row, place, list end
			end
			return nil, nil, list
		end
		local function Tip(row)
			row:GetScript("OnEnter")(row)
			return table.concat(B.env.GameTooltip.tooltipLines or {}, "\n")
		end

		local lacks = B.ns.Ranks.Issue(short)
		local said = lacks and B.ns.Ranks.Line(lacks)
		check("a member with the addon and no kill or death yet, under the rank expected, falls short for who may see",
			B.ns.Identity.MyRankIndex() == Rule(B).view.index and B.ns.Ranks.CanSee() == true and B.db().authors[short].count == 0
			and lacks ~= nil and lacks.kind == "main" and lacks.have == "Prey" and lacks.want == "Scout"
			and said == L.RANKS_ISSUE_MAIN_DEFAULT:format("Tamsin Reedwater", "Prey", "Scout"), tostring(said))
		local everywhere, after, intact, named, alone, empty = true, true, true, true, true, true
		local seen = {}
		for _, tabKey in ipairs(TABS) do
			for _, period in ipairs(PERIODS) do
				for _, bucket in ipairs(BUCKETS) do
					local ranking = Ranking(tabKey, period, bucket)
					local row, place, list = Row(tabKey, period, short, bucket)
					seen[#seen + 1] = ("%s/%s/%s %s of %d, %d ranked"):format(tabKey, period, bucket, tostring(place), #list, #ranking)
					if not (row and row.data.kills == 0 and row.data.deaths == 0 and row.data.rankMark == true
						and row.cells[1].mark.on == true and row.cells[1].mark.shown == true) then
						everywhere = false
					end
					if not (row and place > #ranking and row.data.rank == place and row.cells[1].text.text == tostring(place)) then after = false end
					for index, ranked in ipairs(ranking) do
						local data = list[index] and list[index].row.data
						if not (data and data.rank == index and data.guid == ranked.guid and data.key == ranked.key
							and data.kills == ranked.kills and data.deaths == ranked.deaths) then
							intact = false
						end
					end
					-- The list made with everyone, which the rows added come
					-- from, keeps its own places.
					for index, ranked in ipairs(Ranking(tabKey, period, bucket, true)) do
						if ranked.rank ~= index then intact = false end
					end
					-- Every row added, whoever it is: others fall short too, with
					-- kills in another period or in the other bucket.
					for index = #ranking + 1, #list do
						local data = list[index].row.data
						if not (data.kills == 0 and data.deaths == 0 and data.rankMark == true and data.rank == index) then empty = false end
					end
					if not (row and said and Within(Tip(row), said)) then named = false end
					if Row(tabKey, period, fine, bucket) ~= nil then alone = false end
				end
			end
		end
		check("it has a row on the characters' and the players' lists in every period, world and battlegrounds, marked, with no kill and no death",
			everywhere, table.concat(seen, "; "))
		check("the ranking is what it is without it: its row comes after, numbered on from the last place", after and intact,
			table.concat(seen, "; "))
		check("every row added is marked and shows the period and the bucket chosen, where it has nothing", empty, table.concat(seen, "; "))
		check("its tooltip says the rank it holds and the one expected, on both lists", named and Within(Tip(Row("players", "week", short)), L.RANKS_TOOLTIP))
		check("a member at the rank expected, with the addon and nothing to its name either, has no row",
			alone and B.db().authors[fine].profile ~= nil and B.db().authors[fine].count == 0 and B.ns.Ranks.Issue(fine) == nil)
		local missing = {}
		for _, entry in ipairs(B.ns.Ranks.Issues()) do
			for _, tabKey in ipairs(TABS) do
				for _, period in ipairs(PERIODS) do
					for _, bucket in ipairs(BUCKETS) do
						if not Row(tabKey, period, entry.guid, bucket) then
							missing[#missing + 1] = ("%s on %s/%s/%s"):format(entry.name, tabKey, period, bucket)
						end
					end
				end
			end
		end
		check("every character that falls short has a row, and its player too, whatever the period, in the world or in battlegrounds",
			#B.ns.Ranks.Issues() >= 3 and #missing == 0, #B.ns.Ranks.Issues() .. " falling short, missing: " .. table.concat(missing, ", "))

		-- Found by its name or by the name its player chose, and kept by the
		-- ranks to give at the same place.
		local _, place = Row("characters", "week", short)
		local characterList = theirBoard.tabFrames.characters
		characterList.filters.searchBox:SetText("TAMSIN")
		local hits = Rows(characterList.view)
		local byName = #hits == 1 and hits[1].row.data.guid == short and hits[1].row.data.rank == place
		characterList.filters.searchBox:SetText("willowm")
		hits = Rows(characterList.view)
		check("the search finds it by its name, and by the name its player chose", byName and #hits == 1 and hits[1].row.data.guid == short
			and hits[1].row.data.player == "Willowmere", #hits)
		Click(characterList.filters.reset)
		-- A row is told from another by its character or its player, never
		-- by a name: two of one name each keep theirs.
		local stated = B.db().authors[short].profile
		local topCharacter, topPlayer = B.ns.Stats.Characters("all", "all")[1], B.ns.Stats.Players("all", "all")[1]
		stated.name, stated.alias = topCharacter.name, topPlayer.name
		B.ns.Stats.Invalidate()
		local twin = Row("characters", "all", short)
		local twinName = twin and twin.data.name
		local namesake = Row("players", "all", short)
		check("a character or a player that goes by the same name as another keeps a row of its own", twinName == topCharacter.name
			and namesake ~= nil and namesake.data.name == topPlayer.name and namesake.data.key ~= topPlayer.key,
			tostring(twinName) .. " / " .. tostring(namesake and namesake.data.name))
		stated.name, stated.alias = "Tamsin Reedwater", "Willowmere"
		B.ns.Stats.Invalidate()
		local row = Row("players", "last", short)
		local key = row and row.data.key
		local theirList = theirBoard.tabFrames.players
		-- The players that fall short, each once whatever the number of its
		-- characters that do.
		local function Waiting()
			local once = {}
			for _, entry in ipairs(B.ns.Ranks.Issues()) do
				once[B.ns.Stats.AuthorInfo(entry.guid).playerKey or ("char:" .. entry.guid)] = true
			end
			return count(once)
		end
		local waiting = Waiting()
		local lines = #B.ns.Ranks.Issues()
		local onButton = theirList.filters.ranksButton.label.text
		Click(theirList.filters.ranksButton)
		local still = RowOf(theirList.ranksView, function(data) return data.guid == short end)
		check("the ranks to give list it, with no kill, under the name its player chose", key ~= nil and still ~= nil
			and still.data.playerKey == key and still.data.player == "Willowmere" and theirList.filters.count.shown ~= true,
			tostring(still and still.data.player))
		check("their button says how many lines the ranks to give hold, before it is clicked: as many as the list shows", lines >= 2
			and onButton == L.FILTER_RANKS_COUNT:format(lines) and #Rows(theirList.ranksView) == lines
			and theirList.filters.ranksButton.label.text == onButton,
			("%s, %d lines, %d shown"):format(tostring(onButton), lines, #Rows(theirList.ranksView)))
		Click(theirList.filters.ranksButton)

		-- Under the rank the marks show from, then back at it.
		SetRank(B.guid, 3)
		local hidden, unchanged = true, true
		for _, tabKey in ipairs(TABS) do
			for _, period in ipairs(PERIODS) do
				for _, bucket in ipairs(BUCKETS) do
					local shortRow, _, list = Row(tabKey, period, short, bucket)
					if shortRow or Row(tabKey, period, fine, bucket) then hidden = false end
					if #list ~= #Ranking(tabKey, period, bucket) then unchanged = false end
				end
			end
		end
		check("under the rank the marks show from, the same member sees neither: its lists are the rankings and nothing more",
			B.ns.Ranks.CanSee() == false and B.db().authors[short].profile ~= nil and hidden and unchanged)
		check("and its button, hidden, counts nobody", theirList.filters.ranksButton.shown == false
			and theirList.filters.ranksButton.label.text == L.FILTER_RANKS, tostring(theirList.filters.ranksButton.label.text))
		SetRank(B.guid, 2)
		check("back at that rank, the rows are back, and the number on the button", B.ns.Ranks.CanSee() == true
			and Row("characters", "week", short) ~= nil and Row("players", "week", short) ~= nil
			and theirList.filters.ranksButton.label.text == L.FILTER_RANKS_COUNT:format(lines), tostring(theirList.filters.ranksButton.label.text))

		-- Given the rank expected, it has nothing left to be listed for.
		SetRank(short, 3)
		check("given the rank expected, it leaves the lists until it has something to show, and the button counts one line less",
			B.ns.Ranks.Issue(short) == nil and Row("characters", "all", short) == nil and Row("players", "all", short) == nil
			and Waiting() == waiting - 1 and #B.ns.Ranks.Issues() == lines - 1
			and theirList.filters.ranksButton.label.text == L.FILTER_RANKS_COUNT:format(lines - 1),
			tostring(theirList.filters.ranksButton.label.text))

		-- Two characters of one player, both under the rank expected: one
		-- marked row on the ranking, two lines on the button.
		B.db().authors[fine].profile.playerKey = B.db().authors[short].profile.playerKey
		SetRank(short, 5)
		SetRank(fine, 5)
		B.ns.Stats.Invalidate()
		Row("players", "all", short)
		check("two characters of one player that fall short: one marked row on the ranking, two lines on the button",
			B.ns.Ranks.Issue(short) ~= nil and B.ns.Ranks.Issue(fine) ~= nil and Waiting() == waiting and Marks(theirList) == waiting
			and #B.ns.Ranks.Issues() == lines + 1 and theirList.filters.ranksButton.label.text == L.FILTER_RANKS_COUNT:format(lines + 1),
			("%s, %d characters"):format(tostring(theirList.filters.ranksButton.label.text), #B.ns.Ranks.Issues()))

		-- The bar on its own: its name alone when nobody waits, and a button
		-- as wide as its text needs, never under the width of its name.
		local bar = B.ns.Filters.New(B.env.CreateFrame("Frame"), { ranks = true })
		local lone = bar.ranksButton
		local narrow = lone.width
		lone.label.GetStringWidth = function() return 140 end
		bar:SetRanksCount(12)
		local twelve, wide = lone.label.text, lone.width
		lone.label.GetStringWidth = function() return 50 end
		bar:SetRanksCount(0)
		check("with nobody waiting the button says its name alone, and it is as wide as its text needs",
			twelve == "Grades à donner (12)" and twelve == L.FILTER_RANKS_COUNT:format(12) and wide > 140
			and lone.label.text == L.FILTER_RANKS and lone.width == narrow
			and narrow < 140, ("%s, %s then %s"):format(tostring(twelve), tostring(wide), tostring(lone.width)))

		-- As the checks below expect the guild: without the two of them.
		local roster = Mock.GuildRoster()
		for position = #roster, 1, -1 do
			if cast[roster[position].guid] then table.remove(roster, position) end
		end
		Mock.SetGuildRoster(roster)
		for _, client in ipairs({ A, B }) do
			for guid in pairs(cast) do client.db().authors[guid] = nil end
		end
		RefreshRosters()
		A.ns.Stats.Invalidate()
		B.ns.Stats.Invalidate()
		B.ns.UI.Hide()
	end

	-- A member of the rank chosen, demoted, then promoted back: the right to
	-- see is read from the rank held now, each time.
	B.ns.UI.Show()
	B.ns.UI.SetPeriod("all")
	B.ns.UI.SelectTab("players")
	local theirs = B.ns.UI.Frame().tabFrames.players
	check("a member of the rank chosen sees the marks and the button", B.ns.Ranks.CanSee() == true and Marks(theirs) >= 1
		and theirs.filters.ranksButton.shown == true, Marks(theirs))
	Click(theirs.filters.ranksButton)
	SetRank(B.guid, 3)
	check("demoted under it, the member sees nothing of it: no mark, no button, no filter left on, nothing to list",
		B.ns.Ranks.CanSee() == false and Marks(theirs) == 0 and theirs.filters.ranksButton.shown == false
		and theirs.filters.ranks ~= true and #B.ns.Ranks.Issues() == 0 and B.ns.Ranks.Issue(D.guid) == nil
		and B.ns.Ranks.PlayerIssues(PlayerKey(D.guid)) == nil, Marks(theirs))
	B.logout()
	B.login()
	advance(30)
	RefreshRosters()
	B.ns.UI.Show()
	B.ns.UI.SetPeriod("all")
	B.ns.UI.SelectTab("players")
	theirs = B.ns.UI.Frame().tabFrames.players
	check("and still nothing after a reload", B.ns.Ranks.CanSee() == false and Marks(theirs) == 0
		and theirs.filters.ranksButton.shown == false and Rule(B) ~= nil)
	SetRank(B.guid, 2)
	check("promoted back, the member sees them again", B.ns.Ranks.CanSee() == true and Marks(theirs) >= 1
		and theirs.filters.ranksButton.shown == true, Marks(theirs))
	-- A change of rank on its way: the roster already says one rank while
	-- the client still says the other.
	B.state.rank = 3
	RefreshRosters()
	advance(2)
	check("while the roster and the client disagree on the rank, the lower one is believed", B.ns.Identity.MyRankIndex() == 3
		and B.ns.Ranks.CanSee() == false)
	B.state.rank = 2
	RefreshRosters()
	advance(2)
	check("agreed again, the member sees", B.ns.Ranks.CanSee() == true)
	B.ns.UI.Hide()

	-- A rank the rule names is renamed: the rule rests rather than point elsewhere.
	Mock.RANKS[4] = "Ranger"
	RefreshRosters()
	advance(2)
	local _, why = A.ns.Ranks.Rule()
	A.ns.UI.ShowRanksDialog()
	check("a rank of the rule renamed: the rule rests for everyone, and its dialog says why", A.ns.Ranks.Rule() == nil and why == "renamed"
		and A.ns.Ranks.CanSee() == false and #A.ns.Ranks.Issues() == 0 and B.ns.Ranks.CanSee() == false
		and dialog.state.text == L.RANKS_STATE_RENAMED, tostring(why))
	Mock.RANKS[4] = "Scout"
	RefreshRosters()
	advance(2)
	check("named as before, the rule is in force again", A.ns.Ranks.Rule() ~= nil and A.ns.Ranks.CanSee() == true and B.ns.Ranks.CanSee() == true)

	-- A member away when the rule changes gets it once back, even so soon
	-- after its last hello that the next one is not due: every login sends
	-- its inventory, and the first rank answers that too.
	D.ns.Sync.SendHello("recovery")
	advance(5)
	local skipped = D.counter("sync.helloSkipped")
	D.logout()
	advance(70)
	A.ns.Ranks.Set(3, 4, 1)
	advance(5)
	local newest = Rule(A).at
	check("a rule set again reaches the members online at once, and moves the right to see with it", Rule(B).at == newest
		and Rule(B).view.index == 1 and B.ns.Ranks.CanSee() == false and D.saved.rules.Savages.at < newest)
	D.login()
	advance(90)
	check("a member away then gets it once back, its hello skipped: the first rank says the rule again to who logs in",
		Rule(D).at == newest and Rule(D).view.index == 1 and D.counter("sync.helloSkipped") == skipped + 1,
		D.counter("sync.helloSkipped") - skipped)

	-- A member who just joined, with nothing to its name, gets the rule at
	-- its first hello.
	local newcomer = NewClient({ name = "Nell Quickstep", guid = Guid(42), class = "ROGUE", race = "Gnome", guild = "Savages",
		lifetime = 0, rank = 5 })
	local grown = Mock.GuildRoster()
	grown[#grown + 1] = { guid = newcomer.guid, rank = 5 }
	Mock.SetGuildRoster(grown)
	RefreshRosters()
	advance(70)
	newcomer.login()
	advance(100)
	check("a member who just joined gets the rule at its first hello", Rule(newcomer) ~= nil and Rule(newcomer).at == newest)
	-- That hello is all the first rank needs to see it on the board: under
	-- the rank expected, with no kill and no death to its name.
	do
		A.ns.UI.SetPeriod("week")
		A.ns.UI.SelectTab("characters")
		local row = RowOf(board.tabFrames.characters.view, function(data) return data.guid == newcomer.guid end)
		local lacks = A.ns.Ranks.Issue(newcomer.guid)
		local theirJournal = A.db().authors[newcomer.guid]
		check("from its first hello it is on the board of who may see the ranks to give: marked, with the rank expected",
			theirJournal ~= nil and theirJournal.count == 0 and theirJournal.profileVerified == true and lacks ~= nil and lacks.have == "Prey"
			and lacks.want == "Scout" and row ~= nil and row.data.kills == 0 and row.data.deaths == 0
			and row.cells[1].mark.on == true and TipHas(row, A.ns.Ranks.Line(lacks)), tostring(lacks and lacks.kind))
		A.ns.UI.SelectTab("players")
	end

	-- The first rank logs in after a member who missed a change: it says the
	-- rule again by itself.
	D.logout()
	advance(5)
	A.ns.Ranks.Set(3, 4, 2)
	advance(5)
	newest = Rule(A).at
	A.logout()
	advance(5)
	D.login()
	advance(60)
	check("with the first rank away, a member back holds the rule it had", Rule(D).at < newest)
	A.login()
	advance(60)
	check("the first rank says the rule again once logged in", Rule(D).at == newest and Rule(D).view.index == 2)
	A.ns.UI.Show()
	board = A.ns.UI.Frame()
	A.ns.UI.ShowRanksDialog()
	dialog = A.ns.UI.RanksDialog()

	-- Removed.
	A.ns.UI.ShowRanksDialog()
	spoken = #A.chat
	Click(dialog.remove)
	advance(5)
	check("removed by the first rank, the rule is gone for the guild, said in the chat", A.ns.Ranks.Rule() == nil and B.ns.Ranks.Rule() == nil
		and Rule(B).expected == nil and A.ns.Ranks.CanSee() == false and ChatSince(A, spoken, L.RANKS_REMOVED)
		and dialog.state.text == L.RANKS_STATE_NONE)

	-- The first rank handed over: the button and the dialog go with it.
	A.ns.UI.SelectTab("options")
	SetRank(A.guid, 1)
	check("a character that no longer holds the first rank loses the button and the dialog", A.ns.Ranks.IsMaster() == false
		and board.tabFrames.options.ranksButton.shown == false and dialog.shown == false and A.ns.Ranks.Set(3, 4, 2) == false
		and A.ns.UI.ShowRanksDialog() == false)
	SetRank(A.guid, 0)
	SetRank(D.guid, 3)

	-- A second character of A's game account, as its own login would have
	-- left it here and with the guild.
	local minor = Guid(41)
	Mock.AddPlayer(minor, { name = "Aldric Minor", class = "MAGE", race = "Human", faction = "Alliance", guild = "Savages" })
	local roster = Mock.GuildRoster()
	roster[#roster + 1] = { guid = minor, rank = 4 }
	Mock.SetGuildRoster(roster)
	RefreshRosters()
	A.db().characters[minor] = { createdAt = Mock.Server() }
	for _, client in ipairs({ A, B }) do
		local author = client.ns.Records.Author(minor)
		author.profile = { name = "Aldric Minor", class = "MAGE", race = "Human", playerKey = A.ns.Identity.me.playerKey, level = 12,
			version = "1.0.3" }
		author.profileVerified = true
	end
	A.db().authors[minor].own = true
	A.ns.Stats.Invalidate()
	B.ns.Stats.Invalidate()
	A.ns.UI.SetPeriod("week")
	A.ns.UI.SelectTab("me")
	local mineTab = board.tabFrames.me
	-- The buttons of a row: 6 my main, 7 its name, 8 to 10 the roles T, H, D.
	local function Cell(guid, at)
		local row = RowOf(mineTab.view, function(data) return data.guid == guid end)
		return row and row.cells[at].button
	end
	check("the Me tab lists every character of mine, with or without a kill in the period", Cell(A.guid, 6) ~= nil and Cell(minor, 6) ~= nil
		and RowOf(mineTab.view, function(data) return data.guid == minor end).data.kills == 0)
	local own, said = A.ns.Identity.Role(), A.counter("sync.out.C.Success")
	Click(Cell(minor, 8))
	advance(5)
	check("the role of another character of the account is set from here, lit on its row, and said to the guild in its place",
		A.db().characters[minor].role == "T" and A.ns.Identity.Role(minor) == "T" and Cell(minor, 8).selected == true
		and Cell(minor, 9).selected ~= true and A.ns.Identity.Role() == own and A.counter("sync.out.C.Success") == said + 1
		and B.db().authors[minor].profile.role == "T", tostring(B.db().authors[minor].profile.role))
	Click(Cell(minor, 8))
	advance(5)
	check("the chosen role clicked again removes it there too", A.db().characters[minor].role == nil
		and Cell(minor, 8).selected ~= true and B.db().authors[minor].profile.role == nil)
	local refusedRole = B.counter("sync.roleRefused")
	D.ns.Sync.Say("C", ("C^%s^H"):format(A.ns.Util.Tail(minor)))
	advance(5)
	check("a member cannot say the role of another player's character", B.db().authors[minor].profile.role == nil
		and B.counter("sync.roleRefused") == refusedRole + 1)
	B.ns.UI.Show()
	B.ns.UI.SelectTab("me")
	local bryn = RowOf(B.ns.UI.Frame().tabFrames.me.view, function(data) return data.guid == alt.guid end)
	local was = B.db().authors[alt.guid].profile.role
	if bryn then Click(bryn.cells[was == "H" and 8 or 9].button) end
	check("a character of mine on another game account keeps its own role: its buttons rest", bryn ~= nil
		and bryn.cells[9].button.resting == true and B.db().authors[alt.guid].profile.role == was and B.db().characters[alt.guid] == nil
		and B.ns.Identity.SetRole("H", alt.guid) == nil and B.db().characters[alt.guid] == nil)
	B.ns.UI.Hide()

	-- My main, named in the Me tab.
	local profiles = A.counter("sync.out.P.Success")
	Click(Cell(minor, 6))
	advance(5)
	check("a click names a character my main: kept for the account, lit, said to the guild with my profile",
		A.db().settings.main == minor and A.ns.Identity.Main() == minor and Cell(minor, 6).selected == true
		and Cell(minor, 6).label.text == L.ME_MAIN and Cell(A.guid, 6).selected ~= true and Cell(A.guid, 6).label.text == L.ME_MAIN_SET
		and A.counter("sync.out.P.Success") == profiles + 1 and B.db().authors[A.guid].profile.main == A.ns.Util.Tail(minor))
	-- An older word of the other character, dated after mine: for my own
	-- player the main is the one set here.
	A.db().authors[minor].profile.main = false
	A.db().authors[minor].profileAt = Mock.Server() + 30
	A.ns.Stats.Invalidate()
	A.ns.Ranks.Set(3, nil, 2)
	advance(5)
	check("for my own player the main is the one set here, whatever my other characters said last, and the rule holds it to its rank",
		(A.ns.Ranks.Issue(minor) or {}).kind == "main" and A.ns.Ranks.Issue(A.guid) == nil)
	A.ns.Ranks.Set(nil)
	advance(5)
	local alias = A.ns.Identity.Alias()
	A.ns.Identity.SetAlias("")
	advance(5)
	local function NameOfPlayer(client)
		for _, row in ipairs(client.ns.Stats.Players("all", "all", true)) do
			for _, character in ipairs(row.characters) do
				if character.guid == A.guid then return row.name, row.mainDeclared end
			end
		end
		return nil
	end
	local myName, declared = NameOfPlayer(A)
	local seen, seenDeclared = NameOfPlayer(B)
	check("with no display name chosen, a player goes by its main, here and for the guild", myName == "Aldric Minor" and declared == true
		and seen == "Aldric Minor" and seenDeclared == true, tostring(myName) .. " / " .. tostring(seen))
	Click(Cell(minor, 6))
	advance(5)
	myName, declared = NameOfPlayer(A)
	seen, seenDeclared = NameOfPlayer(B)
	check("the main clicked again names none: the player goes by its character with the most kills, as before",
		A.db().settings.main == nil and Cell(minor, 6).selected ~= true and B.db().authors[A.guid].profile.main == false
		and myName == "Aldric Stormhand" and declared == false and seen == "Aldric Stormhand" and seenDeclared == false,
		tostring(myName) .. " / " .. tostring(seen))
	A.ns.Identity.SetAlias(alias or "")
	advance(5)

	-- As the next sections expect the guild: the second character gone, and
	-- each account on the character it was playing.
	roster = Mock.GuildRoster()
	for position = #roster, 1, -1 do
		if roster[position].guid == minor then table.remove(roster, position) end
	end
	Mock.SetGuildRoster(roster)
	A.db().characters[minor], A.db().authors[minor], B.db().authors[minor] = nil, nil, nil
	RefreshRosters()
	A.ns.Stats.Invalidate()
	B.ns.Stats.Invalidate()
	A.ns.UI.SetPeriod("week")
	A.ns.UI.SelectTab("players")
	A.slash("")
	if not wasOnline[B] then
		B.logout()
		advance(5)
	end
	if wasOnline[alt] then
		alt.login()
		advance(30)
	end
	if not wasOnline[D] then D.logout() end
	newcomer.logout()
	roster = Mock.GuildRoster()
	for position = #roster, 1, -1 do
		if roster[position].guid == newcomer.guid then table.remove(roster, position) end
	end
	Mock.SetGuildRoster(roster)
	RefreshRosters()
	advance(5)
end
RanksToGive()

--------------------------------------------------------------------------------
section("The demo tour")
--------------------------------------------------------------------------------

-- demo/KBSDemo plays a scripted tour of the board for screen recordings. It
-- drives the board through its global frame and its widgets' own fields, so
-- it breaks when they change: it runs here, on a fake client, with the rest.
local function DemoTour()
	local client
	for _, candidate in ipairs(Mock.clients) do
		if candidate.name == "Bryn Ironvale" then client = candidate end
	end
	-- The tour needs two things of the board it plays on, that of B's alt.
	-- Its player's other character: scene 1 finds the player by an alt's
	-- name, scene 4 takes another display name. And an enemy on the hunting
	-- board for scene 5: A's kills name theirs. Both come with a journal
	-- that the sync brings from a holder, B's included: one account plays
	-- one character at a time. How far the alt's short sessions got with
	-- that depends on the seconds the sections above take, so the tour
	-- waits for the journals: a few minutes at most, a holder gives its
	-- pages one after the other.
	local function Holds(author)
		local entry = client.db().authors[author.guid]
		return entry ~= nil and entry.profile ~= nil and (entry.head or 0) > 0
	end
	local ready, waited = Mock.advanceUntil(function() return Holds(B) and Holds(A) end, 5 * 60)
	check("before the tour, its character holds the journal of its player's other character and one with named kills",
		ready, ("B %s, A %s after %d s"):format(tostring(Holds(B)), tostring(Holds(A)), waited))
	local chunk = assert(loadfile("demo/KBSDemo/KBSDemo.lua"))
	setfenv(chunk, client.env)
	chunk("KBSDemo", {})
	local function State()
		local settings = client.db().settings
		return ("alias=%s role=%s tab=%s period=%s bucket=%s"):format(tostring(settings.alias),
			tostring(client.db().characters[client.guid].role), tostring(settings.tab), tostring(settings.period or "week"),
			tostring(settings.bucket or "all"))
	end
	local function Has(trace, needle)
		for _, line in ipairs(trace) do
			if line:find(needle, 1, true) then return true end
		end
		return false
	end
	local function RowsSaid(trace, scene)
		for _, line in ipairs(trace) do
			local rows = line:match("^scene " .. scene .. ": (%d+) ")
			if rows then return tonumber(rows) end
		end
		return nil
	end
	-- Plays a command to its end and says what the tour traced, what went
	-- wrong, and the roles and display names the character went through.
	local function Play(command)
		client.env.SlashCmdList.KBSDEMO(command)
		local roles, names = {}, {}
		for _ = 1, 3200 do
			advance(0.1)
			roles[tostring(client.db().characters[client.guid].role)] = true
			names[tostring(client.db().settings.alias)] = true
			if Has((client.env.KBSDemoDB or {}).trace or {}, "stopped:") then break end
		end
		advance(3)
		local db = client.env.KBSDemoDB or {}
		return db.trace or {}, db.errors or {}, roles, names
	end
	local initial = State()
	local trace, errors, roles, names = Play("")
	local scenes = 0
	for index = 1, 6 do
		if Has(trace, "scene " .. index .. " starts") then scenes = scenes + 1 end
	end
	check("the demo tour plays its six scenes to the end without an error",
		scenes == 6 and #errors == 0 and Has(trace, "stopped: end"), errors[1] or table.concat(trace, " | "))
	check("it finds a player by one of its alts, narrows the ranking and finds an enemy, with no name written in it",
		(RowsSaid(trace, 1) or 0) >= 1 and RowsSaid(trace, 2) ~= nil and (RowsSaid(trace, 5) or 0) >= 1 and Has(trace, "scene 4: another name to take"),
		table.concat(trace, " | "))
	local idle = true
	local board = client.ns.UI.Frame()
	for _, key in ipairs({ "players", "characters", "hunt" }) do
		if board.tabFrames[key].filters:Active() then idle = false end
	end
	check("it goes through the roles and another display name, then leaves the character, the tab, the period and the bars as they were",
		count(roles) >= 3 and count(names) >= 2 and State() == initial and idle, State() .. " / " .. initial)
	trace, errors = Play("3")
	check("a scene can be played alone", Has(trace, "scene 3 starts") and not Has(trace, "scene 1 starts")
		and not Has(trace, "scene 4 starts") and #errors == 0 and State() == initial, errors[1] or table.concat(trace, " | "))
	trace, errors = Play("1 player=ZZZZ")
	check("the command can say what the search types, kept for the next time on this machine",
		RowsSaid(trace, 1) == 0 and client.env.KBSDemoDB.config.player == "zzzz" and #errors == 0, table.concat(trace, " | "))
	trace, errors = Play("1 player=")
	check("an empty text gives the choice back to the tour", (RowsSaid(trace, 1) or 0) >= 1 and client.env.KBSDemoDB.config.player == nil
		and #errors == 0 and State() == initial, table.concat(trace, " | "))
end
DemoTour()

--------------------------------------------------------------------------------
section("Kill feed: a tab in doubt")
--------------------------------------------------------------------------------

-- Run last: these checks log A out and in several times, and the sections
-- above were written against the course of events without them.
FeedTabDoubts()
-- The one chat window the addon opened in the whole run is the tab the
-- player asked it for, with the button of the Options tab.
check("through these too the addon opened, closed and selected no chat window", (A.addonChatWrites or 0) == 1
	and (A.addonChatWriteNames or {})[1] == "FCF_OpenNewWindow", table.concat(A.addonChatWriteNames or {}, ", "))

--------------------------------------------------------------------------------
section("Sync fixes of 1.0.3")
--------------------------------------------------------------------------------

-- Four things the sync did that its own comments said it did not: a member
-- with nothing to list logged in without a word, every hello was answered
-- like a newcomer's, a member asked one holder for every page at once, and
-- a member that came back stayed absent until its next hello. They are
-- played in a guild of its own, whose members hear nobody else: every
-- message counted here is theirs, whatever the other guild is doing. The
-- mock has one roster for everyone, so they are added to it.
local function SyncFixes()
	local guild = "Lantern Guard"
	local O = NewClient({ name = "Orin Blackwood", guid = Guid(51), class = "HUNTER", guild = guild, lifetime = 200, rank = 3 })
	local P = NewClient({ name = "Petra Winterfall", guid = Guid(52), class = "MAGE", guild = guild, lifetime = 90, rank = 3 })
	local N = NewClient({ name = "Nerys Calloway", guid = Guid(53), class = "PRIEST", guild = guild, lifetime = 0, rank = 4 })
	local Q = NewClient({ name = "Quill Ambermoor", guid = Guid(54), class = "WARRIOR", guild = guild, lifetime = 42, rank = 4 })
	local roster = Mock.GuildRoster()
	for _, client in ipairs({ O, P, N, Q }) do
		roster[#roster + 1] = { guid = client.guid, rank = client.state.rank }
	end
	Mock.SetGuildRoster(roster)
	-- The messages of a kind a member sent since a mark: to the guild, or
	-- to one member by whisper.
	local function Said(client, since, kind, target)
		local n = 0
		for index = since + 1, #network.sent do
			local sent = network.sent[index]
			if sent.from == client.name and sent.target == target and sent.text:sub(1, 2) == kind .. "^" then n = n + 1 end
		end
		return n
	end
	-- Whether a client holds an author's journal up to its head.
	local function Holds(client, author)
		return Held(client, author) == Held(author, author)
	end
	-- The journals of others in what a client's last session saved.
	local function Kept(client)
		local n = 0
		for guid, author in pairs(client.saved.authors or {}) do
			if guid ~= client.guid and (author.head or 0) > 0 then n = n + 1 end
		end
		return n
	end
	local function Kills(client, n)
		for index = 1, n do
			client.fire("UNIT_DIED", HORDE[index % #HORDE + 1].guid)
			GainHK(client)
			advance(5)
		end
	end

	-- Two members, each with a journal the other holds. Each then says the
	-- head of its journal: a hello goes out again only when the head moved
	-- since, so none of theirs is due while the rest plays.
	O.login()
	P.login()
	advance(20)
	Kills(O, 6)
	Kills(P, 3)
	O.ns.Sync.SendHello("recovery")
	P.ns.Sync.SendHello("recovery")
	advance(30)
	check("in a guild of their own, two members hold each other's journal",
		Held(O, O) == 6 and Held(P, P) == 3 and Holds(P, O) and Holds(O, P), ("%d and %d"):format(Held(P, O), Held(O, P)))
	local Otail, Ptail = O.ns.Identity.me.tail, P.ns.Identity.me.tail

	-- A hello that announces a journal is not a newcomer's: nobody answers
	-- it with the list of what they hold.
	local sinceHello = #network.sent
	O.ns.Sync.SendHello("recovery")
	advance(25)
	check("a hello that announces a journal is not answered with everything the others hold",
		Said(O, sinceHello, "H") == 1 and Said(P, sinceHello, "A") == 0, Said(P, sinceHello, "A"))

	-- A newcomer whose history is taken from the probe two seconds after
	-- its first hello: the hello that announces the imported journal comes
	-- while the holders still wait for an inventory, and leaves their
	-- answer due. Its counter cannot be read at login, as when logging in
	-- inside a battleground, so nothing is imported before that hello.
	Q.probe = ProbeOf(Q, "Quill Ambermoor-" .. Mock.REALM)
	Q.state.secretStats = true
	Q.login()
	local greeted = Mock.advanceUntil(function() return Q.counter("sync.out.H.Success") >= 1 end, 30)
	advance(2)
	Q.state.secretStats = false
	Q.slash("import")
	local told = Mock.advanceUntil(function() return Holds(Q, O) and Holds(Q, P) end, 120)
	check("a newcomer whose history comes in right after its first hello is still told what the guild holds",
		greeted and Q.counter("sync.hello.import") == 1 and Held(Q, Q) == 16 and told,
		("%d imported, %d and %d held"):format(Held(Q, Q), Held(Q, O), Held(Q, P)))

	-- A member who just installed the addon holds nothing. Its first
	-- session ends two seconds after its hello, before anyone answered.
	N.login()
	local first = Mock.advanceUntil(function() return N.counter("sync.out.H.Success") >= 1 end, 30)
	advance(2)
	N.logout()
	check("a first session that ends right after its hello leaves nothing held", first and Kept(N) == 0, Kept(N))
	-- Back a minute later it has no inventory to send: it says hello again,
	-- however recent the last one, and the holders tell it what there is.
	-- It asks a holder for one page at a time: the requests in flight are
	-- looked at ten times a second.
	advance(60)
	N.login()
	local most = 0
	local came = Mock.advanceUntil(function()
		local asked = {}
		for _, request in pairs(N.ns.Sync.State().requests) do
			asked[request.holder] = (asked[request.holder] or 0) + 1
			most = math.max(most, asked[request.holder])
		end
		return Holds(N, O) and Holds(N, P) and Holds(N, Q)
	end, 300, 0.1)
	check("back within ten minutes with nothing to list, a member says hello again and the journals come",
		came and N.counter("sync.helloSkipped") == 0 and N.counter("sync.hello.login") == 2,
		("%d skipped, %d said"):format(N.counter("sync.helloSkipped"), N.counter("sync.hello.login")))
	check("it asks a holder for one page at a time", most == 1, most)
	-- What follows is played on a member that holds the guild's journals.
	if not came then return end

	-- It leaves. A request it sent on its way out reaches P, and the server
	-- turns P's answer back: nobody by that name is playing.
	N.logout()
	local turned = P.counter("sync.notFoundHidden")
	P.fire("CHAT_MSG_ADDON", "KBS", ("Q^%s^1"):format(Otail), "WHISPER", N.name)
	local absent = Mock.advanceUntil(function() return P.counter("sync.notFoundHidden") > turned end, 30)
	-- Back at once, it asks again. It holds journals now, so no hello of
	-- its own is due: its request is all P heard of it since.
	N.login()
	local sinceBack = #network.sent
	advance(2)
	local dropped = P.counter("sync.dropOffline")
	P.fire("CHAT_MSG_ADDON", "KBS", ("Q^%s^1"):format(Otail), "WHISPER", N.name)
	advance(10)
	check("a member the server called absent is answered as soon as it speaks again, hello or not",
		absent and P.counter("sync.dropOffline") == dropped and Said(P, sinceBack, "B", N.name) >= 1,
		("%d dropped, %d sent"):format(P.counter("sync.dropOffline") - dropped, Said(P, sinceBack, "B", N.name)))
	local listed = Mock.advanceUntil(function() return Said(N, sinceBack, "I") >= 1 end, 30)
	check("with journals to list, a login that soon says its inventory and no hello",
		listed and N.counter("sync.helloSkipped") == 1 and N.counter("sync.hello.login") == 2 and Said(N, sinceBack, "H") == 0,
		("%d skipped, %d said"):format(N.counter("sync.helloSkipped"), N.counter("sync.hello.login")))

	-- A holder with three pages going out, the most it takes on, says so to
	-- the next member who asks, which asks again a little later. O's chat
	-- is in lockdown, as in a battleground, while three requests of P's
	-- reach it: their pages wait. N, which lacks the last record of O's
	-- journal, then asks O for it.
	local copy = N.db().authors[O.guid]
	copy.log[copy.head] = nil
	copy.head, copy.count = copy.head - 1, copy.count - 1
	O.state.chatLocked = true
	for _ = 1, 3 do
		O.fire("CHAT_MSG_ADDON", "KBS", ("Q^%s^1"):format(Ptail), "WHISPER", P.name)
	end
	local refused, busy, timeouts = O.counter("sync.pageRefused"), N.counter("sync.pageBusy"), N.counter("sync.requestTimeout")
	N.ns.Sync.State().holders[Otail] = { [N.ns.Identity.Canon(O.name)] = { head = Held(O, O), count = Held(O, O), at = Mock.Server() } }
	N.ns.Sync.Schedule()
	advance(1)
	O.state.chatLocked = false
	local again = Mock.advanceUntil(function() return Holds(N, O) end, 120)
	check("a holder with three pages going out says it is busy, and gives the page when asked again",
		O.counter("sync.pageRefused") == refused + 1 and N.counter("sync.pageBusy") == busy + 1
		and N.counter("sync.requestTimeout") == timeouts and again,
		("%d refused, %d busy, %d timed out"):format(O.counter("sync.pageRefused") - refused, N.counter("sync.pageBusy") - busy,
			N.counter("sync.requestTimeout") - timeouts))
end
SyncFixes()

--------------------------------------------------------------------------------
section("A killer's level seen a moment before")
--------------------------------------------------------------------------------

-- When the recap of a death is read the killer is often no unit any more (a
-- rogue back in stealth): its level as seen on its nameplate a moment
-- before. Run last, since it lets five minutes pass.
local function SeenLevels()
	if not A.online then
		A.login()
		advance(130)
	end
	local killer = Mock.players[HORDE[1].guid]
	local function Die()
		A.state.recap = { {
			sourceName = "Gruk Bonecrusher", sourceGUID = HORDE[1].guid, sourceFlags = 0x548, destName = "Aldric Stormhand",
			destGUID = A.guid, spellName = "Attaque pernicieuse", spellId = 1, event = "SPELL_DAMAGE",
		} }
		A.state.recapReadyAt = Mock.Now()
		A.fire("PLAYER_DEAD")
		advance(6)
		A.state.recap = nil
		return Last(A)
	end
	local function Plate()
		A.state.nameplates = { nameplate4 = HORDE[1].guid }
		A.fire("NAME_PLATE_UNIT_ADDED", "nameplate4")
		A.state.nameplates = nil
	end
	A.state.target = nil
	advance(12)
	killer.level, killer.effective, killer.con = 47, -1, 4
	Plate()
	advance(20)
	local kept = Die()
	check("a killer gone from sight when the recap is read keeps the level seen on its nameplate: hidden, the skull",
		kept.type == "D" and kept.kname == "Gruk Bonecrusher" and kept.klevel == nil and kept.kcon == "S",
		tostring(kept.klevel) .. " " .. tostring(kept.kcon))
	killer.level, killer.effective, killer.con = 41, nil, 3
	Plate()
	advance(20)
	kept = Die()
	check("and a level it could read, with its rating", kept.type == "D" and kept.klevel == 41 and kept.kcon == "D",
		tostring(kept.klevel) .. " " .. tostring(kept.kcon))
	Plate()
	advance(310)
	kept = Die()
	check("seen more than five minutes before, nothing is used", kept.type == "D" and kept.klevel == nil and kept.kcon == nil,
		tostring(kept.klevel) .. " " .. tostring(kept.kcon))
	A.state.target = HORDE[1].guid
	A.fire("PLAYER_TARGET_CHANGED")
	A.state.target = nil
	advance(12)
	kept = Die()
	check("a target seen counts too", kept.type == "D" and kept.klevel == 41, tostring(kept.klevel))
	local friend = Mock.players[B.guid]
	A.state.nameplates = { nameplate5 = B.guid }
	A.fire("NAME_PLATE_UNIT_ADDED", "nameplate5")
	A.state.nameplates = nil
	check("a player of our own faction is not kept", friend ~= nil and A.ns.Identity.PlayerFacts(B.guid).levelSeen == nil)
	killer.level, killer.con = 60, nil
end
SeenLevels()

--------------------------------------------------------------------------------
section("Bounds, clean text and upkeep of 1.0.4")
--------------------------------------------------------------------------------

-- What 1.0.4 hardens and speeds up: a number or a text another client
-- sends is bounded and made plain, a battleground match and a counter jump
-- survive a /reload, a guild joined during the session is greeted, old
-- pages are packed one at a time, and the stats count by week. Played in a
-- guild of its own, whose members hear nobody else.
local function Upkeep()
	local guild = "Granite Oath"
	local U = NewClient({ name = "Ulric Fenwater", guid = Guid(61), class = "WARRIOR", guild = guild, lifetime = 300, rank = 0 })
	local V = NewClient({ name = "Vesna Holloway", guid = Guid(62), class = "MAGE", guild = guild, lifetime = 50, rank = 3 })
	local Jo = NewClient({ name = "Jorun Eastmere", guid = Guid(63), class = "ROGUE", lifetime = 20, rank = 4 })
	-- A member with no client: what it "says" is put into Ulric's ears.
	local ghost = Guid(64)
	Mock.AddPlayer(ghost, { name = "Wystan Corbel", class = "PRIEST", race = "Human", faction = "Alliance", guild = guild, lifetime = 10 })
	local roster = Mock.GuildRoster()
	roster[#roster + 1] = { guid = U.guid, rank = 0 }
	roster[#roster + 1] = { guid = V.guid, rank = 3 }
	roster[#roster + 1] = { guid = ghost, rank = 4 }
	Mock.SetGuildRoster(roster)
	local Tail = A.ns.Util.Tail
	local vTail, gTail = Tail(V.guid), Tail(ghost)
	-- A saved journal whose head no journal can have.
	local impossible = Guid(70)
	Jo.saved = { authors = { [impossible] = { head = 2 ^ 40, count = 2, missing = {}, pages = {}, log = {
		[1] = ("K1;1;%d;w;unk;;;;;;;;;;1"):format(Mock.Server() - 2000), [2] = ("K1;2;%d;w;unk;;;;;;;;;;2"):format(Mock.Server() - 1000),
	} } } }
	U.login()
	V.login()
	Jo.login()
	advance(40)
	local R = U.ns.Records
	local today = Mock.Server()
	local function Heard(message, channel, sender)
		U.fire("CHAT_MSG_ADDON", "KBS", message, channel or "GUILD", sender or "Wystan Corbel")
	end
	local function Asked(since)
		local n = 0
		for index = since + 1, #network.sent do
			local sent = network.sent[index]
			if sent.from == U.name and sent.channel == "WHISPER" and sent.target == V.name and sent.text:sub(1, 1) == "Q" then n = n + 1 end
		end
		return n
	end
	local function Count(list)
		local n = 0
		for _ in pairs(list or {}) do n = n + 1 end
		return n
	end

	-- Numbers.
	local okTop = R.Validate({ type = "K", seq = R.MAX_SEQ, t = today, bucket = "w", how = "unk", lifeHK = 1 }, today)
	local okOver, why = R.Validate({ type = "K", seq = R.MAX_SEQ + 1, t = today, bucket = "w", how = "unk", lifeHK = 1 }, today)
	check("a record's number is bounded: the highest is taken, one more is not", okTop == true and okOver == false and why == "seq",
		tostring(why))
	local refused = U.counter("sync.rejected.seq")
	Heard(("R^%s^1099511627776^K1;1099511627776;%d;w;unk;;;;;;;;;;11"):format(gTail, today))
	local gAuthor = U.db().authors[ghost]
	check("a live record numbered beyond any journal is refused, and the journal's head stays", U.counter("sync.rejected.seq") == refused + 1
		and (gAuthor == nil or (gAuthor.head or 0) == 0), gAuthor and gAuthor.head)
	local badHead = U.counter("sync.helloBadHead")
	Heard(("H^1^1.0.4^%s^1099511627776^10^key"):format(gTail))
	local holder = (U.ns.Sync.State().holders[gTail] or {})["wystan corbel"]
	check("a hello that announces such a head is not heard", U.counter("sync.helloBadHead") == badHead + 1
		and (holder == nil or holder.head <= R.MAX_SEQ), holder and holder.head)
	local badList = U.counter("sync.listBadHead")
	Heard("I^1234-00000AB1=1099511627776/5,1234-00000AB2=0/0")
	local holders = U.ns.Sync.State().holders
	check("an inventory line with such a head is left out, the others are heard", U.counter("sync.listBadHead") == badList + 1
		and holders["1234-00000AB1"] == nil and holders["1234-00000AB2"] ~= nil)
	local repaired = Jo.db().authors[impossible]
	check("a saved journal whose head no journal can have gets the head of what it holds", repaired.head == 2 and repaired.count == 2
		and Jo.counter("records.headRepaired") == 1, repaired.head)
	local sparse = Guid(71)
	local function Line(seq) return ("K1;%d;%d;w;unk;;;;;;;;;;%d"):format(seq, today, seq) end
	U.db().authors[sparse] = { head = 900000, count = 3, missing = {}, pages = {}, log = { [5] = Line(5), [17] = Line(17), [900000] = Line(900000) } }
	local visited, walks = {}, U.counter("records.walkedSparse")
	R.Each(sparse, function(_, _, seq) visited[#visited + 1] = seq end)
	check("a journal with far more room than records is walked by what it holds, in order", table.concat(visited, ",") == "5,17,900000"
		and U.counter("records.walkedSparse") == walks + 1, table.concat(visited, ","))
	U.db().authors[sparse] = nil
	check("no number read from a record is a NaN or an infinity", R.Decode("K1;8;inf;w;unk;;;;;;;;;;3").t == nil
		and R.Decode("K1;nan;1794009143;w;unk;;;;;;;;;;3").seq == nil
		and R.Decode("D1;3;1794009577;w;6938-00AA00BB;Vex;;;p;;;;;-inf;").lifeHK == nil)
	local Get = U.ns.Util.Get
	local threeA, threeB, threeC = Get(function() return 1, "two", true end)
	check("a call's values come back as many as they are", select("#", Get(function() end)) == 0 and select("#", Get(function() return nil end)) == 1
		and select("#", Get(function() return 1, 2 end)) == 2 and Get(function() return "one" end) == "one"
		and threeA == 1 and threeB == "two" and threeC == true)

	-- Text.
	local unclean = U.counter("sync.in.unclean")
	Heard(("R^%s^1^K1;1;%d;w;kb;6938-00ABCDEF;|cffff0000Red|r\nName;WARRIOR;Orc;30;1424;0.4;0.5;Granite Oath;11;;F"):format(gTail, today))
	local stored = U.db().authors[ghost] and U.db().authors[ghost].log[1] or ""
	local read = R.Decode(stored)
	check("a live record's escape codes and control characters are taken out before it is kept", U.counter("sync.in.unclean") == unclean + 1
		and stored ~= "" and stored:find("[|%c]") == nil and read ~= nil and read.vname == " cffff0000Red r Name", stored)
	check("a record kept before that, read now, comes out plain too",
		R.Decode("K1;9;1794009143;w;kb;6938-00ABCDEF;Na|me;WARRIOR;Orc;16;52;0.4;0.6;Savages;12;").vname == "Na me"
		and R.DecodeProfile("P1;Na|me;MAGE;Human;Realm;key;Ali|as;30;0;5;1.0.4;T;-").alias == "Ali as"
		and R.DecodeProfile("P1;Name;MA|GE;Human;Realm;key;;30;0;5;1.0.4;T;-").class == "MA GE")
	local cut = R.Decode("K1;9;1794009144;w;kb;6938-00ABCDEF;" .. ("é"):rep(50) .. ";WARRIOR;Orc;16;52;0.4;0.6;Savages;12;").vname
	check("a name longer than any name is cut, never in the middle of a character", #cut == 64 and cut == ("é"):rep(32), #cut)

	-- A page: Vesna's journal, with a record that carries an escape code and
	-- one that fails validation, both missing from Ulric's copy.
	for _ = 1, 3 do
		V.state.lifetime = V.state.lifetime + 1
		V.ns.Records.AppendOwn({ type = "K", t = Mock.Server(), bucket = "w", how = "unk", lifeHK = V.state.lifetime })
	end
	local live = Mock.advanceUntil(function() return Held(U, V) == 3 end, 60)
	local vLog = V.db().authors[V.guid].log
	vLog[2] = ("K1;2;%d;w;kb;6938-00ABCDEF;Pi|pe;WARRIOR;Orc;30;1424;0.4;0.5;Granite Oath;%d;;"):format(today, V.state.lifetime - 1)
	vLog[3] = ("K1;3;%d;z;unk;;;;;;;;;;%d"):format(today, V.state.lifetime)
	local copy = U.db().authors[V.guid]
	copy.log[2], copy.log[3], copy.count = nil, nil, 1
	local function Announce()
		U.ns.Sync.State().holders[vTail] = { ["vesna holloway"] = { head = 3, count = 3, at = Mock.Server() } }
		U.ns.Sync.Schedule()
	end
	Announce()
	local came = Mock.advanceUntil(function() return copy.log[2] ~= nil end, 120)
	local got = copy.log[2] or ""
	check("a page's escape codes are taken out too", live and came and got:find("|", 1, true) == nil and R.Decode(got) ~= nil
		and R.Decode(got).vname == "Pi pe", got)
	local setAside = copy.rejected and copy.rejected[3]
	check("a record of the page that fails validation is set aside, with the time", type(setAside) == "number" and copy.log[3] == nil,
		tostring(setAside))
	advance(10)
	local since = #network.sent
	Announce()
	advance(30)
	check("it is not asked for again right away", Asked(since) == 0, Asked(since))
	copy.rejected[3] = Mock.Server() - 86401
	since = #network.sent
	Announce()
	advance(5)
	local dayLater = Asked(since)
	-- That page brought nothing new, so its holder is left alone for five
	-- minutes: the next try comes after them.
	advance(310)
	copy.rejected[3] = true
	since = #network.sent
	Announce()
	advance(5)
	check("a day later it is, and so is one set aside by a version that kept no time", dayLater >= 1 and Asked(since) >= 1,
		dayLater .. " / " .. Asked(since))
	advance(25)
	local inFlight = U.ns.Sync.State()
	inFlight.requests[vTail .. ":9"] = { tail = vTail, page = 9, holder = V.name, sentAt = Mock.Server(), deadline = Mock.Server() + 45 }
	local badChunk = U.counter("sync.pageBadChunk")
	Heard(("B^%s^9^5^2^zzzz"):format(vTail), "WHISPER", V.name)
	check("a page chunk out of its place drops the page", U.counter("sync.pageBadChunk") == badChunk + 1
		and U.ns.Sync.State().requests[vTail .. ":9"] == nil)
	check("a journal's head and count are found again from what it holds, packed pages included", (function()
		local head, held = A.ns.Records.Recount(A.db().authors[synthGuid])
		return head == 450 and held == 450
	end)())

	-- A /reload in the middle of a battleground match: the match goes on
	-- with the HKs it already wrote as kills.
	EnterBG(U)
	U.state.lifetime = U.state.lifetime + 2
	U.fire("PLAYER_PVP_KILLS_CHANGED", "player")
	advance(5)
	U.logout()
	U.login()
	advance(5)
	U.state.lifetime = U.state.lifetime + 1
	U.fire("PLAYER_PVP_KILLS_CHANGED", "player")
	advance(5)
	U.state.score = {
		{ name = "Ulric Fenwater", guid = U.guid, kb = 1, hk = 3, deaths = 0, honor = 90, faction = 1, class = "WARRIOR", race = "Humain" },
	}
	U.state.secretScore = false
	U.fire("PVP_MATCH_COMPLETE", 1, 600)
	advance(8)
	local board = Last(U)
	check("a /reload during a match keeps the kills it already wrote: the match adds none, and the chain holds", board.type == "M"
		and board.hk == 3 and board.live == 3 and U.ns.Records.Gain(board) == 0 and U.ns.Records.CheckChain(Journal(U)) == true
		and U.counter("detect.bgResumed") == 1, ("%s hk %s live %s"):format(board.type, tostring(board.hk), tostring(board.live)))
	LeaveBG(U)
	advance(20)
	check("the match is forgotten once left", U.db().characters[U.guid].match == nil)

	-- Battleground records no match record closed. First a run that may be
	-- of the match we are still in: it waits, and leaving with no scoreboard
	-- keeps the counter's delta and the deaths the journal wrote.
	local function Dies(client)
		client.state.recap = { { sourceName = "Ren Steelfeather", sourceGUID = HORDE[6].guid, sourceFlags = 0x548, spellName = "Morsure de serpent" } }
		client.state.recapReadyAt = Mock.Now()
		client.fire("PLAYER_DEAD")
		advance(6)
		client.state.recap = nil
	end
	local function ToWorld(client)
		local st = client.state
		st.bucket, st.zone, st.subzone, st.mapID = "world", "Contreforts de Hautebrande", "Moulin-de-Tarren", 1424
		st.secretIdentity, st.secretStats, st.secretScore, st.chatLocked = false, false, false, false
		st.score = nil
	end
	local function BattlegroundKills(client)
		return client.ns.Stats.Character(client.guid, "all", "b")
	end
	U.state.instanceID, U.state.instanceName = 529, "Bassin Arathi"
	local feedWas = V.db().settings.killfeed
	V.db().settings.killfeed = true
	local fallbacks = U.counter("detect.bgMatchFallback")
	EnterBG(U)
	U.state.lifetime = U.state.lifetime + 1
	U.fire("PLAYER_PVP_KILLS_CHANGED", "player")
	advance(5)
	Dies(U)
	U.logout()
	U.login()
	advance(12)
	local waited = Last(U).type == "D" and U.counter("detect.bgMatchLost") == 0
	local linesThen = V.counter("killfeed.lines")
	LeaveBG(U)
	advance(20)
	check("a match just left with no scoreboard gives the guild its line", V.counter("killfeed.lines") == linesThen + 1,
		V.counter("killfeed.lines") - linesThen)
	local goneOut = Last(U)
	check("a run that may be of the match we are in waits; leaving with no scoreboard keeps the counter's delta and the deaths written",
		waited and goneOut.type == "M" and goneOut.hk == 1 and goneOut.live == 1 and goneOut.deaths == 1 and goneOut.kb == 0
		and U.counter("detect.bgMatchFallback") == fallbacks + 1 and U.counter("detect.bgMatchLost") == 0
		and U.ns.Records.NoScoreboard(goneOut) == true and U.ns.Records.CheckChain(Journal(U)) == true,
		("%s hk %s deaths %s"):format(tostring(goneOut.type), tostring(goneOut.hk), tostring(goneOut.deaths)))
	-- A match left by logging out inside it, and a way back in the world:
	-- its kills counted nowhere.
	local bgThen = BattlegroundKills(U)
	EnterBG(U)
	U.state.lifetime = U.state.lifetime + 2
	U.fire("PLAYER_PVP_KILLS_CHANGED", "player")
	advance(5)
	-- A death to the member's own blow, as a version before 1.0.7 wrote it:
	-- no PvP death, so the match closed counts it nowhere.
	U.ns.Records.AppendOwn({ type = "D", t = Mock.Server(), bucket = "b", kkind = "p", ktail = U.ns.Util.Tail(U.guid),
		kname = U.state.name, spell = "Malédiction des épines", sub = "Ferme" })
	advance(1)
	Dies(U)
	local lastAt, headInside = Last(U).t, Held(U, U)
	U.logout()
	ToWorld(U)
	advance(3600)
	local feedLines, feedLinesElsewhere = U.counter("killfeed.lines"), V.counter("killfeed.lines")
	U.login()
	advance(3)
	local notYet = Held(U, U) == headInside
	advance(10)
	local closed, bgNow = Last(U), BattlegroundKills(U)
	advance(20)
	check("the guild hears of the match closed late, and gets no line for it", Held(V, U) == Held(U, U)
		and V.counter("killfeed.lines") == feedLinesElsewhere, ("%d held of %d"):format(Held(V, U), Held(U, U)))
	V.db().settings.killfeed = feedWas
	check("a match left by logging out inside it is closed at the next login, from what the journal holds and no more",
		notYet and Held(U, U) == headInside + 1 and closed.type == "M" and closed.hk == 2 and closed.live == 2 and closed.kb == 0
		and closed.deaths == 1 and closed.instanceID == 529 and closed.t == lastAt and U.ns.Records.Gain(closed) == 0
		and U.ns.Records.NoScoreboard(closed) == true and U.ns.Records.CheckChain(Journal(U)) == true
		and U.counter("detect.bgMatchLost") == 1 and bgNow.kills == bgThen.kills + 2 and bgNow.deaths == bgThen.deaths + 1
		and U.counter("killfeed.lines") == feedLines and U.db().characters[U.guid].match == nil,
		("%s hk %s deaths %s at %s, kills %d then %d"):format(tostring(closed.type), tostring(closed.hk), tostring(closed.deaths),
			tostring(closed.instanceID), bgThen.kills, bgNow.kills))
	U.logout()
	U.login()
	advance(12)
	check("once: the next login writes nothing more", Held(U, U) == headInside + 1 and U.counter("detect.bgMatchLost") == 1)

	-- Two enemies die a second apart, each HK in its own event: alone, each
	-- event sees two deaths for its one HK. Matched together they name both, in
	-- the order they came.
	advance(100)
	local trail, former, latter
	local groupedThen, ambiguousThen = U.counter("detect.grouped"), U.counter("detect.ambiguous")
	U.fire("UNIT_DIED", HORDE[1].guid)
	advance(0.2)
	GainHK(U)
	advance(0.8)
	U.fire("UNIT_DIED", HORDE[2].guid)
	advance(0.2)
	GainHK(U)
	advance(2)
	local soFar = #Journal(U)
	advance(4)
	trail = Journal(U)
	former, latter = trail[#trail - 1], trail[#trail]
	check("two HKs a second apart for two enemy deaths name both, each in its turn", #trail == soFar + 2
		and former.how == "ast" and former.vname == HORDE[1].name and latter.how == "ast" and latter.vname == HORDE[2].name
		and former.lifeHK + 1 == latter.lifeHK and latter.lifeHK == U.state.lifetime and former.t <= latter.t
		and U.counter("detect.grouped") == groupedThen + 1 and U.counter("detect.ambiguous") == ambiguousThen
		and #U.db().pending == 0 and U.ns.Records.CheckChain(trail) == true,
		("%s %s / %s %s"):format(tostring(former.how), tostring(former.vname), tostring(latter.how), tostring(latter.vname)))
	-- Three deaths for those two HKs: more deaths than HKs, none is named.
	advance(100)
	U.fire("UNIT_DIED", HORDE[3].guid)
	U.fire("UNIT_DIED", HORDE[4].guid)
	advance(0.2)
	GainHK(U)
	advance(1)
	U.fire("UNIT_DIED", HORDE[5].guid)
	advance(0.2)
	GainHK(U)
	advance(6)
	trail = Journal(U)
	former, latter = trail[#trail - 1], trail[#trail]
	check("two HKs a second apart for three enemy deaths name none", former.how == "unk" and latter.how == "unk"
		and U.counter("detect.ambiguous") == ambiguousThen + 1 and U.ns.Records.CheckChain(trail) == true,
		tostring(former.how) .. " " .. tostring(latter.how))
	-- A death only the second event is within the window of goes to it, not
	-- to the first.
	advance(100)
	GainHK(U)
	advance(2)
	GainHK(U)
	advance(1.9)
	U.fire("UNIT_DIED", HORDE[6].guid)
	advance(6)
	trail = Journal(U)
	former, latter = trail[#trail - 1], trail[#trail]
	check("a death goes to an HK within two seconds of it only", former.how == "unk" and latter.how == "ast"
		and latter.vname == HORDE[6].name and former.lifeHK + 1 == latter.lifeHK,
		tostring(former.how) .. " " .. tostring(latter.how))
	-- Events too far apart are matched each on its own, as before.
	advance(100)
	groupedThen = U.counter("detect.grouped")
	U.fire("UNIT_DIED", HORDE[1].guid)
	GainHK(U)
	advance(2.5)
	U.fire("UNIT_DIED", HORDE[2].guid)
	GainHK(U)
	advance(6)
	trail = Journal(U)
	former, latter = trail[#trail - 1], trail[#trail]
	check("HKs more than two seconds apart are matched each on its own", former.vname == HORDE[1].name and latter.vname == HORDE[2].name
		and U.counter("detect.grouped") == groupedThen)
	-- A journal an older version wrote: battleground kills the world's
	-- records follow, a battleground death alone, and a kill written as the
	-- battleground of a scoreboard shut.
	local monthAgo = Mock.Server() - 30 * 86400
	local stand = U.state.lifetime
	local ownRecords = U.ns.Records
	ownRecords.AppendOwn({ type = "K", t = monthAgo, bucket = "b", how = "bg", guild = guild, lifeHK = stand + 1 }, "import")
	ownRecords.AppendOwn({ type = "D", t = monthAgo + 30, bucket = "b", kkind = "p", ktail = "6938-00FEED01", kname = "Hrak Dustmaw", lifeHK = stand + 1 }, "import")
	ownRecords.AppendOwn({ type = "D", t = monthAgo + 31, bucket = "b", kkind = "p", ktail = "6938-00FEED01", kname = "Hrak Dustmaw", lifeHK = stand + 1 }, "import")
	ownRecords.AppendOwn({ type = "K", t = monthAgo + 60, bucket = "b", how = "bg", guild = guild, lifeHK = stand + 2 }, "import")
	ownRecords.AppendOwn({ type = "K", t = monthAgo + 7200, bucket = "w", how = "unk", guild = guild, lifeHK = stand + 3 }, "import")
	ownRecords.AppendOwn({ type = "D", t = monthAgo + 9000, bucket = "b", kkind = "p", ktail = "6938-00FEED01", kname = "Hrak Dustmaw", lifeHK = stand + 3 }, "import")
	ownRecords.AppendOwn({ type = "K", t = monthAgo + 9900, bucket = "w", how = "unk", guild = guild, lifeHK = stand + 4 }, "import")
	ownRecords.AppendOwn({ type = "M", t = monthAgo + 20000, instanceID = 529, duration = 900, hk = 0, kb = 0, deaths = 1, honor = 40,
		lifeHK = stand + 4, live = 0, lines = {} }, "import")
	ownRecords.AppendOwn({ type = "K", t = monthAgo + 20030, bucket = "b", how = "bg", guild = guild, lifeHK = stand + 5 }, "import")
	ownRecords.AppendOwn({ type = "K", t = monthAgo + 30000, bucket = "w", how = "unk", guild = guild, lifeHK = stand + 6 }, "import")
	U.state.lifetime = stand + 6
	U.db().characters[U.guid].lifeHK = stand + 6
	local headOld = Held(U, U)
	U.logout()
	U.login()
	advance(12)
	local oldMatch = Last(U)
	check("battleground kills an older version left with no match record are closed too, at their own time, and nothing else is",
		Held(U, U) == headOld + 1 and oldMatch.type == "M" and oldMatch.hk == 2 and oldMatch.live == 2 and oldMatch.deaths == 1
		and oldMatch.t == monthAgo + 60 and oldMatch.duration == 60 and oldMatch.instanceID == nil
		and ownRecords.CheckChain(Journal(U)) == true and U.counter("detect.bgMatchLost") == 2,
		("head %d then %d, %s hk %s at %s"):format(headOld, Held(U, U), tostring(oldMatch.type), tostring(oldMatch.hk), tostring(oldMatch.t)))
	U.logout()
	U.login()
	advance(12)
	check("once too: the login after writes nothing more", Held(U, U) == headOld + 1 and U.counter("detect.bgMatchLost") == 2)
	U.state.instanceID, U.state.instanceName = nil, nil

	-- A /reload while the guild is asked for the records a crash lost: the
	-- jump is still owed at the next login, and the record that waited
	-- behind it is still there.
	U.logout()
	U.login()
	advance(30)
	V.logout()
	GainHK(U, 2)
	advance(5)
	local headThen = Held(U, U)
	U.crash()
	U.login()
	advance(8)
	local holding = U.ns.Records.Holding()
	GainHK(U)
	advance(5)
	local _, waiting = U.ns.Records.Holding()
	U.logout()
	U.login()
	advance(3)
	local again, still = U.ns.Records.Holding()
	advance(130)
	local ownJournal = Journal(U)
	local jump, after = ownJournal[#ownJournal - 1], ownJournal[#ownJournal]
	check("a /reload during a recovery loses neither the jump nor the record that waited behind it", holding == true and waiting == 1
		and again == true and still == 1 and U.counter("detect.jumpOwed") == 1 and jump.type == "X"
		and jump.toHK - jump.fromHK == 2 and after.type == "K" and after.lifeHK == U.state.lifetime
		and U.ns.Records.CheckChain(ownJournal) == true and U.db().characters[U.guid].held == nil,
		("%s %s, waiting %s then %s, head %d"):format(tostring(jump.type), tostring(after.type), tostring(waiting), tostring(still), headThen))

	-- A guild joined during the session: greeted at once, as at a login.
	local list = Mock.GuildRoster()
	list[#list + 1] = { guid = Jo.guid, rank = 4 }
	Mock.SetGuildRoster(list)
	U.fire("GUILD_ROSTER_UPDATE")
	advance(12)
	local silent = Jo.counter("sync.out.H.Success") == 0
	Jo.state.guild = guild
	Jo.fire("PLAYER_GUILD_UPDATE", "player")
	local greeted = Mock.advanceUntil(function() return Jo.counter("sync.out.H.Success") >= 1 end, 60)
	local sinceJoined = #network.sent
	local told = Mock.advanceUntil(function() return Held(Jo, U) > 0 end, 240)
	check("a guild joined during the session gets a hello within the minute, and its journals come", silent and greeted and told
		and Jo.counter("sync.guildChanged") == 1, ("%s %s %s"):format(tostring(silent), tostring(greeted), tostring(told)))
	-- Ulric's copy of Vesna's journal has a hole (the record that failed
	-- validation): its page comes without it however often it is asked.
	advance(60)
	local asks = 0
	for index = sinceJoined + 1, #network.sent do
		local sent = network.sent[index]
		if sent.from == Jo.name and sent.text:find("Q^" .. vTail .. "^", 1, true) == 1 then asks = asks + 1 end
	end
	check("a page that brings nothing new is not asked for again and again from the holder that sent it", asks >= 1 and asks <= 2
		and Jo.counter("sync.pageNothingNew") >= 1 and Held(Jo, V) == 2, asks)

	-- From the independent review. A hello says the lifetime count only
	-- when it is known: said as 0, holders would purge the journal.
	local saidLife = U.db().characters[U.guid].lifeHK
	U.db().characters[U.guid].lifeHK = nil
	local sinceHello = #network.sent
	U.ns.Sync.SendHello("recovery")
	advance(5)
	U.db().characters[U.guid].lifeHK = saidLife
	local hello
	for index = sinceHello + 1, #network.sent do
		local sent = network.sent[index]
		if sent.from == U.name and sent.text:sub(1, 2) == "H^" then hello = sent.text end
	end
	local helloFields = {}
	for field in ((hello or "") .. "^"):gmatch("([^%^]*)%^") do helloFields[#helloFields + 1] = field end
	check("a hello from a client that does not know its counter says no count, not zero", hello ~= nil and helloFields[6] == ""
		and helloFields[5] == tostring((Held(U, U))), tostring(hello))

	-- A match record with six guild teammates on its scoreboard does not
	-- fit one message: the guild is told the head and takes the page.
	local tooLong = U.counter("sync.recordTooLong")
	local teammates = {}
	for index = 1, 6 do
		teammates[index] = { tail = ("1234-000000B%d"):format(index), name = ("Teammate Number%d"):format(index), kb = 3, hk = 12, deaths = 2, honor = 150 }
	end
	U.ns.Records.AppendOwn({ type = "M", t = Mock.Server(), instanceID = 30, duration = 900, winner = 1, hk = 0, kb = 0, deaths = 1,
		honor = 120, lifeHK = U.state.lifetime, live = 0, mapID = 1459, lines = teammates })
	local arrived = Mock.advanceUntil(function() return Held(Jo, U) == Held(U, U) end, 180)
	check("a record too long for one message is announced, and the guild takes its page", U.counter("sync.recordTooLong") == tooLong + 1
		and arrived, ("%d / %d"):format(Held(Jo, U), (Held(U, U))))

	-- Two HKs left waiting by a /reload are settled in the order they came,
	-- and one left by another character of the account is left for it.
	GainHK(U)
	advance(1)
	GainHK(U)
	U.logout()
	local waitingSaved = #U.saved.pending
	U.saved.pending[#U.saved.pending + 1] = { guid = Guid(99), t = Mock.Server(), clock = 0, bucket = "w", count = 1, lifeHK = 7 }
	U.login()
	advance(10)
	local settled = Journal(U)
	check("HKs left waiting by a /reload are settled in the order they came, another character's left for it", waitingSaved == 2
		and settled[#settled].lifeHK == U.state.lifetime and settled[#settled - 1].lifeHK == U.state.lifetime - 1
		and U.ns.Records.CheckChain(settled) == true and #U.db().pending == 1 and U.db().pending[1].guid == Guid(99),
		("%d waiting, %s then %s"):format(waitingSaved, tostring(settled[#settled - 1].lifeHK), tostring(settled[#settled].lifeHK)))
	U.db().pending = {}

	-- From one battleground straight into another: each has its match.
	EnterBG(U)
	U.state.lifetime = U.state.lifetime + 1
	U.fire("PLAYER_PVP_KILLS_CHANGED", "player")
	advance(5)
	U.state.score = { { name = "Ulric Fenwater", guid = U.guid, kb = 1, hk = 1, deaths = 0, honor = 30, faction = 1, class = "WARRIOR", race = "Humain" } }
	U.state.secretScore = false
	U.fire("PVP_MATCH_COMPLETE", 1, 300)
	advance(8)
	local firstMatch = Last(U)
	U.state.instanceID = 489
	EnterBG(U)
	U.state.lifetime = U.state.lifetime + 2
	U.fire("PLAYER_PVP_KILLS_CHANGED", "player")
	advance(5)
	U.state.score = { { name = "Ulric Fenwater", guid = U.guid, kb = 0, hk = 2, deaths = 1, honor = 40, faction = 1, class = "WARRIOR", race = "Humain" } }
	U.state.secretScore = false
	U.fire("PVP_MATCH_COMPLETE", 1, 400)
	advance(8)
	local secondMatch = Last(U)
	check("a battleground entered straight from another has a match of its own", firstMatch.type == "M" and firstMatch.hk == 1
		and secondMatch.type == "M" and secondMatch.hk == 2 and secondMatch.live == 2 and secondMatch.instanceID == 489
		and secondMatch.seq > firstMatch.seq and U.ns.Records.CheckChain(Journal(U)) == true,
		("%s %s / %s %s"):format(firstMatch.type, tostring(firstMatch.hk), secondMatch.type, tostring(secondMatch.hk)))
	U.state.instanceID = nil
	LeaveBG(U)
	advance(20)

	-- The kill feed's tab closed on one character: nothing is expected of
	-- that character any more, so the feed, ticked again on another one,
	-- does not turn itself off at this one's next login.
	U.asPlayer(U.env.FCF_OpenNewWindow, U.ns.L.KILLFEED_TAB, true)
	U.ns.Killfeed.SetTab(true)
	U.ns.Killfeed.Enable()
	local usedTab = U.db().characters[U.guid].feedTabUsed
	U.asPlayer(U.env.FCF_Close, FeedWindow(U).frame)
	U.ns.Fire("RecordStored", Jo.guid, 1, { type = "K", seq = 1, t = Mock.Server(), bucket = "w", how = "kb", vtail = "6938-00FEED02",
		vname = "Hrak Dustmaw", vclass = "WARRIOR", vrace = "Orc", mapID = 1424 }, "")
	advance(25)
	check("a kill feed tab closed leaves nothing expected of that character", usedTab == true and U.db().settings.killfeed == false
		and U.db().characters[U.guid].feedTabUsed == nil, tostring(U.db().characters[U.guid].feedTabUsed))

	-- A crash, then a cold login where the guild's name comes a moment
	-- after the character: the guild is still asked for the lost records.
	V.state.lifetime = V.state.lifetime + 2
	V.state.guildNameHidden = true
	local startedBefore = (V.saved.counters or {})["sync.recoveryStart"] or 0
	V.login()
	advance(3)
	local asking = V.ns.Records.Holding()
	V.state.guildNameHidden = false
	V.fire("PLAYER_GUILD_UPDATE", "player")
	advance(140)
	check("a counter jump at a login where the guild's name comes late still asks the guild first", asking == true
		and V.counter("sync.recoveryStart") == startedBefore + 1 and V.counter("sync.hello.recovery") >= 1
		and V.ns.Records.CheckChain(Journal(V)) == true, tostring(asking))

	-- A guild left: its members are gone from the lists at once.
	local listedBefore = #Jo.ns.Stats.Players("all", "all")
	local countedBefore = Jo.ns.Stats.Guild("all", "all")
	local rosterSaid = 0
	Jo.ns.Hook("RosterUpdated", function() rosterSaid = rosterSaid + 1 end)
	Jo.state.guild = nil
	Jo.fire("PLAYER_GUILD_UPDATE", "player")
	advance(2)
	local countedAfter = Jo.ns.Stats.Guild("all", "all")
	check("out of a guild the board counts the character's own journal alone", countedBefore.authors >= 2 and countedAfter.authors <= 1
		and countedAfter.kills < countedBefore.kills and Jo.ns.Records.InGuild(U.guid) == false and Jo.ns.Records.InGuild(Jo.guid) == true,
		("%d journals then %d"):format(countedBefore.authors, countedAfter.authors))
	check("a guild left empties the roster and the players' list, and the sync starts over", listedBefore >= 1 and Jo.ns.Identity.roster.count == 0
		and #Jo.ns.Stats.Players("all", "all") == 0 and Jo.counter("sync.guildChanged") == 2 and Jo.ns.Sync.Status().phase == "noguild"
		and rosterSaid >= 1,
		Jo.ns.Identity.roster.count)

	-- Old pages are packed one at a time, and never in combat.
	local Ke = NewClient({ name = "Kendra Ashgrove", guid = Guid(65), class = "DRUID", lifetime = 5, rank = 4 })
	local longGuid, log = Guid(72), {}
	local longAgo = Mock.Server() - 3 * 7 * 86400
	for seq = 1, 600 do
		log[seq] = A.ns.Records.Encode({ type = "K", seq = seq, t = longAgo + seq, bucket = "w", how = "unk", lifeHK = seq })
	end
	Ke.saved = { authors = { [longGuid] = { head = 600, count = 600, missing = {}, pages = {}, log = log } } }
	Ke.state.combat = true
	Ke.login()
	advance(26)
	local inCombat = Count(Ke.db().authors[longGuid].pages)
	Ke.state.combat = false
	advance(5)
	local first = Count(Ke.db().authors[longGuid].pages)
	advance(2)
	local second = Count(Ke.db().authors[longGuid].pages)
	advance(2)
	check("old pages are packed one at a time, two seconds apart, and none in combat", inCombat == 0 and first == 1 and second == 2
		and Count(Ke.db().authors[longGuid].pages) == 2 and Ke.ns.Stats.Character(longGuid, "all", "all").kills == 600,
		("%d %d %d %d"):format(inCombat, first, second, Count(Ke.db().authors[longGuid].pages)))

	-- The stats. One enemy death reported by two members across the weekly
	-- reset is one death: last week's, where it was first reported.
	local S = U.ns.Stats
	local reset = S.WeekStart(S.CurrentWeek())
	local function Report(guid, t, seq, guildName)
		seq = seq or 1
		local line = ("K1;%d;%d;w;kb;6938-00FEED01;Hrak Dustmaw;WARRIOR;Orc;30;1424;0.4;0.5;%s;%d;;F"):format(seq, t, guildName or guild, seq)
		U.ns.Records.Store(guid, seq, line, "page")
		U.ns.Fire("RecordStored", guid, seq, U.ns.Records.Decode(line), line)
	end
	-- Both journals are the guild's before the reports that matter: a journal
	-- that joins the guild's makes every count again, and would hide what one
	-- record must drop.
	Report(Guid(73), reset - 400000)
	Report(Guid(74), reset - 500000)
	local base = { all = S.Guild("all", "w").distinct, week = S.Guild("week", "w").distinct, last = S.Guild("last", "w").distinct }
	Report(Guid(73), reset + 1, 2)
	local one = { all = S.Guild("all", "w").distinct, week = S.Guild("week", "w").distinct, last = S.Guild("last", "w").distinct }
	Report(Guid(74), reset - 2, 2)
	local two = { all = S.Guild("all", "w").distinct, week = S.Guild("week", "w").distinct, last = S.Guild("last", "w").distinct }
	check("an enemy death reported on both sides of the weekly reset counts once, where it was first reported",
		one.all == base.all + 1 and one.week == base.week + 1 and one.last == base.last
		and two.all == base.all + 1 and two.week == base.week and two.last == base.last + 1,
		("%d %d %d / %d %d %d / %d %d %d"):format(base.all, base.week, base.last, one.all, one.week, one.last, two.all, two.week, two.last))
	local own = S.AuthorAggregate(U.guid)
	local playersBefore = S.Players("all", "all")
	U.ns.Fire("ProfileChanged", V.guid)
	check("a profile heard leaves the journals' numbers alone, and the lists that show names are made again",
		S.AuthorAggregate(U.guid) == own and S.Players("all", "all") ~= playersBefore)
	Report(Guid(75), reset + 500)
	check("a record of one journal leaves the others' numbers alone, a journal that joins the guild's too", S.AuthorAggregate(U.guid) == own)
	-- Only the journals of the guild played now are the guild's: a member
	-- who left stays (those above are in no roster and name this guild),
	-- a character of the account in another guild does not, on the board
	-- or in what is handed to the guild.
	local function Hrak()
		for _, victim in ipairs(S.Victims("all", "all")) do
			if victim.tail == "6938-00FEED01" then return victim.count end
		end
		return 0
	end
	local function Listed(guid)
		for _, entry in ipairs(U.ns.Sync.State().inventory) do
			if entry.tail == Tail(guid) then return true end
		end
		return false
	end
	local guildKills, guildDistinct, hrakKills = S.Guild("all", "w").kills, S.Guild("all", "w").distinct, Hrak()
	Report(Guid(76), reset + 600, 1, "Another Banner")
	Report(Guid(76), reset + 9000, 2, "Another Banner")
	local sinceList = #network.sent
	U.ns.Sync.SendHello("import")
	advance(40)
	-- A member behind on that journal is not answered, and one ahead on it
	-- is not asked.
	V.ns.Sync.SendRaw(("I^%s=1/1"):format(Tail(Guid(76))), "GUILD")
	advance(30)
	V.ns.Sync.SendRaw(("I^%s=5/5"):format(Tail(Guid(76))), "GUILD")
	advance(15)
	local handedOn = false
	for index = sinceList + 1, #network.sent do
		local sent = network.sent[index]
		if sent.from == U.name and sent.text:find(Tail(Guid(76)), 1, true) then handedOn = true end
	end
	check("a journal of another guild neither counts for this one nor is handed to it, a member who left still counts",
		U.ns.Records.InGuild(Guid(76)) == false and U.ns.Records.InGuild(Guid(73)) == true and S.Guild("all", "w").kills == guildKills
		and not handedOn and not Listed(Guid(76)) and Listed(Guid(73))
		and U.db().authors[Guid(76)].guild == "Another Banner" and S.Guild("all", "w").distinct == guildDistinct
		and Hrak() == hrakKills and hrakKills >= 2, S.Guild("all", "w").kills .. " / " .. guildKills)
	local feedHas = false
	for _, item in ipairs(S.Feed(500, "all", "all")) do
		if item.author == Guid(76) then feedHas = true end
	end
	local refusedBefore, servedBefore = U.counter("sync.pageForeign"), U.counter("sync.pageSent")
	V.ns.Sync.SendRaw(("Q^%s^1"):format(Tail(Guid(76))), "WHISPER", U.name)
	advance(10)
	check("its kills stay out of the feed, and a member who asks for one of its pages is told there is none",
		not feedHas and U.counter("sync.pageForeign") == refusedBefore + 1 and U.counter("sync.pageSent") == servedBefore
		and U.ns.Records.Foreign(Guid(76)) == true and U.ns.Records.Foreign(Guid(73)) == false,
		U.counter("sync.pageForeign") - refusedBefore)
	-- A journal with no kill to name a guild is not counted, and not held to
	-- be another guild's either: the page that says may be the next one.
	local deathLine = ("D1;1;%d;w;6938-00FEED01;Hrak Dustmaw;WARRIOR;Orc;player;;1424;0.4;0.5;7;;30;"):format(reset + 700)
	local deathKept = U.ns.Records.Store(Guid(77), 1, deathLine, "page")
	U.ns.Fire("RecordStored", Guid(77), 1, U.ns.Records.Decode(deathLine), deathLine)
	local undecided = deathKept and U.ns.Records.InGuild(Guid(77)) == false and U.ns.Records.Foreign(Guid(77)) == false
	Report(Guid(77), reset + 800, 2)
	local silentLine = ("D1;1;%d;w;6938-00FEED01;Hrak Dustmaw;WARRIOR;Orc;player;;1424;0.4;0.5;7;;30;"):format(reset + 900)
	U.ns.Records.Store(Guid(84), 1, silentLine, "page")
	local outside = U.ns.Records.InGuild(Guid(84)) == false
	Mock.AddPlayer(Guid(84), { name = "Sorrel Dunmore", class = "MAGE", race = "Human", faction = "Alliance", guild = guild, lifetime = 0 })
	local members = Mock.GuildRoster()
	members[#members + 1] = { guid = Guid(84), rank = 4 }
	Mock.SetGuildRoster(members)
	U.fire("GUILD_ROSTER_UPDATE")
	advance(12)
	check("a journal nothing says the guild of is the guild's once its character is in the roster",
		outside and U.ns.Records.InGuild(Guid(84)) == true and U.db().authors[Guid(84)].guild == guild)
	check("a journal nothing says the guild of waits, uncounted and still asked for, until a kill of it names the guild",
		undecided and U.ns.Records.InGuild(Guid(77)) == true and U.db().authors[Guid(77)].guild == guild, tostring(deathKept))
	-- Scoreboards and the matches left with none. Pell is on Odalys's
	-- scoreboard of a match and left it with no scoreboard of its own a
	-- little later: one match, and the scoreboard's row stands. An earlier
	-- match of Pell's in the same battleground, while Odalys was in hers, is
	-- another one. Two matches left within two minutes of each other both
	-- count. A match closed from the journal, which does not name its
	-- battleground, is found on a teammate's scoreboard by its time.
	local odalys, pell = Guid(81), Guid(82)
	Report(odalys, reset - 90000, 1)
	Report(pell, reset - 90010, 1)
	local played = reset - 80000
	local function Match(guid, seq, fields)
		fields.type, fields.seq, fields.lifeHK = "M", seq, fields.lifeHK or 1
		fields.live = fields.live or fields.hk
		fields.lines = fields.lines or {}
		local line = U.ns.Records.Encode(fields)
		U.ns.Records.Store(guid, seq, line, "page")
	end
	local function PellRow(kb, hk, deaths)
		return { { tail = Tail(pell), name = "Pell Brightwater", kb = kb, hk = hk, deaths = deaths, honor = 100 } }
	end
	Match(odalys, 2, { t = played, instanceID = 529, duration = 900, winner = 1, hk = 10, kb = 3, deaths = 2, honor = 200, lines = PellRow(2, 5, 1) })
	Match(pell, 2, { t = played - 400, instanceID = 529, duration = 300, hk = 3, kb = 0, deaths = 0, honor = 0 })
	Match(pell, 3, { t = played + 200, instanceID = 529, duration = 300, hk = 4, kb = 0, deaths = 0, honor = 0 })
	U.ns.Fire("JournalChanged", odalys)
	U.ns.Fire("JournalChanged", pell)
	local afterOne = S.Character(pell, "all", "b")
	local firstAbsorbed = S.MatchCredits().absorbed
	Match(pell, 4, { t = played + 5000, instanceID = 529, duration = 300, hk = 2, kb = 0, deaths = 0, honor = 0 })
	Match(pell, 5, { t = played + 5060, instanceID = 529, duration = 30, hk = 1, kb = 0, deaths = 0, honor = 0 })
	U.ns.Fire("JournalChanged", pell)
	local afterTwo = S.Character(pell, "all", "b")
	Match(odalys, 3, { t = played + 20000, instanceID = 489, duration = 600, winner = 0, hk = 7, kb = 1, deaths = 4, honor = 150, lines = PellRow(0, 6, 3) })
	Match(pell, 6, { t = played + 19900, duration = 200, hk = 6, kb = 0, deaths = 2, honor = 0 })
	-- A match of another battleground left at that time is not that one, and
	-- a second scoreboard of Odalys's own is another match.
	Match(pell, 7, { t = played + 19950, instanceID = 529, duration = 100, hk = 2, kb = 0, deaths = 0, honor = 0 })
	Match(odalys, 4, { t = played + 20050, instanceID = 489, duration = 30, hk = 1, kb = 1, deaths = 0, honor = 20 })
	U.ns.Fire("JournalChanged", odalys)
	U.ns.Fire("JournalChanged", pell)
	local afterThree = S.Character(pell, "all", "b")
	check("a member on a teammate's scoreboard who left the match with none of its own counts once, with the scoreboard's row",
		afterOne.kills == 8 and afterOne.kb == 2 and afterOne.deaths == 1 and firstAbsorbed == 1,
		("%d kills, %d blows, %d deaths, %d taken"):format(afterOne.kills, afterOne.kb, afterOne.deaths, firstAbsorbed))
	check("two matches a member left within two minutes of each other both count", afterTwo.kills == 11, afterTwo.kills)
	check("a match closed from the journal is found on a teammate's scoreboard by its time",
		afterThree.kills == 19 and afterThree.deaths == 4 and S.MatchCredits().absorbed == 2
		and S.Character(odalys, "all", "b").kills == 18,
		("%d kills, %d deaths, %d taken"):format(afterThree.kills, afterThree.deaths, S.MatchCredits().absorbed))
	-- A record heard live is folded into what the stats keep of its journal:
	-- the same as reading the journal again, whatever the record is. One
	-- that comes before what was read is put in its place (1.0.14).
	local function Alike(here, there)
		if type(here) ~= "table" or type(there) ~= "table" then return here == there end
		for key, value in pairs(here) do
			if not Alike(value, there[key]) then return false end
		end
		for key in pairs(there) do
			if here[key] == nil then return false end
		end
		return true
	end
	local folder = Guid(83)
	local foldAt = reset - 70000
	local function HeardLive(seq, fields)
		fields.seq = seq
		local line = U.ns.Records.Encode(fields)
		local kept = U.ns.Records.Store(folder, seq, line, "author")
		U.ns.Fire("RecordStored", folder, seq, U.ns.Records.Decode(line), line)
		return kept
	end
	local function Kill(t, life, how, bucket)
		return { type = "K", t = t, bucket = bucket or "w", how = how, guild = guild, lifeHK = life, vtail = how ~= "unk" and how ~= "bg" and "6938-00FEED02" or nil,
			vname = how ~= "unk" and how ~= "bg" and "Varga Emberfang" or nil, mapID = 1424, x = 0.4, y = 0.5 }
	end
	local function Death(t, life)
		return { type = "D", t = t, bucket = "w", kkind = "p", ktail = "6938-00FEED02", kname = "Varga Emberfang", lifeHK = life, mapID = 1424 }
	end
	HeardLive(1, Kill(foldAt, 10, "kb"))
	local keptAggregate = S.AuthorAggregate(folder)
	local foldedBefore = U.counter("stats.folded")
	HeardLive(2, { type = "X", t = foldAt + 10, bucket = "u", fromHK = 10, toHK = 14 })
	HeardLive(3, Kill(foldAt + 20, 12, "kb"))
	HeardLive(4, Kill(foldAt + 30, 15, "unk"))
	HeardLive(5, Death(foldAt + 40, 15))
	HeardLive(6, Death(foldAt + 41, 15))
	HeardLive(7, { type = "M", t = foldAt + 2000, instanceID = 529, duration = 900, hk = 3, kb = 1, deaths = 1, honor = 50, lifeHK = 18, live = 0, lines = {} })
	HeardLive(8, Kill(foldAt + 3000, 19, "bg", "b"))
	HeardLive(10, Kill(foldAt + 8 * 86400, 21, "ast"))
	HeardLive(11, { type = "X", t = foldAt + 8 * 86400 + 10, bucket = "u", fromHK = 20, toHK = 25 })
	local sameTable = S.AuthorAggregate(folder) == keptAggregate
	local foldedNow = U.counter("stats.folded") - foldedBefore
	local numbers = S.Character(folder, "all", "all")
	S.Invalidate(folder)
	local readAgain = S.AuthorAggregate(folder)
	local readNumbers = S.Character(folder, "all", "all")
	check("a record heard live is folded into what the stats keep of its journal, and says what reading the journal says",
		sameTable and foldedNow == 9 and readAgain ~= keptAggregate and Alike(keptAggregate, readAgain) and Alike(numbers, readNumbers)
		and keptAggregate.repeated == 1 and keptAggregate.maxSeq == 11 and numbers.kills == 14 and numbers.deaths == 2,
		("%s, %d folded, %d kills, %d deaths, alike %s"):format(tostring(sameTable), foldedNow, numbers.kills, numbers.deaths,
			tostring(Alike(keptAggregate, readAgain))))
	foldedBefore = U.counter("stats.folded")
	local insertedBefore = U.counter("stats.pageInserted")
	HeardLive(9, Kill(foldAt + 4000, 20, "kb"))
	local put = S.AuthorAggregate(folder)
	numbers = S.Character(folder, "all", "all")
	S.Invalidate(folder)
	local anew = S.AuthorAggregate(folder)
	-- The counts after each kill have no order.
	table.sort(put.lifeKs)
	table.sort(anew.lifeKs)
	check("one that comes before what was read is put in its place: the journal is not read again, and the scores say what reading it says",
		U.counter("stats.folded") == foldedBefore and U.counter("stats.pageInserted") == insertedBefore + 1 and put == readAgain and put ~= anew
		and Alike(put, anew) and put.records == 11 and numbers.kills == 15 and Alike(numbers, S.Character(folder, "all", "all")),
		("%d kills, alike %s"):format(numbers.kills, tostring(Alike(put, anew))))
	local thisWeek = S.Players("week", "all")
	U.db().weekAnchor = U.db().weekAnchor - 7 * 86400
	local nextWeek = S.Players("week", "all")
	U.db().weekAnchor = U.db().weekAnchor + 7 * 86400
	S.Invalidate()
	check("at the weekly reset this week's ranking is another one, not the one kept", nextWeek ~= thisWeek)
	local ranking = S.Players("all", "all")
	U.ns.UI.Show()
	U.ns.UI.SetBucket("all")
	U.ns.UI.SetPeriod("all")
	U.ns.UI.SelectTab("players")
	local view = U.ns.UI.Frame().tabFrames.players.view
	view.sortKey, view.sortField, view.sortDesc = "deaths", nil, false
	view:Refresh()
	local inOrder = S.Players("all", "all") == ranking
	for index, row in ipairs(ranking) do
		if row.rank ~= index then inOrder = false end
	end
	check("sorting the list by a column leaves the ranking the stats keep in its order", inOrder and #ranking >= 2, #ranking)
	-- The hunt boards hold every enemy of the period: one far down the list,
	-- killed once and long ago, is found by its name too.
	local crowd = Guid(78)
	for index = 1, 320 do
		local line = ("K1;%d;%d;w;kb;6938-00FE%04X;%s;WARRIOR;Orc;30;1424;0.4;0.5;%s;%d;;F"):format(index, reset + 1000 + index, index,
			index == 1 and "Zzyrgath Lastling" or ("Grunt " .. index), guild, index)
		U.ns.Records.Store(crowd, index, line, "page")
	end
	U.ns.Fire("JournalChanged", crowd)
	U.ns.UI.SelectTab("hunt")
	local hunt = U.ns.UI.Frame().tabFrames.hunt
	hunt.filters.searchBox:SetText("zzyrg")
	local farDown = Rows(hunt.victims)
	check("the hunt tab finds an enemy far down the list, beyond the first three hundred",
		#hunt.victimRows > 320 and #farDown == 1 and farDown[1].row.data.name == "Zzyrgath Lastling"
		and hunt.victimRows[#hunt.victimRows].name == "Zzyrgath Lastling", #hunt.victimRows .. " rows, " .. #farDown .. " shown")
	Click(hunt.filters.reset)
	U.ns.UI.Hide()

	-- Everything the stats keep says what a fresh count says, and the enemy
	-- deaths of all time are what one list of every kill gives, as before 1.0.4.
	local function Near(here, there)
		if here.mapID == nil or here.mapID ~= there.mapID then return false end
		if here.x == nil or there.x == nil then return true end
		return math.abs(here.x - there.x) <= 0.03 and math.abs(here.y - there.y) <= 0.03
	end
	local function OneList(client)
		local items = {}
		for guid in pairs(client.ns.Records.Scope()) do
			client.ns.Records.Each(guid, function(entry)
				if entry.type == "K" and entry.bucket ~= "b" then items[#items + 1] = { t = entry.t, record = entry, author = guid } end
			end)
		end
		table.sort(items, function(left, right)
			if left.t ~= right.t then return left.t < right.t end
			return left.author < right.author
		end)
		local distinct, lastSeen = 0, {}
		for index, item in ipairs(items) do
			local entry = item.record
			if entry.vtail then
				local last = lastSeen[entry.vtail]
				if not last or item.t - last > 5 then distinct = distinct + 1 end
				lastSeen[entry.vtail] = item.t
			else
				local absorbed = false
				local j = index - 1
				while j >= 1 and item.t - items[j].t <= 5 do
					local other = items[j]
					if other.record.vtail or (other.author ~= item.author and Near(other.record, entry)) then
						absorbed = true
						break
					end
					j = j - 1
				end
				j = index + 1
				while not absorbed and j <= #items and items[j].t - item.t <= 5 do
					if items[j].record.vtail then absorbed = true end
					j = j + 1
				end
				if not absorbed then distinct = distinct + 1 end
			end
		end
		return distinct
	end
	local function Numbers(client)
		local stats = client.ns.Stats
		local parts = {}
		for _, period in ipairs(stats.PERIODS) do
			for _, bucket in ipairs(stats.BUCKETS) do
				local total = stats.Guild(period, bucket)
				parts[#parts + 1] = ("%s %s: %d %d %d %d"):format(period, bucket, total.kills, total.kb, total.deaths, total.distinct)
				for _, row in ipairs(stats.Players(period, bucket)) do
					parts[#parts + 1] = ("%s %s %s: %d %d %d"):format(period, bucket, tostring(row.name), row.kills, row.kb, row.deaths)
				end
				for _, row in ipairs(stats.Victims(period, bucket, nil, 500)) do
					parts[#parts + 1] = ("%s %s victim %s: %d %d"):format(period, bucket, row.tail, row.count, row.byCount)
				end
				for _, row in ipairs(stats.Killers(period, bucket, nil, 500)) do
					parts[#parts + 1] = ("%s %s killer %s: %d"):format(period, bucket, row.key, row.count)
				end
			end
			for _, row in ipairs(stats.Feed(15, "all", period)) do
				parts[#parts + 1] = ("%s feed %d %s"):format(period, row.t, row.author)
			end
		end
		table.sort(parts)
		return table.concat(parts, "\n")
	end
	local stale, miscounted, looked = {}, {}, 0
	for _, client in ipairs(Mock.clients) do
		if client.online and client.addon == Mock.ADDON then
			looked = looked + 1
			local kept = Numbers(client)
			client.ns.Stats.Invalidate()
			if kept ~= Numbers(client) then stale[#stale + 1] = client.name end
			local whole, byWeek = OneList(client), client.ns.Stats.Guild("all", "w").distinct
			if whole ~= byWeek then miscounted[#miscounted + 1] = ("%s %d/%d"):format(client.name, whole, byWeek) end
		end
	end
	check("what the stats keep is what a fresh count gives, for every member", looked >= 8 and #stale == 0, table.concat(stale, ", "))
	check("the enemy deaths of all time, counted week by week, are those of one list of every kill", #miscounted == 0,
		table.concat(miscounted, ", "))
	-- The latest of all time, cut at the limit, against the whole list.
	local latest, whole = A.ns.Stats.Feed(7, "all", "all"), {}
	for guid in pairs(A.db().authors) do
		local agg = A.ns.Stats.AuthorAggregate(guid)
		for _, item in ipairs(agg.kills) do whole[#whole + 1] = item end
		for _, item in ipairs(agg.deaths) do whole[#whole + 1] = item end
	end
	table.sort(whole, function(left, right)
		if left.t ~= right.t then return left.t > right.t end
		return left.author < right.author
	end)
	local sameFeed = #latest == math.min(7, #whole)
	for index, row in ipairs(latest) do
		if row.t ~= whole[index].t or row.author ~= whole[index].author or row.info == nil then sameFeed = false end
	end
	check("the latest kills and deaths of all time are the first of the whole list", sameFeed and #whole > 7, #latest .. " of " .. #whole)
end
Upkeep()

--------------------------------------------------------------------------------
section("The guild's announcements")
--------------------------------------------------------------------------------

-- A member allowed to publish writes an announcement in the board; the
-- guild holds it and hands it on; the members it is for are told until
-- they have looked at it or its event has passed. Played in a guild of its
-- own: the first rank, an officer, two members and a recruit.
local function Announcements()
	local guild = "Ember Vigil"
	local M = NewClient({ name = "Maelis Hartwell", guid = Guid(91), class = "PALADIN", guild = guild, lifetime = 10, rank = 0 })
	local O = NewClient({ name = "Orrin Blackmoor", guid = Guid(92), class = "WARRIOR", guild = guild, lifetime = 10, rank = 1 })
	local P = NewClient({ name = "Pia Lindqvist", guid = Guid(93), class = "MAGE", guild = guild, lifetime = 10, rank = 3 })
	local Q = NewClient({ name = "Quentin Ashby", guid = Guid(94), class = "PRIEST", guild = guild, lifetime = 10, rank = 3 })
	local Rh = NewClient({ name = "Rhea Castellan", guid = Guid(95), class = "ROGUE", guild = guild, lifetime = 10, rank = 4 })
	local roster = Mock.GuildRoster()
	for _, entry in ipairs({ { M, 0 }, { O, 1 }, { P, 3 }, { Q, 3 }, { Rh, 4 } }) do
		roster[#roster + 1] = { guid = entry[1].guid, rank = entry[2] }
	end
	Mock.SetGuildRoster(roster)
	local Tail = A.ns.Util.Tail
	O.login()
	P.login()
	Rh.login()
	advance(80)
	local function Unseen(client) return #client.ns.News.Unseen() end
	local function Lines(client, from)
		return CountSince(client, from, client.ns.L.NEWS_CHAT_ONE) + CountSince(client, from, (client.ns.L.NEWS_CHAT_MANY:gsub("^%%d ", "")))
	end
	local function ShownHas(client, id)
		for _, item in ipairs(client.ns.News.Shown()) do
			if item.id == id then return true end
		end
		return false
	end
	local function Hears(client, message, sender, channel)
		client.fire("CHAT_MSG_ADDON", "KBS", message, channel or "GUILD", sender)
	end
	local soon = Mock.Server() + 3 * 86400

	-- Who may publish, until the first rank says otherwise: the two first ranks.
	local refused, why = P.ns.News.Publish({ title = "Not mine to say", when = soon })
	check("the two first ranks publish until the first rank says otherwise, and nobody else", O.ns.News.CanPublish() == true
		and P.ns.News.CanPublish() == false and refused == nil and why == "right" and O.ns.News.Limit() == 1
		and P.ns.News.SetLimit(3) == false)
	local nothing, noTitle = O.ns.News.Publish({ title = "   ", when = soon })
	local past, noDate = O.ns.News.Publish({ title = "Yesterday's raid", when = Mock.Server() - 60 })
	local badLink, noLink = O.ns.News.Publish({ title = "A link", when = soon, link = "javascript:alert(1)" })
	check("an announcement needs a title, a date to come and a web address for a link", nothing == nil and noTitle == "title"
		and past == nil and noDate == "when" and badLink == nil and noLink == "link")

	-- The officer announces to the whole guild.
	local chatP, chatRh = #P.chat, #Rh.chat
	local body = "Meet at the docks.\nBring a ^ caret, a ~tilde, a ~n and 100% of your gear."
	local first = O.ns.News.Publish({ title = "Raid on the coast", when = soon, text = body, link = "https://discord.com/channels/1/2/3?x=~y" })
	advance(20)
	P.fire("GUILD_ROSTER_UPDATE")
	Rh.fire("GUILD_ROSTER_UPDATE")
	advance(2)
	local got = P.ns.News.Get(first.id)
	check("an announcement published reaches the members online as it was written", got ~= nil and got.title == "Raid on the coast"
		and got.text == body and got.link == "https://discord.com/channels/1/2/3?x=~y" and got.when == soon and got.rev == first.rev
		and got.by == Tail(O.guid) and got.ranks == nil and got.classes == nil, got and got.text)
	check("the members it is for are told once in the chat, its author is not", Unseen(P) == 1 and Unseen(Rh) == 1 and Unseen(O) == 0
		and Lines(P, chatP) == 1 and Lines(Rh, chatRh) == 1 and O.ns.News.IsSeen(first) == true,
		("%d %d %d, %d lines"):format(Unseen(P), Unseen(Rh), Unseen(O), Lines(P, chatP)))
	check("the minimap button blinks while one waits", P.ns.MinimapButton.registered == true and P.ns.MinimapButton.blinking == true
		and P.ns.MinimapButton.object.iconR ~= nil and P.ns.MinimapButton.object.iconR < 1.01 and O.ns.MinimapButton.blinking ~= true,
		tostring(P.ns.MinimapButton.registered) .. " " .. tostring(P.ns.MinimapButton.blinking))

	-- Whom it is for: a class, a rank, a role, a level.
	local mages = O.ns.News.Publish({ title = "Mages, a word", when = soon + 3600, classes = { MAGE = true } })
	local recruits = O.ns.News.Publish({ title = "Recruits' evening", when = soon + 7200, ranks = { [4] = true } })
	local healers = O.ns.News.Publish({ title = "Healers wanted", when = soon + 9000, roles = { H = true } })
	local veterans = O.ns.News.Publish({ title = "Level 70 only", when = soon + 9900, level = 70 })
	advance(40)
	check("an announcement for a class, a rank or a level is not shown nor told to the others", ShownHas(P, mages.id) and not ShownHas(Rh, mages.id)
		and ShownHas(Rh, recruits.id) and not ShownHas(P, recruits.id) and not ShownHas(P, veterans.id) and not ShownHas(Rh, veterans.id)
		and P.ns.News.Get(recruits.id) ~= nil and ShownHas(O, mages.id) and ShownHas(O, recruits.id) and ShownHas(O, veterans.id),
		("%d shown to the mage, %d to the recruit"):format(#P.ns.News.Shown(), #Rh.ns.News.Shown()))
	local inclusive = ShownHas(P, healers.id)
	P.ns.Identity.SetRole("D")
	local notHealer = not ShownHas(P, healers.id)
	P.ns.Identity.SetRole("H")
	check("an announcement for a role is told to a member who chose none, and not to one who chose another", inclusive and notHealer
		and ShownHas(P, healers.id))
	P.ns.Identity.SetRole(nil)
	check("the mage has three to look at, the recruit three, the author none", Unseen(P) == 3 and Unseen(Rh) == 3 and Unseen(O) == 0,
		("%d %d %d"):format(Unseen(P), Unseen(Rh), Unseen(O)))

	-- The board opens on the announcements while one waits; looking at one
	-- is what marks it seen.
	local tabBefore = P.db().settings.tab
	P.ns.UI.Show()
	advance(1)
	local board = P.ns.UI.Frame()
	local tab = board.tabFrames.news
	check("the board opens on the announcements while one waits, and keeps the tab the player chose for next time",
		P.ns.UI.State().tab == "news" and tab ~= nil and P.db().settings.tab == tabBefore, P.ns.UI.State().tab)
	check("the one shown first is looked at, the others still wait with a count on the tab", Unseen(P) == 2
		and tab.selected == first.id and tab.view.title:GetText() == "Raid on the coast" and tab.view.link.url == first.link
		and board.tabButtons.news.badge ~= nil and board.tabButtons.news.badge.count == 2 and board.tabButtons.news.badge:IsShown() == true
		and tab.rows[1].id == first.id and tab.rows[2].mark:IsShown() == true and tab.rows[1].mark:IsShown() ~= true
		and tab.newButton:IsShown() ~= true and tab.edit:IsShown() ~= true and tab.limit:IsShown() ~= true,
		("%d unseen, selected %s"):format(Unseen(P), tostring(tab.selected)))
	Click(tab.rows[2])
	local unmarkedAtOnce = tab.rows[2].mark:IsShown() ~= true and tab.rows[3].mark:IsShown() == true
	Click(tab.rows[3])
	advance(2)
	check("the one chosen is not marked as waiting, from the click on", unmarkedAtOnce)
	check("looked at one by one, nothing waits: no count, no blinking, the button in its own colours", Unseen(P) == 0
		and board.tabButtons.news.badge:IsShown() ~= true and P.ns.MinimapButton.blinking == false and P.ns.MinimapButton.object.iconR == 1,
		Unseen(P))
	P.ns.UI.Hide()
	P.ns.UI.SelectTab("players")
	P.ns.UI.Show()
	check("with nothing waiting the board opens where the player left it", P.ns.UI.State().tab == "players")
	P.ns.UI.Hide()

	-- A /reload says nothing again of what was looked at; a member who has
	-- not looked yet is reminded once at login.
	chatP, chatRh = #P.chat, #Rh.chat
	P.logout()
	P.login()
	Rh.logout()
	Rh.login()
	advance(30)
	check("a login says nothing of what was looked at, and reminds once of what still waits", Lines(P, chatP) == 0 and Lines(Rh, chatRh) == 1
		and Unseen(Rh) == 3 and Unseen(P) == 0, ("%d and %d lines"):format(Lines(P, chatP), Lines(Rh, chatRh)))

	-- A member who was offline gets them from whoever holds them, the
	-- author gone.
	advance(60)
	O.logout()
	local chatQ = #Q.chat
	Q.login()
	local arrived = Mock.advanceUntil(function() return Q.ns.News.Get(veterans.id) ~= nil and Q.ns.News.Get(first.id) ~= nil end, 240)
	advance(20)
	check("a member who logs in later is handed the announcements by another member, their author offline", arrived
		and Q.ns.News.Get(mages.id) ~= nil and Q.ns.News.Get(first.id).text == body and Unseen(Q) == 2 and Lines(Q, chatQ) >= 1
		and Q.counter("news.wanted") >= 5, ("%s, %d unseen, %d lines"):format(tostring(arrived), Unseen(Q), Lines(Q, chatQ)))
	-- A holder answers a member who holds less, unless another member said as
	-- much meanwhile. Two holders whose pauses end together both answer: put
	-- into Pia's ears, so that the order is ours.
	local function ListsSaid(client, since)
		local n = 0
		for index = since + 1, #network.sent do
			local sent = network.sent[index]
			if sent.from == client.name and sent.channel == "GUILD" and sent.text:sub(1, 2) == "L^" then n = n + 1 end
		end
		return n
	end
	local entries = {}
	for id, item in pairs(P.db().news[guild].items) do
		if item.when > Mock.Server() - 86400 then entries[#entries + 1] = ("%s=%d"):format(id, item.rev) end
	end
	local sinceLists, suppressedThen = #network.sent, P.counter("news.answerSuppressed")
	Hears(P, "L^0^1^1^", "Quentin Ashby")
	Hears(P, "L^0^1^1^" .. table.concat(entries, ","), "Rhea Castellan")
	advance(30)
	local keptQuiet = ListsSaid(P, sinceLists) == 0 and P.counter("news.answerSuppressed") == suppressedThen + 1
	-- What was heard is remembered for half a minute: after it, nobody said so.
	advance(45)
	sinceLists = #network.sent
	Hears(P, "L^0^1^1^", "Quentin Ashby")
	advance(30)
	check("a holder answers a member who holds less, and keeps quiet when another member said as much meanwhile",
		keptQuiet and ListsSaid(P, sinceLists) >= 1 and #entries >= 5 and P.counter("news.answerSuppressed") == suppressedThen + 1,
		("%s, %d list(s) said then"):format(tostring(keptQuiet), ListsSaid(P, sinceLists)))

	-- A correction: the latest writing wins, and is to look at again.
	O.login()
	advance(80)
	chatP = #P.chat
	local corrected = O.ns.News.Publish({ title = "Raid on the coast, an hour later", when = soon + 3600, text = body }, first.id)
	advance(20)
	check("a correction replaces the announcement and is told again", corrected.id == first.id and corrected.rev > first.rev
		and P.ns.News.Get(first.id).title == "Raid on the coast, an hour later" and P.ns.News.Get(first.id).when == soon + 3600
		and P.ns.News.Get(first.id).link == nil and Unseen(P) == 1 and Lines(P, chatP) == 1, Unseen(P))

	-- A removal reaches the members online, and one who was offline later.
	Q.logout()
	local removedNow = O.ns.News.Remove(mages.id)
	advance(20)
	check("an announcement removed is gone from the members' boards", removedNow == true and not ShownHas(P, mages.id)
		and P.ns.News.Get(mages.id).removed == true and not ShownHas(O, mages.id) and P.ns.News.Remove(first.id) == false)
	O.logout()
	Q.login()
	local goneLater = Mock.advanceUntil(function() return Q.ns.News.Get(mages.id).removed == true end, 240)
	check("and from the board of a member who was offline, once another member tells it", goneLater
		and Q.ns.News.Get(first.id).title == "Raid on the coast, an hour later")
	O.login()
	advance(80)

	-- An event that passes ends the notice, looked at or not.
	local shortly = O.ns.News.Publish({ title = "In ten minutes", when = Mock.Server() + 600 })
	advance(30)
	local waiting = Unseen(P)
	advance(700)
	check("an event that passes ends its notice, looked at or not, and stays on the board as past", waiting == 2 and Unseen(P) == 1
		and ShownHas(P, shortly.id) and P.ns.News.IsSeen(P.ns.News.Get(shortly.id)) == false,
		("%d then %d"):format(waiting, Unseen(P)))

	-- The player turns the telling off, and on again.
	P.ns.News.SetNotify(false)
	chatP = #P.chat
	local quiet = O.ns.News.Publish({ title = "Said to the deaf", when = soon })
	advance(20)
	local silenced = Unseen(P) == 0 and Lines(P, chatP) == 0 and P.ns.MinimapButton.blinking == false and ShownHas(P, quiet.id)
	P.ns.News.SetNotify(true)
	advance(2)
	check("a player who turned the telling off hears nothing and still finds the announcements on the board", silenced
		and Unseen(P) == 2 and P.ns.MinimapButton.blinking == true and P.db().settings.news == true, Unseen(P))

	-- The form, as the officer uses it.
	O.ns.UI.Show()
	O.ns.UI.SelectTab("news")
	local oTab = O.ns.UI.Frame().tabFrames.news
	local rowsBefore = #O.ns.News.Shown()
	Click(oTab.newButton)
	local form = oTab.form
	-- Six ranks of 68 px: two, six, then three to a line.
	local heights = {}
	for _, wide in ipairs({ 150, 500, 250 }) do
		form.rankHolder:SetWidth(wide)
		form.FillRanks()
		heights[#heights + 1] = ("%d+%d"):format(form.rankHolder:GetHeight(), form.well:GetHeight())
	end
	check("the lines the ranks take come out of the description's box: what follows them moves, the form keeps its height",
		table.concat(heights, " ") == "66+71 20+117 43+94", table.concat(heights, " "))
	form.title:SetText("Written in the form")
	form.text:SetText("Two lines\nof it.")
	form.link:SetText("https://discord.com/channels/9/8/7")
	form.day:SetText("31")
	form.month:SetText("02")
	form.hour:SetText("21")
	form.minute:SetText("00")
	Click(form.publish)
	local refusedDate = form.error:GetText() == O.ns.L.NEWS_ERROR_WHEN and #O.ns.News.Shown() == rowsBefore and form:IsShown() == true
	local eventAt = Mock.Server() + 5 * 86400
	form.day:SetText(os.date("%d", eventAt))
	form.month:SetText(os.date("%m", eventAt))
	form.hour:SetText(os.date("%H", eventAt))
	form.minute:SetText(os.date("%M", eventAt))
	Click(form.classButtons.ROGUE)
	Click(form.roleButtons.T)
	form.level:SetText("20")
	Click(form.publish)
	advance(20)
	local written = O.ns.News.Get(oTab.selected)
	local minute = eventAt - eventAt % 60
	check("the form refuses a date that does not exist and publishes what it holds", refusedDate and written ~= nil
		and written.title == "Written in the form" and written.text == "Two lines\nof it." and written.when == minute
		and written.classes.ROGUE == true and written.roles.T == true and written.level == 20 and written.ranks == nil
		and #O.ns.News.Shown() == rowsBefore + 1 and form:IsShown() ~= true and oTab.edit:IsShown() == true
		and ShownHas(Rh, written.id) and not ShownHas(P, written.id), written and written.title)
	Click(oTab.edit)
	local prefilled = form.title:GetText() == "Written in the form" and form.day:GetText() == os.date("%d", eventAt)
		and form.hour:GetText() == os.date("%H", eventAt) and form.level:GetText() == "20"
	form.title:SetText("Written in the form, corrected")
	Click(form.publish)
	advance(20)
	check("correcting from the board starts from what the announcement says", prefilled
		and Rh.ns.News.Get(written.id).title == "Written in the form, corrected" and Rh.ns.News.Get(written.id).classes.ROGUE == true)
	Click(oTab.remove)
	advance(20)
	check("and removing from the board takes it back", Rh.ns.News.Get(written.id).removed == true and not ShownHas(O, written.id))
	O.ns.UI.Hide()

	-- The first rank says who may publish; the rule gets around without it.
	Q.logout()
	M.login()
	advance(80)
	local set = M.ns.News.SetLimit(3)
	advance(15)
	local asMember = P.ns.News.Publish({ title = "From a member", when = soon })
	local asRecruit = Rh.ns.News.Publish({ title = "From a recruit", when = soon })
	advance(20)
	local theirs = M.ns.News.Get(recruits.id)
	check("a rank that may publish sees an announcement that is not for it, and is not told of it", theirs ~= nil
		and M.ns.News.ForMe(theirs) == false and ShownHas(M, recruits.id) and Unseen(M) >= 1
		and (function()
			for _, item in ipairs(M.ns.News.Unseen()) do
				if item.id == recruits.id then return false end
			end
			return true
		end)(), Unseen(M))
	check("the first rank names the last rank that may publish, and the guild follows", set == true and M.ns.News.Limit() == 3
		and P.ns.News.Limit() == 3 and asMember ~= nil and asRecruit == nil and ShownHas(Rh, asMember.id) and ShownHas(O, asMember.id),
		P.ns.News.Limit())
	M.logout()
	Q.login()
	local ruled = Mock.advanceUntil(function() return Q.ns.News.Limit() == 3 end, 240)
	advance(40)
	check("a member who was offline gets the rule from another member, the first rank offline", ruled and ShownHas(Q, asMember.id))
	M.login()
	advance(80)
	M.ns.UI.Show()
	M.ns.UI.SelectTab("news")
	local mTab = M.ns.UI.Frame().tabFrames.news
	local shownLimit = mTab.limit:IsShown() == true and mTab.limit.name:GetText() == "4. Scout"
	Click(mTab.limit.less)
	Click(mTab.limit.less)
	Click(mTab.limit.less)
	advance(15)
	check("with the right taken back, what its holders wrote shows nowhere", shownLimit and M.ns.News.Limit() == 0 and P.ns.News.Limit() == 0
		and P.ns.News.CanPublish() == false and not ShownHas(P, first.id) and not ShownHas(Rh, asMember.id) and Unseen(Rh) == 0
		and mTab.limit.name:GetText() == "1. Warlord", ("%s, limit %d, %d shown"):format(tostring(shownLimit), P.ns.News.Limit(), #P.ns.News.Shown()))
	Click(mTab.limit.more)
	advance(15)
	check("and given back, it shows again", P.ns.News.Limit() == 1 and ShownHas(P, first.id) and not ShownHas(Rh, asMember.id))
	M.ns.UI.Hide()
	local ruleAt = P.db().newsRules[guild].at
	Hears(P, ("T^%d^5^Prey"):format(ruleAt + 50), "Zaljin Darkspear")
	Hears(P, ("T^%d^5^Prey"):format(ruleAt - 50), "Rhea Castellan")
	Hears(P, ("T^%d^5^Prey"):format(Mock.Server() + 90000), "Rhea Castellan")
	Hears(P, ("T^%d^25^Prey"):format(ruleAt + 60), "Rhea Castellan")
	check("a rule said from outside the guild, older than the one held, dated ahead or naming no rank changes nothing",
		P.ns.News.Limit() == 1 and P.db().newsRules[guild].at == ruleAt, P.ns.News.Limit())
	-- Said on the guild channel: the first rank hears it too.
	Hears(P, ("T^%d^3^Captain"):format(ruleAt + 70), "Rhea Castellan")
	Hears(M, ("T^%d^3^Captain"):format(ruleAt + 70), "Rhea Castellan")
	local limitThen, whyThen = P.ns.News.Limit()
	check("a rule whose rank no longer carries the name it had rests: the first rank alone publishes until it is set again",
		limitThen == 0 and whyThen == "renamed" and not ShownHas(P, first.id), tostring(limitThen) .. " " .. tostring(whyThen))
	M.ns.News.SetLimit(1)
	advance(15)
	check("set again by the first rank, it holds", P.ns.News.Limit() == 1 and select(2, P.ns.News.Limit()) == nil and ShownHas(P, first.id))

	-- What a member sends is not trusted: who says it, who wrote it, every field.
	local oTail, rTail = Tail(O.guid), Tail(Rh.guid)
	local stamp = Mock.Server()
	local function Chunk(id, rev, payload, index, total)
		return ("N^%s^%d^%d^%d^%s"):format(id, rev, index or 1, total or 1, payload)
	end
	local held = function(id) return P.ns.News.Get(id) end
	local countedThen = { notMember = P.counter("news.notMember"), notWriter = P.counter("news.notWriter"), chunkBad = P.counter("news.chunkBad") }
	local unseenThen = Unseen(P)
	Hears(P, Chunk(oTail .. "." .. stamp, stamp, ("%s^%d^From outside^^^^^^"):format(oTail, soon)), "Zaljin Darkspear")
	Hears(P, Chunk(rTail .. "." .. stamp, stamp, ("%s^%d^From a recruit^^^^^^"):format(rTail, soon)), "Rhea Castellan")
	Hears(P, Chunk("6938-00FEED09." .. stamp, stamp, ("6938-00FEED09^%d^By a stranger^^^^^^"):format(soon)), "Rhea Castellan")
	Hears(P, Chunk(oTail .. "." .. (stamp + 1), stamp + 1, ("%s^%d^Out of its place^^^^^^"):format(oTail, soon), 3, 2), "Rhea Castellan")
	Hears(P, Chunk(oTail .. "." .. (stamp + 2), stamp + 2, ("%s^%d^Too many pieces^^^^^^"):format(oTail, soon), 1, 40), "Rhea Castellan")
	Hears(P, Chunk(oTail .. "." .. (stamp + 3), stamp + 3, ("%s^%d^In ten years^^^^^^"):format(oTail, soon + 3650 * 86400)), "Rhea Castellan")
	Hears(P, Chunk(oTail .. "." .. (stamp + 4), stamp + 90000, ("%s^%d^Written tomorrow^^^^^^"):format(oTail, soon)), "Rhea Castellan")
	check("an announcement said from outside the guild, written by a stranger, out of bounds or dated ahead is not kept",
		held(oTail .. "." .. stamp) == nil and held("6938-00FEED09." .. stamp) == nil and held(oTail .. "." .. (stamp + 1)) == nil
		and held(oTail .. "." .. (stamp + 2)) == nil and held(oTail .. "." .. (stamp + 3)) == nil and held(oTail .. "." .. (stamp + 4)) == nil
		and P.counter("news.notMember") == countedThen.notMember + 1 and P.counter("news.notWriter") == countedThen.notWriter + 1
		and P.counter("news.chunkBad") == countedThen.chunkBad + 2 and P.counter("news.bad.when") >= 1 and P.counter("news.bad.rev") >= 1)
	check("one written by a rank that may not publish is neither shown nor told, whoever hands it on",
		not ShownHas(P, rTail .. "." .. stamp) and not ShownHas(O, rTail .. "." .. stamp) and Unseen(P) == unseenThen, Unseen(P))
	-- Relayed by a member, written by the officer: kept, made plain and cut.
	local long = ("word "):rep(200)
	local payload = ("%s^%d^|cffff0000Red|r title^javascript:alert(1)^^^^^%s"):format(oTail, soon, long)
	local pieces = math.ceil(#payload / 180)
	for index = 1, pieces do
		Hears(P, Chunk(oTail .. "." .. (stamp + 5), stamp + 5, payload:sub((index - 1) * 180 + 1, index * 180), index, pieces), "Rhea Castellan")
	end
	local plain = held(oTail .. "." .. (stamp + 5))
	check("an announcement handed on by a member is kept with no escape code, no link that is not a web address, and a text cut to size",
		plain ~= nil and not plain.title:find("|", 1, true) and plain.title:find("Red", 1, true) ~= nil and plain.link == nil
		and #plain.text <= P.ns.News.TEXT_MAX and #plain.text > 500 and pieces >= 5, plain and plain.title)
	Hears(P, Chunk(oTail .. "." .. (stamp + 5), stamp + 5, ("%s^%d^An older copy^^^^^^"):format(oTail, soon)), "Rhea Castellan")
	check("a copy no newer than the one held changes nothing", held(oTail .. "." .. (stamp + 5)).title == plain.title)

	-- Dates as the form reads them, and one guild's announcements are its own.
	local News = O.ns.News
	local later = Mock.Server() + 40 * 86400
	local expected = os.time({ year = tonumber(os.date("%Y", later)), month = tonumber(os.date("%m", later)), day = tonumber(os.date("%d", later)),
		hour = 20, min = 30, sec = 0 })
	local earlier = Mock.Server() - 3 * 86400
	local nextYear = News.When(os.date("%d", earlier), os.date("%m", earlier), 12, 0)
	check("a day and a month name the next such date, this year or the one after, and no date that does not exist",
		News.When(os.date("%d", later), os.date("%m", later), 20, 30) == expected and News.When(31, 2, 20, 0) == nil
		and News.When(12, 13, 20, 0) == nil and News.When(12, 6, 24, 0) == nil and News.When("", "", "", "") == nil
		and nextYear ~= nil and nextYear > Mock.Server() + 300 * 86400, tostring(nextYear))
	local items = P.db().news[guild].items
	local longGone = Tail(O.guid) .. ".1700000000"
	items[longGone] = { id = longGone, rev = 1700000000, by = Tail(O.guid), when = Mock.Server() - 15 * 86400, title = "Long gone", text = "" }
	local recent = Tail(O.guid) .. ".1700000001"
	items[recent] = { id = recent, rev = 1700000001, by = Tail(O.guid), when = Mock.Server() - 5 * 86400, title = "Last week", text = "" }
	P.logout()
	P.login()
	advance(20)
	check("an event is kept two weeks after its date, then goes", P.ns.News.Get(longGone) == nil and P.ns.News.Get(recent) ~= nil
		and ShownHas(P, recent))
	local stores = 0
	for name in pairs(P.db().news) do
		stores = stores + 1
		if name ~= guild then stores = stores + 100 end
	end
	check("the announcements are kept with their guild, and another guild's members hear none of them", stores == 1
		and A.ns.News.Get(first.id) == nil and #A.ns.News.Shown() == 0 and A.counter("news.received") == 0, stores)
	check("the tab says who an announcement is for", (function()
		P.ns.UI.Show()
		P.ns.UI.SelectTab("news")
		local pTab = P.ns.UI.Frame().tabFrames.news
		pTab.selected = first.id
		P.ns.UI.Refresh()
		local everyone = pTab.view.meta:GetText() or ""
		pTab.selected = healers.id
		P.ns.UI.Refresh()
		local some = pTab.view.meta:GetText() or ""
		P.ns.UI.Hide()
		return everyone:find("Orrin Blackmoor", 1, true) ~= nil and everyone:find(P.ns.L.NEWS_FOR_ALL, 1, true) ~= nil
			and some:find(P.ns.L.ROLE_HEALER, 1, true) ~= nil and some:find(P.ns.L.NEWS_FOR_ALL, 1, true) == nil
	end)())
end
Announcements()

--------------------------------------------------------------------------------
section("Revives and the time alive before a death")
--------------------------------------------------------------------------------

-- How long a character had been alive again when it died: what a bounty
-- on a killer who waits by the body would count.
local function Revives()
	local function Counter(name) return A.counter("detect." .. name) end
	local function Die(killer)
		A.state.dead, A.state.ghost = true, false
		A.state.recap = killer and { { sourceName = killer.name, sourceGUID = killer.guid, sourceFlags = 0x548, spellName = "Frappe" } }
			or { { sourceName = "Chok'sul", sourceGUID = "Creature-0-1234-0-1-2738-0000ABCD", sourceFlags = 0xA48 } }
		A.state.recapReadyAt = Mock.Now()
		local held = #Journal(A)
		A.fire("PLAYER_DEAD")
		advance(6)
		return #Journal(A) > held and Last(A) or nil
	end
	local function Release()
		A.state.dead, A.state.ghost = false, true
		A.fire("PLAYER_ALIVE")
	end
	local function Unghost()
		A.state.ghost = false
		A.fire("PLAYER_UNGHOST")
	end
	local function Raised()
		A.state.dead = false
		A.fire("PLAYER_ALIVE")
	end
	local vexa = HORDE[6]

	-- A death with no revive known after the one before: nothing said.
	A.ns.Db.Character(A.guid).revivedAt = nil
	local died = Die(vexa)
	check("a death with no revive known since the one before says nothing of the time alive", died ~= nil and died.alive == nil)

	-- Released, then back from the ghost: the spirit's release is no revive.
	local released, ghost = Counter("released"), Counter("revive.ghost")
	Release()
	advance(30)
	check("releasing the spirit is no revive", Counter("released") == released + 1 and A.ns.Db.Character(A.guid).revivedAt == nil)
	Unghost()
	advance(40)
	died = Die(vexa)
	check("back from the ghost, a death 40 s later says 40 s alive", Counter("revive.ghost") == ghost + 1
		and died ~= nil and died.alive == 40, died and tostring(died.alive))
	check("the time alive travels in the died and is read back", Records.Decode(Records.EncodeDeath(died)).alive == 40
		and Records.Decode(Records.EncodeDeath(died)).ksex == 2 and Records.Validate(died) == true)

	-- Raised before releasing, the count survives a reload: 5 s before it,
	-- 7 s after.
	local raised = Counter("revive.raised")
	Raised()
	advance(5)
	A.logout()
	A.login()
	advance(7)
	died = Die(HORDE[1])
	check("raised where it fell, a death after a reload counts from the revive", Counter("revive.raised") == raised + 1
		and died ~= nil and died.alive == 12, died and tostring(died.alive))

	-- One revive per death: a second event without a death changes nothing.
	Raised()
	local at = A.ns.Db.Character(A.guid).revivedAt
	advance(3)
	local ignored = Counter("reviveIgnored")
	A.fire("PLAYER_UNGHOST")
	check("a second revive without a death is ignored", Counter("reviveIgnored") == ignored + 1
		and A.ns.Db.Character(A.guid).revivedAt == at)

	-- A creature's death starts a new wait: the revive before it is not the
	-- one a later death counts from.
	check("a death to a creature is not recorded", Die(nil) == nil)
	Release()
	advance(20)
	died = Die(vexa)
	check("a death after a creature's, with no revive since, says nothing", died ~= nil and died.alive == nil)

	-- Alive for more than an hour: nothing of camping, nothing written.
	raised = Counter("revive.raised")
	Raised()
	check("raised again after the death that followed", Counter("revive.raised") == raised + 1)
	advance(3601)
	died = Die(HORDE[1])
	local author = A.db().authors[A.guid]
	local stored = author.log[author.head] or ""
	check("alive for more than an hour, nothing is written", died ~= nil and died.alive == nil
		and stored:match("^" .. ("[^;]*;"):rep(17) .. "([^;]*)") == "", stored)
	local decoded = Records.Decode("D1;1;100;w;;Void;;;e;;;;;5;;;;99999")
	check("a time alive out of bounds from another client reads as none", decoded ~= nil and decoded.alive == nil and decoded.kname == "Void")
	Raised()
	A.state.dead, A.state.ghost, A.state.recap = nil, nil, nil
end
Revives()

--------------------------------------------------------------------------------
section("PvP deaths only")
--------------------------------------------------------------------------------

-- A death is a PvP one when an enemy player or a pet dealt the blow, or,
-- when a creature, the world or the character itself dealt it, when an
-- enemy hit within the ten seconds before. Deaths to the character's own
-- blow written by older versions are left out everywhere.
do
local function PvpDeathsOnly()
	local Util = A.ns.Util
	local function Counter(name) return A.counter("detect." .. name) end
	local RAPTOR = { guid = "Creature-0-1234-0-1-685-0000ABCD", name = "Raptor de Strangleronce", flags = 0xA48 }
	local PET = { guid = "Pet-0-1234-1-0000ABA1", name = "Croc", flags = 0x1148 }
	local horde = HORDE[2]
	local function Hit(at, source, spell, extra)
		local event = { timestamp = at, amount = 300, event = "SPELL_DAMAGE", spellName = spell, destGUID = A.guid }
		if source == "fall" then
			event.event = "ENVIRONMENTAL_DAMAGE"
		elseif source == "self" then
			event.sourceGUID, event.sourceName, event.sourceFlags = A.guid, A.state.name, 0x511
		else
			event.sourceGUID, event.sourceName, event.sourceFlags = source.guid, source.name, source.flags or 0x548
		end
		for key, value in pairs(extra or {}) do event[key] = value end
		return event
	end
	local function Die(recap)
		A.state.recap = recap
		A.state.recapReadyAt = Mock.Now()
		local held = #Journal(A)
		A.fire("PLAYER_DEAD")
		advance(12)
		return #Journal(A) > held and Last(A) or nil
	end

	local died = Die({ Hit(1000, RAPTOR, "Morsure"), Hit(998, RAPTOR, "Morsure"), Hit(994, horde, "Horion de givre") })
	check("a death to a creature 6 s after an enemy's hit is that enemy's: named, with its spell, the blow's kind and the seconds",
		died ~= nil and died.kkind == "p" and died.ktail == Util.Tail(horde.guid) and died.kname == horde.name
		and died.spell == "Horion de givre" and died.via == "n" and died.after == 6 and Counter("deathAfterHit.n") == 1,
		died and ("%s %s %s"):format(tostring(died.kname), tostring(died.via), tostring(died.after)) or "nothing")
	local trail = A.db().debug.deaths or {}
	local last = trail[#trail] or {}
	check("the deaths' trail says what the recap gave", last.verdict == "after" and last.blow == "npc" and last.after == 6
		and last.stamped == true and last.events == 3)
	local encoded = Records.EncodeDeath(died or {})
	check("the blow's kind and the seconds travel in the record, after the time alive", Records.Decode(encoded).via == "n"
		and Records.Decode(encoded).after == 6 and Records.Decode(encoded).ksex == 2
		and select(2, encoded:gsub(";", "")) == 28, encoded)
	check("a blow's kind or a time this version does not know reads as none",
		Records.Decode("D1;1;100;w;6938-0000AAAA;Vex;;;p;;;;;5;;;;;x;3").via == nil
		and Records.Decode("D1;1;100;w;6938-0000AAAA;Vex;;;p;;;;;5;;;;;n;11").after == nil
		and Records.Decode("D1;1;100;w;6938-0000AAAA;Vex;;;p;;;;;5;;;;;n;11").via == "n")

	died = Die({ Hit(2000, "fall"), Hit(1997.4, PET, "Griffure") })
	check("a fall 3 s after a pet's hit is the pet's", died ~= nil and died.kkind == "e" and died.kname == "Croc"
		and died.via == "e" and died.after == 3, died and tostring(died.after) or "nothing")
	died = Die({ Hit(2500, "self", nil, { event = "ENVIRONMENTAL_DAMAGE" }), Hit(2498, horde, "Trait de glace") })
	check("drowning, which names the character as its source, is the world's", died ~= nil and died.via == "e" and died.after == 2)

	local notPvp = Counter("deathNotPvp.self")
	died = Die({ Hit(3000, "self", "Malédiction des épines"), Hit(2999, RAPTOR, "Morsure") })
	check("a death to the character's own blow with no enemy around is not recorded", died == nil
		and Counter("deathNotPvp.self") == notPvp + 1)
	died = Die({ Hit(4000, "self", "Malédiction des épines"), Hit(3990.4, horde, "Trait de glace") })
	check("its own blow 9.6 s after an enemy's hit is the enemy's, 10 s after", died ~= nil and died.via == "s"
		and died.after == 10 and died.ktail == Util.Tail(horde.guid) and died.spell == "Trait de glace")
	notPvp = Counter("deathNotPvp.npc")
	died = Die({ Hit(5000, RAPTOR, "Morsure"), Hit(4989.5, horde, "Trait de glace") })
	check("an enemy's hit 10.5 s before a creature's blow is too old: no PvP death", died == nil
		and Counter("deathNotPvp.npc") == notPvp + 1)
	died = Die({ Hit(6000, horde, "Trait de glace"), Hit(5999, RAPTOR, "Morsure") })
	check("an enemy's blow is a plain PvP death, whatever hit before", died ~= nil and died.via == nil and died.after == nil
		and died.ktail == Util.Tail(horde.guid))
	died = Die({ Hit(nil, RAPTOR, "Morsure"), Hit(nil, horde, "Trait de glace") })
	check("with no time in the recap, a creature's blow is tied to no enemy: no PvP death", died == nil)

	-- The recap of the death before still there at the next death: the new
	-- one is waited for, and a recap never replaced writes nothing.
	local stale = Counter("recapStale")
	local recap = { Hit(7000, horde, "Trait de glace") }
	local first = Die(recap)
	A.state.recap = recap
	A.state.recapReadyAt = Mock.Now()
	local held = #Journal(A)
	A.fire("PLAYER_DEAD")
	advance(2)
	local waited = #Journal(A) == held
	A.state.recap = { Hit(7100, RAPTOR, "Morsure"), Hit(7095, HORDE[3], "Lame"), Hit(7093, horde, "Trait de glace") }
	advance(10)
	died = #Journal(A) > held and Last(A) or nil
	check("the recap of the death before is not read again: the new one is waited for, and the latest enemy's hit names the killer",
		first ~= nil and waited
		and died ~= nil and died.ktail == Util.Tail(HORDE[3].guid) and died.via == "n" and died.after == 5
		and Counter("recapStale") == stale)
	held = #Journal(A)
	A.state.recapReadyAt = Mock.Now()
	A.fire("PLAYER_DEAD")
	advance(12)
	check("a recap never replaced writes nothing", #Journal(A) == held and Counter("recapStale") == stale + 1)
	A.state.recap = nil

	-- Deaths to the member's own blow, written by versions before 1.0.7:
	-- no death, no killer, no feed line, in any member's journal.
	local settings = A.db().settings
	local feedWas, tabWas = settings.killfeed, settings.killfeedTab
	settings.killfeed, settings.killfeedTab = true, false
	local was = A.ns.Stats.AuthorAggregate(A.guid)
	local deaths, selfDeaths, lines = #was.deaths, was.selfDeaths, A.counter("killfeed.lines")
	local own = Util.Tail(A.guid)
	A.ns.Records.AppendOwn({ type = "D", t = Mock.Server(), bucket = "w", kkind = "p", ktail = own, kname = A.state.name,
		kclass = "HUNTER", krace = "Human", spell = "Sacoche de potions", mapID = 1424, x = 0.5, y = 0.5 })
	advance(1)
	local after = A.ns.Stats.AuthorAggregate(A.guid)
	local listed = false
	for _, killer in ipairs(A.ns.Stats.Killers("all", "all")) do
		if killer.tail == own then listed = true end
	end
	check("a death to the member's own blow from an older version counts nowhere: no death, no killer, no line",
		#after.deaths == deaths and after.selfDeaths == selfDeaths + 1 and not listed
		and A.counter("killfeed.lines") == lines, ("%d deaths, %d lines"):format(#after.deaths - deaths, A.counter("killfeed.lines") - lines))
	A.ns.Records.AppendOwn({ type = "D", t = Mock.Server(), bucket = "w", kkind = "p", ktail = Util.Tail(horde.guid),
		kname = horde.name, kclass = "SHAMAN", krace = "Troll", spell = "Horion de terre", mapID = 1424, x = 0.5, y = 0.5 })
	advance(1)
	check("while a death to an enemy still counts and gets its line", #A.ns.Stats.AuthorAggregate(A.guid).deaths == deaths + 1
		and A.counter("killfeed.lines") == lines + 1)
	-- A pet's blow whose owner the record names is the owner's: it counts on
	-- the owner's score, and the line gives that score (1.0.10). Seconds
	-- later than the owner's own blow: within Stats.REPEAT_WINDOW the same
	-- culprit twice is the doubled PLAYER_DEAD, counted once.
	advance(5)
	local chatFrom, enemyTail = #A.chat, Util.Tail(horde.guid)
	A.ns.Records.AppendOwn({ type = "D", t = Mock.Server(), bucket = "w", kkind = "e", kname = "Crocs", otail = enemyTail,
		oname = horde.name, oclass = "SHAMAN", orace = "Troll", spell = "Morsure", mapID = 1424, x = 0.5, y = 0.5 })
	advance(1)
	local scored = A.ns.Stats.AuthorAggregate(A.guid)
	local ownerEntry = scored.killers[enemyTail] or {}
	local petLine = A.chat[#A.chat]
	local wanted = ("(%d-%d)"):format(scored.victims[enemyTail] and scored.victims[enemyTail].count or 0, ownerEntry.count or -1)
	check("a death to a pet whose owner the record names goes on the owner's score, and its line gives it", #A.chat == chatFrom + 1
		and ownerEntry.byPet == 1 and ownerEntry.petName == "Crocs" and type(petLine) == "string"
		and petLine:find(A.ns.L.KILLFEED_PET_OF:format(""), 1, true) ~= nil
		and petLine:find(horde.name, 1, true) ~= nil and petLine:find(wanted, 1, true) ~= nil,
		("%d new: %s || %s %s %s"):format(#A.chat - chatFrom, table.concat({ unpack(A.chat, chatFrom + 1) }, " || "), wanted,
		tostring(ownerEntry.count), tostring(ownerEntry.byPet)))
	settings.killfeed, settings.killfeedTab = feedWas, tabWas
	local theirs = { type = "D", kkind = "p", ktail = Util.Tail(B.guid) }
	check("the rule is the journal's own: a member's tail is no PvP killer in that member's journal only",
		Records.NotPvp(theirs, B.guid) == true and Records.NotPvp(theirs, A.guid) == false
		and Records.NotPvp({ type = "K", vtail = Util.Tail(B.guid) }, B.guid) == false)
end
PvpDeathsOnly()
end

--------------------------------------------------------------------------------
section("The sex and the guild of whom we kill and who kills us")
--------------------------------------------------------------------------------

-- Since 1.0.7 a kill writes its victim's sex and guild, a death its
-- killer's, and a profile its character's sex. The guild comes from the
-- unit, a look a moment before, or the book of the week; versions before
-- read the same records as they always did.
do
local function SexAndGuild()
	local Identity, Util, Board, R = A.ns.Identity, A.ns.Util, A.ns.Stats, A.ns.Records
	local function Kill(victim)
		A.fire("PARTY_KILL", A.guid, victim.guid)
		A.fire("UNIT_DIED", victim.guid)
		GainHK(A)
		advance(5)
		return Last(A)
	end
	local function Die(killer)
		A.state.dead, A.state.ghost = true, false
		A.state.recap = { { sourceName = killer.name, sourceGUID = killer.guid, sourceFlags = 0x548, spellName = "Colère" } }
		A.state.recapReadyAt = Mock.Now()
		local held = #Journal(A)
		A.fire("PLAYER_DEAD")
		advance(6)
		A.state.dead = false
		return #Journal(A) > held and Last(A) or nil
	end
	local function Head()
		local own = A.db().authors[A.guid]
		return own.log[own.head] or ""
	end
	local victim, killer = HORDE[5], HORDE[3]
	local vFacts, kFacts = Mock.players[victim.guid], Mock.players[killer.guid]
	vFacts.sex, vFacts.guild = 3, "Les Crocs Noirs"
	A.state.target = nil

	-- Seen on its nameplate, gone by the kill: the look of a moment before.
	A.state.nameplates = { nameplate1 = victim.guid }
	A.fire("NAME_PLATE_UNIT_ADDED", "nameplate1")
	A.state.nameplates = nil
	local seen = A.counter("detect.victimGuild.seen")
	local hit = Kill(victim)
	local tail = Util.Tail(victim.guid)
	check("a victim seen on its nameplate a moment before has its sex and guild in the kill", hit.type == "K"
		and hit.vtail == tail and hit.vsex == 3 and hit.vguild == "Les Crocs Noirs"
		and A.counter("detect.victimGuild.seen") == seen + 1, ("%s %s"):format(tostring(hit.vsex), tostring(hit.vguild)))
	local raw = Head()
	local base = raw:match("^(" .. ("[^;]*;"):rep(16) .. "[^;]*);")
	check("the two come after the seventeen fields a version before reads, which read the same, and its author's level after them", base ~= nil
		and select(2, raw:gsub(";", "")) == 19 and raw:sub(-#";3;Les Crocs Noirs;60") == ";3;Les Crocs Noirs;60"
		and R.Decode(base).vsex == nil and R.Decode(base).vtail == hit.vtail and R.Decode(base).lifeHK == hit.lifeHK
		and R.Decode(base).vname == hit.vname and R.Decode(base).guild == hit.guild and R.Decode(base).vcon == hit.vcon, raw)
	check("and the book keeps the guild for the week", A.db().enemyGuilds[tail] ~= nil and A.db().enemyGuilds[tail].g == "Les Crocs Noirs"
		and Identity.BookedGuild(tail) == "Les Crocs Noirs")

	-- Minutes later, no unit, the look forgotten: the book says it.
	advance(400)
	local booked = A.counter("detect.victimGuild.book")
	hit = Kill(victim)
	check("minutes later, with no unit and no look, the book names the guild", hit.vguild == "Les Crocs Noirs"
		and A.counter("detect.victimGuild.book") == booked + 1)
	-- More than a week after it was last seen in it: nothing.
	local bookEntry = A.db().enemyGuilds[tail]
	if bookEntry then bookEntry.t = Util.Now() - Identity.GUILD_BOOK_FOR - 60 end
	local none = A.counter("detect.victimGuild.none")
	advance(400)
	hit = Kill(victim)
	check("more than a week after it was last seen in it, the guild is not written", hit.vguild == nil and hit.vsex == 3
		and Identity.BookedGuild(tail) == nil and A.counter("detect.victimGuild.none") == none + 1
		and Head():sub(-6) == ";3;;60", Head())

	-- A sex the client does not know, a guild it keeps secret: none.
	vFacts.sex, vFacts.guild = 1, SECRET
	A.state.target = victim.guid
	hit = Kill(victim)
	A.state.target = nil
	check("a sex the client does not know and a secret guild are written as nothing", hit.vsex == nil and hit.vguild == nil
		and select(2, Head():gsub(";", "")) == 19 and Head():sub(-5) == ";;;60", Head())
	vFacts.sex, vFacts.guild = nil, nil

	-- Killed by a player in a guild: its sex and guild after every field of 1.0.7.
	kFacts.sex, kFacts.guild = 3, "Corne Brisée"
	A.state.target = killer.guid
	local fell = Die(killer)
	A.state.target = nil
	raw = Head()
	check("a death writes its killer's sex and guild, then its author's level", fell ~= nil and fell.ksex == 3 and fell.kguild == "Corne Brisée"
		and raw:sub(-#";3;Corne Brisée;60") == ";3;Corne Brisée;60" and select(2, raw:gsub(";", "")) == 28, raw)
	check("read back the same, the fields before them as they were", R.Validate(fell) == true
		and R.Decode(R.EncodeDeath(fell)).kguild == "Corne Brisée" and R.Decode(R.EncodeDeath(fell)).ksex == 3
		and R.Decode(raw:match("^(" .. ("[^;]*;"):rep(25) .. "[^;]*);")).ksex == nil
		and R.Decode(raw:match("^(" .. ("[^;]*;"):rep(25) .. "[^;]*);")).kname == killer.name
		and R.Decode(raw:match("^(" .. ("[^;]*;"):rep(25) .. "[^;]*);")).otail == nil)
	check("a death or a kill that knows neither keeps the text it always had", select(2, R.EncodeDeath({ type = "D", seq = 1, t = 100,
		bucket = "w", ktail = Util.Tail(killer.guid), kname = killer.name, kkind = "p", lifeHK = 5 }):gsub(";", "")) == 16
		and select(2, R.EncodeKill({ type = "K", seq = 1, t = 100, bucket = "w", how = "kb", vtail = tail, lifeHK = 5 }):gsub(";", "")) == 16)
	check("a sex that is no sex is refused", select(2, R.Validate({ type = "K", seq = 1, t = 100, bucket = "w", how = "kb",
		vtail = tail, lifeHK = 5, vsex = 5 })) == "sex"
		and R.Decode(("K1;1;100;w;kb;%s;X Y;MAGE;Orc;30;;;;;5;;;7;Somewhere"):format(tail)).vsex == nil
		and R.Decode(("K1;1;100;w;kb;%s;X Y;MAGE;Orc;30;;;;;5;;;7;Somewhere"):format(tail)).vguild == "Somewhere")
	kFacts.sex, kFacts.guild = nil, nil

	-- What the board knows of them, from the latest record that says it.
	local victimRow, killerRow
	for _, row in ipairs(Board.Victims("all", "all")) do if row.tail == tail then victimRow = row end end
	for _, row in ipairs(Board.Killers("all", "all")) do if row.tail == Util.Tail(killer.guid) then killerRow = row end end
	check("the hunting boards know the sex and the last guild of whom they list", victimRow ~= nil and victimRow.sex == 3
		and victimRow.guild == "Les Crocs Noirs" and killerRow ~= nil and killerRow.sex == 3 and killerRow.guild == "Corne Brisée",
		victimRow and ("%s %s"):format(tostring(victimRow.sex), tostring(victimRow.guild)))

	-- Our own sex in the profile; a profile of a version before says none.
	A.state.sex = 3
	Identity.Refresh()
	local ownSheet = R.OwnProfile()
	local line = R.EncodeProfile(ownSheet)
	check("the profile says the character's sex, after the main", ownSheet.sex == 3 and line:sub(-2) == ";3"
		and R.DecodeProfile(line).sex == 3 and Board.AuthorInfo(A.guid).sex == 3, line)
	check("a profile of a version before, or with something else there, says none",
		R.DecodeProfile("P1;Aldric Stormhand;HUNTER;Human;Ashbringer;5e7c1d90;Aldric;60;500;512;1.0.6;H;-").sex == nil
		and R.DecodeProfile("P1;Aldric Stormhand;HUNTER;Human;Ashbringer;5e7c1d90;Aldric;60;500;512;1.0.7;H;-;7").sex == nil
		and R.DecodeProfile("P1;Aldric Stormhand;HUNTER;Human;Ashbringer;5e7c1d90;Aldric;60;500;512;1.0.7;H;-;3").main == false)
	A.state.sex = nil
	Identity.Refresh()
	R.OwnProfile()

	-- The book holds so many players at most, the latest seen kept.
	local book = A.db().enemyGuilds
	for index = 1, Identity.GUILD_BOOK_CAP + 10 do
		Identity.BookGuild(("9999-%08X"):format(index), "Guild " .. index)
	end
	local held, last = 0, ("9999-%08X"):format(Identity.GUILD_BOOK_CAP + 10)
	for _ in pairs(book) do held = held + 1 end
	check("the book never holds more than its cap, and keeps the last one seen", held <= Identity.GUILD_BOOK_CAP
		and held > Identity.GUILD_BOOK_CAP / 2 and book[last] ~= nil and book[last].g == "Guild " .. (Identity.GUILD_BOOK_CAP + 10), held)
	for key in pairs(book) do
		if key:match("^9999%-") then book[key] = nil end
	end
end
SexAndGuild()
end

--------------------------------------------------------------------------------
section("The guild's event log, kept by the officers")
--------------------------------------------------------------------------------

-- Officers' clients read the guild's event log, keep every line and hand
-- each other what they lack: the first rank's client ends up with lines it
-- never read, from an officer it never met, through another. Played in a
-- guild of its own: the first rank, two officers and a member.
do
-- The guild log as this version keeps it, whatever changed it last: each
-- line one string that reads back to itself, once; each number of each line
-- in the index, each entry of the index a line of the log, each journal's
-- range its lowest and highest number; every gap mark what the lines say
-- now (worked out here apart, line after line); nothing left decoded
-- between two operations. For one guild, on each client given.
local function LogKeptRight(guild, ...)
	local function Upvalue(fn, name)
		for index = 1, 255 do
			local key, value = debug.getupvalue(fn, index)
			if not key then return nil end
			if key == name then return value end
		end
	end
	-- A variable of the file, through any function that holds it, however
	-- deep: whatever a change to one function leaves of the path to it.
	local function Find(fn, name, seen)
		if type(fn) ~= "function" or seen[fn] then return false end
		seen[fn] = true
		for index = 1, 255 do
			local key, value = debug.getupvalue(fn, index)
			if not key then return false end
			if key == name then return true, value end
			local hit, held = Find(value, name, seen)
			if hit then return true, held end
		end
		return false
	end
	for _, client in ipairs({ ... }) do
		local GL = client.ns.GuildLog
		local who = client.name .. ": "
		local logs = client.db().guildLog
		local store = logs and logs[guild]
		if type(store) ~= "table" then return false, who .. "no log" end
		if store.events ~= nil then return false, who .. "lines left as tables" end
		local where, decoded = {}, {}
		for position, kept in ipairs(store.lines) do
			local event = type(kept) == "string" and GL.DecodeLine(kept)
			if not event then return false, who .. "line " .. position .. " does not read" end
			if GL.EncodeLine(event) ~= kept then return false, who .. "line " .. position .. " is not as it would be written" end
			if where[kept] then return false, who .. "line " .. position .. " twice" end
			where[kept], decoded[position] = position, event
		end
		local indexes = Upvalue(Upvalue(Upvalue(GL.Say, "Entries"), "Index"), "indexes")
		if not indexes then return false, who .. "no index table" end
		local index = indexes[store]
		if index then
			local held = 0
			for position, event in ipairs(decoded) do
				for acc, seq in pairs(event.ids) do
					held = held + 1
					local numbers = index.byId[acc]
					if not numbers or numbers[seq] ~= store.lines[position] then
						return false, ("%sline %d: %s=%d not in the index"):format(who, position, acc, seq)
					end
				end
			end
			local entries = 0
			for acc, numbers in pairs(index.byId) do
				local low, head
				for seq, kept in pairs(numbers) do
					entries = entries + 1
					if not where[kept] then return false, who .. "an entry of the index names no line" end
					low, head = math.min(low or seq, seq), math.max(head or seq, seq)
				end
				local range = index.range[acc]
				if not range or range.low ~= low or range.head ~= head then return false, who .. "a numbers's range is wrong" end
			end
			for acc in pairs(index.range) do
				if not index.byId[acc] then return false, who .. "a range for no numbers" end
			end
			if entries ~= held then return false, ("%s%d entries in the index for %d numbers"):format(who, entries, held) end
		end
		local merged = store.merged or {}
		local function RunsOn(runs, from, to)
			if to == from + 1 then return true end
			for i = 1, runs and #runs or 0, 2 do
				if from + 1 >= runs[i] and from + 1 <= runs[i + 1] then return runs[i + 1] >= to - 1 end
			end
			return false
		end
		for position, event in ipairs(decoded) do
			local gap
			if position > 1 then
				gap = true
				for acc, seq in pairs(event.ids) do
					local was = decoded[position - 1].ids[acc]
					if was and was < seq and RunsOn(merged[acc], was, seq) and not (store.starts[acc] and store.starts[acc][seq]) then
						gap = nil
					end
				end
			end
			if (gap == true) ~= (event.gap == true) then return false, ("%sline %d: gap mark %s, the lines say %s"):format(who, position,
				tostring(event.gap == true), tostring(gap == true)) end
			-- A number dropped as a copy is held by no line.
			for acc, seq in pairs(event.ids) do
				local runs = merged[acc]
				for i = 1, runs and #runs or 0, 2 do
					if seq >= runs[i] and seq <= runs[i + 1] then
						return false, ("%sline %d: %s=%d held, and dropped as a copy"):format(who, position, acc, seq)
					end
				end
			end
		end
		local holds, unflushed = Find(GL.Read, "op", {})
		if not holds then return false, who .. "no operation's cache found" end
		if unflushed ~= nil then return false, who .. "lines left decoded after an operation" end
		if store.count ~= nil and store.count ~= #store.lines and store.asOf ~= nil then
			return false, ("%scount %d for %d lines"):format(who, store.count, #store.lines)
		end
	end
	return true
end

local function GuildLogs()
	local guild = "Hollow Crown"
	local Ys = NewClient({ name = "Ysolde Marrow", guid = Guid(301), class = "PRIEST", guild = guild, lifetime = 10, rank = 0 })
	local To = NewClient({ name = "Tobin Ashgrove", guid = Guid(302), class = "WARRIOR", guild = guild, lifetime = 10, rank = 1 })
	local Wr = NewClient({ name = "Wren Halloway", guid = Guid(303), class = "ROGUE", guild = guild, lifetime = 10, rank = 2 })
	local Il = NewClient({ name = "Ilse Carrow", guid = Guid(304), class = "MAGE", guild = guild, lifetime = 10, rank = 3 })
	local roster = Mock.GuildRoster()
	for _, entry in ipairs({ { Ys, 0 }, { To, 1 }, { Wr, 2 }, { Il, 3 } }) do
		roster[#roster + 1] = { guid = entry[1].guid, rank = entry[2] }
	end
	Mock.SetGuildRoster(roster)

	-- Every line the server wrote, in order, to compare with what a client kept.
	local truth = {}
	local function Event(kind, player1, player2, rank)
		Mock.GuildEvent(guild, kind, player1, player2, rank)
		local log = Mock.guildLogs[guild]
		truth[#truth + 1] = log[#log]
	end
	local FIRST = { "Abel", "Bryn", "Cass", "Dara", "Elin", "Faye", "Gil", "Hana", "Ivo", "Jory" }
	local LAST = { "Ashwood", "Brook", "Colter", "Dunmore", "Ellery", "Fenwick", "Garrow", "Hale", "Ives", "Jarrow", "Kell", "Lorne",
		"Marsh", "Nash", "Orme", "Pryce" }
	-- No name comes back: a history that repeats itself, three lines in a row
	-- alike within the margin, is taken for a read made again past the cap.
	local made = 0
	local function Recruits(howMany)
		for _ = 1, howMany do
			made = made + 1
			local round = math.floor(made / (#FIRST * #LAST))
			local name = FIRST[made % #FIRST + 1] .. " " .. LAST[math.floor(made / #FIRST) % #LAST + 1]
				.. (round > 0 and " " .. ("I"):rep(round + 1) or "")
			if made % 2 == 0 then Event("join", name) else Event("invite", "Tobin Ashgrove", name) end
			advance(30)
		end
	end
	local function LogOf(client)
		local logs = client.db().guildLog
		return logs and logs[guild] or nil
	end
	local function LinesOf(client)
		local log = LogOf(client)
		return log and client.ns.GuildLog.Decoded(log) or {}
	end
	local function Acc(client) return client.db().accountId end
	-- The highest line of an officer's journal a client holds.
	local function Head(client, of)
		local log = LogOf(client)
		return log and log.heads[Acc(of)] or 0
	end
	local function Read(client)
		client.env.QueryGuildEventLog()
		advance(0.5)
	end
	local function Hears(client, message, sender, channel)
		client.fire("CHAT_MSG_ADDON", "KBS", message, channel or "WHISPER", sender)
	end
	local function Gaps(client)
		local list = {}
		for index, event in ipairs(LinesOf(client)) do
			if event.gap then list[#list + 1] = index end
		end
		return list
	end
	local function Whispered(kind, target, since)
		for index = since + 1, #Mock.network.sent do
			local sent = Mock.network.sent[index]
			if sent.channel == "WHISPER" and sent.target == target and sent.text:sub(1, 1) == kind then return true end
		end
		return false
	end
	-- Whether a client's log is the server's history from one line to
	-- another, in order, each line once, dated within the hour that follows it.
	local function Matches(client, from, to, offset)
		local events = LinesOf(client)
		offset = offset or 0
		if #events - offset ~= to - from + 1 then return false, ("%d lines for %d"):format(#events - offset, to - from + 1) end
		for index = 1, to - from + 1 do
			local event, line = events[offset + index], truth[from + index - 1]
			local acts = line.kind == "invite" or line.kind == "promote" or line.kind == "demote" or line.kind == "remove"
			local by, player = acts and line.player1 or nil, acts and line.player2 or line.player1
			local rank = line.kind ~= "invite" and line.kind ~= "join" and line.rank or nil
			if event.type ~= line.kind or event.player ~= player or event.by ~= by or event.localizedRank ~= rank
				or event.at < line.at or event.at >= line.at + 3600 then
				return false, ("line %d: %s %s by %s, %d s after"):format(offset + index, tostring(event.type), tostring(event.player),
					tostring(event.by), event.at - line.at)
			end
		end
		return true
	end

	-- What the server wrote before any officer looked.
	Event("invite", "Tobin Ashgrove", "Garrick Thorn")
	advance(600)
	Event("join", "Garrick Thorn")
	advance(3000)
	Event("promote", "Tobin Ashgrove", "Garrick Thorn", "Blade")
	advance(7200)
	Event("quit", "Lena Voss", nil, "Scout")
	advance(1800)
	Event("demote", "Ysolde Marrow", "Bram Kettle", "Prey")
	advance(900)

	To.login()
	Il.login()
	advance(30)
	local lines = LinesOf(To)
	local same, why = Matches(To, 1, 5)
	check("an officer's client reads the guild's log after login and keeps every line, the oldest first", same and To.logAsks == 1, why)
	local one, two, three, four, five = lines[1] or {}, lines[2] or {}, lines[3] or {}, lines[4] or {}, lines[5] or {}
	check("a line says who acted, whom it was about and the rank, and an invite or a join no rank",
		one.by == "Tobin Ashgrove" and one.player == "Garrick Thorn" and one.localizedRank == nil and two.player == "Garrick Thorn"
		and two.by == nil and two.localizedRank == nil and three.localizedRank == "Blade" and four.player == "Lena Voss"
		and four.by == nil and four.localizedRank == "Scout" and five.by == "Ysolde Marrow" and five.player == "Bram Kettle")
	check("a line is seen when it was first read, and none of the first read is marked as a gap", one.seen == five.seen
		and one.seen >= truth[5].at and #Gaps(To) == 0 and one.ids and one.ids[Acc(To)] == 1 and five.ids[Acc(To)] == 5)
	check("a member who is not an officer never reads the log", Il.logAsks == nil and Il.db().guildLog == nil)
	check("kept as lines: the first read", LogKeptRight(guild, To))

	-- Nothing new: a second read adds nothing. Roster reads ask the server
	-- again, at most every two minutes (every read: RosterRead).
	advance(200)
	Read(To)
	local asks = To.logAsks
	for _ = 1, 3 do
		To.ns.Fire("RosterRead")
		advance(20)
	end
	local early = To.logAsks
	advance(120)
	check("a read with nothing new adds nothing, and roster changes ask the server at most every two minutes",
		#LinesOf(To) == 5 and early == asks and To.logAsks == asks + 1, ("%d %d %d"):format(asks, early, To.logAsks))
	check("kept as lines: reads with nothing new", LogKeptRight(guild, To))

	-- The first rank logs in an hour later: the officers hand each other
	-- their journals, and a line both read is kept once, with the earliest date.
	local tobinAt = LinesOf(To)[5].at
	advance(3000)
	Ys.login()
	local done = Mock.advanceUntil(function() return Head(Ys, To) == 5 and Head(To, Ys) == 5 end, 300)
	local both = true
	for _, client in ipairs({ Ys, To }) do
		for _, event in ipairs(LinesOf(client)) do
			if not (event.ids[Acc(Ys)] and event.ids[Acc(To)]) then both = false end
		end
	end
	same, why = Matches(Ys, 1, 5)
	check("two officers hand each other their journals, and a line both read is kept once", done and same and Matches(To, 1, 5) and both, why)
	check("of two dates of a line read an hour apart, the earliest is kept, the same on both", LinesOf(Ys)[5].at == LinesOf(To)[5].at
		and LinesOf(Ys)[5].at < tobinAt and LinesOf(Ys)[1].seen == LinesOf(To)[1].seen and LinesOf(To)[1].seen < Mock.Server() - 3000)
	check("a member who is not an officer hears the officers' lists and keeps nothing", Il.counter("sync.in.J") > 0
		and Il.db().guildLog == nil)
	check("kept as lines: lines received from another officer, a line both read kept once", LogKeptRight(guild, Ys, To))

	-- Lines only Tobin's client reads: the server forgets them before anyone
	-- else looks. Two clicks on a promotion leave two lines alike in the
	-- same hour.
	Ys.logout()
	Event("invite", "Tobin Ashgrove", "Odo Farrow")
	advance(60)
	Event("promote", "Tobin Ashgrove", "Bram Kettle", "Scout")
	Event("promote", "Tobin Ashgrove", "Bram Kettle", "Scout")
	advance(60)
	Recruits(7)
	Read(To)
	Recruits(55)
	Read(To)
	Recruits(55)
	Read(To)
	same, why = Matches(To, 1, 125)
	check("one officer reading often enough keeps the whole history, with no gap", same and #Gaps(To) == 0
		and #Mock.guildLogs[guild] == 100, why)
	check("kept as lines: reads that run on", LogKeptRight(guild, To))

	-- Wren logs in while Tobin is on: Wren takes all Tobin read before, and
	-- the first rank's journal through Tobin.
	Wr.login()
	done = Mock.advanceUntil(function() return Head(Wr, To) == 125 and Head(To, Wr) == 100 and Head(Wr, Ys) == 5 end, 900)
	same, why = Matches(Wr, 1, 125)
	check("an officer who logs in later takes what another read before it, and a third one's journal through it", done and same,
		why or ("%d %d %d"):format(Head(Wr, To), Head(To, Wr), Head(Wr, Ys)))
	To.logout()
	Recruits(8)
	Event("promote", "Wren Halloway", "Garrick Thorn", "Herald")
	Event("promote", "Wren Halloway", "Garrick Thorn", "Herald")
	advance(30)
	Read(Wr)

	-- The first rank logs in with only Wren on.
	Ys.login()
	done = Mock.advanceUntil(function() return Head(Ys, To) == 125 and Head(Ys, Wr) == 110 and Head(Wr, Ys) == 105 end, 1200)
	same, why = Matches(Ys, 1, 135)
	check("the first rank's client gets lines it never read, from an officer it never met, through another", done and same,
		why or ("%d %d %d"):format(Head(Ys, To), Head(Ys, Wr), Head(Wr, Ys)))
	local relayed = true
	for index = 6, 15 do
		local event = LinesOf(Ys)[index]
		if not event or not event.ids[Acc(To)] or event.ids[Acc(Ys)] or event.ids[Acc(Wr)] then relayed = false end
	end
	check("lines one officer alone read reach the first rank with that officer's numbers", relayed)
	local scouts, heralds = {}, {}
	for _, event in ipairs(LinesOf(Ys)) do
		if event.type == "promote" and event.player == "Bram Kettle" and event.localizedRank == "Scout" then scouts[#scouts + 1] = event end
		if event.type == "promote" and event.player == "Garrick Thorn" and event.localizedRank == "Herald" then heralds[#heralds + 1] = event end
	end
	check("two real lines alike in the same hour stay two, read by one officer or by two", #scouts == 2 and #heralds == 2
		and scouts[1].ids[Acc(To)] ~= scouts[2].ids[Acc(To)] and heralds[1].ids[Acc(Wr)] ~= heralds[2].ids[Acc(Wr)]
		and heralds[1].ids[Acc(Ys)] and heralds[2].ids[Acc(Ys)] and heralds[1].ids[Acc(Ys)] ~= heralds[2].ids[Acc(Ys)],
		("%d %d"):format(#scouts, #heralds))
	check("where the officers' reads join up, no line is marked as a gap", #Gaps(Ys) == 0 and #Gaps(Wr) == 0, table.concat(Gaps(Ys), " "))
	check("kept as lines: lines relayed through a third officer", LogKeptRight(guild, Ys, Wr))
	check("the first rank's own journal starts again after its absence", LogOf(Ys).starts[Acc(Ys)] ~= nil
		and LogOf(Ys).starts[Acc(Ys)][6] == true)

	-- Nobody reads while more happens than the server keeps: the first line
	-- after the hole is marked.
	Wr.logout()
	Recruits(110)
	Read(Ys)
	local gaps = Gaps(Ys)
	same, why = Matches(Ys, 146, 245, 135)
	check("where no officer read, the first line after the hole is marked, and only it", #LinesOf(Ys) == 235 and same
		and #gaps == 1 and gaps[1] == 136, why or table.concat(gaps, " "))
	check("kept as lines: a read after a hole", LogKeptRight(guild, Ys))

	-- Officers only, both ways.
	local sentBefore = #Mock.network.sent
	local refusedBefore = Ys.counter("glog.notOfficer")
	Hears(Ys, "J^0123abcd^1^1^0123abcd=1.300", "Ilse Carrow", "GUILD")
	Hears(Ys, "E^" .. Acc(Ys) .. "^1", "Ilse Carrow")
	advance(10)
	check("a member who is not an officer is neither asked nor answered", not Whispered("E", "Ilse Carrow", sentBefore)
		and not Whispered("F", "Ilse Carrow", sentBefore) and Ys.counter("glog.notOfficer") == refusedBefore + 2)
	local held = #LinesOf(Ys)
	local forged = ("F^0123abcd^1^e^i;Mallory Pike;Tobin Ashgrove;;;%d;%d;"):format(Mock.Server() - 100, Mock.Server())
	Hears(Ys, forged, "Ilse Carrow")
	Hears(Ys, forged, "Wren Halloway")
	check("lines from a member who is not an officer, or that nobody asked for, are refused", #LinesOf(Ys) == held
		and Ys.counter("glog.unasked") >= 1)
	roster = Mock.GuildRoster()
	for _, entry in ipairs(roster) do
		if entry.guid == Wr.guid then entry.rank = 3 end
	end
	Mock.SetGuildRoster(roster)
	Ys.ns.Identity.UpdateRoster(true)
	refusedBefore = Ys.counter("glog.notOfficer")
	Hears(Ys, forged, "Wren Halloway")
	local wrenAsks = Wr.logAsks
	Wr.login()
	advance(60)
	check("an officer demoted is no longer heard, and its client stops reading", #LinesOf(Ys) == held
		and Ys.counter("glog.notOfficer") == refusedBefore + 1 and Wr.logAsks == wrenAsks and Wr.ns.GuildLog.Read() == 0)
	Wr.logout()

	-- A client that does not know these messages passes them by.
	local module = Il.ns.GuildLog
	Il.ns.GuildLog = nil
	Hears(Il, "J^0123abcd^1^1^0123abcd=1.5", "Tobin Ashgrove", "GUILD")
	Hears(Il, "E^0123abcd^1", "Tobin Ashgrove")
	Hears(Il, forged, "Tobin Ashgrove")
	Il.ns.GuildLog = module
	check("a client that does not know the log's messages passes them by", #Il.db().errors == 0)

	-- A log the client withholds is not read; the oldest lines go past the cap.
	Ys.state.secretGuildLog = true
	Event("quit", "Garrick Thorn", nil, "Herald")
	Read(Ys)
	check("a log the client withholds is not read", #LinesOf(Ys) == 235 and Ys.counter("glog.secret") >= 1)
	Ys.state.secretGuildLog = nil
	-- No copy held (the two pairs of real lines alike in the same hour are
	-- one read apart): the oldest go, a little under the cap.
	local cap = Ys.ns.GuildLog.MAX_EVENTS
	Ys.ns.GuildLog.MAX_EVENTS = 200
	Read(Ys)
	local kept, keep = LinesOf(Ys), math.floor(200 * (1 - Ys.ns.GuildLog.TRIM_ROOM))
	check("past the cap, no copy held, the oldest lines go down a little under it, and the newest stays", #kept == keep
		and LogOf(Ys).trimmed == 236 - keep and Ys.counter("glog.trimCopies") == 0 and kept[keep].type == "quit"
		and kept[keep].player == "Garrick Thorn" and LogOf(Ys).heads[Acc(To)] == 125,
		("%d lines, %s trimmed, %d copies"):format(#kept, tostring(LogOf(Ys).trimmed), Ys.counter("glog.trimCopies")))
	check("kept as lines: past the cap", LogKeptRight(guild, Ys))
	Ys.ns.GuildLog.MAX_EVENTS = cap

	-- What is kept is in the SavedVariables, line by line, each with its fields.
	Ys.logout()
	local saved = Ys.saved.guildLog and Ys.saved.guildLog[guild]
	local savedLine = saved and saved.lines and saved.lines[keep]
	local line = type(savedLine) == "string" and Ys.ns.GuildLog.DecodeLine(savedLine) or nil
	local okSave, message = pcall(Serialize, Ys.saved)
	check("the merged log is in the SavedVariables, one string a line with its fields, and saves cleanly", line ~= nil and line.type == "quit"
		and line.player == "Garrick Thorn" and line.localizedRank == "Herald" and type(line.at) == "number" and type(line.seen) == "number"
		and saved.events == nil and saved.count == keep and okSave, message)

	-- A member who joins, leaves and joins again within the hour: the second
	-- join, the first line of a read after a hole, is not taken for the first
	-- one, which another officer alone read.
	To.login()
	advance(30)
	Event("join", "Mira Quell")
	Read(To)
	Recruits(50)
	Read(To)
	Recruits(50)
	Read(To)
	Ys.login()
	done = Mock.advanceUntil(function() return Head(Ys, To) == Head(To, To) and Head(To, Ys) > 0 and Head(To, Ys) == Head(Ys, Ys) end, 900)
	To.logout()
	Event("join", "Mira Quell")
	Recruits(99)
	Read(Ys)
	local joins, events = {}, LinesOf(Ys)
	for index, event in ipairs(events) do
		if event.type == "join" and event.player == "Mira Quell" then joins[#joins + 1] = index end
	end
	check("a member who joins again within the hour is not taken for the first join, read by another officer only", done
		and #joins == 2 and events[joins[1]].ids[Acc(Ys)] == nil and events[joins[2]].ids[Acc(Ys)] ~= nil
		and joins[2] == #events - 99 and events[joins[2]].at - events[joins[1]].at < 2 * 3600, table.concat(joins, " "))
	Ys.logout()

	local full = 0
	for _, client in ipairs({ Ys, To, Wr, Il }) do full = full + client.counter("sync.queueFull") end
	check("handing the log over never fills the send queue", full == 0)
	for _, client in ipairs({ Ys, To, Wr, Il }) do
		local errors = client.db().errors
		check(client.name .. ": no error recorded while keeping the log", #errors == 0,
			errors[1] and (tostring(errors[1].where) .. ": " .. tostring(errors[1].message)))
	end
	Il.logout()
end
GuildLogs()

--------------------------------------------------------------------------------
section("The guild's event log: names the client had not resolved, reads kept twice")
--------------------------------------------------------------------------------

-- The client gives a name empty until it has resolved it, and the right one
-- at a later read. Up to 1.0.10 such a read looked new: it went in again,
-- whole, as a new start, on every officer's client. Played in a guild of its
-- own: the first rank, an officer who has not updated (names must match,
-- nothing is put back together, a read goes in at once) and another officer.
local function UnresolvedNames()
	local guild = "Ember Watch"
	local Ka = NewClient({ name = "Kestra Vale", guid = Guid(311), class = "PALADIN", guild = guild, lifetime = 10, rank = 0 })
	local Pe = NewClient({ name = "Perrin Hollis", guid = Guid(312), class = "HUNTER", guild = guild, lifetime = 10, rank = 1 })
	local Ro = NewClient({ name = "Rowan Tessaly", guid = Guid(313), class = "DRUID", guild = guild, lifetime = 10, rank = 2 })
	local roster = Mock.GuildRoster()
	for _, entry in ipairs({ { Ka, 0 }, { Pe, 1 }, { Ro, 2 } }) do
		roster[#roster + 1] = { guid = entry[1].guid, rank = entry[2] }
	end
	Mock.SetGuildRoster(roster)
	Pe.onBoot = function(ns)
		ns.GuildLog.LOOSE = false
		ns.GuildLog.UNNAMED_TRIES = 0
		ns.GuildLog.Tidy = function() return 0 end
	end

	local truth = {}
	local function Event(kind, player1, player2, rank)
		Mock.GuildEvent(guild, kind, player1, player2, rank)
		local log = Mock.guildLogs[guild]
		truth[#truth + 1] = log[#log]
	end
	local FIRST = { "Ada", "Bram", "Cora", "Dell", "Esme", "Finn", "Gwen", "Hugo" }
	local LAST = { "Ashby", "Barrow", "Crane", "Dale", "Ember", "Frost", "Gale", "Holt", "Ivory", "Juniper", "Kerr", "Lusk" }
	-- No name comes back (see GuildLogs).
	local made = 0
	local function Recruits(howMany)
		for _ = 1, howMany do
			made = made + 1
			local round = math.floor(made / (#FIRST * #LAST))
			local name = FIRST[made % #FIRST + 1] .. " " .. LAST[math.floor(made / #FIRST) % #LAST + 1]
				.. (round > 0 and " " .. ("I"):rep(round + 1) or "")
			if made % 2 == 0 then Event("join", name) else Event("invite", "Kestra Vale", name) end
			advance(30)
		end
	end
	local function LogOf(client)
		local logs = client.db().guildLog
		return logs and logs[guild] or nil
	end
	local function LinesOf(client)
		local log = LogOf(client)
		return log and client.ns.GuildLog.Decoded(log) or {}
	end
	local function Acc(client) return client.db().accountId end
	local function Head(client, of)
		local log = LogOf(client)
		return log and log.heads[Acc(of)] or 0
	end
	local function Starts(client, of)
		local log = LogOf(client)
		return count(log and log.starts[Acc(of)] or {})
	end
	local function Read(client)
		client.env.QueryGuildEventLog()
		advance(0.5)
	end
	local function Whispered(kind, from, since)
		for index = since + 1, #Mock.network.sent do
			local sent = Mock.network.sent[index]
			if sent.channel == "WHISPER" and sent.from == from and sent.text:sub(1, 1) == kind then return true end
		end
		return false
	end
	-- Whether a client's log is the server's history from one line to another,
	-- in order, each line once, every name in, dated within the hour after it.
	local function Matches(client, from, to)
		local events = LinesOf(client)
		if #events ~= to - from + 1 then return false, ("%d lines for %d"):format(#events, to - from + 1) end
		for index = 1, to - from + 1 do
			local event, line = events[index], truth[from + index - 1]
			local acts = line.kind == "invite" or line.kind == "promote" or line.kind == "demote" or line.kind == "remove"
			local by, player = acts and line.player1 or nil, acts and line.player2 or line.player1
			if event.type ~= line.kind or event.player ~= player or event.by ~= by or event.at < line.at or event.at >= line.at + 3600 then
				return false, ("line %d: %s %s by %s"):format(index, tostring(event.type), tostring(event.player), tostring(event.by))
			end
		end
		return true
	end

	Event("invite", "Kestra Vale", "Garrick Thorn")
	advance(600)
	Event("join", "Garrick Thorn")
	advance(1200)
	Event("promote", "Kestra Vale", "Garrick Thorn", "Blade")
	advance(1800)
	Recruits(6)
	Ka.login()
	advance(30)
	local same, why = Matches(Ka, 1, #truth)
	check("an officer reads the log, every name resolved", same, why)

	-- A name the client gives empty this time: the read still lines up with the
	-- last one, nothing is added, the line kept keeps its name.
	Ka.state.unresolved = { ["Garrick Thorn"] = true }
	local added = Ka.counter("glog.added")
	advance(150)
	Read(Ka)
	same, why = Matches(Ka, 1, #truth)
	check("a name empty in a read: nothing added, no new start, the line kept keeps the name", same
		and Ka.counter("glog.added") == added and Starts(Ka, Ka) == 0, why)

	-- A name empty the first time a line is read, resolved at the next read: the
	-- line kept takes it.
	Ka.state.unresolved = { ["Nell Vance"] = true }
	Event("join", "Nell Vance")
	advance(150)
	Read(Ka)
	local unnamed = LinesOf(Ka)[#LinesOf(Ka)]
	local wasUnnamed = unnamed.type == "join" and unnamed.player == nil and unnamed.ids[Acc(Ka)] ~= nil
	Ka.state.unresolved = nil
	local named, asOf = Ka.counter("glog.named"), LogOf(Ka).asOf
	advance(150)
	Read(Ka)
	same, why = Matches(Ka, 1, #truth)
	local completed = LinesOf(Ka)[#LinesOf(Ka)]
	check("a name empty in the line kept is completed by the next read, and nothing is added", wasUnnamed
		and completed.ids[Acc(Ka)] == unnamed.ids[Acc(Ka)] and completed.player == "Nell Vance" and Ka.counter("glog.named") == named + 1
		and same and Starts(Ka, Ka) == 0, why)
	check("and the log says it changed, for whoever reads the saved data", LogOf(Ka).asOf > asOf)
	check("kept as lines: a name completed by a later read", LogKeptRight(guild, Ka))

	-- Two members join, unnamed, five minutes apart: two lines, each its name once resolved.
	Ka.state.unresolved = { ["Oren Pike"] = true, ["Tamsin Reed"] = true }
	Event("join", "Oren Pike")
	advance(300)
	Event("join", "Tamsin Reed")
	advance(150)
	Read(Ka)
	local events = LinesOf(Ka)
	local first, second = events[#events - 1], events[#events]
	local bothUnnamed = first.type == "join" and second.type == "join" and first.player == nil and second.player == nil
	local firstId, secondId = first.ids[Acc(Ka)], second.ids[Acc(Ka)]
	Ka.state.unresolved = nil
	advance(150)
	Read(Ka)
	same, why = Matches(Ka, 1, #truth)
	events = LinesOf(Ka)
	first, second = events[#events - 1], events[#events]
	check("two members who join unnamed in the same hour stay two lines, each with its own name", bothUnnamed and same
		and first.ids[Acc(Ka)] == firstId and second.ids[Acc(Ka)] == secondId and first.player == "Oren Pike"
		and second.player == "Tamsin Reed", why)
	check("a read that lines up with the last one goes in at once, unnamed lines and all", Ka.counter("glog.unnamedWait") == 0)
	local nellSeq = (function()
		for _, event in ipairs(LinesOf(Ka)) do
			if event.player == "Nell Vance" then return event.ids[Acc(Ka)] end
		end
	end)()

	-- An officer still on 1.0.10: a name empty in its reads makes them look new,
	-- every line again, twice; the first rank's client takes them as they come.
	local truthBefore = #truth
	Pe.login()
	advance(25)
	Pe.state.unresolved = { ["Garrick Thorn"] = true }
	Read(Pe)
	Pe.state.unresolved = nil
	Read(Pe)
	local done = Mock.advanceUntil(function() return Head(Ka, Pe) == Head(Pe, Pe) and Head(Ka, Pe) > 0 end, 600)
	check("an officer on 1.0.10 keeps each read again, and the first rank's client takes the copies as they come", done
		and Starts(Pe, Pe) == 2 and Head(Pe, Pe) == 3 * truthBefore and #LinesOf(Ka) > #truth,
		("%d numbers in Perrin's journal, %d lines at Kestra's, for %d"):format(Head(Pe, Pe), #LinesOf(Ka), #truth))
	check("kept as lines: copies received as they come", LogKeptRight(guild, Ka, Pe))
	-- A name completed in this session is what an answer sends: the index
	-- names the line as it is now.
	done = Mock.advanceUntil(function() return Head(Pe, Ka) == Head(Ka, Ka) end, 600)
	local nellThere
	for _, event in ipairs(LinesOf(Pe)) do
		if nellSeq and event.ids[Acc(Ka)] == nellSeq then nellThere = event end
	end
	check("a name completed in this session goes out with the line it completed", done and nellThere ~= nil
		and nellThere.player == "Nell Vance", tostring(nellSeq))

	-- At the first rank's next login, the copies are put back together: each line
	-- once, the officer's journal still at its head, so nothing is asked again.
	local head = Head(Ka, Pe)
	Ka.logout()
	Ka.login()
	advance(1)
	same, why = Matches(Ka, 1, #truth)
	local log = LogOf(Ka)
	local runs = log.merged and log.merged[Acc(Pe)]
	check("at login the copies an older version sent are put back together, each line once, every name in", same, why)
	check("the journal that sent them keeps its head, and runs on across the numbers dropped", Head(Ka, Pe) == head
		and Starts(Ka, Pe) == 0 and runs ~= nil and runs[1] == 1 and runs[2] == 2 * truthBefore)
	local gaps = 0
	for _, event in ipairs(LinesOf(Ka)) do
		if event.gap then gaps = gaps + 1 end
	end
	check("no line is marked as a gap where the reads join up across the numbers dropped", gaps == 0, tostring(gaps))
	check("kept as lines: put back together at login", LogKeptRight(guild, Ka))
	local sentBefore = #Mock.network.sent
	Pe.ns.GuildLog.Say()
	advance(30)
	check("an officer who says it holds those lines is not asked for them again", not Whispered("E", "Kestra Vale", sentBefore)
		and Ka.counter("glog.listHeard") > 0)
	-- what the log holds, without the time of its last read (each login reads again)
	local function Contents(client)
		local copy = {}
		for key, value in pairs(LogOf(client)) do
			if key ~= "readAt" then copy[key] = value end
		end
		return Serialize(copy)
	end
	local snapshot = Contents(Ka)
	check("a second pass changes nothing", Ka.ns.GuildLog.Tidy() == 0 and Contents(Ka) == snapshot)
	local tidied = Ka.counter("glog.tidied")
	Ka.logout()
	Ka.login()
	advance(1)
	check("nor does the next login", Contents(Ka) == snapshot and Ka.counter("glog.tidied") == tidied)

	-- An officer who never held that journal gets it from the first rank's
	-- client: the lines once, the copies' numbers skipped.
	Pe.logout()
	Ro.login()
	done = Mock.advanceUntil(function() return Head(Ro, Pe) == head and Head(Ro, Ka) == Head(Ka, Ka) end, 900)
	same, why = Matches(Ro, 1, #truth)
	check("an officer who logs in later gets that journal without its copies", done and same, why)
	-- what the first rank asked of this officer in return comes in before it leaves
	advance(150)
	Ro.logout()

	-- A real hole: more happens than the server keeps between two reads. The
	-- read after it starts again, even when its first line, unnamed, is like the
	-- last line kept, and it stays a start at every login. That name does not
	-- come: the read waits a few times for it, then goes in as it is.
	Event("join", "Wynn Hale")
	advance(60)
	Read(Ka)
	local headThen = Head(Ka, Ka)
	Recruits(10)
	Event("join", "Yara Stone")
	Recruits(99)
	Ka.state.unresolved = { ["Yara Stone"] = true }
	local waited, kept = Ka.counter("glog.unnamedWait"), Ka.counter("glog.unnamedKept")
	Read(Ka)
	local putOff = Head(Ka, Ka) == headThen
	Mock.advanceUntil(function() return Head(Ka, Ka) > headThen end, 60)
	Ka.state.unresolved = nil
	local tries = Ka.ns.GuildLog.UNNAMED_TRIES
	check("a name that does not come: the read waits three times, then goes in as it is", putOff and tries == 3
		and Ka.counter("glog.unnamedWait") == waited + tries and Ka.counter("glog.unnamedKept") == kept + 1)
	local starts = LogOf(Ka).starts[Acc(Ka)]
	local line
	for _, event in ipairs(LinesOf(Ka)) do
		if event.ids[Acc(Ka)] == headThen + 1 then line = event end
	end
	check("after a hole the read starts again, its first line unnamed and like the last line kept", Head(Ka, Ka) == headThen + 100
		and starts ~= nil and starts[headThen + 1] == true and line ~= nil and line.type == "join" and line.player == nil
		and line.gap == true)

	-- Another hole in the same session, the first line's name resolved a
	-- moment later: the read waits for it once (the tries start again after a
	-- read went in), then starts again with it.
	Recruits(10)
	Event("join", "Zane Brook")
	Recruits(99)
	local headNow = Head(Ka, Ka)
	waited, kept = Ka.counter("glog.unnamedWait"), Ka.counter("glog.unnamedKept")
	Ka.state.unresolved = { ["Zane Brook"] = true }
	Read(Ka)
	putOff = Head(Ka, Ka) == headNow and Ka.counter("glog.unnamedWait") == waited + 1
	Ka.state.unresolved = nil
	advance(10)
	starts = LogOf(Ka).starts[Acc(Ka)]
	line = nil
	for _, event in ipairs(LinesOf(Ka)) do
		if event.ids[Acc(Ka)] == headNow + 1 then line = event end
	end
	check("a name that comes a moment later: the read waits once, then starts again with it", putOff
		and Head(Ka, Ka) == headNow + 100 and starts ~= nil and starts[headNow + 1] == true and line ~= nil
		and line.type == "join" and line.player == "Zane Brook" and Ka.counter("glog.unnamedWait") == waited + 1
		and Ka.counter("glog.unnamedKept") == kept)
	local lines = #LinesOf(Ka)
	Ka.logout()
	Ka.login()
	advance(1)
	starts = LogOf(Ka).starts[Acc(Ka)]
	check("and the starts stay at the next login", starts ~= nil and starts[headThen + 1] == true and starts[headNow + 1] == true
		and #LinesOf(Ka) == lines)
	check("kept as lines: reads that start again after holes", LogKeptRight(guild, Ka))

	-- Past the cap, the numbers dropped as copies go with the oldest lines: a
	-- cap whose trim (no copy held: down a little under it) leaves 5 fewer.
	local cap, GL = Ka.ns.GuildLog.MAX_EVENTS, Ka.ns.GuildLog
	GL.MAX_EVENTS = lines - 5
	while math.floor(GL.MAX_EVENTS * (1 - GL.TRIM_ROOM)) < lines - 5 do GL.MAX_EVENTS = GL.MAX_EVENTS + 1 end
	Event("join", "Zora Quill")
	advance(60)
	Read(Ka)
	local merged = LogOf(Ka).merged
	check("past the cap the numbers dropped as copies go with the oldest lines", LogOf(Ka).trimmed == 6
		and #LinesOf(Ka) == lines - 5 and merged ~= nil and merged[Acc(Pe)] == nil and Ka.counter("glog.trimCopies") == 0,
		("%s trimmed, %d lines for %d, %d copies"):format(tostring(LogOf(Ka).trimmed), #LinesOf(Ka), lines - 5,
		Ka.counter("glog.trimCopies")))
	check("kept as lines: past the cap, with numbers dropped as copies", LogKeptRight(guild, Ka))
	GL.MAX_EVENTS = cap

	local full, busy, timedOut = 0, 0, 0
	for _, client in ipairs({ Ka, Pe, Ro }) do
		full = full + client.counter("sync.queueFull")
		busy = busy + client.counter("glog.serveBusy")
		timedOut = timedOut + client.counter("glog.wantTimeout")
	end
	check("handing the log over never fills the send queue nor leaves an answer waiting", full == 0 and busy == 0 and timedOut == 0,
		("%d %d %d"):format(full, busy, timedOut))
	for _, client in ipairs({ Ka, Pe, Ro }) do
		local errors = client.db().errors
		check(client.name .. ": no error recorded", #errors == 0, errors[1] and (tostring(errors[1].where) .. ": " .. tostring(errors[1].message)))
	end
	Ka.logout()
end
UnresolvedNames()

-- Copies put back together on logs written by hand: each rule of the merge
-- met once, in states reads only reach with difficulty. Account ids and
-- dates are made up; the lines are as an older version kept them.
local function CraftedLogs()
	local HOUR = 3600
	local Cr = NewClient({ name = "Corin Ashe", guid = Guid(314), class = "MAGE", guild = "Lantern Rest", lifetime = 10, rank = 0 })
	Cr.login()
	advance(5)
	local clock = Mock.Server()
	local function Promote(player, at, seen, ids)
		return { type = "promote", by = "Kestra Vale", player = player, localizedRank = "Blade", at = at, seen = seen, ids = ids }
	end

	-- One journal read the log twice, the second read slid by one line: its
	-- first line went out of the server's log, one came in. The first read
	-- had a name empty and dated two lines later than the second.
	local X, T0 = "c0ffee01", clock - 10 * HOUR
	local invited = { type = "invite", by = "Kestra Vale", player = "Wynn Hale", at = T0, seen = T0 + 600, ids = { [X] = 1 } }
	local joined = { type = "join", at = T0 + 1800, seen = T0 + 3000, ids = { [X] = 2 } }
	local promoted = Promote("Garrick Thorn", T0 + 1800, T0 + 3000, { [X] = 3 })
	local joined2 = { type = "join", player = "Oren Pike", at = T0 + 1200, seen = T0 + 9000, ids = { [X] = 4 }, gap = true }
	local promoted2 = Promote("Garrick Thorn", T0 + 1200, T0 + 9000, { [X] = 5 })
	local left = { type = "quit", player = "Hugo Holt", at = T0 + 8000, seen = T0 + 9000, ids = { [X] = 6 } }
	local hall = { events = { invited, joined, promoted, joined2, promoted2, left }, starts = { [X] = { [4] = true } }, heads = { [X] = 6 }, count = 6, trimmed = 0 }

	-- Two lines one journal read once as two (Y), lined up by another
	-- journal's reads with one line (X2): they stay two. And two journals
	-- whose second reads name two members at one place (W, V): the copies
	-- that agree become one, the one that names someone else stays a line.
	local X2, Y, W, V, T1 = "c0ffee02", "c0ffee03", "c0ffee04", "c0ffee05", clock - 30 * HOUR
	local P = Promote("Garrick Thorn", T1, T1 + 600, { [X2] = 1 })
	local E1 = { type = "join", at = T1 + 600, seen = T1 + 700, ids = { [X2] = 2, [Y] = 1 } }
	local P2 = Promote("Garrick Thorn", T1 + 60, T1 + 4000, { [X2] = 3 })
	local E2 = { type = "join", at = T1 + 900, seen = T1 + 4000, ids = { [X2] = 4, [Y] = 2 } }
	local T2 = T1 + 5 * HOUR
	local Q = Promote("Hugo Holt", T2, T2 + 300, { [W] = 1, [V] = 1 })
	local Kj = { type = "join", at = T2 + 600, seen = T2 + 700, ids = { [W] = 2, [V] = 2 } }
	local Q2 = Promote("Hugo Holt", T2 + 60, T2 + 4000, { [W] = 3 })
	local Kj2 = { type = "join", player = "Oren Pike", at = T2 + 650, seen = T2 + 4000, ids = { [W] = 4 } }
	local Q3 = Promote("Hugo Holt", T2 + 90, T2 + 4100, { [V] = 3 })
	local Kj3 = { type = "join", player = "Tamsin Reed", at = T2 + 660, seen = T2 + 4100, ids = { [V] = 4 } }
	local keep = {
		events = { P, E1, P2, E2, Q, Kj, Q2, Kj2, Q3, Kj3 },
		starts = { [X2] = { [3] = true }, [W] = { [3] = true }, [V] = { [3] = true } },
		heads = { [X2] = 4, [Y] = 2, [W] = 4, [V] = 4 }, count = 10, trimmed = 0,
	}

	-- Three reads of one journal: the second had a name empty, the third slid
	-- so far that it shares one line with the second, that empty name. Once
	-- the first two are one, the line has its name and the third lines up.
	local Z, T3 = "c0ffee06", clock - 20 * HOUR
	local A1 = { type = "invite", by = "Kestra Vale", player = "Oren Pike", at = T3, seen = T3 + 600, ids = { [Z] = 1 } }
	local J1 = { type = "join", player = "Oren Pike", at = T3 + 300, seen = T3 + 600, ids = { [Z] = 2 } }
	local A2 = { type = "invite", by = "Kestra Vale", player = "Oren Pike", at = T3 + 60, seen = T3 + 4000, ids = { [Z] = 3 } }
	local J2 = { type = "join", at = T3 + 360, seen = T3 + 4000, ids = { [Z] = 4 } }
	local J3 = { type = "join", player = "Oren Pike", at = T3 + 320, seen = T3 + 8000, ids = { [Z] = 5 } }
	local K1 = { type = "quit", player = "Hugo Holt", at = T3 + 7000, seen = T3 + 8000, ids = { [Z] = 6 } }
	local gate = { events = { A1, J1, A2, J2, J3, K1 }, starts = { [Z] = { [3] = true, [5] = true } }, heads = { [Z] = 6 }, count = 6, trimmed = 0 }

	local logs = Cr.db().guildLog or {}
	Cr.db().guildLog = logs
	logs["Crafted Hall"], logs["Crafted Keep"], logs["Crafted Gate"] = hall, keep, gate
	local tidied, apart = Cr.counter("glog.tidied"), Cr.counter("glog.tidyApart")
	local went = Cr.ns.GuildLog.Tidy()

	-- The lines a log holds, each as {type, account, number} of one of its numbers.
	local function Same(store, expected)
		local list = Cr.ns.GuildLog.Decoded(store)
		if store.events ~= nil or #list ~= #expected or #store.lines ~= #expected then return false end
		for index, shape in ipairs(expected) do
			if list[index].type ~= shape[1] or list[index].ids[shape[2]] ~= shape[3] then return false end
		end
		return true
	end
	local function Line(store, acc, seq)
		for _, event in ipairs(Cr.ns.GuildLog.Decoded(store)) do
			if event.ids[acc] == seq then return event end
		end
		return {}
	end
	invited, joined, promoted, left = Line(hall, X, 1), Line(hall, X, 4), Line(hall, X, 5), Line(hall, X, 6)
	check("copies put back together keep each line's earliest dates, every name and each journal's newest number",
		Same(hall, { { "invite", X, 1 }, { "join", X, 4 }, { "promote", X, 5 }, { "quit", X, 6 } }) and joined.player == "Oren Pike"
		and joined.at == T0 + 1200 and joined.seen == T0 + 3000 and promoted.at == T0 + 1200 and invited.by == "Kestra Vale"
		and hall.starts[X] == nil and hall.heads[X] == 6)
	local runs = hall.merged and hall.merged[X]
	check("the journal runs on across the numbers dropped, and no line is marked as a gap there", runs ~= nil
		and #runs == 2 and runs[1] == 2 and runs[2] == 3 and not joined.gap and not promoted.gap and not left.gap)
	check("and the log says it changed, its count and date", hall.count == 4 and hall.asOf ~= nil)
	E1, E2, P = Line(keep, Y, 1), Line(keep, Y, 2), Line(keep, X2, 3)
	check("two lines one read holds stay two, whatever another journal's copies say",
		Same(keep, { { "promote", X2, 3 }, { "join", Y, 1 }, { "join", Y, 2 }, { "promote", W, 3 }, { "join", W, 4 }, { "join", V, 4 } })
		and E1.ids[X2] == 2 and E2.ids[X2] == 4 and P.player == "Garrick Thorn")
	Kj, Kj3 = Line(keep, W, 4), Line(keep, V, 4)
	check("copies that name two members stay two lines, each with its name", Kj.player == "Oren Pike" and Kj3.player == "Tamsin Reed"
		and Kj.ids[V] == 2 and Kj3.ids[W] == nil)
	J1, K1 = Line(gate, Z, 5), Line(gate, Z, 6)
	check("a name the merge completes lets a later read line up, in the same pass",
		Same(gate, { { "invite", Z, 3 }, { "join", Z, 5 }, { "quit", Z, 6 } }) and J1.player == "Oren Pike"
		and gate.starts[Z] == nil and not J1.gap and not K1.gap)
	check("each line that went is counted, and the copies kept apart", went == 9 and Cr.counter("glog.tidied") == tidied + 9
		and Cr.counter("glog.tidyApart") == apart + 2, ("%d %d %d"):format(went, Cr.counter("glog.tidied") - tidied,
		Cr.counter("glog.tidyApart") - apart))
	local snapshot = Serialize(logs)
	check("a second pass changes nothing", Cr.ns.GuildLog.Tidy() == 0 and Serialize(logs) == snapshot)
	check("kept as lines: logs written as 1.0.10 kept them, taken in and put back together",
		LogKeptRight("Crafted Hall", Cr) and LogKeptRight("Crafted Keep", Cr) and LogKeptRight("Crafted Gate", Cr))
	local errors = Cr.db().errors
	check("no error recorded while putting the logs back together", #errors == 0, errors[1] and tostring(errors[1].message))
	Cr.logout()
end
CraftedLogs()

-- Officers read the same lines with names resolved or not: a line another
-- officer read with its name completes the line kept without it, at its own
-- place; and the first line of a journal, with no line before it to say
-- where it goes, is never matched on its date alone.
local function OtherJournals()
	local guild = "Ash Vigil"
	local Kr = NewClient({ name = "Kara Venn", guid = Guid(315), class = "PRIEST", guild = guild, lifetime = 10, rank = 0 })
	local Rk = NewClient({ name = "Rook Adler", guid = Guid(316), class = "ROGUE", guild = guild, lifetime = 10, rank = 1 })
	local Ty = NewClient({ name = "Tyra Holm", guid = Guid(317), class = "WARLOCK", guild = guild, lifetime = 10, rank = 1 })
	local Li = NewClient({ name = "Lio Marsh", guid = Guid(319), class = "MAGE", guild = guild, lifetime = 10, rank = 1 })
	local roster = Mock.GuildRoster()
	for _, entry in ipairs({ { Kr, 0 }, { Rk, 1 }, { Ty, 1 }, { Li, 1 } }) do
		roster[#roster + 1] = { guid = entry[1].guid, rank = entry[2] }
	end
	Mock.SetGuildRoster(roster)
	local function LinesOf(client)
		local logs = client.db().guildLog
		return logs and logs[guild] and client.ns.GuildLog.Decoded(logs[guild]) or {}
	end
	local function Head(client, of)
		local logs = client.db().guildLog
		return logs and logs[guild] and logs[guild].heads[of.db().accountId] or 0
	end
	local function Typed(client, kind)
		local lines = {}
		for _, event in ipairs(LinesOf(client)) do
			if event.type == kind then lines[#lines + 1] = event end
		end
		return lines
	end

	Mock.GuildEvent(guild, "invite", "Kara Venn", "Wynn Hale")
	advance(600)
	Mock.GuildEvent(guild, "join", "Wynn Hale")
	advance(600)
	Mock.GuildEvent(guild, "promote", "Kara Venn", "Wynn Hale", "Blade")
	advance(600)
	Mock.GuildEvent(guild, "join", "Nell Vance")
	advance(600)

	-- The first rank reads with a name empty, and leaves before reading again.
	Kr.state.unresolved = { ["Nell Vance"] = true }
	Kr.login()
	advance(30)
	local nell = LinesOf(Kr)[4]
	local unnamed = #LinesOf(Kr) == 4 and nell.type == "join" and nell.player == nil
	check("a first read whose first line has its names goes in at once, whatever the lines after it lack", unnamed
		and Kr.counter("glog.unnamedWait") == 0)
	Kr.logout()
	Rk.login()
	advance(30)
	Kr.login()
	local done = Mock.advanceUntil(function() return Head(Kr, Rk) == 4 end, 600)
	-- (the first rank's client still gets the name empty: it came with the other journal)
	nell = LinesOf(Kr)[4]
	check("a line another officer read with its name completes the line kept without it, at its own place", unnamed and done
		and #LinesOf(Kr) == 4 and nell.type == "join" and nell.player == "Nell Vance" and Kr.state.unresolved["Nell Vance"]
		and nell.ids[Rk.db().accountId] == 4)

	-- An officer whose very first read gives the name of who acted empty in its
	-- first line, resolved a moment later: the read waits for it (asking the
	-- server once a wait, whatever else reads the log meanwhile), and every
	-- officer keeps each line once.
	Li.state.unresolved = { ["Kara Venn"] = true }
	Li.login()
	local putOff = Mock.advanceUntil(function() return Li.counter("glog.unnamedWait") > 0 end, 60) and Head(Li, Li) == 0
	local asks = Li.logAsks or 0
	Li.fire("GUILD_EVENT_LOG_UPDATE")
	Li.state.unresolved = nil
	local took = Mock.advanceUntil(function() return Head(Li, Li) == 4 end, 30)
	local asked = (Li.logAsks or 0) - asks
	done = Mock.advanceUntil(function() return Head(Kr, Li) == 4 end, 600)
	local invites = Typed(Kr, "invite")
	check("a first read whose first line comes unnamed waits a moment for the name: every officer keeps each line once",
		putOff and took and done and #LinesOf(Kr) == 4 and #invites == 1 and invites[1].ids[Li.db().accountId] == 1
		and Li.counter("glog.unnamedWait") == 2 and Li.counter("glog.unnamedKept") == 0 and asked == 1,
		("%d lines, %d invites, %d waits, %d asked"):format(#LinesOf(Kr), #invites, Li.counter("glog.unnamedWait"), asked))
	Li.logout()

	-- An officer whose very first read has a name empty in its first line, a
	-- name that does not come: the read goes in as it is after three tries.
	Ty.state.unresolved = { ["Wynn Hale"] = true }
	Ty.login()
	done = Mock.advanceUntil(function() return Head(Kr, Ty) == 4 end, 600)
	invites = Typed(Kr, "invite")
	check("the first line of a journal, a name empty, is not matched on its date alone: it stays a line of its own", done
		and #invites == 2 and (invites[1].player == nil) ~= (invites[2].player == nil))
	check("and it went in as it was after three tries", Ty.counter("glog.unnamedWait") == 3 and Ty.counter("glog.unnamedKept") == 1)
	check("kept as lines: other journals' names", LogKeptRight(guild, Kr, Ty))
	for _, client in ipairs({ Kr, Rk, Ty, Li }) do
		local errors = client.db().errors
		check(client.name .. ": no error recorded", #errors == 0, errors[1] and (tostring(errors[1].where) .. ": " .. tostring(errors[1].message)))
	end
	Ty.logout()
	Rk.logout()
	Kr.logout()
end
OtherJournals()

-- A guild changed while a read waits for a name: the tries the old guild's
-- read used are forgotten, and the read put off leaves no log behind.
local function GuildChangedWhileWaiting()
	local Mi = NewClient({ name = "Mira Tolland", guid = Guid(320), class = "PRIEST", guild = "Moss Gate", lifetime = 10, rank = 1 })
	local roster = Mock.GuildRoster()
	roster[#roster + 1] = { guid = Mi.guid, rank = 1 }
	Mock.SetGuildRoster(roster)
	Mock.GuildEvent("Moss Gate", "join", "Odo Brisk")
	Mock.GuildEvent("Reed Hollow", "join", "Ula Fenn")
	Mi.state.unresolved = { ["Odo Brisk"] = true, ["Ula Fenn"] = true }
	Mi.login()
	Mock.advanceUntil(function() return Mi.counter("glog.unnamedWait") > 0 end, 60)
	Mi.fire("GUILD_EVENT_LOG_UPDATE")
	local waitsThen = Mi.counter("glog.unnamedWait")
	Mi.state.guild = "Reed Hollow"
	Mi.fire("PLAYER_GUILD_UPDATE", "player")
	local done = Mock.advanceUntil(function()
		local logs = Mi.db().guildLog
		return logs ~= nil and logs["Reed Hollow"] ~= nil and #logs["Reed Hollow"].lines == 1
	end, 120)
	local logs = Mi.db().guildLog
	check("a guild changed while a read waits for a name: the new guild's first read waits its own three times", done
		and waitsThen == 2 and Mi.counter("glog.unnamedWait") >= waitsThen + 3 and Mi.counter("glog.unnamedKept") == 1,
		("%d then %d waits"):format(waitsThen, Mi.counter("glog.unnamedWait")))
	check("and the old guild's read, put off, left no log behind", logs ~= nil and logs["Moss Gate"] == nil)
	local errors = Mi.db().errors
	check("Mira Tolland: no error recorded", #errors == 0, errors[1] and (tostring(errors[1].where) .. ": " .. tostring(errors[1].message)))
	Mi.logout()
end
GuildChangedWhileWaiting()

-- Where an empty name may match: only at the first line after the one
-- before that the journal does not hold yet, and then only a line dated
-- within the hour. Lines of another journal, written by hand, sit there as
-- other officers' copies do.
local function PlacedLines()
	local guild = "Gray Ford"
	local Pl = NewClient({ name = "Pia Lorne", guid = Guid(318), class = "SHAMAN", guild = guild, lifetime = 10, rank = 0 })
	local roster = Mock.GuildRoster()
	roster[#roster + 1] = { guid = Pl.guid, rank = 0 }
	Mock.SetGuildRoster(roster)
	local other = "c0ffee07"
	local function LinesOf() return Pl.ns.GuildLog.Decoded(Pl.db().guildLog[guild]) end
	local function Read()
		Pl.env.QueryGuildEventLog()
		advance(0.5)
	end
	local function Find(kind, player)
		for _, event in ipairs(LinesOf()) do
			if event.type == kind and event.player == player and event.ids[other] then return event end
		end
		return nil
	end
	local function Ours(number)
		for _, event in ipairs(LinesOf()) do
			if event.ids[Pl.db().accountId] == number then return event end
		end
		return nil
	end
	-- Lines of another journal go in the saved data, after the line at `after`.
	local function Insert(after, lines)
		Pl.logout()
		local kept = Pl.saved.guildLog[guild].lines
		for offset, line in ipairs(lines) do table.insert(kept, after + offset, Pl.ns.GuildLog.EncodeLine(line)) end
		Pl.login()
		advance(30)
	end

	Mock.GuildEvent(guild, "invite", "Pia Lorne", "Bram Ashby")
	advance(600)
	Mock.GuildEvent(guild, "join", "Bram Ashby")
	advance(600)
	Pl.state.unresolved = { ["Tamsin Reed"] = true, ["Zed Morrow"] = true }
	Pl.login()
	advance(30)
	local held = #LinesOf()

	-- A promotion, then a join named within the hour, after our last line.
	local stamp = Mock.Server()
	Insert(held, {
		{ type = "promote", by = "Pia Lorne", player = "Cora Dale", localizedRank = "Blade", at = stamp, seen = stamp, ids = { [other] = 1 } },
		{ type = "join", player = "Oren Pike", at = stamp, seen = stamp, ids = { [other] = 2 } },
	})
	Mock.GuildEvent(guild, "join", "Tamsin Reed")
	advance(150)
	Read()
	local oren, tamsin = Find("join", "Oren Pike"), Ours(held + 1)
	check("an empty name matches only at the first line the journal does not hold yet: a join further on is someone else",
		oren ~= nil and oren.ids[Pl.db().accountId] == nil and tamsin ~= nil and tamsin.type == "join" and tamsin.player == nil
		and #LinesOf() == held + 3)

	-- A join named, an hour and a half before the one read unnamed, right
	-- after our last line: young lines read twice are less than an hour apart.
	stamp = Mock.Server()
	local position
	for index, event in ipairs(LinesOf()) do
		if event.ids[Pl.db().accountId] == held + 1 then position = index end
	end
	Insert(position, { { type = "join", player = "Hugo Holt", at = stamp + 180 - 5400, seen = stamp + 240 - 5400, ids = { [other] = 3 } } })
	Mock.GuildEvent(guild, "join", "Zed Morrow")
	advance(150)
	Read()
	local hugo, zed = Find("join", "Hugo Holt"), Ours(held + 2)
	check("and only a line dated within the hour of it, for a line under a day old", hugo ~= nil
		and hugo.ids[Pl.db().accountId] == nil and zed ~= nil and zed.type == "join" and zed.player == nil)
	check("kept as lines: lines written in by hand between two sessions", LogKeptRight(guild, Pl))
	local errors = Pl.db().errors
	check("Pia Lorne: no error recorded", #errors == 0, errors[1] and (tostring(errors[1].where) .. ": " .. tostring(errors[1].message)))
	Pl.logout()
end
PlacedLines()

-- The log kept as strings: taken in from the tables 1.0.10 kept, each line
-- as it was; what 1.0.10 adds beside the strings after a return to it,
-- taken in at the next login, its copies put back together; a string that
-- is no line, or a second copy of one, left out; a guild changed, each
-- guild its own log.
local function CompactLines()
	local guild, annex = "Lamp Row", "Lamp Annex"
	local Ma = NewClient({ name = "Maren Holt", guid = Guid(321), class = "PRIEST", guild = guild, lifetime = 10, rank = 0 })
	local roster = Mock.GuildRoster()
	roster[#roster + 1] = { guid = Ma.guid, rank = 0 }
	Mock.SetGuildRoster(roster)
	local truth = {}
	local function Event(kind, player1, player2, rank)
		Mock.GuildEvent(guild, kind, player1, player2, rank)
		local log = Mock.guildLogs[guild]
		truth[#truth + 1] = log[#log]
	end
	local FIRST = { "Ada", "Bram", "Cora", "Dell", "Esme", "Finn", "Gwen", "Hugo" }
	local LAST = { "Ashby", "Barrow", "Crane", "Dale", "Ember", "Frost", "Gale", "Holt", "Ivory", "Juniper", "Kerr", "Lusk" }
	local made = 0
	local function Recruits(howMany)
		for _ = 1, howMany do
			made = made + 1
			local name = FIRST[made % #FIRST + 1] .. " " .. LAST[math.floor(made / #FIRST) % #LAST + 1]
			if made % 2 == 0 then Event("join", name) else Event("invite", "Maren Holt", name) end
			advance(30)
		end
	end
	local function Read()
		Ma.env.QueryGuildEventLog()
		advance(0.5)
	end
	local function Acc() return Ma.db().accountId end
	local function Saved() return Ma.saved.guildLog[guild] end
	local function Decoded() return Ma.ns.GuildLog.Decoded(Ma.db().guildLog[guild]) end
	-- Whether the log is these lines of the server's history, each once, in
	-- order, dated within the hour after it.
	local function Matches(indexes)
		local events = Decoded()
		if #events ~= #indexes then return false, ("%d lines for %d"):format(#events, #indexes) end
		for position, event in ipairs(events) do
			local line = truth[indexes[position]]
			local acts = line.kind == "invite"
			local by, player = acts and line.player1 or nil, acts and line.player2 or line.player1
			if event.type ~= line.kind or event.player ~= player or event.by ~= by or event.at < line.at or event.at >= line.at + 3600 then
				return false, ("line %d: %s %s"):format(position, tostring(event.type), tostring(event.player))
			end
		end
		return true
	end
	local function Gaps()
		local list = {}
		for index, event in ipairs(Decoded()) do
			if event.gap then list[#list + 1] = index end
		end
		return table.concat(list, " ")
	end

	-- Two reads, then a hole: the server forgets lines 51 to 60 before the
	-- next read, whose first line is marked.
	Recruits(30)
	Ma.login()
	advance(30)
	Recruits(20)
	Read()
	Recruits(110)
	Read()
	local held = {}
	for index = 1, 50 do held[#held + 1] = index end
	for index = 61, #truth do held[#held + 1] = index end
	local same, why = Matches(held)
	local gapsThen = Gaps()
	check("a log read twice, then after a hole", same and gapsThen == "51", why or gapsThen)
	Ma.logout()

	-- The same log as 1.0.10 kept it, tables in `events`: taken in at login,
	-- each line as it was, the marks too.
	local saved = Saved()
	local texts = {}
	for index, one in ipairs(saved.lines) do texts[index] = one end
	saved.events, saved.lines = Ma.ns.GuildLog.Decoded(saved), nil
	local migrated = Ma.counter("glog.migrated")
	Ma.login()
	advance(1)
	local store = Ma.db().guildLog[guild]
	local asWas = store.events == nil and #store.lines == #texts
	for index, one in ipairs(texts) do
		if store.lines[index] ~= one then asWas = false end
	end
	check("a log kept as tables (1.0.10) is taken in at login, each line as it was, its gap marks too", asWas
		and Gaps() == gapsThen and Ma.counter("glog.migrated") == migrated + #texts, Gaps())
	check("kept as lines: taken in from tables", LogKeptRight(guild, Ma))

	-- A return to 1.0.10: it keeps its own reads in `events` beside the lines,
	-- its journal going on from the head, its first read a new start that
	-- holds the server's hundred lines, ours among them, dated as a read
	-- dates them. Back on this version, they are taken in and the copies put
	-- back together.
	Ma.logout()
	saved = Saved()
	local head = saved.heads[Acc()]
	Recruits(6)
	local stamp = Mock.Server()
	local fromOld = {}
	for index = #truth - 99, #truth do
		local line = truth[index]
		local at = stamp - math.floor((stamp - line.at) / 3600) * 3600
		local event = { type = line.kind, at = at, seen = stamp, ids = { [Acc()] = head + #fromOld + 1 } }
		if line.kind == "invite" then event.by, event.player = line.player1, line.player2 else event.player = line.player1 end
		fromOld[#fromOld + 1] = event
	end
	saved.events = fromOld
	saved.starts[Acc()] = saved.starts[Acc()] or {}
	saved.starts[Acc()][head + 1] = true
	saved.heads[Acc()] = head + #fromOld
	Ma.login()
	advance(1)
	store = Ma.db().guildLog[guild]
	for index = #truth - 5, #truth do held[#held + 1] = index end
	same, why = Matches(held)
	local starts = store.starts[Acc()]
	check("after a return to 1.0.10, its lines are taken in at login and its copies put back together, each line once",
		same and store.events == nil and not (starts and starts[head + 1]) and store.heads[Acc()] == head + #fromOld, why)
	check("kept as lines: 1.0.10's lines taken in beside ours", LogKeptRight(guild, Ma))

	-- 1.0.10 also takes other officers' lines: here a journal this version
	-- never held, dated among ours. Taken in by date at login, with no new
	-- start to put back together: every gap mark is looked at again.
	Ma.logout()
	saved = Saved()
	local foreign = "c0ffee11"
	local middle = Ma.ns.GuildLog.DecodeLine(saved.lines[40])
	saved.events = {
		{ type = "join", player = "Ula Fenn", at = middle.at, seen = middle.seen, ids = { [foreign] = 1 } },
		{ type = "quit", player = "Ula Fenn", localizedRank = "Sc;o~u^t", at = middle.at, seen = middle.seen, ids = { [foreign] = 2 } },
		-- A line whose every number a kept line holds already.
		{ type = middle.type, player = middle.player, by = middle.by, at = middle.at, seen = middle.seen, ids = middle.ids },
	}
	saved.heads[foreign] = 2
	local linesThen, refused = #saved.lines, Ma.counter("glog.migrateDropped")
	Ma.login()
	advance(1)
	store = Ma.db().guildLog[guild]
	local where = {}
	for position, event in ipairs(Decoded()) do
		if event.ids[foreign] then where[#where + 1] = position end
	end
	check("lines 1.0.10 took from another officer are taken in among ours, by date", #where == 2 and where[2] == where[1] + 1
		and where[2] < #store.lines and store.events == nil, table.concat(where, " "))
	check("a rank with ; ~ and ^ in it is kept as it was", #where == 2 and Decoded()[where[2]].localizedRank == "Sc;o~u^t")
	check("a line 1.0.10 kept whose numbers a kept line holds already is not taken twice",
		#store.lines == linesThen + 2 and Ma.counter("glog.migrateDropped") == refused + 1, #store.lines - linesThen)
	check("kept as lines: another journal's lines taken in among ours", LogKeptRight(guild, Ma))

	-- Strings that are no line, and a second copy of one, are left out at
	-- login; the rest is kept as it was, the gap marks looked at again.
	local snapshot = {}
	for index, one in ipairs(store.lines) do snapshot[index] = one end
	Ma.logout()
	saved = Saved()
	table.insert(saved.lines, 3, "nonsense")
	table.insert(saved.lines, 5, 42)
	table.insert(saved.lines, 11, saved.lines[10])
	table.insert(saved.lines, 20, "j;Odd;;;;notadate;1;;" .. Acc() .. "=999999")
	table.insert(saved.lines, 25, "j;Odd;;;;1;1;;" .. Acc() .. "=7,")
	local newest = Ma.ns.GuildLog.DecodeLine(saved.lines[#saved.lines])
	local bare = ("j;Bare Ash;;;;%d;%d;x;"):format(newest.at, newest.seen)
	saved.lines[#saved.lines + 1] = bare
	saved.lines[#saved.lines + 1] = bare
	snapshot[#snapshot + 1] = bare
	local dropped = Ma.counter("glog.dropped")
	Ma.login()
	advance(1)
	store = Ma.db().guildLog[guild]
	local kept = #store.lines == #snapshot
	for index, one in ipairs(snapshot) do
		if store.lines[index] ~= one then kept = false end
	end
	check("strings that are no line, and a second copy of one, are left out at login, the rest kept as it was", kept
		and Ma.counter("glog.dropped") == dropped + 6, ("%d lines for %d"):format(#store.lines, #snapshot))
	check("kept as lines: lines left out at login", LogKeptRight(guild, Ma))

	-- Another guild: its own log, the first one's left as it was.
	local beforeAnnex = {}
	for index, one in ipairs(store.lines) do beforeAnnex[index] = one end
	Mock.GuildEvent(annex, "join", "Pell Varn")
	Mock.GuildEvent(annex, "invite", "Maren Holt", "Quin Sorrel")
	Ma.state.guild = annex
	Ma.fire("PLAYER_GUILD_UPDATE", "player")
	local done = Mock.advanceUntil(function()
		local logs = Ma.db().guildLog
		return logs[annex] ~= nil and #logs[annex].lines == 2
	end, 300)
	local untouched = #Ma.db().guildLog[guild].lines == #beforeAnnex
	for index, one in ipairs(beforeAnnex) do
		if Ma.db().guildLog[guild].lines[index] ~= one then untouched = false end
	end
	check("a guild changed: the new guild's log kept apart, the old one's left as it was", done and untouched)
	check("kept as lines: two guilds' logs", LogKeptRight(annex, Ma) and LogKeptRight(guild, Ma))
	local errors = Ma.db().errors
	check("Maren Holt: no error recorded", #errors == 0, errors[1] and (tostring(errors[1].where) .. ": " .. tostring(errors[1].message)))
	Ma.logout()
end
CompactLines()

-- Old lines and trims. Two reads of a line over a day old may be a day
-- apart (seen: 25 hours), and a read past a month gives a rough date, days
-- off: a line first placed by date alone still finds its other copy. And a
-- trim that leaves the line after a hole first takes its gap mark off: no
-- line is before it.
do
local function OldLines()
	local DAY = 86400
	-- A join written to a guild's log, dated `at` when given.
	local function Join(guild, name, at)
		Mock.GuildEvent(guild, "join", name)
		local log = Mock.guildLogs[guild]
		if at then log[#log].at = at end
		return log[#log]
	end

	-- A trim to the line after a hole.
	do
		local guild = "Lamp Attic"
		local Ro = NewClient({ name = "Rook Danner", guid = Guid(322), class = "WARLOCK", guild = guild, lifetime = 10, rank = 0 })
		local roster = Mock.GuildRoster()
		roster[#roster + 1] = { guid = Ro.guid, rank = 0 }
		Mock.SetGuildRoster(roster)
		local FIRST = { "Arlo", "Bess", "Cato", "Dina", "Ezra", "Fern", "Gus", "Hilde" }
		local LAST = { "Ames", "Birch", "Cole", "Drake", "Eld", "Fisk", "Grey", "Hart", "Isles", "Jope", "Kemp", "Lyle" }
		local made = 0
		local function Recruits(howMany)
			for _ = 1, howMany do
				made = made + 1
				Join(guild, FIRST[made % #FIRST + 1] .. " " .. LAST[math.floor(made / #FIRST) % #LAST + 1])
				advance(30)
			end
		end
		local function Read()
			Ro.env.QueryGuildEventLog()
			advance(0.5)
		end
		-- Two reads, then a hole: the line after it, 51st, is marked.
		Recruits(30)
		Ro.login()
		advance(30)
		Recruits(20)
		Read()
		Recruits(110)
		Read()
		local GL = Ro.ns.GuildLog
		local store = Ro.db().guildLog[guild]
		local linesBefore = #store.lines
		local marked = store.lines[51] and GL.DecodeLine(store.lines[51])
		-- The next read goes past the cap: its trim (no copy held: down a
		-- little under it) takes the 50 lines before the hole.
		local cap = GL.MAX_EVENTS
		GL.MAX_EVENTS = linesBefore + 2 - 50
		while math.floor(GL.MAX_EVENTS * (1 - GL.TRIM_ROOM)) < linesBefore + 2 - 50 do GL.MAX_EVENTS = GL.MAX_EVENTS + 1 end
		Recruits(2)
		Read()
		GL.MAX_EVENTS = cap
		store = Ro.db().guildLog[guild]
		local first = store.lines[1] and GL.DecodeLine(store.lines[1])
		check("a trim that leaves the line after a hole first takes its gap mark off: no line is before it", linesBefore == 150
			and marked and marked.gap and first and first.player == marked.player and not first.gap and #store.lines == linesBefore + 2 - 50
			and Ro.counter("glog.trimCopies") == 0,
			("%d lines, then %d, first marked %s, %d copies"):format(linesBefore, #store.lines, tostring(first and first.gap),
			Ro.counter("glog.trimCopies")))
		check("kept as lines: trimmed to the line after a hole", LogKeptRight(guild, Ro))
		Ro.logout()
	end

	-- A line over a day old, held from another officer's journal, that our
	-- first read dates 25 hours apart: one line.
	do
		local guild = "Lamp Cellar"
		local Ne = NewClient({ name = "Nell Ostry", guid = Guid(323), class = "MAGE", guild = guild, lifetime = 10, rank = 0 })
		local roster = Mock.GuildRoster()
		roster[#roster + 1] = { guid = Ne.guid, rank = 0 }
		Mock.SetGuildRoster(roster)
		-- A first session while the guild's log is still empty: nothing kept.
		Ne.login()
		advance(30)
		Ne.logout()
		local names = { "Sela Brin", "Tam Orrin", "Ute Vale", "Wyn Carrow" }
		local stamp = Mock.Server()
		for index, name in ipairs(names) do Join(guild, name, stamp - 2 * DAY + index * 60) end
		-- Another officer read them an hour ago, and its client dated the
		-- first one a day and an hour before ours does.
		local foreign = "c0ffee22"
		local seen, lines = stamp - 3600, {}
		for index, line in ipairs(Mock.guildLogs[guild]) do
			local at = seen - math.floor((seen - line.at) / 3600) * 3600 - (index == 1 and 25 * 3600 or 0)
			lines[index] = Ne.ns.GuildLog.EncodeLine({ type = "join", player = line.player1, at = at, seen = seen, ids = { [foreign] = index } })
		end
		Ne.saved.guildLog = Ne.saved.guildLog or {}
		Ne.saved.guildLog[guild] = { lines = lines, starts = {}, heads = { [foreign] = #lines } }
		Ne.login()
		advance(30)
		local events = Ne.ns.GuildLog.Decoded(Ne.db().guildLog[guild])
		local acc, once = Ne.db().accountId, #events == #names
		for index, event in ipairs(events) do
			if event.player ~= names[index] or event.ids[foreign] ~= index or event.ids[acc] ~= index then once = false end
		end
		check("a line over a day old, held from another officer's journal and read by us dated 25 hours apart, is kept once", once,
			("%d lines for %d"):format(#events, #names))
		check("kept as lines: an old line read a day apart", LogKeptRight(guild, Ne))
		Ne.logout()
	end

	-- An officer who read a line early holds it to the hour; one who read it
	-- past a month holds a rough date, days off (the client counts months
	-- past a month, whatever their length). The early read, placed by date
	-- alone, finds the rough copy: one line, dated to the hour.
	do
		local guild = "Lamp Loft"
		local Od = NewClient({ name = "Odile Brand", guid = Guid(324), class = "DRUID", guild = guild, lifetime = 10, rank = 0 })
		local Pi = NewClient({ name = "Piet Marl", guid = Guid(325), class = "HUNTER", guild = guild, lifetime = 10, rank = 1 })
		local roster = Mock.GuildRoster()
		roster[#roster + 1] = { guid = Od.guid, rank = 0 }
		roster[#roster + 1] = { guid = Pi.guid, rank = 1 }
		Mock.SetGuildRoster(roster)
		local stamp = Mock.Server()
		local oldest = Join(guild, "Ansel Rook", stamp - 29 * DAY)
		Join(guild, "Bea Corran", stamp - 2 * DAY)
		Join(guild, "Cyr Hollis", stamp - 2 * DAY + 60)
		local function Lines(client) return client.ns.GuildLog.Decoded(client.db().guildLog[guild]) end
		local function Head(client, of)
			local logs = client.db().guildLog
			local log = logs and logs[guild]
			return log and log.heads[of.db().accountId] or 0
		end
		-- Piet reads the log while its first line is under a month old.
		Pi.login()
		advance(30)
		Pi.logout()
		local exact = Pi.ns.GuildLog.Decoded(Pi.saved.guildLog[guild])[1]
		-- Odile reads it once that line is past a month: a rough date, two
		-- days off here.
		oldest.at = oldest.at - 2 * DAY
		Od.login()
		advance(30)
		local rough = Lines(Od)[1]
		Pi.login()
		local done = Mock.advanceUntil(function() return Head(Od, Pi) == 3 and Head(Pi, Od) == 3 end, 300)
		local both = true
		for _, client in ipairs({ Od, Pi }) do
			local lines = Lines(client)
			if #lines ~= 3 then both = false end
			for _, event in ipairs(lines) do
				if not (event.ids[Od.db().accountId] and event.ids[Pi.db().accountId]) then both = false end
			end
		end
		check("a line read to the hour, placed by date alone, finds its copy read past a month with a rough date: one line", exact
			and not exact.approximate and rough and rough.approximate and exact.at - rough.at > 26 * 3600 and done and both,
			("%d and %d lines"):format(#Lines(Od), #Lines(Pi)))
		local kept = Lines(Od)[1]
		check("of a rough date and one to the hour, the one to the hour is kept", exact and kept and not kept.approximate
			and kept.at == exact.at and Lines(Pi)[1].at == exact.at)
		check("kept as lines: a rough date and one to the hour, kept once", LogKeptRight(guild, Od, Pi))
		Od.logout()
		Pi.logout()
	end
end
OldLines()
end

--------------------------------------------------------------------------------
section("The guild's event log past the cap: copies first, a few lines a frame")
--------------------------------------------------------------------------------

-- Past the cap the copies go before any line of the guild's history: here
-- those an officer still on 1.0.10 sends, each of its reads again, whole, a
-- new start. A line with a name left empty goes only where every line it
-- could be part of has the same names. In doubt both stay: two lines alike
-- in one read; two real lines alike on either side of a hole, read by one
-- officer or by two; a history that repeats itself with no new start
-- between, or less than a read apart. Lines alike dated further apart than
-- one line read twice are two, whatever stands next to them. The oldest go
-- only once no copy is left, a little under the cap. The work goes a few
-- lines a frame: a line changed meanwhile (by a read, or an officer's
-- answer) stays as it is. Played in a guild of its own: the first rank, an
-- officer on 1.0.10 and three officers more.
local function CapTrim()
	local guild = "Bell Tower"
	local Ka = NewClient({ name = "Kaia Fenmore", guid = Guid(331), class = "PALADIN", guild = guild, lifetime = 10, rank = 0 })
	local Pe = NewClient({ name = "Pell Dunrow", guid = Guid(332), class = "HUNTER", guild = guild, lifetime = 10, rank = 1 })
	local Ro = NewClient({ name = "Roswin Tell", guid = Guid(333), class = "DRUID", guild = guild, lifetime = 10, rank = 2 })
	local roster = Mock.GuildRoster()
	for _, entry in ipairs({ { Ka, 0 }, { Pe, 1 }, { Ro, 2 } }) do
		roster[#roster + 1] = { guid = entry[1].guid, rank = entry[2] }
	end
	Mock.SetGuildRoster(roster)
	-- Pell has not updated: names must match, nothing is put back together.
	Pe.onBoot = function(ns)
		ns.GuildLog.LOOSE = false
		ns.GuildLog.UNNAMED_TRIES = 0
		ns.GuildLog.Tidy = function() return 0 end
	end

	local truth, lost = {}, {}
	local function Event(kind, player1, player2, rank)
		Mock.GuildEvent(guild, kind, player1, player2, rank)
		local log = Mock.guildLogs[guild]
		truth[#truth + 1] = log[#log]
	end
	local FIRST = { "Aldo", "Brin", "Cela", "Dov", "Eira", "Fitz", "Gale", "Hesk" }
	local LAST = { "Amber", "Brack", "Crest", "Dorne", "Elder", "Flint", "Grove", "Heath", "Isen", "Jade", "Knoll", "Lark" }
	local made = 0
	-- Recruits, never the same name twice, every 30 seconds unless told; an
	-- officer given reads every 50.
	local function Recruits(howMany, reader, pace)
		for step = 1, howMany do
			made = made + 1
			local round = math.floor(made / (#FIRST * #LAST))
			local name = FIRST[made % #FIRST + 1] .. " " .. LAST[math.floor(made / #FIRST) % #LAST + 1]
				.. (round > 0 and " " .. ("I"):rep(round + 1) or "")
			if made % 2 == 0 then Event("join", name) else Event("invite", "Kaia Fenmore", name) end
			advance(pace or 30)
			if reader and step % 50 == 0 then
				reader.env.QueryGuildEventLog()
				advance(0.5)
			end
		end
	end
	local function Invites(...)
		for _, name in ipairs({ ... }) do
			Event("invite", "Kaia Fenmore", name)
			advance(30)
		end
	end
	local function Join(name)
		Event("join", name)
		advance(30)
	end
	local function LogOf(client)
		local logs = client.db().guildLog
		return logs and logs[guild] or nil
	end
	local function LinesOf(client)
		local log = LogOf(client)
		return log and client.ns.GuildLog.Decoded(log) or {}
	end
	local function Acc(client) return client.db().accountId end
	local function Head(client, of)
		local log = LogOf(client)
		return log and log.heads[Acc(of)] or 0
	end
	local function Read(client)
		client.env.QueryGuildEventLog()
		advance(0.5)
	end
	-- A read at once, in the middle of a frame's work.
	local function ReadNow(client)
		local held = {}
		for index, line in ipairs(Mock.guildLogs[guild]) do held[index] = line end
		client.heldGuildLog, client.heldGuildLogAt = held, Mock.Server()
		client.ns.GuildLog.Read()
	end
	-- The server's history against a client's log, each line of history
	-- matched to a line kept of its own (same type, names and rank, dated
	-- within the hour after it), the newest first: the first line not matched
	-- though a line before it is (nil: only the oldest went, and lines nobody
	-- read), and how many lines kept are matched to none.
	local function Against(client)
		local kept, total = {}, 0
		for _, event in ipairs(LinesOf(client)) do
			local key = table.concat({ event.type, event.player or "", event.by or "", event.localizedRank or "" }, ";")
			kept[key] = kept[key] or {}
			table.insert(kept[key], { at = event.at })
			total = total + 1
		end
		for _, list in pairs(kept) do table.sort(list, function(x, y) return x.at > y.at end) end
		local matched, lowest, hits = {}, nil, 0
		for index = #truth, 1, -1 do
			local line = truth[index]
			if not lost[index] then
				local acts = line.kind == "invite" or line.kind == "promote"
				local by, player = acts and line.player1 or nil, acts and line.player2 or line.player1
				local rank = line.kind == "promote" and line.rank or nil
				for _, one in ipairs(kept[table.concat({ line.kind, player or "", by or "", rank or "" }, ";")] or {}) do
					if not one.used and one.at >= line.at and one.at < line.at + 3600 then
						one.used, matched[index], hits = true, true, hits + 1
						lowest = index
						break
					end
				end
			end
		end
		for index = lowest or 1, #truth do
			if not lost[index] and not matched[index] then return index, total - hits end
		end
		return nil, total - hits
	end
	-- How many lines a client keeps of one type, names and rank (nil: empty).
	local function Count(client, kind, player, by, rank)
		local many = 0
		for _, event in ipairs(LinesOf(client)) do
			if event.type == kind and event.player == player and event.by == by and event.localizedRank == rank then many = many + 1 end
		end
		return many
	end
	-- The trim under way on a client's log, through the module's variables.
	local function Upvalue(fn, name, seen)
		if type(fn) ~= "function" or seen[fn] then return nil end
		seen[fn] = true
		for index = 1, 255 do
			local key, value = debug.getupvalue(fn, index)
			if not key then return nil end
			if key == name then return value end
			local deeper = Upvalue(value, name, seen)
			if deeper ~= nil then return deeper end
		end
	end
	local function Job(client)
		local trims = Upvalue(client.ns.GuildLog.Tidy, "trims", {})
		return trims and trims[LogOf(client)]
	end
	local function Keep(client) return math.floor(client.ns.GuildLog.MAX_EVENTS * (1 - client.ns.GuildLog.TRIM_ROOM)) end

	-- The guild's history, read by the first rank as it comes; two clicks on
	-- a promotion leave two real lines alike in one read.
	Ka.login()
	advance(30)
	local cap = Ka.ns.GuildLog.MAX_EVENTS
	Recruits(60, Ka)
	Invites("Tamsin Orle")
	Join("Tamsin Orle")
	Event("promote", "Kaia Fenmore", "Tamsin Orle", "Blade")
	advance(30)
	Event("promote", "Kaia Fenmore", "Bram Kettle", "Scout")
	Event("promote", "Kaia Fenmore", "Bram Kettle", "Scout")
	advance(30)
	Invites("Odo Varn")
	Recruits(40, Ka)
	Read(Ka)
	local missing, extra = Against(Ka)
	check("past the cap: the first rank holds the guild's history, each line once", missing == nil and extra == 0,
		("%s missing, %d more"):format(tostring(missing), extra))

	-- An officer on 1.0.10 reads the log five times, a name empty every
	-- other time: each read again, whole, a new start, 500 numbers for the
	-- server's 100 lines; the first rank's client takes them as they come.
	Pe.login()
	advance(25)
	for round = 1, 4 do
		Pe.state.unresolved = round % 2 == 1 and { ["Tamsin Orle"] = true } or nil
		Read(Pe)
	end
	local done = Mock.advanceUntil(function() return Head(Ka, Pe) == Head(Pe, Pe) and Head(Pe, Pe) == 500 end, 900)
	Pe.logout()
	local received = #LinesOf(Ka)
	check("past the cap: an officer on 1.0.10 sends each read again, and they come in as they are", done and received > #truth + 300,
		("%d numbers, %d at the first rank's, %d lines for %d"):format(Head(Pe, Pe), Head(Ka, Pe), received, #truth))

	-- Past the cap, the copies go first: each event once, with every
	-- journal's latest number; the two real lines of one read stay two; a
	-- name left empty goes with the only line it could be part of, and stays
	-- where it could be part of several. Nothing of the history goes.
	Join("Uma Spree")
	Ka.ns.GuildLog.MAX_EVENTS = #truth + 5
	Read(Ka)
	missing, extra = Against(Ka)
	local blade
	for _, event in ipairs(LinesOf(Ka)) do
		if event.type == "promote" and event.localizedRank == "Blade" then blade = event end
	end
	check("past the cap the copies go first, and no line of the history goes while one is left", missing == nil
		and LogOf(Ka).trimmed == nil and Ka.counter("glog.trimCopies") > 300 and #LinesOf(Ka) <= Ka.ns.GuildLog.MAX_EVENTS
		and Head(Ka, Pe) == 500 and blade ~= nil and blade.ids[Acc(Pe)] > 400 and blade.ids[Acc(Ka)] ~= nil,
		("%s missing, %d more, %d lines, %d copies, %s trimmed"):format(tostring(missing), extra, #LinesOf(Ka),
		Ka.counter("glog.trimCopies"), tostring(LogOf(Ka).trimmed)))
	check("two real lines alike in one read stay two past the cap", Count(Ka, "promote", "Bram Kettle", "Kaia Fenmore", "Scout") == 2)
	check("a name left empty goes with the only line it could be part of", Count(Ka, "promote", nil, "Kaia Fenmore", "Blade") == 0
		and Count(Ka, "promote", "Tamsin Orle", "Kaia Fenmore", "Blade") == 1)
	check("and stays where it could be part of several, once", extra == 2 and Count(Ka, "invite", nil, "Kaia Fenmore") == 1
		and Count(Ka, "join", nil) == 1, ("%d more"):format(extra))
	check("kept as lines: copies gone past the cap", LogKeptRight(guild, Ka))
	Ka.ns.GuildLog.MAX_EVENTS = cap

	-- Three hours on (the lines left with a name empty are dated far enough
	-- that no new line is taken for them), a history that repeats itself:
	-- three invites again a hundred lines later, read without a break (no
	-- new start between them).
	advance(3 * 3600)
	Invites("Quen Aske", "Rafe Dorn", "Sela Wynn")
	Recruits(100, Ka)
	Invites("Quen Aske", "Rafe Dorn", "Sela Wynn")
	Read(Ka)
	-- Two real lines alike on either side of a hole: a member who joins again
	-- an hour later, read by the first rank both times (a new start between
	-- them, the lines next to them not alike); three invites again just after
	-- the hole, less than a read apart.
	Join("Vel Orrin")
	Recruits(20)
	Invites("Tova Lenn", "Ulf Berrow", "Vida Kesk")
	Join("Wil Harrow")
	Read(Ka)
	Ka.logout()
	-- (lines nobody reads: lost)
	for _ = 1, 10 do
		lost[#truth + 1] = true
		Recruits(1)
	end
	Invites("Tova Lenn", "Ulf Berrow", "Vida Kesk")
	Recruits(86)
	Join("Vel Orrin")
	Recruits(10)
	Ka.login()
	advance(30)
	-- A member who joins, read by another officer alone, whose journal the
	-- first rank takes; who joins again, the first line of the first rank's
	-- read after a hole: two lines that no journal holds both.
	Recruits(100, Ka)
	Ka.logout()
	Ro.login()
	advance(30)
	Join("Nia Brask")
	Read(Ro)
	Recruits(50, nil, 10)
	Read(Ro)
	Recruits(50, nil, 10)
	Read(Ro)
	Ka.login()
	done = Mock.advanceUntil(function() return Head(Ka, Ro) == Head(Ro, Ro) and Head(Ro, Ka) == Head(Ka, Ka) end, 1200)
	Ro.logout()
	Join("Nia Brask")
	Recruits(99, nil, 10)
	Read(Ka)
	local nia = {}
	for _, event in ipairs(LinesOf(Ka)) do
		if event.type == "join" and event.player == "Nia Brask" then nia[#nia + 1] = event end
	end
	check("past the cap: real lines alike, read by one officer each, come in as two lines", done and #nia == 2
		and nia[1].ids[Acc(Ro)] ~= nil and nia[1].ids[Acc(Ka)] == nil and nia[2].ids[Acc(Ka)] ~= nil and nia[2].ids[Acc(Ro)] == nil,
		("%d"):format(#nia))
	local lines = #LinesOf(Ka)
	Join("Xan Pell")
	Ka.ns.GuildLog.MAX_EVENTS = lines
	Read(Ka)
	missing, extra = Against(Ka)
	check("past the cap, in doubt both stay: real lines alike on either side of a hole, read by one officer or by two",
		Count(Ka, "join", "Vel Orrin") == 2 and Count(Ka, "join", "Nia Brask") == 2,
		("%d %d"):format(Count(Ka, "join", "Vel Orrin"), Count(Ka, "join", "Nia Brask")))
	check("and a history that repeats itself, with no new start between or less than a read apart",
		Count(Ka, "invite", "Rafe Dorn", "Kaia Fenmore") == 2 and Count(Ka, "invite", "Ulf Berrow", "Kaia Fenmore") == 2
		and Count(Ka, "invite", "Tova Lenn", "Kaia Fenmore") == 2 and Count(Ka, "invite", "Vida Kesk", "Kaia Fenmore") == 2,
		("%d %d %d %d"):format(Count(Ka, "invite", "Rafe Dorn", "Kaia Fenmore"), Count(Ka, "invite", "Ulf Berrow", "Kaia Fenmore"),
		Count(Ka, "invite", "Tova Lenn", "Kaia Fenmore"), Count(Ka, "invite", "Vida Kesk", "Kaia Fenmore")))
	check("no copy held: the oldest go, down a little under the cap", #LinesOf(Ka) == Keep(Ka) and missing == nil and extra == 2
		and LogOf(Ka).trimmed == lines + 1 - Keep(Ka),
		("%d lines for %d, %s missing, %d more, %s trimmed"):format(#LinesOf(Ka), Keep(Ka), tostring(missing), extra,
		tostring(LogOf(Ka).trimmed)))
	check("kept as lines: the oldest gone past the cap, real lines alike kept", LogKeptRight(guild, Ka))
	Ka.ns.GuildLog.MAX_EVENTS = cap

	-- The officer on 1.0.10 is back for two reads more, again whole; past
	-- the cap again, its copies go first, then the oldest, a little under the
	-- cap: no copy is left.
	local held = #LinesOf(Ka)
	Pe.state.unresolved = nil
	Pe.login()
	advance(25)
	Pe.state.unresolved = { ["Xan Pell"] = true }
	Read(Pe)
	Pe.state.unresolved = nil
	Read(Pe)
	done = Mock.advanceUntil(function() return Head(Ka, Pe) == Head(Pe, Pe) end, 900)
	Pe.logout()
	local copies = Ka.counter("glog.trimCopies")
	Join("Yori Vant")
	Ka.ns.GuildLog.MAX_EVENTS = held + 1 - 20
	Read(Ka)
	copies = Ka.counter("glog.trimCopies") - copies
	missing, extra = Against(Ka)
	check("past the cap with copies held, they go first, then the oldest, a little under the cap: no copy is left", done
		and copies >= 199 and #LinesOf(Ka) == Keep(Ka) and missing == nil and extra == 3,
		("%d copies, %d lines for %d, %s missing, %d more"):format(copies, #LinesOf(Ka), Keep(Ka), tostring(missing), extra))
	check("kept as lines: copies then the oldest gone past the cap", LogKeptRight(guild, Ka))
	Ka.ns.GuildLog.MAX_EVENTS = cap

	-- A return to 1.0.10 after trims: the log saved holds nothing it does not
	-- leave as it is beside the lines. Its own reads go in `events`, its
	-- journal on from the head, a new start holding the server's hundred
	-- lines; back on this version, they are taken in and put back together.
	Ka.logout()
	local saved = Ka.saved.guildLog[guild]
	local KNOWN = { lines = true, starts = true, heads = true, merged = true, trimmed = true, count = true, asOf = true, readAt = true }
	local unknown
	for key in pairs(saved) do
		if not KNOWN[key] then unknown = key end
	end
	check("a log trimmed past the cap keeps only what 1.0.10 leaves as it is beside the lines", unknown == nil
		and type(saved.merged) == "table" and saved.count == #saved.lines, tostring(unknown))
	local head = saved.heads[Acc(Ka)]
	Recruits(6)
	local stamp = Mock.Server()
	local fromOld = {}
	for index = #truth - 99, #truth do
		local line = truth[index]
		local at = stamp - math.floor((stamp - line.at) / 3600) * 3600
		local event = { type = line.kind, at = at, seen = stamp, ids = { [Acc(Ka)] = head + #fromOld + 1 } }
		if line.kind == "invite" or line.kind == "promote" then event.by, event.player = line.player1, line.player2 else event.player = line.player1 end
		event.localizedRank = line.kind == "promote" and line.rank or nil
		fromOld[#fromOld + 1] = event
	end
	saved.events = fromOld
	saved.starts[Acc(Ka)] = saved.starts[Acc(Ka)] or {}
	saved.starts[Acc(Ka)][head + 1] = true
	saved.heads[Acc(Ka)] = head + #fromOld
	Ka.login()
	advance(1)
	missing, extra = Against(Ka)
	check("after a return to 1.0.10, its reads are taken in beside lines trimmed and put back together, each line once",
		missing == nil and extra == 3 and LogOf(Ka).events == nil, ("%s missing, %d more"):format(tostring(missing), extra))
	check("kept as lines: 1.0.10's reads taken in after trims", LogKeptRight(guild, Ka))

	-- A log saved past the cap (a session that ended before its trim did):
	-- the trim starts at login, once the tidying is done.
	Ka.logout()
	local savedLines = #Ka.saved.guildLog[guild].lines
	Ka.onBoot = function(ns) ns.GuildLog.MAX_EVENTS = savedLines - 20 end
	Ka.login()
	advance(1)
	missing, extra = Against(Ka)
	check("a log saved past the cap is trimmed at login", #LinesOf(Ka) == Keep(Ka) and missing == nil and extra == 3,
		("%d lines for %d, %s missing, %d more"):format(#LinesOf(Ka), Keep(Ka), tostring(missing), extra))
	check("kept as lines: trimmed at login", LogKeptRight(guild, Ka))
	Ka.onBoot = nil
	Ka.ns.GuildLog.MAX_EVENTS = cap

	-- The work a few lines a frame, the log kept right after each. A read
	-- meanwhile completes a name on a line about to be kept, and adds lines:
	-- that line stays as the read left it, its copies wait, and so do the
	-- oldest; a new look follows, past the cap still.
	local function NameOf(line) return line.kind == "join" and line.player1 or line.player2 end
	Ka.state.unresolved = { ["Zed Quarry"] = true }
	Join("Zed Quarry")
	Recruits(6)
	Read(Ka)
	local toggled
	for index = #truth, #truth - 5, -1 do
		if truth[index].kind == "invite" and not toggled then toggled = NameOf(truth[index]) end
	end
	Pe.state.unresolved = { ["Zed Quarry"] = true }
	Pe.login()
	advance(25)
	Pe.state.unresolved = { ["Zed Quarry"] = true, [toggled] = true }
	Read(Pe)
	Pe.state.unresolved = { ["Zed Quarry"] = true }
	Read(Pe)
	done = Mock.advanceUntil(function() return Head(Ka, Pe) == Head(Pe, Pe) end, 900)
	Pe.logout()
	Pe.state.unresolved = nil
	local zed = 0
	for _, event in ipairs(LinesOf(Ka)) do
		if event.type == "join" and event.player == nil and event.ids[Acc(Ka)] and event.ids[Acc(Pe)] then zed = zed + 1 end
	end
	local GL = Ka.ns.GuildLog
	local skipped, again, step = Ka.counter("glog.trimSkipped"), Ka.counter("glog.trimAgain"), GL.TRIM_STEP
	GL.TRIM_STEP = 5
	GL.MAX_EVENTS = #LinesOf(Ka) - 250
	Join("Ari Moss")
	ReadNow(Ka)
	local frames, right, why, meanwhile = 0, true, nil, false
	while frames < 20000 do
		Mock.advance(0.01)
		frames = frames + 1
		local ok, problem = LogKeptRight(guild, Ka)
		if not ok and right then right, why = false, ("frame %d: %s"):format(frames, tostring(problem)) end
		local job = Job(Ka)
		if not meanwhile and job and job.phase == "apply" then
			Ka.state.unresolved = nil
			Event("join", "Bo Lantry")
			ReadNow(Ka)
			meanwhile = true
		elseif meanwhile and not job then
			break
		end
	end
	missing = Against(Ka)
	check("a trim goes a few lines a frame, the log kept right after each", done and zed == 1 and meanwhile and right
		and frames > 50, why or ("%d frames, %d unnamed"):format(frames, zed))
	check("a line a read changed meanwhile stays as the read left it, and a new look follows past the cap",
		Ka.counter("glog.trimSkipped") > skipped and Ka.counter("glog.trimAgain") > again and Count(Ka, "join", "Zed Quarry") == 1
		and #LinesOf(Ka) == Keep(Ka) and missing == nil,
		("%d skipped, %d again, %d lines for %d, %s missing"):format(Ka.counter("glog.trimSkipped") - skipped,
		Ka.counter("glog.trimAgain") - again, #LinesOf(Ka), Keep(Ka), tostring(missing)))
	GL.TRIM_STEP, GL.MAX_EVENTS = step, cap

	-- A logout in the middle of the work: what is saved is a log kept right,
	-- each frame's work whole; the next session's trim takes it from there.
	Pe.login()
	advance(25)
	Pe.state.unresolved = { ["Bo Lantry"] = true }
	Read(Pe)
	Pe.state.unresolved = nil
	Read(Pe)
	done = Mock.advanceUntil(function() return Head(Ka, Pe) == Head(Pe, Pe) end, 900)
	Pe.logout()
	-- (three hours on: no line left with a name empty is taken for the next one)
	advance(3 * 3600)
	local copiesThen = Ka.counter("glog.trimCopies")
	GL.TRIM_STEP = 5
	GL.MAX_EVENTS = #LinesOf(Ka) - 230
	Join("Cy Vorne")
	ReadNow(Ka)
	frames = 0
	while frames < 20000 do
		Mock.advance(0.01)
		frames = frames + 1
		local job = Job(Ka)
		if job and job.phase == "apply" and Ka.counter("glog.trimCopies") > copiesThen then break end
	end
	local midway = Job(Ka) ~= nil and Ka.counter("glog.trimCopies") > copiesThen
	local capThen = GL.MAX_EVENTS
	Ka.logout()
	Ka.onBoot = function(ns) ns.GuildLog.MAX_EVENTS = capThen end
	Ka.login()
	advance(1)
	missing, extra = Against(Ka)
	check("a logout in the middle of a trim saves a log kept right, and the next session's trim takes it from there", done and midway
		and #LinesOf(Ka) == Keep(Ka) and missing == nil and LogKeptRight(guild, Ka),
		("%d lines for %d, %s missing, %d more"):format(#LinesOf(Ka), Keep(Ka), tostring(missing), extra))
	Ka.onBoot = nil
	Ka.logout()

	-- An officer's answer lands on a copy the trim has not taken yet: that
	-- copy stays as the answer left it, its numbers its own, the log kept
	-- right after each frame.
	do
		local NEW = "5eed0001"
		local PREFIX = "^([^;]*;[^;]*;[^;]*;[^;]*;[^;]*;)([^;]*);([^;]*);([ax]*);"
		local FIRST_ID = "^[^;]*;[^;]*;[^;]*;[^;]*;[^;]*;[^;]*;[^;]*;[ax]*;([^;,=]+)=(%d+)"
		Pe.login()
		advance(25)
		Read(Pe)
		Read(Pe)
		Ka.login()
		done = Mock.advanceUntil(function() return Head(Ka, Pe) == Head(Pe, Pe) end, 900)
		Pe.logout()
		GL = Ka.ns.GuildLog
		GL.TRIM_STEP = 5
		GL.MAX_EVENTS = #LinesOf(Ka) - 150
		skipped = Ka.counter("glog.trimSkipped")
		Join("Dax Mere")
		ReadNow(Ka)
		-- A copy not taken yet whose line kept is as it was looked at: the one
		-- nearest the end that a line of a new journal, dated the same, lands on
		-- (no line after it alike and dated the same).
		local function Pending(job)
			local list, where = LogOf(Ka).lines, {}
			for place, line in ipairs(list) do where[line] = place end
			local function Resolved(line)
				while job.alias[line] do line = job.alias[line] end
				return line
			end
			local best, bestPlace
			for serial = job.next, #job.order do
				local group = job.order[serial]
				if not group.absorbed and #group.members > 1 and where[Resolved(job.lines[group.keep])] then
					for _, position in ipairs(group.members) do
						local line = Resolved(job.lines[position])
						local place = where[line]
						if position ~= group.keep and place and (not best or place > bestPlace) then
							local kind, dated = line:match(PREFIX)
							local alone = true
							for later = place + 1, #list do
								local laterKind, laterDated = list[later]:match(PREFIX)
								if laterKind == kind and laterDated == dated then
									alone = false
									break
								end
							end
							if alone then best, bestPlace = line, place end
						end
					end
				end
			end
			return best
		end
		local copy, onCopy
		right, why, frames = true, nil, 0
		while frames < 20000 do
			Mock.advance(0.01)
			frames = frames + 1
			local ok, problem = LogKeptRight(guild, Ka)
			if not ok and right then right, why = false, ("frame %d: %s"):format(frames, tostring(problem)) end
			local job = Job(Ka)
			if copy == nil and job and job.phase == "apply" then
				copy = Pending(job) or false
				if copy then
					local kind, dated, read, marks = copy:match(PREFIX)
					local firstAcc, firstSeq = copy:match(FIRST_ID)
					Ka.fire("CHAT_MSG_ADDON", "KBS", ("J^%s^1^1^%s=1.1"):format(Acc(Pe), NEW), "GUILD", Pe.name)
					Ka.fire("CHAT_MSG_ADDON", "KBS", ("F^%s^1^e^%s%s;%s;%s"):format(NEW, kind, dated, read, (marks:gsub("x", ""))),
						"WHISPER", Pe.name)
					for _, event in ipairs(LinesOf(Ka)) do
						if event.ids[NEW] == 1 and event.ids[firstAcc] == tonumber(firstSeq) then onCopy = true end
					end
				end
			elseif copy ~= nil and not job then
				break
			end
		end
		missing = Against(Ka)
		check("a copy an officer's answer changes meanwhile stays as the answer left it, its numbers its own, the log kept"
			.. " right after each frame", done and onCopy and right and Ka.counter("glog.trimSkipped") > skipped and missing == nil,
			why or ("%s landed, %d skipped, %s missing"):format(tostring(onCopy), Ka.counter("glog.trimSkipped") - skipped,
			tostring(missing)))
		GL.TRIM_STEP, GL.MAX_EVENTS = step, cap
		Ka.logout()
	end

	-- Two officers more, logged in now. A promotion one reads with its name
	-- empty, the only named one it could be part of read by the other an hour
	-- later: no journal holds both, the lines next to them are not alike, so
	-- both stay. Two real lines alike at the two ends of a journal, the first
	-- of its first read and the last read, a hole between: no line next to
	-- them to compare, so both stay too.
	local Mav = NewClient({ name = "Mav Sorrel", guid = Guid(334), class = "MAGE", guild = guild, lifetime = 10, rank = 1 })
	local Lio = NewClient({ name = "Lio Brandt", guid = Guid(335), class = "ROGUE", guild = guild, lifetime = 10, rank = 1 })
	roster[#roster + 1] = { guid = Mav.guid, rank = 1 }
	roster[#roster + 1] = { guid = Lio.guid, rank = 1 }
	Mock.SetGuildRoster(roster)
	Mav.login()
	advance(25)
	-- (a name that does not come back on this officer's client as long as it plays)
	Mav.state.unresolved = { ["Orla Venn"] = true }
	Event("promote", "Kaia Fenmore", "Orla Venn", "Blade")
	advance(30)
	Read(Mav)
	Recruits(5, nil, 10)
	Event("join", "Lune Dace")
	advance(10)
	Recruits(98, nil, 10)
	advance(50 * 60)
	Event("promote", "Kaia Fenmore", "Joss Harl", "Blade")
	advance(10)
	Lio.login()
	done = Mock.advanceUntil(function() return Head(Lio, Lio) > 0 and Head(Lio, Mav) == Head(Mav, Mav) end, 1200)
	Lio.logout()
	Recruits(101, nil, 10)
	Lio.login()
	advance(25)
	Lio.ns.GuildLog.MAX_EVENTS = #LinesOf(Lio)
	Event("join", "Lune Dace")
	advance(10)
	Read(Lio)
	advance(5)
	check("past the cap, a name left empty that no journal holds with the only line it could be part of, nor two journals line up,"
		.. " stays", done and Count(Lio, "promote", nil, "Kaia Fenmore", "Blade") == 1
		and Count(Lio, "promote", "Joss Harl", "Kaia Fenmore", "Blade") == 1,
		("%d and %d"):format(Count(Lio, "promote", nil, "Kaia Fenmore", "Blade"), Count(Lio, "promote", "Joss Harl", "Kaia Fenmore", "Blade")))
	check("and two real lines alike at the two ends of a journal, no line next to them to compare, stay two",
		Count(Lio, "join", "Lune Dace") == 2 and Lio.counter("glog.trimCopies") == 0 and #LinesOf(Lio) == Keep(Lio),
		("%d, %d copies, %d lines for %d"):format(Count(Lio, "join", "Lune Dace"), Lio.counter("glog.trimCopies"), #LinesOf(Lio), Keep(Lio)))
	check("kept as lines: lines no journal holds both, and lines with nothing next to them, kept past the cap", LogKeptRight(guild, Lio))
	Lio.logout()
	Mav.logout()
	Mav.state.unresolved = nil

	-- The same promotion again more than a day later, the invite before it
	-- again too, read by one officer on either side of a hole: the lines
	-- before them alike, none after them to compare (the next read starts
	-- there), but dated further apart than one line read twice: both stay.
	do
		Lio.login()
		advance(25)
		local since = Mock.Server()
		Event("invite", "Kaia Fenmore", "Mira Toll")
		advance(60)
		Event("promote", "Kaia Fenmore", "Mira Toll", "Blade")
		advance(30)
		Read(Lio)
		Lio.logout()
		Recruits(110)
		advance(since + 20 * 3600 - Mock.Server())
		Event("invite", "Kaia Fenmore", "Mira Toll")
		advance(12 * 3600)
		Event("promote", "Kaia Fenmore", "Mira Toll", "Blade")
		advance(86400 + 600)
		Lio.login()
		advance(25)
		Lio.ns.GuildLog.MAX_EVENTS = #LinesOf(Lio)
		Join("Nell Arden")
		Read(Lio)
		advance(5)
		local promoted, invited = Count(Lio, "promote", "Mira Toll", "Kaia Fenmore", "Blade"), Count(Lio, "invite", "Mira Toll", "Kaia Fenmore")
		check("past the cap, real lines alike with lines alike before them, dated further apart than one line read twice, stay two",
			promoted == 2 and invited == 2 and #LinesOf(Lio) == Keep(Lio) and LogKeptRight(guild, Lio),
			("%d and %d, %d lines for %d"):format(promoted, invited, #LinesOf(Lio), Keep(Lio)))
		Lio.logout()
	end

	for _, client in ipairs({ Ka, Mav, Lio }) do
		local errors = client.db().errors
		check(client.name .. ": no error recorded", #errors == 0, errors[1] and (tostring(errors[1].where) .. ": " .. tostring(errors[1].message)))
	end
end
CapTrim()
end

--------------------------------------------------------------------------------
section("Bounties: the journal lines, the state, the sync")
--------------------------------------------------------------------------------

-- A price on an enemy's head, the pot, the prior that fills it, the claim and
-- its proof, what each giver owes each beneficiary, and what is paid. Played
-- in a guild of its own: a herald and five members.
do
local function Bounties()
	local guild = "Iron Lantern"
	local Od = NewClient({ name = "Odo Farrow", guid = Guid(401), class = "PRIEST", guild = guild, lifetime = 10, rank = 3 })
	local Br = NewClient({ name = "Brom Ferrecuir", guid = Guid(402), class = "WARRIOR", guild = guild, lifetime = 10, rank = 3 })
	local Ga = NewClient({ name = "Garance Morvel", guid = Guid(403), class = "MAGE", guild = guild, lifetime = 10, rank = 4 })
	local Rh = NewClient({ name = "Rhea Vantor", guid = Guid(404), class = "PALADIN", guild = guild, lifetime = 10, rank = 1 })
	local Ta = NewClient({ name = "Tamsin Hollow", guid = Guid(405), class = "ROGUE", guild = guild, lifetime = 10, rank = 3 })
	local Ed = NewClient({ name = "Edric Sorrel", guid = Guid(406), class = "HUNTER", guild = guild, lifetime = 10, rank = 3 })
	local everyone = { Od, Br, Ga, Rh, Ta, Ed }
	local roster = Mock.GuildRoster()
	for _, entry in ipairs({ { Od, 3 }, { Br, 3 }, { Ga, 4 }, { Rh, 1 }, { Ta, 3 }, { Ed, 3 } }) do
		roster[#roster + 1] = { guid = entry[1].guid, rank = entry[2] }
	end
	Mock.SetGuildRoster(roster)
	local heard = {}
	for _, client in ipairs(everyone) do
		client.login()
		heard[client] = {}
		for _, name in ipairs({ "BountyPosted", "BountyKill", "BountyTargetDown" }) do
			client.ns.Hook(name, function(...) table.insert(heard[client], { name = name, args = { ... } }) end)
		end
	end
	advance(120)
	local Tail = Od.ns.Util.Tail
	local R = Od.ns.Records
	local GOLD = 10000
	local function Target(index)
		local horde = HORDE[index]
		return { tail = Tail(horde.guid), name = horde.name, class = horde.class, race = horde.race, level = 60 }
	end
	local tGruk, tZaljin, tMoro, tSylas, tThrag, tVexa = Target(1), Target(2), Target(3), Target(4), Target(5), Target(6)
	local function Kill(client, target, how)
		client.state.lifetime = client.state.lifetime + 1
		client.ns.Records.AppendOwn({ type = "K", t = Mock.Server(), bucket = "w", how = how or "kb", vtail = target.tail,
			vname = target.name, vclass = target.class, vrace = target.race, vlevel = 60, mapID = 1424, x = 0.45, y = 0.62,
			guild = guild, lifeHK = client.state.lifetime })
	end
	local function Count(client, name)
		local n = 0
		for _, event in ipairs(heard[client]) do
			if event.name == name then n = n + 1 end
		end
		return n
	end
	-- Whether every client of the guild sees the same thing of a target.
	local function AllSee(fn)
		for _, client in ipairs(everyone) do
			if not fn(client.ns.Bounty, client) then return false end
		end
		return true
	end
	local function Settled(fn, limit) return (Mock.advanceUntil(function() return AllSee(fn) end, limit or 120)) end
	local function Debt(client, from, to, claim)
		local owes = client.ns.Bounty.Debts(Tail(from.guid))
		for _, debt in ipairs(owes) do
			if debt.to == Tail(to.guid) and (not claim or debt.claim.key == claim.key) then return debt end
		end
		return nil
	end

	-- The journal lines: each kind round trips, and what no honest client
	-- writes is refused.
	local id = Od.ns.Bounty.IdOf(Tail(Od.guid), 3)
	local samples = {
		{ type = "O", seq = 3, t = 1794009143, lifeHK = 12, ttail = tGruk.tail, tname = tGruk.name, tclass = "WARRIOR", trace = "Orc",
			tlevel = 60, copper = 30 * GOLD, days = 30, mode = "k", max = 5, note = "Camps the mill", tsex = 2 },
		{ type = "U", seq = 4, t = 1794009150, lifeHK = 12, id = id },
		{ type = "G", seq = 5, t = 1794009151, lifeHK = 12, id = id, copper = 0 },
		{ type = "V", seq = 6, t = 1794009152, lifeHK = 12, id = id, ctail = Tail(Br.guid), cseq = 9, v = "x" },
		{ type = "W", seq = 7, t = 1794009153, lifeHK = 12, ttail = tGruk.tail, mapID = 1424, x = 0.45, y = 0.62 },
		{ type = "Y", seq = 8, t = 1794009154, lifeHK = 12, id = id, ctail = Tail(Br.guid), cseq = 9, totail = Tail(Br.guid),
			copper = 150000, how = "m" },
		{ type = "R", seq = 9, t = 1794009155, lifeHK = 12, id = id, ctail = Tail(Br.guid), cseq = 9, fromtail = Tail(Od.guid), copper = 150000 },
	}
	local roundTrips = true
	for _, sample in ipairs(samples) do
		local line = R.Encode(sample)
		local decodedBack = line and R.Decode(line)
		local ok = decodedBack and R.Validate(decodedBack, 1794009200)
		if not ok then roundTrips = false end
		for key, value in pairs(sample) do
			if decodedBack and decodedBack[key] ~= value then roundTrips = false end
		end
	end
	check("each bounty line round trips and validates", roundTrips)
	local semicolon = R.Decode(R.Encode({ type = "O", seq = 1, t = 1794009143, lifeHK = 1, ttail = tGruk.tail, copper = 0, days = 0, mode = "1",
		note = "Camps; the|mill" }))
	check("a note keeps no separator nor escape character, and fits its bound", semicolon and semicolon.note == "Camps  the mill"
		and #R.Decode(R.Encode({ type = "O", seq = 1, t = 1, lifeHK = 1, ttail = tGruk.tail, copper = 0, days = 0, mode = "1",
			note = ("x"):rep(200) })).note == R.NOTE_MAX)
	local function Refused(fields)
		local forged = {}
		for key, value in pairs(samples[fields.from]) do forged[key] = value end
		for key, value in pairs(fields) do
			if key ~= "from" then forged[key] = value end
		end
		local line = R.Encode(forged)
		local decodedBack = line and R.Decode(line)
		return not (decodedBack and R.Validate(decodedBack, 1794009200))
	end
	check("a bounty line out of its bounds is refused", Refused({ from = 1, copper = R.MAX_COPPER + 1 }) and Refused({ from = 1, days = 2 })
		and Refused({ from = 1, mode = "z" }) and Refused({ from = 1, max = 4 }) and Refused({ from = 1, ttail = "Creature-0-1" })
		and Refused({ from = 2, id = "nope" }) and Refused({ from = 4, v = "y" }) and Refused({ from = 6, how = "z" })
		and Refused({ from = 6, copper = 0 }) and Refused({ from = 7, fromtail = "x" }) and Refused({ from = 3, copper = -1 }))
	local prior = { type = "K", seq = 2, t = 1794009100, bucket = "w", how = "kb", vtail = tGruk.tail, lifeHK = 12 }
	local after = { type = "K", seq = 4, t = 1794009200, bucket = "w", how = "kb", vtail = tGruk.tail, lifeHK = 13 }
	local moved = {}
	for key, value in pairs(samples[1]) do moved[key] = value end
	moved.lifeHK = 13
	check("a bounty line adds no HK: the chain runs through it, and breaks on a count that moves", R.CheckChain({ prior, samples[1], after })
		and not R.CheckChain({ prior, moved, after }))

	-- Odo puts thirty gold on Gruk's head for a month; the guild sees it.
	local gid = Od.ns.Bounty.Post(tGruk, 30 * GOLD, 30, "1", nil, "Camps the mill")
	local seen = Settled(function(Bn) local b = Bn.ForTarget(tGruk.tail) return b and b.id == gid and b.copper == 30 * GOLD end)
	local bounty = Rh.ns.Bounty.Get(gid)
	check("a member puts a price on a head, and every member's client sees the same bounty", gid ~= nil and seen and bounty.poster == Tail(Od.guid)
		and bounty.status == "open" and bounty.note == "Camps the mill" and bounty.ends == bounty.posted + 30 * 86400 and bounty.mode == "1",
		tostring(gid))
	check("a new bounty is news once for the others, never for its poster", Count(Rh, "BountyPosted") == 1 and Count(Br, "BountyPosted") == 1
		and Count(Od, "BountyPosted") == 0)

	-- The pot: Rhea gives ten, Tamsin five and a copper, Edric puts a price
	-- of his own on the same head, which only adds to it.
	Rh.ns.Bounty.Share(gid, 10 * GOLD)
	Ta.ns.Bounty.Share(gid, 2 * GOLD)
	advance(5)
	Ta.ns.Bounty.Share(gid, 5 * GOLD + 1)
	local edric = Ed.ns.Bounty.Post(tGruk, 2 * GOLD, 7, "1")
	local potOk = Settled(function(Bn)
		local b = Bn.Get(gid)
		local total, givers = Bn.Pot(b)
		return total == (30 + 10 + 5 + 2) * GOLD + 1 and givers == 4
	end)
	check("members give to the pot, change their share, and a price on a head already priced is a share", potOk and edric == gid
		and #Od.ns.Bounty.List("open") == 1)

	-- Brom lands the killing blow, Garance assists: one death, two journals.
	Kill(Br, tGruk, "kb")
	Kill(Ga, tGruk, "ast")
	local filled = Settled(function(Bn) local b = Bn.Get(gid) return b and b.status == "filled" and #b.claims == 1 end)
	bounty = Od.ns.Bounty.Get(gid)
	local claim = bounty.claims[1]
	local people = {}
	for _, person in ipairs(claim and claim.beneficiaries or {}) do people[person.tail] = person end
	check("a kill and an assist of the same death fill the bounty: one claim, witnessed, the killing blow is the hunter", filled
		and claim.level == "witnessed" and claim.hunter == Tail(Br.guid) and people[Tail(Br.guid)] and people[Tail(Ga.guid)]
		and people[Tail(Br.guid)].hunter and not people[Tail(Ga.guid)].hunter and Od.ns.Bounty.ForTarget(tGruk.tail) == nil)
	local toBrom, toGarance = Debt(Od, Od, Br), Debt(Od, Od, Ga)
	local tamsinBrom, tamsinGarance = Debt(Od, Ta, Br), Debt(Od, Ta, Ga)
	check("each giver owes each beneficiary an equal part, and what the division leaves goes to the hunter",
		toBrom and toBrom.copper == 15 * GOLD and toGarance and toGarance.copper == 15 * GOLD and Debt(Od, Rh, Br).copper == 5 * GOLD
		and tamsinBrom.copper == 25001 and tamsinGarance.copper == 25000 and Debt(Od, Ed, Ga).copper == GOLD
		and Od.ns.Bounty.DebtStatus(toBrom) == "owed")
	check("the beneficiaries hear they filled it, the poster and the givers that their target fell", Count(Br, "BountyKill") == 1
		and Count(Ga, "BountyKill") == 1 and Count(Od, "BountyTargetDown") == 1 and Count(Rh, "BountyTargetDown") == 1
		and Count(Ta, "BountyTargetDown") == 1 and Count(Ed, "BountyTargetDown") == 1 and Count(Br, "BountyTargetDown") == 0)

	-- Odo pays Brom by mail; Brom's client sees the gold come in.
	Od.ns.Bounty.Paid(toBrom, 15 * GOLD, "m")
	Br.ns.Bounty.Received(Debt(Br, Od, Br), 15 * GOLD)
	local paid = Settled(function(Bn, client)
		local debt = Debt(client, Od, Br)
		return debt and Bn.DebtStatus(debt) == "paid" and debt.received == 15 * GOLD
	end)
	check("a payment and its receipt are lines of their writers' journals, and the debt reads paid everywhere", paid
		and Od.ns.Bounty.DebtStatus(Debt(Od, Od, Ga)) == "owed")

	-- Edric kills Zaljin alone: the claim waits for a herald.
	local zid = Od.ns.Bounty.Post(tZaljin, 5 * GOLD, 7, "1")
	Settled(function(Bn) return Bn.ForTarget(tZaljin.tail) ~= nil end)
	Kill(Ed, tZaljin, "kb")
	local alone = Settled(function(Bn) local b = Bn.Get(zid) return b and #b.claims == 1 and b.claims[1].level == "alone" end)
	local zclaim = Od.ns.Bounty.Get(zid).claims[1]
	check("a death one journal holds is a claim alone: nothing is owed yet", alone and Od.ns.Bounty.DebtStatus(Debt(Od, Od, Ed, zclaim)) == "pending"
		and Od.ns.Bounty.Attention().toValidate == 1 and Rh.ns.Bounty.Attention().toValidate >= 1 and Br.ns.Bounty.Attention().toValidate == 0)
	local refusedRight = Br.ns.Bounty.Decide(Br.ns.Bounty.Get(zid).claims[1], "v")
	Rh.ns.Bounty.Decide(Rh.ns.Bounty.Get(zid).claims[1], "v")
	advance(5)
	Od.ns.Bounty.Decide(Od.ns.Bounty.Get(zid).claims[1], "x")
	local validated = Settled(function(Bn) local b = Bn.Get(zid) return b and b.claims[1] and b.claims[1].level == "validated" end)
	check("a herald validates a claim alone, and over the poster's contest; a member decides nothing", validated and refusedRight == nil
		and Od.ns.Bounty.DebtStatus(Debt(Od, Od, Ed, Od.ns.Bounty.Get(zid).claims[1])) == "owed")

	-- A contested claim fills nothing: the bounty opens again for the next prior.
	local mid = Ta.ns.Bounty.Post(tMoro, GOLD, 7, "1")
	Settled(function(Bn) return Bn.ForTarget(tMoro.tail) ~= nil end)
	Kill(Ed, tMoro, "kb")
	Settled(function(Bn) local b = Bn.Get(mid) return b and #b.claims == 1 end)
	Ta.ns.Bounty.Decide(Ta.ns.Bounty.Get(mid).claims[1], "x")
	local reopened = Settled(function(Bn) local b = Bn.Get(mid) return b and b.status == "open" and #b.claims == 0 end)
	advance(60)
	Kill(Br, tMoro, "kb")
	Kill(Ga, tMoro, "ast")
	local refilled = Settled(function(Bn) local b = Bn.Get(mid) return b and b.status == "filled" and b.claims[1] and b.claims[1].hunter == Tail(Br.guid) end)
	check("its poster contests a claim: the bounty opens again, and the next kill fills it", reopened and refilled)

	-- Each prior: at most three, ten minutes apart.
	local tid = Od.ns.Bounty.Post(tThrag, 2 * GOLD, 7, "k", 3)
	Settled(function(Bn) return Bn.ForTarget(tThrag.tail) ~= nil end)
	local function ThragDies()
		Kill(Br, tThrag, "kb")
		Kill(Ga, tThrag, "ast")
	end
	ThragDies()
	advance(300)
	ThragDies()
	advance(400)
	ThragDies()
	advance(700)
	ThragDies()
	advance(700)
	ThragDies()
	local each = Settled(function(Bn) local b = Bn.Get(tid) return b and b.status == "filled" and #b.claims == 3 end)
	local tb = Od.ns.Bounty.Get(tid)
	check("a bounty paid each kill: each death ten minutes after the last, up to its number, then it closes", each and tb.claims[2].number == 2
		and tb.claims[2].t - tb.claims[1].t >= 600 and tb.claims[3].t - tb.claims[2].t >= 600 and #Od.ns.Bounty.Debts(Tail(Od.guid)) >= 6)

	-- Withdrawal: by its poster or a herald, never by another member.
	local vid = Ta.ns.Bounty.Post(tVexa, 3 * GOLD, 3, "1")
	Settled(function(Bn) return Bn.ForTarget(tVexa.tail) ~= nil end)
	local denied = Ga.ns.Bounty.Withdraw(vid)
	Ga.ns.Records.AppendOwn({ type = "U", t = Mock.Server(), id = vid, lifeHK = Ga.state.lifetime })
	advance(10)
	local stillOpen = AllSee(function(Bn) return Bn.ForTarget(tVexa.tail) ~= nil end)
	Rh.ns.Bounty.Withdraw(vid)
	local withdrawn = Settled(function(Bn) local b = Bn.Get(vid) return b and b.status == "withdrawn" and b.withdrawnBy == Tail(Rh.guid) end)
	check("a member cannot withdraw another's bounty, even writing the line by hand; a herald can", denied == nil and stillOpen and withdrawn)

	-- Out of time: a day lasts a minute from here on, on every client.
	for _, client in ipairs(everyone) do client.ns.Bounty.DAY = 60 end
	local sid = Od.ns.Bounty.Post(tSylas, GOLD, 1, "1")
	Settled(function(Bn) return Bn.ForTarget(tSylas.tail) ~= nil end)
	advance(70)
	local expired = Settled(function(Bn) local b = Bn.Get(sid) return b and b.status == "expired" and Bn.ForTarget(tSylas.tail) == nil end)
	check("a bounty out of time is closed", expired)

	-- A payer late for too long: its new bounties and shares are refused.
	for _, client in ipairs(everyone) do client.ns.Bounty.REFUSED_AFTER = 60 end
	advance(120)
	local late = Ta.ns.Bounty.Post(tSylas, GOLD, 7, "1")
	advance(10)
	local refusedEverywhere = AllSee(function(Bn) return Bn.ForTarget(tSylas.tail) == nil end)
	for _, client in ipairs(everyone) do client.ns.Bounty.REFUSED_AFTER = 3 * 86400 end
	check("a payer late for too long has its new bounties refused by every client", late ~= nil and refusedEverywhere)

	-- A witness: a death one journal holds, seen by another member who did not hit.
	local wid = Od.ns.Bounty.Post(tVexa, GOLD, 7, "1")
	Settled(function(Bn) return Bn.ForTarget(tVexa.tail) ~= nil end)
	Kill(Ed, tVexa, "kb")
	advance(2)
	Rh.ns.Bounty.Witness(tVexa.tail, 1424, 0.45, 0.62)
	local witnessed = Settled(function(Bn) local b = Bn.Get(wid) return b and b.claims[1] and b.claims[1].level == "witnessed" end)
	check("a witness's line makes a death one journal holds a witnessed claim", witnessed
		and Od.ns.Bounty.Get(wid).claims[1].witness == Tail(Rh.guid))

	-- 1.0.11: who is asked about a claim, and only what came after the post.
	-- In a scope of its own (Lua's 200 locals); the board's checks below
	-- read three of its bounties.
	local claimIds = {}
	do
	local function NewTarget(number, name, class, race)
		Mock.AddPlayer(Guid(number), { name = name, class = class, race = race, faction = "Horde" })
		return { tail = Tail(Guid(number)), name = name, class = class, race = race, level = 60 }
	end
	local tOwn, tShared = NewTarget(131, "Murgash Tallow", "SHAMAN", "Orc"), NewTarget(132, "Velka Ironhoof", "DRUID", "Tauren")
	local tHonour, tHerald = NewTarget(133, "Sorn Ashwind", "MAGE", "Scourge"), NewTarget(134, "Dravik Coldvein", "ROGUE", "Troll")
	local tEarly = NewTarget(135, "Kesh Grimtusk", "HUNTER", "Orc")
	local claimAsks = {}
	for _, client in ipairs(everyone) do
		claimAsks[client] = 0
		client.ns.Hook("ClaimToValidate", function() claimAsks[client] = claimAsks[client] + 1 end)
	end
	local function RawDecision(client, bountyId, forClaim, decision, t)
		client.ns.Records.AppendOwn({ type = "V", t = t or Mock.Server(), id = bountyId, ctail = forClaim.ctail, cseq = forClaim.cseq, v = decision,
			lifeHK = client.state.lifetime })
	end
	local function Level(bountyId) return function(Bn) local b = Bn.Get(bountyId) return b and b.claims[1] and b.claims[1].level end end
	local function LevelIs(bountyId, level) return function(Bn) return Level(bountyId)(Bn) == level end end

	-- Edric prices a head with his gold alone and kills it alone: nothing
	-- happens, the bounty stays and nobody is asked; Brom's kill after it,
	-- alone, waits for a herald with the bounty open (1.0.12: a bounty fills
	-- at its first proven kill).
	local heraldWaits = Rh.ns.Bounty.Attention().toValidate
	local ownId = Ed.ns.Bounty.Post(tOwn, 2 * GOLD, 30, "1")
	Settled(function(Bn) return Bn.ForTarget(tOwn.tail) ~= nil end)
	Kill(Ed, tOwn, "kb")
	advance(10)
	check("the poster's own kill, on a bounty of his gold alone, does nothing: the bounty stays open and nobody is asked",
		AllSee(function(Bn) local b = Bn.Get(ownId) return b and b.status == "open" and #b.claims == 0 end)
		and claimAsks[Rh] == 0 and claimAsks[Od] == 0 and Rh.ns.Bounty.Attention().toValidate == heraldWaits)
	Kill(Br, tOwn, "kb")
	local ownWaits = Settled(function(Bn)
		local b = Bn.Get(ownId)
		return b and b.status == "open" and LevelIs(ownId, "alone")(Bn) and Bn.IsWaiting(b.claims[1])
	end)
	check("another member's kill alone after it waits for a word, the bounty still open, and the herald is asked", ownWaits
		and claimAsks[Rh] == 1 and Od.ns.Bounty.Get(ownId).claims[1].hunter == Tail(Br.guid))

	-- Odo's bounty, Brom gives too, Odo kills alone: Brom owes Odo once a
	-- herald validates; Odo, paid by it, is never asked and decides nothing,
	-- even writing the line by hand.
	local sharedId = Od.ns.Bounty.Post(tShared, 4 * GOLD, 30, "1")
	Settled(function(Bn) return Bn.ForTarget(tShared.tail) ~= nil end)
	Br.ns.Bounty.Share(sharedId, 2 * GOLD)
	Settled(function(Bn) local b = Bn.Get(sharedId) return b and select(2, Bn.Pot(b)) == 2 end)
	local posterWaits = Od.ns.Bounty.Attention().toValidate
	Kill(Od, tShared, "kb")
	local sharedAlone = Settled(LevelIs(sharedId, "alone"))
	local sharedClaim = Od.ns.Bounty.Get(sharedId).claims[1]
	local selfDecided = Od.ns.Bounty.Decide(sharedClaim, "v")
	RawDecision(Od, sharedId, sharedClaim, "v")
	advance(10)
	check("with another giver, the poster's own kill alone waits for a herald: the herald is asked, never the poster", sharedAlone
		and claimAsks[Rh] == 2 and claimAsks[Od] == 0 and selfDecided == nil and not Od.ns.Bounty.MayDecideClaim(sharedClaim)
		and Od.ns.Bounty.Attention().toValidate == posterWaits and AllSee(LevelIs(sharedId, "alone"))
		and Od.ns.Bounty.DebtStatus(Debt(Od, Br, Od, sharedClaim)) == "pending")
	Rh.ns.Bounty.Decide(Rh.ns.Bounty.Get(sharedId).claims[1], "v")
	local sharedValid = Settled(LevelIs(sharedId, "validated"))
	check("a herald validates it: the other giver owes the poster", sharedValid
		and Od.ns.Bounty.DebtStatus(Debt(Od, Br, Od, Od.ns.Bounty.Get(sharedId).claims[1])) == "owed")

	-- A herald paid by a kill decides nothing on it either.
	local heraldId = Od.ns.Bounty.Post(tHerald, 3 * GOLD, 30, "1")
	Settled(function(Bn) return Bn.ForTarget(tHerald.tail) ~= nil end)
	Kill(Rh, tHerald, "kb")
	Settled(LevelIs(heraldId, "alone"))
	local heraldClaim = Rh.ns.Bounty.Get(heraldId).claims[1]
	local heraldSelf = Rh.ns.Bounty.Decide(heraldClaim, "v")
	RawDecision(Rh, heraldId, heraldClaim, "v")
	advance(10)
	check("a herald paid by a kill is not asked and cannot validate it, even by hand", heraldSelf == nil and claimAsks[Rh] == 2
		and not Rh.ns.Bounty.MayDecideClaim(heraldClaim) and AllSee(LevelIs(heraldId, "alone"))
		and Od.ns.Bounty.MayDecideClaim(Od.ns.Bounty.Get(heraldId).claims[1]))
	-- Its poster, not paid by it, decides; a decision naming another bounty,
	-- or written before the death, is no decision on it.
	RawDecision(Od, sharedId, heraldClaim, "x")
	RawDecision(Od, heraldId, heraldClaim, "x", heraldClaim.t - 5)
	advance(10)
	check("a decision naming another bounty, or written before the death, counts for nothing", AllSee(LevelIs(heraldId, "alone")))
	Od.ns.Bounty.Decide(Od.ns.Bounty.Get(heraldId).claims[1], "v")
	check("the poster's decision on another member's kill counts", Settled(LevelIs(heraldId, "validated")))

	-- A bounty for honour: its poster's kill does nothing either; taken by
	-- another member, nothing is at stake: nobody is asked, no decision
	-- changes it.
	local honourId = Od.ns.Bounty.Post(tHonour, 0, 30, "1")
	Settled(function(Bn) return Bn.ForTarget(tHonour.tail) ~= nil end)
	Kill(Od, tHonour, "kb")
	advance(10)
	local honourStays = AllSee(function(Bn) local b = Bn.Get(honourId) return b and b.status == "open" and #b.claims == 0 end)
	local waits = Rh.ns.Bounty.Attention().toValidate
	Kill(Br, tHonour, "kb")
	local honourTaken = Settled(function(Bn) local b = Bn.Get(honourId) return b and b.status == "filled" and LevelIs(honourId, "free")(Bn) end)
	local honourClaim = Rh.ns.Bounty.Get(honourId).claims[1]
	RawDecision(Rh, honourId, honourClaim, "x")
	advance(10)
	check("a bounty for honour: its poster's kill does nothing, another's fills it with nothing at stake, nobody asked, no decision changes it",
		honourStays and honourTaken and claimAsks[Rh] == 2 and Rh.ns.Bounty.Attention().toValidate == waits
		and not Rh.ns.Bounty.MayDecideClaim(honourClaim) and Rh.ns.Bounty.Decide(honourClaim, "v") == nil
		and AllSee(function(Bn) return Bn.Get(honourId).status == "filled" and LevelIs(honourId, "free")(Bn) end))

	-- Only after the post: a death before it fills nothing; a witness's line
	-- written before it backs nothing, one written after it does.
	Kill(Ed, tEarly, "kb")
	advance(5)
	Rh.ns.Records.AppendOwn({ type = "W", t = Mock.Server(), ttail = tEarly.tail, mapID = 1424, x = 0.45, y = 0.62, lifeHK = Rh.state.lifetime })
	advance(5)
	local earlyId = Od.ns.Bounty.Post(tEarly, 2 * GOLD, 30, "1")
	advance(5)
	Kill(Ed, tEarly, "kb")
	local early = Settled(function(Bn) local b = Bn.Get(earlyId) return b and #b.claims == 1 and LevelIs(earlyId, "alone")(Bn) end)
	local earlyClaim = Od.ns.Bounty.Get(earlyId).claims[1]
	check("only what comes after the post counts: the death before it fills nothing, the witness before it backs nothing", early
		and earlyClaim.t >= Od.ns.Bounty.Get(earlyId).posted and earlyClaim.witness == nil)
	advance(2)
	Rh.ns.Bounty.Witness(tEarly.tail, 1424, 0.45, 0.62)
	check("a witness after the post backs it", Settled(LevelIs(earlyId, "witnessed"))
		and Od.ns.Bounty.Get(earlyId).claims[1].witness == Tail(Rh.guid))
	claimIds.shared, claimIds.herald, claimIds.honour = sharedId, heraldId, honourId
	end

	-- What the watch sees: a target on a plate, the guild's "seen", the zone,
	-- the deaths to it, being camped, joining the member who saw it.
	Mock.AddPlayer(Guid(120), { name = "Grokmar Sangfroid", class = "WARRIOR", race = "Orc", faction = "Horde", guild = "Blood Pact" })
	local grokmar = { tail = Tail(Guid(120)), name = "Grokmar Sangfroid", class = "WARRIOR", race = "Orc", level = 60 }
	local watched = {}
	for _, client in ipairs(everyone) do
		watched[client] = {}
		for _, name in ipairs({ "BountyNear", "BountySeen", "BountyInZone", "BountyPlate", "CampProposal", "BountyJoinAsk", "BountyPlatesPrompt" }) do
			client.ns.Hook(name, function(payload) table.insert(watched[client], { name = name, payload = payload }) end)
		end
	end
	local function Saw(client, name)
		local n, last = 0, nil
		for _, event in ipairs(watched[client]) do
			if event.name == name then n, last = n + 1, event.payload end
		end
		return n, last
	end
	Ta.ns.Prefs.Set("platesPrompt", true)
	local kid = Od.ns.Bounty.Post(grokmar, 5 * GOLD, 7, "1")
	Settled(function(Bn) return Bn.ForTarget(grokmar.tail) ~= nil end)
	check("enemy plates are asked about once, at an open bounty, where the setting says so", Saw(Ta, "BountyPlatesPrompt") == 1
		and Saw(Od, "BountyPlatesPrompt") == 0)
	Br.state.nameplates = { nameplate1 = Guid(120) }
	Br.fire("NAME_PLATE_UNIT_ADDED", "nameplate1")
	local quiet = Saw(Br, "BountyNear") == 0 and Saw(Br, "BountyPlate") == 0
	Br.ns.Prefs.Set("bountyNear", true)
	Ga.ns.Prefs.Set("bountyZone", true)
	Ta.state.mapID = 1425
	local sentBefore = #Mock.network.sent
	Br.fire("NAME_PLATE_UNIT_ADDED", "nameplate1")
	Br.fire("NAME_PLATE_UNIT_ADDED", "nameplate1")
	local nearCount, near = Saw(Br, "BountyNear")
	advance(5)
	local said = 0
	for index = sentBefore + 1, #Mock.network.sent do
		local sent = Mock.network.sent[index]
		if sent.from == "Brom Ferrecuir" and sent.channel == "GUILD" and sent.text:find("^S%^" .. grokmar.tail:gsub("%-", "%%-")) then said = said + 1 end
	end
	check("another guild keeps the watch off until its player turns it on", quiet)
	check("a target on a plate is in sight once per five minutes, and the guild is told where", nearCount == 1 and near.bounty.id == kid
		and near.how == "plate" and near.level == 60 and Saw(Br, "BountyPlate") >= 1)
	advance(5)
	local seenOd, followed = Saw(Od, "BountySeen")
	local zoneGa, inZone = Saw(Ga, "BountyInZone")
	check("the guild's \"seen\" goes out once, and alerts who follows the bounty wherever, a member in that zone", said == 1
		and seenOd == 1 and followed.signal.byName == "Brom Ferrecuir" and followed.sameZone == true and zoneGa == 1
		and inZone.bounty.id == kid and Saw(Ta, "BountySeen") == 0 and Saw(Ta, "BountyInZone") == 0, said)
	check("a bounty is near, in the zone or seen elsewhere, by what was heard", Br.ns.BountyWatch.Presence(Br.ns.Bounty.Get(kid)) == "near"
		and Od.ns.BountyWatch.Presence(Od.ns.Bounty.Get(kid)) == "zone" and Ta.ns.BountyWatch.Presence(Ta.ns.Bounty.Get(kid)) == "elsewhere")
	Ed.ns.Prefs.Set("bountyNear", true)
	sentBefore = #Mock.network.sent
	Ed.state.nameplates = { nameplate1 = Guid(120) }
	Ed.fire("NAME_PLATE_UNIT_ADDED", "nameplate1")
	local edSaid = false
	for index = sentBefore + 1, #Mock.network.sent do
		if Mock.network.sent[index].from == "Edric Sorrel" and Mock.network.sent[index].text:find("^S%^") then edSaid = true end
	end
	check("a member who sees the target right after another keeps quiet: one \"seen\" per two minutes for the guild",
		Saw(Ed, "BountyNear") == 1 and not edSaid)

	-- It kills Garance three times in a few minutes, each time just after she came back.
	Br.state.nameplates, Ed.state.nameplates = {}, {}
	Ga.ns.Prefs.Set("campOffer", true)
	local function DieTo(client)
		client.ns.Records.AppendOwn({ type = "D", t = Mock.Server(), bucket = "w", ktail = grokmar.tail, kname = grokmar.name, kclass = "WARRIOR",
			krace = "Orc", kkind = "p", mapID = 1424, x = 0.45, y = 0.62, lifeHK = client.state.lifetime, alive = 40 })
	end
	for _ = 1, 3 do
		DieTo(Ga)
		advance(80)
	end
	local camped, proposal = Saw(Ga, "CampProposal")
	local presence, signal = Od.ns.BountyWatch.Presence(Od.ns.Bounty.Get(kid))
	check("a member's death to the target is a signal too, under the five minutes between alerts", presence == "zone"
		and signal.how == "killedUs" and signal.victim == "Garance Morvel" and Saw(Od, "BountySeen") == 1)
	DieTo(Ga)
	advance(5)
	check("three deaths in an hour to one enemy, each just after coming back, offer a bounty on it, once a day", camped == 1
		and Saw(Ga, "CampProposal") == 1 and proposal.tail == grokmar.tail and proposal.name == grokmar.name and proposal.deaths == 3
		and proposal.minutes >= 2)

	-- The player's own death to a target alerts the others, never the player.
	-- (A day lasts a minute here: the gaps between alerts are taken out a
	-- moment rather than waited for.)
	for _, client in ipairs({ Ga, Od }) do client.ns.BountyWatch.ALERT_GAP = 0 end
	local gaZone, odSeen = Saw(Ga, "BountyInZone"), Saw(Od, "BountySeen")
	DieTo(Ga)
	local _, heardIn = Mock.advanceUntil(function() return Saw(Od, "BountySeen") > odSeen end, 30)
	for _, client in ipairs({ Ga, Od }) do client.ns.BountyWatch.ALERT_GAP = 300 end
	check("a member's own death to a target is no alert of its own, the others are told", Saw(Ga, "BountyInZone") == gaZone
		and Saw(Od, "BountySeen") == odSeen + 1, ("%d %d %d"):format(Saw(Ga, "BountyInZone") - gaZone, Saw(Od, "BountySeen") - odSeen, heardIn))

	-- In a fight a target on a plate gets its claw, no band: the first look
	-- after the fight brings it. A dead target, nothing.
	local nearGap = Br.ns.BountyWatch.NEAR_GAP
	Br.ns.BountyWatch.NEAR_GAP = 0
	Br.state.nameplates = { nameplate1 = Guid(120) }
	local nearBefore, platesBefore = Saw(Br, "BountyNear"), Saw(Br, "BountyPlate")
	Br.state.combat = true
	Br.fire("NAME_PLATE_UNIT_ADDED", "nameplate1")
	local fightNear, fightPlates = Saw(Br, "BountyNear"), Saw(Br, "BountyPlate")
	Br.state.combat = false
	Br.fire("NAME_PLATE_UNIT_ADDED", "nameplate1")
	check("in a fight a target in sight has the claw on its plate, no band; the first look after the fight brings the band",
		fightNear == nearBefore and fightPlates == platesBefore + 1 and Saw(Br, "BountyNear") == nearBefore + 1,
		("%d %d %d"):format(fightNear - nearBefore, fightPlates - platesBefore, Saw(Br, "BountyNear") - nearBefore))
	Br.state.deadGuids = { [Guid(120)] = true }
	local platesAlive = Saw(Br, "BountyPlate")
	Br.fire("NAME_PLATE_UNIT_ADDED", "nameplate1")
	check("a dead target has neither", Saw(Br, "BountyPlate") == platesAlive)
	Br.state.deadGuids, Br.state.nameplates = nil, {}
	Br.ns.BountyWatch.NEAR_GAP = nearGap

	-- A target in sight: the guild's word on it is no alert, the player sees
	-- it (its plate stays, the watch looks at it every 2 s). What was on its
	-- way arrives first: a "seen" newer than the death would hide it.
	Od.ns.Prefs.Set("bountyNear", true)
	Od.state.nameplates = { nameplate1 = Guid(120) }
	Od.fire("NAME_PLATE_UNIT_ADDED", "nameplate1")
	advance(15)
	for _, client in ipairs({ Ga, Od }) do client.ns.BountyWatch.ALERT_GAP = 0 end
	local odInSight = Saw(Od, "BountySeen")
	local diedAt = Mock.Server()
	DieTo(Ga)
	local signalled, waited = Mock.advanceUntil(function()
		local last = Od.ns.BountyWatch.Heard(grokmar.tail)
		return last ~= nil and last.how == "killedUs" and last.t >= diedAt
	end, 30)
	for _, client in ipairs({ Ga, Od }) do client.ns.BountyWatch.ALERT_GAP = 300 end
	local lastSignal = Od.ns.BountyWatch.Heard(grokmar.tail) or {}
	check("a target in sight: the guild's word on it is kept, but no alert", signalled and Saw(Od, "BountySeen") == odInSight,
		("%s %d %d %s %s %s"):format(tostring(signalled), waited, Saw(Od, "BountySeen") - odInSight, tostring(lastSignal.how),
		tostring(lastSignal.t and lastSignal.t - diedAt), tostring(Od.ns.BountyWatch.Presence(Od.ns.Bounty.Get(kid)))))
	Od.state.nameplates = {}
	Od.ns.Prefs.Set("bountyNear", nil)

	-- Odo goes there: a waypoint, and a request to join Brom's group.
	local waypoint = Od.ns.BountyWatch.Waypoint(1424, 0.45, 0.62)
	Od.ns.BountyWatch.AskJoin("Brom Ferrecuir", grokmar.tail)
	advance(5)
	local asked, ask = Saw(Br, "BountyJoinAsk")
	check("a waypoint goes on the map, and a request to join reaches the member who saw the target", waypoint
		and Od.state.waypoint.uiMapID == 1424 and Od.state.superTracked == true and asked == 1 and ask.from == "Odo Farrow"
		and ask.bounty.id == kid and Od.said("Brom Ferrecuir"))
	local chatBefore = #Od.chat
	advance(60)
	local unanswered = false
	for index = chatBefore + 1, #Od.chat do
		if Od.chat[index]:find("Brom Ferrecuir", 1, true) then unanswered = true end
	end
	check("a request nobody answers is said in the chat after a minute", unanswered)

	-- Rhea sees it die close by, without having hit it.
	local rhHead = Rh.db().authors[Rh.guid].head
	Rh.fire("UNIT_DIED", Guid(120))
	advance(6)
	local last = Rh.ns.Records.Get(Rh.guid, Rh.db().authors[Rh.guid].head)
	check("a member who sees a target die close by, unhit, writes itself a witness", Rh.db().authors[Rh.guid].head == rhHead + 1
		and last and last.type == "W" and last.ttail == grokmar.tail)
	check("enemy plates turn on, always shown, as far as the game lets them reach", Od.ns.BountyWatch.PlatesOn() == false
		and Od.ns.BountyWatch.EnablePlates() == 60 and Od.ns.BountyWatch.PlatesOn() == true)

	-- The board: the Bounties tab, its forms, the Hunt tab's column, the mailbox.
	Od.ns.UI.Show()
	Od.ns.UI.SelectTab("bounties")
	local board = Od.ns.UI.Frame()
	local tab = board and board.tabFrames.bounties
	local openRows = tab and tab.list.data or {}
	check("the Bounties tab lists the open bounties, the latest changed first", tab ~= nil and #openRows == #Od.ns.Bounty.List("open")
		and #openRows >= 1 and openRows[1].id ~= nil, #openRows)
	tab.views.buttons[3]:GetScript("OnClick")(tab.views.buttons[3])
	check("its views show the filled ones and all of them", #tab.list.data == #Od.ns.Bounty.List("all") and #tab.list.data > #openRows)
	Od.ns.UI.SelectBounty(gid)
	local detail = tab.detail
	check("a bounty chosen shows who put it, how it pays, its pot and its kills", detail.title:GetText():find("Gruk Bonecrusher", 1, true) ~= nil
		and detail.claims[1].line:GetText():find("Brom Ferrecuir", 1, true) ~= nil and detail.givers[1]:GetText():find("Odo Farrow", 1, true) ~= nil
		and detail.add:IsShown() == false)
	-- 1.0.11: a claim's buttons, never on a kill that pays the player nor on
	-- one with nothing at stake, which says it is for honour.
	Od.ns.UI.SelectBounty(claimIds.shared)
	local paidHidden = not detail.claims[1].validate:IsShown() and not detail.claims[1].contest:IsShown()
	Od.ns.UI.SelectBounty(claimIds.herald)
	local othersShown = not detail.claims[1].validate:IsShown() and detail.claims[1].contest:IsShown()
	Od.ns.UI.SelectBounty(claimIds.honour)
	check("a claim's buttons: none on a kill that pays the poster, a contest on another's validated kill, none for honour, which says so",
		paidHidden and othersShown and detail.claims[1].line:GetText():find(Od.ns.L.CLAIM_FREE, 1, true) ~= nil
		and not detail.claims[1].validate:IsShown() and not detail.claims[1].contest:IsShown())
	-- The same on the Savages look's card, filled into a card of the test's own.
	local function CardLines(bountyId)
		local card = { y = 0, lines = {} }
		for _, name in ipairs({ "Begin", "Section", "Portrait", "Para", "Big", "Check", "Buttons", "Row", "Finish" }) do card[name] = function() end end
		function card.Line(self, cardLine, buttons) self.lines[#self.lines + 1] = { text = cardLine, buttons = buttons or {} } end
		Od.ns.UI.BountyCard(card, Od.ns.Bounty.Get(bountyId))
		return card.lines
	end
	local sharedCard, heraldCard, honourCard = CardLines(claimIds.shared), CardLines(claimIds.herald), CardLines(claimIds.honour)
	check("and on the Savages card: none on a kill that pays the poster, a contest on another's validated kill, none for honour",
		sharedCard[1] and #sharedCard[1].buttons == 0 and heraldCard[1] and #heraldCard[1].buttons == 1 and honourCard[1]
		and #honourCard[1].buttons == 0 and honourCard[1].text:find(Od.ns.L.CLAIM_FREE, 1, true) ~= nil)
	local formTarget = Target(6)
	formTarget.name = "Vexa Cinderhorn"
	Rh.ns.UI.OpenBountyForm(formTarget, { copper = 12 * GOLD, days = 3, mode = "k", max = 10, note = "Form test" })
	local formId = Rh.ns.UI.SubmitBountyForm()
	Settled(function(Bn) local b = Bn.ForTarget(tVexa.tail) return b and b.copper == 12 * GOLD end)
	local posted = Od.ns.Bounty.ForTarget(tVexa.tail)
	check("the form puts a price on a head: amount, time, each kill and its number, note", formId ~= nil and posted
		and posted.mode == "k" and posted.max == 10 and posted.days == 3 and posted.note == "Form test" and Rh.said("Vexa Cinderhorn"))
	Ga.ns.UI.OpenPotForm(Ga.ns.Bounty.ForTarget(tVexa.tail))
	local potDialog = Ga.env.KilledBySavagesBountyDialog
	potDialog.shareGold:SetText("3")
	potDialog.shareSilver:SetText("50")
	local shared = Ga.ns.UI.SubmitPotForm(false)
	Settled(function(Bn) local b = Bn.ForTarget(tVexa.tail) return b and b.pot[Tail(Ga.guid)] == 35000 end)
	check("the pot form gives a share", shared == true and Od.ns.Bounty.ForTarget(tVexa.tail).pot[Tail(Ga.guid)] == 35000)
	Od.ns.UI.SelectTab("hunt")
	local hunt = board.tabFrames.hunt
	local pricedRow
	for _, row in ipairs(hunt and hunt.victimRows or {}) do
		if row.tail == tVexa.tail then pricedRow = row end
	end
	check("the Hunt tab shows the price on an enemy's head", pricedRow ~= nil and pricedRow.bountyId ~= nil and pricedRow.bountyText ~= "")
	Od.ns.UI.Hide()

	-- The Options tab's four pages; each setting follows the guild until touched.
	Od.ns.UI.SelectTab("options")
	local options = board.tabFrames.options
	local nearBox
	for _, box in ipairs(options.prefBoxes or {}) do
		if box.key == "bountyNear" then nearBox = box end
	end
	local untouched = Od.ns.Prefs.Touched("bountyNear") == false and nearBox and nearBox:GetChecked() == false
	Od.ns.UI.SelectOptionPage(options, "bounties")
	nearBox:SetChecked(true)
	nearBox:GetScript("OnClick")(nearBox)
	options.lookGroup.buttons[2]:GetScript("OnClick")(options.lookGroup.buttons[2])
	check("the Options tab has four pages; a box touched stays the player's, the look is chosen there", options.pages.tests ~= nil
		and options.pages.bounties:IsShown() and not options.pages.general:IsShown() and untouched
		and Od.ns.Prefs.Get("bountyNear") == true and Od.ns.Prefs.Touched("bountyNear") and Od.ns.Prefs.Get("look") == "classic")
	Od.ns.Prefs.Set("look", nil)
	Od.ns.Prefs.Set("bountyNear", nil)
	local chatCount = #Od.chat
	Od.slash("essai liste")
	check("/kbs essai lists the tests, or says they are not in this build", #Od.chat > chatCount)
	Od.ns.UI.Hide()

	-- The mailbox: Odo still owes Garance for Gruk.
	local toPay = Od.ns.Mailbox.ToPay()
	local first = toPay[1]
	Od.env.SendMailNameEditBox = Od.env.CreateFrame("EditBox")
	Od.env.SendMailSubjectEditBox = Od.env.CreateFrame("EditBox")
	local prepared, mailName, mailSubject, mailCopper = Od.ns.Mailbox.Prepare(first)
	check("at the mailbox, what is owed is listed and a mail is filled in for it", #toPay >= 1 and prepared
		and Od.env.SendMailNameEditBox:GetText() == mailName and Od.env.SendMailSubjectEditBox:GetText() == mailSubject
		and mailSubject:find("[KBS]", 1, true) == 1 and mailCopper == first.copper - first.paid)
	local paidDebt = Od.ns.Mailbox.OnSent(mailName, mailSubject, mailCopper)
	local payee = Od.ns.Util.Tail and first.to
	local payeeClient = payee == Tail(Ga.guid) and Ga or payee == Tail(Br.guid) and Br or Ed
	Settled(function(Bn, client)
		local owes = Bn.Debts(Tail(Od.guid))
		for _, debt in ipairs(owes) do
			if debt.claim.key == first.claim.key and debt.to == first.to then return Bn.DebtStatus(debt) == "paid" end
		end
		return client ~= nil and false
	end)
	local received = payeeClient.ns.Mailbox.OnInbox({ { sender = "Odo Farrow", subject = mailSubject, money = mailCopper } })
	local again = payeeClient.ns.Mailbox.OnInbox({ { sender = "Odo Farrow", subject = mailSubject, money = mailCopper } })
	check("the mail sent is written as paid, and the gold that comes in as received, once", paidDebt ~= nil and received == 1 and again == 0
		and Od.ns.Mailbox.OnSent(mailName, "No tag", mailCopper) == nil)

	-- The Tests panel's demo and test payment: invented, nothing written or sent.
	local odHead = Od.db().authors[Od.guid].head
	local sentAtDemo = #Mock.network.sent
	local function OdoSent()
		local n = 0
		for index = sentAtDemo + 1, #Mock.network.sent do
			if Mock.network.sent[index].from == "Odo Farrow" then n = n + 1 end
		end
		return n
	end
	local demo = Od.ns.Bounty.Demo(true)
	local demoOpen = Od.ns.Bounty.List("open")
	local demoAlone
	for _, b in ipairs(Od.ns.Bounty.List("all")) do
		if b.claims[1] and b.claims[1].level == "alone" then demoAlone = b.claims[1] end
	end
	local shareOk = Od.ns.Bounty.Share("demo.1", 7 * GOLD)
	local decideOk = Od.ns.Bounty.Decide(demoAlone, "v")
	local demoPost = Od.ns.Bounty.Post(Target(2), 3 * GOLD, 7, "1")
	advance(5)
	-- 1.0.12: the bounty of the demo's claim alone stays open until it is
	-- validated, then fills, as in the guild.
	check("the demo shows invented bounties whose buttons work on them alone: nothing written, nothing sent", demo ~= nil
		and #demoOpen == 3 and demoOpen[1].demo and shareOk and Od.ns.Bounty.Get("demo.1").pot[Tail(Od.guid)] == 7 * GOLD
		and decideOk and demoAlone.level == "validated" and demoAlone.bounty.status == "filled" and demoPost ~= nil
		and Od.db().authors[Od.guid].head == odHead
		and OdoSent() == 0, ("%s %d %s %s %s %s %s %d %d"):format(tostring(demo ~= nil), #demoOpen, tostring(demoOpen[1] and demoOpen[1].demo),
		tostring(shareOk), tostring(decideOk), tostring(demoAlone and demoAlone.level), tostring(demoPost), Od.db().authors[Od.guid].head - odHead,
		OdoSent()))
	Od.ns.UI.Show()
	Od.ns.UI.SelectTab("bounties")
	local demoShown = board.tabFrames.bounties.demoMark:IsShown()
	Od.ns.UI.Hide()
	check("the tab says it is a test, and the demo ends with the board", demoShown and Od.ns.Bounty.demo == nil
		and Od.ns.Bounty.Get(gid) ~= nil)
	local testDebt = Od.ns.Mailbox.TestDebt("Garance Morvel")
	local firstToPay = Od.ns.Mailbox.ToPay()[1]
	local _, testName, testSubject = Od.ns.Mailbox.Prepare(firstToPay)
	local testPaid = Od.ns.Mailbox.OnSent(testName, testSubject, 100)
	check("the test payment fills the real mail for one silver and notes the send as a test, nothing written",
		testDebt ~= nil and firstToPay == testDebt and testName == "Garance Morvel" and testPaid == testDebt and testDebt.paid == 100
		and Od.db().authors[Od.guid].head == odHead and Od.ns.Mailbox.ToPay()[1] ~= testDebt)

	-- A bounty's last seen (1.0.9): a death to its target from before the
	-- bounty, a death to its pet, the player's own sight of it; a /reload
	-- keeps it. (Late in the section: its waits would close the bounties
	-- the tests above use, a day lasting a minute here.)
	do
	Mock.AddPlayer(Guid(121), { name = "Vorkan Ashmaw", class = "HUNTER", race = "Orc", faction = "Horde", guild = "Blood Pact" })
	local vorkan = { tail = Tail(Guid(121)), name = "Vorkan Ashmaw", class = "HUNTER", race = "Orc", level = 60 }
	local metAt = Mock.Server()
	Ta.ns.Records.AppendOwn({ type = "D", t = metAt, bucket = "w", ktail = vorkan.tail, kname = vorkan.name, kclass = "HUNTER",
		krace = "Orc", kkind = "p", mapID = 1426, x = 0.3, y = 0.4, lifeHK = Ta.state.lifetime, alive = 300 })
	advance(5)
	local vkid = Od.ns.Bounty.Post(vorkan, 2 * GOLD, 7, "1")
	Settled(function(Bn) return Bn.ForTarget(vorkan.tail) ~= nil end)
	local fromDeath = Od.ns.BountyWatch.LastSignal(vorkan.tail) or {}
	Od.ns.UI.Show()
	Od.ns.UI.SelectTab("bounties")
	local bountiesTab = board.tabFrames.bounties
	bountiesTab.views.buttons[3]:GetScript("OnClick")(bountiesTab.views.buttons[3])
	local seenRow
	for _, row in ipairs(bountiesTab.list.data or {}) do
		if row.id == vkid then seenRow = row end
	end
	Od.ns.UI.Hide()
	check("a death to a target from before its bounty is its last seen: when, where, whose", vkid ~= nil and fromDeath.how == "killedUs"
		and fromDeath.t == metAt and fromDeath.mapID == 1426 and fromDeath.byName == "Tamsin Hollow" and seenRow ~= nil
		and seenRow.seenText:find("il y a", 1, true) ~= nil,
		("%s %s %s %s %s"):format(tostring(fromDeath.how), tostring(fromDeath.t and fromDeath.t - metAt), tostring(fromDeath.mapID),
		tostring(fromDeath.byName), tostring(seenRow and seenRow.seenText)))
	local petAt = Mock.Server()
	Ga.ns.Records.AppendOwn({ type = "D", t = petAt, bucket = "w", kname = "Crocs", kkind = "e", otail = vorkan.tail, oname = vorkan.name,
		oclass = "HUNTER", orace = "Orc", mapID = 1427, x = 0.5, y = 0.5, lifeHK = Ga.state.lifetime, alive = 300 })
	local petHeard = Mock.advanceUntil(function()
		local word = Od.ns.BountyWatch.LastSignal(vorkan.tail)
		return word ~= nil and word.t == petAt
	end, 30)
	local byPet = Od.ns.BountyWatch.LastSignal(vorkan.tail) or {}
	local petMet = Od.ns.Stats.LastMet(vorkan.tail) or {}
	check("a death to its pet too, the journals' last meeting with it", petHeard and byPet.how == "killedUs" and byPet.mapID == 1427
		and byPet.byName == "Garance Morvel" and petMet.t == petAt and petMet.otail == vorkan.tail,
		("%s %s %s %s"):format(tostring(byPet.how), tostring(byPet.mapID), tostring(byPet.byName), tostring(petMet.t and petMet.t - petAt)))
	Ta.ns.Prefs.Set("bountyNear", true)
	Ta.state.mapID, Ta.state.x, Ta.state.y = 1425, 0.2, 0.3
	Ta.state.nameplates = { nameplate1 = Guid(121) }
	Ta.fire("NAME_PLATE_UNIT_ADDED", "nameplate1")
	local sawAt = Mock.Server()
	local own = Ta.ns.BountyWatch.LastSignal(vorkan.tail) or {}
	Ta.state.nameplates = {}
	advance(40)
	local away = Ta.ns.BountyWatch.Presence(Ta.ns.Bounty.ForTarget(vorkan.tail))
	Ta.logout()
	Ta.login()
	Ta.ns.Bounty.DAY = 60
	advance(2)
	local kept = Ta.ns.BountyWatch.LastSignal(vorkan.tail) or {}
	check("the player's own sight is its last seen, in the player's zone after its plate went, and a /reload keeps it",
		own.how == "seen" and own.by == Tail(Ta.guid) and own.t == sawAt and own.mapID == 1425 and away == "zone" and kept.how == "seen"
		and kept.t == sawAt and kept.mapID == 1425 and Ta.db().bounties.seen[vorkan.tail] ~= nil,
		("%s %s %s %s %s %s"):format(tostring(own.how), tostring(own.mapID), tostring(away), tostring(kept.how),
		tostring(kept.t and kept.t - sawAt), tostring(kept.mapID)))
	end

	-- A member who logs in later gets every line by the journals' pages.
	local Pe = NewClient({ name = "Pell Harrow", guid = Guid(407), class = "DRUID", guild = guild, lifetime = 10, rank = 3 })
	roster = Mock.GuildRoster()
	roster[#roster + 1] = { guid = Pe.guid, rank = 3 }
	Mock.SetGuildRoster(roster)
	-- The game tells every member's client of a new member with a roster update.
	for _, client in ipairs(everyone) do client.ns.Identity.UpdateRoster(true) end
	Pe.login()
	Pe.ns.Bounty.DAY = 60
	heard[Pe] = {}
	for _, name in ipairs({ "BountyPosted", "BountyKill", "BountyTargetDown" }) do
		Pe.ns.Hook(name, function(...) table.insert(heard[Pe], { name = name, args = { ... } }) end)
	end
	local caughtUp = Mock.advanceUntil(function()
		local b = Pe.ns.Bounty.Get(gid)
		local z = Pe.ns.Bounty.Get(zid)
		local debt = Debt(Pe, Od, Br)
		return b and b.status == "filled" and debt and Pe.ns.Bounty.DebtStatus(debt) == "paid" and z and z.claims[1]
			and z.claims[1].level == "validated"
	end, 900)
	local pg, pz = Pe.ns.Bounty.Get(gid), Pe.ns.Bounty.Get(zid)
	check("a member who logs in later works out the same bounties, claims and debts from the journals", caughtUp,
		("%s %s %s %s"):format(tostring(pg and pg.status), tostring(Debt(Pe, Od, Br) and Pe.ns.Bounty.DebtStatus(Debt(Pe, Od, Br))),
			tostring(pz and pz.claims[1] and pz.claims[1].level), tostring(#Pe.ns.Bounty.List("all"))))
	check("old news is not told to a member who logs in for the first time", Count(Pe, "BountyKill") == 0 and #heard[Pe] == 0)

	local errors = 0
	for _, client in ipairs({ Od, Br, Ga, Rh, Ta, Ed, Pe }) do
		errors = errors + #client.db().errors
		local okSave = pcall(Serialize, client.db())
		if not okSave then errors = errors + 1 end
	end
	check("the bounties' guild saved cleanly, with no error", errors == 0)
	for _, client in ipairs({ Od, Br, Ga, Rh, Ta, Ed, Pe }) do client.logout() end
end
Bounties()
end

--------------------------------------------------------------------------------
section("Bounties: one player's characters, and a bounty's life")
--------------------------------------------------------------------------------

-- 1.0.11: the characters of one player are one player for the bounties, a
-- reroll of the same account as a second account of the same BattleTag:
-- the poster's own kill, who is asked, who decides, what backs a kill, who
-- owes whom, and who changes a price. Then a share given after the
-- poster's kill, a kill after the bounty closed, a price put again, and
-- what the watch hears while the bounties wait at login. In a guild of its
-- own: a poster with a reroll and a second account, a member with a second
-- account, a member, a herald with a second account.
do
local function BountyPlayers()
	local guild = "Ash Wardens"
	local tagP, tagK, tagH = "Pallas#4411", "Kerrin#4414", "Hester#4417"
	local Pa = NewClient({ name = "Pallas Merrow", guid = Guid(411), class = "PRIEST", guild = guild, lifetime = 10, rank = 3, battleTag = tagP })
	local Pa2 = NewClient({ name = "Perrin Merrow", guid = Guid(412), class = "MAGE", guild = guild, lifetime = 10, rank = 3, battleTag = tagP })
	local Pb = NewClient({ name = "Petra Vane", guid = Guid(413), class = "ROGUE", guild = guild, lifetime = 10, rank = 3, battleTag = tagP })
	local Ke = NewClient({ name = "Kerrin Dale", guid = Guid(414), class = "WARRIOR", guild = guild, lifetime = 10, rank = 3, battleTag = tagK })
	local Kb = NewClient({ name = "Kellan Dale", guid = Guid(415), class = "HUNTER", guild = guild, lifetime = 10, rank = 3, battleTag = tagK })
	local Wi = NewClient({ name = "Wilma Thorne", guid = Guid(416), class = "DRUID", guild = guild, lifetime = 10, rank = 3,
		battleTag = "Wilma#4416" })
	local Hr = NewClient({ name = "Hester Crane", guid = Guid(417), class = "PALADIN", guild = guild, lifetime = 10, rank = 1, battleTag = tagH })
	local Hb = NewClient({ name = "Hollis Crane", guid = Guid(418), class = "WARLOCK", guild = guild, lifetime = 10, rank = 3, battleTag = tagH })
	-- The poster's account once more, on a character whose client gives no BattleTag: another player by its key.
	local Pa3 = NewClient({ name = "Pell Merrow", guid = Guid(419), class = "HUNTER", guild = guild, lifetime = 10, rank = 3 })
	-- Who is online: the reroll takes the poster's place while it plays.
	local everyone = { Pa, Pb, Ke, Kb, Wi, Hr, Hb }
	local roster = Mock.GuildRoster()
	for _, entry in ipairs({ { Pa, 3 }, { Pa2, 3 }, { Pa3, 3 }, { Pb, 3 }, { Ke, 3 }, { Kb, 3 }, { Wi, 3 }, { Hr, 1 }, { Hb, 3 } }) do
		roster[#roster + 1] = { guid = entry[1].guid, rank = entry[2] }
	end
	Mock.SetGuildRoster(roster)
	local asks = {}
	local function Listen(client)
		asks[client] = asks[client] or 0
		client.ns.Hook("ClaimToValidate", function() asks[client] = asks[client] + 1 end)
	end
	for _, client in ipairs(everyone) do
		client.login()
		Listen(client)
	end
	advance(120)
	local Tail = Pa.ns.Util.Tail
	local GOLD = 10000
	local function Target(number, name, class, race)
		Mock.AddPlayer(Guid(number), { name = name, class = class, race = race, faction = "Horde" })
		return { tail = Tail(Guid(number)), name = name, class = class, race = race, level = 60 }
	end
	local function Kill(client, target, how)
		client.state.lifetime = client.state.lifetime + 1
		client.ns.Records.AppendOwn({ type = "K", t = Mock.Server(), bucket = "w", how = how or "kb", vtail = target.tail,
			vname = target.name, vclass = target.class, vrace = target.race, vlevel = 60, mapID = 1424, x = 0.45, y = 0.62,
			guild = guild, lifeHK = client.state.lifetime })
	end
	local function AllSee(fn)
		for _, client in ipairs(everyone) do
			if not fn(client.ns.Bounty, client) then return false end
		end
		return true
	end
	local function Settled(fn, limit) return (Mock.advanceUntil(function() return AllSee(fn) end, limit or 120)) end
	local function Open(tail) return function(Bn) return Bn.ForTarget(tail) ~= nil end end
	local function Givers(id, n) return function(Bn) local b = Bn.Get(id) return b ~= nil and select(2, Bn.Pot(b)) == n end end
	local function LevelIs(id, level) return function(Bn) local b = Bn.Get(id) return b ~= nil and b.claims[1] ~= nil and b.claims[1].level == level end end
	local function Untouched(id) return function(Bn) local b = Bn.Get(id) return b ~= nil and b.status == "open" and #b.claims == 0 end end
	local function Debt(client, from, to, claim)
		for _, debt in ipairs((client.ns.Bounty.Debts(Tail(from.guid)))) do
			if debt.to == Tail(to.guid) and (not claim or debt.claim.key == claim.key) then return debt end
		end
		return nil
	end
	local function Asked()
		local copy = {}
		for client, n in pairs(asks) do copy[client] = n end
		return copy
	end
	local function Since(tally, client) return (asks[client] or 0) - (tally[client] or 0) end
	-- A client asks a moment after it sees a claim alone, not with it: the
	-- asks expected are waited for, then a few seconds more, so that one
	-- that should not come has the time to.
	local function AskedOnly(tally, expected)
		local came = Mock.advanceUntil(function()
			for client, n in pairs(expected) do
				if Since(tally, client) < n then return false end
			end
			return true
		end, 60)
		advance(5)
		return came
	end
	local function RawDecision(client, id, claim, decision)
		client.ns.Records.AppendOwn({ type = "V", t = Mock.Server(), id = id, ctail = claim.ctail, cseq = claim.cseq, v = decision,
			lifeHK = client.state.lifetime })
	end
	local function Head(client) return (client.db().authors[client.guid] or {}).head or 0 end
	-- The texts of the buttons of a bounty's Savages card, filled into a card of the test's own.
	local function CardButtons(client, id)
		local card, texts = { y = 0 }, {}
		for _, name in ipairs({ "Begin", "Section", "Portrait", "Para", "Big", "Check", "Row", "Line", "Finish" }) do card[name] = function() end end
		function card.Buttons(_, list)
			for _, button in ipairs(list) do texts[#texts + 1] = button.text end
		end
		client.ns.UI.BountyCard(card, client.ns.Bounty.Get(id))
		return "," .. table.concat(texts, ",") .. ","
	end
	local EDIT = "," .. Pa.ns.L.LOOK_EDIT_BOUNTY .. ","
	check("the characters of one BattleTag are one player for every member's client", AllSee(function(_, client)
		local authors = client.db().authors
		local function Key(c) return authors[c.guid] and authors[c.guid].profile and authors[c.guid].profile.playerKey end
		return Key(Pa) ~= nil and Key(Pa) == Key(Pb) and Key(Ke) == Key(Kb) and Key(Hr) == Key(Hb) and Key(Ke) ~= Key(Pa) and Key(Wi) ~= Key(Pa)
	end))

	-- The poster's own kill by its second account, on its player's gold
	-- alone (the second account's share is that player's gold too): nothing
	-- happens, nobody is asked.
	local tOwn = Target(421, "Grashk Vul", "SHAMAN", "Orc")
	local ownId = Pa.ns.Bounty.Post(tOwn, 5 * GOLD, 30, "1")
	Settled(Open(tOwn.tail))
	Pb.ns.Bounty.Share(ownId, 3 * GOLD)
	Settled(Givers(ownId, 2))
	local tally = Asked()
	Kill(Pb, tOwn, "kb")
	advance(10)
	check("a kill by the poster's second account, on its player's gold alone, does nothing: the bounty stays, nobody is asked",
		AllSee(Untouched(ownId)) and Since(tally, Hr) == 0 and Since(tally, Pa) == 0)

	-- With another member's gold in it: the kill alone waits for a herald,
	-- never for the poster, whose player it pays; the other giver owes the
	-- killer, the poster owes nothing.
	local tShared = Target(422, "Morza Tuskfell", "WARRIOR", "Orc")
	local sharedId = Pa.ns.Bounty.Post(tShared, 6 * GOLD, 30, "1")
	Settled(Open(tShared.tail))
	Ke.ns.Bounty.Share(sharedId, 4 * GOLD)
	Settled(Givers(sharedId, 2))
	tally = Asked()
	Kill(Pb, tShared, "kb")
	local sharedAlone = Settled(LevelIs(sharedId, "alone"))
	local sharedAsked = AskedOnly(tally, { [Hr] = 1 })
	local sharedClaim = Pa.ns.Bounty.Get(sharedId).claims[1]
	check("with another giver, that kill alone asks the herald, never the poster, who cannot decide it", sharedAlone and sharedAsked
		and Since(tally, Hr) == 1 and Since(tally, Pa) == 0 and Since(tally, Pb) == 0 and not Pa.ns.Bounty.MayDecideClaim(sharedClaim)
		and Pa.ns.Bounty.Decide(sharedClaim, "v") == nil)
	RawDecision(Pa, sharedId, sharedClaim, "v")
	advance(10)
	local stillAlone = AllSee(LevelIs(sharedId, "alone"))
	Hr.ns.Bounty.Decide(Hr.ns.Bounty.Get(sharedId).claims[1], "v")
	local sharedValid = Settled(LevelIs(sharedId, "validated"))
	local sharedNow = Pa.ns.Bounty.Get(sharedId).claims[1]
	local keOwes = Debt(Pa, Ke, Pb, sharedNow)
	check("the poster's word written by hand counts for nothing, the herald's does: the other giver owes the killer, the poster nothing",
		stillAlone and sharedValid and keOwes ~= nil and keOwes.copper == 4 * GOLD and Pa.ns.Bounty.DebtStatus(keOwes) == "owed"
		and Debt(Pa, Pa, Pb, sharedNow) == nil and #(Pa.ns.Bounty.Debts(Tail(Pa.guid))) == 0)

	-- A herald whose second account made the kill is not asked and cannot
	-- decide it, even by hand; the poster, whom it does not pay, decides.
	local tHerald = Target(423, "Vashka Emberhide", "MAGE", "Troll")
	local heraldId = Pa.ns.Bounty.Post(tHerald, 3 * GOLD, 30, "1")
	Settled(Open(tHerald.tail))
	tally = Asked()
	Kill(Hb, tHerald, "kb")
	Settled(LevelIs(heraldId, "alone"))
	local heraldClaim = Hr.ns.Bounty.Get(heraldId).claims[1]
	local heraldSelf = Hr.ns.Bounty.Decide(heraldClaim, "v")
	RawDecision(Hr, heraldId, heraldClaim, "v")
	advance(10)
	check("a herald whose second account holds the kill is not asked and cannot validate it, even by hand; the poster is asked",
		heraldSelf == nil and Since(tally, Hr) == 0 and Since(tally, Pa) == 1 and not Hr.ns.Bounty.MayDecideClaim(heraldClaim)
		and AllSee(LevelIs(heraldId, "alone")))
	Pa.ns.Bounty.Decide(Pa.ns.Bounty.Get(heraldId).claims[1], "v")
	check("the poster's word on it counts", Settled(LevelIs(heraldId, "validated")))

	-- Two journals of one player are one word: a kill and an assist by the
	-- two accounts of one player make a claim alone, asked about.
	local tTwo = Target(424, "Durok Ashgrin", "ROGUE", "Orc")
	local twoId = Pa.ns.Bounty.Post(tTwo, 4 * GOLD, 30, "1")
	Settled(Open(tTwo.tail))
	tally = Asked()
	Kill(Ke, tTwo, "kb")
	Kill(Kb, tTwo, "ast")
	local twoAlone = Settled(function(Bn)
		local b = Bn.Get(twoId)
		return b ~= nil and b.claims[1] ~= nil and #b.claims[1].beneficiaries == 2 and b.claims[1].level == "alone"
	end)
	local twoAsked = AskedOnly(tally, { [Hr] = 1, [Pa] = 1 })
	check("a kill and an assist by two accounts of one player: one word, a claim alone, the herald and the poster asked", twoAlone
		and twoAsked and Since(tally, Hr) == 1 and Since(tally, Pa) == 1)

	-- A witness of the killer's own player backs nothing; another player's does.
	local tSeen = Target(425, "Zulgra Hexmaw", "PRIEST", "Troll")
	local seenId = Pa.ns.Bounty.Post(tSeen, 4 * GOLD, 30, "1")
	Settled(Open(tSeen.tail))
	Kill(Ke, tSeen, "kb")
	Settled(LevelIs(seenId, "alone"))
	advance(1)
	Kb.ns.Bounty.Witness(tSeen.tail, 1424, 0.45, 0.62)
	advance(5)
	local ownWitness = AllSee(LevelIs(seenId, "alone"))
	Wi.ns.Bounty.Witness(tSeen.tail, 1424, 0.45, 0.62)
	local otherWitness = Settled(LevelIs(seenId, "witnessed"))
	check("a witness written by the killer's second account backs nothing; another player's makes it witnessed", ownWitness and otherWitness
		and Pa.ns.Bounty.Get(seenId).claims[1].witness == Tail(Wi.guid))
	-- That witness's profile then says the killer's player: the claim is alone
	-- again, and asks again; its own profile again, and it is witnessed.
	tally = Asked()
	Wi.ns.Identity.me.playerKey = Ke.ns.Identity.me.playerKey
	Wi.ns.Fire("AliasChanged")
	local aloneAgain = Settled(LevelIs(seenId, "alone"))
	advance(5)
	local askedAgain = Since(tally, Hr) == 1 and Since(tally, Pa) == 1
	Wi.ns.Identity.Refresh()
	Wi.ns.Fire("AliasChanged")
	check("a witness whose profile turns out to say the killer's player: the claim alone again, asked again; its own profile, witnessed",
		aloneAgain and askedAgain and Settled(LevelIs(seenId, "witnessed")), ("%s %d %d"):format(tostring(aloneAgain), Since(tally, Hr),
		Since(tally, Pa)))

	-- A price is changed from the character that put it only: from another
	-- character of its player it would be a share of the whole price. From
	-- a second account, from a reroll of the same account, by the form too,
	-- whose error names the character to use; the card offers "Modifier" to
	-- the poster's character alone.
	local tEdit = Target(426, "Rakka Bloodmane", "HUNTER", "Tauren")
	local editId = Pa.ns.Bounty.Post(tEdit, 5 * GOLD, 7, "1", nil, "First")
	Settled(Open(tEdit.tail))
	local function AsPut(Bn)
		local b = Bn.Get(editId)
		return b ~= nil and b.copper == 5 * GOLD and b.note == "First" and b.days == 7 and b.mode == "1" and Bn.Pot(b) == 5 * GOLD
			and select(2, Bn.Pot(b)) == 1
	end
	local pbHead = Head(Pb)
	local fromSecond, whySecond = Pb.ns.Bounty.Post(tEdit, 20 * GOLD, 30, "k", 3, "Second")
	advance(10)
	check("a price changed from a second account of the poster's player is refused: nothing written, the bounty as it was",
		fromSecond == nil and whySecond == "poster" and Head(Pb) == pbHead and AllSee(AsPut))
	local pbCard = CardButtons(Pb, editId)
	Pa.logout()
	Pa2.saved = Pa.saved
	Pa2.login()
	Listen(Pa2)
	everyone[1] = Pa2
	advance(30)
	local pa2Head = Head(Pa2)
	local fromReroll, whyReroll = Pa2.ns.Bounty.Post(tEdit, 20 * GOLD, 30, "k", 3, "Second")
	Pa2.ns.UI.OpenBountyForm(tEdit, { copper = 20 * GOLD, days = 30, mode = "k", max = 3, note = "Second" })
	local formId = Pa2.ns.UI.SubmitBountyForm()
	local formError = Pa2.env.KilledBySavagesBountyDialog.error:GetText() or ""
	local pa2Card = CardButtons(Pa2, editId)
	advance(10)
	check("from a reroll of the same account too, and by the form, whose error names the character that put it", fromReroll == nil
		and whyReroll == "poster" and formId == nil and formError:find("Pallas Merrow", 1, true) ~= nil and Head(Pa2) == pa2Head
		and AllSee(AsPut), formError)
	-- The reroll's own kill on the poster's gold alone: nothing either.
	tally = Asked()
	Kill(Pa2, tOwn, "kb")
	advance(10)
	check("a reroll of the poster's account kills its target: nothing either", AllSee(Untouched(ownId)) and Since(tally, Hr) == 0)
	Pa2.logout()
	-- Its key says another player; the account says the poster's.
	Pa3.saved = Pa2.saved
	Pa3.login()
	everyone[1] = Pa3
	advance(30)
	local pa3Head = Head(Pa3)
	local bareKey = tostring(Pa3.ns.Identity.me.playerKey)
	local fromBare, whyBare = Pa3.ns.Bounty.Post(tEdit, 20 * GOLD, 30, "k", 3, "Second")
	advance(10)
	check("from a reroll of the same account whose client gives no BattleTag: refused all the same", bareKey:sub(1, 4) == "acc:"
		and fromBare == nil and whyBare == "poster" and Head(Pa3) == pa3Head and AllSee(AsPut), ("%s %s"):format(bareKey:sub(1, 4),
		tostring(whyBare)))
	Pa3.logout()
	Pa.saved = Pa3.saved
	Pa.login()
	Listen(Pa)
	everyone[1] = Pa
	advance(30)
	check("the card offers Modifier to the poster's character alone", CardButtons(Pa, editId):find(EDIT, 1, true) ~= nil
		and pa2Card:find(EDIT, 1, true) == nil and pbCard:find(EDIT, 1, true) == nil, pa2Card)

	-- A share given after the poster's own kill: that kill stays nothing,
	-- the share counts for the kills after it.
	local tLate = Target(427, "Thokk Grimjaw", "WARRIOR", "Orc")
	local lateId = Pa.ns.Bounty.Post(tLate, 5 * GOLD, 30, "1")
	Settled(Open(tLate.tail))
	Kill(Pa, tLate, "kb")
	advance(10)
	Wi.ns.Bounty.Share(lateId, 2 * GOLD)
	local lateShared = Settled(function(Bn) return Untouched(lateId)(Bn) and Givers(lateId, 2)(Bn) end)
	check("a share given after the poster's own kill leaves that kill as nothing: the bounty open, no claim", lateShared)
	advance(60)
	tally = Asked()
	local secondAt = Mock.Server()
	Kill(Pa, tLate, "kb")
	local lateAlone = Settled(LevelIs(lateId, "alone"))
	local lateAsked = AskedOnly(tally, { [Hr] = 1 })
	local lateClaim = Pa.ns.Bounty.Get(lateId).claims[1]
	local wiOwes = Debt(Pa, Wi, Pa, lateClaim)
	check("the poster's next kill, with that share in the pot, is a claim alone: the herald asked, never the poster; the share waits",
		lateAlone and lateAsked and lateClaim.t >= secondAt and Since(tally, Hr) == 1 and Since(tally, Pa) == 0 and wiOwes ~= nil
		and wiOwes.copper == 2 * GOLD and Pa.ns.Bounty.DebtStatus(wiOwes) == "pending")

	-- A kill after the bounty was withdrawn fills nothing.
	local tGone = Target(428, "Mokra Sunspear", "DRUID", "Tauren")
	local goneId = Pa.ns.Bounty.Post(tGone, 3 * GOLD, 30, "1")
	Settled(Open(tGone.tail))
	Pa.ns.Bounty.Withdraw(goneId)
	Settled(function(Bn) local b = Bn.Get(goneId) return b ~= nil and b.status == "withdrawn" end)
	advance(5)
	tally = Asked()
	Kill(Ke, tGone, "kb")
	advance(10)
	check("a kill after its withdrawal fills nothing: still withdrawn, no claim, nobody asked", AllSee(function(Bn)
		local b = Bn.Get(goneId)
		return b ~= nil and b.status == "withdrawn" and #b.claims == 0 and Bn.ForTarget(tGone.tail) == nil
	end) and Since(tally, Hr) == 0 and Since(tally, Pa) == 0)

	-- The poster puts its price again: the same bounty, changed, its time
	-- from then on, its pot with the new price alone; with a kill paid
	-- already, how it pays stays and the kill keeps its pot.
	local tAgain = Target(429, "Brakka Stonehoof", "PALADIN", "Tauren")
	local againId = Pa.ns.Bounty.Post(tAgain, 5 * GOLD, 7, "1", nil, "First")
	Settled(Open(tAgain.tail))
	advance(30)
	local againAt = Mock.Server()
	local sameId = Pa.ns.Bounty.Post(tAgain, 8 * GOLD, 30, "k", 3, "Second")
	local changed = Settled(function(Bn) local b = Bn.Get(againId) return b ~= nil and b.copper == 8 * GOLD and b.note == "Second" end)
	local again = Pa.ns.Bounty.Get(againId)
	check("its poster puts the price again: the same bounty, the new price, note, time from then and how it pays; the pot holds the new price",
		changed and sameId == againId and again.days == 30 and again.changed >= againAt and again.ends == again.changed + 30 * 86400
		and again.mode == "k" and again.max == 3 and Pa.ns.Bounty.Pot(again) == 8 * GOLD and select(2, Pa.ns.Bounty.Pot(again)) == 1
		and AllSee(function(Bn) local b = Bn.ForTarget(tAgain.tail) return b ~= nil and b.id == againId end))
	Kill(Ke, tAgain, "kb")
	Kill(Wi, tAgain, "ast")
	Settled(function(Bn) local b = Bn.Get(againId) return b ~= nil and #b.claims == 1 and b.claims[1].level == "witnessed" end)
	Pa.ns.Bounty.Post(tAgain, 3 * GOLD, 30, "1", nil, "Third")
	local kept = Settled(function(Bn) local b = Bn.Get(againId) return b ~= nil and b.copper == 3 * GOLD and b.note == "Third" end)
	again = Pa.ns.Bounty.Get(againId)
	check("put again after a kill was paid: how it pays stays, and the kill paid keeps its pot", kept and again.mode == "k" and again.max == 3
		and again.status == "open" and again.claims[1].pot[Tail(Pa.guid)] == 8 * GOLD and again.pot[Tail(Pa.guid)] == 3 * GOLD)

	-- A death between a bounty's end and its poster's next price on the
	-- head fills nothing: neither the closed bounty nor the new one.
	local tNext = Target(430, "Garrok Ironhide", "WARRIOR", "Orc")
	local firstId = Pa.ns.Bounty.Post(tNext, 2 * GOLD, 30, "1")
	Settled(Open(tNext.tail))
	Kill(Ke, tNext, "kb")
	Kill(Wi, tNext, "ast")
	Settled(function(Bn) local b = Bn.Get(firstId) return b ~= nil and b.status == "filled" end)
	advance(30)
	Kill(Ke, tNext, "kb")
	Kill(Wi, tNext, "ast")
	advance(30)
	local nextId = Pa.ns.Bounty.Post(tNext, 4 * GOLD, 30, "1")
	local fresh = Settled(function(Bn) local b = Bn.ForTarget(tNext.tail) return b ~= nil and b.id == nextId and #b.claims == 0 end)
	check("a death between a filled bounty and its poster's next price fills neither: one claim on the first, the new one untouched",
		nextId ~= nil and nextId ~= firstId and fresh and AllSee(function(Bn) local b = Bn.Get(firstId) return b.status == "filled" and #b.claims == 1 end))
	advance(30)
	Kill(Ke, tNext, "kb")
	Kill(Wi, tNext, "ast")
	check("the next death fills the new one", Settled(function(Bn) local b = Bn.Get(nextId) return b ~= nil and b.status == "filled" and #b.claims == 1 end))

	-- A kill after the bounty ran out of time fills nothing. (A day lasts a
	-- minute for a moment, on every client.)
	for _, client in ipairs(everyone) do client.ns.Bounty.DAY = 60 end
	local tOld = Target(431, "Ulgra Deadeye", "HUNTER", "Orc")
	local oldId = Pa.ns.Bounty.Post(tOld, 2 * GOLD, 1, "1")
	Settled(Open(tOld.tail))
	advance(70)
	local expired = Settled(function(Bn) local b = Bn.Get(oldId) return b ~= nil and b.status == "expired" end)
	tally = Asked()
	Kill(Ke, tOld, "kb")
	Kill(Wi, tOld, "ast")
	advance(10)
	local stillExpired = AllSee(function(Bn)
		local b = Bn.Get(oldId)
		return b.status == "expired" and #b.claims == 0 and Bn.ForTarget(tOld.tail) == nil
	end)
	for _, client in ipairs(everyone) do client.ns.Bounty.DAY = 86400 end
	check("a kill after its time ran out fills nothing: still expired, no claim, nobody asked", expired and stillExpired
		and Since(tally, Hr) == 0 and Since(tally, Pa) == 0)

	-- What the guild says while the bounties wait after login keeps the time
	-- it came; once they are ready, the target and the mouseover are looked
	-- at again, not only the plates. (The journals' aggregates start late
	-- here: the bounties wait about ten seconds.)
	local tWatch = Target(432, "Krosh Bloodfang", "ROGUE", "Orc")
	local tHover = Target(433, "Nazra Venomtongue", "WARLOCK", "Scourge")
	local watchId = Pa.ns.Bounty.Post(tWatch, 2 * GOLD, 30, "1")
	local hoverId = Pa.ns.Bounty.Post(tHover, 2 * GOLD, 30, "1")
	Settled(function(Bn) return Bn.ForTarget(tWatch.tail) ~= nil and Bn.ForTarget(tHover.tail) ~= nil end)
	Wi.logout()
	Wi.onBoot = function(wns)
		local after = wns.Util.After
		wns.Util.After = function(delay, where, ...)
			if where == "stats-warm-start" then delay = 10 end
			return after(delay, where, ...)
		end
	end
	Wi.login()
	Wi.ns.Prefs.Set("bountyNear", true)
	local near = {}
	Wi.ns.Hook("BountyNear", function(payload) near[#near + 1] = payload end)
	advance(2)
	local waitedFirst = Wi.ns.Bounty.Waiting()
	local saidAt = Mock.Server()
	Wi.fire("CHAT_MSG_ADDON", "KBS", ("S^%s^1424^450^620"):format(tWatch.tail), "GUILD", Ke.name)
	advance(3)
	Wi.state.target = Guid(432)
	Wi.fire("PLAYER_TARGET_CHANGED")
	Wi.state.mouseover = Guid(433)
	Wi.fire("UPDATE_MOUSEOVER_UNIT")
	local quiet = #near == 0 and Wi.ns.BountyWatch.Heard(tWatch.tail) == nil
	local ready, waited = Mock.advanceUntil(function() return not Wi.ns.Bounty.Waiting() end, 30)
	advance(1)
	local heard = Wi.ns.BountyWatch.Heard(tWatch.tail) or {}
	local looked = {}
	for _, payload in ipairs(near) do looked[payload.how] = payload.bounty.id end
	check("a target the guild saw while the bounties wait at login keeps the time it was said, not the time it is done", waitedFirst
		and quiet and ready and heard.t == saidAt and heard.byName == "Kerrin Dale",
		("%s %s %s %s %s"):format(tostring(waitedFirst), tostring(quiet), tostring(waited), tostring(heard.t and heard.t - saidAt),
		tostring(heard.byName)))
	check("once they are ready, the target and the mouseover are looked at again", looked.target == watchId and looked.mouseover == hoverId,
		("%s %s"):format(tostring(looked.target), tostring(looked.mouseover)))
	Wi.onBoot = nil
	Wi.state.target, Wi.state.mouseover = nil, nil

	local errors = 0
	for _, client in ipairs(everyone) do
		errors = errors + #client.db().errors
		if not pcall(Serialize, client.db()) then errors = errors + 1 end
	end
	check("this guild saved cleanly, with no error", errors == 0)
	for _, client in ipairs(everyone) do client.logout() end
end
BountyPlayers()
end

--------------------------------------------------------------------------------
section("Bounties: the rules of 1.0.12 (the first proven kill, one share, the witness, a relayer's word)")
--------------------------------------------------------------------------------

-- The fixes chosen on 06/12/2026: a bounty fills at its first proven kill
-- (A1); the poster or a herald contests one share, the others keep theirs
-- (B1); the witness by name (C2); what a holder relays counts for the
-- bounties once its author, or a holder of another player, says it again
-- (D1). And a profile a holder relays still links one player's characters
-- (D2, weighed and left out). In a guild of its own: a poster, a hunter,
-- two members, a herald, a relayer with a second account, another relayer,
-- a player with two characters, a member on the old rules, a newcomer.
do
local function Rules()
	local guild = "Thorn Vigil"
	local function Member(number, name, class, rank, tag)
		return NewClient({ name = name, guid = Guid(number), class = class, guild = guild, lifetime = 10, rank = rank, battleTag = tag })
	end
	local Po = Member(501, "Oswin Pike", "PRIEST", 3, "Oswin#5101")
	local Hu = Member(502, "Hilda Brask", "HUNTER", 3, "Hilda#5102")
	local Wt = Member(503, "Wynn Corbel", "MAGE", 3, "Wynn#5103")
	local Th = Member(504, "Thane Ardley", "WARRIOR", 3, "Thane#5104")
	local He = Member(505, "Hesper Vail", "PALADIN", 1, "Hesper#5105")
	local R1 = Member(506, "Rook Tamber", "ROGUE", 3, "Rook#5106")
	local R1b = Member(507, "Rowan Tamber", "DRUID", 3, "Rook#5106")
	local R2 = Member(508, "Ilse Marrow", "WARLOCK", 3, "Ilse#5107")
	local Kf = Member(509, "Kade Fenn", "SHAMAN", 3, "Kade#5108")
	local Kg = Member(510, "Kora Fenn", "HUNTER", 3, "Kade#5108")
	local Ol = Member(511, "Orla Mott", "PRIEST", 3, "Orla#5110")
	local Nw = Member(512, "Nell Quarry", "MAGE", 3, "Nell#5109")
	local cast = { Po, Hu, Wt, Th, He, R1, R1b, R2, Kf, Kg, Ol, Nw }
	local roster = Mock.GuildRoster()
	for _, client in ipairs(cast) do roster[#roster + 1] = { guid = client.guid, rank = client == He and 1 or 3 } end
	Mock.SetGuildRoster(roster)
	local told = {}
	local function Listen(client)
		told[client] = {}
		client.ns.Hook("BountyFeed", function(kind, item)
			if kind ~= "posted" then table.insert(told[client], { kind = kind, key = item.key }) end
		end)
	end
	-- Everyone but the member on the old rules and the newcomer, who come later.
	for _, client in ipairs({ Po, Hu, Wt, Th, He, R1, R1b, R2, Kf, Kg }) do
		client.login()
		Listen(client)
	end
	advance(120)
	local Tail = Po.ns.Util.Tail
	local GOLD = 10000
	local function Target(number, name, class, race)
		Mock.AddPlayer(Guid(number), { name = name, class = class, race = race, faction = "Horde" })
		return { tail = Tail(Guid(number)), name = name, class = class, race = race, level = 60 }
	end
	local function Kill(client, target, how)
		client.state.lifetime = client.state.lifetime + 1
		client.ns.Records.AppendOwn({ type = "K", t = Mock.Server(), bucket = "w", how = how or "kb", vtail = target.tail,
			vname = target.name, vclass = target.class, vrace = target.race, vlevel = 60, mapID = 1424, x = 0.45, y = 0.62,
			guild = guild, lifeHK = client.state.lifetime })
	end
	local function Online()
		local list = {}
		for _, client in ipairs(cast) do
			if client.online then list[#list + 1] = client end
		end
		return list
	end
	local function AllSee(fn, clients)
		for _, client in ipairs(clients or Online()) do
			if not fn(client.ns.Bounty, client) then return false end
		end
		return true
	end
	local function Settled(fn, limit, clients) return (Mock.advanceUntil(function() return AllSee(fn, clients) end, limit or 120)) end
	local function Open(tail) return function(Bn) return Bn.ForTarget(tail) ~= nil end end
	local function Claim(id, index) return function(Bn) local b = Bn.Get(id) return b and b.claims[index or 1] end end
	local function Debt(client, from, to, claim)
		for _, debt in ipairs((client.ns.Bounty.Debts(Tail(from.guid)))) do
			if debt.to == Tail(to.guid) and (not claim or debt.claim.key == claim.key) then return debt end
		end
		return nil
	end
	-- What the feed said of a claim, in order.
	local function Fed(client, key)
		local kinds = {}
		for _, item in ipairs(told[client] or {}) do
			if item.key == key then kinds[#kinds + 1] = item.kind end
		end
		return table.concat(kinds, ",")
	end
	-- The seq of the first line of a journal a test finds.
	local function SeqOf(holder, author, test)
		local held = holder.db().authors[author.guid]
		local best
		for seq, line in pairs(held and held.log or {}) do
			local decoded = holder.ns.Records.Decode(line)
			if decoded and test(decoded) and (not best or seq < best) then best = seq end
		end
		return best
	end
	local function ShownRows(list)
		local shown = {}
		for _, row in ipairs(list and list.rows or {}) do
			if row:IsShown() then shown[#shown + 1] = row end
		end
		return shown
	end

	-- A1. A kill alone fills nothing yet: the claim waits for a word, the
	-- bounty stays open, what it would pay is pending. A member who misses
	-- its line hears it later.
	local heWaits = He.ns.Bounty.Attention().toValidate
	local tA = Target(551, "Grosh Vane", "WARRIOR", "Orc")
	local aId = Po.ns.Bounty.Post(tA, 4 * GOLD, 30, "1")
	Settled(Open(tA.tail))
	local kfEars = Kf.prefixes.KBS
	Kf.prefixes.KBS = nil
	Kill(Hu, tA, "kb")
	advance(3)
	Kf.prefixes.KBS = kfEars
	local hearing = {}
	for _, client in ipairs(Online()) do
		if client ~= Kf then hearing[#hearing + 1] = client end
	end
	local aloneWaits = Settled(function(Bn)
		local b = Bn.Get(aId)
		return b ~= nil and b.status == "open" and #b.claims == 1 and Bn.IsWaiting(b.claims[1]) and b.paidKills == 0
	end, 120, hearing)
	local aFirst = Po.ns.Bounty.Get(aId).claims[1]
	check("A1: a kill alone fills nothing yet: the bounty stays open, the claim waits for a word, what it would pay is pending", aloneWaits
		and Po.ns.Bounty.DebtStatus(Debt(Po, Po, Hu, aFirst)) == "pending" and He.ns.Bounty.Attention().toValidate == heWaits + 1
		and Po.ns.Bounty.ForTarget(tA.tail) ~= nil)
	-- Then a death two players' journals hold: proven at once, it fills the
	-- bounty, and the claim alone, beaten to it, counts for nothing.
	advance(30)
	Kill(Wt, tA, "kb")
	Kill(Th, tA, "ast")
	-- The member who missed the kill alone hears these live; then its
	-- hunter's hello shows it the line it missed: overtaken already.
	local kfFilled = Settled(function(Bn) local b = Bn.Get(aId) return b ~= nil and b.status == "filled" end, 120, { Kf })
	advance(5)
	Hu.ns.Sync.SendHello("guild")
	local beaten = Settled(function(Bn)
		local b = Bn.Get(aId)
		return b ~= nil and b.status == "filled" and #b.claims == 2 and b.claims[1].moot == true and b.claims[2].counted == true
			and b.paidKills == 1 and not Bn.IsWaiting(b.claims[1])
	end)
	-- The feed speaks half a second after a change, not when a state is read.
	advance(1)
	local aSecond = Po.ns.Bounty.Get(aId).claims[2]
	check("A1: a death two players hold fills it at once; the claim alone before it is overtaken: no debt, nobody asked any more", beaten
		and Debt(Po, Po, Hu) == nil and Debt(Po, Po, Wt, aSecond) ~= nil and He.ns.Bounty.Attention().toValidate == heWaits)
	check("A1: the feed says the claim alone waits, then that the proven kill fills the bounty, never that the claim alone did",
		Fed(Po, aFirst.key) == "alone" and Fed(Po, aSecond.key) == "filled" and Fed(He, aFirst.key) == "alone",
		Fed(Po, aFirst.key) .. " / " .. Fed(Po, aSecond.key))
	check("A1: a member who missed the kill alone hears the bounty filled, then nothing of the claim overtaken before it", kfFilled
		and Fed(Kf, aFirst.key) == "" and Fed(Kf, aSecond.key) == "filled", Fed(Kf, aFirst.key) .. " / " .. Fed(Kf, aSecond.key))

	-- The first proof wins, at the time of its validation: of two kills
	-- alone, the later one validated first fills the bounty.
	local tB = Target(552, "Murka Tal", "ROGUE", "Troll")
	local bId = Po.ns.Bounty.Post(tB, 4 * GOLD, 30, "1")
	Settled(Open(tB.tail))
	Kill(Hu, tB, "kb")
	advance(30)
	Kill(Wt, tB, "kb")
	Settled(function(Bn) local b = Bn.Get(bId) return b ~= nil and #b.claims == 2 and Bn.IsWaiting(b.claims[2]) end)
	He.ns.Bounty.Decide(He.ns.Bounty.Get(bId).claims[2], "v")
	advance(5)
	He.ns.Bounty.Decide(He.ns.Bounty.Get(bId).claims[1], "v")
	local byProof = Settled(function(Bn)
		local b = Bn.Get(bId)
		return b ~= nil and b.status == "filled" and b.claims[2] ~= nil and b.claims[2].counted == true and b.claims[1].moot == true
			and b.claims[1].level == "validated"
	end)
	-- (The later kill makes no claim if the earlier one filled the bounty first.)
	local bEarly, bLate = Po.ns.Bounty.Get(bId).claims[1], Po.ns.Bounty.Get(bId).claims[2] or { key = "" }
	check("A1: the first proof wins, at the time of its validation: the later kill validated first fills it, the earlier one validated after is overtaken",
		byProof and Debt(Po, Po, Wt, bLate) ~= nil and Debt(Po, Po, Hu, bEarly) == nil)
	check("A1: a claim heard while it waited is told filled once proven, and only that one", Fed(Po, bLate.key) == "alone,filled"
		and Fed(Po, bEarly.key) == "alone", Fed(Po, bLate.key) .. " / " .. Fed(Po, bEarly.key))

	-- A kill alone made in time, validated after the bounty ran out: filled.
	-- A day lasts a minute meanwhile.
	for _, client in ipairs(Online()) do client.ns.Bounty.DAY = 60 end
	local tC = Target(553, "Sarnok", "SHAMAN", "Orc")
	local cId = Po.ns.Bounty.Post(tC, 3 * GOLD, 1, "1")
	Settled(Open(tC.tail))
	Kill(Hu, tC, "kb")
	Settled(function(Bn) local b = Bn.Get(cId) return b ~= nil and #b.claims == 1 end)
	advance(70)
	local ranOut = AllSee(function(Bn) local b = Bn.Get(cId) return b ~= nil and b.status == "expired" end)
	He.ns.Bounty.Decide(He.ns.Bounty.Get(cId).claims[1], "v")
	local lateFill = Settled(function(Bn) local b = Bn.Get(cId) return b ~= nil and b.status == "filled" and b.claims[1].counted == true end)
	for _, client in ipairs(Online()) do client.ns.Bounty.DAY = 86400 end
	check("A1: a kill alone made in time and validated after the bounty ran out fills it: expired, then filled", ranOut and lateFill)

	-- Paid each kill: the ten minutes count from the kills paid. Two kills
	-- alone five minutes apart, both validated, pay once.
	local tD = Target(554, "Volkesh", "MAGE", "Troll")
	local dId = Po.ns.Bounty.Post(tD, 2 * GOLD, 30, "k", 3)
	Settled(Open(tD.tail))
	Kill(Hu, tD, "kb")
	advance(300)
	Kill(Hu, tD, "kb")
	Settled(function(Bn) local b = Bn.Get(dId) return b ~= nil and #b.claims == 2 end)
	He.ns.Bounty.Decide(He.ns.Bounty.Get(dId).claims[1], "v")
	advance(5)
	He.ns.Bounty.Decide(He.ns.Bounty.Get(dId).claims[2], "v")
	local gapKept = Settled(function(Bn)
		local b = Bn.Get(dId)
		return b ~= nil and b.status == "open" and b.paidKills == 1 and b.claims[1].counted == true and b.claims[2].moot == true
	end)
	Po.ns.UI.SelectBounty(dId)
	local poDetail = Po.ns.UI.Frame().tabFrames.bounties.detail
	local modeText = poDetail.mode:GetText() or ""
	local mootLine = poDetail.claims[2].line:GetText() or ""
	Po.env.GameTooltip:ClearLines()
	poDetail.claims[2].hover:GetScript("OnEnter")(poDetail.claims[2].hover)
	local mootTip = table.concat(Po.env.GameTooltip.tooltipLines or {}, "\n")
	Po.ns.UI.Hide()
	check("A1: paid each kill, the ten minutes count from the kills paid: two kills alone five minutes apart, both validated, pay once", gapKept)
	check("A1: the detail counts the kills paid, and says the claim overtaken, why in its tooltip",
		modeText == Po.ns.L.BOUNTY_DETAIL_MODE_EACH:format(1, 3) and mootLine:find(Po.ns.L.CLAIM_MOOT, 1, true) ~= nil
		and mootTip:find(Po.ns.L.CLAIM_MOOT_TIP, 1, true) ~= nil, modeText .. " / " .. mootLine)

	-- B1. The share line round trips; what no honest client writes is refused.
	local R = Po.ns.Records
	local sample = { type = "S", seq = 12, t = 1794009160, lifeHK = 12, id = aId, ctail = Tail(Hu.guid), cseq = 9, ptail = Tail(Wt.guid), v = "x" }
	local function ShareLine(changes)
		local forged = {}
		for key, value in pairs(sample) do forged[key] = value end
		for key, value in pairs(changes or {}) do forged[key] = value end
		local line = R.Encode(forged)
		local decoded = line and R.Decode(line)
		return line, decoded, (decoded and R.Validate(decoded, 1794009200)) and true or false
	end
	local sLine, sBack, sValid = ShareLine()
	local same = sValid
	for key, value in pairs(sample) do
		if not sBack or sBack[key] ~= value then same = false end
	end
	check("B1: the share line round trips and validates; a value but v or x, a tail or a claim that is none, are refused", same
		and sLine:sub(1, 3) == "S1;" and not select(3, ShareLine({ v = "y" })) and not select(3, ShareLine({ ptail = "nope" }))
		and not select(3, ShareLine({ ctail = "x" })) and not select(3, ShareLine({ id = "nope" })))

	-- One share of three, contested by the herald from the detail's list:
	-- the other two keep theirs and share the pot; given back, the three.
	local tE = Target(555, "Bruuk", "WARRIOR", "Orc")
	local eId = Po.ns.Bounty.Post(tE, 6 * GOLD, 30, "1")
	Settled(Open(tE.tail))
	Kill(Hu, tE, "kb")
	Kill(Wt, tE, "ast")
	Kill(Th, tE, "ast")
	Settled(function(Bn) local c = Claim(eId)(Bn) return c ~= nil and #c.beneficiaries == 3 and c.counted == true end)
	local thFirst = Debt(Po, Po, Th, Po.ns.Bounty.Get(eId).claims[1])
	local offered = He.ns.Bounty.MayDecideShare(He.ns.Bounty.Get(eId).claims[1], Tail(Th.guid))
		and Po.ns.Bounty.MayDecideShare(Po.ns.Bounty.Get(eId).claims[1], Tail(Th.guid))
		and not Wt.ns.Bounty.MayDecideShare(Wt.ns.Bounty.Get(eId).claims[1], Tail(Th.guid))
		and not R2.ns.Bounty.MayDecideShare(R2.ns.Bounty.Get(eId).claims[1], Tail(Th.guid))
	He.ns.UI.SelectBounty(eId)
	local heDetail = He.ns.UI.Frame().tabFrames.bounties.detail
	local sharesButton = heDetail.claims[1].shares
	local buttonShown = sharesButton:IsShown()
	sharesButton:GetScript("OnClick")(sharesButton)
	local thRow
	local listRows = ShownRows(heDetail.shareList)
	for _, row in ipairs(listRows) do
		if row.tail == Tail(Th.guid) then thRow = row end
	end
	local listOk = heDetail.shareList ~= nil and heDetail.shareList:IsShown() and #listRows == 3 and thRow ~= nil and thRow.decision == "x"
	if thRow then thRow:GetScript("OnClick")(thRow) end
	local closedAfter = not heDetail.shareList:IsShown()
	local cut = Settled(function(Bn)
		local c = Claim(eId)(Bn)
		return c ~= nil and #c.beneficiaries == 2 and c.out ~= nil and c.out[1] == Tail(Th.guid) and c.level == "witnessed" and c.counted == true
	end)
	He.ns.UI.Refresh()
	local outShown = (heDetail.claims[1].line:GetText() or ""):find(He.ns.L.CLAIM_SHARE_OUT:format("Thane Ardley"), 1, true) ~= nil
	local eNow = Po.ns.Bounty.Get(eId).claims[1]
	check("B1: the poster and the herald may contest one share, nobody else; the herald's list offers each of the three, and closes on a click",
		offered and buttonShown and listOk and closedAfter)
	check("B1: one share of three contested: the other two keep theirs and share the pot, the claim stays witnessed, the line says it",
		thFirst ~= nil and thFirst.copper == 2 * GOLD and cut and outShown and Debt(Po, Po, Th, eNow) == nil
		and (Debt(Po, Po, Hu, eNow) or {}).copper == 3 * GOLD and (Debt(Po, Po, Wt, eNow) or {}).copper == 3 * GOLD)
	sharesButton:GetScript("OnClick")(sharesButton)
	local backRow
	for _, row in ipairs(ShownRows(heDetail.shareList)) do
		if row.tail == Tail(Th.guid) then backRow = row end
	end
	local restoreOffered = backRow ~= nil and backRow.decision == "v"
	if backRow then backRow:GetScript("OnClick")(backRow) end
	local restored = Settled(function(Bn) local c = Claim(eId)(Bn) return c ~= nil and #c.beneficiaries == 3 and c.out == nil end)
	He.ns.UI.Hide()
	check("B1: given back, the share counts again: the three share the pot", restoreOffered and restored
		and (Debt(Po, Po, Th, Po.ns.Bounty.Get(eId).claims[1]) or {}).copper == 2 * GOLD)
	-- The herald's word stands over the poster's, whichever came last.
	Po.ns.Bounty.DecideShare(Po.ns.Bounty.Get(eId).claims[1], Tail(Th.guid), "x")
	advance(10)
	check("B1: the herald's word on a share stands over the poster's: the share given back still counts when the poster contests it after",
		AllSee(function(Bn) local c = Claim(eId)(Bn) return c ~= nil and #c.beneficiaries == 3 and c.out == nil end))
	-- The Savages card offers the list first, so that it opens inside it.
	local cardButtons
	do
		local card = { y = 0 }
		for _, name in ipairs({ "Begin", "Section", "Portrait", "Para", "Big", "Check", "Buttons", "Row", "Finish" }) do card[name] = function() end end
		function card.Line(_, _, buttons) if buttons and #buttons > 0 and not cardButtons then cardButtons = buttons end end
		He.ns.UI.BountyCard(card, He.ns.Bounty.Get(eId))
	end
	check("B1: on the Savages card, the shares come first among a claim's buttons", cardButtons ~= nil and cardButtons[1].text == He.ns.L.CLAIM_SHARES
		and cardButtons[2].text == He.ns.L.CLAIM_VALIDATE)

	-- Nobody else decides a share: a member, someone the death pays, a word
	-- written before the death or for another bounty count for nothing.
	local function RawShare(client, id, claim, tail, v, t)
		client.ns.Records.AppendOwn({ type = "S", t = t or Mock.Server(), id = id, ctail = claim.ctail, cseq = claim.cseq, ptail = tail, v = v,
			lifeHK = client.state.lifetime })
	end
	local eClaim = He.ns.Bounty.Get(eId).claims[1]
	RawShare(R2, eId, eClaim, Tail(Wt.guid), "x")
	RawShare(Hu, eId, eClaim, Tail(Wt.guid), "x")
	RawShare(He, eId, eClaim, Tail(Wt.guid), "x", eClaim.t - 5)
	RawShare(He, aId, eClaim, Tail(Wt.guid), "x")
	advance(10)
	check("B1: a share contested by a member, by someone the death pays, before the death or for another bounty, counts for nothing",
		AllSee(function(Bn) local c = Claim(eId)(Bn) return c ~= nil and #c.beneficiaries == 3 and c.out == nil end))
	-- Nor by a herald the death pays. The herald's kill as the game says it,
	-- its counter moving with it: it logs out and in later, and a counter
	-- moved behind its client's back reads as a crash at login.
	local tP = Target(560, "Rask Moor", "ROGUE", "Orc")
	local pId = Po.ns.Bounty.Post(tP, 2 * GOLD, 30, "1")
	Settled(Open(tP.tail))
	Kill(Hu, tP, "ast")
	He.state.target = Guid(560)
	He.fire("PARTY_KILL", He.guid, Guid(560))
	He.fire("UNIT_DIED", Guid(560))
	GainHK(He)
	advance(5)
	Settled(function(Bn) local c = Claim(pId)(Bn) return c ~= nil and #c.beneficiaries == 2 and c.counted == true end)
	local pClaim = He.ns.Bounty.Get(pId).claims[1]
	local paidOffered = He.ns.Bounty.MayDecideShare(pClaim, Tail(Hu.guid))
	RawShare(He, pId, pClaim, Tail(Hu.guid), "x")
	advance(10)
	check("B1: a herald the death pays is never offered a share, and its word on one counts for nothing", not paidOffered
		and AllSee(function(Bn) local c = Claim(pId)(Bn) return c ~= nil and #c.beneficiaries == 2 and c.out == nil end))

	-- The only other player's share contested: the claim is alone, the
	-- bounty opens again and waits; the last share is never offered.
	local tF = Target(556, "Gazrah", "HUNTER", "Orc")
	local fId = Po.ns.Bounty.Post(tF, 4 * GOLD, 30, "1")
	Settled(Open(tF.tail))
	Kill(Hu, tF, "kb")
	Kill(Wt, tF, "ast")
	Settled(function(Bn) local b = Bn.Get(fId) return b ~= nil and b.status == "filled" and b.claims[1] and b.claims[1].level == "witnessed" end)
	He.ns.Bounty.DecideShare(He.ns.Bounty.Get(fId).claims[1], Tail(Wt.guid), "x")
	local lone = Settled(function(Bn)
		local b = Bn.Get(fId)
		local c = b and b.claims[1]
		return c ~= nil and c.level == "alone" and Bn.IsWaiting(c) and #c.beneficiaries == 1 and b.status == "open"
	end)
	local fClaim = He.ns.Bounty.Get(fId).claims[1]
	check("B1: the only other player's share contested, the claim is alone: the bounty opens again and waits for a word", lone)
	check("B1: the last share left is never offered nor written: that is the claim, contested whole",
		not He.ns.Bounty.MayDecideShare(fClaim, Tail(Hu.guid)) and He.ns.Bounty.DecideShare(fClaim, Tail(Hu.guid), "x") == nil
		and He.ns.Bounty.MayDecideShare(fClaim, Tail(Wt.guid)))

	-- C2. The witness by name: in the claim's line of the detail, its
	-- tooltip, and the line of the Savages card.
	local tG = Target(557, "Ulgra", "PRIEST", "Troll")
	local gId = Po.ns.Bounty.Post(tG, 3 * GOLD, 30, "1")
	Settled(Open(tG.tail))
	Kill(Hu, tG, "kb")
	advance(2)
	Wt.ns.Bounty.Witness(tG.tail, 1424, 0.45, 0.62)
	Settled(function(Bn) local c = Claim(gId)(Bn) return c ~= nil and c.level == "witnessed" and c.witness == Tail(Wt.guid) end)
	He.ns.UI.SelectBounty(gId)
	local gDetail = He.ns.UI.Frame().tabFrames.bounties.detail
	local gLine = gDetail.claims[1].line:GetText() or ""
	He.env.GameTooltip:ClearLines()
	gDetail.claims[1].hover:GetScript("OnEnter")(gDetail.claims[1].hover)
	local gTip = table.concat(He.env.GameTooltip.tooltipLines or {}, "\n")
	He.ns.UI.Hide()
	local byName = He.ns.L.CLAIM_WITNESSED_BY:format("Wynn Corbel")
	local cardLine
	do
		local card = { y = 0 }
		for _, name in ipairs({ "Begin", "Section", "Portrait", "Para", "Big", "Check", "Buttons", "Row", "Finish" }) do card[name] = function() end end
		function card.Line(_, said) cardLine = cardLine or said end
		He.ns.UI.BountyCard(card, He.ns.Bounty.Get(gId))
	end
	check("C2: the witness by name in the claim's line of the detail, in its tooltip with the hunter, and in the card's line",
		gLine:find(byName, 1, true) ~= nil and gTip:find(byName, 1, true) ~= nil and gTip:find("Hilda Brask", 1, true) ~= nil
		and (cardLine or ""):find(byName, 1, true) ~= nil, gLine .. " / " .. gTip)

	-- D1. A bounty, a kill alone and the herald's validation, all heard live;
	-- and the two characters of one player killing a priced target together.
	local tH = Target(558, "Drokk", "WARRIOR", "Orc")
	local hId = Po.ns.Bounty.Post(tH, 5 * GOLD, 30, "1")
	Settled(Open(tH.tail))
	Kill(Hu, tH, "kb")
	Settled(function(Bn) local c = Claim(hId)(Bn) return c ~= nil and Bn.IsWaiting(c) end)
	He.ns.Bounty.Decide(He.ns.Bounty.Get(hId).claims[1], "v")
	Settled(function(Bn) local b = Bn.Get(hId) return b ~= nil and b.status == "filled" end)
	local tK = Target(559, "Hexa", "MAGE", "Troll")
	local kId = Po.ns.Bounty.Post(tK, 4 * GOLD, 30, "1")
	Settled(Open(tK.tail))
	Kill(Kf, tK, "kb")
	Kill(Kg, tK, "ast")
	Settled(function(Bn) local c = Claim(kId)(Bn) return c ~= nil and #c.beneficiaries == 2 and c.level == "alone" end)
	advance(30)
	-- Everyone leaves but the relayer and its second account.
	local heads = {}
	for _, client in ipairs({ Po, Hu, He, Kf, Kg }) do heads[client] = client.db().authors[client.guid].head end
	for _, client in ipairs({ Po, Hu, Wt, Th, He, R2, Kf, Kg }) do client.logout() end
	advance(10)

	-- A member on the old rules (1.0.11, which knows no S1 line) takes the
	-- herald's journal from them: the share lines kept as text, no hole.
	Ol.onBoot = function(ons)
		local decode = ons.Records.Decode
		ons.Records.Decode = function(line)
			if type(line) == "string" and line:sub(1, 3) == "S1;" then return nil end
			return decode(line)
		end
	end
	Ol.login()
	local olHas = Mock.advanceUntil(function() local copy = Ol.db().authors[He.guid] return copy ~= nil and copy.head == heads[He] end, 400)
	local asText, shareLines, holes = true, 0, 0
	for seq = 1, heads[He] do
		local relayedLine = R1.db().authors[He.guid].log[seq]
		local kept = Ol.db().authors[He.guid] and Ol.db().authors[He.guid].log[seq]
		if not kept then holes = holes + 1 end
		if relayedLine and relayedLine:sub(1, 3) == "S1;" then
			shareLines = shareLines + 1
			if kept ~= relayedLine then asText = false end
		end
	end
	check("a member on 1.0.11, which knows no S1 line, keeps the herald's share lines as text: its copy has no hole", olHas and shareLines >= 4
		and asText and holes == 0 and Ol.counter("sync.unknownKept") >= shareLines, ("%s %d %s %d"):format(tostring(olHas), shareLines,
		tostring(asText), holes))
	Ol.onBoot = nil
	Ol.logout()
	advance(5)

	-- The newcomer takes every journal from the relayer or its second
	-- account, one player's word: none of their bounty lines counts for it,
	-- and nobody can say them again yet. Both characters answer it, as when
	-- their pauses end together and neither hears the other's list in time:
	-- each says who it is first, so the newcomer knows them for one player.
	local function DeafToList(client, other)
		local fire = client.fire
		client.fire = function(event, prefix, message, channel, sender)
			if event == "CHAT_MSG_ADDON" and sender == other.name and type(message) == "string" and message:sub(1, 2) == "A^" then return end
			return fire(event, prefix, message, channel, sender)
		end
		return function() client.fire = fire end
	end
	local hearR1, hearR1b = DeafToList(R1, R1b), DeafToList(R1b, R1)
	local said = { R1.counter("sync.advance"), R1b.counter("sync.advance"), R1.counter("sync.presence"), R1b.counter("sync.presence") }
	Nw.login()
	local bothSaid = Mock.advanceUntil(function() return R1.counter("sync.advance") > said[1] and R1b.counter("sync.advance") > said[2] end, 60)
	hearR1()
	hearR1b()
	local withKeys = R1.counter("sync.presence") > said[3] and R1b.counter("sync.presence") > said[4]
	local nwHas = Mock.advanceUntil(function()
		for _, client in ipairs({ Po, Hu, He, Kf, Kg }) do
			local held = Nw.db().authors[client.guid]
			if not held or held.head ~= heads[client] then return false end
		end
		return true
	end, 600)
	advance(30)
	local nwSees = Nw.ns.Bounty.Get(hId)
	local toConfirm = Nw.ns.Bounty.ToConfirm()
	check("D1: a newcomer whose pages came from one player's two characters, both saying who they are before what they hold, counts none of"
		.. " their bounty lines, and finds nobody to confirm them", bothSaid and withKeys and nwHas and nwSees == nil and Nw.ns.Bounty.Get(aId) == nil
		and #toConfirm >= 3 and Nw.counter("sync.confirmAsked") == 0 and R1.ns.Bounty.Get(hId).status == "filled",
		("%s %s %s %s %d %d"):format(tostring(bothSaid), tostring(withKeys), tostring(nwHas), tostring(nwSees ~= nil), #toConfirm,
		Nw.counter("sync.confirmAsked")))

	-- The poster plays a moment (a bounty posted and withdrawn) while the
	-- newcomer and the character that relayed it the poster's journal hear
	-- nothing; the relayer's other character takes the new lines and says
	-- so. The newcomer takes the grown page from that other character: the
	-- same player's word again, it makes none of the lines held on it sure.
	-- Neither character has a journal of its own, so no profile: the player
	-- key of each is the one it said last, in its hello or its presence
	-- message, kept across sessions.
	local firstName = Nw.ns.Records.Unsure(Po.guid, 1)
	local firstRelayer = firstName == Nw.ns.Identity.Canon(R1b.name) and R1b or R1
	local otherRelayer = firstRelayer == R1 and R1b or R1
	local tL = Target(561, "Vosh Krag", "ROGUE", "Orc")
	local function PosterPlays()
		local heldBy = {}
		for seq = 1, Nw.db().authors[Po.guid].head do heldBy[seq] = Nw.ns.Records.Unsure(Po.guid, seq) end
		local nwEars, firstEars = Nw.prefixes.KBS, firstRelayer.prefixes.KBS
		Nw.prefixes.KBS, firstRelayer.prefixes.KBS = nil, nil
		Po.login()
		Po.ns.Bounty.Withdraw(Po.ns.Bounty.Post(tL, GOLD, 30, "1"))
		local poHead = Po.db().authors[Po.guid].head
		Mock.advanceUntil(function() return otherRelayer.db().authors[Po.guid].head == poHead end, 60)
		Po.logout()
		advance(2)
		Nw.prefixes.KBS, firstRelayer.prefixes.KBS = nwEars, firstEars
		otherRelayer.ns.Sync.SendRaw(("A^%s=%d/%d"):format(Tail(Po.guid), poHead, otherRelayer.db().authors[Po.guid].count), "GUILD")
		local grown = Mock.advanceUntil(function() return Nw.db().authors[Po.guid].head == poHead end, 60)
		advance(2)
		local kept, held = true, 0
		for seq, by in pairs(heldBy) do
			held = held + 1
			if Nw.ns.Records.Unsure(Po.guid, seq) ~= by then kept = false end
		end
		return grown and held > 0 and kept and Nw.ns.Records.Unsure(Po.guid, poHead) ~= nil, ("%s %s %d"):format(tostring(grown), tostring(kept), held)
	end
	-- Their presence: the newcomer logs in again, what it heard gone and
	-- what it kept forgotten (the key each said, db.playerKeys), and hears
	-- each say who it is within ten minutes.
	Nw.logout()
	advance(5)
	Nw.saved.playerKeys = nil
	Nw.login()
	advance(610)
	local byPresence, presenceSay = PosterPlays()
	-- Their hellos: both characters away, the newcomer logs in again, then
	-- they do (their last hello ten minutes old and more), heard by it; the
	-- page comes before their first presence message, a minute after a login.
	firstRelayer.logout()
	otherRelayer.logout()
	advance(5)
	Nw.logout()
	advance(5)
	Nw.saved.playerKeys = nil
	Nw.login()
	advance(5)
	-- What a hello says is kept the moment it is heard, before any list
	-- that could bring the same key with a presence message.
	local firstCanon = Nw.ns.Identity.Canon(firstRelayer.name)
	local helloKept
	Nw.ns.Hook("PeerSeen", function(canon)
		if canon == firstCanon and helloKept == nil then helloKept = (Nw.db().playerKeys or {})[canon] ~= nil end
	end)
	firstRelayer.login()
	otherRelayer.login()
	local helloAt = Mock.Server()
	local sent = { R1.counter("sync.hello.login"), R1b.counter("sync.hello.login") }
	local hellosOut = Mock.advanceUntil(function()
		return R1.counter("sync.hello.login") > sent[1] and R1b.counter("sync.hello.login") > sent[2]
	end, 45)
	advance(1)
	-- A page the newcomer asks for on those hellos is in before it hears
	-- nothing any more: lost, it would be waited for past the minute.
	Mock.advanceUntil(function() return next(Nw.ns.Sync.State().requests) == nil end, 10, 0.5)
	local byHello, helloSay = PosterPlays()
	local beforePresence = Mock.Server() - helloAt < 60
	check("D1: the grown page from the relayer's other character, its player known by its presence, then by its hello: no line held turns sure",
		byPresence and hellosOut and helloKept == true and byHello and beforePresence, ("%s | %s %s %s %s"):format(presenceSay, tostring(hellosOut),
		tostring(helloKept), helloSay, tostring(beforePresence)))
	-- What each said is kept: the character that relayed the first lines
	-- away, the newcomer logs in again (what it heard this session gone,
	-- what it kept not); the other character's grown page makes none of the
	-- lines held on the first one's word sure.
	firstRelayer.logout()
	advance(5)
	Nw.logout()
	advance(5)
	Nw.login()
	advance(5)
	local firstKept = (Nw.db().playerKeys or {})[Nw.ns.Identity.Canon(firstRelayer.name)] ~= nil
	local byMemory, memorySay = PosterPlays()
	check("D1: the first relayer away and the newcomer back, the key it said in an earlier session kept: the other character's grown page"
		.. " makes no line held turn sure", firstKept and byMemory, ("%s %s"):format(tostring(firstKept), memorySay))
	firstRelayer.login()
	advance(30)

	-- The poster comes back: asked again for its page, its copy confirms its
	-- lines. The bounty shows; its kill and the validation, to confirm.
	Po.login()
	local posterSaid = Mock.advanceUntil(function()
		local b = Nw.ns.Bounty.Get(hId)
		return b ~= nil and (b.unsure or 0) >= 2
	end, 300)
	local oSeq = SeqOf(Nw, Po, function(r) return r.type == "O" and r.ttail == tH.tail end)
	local nwH = Nw.ns.Bounty.Get(hId)
	Nw.ns.UI.SelectBounty(hId)
	local nwTitle = Nw.ns.UI.Frame().tabFrames.bounties.detail.claimsTitle:GetText() or ""
	Nw.ns.UI.Hide()
	check("D1: the poster back is asked again for its page: its copy confirms its lines; the bounty shows, its kill and validation to confirm",
		posterSaid and nwH ~= nil and #nwH.claims == 0 and nwH.status == "open" and oSeq ~= nil and Nw.ns.Records.Unsure(Po.guid, oSeq) == nil
		and Nw.counter("sync.confirmAsked") >= 1 and nwTitle:find(Nw.ns.L.BOUNTY_UNSURE_MANY:format(nwH.unsure), 1, true) ~= nil,
		("%s %s %s"):format(tostring(posterSaid), tostring(nwH and nwH.unsure), nwTitle))

	-- A holder of another player comes: asked again for the pages, its copy
	-- says the same: the kill and the validation count. Asked for that, it
	-- is not set aside for bringing nothing new.
	local nothingNew = Nw.counter("sync.pageNothingNew")
	R2.login()
	local confirmed = Mock.advanceUntil(function()
		local b = Nw.ns.Bounty.Get(hId)
		return b ~= nil and b.status == "filled" and b.claims[1] ~= nil and b.claims[1].level == "validated"
	end, 300)
	check("D1: a holder of another player says the same: the kill and the herald's validation count, the bounty fills",
		confirmed and Nw.counter("sync.madeSure") >= 2 and (Nw.ns.Bounty.Get(hId).unsure or 0) == 0)
	check("D1: a holder asked to confirm a page is not set aside for bringing nothing new", Nw.counter("sync.pageNothingNew") == nothingNew,
		Nw.counter("sync.pageNothingNew") - nothingNew)

	-- D2, weighed and left out: the profiles of the two characters of one
	-- player came relayed (they never met the newcomer online), and still
	-- link them: their kill together is a claim alone for it too.
	local kfHeld = Nw.db().authors[Kf.guid]
	local stillAlone = Settled(function(Bn) local c = Claim(kId)(Bn) return c ~= nil and #c.beneficiaries == 2 and c.level == "alone" end, 120,
		{ Nw })
	check("the profiles a holder relays still link one player's characters: their kill together is a claim alone for the newcomer too",
		kfHeld ~= nil and kfHeld.profileVerified ~= true and stillAlone)

	-- A copy in dispute: the newcomer holds another text of the herald's
	-- validation, on the relayer's word; the holder of another player has
	-- the true one: the line stays to confirm, neither counts. The herald
	-- back, its copy settles it.
	local vSeq = SeqOf(Nw, He, function(r) return r.type == "V" and r.id == hId end)
	local trueLine = Nw.db().authors[He.guid].log[vSeq]
	local forged = trueLine:gsub(";v$", ";x")
	Nw.db().authors[He.guid].log[vSeq] = forged
	Nw.ns.Records.MarkUnsure(He.guid, { vSeq }, Nw.ns.Identity.Canon(R1.name))
	Nw.ns.Fire("JournalChanged", He.guid)
	advance(610)
	local disputed = Nw.ns.Records.Unsure(He.guid, vSeq) ~= nil and Nw.db().authors[He.guid].log[vSeq] == forged
		and Nw.ns.Bounty.IsWaiting((Nw.ns.Bounty.Get(hId) or { claims = {} }).claims[1])
	He.login()
	local settled = Mock.advanceUntil(function()
		local b = Nw.ns.Bounty.Get(hId)
		return Nw.ns.Records.Unsure(He.guid, vSeq) == nil and b ~= nil and b.claims[1] ~= nil and b.claims[1].level == "validated"
	end, 700)
	check("D1: a copy in dispute stays to confirm and counts for nothing; the author back, its copy settles it", forged ~= trueLine and disputed
		and settled and Nw.db().authors[He.guid].log[vSeq] == trueLine)

	-- A line its author says live makes the copy held on a relayer's word sure.
	local lastSeq = Nw.db().authors[He.guid].head
	Nw.ns.Records.MarkUnsure(He.guid, { lastSeq }, Nw.ns.Identity.Canon(R1.name))
	Nw.fire("CHAT_MSG_ADDON", "KBS", ("R^%s^%d^%s"):format(Tail(He.guid), lastSeq, Nw.db().authors[He.guid].log[lastSeq]), "GUILD", He.name)
	advance(2)
	check("D1: the author's live line makes the copy held on a relayer's word sure", Nw.ns.Records.Unsure(He.guid, lastSeq) == nil)

	-- A validation forged in the herald's name, above its head, announced by
	-- one holder once the herald is away: it validates nothing, and above the
	-- head the herald last said it waits even once made sure, a second holder
	-- that took it from the first saying it again. Members who saw the herald
	-- online take nothing above its head for half an hour (ONLINE_WINDOW).
	-- (Online, the herald's own client took it into its journal before
	-- 1.0.12, and served it as its own: see "Sync: our own journal from
	-- holders".)
	He.logout()
	advance(5)
	local kClaim = R1.ns.Bounty.Get(kId).claims[1]
	local heHeld = R1.db().authors[He.guid]
	local lastRecord = R1.ns.Records.Decode(heHeld.log[heHeld.head])
	local forgedSeq = heHeld.head + 1
	local forgedV = R1.ns.Records.Encode({ type = "V", seq = forgedSeq, t = Mock.Server(), lifeHK = R1.ns.Records.LifeAfter(lastRecord), id = kId,
		ctail = kClaim.ctail, cseq = kClaim.cseq, v = "v" })
	R1.ns.Records.Store(He.guid, forgedSeq, forgedV, "page")
	advance(1810)
	for _, client in ipairs({ Nw, R2, Po }) do client.fire("GUILD_ROSTER_UPDATE") end
	R1.ns.Sync.SendRaw(("A^%s=%d/%d"):format(Tail(He.guid), forgedSeq, R1.db().authors[He.guid].count), "GUILD")
	local spread = Mock.advanceUntil(function() return Nw.db().authors[He.guid].log[forgedSeq] == forgedV end, 300)
	advance(10)
	local notValidated = AllSee(function(Bn) local c = Claim(kId)(Bn) return c ~= nil and c.level == "alone" end, { Nw, R2, Po })
	Nw.ns.Records.MakeSure(He.guid, forgedSeq, forgedSeq)
	Nw.ns.Fire("SureChanged", He.guid)
	advance(2)
	local stillWaits = (Nw.db().authors[He.guid].provisional or {})[forgedSeq] == true
		and Nw.ns.Bounty.Get(kId).claims[1].level == "alone"
	check("D1: a validation forged in the herald's name above its head, relayed by one holder, validates nothing; above the head it waits even made sure",
		forgedV ~= nil and spread and notValidated and stillWaits, ("%s %s %s"):format(tostring(spread), tostring(notValidated), tostring(stillWaits)))

	-- The lines held on one relayer's word are kept as ranges.
	do
		local Rn = Nw.ns.Records
		local unsureJournal = Guid(599)
		Rn.Author(unsureJournal)
		Rn.MarkUnsure(unsureJournal, { 3, 4, 5, 9 }, "a")
		Rn.MarkUnsure(unsureJournal, { 6, 7 }, "a")
		Rn.MarkUnsure(unsureJournal, { 8 }, "b")
		local ranges = Nw.db().authors[unsureJournal].unsure or {}
		local merged = #ranges == 3 and ranges[1][1] == 3 and ranges[1][2] == 7 and ranges[2][1] == 8 and ranges[2][3] == "b" and ranges[3][1] == 9
		local split = Rn.MakeSure(unsureJournal, 5, 5) and Rn.Unsure(unsureJournal, 4) == "a" and Rn.Unsure(unsureJournal, 5) == nil and Rn.Unsure(unsureJournal, 6) == "a"
		local untouched = not Rn.MakeSure(unsureJournal, 20, 30)
		Rn.MakeSure(unsureJournal, 1, 100)
		local gone = Nw.db().authors[unsureJournal].unsure == nil
		Nw.db().authors[unsureJournal] = nil
		check("D1: lines held on one relayer's word are kept as ranges: a relayer's neighbours merge, a line made sure splits its range, the last goes",
			merged and split and untouched and gone)
	end

	local errors = 0
	for _, client in ipairs(Online()) do
		errors = errors + #client.db().errors
		if not pcall(Serialize, client.db()) then errors = errors + 1 end
	end
	check("this guild saved cleanly, with no error", errors == 0)
	for _, client in ipairs(Online()) do client.logout() end
end
Rules()
end

--------------------------------------------------------------------------------
section("Sync: our own journal from holders (1.0.12)")
--------------------------------------------------------------------------------

-- A holder could write in an author's name: announced above its head, a
-- line went into the author's own journal, and its hellos and pages then
-- confirmed it to everyone (found on 06/12/2026). Since 1.0.12 our own
-- journals take from holders only what a crash lost (up to the count the
-- counter jumped to) or what the guild holds of a journal the saved data
-- did not hold (its restore); the account's other characters take nothing.
do
local function OwnJournals()
	local guild = "Ember Watch"
	local function Member(number, name, class, tag, lifetime)
		return NewClient({ name = name, guid = Guid(number), class = class, guild = guild, lifetime = lifetime or 10, rank = 3, battleTag = tag })
	end
	local Au = Member(601, "Alder Quist", "WARRIOR", "Alder#6101")
	local Au2 = Member(602, "Alma Quist", "PRIEST", "Alder#6101")        -- another character of Au's account
	local Fo = Member(603, "Fenn Rusk", "ROGUE", "Fenn#6103")             -- edits its saved data
	local Ho = Member(604, "Hale Brook", "MAGE", "Hale#6104")
	local Rs = Member(605, "Rhosyn Vell", "DRUID", "Rhosyn#6105", 5)      -- lost its saved data
	local Nb = Member(606, "Nils Barrow", "HUNTER", "Nils#6106")          -- new to the addon
	local Nc = Member(607, "Nessa Cole", "MAGE", "Nessa#6107")            -- new to the addon too
	local Rt = Member(608, "Ruth Tallow", "PALADIN", "Ruth#6108")         -- lost its saved data, a short journal
	local cast = { Au, Au2, Fo, Ho, Rs, Nb, Nc, Rt }
	local roster = Mock.GuildRoster()
	for _, client in ipairs(cast) do roster[#roster + 1] = { guid = client.guid, rank = 3 } end
	Mock.SetGuildRoster(roster)
	local Tail                     -- set once the first client is in
	local function Online()
		local list = {}
		for _, client in ipairs(cast) do
			if client.online then list[#list + 1] = client end
		end
		return list
	end
	-- A kill and a death of the client's own, as Detect writes them.
	local function Kill(client, victim)
		client.state.lifetime = client.state.lifetime + 1
		client.db().characters[client.guid].lifeHK = client.state.lifetime
		client.ns.Records.AppendOwn({ type = "K", t = Mock.Server(), bucket = "w", how = "kb", vtail = Tail(Guid(650)),
			vname = victim or "Grath Ironjaw", vclass = "WARRIOR", vrace = "Orc", vlevel = 60, mapID = 1424, x = 0.45, y = 0.62,
			guild = guild, lifeHK = client.state.lifetime })
	end
	local function Death(client)
		client.ns.Records.AppendOwn({ type = "D", t = Mock.Server(), bucket = "w", kkind = "p", spell = "Frappe mortelle",
			lifeHK = client.state.lifetime })
	end
	local function Own(client, author) return client.db().authors[(author or client).guid] end
	-- A line a holder's player writes into its copy of an author's journal,
	-- as an edited save holds it, chained on the line before: a death, or
	-- with extra HKs (a kill, a counter record).
	local function Forge(client, author, seq, extra)
		local Rn = client.ns.Records
		local held = client.db().authors[author.guid]
		local prior = held and held.log[seq - 1] and Rn.Decode(held.log[seq - 1])
		local life = prior and Rn.LifeAfter(prior) or 0
		local made = { type = "D", seq = seq, t = Mock.Server() - 60, bucket = "w", kkind = "p", spell = "Frappe mortelle", lifeHK = life }
		if extra == 1 then
			made = { type = "K", seq = seq, t = Mock.Server() - 60, bucket = "w", how = "kb", vtail = Tail(Guid(651)), vname = "Uzgar Bloodfist",
				vclass = "ROGUE", vrace = "Orc", vlevel = 60, mapID = 1424, x = 0.4, y = 0.6, guild = guild, lifeHK = life + 1 }
		elseif extra then
			made.lifeHK = life + extra
		end
		local line = Rn.Encode(made)
		Rn.Store(author.guid, seq, line, "page")
		return line
	end
	local function Announce(client, author)
		local held = client.db().authors[author.guid]
		client.ns.Sync.SendRaw(("A^%s=%d/%d"):format(Tail(author.guid), held.head, held.count), "GUILD")
	end
	-- The pages of an author's journal a client asked for since a mark.
	local function AskedFor(client, author, since)
		local n, prefix = 0, "Q^" .. Tail(author.guid) .. "^"
		for index = since + 1, #Mock.network.sent do
			local sent = Mock.network.sent[index]
			if sent.from == client.name and sent.text:sub(1, #prefix) == prefix then n = n + 1 end
		end
		return n
	end
	-- What a client heard a holder announce of an author's journal.
	local function Heard(client, author, holder)
		local list = client.ns.Sync.State().holders[Tail(author.guid)] or {}
		local info = list[client.ns.Identity.Canon(holder.name)]
		return info and info.head or 0
	end
	-- A page asked for although the client's Schedule would not ask it (a
	-- request left over from a recovery, say): what it brings goes through
	-- the page's checks all the same.
	local function AskAnyway(client, author, page, holder)
		local tail = Tail(author.guid)
		client.ns.Sync.State().requests[tail .. ":" .. page] = { tail = tail, page = page, holder = holder.name,
			sentAt = Mock.Server(), deadline = Mock.Server() + 45 }
		client.ns.Sync.Tell("Q", ("Q^%s^%d"):format(tail, page), holder.name, 2)
	end
	-- A client that does not hear one kind of message from another; returns
	-- what gives its hearing back.
	local function Deaf(client, other, kind)
		local fire = client.fire
		client.fire = function(event, prefix, message, channel, sender)
			if event == "CHAT_MSG_ADDON" and sender == other.name and type(message) == "string" and message:sub(1, 2) == kind .. "^" then return end
			return fire(event, prefix, message, channel, sender)
		end
		return function() client.fire = fire end
	end

	for _, client in ipairs({ Au, Fo, Ho }) do client.login() end
	Tail = Au.ns.Util.Tail
	advance(120)
	Kill(Au)
	advance(5)
	Kill(Au)
	advance(10)
	-- A second session: the saved data holds Au's journal from now on.
	Au.logout()
	advance(5)
	Au.login()
	advance(60)
	local auHead = Own(Au).head

	-- A line forged above the author's head and announced by one holder:
	-- the author's journal neither asks for it nor takes it, even early in
	-- a session; a page that brings it anyway is refused; the author's next
	-- record takes its seq back, the holder's copy included.
	local sentMark = #Mock.network.sent
	local refused = Au.counter("sync.ownRefused")
	local fSeq = auHead + 1
	local forged = Forge(Fo, Au, fSeq)
	Announce(Fo, Au)
	advance(60)
	check("a line forged above an author's head, announced by one holder: the author's journal neither asks for it nor takes it",
		forged ~= nil and Heard(Au, Au, Fo) == fSeq and Own(Au).log[fSeq] == nil and Own(Au).head == auHead and AskedFor(Au, Au, sentMark) == 0,
		("heard %d, head %d, asked %d"):format(Heard(Au, Au, Fo), Own(Au).head, AskedFor(Au, Au, sentMark)))
	AskAnyway(Au, Au, 1, Fo)
	local served = Mock.advanceUntil(function() return Au.counter("sync.ownRefused") > refused end, 60)
	check("a page that brings it anyway is refused", served and Own(Au).log[fSeq] == nil and Own(Au).head == auHead)
	Kill(Au)
	local retook = Mock.advanceUntil(function() return Own(Fo, Au).log[fSeq] == Own(Au).log[fSeq] end, 60)
	check("the author's next record takes the seq back, and the holder's copy follows it", retook and Own(Au).head == fSeq
		and Au.ns.Records.Decode(Own(Au).log[fSeq]).type == "K" and Own(Fo, Au).log[fSeq] ~= forged)

	-- A crash: the two kills of the lost session come back from the guild,
	-- up to the count the counter jumped to; a kill a holder slips above
	-- them, one HK more, does not. The holder is the only one around, and
	-- edits its copy once the author's hello is out (its client, hearing
	-- the hello, would purge a line the counter cannot cover).
	Au.logout()
	advance(5)
	Au.login()
	advance(60)
	Kill(Au)
	advance(5)
	Kill(Au)
	advance(10)
	local lostHead = Own(Au).head
	Au.crash()
	Ho.logout()
	local hear = Deaf(Fo, Au, "H")
	advance(5)
	Au.login()
	local recovered, refusedNow = Au.counter("sync.recovered"), Au.counter("sync.ownRefused")
	advance(10)
	local kSeq = lostHead + 1
	local forgedKill = Forge(Fo, Au, kSeq, 1)
	Announce(Fo, Au)
	local done = Mock.advanceUntil(function() return Au.ns.Sync.State().recovery == nil and Own(Au).head >= lostHead end, 200)
	hear()
	check("after a crash the lost kills come back from a holder; a kill it slips above them, beyond the counter, does not",
		forgedKill ~= nil and done and Own(Au).head == lostHead and Own(Au).log[kSeq] == nil and Au.counter("sync.recovered") == recovered + 1
		and Au.counter("sync.ownRefused") > refusedNow, ("head %d of %d, refused %d"):format(Own(Au).head, lostHead, Au.counter("sync.ownRefused") - refusedNow))
	Kill(Au)
	local retaken = Mock.advanceUntil(function() return Own(Fo, Au).log[kSeq] == Own(Au).log[kSeq] end, 60)
	check("and the next kill takes that seq back", retaken and Own(Au).head == kSeq and Own(Fo, Au).log[kSeq] ~= forgedKill)
	Ho.login()
	advance(60)

	-- The price: a lost session without an HK (a death) is not taken back,
	-- no counter jump saying it was ours; the next record takes its seq.
	Au.logout()
	advance(5)
	Au.login()
	advance(60)
	Death(Au)
	advance(10)
	local dSeq = Own(Au).head
	local heldDeath = Own(Ho, Au).log[dSeq]
	Au.crash()
	advance(5)
	local starts = (Au.saved.counters or {})["sync.recoveryStart"] or 0
	Au.login()
	advance(90)
	check("a lost session without an HK is not taken back from the guild", heldDeath ~= nil and Own(Au).head == dSeq - 1
		and Own(Au).log[dSeq] == nil and Au.counter("sync.recoveryStart") == starts, Own(Au).head)
	Kill(Au)
	local over = Mock.advanceUntil(function() return Own(Ho, Au).log[dSeq] == Own(Au).log[dSeq] end, 60)
	check("its seq goes to the next record, everywhere", over and Au.ns.Records.Decode(Own(Ho, Au).log[dSeq]).type == "K")

	-- Another character of the account on the same saved data: Au's
	-- journal is the account's own there too, and takes nothing.
	Au.logout()
	advance(5)
	Au2.saved = Mock.Roundtrip(Au.saved)
	Au2.login()
	advance(60)
	local altHead = Own(Au2, Au).head
	sentMark = #Mock.network.sent
	refused = Au2.counter("sync.ownRefused")
	local forgedAlt = Forge(Fo, Au, altHead + 1)
	Announce(Fo, Au)
	advance(60)
	check("another character of the account neither asks for nor takes a line forged in the first's name",
		forgedAlt ~= nil and Own(Au2, Au).own == true and Heard(Au2, Au, Fo) == altHead + 1 and Own(Au2, Au).log[altHead + 1] == nil
		and AskedFor(Au2, Au, sentMark) == 0, AskedFor(Au2, Au, sentMark))
	AskAnyway(Au2, Au, 1, Fo)
	served = Mock.advanceUntil(function() return Au2.counter("sync.ownRefused") > refused end, 60)
	check("nor from a page that brings it", served and Own(Au2, Au).log[altHead + 1] == nil and Own(Au2, Au).head == altHead)
	Au2.logout()

	-- A save lost: the guild holds the character's journal, three pages of
	-- it. It comes back, newest page first; a /reload in the middle goes on
	-- with it, no higher than the head the first page brought, though a
	-- holder announces a line above it meanwhile; the next record takes
	-- that seq.
	for _, client in ipairs({ Ho, Fo }) do
		local log = {}
		for seq = 1, 450 do
			log[seq] = client.ns.Records.Encode({ type = "D", seq = seq, t = Mock.Server() - 200000 + seq * 60, bucket = "w", kkind = "p",
				spell = "Frappe mortelle", lifeHK = 5 })
		end
		client.db().authors[Rs.guid] = { head = 450, count = 450, log = log, pages = {}, missing = {} }
		client.ns.Records.Rescope()
		client.ns.Fire("JournalChanged", Rs.guid)
	end
	Rs.login()
	local firstPage = Mock.advanceUntil(function() return (Own(Rs) or { count = 0 }).count >= 50 end, 200)
	Rs.logout()
	local kept = ((Rs.saved.characters or {})[Rs.guid] or {}).restore
	check("a lost save: the newest page of the journal comes back first, and the restore is kept for the next session",
		firstPage and type(kept) == "table" and kept.head == 450 and Own(Rs).head == 450 and Own(Rs).count < 450,
		("count %d, head %s"):format(Own(Rs).count, tostring(kept and kept.head)))
	local above = Forge(Fo, Rs, 451)
	advance(5)
	Rs.login()
	refused = Rs.counter("sync.ownRefused")
	advance(5)
	Announce(Fo, Rs)
	local whole = Mock.advanceUntil(function() return Own(Rs).count >= 450 end, 400)
	advance(30)
	check("after the /reload the rest comes back, no higher than that head, though a holder announced a line above it",
		above ~= nil and whole and Own(Rs).head == 450 and Own(Rs).log[451] == nil and Rs.counter("sync.ownRefused") == refused
		and Heard(Rs, Rs, Fo) == 451 and Rs.db().characters[Rs.guid].restore == nil and Rs.counter("sync.restored") >= 1,
		("count %d, refused %d"):format(Own(Rs).count, Rs.counter("sync.ownRefused") - refused))
	-- While a restore runs, a page that brings a line above its head is
	-- refused all the same (a holder with holes is asked for the top page).
	Rs.db().characters[Rs.guid].restore = { head = 450, at = Mock.Server() }
	refused = Rs.counter("sync.ownRefused")
	AskAnyway(Rs, Rs, 3, Fo)
	local capped = Mock.advanceUntil(function() return Rs.counter("sync.ownRefused") > refused end, 60)
	Rs.db().characters[Rs.guid].restore = nil
	check("while a restore runs, a page that brings a line above its head is refused", capped and Own(Rs).log[451] == nil)
	Death(Rs)
	local takenBack = Mock.advanceUntil(function() return Own(Fo, Rs).log[451] == Own(Rs).log[451] end, 60)
	check("and its next record takes the seq above", takenBack and Own(Rs).head == 451 and Own(Fo, Rs).log[451] ~= above)
	-- A restore that never finishes ends after a week.
	Rs.db().characters[Rs.guid].restore = { head = 999, at = Mock.Server() - 8 * 86400 }
	Rs.ns.Sync.Schedule()
	check("a restore older than a week is over", Rs.db().characters[Rs.guid].restore == nil and Rs.counter("sync.restoreExpired") >= 1)

	-- A character new to the addon: past its first ten minutes nothing of
	-- its journal is asked for; in them, never beyond its counter.
	Nb.login()
	advance(610)
	local lateForged = Forge(Fo, Nb, 1)
	sentMark = #Mock.network.sent
	Announce(Fo, Nb)
	advance(60)
	check("a character new to the addon asks for nothing of its journal past its first ten minutes", lateForged ~= nil
		and Heard(Nb, Nb, Fo) == 1 and AskedFor(Nb, Nb, sentMark) == 0 and (Own(Nb) or { head = 0 }).head == 0)
	Nc.login()
	advance(30)
	refused = Nc.counter("sync.ownRefused")
	local tooMany = Forge(Fo, Nc, 1, 40)
	Announce(Fo, Nc)
	local checked = Mock.advanceUntil(function() return Nc.counter("sync.ownRefused") > refused end, 120)
	check("in them it refuses a journal claiming more HKs than its counter", tooMany ~= nil and checked and (Own(Nc) or { head = 0 }).head == 0)
	sentMark = #Mock.network.sent
	Announce(Fo, Nc)
	advance(30)
	check("and does not ask for it again", AskedFor(Nc, Nc, sentMark) == 0)

	-- A short journal comes back in one page, in the first minutes: the
	-- restore is done, and what a holder announces above it afterwards, in
	-- those minutes still, is not asked for.
	for _, client in ipairs({ Ho, Fo }) do
		local log = {}
		for seq = 1, 3 do
			log[seq] = client.ns.Records.Encode({ type = "D", seq = seq, t = Mock.Server() - 5000 + seq, bucket = "w", kkind = "p",
				spell = "Frappe mortelle", lifeHK = 10 })
		end
		client.db().authors[Rt.guid] = { head = 3, count = 3, log = log, pages = {}, missing = {} }
		client.ns.Records.Rescope()
		client.ns.Fire("JournalChanged", Rt.guid)
	end
	Rt.login()
	local small = Mock.advanceUntil(function() return (Own(Rt) or { count = 0 }).count >= 3 end, 120)
	-- The holder's own words first: one of before the line, heard after the
	-- announcement, would take its place.
	Mock.advanceUntil(function() return #Fo.ns.Sync.State().queue == 0 end, 60)
	local forgedRt = Forge(Fo, Rt, 4)
	sentMark = #Mock.network.sent
	Announce(Fo, Rt)
	advance(60)
	check("a short journal back in one page: what a holder announces above it next, still in the first minutes, is not asked for",
		small and forgedRt ~= nil and Own(Rt).head == 3 and Rt.db().characters[Rt.guid].restore == nil and Heard(Rt, Rt, Fo) == 4
		and AskedFor(Rt, Rt, sentMark) == 0 and Own(Rt).log[4] == nil, ("head %d, asked %d"):format(Own(Rt).head, AskedFor(Rt, Rt, sentMark)))

	local errors = 0
	for _, client in ipairs(Online()) do
		errors = errors + #client.db().errors
		if not pcall(Serialize, client.db()) then errors = errors + 1 end
	end
	check("this guild saved cleanly, with no error", errors == 0)
	for _, client in ipairs(Online()) do client.logout() end
end
OwnJournals()
end

--------------------------------------------------------------------------------
section("Sync: a holder vouches only for what it holds sure (1.0.12)")
--------------------------------------------------------------------------------

-- A bounty line counted once two holders of different players had served
-- the same text, even when the second held it on the first one's word only:
-- a journal one holder made up, in the name of a member who never ran the
-- addon, ended up counted (found on 06/12/2026). Since 1.0.12 a holder says
-- before a page which of its lines it does not hold sure itself (U): a line
-- counts once its author's copy, or two holders of different players that
-- vouch for it, say the same. A holder before 1.0.12 says nothing before a
-- page, and vouches for nothing.
do
local function Vouching()
	local guild = "Ash Lantern"
	local function Member(number, name, class, tag)
		return NewClient({ name = name, guid = Guid(number), class = class, guild = guild, lifetime = 10, rank = 3, battleTag = tag })
	end
	local Gh = Member(701, "Gilda Thorne", "PALADIN", "Gilda#7101")      -- a member who never runs the addon
	local Fo = Member(702, "Fenn Marlow", "ROGUE", "Fenn#7102")          -- edits its saved data
	local Ab = Member(703, "Abel Marsh", "MAGE", "Abel#7103")            -- holds lines on another's word
	local Na = Member(704, "Nora Quill", "HUNTER", "Nora#7104")
	local Nb = Member(705, "Nico Pell", "WARRIOR", "Nico#7105")
	local Po = Member(706, "Perrin Hale", "PRIEST", "Perrin#7106")       -- posts a bounty
	local Va = Member(707, "Vera Lusk", "DRUID", "Vera#7107")            -- online when it is posted
	local Wr = Member(708, "Wren Ashby", "SHAMAN", "Wren#7108")          -- online when it is posted too
	local Od = Member(709, "Odo Fairweather", "WARLOCK", "Odo#7109")     -- on an addon before 1.0.12
	local Nc = Member(710, "Nell Garrow", "MAGE", "Nell#7110")           -- comes later
	local cast = { Gh, Fo, Ab, Na, Nb, Po, Va, Wr, Od, Nc }
	local roster = Mock.GuildRoster()
	for _, client in ipairs(cast) do roster[#roster + 1] = { guid = client.guid, rank = 3 } end
	Mock.SetGuildRoster(roster)
	-- Odo's addon says nothing before a page.
	Od.onBoot = function(ons)
		local send = ons.Sync.SendRaw
		ons.Sync.SendRaw = function(message, channel, target)
			if type(message) == "string" and message:sub(1, 2) == "U^" then return "Success" end
			return send(message, channel, target)
		end
	end
	local Tail                     -- set once the first client is in
	local GOLD = 10000
	local function Online()
		local list = {}
		for _, client in ipairs(cast) do
			if client.online then list[#list + 1] = client end
		end
		return list
	end
	local function Target(number, name, class, race)
		Mock.AddPlayer(Guid(number), { name = name, class = class, race = race, faction = "Horde" })
		return { tail = Tail(Guid(number)), name = name, class = class, race = race, level = 60 }
	end
	local function Canon(client) return Va.ns.Identity.Canon(client.name) end   -- Vera stays in from the start
	local function Announce(client, author)
		local held = client.db().authors[author.guid]
		client.ns.Sync.SendRaw(("A^%s=%d/%d"):format(Tail(author.guid), held.head, held.count), "GUILD")
	end
	-- A client that does not hear some kinds of message from some members;
	-- returns what gives its hearing back.
	local function DeafTo(client, others, kinds)
		local names = {}
		for _, other in ipairs(others) do names[other.name] = true end
		local fire = client.fire
		client.fire = function(event, prefix, message, channel, sender)
			if event == "CHAT_MSG_ADDON" and names[sender] and type(message) == "string" and message:sub(2, 2) == "^"
				and kinds:find(message:sub(1, 1), 1, true) then
				return
			end
			return fire(event, prefix, message, channel, sender)
		end
		return function() client.fire = fire end
	end
	local function Holds(client, author, seq, line)
		local held = client.db().authors[author.guid]
		return held ~= nil and held.log[seq] ~= nil and (line == nil or held.log[seq] == line)
	end
	local function ConfirmsAsked(client) return client.counter("sync.confirmAsked") end

	-- A bounty posted with Vera, Wren, Odo and Abel online: each holds its
	-- line from its author. Abel's copy, for this test, came from a page of
	-- Vera's: it holds it on Vera's word.
	for _, client in ipairs({ Po, Va, Wr, Od, Ab }) do client.login() end
	Tail = Po.ns.Util.Tail
	advance(120)
	local tP = Target(751, "Grisk Vael", "ROGUE", "Orc")
	local pId = Po.ns.Bounty.Post(tP, 5 * GOLD, 7, "1")
	local _, oSeq = Po.ns.Bounty.SplitId(pId or "")
	local posted = Mock.advanceUntil(function()
		for _, client in ipairs({ Va, Wr, Od, Ab }) do
			if not client.ns.Bounty.Get(pId) then return false end
		end
		return true
	end, 60)
	Ab.ns.Records.MarkUnsure(Po.guid, { oSeq }, Ab.ns.Identity.Canon(Va.name))
	local poHead = Po.db().authors[Po.guid].head
	Po.logout()
	advance(5)

	-- Nell comes and hears only Odo say what it holds: the bounty's line
	-- comes from Odo's page, with no word before it, on nobody's word.
	local hear = DeafTo(Nc, { Va, Wr, Ab }, "IA")
	local asked = 0                -- Odo is asked to say it again before the others are heard
	Nc.login()
	advance(20)
	Announce(Od, Po)
	local fromOdo = Mock.advanceUntil(function() return Holds(Nc, Po, poHead) end, 300)
	advance(10)
	local odoSaid = 0
	for _, sent in ipairs(Mock.network.sent) do
		if sent.from == Od.name and sent.text:sub(1, 2) == "U^" then odoSaid = odoSaid + 1 end
	end
	check("a page from a holder before 1.0.12, with no word before it, vouches for nothing: the bounty's line waits on nobody's word, the bounty hidden",
		posted and fromOdo and odoSaid == 0 and Nc.ns.Records.Unsure(Po.guid, oSeq) == "" and Nc.ns.Bounty.Get(pId) == nil
		and Nc.counter("sync.unvouched") >= 1, ("%s %s %d %s"):format(tostring(posted), tostring(fromOdo), odoSaid,
		tostring(Nc.ns.Records.Unsure(Po.guid, oSeq))))

	-- Nell hears the others now. Asked in turn, the one asked longest ago
	-- first: Abel holds the line on a word and says so, Odo says nothing,
	-- Vera vouches for it (its first word), Wren, another player, too: it counts.
	hear()
	for _, client in ipairs({ Ab, Va, Wr }) do Announce(client, Po) end
	local worded = Mock.advanceUntil(function() return Nc.ns.Records.Unsure(Po.guid, oSeq) == Canon(Va) end, 1500)
	local failed = Nc.ns.Sync.State().failedBy[Tail(Po.guid)] or {}
	check("holders that hold the line on a word themselves, or say nothing before their page, vouch for none of it; the next is asked, and the"
		.. " first that vouches gives the line its first word: it still waits", worded and ConfirmsAsked(Nc) - asked >= 3
		and Nc.ns.Bounty.Get(pId) == nil and failed[Canon(Od)] ~= nil,
		("%s %d %s"):format(tostring(worded), ConfirmsAsked(Nc) - asked, tostring(Nc.ns.Records.Unsure(Po.guid, oSeq))))
	check("the holder that gave a first word is not set aside for bringing nothing new", worded and failed[Canon(Va)] == nil)
	local sureBefore = Nc.counter("sync.madeSure")
	local counted = Mock.advanceUntil(function() return Nc.ns.Records.Unsure(Po.guid, oSeq) == nil end, 900)
	advance(2)
	check("a holder of another player that vouches for it too makes it count: the bounty shows", counted
		and Nc.counter("sync.madeSure") > sureBefore and Nc.ns.Bounty.Get(pId) ~= nil)

	-- Fenn writes a journal for Gilda, who never runs the addon: a bounty
	-- of hers. Abel takes it from Fenn's page, on Fenn's word.
	Fo.login()
	advance(30)
	local tG = Target(752, "Morg Ashfang", "WARRIOR", "Orc")
	local forged = Fo.ns.Records.Encode({ type = "O", seq = 1, t = Mock.Server() - 120, lifeHK = 10, ttail = tG.tail, tname = tG.name,
		tclass = tG.class, trace = tG.race, tlevel = 60, copper = 8 * GOLD, days = 7, mode = "1" })
	Fo.db().authors[Gh.guid] = { head = 1, count = 1, log = { [1] = forged }, pages = {}, missing = {} }
	Fo.ns.Records.Rescope()
	Fo.ns.Fire("JournalChanged", Gh.guid)
	local gId = Fo.ns.Bounty.IdOf(Tail(Gh.guid), 1)
	Announce(Fo, Gh)
	local abelHas = Mock.advanceUntil(function() return Holds(Ab, Gh, 1, forged) end, 120)
	advance(30)
	check("a journal made up for a member who never runs the addon: a holder takes it on its maker's word, and counts none of it",
		abelHas and Ab.ns.Records.Unsure(Gh.guid, 1) == Canon(Fo) and Ab.ns.Bounty.Get(gId) == nil and Ab.ns.Sync.Unvouched(Tail(Gh.guid), 1) == "1",
		tostring(Ab.ns.Records.Unsure(Gh.guid, 1)))

	-- Nora takes it from Fenn, then hears the others: asked to say it again,
	-- they hold it on a word or say nothing; it never counts.
	-- (Who answers a newcomer's list is whoever's pause ends first: Fenn
	-- says it again for Nora, Abel for Nico.)
	-- The others hear of Abel's copy once Nora has asked him for it: he sends
	-- three pages at a time, and one who asks fourth is told he is busy and
	-- goes on to the next holder.
	local hearing = {}
	for _, client in ipairs({ Va, Wr, Od, Nc }) do hearing[#hearing + 1] = DeafTo(client, { Ab }, "IA") end
	hear = DeafTo(Na, { Ab, Va, Wr, Od, Nc }, "IA")
	Na.login()
	advance(20)
	Announce(Fo, Gh)
	local noraHas = Mock.advanceUntil(function() return Holds(Na, Gh, 1, forged) end, 300)
	advance(10)
	hear()
	asked = ConfirmsAsked(Na)
	local sentMark = #Mock.network.sent
	Announce(Ab, Gh)
	advance(5)
	for _, again in ipairs(hearing) do again() end
	for _, client in ipairs({ Va, Wr, Od, Nc }) do
		if client.db().authors[Gh.guid] then Announce(client, Gh) end
	end
	advance(1300)
	local abelToNora = false
	for index = sentMark + 1, #Mock.network.sent do
		local sent = Mock.network.sent[index]
		if sent.from == Ab.name and sent.target == Na.name and sent.text == ("U^%s^1^1"):format(Tail(Gh.guid)) then abelToNora = true end
	end
	check("taken from its maker: holders that took it from it, asked to say it again, say they do not vouch for it; it never counts",
		noraHas and ConfirmsAsked(Na) - asked >= 2 and abelToNora and Na.ns.Records.Unsure(Gh.guid, 1) == Canon(Fo) and Na.ns.Bounty.Get(gId) == nil,
		("%s %d %s %s"):format(tostring(noraHas), ConfirmsAsked(Na) - asked, tostring(abelToNora), tostring(Na.ns.Records.Unsure(Gh.guid, 1))))

	-- Nico takes it from Abel first, then hears Fenn: Fenn's word is its
	-- first, and nobody gives a second.
	hear = DeafTo(Nb, { Fo }, "IA")
	Nb.login()
	advance(20)
	Announce(Ab, Gh)
	local nicoHas = Mock.advanceUntil(function() return Holds(Nb, Gh, 1, forged) end, 300)
	advance(10)
	local firstHeld = Nb.ns.Records.Unsure(Gh.guid, 1)
	hear()
	Announce(Fo, Gh)
	local fennWord = Mock.advanceUntil(function() return Nb.ns.Records.Unsure(Gh.guid, 1) == Canon(Fo) end, 1500)
	advance(1300)
	check("taken from a holder that does not vouch for it, then from its maker: the maker's word is its first, and nobody gives a second",
		nicoHas and firstHeld == "" and fennWord and Nb.ns.Records.Unsure(Gh.guid, 1) == Canon(Fo) and Nb.ns.Bounty.Get(gId) == nil,
		("%s %s %s %s"):format(tostring(nicoHas), tostring(firstHeld), tostring(fennWord), tostring(Nb.ns.Records.Unsure(Gh.guid, 1))))

	-- The word before a page, read: the seqs of the page it names, nothing
	-- outside it; one that does not read vouches for nothing; one from a
	-- member that was not asked for that page is not heard.
	do
		local key = Tail(Gh.guid) .. ":1"
		local inFlight = Na.ns.Sync.State().requests
		inFlight[key] = { tail = Tail(Gh.guid), page = 1, holder = Fo.name, sentAt = Mock.Server(), deadline = Mock.Server() + 45 }
		local function Word(from, body)
			Na.fire("CHAT_MSG_ADDON", "KBS", ("U^%s^1^%s"):format(Tail(Gh.guid), body), "WHISPER", from.name)
			return inFlight[key] and inFlight[key].vouch
		end
		local named = Word(Fo, "3-5,9,199-250")
		local read = named ~= nil and named[3] and named[4] and named[5] and named[9] and named[199] and named[200]
			and not named[2] and not named[6] and not named[201]
		local bad = Na.counter("sync.vouchBad")
		local unread = Word(Fo, "4-x") == nil and Word(Fo, "9-3") == nil and Na.counter("sync.vouchBad") == bad + 2
		local whole = Word(Fo, "")
		local everything = whole ~= nil and next(whole) == nil
		local unexpected = Na.counter("sync.vouchUnexpected")
		local fromAbel = Word(Ab, "1")
		local notHeard = Na.counter("sync.vouchUnexpected") == unexpected + 1 and fromAbel ~= nil and next(fromAbel) == nil
		inFlight[key] = nil
		check("the word before a page names seqs of that page only; one that does not read vouches for nothing; one from a member not asked"
			.. " is not heard", read and unread and everything and notHeard, ("%s %s %s %s"):format(tostring(read), tostring(unread),
			tostring(everything), tostring(notHeard)))
	end

	-- What a holder says it does not vouch for: lines held on a relayer's
	-- word or above their author's head, as ranges, page by page; nothing
	-- of its own journal, nor of a journal it holds sure. A first word goes
	-- to the lines it names, not their neighbours.
	do
		local Rn, Sn = Ab.ns.Records, Ab.ns.Sync
		local madeUp = Guid(799)
		local tail = Tail(madeUp)
		Rn.Author(madeUp)
		Rn.MarkUnsure(madeUp, { 3, 4, 5, 9 }, "x")
		local held = Ab.db().authors[madeUp]
		held.provisional = { [12] = true, [250] = true }
		local ranges = Sn.Unvouched(tail, 1) == "3-5,9,12" and Sn.Unvouched(tail, 2) == "250" and Sn.Unvouched(tail, 3) == ""
		local abelOwn = Ab.db().authors[Ab.guid]
		local abelProvisional = abelOwn.provisional
		abelOwn.provisional = { [2] = true }
		local own = Sn.Unvouched(Tail(Ab.guid), 1) == "" and Fo.ns.Sync.Unvouched(Tail(Gh.guid), 1) == ""
		abelOwn.provisional = abelProvisional
		Rn.MarkUnsure(madeUp, { 20, 21, 22 }, "")
		Rn.FirstWord(madeUp, { 21 }, "y")
		local first = Rn.Unsure(madeUp, 20) == "" and Rn.Unsure(madeUp, 21) == "y" and Rn.Unsure(madeUp, 22) == ""
		Ab.db().authors[madeUp] = nil
		check("a holder names the lines it does not vouch for, as ranges, page by page: held on a word or above their author's head; none of"
			.. " its own journal or of one it holds sure; a first word goes to the lines given, not their neighbours", ranges and own and first,
			("%s %s %s"):format(tostring(ranges), tostring(own), tostring(first)))
	end

	local errors = 0
	for _, client in ipairs(Online()) do
		errors = errors + #client.db().errors
		if not pcall(Serialize, client.db()) then errors = errors + 1 end
	end
	check("this guild saved cleanly, with no error", errors == 0)
	for _, client in ipairs(Online()) do client.logout() end
end
Vouching()
end

--------------------------------------------------------------------------------
section("Players on an older addon, under the main they chose (1.0.12)")
--------------------------------------------------------------------------------

-- The list of the players on an older addon was one line per player
-- already (characters grouped by player key), but it named each under its
-- alias, else under its character with the most kills ever: an alt, for a
-- player who had chosen another main, so it read as one line per
-- character. Since 1.0.12 it names the main the player chose, read as the
-- players ranking reads it (the character that stated its profile last
-- says which), when that main is one of its characters on the list; else
-- as before.
do
local function OutdatedMains()
	local guild = "Fern Hollow"
	local function Member(number, name, class, tag, version)
		local client = NewClient({ name = name, guid = Guid(number), class = class, guild = guild, lifetime = 10, rank = 3, battleTag = tag })
		client.version = version
		return client
	end
	local Xr = Member(801, "Xara Wynd", "MAGE", "Xara#8101", "0.1.19")           -- reads the list
	local Pa = Member(802, "Pellam Rook", "ROGUE", "Pell#8102", "0.1.16")        -- an alt, with the most kills
	local Pb = Member(803, "Pellara Rook", "PRIEST", "Pell#8102", "0.1.16")      -- the main its player chose
	local Qs = Member(804, "Quinn Sorrel", "HUNTER", "Quinn#8104", "0.1.16")     -- names another player's character
	local Rd = Member(805, "Rafe Dunmore", "WARRIOR", "Rafe#8105", "0.1.16")     -- an alias, no main
	local cast = { Xr, Pa, Pb, Qs, Rd }
	local roster = Mock.GuildRoster()
	for _, client in ipairs(cast) do roster[#roster + 1] = { guid = client.guid, rank = 3 } end
	Mock.SetGuildRoster(roster)
	local function Kill(client)
		client.state.lifetime = client.state.lifetime + 1
		client.db().characters[client.guid].lifeHK = client.state.lifetime
		client.ns.Records.AppendOwn({ type = "K", t = Mock.Server(), bucket = "w", how = "kb", vtail = client.ns.Util.Tail(Guid(850)),
			vname = "Grath Ironjaw", vclass = "WARRIOR", vrace = "Orc", vlevel = 60, mapID = 1424, x = 0.45, y = 0.62,
			guild = guild, lifeHK = client.state.lifetime })
	end
	local function ListedNow()
		Xr.ns.Identity.UpdateRoster(true)
		local byName, pell = {}, 0
		for _, player in ipairs(Xr.ns.Sync.Outdated().players) do
			byName[player.name] = player
			if player.name == Pa.name or player.name == Pb.name or player.name == "Pellou" then pell = pell + 1 end
		end
		return byName, pell
	end
	local function Ever(client) return Xr.ns.Stats.Character(client.guid, "all", "all").kills end

	-- One account plays one character at a time: Pellara names itself the
	-- main, then Pellam, on the same account, says so too and takes an
	-- alias; Pellam has the kills.
	Xr.login()
	advance(30)
	Pb.login()
	advance(30)
	Pb.ns.Identity.SetMain(Pb.guid)
	advance(5)
	Pb.logout()
	advance(5)
	Pa.login()
	advance(30)
	Pa.ns.Identity.SetMain(Pb.guid)
	Pa.ns.Identity.SetAlias("Pellou")
	Kill(Pa)
	Kill(Pa)
	advance(5)
	Qs.login()
	advance(30)
	Qs.ns.Identity.SetMain(Pa.guid)
	Rd.login()
	advance(30)
	Rd.ns.Identity.SetAlias("Rafale")
	advance(5)
	local rows, pell = ListedNow()
	local pellRow = rows[Pb.name]
	check("a player on an older addon is one line, under the main it chose, before its alias and its character with the most kills",
		pell == 1 and pellRow ~= nil and pellRow.version == "0.1.16" and Ever(Pa) > Ever(Pb)
		and Xr.db().authors[Pa.guid].profile.main == Pa.ns.Util.Tail(Pb.guid),
		("%d %s %d/%d"):format(pell, tostring(pellRow and pellRow.name), Ever(Pa), Ever(Pb)))
	check("a main that is another player's character is not taken: that player shows under its own name, as before",
		rows[Qs.name] ~= nil and Xr.db().authors[Qs.guid].profile.main == Qs.ns.Util.Tail(Pa.guid))
	check("with no main, the alias, as before", rows.Rafale ~= nil and rows[Rd.name] == nil)

	-- The main is the last word of the player's characters: Pellara, back
	-- on the account later, names Pellam.
	Pa.logout()
	advance(5)
	Pb.login()
	advance(30)
	Pb.ns.Identity.SetMain(Pa.guid)
	advance(5)
	rows, pell = ListedNow()
	check("the main a player's characters named last is the one shown", pell == 1 and rows[Pa.name] ~= nil, pell)

	-- Pellam leaves the guild: the main named is no longer one of the
	-- player's characters, and the name goes back to the rule before.
	for index = #roster, 1, -1 do
		if roster[index].guid == Pa.guid then table.remove(roster, index) end
	end
	Mock.SetGuildRoster(roster)
	RefreshRosters()
	rows, pell = ListedNow()
	check("a main gone from the guild is not shown: the name goes back to the rule before", pell == 1 and rows[Pb.name] ~= nil
		and rows[Pa.name] == nil, pell)

	local errors = 0
	for _, client in ipairs(cast) do
		if client.online then
			errors = errors + #client.db().errors
			if not pcall(Serialize, client.db()) then errors = errors + 1 end
		end
	end
	check("this guild saved cleanly, with no error", errors == 0)
	for _, client in ipairs(cast) do
		if client.online then client.logout() end
	end
end
OutdatedMains()
end

--------------------------------------------------------------------------------
section("Sync: a journal's lines held unsure, past the cap (1.0.12)")
--------------------------------------------------------------------------------

-- A journal keeps its lines held unsure as ranges, at most
-- Records.MAX_UNSURE_RANGES (2000). Past it the oldest ranges went, and
-- their lines turned sure: a journal made up with a gap between each line,
-- or a holder vouching for every other line, could push a bounty line out
-- of the list (found on 06/12/2026). Since then the closest ranges join,
-- the lines between them included, on nobody's word: lines held sure there
-- wait again, never the reverse.
do
local function UnsureCap()
	local guild = "Briar Gate"
	local function Member(number, name, class, tag)
		return NewClient({ name = name, guid = Guid(number), class = class, guild = guild, lifetime = 10, rank = 3, battleTag = tag })
	end
	local Gx = Member(911, "Gisla Moor", "PALADIN", "Gisla#9111")    -- never runs the addon
	local Fx = Member(912, "Faris Venn", "ROGUE", "Faris#9112")      -- makes up her journal
	local Rx = Member(913, "Rina Holt", "MAGE", "Rina#9113")         -- reads it
	local cast = { Gx, Fx, Rx }
	local roster = Mock.GuildRoster()
	for _, client in ipairs(cast) do roster[#roster + 1] = { guid = client.guid, rank = 3 } end
	Mock.SetGuildRoster(roster)
	Fx.login()
	Rx.login()
	advance(60)
	local TailOf = Fx.ns.Util.Tail
	local Rn = Rx.ns.Records
	local cap = Rn.MAX_UNSURE_RANGES

	-- With the real cap: a bounty line on a forger's word, then 2000 lines
	-- with a gap between each, every one a range of its own.
	do
		local filler = Guid(898)
		Rn.Author(filler)
		local seqs = {}
		for seq = 3, 4001, 2 do seqs[#seqs + 1] = seq end
		Rn.MarkUnsure(filler, { 1 }, "forger")
		Rn.MarkUnsure(filler, seqs, "")
		local allWait = Rn.Unsure(filler, 1) == ""
		for _, seq in ipairs(seqs) do
			if Rn.Unsure(filler, seq) == nil then allWait = false end
		end
		local kept = #Rx.db().authors[filler].unsure
		Rx.db().authors[filler] = nil
		check("past the cap no line held unsure turns sure: the closest ranges join, on nobody's word", allWait and kept <= (cap or 2000),
			("%s %d"):format(tostring(allWait), kept))
	end

	-- Which ranges join: the closest first, the line between them waits
	-- too, the others keep their first word, lines far from them stay sure.
	do
		Rn.MAX_UNSURE_RANGES = 3
		local near = Guid(897)
		Rn.Author(near)
		Rn.MarkUnsure(near, { 1 }, "a")
		Rn.MarkUnsure(near, { 10 }, "b")
		Rn.MarkUnsure(near, { 12 }, "c")
		local atCap = #Rx.db().authors[near].unsure == 3 and Rn.Unsure(near, 10) == "b" and Rn.Unsure(near, 11) == nil
		Rn.MarkUnsure(near, { 100 }, "d")
		local joined = #Rx.db().authors[near].unsure == 3 and Rn.Unsure(near, 1) == "a" and Rn.Unsure(near, 10) == ""
			and Rn.Unsure(near, 11) == "" and Rn.Unsure(near, 12) == "" and Rn.Unsure(near, 100) == "d" and Rn.Unsure(near, 50) == nil
		Rn.MakeSure(near, 11, 11)
		local alone = Rn.Unsure(near, 11) == nil and Rn.Unsure(near, 10) == "" and Rn.Unsure(near, 12) == ""
		Rn.MAX_UNSURE_RANGES = cap
		Rx.db().authors[near] = nil
		check("the closest ranges join first, the line between them waits too, the others keep their first word, lines far away stay"
			.. " sure; a line made sure comes out of a joined range alone", atCap and joined and alone,
			("%s %s %s"):format(tostring(atCap), tostring(joined), tostring(alone)))
	end

	-- Through a page: Faris makes up a journal for Gisla, a bounty then
	-- twelve deaths, and says it does not vouch for one line in two. Rina,
	-- with a cap of 4, holds every line on a word, the bounty's waiting.
	local target = Guid(961)
	Mock.AddPlayer(target, { name = "Brakk Venom", class = "WARRIOR", race = "Orc", faction = "Horde" })
	local Rf = Fx.ns.Records
	local stamp = Mock.Server()
	local lines = { [1] = Rf.Encode({ type = "O", seq = 1, t = stamp - 120, lifeHK = 10, ttail = TailOf(target), tname = "Brakk Venom",
		tclass = "WARRIOR", trace = "Orc", tlevel = 60, copper = 8 * 10000, days = 7, mode = "1" }) }
	for seq = 2, 13 do
		lines[seq] = Rf.Encode({ type = "D", seq = seq, t = stamp - 100 + seq, bucket = "w", kkind = "p", spell = "Frappe mortelle",
			lifeHK = 10 })
	end
	Fx.db().authors[Gx.guid] = { head = 13, count = 13, log = lines, pages = {}, missing = {} }
	Rf.Rescope()
	Fx.ns.Fire("JournalChanged", Gx.guid)
	local gId = Fx.ns.Bounty.IdOf(TailOf(Gx.guid), 1)
	local unvouched = Fx.ns.Sync.Unvouched
	Fx.ns.Sync.Unvouched = function(tail, page)
		if tail == TailOf(Gx.guid) then return "3,5,7,9,11,13" end
		return unvouched(tail, page)
	end
	Rn.MAX_UNSURE_RANGES = 4
	Fx.ns.Sync.SendRaw(("A^%s=13/13"):format(TailOf(Gx.guid)), "GUILD")
	local got = Mock.advanceUntil(function()
		local held = Rx.db().authors[Gx.guid]
		return held ~= nil and held.log[13] ~= nil
	end, 300)
	advance(5)
	local heldJournal = Rx.db().authors[Gx.guid]
	local ranges = heldJournal and heldJournal.unsure and #heldJournal.unsure or 0
	local allWait = got
	for seq = 1, 13 do
		if Rn.Unsure(Gx.guid, seq) == nil then allWait = false end
	end
	local bountyHidden = Rx.ns.Bounty.Get(gId) == nil
	Rn.MAX_UNSURE_RANGES = cap
	Fx.ns.Sync.Unvouched = unvouched
	-- The control: the same lines made sure, the bounty shows.
	Rn.MakeSure(Gx.guid, 1, 13)
	Rx.ns.Fire("SureChanged", Gx.guid)
	advance(2)
	local shows = Rx.ns.Bounty.Get(gId) ~= nil
	check("through a page: lines vouched for one in two, past the cap, all still wait and the bounty stays hidden (made sure, it shows)",
		got and ranges <= 4 and allWait and bountyHidden and shows, ("%s %d %s %s %s"):format(tostring(got), ranges, tostring(allWait),
		tostring(bountyHidden), tostring(shows)))

	local errors = 0
	for _, client in ipairs(cast) do
		if client.online then
			errors = errors + #client.db().errors
			if not pcall(Serialize, client.db()) then errors = errors + 1 end
		end
	end
	check("this guild saved cleanly, with no error", errors == 0)
	for _, client in ipairs(cast) do
		if client.online then client.logout() end
	end
end
UnsureCap()
end

--------------------------------------------------------------------------------
section("Kill feed: the tab made ready at login (1.0.13)")
--------------------------------------------------------------------------------

-- Since 1.0.13 the feed is on by default for every player, and a character
-- whose feed is on, in its tab, with no such tab gets one, once: 25 s after
-- login, when a look 10 s later still finds no window of its name, the
-- addon writes the tab in the character's saved chat setup through the
-- client's own setters, and the client builds it at the next load. No chat
-- window is opened, closed or selected, and nothing reloads.
do
local function TabMadeReady()
	local guild = "Ember Watch"
	-- Logged out by the end of the section, so its own check of errors.
	local cast = {}
	local function Member(number, name, class, settings)
		local saved = { settings = { look = "classic" } }
		for key, value in pairs(settings or {}) do saved.settings[key] = value end
		local client = NewClient({ name = name, guid = Guid(number), class = class, guild = guild, lifetime = 10, rank = 3, saved = saved,
			tabAtLogin = true })
		cast[#cast + 1] = client
		return client
	end
	local function Lines(client)
		local L = client.ns.L
		return {
			ready = L.KILLFEED_READY:format(L.KILLFEED_TAB),
			howTo = L.KILLFEED_MAKE_TAB:format(L.KILLFEED_TAB, L.OPTIONS_KILLFEED_CREATE:format(L.KILLFEED_TAB), "General",
				"New Window", L.KILLFEED_TAB),
			noWindow = L.KILLFEED_NO_WINDOW:format(L.KILLFEED_TAB),
			cannot = L.KILLFEED_CANNOT_CREATE:format(L.KILLFEED_TAB),
			closed = L.KILLFEED_CLOSED,
		}
	end
	-- The windows a client's chat setup holds under the feed's name, built
	-- or not: the lowest, its index, and how many.
	local function Named(client)
		local first, index, total = nil, nil, 0
		for at, entry in pairs(client.windows) do
			if entry.name == client.ns.L.KILLFEED_TAB then
				total = total + 1
				if not index or at < index then first, index = entry, at end
			end
		end
		return first, index, total
	end
	local function Writes(client) return client.setupWrites and #client.setupWrites or 0 end
	-- The game runs the board's OnShow as it opens; each login builds the
	-- board anew, on its first opening.
	local function OpenBoard(client)
		if not client.env.KilledBySavagesFrame then client.slash("") end
		local board = client.env.KilledBySavagesFrame
		board.scripts.OnShow(board)
	end
	local function Mine(client) return client.db().characters[client.guid] or {} end
	local function Relogin(client, wait)
		client.logout()
		client.login()
		advance(wait or 40)
	end

	-- A player of another guild who never chose: the feed on, the tab made
	-- ready at the second look, nothing else touched.
	local Ra = Member(921, "Rafe Corrin", "MAGE")
	-- Window 4 not in use, its saved setup still receiving a group and a channel.
	Ra.windows[4] = { name = "", lines = {}, groups = { "SAY" }, channels = { "General" } }
	Ra.login()
	local said = Lines(Ra)
	advance(24)
	local early = Writes(Ra)
	check("1.0.13: a player of any guild who never chose has the feed on by default, in its tab", Ra.db().settings.killfeed == true
		and Ra.db().settings.killfeedTab == true and Ra.db().settings.killfeedDefaulted == true and early == 0)
	advance(9)
	local between = Writes(Ra)
	advance(4)
	local made, index, many = Named(Ra)
	local frame = index and Ra.env["ChatFrame" .. index]
	check("no tab: at the second look the tab is written in the saved chat setup, named, docked after the last tab, shown, receiving no chat channel",
		between == 0 and many == 1 and index == 4 and made.shown == true and made.docked == 4 and #(made.groups or {}) == 0
		and #(made.channels or {}) == 0 and made.alpha == 0.25 and type(made.color) == "table"
		and type(Mine(Ra).feedTabPrepared) == "number" and Mine(Ra).feedTabPending == true
		and Ra.counter("killfeed.tabReady") == 1, ("%d %s %s"):format(many, tostring(index), tostring(made and made.docked)))
	check("its frame waits for the next load, and no chat window was opened, closed or selected, nothing reloaded",
		made ~= nil and made.setupOnly == true and frame ~= nil and frame:IsShown() == false and frame.isDocked == nil
		and FeedWindow(Ra) == nil and (Ra.addonChatWrites or 0) == 0 and (Ra.reloadAsked or 0) == 0 and Ra.chatMarked ~= true)
	check("one line says so, and the how-to is not said", CountSince(Ra, 0, said.ready) == 1 and CountSince(Ra, 0, said.howTo) == 0,
		CountSince(Ra, 0, said.ready))
	local since = #Ra.chat
	-- A line of the feed (a bounty's, which takes the same way as a kill's).
	Ra.ns.Killfeed.Say("Zaljin Darkspear, a line of the feed")
	OpenBoard(Ra)
	check("this session a line finds no tab: not shown, not sent to the hidden frame; the board recalls when the tab shows",
		CountSince(Ra, since, "Zaljin Darkspear") == 0 and made ~= nil and #made.lines == 0 and CountSince(Ra, since, said.ready) == 1
		and CountSince(Ra, since, said.howTo) == 0 and Ra.ns.Killfeed.NeedsTab() == true)
	local writes = Writes(Ra)
	Relogin(Ra)
	made = FeedWindow(Ra)
	check("at the next load the client builds the tab from its setup: the trail says it came, the tab is the feed's",
		made ~= nil and select(2, Named(Ra)) == index and Ra.counter("killfeed.readyTabCame") == 1 and Mine(Ra).feedTabPending == nil
		and Mine(Ra).feedTabUsed == true and Ra.ns.Killfeed.NeedsTab() == false and Writes(Ra) == writes)
	Ra.ns.Killfeed.Say("Zaljin Darkspear, a line of the feed")
	check("the lines land in it", made ~= nil and #made.lines == 1 and made.lines[1]:find("Zaljin Darkspear", 1, true) ~= nil,
		made and made.lines[1])
	-- Closed by the player: the feed goes off, as for a tab made by hand,
	-- and the default does not turn it back on.
	since = #Ra.chat
	Ra.asPlayer(Ra.env.FCF_Close, made.frame)
	Relogin(Ra, 30)
	Relogin(Ra)
	check("the tab made ready, closed by the player: the feed off, said once, not turned back on, no tab made ready again",
		Ra.db().settings.killfeed == false and CountSince(Ra, since, said.closed) == 1 and Writes(Ra) == writes
		and Ra.counter("killfeed.tabReady") == 1 and FeedWindow(Ra) == nil)
	Ra.logout()

	-- Its tab already there: nothing written, nothing said.
	local Ti = Member(922, "Tilda Brannock", "PRIEST")
	Ti.login()
	advance(5)
	Ti.asPlayer(Ti.env.FCF_OpenNewWindow, Ti.ns.L.KILLFEED_TAB, true)
	advance(40)
	check("with its tab there nothing is written and nothing said", Writes(Ti) == 0 and Mine(Ti).feedTabPrepared == nil
		and CountSince(Ti, 0, said.ready) == 0 and CountSince(Ti, 0, said.howTo) == 0 and select(3, Named(Ti)) == 1)
	Ti.logout()

	-- Made by the player between the two looks.
	local Bo = Member(923, "Bors Wendell", "WARRIOR")
	Bo.login()
	advance(28)
	Bo.asPlayer(Bo.env.FCF_OpenNewWindow, Bo.ns.L.KILLFEED_TAB, true)
	advance(12)
	check("a tab made by the player between the two looks: nothing written, the attempt not spent", Writes(Bo) == 0
		and Mine(Bo).feedTabPrepared == nil and select(3, Named(Bo)) == 1)
	Bo.logout()

	-- In combat, in an instance, under the chat lockdown: nothing this
	-- session, the reminder instead; made ready at a later login.
	local function Restricted(number, name, class, set, unset, label, at)
		local client = Member(number, name, class)
		client.login()
		if at then advance(at) end
		set(client.state)
		advance(at and 40 - at or 40)
		local held = Writes(client) == 0 and Mine(client).feedTabPrepared == nil and CountSince(client, 0, said.howTo) == 1
			and CountSince(client, 0, said.ready) == 0
		unset(client.state)
		Relogin(client)
		check(label, held and select(3, Named(client)) == 1 and client.counter("killfeed.tabReady") == 1,
			("%s %d"):format(tostring(held), select(3, Named(client))))
		client.logout()
	end
	Restricted(924, "Cora Vell", "ROGUE", function(st) st.combat = true end, function(st) st.combat = false end,
		"in combat at login: nothing written, the reminder; made ready at the next login")
	Restricted(925, "Corin Vell", "HUNTER", function(st) st.combat = true end, function(st) st.combat = false end,
		"in combat at the second look only: nothing written, the reminder; made ready at the next login", 30)
	Restricted(926, "Iona Marsh", "DRUID", function(st) st.bucket = "instance" end, function(st) st.bucket = "world" end,
		"in an instance: nothing written, the reminder; made ready at the next login")
	Restricted(927, "Lukas Fenn", "PALADIN", function(st) st.chatLocked = true end, function(st) st.chatLocked = false end,
		"under the chat lockdown: nothing written, the reminder; made ready at the next login")

	-- Every chat window in use: said, the attempt spent, no second one.
	local Fu = Member(928, "Fulk Arden", "WARLOCK")
	Fu.login()
	advance(5)
	local others = {}
	for number = 4, 10 do others[#others + 1] = Fu.asPlayer(Fu.env.FCF_OpenNewWindow, "Other " .. number, true) end
	advance(40)
	local spent = Writes(Fu) == 0 and CountSince(Fu, 0, said.noWindow) == 1 and type(Mine(Fu).feedTabPrepared) == "number"
		and Fu.counter("killfeed.readyNoWindow") == 1
	Fu.asPlayer(Fu.env.FCF_Close, others[1])
	since = #Fu.chat
	Relogin(Fu)
	check("every chat window in use: said, nothing written, the attempt spent; one free at the next login, no second try, the reminder",
		spent and Writes(Fu) == 0 and Fu.counter("killfeed.readyNoWindow") == 1 and CountSince(Fu, since, said.howTo) == 1
		and CountSince(Fu, since, said.noWindow) == 0)
	Fu.logout()

	-- A setter refusing: said, counted, the attempt spent; the next login
	-- says the tab did not come, and tries nothing more.
	local Br = Member(929, "Bran Tolly", "MAGE")
	Br.chatSetupBroken = "SetChatWindowDocked"
	Br.login()
	advance(40)
	local failed = Br.counter("killfeed.readyFailed") == 1 and CountSince(Br, 0, said.cannot) == 1
		and type(Mine(Br).feedTabPrepared) == "number" and CountSince(Br, 0, said.ready) == 0
	since = #Br.chat
	OpenBoard(Br)
	local recalled = CountSince(Br, since, said.howTo) == 1
	Br.chatSetupBroken = nil
	writes = Writes(Br)
	since = #Br.chat
	Relogin(Br)
	check("a setter refusing: said and counted, the board gives the how-to; at the next login the trail says no tab came, no second try",
		failed and recalled and Br.counter("killfeed.readyTabMissing") == 1 and Writes(Br) == writes
		and Br.counter("killfeed.readyFailed") == 1 and CountSince(Br, since, said.howTo) == 1, ("%s %s"):format(tostring(failed), tostring(recalled)))
	-- The Options button then: the half-written setup is taken back and the
	-- tab opened as before, one tab only.
	Br.ns.Killfeed.CreateTab()
	Relogin(Br, 30)
	check("the Options button after that: one tab of its name, built", FeedWindow(Br) ~= nil and select(3, Named(Br)) == 1
		and (Br.reloadAsked or 0) == 1)
	Br.logout()

	-- Stopped after the dock position, before shown; a lower window freed by
	-- the player; then the Options button: the half-written setup is taken
	-- back, so the next load builds one tab, the one the button opened.
	local Bw = Member(945, "Bryce Wold", "ROGUE")
	Bw.login()
	advance(5)
	local lower = Bw.asPlayer(Bw.env.FCF_OpenNewWindow, "Other", true)
	Bw.chatSetupBroken = "SetChatWindowShown"
	advance(40)
	local halfWay, at = Named(Bw)
	local stopped = halfWay ~= nil and at == 5 and halfWay.docked ~= nil and halfWay.shown ~= true and Bw.counter("killfeed.readyFailed") == 1
	Bw.chatSetupBroken = nil
	Bw.asPlayer(Bw.env.FCF_Close, lower)
	Bw.ns.Killfeed.CreateTab()
	Relogin(Bw, 30)
	local built = 0
	for _, entry in pairs(Bw.windows) do
		if entry.name == Bw.ns.L.KILLFEED_TAB and (entry.shown or entry.docked) then built = built + 1 end
	end
	check("stopped half-way, a lower window freed, then the Options button: one tab of its name at the next load",
		stopped and built == 1 and FeedWindow(Bw) ~= nil and (Bw.reloadAsked or 0) == 1, ("%s %d"):format(tostring(stopped), built))
	Bw.logout()

	-- The Options button in the session the tab was made ready: the reload
	-- alone, no chat window opened.
	local Bu = Member(930, "Bea Lorne", "PRIEST")
	Bu.login()
	advance(40)
	local ready = select(3, Named(Bu)) == 1
	local ok = Bu.ns.Killfeed.CreateTab()
	check("the Options button after the tab was made ready: the interface reloads, no chat window opened, no second tab",
		ready and ok == true and (Bu.reloadAsked or 0) == 1 and (Bu.addonChatWrites or 0) == 0 and select(3, Named(Bu)) == 1
		and Bu.counter("killfeed.readyReloaded") == 1)
	Relogin(Bu, 30)
	check("after that reload the tab is there, built", FeedWindow(Bu) ~= nil and select(3, Named(Bu)) == 1)
	Bu.logout()

	-- Unticked, or sent to the main chat, in the session the tab was made
	-- ready: its setup taken back, no tab at the next load.
	local Un = Member(931, "Una Halloway", "ROGUE")
	Un.login()
	advance(40)
	made = Named(Un)
	Tick(Un, false)
	local taken = made ~= nil and made.shown == false and made.docked == nil and Un.db().settings.killfeedChosen == true
		and Un.counter("killfeed.readyTakenBack") == 1
	writes = Writes(Un)
	Relogin(Un)
	check("unticked in the session it was made ready: its setup taken back, no tab at the next load, nothing written again",
		taken and FeedWindow(Un) == nil and Un.db().settings.killfeed == false and Writes(Un) == writes, tostring(taken))
	Un.logout()
	local Ma = Member(932, "Mael Dorran", "SHAMAN")
	Ma.login()
	advance(40)
	made = Named(Ma)
	Ma.ns.Killfeed.SetTab(false)
	Relogin(Ma)
	check("sent to the main chat in that session: its setup taken back, no tab at the next load", made ~= nil and made.shown == false
		and made.docked == nil and FeedWindow(Ma) == nil and Ma.db().settings.killfeedTab == false and Ma.counter("killfeed.tabReady") == 1)
	Ma.logout()

	-- A window still named after the feed, closed; a client that will not
	-- describe its chat windows: the tab is not missing beyond doubt.
	local Cl = Member(933, "Cleo Varn", "DRUID")
	Cl.login()
	advance(5)
	Cl.asPlayer(Cl.env.FCF_Close, (Cl.asPlayer(Cl.env.FCF_OpenNewWindow, Cl.ns.L.KILLFEED_TAB, true)))
	advance(40)
	check("a closed window still named after the feed: nothing written, the reminder", Writes(Cl) == 0
		and Mine(Cl).feedTabPrepared == nil and CountSince(Cl, 0, said.howTo) == 1)
	Cl.logout()
	local Ub = Member(934, "Ulric Penn", "WARRIOR")
	Ub.chatInfoBroken = true
	Ub.login()
	advance(40)
	check("chat windows that cannot be read: nothing written, the looks stop at their names", Writes(Ub) == 0
		and Mine(Ub).feedTabPrepared == nil and Ub.counter("killfeed.readyUnreadable") == 0)
	Ub.chatInfoBroken = nil
	Ub.logout()

	-- A window whose state the client keeps to itself, in its saved setup or
	-- on its frame: nothing written and nothing spent, the reminder; made
	-- ready at a later login, once it can be read.
	local function Unreadable(number, name, class, label, hide, show, planned)
		local client = Member(number, name, class)
		client.login()
		advance(5)
		local other = client.asPlayer(client.env.FCF_OpenNewWindow, "Other", true)
		hide(client, other)
		advance(40)
		local held = Writes(client) == 0 and Mine(client).feedTabPrepared == nil and CountSince(client, 0, said.howTo) == 1
			and CountSince(client, 0, said.noWindow) == 0 and client.counter("killfeed.readyUnreadable") == planned
		show(client, other)
		Relogin(client)
		local _, where, total = Named(client)
		check(label, held and total == 1 and where == 5 and client.counter("killfeed.tabReady") == 1, tostring(held))
		client.logout()
	end
	Unreadable(946, "Orla Swift", "MAGE", "a window shown or not, the client will not say: nothing written, nothing spent; made ready at a later login",
		function(client) client.chatInfoSecret = "shown" end, function(client) client.chatInfoSecret = nil end, 1)
	Unreadable(947, "Oswin Pell", "PRIEST", "a frame docked or not, the client will not say: nothing written, nothing spent; made ready at a later login",
		function(client) client.windows[4].frameDocked = SECRET end, function(client) client.windows[4].frameDocked = nil end, 1)
	Unreadable(949, "Odile Brann", "DRUID", "a window's name kept secret: not missing beyond doubt, nothing written; made ready at a later login",
		function(client) client.chatInfoSecret = "name" end, function(client) client.chatInfoSecret = nil end, 0)

	-- One of the client's setters missing: nothing written, nothing spent.
	local Sm = Member(950, "Sabine Moor", "HUNTER")
	Sm.login()
	Sm.env.SetChatWindowShown = nil
	advance(40)
	local missing = Writes(Sm) == 0 and Mine(Sm).feedTabPrepared == nil and CountSince(Sm, 0, said.howTo) == 1
	Relogin(Sm)
	check("a setter missing from the client: nothing written, nothing spent, the reminder; made ready once it is there",
		missing and select(3, Named(Sm)) == 1 and Sm.counter("killfeed.tabReady") == 1, tostring(missing))
	Sm.logout()

	-- The client sets its chat windows up again and again: the looks wait a
	-- minute at most, then the reminder, nothing written.
	local Fl = Member(951, "Flint Rowe", "ROGUE")
	Fl.login()
	for _ = 1, 30 do
		advance(5)
		Fl.fire("UPDATE_CHAT_WINDOWS")
	end
	check("chat windows set up again and again: the looks give up after a minute, the reminder, nothing written, nothing spent",
		Writes(Fl) == 0 and Mine(Fl).feedTabPrepared == nil and CountSince(Fl, 0, said.howTo) == 1)
	Fl.logout()

	-- A window the player uses, its saved setup behind its frame: the frame
	-- says it is taken.
	local St = Member(948, "Stellan Moor", "WARRIOR")
	St.login()
	advance(5)
	St.asPlayer(St.env.FCF_OpenNewWindow, "Other", true)
	St.chatInfoStale = true
	advance(40)
	St.chatInfoStale = nil
	index = select(2, Named(St))
	check("a window in use whose saved setup lags behind its frame is not taken: the next one is", index == 5
		and St.windows[4].name == "Other" and St.windows[4].shown == true, tostring(index))
	St.logout()

	-- The client sets its chat windows up again shortly before the first
	-- look: the looks wait for it to be done, then the tab is made ready.
	local Se = Member(935, "Seren Aldous", "MAGE")
	Se.login()
	advance(20)
	Se.fire("UPDATE_CHAT_WINDOWS")
	advance(20)
	local waited = Writes(Se) == 0
	advance(8)
	check("chat windows set up again just before: the looks wait, then the tab is made ready", waited and select(3, Named(Se)) == 1)
	Se.logout()

	-- The client's own windows are never written, even one closed; the
	-- dock position is never the General tab's.
	local Vo = Member(936, "Vala Crest", "PALADIN")
	Vo.voiceClosed = true
	Vo.login()
	advance(40)
	made, index = Named(Vo)
	check("the voice window closed: the tab goes to the first window past the client's own", index == 4 and made.docked == 3
		and Vo.counter("killfeed.readyFailed") == 0, tostring(index))
	Vo.logout()
	local Nd = Member(937, "Noll Darby", "HUNTER")
	Nd.chatInfoUndocked = true
	Nd.login()
	advance(40)
	made, index = Named(Nd)
	check("no window says a dock position: the tab takes the second, never the General tab's", index == 4 and made.docked == 2,
		tostring(made and made.docked))
	Nd.logout()

	-- A tab the lines went to, missing at login: while it is in doubt
	-- nothing is made ready; at a later login, once it is gone, it is.
	local Do = Member(938, "Dora Quill", "SHAMAN")
	Do.login()
	advance(5)
	Do.asPlayer(Do.env.FCF_OpenNewWindow, Do.ns.L.KILLFEED_TAB, true)
	Do.ns.Killfeed.Say("a line of the feed")
	made = FeedWindow(Do)
	Do.logout()
	made.name = "Renamed"
	Do.login()
	advance(40)
	local inDoubt = Writes(Do) == 0 and Mine(Do).feedTabPrepared == nil
	advance(60)
	Relogin(Do)
	check("a tab the lines went to, renamed: nothing made ready while in doubt; at the next login a new one is",
		inDoubt and Do.counter("killfeed.tabGone") == 1 and Do.counter("killfeed.tabReady") == 1 and select(3, Named(Do)) == 1,
		tostring(inDoubt))
	Do.logout()

	-- Two characters of one account: each gets its own, once.
	local Ac1 = Member(939, "Ansel Varro", "WARRIOR")
	Ac1.login()
	advance(40)
	Ac1.logout()
	local Ac2 = NewClient({ name = "Anwen Varro", guid = Guid(940), class = "PRIEST", guild = guild, lifetime = 10, rank = 3,
		saved = Mock.Roundtrip(Ac1.saved), tabAtLogin = true })
	cast[#cast + 1] = Ac2
	Ac2.login()
	advance(40)
	check("two characters of one account: each gets its own tab made ready, once", select(3, Named(Ac1)) == 1
		and select(3, Named(Ac2)) == 1 and type(Mine(Ac2).feedTabPrepared) == "number"
		and type(Ac2.db().characters[Ac1.guid].feedTabPrepared) == "number" and Ac2.counter("killfeed.tabReady") == 2)
	Ac2.logout()

	-- The default turns the feed on once, for players who never chose.
	local function Default(number, name, settings)
		local client = Member(number, name, "MAGE", settings)
		client.login()
		advance(40)
		local result = { on = client.db().settings.killfeed, tab = client.db().settings.killfeedTab, writes = Writes(client) }
		client.logout()
		return result
	end
	local never = Default(941, "Nell Abbot", { killfeed = false })
	local chose = Default(942, "Ned Abbot", { killfeed = false, killfeedChosen = true })
	local closed = Default(943, "Nia Abbot", { killfeed = false, killfeedDefaulted = true })
	local main = Default(944, "Noe Abbot", { killfeed = true, killfeedTab = false, killfeedChosen = true })
	check("the default: on for a player who never chose, kept off when unticked or when its tab was closed, the main chat kept",
		never.on == true and never.writes > 0 and chose.on == false and chose.writes == 0 and closed.on == false
		and closed.writes == 0 and main.on == true and main.tab == false and main.writes == 0,
		("%s %s %s %s"):format(tostring(never.on), tostring(chose.on), tostring(closed.on), tostring(main.tab)))

	local faulty, first = 0, nil
	for _, client in ipairs(cast) do
		local errors = client.db().errors or {}
		if #errors > 0 then
			faulty = faulty + 1
			first = first or (tostring(errors[1].where) .. ": " .. tostring(errors[1].message))
		end
	end
	check("no error recorded on any of these characters", #cast > 20 and faulty == 0, first)
end
TabMadeReady()
end

--------------------------------------------------------------------------------
section("A main by default, for the ranks to give and the boards (1.0.13)")
--------------------------------------------------------------------------------

-- Until 1.0.13 a player who named no main had none: the ranks to give
-- guessed nothing (an alt could keep the rank of mains, nothing said), and
-- the boards named the player after its character with the most kills
-- ever. Since then, named none, a main by default: among its characters
-- not at the rank of alts, one at the rank expected of a main or above,
-- else any of them; of those the first to start recording (its journal's
-- first line), those with nothing held of it after them, then by guid.
-- The ranks, the boards, the Me tab and the list of outdated addons read
-- that one answer (Stats.Mains), made again whenever what it reads
-- changes. The guild's ranks here: Warlord 0 (Vesna, who sets the rule and
-- reads), Herald 1 (Wren, an officer who reads too), Blade 2, Scout 3 the
-- rank of mains, Squire 4 the rank of alts, Prey 5 under it.
do
local function MainsByDefault()
	local guild = "Thornmere"
	local base = Mock.Server() - 2 * 24 * 3600
	local cast = {}
	local function Member(number, name, class, tag, rank)
		local client = NewClient({ name = name, guid = Guid(number), class = class, guild = guild, lifetime = 10, rank = rank,
			battleTag = tag })
		client.version = "0.1.19"
		cast[#cast + 1] = client
		return client
	end
	local Vesna = Member(1101, "Vesna Coldbrook", "PALADIN", "Vesna#7101", 0)    -- sets the rule, reads
	local VesnaAlt = Member(1102, "Vesna Thorn", "MAGE", "Vesna#7101", 5)        -- her alt, recorded first
	local Wren = Member(1103, "Wren Halloway", "PRIEST", "Wren#7103", 1)         -- an officer, reads too
	local MiraFirst = Member(1104, "Mira Ashgrove", "ROGUE", "Mira#7104", 5)     -- recorded first, at Prey
	local MiraMain = Member(1105, "Mira Dunlow", "HUNTER", "Mira#7104", 3)       -- at the rank of mains

	-- The guild's players that never log in here, as the sync leaves them
	-- with an officer: a profile, and a journal whose lines are dated by
	-- times (from base), from seq from (1 unless said); nothing held for an
	-- empty list. key: their player.
	local others = {
		-- 1. As met in the guild (12/12/2026): no main named, the first
		-- character at Prey with the most kills ever, another at the rank
		-- of mains, one more at Prey.
		{ key = "galen", number = 1111, name = "Galen Brisk", class = "WARRIOR", rank = 5, times = { 100, 110, 120, 130, 140, 150 } },
		{ key = "galen", number = 1112, name = "Galen Hart", class = "PRIEST", rank = 3, times = { 300, 310 } },
		{ key = "galen", number = 1113, name = "Galen Moss", class = "DRUID", rank = 5, times = { 500 } },
		-- 2. Nobody at the rank of mains: three at Prey, the first to
		-- record last by guid.
		{ key = "prue", number = 1116, name = "Prue Fallow", class = "MAGE", rank = 5, times = { 200 } },
		{ key = "prue", number = 1115, name = "Prue Linden", class = "ROGUE", rank = 5, times = { 400 } },
		{ key = "prue", number = 1114, name = "Prue Sallow", class = "HUNTER", rank = 5, times = { 600 } },
		-- 3. The first character at the rank of alts, another at Prey.
		{ key = "esme", number = 1117, name = "Esme Quill", class = "MAGE", rank = 4, times = { 50 } },
		{ key = "esme", number = 1118, name = "Esme Rook", class = "PALADIN", rank = 5, times = { 700 } },
		-- 4. Two at the rank of mains, the first to record last by guid.
		{ key = "soren", number = 1120, name = "Soren Wexley", class = "WARRIOR", rank = 3, times = { 150 } },
		{ key = "soren", number = 1119, name = "Soren Wick", class = "WARLOCK", rank = 3, times = { 250 } },
		-- 5. Every character at the rank of alts.
		{ key = "rhea", number = 1121, name = "Rhea Corr", class = "PRIEST", rank = 4, times = { 120 } },
		{ key = "rhea", number = 1122, name = "Rhea Dunn", class = "ROGUE", rank = 4, times = { 220 } },
		-- 6. The case of 1., its Prey named main by the character that
		-- stated its profile last (at, from base); the one before named
		-- none, the first is an older version that says nothing.
		{ key = "dara", number = 1123, name = "Dara Brisk", class = "WARRIOR", rank = 5, times = { 100, 110, 120 }, main = 1123, at = 30 },
		{ key = "dara", number = 1124, name = "Dara Hart", class = "PRIEST", rank = 3, times = { 300 }, main = false, at = 20 },
		{ key = "dara", number = 1125, name = "Dara Moss", class = "DRUID", rank = 5, times = { 500 }, at = 10 },
		-- 7. One character each, at Prey and at the rank of mains.
		{ key = "tobin", number = 1126, name = "Tobin Ash", class = "HUNTER", rank = 5, times = { 800 } },
		{ key = "ulla", number = 1127, name = "Ulla Penn", class = "MAGE", rank = 3, times = { 820 } },
		-- 9. Nothing held of a journal: two characters with no line, one
		-- with lines; a player with no line at all, listed against the
		-- order of its guids.
		{ key = "ash", number = 1128, name = "Ash Mallory", class = "ROGUE", rank = 5, times = {} },
		{ key = "ash", number = 1129, name = "Ash Norwood", class = "MAGE", rank = 5, times = {} },
		{ key = "ash", number = 1130, name = "Ash Pryor", class = "WARRIOR", rank = 5, times = { 900 } },
		{ key = "odran", number = 1132, name = "Odran Kestrel", class = "PALADIN", rank = 5, times = {} },
		{ key = "odran", number = 1131, name = "Odran Larch", class = "HUNTER", rank = 5, times = {} },
		-- What comes later: a first page into nothing held, a first page
		-- under the newer pages held (they come first), a first line live.
		{ key = "cole", number = 1133, name = "Cole Hadley", class = "PRIEST", rank = 5, times = {} },
		{ key = "cole", number = 1134, name = "Cole Imber", class = "ROGUE", rank = 5, times = { 850 } },
		{ key = "dove", number = 1135, name = "Dove Jarrow", class = "MAGE", rank = 5, from = 201, times = { 1000, 1010, 1020 } },
		{ key = "dove", number = 1136, name = "Dove Keel", class = "WARLOCK", rank = 5, times = { 860 } },
		{ key = "ewan", number = 1137, name = "Ewan Lisle", class = "HUNTER", rank = 5, times = {} },
		{ key = "ewan", number = 1138, name = "Ewan Marsh", class = "DRUID", rank = 5, times = {} },
	}
	local rosterBefore = Mock.GuildRoster()
	local roster = Mock.GuildRoster()
	for _, client in ipairs(cast) do roster[#roster + 1] = { guid = client.guid, rank = client.state.rank } end
	for _, entry in ipairs(others) do
		Mock.AddPlayer(Guid(entry.number), { name = entry.name, class = entry.class, race = "Human", faction = "Alliance", guild = guild })
		roster[#roster + 1] = { guid = Guid(entry.number), rank = entry.rank }
	end
	Mock.SetGuildRoster(roster)

	local function GuidOf(name)
		for _, entry in ipairs(others) do
			if entry.name == name then return Guid(entry.number) end
		end
		for _, client in ipairs(cast) do
			if client.name == name then return client.guid end
		end
		return nil
	end
	-- What a reader's ranks say of a character, "-" for nothing.
	local function Said(client, name)
		local issue = client.ns.Ranks.Issue(GuidOf(name))
		return issue and client.ns.Ranks.Line(issue) or "-"
	end
	-- The main of a character's player for a reader: its name, whether its
	-- player named it, whether every character is at the rank of alts.
	local function MainOf(client, name)
		local key = client.ns.Stats.AuthorInfo(GuidOf(name)).playerKey
		local main = key and client.ns.Stats.Mains()[key]
		if not main then return nil end
		return client.ns.Stats.AuthorInfo(main.guid).name, main.named, main.alts == true
	end
	-- The row of a character's player on a reader's board, with everyone.
	local function Board(client, name)
		for _, row in ipairs(client.ns.Stats.Players("all", "all", true)) do
			for _, character in ipairs(row.characters) do
				if character.guid == GuidOf(name) then return row end
			end
		end
		return {}
	end
	local function SetRank(guid, rank)
		for _, entry in ipairs(roster) do
			if entry.guid == guid then entry.rank = rank end
		end
		for _, client in ipairs(cast) do
			if client.guid == guid then client.state.rank = rank end
		end
		Mock.SetGuildRoster(roster)
		RefreshRosters()
	end
	local function Line(client, seq, t)
		return client.ns.Records.Encode({ type = "K", seq = seq, t = t, bucket = "w", how = "unk", lifeHK = 1000 + seq, guild = guild })
	end
	-- One of them as a reader comes to hold it: its profile, then its
	-- lines, each told as the sync tells them.
	local function Hold(client, entry)
		local guid = Guid(entry.number)
		local author = client.ns.Records.Author(guid)
		local main
		if entry.main == false then
			main = false
		elseif entry.main then
			main = client.ns.Util.Tail(Guid(entry.main))
		end
		author.profile = { name = entry.name, class = entry.class, race = "Human", playerKey = Mock.Fnv("KBS:" .. entry.key),
			level = 60, baselineHK = 0, lifeHK = 0, main = main, version = "0.1.16" }
		author.profileVerified = true
		author.profileAt = base + (entry.at or 0)
		client.ns.Fire("ProfileChanged", guid)
		local seqs = {}
		for index, offset in ipairs(entry.times) do
			local seq = (entry.from or 1) + index - 1
			client.ns.Records.Store(guid, seq, Line(client, seq, base + offset), "page")
			seqs[#seqs + 1] = seq
		end
		if #seqs > 0 then client.ns.Fire("JournalChanged", guid, seqs) end
	end

	-- Vesna's alt hunts first, with Wren around; then Mira's first
	-- character, then her other one; Vesna last.
	Wren.login()
	VesnaAlt.login()
	advance(30)
	GainHK(Wren)
	GainHK(VesnaAlt)
	advance(10)
	VesnaAlt.logout()
	advance(5)
	MiraFirst.login()
	advance(30)
	GainHK(MiraFirst)
	advance(10)
	MiraFirst.logout()
	advance(5)
	MiraMain.login()
	advance(30)
	GainHK(MiraMain)
	advance(10)
	Vesna.login()
	advance(30)
	GainHK(Vesna)
	advance(120)
	local L = Vesna.ns.L
	local held = true
	for _, client in ipairs(cast) do
		local author = Vesna.db().authors[client.guid]
		if client ~= Wren and not (author and author.profile and (author.head or 0) >= 1) then held = false end
	end
	check("the guild's journals came to Vesna, those of the characters logged out before her too", held)
	Vesna.ns.Ranks.Set(3, 4, 1)
	advance(5)
	check("the rule is set: Scout for mains, Squire for alts, seen from Herald", Wren.db().rules[guild] ~= nil
		and Wren.db().rules[guild].expected.index == 3 and Wren.db().rules[guild].reroll.index == 4
		and Vesna.ns.Ranks.CanSee() == true and Wren.ns.Ranks.CanSee() == true)
	for _, entry in ipairs(others) do Hold(Vesna, entry) end
	for index = #others, 1, -1 do Hold(Wren, others[index]) end

	-- The cases, as Vesna reads them.
	local first = Vesna.ns.Ranks.Issue(GuidOf("Galen Brisk"))
	check("1. no main named, one at the rank of mains: it is the main by default; the others are alts, to bring to the rank of alts",
		MainOf(Vesna, "Galen Brisk") == "Galen Hart" and Said(Vesna, "Galen Hart") == "-" and first ~= nil and first.down == false
		and Said(Vesna, "Galen Brisk") == L.RANKS_ISSUE_REROLL_DEFAULT:format("Galen Brisk", "Prey", "Squire", "Galen Hart")
		and Said(Vesna, "Galen Moss") == L.RANKS_ISSUE_REROLL_DEFAULT:format("Galen Moss", "Prey", "Squire", "Galen Hart"),
		Said(Vesna, "Galen Brisk"))
	check("1. the board names the player after it, not after its first character with the most kills ever",
		Board(Vesna, "Galen Brisk").name == "Galen Hart" and Board(Vesna, "Galen Brisk").mainGuid == GuidOf("Galen Hart")
		and Board(Vesna, "Galen Brisk").mainDeclared == false and Vesna.ns.Stats.Character(GuidOf("Galen Brisk"), "all", "all").kills == 6,
		Board(Vesna, "Galen Brisk").name)
	check("2. nobody at the rank of mains: the first to record is the main by default, to bring up to it; the others alts",
		Said(Vesna, "Prue Fallow") == L.RANKS_ISSUE_MAIN_DEFAULT:format("Prue Fallow", "Prey", "Scout")
		and Said(Vesna, "Prue Linden") == L.RANKS_ISSUE_REROLL_DEFAULT:format("Prue Linden", "Prey", "Squire", "Prue Fallow")
		and Said(Vesna, "Prue Sallow") == L.RANKS_ISSUE_REROLL_DEFAULT:format("Prue Sallow", "Prey", "Squire", "Prue Fallow")
		and Board(Vesna, "Prue Linden").name == "Prue Fallow", Said(Vesna, "Prue Fallow"))
	check("3. the first to record holds the rank of alts: no main; the other one is, to bring up; the alt is where it should be",
		MainOf(Vesna, "Esme Quill") == "Esme Rook" and Said(Vesna, "Esme Quill") == "-"
		and Said(Vesna, "Esme Rook") == L.RANKS_ISSUE_MAIN_DEFAULT:format("Esme Rook", "Prey", "Scout")
		and Board(Vesna, "Esme Quill").name == "Esme Rook", Said(Vesna, "Esme Rook"))
	local fourth = Vesna.ns.Ranks.Issue(GuidOf("Soren Wick"))
	check("4. two at the rank of mains, none named: the first to record stays main, the other goes down to the rank of alts",
		MainOf(Vesna, "Soren Wick") == "Soren Wexley" and Said(Vesna, "Soren Wexley") == "-" and fourth ~= nil and fourth.down == true
		and Said(Vesna, "Soren Wick") == L.RANKS_ISSUE_REROLL_DEFAULT:format("Soren Wick", "Scout", "Squire", "Soren Wexley"),
		Said(Vesna, "Soren Wick"))
	local fifthName, fifthNamed, fifthAlts = MainOf(Vesna, "Rhea Corr")
	check("5. every character at the rank of alts: no main, as before 1.0.13; each falls short of the rank of mains",
		fifthAlts == true and fifthNamed == false and Said(Vesna, "Rhea Corr") == L.RANKS_ISSUE_NOMAIN:format("Rhea Corr", "Squire", "Scout")
		and Said(Vesna, "Rhea Dunn") == L.RANKS_ISSUE_NOMAIN:format("Rhea Dunn", "Squire", "Scout"), Said(Vesna, "Rhea Corr"))
	check("5. the board still names the player after the first of them to record", fifthName == "Rhea Corr"
		and Board(Vesna, "Rhea Dunn").name == "Rhea Corr" and Board(Vesna, "Rhea Dunn").mainDeclared == false)
	local sixth = Vesna.ns.Ranks.Issue(GuidOf("Dara Hart"))
	check("6. a main named, as before: held to the rank of mains, every other character to the rank of alts",
		MainOf(Vesna, "Dara Hart") == "Dara Brisk" and select(2, MainOf(Vesna, "Dara Hart")) == true
		and Said(Vesna, "Dara Brisk") == L.RANKS_ISSUE_MAIN:format("Dara Brisk", "Prey", "Scout")
		and Said(Vesna, "Dara Hart") == L.RANKS_ISSUE_REROLL:format("Dara Hart", "Scout", "Squire") and sixth.down == true
		and Said(Vesna, "Dara Moss") == L.RANKS_ISSUE_REROLL:format("Dara Moss", "Prey", "Squire")
		and Board(Vesna, "Dara Moss").name == "Dara Brisk" and Board(Vesna, "Dara Moss").mainDeclared == true, Said(Vesna, "Dara Brisk"))
	check("7. one character: at Prey it is its main by default, to bring up; at the rank of mains nothing is said",
		Said(Vesna, "Tobin Ash") == L.RANKS_ISSUE_MAIN_DEFAULT:format("Tobin Ash", "Prey", "Scout") and Said(Vesna, "Ulla Penn") == "-"
		and Board(Vesna, "Tobin Ash").name == "Tobin Ash", Said(Vesna, "Tobin Ash"))
	check("9. nothing held of a journal: the characters with lines first, the first line held first, then by guid",
		MainOf(Vesna, "Ash Mallory") == "Ash Pryor" and MainOf(Vesna, "Odran Kestrel") == "Odran Larch"
		and Said(Vesna, "Odran Larch") == L.RANKS_ISSUE_MAIN_DEFAULT:format("Odran Larch", "Prey", "Scout")
		and Said(Vesna, "Odran Kestrel") == L.RANKS_ISSUE_REROLL_DEFAULT:format("Odran Kestrel", "Prey", "Squire", "Odran Larch")
		and MainOf(Vesna, "Dove Jarrow") == "Dove Keel" and MainOf(Vesna, "Cole Hadley") == "Cole Imber"
		and MainOf(Vesna, "Ewan Marsh") == "Ewan Lisle", tostring(MainOf(Vesna, "Odran Kestrel")))
	-- The same answers on another officer that took the journals in the
	-- other order, and here with the roster read the other way round.
	local function Answers(client)
		local list = {}
		for key, main in pairs(client.ns.Stats.Mains()) do
			list[#list + 1] = ("%s=%s/%s/%s"):format(key, main.guid, tostring(main.named), tostring(main.alts))
		end
		table.sort(list)
		return table.concat(list, " "), #list
	end
	local here, playerCount = Answers(Vesna)
	local there, playerCountThere = Answers(Wren)
	check("9. another officer that took the journals in the other order has the same mains", there == here and playerCount == 16,
		("%d here, %d there"):format(playerCount, playerCountThere))
	local function Traversal(client)
		local tails = {}
		for tail in pairs(client.ns.Identity.roster.byTail) do tails[#tails + 1] = tail end
		return table.concat(tails, ",")
	end
	-- The roster as another client may read it (its order follows the
	-- guild panel's sort): the same members, gone through in other orders.
	-- A table's order follows its size and its keys' hashes, so one table
	-- may keep the order of another: twelve are tried, filled in other
	-- orders and sized otherwise; at least one order must differ.
	local traversed = Traversal(Vesna)
	local read = Vesna.ns.Identity.roster
	local kept = read.byTail
	local tails = {}
	for tail in pairs(kept) do tails[#tails + 1] = tail end
	local orders, agreed = { [traversed] = true }, true
	for attempt = 1, 12 do
		local other = {}
		for index = 1, attempt * 25 do other["pad" .. index] = true end
		for step = 0, #tails - 1 do
			local tail = tails[#tails - (step + attempt) % #tails]
			other[tail] = kept[tail]
		end
		for index = 1, attempt * 25 do other["pad" .. index] = nil end
		read.byTail = other
		Vesna.ns.Stats.Invalidate()
		orders[Traversal(Vesna)] = true
		if Answers(Vesna) ~= here then agreed = false end
	end
	read.byTail = kept
	Vesna.ns.Stats.Invalidate()
	check("9. the roster gone through in other orders, the mains made again: the same", count(orders) >= 2 and agreed,
		("%d orders, the same mains: %s"):format(count(orders), tostring(agreed)))

	-- 10. One answer everywhere: each player's row on the board, the main
	-- the ranks hold to the rank of mains, the name on the list of the
	-- outdated addons.
	local function Agree(client)
		local amiss = {}
		local mains = client.ns.Stats.Mains()
		local rows = {}
		for _, row in ipairs(client.ns.Stats.Players("all", "all", true)) do rows[row.key] = row end
		for key, main in pairs(mains) do
			local row = rows[key]
			if not row or row.mainGuid ~= main.guid or row.mainDeclared ~= (main.named == true) then
				amiss[#amiss + 1] = "board:" .. client.ns.Stats.AuthorInfo(main.guid).name
			end
			for _, issue in ipairs(client.ns.Ranks.PlayerIssues(key) or {}) do
				if not main.alts and (issue.kind == "main") ~= (issue.guid == main.guid) then amiss[#amiss + 1] = "ranks:" .. issue.name end
			end
		end
		local outdated = {}
		for _, player in ipairs(client.ns.Sync.Outdated().players) do outdated[player.name] = true end
		local listed = {}
		for _, entry in ipairs(others) do
			local main = mains[Mock.Fnv("KBS:" .. entry.key)]
			local name = main and client.ns.Stats.AuthorInfo(main.guid).name
			if not (name and outdated[name]) then amiss[#amiss + 1] = "outdated:" .. entry.name end
			listed[entry.key] = true
		end
		return #amiss == 0 and count(listed) == 13, table.concat(amiss, ", ")
	end
	check("10. the board, the ranks and the list of outdated addons name the same main, for every player", Agree(Vesna))
	check("10. for another officer too", Agree(Wren))

	-- 8. A rule with no rank of alts: alts are not looked at, the main by
	-- default is the first to record when none is at the rank of mains,
	-- whatever its rank.
	Vesna.ns.Ranks.Set(3, nil, 1)
	check("8. a rule with no rank of alts: only the main by default is held to anything",
		Said(Vesna, "Prue Fallow") == L.RANKS_ISSUE_MAIN_DEFAULT:format("Prue Fallow", "Prey", "Scout") and Said(Vesna, "Prue Linden") == "-"
		and Said(Vesna, "Prue Sallow") == "-" and Said(Vesna, "Galen Brisk") == "-" and Said(Vesna, "Galen Moss") == "-"
		and MainOf(Vesna, "Esme Rook") == "Esme Quill" and Said(Vesna, "Esme Rook") == "-"
		and Said(Vesna, "Esme Quill") == L.RANKS_ISSUE_MAIN_DEFAULT:format("Esme Quill", "Squire", "Scout")
		and MainOf(Vesna, "Rhea Dunn") == "Rhea Corr" and Said(Vesna, "Rhea Dunn") == "-"
		and Said(Vesna, "Rhea Corr") == L.RANKS_ISSUE_MAIN_DEFAULT:format("Rhea Corr", "Squire", "Scout"), Said(Vesna, "Esme Quill"))
	check("8. the board follows the rule at once", Board(Vesna, "Esme Rook").name == "Esme Quill")
	Vesna.ns.Ranks.Set(3, 4, 1)
	check("8. the rank of alts back: the alt at it is no main by default again", MainOf(Vesna, "Esme Quill") == "Esme Rook"
		and Board(Vesna, "Esme Quill").name == "Esme Rook")

	-- Each change of what the mains read makes them again, at once. A
	-- promotion (the roster):
	SetRank(GuidOf("Prue Sallow"), 3)
	check("a character promoted to the rank of mains is the main by default at once, on the board too; the one before an alt",
		MainOf(Vesna, "Prue Fallow") == "Prue Sallow" and Board(Vesna, "Prue Fallow").name == "Prue Sallow" and Said(Vesna, "Prue Sallow") == "-"
		and Said(Vesna, "Prue Fallow") == L.RANKS_ISSUE_REROLL_DEFAULT:format("Prue Fallow", "Prey", "Squire", "Prue Sallow"),
		Board(Vesna, "Prue Fallow").name)
	SetRank(GuidOf("Prue Sallow"), 5)
	check("back at Prey: the first to record is again", MainOf(Vesna, "Prue Sallow") == "Prue Fallow"
		and Board(Vesna, "Prue Sallow").name == "Prue Fallow")

	-- The rule, from its master, then on another officer as it comes:
	Vesna.ns.Ranks.Set(2, 4, 1)
	check("the rank of mains raised: a character under it is no main by default, the first to record is, at once",
		MainOf(Vesna, "Galen Hart") == "Galen Brisk" and Board(Vesna, "Galen Hart").name == "Galen Brisk"
		and Said(Vesna, "Galen Brisk") == L.RANKS_ISSUE_MAIN_DEFAULT:format("Galen Brisk", "Prey", "Blade")
		and Said(Vesna, "Galen Hart") == L.RANKS_ISSUE_REROLL_DEFAULT:format("Galen Hart", "Scout", "Squire", "Galen Brisk"),
		Said(Vesna, "Galen Hart"))
	advance(5)
	check("another officer gets that rule, and the same main", Wren.db().rules[guild].expected.index == 2
		and MainOf(Wren, "Galen Hart") == "Galen Brisk" and Board(Wren, "Galen Hart").name == "Galen Brisk")
	Vesna.ns.Ranks.Set(3, 4, 1)
	advance(5)
	check("the rule back: the main back, there and here", MainOf(Vesna, "Galen Brisk") == "Galen Hart"
		and MainOf(Wren, "Galen Brisk") == "Galen Hart" and Board(Wren, "Galen Brisk").name == "Galen Hart")

	-- A main named by a player, as the guild hears it:
	check("a player's first character at Prey, its other at the rank of mains: the latter is its main by default",
		MainOf(Vesna, "Mira Ashgrove") == "Mira Dunlow" and Board(Vesna, "Mira Ashgrove").name == "Mira Dunlow"
		and Said(Vesna, "Mira Ashgrove") == L.RANKS_ISSUE_REROLL_DEFAULT:format("Mira Ashgrove", "Prey", "Squire", "Mira Dunlow"),
		Said(Vesna, "Mira Ashgrove"))
	MiraMain.logout()
	advance(5)
	MiraFirst.login()
	advance(30)
	MiraFirst.ns.Identity.SetMain(MiraFirst.guid)
	advance(5)
	check("its player names the other one main: once heard, that one is the main, held to the rank of mains",
		select(2, MainOf(Vesna, "Mira Dunlow")) == true and MainOf(Vesna, "Mira Dunlow") == "Mira Ashgrove"
		and Board(Vesna, "Mira Dunlow").name == "Mira Ashgrove" and Board(Vesna, "Mira Dunlow").mainDeclared == true
		and Said(Vesna, "Mira Ashgrove") == L.RANKS_ISSUE_MAIN:format("Mira Ashgrove", "Prey", "Scout")
		and Said(Vesna, "Mira Dunlow") == L.RANKS_ISSUE_REROLL:format("Mira Dunlow", "Scout", "Squire"), Said(Vesna, "Mira Ashgrove"))
	-- It names none again, and both its characters are given the rank of
	-- alts: no main, for the ranks, and none by default on its Me tab
	-- either, whatever name the boards give it.
	MiraFirst.ns.Identity.SetMain(nil)
	SetRank(MiraFirst.guid, 4)
	SetRank(MiraMain.guid, 4)
	MiraFirst.ns.UI.Show()
	MiraFirst.ns.UI.SetPeriod("all")
	MiraFirst.ns.UI.SelectTab("me")
	local labels, plain = {}, true
	for _, item in ipairs(Rows(MiraFirst.ns.UI.Frame().tabFrames.me.view)) do
		local label = item.row.cells[6].button.label.text
		labels[#labels + 1] = label
		if label ~= L.ME_MAIN_SET then plain = false end
	end
	check("every character at the rank of alts, none named: no main for the ranks, none by default on the Me tab",
		#labels >= 1 and plain and select(3, MainOf(MiraFirst, "Mira Ashgrove")) == true and select(3, MainOf(Vesna, "Mira Dunlow")) == true
		and Said(Vesna, "Mira Ashgrove") == L.RANKS_ISSUE_NOMAIN:format("Mira Ashgrove", "Squire", "Scout")
		and Said(Vesna, "Mira Dunlow") == L.RANKS_ISSUE_NOMAIN:format("Mira Dunlow", "Squire", "Scout"), table.concat(labels, ", "))
	MiraFirst.ns.UI.Hide()
	SetRank(MiraFirst.guid, 5)
	SetRank(MiraMain.guid, 3)

	-- My own main, on the Me tab: my character at the rank of mains is my
	-- main by default, though my alt recorded first.
	Vesna.ns.UI.Show()
	Vesna.ns.UI.SetPeriod("all")
	Vesna.ns.UI.SelectTab("me")
	local meView = Vesna.ns.UI.Frame().tabFrames.me.view
	local function MainButton(guid)
		for _, item in ipairs(Rows(meView)) do
			if item.row.data and item.row.data.guid == guid then return item.row.cells[6].button end
		end
		return nil
	end
	local function Tip(button)
		button:GetScript("OnEnter")(button)
		local lines = Vesna.env.GameTooltip.tooltipLines or {}
		return lines[1], lines[2]
	end
	local myButton, altButton = MainButton(Vesna.guid), MainButton(VesnaAlt.guid)
	local myHead, myLine = Tip(myButton)
	check("Me tab: my character at the rank of mains is my main by default, on its button and in its tooltip; my alt is not",
		myButton ~= nil and altButton ~= nil and myButton.label.text == L.ME_MAIN_DEFAULT and myButton.selected ~= true
		and altButton.label.text == L.ME_MAIN_SET and myHead == L.ME_MAIN_DEFAULT and myLine == L.ME_MAIN_TIP
		and Tip(altButton) == L.ME_MAIN
		and Said(Vesna, "Vesna Thorn") == L.RANKS_ISSUE_REROLL_DEFAULT:format("Vesna Thorn", "Prey", "Squire", "Vesna Coldbrook")
		and Board(Vesna, "Vesna Thorn").name == "Vesna Coldbrook", myButton and myButton.label.text)
	Click(altButton)
	myButton, altButton = MainButton(Vesna.guid), MainButton(VesnaAlt.guid)
	check("my alt named main: its button lit, my other one's plain; the ranks and the board follow at once",
		altButton.label.text == L.ME_MAIN and altButton.selected == true and myButton.label.text == L.ME_MAIN_SET
		and Board(Vesna, "Vesna Coldbrook").name == "Vesna Thorn" and Board(Vesna, "Vesna Coldbrook").mainDeclared == true
		and Said(Vesna, "Vesna Thorn") == L.RANKS_ISSUE_MAIN:format("Vesna Thorn", "Prey", "Scout")
		and Said(Vesna, "Vesna Coldbrook") == L.RANKS_ISSUE_REROLL:format("Vesna Coldbrook", "Warlord", "Squire"),
		Said(Vesna, "Vesna Coldbrook"))
	Click(altButton)
	myButton, altButton = MainButton(Vesna.guid), MainButton(VesnaAlt.guid)
	check("clicked again: back to my main by default", myButton.label.text == L.ME_MAIN_DEFAULT and altButton.label.text == L.ME_MAIN_SET
		and Board(Vesna, "Vesna Thorn").name == "Vesna Coldbrook" and Said(Vesna, "Vesna Coldbrook") == "-")
	Vesna.ns.UI.Hide()

	-- A journal's first page comes into nothing held, older than the other
	-- character's: folded into what was read, it makes that one the main.
	check("a character with nothing held comes after one with lines", MainOf(Vesna, "Cole Hadley") == "Cole Imber")
	local folded = Vesna.counter("stats.pageFolded")
	local hadley = GuidOf("Cole Hadley")
	Vesna.ns.Records.Store(hadley, 1, Line(Vesna, 1, base + 10), "page")
	Vesna.ns.Records.Store(hadley, 2, Line(Vesna, 2, base + 20), "page")
	Vesna.ns.Fire("JournalChanged", hadley, { 1, 2 })
	check("its first page come, folded: it is the main by default at once, on the board too",
		Vesna.counter("stats.pageFolded") == folded + 1 and MainOf(Vesna, "Cole Imber") == "Cole Hadley"
		and Board(Vesna, "Cole Imber").name == "Cole Hadley", Board(Vesna, "Cole Imber").name)
	-- The first page of a journal held from its newer pages: put in its place.
	local jarrow = GuidOf("Dove Jarrow")
	local inserted = Vesna.counter("stats.pageInserted")
	Vesna.ns.Records.Store(jarrow, 1, Line(Vesna, 1, base + 5), "page")
	Vesna.ns.Fire("JournalChanged", jarrow, { 1 })
	check("the first page under the newer ones held: put in its place, it is the main by default at once",
		Vesna.counter("stats.pageFolded") == folded + 1 and Vesna.counter("stats.pageInserted") == inserted + 1
		and MainOf(Vesna, "Dove Keel") == "Dove Jarrow"
		and Board(Vesna, "Dove Keel").name == "Dove Jarrow", Board(Vesna, "Dove Keel").name)
	-- A first line live.
	local marsh = GuidOf("Ewan Marsh")
	local live = Vesna.counter("stats.folded")
	local lineText = Line(Vesna, 1, Mock.Server())
	Vesna.ns.Records.Store(marsh, 1, lineText, "author")
	Vesna.ns.Fire("RecordStored", marsh, 1, Vesna.ns.Records.Decode(lineText), lineText, false)
	check("a first line come live: that character is the main by default at once",
		Vesna.counter("stats.folded") == live + 1 and MainOf(Vesna, "Ewan Lisle") == "Ewan Marsh"
		and Board(Vesna, "Ewan Lisle").name == "Ewan Marsh", Board(Vesna, "Ewan Lisle").name)
	check("10. after all of it, still one answer everywhere", Agree(Vesna))

	-- The guild notes and the list of the ranks to give (1.0.13). A public
	-- note that starts with "reroll" (any case, spaces before it) calls its
	-- character an alt: with the addon never a main by default, without it
	-- held to the rank of alts all the same; a main named wins over it.
	-- Members without the addon, in the roster only: one at Prey its note
	-- calls an alt, one at the rank of alts, one at Blade (a rank less), one
	-- whose note says reroll further on, one with no note, one whose note is
	-- secret, one with a number for a note. And a player with the addon,
	-- three characters at Prey, the first two called alts by their notes as
	-- met in the guild (12/12/2026).
	local function GuildNotes()
		local members = {
			{ number = 1140, name = "Hollis Fenwick", class = "PRIEST", rank = 5, note = "Reroll de Galen Hart" },
			{ number = 1141, name = "Ivo Thatch", class = "MAGE", rank = 4, note = "reroll de Prue Fallow" },
			{ number = 1142, name = "Jory Pell", class = "ROGUE", rank = 2, note = "   REROLL  " },
			{ number = 1143, name = "Kit Ferrow", class = "HUNTER", rank = 5, note = "Main de Galen Hart, reroll plus tard" },
			{ number = 1144, name = "Lark Dunmore", class = "WARLOCK", rank = 5 },
			{ number = 1145, name = "Merrin Cobb", class = "DRUID", rank = 5, note = Mock.SECRET },
			{ number = 1146, name = "Nico Brandt", class = "WARRIOR", rank = 5, note = 42 },
		}
		local nells = {
			{ key = "nell", number = 1147, name = "Nell Harrow", class = "WARRIOR", rank = 5, times = { 60 } },
			{ key = "nell", number = 1148, name = "Nell Brook", class = "MAGE", rank = 5, times = { 70 } },
			{ key = "nell", number = 1149, name = "Nell Gale", class = "PRIEST", rank = 5, times = { 80 } },
		}
		for _, entry in ipairs(members) do
			Mock.AddPlayer(Guid(entry.number), { name = entry.name, class = entry.class, race = "Orc", faction = "Alliance", guild = guild })
			roster[#roster + 1] = { guid = Guid(entry.number), rank = entry.rank, note = entry.note }
			others[#others + 1] = entry
		end
		for _, entry in ipairs(nells) do
			Mock.AddPlayer(Guid(entry.number), { name = entry.name, class = entry.class, race = "Human", faction = "Alliance", guild = guild })
			roster[#roster + 1] = { guid = Guid(entry.number), rank = entry.rank }
			others[#others + 1] = entry
		end
		Mock.SetGuildRoster(roster)
		RefreshRosters()
		advance(2)
		for _, entry in ipairs(nells) do
			Hold(Vesna, entry)
			Hold(Wren, entry)
		end
		local function SetNote(guid, note)
			for _, entry in ipairs(roster) do
				if entry.guid == guid then entry.note = note end
			end
			Mock.SetGuildRoster(roster)
			RefreshRosters()
			advance(2)
		end

		-- The note as read, then as judged.
		local Identity = Vesna.ns.Identity
		local forms = {
			{ "Reroll de Galen Hart", "Reroll de Galen Hart" }, { "reroll", "reroll" }, { "REROLL Galen", "REROLL Galen" },
			{ "ReRoLl de Galen", "ReRoLl de Galen" }, { "   Reroll de Galen  ", "Reroll de Galen" }, { "\tReroll", "Reroll" },
			{ "Rerolls de Galen", "Rerolls de Galen" }, { "Main de Galen, reroll", nil }, { "Mon reroll", nil },
			{ "Re-roll de Galen", nil }, { "Rero", nil }, { "", nil },
		}
		local misread = {}
		for _, form in ipairs(forms) do
			local got = Identity.RerollNote({ note = form[1] })
			if got ~= form[2] then misread[#misread + 1] = ("%q gave %s"):format(form[1], tostring(got)) end
		end
		for _, odd in ipairs({ {}, { note = 42 }, { note = true } }) do
			if Identity.RerollNote(odd) ~= nil then misread[#misread + 1] = "an odd note taken" end
		end
		if Identity.RerollNote(nil) ~= nil or Identity.RerollNote("Reroll") ~= nil then misread[#misread + 1] = "no member taken" end
		check("a note calls its character an alt when it starts with reroll, in any case, spaces before it; not when the word comes later",
			#misread == 0, table.concat(misread, "; "))
		local function Entry(name)
			local guid = GuidOf(name)
			for _, member in pairs(Identity.roster.byTail) do
				if member.guid == guid then return member end
			end
			return {}
		end
		check("the roster keeps the public note as it reads, none for an empty, a secret or an odd one",
			Entry("Hollis Fenwick").note == "Reroll de Galen Hart" and Entry("Jory Pell").note == "   REROLL  "
			and Entry("Kit Ferrow").note == "Main de Galen Hart, reroll plus tard" and Entry("Lark Dunmore").note == nil
			and Entry("Merrin Cobb").note == nil and Entry("Nico Brandt").note == nil and Entry("Merrin Cobb").rankIndex == 5,
			tostring(Entry("Merrin Cobb").note))
		local hollis = Vesna.ns.Ranks.Issue(GuidOf("Hollis Fenwick"))
		local jory = Vesna.ns.Ranks.Issue(GuidOf("Jory Pell"))
		check("without the addon, a member its note calls an alt is held to the rank of alts: from Prey a rank more, its note said",
			hollis ~= nil and hollis.kind == "reroll" and hollis.down == false and hollis.playerKey == nil
			and Said(Vesna, "Hollis Fenwick") == L.RANKS_ISSUE_REROLL_NOTE:format("Hollis Fenwick", "Prey", "Squire", "Reroll de Galen Hart")
			and Vesna.ns.Ranks.Reason(hollis) == L.RANKS_REASON_NOTE, Said(Vesna, "Hollis Fenwick"))
		check("from above the rank of alts a rank less, its note said without the spaces around it", jory ~= nil and jory.down == true
			and Said(Vesna, "Jory Pell") == L.RANKS_ISSUE_REROLL_NOTE:format("Jory Pell", "Blade", "Squire", "REROLL"), Said(Vesna, "Jory Pell"))
		check("nothing to say of one at the rank of alts, nor of reroll further on in a note, no note, a secret or an odd one",
			Said(Vesna, "Ivo Thatch") == "-" and Said(Vesna, "Kit Ferrow") == "-" and Said(Vesna, "Lark Dunmore") == "-"
			and Said(Vesna, "Merrin Cobb") == "-" and Said(Vesna, "Nico Brandt") == "-")

		-- The player with the addon: no note, then notes, then a main named.
		check("a player's three characters at Prey, no note: the first to record is its main by default",
			MainOf(Vesna, "Nell Gale") == "Nell Harrow" and Said(Vesna, "Nell Harrow") == L.RANKS_ISSUE_MAIN_DEFAULT:format("Nell Harrow", "Prey", "Scout")
			and Said(Vesna, "Nell Gale") == L.RANKS_ISSUE_REROLL_DEFAULT:format("Nell Gale", "Prey", "Squire", "Nell Harrow"),
			tostring(MainOf(Vesna, "Nell Gale")))
		SetNote(GuidOf("Nell Harrow"), "Reroll Nell Gale")
		SetNote(GuidOf("Nell Brook"), "reroll nell gale")
		check("its first two called alts by their notes: the third is its main by default at once, on the board too; the two alts",
			MainOf(Vesna, "Nell Harrow") == "Nell Gale" and Board(Vesna, "Nell Harrow").name == "Nell Gale"
			and Said(Vesna, "Nell Gale") == L.RANKS_ISSUE_MAIN_DEFAULT:format("Nell Gale", "Prey", "Scout")
			and Said(Vesna, "Nell Harrow") == L.RANKS_ISSUE_REROLL_DEFAULT:format("Nell Harrow", "Prey", "Squire", "Nell Gale")
			and Said(Vesna, "Nell Brook") == L.RANKS_ISSUE_REROLL_DEFAULT:format("Nell Brook", "Prey", "Squire", "Nell Gale")
			and MainOf(Wren, "Nell Harrow") == "Nell Gale", tostring(MainOf(Vesna, "Nell Harrow")))
		SetNote(GuidOf("Nell Gale"), "Reroll")
		check("all three called alts: no main, each held to the rank of alts by its note",
			select(3, MainOf(Vesna, "Nell Gale")) == true
			and Said(Vesna, "Nell Gale") == L.RANKS_ISSUE_REROLL_NOTE:format("Nell Gale", "Prey", "Squire", "Reroll")
			and Said(Vesna, "Nell Harrow") == L.RANKS_ISSUE_REROLL_NOTE:format("Nell Harrow", "Prey", "Squire", "Reroll Nell Gale"),
			Said(Vesna, "Nell Gale"))
		SetNote(GuidOf("Nell Gale"), nil)
		-- Its only character at the rank of mains is one its note calls an
		-- alt, the one with no note at the rank of alts: no main to hold.
		SetRank(GuidOf("Nell Harrow"), 3)
		SetRank(GuidOf("Nell Gale"), 4)
		local harrow = Vesna.ns.Ranks.Issue(GuidOf("Nell Harrow"))
		check("its only character at the rank of mains called an alt by its note: no main; that one down to the rank of alts, the other short",
			select(3, MainOf(Vesna, "Nell Gale")) == true and harrow ~= nil and harrow.down == true
			and Said(Vesna, "Nell Harrow") == L.RANKS_ISSUE_REROLL_NOTE:format("Nell Harrow", "Scout", "Squire", "Reroll Nell Gale")
			and Said(Vesna, "Nell Gale") == L.RANKS_ISSUE_NOMAIN:format("Nell Gale", "Squire", "Scout"), Said(Vesna, "Nell Gale"))
		SetRank(GuidOf("Nell Harrow"), 5)
		SetRank(GuidOf("Nell Gale"), 5)
		local stated = Vesna.db().authors[GuidOf("Nell Gale")]
		stated.profile.main = Vesna.ns.Util.Tail(GuidOf("Nell Harrow"))
		stated.profileAt = base + 40
		Vesna.ns.Fire("ProfileChanged", GuidOf("Nell Gale"))
		check("its player names main the first, which its note calls an alt: the main named wins, held to the rank of mains",
			MainOf(Vesna, "Nell Gale") == "Nell Harrow" and select(2, MainOf(Vesna, "Nell Gale")) == true
			and Said(Vesna, "Nell Harrow") == L.RANKS_ISSUE_MAIN:format("Nell Harrow", "Prey", "Scout")
			and Said(Vesna, "Nell Gale") == L.RANKS_ISSUE_REROLL:format("Nell Gale", "Prey", "Squire")
			and Board(Vesna, "Nell Gale").name == "Nell Harrow", Said(Vesna, "Nell Harrow"))
		stated.profile.main = false
		stated.profileAt = base + 45
		Vesna.ns.Fire("ProfileChanged", GuidOf("Nell Gale"))
		check("it names none again: the third is its main by default again", MainOf(Vesna, "Nell Harrow") == "Nell Gale"
			and select(2, MainOf(Vesna, "Nell Harrow")) == false)

		-- The list, on Vesna's board.
		Vesna.ns.UI.Show()
		Vesna.ns.UI.SetPeriod("week")
		Vesna.ns.UI.SetBucket("all")
		Vesna.ns.UI.SelectTab("players")
		local board = Vesna.ns.UI.Frame()
		local list = board.tabFrames.players
		local function LineOf(name)
			for _, item in ipairs(Rows(list.ranksView)) do
				if item.row.data and item.row.data.guid == GuidOf(name) then return item.row end
			end
			return nil
		end
		local function TipHas(owner, wanted)
			owner:GetScript("OnEnter")(owner)
			for _, said in ipairs(Vesna.env.GameTooltip.tooltipLines or {}) do
				if said == wanted then return true end
			end
			return false
		end
		check("the period's tooltip says what it is, the list shut", not TipHas(board.band.periods.buttons[2], L.RANKS_PERIOD_TIP)
			and TipHas(board.band.periods.buttons[2], Vesna.ns.UI.PeriodTip("last")))
		Click(list.filters.ranksButton)
		local issues = Vesna.ns.Ranks.Issues()
		local wanted = {}
		for index, issue in ipairs(issues) do wanted[index] = issue end
		table.sort(wanted, function(one, two)
			if one.wantIndex ~= two.wantIndex then return one.wantIndex < two.wantIndex end
			if one.haveIndex ~= two.haveIndex then return one.haveIndex < two.haveIndex end
			if one.name ~= two.name then return one.name < two.name end
			return one.guid < two.guid
		end)
		local shown, inOrder, kinds = Rows(list.ranksView), true, {}
		for index, item in ipairs(shown) do
			if not wanted[index] or item.row.data.guid ~= wanted[index].guid then inOrder = false end
			kinds[item.row.data.issue.kind] = true
		end
		check("the ranks to give: one line per character, in an officer's order: the rank to give, then the rank held, then the name",
			#shown == #issues and #issues >= 10 and inOrder and kinds.main and kinds.reroll and kinds.nomain
			and list.ranksView.caption.text == L.RANKS_TITLE_MANY:format(#issues)
			and list.filters.ranksButton.label.text == L.FILTER_RANKS_COUNT:format(#issues), #shown .. " of " .. #issues)
		check("the period's tooltip says the ranks to give ignore it, the list open", TipHas(board.band.periods.buttons[2], L.RANKS_PERIOD_TIP))
		local line = LineOf("Hollis Fenwick")
		check("a member without the addon on it: its name, its rank, the one expected, the note as the reason; its tooltip says how it is known",
			line ~= nil and line.cells[2].text.text == "Hollis Fenwick" and line.cells[3].text.text == "Prey"
			and line.cells[4].text.text == "Squire" and line.cells[5].text.text == L.RANKS_REASON_NOTE
			and TipHas(line, Vesna.ns.Ranks.Line(Vesna.ns.Ranks.Issue(GuidOf("Hollis Fenwick")))) and TipHas(line, L.RANKS_NO_ADDON))
		line = LineOf("Nell Harrow")
		check("a character with the addon: its player's name in its tooltip, the main by default as the reason of the main",
			line ~= nil and line.data.player == "Nell Gale" and TipHas(line, L.RANKS_PLAYER:format("Nell Gale"))
			and LineOf("Nell Gale").cells[5].text.text == L.RANKS_REASON_MAIN_DEFAULT and line.cells[5].text.text == L.RANKS_REASON_REROLL)
		local idle = LineOf("Ash Mallory")
		check("a character with no kill ever is on it", idle ~= nil and Vesna.ns.Stats.Character(GuidOf("Ash Mallory"), "all", "all").kills == 0)
		SetNote(GuidOf("Lark Dunmore"), "Reroll de Tobin Ash")
		check("a note written in the guild: the list made again at once, one line more, on the button too", LineOf("Lark Dunmore") ~= nil
			and #Rows(list.ranksView) == #issues + 1 and list.filters.ranksButton.label.text == L.FILTER_RANKS_COUNT:format(#issues + 1),
			#Rows(list.ranksView))
		SetNote(GuidOf("Lark Dunmore"), nil)
		check("the note taken away: its line goes", LineOf("Lark Dunmore") == nil and #Rows(list.ranksView) == #issues, #Rows(list.ranksView))
		Vesna.ns.Ranks.Set(5, nil, 1)
		advance(5)
		check("nobody to give a rank: the button says its name alone, the list says so",
			#Vesna.ns.Ranks.Issues() == 0 and list.filters.ranksButton.label.text == L.FILTER_RANKS and #Rows(list.ranksView) == 0
			and list.ranksView.empty.shown == true and list.ranksView.empty.text == L.RANKS_EMPTY
			and list.ranksView.caption.text == L.RANKS_TITLE_NONE and list.filters.count.shown ~= true and list.filters.reset.shown ~= true,
			tostring(list.ranksView.empty.text))
		Vesna.ns.Ranks.Set(3, 4, 1)
		advance(5)
		check("the rule back, the lines back", #Rows(list.ranksView) == #issues, #Rows(list.ranksView))
		Click(list.filters.ranksButton)
		Vesna.ns.UI.Hide()
	end
	GuildNotes()

	local errors = 0
	for _, client in ipairs(cast) do
		errors = errors + #(client.db().errors or {})
		if not pcall(Serialize, client.db()) then errors = errors + 1 end
	end
	check("this guild saved cleanly, with no error", errors == 0)
	for _, client in ipairs(cast) do
		if client.online then client.logout() end
	end
	Mock.SetGuildRoster(rosterBefore)
	RefreshRosters()
end
MainsByDefault()
end

--------------------------------------------------------------------------------
section("Nothing went wrong anywhere")
--------------------------------------------------------------------------------

for _, client in ipairs(Mock.clients) do
	if client.online then
		local errors = client.db().errors
		local first = errors[1] and (tostring(errors[1].where) .. ": " .. tostring(errors[1].message))
		check(client.name .. ": no error recorded", #errors == 0, first)
		local okSave, message = pcall(Serialize, client.db())
		check(client.name .. ": SavedVariables clean", okSave, message)
	end
end
-- 25000 since 1.0.0: one more member (an alt) and the time each member was
-- last heard from add about 700 bytes. 26000 since 1.0.1: when each member
-- last stated its profile, about 250 bytes. 32000 since 1.0.3: the kill
-- feed's eight last looks at its tab, about 1600 bytes, then about 2900
-- for the guild's rule on ranks, the profile of a member who just joined
-- and the kills and deaths that the checks of the feed's tab on request
-- and of its levels write to the journal. 32500 since 1.0.4: the guild's
-- announcements (an empty store, the setting and a few counters). 37000
-- since 1.0.7: three more deaths to pets, the trail of how their owners
-- were looked for, and its counters, about 450 bytes; seven deaths of the
-- checks of revives, and their counters, about 750 bytes; the deaths'
-- trail of what each recap said (ten entries) and the checks of deaths
-- after an enemy's hit, about 1600 bytes. 38500 also since 1.0.7: the sex
-- and guild of the enemies in kills and deaths, the week's book of enemy
-- guilds and their counters, about 700 bytes.
-- 39000 since 1.0.10: a death to a pet whose owner its tooltip named, and
-- one more death to a pet for the feed's score, with their counters,
-- about 300 bytes. 40500 also since 1.0.10: ten deaths to pets for the
-- strict rule of the recap, their counters and trail, about 1400 bytes.
-- 41200 since 1.0.12: the player key each member said last in a hello or
-- a presence message (playerKeys), about 350 bytes for the members heard.
-- 42200 since 1.0.14: its author's own level on each kill and death, and the
-- level each member has with since when it was seen, about 950 bytes.
check("the saved data stays small", #Serialize(A.db()) < 42200, #Serialize(A.db()))
check("records are stored as strings, not tables", (function()
	for _, entry in pairs(A.db().authors[Guid(1)].log) do
		if type(entry) ~= "string" then return false end
	end
	return true
end)())
check("the counters count", count(A.db().counters) > 5)

Mock.finish()
