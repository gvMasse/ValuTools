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

-- Track unit frame element backdrops we've overridden
local vtUFOverrideFrames = {}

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

local function EnsureBackdrop()
	if not VT_BACKDROP then
		local db = E.db.ValuTools and E.db.ValuTools.globalStyle
		VT_BACKDROP = {
			bgFile = FetchLSM("background", db and db.bgTex) or E.media.blankTex,
			edgeFile = FetchLSM("border", db and db.borderTex) or E.media.blankTex,
			tile = false,
			tileSize = 0,
			edgeSize = 1,
			insets = { left = 1, right = 1, top = 1, bottom = 1 },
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

-- Shared callback assigned to every frame we track; called by ElvUI's UpdateBackdropColors.
local function UFBackdropCallback(self)
	local d = E.db.ValuTools and E.db.ValuTools.globalStyle
	if d and d.applyBgToUnitFrames then
		self:SetBackdropColor(d.bgR or 0, d.bgG or 0, d.bgB or 0, d.bgA or 0.5)
	elseif self.template == "Transparent" and E.media.backdropfadecolor then
		local cr, cg, cb, ca = unpack(E.media.backdropfadecolor)
		self:SetBackdropColor(cr, cg, cb, self.customBackdropAlpha or ca)
	elseif E.media.backdropcolor then
		local cr, cg, cb, ca = unpack(E.media.backdropcolor)
		self:SetBackdropColor(cr, cg, cb, self.customBackdropAlpha or ca)
	end
end

local function ApplyUFBackdrop()
	local db = E.db.ValuTools and E.db.ValuTools.globalStyle
	local enabled = db and db.applyBgToUnitFrames

	-- Restore all previously overridden frames (saved.orig may be nil for frames that had no callback)
	for frame, saved in pairs(vtUFOverrideFrames) do
		if frame and not frame:IsForbidden() then
			frame.callbackBackdropColor = saved.orig
			if frame.callbackBackdropColor then
				pcall(frame.callbackBackdropColor, frame)
			elseif frame.template == "Default" and E.media.backdropcolor then
				local r, g, b, a = unpack(E.media.backdropcolor)
				pcall(frame.SetBackdropColor, frame, r, g, b, frame.customBackdropAlpha or a)
			elseif frame.template == "Transparent" and E.media.backdropfadecolor then
				local r, g, b, a = unpack(E.media.backdropfadecolor)
				pcall(frame.SetBackdropColor, frame, r, g, b, frame.customBackdropAlpha or a)
			end
		end
	end
	wipe(vtUFOverrideFrames)

	if not enabled or not E.unitFrameElements then return end

	local bgR = (db and db.bgR) or 0
	local bgG = (db and db.bgG) or 0
	local bgB = (db and db.bgB) or 0
	local bgA = (db and db.bgA) or 0.5

	-- Override Default AND Transparent template backdrops — health bar backdrops
	-- use Default (StatusBarBlackBackdrop), power bar backdrops use Transparent.
	-- Both must be overridden or the visible area remains unchanged.
	for frame in pairs(E.unitFrameElements) do
		if frame and not frame:IsForbidden() and (frame.template == "Default" or frame.template == "Transparent") then
			vtUFOverrideFrames[frame] = { orig = frame.callbackBackdropColor }
			frame.callbackBackdropColor = UFBackdropCallback
			pcall(frame.SetBackdropColor, frame, bgR, bgG, bgB, bgA)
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
		-- Safety net: re-apply our colours if ElvUI does a media refresh
		if E.UpdateMedia then hooksecurefunc(E, "UpdateMedia", function() VT:RefreshAllStyles() end) end
		-- Apply UF backdrop after unit frames are fully initialised
		local pewFrame = CreateFrame("Frame")
		pewFrame:RegisterEvent("PLAYER_ENTERING_WORLD")
		pewFrame:SetScript("OnEvent", function()
			C_Timer.After(1, function() ApplyUFBackdrop() end)
		end)
		-- Power bars: UF:HandleStatusBarTemplate replaces callbackBackdropColor with
		-- StatusBarBlackBackdrop AND calls SetBackdropColor(0,0,0,1) directly.
		-- Restore both so that the color sticks and future UpdateBackdropColors calls
		-- also use our color instead of resetting to black.
		local UF = E:GetModule("UnitFrames")
		if UF and UF.HandleStatusBarTemplate then
			hooksecurefunc(UF, "HandleStatusBarTemplate", function(_, statusBar)
				local bd = statusBar and statusBar.backdrop
				if not bd or not vtUFOverrideFrames[bd] then return end
				local d = E.db.ValuTools and E.db.ValuTools.globalStyle
				if not d or not d.applyBgToUnitFrames then return end
				bd.callbackBackdropColor = UFBackdropCallback
				pcall(bd.SetBackdropColor, bd, d.bgR or 0, d.bgG or 0, d.bgB or 0, d.bgA or 0.5)
			end)
		end
	end,

	options = function(args)
		local lsm = LSM()

		args.globalStyle = {
			order = 0,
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
