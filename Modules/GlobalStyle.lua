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
-- ElvUI registers a per-frame callbackBackdropColor = UF.StatusBarBlackBackdrop
-- on power-bar backdrop child frames.  Every time UpdateBackdropColors or
-- SetTemplate (UpdateFrameTemplates) runs it calls frame:callbackBackdropColor()
-- which resets the color to opaque black, discarding any SetBackdropColor call
-- made afterwards.
--
-- Strategy: replace callbackBackdropColor with our own function so ElvUI's
-- own machinery paints our color instead of black.  For frames that have no
-- callback (health-bar backdrops), we re-apply after UpdateBackdropColors via
-- a post-hook as a fallback.
--
-- vtUFOverrideFrames  – ALL UF element frames we track (with or without callback)
-- vtUFCallbackPatched – subset whose callbackBackdropColor we replaced
local vtUFOverrideFrames = {}
local vtUFCallbackPatched = {}
local vtUF_REF = nil -- UnitFrames module ref, set in init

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
		if db.fontName and db.fontName ~= "" then fontPath = FetchLSM("font", db.fontName) or fontPath end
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
function VT:RegisterStyleRefresh(callback) VT.styleRefreshCallbacks[#VT.styleRefreshCallbacks + 1] = callback end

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

-- Applied by our custom callback AND by the post-hook fallback.
-- Targets both the backdrop FRAME (SetBackdropColor) and the bar's background
-- TEXTURE (bar.bg:SetVertexColor) — the latter renders on top of the backdrop
-- frame and is the main visible "dark background" the user sees.
local function ApplyUFBackdropColors()
	local d = E.db.ValuTools and E.db.ValuTools.globalStyle
	if not d or not d.applyBgToUnitFrames then return end
	local r, g, b, a = d.bgR or 0, d.bgG or 0, d.bgB or 0, d.bgA or 0.5
	for frame in pairs(vtUFOverrideFrames) do
		if frame and not frame:IsForbidden() then
			pcall(frame.SetBackdropColor, frame, r, g, b, a)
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

-- Replaces UF.StatusBarBlackBackdrop on patched power-bar backdrop frames.
-- Called by ElvUI's own UpdateBackdropColors/SetTemplate machinery.
local function VTUFBackdropCallback(self)
	local d = E.db.ValuTools and E.db.ValuTools.globalStyle
	if d and d.applyBgToUnitFrames then
		self:SetBackdropColor(d.bgR or 0, d.bgG or 0, d.bgB or 0, d.bgA or 0.5)
	else
		self:SetBackdropColor(0, 0, 0, 1) -- feature disabled: fall back to black
	end
end

-- Patch a single UF element frame: replace its callbackBackdropColor so ElvUI's
-- own update cycle applies our colour instead of black.
local function PatchUFFrame(frame)
	if not frame or frame:IsForbidden() then return end
	if not frame.callbackBackdropColor then return end
	if vtUFCallbackPatched[frame] then return end
	if not IsOwnedByUnitFrame(frame) then return end
	frame.callbackBackdropColor = VTUFBackdropCallback
	vtUFCallbackPatched[frame] = true
	vtUFOverrideFrames[frame] = true
end

local function ApplyUFBackdrop()
	local db = E.db.ValuTools and E.db.ValuTools.globalStyle
	local enabled = db and db.applyBgToUnitFrames

	if not enabled then
		-- Restore original callback on patched frames, reset to black, let ElvUI resync.
		for frame in pairs(vtUFCallbackPatched) do
			if frame and not frame:IsForbidden() then frame.callbackBackdropColor = vtUF_REF and vtUF_REF.StatusBarBlackBackdrop or nil end
		end
		wipe(vtUFCallbackPatched)
		wipe(vtUFOverrideFrames)
		pcall(E.UpdateBackdropColors, E)
		return
	end

	if not E.unitFrameElements then return end
	for frame in pairs(E.unitFrameElements) do
		if frame and not frame:IsForbidden() and frame.template and IsOwnedByUnitFrame(frame) then
			vtUFOverrideFrames[frame] = true -- track for fallback post-hook
			PatchUFFrame(frame) -- replace callback if present
		end
	end
	ApplyUFBackdropColors()
end

-- Debug helper: prints UF backdrop state for known unit frames.
-- Called via /vtdebuguf slash command from Core.lua.
function VT:DebugUFBackdrops()
	local d = E.db.ValuTools and E.db.ValuTools.globalStyle
	print("|cffffd100=== VT UF Backdrop Debug ===|r")
	print("applyBgToUnitFrames:", d and d.applyBgToUnitFrames)
	print("bgColor r/g/b/a:", d and d.bgR, d and d.bgG, d and d.bgB, d and d.bgA)

	local ufCount = 0
	if E.unitFrameElements then
		for _ in pairs(E.unitFrameElements) do
			ufCount = ufCount + 1
		end
	end
	print("E.unitFrameElements count:", ufCount)

	local overrideCount, patchedCount = 0, 0
	for _ in pairs(vtUFOverrideFrames) do
		overrideCount = overrideCount + 1
	end
	for _ in pairs(vtUFCallbackPatched) do
		patchedCount = patchedCount + 1
	end
	print("vtUFOverrideFrames:", overrideCount, "  vtUFCallbackPatched:", patchedCount)

	-- Inspect known ElvUI unit frame power bars directly
	local known = { "ElvUF_Player", "ElvUF_Target", "ElvUF_Pet", "ElvUF_Focus" }
	for _, name in ipairs(known) do
		local uf = _G[name]
		if uf and uf.Power then
			local bd = uf.Power.backdrop
			if bd then
				local r, g, b, a = bd:GetBackdropColor()
				local cb = tostring(bd.callbackBackdropColor)
				print(name .. ".Power.backdrop color:", r, g, b, a)
				print(name .. ".Power.backdrop callback:", cb)
				print(name .. ".Power.backdrop inOverride:", vtUFOverrideFrames[bd] == true)
				print(name .. ".Power.backdrop inUFElements:", E.unitFrameElements and E.unitFrameElements[bd] == true)
			else
				print(name .. ".Power.backdrop: NIL")
			end
		else
			print(name .. ": no Power")
		end
	end

	-- Force a full re-apply and show result
	print("--- Forcing ApplyUFBackdrop ---")
	ApplyUFBackdrop()
	for _, name in ipairs(known) do
		local uf = _G[name]
		if uf and uf.Power and uf.Power.backdrop then
			local r, g, b, a = uf.Power.backdrop:GetBackdropColor()
			print(name .. ".Power.backdrop AFTER force:", r, g, b, a)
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
end

----------------------------------------------------------------
-- Module
----------------------------------------------------------------
VT:RegisterSubModule({
	init = function()
		vtUF_REF = E:GetModule("UnitFrames")

		-- Safety net: re-apply our colours if ElvUI does a media refresh.
		if E.UpdateMedia then hooksecurefunc(E, "UpdateMedia", function() VT:RefreshAllStyles() end) end

		-- Fallback post-hook: for UF elements without callbackBackdropColor (health-bar
		-- backdrops) that UpdateBackdropColors resets to ElvUI's backdrop colour.
		-- Callback-patched power-bar frames are already handled by VTUFBackdropCallback,
		-- but calling ApplyUFBackdropColors again on them is harmless.
		hooksecurefunc(E, "UpdateBackdropColors", ApplyUFBackdropColors)

		-- UpdateFrameTemplates (called by UpdateMediaItems) fires SetTemplate on all
		-- UF elements, which invokes callbackBackdropColor.  Patched frames get our
		-- colour via VTUFBackdropCallback; non-callback frames need the post-hook.
		if E.UpdateFrameTemplates then hooksecurefunc(E, "UpdateFrameTemplates", ApplyUFBackdropColors) end

		-- HandleStatusBarTemplate resets callbackBackdropColor back to
		-- StatusBarBlackBackdrop (and calls SetBackdropColor(0,0,0,1)) on power-type
		-- change or vehicle enter.  Re-patch the frame immediately after.
		local UF = vtUF_REF
		if UF and UF.HandleStatusBarTemplate then
			hooksecurefunc(UF, "HandleStatusBarTemplate", function(_, statusBar)
				local d = E.db.ValuTools and E.db.ValuTools.globalStyle
				if not d or not d.applyBgToUnitFrames then return end
				-- Mirror HandleStatusBarTemplate's internal frame resolution.
				local frame = statusBar and statusBar.backdrop
				if not frame then
					local parent = statusBar and statusBar:GetParent()
					frame = parent and parent.template and parent
				end
				if not frame then return end
				-- Remove stale patch flag so PatchUFFrame re-applies the callback.
				vtUFCallbackPatched[frame] = nil
				PatchUFFrame(frame)
				if vtUFOverrideFrames[frame] then
					local r, g, b, a = d.bgR or 0, d.bgG or 0, d.bgB or 0, d.bgA or 0.5
					pcall(frame.SetBackdropColor, frame, r, g, b, a)
				end
			end)
		end

		-- SetStatusBarColor fires on every power update and resets bar.bg:SetVertexColor
		-- to ElvUI's computed opacity.  Re-apply our alpha immediately after.
		-- Guard with IsOwnedByUnitFrame: E.unitFrameElements includes GameTooltipStatusBar
		-- and tooltip progress-bar pools; tainting their bg causes GameTooltip layout errors.
		if UF and UF.SetStatusBarColor then
			hooksecurefunc(UF, "SetStatusBarColor", function(_, bar)
				local d = E.db.ValuTools and E.db.ValuTools.globalStyle
				if not d or not d.applyBgToUnitFrames then return end
				local bd = bar and bar.backdrop
				if bd and vtUFOverrideFrames[bd] and bar.bg and IsOwnedByUnitFrame(bd) then
					pcall(bar.bg.SetVertexColor, bar.bg, d.bgR or 0, d.bgG or 0, d.bgB or 0, d.bgA or 0.5)
				end
			end)
		end

		-- Initial scan: 1 s after PLAYER_ENTERING_WORLD so all UF elements exist.
		local pewFrame = CreateFrame("Frame")
		pewFrame:RegisterEvent("PLAYER_ENTERING_WORLD")
		pewFrame:SetScript("OnEvent", function()
			C_Timer.After(1, function() ApplyUFBackdrop() end)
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

				-- ── Textures ─────────────────────────────────────────────
				texHeader = { order = 10, type = "header", name = "Textures" },
				texDesc = {
					order = 11,
					type = "description",
					name = "Select LibSharedMedia textures for borders and backgrounds. " .. "Leave blank to use the default flat texture.\n",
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
