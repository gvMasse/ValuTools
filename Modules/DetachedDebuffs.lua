local E, L, V, P, G = unpack(ElvUI)
local VT = E:GetModule("ValuTools")
local UF = E:GetModule("UnitFrames")

----------------------------------------------------------------
-- Defaults
----------------------------------------------------------------
P.ValuTools.detachedDebuffs = {
	enable = false,
	anchorPoint = "TOPLEFT", -- which corner/edge of the debuffs frame is pinned to the mover
	durationFontSize = 0, -- 0 = use ElvUI's global cooldown text size
	horizontalSpacing = 0, -- 0 = use ElvUI's own Spacing setting
	verticalSpacing = 0, -- 0 = use ElvUI's own Spacing setting
}

----------------------------------------------------------------
-- Locals
----------------------------------------------------------------
local anchorFrame
local detachApplied = false -- recursion guard for SetPoint hook

local function GetDB() return E.db.ValuTools and E.db.ValuTools.detachedDebuffs end

local function GetPlayerDebuffs()
	local player = _G["ElvUF_Player"]
	return player and player.Debuffs
end

----------------------------------------------------------------
-- Detach / reattach
----------------------------------------------------------------
local function ApplyDetach()
	if detachApplied then return end
	local db = GetDB()
	if not db or not db.enable then return end

	local debuffs = GetPlayerDebuffs()
	if not debuffs or not anchorFrame then return end

	detachApplied = true
	local pt = db.anchorPoint or "TOPLEFT"
	debuffs:ClearAllPoints()
	debuffs:SetPoint(pt, anchorFrame, pt)
	detachApplied = false
end

local function RestoreAttach()
	local player = _G["ElvUF_Player"]
	if player and UF.Configure_Auras then UF:Configure_Auras(player, "Debuffs") end
end

-- Debounced version for option sliders. AceConfig's range widget with a fine
-- step (0.1 over a 0-20 range = up to 200 steps) can call set() many times per
-- second while the user is actively dragging - each call was triggering a full
-- Configure_Auras rebuild synchronously. Likely root cause of a session-transient
-- bug where nameplate debuffs stopped rendering entirely after dragging these
-- sliders (fixed by /reload, consistent with the forbidden-object taint already
-- confirmed elsewhere in this module - Blizzard's DisableUntrustedLayoutScripts-
-- Template protection appears to react to rapid addon-side interference broadly,
-- not just on the specific container being rebuilt). Collapse a burst of rapid
-- calls into a single rebuild fired 0.3s after the LAST call (not the first) -
-- reset the timer on every call so it only actually runs once dragging stops,
-- instead of once per tick or once per fixed window.
local restoreAttachTimer
local function RestoreAttachDebounced()
	if restoreAttachTimer then restoreAttachTimer:Cancel() end
	restoreAttachTimer = C_Timer.NewTimer(0.3, function()
		restoreAttachTimer = nil
		RestoreAttach()
	end)
end

local function HookDebuffs()
	local debuffs = GetPlayerDebuffs()
	if not debuffs or debuffs._vtHooked then return end

	hooksecurefunc(debuffs, "SetPoint", function()
		local db = GetDB()
		if not detachApplied and db and db.enable then C_Timer.After(0, ApplyDetach) end
	end)

	debuffs._vtHooked = true
end

local function SyncAnchorSize()
	local debuffs = GetPlayerDebuffs()
	if not debuffs or not anchorFrame then return end

	-- The Retail AuraContainer's GetSize() can return secret numbers (its dimensions
	-- depend on secret aura state in some execution contexts) - never compare directly.
	local w, h = debuffs:GetSize()
	if w and h and not issecretvalue(w) and not issecretvalue(h) and w > 0 and h > 0 then anchorFrame:SetSize(w, h) end
end

----------------------------------------------------------------
-- Duration font override
----------------------------------------------------------------
-- Blizzard's own AuraButton widget re-applies its own font to this FontString every
-- time the duration text refreshes (i.e. every tick while a debuff is counting down),
-- which stomps a one-time SetFont from us moments after it lands - the size visibly
-- "doesn't stick". Hook SetFont on the text itself so any future call (from Blizzard,
-- from us, from anywhere) re-snaps to our chosen size. Guarded by size == fontSize so
-- our own corrective call doesn't recurse into the hook.
local hookedTimeTexts = setmetatable({}, { __mode = "k" })

local function InstallDurationFontHook(text)
	if not text or not text.SetFont or hookedTimeTexts[text] then return end
	-- CONFIRMED in-game: this FontString (part of Blizzard's secure
	-- CustomAuraContainerTemplate) can be a FORBIDDEN object, not just carry secret
	-- VALUES - a stricter protection where even a read-only method call throws
	-- ("Attempt to access forbidden object from code tainted by an AddOn"). Never
	-- touch it - not even to install the hook - without checking IsForbidden() first.
	if text.IsForbidden and text:IsForbidden() then return end
	hookedTimeTexts[text] = true

	pcall(hooksecurefunc, text, "SetFont", function(self, font, size, flags)
		if self.IsForbidden and self:IsForbidden() then return end
		local db = GetDB()
		local fontSize = db and db.durationFontSize
		if not fontSize or fontSize == 0 or not font or size == fontSize then return end
		self:SetFont(font, fontSize, flags)
	end)
end

local function OverrideDurationFont(button)
	-- The BUTTON itself (not just its child textFrame.time FontString, the only
	-- forbidden-object case previously seen here) can become a forbidden object too
	-- - confirmed in-game via /vtdebuffs throwing "Attempt to access forbidden
	-- object" on button:IsShown()/button.texture:GetTexture(), tainted by this
	-- addon. Guard the button before touching anything on it, not just its text.
	if button and button.IsForbidden and button:IsForbidden() then return end
	local text = button and button.textFrame and button.textFrame.time
	if not text or not text.GetFont then return end
	if text.IsForbidden and text:IsForbidden() then return end

	InstallDurationFontHook(text)

	local db = GetDB()
	local fontSize = db and db.durationFontSize
	if not fontSize or fontSize == 0 then return end

	local ok, font, _, flags = pcall(text.GetFont, text)
	if ok and font then text:SetFont(font, fontSize, flags) end
end

local function ApplyDurationFontToAll()
	local debuffs = GetPlayerDebuffs()
	if not debuffs or not debuffs.buttons then return end

	for button in next, debuffs.buttons do
		OverrideDurationFont(button)
	end
end

-- E:Auras_UpdateButton is the shared per-button update function for every Retail
-- AuraContainer (unit frames, nameplates, top auras) - filter on container identity
-- so we only ever touch the detached player Debuffs container. Hooked once on the
-- shared engine function rather than per-frame, since the container instance can be
-- rebuilt (e.g. on profile change) while E persists for the addon's lifetime.
local auraUpdateHooked = false

-- All three Auras_UpdateButton hooks below pcall-wrap their body: this function runs
-- inside Blizzard's own update cycle (Configure_Auras -> Auras_UpdateButtons), and an
-- uncaught error here doesn't just fail quietly - it was confirmed in-game to poison
-- the REST of that update cycle with ElvUI_ValuTools taint, breaking unrelated
-- Blizzard code (Blizzard_MawBuffs, ObjectiveTracker) later in the same tick.
local function HookPostUpdate()
	if auraUpdateHooked then return end
	auraUpdateHooked = true

	hooksecurefunc(E, "Auras_UpdateButton", function(_, container, button)
		if container ~= GetPlayerDebuffs() then return end
		local ok, err = pcall(function()
			local db = GetDB()
			if db and db.enable then OverrideDurationFont(button) end
		end)
		if not ok then E:Print("|cffff0000VT DetachedDebuffs (duration font):|r " .. tostring(err)) end
	end)
end

----------------------------------------------------------------
-- Icon spacing (horizontal/vertical). ElvUI's Retail AuraContainer takes THREE
-- independent spacing axes (elementSpacing = within a row, lineSpacing = between
-- rows, groupSpacing = between aura GROUPS - see ElvUI's Containers.lua
-- E:Auras_GetSpacing / E:Auras_UpdateLayout), but ElvUI's own options UI only
-- ever feeds it ONE combined value: UnitFrames > Player > Debuffs > Spacing sets
-- auras.spacing (Elements/Auras.lua Configure_Auras), and elementSpacing/
-- lineSpacing/groupSpacing all fall back to that single number when unset. Since
-- the 12.1 AuraContainer rewrite, that single value can look visibly uneven
-- between axes. Set our own values directly on the container object - the SAME
-- mechanism ElvUI's own Configure_Auras uses to feed it settings.spacing - to
-- override independently. 0 in our own UI means "defer to ElvUI's Spacing
-- setting", which must map to Lua nil, not literal 0: ElvUI's fallback is
-- `container.elementSpacing or container.spacing`, and 0 is truthy in Lua, so a
-- literal 0 here would zero out spacing instead of falling through.
--
-- groupSpacing is easy to miss: UF:GroupFilters (Elements/Auras.lua) splits a
-- single Debuffs container into MULTIPLE internal aura groups whenever any
-- priority filter is enabled under Unitframes > Player > Debuffs > Filters
-- (Dispellable, Important, Big Defensive, Crowd Control, etc. each get their own
-- group.KEY entry) - e.g. one group for dispellable debuffs, another for the
-- rest. The boundary between two groups uses groupSpacing, not elementSpacing.
-- Confirmed as the cause of a reported "first gap is bigger than the rest, and
-- inconsistently so" bug: leaving groupSpacing unset meant that ONE boundary
-- silently fell back to ElvUI's own combined spacing while every other gap used
-- our override, and WHICH icon the boundary landed after shifted depending on how
-- many debuffs were currently in the priority group - explaining why it wasn't a
-- fixed, always-reproducible offset.
--
-- UNRESOLVED: setting groupSpacing to match elementSpacing did NOT fully fix it
-- (user-confirmed the gap is still inconsistent even with element=group=4.4).
-- container:AddAuraGroup / :SetAuraGroupLayout are opaque Blizzard-native widget
-- methods with no further Lua source to inspect, and per-button geometry
-- (GetLeft/GetTop) is ALSO secret on this container (confirmed via /vtdebuffs -
-- "0 with plain geometry"), so the exact native behavior can't be read or measured
-- directly. Current hypothesis being tested: groupSpacing may be ADDITIVE on top
-- of elementSpacing at a group boundary rather than a replacement for it, meaning
-- element=group=4.4 could yield an 8.8px boundary gap instead of 4.4px. Trying
-- groupSpacing=0 (pure elementSpacing at the boundary, no extra add-on) instead of
-- matching elementSpacing. NOT yet confirmed - revert this comment once verified
-- either way.
----------------------------------------------------------------
local function ApplyIconSpacing()
	local debuffs = GetPlayerDebuffs()
	if not debuffs then return end
	local db = GetDB()
	local h = db and db.horizontalSpacing
	local v = db and db.verticalSpacing
	debuffs.elementSpacing = (h and h > 0) and h or nil
	debuffs.lineSpacing = (v and v > 0) and v or nil
	debuffs.groupSpacing = (h and h > 0) and 0 or nil
end

----------------------------------------------------------------
-- Click-through (ElvUI's own regression: UF:Configure_Auras only maps
-- settings.clickThrough -> auras.noMouse on the non-Retail branch; the Retail
-- AuraContainer branch never sets it, so ElvUI's "Click Through" toggle under
-- Unitframes > Player > Debuffs silently does nothing on Retail. Enforce it here.)
----------------------------------------------------------------
local clickThroughHooked = false

local function HookClickThrough()
	if clickThroughHooked then return end
	clickThroughHooked = true

	hooksecurefunc(E, "Auras_UpdateButton", function(_, container, button)
		if container ~= GetPlayerDebuffs() then return end
		local ok, err = pcall(function()
			if not button or not button.SetMouseMotionEnabled then return end
			if button.IsForbidden and button:IsForbidden() then return end

			local settings = E.db.unitframe and E.db.unitframe.units and E.db.unitframe.units.player
			local clickThrough = settings and settings.debuffs and settings.debuffs.clickThrough
			button:SetMouseMotionEnabled(not clickThrough)
		end)
		if not ok then E:Print("|cffff0000VT DetachedDebuffs (click-through):|r " .. tostring(err)) end
	end)
end

----------------------------------------------------------------
-- Update (called on PLAYER_ENTERING_WORLD and option changes)
----------------------------------------------------------------
local function Update()
	if not anchorFrame then return end

	-- TEMP DIAGNOSTIC (2026-08-15): HookClickThrough()/ApplyIconSpacing() used to run
	-- unconditionally here, regardless of the "Detach from Frame" toggle below - which
	-- meant disabling that toggle could NOT be used to test "is anything in this
	-- module causing the confirmed GetAuraDuration taint cascade", since these two
	-- would still be active either way. Gate everything behind db.enable for this
	-- round so a clean off/reload test actually isolates the whole module. Revert
	-- this gating back to unconditional once the actual cause is found and confirmed
	-- to be (or not be) in this file - HookClickThrough in particular predates this
	-- session and arguably should stay unconditional once cleared.
	local db = GetDB()
	if db and db.enable then
		HookClickThrough()
		-- Just sets container.elementSpacing/lineSpacing/groupSpacing - does NOT force a
		-- Configure_Auras rebuild here. An earlier version called RestoreAttach()
		-- (Configure_Auras) unconditionally right after this, on the theory that it was
		-- needed to make the spacing fields take effect at login - that broke debuff
		-- visibility entirely (confirmed by user report: active debuffs stopped
		-- rendering in the detached display). Root cause not yet isolated; reverted
		-- rather than guess again. The option sliders' own set handlers already call
		-- RestoreAttach() directly for immediate effect, and ElvUI's own natural
		-- Configure_Auras calls (profile load, any other Debuffs setting change) will
		-- pick up these persisted fields too - the only loss is spacing not applying
		-- from a cold login until something else triggers a rebuild.
		ApplyIconSpacing()

		HookDebuffs()
		HookPostUpdate()
		SyncAnchorSize()
		ApplyDetach()
		ApplyDurationFontToAll()
		anchorFrame:Show()
	else
		anchorFrame:Hide()
		RestoreAttach()
	end
end

----------------------------------------------------------------
-- Register with ValuTools
----------------------------------------------------------------
VT:RegisterSubModule({
	init = function()
		anchorFrame = CreateFrame("Frame", "ElvUI_VT_DetachedDebuffsAnchor", E.UIParent)
		anchorFrame:SetSize(200, 36)
		anchorFrame:SetPoint("CENTER", E.UIParent, "CENTER", 0, -200)

		E:CreateMover(anchorFrame, "VTDetachedDebuffsMover", "ValuTools: Detached Debuffs", nil, nil, nil, "ALL,GENERAL,VALUTOOLS")
	end,

	update = Update,

	options = function(args)
		args.detachedDebuffs = {
			order = 1,
			type = "group",
			name = "Player Debuffs",
			args = {
				header = {
					order = 0,
					type = "header",
					name = "Detached Player Debuffs",
				},
				desc = {
					order = 1,
					type = "description",
					name = "Detach the player frame debuffs so you can position them anywhere with /moveui.\n"
						.. "All debuff filtering is still handled by ElvUI's player frame aura settings.\n",
				},
				enable = {
					order = 2,
					type = "toggle",
					name = "Detach from Frame",
					desc = "Detach debuffs from the player unit frame so you can reposition them independently.",
					get = function() return E.db.ValuTools.detachedDebuffs.enable end,
					set = function(_, v)
						E.db.ValuTools.detachedDebuffs.enable = v
						Update()
					end,
				},
				anchorPoint = {
					order = 3,
					type = "select",
					name = "Anchor Point",
					desc = "Which point of the debuff block is pinned to the mover frame.\n"
						.. "Match this to your ElvUI growth direction: TOPLEFT for right-then-down, "
						.. "BOTTOMLEFT for right-then-up. CENTER/TOP/LEFT etc. enable natural centering.",
					values = {
						TOPLEFT = "Top Left",
						TOP = "Top",
						TOPRIGHT = "Top Right",
						LEFT = "Left",
						CENTER = "Center",
						RIGHT = "Right",
						BOTTOMLEFT = "Bottom Left",
						BOTTOM = "Bottom",
						BOTTOMRIGHT = "Bottom Right",
					},
					disabled = function() return not E.db.ValuTools.detachedDebuffs.enable end,
					get = function() return E.db.ValuTools.detachedDebuffs.anchorPoint or "TOPLEFT" end,
					set = function(_, v)
						E.db.ValuTools.detachedDebuffs.anchorPoint = v
						Update()
					end,
				},
				durationFontSize = {
					order = 4,
					type = "range",
					name = "Duration Text Size",
					desc = "Override the cooldown/duration text size on detached debuffs only. Set to 0 to use ElvUI's default.",
					min = 0,
					max = 32,
					step = 0.1,
					disabled = function() return not E.db.ValuTools.detachedDebuffs.enable end,
					get = function() return E.db.ValuTools.detachedDebuffs.durationFontSize end,
					set = function(_, v)
						E.db.ValuTools.detachedDebuffs.durationFontSize = v
						ApplyDurationFontToAll()
					end,
				},
				spacingHeader = { order = 9, type = "header", name = "Icon Spacing" },
				spacingDesc = {
					order = 9.5,
					type = "description",
					name = "ElvUI's own Spacing setting (Unitframes > Player > Debuffs) feeds a single "
						.. "combined value to both axes, which can look visibly uneven between rows and "
						.. "columns. Override each axis independently here. Set to 0 to defer to ElvUI's "
						.. "own Spacing setting for that axis.\n",
				},
				horizontalSpacing = {
					order = 10,
					type = "range",
					name = "Horizontal Spacing",
					desc = "Gap between icons within the same row. Set to 0 to use ElvUI's own Spacing setting.",
					min = 0,
					max = 20,
					step = 0.1,
					get = function() return E.db.ValuTools.detachedDebuffs.horizontalSpacing end,
					set = function(_, v)
						E.db.ValuTools.detachedDebuffs.horizontalSpacing = v
						ApplyIconSpacing()
						RestoreAttachDebounced()
					end,
				},
				verticalSpacing = {
					order = 11,
					type = "range",
					name = "Vertical Spacing",
					desc = "Gap between icon rows. Set to 0 to use ElvUI's own Spacing setting.",
					min = 0,
					max = 20,
					step = 0.1,
					get = function() return E.db.ValuTools.detachedDebuffs.verticalSpacing end,
					set = function(_, v)
						E.db.ValuTools.detachedDebuffs.verticalSpacing = v
						ApplyIconSpacing()
						RestoreAttachDebounced()
					end,
				},
			},
		}
	end,
})
