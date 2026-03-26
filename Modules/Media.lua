local E = unpack(ElvUI)

-- Register bundled sounds with LibSharedMedia so they appear in the
-- LSM30_Sound picker throughout ValuTools (e.g. Sound Alerts → Low Health).
--
-- Sound files live in:  ElvUI_ValuTools/Media/Sounds/<name>.mp3
--
-- To add a new sound: drop the .mp3 in Media/Sounds/ and add a line below.
-- The |cffffd100VT: |r prefix groups them together in the picker.

local LSM = E.Libs and E.Libs.LSM
if not LSM then return end

local BASE = "Interface\\AddOns\\ElvUI_ValuTools\\Media\\Sounds\\"

LSM:Register("sound", "|cffffd100VT: |r Zelda Low HP", BASE .. "zelda_lowhp.mp3")
