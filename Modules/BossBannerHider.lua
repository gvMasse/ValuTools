local E, L, V, P, G = unpack(ElvUI)
local VT = E:GetModule("ValuTools")

----------------------------------------------------------------
-- Defaults
----------------------------------------------------------------
P.ValuTools.bossBannerHider = {
	enable = false,
}

----------------------------------------------------------------
-- Known frame names for the boss-defeated banner across WoW versions
----------------------------------------------------------------
local BANNER_FRAMES = {
	"BossBanner",
	"EncounterBannerFrame",
	"BossDefeatedBannerFrame",
}

local function GetDB() return E.db.ValuTools and E.db.ValuTools.bossBannerHider end

local function HookBannerFrame(frameName)
	local frame = _G[frameName]
	if not frame then return end
	frame:HookScript("OnShow", function(self)
		local db = GetDB()
		if db and db.enable then self:Hide() end
	end)
end

----------------------------------------------------------------
-- Register
----------------------------------------------------------------
VT:RegisterSubModule({
	init = function()
		for _, name in ipairs(BANNER_FRAMES) do
			pcall(HookBannerFrame, name)
		end
	end,

	options = function(args)
		args.bossBannerHider = {
			order = 13,
			type = "group",
			name = "Boss Banner Hider",
			args = {
				header = { order = 0, type = "header", name = "Boss Banner Hider" },
				desc = {
					order = 1,
					type = "description",
					name = "Hide the animated banner that appears after a boss is defeated.\n",
				},
				enable = {
					order = 2,
					type = "toggle",
					name = "Enable",
					get = function() return E.db.ValuTools.bossBannerHider.enable end,
					set = function(_, v) E.db.ValuTools.bossBannerHider.enable = v end,
				},
			},
		}
	end,
})
