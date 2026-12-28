local E, L, V, P, G = unpack(ElvUI)
local VT = E:GetModule("ValuTools")

-- Overrides WorldTextScale_v2 and WorldTextScreenY_v2 on login so the values
-- survive reloads.  Primarily useful for Brewmaster Monk to make Stagger damage
-- numbers large and well-positioned.

----------------------------------------------------------------
-- Defaults  (match the values from the macro)
----------------------------------------------------------------
P.ValuTools.fct = {
	enable = false,
	scale = 100000, -- WorldTextScale_v2
	screenY = 0, -- WorldTextScreenY_v2
}

local function GetDB() return E.db.ValuTools and E.db.ValuTools.fct end

local function ApplyCVars()
	local db = GetDB()
	if not db or not db.enable then return end
	local setFn = (C_CVar and C_CVar.SetCVar) or SetCVar -- luacheck: ignore 113
	if not setFn then return end
	pcall(setFn, "WorldTextScale_v2", tostring(db.scale or 100000))
	pcall(setFn, "WorldTextScreenY_v2", tostring(db.screenY or 0))
end

----------------------------------------------------------------
-- Register
----------------------------------------------------------------
VT:RegisterSubModule({
	init = function()
		local f = CreateFrame("Frame")
		f:RegisterEvent("PLAYER_LOGIN")
		f:SetScript("OnEvent", function() ApplyCVars() end)
	end,

	options = function(args)
		if not (args.appearance and args.appearance.args) then return end
		local group = { order = 5, type = "group", name = "Combat Text", args = {} }
		args.appearance.args.combatText = group

		local function isDisabled()
			local db = GetDB()
			return not (db and db.enable)
		end

		group.args.fctHeader = { order = 80, type = "header", name = "Floating Combat Text" }
		group.args.fctDesc = {
			order = 81,
			type = "description",
			name = "Override WorldTextScale_v2 and WorldTextScreenY_v2 on every login.\n"
				.. "Useful for Brewmaster Monk to keep Stagger numbers large and visible.\n",
		}
		group.args.fctEnable = {
			order = 82,
			type = "toggle",
			name = "Enable",
			get = function()
				local db = GetDB()
				return db and db.enable
			end,
			set = function(_, v)
				local db = GetDB()
				if db then db.enable = v end
				if v then ApplyCVars() end
			end,
		}
		group.args.fctScale = {
			order = 83,
			type = "range",
			name = "Text Scale (WorldTextScale_v2)",
			desc = "Macro default: 100000",
			min = 100,
			max = 500000,
			step = 1000,
			disabled = isDisabled,
			get = function()
				local db = GetDB()
				return (db and db.scale) or 100000
			end,
			set = function(_, v)
				local db = GetDB()
				if db then db.scale = v end
				ApplyCVars()
			end,
		}
		group.args.fctScreenY = {
			order = 84,
			type = "range",
			name = "Screen Y (WorldTextScreenY_v2)",
			desc = "Macro default: 0",
			min = -200,
			max = 200,
			step = 1,
			disabled = isDisabled,
			get = function()
				local db = GetDB()
				return (db and db.screenY) or 0
			end,
			set = function(_, v)
				local db = GetDB()
				if db then db.screenY = v end
				ApplyCVars()
			end,
		}
		group.args.fctApply = {
			order = 85,
			type = "execute",
			name = "Apply Now",
			desc = "Re-apply the CVar values immediately without a reload.",
			disabled = isDisabled,
			func = function() ApplyCVars() end,
		}
	end,
})
