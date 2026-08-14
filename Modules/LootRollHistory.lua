local E, L, V, P, G = unpack(ElvUI)
local VT = E:GetModule("ValuTools")

----------------------------------------------------------------
-- Defaults
----------------------------------------------------------------
P.ValuTools.lootRollHistory = {
	enable = false,
}

----------------------------------------------------------------
-- The loot roll window (who rolled on what, and who won) lives in the lazy
-- addon Blizzard_GroupLootHistoryFrame and does not exist at addon load time
-- — we load it on demand and hook it on ADDON_LOADED.
-- Older frame names are kept for cross-version safety; only one will exist.
----------------------------------------------------------------
local HISTORY_FRAMES = {
	"GroupLootHistoryFrame",
	"LootHistoryFrame",
	"LootRollHistoryFrame",
}
local LAZY_ADDON = "Blizzard_GroupLootHistoryFrame"

local function GetDB() return E.db.ValuTools and E.db.ValuTools.lootRollHistory end

-- When true the next Show() call is allowed through (set by OpenLootHistory).
-- Reverts to false automatically so subsequent auto-shows are blocked again.
local allowShow = false
-- GetTime() of the last chat hyperlink click while the block is enabled.
--
-- CONFIRMED in-game (via temporary debug prints): a [Loot]/[View Loot Rolls] click
-- Shows the frame SYNCHRONOUSLY, NESTED INSIDE Blizzard's own SetItemRef execution -
-- our OnShow hook fired BEFORE a hooksecurefunc("SetItemRef", ...) post-hook ever got
-- a chance to update lastLinkClick (post-hooks only run after the ENTIRE original
-- call, including anything nested inside it, returns). Every OnShow saw a stale
-- lastLinkClick from long before the actual click, so the "recent window" check
-- always failed and every manual click got hidden as if it were an auto-open -
-- confirmed by the print order itself: "OnShow fired" printed BEFORE "SetItemRef
-- fired" for the SAME click. No amount of window-tuning could fix an ordering bug.
-- Fix: wrap SetItemRef directly (not hooksecurefunc) so lastLinkClick updates BEFORE
-- the original runs, and therefore before anything Show()n inside it. SetItemRef is
-- a plain, addon-extensible global (the standard hyperlink-click entry point, not a
-- secure/protected widget method) - wrapping it directly is the established, safe
-- pattern many addons already use for chat-link interception, unlike overriding an
-- actual secure method on a protected frame.
local lastLinkClick = 0
local RECENT_CLICK_WINDOW = 1 -- seconds
local hooked = {} -- frameName → true once HookScript is installed

local function HookHistoryFrame(frameName)
	if hooked[frameName] then return end
	local frame = _G[frameName]
	if not frame then return end
	hooked[frameName] = true
	frame:HookScript("OnShow", function(self)
		local db = GetDB()
		if not (db and db.enable) then return end
		-- TEMP DIAGNOSTIC round 2: the direct-wrap fix should have made this delta
		-- near-zero, but the click still does nothing - need fresh data to see why.
		-- Remove once root-caused.
		print(string.format("|cff00ccffVT LootDebug2:|r OnShow fired, delta=%.3fs allowShow=%s", GetTime() - lastLinkClick, tostring(allowShow)))
		if allowShow then
			allowShow = false -- consume the one-time allow
		elseif GetTime() - lastLinkClick <= RECENT_CLICK_WINDOW then
			print("|cff00ccffVT LootDebug2:|r  -> letting it stay open (within click window)")
			return -- a chat link click just asked for this — let it stay open
		else
			print("|cff00ccffVT LootDebug2:|r  -> hiding (outside click window)")
			self:Hide()
		end
	end)
end

-- Load the lazy addon (if present) so GroupLootHistoryFrame exists, then hook it.
-- Returns true once a history frame is available.
local function EnsureHistoryFrame()
	for _, name in ipairs(HISTORY_FRAMES) do
		if _G[name] then return true end
	end
	local load = (C_AddOns and C_AddOns.LoadAddOn) or _G.LoadAddOn -- luacheck: ignore 113
	if load then
		pcall(load, LAZY_ADDON)
		HookHistoryFrame("GroupLootHistoryFrame")
	end
	for _, name in ipairs(HISTORY_FRAMES) do
		if _G[name] then return true end
	end
	return false
end

----------------------------------------------------------------
-- Public: open the loot roll window, bypassing the auto-open block.
-- Works whether or not the block is enabled. Called by /vtloot and the
-- [Loot] chat-link handler.
----------------------------------------------------------------
function VT.OpenLootHistory()
	EnsureHistoryFrame()
	allowShow = true -- let it through our OnShow block (harmless when block is off)
	for _, name in ipairs(HISTORY_FRAMES) do
		local f = _G[name]
		if f then
			pcall(f.Show, f)
			return
		end
	end
	-- Nothing to show — don't leave the one-shot allow armed.
	allowShow = false
end

----------------------------------------------------------------
-- Register
----------------------------------------------------------------
VT:RegisterSubModule({
	init = function()
		-- Hook any frames already present.
		for _, name in ipairs(HISTORY_FRAMES) do
			pcall(HookHistoryFrame, name)
		end

		-- Hook GroupLootHistoryFrame once its lazy addon loads.
		local ef = CreateFrame("Frame")
		ef:RegisterEvent("ADDON_LOADED")
		ef:SetScript("OnEvent", function(_, _, addonName)
			if addonName == LAZY_ADDON then pcall(HookHistoryFrame, "GroupLootHistoryFrame") end
		end)

		-- Record chat hyperlink clicks so the OnShow hook above can recognise a
		-- [Loot]/[View Loot Rolls] click and let the resulting Show() through
		-- instead of blocking it as an auto-open. This is link-type-agnostic (no
		-- fragile string matching that breaks between WoW versions) and harmless
		-- for ordinary item/spell links, which never Show the loot window anyway.
		-- Direct wrap, not hooksecurefunc - see the comment on lastLinkClick above for
		-- why a post-hook can't work here.
		local origSetItemRef = _G.SetItemRef -- luacheck: ignore 113
		local function OurSetItemRef(...) -- luacheck: ignore 111 113
			local db = GetDB()
			if db and db.enable then lastLinkClick = GetTime() end
			-- TEMP DIAGNOSTIC round 2: confirm our wrapper actually fires, with what
			-- link, and that WE are the one still installed. Remove once root-caused.
			print(
				string.format(
					"|cff00ccffVT LootDebug2:|r SetItemRef fired, link=%s t=%.3f enable=%s",
					tostring((...)),
					lastLinkClick,
					tostring(db and db.enable)
				)
			)
			return origSetItemRef(...)
		end
		_G.SetItemRef = OurSetItemRef -- luacheck: ignore 122

		-- TEMP DIAGNOSTIC round 2: some other addon may install its OWN _G.SetItemRef
		-- replacement after ours and silently drop the chain, meaning our wrapper
		-- above never runs at all for a real click. (Checked RCLootCouncil's source -
		-- it does not reference SetItemRef anywhere, so it's not a confirmed suspect,
		-- just ruling it out.) Check a few seconds after login whether we're still the
		-- active SetItemRef. Remove once root-caused.
		C_Timer.After(3, function()
			local stillOurs = _G.SetItemRef == OurSetItemRef
			print("|cff00ccffVT LootDebug2:|r 3s after login, _G.SetItemRef is still our wrapper: " .. tostring(stillOurs))
			if not stillOurs then
				-- debug.getinfo is unavailable in the addon sandbox (debug table is nil) -
				-- issecurevariable is the WoW-native way to ask "which addon owns this
				-- global now" instead.
				local isSecure, taintedBy = issecurevariable(_G, "SetItemRef")
				print("|cff00ccffVT LootDebug2:|r  -> now owned by: isSecure=" .. tostring(isSecure) .. " addon=" .. tostring(taintedBy))
			end
		end)
	end,

	-- Options live under the Blizzard UI Tweaks tab (blizzardTweaks loads first in
	-- the TOC, so its group already exists when this runs).
	options = function(args)
		local bt = args.blizzardTweaks
		if not (bt and bt.args) then return end

		bt.args.lootHeader = { order = 40, type = "header", name = "Loot Roll Window" }
		bt.args.lootDesc = {
			order = 41,
			type = "description",
			name = "Stop the loot roll window — who rolled on what, and who won — from popping up "
				.. "automatically after a boss kill.\n"
				.. "You can still open it any time with |cffffd100/vtloot|r or by clicking a "
				.. "|cff00ccff[Loot]|r link in chat.\n",
		}
		bt.args.lootRollBlock = {
			order = 42,
			type = "toggle",
			name = "Block Auto-Open",
			desc = "Prevent the loot roll window from opening on its own. Manual opening still works.",
			get = function() return E.db.ValuTools.lootRollHistory.enable end,
			set = function(_, v) E.db.ValuTools.lootRollHistory.enable = v end,
		}
	end,
})
