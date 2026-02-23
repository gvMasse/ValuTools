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

function VT:RegisterSubModule(info)
	VT.subModules[#VT.subModules + 1] = info
end

----------------------------------------------------------------
-- Initialization
----------------------------------------------------------------
function VT:Initialize()
	-- Register plugin FIRST so the options tab always appears,
	-- even if a sub-module init errors.
	EP:RegisterPlugin(addonName, VT.InsertOptions, VT)

	-- Let each sub-module create its frames / movers (pcall-protected)
	for _, mod in ipairs(VT.subModules) do
		if mod.init then
			local ok, err = pcall(mod.init)
			if not ok then
				E:Print("|cffff0000ValuTools:|r sub-module init error: " .. tostring(err))
			end
		end
	end

	-- Delayed update after the player frame is fully ready
	self:RegisterEvent("PLAYER_ENTERING_WORLD", function()
		C_Timer.After(1, function()
			for _, mod in ipairs(VT.subModules) do
				if mod.update then
					local ok, err = pcall(mod.update)
					if not ok then
						E:Print("|cffff0000ValuTools:|r sub-module update error: " .. tostring(err))
					end
				end
			end
		end)
	end)
end

----------------------------------------------------------------
-- Options (tabbed layout)
----------------------------------------------------------------
function VT:InsertOptions()
	E.Options.args.ValuTools = {
		order = 1000,
		type = "group",
		name = "|cffffd100ValuTools|r",
		childGroups = "tree",
		args = {},
	}

	-- Each sub-module adds its own tab
	for _, mod in ipairs(VT.subModules) do
		if mod.options then mod.options(E.Options.args.ValuTools.args) end
	end
end

----------------------------------------------------------------
-- Bootstrap
----------------------------------------------------------------
E:RegisterModule(VT:GetName(), function() VT:Initialize() end)
