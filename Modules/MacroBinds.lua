local E, L, V, P, G = unpack(ElvUI) -- luacheck: ignore 211/L 211/V 211/G
local VT = E:GetModule("ValuTools")

local CreateFrame = CreateFrame
local InCombatLockdown = InCombatLockdown
local ClearOverrideBindings = ClearOverrideBindings
local SetOverrideBindingClick = SetOverrideBindingClick
local tinsert, tremove = tinsert, tremove

----------------------------------------------------------------
-- Purpose: bind a key to run a macro (including protected spell casts).
--
-- Pattern (same as BigWigs' pull-timer keybind, but with a SECURE button so the
-- macro can cast/use in combat):
--   * one hidden SecureActionButtonTemplate per bind, type="macro" + macrotext.
--   * SetOverrideBindingClick(owner, true, key, buttonName) maps the key to a
--     secure "click" on that button — the canonical way OPie/Clique bind keys to
--     protected actions.  The hardware keypress drives the secure execution path,
--     so casting works mid-combat.
--   * Override bindings are TRANSIENT (reset every reload/relog) and both they and
--     the macrotext attribute can only be set OUT of combat.  So we (re)apply on
--     login (update) and on config change, deferring to PLAYER_REGEN_ENABLED when
--     in combat.  They do NOT appear in the Blizzard Key Bindings UI by design.
----------------------------------------------------------------

P.ValuTools.macroBinds = {
	enable = false,
	binds = {}, -- array of { name = "", key = "", macro = "" }
}

local owner -- hidden frame that owns our override bindings
local buttons = {} -- [i] = SecureActionButtonTemplate button
local optionsRef -- live reference to the module's options args table (for dynamic list)

local function GetDB() return E.db.ValuTools and E.db.ValuTools.macroBinds end

local function GetButton(i)
	if buttons[i] then return buttons[i] end
	local btn = CreateFrame("Button", "VT_MacroBindButton" .. i, E.UIParent, "SecureActionButtonTemplate")
	btn:Hide()
	btn:RegisterForClicks("AnyDown", "AnyUp")
	btn:SetAttribute("type", "macro")
	buttons[i] = btn
	return btn
end

local function ApplyBindings()
	if not owner then return end
	local db = GetDB()

	-- Setting override bindings / secure attributes is blocked in combat.
	if InCombatLockdown() then
		owner:RegisterEvent("PLAYER_REGEN_ENABLED")
		return
	end

	ClearOverrideBindings(owner)
	if not db or not db.enable or not db.binds then return end

	for i, bind in ipairs(db.binds) do
		local btn = GetButton(i)
		btn:SetAttribute("type", "macro")
		btn:SetAttribute("macrotext", bind.macro or "")
		if bind.key and bind.key ~= "" then SetOverrideBindingClick(owner, true, bind.key, btn:GetName()) end
	end
end

-- (Re)populate the per-bind option groups into the live args table.  The options
-- builder runs only once (when the config first opens), so dynamic add/remove has
-- to mutate optionsRef and NotifyChange — re-running this rather than a /reload.
local function BuildBindArgs()
	if not optionsRef then return end
	local a = optionsRef

	-- Drop stale dynamic groups (keys are prefixed "bind_").
	for k in pairs(a) do
		if type(k) == "string" and k:find("^bind_") then a[k] = nil end
	end

	local db = GetDB()
	if not (db and db.binds) then return end

	for i in ipairs(db.binds) do
		local idx = i
		local function bdb()
			local d = GetDB()
			return d and d.binds and d.binds[idx]
		end
		a["bind_" .. idx] = {
			order = 10 + idx,
			type = "group",
			inline = true,
			name = function()
				local b = bdb()
				return (b and b.name and b.name ~= "" and b.name) or ("Bind " .. idx)
			end,
			args = {
				name = {
					order = 1,
					type = "input",
					name = "Label",
					width = "normal",
					get = function()
						local b = bdb()
						return b and b.name
					end,
					set = function(_, v)
						local b = bdb()
						if b then b.name = v end
						BuildBindArgs()
						LibStub("AceConfigRegistry-3.0"):NotifyChange("ElvUI")
					end,
				},
				key = {
					order = 2,
					type = "keybinding",
					name = "Keybind",
					width = "normal",
					get = function()
						local b = bdb()
						return b and b.key
					end,
					set = function(_, v)
						local b = bdb()
						if b then b.key = v end
						ApplyBindings()
					end,
				},
				macro = {
					order = 3,
					type = "input",
					multiline = 5,
					width = "full",
					name = "Macro",
					desc = "Macro commands, e.g. /cast Heroism  or  /run C_PartyInfo.DoCountdown(10)",
					get = function()
						local b = bdb()
						return b and b.macro
					end,
					set = function(_, v)
						local b = bdb()
						if b then b.macro = v end
						ApplyBindings()
					end,
				},
				remove = {
					order = 4,
					type = "execute",
					name = "Remove",
					confirm = true,
					confirmText = "Remove this macro bind?",
					func = function()
						local d = GetDB()
						if d and d.binds then
							tremove(d.binds, idx)
							ApplyBindings()
							BuildBindArgs()
							LibStub("AceConfigRegistry-3.0"):NotifyChange("ElvUI")
						end
					end,
				},
			},
		}
	end
end

VT:RegisterSubModule({
	init = function()
		owner = CreateFrame("Frame", "VT_MacroBindOwner", E.UIParent)
		owner:SetScript("OnEvent", function(self, event)
			self:UnregisterEvent(event)
			ApplyBindings()
		end)
	end,

	-- Runs on PLAYER_ENTERING_WORLD + C_Timer.After(1): re-apply the transient
	-- override bindings each login/reload.
	update = ApplyBindings,

	options = function(args)
		args.macroBinds = {
			order = 110,
			type = "group",
			name = VT:TabIcon("Macro Binds", "Interface\\AddOns\\ElvUI_ValuTools\\Media\\Icons\\Keycap.tga"),
			args = {
				header = { order = 0, type = "header", name = "Macro Binds" },
				desc = {
					order = 1,
					type = "description",
					name = "Bind a key to run a macro — including spell casts and item use.\n\n"
						.. "|cffffd100Note:|r a key set here OVERRIDES your normal keybinding for that key while "
						.. "this module is enabled. Bindings are re-applied on login and after combat, and are not "
						.. "shown in the Blizzard Key Bindings menu.\n",
				},
				enable = {
					order = 2,
					type = "toggle",
					name = "Enable",
					get = function()
						local db = GetDB()
						return db and db.enable
					end,
					set = function(_, v)
						local db = GetDB()
						if db then db.enable = v end
						ApplyBindings()
					end,
				},
				add = {
					order = 3,
					type = "execute",
					name = "Add Bind",
					func = function()
						local db = GetDB()
						if db then
							tinsert(db.binds, { name = "New Bind", key = "", macro = "" })
							ApplyBindings()
							BuildBindArgs()
							LibStub("AceConfigRegistry-3.0"):NotifyChange("ElvUI")
						end
					end,
				},
			},
		}

		-- Keep a live reference to this group's args and populate the dynamic list.
		optionsRef = args.macroBinds.args
		BuildBindArgs()
	end,
})
