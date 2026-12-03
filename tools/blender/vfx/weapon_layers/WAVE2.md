# Wave 2 atlas handoff (issue 2761)

`wave2.py` bakes the three detached wakes and the Glasswright star's release, core, glints, hull fracture and shield arc. The Sunward torpedo and Ashfall rockets reuse the Wave 1 ignition, hull contacts and `lw_shield_arc_torp`, plus the existing `voidsworn_torp.glb` and `corsair_rockets.glb` casings. The wake atlases contain no casings or persistent engine flame.

From a GPU-enabled checkout with `gpu_go.txt` cleared, run the Wave 1 bake route from the repo root. Scratch stays in TEMP. Use a fresh output folder so an older bake cannot be mistaken for the new one.

```powershell
$wave2Bake = Join-Path $env:TEMP ('wave2-2761-' + [guid]::NewGuid())
$wave2Blender = Join-Path $env:USERPROFILE 'Downloads/voidsworn_test/blender/blender-4.5.14-windows-x64/blender.exe'
$env:PC_GPU_WEIGHT = '2'
& tools/pc/tmo.bat 1800 $wave2Blender -b -t 8 --python-exit-code 1 -P tools/blender/vfx/bake_weapons.py -- $wave2Bake --recipe tools/blender/vfx/weapon_layers/wave2.py --tile 512 --samples 64
if ($LASTEXITCODE -ne 0 -or !(Test-Path (Join-Path $wave2Bake 'bake.json'))) { throw 'Wave 2 bake failed' }
python tools/blender/vfx/pack_weapons.py $wave2Bake godot/fx/atlases/weapons '@bake' --size 1024
if ($LASTEXITCODE -ne 0) { throw 'Wave 2 pack failed' }
```

This adds `bake_manifest_lw_trail.json` and eight `lw_*` folders without replacing Wave 1 atlases or manifests. Import with headless Godot and run `res://fx/test/weapon_layer_atlas_check.gd` after packing. For the one review picture, run `python tools/blender/vfx/weapon_layers/wave2_sheet.py <runner-shots>/wave2_atlas_contact.png`. The sheet marks reused art and reads packed color cells. Its picture stage is `sheet built` and its visible label is `ATLAS BAKED, NOT INSTALLED`.

## Placement for the weapon lead

Use the actual rules ID with `weapon_weight.fire(wid)` for each shot, including Ashfall `torp` and `htorp`. Pass that carried force to `BOOK.size` for the release, body and wake. Use `salvo(wid)` only for the full volley envelope and the real hit dictionary with `BOOK.size` for contacts. The tile scale is neutral and carries no second weight table. Keep the Sunward torpedo's existing 1.12 cap on the drawn accent only.

Advance the star core and glints together in a loop at the round position. Age each wake sample once at its detached position with tile +Y facing forward. Keep the muzzle and hull contact one-shot and the shield arc on the shared shield path. Book and soften the short flashes through the existing flash budget and Reduced Flashing. Body, trail and all placement remain unwired here.
