# Issue 2410 cloud receipts

Cloud container, Blender 4.5.4 (pip bpy), Cycles CPU, 8 bake samples. Branch opus/issue-2410 with the stack files of commit 5da6a607 (later commits change only this folder, the issue2410 tools and a comment). Stage: paint proof; not installed, not seen in game, not accepted.

## voidsworn_S10, 2048 bake (S10_2k)

```
[check] stage 5 source S10_hull_normal.png: PNG
[check] stage 5 source S10_hull_orm.png: PNG
[check] stage 5 source S10_parts_normal.png: PNG
[check] stage 5 source S10_parts_orm.png: PNG
[check] maps measured: V16_37_base.jpg 2048x2048, V16_37_normal.png 2048x2048, V16_37_orm.png 2048x2048, V16_37_parts_base.jpg 2048x2048, V16_37_parts_normal.png 2048x2048, V16_37_parts_orm.png 2048x2048 (target 2048)
PASS V16_37 game export: every required point is there and every hard point passes the mesh checks
```

## chorus_C13, 2048 bake (C13_2k)

```
[check] stage 5 source C13_hull_normal.png: PNG
[check] stage 5 source C13_hull_orm.png: PNG
[check] stage 5 source C13_parts_normal.png: PNG
[check] stage 5 source C13_parts_orm.png: PNG
[check] maps measured: B20_11_base.jpg 2048x2048, B20_11_emission.jpg 2048x2048, B20_11_normal.png 2048x2048, B20_11_orm.png 2048x2048, B20_11_parts_base.jpg 2048x2048, B20_11_parts_normal.png 2048x2048, B20_11_parts_orm.png 2048x2048 (target 2048)
PASS B20_11 game export: every required point is there and every hard point passes the mesh checks
```

## detail_check (tools/recipe/detail_check.py, today's floors)

```
V16_37 2048: PASS detail check: normal relief 1.65 deg (floor 1.44), albedo contrast 0.296 (floor 0.230), roughness spread 0.192 (floor 0.120)
B20_11 2048: PASS detail check: normal relief 6.85 deg (floor 3.50), albedo contrast 0.072 (floor 0.040), roughness spread 0.189 (floor 0.080)
V16_37 1024 (pictures): after 1.81 / 0.330 / 0.196, before (main) 1.81 / 0.342 / 0.157, both PASS
B20_11 1024 (pictures): after 8.23 / 0.075 / 0.193 (first pass), before (main) 7.25 / 0.069 / 0.159, both PASS
```

## Sunward light audit and frost cap (contrib/opus/tools/issue2410/receipts.py)

```
[2410 receipts] {"job": "/home/user/work/S10_2k", "emissive": {"threshold": 0.8, "lights": {"map": {"max": 0.7529, "blue_over_green_px": 0}, "p3_window": {"max": 0.62, "blue_over_green": false}, "p3_vent": {"max": 0.45, "blue_over_green": false}, "p3_bore": {"max": 0.66, "blue_over_green": false}, "p3_frost": {"max": 0.72, "blue_over_green": false}}, "pass": true}, "frost": {"hull_area": 1.25646, "decal_area": 0.00442, "share": 0.0035, "cap": 0.06, "ok": true}, "decals_placed": 14, "decals_missed": 0}
```
