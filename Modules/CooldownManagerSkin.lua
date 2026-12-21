local E, L, V, P, G = unpack(ElvUI)
local VT = E:GetModule("ValuTools")
local VT_FONT = (E.Libs and E.Libs.LSM and E.Libs.LSM:Fetch("font", "Expressway"))
	or E.media.normFont

----------------------------------------------------------------
-- Defaults
----------------------------------------------------------------
-- Per-viewer icon settings template (copied for each icon viewer)
local ICON_DEFAULTS = {
	skinIcons = true,
	iconSize = 0, -- 0 = Blizzard default
	cdFontSize = 11,
	ctFontSize = 11,
	cdAnchor = "CENTER",
	cdOffsetX = 0,
	cdOffsetY = 0,
	ctAnchor = "BOTTOMRIGHT",
	ctOffsetX = -1,
	ctOffsetY = 1,
	useCustomSpacing = false,
	iconSpacing = 2,
	growDirection = "CENTER_H",
	centeredWrapCount = 0, -- icons per row (CENTER_H) or per column (CENTER_V); 0 = no limit
	centeredExpandDir = "DOWN", -- DOWN/UP for CENTER_H; RIGHT/LEFT for CENTER_V
	centeredRowGap = 2, -- extra px gap between rows (CENTER_H) or columns (CENTER_V)
}

-- Per-viewer bar settings template
local BAR_DEFAULTS = {
	skinBars = true,
	skinIcons = true,
	iconSize = 0,
	barHeight = 0, -- 0 = Blizzard default
	barWidth = 0, -- 0 = Blizzard default
	barNameFontSize = 11,
	barTimerFontSize = 11,
	useCustomSpacing = false,
	iconSpacing = 2,
	moverCorner = "BOTTOMLEFT", -- which corner the mover anchor attaches to (BOTTOM = growing up, TOP = growing down)
	iconSizeMatchBar = false, -- auto-resize icon to match bar height
}

local function CopyTable(t)
	local c = {}
	for k, v in pairs(t) do
		c[k] = v
	end
	return c
end

-- The saved key keeps its old name: renaming it would reset everyone's settings.
P.ValuTools.cooldownCenter = {
	enable = false,
	hidePandemicGlow = true,
	essential = CopyTable(ICON_DEFAULTS),
	utility = CopyTable(ICON_DEFAULTS),
	buffIcon = CopyTable(ICON_DEFAULTS),
	trackedBars = CopyTable(BAR_DEFAULTS),
	externalBars = { -- External Defensives (Blizzard ExternalDefensivesFrame) — icon buttons
		skinIcons = true,
		iconSize = 0,
		moverCorner = "BOTTOMLEFT", -- which corner of ExtDef the mover anchor attaches to
		timerFontSize = 11,
		timerFontColor = { r = 1, g = 1, b = 1 },
		timerAnchor = "CENTER",
		timerOffsetX = 0,
		timerOffsetY = 0,
	},
}

----------------------------------------------------------------
-- Viewer definitions
-- ExternalDefensivesFrame is a Blizzard frame separate from the CDM viewers;
-- it shows buffs cast ON the player by others (Pain Suppression, Rallying Cry, etc).
-- It is skinned independently via SkinExternalDef / ExtDefSetup below.
----------------------------------------------------------------
local VIEWER_DEFS = {
	{
		name = "EssentialCooldownViewer",
		label = "Essential Cooldowns",
		dbKey = "essential",
		isBar = false,
	},
	{
		name = "UtilityCooldownViewer",
		label = "Utility Cooldowns",
		dbKey = "utility",
		isBar = false,
	},
	{ name = "BuffIconCooldownViewer", label = "Tracked Buffs", dbKey = "buffIcon", isBar = false },
	{
		name = "BuffBarCooldownViewer",
		label = "Tracked Bars & External Defensives",
		dbKey = "trackedBars",
		isBar = true,
	},
}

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
-- DB helpers
----------------------------------------------------------------
local function IsEnabled()
	local db = E.db.ValuTools and E.db.ValuTools.cooldownCenter
	return db and db.enable
end

local function ShouldHidePandemicGlow()
	local db = E.db.ValuTools and E.db.ValuTools.cooldownCenter
	return db and db.hidePandemicGlow
end

local function GetViewerDB(dbKey)
	local db = E.db.ValuTools and E.db.ValuTools.cooldownCenter
	if not db then return nil end
	if not db[dbKey] then
		-- Lazy-init missing viewer sub-table
		if dbKey == "trackedBars" then
			db[dbKey] = CopyTable(BAR_DEFAULTS)
		elseif dbKey == "externalBars" then
			db[dbKey] = {
				skinIcons = true,
				iconSize = 0,
				moverCorner = "BOTTOMLEFT",
				timerFontSize = 11,
				timerFontColor = { r = 1, g = 1, b = 1 },
			}
		else
			db[dbKey] = CopyTable(ICON_DEFAULTS)
		end
	end
	return db[dbKey]
end

----------------------------------------------------------------
-- Viewer anchor frames (ElvUI movers)
----------------------------------------------------------------
local viewerAnchors = {} -- [defName] = anchor frame
local extDefAnchor = nil -- mover anchor for ExternalDefensivesFrame
local extDefHooked = false -- whether we've already hooked ExternalDefensivesFrame
-- Style the native countdown timer FontStrings inside a CooldownFrameTemplate.
-- WoW creates these FontStrings lazily on first SetCooldown, so this must be called
-- from the button Update hook (not just at SkinExternalDef time).
local function StyleExtDefCdText(cd)
	if not cd then return end
	local db = GetViewerDB("externalBars")
	if not db then return end
	local font = VT_FONT or "Fonts\\FRIZQT__.TTF"
	local timerSz = db.timerFontSize or 11
	local timerColor = db.timerFontColor
	local timerAnchor = db.timerAnchor or "CENTER"
	local timerOffX = db.timerOffsetX or 0
	local timerOffY = db.timerOffsetY or 0
	for i = 1, cd:GetNumRegions() do
		local region = select(i, cd:GetRegions())
		if region and region.IsObjectType and region:IsObjectType("FontString") then
			region:SetFont(font, timerSz, "OUTLINE")
			if timerColor then
				region:SetTextColor(timerColor.r or 1, timerColor.g or 1, timerColor.b or 1)
			end
			region:ClearAllPoints()
			region:SetPoint(timerAnchor, cd, timerAnchor, timerOffX, timerOffY)
		end
	end
end

local function GetAnchorSize(def)
	local db = GetViewerDB(def.dbKey)
	if def.isBar then
		local bw = db and db.barWidth and db.barWidth > 0 and db.barWidth or 200
		local bh = db and db.barHeight and db.barHeight > 0 and db.barHeight or 20
		return bw, bh
	else
		local sz = db and db.iconSize and db.iconSize > 0 and db.iconSize or 30
		return sz, sz
	end
end

local function ApplyViewerAnchoring()
	for _, def in ipairs(VIEWER_DEFS) do
		local viewer = _G[def.name]
		local anchor = viewerAnchors[def.name]
		if viewer and anchor then
			local w, h = GetAnchorSize(def)

			if def.isBar then
				-- Bar layout is handled by LayoutBars() which directly SetPoints each bar
				-- frame to the anchor. We still pin the viewer here so it doesn't float at
				-- Blizzard's default position (viewer background, if any, stays at anchor).
				local db = GetViewerDB(def.dbKey)
				local corner = (db and db.moverCorner) or "BOTTOMLEFT"
				anchor:SetSize(w, h)
				viewer:ClearAllPoints()
				viewer:SetPoint(corner, anchor, corner, 0, 0)
			else
				anchor:SetSize(w, h)
				viewer:ClearAllPoints()
				viewer:SetPoint("CENTER", anchor, "CENTER", 0, 0)
			end
		end
	end
	-- Anchor ExternalDefensivesFrame to its own mover anchor.
	-- The corner used matches db.moverCorner so the mover represents the first icon.
	if extDefAnchor then
		local extDef = _G.ExternalDefensivesFrame
		if extDef then
			local db = GetViewerDB("externalBars")
			local sz = (db and db.iconSize and db.iconSize > 0 and db.iconSize) or 32
			local corner = (db and db.moverCorner) or "TOPLEFT"
			extDefAnchor:SetSize(sz, sz)
			extDef:ClearAllPoints()
			extDef:SetPoint(corner, extDefAnchor, corner, 0, 0)
		end
	end
end

----------------------------------------------------------------
-- Icon skinning
----------------------------------------------------------------
-- texCoords: crop for the icon art; without it the whole texture is shown
local function SkinIcon(childFrame, texCoords)
	if not childFrame then return end

	if childFrame.Icon then
		if texCoords then
			childFrame.Icon:SetTexCoord(unpack(texCoords))
		else
			childFrame.Icon:SetTexCoord(0, 1, 0, 1)
		end
		if childFrame.Icon.RemoveMaskTexture then
			local mask = childFrame.Icon:GetMaskTexture(1)
			while mask do
				childFrame.Icon:RemoveMaskTexture(mask)
				mask = childFrame.Icon:GetMaskTexture(1)
			end
		end
	end

	for _, region in ipairs({ childFrame:GetRegions() }) do
		if region:IsObjectType("Texture") and region ~= childFrame.Icon then region:SetAlpha(0) end
	end

	if childFrame.CooldownFlash then childFrame.CooldownFlash:SetAlpha(0) end
	if childFrame.DebuffBorder then childFrame.DebuffBorder:SetAlpha(0) end

	if childFrame.Cooldown then
		childFrame.Cooldown:SetSwipeColor(0, 0, 0, 0.8)
		childFrame.Cooldown:SetDrawEdge(false)
		childFrame.Cooldown:SetSwipeTexture("Interface\\Buttons\\WHITE8X8")
		childFrame.Cooldown:ClearAllPoints()
		childFrame.Cooldown:SetPoint("TOPLEFT", childFrame, "TOPLEFT", 0, 0)
		childFrame.Cooldown:SetPoint("BOTTOMRIGHT", childFrame, "BOTTOMRIGHT", 0, 0)
	end

	if not childFrame.vtBorders then
		local anchor = childFrame.Icon or childFrame
		local function MakeLine()
			local t = childFrame:CreateTexture(nil, "OVERLAY", nil, 7)
			t:SetColorTexture(0, 0, 0, 1)
			return t
		end
		local top = MakeLine()
		local bottom = MakeLine()
		local left = MakeLine()
		local right = MakeLine()
		top:SetPoint("TOPLEFT", anchor, "TOPLEFT", 0, 0)
		top:SetPoint("TOPRIGHT", anchor, "TOPRIGHT", 0, 0)
		top:SetHeight(1)
		bottom:SetPoint("BOTTOMLEFT", anchor, "BOTTOMLEFT", 0, 0)
		bottom:SetPoint("BOTTOMRIGHT", anchor, "BOTTOMRIGHT", 0, 0)
		bottom:SetHeight(1)
		left:SetPoint("TOPLEFT", anchor, "TOPLEFT", 0, 0)
		left:SetPoint("BOTTOMLEFT", anchor, "BOTTOMLEFT", 0, 0)
		left:SetWidth(1)
		right:SetPoint("TOPRIGHT", anchor, "TOPRIGHT", 0, 0)
		right:SetPoint("BOTTOMRIGHT", anchor, "BOTTOMRIGHT", 0, 0)
		right:SetWidth(1)
		childFrame.vtBorders = { top = top, bottom = bottom, left = left, right = right }
	end

	VT:ApplySegmentStyle(childFrame)
end

local function ResizeIcons(viewer, db)
	local sz = db and db.iconSize
	if not sz or sz <= 0 then return end
	for _, child in ipairs({ viewer:GetChildren() }) do
		if child and child.Icon then
			child:SetSize(sz, sz)
			if child.Cooldown then child.Cooldown:SetAllPoints(child) end
		end
	end
end

local function SkinViewer(def)
	local db = GetViewerDB(def.dbKey)
	if not db or not db.skinIcons then return end
	local viewer = _G[def.name]
	if not viewer then return end
	for _, child in ipairs({ viewer:GetChildren() }) do
		if child and child.Icon then SkinIcon(child) end
	end
	ResizeIcons(viewer, db)
end

----------------------------------------------------------------
-- Bar viewer skinning
----------------------------------------------------------------
local function SkinBarFrame(childFrame, db)
	if not childFrame then return end
	if not db then return end

	-- Resize the bar frame if custom dimensions are set
	local bh = db.barHeight and db.barHeight > 0 and db.barHeight
	local bw = db.barWidth and db.barWidth > 0 and db.barWidth
	if bh or bw then
		local cw, ch = childFrame:GetSize()
		childFrame:SetSize(bw or cw, bh or ch)
	end

	-- Icon sizing: explicit size OR match bar height
	if childFrame.Icon then
		local effectiveBH = (db.barHeight and db.barHeight > 0 and db.barHeight)
			or (childFrame:GetHeight() > 0 and childFrame:GetHeight())
			or 20
		local iconSz = (db.iconSizeMatchBar and effectiveBH)
			or (db.iconSize and db.iconSize > 0 and db.iconSize)
		if iconSz then
			childFrame.Icon:SetSize(iconSz, iconSz)
			if childFrame.Icon.Icon then
				childFrame.Icon.Icon:ClearAllPoints()
				childFrame.Icon.Icon:SetAllPoints(childFrame.Icon)
			end
		end
	end

	-- Icon skinning runs independently of skinBars so icons look right regardless.
	if childFrame.Icon and db.skinIcons then
		local iconCont = childFrame.Icon
		-- Find the actual icon texture. Bar rows nest it as .Icon.Icon; fall back to
		-- button normal texture if the .Icon field doesn't exist.
		local iconTex = iconCont.Icon
		if iconTex == nil and iconCont.GetNormalTexture then
			iconTex = iconCont:GetNormalTexture()
		end

		if iconTex then
			-- Remove circular mask (WoW 12.x applies one to CDM icons)
			if iconTex.RemoveMaskTexture then
				local mask = iconTex:GetMaskTexture(1)
				while mask do
					iconTex:RemoveMaskTexture(mask)
					mask = iconTex:GetMaskTexture(1)
				end
			end
		end

		-- Read debuff-type color from Blizzard's overlay textures and hide them in one pass.
		-- Protect any vtBorders already on this frame from being zeroed.
		local bR, bG, bB = 0, 0, 0
		for _, region in ipairs({ iconCont:GetRegions() }) do
			if region:IsObjectType("Texture") and region ~= iconTex then
				local vb = iconCont.vtBorders
				local isOurs = vb
					and (
						region == vb.top
						or region == vb.bottom
						or region == vb.left
						or region == vb.right
					)
				if not isOurs then
					local ok, r, g, b = pcall(region.GetVertexColor, region)
					if ok and r and not (issecretvalue and issecretvalue(r)) then
						if r + g + b > 0.5 and not (r > 0.85 and g > 0.85 and b > 0.85) then
							bR, bG, bB = r, g, b
						end
					end
					region:SetAlpha(0)
				end
			end
		end

		-- Create our skin (vtBorders + background); borders are added after the hide loop
		SkinIcon(iconCont, E.TexCoords)

		-- Ensure our borders are visible with the debuff-type color
		if iconCont.vtBorders then
			for _, line in pairs(iconCont.vtBorders) do
				line:SetAlpha(1)
				line:SetColorTexture(bR, bG, bB, 1)
			end
		end

		-- Re-read color on every bar update (frame reuse for a different spell)
		if not childFrame.vtDebuffBorderHooked and childFrame.Update then
			hooksecurefunc(childFrame, "Update", function(self)
				local ic = self.Icon
				if not (ic and ic.vtBorders) then return end
				local iT = ic.Icon or (ic.GetNormalTexture and ic:GetNormalTexture())
				local r, g, b = 0, 0, 0
				for _, region in ipairs({ ic:GetRegions() }) do
					if region:IsObjectType("Texture") and region ~= iT then
						local vb = ic.vtBorders
						if
							not (
								vb
								and (
									region == vb.top
									or region == vb.bottom
									or region == vb.left
									or region == vb.right
								)
							)
						then
							local ok, cr, cg, cb = pcall(region.GetVertexColor, region)
							if ok and cr and not (issecretvalue and issecretvalue(cr)) then
								if
									cr + cg + cb > 0.5
									and not (cr > 0.85 and cg > 0.85 and cb > 0.85)
								then
									r, g, b = cr, cg, cb
								end
							end
						end
					end
				end
				for _, line in pairs(ic.vtBorders) do
					line:SetColorTexture(r, g, b, 1)
				end
			end)
			childFrame.vtDebuffBorderHooked = true
		end
	end

	if not db.skinBars then return end

	local bar = childFrame.Bar
	if not bar then return end

	local stex = bar:GetStatusBarTexture()
	if stex then
		stex:SetTexture(E.media.normTex)
		if stex.ClearTextureSlice then stex:ClearTextureSlice() end
		if stex.SetTextureSliceMode then stex:SetTextureSliceMode(0) end
	end

	for _, region in ipairs({ bar:GetRegions() }) do
		if region:IsObjectType("Texture") then
			local atlas = region.GetAtlas and region:GetAtlas()
			if atlas then region:SetAlpha(0) end
		end
	end

	if not bar.vtBorders then
		local vtBg = bar:CreateTexture(nil, "BACKGROUND")
		vtBg:SetAllPoints()
		vtBg:SetTexture(E.media.blankTex)
		bar.vtBg = vtBg

		local function MakeLine()
			local t = bar:CreateTexture(nil, "OVERLAY", nil, 7)
			t:SetColorTexture(0, 0, 0, 1)
			return t
		end
		local top = MakeLine()
		local bottom = MakeLine()
		local left = MakeLine()
		local right = MakeLine()
		top:SetPoint("TOPLEFT", bar, "TOPLEFT", 0, 0)
		top:SetPoint("TOPRIGHT", bar, "TOPRIGHT", 0, 0)
		top:SetHeight(1)
		bottom:SetPoint("BOTTOMLEFT", bar, "BOTTOMLEFT", 0, 0)
		bottom:SetPoint("BOTTOMRIGHT", bar, "BOTTOMRIGHT", 0, 0)
		bottom:SetHeight(1)
		left:SetPoint("TOPLEFT", bar, "TOPLEFT", 0, 0)
		left:SetPoint("BOTTOMLEFT", bar, "BOTTOMLEFT", 0, 0)
		left:SetWidth(1)
		right:SetPoint("TOPRIGHT", bar, "TOPRIGHT", 0, 0)
		right:SetPoint("BOTTOMRIGHT", bar, "BOTTOMRIGHT", 0, 0)
		right:SetWidth(1)
		bar.vtBorders = { top = top, bottom = bottom, left = left, right = right }
		VT:ApplySegmentStyle(bar)
	end
end

local function StyleBarTexts(childFrame, db)
	if not childFrame or not childFrame.Bar then return end
	local font = VT_FONT or "Fonts\\FRIZQT__.TTF"
	local bar = childFrame.Bar
	if bar.Name then bar.Name:SetFont(font, db.barNameFontSize or 11, "OUTLINE") end
	if bar.Duration then bar.Duration:SetFont(font, db.barTimerFontSize or 11, "OUTLINE") end
end

----------------------------------------------------------------
-- External Defensives (Blizzard ExternalDefensivesFrame)
----------------------------------------------------------------
-- Rate-limits the in-combat diagnostic print below (2026-09-17 rework) -
-- declared here, at FILE scope, not inside SkinExternalDef() itself, since
-- that function is called repeatedly (button.vtUpdateHooked exists precisely
-- because of that) and a local declared inside it would reset the limit on
-- every call instead of actually persisting across the session.
local lastExtDefDiagPrint = 0

local function SkinExternalDef()
	local extDef = _G.ExternalDefensivesFrame
	if not extDef then return end
	local db = GetViewerDB("externalBars")
	if not db then return end

	local sz = db.iconSize and db.iconSize > 0 and db.iconSize

	local auraFrames = extDef.auraFrames
	if not auraFrames then
		-- Fallback: scan AuraContainer children
		local container = extDef.AuraContainer
		if container then
			auraFrames = {}
			for _, child in ipairs({ container:GetChildren() }) do
				if child.Icon then auraFrames[#auraFrames + 1] = child end
			end
		end
	end
	if not auraFrames then return end

	for _, button in ipairs(auraFrames) do
		if not button.isAuraAnchor and button.Icon then
			if db.skinIcons then SkinIcon(button) end
			if sz then
				button:SetSize(sz, sz)
				button.Icon:ClearAllPoints()
				button.Icon:SetAllPoints(button)
			end

			-- Hide Blizzard's native duration text so our vtTimer is the only timer shown.
			--
			-- BUG (fixed): the SetShown-hook approach below (tuned in April, commit 4a41ebc)
			-- only intercepts visibility toggles that go through button.Duration:SetShown()
			-- specifically. Root-caused via dedicated agent investigation (this session):
			-- user reported Blizzard's native text visible again ("on the side of the
			-- icons") alongside our own on-icon vtTimer. The hook itself was confirmed
			-- unchanged and structurally sound - the likely explanation is that some OTHER
			-- Blizzard code path (possibly new/changed since April, given 12.1's broader
			-- history of breaking assumptions about this exact viewer family) shows the
			-- text a way this hook never catches, same bug class as the LossOfControl font
			-- race and DetachedDebuffs' duration-text "doesn't stick" bug elsewhere in this
			-- addon - a hook installed on the ONE call path you saw, bypassed by another.
			--
			-- FIX ATTEMPT (CONFIRMED STILL BROKEN live via /vtcdmextdef, 2026-08-16):
			-- SetHideCountdownNumbers was meant to be a PERSISTENT PROPERTY immune to the
			-- "wrong hook point" bug class - but the live probe confirmed button.Duration
			-- is a plain FontString (objType=FontString, hasSetHideCountdownNumbers=false),
			-- not a Cooldown-type widget, so that call never had anything to attach to and
			-- this fix never actually engaged. The probe also showed IsShown=true despite
			-- vtDurationHooked=true and an unconditional Duration:Hide() on every
			-- button:Update() call (below) - something re-shows it through a call path
			-- neither the SetShown hook nor the per-Update Hide() catches.
			--
			-- FIX: hooksecurefunc binds to a named METHOD, not to "visibility changed" -
			-- Show() and SetShown() are two independently-callable spellings of the same
			-- outcome and must each be hooked separately. Only SetShown was covered
			-- (from April's 4a41ebc); add the same interception on plain Show(), the exact
			-- same "hooked the call path you saw, bypassed by another" bug class this
			-- feature has now hit twice. Root-caused via a dedicated debugger agent citing
			-- the live probe output, not a guess.
			if button.Duration and not button.vtDurationHooked then
				if type(button.Duration.SetHideCountdownNumbers) == "function" then
					pcall(button.Duration.SetHideCountdownNumbers, button.Duration, true)
				end
				hooksecurefunc(button.Duration, "Show", function(self) self:Hide() end)
				hooksecurefunc(button.Duration, "SetShown", function(self, show)
					if show then self:Hide() end
				end)
				button.Duration:Hide()
				button.vtDurationHooked = true
			end

			-- CooldownFrameTemplate drives the swipe animation and native countdown timer.
			-- SetCooldownFromDurationObject is the only reliable way to feed AuraDuration data.
			-- noCooldownCount = true suppresses OmniCC/CooldownCount from adding extra text.
			if not button.vtCooldown then
				local cd = CreateFrame("Cooldown", nil, button, "CooldownFrameTemplate")
				cd:SetAllPoints(button)
				cd:SetDrawEdge(false)
				cd:SetDrawBling(false)
				cd:SetReverse(true)
				cd:SetSwipeColor(0, 0, 0, 0.8)
				cd:SetSwipeTexture("Interface\\Buttons\\WHITE8X8")
				cd.noCooldownCount = true
				button.vtCooldown = cd
			end
			-- Style timer text now; may be a no-op if WoW has not yet lazily created the FontStrings.
			StyleExtDefCdText(button.vtCooldown)

			-- Hook button.Update to drive vtCooldown and re-style the timer text.
			-- WoW creates the countdown FontStrings lazily on first SetCooldown, so
			-- StyleExtDefCdText must run here (not just at SkinExternalDef time).
			if not button.vtUpdateHooked then
				-- BUG (fixed): C_UnitAuras.GetAuraDuration("player", auraInstanceID) used to
				-- be called unguarded here. A secret auraInstanceID (12.x, in instanced
				-- content) makes this throw "GetAuraDuration(): Auras cannot be accessed
				-- when secret while tainted by '<addon>'" - which not only skipped the
				-- SetCooldownFromDurationObject/Clear call below (leaving the countdown text
				-- stuck/missing), but, running uncaught inside Blizzard's own CDM button
				-- Update chain, tainted the REST of that execution tick with
				-- ElvUI_ValuTools - very likely the true source of this session's separately
				-- reported "128x GetAuraDuration()... tainted by 'ElvUI_ValuTools'" cascade
				-- (see CLAUDE.md's AddonTweaks section - two other suspected fixes were
				-- reverted chasing that cascade without confirming they were the cause).
				-- issecretvalue-guard the ID and pcall the read, matching this addon's own
				-- established pattern elsewhere (DetachedDebuffs' Auras_UpdateButton hooks),
				-- and pcall-wrap the whole hook body since it runs inside a Blizzard update
				-- chain, per this file's "Common Patterns" guidance.
				hooksecurefunc(button, "Update", function(self, buttonInfo)
					local ok, err = pcall(function()
						if self.Duration then self.Duration:Hide() end
						if self.vtCooldown then
							local iid = buttonInfo and buttonInfo.auraInstanceID
							local iidSecret = iid ~= nil and issecretvalue(iid)
							local dur
							local durErr
							if
								iid
								and not iidSecret
								and C_UnitAuras
								and C_UnitAuras.GetAuraDuration
							then
								local durOk, d = pcall(C_UnitAuras.GetAuraDuration, "player", iid)
								if durOk then
									dur = d
								else
									durErr = d
								end
							end
							-- REOPENED (2026-08-17): the earlier "confirmed fixed" claim for this
							-- overlay was retracted - a follow-up report says the text specifically
							-- doesn't show WHILE IN COMBAT, matching this codebase's own repeated
							-- combat-vs-out-of-combat secret-value pattern (see this file's own bug
							-- history above).
							--
							-- REWORKED (2026-09-17, direct user request): this used to just CACHE
							-- these fields onto the button (vtLastInCombat/vtLastIidSecret/etc.,
							-- plus a full buttonInfo dump) for the now-removed /vtcdmextdef command
							-- to read on demand. With no slash command left to read them, cache
							-- fields nobody ever looks at again are dead weight - replaced with an
							-- immediate, rate-limited print at the exact moment the failure this
							-- investigation cares about actually happens (an aura instance ID is
							-- present but GetAuraDuration still didn't yield a duration), instead of
							-- either a per-tick spam or a manual on-demand dump.
							--
							-- C_Secrets.ShouldAurasBeSecret() (a global, no-argument restriction
							-- probe) is checked here too - the failure isn't purely a function of
							-- issecretvalue(iid) - GetAuraDuration
							-- can fail more broadly during combat/instance aura restrictions even with
							-- a clean-looking ID.
							if iid and not dur then
								local now = GetTime()
								if now - lastExtDefDiagPrint >= 10 then
									lastExtDefDiagPrint = now
									local restrictedOk, restricted = pcall(
										function()
											return C_Secrets
												and C_Secrets.ShouldAurasBeSecret
												and C_Secrets.ShouldAurasBeSecret()
										end
									)
									VT:DebugPrint(
										"cooldownManagerSkin",
										string.format(
											"|cff33ff99VT CooldownManagerSkin (ext def):|r no duration for an active aura - "
												.. "inCombat=%s iidSecret=%s aurasRestricted=%s durErr=%s",
											tostring(UnitAffectingCombat("player")),
											tostring(iidSecret),
											tostring(restrictedOk and restricted),
											tostring(durErr)
										)
									)
								end
							end
							if dur then
								self.vtCooldown:SetCooldownFromDurationObject(dur)
							else
								self.vtCooldown:Clear()
							end
							StyleExtDefCdText(self.vtCooldown)
						end
					end)
					if not ok then
						VT:DebugPrint(
							"cooldownManagerSkin",
							"|cffff0000VT CooldownManagerSkin (ext def):|r " .. tostring(err)
						)
					end
				end)
				button.vtUpdateHooked = true
			end
		end
	end
end

-- Lazily create the mover anchor for ExternalDefensivesFrame and hook it.
local function ExtDefSetup()
	local extDef = _G.ExternalDefensivesFrame
	if not extDef then return end

	if not extDefAnchor then
		local db = GetViewerDB("externalBars")
		local sz = (db and db.iconSize and db.iconSize > 0 and db.iconSize) or 30
		extDefAnchor = CreateFrame("Frame", "VT_CDV_ExternalDef_Anchor", E.UIParent)
		extDefAnchor:SetSize(sz, sz)
		-- Place anchor at the chosen corner of ExternalDefensivesFrame.
		-- moverCorner controls which corner the anchor attaches to so it represents
		-- the first icon regardless of grow direction (e.g. BOTTOMLEFT for upward growth).
		local corner = (db and db.moverCorner) or "TOPLEFT"
		local isBottom = string.find(corner, "BOTTOM") ~= nil
		local isRight = string.find(corner, "RIGHT") ~= nil
		local x = isRight and extDef:GetRight() or extDef:GetLeft()
		local y = isBottom and extDef:GetBottom() or extDef:GetTop()
		if x and y then
			extDefAnchor:SetPoint(corner, E.UIParent, "BOTTOMLEFT", x, y)
		else
			extDefAnchor:SetPoint("CENTER", E.UIParent, "CENTER", 300, 0)
		end
		E:CreateMover(
			extDefAnchor,
			"VTCdvExternalDefsMover",
			"ValuTools CDM: External Defensives",
			nil,
			nil,
			nil,
			"ALL,GENERAL,VALUTOOLS"
		)
	end

	if not extDefHooked then
		extDef:HookScript("OnShow", function()
			if not IsEnabled() then return end
			C_Timer.After(0, function()
				if IsEnabled() then
					SkinExternalDef()
					ApplyViewerAnchoring()
				end
			end)
		end)
		if extDef.UpdateGridLayout then
			hooksecurefunc(extDef, "UpdateGridLayout", function()
				if not IsEnabled() then return end
				C_Timer.After(0, function()
					if IsEnabled() then SkinExternalDef() end
				end)
			end)
		end
		extDefHooked = true
	end
end

local function SkinBarViewer()
	local db = GetViewerDB("trackedBars")
	local viewer = _G["BuffBarCooldownViewer"]
	if not viewer then return end

	-- Skin bars in main itemFramePool (Tracked Bars section)
	if viewer.itemFramePool then
		for frame in viewer.itemFramePool:EnumerateActive() do
			SkinBarFrame(frame, db)
			if db then StyleBarTexts(frame, db) end
		end
	end

	-- Also skin any direct bar children of the viewer
	for _, child in ipairs({ viewer:GetChildren() }) do
		if child and child.Bar then
			SkinBarFrame(child, db)
			if db then StyleBarTexts(child, db) end
		end
	end
end

----------------------------------------------------------------
-- Icon text styling
----------------------------------------------------------------
local function StyleIconTexts(childFrame, db)
	if not childFrame or not db then return end
	local font = VT_FONT or "Fonts\\FRIZQT__.TTF"
	local cdAnchor = db.cdAnchor or "CENTER"
	local cdX = db.cdOffsetX or 0
	local cdY = db.cdOffsetY or 0
	local ctAnchor = db.ctAnchor or "BOTTOMRIGHT"
	local ctX = db.ctOffsetX or -1
	local ctY = db.ctOffsetY or 1

	if childFrame.Cooldown then
		local cdStyled = false
		for _, region in ipairs({ childFrame.Cooldown:GetRegions() }) do
			if region:GetObjectType() == "FontString" then
				region:SetFont(font, db.cdFontSize or 11, "OUTLINE")
				region:ClearAllPoints()
				region:SetPoint(cdAnchor, childFrame.Cooldown, cdAnchor, cdX, cdY)
				cdStyled = true
				break
			end
		end
		-- WoW creates the timer FontString lazily; try the named field too
		if not cdStyled and childFrame.Cooldown.timer then
			childFrame.Cooldown.timer:SetFont(font, db.cdFontSize or 11, "OUTLINE")
			childFrame.Cooldown.timer:ClearAllPoints()
			childFrame.Cooldown.timer:SetPoint(cdAnchor, childFrame.Cooldown, cdAnchor, cdX, cdY)
		end
	end

	if childFrame.ChargeCount and childFrame.ChargeCount.Current then
		local fs = childFrame.ChargeCount.Current
		local anchor = childFrame.Icon or childFrame
		fs:SetFont(font, db.ctFontSize or 11, "OUTLINE")
		fs:ClearAllPoints()
		fs:SetPoint(ctAnchor, anchor, ctAnchor, ctX, ctY)
	end

	if childFrame.Applications and childFrame.Applications.Applications then
		local fs = childFrame.Applications.Applications
		local anchor = childFrame.Icon or childFrame
		fs:SetFont(font, db.ctFontSize or 11, "OUTLINE")
		fs:ClearAllPoints()
		fs:SetPoint(ctAnchor, anchor, ctAnchor, ctX, ctY)
	end
end

local function StyleAllTexts()
	for _, def in ipairs(VIEWER_DEFS) do
		if not def.isBar then
			local db = GetViewerDB(def.dbKey)
			local viewer = _G[def.name]
			if viewer and db then
				for _, child in ipairs({ viewer:GetChildren() }) do
					if child and child.Cooldown then StyleIconTexts(child, db) end
				end
			end
		end
	end
end

----------------------------------------------------------------
-- Unified icon layout — handles all icon viewers with growth direction.
-- growDirection values: "DOWN", "UP", "RIGHT", "LEFT", "CENTER_H", "CENTER_V"
-- Icons are positioned relative to the viewer's mover anchor when one exists,
-- otherwise relative to the viewer frame itself.
----------------------------------------------------------------
local BUFF_THROTTLE = 0.033
local buffNextUpdate = 0
local vtVisibleIcons = {}
local vtChildScratch = {}

-- PERF (2026-09-10): both LayoutIconViewer (throttled to 30Hz, effectively
-- continuous for as long as the buff-icon viewer is shown) and LayoutBars
-- built an identical anonymous comparator closure on every call. Hoisted to
-- one shared, stateless, module-level function - reused by both.
local function SortByLayoutIndex(a, b) return (a.layoutIndex or 0) < (b.layoutIndex or 0) end

-- PERF (2026-09-15): `{ viewer:GetChildren() }` allocated a fresh temp table
-- every call in a function already careful enough to reuse vtVisibleIcons for
-- its own filtered result one line below - GetChildren()'s raw output was
-- still being repacked fresh each time regardless. A frame's multi-value
-- return is passed on the stack, not boxed into a table, so handing it
-- straight through as this function's OWN varargs costs nothing extra -
-- GetChildren() is still called exactly once; only the copy into `scratch`
-- (a table reused across calls, never allocated here) touches memory.
local function CopyChildrenInto(scratch, ...)
	local n = select("#", ...)
	for i = 1, n do
		scratch[i] = select(i, ...)
	end
	return n
end

local function LayoutIconViewer(def)
	if not IsEnabled() then return end

	local db = GetViewerDB(def.dbKey)
	local viewer = _G[def.name]
	if not viewer then return end

	-- Throttle the buffIcon viewer which is called from OnUpdate.
	if def.dbKey == "buffIcon" then
		local now = GetTime() -- luacheck: ignore 113
		if now < buffNextUpdate then return end
		buffNextUpdate = now + BUFF_THROTTLE
	end

	local growDir = (db and db.growDirection) or "CENTER_H"
	local anchor = viewerAnchors[def.name]
	local ref = anchor or viewer

	wipe(vtVisibleIcons)
	local childCount = CopyChildrenInto(vtChildScratch, viewer:GetChildren())
	for i = 1, childCount do
		local child = vtChildScratch[i]
		if child and child:IsShown() and (child.Icon or child.layoutIndex) then
			vtVisibleIcons[#vtVisibleIcons + 1] = child
		end
	end
	table.sort(vtVisibleIcons, SortByLayoutIndex)

	local count = #vtVisibleIcons
	if count == 0 then return end

	local iconW = vtVisibleIcons[1]:GetWidth()
	local iconH = vtVisibleIcons[1]:GetHeight()
	if iconW <= 0 or iconH <= 0 then return end

	local customSp = db and db.useCustomSpacing and db.iconSpacing
	local xPad = customSp or viewer.childXPadding or 0
	local yPad = customSp or viewer.childYPadding or 0
	local iconLimit = (viewer.iconLimit and viewer.iconLimit > 0) and viewer.iconLimit
		or math.max(count, 1)

	if growDir == "DOWN" then
		for i, frame in ipairs(vtVisibleIcons) do
			local row = math.floor((i - 1) / iconLimit)
			local col = (i - 1) % iconLimit
			frame:ClearAllPoints()
			frame:SetPoint("TOPLEFT", ref, "TOPLEFT", col * (iconW + xPad), -row * (iconH + yPad))
		end
	elseif growDir == "UP" then
		for i, frame in ipairs(vtVisibleIcons) do
			local row = math.floor((i - 1) / iconLimit)
			local col = (i - 1) % iconLimit
			frame:ClearAllPoints()
			frame:SetPoint(
				"BOTTOMLEFT",
				ref,
				"BOTTOMLEFT",
				col * (iconW + xPad),
				row * (iconH + yPad)
			)
		end
	elseif growDir == "RIGHT" then
		for i, frame in ipairs(vtVisibleIcons) do
			frame:ClearAllPoints()
			frame:SetPoint("LEFT", ref, "LEFT", (i - 1) * (iconW + xPad), 0)
		end
	elseif growDir == "LEFT" then
		for i, frame in ipairs(vtVisibleIcons) do
			frame:ClearAllPoints()
			frame:SetPoint("RIGHT", ref, "RIGHT", -(i - 1) * (iconW + xPad), 0)
		end
	elseif growDir == "CENTER_V" then
		-- N icons per column; columns expand right or left from anchor center.
		local wrapCount = (db and db.centeredWrapCount and db.centeredWrapCount > 0)
				and db.centeredWrapCount
			or count
		local expandDir = (db and db.centeredExpandDir) or "RIGHT"
		local colGap = (db and db.centeredRowGap ~= nil) and db.centeredRowGap or xPad
		local numCols = math.ceil(count / wrapCount)
		for colIdx = 1, numCols do
			local colStart = (colIdx - 1) * wrapCount + 1
			local colEnd = math.min(colStart + wrapCount - 1, count)
			local colIcons = colEnd - colStart + 1
			local colH = colIcons * iconH + (colIcons - 1) * yPad
			local startY = math.floor(colH / 2 - iconH / 2)
			local colX = (expandDir == "LEFT") and -((colIdx - 1) * (iconW + colGap))
				or ((colIdx - 1) * (iconW + colGap))
			for idx = colStart, colEnd do
				local frame = vtVisibleIcons[idx]
				frame:ClearAllPoints()
				frame:SetPoint(
					"CENTER",
					ref,
					"CENTER",
					colX,
					startY - (idx - colStart) * (iconH + yPad)
				)
			end
		end
	else -- CENTER_H (default)
		-- N icons per row, each row centered horizontally around the anchor.
		-- Extra rows stack in expandDir (UP = row 2 above, DOWN = row 2 below) from row 1.
		local wrapCount = (db and db.centeredWrapCount and db.centeredWrapCount > 0)
				and db.centeredWrapCount
			or count
		local expandDir = (db and db.centeredExpandDir) or "DOWN"
		local rowGap = (db and db.centeredRowGap ~= nil) and db.centeredRowGap or yPad
		local rowH = iconH + rowGap
		local rowCount = math.ceil(count / wrapCount)
		for rowIdx = 1, rowCount do
			local rowStart = (rowIdx - 1) * wrapCount + 1
			local rowEnd = math.min(rowStart + wrapCount - 1, count)
			local rowIcons = rowEnd - rowStart + 1
			local rowWidth = rowIcons * iconW + (rowIcons - 1) * xPad
			local startX = math.floor(-rowWidth / 2 + iconW / 2)
			local rowY = (expandDir == "UP") and ((rowIdx - 1) * rowH) or -((rowIdx - 1) * rowH)
			for idx = rowStart, rowEnd do
				local frame = vtVisibleIcons[idx]
				frame:ClearAllPoints()
				frame:SetPoint(
					"CENTER",
					ref,
					"CENTER",
					startX + (idx - rowStart) * (iconW + xPad),
					rowY
				)
			end
		end
	end
end

local buffUpdateFrame = CreateFrame("Frame")

local function SetBuffOnUpdate(enabled)
	-- VIEWER_DEFS[3] = buffIcon viewer
	local buffDef = VIEWER_DEFS[3]
	if enabled then
		buffUpdateFrame:SetScript("OnUpdate", function() LayoutIconViewer(buffDef) end)
	else
		buffUpdateFrame:SetScript("OnUpdate", nil)
	end
end

----------------------------------------------------------------
-- Bar layout — directly position each active bar relative to the anchor.
-- Bypasses the viewer's internal layout so bar count changes don't cause drift.
-- Bars are compacted: no gaps for inactive/missing spells.
----------------------------------------------------------------
local vtActiveBars = {}
-- PERF (2026-09-10): was `local seen = {}` reallocated on every call below -
-- hoisted and wipe()-reused, same pattern already used for vtActiveBars itself.
local vtActiveBarsSeen = {}

local function LayoutBars()
	if not IsEnabled() then return end
	local db = GetViewerDB("trackedBars")
	if not db then return end
	local viewer = _G["BuffBarCooldownViewer"]
	local anchor = viewerAnchors["BuffBarCooldownViewer"]
	if not viewer or not anchor then return end

	local corner = db.moverCorner or "BOTTOMLEFT"
	local isBottomCorner = corner:find("BOTTOM") ~= nil
	local customSp = db.useCustomSpacing and db.iconSpacing
	local gap = customSp or 0

	-- Collect only active (shown) bar frames; pool is the primary source.
	wipe(vtActiveBars)
	wipe(vtActiveBarsSeen)
	if viewer.itemFramePool then
		for frame in viewer.itemFramePool:EnumerateActive() do
			if frame and frame:IsShown() and not vtActiveBarsSeen[frame] then
				vtActiveBarsSeen[frame] = true
				vtActiveBars[#vtActiveBars + 1] = frame
			end
		end
	end
	-- Fallback: scan direct children for frames not in the pool.
	for _, child in ipairs({ viewer:GetChildren() }) do
		if child and child.Bar and child:IsShown() and not vtActiveBarsSeen[child] then
			vtActiveBarsSeen[child] = true
			vtActiveBars[#vtActiveBars + 1] = child
		end
	end

	if #vtActiveBars == 0 then return end

	-- Sort ascending by layoutIndex so the "first" spell is always at the anchor edge.
	table.sort(vtActiveBars, SortByLayoutIndex)

	-- Anchor width: use the custom setting if set; otherwise read the actual bar width so
	-- the mover auto-sizes to match Blizzard's bar without needing a manual override.
	local firstBarW = vtActiveBars[1]:GetWidth() or 200
	local firstBarH = vtActiveBars[1]:GetHeight() or 20
	local bw = (db.barWidth and db.barWidth > 0 and db.barWidth) or firstBarW
	anchor:SetSize(bw, firstBarH)

	-- SetPoint each bar directly to the anchor in compact sequence — no gaps.
	-- Use two horizontal points so each bar stretches to fill the full anchor width.
	for i, bar in ipairs(vtActiveBars) do
		local bh = bar:GetHeight() or 20
		local yOff = (i - 1) * (bh + gap)
		bar:ClearAllPoints()
		if isBottomCorner then
			bar:SetPoint("BOTTOMLEFT", anchor, "BOTTOMLEFT", 0, yOff)
			bar:SetPoint("BOTTOMRIGHT", anchor, "BOTTOMRIGHT", 0, yOff)
		else
			bar:SetPoint("TOPLEFT", anchor, "TOPLEFT", 0, -yOff)
			bar:SetPoint("TOPRIGHT", anchor, "TOPRIGHT", 0, -yOff)
		end
	end
end

local barUpdateFrame = CreateFrame("Frame")
local BAR_THROTTLE = 0.1
local barNextUpdate = 0

local function SetBarOnUpdate(enabled)
	if enabled then
		barUpdateFrame:SetScript("OnUpdate", function()
			local now = GetTime()
			if now < barNextUpdate then return end
			barNextUpdate = now + BAR_THROTTLE
			LayoutBars()
		end)
	else
		barUpdateFrame:SetScript("OnUpdate", nil)
	end
end

----------------------------------------------------------------
-- Full refresh
----------------------------------------------------------------
local hookedViewers = {} -- [defName] = true once RefreshLayout is hooked

local function RefreshAll()
	if not IsEnabled() then return end
	for _, def in ipairs(VIEWER_DEFS) do
		if not def.isBar then
			-- Lazily hook viewers that appear after initial load
			if not hookedViewers[def.name] then
				local v = _G[def.name]
				if v and v.RefreshLayout then
					local hookDef = def
					hooksecurefunc(v, "RefreshLayout", function()
						if not IsEnabled() then return end
						ApplyViewerAnchoring()
						LayoutIconViewer(hookDef)
					end)
					hookedViewers[def.name] = true
				end
			end
			SkinViewer(def)
			StyleAllTexts()
			LayoutIconViewer(def)
		end
	end
	-- Hook bar viewer RefreshLayout: re-anchor viewer then re-position bars directly.
	for _, def in ipairs(VIEWER_DEFS) do
		if def.isBar and not hookedViewers[def.name] then
			local v = _G[def.name]
			if v and v.RefreshLayout then
				hooksecurefunc(v, "RefreshLayout", function()
					if not IsEnabled() then return end
					ApplyViewerAnchoring()
					LayoutBars()
				end)
				hookedViewers[def.name] = true
			end
		end
	end
	SkinBarViewer()
	ExtDefSetup()
	SkinExternalDef()
	ApplyViewerAnchoring()
	LayoutBars()
end

----------------------------------------------------------------
-- Options helpers
----------------------------------------------------------------
local function MakeIconViewerGroup(def, order)
	local dbKey = def.dbKey
	local label = def.label
	local function vdb() return GetViewerDB(dbKey) end
	local function isDisabled()
		local db = E.db.ValuTools and E.db.ValuTools.cooldownCenter
		return not (db and db.enable)
	end

	return {
		order = order,
		type = "group",
		name = label,
		args = {
			-- ── Skinning ────────────────────────────────────────────────
			skinIcons = {
				order = 2,
				type = "toggle",
				name = "Skin Icons",
				desc = "Strip Blizzard overlay textures and apply a 1px border.",
				disabled = isDisabled,
				get = function()
					local d = vdb()
					return d and d.skinIcons
				end,
				set = function(_, v)
					local d = vdb()
					if d then d.skinIcons = v end
					if IsEnabled() then RefreshAll() end
				end,
			},
			iconSize = {
				order = 3,
				type = "range",
				name = "Icon Size",
				desc = "Override icon size in pixels. 0 = Blizzard default.",
				min = 0,
				max = 64,
				step = 0.1,
				disabled = isDisabled,
				get = function()
					local d = vdb()
					return d and (d.iconSize or 0)
				end,
				set = function(_, v)
					local d = vdb()
					if d then d.iconSize = v end
					if IsEnabled() then
						SkinViewer(def)
						if IsEnabled() then RefreshAll() end
						LayoutIconViewer(def)
						ApplyViewerAnchoring()
					end
				end,
			},
			-- ── Font sizes ──────────────────────────────────────────────
			fontHeader = { order = 10, type = "header", name = "Font Sizes" },
			cdFontSize = {
				order = 11,
				type = "range",
				name = "Cooldown Text Size",
				min = 6,
				max = 24,
				step = 0.5,
				disabled = isDisabled,
				get = function()
					local d = vdb()
					return d and (d.cdFontSize or 11)
				end,
				set = function(_, v)
					local d = vdb()
					if d then d.cdFontSize = v end
					if IsEnabled() then RefreshAll() end
				end,
			},
			ctFontSize = {
				order = 12,
				type = "range",
				name = "Count / Stack Text Size",
				min = 6,
				max = 24,
				step = 0.5,
				disabled = isDisabled,
				get = function()
					local d = vdb()
					return d and (d.ctFontSize or 11)
				end,
				set = function(_, v)
					local d = vdb()
					if d then d.ctFontSize = v end
					if IsEnabled() then RefreshAll() end
				end,
			},
			-- ── Cooldown text position ──────────────────────────────────
			cdPosHeader = { order = 20, type = "header", name = "Cooldown Text Position" },
			cdAnchor = {
				order = 21,
				type = "select",
				name = "Anchor",
				values = ANCHORS9,
				disabled = isDisabled,
				get = function()
					local d = vdb()
					return d and (d.cdAnchor or "CENTER")
				end,
				set = function(_, v)
					local d = vdb()
					if d then d.cdAnchor = v end
					if IsEnabled() then RefreshAll() end
				end,
			},
			cdOffsetX = {
				order = 22,
				type = "range",
				name = "X Offset",
				min = -50,
				max = 50,
				step = 0.1,
				disabled = isDisabled,
				get = function()
					local d = vdb()
					return d and (d.cdOffsetX or 0)
				end,
				set = function(_, v)
					local d = vdb()
					if d then d.cdOffsetX = v end
					if IsEnabled() then RefreshAll() end
				end,
			},
			cdOffsetY = {
				order = 23,
				type = "range",
				name = "Y Offset",
				min = -50,
				max = 50,
				step = 0.1,
				disabled = isDisabled,
				get = function()
					local d = vdb()
					return d and (d.cdOffsetY or 0)
				end,
				set = function(_, v)
					local d = vdb()
					if d then d.cdOffsetY = v end
					if IsEnabled() then RefreshAll() end
				end,
			},
			-- ── Count / stack text position ─────────────────────────────
			ctPosHeader = { order = 30, type = "header", name = "Count / Stack Text Position" },
			ctAnchor = {
				order = 31,
				type = "select",
				name = "Anchor",
				values = ANCHORS9,
				disabled = isDisabled,
				get = function()
					local d = vdb()
					return d and (d.ctAnchor or "BOTTOMRIGHT")
				end,
				set = function(_, v)
					local d = vdb()
					if d then d.ctAnchor = v end
					if IsEnabled() then RefreshAll() end
				end,
			},
			ctOffsetX = {
				order = 32,
				type = "range",
				name = "X Offset",
				min = -50,
				max = 50,
				step = 0.1,
				disabled = isDisabled,
				get = function()
					local d = vdb()
					return d and (d.ctOffsetX or -1)
				end,
				set = function(_, v)
					local d = vdb()
					if d then d.ctOffsetX = v end
					if IsEnabled() then RefreshAll() end
				end,
			},
			ctOffsetY = {
				order = 33,
				type = "range",
				name = "Y Offset",
				min = -50,
				max = 50,
				step = 0.1,
				disabled = isDisabled,
				get = function()
					local d = vdb()
					return d and (d.ctOffsetY or 1)
				end,
				set = function(_, v)
					local d = vdb()
					if d then d.ctOffsetY = v end
					if IsEnabled() then RefreshAll() end
				end,
			},
			-- ── Icon spacing ────────────────────────────────────────────
			spacingHeader = { order = 40, type = "header", name = "Icon Spacing" },
			useCustomSpacing = {
				order = 41,
				type = "toggle",
				name = "Override Icon Spacing",
				disabled = isDisabled,
				get = function()
					local d = vdb()
					return d and d.useCustomSpacing
				end,
				set = function(_, v)
					local d = vdb()
					if d then d.useCustomSpacing = v end
					if IsEnabled() then RefreshAll() end
				end,
			},
			iconSpacing = {
				order = 42,
				type = "range",
				name = "Spacing",
				min = 0,
				max = 30,
				step = 0.1,
				disabled = function()
					local d = vdb()
					return isDisabled() or not (d and d.useCustomSpacing)
				end,
				get = function()
					local d = vdb()
					return d and (d.iconSpacing or 2)
				end,
				set = function(_, v)
					local d = vdb()
					if d then d.iconSpacing = v end
					if IsEnabled() then RefreshAll() end
				end,
			},
			-- ── Growth direction ────────────────────────────────────────
			layoutHeader = { order = 50, type = "header", name = "Layout" },
			growDirection = {
				order = 51,
				type = "select",
				name = "Grow Direction",
				desc = "Direction icons grow from the mover anchor.\n"
					.. "Move the anchor with /moveui to set where the first icon appears.",
				disabled = isDisabled,
				values = {
					DOWN = "Grow Down",
					UP = "Grow Up",
					RIGHT = "Grow Right",
					LEFT = "Grow Left",
					CENTER_H = "Centered (Horizontal)",
					CENTER_V = "Centered (Vertical)",
				},
				get = function()
					local d = vdb()
					return (d and d.growDirection) or "CENTER_H"
				end,
				set = function(_, v)
					local d = vdb()
					if d then d.growDirection = v end
					if IsEnabled() then RefreshAll() end
				end,
			},
			centeredWrapCount = {
				order = 52,
				type = "range",
				name = "Icons Per Row / Column",
				desc = "How many icons per row (Centered H) or per column (Centered V) before starting a new one.\n"
					.. "0 = no limit (single row or column).",
				min = 0,
				max = 20,
				step = 1,
				hidden = function()
					local d = vdb()
					local dir = (d and d.growDirection) or "CENTER_H"
					return dir ~= "CENTER_H" and dir ~= "CENTER_V"
				end,
				disabled = isDisabled,
				get = function()
					local d = vdb()
					return d and (d.centeredWrapCount or 0)
				end,
				set = function(_, v)
					local d = vdb()
					if d then d.centeredWrapCount = v end
					if IsEnabled() then RefreshAll() end
				end,
			},
			centeredExpandDir = {
				order = 53,
				type = "select",
				name = "Expand Direction",
				desc = "Direction new rows (Centered H) or columns (Centered V) grow from the anchor.\n"
					.. "Anchor = center of the first row / column.",
				hidden = function()
					local d = vdb()
					local dir = (d and d.growDirection) or "CENTER_H"
					return dir ~= "CENTER_H" and dir ~= "CENTER_V"
				end,
				disabled = isDisabled,
				values = function()
					local d = vdb()
					if d and d.growDirection == "CENTER_V" then
						return { RIGHT = "Expand Right", LEFT = "Expand Left" }
					end
					return { DOWN = "Expand Down", UP = "Expand Up" }
				end,
				get = function()
					local d = vdb()
					return (d and d.centeredExpandDir) or "DOWN"
				end,
				set = function(_, v)
					local d = vdb()
					if d then d.centeredExpandDir = v end
					if IsEnabled() then RefreshAll() end
				end,
			},
			centeredRowGap = {
				order = 54,
				type = "range",
				name = "Row / Column Gap",
				desc = "Extra gap in pixels between rows (Centered H) or columns (Centered V).",
				min = 0,
				max = 60,
				step = 1,
				hidden = function()
					local d = vdb()
					local dir = (d and d.growDirection) or "CENTER_H"
					return dir ~= "CENTER_H" and dir ~= "CENTER_V"
				end,
				disabled = isDisabled,
				get = function()
					local d = vdb()
					return d and (d.centeredRowGap ~= nil and d.centeredRowGap or 2)
				end,
				set = function(_, v)
					local d = vdb()
					if d then d.centeredRowGap = v end
					if IsEnabled() then RefreshAll() end
				end,
			},
		},
	}
end

local function MakeBarViewerGroup(order)
	local function vdb() return GetViewerDB("trackedBars") end
	local function isDisabled()
		local db = E.db.ValuTools and E.db.ValuTools.cooldownCenter
		return not (db and db.enable)
	end

	return {
		order = order,
		type = "group",
		name = "Tracked Bars",
		args = {
			skinBars = {
				order = 2,
				type = "toggle",
				name = "Skin Bars",
				desc = "Strip Blizzard overlay textures, replace fill with ElvUI style, and add border.",
				disabled = isDisabled,
				get = function()
					local d = vdb()
					return d and d.skinBars
				end,
				set = function(_, v)
					local d = vdb()
					if d then d.skinBars = v end
					if IsEnabled() then SkinBarViewer() end
				end,
			},
			skinIcons = {
				order = 3,
				type = "toggle",
				name = "Skin Bar Icons",
				desc = "Apply square skinning to the small icon on each bar frame.",
				disabled = isDisabled,
				get = function()
					local d = vdb()
					return d and d.skinIcons
				end,
				set = function(_, v)
					local d = vdb()
					if d then d.skinIcons = v end
					if IsEnabled() then SkinBarViewer() end
				end,
			},
			iconSizeMatchBar = {
				order = 3.5,
				type = "toggle",
				name = "Match Icon to Bar Height",
				desc = "Automatically resize the icon to match the bar height. Overrides Icon Size when enabled.",
				disabled = function()
					local d = vdb()
					return isDisabled() or not (d and d.skinIcons)
				end,
				get = function()
					local d = vdb()
					return d and d.iconSizeMatchBar
				end,
				set = function(_, v)
					local d = vdb()
					if d then d.iconSizeMatchBar = v end
					if IsEnabled() then SkinBarViewer() end
				end,
			},
			iconSize = {
				order = 4,
				type = "range",
				name = "Icon Size",
				desc = "Override the icon size on each bar frame. 0 = Blizzard default.\nHidden when Match Icon to Bar Height is enabled.",
				min = 0,
				max = 64,
				step = 0.1,
				hidden = function()
					local d = vdb()
					return d and d.iconSizeMatchBar
				end,
				disabled = isDisabled,
				get = function()
					local d = vdb()
					return d and (d.iconSize or 0)
				end,
				set = function(_, v)
					local d = vdb()
					if d then d.iconSize = v end
					if IsEnabled() then SkinBarViewer() end
				end,
			},
			barHeight = {
				order = 5,
				type = "range",
				name = "Bar Height",
				desc = "Override the height of each bar frame. 0 = Blizzard default.",
				min = 0,
				max = 60,
				step = 0.5,
				disabled = isDisabled,
				get = function()
					local d = vdb()
					return d and (d.barHeight or 0)
				end,
				set = function(_, v)
					local d = vdb()
					if d then d.barHeight = v end
					if IsEnabled() then
						SkinBarViewer()
						ApplyViewerAnchoring()
					end
				end,
			},
			barWidth = {
				order = 6,
				type = "range",
				name = "Bar Width",
				desc = "Override the width of each bar frame. 0 = Blizzard default.",
				min = 0,
				max = 400,
				step = 0.1,
				disabled = isDisabled,
				get = function()
					local d = vdb()
					return d and (d.barWidth or 0)
				end,
				set = function(_, v)
					local d = vdb()
					if d then d.barWidth = v end
					if IsEnabled() then
						SkinBarViewer()
						ApplyViewerAnchoring()
					end
				end,
			},
			-- ── Font sizes ──────────────────────────────────────────────
			fontHeader = { order = 10, type = "header", name = "Font Sizes" },
			barNameFontSize = {
				order = 11,
				type = "range",
				name = "Name Text Size",
				desc = "Font size for the ability name on tracked bars.",
				min = 6,
				max = 24,
				step = 0.5,
				disabled = isDisabled,
				get = function()
					local d = vdb()
					return d and (d.barNameFontSize or 11)
				end,
				set = function(_, v)
					local d = vdb()
					if d then d.barNameFontSize = v end
					if IsEnabled() then SkinBarViewer() end
				end,
			},
			barTimerFontSize = {
				order = 12,
				type = "range",
				name = "Timer Text Size",
				desc = "Font size for the duration timer on tracked bars.",
				min = 6,
				max = 24,
				step = 0.5,
				disabled = isDisabled,
				get = function()
					local d = vdb()
					return d and (d.barTimerFontSize or 11)
				end,
				set = function(_, v)
					local d = vdb()
					if d then d.barTimerFontSize = v end
					if IsEnabled() then SkinBarViewer() end
				end,
			},
			cdFontSize = {
				order = 13,
				type = "range",
				name = "Cooldown Text Size",
				desc = "Font size for the cooldown timer on bar icons.",
				min = 6,
				max = 24,
				step = 0.5,
				disabled = isDisabled,
				get = function()
					local d = vdb()
					return d and (d.cdFontSize or 11)
				end,
				set = function(_, v)
					local d = vdb()
					if d then d.cdFontSize = v end
					if IsEnabled() then SkinBarViewer() end
				end,
			},
			-- ── Mover anchor corner ─────────────────────────────────────
			anchorHeader = { order = 15, type = "header", name = "Mover Anchor" },
			moverCorner = {
				order = 16,
				type = "select",
				name = "Grow Direction",
				desc = "Direction bars grow from the mover anchor.\n"
					.. "Move the anchor with /moveui to set where the first bar appears.",
				disabled = isDisabled,
				values = {
					BOTTOMLEFT = "Grow Up",
					BOTTOMRIGHT = "Grow Up (right-aligned)",
					TOPLEFT = "Grow Down",
					TOPRIGHT = "Grow Down (right-aligned)",
				},
				get = function()
					local d = vdb()
					return (d and d.moverCorner) or "BOTTOMLEFT"
				end,
				set = function(_, v)
					local d = vdb()
					if d then d.moverCorner = v end
					if IsEnabled() then ApplyViewerAnchoring() end
				end,
			},
			-- ── Icon spacing ────────────────────────────────────────────
			spacingHeader = { order = 20, type = "header", name = "Bar Spacing" },
			useCustomSpacing = {
				order = 21,
				type = "toggle",
				name = "Override Spacing",
				disabled = isDisabled,
				get = function()
					local d = vdb()
					return d and d.useCustomSpacing
				end,
				set = function(_, v)
					local d = vdb()
					if d then d.useCustomSpacing = v end
					if IsEnabled() then RefreshAll() end
				end,
			},
			iconSpacing = {
				order = 22,
				type = "range",
				name = "Spacing",
				min = 0,
				max = 30,
				step = 0.1,
				disabled = function()
					local d = vdb()
					return isDisabled() or not (d and d.useCustomSpacing)
				end,
				get = function()
					local d = vdb()
					return d and (d.iconSpacing or 2)
				end,
				set = function(_, v)
					local d = vdb()
					if d then d.iconSpacing = v end
					if IsEnabled() then RefreshAll() end
				end,
			},
		},
	}
end

local function MakeExternalBarsGroup(order)
	local function vdb() return GetViewerDB("externalBars") end
	local function isDisabled()
		local db = E.db.ValuTools and E.db.ValuTools.cooldownCenter
		return not (db and db.enable)
	end

	return {
		order = order,
		type = "group",
		name = "Ext. Defensives",
		args = {
			skinIcons = {
				order = 2,
				type = "toggle",
				name = "Skin Icons",
				desc = "Strip Blizzard overlay textures and apply 1px border to external defensive icons.",
				disabled = isDisabled,
				get = function()
					local d = vdb()
					return d and d.skinIcons
				end,
				set = function(_, v)
					local d = vdb()
					if d then d.skinIcons = v end
					if IsEnabled() then SkinExternalDef() end
				end,
			},
			moverCorner = {
				order = 3,
				type = "select",
				name = "Anchor Corner",
				desc = "Which corner of the External Defensives frame the mover attaches to.\n"
					.. "BOTTOMLEFT = icons grow upward (first icon at bottom).\n"
					.. "TOPLEFT = icons grow downward/right (first icon at top-left).",
				disabled = isDisabled,
				values = {
					TOPLEFT = "Top Left",
					TOPRIGHT = "Top Right",
					BOTTOMLEFT = "Bottom Left",
					BOTTOMRIGHT = "Bottom Right",
				},
				get = function()
					local d = vdb()
					return (d and d.moverCorner) or "TOPLEFT"
				end,
				set = function(_, v)
					local d = vdb()
					if d then d.moverCorner = v end
					if IsEnabled() then ApplyViewerAnchoring() end
				end,
			},
			iconSize = {
				order = 4,
				type = "range",
				name = "Icon Size",
				desc = "Override icon size in pixels. 0 = Blizzard default.",
				min = 0,
				max = 64,
				step = 0.1,
				disabled = isDisabled,
				get = function()
					local d = vdb()
					return d and (d.iconSize or 0)
				end,
				set = function(_, v)
					local d = vdb()
					if d then d.iconSize = v end
					if IsEnabled() then
						SkinExternalDef()
						ApplyViewerAnchoring()
					end
				end,
			},
			fontHeader = { order = 10, type = "header", name = "Timer Text" },
			timerFontSize = {
				order = 11,
				type = "range",
				name = "Timer Size",
				desc = "Font size for the duration timer on external defensive icons.",
				min = 6,
				max = 24,
				step = 0.5,
				disabled = isDisabled,
				get = function()
					local d = vdb()
					return d and (d.timerFontSize or 11)
				end,
				set = function(_, v)
					local d = vdb()
					if d then d.timerFontSize = v end
					if IsEnabled() then SkinExternalDef() end
				end,
			},
			timerFontColor = {
				order = 12,
				type = "color",
				name = "Timer Color",
				hasAlpha = false,
				disabled = isDisabled,
				get = function()
					local d = vdb()
					local c = d and d.timerFontColor or { r = 1, g = 1, b = 1 }
					return c.r, c.g, c.b
				end,
				set = function(_, r, g, b)
					local d = vdb()
					if not d then return end
					d.timerFontColor = d.timerFontColor or {}
					d.timerFontColor.r, d.timerFontColor.g, d.timerFontColor.b = r, g, b
					if IsEnabled() then SkinExternalDef() end
				end,
			},
			timerAnchor = {
				order = 13,
				type = "select",
				name = "Timer Position",
				desc = "Anchor point for the timer text relative to the icon.",
				disabled = isDisabled,
				values = {
					TOPLEFT = "Top Left",
					TOP = "Top",
					TOPRIGHT = "Top Right",
					LEFT = "Left",
					CENTER = "Center",
					RIGHT = "Right",
					BOTTOMLEFT = "Bottom Left",
					BOTTOM = "Bottom",
					BOTTOMRIGHT = "Bottom Right",
				},
				get = function()
					local d = vdb()
					return (d and d.timerAnchor) or "CENTER"
				end,
				set = function(_, v)
					local d = vdb()
					if d then d.timerAnchor = v end
					if IsEnabled() then SkinExternalDef() end
				end,
			},
			timerOffsetX = {
				order = 14,
				type = "range",
				name = "Timer X Offset",
				min = -30,
				max = 30,
				step = 0.1,
				disabled = isDisabled,
				get = function()
					local d = vdb()
					return d and (d.timerOffsetX or 0)
				end,
				set = function(_, v)
					local d = vdb()
					if d then d.timerOffsetX = v end
					if IsEnabled() then SkinExternalDef() end
				end,
			},
			timerOffsetY = {
				order = 15,
				type = "range",
				name = "Timer Y Offset",
				min = -30,
				max = 30,
				step = 0.1,
				disabled = isDisabled,
				get = function()
					local d = vdb()
					return d and (d.timerOffsetY or 0)
				end,
				set = function(_, v)
					local d = vdb()
					if d then d.timerOffsetY = v end
					if IsEnabled() then SkinExternalDef() end
				end,
			},
		},
	}
end

----------------------------------------------------------------
-- Register
----------------------------------------------------------------
VT:RegisterSubModule({
	debugKey = "cooldownManagerSkin",
	debugLabel = "Cooldown Manager",
	init = function()
		local function OnCDVLoaded()
			-- Create ElvUI mover anchors for ALL viewers unconditionally.
			-- ExternalCooldownViewer may not exist at load time (only during encounters),
			-- so we always create the anchor and position it when the viewer appears.
			for _, def in ipairs(VIEWER_DEFS) do
				local anchorName = "VT_CDV_" .. def.name .. "_Anchor"
				local anchor = CreateFrame("Frame", anchorName, E.UIParent)
				local aw, ah = GetAnchorSize(def)
				anchor:SetSize(aw, ah)
				local viewer = _G[def.name]
				if viewer then
					local px, py = viewer:GetCenter()
					if px and py then
						anchor:SetPoint("CENTER", E.UIParent, "BOTTOMLEFT", px, py)
					else
						anchor:SetPoint("CENTER", E.UIParent, "CENTER", 0, 200)
					end
				else
					anchor:SetPoint("CENTER", E.UIParent, "CENTER", 0, 200)
				end
				local moverName = "VTCdv" .. def.dbKey .. "Mover"
				E:CreateMover(
					anchor,
					moverName,
					"ValuTools CDM: " .. def.label,
					nil,
					nil,
					nil,
					"ALL,GENERAL,VALUTOOLS"
				)
				viewerAnchors[def.name] = anchor
			end

			for _, def in ipairs(VIEWER_DEFS) do
				local v = _G[def.name]
				if v and v.AnchorPandemicStateFrame then
					hooksecurefunc(v, "AnchorPandemicStateFrame", function(_, frame)
						if not frame or not ShouldHidePandemicGlow() then return end
						pcall(frame.SetParent, frame, E.HiddenFrame)
					end)
				end
			end

			-- Hook per-viewer icon layout refresh
			for _, def in ipairs(VIEWER_DEFS) do
				if not def.isBar then
					local v = _G[def.name]
					if v and v.RefreshLayout then
						local capDef = def -- upvalue
						hooksecurefunc(v, "RefreshLayout", function()
							if not IsEnabled() then return end
							C_Timer.After(0, function()
								SkinViewer(capDef)
								if IsEnabled() then RefreshAll() end
								LayoutIconViewer(capDef)
								ApplyViewerAnchoring()
							end)
						end)
					end
				end
			end

			-- Bar viewer: hook OnAcquireItemFrame for newly created bar frames
			local bv = _G["BuffBarCooldownViewer"]
			if bv then
				if bv.OnAcquireItemFrame then
					hooksecurefunc(bv, "OnAcquireItemFrame", function(_, frame)
						if not IsEnabled() then return end
						local db = GetViewerDB("trackedBars")
						SkinBarFrame(frame, db)
						if db then StyleBarTexts(frame, db) end
						C_Timer.After(0, function()
							if IsEnabled() then
								ApplyViewerAnchoring()
								LayoutBars()
							end
						end)
					end)
				end
				bv:HookScript("OnShow", function()
					if not IsEnabled() then return end
					C_Timer.After(0, function()
						if IsEnabled() then
							ApplyViewerAnchoring()
							LayoutBars()
						end
					end)
				end)
			end

			-- External Defensives: setup mover + hooks if frame already exists at CDV load time
			ExtDefSetup()

			-- Hook the top-level settings refresh
			if CooldownViewerSettings and CooldownViewerSettings.RefreshLayout then
				hooksecurefunc(CooldownViewerSettings, "RefreshLayout", function()
					if not IsEnabled() then return end
					C_Timer.After(0, RefreshAll)
				end)
			end

			SetBuffOnUpdate(IsEnabled())
			SetBarOnUpdate(IsEnabled())
			C_Timer.After(0, RefreshAll)
		end

		local isLoaded = (C_AddOns and C_AddOns.IsAddOnLoaded or IsAddOnLoaded)
		if isLoaded and isLoaded("Blizzard_CooldownViewer") then
			OnCDVLoaded()
		else
			local ef = CreateFrame("Frame")
			ef:RegisterEvent("ADDON_LOADED")
			ef:SetScript("OnEvent", function(_, _, addon)
				if addon == "Blizzard_CooldownViewer" then
					ef:UnregisterEvent("ADDON_LOADED")
					OnCDVLoaded()
				end
			end)
		end
	end,

	options = function(args)
		args.cooldownManagerSkin = {
			order = 70,
			type = "group",
			childGroups = "tab",
			name = VT:TabIcon(
				"Cooldown Manager",
				"Interface\\AddOns\\ElvUI_ValuTools\\Media\\Icons\\Cooldown.tga"
			),
			args = {
				tabGeneral = {
					order = 1,
					type = "group",
					name = "General",
					args = {
						header = { order = 0, type = "header", name = "Cooldown Manager" },
						desc = {
							order = 1,
							type = "description",
							name = "Skin and reposition Blizzard's Cooldown Manager viewers.\n"
								.. "Use /moveui to drag each viewer's anchor independently.\n",
						},
						enable = {
							order = 2,
							type = "toggle",
							name = "Enable",
							get = function() return E.db.ValuTools.cooldownCenter.enable end,
							set = function(_, v)
								E.db.ValuTools.cooldownCenter.enable = v
								SetBuffOnUpdate(v)
								SetBarOnUpdate(v)
								if v then RefreshAll() end
							end,
						},
						hidePandemicGlow = {
							order = 3,
							type = "toggle",
							width = "full",
							name = "Hide expiring (pandemic) glow",
							desc = "Hides Blizzard's red glow on buff and debuff icons and bars when they enter their refresh window.\n"
								.. "Applies to the next glow shown, and works even if the skinning is off.",
							get = function() return E.db.ValuTools.cooldownCenter.hidePandemicGlow end,
							set = function(_, v) E.db.ValuTools.cooldownCenter.hidePandemicGlow = v end,
						},
					},
				},
				tabSkin = {
					order = 2,
					type = "group",
					name = "Skin",
					childGroups = "tree",
					args = {
						tabEssential = MakeIconViewerGroup(VIEWER_DEFS[1], 1),
						tabUtility = MakeIconViewerGroup(VIEWER_DEFS[2], 2),
						tabBuffIcon = MakeIconViewerGroup(VIEWER_DEFS[3], 3),
						tabBars = MakeBarViewerGroup(4),
						tabExternalBars = MakeExternalBarsGroup(5),
					},
				},
				tabSpells = VT.CooldownManagerSpells.Options(3),
			},
		}
	end,
})
