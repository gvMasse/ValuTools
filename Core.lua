local E, L, V, P, G = unpack(ElvUI)
local VT = E:NewModule("ValuTools", "AceEvent-3.0")
local EP = LibStub("LibElvUIPlugin-1.0")

local addonName = ...

-- Root defaults table (sub-modules add their own keys)
P.ValuTools = {}
P.ValuTools.debugMode = false

----------------------------------------------------------------
-- Sub-module registry
----------------------------------------------------------------
VT.subModules = {}

function VT:RegisterSubModule(info) VT.subModules[#VT.subModules + 1] = info end

----------------------------------------------------------------
-- Debug print gate
----------------------------------------------------------------
-- Most modules pcall-wrap their event/hook callback bodies and print on a
-- caught error so a bug can be root-caused instead of silently vanishing
-- (see CLAUDE.md's "Common Patterns"). Left unconditional, this floods chat
-- during completely normal play with catches that are benign and
-- self-healing (a single missed tick, an already-mitigated Blizzard-side
-- taint that recovers on its own). Those call sites route through here
-- instead of E:Print directly, gated on E.db.ValuTools.debugMode (default
-- off, toggle via /vtdebug or the ValuTools options tab).
--
-- A one-time setup failure that leaves a whole feature dead for the rest of
-- the session (a sub-module failing init entirely, a hard dependency
-- missing) is a real, always-visible loss regardless of this toggle - those
-- call sites keep calling E:Print directly, not this.
function VT:DebugPrint(msg)
	if E.db.ValuTools.debugMode then E:Print(msg) end
end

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

-- Quick toggle for the debug-print gate above (mirrors the options checkbox).
SLASH_VTDEBUG1 = "/vtdebug" -- luacheck: ignore 111
SlashCmdList["VTDEBUG"] = function()
	E.db.ValuTools.debugMode = not E.db.ValuTools.debugMode
	print("|cff52dccdValu|r|cffffd100Tools|r Debug Mode: " .. (E.db.ValuTools.debugMode and "|cff00ff00ON|r" or "|cffff0000OFF|r"))
end

----------------------------------------------------------------
-- Debug slash commands
----------------------------------------------------------------
SLASH_VTLOOT1 = "/vtloot" -- luacheck: ignore 111
SlashCmdList["VTLOOT"] = function()
	if VT.OpenLootHistory then VT.OpenLootHistory() end
end

-- Toggles BuffReminders' Test Mode: force-shows every enabled reminder icon,
-- a sample Battle Res charge, and a fake Healer Mana Bar, so the whole layout
-- can be positioned via /moveui without needing real missing buffs or a real
-- dungeon/healer. Real feature (options-panel toggle mirrors this), not debug.
SLASH_VTBUFFTEST1 = "/vtbufftest" -- luacheck: ignore 111
SlashCmdList["VTBUFFTEST"] = function()
	if not VT.ToggleBuffRemindersTestMode then return end
	local on = VT.ToggleBuffRemindersTestMode()
	print("|cff52dccdValu|r|cffffd100Tools|r Buff Reminders test mode: " .. (on and "|cff00ff00ON|r" or "|cffff0000OFF|r"))
end

-- REOPENED (2026-08-17): re-added after the "vtCooldown fixed" claim was
-- retracted - a follow-up report says the custom External Defensives timer
-- specifically doesn't show while in combat. Run this WHILE an External
-- Defensive is actually active AND you are in combat for a real reading -
-- inCombat=false readings don't confirm or refute the combat-only hypothesis.
-- Also checks for a native Cooldown-type widget on the button (in case
-- restyling Blizzard's own display turns out safer than rebuilding it) and
-- whether button.Duration's text is actually live-ticking, per a debugger-agent
-- investigation that cross-referenced EllesmereUI's own combat-aura-restriction
-- handling (C_Secrets.ShouldAurasBeSecret - not previously used in this addon).
local function VTDumpActiveButtonExtras(count, button)
	local d = button.Duration
	if not (d and d.GetText) then return end
	local ok1, text1 = pcall(d.GetText, d)
	local safe1 = (ok1 and text1 and not (issecretvalue and issecretvalue(text1))) and text1 or "?"
	print(string.format("  [button %d] Duration text now=%s (sampling again in 2s)", count, tostring(safe1)))
	C_Timer.After(2, function()
		local ok2, text2 = pcall(d.GetText, d)
		local safe2 = (ok2 and text2 and not (issecretvalue and issecretvalue(text2))) and text2 or "?"
		print(string.format("  [button %d] Duration text +2s=%s (ticking=%s)", count, tostring(safe2), tostring(safe1 ~= safe2)))
	end)

	for _, regionSet in ipairs({ { button:GetChildren() }, { button:GetRegions() } }) do
		for _, obj in ipairs(regionSet) do
			local okType, objType = pcall(obj.GetObjectType, obj)
			if okType and objType == "Cooldown" and obj ~= button.vtCooldown then
				local okName, name = pcall(obj.GetName, obj)
				print(string.format("  [button %d] found native Cooldown widget: %s", count, tostring((okName and name) or obj)))
			end
		end
	end
end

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
	local count = 0
	local extrasDone = 0
	for _, button in ipairs(auraFrames) do
		if not button.isAuraAnchor and count < 8 then
			count = count + 1
			print(
				string.format(
					"  [button %d] inCombat=%s aurasRestricted=%s iidPresent=%s iidSecret=%s durPresent=%s durErr=%s",
					count,
					tostring(button.vtLastInCombat),
					tostring(button.vtLastAurasRestricted),
					tostring(button.vtLastIidPresent),
					tostring(button.vtLastIidSecret),
					tostring(button.vtLastDurPresent),
					tostring(button.vtLastDurErr)
				)
			)
			print(string.format("  [button %d] buttonInfo: %s", count, tostring(button.vtLastButtonInfoDump)))
			if button.vtLastIidPresent and extrasDone < 2 then
				extrasDone = extrasDone + 1
				VTDumpActiveButtonExtras(count, button)
			end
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

-- Probe for "party debuffs show nothing" - confirmed via disabling ValuTools
-- entirely (debuffs work) vs. re-enabling it (they don't), narrowing to something
-- in this addon, but every module that touches party/raid frames has been
-- checked and cleared by reading source (DetachedDebuffs is scoped away from
-- party via container ~= GetPlayerDebuffs(), HealerLayout's CreateAndUpdateHeaderGroup
-- call matches ElvUI's own options-UI usage exactly, CastColors is scoped to
-- target/focus only). Run this ONCE, right after the symptom happens - takes a
-- couple seconds, no toggling or reload needed - and report the output.
SLASH_VTPARTYDEBUFFS1 = "/vtpartydebuffs" -- luacheck: ignore 111
SlashCmdList["VTPARTYDEBUFFS"] = function()
	print("=== VT Party Debuffs probe ===")

	local function SafeCall(fn)
		if type(fn) ~= "function" then return "n/a" end
		local ok, v = pcall(fn)
		if not ok then return "err:" .. tostring(v) end
		if issecretvalue and issecretvalue(v) then return "<secret>" end
		return tostring(v)
	end

	print(
		string.format(
			"  IsRestrictedAuras=%s combat=%s encounter=%s challengeMode=%s pvp=%s",
			SafeCall(function() return E.IsRestrictedAuras and E:IsRestrictedAuras() end),
			SafeCall(function() return E:IsRestrictedCombat() end),
			SafeCall(function() return E:IsRestrictedEncounter() end),
			SafeCall(function() return E:IsRestrictedChallengeMode() end),
			SafeCall(function() return E:IsRestrictedPvPMatch() end)
		)
	)

	local hlDB = E.db.ValuTools and E.db.ValuTools.healerLayout
	print(string.format("  HealerLayout: enable=%s applied=%s", tostring(hlDB and hlDB.enable), tostring(hlDB and hlDB.applied)))

	local header = _G["ElvUF_Party"]
	print(
		string.format(
			"  ElvUF_Party header: exists=%s shown=%s numGroups=%s",
			tostring(header ~= nil),
			SafeCall(function() return header and header:IsShown() end),
			tostring(header and header.numGroups)
		)
	)

	-- ElvUF_Party1.."N" are NOT real global names - individual party member
	-- frames are secure-header-generated children, not predictably named. Prior
	-- run: header.groups[1] existed and was shown, but nothing printed below it -
	-- meaning either GetChildren() returned nothing, or every child failed the
	-- `.unit` filter. Don't filter this time - dump every child raw so which one
	-- it is stops being a guess.
	local function DumpFrameRaw(label, frame)
		if not frame then
			print(string.format("  %s: nil", label))
			return
		end
		local name = SafeCall(function() return frame.GetName and frame:GetName() end)
		local attrUnit = SafeCall(function() return frame.GetAttribute and frame:GetAttribute("unit") end)
		local debuffs = frame.Debuffs
		-- tostring() on a table prints its identity (e.g. "table: 0x...") - same
		-- address across two different frames would prove they share ONE
		-- container object instead of each having their own, explaining
		-- identically-matching counts across every child seen in the prior run.
		print(string.format("  %s: name=%s .unit=%s attrUnit=%s .Debuffs=%s", label, name, tostring(frame.unit), attrUnit, tostring(debuffs)))
		if debuffs then
			local filterCount, activeCount, poolCount, shownCount = 0, 0, 0, 0
			for _ in pairs(debuffs.filters or {}) do
				filterCount = filterCount + 1
			end
			for _ in pairs(debuffs.active or {}) do
				activeCount = activeCount + 1
			end
			for button in next, debuffs.buttons or {} do
				poolCount = poolCount + 1
				local ok, shown = pcall(button.IsShown, button)
				if ok and shown then shownCount = shownCount + 1 end
			end
			print(
				string.format(
					"    Debuffs: dbEnable=%s containerShown=%s filters=%d active=%d poolButtons=%d SHOWN=%d",
					tostring(debuffs.db and debuffs.db.enable),
					SafeCall(function() return debuffs:IsShown() end),
					filterCount,
					activeCount,
					poolCount,
					shownCount
				)
			)
			for key, info in pairs(debuffs.filters or {}) do
				print(string.format("      [%s] filter=%s", tostring(key), tostring(info and info.filter)))
			end
		end
	end

	local group1 = header and header.groups and header.groups[1]
	print(string.format("  header.groups[1]: exists=%s shown=%s", tostring(group1 ~= nil), SafeCall(function() return group1 and group1:IsShown() end)))
	if group1 then
		local ok, children = pcall(function() return { group1:GetChildren() } end)
		if ok then
			print(string.format("  group1:GetChildren() count=%d", #children))
			for i, child in ipairs(children) do
				DumpFrameRaw("group1 child " .. i, child)
			end
		else
			print("  group1:GetChildren() error: " .. tostring(children))
		end
	end

	-- Fallback: also walk the top-level header's own children, in case this
	-- profile's layout doesn't nest through a sub-group the way assumed above.
	if header then
		local ok, children = pcall(function() return { header:GetChildren() } end)
		if ok then
			print(string.format("  header:GetChildren() count=%d", #children))
			for i, child in ipairs(children) do
				DumpFrameRaw("header child " .. i, child)
			end
		end
	end
end

-- Companion to /vtpartydebuffs: that probe only shows what ALREADY made it into
-- ElvUI's container, which is useless for telling "ElvUI's default filter never
-- matched this aura (working as designed)" apart from "something is actually
-- broken" - user correctly called this out live, mid-boss-fight, with a bleed
-- that should have hit every party member. This reads the raw aura data straight
-- off C_UnitAuras (bypassing ElvUI's filter entirely) and checks it against
-- Blizzard's own native classification APIs (the same ones ElvUI_Options exposes
-- as /dump test commands in its filter-string help panel) - giving an
-- apples-to-apples "does this exist and what IS it" independent of whatever
-- ElvUI decided to do with it.
SLASH_VTAURARAW1 = "/vtauraraw" -- luacheck: ignore 111
SlashCmdList["VTAURARAW"] = function(msg)
	local unit = (msg and msg ~= "" and msg) or "party1"
	print(string.format("=== VT Raw Aura probe (%s) ===", unit))

	if not UnitExists(unit) then
		print(string.format("  %s: does not exist", unit))
		return
	end

	local function SafeFlag(fn, spellID)
		if type(fn) ~= "function" then return "n/a" end
		local ok, v = pcall(fn, spellID)
		if not ok then return "err" end
		if issecretvalue and issecretvalue(v) then return "<secret>" end
		return tostring(v)
	end

	local count = 0
	local i = 1
	while true do
		local ok, aura = pcall(C_UnitAuras.GetAuraDataByIndex, unit, i, "HARMFUL")
		if not ok or not aura then break end
		count = count + 1

		local spellID = aura.spellId
		local secretID = issecretvalue and issecretvalue(spellID)
		local idStr = secretID and "<secret>" or tostring(spellID)

		local nameOk, name = pcall(function() return aura.name end)
		local nameStr = (nameOk and name and not (issecretvalue and issecretvalue(name))) and name or "<secret/err>"

		if secretID then
			print(string.format("  [%d] name=%s spellID=<secret> - cannot test classification flags", i, nameStr))
		else
			print(
				string.format(
					"  [%d] name=%s spellID=%s important=%s crowdControl=%s bigDefensive=%s externalDefensive=%s",
					i,
					nameStr,
					idStr,
					SafeFlag(C_Spell and C_Spell.IsSpellImportant, spellID),
					SafeFlag(C_Spell and C_Spell.IsSpellCrowdControl, spellID),
					SafeFlag(C_UnitAuras and C_UnitAuras.AuraIsBigDefensive, spellID),
					SafeFlag(C_Spell and C_Spell.IsExternalDefensive, spellID)
				)
			)
		end

		i = i + 1
	end

	print(string.format("  Total HARMFUL auras found on %s via C_UnitAuras: %d", unit, count))
	print("  Compare this count/list against /vtpartydebuffs's buttons=N for the same unit run right after this.")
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
			debugMode = {
				order = 2,
				type = "toggle",
				name = "Debug Mode",
				desc = "Shows diagnostic messages from caught, self-recovering errors throughout ValuTools "
					.. "(rare edge cases, already-mitigated Blizzard-side quirks, etc). Leave this off for "
					.. "normal play - a feature that's actually broken still prints regardless of this "
					.. "setting. Quick toggle: /vtdebug",
				get = function() return E.db.ValuTools.debugMode end,
				set = function(_, v) E.db.ValuTools.debugMode = v end,
				width = "full",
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
