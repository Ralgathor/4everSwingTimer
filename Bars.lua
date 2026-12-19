-- 4everSwingTimer — Bars: bar frames, library callback wiring, visual states.
--
-- Rendering contract: every swing state comes from LibClassicSwingTimerAPI
-- events; the update loop only computes (expirationTime - now) against the
-- event-provided speed. The library owns the model; the bars mirror it.

local Addon = FourEverSwingTimer

local format = format
local GetTime = GetTime
local GetInventoryItemID = GetInventoryItemID
-- Mainline 12.x removed the GetItemInfo global (same namespace migration as
-- GetSpellCooldown -> C_Spell on this client); use C_Item.GetItemInfo when
-- present. The library does the same for the cooldown global.
local GetItemInfo = (C_Item and C_Item.GetItemInfo) or GetItemInfo
local IsCurrentSpell = C_Spell and C_Spell.IsCurrentSpell
local GetCVar = GetCVar
local BASE_FONT = STANDARD_TEXT_FONT or "Fonts\\FRIZQT__.TTF"
-- Off-hand weapon check, two layers: the localized item-class name when
-- GetItemClassInfo exists, plus the locale-independent numeric item classID
-- (Weapon = 2) from GetItemInfo's extended returns as a fallback.
local WEAPON_CLASS = (GetItemClassInfo and Enum and Enum.ItemClass and GetItemClassInfo(Enum.ItemClass.Weapon)) or "Weapon"
local WEAPON_CLASS_ID = (Enum and Enum.ItemClass and Enum.ItemClass.Weapon) or 2

local HAND_ORDER = { "mainhand", "offhand", "ranged" }
local INVENTORY_SLOT = { mainhand = 16, offhand = 17, ranged = 18 }
local HAND_LABEL = {
	mainhand = SWING_TIMER_MAIN_HAND or "Main Hand",
	offhand = SWING_TIMER_OFF_HAND or "Off Hand",
	ranged = SWING_TIMER_RANGED or "Ranged",
}
-- The client's own native swing timer uses this atlas set; the "native" skin
-- reuses it for zero shipping cost and instant familiarity.
local FILL_ATLAS = {
	mainhand = "ui-swingtimerbar-filling-mainhand",
	offhand = "ui-swingtimerbar-filling-offhand",
	ranged = "ui-swingtimerbar-filling-ranged",
}
local BACKGROUND_ATLAS = "ui-swingtimerbar-background"
local BORDER_ATLAS = "ui-swingtimerbar-frame"
local PIP_ATLAS = "ui-swingtimerbar-pip"
local LABEL_SHADOW_ATLAS = "ui-swingtimerbar-textshadow-left"
local FLAT_TEXTURE = "Interface\\TargetingFrame\\UI-StatusBar"
-- Flat style palettes: curated trios only, no free color pickers. In the
-- flat style the effects REPLACE the bar color wholesale, so a base near an
-- effect color makes that effect invisible (the original gold main hand
-- swallowed the queued yellow; crimson swallowed the interrupt red). Every
-- palette is chosen for distance from the effect colors - yellow (queued),
-- red (interrupt), amber (delay), teal (haste) - so the constraint is
-- satisfied by construction rather than left to the user.
local FLAT_PALETTES = {
	silver = {
		label = "Silver, Blue, Violet",
		colors = {
			mainhand = { 0.92, 0.92, 0.95 },
			offhand = { 0.36, 0.60, 1.00 },
			ranged = { 0.70, 0.40, 0.90 },
		},
	},
	steel = {
		label = "Steel, Sky, Indigo",
		colors = {
			mainhand = { 0.80, 0.85, 0.90 },
			offhand = { 0.45, 0.75, 1.00 },
			ranged = { 0.45, 0.45, 0.85 },
		},
	},
	graphite = {
		label = "Graphite (shades of gray)",
		colors = {
			mainhand = { 0.95, 0.95, 0.95 },
			offhand = { 0.70, 0.70, 0.70 },
			ranged = { 0.45, 0.45, 0.45 },
		},
	},
	rose = {
		label = "Rose, Ocean, Plum",
		colors = {
			mainhand = { 0.98, 0.55, 0.70 },
			offhand = { 0.30, 0.65, 0.95 },
			ranged = { 0.55, 0.35, 0.75 },
		},
	},
}
local FLAT_PALETTE_ORDER = { "silver", "steel", "graphite", "rose" }
local FLAT_PALETTE_DEFAULT = "silver"
Addon.FLAT_PALETTES = FLAT_PALETTES
Addon.FLAT_PALETTE_ORDER = FLAT_PALETTE_ORDER
Addon.FLAT_PALETTE_DEFAULT = FLAT_PALETTE_DEFAULT

local function FlatColor(hand)
	local palette = FLAT_PALETTES[Addon.db.flatPalette] or FLAT_PALETTES[FLAT_PALETTE_DEFAULT]
	local color = palette.colors[hand]
	return color[1], color[2], color[3]
end
local LIB_EVENTS = {
	"UNIT_SWING_TIMER_INFO_INITIALIZED",
	"UNIT_SWING_TIMER_START",
	"UNIT_SWING_TIMER_UPDATE",
	"UNIT_SWING_TIMER_CLIPPED",
	"UNIT_SWING_TIMER_PAUSED",
	"UNIT_SWING_TIMER_STOP",
	"UNIT_SWING_TIMER_DELTA",
}
-- Exported for Core.lua's event trace, which records all seven callbacks.
Addon.LIB_EVENTS = LIB_EVENTS
local TEST_SPEED = 2.0
-- Interrupt feedback, modeled on the 12.x casting bar's interrupted treatment
-- (InterruptShakeAnim + InterruptGlow): a clipped swing tints red and shakes;
-- a movement-delayed ranged swing tints amber. The tint holds full for
-- TINT_HOLD seconds, then fades back to the skin's normal fill over TINT_FADE
-- seconds; the shake is a decaying ~0.7 s sway (Blizzard's exact recipe was
-- tested in play and read as too subtle on a peripheral bar), gated on the
-- ShakeStrengthUI CVar.
local CLIP_TINT = { 1.0, 0.25, 0.20 }
local DELAY_TINT = { 1.0, 0.60, 0.10 }
local DELAY_GLOW_ALPHA = 0.5
local DELAY_GLOW_TIME = 0.5
-- Movement-delay retriggers: a stuttering Auto Shot can reschedule several
-- times within a second, and every UPDATE is a genuine reschedule - but the
-- burst must not refire while the previous one is still running: Stop/Play
-- mid-flight snaps the recoil back to rest and teleports the streak to its
-- launch point. One burst per window; the window outlasts every animation
-- in the treatment, so a permitted retrigger always starts from rest.
local DELAY_RETRIGGER_WINDOW = 0.5
-- The movement-reschedule recast window: the library measured real recasts
-- at 0.43-0.56 s, and the bounds are padded. Only SwingStart's ranged UPDATE
-- fallback reads it - the reason argument classifies first, and this window
-- exists to guess the reschedule signature on library builds without it.
local RESCHEDULE_MIN = 0.3
local RESCHEDULE_MAX = 0.7
local TINT_HOLD = 0.45
local TINT_FADE = 0.30
local TINT_STEPS = 8
local SHAKE_STEP = 0.04
-- Parry-haste feedback: the bar pops (scales up briefly) with a teal glow
-- overlay and fill tint. With the library's parry fix (ApplyParryHaste) the
-- stack fires in real time off the mid-swing melee UPDATE; on library builds
-- without it, the fallback infers the haste from an early landing - a STOP is
-- followed by its START within one library call, so the stop cannot be
-- classified until a short grace period shows whether a START follows and with
-- which weapon speed. The glow is a separate overlay because the vertex tint
-- modulates the native atlas fill's own colors - teal over amber reads muddy
-- - while a plain overlay shows the intended color regardless of skin.
-- The haste color is TEAL, not green: green reads as health in peripheral
-- vision (heal text, health bars, absorbs) before the shape resolves, and
-- the blue channel is what keeps the flash distinct from it; teal also
-- keeps distance from the warm effect colors (red, amber, yellow) and from
-- the curated palettes' blues on the off-hand and ranged bars where haste
-- fires, biasing turquoise so the hue jump off those blues still reads.
local HASTE_TINT = { 0.10, 0.95, 0.65 }
local HASTE_GLOW = { 0.05, 0.90, 0.55 }
local HASTE_GLOW_ALPHA = 0.5
local HASTE_GLOW_TIME = 0.5
local BURST_SCALE = 1.06
local BURST_OUT = 0.06
local BURST_BACK = 0.20
local STREAK_TIME = 0.25
local STOP_GRACE = 0.10
-- A swing stopping with less than this remaining is a natural completion,
-- not an early landing: the engine's PLAYER_SWING and the library's own
-- expiration timer race by up to a frame at every swing, and that jitter
-- must not read as parry haste. Genuine parry haste lands the swing at
-- least ~40% of the weapon speed early (floored at 20% remaining), far
-- above this threshold.
local EARLY_LANDING_EPSILON = 0.2
-- A swing whose expiration has been in the past for longer than this with
-- no STOP is landed, not in flight. Library builds before v2.2.0-beta4
-- seeded an active swing at login whose landing the engine could never
-- complete (auto-attack does not survive a /reload), so no
-- UNIT_SWING_TIMER_STOP ever fired and the bar sat active at 0.0 with the
-- tick parked at the fill's edge until the next real swing; beta4 parks
-- the seed, and this convergence remains the defense for any swing that
-- ends without a STOP on any path or client. The grace outlasts the ranged
-- movement retry - the engine re-attempts a moving Auto Shot ~0.5 s after
-- the original expiry and the library's UPDATE then re-anchors the
-- completed-but-active bar, firing the amber delay burst - and the
-- engine-vs-timer race at a natural landing, whose STOP parks the bar
-- long before the grace elapses.
local STALE_LANDING_GRACE = 1.0
-- Queued next-melee highlight: while a next-melee ability is queued, the
-- main-hand fill takes the queue color and the pip - the tick riding the
-- fill edge - gets an additive glow, matching the casting bar's lit fill and
-- spark treatment. C_Spell.IsCurrentSpell probe-verified on the beta: plain
-- booleans, true with Heroic Strike queued. The fill swaps to the plain
-- texture while queued because a vertex tint would modulate the native atlas
-- fill's own colors.
-- Every rank is listed: IsCurrentSpell matches the exact rank's ID only - a
-- base ID does not answer for a higher rank queued. Mirrors the library's
-- next_melee_spells (v2.3.0).
local QUEUED_SPELLS = {
	78, 284, 285, 1608, 11564, 11565, 11566, 11567, 25286, -- Heroic Strike 1-9
	845, 7369, 11608, 11609, 20569, -- Cleave 1-5
	2973, 14260, 14261, 14262, 14263, 14264, 14265, 14266, -- Raptor Strike 1-8
	6807, 6808, 6809, 8972, 9745, 9880, 9881, -- Maul 1-7
}
-- The cast bar's own assets (verified in Blizzard_UIPanels_Game on the
-- forever branch): the fill gradient is baked into the ui-castingbar-filling-
-- standard atlas, the tick is ui-castingbar-pip, and the glow behind the tick
-- is cast_standard_pipglow in ADD blend - a streak anchored to the pip's left.
-- The queued fill keeps the swing bar's own art and takes the cast bar's
-- classic yellow as a vertex tint (the cast bar's fill atlas swap was tested
-- in play and rejected - the swing bar should keep its identity).
local QUEUED_TINT = { 1.00, 0.82, 0.20 }
local CASTBAR_PIP_RED_ATLAS = "ui-castingbar-pip-red"
local CASTBAR_INTERRUPT_GLOW_ATLAS = "cast_interrupt_outerglow"
local CASTBAR_PIP_GLOW_ATLAS = "cast_standard_pipglow"
-- The statusbar is inset within the bar frame (5px sides, 4px top/bottom):
-- the cast art scales to the STATUSBAR's height, not the frame's.
local STATUS_INSET_X = 5
local STATUS_INSET_Y = 4
-- Tick art sizing: automatic, proportional to the statusbar with a slight
-- overhang (1.1x), calibrated against the in-play choices made at both
-- extremes of the height range (10px at the default bar, 36px at the
-- maximum - both equal to their statusbar height x ~1.1). No manual setting:
-- the tick follows the bar, with a floor so tiny bars still show one. One
-- tick identity everywhere: the swing bar's own pip atlas, height-scaled via
-- its own aspect.
local TICK_STATUSBAR_RATIO = 1.1

-- Shared tick height across all tick variants.
local function TickHeight(hand)
	return math.max((Addon.db.hands[hand].height - STATUS_INSET_Y * 2) * TICK_STATUSBAR_RATIO, 8)
end

-- The glow uses the cast bar's own proportions, scaled to the fill: 12px on
-- a 13px bar (~92% of the fill height - full height read too tall, 85% left
-- the glow shorter than the tick's overhang) and 37 wide on the same bar.
local CASTBAR_GLOW_WIDTH_RATIO = 37 / 13
local CASTBAR_GLOW_HEIGHT_RATIO = 12 / 13

local function GlowSize(hand)
	local fillHeight = Addon.db.hands[hand].height - STATUS_INSET_Y * 2
	return math.max(fillHeight * CASTBAR_GLOW_WIDTH_RATIO, 8),
		math.max(fillHeight * CASTBAR_GLOW_HEIGHT_RATIO, 4)
end

-- The pip at the automatic tick height, aspect preserved. Without an
-- atlas argument this is the swing bar's own pip; the interrupt treatment
-- passes the cast bar's red pip.
local function ApplyPipSize(bar, atlas)
	bar.pip:SetAtlas(atlas or PIP_ATLAS, true)
	local nativeW, nativeH = bar.pip:GetSize()
	local tickHeight = TickHeight(bar.hand)
	if nativeH and nativeH > 0 then
		bar.pip:SetSize(tickHeight * (nativeW / nativeH), tickHeight)
	end
end

-- Fires a contained streak flight across the fill: rightward flights use the
-- plain streak, leftward flights the mirrored one, and in both directions
-- the head launches at the fill's leading edge and travels to the far end.
-- The launch shifts inside when the fill edge is too close to the near end
-- for the tail to fit, so the whole flight stays inside the bar.
local function FireStreak(bar, streak, shot, group, reverse)
	if group:IsPlaying() then
		-- A flight is already running: restarting would snap it back to its
		-- launch point mid-air. Let it finish; the tint still carries the
		-- new event.
		return
	end
	local statusWidth = bar.status:GetWidth()
	local fillHeight = Addon.db.hands[bar.hand].height - STATUS_INSET_Y * 2
	local edge = bar.status:GetValue() * statusWidth
	local streakWidth = math.min(math.max(statusWidth * 0.3, 40), statusWidth)
	streak:SetSize(streakWidth, math.max(fillHeight * CASTBAR_GLOW_HEIGHT_RATIO, 4))
	if reverse then
		-- The head is the LEFT edge: launch at the fill edge unless the tail
		-- would pass the right end - then from just inside it.
		local start = math.min(edge, statusWidth - streakWidth)
		streak:SetPoint("LEFT", bar.status, "LEFT", start, 0)
		shot:SetOffset(-start, 0)
	else
		-- The head is the RIGHT edge: launch at the fill edge unless the tail
		-- would pass the left end - then from just inside it.
		local start = math.max(edge, streakWidth)
		streak:SetPoint("RIGHT", bar.status, "LEFT", start, 0)
		shot:SetOffset(statusWidth - start, 0)
	end
	group:Stop()
	streak:Show()
	group:Play()
end

-- "Forward" is the direction the fill's leading edge travels as the swing
-- progresses - rightward in fill mode, leftward in drain mode. Haste pulls
-- the landing forward, delay pushes it back, so each effect's burst inverts
-- when the fill mode inverts.
local function ForwardIsLeft()
	return Addon.db.fill ~= "fill"
end

-- The burst core shared by haste and delay: the directional bar stretch plus
-- the streak flight, in the effect's color. Leftward flights use the
-- mirrored streak, rightward flights the plain one; both streak textures
-- are desaturated, so the vertex color set here fully controls their tint.
-- The stretch is mode-anchored, not travel-anchored: the haste pop lunges
-- OUT from the fill's trailing edge, thrusting the leading edge forward,
-- and the delay anti-burst flinches IN from that same trailing anchor -
-- same anchor, scale inverted - while the streak still flies against the
-- fill's direction of travel.
local function FireBurst(bar, color, leftward, anti)
	local stretch, streak, shot, group
	if leftward then
		streak, shot, group = bar.delayStreak, bar.delayStreakShot, bar.delayStreakFX
	else
		streak, shot, group = bar.streak, bar.streakShot, bar.streakFX
	end
	if anti then
		stretch = ForwardIsLeft() and bar.recoilIn or bar.popIn
	else
		stretch = leftward and bar.recoil or bar.pop
	end
	if stretch and not stretch:IsPlaying() then
		stretch:Play()
	end
	if streak and group then
		streak:SetVertexColor(color[1], color[2], color[3])
		FireStreak(bar, streak, shot, group, leftward)
	end
end

local QUEUE_POLL = 0.20

local Bars = {}
Addon.Bars = Bars

Addon.HAND_ORDER = HAND_ORDER
-- Exported for the Edit Mode handles and panel title (the client's own names).
Addon.HAND_LABEL = HAND_LABEL

-- ---------------------------------------------------------------------------
-- Frames
-- ---------------------------------------------------------------------------

-- Each hand's bar is its own top-level frame, as in the native UI: placement
-- (drag, snap, per-Edit-Mode-layout positions, the click-opened settings
-- panel) lives in EditMode.lua, which makes the bars movable and clamped.
-- Outside Edit Mode the bars are click-through. The update loop runs off a
-- driver frame that is always shown.
local driver = CreateFrame("Frame")

-- Interrupted-cast shake: alternating horizontal translation keyframes with
-- decaying amplitude (~0.7 s). Blizzard's exact InterruptShakeAnim was tested
-- in play (1-2 px jitter, ~0.3 s) and read as too subtle on a swing bar that
-- lives in peripheral vision. Defined before CreateBar, which calls it - Lua
-- locals are lexically scoped.
local function CreateShakeAnimation(bar)
	local group = bar:CreateAnimationGroup()
	-- Decaying amplitude: strongest jolt first, easing to rest, ~0.7 s total.
	local offsets = { -6, 6, -5, 5, -4, 4, -3, 3, -2, 2, -1.5, 1.5, -1, 1, -0.5, 0.5, 0 }
	for i = 1, #offsets do
		local anim = group:CreateAnimation("Translation")
		anim:SetOffset(offsets[i], 0)
		anim:SetDuration(SHAKE_STEP)
		anim:SetOrder(i)
	end
	return group
end

-- Burst feedback, mirrored by direction: an X-only Scale whose origin sits
-- on the bar edge OPPOSITE the travel, so the bar extends only toward its
-- motion. Haste ("LEFT") lunges rightward - a speed burst in the direction
-- of swing progress. The attack uses OUT smoothing (instant velocity,
-- decelerating in) and settles with IN_OUT, so the burst reads snappy
-- without a hard stop. The shrink variant is the ANTI-burst: the same
-- anchor with the scale inverted, so the bar flinches IN - its leading edge
-- yanked back toward the anchor - the exact inverse of the pop; the delay
-- treatment uses it to read as time pulled back instead of a lunge.
local function CreatePopAnimation(bar, origin, shrink)
	local group = bar:CreateAnimationGroup()
	local lunge = group:CreateAnimation("Scale")
	lunge:SetScale(shrink and (1 / BURST_SCALE) or BURST_SCALE, 1)
	lunge:SetOrigin(origin, 0, 0)
	lunge:SetDuration(BURST_OUT)
	lunge:SetSmoothing("OUT")
	lunge:SetOrder(1)
	local settle = group:CreateAnimation("Scale")
	settle:SetScale(shrink and BURST_SCALE or (1 / BURST_SCALE), 1)
	settle:SetOrigin(origin, 0, 0)
	settle:SetDuration(BURST_BACK)
	settle:SetSmoothing("IN_OUT")
	settle:SetOrder(2)
	return group
end

-- The cast bar's interrupt outer glow as a reusable halo: the
-- cast_interrupt_outerglow atlas in ADD blend, atlas-sized at half scale
-- (useAtlasSize + scale 0.5 in CastingBarFrame.xml, fixed size regardless of
-- bar size), centered on the bar; flashed to fromAlpha and faded to zero over
-- fadeDuration, hidden when the fade finishes. BACKGROUND draw layer on the
-- bar frame, sublevel -1 - below the skin's bg and border regions (default
-- sublevel 0) like the native InterruptGlow, which CastingBarFrameBaseTemplate
-- puts in BACKGROUND textureSubLevel 1, under its own Background (sublevel
-- 2): the halo fringes outside the bar's silhouette instead of washing over
-- the fill, text or border.
local function CreateCenterGlow(bar, fromAlpha, fadeDuration)
	local glow = bar:CreateTexture(nil, "BACKGROUND")
	glow:SetDrawLayer("BACKGROUND", -1)
	glow:SetAtlas(CASTBAR_INTERRUPT_GLOW_ATLAS, true)
	local width, height = glow:GetSize()
	glow:SetSize(width * 0.5, height * 0.5)
	glow:SetPoint("CENTER", bar.status, "CENTER", 0, 0)
	glow:SetBlendMode("ADD")
	glow:SetAlpha(0)
	glow:Hide()
	local fade = glow:CreateAnimationGroup()
	local anim = fade:CreateAnimation("Alpha")
	anim:SetFromAlpha(fromAlpha)
	anim:SetToAlpha(0)
	anim:SetDuration(fadeDuration)
	fade:SetScript("OnFinished", function()
		glow:Hide()
	end)
	return glow, fade
end

-- The flight streak shared by the haste and delay bursts: the cast bar's
-- pip-glow streak (cast_standard_pipglow), desaturated so the play-time
-- vertex color fully controls the tint, with the OUT-eased translation and
-- the fade on one animation group. MIRRORED horizontally for the leftward
-- flight, so the bright end leads either direction. Returns the texture,
-- its group and the translation anim; FireStreak sets anchor, size and
-- travel at play time.
local function CreateStreak(bar, mirrored)
	local streak = bar.status:CreateTexture(nil, "OVERLAY")
	streak:SetAtlas(CASTBAR_PIP_GLOW_ATLAS, true)
	if mirrored then
		local ulx, uly, llx, lly, urx, ury, lrx, lry = streak:GetTexCoord()
		if lrx then
			-- Eight-value texcoords (atlas textures): UL<->UR, LL<->LR.
			streak:SetTexCoord(urx, ury, lrx, lry, ulx, uly, llx, lly)
		else
			-- Four-value form: ULx,ULy and LRx,LRy swap.
			streak:SetTexCoord(llx, lly, ulx, uly)
		end
	end
	streak:SetDesaturated(true)
	streak:SetBlendMode("ADD")
	streak:Hide()
	local group = streak:CreateAnimationGroup()
	local shot = group:CreateAnimation("Translation")
	shot:SetDuration(STREAK_TIME)
	shot:SetSmoothing("OUT")
	shot:SetOrder(1)
	local fade = group:CreateAnimation("Alpha")
	fade:SetFromAlpha(0.9)
	fade:SetToAlpha(0)
	fade:SetDuration(STREAK_TIME)
	fade:SetOrder(1)
	group:SetScript("OnFinished", function()
		streak:Hide()
	end)
	return streak, group, shot
end

local function CreateBar(hand)
	local bar = CreateFrame("Frame", "FourEverSwingTimerBar" .. hand, UIParent)
	bar:SetFrameStrata("LOW")
	bar:SetClampedToScreen(true)
	bar:SetMovable(true)
	bar.hand = hand

	bar.bg = bar:CreateTexture(nil, "BACKGROUND")
	bar.bg:SetAllPoints(bar)
	bar.border = bar:CreateTexture(nil, "BACKGROUND")
	bar.border:SetAllPoints(bar)

	bar.status = CreateFrame("StatusBar", nil, bar)
	bar.status:SetPoint("TOPLEFT", bar, "TOPLEFT", STATUS_INSET_X, -STATUS_INSET_Y)
	bar.status:SetPoint("BOTTOMRIGHT", bar, "BOTTOMRIGHT", -STATUS_INSET_X, STATUS_INSET_Y)
	bar.status:SetMinMaxValues(0, 1)
	bar.status:SetValue(0)
	bar.status:SetStatusBarTexture(FLAT_TEXTURE)

	bar.pip = bar.status:CreateTexture(nil, "OVERLAY")
	bar.pip:SetAtlas(PIP_ATLAS, true)
	-- Initial anchor matches UpdateTickPosition's form (a second, differently
	-- named anchor would coexist with it and conflict).
	bar.pip:SetPoint("CENTER", bar.status, "LEFT", 0, 0)

	-- Queued-state spark glow, exactly the cast bar's StandardGlow: the
	-- cast_standard_pipglow atlas in ADD blend, a streak to the left of the
	-- pip (its RIGHT edge anchors to the pip's LEFT, +2px like the XML).
	bar.queuedGlow = bar.status:CreateTexture(nil, "OVERLAY")
	bar.queuedGlow:SetAtlas(CASTBAR_PIP_GLOW_ATLAS)
	bar.queuedGlow:SetBlendMode("ADD")
	bar.queuedGlow:SetSize(37, 12)
	bar.queuedGlow:SetPoint("RIGHT", bar.pip, "LEFT", 2, 0)
	bar.queuedGlow:Hide()
	bar.glowWanted = false

	-- Text lives on the StatusBar, not the bar frame: the StatusBar is
	-- a child frame and child frames draw on top of all their parent's regions,
	-- so parented text would be hidden behind the fill texture. (The native
	-- Blizzard bar parents its labels to the StatusBar for the same reason.)
	-- The label shadow matches the native bar's TypeLabelShadow (171px wide,
	-- left-anchored, full statusbar height) and is created before the text so
	-- it draws under it.
	bar.labelShadow = bar.status:CreateTexture(nil, "OVERLAY")
	bar.labelShadow:SetAtlas(LABEL_SHADOW_ATLAS)
	bar.labelShadow:SetWidth(171)
	bar.labelShadow:SetPoint("TOPLEFT", bar.status, "TOPLEFT", 0, 0)
	bar.labelShadow:SetPoint("BOTTOMLEFT", bar.status, "BOTTOMLEFT", 0, 0)

	bar.label = bar.status:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	bar.label:SetPoint("LEFT", bar.status, "LEFT", 10, 0)
	bar.label:SetText(HAND_LABEL[hand])

	bar.delta = bar.status:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	bar.delta:SetPoint("LEFT", bar.label, "RIGHT", 8, 0)

	-- The range state word: while a range state is active it reads right
	-- AFTER the hand name - "Main Hand Too far" - anchored in the delta
	-- slot (the delta readout hides while the word shows; out of range
	-- the word outranks it). White with a black drop shadow, styled once
	-- here: it must read on the dark parked-bar background, on the amber
	-- state fill, and on any flat palette.
	bar.rangeText = bar.status:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	bar.rangeText:SetPoint("LEFT", bar.label, "RIGHT", 8, 0)
	bar.rangeText:SetTextColor(1, 1, 1)
	bar.rangeText:SetShadowColor(0, 0, 0, 1)
	bar.rangeText:SetShadowOffset(1.5, -1.5)
	bar.rangeText:Hide()

	bar.time = bar.status:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	bar.time:SetPoint("RIGHT", bar.status, "RIGHT", -10, 0)
	bar.time:SetText("0.0")

	-- The cast bar's interrupted outer glow, flashed to full and faded to
	-- zero over exactly 1.0 s (InterruptGlowAnim). BACKGROUND sublevel -1 on
	-- the bar frame, so the glow stays behind the bg, border, fill and text -
	-- the native glow never covers anything either.
	bar.interruptGlow, bar.interruptGlowFade = CreateCenterGlow(bar, 1.0, 1.0)

	-- Interrupted-cast shake: alternating horizontal translation keyframes,
	-- the same mechanism the 12.x casting bar uses (InterruptShakeAnim).
	bar.shake = CreateShakeAnimation(bar)
	-- Early-landing (parry haste) pop and outer glow. The glow reuses the
	-- cast bar's interrupt outer-glow ATLAS (no teal glow art exists in the
	-- client), DESATURATED so the teal vertex tint renders it as pure teal
	-- shades instead of multiplying with the art's red - same soft halo shape
	-- as the interrupt, properly teal.
	-- Directional burst stretches. The haste pop lunges OUT from the fill's
	-- trailing edge - LEFT-anchored in fill mode (bar.pop), RIGHT-anchored
	-- in drain (bar.recoil) - thrusting the leading edge forward. The delay
	-- anti-burst (popIn/recoilIn) keeps those same anchors with the scale
	-- inverted, so the bar flinches IN, its leading edge yanked back.
	bar.pop = CreatePopAnimation(bar, "LEFT")
	bar.recoil = CreatePopAnimation(bar, "RIGHT")
	bar.popIn = CreatePopAnimation(bar, "LEFT", true)
	bar.recoilIn = CreatePopAnimation(bar, "RIGHT", true)
	bar.hasteGlow, bar.hasteGlowFade = CreateCenterGlow(bar, HASTE_GLOW_ALPHA, HASTE_GLOW_TIME)
	bar.hasteGlow:SetDesaturated(true)
	bar.hasteGlow:SetVertexColor(HASTE_GLOW[1], HASTE_GLOW[2], HASTE_GLOW[3])
	-- The two flight streaks, one per direction: the rightward one plain
	-- (its tail trails left, the right shape for rightward motion), the
	-- leftward one mirrored so its bright end leads. FireBurst recolors and
	-- fires the matching streak for the effect and fill mode.
	bar.streak, bar.streakFX, bar.streakShot = CreateStreak(bar, false)
	bar.delayStreak, bar.delayStreakFX, bar.delayStreakShot = CreateStreak(bar, true)
	-- The delay halo, directionless like the haste halo.
	bar.delayGlow, bar.delayGlowFade = CreateCenterGlow(bar, DELAY_GLOW_ALPHA, DELAY_GLOW_TIME)
	bar.delayGlow:SetDesaturated(true)
	bar.delayGlow:SetVertexColor(DELAY_TINT[1], DELAY_TINT[2], DELAY_TINT[3])

	bar.active = false
	bar.paused = false
	bar.queued = false
	bar.speed = nil
	bar.expiration = nil
	bar:Hide()
	return bar
end

-- ---------------------------------------------------------------------------
-- Visual state
-- ---------------------------------------------------------------------------

-- A parked bar (no active swing) sits at "ready": full in fill mode,
-- empty in drain mode.
local function ParkedValue()
	return Addon.db.fill == "fill" and 1 or 0
end

local function Lerp(a, b, t)
	return a + (b - a) * t
end

-- Temporarily tints the fill, holds it full for TINT_HOLD seconds, then fades
-- back to the skin's normal color over TINT_FADE seconds in stepped lerps.
-- Works for both skins: the atlas fill of the native skin and the colored
-- plain fill of the flat skin are both tinted via the statusbar texture's
-- vertex color. A generation counter invalidates scheduled steps when a new
-- tint supersedes an unfinished one.
function Bars:SetFillTint(bar, tint)
	bar.tintGen = (bar.tintGen or 0) + 1
	local gen = bar.tintGen
	local texture = bar.status:GetStatusBarTexture()
	if texture then
		texture:SetVertexColor(tint[1], tint[2], tint[3])
	end
	C_Timer.NewTimer(TINT_HOLD, function()
		Bars:FadeFillBack(bar, tint, gen)
	end)
end

function Bars:FadeFillBack(bar, tint, gen)
	if (bar.tintGen or 0) ~= gen then
		return
	end
	local texture = bar.status:GetStatusBarTexture()
	if not texture then
		return
	end
	local targetR, targetG, targetB = self:GetBaseFillColor(bar)
	local stepDuration = TINT_FADE / TINT_STEPS
	for step = 1, TINT_STEPS do
		C_Timer.NewTimer(step * stepDuration, function()
			if (bar.tintGen or 0) ~= gen then
				return
			end
			if step == TINT_STEPS then
				-- Fade complete: restore the whole base appearance, including
				-- the pip the interrupt swapped to the red cast-bar pip.
				self:ApplyFillStyle(bar)
				return
			end
			local t = step / TINT_STEPS
			texture:SetVertexColor(
				Lerp(tint[1], targetR, t),
				Lerp(tint[2], targetG, t),
				Lerp(tint[3], targetB, t)
			)
		end)
	end
end

function Bars:SetPaused(bar, paused)
	bar.paused = paused
	local texture = bar.status:GetStatusBarTexture()
	if texture then
		texture:SetDesaturated(paused)
	end
	bar.status:SetAlpha(paused and 0.55 or 1.0)
	local textDim = paused and 0.6 or 1.0
	bar.time:SetVertexColor(textDim, textDim, textDim)
end

-- Position the tick manually, the way the cast bar positions its spark
-- (value * width from the statusbar's left), instead of anchoring to the
-- fill texture's edge: in drain mode a parked bar sits at value 0, where the
-- zero-width fill's edge left the tick and glow dangling outside the bar.
-- Clamped inside so the tick stays visible at the extremes. The glow trails
-- to the tick's left and is hidden when it would extend outside the bar
-- frame (e.g. the tick sitting at the left edge on an empty drain bar).
function Bars:UpdateTickPosition(bar)
	local statusWidth = bar.status:GetWidth()
	if statusWidth <= 0 then
		return
	end
	local pipWidth = bar.pip:GetWidth()
	local x = bar.status:GetValue() * statusWidth
	x = math.max(pipWidth / 2, math.min(x, statusWidth - pipWidth / 2))
	bar.pip:SetPoint("CENTER", bar.status, "LEFT", x, 0)
	if bar.glowWanted then
		local glowWidth = bar.queuedGlow:GetWidth()
		local glowLeft = x - pipWidth / 2 - 2 - glowWidth
		bar.queuedGlow:SetShown(glowLeft >= -STATUS_INSET_X)
	else
		bar.queuedGlow:Hide()
	end
end

-- The fill appearance: the skin's own fill art always; the queued state is a
-- color change (the cast bar's yellow), while the tick swaps to the cast
-- bar's pip with its glow streak. Flash tints layer on top of this base as
-- vertex color.
function Bars:ApplyFillStyle(bar)
	local db = Addon.db
	local queued = db.hands[bar.hand].highlightQueued and bar.queued
	if db.skin == "native" then
		bar.status:SetStatusBarTexture(FILL_ATLAS[bar.hand])
	else
		bar.status:SetStatusBarTexture(FLAT_TEXTURE)
	end
	local texture = bar.status:GetStatusBarTexture()
	if texture then
		-- One funnel for the base fill: queued keeps priority inside
		-- GetBaseFillColor, and the effect fades land back on the same
		-- computation.
		local baseR, baseG, baseB = self:GetBaseFillColor(bar)
		texture:SetVertexColor(baseR, baseG, baseB)
	end
	-- The glow trails to the tick's left (the cast bar's own anchor, +2px) -
	-- no direction flip. UpdateTickPosition hides it when it would extend
	-- outside the bar frame instead. ClearAllPoints first: differently named
	-- anchors coexist in WoW, and conflicting anchors collapse regions.
	bar.queuedGlow:ClearAllPoints()
	bar.queuedGlow:SetPoint("RIGHT", bar.pip, "LEFT", 2, 0)
	-- One tick identity everywhere: the swing bar's own pip, height-scaled;
	-- the queued state tints it yellow with its glow. The range states keep
	-- the normal pip - the red interrupted pip stays transient-only, part
	-- of the real interrupt treatment.
	ApplyPipSize(bar)
	local glowW, glowH = GlowSize(bar.hand)
	bar.queuedGlow:SetSize(glowW, glowH)
	if queued then
		-- The tick joins the queued color language.
		bar.pip:SetVertexColor(QUEUED_TINT[1], QUEUED_TINT[2], QUEUED_TINT[3])
		bar.pip:Show()
		bar.glowWanted = true
	else
		bar.pip:SetVertexColor(1, 1, 1)
		bar.glowWanted = false
		if db.skin == "native" then
			bar.pip:Show()
		else
			bar.pip:Hide()
		end
	end
	self:UpdateTickPosition(bar)
end

-- The base fill color an interrupt/delay tint fades back to, and the base
-- ApplyFillStyle paints. A range state tints the fill the DELAY amber -
-- the "your swing cannot land" family, not the interrupt's "your swing
-- was cut" red - so a steady out-of-range bar and a real clip stay
-- different colors.
function Bars:GetBaseFillColor(bar)
	local db = Addon.db
	if db.hands[bar.hand].highlightQueued and bar.queued then
		return QUEUED_TINT[1], QUEUED_TINT[2], QUEUED_TINT[3]
	end
	if bar.rangeState then
		return DELAY_TINT[1], DELAY_TINT[2], DELAY_TINT[3]
	end
	if db.skin == "native" then
		return 1, 1, 1
	end
	return FlatColor(bar.hand)
end

-- Polled at QUEUE_POLL: no event exists for queued-state changes, and
-- IsCurrentSpell is a cheap client-side call.
function Bars:UpdateQueued()
	local db = Addon.db
	if not db.hands.mainhand.highlightQueued or not IsCurrentSpell then
		return
	end
	local bar = self.bars and self.bars.mainhand
	if not bar then
		return
	end
	if self.queuedTestActive then
		-- A queued test preview owns the indicator until its timer clears
		-- it; the poll would reset the fake state within QUEUE_POLL.
		return
	end
	local queued = false
	for i = 1, #QUEUED_SPELLS do
		if IsCurrentSpell(QUEUED_SPELLS[i]) then
			queued = true
			break
		end
	end
	if queued ~= bar.queued then
		bar.queued = queued
		self:ApplyFillStyle(bar)
	end
end

function Bars:SetHighlightQueued(enabled)
	if not self.bars then
		return
	end
	local bar = self.bars.mainhand
	if not bar then
		return
	end
	if not enabled then
		-- Clear the indicator immediately, including a running test
		-- preview; enabling needs no action - the poll picks it up within
		-- QUEUE_POLL.
		self.queuedTestActive = false
		bar.queued = false
		self:ApplyFillStyle(bar)
	end
end

-- ---------------------------------------------------------------------------
-- Range feedback
-- ---------------------------------------------------------------------------

-- Class melee-band ability names (name-based so the client resolves the
-- learned rank): the FALLBACK melee answer, read only where the native
-- C_SwingTimer query answers nil (probe-split on build 70374: native
-- alive on the hunter, dead on the paladin - SPEC 10.1 has the evidence).
-- The hunter has no working spell probe (both candidates probe-verified
-- useless), so its melee answer is the native query, with the duel
-- distance below as the final fallback. Paladin's Hammer of Justice reads
-- a 10 yd band, slightly beyond melee reach - the state lifts a touch
-- early rather than late. Shared with the range probe command.
-- Only targeted spells with a melee-sized band belong here: a
-- self-centred spell (Arcane Explosion, Holy Nova) never reads in range on
-- a target, and Earth Shock's 20 yd band would hide "Too far" up to 20 yd,
-- so mages, priests, warlocks and shamans use the duel-distance fallback
-- like the hunter.
Addon.RANGE_MELEE_SPELLS = {
	warrior = "Heroic Strike",
	paladin = "Hammer of Justice",
	rogue = "Kick",
	druid = "Maul",
}
-- Maul only answers in bear form (form ids 5 bear, 8 dire bear).
local BEAR_FORMS = { [5] = true, [8] = true }
local RANGE_POLL = 0.20
-- The presentation: the fill takes the DELAY amber tint, the white state
-- word reads after the hand name, and entering a state plays the
-- interrupt treatment's shake - the peripheral catch. The iteration
-- verdicts (grey art not catchable, word alone not working, the anti-pop
-- resize unwanted) live in SPEC 10.1 and the changelog. Described with
-- ApplyRangeState.
local RANGE_RANGED_ITEM = 7734 -- 30 yd band item, the no-spell last resort
-- The ranged attack spell per class, resolved once at load: these are the
-- only probes that carry the DEAD ZONE (the min range) - the level-5 hunter
-- run showed the band item reads in-range inside the dead zone (band items
-- have no min range) and masks it entirely when the native query is nil
-- there. Hunters always have Auto Shot; the wand classes have Shoot.
-- Spell IDs, not names: an English name resolves nothing on a localized
-- client and would read out of range forever.
local RANGE_RANGED_SPELLS = {
	HUNTER = 75, -- Auto Shot
	PRIEST = 5019, -- Shoot (wand)
	MAGE = 5019,
	WARLOCK = 5019,
}

-- Every range API on this client answers nil when out of range or when the
-- query cannot run - the probe read true/nil, never false - so nil must read
-- as out, never as "keep the last state", or a dead-zone tint would stick
-- after the target walks off. pcall guards spells the class has not learned
-- and APIs a future client removes.
local function SpellInRange(spell)
	if not spell or not (C_Spell and C_Spell.IsSpellInRange) then
		return false
	end
	local ok, value = pcall(C_Spell.IsSpellInRange, spell, "target")
	return ok and value == true or false
end

-- Whether a class probe spell can answer at all right now: a spell the
-- player has not learned yet (Kick before its level, Maul before bear
-- form), a name the client does not resolve (a localized client) or Maul
-- outside bear form reads out of range forever, so those fall through to
-- the next fallback instead (duel distance for melee, the band item for
-- ranged).
local function SpellProbeUsable(spell)
	if not spell then
		return false
	end
	if C_Spell and C_Spell.GetSpellInfo then
		local ok, info = pcall(C_Spell.GetSpellInfo, spell)
		if not ok or info == nil then
			return false
		end
	end
	if spell == Addon.RANGE_MELEE_SPELLS.druid and GetShapeshiftFormID then
		return BEAR_FORMS[GetShapeshiftFormID() or 0] == true
	end
	return true
end

local function ItemInRange(itemID)
	if not (C_Item and C_Item.IsItemInRange) then
		return false
	end
	local ok, value = pcall(C_Item.IsItemInRange, itemID, "target")
	return ok and value == true or false
end

-- The interrupted-cast shake, shared by the interrupt treatment and the
-- range states' entry catch: a decaying ~0.7 s sway (modeled on the
-- client's InterruptShakeAnim), gated on the ShakeStrengthUI CVar - an
-- absent CVar defaults to enabled, like the client's own shake.
local function PlayShake(bar)
	if not bar.shake then
		return
	end
	local strength = tonumber(GetCVar("ShakeStrengthUI"))
	if strength == nil or strength > 0 then
		bar.shake:Stop()
		bar.shake:Play()
	end
end

-- The steady-state presentation: while a state is active the fill takes
-- the DELAY amber tint through the base fill funnel (GetBaseFillColor/
-- ApplyFillStyle, so effect tints override the state and fade back into
-- it), plus the state word (bar.rangeText) reading right after the hand
-- name - "Main Hand Too far" - WHITE with its black drop shadow (set at
-- the word's creation: it must read on the dark parked-bar background,
-- on the amber fill, and on any flat palette). The delta readout yields
-- its slot while the word shows. Entering a state (or switching
-- far/close) plays the interrupt treatment's SHAKE once (PlayShake):
-- motion is the peripheral catch, and the sway reads without resizing
-- the bar - the delay anti-pop scaled it (in-game preference) - while
-- sharing the interrupt's exact animation and CVar gate. With "Show
-- label" off only the hand name hides - the word is its own text and
-- shows.
local RANGE_FAR_TEXT = "Too far"
local RANGE_CLOSE_TEXT = "Too close"
function Bars:ApplyRangeState(bar, state)
	if bar.rangeState == state then
		return
	end
	bar.rangeState = state
	if state then
		bar.rangeText:SetText(state == "far" and RANGE_FAR_TEXT or RANGE_CLOSE_TEXT)
		bar.rangeText:Show()
		-- The word takes the delta's slot; the delta readout returns when
		-- the state clears (the layout pass governs it otherwise).
		bar.delta:Hide()
	else
		bar.rangeText:Hide()
		bar.delta:SetShown(Addon.db.showDelta and bar.hand == "offhand")
	end
	self:ApplyFillStyle(bar)
	if state then
		-- After ApplyFillStyle: the shake lands on the freshly painted
		-- amber base. Entry catch only - clearing the state is its own
		-- confirmation (the bar returns to its normal colors).
		PlayShake(bar)
	end
end

-- Arm the native range checks for both hands: the native query only
-- answers once EnableRangeCheck has been called (the probe armed it the
-- same way before the hunter's queries went live). Harmless on characters
-- the subsystem cannot answer (the paladin probe showed no ill effect).
local function ArmRangeChecks()
	if C_SwingTimer and C_SwingTimer.EnableRangeCheck then
		C_SwingTimer.EnableRangeCheck(0, true)
		C_SwingTimer.EnableRangeCheck(2, true)
	end
end

-- Polled at RANGE_POLL: the native event is alive on some characters
-- (hunter, build 70374) but polling covers both it and the dead-native
-- characters with one path, at a rate the queue poll already established.
-- With the feature off, no target, or a friendly target the bars return to
-- the neutral state; a class without a melee probe keeps its melee bars
-- neutral rather than stuck dimmed.
function Bars:UpdateRangeFeedback()
	local db = Addon.db
	local wanted = false
	for i = 1, #HAND_ORDER do
		if db.hands[HAND_ORDER[i]].rangeFeedback then
			wanted = true
			break
		end
	end
	if not wanted
		or Addon.editMode
		or not UnitExists("target")
		or (UnitIsDeadOrGhost and UnitIsDeadOrGhost("target"))
		or not (UnitCanAttack and UnitCanAttack("player", "target")) then
		-- Neutral (no feedback) unless there is a live hostile target. A
		-- DEAD target must gate here: the probe showed the native query
		-- and every range probe reading nil on a corpse while
		-- CheckInteractDistance reads in-range - the duel fallback below
		-- would otherwise paint a dead target as melee-in.
		for i = 1, #HAND_ORDER do
			self:ApplyRangeState(self.bars[HAND_ORDER[i]], nil)
		end
		return
	end
	-- The native query first: where it answers it is authoritative (the
	-- hunter probe showed it agreeing with every fallback signal
	-- sample-for-sample, including the dead zone as MH-in/RGD-out); a nil
	-- answer falls through to the fallback probes - reading nil as "out"
	-- would stick the paladin's bars dimmed forever.
	local nativeMelee
	local nativeRanged
	if C_SwingTimer and C_SwingTimer.IsTargetWithinSwingRange then
		nativeMelee = C_SwingTimer.IsTargetWithinSwingRange(0)
		nativeRanged = C_SwingTimer.IsTargetWithinSwingRange(2)
	end
	local meleeInRange = nativeMelee
	if meleeInRange == nil and SpellProbeUsable(self.meleeSpell) then
		meleeInRange = SpellInRange(self.meleeSpell)
	end
	if meleeInRange == nil then
		-- Duel distance (~9.9 yd), the final melee fallback: the hunter has
		-- no working spell probe (both candidates probe-verified useless on
		-- build 70374) and CheckInteractDistance is target-generic, reading
		-- a band slightly wider than melee reach - like the paladin's
		-- Hammer of Justice. False passes through (out is out); dead
		-- targets are gated above.
		-- pcall: mainline-era clients restrict this function in combat; a
		-- refusal reads as nil (no feedback), never as out of range.
		if CheckInteractDistance then
			local ok, value = pcall(CheckInteractDistance, "target", 2)
			if ok then
				meleeInRange = value
			end
		end
	end
	local rangedInRange = nativeRanged
	if rangedInRange == nil then
		if SpellProbeUsable(self.rangedSpell) then
			-- The class's own ranged attack spell: it carries the dead
			-- zone, reading false inside the min range where every band
			-- item reads in-range.
			rangedInRange = SpellInRange(self.rangedSpell)
		else
			-- No ranged attack spell: the 30 yd band item is the last
			-- resort. It carries no dead zone - the close state is then
			-- undetectable and the bar reads only the item's band.
			rangedInRange = ItemInRange(RANGE_RANGED_ITEM)
		end
	end
	for i = 1, #HAND_ORDER do
		local hand = HAND_ORDER[i]
		local state
		if hand == "ranged" then
			if rangedInRange then
				state = nil -- in range: no feedback
			elseif meleeInRange then
				state = "close" -- dead zone: too close for the shot
			else
				state = "far"
			end
		elseif meleeInRange == nil then
			state = nil -- no class melee probe: no feedback
		elseif not meleeInRange then
			state = "far"
		end
		if not db.hands[hand].rangeFeedback then
			state = nil -- this hand has the feature off
		end
		self:ApplyRangeState(self.bars[hand], state)
	end
end

-- A hand's range feedback switched (Edit Mode panel): arming makes the native
-- query answer, the poll picks the state up within RANGE_POLL; off, the
-- hand's state clears at once.
function Bars:SetRangeFeedback(hand, enabled)
	if enabled then
		ArmRangeChecks()
	elseif self.bars and self.bars[hand] then
		self:ApplyRangeState(self.bars[hand], nil)
	end
end

function Bars:ApplySkin()
	if not self.bars then
		return -- bars disabled (library missing or too old)
	end
	local db = Addon.db
	for i = 1, #HAND_ORDER do
		local hand = HAND_ORDER[i]
		local bar = self.bars[hand]
		if db.skin == "native" then
			bar.bg:SetAtlas(BACKGROUND_ATLAS)
			bar.border:SetAtlas(BORDER_ATLAS)
			bar.labelShadow:Show()
		else
			bar.bg:SetColorTexture(0, 0, 0, 0.55)
			bar.border:SetColorTexture(0, 0, 0, 0.85)
			bar.labelShadow:Hide()
		end
		-- The fill and pip follow the queued state first, the skin second.
		self:ApplyFillStyle(bar)
	end
end

-- Parked ("swing ready") text: with the speed option on, the time label keeps
-- showing the weapon speed; the remaining-time readout is 0.0. The speed comes
-- from the last swing's event payload (the addon never reads weapon-speed APIs
-- directly), so before the very first swing it is unknown and only the time
-- readout is shown.
function Bars:SetParkedText(bar)
	local db = Addon.db
	if db.showSpeed then
		if bar.speed then
			if db.showTime then
				bar.time:SetText(format("0.0 / %.2f", bar.speed))
			else
				bar.time:SetText(format("%.2f", bar.speed))
			end
		elseif db.showTime then
			bar.time:SetText("0.0")
		else
			bar.time:SetText("")
		end
	elseif db.showTime then
		bar.time:SetText("0.0")
	end
end

-- Text height tracks the bar height (in-play feedback: the fixed small font
-- read shrunken on tall bars), clamped to sane bounds and capped so large
-- fonts cannot collide across narrow bars.
local function BarFontHeight(hand)
	-- 0.66x keeps the default 18px bar at the original small-font size; the
	-- cap was lowered 18 -> 14 after in-play feedback that 18px read far too
	-- large on tall bars.
	return math.min(math.max(Addon.db.hands[hand].height * 0.66, 9), 14)
end

function Bars:ApplyText()
	if not self.bars then
		return -- bars disabled (library missing or too old)
	end
	local db = Addon.db
	for i = 1, #HAND_ORDER do
		local hand = HAND_ORDER[i]
		local bar = self.bars[hand]
		local fontHeight = BarFontHeight(hand)
		bar.label:SetFont(BASE_FONT, fontHeight, "")
		bar.time:SetFont(BASE_FONT, fontHeight, "")
		bar.delta:SetFont(BASE_FONT, fontHeight, "")
		bar.rangeText:SetFont(BASE_FONT, fontHeight, "")
		bar.label:SetShown(db.showLabel)
		bar.time:SetShown(db.showTime or db.showSpeed)
		-- A range word holds the delta's slot (see ApplyRangeState).
		bar.delta:SetShown(db.showDelta and hand == "offhand" and not bar.rangeState)
		if not bar.active then
			self:SetParkedText(bar)
		end
	end
end

function Bars:ApplyLayout()
	local db = Addon.db
	for i = 1, #HAND_ORDER do
		local hand = HAND_ORDER[i]
		local cfg = db.hands[hand]
		local bar = self.bars[hand]
		bar:SetScale(cfg.scale)
		bar:SetAlpha(cfg.opacity)
		bar:SetSize(cfg.width, cfg.height)
	end
	-- No position restore here: the positions are EditMode.lua's (per Edit
	-- Mode layout and hand), and its SetScale hook re-anchors a bar whenever
	-- its scale changes.
	self:UpdateVisibility()
end

function Bars:HasWeapon(hand)
	local itemID = GetInventoryItemID("player", INVENTORY_SLOT[hand])
	if not itemID then
		return false
	end
	if hand ~= "mainhand" then
		-- Shields and holds sit in the off-hand slot, librams, idols and
		-- totems in the ranged slot, and none of them swing; only a real
		-- weapon there drives an off-hand or ranged swing timer.
		local _, _, _, _, _, itemClass, _, _, _, _, _, classID = GetItemInfo(itemID)
		if itemClass == nil and classID == nil then
			return true -- item data not cached; do not hide the bar on missing data
		end
		return itemClass == WEAPON_CLASS or classID == WEAPON_CLASS_ID
	end
	return true
end


-- Per-hand visibility, as the native bars have it in Edit Mode: "always"
-- (weapon equipped), "combat", "swinging" (the pre-research model) or
-- "hidden" (the hand has no bar).
function Bars:HandVisibility(hand)
	return Addon.db.hands[hand].visibility
end

function Bars:HandEnabled(hand)
	return self:HandVisibility(hand) ~= "hidden"
end

function Bars:UpdateVisibility()
	local db = Addon.db
	if not db or not self.bars then
		return
	end
	for i = 1, #HAND_ORDER do
		local hand = HAND_ORDER[i]
		local bar = self.bars[hand]
		local mode = self:HandVisibility(hand)
		local show
		if Addon.editMode then
			-- Edit Mode shows every hand, parked and whatever its visibility
			-- (as Blizzard's own swing timer does): there is something to
			-- place, the size sliders have a visible effect, and a hidden
			-- hand can be switched back on.
			show = true
		elseif mode == "hidden" then
			show = false
		elseif self.testing then
			show = true
		elseif mode == "always" then
			show = self:HasWeapon(hand)
		elseif mode == "combat" then
			show = Addon.inCombat and self:HasWeapon(hand)
		else -- "swinging"
			show = bar.active
		end
		bar:SetShown(show)
		if not bar.active then
			-- Parked value and tick are only ever correct together, so every
			-- visibility pass re-pairs them. This is also the init path's
			-- only pairing: ApplyLayout's pass runs after the bars are
			-- sized, so no init-order hazard exists, and the login events
			-- (entering world, the equipment stream) converge whatever an
			-- earlier pass could not compute yet.
			bar.status:SetValue(ParkedValue())
			self:UpdateTickPosition(bar)
		end
	end
end

-- ---------------------------------------------------------------------------
-- Update loop
-- ---------------------------------------------------------------------------

driver:SetScript("OnUpdate", function()
	Bars:OnUpdate()
end)

function Bars:OnUpdate()
	if not self.bars then
		return
	end
	local db = Addon.db
	local now = GetTime()
	local draining = db.fill ~= "fill"
	local showTime, showSpeed = db.showTime, db.showSpeed
	for i = 1, #HAND_ORDER do
		local bar = self.bars[HAND_ORDER[i]]
		if bar.active and bar.speed and bar.speed > 0 then
			local remaining = bar.expiration - now
			if remaining < -STALE_LANDING_GRACE then
				-- Park a stale landing (see STALE_LANDING_GRACE). SwingStop
				-- classifies an expiration this far in the past as a natural
				-- completion, so no interrupt feedback fires - the bar simply
				-- converges to the parked state the missing STOP owed it.
				-- SweepStaleLandings runs the same convergence off a ticker
				-- while the bar is hidden (no visibility, no OnUpdate).
				self:SwingStop(HAND_ORDER[i])
			else
				if remaining < 0 then
					remaining = 0
				end
				if draining then
					bar.status:SetValue(remaining / bar.speed)
				else
					bar.status:SetValue(1 - remaining / bar.speed)
				end
				self:UpdateTickPosition(bar)
				if showTime then
					if showSpeed then
						bar.time:SetText(format("%.1f / %.2f", remaining, bar.speed))
					else
						bar.time:SetText(format("%.1f", remaining))
					end
				elseif showSpeed then
					bar.time:SetText(format("%.2f", bar.speed))
				end
			end
		end
	end
end

-- The visibility-independent half of the stale-landing convergence: the
-- update loop runs off an always-shown driver, but this sweep stays as the
-- backstop for a swing that landed without a STOP (library builds before
-- v2.2.0-beta4 seeded exactly that at login), which exists precisely while it
-- is hidden - first login, out of combat, out of
-- Edit Mode - no visible bar. This sweep runs off a C_Timer ticker (see Enable)
-- and parks the same stale swings regardless of visibility; SwingStop does
-- the parking, pairing value, tick and text.
function Bars:SweepStaleLandings()
	if not self.bars then
		return
	end
	local now = GetTime()
	for i = 1, #HAND_ORDER do
		local hand = HAND_ORDER[i]
		local bar = self.bars[hand]
		if bar.active and bar.speed and bar.speed > 0 and bar.expiration
			and bar.expiration + STALE_LANDING_GRACE < now then
			self:SwingStop(hand)
		end
	end
end

-- ---------------------------------------------------------------------------
-- Library events
-- ---------------------------------------------------------------------------

function Bars:SwingStart(hand, speed, expirationTime, isUpdate, reason)
	local bar = self.bars[hand]
	if not bar then
		return
	end
	-- A swing start clears the fake-swing marker: a test morph may only
	-- ever rewrite a swing the test machinery itself started, never a
	-- swing the library restarted with live data.
	bar.testSwing = nil
	if not isUpdate then
		local now = GetTime()
		local inFlight = bar.active and bar.expiration and bar.expiration > now + 0.05
		if hand ~= "ranged" and reason == "swing" then
			-- Remembered for the melee-weave ranged reset below. GetTime()
			-- is constant within a frame, and the library fires the ranged
			-- reset from the same PLAYER_SWING call as this START.
			self.meleeSwingAt = now
		end
		if reason == "attack" then
			-- The library's combat-enter off-hand re-anchor (reason argument,
			-- MINOR 38+): the hand restarts without a cut. The fallback tree
			-- below misreads an in-flight one as a cast reset and would flash
			-- red on attack-toggle stutter; the named reason stays quiet.
		elseif reason == "reset" and hand == "ranged" and self.meleeSwingAt == now then
			-- A hunter's melee swing restarts the ranged swing on WoW: Forever
			-- (library v2.3.1, LibStub MINOR 40): the library fires a ranged
			-- "reset" START in the same frame as the melee swing's START. It
			-- is the weave's normal cadence, not a cut shot - the red
			-- treatment would flash on every melee swing - so the bar just
			-- restarts. Cast resets of the ranged swing arrive in frames of
			-- their own and keep the treatment.
		elseif reason == "reset" then
			-- A named reset plays the red interrupt treatment even on a
			-- parked bar: the swing that just landed is gone either way, and
			-- the bar restarting from empty IS the reset. The case that needs
			-- it is a cast completing right after the swing landed (the bar at
			-- full) - the reset START arrives with nothing in flight, and
			-- guarding on inFlight hid the effect entirely.
			self:InterruptFeedback(bar)
		elseif reason == "clip" then
			-- A clip lands with the bar parked (the STOP precedes the clip
			-- START) and the CLIPPED event's own treatment covers it, so the
			-- in-flight check here is only the unreachable safety net.
			if inFlight then
				self:InterruptFeedback(bar)
			end
		elseif inFlight then
			-- Fallback, library builds without the reason argument: a START
			-- while a swing is still in flight is the cast-completion swing
			-- reset: the library restarts the swing with isReset=true,
			-- which SUPPRESSES the STOP event (Unit:SwingStart), so no stop and
			-- no CLIPPED ever reaches the addon on that path.
			self:InterruptFeedback(bar)
		elseif bar.stoppedInFlight and now - (bar.stoppedAt or 0) <= STOP_GRACE + 0.05 then
			-- A START right after an in-flight stop: classify by weapon speed.
			-- (A reason-bearing "swing" start is engine-confirmed, but the
			-- speed comparison is what tells the hastened re-anchor from a
			-- swap restart, so it serves the reason path and the fallback
			-- alike.)
			bar.stoppedInFlight = nil
			local speedAtStop = bar.speedAtStop
			local sameSpeed = speedAtStop and speed and math.abs(speed - speedAtStop) <= math.max(speedAtStop * 0.02, 0.01)
			if sameSpeed then
				-- Early landing with the same weapon: the engine shortened the
				-- swing mid-flight. Library builds without the parry fix
				-- re-anchor only at the next swing, so the hastened swing lands
				-- early; a mid-swing haste proc produces the same signature. With
				-- the fix the UPDATE fires the feedback before the landing and
				-- this path stays quiet.
				self:HasteFeedback(bar)
		else
				-- Different weapon speed: a weapon swap restart; the old swing
				-- was cut short.
				self:InterruptFeedback(bar)
			end
		end
	elseif hand == "ranged" then
		if bar.active then
			if reason == "movement" then
				-- The library's movement reason (MINOR 38+) names the
				-- movement-cancelled Auto Shot reschedule outright: the
				-- engine re-attempts the shot and the library predicts the
				-- next landing at now + ~0.5 s. The window heuristic below
				-- only exists because that signature had to be guessed; a
				-- named rescale landing inside the window no longer
				-- misreads as a delay.
				self:DelayFeedback(bar)
			elseif reason == "haste" then
				-- A named dynamic-haste rescale (Rapid Fire-class): the
				-- teal pop, even when the shortened landing falls inside
				-- the fallback's reschedule window. Only a rescale that
				-- lands earlier pops: the library's Rapid Fire fade
				-- re-time (v2.3.1) can push a shot later, under the same
				-- reason.
				if not bar.expiration or expirationTime < bar.expiration then
					self:HasteFeedback(bar)
				end
			elseif not reason then
				-- Fallback, library builds without the reason argument: on
				-- WoW: Forever a mid-swing ranged UPDATE is either the
				-- movement-cancelled Auto Shot reschedule - the engine
				-- re-attempts the shot and the library predicts the next
				-- landing at now + ~0.5 s (measured recasts 0.43-0.56 s);
				-- detect that signature directly, comparing the new
				-- expiration against the old one misses fails early in the
				-- cast window, where the reschedule lands close to the
				-- original time and the push is below the threshold - or a
				-- dynamic-haste rescale (Rapid Fire-class) that shortens
				-- the in-flight shot.
				local recast = expirationTime - GetTime()
				if recast > RESCHEDULE_MIN and recast < RESCHEDULE_MAX then
					self:DelayFeedback(bar)
				elseif bar.expiration and expirationTime < bar.expiration then
					-- A shortened landing outside the reschedule window: the
					-- rescale case. The shot lands early - the same teal pop
					-- the melee hands take for a parry or a melee haste proc.
					-- The window keeps precedence (a rescale on a short
					-- remaining swing can land inside it and reads as a
					-- reschedule); an UPDATE that does not shorten stays
					-- quiet.
					self:HasteFeedback(bar)
				end
			end
		end
	elseif bar.active then
		-- A mid-swing melee UPDATE is the library's parry haste: the library
		-- (ApplyParryHaste) fires UNIT_SWING_TIMER_UPDATE at the player's
		-- defensive parry with the same weapon speed and a shortened expiry, and
		-- on WoW: Forever nothing else produces a melee UPDATE (the attack-speed
		-- rescale is gated off there and the pause spell list is empty). The
		-- reason argument names it ("parry"; a named rescale is "haste"), and an
		-- unrecognized reason stays quiet rather than guessing; without a
		-- reason the teal stack still fires in real time at the UPDATE. The
		-- early-landing detection above remains the fallback for library builds
		-- without the parry fix, where the hastened swing lands early and the
		-- stop-grace logic classifies it.
		-- A "haste" UPDATE that lengthens the swing is the Rapid Fire fade
		-- (library v2.3.1: the melee swings in flight slow back down by the
		-- buff's factor), not a haste: it stays quiet, the bar just follows
		-- the later landing.
		if not reason or reason == "parry"
			or (reason == "haste" and (not bar.expiration or expirationTime < bar.expiration)) then
			self:HasteFeedback(bar)
		end
	end
	bar.speed = speed
	bar.expiration = expirationTime
	bar.active = true
	self:SetPaused(bar, false)
	self:UpdateVisibility()
end

function Bars:SwingStop(hand)
	local bar = self.bars[hand]
	if not bar then
		return
	end
	-- A stop while the swing is still in flight means the swing was cut
	-- short or landed early; WHICH of the two is only knowable after a short
	-- grace period, because the library fires a restart as STOP+START inside
	-- one call. The epsilon must exceed the frame race between the engine's
	-- PLAYER_SWING anchor and the library's expiration timer (see
	-- EARLY_LANDING_EPSILON) - a bare "anything remaining" check popped the
	-- haste feedback on ordinary swings whenever the engine won the race.
	bar.testSwing = nil
	bar.stoppedInFlight = (bar.active and bar.expiration and bar.expiration > GetTime() + EARLY_LANDING_EPSILON) or nil
	bar.stoppedAt = GetTime()
	bar.speedAtStop = bar.speed
	bar.stopGen = (bar.stopGen or 0) + 1
	local gen = bar.stopGen
	C_Timer.NewTimer(STOP_GRACE, function()
		Bars:FinishStopFeedback(bar, gen)
	end)
	bar.active = false
	bar.expiration = nil
	self:SetPaused(bar, false)
	bar.status:SetValue(ParkedValue())
	self:UpdateTickPosition(bar)
	self:SetParkedText(bar)
	bar.delta:SetText("")
	self:UpdateVisibility()
end

-- Fires STOP_GRACE seconds after an in-flight stop, unless a START already
-- classified it: nothing followed, so the swing was simply cut short (death,
-- auto-attack stopped, unequipped mid-combat).
function Bars:FinishStopFeedback(bar, gen)
	if (bar.stopGen or 0) ~= gen or not bar.stoppedInFlight then
		return
	end
	bar.stoppedInFlight = nil
	self:InterruptFeedback(bar)
end

function Bars:SwingPaused(hand)
	local bar = self.bars[hand]
	if bar then
		self:SetPaused(bar, true)
	end
end

-- The interrupted-cast treatment (red tint + red pip + shake), shared by the
-- clip event and in-flight stops.
-- The parry-haste treatment: fill tint, teal spark, the forward burst
-- (rightward in fill mode, leftward in drain) and the outer glow. Shared by
-- the early-landing detection and the test command, so the test path
-- exercises exactly the combat code.
function Bars:HasteFeedback(bar)
	self:SetFillTint(bar, HASTE_TINT)
	-- Spark: the tick joins the haste color, restored with the fade
	-- (FadeFillBack's final step re-applies the fill style).
	bar.pip:SetVertexColor(HASTE_TINT[1], HASTE_TINT[2], HASTE_TINT[3])
	-- The burst fires forward: with the fill's direction of travel.
	FireBurst(bar, HASTE_GLOW, ForwardIsLeft())
	if bar.hasteGlow and bar.hasteGlowFade and not bar.hasteGlowFade:IsPlaying() then
		bar.hasteGlow:Show()
		bar.hasteGlowFade:Play()
	end
end

-- The movement-delay treatment, the haste burst inverted: the amber fill
-- tint, the amber spark and the anti-pop - the haste pop's own trailing
-- anchor with the scale flipped, so the bar flinches back (its leading edge
-- yanked) instead of lunging forward, while the amber streak still flies
-- backward (leftward in fill mode, rightward in drain) - time pushed back
-- instead of pulled forward. Shared by the ranged reschedule detection
-- and the test command, so the test path exercises exactly the combat code.
function Bars:DelayFeedback(bar)
	-- One burst per window: a reschedule while the previous burst is still
	-- running must not restart it mid-flight.
	local now = GetTime()
	if now - (bar.delayAt or 0) < DELAY_RETRIGGER_WINDOW then
		return
	end
	bar.delayAt = now
	self:SetFillTint(bar, DELAY_TINT)
	-- Spark: the tick joins the delay color, restored with the fade
	-- (FadeFillBack's final step re-applies the fill style).
	bar.pip:SetVertexColor(DELAY_TINT[1], DELAY_TINT[2], DELAY_TINT[3])
	-- The burst is the anti-pop: same trailing anchor as the mode's haste
	-- pop, scale inverted - the bar flinches back instead of lunging
	-- forward - while the streak still flies backward, against the fill's
	-- direction of travel.
	FireBurst(bar, DELAY_TINT, not ForwardIsLeft(), true)
	if bar.delayGlow and bar.delayGlowFade and not bar.delayGlowFade:IsPlaying() then
		bar.delayGlow:Show()
		bar.delayGlowFade:Play()
	end
end
function Bars:InterruptFeedback(bar)
	self:SetFillTint(bar, CLIP_TINT)
	-- The cast bar's interrupted spark: the tick swaps to the red pip atlas,
	-- height-scaled like the normal tick via its own aspect.
	ApplyPipSize(bar, CASTBAR_PIP_RED_ATLAS)
	-- The cast bar's interrupted outer glow: flash to full, fade over 1.0 s.
	if bar.interruptGlow and bar.interruptGlowFade and not bar.interruptGlowFade:IsPlaying() then
		-- Like the burst animations: a clip landing mid-fade lets the halo
		-- finish instead of popping back to full alpha.
		bar.interruptGlow:Show()
		bar.interruptGlowFade:Play()
	end
	PlayShake(bar)
end

-- A swing reset by a cast: the interrupted-cast treatment - the fill turns
-- red and the bar shakes, decaying back to normal while the new swing runs.
function Bars:SwingClipped(hand)
	local bar = self.bars[hand]
	if not bar then
		return
	end
	self:InterruptFeedback(bar)
end

function Bars:SwingDelta(swingDelta)
	local db = Addon.db
	if not db.showDelta then
		return
	end
	local bar = self.bars.offhand
	if bar and bar:IsShown() then
		bar.delta:SetText(format("%+.2fs", swingDelta))
	end
end

function Bars:SeedFromLibrary()
	local lib = Addon.lib
	local now = GetTime()
	for i = 1, #HAND_ORDER do
		local hand = HAND_ORDER[i]
		local speed, expirationTime = lib:UnitSwingTimerInfo("player", hand)
		if speed and expirationTime and expirationTime > now then
			self:SwingStart(hand, speed, expirationTime)
		end
	end
end

-- ---------------------------------------------------------------------------
-- Test mode and enable
-- ---------------------------------------------------------------------------

-- The fake TEST_SPEED swing shared by the test command and the effect
-- previews: a swing on the requested hands (nil = every enabled hand), shown
-- in every visibility mode (testing short-circuits UpdateVisibility), each
-- hand stopped by its own timer at the swing's landing. Starting a hand
-- again mid-preview restarts its swing and re-arms its stop.
function Bars:StartTestSwing(hands)
	local db = Addon.db
	local now = GetTime()
	self.testing = true
	local started = false
	local swingHands = hands or HAND_ORDER
	for i = 1, #swingHands do
		local hand = swingHands[i]
		local bar = self.bars[hand]
		-- Test data never rewrites live state: a real swing in flight keeps
		-- its hand (the preview's own fake swing may still be restarted).
		local live = bar.active and not bar.testSwing and bar.expiration and bar.expiration > now
		if self:HandEnabled(hand) and not live then
			self:SwingStart(hand, TEST_SPEED, now + TEST_SPEED)
			self.bars[hand].testSwing = true
			self:ArmTestStop(hand, TEST_SPEED)
			started = true
		end
	end
	if started then
		Addon.EditMode:SetPreviewing(true)
	else
		-- Nothing to preview (every hand asked for is Hidden): do not hold the
		-- testing state, which only a landing swing would clear.
		if not self.testTimers then
			self.testing = false
		end
	end
end

-- Arms one hand's test-stop timer. The effect previews re-arm the morphed
-- hand with the morphed swing's own duration, so every fake swing ends
-- exactly on its natural landing - never an in-flight stop, which the
-- stop-grace logic would classify as a cut swing and answer with a second,
-- spurious flash. Per-hand timers also keep scoped previews independent:
-- one preview's re-arm never strands another hand's swing.
function Bars:ArmTestStop(hand, duration)
	self.testTimers = self.testTimers or {}
	local timers = self.testTimers
	if timers[hand] then
		timers[hand]:Cancel()
	end
	timers[hand] = C_Timer.NewTimer(duration, function()
		timers[hand] = nil
		self:FinishTestSwing(hand)
	end)
end

-- A live swing took over a hand mid-preview: drop that hand's test stop,
-- or its timer would later stop the real swing and play the cut-swing
-- treatment on it. Ends the testing state when no fake swing is left.
function Bars:CancelTestStop(hand)
	local timers = self.testTimers
	if not (timers and timers[hand]) then
		return
	end
	timers[hand]:Cancel()
	timers[hand] = nil
	for i = 1, #HAND_ORDER do
		if timers[HAND_ORDER[i]] then
			return
		end
	end
	self.testTimers = nil
	self.testing = false
	Addon.EditMode:SetPreviewing(false)
end

-- One hand's fake swing landed: stop it. The testing state holds until the
-- last fake swing is down - a scoped preview's other hands may still be
-- mid-flight.
function Bars:FinishTestSwing(hand)
	if self.testTimers then
		local pending = false
		for i = 1, #HAND_ORDER do
			if self.testTimers[HAND_ORDER[i]] then
				pending = true
				break
			end
		end
		if not pending then
			self.testTimers = nil
			self.testing = false
			Addon.EditMode:SetPreviewing(false)
		end
	end
	self:SwingStop(hand)
end

-- `hand` (optional) scopes a preview to one hand - the Edit Mode panel's
-- selected one; nil runs it on every hand as the slash commands do.
function Bars:Test(hand)
	if not self.bars then
		return
	end
	self:StartTestSwing(hand and { hand } or nil)
end

-- Effect test modes, so visual feedback changes can be verified without
-- waiting for combat events: each lands the real treatment on the enabled
-- bars, in the swing state its real event produces. With no live swing on
-- the effect's hands, the fake test swing starts first, scoped to the
-- effect's own hands, and the effect lands through the real event
-- signature: the interrupt restarts the swing (a cast reset), the haste
-- shortens it (a parry UPDATE on the melee hands, a dynamic-haste
-- rescale on ranged), the delay recasts it at the swing's own
-- landing (a movement-cancel retry), the queued highlight rides it. With a
-- swing already in flight, the effect morphs that swing the same way when
-- it is the preview's own fake swing (bar.testSwing), and fires the plain
-- treatment on a real one (combat) - test data never rewrites live state.
-- Used by "/4everswingtimer test <effect>" and the Edit Mode panel's effect
-- buttons.
-- The queued preview's fallback duration, used only when the effect fires on
-- a bar the test does not own (a real combat swing); on the fake swing the
-- queue clears at the swing's own landing (see FireTestEffect).
local TEST_QUEUED_TIME = 3.0
local TEST_EFFECT_OFFSET = 0.5
-- Which hands each effect's preview swings and treats: a cast reset
-- restarts the whole swing timer (all enabled hands, the default scope);
-- haste covers the melee parry UPDATE and the ranged dynamic-haste
-- rescale; the movement reschedule is a ranged signature; the queued
-- highlight paints the main-hand bar.
local TEST_EFFECT_HANDS = {
	haste = { "mainhand", "offhand", "ranged" },
	delay = { "ranged" },
	queued = { "mainhand" },
}
-- The haste preview shortens the swing's remaining time by the classic
-- 40%-of-weapon-speed cut (off TEST_SPEED) - the same proportional
-- shortening the library's ApplyParryHaste applies - so it fires through
-- the same mid-swing UPDATE detection the real events take: the parry
-- UPDATE on the melee hands, the dynamic-haste rescale on ranged (whose
-- morph FireTestEffect keeps clear of the reschedule window).
local TEST_HASTE_CUT = TEST_SPEED * 0.4
-- The movement reschedule is a RETRY, not a mid-swing event: the ranged
-- swing runs all the way to its landing, the shot cannot fire while the
-- player moves, and the engine re-attempts it within ~0.5 s - that
-- re-attempt's UPDATE is what the library reschedules on (measured recasts
-- 0.43-0.56 s, after the original expiry). The delay preview therefore
-- lands its effect at the fake swing's own landing, not mid-swing.
local TEST_DELAY_RECAST = 0.5
-- The delay effect is scheduled this much before the swing's expiry, so its
-- re-armed stop replaces the swing's own stop timer instead of racing it.
local TEST_DELAY_LEAD = 0.05
-- The "all" sequence spaces the previews one swing apart, so every effect
-- gets its own swing window instead of piling onto one bar state.
local TEST_SEQUENCE_STEP = TEST_SPEED + 0.2

-- The hands an effect's preview covers: its own hands, narrowed to `hand`
-- when one is asked for (nil: that hand does not show this effect).
local function EffectScope(effect, hand)
	local scope = TEST_EFFECT_HANDS[effect] or HAND_ORDER
	if not hand then
		return scope
	end
	for i = 1, #scope do
		if scope[i] == hand then
			return { hand }
		end
	end
end

function Bars:TestEffect(effect, hand)
	if not self.bars then
		return
	end
	if effect == "all" then
		local sequence = { "interrupt", "haste", "delay", "queued" }
		for i = 1, #sequence do
			C_Timer.After(TEST_SEQUENCE_STEP * (i - 1), function()
				self:TestEffect(sequence[i], hand)
			end)
		end
		return
	end
	if effect ~= "interrupt" and effect ~= "haste" and effect ~= "delay" and effect ~= "queued" then
		Addon:Print("Unknown test effect: " .. tostring(effect))
		return
	end
	local db = Addon.db
	local scope = EffectScope(effect, hand)
	if not scope then
		if effect ~= "all" then
			Addon:Print("The " .. effect .. " preview does not apply to the " .. hand .. " bar.")
		end
		return
	end
	-- "Live" must mean genuinely in flight. Library builds before
	-- v2.2.0-beta4 left a bar active with a landed swing right after a
	-- reload - the login seed manufactured an uncompletable swing, so the
	-- bar read parked (in drain mode it sits at empty, indistinguishable
	-- from parked) while active stayed true, and counting that as live
	-- made the first effect preview fire the plain treatment on the stale
	-- state instead of starting the fake swing. Beta4 parks the seed; the
	-- expiration check remains the guard, keeping landed-but-unstopped
	-- bars on the parked path, whose fake swing overwrites them cleanly
	-- (SwingStart classifies a past expiration as no reset and just
	-- re-anchors).
	local now = GetTime()
	local live = false
	for i = 1, #scope do
		local hand = scope[i]
		local bar = self.bars[hand]
		if bar and self:HandEnabled(hand) and bar.active and bar.expiration and bar.expiration > now then
			live = true
			break
		end
	end
	if self.effectTestTimer then
		self.effectTestTimer:Cancel()
		self.effectTestTimer = nil
	end
	if not live then
		-- Parked bars: give the preview a swing to land on, scoped to the
		-- effect's own hands. The queued preview clears when its swing
		-- lands - the landing swing consumes the queue (see
		-- FireTestEffect).
		self:StartTestSwing(scope)
	end
	local delay
	if effect == "delay" and self.testing then
		-- The retry lands at the swing's own landing: schedule the effect
		-- just before the fresh or running fake ranged swing expires, so
		-- the bar first completes, then pulls back to the recast. On a
		-- real combat swing this branch is not taken (testing is false) and
		-- the plain treatment fires below.
		local bar = self.bars.ranged
		delay = math.max((bar.expiration or (GetTime() + TEST_SPEED)) - GetTime() - TEST_DELAY_LEAD, 0.05)
	elseif live then
		-- A live swing takes the effect now: a real combat swing gets the
		-- plain treatment; a previous preview's fake swing is morphed by
		-- FireTestEffect exactly like the scheduled path below morphs the
		-- fresh one.
		self:FireTestEffect(effect, hand)
		return
	else
		delay = TEST_EFFECT_OFFSET
	end
	self.effectTestTimer = C_Timer.NewTimer(delay, function()
		self.effectTestTimer = nil
		self:FireTestEffect(effect, hand)
	end)
end

-- The treatments, landed on the bars' current state. On the fake test swing
-- each effect reproduces its real event signature through SwingStart's
-- reason dispatch - the combat path on library 2.3.0+ (the heuristics stay
-- the fallback for builds without the reason argument) - so the bar state the
-- preview shows is the state combat produces: the interrupt restarts the
-- swing (a "reset" START while still in flight), the haste shortens it (a
-- "haste" mid-swing UPDATE), the delay recasts it at the swing's landing (a
-- "movement" ranged UPDATE). Each morphed hand's stop timer follows the
-- morphed swing, ending its preview on the natural landing. Bars that are
-- not the test's own fake swings (a real combat swing, or a parked bar)
-- get the plain treatment instead - test data never rewrites live state.
function Bars:FireTestEffect(effect, hand)
	local db = Addon.db
	local now = GetTime()
	local scope = EffectScope(effect, hand)
	for i = 1, #scope do
		local hand = scope[i]
		local bar = self.bars[hand]
		if bar and self:HandEnabled(hand) then
			local fake = bar.testSwing and bar.active
			if effect == "interrupt" then
				if fake then
					-- START while the swing is still in flight: the real
					-- cast-reset signature. The reason dispatch fires the
					-- treatment and the bar restarts from the top with a
					-- fresh full swing.
					self:SwingStart(hand, TEST_SPEED, now + TEST_SPEED, false, "reset")
					bar.testSwing = true
					self:ArmTestStop(hand, TEST_SPEED)
				else
					self:InterruptFeedback(bar)
				end
			elseif effect == "haste" then
				if fake then
					-- Mid-swing UPDATE, same speed, shortened expiry: the
					-- real haste signature - the parry UPDATE on the melee
					-- hands, the dynamic-haste rescale on ranged. The bar
					-- re-anchors at the early landing and completes sooner.
					local remaining = bar.expiration - now
					local shortened = math.max(remaining - TEST_HASTE_CUT, 0.1)
					self:SwingStart(hand, TEST_SPEED, now + shortened, true, "haste")
					bar.testSwing = true
					self:ArmTestStop(hand, shortened)
				else
					self:HasteFeedback(bar)
				end
			elseif effect == "delay" then
				if fake then
					-- Ranged UPDATE at the swing's landing with a ~0.5 s
					-- recast: the real movement-cancel retry. The bar had
					-- completed, and re-anchors at the re-attempt's
					-- landing.
					self:SwingStart(hand, TEST_SPEED, now + TEST_DELAY_RECAST, true, "movement")
					bar.testSwing = true
					self:ArmTestStop(hand, TEST_DELAY_RECAST)
				else
					self:DelayFeedback(bar)
				end
			elseif effect == "queued" then
				bar.queued = true
				-- Hold the poll off for the preview's duration (see
				-- UpdateQueued).
				self.queuedTestActive = true
				self:ApplyFillStyle(bar)
				if self.queuedTestTimer then
					self.queuedTestTimer:Cancel()
				end
				-- The queue is consumed by the landing swing: a real
				-- queued next-melee ability goes off with the swing that
				-- consumes it, and the poll flips within QUEUE_POLL of that
				-- landing. So the preview clears the fake queue at the fake
				-- swing's own landing instead of outliving it parked (which
				-- read as a frozen bar that later fades).
				local remaining = TEST_QUEUED_TIME
				if fake and bar.expiration then
					remaining = math.max(bar.expiration - now, 0.05)
				end
				self.queuedTestTimer = C_Timer.NewTimer(remaining, function()
					self.queuedTestActive = false
					self.queuedTestTimer = nil
					bar.queued = false
					self:ApplyFillStyle(bar)
				end)
			end
		end
	end
end

function Bars:ApplyAll()
	if not self.bars then
		return
	end
	self:ApplySkin()
	self:ApplyText()
	self:ApplyLayout()
	-- No parked-value tail: UpdateVisibility re-parks every inactive bar
	-- (value and tick paired) on each of its passes, and ApplyLayout's pass
	-- runs with the bars already sized - the init ordering that once needed
	-- a tail here is gone by construction.
end

-- Diagnostic dump for the tick system: run /4everswingtimer debug while the
-- symptom is on screen and read the actual runtime values.
function Bars:Debug()
	if not self.bars then
		Addon:Print("Bars not enabled (library missing).")
		return
	end
	print("|cff33ccff" .. Addon.name .. "|r debug:")
	for i = 1, #HAND_ORDER do
		local hand = HAND_ORDER[i]
		local bar = self.bars[hand]
		local value = bar.status:GetValue()
		local statusWidth = bar.status:GetWidth()
		local pipWidth = bar.pip:GetWidth()
		local pipLeft = bar.pip:GetLeft() or -1
		local statusLeft = bar.status:GetLeft() or -1
		local cfg = Addon.db.hands[hand]
		print(format("%s (fill=%s skin=%s height=%d scale=%.2f): active=%s value=%.3f statusW=%.1f pipW=%.1f pipShown=%s glowShown=%s queued=%s pipOffsetFromBar=%.1f",
			hand, Addon.db.fill, Addon.db.skin, cfg.height, cfg.scale, tostring(bar.active), value, statusWidth, pipWidth,
			tostring(bar.pip:IsShown()), tostring(bar.queuedGlow:IsShown()), tostring(bar.queued),
			pipLeft - statusLeft))
	end
end

function Bars:Enable(lib)
	if self.bars then
		return
	end
	self.bars = {}
	for i = 1, #HAND_ORDER do
		local hand = HAND_ORDER[i]
		self.bars[hand] = CreateBar(hand)
	end
	-- Placement needs the bar frames: positions per Edit Mode layout and hand,
	-- the Edit Mode handles and panel.
	Addon.EditMode:Init(self.bars)

	-- Library wiring, following the pattern from the library's own README:
	-- one handler function per registered event, receiving (event, ...).
	local function Handle(event, unitId, a, b, c, d)
		if unitId ~= "player" then
			return
		end
		if event == "UNIT_SWING_TIMER_START" or event == "UNIT_SWING_TIMER_UPDATE" then
			-- a = speed, b = expirationTime, c = hand, d = reason (the
			-- library's start/update cause, MINOR 38+; nil on builds before
			-- 2.3.0-beta1, where SwingStart's heuristics classify)
			Bars:CancelTestStop(c)
			Bars:SwingStart(c, a, b, event == "UNIT_SWING_TIMER_UPDATE", d)
		elseif event == "UNIT_SWING_TIMER_STOP" then
			Bars:SwingStop(a)
		elseif event == "UNIT_SWING_TIMER_PAUSED" then
			Bars:SwingPaused(a)
		elseif event == "UNIT_SWING_TIMER_CLIPPED" then
			Bars:SwingClipped(a)
		elseif event == "UNIT_SWING_TIMER_DELTA" then
			Bars:SwingDelta(a)
		elseif event == "UNIT_SWING_TIMER_INFO_INITIALIZED" then
			Bars:SeedFromLibrary()
		end
	end

	for i = 1, #LIB_EVENTS do
		lib.RegisterCallback(Bars, LIB_EVENTS[i], Handle)
	end

	-- Queued next-melee highlight poll.
	self.queueTicker = C_Timer.NewTicker(QUEUE_POLL, function()
		Bars:UpdateQueued()
	end)

	-- Range feedback: the class probes are resolved once (the class never
	-- changes); the poll itself early-returns while the feature is off or
	-- no hostile target exists. Arming the native checks at load keeps the
	-- native query answering across reloads.
	local _, class = UnitClass("player")
	self.meleeSpell = Addon.RANGE_MELEE_SPELLS[strlower(class or "")]
	self.rangedSpell = RANGE_RANGED_SPELLS[class]
	for i = 1, #HAND_ORDER do
		if Addon.db.hands[HAND_ORDER[i]].rangeFeedback then
			ArmRangeChecks()
			break
		end
	end
	self.rangeTicker = C_Timer.NewTicker(RANGE_POLL, function()
		Bars:UpdateRangeFeedback()
	end)

	-- Stale-landing convergence must not depend on a bar being shown:
	-- a hidden frame receives no OnUpdate (see SweepStaleLandings).
	self.staleTicker = C_Timer.NewTicker(STALE_LANDING_GRACE / 2, function()
		Bars:SweepStaleLandings()
	end)

	self:ApplyAll()
end
