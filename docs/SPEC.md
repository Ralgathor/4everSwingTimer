# 4everSwingTimer — Addon Specification (v1 draft, decisions applied 2026-09-28)

Status: spec for 4everSwingTimer, now living in the addon repo it belongs to.
Implemented: v1 scaffold (2026-09-28, see CHANGELOG.md). Scope amendment the
same day, at implementation time: **Forever only** — classic-flavor support was
dropped to halve the verification surface and keep the TOC single-flavor; the
earlier all-flavors decisions below are kept for the record.

Companion documents: `FOREVER_API_FINDINGS.md` (API investigation, referenced
as §N) and `IMPROVEMENT_PLAN.md`.

Decisions applied in this revision:

- Name: **4everSwingTimer** (TOC/distribution name; saved-variable global named
  separately, see section 5).
- Scope: all flavors the library supports. **Superseded 2026-09-28: Forever
  only** — see the status note above.
- Library dependency: **embedded via packager externals** (`.pkgmeta`), pinned to a
  tag.
- Options UI: **hand-rolled Interface Options panel** for v1; revisit Ace3 if the
  options surface grows (see section 9).

## 1. Purpose and motivation

LibClassicSwingTimerAPI `2.2.0-beta2` provides verified swing state on WoW: Forever,
but it is a library — it renders nothing. On other flavors, WeakAuras covers the
display gap (see README aura examples). On Forever that path is closed:

- WeakAuras halted development before Midnight; it does not run on Forever.
- The native Blizzard swing timer (`C_SwingTimer`, `showSwingTimer` CVar) exists on
  Forever/mainline but offers only its fixed EditMode styling.

The addon's job: render the library's player swing state as configurable bars on
WoW: Forever. It is the reference consumer of the library's Forever path and the
first-party end-user product the library currently lacks. (Classic flavors are
out of scope — WeakAuras covers them there, and a Forever-only TOC halves the
verification surface; see the status note.)

## 2. Goals and non-goals

### Goals (v1)

- Show main-hand, off-hand and ranged swing bars driven exclusively by the library's
  `UNIT_SWING_TIMER_*` events and `UnitSwingTimerInfo`.
- Bars only for hands that actually swing: no off-hand bar without dual wield, no
  ranged bar without a ranged weapon, nothing outside combat when idle.
- Clear visual language for the library's extra states: clipped and paused swings.
- Placed and scaled in Edit Mode (Blizzard's own selection art and panel);
  text options (remaining time, speed, hand label).
- Configuration via a standard Interface Options panel and a slash command.
- Zero Lua errors across the library's Forever caveats (secret values, death
  reset, movement-cancelled Auto Shot).

### Non-goals (v1)

- **Target swing bars.** v1 stays player-only. The original rationale - Forever
  has no data source (§1, §4.4), so a target-bar feature would require the
  classic-flavor support the Forever-only scope dropped - is **superseded
  (amended 2026-10-01)**: the library's own findings (`FOREVER_API_FINDINGS.md`
  section 8, reopened 2026-09-25) concluded that the target's swings can be
  inferred from the `UNIT_COMBAT` hits and misses the player receives, as a
  heuristic with documented failure modes, and LaryIsland's Swing Timer now
  ships one (section 10.4). The non-goal stands for v1 on scope grounds: that
  model is single-target, sees only swings aimed at the player, and is a large
  inference layer (interval learning, dual-wield detection, parry haste). If
  built, it belongs in the library (section 10.5), gated on the library's open
  item 10 (the `PLAYER_SWING` player-only isolation test); the addon would only
  render it. Revisit as a post-1.0 candidate, not on flavor re-expansion.
- Parry-haste prediction, mid-swing rescale, or any second-guessing of the library's
  state. The bar mirrors the library; the library owns the model.
- WeakAuras emulation, combat log reconstruction, or direct `PLAYER_SWING` handling.
  The addon talks only to the library API.
- Profiles, import/export of layouts, theming skins.

## 3. Target platform

**WoW: Forever only** (amended 2026-09-28 at implementation time). The game
went live on 2026-11-04; the live interface is reported as 16001, unchanged
from the beta (confirm in game with `/dump select(4, GetBuildInfo())`):

```
## Interface: 16001
```

The build number bumps per client, exactly as the library's TOC does. With the
Forever-only scope there is no flavor-gated addon code at all: the native-timer
notice (section 4.5) always applies, and the `ui-swingtimerbar-*` atlases are
guaranteed present on the target client.

- Dependency: LibClassicSwingTimerAPI >= 2.2.0 (embed the latest beta while the
  library's Forever support is in beta; track the stable release when cut). The
  library's LibStub MINOR is the real gate: require the minor that contains the
  Forever path, via LibStub's minor-version resolution at load.
- LibStub and CallbackHandler-1.0 pulled by the packager (`.pkgmeta` externals),
  same pattern as the library repo.
- Flavor behavior comes from the library; the addon contains no per-flavor swing
  logic.

## 4. Feature specification (v1)

### 4.1 Bars

Three bar types, one frame each, each placed and configured on its own (as the native swing timers are separate frames):

| Bar | Shown when | Data source |
|---|---|---|
| Main-hand | main-hand swing active | `UnitSwingTimerInfo("player", "mainhand")` |
| Off-hand | dual wield, off-hand swing active | `UnitSwingTimerInfo("player", "offhand")` |
| Ranged | ranged swing active (Auto Shot, wand) | `UnitSwingTimerInfo("player", "ranged")` |

Bar behavior:

- Fill direction drains from full to empty as the swing completes (classic swing
  timer convention; configurable to fill-up in options).
- Remaining-time text with one decimal, optional speed display, optional hand label.
- Smooth per-frame update from `expirationTime` and `speed` (OnUpdate or a shared
  ticker); no arithmetic beyond `expirationTime - now` — both values are plain
  numbers by the library's verified contract (§4.5).
- `UNIT_SWING_TIMER_START` shows and starts a bar; `UNIT_SWING_TIMER_STOP` empties
  and hides it (or parks it, per a "keep visible while in combat" option).
- `UNIT_SWING_TIMER_UPDATE` re-anchors the bar mid-flight (movement-cancelled Auto
  Shot reschedules on Forever, §8.9; weapon-speed changes on classic flavors).
- `UNIT_SWING_TIMER_PAUSED` tints the bar (e.g. desaturate + pause icon/text);
  `UNIT_SWING_TIMER_STOP` on the paused hand restores the default tint.
- `UNIT_SWING_TIMER_CLIPPED` flashes the bar once and restarts it from the new
  swing.
- Death: the library fires STOP per active hand on every client; bars follow, no
  special handling.
- Parry haste: the library shortens the bar mid-swing once it includes the
  parry fix (UNIT_COMBAT, library section 8.10); the bar re-anchors at the
  UPDATE and the teal stack fires at the parry. Library builds without the
  fix apply the haste only at the next swing - the addon's early-landing
  detection covers those, so no flavor or version branch is needed.
- Ranged dynamic haste: a successful dynamic-family cast (Rapid Fire-class)
  rescales the in-flight shot (library 2.2.0-beta3+); the ranged UPDATE's
  shortened landing fires the same teal stack. With the library's reason
  argument (2.3.0-beta1+) the UPDATE names its cause - "haste" fires the
  teal pop, "movement" the amber delay - and the movement-reschedule
  window is only the fallback classifier on builds without it; the
  window-precedence misread (a rescale landing inside it) no longer occurs
  on a reason-bearing build.

### 4.2 Visibility model

Set per hand (main hand, off hand, ranged), as the native bars do in Edit Mode,
with the same modes (section 10.1) plus a pre-research one — standard
semantics and naming users already know from the client:

- **In combat** (default): bars follow `UnitAffectingCombat("player")`; empty bars
  stay parked and visible between swings within a fight, hidden outside combat.
- **While swinging**: bars appear on START, hide on STOP (the pre-research model).
- **Always**: bars visible whenever the hand has state (weapon equipped), even empty.
- **Hidden**: the hand has no bar (replaces the old per-hand on/off toggle).

Saved as `db.hands[hand].visibility`; the old global `visibility` plus
`enabled[hand]` migrate at load (disabled hand → Hidden, others take the old mode).

### 4.3 Delta indicator (optional, minimal)

`UNIT_SWING_TIMER_DELTA` provides the MH/OH swing delta in seconds. v1 renders it
as an optional text field on the off-hand bar (e.g. `+0.21s`), default off. Dual
wielders are the only audience; keep it one font string, no alignment tooling.

### 4.4 Configuration

Configuration follows Blizzard's own patterns, as 4everActionTimeline does
(its ADR-0008): Edit Mode holds the frame, Options holds the rest.

- **Edit Mode** (`EditMode.lua`): the bars are not a registered Edit Mode
  system and never write into Blizzard's layout tables — every code path
  into the Edit Mode manager taints the raid frames' updates on this client
  (timeline probes E3/E6, in game on the same build). While Edit Mode is
  open each bar wears Blizzard's own selection art (blue idle, yellow
  selected, a label), drags and snaps to nearby Edit Mode frames, the other bars and the grid
  (Blizzard's red preview lines, drawn by us), and a click opens the
  settings panel for that hand. Each position is stored per hand and Edit Mode layout
  (`db.positions["<layoutType>:<layoutName>"][hand]`, UIParent top-center units, with
  a `default` entry for migrated forms; schema 3 — the older stack forms migrate at
  init). A layout renamed in session carries its entry to the new name (one
  name left the list and one joined it since the last update). Entries of
  deleted account layouts (type 1) are pruned; character layouts (type 2)
  never are, since the list holds only the current character's own layouts
  and the DB is account-wide. Leaving Edit Mode mid-drag ends the drag and
  stores the position. Outside Edit Mode the bars are click-through.
- **The Edit Mode panel** (`EditModeDialog.lua`): the selected hand's own settings (`db.hands[hand]`) —
  position reset, scale, opacity, width, height, visibility, range feedback
  (every hand) and the queued-attack highlight (main hand only) —
  plus the swing and effect test
  previews that used to sit under the unlocked bars. Built from generic
  templates only (never `EditModeSetting*`), pcall-guarded; no Options
  button (opening Settings needs Edit Mode stepped aside — the taint
  path); a note points at `/4everswingtimer options`.
- **Options** (`Options.lua`, `/4everswingtimer` with a `/everswing`
  alias; `/wst`, `/st` and `/fst` are taken — section 10.2): the bar
  style, flat colors and direction, and the text readouts, under section
  headers. The panel's Defaults button restores `DEFAULTS`.
- Saved account-wide (`## SavedVariables`, not per character). The
  saved-variable global must be a valid Lua identifier:
  declare `## SavedVariables: ForeverSwingTimerDB` — the addon name (TOC) stays
  `4everSwingTimer`, but `4everSwingTimerDB` is not a valid Lua identifier, so the
  DB global is accessed via a name that is.
- Effect previews (`test interrupt|haste|delay|queued`, the Edit Mode
  panel's buttons):
  each reproduces its real event signature on a fake swing scoped to the
  effect's hands - the interrupt restarts the swing (cast reset), the haste
  shortens the swings on all hands (parry UPDATE on melee, dynamic-haste
  rescale on ranged, early landing), the delay replays
  the movement-cancel retry at the ranged swing's landing (the bar
  completes, cannot fire, pulls back ~0.5 s and lands at the retry), the
  queued highlight rides a swinging main-hand bar and clears when the swing
  lands - the landing swing consumes the queue (the queued-state poll is
  held off while it runs). On a live swing the plain treatment fires
  directly; test data never rewrites live state. The plain swing test
  (`test`, the panel's Swing button) skips hands with a real swing in
  flight, and a live START/UPDATE cancels that hand's pending test stop.

### 4.5 Coexistence with the native swing timer

The native bars (`showSwingTimer` CVar / `C_SwingTimer`) exist on Forever. v1
behavior:

- Do not silently change the CVar.
- One-time chat notice when the addon first loads with the native timer enabled:
  native bars detected, command hint to disable them
  (`/console showSwingTimer 0`) or hide the addon bars instead.

## 5. Architecture

```
4everSwingTimer/
├── 4everSwingTimer.toc       multi-flavor Interface lines (section 3), SavedVariables:
│                             ForeverSwingTimerDB, X-Wago/Curse IDs
├── Core.lua                  bootstrap, LibStub acquisition, callback wiring, state
├── Bars.lua                  bar frames, update loop, visual states
├── Options.lua               hand-rolled options panel + slash command
├── Defaults.lua (or table in Core)  default settings + saved-variable migration
├── .pkgmeta                  externals: LibStub, CallbackHandler-1.0,
│                             LibClassicSwingTimerAPI (git tag pin)
├── .github/workflows/release.yml  BigWigs packager v2, tag-triggered
└── LICENSE
```

- Event wiring exactly as the library README prescribes: register the seven
  `UNIT_SWING_TIMER_*` callbacks on one handler frame; a missing library
  (`LibStub("LibClassicSwingTimerAPI", true)` returns nil, or a MINOR below the
  Forever path) makes the addon load inert with a chat message — never an error.
- The addon holds no swing math of its own. All state reads come from
  `UnitSwingTimerInfo("player", hand)` at render time.
- CRLF + tabs, `local` everywhere — match the library repo's conventions.
- Keep the package dependency-free beyond the three externals (LibStub,
  CallbackHandler, the library).

## 6. Flavor-specific constraint handling (UX-facing summary)

Library-level facts the addon must present honestly, not hide:

| Constraint (verified) | Addon behavior |
|---|---|
| Library builds without the parry fix apply parry haste at the next swing, not mid-swing | Bar may overshoot after a player parry on those builds; self-corrects at next START. With the fix the bar re-anchors mid-swing and the teal stack fires at the parry. |
| Weapon-speed changes never rescale an in-flight swing (dynamic-haste rescales do, library beta3+, on successful dynamic-family casts) | UPDATE mid-swing is rare by design; the reason argument (2.3.0-beta1+) classifies the UPDATE outright ("movement" amber, "haste" teal), the reschedule window is only the fallback on builds without it, and the bar follows the new expiry either way. |
| Target tracking unsupported | No target UI at all (non-goal in v1). |
| Secret values in combat | Library-owned concern; the addon never reads `UnitAttackSpeed`/`UnitRangedDamage` directly, so nothing to guard. |
| Off-hand dual-wield anchoring unverified in lib beta | The addon is the natural test rig: if OH never fires on a dual wielder, file upstream; the addon needs no change. |
| Wand users assumed covered by the lib | Addon-agnostic; test with a wand anyway. |

## 7. Verification checklist (in-game)

WoW: Forever (first run on the beta client; rerun on the live client, which
launched 2026-11-04, before the 1.0.0 release):

1. Fresh login: no bars, no errors, native-timer notice only if CVar enabled.
2. Melee dummy: MH bar appears per swing, drains, disappears; cadence matches
   weapon speed; no drift over 20+ swings.
3. Dual wield: both bars, correct labels, delta text optional field sane.
4. Hunter: ranged bar per Auto Shot; strafe mid-shot reschedules once (UPDATE);
   no double-drain; a mid-swing Rapid Fire rescales the shot with the
   teal haste pop (the shortened landing outside the reschedule window).
5. Cast mid-swing (any reset spell, e.g. Flash of Light): CLIPPED flash + restart.
6. Channel/pause-class spells: PAUSED tint, resume or STOP per library.
7. Weapon swap mid-combat: current bar finishes, next START uses new speed.
8. Death + in-place resurrection: bars stop cleanly, next swing starts fresh.
9. Dungeon mid-fight (restricted content): no Lua errors; bars stay accurate
   (the library's payload is plain — §4.5 — so this should be uneventful).
10. Options and placement: every toggle applies live. Edit Mode, per hand:
    all three bars show (a Hidden hand too, parked), each wears Blizzard's
    selection art, drags and snaps independently (also to the other bars)
    and opens its own panel (title names the hand) whose scale, opacity,
    width, height, visibility, range feedback (and queued highlight on the
    main hand only) apply live, with test buttons scoped to that hand and
    rows closing up on off-hand/ranged; Reset position resets that hand
    only. Reload keeps positions (per hand and Edit Mode layout) and
    settings; switching Edit Mode layouts moves each bar to that layout's
    own position; renaming a layout keeps its positions; deleting an
    account layout drops its entry, and logging in on an alt keeps
    another character's layout positions; `/4everswingtimer
    reset` restores the default stack, `reset settings` the defaults, and
    `reset all` both. Bar style, flat colors and direction (addon options)
    apply to every hand. Migration: load a schema 1 and a schema 2
    SavedVariables file - bars keep their place (visible hands first) and
    settings, the lock/unlock fields are gone. BugSack shows no taint
    error after entering and leaving Edit Mode, selecting bars and
    switching layouts (raid frames still update).
11. Library missing/disabled: addon loads inert with its chat notice, no error.
12. Effect previews out of combat: `test interrupt` restarts the fake swing
    (red flash, bar back at the top for a fresh duration), `test haste`
    shortens the swings on all three hands (teal flash, bars re-anchor
    and park at the early landing), `test delay` replays the retry on the ranged bar only
    (amber flash at the swing's landing, bar completes, pulls back and
    lands ~0.5 s later), `test queued` lights mid-swing and clears when the
    swing lands (the landing swing consumes the queue); mid-combat the
    effects fire on the live bar without rewriting its state; `test
    effects` plays one effect per swing window with no double feedback at
    any swing's end. Repro the reload case: reload while a swing is in
    flight, then trigger any effect before a Swing test - the preview must
    still start its fake swing rather than firing on the stale
    active-but-landed bar that pre-beta4 library builds left behind.
13. Stale landing convergence: with a library build older than 2.2.0-beta4
    (whose login seed manufactured an in-flight swing the engine can never
    complete; beta4 parks the seed, and the convergence stays as the
    defense), reload mid-swing - the bar must drain to its end, hold briefly (the
    ranged movement retry needs that window), then park itself within ~1 s
    of the landing: parked fill position, parked text, hidden in the
    "while swinging" visibility mode, no stuck tick at the fill's edge and
    no interrupt flash. A moving Auto Shot must still fire its amber delay
    burst at the re-anchor inside that window. The convergence must also
    happen with nothing on screen - a first login out of combat hides the
    anchor, and a hidden frame receives no OnUpdate, so the
    convergence runs on a C_Timer ticker (SweepStaleLandings), not only the
    update loop: log in fresh, wait, then enter combat - the bars must
    appear already parked correctly.
14. Parked tick at login: log in (or `/reload`) without swinging - in fill
    mode the parked bar sits at "ready" (full) with its tick at the fill's
    right edge, not at the far left; in drain mode it sits empty with the
    tick at the left, matching a normally landed swing's parked state. The
    first swing must find the tick at the correct parked position. Verify on
    a first-time login too (fresh client start, not just `/reload`). The parked pair is
    re-applied on every visibility pass, so the tick must also converge
    after equipment streaming or world entry, not only at the init pass.

(Classic Era and retail 12.x checklist items were dropped with the Forever-only
scope amendment.)

## 8. Distribution

- GitHub repo, tag-triggered BigWigs packager releases to CurseForge and Wago
  (mirror of the library repo's pipeline). License: same as the library.
- Versioning: 1.0.0 at first release if the library's Forever support has gone
  stable by then; 1.0.0-beta1 if shipping against the library beta.
- README: end-user facing, with the constraint table from section 6 as an FAQ.

## 9. Decisions and remaining open items

Resolved (2026-09-28):

| Decision | Outcome |
|---|---|
| Name | `4everSwingTimer`; saved-variable global `ForeverSwingTimerDB` |
| Flavor scope | All flavors (superseded 2026-09-28: **Forever only**, see status note) |
| Library dependency | Embedded via `.pkgmeta` externals, pinned to a tag |
| Options UI | Hand-rolled panel; switch to AceConfig-3.0 only if the panel exceeds ~15 controls or needs search/profiles |

Remaining open (advisory, none block repo creation):

1. ~~CurseForge/Wago name-uniqueness check for `4everSwingTimer`~~ - done:
   the addon is published on both (TOC `X-Curse-Project-ID`, `X-Wago-ID`).
   Original note: do before publishing, not before coding. Known: "ForeverSwingTimer" is taken on GitHub
   (RevoltLive85, single-commit backup repo, no releases — section 10.2);
   `4everSwingTimer` is distinct from it and every listed addon.
2. Bar default style (drain-down recommended) and shipped texture set — decide
   during implementation, both are options anyway.
3. Delta feature in or out of v1: recommendation in, minimal form (one optional
   text field), since dual wielders are the core audience of any swing timer.
4. Slash-command acceptance of a leading digit (`/4everswingtimer`) — verify in
   client; `/everswing` is the fallback alias. `/fst` was withdrawn: it belongs to
   "Minimalistic Weapon swing timer Forever" (section 10.2).

## 10. Design research (2026-09-28): native bar and shipped addons

Sources read from primary material: Blizzard `Blizzard_SwingTimer.lua` + `.xml`
(Gethe/wow-ui-source, `forever` branch, build 1.60.1 / 70009 — the exact code
shipped in the Forever beta client); addon pages/repos as cited. Cross-checked
against the existing analysis in `IMPROVEMENT_PLAN.md` section 5.

### 10.1 Blizzard `Blizzard_SwingTimer` — the actual shipped build

Architecture (from source):

- `SwingTimerManagerFrame` + three per-hand frames (`SwingTimerMainHandFrame`,
  `SwingTimerOffHandFrame`, `SwingTimerRangedFrame`) on
  `EditModeSwingTimerSystemTemplate` + `BottomManagedFrameTemplate` — anchored
  and sized by Edit Mode, parked above the action bar (layoutIndex 9–11).
- Everything is gated on the `showSwingTimer` CVar via `CVarCallbackRegistry`;
  `PLAYER_SWING` itself is registered only when the CVar is on AND a frame is
  actually handling swings — Blizzard does event registration gating by
  weapon-presence + visibility mode.
- Visibility modes (EditMode enum): **Always / InCombat / Hidden**, combat via
  `UnitAffectingCombat("player")`.
- Weapon gating: off-hand frame requires `UnitAttackSpeed` second return > 0;
  ranged frame requires the third return > 0 — the same third-return source the
  library now reads (IMPROVEMENT_PLAN §2), confirmed here in Blizzard's own code.

Visual language (from XML):

- Atlas set `ui-swingtimerbar-*`: `background`, `frame` (border), `pip`, and
  **per-hand fill textures** `filling-mainhand`, `filling-offhand`,
  `filling-ranged` — each hand is a different color in the native bar.
- The bar **fills up** over the swing: `SetValue((swingDuration - remaining) /
  swingDuration)` from 0 at swing start to 1 at impact; a small Pip texture rides
  the leading edge of the fill.
- `TypeLabel` (localized hand name, left) + `TimeLabel` (remaining, `%.1f`,
  right), both `GameFontHighlightSmall`.
- Out-of-range presentation: whole bar alpha 0.4 + red font color, driven by
  `PLAYER_SWING_RANGE_UPDATE` with `C_SwingTimer.IsTargetWithinSwingRange` as
  fallback query on target change. (The event is broken on the beta — §4.4 — so
  today the native out-of-range visual only updates via the query path.)

Behavioral gaps, confirmed from source (matches IMPROVEMENT_PLAN §5): per-swing
re-anchoring only. No cast-reset, no pause, no clip, no parry haste, no
movement-cancel retry, no death handling. **This is the differentiation axis for
4everSwingTimer**: everything the library reconstructs between two swings — cast
resets, pauses, clips, FAILED_QUIET reschedules — the native bar structurally
cannot show. A Blizzard forum thread already asks for native bar customization;
the native bar answers none of it.

Design borrowings for the addon:

- Ship a **"native style" skin** using the client's own `ui-swingtimerbar-*`
  atlases — zero texture shipping cost, guaranteed present on the Forever
  client, instant familiarity. Custom flat styles remain as alternatives.
- **Visibility model = the native three modes** (section 4.2, amended).
- Optional **out-of-range dimming** as a v1.1 candidate. Probe verdict
  (2026-10-14, build 70374, `/4everswingtimer proberange` on the paladin
  AND the hunter; RANGEPROBE lines in the trace SavedVariables): the
  native subsystem is class-dependent - DEAD on the paladin
  (`IsTargetWithinSwingRange` nil with the target in and out of melee
  after `EnableRangeCheck`, the event firing only its two initial pushes),
  ALIVE on the hunter (the query returns real booleans for both hands and
  the event fires on every range transition, third payload arg
  `checksRange` following target validity). The split likely tracks the
  ranged-weapon/Auto Shot context arming the subsystem; untested further.
  The implementation reads the native query first - where it answers it
  is authoritative (hunter probe: agreed with every fallback signal
  sample-for-sample, dead zone exactly MH-in/RGD-out) - and a nil answer
  falls through to the fallback probes (reading nil as out would stick a
  dead-native character's bars dimmed forever): `C_Item.IsItemInRange`
  band items flip cleanly against hostile targets (nil outside the band,
  true inside; the mainline hostile-restriction caveat is answered),
  `C_Spell.IsSpellInRange` reads true/nil, `CheckInteractDistance` real
  booleans. All range probes answer nil (not false) when out of range -
  nil means no answer, not out. Design: arm the native checks when the
  feature is on, poll the target at ~0.2 s (one path covers the live-event
  hunter and the dead-native paladin); melee hands read the native query
  then a class melee-band ability, the ranged hand the native query then
  the class's own ranged attack spell (hunter Auto Shot, wand classes
  Shoot - the only probes that carry the dead zone; band items read
  in-range inside the min range and mask it, as the level-5 hunter run
  showed with the native query nil there), with the 30 yd band item only
  the no-spell last resort; dead zone = melee in + ranged out. The
  hunter has no working melee spell probe - both
  candidates probe-verified useless (Wing Clip nil even at melee, Raptor
  Strike true even at 30+ yd) - so its melee answer is the native query,
  with CheckInteractDistance's duel distance (~9.9 yd, probe-verified
  flipping live on the hunter) as the final generic fallback. Dead targets
  gate to neutral: the second probe run showed the native query and every
  range probe reading nil on a corpse while CheckInteractDistance reads
  in-range. Melee probes (2026-12-20 review): Heroic Strike (warrior),
  Hammer of Justice (paladin), Kick (rogue) and Maul (druid, bear form
  only); a probe the player has not learned falls through. Mages, priests,
  warlocks and shamans have no melee-band targeted spell (Arcane
  Explosion and Holy Nova are self-centred, Earth Shock reads 20 yd), so
  they go straight to the duel distance, called under pcall because
  mainline-era clients restrict CheckInteractDistance in combat (a refusal
  reads as no feedback). The ranged probes are spell IDs (Auto Shot 75,
  Shoot 5019), so localized clients resolve them; English names resolved
  nothing there. Presentation: while a state is active the fill takes the DELAY amber tint,
  applied
  through the base fill funnel so effect tints override the state and
  fade back into it; the state word ("Too far" / "Too close", WHITE with a
  black drop shadow) reads right AFTER the hand name - readable on
  the dark parked-bar background and on the amber fill alike (red
  proved unreadable on the dark background) - and the delta readout
  yields its slot until the state clears. Entering a state plays the interrupt treatment's SHAKE once (the
  PlayShake helper, shared with the interrupt so both use the exact
  animation and ShakeStrengthUI gate): motion is the peripheral catch,
  and the decaying sway reads without resizing the bar - the delay
  anti-pop scaled it, which read unwanted in game. Entry only; clearing
  the state is its own confirmation. The in-game verdict on the iterations: the red
  interrupted ART too flashy, the muted grey art not catchable
  peripherally, the red word alone not working. With "Show label" off
  only the hand name hides - the word is its own text and shows.
- Fill direction stays configurable: default **drain** (classic addon
  convention, what the target audience is used to), with the native-style skin
  defaulting to fill-up to match the client's look.

### 10.2 Market landscape (CurseForge/Wago, download counts as displayed 2026-09-28)

| Addon | Where | Downloads | Key features | Runs on Forever? |
|---|---|---|---|---|
| WeaponSwingTimer (LeftHandedGlove) | CF | 2.2M | Player+target MH/OH, Slam resets, parry haste, hunter YaHT/OneBar shot bars, wand, `/wst` | No — CLEU-based, classic clients |
| WST SixxFix (watchyoursixx) | CF | 4.0M | Hunter-focused: white movement window, retry-timer display, haste-on-next-shot, FD resets, Aimed/Multi cast bars | No |
| WST WarriorQueuing | CF | 107K | HS/Cleave queued coloring, GCD spark 1.5s ahead, off-hand partial progress when not queued | No |
| SwedgeTimer (hypernormalisation) | CF/Wago | 93.4K | WotLK; per-class implementations, latency, GCD, buff/proc tracking, `/st` | No |
| My Swing Timer (Netha) | CF | 80.8K | Classic/SoD/TBC; MH/OH/wand/ranged, options, reset-settings button, updated Sep 2026 | No |
| SuperSwingTimer-WoW | (studied in IMPROVEMENT_PLAN §5) | — | Auto Shot cooldown anchor, latency cache, resync polls, autorepeat guards | No |
| **EllesmereUI v9.2.1** | CF | — | **Forever swing timer module** (the studied PR #2128, shipped): PLAYER_SWING + duration bindings, MH/OH/ranged, queued-attack highlight, Unlock Mode placement, off by default — inside a full UI suite | **Yes** |
| **AppelSwingsForever** | CF | 1.3K | **Skins the native bars**: 4 styles (Retail/Retail Grey/Forever/Vanilla), range checker, melee restarts ranged bar, off-hand only with a real weapon | **Yes** |
| **Minimalistic Weapon swing timer Forever** (Bogarne) | CF | 711 | **Skins the default bars**, `/fst` commands | **Yes** |
| **BetterSwingTimer** (MrGank) | CF | 460 | Standalone Forever bars: gradients, test mode, action-bar swipes, minimap controls, updated Sep 25 2026 | **Yes** |
| ForeverSwingTimer (RevoltLive85) | GitHub | 0 stars, 1 commit | Single-file backup, no release | Yes (negligible) |

Market reading:

- Swing timer demand is proven at scale on classic clients (the two WST lines
  alone exceed 6M downloads) — but none of the incumbents can run on Forever;
  they are CLEU-based classic clients' code.
- The Forever niche already has four shipped competitors, all young and small.
  None is driven by a swing-state reconstruction: AppelSwingsForever and
  Bogarne's addon are native-bar skins, BetterSwingTimer is a fresh standalone,
  EllesmereUI bundles one module inside a full UI replacement.
- Community signals: native swing timers arrived mid-beta (Reddit setup guides),
  CurseForge has a dedicated "forever" flavor tag, and a Blizzard forum thread
  requests bar customization the native UI does not offer.

**Positioning statement for 4everSwingTimer**: the only dedicated, standalone
Forever swing timer driven by mid-cycle swing reconstruction (cast resets,
pauses, clips, FAILED_QUIET reschedules) rather than per-swing re-anchoring —
accurate *between* swings, where the native bar and every current competitor are
wrong by design.

### 10.3 Feature-exchange matrix → design decisions

| Incumbent feature | In 4everSwingTimer? | Rationale |
|---|---|---|
| MH/OH/ranged bars with weapon gating | v1 (already spec'd) | Universal across all incumbents and the native bar. |
| Target swing bars | Deferred | Proven demand (WST's headline feature). Originally "no Forever data source"; amended 2026-10-01: `UNIT_COMBAT` inference is feasible (library findings section 8, shipped by LaryIsland, section 10.4), so the deferral is now on scope and cost, not feasibility; library scope if built (10.5). |
| Hunter "white window" (YaHT) movement state | Partly shipped (1.0.0-beta1) | The "delayed/retry" part shipped as the amber delay treatment on the FAILED_QUIET reschedule, addon-side with no library change; the full white-window model still needs cast-window data the library does not expose yet. |
| Queued-attack coloring (HS/Cleave) | Shipped (1.0.0-beta1) | `C_Spell.IsCurrentSpell` addon-side, probe-verified on the beta (plain booleans, true with Heroic Strike queued); every rank of Heroic Strike, Cleave, Raptor Strike and Maul (the library's `next_melee_spells`; section 10.5). |
| GCD spark (1.5s ahead of swing) | Rejected on Forever; not v1 anywhere | Cooldown timings are secret values in restricted content (§4.2); on classic flavors WeakAuras covers this. |
| Latency compensation (SuperSwingTimer, SwedgeTimer) | Rejected | The library's PLAYER_SWING anchoring is event-accurate; latency math adds complexity for no accuracy gain. |
| Per-class implementations (SwedgeTimer) | Rejected | The library centralizes swing mechanics; class logic in the addon would duplicate it and drift. |
| Minimap button (BetterSwingTimer) | Rejected for v1 | Options panel + slash command suffice. |
| Native-style skin via shipped atlases | Yes — new default skin | Section 10.1. |
| Visibility modes Always/InCombat/Hidden | Yes — section 4.2 amended | Native naming and semantics. |
| Off-hand "real weapon in slot" gating | v1 via library events | The lib only fires off-hand events when dual wielding; AppelSwingsForever discovered the same edge independently. |

### 10.4 Code-level benchmark (2026-10-01)

Five addons read from source (`ref/`, research copies, not shipped):
ForeverSwing, AppelSwingsForever, BetterSwingTimer, LaryIsland's Swing Timer and
WeaponSwingTimer SixxFix. Full write-up: `docs/BENCHMARK.md`. What it changes
here:

- **Positioning confirmed.** Every reference that runs on Forever re-anchors on
  `PLAYER_SWING` or mirrors the native bar that does; none shows a cast reset,
  pause, clip or reschedule before the next swing. The stale/parked-swing
  handling (parked login seed, stale sweep) is not a differentiator - it guards
  against failure modes of the library's own model that raw-event addons never
  have.
- **Enemy swings: first shipped implementation.** LaryIsland infers the
  target's swings from `UNIT_COMBAT` on the player (swing actions only,
  median-of-5 interval learning, dual-wield detection, 40%/20% parry haste).
  Feasibility was not new - the library's findings had reopened it on
  2026-09-25 - but LaryIsland adds mitigations the library plan lacks for its
  documented failure modes: attacker counting from nameplates, tanking/threat
  checks, damage-strength hand assignment. The deferral stands on scope.
- **Nothing new on the native side.** BetterSwingTimer reads the native frames'
  `swingDuration`/`swingEndTime` and calls
  `C_SwingTimer.IsTargetWithinSwingRange`; both are already covered by 10.1. The
  fields hold per-swing re-anchoring only, and the range query/event are dead on
  this build.
- **If profiles ever enter scope** (still a section 2 non-goal): LaryIsland's
  export uses the client's own `C_EncodingUtil` (CBOR + compression + base64,
  non-default values only) - no serializer code to own.

### 10.5 Triage: addon scope vs library scope (2026-10-01)

Every item flagged by the benchmark, checked against LibClassicSwingTimerAPI
at the pinned tag (v2.2.0-beta4, LibStub MINOR 36; line references below are
to `LibClassicSwingTimerAPI.lua` at that tag). Rule applied: swing *state*
belongs to the library (section 2: the addon holds no swing math); the addon
owns presentation and the client-UI queries the library has declined to wrap.

Closed by the library review - no action:

| Item | Finding |
|---|---|
| `PLAYER_SWING` duration secrecy | Probe-verified plain even in restricted content; the library guards it anyway (579-596). Not a probe item. |
| Parry haste (40%/20% rule) | Implemented for the player's own parries via `UNIT_COMBAT`, engine-verified on build 70124 with a 0.65 s event-skew correction (413-476). Target-side parry haste only comes with an enemy model. |
| Swing-reset spell tables (WeaponSwingTimer) | Nothing to import: on Forever any completed cast outside `noreset_swing_spells` resets the swing, and the Classic tables share WeaponSwingTimer's lineage. Slam stays with library IMPROVEMENT_PLAN 6a / M1. |
| Native frame fields, `C_SwingTimer` range API | Rejected (10.1): per-swing re-anchoring only; range query and event dead on this build. |

Addon scope:

| Item | Decision |
|---|---|
| Queued highlight rank coverage | Resolved: `C_Spell.IsCurrentSpell(78)` is false with a higher rank queued (user report against 1.0.0-beta6), so `QUEUED_SPELLS` mirrors the library's full rank list (`next_melee_spells`, v2.3.0). Stays addon-side: the library deferred exposing queue state as public API (library IMPROVEMENT_PLAN). |
| In-chat live swing log (ASF `/asf log`, LST `/lst probe`) | Candidate, low priority: a chat mirror of the existing `trace` capture for user support. |
| Auto Shot clip readout (ASF) | Candidate, low priority, hunter-only: derivable from the library's ranged START times, no library change. |
| Pixel-grid layer (ASF) | Parked unless the native skin shows seams. |
| `C_DurationUtil` engine-timer fill (FS) | Rejected: it would replace only the per-frame `SetValue`. `Bars:OnUpdate` still has to position the tick by hand (`UpdateTickPosition` reads `GetValue()`, unverified against an engine-animated value), render the countdown/speed text and run the stale-landing check, while every library UPDATE, the parked state and test mode would need to re-issue `SetTimerDuration`. FS's main motive - animating a secret duration unread - does not apply: the library hands over plain numbers. Reopen only if the hand-placed tick and per-frame text go away. |
| Profiles / export | Stays a section 2 non-goal; the `C_EncodingUtil` route (10.4) is the reference if that changes. |
| Paladin seal icon (FS) | Parked: aura display, outside the addon's purpose (section 1: render the library's swing state). On Forever its in-combat path reduces to "last seal cast + learned duration" (the by-name probe resolved dark in combat, 2026-10-04), and that fallback cannot see a seal consumed early. |
| Paladin seal-twist marker (WST) | Post-1.0 candidate, low priority: a marker a fixed lead time (WST: 0.4 s) before the main-hand landing, derivable from the library's expiration alone - no aura data, no library change. Paladin-only option, off by default. |

Library scope (to file in the library repo; the addon changes only if the
library's events change):

| Item | Decision |
|---|---|
| Melee swing restarts the ranged reload (ASF claim) | **Resolved 2026-12-16: modeled in the library from v2.3.1 (its Forever hunter release) - a melee swing resets the ranged swing; the addon restarts the ranged bar quietly on that reset (CHANGELOG [Unreleased]).** History: confirmed on the beta (2026-10-14), deferred until launch. The forever-hunter wiki (Forever Beta Changes) and in-game play agree: melee attacks reset the ranged swing timer. It may be a beta bug (intent unclear), so it is not modeled until live behavior settles it. Until then the ranged expiry is wrong after every melee swing on a hunter in melee: on Forever the ranged swing anchors only on `PLAYER_SWING` type 2 (584-641). If it survives launch, the fix belongs in the library (restart ranged on a main-hand anchor while ranged is active), unless the engine fires a type 2 anchor at the reset. |
| Enemy swing inference | Deferred (section 2). Natural home is the library's existing target unit, with `UNIT_COMBAT` already registered (today it drops everything but the player, 648-653). Gate (library open item 10) resolved 2026-10-04 - PLAYER_SWING confirmed player-only; LaryIsland is the reference for the mitigations. |
| Auto Shot windup / cast window (ASF, LST, WST) | Needs the library to expose its internal `autoShotCastTime` (computed at 233 and 1011, not in the public API) before any addon display. Matches the 10.3 white-window row. |
| Other dynamic-haste sources | Already tracked by the library (HASTE_APPLICATION_FINDINGS open item 1): only Slice and Dice rank 1 rescales mid-swing on Forever (1151-1153); the `UNIT_ATTACK_SPEED` rescale is disabled there (676-710). |
| Target-unit events on Forever (found in this review) | `UNIT_SPELLCAST_*` is registered for "target", so a completed mob cast takes the cast-reset path and fires `UNIT_SWING_TIMER_START("target")` from the target-changed seed speed, with no `PLAYER_SWING` anchor behind it (790-799). This addon filters non-player units (`Bars.lua`, the library-callback `Handle`); other consumers see partial target swings. Low priority: gate on Forever or document. |
| `GetRangedBaseSpeed` caches a string (found in this review) | `speed = match` (289) stores the tooltip capture as a string; arithmetic works only through Lua coercion. Wrap in `tonumber`. |
| Mid-combat aura presence via `C_UnitAuras.GetAuraDataBySpellName` (FS seal icon) | Probe-gated lead. The library closed its aura investigation with `GetPlayerAuraBySpellID` nil and `GetAuraDataByIndex` throwing mid-combat (HASTE_APPLICATION_FINDINGS, 2026-09-30); the by-name call was never probed, and FS's code claims it still answers in combat. If it returns presence mid-combat, aura state becomes a library signal again: proc hastes that fire no cast (Flurry), Maelstrom Weapon (IMPROVEMENT_PLAN), Seal of the Crusader. If it returns nil or throws, record it as the last aura call closed. **Resolved 2026-10-04 (build 70205, SwingTestLog capture): verdict 2 - nil mid-combat including at the application instants, full plain data out of combat on the same aura instance; the last aura call closed (HASTE_APPLICATION_FINDINGS 7.1), the NeverSecret API ask the only remaining path.** |
| `UNIT_AURA` change-edge inference (expiry-rescale timing, proc-application confirmation) | Probe-gated lead (2026-10-04): the event fires at every application/removal instant mid-combat while every data read stays dark; removal edges landed within 50 ms of the expected SnD expiry in the B4 capture, applications were simultaneous with their casts. Gated on mid-combat `C_UnitAuras.GetAuraCount` and `GetComboPoints` reads (library HASTE_APPLICATION_FINDINGS 7.1 item 4; SwingTestLog-automated, probe M1_SESSION_SCRIPT B5). If both are dark, the edge alone is too ambiguous; the NeverSecret API ask stays the only aura path. **Evening status (build 70205): `GetAuraCount` does not exist on this client (closed by nonexistence); `GetComboPoints` answered plain POSITIVE values mid-combat in the night session (`CP at-snd 1.000/2.000`, sec=false, auto-logged at the SnD cast instants) - the gate is open and the chain is captured end to end (cast 5837.353, CP 1 -> expected expiry 5846.353 -> fade edge at 0 ms). Implementable as filed; the Flurry half still needs its crit-instant capture. Family: SnD (cast-class, chain validated), Flurry (deterministic crit-trigger - the crit alone is the application signal, edge optional corroboration; capture pending for the engine rule and per-rank factor), Deadly Aspects / Quick Shots - Wowhead-Forever spell 19552 {ranged proc-class: swing-instant candidate generation via PLAYER_SWING type 2, anchor-confirmed within one shot - on-hit procs make the edge alone non-identifying, 2026-10-05 correction; fixed classic 12 s duration expiry, no CP dependency - capture M1_SESSION_SCRIPT B6}.** |

Probes for the next in-game session:

1. ~~High-rank Heroic Strike queued, `C_Spell.IsCurrentSpell(78)` (addon).~~
   Resolved (section 10.5).
2. ~~Melee swing restarts the ranged reload (library).~~ Confirmed on the
   beta (2026-10-14); deferred until launch shows whether it is a beta bug.
   Resolved 2026-12-16: modeled in the library from v2.3.1.
3. ~~Library open item 10, the `PLAYER_SWING` player-only isolation test~~ -
   resolved (2026-10-04 session): no PLAYER_SWING while standing still under melee - player-only confirmed; enemy-swing inference is unblocked (still deferred on scope).
4. Slice and Dice rank 2 (6774) haste factor (library, already listed).
5. Slam (already in M1).
6. ~~`C_UnitAuras.GetAuraDataBySpellName("player", "<buff name>", "HELPFUL")` mid-combat aura presence~~ -
   mid-combat with a known buff up (Slice and Dice, Devotion Aura or a seal),
   in open world: presence returned, nil, or throw - and whether its
   `expirationTime` is secret (library; reopens or closes aura presence).
   Probe script and verdict taxonomy: library docs/M1_SESSION_SCRIPT.md B4.
   RESOLVED (2026-10-04, build 70205, SwingTestLog capture): verdict 2 -
   nil mid-combat, including at the aura's application instants; full plain
   data out of combat on the same aura instance. The last aura call closed
   (library HASTE_APPLICATION_FINDINGS 7.1); the NeverSecret API ask is
7. ~~`C_UnitAuras.GetAuraCount` and `GetComboPoints` mid-combat~~ -
   resolved (2026-10-04 night, build 70205): `GetAuraCount` does not
   exist on this client (closed by nonexistence); `GetComboPoints` answers
   plain POSITIVE values mid-combat (`CP at-snd 1.000/2.000`, sec=false,
   auto-logged at the SnD cast instants) - the gate is open and the
   edge-inference chain is validated end to end mid-combat: cast 5837.353
   with CP 1 -> 9 s duration (9+3(n-1), engine-verified) -> expected
   expiry 5846.353 -> fade edge at 5846.353 exactly. Implementable per
   library HASTE_APPLICATION_FINDINGS 7.1 item 4; the Flurry half still
   needs its crit-instant capture.
8. Deadly Aspects (Wowhead-Forever spell 19552, classic-era Quick
   Shots) - the hunter Improved Aspect of the Hawk proc: ranged
   proc-class dynamic haste, the third edge-inference family member
   and the easiest expiry. Its application is only a CANDIDATE -
   any on-hit effect (enchants, trinket procs) produces aura-gain
   edges at swing instants, so swing+edge does not identify the
   proc (2026-10-05 correction); the next PLAYER_SWING anchor's
   plain speed settles the candidate within one shot (hasted =
   real, unchanged = revert), with the fade edge at the expected
   expiry as the temporal cross-check. Fixed classic 12 s duration,
   no combo-point dependency. SwingTestLog captures it with no tool
   change (M1_SESSION_SCRIPT B6, which now also measures the
   false-candidate rate, and logs UNIT_ATTACK_SPEED - the ATKSPEED
   lines have confirmed the fire at dynamic application AND expiry
   instants (2026-10-05, build 70205, double-fire per change - dedupe);
   the remaining question is the ranged-proc case, which this hunter
   session settles; it also covers probe 2 (melee restarts ranged)
   and the SPEC 7 item 4 checks.

## 11. Roadmap and sequencing (decided 2026-09-28)

Status 2026-12-16: M1-M4 done (betas 1-7 shipped on CurseForge/Wago beta
channels); the game is live since 2026-11-04 and the library pin is the
stable v2.3.1 tag. M5 remains: a live-client pass of section 7, then the
1.0.0 tag.

Two tracks, one dependency: the addon embeds the library, so the library's
stability gates the addon's GA — but not its development.

| # | Milestone | Blocks / parallel | Exit criteria |
|---|---|---|---|
| M1 | **One combined in-game session** — library §8.9 remainders (Forever dual-wield off-hand, wand, Classic Era regression + Era death-reset) AND IMPROVEMENT_PLAN §6 probes (Slam cast events with/without Improved Slam, Maelstrom Weapon aura ID) | Needs play time only; no code first | All four lib checklist items green; Slam/Maelstrom verdicts recorded; if verified, table changes applied as `2.2.0-beta3` |
| M2 | **Library 2.2.0 stable** — release prep (MINOR + `## Version` bump, `[Unreleased]` → versioned), tag, three-platform release | After M1 | Tag pushed, CurseForge/Wago/GitHub live; downstream consumers unblocked |
| M3 | **Addon scaffold + v1** — repo, TOC/pkgmeta, Core/Bars/Options per section 5, v1 features per section 4 | Parallel with M1/M2 — pure code, no game needed; embed lib pinned to the newest tag available | Loads inert with library missing; `luac -p` clean; test-bars button works on any client |
| M4 | **Addon beta on Forever** — spec §7 items 1–11; doubles as the rig for any lib remainder | After M3; benefits from M1's session learnings | Checklist green, no Lua errors; ship `1.0.0-beta1` to CurseForge/Wago beta channels |
| M5 | **Addon 1.0.0 GA** — name-uniqueness check, README + FAQ (constraint table), stable lib pin, tag/release | After M2 + M4 | `4everSwingTimer 1.0.0` on CurseForge/Wago against lib 2.2.0 stable |

Sequencing rationale:

- **The session (M1) is the scarce resource** — it needs the beta client and play
  time, so everything probe-dependent is bundled into it: the four remaining
  library checklist items and the two Classic+ spell candidates (Slam matters
  most: it is a Forever-warrior core spell, and a wrong reset there undercuts the
  addon's entire mid-cycle-accuracy positioning).
- **Ship the library stable before the addon GA.** The library has real
  downstream consumers on the tag pipeline, and the addon's packaging pins a
  library tag — a stable pin at GA beats a beta pin.
- **Develop the addon now anyway** (M3). Nothing in the scaffold needs the game,
  and the lib beta is sufficient to build against. Shipping the addon as
  `1.0.0-beta1` before lib stable is accepted — beta channel, small audience,
  and it is the fastest route to real Forever feedback (including the
  dual-wield and wand data the library still wants).
- **Forever timing pressure**: four competitors already shipped and the client
  is in live beta — the window where "the accurate swing timer" is unclaimed is
  open but not indefinite. M1–M4 should complete inside the beta period.

Explicitly deferred past this cycle (no re-litigating): library Phase 3 (classic
ranged accuracy via Auto Shot cooldown), the BCC divergence-guard probe, and the
addon v1.1 candidates (ranged delayed/retry tint, queued-attack coloring,
out-of-range dimming) plus target bars (deferred, section 10.3). Status
2026-10-01: the delayed/retry tint and queued-attack coloring shipped early in
1.0.0-beta1; out-of-range dimming stays blocked upstream (10.1); target bars
stay deferred, now on scope rather than feasibility (10.4).
