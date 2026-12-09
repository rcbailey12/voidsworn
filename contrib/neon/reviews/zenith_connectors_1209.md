Model: gemini-4-neon

# Eclipse Zenith (D21_23) Mid-Section Connector Concept Record (Issue #3510)

Refs #3510. Concept pass only (zero code or hull edits).

## Ryan's Approved Pick (Dec 9 2026 16:39 UTC)

- **Pick:** `ZC-H2` Split-Arch Magnetic Couplers.
- **Ryan's direction:** Replace Zenith's industrial mid-section truss girders/scaffolding (`STRUTS` in `tools/blender/build_sheets/ships/deathless_E12.py`, originally added under R207) with advanced alien Eclipse architecture matching the approved Gatehouse finish (`PR #3378` / `PR #3501`). No continuous structural struts bridging spine to ring; instead, connect the central spine to the outer ring with the same sculpted lock-claw and magnetic-arc coupler language that joins the outer ring segments, following `ZC-2`'s swept crescent arch silhouette.
- **Approved concept card:** `docs/shots/issue-3510-neon/zc_h2_split_arch_concept.png` (915x720, painted directly over the approved `91750ad2` Gatehouse cam 26 render, labelled `concept, not build`).
- **Round overviews:**
  - `docs/shots/issue-3510-neon/zc_round1_overview.png` (Today vs `ZC-1`..`ZC-5`)
  - `docs/shots/issue-3510-neon/zc_round2_overview.png` (Today vs non-structural `ZC-3A`..`ZC-3E`)
  - `docs/shots/issue-3510-neon/zc_hybrids_overview.png` (Today + `ZC-3B` + hybrids `ZC-H1`..`ZC-H4`)

## Key Build Requirements (Carried to Build Issue)

1. **One model (R558):** Every crescent half-arch (spine root and ring inner-lip anchor), sculpted opposing lock-claw, outer ring segment lock-claw, and central core equatorial gyro-band is real machined Blender geometry in the Eclipse kit / `deathless_E12.py` wearing the approved Gatehouse satin violet-obsidian finish, never painted on.
2. **Authored energy couplers (RULEBOOK 6.9a):** Tight parallel cold violet-white magnetic lock filaments bridging the eight mid-arch floating air gaps and the side/aft outer ring segment gaps are authored Blender geometry/material strips (matching Eclipse's cold violet-white corona palette, zero green, zero code-drawn blobs).
3. **Bow firing lane stays open:** Keep the forward bow gap in front of the bow emitter completely clear of magnetic arcs (side and aft ring-segment gaps only).
4. **Variants & checks:** Applies cleanly to both base `deathless_E12` (`D21_23`) and turreted `d_harvester_t`, clears `T1`/`T2` and `EW-1` teardrop hood arcs, and passes `build.py fit`, `contact_check.py`, `check_export.py`, `authored_interiors_check.gd`, and `death_seam_check.gd`.
5. **R547 gate:** Review bake cam 26 and cam 170 stills + Neon look PASS + Ryan's R547 OK before any install or publish.