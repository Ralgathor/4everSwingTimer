# 4everSwingTimer

Swing timer bars for **WoW: Forever** — main-hand, off-hand and ranged,
each its own moveable bar.

Unlike skins of the game's built-in swing timer, 4everSwingTimer is driven by
[LibClassicSwingTimerAPI](https://github.com/Ralgathor/LibClassicSwingTimerAPI),
which reconstructs your swing cycle instead of just re-anchoring at each swing.
That means the bars also show what happens *between* swings:

- cast-completion swing resets (the bar turns red and shakes, like the
  game's interrupted cast bar, then restarts),
- parry-hasted early landings and ranged haste procs (the bar pops with a teal glow),
- queued next-melee abilities (Heroic Strike, Cleave, Raptor Strike, Maul) -
  the main-hand fill takes the cast bar's yellow and the tick lights up with
  a glow while one is queued (both bar styles),
- paused swings (desaturated, dimmed),
- clipped swings,
- movement-cancelled Auto Shot reschedules,
- the main-hand / off-hand swing delta for dual wielders.

The library ships embedded — no separate installation needed.

## Bars

| Bar | Shown for |
|---|---|
| Main Hand | melee auto-attacks |
| Off Hand | dual wielding |
| Ranged | Auto Shot / wand |

Visibility modes (like the game's own swing timer): *While swinging*, *In
combat*, *Always* (when the hand has a weapon equipped), or *Hidden*. Bar style: *Native*
(reuses the game's own swing timer art) or *Flat* (plain colored bars, with
curated palettes chosen so the queued/interrupt/delay/haste colors always
read).

## Commands

| Command | Action |
|---|---|
| `/4everswingtimer` (alias `/everswing`) | open settings, or run a subcommand |
| `/4everswingtimer test` | animate a fake 2.0s swing on all enabled bars (a hand with a real swing running keeps it) |
| `... test interrupt` / `haste` / `delay` / `queued` | trigger any effect on demand (replayed on a fake swing when none is running) |
| `... test effects` | play all effects in sequence |
| `... reset` | reset every bar position for the current Edit Mode layout |
| `... reset settings` / `... reset all` | reset every setting to its default / settings and positions |

Each bar is placed in **Edit Mode**: open Edit Mode (Esc), drag a bar (it
snaps to the game's own frames, the other bars and the grid), and click it for its panel —
scale, opacity, width, height, visibility and range feedback (all per hand, plus the queued-attack highlight on the main hand); bar style, colors and direction are in the addon options,
plus the test previews. The position is remembered per Edit Mode layout.

Settings are shared by all your characters and also available under Game
Settings > Addons.

## The game's own swing timer

WoW: Forever ships its own swing timer bars (`showSwingTimer`). If both are
enabled you will see two sets of bars. To keep only these:

```
/console showSwingTimer 0
```

You will get a one-time chat hint about this if the native bars are on.

## FAQ

**The bar finished early after I parried an attack.** That is the parry-haste
feedback: the engine shortened your swing mid-flight (no addon-facing parry API
exists on WoW: Forever; a request is filed with Blizzard), the swing landed
early and the bar popped with a teal glow at the re-anchor. Before that pop
the bar still showed the un-hasted time - the addon cannot see the parry
itself, only the early landing, which is why the signal arrives when the swing
lands. A mid-swing haste proc produces the same pop.

**I changed weapons and the current bar kept the old speed.** On WoW: Forever
the engine applies new weapon speeds at the next swing, so an in-flight swing is
never rescaled. The next swing starts with the new speed.

**No off-hand bar?** You need a weapon in both hands. **No ranged bar?** Equip a
ranged weapon (bow, gun, crossbow, thrown or wand) and start Auto Shot.
Librams, idols and totems sit in the same slot but never get a bar.

**Target swing timer?** WoW: Forever provides no API for target swings, so
there is nothing to show — the addon is player-only on purpose.

## Requirements

- WoW: Forever (live since November 4, 2026; interface 16000+).

## Development

Design spec, verification checklist and roadmap: `docs/SPEC.md`. The addon holds
no swing math of its own — everything comes from the library's
`UNIT_SWING_TIMER_*` events; the bars only compute `expirationTime - now`.

License: GPLv3 (see `LICENSE`), same as the library.
