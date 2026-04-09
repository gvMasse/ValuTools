local E, L, V, P, G = unpack(ElvUI) -- luacheck: ignore 211/G 211/V 211/L
local VT = E:GetModule("ValuTools")

local CreateFrame = CreateFrame
local ipairs = ipairs
local wipe = wipe
local math_max = math.max
local math_min = math.min
local math_floor = math.floor
local math_ceil = math.ceil
local format = format
local hooksecurefunc = hooksecurefunc

local AddPrivateAuraAnchor = C_UnitAuras and C_UnitAuras.AddPrivateAuraAnchor
local RemovePrivateAuraAnchor = C_UnitAuras and C_UnitAuras.RemovePrivateAuraAnchor
local GetAuraDataByIndex = C_UnitAuras and C_UnitAuras.GetAuraDataByIndex
local InCombatLockdown = InCombatLockdown -- luacheck: ignore 113

local pendingRefresh = false

-- Dispel type corner indicator colors
local DISPEL_COLOR = {
	Magic = { 0.20, 0.60, 1.00 },
	Curse = { 0.60, 0.00, 1.00 },
	Poison = { 0.00, 0.65, 0.15 },
	Disease = { 0.60, 0.40, 0.00 },
}

----------------------------------------------------------------
-- Defaults
----------------------------------------------------------------
P.ValuTools.privateAuras = {
	player = {
		enabled = true,
		iconSize = 40,
		maxIcons = 5,
		growDirection = "RIGHT",
		spacing = 4,
		showCountdownFrame = true,
		showCountdownNumbers = true,
		timerFontSize = 12,
		stacksFontSize = 12,
		stacksPoint = "BOTTOMRIGHT",
		dispelIconSize = 14,
		dispelIconPoint = "TOPRIGHT",
	},
	tank = {
		enabled = false,
		iconSize = 40,
		maxIcons = 5,
		growDirection = "RIGHT",
		spacing = 4,
		rowSpacing = 4,
		stackDirection = "DOWN",
		showCountdownFrame = true,
		showCountdownNumbers = true,
		timerFontSize = 12,
		stacksFontSize = 12,
		stacksPoint = "BOTTOMRIGHT",
		dispelIconSize = 14,
		dispelIconPoint = "TOPRIGHT",
	},
}

----------------------------------------------------------------
-- Helpers
----------------------------------------------------------------
local function GetDB() return E.db.ValuTools and E.db.ValuTools.privateAuras end
local function GetPlayerDB()
	local d = GetDB()
	return d and d.player
end
local function GetTankDB()
	local d = GetDB()
	return d and d.tank
end

----------------------------------------------------------------
-- State
----------------------------------------------------------------
local playerFrame, tankFrame
local playerAnchorIDs = {}
-- Per-tank-row state: tankRowFrames[i], tankAnchorIDsList[i], currentTankUnits[i]
local tankRowFrames = {}
local tankAnchorIDsList = {}
local currentTankUnits = {}

----------------------------------------------------------------
-- ElvUI conflict: suppress their player anchors while ours are active
----------------------------------------------------------------
local paModule -- set in init

local function SuppressElvUIAnchors()
	if not (paModule and paModule.Auras) then return end
	pcall(paModule.RemoveAuras, paModule, paModule.Auras)
	if paModule.Auras.mover then pcall(E.DisableMover, E, paModule.Auras.mover.name) end
end

local function RestoreElvUI()
	if not paModule then return end
	pcall(paModule.Update, paModule)
end

----------------------------------------------------------------
-- Co-tank detection
----------------------------------------------------------------
local function FindAllTankUnits()
	local tanks = {}
	local n = GetNumGroupMembers()
	if n == 0 then return tanks end
	local inRaid = IsInRaid()
	for i = 1, inRaid and n or 4 do
		local unit = (inRaid and "raid" or "party") .. i
		if UnitExists(unit) and E:UnitNotUnit(unit, "player") then -- luacheck: ignore 113
			if UnitGroupRolesAssigned(unit) == "TANK" then tanks[#tanks + 1] = unit end
		end
	end
	return tanks
end

----------------------------------------------------------------
-- Anchor building
----------------------------------------------------------------
local function ClearAnchors(ids)
	if not RemovePrivateAuraAnchor then return end
	for _, id in ipairs(ids) do
		pcall(RemovePrivateAuraAnchor, id)
	end
	wipe(ids)
end

local function ClearAllTankAnchors()
	for _, ids in ipairs(tankAnchorIDsList) do
		ClearAnchors(ids)
	end
	wipe(tankAnchorIDsList)
	wipe(currentTankUnits)
end

-- Maps grow direction → opposite anchor point (for chaining slots)
local GROW_INV = {
	RIGHT = "LEFT",
	LEFT = "RIGHT",
	TOP = "BOTTOM",
	BOTTOM = "TOP",
}

-- Returns (offsetX, offsetY) for SetPoint(inv, prev, dir, ox, oy)
-- so there is `sp` pixels of gap between consecutive slots.
local function GrowOffset(dir, sp)
	if dir == "RIGHT" then return sp, 0 end
	if dir == "LEFT" then return -sp, 0 end
	if dir == "TOP" then return 0, sp end
	return 0, -sp -- BOTTOM
end

-- Recursively hide Blizzard's built-in countdown numbers on a private-aura slot.
-- AddPrivateAuraAnchor's showCountdownNumbers=false may not persist across
-- Blizzard's internal aura refreshes; force it off each time.
local function HideBlizzardCountdownOnSlot(slot)
	for _, child in ipairs({ slot:GetChildren() }) do
		if child.SetHideCountdownNumbers then child:SetHideCountdownNumbers(true) end
		for _, gc in ipairs({ child:GetChildren() }) do
			if gc.SetHideCountdownNumbers then gc:SetHideCountdownNumbers(true) end
		end
	end
end

local function SetupSlotOverlays(slot, db)
	-- The Blizzard private-aura anchor is a child frame of slot, so it renders
	-- above all textures on slot itself.  We put all overlays on a holder frame
	-- whose FrameLevel is set above whatever Blizzard creates.
	if not slot.vtDispelHolder then
		local h = CreateFrame("Frame", nil, slot)
		h:SetAllPoints(slot)
		slot.vtDispelHolder = h

		local dispelTex = h:CreateTexture(nil, "OVERLAY", nil, 7)
		dispelTex:Hide()
		slot.vtDispelIcon = dispelTex

		local stacksText = h:CreateFontString(nil, "OVERLAY")
		stacksText:Hide()
		slot.vtStacksText = stacksText

		local timerText = h:CreateFontString(nil, "OVERLAY")
		timerText:Hide()
		slot.vtTimerText = timerText
	end
	-- Raise above private-aura anchor content each call since slot level may change.
	slot.vtDispelHolder:SetFrameLevel(slot:GetFrameLevel() + 100)

	-- Dispel icon
	local sz = math_max(6, db.dispelIconSize or 14)
	local dpoint = db.dispelIconPoint or "TOPRIGHT"
	slot.vtDispelIcon:SetSize(sz, sz)
	slot.vtDispelIcon:ClearAllPoints()
	slot.vtDispelIcon:SetPoint("CENTER", slot, dpoint, 0, 0)

	-- Stacks text
	local sFontSz = math_max(6, db.stacksFontSize or 12)
	slot.vtStacksText:SetFont(E.media.normFont, sFontSz, "OUTLINE")
	slot.vtStacksText:ClearAllPoints()
	local sPoint = db.stacksPoint or "BOTTOMRIGHT"
	slot.vtStacksText:SetPoint(sPoint, slot, sPoint, 0, 0)

	-- Timer text (replaces showCountdownNumbers — we drive it ourselves so font size is configurable)
	local tFontSz = math_max(6, db.timerFontSize or 12)
	slot.vtTimerText:SetFont(E.media.normFont, tFontSz, "OUTLINE")
	slot.vtTimerText:ClearAllPoints()
	slot.vtTimerText:SetPoint("CENTER", slot, "CENTER", 0, 0)
end

local function BuildSlots(rootFrame, unit, db, ids)
	if not AddPrivateAuraAnchor then return end
	ClearAnchors(ids)

	if not rootFrame.vtSlots then rootFrame.vtSlots = {} end
	for _, s in ipairs(rootFrame.vtSlots) do
		s:Hide()
		s:ClearAllPoints()
	end

	if not unit then return end

	local sz = math_max(8, db.iconSize or 40)
	local sp = math_max(0, db.spacing or 4)
	local n = math_max(1, math_min(10, db.maxIcons or 5))
	local dir = db.growDirection or "RIGHT"
	local inv = GROW_INV[dir] or "LEFT"

	rootFrame:SetSize(sz, sz)

	local prev = nil
	for i = 1, n do
		local slot = rootFrame.vtSlots[i]
		if not slot then
			slot = CreateFrame("Frame", nil, rootFrame)
			rootFrame.vtSlots[i] = slot
		end
		slot:SetSize(sz, sz)
		slot:ClearAllPoints()
		if i == 1 then
			slot:SetPoint("CENTER", rootFrame, "CENTER", 0, 0)
		else
			local ox, oy = GrowOffset(dir, sp)
			slot:SetPoint(inv, prev, dir, ox, oy)
		end
		slot:Show()

		SetupSlotOverlays(slot, db)

		local ok, id = pcall(AddPrivateAuraAnchor, {
			unitToken = unit,
			auraIndex = i,
			parent = slot,
			showCountdownFrame = db.showCountdownFrame ~= false,
			-- Disabled: we render our own vtTimerText with configurable font size.
			-- Blizzard's text and ours would overlap since both default to CENTER.
			showCountdownNumbers = false,
			iconInfo = {
				borderScale = -10000,
				iconWidth = sz,
				iconHeight = sz,
				iconAnchor = {
					relativeTo = slot,
					point = "CENTER",
					relativePoint = "CENTER",
					offsetX = 0,
					offsetY = 0,
				},
			},
		})
		if ok and id then ids[#ids + 1] = id end
		prev = slot
	end

	-- Deferred: Blizzard may create countdown sub-frames asynchronously after
	-- AddPrivateAuraAnchor returns, so hide their numbers on the next frame.
	C_Timer.After(0, function()
		if rootFrame.vtSlots then
			for _, s in ipairs(rootFrame.vtSlots) do
				if s:IsShown() then HideBlizzardCountdownOnSlot(s) end
			end
		end
	end)
end

----------------------------------------------------------------
-- Slot overlays: dispel icon, stacks text, timer text
----------------------------------------------------------------
-- Reused tables — avoids per-call allocations on every UNIT_AURA event.
local slotDispel = {}
local slotStacks = {}
local slotExpiry = {}

-- Scan unit's harmful boss auras and update each slot's overlays:
--   dispel icon (colored corner square), stacks text, expiration time for ticker.
-- AddPrivateAuraAnchor(auraIndex=N) shows the Nth priority private aura
-- (boss debuffs). We match that ordering so slot N matches its aura.
local function UpdateSlotOverlays(rootFrame, unit, showTimer)
	if not (rootFrame and rootFrame.vtSlots) then return end

	wipe(slotDispel)
	wipe(slotStacks)
	wipe(slotExpiry)
	if GetAuraDataByIndex then
		local isPlayer = (unit == "player")
		local i = 1
		while i <= 40 do
			local aura = GetAuraDataByIndex(unit, i, "HARMFUL")
			if not aura then break end

			-- For the player's own unit, isBossDebuff is readable — filter to boss debuffs
			-- (which are the private auras AddPrivateAuraAnchor slots correspond to).
			-- For co-tank units, isBossDebuff is a secret boolean in WoW 12.x; fall back to
			-- checking for a recognized dispel type as a proxy for "relevant debuff".
			local shouldProcess
			if isPlayer then
				local isBoss = aura.isBossDebuff
				shouldProcess = not (issecretvalue and issecretvalue(isBoss)) and isBoss -- luacheck: ignore 113
			else
				local dn = aura.dispelName
				shouldProcess = dn ~= nil
					and not (issecretvalue and issecretvalue(dn)) -- luacheck: ignore 113
					and DISPEL_COLOR[dn] ~= nil
			end

			if shouldProcess then
				local dn = aura.dispelName
				slotDispel[#slotDispel + 1] = (dn and not (issecretvalue and issecretvalue(dn))) and dn or false -- luacheck: ignore 113

				local apps = aura.applications
				slotStacks[#slotStacks + 1] = (apps and not (issecretvalue and issecretvalue(apps))) and apps or 0 -- luacheck: ignore 113

				local expTime = aura.expirationTime
				local dur = aura.duration
				if
					expTime
					and dur
					and not (issecretvalue and issecretvalue(expTime)) -- luacheck: ignore 113
					and not (issecretvalue and issecretvalue(dur))
				then -- luacheck: ignore 113
					slotExpiry[#slotExpiry + 1] = expTime
				else
					slotExpiry[#slotExpiry + 1] = nil
				end
			end
			i = i + 1
		end
	end

	for idx, slot in ipairs(rootFrame.vtSlots) do
		-- Re-suppress Blizzard's countdown numbers on each UNIT_AURA; Blizzard may
		-- re-enable them internally when an aura updates.
		HideBlizzardCountdownOnSlot(slot)

		-- Dispel icon
		if slot.vtDispelIcon then
			local dispelName = slotDispel[idx]
			local color = dispelName and DISPEL_COLOR[dispelName]
			if color then
				slot.vtDispelIcon:SetTexture(E.media.blankTex)
				slot.vtDispelIcon:SetVertexColor(color[1], color[2], color[3], 0.9)
				slot.vtDispelIcon:Show()
			else
				slot.vtDispelIcon:Hide()
			end
		end

		-- Stacks text
		if slot.vtStacksText then
			local stacks = slotStacks[idx]
			if stacks and stacks > 1 then
				slot.vtStacksText:SetText(stacks)
				slot.vtStacksText:Show()
			else
				slot.vtStacksText:Hide()
			end
		end

		-- Store expiration time for the timer ticker; hide/show driven by ticker
		slot.vtExpirationTime = slotExpiry[idx]
		if slot.vtTimerText and showTimer then
			local expTime = slot.vtExpirationTime
			if expTime then
				local remain = expTime - GetTime()
				if remain > 0 then
					if remain > 60 then
						slot.vtTimerText:SetText(format("%dm", math_floor(remain / 60)))
					elseif remain > 3 then
						slot.vtTimerText:SetText(format("%d", math_ceil(remain)))
					else
						slot.vtTimerText:SetText(format("%.1f", remain))
					end
					slot.vtTimerText:Show()
				else
					slot.vtTimerText:Hide()
				end
			else
				slot.vtTimerText:Hide()
			end
		elseif slot.vtTimerText then
			slot.vtTimerText:Hide()
		end
	end
end

-- Ticker helper: refreshes timer texts on all active slots every 0.2 s.
-- Stacks and expiry are already updated by UNIT_AURA; this only recomputes
-- the remaining-time string so the countdown stays smooth between events.
local function TickTimers(rootFrame, showTimer)
	if not (showTimer and rootFrame and rootFrame.vtSlots) then return end
	for _, slot in ipairs(rootFrame.vtSlots) do
		if slot:IsShown() and slot.vtTimerText then
			local expTime = slot.vtExpirationTime
			if expTime then
				local remain = expTime - GetTime()
				if remain > 0 then
					if remain > 60 then
						slot.vtTimerText:SetText(format("%dm", math_floor(remain / 60)))
					elseif remain > 3 then
						slot.vtTimerText:SetText(format("%d", math_ceil(remain)))
					else
						slot.vtTimerText:SetText(format("%.1f", remain))
					end
					slot.vtTimerText:Show()
				else
					slot.vtTimerText:Hide()
				end
			end
		end
	end
end

----------------------------------------------------------------
-- Refresh
----------------------------------------------------------------
local function RefreshPlayer()
	local db = GetPlayerDB()
	if not db or not playerFrame then return end
	if db.enabled then
		BuildSlots(playerFrame, "player", db, playerAnchorIDs)
		UpdateSlotOverlays(playerFrame, "player", db.showCountdownNumbers ~= false)
		SuppressElvUIAnchors()
		playerFrame:Show()
		if playerFrame.mover then E:EnableMover(playerFrame.mover.name) end
	else
		ClearAnchors(playerAnchorIDs)
		playerFrame:Hide()
		if playerFrame.mover then E:DisableMover(playerFrame.mover.name) end
		RestoreElvUI()
	end
end

-- Returns the (offsetX, offsetY) of tank row `i` from the mover anchor.
-- Row 1 is at (0,0); subsequent rows step in stackDirection.
local function TankRowOffset(i, db)
	if i <= 1 then return 0, 0 end
	local sz = math_max(8, db.iconSize or 40)
	local rowSp = math_max(0, db.rowSpacing or 4)
	local step = (i - 1) * (sz + rowSp)
	local dir = db.stackDirection or "DOWN"
	if dir == "DOWN" then return 0, -step end
	if dir == "UP" then return 0, step end
	if dir == "RIGHT" then return step, 0 end
	return -step, 0 -- LEFT
end

local function RefreshTank()
	local db = GetTankDB()
	if not db or not tankFrame then return end
	if db.enabled then
		-- Only relevant when the local player is also a tank (co-tank scenario).
		if UnitGroupRolesAssigned("player") ~= "TANK" then
			ClearAllTankAnchors()
			for _, rf in ipairs(tankRowFrames) do
				rf:Hide()
			end
			tankFrame:Hide()
			if tankFrame.mover then E:DisableMover(tankFrame.mover.name) end
			return
		end

		local tanks = FindAllTankUnits()
		ClearAllTankAnchors()

		for i, unit in ipairs(tanks) do
			-- Create row frame on demand
			if not tankRowFrames[i] then tankRowFrames[i] = CreateFrame("Frame", "VT_PrivateAurasTankRow" .. i, E.UIParent) end
			local rf = tankRowFrames[i]
			local ox, oy = TankRowOffset(i, db)
			rf:ClearAllPoints()
			rf:SetPoint("TOPLEFT", tankFrame, "TOPLEFT", ox, oy)

			tankAnchorIDsList[i] = {}
			currentTankUnits[i] = unit
			BuildSlots(rf, unit, db, tankAnchorIDsList[i])
			UpdateSlotOverlays(rf, unit, db.showCountdownNumbers ~= false)
			rf:Show()
		end

		-- Hide stale row frames beyond current tank count
		for i = #tanks + 1, #tankRowFrames do
			tankRowFrames[i]:Hide()
		end

		tankFrame:Show()
		if tankFrame.mover then E:EnableMover(tankFrame.mover.name) end
	else
		ClearAllTankAnchors()
		for _, rf in ipairs(tankRowFrames) do
			rf:Hide()
		end
		tankFrame:Hide()
		if tankFrame.mover then E:DisableMover(tankFrame.mover.name) end
	end
end

local function SafeRefreshAll()
	-- AddPrivateAuraAnchor / RemovePrivateAuraAnchor are protected and blocked
	-- during combat lockdown.  Defer and retry on PLAYER_REGEN_ENABLED.
	if InCombatLockdown() then
		pendingRefresh = true
		return
	end
	pendingRefresh = false
	local ok, err = pcall(function()
		RefreshPlayer()
		RefreshTank()
	end)
	if not ok then E:Print("|cffff0000ValuTools PrivateAuras:|r " .. tostring(err)) end
end

-- Named event body — avoids the closure allocation that pcall(function()…end) creates.
-- UNIT_AURA fires for every unit every time any aura changes; the closure overhead adds up.
local function OnEventBody(event, unit)
	if event == "PLAYER_REGEN_ENABLED" then
		if pendingRefresh then SafeRefreshAll() end
	elseif event == "UNIT_AURA" then
		local pdb = GetPlayerDB()
		if pdb and pdb.enabled and unit == "player" then UpdateSlotOverlays(playerFrame, "player", pdb.showCountdownNumbers ~= false) end
		local tdb = GetTankDB()
		if tdb and tdb.enabled then
			for i, tankUnit in ipairs(currentTankUnits) do
				if unit == tankUnit then UpdateSlotOverlays(tankRowFrames[i], tankUnit, tdb.showCountdownNumbers ~= false) end
			end
		end
	else
		RefreshTank()
	end
end

----------------------------------------------------------------
-- Registration
----------------------------------------------------------------
VT:RegisterSubModule({
	init = function()
		-- Player anchor frame (mover anchor for slot 1)
		playerFrame = CreateFrame("Frame", "VT_PrivateAurasPlayer", E.UIParent)
		playerFrame:SetSize(40, 40)
		playerFrame:SetPoint("CENTER", E.UIParent, "CENTER", 0, -150)
		E:CreateMover(playerFrame, "VTPrivateAurasPlayerMover", "ValuTools: Private Auras (Player)", nil, nil, nil, "ALL,GENERAL,VALUTOOLS")

		-- Tank anchor frame
		tankFrame = CreateFrame("Frame", "VT_PrivateAurasTank", E.UIParent)
		tankFrame:SetSize(40, 40)
		tankFrame:SetPoint("CENTER", E.UIParent, "CENTER", 0, -200)
		E:CreateMover(tankFrame, "VTPrivateAurasTankMover", "ValuTools: Private Auras (Tank)", nil, nil, nil, "ALL,GENERAL,VALUTOOLS")

		-- Suppress ElvUI's own player private auras after any Update (prevents duplicates)
		paModule = E:GetModule("PrivateAuras", true)
		if paModule and type(paModule.Update) == "function" then
			hooksecurefunc(paModule, "Update", function()
				local db = GetPlayerDB()
				if db and db.enabled then SuppressElvUIAnchors() end
			end)
		end

		-- Roster + aura events
		local ef = CreateFrame("Frame")
		ef:RegisterEvent("GROUP_ROSTER_UPDATE")
		ef:RegisterEvent("PLAYER_ROLES_ASSIGNED")
		ef:RegisterEvent("UNIT_AURA")
		ef:RegisterEvent("PLAYER_REGEN_ENABLED")
		ef:SetScript("OnEvent", function(_, event, unit)
			local ok, err = pcall(OnEventBody, event, unit)
			if not ok then E:Print("|cffff0000ValuTools PrivateAuras:|r " .. tostring(err)) end
		end)

		-- Timer ticker: updates countdown text every 0.2s between UNIT_AURA events.
		-- Stacks and expiry data are already stored on slot.vtExpirationTime by
		-- UpdateSlotOverlays; this only recomputes the remaining-time string.
		C_Timer.NewTicker(0.2, function()
			local pdb = GetPlayerDB()
			if pdb and pdb.enabled and pdb.showCountdownNumbers ~= false then TickTimers(playerFrame, true) end
			local tdb = GetTankDB()
			if tdb and tdb.enabled and tdb.showCountdownNumbers ~= false then
				for _, rf in ipairs(tankRowFrames) do
					TickTimers(rf, true)
				end
			end
		end)

		SafeRefreshAll()
	end,

	update = function() SafeRefreshAll() end,

	options = function(args)
		local GROW_VALUES = {
			RIGHT = "Right",
			LEFT = "Left",
			TOP = "Up",
			BOTTOM = "Down",
		}

		local function MakeSectionOpts(sectionName, order, getDbFn, refreshFn)
			return {
				order = order,
				type = "group",
				name = sectionName,
				args = {
					enabled = {
						order = 1,
						type = "toggle",
						name = "Enable",
						get = function()
							local d = getDbFn()
							return d and d.enabled
						end,
						set = function(_, v)
							local d = getDbFn()
							if d then d.enabled = v end
							refreshFn()
						end,
						width = "full",
					},
					iconSize = {
						order = 2,
						type = "range",
						name = "Icon Size",
						min = 16,
						max = 80,
						step = 0.1,
						get = function()
							local d = getDbFn()
							return d and d.iconSize or 40
						end,
						set = function(_, v)
							local d = getDbFn()
							if d then d.iconSize = v end
							refreshFn()
						end,
					},
					maxIcons = {
						order = 3,
						type = "range",
						name = "Max Icons",
						min = 1,
						max = 10,
						step = 1,
						get = function()
							local d = getDbFn()
							return d and d.maxIcons or 5
						end,
						set = function(_, v)
							local d = getDbFn()
							if d then d.maxIcons = v end
							refreshFn()
						end,
					},
					growDirection = {
						order = 4,
						type = "select",
						name = "Grow Direction",
						values = GROW_VALUES,
						get = function()
							local d = getDbFn()
							return d and d.growDirection or "RIGHT"
						end,
						set = function(_, v)
							local d = getDbFn()
							if d then d.growDirection = v end
							refreshFn()
						end,
					},
					spacing = {
						order = 5,
						type = "range",
						name = "Spacing",
						min = 0,
						max = 30,
						step = 0.1,
						get = function()
							local d = getDbFn()
							return d and d.spacing or 4
						end,
						set = function(_, v)
							local d = getDbFn()
							if d then d.spacing = v end
							refreshFn()
						end,
					},
					showCountdownFrame = {
						order = 6,
						type = "toggle",
						name = "Countdown Ring",
						desc = "Show the circular countdown ring on icons.",
						get = function()
							local d = getDbFn()
							return d and d.showCountdownFrame ~= false
						end,
						set = function(_, v)
							local d = getDbFn()
							if d then d.showCountdownFrame = v end
							refreshFn()
						end,
					},
					showCountdownNumbers = {
						order = 7,
						type = "toggle",
						name = "Countdown Numbers",
						desc = "Show numeric countdown text on icons.",
						get = function()
							local d = getDbFn()
							return d and d.showCountdownNumbers ~= false
						end,
						set = function(_, v)
							local d = getDbFn()
							if d then d.showCountdownNumbers = v end
							refreshFn()
						end,
					},
					dispelIconSize = {
						order = 8,
						type = "range",
						name = "Dispel Icon Size",
						desc = "Size of the dispel type indicator shown in the corner of each icon.",
						min = 6,
						max = 32,
						step = 0.1,
						get = function()
							local d = getDbFn()
							return d and d.dispelIconSize or 14
						end,
						set = function(_, v)
							local d = getDbFn()
							if d then d.dispelIconSize = v end
							refreshFn()
						end,
					},
					dispelIconPoint = {
						order = 9,
						type = "select",
						name = "Dispel Icon Corner",
						desc = "Which corner of the icon the dispel indicator appears on.",
						values = {
							TOPRIGHT = "Top Right",
							TOPLEFT = "Top Left",
							BOTTOMRIGHT = "Bottom Right",
							BOTTOMLEFT = "Bottom Left",
						},
						get = function()
							local d = getDbFn()
							return d and d.dispelIconPoint or "TOPRIGHT"
						end,
						set = function(_, v)
							local d = getDbFn()
							if d then d.dispelIconPoint = v end
							refreshFn()
						end,
					},

					stacksHeader = { order = 9.5, type = "header", name = "Stacks & Timer" },
					stacksPoint = {
						order = 10,
						type = "select",
						name = "Stacks Position",
						desc = "Corner of the icon where the stack count is displayed.",
						values = {
							BOTTOMRIGHT = "Bottom Right",
							BOTTOMLEFT = "Bottom Left",
							TOPRIGHT = "Top Right",
							TOPLEFT = "Top Left",
							CENTER = "Center",
						},
						get = function()
							local d = getDbFn()
							return d and d.stacksPoint or "BOTTOMRIGHT"
						end,
						set = function(_, v)
							local d = getDbFn()
							if d then d.stacksPoint = v end
							refreshFn()
						end,
					},
					stacksFontSize = {
						order = 11,
						type = "range",
						name = "Stacks Font Size",
						min = 6,
						max = 32,
						step = 0.5,
						get = function()
							local d = getDbFn()
							return d and d.stacksFontSize or 12
						end,
						set = function(_, v)
							local d = getDbFn()
							if d then d.stacksFontSize = v end
							refreshFn()
						end,
					},
					timerFontSize = {
						order = 12,
						type = "range",
						name = "Timer Font Size",
						desc = "Font size of the custom countdown timer. Blizzard's built-in timer numbers are disabled so this value fully controls timer text size.",
						min = 6,
						max = 32,
						step = 0.5,
						get = function()
							local d = getDbFn()
							return d and d.timerFontSize or 12
						end,
						set = function(_, v)
							local d = getDbFn()
							if d then d.timerFontSize = v end
							refreshFn()
						end,
					},
				},
			}
		end

		local STACK_DIR_VALUES = {
			DOWN = "Down",
			UP = "Up",
			RIGHT = "Right",
			LEFT = "Left",
		}

		local tankOpts = MakeSectionOpts("Tank", 2, GetTankDB, RefreshTank)
		-- Extra tank-only options: row spacing + stack direction for the multi-tank grid
		tankOpts.args.rowSpacing = {
			order = 5.5,
			type = "range",
			name = "Row Spacing",
			desc = "Gap between rows when multiple co-tanks are present.",
			min = 0,
			max = 30,
			step = 0.1,
			get = function()
				local d = GetTankDB()
				return d and d.rowSpacing or 4
			end,
			set = function(_, v)
				local d = GetTankDB()
				if d then d.rowSpacing = v end
				RefreshTank()
			end,
		}
		tankOpts.args.stackDirection = {
			order = 4.5,
			type = "select",
			name = "Stack Direction",
			desc = "Direction to stack each additional co-tank's row.",
			values = STACK_DIR_VALUES,
			get = function()
				local d = GetTankDB()
				return d and d.stackDirection or "DOWN"
			end,
			set = function(_, v)
				local d = GetTankDB()
				if d then d.stackDirection = v end
				RefreshTank()
			end,
		}

		args.privateAuras = {
			order = 650,
			type = "group",
			name = "Private Auras",
			childGroups = "tab",
			args = {
				player = MakeSectionOpts("Player", 1, GetPlayerDB, RefreshPlayer),
				tank = tankOpts,
			},
		}
	end,
})
