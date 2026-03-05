local E, L, V, P, G = unpack(ElvUI)
local VT = E:GetModule("ValuTools")

-- This module requires the C_EncounterTimeline API (available in 12.x retail).
-- If the API is absent the module registers no-ops and adds a disabled options tab.
local HAS_API = C_EncounterTimeline ~= nil

-- EJ (Encounter Journal) API: used to build spellID→flags map for support icons.
-- Available in retail 12.x alongside C_EncounterTimeline.
local HAS_EJ = C_EncounterJournal ~= nil and C_EncounterJournal.GetEncounterInfo ~= nil

----------------------------------------------------------------
-- Defaults
----------------------------------------------------------------
P.ValuTools.abilityTimeline = {
	enable          = false,
	-- Track geometry
	travelSize      = 400,    -- length along the travel axis (px)
	otherSize       = 60,     -- size on the perpendicular axis (px)
	orientation     = "VERTICAL",   -- "VERTICAL" | "HORIZONTAL"
	inverseDir      = false,  -- flip direction of travel
	thresholdTime   = 10,     -- seconds; abilities enter bar at this point and slide to 0
	-- Queue (icons parked beyond the threshold)
	queueBarGap  = 8,   -- px gap between bar edge and nearest queued icon
	queueSpacing = 4,   -- px between queued icons
	-- Icons
	iconSize        = 40,
	-- Spell name text
	showSpellName   = true,
	nameAnchor      = "RIGHT",  -- edge of icon the name sits next to
	nameOffsetX     = 6,
	nameOffsetY     = 0,
	nameFontSize    = 11,
	-- Countdown text
	showCooldown    = true,
	cdAnchor        = "CENTER",
	cdOffsetX       = 0,
	cdOffsetY       = 0,
	cdFontSize      = 11,
	-- Support icons (role/mechanic/dispel type shown below spell name)
	showSupportIcons = true,
	supportIconSize  = 12,
	supportIconGap   = 2,
}

----------------------------------------------------------------
-- Constants / locals
----------------------------------------------------------------
local MAX_ICON_POOL  = 30
local MAX_SUPPORT    = 6     -- max support icons per ability icon
local UPDATE_RATE    = 0.05  -- seconds between position/text refresh

-- Support icon textures: mechanic type string → {atlas=} or {tex=}
-- Covers EJ section flags, role targeting, and dispel types.
local MECH_TEX = {
	tank         = {atlas = "roleicon-tank"},
	tankbuster   = {atlas = "roleicon-tank"},
	tank_buster  = {atlas = "roleicon-tank"},
	healer       = {atlas = "roleicon-healer"},
	heal         = {atlas = "roleicon-healer"},
	healing      = {atlas = "roleicon-healer"},
	dps          = {atlas = "roleicon-dps"},
	damage       = {atlas = "roleicon-dps"},
	-- Dispel types
	magic        = {tex = "Interface\\Icons\\spell_holy_dispelmagic"},
	curse        = {tex = "Interface\\Icons\\spell_nature_removecurse"},
	poison       = {tex = "Interface\\Icons\\ability_poisonsting"},
	disease      = {tex = "Interface\\Icons\\spell_shadow_animatedead"},
	-- Other mechanics
	interrupt    = {tex = "Interface\\Icons\\ability_kick"},
	interruptible = {tex = "Interface\\Icons\\ability_kick"},
	enrage       = {tex = "Interface\\Icons\\ability_warrior_innerrage"},
}

-- EJ section flag bits → MECH_TEX key (standard Blizzard encoding)
local EJ_FLAG_MECH = {
	[8]    = "interruptible",
	[16]   = "magic",
	[32]   = "curse",
	[64]   = "poison",
	[128]  = "disease",
	[256]  = "enrage",
	[512]  = "tank",
	[1024] = "healer",
}

-- Opposite edges for "attach text next to icon" logic
local EDGE_OPPOSITE = {
	RIGHT = "LEFT",  LEFT  = "RIGHT",
	TOP   = "BOTTOM", BOTTOM = "TOP",
}

local ANCHORS9 = {
	TOPLEFT="Top Left", TOP="Top", TOPRIGHT="Top Right",
	LEFT="Left", CENTER="Center", RIGHT="Right",
	BOTTOMLEFT="Bottom Left", BOTTOM="Bottom", BOTTOMRIGHT="Bottom Right",
}

local EDGE4 = { RIGHT="Right", LEFT="Left", TOP="Top", BOTTOM="Bottom" }

----------------------------------------------------------------
-- Runtime state
----------------------------------------------------------------
local trackFrame
local iconPool    = {}   -- pre-created frames; hidden = available
local activeIcons = {}   -- [eventID] = frame
local eventListenerFrame
local UpdateTrackVisibility  -- forward declaration; assigned below ReleaseAll

-- EJ mechanic flags: spellID → bitmask, built on ENCOUNTER_START from the
-- Encounter Journal section tree.  Falls back gracefully if EJ is unavailable.
local ejSpellFlags = {}

local function BuildEJFlagsForEncounter(encounterID)
	wipe(ejSpellFlags)
	if not HAS_EJ or not encounterID then return end

	local ok, info = pcall(C_EncounterJournal.GetEncounterInfo, encounterID)
	if not ok or not info or not info.rootSectionID then return end

	-- Iterative DFS through the EJ section tree.
	-- Each section may have firstSection (first child) and sibling (next sibling).
	local stack   = { info.rootSectionID }
	local visited = {}
	while #stack > 0 do
		local sID = table.remove(stack)
		if sID and not visited[sID] then
			visited[sID] = true
			local ok2, si = pcall(C_EncounterJournal.GetSectionInfo, sID)
			if ok2 and si then
				if si.spellID and si.flags and si.flags ~= 0 then
					ejSpellFlags[si.spellID] = si.flags
				end
				-- Queue children before siblings so we go depth-first.
				if si.sibling     then stack[#stack + 1] = si.sibling     end
				if si.firstSection then stack[#stack + 1] = si.firstSection end
			end
		end
	end
end

local function GetDB()
	return E.db.ValuTools and E.db.ValuTools.abilityTimeline
end

----------------------------------------------------------------
-- Icon creation
----------------------------------------------------------------
local function CreatePooledIcon(parent)
	local f = CreateFrame("Frame", nil, parent)
	f:SetFrameLevel(parent:GetFrameLevel() + 2)

	-- Background (used by ApplySegmentStyle)
	local bg = f:CreateTexture(nil, "BACKGROUND")
	bg:SetAllPoints()
	bg:SetTexture(E.media.blankTex)
	f.vtBg = bg

	-- Spell icon (ARTWORK sits above bg, below OVERLAY border)
	local icon = f:CreateTexture(nil, "ARTWORK")
	icon:SetPoint("TOPLEFT",     f, "TOPLEFT",     1, -1)
	icon:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -1, 1)
	icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
	f.SpellIcon = icon

	-- OVERLAY border lines (always on top of icon texture)
	local function MakeLine()
		local t = f:CreateTexture(nil, "OVERLAY", nil, 7)
		t:SetTexture(E.media.blankTex)
		return t
	end
	local top    = MakeLine()
	top:SetPoint("TOPLEFT",  f, "TOPLEFT",  0,  0)
	top:SetPoint("TOPRIGHT", f, "TOPRIGHT", 0,  0)
	top:SetHeight(1)
	local bottom = MakeLine()
	bottom:SetPoint("BOTTOMLEFT",  f, "BOTTOMLEFT",  0,  0)
	bottom:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", 0,  0)
	bottom:SetHeight(1)
	local left   = MakeLine()
	left:SetPoint("TOPLEFT",    f, "TOPLEFT",    0,  0)
	left:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", 0,  0)
	left:SetWidth(1)
	local right  = MakeLine()
	right:SetPoint("TOPRIGHT",    f, "TOPRIGHT",    0,  0)
	right:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", 0,  0)
	right:SetWidth(1)
	f.vtBorders = { top=top, bottom=bottom, left=left, right=right }
	VT:ApplySegmentStyle(f)

	-- Spell name FontString (sits outside the icon border)
	local spellName = f:CreateFontString(nil, "OVERLAY")
	spellName:SetFontObject(GameFontHighlight)
	spellName:SetJustifyH("LEFT")
	f.SpellName = spellName

	-- Countdown FontString (sits over the icon)
	local cooldown = f:CreateFontString(nil, "OVERLAY")
	cooldown:SetFontObject(NumberFontNormal)
	f.Cooldown = cooldown

	-- Support icon pool (role/mechanic/dispel icons below spell name)
	f.supportTextures = {}
	for i = 1, MAX_SUPPORT do
		local t = f:CreateTexture(nil, "ARTWORK")
		t:SetTexCoord(0.08, 0.92, 0.08, 0.92)
		t:Hide()
		f.supportTextures[i] = t
	end

	f:Hide()
	return f
end

----------------------------------------------------------------
-- Style application
----------------------------------------------------------------
local function ApplyIconStyle(f)
	local db = GetDB()
	if not db or not f then return end
	local sz   = db.iconSize or 40
	local font = E.media.normFont or "Fonts\\FRIZQT__.TTF"

	f:SetSize(sz, sz)
	VT:ApplySegmentStyle(f)

	-- Spell name
	local showName = db.showSpellName ~= false
	f.SpellName:SetShown(showName)
	if showName then
		local edge = db.nameAnchor or "RIGHT"
		local rel  = EDGE_OPPOSITE[edge] or "LEFT"
		f.SpellName:SetFont(font, db.nameFontSize or 11, "OUTLINE")
		f.SpellName:ClearAllPoints()
		f.SpellName:SetPoint(rel, f, edge, db.nameOffsetX or 6, db.nameOffsetY or 0)
	end

	-- Cooldown text
	local showCD = db.showCooldown ~= false
	f.Cooldown:SetShown(showCD)
	if showCD then
		local a = db.cdAnchor or "CENTER"
		f.Cooldown:SetFont(font, db.cdFontSize or 11, "OUTLINE")
		f.Cooldown:ClearAllPoints()
		f.Cooldown:SetPoint(a, f, a, db.cdOffsetX or 0, db.cdOffsetY or 0)
	end

	-- Re-anchor any visible support icons (they anchor to SpellName which just moved)
	if f.supportTextures then
		local sz  = db.supportIconSize or 12
		local gap = db.supportIconGap  or 2
		local showName = db.showSpellName ~= false
		local prev = nil
		for _, t in ipairs(f.supportTextures) do
			if t:IsShown() then
				t:SetSize(sz, sz)
				t:ClearAllPoints()
				if not prev then
					if showName then
						t:SetPoint("TOPLEFT", f.SpellName, "BOTTOMLEFT", 0, -gap)
					else
						t:SetPoint("TOP", f, "BOTTOM", 0, -gap)
					end
				else
					t:SetPoint("LEFT", prev, "RIGHT", gap, 0)
				end
				prev = t
			else
				break  -- icons are always packed 1..N then hidden
			end
		end
	end
end

----------------------------------------------------------------
-- Support icons (mechanic / role / dispel type)
----------------------------------------------------------------
local function UpdateSupportIcons(f, info)
	if not f.supportTextures then return end
	local db = GetDB()
	-- Hide all and return early if feature disabled or no info
	if not db or not db.showSupportIcons or not info then
		for _, t in ipairs(f.supportTextures) do t:Hide() end
		return
	end

	local collected = {}

	-- Add a mechanic entry by string/number key, deduplicating
	local seen = {}
	local function addKey(key)
		if not key or #collected >= MAX_SUPPORT then return end
		local k = type(key) == "string" and key:lower() or key
		local entry = MECH_TEX[k]
		if entry and not seen[k] then
			seen[k] = true
			collected[#collected + 1] = entry
		end
	end

	-- Try every field name Blizzard might use for mechanic type lists
	local function addField(v)
		if type(v) == "table" then
			for _, m in ipairs(v) do addKey(m) end
		elseif v ~= nil then
			addKey(v)
		end
	end

	addField(info.mechanics)
	addField(info.mechanic)
	addField(info.mechTypes)
	addField(info.mechType)
	addField(info.spellType)
	addField(info.encounterSpellType)
	addField(info.roles)
	addField(info.role)
	addField(info.targetType)

	-- EJ-style flags bitmask directly on the event info (standard Blizzard encoding).
	-- Guard with issecretvalue: secret numbers can't be used in bit ops or as table keys.
	local flags = info.flags or info.sectionFlags
	if type(flags) == "number" and not issecretvalue(flags) then
		for flagBit, mechKey in pairs(EJ_FLAG_MECH) do
			if bit.band(flags, flagBit) ~= 0 then addKey(mechKey) end
		end
	end

	-- Fallback: look up flags from the EJ section tree built on ENCOUNTER_START.
	-- info.spellID may be a secret number from the event payload — skip if so.
	if #collected < MAX_SUPPORT and info.spellID and not issecretvalue(info.spellID) then
		local ejFlags = ejSpellFlags[info.spellID]
		if type(ejFlags) == "number" and ejFlags ~= 0 then
			for flagBit, mechKey in pairs(EJ_FLAG_MECH) do
				if bit.band(ejFlags, flagBit) ~= 0 then addKey(mechKey) end
			end
		end
	end

	-- Apply collected entries to the texture pool
	local sz  = db.supportIconSize or 12
	local gap = db.supportIconGap  or 2
	local showName = db.showSpellName ~= false
	local prev = nil

	for i, t in ipairs(f.supportTextures) do
		local entry = collected[i]
		if entry then
			if entry.atlas then
				t:SetAtlas(entry.atlas, true)
			else
				t:SetTexture(entry.tex)
				t:SetTexCoord(0.08, 0.92, 0.08, 0.92)
			end
			t:SetSize(sz, sz)
			t:ClearAllPoints()
			if not prev then
				if showName then
					t:SetPoint("TOPLEFT", f.SpellName, "BOTTOMLEFT", 0, -gap)
				else
					t:SetPoint("TOP", f, "BOTTOM", 0, -gap)
				end
			else
				t:SetPoint("LEFT", prev, "RIGHT", gap, 0)
			end
			t:Show()
			prev = t
		else
			t:Hide()
		end
	end
end

local function RefreshAllIconStyles()
	for _, f in pairs(activeIcons) do
		ApplyIconStyle(f)
	end
end

----------------------------------------------------------------
-- Track geometry
----------------------------------------------------------------
local function ApplyTrackSize()
	if not trackFrame then return end
	local db = GetDB()
	if not db then return end
	local horiz = (db.orientation or "VERTICAL") == "HORIZONTAL"
	local w = horiz and (db.travelSize or 400) or (db.otherSize or 60)
	local h = horiz and (db.otherSize or 60)  or (db.travelSize or 400)
	trackFrame:SetSize(w, h)
end

-- Returns the track anchor ("now" end) and the x,y offset from it for a given
-- remaining time.
--
-- Behaviour:
--   remaining > threshold  →  parked at the entry (future) edge of the bar.
--   remaining = threshold  →  enters the bar at the far end (entry edge).
--   remaining = 0          →  at the "now" end of the bar (about to be released).
--
-- All icons with more than `threshold` seconds remaining stack at the same
-- entry-edge position so the user can see them waiting to enter.
local function GetIconPositionArgs(remaining, iconSz, db)
	local threshold  = db.thresholdTime or 10
	local travelSize = db.travelSize    or 400
	local horiz      = (db.orientation or "VERTICAL") == "HORIZONTAL"
	local inverse    = db.inverseDir

	-- Clamp: icons with more time than threshold park at the entry edge.
	local clamped = math.min(math.max(remaining, 0), threshold)
	local mainPos = (threshold > 0) and ((clamped / threshold) * travelSize) or 0

	if inverse then mainPos = travelSize - mainPos end

	if horiz then
		local anchor = inverse and "RIGHT" or "LEFT"
		return anchor, (inverse and -mainPos or mainPos), 0
	else
		local anchor = inverse and "TOP" or "BOTTOM"
		return anchor, 0, (inverse and -mainPos or mainPos)
	end
end

local function PositionIcon(f, eventID)
	if not f or not trackFrame then return end
	local db = GetDB()
	if not db then return end

	local ok, remaining = pcall(C_EncounterTimeline.GetEventTimeRemaining, eventID)
	if not ok or not remaining then return end
	remaining = math.max(remaining, 0)

	-- Parked icons (beyond threshold) are handled by UpdateQueuedIconPositions
	local threshold = db.thresholdTime or 10
	if remaining > threshold then return end

	local sz = db.iconSize or 40
	local anchor, x, y = GetIconPositionArgs(remaining, sz, db)
	f:ClearAllPoints()
	f:SetPoint("CENTER", trackFrame, anchor, x, y)
end

-- Re-position all icons that are parked beyond the threshold, spreading them
-- out in a queue that extends past the entry edge of the bar.
-- Sorted so the icon soonest to enter (lowest remaining) is closest to the bar.
local function UpdateQueuedIconPositions()
	if not trackFrame then return end
	local db = GetDB()
	if not db then return end

	local threshold  = db.thresholdTime  or 10
	local iconSz     = db.iconSize       or 40
	local barGap     = db.queueBarGap    or 8
	local spacing    = db.queueSpacing   or 4
	local horiz      = (db.orientation or "VERTICAL") == "HORIZONTAL"
	local inverse    = db.inverseDir
	local travelSize = db.travelSize     or 400

	-- Gather parked icons
	local parked = {}
	for eventID, f in pairs(activeIcons) do
		local ok, rem = pcall(C_EncounterTimeline.GetEventTimeRemaining, eventID)
		if ok and rem and rem > threshold then
			parked[#parked + 1] = { f = f, rem = rem }
		end
	end
	if #parked == 0 then return end

	-- Sort ascending: lowest remaining = closest to entering = nearest bar edge
	table.sort(parked, function(a, b) return a.rem < b.rem end)

	for i, entry in ipairs(parked) do
		local offset = barGap + (i - 1) * (iconSz + spacing)
		local f = entry.f
		f:ClearAllPoints()
		if horiz then
			if inverse then
				f:SetPoint("CENTER", trackFrame, "LEFT",  -offset, 0)
			else
				f:SetPoint("CENTER", trackFrame, "RIGHT",  offset, 0)
			end
		else
			if inverse then
				f:SetPoint("CENTER", trackFrame, "BOTTOM", 0, -offset)
			else
				f:SetPoint("CENTER", trackFrame, "TOP",    0,  offset)
			end
		end
	end
end

----------------------------------------------------------------
-- Icon pool management
----------------------------------------------------------------
local function AcquireIcon()
	for _, f in ipairs(iconPool) do
		if not f:IsShown() then return f end
	end
	return nil   -- pool exhausted (shouldn't happen with 30 slots)
end

local function AssignIcon(eventID)
	if activeIcons[eventID] then return end
	local db = GetDB()
	if not db then return end

	local ok, info = pcall(C_EncounterTimeline.GetEventInfo, eventID)
	if not ok or not info then return end

	local f = AcquireIcon()
	if not f then return end

	-- Icon: try every field name 12.x has used, then GetSpellTexture by spellID
	local iconTex = info.iconFileID or info.icon or info.iconTexture or info.texture
	if not iconTex and info.spellID and not issecretvalue(info.spellID) then
		local getTexFn = (C_Spell and C_Spell.GetSpellTexture) or _G.GetSpellTexture
		if getTexFn then
			local ok, tex = pcall(getTexFn, info.spellID)
			if ok and tex then iconTex = tex end
		end
	end
	f.SpellIcon:SetTexture(iconTex)
	f.SpellName:SetText(info.overrideName or info.spellName or info.name or "")
	f.Cooldown:SetText("")
	ApplyIconStyle(f)
	UpdateSupportIcons(f, info)
	activeIcons[eventID] = f
	f:Show()
	PositionIcon(f, eventID)
	UpdateTrackVisibility()
end

local function ReleaseIcon(eventID)
	local f = activeIcons[eventID]
	if not f then return end
	f:Hide()
	f.SpellIcon:SetTexture(nil)
	f.SpellName:SetText("")
	f.Cooldown:SetText("")
	for _, t in ipairs(f.supportTextures or {}) do
		t:SetTexture(nil)
		t:Hide()
	end
	activeIcons[eventID] = nil
	UpdateTrackVisibility()
end

local function ReleaseAll()
	for id in pairs(activeIcons) do ReleaseIcon(id) end
end

-- Show the track only when the module is enabled AND there are active events.
-- This naturally limits visibility to active encounters.
UpdateTrackVisibility = function()
	if not trackFrame then return end
	local db = GetDB()
	if db and db.enable and HAS_API and next(activeIcons) ~= nil then
		trackFrame:Show()
	else
		trackFrame:Hide()
	end
end

-- When the module is enabled mid-encounter, pull existing events.
-- GetEventList may return plain numbers OR tables with an .id field.
local function ScanExistingEvents()
	local ok, list = pcall(C_EncounterTimeline.GetEventList)
	if ok and list then
		for _, item in ipairs(list) do
			local eventID = (type(item) == "table") and item.id or item
			if eventID then
				local ok, err = pcall(AssignIcon, eventID)
				if not ok then E:Print("|cffff0000VT Timeline Scan error:|r " .. tostring(err)) end
			end
		end
	end
end

----------------------------------------------------------------
-- OnUpdate
----------------------------------------------------------------
local updateElapsed = 0

local function OnUpdate(_, dt)
	updateElapsed = updateElapsed + dt
	if updateElapsed < UPDATE_RATE then return end
	updateElapsed = 0

	local db = GetDB()
	if not db then return end

	local font = E.media.normFont or "Fonts\\FRIZQT__.TTF"
	local showCD = db.showCooldown ~= false
	local cdSz   = db.cdFontSize or 11

	for eventID, f in pairs(activeIcons) do
		-- Update countdown text
		if showCD then
			local ok, remaining = pcall(C_EncounterTimeline.GetEventTimeRemaining, eventID)
			if ok and remaining and remaining > 0 then
				f.Cooldown:SetText(math.ceil(remaining))
			else
				f.Cooldown:SetText("")
			end
		else
			f.Cooldown:SetText("")
		end
		-- Update sliding position (parked icons are handled below)
		PositionIcon(f, eventID)
	end
	-- Re-position all queued/parked icons with proper spacing
	UpdateQueuedIconPositions()
end

----------------------------------------------------------------
-- Hide Blizzard's built-in EncounterTimeline so our custom track
-- doesn't compete with it.  We still enable the CVar so the
-- ENCOUNTER_TIMELINE_EVENT_* events keep firing.
----------------------------------------------------------------
local blizzHidden = false

local function HideBlizzardTimeline()
	if blizzHidden then return end
	local bt = _G["EncounterTimeline"]
	if not bt then return end
	blizzHidden = true
	pcall(bt.UnregisterAllEvents, bt)
	bt:Hide()
	if not bt.vtHooked then
		bt:HookScript("OnShow", function(self) self:Hide() end)
		bt.vtHooked = true
	end
	-- Ensure the CVar is on so encounter events fire even without Blizzard's UI
	if C_CVar and C_CVar.SetCVar then
		pcall(C_CVar.SetCVar, "encounterTimelineEnabled", "1")
	elseif SetCVar then
		pcall(SetCVar, "encounterTimelineEnabled", "1")
	end
end

local function RestoreBlizzardTimeline()
	if not blizzHidden then return end
	blizzHidden = false
	local bt = _G["EncounterTimeline"]
	if bt then
		-- Re-register events by re-showing (Blizzard will set them up again)
		bt:Show()
	end
end

----------------------------------------------------------------
-- Enable / disable
----------------------------------------------------------------
local function EnableModule()
	if not HAS_API then return end
	-- Set CVar unconditionally first — events won't fire if this is 0.
	-- HideBlizzardTimeline() only sets it if the Blizzard frame exists, which
	-- may not be the case at addon init time.
	local setFn = (C_CVar and C_CVar.SetCVar) or SetCVar
	if setFn then pcall(setFn, "encounterTimelineEnabled", "1") end
	HideBlizzardTimeline()
	trackFrame:SetScript("OnUpdate", OnUpdate)
	ScanExistingEvents()
	UpdateTrackVisibility()  -- show only if there are active events
end

local function DisableModule()
	trackFrame:SetScript("OnUpdate", nil)
	trackFrame:Hide()
	ReleaseAll()
	if blizzHidden then RestoreBlizzardTimeline() end
end

local function UpdateVisibility()
	local db = GetDB()
	if db and db.enable and HAS_API then
		EnableModule()
	else
		DisableModule()
	end
end

----------------------------------------------------------------
-- Register
----------------------------------------------------------------
VT:RegisterSubModule({
	init = function()
		-- Build the track frame (the "bar they slide on")
		trackFrame = CreateFrame("Frame", "VT_AbilityTimelineTrack", E.UIParent, "BackdropTemplate")
		trackFrame:SetPoint("CENTER", E.UIParent, "CENTER", 200, 0)
		trackFrame:SetFrameStrata("MEDIUM")

		-- ElvUI-style backdrop (same skin as GlobalStyle backgrounds)
		do
			local gdb = E.db.ValuTools and E.db.ValuTools.globalStyle
			trackFrame:SetBackdrop({
				bgFile   = E.media.blankTex,
				edgeFile = E.media.blankTex,
				tile = false, tileSize = 0,
				edgeSize = 1,
				insets = { left=1, right=1, top=1, bottom=1 },
			})
			trackFrame:SetBackdropColor(
				(gdb and gdb.bgR) or 0,
				(gdb and gdb.bgG) or 0,
				(gdb and gdb.bgB) or 0,
				(gdb and gdb.bgA) or 0.5)
			trackFrame:SetBackdropBorderColor(
				(gdb and gdb.borderR) or 0,
				(gdb and gdb.borderG) or 0,
				(gdb and gdb.borderB) or 0)
		end
		VT._styledFrames[trackFrame] = true

		ApplyTrackSize()
		trackFrame:Hide()

		E:CreateMover(trackFrame, "VTAbilityTimelineMover", "ValuTools: Ability Timeline",
			nil, nil, nil, "ALL,GENERAL")

		-- Pre-build the icon pool
		for i = 1, MAX_ICON_POOL do
			iconPool[i] = CreatePooledIcon(trackFrame)
		end

		-- Event listener for encounter timeline and EJ events
		if HAS_API then
			eventListenerFrame = CreateFrame("Frame")
			eventListenerFrame:RegisterEvent("ENCOUNTER_TIMELINE_EVENT_ADDED")
			eventListenerFrame:RegisterEvent("ENCOUNTER_TIMELINE_EVENT_REMOVED")
			eventListenerFrame:RegisterEvent("ENCOUNTER_TIMELINE_EVENT_STATE_CHANGED")
			-- Register encounter start/end to build the EJ mechanic flags map
			eventListenerFrame:RegisterEvent("ENCOUNTER_START")
			eventListenerFrame:RegisterEvent("ENCOUNTER_END")
			eventListenerFrame:SetScript("OnEvent", function(_, event, ...)
				local db = GetDB()
				if not db or not db.enable then return end

				if event == "ENCOUNTER_START" then
					-- args: encounterID, encounterName, difficultyID, groupSize, instanceID
					local encounterID = ...
					-- Defer one frame so EJ data is fully loaded before we query it.
					C_Timer.After(0, function() BuildEJFlagsForEncounter(encounterID) end)
					return
				elseif event == "ENCOUNTER_END" then
					wipe(ejSpellFlags)
					return
				elseif event == "ENCOUNTER_TIMELINE_EVENT_STATE_CHANGED" then
					-- eventID, newState (Finished=2, Canceled=3 — remove icon)
					local eventID, newState = ...
					if newState == 2 or newState == 3 then
						ReleaseIcon(eventID)
					end
					return
				end

				-- ADDED / REMOVED: eventInfo is a table with .id field
				local eventInfo = ...
				local eventID = type(eventInfo) == "table" and eventInfo.id or eventInfo
				if not eventID then return end

				if event == "ENCOUNTER_TIMELINE_EVENT_ADDED" then
					local ok, err = pcall(AssignIcon, eventID)
					if not ok then E:Print("|cffff0000VT Timeline ADDED error:|r " .. tostring(err)) end
				elseif event == "ENCOUNTER_TIMELINE_EVENT_REMOVED" then
					ReleaseIcon(eventID)
				end
			end)
		end

		-- Hook Blizzard_EncounterTimeline load to suppress the built-in UI
		-- (only when our module is enabled)
		local function MaybeSuppressBlizz()
			local db = GetDB()
			if db and db.enable and HAS_API then
				HideBlizzardTimeline()
			end
		end

		local checkLoaded = C_AddOns and C_AddOns.IsAddOnLoaded or IsAddOnLoaded
		if checkLoaded and checkLoaded("Blizzard_EncounterTimeline") then
			MaybeSuppressBlizz()
		else
			local ef2 = CreateFrame("Frame")
			ef2:RegisterEvent("ADDON_LOADED")
			ef2:SetScript("OnEvent", function(_, _, addon)
				if addon == "Blizzard_EncounterTimeline" then
					ef2:UnregisterEvent("ADDON_LOADED")
					MaybeSuppressBlizz()
				end
			end)
		end

		-- Apply GlobalStyle color updates when ElvUI refreshes media
		if E.UpdateMedia then
			hooksecurefunc(E, "UpdateMedia", function()
				local db = GetDB()
				if db and db.enable then
					RefreshAllIconStyles()
				end
			end)
		end

		UpdateVisibility()
	end,

	options = function(args)
		local function isDisabled()
			return not (E.db.ValuTools.abilityTimeline.enable and HAS_API)
		end

		args.abilityTimeline = {
			order = 10, type = "group", name = "Ability Timeline",
			args = {
				header = { order = 0, type = "header", name = "Ability Timeline" },
				desc = {
					order = 1, type = "description",
					name = "Replaces Blizzard's Encounter Timeline with a custom ElvUI-styled track.\n"
					    .. "Ability icons slide along the track as their cast approaches.\n"
					    .. "Requires WoW 12.x retail (C_EncounterTimeline API).\n"
					    .. (HAS_API and "" or "\n|cffff4444The C_EncounterTimeline API is not available on this client.|r\n"),
				},
				enable = {
					order = 2, type = "toggle", name = "Enable",
					desc = "Enable the custom ability timeline track.",
					get = function() return E.db.ValuTools.abilityTimeline.enable end,
					set = function(_, v)
						E.db.ValuTools.abilityTimeline.enable = v
						UpdateVisibility()
					end,
				},

				-- ── Track geometry ──────────────────────────────────────
				trackHeader = { order = 10, type = "header", name = "Track / Bar" },
				orientation = {
					order = 11, type = "select", name = "Orientation",
					desc = "Direction abilities travel. Vertical = top→bottom. Horizontal = right→left.",
					values = { VERTICAL="Vertical", HORIZONTAL="Horizontal" },
					disabled = isDisabled,
					get = function() return E.db.ValuTools.abilityTimeline.orientation or "VERTICAL" end,
					set = function(_, v)
						E.db.ValuTools.abilityTimeline.orientation = v
						ApplyTrackSize()
						for id, f in pairs(activeIcons) do PositionIcon(f, id) end
					end,
				},
				inverseDir = {
					order = 12, type = "toggle", name = "Inverse Direction",
					desc = "Flip the travel direction (now end switches from bottom/left to top/right).",
					disabled = isDisabled,
					get = function() return E.db.ValuTools.abilityTimeline.inverseDir end,
					set = function(_, v)
						E.db.ValuTools.abilityTimeline.inverseDir = v
						for id, f in pairs(activeIcons) do PositionIcon(f, id) end
					end,
				},
				travelSize = {
					order = 13, type = "range", name = "Track Length",
					desc = "Length of the sliding axis in pixels.",
					min = 50, max = 1000, step = 1,
					disabled = isDisabled,
					get = function() return E.db.ValuTools.abilityTimeline.travelSize or 400 end,
					set = function(_, v)
						E.db.ValuTools.abilityTimeline.travelSize = v
						ApplyTrackSize()
						for id, f in pairs(activeIcons) do PositionIcon(f, id) end
					end,
				},
				otherSize = {
					order = 14, type = "range", name = "Track Thickness",
					desc = "Size of the track perpendicular to travel (height if vertical, width if horizontal).",
					min = 10, max = 300, step = 0.1,
					disabled = isDisabled,
					get = function() return E.db.ValuTools.abilityTimeline.otherSize or 60 end,
					set = function(_, v)
						E.db.ValuTools.abilityTimeline.otherSize = v
						ApplyTrackSize()
					end,
				},
				thresholdTime = {
					order = 15, type = "range", name = "Threshold Time (s)",
					desc = "Abilities with more than N seconds remaining park at the entry edge. They slide through the bar during their final N seconds and disappear at 0.",
					min = 5, max = 120, step = 1,
					disabled = isDisabled,
					get = function() return E.db.ValuTools.abilityTimeline.thresholdTime or 10 end,
					set = function(_, v)
						E.db.ValuTools.abilityTimeline.thresholdTime = v
					end,
				},

				-- ── Queue (icons parked beyond threshold) ───────────────
				queueHeader = { order = 16, type = "header", name = "Queue (Beyond Threshold)" },
				queueBarGap = {
					order = 17, type = "range", name = "Gap from Bar Edge",
					desc = "Distance in pixels between the bar's entry edge and the nearest queued icon.",
					min = 0, max = 60, step = 0.1,
					disabled = isDisabled,
					get = function() return E.db.ValuTools.abilityTimeline.queueBarGap or 8 end,
					set = function(_, v) E.db.ValuTools.abilityTimeline.queueBarGap = v end,
				},
				queueSpacing = {
					order = 18, type = "range", name = "Icon Spacing",
					desc = "Gap in pixels between each icon in the queue.",
					min = 0, max = 40, step = 0.1,
					disabled = isDisabled,
					get = function() return E.db.ValuTools.abilityTimeline.queueSpacing or 4 end,
					set = function(_, v) E.db.ValuTools.abilityTimeline.queueSpacing = v end,
				},

				-- ── Icons ───────────────────────────────────────────────
				iconHeader = { order = 20, type = "header", name = "Icons" },
				iconSize = {
					order = 21, type = "range", name = "Icon Size",
					desc = "Square size of each ability icon in pixels.",
					min = 10, max = 80, step = 0.1,
					disabled = isDisabled,
					get = function() return E.db.ValuTools.abilityTimeline.iconSize or 40 end,
					set = function(_, v)
						E.db.ValuTools.abilityTimeline.iconSize = v
						RefreshAllIconStyles()
					end,
				},

				-- ── Spell name text ─────────────────────────────────────
				nameHeader = { order = 30, type = "header", name = "Spell Name Text" },
				showSpellName = {
					order = 31, type = "toggle", name = "Show Spell Name",
					disabled = isDisabled,
					get = function() return E.db.ValuTools.abilityTimeline.showSpellName ~= false end,
					set = function(_, v)
						E.db.ValuTools.abilityTimeline.showSpellName = v
						RefreshAllIconStyles()
					end,
				},
				nameAnchor = {
					order = 32, type = "select", name = "Text Side",
					desc = "Which edge of the icon the spell name appears next to.",
					values = EDGE4,
					disabled = isDisabled,
					get = function() return E.db.ValuTools.abilityTimeline.nameAnchor or "RIGHT" end,
					set = function(_, v)
						E.db.ValuTools.abilityTimeline.nameAnchor = v
						RefreshAllIconStyles()
					end,
				},
				nameOffsetX = {
					order = 33, type = "range", name = "Name X Offset",
					min = -50, max = 50, step = 0.1,
					disabled = isDisabled,
					get = function() return E.db.ValuTools.abilityTimeline.nameOffsetX or 6 end,
					set = function(_, v)
						E.db.ValuTools.abilityTimeline.nameOffsetX = v
						RefreshAllIconStyles()
					end,
				},
				nameOffsetY = {
					order = 34, type = "range", name = "Name Y Offset",
					min = -50, max = 50, step = 0.1,
					disabled = isDisabled,
					get = function() return E.db.ValuTools.abilityTimeline.nameOffsetY or 0 end,
					set = function(_, v)
						E.db.ValuTools.abilityTimeline.nameOffsetY = v
						RefreshAllIconStyles()
					end,
				},
				nameFontSize = {
					order = 35, type = "range", name = "Name Font Size",
					min = 6, max = 24, step = 0.1,
					disabled = isDisabled,
					get = function() return E.db.ValuTools.abilityTimeline.nameFontSize or 11 end,
					set = function(_, v)
						E.db.ValuTools.abilityTimeline.nameFontSize = v
						RefreshAllIconStyles()
					end,
				},

				-- ── Support icons ───────────────────────────────────────
				suppHeader = { order = 37, type = "header", name = "Support Icons" },
				suppDesc = {
					order = 38, type = "description",
					name = "Small role/mechanic/dispel icons displayed below the spell name. "
						.. "Populated from encounter timeline mechanic data (tank, healer, magic, curse, etc.).\n",
				},
				showSupportIcons = {
					order = 39, type = "toggle", name = "Show Support Icons",
					disabled = isDisabled,
					get = function() return E.db.ValuTools.abilityTimeline.showSupportIcons ~= false end,
					set = function(_, v)
						E.db.ValuTools.abilityTimeline.showSupportIcons = v
						RefreshAllIconStyles()
					end,
				},
				supportIconSize = {
					order = 40, type = "range", name = "Icon Size",
					desc = "Square size of each support icon in pixels.",
					min = 6, max = 32, step = 1,
					disabled = isDisabled,
					get = function() return E.db.ValuTools.abilityTimeline.supportIconSize or 12 end,
					set = function(_, v)
						E.db.ValuTools.abilityTimeline.supportIconSize = v
						RefreshAllIconStyles()
					end,
				},
				supportIconGap = {
					order = 41, type = "range", name = "Icon Spacing",
					desc = "Gap between support icons, and between the spell name and the icon row.",
					min = 0, max = 16, step = 1,
					disabled = isDisabled,
					get = function() return E.db.ValuTools.abilityTimeline.supportIconGap or 2 end,
					set = function(_, v)
						E.db.ValuTools.abilityTimeline.supportIconGap = v
						RefreshAllIconStyles()
					end,
				},

				-- ── Countdown text ──────────────────────────────────────
				cdHeader = { order = 50, type = "header", name = "Countdown Text" },
				showCooldown = {
					order = 51, type = "toggle", name = "Show Countdown",
					disabled = isDisabled,
					get = function() return E.db.ValuTools.abilityTimeline.showCooldown ~= false end,
					set = function(_, v)
						E.db.ValuTools.abilityTimeline.showCooldown = v
						RefreshAllIconStyles()
					end,
				},
				cdAnchor = {
					order = 52, type = "select", name = "Countdown Anchor",
					desc = "Where on the icon the countdown number is anchored.",
					values = ANCHORS9,
					disabled = isDisabled,
					get = function() return E.db.ValuTools.abilityTimeline.cdAnchor or "CENTER" end,
					set = function(_, v)
						E.db.ValuTools.abilityTimeline.cdAnchor = v
						RefreshAllIconStyles()
					end,
				},
				cdOffsetX = {
					order = 53, type = "range", name = "Countdown X Offset",
					min = -50, max = 50, step = 0.1,
					disabled = isDisabled,
					get = function() return E.db.ValuTools.abilityTimeline.cdOffsetX or 0 end,
					set = function(_, v)
						E.db.ValuTools.abilityTimeline.cdOffsetX = v
						RefreshAllIconStyles()
					end,
				},
				cdOffsetY = {
					order = 54, type = "range", name = "Countdown Y Offset",
					min = -50, max = 50, step = 0.1,
					disabled = isDisabled,
					get = function() return E.db.ValuTools.abilityTimeline.cdOffsetY or 0 end,
					set = function(_, v)
						E.db.ValuTools.abilityTimeline.cdOffsetY = v
						RefreshAllIconStyles()
					end,
				},
				cdFontSize = {
					order = 55, type = "range", name = "Countdown Font Size",
					min = 6, max = 24, step = 0.1,
					disabled = isDisabled,
					get = function() return E.db.ValuTools.abilityTimeline.cdFontSize or 11 end,
					set = function(_, v)
						E.db.ValuTools.abilityTimeline.cdFontSize = v
						RefreshAllIconStyles()
					end,
				},
			},
		}
	end,
})
