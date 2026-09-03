local E, L, V, P, G = unpack(ElvUI)
local VT = E:GetModule("ValuTools")

----------------------------------------------------------------
-- Tracked spells: spellID → baseCooldown (seconds)
-- Major defensives and utility CDs worth tracking in group content.
----------------------------------------------------------------
local TRACKED_SPELLS = {
	-- ── Death Knight ──────────────────────────────────────────
	[48792] = 180, -- Icebound Fortitude
	[55233] = 120, -- Vampiric Blood
	[49028] = 120, -- Dancing Rune Weapon
	-- ── Demon Hunter ──────────────────────────────────────────
	[196718] = 180, -- Darkness
	[212800] = 120, -- Blur
	[187827] = 180, -- Metamorphosis (Vengeance)
	-- ── Druid ─────────────────────────────────────────────────
	[22812] = 60, -- Barkskin
	[61336] = 120, -- Survival Instincts
	[740] = 180, -- Tranquility
	[33891] = 180, -- Incarnation: Tree of Life
	-- ── Evoker ────────────────────────────────────────────────
	[363916] = 120, -- Obsidian Scales
	[374348] = 90, -- Renewing Blaze
	-- ── Hunter ────────────────────────────────────────────────
	[186265] = 120, -- Aspect of the Turtle
	[264735] = 120, -- Survival of the Fittest
	-- ── Mage ──────────────────────────────────────────────────
	[45438] = 240, -- Ice Block
	[110959] = 240, -- Greater Invisibility
	-- ── Monk ──────────────────────────────────────────────────
	[115203] = 120, -- Fortifying Brew
	[116849] = 120, -- Life Cocoon        (external: cast on target)
	[122278] = 90, -- Dampen Harm
	[122783] = 90, -- Diffuse Magic
	-- ── Paladin ───────────────────────────────────────────────
	[642] = 300, -- Divine Shield
	[498] = 60, -- Divine Protection
	[1022] = 300, -- Blessing of Protection (external: cast on target)
	[633] = 600, -- Lay on Hands
	[31821] = 180, -- Aura Mastery
	[6940] = 120, -- Blessing of Sacrifice (external: cast on target)
	[31850] = 60, -- Ardent Defender
	-- ── Priest ────────────────────────────────────────────────
	[33206] = 180, -- Pain Suppression       (external: cast on target)
	[47788] = 480, -- Guardian Spirit        (external: cast on target)
	[62618] = 180, -- Power Word: Barrier
	[64843] = 180, -- Divine Hymn
	[19236] = 90, -- Desperate Prayer
	-- ── Rogue ─────────────────────────────────────────────────
	[31224] = 90, -- Cloak of Shadows
	[5277] = 120, -- Evasion
	-- ── Shaman ────────────────────────────────────────────────
	[108271] = 90, -- Astral Shift
	[108281] = 120, -- Ancestral Guidance
	[98008] = 180, -- Spirit Link Totem
	[207399] = 120, -- Ancestral Protection Totem
	-- ── Warlock ───────────────────────────────────────────────
	[104773] = 180, -- Unending Resolve
	[108416] = 60, -- Dark Pact
	-- ── Warrior ───────────────────────────────────────────────
	[871] = 240, -- Shield Wall
	[12975] = 180, -- Last Stand
	[97462] = 180, -- Rallying Cry
	[118038] = 45, -- Die by the Sword
}

-- Spells cast on OTHER players (aura appears on recipient, not the caster).
-- When detected, we attribute the CD to the caster via lastCastTime evidence.
local EXTERNAL_SPELLS = {
	[47788] = true, -- Guardian Spirit  (Holy Priest)
	[33206] = true, -- Pain Suppression (Disc Priest)
	[1022] = true, -- Blessing of Protection (Paladin)
	[6940] = true, -- Blessing of Sacrifice  (Paladin)
	[116849] = true, -- Life Cocoon (Mistweaver Monk)
}

-- Reverse map: spellName → spellID for name-based identification.
-- Used when auraData.spellId is tainted for party member auras in 12.x.
local TRACKED_SPELL_NAMES = {} -- spellName → spellID

local function BuildTrackedNameMap()
	wipe(TRACKED_SPELL_NAMES)
	if not (C_Spell and C_Spell.GetSpellInfo) then return end
	for spellID in pairs(TRACKED_SPELLS) do
		local ok, si = pcall(C_Spell.GetSpellInfo, spellID)
		if ok and si and si.name and si.name ~= "" then TRACKED_SPELL_NAMES[si.name] = spellID end
	end
end

----------------------------------------------------------------
-- Defaults
----------------------------------------------------------------
P.ValuTools.partyCooldowns = {
	enable = false,
	ignoreSelf = false,
	numIcons = 3,
	iconSize = 20,
	gap = 2,
	attachSide = "RIGHT",
	direction = "DOWN",
	xOffset = 2,
	yOffset = 0,
}

----------------------------------------------------------------
-- Module state
----------------------------------------------------------------
-- pcCDData[unit] = array of {spellID, startTime, duration, iconID}
-- Newest at index 1.  Max numIcons entries kept.
local pcCDData = {}
local pcContainers = {} -- unit → container frame
local pcTicker
local RecordCD -- forward declaration

local PARTY_UNITS = { "player", "party1", "party2", "party3", "party4" }
local PARTY_UNIT_SET = { player = true, party1 = true, party2 = true, party3 = true, party4 = true }

local pcFrameCache = {} -- unit → ElvUI unit frame

-- Aura-instance tracking (MiniCC pattern).
-- Prevents re-recording the same active buff on repeated UNIT_AURA fires.
-- trackedInstances[unit][instanceID] = spellID
local trackedInstances = {}

-- Evidence timestamps for external-spell caster attribution.
-- lastCastTime[unit] = timestamp of the most recent UNIT_SPELLCAST_SUCCEEDED.
local lastCastTime = {}

local EVIDENCE_WINDOW = 0.15 -- 150ms window (matches MiniCC castWindow)

local function GetDB() return E.db.ValuTools and E.db.ValuTools.partyCooldowns end

local function IsEnabled()
	local db = GetDB()
	return db and db.enable
end

----------------------------------------------------------------
-- Frame cache helpers (unchanged from previous version)
----------------------------------------------------------------
local function FindPartyFrameForUnit(unit)
	-- Search a header's direct children for a button whose unit token matches.
	-- Does NOT check IsVisible() — party buttons may be hidden when the slot is empty.
	local function searchHeader(header)
		if not header then return nil end
		for _, child in ipairs({ header:GetChildren() }) do
			if child and child.unit and UnitExists(child.unit) then
				local ok2, same = pcall(UnitIsUnit, child.unit, unit)
				if ok2 and same then return child end
			end
		end
		return nil
	end

	-- 1. Party group header first: handles party1-4 AND player-in-party (most common
	--    ElvUI party-mode setup where ElvUF_Player is hidden inside the group).
	local found = searchHeader(_G["ElvUF_PartyGroup1"])
	if found then return found end

	-- 2. All UF.headers groups (handles raid-wide-sorting and multi-group configs).
	local ok, UF = pcall(E.GetModule, E, "UnitFrames")
	if ok and UF and UF.headers and UF.headers["party"] then
		local hdr = UF.headers["party"]
		local hFound = searchHeader(hdr)
		if hFound then return hFound end
		if hdr.groups then
			for _, grp in ipairs(hdr.groups) do
				local gFound = searchHeader(grp)
				if gFound then return gFound end
			end
		end
	end

	-- 3. Named buttons (SecureGroupHeaderTemplate fallback).
	for i = 1, 5 do
		local btn = _G["ElvUF_PartyGroup1UnitButton" .. i]
		if btn and btn.unit and UnitExists(btn.unit) then
			local ok2, same = pcall(UnitIsUnit, btn.unit, unit)
			if ok2 and same then return btn end
		end
	end

	-- 4. Last resort: ElvUI UF module's direct unit reference (ElvUF_Player etc.).
	--    Only used when the unit isn't in a party group (e.g. solo testing).
	if ok and UF and UF.units and UF.units[unit] then return UF.units[unit] end

	return nil
end

local function BuildFrameCache()
	wipe(pcFrameCache)
	for _, unit in ipairs(PARTY_UNITS) do
		if UnitExists(unit) then
			local f = FindPartyFrameForUnit(unit)
			if f then pcFrameCache[unit] = f end
		end
	end
end

----------------------------------------------------------------
-- Icon slot helpers (unchanged)
----------------------------------------------------------------
local MAX_SLOTS = 10

local function GetOrCreateSlot(container, idx)
	if not container.slots[idx] then
		local s = CreateFrame("Frame", nil, container)
		s:SetSize(20, 20)

		local border = s:CreateTexture(nil, "BACKGROUND")
		border:SetColorTexture(0, 0, 0, 1)
		border:SetPoint("TOPLEFT", s, "TOPLEFT", -1, 1)
		border:SetPoint("BOTTOMRIGHT", s, "BOTTOMRIGHT", 1, -1)
		s.vtBorder = border

		local tex = s:CreateTexture(nil, "ARTWORK")
		tex:SetAllPoints(s)
		tex:SetTexCoord(unpack(E.TexCoords))
		s.vtTex = tex

		local cd = CreateFrame("Cooldown", nil, s, "CooldownFrameTemplate")
		cd:SetAllPoints(s)
		cd:SetDrawSwipe(true)
		cd:SetDrawEdge(false)
		cd:SetDrawBling(false)
		cd:SetHideCountdownNumbers(true) -- suppress Blizzard's built-in "21 s" text
		cd.noOCC = true -- prevent OmniCC / third-party cooldown text addons
		s.vtCD = cd

		-- Parent vtTimerFS to cd, not s.  cd (CooldownFrame) is a child of s and
		-- renders on top of s's own layers, so a FontString on s's OVERLAY would be
		-- hidden behind cd.  Parenting to cd places it in cd's OVERLAY, above the swipe.
		local timerText = cd:CreateFontString(nil, "OVERLAY")
		timerText:SetFont(E.media.normFont, 10, "OUTLINE")
		timerText:SetPoint("CENTER", cd, "CENTER", 0, 0)
		timerText:Hide()
		s.vtTimerFS = timerText

		s:Hide()
		container.slots[idx] = s
	end
	return container.slots[idx]
end

----------------------------------------------------------------
-- Container positioning (unchanged)
----------------------------------------------------------------
local function PositionContainer(container, db, partyFrame)
	local side = db.attachSide or "RIGHT"
	local xOff = db.xOffset or 2
	local yOff = db.yOffset or 0
	local sz = math.max(4, db.iconSize or 20)
	local gap = math.max(0, db.gap or 2)
	local n = math.max(1, math.min(MAX_SLOTS, db.numIcons or 3))
	local dir = db.direction or "DOWN"

	local cw, ch
	if dir == "RIGHT" or dir == "LEFT" then
		cw = n * sz + (n - 1) * gap
		ch = sz
	else
		cw = sz
		ch = n * sz + (n - 1) * gap
	end
	container:SetSize(cw, ch)

	container:ClearAllPoints()
	if side == "RIGHT" then
		container:SetPoint("LEFT", partyFrame, "RIGHT", xOff, yOff)
	elseif side == "LEFT" then
		container:SetPoint("RIGHT", partyFrame, "LEFT", xOff, yOff)
	elseif side == "TOP" then
		container:SetPoint("BOTTOM", partyFrame, "TOP", xOff, yOff)
	else -- BOTTOM
		container:SetPoint("TOP", partyFrame, "BOTTOM", xOff, yOff)
	end
end

----------------------------------------------------------------
-- Slot layout (unchanged)
----------------------------------------------------------------
local function RefreshContainerSlots(unit, db)
	local container = pcContainers[unit]
	if not container then return end

	local sz = math.max(4, db.iconSize or 20)
	local gap = math.max(0, db.gap or 2)
	local n = math.max(1, math.min(MAX_SLOTS, db.numIcons or 3))
	local dir = db.direction or "DOWN"
	local now = GetTime()
	local data = pcCDData[unit] or {}

	for i = 1, n do
		local slot = GetOrCreateSlot(container, i)
		local entry = data[i]

		slot:SetSize(sz, sz)
		slot:ClearAllPoints()
		if i == 1 then
			slot:SetPoint("TOPLEFT", container, "TOPLEFT", 0, 0)
		else
			local prev = container.slots[i - 1]
			if dir == "RIGHT" then
				slot:SetPoint("TOPLEFT", prev, "TOPRIGHT", gap, 0)
			elseif dir == "LEFT" then
				slot:SetPoint("TOPRIGHT", prev, "TOPLEFT", -gap, 0)
			elseif dir == "DOWN" then
				slot:SetPoint("TOPLEFT", prev, "BOTTOMLEFT", 0, -gap)
			else -- UP
				slot:SetPoint("BOTTOMLEFT", prev, "TOPLEFT", 0, gap)
			end
		end

		if entry then
			if entry.iconID then slot.vtTex:SetTexture(entry.iconID) end
			local remain = math.max(0, entry.startTime + entry.duration - now)
			if remain > 0 then
				slot.vtTex:SetDesaturated(true)
				slot.vtTex:SetVertexColor(0.6, 0.6, 0.6, 1)
				slot.vtCD:SetCooldown(entry.startTime, entry.duration)
				if slot.vtTimerFS then
					if remain > 60 then
						slot.vtTimerFS:SetText(string.format("%dm", math.floor(remain / 60)))
					elseif remain > 3 then
						slot.vtTimerFS:SetText(string.format("%d", math.ceil(remain)))
					else
						slot.vtTimerFS:SetText(string.format("%.1f", remain))
					end
					slot.vtTimerFS:Show()
				end
			else
				slot.vtTex:SetDesaturated(false)
				slot.vtTex:SetVertexColor(1, 1, 1, 1)
				slot.vtCD:SetCooldown(0, 0)
				if slot.vtTimerFS then slot.vtTimerFS:Hide() end
			end
			slot:Show()
		else
			slot:Hide()
			if slot.vtTimerFS then slot.vtTimerFS:Hide() end
		end
	end

	for i = n + 1, MAX_SLOTS do
		local slot = container.slots[i]
		if slot then slot:Hide() end
	end
end

local function FindPartyFrame(unit)
	local f = pcFrameCache[unit]
	if f then return f end
	BuildFrameCache()
	return pcFrameCache[unit]
end

local function SetupContainer(unit, db)
	local partyFrame = FindPartyFrame(unit)
	if not partyFrame then return end
	if not pcContainers[unit] then
		local c = CreateFrame("Frame", nil, partyFrame)
		c.slots = {}
		pcContainers[unit] = c
	end
	local container = pcContainers[unit]
	-- Reparent if the unit frame changed (roster shuffle / frame recreation)
	if container:GetParent() ~= partyFrame then container:SetParent(partyFrame) end
	PositionContainer(container, db, partyFrame)
	RefreshContainerSlots(unit, db)
	container:Show()
end

local function SetupAllContainers()
	local db = GetDB()
	if not db or not db.enable then return end
	for _, unit in ipairs(PARTY_UNITS) do
		if unit == "player" and db.ignoreSelf then
			local c = pcContainers[unit]
			if c then c:Hide() end
		else
			SetupContainer(unit, db)
		end
	end
end

local function HideAllContainers()
	for _, c in pairs(pcContainers) do
		c:Hide()
	end
end

----------------------------------------------------------------
-- RecordCD — start / refresh a cooldown entry for a unit
----------------------------------------------------------------
RecordCD = function(unit, spellID, duration)
	if not pcCDData[unit] then pcCDData[unit] = {} end
	local data = pcCDData[unit]
	local iconID = nil
	if C_Spell and C_Spell.GetSpellInfo then
		local ok, si = pcall(C_Spell.GetSpellInfo, spellID)
		if ok and si then iconID = si.iconID end
	end

	-- Update existing entry in-place and move to front
	for i, entry in ipairs(data) do
		if entry.spellID == spellID then
			entry.startTime = GetTime()
			entry.duration = duration
			table.remove(data, i)
			table.insert(data, 1, entry)
			return
		end
	end

	table.insert(data, 1, { spellID = spellID, startTime = GetTime(), duration = duration, iconID = iconID })

	local db = GetDB()
	local n = db and math.max(1, math.min(MAX_SLOTS, db.numIcons or 3)) or 3
	while #data > n do
		data[#data] = nil
	end
end

----------------------------------------------------------------
-- Aura identification helpers (MiniCC-inspired)
----------------------------------------------------------------

-- Find which party unit most recently cast a spell, within EVIDENCE_WINDOW.
-- Used to attribute external defensive CDs (Pain Suppression, BoP, etc.)
-- to the caster rather than the recipient.
local function FindCasterUnit(recipientUnit, detectionTime)
	local bestUnit = nil
	local bestDiff = math.huge
	for _, u in ipairs(PARTY_UNITS) do
		if u ~= recipientUnit and lastCastTime[u] then
			local diff = math.abs(lastCastTime[u] - detectionTime)
			if diff <= EVIDENCE_WINDOW and diff < bestDiff then
				bestUnit = u
				bestDiff = diff
			end
		end
	end
	return bestUnit
end

----------------------------------------------------------------
-- Core aura scan (MiniCC instance-ID pattern)
-- Scans the unit's HELPFUL auras for tracked spells.
-- Records instance IDs to avoid double-counting repeated UNIT_AURA fires.
-- Calls RecordCD immediately when a new tracked aura appears.
----------------------------------------------------------------
local function ScanUnitAuras(unit, now, db)
	if not trackedInstances[unit] then trackedInstances[unit] = {} end
	if not (C_UnitAuras and C_UnitAuras.GetAuraDataBySpellID) then return end

	for spellID, cd in pairs(TRACKED_SPELLS) do
		local ok, aura = pcall(C_UnitAuras.GetAuraDataBySpellID, unit, spellID, "HELPFUL")
		if ok and aura and aura.auraInstanceID then
			local id = aura.auraInstanceID
			if not trackedInstances[unit][id] then
				trackedInstances[unit][id] = spellID
				if EXTERNAL_SPELLS[spellID] then
					-- Attribute to the caster, not the recipient
					local caster = FindCasterUnit(unit, now) or unit
					RecordCD(caster, spellID, cd)
					local container = pcContainers[caster]
					if container and container:IsShown() then RefreshContainerSlots(caster, db) end
				else
					RecordCD(unit, spellID, cd)
					local container = pcContainers[unit]
					if container and container:IsShown() then RefreshContainerSlots(unit, db) end
				end
			end
		end
	end
end

-- Purge instance IDs that are no longer active (called on full updates
-- or when an instance ID disappears from removedAuraInstanceIDs).
local function PurgeRemovedInstances(unit, removedIds)
	if not trackedInstances[unit] then return end
	if removedIds then
		for _, id in ipairs(removedIds) do
			trackedInstances[unit][id] = nil
		end
	else
		-- Full rebuild: clear all and let ScanUnitAuras re-populate
		wipe(trackedInstances[unit])
	end
end

----------------------------------------------------------------
-- AuraBody — UNIT_AURA handler (MiniCC pattern)
-- Uses updateInfo for efficient incremental processing:
--   • removedAuraInstanceIDs → evicts stale instance-ID records
--   • addedAuras / full update → triggers ScanUnitAuras to discover new buffs
----------------------------------------------------------------
local function AuraBody(unit, updateInfo)
	if not IsEnabled() then return end
	if not PARTY_UNIT_SET[unit] then return end
	local db = GetDB()
	if not db then return end
	if unit == "player" and db.ignoreSelf then return end

	local now = GetTime()

	-- Evict removed instance IDs so ScanUnitAuras will re-detect on re-cast
	if updateInfo and not updateInfo.isFullUpdate and updateInfo.removedAuraInstanceIDs then
		PurgeRemovedInstances(unit, updateInfo.removedAuraInstanceIDs)
	elseif not updateInfo or updateInfo.isFullUpdate then
		PurgeRemovedInstances(unit, nil) -- full rebuild
	end

	-- Always scan — instance IDs in trackedInstances prevent double-recording.
	-- addedAuras may be nil even when new auras are present; scanning every time
	-- ensures we don't miss a defensive cast.
	ScanUnitAuras(unit, now, db)
end

----------------------------------------------------------------
-- Player: direct UNIT_SPELLCAST_SUCCEEDED detection (reliable, untainted)
-- Party: aura-based detection via AuraBody above
----------------------------------------------------------------
local function SpellCastBody(unit, spellID)
	if not IsEnabled() then return end
	if unit ~= "player" then return end
	local db = GetDB()
	if not db then return end
	if db.ignoreSelf then return end
	local cd = TRACKED_SPELLS[spellID]
	if not cd then return end
	RecordCD("player", spellID, cd)
	local container = pcContainers["player"]
	if container and container:IsShown() then RefreshContainerSlots("player", db) end
end

----------------------------------------------------------------
-- Full refresh / rebuild helpers
----------------------------------------------------------------
local function RefreshAll()
	local db = GetDB()
	if not db then return end
	for _, unit in ipairs(PARTY_UNITS) do
		if not pcContainers[unit] and UnitExists(unit) then SetupContainer(unit, db) end
		local container = pcContainers[unit]
		if container and container:IsShown() then RefreshContainerSlots(unit, db) end
	end
end

local function FullRebuild()
	local db = GetDB()
	if not db or not db.enable then
		HideAllContainers()
		return
	end
	SetupAllContainers()
end

----------------------------------------------------------------
-- Ticker
----------------------------------------------------------------
local function StartTicker()
	if pcTicker then return end
	pcTicker = C_Timer.NewTicker(0.2, function()
		if IsEnabled() then RefreshAll() end
	end)
end

local function StopTicker()
	if pcTicker then
		pcTicker:Cancel()
		pcTicker = nil
	end
end

----------------------------------------------------------------
-- Event frames — FILE-LOAD SCOPE to avoid ADDON_ACTION_FORBIDDEN.
----------------------------------------------------------------

-- Player: UNIT_SPELLCAST_SUCCEEDED — spellID is plain for player.
do
	local f = CreateFrame("Frame")
	f:SetScript("OnEvent", function(_, _, unit, _, spellID)
		local ok, err = pcall(SpellCastBody, unit, spellID)
		if not ok then VT:DebugPrint("|cffff0000ValuTools PC:|r " .. tostring(err)) end
	end)
	f:RegisterUnitEvent("UNIT_SPELLCAST_SUCCEEDED", "player")
end

-- Party members: UNIT_SPELLCAST_SUCCEEDED.
-- Primary path: direct spell detection when spellID is plain (not tainted).
-- Fallback: lastCastTime for external-spell attribution via FindCasterUnit.
-- GetAuraDataBySpellID is restricted inside encounters so this cast-based path
-- is critical for detecting defensive CDs during actual M+ play.
do
	local f = CreateFrame("Frame")
	f:SetScript("OnEvent", function(_, _, unit, _, spellID)
		local ok, err = pcall(function()
			if not IsEnabled() then return end
			if not PARTY_UNIT_SET[unit] or unit == "player" then return end
			local db = GetDB()
			if not db then return end
			-- Always record evidence timestamp (used by FindCasterUnit for externals).
			lastCastTime[unit] = GetTime()
			-- Direct detection: guard in case spellID is tainted for party in 12.x.
			if issecretvalue and issecretvalue(spellID) then return end -- luacheck: ignore 113
			local cd = TRACKED_SPELLS[spellID]
			if not cd then return end
			RecordCD(unit, spellID, cd)
			local container = pcContainers[unit]
			if container and container:IsShown() then RefreshContainerSlots(unit, db) end
		end)
		if not ok then VT:DebugPrint("|cffff0000ValuTools PC (party cast):|r " .. tostring(err)) end
	end)
	for i = 1, 4 do
		f:RegisterUnitEvent("UNIT_SPELLCAST_SUCCEEDED", "party" .. i)
	end
end

----------------------------------------------------------------
-- Initialize
----------------------------------------------------------------
local function InitPartyCooldowns()
	local db = GetDB()
	if not db then return end
	if db.enable then StartTicker() end
end

-- Debug command (exposed to Core.lua's /vtpc)
function VT.PCDebug()
	local db = GetDB()
	print("=== VT PartyCooldowns Internal ===")
	print("  enabled=" .. tostring(db and db.enable) .. "  ignoreSelf=" .. tostring(db and db.ignoreSelf))
	BuildFrameCache()
	print("  frame cache:")
	for _, unit in ipairs(PARTY_UNITS) do
		local f = pcFrameCache[unit]
		print(string.format("    %s → %s", unit, f and tostring(f) or "nil"))
	end
	for _, unit in ipairs(PARTY_UNITS) do
		local c = pcContainers[unit]
		local data = pcCDData[unit]
		local ci = c and string.format("container:shown=%s", tostring(c:IsShown())) or "no container"
		local di = data and ("#entries=" .. #data) or "no data"
		print(string.format("  %s: %s  %s", unit, ci, di))
		if data then
			for i, e in ipairs(data) do
				local remain = math.max(0, e.startTime + e.duration - GetTime())
				print(string.format("    [%d] spellID=%s remain=%.1f", i, tostring(e.spellID), remain))
			end
		end
	end
	-- Show tracked instances
	print("  tracked instances:")
	for unit, ids in pairs(trackedInstances) do
		local count = 0
		for _ in pairs(ids) do
			count = count + 1
		end
		if count > 0 then print(string.format("    %s: %d active instance(s)", unit, count)) end
	end
end

-- Roster / aura / spell events — FILE-LOAD SCOPE
do
	local ef = CreateFrame("Frame")
	ef:RegisterEvent("PLAYER_LOGIN")
	ef:RegisterEvent("PLAYER_ENTERING_WORLD")
	ef:RegisterEvent("GROUP_ROSTER_UPDATE")
	ef:RegisterEvent("UNIT_AURA")
	ef:SetScript("OnEvent", function(_, event, a1, a2)
		local ok, err = pcall(function()
			if event == "PLAYER_LOGIN" or event == "PLAYER_ENTERING_WORLD" then
				C_Timer.After(2, function()
					BuildTrackedNameMap()
					FullRebuild()
				end)
			elseif event == "GROUP_ROSTER_UPDATE" then
				wipe(pcFrameCache)
				wipe(trackedInstances)
				wipe(lastCastTime)
				C_Timer.After(0.5, FullRebuild)
			elseif event == "UNIT_AURA" then
				AuraBody(a1, a2) -- a1=unit, a2=updateInfo
			end
		end)
		if not ok then VT:DebugPrint("|cffff0000ValuTools PC:|r " .. tostring(err)) end
	end)
end

----------------------------------------------------------------
-- Options (unchanged)
----------------------------------------------------------------
VT:RegisterSubModule({
	init = InitPartyCooldowns,

	options = function(args)
		local function isDisabled() return not IsEnabled() end

		args.partyCooldowns = {
			order = 71,
			type = "group",
			name = "Party Cooldowns",
			args = {
				header = { order = 0, type = "header", name = "Party Cooldowns" },
				desc = {
					order = 1,
					type = "description",
					name = "Shows major defensive and utility cooldown icons next to each "
						.. "party member's ElvUI unit frame.\n"
						.. "Detection: aura instance IDs track when each buff appears/expires "
						.. "(MiniCC method). External spells (BoP, Pain Suppression, etc.) are "
						.. "attributed to the caster via cast-time evidence.\n",
					fontSize = "small",
				},
				enable = {
					order = 2,
					type = "toggle",
					name = "Enable",
					get = function()
						local db = GetDB()
						return db and db.enable
					end,
					set = function(_, v)
						local db = GetDB()
						if not db then return end
						db.enable = v
						if v then
							StartTicker()
							FullRebuild()
						else
							StopTicker()
							HideAllContainers()
						end
					end,
				},

				ignoreSelf = {
					order = 3,
					type = "toggle",
					name = "Ignore Self",
					desc = "Do not show cooldown icons on your own party frame.",
					disabled = isDisabled,
					get = function()
						local db = GetDB()
						return db and db.ignoreSelf
					end,
					set = function(_, v)
						local db = GetDB()
						if db then db.ignoreSelf = v end
						FullRebuild()
					end,
				},

				secLayout = { order = 9, type = "header", name = "Layout" },
				attachSide = {
					order = 10,
					type = "select",
					name = "Attach Side",
					desc = "Which side of the party frame to attach icons to.",
					values = { RIGHT = "Right", LEFT = "Left", TOP = "Top", BOTTOM = "Bottom" },
					disabled = isDisabled,
					get = function()
						local db = GetDB()
						return (db and db.attachSide) or "RIGHT"
					end,
					set = function(_, v)
						local db = GetDB()
						if db then db.attachSide = v end
						FullRebuild()
					end,
				},
				direction = {
					order = 11,
					type = "select",
					name = "Icon Growth",
					desc = "Direction icons grow from the first (newest) icon.",
					values = { DOWN = "Down", UP = "Up", RIGHT = "Right", LEFT = "Left" },
					disabled = isDisabled,
					get = function()
						local db = GetDB()
						return (db and db.direction) or "DOWN"
					end,
					set = function(_, v)
						local db = GetDB()
						if db then db.direction = v end
						FullRebuild()
					end,
				},
				xOffset = {
					order = 12,
					type = "range",
					name = "X Offset",
					min = -100,
					max = 100,
					step = 1,
					disabled = isDisabled,
					get = function()
						local db = GetDB()
						return (db and db.xOffset) or 2
					end,
					set = function(_, v)
						local db = GetDB()
						if db then db.xOffset = v end
						FullRebuild()
					end,
				},
				yOffset = {
					order = 13,
					type = "range",
					name = "Y Offset",
					min = -100,
					max = 100,
					step = 1,
					disabled = isDisabled,
					get = function()
						local db = GetDB()
						return (db and db.yOffset) or 0
					end,
					set = function(_, v)
						local db = GetDB()
						if db then db.yOffset = v end
						FullRebuild()
					end,
				},

				secIcons = { order = 19, type = "header", name = "Icons" },
				numIcons = {
					order = 20,
					type = "range",
					name = "Number of Icons",
					desc = "Maximum cooldown icons shown per party member.",
					min = 1,
					max = 10,
					step = 1,
					disabled = isDisabled,
					get = function()
						local db = GetDB()
						return (db and db.numIcons) or 3
					end,
					set = function(_, v)
						local db = GetDB()
						if db then db.numIcons = v end
						FullRebuild()
					end,
				},
				iconSize = {
					order = 21,
					type = "range",
					name = "Icon Size",
					min = 8,
					max = 60,
					step = 0.1,
					disabled = isDisabled,
					get = function()
						local db = GetDB()
						return (db and db.iconSize) or 20
					end,
					set = function(_, v)
						local db = GetDB()
						if db then db.iconSize = v end
						FullRebuild()
					end,
				},
				gap = {
					order = 22,
					type = "range",
					name = "Gap Between Icons",
					min = 0,
					max = 20,
					step = 0.1,
					disabled = isDisabled,
					get = function()
						local db = GetDB()
						return (db and db.gap) or 2
					end,
					set = function(_, v)
						local db = GetDB()
						if db then db.gap = v end
						FullRebuild()
					end,
				},
			},
		}
	end,
})
