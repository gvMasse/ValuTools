local E = unpack(ElvUI)

-- Re-register SharedMedia_MyMedia sounds with a "VT: " prefix so they appear
-- grouped and consistently named in all LSM pickers. Color uses VT gold.
-- Only runs when SharedMedia_MyMedia is installed and loaded.

local LSM = E.Libs and E.Libs.LSM
if not LSM then return end

local isLoaded = (C_AddOns and C_AddOns.IsAddOnLoaded or IsAddOnLoaded)

local function RegisterMedia()
	local function N(name) return "|cff52dccd" .. name .. "|r" end

	-- Local sounds (Interface\Addons\SharedMedia_MyMedia\sound\)
	local MY = [[Interface\Addons\SharedMedia_MyMedia\sound\]]
	LSM:Register("sound", N("SKILL ISSUE"),   MY .. [[SKILL ISSUE.mp3]])
	LSM:Register("sound", N("Phase Change"),  MY .. [[phase_change.mp3]])
	LSM:Register("sound", N("Cleared"),       MY .. [[cleared.mp3]])
	LSM:Register("sound", N("Fear"),          MY .. [[fear.mp3]])
	LSM:Register("sound", N("Face"),          MY .. [[face.mp3]])

	-- Zytech sounds (Interface\Addons\SharedMedia_Zytech\sound\)
	local ZT = [[Interface\Addons\SharedMedia_Zytech\sound\]]
	LSM:Register("sound", N("Adds"),          ZT .. [[Adds.mp3]])
	LSM:Register("sound", N("AoE"),           ZT .. [[AoE.mp3]])
	LSM:Register("sound", N("Avoid"),         ZT .. [[Avoid.mp3]])
	LSM:Register("sound", N("Decurse"),       ZT .. [[Decurse.mp3]])
	LSM:Register("sound", N("Dispel"),        ZT .. [[Dispel.mp3]])
	LSM:Register("sound", N("Dodge"),         ZT .. [[Dodge.mp3]])
	LSM:Register("sound", N("Enraged"),       ZT .. [[Enraged.mp3]])
	LSM:Register("sound", N("Focus"),         ZT .. [[Focus.mp3]])
	LSM:Register("sound", N("Frontal"),       ZT .. [[Frontal.mp3]])
	LSM:Register("sound", N("Get Good"),      ZT .. [[Get Good.mp3]])
	LSM:Register("sound", N("Healer Diff"),   ZT .. [[Healer Diff.mp3]])
	LSM:Register("sound", N("Hide"),          ZT .. [[Hide.mp3]])
	LSM:Register("sound", N("Kick"),          ZT .. [[Kick.mp3]])
	LSM:Register("sound", N("Move Out"),      ZT .. [[Move Out.mp3]])
	LSM:Register("sound", N("Personal"),      ZT .. [[Personal.mp3]])
	LSM:Register("sound", N("Spread"),        ZT .. [[Spread.mp3]])
	LSM:Register("sound", N("Stack"),         ZT .. [[Stack.mp3]])
	LSM:Register("sound", N("Stop Cast"),     ZT .. [[Stop Cast.mp3]])
	LSM:Register("sound", N("Stun"),          ZT .. [[Stun.mp3]])
	LSM:Register("sound", N("Swap"),          ZT .. [[Swap.mp3]])
	LSM:Register("sound", N("1 - One"),       ZT .. [[1 - One.mp3]])
	LSM:Register("sound", N("2 - Two"),       ZT .. [[2 - Two.mp3]])
	LSM:Register("sound", N("3 - Three"),     ZT .. [[3 - Three.mp3]])
	LSM:Register("sound", N("Back"),          ZT .. [[Back.mp3]])
	LSM:Register("sound", N("BDD"),           ZT .. [[Big Dick Damage.mp3]])
	LSM:Register("sound", N("Dance"),         ZT .. [[Dance.mp3]])
	LSM:Register("sound", N("Front"),         ZT .. [[Front.mp3]])
	LSM:Register("sound", N("Left"),          ZT .. [[Left.mp3]])
	LSM:Register("sound", N("Purge"),         ZT .. [[Purge.mp3]])
	LSM:Register("sound", N("Right"),         ZT .. [[Right.mp3]])
	LSM:Register("sound", N("Smash"),         ZT .. [[Smash.mp3]])
	LSM:Register("sound", N("Jump"),          ZT .. [[Jump.mp3]])
	LSM:Register("sound", N("Soak"),          ZT .. [[Soak.mp3]])
	LSM:Register("sound", N("Kite"),          ZT .. [[Kite.mp3]])
	LSM:Register("sound", N("Run"),           ZT .. [[Run.mp3]])
	LSM:Register("sound", N("Fixate"),        ZT .. [[Fixate.mp3]])
	LSM:Register("sound", N("Clear"),         ZT .. [[Clear.mp3]])
	LSM:Register("sound", N("Bait"),          ZT .. [[Bait.mp3]])
	LSM:Register("sound", N("Group 1"),       ZT .. [[Group 1.mp3]])
	LSM:Register("sound", N("Group 2"),       ZT .. [[Group 2.mp3]])
	LSM:Register("sound", N("Group 3"),       ZT .. [[Group 3.mp3]])
	LSM:Register("sound", N("Group 4"),       ZT .. [[Group 4.mp3]])
	LSM:Register("sound", N("Healer"),        ZT .. [[Healer.mp3]])
	LSM:Register("sound", N("Melee"),         ZT .. [[Melee.mp3]])
	LSM:Register("sound", N("Range"),         ZT .. [[Range.mp3]])
	LSM:Register("sound", N("Tanks"),         ZT .. [[Tanks.mp3]])
	LSM:Register("sound", N("Next"),          ZT .. [[Next.mp3]])
	LSM:Register("sound", N("Sooth"),         ZT .. [[Sooth.mp3]])
	LSM:Register("sound", N("CC"),            ZT .. [[CC.mp3]])
	LSM:Register("sound", N("Potion"),        ZT .. [[Potion.mp3]])
	LSM:Register("sound", N("Healthstone"),   ZT .. [[Healthstone.mp3]])
	LSM:Register("sound", N("Totem"),         ZT .. [[Totem.mp3]])
	LSM:Register("sound", N("Collect"),       ZT .. [[Collect.mp3]])
	LSM:Register("sound", N("Shield"),        ZT .. [[Shield.mp3]])
	LSM:Register("sound", N("Drop Void"),     ZT .. [[Drop Void.mp3]])
	LSM:Register("sound", N("Pool"),          ZT .. [[Pool.mp3]])
	LSM:Register("sound", N("Portal"),        ZT .. [[Portal.mp3]])
	LSM:Register("sound", N("Beam"),          ZT .. [[Beam.mp3]])
	LSM:Register("sound", N("Idiot"),         ZT .. [[Idiot.mp3]])
	LSM:Register("sound", N("Thorns"),        ZT .. [[Thorns.mp3]])
	LSM:Register("sound", N("Silence"),       ZT .. [[Silence.mp3]])
	LSM:Register("sound", N("Trap"),          ZT .. [[Trap.mp3]])
	LSM:Register("sound", N("Mind Control"),  ZT .. [[Mind Control.mp3]])
	LSM:Register("sound", N("Knock Up"),      ZT .. [[Knock Up.mp3]])
	LSM:Register("sound", N("Knock Back"),    ZT .. [[Knock Back.mp3]])
	LSM:Register("sound", N("Leap"),          ZT .. [[Leap.mp3]])
	LSM:Register("sound", N("Charge"),        ZT .. [[Charge.mp3]])
	LSM:Register("sound", N("Taunt"),         ZT .. [[Taunt.mp3]])
	LSM:Register("sound", N("Add"),           ZT .. [[Add.mp3]])
	LSM:Register("sound", N("Orb"),           ZT .. [[Orb.mp3]])
	LSM:Register("sound", N("Out"),           ZT .. [[Out.mp3]])
	LSM:Register("sound", N("In"),            ZT .. [[In.mp3]])
	LSM:Register("sound", N("Intermission"),  ZT .. [[Intermission.mp3]])
	LSM:Register("sound", N("Targeted"),      ZT .. [[Targeted.mp3]])
	LSM:Register("sound", N("Grip"),          ZT .. [[Grip.mp3]])
	LSM:Register("sound", N("Pull"),          ZT .. [[Pull.mp3]])
	LSM:Register("sound", N("Push"),          ZT .. [[Push.mp3]])
	LSM:Register("sound", N("High Stacks"),   ZT .. [[High Stacks.mp3]])
	LSM:Register("sound", N("Buff"),          ZT .. [[Buff.mp3]])
	LSM:Register("sound", N("Debuff"),        ZT .. [[Debuff.mp3]])

	-- Statusbar
	LSM:Register("statusbar", N("Focus"),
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
