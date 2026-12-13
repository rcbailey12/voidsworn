"""List saved Colab bakes that a later change makes stale (issue 3839).

The runner's per-ship fingerprint hashes only the ship's recipe, build sheet and inventory, so a bake saved before a
shared kit or pipeline fix still reads as current. This tool lists, for every saved ship in the given run folders, the
files changed between its bake pin and --pin that feed that ship.

  python tools/colab/stale_bakes.py --pin <sha> <run folder or label@sha=ship,ship ...> [--prove ship,ship]

A run folder holds run_manifest.json (its git_sha is the bake pin; saved ships are "completed" plus receipt-only
folders, as verify(partial=True) finds them). Without the folder, give label@<sha>=<ships> from the Board's notes.

Feeds are traced from the runner's own step list at both pins: each step's script, then its Python imports and the
file names it spells out, plus the ship's recipe, build sheet, inventory, concept and camera, its whole faction kit
folder and the whole shared kit folder. When unsure a file counts (over-listing is safe; missing a ship is not).
Selftests, tests and docs never count. Status per ship:
  CURRENT  nothing that feeds it changed
  REBAKE   a file that builds its model, paint, export or pictures changed (listed)
  CHECKS   only a file used by a check step changed: the saved bake is the same model; re-run the checks if wanted
--prove rebuilds a REBAKE ship at both pins with the cloud proxy (bake_sheet 512 px / 4 samples, then export7) and
compares the exports. Identical: CURRENT (proved). Needs BLENDER (a Blender, or the pip-bpy shim of
contrib/opus/tools/issue3794/blender_shim_run.py) and makes git worktrees under --scratch.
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

ROOT = Path(os.environ["VOIDSWORN_REPO"]) if "VOIDSWORN_REPO" in os.environ else Path(__file__).resolve().parents[2]
sys.path.insert(0, str(Path(__file__).resolve().parent))
import colab_bake_runner as runner  # noqa: E402

KITS = "tools/blender/kits"
SHARED = KITS + "/shared"
SEARCH = ("tools/blender/r209", "tools/recipe", "tools/blender/build_sheets", SHARED, KITS)
# Runner steps that only judge a bake. Every other step builds the model, its paint, export or pictures.
CHECK_STEPS = re.compile(r"^(fit|score\d|thirds\d|outline\d|gate\d|contract|audit|audit_selftest|battle|"
                         r"standing_\w+|stack_cover|surface|detail|blink|paint|licences|lights|guard|export_check|"
                         r"export_selftest|production_check)$")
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
def show(rev, path):
    if path not in tree(rev):
        return None
    return subprocess.run(["git", "-C", str(ROOT), "show", f"{rev}:{path}"], check=True,
                          capture_output=True).stdout.decode("utf-8", "replace")


def changed(old, new):
    return [p for p in git("diff", "--name-only", "--no-renames", old, new).splitlines() if not excluded(p)]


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


@lru_cache(maxsize=None)
def scan(rev, path):
    """Imports (module names), spelled-out file names and words passed to calls in one Python file at rev."""
    text = show(rev, path)
    if text is None:
        return (), (), ()
    try:
        nodes = list(ast.walk(ast.parse(text)))
    except SyntaxError:  # still counts as a feed; its own references are just unknown
        return (), (), ()
    mods, words, called = set(), set(), set()
    for n in nodes:
        if isinstance(n, ast.Call):
            called |= {c.value for a in [*n.args, *(k.value for k in n.keywords)] for c in ast.walk(a)
                       if isinstance(c, ast.Constant) and isinstance(c.value, str)}
        if isinstance(n, ast.Import):
            mods |= {a.name for a in n.names}
        elif isinstance(n, ast.ImportFrom) and n.module and not n.level:
            mods.add(n.module)
            mods |= {n.module + "." + a.name for a in n.names}
        elif isinstance(n, ast.Constant) and isinstance(n.value, str) and len(n.value) < 200:
            words.add(n.value)
    files = tuple(sorted(w for w in words if FILE_WORD.match(w)))
    # words handed to a call (a kit name to _load_kit or os.path.join), not ones only compared against
    return tuple(sorted(mods)), files, tuple(sorted(called))


def references(rev, path, own_kits):
    """Repo files one Python file reaches at rev: resolved imports, then spelled-out files."""
    mods, files, words = scan(rev, path)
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
    for kit in kit_dirs(rev) & set(words):
        for word in files:
            c = f"{KITS}/{kit}/{word}"
            if c in have:
                out.add(c)
    return out


def plan(name, rev, job=Path("/stale_bakes_job")):
    """The runner's step list for this ship, read with the recipe at rev: [(label, argv with repo paths relative)]."""
    original = runner.read

    def read_at(p):
        p = Path(p)
        rel = p.relative_to(ROOT).as_posix() if p.is_absolute() and p.is_relative_to(ROOT) else str(p)
        text = show(rev, rel)
        runner.require(text is not None, f"{rel} is not in {rev[:8]}")
        return json.loads(text)

    runner.read = read_at
    try:
        listed = list(runner.station_steps(job) if name == "station" else runner.ship_steps(name, job, None))
    finally:
        runner.read = original
    root = str(ROOT) + os.sep
    return [(s.label, tuple("@" + Path(a).relative_to(ROOT).as_posix() if a.startswith(root) else
                            "<python>" if a == sys.executable else a for a in map(str, s.argv))) for s in listed]


def steps(name, rev):
    """(label, repo scripts) per runner step."""
    return [(label, sorted(a[1:] for a in argv if a.startswith("@"))) for label, argv in plan(name, rev)]


def seeds(name, rev):
    """Files that feed this ship directly, besides the step scripts, and the ship's own kit folders."""
    files = set()
    if name == "station":
        return files, {"hegemony_station"}
    recipe = f"tools/recipe/ships/{name}.json"
    text = show(rev, recipe)
    if text is None:
        return files, set()
    s = json.loads(text)
    files.add(recipe)
    kits = {s.get("faction")} - {"", None}
    sheet = f"tools/blender/build_sheets/ships/{s.get('sheet')}"
    for c in (sheet + ".py", sheet + "_inv.py", s.get("concept") or "", s.get("concept_camera") or ""):
        if c and c in tree(rev):
            files.add(c)
    body = show(rev, sheet + ".py") or ""
    kits |= set(re.findall(r"^KIT\s*=\s*['\"](\w+)['\"]", body, re.M))
    # other build sheets or cameras the sheet names (variants built on a base sheet, extra camera files)
    for word in set(re.findall(r"['\"]([A-Za-z]+_[A-Za-z0-9]+(?:_\w+)?)['\"]", body)):
        for c in (f"tools/blender/build_sheets/ships/{word}.py", f"tools/blender/build_sheets/ships/{word}.json"):
            if c in tree(rev):
                files.add(c)
    return files, kits


def feeds(name, rev, explain=None):
    """{path: 'build' | 'check'} for one ship at rev.

    Traced from: the step scripts, the ship's own files and its faction kit's scripts (loaded by path at run time).
    The whole faction kit and shared kit folders also count, but a shared file is traced only once something on
    the ship's path imports it, so a shared helper that only a selftest uses cannot pull in that selftest's checks.
    """
    start, kits = seeds(name, rev)
    have = tree(rev)
    folder = {p for p in have for kit in kits | {"shared"} if p.startswith(f"{KITS}/{kit}/")}
    build = set(start) | {p for p in folder if p.endswith(".py") and not p.startswith(SHARED + "/")}
    check = set()
    for label, scripts in steps(name, rev):
        (check if CHECK_STEPS.match(label) else build).update(scripts)
    kind = {}
    via = {}
    for tag, todo in (("build", sorted(build)), ("check", sorted(check))):
        seen = set(todo)
        while todo:
            path = todo.pop(0)
            kind.setdefault(path, tag)
            if path.endswith(".py") and not excluded(path):
                for ref in sorted(references(rev, path, kits) - seen):
                    seen.add(ref)
                    via.setdefault(ref, path)
                    todo.append(ref)
    for p in folder:  # every kit file counts; a kit script that only a check step runs counts as a check
        kind.setdefault(p, "build")
    if explain is not None:
        explain.update(via)
    return {p: k for p, k in kind.items() if not excluded(p)}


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
            _, files, called = scan(rev, ref)
            if any(PurePosixPath(f).name == base for f in files):
                caps = {w for w in called if re.fullmatch(r"[A-Z][A-Z0-9_]{2,}", w)}
                if not caps:
                    return True
                wanted |= caps
    lines = [ln for ln in git("diff", "-U0", pin, target, "--", path).splitlines()
             if ln[:1] in "+-" and not ln.startswith(("+++", "---"))]
    return any(w in ln for ln in lines for w in wanted)


def judge(name, pin, target):
    """(status, build files changed, check-only files changed) for one saved ship."""
    if pin == target:
        return "CURRENT", [], []
    if name != "station":
        recipe = f"tools/recipe/ships/{name}.json"
        gone = [rev[:8] for rev in (pin, target) if recipe not in tree(rev)]
        if gone:  # renamed or retired: nothing to trace, so it cannot be called current
            return "REBAKE", [f"{recipe} missing at {' and '.join(gone)}"], []
    a, b = feeds(name, pin), feeds(name, target)
    build = {p for p, k in [*a.items(), *b.items()] if k == "build"}
    check = (set(a) | set(b)) - build
    diff = changed(pin, target)
    fed = {pin: a, target: b}
    hits = [p for p in diff if p in build or p in check]
    hits = [p for p in hits if not p.startswith("godot/") or constants_touched(name, pin, target, p, fed)]
    hb = sorted(p for p in hits if p in build)
    hc = sorted(p for p in hits if p in check and p not in build)
    # The runner itself feeds a bake only through its step list (scripts, sizes, samples).
    old, new = plan(name, pin), plan(name, target)
    if [s for s in old if not CHECK_STEPS.match(s[0])] != [s for s in new if not CHECK_STEPS.match(s[0])]:
        hb.append("tools/colab/colab_bake_runner.py (build steps changed)")
    elif old != new:
        hc.append("tools/colab/colab_bake_runner.py (check steps changed)")
    return ("REBAKE" if hb else "CHECKS" if hc else "CURRENT"), hb, hc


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
        return value.replace(base, "<OUT>")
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


def worktree(scratch, sha):
    wt = scratch / ("wt_" + sha[:12])
    if not (wt / ".git").exists():
        git("worktree", "add", "--detach", str(wt), sha)
    return wt


def proxy_export(name, sha, scratch, blender):
    wt = worktree(scratch, sha)
    s = json.loads((wt / "tools/recipe/ships" / (name + ".json")).read_text(encoding="utf-8"))
    out = scratch / f"{name}_{sha[:12]}"
    ex = out / "export" / s["game_code"]
    if ex.is_dir() and any(ex.iterdir()):
        return ex
    out.mkdir(parents=True, exist_ok=True)
    env = {**os.environ, "R209_SHIP": str(wt / "tools/recipe/ships" / (name + ".json")), "R209_HULL": "sheet_hull",
           "PYTHONHASHSEED": "0", "RECIPE_SKIP_LOD_BENCH": "1"}
    for log, argv in (("bake.log", [blender, "-b", "-P", str(wt / "tools/blender/r209/bake_sheet.py"), "--",
                                    str(out), "none", "none", s["cell"], "512", "4"]),
                      ("export7.log", [blender, "-b", str(out / (s["cell"] + ".blend")), "-P",
                                       str(wt / "tools/recipe/export7.py"), "--", env["R209_SHIP"], str(ex)])):
        with (out / log).open("w") as f:
            done = subprocess.run(argv, cwd=wt, env=env, stdout=f, stderr=subprocess.STDOUT)
        runner.require(done.returncode == 0, f"{name} at {sha[:8]}: {log} failed (see {out / log})")
    return ex


def prove(name, pin, target, scratch, blender):
    differ = export_diff(proxy_export(name, pin, scratch, blender), proxy_export(name, target, scratch, blender))
    return ("REBAKE", "proved: " + short(differ)) if differ else ("CURRENT", "proved: proxy exports identical")


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--pin", default="origin/main", help="the commit the saved bakes are judged against")
    ap.add_argument("runs", nargs="+", help="run folders, or label@sha=ship,ship")
    ap.add_argument("--prove", default="", help="comma list of ships to rebuild at both pins and compare")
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
            status, hb, hc = judge(name, pin, target)
            why = short(hb) if hb else ("checks only: " + short(hc) if hc else "")
            if status == "REBAKE" and name in proving and name != "station":
                status, why = prove(name, pin, target, Path(args.scratch), blender)
            rows.append(dict(run=label, ship=name, pin=pin, status=status, why=why, build=hb, check=hc))
    print(f"Judged against {target[:8]} ({args.pin})")
    print("| run | ship | baked at | status | why |")
    print("|---|---|---|---|---|")
    for r in rows:
        print(f"| {r['run']} | {r['ship']} | {r['pin'][:8]} | {r['status']} | {r['why'] or '-'} |")
    stale = sorted({r["ship"] for r in rows if r["status"] == "REBAKE"})
    print("REBAKE (" + str(len(stale)) + "): " + (",".join(stale) if stale else "none"))
    if args.json:
        Path(args.json).write_text(json.dumps(dict(pin=target, rows=rows), indent=1) + "\n", encoding="utf-8")
    return 0


if __name__ == "__main__":
    sys.exit(main())
