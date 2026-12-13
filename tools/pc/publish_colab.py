"""Publish one approved Colab selection. Called by jobs/publish_ship.bat."""
from contextlib import contextmanager
import importlib.util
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
        raise ValueError("Supply the full lowercase bake commit")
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


def plan_publish(review, source, selection, recipes, commit):
    run = review.read(source / "run_manifest.json")
    if "station" in selection.split(","):
        raise ValueError("Station and Outpost need the station production install")
    wanted = review.selection(run, selection)
    plan = review.verified_plan(TOOLS / "colab/colab_bake_runner.py", source, selection, recipes, commit)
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
    def refresh(incoming=None):
        args = ["--ships-only"]
        log = "ships_cache"
        if incoming is not None:
            args += ["--ships", incoming.as_posix()]
            log = next(incoming.iterdir()).name + "_install_cache"
        check("build_assets.gd", args, log, "[assets] ships refreshed:")

    def readback(code, phase="install"):
        check("test/installed_ship_check.gd", [code], f"{code}_{phase}", f"INSTALL READBACK PASS code={code} ")

    kept = {}
    replaced = game / "_replaced"
    with batch_lock(merge, game):
        replaced.mkdir(exist_ok=True)
        (replaced / ".gdignore").touch()
        # Preserve exact formatting as well as rows on a failed batch.
        manifests = {game / rel: (game / rel).read_bytes() for rel in (publish.ASSET, publish.CACHE)}
        for ship in plan["ships"]:
            code = ship["code"]
            dest = replaced / f"{code}_{stamp}"
            publish.backup(game, code, dest)
            kept[code] = dest
            keep_undo(work, dest, code)
        try:
            # Same verified snapshot and transaction as the bench, using the
            # run's manifest_merge.install (the install core of --install).
            review.install_ships(merge, source, game, work, plan, refresh, readback)
            refresh()
            for code, dest in kept.items():
                readback(code, "published")
                publish.manifest_patch(game, code, work / f"manifest_patch_{code}.json")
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


def main(source, selection, commit, game, work, stamp, mirror, godot, watchdog):
    source, game, work = (Path(p).resolve(strict=True) for p in (source, game, work))
    if os.environ.get("PROOF_COPY"):
        if not game.is_relative_to(Path(os.environ["TEMP"]).resolve()) or game.name != "godot":
            raise ValueError("The proof needs a private godot copy under TEMP")
    if not (game / "project.godot").is_file() or not re.fullmatch(r"\d{8}_\d{6}", stamp):
        raise ValueError("Expected a Godot project and a publish timestamp")
    recipe = pin_tools(mirror, commit, work)
    review = load_module("review", work / "review.py")
    plan = plan_publish(review, source, selection, recipe / "ships", commit)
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
        lines = log.read_text(encoding="utf-8", errors="replace").splitlines()
        print(label, next(line for line in lines if line.startswith(marker)))

    publish_batch(review, merge, source, game, work, stamp, plan, check)
    print(f"Published {len(plan['ships'])} ships from {source} at {commit}")


if __name__ == "__main__":
    main(*sys.argv[1:])
