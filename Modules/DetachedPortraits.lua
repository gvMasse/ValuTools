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
		showCastIcon = true,
		showStanceIcon = true,
		-- Camera: SetCamDistanceScale where 1.0 = portrait default (face),
		-- 2.0 = ElvUI default (waist).  Lower value = more zoomed in.
		camScale = 1.0,
		camYOffset = 0.0, -- SetViewTranslation Y (ElvUI units, ×100 internally)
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
		showCastIcon = true,
		camScale = 1.0,
		camYOffset = 0.0,
	},
}

----------------------------------------------------------------
-- Locals
----------------------------------------------------------------
local anchors = {} -- [unit] = mover anchor frame
local ovFrames = {} -- [unit] = overlay container
local overlays = {} -- [unit] = icon Texture inside ovFrames
local elvPortraits = {} -- [unit] = ElvUI Portrait3D frame (reparented to anchor)
local suppressHook = {} -- [unit] = true while we call SetPoint ourselves
local portraitHooked = {} -- [unit] = true once hooks are installed (per session)
local portraitAttached = {} -- [unit] = true while Portrait3D lives in our anchor
local savedPortraitDB = {} -- [unit] = { enable = <original> } saved before we mutate ElvUI DB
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
	local db = E.db.ValuTools and E.db.ValuTools.detachedPortraits and E.db.ValuTools.detachedPortraits[unit]
	if not db then return nil end
	if db.showCastIcon == nil then db.showCastIcon = true end
	if db.showStanceIcon == nil then db.showStanceIcon = (unit == "player") end
	if db.camScale == nil then db.camScale = 1.0 end
	if db.camYOffset == nil then db.camYOffset = 0.0 end
	return db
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

local function GetFormIcon()
	local form = GetShapeshiftForm()
	if not form or form == 0 then return nil end
	local ok, _, _, _, spellID = pcall(GetShapeshiftFormInfo, form)
	if not ok or not spellID then return nil end
	return GetSpellIconTexByID(spellID)
end

----------------------------------------------------------------
-- Portrait positioning
----------------------------------------------------------------
local function SetPortraitPosition(unit)
	local portrait = elvPortraits[unit]
	local anchor = anchors[unit]
	if not portrait or not anchor then return end
	local m = E.mult
	suppressHook[unit] = true
	portrait:ClearAllPoints()
	portrait:SetPoint("TOPLEFT", anchor, "TOPLEFT", m, -m)
	portrait:SetPoint("BOTTOMRIGHT", anchor, "BOTTOMRIGHT", -m, m)
	suppressHook[unit] = false
end

----------------------------------------------------------------
-- Content refresh
----------------------------------------------------------------
-- Player-only: override ElvUI's default camera (camDistanceScale=2 → waist).
-- Scale=1.0 = portrait default distance (face).  Lower = closer, higher = farther.
local function ApplyCameraSettings(portrait, unit)
	local db = GetDB(unit)
	local scale = db and db.camScale or 1.0
	local yOffset = db and db.camYOffset or 0.0
	pcall(portrait.SetCamDistanceScale, portrait, scale)
	pcall(portrait.SetViewTranslation, portrait, 0, yOffset * 100)
end

local function RefreshPortraitContent(unit)
	local portrait = elvPortraits[unit]
	if not portrait then return end
	pcall(portrait.SetUnit, portrait, unit)
	ApplyCameraSettings(portrait, unit)
end

----------------------------------------------------------------
-- Attach ElvUI Portrait3D into VT anchor
----------------------------------------------------------------
local function AttachElvUIPortrait(unit)
	-- Fast path: already attached, just ensure position/visibility.
	if portraitAttached[unit] then
		SetPortraitPosition(unit)
		local p = elvPortraits[unit]
		if p then p:Show() end
		return
	end

	local uf = _G[UF_NAMES[unit]]
	if not uf then return end
	-- Portrait3D is a PlayerModel Frame; always exists regardless of portrait setting.
	local portrait = uf.Portrait3D
	if not portrait then return end
	local anchor = anchors[unit]
	if not anchor then return end

	-- Keep portrait.enable = true so the oUF element stays active — this is what
	-- drives SetUnit calls and the PostUpdate that applies camera settings
	-- (SetCamDistanceScale, rotation, etc.).  Setting width = 0 is enough to make
	-- PORTRAIT_WIDTH = 0, so the health/power bars reclaim the full unit frame width
	-- without disabling the element.
	local ufdb = E.db.unitframe and E.db.unitframe.units and E.db.unitframe.units[unit]
	if ufdb and ufdb.portrait then
		savedPortraitDB[unit] = { enable = ufdb.portrait.enable, width = ufdb.portrait.width }
		ufdb.portrait.enable = true -- element must stay active for camera/SetUnit
		ufdb.portrait.width = 0 -- PORTRAIT_WIDTH = 0 → bars expand to full width
	end

	-- Trigger ElvUI to recalculate bar widths (PORTRAIT_WIDTH = 0).
	-- Configure_Portrait will run with USE_PORTRAIT = true, so the element is
	-- enabled and portrait:SetPoint is called — our hook repositions to anchor.
	--
	-- CreateAndUpdateUF re-runs the full frame build, which performs PROTECTED
	-- secure state-driver (SecureStateDriverManager:SetAttribute via oUF SetEnabled)
	-- and SetSize calls.  Fired from our insecure execution during combat (e.g. a
	-- /reload mid-fight, or first-targeting an enemy in combat) those are blocked
	-- with ADDON_ACTION_BLOCKED — and pcall does NOT catch an action block.  So run
	-- it only out of combat; if we're in combat, defer to PLAYER_REGEN_ENABLED.
	local UF = E:GetModule("UnitFrames")
	if UF then
		if InCombatLockdown() then
			pendingUFUpdate[unit] = true
		else
			pcall(UF.CreateAndUpdateUF, UF, unit)
		end
	end

	-- Reparent Portrait3D into our anchor.
	portrait:SetParent(anchor)
	elvPortraits[unit] = portrait
	portraitAttached[unit] = true
	portrait:Show()
	SetPortraitPosition(unit)

	-- portrait.backdrop is a child of Portrait3D and has SetPoint calls that
	-- reference unit-frame elements (Health.backdrop etc.).  After reparenting,
	-- those anchors resolve to the wrong screen position, so hide the backdrop.
	-- The VT anchor's own SetBackdrop provides the visible border instead.
	if portrait.backdrop then portrait.backdrop:Hide() end

	-- Initial model load.
	RefreshPortraitContent(unit)

	-- Install per-frame hooks once.  Re-anchor and re-show if ElvUI repositions
	-- or hides the portrait (e.g. on layout updates or zone transitions).
	if not portraitHooked[unit] then
		portraitHooked[unit] = true

		hooksecurefunc(portrait, "SetPoint", function(self)
			if suppressHook[unit] then return end
			if elvPortraits[unit] ~= self then return end
			C_Timer.After(0, function()
				if elvPortraits[unit] == self then
					SetPortraitPosition(unit)
					self:Show()
				end
			end)
		end)

		hooksecurefunc(portrait, "Hide", function(self)
			if elvPortraits[unit] ~= self then return end
			C_Timer.After(0, function()
				if elvPortraits[unit] == self then self:Show() end
			end)
		end)

		-- Replace PostUpdate so ElvUI's SetCamDistanceScale(2) (waist-origin zoom)
		-- is never called; we drive the camera via ApplyCameraSettings instead.
		local prevPostUpdate = portrait.PostUpdate
		portrait.PostUpdate = function(self, unitArg, hasStateChanged) -- luacheck: ignore 122
			if elvPortraits[unit] ~= self then
				if prevPostUpdate then prevPostUpdate(self, unitArg, hasStateChanged) end
				return
			end
			if not hasStateChanged then return end
			local db = self.db
			if not db or not self.playerModel then return end
			if self.state then ApplyCameraSettings(self, unit) end
			pcall(self.SetDesaturation, self, db.desaturation or 0)
			pcall(self.SetPaused, self, db.paused or false)
		end

		portrait:HookScript("OnModelLoaded", function(self)
			if elvPortraits[unit] ~= self then return end
			ApplyCameraSettings(self, unit)
		end)
	end
end

----------------------------------------------------------------
-- Detach — restore Portrait3D to the ElvUI unit frame
----------------------------------------------------------------
local function DetachElvUIPortrait(unit)
	if not portraitAttached[unit] then return end

	local portrait = elvPortraits[unit]
	local uf = _G[UF_NAMES[unit]]

	if portrait and uf then
		portrait:SetParent(uf)
		if portrait.backdrop then portrait.backdrop:Show() end
		portrait:Hide() -- ElvUI will re-show it via its own Configure_Portrait
	end

	elvPortraits[unit] = nil
	portraitAttached[unit] = false

	-- Restore ElvUI's portrait DB state.
	local ufdb = E.db.unitframe and E.db.unitframe.units and E.db.unitframe.units[unit]
	if ufdb and ufdb.portrait and savedPortraitDB[unit] then
		ufdb.portrait.enable = savedPortraitDB[unit].enable
		ufdb.portrait.width = savedPortraitDB[unit].width
		savedPortraitDB[unit] = nil
	end

	-- Rebuild ElvUI layout so bar widths reflect the restored portrait state.
	local UF = E:GetModule("UnitFrames")
	if UF then pcall(UF.CreateAndUpdateUF, UF, unit) end
end

----------------------------------------------------------------
-- Overlay management
----------------------------------------------------------------
local GetSpellIconTex = GetSpellIconTexByID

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
	-- Make the portrait invisible so the icon is unobstructed.
	-- PlayerModel 3D rendering bypasses strata in WoW 12.x; alpha is the only
	-- reliable way to hide it without unloading the model.
	local portrait = elvPortraits[unit]
	if portrait then
		portrait:SetAlpha(0)
		pcall(portrait.SetModelAlpha, portrait, 0)
	end
	ovf:Show()
end

local function HideOverlay(unit)
	local ovf = ovFrames[unit]
	if ovf then ovf:Hide() end
	-- Restore portrait visibility.
	local portrait = elvPortraits[unit]
	if portrait then
		portrait:SetAlpha(1)
		pcall(portrait.SetModelAlpha, portrait, 1)
	end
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
		anchor:SetSize(db.width, db.height)
		anchor:SetFrameStrata(db.strata)
		anchor:SetBackdropColor(db.bgR or 0, db.bgG or 0, db.bgB or 0, db.bgAlpha or 0.8)
		anchor:SetBackdropBorderColor(unpack(E.media.bordercolor))

		AttachElvUIPortrait(unit)

		if unit == "target" and not UnitExists("target") then
			anchor:Hide()
			HideOverlay(unit)
		else
			anchor:Show()
			RefreshOverlay(unit)
		end
	else
		DetachElvUIPortrait(unit)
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
			local anchor = CreateFrame("Frame", "VT_Portrait_" .. unit, E.UIParent, "BackdropTemplate")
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
			-- render above HIGH-strata 2D frames in WoW 12.x; DIALOG is required
			-- to guarantee the cast/stance icon appears on top of the model.
			local ovFrame = CreateFrame("Frame", "VT_PortraitOverlay_" .. unit, anchor)
			ovFrame:SetAllPoints()
			ovFrame:SetFrameStrata("DIALOG")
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

		-- Defer one frame so ElvUI unit frames are fully initialised.
		C_Timer.After(0, function() UpdateAll() end)

		-- Flush any CreateAndUpdateUF calls that were deferred because we were in
		-- combat (see AttachElvUIPortrait).  Forcing a full re-attach re-runs the
		-- now-safe protected build and re-applies our reparent/positioning.
		local combatFrame = CreateFrame("Frame")
		combatFrame:RegisterEvent("PLAYER_REGEN_ENABLED")
		combatFrame:SetScript("OnEvent", function()
			for unit in pairs(pendingUFUpdate) do
				pendingUFUpdate[unit] = nil
				portraitAttached[unit] = nil -- force full re-attach so the deferred update runs
				Update(unit)
			end
		end)

		local ef = CreateFrame("Frame")
		ef:RegisterEvent("PLAYER_TARGET_CHANGED")
		ef:RegisterEvent("UPDATE_SHAPESHIFT_FORM")
		ef:RegisterEvent("PLAYER_ENTERING_WORLD")
		ef:RegisterEvent("UNIT_PORTRAIT_UPDATE")
		ef:RegisterEvent("UNIT_MODEL_CHANGED")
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

		ef:SetScript("OnEvent", function(_, event, unit, _, spellID)
			local ok, err = pcall(function()
				if event == "PLAYER_TARGET_CHANGED" then
					C_Timer.After(0, function()
						RefreshPortraitContent("target")
						Update("target")
					end)
				elseif event == "UPDATE_SHAPESHIFT_FORM" then
					RefreshOverlay("player")
				elseif event == "PLAYER_ENTERING_WORLD" then
					C_Timer.After(0, function()
						for u in pairs(MoverInfo) do
							RefreshPortraitContent(u)
						end
						UpdateAll()
					end)
				elseif event == "UNIT_PORTRAIT_UPDATE" or event == "UNIT_MODEL_CHANGED" then
					-- Keep portrait content fresh while the element is disabled for layout reasons.
					if anchors[unit] then RefreshPortraitContent(unit) end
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
			if not ok then pcall(E.Print, E, "|cffff0000VT DetachedPortraits:|r " .. tostring(err)) end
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
					name = "Detaches ElvUI's 3D portrait from the unit frame into a freely moveable window.\n"
						.. "Health and power bars expand to full width automatically when the portrait is detached.\n"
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
							local anchor = anchors[u]
							if anchor then anchor:SetBackdropColor(r, g, b, a) end
						end,
					},
					camHeader = { order = 6, type = "header", name = "Camera" },
					camScale = {
						order = 7,
						type = "range",
						name = "Camera Distance",
						desc = "Lower = more zoomed in. 1.0 = portrait default (face). 2.0 = ElvUI default (waist).",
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
							local p = elvPortraits[u]
							if p then ApplyCameraSettings(p, u) end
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
							local p = elvPortraits[u]
							if p then ApplyCameraSettings(p, u) end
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

			args.detachedPortraits.args[u] = grp
			order = order + 1
		end
	end,
})
