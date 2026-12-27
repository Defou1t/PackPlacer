Pack Placer 0.21.0 (beta) - Ako/Defou1t

Draws on the ground where a trade pack will land when you put it down, and
free spots right next to packs already put down.

The bar (Ctrl + drag moves it; settings also open from the Addons window):
  [pack]  picture of your pack, dimmed without a pack. Right click:
          settings. Left click tries the game's key actions, but addons
          cannot cast skills, so put the pack down with your own key.
  On/Off  the outline and the grid.
  < / >   fold the bar to just the pack and On/Off, or unfold it.
  [ ]/( ) square outline + square grid / round outline + honeycomb grid.
  C       clear all stamps.         U  undo: newest stamp first (3-2-1).
  R       redo what C / U / O took. O  remove the oldest stamp (1-2-3).
  F       scarecrow field: draws its border (see below).
  *       settings.
  compass where the addon thinks you face (N 0, E 90, S 180, W 270 deg).

Every item on your back except gliders counts as a pack (cheese and honey
are "Specialty", other packs and fish have other categories).

Ground or not is told by the game's spell (seen in game): "Drop Specialty"
= on the ground (stamped), "Store Trade Pack" = into a vehicle / storage
(not stamped, no height learned), "Collect" = picked up from the ground
(its stamp goes), "Retrieve Trade Pack" = from storage (stamps kept).
Without a spell the interaction events within 2.5 s decide (a guess).
Putting the pack down stays yours (your key or the "Drop Trade Pack" skill):
addons cannot cast skills, and no key action for it is open to addons.

How the game puts a pack down: a bit ahead of where your character faces;
every pack faces the same way anywhere in the world.

First time:
1. Walk a few steps the way you want to face, stop, put a pack down.
2. An orange outline appears where the addon thinks the pack is. Press
   Ahead / Right + and - until it sits on the real pack (you cannot stand
   on a pack). That offset is used from then on.

Then: the yellow outline is where the next pack goes. Every pack you put
down is stamped by itself; blue crosses mark the free spots next to it.
When the outline turns green you stand right - put the pack down.

Scarecrow field (F):
The game shows a field's border only while you hold a sapling, and addons
cannot switch it on, so the addon draws the same border itself.
1. Stand in the middle of the field, press F, then "Set 8x8 here" (or 16x16).
2. Hold a sapling once to see the game's red marks. If the addon's marks are
   off, move them with N / S / W / E (1 m a press).
The field is remembered (up to 20) and drawn with a pack on your back, within
5 m of it. Big pink marks = where the game puts its own, thin red line = the
field's edge, half a metre further out. Fields lie along the compass.

Settings:
- Shape: circle / square (the outline).
- Facing: camera (default since 0.14.0: in game the character always faces
  the camera's way, also walking sideways or backwards, so this is exact),
  walk + turns ( the way of your last step, plus how far the
  camera turned since - turning with A / D or the right mouse button turns
  the camera with you; orbiting the camera with the left button does not
  turn you, so the outline swings wrongly then), walk (last step only),
  camera, fixed (north).
- Grid: square (rows along the square scarecrow, default) / honeycomb.
- Width / Length: pack size in 0.05 m steps; spots are this far apart (+ Gap).
  Game test: two cheese packs touching in a row 1.55 m apart (x); a honey
  barrel next to a cheese pack 1.25 m (y). Cheese behind cheese (north-south):
  1.08 m refused, 1.15 m fitted. Green only when the outline does not cut
  into a stamped pack (2 cm allowed). Cheese beside cheese (east-west):
  1.17 m fitted - so about 1.15 x 1.15 m both ways.
- Square grid: 8 free spots around each pack (4 sides + 4 diagonals). Packs
  and spots are drawn only within 7 m of you. A pack put down while your
  outline is green is stamped right on that spot (x / y; its height comes
  from your height without the pack 1.2 s later).
- Reset Ahead / Right: both to 0, the outline goes back under your feet.
- Ahead / Right: where the pack lands from you; they also move the orange
  outline of the pack put down last.
- Turn: turns the grid, e.g. to line rows up with the scarecrow edge.
- Height: how far below the game's height of your character the outline is
  drawn without a pack. Right when the outline stays under your feet while
  you turn the camera around. Tune only this one.
- With pack: the same with a pack on your back. Learned by itself: 1.2 s
  after you put a pack down your height without it is read, the stamp goes
  on that ground and With pack is set to match Height. Kept for each kind
  of pack (averaged): cheese reads about 0.75 m higher, honey about 1.1 m.
  Changing With pack while carrying a pack sets it for that pack.
- Your outline is solid with a pack, 75% see-through without one.
- Walking backwards (S): the step is turned round - you face the camera's
  way (a step more than 150 deg off the camera counts as backwards).
- Stamp (stamp where your outline is now, by hand) / Undo / Redo (brings
  back what Undo or Clear took) / Clear; "Stamp packs I put down" on/off
  (off: no stamps by themselves, e.g. while loading packs into a vehicle).
- Each put-down notes your target in the journal: loading a pack into a
  vehicle also takes it off your back and is stamped too (Undo it).
- My outline: only with a pack on your back (default; also while the
  settings are open) or always.
- Trade packs are known by the game's category "Specialty". A pack leaving
  your back was put down (packs never go into the bag); picking one up
  removes the nearest stamp within 1.4 m.
- Ruler: your coordinates, the distance from the last stamp and between the
  last two stamps, in metres.

Saved in Addon\pack_placer_data.lua; heights, back items and packs put down
are logged to Addon\pack_placer_debug.lua.
