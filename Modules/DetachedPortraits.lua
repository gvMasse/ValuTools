local E, L, V, P, G = unpack(ElvUI)
local VT = E:GetModule("ValuTools")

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
		useClassIcon = true, -- show spec icon when not casting (stance takes priority)
		showStanceIcon = true, -- show form/stance icon when active (overrides spec)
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
local portraits = {} -- [unit] = PlayerModel frame (3D animated)
local overlays = {} -- [unit] = overlay icon Texture (inside ovFrames)
local ovFrames = {} -- [unit] = overlay container Frame (shown/hidden as a unit)

local MoverInfo = {
	player = { key = "VTPlayerPortraitMover", label = "ValuTools: Player Portrait" },
	target = { key = "VTTargetPortraitMover", label = "ValuTools: Target Portrait" },
}

----------------------------------------------------------------
-- Helpers
----------------------------------------------------------------
local function GetDB(unit)
	local db = E.db.ValuTools and E.db.ValuTools.detachedPortraits and E.db.ValuTools.detachedPortraits[unit]
	if not db then return nil end
	if db.showCastIcon == nil then db.showCastIcon = true end
	if db.useClassIcon == nil then db.useClassIcon = (unit == "target") end
	if db.showStanceIcon == nil then db.showStanceIcon = (unit == "player") end
	return db
end

local function GetSpellIconTexByID(spellID)
	if not spellID then return nil end
	-- Use ~= nil instead of truthiness check: spell textures are often secret
	-- numeric fileDataIDs, and `if secretNum then` throws in WoW 12.x.
	local ok, tex = pcall(C_Spell.GetSpellTexture, spellID)
	if ok and tex ~= nil then return tex end
	local ok2, tex2 = pcall(GetSpellTexture, spellID)
	if ok2 and tex2 ~= nil then return tex2 end
	-- Last resort: GetSpellInfo icon (3rd return)
	local ok3, _, _, tex3 = pcall(GetSpellInfo, spellID)
	if ok3 and tex3 ~= nil then return tex3 end
	return nil
end

local function GetFormIcon()
	local form = GetShapeshiftForm()
	-- form returns 0 when no form is active; GetShapeshiftFormInfo(0) throws.
	if not form or form == 0 then return nil end
	-- pcall guards against any invalid form index
	local ok, _, _, _, spellID = pcall(GetShapeshiftFormInfo, form)
	if not ok or not spellID then return nil end
	return GetSpellIconTexByID(spellID)
end

local function GetPlayerSpecIcon()
	local specIndex = GetSpecialization()
	if not specIndex then return nil end
	local _, _, _, icon = GetSpecializationInfo(specIndex)
	return icon -- numeric fileID
end

local function GetTargetSpecIcon()
	if not UnitIsPlayer("target") then return nil end
	local ok, specID = pcall(GetInspectSpecialization, "target")
	if ok and specID and specID > 0 then
		local ok2, _, _, _, icon = pcall(GetSpecializationInfoByID, specID)
		if ok2 and icon then return icon end
	end
	return nil
end

local function GetClassAtlas(unit)
	local _, classFile = UnitClass(unit)
	if not classFile then return nil end
	return "classicon-" .. classFile
end

----------------------------------------------------------------
-- Portrait update — 3D PlayerModel, never touches ElvUF
----------------------------------------------------------------
local function UpdatePortraitModel(unit)
	local model = portraits[unit]
	if not model then return end
	local db = GetDB(unit)
	if not db or not db.enable then return end
	if unit == "target" and not UnitExists("target") then return end
	pcall(model.SetUnit, model, unit)
end

----------------------------------------------------------------
-- Overlay management
----------------------------------------------------------------
local function ShowOverlay(unit, texture, useAtlas)
	local ov = overlays[unit]
	local ovf = ovFrames[unit]
	if not ov or not ovf then return end
	if useAtlas then
		ov:SetAtlas(texture)
	else
		ov:SetTexture(texture)
		ov:SetTexCoord(unpack(E.TexCoords or { 0.08, 0.92, 0.08, 0.92 }))
	end
	-- Hide the 3D model: PlayerModel always renders above 2D frames in WoW
	local model = portraits[unit]
	if model then model:Hide() end
	ovf:Show()
end

local function HideOverlay(unit)
	local ovf = ovFrames[unit]
	if ovf then ovf:Hide() end
	-- Restore 3D model when no overlay is active
	local model = portraits[unit]
	if model then model:Show() end
end

local function RefreshOverlay(unit)
	local db = GetDB(unit)
	if not db or not db.enable then
		HideOverlay(unit)
		return
	end

	-- Priority 0: active cast / channel (highest — overrides form/spec icons).
	-- Checking here ensures that UPDATE_SHAPESHIFT_FORM or similar events fired
	-- while the unit is channeling do NOT replace the cast overlay.
	if db.showCastIcon then
		local castSpellID
		local ok1, _, _, _, _, _, _, _, _, sid1 = pcall(UnitCastingInfo, unit)
		if ok1 and sid1 ~= nil then castSpellID = sid1 end
		if not castSpellID then
			local ok2, _, _, _, _, _, _, _, sid2 = pcall(UnitChannelInfo, unit)
			if ok2 and sid2 ~= nil then castSpellID = sid2 end
		end
		if castSpellID then
			local tex = GetSpellIconTexByID(castSpellID)
			if tex ~= nil then
				ShowOverlay(unit, tex, false)
				return
			end
		end
	end

	if unit == "player" then
		-- Priority 1: stance / form icon
		if db.showStanceIcon then
			local icon = GetFormIcon()
			if icon ~= nil then
				ShowOverlay(unit, icon, false)
				return
			end
		end
		-- Priority 2: spec icon (fallback: class atlas)
		if db.useClassIcon then
			local specIcon = GetPlayerSpecIcon()
			if specIcon ~= nil then
				ShowOverlay(unit, specIcon, false)
				return
			end
			local atlas = GetClassAtlas("player")
			if atlas ~= nil then
				ShowOverlay(unit, atlas, true)
				return
			end
		end
		HideOverlay(unit)
	elseif unit == "target" then
		if not UnitExists("target") then
			HideOverlay(unit)
			return
		end
		if db.useClassIcon and UnitIsPlayer("target") then
			-- Try spec icon first (requires prior inspection), fallback class atlas
			local specIcon = GetTargetSpecIcon()
			if specIcon ~= nil then
				ShowOverlay(unit, specIcon, false)
				return
			end
			local atlas = GetClassAtlas("target")
			if atlas ~= nil then
				ShowOverlay(unit, atlas, true)
				return
			end
		end
		-- NPC or useClassIcon off: hide overlay so portrait shows through
		HideOverlay(unit)
	end
end

-- Alias: GetSpellIconTexByID is defined earlier (before GetFormIcon) so it can be
-- used as a forward reference.  All callers below use this alias.
local GetSpellIconTex = GetSpellIconTexByID

local function OnCastStart(unit, spellID)
	local db = GetDB(unit)
	if not db or not db.enable or not db.showCastIcon then return end
	local anchor = anchors[unit]
	if not anchor or not anchor:IsShown() then return end

	-- Try the event-provided spellID first.
	local tex = GetSpellIconTex(spellID)

	-- Fallback: query UnitCastingInfo / UnitChannelInfo when spellID is 0 or the
	-- icon lookup fails (can happen for some channeled spells in 12.x).
	if tex == nil then
		local castSpellID
		local ok1, _, _, _, _, _, _, _, _, sid1 = pcall(UnitCastingInfo, unit)
		if ok1 and sid1 then castSpellID = sid1 end
		if not castSpellID then
			local ok2, _, _, _, _, _, _, _, sid2 = pcall(UnitChannelInfo, unit)
			if ok2 and sid2 then castSpellID = sid2 end
		end
		if castSpellID then tex = GetSpellIconTex(castSpellID) end
	end

	if tex ~= nil then ShowOverlay(unit, tex, false) end
end

local function OnCastEnd(unit)
	-- Defer by one frame: in WoW 12.x, UNIT_SPELLCAST_STOP can fire before
	-- UnitCastingInfo/UnitChannelInfo clears its state, causing the overlay to
	-- remain stuck. By the next OnUpdate tick the cast state is definitively gone.
	C_Timer.After(0, function() RefreshOverlay(unit) end)
end

----------------------------------------------------------------
-- Anchor show / hide
----------------------------------------------------------------
local function Update(unit)
	local db = GetDB(unit)
	local anchor = anchors[unit]
	if not anchor then return end

	if db and db.enable then
		anchor:SetSize(db.width, db.height)
		anchor:SetFrameStrata(db.strata)
		if anchor.bg then anchor.bg:SetColorTexture(db.bgR or 0, db.bgG or 0, db.bgB or 0, db.bgAlpha or 0.8) end

		if unit == "target" and not UnitExists("target") then
			anchor:Hide()
			HideOverlay(unit)
		else
			anchor:Show()
			UpdatePortraitModel(unit)
			RefreshOverlay(unit)
		end
	else
		anchor:Hide()
		HideOverlay(unit)
	end
end

local function UpdateAll()
	for unit in pairs(MoverInfo) do
		Update(unit)
	end
end

----------------------------------------------------------------
-- Register
----------------------------------------------------------------
VT:RegisterSubModule({
	init = function()
		for unit, info in pairs(MoverInfo) do
			local anchor = CreateFrame("Frame", "VT_Portrait_" .. unit, E.UIParent, "BackdropTemplate")
			anchor:SetSize(64, 64)
			anchor:SetPoint("CENTER", E.UIParent, "CENTER", unit == "player" and -300 or 300, 0)

			local bg = anchor:CreateTexture(nil, "BACKGROUND")
			bg:SetAllPoints()
			bg:SetColorTexture(0, 0, 0, 0.8)
			anchor.bg = bg

			-- 1px border lines around the portrait
			local function MakeBorderLine()
				local t = anchor:CreateTexture(nil, "OVERLAY", nil, 7)
				t:SetColorTexture(0, 0, 0, 1)
				return t
			end
			local bTop = MakeBorderLine()
			bTop:SetHeight(1)
			bTop:SetPoint("TOPLEFT", anchor, "TOPLEFT", 0, 0)
			bTop:SetPoint("TOPRIGHT", anchor, "TOPRIGHT", 0, 0)
			local bBot = MakeBorderLine()
			bBot:SetHeight(1)
			bBot:SetPoint("BOTTOMLEFT", anchor, "BOTTOMLEFT", 0, 0)
			bBot:SetPoint("BOTTOMRIGHT", anchor, "BOTTOMRIGHT", 0, 0)
			local bL = MakeBorderLine()
			bL:SetWidth(1)
			bL:SetPoint("TOPLEFT", anchor, "TOPLEFT", 0, 0)
			bL:SetPoint("BOTTOMLEFT", anchor, "BOTTOMLEFT", 0, 0)
			local bR = MakeBorderLine()
			bR:SetWidth(1)
			bR:SetPoint("TOPRIGHT", anchor, "TOPRIGHT", 0, 0)
			bR:SetPoint("BOTTOMRIGHT", anchor, "BOTTOMRIGHT", 0, 0)

			-- 3D animated portrait model (1px inset from border)
			local model = CreateFrame("PlayerModel", "VT_PortraitModel_" .. unit, anchor)
			model:SetPoint("TOPLEFT", anchor, "TOPLEFT", 1, -1)
			model:SetPoint("BOTTOMRIGHT", anchor, "BOTTOMRIGHT", -1, 1)
			-- Match ElvUI's 3D portrait zoom level
			model:SetPortraitZoom(1)
			portraits[unit] = model

			-- Overlay frame (HIGH strata) for cast/class/form icons
			-- Shows a dark border (background) with the icon inset inside it
			local ovFrame = CreateFrame("Frame", "VT_PortraitOverlay_" .. unit, anchor)
			ovFrame:SetAllPoints()
			ovFrame:SetFrameStrata("HIGH")
			ovFrame:Hide()
			local ovBg = ovFrame:CreateTexture(nil, "BACKGROUND")
			ovBg:SetAllPoints()
			ovBg:SetColorTexture(0.05, 0.05, 0.05, 1)
			local ICON_BORDER = 2
			local ov = ovFrame:CreateTexture(nil, "ARTWORK")
			ov:SetPoint("TOPLEFT", ovFrame, "TOPLEFT", ICON_BORDER, -ICON_BORDER)
			ov:SetPoint("BOTTOMRIGHT", ovFrame, "BOTTOMRIGHT", -ICON_BORDER, ICON_BORDER)
			overlays[unit] = ov
			ovFrames[unit] = ovFrame

			E:CreateMover(anchor, info.key, info.label, nil, nil, nil, "ALL,GENERAL,VALUTOOLS")
			anchors[unit] = anchor
		end

		local ef = CreateFrame("Frame")
		ef:RegisterEvent("PLAYER_TARGET_CHANGED")
		ef:RegisterEvent("UPDATE_SHAPESHIFT_FORM")
		ef:RegisterEvent("PLAYER_SPECIALIZATION_CHANGED")
		ef:RegisterEvent("INSPECT_READY")
		ef:RegisterEvent("PLAYER_ENTERING_WORLD")
		ef:RegisterUnitEvent("UNIT_PORTRAIT_UPDATE", "player", "target")
		ef:RegisterUnitEvent("UNIT_MODEL_CHANGED", "player", "target")
		ef:RegisterUnitEvent("UNIT_SPELLCAST_START", "player", "target")
		ef:RegisterUnitEvent("UNIT_SPELLCAST_STOP", "player", "target")
		ef:RegisterUnitEvent("UNIT_SPELLCAST_SUCCEEDED", "player", "target")
		ef:RegisterUnitEvent("UNIT_SPELLCAST_FAILED", "player", "target")
		ef:RegisterUnitEvent("UNIT_SPELLCAST_INTERRUPTED", "player", "target")
		ef:RegisterUnitEvent("UNIT_SPELLCAST_FAILED_QUIET", "player", "target")
		-- Channel and empower events registered separately (multi-unit may silently fail in 12.x)
		for _, u in ipairs({ "player", "target" }) do
			ef:RegisterUnitEvent("UNIT_SPELLCAST_CHANNEL_START", u)
			ef:RegisterUnitEvent("UNIT_SPELLCAST_CHANNEL_UPDATE", u)
			ef:RegisterUnitEvent("UNIT_SPELLCAST_CHANNEL_STOP", u)
			-- Evoker empowered spells
			ef:RegisterUnitEvent("UNIT_SPELLCAST_EMPOWER_START", u)
			ef:RegisterUnitEvent("UNIT_SPELLCAST_EMPOWER_UPDATE", u)
			ef:RegisterUnitEvent("UNIT_SPELLCAST_EMPOWER_STOP", u)
		end

		ef:SetScript("OnEvent", function(_, event, unit, _, spellID)
			local ok, err = pcall(function()
				if event == "PLAYER_TARGET_CHANGED" then
					Update("target")
				elseif event == "UPDATE_SHAPESHIFT_FORM" then
					RefreshOverlay("player")
				elseif event == "PLAYER_SPECIALIZATION_CHANGED" then
					RefreshOverlay("player")
				elseif event == "INSPECT_READY" then
					RefreshOverlay("target")
				elseif event == "PLAYER_ENTERING_WORLD" then
					UpdateAll()
				elseif event == "UNIT_PORTRAIT_UPDATE" or event == "UNIT_MODEL_CHANGED" then
					UpdatePortraitModel(unit)
				elseif
					event == "UNIT_SPELLCAST_START"
					or event == "UNIT_SPELLCAST_CHANNEL_START"
					or event == "UNIT_SPELLCAST_CHANNEL_UPDATE"
					or event == "UNIT_SPELLCAST_EMPOWER_START"
					or event == "UNIT_SPELLCAST_EMPOWER_UPDATE"
				then
					OnCastStart(unit, spellID)
				else
					OnCastEnd(unit)
				end
			end)
			if not ok then E:Print("|cffff0000VT DetachedPortraits:|r " .. tostring(err)) end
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
					name = "Show a standalone portrait for player and/or target anywhere on screen.\n"
						.. "Position each portrait with /moveui → ValuTools: Player/Target Portrait.\n",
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
						name = "Enable",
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
							Update(u)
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
							Update(u)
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
							Update(u)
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
							Update(u)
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
