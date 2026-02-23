local E, L, V, P, G = unpack(ElvUI)
local VT = E:GetModule("ValuTools")
local UF = E:GetModule("UnitFrames")

local UnitExists = UnitExists

----------------------------------------------------------------
-- Defaults
----------------------------------------------------------------
P.ValuTools.detachedPortraits = {
	player = { enable = false, width = 64, height = 64, strata = "LOW", bgR = 0, bgG = 0, bgB = 0, bgAlpha = 0.8 },
	target = { enable = false, width = 64, height = 64, strata = "LOW", bgR = 0, bgG = 0, bgB = 0, bgAlpha = 0.8 },
}

----------------------------------------------------------------
-- Locals
----------------------------------------------------------------
local anchors = {}    -- [unit] = anchor frame
local applying = {}   -- recursion guard per unit

local UnitFrameNames = {
	player = "ElvUF_Player",
	target = "ElvUF_Target",
}

local MoverInfo = {
	player = { key = "VTPlayerPortraitMover", label = "ValuTools: Player Portrait" },
	target = { key = "VTTargetPortraitMover", label = "ValuTools: Target Portrait" },
}

----------------------------------------------------------------
-- Helpers
----------------------------------------------------------------
local function GetUnitFrame(unit)
	return _G[UnitFrameNames[unit]]
end

local function GetPortrait(frame)
	if not frame or not frame.db then return end
	local style = frame.db.portrait and frame.db.portrait.style
	if style == "3D" then
		return frame.Portrait3D
	else
		return frame.Portrait2D
	end
end

local function GetDB(unit)
	return E.db.ValuTools and E.db.ValuTools.detachedPortraits and E.db.ValuTools.detachedPortraits[unit]
end

----------------------------------------------------------------
-- Apply / restore
----------------------------------------------------------------
local function ApplyDetach(unit)
	if applying[unit] then return end
	local db = GetDB(unit)
	if not db or not db.enable then return end

	local frame = GetUnitFrame(unit)
	local portrait = GetPortrait(frame)
	local anchor = anchors[unit]
	if not portrait or not anchor then return end

	applying[unit] = true

	anchor:SetSize(db.width, db.height)
	anchor:SetFrameStrata(db.strata)

	-- Apply background color / opacity
	if anchor.bg then
		anchor.bg:SetColorTexture(db.bgR or 0, db.bgG or 0, db.bgB or 0, db.bgAlpha or 0.8)
	end

	local backdrop = portrait.backdrop or (frame.Portrait and frame.Portrait.backdrop)
	if backdrop then
		backdrop:ClearAllPoints()
		backdrop:SetAllPoints(anchor)
		backdrop:SetFrameStrata(db.strata)
		backdrop:Show()
	end

	portrait:ClearAllPoints()
	if backdrop then
		portrait:SetInside(backdrop, UF.BORDER, UF.BORDER)
	else
		portrait:SetAllPoints(anchor)
	end

	if portrait.SetFrameStrata then
		portrait:SetFrameStrata(db.strata)
	end

	applying[unit] = false
end

local function RestoreAttach(unit)
	local frame = GetUnitFrame(unit)
	if not frame then return end

	-- Let ElvUI reconfigure the portrait to its normal position
	if UF.Configure_Portrait then
		applying[unit] = true
		UF:Configure_Portrait(frame)
		applying[unit] = false
	end
end

----------------------------------------------------------------
-- Update
----------------------------------------------------------------
local function Update(unit)
	local db = GetDB(unit)
	local anchor = anchors[unit]
	if not anchor then return end

	if db and db.enable then
		-- Target anchor only shown when a target actually exists
		if unit == "target" and not UnitExists("target") then
			anchor:Hide()
		else
			ApplyDetach(unit)
			anchor:Show()
		end
	else
		anchor:Hide()
		RestoreAttach(unit)
	end
end

local function UpdateAll()
	for unit in pairs(UnitFrameNames) do
		Update(unit)
	end
end

----------------------------------------------------------------
-- Register
----------------------------------------------------------------
VT:RegisterSubModule({
	init = function()
		-- Create anchor frames + movers for each unit
		for unit, info in pairs(MoverInfo) do
			local anchor = CreateFrame("Frame", "VT_Portrait_" .. unit, E.UIParent, "BackdropTemplate")
			anchor:SetSize(64, 64)
			anchor:SetPoint("CENTER", E.UIParent, "CENTER", unit == "player" and -300 or 300, 0)

			-- Background texture for color/opacity customisation
			local bg = anchor:CreateTexture(nil, "BACKGROUND")
			bg:SetAllPoints()
			bg:SetColorTexture(0, 0, 0, 0.8)
			anchor.bg = bg

			E:CreateMover(anchor, info.key, info.label, nil, nil, nil, "ALL,GENERAL")
			anchors[unit] = anchor
		end

		-- Hide/show target anchor based on target existence
		local targetWatcher = CreateFrame("Frame")
		targetWatcher:RegisterEvent("PLAYER_TARGET_CHANGED")
		targetWatcher:SetScript("OnEvent", function()
			Update("target")
		end)

		-- Hook Configure_Portrait so our detach is re-applied when ElvUI reconfigures
		hooksecurefunc(UF, "Configure_Portrait", function(_, frame)
			if not frame then return end
			for unit, fname in pairs(UnitFrameNames) do
				if frame == _G[fname] then
					local db = GetDB(unit)
					if db and db.enable and not applying[unit] then
						C_Timer.After(0, function() ApplyDetach(unit) end)
					end
					break
				end
			end
		end)
	end,

	update = UpdateAll,

	options = function(args)
		args.detachedPortraits = {
			order = 3, type = "group", name = "Detached Portraits",
			args = {
				header = { order = 0, type = "header", name = "Detached Portraits" },
				desc = {
					order = 1, type = "description",
					name = "Detach the portrait from player/target frames and position it anywhere with /moveui.\n",
				},
			},
		}

		local order = 10
		for _, unit in ipairs({"player", "target"}) do
			local u = unit
			local label = u:sub(1,1):upper() .. u:sub(2)
			args.detachedPortraits.args[u] = {
				order = order, type = "group", name = label .. " Portrait", inline = true,
				args = {
					enable = {
						order = 1, type = "toggle", name = "Detach",
						get = function() return E.db.ValuTools.detachedPortraits[u].enable end,
						set = function(_, v)
							E.db.ValuTools.detachedPortraits[u].enable = v
							Update(u)
						end,
					},
					width = {
						order = 2, type = "range", name = "Width", min = 16, max = 256, step = 0.5,
						disabled = function() return not E.db.ValuTools.detachedPortraits[u].enable end,
						get = function() return E.db.ValuTools.detachedPortraits[u].width end,
						set = function(_, v) E.db.ValuTools.detachedPortraits[u].width = v; ApplyDetach(u) end,
					},
					height = {
						order = 3, type = "range", name = "Height", min = 16, max = 256, step = 0.5,
						disabled = function() return not E.db.ValuTools.detachedPortraits[u].enable end,
						get = function() return E.db.ValuTools.detachedPortraits[u].height end,
						set = function(_, v) E.db.ValuTools.detachedPortraits[u].height = v; ApplyDetach(u) end,
					},
					strata = {
						order = 4, type = "select", name = "Frame Strata",
						values = { BACKGROUND = "Background", LOW = "Low", MEDIUM = "Medium", HIGH = "High" },
						disabled = function() return not E.db.ValuTools.detachedPortraits[u].enable end,
						get = function() return E.db.ValuTools.detachedPortraits[u].strata end,
						set = function(_, v) E.db.ValuTools.detachedPortraits[u].strata = v; ApplyDetach(u) end,
					},
					bgColor = {
						order = 5, type = "color", name = "Background", hasAlpha = true,
						disabled = function() return not E.db.ValuTools.detachedPortraits[u].enable end,
						get = function()
							local d = E.db.ValuTools.detachedPortraits[u]
							return d.bgR, d.bgG, d.bgB, d.bgAlpha
						end,
						set = function(_, r, g, b, a)
							local d = E.db.ValuTools.detachedPortraits[u]
							d.bgR, d.bgG, d.bgB, d.bgAlpha = r, g, b, a
							ApplyDetach(u)
						end,
					},
				},
			}
			order = order + 1
		end
	end,
})
