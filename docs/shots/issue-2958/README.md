# B21_11 flank sac review

Refs #2958. [Chorus C11 build sheet](../../ship_pipeline/build_sheets/chorus_C11/README.md) and
[sheet manifest](../../ship_pipeline/build_sheets/chorus_C11/manifest.json). The approved C1+A3b shape and paint are unchanged
at rest. Stage 7 splits the painted loft into six skinned patches and a closed rigid backing. Only the crown and soft band
bend. The hard points and rules arcs stay on the original hull. The rigid backing is included in the wreck when the sacs
are shed in the rupture.

For the contact proof, export the private C1+A3b stage 5 blend with `preview=1`. Use `contact_check.py --flank-sweep` on the
GLB and `res://fx/test/flank_sac_check.gd -- <private B21_11.glb>` in headless Godot. The former checks the actual exported
joints and every shared rim edge. The latter checks Godot's imported bones, the damage exclusion and the rupture contact.

The private 2048-map export is 29.94 MiB and has 233,288 triangles, including 11,644 on the six sacs. The contact sweep passed 443 checks
at rest, mid-travel and both 32-degree limits. All 22 hard points matched the unrigged export. The Stage 5 bake passed at
6.59 degrees normal relief, 0.053 local colour contrast and 0.138 roughness spread.

For the pre-merge clip after green checks, run `look_bench.tscn` on the PC queue with
`--part moments --moments res://bench/look_moments_flank_sacs.json --preview-attacker <private B21_11.glb>`.
This uses the game ship and volley paths and substitutes the private GLB for the attacker only. Camera 26 follows the
ship while the target crosses the flank. Label the 720p clip B21_11 and keep its preview provenance with it. Do not install it.
