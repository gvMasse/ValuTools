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

-- Reverse map: spellID → baseCooldown (for player direct detection)
local ALL_INTERRUPT_SPELLS = {}
for _, v in pairs(INTERRUPT_DATA) do
	ALL_INTERRUPT_SPELLS[v[1]] = v[2]
end

-- Class-based fallback for spec-unknown members.
-- Only classes where all specs share the same interrupt.
local CLASS_INTERRUPT_FALLBACK = {
	DEATHKNIGHT = { 47528, 12 },
	DEMONHUNTER = { 183752, 15 },
	EVOKER = { 351338, 20 },
	MAGE = { 2139, 20 },
	ROGUE = { 1766, 15 },
	WARLOCK = { 19647, 24 },
	WARRIOR = { 6552, 15 },
	HUNTER = { 147362, 24 },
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
local giAnchor
local giRows = {} -- display row pool (index → frame)

-- activeBars[guid] = {spellID, cd, iconID, startTime, unit, name, classFile}
-- GUID-keyed for incremental add/remove (ExwindTools pattern).
local activeBars = {}

-- Temporal-inference buffers (ExwindTools pattern).
-- Party detection: buffer UNIT_SPELLCAST_SUCCEEDED for party1-4 (any cast) +
-- UNIT_SPELLCAST_INTERRUPTED on nameplates.  After a 30ms delay, match by time
-- within a 50ms window.  If a UNIT_AURA fired on the target within 30ms, it's
-- a CC spell — skip the kick attribution.
local pendingCasts = {} -- partyUnit → { time }
local pendingInterrupts = {} -- nameplateUnit → { time }
local pendingAuras = {} -- nameplateUnit → { time }
local processingScheduled = false
local TIME_WINDOW = 0.050 -- 50ms cast↔interrupt match window
local CC_WINDOW = 0.030 -- 30ms UNIT_AURA = CC filter

local giTicker

-- Inspection queue for spec resolution.
local giInspectQueue = {}
local giInspecting = false

local function GetDB() return E.db.ValuTools and E.db.ValuTools.groupInterrupts end

local function IsEnabled()
	local db = GetDB()
	return db and db.enable
end

----------------------------------------------------------------
-- Spec detection
----------------------------------------------------------------
local function TryNextInspect()
	if giInspecting or #giInspectQueue == 0 then return end
	local unit = table.remove(giInspectQueue, 1)
	if not UnitExists(unit) then
		TryNextInspect()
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
		if u == unit then return end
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
	local CSI = _G.C_SpecializationInfo -- luacheck: ignore 113
	if CSI and CSI.GetSpecIDForUnit then
		local ok, sid = pcall(CSI.GetSpecIDForUnit, unit)
		if ok and sid and sid > 0 then return sid end
	end
	if UnitExists(unit) then QueueInspect(unit) end
	return nil
end

local function GetInterruptDataForUnit(unit)
	local specID = GetUnitSpecID(unit)
	local d = specID and INTERRUPT_DATA[specID]
	if not d then
		local _, classFile = UnitClass(unit)
		d = classFile and CLASS_INTERRUPT_FALLBACK[classFile]
	end
	return d
end

----------------------------------------------------------------
-- Row frame pool (display — unchanged from previous version)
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
-- Layout (display — adapts activeBars to sorted row list)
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

	-- Build sorted list from activeBars
	local now = GetTime()
	local list = {}
	for _, data in pairs(activeBars) do
		list[#list + 1] = data
	end

	-- Sort: ready first, then by shortest remaining CD; tiebreak by name
	table.sort(list, function(a, b)
		local aR = a.startTime > 0 and math.max(0, a.startTime + a.cd - now) or 0
		local bR = b.startTime > 0 and math.max(0, b.startTime + b.cd - now) or 0
		if (aR == 0) ~= (bR == 0) then return aR == 0 end
		if aR ~= bR then return aR < bR end
		return (a.name or "") < (b.name or "")
	end)

	local sz = math.max(8, db.iconSize or 24)
	local gap = math.max(0, db.gap or 4)
	local dir = db.direction or "DOWN"
	local fsz = math.max(6, db.nameFontSize or 11)
	local rw = math.max(60, db.rowWidth or 160)

	local prev = nil
	local shown = 0

	for i, data in ipairs(list) do
		local remain = data.startTime > 0 and math.max(0, data.startTime + data.cd - now) or 0
		local isReady = remain == 0

		if not db.showReady and isReady then
			if giRows[i] then giRows[i]:Hide() end
		else
			if not giRows[i] then giRows[i] = CreateRow(giAnchor) end
			local row = giRows[i]

			row:SetHeight(sz)
			row:SetWidth(rw)
			row.vtIconF:SetSize(sz, sz)

			if data.iconID then row.vtIconTex:SetTexture(data.iconID) end

			if isReady then
				row.vtIconTex:SetDesaturated(false)
				row.vtIconTex:SetVertexColor(1, 1, 1, 1)
				row.vtCD:SetCooldown(0, 0)
			else
				row.vtIconTex:SetDesaturated(true)
				row.vtIconTex:SetVertexColor(0.6, 0.6, 0.6, 1)
				row.vtCD:SetHideCountdownNumbers(not db.showTimer)
				row.vtCD:SetCooldown(data.startTime, data.cd)
			end

			local cc = _G.RAID_CLASS_COLORS and data.classFile and _G.RAID_CLASS_COLORS[data.classFile]
			row.vtNameFS:SetFont(E.media.normFont, fsz, "OUTLINE")
			if cc then
				row.vtNameFS:SetTextColor(cc.r, cc.g, cc.b, 1)
			else
				row.vtNameFS:SetTextColor(1, 1, 1, 1)
			end
			row.vtNameFS:SetText(data.name)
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
-- UpdateLayout — incremental GUID-based roster sync (ExwindTools pattern)
-- Adds new members, removes departed ones, preserves cooldown state.
----------------------------------------------------------------
local function UpdateLayoutBody()
	if not IsEnabled() then
		if giAnchor then giAnchor:Hide() end
		for _, row in ipairs(giRows) do
			row:Hide()
		end
		return
	end
	if IsInRaid() then return end

	local db = GetDB()
	local currentGuids = {}
	local units = { "player", "party1", "party2", "party3", "party4" }

	for _, unit in ipairs(units) do
		if not (unit == "player" and db and db.ignoreSelf) and UnitExists(unit) then
			local guid = UnitGUID(unit)
			if guid then currentGuids[guid] = unit end
		end
	end

	-- Remove departed members
	for guid in pairs(activeBars) do
		if not currentGuids[guid] then activeBars[guid] = nil end
	end

	-- Add newly joined members
	for guid, unit in pairs(currentGuids) do
		if not activeBars[guid] then
			local name = UnitName(unit)
			local _, classFile = UnitClass(unit)
			local d = GetInterruptDataForUnit(unit)
			if d then
				local spellID, cd = d[1], d[2]
				local iconID
				if C_Spell and C_Spell.GetSpellInfo then
					local ok, si = pcall(C_Spell.GetSpellInfo, spellID)
					if ok and si then iconID = si.iconID end
				end
				activeBars[guid] = {
					spellID = spellID,
					cd = cd,
					iconID = iconID,
					startTime = 0,
					unit = unit,
					name = name or "?",
					classFile = classFile,
				}
			end
		else
			-- Update mutable fields (unit token can change on roster shuffle)
			activeBars[guid].unit = unit
			local nm = UnitName(unit)
			if nm then activeBars[guid].name = nm end
			-- Refresh spell data if spec resolved since last scan
			local d = GetInterruptDataForUnit(unit)
			if d then
				local spellID, cd = d[1], d[2]
				activeBars[guid].spellID = spellID
				activeBars[guid].cd = cd
				if not activeBars[guid].iconID and C_Spell and C_Spell.GetSpellInfo then
					local ok, si = pcall(C_Spell.GetSpellInfo, spellID)
					if ok and si then activeBars[guid].iconID = si.iconID end
				end
			end
		end
	end

	LayoutRows()
end

local function UpdateLayout()
	local ok, err = pcall(UpdateLayoutBody)
	if not ok then E:Print("|cffff0000ValuTools GI UpdateLayout:|r " .. tostring(err)) end
end

----------------------------------------------------------------
-- Trigger a cooldown on a unit (by unit token).
-- Called after temporal inference confirms the kick.
----------------------------------------------------------------
local function TriggerCooldown(unit)
	if not UnitExists(unit) then return end
	local guid = UnitGUID(unit)
	if not guid then return end
	local data = activeBars[guid]
	if not data then return end
	data.startTime = GetTime()
	LayoutRows()
end

----------------------------------------------------------------
-- Temporal-inference engine (ExwindTools pattern)
-- Buffers cast / interrupt / aura events then flushes after 30ms.
-- Rules:
--   • >1 interrupted nameplate → CC chain, skip
--   • UNIT_AURA on target within 30ms of interrupt → CC, skip
--   • Best cast↔interrupt match within 50ms → that unit kicked
----------------------------------------------------------------
local function ProcessPendingBody()
	processingScheduled = false
	local now = GetTime()

	-- Expire stale aura records (> 40ms old)
	for unit, d in pairs(pendingAuras) do
		if now - d.time > 0.04 then pendingAuras[unit] = nil end
	end

	local interruptCount = 0
	local targetUnit = nil
	for unit in pairs(pendingInterrupts) do
		interruptCount = interruptCount + 1
		targetUnit = unit
	end

	if interruptCount == 0 then
		wipe(pendingInterrupts)
		wipe(pendingCasts)
		wipe(pendingAuras)
		return
	end

	if interruptCount > 1 then
		-- Multiple nameplates interrupted simultaneously = AOE CC, not individual kicks
		wipe(pendingInterrupts)
		wipe(pendingCasts)
		wipe(pendingAuras)
		return
	end

	local interruptTime = pendingInterrupts[targetUnit].time

	-- CC filter: aura appeared on same target within 30ms
	if pendingAuras[targetUnit] then
		if math.abs(interruptTime - pendingAuras[targetUnit].time) <= CC_WINDOW then
			wipe(pendingInterrupts)
			wipe(pendingCasts)
			wipe(pendingAuras)
			return
		end
	end

	-- Find the party member whose cast is closest in time to the interrupt
	local caster = nil
	local bestDiff = math.huge
	for unit, d in pairs(pendingCasts) do
		local diff = math.abs(interruptTime - d.time)
		if diff <= TIME_WINDOW and diff < bestDiff then
			caster = unit
			bestDiff = diff
		end
	end

	if caster then TriggerCooldown(caster) end

	wipe(pendingInterrupts)
	wipe(pendingCasts)
	wipe(pendingAuras)
end

local function ProcessPending()
	local ok, err = pcall(ProcessPendingBody)
	if not ok then E:Print("|cffff0000ValuTools GI ProcessPending:|r " .. tostring(err)) end
end

local function ScheduleProcessing()
	if processingScheduled then return end
	processingScheduled = true
	C_Timer.After(0.03, ProcessPending)
end

----------------------------------------------------------------
-- Ticker (periodic layout refresh for smooth CD countdown)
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
-- Event frames — created at FILE-LOAD SCOPE to avoid
-- ADDON_ACTION_FORBIDDEN inside VT:Initialize().
----------------------------------------------------------------

-- Player: UNIT_SPELLCAST_SUCCEEDED — spellID is plain for local events.
-- Direct match against interrupt spell → trigger CD immediately.
do
	local f = CreateFrame("Frame")
	f:SetScript("OnEvent", function(_, _, unit, _, spellID)
		local ok, err = pcall(function()
			if not IsEnabled() then return end
			if unit ~= "player" then return end
			local cd = ALL_INTERRUPT_SPELLS[spellID]
			if not cd then return end
			local db = GetDB()
			if db and db.ignoreSelf then return end
			local guid = UnitGUID("player")
			if not guid then return end
			local data = activeBars[guid]
			if not data then
				-- Player not in bar yet (spec loaded late), rebuild first
				UpdateLayoutBody()
				data = activeBars[guid]
			end
			if not data then return end
			data.startTime = GetTime()
			data.cd = cd
			LayoutRows()
		end)
		if not ok then E:Print("|cffff0000ValuTools GI (player):|r " .. tostring(err)) end
	end)
	f:RegisterUnitEvent("UNIT_SPELLCAST_SUCCEEDED", "player")
end

-- Party members: UNIT_SPELLCAST_SUCCEEDED → buffer cast time.
-- We don't check the spellID (may be tainted in 12.x) — the temporal
-- inference in ProcessPendingBody handles attribution via timing.
do
	local f = CreateFrame("Frame")
	f:SetScript("OnEvent", function(_, _, unit)
		if not IsEnabled() then return end
		if not string.find(unit, "^party%d") then return end -- luacheck: ignore 122
		pendingCasts[unit] = { time = GetTime() }
		ScheduleProcessing()
	end)
	-- Generic (not unit-specific): receives events for all registered unit tokens.
	-- We filter to party1-4 in the handler.
	for i = 1, 4 do
		f:RegisterUnitEvent("UNIT_SPELLCAST_SUCCEEDED", "party" .. i)
	end
end

-- Nameplates: UNIT_SPELLCAST_INTERRUPTED fires when a cast is interrupted.
-- Combined with the pending cast above → identifies the kicker.
do
	local f = CreateFrame("Frame")
	f:RegisterEvent("UNIT_SPELLCAST_INTERRUPTED")
	f:SetScript("OnEvent", function(_, _, unit)
		if not IsEnabled() then return end
		if not string.find(unit, "nameplate") then return end -- luacheck: ignore 122
		pendingInterrupts[unit] = { time = GetTime() }
		ScheduleProcessing()
	end)
end

-- Nameplates: UNIT_AURA fires when a CC debuff lands on the target.
-- If it arrives within 30ms of the interrupt → the "interrupt" was a CC, not a kick.
do
	local f = CreateFrame("Frame")
	f:RegisterEvent("UNIT_AURA")
	f:SetScript("OnEvent", function(_, _, unit)
		if not IsEnabled() then return end
		if not string.find(unit, "nameplate") then return end -- luacheck: ignore 122
		pendingAuras[unit] = { time = GetTime() }
		-- No need to ScheduleProcessing here — the INTERRUPTED event already scheduled it.
	end)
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
-- Roster / spec events — FILE-LOAD SCOPE
----------------------------------------------------------------
do
	local ef = CreateFrame("Frame")
	ef:RegisterEvent("PLAYER_LOGIN")
	ef:RegisterEvent("GROUP_ROSTER_UPDATE")
	ef:RegisterEvent("PLAYER_SPECIALIZATION_CHANGED")
	ef:RegisterEvent("INSPECT_READY")
	ef:SetScript("OnEvent", function(_, event)
		local ok, err = pcall(function()
			if event == "PLAYER_LOGIN" then
				C_Timer.After(2, function() UpdateLayout() end)
			elseif event == "GROUP_ROSTER_UPDATE" then
				C_Timer.After(0.5, UpdateLayout)
			elseif event == "PLAYER_SPECIALIZATION_CHANGED" then
				C_Timer.After(0.5, UpdateLayout)
			elseif event == "INSPECT_READY" then
				giInspecting = false
				TryNextInspect()
				C_Timer.After(0, UpdateLayout)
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
						.. "One row per member: icon (grey = on CD, colored = ready) + player name.\n"
						.. "Detection uses temporal inference (ExwindTools method): matches party casts "
						.. "to nameplate interrupt events by timing, filtering out CC spells.\n",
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
							UpdateLayout()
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
						UpdateLayout()
					end,
				},
			},
		}
	end,
})
