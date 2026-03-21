local E, L, V, P, G = unpack(ElvUI)
local VT = E:GetModule("ValuTools")

----------------------------------------------------------------
-- Defaults
----------------------------------------------------------------
P.ValuTools.hideBWKeystone = {
	enable = false,
}

local function GetDB() return E.db.ValuTools and E.db.ValuTools.hideBWKeystone end
local function IsEnabled()
	local db = GetDB()
	return db and db.enable
end

----------------------------------------------------------------
-- BigWigs "Who Has a Key?" frame
-- BigWigs/Tools/Keystones.lua creates this as a local (no global name).
-- It uses SetFrameLevel(9400) + SetFixedFrameLevel(true), which is unique
-- among UIParent children (BigWigs BattleRes is at 8500).
----------------------------------------------------------------
local bwKeystoneFrame = nil

local function FindBWKeystoneFrame()
	if bwKeystoneFrame then return bwKeystoneFrame end
	for _, child in ipairs({ UIParent:GetChildren() }) do
		local ok, lvl = pcall(child.GetFrameLevel, child)
		if ok and type(lvl) == "number" and lvl == 9400 then
			-- Confirm no global name (unnamed = BigWigs instanceKeys, not a Blizzard frame)
			local name = child:GetName()
			if not name or name == "" then
				bwKeystoneFrame = child
				return child
			end
		end
	end
	return nil
end

local function HookBWKeystoneFrame(frame)
	if not frame or frame.vtBWKeystoneHooked then return end
	frame.vtBWKeystoneHooked = true
	hooksecurefunc(frame, "Show", function(self)
		if IsEnabled() then C_Timer.After(0, function() pcall(self.Hide, self) end) end
	end)
end

local function SetupAndHide()
	local frame = FindBWKeystoneFrame()
	if not frame then return end
	HookBWKeystoneFrame(frame)
	if IsEnabled() and frame:IsShown() then pcall(frame.Hide, frame) end
end

----------------------------------------------------------------
-- Register
----------------------------------------------------------------
VT:RegisterSubModule({
	init = function()
		local ef = CreateFrame("Frame")
		ef:RegisterEvent("PLAYER_ENTERING_WORLD")
		ef:SetScript("OnEvent", function()
			-- Delay so BigWigs finishes loading its Keystones plugin
			C_Timer.After(2, SetupAndHide)
		end)
	end,

	options = function(args)
		args.hideBWKeystone = {
			order = 14,
			type = "group",
			name = "BigWigs: Hide Keystone Frame",
			args = {
				header = { order = 0, type = "header", name = "BigWigs: Hide Keystone Frame" },
				desc = {
					order = 1,
					type = "description",
					name = "Hide the BigWigs 'Who Has a Mythic+ Key?' frame that appears when joining a group.\n",
				},
				enable = {
					order = 2,
					type = "toggle",
					name = "Enable",
					desc = "Hide the BigWigs keystone frame when it tries to show.",
					get = function() return E.db.ValuTools.hideBWKeystone.enable end,
					set = function(_, v)
						E.db.ValuTools.hideBWKeystone.enable = v
						if v then SetupAndHide() end
					end,
				},
			},
		}
	end,
})
