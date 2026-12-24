# godot/bench: the scene gate, the look bench and Where Ryan Plays

Three standing benches on Ryan's PC (RTX 5080). All need the PC-built hulls (`godot/gen`, `godot/assets/ships`), which a fresh
clone lacks.

| Bench | What it answers | Run |
|---|---|---|
| `scene_gate.tscn` (issue 207, R111, R116) | What a full battle costs a frame: the 20-ship storm battle with the HUD, measured, plus isolation modes. `--still` makes fixed-clock stills of the whole scene. | `tools/pc/jobs/bench207_scene_gate.bat` |
| `look_bench.tscn` (issue 351, R157, R160) | What the game looks like at the cameras the player uses: every weapon, shield state and death, and all 36 hulls, the same way every time, before and after a change. | `tools/pc/jobs/look_bench.bat` (double-click) |
| `where_ryan_plays.gd` (issue 4387) | What Ryan will see where he looks: eight fixed shot groups at the play cameras, in one packet of sheets, crops and clips. Taken once a pull request is green and reviewed, before the pictures go to him. No timing. | `tools/pc/jobs/where_ryan_plays.bat <commit>` (queued) |

## The look bench

### Run it

Double-click `tools/pc/jobs/look_bench.bat` in its tools folder. With no words it benches the newest
`main` and compares it with the accepted baseline (`docs/shots/look_bench/BASELINE.txt`). Other forms:

```
look_bench.bat origin/opus/issue-365          the branch, against the baseline
look_bench.bat origin/opus/issue-365 origin/main      the branch against main
look_bench.bat origin/main none               one commit, no comparison
look_bench.bat origin/main <commit> go        the same, but first wait for Downloads\voidsworn_test\look_bench\go.txt
```

The leased warm slot keeps its Godot import cache, stages the fleet from `build\godot` and ignores `LB_SHIPS`.
To use another built Godot folder, set `LB_SHIPS` in a private wrapper with `LB_FRESH=1` and `OJ_SLOTS=0`.
The bench stages the pinned bench tool files and imports without a GPU booking. The watchdog books only the
render. Sheets use Python with Pillow. Compatible game pins older than the bench tool can still be benched. Results in
`runs\<commit>\` are reused. Sheets land in `sheets\<before>_vs_<after>\` and the folder opens.

The scene by hand (on the PC):

```
godot --path godot --rendering-method forward_plus --fixed-fps 60 --disable-vsync --windowed --resolution 1920x1080 ^
      res://bench/look_bench.tscn -- --out DIR [--part all|moments|fleet] [--only id1,id2] [--commit SHA]
python tools/pc/jobs/look_bench_sheets.py --after DIR [--before DIR2] --out SHEETS [--tol 2.0]
```

### What it draws

- **Moments** (`look_moments.json`, one row per moment; add a moment by adding a row): each of the 20 faction weapons on a hull
  and on a shield; shield hit, low and break; six deaths (frigate, destroyer, cruiser, capital, Chorus rupture, burn-out hulk);
  the macro battery on four weights of the same faction (frigate, destroyer, cruiser, capital: one weapon on every weight, from
  retired issue 233); the eight looks PR 327 changed (las muzzle, prism muzzle, missile launch, torpedo on a shield, lance burn,
  Chorus bile hit, gauss exit, crit). Each at the three real cameras (`render/camera_rig.gd`: 170 the battle camera, 60 the
  middle, 26 the closest the game allows) as 30 frames a second strips, 12 to 16 frames each. Two ships 68 units apart (about
  four hexes), the camera at the game's own angle, centred on the target (on the attacker for muzzles and launches).
- **Cells:** 384x216. Camera 170 is a 1 to 1 pixel crop of the 1920x1080 frame (true pixel size). Camera 60 is the middle
  768x432 shrunk to half, camera 26 the middle 1152x648 shrunk to a third.
- **Fleet:** all 36 hulls of `render/hull_table.gd` `AI_HULLS` at camera 170, 1 to 1 pixels (400x240 cells), over the sky of
  every region of `world/world_sky.gd` (frontier, nebula, world, boneyard, deep) and a storm map (ion storm hexes on and around
  the ship). The sheet maker measures the sky behind the ships and names the darkest and the brightest (`skies.txt`): the
  regions' own numbers do not say which is darker on screen. The 30 faction ships are set up exactly as the battle does
  (faction and class); the three craft and three objects (S1_51, S2_23, B23_51, O1_37, O2_37, O3_11) are drawn from their hull
  files at a stated length (craft 2.56, station 46, transport 17.6, beacon 8), since the battle draws craft procedurally and the
  station through the board.
- No hex grid and no HUD: world, ships and effects only (the audit probe's pattern). The whole battle scene is
  `scene_gate.tscn -- --still`.

### How it repeats

- The effect clock is manual: one 1/60 s step per drawn frame. `fx.rng` is seeded 11 and the global RNG 2070 before every moment.
  Every worker job (hull damage rebuilds, death cuts) is waited for before each step (`scene_gate.gd` `_settle`).
- `--fixed-fps 60` makes the engine clock move 1/60 s per drawn frame too: shader `TIME`, physics, timers and the world's own
  clocks. So the wreck physics, which the game runs on real time (R118), is frame-locked here and deaths repeat.
- Each part starts on a frame grid (a multiple of 900 drawn frames) after its world is built twice (the second build reuses the
  baked sky in one frame), so bake time on the PC does not shift the shader clock.
- The bench disables ShipView processing, so stills omit idle sway and station-keeping jets. Gameplay uses
  the FX clock when available. Judge sway and jets in a motion-enabled clip. Shake is off in the bench.
  Hit pause and death slow motion stay on.
- Measured (`docs/shots/look_bench/README.md`): two runs after the first on a checkout match to the pixel on all 2,484 stills,
  deaths and the storm included; the first run after an import is off by up to 1.63 levels on a few stills. The tolerance is
  2.0 levels per still (the sheet maker's default). No still is exempt.
- A warm pass plays every moment once at camera 170 before the kept ones and keeps nothing, so no pipeline is still compiling.

### Stops

- `placeholder hull`: before drawing, every hull code must have a built file (the same lookup as `ship_view.gd`), and every ship
  set up must have more than a box's worth of corners. Otherwise the bench writes `PLACEHOLDER.txt`, prints
  `LOOK_BENCH placeholder hull`, exits 3, and the .bat stops with "placeholder hull". `--allow-blocks` exists only for a cloud
  smoke run of the script (no hulls in the cloud, no pictures drawn).
- The late-shader counter of issue 376 does not exist yet; the bench prints the pipelines compiled in its run instead.

## Where Ryan Plays

Eight groups of shots, listed in `where_ryan_plays.json`. Change a shot there, not in the script. Only the ship codes and cameras
are repeated in the .bat, and `contrib/opus/tools/where_ryan_plays_tests.js` fails when the two differ.

| Group | What it draws |
|---|---|
| `ships` | 8 ships at cameras 26, 60 and 170, on `look_bench.tscn` |
| `sun_stills` | the Hollow Sun with its disc clock set to 0, 600, 3600 and 7200 seconds. The offset is set, so nobody waits two hours |
| `sun_clip` | the Hollow Sun for 20 seconds, 600 frames at 30 a second |
| `flagships` | the 6 Refit flagships, posed by `ui/campaign/flagship_podium.gd` |
| `craft_trails` | one craft and its trail for each faction. Eclipse has no strike craft in the rules, so its row is the drive trail of its smallest warship here (D20_23) |
| `stopped_wake` | Eclipse D22_23 moves, stops and holds 6 seconds, at cameras 26, 60 and 170 (playtest note_020) |
| `one_shot_kill` | a real battle: one volley kills a dreadnought (H10_23), big enough to open the kill camera |
| `battle_end_kill` | a real battle: the last enemy dies, and the clip runs 3 seconds past the end screen (playtest note_037) |

Both kill clips play through the real battle scene and rules, with no bot. The target starts at 1 hull with its shields down, so
one volley always kills it. The damage number is therefore small. Judge the death, the camera and the end screen, not the damage.

### Run it

Put the job in the PC queue with one full commit:

```
where_ryan_plays.bat <40-character commit>
```

It is a `staged` job, so each group books its own GPU slot. It never asks for the GPU alone. It stops before any drawing unless:

- the queue started it, as `staged`. A double-click, another queue mode or a swapped job head is refused. The job head, the gate
  and the `gpu_go.txt` check come only from the `tools_live` version the queue prepared, never through a linked folder, and every
  file that version's `hashes.txt` lists must match it.
- the commit is the head of an open or merged pull request from this repo into `main`. After a merge, give the pull request's last
  head. The merge commit is refused, because no review names it.
- `All checks` is green there, a code review passed there, and no reviewer holds it.
- `Downloads\voidsworn_test\gpu_go.txt` says `GPU cleared` (read again before every group).
- `PC_REAL_PROFILE` is not set. Every Godot start gets the watchdog's throwaway profile, and the script refuses any other.
- `voidsworn_test\where_ryan_plays` is a real folder. A link there, in it, or anywhere above it, or a linked `desk`, stops the job
  before it writes its first file, `status.txt`. The new `out_` folder is checked the same way before the gate runs.

How the gate reads a review (comments and review bodies from the owner's account, newest word from each reviewer):

| First line | Counts as |
|---|---|
| `Neon blind review R2: CODE PASS at <40 characters>` | a pass, for that one commit |
| `CODE PASS` naming two commits, a delta, or none | nothing. Post a plain line for the exact head |
| `PASS`, or any `visual review` or `look r2` | a picture verdict, never a code review. `Blind review R6 (visual gate)` is a code review: its hold needs a code pass to lift it |
| `MERGE`, `APPROVE`, or GitHub's own approval | nothing. Permission to merge is not a code review |
| `FIX FIRST`, `HOLD`, `BLOCK`, `REJECT`, `VETO`, `DO NOT MERGE`, `NO MERGE`, `REQUEST CHANGES`, `APPROVE WITH CHANGES`, `COMBINE FIRST`, `CODE FAIL` and close forms (`BLOCKED`, `NOT READY`, `CANNOT MERGE`) | a hold on the commit right beside it (`FIX FIRST at <commit>`), or on every commit when there is none, until that reviewer passes this one. A run number, a date or a link is not a commit |
| `Board`, `Board Chair (T3 Neon)` and the like | the Board's own word: its holds count anywhere in the comment, and only the Board lifts them. A `HOLD` said of another number in one sentence (`#3077 stays on HOLD`) is that one's. `Refs #3077. HOLD.` holds this one |
| `Neon: CODE PASS withdrawn`, `I withdraw my review`, `I take my R6 pass back`, `Retraction: ...`, and `rescinded`, `revoked`, `superseded`, `cancelled`, `void` | takes back that reviewer's pass. From the Board, or with no reviewer or two of them named, it takes back every pass so far |

The whole comment is read, and a hold on any line beats a pass on any other. It needs no `review` or `Verdict:` beside it:

- A heading such as `## Neon blind review R2` may carry its verdict further down. A pass counts only when every line from the heading
  to the verdict is plain too, so `Lint: PASS` or `Visual review only` in between means no code pass.
- Below a plain pass, any hold word counts, even a quoted one. The exceptions are whole sentences that say there is none or that it is
  over (`BLOCKING: none.`, `This supersedes my FIX FIRST.`, `The R1 FIX FIRST items are fixed.`) and a hold pinned to an older commit.
  Short words such as `HOLD` and `REJECT` count in capitals, or in any case after `Verdict:` or `I say`. `NON-BLOCKING` is no hold.
- A whole sentence that decides counts in any case, in a review, below a pass or from the Board: `Hold.`, `This PR is not ready.`,
  `Cannot merge.`, `Fix before merge.`, `Pass withheld.` The same words inside a longer sentence are everyday English.
- In a review, a line that starts `Verdict:` is a hold unless it plainly gives a pass: `Verdict: NOT A CODE PASS`, `Verdict: pending`.
- A comment is read as GitHub shows it. HTML comments are cut out one at a time, so words between two of them count, and tags and
  `&nbsp;` hide nothing.
- `withdrawn`, `superseded`, `cancelled` and the like anywhere in a passing comment take that pass back, even in a sentence about code.
- No list of wordings is ever complete. To pass or to hold for sure, post the plain line by itself: `Neon review: CODE PASS at <commit>`, `Neon: FIX FIRST`.
  Do the same when a pass is read as a hold or as taken back by mistake.
- `Visual review only`, `Scope: visual_only`, `Scope: look_check_only`, `I did not review the code` and the like on any line make the
  whole comment a picture verdict. A space, a hyphen and an underscore are the same there.
- GitHub's `Request changes` holds until an approval whose text is that plain `CODE PASS` line.

Each group is its own Godot start. A placeholder hull, a missing frame, a blank picture (one flat tint counts as blank) or a hang
marks that group FAILED, and the next group still runs. The job then ends FAILED and the packet names what is missing.

### The packet

`Downloads\voidsworn_test\where_ryan_plays\out_<time>_<n>\desk\`, a new folder every run, so two runs or two commits sit side by side:

- `sheets\` contact sheets, 1280 wide and never over 720 tall, with the code name on every picture. A taller sheet fails the job.
- `crops\` the same pictures at full size, pixels untouched, with the label and stamp below them.
- `clips\` one mp4 for each clip.
- `packet.json` every file with its size and hash, and each group as ok or with its problems. A group is ok only when every still
  and clip in the plan is there by name, each clip has its frames on disk (600 for the Sun), its log has no script or shader
  error, and its step ended with exit 0 in `steps.txt`. Each of the 24 ship pictures must be the file `look_bench` names for
  that ship and camera, at that camera's size, and each picture in the packet has one right path. Every frame of a clip is looked
  at before it is encoded: one blank frame fails the clip.

Nothing is written over or through a link. The capture script makes its own group folder and refuses one that is there, even an empty one. The
packet's files are made in a folder of their own and then created in the packet, where nothing may be yet. Each one is opened empty,
its folder is checked by identity all the way up to the drive, and only then is it written. So a folder swapped for a link during a
long encode stops the job, with nothing written where the link leads.

The job never writes to `Downloads\voidsworn_test\desk`. The Desk thread links to a packet when it picks one.

### Try it with no GPU

`--rehearse` runs a group headless: the same staging, rules and timing, with no pictures. It ends in `WHERE_RYAN_PLAYS_REHEARSED`,
which the job never accepts. Start it in a throwaway profile, like every local Godot run:

```
godot --headless --path godot --fixed-fps 60 --script res://bench/where_ryan_plays.gd -- --group one_shot_kill --out DIR --commit SHA --rehearse
godot --headless --path godot --script res://bench/where_ryan_plays.gd -- --selftest      the blank check and the core cue
node contrib/opus/tools/where_ryan_plays_tests.js
```
