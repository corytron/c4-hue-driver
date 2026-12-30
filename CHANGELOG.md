# Changelog

Every release of the Hue Bridge, Hue Light, Hue Scene, (from 1.1) Hue
Motion Sensor and (from 2.0) Hue Sync Box drivers, newest first, with what changed since the release
before it, written for the people who install and use them. A version X.Y is
the GitHub release tagged `vX.Y` and has its own name, which every build of
it keeps. A version can be published as several builds: the build number is
the commit count of the released commit and the Driver Version that Composer
shows on every device, and a newer build of a version replaces the files of
its release. Unreleased collects what the next release changes. Prereleases
for testers (X.Y-beta.N), development builds and builds installed only for
tests are not listed; what a prerelease brought is in the release that
follows it.

## Unreleased

### Added
- The Hue Bridge lists Hue's entertainment areas, the lamps the Hue app
  sets up for light sync with a TV, a PC screen or music, on a new
  Entertainment Areas row: each area with the number of its lamps, and
  which areas something syncs to, for example `Living Room TV (5 lamps,
  syncing: another app) | Office (3 lamps)`. Two new events on the Hue
  Bridge, Sync Started and Sync Stopped, let programming act when a sync
  to an area starts or stops, whatever runs it (a Hue Play HDMI Sync Box
  or one of Hue's Sync apps); Last Action names the area (#514).
- A new Hue Bridge property, After A Sync Ends. With `Put the lights
  back`, the default, the bridge fades every lamp that synced back to the
  state it had just before the sync, a few seconds after it ends, whatever
  was asked of it during the sync (a command given in the last seconds
  before the sync ends is applied); with `As Hue decides` it leaves them as
  Hue's own setting for the area leaves them. Hue's setting is never
  changed (#514, #602).
- A fifth driver, Hue Sync Box (`hue_syncbox.c4z`), a beta during 2.0, for
  the Hue Play HDMI Sync Boxes linked to a Hue bridge: the original box,
  the 8K box and the one-input 4K box of 2026. Each box is a Control4 HDMI
  switch, added from Composer's Items pane in the TV's room. In this beta
  the device pairs with its box (Pair Sync Box, then a hand on the box's
  button), checks at every start that the box at the address is the
  paired one, follows the box to a new address once it proves its id
  there, and shows the box's name, model, firmware, id and address, what
  it syncs and to which entertainment area, its inputs, its own link to
  the Hue bridge, what it switches by itself, and how it is wired: in
  line, behind a receiver or from a receiver's second output. It goes
  offline after 5 minutes without an answer from the box. Diagnostics and
  Forget Pairing complete it (#534, #514).
- The Hue Sync Box device switches its box with the room, in each of the
  three wirings. In line, picking a source in Watch or Listen wakes the
  box, switches it to that source's input and starts syncing, in one
  change, and Control4 is told the input changed only once the box shows
  it; a change the box does not take is sent again every 2 seconds, 4
  times, then Last Action says what did not happen. Behind a receiver the
  box is switched to HDMI 1 and the sync mode follows the room's current
  source. On a receiver's second output, where Control4 sends the box
  nothing, the device follows a room's power and source. The box syncs
  in the mode the source calls for: Video, Game or Music, by the input's
  type in the Hue app or the route in line (a Listen source is Music),
  by the source's Control4 driver elsewhere (a console's guessed from its
  driver's name and shown as a guess), or `Do not sync`. New properties:
  HDMI 1 Sync Mode to HDMI 4 Sync Mode (in line), Follow Room and Source
  Sync Modes (behind a receiver and on a second output); only the ones of
  the box's wiring are shown. Room Off and a source that leaves the box
  stop the sync and keep the box awake. A
  new action, Set Source Sync Mode, sets a source's mode. Changes made in
  the Hue app or by the box itself never move a Control4 room, and a
  driver restart sends the box nothing. While another app syncs to the
  box's entertainment area the input is still switched (#557, #514).
- Programming for the Hue Sync Box: thirteen commands (Start Sync, Stop
  Sync, Toggle Sync, Set Sync Mode, Set Intensity, Next Intensity, Set
  Brightness, Adjust Brightness, Set Entertainment Area, Apply Sync
  Settings, which sends any of mode, intensity, brightness, area and
  start or stop as one change, Power Save, Wake, and Select HDMI Input,
  which the Control4 room does not follow), twelve events (Sync Started,
  Sync Stopped, Sync Mode Changed, Intensity Changed, Brightness Changed,
  HDMI Input Changed, Entertainment Area Changed, Sync Taken Over,
  Powered On, Power Save, Online, Offline), seven conditionals and nine
  variables. The events report what the box shows, whoever changed it,
  and a restart of the driver fires none for a value that did not change
  (#568, #514).
- Four buttons for Navigator on the Hue Sync Box device, for a room's
  Watch menu: Hue Sync starts or stops the sync, Sync Brighter and Sync
  Dimmer change its brightness by 10 points, Sync Intensity steps down
  through Intense, High, Moderate and Subtle. Hue Sync's icon shows
  whether the box syncs, Sync Intensity's the intensity now. A Hue Sync
  Box device added with a 2.0 beta needs one reboot of the controller
  from System Manager after this update before the icons show; Composer's
  offer to restart Director is not enough (#568, #514).
- The Hue Sync Box's entertainment area is chosen in Composer, from the
  areas the box lists (those whose lamps are in the device's room first),
  and kept by its identity through renames in the Hue app. An area
  deleted in Hue is said once and never replaced by itself; one made
  again under the same name is offered once, and picking it re-points
  the programming that named the old one (#568, #514).
- When the Hue Sync Box starts syncing while another app syncs to its
  entertainment area, it takes the area over: the Hue Bridge device stops
  the other app's sync, the box starts its own, Last Action says whose
  sync it replaced and the Sync Taken Over event fires. Two boxes of the
  same project never take a sync from each other, and without the
  connection to the Hue Bridge the other app's sync is left running
  (#568, #514).
- A new action on the Hue Sync Box, Sync Box Settings, hands the choice
  of input to Control4 with one click: the box's own HDMI CEC and
  hot-plug input switching, its auto-sync and its power save on the TV's
  standby are turned off, and a second choice puts back exactly what the
  first changed. The same action sets the box's wiring setting (in line,
  behind a receiver, or from a receiver's second output), says how the
  connections in Composer must then match the cables, and puts the
  setting back with Restore the box's wiring. The driver never changes
  either by itself; while Control4 routes through the box and the box
  switches inputs by itself, the Input Switching row says so (#568,
  #514).
- The Hue Sync Box's name is kept the same in Composer and in the Hue
  app: a rename on one side renames the other, and when both changed the
  Composer name wins, as for the Hue lights, scenes and motion sensors.
  Names that differ when the box is first paired are not changed by
  themselves: Sync Box Settings offers either one (#568, #514).
- The Hue Bridge has a new connection, Hue Sync Boxes. A Hue Sync Box
  device connected to it learns the bridge's entertainment areas and reads
  its box at once when a sync starts or stops; while the area of its box
  syncs, the bridge names the device instead of `another app` on the
  Entertainment Areas row and in the Status and Last Action of the lights
  whose lamps sync, for example `Syncing with the TV (Living Room sync
  box)`. The connection is optional, and no key passes between the two
  drivers (#534, #514).
- The Hue Sync Box keeps sync going through an HDMI resync, the blackout
  when a source changes between SDR, HDR and Dolby Vision, changes its
  frame rate or starts its screensaver, or the AV receiver changes input,
  whenever the box's own readings show the change. When Control4 started a
  sync and the box drops out of it with a sign of an HDMI change, the
  driver holds the sync quietly for up to its hold time (20 seconds as
  shipped) and starts it again once the picture is stable. A stop with no
  such sign is taken as a person's (the box's button, the Hue Sync app, a
  voice command) and is not resumed: Last Action says so, and Resume Sync
  Now in Sync Box Settings starts it again. The driver never restarts a
  sync that Control4 stopped, never takes a stream from another app and
  never wakes the box on its own reads. Status, Last Action and a new Sync
  Interruptions row say what happened. New: a Sync Interrupted variable,
  events (Sync Interrupted, Sync Resumed, Sync Resume Given Up), a
  property When Sync Ends By Itself, and Resume Sync Now in Sync Box
  Settings. The Hue Bridge no longer puts the lamps back, or flips their
  "Syncing with the TV" state, for the few seconds of a resync (#586).
- Hue Bridge: After A Sync Ends has a third value, Put each lamp back only,
  which puts each lamp that synced back to its own state at the same
  moments, with the new fade times and no scene or activation; new event
  Lights Put Back with two variables, and Last Put-Back and Held Room State
  rows (#613).
- Hue Sync Box: new Ambient Light Level connection and Ambient Bright From
  property, to use one wall dimmer's or switch's ambient sensor (optional,
  unbound changes nothing) (#613).
- Hue Sync Box: a source replaced, renamed or restored from a backup keeps
  its Source Sync Mode where that is safe and is offered the old mode where
  it is not; nothing is ever applied to a different device by itself;
  Forget gone sources and a way to decline an offer; with several
  connections on the second output the box no longer picks the lowest
  silently (#609).

### Changed
- The Hue Sync Box now rests awake in every wiring and Control4 runs it:
  Room Off stops syncing and keeps the picture, and the box no longer rests
  in power save (a box woken from power save on another input could sync
  with no picture). The At Room Off and When The Source Leaves The Box
  properties are gone; an install that had Power save selected now stops
  syncing at Room Off. Once the box is paired the driver turns its own
  automations off and keeps them off for as long as the box is in the
  project (its idle, CEC and USB power save, its CEC and hot-plug input
  switching, its auto-sync), turning one off again whenever it comes back
  on; Forget Pairing puts the box's own settings back, so run it before
  deleting the device. "Let Control4 choose inputs" and its Restore are gone
  from Sync Box Settings, since the driver now does it by itself. The
  programming command Power Save is kept for old programming but does
  nothing, and says so. A box that sleeps anyway is woken (within limits it
  states on Last Action); its Powered On and Power Save events follow those
  sleeps and wakes. While Control4 watches or listens through the box, an
  input someone else selects (the box's button, the Hue Sync app) is
  switched back at once, and a sync Control4 did not ask for while the room
  is off is stopped (a sync Control4 started is never stopped). With the
  box's own auto-sync off, the Resume Guard brings a sync back after every
  HDMI resync, and a resume that holds no longer counts toward giving up;
  When Sync Ends By Itself = Leave it now lets a resync end the sync; a box
  on a receiver's second output with Follow Room None keeps its own
  auto-sync. At rest the box is read once a minute, and at once on the Hue
  Bridge's word that a sync started or stopped. Before a sync starts the
  driver checks the box (awake,
  on the input Control4 connects) and fixes what is off, before the start
  where it can and by the repair below where it cannot; it cannot hold back
  the receiver or the TV, so programming gets a Sync Ready variable, Sync
  Ready and Sync Not Ready events, a Sync Ready conditional and a Get Ready
  command for scenes that want to wait. A sync with no picture now shows on
  Status, and the driver repairs it by itself in two steps: first it
  switches the box to a free input for a second and back, which nobody
  saw on a receiver's second output; if there is still no picture 10
  seconds later, it puts the box in power save for a few seconds on the
  wired input and wakes it there, the one power save it still sends (on a
  receiver's second output the TV shows
  the receiver's "no signal" screen for those seconds). It repairs after 10
  seconds without a picture when the start followed a wake on another
  input, after 20 seconds otherwise, at most twice a sync and six times an
  hour. The new action Fix Sync Picture, and a programming command of the
  same name for a Navigator button or a remote, run the same repair once,
  at once. The power save never leaves the box asleep, except in line or
  behind a receiver when the room turns off or leaves the box during those
  seconds, where the box wakes at the next start through it. A repair that
  brings the sync back
  raises none of the sync box's Sync Interrupted, Power Save, Powered On or
  Sync Ready events, and the Hue Bridge puts no light back during it (the
  bridge's own Sync Stopped and Sync Started still fire, as for an HDMI
  resync); a Sync Intensity or brightness press in those seconds is kept
  for the repaired sync. The Resume Guard no longer
  takes a stop for an HDMI resync when the sync never had a picture. With
  After A Sync Ends = Put the lights back, the lights come back up like
  they do at the movies: a few seconds after a sync ends, every lamp that
  synced fades back to its state from before the sync (since #613 over
  Lights Come Up Over, or Lights Fade Away Over for a lamp that goes off), a
  gradient's colours included, whatever was done to it during the film. A
  Control4 command to a lamp that syncs is not applied, as before, and says
  so on Last Action; a change made in the Hue app or by a Hue automation
  during the film is undone at the end; a command given in the last 10
  seconds before the sync ends, such as a Goodnight button's off, is
  applied as it ends. The bridge now puts every lamp that synced back every
  time (it skipped a lamp whose Hue view already matched, which then kept
  the TV's last colour), and no longer takes a change made to a lamp during
  one sync for its state before the next (#602).
- The Hue Sync Box no longer sets the sync's intensity and brightness by the
  time of day: the Day, Evening and Night periods, their nine properties,
  the Periods row and the sunset look-up are gone, and nothing replaces
  them in Composer. Instead, each time a room turns on and Control4 starts
  syncing (or finds the box already syncing what the room plays), the box
  gets full brightness (200 %) and the most intense setting in video, game
  and music, once, a second or two after the sync starts. A change made in
  the Hue app, on the box or by Control4 programming then stays until the
  room turns off, through source and mode changes, HDMI resyncs and the
  driver's picture repair, and a level that Control4 programming set since
  the room last turned off is never overwritten. On a receiver's second
  output with Follow Room set to None, where the driver cannot see the
  room, a Control4 stop ends the session instead. Next Intensity and the
  Sync Intensity button now step down: Intense, High, Moderate, Subtle,
  then Intense again. Set Intensity and Set Brightness still set any level
  from programming, a keypad, a remote or a custom button (#603).
- Hue Lights, zone lights and Hue Scenes say when their lamps sync with a
  TV. A Hue Light whose lamp syncs keeps the state from before the sync,
  reads `Syncing with the TV (another app)` in Status and never goes
  offline because of it; a command to it is no longer shown as done but
  is answered at once with the state the light shows, and Last Action
  says why. A zone light whose lamps all sync does the same; one with only
  some lamps syncing reads, for example, `2 of 6 lamps syncing with the
  TV`, and shows and controls the others. A Hue Scene's Status adds how
  many lamps keep syncing, and Keypad Follows `Room/zone lights` counts
  only the lamps that do not (#514, #602).
- As announced in the manual, the hidden 1.1 action names and the Hue
  Scene's hidden On State Follows property are removed. A script or tool
  that still calls an action by its 1.1 name gets no answer: only the ten
  actions of the Hue Bridge and the Hue Motion Sensor's Test Motion
  Programming answer, under their own names. An update straight from 1.5
  or earlier no longer copies On State Follows into Keypad Follows: set
  Keypad Follows again on a scene whose On State Follows read `This
  scene` (#514).
- Hue Bridge and Hue Sync Box: the room comes back as it was before the
  film. When the room powers on, or a sync is started from a Navigator or
  from programming (Start Sync, Toggle Sync), the Hue scene that is on (a
  lamp's, a room's or a zone's, a dynamic one or a time-based one) is
  remembered; when the room powers off, or a Navigator or programming stops
  the sync, it comes back: a Hue scene is recalled for its whole room or
  zone and fades up over Lights Come Up Over (10 s). The return of a
  Control4 Advanced Lighting scene that holds the sync lights is built but
  switched off in this release, until it has been measured on a controller
  running OS 3.4.3: meanwhile its Hue lights come back like any other, and
  programming on the bridge's new event Lights Put Back can activate it.
  Once the room has powered on or a sync was started from Control4, a sync
  that stops by itself changes nothing; a sync started any other way (the
  Hue app with the room off) is put back at its stop, light by light, as
  before. Where no
  scene was on, every sync light, whether it was off or on, fades out in
  daylight and fades to a warm white at Warm White Level (40 %) when it is
  dim, by a wall dimmer's ambient sensor if one is bound to the box, else
  the sun (dark from 30 minutes before sunset to 30 minutes after sunrise);
  a level of 0 for Warm White Level turns the warm white off. A command
  given in the last 10 seconds before the room goes off, or while the
  lights wait to come back, is respected (#613).

### Fixed
- Keypad dimming on Hue lights and zone lights is tighter, closer to a
  Control4 dimmer. A tap that stops a ramp now settles the lamps in about
  0.15 s instead of letting them glide on for a second. Keypad starts and
  stops reach the bridge about 80 ms sooner. A quick up-then-down on a
  keypad now starts the second hold from where the first one stopped, not
  from the level before it. These changes were measured with a GPU
  simulation of 2 million keypad sequences, replayed against the drivers'
  own code (#641).
- A Hue Sync Box no longer rewrites its stored Source Sync Modes at every
  restart when a source's driver file name ends in a doubled extension,
  and an empty value (a JSON null) from the Hue bridge no longer changes a
  light's, room's or device's name, state, capabilities or online status.
  Both were found by fuzzing the parsers, not seen in a house (#637).
- A Hue light, zone or scene that was just added in Composer keeps the
  driver's own tap speeds (Click Rate Up and Down 3 s, with Hold Rates
  5 s) instead of taking Composer's stock 0.25 s / 0.75 s. That way every
  Hue device ramps alike from the start. Rates you set yourself are kept
  as before (#645).
- The log is right about a Hue Sync Box when its driver starts or stops:
  it no longer says for a moment that the box is not linked to the Hue
  Bridge, no longer calls an update or a restart "unpaired", and says
  until when Debug Mode stays On (#597).
- A quick tap on a keypad linked to a Hue light, zone or scene is no
  longer mistaken for a hold when the keypad's click reaches the
  controller late. The light now comes up to its On level instead of
  stopping at about 1 %. On a Button Link, the keypad's own verdict (tap
  or hold) wins over the driver's 0.4 s guess (#649).
- A quick Raise Level By, Restore Saved Level, Raise Level By, Restore
  Saved Level on a Hue Light (programming at the edge of a motion zone)
  left the light raised: a Raise right after a Restore saved the level
  the light was only passing through, and the next Restore was refused as
  if somebody had switched the light off. The bridge reports each command
  about a second late; those late reports of the driver's own commands no
  longer count as a level to save or as somebody's change, so the light
  ends where it started. The same late reports could make a quick On, Off,
  On at a keypad drop its last On. A real change by hand still wins
  (#654).
- Restore Saved Level on a room or zone light no longer refuses because the
  bridge reported one lamp at a level it was only fading through, which
  pulled the room's average off the level the raise had set ("changed to
  17 % since the raise"). A Raise right after a Restore no longer saves such
  a level either (#657).
- A Hue light or zone added recently no longer shows a brightness in the
  hundreds of millions for a second each time a keypad turns it on, or a
  large negative one as it turns off; programming that reads the light's
  level could act on it. Control4 garbles the brightness preset it lists
  first, so the drivers no longer name that one (#660).
- A Hue light, zone or scene that was just added now really keeps the
  driver's own tap speeds: Composer's stock 0.25 s / 0.75 s could arrive
  before the driver had started and stick. A light that already has the
  stock speeds keeps them until you set its Click Rate Up and Down to 3 s
  in Composer (#660).
- Composer's driver search (Items ▸ Search) now tags all five Hue drivers
  as IP-controlled, as it does Control4's own IP drivers; the drivers named
  their control method in upper case, which Composer does not recognize
  (#610).
- The Hue Sync Box device now reaches the Hue Bridge on a real controller:
  its hello lost the device's id, so the bridge ignored the box, showed no
  stream label for it and could not hold the lamps through a sync pause.
  The same cause made the box's timers count in whole seconds, and kept the
  Hue Bridge's address sweep from running when mDNS finds no bridge (#593).
- Hue Sync Box: when the room the box follows is renamed in Composer, Status and Last Action show the new name at once, and a CD player's source sync mode reads Music (found by the house probes of stage 3, #557).
- A Hue Light, zone light or room light that turns off no longer shows a
  huge negative number (Composer shows -1.07967e+09) as its brightness target
  while it fades out, nor as its Brightness Percent for a moment when the
  fade ends, and the next turn-on no longer starts from such a number.
  Programming that fades a light to off showed it, for example a Restore
  Saved Level back to off. Since 1.5 the driver named Control4's Off
  preset when a light turned off, and the light's proxy took a wrong level
  from it; an off now names no preset (#527).
- A lamp in two entertainment areas is put back once when the room turns
  off. When one area's sync came from the room and the other's from the
  Hue app, the bridge returned the lamp with the room (off, a scene or
  warm white), then lit it again a moment later with its state from
  before the other area's sync (#637).
- After the Hue Bridge driver restarts during or after a sync, a light that
  someone then changes in the Hue app stays as they set it when the room
  goes off, and a light shared by two entertainment areas is no longer
  forgotten by a second restart. Both were found by simulation, not seen
  in a house (#637).
- A light whose On Mode is Previous now turns on as that mode asks, and a
  tap on one that is already on goes to the Default On Brightness. A room
  or zone light told to go to its Previous level, whatever its On Mode,
  brings each lamp back at its own level. Before, the drivers did not
  recognise Control4's "Previous On" preset by its name and treated it as
  an ordinary preset (#669).

## 1.8 "B2EMO", build 644 (2026-11-13)

### Fixed
- A Hue Scene that is on no longer shows 100 % for a few seconds after
  the driver reloads (an update or a controller restart): it shows the
  percentage it had until the bridge reports the room's (#505).

## 1.7 "Clem", build 636 (2026-11-13)

### Changed
- The documentation was reviewed for coherence: each driver's Documentation
  tab and the project's GitHub page now read in order, from what a driver is
  to installing, everyday use and troubleshooting, use the same words for
  the same things, and no longer contradict each other or the drivers, for
  example on the number of drivers (four) and of the Hue Bridge's actions
  (ten) (#478).
- Debug Mode turns itself back Off 8 hours after it was set to On, on the
  Hue Bridge and on every Hue Light, Hue Scene and Hue Motion Sensor, and
  that device's Last Action says so. A restart of the controller or the
  driver keeps the time that is left; set it On again if support needs
  more time (#493).
- A development build shows `-dev` after the build number in Driver
  Version, so it can no longer be mistaken for the release with the same
  number (#492).
- The Hue Bridge's manual and the project's security policy (SECURITY.md)
  now say what another driver in the same Control4 project can do with
  the Hue drivers (install only drivers you trust), and what the bridge's
  automatic address follow-up relies on (#483, #491).

### Fixed
- Hardening from the security review of 2026-11-13: a Hue Light, Hue Scene
  or Hue Motion Sensor ignores a message that names another Hue light,
  scene or sensor than its own, and takes Control4's light and keypad
  commands only on the connections meant for them. Numbers, dates, names
  and identifiers that come from Hue, from Control4 or from another driver
  are checked more strictly, and a value that does not fit is dropped
  rather than passed on. Director no longer logs the messages between the
  bridge and its devices unless Debug Mode is On (#483, #485, #486, #487,
  #488, #493).
- The search for bridges, the event stream and the requests to the bridge
  have tighter limits: the search takes only answers from the local
  network and looks for the paired bridge first, a bridge's details are
  shown only once its identifier matches, an oversized event is dropped
  and the bridge read again, a failing event stream keeps backing off
  until the bridge has been read, and at most three requests to the bridge
  run at once. The project's own install and release checks are stricter
  too (#481, #482, #484, #489, #490).

## 1.6 "Kassa", build 624 (2026-11-13)

### Added
- Set Room Mapping can map the whole home, listed as `(whole home)` when
  the bridge has scenes for all its lights, so those scenes can be added to
  a Control4 room; lights never use that mapping. The whole home's scenes,
  listed as `(all lights)` up to 1.5, are listed as `(whole home)` too. Room Mappings also offers
  what the driver found for a Hue room without a mapping (the room its scene
  devices sit in, the old mapping of a room deleted and made again), and Set
  Room Mapping's result counts the devices that sit in other rooms. Nothing
  is mapped or moved until you click (#469).

### Changed
- Every release's notes now open with what its name means and how that
  ties to what the release changes; the published releases were updated
  the same way (#464).
- Hue Scene tiles now show only their own scene: a scene's tile reads on,
  at its room's level, only while that scene is the one playing, and 0
  while another scene, a scene without a device or lamps turned on by hand
  light the room. Its Light On and Light Off events in programming follow
  the tile. Up to 1.5, by default, every scene tile of a room showed the
  room's lights (#469).
- Moving a Hue Scene's slider while another scene, or none, is playing
  switches the room or zone to that scene at once, at the slider's level;
  Toggle plays it too (#469).
- On State Follows is renamed Keypad Follows and keeps the value it had. It
  now decides only what a keypad bound to the scene treats as on (its LEDs,
  the toggle button and holds): `Room/zone lights`, the default, keeps a
  wall switch lit while any light of the room is on. The old row is hidden
  (#469).
- A Hue scene can now only be added, or linked with Link Device, in the
  Control4 room its Hue room or zone maps to; a scene of a Hue room with no
  mapping, or one mapped to a deleted Control4 room, is refused with a text
  that names Set Room Mapping. Existing scene devices are not moved, and a
  device dragged to another room in Composer keeps working, marked on its
  line. Add From Hue's and Link Device's scene folders name the room their
  scenes go to (#469).

### Fixed
- A Hue Scene whose scene was deleted in Hue no longer stays lit: its tile
  reads 0 at once (#469).
- A Hue Scene device linked to another scene no longer carries the old
  scene's on state or level; it shows the new scene's once the bridge
  reports it (#469).
- A scene slider moved again right after switching to that scene is now
  measured from the level just set, not from the room's earlier level
  (#469).
- A scene tile now goes off when a scene of an overlapping Hue room or
  zone, or of the whole home, takes over its lamps, and the tiles are put
  right after a restart or a reconnection to the bridge (#469).

## 1.5 "Kenari", build 609 (2026-11-10)

### Added
- Hue Light devices (single lights, zone lights and room lights) can join
  Control4 load groups and follow the group's on, off, level, ramp and hold
  commands, so a load group can drive Hue lights in Control4 programming.
  When the Hue lights of a load group make up whole Hue rooms or zones, each
  such room or zone gets one request and its lamps move together; other
  lamps get one request each, a few hundredths of a second apart. Each
  light's new Load Groups row shows its groups. Hue Scene devices cannot
  join. After this update, reboot the controller from System Manager once
  (#435).
- The Hue Bridge checks the automations stored on the Hue bridge (schedules,
  wake-ups, timers, coming home, motion and MotionAware set-ups, Hue switches)
  and lists them on a new Hue Automations row; the ones that move lights
  Control4 controls by themselves appear in Attention. The new Hue Automations
  action switches a chosen one off in Hue with one click (never deletes it),
  remembers what it switched off and turns it back on with Restore, or keeps it
  on the Hue side on purpose. Set-ups the bridge does not let other apps switch
  off, such as a MotionAware area's, get the Hue app steps instead (#280).

### Changed
- Hue Light and Hue Scene devices now fire their own button events in
  Programming, as a Control4 dimmer does: Press, Release, Single Tap,
  Double Tap and Triple Tap on the Top, Bottom and Toggle buttons, for
  presses from keypads bound to their Button Links. The keypad's own button
  events still fire on the keypad; program one or the other for a press.
  The events appear after the controller is rebooted from System Manager
  following the update (#432).
- The light's Set All LEDs command now sets every button's LED colour, lit
  and unlit, on Hue Light and Hue Scene devices, and the colours are kept
  (#432).
- A level change made in the Hue app, on a Hue dimmer switch or by a Hue
  automation now reaches Control4 at most once a second while it moves, and
  ends on the exact level, so programming on Brightness Changed fires less
  often. Turning a light on or off in Hue still shows at once (#433).
- When the Hue bridge has not answered, or has refused the pairing, for 5
  minutes, every Hue Light, zone light, room light and Hue Scene goes
  offline: Navigators disable its tile and keypad buttons do nothing until
  the bridge answers again, when they come back by themselves. The Hue
  Bridge's Attention says why. Shorter outages, such as a bridge restart,
  change nothing (#428).
- A Hue Motion Sensor's Online turns No after the same 5 minutes, and its
  Offline event fires; its motion state stays as it was. Programming that
  uses Online or the Offline event now also sees a long bridge outage
  (#428).
- A command that does not reach the Hue bridge no longer shows as done: the
  tile and keypad LEDs go back to what the light last reported (#428).
- Hue Light devices (single lights, zone lights and room lights) follow
  Control4's brightness On Mode. Preset, the default, turns the light on at
  its Default On Brightness as before; Previous turns it on at the level it
  had when it went off, and a zone or room light brings every lamp back at
  its own level. Keypad taps, Turn On, Toggle and Navigator tiles all follow
  it, and the Daylight Agent can follow the light's presets (#429).
- Hue Light devices with colour now turn on in Control4's Default On
  Colour, blend toward the Dim colour at low levels, and fade toward the Dim
  colour when they fade off. Colour On Mode Fade gives Control4's warm dim;
  Previous keeps Hue's last colour, as before this release. **Dealers:** set
  each colour light's On and Dim colours and its Colour On Mode in Composer
  after this update; until then a light turns on in the On colour Composer
  shows (#427).
- Ramp times: lights and scenes accept click, hold and ramp rates up to
  6 000 000 ms (100 minutes), the longest Hue takes; Composer and
  programming now offer that range. Turn On, Turn Off and Toggle use the
  proxy's default brightness rate. Hue Scene devices list Click Rate Up and
  Down, the fade time of a keypad tap (#430).
- This update changes the capabilities of the Hue Light and Hue Scene
  drivers: after installing it, reboot the controller from System Manager
  (#429, #427, #430).
- Composer shows a tooltip on Recall As, On State Follows, Occupancy Hold
  Time and Debug Mode, and lists the Hue Motion Sensor's events in
  Programming in pairs: Hue on/off, online/offline, readings, battery (#434).

## 1.4 "Maarva", build 565 (2026-11-09)

### Changed
- Keypad taps on a Hue Light, zone light or room light now work as on a
  Control4 dimmer: a tap ramps the light to its Default On Brightness or to
  off, over 3 seconds for the whole range by default (was 250 ms), and a tap
  on any of its buttons while it ramps stops it where it is. A second tap
  within about 0.6 s is part of a double tap and changes nothing. Ramps from
  programming, Navigator and lighting scenes stop the same way, and
  Control4's stop command and the Brightness Stop link now stop the lamp
  (#421).
- Keypad taps on a Hue Scene fade the scene in, or its room or zone out, over
  3 seconds for the whole range, and a tap while it fades stops it with every
  lamp at its own level, so the scene keeps its look; a time-of-day scene's
  taps stay instant (#421).

## 1.3 "Kerri", build 539 (2026-11-08)

### Changed
- ON and Toggle (a tile tap, Turn On in programming) now turn a Hue Light,
  zone light or room light on at its Default On Brightness, like a keypad
  tap; at the default 100 nothing changes (#233).
- Keypad holds on a Hue Scene, a zone light or a room light now ramp instead
  of jumping to full or off in about a second: smoothly, lamp by lamp, with
  up to 10 lamps on, and in steps of a second with more lamps on or while a
  time-of-day or moving scene plays there. Lamps that are off stay off, and
  a hold from off starts at 1 % as before (#249).
- Motion sensors and MotionAware areas: a hold interrupted by a driver update,
  a Director restart or a controller reboot now goes on only for the rest of
  its Occupancy Hold Time instead of starting again in full. One that ran out
  meanwhile closes as soon as the bridge answers, and "stops sensing motion"
  still fires once (#371).
- The project's GitHub page names all four drivers: the Download list links
  Hue Motion too, motion sensors are no longer called a beta feature, and the
  security policy, contributing guide and checklists count four packages and
  eight release files (#389).

### Fixed
- The network connection's TLS check now removes the test connections it
  opened once it has answered, and once clears away those that earlier
  versions left behind (#329).
- A light's Hue Name row shows the lamp's name as the Hue app shows it (its
  Hue device's name for a single-light lamp), and Event Stream reads
  `Stopped: key rejected (HTTP 403)`, not `Stopped`, when the bridge refuses
  the key at the stream address check (#246).
- Hue Scene: a keypad hold started part-way up or down now moves the
  scene's slider on Navigators at the same speed as the lights, instead of
  more slowly (#243).
- Hue Light: turning a light on from off no longer shows its old level for an
  instant before the level asked for; a change made elsewhere at that moment
  shows up at most a second after the ramp (#308).

## 1.2 "Taramyn", build 488 (2026-11-05)

### Added
- The Hue Bridge finds Hue bridges on the local network: a new Bridges
  Found row lists them (a driver that is not paired searches by itself a
  few seconds after it starts or after Forget Pairing, and then every 15
  minutes; Search again searches at once, and only the searches you pick
  report in Last Action), and picking one sets the address and opens the
  pairing window for that bridge only. When the paired bridge stops
  answering for 5 minutes at the address where it last answered, the
  driver looks for it by its bridge id, updates Bridge IP Address by
  itself and says so in Last Action, and in Attention for a day; an
  address typed by hand that never answered is never overwritten, but
  Attention says where the paired bridge answers instead. Local network
  only (mDNS, then a search of at most two blocks of nearby addresses,
  which the offered search names, at most once an hour), never the
  internet (#334).
- The Hue Bridge's Attention says when the paired bridge has been missing
  or not answering for an hour, and when the event stream has been down
  for an hour while the bridge answers, with what to do; each item goes by
  itself when the bridge is back. Before the key goes out again after the
  event stream has been down for a minute, the driver checks the bridge's
  id again (#334).
- Names follow each other both ways for lights, scenes and motion sensors:
  a rename in Composer renames the light, scene or sensor in the Hue app,
  and a rename in the Hue app renames the Control4 device; when both
  changed, the Composer name wins. Hue rooms, zones and zone lights are
  not synced, a name Hue refuses (longer than 32 bytes) waits for Resolve
  Names, and names that already differ when 1.2 is installed are listed in
  Attention and settled in Resolve Names instead of being changed (#334).
- A bulb or motion sensor that comes back to the bridge with new Hue ids
  but the same radio (deleted and added again in the Hue app, or after a
  reset of the bridge) is re-linked to its old device by itself, keeping
  the device's programming; Last Action says so, or Import All New's
  result when the import found it (#334).
- The Hue Bridge looks after itself in the background: it reads the
  bridge again when its last read is 6 or 24 hours old, after a failed
  read, and every 10 minutes while the event stream is down; checks a
  rejected key again after 5 minutes, 15 minutes, an hour and then every
  hour; maps a Hue room or zone that appears later to the one Control4
  room of the same name (the update to 1.2 maps nothing by itself); and
  marks on the Lights, Scenes, Zone Lights and Motion Sensors lists a
  device that sits in another Control4 room than its Hue room maps to.
  Its reads ask the bridge for at most 100 requests an hour (#334).

### Changed
- The Hue Bridge has 9 actions instead of 29: Pair Bridge, Import All New,
  Add From Hue, Link Device, Forget Device, Resolve Names, Set Room
  Mapping, Diagnostics and Forget Pairing. Every job of the old actions is
  still there, and the manual's chapter 13 says where each one went.
  Programming does not refer to actions, so no project needs changing
  (#334).
- Pair Bridge waits up to 2 minutes for the link button, so the button can
  be pressed before or after the click; entering the address on a driver
  that is not paired, or picking a bridge in Bridges Found, opens the same
  wait (#334).
- Import All New adds every new light and motion sensor in one click and
  names the devices it re-linked by their radio, and Add From Hue adds one
  light, zone or room, scene, all scenes of a room, motion sensor or
  MotionAware area from one list with folders. Every folder starts with a
  line back, Back to all folders or Back to Scenes, easier to hit than
  Composer's own Back (#334).
- Link Device points a device of any kind at its replacement, with the
  driver's suggestion and its reason shown after the device, also for zone
  and room lights and after a reset of the bridge (a room or zone made
  again under its old name counts as the same), and its first line links
  every suggested match and every connected device the bridge does not
  know yet at once; Forget Device releases a device of any kind. Forget
  Device and Forget Pairing ask for confirmation (#334).
- A new light or motion sensor that looks like the replacement of a
  missing device is listed in Attention on its own, ending in Link Device,
  since Import All New leaves it out; new motion sensors end in Import All
  New or Add From Hue, as new lights do (#334).
- Diagnostics gathers the support steps in one action: check the
  connection now, read everything from the bridge now, reconnect or stop
  the event stream, and log the motion diagnostics (#334).
- The Hue Light and Hue Scene devices have no actions any more (everything
  is on the bridge), and the Hue Motion Sensor has one, Test Motion
  Programming, in place of Test: Motion and Test: No Motion (#334).
- A long Attention continues on extra rows as Last Action does, so the
  action named at the end of an item is never cut off, and one too long
  for those rows is written in full to the Lua output (#334).
- Room Mappings says how each mapping was made (by name, by hand, or
  before 1.2), and Set Room Mapping's "(no mapping)" keeps a Hue room
  unmapped: the automatic mapping by name leaves it alone (#334).

## 1.1 "Brasso", build 447 (2026-11-05)

### Added
- Refresh All, on the Hue Bridge: reads the lights, scenes, zone lights
  and motion sensors from the bridge now, without needing the event stream
  (#324).
- Hue motion sensors and MotionAware areas (Hue Bridge Pro) as Control4
  motion sensors: a fourth driver, Hue Motion, with the stock motion
  programming, light level, temperature, battery and an occupancy hold time,
  added from the bridge's Add Motion Sensor and Add Motion Area actions, and
  a Log Motion Diagnostics action for testers (#268).
- Import All New Motion Sensors: one click adds every Hue motion sensor not
  added yet to the Control4 room its Hue room maps to, and lists the ones it
  skips (#319).
- Two programming commands on every Hue Light device: Raise Level By
  (points over the current level, remembering it) and Restore Saved Level
  (back to it, unless someone changed the light since), for motion
  programming that raises lamps and puts them back (#297).
- Prereleases for testers: versions such as 1.1-beta.1 appear on the
  Releases page marked Pre-release, with their own notes and a Beta feedback
  form; the stable release stays the one marked Latest (#269).
- A setting on every Hue Scene device, On State Follows: by default its
  tile and keypad LEDs now show on while any light of the scene's room or
  zone is on, whatever turned it on (another scene, the Hue app, a Hue
  switch, a Hue Light in Control4), and off once they are all off. Choose
  This scene for the earlier behaviour, on only while that scene is the one
  played. This changes existing scene keypads after the update (#310).

### Changed
- One wording on the Hue Bridge's Lights, Scenes, Zone Lights and Motion
  Sensors rows: "… on bridge, N imported, N new", then the missing, unbound
  and deleted counts when there are any; the bulk add of motion sensors is
  named like the lights' one (#325).
- The manual says what to do when a device's Documentation tab still shows
  the page of the build before right after an update: select the device
  again (#260).
- The top of the project's GitHub page links the changelog, the current
  state, the design notes, the contributing guide, the security policy, the
  code of conduct and the license, and every link in the project's
  documents is checked on each change (#263).
- The top of the project's GitHub page has a download link for each
  driver of the latest release (#266).

### Fixed
- Import All New Lights no longer adds a light that looks like the
  replacement of a gone or unbound Hue Light device (the same radio
  hardware or the same name) as a second device: it leaves it out and lists
  it for Re-link Device To Light, as Import All New Motion Sensors already
  did (#344).
- The Hue Bridge manual no longer asks for a bridge address with a number
  below 8: since 1.1 beta 6 the event stream has its own network
  connection and any address works; the advice now applies only to the
  Web transfer fallback. Its action counts now match a release build: 29
  on the Hue Bridge (#344).
- On a controller where other drivers keep web transfers open, every Hue
  command and read timed out while the event feed was connected. The feed
  now uses a network connection of its own (a new Event Stream Transport
  setting; Web transfer, the old way, stays as a fallback) (#317).
- A Hue Bridge v2 now shows "MotionAware not supported by this bridge":
  it answers the MotionAware requests with "Service Unavailable", which was
  taken for a failed request (#318).
- A Hue Light or Hue Scene device newly added no longer fails its start
  with a Lua error and shows no state: a keypad setting never saved was
  read as an error (#298).
- A MotionAware area's device no longer flips to "no motion" in the middle
  of a walk: it shows motion while either of the area's two Hue motion
  reports does, and the manual says how to make the area's Hue automation
  do nothing so that Control4 alone decides what the lights do (#288).


## 1.0 "Cassian", build 359 (2026-10-25)

### Added
- A changelog: every release's notes on GitHub are written from
  `CHANGELOG.md`, and each driver's Documentation tab ends with the full
  list of releases (#255).

## 1.0 "Cassian", build 349 (2026-10-25)

### Changed
- Every Documentation tab carries new pictures taken on the current
  drivers: 24 in the bridge's manual, two of them new for zone lights, and
  the Hue Light and Hue Scene pages now show their own (#61).
### Fixed
- Pairing with a different bridge is refused until Forget Pairing, before
  any key is asked and without changing anything; the same bridge can
  still be paired again with a new key, at a new address or after a
  restore from its own backup (#236).
- Status reads "Paired" only once the bridge has passed its identity
  check, and Event Stream says why it is not connected yet. A new address
  brings the event stream back after a rejected key, and Forget Pairing
  during the identity check no longer raises a Lua error (#236).
- A hold on a single Hue Light moves at the hold rate from anywhere in the
  range, so the lamp and its tile move together (#232).
- A zone or room light keeps its type across a restart, so its texts and
  Adopt Hue Name stay right (#234).
- A hold rate longer than 100 minutes is used as 100 minutes on single
  lights too, as on zone lights and scenes, and a keypad setting that is
  not a number is answered with the value kept (#234).
### Known limits
- A hold on a scene, zone light or room light runs to full or off in about
  a second, because Hue ignores the dim duration on a group; taps and the
  slider work (#249, planned for 1.1).

## 1.0 "Cassian", build 329 (2026-10-25)

### Changed
- The Documentation tabs of all three drivers were checked line by line
  against the drivers and corrected: hold timing, the keypad settings
  under Composer's own names with their ranges, tile taps and Default On
  Brightness, how Hue names become device names, scene levels and ramps,
  and the bridge's manual throughout (#231).
- NOTICE, which travels in each package, also names the project's own
  decoy certificate that the TLS self-check uses (#231).
### Known limits
- A hold that starts mid-range on a single Hue Light moves faster than its
  tile; the bridge's manual says so (#232, fixed in build 349).

## 1.0 "Cassian", build 316 (2026-10-25)

### Added
- Keypad settings: Hue Light devices show Default On Brightness, the
  click and hold rates and the button LED colours on their Properties
  tab, Hue Scene devices the hold rates and LED colours. Each is kept per
  device; a value out of range is refused and the value kept is shown
  again (#59, #57).
- Event Stream counts the reconnects since the driver started (#65).
### Changed
- **Reboot after installing over build 259 or older:** the controller
  must be rebooted from System Manager, because the Hue Light and Hue
  Scene drivers changed a capability (`hide_proxy_properties`, so the
  keypad settings show) and on OS 3.x Composer's "Restart Director?" does
  not load it (#59).
- One shared base serves the bridge's lights, scenes and zone lights, and
  one keypad machine both device drivers; Adopt Hue Names now reads every
  Composer name before the first rename for scenes and zone lights too
  (#56, #57).
### Fixed
- A command that cannot reach the bridge is retried for at most 30 s after
  its last change, then dropped, instead of arriving minutes later (#43).
- A rejected application key stops the event stream, and Status reads
  "Key rejected by the bridge (HTTP 403): re-pair with Pair Bridge"
  instead of the driver retrying as if the bridge were offline. A refused
  request is confirmed once before everything is held; Pair Bridge, a new
  address or a Test Connection that succeeds ends it (#44, #217).
- At most two event-stream transfers are open at once on every path, so
  commands never wait behind abandoned ones (Director runs at most four
  transfers at once); Event Stream reads "Waiting for an earlier stream
  transfer to close" meanwhile (#46, #217).
- Stream Watchdog (s) accepts 60 to 3600, the range the driver uses (#54).
- A zone or room light's colour temperature is kept within the range all
  its lamps share (#58).
- Hardening from the reviews of 2026-10-24: stale address results
  ignored, stuck streams restarted, pairing keys checked, scene resyncs,
  Forget Scene and recall coalescing, deletions during an add, and device
  drivers that wait for late init and report their unchanged state after
  a failed send (#46, #47, #48, #49).
### Security
- The application key goes only to the paired bridge: after every start
  and address change the bridge's identity is checked without the key,
  and a TLS self-check (a request with a decoy CA bundle must fail
  certificate verification) proves that the driver's CA bundle is in
  charge. Nothing keyed is sent before both pass, and Test Connection
  waits for the same checks (#53, #217).
- A failed TLS check holds until the next start or address change; an
  inconclusive one passes only on a Director version that has answered
  "pinned" before, and is otherwise checked again every 30 s (#217).
- Keyed requests refuse redirects, a malformed event cannot break event
  handling, resource ids from the bridge are validated, and Hue names are
  cleaned (control characters removed, trimmed, at most 100 characters)
  before they become Control4 names, without renaming existing devices
  (#45, #217).
- The release packages are built by a job without write access and
  attested by a separate one; each release also carries
  `hue-drivers.intoto.jsonl`, and `gh attestation verify --signer-workflow`
  (GitHub CLI 2.102.0 or newer) checks that the Release workflow built
  them (#217).
### Known limits
- Default On Brightness and the click rates apply to keypad taps only:
  Control4's ON, and TOGGLE while the light is off, still turn a light on
  at 100 % (#233).
- The colour-on mode that Composer lists for a Hue Light is not used by
  the driver (#234).

## 1.0 "Cassian", build 259 (2026-10-24)

### Changed
- Last Action is no longer a drop-down: its text wraps at about 72
  characters onto the read-only rows Last Action (2) to (6), which show
  only while they hold text, so a whole result reads without a click; a
  longer one ends in "… (Lua output)" (#68).
### Security
- Each release also carries `manifest.json` (tag, build, commit, and each
  package's checksum and size) and signed build provenance,
  `attestations.sigstore.json`, which `gh attestation verify` checks
  (#204).
### Known limits
- The Lights, Scenes, Zone Lights and Room Mappings drop-downs stay
  editable, since Composer greys out a read-only list: picking an item
  offers Set, which changes nothing, and the row returns to its summary
  (#68).

## 1.0 "Cassian", build 237 (2026-10-24)

### Added
- Bridge Name (the bridge's own name, as in the Hue app) and Bridge
  Firmware (its software and API version, with a note when an update is
  due) rows; Bridge Model shows the model's name with its id, such as
  "Hue Bridge Pro (BSB003)" (#35).
### Changed
- Pairing refuses the round first-generation bridge (BSB001, which has no
  CLIP v2 API), a device that is not a Hue bridge, and bridge software
  older than 1948086000, the first with the CLIP v2 API, each with its own
  Status text and before any key is asked; the identity check at every
  start refuses a first-generation bridge too (#35).
- The release's files are built by GitHub's Release workflow from the
  tagged commit, with `SHA256SUMS.txt` to check a download (#34).

## 1.0 "Cassian", build 228 (2026-10-24)

### Added
- **Hue Bridge** driver: pairing from Composer with the bridge's link
  button (Pair Bridge, Forget Pairing). HTTPS only, with the bridge's
  certificate checked against Signify's root certificates (shipped with
  the driver) and its identity checked before the application key is
  sent; the key stays on the controller and is never shown (#2, #33).
- Live two-way state from the bridge's event stream: changes made in the
  Hue app, with Hue switches or by Hue automations reach Control4 within a
  second or two, with a resync after every reconnect. Nothing is polled
  and no cloud account is needed (#2, #6).
- Import of lights into Control4 rooms (Add Light, Import All New Lights),
  guided by room mappings (Set Room Mapping, Map Rooms By Name, Room
  Audit) (#3, #5).
- **Hue Light** driver (light_v2): on/off, dimming, colour temperature and
  full colour where the bulb supports them; a white-only bulb shows no
  colour controls (#3).
- Zone lights: a Hue zone or room as one Hue Light device (Add Zone
  Light), whose tile, slider and colour controls move every lamp in it
  with one request (#30).
- **Hue Scene** driver (light_v2 dimmer): Hue scenes and the time-of-day
  scenes (Golden hours, Natural light) as devices (Add Scene, Add All
  Scenes Of Room). ON plays the scene or starts its schedule, OFF turns
  its room or zone off, and the slider dims the room while keeping the
  scene's look, in sync with the Hue app (#9, #25, #28).
- Keypad Button Links (Top, Bottom, Toggle) on lights and scenes: tap for
  on and off, hold for Hue's own smooth dimming, and LEDs that follow the
  device, also after changes made in Hue (#19, #20, #24).
- Lifecycle handling: renames on either side, lights replaced or deleted
  in Hue, devices deleted in Composer, a reset or replaced bridge and a
  restored project are reported on the Attention row and resolved with a
  click (Adopt Hue Names, Re-link Device To Light, Forget Light, Link
  Devices). The driver never creates, renames, moves or deletes a Control4
  device on its own (#5, #13).
- Readable Composer properties: Status, Event Stream, Lights, Scenes, Zone
  Lights, Room Mappings and Last Action in plain words, the long ones as
  drop-down lists; Test Connection, Connect Event Stream and Disconnect
  Event Stream actions (#29, #33).
- Commands are coalesced and paced at Hue's limits: a fast slider drag
  sends only the latest value, about ten light commands a second and one
  group command a second (#2, #30).
- A Documentation tab in each driver, with the full owner's manual on the
  Hue Bridge, and driver icons; LICENSE (Apache 2.0) and NOTICE travel
  inside each package (#13, #14, #33).
### Known limits
- Needs Control4 OS 3.3.0 or newer. Tested on OS 3.4.2 with Composer Pro
  3.4.2 and a Hue Bridge Pro; OS 4 and the square Hue Bridge v2 have not
  been tried.
- No Hue motion sensors, buttons, entertainment areas or MotionAware; one
  bridge per project; the whole-home group is not offered as a light.
