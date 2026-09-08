local E, L, V, P, G = unpack(ElvUI) -- luacheck: ignore 211/L 211/V 211/P 211/G
local VT = E:GetModule("ValuTools")

----------------------------------------------------------------
-- CombatDataText
--
-- Purpose: an ElvUI DataText panel entry - "VT: Combat" in the datatext
-- picker - showing a plain MM:SS combat-duration readout: ticks live while
-- in combat, freezes on the last combat's duration once you leave combat
-- (not blanked or reset), and starts counting from zero again the next time
-- combat begins.
--
-- ElvUI already ships its own native "Combat" datatext (Combat/Arena Time,
-- DataTexts/CombatTime.lua) with very similar behavior - this exists as a
-- separate, ValuTools-owned entry per explicit request, with a plain "00:00"
-- readout (no "Combat:" label baked into the on-screen text - only the
-- picker entry itself is named "VT: Combat") rather than the stock one's
-- label+colon formatting.
--
-- No options() - entirely configured through ElvUI's own datatext panel
-- (Datatexts > Panels > pick a panel > pick this entry for a slot), the same
-- way every other datatext works. Only needs an init() hook so registration
-- happens through this addon's own established Sub-Module Pattern rather
-- than as a top-level file-load side effect.
----------------------------------------------------------------

local function FormatDuration(seconds)
	seconds = math.max(math.floor(seconds or 0), 0)
	return string.format("%02d:%02d", math.floor(seconds / 60), seconds % 60)
end

local combatStart = 0

local function RefreshText(panel) panel.text:SetText(FormatDuration(GetTime() - combatStart)) end

local function OnUpdate(panel) RefreshText(panel) end

local function OnEvent(panel, event)
	if event == "PLAYER_REGEN_DISABLED" then
		combatStart = GetTime()
		RefreshText(panel)
		panel:SetScript("OnUpdate", OnUpdate)
	elseif event == "PLAYER_REGEN_ENABLED" then
		-- Stop ticking - the text stays exactly as it last read (the final
		-- duration of the fight just ended), not reset or blanked.
		panel:SetScript("OnUpdate", nil)
	elseif event == "ELVUI_FORCE_UPDATE" or not panel.text:GetText() then
		RefreshText(panel)
	end
end

VT:RegisterSubModule({
	init = function()
		local DT = E:GetModule("DataTexts", true)
		if not (DT and DT.RegisterDatatext) then return end
		DT:RegisterDatatext("VT: Combat", "ValuTools", { "PLAYER_REGEN_DISABLED", "PLAYER_REGEN_ENABLED" }, OnEvent, nil, nil, nil, nil, "VT: Combat")
	end,
})
