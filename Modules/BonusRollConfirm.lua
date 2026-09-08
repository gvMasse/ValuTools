local E, L, V, P, G = unpack(ElvUI)
local VT = E:GetModule("ValuTools")

-- Ported from a reference addon (BonusRollConfirm) the user tried, not installed as
-- its own addon - adapted to VT's own module conventions, then re-scoped after a
-- live report that it "hides the frame for bonus roll".
--
-- ROOT CAUSE (confirmed via Blizzard's actual client source,
-- Blizzard_UIPanels_Game/Mainline/GroupLootFrame.lua, not a guess): the original
-- port recursively hooked EVERY Button-type descendant of BonusRollFrame, treating
-- any non-Roll button as a "Pass" button and wrapping it with a confirmation popup
-- too. Two problems with that:
--   1. There is no "Pass" button at all in the current client - grepped the whole
--      file for "pass" (any case), zero matches. Passing is just letting the timer
--      expire; the reference addon's Pass feature is stale/legacy.
--   2. BonusRollFrame DOES have other real buttons in its tree (e.g.
--      PromptFrame.EncounterJournalLinkButton, which opens the Encounter Journal),
--      and the recursive walk was wrapping those too - clicking one of those showed
--      an irrelevant "Pass on this bonus roll?" popup.
-- BonusRollFrame itself is rendered as a genuinely time-limited AlertFrame subsystem
-- (frame.endTime = time() + duration, with its own visible countdown) - so ANY
-- delay from a wrongly-triggered popup risked the underlying timer expiring while
-- the user was busy dismissing something unrelated, which is what "hides the frame"
-- almost certainly was: not a crash, the bonus roll opportunity itself timing out.
--
-- FIX: only ever hook the ONE confirmed, stable, by-name button -
-- BonusRollFrame.PromptFrame.RollButton (confirmed in Blizzard's own source,
-- BonusRollFrame_StartBonusRoll: reconfigures the SAME persistent frame/buttons on
-- every new bonus roll opportunity, never recreates them - hooking once is safe).
-- No recursive walk, no Pass feature.

----------------------------------------------------------------
-- Defaults
----------------------------------------------------------------
P.ValuTools.bonusRollConfirm = {
	enable = false,
}

local function IsEnabled()
	local db = E.db.ValuTools and E.db.ValuTools.bonusRollConfirm
	return db and db.enable
end

----------------------------------------------------------------
-- Confirmation popup
----------------------------------------------------------------
StaticPopupDialogs["VT_BONUS_ROLL_CONFIRM"] = {
	text = "Are you sure you want to use your bonus roll?",
	button1 = "Confirm",
	button2 = "Cancel",
	OnAccept = nil, -- set per-use, right before StaticPopup_Show
	timeout = 0,
	whileDead = false,
	hideOnEscape = true,
	preferredIndex = 3,
}

----------------------------------------------------------------
-- Hook only the Roll button
----------------------------------------------------------------
local rollButtonHooked = false

local function HookRollButton()
	if rollButtonHooked then return end
	if not BonusRollFrame then return end -- luacheck: ignore 113

	local btn = BonusRollFrame.PromptFrame and BonusRollFrame.PromptFrame.RollButton -- luacheck: ignore 113
	if not btn then return end

	local originalOnClick = btn:GetScript("OnClick")
	if not originalOnClick then return end

	btn:SetScript("OnClick", function(self, button, down)
		if not IsEnabled() then
			originalOnClick(self, button, down)
			return
		end
		StaticPopupDialogs["VT_BONUS_ROLL_CONFIRM"].OnAccept = function() originalOnClick(self, button, down) end
		StaticPopup_Show("VT_BONUS_ROLL_CONFIRM") -- luacheck: ignore 113
	end)

	rollButtonHooked = true
end

----------------------------------------------------------------
-- Register
----------------------------------------------------------------
VT:RegisterSubModule({
	init = function()
		if BonusRollFrame_StartBonusRoll then -- luacheck: ignore 113
			hooksecurefunc("BonusRollFrame_StartBonusRoll", HookRollButton)
		end

		local ef = CreateFrame("Frame")
		ef:RegisterEvent("BONUS_ROLL_STARTED")
		ef:SetScript("OnEvent", HookRollButton)

		HookRollButton() -- in case the frame already exists (e.g. after a UI reload)
	end,

	options = function(args)
		-- Moved under Misc > QoL (2026-09-08, options revamp) alongside
		-- ReleaseGuard and FriendlyNameplates.
		local qol = args.tweaks and args.tweaks.args and args.tweaks.args.qol
		if not (qol and qol.args) then return end

		qol.args.bonusRollConfirm = {
			order = 2,
			type = "group",
			name = "Bonus Roll Confirm",
			args = {
				header = { order = 0, type = "header", name = "Bonus Roll Confirm" },
				desc = {
					order = 1,
					type = "description",
					name = "Adds a confirmation prompt before a bonus roll actually fires, so a misclick " .. "during loot doesn't spend one.\n",
				},
				enable = {
					order = 2,
					type = "toggle",
					name = "Enable",
					get = function() return IsEnabled() and true or false end,
					set = function(_, v) E.db.ValuTools.bonusRollConfirm.enable = v end,
				},
			},
		}
	end,
})
