local E, L, V, P, G = unpack(ElvUI)
local VT = E:GetModule("ValuTools")
local VT_FONT = (E.Libs and E.Libs.LSM and E.Libs.LSM:Fetch("font", "Expressway"))
	or E.media.normFont

-- This module requires the C_EncounterTimeline API (available in 12.x retail).
-- If the API is absent the module registers no-ops and adds a disabled options tab.
local HAS_API = C_EncounterTimeline ~= nil

----------------------------------------------------------------
-- Defaults
----------------------------------------------------------------
P.ValuTools.abilityTimeline = {
	enable = false,
	breakTimer = true, -- show DBM/BigWigs break timers on the track
	-- Pull countdown (RAID_WARNING number detection)
	countdown = {
		enable = false,
		fontSize = 60,
		colorR = 1,
		colorG = 1,
		colorB = 1,
		displayDuration = 1.1, -- seconds each number is shown before auto-hiding
		suppressBlizzard = false, -- hide Blizzard RaidWarningFrame for countdown messages
	},
	-- Track geometry
	travelSize = 400, -- length along the travel axis (px)
	otherSize = 60, -- size on the perpendicular axis (px)
	orientation = "VERTICAL", -- "VERTICAL" | "HORIZONTAL"
	inverseDir = false, -- flip direction of travel
	thresholdTime = 10, -- seconds; abilities enter bar at this point and slide to 0
	-- Queue (icons parked beyond the threshold)
	queueBarGap = 8, -- px gap between bar edge and nearest queued icon
	queueSpacing = 4, -- px between queued icons
	-- Icons
	iconSize = 40,
	-- Spell name text
	showSpellName = true,
	nameOffsetX = 6,
	nameOffsetY = 0,
	nameFontSize = 11,
	-- Countdown text
	showCooldown = true,
	cdAnchor = "CENTER",
	cdOffsetX = 0,
	cdOffsetY = 0,
	cdFontSize = 11,
	-- Spell name side (support icons go on the opposite side)
	textSide = "RIGHT", -- vertical orientation: "LEFT" or "RIGHT"
	textSideHoriz = "BOTTOM", -- horizontal orientation: "TOP" or "BOTTOM"
	-- Support icons (corner/edge overlays on the ability icon)
	showSupportIcons = true,
	supportIconSize = 11,
	supportIconGap = 2,
}

----------------------------------------------------------------
-- Constants / locals
----------------------------------------------------------------
local MAX_ICON_POOL = 30
local UPDATE_RATE = 0.05 -- seconds between position/text refresh

local ANCHORS9 = {
	TOPLEFT = "Top Left",
	TOP = "Top",
	TOPRIGHT = "Top Right",
	LEFT = "Left",
	CENTER = "Center",
	RIGHT = "Right",
	BOTTOMLEFT = "Bottom Left",
	BOTTOM = "Bottom",
	BOTTOMRIGHT = "Bottom Right",
}

----------------------------------------------------------------
-- Runtime state
----------------------------------------------------------------
local trackFrame
local iconPool = {} -- pre-created frames; hidden = available
local activeIcons = {} -- [eventID] = frame
VT._debugTimelineIcons = activeIcons -- exposed for /vttimeline diagnostics
local eventListenerFrame
local UpdateTrackVisibility -- forward declaration; assigned below ReleaseAll

-- Pull countdown frame (separate VT Mover frame)
local countdownFrame
local countdownHideTimer = nil
local countdownTimers = {}

-- BigWigs M+ countdown integration (set inside init's do-block)
local vtATBWReceiver = {}
local atBWRegistered = false
local TriggerCountdownFromBW -- assigned once the inner functions exist

local function GetDB() return E.db.ValuTools and E.db.ValuTools.abilityTimeline end
local function GetCountdownDB()
	local db = GetDB()
	return db and db.countdown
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
	icon:SetPoint("TOPLEFT", f, "TOPLEFT", 1, -1)
	icon:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -1, 1)
	icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
	f.SpellIcon = icon

	-- OVERLAY border lines (always on top of icon texture)
	local function MakeLine()
		local t = f:CreateTexture(nil, "OVERLAY", nil, 7)
		t:SetTexture(E.media.blankTex)
		return t
	end
	local top = MakeLine()
	top:SetPoint("TOPLEFT", f, "TOPLEFT", 0, 0)
	top:SetPoint("TOPRIGHT", f, "TOPRIGHT", 0, 0)
	top:SetHeight(1)
	local bottom = MakeLine()
	bottom:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", 0, 0)
	bottom:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", 0, 0)
	bottom:SetHeight(1)
	local left = MakeLine()
	left:SetPoint("TOPLEFT", f, "TOPLEFT", 0, 0)
	left:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", 0, 0)
	left:SetWidth(1)
	local right = MakeLine()
	right:SetPoint("TOPRIGHT", f, "TOPRIGHT", 0, 0)
	right:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", 0, 0)
	right:SetWidth(1)
	f.vtBorders = { top = top, bottom = bottom, left = left, right = right }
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

	-- Support icon overlay: child frame at a higher frame level so its textures
	-- always render above f's border lines regardless of sublevel ordering.
	-- Textures are set manually via GetSectionInfo flags — no SetEventIconTextures (taint).
	local supOverlay = CreateFrame("Frame", nil, f)
	supOverlay:SetAllPoints(f)
	supOverlay:SetFrameLevel(f:GetFrameLevel() + 5)
	f.supportOverlay = supOverlay

	f.dangerTexture = supOverlay:CreateTexture(nil, "OVERLAY")
	f.dangerTexture:Hide()
	f.dispelTextures = {}
	for i = 1, 6 do
		local t = supOverlay:CreateTexture(nil, "OVERLAY")
		t:Hide()
		f.dispelTextures[i] = t
	end
	f.roleTextures = {}
	for i = 1, 3 do
		local t = supOverlay:CreateTexture(nil, "OVERLAY")
		t:Hide()
		f.roleTextures[i] = t
	end
	-- Flat alias (10 textures) so ApplyIconStyle and ReleaseIcon iterate uniformly.
	f.supportTextures = { f.dangerTexture }
	for _, t in ipairs(f.dispelTextures) do
		f.supportTextures[#f.supportTextures + 1] = t
	end
	for _, t in ipairs(f.roleTextures) do
		f.supportTextures[#f.supportTextures + 1] = t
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
	local sz = db.iconSize or 40
	local font = VT_FONT or "Fonts\\FRIZQT__.TTF"

	f:SetSize(sz, sz)
	VT:ApplySegmentStyle(f)

	-- Spell name: orientation + side-aware placement
	local horiz = (db.orientation or "VERTICAL") == "HORIZONTAL"
	local showName = db.showSpellName ~= false
	f.SpellName:SetShown(showName)
	if showName then
		f.SpellName:SetFont(font, db.nameFontSize or 11, "OUTLINE")
		f.SpellName:ClearAllPoints()
		if horiz then
			local side = db.textSideHoriz or "BOTTOM"
			if side == "TOP" then
				f.SpellName:SetPoint("BOTTOM", f, "TOP", db.nameOffsetY or 0, db.nameOffsetX or 4)
			else
				f.SpellName:SetPoint(
					"TOP",
					f,
					"BOTTOM",
					db.nameOffsetY or 0,
					-(db.nameOffsetX or 4)
				)
			end
		else
			local side = db.textSide or "RIGHT"
			if side == "LEFT" then
				f.SpellName:SetPoint(
					"RIGHT",
					f,
					"LEFT",
					-(db.nameOffsetX or 4),
					db.nameOffsetY or 0
				)
			else
				f.SpellName:SetPoint("LEFT", f, "RIGHT", db.nameOffsetX or 4, db.nameOffsetY or 0)
			end
		end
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
end

----------------------------------------------------------------
-- Support icons (role / dispel / danger)
-- Uses C_EncounterTimeline.SetEventIconTextures (3 separate calls per mask category):
--   mask=1   → 1 texture  (bit 0: danger)
--   mask=126 → 6 textures (bits 1-6: dispel types)
--   mask=896 → 3 textures (bits 7-9: tank/healer/dps)
-- All 10 textures must be shown BEFORE calling SetEventIconTextures — the API sets
-- the texture and alpha but does NOT call Show. Non-applicable slots get alpha=0.
-- NEVER read GetAlpha() after SetEventIconTextures — returns a secret value.
----------------------------------------------------------------
local function UpdateSupportIcons(f)
	if not f.supportTextures then return end
	local db = GetDB()
	if not db or db.showSupportIcons == false then
		for _, t in ipairs(f.supportTextures) do
			t:Hide()
		end
		return
	end
	if not f._eventID then
		for _, t in ipairs(f.supportTextures) do
			t:Hide()
		end
		return
	end

	local supSz = db.supportIconSize or 12
	local supGap = db.supportIconGap or 2
	local horiz = (db.orientation or "VERTICAL") == "HORIZONTAL"

	-- Position all support textures. SetEventIconTextures controls which are visible
	-- via alpha (1=applicable, 0=not applicable) — we just need them placed correctly.
	-- Support icons go on the OPPOSITE side from the spell name text.
	local dt = f.dangerTexture
	dt:SetSize(supSz, supSz)
	dt:ClearAllPoints()

	for i, t in ipairs(f.dispelTextures) do
		t:SetSize(supSz, supSz)
		t:ClearAllPoints()
	end
	for _, t in ipairs(f.roleTextures) do
		t:SetSize(supSz, supSz)
		t:ClearAllPoints()
	end

	local roles = f.roleTextures -- roles[1]=tank, roles[2]=healer, roles[3]=dps
	local iconSz = db.iconSize or 40
	local roleGap = 0 -- no gap between role icons (tank/healer/dps packed together)
	-- Dispel center: vertically midpoint between danger-bottom and roles-top.
	-- danger occupies [0, -supSz]; roles align with icon bottom [-iconSz, -(iconSz-supSz)].
	-- Center of the gap = -supSz - (iconSz - 2*supSz)/2 = -(iconSz/2).
	-- TOP of dispel icon at that center minus half supSz = -(iconSz - supSz)/2.
	local dispelOffV = -math.floor((iconSz - supSz) / 2)
	-- Dispel center for horizontal: midpoint between danger-right and roles-left edge.
	local dispelOffH = math.floor((iconSz - supSz) / 2)

	if horiz then
		local side = db.textSideHoriz or "BOTTOM"
		if side == "BOTTOM" then
			-- Text is BELOW → support icons go ABOVE the ability icon.
			-- Danger: left edge aligned. Roles: right edge aligned. Dispel: centred.
			dt:SetPoint("BOTTOMLEFT", f, "TOPLEFT", 0, supGap)
			for _, t in ipairs(f.dispelTextures) do
				t:SetPoint("BOTTOMLEFT", f, "TOPLEFT", dispelOffH, supGap)
			end
			roles[1]:SetPoint("BOTTOMRIGHT", f, "TOPRIGHT", 0, supGap)
			roles[2]:SetPoint("BOTTOMLEFT", roles[1], "BOTTOMRIGHT", roleGap, 0)
			roles[3]:SetPoint("BOTTOMLEFT", roles[2], "BOTTOMRIGHT", roleGap, 0)
		else
			-- side == "TOP": text is ABOVE → support icons go BELOW.
			dt:SetPoint("TOPLEFT", f, "BOTTOMLEFT", 0, -supGap)
			for _, t in ipairs(f.dispelTextures) do
				t:SetPoint("TOPLEFT", f, "BOTTOMLEFT", dispelOffH, -supGap)
			end
			roles[1]:SetPoint("TOPRIGHT", f, "BOTTOMRIGHT", 0, -supGap)
			roles[2]:SetPoint("TOPLEFT", roles[1], "TOPRIGHT", roleGap, 0)
			roles[3]:SetPoint("TOPLEFT", roles[2], "TOPRIGHT", roleGap, 0)
		end
	else
		local side = db.textSide or "RIGHT"
		if side == "RIGHT" then
			-- Text is RIGHT → support icons go LEFT.
			-- Danger: top of icon. Roles: bottom of icon. Dispel: centred between them.
			dt:SetPoint("TOPRIGHT", f, "TOPLEFT", -supGap, 0)
			for _, t in ipairs(f.dispelTextures) do
				t:SetPoint("TOPRIGHT", f, "TOPLEFT", -supGap, dispelOffV)
			end
			roles[1]:SetPoint("BOTTOMRIGHT", f, "BOTTOMLEFT", -supGap, 0)
			roles[2]:SetPoint("TOPRIGHT", roles[1], "TOPLEFT", -roleGap, 0)
			roles[3]:SetPoint("TOPRIGHT", roles[2], "TOPLEFT", -roleGap, 0)
		else
			-- side == "LEFT": text is LEFT → support icons go RIGHT.
			dt:SetPoint("TOPLEFT", f, "TOPRIGHT", supGap, 0)
			for _, t in ipairs(f.dispelTextures) do
				t:SetPoint("TOPLEFT", f, "TOPRIGHT", supGap, dispelOffV)
			end
			roles[1]:SetPoint("BOTTOMLEFT", f, "BOTTOMRIGHT", supGap, 0)
			roles[2]:SetPoint("TOPLEFT", roles[1], "TOPRIGHT", roleGap, 0)
			roles[3]:SetPoint("TOPLEFT", roles[2], "TOPRIGHT", roleGap, 0)
		end
	end

	-- Show all first, then SetEventIconTextures sets texture + alpha per-slot
	for _, t in ipairs(f.supportTextures) do
		t:Show()
	end
	pcall(C_EncounterTimeline.SetEventIconTextures, f._eventID, 1, { f.dangerTexture })
	pcall(C_EncounterTimeline.SetEventIconTextures, f._eventID, 126, f.dispelTextures)
	pcall(C_EncounterTimeline.SetEventIconTextures, f._eventID, 896, f.roleTextures)
end

local function RefreshAllIconStyles()
	for _, f in pairs(activeIcons) do
		ApplyIconStyle(f)
		UpdateSupportIcons(f)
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
	local h = horiz and (db.otherSize or 60) or (db.travelSize or 400)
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
	local threshold = db.thresholdTime or 10
	local travelSize = db.travelSize or 400
	local horiz = (db.orientation or "VERTICAL") == "HORIZONTAL"
	local inverse = db.inverseDir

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
-- PERF (2026-09-10): `parked` and every {f=,rem=} entry inside it were fresh
-- tables allocated on EVERY call - this runs at 20Hz (the OnUpdate throttle
-- above) for as long as any icon sits queued past the threshold, i.e.
-- continuously through busy boss/M+ pulls. `parked` is now a persistent,
-- reused array (truncated to the current count via trailing nils instead of
-- reallocated), backed by a small pool of reused {f=,rem=} sub-tables that
-- grows lazily up to the icon pool's own 30-slot cap and is never freed after
-- that - a steady-state call allocates nothing. The sort comparator is also
-- hoisted to a named, stateless module-level function instead of a fresh
-- closure per call.
local parkedQueue = {}
local parkedPool = {}

local function SortByRemainingAscending(a, b) return a.rem < b.rem end

local function UpdateQueuedIconPositions()
	if not trackFrame then return end
	local db = GetDB()
	if not db then return end

	local threshold = db.thresholdTime or 10
	local iconSz = db.iconSize or 40
	local barGap = db.queueBarGap or 8
	local spacing = db.queueSpacing or 4
	local horiz = (db.orientation or "VERTICAL") == "HORIZONTAL"
	local inverse = db.inverseDir

	-- Gather parked icons into the reused pool/queue
	local parkedCount = 0
	for eventID, f in pairs(activeIcons) do
		local ok, rem = pcall(C_EncounterTimeline.GetEventTimeRemaining, eventID)
		if ok and rem and rem > threshold then
			parkedCount = parkedCount + 1
			local entry = parkedPool[parkedCount]
			if not entry then
				entry = {}
				parkedPool[parkedCount] = entry
			end
			entry.f, entry.rem = f, rem
			parkedQueue[parkedCount] = entry
		end
	end
	-- Truncate to this call's actual count so table.sort's #parkedQueue matches
	-- (any leftover references from a call with more parked icons than this one).
	for i = #parkedQueue, parkedCount + 1, -1 do
		parkedQueue[i] = nil
	end
	if parkedCount == 0 then return end

	-- Sort ascending: lowest remaining = closest to entering = nearest bar edge
	table.sort(parkedQueue, SortByRemainingAscending)

	for i, entry in ipairs(parkedQueue) do
		local offset = barGap + (i - 1) * (iconSz + spacing)
		local f = entry.f
		f:ClearAllPoints()
		if horiz then
			if inverse then
				f:SetPoint("CENTER", trackFrame, "LEFT", -offset, 0)
			else
				f:SetPoint("CENTER", trackFrame, "RIGHT", offset, 0)
			end
		else
			if inverse then
				f:SetPoint("CENTER", trackFrame, "BOTTOM", 0, -offset)
			else
				f:SetPoint("CENTER", trackFrame, "TOP", 0, offset)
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
	return nil -- pool exhausted (shouldn't happen with 30 slots)
end

local function AssignIcon(eventID)
	if activeIcons[eventID] then return end
	local db = GetDB()
	if not db then return end

	local ok, info = pcall(C_EncounterTimeline.GetEventInfo, eventID)
	if not ok or not info then return end

	local f = AcquireIcon()
	if not f then return end

	-- Icon: try every field name 12.x has used, then GetSpellTexture by spellID.
	local iconTex = info.iconFileDataID
		or info.iconFileID
		or info.icon
		or info.iconTexture
		or info.texture
	f._eventID = eventID -- stored for SetEventIconTextures calls in UpdateSupportIcons
	if not iconTex and info.spellID and not issecretvalue(info.spellID) then
		local getTexFn = (C_Spell and C_Spell.GetSpellTexture) or _G.GetSpellTexture
		if getTexFn then
			local texOk, tex = pcall(getTexFn, info.spellID)
			if texOk and tex then iconTex = tex end
		end
	end
	f.SpellIcon:SetTexture(iconTex)
	f.SpellName:SetText(info.overrideName or info.spellName or info.name or "")
	f.Cooldown:SetText("")
	f._vtCdText = ""
	ApplyIconStyle(f)
	activeIcons[eventID] = f
	f:Show()
	PositionIcon(f, eventID)
	UpdateTrackVisibility()
	UpdateSupportIcons(f)
end

local function ReleaseIcon(eventID)
	local f = activeIcons[eventID]
	if not f then return end
	f:Hide()
	f.SpellIcon:SetTexture(nil)
	f.SpellName:SetText("")
	f.Cooldown:SetText("")
	f._vtCdText = ""
	for _, t in ipairs(f.supportTextures or {}) do
		t:SetTexture(nil)
		t:Hide()
	end
	f._eventID = nil
	activeIcons[eventID] = nil
	UpdateTrackVisibility()
end

local function ReleaseAll()
	for id in pairs(activeIcons) do
		ReleaseIcon(id)
	end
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
				local scanOk, err = pcall(AssignIcon, eventID)
				if not scanOk then
					VT:DebugPrint(
						"abilityTimeline",
						"|cffff0000VT Timeline Scan error:|r " .. tostring(err)
					)
				end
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

	local showCD = db.showCooldown ~= false

	for eventID, f in pairs(activeIcons) do
		-- Countdown text only changes once per second; the 20Hz tick re-sets it only
		-- when the displayed value differs (SetText re-lays the FontString out).
		local text = ""
		if showCD then
			local ok, remaining = pcall(C_EncounterTimeline.GetEventTimeRemaining, eventID)
			if ok and remaining and remaining > 0 then
				local secs = math.ceil(remaining)
				text = secs >= 60 and string.format("%d:%02d", math.floor(secs / 60), secs % 60)
					or secs
			end
		end
		if f._vtCdText ~= text then
			f._vtCdText = text
			f.Cooldown:SetText(text)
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
		bt.vtHooked = true -- luacheck: ignore 122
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
	UpdateTrackVisibility() -- show only if there are active events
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
	debugKey = "abilityTimeline",
	debugLabel = "Ability Timeline",
	init = function()
		-- Build the track frame (the "bar they slide on")
		trackFrame = CreateFrame("Frame", "VT_AbilityTimelineTrack", E.UIParent, "BackdropTemplate")
		trackFrame:SetPoint("CENTER", E.UIParent, "CENTER", 200, 0)
		trackFrame:SetFrameStrata("MEDIUM")

		-- ElvUI-style backdrop (same skin as GlobalStyle backgrounds)
		do
			local gdb = E.db.ValuTools and E.db.ValuTools.globalStyle
			trackFrame:SetBackdrop({
				bgFile = E.media.blankTex,
				edgeFile = E.media.blankTex,
				tile = false,
				tileSize = 0,
				edgeSize = 1,
				insets = { left = 1, right = 1, top = 1, bottom = 1 },
			})
			trackFrame:SetBackdropColor(
				(gdb and gdb.bgR) or 0,
				(gdb and gdb.bgG) or 0,
				(gdb and gdb.bgB) or 0,
				(gdb and gdb.bgA) or 0.5
			)
			trackFrame:SetBackdropBorderColor(
				(gdb and gdb.borderR) or 0,
				(gdb and gdb.borderG) or 0,
				(gdb and gdb.borderB) or 0
			)
		end
		VT._styledFrames[trackFrame] = true

		ApplyTrackSize()
		trackFrame:Hide()

		E:CreateMover(
			trackFrame,
			"VTAbilityTimelineMover",
			"ValuTools: Ability Timeline",
			nil,
			nil,
			nil,
			"ALL,GENERAL,VALUTOOLS"
		)

		-- Pre-build the icon pool
		for i = 1, MAX_ICON_POOL do
			iconPool[i] = CreatePooledIcon(trackFrame)
		end

		-- Event listener for encounter timeline events
		if HAS_API then
			eventListenerFrame = CreateFrame("Frame")
			eventListenerFrame:RegisterEvent("ENCOUNTER_TIMELINE_EVENT_ADDED")
			eventListenerFrame:RegisterEvent("ENCOUNTER_TIMELINE_EVENT_REMOVED")
			eventListenerFrame:RegisterEvent("ENCOUNTER_TIMELINE_EVENT_STATE_CHANGED")
			eventListenerFrame:RegisterEvent("ENCOUNTER_END")
			eventListenerFrame:SetScript("OnEvent", function(_, event, ...)
				local db = GetDB()
				if not db or not db.enable then return end

				-- Clear all active icons when the encounter ends (win or wipe)
				if event == "ENCOUNTER_END" then
					ReleaseAll()
					return
				end

				if event == "ENCOUNTER_TIMELINE_EVENT_STATE_CHANGED" then
					-- eventID, newState (Finished=2, Canceled=3 — remove icon)
					local eventID, newState = ...
					if newState == 2 or newState == 3 then ReleaseIcon(eventID) end
					return
				end

				-- ADDED / REMOVED: eventInfo is a table with .id field
				local eventInfo = ...
				local eventID = type(eventInfo) == "table" and eventInfo.id or eventInfo
				if not eventID then return end

				if event == "ENCOUNTER_TIMELINE_EVENT_ADDED" then
					local ok, err = pcall(AssignIcon, eventID)
					if not ok then
						VT:DebugPrint(
							"abilityTimeline",
							"|cffff0000VT Timeline ADDED error:|r " .. tostring(err)
						)
					end
				elseif event == "ENCOUNTER_TIMELINE_EVENT_REMOVED" then
					ReleaseIcon(eventID)
				end
			end)
		end

		-- Hook Blizzard_EncounterTimeline load to suppress the built-in UI
		-- (only when our module is enabled)
		local function MaybeSuppressBlizz()
			local db = GetDB()
			if db and db.enable and HAS_API then HideBlizzardTimeline() end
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
				if db and db.enable then RefreshAllIconStyles() end
			end)
		end

		-- Pull countdown frame
		do
			countdownFrame = CreateFrame("Frame", "VT_CountdownFrame", E.UIParent)
			countdownFrame:SetSize(120, 80)
			countdownFrame:SetPoint("CENTER", E.UIParent, "CENTER", 0, 100)
			countdownFrame:SetFrameStrata("HIGH")
			local cfs = countdownFrame:CreateFontString(nil, "OVERLAY")
			cfs:SetFont(VT_FONT, 60, "OUTLINE")
			cfs:SetPoint("CENTER", countdownFrame, "CENTER", 0, 0)
			countdownFrame.fs = cfs
			countdownFrame:Hide()
			E:CreateMover(
				countdownFrame,
				"VTCountdownMover",
				"ValuTools: Countdown",
				nil,
				nil,
				nil,
				"ALL,GENERAL,VALUTOOLS"
			)

			-- Native Blizzard pull-timer events (used by BigWigs, DBM, /countdown)
			local cdFrame = CreateFrame("Frame")
			cdFrame:RegisterEvent("START_PLAYER_COUNTDOWN")
			cdFrame:RegisterEvent("CANCEL_PLAYER_COUNTDOWN")
			cdFrame:RegisterEvent("START_TIMER")
			pcall(cdFrame.RegisterEvent, cdFrame, "STOP_TIMER")

			local function CancelCountdown()
				for _, t in ipairs(countdownTimers) do
					pcall(t.Cancel, t)
				end
				wipe(countdownTimers)
				if countdownHideTimer then
					countdownHideTimer:Cancel()
					countdownHideTimer = nil
				end
				countdownFrame:Hide()
			end

			local function ShowNumber(num, cdb)
				cfs:SetFont(VT_FONT, cdb.fontSize or 60, "OUTLINE")
				cfs:SetTextColor(cdb.colorR or 1, cdb.colorG or 1, cdb.colorB or 1)
				cfs:SetText(tostring(num))
				countdownFrame:Show()

				if cdb.suppressBlizzard then
					local rwf = _G.RaidWarningFrame
					if rwf then
						C_Timer.After(0, function()
							if rwf:IsShown() then rwf:Hide() end
						end)
					end
				end

				if countdownHideTimer then countdownHideTimer:Cancel() end
				local dur = cdb.displayDuration or 1.1
				countdownHideTimer = C_Timer.NewTimer(dur, function()
					countdownHideTimer = nil
					countdownFrame:Hide()
				end)
			end

			cdFrame:SetScript("OnEvent", function(_, event, _, timeSeconds)
				if event == "CANCEL_PLAYER_COUNTDOWN" or event == "STOP_TIMER" then
					CancelCountdown()
					return
				end
				CancelCountdown()
				local cdb = GetCountdownDB()
				if not cdb or not cdb.enable then return end

				local total
				if event == "START_PLAYER_COUNTDOWN" then
					if VT.API.IsEncounterInProgress() then return end
					total = math.floor(timeSeconds or 10)
				elseif event == "START_TIMER" then
					-- Skip long BG prep timers (60s+); only show short countdowns (arenas, scenarios)
					total = math.floor(timeSeconds or 0)
					if total > 30 then return end
				end
				if not total or total < 1 then return end

				-- Schedule one display per second: N shows at delay 0, N-1 at delay 1, …, 1 at delay N-1
				for i = total, 1, -1 do
					local delay = total - i
					local num = i
					local t = C_Timer.NewTimer(delay, function()
						local d = GetCountdownDB()
						if d and d.enable then ShowNumber(num, d) end
					end)
					countdownTimers[#countdownTimers + 1] = t
				end
			end)

			-- Shared trigger used by the BigWigs M+ message path
			TriggerCountdownFromBW = function(duration)
				local cdb = GetCountdownDB()
				CancelCountdown()
				if not cdb or not cdb.enable then return end
				local total = math.floor(duration or 9)
				for i = total, 1, -1 do
					local delay = total - i
					local num = i
					local t = C_Timer.NewTimer(delay, function()
						local d = GetCountdownDB()
						if d and d.enable then ShowNumber(num, d) end
					end)
					countdownTimers[#countdownTimers + 1] = t
				end
			end
		end

		-- BigWigs M+ countdown: fires BigWigs_StartCountdown (not the native WoW event)
		-- so START_PLAYER_COUNTDOWN never fires for M+ starts. Register on the BigWigs
		-- message bus after a short delay so BigWigs plugins are fully loaded.
		do
			local bwFrame = CreateFrame("Frame")
			bwFrame:RegisterEvent("PLAYER_ENTERING_WORLD")
			bwFrame:SetScript("OnEvent", function()
				C_Timer.After(2, function()
					if atBWRegistered or not BigWigsLoader then return end
					atBWRegistered = true
					BigWigsLoader.RegisterMessage(
						vtATBWReceiver,
						"BigWigs_StartCountdown",
						function(_, _, _, countdownType, duration)
							if countdownType == "mythicplus" and TriggerCountdownFromBW then
								TriggerCountdownFromBW(duration)
							end
						end
					)
				end)
			end)
		end

		-- Break timers (DBM /dbm break, BigWigs /break) are plain addon bars: neither addon
		-- puts them on Blizzard's encounter timeline, and this track only renders timeline
		-- events. C_EncounterTimeline.AddScriptEvent is the API for exactly this (a custom,
		-- addon-owned event; DBM's own GigaTimerTest uses it out of combat). Everything we
		-- pass is plain, as SecretArguments = "NotAllowed" requires. BigWigs ignores script
		-- events (Timeline.lua: source == 1 -> return); DBM mirrors them as a bar unless its
		-- "don't show user timers" option is on.
		do
			local BREAK_ICON = 237538
			local breakEventID, dbmBreakID
			local function StopBreak()
				if breakEventID then pcall(C_EncounterTimeline.CancelScriptEvent, breakEventID) end
				breakEventID = nil
			end
			local function StartBreak(seconds)
				StopBreak()
				local db = GetDB()
				if not (HAS_API and db and db.enable and db.breakTimer) then return end
				seconds = tonumber(seconds)
				if not seconds or seconds <= 0 or C_EncounterTimeline.AddScriptEvent == nil then
					return
				end
				local ok, id = pcall(C_EncounterTimeline.AddScriptEvent, {
					spellID = 0,
					iconFileID = BREAK_ICON,
					duration = seconds,
					overrideName = "Break",
				})
				if ok then
					breakEventID = id
				else
					VT:DebugPrint(
						"abilityTimeline",
						"|cffff0000VT Timeline break:|r " .. tostring(id)
					)
				end
			end

			local breakFrame = CreateFrame("Frame")
			breakFrame:RegisterEvent("PLAYER_ENTERING_WORLD")
			breakFrame:SetScript("OnEvent", function(self)
				self:UnregisterEvent("PLAYER_ENTERING_WORLD")
				C_Timer.After(2, function()
					if BigWigsLoader then
						BigWigsLoader.RegisterMessage(
							vtATBWReceiver,
							"BigWigs_StartBreak",
							function(_, _, seconds) StartBreak(seconds) end
						)
						BigWigsLoader.RegisterMessage(
							vtATBWReceiver,
							"BigWigs_StopBreak",
							StopBreak
						)
					end
					if DBM and DBM.RegisterCallback then
						DBM:RegisterCallback(
							"DBM_TimerBegin",
							function(_, id, _, timer, _, _, _, _, modId)
								if modId ~= "BreakTimerCountdownDummy" then return end
								dbmBreakID = id
								StartBreak(timer)
							end
						)
						DBM:RegisterCallback("DBM_TimerStop", function(_, id)
							if id and id == dbmBreakID then
								dbmBreakID = nil
								StopBreak()
							end
						end)
					end
				end)
			end)
		end

		UpdateVisibility()
	end,

	options = function(args)
		local function isDisabled() return not (E.db.ValuTools.abilityTimeline.enable and HAS_API) end

		args.abilityTimeline = {
			order = 10,
			type = "group",
			name = VT:TabIcon(
				"Ability Timeline",
				"Interface\\AddOns\\ElvUI_ValuTools\\Media\\Icons\\Clock.tga"
			),
			args = {
				header = { order = 0, type = "header", name = "Ability Timeline" },
				desc = {
					order = 1,
					type = "description",
					name = "Replaces Blizzard's Encounter Timeline with a custom ElvUI-styled track.\n"
						.. "Ability icons slide along the track as their cast approaches.\n"
						.. "Requires WoW 12.x retail (C_EncounterTimeline API).\n"
						.. (
							HAS_API and ""
							or "\n|cffff4444The C_EncounterTimeline API is not available on this client.|r\n"
						),
				},
				enable = {
					order = 2,
					type = "toggle",
					name = "Enable",
					desc = "Enable the custom ability timeline track.",
					get = function() return E.db.ValuTools.abilityTimeline.enable end,
					set = function(_, v)
						E.db.ValuTools.abilityTimeline.enable = v
						UpdateVisibility()
					end,
				},
				breakTimer = {
					order = 3,
					type = "toggle",
					name = "Show Break Timers",
					desc = "Show DBM / BigWigs break timers on the track.",
					disabled = isDisabled,
					get = function() return E.db.ValuTools.abilityTimeline.breakTimer end,
					set = function(_, v) E.db.ValuTools.abilityTimeline.breakTimer = v end,
				},

				-- ── Track geometry ──────────────────────────────────────
				trackHeader = { order = 10, type = "header", name = "Track / Bar" },
				orientation = {
					order = 11,
					type = "select",
					name = "Orientation",
					desc = "Direction abilities travel. Vertical = top→bottom. Horizontal = right→left.",
					values = { VERTICAL = "Vertical", HORIZONTAL = "Horizontal" },
					disabled = isDisabled,
					get = function()
						return E.db.ValuTools.abilityTimeline.orientation or "VERTICAL"
					end,
					set = function(_, v)
						E.db.ValuTools.abilityTimeline.orientation = v
						ApplyTrackSize()
						for id, f in pairs(activeIcons) do
							PositionIcon(f, id)
						end
					end,
				},
				inverseDir = {
					order = 12,
					type = "toggle",
					name = "Inverse Direction",
					desc = "Flip the travel direction (now end switches from bottom/left to top/right).",
					disabled = isDisabled,
					get = function() return E.db.ValuTools.abilityTimeline.inverseDir end,
					set = function(_, v)
						E.db.ValuTools.abilityTimeline.inverseDir = v
						for id, f in pairs(activeIcons) do
							PositionIcon(f, id)
						end
					end,
				},
				travelSize = {
					order = 13,
					type = "range",
					name = "Track Length",
					desc = "Length of the sliding axis in pixels.",
					min = 50,
					max = 1000,
					step = 1,
					disabled = isDisabled,
					get = function() return E.db.ValuTools.abilityTimeline.travelSize or 400 end,
					set = function(_, v)
						E.db.ValuTools.abilityTimeline.travelSize = v
						ApplyTrackSize()
						for id, f in pairs(activeIcons) do
							PositionIcon(f, id)
						end
					end,
				},
				otherSize = {
					order = 14,
					type = "range",
					name = "Track Thickness",
					desc = "Size of the track perpendicular to travel (height if vertical, width if horizontal).",
					min = 10,
					max = 300,
					step = 0.1,
					disabled = isDisabled,
					get = function() return E.db.ValuTools.abilityTimeline.otherSize or 60 end,
					set = function(_, v)
						E.db.ValuTools.abilityTimeline.otherSize = v
						ApplyTrackSize()
					end,
				},
				thresholdTime = {
					order = 15,
					type = "range",
					name = "Threshold Time (s)",
					desc = "Abilities with more than N seconds remaining park at the entry edge. They slide through the bar during their final N seconds and disappear at 0.",
					min = 5,
					max = 120,
					step = 1,
					disabled = isDisabled,
					get = function() return E.db.ValuTools.abilityTimeline.thresholdTime or 10 end,
					set = function(_, v) E.db.ValuTools.abilityTimeline.thresholdTime = v end,
				},

				-- ── Queue (icons parked beyond threshold) ───────────────
				queueHeader = { order = 16, type = "header", name = "Queue (Beyond Threshold)" },
				queueBarGap = {
					order = 17,
					type = "range",
					name = "Gap from Bar Edge",
					desc = "Distance in pixels between the bar's entry edge and the nearest queued icon.",
					min = 0,
					max = 60,
					step = 0.1,
					disabled = isDisabled,
					get = function() return E.db.ValuTools.abilityTimeline.queueBarGap or 8 end,
					set = function(_, v) E.db.ValuTools.abilityTimeline.queueBarGap = v end,
				},
				queueSpacing = {
					order = 18,
					type = "range",
					name = "Icon Spacing",
					desc = "Gap in pixels between each icon in the queue.",
					min = 0,
					max = 40,
					step = 0.1,
					disabled = isDisabled,
					get = function() return E.db.ValuTools.abilityTimeline.queueSpacing or 4 end,
					set = function(_, v) E.db.ValuTools.abilityTimeline.queueSpacing = v end,
				},

				-- ── Icons ───────────────────────────────────────────────
				iconHeader = { order = 20, type = "header", name = "Icons" },
				iconSize = {
					order = 21,
					type = "range",
					name = "Icon Size",
					desc = "Square size of each ability icon in pixels.",
					min = 10,
					max = 80,
					step = 0.1,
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
					order = 31,
					type = "toggle",
					name = "Show Spell Name",
					disabled = isDisabled,
					get = function() return E.db.ValuTools.abilityTimeline.showSpellName ~= false end,
					set = function(_, v)
						E.db.ValuTools.abilityTimeline.showSpellName = v
						RefreshAllIconStyles()
					end,
				},
				nameOffsetX = {
					order = 32,
					type = "range",
					name = "Text Gap",
					desc = "Gap in pixels between the ability icon edge and the spell name.",
					min = -50,
					max = 50,
					step = 0.1,
					disabled = isDisabled,
					get = function() return E.db.ValuTools.abilityTimeline.nameOffsetX or 4 end,
					set = function(_, v)
						E.db.ValuTools.abilityTimeline.nameOffsetX = v
						RefreshAllIconStyles()
					end,
				},
				nameOffsetY = {
					order = 33,
					type = "range",
					name = "Name Y Offset",
					min = -50,
					max = 50,
					step = 0.1,
					disabled = isDisabled,
					get = function() return E.db.ValuTools.abilityTimeline.nameOffsetY or 0 end,
					set = function(_, v)
						E.db.ValuTools.abilityTimeline.nameOffsetY = v
						RefreshAllIconStyles()
					end,
				},
				nameFontSize = {
					order = 34,
					type = "range",
					name = "Name Font Size",
					min = 6,
					max = 24,
					step = 0.1,
					disabled = isDisabled,
					get = function() return E.db.ValuTools.abilityTimeline.nameFontSize or 11 end,
					set = function(_, v)
						E.db.ValuTools.abilityTimeline.nameFontSize = v
						RefreshAllIconStyles()
					end,
				},

				-- ── Support icons ───────────────────────────────────────
				suppHeader = { order = 36, type = "header", name = "Support Icons" },
				showSupportIcons = {
					order = 38,
					type = "toggle",
					name = "Show Support Icons",
					disabled = isDisabled,
					get = function()
						return E.db.ValuTools.abilityTimeline.showSupportIcons ~= false
					end,
					set = function(_, v)
						E.db.ValuTools.abilityTimeline.showSupportIcons = v
						RefreshAllIconStyles()
					end,
				},
				textSide = {
					order = 39,
					type = "select",
					name = "Text Side (Vertical)",
					desc = "Which side the spell name appears on for vertical orientation. Support icons go on the opposite side.",
					values = { LEFT = "Left", RIGHT = "Right" },
					disabled = isDisabled,
					get = function() return E.db.ValuTools.abilityTimeline.textSide or "RIGHT" end,
					set = function(_, v)
						E.db.ValuTools.abilityTimeline.textSide = v
						RefreshAllIconStyles()
					end,
				},
				textSideHoriz = {
					order = 39.5,
					type = "select",
					name = "Text Side (Horizontal)",
					desc = "Which side the spell name appears on for horizontal orientation. Support icons go on the opposite side.",
					values = { TOP = "Top", BOTTOM = "Bottom" },
					disabled = isDisabled,
					get = function()
						return E.db.ValuTools.abilityTimeline.textSideHoriz or "BOTTOM"
					end,
					set = function(_, v)
						E.db.ValuTools.abilityTimeline.textSideHoriz = v
						RefreshAllIconStyles()
					end,
				},
				supportIconSize = {
					order = 40,
					type = "range",
					name = "Icon Size",
					desc = "Square size of each support icon in pixels.",
					min = 6,
					max = 32,
					step = 0.1,
					disabled = isDisabled,
					get = function() return E.db.ValuTools.abilityTimeline.supportIconSize or 12 end,
					set = function(_, v)
						E.db.ValuTools.abilityTimeline.supportIconSize = v
						RefreshAllIconStyles()
					end,
				},
				supportIconGap = {
					order = 41,
					type = "range",
					name = "Icon Spacing",
					desc = "Gap between support icons in pixels.",
					min = 0,
					max = 16,
					step = 0.1,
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
					order = 51,
					type = "toggle",
					name = "Show Countdown",
					disabled = isDisabled,
					get = function() return E.db.ValuTools.abilityTimeline.showCooldown ~= false end,
					set = function(_, v)
						E.db.ValuTools.abilityTimeline.showCooldown = v
						RefreshAllIconStyles()
					end,
				},
				cdAnchor = {
					order = 52,
					type = "select",
					name = "Countdown Anchor",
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
					order = 53,
					type = "range",
					name = "Countdown X Offset",
					min = -50,
					max = 50,
					step = 0.1,
					disabled = isDisabled,
					get = function() return E.db.ValuTools.abilityTimeline.cdOffsetX or 0 end,
					set = function(_, v)
						E.db.ValuTools.abilityTimeline.cdOffsetX = v
						RefreshAllIconStyles()
					end,
				},
				cdOffsetY = {
					order = 54,
					type = "range",
					name = "Countdown Y Offset",
					min = -50,
					max = 50,
					step = 0.1,
					disabled = isDisabled,
					get = function() return E.db.ValuTools.abilityTimeline.cdOffsetY or 0 end,
					set = function(_, v)
						E.db.ValuTools.abilityTimeline.cdOffsetY = v
						RefreshAllIconStyles()
					end,
				},
				cdFontSize = {
					order = 55,
					type = "range",
					name = "Countdown Font Size",
					min = 6,
					max = 24,
					step = 0.1,
					disabled = isDisabled,
					get = function() return E.db.ValuTools.abilityTimeline.cdFontSize or 11 end,
					set = function(_, v)
						E.db.ValuTools.abilityTimeline.cdFontSize = v
						RefreshAllIconStyles()
					end,
				},
				-- Pull Countdown section
				pullCountdownHeader = { order = 90, type = "header", name = "Pull Countdown" },
				pullCountdownDesc = {
					order = 91,
					type = "description",
					name = "Shows a large number on screen when the raid leader sends a standalone number (1-30)"
						.. " as a raid warning — the standard pull countdown convention. Position with /moveui.",
				},
				pullCountdownEnable = {
					order = 92,
					type = "toggle",
					name = "Enable",
					get = function()
						local d = GetCountdownDB()
						return d and d.enable
					end,
					set = function(_, v)
						local d = GetCountdownDB()
						if d then d.enable = v end
						if countdownFrame and not v then countdownFrame:Hide() end
					end,
				},
				pullCountdownFontSize = {
					order = 93,
					type = "range",
					name = "Font Size",
					min = 12,
					max = 120,
					step = 1,
					get = function()
						local d = GetCountdownDB()
						return (d and d.fontSize) or 60
					end,
					set = function(_, v)
						local d = GetCountdownDB()
						if d then d.fontSize = v end
						if countdownFrame and countdownFrame.fs then
							countdownFrame.fs:SetFont(VT_FONT, v, "OUTLINE")
						end
					end,
				},
				pullCountdownColor = {
					order = 94,
					type = "color",
					name = "Color",
					hasAlpha = false,
					get = function()
						local d = GetCountdownDB()
						return (d and d.colorR) or 1, (d and d.colorG) or 1, (d and d.colorB) or 1
					end,
					set = function(_, r, g, b)
						local d = GetCountdownDB()
						if d then
							d.colorR = r
							d.colorG = g
							d.colorB = b
						end
						if countdownFrame and countdownFrame.fs then
							countdownFrame.fs:SetTextColor(r, g, b)
						end
					end,
				},
				pullCountdownDuration = {
					order = 95,
					type = "range",
					name = "Display Duration (s)",
					desc = "How long each countdown number remains visible before auto-hiding.",
					min = 0.3,
					max = 3.0,
					step = 0.1,
					get = function()
						local d = GetCountdownDB()
						return (d and d.displayDuration) or 1.1
					end,
					set = function(_, v)
						local d = GetCountdownDB()
						if d then d.displayDuration = v end
					end,
				},
				pullCountdownSuppressBlizzard = {
					order = 96,
					type = "toggle",
					name = "Hide Blizzard Warning Text",
					desc = "Hides Blizzard's RaidWarningFrame for countdown messages (the large center-screen text).",
					get = function()
						local d = GetCountdownDB()
						return d and d.suppressBlizzard
					end,
					set = function(_, v)
						local d = GetCountdownDB()
						if d then d.suppressBlizzard = v end
					end,
				},
			},
		}
	end,
})
