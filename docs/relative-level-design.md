# Raise Level By and Restore Saved Level

Status: contract, 2026-10-26 (#297). Owner's request: when motion is sensed,
raise two lamps by 30 points over their current level; 5 minutes after motion
stops, return them to their original level. Control4 programming decides
when (the north star of #280); the Hue Light driver supplies two primitives
that stock programming lacks. Owner's choices: +N points (not × 1.N), and
driver commands (not variable arithmetic in Composer).

## 1. The commands (Hue Light devices: lights, zone lights and room lights)

Programming commands in `src/hue_light/driver.xml` `<commands>`, which Composer
lists under the device in Programming. Ids and names never change once
released:

| Command | Params | Does |
| --- | --- | --- |
| `Raise Level By` | `Points`: RANGED_INTEGER 1–100, default 30; `Ramp (ms)`: RANGED_INTEGER 0–60000, default 1000 | If no level is saved: saves the current level (0 when off) and the time. Then sets the level to min(100, saved + Points) with that ramp. A second Raise while a level is saved raises from the **saved** level again (idempotent: the lamp never climbs). If the lamp stands neither at the last Raise's target nor at the saved level (someone changed it since), that level is the new starting point: the old saved level is dropped and the current one saved, so a Raise never lowers a lamp turned up by hand. |
| `Restore Saved Level` | `Ramp (ms)`: as above | If a level is saved and the lamp still stands at the level the last Raise set (within 1 point; the light's reported level): ramps back to the saved level (off when it was 0) and forgets it. If someone changed the lamp since (any other level, or off): leaves the lamp alone and forgets the saved level. With nothing saved: does nothing. |

Every outcome writes one line to `Last Action` (for example "Raised from 40 %
to 70 % (saved 40 %)", "Restored to 40 %", "Not restored: changed to 55 % since
the raise; saved level forgotten", "Nothing to restore").

## 2. Rules

- The saved level and the raised target persist (`PersistSetValue`) across a
  driver restart or update; a Director restart in between keeps them.
- Raise and Restore go through the device's normal command path to the
  bridge (the same messages as the slider), so queueing, coalescing and the
  bridge's rate limits apply unchanged.
- A device the bridge marks gone or unbound refuses both, saying so in
  `Last Action`, and keeps the saved level.
- No change to the light_v2 proxy, its `<capabilities>` or its connections:
  no reboot.
- Never automatic: only programming (or Composer's command list) calls them.

### 2.1 Late reports of the driver's own commands (2026-12-26, #654)

The bridge reports a command's target once, in order, and on the house about
a second late when two lights move at once (1.1 s, build 797). A quick Raise,
Restore, Raise, Restore therefore meets the reports of the commands before
it. Rules:

- **Where the light heads counts.** Raise and Restore take the light to be at
  the level the last brightness command heads for while its ramp runs, and
  also after the ramp's time while the bridge has not confirmed it (until the
  fallback, ramp + 1 s). A Raise during or just after a Restore's fade to off
  saves off, not the level the light is passing through.
- **An earlier command's report is not a change.** For 3 s after it was sent
  (`ECHO_MS`), a report whose own level, or off, matches an earlier brightness
  command of the driver's, and not the running one, is that command's late
  report, as long as the running command's own report has not come yet. It
  is held back: it ends no ramp, does not reach the cache or the proxy, and
  Raise and Restore never read it as the light's level. A newer report or a
  newer command replaces it. A report that carries only "on" takes its level
  from the cache and is never taken for a late one.
- **A real change by hand still wins.** A level no command of the driver's
  asked for goes through at once, as before (§1). A change to exactly an
  earlier command's level within those 3 s is held, and becomes the light's
  level when nothing follows it before the fallback (the bridge's word beats a
  guess), at most ramp + 1 s late. After the running command's own report a
  matching report is somebody's change at once. A person switching off just
  as a Restore to off would have does no harm: the light ends off either way.
- The rule sits in the light's one path for reports (`hold_back`), so it holds
  for every brightness command, keypads included: On, Off, On at a keypad
  used to drop the last On when the first one's report came during the ramp
  to off. The GPU keypad sim models it (`--bug echo654` is the old way).
- The Hue Scene driver keeps no saved level (it has no Raise or Restore), so
  this applies to Hue Light devices only.

### 2.2 A room's lamp reported mid-fade (2026-12-26, #657)

A room's or zone's level is the average of its lamps. Read from the bridge
on the house (build 801, four lamps, a Raise from off to 20 % over 1.5 s):
three lamps at 20.16 %, one at 7.51 %, so the room at 17 %; two
minutes later (121 s) the bridge had the fourth at 20.16 % as well, with no
command in between. It had kept a level
that lamp passed during the fade. The Restore in between was refused as
"changed to 17 %". Rules, for a zone or room light only:

- **A level inside the driver's own fade is not a change.** A reported level
  more than a point inside the span the command fades through (from the level
  the light showed, widened by the commands of the 3 s before it, to the
  target) that arrives by 3 s after the fade's time (`ECHO_MS`) is taken by
  Raise and Restore as the command's target.
- **The tile shows the bridge's word.** The level still goes to the cache and
  the proxy, and is put right when the bridge corrects it. Only Raise and
  Restore read past it.
- **It ends** with a report of any other level, or with the next brightness
  command, hold or stop. An off, a level outside the span and any level after
  the window are somebody's change, as before.
- **Accepted:** a person, a Hue switch or a Hue scene that sets the room to a
  level inside the span within those 3 s is not told apart: the next Restore
  puts the room back over it.
- A single light keeps the old rule: this was only ever seen in an average.

## 3. The house setup (owner, 2026-10-26)

- The motion device (the MotionAware area) gets `Occupancy Hold Time (s)` =
  300, so "stops sensing motion" fires 5 minutes after the last motion.
- When it senses motion: both Foyer lamps `Raise Level By` 30.
- When it stops sensing motion: both `Restore Saved Level`.

## 4. Files

| Files | Owner |
| --- | --- |
| `src/hue_light/driver.lua`, `src/hue_light/driver.xml`, `tests/spec/light_driver_spec.lua` (or a new `tests/spec/light_relative_level_spec.lua`) | agent **light** |
| `src/hue_light/www/documentation.html`, the Hue Light chapter of `src/hue_bridge/www/documentation.html` (a short section and the quick reference), `docs/composer-checklist.md` (a step for the house setup above) | agent **docs** |
| `CHANGELOG.md`, `docs/README.md`, this file | coordinator |
