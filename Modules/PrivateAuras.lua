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
		cooldownTextScale = 1,
		showDurationText = false,
		durationPoint = "BOTTOM",
		durationOffsetX = 0,
		durationOffsetY = -2,
		showDispelBorder = true,
		showStacksExternal = false,
		stackPoint = "BOTTOMRIGHT",
		stackOffsetX = 4,
		stackOffsetY = -4,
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
		cooldownTextScale = 1,
		showDurationText = false,
		durationPoint = "BOTTOM",
		durationOffsetX = 0,
		durationOffsetY = -2,
		showDispelBorder = true,
		showStacksExternal = false,
		stackPoint = "BOTTOMRIGHT",
		stackOffsetX = 4,
		stackOffsetY = -4,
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

local function BuildSlots(rootFrame, unit, db, ids)
	if not AddPrivateAuraAnchor then return end
	ClearAnchors(ids)

	if not rootFrame.vtSlots then rootFrame.vtSlots = {} end
	for _, s in ipairs(rootFrame.vtSlots) do
		s:Hide()
		s:ClearAllPoints()
	end
	-- Hide stale ghost frames from older code versions.
	if rootFrame.vtGhosts then
		for _, g in ipairs(rootFrame.vtGhosts) do
			g:Hide()
		end
	end
	if rootFrame.vtTimerFrames then
		for _, t in ipairs(rootFrame.vtTimerFrames) do
			t:Hide()
		end
	end

	if not unit then return end

	local visualSz = math_max(8, db.iconSize or 40)
	local textScale = math_max(0.5, math_min(4, db.cooldownTextScale or 1))
	-- slotSz: logical frame size so that (slotSz * textScale) = visualSz on screen.
	-- The cooldown spiral and its text are rendered inside the slot at slot scale,
	-- so increasing textScale makes the text appear larger while icon stays visualSz px.
	local slotSz = visualSz / textScale
	local sp = math_max(0, db.spacing or 4)
	local n = math_max(1, math_min(10, db.maxIcons or 5))
	local dir = db.growDirection or "RIGHT"
	local inv = GROW_INV[dir] or "LEFT"
	local borderScale = (db.showDispelBorder ~= false) and (visualSz / 32 * 2) or -10000

	rootFrame:SetSize(visualSz, visualSz)

	local showNumbers = db.showCountdownNumbers ~= false
	local showDuration = db.showDurationText == true
	local durPoint = db.durationPoint or "BOTTOM"
	local durOffX = db.durationOffsetX or 0
	local durOffY = db.durationOffsetY or -2

	local prev = nil
	for i = 1, n do
		local slot = rootFrame.vtSlots[i]
		if not slot then
			slot = CreateFrame("Frame", nil, rootFrame)
			rootFrame.vtSlots[i] = slot
		end
		slot:SetSize(slotSz, slotSz)
		slot:SetScale(textScale)
		slot:ClearAllPoints()
		if i == 1 then
			slot:SetPoint("CENTER", rootFrame, "CENTER", 0, 0)
		else
			local ox, oy = GrowOffset(dir, sp)
			slot:SetPoint(inv, prev, dir, ox, oy)
		end
		slot:Show()

		local anchor = {
			unitToken = unit,
			auraIndex = i,
			parent = slot,
			isContainer = false,
			showCountdownFrame = db.showCountdownFrame ~= false,
			showCountdownNumbers = showNumbers,
			iconInfo = {
				borderScale = borderScale,
				iconWidth = slotSz,
				iconHeight = slotSz,
				iconAnchor = {
					relativeTo = slot,
					point = "CENTER",
					relativePoint = "CENTER",
					offsetX = 0,
					offsetY = 0,
				},
			},
		}
		if showDuration then
			anchor.durationAnchor = {
				relativeTo = slot,
				point = E.InversePoints[durPoint] or "TOP",
				relativePoint = durPoint,
				offsetX = durOffX,
				offsetY = durOffY,
			}
		end

		local ok, id = pcall(AddPrivateAuraAnchor, anchor)
		if ok and id then
			ids[#ids + 1] = id
		else
			local reason = ok and "returned nil" or tostring(id)
			E:Print("|cffff0000VT PrivateAuras:|r slot " .. i .. " failed: " .. reason)
		end

		prev = slot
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

local function OnEventBody(event, _)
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
		ef:SetScript("OnEvent", function(_, event, unit)
			local ok, err = pcall(OnEventBody, event, unit)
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
						name = "Cooldown Numbers",
						desc = "Show the WoW-rendered countdown text on the cooldown spiral. Font size is controlled by Timer Scale below.",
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
					cooldownTextScale = {
						order = 7.1,
						type = "range",
						name = "Timer & Stack Scale",
						desc = "Scale the cooldown spiral and its text relative to the icon. Values above 1 make "
							.. "the text larger; below 1 makes it smaller. Icon screen size stays fixed at Icon Size.",
						min = 0.5,
						max = 4,
						step = 0.05,
						bigStep = 0.25,
						get = function()
							local d = getDbFn()
							return d and d.cooldownTextScale or 1
						end,
						set = function(_, v)
							local d = getDbFn()
							if d then d.cooldownTextScale = v end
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
					showDurationText = {
						order = 8,
						type = "toggle",
						name = "Duration Text",
						desc = "Show a separate WoW-rendered duration text anchored outside the icon (configurable position below). This is in addition to Cooldown Numbers.",
						get = function()
							local d = getDbFn()
							return d and d.showDurationText == true
						end,
						set = function(_, v)
							local d = getDbFn()
							if d then d.showDurationText = v end
							refreshFn()
						end,
					},
					durationPoint = {
						order = 8.1,
						type = "select",
						name = "Duration Anchor",
						desc = "Which edge of the icon the duration text attaches to.",
						values = { TOP = "Top", BOTTOM = "Bottom", LEFT = "Left", RIGHT = "Right" },
						disabled = function()
							local d = getDbFn()
							return not (d and d.showDurationText)
						end,
						get = function()
							local d = getDbFn()
							return d and d.durationPoint or "BOTTOM"
						end,
						set = function(_, v)
							local d = getDbFn()
							if d then d.durationPoint = v end
							refreshFn()
						end,
					},
					durationOffsetX = {
						order = 8.2,
						type = "range",
						name = "Duration X Offset",
						min = -60,
						max = 60,
						step = 1,
						disabled = function()
							local d = getDbFn()
							return not (d and d.showDurationText)
						end,
						get = function()
							local d = getDbFn()
							return d and d.durationOffsetX or 0
						end,
						set = function(_, v)
							local d = getDbFn()
							if d then d.durationOffsetX = v end
							refreshFn()
						end,
					},
					durationOffsetY = {
						order = 8.3,
						type = "range",
						name = "Duration Y Offset",
						min = -60,
						max = 60,
						step = 1,
						disabled = function()
							local d = getDbFn()
							return not (d and d.showDurationText)
						end,
						get = function()
							local d = getDbFn()
							return d and d.durationOffsetY or -2
						end,
						set = function(_, v)
							local d = getDbFn()
							if d then d.durationOffsetY = v end
							refreshFn()
						end,
					},
					stacksHeader = { order = 9, type = "header", name = "Stack Count Position" },
					stacksDesc = {
						order = 9.01,
						type = "description",
						name = "Note: Blizzard's private aura API does not support repositioning the stack count.\n"
							.. "Stack count always appears at the bottom-right of the icon.\n"
							.. "The options below are reserved for a future implementation.\n",
					},
					showStacksExternal = {
						order = 9.1,
						type = "toggle",
						name = "External Stack Count (reserved)",
						get = function()
							local d = getDbFn()
							return d and d.showStacksExternal == true
						end,
						set = function(_, v)
							local d = getDbFn()
							if d then d.showStacksExternal = v end
							refreshFn()
						end,
					},
					stackPoint = {
						order = 9.2,
						type = "select",
						name = "Stack Anchor",
						values = {
							TOPLEFT = "Top Left",
							TOP = "Top",
							TOPRIGHT = "Top Right",
							RIGHT = "Right",
							BOTTOMRIGHT = "Bottom Right",
							BOTTOM = "Bottom",
							BOTTOMLEFT = "Bottom Left",
							LEFT = "Left",
						},
						disabled = function()
							local d = getDbFn()
							return not (d and d.showStacksExternal)
						end,
						get = function()
							local d = getDbFn()
							return d and d.stackPoint or "BOTTOMRIGHT"
						end,
						set = function(_, v)
							local d = getDbFn()
							if d then d.stackPoint = v end
							refreshFn()
						end,
					},
					stackOffsetX = {
						order = 9.3,
						type = "range",
						name = "Stack X Offset",
						min = -60,
						max = 60,
						step = 1,
						disabled = function()
							local d = getDbFn()
							return not (d and d.showStacksExternal)
						end,
						get = function()
							local d = getDbFn()
							return d and d.stackOffsetX or 4
						end,
						set = function(_, v)
							local d = getDbFn()
							if d then d.stackOffsetX = v end
							refreshFn()
						end,
					},
					stackOffsetY = {
						order = 9.4,
						type = "range",
						name = "Stack Y Offset",
						min = -60,
						max = 60,
						step = 1,
						disabled = function()
							local d = getDbFn()
							return not (d and d.showStacksExternal)
						end,
						get = function()
							local d = getDbFn()
							return d and d.stackOffsetY or -4
						end,
						set = function(_, v)
							local d = getDbFn()
							if d then d.stackOffsetY = v end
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
				debugHeader = { order = 99, type = "header", name = "Debug" },
				rebuildAnchors = {
					order = 100,
					type = "execute",
					name = "Rebuild Anchors",
					desc = "Force-rebuild all private aura anchors. Any failures print to chat.",
					func = function() SafeRefreshAll() end,
				},
			},
		}
	end,
})
