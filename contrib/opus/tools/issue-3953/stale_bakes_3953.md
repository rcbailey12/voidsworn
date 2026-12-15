# Issue 3953: stale_bakes.py at 84048e6c (R2 code head of opus/issue-3953; also run at d5afc8a5, 51fd07e8, 73d7081a, c37a64f6 and 5079c7e5 with the same tables)

`python tools/colab/stale_bakes.py --pin HEAD <run folders under voidsworn_test/board/colab_1213>`

## Non-Sunward saved runs (must stay off REBAKE)

Judged against 84048e6c (HEAD)
| run | ship | baked at | status | why |
|---|---|---|---|---|
| fixed_1213_eclipse | deathless_E11 | 9727a02f | CHECKS | tools/recipe/audit.py |
| fixed_1213_eclipse | deathless_E12 | 9727a02f | CHECKS | tools/recipe/audit.py |
| fixed_1213_eclipse | deathless_E12_turreted | 9727a02f | CHECKS | tools/recipe/audit.py |
| fixed_1213_eclipse | deathless_E13 | 9727a02f | CHECKS | tools/recipe/audit.py |
| fixed_1213_eclipse | deathless_E13_sentinel | 9727a02f | CHECKS | tools/recipe/audit.py |
| fixed_1213_eclipse | deathless_E14 | 9727a02f | CHECKS | tools/recipe/audit.py |
| fixed_1213_eclipse | deathless_E14_guard | 9727a02f | CHECKS | tools/recipe/audit.py |
| fixed_1213_eclipse | deathless_E15 | 9727a02f | CHECKS | tools/recipe/audit.py |
| fixed_1213_corsair5 | corsair_A16 | 86c761ac | CHECKS | tools/recipe/audit.py |
| fixed_1213_corsair5 | corsair_A17 | 86c761ac | CHECKS | tools/recipe/audit.py |
| fixed_1213_corsair5 | corsair_A18 | 86c761ac | CHECKS | tools/recipe/audit.py |
| fixed_1213_corsair5 | corsair_A19 | 86c761ac | CHECKS | tools/recipe/audit.py |
| fixed_1213_corsair5 | corsair_A20 | 86c761ac | CHECKS | tools/recipe/audit.py |
| fixed_1214_station | station | 0ee8cba4 | CURRENT | - |
| fixed_1214_chorus3 | chorus_C10 | f0479b18 | CURRENT | - |
| fixed_1214_chorus3 | chorus_C13 | f0479b18 | CURRENT | - |
| fixed_1214_chorus3 | chorus_C14 | f0479b18 | CURRENT | - |
| fixed_1214_meridian7 | hegemony_H10 | bda6a5eb | CHECKS | tools/recipe/audit.py |
| fixed_1214_meridian7 | hegemony_H7 | bda6a5eb | CHECKS | tools/recipe/audit.py |
| fixed_1214_meridian7 | hegemony_H8 | bda6a5eb | CHECKS | tools/recipe/audit.py |
| fixed_1214_meridian7 | hegemony_H9E | bda6a5eb | CHECKS | tools/recipe/audit.py |
| fixed_1214_meridian7 | hegemony_IM5 | bda6a5eb | CHECKS | tools/recipe/audit.py |
| fixed_1214_meridian7 | hegemony_O2 | bda6a5eb | CHECKS | tools/recipe/audit.py |
| fixed_1214_meridian7 | hegemony_O3 | bda6a5eb | CHECKS | tools/recipe/audit.py |
| fixed_1214_ithar7c | ithar_GP1 | 68bac636 | CURRENT | - |
| fixed_1214_ithar7c | ithar_GS1 | 68bac636 | CURRENT | - |
| fixed_1214_ithar7c | ithar_GV2 | 68bac636 | CURRENT | - |
| fixed_1214_ithar7c | ithar_GW4 | 68bac636 | CURRENT | - |
REBAKE (0): none
PICTURES (0): none

CHECKS rows name tools/recipe/audit.py, changed on main by issue 3947 (f0479b18) before this branch; this branch does not touch it.

## Sunward saved run (expected REBAKE: the kit change)

Judged against 84048e6c (HEAD)
| run | ship | baked at | status | why |
|---|---|---|---|---|
| fixed_1214_voidsworn8 | voidsworn_S10 | 0ee8cba4 | REBAKE | tools/blender/kits/voidsworn/parts.py, tools/blender/kits/voidsworn/stack.py |
| fixed_1214_voidsworn8 | voidsworn_S11 | 0ee8cba4 | REBAKE | tools/blender/kits/voidsworn/parts.py, tools/blender/kits/voidsworn/stack.py |
| fixed_1214_voidsworn8 | voidsworn_S8 | 0ee8cba4 | REBAKE | tools/blender/kits/voidsworn/parts.py, tools/blender/kits/voidsworn/stack.py |
| fixed_1214_voidsworn8 | voidsworn_S9O | 0ee8cba4 | REBAKE | tools/blender/kits/voidsworn/parts.py, tools/blender/kits/voidsworn/stack.py |
| fixed_1214_voidsworn8 | voidsworn_SB4 | 0ee8cba4 | REBAKE | tools/blender/kits/voidsworn/parts.py, tools/blender/kits/voidsworn/stack.py |
| fixed_1214_voidsworn8 | voidsworn_SF3 | 0ee8cba4 | REBAKE | tools/blender/kits/voidsworn/parts.py, tools/blender/kits/voidsworn/stack.py |
| fixed_1214_voidsworn8 | voidsworn_V17 | 0ee8cba4 | REBAKE | tools/blender/kits/voidsworn/parts.py, tools/blender/kits/voidsworn/stack.py |
| fixed_1214_voidsworn8 | voidsworn_V18 | 0ee8cba4 | REBAKE | tools/blender/kits/voidsworn/parts.py, tools/blender/kits/voidsworn/stack.py |
REBAKE (8): voidsworn_S10,voidsworn_S11,voidsworn_S8,voidsworn_S9O,voidsworn_SB4,voidsworn_SF3,voidsworn_V17,voidsworn_V18
PICTURES (0): none
