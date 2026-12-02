# Weapon layer rework brief (issue 2436, run 2): baked pieces, not code shapes

Ryan's rulings (Nov 30): R492 (RULEBOOK 6.9a) every visible effect layer comes from authored pieces (Blender meshes,
curves, particle sprays, baked sims) rendered into flipbook atlases, not shader noise math or code-drawn sprites.
R493 (6.9b) one weight table sets effect size by weapon type, damage, role and hit severity.
Keep the plumbing (the VS_LAYER_SPLIT switch, the gated blocks in fx_weapons.gd, pools, the look_moments bench).
Rework the contents of your one layer.

## Your job (one layer: LAYER)

Work only in your worktree /home/user/wl/LAYER on branch wlayer/LAYER (already at the lead's head). Read first:
- godot/fx/layers/LAYER.gd (today's wave 1 content: the looks the lead and Ryan's reviewers accepted; keep the look
  intent, change how it is made), contrib/opus/experiments/layer_weapons/NOTES.md (the verdicts table).
- godot/fx/layers/book.gd (the one way a layer draws a baked piece), godot/fx/layers/weight_standin.gd (sizes),
  tools/blender/vfx/weapon_layers/common.py (bake helpers), tools/blender/vfx/bake_weapons.py and pack_weapons.py
  (how a recipe is baked and packed), fx_weapons.gd `_weapon_gas` (how a piece is shaded: death flipbook shader,
  tinted by the colour passed in).
Do not edit book.gd, weight_standin.gd, common.py, bake_weapons.py or pack_weapons.py; if you need a change there, say
so in your report and work around it in your own files.

1. Write the recipe tools/blender/vfx/weapon_layers/LAYER.py: `KINDS` with keys `'lw_LAYER_<piece>'` (one per piece,
   per weapon family where the shape differs: torp, rockets, macro, lance, gauss), plus `bake(kind, cfg, out, args,
   render_device)` for custom kinds (`custom=True`). Gas pieces may be Mantaflow kinds (custom False, same fields as
   bake_weapons.py's KINDS); they bake on the PC GPU only, Mantaflow does not run in the cloud bpy. Custom kinds (curved
   thread sprays, mesh shells and chunks, branching arcs, emissive discs) use plain Cycles. Bake white or near white:
   the runtime tints. Every spark thread curves. Frames read outward from the tile centre along +Y. Keep the piece
   inside its tile. Load common.py with `sys.path.insert(0, os.path.dirname(__file__))`.
   The existing PC-baked gas atlases `muzzle` and `impact` (fx/atlases/weapons/) are authored Mantaflow bakes and may
   be reused as pieces where they fit.
2. Rewrite godot/fx/layers/LAYER.gd so every visible piece is a BOOK.draw (a `lw_LAYER_*` kind from your recipe, or
   "muzzle" / "impact"). Remove the code-drawn parts: fx sprites by SPR_ number, rings, code spark threads, the shield's
   sh_arcs noise. Sizes multiply by WT.size(lk, w, hd) (WT = weight_standin.gd). Keep the public function names the
   gated blocks in fx_weapons.gd call; edit those gated blocks only where your layer's call must change. Nothing outside
   a gated block changes.
3. Smoke-bake only your custom kinds on cloud CPU, small: `flock /tmp/ls_render.lock /home/user/bpyv/bin/python
   tools/blender/vfx/bake_weapons.py /tmp/lw_LAYER_bake --recipe tools/blender/vfx/weapon_layers/LAYER.py --cpu
   --tile 128 --samples 4 --kinds <custom kinds>`, then pack into your worktree with `--size 512`
   (`/home/user/bpyv/bin/python tools/blender/vfx/pack_weapons.py /tmp/lw_LAYER_bake godot/fx/atlases/weapons
   <kinds> --size 512`). Look at the 16 lit_XX.png frames of each kind (make one contact sheet per kind with PIL into
   contrib/opus/experiments/layer_weapons/rework/LAYER/) and fix what reads badly. NEVER commit smoke atlases (the
   PC bakes the real ones at tile 512, 64 samples): leave godot/fx/atlases/weapons/lw_* untracked. No Godot clip
   renders in the cloud (the Board moved all renders to the PC queue).
4. Headless checks (Godot at /opt/godot/Godot_v4.7.2-stable_linux.x86_64; import once with `--headless --path godot
   --import` after packing), each with VS_LAYER_SPLIT unset, =LAYER and =all: fx/test/ hit_recipe_check,
   flash_area_check, weapon_layers_check, hit_fragments_check, shared_spark_check, standalone_hit_check,
   torpedo_flat_flight_check, layered_beam_check, fx_kind_registry_check, shield_ripple_collapse_2048_check, plus
   weapon_layer_atlas_check (it may list missing gas kinds that only the PC can bake: that is expected; it must not list
   a kind your layer draws that no recipe bakes). With the switch off every check must pass exactly as before. Known:
   with `all`, shared_spark fails "a shield break still throws sparks" from the 2419 sparks layer (not yours).
   If your layer changes what a layer-aware check reads (hit_fragments, shared_spark and hit_recipe read the impact
   layer's spark pool), update the check's layer branch to the new pieces; never weaken the off path.

House rules: no em dashes anywhere; colours only from what callers pass (faction_looks.json); no straight-line sparks;
stay inside the flash counter and the flame cap (0.70 s flame, 0.25 s full heat); torpedoes fly flat; no new lights,
raycasts or flash bookings; Glasswrights (ithar) never get orange fire or soot, Chorus never gets metal plate debris,
Eclipse (deathless) keeps its own violet (see the NO_FLAME and NO_SMOKE lists already in the layer files).
Commit on wlayer/LAYER with messages ending "Refs #2436" plus these two lines:
Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>
Claude-Session: https://claude.ai/code/session_01TX7Q23poVADsy5264hHiZr
Do not push. Report: the kinds (custom or gas), what you removed, the contact sheet paths, the check results per
switch value, and anything the lead must change in shared files.
