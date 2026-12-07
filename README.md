# RockPaperScissors

Roblox game. Code lives in `src/` and is built into a place file with Rojo.

- Build the place: `rojo build -o RockPaperScissors.rbxl` (the .rbxl is gitignored)
- Rebuild and reopen in Studio: `.\tools\studio\Rebuild-Place.ps1`
- Save the map from Studio to `map/`: save the place, then `.\tools\studio\Save-Map.ps1`

## No Z-fighting

Two visible faces must never overlap in the same plane: that flickers (Z-fighting).

This is a repo rule (see `CLAUDE.md`). `lune run tools/zfight/check` runs every check. It also runs in
the pre-commit hook (enable it with `git config core.hooksPath .githooks`) and on GitHub for every push.

- **Flat marks made in code** (blood, scuffs, cracks, crater shading, drag lines, boards on tables)
  take their height from `src/shared/SurfaceLayers.luau`, never from a hand-picked lift like
  `normal * 0.03`. `reserve` a slot, place the part at `offset(slot, thickness)`, then `bind` it.
  Newer marks stack a step above older ones they overlap. For static builds, use `layer(i)`.
- **Check the code:** `lune run tools/zfight/check-src` flags hand-picked lifts, and `lune run tools/zfight/test-layers` tests the stacking rules. A line that isn't a
  mark can be marked `zfight-ok: <why>`.
- **Check the map:** `lune run tools/zfight/scan-map` lists overlapping coplanar faces in `map/`.
  `--fix` pulls the smaller face of each pair out by 0.02 studs; run it after every Save-Map.
  Same-coloured overlaps on untextured materials are allowed (they can't flicker). Textured
  materials tile separately per part, so even same-coloured overlaps of those count.
