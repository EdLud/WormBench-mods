# WormBench shared helpers

Declare the dependency in your bundle's `mod.toml`:

```toml
dependencies = ["wf.sdk"]
```

Then import the public helper:

```lua
local sprites = require("wf-lib/px_sprite_builder")
```

`sprites.PX_POSTURE` and `sprites.PX_HANDS` name the library's artwork.
Use them in `worm_sprites` and `hold.hand`; your weapon's sheet remains relative
to your own mod. `sprites.flight(ctx, { weapon = ctx.id, sheet = "sprites/my.png",
anim = "track" })` draws a turning actor over your native missile. Register
your sheet through `wa.weapons.replace`'s `sprites` field first.

The helper also exposes `cyclical_frame`, `track_angle`, `rotation_turn` and
`spin_turn`, preserving the PX port's existing calculations.

`require("wf-lib/holds")` returns the posture/hand data directly.
`require("wf-lib/shared")` returns `{ sprites = ..., holds = ... }`.
`require("wf-lib/parkour").new()` returns a movement callback
for `wa.on.worm_message` (frame finish, jump and jump-up). It implements the
shared wall-jump/bunny-hop movement and cooldowns; the caller chooses when it
is active. The Utilities global option and PX inventory utility both use it.
`new{ wall_jump = 6, carry_speed = false }` sets the wall kick's strength
(2 when left out) and kicks at a fixed speed instead of adding the worm's own
speed, as the Random Race add-on does.
`air_input(worm, msg)` identifies its airborne jump inputs. Controllers share
Parkour cooldowns and deduplicate inputs/frames within the match, so enabling
both forms can't apply a movement input twice.

`require("wf-lib/own_time")` counts a worm's own frames under `worm.time_scale`
(Bullet Time's). A `FRAME_FINISH` hook runs once a world frame: what it does
once a frame of the worm's (a push, a damping, a timer) it repeats
`own_time.frames(worm)` times, an integer with the fraction carried, and a
speed it hands the worm from something on the world's time it divides by
`own_time.scale(worm)`. Both are 1 for a worm at the world's pace.

`require("wf-lib/view")` is this machine's camera, for draw code that skips
what's off screen. `view.box(margin)` (in `wa.on.draw` and `wa.on.hud` only)
returns the left, top, right and bottom of the world the screen shows, grown by
`margin` pixels, or nil before the first frame, when the caller draws
everything. Size the margin to the largest thing a point draws, so nothing
pops in at the edges on maps of any size.

`require("wf-lib/cpu/kinds")` and `require("wf-lib/cpu/aim")` are for a pack
that plays computer teams' turns (`wa.cpu`, a DLL newer than 1.0.0).
`kinds.classify(wa.weapons.data(id))` says how a worm fires the weapon:
`"throw"`, `"drop"`, `"gun"`, `"spray"`, `"strike"`, `"melee"`, or nil when it
has no shot to aim. `kinds.launch(data)` gives a thrown weapon's top speed,
charging, gravity, wind and fuse. For a target, `aim.cases(shot, from, to)`
lists the flight times or angles to try, and
`aim.evaluate(shot, env, from, to, case, wa.land.trace)` gives the aim, power
and charging frames a worm can give one, with where the shot ends. Core
utilities' CPU teams (`features/cpu_teams.lua`) plays a whole turn with them.

These are public helpers, separate from Highlander's internal match state.
Module tables and private globals are separate for each consuming bundle.

`require("wf-lib/tooltip")` is the weapon tooltip: one window in WA's medium font
at the bottom right, over the utility tray's place, bordered in the active team's colour
and seen by that team's coalition. WormBench fades it out while WA's weapon
panel is open.

```lua
local tooltip = require("wf-lib/tooltip")
-- While the turn's worm holds the weapon, every frame: its settings, or nil.
tooltip.hint("my.weapon", function(worm) return "My Weapon: " .. mode .. "\n+ next mode" end)
-- Something that just happened, for three seconds (or `seconds`) of the turn.
tooltip.notice(worm, "No space to launch!")
-- A weapon that draws its own bar over the utility tray lifts its tooltip above it.
tooltip.hint("my.vehicle", reader, { y = -77 })
```

The tooltip's `y` defaults to -57, its bottom 57 pixels above the screen's
bottom: 4 over the utility tray, so a tray sliding in never moves it. A hint's
`{ y = ... }` sets it for that weapon (the Helicopter's dash bar uses -77).

`\n` breaks lines. Run both from simulation callbacks. With an engine older
than `wa.hud.window`, the text goes to WA's top banner instead, on one line.

Every selected bundle's dependency closure is frozen for online games and
replays. Replay imports use the recorded files rather than the installed SDK.
Relative imports inside a library resolve within that library. A consumer can
import only names explicitly exported by its declared dependencies.

Library authors declare `[exports]` as public name to local Lua entry mappings.
An optional `asset_namespace = "wf-lib/name"` exposes library-owned assets to
dependents with qualified paths such as `wf-lib/name/sprites/hand.png`. Sprite
settings come from the library manifest. Paths stay inside the named provider.

Make your own mod directly under `WormBench/Mods/`; `Mods/wf-lib/` belongs to
the catalogue's installs.

`require("wf-lib/lightning")` is Project X's Lightning Strike. Declare
`lightning.SPRITES` and `lightning.SOUNDS` (a weapon's `sprites` and `sounds`,
or `wa.assets.load`), call `lightning.setup()` once to draw your strikes, then
from a simulation callback:

```lua
lightning.strike{ x = 300, y = 200, side = 1, owner = worm, effects = true }
```

The bolt comes down to (x, y) at 30 degrees, from the left with `side` 1 and
from the right with -1. It warns for 150 frames, then strikes: it heals
worms on its line by 25, revives graves at `revive_health` (10), starts mines
and hits crates and oil drums. With `effects = false` it only lights up and
thunders. `owner` is a worm or `"none"`; the thunder plays at `thunder_on`,
else where the bolt lands.

`lightning.extend{ beam, before_hit, heals, revived, after_hit }` adds what
your own objects need: `beam(sx, sy, dx, dy, ex, ey, hit)` returns where the
beam stops instead, `heals(worm)` returning false spares a worm, `revived(worm)`
hears a revive, and `after_hit(s, struck)` gets a test for what is on the line.
Each mod that imports it has its own strikes and hooks.

`lightning.gfx().draw_cloud(puffs, x, y, power, reach, spread, style)` draws
the storm cloud lit by a light at (x, y) (draw callbacks). Each puff has `x`,
`y`, `size` and `alpha`; `style` sets `depth`, `dark = { r, g, b }` and
`alpha`. `lightning.flash(s)` is a strike's brightness, 0 to 1.

`require("wf-lib/px_hold_art")` is reddaz's held art for WA's firing poses
(0x6A/0x6B), moved here from px.fire_seq. The engine's `hold` draws a gun while
the worm aims, and with `keep_while_firing = true` through the firing poses too,
every round of a burst included. For a weapon that leaves it off,
`hold_art.add{ weapon, sheet, size, ... }` draws the same gun in the firing
poses with the hold's placement keys. Add the sheet to the weapon's `sprites`
too. `firing_sheet` is drawn in place of
`sheet` in WA's firing state; px.fire_seq's README lists the other keys (the
hand, animated frames, a flash sheet around marked shots).

## Effect helpers (`wf-lib/effects/*`)

reddaz's port of Project X's effect manager, trail and custom explosion. They
were the `effects.sdk` pack until wf.sdk 0.4.0, which replaces it: a bundle
that used it declares `dependencies = ["wf.sdk"]` and keeps its `require`
names.

```lua
local trail = require("wf-lib/effects/trail")
local fx = require("wf-lib/effects/px_effects")

trail.install()
fx.install({ trail = true })

wa.weapons.replace({
  sprites = { "sprites/my_bullet", trail.BEAM, trail.GLOW,
    fx.SPARK, fx.BLOB, fx.SMOKE },
})
```

The effect manager's spark, glow and smoke sheets are wf.sdk's too. A consumer
can override `spark`, `blob` or `smoke` in `fx.install` with its own paths.

### Who draws what

`fx.install` registers one draw callback per caller and paints the effects that
caller created, which is why a bundle must call it from every component that
makes effects (`wa._mod` is the component's id). A bundle that installs once
from its first weapon is still fine: an effect made by another component of the
same bundle is assigned to that installer and logged once. Without that, an
effect with no callback isn't an error, it is simply invisible.

`trail.BEAM` and `trail.GLOW` are qualified `wf-lib/px/sprites/px_effects/...`
asset paths. Put both in the component's `sprites` table; the engine resolves
them from wf.sdk's `asset_namespace`.

### Owners

The hidden driver actor that runs a trail or effect needs a real owner;
`wa.actors.spawn` refuses a zero handle. Event fields such as `ev.worm` can be
one (a zero handle is still a truthy userdata), so `trail.add` and the effect
manager fall back to the turn's worm, and skip the effect when there's no turn worm either.

### Trail

`effects/trail.lua` is PX's `SetTrail` effect: one ribbon per round, sampled in
game frames.

- At most `max` points, one every `every` frames while the round moves; the
  oldest drops past the cap.
- `noise` (pixels) jitters each point along the ribbon's own normal from a fixed
  257-entry table, so the wobble is identical on every peer: 0 is the straight
  ribbon, 4 to 9 reads as electricity. `rainbow = true` (or `{ speed, offset }`)
  cycles the hue along the ribbon and with the simulation clock, PX's
  `SetRainbowMode`.
- It draws a sharp core (`core_w`) and a wider glow (`glow_w`). PX's widths are
  half-widths; this module stores the doubled full widths `wa.draw.ribbon`
  wants.
- When the round disappears, the ribbon sheds one point every `vanish` frames
  from the oldest end.
- `trail.sample(id, x, y, vx, vy)` is the fill for a Lua actor; WA missiles are
  sampled from `trail.install`'s own frame callback.

### Modules

- `effects/trail.lua` — PX's effect-manager trail; one trail per round, sampled in
  game frames from a WA missile or a Lua actor and drawn with `wa.draw.ribbon`.
- `effects/px_effects.lua` — PX's effect manager: reach arcs, the electric
  explosion, spark, glow, smoke, rings, emitters and crater. Its spark, glow
  and smoke sheets are SDK-owned; a consumer can override them in
  `fx.install`.
  `fx.ring`/`fx.thin_spin` widths are full `wa.draw.ribbon` widths: PX's half
  widths are doubled in the module, and the `core_w`/`glow_w` overrides are
  full widths too. Small rings floor the core (and thin-spin maximum) at 6.4 px
  full, about 2 px visible through the beam texture, so tiny saws stay legible.
  The burst's `thickness` is PX's half-width for the sharp pass (0.9x) and the
  glow (1x); a `core` half-width in px (at least 1.25) sets the sharp pass
  instead. The stock blast draws over the `EFFECTS` band, so in `effect` mode a
  burst there shows only after the boom; `fx.install{ depth = { burst =
  wa.depth.FRONT } }` draws it over the worms.
- `effects/custom_explosion.lua` - PX's non-electric `do_custom_explosion`:
  falloff damage, push, crater and one effect burst. Call it from `on_explode`
  after zeroing the record's own `explosion.power`. The radial damage goes
  through `wa.world.blast`, PX's `Env->Objs` walk, so worms, mines, crates,
  drums, missiles, arrows and Lua actors whose `body.hit_by` takes blasts are
  all hit; a 0 HP worm WA hasn't started killing gets the same falloff and
  push by hand because the engine leaves it out. `kind = "taze"` (or a
  bundle's own kind) names the hit the recipients read, otherwise it is a
  plain blast. The electric variant stays in `px.electric` because it also
  tazes and chains.

### Rainbow

`burst`, `arc`, `spark`, `glow`, `ring`, the emitter's `trail` and the trail
module itself take `rainbow = true` or `rainbow = { speed, offset }`, PX's
`SetRainbowMode` / `CalculateRainbow`. The hue comes from `HueToRGBLocal`
(centred at 180, so the colour never goes black) and the clock is the
simulation's own frame counter, never a draw callback's: two peers tint the
same frame the same way. `fx.emitter` propagates its own `rainbow` to whichever
parts don't set one, which is what PX's single manager switch does.

### Emitter

`fx.emitter(o)` is PX's `CEffectManager` as a live actor: a hidden driver that
draws a spark, a glow, short reach bolts and optionally a ring and a ribbon at
one point.

```lua
local e = fx.emitter{
  x = ev.worm.x, y = ev.worm.y, owner = ev.worm, preset = "electric",
  follow = function() return m.x, m.y, m.vx, m.vy end,
  ring = { radius = 26, segments = 22, noise = 0.9, speed = 0.07,
    ellipse = { 1.2, 0.45 }, r = 160, g = 200, b = 255 },
  trail = false,
}
```

- `preset` is `"electric"` (`createElectricImpact`) or `"thunder"` (the mine's
  thunder in `px_electric`, one long bolt from below). Every part takes the same
  keys as `fx.arc`, `fx.ring` and `fx.trail`, so a preset is only a starting
  table. A part may also be a plain flag: `spark = true` means "on with the
  preset's numbers" (any non-table override is ignored), and `trail = false`
  turns the emitter's own ribbon off. Only a table overrides fields.
- `follow` is the anchor: return `x, y, vx, vy` each frame, or nothing when the
  thing it rides is gone, which ends the emitter. `move_to(x, y)` moves it by
  hand, `reach_to(x, y)` adds one bolt, `burst{...}` bursts and removes it.
- `ring` is an `fx.ring` around the same point. `ellipse = { x, y }` bends it
  (PX's `circumference`/`circumferenceSin`): 1.2 x 0.45 is the lens a railgun
  travels in. The ring rides the emitter when it has no `follow` of its own.
- `ring.track = true` points the bend along the owner's heading
  (`wa.math.atan(vy, vx)`), so a lens ring faces where the round is going: the
  long axis is `x` of the ellipse. `ring.angle` then becomes an offset from that
  heading, and `ring.speed` isn't applied, because the heading is written every
  frame and a spin couldn't accumulate. A ring whose owner has no velocity (a
  muzzle emitter moved by `move_to`) keeps its own angle and spins.
- `rainbow`, `ring.rainbow`, `trail.rainbow` as above. `trail = false` keeps the
  emitter's own ribbon off; the trail module is normally the round's job.

The emitter is turn based like everything else in a bundle: one per weapon is
enough, since only the turn's worm aims or fires. Everything the module makes
shares one hidden driver (a refcounted actor per match, not per effect), so PX's
red saw, which wants three rings on one object, is three `fx.emitter` calls with
three radii, and it costs three tables and no extra actor. A muzzle emitter moves from
`wa.on.body_move` (`worm.aim` and `worm.facing` give the fire angle, PX's
`curDist` the offset), and `on_fire` hands it to the missile WA built.
