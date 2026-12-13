"""Publish one approved Colab selection. Called by jobs/publish_ship.bat."""
import argparse
from contextlib import contextmanager
import importlib.util
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import zipfile


TOOLS = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(TOOLS / "recipe"))
import publish_ship as publish


def load_module(name, path):
    spec = importlib.util.spec_from_file_location(name, path)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def pin_tools(mirror, commit, work):
    if not re.fullmatch("[0-9a-f]{40}", commit):
        raise ValueError("Supply the full lowercase publish commit")
    git = ["git", "--git-dir", str(mirror)]
    base = subprocess.check_output([*git, "merge-base", commit, "refs/heads/main"], text=True)
    if base.strip() != commit:
        raise ValueError(f"{commit} is not on main in {mirror}")
    archive = work / "pin.zip"
    subprocess.run([*git, "archive", "--format=zip", "--output", archive, commit,
                    "tools/recipe", "tools/blender/kits/shared", "tools/blender/build_sheets/ships"], check=True)
    root = work / "pin"
    root.mkdir()
    with zipfile.ZipFile(archive) as files:
        files.extractall(root)
    os.environ["VOIDSWORN_REPO"] = str(root)
    return root / "tools/recipe"


def require_approval(ref, pin, wanted):
    match = re.fullmatch(r"https://github\.com/rcbailey12/voidsworn/issues/3245#issuecomment-([1-9][0-9]*)",
                         ref or "")
    if not match:
        raise ValueError("Review publish needs --approval-ref linking Ryan's OK in a #3245 comment")
    comment = json.loads(subprocess.check_output(
        ["gh", "api", f"repos/rcbailey12/voidsworn/issues/comments/{match[1]}"], timeout=30))
    if comment["html_url"] != ref or comment["user"]["login"] != "rcbailey12":
        raise ValueError("Expected the Board's #3245 approval comment")
    # A general progress comment or an OK for another bake cannot clear this selection.
    approved = set()
    for line in comment["body"].splitlines():
        record = re.fullmatch(rf"Ryan R547 OK {pin} ([A-Za-z0-9_]+(?:, *[A-Za-z0-9_]+)*)", line.strip())
        if record:
            approved.update(item.strip() for item in record[1].split(","))
    for name in wanted:
        if name not in approved and name.split("_", 1)[0] not in approved:
            raise ValueError(f"No Ryan R547 OK for {name} at {pin} in {ref}")


def proved_current(stale, rows, name, pin, commit):
    matches = [row for row in rows if row.get("ship") == name and row.get("pin") == pin]
    if len(matches) != 1 or matches[0].get("status") != "CURRENT":
        return False
    # Recreate the exact success verdict. A proxy match or a change in production
    # settings between pins cannot establish identical production exports.
    settings = stale.production(name, pin)
    status, why = stale.prove_verdict([], settings, stale.production(name, commit))
    return status == "CURRENT" and matches[0].get("why") == why


def check_current(wanted, pin, commit, mirror, proof=None):
    # The verifier reads an extracted archive. stale_bakes needs the Git history
    # and loads each pin's runner, so check ancestry before running either one.
    original = os.environ.get("VOIDSWORN_REPO")
    os.environ["VOIDSWORN_REPO"] = str(Path(mirror).resolve())
    try:
        stale = load_module("stale_bakes", TOOLS / "colab/stale_bakes.py")
        if pin != commit and stale.git("merge-base", pin, commit).strip() != pin:
            raise ValueError("Review bake pin is not an ancestor of the publish pin")
        rows = []
        if proof is not None:
            report = json.loads(Path(proof).read_bytes())
            if not isinstance(report, dict) or report.get("pin") != commit:
                raise ValueError("--proof must contain a stale_bakes report for the publish pin")
            rows = report.get("rows")
            if not isinstance(rows, list) or not all(isinstance(row, dict) for row in rows):
                raise ValueError("Expected stale_bakes --json rows in --proof")
        for name in wanted:
            status, _ = stale.judge(name, pin, commit)
            if status in ("CURRENT", "CHECKS", "PICTURES"):
                continue
            if status == "REBAKE" and proved_current(stale, rows, name, pin, commit):
                continue
            raise ValueError(f"{name} at {commit}: stale_bakes returned {status} without matching production proof")
    finally:
        if original is None:
            del os.environ["VOIDSWORN_REPO"]
        else:
            os.environ["VOIDSWORN_REPO"] = original


def plan_publish(review, source, selection, recipes, commit, approval_ref=None, mirror=TOOLS.parent, proof=None):
    run = review.read(source / "run_manifest.json")
    if "bake_res_override" in run:
        raise ValueError(f"resolution test (bake_res_override {run['bake_res_override']}): pictures only, never publish")
    if "station" in selection.split(","):
        raise ValueError("Station and Outpost need the station production install")
    wanted = review.selection(run, selection)
    purpose = run.get("purpose", "review")
    pin = run["git_sha"]
    if purpose == "review":
        if not all(re.fullmatch("[0-9a-f]{40}", sha) for sha in (pin, commit)):
            raise ValueError("Expected full bake and publish pins")
        require_approval(approval_ref, pin, wanted)
        check_current(wanted, pin, commit, mirror, proof)
    elif purpose != "final":
        raise ValueError(f"Invalid run purpose: {purpose}")
    elif pin != commit:
        raise ValueError("Final bake pin must match the publish pin")
    plan = review.verified_plan(TOOLS / "colab/colab_bake_runner.py", source, selection, recipes, pin)
    if review.read(source / "run_manifest.json") != run:
        raise ValueError("Run manifest changed during publish planning")
    plan.update(purpose=purpose, publish_pin=commit)
    if purpose == "review":
        plan["approval_ref"] = approval_ref
    # The review bench can show a subset. Publishing must cover the entire request.
    if [ship["id"] for ship in plan["ships"]] != wanted:
        raise ValueError("Every requested recipe must be saved and verified")
    for ship in plan["ships"]:
        name, code = ship["id"], ship["code"]
        folder = source / name
        recipe = review.read(recipes / (name + ".json"))
        export = review.read(folder / (code + "_export.json"))
        glb = code + ".glb"
        if (export["files"] != export["manifest"]["files"]
                or export["files"][glb]["sha256"] != ship["sha256"][glb]):
            raise ValueError(f"Export and receipt disagree for {glb}")
        # Colab saves the pinned checks instead of the stage 5 atlases needed
        # by the PC --install front end. Never substitute stage 7 maps.
        publish.detail_pass(folder / "log_detail.txt")
        log = (folder / "log_export_check.txt").read_text(encoding="utf-8").splitlines()
        tests = (folder / "log_export_selftest.txt").read_text(encoding="utf-8")
        if (not any(line.startswith(f"PASS {code} game export") for line in log)
                or "PASS the export check fails when it should" not in tests):
            raise ValueError(f"Missing export check or self-test PASS for {name}")
        if recipe.get("bake") == "stack":
            for atlas in ("hull", "parts"):
                for role in ("normal", "orm"):
                    stem = f'{recipe["cell"]}_{atlas}_{role}'
                    if f"[check] stage 5 source {stem}.png: PNG" not in log:
                        raise ValueError(f"Missing stage 5 proof for {stem}")
        if ship["faction"] == "chorus":
            bake = (folder / "log_bake.txt").read_text(encoding="utf-8")
            if (f"[3018] {name} Chorus default C1+A3b satin stack" not in bake
                    or re.search(r"\[2878\] \S+ \S+ preview stack", bake)):
                raise ValueError(f"Missing default Chorus bake for {name}")
    return plan


@contextmanager
def batch_lock(merge, game):
    # Both libraries normally acquire the same non-recursive OS lock per call.
    # This single-threaded worker holds it from the first backup through rollback.
    @contextmanager
    def held(project):
        if project != game:
            raise ValueError("Publish changed project under the install lock")
        yield

    original, installer = publish.project_lock, merge.project_lock
    with installer(game):
        try:
            publish.project_lock = merge.project_lock = held
            yield
        finally:
            publish.project_lock, merge.project_lock = original, installer


def keep_undo(work, dest, code):
    tool = dest / "tool"
    tool.mkdir()
    for filename in ("publish_ship.py", "manifest_merge.py"):
        shutil.copy2(TOOLS / "recipe" / filename, tool / filename)
    template = (work / "undo_template.bat").read_bytes()
    if b"__COLAB_CODE__" not in template or not template.rstrip().endswith(b"exit /b 1"):
        raise ValueError("Incomplete undo script")
    undo = dest / f"UNDO_{code}.bat"
    undo.write_bytes(template.replace(b"__COLAB_CODE__", code.encode("ascii")))
    shutil.copy2(undo, work / undo.name)
    print(f"undo: {undo}")


def publish_batch(review, merge, source, game, work, stamp, plan, check):
    def refresh(incoming, log=None):
        if log is None:
            log = next(incoming.iterdir()).name + "_install_cache"
        report = check("build_assets.gd", ["--ships-only", "--ships", incoming.as_posix()],
                       log, "[assets] ships refreshed:")
        # Godot can print the success marker and exit zero after a failed import.
        # Older installed caches have no complete field, even on success.
        cache = publish.read_json(game / publish.CACHE)
        if cache.get("import_failures") or "imports failed this run:" in (report or ""):
            raise RuntimeError(f"{log}: ship imports failed, see {log}.txt")
        if cache.get("complete", True) is not True:
            raise RuntimeError(f"{log}: incomplete cache in {publish.CACHE}")

    def readback(code, phase="install"):
        check("test/installed_ship_check.gd", [code], f"{code}_{phase}", f"INSTALL READBACK PASS code={code} ")

    kept = {}
    replaced = game / "_replaced"
    with batch_lock(merge, game):
        replaced.mkdir(exist_ok=True)
        (replaced / ".gdignore").touch()
        # Preserve exact formatting as well as rows on a failed batch.
        manifests = {game / rel: (game / rel).read_bytes() for rel in (publish.ASSET, publish.CACHE)}
        # The part pruner scans every code, but requires a matching source
        # stamp. An absent source stamps as "{}". Refuse that ambiguous row
        # before even the first single-ship refresh can prune an unrelated part.
        codes = {ship["code"] for ship in plan["ships"]}
        for code, row in publish.read_json(game / publish.CACHE)["ships"].items():
            if code not in codes and row.get("src") == "{}":
                raise ValueError(f"Empty source stamp for unselected ship {code}")
        for ship in plan["ships"]:
            code = ship["code"]
            dest = replaced / f"{code}_{stamp}"
            publish.backup(game, code, dest)
            kept[code] = dest
            keep_undo(work, dest, code)
        try:
            # The bench stages one verified folder per code. Reuse those exact
            # sources (including timestamps) so only backed-up hulls can rebuild.
            selected = work / "selected"
            selected.mkdir()
            review.install_ships(merge, source, game, selected, plan, refresh, readback)
            refresh(selected, "ships_cache")
            for code in kept:
                readback(code, "published")
                publish.manifest_patch(game, code, work / f"manifest_patch_{code}.json")
            for code, dest in kept.items():
                publish.seal(game, code, dest)
        except BaseException as failure:
            errors = []
            for path, data in manifests.items():
                try:
                    staging = work / ("old_" + path.parent.name + ".json")
                    staging.write_bytes(data)
                    os.replace(staging, path)
                except OSError as exc:
                    errors.append(str(exc))
            for code, dest in reversed(kept.items()):
                try:
                    publish.restore(game, code, dest)
                except Exception as exc:
                    errors.append(f"{code}: {exc}")
            if errors:
                raise RuntimeError(f"Restore incomplete after {failure}: " + " | ".join(errors)) from failure
            raise


def main(source, selection, commit, game, work, stamp, mirror, godot, watchdog, approval_ref=None, proof=None):
    source, game, work = (Path(p).resolve(strict=True) for p in (source, game, work))
    if os.environ.get("PROOF_COPY"):
        if not game.is_relative_to(Path(os.environ["TEMP"]).resolve()) or game.name != "godot":
            raise ValueError("The proof needs a private godot copy under TEMP")
    if not (game / "project.godot").is_file() or not re.fullmatch(r"\d{8}_\d{6}", stamp):
        raise ValueError("Expected a Godot project and a publish timestamp")
    recipe = pin_tools(mirror, commit, work)
    review = load_module("review", work / "review.py")
    plan = plan_publish(review, source, selection, recipe / "ships", commit, approval_ref, mirror, proof)
    publish.write_json(work / "plan.json", plan)
    sys.path[:0] = [str(recipe), str(TOOLS / "pc/pysite")]
    import sitecustomize  # Inherit the job scratch ACL for stage 7 backups.
    merge = load_module("pinned_merge", recipe / "manifest_merge.py")
    os.environ["TMO_GODOT_PROOF"] = "1"

    def check(script, args, label, marker):
        log = work / (label + ".txt")
        command = [watchdog, "2400", godot, "--headless", "--path", str(game),
                   "--script", "res://render/" + script, "--", *args]
        merge.run_check(command, log, marker)
        report = log.read_text(encoding="utf-8", errors="replace")
        print(label, next(line for line in report.splitlines() if line.startswith(marker)))
        return report

    publish_batch(review, merge, source, game, work, stamp, plan, check)
    print(f"Published {len(plan['ships'])} ships from {source} at {commit}")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__, allow_abbrev=False)
    for arg in ("source", "selection", "commit", "game", "work", "stamp", "mirror", "godot", "watchdog"):
        parser.add_argument(arg)
    parser.add_argument("--approval-ref", help="Link to Ryan's #3245 OK for a review bake")
    parser.add_argument("--proof", type=Path, help="stale_bakes --json report with production export matches")
    main(**vars(parser.parse_args()))
