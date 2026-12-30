local E, L, V, P, G = unpack(ElvUI)
local VT = E:GetModule("ValuTools")
local UF = E:GetModule("UnitFrames")

-- Unit frame cast bars in two parts: a thin bar, and under it a strip with the icon, the spell name
-- and the time. ElvUI keeps driving the cast bar (progress, colors, texts, spark, ticks): we only
-- place its pieces again each time it configures them. Only for cast bars that are not attached to
-- the health bar, the power bar or the info panel.

-- Every frame ElvUI gives a cast bar: { unitframeType and ElvUI settings key, label }.
local UNITS = {
	{ "player", "Player" },
	{ "target", "Target" },
	{ "focus", "Focus" },
	{ "pet", "Pet" },
	{ "boss", "Boss" },
	{ "arena", "Arena" },
	{ "party", "Party" },
}

P.ValuTools.splitCastbar = {}
for _, info in ipairs(UNITS) do
	P.ValuTools.splitCastbar[info[1]] = { enable = false, barHeight = 8, gap = 2 }
end

-- Room kept for the time, in font heights, so the name doesn't move while the time counts.
local TIME_ROOM = { CURRENT = 2.6, REMAINING = 2.6, CURRENTMAX = 5.2, REMAININGMAX = 5.2 }

local strips = setmetatable({}, { __mode = "k" }) -- [cast bar] = our strip

local function Settings(unit)
	local db = E.db.ValuTools and E.db.ValuTools.splitCastbar
	return db and db[unit]
end

local function IsSplit(frame)
	local db = Settings(frame.unitframeType)
	return db and db.enable and frame.db.castbar.overlayOnFrame == "None"
end

local function GetStrip(castbar)
	local strip = strips[castbar]
	if not strip then
		strip = CreateFrame("Frame", nil, castbar)
		strip:SetTemplate("Transparent", nil, nil, nil, true)
		strips[castbar] = strip
	end
	-- Under the cast bar's own texts, which are drawn at its level.
	strip:SetFrameLevel(math.max(castbar:GetFrameLevel() - 1, 0))
	strip:Show()
	return strip
end

-- The strip is as tall as ElvUI's cast bar would be; the thin bar and the gap come on top of it.
local function PlaceBars(castbar, strip, cfg, db)
	local holder = castbar.Holder
	local border, spacing = E:Scale(UF.BORDER), E:Scale(UF.SPACING)
	local width, height = E:Scale(cfg.width), E:Scale(cfg.height)
	local barHeight, edge = E:Scale(db.barHeight), border + spacing
	holder:SetSize(width, height + E:Scale(db.gap) + barHeight + border * 2)
	castbar:ClearAllPoints()
	castbar:SetPoint("TOPLEFT", holder, "TOPLEFT", edge, -edge)
	castbar:SetSize(width - edge * 2, barHeight)
	strip:ClearAllPoints()
	strip:SetPoint("BOTTOMLEFT", holder, "BOTTOMLEFT", spacing, spacing)
	strip:SetSize(width - spacing * 2, height - spacing * 2)
end

-- Room the icon takes inside the strip. A detached icon stays where ElvUI puts it.
local function IconRoom(strip, cfg) return cfg.icon and cfg.iconAttached and strip:GetHeight() or 0 end

local function PlaceIcon(frame, strip, room)
	if room == 0 then return end
	local side = frame.ORIENTATION == "RIGHT" and "RIGHT" or "LEFT"
	local button = frame.Castbar.ButtonIcon.bg
	button:ClearAllPoints()
	button:SetPoint(side, strip, side)
	button:SetSize(room, room)
end

local function TimeRoom(castbar, cfg)
	if cfg.hideTime then return 0 end
	local _, fontSize = castbar.Time:GetFont()
	return (fontSize or 12) * (TIME_ROOM[cfg.format] or 5.2)
end

local function PlaceTexts(frame, strip, room)
	local castbar, cfg = frame.Castbar, frame.db.castbar
	local text, time = castbar.Text, castbar.Time
	local iconOnRight = frame.ORIENTATION == "RIGHT"
	local left, right = iconOnRight and 0 or room, iconOnRight and room or 0
	local timeX, textY = E:Scale(cfg.xOffsetTime) - right, E:Scale(cfg.yOffsetText)
	time:SetPoint("RIGHT", strip, "RIGHT", timeX, E:Scale(cfg.yOffsetTime))
	text:SetPoint("LEFT", strip, "LEFT", left + E:Scale(cfg.xOffsetText), textY)
	text:SetPoint("RIGHT", strip, "RIGHT", timeX - TimeRoom(castbar, cfg), textY)
	text:SetJustifyH("CENTER")
end

-- ElvUI places everything again by itself, except the name's right side and alignment, which it
-- only sets when it creates the cast bar.
local function Restore(castbar)
	local strip = strips[castbar]
	if not (strip and strip:IsShown()) then return end
	strip:Hide()
	castbar.Text:Point("RIGHT", castbar.Time, "LEFT", -4, 0)
	castbar.Text:SetJustifyH("LEFT")
end

local function Apply(frame)
	local castbar = frame.Castbar
	if not IsSplit(frame) then return Restore(castbar) end
	local cfg, strip = frame.db.castbar, GetStrip(castbar)
	PlaceBars(castbar, strip, cfg, Settings(frame.unitframeType))
	local room = IconRoom(strip, cfg)
	PlaceIcon(frame, strip, room)
	PlaceTexts(frame, strip, room)
end

hooksecurefunc(UF, "Configure_Castbar", function(_, frame)
	local ok, err = pcall(Apply, frame)
	if not ok then E:Print("Split cast bar: " .. tostring(err)) end
end)

----------------------------------------------------------------
-- Options
----------------------------------------------------------------
local function UpdateFrames()
	C_Timer.After(0, function() pcall(UF.Update_AllFrames, UF) end)
end

local function IsAttached(unit)
	local cfg = E.db.unitframe.units[unit].castbar
	return not cfg.enable or cfg.overlayOnFrame ~= "None"
end

local function UnitOptions(unit, label, order)
	local function get(key)
		return function() return Settings(unit)[key] end
	end
	local function set(key)
		return function(_, value)
			Settings(unit)[key] = value
			UpdateFrames()
		end
	end
	local function hidden() return not Settings(unit).enable or IsAttached(unit) end
	local slider = { hidden = hidden }
	return {
		order = order,
		type = "group",
		inline = true,
		name = label,
		disabled = function() return IsAttached(unit) end,
		args = {
			enable = VT:OptToggle("Split Cast Bar", nil, 1, get("enable"), set("enable")),
			barHeight = VT:OptSlider(
				"Bar Height",
				"The thin bar. The strip under it uses the cast bar height set in ElvUI.",
				2,
				2,
				40,
				1,
				get("barHeight"),
				set("barHeight"),
				slider
			),
			gap = VT:OptSlider(
				"Gap",
				"Space between the bar and the strip.",
				3,
				0,
				20,
				1,
				get("gap"),
				set("gap"),
				slider
			),
		},
	}
end

VT:RegisterSubModule({
	options = function(args)
		local unitFrames = args.appearance and args.appearance.args.unitFrames
		if not unitFrames then return end
		unitFrames.args.splitCastbarHeader = VT:OptHeader("Split Cast Bar", 20)
		unitFrames.args.splitCastbarDesc = VT:OptDesc(
			"A thin cast bar with the icon, spell name and time in their own strip under it. Colors, fonts, "
				.. "width and text offsets stay in ElvUI's cast bar settings. Greyed out: that cast bar is off, or "
				.. "attached to a part of the frame (its Attach To setting must be None).\n",
			21
		)
		for i, info in ipairs(UNITS) do
			unitFrames.args["splitCastbar" .. info[1]] = UnitOptions(info[1], info[2], 21 + i)
		end
	end,
})
