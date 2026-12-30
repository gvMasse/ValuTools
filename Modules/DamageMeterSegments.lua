local E, L, V = unpack(ElvUI) -- luacheck: ignore 211/L
local VT = E:GetModule("ValuTools")

-- The game starts a new segment when you die, even in the middle of a boss fight, and has no function
-- to join two. So we note which segments a boss encounter went through and add them up ourselves.
-- Amounts are secret in combat and can't be added then: Join returns nil and the caller shows the
-- game's own segment until the values are plain again.

-- Kept in the character's settings only so a /reload doesn't split the fights again. The ids mean
-- nothing after a logout.
V.ValuTools = V.ValuTools or {}
V.ValuTools.damageMeterFights = {}

local Segments = {}
VT.DamageMeterSegments = Segments

local Meter = C_DamageMeter
local issecretvalue = issecretvalue

-- The segment that was running before the pull can still get a last update just after it.
local PULL_GRACE = 1

-- A fight is a list of segment ids, oldest first, with its start time and, once over, its length.
local fightOf = {} -- [segment id] = the fight
local joined = {} -- [fight] = { [meter type] = joined session }
local openFight
local lastID

local function Fights() return E.private.ValuTools.damageMeterFights end

-- The game's segments, oldest first.
local function Listed()
	local ok, list = pcall(Meter.GetAvailableCombatSessions)
	return ok and list or {}
end

local function IsPlainNumber(v) return not issecretvalue(v) and type(v) == "number" end

function Segments.Reset()
	wipe(Fights())
	wipe(fightOf)
	wipe(joined)
	lastID = nil
	if openFight then Segments.StartFight() end
end

function Segments.Restore(isReload)
	if not isReload then
		openFight = nil
		return Segments.Reset()
	end
	local list = Listed()
	lastID = #list > 0 and list[#list].sessionID or nil
	for _, fight in ipairs(Fights()) do
		for _, id in ipairs(fight) do
			fightOf[id] = fight
		end
	end
	if VT.API.IsEncounterInProgress() then openFight = Fights()[#Fights()] end
end

function Segments.StartFight()
	openFight = { start = GetTime() }
	table.insert(Fights(), openFight)
end

function Segments.EndFight()
	if openFight and openFight.start then openFight.length = GetTime() - openFight.start end
	if openFight and #openFight < 2 then
		local fights = Fights()
		if fights[#fights] == openFight then table.remove(fights) end
		if openFight[1] then fightOf[openFight[1]] = nil end
	end
	openFight = nil
end

-- Called for every meter update; 0 is the Overall segment.
function Segments.Note(id)
	if not IsPlainNumber(id) or id == 0 then return end
	lastID = id
	local fight = fightOf[id]
	if fight then
		joined[fight] = nil
	elseif openFight and GetTime() - (openFight.start or 0) >= PULL_GRACE then
		openFight[#openFight + 1] = id
		fightOf[id] = openFight
	end
end

-- The fight a segment belongs to, or nil when the game kept that fight in one piece.
-- Without an id: the fight of the newest segment.
function Segments.FightOf(id)
	local fight = fightOf[id or lastID or 0]
	return fight and #fight > 1 and fight or nil
end

function Segments.SameFight(a, b)
	if a == b then return true end
	local fight = Segments.FightOf(a)
	return fight ~= nil and fight == Segments.FightOf(b)
end

local function ListedDurations()
	local durations = {}
	for _, s in ipairs(Listed()) do
		if IsPlainNumber(s.durationSeconds) then durations[s.sessionID] = s.durationSeconds end
	end
	if lastID and not durations[lastID] then
		local ok, d = pcall(Meter.GetSessionDurationSeconds, Enum.DamageMeterSessionType.Current)
		if ok and IsPlainNumber(d) then durations[lastID] = d end
	end
	return durations
end

-- Seconds of the whole fight and of each piece, or nil when one is unknown. After a wipe the last
-- piece keeps counting until the next pull, so the total stops at the length of the encounter.
function Segments.Duration(fight)
	local total, durations = 0, ListedDurations()
	for _, id in ipairs(fight) do
		if not durations[id] then return nil end
		total = total + durations[id]
	end
	return math.min(total, fight.length or total), durations
end

local function CopyOf(source)
	local copy = {}
	for key, value in pairs(source) do
		copy[key] = value
	end
	return copy
end

local function ByAmount(a, b) return a.totalAmount > b.totalAmount end

-- Adds up the rows of several lists that have the same key. nil as soon as one is secret.
local function AddUp(lists, keyOf)
	local rows, byKey, total = {}, {}, 0
	for _, list in ipairs(lists) do
		for _, source in ipairs(list) do
			local key = keyOf(source)
			if not key or not IsPlainNumber(source.totalAmount) then return nil end
			local row = byKey[key]
			if row then
				row.totalAmount = row.totalAmount + source.totalAmount
			else
				row = CopyOf(source)
				byKey[key] = row
				rows[#rows + 1] = row
			end
			total = total + source.totalAmount
		end
	end
	table.sort(rows, ByAmount)
	return rows, total
end

local function SourceKey(source)
	local guid, creature, name = source.sourceGUID, source.sourceCreatureID, source.name
	if issecretvalue(guid) or issecretvalue(creature) or issecretvalue(name) then return nil end
	return guid or creature or name
end

local function SpellKey(spell)
	local details = spell.combatSpellDetails
	local unit = details and details.unitName
	local id, creature = spell.spellID, spell.creatureName
	if issecretvalue(id) or issecretvalue(creature) or issecretvalue(unit) then return nil end
	return ("%s|%s|%s"):format(tostring(id), creature or "", unit or "")
end

local function JoinAmounts(parts, duration)
	local lists = {}
	for i, part in ipairs(parts) do
		lists[i] = part.combatSources
	end
	local rows, total = AddUp(lists, SourceKey)
	if not rows then return nil end
	for _, row in ipairs(rows) do
		row.amountPerSecond = row.totalAmount / math.max(duration, 1)
	end
	return {
		combatSources = rows,
		totalAmount = total,
		maxAmount = rows[1] and rows[1].totalAmount or 0,
	}
end

-- One row per death, newest first like the game's list. Its times count from the start of the piece.
local function JoinDeaths(parts, fight, durations)
	local rows, before = {}, 0
	for i, part in ipairs(parts) do
		for n = #part.combatSources, 1, -1 do
			local row = CopyOf(part.combatSources[n])
			if not IsPlainNumber(row.deathTimeSeconds) then return nil end
			row.deathTimeSeconds = row.deathTimeSeconds + before
			table.insert(rows, 1, row)
		end
		before = before + durations[fight[i]]
	end
	return { combatSources = rows, totalAmount = #rows, maxAmount = 1 }
end

local function BuildJoined(fight, meterType)
	local duration, durations = Segments.Duration(fight)
	if not duration then return nil end
	local parts = {}
	for i, id in ipairs(fight) do
		local ok, session = pcall(Meter.GetCombatSessionFromID, id, meterType)
		if not ok or not session or issecretvalue(session.totalAmount) then return nil end
		parts[i] = session
	end
	if meterType == Enum.DamageMeterType.Deaths then return JoinDeaths(parts, fight, durations) end
	return JoinAmounts(parts, duration)
end

-- The whole fight in the shape of the game's own session, or nil while it can't be added up.
function Segments.Join(fight, meterType)
	local cache = joined[fight]
	if cache and cache[meterType] then return cache[meterType] end
	local session = BuildJoined(fight, meterType)
	if session then
		joined[fight] = cache or {}
		joined[fight][meterType] = session
	end
	return session
end

-- The spells of one source over the whole fight.
function Segments.JoinSource(fight, meterType, guid, creature)
	local lists = {}
	for _, id in ipairs(fight) do
		local ok, source = pcall(Meter.GetCombatSessionSourceFromID, id, meterType, guid, creature)
		if ok and source then lists[#lists + 1] = source.combatSpells end
	end
	local spells, total = AddUp(lists, SpellKey)
	return spells and { combatSpells = spells, totalAmount = total } or nil
end

local function IsUnnamed(s) return not issecretvalue(s.name) and (s.name or "") == "" end

-- The game also makes segments out of nothing, mostly right after a fight: no enemy, so no name, and
-- no damage done. Some last a few seconds.
local function IsNothing(s)
	if not IsUnnamed(s) then return false end
	local ok, session =
		pcall(Meter.GetCombatSessionFromID, s.sessionID, Enum.DamageMeterType.DamageDone)
	local total = ok and session and session.totalAmount
	return not (IsPlainNumber(total) and total > 0)
end

-- The segment to show as the current one when the game's own holds nothing: the last real one.
function Segments.StandIn()
	if InCombatLockdown() then return nil end
	local list = Listed()
	for i = #list, 1, -1 do
		if not IsNothing(list[i]) then return i < #list and list[i].sessionID or nil end
	end
	return nil
end

local function MenuEntry(s)
	local duration = IsPlainNumber(s.durationSeconds) and s.durationSeconds or nil
	return { id = s.sessionID, name = s.name, duration = duration }
end

-- What the segments menu lists, newest first: { id, name, duration }. A joined fight is there once,
-- segments made of nothing are not.
function Segments.List(limit)
	local list = Listed()
	local entries, listed = {}, {}
	for i = #list, 1, -1 do
		if #entries >= limit then break end
		local fight = Segments.FightOf(list[i].sessionID)
		if not (fight and listed[fight]) and not IsNothing(list[i]) then
			local entry = MenuEntry(list[i])
			if fight then
				listed[fight] = true
				entry.duration = Segments.Duration(fight)
			end
			entries[#entries + 1] = entry
		end
	end
	return entries
end
