local E = unpack(ElvUI)

-- Re-register SharedMedia_MyMedia sounds with a "VT: " prefix so they appear
-- grouped and consistently named in all LSM pickers. Color uses VT gold.
-- Only runs when SharedMedia_MyMedia is installed and loaded.

local LSM = E.Libs and E.Libs.LSM
if not LSM then return end

local isLoaded = (C_AddOns and C_AddOns.IsAddOnLoaded or IsAddOnLoaded)

local function RegisterMedia()
	local VT = "|cffffd100VT: |r"

	-- Local sounds (Interface\Addons\SharedMedia_MyMedia\sound\)
	local MY = [[Interface\Addons\SharedMedia_MyMedia\sound\]]
	LSM:Register("sound", VT .. "SKILL ISSUE",   MY .. [[SKILL ISSUE.mp3]])
	LSM:Register("sound", VT .. "Phase Change",  MY .. [[phase_change.mp3]])
	LSM:Register("sound", VT .. "Cleared",       MY .. [[cleared.mp3]])
	LSM:Register("sound", VT .. "Fear",          MY .. [[fear.mp3]])
	LSM:Register("sound", VT .. "Face",          MY .. [[face.mp3]])

	-- Zytech sounds (Interface\Addons\SharedMedia_Zytech\sound\)
	local ZT = [[Interface\Addons\SharedMedia_Zytech\sound\]]
	LSM:Register("sound", VT .. "Adds",          ZT .. [[Adds.mp3]])
	LSM:Register("sound", VT .. "AoE",           ZT .. [[AoE.mp3]])
	LSM:Register("sound", VT .. "Avoid",         ZT .. [[Avoid.mp3]])
	LSM:Register("sound", VT .. "Decurse",       ZT .. [[Decurse.mp3]])
	LSM:Register("sound", VT .. "Dispel",        ZT .. [[Dispel.mp3]])
	LSM:Register("sound", VT .. "Dodge",         ZT .. [[Dodge.mp3]])
	LSM:Register("sound", VT .. "Enraged",       ZT .. [[Enraged.mp3]])
	LSM:Register("sound", VT .. "Focus",         ZT .. [[Focus.mp3]])
	LSM:Register("sound", VT .. "Frontal",       ZT .. [[Frontal.mp3]])
	LSM:Register("sound", VT .. "Get Good",      ZT .. [[Get Good.mp3]])
	LSM:Register("sound", VT .. "Healer Diff",   ZT .. [[Healer Diff.mp3]])
	LSM:Register("sound", VT .. "Hide",          ZT .. [[Hide.mp3]])
	LSM:Register("sound", VT .. "Kick",          ZT .. [[Kick.mp3]])
	LSM:Register("sound", VT .. "Move Out",      ZT .. [[Move Out.mp3]])
	LSM:Register("sound", VT .. "Personal",      ZT .. [[Personal.mp3]])
	LSM:Register("sound", VT .. "Spread",        ZT .. [[Spread.mp3]])
	LSM:Register("sound", VT .. "Stack",         ZT .. [[Stack.mp3]])
	LSM:Register("sound", VT .. "Stop Cast",     ZT .. [[Stop Cast.mp3]])
	LSM:Register("sound", VT .. "Stun",          ZT .. [[Stun.mp3]])
	LSM:Register("sound", VT .. "Swap",          ZT .. [[Swap.mp3]])
	LSM:Register("sound", VT .. "1 - One",       ZT .. [[1 - One.mp3]])
	LSM:Register("sound", VT .. "2 - Two",       ZT .. [[2 - Two.mp3]])
	LSM:Register("sound", VT .. "3 - Three",     ZT .. [[3 - Three.mp3]])
	LSM:Register("sound", VT .. "Back",          ZT .. [[Back.mp3]])
	LSM:Register("sound", VT .. "BDD",           ZT .. [[Big Dick Damage.mp3]])
	LSM:Register("sound", VT .. "Dance",         ZT .. [[Dance.mp3]])
	LSM:Register("sound", VT .. "Front",         ZT .. [[Front.mp3]])
	LSM:Register("sound", VT .. "Left",          ZT .. [[Left.mp3]])
	LSM:Register("sound", VT .. "Purge",         ZT .. [[Purge.mp3]])
	LSM:Register("sound", VT .. "Right",         ZT .. [[Right.mp3]])
	LSM:Register("sound", VT .. "Smash",         ZT .. [[Smash.mp3]])
	LSM:Register("sound", VT .. "Jump",          ZT .. [[Jump.mp3]])
	LSM:Register("sound", VT .. "Soak",          ZT .. [[Soak.mp3]])
	LSM:Register("sound", VT .. "Kite",          ZT .. [[Kite.mp3]])
	LSM:Register("sound", VT .. "Run",           ZT .. [[Run.mp3]])
	LSM:Register("sound", VT .. "Fixate",        ZT .. [[Fixate.mp3]])
	LSM:Register("sound", VT .. "Clear",         ZT .. [[Clear.mp3]])
	LSM:Register("sound", VT .. "Bait",          ZT .. [[Bait.mp3]])
	LSM:Register("sound", VT .. "Group 1",       ZT .. [[Group 1.mp3]])
	LSM:Register("sound", VT .. "Group 2",       ZT .. [[Group 2.mp3]])
	LSM:Register("sound", VT .. "Group 3",       ZT .. [[Group 3.mp3]])
	LSM:Register("sound", VT .. "Group 4",       ZT .. [[Group 4.mp3]])
	LSM:Register("sound", VT .. "Healer",        ZT .. [[Healer.mp3]])
	LSM:Register("sound", VT .. "Melee",         ZT .. [[Melee.mp3]])
	LSM:Register("sound", VT .. "Range",         ZT .. [[Range.mp3]])
	LSM:Register("sound", VT .. "Tanks",         ZT .. [[Tanks.mp3]])
	LSM:Register("sound", VT .. "Next",          ZT .. [[Next.mp3]])
	LSM:Register("sound", VT .. "Sooth",         ZT .. [[Sooth.mp3]])
	LSM:Register("sound", VT .. "CC",            ZT .. [[CC.mp3]])
	LSM:Register("sound", VT .. "Potion",        ZT .. [[Potion.mp3]])
	LSM:Register("sound", VT .. "Healthstone",   ZT .. [[Healthstone.mp3]])
	LSM:Register("sound", VT .. "Totem",         ZT .. [[Totem.mp3]])
	LSM:Register("sound", VT .. "Collect",       ZT .. [[Collect.mp3]])
	LSM:Register("sound", VT .. "Shield",        ZT .. [[Shield.mp3]])
	LSM:Register("sound", VT .. "Drop Void",     ZT .. [[Drop Void.mp3]])
	LSM:Register("sound", VT .. "Pool",          ZT .. [[Pool.mp3]])
	LSM:Register("sound", VT .. "Portal",        ZT .. [[Portal.mp3]])
	LSM:Register("sound", VT .. "Beam",          ZT .. [[Beam.mp3]])
	LSM:Register("sound", VT .. "Idiot",         ZT .. [[Idiot.mp3]])
	LSM:Register("sound", VT .. "Thorns",        ZT .. [[Thorns.mp3]])
	LSM:Register("sound", VT .. "Silence",       ZT .. [[Silence.mp3]])
	LSM:Register("sound", VT .. "Trap",          ZT .. [[Trap.mp3]])
	LSM:Register("sound", VT .. "Mind Control",  ZT .. [[Mind Control.mp3]])
	LSM:Register("sound", VT .. "Knock Up",      ZT .. [[Knock Up.mp3]])
	LSM:Register("sound", VT .. "Knock Back",    ZT .. [[Knock Back.mp3]])
	LSM:Register("sound", VT .. "Leap",          ZT .. [[Leap.mp3]])
	LSM:Register("sound", VT .. "Charge",        ZT .. [[Charge.mp3]])
	LSM:Register("sound", VT .. "Taunt",         ZT .. [[Taunt.mp3]])
	LSM:Register("sound", VT .. "Add",           ZT .. [[Add.mp3]])
	LSM:Register("sound", VT .. "Orb",           ZT .. [[Orb.mp3]])
	LSM:Register("sound", VT .. "Out",           ZT .. [[Out.mp3]])
	LSM:Register("sound", VT .. "In",            ZT .. [[In.mp3]])
	LSM:Register("sound", VT .. "Intermission",  ZT .. [[Intermission.mp3]])
	LSM:Register("sound", VT .. "Targeted",      ZT .. [[Targeted.mp3]])
	LSM:Register("sound", VT .. "Grip",          ZT .. [[Grip.mp3]])
	LSM:Register("sound", VT .. "Pull",          ZT .. [[Pull.mp3]])
	LSM:Register("sound", VT .. "Push",          ZT .. [[Push.mp3]])
	LSM:Register("sound", VT .. "High Stacks",   ZT .. [[High Stacks.mp3]])
	LSM:Register("sound", VT .. "Buff",          ZT .. [[Buff.mp3]])
	LSM:Register("sound", VT .. "Debuff",        ZT .. [[Debuff.mp3]])

	-- Statusbar
	LSM:Register("statusbar", VT .. "Focus",
		[[Interface\Addons\SharedMedia_MyMedia\statusbar\overlay_indicator_1.blp]])
end

-- Register immediately if the addon is already loaded, otherwise wait.
if isLoaded and (isLoaded("SharedMedia_MyMedia") or isLoaded("SharedMedia_Zytech")) then
	RegisterMedia()
else
	local f = CreateFrame("Frame")
	local done = false
	f:RegisterEvent("ADDON_LOADED")
	f:SetScript("OnEvent", function(_, _, addon)
		if done then return end
		if addon == "SharedMedia_MyMedia" or addon == "SharedMedia_Zytech" then
			done = true
			f:UnregisterAllEvents()
			RegisterMedia()
		end
	end)
end
