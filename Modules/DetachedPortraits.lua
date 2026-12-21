local E, L, V, P, G = unpack(ElvUI)
local VT = E:GetModule("ValuTools")

local UnitExists = UnitExists
local InCombatLockdown = InCombatLockdown
local rad = rad
local IsUnitModelReadyForUI = IsUnitModelReadyForUI
local UnitIsConnected = UnitIsConnected
local UnitIsVisible = UnitIsVisible
local IsInInstance = IsInInstance

----------------------------------------------------------------
-- Defaults
----------------------------------------------------------------
P.ValuTools.detachedPortraits = {
	player = {
		enable = false,
		style = "3D", -- "3D" = live PlayerModel, "2D" = flat SetPortraitTexture icon
		width = 64,
		height = 64,
		strata = "LOW",
		bgR = 0,
		bgG = 0,
		bgB = 0,
		bgAlpha = 0.8,
		showCastIcon = true,
		showStanceIcon = true,
		-- Camera: SetPortraitZoom(1) frames the face, then SetCamDistanceScale
		-- fine-tunes distance.  1.0 = tight portrait, higher = further back.
		camScale = 1.0,
		camYOffset = 0.0, -- SetViewTranslation Y (ElvUI units, ×100 internally)
		rotation = 0.0, -- model yaw in degrees
	},
	target = {
		enable = false,
		style = "3D",
		instance2D = true, -- 3D enemy models are withheld inside instances; fall back to 2D there
		width = 64,
		height = 64,
		strata = "LOW",
		bgR = 0,
		bgG = 0,
		bgB = 0,
		bgAlpha = 0.8,
		showCastIcon = true,
		camScale = 1.0,
		camYOffset = 0.0,
		rotation = 0.0,
	},
}

----------------------------------------------------------------
-- Locals
----------------------------------------------------------------
-- This module renders its OWN PlayerModel per unit.  It never borrows ElvUI's
-- oUF Portrait element, so nothing here calls the protected secure-frame rebuild
-- on the display path — the 3D portrait works in combat AND inside instances.
--
-- The only protected operation left is hiding ElvUI's built-in portrait (so the
-- unit frame's health/power bars reclaim its width).  That is a one-time layout
-- change done via UF:CreateAndUpdateUF, deferred out of combat.  Our model shows
-- regardless of whether that deferral has run yet.
local anchors = {} -- [unit] = mover anchor frame
local models = {} -- [unit] = our PlayerModel child of the anchor (3D style)
local portTextures = {} -- [unit] = flat portrait Texture child of the anchor (2D style)
local ovFrames = {} -- [unit] = overlay container
local overlays = {} -- [unit] = icon Texture inside ovFrames
local savedPortraitEnable = {} -- [unit] = ElvUI portrait.enable saved before we hid it
local pendingUFUpdate = {} -- [unit] = true when CreateAndUpdateUF was deferred out of combat

local MoverInfo = {
	player = { key = "VTPlayerPortraitMover", label = "ValuTools: Player Portrait" },
	target = { key = "VTTargetPortraitMover", label = "ValuTools: Target Portrait" },
}

local UF_NAMES = { player = "ElvUF_Player", target = "ElvUF_Target" }

----------------------------------------------------------------
-- Helpers
----------------------------------------------------------------
local function GetDB(unit)
	local db = E.db.ValuTools
		and E.db.ValuTools.detachedPortraits
		and E.db.ValuTools.detachedPortraits[unit]
	if not db then return nil end
	if db.showCastIcon == nil then db.showCastIcon = true end
	if db.showStanceIcon == nil then db.showStanceIcon = (unit == "player") end
	if db.camScale == nil then db.camScale = 1.0 end
	if db.camYOffset == nil then db.camYOffset = 0.0 end
	if db.rotation == nil then db.rotation = 0.0 end
	if db.style == nil then db.style = "3D" end
	if db.instance2D == nil then db.instance2D = (unit == "target") end
	return db
end

-- The style actually rendered right now.  A 3D target inside an instance renders
-- an empty square (Blizzard withholds the enemy's model there — ElvUI's own 3D
-- portrait is blank too), so the target silently falls back to the 2D icon, which
-- SetPortraitTexture still fills for secret units.
local function EffectiveStyle(unit)
	local db = GetDB(unit)
	if not db then return "3D" end
	if db.style == "2D" then return "2D" end
	if unit == "target" and db.instance2D and IsInInstance() then return "2D" end
	return "3D"
end

local function GetSpellIconTexByID(spellID)
	if not spellID then return nil end
	local ok, tex = pcall(C_Spell.GetSpellTexture, spellID)
	if ok and tex ~= nil then return tex end
	local ok2, tex2 = pcall(GetSpellTexture, spellID)
	if ok2 and tex2 ~= nil then return tex2 end
	local ok3, _, _, tex3 = pcall(GetSpellInfo, spellID)
	if ok3 and tex3 ~= nil then return tex3 end
	return nil
end
local GetSpellIconTex = GetSpellIconTexByID

local function GetFormIcon()
	local form = GetShapeshiftForm()
	if not form or form == 0 then return nil end
	local ok, _, _, _, spellID = pcall(GetShapeshiftFormInfo, form)
	if not ok or not spellID then return nil end
	return GetSpellIconTexByID(spellID)
end

----------------------------------------------------------------
-- Model camera + content
----------------------------------------------------------------
-- SetPortraitZoom(1) crops to the face (the standard oUF portrait framing).
-- camScale then adjusts distance; camYOffset pans vertically; rotation yaws.
local function ApplyCameraSettings(model, unit)
	local db = GetDB(unit)
	local scale = db and db.camScale or 1.0
	local yOffset = db and db.camYOffset or 0.0
	local rotation = db and db.rotation or 0.0
	pcall(model.SetPortraitZoom, model, 1)
	pcall(model.SetPosition, model, 0, 0, 0)
	pcall(model.SetCamDistanceScale, model, scale)
	pcall(model.SetViewTranslation, model, 0, yOffset * 100)
	pcall(model.SetRotation, model, rad(rotation))
end

-- Load the unit's 3D model into our own PlayerModel.  Faithfully mirrors ElvUI's
-- oUF portrait element (the known-good enemy-model path), which is why enemy
-- targets render here too:
--   * gate on IsUnitModelReadyForUI + visibility + connection.  A freshly
--     targeted enemy's model is still STREAMING IN and is not ready on the first
--     call; SetUnit then would render nothing (the "empty square").  Show the
--     question-mark model until it's ready — UNIT_MODEL_CHANGED re-fires and
--     re-runs this once the real model has loaded.
--   * set camera BEFORE SetUnit, and call SetUnit LAST (oUF's exact order).
local function RefreshModel(unit)
	local model = models[unit]
	if not model then return end

	local okAvail, isAvailable = pcall(
		function()
			return model:IsVisible()
				and IsUnitModelReadyForUI(unit)
				and UnitIsConnected(unit)
				and UnitIsVisible(unit)
		end
	)
	if not okAvail then isAvailable = false end

	pcall(model.ClearModel, model)
	pcall(model.SetCamDistanceScale, model, isAvailable and 1 or 0.25)
	pcall(model.SetPortraitZoom, model, isAvailable and 1 or 0)
	pcall(model.SetPosition, model, 0, 0, isAvailable and 0 or 0.25)

	if isAvailable then
		pcall(model.SetUnit, model, unit)
		ApplyCameraSettings(model, unit) -- overlay the user's custom distance/pan/yaw
	else
		pcall(model.SetModel, model, [[Interface\Buttons\TalkToMeQuestionMark.m2]])
	end
end

local function CreateModel(unit)
	if models[unit] then return models[unit] end
	local anchor = anchors[unit]
	if not anchor then return nil end
	local m = E.mult
	local model = CreateFrame("PlayerModel", "VT_PortraitModel_" .. unit, anchor)
	model:SetPoint("TOPLEFT", anchor, "TOPLEFT", m, -m)
	model:SetPoint("BOTTOMRIGHT", anchor, "BOTTOMRIGHT", -m, m)
	models[unit] = model

	-- Models load asynchronously; re-apply the camera once geometry is ready.
	model:HookScript("OnModelLoaded", function(self)
		if models[unit] == self then ApplyCameraSettings(self, unit) end
	end)

	return model
end

----------------------------------------------------------------
-- 2D portrait (flat SetPortraitTexture icon)
----------------------------------------------------------------
-- SetPortraitTexture is a pure C texture fill: it never exposes unit identity to
-- Lua, so unlike PlayerModel:SetUnit it MAY still render an enemy icon inside an
-- instance where the unit is secret.  Works in combat too.
local function Create2DPortrait(unit)
	if portTextures[unit] then return portTextures[unit] end
	local anchor = anchors[unit]
	if not anchor then return nil end
	local m = E.mult
	-- ARTWORK layer: below the DIALOG-strata overlay frame, above the backdrop.
	local tex = anchor:CreateTexture("VT_Portrait2D_" .. unit, "ARTWORK")
	tex:SetPoint("TOPLEFT", anchor, "TOPLEFT", m, -m)
	tex:SetPoint("BOTTOMRIGHT", anchor, "BOTTOMRIGHT", -m, m)
	tex:SetTexCoord(0.15, 0.85, 0.15, 0.85) -- crop the default portrait ring (ElvUI value)
	portTextures[unit] = tex
	return tex
end

local function RefreshPortrait2D(unit)
	local tex = portTextures[unit]
	if not tex then return end
	pcall(SetPortraitTexture, tex, unit)
end

-- Style-aware refresh used by events: dispatch to the active portrait type.
local function RefreshPortrait(unit)
	if EffectiveStyle(unit) == "2D" then
		RefreshPortrait2D(unit)
	else
		RefreshModel(unit)
	end
end

-- Show/hide the ACTIVE portrait (used by the cast/stance overlay).  For 3D the
-- model bypasses frame strata, so we drive its alpha; for 2D the DIALOG overlay
-- already covers it, but hide the texture too for cleanliness.
local function SetActivePortraitShown(unit, shown)
	if EffectiveStyle(unit) == "2D" then
		local tex = portTextures[unit]
		if tex then tex:SetShown(shown) end
	else
		local model = models[unit]
		if model then
			model:SetAlpha(shown and 1 or 0)
			pcall(model.SetModelAlpha, model, shown and 1 or 0)
		end
	end
end

----------------------------------------------------------------
-- ElvUI built-in portrait suppression (the only protected path)
----------------------------------------------------------------
local function RebuildUF(unit)
	local UF = E:GetModule("UnitFrames")
	if not UF then return end
	-- CreateAndUpdateUF re-runs a PROTECTED secure state-driver / SetSize build.
	-- Fired from insecure code during combat it is blocked with ADDON_ACTION_BLOCKED
	-- (pcall does NOT catch an action block), so defer to PLAYER_REGEN_ENABLED.
	if InCombatLockdown() then
		pendingUFUpdate[unit] = true
	else
		pcall(UF.CreateAndUpdateUF, UF, unit)
	end
end

-- Disable ElvUI's own portrait so it stops rendering AND the health/power bars
-- reclaim its width (PORTRAIT_WIDTH → 0).  Save the original so we can restore.
local function HideElvUIPortrait(unit)
	local ufdb = E.db.unitframe and E.db.unitframe.units and E.db.unitframe.units[unit]
	if not (ufdb and ufdb.portrait) then return end
	if savedPortraitEnable[unit] == nil then savedPortraitEnable[unit] = ufdb.portrait.enable end
	if ufdb.portrait.enable ~= false then
		ufdb.portrait.enable = false
		RebuildUF(unit)
	end
	-- Best-effort immediate hide so no double portrait flashes if we deferred the
	-- rebuild in combat.  Non-protected; safe to call anytime.
	local uf = _G[UF_NAMES[unit]]
	if uf then
		if uf.Portrait3D then pcall(uf.Portrait3D.Hide, uf.Portrait3D) end
		if uf.Portrait2D then pcall(uf.Portrait2D.Hide, uf.Portrait2D) end
	end
end

local function RestoreElvUIPortrait(unit)
	local ufdb = E.db.unitframe and E.db.unitframe.units and E.db.unitframe.units[unit]
	if ufdb and ufdb.portrait and savedPortraitEnable[unit] ~= nil then
		ufdb.portrait.enable = savedPortraitEnable[unit]
		savedPortraitEnable[unit] = nil
		RebuildUF(unit)
	end
end

----------------------------------------------------------------
-- Overlay management (cast / stance icon over the model)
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
	-- Hide the active portrait so the icon is unobstructed (3D bypasses strata).
	SetActivePortraitShown(unit, false)
	ovf:Show()
end

local function HideOverlay(unit)
	local ovf = ovFrames[unit]
	if ovf then ovf:Hide() end
	SetActivePortraitShown(unit, true)
end

local function RefreshOverlay(unit)
	local db = GetDB(unit)
	if not db or not db.enable then
		HideOverlay(unit)
		return
	end

	if db.showCastIcon then
		local castSpellID
		local ok1, _, _, _, _, _, _, _, _, sid1 = pcall(UnitCastingInfo, unit)
		if ok1 and sid1 ~= nil then castSpellID = sid1 end
		if castSpellID == nil then
			local ok2, _, _, _, _, _, _, _, sid2 = pcall(UnitChannelInfo, unit)
			if ok2 and sid2 ~= nil then castSpellID = sid2 end
		end
		if castSpellID ~= nil then
			local tex = GetSpellIconTex(castSpellID)
			if tex ~= nil then
				ShowOverlay(unit, tex, false)
				return
			end
		end
	end

	if unit == "player" and db.showStanceIcon then
		local icon = GetFormIcon()
		if icon ~= nil then
			ShowOverlay(unit, icon, false)
			return
		end
	end

	HideOverlay(unit)
end

local function OnCastStart(unit, spellID)
	local db = GetDB(unit)
	if not db or not db.enable or not db.showCastIcon then return end
	local anchor = anchors[unit]
	if not anchor or not anchor:IsShown() then return end

	local tex = GetSpellIconTex(spellID)
	if tex == nil then
		local castSpellID
		local ok1, _, _, _, _, _, _, _, _, sid1 = pcall(UnitCastingInfo, unit)
		if ok1 and sid1 ~= nil then castSpellID = sid1 end
		if castSpellID == nil then
			local ok2, _, _, _, _, _, _, _, sid2 = pcall(UnitChannelInfo, unit)
			if ok2 and sid2 ~= nil then castSpellID = sid2 end
		end
		if castSpellID ~= nil then tex = GetSpellIconTex(castSpellID) end
	end

	if tex ~= nil then ShowOverlay(unit, tex, false) end
end

local function OnCastEnd(unit)
	C_Timer.After(0, function() RefreshOverlay(unit) end)
end

----------------------------------------------------------------
-- Anchor / module update
----------------------------------------------------------------
local function Update(unit)
	local db = GetDB(unit)
	local anchor = anchors[unit]
	if not anchor then return end

	if db and db.enable then
		anchor:SetSize(E:Scale(db.width), E:Scale(db.height))
		anchor:SetFrameStrata(db.strata)
		anchor:SetBackdropColor(db.bgR or 0, db.bgG or 0, db.bgB or 0, db.bgAlpha or 0.8)
		anchor:SetBackdropBorderColor(unpack(E.media.bordercolor))

		local is2D = EffectiveStyle(unit) == "2D"
		if is2D then
			Create2DPortrait(unit)
			if models[unit] then models[unit]:Hide() end
		else
			CreateModel(unit)
			if portTextures[unit] then portTextures[unit]:Hide() end
		end
		HideElvUIPortrait(unit)

		if unit == "target" and not UnitExists("target") then
			anchor:Hide()
			HideOverlay(unit)
		else
			anchor:Show()
			if is2D then
				portTextures[unit]:Show()
				RefreshPortrait2D(unit)
			else
				if models[unit] then models[unit]:Show() end
				RefreshModel(unit)
			end
			RefreshOverlay(unit)
		end
	else
		RestoreElvUIPortrait(unit)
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
		local blankTex = E.media.blankTex or "Interface\\Buttons\\WHITE8X8"

		for unit, info in pairs(MoverInfo) do
			local anchor =
				CreateFrame("Frame", "VT_Portrait_" .. unit, E.UIParent, "BackdropTemplate")
			anchor:SetSize(64, 64)
			anchor:SetPoint("CENTER", E.UIParent, "CENTER", unit == "player" and -300 or 300, 0)
			anchor:Hide()

			-- ElvUI-style border + background.
			anchor:SetBackdrop({
				bgFile = blankTex,
				edgeFile = blankTex,
				edgeSize = E.mult,
				insets = { left = E.mult, right = E.mult, top = E.mult, bottom = E.mult },
			})
			anchor:SetBackdropColor(0, 0, 0, 0.8)
			anchor:SetBackdropBorderColor(unpack(E.media.bordercolor))

			-- Overlay frame sits at DIALOG strata.  PlayerModel (3D) frames can
			-- render above HIGH-strata 2D frames in WoW 12.x; DIALOG guarantees the
			-- cast/stance icon appears on top of the model.
			local ovFrame = CreateFrame("Frame", "VT_PortraitOverlay_" .. unit, anchor)
			ovFrame:SetAllPoints()
			ovFrame:SetFrameStrata("DIALOG")
			ovFrame:Hide()
			local ovBg = ovFrame:CreateTexture(nil, "BACKGROUND")
			ovBg:SetAllPoints()
			ovBg:SetColorTexture(0.05, 0.05, 0.05, 1)
			local ICON_BORDER = E:Scale(2)
			local ov = ovFrame:CreateTexture(nil, "ARTWORK")
			ov:SetPoint("TOPLEFT", ovFrame, "TOPLEFT", ICON_BORDER, -ICON_BORDER)
			ov:SetPoint("BOTTOMRIGHT", ovFrame, "BOTTOMRIGHT", -ICON_BORDER, ICON_BORDER)
			overlays[unit] = ov
			ovFrames[unit] = ovFrame

			E:CreateMover(anchor, info.key, info.label, nil, nil, nil, "ALL,GENERAL,VALUTOOLS")
			anchors[unit] = anchor
		end

		-- Defer one frame so ElvUI unit frames are fully initialised.
		C_Timer.After(0, function() UpdateAll() end)

		-- Flush any CreateAndUpdateUF calls deferred because we were in combat
		-- (see RebuildUF).  Only the ElvUI-side layout was waiting — our models
		-- have been visible the whole time.
		local combatFrame = CreateFrame("Frame")
		combatFrame:RegisterEvent("PLAYER_REGEN_ENABLED")
		combatFrame:SetScript("OnEvent", function()
			if not next(pendingUFUpdate) then return end
			local UF = E:GetModule("UnitFrames")
			for unit in pairs(pendingUFUpdate) do
				pendingUFUpdate[unit] = nil
				if UF then pcall(UF.CreateAndUpdateUF, UF, unit) end
			end
		end)

		local ef = CreateFrame("Frame")
		ef:RegisterEvent("PLAYER_TARGET_CHANGED")
		ef:RegisterEvent("UPDATE_SHAPESHIFT_FORM")
		ef:RegisterEvent("PLAYER_ENTERING_WORLD")
		ef:RegisterEvent("UNIT_PORTRAIT_UPDATE")
		ef:RegisterEvent("UNIT_MODEL_CHANGED")
		ef:RegisterEvent("UNIT_CONNECTION")
		ef:RegisterEvent("PORTRAITS_UPDATED")
		-- Global spellcast events: RegisterUnitEvent("...", "player") silently fails in 12.x.
		ef:RegisterEvent("UNIT_SPELLCAST_START")
		ef:RegisterEvent("UNIT_SPELLCAST_STOP")
		ef:RegisterEvent("UNIT_SPELLCAST_SUCCEEDED")
		ef:RegisterEvent("UNIT_SPELLCAST_FAILED")
		ef:RegisterEvent("UNIT_SPELLCAST_INTERRUPTED")
		ef:RegisterEvent("UNIT_SPELLCAST_FAILED_QUIET")
		ef:RegisterEvent("UNIT_SPELLCAST_CHANNEL_START")
		ef:RegisterEvent("UNIT_SPELLCAST_CHANNEL_UPDATE")
		ef:RegisterEvent("UNIT_SPELLCAST_CHANNEL_STOP")
		ef:RegisterEvent("UNIT_SPELLCAST_EMPOWER_START")
		ef:RegisterEvent("UNIT_SPELLCAST_EMPOWER_UPDATE")
		ef:RegisterEvent("UNIT_SPELLCAST_EMPOWER_STOP")

		-- Events whose first argument is the unit they fired for. They fire for EVERY
		-- unit in range (raid members, nameplates...), so anything that isn't one of
		-- our own portrait units is dropped before any closure or timer is created.
		local UNIT_EVENTS = {
			UNIT_PORTRAIT_UPDATE = true,
			UNIT_MODEL_CHANGED = true,
			UNIT_CONNECTION = true,
			UNIT_SPELLCAST_START = true,
			UNIT_SPELLCAST_STOP = true,
			UNIT_SPELLCAST_SUCCEEDED = true,
			UNIT_SPELLCAST_FAILED = true,
			UNIT_SPELLCAST_INTERRUPTED = true,
			UNIT_SPELLCAST_FAILED_QUIET = true,
			UNIT_SPELLCAST_CHANNEL_START = true,
			UNIT_SPELLCAST_CHANNEL_UPDATE = true,
			UNIT_SPELLCAST_CHANNEL_STOP = true,
			UNIT_SPELLCAST_EMPOWER_START = true,
			UNIT_SPELLCAST_EMPOWER_UPDATE = true,
			UNIT_SPELLCAST_EMPOWER_STOP = true,
		}

		local function HandleEvent(event, unit, spellID)
			if event == "PLAYER_TARGET_CHANGED" then
				C_Timer.After(0, function() Update("target") end)
			elseif event == "UPDATE_SHAPESHIFT_FORM" then
				RefreshOverlay("player")
			elseif event == "PLAYER_ENTERING_WORLD" or event == "PORTRAITS_UPDATED" then
				C_Timer.After(0, function() UpdateAll() end)
			elseif
				event == "UNIT_PORTRAIT_UPDATE"
				or event == "UNIT_MODEL_CHANGED"
				or event == "UNIT_CONNECTION"
			then
				-- Reload the affected unit's portrait if we own an anchor for it.
				-- UNIT_PORTRAIT_UPDATE drives 2D; UNIT_MODEL_CHANGED drives 3D.
				local db = GetDB(unit)
				if db and db.enable then RefreshPortrait(unit) end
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
		end

		ef:SetScript("OnEvent", function(_, event, unit, _, spellID)
			if UNIT_EVENTS[event] and (unit == nil or issecretvalue(unit) or not anchors[unit]) then
				return
			end
			local ok, err = pcall(HandleEvent, event, unit, spellID)
			if not ok then
				pcall(E.Print, E, "|cffff0000VT DetachedPortraits:|r " .. tostring(err))
			end
		end)
	end,

	update = UpdateAll,

	options = function(args)
		if not (args.appearance and args.appearance.args) then return end
		args.appearance.args.detachedPortraits = {
			order = 3,
			type = "group",
			name = "Detached Portraits",
			args = {
				header = { order = 0, type = "header", name = "Detached Portraits" },
				desc = {
					order = 1,
					type = "description",
					name = "Renders an independent portrait in a freely moveable window and hides "
						.. "ElvUI's built-in portrait so the health/power bars expand to full width.\n"
						.. "The portrait uses its own model frame, so it keeps working in combat.\n"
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
					style = {
						order = 1.5,
						type = "select",
						name = "Portrait Style",
						desc = "3D shows a live model but is BLANK for enemy targets inside instances "
							.. "(a Blizzard restriction — the unit's model is withheld). "
							.. "2D shows the flat portrait icon and works in more situations.\n"
							.. "The target portrait can switch to 2D automatically while you are in an instance.",
						values = { ["3D"] = "3D Model", ["2D"] = "2D Icon" },
						disabled = dis,
						get = function()
							local d = udb()
							return d and d.style or "3D"
						end,
						set = function(_, v)
							local d = udb()
							if d then d.style = v end
							Update(u)
						end,
					},
					width = {
						order = 2,
						type = "range",
						name = "Width",
						min = 16,
						max = 256,
						step = 0.1,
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
						step = 0.1,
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
						values = {
							BACKGROUND = "Background",
							LOW = "Low",
							MEDIUM = "Medium",
							HIGH = "High",
						},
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
							local anchor = anchors[u]
							if anchor then anchor:SetBackdropColor(r, g, b, a) end
						end,
					},
					camHeader = { order = 6, type = "header", name = "Camera" },
					camScale = {
						order = 7,
						type = "range",
						name = "Camera Distance",
						desc = "Lower = more zoomed in. 1.0 = tight portrait (face). Higher = further back.",
						min = 0.1,
						max = 4.0,
						step = 0.05,
						disabled = dis,
						get = function()
							local d = udb()
							return d and d.camScale or 1.0
						end,
						set = function(_, v)
							local d = udb()
							if d then d.camScale = v end
							local m = models[u]
							if m then ApplyCameraSettings(m, u) end
						end,
					},
					camYOffset = {
						order = 8,
						type = "range",
						name = "Camera Height",
						desc = "Shifts the view up (positive) or down (negative) to fine-tune face centering.",
						min = -5.0,
						max = 5.0,
						step = 0.1,
						disabled = dis,
						get = function()
							local d = udb()
							return d and d.camYOffset or 0.0
						end,
						set = function(_, v)
							local d = udb()
							if d then d.camYOffset = v end
							local m = models[u]
							if m then ApplyCameraSettings(m, u) end
						end,
					},
					rotation = {
						order = 9,
						type = "range",
						name = "Rotation",
						desc = "Yaw the model left/right (degrees).",
						min = -180,
						max = 180,
						step = 1,
						disabled = dis,
						get = function()
							local d = udb()
							return d and d.rotation or 0.0
						end,
						set = function(_, v)
							local d = udb()
							if d then d.rotation = v end
							local m = models[u]
							if m then ApplyCameraSettings(m, u) end
						end,
					},
					iconHeader = { order = 10, type = "header", name = "Icon Overlays" },
					showCastIcon = {
						order = 11,
						type = "toggle",
						name = "Cast Icon",
						desc = "Show the spell icon while this unit is casting or channeling.",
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
				},
			}

			if u == "target" then
				grp.args.instance2D = {
					order = 1.6,
					type = "toggle",
					name = "Use 2D In Instances",
					desc = "Inside dungeons/raids the 3D model of an enemy target is withheld by Blizzard "
						.. "and renders as an empty square. With this on, the target portrait falls back "
						.. "to the 2D icon while you are in an instance and returns to 3D outside.",
					width = "double",
					disabled = function()
						local d = udb()
						return not (d and d.enable) or (d.style == "2D")
					end,
					get = function()
						local d = udb()
						return d and d.instance2D
					end,
					set = function(_, v)
						local d = udb()
						if d then d.instance2D = v end
						Update(u)
					end,
				}
			end

			if u == "player" then
				grp.args.showStanceIcon = {
					order = 12,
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

			args.appearance.args.detachedPortraits.args[u] = grp
			order = order + 1
		end
	end,
})
