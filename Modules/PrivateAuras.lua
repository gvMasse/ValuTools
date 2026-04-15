local E, L, V, P, G = unpack(ElvUI) -- luacheck: ignore 211/G 211/V 211/L
local VT = E:GetModule("ValuTools")

local CreateFrame = CreateFrame
local ipairs = ipairs
local wipe = wipe
local math_max = math.max
local math_min = math.min
local hooksecurefunc = hooksecurefunc

local AddPrivateAuraAnchor = C_UnitAuras and C_UnitAuras.AddPrivateAuraAnchor
local RemovePrivateAuraAnchor = C_UnitAuras and C_UnitAuras.RemovePrivateAuraAnchor
local InCombatLockdown = InCombatLockdown -- luacheck: ignore 113

local pendingRefresh = false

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
		showDispelBorder = true,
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
		showDispelBorder = true,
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

-- WoW 12.x: passing showCountdownNumbers=false to AddPrivateAuraAnchor breaks icon display.
-- We always pass true and suppress Blizzard's timer text post-creation via SetHideCountdownNumbers,
-- which is accessible by walking slot:GetChildren() to find the Blizzard anchor frame.
local function HideSlotNumbers(slot)
	for _, anchor in ipairs({ slot:GetChildren() }) do
		if anchor.SetHideCountdownNumbers then pcall(anchor.SetHideCountdownNumbers, anchor, true) end
		for _, child in ipairs({ anchor:GetChildren() }) do
			if child.GetNumRegions then
				for i = 1, child:GetNumRegions() do
					local region = select(i, child:GetRegions())
					if region and region.IsObjectType and region:IsObjectType("FontString") then pcall(region.SetAlpha, region, 0) end
				end
			end
		end
	end
end

-- Walk the Blizzard-created private-aura anchor children to find the duration
-- FontString (created when durationAnchor is passed to AddPrivateAuraAnchor)
-- and apply our configured font/size to it.
local function ApplyTimerFont(slot, db)
	local sz = math_max(6, db.timerFontSize or 12)
	for _, anchor in ipairs({ slot:GetChildren() }) do
		if anchor.GetNumRegions then
			for i = 1, anchor:GetNumRegions() do
				local region = select(i, anchor:GetRegions())
				if region and region.IsObjectType and region:IsObjectType("FontString") then pcall(region.SetFont, region, E.media.normFont, sz, "OUTLINE") end
			end
		end
		for _, child in ipairs({ anchor:GetChildren() }) do
			if child.GetNumRegions then
				for i = 1, child:GetNumRegions() do
					local region = select(i, child:GetRegions())
					if region and region.IsObjectType and region:IsObjectType("FontString") then
						pcall(region.SetFont, region, E.media.normFont, sz, "OUTLINE")
					end
				end
			end
		end
	end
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
	-- Blizzard's native dispel-type border; formula matches ElvUI, BigWigs, DBM.
	local borderScale = (db.showDispelBorder ~= false) and (sz / 32 * 2) or -10000

	rootFrame:SetSize(sz, sz)

	local showTimer = db.showCountdownNumbers ~= false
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

		-- durationAnchor: Blizzard manages the timer text at the centre of the slot.
		-- Works for ALL private aura types (harmful debuffs AND helpful externals)
		-- because Blizzard reads its own internal private-aura data.
		local durationAnchorData = showTimer and {
			relativeTo = slot,
			point = "CENTER",
			relativePoint = "CENTER",
			offsetX = 0,
			offsetY = 0,
		} or nil

		local ok, id = pcall(AddPrivateAuraAnchor, {
			unitToken = unit,
			auraIndex = i,
			parent = slot,
			showCountdownFrame = db.showCountdownFrame ~= false,
			-- Always true: passing false breaks icon display in WoW 12.x.
			-- Countdown numbers are hidden post-creation via HideSlotNumbers below.
			showCountdownNumbers = true,
			durationAnchor = durationAnchorData,
			iconInfo = {
				borderScale = borderScale,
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

		if not showTimer then HideSlotNumbers(slot) end
		if showTimer then ApplyTimerFont(slot, db) end
		prev = slot
	end

	-- Deferred re-apply: Blizzard may reset countdown/font state during the same frame.
	local capturedSlots = rootFrame.vtSlots
	local capturedDb = db
	C_Timer.After(0, function()
		if capturedSlots then
			for _, s in ipairs(capturedSlots) do
				if not showTimer then HideSlotNumbers(s) end
				if showTimer and capturedDb then ApplyTimerFont(s, capturedDb) end
			end
		end
	end)
end

----------------------------------------------------------------
-- Refresh
----------------------------------------------------------------
local function RefreshPlayer()
	local db = GetPlayerDB()
	if not db or not playerFrame then return end
	if db.enabled then
		BuildSlots(playerFrame, "player", db, playerAnchorIDs)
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

local function OnEventBody(event)
	if event == "PLAYER_REGEN_ENABLED" then
		if pendingRefresh then SafeRefreshAll() end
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

		-- Roster events
		local ef = CreateFrame("Frame")
		ef:RegisterEvent("GROUP_ROSTER_UPDATE")
		ef:RegisterEvent("PLAYER_ROLES_ASSIGNED")
		ef:RegisterEvent("PLAYER_REGEN_ENABLED")
		ef:SetScript("OnEvent", function(_, event)
			local ok, err = pcall(OnEventBody, event)
			if not ok then E:Print("|cffff0000ValuTools PrivateAuras:|r " .. tostring(err)) end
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
					showDispelBorder = {
						order = 7.5,
						type = "toggle",
						name = "Dispel Border",
						desc = "Show Blizzard's colored border indicating dispel type (Magic, Curse, Poison, Disease).",
						get = function()
							local d = getDbFn()
							return d and d.showDispelBorder ~= false
						end,
						set = function(_, v)
							local d = getDbFn()
							if d then d.showDispelBorder = v end
							refreshFn()
						end,
					},
					timerFontSize = {
						order = 8,
						type = "range",
						name = "Timer Font Size",
						desc = "Font size of the countdown timer text.",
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
