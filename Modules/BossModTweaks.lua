local E, L, V, P, G = unpack(ElvUI)
local VT = E:GetModule("ValuTools")

----------------------------------------------------------------
-- Defaults
----------------------------------------------------------------
P.ValuTools.bossModTweaks = {
	keystoneEnable = false,
	bwMessagesEnable = false,
}

local function GetDB() return E.db.ValuTools and E.db.ValuTools.bossModTweaks end
local function IsKeystoneEnabled()
	local db = GetDB()
	return db and db.keystoneEnable
end
local function IsBWMessagesEnabled()
	local db = GetDB()
	return db and db.bwMessagesEnable
end

----------------------------------------------------------------
-- Shared hook helper
----------------------------------------------------------------
local function HookHide(frame, isEnabledFn)
	if not frame or frame.vtBMTHooked then return end
	frame.vtBMTHooked = true
	hooksecurefunc(frame, "Show", function(self)
		if isEnabledFn() then C_Timer.After(0, function() pcall(self.Hide, self) end) end
	end)
end

----------------------------------------------------------------
-- BigWigs "Who Has a Key?" frame
-- BigWigs/Tools/Keystones.lua creates this as a local (no global name).
-- Identified by SetFrameLevel(9400) + SetFixedFrameLevel(true), unique
-- among UIParent children.
----------------------------------------------------------------
local bwKeystoneFrame = nil

local function FindBWKeystoneFrame()
	if bwKeystoneFrame then return bwKeystoneFrame end
	for _, child in ipairs({ UIParent:GetChildren() }) do
		local ok, lvl = pcall(child.GetFrameLevel, child)
		if ok and type(lvl) == "number" and lvl == 9400 then
			local name = child:GetName()
			if not name or name == "" then
				bwKeystoneFrame = child
				return child
			end
		end
	end
	return nil
end

local function SetupKeystone()
	local frame = FindBWKeystoneFrame()
	if not frame then return end
	HookHide(frame, IsKeystoneEnabled)
	if IsKeystoneEnabled() and frame:IsShown() then pcall(frame.Hide, frame) end
end

----------------------------------------------------------------
-- BigWigs message frames (normal + emphasized)
-- BigWigs/Modules/Messages.lua creates both frames as locals with no
-- global name.  They are direct children of UIParent at
-- FULLSCREEN_DIALOG strata, levels 20 (normal) and 30 (emphasized).
-- We identify them by those characteristics after BigWigs has loaded.
----------------------------------------------------------------
local bwMsgFrames = {} -- set of frames we have hooked

local BW_MSG_LEVELS = { [20] = true, [30] = true }

local function ScanBWMessageFrames()
	for _, child in ipairs({ UIParent:GetChildren() }) do
		if not bwMsgFrames[child] then
			local ok1, strata = pcall(child.GetFrameStrata, child)
			if ok1 and not issecretvalue(strata) and strata == "FULLSCREEN_DIALOG" then
				local ok2, lvl = pcall(child.GetFrameLevel, child)
				if ok2 and BW_MSG_LEVELS[lvl] then
					local name = child:GetName()
					if not name or name == "" then
						bwMsgFrames[child] = true
						HookHide(child, IsBWMessagesEnabled)
						if IsBWMessagesEnabled() and child:IsShown() then pcall(child.Hide, child) end
					end
				end
			end
		end
	end
end

local function SetupBWMessages() ScanBWMessageFrames() end

local function Setup()
	SetupKeystone()
	SetupBWMessages()
end

----------------------------------------------------------------
-- Register
----------------------------------------------------------------
VT:RegisterSubModule({
	init = function()
		local ef = CreateFrame("Frame")
		ef:RegisterEvent("PLAYER_ENTERING_WORLD")
		ef:SetScript("OnEvent", function()
			-- Delay so BigWigs finishes loading its plugins
			C_Timer.After(2, Setup)
		end)
	end,

	options = function(args)
		args.bossModTweaks = {
			order = 14,
			type = "group",
			name = "Boss Mod Tweaks",
			args = {
				header = { order = 0, type = "header", name = "Boss Mod Tweaks" },
				desc = {
					order = 1,
					type = "description",
					name = "Tweaks for BigWigs and other boss mod frames.\n",
				},

				bwHeader = { order = 10, type = "header", name = "BigWigs" },
				keystoneEnable = {
					order = 11,
					type = "toggle",
					name = "Hide Keystone Frame",
					desc = "Hide the BigWigs 'Who Has a Mythic+ Key?' frame that appears when joining a group.",
					get = function() return E.db.ValuTools.bossModTweaks.keystoneEnable end,
					set = function(_, v)
						E.db.ValuTools.bossModTweaks.keystoneEnable = v
						if v then SetupKeystone() end
					end,
				},
				bwMessagesEnable = {
					order = 12,
					type = "toggle",
					name = "Hide Messages",
					desc = "Hide BigWigs message frames (normal and emphasized). Sounds still play; only the on-screen text is suppressed.",
					get = function() return E.db.ValuTools.bossModTweaks.bwMessagesEnable end,
					set = function(_, v)
						E.db.ValuTools.bossModTweaks.bwMessagesEnable = v
						if v then SetupBWMessages() end
					end,
				},
			},
		}
	end,
})
