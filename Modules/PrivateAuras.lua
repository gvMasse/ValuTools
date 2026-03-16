local E, L, V, P, G = unpack(ElvUI)
local VT = E:GetModule("ValuTools")

local IsInRaid = IsInRaid
local GetNumGroupMembers = GetNumGroupMembers
local UnitExists = UnitExists

-- Dispel type → border color mapping for auto-color feature
local DISPEL_COLORS = {
	Magic = { r = 0.2, g = 0.6, b = 1.0, a = 1 },
	Poison = { r = 0.0, g = 0.7, b = 0.0, a = 1 },
	Curse = { r = 0.6, g = 0.0, b = 1.0, a = 1 },
	Disease = { r = 0.6, g = 0.4, b = 0.0, a = 1 },
}

-- Used to lazily initialise db.tanks for profiles that predate the tanks feature
local TANKS_DEFAULTS = {
	enable = false,
	iconSize = 32,
	maxIcons = 5,
	spacing = 4,
	growDir = "RIGHT",
	rowDir = "DOWN", -- direction rows stack (DOWN/UP/LEFT/RIGHT)
	showCountdown = true,
	showCountdownNum = true,
	borderScale = 1,
	borderColor = { r = 1, g = 0.5, b = 0, a = 1 },
	onlyWhenTank = true, -- hide when you are not a tank (BigWigs pattern)
}

----------------------------------------------------------------
-- Defaults
----------------------------------------------------------------
P.ValuTools.privateAuras = {
	enable = false,
	iconSize = 40,
	maxIcons = 5,
	growDir = "RIGHT",
	spacing = 4,
	showCountdown = true,
	showCountdownNum = true,
	borderScale = 0, -- 0 hides the Blizzard engine border; use custom 1px border instead
	borderColor = { r = 0.3, g = 0.3, b = 0.3, a = 0.9 },
	autoColorBorder = false,
	tanks = {
		enable = false,
		iconSize = 32,
		maxIcons = 5,
		spacing = 4,
		growDir = "RIGHT",
		rowDir = "DOWN",
		showCountdown = true,
		showCountdownNum = true,
		borderScale = 0,
		borderColor = { r = 0.3, g = 0.3, b = 0.3, a = 0.9 },
		onlyWhenTank = true,
	},
}

local MAX_SLOTS = 10
local MAX_TANKS = 3

-- Player auras
local anchor
local slots = {}
local slotIDs = {}

-- Other-tanks auras
local tanksAnchor
local tankSlots = {}
local tankSlotIDs = {}
local tankUnits = {}

local function GetDB() return E.db.ValuTools and E.db.ValuTools.privateAuras end

local function GetTanksDB()
	local db = GetDB()
	if not db then return nil end
	if not db.tanks then db.tanks = CopyTable(TANKS_DEFAULTS) end
	return db.tanks
end

----------------------------------------------------------------
-- Growth directions
----------------------------------------------------------------
local GROW = {
	RIGHT = { point = "LEFT", relPoint = "RIGHT", ox = 1, oy = 0 },
	LEFT = { point = "RIGHT", relPoint = "LEFT", ox = -1, oy = 0 },
	UP = { point = "BOTTOM", relPoint = "TOP", ox = 0, oy = 1 },
	DOWN = { point = "TOP", relPoint = "BOTTOM", ox = 0, oy = -1 },
}

----------------------------------------------------------------
-- Slot border helpers
----------------------------------------------------------------
-- True while an encounter is in progress; drives border visibility.
local encounterActive = false

local function AddSlotBorder(f)
	local function Line()
		local t = f:CreateTexture(nil, "OVERLAY", nil, 7)
		t:SetColorTexture(1, 0, 0, 1)
		t:Hide() -- hidden by default; shown only during encounters
		return t
	end
	local top = Line()
	top:SetPoint("TOPLEFT", f, "TOPLEFT", 0, 0)
	top:SetPoint("TOPRIGHT", f, "TOPRIGHT", 0, 0)
	top:SetHeight(1)
	local bot = Line()
	bot:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", 0, 0)
	bot:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", 0, 0)
	bot:SetHeight(1)
	local lft = Line()
	lft:SetPoint("TOPLEFT", f, "TOPLEFT", 0, 0)
	lft:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", 0, 0)
	lft:SetWidth(1)
	local rgt = Line()
	rgt:SetPoint("TOPRIGHT", f, "TOPRIGHT", 0, 0)
	rgt:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", 0, 0)
	rgt:SetWidth(1)
	f._borderLines = { top, bot, lft, rgt }
end

local function SetSlotBordersVisible(f, show)
	if f._borderLines then
		for _, ln in ipairs(f._borderLines) do
			if show then
				ln:Show()
			else
				ln:Hide()
			end
		end
	end
end

local function HideAllBorders()
	for i = 1, MAX_SLOTS do
		if slots[i] then SetSlotBordersVisible(slots[i], false) end
	end
	for t = 1, MAX_TANKS do
		if tankSlots[t] then
			for i = 1, MAX_SLOTS do
				if tankSlots[t][i] then SetSlotBordersVisible(tankSlots[t][i], false) end
			end
		end
	end
end

local function SetSlotBorderColor(f, r, g, b, a)
	if f._borderLines then
		for _, ln in ipairs(f._borderLines) do
			ln:SetColorTexture(r, g, b, a or 1)
		end
	end
end

-- Best-effort: scan the player's visible HARMFUL auras for a dispel type.
-- Note: private auras are not accessible via the standard aura API, so this
-- uses regular debuffs as a heuristic during encounters.
local function GetDispelColor()
	if not (AuraUtil and AuraUtil.ForEachAura) then return nil end
	local col = nil
	pcall(function()
		AuraUtil.ForEachAura("player", "HARMFUL", nil, function(auraData)
			local dt = auraData and auraData.debuffType
			if dt and dt ~= "" and DISPEL_COLORS[dt] then
				col = DISPEL_COLORS[dt]
				return true -- stop iteration
			end
		end)
	end)
	return col
end

local function RefreshPlayerBorderColors()
	local db = GetDB()
	if not db then return end
	if C_UnitAuras.TriggerPrivateAuraShowDispelType then pcall(C_UnitAuras.TriggerPrivateAuraShowDispelType, db.autoColorBorder == true) end
	local c = (db.autoColorBorder and GetDispelColor()) or db.borderColor or { r = 0.3, g = 0.3, b = 0.3, a = 0.9 }
	local max = math.min(db.maxIcons or 5, MAX_SLOTS)
	for i, s in ipairs(slots) do
		SetSlotBorderColor(s, c.r, c.g, c.b, c.a or 1)
		-- Show the 1px border for active (visible) slot positions; hide for hidden slots.
		SetSlotBordersVisible(s, i <= max and s:IsShown())
	end
end

local function RefreshTankBorderColors()
	local db = GetTanksDB()
	if not db then return end
	local c = db.borderColor or { r = 0.3, g = 0.3, b = 0.3, a = 0.9 }
	local max = math.min(db.maxIcons or 5, MAX_SLOTS)
	for t = 1, MAX_TANKS do
		if tankSlots[t] then
			for i, s in ipairs(tankSlots[t]) do
				SetSlotBorderColor(s, c.r, c.g, c.b, c.a or 1)
				SetSlotBordersVisible(s, i <= max and s:IsShown())
			end
		end
	end
end

----------------------------------------------------------------
-- Player slot layout
----------------------------------------------------------------
local function LayoutSlots()
	local db = GetDB()
	if not db or not anchor then return end
	local sz = db.iconSize or 40
	local sp = db.spacing or 4
	local gr = GROW[db.growDir or "RIGHT"] or GROW["RIGHT"]
	local maxShow = math.min(db.maxIcons or 5, MAX_SLOTS)
	for i = 1, MAX_SLOTS do
		local s = slots[i]
		if s then
			if i > maxShow then
				s:Hide()
			else
				s:SetSize(sz, sz)
				s:ClearAllPoints()
				if i == 1 then
					s:SetPoint("CENTER", anchor, "CENTER", 0, 0)
				else
					s:SetPoint(gr.point, slots[i - 1], gr.relPoint, gr.ox * sp, gr.oy * sp)
				end
				s:Show()
			end
		end
	end
end

----------------------------------------------------------------
-- Tank slot layout — icons grow by growDir within each tank row;
-- rows stack downward from the tanksAnchor.
----------------------------------------------------------------
-- Row direction: how tank rows are stacked relative to tanksAnchor
local ROW_DIR = {
	DOWN = { anchor = "TOPLEFT", relAnchor = "TOPLEFT", ox = 0, oy = -1 },
	UP = { anchor = "BOTTOMLEFT", relAnchor = "BOTTOMLEFT", ox = 0, oy = 1 },
	RIGHT = { anchor = "TOPLEFT", relAnchor = "TOPLEFT", ox = 1, oy = 0 },
	LEFT = { anchor = "TOPRIGHT", relAnchor = "TOPRIGHT", ox = -1, oy = 0 },
}

local function LayoutTankSlots()
	local db = GetTanksDB()
	if not db or not tanksAnchor then return end
	local sz = db.iconSize or 32
	local sp = db.spacing or 4
	local gr = GROW[db.growDir or "RIGHT"] or GROW["RIGHT"]
	local rd = ROW_DIR[db.rowDir or "DOWN"] or ROW_DIR["DOWN"]
	local maxShow = math.min(db.maxIcons or 5, MAX_SLOTS)
	for t = 1, MAX_TANKS do
		if tankSlots[t] then
			-- Offset each row in the rowDir direction from the anchor
			local rowOffX = rd.ox * (t - 1) * (sz + sp)
			local rowOffY = rd.oy * (t - 1) * (sz + sp)
			for i = 1, MAX_SLOTS do
				local s = tankSlots[t][i]
				if s then
					if i > maxShow then
						s:Hide()
					else
						s:SetSize(sz, sz)
						s:ClearAllPoints()
						if i == 1 then
							s:SetPoint(rd.anchor, tanksAnchor, rd.relAnchor, rowOffX, rowOffY)
						else
							s:SetPoint(gr.point, tankSlots[t][i - 1], gr.relPoint, gr.ox * sp, gr.oy * sp)
						end
						s:Show()
					end
				end
			end
		end
	end
end

----------------------------------------------------------------
-- Player anchor registration
----------------------------------------------------------------
local function RemoveAnchors()
	for i = 1, MAX_SLOTS do
		if slotIDs[i] then
			pcall(C_UnitAuras.RemovePrivateAuraAnchor, slotIDs[i])
			slotIDs[i] = nil
		end
	end
end

local function AddAnchors()
	local db = GetDB()
	if not db or not db.enable then return end
	local sz = db.iconSize or 40
	local max = math.min(db.maxIcons or 5, MAX_SLOTS)
	for i = 1, max do
		local s = slots[i]
		if s then
			local ok, id = pcall(C_UnitAuras.AddPrivateAuraAnchor, {
				unitToken = "player",
				auraIndex = i,
				parent = s,
				showCountdownFrame = db.showCountdown ~= false,
				showCountdownNumbers = db.showCountdownNum ~= false,
				iconInfo = {
					iconAnchor = {
						point = "CENTER",
						relativeTo = s,
						relativePoint = "CENTER",
						offsetX = 0,
						offsetY = 0,
					},
					iconWidth = sz,
					iconHeight = sz,
					borderScale = db.borderScale or 0,
				},
			})
			if ok then slotIDs[i] = id end
		end
	end
end

----------------------------------------------------------------
-- Tank anchor registration
----------------------------------------------------------------
local function RemoveTankAnchors()
	for t = 1, MAX_TANKS do
		tankSlotIDs[t] = tankSlotIDs[t] or {}
		for i = 1, MAX_SLOTS do
			if tankSlotIDs[t][i] then
				pcall(C_UnitAuras.RemovePrivateAuraAnchor, tankSlotIDs[t][i])
				tankSlotIDs[t][i] = nil
			end
		end
		tankUnits[t] = nil
	end
end

local function RefreshTankUnits()
	local db = GetTanksDB()
	local found = {}
	if db and db.enable then
		local n = GetNumGroupMembers()
		if n > 0 then
			local prefix = IsInRaid() and "raid" or "party"
			for i = 1, n do
				local unit = prefix .. i
				if UnitExists(unit) and UnitGroupRolesAssigned(unit) == "TANK" then
					found[#found + 1] = unit
					if #found >= MAX_TANKS then break end
				end
			end
		end
	end
	for t = 1, MAX_TANKS do
		tankUnits[t] = found[t]
	end
end

local function AddTankAnchors()
	local db = GetTanksDB()
	if not db or not db.enable then return end
	local sz = db.iconSize or 32
	local max = math.min(db.maxIcons or 5, MAX_SLOTS)
	for t = 1, MAX_TANKS do
		local unit = tankUnits[t]
		if unit and UnitExists(unit) then
			tankSlotIDs[t] = tankSlotIDs[t] or {}
			for i = 1, max do
				local s = tankSlots[t] and tankSlots[t][i]
				if s then
					local ok, id = pcall(C_UnitAuras.AddPrivateAuraAnchor, {
						unitToken = unit,
						auraIndex = i,
						parent = s,
						showCountdownFrame = db.showCountdown ~= false,
						showCountdownNumbers = db.showCountdownNum ~= false,
						iconInfo = {
							iconAnchor = {
								point = "CENTER",
								relativeTo = s,
								relativePoint = "CENTER",
								offsetX = 0,
								offsetY = 0,
							},
							iconWidth = sz,
							iconHeight = sz,
							borderScale = db.borderScale or 0,
						},
					})
					if ok then tankSlotIDs[t][i] = id end
				end
			end
		end
	end
end

----------------------------------------------------------------
-- Full apply
----------------------------------------------------------------
local function ApplyAll()
	if not anchor then return end
	RemoveAnchors()
	local db = GetDB()
	if not db or not db.enable then
		anchor:Hide()
		if anchor.mover then E:DisableMover(anchor.mover.name) end
		return
	end
	anchor:SetSize(db.iconSize or 40, db.iconSize or 40)
	anchor:Show()
	if anchor.mover then E:EnableMover(anchor.mover.name) end
	LayoutSlots()
	AddAnchors()
	RefreshPlayerBorderColors()
end

local function ApplyTanks()
	if not tanksAnchor then return end
	RemoveTankAnchors()
	local db = GetTanksDB()
	if not db or not db.enable then
		tanksAnchor:Hide()
		if tanksAnchor.mover then E:DisableMover(tanksAnchor.mover.name) end
		return
	end
	-- Mover is always enabled when tanks feature is on, so it can be positioned freely.
	tanksAnchor:Show()
	if tanksAnchor.mover then E:EnableMover(tanksAnchor.mover.name) end
	-- Only populate tank data when role requirement is met.
	local youAreTank = UnitGroupRolesAssigned("player") == "TANK"
	if not db.onlyWhenTank or youAreTank then
		RefreshTankUnits()
		LayoutTankSlots()
		AddTankAnchors()
		RefreshTankBorderColors()
	end
end

----------------------------------------------------------------
-- Register sub-module
----------------------------------------------------------------
VT:RegisterSubModule({
	init = function()
		-- Player anchor
		anchor = CreateFrame("Frame", "VT_PrivateAurasAnchor", E.UIParent)
		anchor:SetSize(40, 40)
		anchor:SetPoint("CENTER", E.UIParent, "CENTER", 0, 200)
		anchor:Hide()
		for i = 1, MAX_SLOTS do
			slots[i] = CreateFrame("Frame", nil, anchor)
			slots[i]:SetSize(40, 40)
			AddSlotBorder(slots[i])
		end
		E:CreateMover(anchor, "VT_PrivateAurasMover", "Private Auras", nil, nil, nil, "ALL,GENERAL,VALUTOOLS")

		-- Tanks anchor
		tanksAnchor = CreateFrame("Frame", "VT_PrivateAurasTanksAnchor", E.UIParent)
		tanksAnchor:SetSize(32, 32)
		tanksAnchor:SetPoint("CENTER", E.UIParent, "CENTER", 0, 155)
		tanksAnchor:Hide()
		for t = 1, MAX_TANKS do
			tankSlots[t] = {}
			tankSlotIDs[t] = {}
			for i = 1, MAX_SLOTS do
				tankSlots[t][i] = CreateFrame("Frame", nil, tanksAnchor)
				tankSlots[t][i]:SetSize(32, 32)
				AddSlotBorder(tankSlots[t][i])
			end
		end
		E:CreateMover(tanksAnchor, "VT_PrivateAurasTanksMover", "Private Auras (Tanks)", nil, nil, nil, "ALL,GENERAL,VALUTOOLS")

		-- Tank roster tracking
		local rosterFrame = CreateFrame("Frame")
		rosterFrame:RegisterEvent("GROUP_ROSTER_UPDATE")
		rosterFrame:RegisterEvent("PLAYER_ROLES_ASSIGNED")
		rosterFrame:SetScript("OnEvent", function()
			local ok, err = pcall(function()
				if GetTanksDB() and GetTanksDB().enable then ApplyTanks() end
			end)
			if not ok then E:Print("|cffff0000VT PrivateAuras:|r " .. tostring(err)) end
		end)

		-- ENCOUNTER_START/END: update encounter state and trigger dispel-color refresh.
		-- We no longer show custom borders on slot frames (can't detect active slots),
		-- but we still track encounterActive for TriggerPrivateAuraShowDispelType.
		local encFrame = CreateFrame("Frame")
		encFrame:RegisterEvent("ENCOUNTER_START")
		encFrame:RegisterEvent("ENCOUNTER_END")
		encFrame:SetScript("OnEvent", function(_, event)
			encounterActive = (event == "ENCOUNTER_START")
			if encounterActive then
				local db = GetDB()
				if db and db.enable then RefreshPlayerBorderColors() end
			else
				HideAllBorders()
			end
		end)

		-- UNIT_AURA: refresh player border colors when auto-color is on
		local auraFrame = CreateFrame("Frame")
		auraFrame:RegisterEvent("UNIT_AURA")
		auraFrame:SetScript("OnEvent", function(_, _, unit)
			if unit ~= "player" then return end
			local db = GetDB()
			if db and db.autoColorBorder then RefreshPlayerBorderColors() end
		end)

		C_Timer.After(0, ApplyAll)
		C_Timer.After(0, ApplyTanks)
	end,

	update = function()
		ApplyAll()
		ApplyTanks()
	end,

	options = function(args)
		local function isOff()
			local db = GetDB()
			return not (db and db.enable)
		end
		local function isTanksOff()
			local db = GetTanksDB()
			return not (db and db.enable)
		end

		args.privateAuras = {
			order = 9,
			type = "group",
			name = "Private Auras",
			args = {
				header = { order = 0, type = "header", name = "Private Auras" },
				desc = {
					order = 1,
					type = "description",
					name = "Reposition private aura icons (boss-placed marks, role-specific effects) "
						.. "using an ElvUI mover. Supports up to "
						.. MAX_SLOTS
						.. " simultaneous auras.\n",
				},
				enable = {
					order = 2,
					type = "toggle",
					name = "Enable",
					get = function()
						local d = GetDB()
						return d and d.enable
					end,
					set = function(_, v)
						local d = GetDB()
						if d then d.enable = v end
						ApplyAll()
					end,
				},

				-- ── Layout ───────────────────────────────────────────────
				layoutHeader = { order = 10, type = "header", name = "Layout" },
				iconSize = {
					order = 11,
					type = "range",
					name = "Icon Size",
					min = 16,
					max = 128,
					step = 1,
					disabled = isOff,
					get = function()
						local d = GetDB()
						return d and d.iconSize or 40
					end,
					set = function(_, v)
						local d = GetDB()
						if d then d.iconSize = v end
						ApplyAll()
					end,
				},
				maxIcons = {
					order = 12,
					type = "range",
					name = "Max Icons",
					min = 1,
					max = MAX_SLOTS,
					step = 1,
					disabled = isOff,
					get = function()
						local d = GetDB()
						return d and d.maxIcons or 5
					end,
					set = function(_, v)
						local d = GetDB()
						if d then d.maxIcons = v end
						ApplyAll()
					end,
				},
				growDir = {
					order = 13,
					type = "select",
					name = "Growth Direction",
					values = { RIGHT = "Right", LEFT = "Left", UP = "Up", DOWN = "Down" },
					disabled = isOff,
					get = function()
						local d = GetDB()
						return d and d.growDir or "RIGHT"
					end,
					set = function(_, v)
						local d = GetDB()
						if d then d.growDir = v end
						LayoutSlots()
					end,
				},
				spacing = {
					order = 14,
					type = "range",
					name = "Spacing",
					min = 0,
					max = 30,
					step = 1,
					disabled = isOff,
					get = function()
						local d = GetDB()
						return d and d.spacing or 4
					end,
					set = function(_, v)
						local d = GetDB()
						if d then d.spacing = v end
						LayoutSlots()
					end,
				},

				-- ── Display ──────────────────────────────────────────────
				displayHeader = { order = 20, type = "header", name = "Display" },
				showCountdown = {
					order = 21,
					type = "toggle",
					name = "Show Cooldown Swipe",
					disabled = isOff,
					get = function()
						local d = GetDB()
						return d and d.showCountdown ~= false
					end,
					set = function(_, v)
						local d = GetDB()
						if d then d.showCountdown = v end
						ApplyAll()
					end,
				},
				showCountdownNum = {
					order = 22,
					type = "toggle",
					name = "Show Countdown Number",
					disabled = isOff,
					get = function()
						local d = GetDB()
						return d and d.showCountdownNum ~= false
					end,
					set = function(_, v)
						local d = GetDB()
						if d then d.showCountdownNum = v end
						ApplyAll()
					end,
				},
				borderScale = {
					order = 23,
					type = "range",
					name = "Blizzard Border Scale",
					desc = "Scale of the Blizzard engine border around the icon. 0 = hidden (default — use the 1px custom border below instead).",
					min = 0,
					max = 5,
					step = 0.1,
					disabled = isOff,
					get = function()
						local d = GetDB()
						return d and d.borderScale or 0
					end,
					set = function(_, v)
						local d = GetDB()
						if d then d.borderScale = v end
						ApplyAll()
					end,
				},

				-- ── Custom border ─────────────────────────────────────────
				borderHeader = { order = 30, type = "header", name = "Custom Border" },
				borderDesc = {
					order = 31,
					type = "description",
					name = "Adds a 1px colored border around each icon slot. "
						.. "Auto-color attempts to match the dispel type of your active harmful auras "
						.. "(Magic=blue, Poison=green, Curse=purple, Disease=brown). "
						.. "Falls back to Border Color if no dispel type is found.\n",
				},
				borderColor = {
					order = 32,
					type = "color",
					name = "Border Color",
					hasAlpha = true,
					disabled = isOff,
					get = function()
						local d = GetDB()
						local c = d and d.borderColor or {}
						return c.r or 1, c.g or 0, c.b or 0, c.a or 1
					end,
					set = function(_, r, g, b, a)
						local d = GetDB()
						if not d then return end
						if not d.borderColor then d.borderColor = {} end
						d.borderColor.r, d.borderColor.g, d.borderColor.b, d.borderColor.a = r, g, b, a
						RefreshPlayerBorderColors()
					end,
				},
				autoColorBorder = {
					order = 33,
					type = "toggle",
					name = "Auto-Color by Dispel Type",
					desc = "Overrides Border Color based on the dispel type of your active debuffs. "
						.. "Best-effort: private auras are not directly readable by addons.",
					disabled = isOff,
					get = function()
						local d = GetDB()
						return d and d.autoColorBorder
					end,
					set = function(_, v)
						local d = GetDB()
						if d then d.autoColorBorder = v end
						RefreshPlayerBorderColors()
					end,
				},

				-- ── Other Tanks ───────────────────────────────────────────
				tanksHeader = { order = 40, type = "header", name = "Other Tanks" },
				tanksDesc = {
					order = 41,
					type = "description",
					name = "Show private auras of other tanks in your group (up to "
						.. MAX_TANKS
						.. " tanks). "
						.. "Each tank gets a row of icons stacked below the previous. "
						.. "Position with /moveui → Private Auras (Tanks).\n",
				},
				tanksEnable = {
					order = 42,
					type = "toggle",
					name = "Enable",
					get = function()
						local d = GetTanksDB()
						return d and d.enable
					end,
					set = function(_, v)
						local d = GetTanksDB()
						if d then d.enable = v end
						ApplyTanks()
					end,
				},
				tanksOnlyWhenTank = {
					order = 42.5,
					type = "toggle",
					name = "Only When You Are Tank",
					desc = "Hide other tanks' auras when your own role is not Tank (same as BigWigs/DBM behaviour).",
					get = function()
						local d = GetTanksDB()
						return d == nil or d.onlyWhenTank ~= false
					end,
					set = function(_, v)
						local d = GetTanksDB()
						if d then d.onlyWhenTank = v end
						ApplyTanks()
					end,
				},
				tanksIconSize = {
					order = 43,
					type = "range",
					name = "Icon Size",
					min = 16,
					max = 96,
					step = 1,
					disabled = isTanksOff,
					get = function()
						local d = GetTanksDB()
						return d and d.iconSize or 32
					end,
					set = function(_, v)
						local d = GetTanksDB()
						if d then d.iconSize = v end
						ApplyTanks()
					end,
				},
				tanksMaxIcons = {
					order = 44,
					type = "range",
					name = "Max Icons per Tank",
					min = 1,
					max = MAX_SLOTS,
					step = 1,
					disabled = isTanksOff,
					get = function()
						local d = GetTanksDB()
						return d and d.maxIcons or 5
					end,
					set = function(_, v)
						local d = GetTanksDB()
						if d then d.maxIcons = v end
						ApplyTanks()
					end,
				},
				tanksSpacing = {
					order = 45,
					type = "range",
					name = "Spacing",
					min = 0,
					max = 30,
					step = 1,
					disabled = isTanksOff,
					get = function()
						local d = GetTanksDB()
						return d and d.spacing or 4
					end,
					set = function(_, v)
						local d = GetTanksDB()
						if d then d.spacing = v end
						LayoutTankSlots()
					end,
				},
				tanksGrowDir = {
					order = 46,
					type = "select",
					name = "Icon Growth Direction",
					desc = "Direction icons grow within each tank's row.",
					values = { RIGHT = "Right", LEFT = "Left", UP = "Up", DOWN = "Down" },
					disabled = isTanksOff,
					get = function()
						local d = GetTanksDB()
						return d and d.growDir or "RIGHT"
					end,
					set = function(_, v)
						local d = GetTanksDB()
						if d then d.growDir = v end
						LayoutTankSlots()
					end,
				},
				tanksRowDir = {
					order = 46.5,
					type = "select",
					name = "Row Stack Direction",
					desc = "Direction that successive tank rows are stacked (DOWN = tank 2 below tank 1, UP = above, etc.).",
					values = { DOWN = "Down", UP = "Up", RIGHT = "Right", LEFT = "Left" },
					disabled = isTanksOff,
					get = function()
						local d = GetTanksDB()
						return d and d.rowDir or "DOWN"
					end,
					set = function(_, v)
						local d = GetTanksDB()
						if d then d.rowDir = v end
						LayoutTankSlots()
					end,
				},
				tanksShowCountdown = {
					order = 47,
					type = "toggle",
					name = "Show Cooldown Swipe",
					disabled = isTanksOff,
					get = function()
						local d = GetTanksDB()
						return d and d.showCountdown ~= false
					end,
					set = function(_, v)
						local d = GetTanksDB()
						if d then d.showCountdown = v end
						ApplyTanks()
					end,
				},
				tanksShowCountdownNum = {
					order = 48,
					type = "toggle",
					name = "Show Countdown Number",
					disabled = isTanksOff,
					get = function()
						local d = GetTanksDB()
						return d and d.showCountdownNum ~= false
					end,
					set = function(_, v)
						local d = GetTanksDB()
						if d then d.showCountdownNum = v end
						ApplyTanks()
					end,
				},
				tanksBorderScale = {
					order = 49,
					type = "range",
					name = "Blizzard Border Scale",
					min = 0,
					max = 5,
					step = 0.1,
					disabled = isTanksOff,
					get = function()
						local d = GetTanksDB()
						return d and d.borderScale or 1
					end,
					set = function(_, v)
						local d = GetTanksDB()
						if d then d.borderScale = v end
						ApplyTanks()
					end,
				},
				tanksBorderColor = {
					order = 50,
					type = "color",
					name = "Border Color",
					hasAlpha = true,
					disabled = isTanksOff,
					get = function()
						local d = GetTanksDB()
						local c = d and d.borderColor or {}
						return c.r or 1, c.g or 0.5, c.b or 0, c.a or 1
					end,
					set = function(_, r, g, b, a)
						local d = GetTanksDB()
						if not d then return end
						if not d.borderColor then d.borderColor = {} end
						d.borderColor.r, d.borderColor.g, d.borderColor.b, d.borderColor.a = r, g, b, a
						RefreshTankBorderColors()
					end,
				},
			},
		}
	end,
})
