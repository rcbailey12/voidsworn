# Paused detail agents (issue 2437)

The Board paused agents 4 to 6 (seams, insides, wrecks) on Nov 30 2026 15:00 UTC: they wait for Wave 0 item 5 (destruct v2) and
the section 11.6 proof slice (ship_exteriors_plan.md section 13). Their first-round work is kept here as patches so nothing is
lost; none of it is applied on this branch.

- seams.patch (base main dc8a73e7): cheaper, lower rivets, crisp plate edges, ordered rivet lines, row-tinted plates, strap
  reinforcement, a real louvre recess. S10 builds clean; no after pictures.
- insides.patch and wrecks.patch: new kits/voidsworn/insides.py and joints.py, each a dress(K, D) called from a hook in
  build_sheets/interior_kit.py that is NOT on this branch (interior_kit.py is shared and fixture-hashed; the hook comes back
  when these families resume). Both are over the triangle ceiling (+55 and +41 percent inside).
- *_drender_view.patch: view changes each agent made to drender.py (louvre close-up, gun-deck plan cut, a fixed break view).
- *_NOTES.md: each agent's notes.
