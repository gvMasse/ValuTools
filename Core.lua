local E, L, V, P, G = unpack(ElvUI)
local VT = E:NewModule("ValuTools", "AceEvent-3.0")
local EP = LibStub("LibElvUIPlugin-1.0")

local addonName = ...

-- Root defaults table (sub-modules add their own keys)
P.ValuTools = {}

----------------------------------------------------------------
-- Sub-module registry
----------------------------------------------------------------
VT.subModules = {}

function VT:RegisterSubModule(info) VT.subModules[#VT.subModules + 1] = info end

----------------------------------------------------------------
-- Initialization
----------------------------------------------------------------
function VT:Initialize()
	-- Register this addon's config mode filter so /moveui → ValuTools only shows VT movers.
	if E.ConfigModeLayouts and E.ConfigModeLocalizedStrings then
		tinsert(E.ConfigModeLayouts, "VALUTOOLS")
		E.ConfigModeLocalizedStrings["VALUTOOLS"] = "|cff52dccdValu|r|cffffd100Tools|r"
	end

	-- Register plugin FIRST so the options tab always appears,
	-- even if a sub-module init errors.
	EP:RegisterPlugin(addonName, VT.InsertOptions, VT)

	-- Let each sub-module create its frames / movers (pcall-protected)
	for _, mod in ipairs(VT.subModules) do
		if mod.init then
			local ok, err = pcall(mod.init)
			if not ok then E:Print("|cffff0000ValuTools:|r sub-module init error: " .. tostring(err)) end
		end
	end

	-- Delayed update after the player frame is fully ready
	self:RegisterEvent("PLAYER_ENTERING_WORLD", function()
		C_Timer.After(1, function()
			for _, mod in ipairs(VT.subModules) do
				if mod.update then
					local ok, err = pcall(mod.update)
					if not ok then E:Print("|cffff0000ValuTools:|r sub-module update error: " .. tostring(err)) end
				end
			end
		end)
	end)
end

----------------------------------------------------------------
-- Main slash command: /vt  →  open ValuTools config tab
----------------------------------------------------------------
SLASH_VT1 = "/vt" -- luacheck: ignore 111
SlashCmdList["VT"] = function()
	if InCombatLockdown() then return end
	E:ToggleOptions()
	E.Libs["AceConfigDialog"]:SelectGroup("ElvUI", "ValuTools")
end

----------------------------------------------------------------
-- Debug slash commands
----------------------------------------------------------------
SLASH_VTLOOT1 = "/vtloot" -- luacheck: ignore 111
SlashCmdList["VTLOOT"] = function()
	if VT.OpenLootHistory then VT.OpenLootHistory() end
end

-- Targeted probe for the "External Defensives shows Blizzard's own duration text"
-- investigation: confirm live whether button.Duration is actually a Cooldown-type
-- widget (SetHideCountdownNumbers available) or something else, and whether it's
-- currently shown. Remove once that bug is confirmed fixed.
SLASH_VTCDMEXTDEF1 = "/vtcdmextdef" -- luacheck: ignore 111
SlashCmdList["VTCDMEXTDEF"] = function()
	print("=== VT CDM External Defensives probe ===")
	local extDef = _G.ExternalDefensivesFrame
	if not extDef then
		print("  ExternalDefensivesFrame: nil")
		return
	end
	local auraFrames = extDef.auraFrames
	if not auraFrames then
		print("  auraFrames: nil")
		return
	end
	-- Widened (2026-08-16): the original hard cap of 3 buttons, combined with
	-- iterating auraFrames in whatever order Blizzard populates them, could miss
	-- whichever slot actually had the active External Defensive - a prior probe run
	-- printed iidPresent=nil on all 3 (meaning button:Update() never even fired on
	-- those specific buttons), consistent with the real active button being at
	-- index 4+ and simply never sampled. Skip the anchor placeholder (matches
	-- SkinExternalDef's own `not button.isAuraAnchor` filter) and raise the cap to
	-- 8 - generous for this frame's realistic slot count - instead of hard-stopping
	-- at 3.
	local count = 0
	for _, button in ipairs(auraFrames) do
		if not button.isAuraAnchor and count < 8 then
			count = count + 1
			local d = button.Duration
			if not d then
				print(string.format("  [button %d] Duration: nil", count))
			else
				local hasHideAPI = type(d.SetHideCountdownNumbers) == "function"
				local okShown, shown = pcall(d.IsShown, d)
				local okType, objType
				if d.GetObjectType then
					okType, objType = pcall(d.GetObjectType, d)
				end
				print(
					string.format(
						"  [button %d] Duration objType=%s hasSetHideCountdownNumbers=%s IsShown=%s vtDurationHooked=%s",
						count,
						tostring((okType and objType) or "?"),
						tostring(hasHideAPI),
						tostring(okShown and shown),
						tostring(button.vtDurationHooked)
					)
				)
			end
			print(string.format("  [button %d] vtCooldown=%s vtUpdateHooked=%s", count, tostring(button.vtCooldown ~= nil), tostring(button.vtUpdateHooked)))
			-- Bug B ("custom cooldown never renders"): cached by the button:Update hook
			-- (CooldownManagerCenter.lua) each time it runs, so this shows the LAST real
			-- Update's auraInstanceID/duration outcome instead of guessing - run this
			-- while an External Defensive is actually active for a real reading.
			print(
				string.format(
					"  [button %d] iidPresent=%s iidSecret=%s durOk=%s durPresent=%s",
					count,
					tostring(button.vtLastIidPresent),
					tostring(button.vtLastIidSecret),
					tostring(button.vtLastDurOk),
					tostring(button.vtLastDurPresent)
				)
			)
		end
	end
end

SLASH_VTDEBUFFS1 = "/vtdebuffs" -- luacheck: ignore 111
SlashCmdList["VTDEBUFFS"] = function()
	print("=== VT DetachedDebuffs Container Research ===")
	local player = _G["ElvUF_Player"]
	local debuffs = player and player.Debuffs
	if not debuffs then
		print("  ElvUF_Player.Debuffs: nil")
		return
	end

	local ok, objType = pcall(debuffs.GetObjectType, debuffs)
	print(
		string.format(
			"  container type=%s buttons=%s indicators=%s",
			tostring(ok and objType),
			tostring(debuffs.buttons and "table" or "nil"),
			tostring(debuffs.indicators and "table" or "nil")
		)
	)
	local filterGroupCount = 0
	for _ in pairs(debuffs.filters or {}) do
		filterGroupCount = filterGroupCount + 1
	end
	print(
		string.format(
			"  spacing: element=%s line=%s group=%s (fallback)spacing=%s filterGroups=%d",
			tostring(debuffs.elementSpacing),
			tostring(debuffs.lineSpacing),
			tostring(debuffs.groupSpacing),
			tostring(debuffs.spacing),
			filterGroupCount
		)
	)

	-- tostring() on a secret value can itself throw, so every field is normalized to a
	-- safe display string before it ever reaches string.format/print.
	local function SafeStr(callOk, v)
		if not callOk then return "err:" .. tostring(v) end
		if v == nil then return "nil" end
		if issecretvalue and issecretvalue(v) then return "<secret>" end
		local ok2, s = pcall(tostring, v)
		return ok2 and s or "<unprintable>"
	end

	-- The button itself (not just child FontStrings) can become a FORBIDDEN object -
	-- confirmed in-game: button:IsShown()/button.texture:GetTexture() both threw
	-- "Attempt to access forbidden object", tainted by this addon. That's a
	-- stricter, separate protection from secret VALUES - no safe operation works on
	-- a forbidden object except checking IsForbidden() itself, so check that FIRST
	-- and skip everything else on a match instead of letting each field throw.
	local function IsForbiddenObj(obj)
		local forbidOk, forbidden = pcall(function() return obj.IsForbidden and obj:IsForbidden() end)
		return forbidOk and forbidden
	end

	local count = 0
	for button in next, debuffs.buttons or {} do
		count = count + 1
		if count > 5 then break end

		if IsForbiddenObj(button) then
			print(string.format("  [button %d] FORBIDDEN (tainted, cannot read)", count))
		else
			local shown = SafeStr(pcall(button.IsShown, button))
			local tex = button.texture and button.texture.GetTexture and SafeStr(pcall(button.texture.GetTexture, button.texture)) or "n/a"
			local timeText = button.textFrame and button.textFrame.time
			local timeTxt = timeText and timeText.GetText and SafeStr(pcall(timeText.GetText, timeText)) or "n/a"
			print(string.format("  [button %d] shown=%s texture=%s time=%s", count, shown, tex, timeTxt))
		end
	end
	if count == 0 then print("  (no active debuff buttons)") end

	-- Direct pixel measurement of these buttons is NOT possible from Lua - both
	-- approaches tried and confirmed blocked in-game: GetLeft/GetTop/GetWidth/
	-- GetHeight return secret values ("0 with plain geometry" for all buttons), and
	-- GetPoint() throws "Attempt to access forbidden object" on the button itself.
	-- Don't re-add either without new evidence the restriction has changed - gap
	-- sizing has to be judged visually (screenshots), not measured programmatically.
end

----------------------------------------------------------------
-- Options (tabbed layout)
----------------------------------------------------------------
function VT:InsertOptions()
	E.Options.args.ValuTools = {
		order = 1000,
		type = "group",
		name = "|TInterface\\AddOns\\ElvUI_ValuTools\\Media\\logo:16:16|t |cff52dccdValu|r|cffffd100Tools|r",
		childGroups = "tree",
		args = {
			_logo = {
				order = 0,
				type = "execute",
				name = "",
				image = "Interface\\AddOns\\ElvUI_ValuTools\\Media\\logo",
				imageWidth = 96,
				imageHeight = 96,
				func = function() end,
				width = "full",
			},
			_title = {
				order = 1,
				type = "header",
				name = "|cff52dccdValu|r|cffffd100Tools|r",
			},
		},
	}

	-- Each sub-module adds its own tab
	for _, mod in ipairs(VT.subModules) do
		if mod.options then
			local ok, err = pcall(mod.options, E.Options.args.ValuTools.args)
			if not ok then E:Print("|cffff0000ValuTools:|r options error: " .. tostring(err)) end
		end
	end
end

----------------------------------------------------------------
-- Bootstrap
----------------------------------------------------------------
E:RegisterModule(VT:GetName(), function() VT:Initialize() end)
