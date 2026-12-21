local E, L, V, P, G = unpack(ElvUI)
local VT = E:GetModule("ValuTools")

----------------------------------------------------------------
-- Defaults
----------------------------------------------------------------
P.ValuTools.globalStyle = {
	borderR = 0,
	borderG = 0,
	borderB = 0,
	bgR = 0,
	bgG = 0,
	bgB = 0,
	bgA = 0.5,
	applyBgToUnitFrames = false,
	applyBgToAuraBars = true,
	-- Font settings
	fontName = "Expressway", -- LSM font name; "Expressway" = ElvUI default
	fontOutline = "", -- "OUTLINE" | "THICKOUTLINE" | "" (none)
	fontShadow = false,
	shadowOffsetX = 1,
	shadowOffsetY = -1,
	-- Texture settings (empty string = use E.media.blankTex)
	borderTex = "", -- LSM border name
	bgTex = "", -- LSM background name
}

VT._styledFrames = VT._styledFrames or {}
VT.styleRefreshCallbacks = VT.styleRefreshCallbacks or {}

-- ── UF backdrop override ─────────────────────────────────────────────────────
-- FIRST DESIGN (fixed 2026-09-10 - see BUG below): patched each frame's own
-- callbackBackdropColor field (ElvUI's own SetTemplate calls it when set,
-- confirmed via ElvUI/Game/Shared/General/Toolkit.lua) plus hooked exactly
-- two ElvUI functions (UpdateBackdropColors, UpdateFrameTemplates) as a
-- fallback for frames with no callback at all.
--
-- BUG (fixed): "transparent background for unit frames" silently stopped
-- applying, no error. Root-caused by reading ElvUI's own real source, not
-- guessed:
--   1. Toolkit.lua's SetTemplate does `if frame.callbackBackdropColor then
--      frame:callbackBackdropColor() else frame:SetBackdropColor(ElvUI's
--      OWN configured color) end` - a frame with NO callback gets ElvUI's
--      own default color painted DIRECTLY by SetTemplate itself, not just
--      left alone for our fallback to catch afterward.
--   2. UnitFrames.lua's HandleStatusBarTemplate explicitly sets
--      `frame.callbackBackdropColor = nil` for any bar using ElvUI's own
--      "Transparent" bar style - our patch requires a truthy callback to
--      already exist before replacing it (`if not frame.callbackBackdropColor
--      then return end`), so a Transparent-style bar could never be patched
--      in the first place, only ever caught by hoping one of our two
--      specifically-hooked functions happened to be the thing that last
--      touched it.
--   3. More generally: patching one callback field and hooking two named
--      entry points only covers call paths THROUGH those two functions -
--      any other ElvUI code path (a spec change, a profile refresh, a
--      future ElvUI update adding a new call site) that calls
--      SetBackdropColor/SetVertexColor directly bypasses all of it, silently.
--
-- FIX: stop trying to anticipate every ElvUI call path. Hook the actual
-- SETTER methods themselves - frame:SetBackdropColor and bar.bg:SetVertexColor
-- - so ANY caller's color-setting attempt gets corrected right after, the
-- same "hook the setter, not the many possible callers" pattern already
-- proven in this addon for CastColors' color rewrite and DetachedDebuffs'
-- duration-font hook. A reentrancy guard (vtApplyingColor) stops our own
-- corrective call from re-triggering itself through the same hook.
local vtUFOverrideFrames = {} -- backdrop frames we track (parent of a real oUF statusbar)
local vtHookedBackdrop = {} -- backdrop frames whose SetBackdropColor is already hooked
local vtHookedBg = {} -- bar.bg textures whose SetVertexColor is already hooked
local vtApplyingColor = {} -- reentrancy guard, keyed by the object being corrected

-- Returns true only when 'frame' belongs to an actual oUF unit frame.
-- oUF sets .__elements (a table of registered elements) on every unit frame it
-- creates.  We walk up backdrop→statusBar→unitFrame (p1→p2) and also one extra
-- level (p3) for nested layouts.
-- Checking .__elements is far more reliable than .unit: GameTooltip.unit gets
-- set by Blizzard when showing a unit tooltip, causing .unit-based checks to
-- false-positive on GameTooltipStatusBar and spread our taint into the tooltip
-- layout system (MoneyFrame arithmetic, UIWidget LayoutFrame comparisons, etc.).
local function IsOwnedByUnitFrame(frame)
	local p1 = frame:GetParent()
	local p2 = p1 and p1:GetParent()
	if p2 and p2.__elements then return true end
	local p3 = p2 and p2:GetParent()
	return p3 ~= nil and p3.__elements ~= nil
end

-- Cached backdrop table (rebuilt when nil; invalidated on texture change)
local VT_BACKDROP

----------------------------------------------------------------
-- LSM helpers
----------------------------------------------------------------
local function LSM() return E.Libs and E.Libs.LSM end

local function FetchLSM(mediaType, name)
	if not name or name == "" then return nil end
	local lsm = LSM()
	return lsm and lsm:Fetch(mediaType, name)
end

-- BUG (fixed): borders configured as "1px" rendered thicker/thinner than an
-- actual device pixel. edgeSize/insets were raw values, never run through
-- E:Scale() - confirmed against ElvUI's own template code (Toolkit.lua's
-- E:SetTemplate: `edgeSize = noScale and edgeSize or E:Scale(edgeSize)`), which
-- is how ElvUI's own "1px" borders actually land on the real pixel grid. A raw,
-- unscaled 1 has no such guarantee and can visibly mismatch ElvUI's own borders
-- depending on E.mult (UI scale vs. physical resolution). insets scaled to match
-- edgeSize too, so the background fill still meets the border edge with no gap
-- or overlap.
local function EnsureBackdrop()
	if not VT_BACKDROP then
		local db = E.db.ValuTools and E.db.ValuTools.globalStyle
		local edge = E:Scale(1)
		VT_BACKDROP = {
			bgFile = FetchLSM("background", db and db.bgTex) or E.media.blankTex,
			edgeFile = FetchLSM("border", db and db.borderTex) or E.media.blankTex,
			tile = false,
			tileSize = 0,
			edgeSize = edge,
			insets = { left = edge, right = edge, top = edge, bottom = edge },
		}
	end
	return VT_BACKDROP
end

----------------------------------------------------------------
-- Public font helpers
-- VT:GetFont(size)     → fontPath, size, flags
-- VT:ApplyFontStyle(fontString, size) → sets font + optional shadow
----------------------------------------------------------------
function VT:GetFont(size)
	local db = E.db.ValuTools and E.db.ValuTools.globalStyle
	local lsm = LSM()
	local fontPath = (lsm and lsm:Fetch("font", "Expressway")) or E.media.normFont
	local flags = ""

	if db then
		if db.fontName and db.fontName ~= "" then
			fontPath = FetchLSM("font", db.fontName) or fontPath
		end
		if db.fontOutline and db.fontOutline ~= "" then flags = db.fontOutline end
	end

	return fontPath, size or 12, flags
end

function VT:ApplyFontStyle(fontString, size)
	if not fontString then return end
	local path, sz, flags = VT:GetFont(size)
	fontString:SetFont(path, sz, flags)

	local db = E.db.ValuTools and E.db.ValuTools.globalStyle
	if db and db.fontShadow then
		fontString:SetShadowColor(0, 0, 0, 0.7)
		fontString:SetShadowOffset(db.shadowOffsetX or 1, db.shadowOffsetY or -1)
	else
		fontString:SetShadowColor(0, 0, 0, 0)
		fontString:SetShadowOffset(0, 0)
	end
end

-- Register a callback invoked by VT:RefreshAllStyles() after backdrop/color updates.
-- Use this to re-apply font changes to module-owned font strings.
function VT:RegisterStyleRefresh(callback)
	VT.styleRefreshCallbacks[#VT.styleRefreshCallbacks + 1] = callback
end

----------------------------------------------------------------
-- API
-- Two rendering paths:
--   1) BackdropTemplate frames (vehicle buttons, vendor overlay, bar frames):
--      Use SetBackdrop directly, bypassing ElvUI's UpdateMedia registry.
--   2) Manual-texture frames (class resource segments):
--      frame.vtBg  = BACKGROUND texture for the fill background.
--      frame.vtBorders = { top, bottom, left, right } OVERLAY textures.
--      OVERLAY renders above ARTWORK (fill), guaranteeing border is always
--      visible on top of the fill — backdrop border can't do this because
--      WoW draws backdrops behind all child frame regions.
----------------------------------------------------------------
function VT:ApplySegmentStyle(frame)
	local db = E.db.ValuTools and E.db.ValuTools.globalStyle
	local bR = (db and db.borderR) or 0
	local bG = (db and db.borderG) or 0
	local bB = (db and db.borderB) or 0
	local bgR = (db and db.bgR) or 0
	local bgG = (db and db.bgG) or 0
	local bgB = (db and db.bgB) or 0
	local bgA = (db and db.bgA) or 0.5

	if frame.vtBg then
		-- Manual texture path
		frame.vtBg:SetVertexColor(bgR, bgG, bgB, bgA)
	elseif frame.SetBackdrop then
		-- BackdropTemplate path
		frame:SetBackdrop(EnsureBackdrop())
		frame:SetBackdropColor(bgR, bgG, bgB, bgA)
		frame:SetBackdropBorderColor(bR, bG, bB)
	end

	-- OVERLAY border lines (present on manual-texture frames and on bar frames)
	if frame.vtBorders then
		for _, t in pairs(frame.vtBorders) do
			t:SetVertexColor(bR, bG, bB, 1)
		end
	end

	VT._styledFrames[frame] = true
end

local function GetUFBackdropColor()
	local d = E.db.ValuTools and E.db.ValuTools.globalStyle
	if not d or not d.applyBgToUnitFrames then return nil end
	return d.bgR or 0, d.bgG or 0, d.bgB or 0, d.bgA or 0.5
end

-- BUG (fixed): "background way too dark, nowhere near the alpha I set".
-- Confirmed via ElvUI's own source (Elements/Health.lua, Elements/Power.lua):
-- health.bg/power.bg is a texture created on the BAR itself and SetAllPoints()
-- to it - it fully covers the bar's own footprint. The backdrop frame sits
-- ONE FRAME LEVEL BELOW the bar (Power.lua: `power.backdrop:OffsetFrameLevel
-- (-1, power)`), i.e. directly underneath bg, same area. Tinting BOTH layers
-- with the identical translucent color stacks two alpha layers over the same
-- pixels - composited opacity is ~1-(1-a)^2, so two 0.5-alpha layers render
-- at ~0.75, visibly much darker than configured. bg is the layer actually
-- seen (it's on top and covers the bar edge-to-edge); the backdrop underneath
-- it is only ever visible in its own border inset (a 1px sliver). Whenever a
-- colorable bg exists on the bar, the backdrop now gets alpha 0 instead of a
-- second full copy of the same color - bg alone carries the configured
-- opacity, so what's on screen matches the slider exactly.
local function BackdropAlpha(frame, r, g, b, a)
	local bar = frame:GetParent()
	if bar and bar.bg and type(bar.bg.SetVertexColor) == "function" then return r, g, b, 0 end
	return r, g, b, a
end

-- Direct bulk-paint pass, called right after ElvUI's own bulk refresh
-- functions (see the two hooksecurefunc calls in init() below) so a whole
-- batch of frames gets corrected in one go rather than waiting for each
-- one's own setter hook to fire individually.
local function ApplyUFBackdropColors()
	local r, g, b, a = GetUFBackdropColor()
	if not r then return end
	for frame in pairs(vtUFOverrideFrames) do
		if frame and not frame:IsForbidden() then
			local dr, dg, db, da = BackdropAlpha(frame, r, g, b, a)
			pcall(frame.SetBackdropColor, frame, dr, dg, db, da)
			-- bar.bg renders above the backdrop frame and must also be tinted.
			-- Guard: only touch bars owned by a real unit frame; tooltip/quest-progress
			-- StatusBars are also in E.unitFrameElements and must NOT be touched here
			-- or their tainted GetWidth() propagates into GameTooltip layout code.
			if IsOwnedByUnitFrame(frame) then
				local bar = frame:GetParent()
				local bg = bar and bar.bg
				if bg then pcall(bg.SetVertexColor, bg, r, g, b, a) end
			end
		end
	end
end

-- Hooked onto frame:SetBackdropColor (see HookUFFrame) - runs after ANY
-- caller's attempt to set this frame's backdrop color, ElvUI's own included.
-- Guarded against re-entering itself via vtApplyingColor.
local function CorrectBackdropColor(frame)
	if vtApplyingColor[frame] or frame:IsForbidden() then return end
	local r, g, b, a = GetUFBackdropColor()
	if not r then return end
	r, g, b, a = BackdropAlpha(frame, r, g, b, a)
	vtApplyingColor[frame] = true
	pcall(frame.SetBackdropColor, frame, r, g, b, a)
	vtApplyingColor[frame] = false
end

-- Hooked onto bar.bg:SetVertexColor (see HookUFFrame) - same reasoning as
-- CorrectBackdropColor above, for the bar's own background texture.
local function CorrectBgColor(bg)
	if vtApplyingColor[bg] or (bg.IsForbidden and bg:IsForbidden()) then return end
	local r, g, b, a = GetUFBackdropColor()
	if not r then return end
	vtApplyingColor[bg] = true
	pcall(bg.SetVertexColor, bg, r, g, b, a)
	vtApplyingColor[bg] = false
end

-- Installs the setter hooks on one UF element frame (and its bar's own .bg
-- texture) exactly once - safe to call on every scan, hooked() tables guard
-- against hooking the same object twice. hooksecurefunc itself can't be
-- undone, but that's fine: CorrectBackdropColor/CorrectBgColor are no-ops
-- whenever the toggle is off (GetUFBackdropColor returns nil), so a hooked
-- frame is harmless while the feature is disabled.
--
-- BUG (fixed, CONFIRMED live via BugSack): "hooksecurefunc(): SetVertexColor
-- is not a function" - bar.bg is USUALLY the StatusBar's own background
-- TEXTURE, but not always: ElvUF_Arena3_PVPSpecIcon.bg (and likely other
-- icon-type unit-frame elements that reuse the same ".bg" field name for a
-- plain backdrop-styled FRAME instead) has no SetVertexColor at all.
-- hooksecurefunc requires the named method to actually exist on the target -
-- calling it on a Frame lacking that method throws immediately, and since
-- this ran INSIDE the ApplyUFBackdrop scan loop below, the uncaught throw
-- aborted that entire `for frame in pairs(E.unitFrameElements)` pass
-- part-way through EVERY time it fired - whichever frames Lua's pairs()
-- hadn't reached yet that pass (health/power bars included, depending on
-- iteration order) never got hooked or corrected that time, which is very
-- likely why power bars specifically looked inconsistent (sometimes opaque
-- black - ElvUI's own SetTemplate default for a non-Transparent bar with no
-- corrective callback - sometimes fine). Guarded with a type() check instead
-- of assuming every bar.bg is a Texture.
local function HookUFFrame(frame)
	if not frame or frame:IsForbidden() then return end
	if not IsOwnedByUnitFrame(frame) then return end
	vtUFOverrideFrames[frame] = true
	if not vtHookedBackdrop[frame] then
		vtHookedBackdrop[frame] = true
		hooksecurefunc(frame, "SetBackdropColor", CorrectBackdropColor)
	end
	local bar = frame:GetParent()
	local bg = bar and bar.bg
	if bg and type(bg.SetVertexColor) == "function" and not vtHookedBg[bg] then
		vtHookedBg[bg] = true
		hooksecurefunc(bg, "SetVertexColor", CorrectBgColor)
	end
end

local function ApplyUFBackdrop()
	local db = E.db.ValuTools and E.db.ValuTools.globalStyle
	local enabled = db and db.applyBgToUnitFrames

	if not enabled then
		-- Nothing to unhook (hooksecurefunc can't be undone, and doesn't need
		-- to be - the setter hooks are no-ops while disabled). Force one real
		-- repaint now so ElvUI's own default color shows immediately instead
		-- of waiting for the next unrelated ElvUI refresh.
		pcall(E.UpdateBackdropColors, E)
		return
	end

	if not E.unitFrameElements then return end
	for frame in pairs(E.unitFrameElements) do
		if frame and not frame:IsForbidden() and frame.template then HookUFFrame(frame) end
	end
	ApplyUFBackdropColors()
end

-- ── Aura bars (Unitframes > <unit> > Aura Bars) ──────────────────────────────
-- These are Blizzard AuraContainer buttons, not oUF status bars, so nothing above
-- reaches them. ElvUI (Containers.lua, Auras_UpdateButton) builds each bar from:
--   button.statusbar    the used-up time, filled from the far end in ElvUI's backdrop
--                       color - this IS the visible background
--   button.dispelBorder the debuff color, covering the WHOLE bar underneath it
--   statusbar.backdrop  1px border plus a Center fill, also covering the whole bar
-- So a see-through statusbar alone would only show a dimmed debuff color. The debuff
-- color is cut off where the statusbar starts (the same anchoring ElvUI uses for
-- button.border) and the Center fill is hidden, leaving one layer in our color.
local AURA_BAR_FRAMES = { "ElvUF_Player", "ElvUF_Target", "ElvUF_Focus", "ElvUF_Pet" }
local auraBarStyled = setmetatable({}, { __mode = "k" }) -- [button] = true while ours
local lastAuraBarError = 0

local function AuraBarBgEnabled()
	local d = E.db.ValuTools and E.db.ValuTools.globalStyle
	return d and d.applyBgToAuraBars
end

local function ReportAuraBarError(err)
	local now = GetTime()
	if now - lastAuraBarError < 10 then return end
	lastAuraBarError = now
	E:Print("|cffff0000VT Global Style (aura bars):|r " .. tostring(err))
end

local function StyleAuraBar(container, button)
	local d = E.db.ValuTools.globalStyle
	local bar, color = button.statusbar, button.dispelBorder
	if not (bar and color) then return end

	auraBarStyled[button] = true
	bar:SetStatusBarColor(d.bgR or 0, d.bgG or 0, d.bgB or 0, d.bgA or 0.5)
	if bar.backdrop and bar.backdrop.Center then bar.backdrop.Center:Hide() end

	local near, far = "LEFT", "RIGHT"
	if container.reverseFill then
		near, far = far, near
	end
	color:ClearAllPoints()
	color:SetPoint("TOP", button)
	color:SetPoint("BOTTOM", button)
	color:SetPoint(near, button)
	color:SetPoint(far, bar:GetStatusBarTexture(), near)
end

-- ElvUI re-sets the statusbar color itself on every Auras_UpdateButton, but never
-- touches these two again after creating the button.
local function RestoreAuraBar(button)
	auraBarStyled[button] = nil
	local backdrop = button.statusbar.backdrop
	if backdrop and backdrop.Center then backdrop.Center:Show() end
	button.dispelBorder:ClearAllPoints()
	button.dispelBorder:SetAllPoints()
end

-- Post-hook on E:Auras_UpdateButton. Runs inside Blizzard's button setup, so an error
-- must not escape.
local function OnAuraButtonUpdated(_, container, button)
	if not container.isAuraBar or container.isTopAura then return end
	local ok, err = true, nil
	if AuraBarBgEnabled() then
		ok, err = pcall(StyleAuraBar, container, button)
	elseif auraBarStyled[button] then
		ok, err = pcall(RestoreAuraBar, button)
	end
	if not ok then ReportAuraBarError(err) end
end

-- Goes through ElvUI's own refresh, which skips itself while auras are secret (the
-- buttons can't be touched then). Bars created later are styled as they are built.
local function RefreshAuraBars()
	if not E.Auras_UpdateButtons then return end
	for _, name in ipairs(AURA_BAR_FRAMES) do
		local frame = _G[name]
		local bars = frame and frame.AuraBars
		if bars and bars.isAuraBar and bars.buttons then
			local ok, err = pcall(E.Auras_UpdateButtons, E, bars)
			if not ok then ReportAuraBarError(err) end
		end
	end
end

function VT:RefreshAllStyles()
	-- Invalidate the backdrop cache so any texture changes take effect.
	VT_BACKDROP = nil

	for frame in pairs(VT._styledFrames) do
		VT:ApplySegmentStyle(frame)
	end

	-- Notify modules that registered a font/style refresh callback.
	for _, cb in ipairs(VT.styleRefreshCallbacks) do
		pcall(cb)
	end

	ApplyUFBackdrop()
	RefreshAuraBars()
end

----------------------------------------------------------------
-- Module
----------------------------------------------------------------
VT:RegisterSubModule({
	init = function()
		-- Safety net: re-apply our colours if ElvUI does a media refresh.
		if E.UpdateMedia then
			hooksecurefunc(E, "UpdateMedia", function() VT:RefreshAllStyles() end)
		end

		if E.Auras_UpdateButton then
			hooksecurefunc(E, "Auras_UpdateButton", OnAuraButtonUpdated)
			RefreshAuraBars()
		end

		-- Bulk-refresh safety nets: call the FULL scan+paint (ApplyUFBackdrop),
		-- not just the paint-only pass - target/focus/arena frame elements can
		-- be constructed by ElvUI slightly later than player's (or recreated
		-- later, e.g. on a power-type change), and only a fresh scan of
		-- E.unitFrameElements discovers and hooks anything new. The per-frame
		-- setter hooks (installed in HookUFFrame) are what make correction
		-- robust against call paths OTHER than these two once a frame IS
		-- discovered - this pair is what keeps discovery itself from going
		-- stale after the very first scan.
		hooksecurefunc(E, "UpdateBackdropColors", ApplyUFBackdrop)
		if E.UpdateFrameTemplates then
			hooksecurefunc(E, "UpdateFrameTemplates", ApplyUFBackdrop)
		end

		-- Independent discovery path for bar.bg specifically: UF:SetStatusBarColor
		-- fires on every health/power color refresh (value change, power TYPE
		-- change, vehicle enter/exit - confirmed via ElvUI's own source,
		-- UnitFrames.lua) and re-tints bar.bg itself. This was part of the
		-- original design and was NEVER implicated in the crash that got fixed
		-- above (only the separate HandleStatusBarTemplate hook was) - restored
		-- as an extra, independent way to discover and correct a bar's bg
		-- without waiting on the next E.unitFrameElements rescan to have
		-- already found its backdrop first.
		local UF = E:GetModule("UnitFrames")
		if UF and UF.SetStatusBarColor then
			hooksecurefunc(UF, "SetStatusBarColor", function(_, bar)
				if not (bar and bar.bg and type(bar.bg.SetVertexColor) == "function") then
					return
				end
				local bd = bar.backdrop
				if bd and IsOwnedByUnitFrame(bd) then
					HookUFFrame(bd) -- opportunistic: also covers future SetBackdropColor calls on it
					CorrectBgColor(bar.bg)
				end
			end)
		end

		-- Initial scan, staggered rather than a single attempt - ElvUI doesn't
		-- necessarily finish constructing every unit frame's elements (target,
		-- focus, arena, etc.) within the same window as the player's own,
		-- especially on a slower login.
		local pewFrame = CreateFrame("Frame")
		pewFrame:RegisterEvent("PLAYER_ENTERING_WORLD")
		pewFrame:SetScript("OnEvent", function()
			for _, delay in ipairs({ 1, 3, 8 }) do
				C_Timer.After(delay, ApplyUFBackdrop)
			end
		end)
	end,

	options = function(args)
		local lsm = LSM()

		if not (args.appearance and args.appearance.args) then return end
		args.appearance.args.globalStyle = {
			order = 1,
			type = "group",
			name = "Global Style",
			args = {
				header = { order = 0, type = "header", name = "Global Style" },
				desc = {
					order = 1,
					type = "description",
					name = "Border/background colors, textures, and font applied to all ValuTools frames.\n"
						.. "Texture pickers use LibSharedMedia — leave blank to use the built-in flat texture.\n",
				},

				-- ── Colors ──────────────────────────────────────────────
				colorHeader = { order = 2, type = "header", name = "Colors" },
				borderColor = {
					order = 3,
					type = "color",
					name = "Border Color",
					get = function()
						local db = E.db.ValuTools.globalStyle
						return db.borderR, db.borderG, db.borderB
					end,
					set = function(_, r, g, b)
						local db = E.db.ValuTools.globalStyle
						db.borderR, db.borderG, db.borderB = r, g, b
						VT:RefreshAllStyles()
					end,
				},
				bgColor = {
					order = 4,
					type = "color",
					name = "Background Color",
					hasAlpha = true,
					get = function()
						local db = E.db.ValuTools.globalStyle
						return db.bgR, db.bgG, db.bgB, db.bgA
					end,
					set = function(_, r, g, b, a)
						local db = E.db.ValuTools.globalStyle
						db.bgR, db.bgG, db.bgB, db.bgA = r, g, b, a
						VT:RefreshAllStyles()
					end,
				},
				bgOpacity = {
					order = 4.5,
					type = "range",
					name = "Background Opacity",
					min = 0,
					max = 1,
					step = 0.1,
					get = function()
						local db = E.db.ValuTools.globalStyle
						return db.bgA or 0.5
					end,
					set = function(_, v)
						local db = E.db.ValuTools.globalStyle
						db.bgA = v
						VT:RefreshAllStyles()
					end,
				},
				applyBgToUF = {
					order = 5,
					type = "toggle",
					name = "Apply to Unit Frames",
					desc = "Apply the background color above to all ElvUI unit frame element backdrops.",
					get = function() return E.db.ValuTools.globalStyle.applyBgToUnitFrames end,
					set = function(_, v)
						E.db.ValuTools.globalStyle.applyBgToUnitFrames = v
						ApplyUFBackdrop()
					end,
				},

				applyBgToAuraBars = {
					order = 6,
					type = "toggle",
					name = "Apply to Aura Bars",
					desc = "Use the background color above behind ElvUI's unit frame Aura Bars (player, target, focus, pet).",
					get = function() return E.db.ValuTools.globalStyle.applyBgToAuraBars end,
					set = function(_, v)
						E.db.ValuTools.globalStyle.applyBgToAuraBars = v
						RefreshAuraBars()
					end,
				},

				-- ── Textures ─────────────────────────────────────────────
				texHeader = { order = 10, type = "header", name = "Textures" },
				texDesc = {
					order = 11,
					type = "description",
					name = "Select LibSharedMedia textures for borders and backgrounds. "
						.. "Leave blank to use the default flat texture.\n",
				},
				borderTex = {
					order = 12,
					type = "select",
					name = "Border Texture",
					dialogControl = "LSM30_Border",
					values = function() return lsm and lsm:HashTable("border") or {} end,
					get = function() return E.db.ValuTools.globalStyle.borderTex or "" end,
					set = function(_, v)
						E.db.ValuTools.globalStyle.borderTex = v
						VT_BACKDROP = nil
						VT:RefreshAllStyles()
					end,
				},
				borderTexReset = {
					order = 13,
					type = "execute",
					name = "Reset Border",
					desc = "Revert to the default flat border texture.",
					func = function()
						E.db.ValuTools.globalStyle.borderTex = ""
						VT_BACKDROP = nil
						VT:RefreshAllStyles()
					end,
				},
				bgTex = {
					order = 14,
					type = "select",
					name = "Background Texture",
					dialogControl = "LSM30_Background",
					values = function() return lsm and lsm:HashTable("background") or {} end,
					get = function() return E.db.ValuTools.globalStyle.bgTex or "" end,
					set = function(_, v)
						E.db.ValuTools.globalStyle.bgTex = v
						VT_BACKDROP = nil
						VT:RefreshAllStyles()
					end,
				},
				bgTexReset = {
					order = 15,
					type = "execute",
					name = "Reset Background",
					desc = "Revert to the default solid background texture.",
					func = function()
						E.db.ValuTools.globalStyle.bgTex = ""
						VT_BACKDROP = nil
						VT:RefreshAllStyles()
					end,
				},

				-- ── Font ─────────────────────────────────────────────────
				fontHeader = { order = 20, type = "header", name = "Font" },
				fontDesc = {
					order = 21,
					type = "description",
					name = "Font settings applied via |cffffd100VT:ApplyFontStyle()|r to ValuTools text elements. "
						.. "Defaults to Expressway (ElvUI's font). Leave blank to fall back to ElvUI's active font.\n",
				},
				fontName = {
					order = 22,
					type = "select",
					name = "Font",
					dialogControl = "LSM30_Font",
					values = function() return lsm and lsm:HashTable("font") or {} end,
					get = function() return E.db.ValuTools.globalStyle.fontName or "" end,
					set = function(_, v)
						E.db.ValuTools.globalStyle.fontName = v
						VT:RefreshAllStyles()
					end,
				},
				fontNameReset = {
					order = 23,
					type = "execute",
					name = "Reset Font",
					desc = "Revert to following ElvUI's active font.",
					func = function()
						E.db.ValuTools.globalStyle.fontName = ""
						VT:RefreshAllStyles()
					end,
				},
				fontOutline = {
					order = 24,
					type = "select",
					name = "Outline",
					values = { [""] = "None", OUTLINE = "Outline", THICKOUTLINE = "Thick Outline" },
					get = function() return E.db.ValuTools.globalStyle.fontOutline or "" end,
					set = function(_, v)
						E.db.ValuTools.globalStyle.fontOutline = v
						VT:RefreshAllStyles()
					end,
				},
				fontShadow = {
					order = 25,
					type = "toggle",
					name = "Shadow",
					get = function() return E.db.ValuTools.globalStyle.fontShadow end,
					set = function(_, v)
						E.db.ValuTools.globalStyle.fontShadow = v
						VT:RefreshAllStyles()
					end,
				},
				shadowOffsetX = {
					order = 26,
					type = "range",
					name = "Shadow X",
					desc = "Horizontal shadow offset.",
					min = -5,
					max = 5,
					step = 0.5,
					disabled = function() return not E.db.ValuTools.globalStyle.fontShadow end,
					get = function() return E.db.ValuTools.globalStyle.shadowOffsetX or 1 end,
					set = function(_, v)
						E.db.ValuTools.globalStyle.shadowOffsetX = v
						VT:RefreshAllStyles()
					end,
				},
				shadowOffsetY = {
					order = 27,
					type = "range",
					name = "Shadow Y",
					desc = "Vertical shadow offset.",
					min = -5,
					max = 5,
					step = 0.5,
					disabled = function() return not E.db.ValuTools.globalStyle.fontShadow end,
					get = function() return E.db.ValuTools.globalStyle.shadowOffsetY or -1 end,
					set = function(_, v)
						E.db.ValuTools.globalStyle.shadowOffsetY = v
						VT:RefreshAllStyles()
					end,
				},
			},
		}
	end,
})
