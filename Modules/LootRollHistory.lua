local E, L, V, P, G = unpack(ElvUI)
local VT = E:GetModule("ValuTools")

----------------------------------------------------------------
-- Defaults
----------------------------------------------------------------
P.ValuTools.lootRollHistory = {
	enable = false,
}

----------------------------------------------------------------
-- Known frame names for the loot roll history across WoW versions
----------------------------------------------------------------
local HISTORY_FRAMES = {
	"LootHistoryFrame",
	"GroupLootHistoryFrame",
	"LootRollHistoryFrame",
}

local function GetDB() return E.db.ValuTools and E.db.ValuTools.lootRollHistory end

-- Set after ENCOUNTER_END so the first automatic appearance is suppressed.
-- Cleared once the frame is auto-hidden; subsequent shows (user manually opening) pass through.
local suppressNextShow = false

local function HookHistoryFrame(frameName)
	local frame = _G[frameName]
	if not frame then return end
	frame:HookScript("OnShow", function(self)
		local db = GetDB()
		if db and db.enable and suppressNextShow then
			suppressNextShow = false
			self:Hide()
		end
	end)
end

----------------------------------------------------------------
-- Register
----------------------------------------------------------------
VT:RegisterSubModule({
	init = function()
		for _, name in ipairs(HISTORY_FRAMES) do
			pcall(HookHistoryFrame, name)
		end

		-- Suppress only the first auto-show after each encounter ends.
		-- Auto-clear after 10 s so the user can manually reopen the frame later.
		local ef = CreateFrame("Frame")
		ef:RegisterEvent("ENCOUNTER_END")
		ef:SetScript("OnEvent", function()
			local db = GetDB()
			if db and db.enable then
				suppressNextShow = true
				C_Timer.After(10, function() suppressNextShow = false end)
			end
		end)
	end,

	options = function(args)
		args.lootRollHistory = {
			order = 14,
			type = "group",
			name = "Loot Roll History",
			args = {
				header = { order = 0, type = "header", name = "Loot Roll History" },
				desc = {
					order = 1,
					type = "description",
					name = "Automatically close the loot roll history frame that opens after a boss fight.\n",
				},
				enable = {
					order = 2,
					type = "toggle",
					name = "Enable",
					get = function() return E.db.ValuTools.lootRollHistory.enable end,
					set = function(_, v) E.db.ValuTools.lootRollHistory.enable = v end,
				},
			},
		}
	end,
})
