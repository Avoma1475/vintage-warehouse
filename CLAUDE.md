# RockPaperScissors: rules

## No Z-fighting, ever

No two visible faces may overlap in the same plane, or within 0.01 studs of it. That flickers
(Z-fighting). This applies to everything: effects made at runtime, parts built in code, and the map.

- **Flat marks in code** (blood, scuffs, cracks, crater shading, drag lines, decals, boards on
  tables) take their height from `src/shared/SurfaceLayers.luau`. Never hand-pick a lift like
  `normal * 0.03` or `CFrame.new(0, 0.02, 0)`.
  - `reserve` a slot, place the part at `offset(slot, thickness)`, then `bind` the part.
  - For static builds, use `layer(i)`.
  - A line that only looks like a lift (a direction nudge, a 3D prop's anchor) gets a
    `zfight-ok: <why>` comment.
- **Map parts** must not share a face plane with an overlapping part unless both are the same
  colour on an untextured material (SmoothPlastic, Plastic, Neon, Glass, ForceField). Textured
  materials tile separately on each part, so same-coloured overlaps of those still flicker. After
  Save-Map, run `lune run tools/zfight/scan-map --fix` until it reports 0, then rebuild.
- **Check before every commit:** `lune run tools/zfight/check` runs the code lint, the SurfaceLayers
  tests and the map scan.
  - The pre-commit hook in `.githooks/` runs it. Enable it once per clone with
    `git config core.hooksPath .githooks`.
  - The hook skips the roughly 90-second map scan when no `map/` file is staged.
  - GitHub runs the full check on every push and pull request (`.github/workflows/zfight.yml`).
  - Don't bypass a failing check: fix the overlap.
