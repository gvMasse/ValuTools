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

-- Diagnostic prints (no debug command needed - fire on their own). Rate-limited
-- PER KEY, not shared, so one message type can never mask another - the same
-- "shared cooldown hides other data" bug already found and fixed once this
-- session for the Bloodlust secret-aura probe.
local lastLootDiagPrint = {}
local function ReportLootDiag(key, msg)
	local now = GetTime()
	if lastLootDiagPrint[key] and now - lastLootDiagPrint[key] < 2 then return end
	lastLootDiagPrint[key] = now
	E:Print("|cffff0000VT LootRollHistory:|r " .. msg)
end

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
			ReportLootDiag("onshow_allow", frameName .. " OnShow: allowed via /vtloot's one-shot flag.")
		elseif GetTime() - lastLinkClick <= RECENT_CLICK_WINDOW then
			ReportLootDiag("onshow_recent", frameName .. " OnShow: recognised a recent chat-link click, letting it stay open.")
			return -- a chat link click just asked for this — let it stay open
		else
			ReportLootDiag(
				"onshow_hide",
				frameName
					.. " OnShow: treated as an auto-open and HID it (no recent click seen - lastLinkClick age = "
					.. string.format("%.1f", GetTime() - lastLinkClick)
					.. "s)."
			)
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
-- Wrap ToggleLootHistoryFrame so a [Loot]/[View Loot Rolls] chat-link click is
-- recognised as a manual open (see the BUG comments below for why this exists
-- and why it's structured as a retried, idempotent helper rather than a
-- one-shot check).
----------------------------------------------------------------
local toggleWrapped = false
local function EnsureToggleWrapped()
	if toggleWrapped then return end
	if not _G.ToggleLootHistoryFrame then return end
	toggleWrapped = true
	ReportLootDiag("toggle_wrapped", "wrapped _G.ToggleLootHistoryFrame successfully.")
	-- BUG (fixed): clicking [Loot]/[View Loot Rolls] in chat still didn't open
	-- the window (with Block Auto-Open on). CONFIRMED via Blizzard's actual
	-- client source (Blizzard_ChatFrameBase/Shared/SlashCommands.lua,
	-- OPEN_LOOT_HISTORY): that text is NOT a hyperlink at all - it's a
	-- slash-command-style chat link. Clicking it runs a registered slash
	-- command that calls ToggleLootHistoryFrame() directly, never touching
	-- SetItemRef. So lastLinkClick never got set for this click, the "was
	-- this a recent manual click" check always failed, and our own OnShow
	-- hook immediately hid the window Blizzard had just correctly opened -
	-- the click wasn't being ignored, we were closing it ourselves right
	-- after. Fix: wrap ToggleLootHistoryFrame itself the same way SetItemRef
	-- is wrapped above (direct wrap, not hooksecurefunc - it very plausibly
	-- calls Show() synchronously inside itself too, same nested-call
	-- ordering problem the SetItemRef fix above already had to solve once).
	-- ToggleLootHistoryFrame is a plain, addon-extensible Blizzard global
	-- (called from chat/slash-command handling, not secure/combat UI) -
	-- same safety class as SetItemRef itself.
	local origToggle = _G.ToggleLootHistoryFrame -- luacheck: ignore 113
	_G.ToggleLootHistoryFrame = function(...) -- luacheck: ignore 111 113 122
		local db = GetDB()
		if db and db.enable then lastLinkClick = GetTime() end
		ReportLootDiag("toggle_called", "ToggleLootHistoryFrame() was called (Block Auto-Open = " .. tostring(db and db.enable) .. ").")
		-- BUG (fixed): tracking the click was never enough on its own - live data
		-- confirmed a click WAS detected (SetItemRef/toggle fired) but the panel
		-- still never appeared. If the lazy addon (Blizzard_GroupLootHistoryFrame)
		-- hasn't loaded yet (nobody has rolled on loot this session), Blizzard's
		-- own click handler has nothing to Show() and can silently do nothing,
		-- regardless of how correctly we recognise the click as recent. Ensure the
		-- frame actually exists BEFORE calling the original, not just track that a
		-- click happened.
		EnsureHistoryFrame()
		return origToggle(...)
	end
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

		-- BUG (fixed): user reported the click stopped working again later, with
		-- no code changes to this file in between. EnsureToggleWrapped() above
		-- was previously a ONE-TIME `if _G.ToggleLootHistoryFrame then` check run
		-- only from here at init() - if that global didn't exist YET at that
		-- exact moment, the wrap never got installed for the rest of the
		-- session, ever (unlike GroupLootHistoryFrame's own frame hook, which
		-- already retries via ADDON_LOADED below - the FUNCTION wrap had no
		-- equivalent retry at all). Checked Blizzard's current live source tree
		-- (via the GitHub API, not a guess) for where GroupLootHistoryFrame /
		-- ToggleLootHistoryFrame actually live now - Blizzard_GroupLootHistoryFrame
		-- doesn't exist as its own top-level addon folder in the current tree at
		-- all, consistent with Blizzard having consolidated it into something
		-- else without a clean file to point at. Rather than guess the new
		-- location, made the wrap robust to not knowing it: EnsureToggleWrapped
		-- is idempotent and now retried from multiple points - immediately, on
		-- EVERY ADDON_LOADED (widened from just the one specific lazy addon name,
		-- since we no longer know for sure which addon defines it), and on a
		-- short timer for the first ~15s after login - so whenever Blizzard
		-- actually defines the global, this addon catches it instead of
		-- depending on a one-shot check racing it.
		EnsureToggleWrapped()
		for _, delay in ipairs({ 1, 3, 5, 10, 15 }) do
			C_Timer.After(delay, EnsureToggleWrapped)
		end

		-- Hook GroupLootHistoryFrame once its lazy addon loads, and retry the
		-- ToggleLootHistoryFrame wrap on every ADDON_LOADED too (see above).
		local ef = CreateFrame("Frame")
		ef:RegisterEvent("ADDON_LOADED")
		ef:SetScript("OnEvent", function(_, _, addonName)
			if addonName == LAZY_ADDON then pcall(HookHistoryFrame, "GroupLootHistoryFrame") end
			pcall(EnsureToggleWrapped)
		end)

		-- Record chat hyperlink clicks so the OnShow hook above can recognise a
		-- manual open and let the resulting Show() through instead of blocking it
		-- as an auto-open. This is link-type-agnostic (no fragile string matching
		-- that breaks between WoW versions) and harmless for ordinary item/spell
		-- links, which never Show the loot window anyway.
		-- Direct wrap, not hooksecurefunc - see the comment on lastLinkClick above for
		-- why a post-hook can't work here.
		local origSetItemRef = _G.SetItemRef -- luacheck: ignore 113
		_G.SetItemRef = function(link, ...) -- luacheck: ignore 111 113 122
			local db = GetDB()
			if db and db.enable then lastLinkClick = GetTime() end
			if type(link) == "string" and link:lower():find("loot") then
				ReportLootDiag("setitemref_loot", "SetItemRef() called with a loot-related link: " .. tostring(link))
				-- BUG (fixed): same gap as ToggleLootHistoryFrame above - a
				-- "lootHistory:<id>" style link (confirmed live - a DIFFERENT
				-- mechanism from the OPEN_LOOT_HISTORY slash command this file
				-- already handles) was detected here, but the panel still never
				-- showed. Ensure the frame exists before the original runs.
				EnsureHistoryFrame()
			end
			return origSetItemRef(link, ...)
		end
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
