local E, L, V, P, G = unpack(ElvUI)
local VT = E:GetModule("ValuTools")
local UF = E:GetModule("UnitFrames")

-- Our own check, cross and question mark for the party/raid ready check icon. ElvUI keeps
-- handling size, position, visibility and fade: only the textures and the layer are ours.
P.ValuTools.readyCheckIcons = { enable = true }

local ICON_PATH = "Interface\\AddOns\\ElvUI_ValuTools\\Media\\Icons\\ReadyCheck"
local TEXTURES = {
	readyTexture = ICON_PATH .. "Ready.tga",
	notReadyTexture = ICON_PATH .. "NotReady.tga",
	waitingTexture = ICON_PATH .. "Waiting.tga",
}

-- ElvUI's own icons, auras and cast bars go up to about 150, inside the same strata.
local TOP_LEVEL = 1000

local originals = setmetatable({}, { __mode = "k" }) -- [element] = the textures it had before
local layers = setmetatable({}, { __mode = "k" }) -- [element] = our frame holding it on top

local function IsEnabled()
	local db = E.db.ValuTools and E.db.ValuTools.readyCheckIcons
	return db and db.enable
end

local function RaiseIcon(element)
	local layer = layers[element]
	if not layer then
		local parent = element:GetParent()
		layer = CreateFrame("Frame", nil, parent)
		layer:SetAllPoints()
		layer.originalParent = parent
		layers[element] = layer
	end
	layer:SetFrameLevel(TOP_LEVEL)
	element:SetParent(layer)
end

local function UseOurs(element)
	if originals[element] then return end
	local saved = {}
	for key, path in pairs(TEXTURES) do
		saved[key] = element[key]
		element[key] = path
	end
	originals[element] = saved
	RaiseIcon(element)
	-- An atlas shown earlier leaves its crop behind, which would cut our files.
	element:SetTexCoord(0, 1, 0, 1)
end

local function Restore(element)
	local saved = originals[element]
	if not saved then return end
	for key in pairs(TEXTURES) do
		element[key] = saved[key]
	end
	originals[element] = nil
	element:SetParent(layers[element].originalParent)
end

local function ApplyToFrame(frame)
	local element = frame.ReadyCheckIndicator
	if not element then return end
	if IsEnabled() then
		UseOurs(element)
	else
		Restore(element)
	end
end

local function ApplyAll()
	for _, frame in ipairs(E.oUF.objects) do
		ApplyToFrame(frame)
	end
end

local function Preview()
	return string.format(
		"|T%s:24:24|t  Ready     |T%s:24:24|t  Not ready     |T%s:24:24|t  Waiting\n",
		TEXTURES.readyTexture,
		TEXTURES.notReadyTexture,
		TEXTURES.waitingTexture
	)
end

VT:RegisterSubModule({
	init = function()
		-- Frames can be created after login (a larger raid layout), so follow each configuration.
		hooksecurefunc(UF, "Configure_ReadyCheckIcon", function(_, frame) ApplyToFrame(frame) end)
	end,

	update = ApplyAll,

	options = function(args)
		local unitFrames = args.appearance and args.appearance.args.unitFrames
		if not unitFrames then return end
		unitFrames.args.readyCheckHeader = VT:OptHeader("Ready Check Icons", 10)
		unitFrames.args.readyCheckDesc = VT:OptDesc(
			"Replaces the ready check icons on the party and raid frames with ours, drawn above "
				.. "everything else on the frame. Size and position stay in ElvUI: "
				.. "UnitFrames > Party or Raid > Ready Check Icon.\n",
			11
		)
		unitFrames.args.readyCheckPreview = VT:OptDesc(Preview(), 12)
		unitFrames.args.readyCheckEnable = VT:OptToggle("Enable", nil, 13, IsEnabled, function(_, v)
			E.db.ValuTools.readyCheckIcons.enable = v
			ApplyAll()
		end)
	end,
})
