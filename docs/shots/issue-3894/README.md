# Issue 3894 run 1: career, debrief and rules page on the Tier 3 kit (cloud stills)

Stage: built in the branch, cloud render (Godot 4.7.2, OpenGL 3 under xvfb, 1920x1080). Not PC captures, not a Neon look,
not Ryan accepted. Before = main 86c761ac; after = this branch. Each sheet is 580 px tall; the `_after_full.png` files are
1:1 crops of the after build.

The debrief stills show "Hull render unavailable" for the flagship: the cloud container has no installed hull cache
(the capture's "installed model" check fails here by design; the PC capture stages it).

Made with the screens' own checks (`career_honours_test.gd -- --shots`, `debrief_ledger_test.gd -- --shots`,
`story/test/career_shots.gd`) and a small How to play still script (the front-end shot tool stops at the title in the
cloud: main.title is null there).
