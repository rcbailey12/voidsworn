"""List saved Colab bakes that a later change makes stale (issue 3839).

The runner's per-ship fingerprint hashes only the ship's recipe, build sheet and inventory, so a bake saved before a
shared kit or pipeline fix still reads as current. This tool lists, for every saved ship in the given run folders, the
files changed between its bake pin and --pin that feed that ship.

  python tools/colab/stale_bakes.py --pin <sha> <run folder or label@sha=ship,ship ...> [--prove ship,ship]

A run folder holds run_manifest.json (its git_sha is the bake pin; saved ships are "completed" plus receipt-only
folders, as verify(partial=True) finds them). Without the folder, give label@<sha>=<ships> from the Board's notes.

Feeds are traced at each pin from that pin's own runner step list: each step's script, then its Python imports and
the file names it spells out, plus the ship's recipe, build sheet, inventory, concept and camera, its whole faction kit
folder and the shared kit files reached along those paths. A kit script that only takes review pictures counts as
pictures (see review_only); the battle lift a paint stack reads out of look.gd counts as model (see paint_lifts).
Selftests, tests and docs never count, except a file the recipe names (a concept camera under docs/ does).
Status per ship, most work first:
  REBAKE    a file that builds its model, paint or export changed (listed)
  PICTURES  only review pictures are stale (render, framing, concept camera, contact sheet): GLB and maps unchanged
  CHECKS    only a check step's file changed: the saved bake is the same model; re-run the checks if wanted
  CURRENT   nothing that feeds it changed
  DO_NOT_BAKE locked anchor in tools/colab/anchor_pins.json (frozen_do_not_bake or graft_do_not_bake /
              "graft, do not bake"): never rebake; graft-only anchors are also broken out in summary/JSON output
--prove rebuilds a REBAKE ship at both pins (bake_sheet, then export7) and compares the exports. A difference proves
the rebake. A match flips it to CURRENT only at the production bake size and samples (--prove-res, --prove-samples);
the default 512 px / 4 sample proxy can hide map changes, so a proxy match only narrows the follow-up. Needs BLENDER
(a Blender, or the pip-bpy shim of contrib/opus/tools/issue3794/blender_shim_run.py) and makes git worktrees under
--scratch.
"""
import argparse
import ast
from functools import lru_cache
import hashlib
import json
import os
from pathlib import Path, PurePosixPath
import re
import struct
import subprocess
import sys
import types

ROOT = Path(os.environ["VOIDSWORN_REPO"]) if "VOIDSWORN_REPO" in os.environ else Path(__file__).resolve().parents[2]
sys.path.insert(0, str(Path(__file__).resolve().parent))
import colab_bake_runner as runner  # noqa: E402

KITS = "tools/blender/kits"
SHARED = KITS + "/shared"
SEARCH = ("tools/blender/r209", "tools/recipe", "tools/blender/build_sheets", SHARED, KITS)
# Runner steps that only judge a bake, and ones that only make review pictures. Every other step builds the model,
# its paint or its export.
CHECK_STEPS = re.compile(r"^(fit|score\d|thirds\d|outline\d|gate\d|contract|audit|audit_selftest|battle|"
                         r"standing_\w+|stack_cover|surface|detail|paint|licences|lights|guard|export_check|"
                         r"export_selftest|production_check)$")
PICTURE_STEPS = re.compile(r"^(concept|render|render_concept|render_far|blink)$")
RUNNER = "tools/colab/colab_bake_runner.py"
# Runner functions whose change alters what a bake builds, or only its review pictures. A change anywhere else in the
# runner (verify, receipts, planning, Drive staging) leaves saved bakes as they are. Module-level lines (VERSION,
# paths) count as model inputs.
RUNNER_MODEL = {"python", "blender", "ship_steps", "station_steps", "run_steps", "build", "reference",
                "sheet_sources", "Step"}
RUNNER_PICTURES = {"contact_sheet"}
# Exact SHA-256 transitions of runner_parts source, in bake -> publish order. Each maps
# the ships it does not leave unchanged to what it can change for them ("pictures" or
# "model"); every other ship's bake is as it was.
# PR 3883: build forwards the optional size (default None), and ship_steps still
# uses the recipe size or 4096 when unset. judge also compares both step lists.
# PR 3911: reference dumps the sheet for a recipe marked "reference": "sheet" (only
# hegemony_HB1) and drops the HF1D fallback to HB1's cached reference. The reference
# feeds checks and the concept-camera fit only (bake_sheet ignores B0, export7 never
# reads it), so for those two it changes pictures; every other ship takes the same path.
REVIEWED_DEFAULT_EDITS = {
    ("build", "81091fb74087331b0b13c90cbf70c9d607d6f007ebee0e73c48c0acdad1f104b",
              "c52334ee550389b9afa959e081baf59ce038a2c535cb5cbd596542a750fe0fa0"): {},
    ("ship_steps", "dd3a88a1d1f483b253b2344b17da85a901b465414adac79700669ac42591ce80",
                   "7f2728b1c929021941935b3295dd7d11e6bb555db47b7715a1ea790014d8d922"): {},
    ("reference", "b39d3cfd171049cc610911e6b93dcc39bc06c1713f79aad0e0bc63ed64d3c39b",
                  "7df4dfbf6bd488591f26be81a988a67bb02681fee2d80580f125971e21d1a388"):
        {"hegemony_HB1": "pictures", "hegemony_HF1D": "pictures"},
}
# Issue 4404: exact SHA-256 transitions (path, before, after) of files that change nothing for a ship whose json has no
# "atlas": 2, because every new line there sits behind that switch or is a table only it reads. look.gd only gains lines
# for VS_KEY_ELEV, and the lifts and lights the kits read out of it stand as they were. An opted ship is baked again, and
# so is every ship once a file differs from its reviewed text by one byte.
# A row is one whole step from bake pin to target and rows never chain, so a file edited again needs a row from every
# earlier text to its newest one. Issue 4416 is the second edit of paint_stack.py: it only drops the lights that the
# layout's own diet emptied, inside the same switch.
REVIEWED_KIT_EDITS = {
    ("tools/blender/kits/shared/paint_stack.py",
     "d757e6fa10ab03b1ea4ca46bbf1d5cdde5b8fa17f2efa6868170c4357301f80a",
     "1241190a9809c65aa1aeabdf7cb1708dff517c5fd0889ad187dfdd743cd11a2b"),
    ("tools/blender/kits/shared/paint_stack.py",
     "d757e6fa10ab03b1ea4ca46bbf1d5cdde5b8fa17f2efa6868170c4357301f80a",
     "91ed438830de622d104356781380171f2d05545f216ec4325958edb2a06a2ec5"),
    ("tools/blender/kits/shared/paint_stack.py",
     "1241190a9809c65aa1aeabdf7cb1708dff517c5fd0889ad187dfdd743cd11a2b",
     "91ed438830de622d104356781380171f2d05545f216ec4325958edb2a06a2ec5"),
    ("tools/blender/r209/bake_sheet.py",
     "1e8a35027abc3c63fe2d2e86e52752aacd2799b9802548e7de0b9018665452db",
     "31aa81e3fca43968c43d00e22402c94e6123d179effb22c79e04739e631376f3"),
    ("tools/recipe/export7.py",
     "5cc55641acd571ed37bcb01839fc8ee441299b18473090698ffa27979730eeea",
     "01454e7857bc45610101faf2c24644adff42015dd80c6be9a5da2d2c07bc2d6c"),
    ("tools/recipe/surface_gate.py",
     "00f241a7ed622bab41413666ac9f23793c9eeaf17c607f28fbbbad57a21b0872",
     "3e80100b09b4d72932612b70e5b50f17a22c365fc8756303f0fb406ebdc71b8f"),
    ("tools/blender/kits/chorus/stack.py",
     "fcdc7c261ed168e822caf9816639c8a596a2f5d8b3d78cff5fe7e4df90279c4c",
     "46d0de166fd2fb438094e868111dd5de576659cd2e0185a4539d48ff02556cec"),
    ("tools/blender/kits/eclipse/stack.py",
     "04a5d4abce145d860e6402a96a2039abe5ff0ba03aa218b52fdba1126873ee80",
     "ad2247332ef56826040aca7fc5e4fc9bf6f9a628ad0e45fb966822bea5f13e44"),
    ("tools/blender/kits/hegemony/stack.py",
     "3fad422fd3e75b1a7ef7b0865b654982909c45d30017f8206458ec9a7593e611",
     "3232167c0022b896c83478ca75d0c5a8572e8d4a180459d1876686249a0e0eb8"),
    ("tools/blender/kits/hullbreakers/stack.py",
     "fd80cab038b8adbfb6ac3d2300e010e756f08994c8ac4335fd93816634e68b55",
     "8f14292cdf5db8757e32fbfbb9ae9b15010e352a9fee7f4ff854c671474125ed"),
    ("tools/blender/kits/ithar/stack.py",
     "71425cc6b27b7e0e05742b7351b7b79a107ed86de60110713e9fad9e7b398ed1",
     "95bfc98b7e5aea3227ef6d8346d532cfaf311d179bc3661df0cf38a93c31dde8"),
    ("tools/blender/kits/voidsworn/stack.py",
     "b467533ddce0a31d742ba36685607a52d4c04c56d2bb6c4f7ca8091f9c58ce50",
     "ab2b671fad93ded271e2e65b4f0a7b0369dd0e142870ac5633f36cb4579a9a5d"),
    ("godot/render/look.gd",
     "2c4a5798ef477fc7b327aca04a5541de807f0017fc00b5840888841a12932b84",
     "c6268d1b3274c5cfb925289f971d416a428d521cee54705e51567a7576c87da1"),
}
ATLAS_LAYOUT = SHARED + "/atlas_v2.py"
# Issue 4447: a kit script with such a name takes review pictures, unless something else names it (review_only).
REVIEW_SCRIPT = re.compile(KITS + r"/\w+/(render|review)_\w+\.py")
LOOK = "godot/render/look.gd"
PAINT_COLORS = SHARED + "/paint_colors.py"
LIFT_ROW = r'"%s":\s*\{[^}]*"lift":\s*([0-9.]+)'  # as battle_lift in PAINT_COLORS spells it
ANCHOR_PINS = "tools/colab/anchor_pins.json"
GRAFT_DO_NOT_BAKE_POLICIES = frozenset(("graft_do_not_bake", "graft, do not bake"))
FROZEN_DO_NOT_BAKE_POLICIES = frozenset(("frozen_do_not_bake", "frozen, do not bake"))
DO_NOT_BAKE_POLICIES = FROZEN_DO_NOT_BAKE_POLICIES | GRAFT_DO_NOT_BAKE_POLICIES
SHARD_MANIFEST_NAMES = frozenset(("manifest.json", "pack.json", "shard_pack_manifest.json"))
SHARD_MANIFEST_SUFFIX = "shard_pack_manifest.json"
RANK = ("DO_NOT_BAKE", "CURRENT", "CHECKS", "PICTURES", "REBAKE")


def _norm_policy(policy):
    if not isinstance(policy, str):
        return ""
    return re.sub(r"\s+", " ", policy.strip().lower())


def load_anchor_pins(rev=None):
    """Read tools/colab/anchor_pins.json at rev (when present in git) or from ROOT."""
    try:
        text = show(rev, ANCHOR_PINS) if rev is not None else None
    except subprocess.CalledProcessError:
        text = None
    if text is None:
        path = ROOT / ANCHOR_PINS
        if not path.is_file():
            return {}
        text = path.read_text(encoding="utf-8")
    data = json.loads(text)
    pols = data.get("do_not_bake_policies", []) if isinstance(data, dict) else None
    runner.require(isinstance(data, dict) and isinstance(data.get("anchors"), dict)
                   and isinstance(pols, list) and all(isinstance(p, str) for p in pols), f"Invalid {ANCHOR_PINS}")
    return data


def anchor_policy(name, rev=None):
    """Return normalized anchor policy metadata for name (runner name or ship code), else None."""
    data = load_anchor_pins(rev) if name else {}
    policies = {_norm_policy(p) for p in data.get("do_not_bake_policies", ())} | DO_NOT_BAKE_POLICIES
    for code, entry in data.get("anchors", {}).items():
        if not isinstance(entry, dict):
            continue
        ship_code, runner_name = entry.get("ship_code", code), entry.get("runner_name")
        if name in {code, ship_code, runner_name} - {None, ""}:
            raw_policy = entry.get("bake_policy") or ""
            norm_pol = _norm_policy(raw_policy)
            is_graft = norm_pol in GRAFT_DO_NOT_BAKE_POLICIES
            is_frozen = norm_pol in FROZEN_DO_NOT_BAKE_POLICIES
            is_dnb = norm_pol in policies
            if is_graft:
                canonical = "graft_do_not_bake"
                state = "graft, do not bake"
            elif is_frozen:
                canonical = "frozen_do_not_bake"
                state = "frozen, do not bake"
            elif is_dnb:
                canonical = norm_pol
                state = "do_not_bake"
            else:
                canonical = norm_pol or None
                state = None
            return {
                "code": code,
                "ship_code": ship_code,
                "runner_name": runner_name,
                "bake_policy": raw_policy,
                "canonical_policy": canonical,
                "pass_label": entry.get("pass_label") or "",
                "is_do_not_bake": is_dnb,
                "is_graft_only": is_graft,
                "anchor_state": state,
            }
    return None


def is_graft_do_not_bake(name, rev=None):
    """True when name is an allowlisted graft-only anchor (graft_do_not_bake / 'graft, do not bake')."""
    info = anchor_policy(name, rev)
    return bool(info and info["is_graft_only"])


def do_not_bake_reason(name, rev=None):
    """Return lock reason when name (runner name or ship code) has a DO_NOT_BAKE policy, else None."""
    info = anchor_policy(name, rev)
    if not info or not info["is_do_not_bake"]:
        return None
    label = f", {info['pass_label']}" if info["pass_label"] else ""
    tag = " [graft, do not bake]" if info["is_graft_only"] and "graft, do not bake" not in info["bake_policy"].lower() else ""
    return f"{ANCHOR_PINS}: {info['ship_code']} ({info['runner_name'] or info['code']}) bake_policy={info['bake_policy']}{label}{tag}"


def anchor_pin_mismatches(pins_data, manifest_data):
    """Return drift lines between anchor_pins.json and godot/assets/ships/manifest.json."""
    ships = manifest_data.get("ships", {}) if isinstance(manifest_data, dict) else {}
    anchors = pins_data.get("anchors", {}) if isinstance(pins_data, dict) else {}
    if not anchors:
        return [f"{ANCHOR_PINS}: no anchors pinned"]
    errors = []
    for code, entry in sorted(anchors.items()):
        pinned = entry.get("files") if isinstance(entry, dict) else None
        if code not in ships or not isinstance(pinned, dict) or not pinned:
            errors.append(f"{code}: missing from ship manifest or empty pin map")
            continue
        live = ships[code].get("files", {})
        errors.extend(f"{code}/{f}: pin {pinned.get(f)} != manifest {live.get(f)}"
                      for f in sorted(set(pinned) | set(live)) if pinned.get(f) != live.get(f))
    return errors


def kind_of(label):
    return "check" if CHECK_STEPS.match(label) else "pictures" if PICTURE_STEPS.match(label) else "model"
FILE_WORD = re.compile(r"^[\w.\-/]+\.(py|json|npz|gd|png|jpg|glb|txt|csv|blend)$")


def excluded(path):
    """Selftests, tests and docs never count."""
    p = PurePosixPath(path)
    return (p.suffix in (".md", ".bat", ".ps1", ".ipynb") or path.startswith(("docs/", ".github/"))
            or re.search(r"(_selftest|_tests?|^test_\w+)\.(py|js|ps1|gd)$", p.name) is not None
            or "/test/" in path or "/tests/" in path or "/fixtures/" in path)


def git(*args):
    return subprocess.run(["git", "-C", str(ROOT), *args], check=True, capture_output=True, text=True).stdout


@lru_cache(maxsize=None)
def resolve(rev):
    return git("rev-parse", "--verify", rev + "^{commit}").strip()


@lru_cache(maxsize=None)
def tree(rev):
    return frozenset(git("ls-tree", "-r", "--name-only", rev).splitlines())


@lru_cache(maxsize=None)
def _show_bytes_cached(root_str, rev, path):
    return subprocess.run(["git", "-C", root_str, "show", f"{rev}:{path}"], check=True,
                          capture_output=True).stdout


def show_bytes(rev, path):
    if path not in tree(rev):
        return None
    return _show_bytes_cached(str(ROOT), rev, path)


@lru_cache(maxsize=None)
def show(rev, path):
    if path not in tree(rev):
        return None
    return subprocess.run(["git", "-C", str(ROOT), "show", f"{rev}:{path}"], check=True,
                          capture_output=True).stdout.decode("utf-8", "replace")


def is_shard_manifest(path):
    """True when path is a shard manifest (manifest.json, pack.json, or *shard_pack_manifest.json)."""
    name = PurePosixPath(path).name
    return (name in SHARD_MANIFEST_NAMES or name.endswith(SHARD_MANIFEST_SUFFIX)
            or name.endswith(("_manifest.json", "_pack.json")))


def is_shard_asset(path):
    return path.endswith(".npz") or is_shard_manifest(path)


def _manifest_shard_paths(rev, manifest_path):
    """Resolve tracked .npz shard paths declared inside a shard manifest JSON at rev."""
    text = show(rev, manifest_path)
    if text is None:
        return ()
    try:
        doc = json.loads(text)
    except ValueError:
        return ()
    if not isinstance(doc, dict):
        return ()
    have = tree(rev)
    parent = PurePosixPath(manifest_path).parent.as_posix()
    names = []
    for key in ("shard_order",):
        val = doc.get(key)
        if isinstance(val, list):
            names.extend(v for v in val if isinstance(v, str))
    shards_val = doc.get("shards")
    if isinstance(shards_val, list):
        for item in shards_val:
            if isinstance(item, str):
                names.append(item)
            elif isinstance(item, dict):
                for fk in ("file", "path"):
                    if isinstance(item.get(fk), str):
                        names.append(item[fk])
    files_val = doc.get("files")
    if isinstance(files_val, list):
        names.extend(v for v in files_val if isinstance(v, str))
    elif isinstance(files_val, dict):
        names.extend(k for k in files_val if isinstance(k, str))

    out = set()
    for rel in names:
        cand = norm(f"{parent}/{rel}" if parent and parent != "." else rel)
        if cand and cand in have and cand.endswith(".npz") and not excluded(cand):
            out.add(cand)
        else:
            direct = norm(rel)
            if direct and direct in have and direct.endswith(".npz") and not excluded(direct):
                out.add(direct)
    # If a manifest.json or pack.json sits in a dedicated shard folder without an explicit file list,
    # include tracked .npz files directly inside that folder (never the shared ships/ root).
    if not out and parent not in ("", ".", "tools/blender/build_sheets/ships", "tools/recipe/ships"):
        if PurePosixPath(manifest_path).name in ("manifest.json", "pack.json"):
            prefix = parent + "/"
            for p in have:
                if p.startswith(prefix) and p.endswith(".npz") and not excluded(p):
                    out.add(p)
    return tuple(sorted(out))


def _owner_sheet_stem(fname, sibling_stems):
    """Return the longest sibling sheet stem that owns flat file fname in ships/, or None."""
    best = None
    for stem in sibling_stems:
        if fname == f"{stem}.npz" or fname.startswith(stem + "_"):
            if best is None or len(stem) > len(best):
                best = stem
    return best


def _sheet_shard_paths(rev, sheet_name, recipe_data=None):
    """Tracked .npz shards and shard manifests colocated in this ship's build-sheet dir or shards/ folder."""
    if not sheet_name:
        return ()
    have = tree(rev)
    ships_root = "tools/blender/build_sheets/ships"
    prefixes = [
        f"{ships_root}/{sheet_name}/",
        f"{ships_root}/{sheet_name}_shards/",
        f"{ships_root}/shards/{sheet_name}/",
    ]
    if "/" in sheet_name:
        sheet_dir = PurePosixPath(sheet_name).parent.as_posix()
        if sheet_dir and sheet_dir != ".":
            prefixes.append(f"{ships_root}/{sheet_dir}/")

    # Resolve exact ownership for flat sibling files in ships/ using all known sibling sheet stems
    # and any explicit shard manifest prefixes in ships/, so a shorter stem (e.g. voidsworn_S1)
    # never claims shards belonging to a longer sibling sheet (e.g. voidsworn_S1_alt).
    sibling_stems = {
        PurePosixPath(p).stem
        for p in have
        if PurePosixPath(p).parent.as_posix() == ships_root
        and p.endswith(".py")
        and not excluded(p)
        and not PurePosixPath(p).stem.endswith("_inv")
    }
    sibling_stems.add(sheet_name)

    flat_manifests = sorted(
        p for p in have
        if PurePosixPath(p).parent.as_posix() == ships_root
        and is_shard_manifest(p)
        and not excluded(p)
    )
    other_manifest_owned = set()
    own_manifest_files = set()
    for mp in flat_manifests:
        mname = PurePosixPath(mp).name
        owner = _owner_sheet_stem(mname, sibling_stems)
        text = show(rev, mp)
        manifest_prefix = ""
        if text is not None:
            try:
                doc = json.loads(text)
            except ValueError:
                doc = None
            if isinstance(doc, dict) and isinstance(doc.get("prefix"), str):
                manifest_prefix = doc["prefix"].strip()
        if manifest_prefix:
            pref_stem = manifest_prefix.rstrip("_")
            if pref_stem and pref_stem != sheet_name:
                other_manifest_owned.add(mp)
                other_manifest_owned.update(_manifest_shard_paths(rev, mp))
                continue
            if pref_stem == sheet_name:
                own_manifest_files.add(mp)
                own_manifest_files.update(_manifest_shard_paths(rev, mp))
                continue
        if owner == sheet_name:
            own_manifest_files.add(mp)
            own_manifest_files.update(_manifest_shard_paths(rev, mp))
        elif owner is not None:
            other_manifest_owned.add(mp)
            other_manifest_owned.update(_manifest_shard_paths(rev, mp))

    found = set(own_manifest_files)
    for p in have:
        if excluded(p):
            continue
        if any(p.startswith(pref) for pref in prefixes) and is_shard_asset(p):
            found.add(p)
            continue
        if PurePosixPath(p).parent.as_posix() == ships_root and is_shard_asset(p):
            if p in other_manifest_owned:
                continue
            fname = PurePosixPath(p).name
            if _owner_sheet_stem(fname, sibling_stems) == sheet_name:
                found.add(p)

    if isinstance(recipe_data, dict):
        raw_refs = []
        for rk in ("shards", "shard_dir", "shard_manifest", "pack_manifest", "pack"):
            val = recipe_data.get(rk)
            if isinstance(val, str) and val.strip():
                raw_refs.append(val.strip())
            elif isinstance(val, list):
                raw_refs.extend(v.strip() for v in val if isinstance(v, str) and v.strip())
        for ref in raw_refs:
            for base in ("", ships_root):
                c = norm(f"{base}/{ref}" if base else ref)
                if not c:
                    continue
                if c in have and not excluded(c):
                    found.add(c)
                pref = c.rstrip("/") + "/"
                for p in have:
                    if p.startswith(pref) and is_shard_asset(p) and not excluded(p):
                        found.add(p)

    for mp in sorted(p for p in found if is_shard_manifest(p)):
        found.update(_manifest_shard_paths(rev, mp))
    return tuple(sorted(found))


def changed(old, new):
    """Every changed path; feeds() decides which ones count (a recipe-named docs file can)."""
    return git("diff", "--name-only", "--no-renames", old, new).splitlines()


def norm(path):
    parts = []
    for bit in PurePosixPath(path).parts:
        if bit == "..":
            if not parts:
                return None
            parts.pop()
        elif bit != ".":
            parts.append(bit)
    return "/".join(parts)


def kit_dirs(rev):
    return {p.split("/")[3] for p in tree(rev) if p.startswith(KITS + "/") and p.count("/") >= 4}


def faction_guard(test, kits):
    """Kit folders an `if` test picks out, as in `code.startswith('ithar_')` or `fac == 'ithar'` (issue 3935).
    Empty when the test is not a plain faction pick: a negation (not, !=, not in) or a string that names no kit
    folder makes the branch count for every ship, as before."""
    found = set()
    for n in ast.walk(test):
        if isinstance(n, ast.Not) or isinstance(n, (ast.NotEq, ast.NotIn, ast.IsNot)):
            return frozenset()
        if isinstance(n, ast.Constant) and isinstance(n.value, str):
            word = n.value[:-1] if n.value.endswith("_") else n.value
            if word not in kits:
                return frozenset()
            found.add(word)
    return frozenset(found)


def interior_glass_calls(top):
    """Calls reached only through the interior dresser's Glasswright switch (issue 3941).

    The loader spells out 'ithar', while dress() separately spells out 'rooms.py' for the ship's
    own kit. Only narrow this module's indirect loads when the pin still proves the guard.
    """
    nodes = list(ast.walk(top))
    writes = [n for n in nodes if isinstance(n, ast.Attribute) and n.attr == "glass"
              and isinstance(n.ctx, (ast.Store, ast.Del))]
    if len(writes) != 1:
        return set()
    guarded = set()
    for fn in nodes:
        if not isinstance(fn, ast.FunctionDef) or fn.name != "__init__":
            continue
        for i, stmt in enumerate(fn.body):
            if not (isinstance(stmt, ast.Assign) and stmt.targets == writes
                    and ast.unparse(stmt.targets[0]) == "self.glass"
                    and ast.unparse(stmt.value) == "faction == 'ithar'"):
                continue
            for branch in fn.body[i + 1:]:
                if isinstance(branch, ast.If) and ast.unparse(branch.test) == "self.glass":
                    guarded.update(n for child in branch.body for n in ast.walk(child) if isinstance(n, ast.Call))

    # _gw_zones itself calls _glass_module. Follow in caller order, and require every use of
    # each private helper to be a guarded direct call. An alias or a new unguarded call vetoes it.
    for name in ("_gw_zones", "_glass_module"):
        defs = [n for n in top.body if isinstance(n, ast.FunctionDef) and n.name == name]
        uses = {n for n in nodes if isinstance(n, ast.Name) and n.id == name}
        if len(defs) == 1 and not defs[0].decorator_list and uses and uses <= {call.func for call in guarded}:
            guarded.update(n for stmt in defs[0].body for n in ast.walk(stmt) if isinstance(n, ast.Call))
    return guarded


def atlas_opted(name, rev):
    """Does this ship's json at rev ask for atlas layout v2 (issue 4404)?"""
    return json.loads(show(rev, f"tools/recipe/ships/{name}.json") or "{}").get("atlas") == 2


def reviewed_kit_edit(name, pin, target, path):
    """True when the change of path between the pins is a reviewed one and this ship does not opt into what it adds."""
    old, new = show(pin, path), show(target, path)
    if old is None or new is None or atlas_opted(name, target):
        return False
    return (path, *(hashlib.sha256(t.encode()).hexdigest() for t in (old, new))) in REVIEWED_KIT_EDITS


@lru_cache(maxsize=None)
def layout_guarded(rev, path):
    """Does path load atlas_v2 only behind the ship json's own switch (issue 4404)? Then it feeds opted ships alone.
    Any other import, spelling or meaning of the switch makes it count for every ship."""
    top = ast.parse(show(rev, path))
    switch = [n for n in ast.walk(top) if isinstance(n, ast.Name) and n.id == "atlas2" and not isinstance(n.ctx, ast.Load)]
    says = [ast.unparse(n) for n in ast.walk(top) if isinstance(n, ast.Assign) and n.targets == switch]
    if says != ["atlas2 = INFO.get('atlas') == 2"] or any("atlas_v2" in f for f in scan(rev, path)[1]):
        return False

    def loads(nodes):
        return {n for node in nodes for n in ast.walk(node) if isinstance(n, (ast.Import, ast.ImportFrom))
                and "atlas_v2" in {getattr(n, "module", None), *(a.name for a in n.names)}}
    inside = [child for n in ast.walk(top) if isinstance(n, ast.If) and ast.unparse(n.test) == "atlas2" for child in n.body]
    return loads([top]) == loads(inside)


@lru_cache(maxsize=None)
def review_only(rev):
    """Kit scripts at rev that only take review pictures (issue 4447): named render_* or review_*, and named by no other
    file under tools/ but each other. Kits load scripts by path or bare name at run time, so any other mention, even in
    a comment, keeps the script a model input like the rest of its kit."""
    mine = {p for p in tree(rev) if REVIEW_SCRIPT.fullmatch(p) and not excluded(p)}
    named_by = {}
    for path in mine:
        done = subprocess.run(["git", "-C", str(ROOT), "grep", "-lwF", "-e", PurePosixPath(path).stem, rev, "--", "tools"],
                              capture_output=True, text=True)
        runner.require(done.returncode in (0, 1), f"git grep failed at {rev[:8]}: {done.stderr}")  # 1 is no match
        named_by[path] = {f for f in (ln.split(":", 1)[1] for ln in done.stdout.splitlines()) if not excluded(f)}
    while True:
        loaded = {p for p in mine if named_by[p] - mine}
        if not loaded:
            return frozenset(mine)
        mine -= loaded


def paint_lifts(rev, fed):
    """{faction: battle lift} that this ship's model files take out of look.gd at rev by battle_lift('<faction>')
    (issue 4447). The trace cannot follow that read, and Hullbreaker paint carries the number, so a new lift is a new
    paint while any other look.gd line is not. None stands for a number this cannot read."""
    factions = {f for p, kind in fed.items() if kind == "model" and p.endswith(".py")
                for f in re.findall(r"\bbattle_lift\(\s*['\"](\w+)['\"]", show(rev, p) or "")}
    known = LIFT_ROW in (show(rev, PAINT_COLORS) or "")
    rows = {f: re.search(LIFT_ROW % f, show(rev, LOOK) or "") for f in factions}
    return {f: m[1] if m and known else None for f, m in rows.items()}


@lru_cache(maxsize=None)
def scan(rev, path):
    """Imports (module names), spelled-out file names, words passed to calls in one Python file at rev, and
    ((word, kits), ...) for call words that appear only inside faction-guarded branches (issue 3935)."""
    text = show(rev, path)
    if text is None:
        return (), (), (), ()
    try:
        top = ast.parse(text)
    except SyntaxError:  # still counts as a feed; its own references are just unknown
        return (), (), (), ()
    kits = kit_dirs(rev)
    # each call's enclosing faction guards: the body of `if code.startswith('ithar_'):` runs only for that kit
    guards_of = {}

    def walk(node, guards):
        if isinstance(node, ast.Call):
            guards_of[id(node)] = guards
        if isinstance(node, ast.If):
            walk(node.test, guards)
            pick = faction_guard(node.test, kits)
            for child in node.body:
                walk(child, guards | pick if pick else guards)
            for child in node.orelse:
                walk(child, guards)
            return
        for child in ast.iter_child_nodes(node):
            walk(child, guards)

    walk(top, frozenset())
    if path == "tools/blender/build_sheets/interior_kit.py":
        for call in interior_glass_calls(top):
            guards_of[id(call)] |= {"ithar"}
    nodes = list(ast.walk(top))
    mods, words, called = set(), set(), set()
    picked = {}  # word -> kits of every guard it sits under, or None once one unguarded call passes it
    for n in nodes:
        if isinstance(n, ast.Call):
            here = {c.value for a in [*n.args, *(k.value for k in n.keywords)] for c in ast.walk(a)
                    if isinstance(c, ast.Constant) and isinstance(c.value, str)}
            called |= here
            guards = guards_of.get(id(n), frozenset())
            for w in here:
                if not guards:
                    picked[w] = None
                elif picked.get(w, frozenset()) is not None:
                    picked[w] = picked.get(w, frozenset()) | guards
        if isinstance(n, ast.Import):
            mods |= {a.name for a in n.names}
        elif isinstance(n, ast.ImportFrom) and n.module and not n.level:
            mods.add(n.module)
            mods |= {n.module + "." + a.name for a in n.names}
        elif isinstance(n, ast.Constant) and isinstance(n.value, str) and len(n.value) < 200:
            words.add(n.value)
    files = tuple(sorted(w for w in words if FILE_WORD.match(w)))
    # words handed to a call (a kit name to _load_kit or os.path.join), not ones only compared against
    guarded = tuple(sorted((w, g) for w, g in picked.items() if g is not None))
    return tuple(sorted(mods)), files, tuple(sorted(called)), guarded


def references(rev, path, own_kits):
    """Repo files one Python file reaches at rev: resolved imports, then spelled-out files."""
    mods, files, words, guarded = scan(rev, path)
    only_for = dict(guarded)
    here = str(PurePosixPath(path).parent)
    dirs = [here, *SEARCH, *(f"{KITS}/{k}" for k in sorted(own_kits))]
    have = tree(rev)
    out = set()
    for mod in mods:
        rel = mod.replace(".", "/")
        for d in dirs:
            hit = next((c for c in (f"{d}/{rel}.py", f"{d}/{rel}/__init__.py") if c in have), None)
            if hit:
                out.add(hit)
                break
    for word in files:
        for d in ("", here, *dirs):
            c = norm(f"{d}/{word}" if d else word)
            if c in have:
                out.add(c)
    # os.path.join(KITS, 'ithar', 'hull.py'): a kit folder spelled out with a file name in the same script
    # A kit named only under `if code.startswith('ithar_'):` loads only for that kit's ships (issue 3935); an
    # unguarded load (kit.py's HP = _load_kit('hullbreakers') at import) still feeds every ship.
    for kit in kit_dirs(rev) & set(words):
        if kit in only_for and not only_for[kit] & set(own_kits):
            continue
        for word in files:
            c = f"{KITS}/{kit}/{word}"
            if c in have:
                out.add(c)
    return out


@lru_cache(maxsize=None)
def runner_at(rev):
    """That pin's own colab_bake_runner.py as a module (its ROOT is this repo), so each pin's plan is its own."""
    text = show(rev, RUNNER)
    runner.require(text is not None, f"{RUNNER} is not in {rev[:8]}")
    mod = types.ModuleType(f"colab_bake_runner_{rev[:12]}")
    mod.__file__ = str(ROOT / RUNNER)
    sys.modules[mod.__name__] = mod  # dataclasses look their module up while the class is made
    os.environ.setdefault("VOIDSWORN_REPO", str(ROOT))
    exec(compile(text, mod.__file__, "exec"), mod.__dict__)
    return mod


def runner_parts(rev):
    """{top-level function or class name: source} plus '<module>' for every other top-level line of that runner."""
    text = show(rev, RUNNER) or ""
    parts = {"<module>": []}
    for node in ast.parse(text).body:
        seg = ast.get_source_segment(text, node) or ""
        if isinstance(node, (ast.FunctionDef, ast.ClassDef)):
            parts[node.name] = seg
        elif not (isinstance(node, ast.Expr) and isinstance(getattr(node, "value", None), ast.Constant)):
            parts["<module>"].append(seg)
    parts["<module>"] = "\n".join(parts["<module>"])
    return parts


def runner_change(pin, target, ship=None):
    """('model' | 'pictures' | None, names): what a runner edit between the pins can change in this saved ship's bake.
    Without a ship, a reviewed edit counts as the most it can change for any ship."""
    a, b = runner_parts(pin), runner_parts(target)

    def counts_as(name):
        if name not in a or name not in b:
            return "model"
        ships = REVIEWED_DEFAULT_EDITS.get((name, hashlib.sha256(a[name].encode()).hexdigest(),
                                            hashlib.sha256(b[name].encode()).hexdigest()))
        if ships is None:
            return "model"
        if ship is None:
            return "model" if "model" in ships.values() else "pictures" if ships else None
        return ships.get(ship)

    names = sorted(n for n in set(a) | set(b) if a.get(n) != b.get(n))
    kinds = {n: "model" if n == "<module>" else counts_as(n) if n in RUNNER_MODEL
             else "pictures" if n in RUNNER_PICTURES else None for n in names}
    model = [n for n in names if kinds[n] == "model"]
    if model:
        return "model", model
    pictures = [n for n in names if kinds[n] == "pictures"]
    return ("pictures", pictures) if pictures else (None, [])


@lru_cache(maxsize=None)
def plan(name, rev, job=Path("/stale_bakes_job")):
    """That pin's runner step list for this ship, read with the recipe at rev: [(label, argv, repo paths relative)]."""
    mod = runner_at(rev)

    def read_at(p):
        p = Path(p)
        rel = p.relative_to(ROOT).as_posix() if p.is_absolute() and p.is_relative_to(ROOT) else str(p)
        text = show(rev, rel)
        runner.require(text is not None, f"{rel} is not in {rev[:8]}")
        return json.loads(text)

    original = mod.read
    mod.read = read_at
    try:
        listed = list(mod.station_steps(job) if name == "station" else mod.ship_steps(name, job, None))
    finally:
        mod.read = original
    root = str(ROOT) + os.sep
    return tuple((s.label, tuple("@" + Path(a).relative_to(ROOT).as_posix() if a.startswith(root) else
                            "<python>" if a == sys.executable else a for a in map(str, s.argv))) for s in listed)


def steps(name, rev):
    """(label, repo scripts) per runner step."""
    return [(label, sorted(a[1:] for a in argv if a.startswith("@"))) for label, argv in plan(name, rev)]


def seeds(name, rev):
    """{path: kind} of files that feed this ship directly besides the step scripts, and its own kit folders.
    The recipe, sheet and inventory build the model; the concept, its alpha cutout and its camera only frame review
    pictures (issue 3868: a PNG-only edit to concept_alpha was missed; an edit to the recipe json's concept_alpha line
    still counts as REBAKE through the recipe)."""
    files = {}
    if name == "station":
        return files, {"hegemony_station"}
    recipe = f"tools/recipe/ships/{name}.json"
    text = show(rev, recipe)
    if text is None:
        return files, set()
    s = json.loads(text)
    files[recipe] = "model"
    kits = {s.get("faction")} - {"", None}
    sheet = f"tools/blender/build_sheets/ships/{s.get('sheet')}"
    for c, kind in ((sheet + ".py", "model"), (sheet + "_inv.py", "model"), (s.get("concept") or "", "pictures"),
                    (s.get("concept_alpha") or "", "pictures"), (s.get("concept_camera") or "", "pictures")):
        if c and c in tree(rev):
            files[c] = kind
    body = show(rev, sheet + ".py") or ""
    kits |= set(re.findall(r"^KIT\s*=\s*['\"](\w+)['\"]", body, re.M))
    # Tracked .npz shards and shard manifests colocated with this ship's build sheet or shards/ folder.
    for spath in _sheet_shard_paths(rev, s.get("sheet"), s):
        files.setdefault(spath, "model")
    # other build sheets or cameras the sheet names (variants built on a base sheet, extra camera files)
    for word in set(re.findall(r"['\"]([A-Za-z]+_[A-Za-z0-9]+(?:_\w+)?)['\"]", body)):
        for c, kind in ((f"tools/blender/build_sheets/ships/{word}.py", "model"),
                        (f"tools/blender/build_sheets/ships/{word}.json", "pictures")):
            if c in tree(rev):
                files.setdefault(c, kind)
    return files, kits


def feeds(name, rev, explain=None):
    """{path: 'model' | 'pictures' | 'check'} for one ship at rev (a file on several paths takes the first).

    Traced from: that pin's step scripts, the ship's own files and its faction kit's scripts (loaded by path at run
    time). The whole faction kit counts, its review-only scripts as pictures and last, so what a runner step also uses
    keeps that step's kind. A shared file counts only when reached on the ship's path, so a shared helper that only a
    selftest uses cannot pull in that selftest's checks.
    """
    start, kits = seeds(name, rev)
    opted = atlas_opted(name, rev)
    have = tree(rev)
    folder = {p for p in have for kit in kits | {"shared"} if p.startswith(f"{KITS}/{kit}/")}
    review = folder & review_only(rev)
    todo = {"model": {p for p, k in start.items() if k == "model"} |
                     {p for p in folder - review if p.endswith(".py") and not p.startswith(SHARED + "/")},
            "pictures": {p for p, k in start.items() if k == "pictures"}, "check": set(), "review": review}
    for label, scripts in steps(name, rev):
        todo[kind_of(label)].update(scripts)
    kind = {}
    via = {}
    for tag in ("model", "pictures", "check", "review"):
        queue = sorted(todo[tag])
        seen = set(queue)
        while queue:
            path = queue.pop(0)
            kind.setdefault(path, "pictures" if tag == "review" else tag)
            if path.endswith(".py") and not excluded(path):
                refs = references(rev, path, kits)
                if ATLAS_LAYOUT in refs and not opted and layout_guarded(rev, path):
                    refs.discard(ATLAS_LAYOUT)
                for ref in sorted(refs - seen):
                    seen.add(ref)
                    via.setdefault(ref, path)
                    queue.append(ref)
            elif is_shard_manifest(path) and not excluded(path):
                for ref in _manifest_shard_paths(rev, path):
                    if ref not in seen:
                        seen.add(ref)
                        via.setdefault(ref, path)
                        queue.append(ref)
    for p in folder:  # Include faction assets while preserving any traced check or picture classification.
        if not p.startswith(SHARED + "/"):
            kind.setdefault(p, "model")
    if explain is not None:
        explain.update(via)
    return {p: k for p, k in kind.items() if p in start or not excluded(p)}


def shard_files(name, rev, fed=None):
    """Sorted list of tracked .npz shards and shard manifests feeding ship name at rev."""
    mapping = feeds(name, rev) if fed is None else fed
    return sorted(p for p, k in mapping.items() if k == "model" and is_shard_asset(p))


def shard_digests(name, rev, fed=None):
    """Return {repo_path: sha256_hex} over raw bytes of all tracked shard assets feeding name at rev."""
    out = {}
    for path in shard_files(name, rev, fed=fed):
        raw = show_bytes(rev, path)
        if raw is not None:
            out[path] = hashlib.sha256(raw).hexdigest()
    return out


def why_chain(name, rev, path):
    """How path reaches this ship at rev, as 'path <- importer <- ... <- seed'."""
    via = {}
    if path not in feeds(name, rev, via):
        return f"{path} does not feed {name} at {rev[:8]}"
    chain = [path]
    while chain[-1] in via and len(chain) < 40:
        chain.append(via[chain[-1]])
    return " <- ".join(chain)


def constants_touched(name, pin, target, path, rev_feeds):
    """Python tools read named constants out of game scripts (board_size reads rules.gd TWO_HEX_CLS). Such a file
    feeds only when its diff touches a line naming a constant its readers ask for. A reader that names no constant
    keeps the whole file as a feed."""
    base = PurePosixPath(path).name
    wanted = set()
    for rev in (pin, target):
        for ref in (p for p in rev_feeds[rev] if p.endswith(".py")):
            _, files, called, _ = scan(rev, ref)
            if any(PurePosixPath(f).name == base for f in files):
                caps = {w for w in called if re.fullmatch(r"[A-Z][A-Z0-9_]{2,}", w)}
                if not caps:
                    return True
                wanted |= caps
    lines = [ln for ln in git("diff", "-U0", pin, target, "--", path).splitlines()
             if ln[:1] in ("+", "-") and not ln.startswith(("+++", "---"))]
    return any(w in ln for ln in lines for w in wanted)


def judge(name, pin, target):
    """(status, {kind: changed files}) for one saved ship; kinds are model, pictures, check and policy."""
    hits = {"model": [], "pictures": [], "check": [], "policy": []}
    reason = do_not_bake_reason(name, target)
    if reason:
        hits["policy"].append(reason)
        return "DO_NOT_BAKE", hits
    if pin == target:
        return "CURRENT", hits
    if name != "station":
        recipe = f"tools/recipe/ships/{name}.json"
        gone = [rev[:8] for rev in (pin, target) if recipe not in tree(rev)]
        if gone:  # renamed or retired: nothing to trace, so it cannot be called current
            hits["model"].append(f"{recipe} missing at {' and '.join(gone)}")
            return "REBAKE", hits
    a, b = feeds(name, pin), feeds(name, target)
    fed = {pin: a, target: b}
    for path in changed(pin, target):
        if path == LOOK:
            lifts = paint_lifts(pin, a), paint_lifts(target, b)
            if lifts[0] != lifts[1] or None in lifts[1].values():
                hits["model"].append(f"{path} (battle lift)")
                continue
        kinds = {a.get(path), b.get(path)} - {None}
        if not kinds or path == RUNNER:
            continue
        if path.startswith("godot/") and not constants_touched(name, pin, target, path, fed):
            continue
        if reviewed_kit_edit(name, pin, target, path):
            continue
        hits[next(k for k in ("model", "pictures", "check") if k in kinds)].append(path)
    # Verify tracked .npz geometry shards and shard manifests by raw-byte SHA-256 digest.
    old_shards, new_shards = shard_digests(name, pin, fed=a), shard_digests(name, target, fed=b)
    for spath in sorted(set(old_shards) | set(new_shards)):
        if old_shards.get(spath) != new_shards.get(spath) and spath not in hits["model"]:
            hits["model"].append(spath)
    # The runner: each pin's own step list, then the functions behind it (run_steps env, contact sheet, VERSION).
    old, new = plan(name, pin), plan(name, target)
    for tag in ("model", "pictures", "check"):
        if [st for st in old if kind_of(st[0]) == tag] != [st for st in new if kind_of(st[0]) == tag]:
            hits[tag].append(f"{RUNNER} ({tag} steps changed)")
    tag, names = runner_change(pin, target, name)
    if tag:
        hits[tag].append(f"{RUNNER} ({', '.join(names)})")
    for v in hits.values():
        v.sort()
    status = "REBAKE" if hits["model"] else "PICTURES" if hits["pictures"] else "CHECKS" if hits["check"] else "CURRENT"
    return status, hits


def saved_ships(folder):
    """(bake pin, saved ship names) of a run folder, the way verify(partial=True) counts them."""
    run = runner.read(folder / "run_manifest.json")
    pin = run["git_sha"]
    runner.require(re.fullmatch("[0-9a-f]{40}", pin or ""), f"No git pin in {folder}")
    saved = set(run.get("completed", {}))
    for entry in sorted(folder.iterdir()):
        marker = entry / ".done.json"
        if entry.name in run.get("targets", {}) and entry.name not in saved and marker.is_file():
            try:
                if runner.read(marker).get("git_sha") == pin:
                    saved.add(entry.name)
            except (ValueError, OSError):
                pass
    return pin, sorted(saved)


def parse_run(arg):
    """A run folder, or label@sha=ship,ship when only the Board's notes are at hand."""
    m = re.fullmatch(r"([\w.\-]+)@([0-9a-fA-F]{7,40})=([\w,]+)", arg)
    if m:
        return m[1], resolve(m[2]), sorted({s for s in m[3].split(",") if s})
    folder = Path(arg)
    pin, ships = saved_ships(folder)
    return folder.name, resolve(pin), ships


def short(files, limit=6):
    more = len(files) - limit
    return ", ".join(files[:limit]) + (f" (+{more} more)" if more > 0 else "")


# ------------------------------------------------------------------------------------------------ --prove
def glb_parts(path):
    data = path.read_bytes()
    runner.require(data[:4] == b"glTF", f"Not a GLB: {path}")
    n = struct.unpack_from("<I", data, 12)[0]
    doc = json.loads(data[20:20 + n])
    doc.get("asset", {}).pop("generator", None)
    return doc, hashlib.sha256(data[20 + n:]).hexdigest()


VOLATILE = re.compile(r"(sha|seconds|time|date|pin|git|generator|path|dir|host|elapsed|when)", re.I)


def steady(value, base):
    """A json value with run-specific fields (pins, timings, folders) taken out."""
    if isinstance(value, dict):
        return {k: steady(v, base) for k, v in value.items() if not VOLATILE.search(k)}
    if isinstance(value, list):
        return [steady(v, base) for v in value]
    if isinstance(value, str):
        return value.replace("\\", "/").replace(base.replace("\\", "/"), "<OUT>")
    return value


def export_diff(a, b):
    """Names of exported files whose content differs (model, materials, textures, export records)."""
    names = sorted({p.relative_to(a).as_posix() for p in a.rglob("*") if p.is_file()} |
                   {p.relative_to(b).as_posix() for p in b.rglob("*") if p.is_file()})
    differ = []
    for name in names:
        pa, pb = a / name, b / name
        if not (pa.is_file() and pb.is_file()):
            differ.append(name + " (only one side)")
        elif name.endswith(".glb"):
            if glb_parts(pa) != glb_parts(pb):
                differ.append(name)
        elif name.endswith(".json"):
            if steady(json.loads(pa.read_text()), str(a.parent)) != steady(json.loads(pb.read_text()), str(b.parent)):
                differ.append(name)
        elif name.endswith((".log", ".txt")):
            continue
        elif pa.read_bytes() != pb.read_bytes():
            differ.append(name)
    return differ


def clean_at(wt, sha):
    """True when the worktree's HEAD is exactly sha and nothing in it is changed or added."""
    def run(*args):
        return subprocess.run(["git", "-C", str(wt), *args], capture_output=True, text=True)
    head = run("rev-parse", "HEAD")
    return head.returncode == 0 and head.stdout.strip() == sha and run("status", "--porcelain").stdout == ""


def worktree(scratch, sha):
    """A clean worktree at exactly sha; one that moved or was edited is skipped for a fresh one, never trusted."""
    base = scratch / ("wt_" + sha[:12])
    wt, n = base, 1
    while (wt / ".git").exists() and not clean_at(wt, sha):
        n += 1
        wt = base.with_name(f"{base.name}_{n}")
    if not (wt / ".git").exists():
        git("worktree", "prune")  # a scratch folder removed by hand leaves a stale registration
        git("worktree", "add", "--detach", str(wt), sha)
    runner.require(clean_at(wt, sha), f"Worktree {wt} is not a clean checkout of {sha}")
    return wt


def export_receipt(ex, name, sha, res, samples):
    """What a finished proxy export holds: its pin, settings and every file's hash."""
    files = {p.relative_to(ex).as_posix(): hashlib.sha256(p.read_bytes()).hexdigest()
             for p in sorted(ex.rglob("*")) if p.is_file()}
    return dict(ship=name, git_sha=sha, res=res, samples=samples, files=files)


def cached_export(out, ex, name, sha, res, samples, code):
    """A cached export counts only with its receipt: same pin and settings, its GLB present, files unchanged."""
    marker = out / "proxy_receipt.json"
    try:
        record = json.loads(marker.read_text(encoding="utf-8"))
    except (OSError, ValueError):
        return False
    return ((code + ".glb") in record.get("files", {}) and export_written(ex, code)
            and record == export_receipt(ex, name, sha, res, samples))


def export_written(ex, code):
    """export7's own verdict: it writes WRITTEN <code> last, after its final checks (its exit code is not reliable)."""
    try:
        line = (ex / "export_status.txt").read_text(encoding="utf-8").strip()
    except OSError:
        return False
    return line.split("  ")[0] == f"WRITTEN {code}"


def proxy_export(name, sha, scratch, blender, res, samples):
    wt = worktree(scratch, sha)
    s = json.loads((wt / "tools/recipe/ships" / (name + ".json")).read_text(encoding="utf-8"))
    base = scratch / f"{name}_{sha[:12]}_{res}x{samples}"
    out, n = base, 1
    while out.exists():  # reuse only a receipted export; any other leftover folder is skipped, never trusted
        if cached_export(out, out / "export" / s["game_code"], name, sha, res, samples, s["game_code"]):
            return out / "export" / s["game_code"]
        n += 1
        out = base.with_name(f"{base.name}_{n}")
    ex = out / "export" / s["game_code"]
    out.mkdir(parents=True)
    env = {**os.environ, "R209_SHIP": str(wt / "tools/recipe/ships" / (name + ".json")), "R209_HULL": "sheet_hull",
           "PYTHONHASHSEED": "0", "RECIPE_SKIP_LOD_BENCH": "1"}
    env["BLENDER"] = blender
    mod = runner_at(sha)  # that pin's own Blender command line (factory startup, python exit code)
    original = os.environ.get("BLENDER")
    os.environ["BLENDER"] = blender
    try:
        bake = mod.blender(wt / "tools/blender/r209/bake_sheet.py", out, "none", "none", s["cell"], res, samples)
        export = mod.blender(wt / "tools/recipe/export7.py", env["R209_SHIP"], ex, scene=out / (s["cell"] + ".blend"))
    finally:
        if original is None:
            os.environ.pop("BLENDER", None)
        else:
            os.environ["BLENDER"] = original
    for log, argv in (("bake.log", bake), ("export7.log", export)):
        with (out / log).open("w", encoding="utf-8") as f:
            done = subprocess.run(argv, cwd=wt, env=env, stdout=f, stderr=subprocess.STDOUT)
        runner.require(done.returncode == 0, f"{name} at {sha[:8]}: {log} failed (see {out / log})")
    runner.require((ex / (s["game_code"] + ".glb")).is_file() and export_written(ex, s["game_code"]),
                   f"{name} at {sha[:8]}: export7 did not report WRITTEN {s['game_code']} (see {out / 'export7.log'})")
    (out / "proxy_receipt.json").write_text(json.dumps(export_receipt(ex, name, sha, res, samples), indent=1) + "\n",
                                            encoding="utf-8")
    return ex


def production(name, rev):
    """(bake size, samples) the runner's bake step uses for this ship at rev."""
    argv = next(argv for label, argv in plan(name, rev) if label == "bake")
    return int(argv[-2]), int(argv[-1])


def prove_verdict(differ, settings, prod):
    """A difference proves the rebake. A match proves CURRENT only at production size and samples."""
    if differ:
        return "REBAKE", "proved: " + short(differ)
    if tuple(settings) == tuple(prod):
        return "CURRENT", f"proved at production {settings[0]} px x{settings[1]}: exports identical"
    return "REBAKE", (f"proxy {settings[0]} px x{settings[1]} exports identical (geometry and export data match; maps "
                      f"not proved below production {prod[0]} px x{prod[1]}): rebake, or prove at production size")


def prove(name, pin, target, scratch, blender, res, samples):
    differ = export_diff(proxy_export(name, pin, scratch, blender, res, samples),
                         proxy_export(name, target, scratch, blender, res, samples))
    prod = production(name, pin)
    return prove_verdict(differ, (res, samples), prod if prod == production(name, target) else (None, None))


def status_kind(status):
    return {"DO_NOT_BAKE": "policy", "REBAKE": "model", "PICTURES": "pictures", "CHECKS": "check"}.get(status, "model")


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--pin", default="origin/main", help="the commit the saved bakes are judged against")
    ap.add_argument("runs", nargs="+", help="run folders, or label@sha=ship,ship")
    ap.add_argument("--prove", default="", help="comma list of ships to rebuild at both pins and compare")
    ap.add_argument("--prove-res", type=int, default=512, help="bake size for --prove (production is the recipe's)")
    ap.add_argument("--prove-samples", type=int, default=4, help="bake samples for --prove (production 64)")
    ap.add_argument("--scratch", default="/tmp/stale_bakes", help="worktrees and proxy bakes for --prove")
    ap.add_argument("--json", help="also write the rows here")
    ap.add_argument("--why", nargs=2, metavar=("SHIP", "FILE"), help="print how FILE feeds SHIP at --pin, then stop")
    args = ap.parse_args(argv)
    target = resolve(args.pin)
    if args.why:
        print(why_chain(args.why[0], target, args.why[1]))
        return 0
    proving = {s.strip() for s in args.prove.split(",") if s.strip()}
    blender = os.environ.get("BLENDER", "blender")
    rows = []
    for arg in args.runs:
        label, pin, ships = parse_run(arg)
        for name in ships:
            status, hits = judge(name, pin, target)
            why = short(hits[status_kind(status)]) if status != "CURRENT" else ""
            if status == "REBAKE" and name in proving and name != "station":
                status, why = prove(name, pin, target, Path(args.scratch), blender, args.prove_res, args.prove_samples)
            pol = anchor_policy(name, target)
            rows.append(dict(
                run=label,
                ship=name,
                pin=pin,
                status=status,
                why=why,
                anchor_state=pol["anchor_state"] if pol else None,
                bake_policy=pol["bake_policy"] if pol else None,
                graft_only=bool(pol and pol["is_graft_only"]),
                **hits,
            ))
    print(f"Judged against {target[:8]} ({args.pin})")
    print("| run | ship | baked at | status | why |")
    print("|---|---|---|---|---|")
    for r in rows:
        print(f"| {r['run']} | {r['ship']} | {r['pin'][:8]} | {r['status']} | {r['why'] or '-'} |")
    for status in ("REBAKE", "PICTURES"):
        ships = sorted({r["ship"] for r in rows if r["status"] == status})
        print(f"{status} ({len(ships)}): " + (",".join(ships) if ships else "none"))
    dnb = sorted({r["ship"] for r in rows if r["status"] == "DO_NOT_BAKE"})
    if dnb:
        print(f"DO_NOT_BAKE ({len(dnb)}): " + ",".join(dnb))
    graft = sorted({r["ship"] for r in rows if r["graft_only"]})
    if graft:
        print(f"GRAFT_DO_NOT_BAKE ({len(graft)}): " + ",".join(graft))
    if args.json:
        Path(args.json).write_text(json.dumps(dict(pin=target, rows=rows), indent=1) + "\n", encoding="utf-8")
    return 0


if __name__ == "__main__":
    sys.exit(main())
