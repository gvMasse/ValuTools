local E = unpack(ElvUI)
local VT = E:GetModule("ValuTools")
local Segments = VT.DamageMeterSegments
local DM = VT.DamageMeter
local Window, Num, Plain = DM.Window, DM.Num, DM.Plain

-- What hovering a bar shows (spells, or the last hits of a death) and the death recap link.

local MT = Enum.DamageMeterType
local Meter = C_DamageMeter
local issecretvalue = issecretvalue
local MAX_SPELLS = 12
local SPELL_ICON = "|T%s:14:14:0:0:64:64:5:59:5:59|t %s"

-- Plain, non-empty string or nil (fields here are cstrings that can be secret).
local function PlainText(s)
	if s == nil or issecretvalue(s) or s == "" then return nil end
	return s
end

local function ClassIcon(class)
	local atlas = GetClassAtlas and GetClassAtlas(class)
	return atlas and CreateAtlasMarkup(atlas, 14, 14) .. " " or ""
end

-- The unit a breakdown line is about, in its class color. With an icon only when it has no other.
local function UnitLabel(details, needsIcon)
	local unit = details and PlainText(details.unitName)
	if not unit then return nil end
	unit = Ambiguate(unit, "short")
	local class = PlainText(details.unitClassFilename)
	if not class then return unit end
	local color = RAID_CLASS_COLORS[class]
	if color then unit = color:WrapTextInColorCode(unit) end
	return needsIcon and ClassIcon(class) .. unit or unit
end

local function SpellInfo(spellID)
	if not spellID or spellID == 0 then return nil end
	return PlainText(C_Spell.GetSpellName(spellID)), C_Spell.GetSpellTexture(spellID)
end

-- Label + icon for one breakdown line, named the way Blizzard's own meter does
-- (DamageMeterSpellEntryMixin:GetNameText): "Spell (Pet)" for a pet's spell, "Spell (Unit)"
-- when another unit is the subject, and the unit alone when there is no spell. Enemy Damage
-- Taken lines are per attacker and often carry no spell at all - reading only the spell name
-- turned every one of them into "Unknown".
local function SpellLineLabel(s)
	local spellName, icon = SpellInfo(s.spellID)
	local creature = PlainText(s.creatureName)
	if not spellName then
		return UnitLabel(s.combatSpellDetails, not icon) or creature or _G.UNKNOWN, icon
	end
	local subject = creature or UnitLabel(s.combatSpellDetails)
	return subject and ("%s (%s)"):format(spellName, subject) or spellName, icon
end

-- Death rows: the last hits from Blizzard's death recap (C_DeathRecap, events newest first, the
-- killing blow at index 1), the way Blizzard's recap window reads them. Out of combat only, and
-- every number is checked with issecretvalue before Lua touches it.
local DEATH_RECAP_LINES = 8

local function RecapEvents(recapID)
	if not recapID or recapID == 0 or not C_DeathRecap then return nil end
	local ok, events = pcall(C_DeathRecap.GetRecapEvents, recapID)
	if not ok or type(events) ~= "table" or #events == 0 then return nil end
	return events
end

local function EnvironmentName(ev)
	local env = Plain(ev.environmentalType)
	return env and _G["ACTION_ENVIRONMENTAL_DAMAGE_" .. env:upper()] or env
end

local function HitName(ev, spellID)
	local event = Plain(ev.event)
	if event == "SWING_DAMAGE" then return _G.ACTION_SWING or "Melee" end
	local name = Plain(ev.spellName)
	if event == "ENVIRONMENTAL_DAMAGE" then name = EnvironmentName(ev) end
	return name or (SpellInfo(spellID)) or _G.UNKNOWN
end

local function CasterName(ev)
	if Plain(ev.hideCaster) then return nil end
	local caster = PlainText(ev.sourceName)
	return caster and Ambiguate(caster, "short")
end

local function HitLabel(ev, isKillingBlow)
	local spellID = Plain(ev.spellId)
	local label = HitName(ev, spellID)
	local _, icon = SpellInfo(spellID)
	if icon then label = SPELL_ICON:format(icon, label) end
	local caster = CasterName(ev)
	if caster then label = ("%s |cff999999(%s)|r"):format(label, caster) end
	return isKillingBlow and "|cffff5555x|r " .. label or label
end

local function DamageText(amount, overkill)
	local text = amount and ("-" .. Num(amount)) or ""
	if not overkill or overkill <= 0 then return text end
	return ("%s |cffff5555(%s overkill)|r"):format(text, Num(overkill))
end

local function HitAmount(ev, maxHealth, deathTime)
	local hp, ts = Plain(ev.currentHP), Plain(ev.timestamp) or deathTime
	local text = DamageText(Plain(ev.amount), Plain(ev.overkill))
	if hp and maxHealth > 0 then
		text = ("%s |cffffd100%d%%|r"):format(text, math.floor(hp / maxHealth * 100))
	end
	if deathTime > ts then text = ("%s |cff999999-%.1fs|r"):format(text, deathTime - ts) end
	return text
end

local function LastTime(events)
	local last = 0
	for _, ev in ipairs(events) do
		last = math.max(last, Plain(ev.timestamp) or 0)
	end
	return last
end

local function MaxHealth(recapID)
	local ok, maxHealth = pcall(C_DeathRecap.GetRecapMaxHealth, recapID)
	return ok and Plain(maxHealth) or 0
end

local function ShortName(name) return name and Ambiguate(name, "short") or "" end

local function DeathTooltip(bar, entry)
	local events = RecapEvents(entry.deathRecapID)
	if not events then return end
	local maxHealth, deathTime = MaxHealth(entry.deathRecapID), LastTime(events)
	local title = ShortName(Plain(entry.name)) .. " - " .. (_G.DEATH_RECAP_TITLE or "Death Recap")
	GameTooltip:SetOwner(bar, "ANCHOR_LEFT")
	GameTooltip:AddLine(title, 1, 1, 1)
	for i = 1, math.min(#events, DEATH_RECAP_LINES) do
		local left, right = HitLabel(events[i], i == 1), HitAmount(events[i], maxHealth, deathTime)
		GameTooltip:AddDoubleLine(left, right, 1, 1, 1, 1, 1, 1)
	end
	GameTooltip:AddLine(" ")
	GameTooltip:AddLine("Left-click: Death Recap link in chat", 0.6, 0.6, 0.6)
	GameTooltip:Show()
end

local function HasRecap(recapID)
	local ok, has = pcall(C_DeathRecap.HasRecapEvents, recapID)
	return ok and Plain(has)
end

-- Opening DeathRecapFrame from addon code would leave its data tainted (its own entry tooltips
-- then throw on secret numbers, the LootRollHistory lesson). Printing Blizzard's own recap link
-- lets the click go through Blizzard's link handler instead.
function DM.PrintDeathRecapLink(entry)
	local recapID = entry and entry.deathRecapID or 0
	if recapID == 0 or not C_DeathRecap then return end
	if not HasRecap(recapID) then
		E:Print("Damage Meter: no death recap for this death anymore.")
		return
	end
	local ok, link = pcall(C_DeathRecap.GetRecapLink, recapID)
	local who = Plain(entry.name)
	if ok and PlainText(link) then E:Print((who and ShortName(who) .. ": " or "") .. link) end
end

function Window:FetchSource(guid, creature)
	local cfg = self:Config()
	if self.shownFight then
		return Segments.JoinSource(self.shownFight, cfg.meterType, guid, creature)
	end
	local fetch, segment = Meter.GetCombatSessionSourceFromType, cfg.sessionType
	if self.shownID then
		fetch, segment = Meter.GetCombatSessionSourceFromID, self.shownID
	end
	local ok, source = pcall(fetch, segment, cfg.meterType, guid, creature)
	return ok and source or nil
end

local function AddSpells(spells, total)
	for i = 1, math.min(#spells, MAX_SPELLS) do
		local s = spells[i]
		local amount = s.totalAmount
		if issecretvalue(amount) or issecretvalue(s.spellID) then break end
		local name, icon = SpellLineLabel(s)
		if icon then name = SPELL_ICON:format(icon, name) end
		local value = ("%s (%.1f%%)"):format(Num(amount), amount / math.max(total, 1) * 100)
		GameTooltip:AddDoubleLine(name, value, 1, 1, 1, 1, 1, 1)
	end
end

-- Nothing in combat: who it is and what they did are secret then.
local function PlainSpells(win, entry)
	local guid, creature = entry.sourceGUID, entry.sourceCreatureID
	if issecretvalue(guid) or issecretvalue(creature) then return nil end
	local source = win:FetchSource(guid, creature)
	if not source or issecretvalue(source.totalAmount) then return nil end
	return source.combatSpells, source.totalAmount
end

local function SpellTooltip(win, bar, entry)
	if issecretvalue(entry.name) then return end
	local spells, total = PlainSpells(win, entry)
	if not spells or #spells == 0 then return end
	GameTooltip:SetOwner(bar, "ANCHOR_LEFT")
	GameTooltip:AddLine(ShortName(entry.name), 1, 1, 1)
	AddSpells(spells, total)
	GameTooltip:Show()
end

function Window:BarTooltip(bar)
	local entry = bar.entry
	if not entry or DM.testMode or InCombatLockdown() or not Meter then return end
	if self:Config().meterType == MT.Deaths then
		DeathTooltip(bar, entry)
	else
		SpellTooltip(self, bar, entry)
	end
end
