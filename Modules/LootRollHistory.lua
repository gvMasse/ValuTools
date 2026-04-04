local E, L, V, P, G = unpack(ElvUI)
local VT = E:GetModule("ValuTools")

----------------------------------------------------------------
-- Defaults
----------------------------------------------------------------
P.ValuTools.lootRollHistory = {
	enable = false,
}

----------------------------------------------------------------
-- Known frame names for the loot roll history across WoW versions.
-- GroupLootHistoryFrame lives in the lazy addon Blizzard_GroupLootHistoryFrame
-- and does not exist at addon load time — we hook it on ADDON_LOADED.
----------------------------------------------------------------
local HISTORY_FRAMES = {
	"LootHistoryFrame",
	"GroupLootHistoryFrame",
	"LootRollHistoryFrame",
}
local LAZY_ADDON = "Blizzard_GroupLootHistoryFrame"

local function GetDB() return E.db.ValuTools and E.db.ValuTools.lootRollHistory end

-- When true the next Show() call is allowed through (set by OpenLootHistory).
-- Reverts to false automatically so subsequent auto-shows are blocked again.
local allowShow = false
local hooked = {} -- frameName → true once HookScript is installed

local function HookHistoryFrame(frameName)
	if hooked[frameName] then return end
	local frame = _G[frameName]
	if not frame then return end
	hooked[frameName] = true
	frame:HookScript("OnShow", function(self)
		local db = GetDB()
		if not (db and db.enable) then return end
		if allowShow then
			allowShow = false -- consume the one-time allow
		else
			self:Hide()
		end
	end)
end

----------------------------------------------------------------
-- Public: open the loot history frame, bypassing the block.
-- Loads the lazy addon if needed, then shows whichever frame exists.
-- Called by /vtloot in Core.lua.
----------------------------------------------------------------
function VT.OpenLootHistory()
	local db = GetDB()
	if not (db and db.enable) then
		-- Module disabled — just try to show normally.
		for _, name in ipairs(HISTORY_FRAMES) do
			local f = _G[name]
			if f then
				pcall(f.Show, f)
				return
			end
		end
		return
	end

	-- Ensure the lazy addon is loaded so GroupLootHistoryFrame exists.
	if not _G["GroupLootHistoryFrame"] then
		local ok = pcall(_G.LoadAddOn, LAZY_ADDON) -- luacheck: ignore 113
		if ok then HookHistoryFrame("GroupLootHistoryFrame") end
	end

	allowShow = true
	for _, name in ipairs(HISTORY_FRAMES) do
		local f = _G[name]
		if f then
			pcall(f.Show, f)
			return
		end
	end
	-- If nothing found, reset the flag.
	allowShow = false
end

----------------------------------------------------------------
-- Register
----------------------------------------------------------------
VT:RegisterSubModule({
	init = function()
		-- Hook any frames already present (LootHistoryFrame, LootRollHistoryFrame).
		for _, name in ipairs(HISTORY_FRAMES) do
			pcall(HookHistoryFrame, name)
		end

		-- Hook GroupLootHistoryFrame once its lazy addon loads.
		local ef = CreateFrame("Frame")
		ef:RegisterEvent("ADDON_LOADED")
		ef:SetScript("OnEvent", function(_, _, addonName)
			if addonName == LAZY_ADDON then pcall(HookHistoryFrame, "GroupLootHistoryFrame") end
		end)

		-- Intercept [Loot] chat hyperlink clicks.
		-- SetItemRef is a post-hook: our OnShow already hid the frame by the time
		-- this fires, so we just re-open it via OpenLootHistory().
		-- Link type is "loot" or "grouploot" depending on WoW version — handle both.
		hooksecurefunc("SetItemRef", function(link) -- luacheck: ignore 113
			local db = GetDB()
			if not (db and db.enable) then return end
			if not link then return end
			local ok, t = pcall(string.match, link, "^([^:]+)")
			if ok and (t == "loot" or t == "grouploot") then VT.OpenLootHistory() end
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
					name = "Block the loot roll history frame from opening automatically.\n" .. "Use /vtloot to open it manually.\n",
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
