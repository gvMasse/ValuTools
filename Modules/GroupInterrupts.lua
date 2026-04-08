local E, L, V, P, G = unpack(ElvUI)
local VT = E:GetModule("ValuTools")

----------------------------------------------------------------
-- Interrupt database: specID → {spellID, baseCooldown}
-- Specs without a dedicated interrupt spell are omitted.
----------------------------------------------------------------
local INTERRUPT_DATA = {
	-- Death Knight (Unholy=250, Frost=251, Blood=252) — Mind Freeze
	[250] = { 47528, 12 },
	[251] = { 47528, 12 },
	[252] = { 47528, 12 },
	-- Demon Hunter (Havoc=577, Vengeance=581, Aldrachi Reaver=1480) — Consume Magic
	[577] = { 183752, 15 },
	[581] = { 183752, 15 },
	[1480] = { 183752, 15 },
	-- Druid (Feral=103, Guardian=104) — Skull Bash
	[103] = { 106839, 15 },
	[104] = { 106839, 15 },
	-- Evoker (Devastation=1467, Augmentation=1473) — Quell
	[1467] = { 351338, 20 },
	[1473] = { 351338, 18 },
	-- Hunter (BM=253, MM=254 — Counter Shot; Survival=255 — Intimidation)
	[253] = { 147362, 24 },
	[254] = { 147362, 24 },
	[255] = { 187707, 15 },
	-- Mage (Arcane=62, Fire=63, Frost=64) — Counterspell
	[62] = { 2139, 20 },
	[63] = { 2139, 20 },
	[64] = { 2139, 20 },
	-- Monk (Brewmaster=268, Windwalker=269) — Spear Hand Strike
	[268] = { 116705, 15 },
	[269] = { 116705, 15 },
	-- Paladin (Protection=66, Retribution=70) — Rebuke
	[66] = { 96231, 15 },
	[70] = { 96231, 15 },
	-- Priest (Shadow=258) — Silence
	[258] = { 15487, 30 },
	-- Rogue (Assassination=259, Outlaw=260, Subtlety=261) — Kick
	[259] = { 1766, 15 },
	[260] = { 1766, 15 },
	[261] = { 1766, 15 },
	-- Shaman (Elemental=262, Enhancement=263) — Wind Shear
	[262] = { 57994, 12 },
	[263] = { 57994, 12 },
	-- Warlock (Affliction=265, Demonology=266, Destruction=267) — Spell Lock
	[265] = { 19647, 24 },
	[266] = { 19647, 24 },
	[267] = { 19647, 24 },
	-- Warrior (Arms=71, Fury=72, Protection=73) — Pummel
	[71] = { 6552, 15 },
	[72] = { 6552, 15 },
	[73] = { 6552, 15 },
}

-- Reverse map: spellID → baseCooldown for UNIT_SPELLCAST_SUCCEEDED lookup (player only)
local ALL_INTERRUPT_SPELLS = {}
for _, v in pairs(INTERRUPT_DATA) do
	ALL_INTERRUPT_SPELLS[v[1]] = v[2]
end

-- Reverse map: spellName → baseCooldown for UNIT_SPELLCAST_SENT lookup (party members).
-- WoW 12.x restricts UNIT_SPELLCAST_SUCCEEDED spellIDs to player/pet — party spellIDs
-- are tainted/not delivered.  UNIT_SPELLCAST_SENT carries an untainted spell name.
-- Populated after PLAYER_LOGIN when spell data is available.
local ALL_INTERRUPT_SPELL_NAMES = {}

local function BuildInterruptNameMap()
	wipe(ALL_INTERRUPT_SPELL_NAMES)
	if not (C_Spell and C_Spell.GetSpellInfo) then return end
	for spellID, cd in pairs(ALL_INTERRUPT_SPELLS) do
		local ok, si = pcall(C_Spell.GetSpellInfo, spellID)
		if ok and si and si.name and si.name ~= "" then ALL_INTERRUPT_SPELL_NAMES[si.name] = cd end
	end
end

-- Class-based fallback: used when spec inspection hasn't completed yet.
-- Only includes classes where ALL specs have the same interrupt — avoids
-- showing healer specs (Holy Paladin, Resto Shaman, Mistweaver) as having kicks.
local CLASS_INTERRUPT_FALLBACK = {
	DEATHKNIGHT = { 47528, 12 }, -- Mind Freeze (all specs)
	DEMONHUNTER = { 183752, 15 }, -- Consume Magic (all specs)
	EVOKER = { 351338, 20 }, -- Quell (all specs)
	MAGE = { 2139, 20 }, -- Counterspell (all specs)
	ROGUE = { 1766, 15 }, -- Kick (all specs)
	WARLOCK = { 19647, 24 }, -- Spell Lock (all specs)
	WARRIOR = { 6552, 15 }, -- Pummel (all specs)
	HUNTER = { 147362, 24 }, -- Counter Shot (BM/MM) — all specs have some interrupt
	-- SHAMAN omitted: Resto Shaman has no interrupt
	-- PALADIN omitted: Holy Paladin has no interrupt
	-- MONK omitted: Mistweaver has no interrupt
	-- DRUID omitted: Balance/Resto have no interrupt (already not in list)
}

----------------------------------------------------------------
-- Defaults
----------------------------------------------------------------
P.ValuTools.groupInterrupts = {
	enable = false,
	ignoreSelf = false,
	iconSize = 24,
	nameFontSize = 11,
	gap = 4,
	direction = "DOWN",
	showReady = true,
	showTimer = true,
	rowWidth = 160,
}

----------------------------------------------------------------
-- Module state
----------------------------------------------------------------
local giAnchor -- mover target frame
local giRows = {} -- pool of row frames
-- giMembers: array of {unit,name,classFile,spellID,baseCooldown,iconID,startTime}
local giMembers = {}
local giUnitMap = {} -- unit token → member table
local giTicker

-- Inspection queue: one party member inspected at a time
local giInspectQueue = {}
local giInspecting = false

local function GetDB() return E.db.ValuTools and E.db.ValuTools.groupInterrupts end

local function IsEnabled()
	local db = GetDB()
	return db and db.enable
end

----------------------------------------------------------------
-- Row frame pool
----------------------------------------------------------------
local function CreateRow(parent)
	local f = CreateFrame("Frame", nil, parent)
	f:SetHeight(24)

	local iconF = CreateFrame("Frame", nil, f)
	iconF:SetSize(24, 24)
	iconF:SetPoint("LEFT", f, "LEFT", 0, 0)
	f.vtIconF = iconF

	local border = iconF:CreateTexture(nil, "BACKGROUND")
	border:SetColorTexture(0, 0, 0, 1)
	border:SetPoint("TOPLEFT", iconF, "TOPLEFT", -1, 1)
	border:SetPoint("BOTTOMRIGHT", iconF, "BOTTOMRIGHT", 1, -1)

	local tex = iconF:CreateTexture(nil, "ARTWORK")
	tex:SetAllPoints(iconF)
	tex:SetTexCoord(unpack(E.TexCoords))
	f.vtIconTex = tex

	local cd = CreateFrame("Cooldown", nil, iconF, "CooldownFrameTemplate")
	cd:SetAllPoints(iconF)
	cd:SetDrawSwipe(true)
	cd:SetDrawEdge(false)
	cd:SetDrawBling(false)
	cd:SetHideCountdownNumbers(false)
	f.vtCD = cd

	local nameFS = f:CreateFontString(nil, "OVERLAY")
	nameFS:SetFont(E.media.normFont, 11, "OUTLINE")
	nameFS:SetJustifyH("LEFT")
	nameFS:SetPoint("LEFT", iconF, "RIGHT", 4, 0)
	f.vtNameFS = nameFS

	f:Hide()
	return f
end

----------------------------------------------------------------
-- Spec detection helpers
-- GetSpecIDForUnit does not work for non-player units in 12.x without prior
-- inspection. Use GetSpecialization() for the player; queue NotifyInspect one
-- at a time for party members — INSPECT_READY triggers a re-scan.
----------------------------------------------------------------
local function TryNextInspect()
	if giInspecting or #giInspectQueue == 0 then return end
	local unit = table.remove(giInspectQueue, 1)
	if not UnitExists(unit) then
		TryNextInspect() -- skip and try the next one
		return
	end
	local canInspect = _G.CanInspect -- luacheck: ignore 113
	if canInspect and not canInspect(unit) then
		TryNextInspect()
		return
	end
	local ok = pcall(_G.NotifyInspect, unit) -- luacheck: ignore 113
	if ok then
		giInspecting = true
		-- Safety timeout: if INSPECT_READY never fires, move on after 3s
		C_Timer.After(3, function()
			if giInspecting then
				giInspecting = false
				TryNextInspect()
			end
		end)
	end
end

local function QueueInspect(unit)
	for _, u in ipairs(giInspectQueue) do
		if u == unit then return end -- already queued
	end
	giInspectQueue[#giInspectQueue + 1] = unit
	TryNextInspect()
end

local function GetUnitSpecID(unit)
	if unit == "player" then
		local idx = _G.GetSpecialization and _G.GetSpecialization() -- luacheck: ignore 113
		if idx and idx > 0 then
			return _G.GetSpecializationInfo and _G.GetSpecializationInfo(idx) -- luacheck: ignore 113
		end
		return nil
	end
	-- Try GetSpecIDForUnit (works only after inspection in 12.x)
	local CSI = _G.C_SpecializationInfo -- luacheck: ignore 113
	if CSI and CSI.GetSpecIDForUnit then
		local ok, sid = pcall(CSI.GetSpecIDForUnit, unit)
		if ok and sid and sid > 0 then return sid end
	end
	-- Queue inspection; INSPECT_READY fires later and triggers re-scan
	if UnitExists(unit) then QueueInspect(unit) end
	return nil
end

----------------------------------------------------------------
-- Scan group members
----------------------------------------------------------------
local function ScanGroupBody()
	wipe(giMembers)
	wipe(giUnitMap)
	if IsInRaid() then return end -- party (5-man) only
	local db = GetDB()
	local units = { "player", "party1", "party2", "party3", "party4" }
	for _, unit in ipairs(units) do
		if not (unit == "player" and db and db.ignoreSelf) and UnitExists(unit) then
			if not giUnitMap[unit] then
				local name = UnitName(unit)
				local _, classFile = UnitClass(unit)
				local spellID, baseCooldown, iconID
				local specID = GetUnitSpecID(unit)
				local d = specID and INTERRUPT_DATA[specID]
				if not d and classFile then
					-- Spec not yet known (inspection pending) — use class fallback
					d = CLASS_INTERRUPT_FALLBACK[classFile]
				end
				if d then
					spellID, baseCooldown = d[1], d[2]
					if C_Spell and C_Spell.GetSpellInfo then
						local ok2, si = pcall(C_Spell.GetSpellInfo, spellID)
						if ok2 and si then iconID = si.iconID end
					end
				end
				if spellID then
					local md = {
						unit = unit,
						name = name or "?",
						classFile = classFile,
						spellID = spellID,
						baseCooldown = baseCooldown,
						iconID = iconID,
						startTime = 0,
					}
					giMembers[#giMembers + 1] = md
					giUnitMap[unit] = md
				end
			end
		end
	end
end

local function ScanGroup()
	local ok, err = pcall(ScanGroupBody)
	if not ok then E:Print("|cffff0000ValuTools GI ScanGroup:|r " .. tostring(err)) end
end

----------------------------------------------------------------
-- Sort: ready first, then by shortest remaining CD
----------------------------------------------------------------
local function SortMembers()
	local now = GetTime()
	table.sort(giMembers, function(a, b)
		local aR = a.startTime > 0 and math.max(0, a.startTime + a.baseCooldown - now) or 0
		local bR = b.startTime > 0 and math.max(0, b.startTime + b.baseCooldown - now) or 0
		if (aR == 0) ~= (bR == 0) then return aR == 0 end
		if aR ~= bR then return aR < bR end
		return (a.name or "") < (b.name or "") -- stable tiebreaker
	end)
end

----------------------------------------------------------------
-- Layout rows
----------------------------------------------------------------
local function LayoutRowsBody()
	if not giAnchor then return end
	local db = GetDB()
	if not db then return end

	if not IsEnabled() then
		giAnchor:Hide()
		for _, row in ipairs(giRows) do
			row:Hide()
		end
		return
	end

	SortMembers()

	local sz = math.max(8, db.iconSize or 24)
	local gap = math.max(0, db.gap or 4)
	local dir = db.direction or "DOWN"
	local fsz = math.max(6, db.nameFontSize or 11)
	local rw = math.max(60, db.rowWidth or 160)
	local now = GetTime()
	local prev = nil
	local shown = 0

	for i, md in ipairs(giMembers) do
		local remain = md.startTime > 0 and math.max(0, md.startTime + md.baseCooldown - now) or 0
		local isReady = remain == 0

		if not db.showReady and isReady then
			if giRows[i] then giRows[i]:Hide() end
		else
			if not giRows[i] then giRows[i] = CreateRow(giAnchor) end
			local row = giRows[i]

			row:SetHeight(sz)
			row:SetWidth(rw)
			row.vtIconF:SetSize(sz, sz)

			if md.iconID then row.vtIconTex:SetTexture(md.iconID) end

			if isReady then
				row.vtIconTex:SetDesaturated(false)
				row.vtIconTex:SetVertexColor(1, 1, 1, 1)
				row.vtCD:SetCooldown(0, 0)
			else
				row.vtIconTex:SetDesaturated(true)
				row.vtIconTex:SetVertexColor(0.6, 0.6, 0.6, 1)
				row.vtCD:SetHideCountdownNumbers(not db.showTimer)
				row.vtCD:SetCooldown(md.startTime, md.baseCooldown)
			end

			local cc = _G.RAID_CLASS_COLORS and md.classFile and _G.RAID_CLASS_COLORS[md.classFile]
			row.vtNameFS:SetFont(E.media.normFont, fsz, "OUTLINE")
			if cc then
				row.vtNameFS:SetTextColor(cc.r, cc.g, cc.b, 1)
			else
				row.vtNameFS:SetTextColor(1, 1, 1, 1)
			end
			row.vtNameFS:SetText(md.name)
			row.vtNameFS:SetWidth(math.max(20, rw - sz - 8))

			row:ClearAllPoints()
			if not prev then
				if dir == "DOWN" then
					row:SetPoint("TOPLEFT", giAnchor, "TOPLEFT", 0, 0)
				else
					row:SetPoint("BOTTOMLEFT", giAnchor, "BOTTOMLEFT", 0, 0)
				end
			else
				if dir == "DOWN" then
					row:SetPoint("TOPLEFT", prev, "BOTTOMLEFT", 0, -gap)
				else
					row:SetPoint("BOTTOMLEFT", prev, "TOPLEFT", 0, gap)
				end
			end

			row:Show()
			prev = row
			shown = shown + 1
		end
	end

	for i = shown + 1, #giRows do
		if giRows[i] then giRows[i]:Hide() end
	end

	if shown == 0 then
		giAnchor:Hide()
		return
	end
	giAnchor:SetSize(rw, shown * sz + math.max(0, shown - 1) * gap)
	giAnchor:Show()
end

local function LayoutRows()
	local ok, err = pcall(LayoutRowsBody)
	if not ok then E:Print("|cffff0000ValuTools GI Layout:|r " .. tostring(err)) end
end

----------------------------------------------------------------
-- Spell cast handler (called from CLUE SPELL_CAST_SUCCESS)
-- For the player, spellID from CLUE is always plain.
-- For party members it may be encrypted; pcall silently skips it.
----------------------------------------------------------------
local giDebug = false

local function SpellCastBody(unit, spellID)
	if not IsEnabled() then return end
	local cd
	if unit == "player" then
		cd = ALL_INTERRUPT_SPELLS[spellID]
	else
		local ok, val = pcall(function() return ALL_INTERRUPT_SPELLS[spellID] end)
		if ok then cd = val end
	end
	if giDebug then E:Print(string.format("GI SpellCast unit=%s spellID=%s cd=%s", tostring(unit), tostring(spellID), tostring(cd))) end
	if not cd then return end
	-- If this unit isn't in our map yet, try a fresh scan (spec may have loaded late)
	if not giUnitMap[unit] then ScanGroupBody() end
	local md = giUnitMap[unit]
	if giDebug then E:Print(string.format("GI md=%s members=%d", tostring(md ~= nil), #giMembers)) end
	if not md then return end
	md.startTime = GetTime()
	md.baseCooldown = cd
	LayoutRows()
end

function VT.GIDebugToggle()
	giDebug = not giDebug
	E:Print("GI debug: " .. tostring(giDebug))
	if giDebug then
		E:Print("Members:")
		for _, md in ipairs(giMembers) do
			E:Print(string.format("  unit=%s name=%s spellID=%s", md.unit, md.name, tostring(md.spellID)))
		end
	end
end

----------------------------------------------------------------
-- Ticker
----------------------------------------------------------------
local function StartTicker()
	if giTicker then return end
	giTicker = C_Timer.NewTicker(0.5, function()
		if IsEnabled() then LayoutRows() end
	end)
end

local function StopTicker()
	if giTicker then
		giTicker:Cancel()
		giTicker = nil
	end
end

-- WoW 12.x (Midnight): UNIT_SPELLCAST_SUCCEEDED spellIDs are restricted to player/pet —
-- party member spellIDs are tainted and not delivered (confirmed by BliZzi_Interrupts).
-- Strategy: player uses UNIT_SPELLCAST_SUCCEEDED (plain spellID); party1-4 use
-- UNIT_SPELLCAST_SENT (untainted spell name, matched via ALL_INTERRUPT_SPELL_NAMES).
-- All frames registered at FILE-LOAD SCOPE to avoid ADDON_ACTION_FORBIDDEN inside VT:Initialize().

-- Player interrupt: UNIT_SPELLCAST_SUCCEEDED (plain spellID, confirmed reliable).
-- Also UNIT_SPELLCAST_SENT for player as name-based fallback in case spellID variant differs.
do
	local f = CreateFrame("Frame")
	f:SetScript("OnEvent", function(_, event, unit, arg2, arg3)
		if event == "UNIT_SPELLCAST_SUCCEEDED" then
			-- arg2=castGUID, arg3=spellID (plain for player)
			local ok, err = pcall(SpellCastBody, unit, arg3)
			if not ok then E:Print("|cffff0000ValuTools GI:|r " .. tostring(err)) end
		elseif event == "UNIT_SPELLCAST_SENT" then
			-- arg2=spellName (untainted), name-based fallback if SUCCEEDED spellID variant differs.
			-- SENT fires before SUCCEEDED; both may set startTime — the ~1ms difference is harmless.
			if not IsEnabled() then return end
			local spellName = arg2
			local cd = ALL_INTERRUPT_SPELL_NAMES[spellName]
			if not cd then return end
			if not giUnitMap[unit] then pcall(ScanGroupBody) end
			local md = giUnitMap[unit]
			if not md then return end
			md.startTime = GetTime()
			md.baseCooldown = cd
			LayoutRows()
		end
	end)
	f:RegisterUnitEvent("UNIT_SPELLCAST_SUCCEEDED", "player")
	f:RegisterUnitEvent("UNIT_SPELLCAST_SENT", "player")
end

-- Party members: UNIT_SPELLCAST_SENT with dynamic registration (BliZzi pattern).
-- Frames at file-load scope; events registered on GROUP_ROSTER_UPDATE when UnitExists.
local giSentFrames = {}
local giSentActive = {}
do
	for i = 1, 4 do
		local idx = i
		local f = CreateFrame("Frame")
		f:SetScript("OnEvent", function(_, _, _, spellName)
			if not IsEnabled() then return end
			local cd = ALL_INTERRUPT_SPELL_NAMES[spellName]
			if not cd then return end
			local u = "party" .. idx
			if not giUnitMap[u] then pcall(ScanGroupBody) end
			local md = giUnitMap[u]
			if not md then return end
			md.startTime = GetTime()
			md.baseCooldown = cd
			LayoutRows()
		end)
		giSentFrames[i] = f
	end
end

local function RegisterGISentWatchers()
	for i = 1, 4 do
		local unit = "party" .. i
		if UnitExists(unit) then
			if not giSentActive[unit] then
				giSentFrames[i]:UnregisterAllEvents()
				giSentFrames[i]:RegisterUnitEvent("UNIT_SPELLCAST_SENT", unit)
				giSentActive[unit] = true
			end
		else
			if giSentActive[unit] then
				giSentFrames[i]:UnregisterAllEvents()
				giSentActive[unit] = false
			end
		end
	end
end

----------------------------------------------------------------
-- Initialize
----------------------------------------------------------------
local function InitGroupInterrupts()
	local db = GetDB()
	if not db then return end

	giAnchor = CreateFrame("Frame", "VT_GroupInterruptsAnchor", E.UIParent)
	giAnchor:SetSize(160, 24)
	giAnchor:SetPoint("CENTER", E.UIParent, "CENTER", 300, 0)
	giAnchor:Hide()

	E:CreateMover(giAnchor, "VTGroupInterruptsMover", "ValuTools: Group Interrupts", nil, nil, nil, "ALL,GENERAL,VALUTOOLS")

	if db.enable then StartTicker() end
end

----------------------------------------------------------------
-- Event frame — created at FILE-LOAD SCOPE so RegisterEvent runs in a
-- clean (non-tainted) context, before VT:Initialize() is ever called.
-- (C_Timer.After callbacks inherit the taint of their creation context,
--  so deferring from within VT:Initialize() does not help.)
--
-- Roster/spec events only — spell cast detection uses the player/party frames above.
----------------------------------------------------------------
do
	local ef = CreateFrame("Frame")
	ef:RegisterEvent("PLAYER_LOGIN")
	ef:RegisterEvent("GROUP_ROSTER_UPDATE")
	ef:RegisterEvent("PLAYER_SPECIALIZATION_CHANGED")
	ef:RegisterEvent("INSPECT_READY")
	ef:RegisterEvent("SPELLS_CHANGED") -- rebuild name map when spell data updates
	ef:SetScript("OnEvent", function(_, event)
		local ok, err = pcall(function()
			if event == "PLAYER_LOGIN" then
				C_Timer.After(2, function()
					BuildInterruptNameMap()
					RegisterGISentWatchers()
					ScanGroup()
					LayoutRows()
				end)
			elseif event == "SPELLS_CHANGED" then
				BuildInterruptNameMap()
			elseif event == "GROUP_ROSTER_UPDATE" then
				RegisterGISentWatchers()
				C_Timer.After(0.5, function()
					ScanGroup()
					LayoutRows()
				end)
			elseif event == "PLAYER_SPECIALIZATION_CHANGED" then
				C_Timer.After(0.5, function()
					ScanGroup()
					LayoutRows()
				end)
			elseif event == "INSPECT_READY" then
				giInspecting = false
				TryNextInspect()
				C_Timer.After(0, function()
					ScanGroup()
					LayoutRows()
				end)
			end
		end)
		if not ok then E:Print("|cffff0000ValuTools GI:|r " .. tostring(err)) end
	end)
end

----------------------------------------------------------------
-- Options
----------------------------------------------------------------
VT:RegisterSubModule({
	init = InitGroupInterrupts,

	options = function(args)
		local function isDisabled() return not IsEnabled() end

		args.groupInterrupts = {
			order = 70,
			type = "group",
			name = "Group Interrupts",
			args = {
				header = { order = 0, type = "header", name = "Group Interrupts" },
				desc = {
					order = 1,
					type = "description",
					name = "Shows interrupt spell cooldowns for all group members. "
						.. "One row per member: icon (grey = on CD, colored = ready) + player name.\n",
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
							ScanGroup()
							LayoutRows()
						else
							StopTicker()
							if giAnchor then giAnchor:Hide() end
							for _, row in ipairs(giRows) do
								row:Hide()
							end
						end
					end,
				},

				secLayout = { order = 9, type = "header", name = "Layout" },
				direction = {
					order = 10,
					type = "select",
					name = "Growth Direction",
					values = { DOWN = "Down", UP = "Up" },
					disabled = isDisabled,
					get = function()
						local db = GetDB()
						return (db and db.direction) or "DOWN"
					end,
					set = function(_, v)
						local db = GetDB()
						if db then db.direction = v end
						LayoutRows()
					end,
				},
				gap = {
					order = 11,
					type = "range",
					name = "Row Gap",
					min = 0,
					max = 20,
					step = 0.1,
					disabled = isDisabled,
					get = function()
						local db = GetDB()
						return (db and db.gap) or 4
					end,
					set = function(_, v)
						local db = GetDB()
						if db then db.gap = v end
						LayoutRows()
					end,
				},
				rowWidth = {
					order = 12,
					type = "range",
					name = "Row Width",
					min = 60,
					max = 400,
					step = 1,
					disabled = isDisabled,
					get = function()
						local db = GetDB()
						return (db and db.rowWidth) or 160
					end,
					set = function(_, v)
						local db = GetDB()
						if db then db.rowWidth = v end
						LayoutRows()
					end,
				},

				secIcons = { order = 19, type = "header", name = "Icon" },
				iconSize = {
					order = 20,
					type = "range",
					name = "Icon Size",
					min = 8,
					max = 60,
					step = 0.1,
					disabled = isDisabled,
					get = function()
						local db = GetDB()
						return (db and db.iconSize) or 24
					end,
					set = function(_, v)
						local db = GetDB()
						if db then db.iconSize = v end
						LayoutRows()
					end,
				},
				showTimer = {
					order = 21,
					type = "toggle",
					name = "Show Cooldown Timer",
					desc = "Show countdown numbers on the icon when on cooldown.",
					disabled = isDisabled,
					get = function()
						local db = GetDB()
						return db and db.showTimer
					end,
					set = function(_, v)
						local db = GetDB()
						if db then db.showTimer = v end
						LayoutRows()
					end,
				},

				secText = { order = 29, type = "header", name = "Text" },
				nameFontSize = {
					order = 30,
					type = "range",
					name = "Name Font Size",
					min = 6,
					max = 24,
					step = 1,
					disabled = isDisabled,
					get = function()
						local db = GetDB()
						return (db and db.nameFontSize) or 11
					end,
					set = function(_, v)
						local db = GetDB()
						if db then db.nameFontSize = v end
						LayoutRows()
					end,
				},
				showReady = {
					order = 31,
					type = "toggle",
					name = "Show When Ready",
					desc = "Keep rows visible when an interrupt is off cooldown.",
					disabled = isDisabled,
					get = function()
						local db = GetDB()
						return db and db.showReady
					end,
					set = function(_, v)
						local db = GetDB()
						if db then db.showReady = v end
						LayoutRows()
					end,
				},
				ignoreSelf = {
					order = 32,
					type = "toggle",
					name = "Ignore Self",
					desc = "Do not show your own interrupt in the list.",
					disabled = isDisabled,
					get = function()
						local db = GetDB()
						return db and db.ignoreSelf
					end,
					set = function(_, v)
						local db = GetDB()
						if db then db.ignoreSelf = v end
						ScanGroup()
						LayoutRows()
					end,
				},
			},
		}
	end,
})
