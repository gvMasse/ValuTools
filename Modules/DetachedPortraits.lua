local E, L, V, P, G = unpack(ElvUI)
local VT = E:GetModule("ValuTools")
local UF = E:GetModule("UnitFrames")

local UnitExists = UnitExists

----------------------------------------------------------------
-- Defaults
----------------------------------------------------------------
P.ValuTools.detachedPortraits = {
	player = {
		enable = false,
		width = 64,
		height = 64,
		strata = "LOW",
		bgR = 0,
		bgG = 0,
		bgB = 0,
		bgAlpha = 0.8,
		showCastIcon = true, -- overlay spell icon while casting
		useClassIcon = false, -- show class/spec icon when not casting
		showStanceIcon = true, -- show form/stance icon (player only)
	},
	target = {
		enable = false,
		width = 64,
		height = 64,
		strata = "LOW",
		bgR = 0,
		bgG = 0,
		bgB = 0,
		bgAlpha = 0.8,
		showCastIcon = true, -- overlay spell icon while casting
		useClassIcon = true, -- class icon for player targets; normal portrait for NPCs
	},
}

----------------------------------------------------------------
-- Locals
----------------------------------------------------------------
local anchors = {} -- [unit] = anchor frame
local overlays = {} -- [unit] = overlay Texture
local applying = {} -- recursion guard per unit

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
local function GetUnitFrame(unit) return _G[UnitFrameNames[unit]] end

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
	local db = E.db.ValuTools and E.db.ValuTools.detachedPortraits and E.db.ValuTools.detachedPortraits[unit]
	if not db then return nil end
	-- Runtime defaults for fields added in later versions
	if db.showCastIcon == nil then db.showCastIcon = true end
	if db.useClassIcon == nil then db.useClassIcon = (unit == "target") end
	if db.showStanceIcon == nil then db.showStanceIcon = (unit == "player") end
	return db
end

-- Returns the current shapeshift form icon (or nil)
local function GetFormIcon()
	local form = GetShapeshiftForm()
	if not form or form == 0 then return nil end
	local icon = select(1, GetShapeshiftFormInfo(form))
	return icon
end

-- Returns class atlas name for a unit ("classicon-WARRIOR", etc.)
local function GetClassAtlas(unit)
	local _, classFile = UnitClass(unit)
	if not classFile then return nil end
	return "classicon-" .. classFile
end

----------------------------------------------------------------
-- Overlay management
----------------------------------------------------------------
local function ShowOverlay(unit, texture, useAtlas)
	local ov = overlays[unit]
	if not ov then return end
	if useAtlas then
		ov:SetAtlas(texture)
	else
		ov:SetTexture(texture)
		ov:SetTexCoord(0, 1, 0, 1)
	end
	ov:Show()
end

local function HideOverlay(unit)
	local ov = overlays[unit]
	if ov then ov:Hide() end
end

-- Determine and apply the correct overlay for a unit (non-cast state)
local function RefreshOverlay(unit)
	local db = GetDB(unit)
	if not db or not db.enable then
		HideOverlay(unit)
		return
	end

	if unit == "player" then
		-- Stance/form icon takes priority over class icon
		if db.showStanceIcon then
			local icon = GetFormIcon()
			if icon then
				ShowOverlay(unit, icon, false)
				return
			end
		end
		if db.useClassIcon then
			local atlas = GetClassAtlas("player")
			if atlas then
				ShowOverlay(unit, atlas, true)
				return
			end
		end
		HideOverlay(unit)
	elseif unit == "target" then
		if db.useClassIcon and UnitIsPlayer("target") then
			local atlas = GetClassAtlas("target")
			if atlas then
				ShowOverlay(unit, atlas, true)
				return
			end
		end
		HideOverlay(unit)
	end
end

-- Called when a cast begins on a unit
local function OnCastStart(unit, spellID)
	local db = GetDB(unit)
	if not db or not db.enable or not db.showCastIcon then return end
	if not anchors[unit] or not anchors[unit]:IsShown() then return end
	local tex = spellID and C_Spell.GetSpellTexture(spellID)
	if tex then ShowOverlay(unit, tex, false) end
end

-- Called when a cast ends on a unit
local function OnCastEnd(unit) RefreshOverlay(unit) end

----------------------------------------------------------------
-- Apply / restore portrait position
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

	if anchor.bg then anchor.bg:SetColorTexture(db.bgR or 0, db.bgG or 0, db.bgB or 0, db.bgAlpha or 0.8) end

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

	if portrait.SetFrameStrata then portrait:SetFrameStrata(db.strata) end

	applying[unit] = false
end

local function RestoreAttach(unit)
	local frame = GetUnitFrame(unit)
	if not frame then return end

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
		if unit == "target" and not UnitExists("target") then
			anchor:Hide()
			HideOverlay(unit)
		else
			ApplyDetach(unit)
			anchor:Show()
			RefreshOverlay(unit)
		end
	else
		anchor:Hide()
		HideOverlay(unit)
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
		-- Create anchor frames + movers
		for unit, info in pairs(MoverInfo) do
			local anchor = CreateFrame("Frame", "VT_Portrait_" .. unit, E.UIParent, "BackdropTemplate")
			anchor:SetSize(64, 64)
			anchor:SetPoint("CENTER", E.UIParent, "CENTER", unit == "player" and -300 or 300, 0)

			local bg = anchor:CreateTexture(nil, "BACKGROUND")
			bg:SetAllPoints()
			bg:SetColorTexture(0, 0, 0, 0.8)
			anchor.bg = bg

			-- Overlay frame at HIGH strata so it renders above the portrait
			local ovFrame = CreateFrame("Frame", "VT_PortraitOverlay_" .. unit, anchor)
			ovFrame:SetAllPoints()
			ovFrame:SetFrameStrata("HIGH")
			local ov = ovFrame:CreateTexture(nil, "OVERLAY")
			ov:SetAllPoints()
			ov:Hide()
			overlays[unit] = ov

			E:CreateMover(anchor, info.key, info.label, nil, nil, nil, "ALL,GENERAL,VALUTOOLS")
			anchors[unit] = anchor
		end

		-- Event handler
		local ef = CreateFrame("Frame")
		ef:RegisterEvent("PLAYER_TARGET_CHANGED")
		ef:RegisterEvent("UPDATE_SHAPESHIFT_FORM")
		ef:RegisterEvent("PLAYER_ENTERING_WORLD")
		ef:RegisterUnitEvent("UNIT_SPELLCAST_START", "player", "target")
		ef:RegisterUnitEvent("UNIT_SPELLCAST_CHANNEL_START", "player", "target")
		ef:RegisterUnitEvent("UNIT_SPELLCAST_STOP", "player", "target")
		ef:RegisterUnitEvent("UNIT_SPELLCAST_SUCCEEDED", "player", "target")
		ef:RegisterUnitEvent("UNIT_SPELLCAST_FAILED", "player", "target")
		ef:RegisterUnitEvent("UNIT_SPELLCAST_INTERRUPTED", "player", "target")
		ef:RegisterUnitEvent("UNIT_SPELLCAST_CHANNEL_STOP", "player", "target")

		ef:SetScript("OnEvent", function(_, event, unit, _, spellID)
			if event == "PLAYER_TARGET_CHANGED" then
				Update("target")
			elseif event == "UPDATE_SHAPESHIFT_FORM" then
				RefreshOverlay("player")
			elseif event == "PLAYER_ENTERING_WORLD" then
				UpdateAll()
			elseif event == "UNIT_SPELLCAST_START" or event == "UNIT_SPELLCAST_CHANNEL_START" then
				OnCastStart(unit, spellID)
			else
				-- any cast-end event
				OnCastEnd(unit)
			end
		end)

		-- Hook Configure_Portrait so our detach is re-applied when ElvUI reconfigures
		hooksecurefunc(UF, "Configure_Portrait", function(_, frame)
			if not frame then return end
			for unit, fname in pairs(UnitFrameNames) do
				if frame == _G[fname] then
					local db = GetDB(unit)
					if db and db.enable and not applying[unit] then C_Timer.After(0, function() ApplyDetach(unit) end) end
					break
				end
			end
		end)
	end,

	update = UpdateAll,

	options = function(args)
		args.detachedPortraits = {
			order = 3,
			type = "group",
			name = "Detached Portraits",
			args = {
				header = { order = 0, type = "header", name = "Detached Portraits" },
				desc = {
					order = 1,
					type = "description",
					name = "Detach the portrait from player/target frames and position it anywhere with /moveui.\n"
						.. "Optionally overlay the cast icon when casting, or show class/spec icons.\n",
				},
			},
		}

		local order = 10
		for _, unit in ipairs({ "player", "target" }) do
			local u = unit
			local label = u:sub(1, 1):upper() .. u:sub(2)
			local function udb() return GetDB(u) end
			local function dis()
				local d = udb()
				return not (d and d.enable)
			end

			local grp = {
				order = order,
				type = "group",
				name = label .. " Portrait",
				inline = true,
				args = {
					enable = {
						order = 1,
						type = "toggle",
						name = "Detach",
						get = function()
							local d = udb()
							return d and d.enable
						end,
						set = function(_, v)
							local d = udb()
							if d then d.enable = v end
							Update(u)
						end,
					},
					width = {
						order = 2,
						type = "range",
						name = "Width",
						min = 16,
						max = 256,
						step = 0.5,
						disabled = dis,
						get = function()
							local d = udb()
							return d and d.width or 64
						end,
						set = function(_, v)
							local d = udb()
							if d then d.width = v end
							ApplyDetach(u)
						end,
					},
					height = {
						order = 3,
						type = "range",
						name = "Height",
						min = 16,
						max = 256,
						step = 0.5,
						disabled = dis,
						get = function()
							local d = udb()
							return d and d.height or 64
						end,
						set = function(_, v)
							local d = udb()
							if d then d.height = v end
							ApplyDetach(u)
						end,
					},
					strata = {
						order = 4,
						type = "select",
						name = "Frame Strata",
						values = { BACKGROUND = "Background", LOW = "Low", MEDIUM = "Medium", HIGH = "High" },
						disabled = dis,
						get = function()
							local d = udb()
							return d and d.strata or "LOW"
						end,
						set = function(_, v)
							local d = udb()
							if d then d.strata = v end
							ApplyDetach(u)
						end,
					},
					bgColor = {
						order = 5,
						type = "color",
						name = "Background",
						hasAlpha = true,
						disabled = dis,
						get = function()
							local d = udb()
							if not d then return 0, 0, 0, 0.8 end
							return d.bgR, d.bgG, d.bgB, d.bgAlpha
						end,
						set = function(_, r, g, b, a)
							local d = udb()
							if d then
								d.bgR, d.bgG, d.bgB, d.bgAlpha = r, g, b, a
							end
							ApplyDetach(u)
						end,
					},
					iconHeader = { order = 10, type = "header", name = "Icon Overlays" },
					showCastIcon = {
						order = 11,
						type = "toggle",
						name = "Cast Icon",
						desc = "Show the spell icon in the portrait while this unit is casting or channeling.",
						disabled = dis,
						get = function()
							local d = udb()
							return d and d.showCastIcon
						end,
						set = function(_, v)
							local d = udb()
							if d then d.showCastIcon = v end
						end,
					},
					useClassIcon = {
						order = 12,
						type = "toggle",
						name = "Class / Spec Icon",
						desc = u == "target" and "Show the target's class icon when they are a player. NPCs use the normal portrait."
							or "Show your class icon when not casting.",
						disabled = dis,
						get = function()
							local d = udb()
							return d and d.useClassIcon
						end,
						set = function(_, v)
							local d = udb()
							if d then d.useClassIcon = v end
							RefreshOverlay(u)
						end,
					},
				},
			}

			-- Stance icon is player-only
			if u == "player" then
				grp.args.showStanceIcon = {
					order = 13,
					type = "toggle",
					name = "Stance / Form Icon",
					desc = "Show your current shapeshift form or stance icon when active.",
					disabled = dis,
					get = function()
						local d = udb()
						return d and d.showStanceIcon
					end,
					set = function(_, v)
						local d = udb()
						if d then d.showStanceIcon = v end
						RefreshOverlay(u)
					end,
				}
			end

			args.detachedPortraits.args[u] = grp
			order = order + 1
		end
	end,
})
