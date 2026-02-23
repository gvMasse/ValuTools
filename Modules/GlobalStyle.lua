local E, L, V, P, G = unpack(ElvUI)
local VT = E:GetModule("ValuTools")

----------------------------------------------------------------
-- Defaults
----------------------------------------------------------------
P.ValuTools.globalStyle = {
	borderR = 0, borderG = 0, borderB = 0,
	bgR     = 0, bgG     = 0, bgB     = 0, bgA = 0.5,
}

VT._styledFrames = VT._styledFrames or {}

-- Cached backdrop table (built lazily once E.media is ready)
local VT_BACKDROP

local function EnsureBackdrop()
	if not VT_BACKDROP then
		VT_BACKDROP = {
			bgFile   = E.media.blankTex,
			edgeFile = E.media.blankTex,
			tile     = false, tileSize = 0,
			edgeSize = 1,
			insets   = { left=1, right=1, top=1, bottom=1 },
		}
	end
	return VT_BACKDROP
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
	local bR  = (db and db.borderR) or 0
	local bG  = (db and db.borderG) or 0
	local bB  = (db and db.borderB) or 0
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

function VT:RefreshAllStyles()
	for frame in pairs(VT._styledFrames) do
		VT:ApplySegmentStyle(frame)
	end
end

----------------------------------------------------------------
-- Module
----------------------------------------------------------------
VT:RegisterSubModule({
	init = function()
		-- Safety net: re-apply our colours if ElvUI does a media refresh
		if E.UpdateMedia then
			hooksecurefunc(E, "UpdateMedia", function()
				VT:RefreshAllStyles()
			end)
		end
	end,

	options = function(args)
		args.globalStyle = {
			order = 0, type = "group", name = "Global Style",
			args = {
				header = { order = 0, type = "header", name = "Global Style" },
				desc = {
					order = 1, type = "description",
					name = "Border and background colour applied to all ValuTools segment/button frames.\n",
				},
				borderColor = {
					order = 2, type = "color", name = "Border Color",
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
					order = 3, type = "color", name = "Background Color", hasAlpha = true,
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
			},
		}
	end,
})
