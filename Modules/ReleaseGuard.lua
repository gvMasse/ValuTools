local E, L, V, P, G = unpack(ElvUI)
local VT = E:GetModule("ValuTools")

-- Guards Release Spirit near a boss - re-scoped twice after feedback on earlier versions:
--   1. Only relevant around a BOSS, not any death in a dungeon/raid (trash deaths
--      don't warrant this friction - nobody's saving a battle rez for trash).
--   2. Hold-CTRL-2-seconds-to-confirm instead of Shift+Click, with a visible
--      countdown, rather than a modifier-click backstop.
--   3. No big warning text in the middle of the screen at all - the disabled
--      button plus its own countdown swipe/number IS the guard; a tooltip on
--      hover covers the "why" without putting text where you're not looking.
--
-- Still deliberately combat-agnostic within its boss window: a rez can be offered
-- or incoming whether or not combat is still technically active (e.g. right after a
-- kill), and RepopMe() (Release Spirit) is NOT a protected action, so the whole
-- guard stays in the insecure environment and needs no secure-frame handling either
-- way.

----------------------------------------------------------------
-- Defaults
----------------------------------------------------------------
P.ValuTools.releaseGuard = {
	enable = false,
	holdSeconds = 2,
	modifier = "CTRL",
	font = nil, -- nil = ElvUI's own default font
	fontSize = 20,
	fontOutline = "OUTLINE", -- "" | "OUTLINE" | "THICKOUTLINE"
	fontColor = { r = 1, g = 1, b = 1 },
}

local function GetDB() return E.db.ValuTools and E.db.ValuTools.releaseGuard end
local function IsEnabled()
	local db = GetDB()
	return db and db.enable
end

----------------------------------------------------------------
-- Hold modifier - which key must be held to confirm the release
----------------------------------------------------------------
local MODIFIER_CHECKS = {
	CTRL = IsControlKeyDown, -- luacheck: ignore 113
	SHIFT = IsShiftKeyDown, -- luacheck: ignore 113
	ALT = IsAltKeyDown, -- luacheck: ignore 113
}
local MODIFIER_LABELS = { CTRL = "CTRL", SHIFT = "SHIFT", ALT = "ALT" }

local function GetModifier()
	local db = GetDB()
	return (db and db.modifier and MODIFIER_CHECKS[db.modifier]) and db.modifier or "CTRL"
end

local function IsGuardModifierDown()
	local check = MODIFIER_CHECKS[GetModifier()]
	return check and check() or false -- luacheck: ignore 113
end

----------------------------------------------------------------
-- Boss-encounter scoping
----------------------------------------------------------------
-- Guard is only relevant during a boss encounter, or shortly after one ends (the
-- group still has a moment to decide on a rez once the fight is actually over,
-- win or wipe) - not for an ordinary trash death.
local BOSS_GRACE_SECONDS = 60
local inBossEncounter = false
local bossGraceUntil = 0

local function IsBossRelevant()
	return inBossEncounter or GetTime() < bossGraceUntil -- luacheck: ignore 113
end

----------------------------------------------------------------
-- State checks - all plain, safe Blizzard getters (unit identity/instance-type/
-- popup-visibility, nothing that touches secret combat data).
----------------------------------------------------------------
local function IsInDungeonOrRaid()
	local inInstance, instanceType = IsInInstance() -- luacheck: ignore 113
	if not inInstance then return false end
	return instanceType == "party" or instanceType == "raid"
end

local function PlayerIsDead()
	return UnitIsDeadOrGhost("player") -- luacheck: ignore 113
end

-- A resurrection has finished casting and is now offered to you (accept dialog up).
-- The only unambiguous "safe to accept" signal - appears for any rez source (battle
-- rez, soulstone, normal, mass rez), in or out of combat, and vanishes the moment the
-- offer is accepted, declined, or times out. Used only for the hover tooltip.
local function HasPendingRezOffer()
	for i = 1, STATICPOPUP_NUMDIALOGS or 4 do -- luacheck: ignore 113
		local popup = _G["StaticPopup" .. i]
		if popup and popup:IsShown() then
			local which = popup.which
			if type(which) == "string" and which:find("RESURRECT") then return true end
		end
	end
	return false
end

-- A resurrection is mid-cast on you (e.g. a battle rez being channeled) - definitely
-- keep holding, releasing now would waste it. Used only for the hover tooltip.
local function RezIsIncoming()
	return UnitHasIncomingResurrection and UnitHasIncomingResurrection("player") or false -- luacheck: ignore 113
end

----------------------------------------------------------------
-- Hold-modifier-to-release guard
----------------------------------------------------------------
-- Not a protected action, so this stays entirely in the insecure environment on
-- purpose - secure frames can't be re-parented/shown during combat lockdown, and
-- dying near a boss is exactly when this matters most. Blizzard's own release
-- button is locked the whole time the guard is active; it only unlocks (the click
-- itself is still the player's) after holding the configured modifier (Ctrl/Shift/Alt)
-- continuously for the configured duration, and re-locks the moment it's let go -
-- visualized as
-- a cooldown swipe + live countdown text laid directly over Blizzard's button -
-- nothing shown anywhere else on screen.
local releaseOverlayBtn
local lastReleaseButton
local disabledButton -- the Blizzard release button we've :Disable()'d, to restore later
local guardUnlocked = false -- hold completed for this death: hands the button back to Blizzard until the popup goes away

-- BUG (fixed): an earlier version of this "can't click yet" visual cue called
-- fs:SetTextColor() directly on the real StaticPopup button's own FontString.
-- That FontString belongs to one of only 4 physical button objects
-- (StaticPopup1Button1..StaticPopup4Button1) Blizzard reuses for EVERY popup in
-- the game, not something private to a release-spirit prompt. Confirmed via
-- Blizzard's own XML (GameDialog.xml): StaticPopupButtonTemplate already has a
-- NormalFont/DisabledFont pair, so Disable() was already visually correct on
-- Blizzard's side - the manual color override was both unnecessary and, once
-- applied, had no guaranteed restore path: the "Hold Modifier" option's own
-- set() handler called CancelHold() (which greys the button) completely outside
-- the guard's normal active window, and any such gap left the grey color
-- permanently stuck on that shared object - visibly contaminating whatever
-- UNRELATED popup Blizzard handed that same physical button to next (reported:
-- "the fix... now grey out every popup first option even tho I can click").
--
-- FIX: never touch the real button's own state for this. Draw a semi-
-- transparent dark texture on OUR OWN overlay frame instead (already parented
-- and sized exactly over the real button) and toggle ITS visibility - a private
-- object nothing else can ever be handed, so there is nothing to leak onto a
-- future popup even if hiding it were somehow delayed. Disable()/Enable() on
-- the real button (see UpdateReleaseBlocker/RestoreReleaseButton below) is kept
-- as-is - that part was never the problem, and is Blizzard's own idempotent,
-- self-correcting mechanism.
local function SetReleaseOverlayDimmed(dimmed)
	if not releaseOverlayBtn or not releaseOverlayBtn.dimTexture then return end
	releaseOverlayBtn.dimTexture:SetShown(dimmed)
end

local function RestoreReleaseButton()
	if disabledButton then
		if disabledButton.Enable then disabledButton:Enable() end
		disabledButton = nil
	end
end

local function IsReleaseButton(btn)
	if not btn or not btn.GetText then return false end
	local t = btn:GetText()
	if _G.RELEASE_SPIRIT and t == _G.RELEASE_SPIRIT then return true end
	if type(t) == "string" then
		local lt = t:lower()
		return lt:find("release") ~= nil and (lt:find("spirit") ~= nil or lt:find("corpse") ~= nil)
	end
	return false
end

local function FindReleaseButton()
	for i = 1, 4 do
		local popup = _G["StaticPopup" .. i]
		if popup and popup:IsShown() then
			local b1 = _G["StaticPopup" .. i .. "Button1"]
			local b2 = _G["StaticPopup" .. i .. "Button2"]
			if IsReleaseButton(b1) then return b1 end
			if IsReleaseButton(b2) then return b2 end
		end
	end
	return nil
end

local function CancelHold()
	if not releaseOverlayBtn then return end
	releaseOverlayBtn.holdStart = nil
	releaseOverlayBtn:SetScript("OnUpdate", nil)
	if releaseOverlayBtn.cooldown then releaseOverlayBtn.cooldown:SetCooldown(0, 0) end
	if releaseOverlayBtn.holdText then releaseOverlayBtn.holdText:Hide() end
	SetReleaseOverlayDimmed(true)
end

-- BUG (fixed 2026-09-21): finishing the hold used to call RepopMe() and then
-- StaticPopup_Hide("DEATH") - an instant release. Blizzard's own DEATH popup
-- (GameDialogDefs.lua, fetched via `gh api`) re-applies its release button's
-- enabled state EVERY frame from its OnUpdate, and forces it disabled while
-- C_InstanceEncounter.IsEncounterSuppressingRelease() is true - so pressing the
-- modifier mid-fight to "prepare" made RepopMe() a no-op while StaticPopup_Hide
-- still removed the popup, leaving nothing to click once the encounter ended.
-- The hold now only UNLOCKS, and only for as long as the modifier stays down:
-- the overlay goes click-through (EnableMouse(false), still shown so PollHoldKey
-- keeps watching the key) and Blizzard's own button - with its own encounter/
-- no-release-aura rules - takes over, so the release is a normal click made
-- WHILE holding. Letting go re-locks immediately (RelockRelease).
local function UnlockRelease()
	guardUnlocked = true
	RestoreReleaseButton()
	if not releaseOverlayBtn then return end
	releaseOverlayBtn.holdStart = nil
	releaseOverlayBtn:SetScript("OnUpdate", nil)
	if releaseOverlayBtn.cooldown then releaseOverlayBtn.cooldown:SetCooldown(0, 0) end
	if releaseOverlayBtn.holdText then releaseOverlayBtn.holdText:Hide() end
	SetReleaseOverlayDimmed(false)
	releaseOverlayBtn:EnableMouse(false)
end

local function RelockRelease()
	guardUnlocked = false
	if releaseOverlayBtn then releaseOverlayBtn:EnableMouse(true) end
	CancelHold()
end

local function StartHold()
	if not releaseOverlayBtn or releaseOverlayBtn.holdStart then return end
	SetReleaseOverlayDimmed(false)
	local db = GetDB()
	local duration = (db and db.holdSeconds) or 2
	local start = GetTime() -- luacheck: ignore 113
	releaseOverlayBtn.holdStart = start
	if releaseOverlayBtn.cooldown then releaseOverlayBtn.cooldown:SetCooldown(start, duration) end
	if releaseOverlayBtn.holdText then releaseOverlayBtn.holdText:Show() end

	releaseOverlayBtn:SetScript("OnUpdate", function(self)
		if not self.holdStart then return end
		local remaining = duration - (GetTime() - self.holdStart) -- luacheck: ignore 113
		if remaining <= 0 then
			self.holdStart = nil
			self:SetScript("OnUpdate", nil)
			if self.holdText then self.holdText:Hide() end
			UnlockRelease()
			return
		end
		if self.holdText then self.holdText:SetFormattedText("%.1f", remaining) end
	end)
end

-- Countdown text style - font/size/outline/color are all user-configurable (options
-- panel below); LSM lookup matches this addon's own established font-picker pattern
-- (values fed via lsm:HashTable("font"), never lsm:List - see CLAUDE.md).
local function ApplyHoldTextFont()
	if not releaseOverlayBtn or not releaseOverlayBtn.holdText then return end
	local db = GetDB()
	local lsm = E.Libs and E.Libs.LSM
	local path = (lsm and db and db.font and db.font ~= "" and lsm:Fetch("font", db.font))
		or E.media.normFont
		or "Fonts\\FRIZQT__.TTF"
	local size = (db and db.fontSize) or 20
	local outline = (db and db.fontOutline) or "OUTLINE"
	-- SetFont BEFORE SetText, or WoW complains "Font not set".
	releaseOverlayBtn.holdText:SetFont(path, size, outline)
	local c = db and db.fontColor
	releaseOverlayBtn.holdText:SetTextColor((c and c.r) or 1, (c and c.g) or 1, (c and c.b) or 1, 1)
end

local function EnsureOverlayButton()
	if releaseOverlayBtn then return end

	releaseOverlayBtn = CreateFrame("Button", nil, UIParent) -- luacheck: ignore 113
	releaseOverlayBtn:Hide()
	releaseOverlayBtn:SetFrameStrata("TOOLTIP")
	releaseOverlayBtn:SetFrameLevel(9999)
	releaseOverlayBtn:EnableMouse(true)

	-- "Can't click yet" visual cue - a private texture on OUR OWN frame, never
	-- the real button's own state. See the comment above SetReleaseOverlayDimmed
	-- for why this replaced an earlier direct-FontString-color approach.
	local dim = releaseOverlayBtn:CreateTexture(nil, "ARTWORK")
	dim:SetAllPoints()
	dim:SetColorTexture(0, 0, 0, 0.55)
	dim:Hide()
	releaseOverlayBtn.dimTexture = dim

	local cd = CreateFrame("Cooldown", nil, releaseOverlayBtn, "CooldownFrameTemplate")
	cd:SetAllPoints()
	cd:SetHideCountdownNumbers(true) -- we draw our own text below
	cd:SetReverse(false)
	releaseOverlayBtn.cooldown = cd

	local txt = releaseOverlayBtn:CreateFontString(nil, "OVERLAY")
	txt:SetPoint("CENTER")
	txt:Hide()
	releaseOverlayBtn.holdText = txt
	ApplyHoldTextFont()

	releaseOverlayBtn:SetScript("OnEnter", function(self)
		local db = GetDB()
		local seconds = (db and db.holdSeconds) or 2
		GameTooltip:SetOwner(self, "ANCHOR_CURSOR")
		GameTooltip:AddLine("Hold to Unlock", 1, 1, 1)
		GameTooltip:AddLine(
			("Hold |cffffffff%s|r for %.0fs, then click Release while still holding."):format(
				MODIFIER_LABELS[GetModifier()],
				seconds
			),
			0.9,
			0.9,
			0.9,
			true
		)
		if HasPendingRezOffer() then
			GameTooltip:AddLine(
				"A resurrection is being offered - accept that instead!",
				0.2,
				1.0,
				0.2,
				true
			)
		elseif RezIsIncoming() then
			GameTooltip:AddLine(
				"A resurrection is incoming - releasing now would waste it!",
				1.0,
				0.82,
				0.2,
				true
			)
		end
		GameTooltip:Show()
	end)
	releaseOverlayBtn:SetScript("OnLeave", function() GameTooltip:Hide() end)
end

local function ClearReleaseGuard()
	RestoreReleaseButton()
	CancelHold()
	if releaseOverlayBtn then
		releaseOverlayBtn:Hide()
		releaseOverlayBtn:EnableMouse(true)
	end
	lastReleaseButton = nil
	guardUnlocked = false
end

-- Poll the configured modifier's state and start/cancel the hold accordingly.
-- Called from the MODIFIER_STATE_CHANGED event and the periodic ticker so a key
-- already held when the overlay first appears is still caught.
local function PollHoldKey()
	if not (releaseOverlayBtn and releaseOverlayBtn:IsShown()) then return end
	if IsGuardModifierDown() then
		if not guardUnlocked then StartHold() end
	elseif guardUnlocked then
		RelockRelease()
	else
		CancelHold()
	end
end

local function UpdateReleaseBlocker(forceDisable)
	EnsureOverlayButton()

	local db = GetDB()
	if
		forceDisable
		or not (db and db.enable)
		or not (IsInDungeonOrRaid() and PlayerIsDead() and IsBossRelevant())
	then
		ClearReleaseGuard()
		return
	end

	local btn = FindReleaseButton()
	if not btn then
		ClearReleaseGuard()
		return
	end

	-- Hard-disable Blizzard's own button while locked - it only unlocks via the
	-- modifier-hold below (and only while that key stays down), never a plain click.
	-- While unlocked, leave Blizzard's own button entirely alone.
	if not guardUnlocked then
		if btn ~= disabledButton then
			RestoreReleaseButton()
			disabledButton = btn
		end
		if btn.IsEnabled and btn:IsEnabled() and btn.Disable then btn:Disable() end
	end

	if btn ~= lastReleaseButton then
		releaseOverlayBtn:ClearAllPoints()
		releaseOverlayBtn:SetParent(btn)
		releaseOverlayBtn:SetAllPoints(btn)
		lastReleaseButton = btn
	end

	releaseOverlayBtn:Show()
	PollHoldKey()
end

----------------------------------------------------------------
-- Main update
----------------------------------------------------------------
local function UpdateVisibility()
	local db = GetDB()
	if not (db and db.enable) then
		UpdateReleaseBlocker(true)
		return
	end

	UpdateReleaseBlocker(not (IsInDungeonOrRaid() and PlayerIsDead() and IsBossRelevant()))
end

----------------------------------------------------------------
-- Register
----------------------------------------------------------------
VT:RegisterSubModule({
	debugKey = "releaseGuard",
	debugLabel = "Release Guard",
	init = function()
		local ef = CreateFrame("Frame")
		ef:RegisterEvent("PLAYER_ENTERING_WORLD")
		ef:RegisterEvent("ZONE_CHANGED_NEW_AREA")
		ef:RegisterEvent("PLAYER_DEAD")
		ef:RegisterEvent("PLAYER_ALIVE")
		ef:RegisterEvent("PLAYER_UNGHOST")
		ef:RegisterEvent("PLAYER_FLAGS_CHANGED")
		ef:RegisterEvent("MODIFIER_STATE_CHANGED")
		ef:RegisterEvent("PLAYER_REGEN_ENABLED")
		ef:RegisterEvent("PLAYER_REGEN_DISABLED")
		ef:RegisterEvent("RESURRECT_REQUEST") -- a rez has been offered
		ef:RegisterEvent("INCOMING_RESURRECT_CHANGED") -- a rez started/stopped casting
		ef:RegisterEvent("ENCOUNTER_START")
		ef:RegisterEvent("ENCOUNTER_END")
		ef:SetScript("OnEvent", function(_, event)
			local ok, err = pcall(function()
				if event == "ENCOUNTER_START" then
					inBossEncounter = true
				elseif event == "ENCOUNTER_END" then
					inBossEncounter = false
					bossGraceUntil = GetTime() + BOSS_GRACE_SECONDS -- luacheck: ignore 113
				elseif event == "MODIFIER_STATE_CHANGED" then
					PollHoldKey()
				end
				UpdateVisibility()
			end)
			if not ok then
				VT:DebugPrint("releaseGuard", "|cffff0000VT ReleaseGuard:|r " .. tostring(err))
			end
		end)

		-- Catch-all: a rez offer being declined or timing out fires no event, and the
		-- boss grace window needs to expire on its own too. Cheap, and only ticks
		-- while actually dead in a group.
		C_Timer.NewTicker(0.25, function()
			local db = GetDB()
			if db and db.enable and IsInDungeonOrRaid() and PlayerIsDead() then
				local ok, err = pcall(UpdateVisibility)
				if not ok then
					VT:DebugPrint("releaseGuard", "|cffff0000VT ReleaseGuard:|r " .. tostring(err))
				end
			end
		end)

		UpdateVisibility()
	end,

	options = function(args)
		local function isDisabled() return not IsEnabled() end

		-- Moved under Misc > QoL (2026-09-08, options revamp) alongside
		-- BonusRollConfirm and FriendlyNameplates - "set and forget" gameplay
		-- safety nets that don't warrant their own top-level tab. Core.lua
		-- creates args.tweaks.args.qol before any sub-module's options() runs.
		local qol = args.tweaks and args.tweaks.args and args.tweaks.args.qol
		if not (qol and qol.args) then return end

		-- Retrofitted (2026-09-07) onto VT's shared options-helper constructors
		-- (Core.lua) as the proof-of-concept for the addon-wide options-UI
		-- revamp - same functional behavior as before (identical order/get/set/
		-- disabled per entry), just without the 6-8-line-per-entry boilerplate.
		qol.args.releaseGuard = {
			order = 1,
			type = "group",
			name = "Release Guard",
			args = {
				header = VT:OptHeader("Release Guard", 0),
				desc = VT:OptDesc(
					"While dead near a boss (during the encounter, or up to a minute after it ends) "
						.. "locks the Release Spirit button until you hold a modifier key for a moment, with a "
						.. "countdown shown right on the button. Once the countdown ends the button is unlocked for "
						.. "as long as you keep holding - click Release yourself while holding; letting go locks it "
						.. "again. Blizzard's own rules still apply (it stays unavailable while the encounter blocks "
						.. "releasing). Doesn't trigger for ordinary trash deaths, and never puts anything in the "
						.. "middle of your screen.\n",
					1
				),
				enable = VT:OptToggle(
					"Enable",
					nil,
					2,
					function() return IsEnabled() and true or false end,
					function(_, v)
						E.db.ValuTools.releaseGuard.enable = v
						UpdateVisibility()
					end
				),
				holdSeconds = VT:OptSlider(
					"Hold Duration (seconds)",
					nil,
					3,
					0.5,
					5,
					0.5,
					function()
						local db = GetDB()
						return (db and db.holdSeconds) or 2
					end,
					function(_, v) E.db.ValuTools.releaseGuard.holdSeconds = v end,
					{ disabled = isDisabled }
				),
				modifier = VT:OptSelect(
					"Hold Modifier",
					nil,
					4,
					{ CTRL = "Ctrl", SHIFT = "Shift", ALT = "Alt" },
					function() return GetModifier() end,
					function(_, v)
						E.db.ValuTools.releaseGuard.modifier = v
						RelockRelease() -- a hold/unlock against the OLD modifier shouldn't carry over
					end,
					{ disabled = isDisabled }
				),

				textSection = VT:OptHeader("Countdown Text", 10),
				font = VT:OptSelect("Font", nil, 11, function()
					local lsm = E.Libs and E.Libs.LSM
					return lsm and lsm:HashTable("font") or {}
				end, function()
					local db = GetDB()
					return (db and db.font) or ""
				end, function(_, v)
					E.db.ValuTools.releaseGuard.font = v
					ApplyHoldTextFont()
				end, { disabled = isDisabled, dialogControl = "LSM30_Font" }),
				fontSize = VT:OptSlider("Font Size", nil, 12, 10, 64, 1, function()
					local db = GetDB()
					return (db and db.fontSize) or 20
				end, function(_, v)
					E.db.ValuTools.releaseGuard.fontSize = v
					ApplyHoldTextFont()
				end, { disabled = isDisabled }),
				fontOutline = VT:OptSelect(
					"Font Outline",
					nil,
					13,
					{ [""] = "None", OUTLINE = "Outline", THICKOUTLINE = "Thick Outline" },
					function()
						local db = GetDB()
						return (db and db.fontOutline) or "OUTLINE"
					end,
					function(_, v)
						E.db.ValuTools.releaseGuard.fontOutline = v
						ApplyHoldTextFont()
					end,
					{ disabled = isDisabled }
				),
				fontColor = VT:OptColor("Font Color", nil, 14, function()
					local db = GetDB()
					local c = db and db.fontColor
					return (c and c.r) or 1, (c and c.g) or 1, (c and c.b) or 1
				end, function(_, r, g, b)
					E.db.ValuTools.releaseGuard.fontColor = { r = r, g = g, b = b }
					ApplyHoldTextFont()
				end, { disabled = isDisabled }),
			},
		}
	end,
})
