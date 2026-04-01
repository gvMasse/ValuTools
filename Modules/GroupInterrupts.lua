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

-- Reverse map: spellID → baseCooldown for UNIT_SPELLCAST_SUCCEEDED lookup
local ALL_INTERRUPT_SPELLS = {}
for _, v in pairs(INTERRUPT_DATA) do
	ALL_INTERRUPT_SPELLS[v[1]] = v[2]
end

-- Class-based fallback: used when spec inspection hasn't completed yet.
-- Only includes classes where essentially all DPS/tank specs share the same interrupt.
local CLASS_INTERRUPT_FALLBACK = {
	DEATHKNIGHT = { 47528, 12 }, -- Mind Freeze (all specs)
	DEMONHUNTER = { 183752, 15 }, -- Consume Magic (all specs)
	EVOKER = { 351338, 20 }, -- Quell (all specs)
	MAGE = { 2139, 20 }, -- Counterspell (all specs)
	MONK = { 116705, 15 }, -- Spear Hand Strike (Brewmaster/Windwalker)
	ROGUE = { 1766, 15 }, -- Kick (all specs)
	WARLOCK = { 19647, 24 }, -- Spell Lock (all specs)
	WARRIOR = { 6552, 15 }, -- Pummel (all specs)
	SHAMAN = { 57994, 12 }, -- Wind Shear (Elemental/Enhancement)
	PALADIN = { 96231, 15 }, -- Rebuke (Prot/Ret)
	HUNTER = { 147362, 24 }, -- Counter Shot (BM/MM)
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

-- Time-window interrupt correlation (ExwindTools pattern).
-- Player spellID is plain (local events unencrypted); party member spellID is secret.
-- For party members: correlate UNIT_SPELLCAST_SUCCEEDED timestamps with
-- UNIT_SPELLCAST_INTERRUPTED on nameplate targets within a 50ms window.
local giPartyLastCast = {} -- unit → GetTime() when they last cast anything
local giPendingInterrupt = {} -- npUnit → GetTime() of UNIT_SPELLCAST_INTERRUPTED
local giPendingAura = {} -- npUnit → GetTime() of UNIT_AURA (CC debuff filter)
local giCorrelating = false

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
				local name, realm = UnitName(unit)
				if realm and realm ~= "" then name = (name or "?") .. "-" .. realm end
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
				row.vtIconTex:SetVertexColor(1, 1, 1, 1)
				row.vtCD:SetCooldown(0, 0)
			else
				row.vtIconTex:SetVertexColor(0.4, 0.4, 0.4, 1)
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
-- Spell cast / interrupt handlers
-- Player spellID is plain (local event, unencrypted) — compare directly.
-- Party member spellID is secret in 12.x — record timestamp only, then
-- correlate with UNIT_SPELLCAST_INTERRUPTED on nameplates (ExwindTools pattern).
----------------------------------------------------------------
local function ScheduleCorrelate()
	if giCorrelating then return end
	giCorrelating = true
	C_Timer.After(0.03, function()
		giCorrelating = false
		local TIME_WINDOW = 0.050 -- 50ms: matches ExwindTools
		local CC_WINDOW = 0.030 -- 30ms: if aura appeared on target → CC, not interrupt
		for npUnit, iTime in pairs(giPendingInterrupt) do
			local aTime = giPendingAura[npUnit]
			if not (aTime and math.abs(iTime - aTime) <= CC_WINDOW) then
				local bestUnit, bestDiff = nil, math.huge
				for u, cTime in pairs(giPartyLastCast) do
					local diff = math.abs(iTime - cTime)
					if diff <= TIME_WINDOW and diff < bestDiff then
						bestUnit, bestDiff = u, diff
					end
				end
				if bestUnit and giUnitMap[bestUnit] then giUnitMap[bestUnit].startTime = GetTime() end
			end
		end
		wipe(giPendingInterrupt)
		wipe(giPartyLastCast)
		wipe(giPendingAura)
		if IsEnabled() then LayoutRows() end
	end)
end

local function SpellCastBody(unit, spellID)
	if not IsEnabled() then return end
	if unit == "player" then
		-- Player: spellID is plain — direct lookup
		local cd = ALL_INTERRUPT_SPELLS[spellID]
		if not cd then return end
		local md = giUnitMap["player"]
		if not md then return end
		md.startTime = GetTime()
		md.baseCooldown = cd
		LayoutRows()
	else
		-- Party member: spellID is secret — record timestamp for correlation
		giPartyLastCast[unit] = GetTime()
		ScheduleCorrelate()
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

----------------------------------------------------------------
-- Initialize (UI only — event registration is at file-load scope below)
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
----------------------------------------------------------------
do
	local ef = CreateFrame("Frame")
	ef:RegisterEvent("PLAYER_LOGIN")
	ef:RegisterEvent("GROUP_ROSTER_UPDATE")
	ef:RegisterEvent("PLAYER_SPECIALIZATION_CHANGED")
	ef:RegisterEvent("INSPECT_READY")
	-- Player: RegisterUnitEvent so player spellID arrives plain (local, unencrypted).
	-- Party members: spellID is secret — we only use the timestamp, not the ID.
	ef:RegisterUnitEvent("UNIT_SPELLCAST_SUCCEEDED", "player", "party1", "party2", "party3", "party4")
	-- Detect when an enemy nameplate's cast is interrupted (time-window correlation).
	ef:RegisterEvent("UNIT_SPELLCAST_INTERRUPTED")
	-- CC filter: if the interrupted target also gained a new aura within 30ms → CC, skip.
	ef:RegisterEvent("UNIT_AURA")
	ef:SetScript("OnEvent", function(_, event, a1, _, a3)
		local ok, err = pcall(function()
			if event == "PLAYER_LOGIN" then
				C_Timer.After(2, function()
					ScanGroup()
					LayoutRows()
				end)
			elseif event == "GROUP_ROSTER_UPDATE" or event == "PLAYER_SPECIALIZATION_CHANGED" then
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
			elseif event == "UNIT_SPELLCAST_SUCCEEDED" then
				SpellCastBody(a1, a3) -- a1=unit, a3=spellID (plain for player only)
			elseif event == "UNIT_SPELLCAST_INTERRUPTED" then
				if IsEnabled() and a1 and type(a1) == "string" and a1:find("nameplate") then
					giPendingInterrupt[a1] = GetTime()
					ScheduleCorrelate()
				end
			elseif event == "UNIT_AURA" then
				if IsEnabled() and a1 and type(a1) == "string" and a1:find("nameplate") then giPendingAura[a1] = GetTime() end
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
