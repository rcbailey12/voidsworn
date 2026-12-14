# Issue 3956: stale_bakes

Command: `python -B tools/colab/stale_bakes.py --pin HEAD "fixed_1214_chorus3@f0479b18=chorus_C10,chorus_C11,chorus_C12,chorus_C13,chorus_C14,chorus_CS1BA2"`

Judged against 39ebe0ab (HEAD)
| run | ship | baked at | status | why |
|---|---|---|---|---|
| fixed_1214_chorus3 | chorus_C10 | f0479b18 | REBAKE | tools/blender/build_sheets/ships/chorus_C10.py |
| fixed_1214_chorus3 | chorus_C11 | f0479b18 | CURRENT | - |
| fixed_1214_chorus3 | chorus_C12 | f0479b18 | CURRENT | - |
| fixed_1214_chorus3 | chorus_C13 | f0479b18 | REBAKE | tools/blender/build_sheets/ships/chorus_C13.py |
| fixed_1214_chorus3 | chorus_C14 | f0479b18 | REBAKE | tools/blender/build_sheets/ships/chorus_C14.py |
| fixed_1214_chorus3 | chorus_CS1BA2 | f0479b18 | CURRENT | - |
REBAKE (3): chorus_C10,chorus_C13,chorus_C14
PICTURES (0): none

Later commits on this branch touch contrib/ only.
