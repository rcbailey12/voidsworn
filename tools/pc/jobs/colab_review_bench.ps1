param(
  [string]$RunFolder,
  [string]$Selection,
  [string]$Resume,
  [string]$BenchCheckout,
  [string]$RuntimePin,
  [switch]$RebuildStationDebris
)
$ErrorActionPreference = 'Stop'

# Use the same Python libraries as Colab, stage 7 and the look bench. The entry
# point lives in this helper so the job ships as one bat and one ps1.
$reviewPython = @'
from collections import defaultdict
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys


def read(path):
    return json.loads(path.read_bytes())


def require(ok, message):
    if not ok:
        raise ValueError(message)


FACTIONS = ("voidsworn", "corsair", "ithar", "deathless", "chorus", "hegemony")
STATION_CODES = ("station_T2", "station_outpost")
STATION_VIEWS = ("ST1_teaching_3hex", "ST2_big_19hex", "ST3_hole_1hex", "ST4_hole_19hex", "ST5_hole_37hex")


def selection(run, selector):
    targets = run["targets"]
    if selector == "station":
        require(targets.get("station") == "station", "No station target in this download")
        return ["station"]
    if selector in FACTIONS:
        wanted = [name for name in targets if name.startswith(selector + "_")]
    else:
        wanted = list(dict.fromkeys(name.strip() for name in selector.split(",")))
        require(all(re.fullmatch(r"[A-Za-z0-9]+_[A-Za-z0-9_]+", name) for name in wanted),
                "Choose station, a faction ID or comma-separated recipe IDs")
    require(wanted, f"No {selector} targets in this download")
    return wanted


def verified_plan(runner, source, selector, recipes, pin, runtime_pin=None):
    manifest = source / "run_manifest.json"
    before = manifest.read_bytes()
    run = json.loads(before)
    require(run["git_sha"] == pin, "Run manifest changed while loading the bake pin")
    for name, code in run["targets"].items():
        require(re.fullmatch(r"[A-Za-z0-9_]+", name) and re.fullmatch(r"[A-Za-z0-9_]+", code),
                "Invalid recipe ID or code in run manifest")
    wanted = selection(run, selector)
    # Retain the receipt bytes from the files the verifier is about to check.
    markers = {name: source / name / ".done.json" for name in wanted if name in run["targets"]}
    receipts = {name: path.read_bytes() for name, path in markers.items() if path.is_file()}
    subprocess.run([sys.executable, "-I", "-B", str(runner), "--verify", "--partial",
                    "--out-dir", str(source)], check=True)
    require(manifest.read_bytes() == before, "Run manifest changed during verification")
    for name in wanted:
        if name not in receipts:
            print(f"NOT SAVED {name}", flush=True)
    if selector == "station":
        require("station" in receipts, "Station was not saved")
    ships = []
    for name, receipt in receipts.items():
        require((source / name / ".done.json").read_bytes() == receipt,
                f"Receipt changed during verification: {name}")
        if name == "station":
            hashes = json.loads(receipt)["sha256"]
            return dict(run=source.name, pin=pin, runtime_pin=runtime_pin or pin,
                        station={code: hashes[code + ".glb"] for code in STATION_CODES})
        recipe = read(recipes / (name + ".json"))
        code = run["targets"][name]
        require(recipe["game_code"] == code, f"{name} maps to a different code at {pin}: {code}")
        ships.append(dict(id=name, name=recipe["name"], code=code, faction=name.split("_", 1)[0],
                          sha256=json.loads(receipt)["sha256"]))
    require(ships, "No selected ships were saved")
    require(len({ship["code"].casefold() for ship in ships}) == len(ships), "Duplicate selected hull code")
    return dict(run=source.name, pin=pin, runtime_pin=runtime_pin or pin, ships=ships)


def copy_fleet(shared, fleet):
    props = fleet / "assets/ships/a4_props.gd"
    props_hash = digest(props) if props.is_file() else None
    manifests = (Path("gen/manifest.json"), Path("assets/ships/manifest.json"))

    def skip_archived(directory, names):
        folder = Path(directory).relative_to(shared)
        skipped = []
        for name in names:
            path = folder / name
            target = fleet / path
            if path.is_relative_to("assets/ships") and (
                    name.casefold() == "test" or name.casefold().endswith((".gd", ".gd.uid"))):
                skipped.append(name)
            # Merge directories, but only the two installed manifests can replace archived files.
            elif path not in manifests and target.exists() and not (target.is_dir() and (shared / path).is_dir()):
                skipped.append(name)
        return skipped

    for relative in ("gen", "assets/ships"):
        source = shared / relative
        require(source.is_dir() and source.resolve() == source, f"Expected a plain fleet folder: {source}")
        for directory, dirs, files in os.walk(source, followlinks=False):
            for name in (dirs + files):
                item = Path(directory) / name
                require(not (item.is_symlink() or item.is_junction()), f"Linked fleet input: {item}")
        shutil.copytree(source, fleet / relative, dirs_exist_ok=True, ignore=skip_archived)
    if props_hash is not None:
        require(digest(props) == props_hash, "Archived a4_props.gd changed while copying the installed fleet")


def install_ships(merge, source, fleet, work, plan, refresh, readback):
    for ship in plan["ships"]:
        code = ship["code"]
        snapshot = work / code
        snapshot.mkdir()
        hashes = merge.export_snapshot(source / ship["id"], snapshot, code)
        require(all(ship["sha256"].get(name) == sha for name, sha in hashes.items()),
                f"Export changed after verification: {ship['id']}")
        merge.install(fleet, code, snapshot, hashes, refresh, lambda: readback(code))


def check_log(path):
    log = path.read_text(encoding="utf-8", errors="replace")
    failure = re.search(r"(?m)^.*(?:ERROR:|SCRIPT ERROR|Parse Error:|LOOK_BENCH_PROPS_FAILED|big-spot readback is skipped).*", log)
    if failure:
        raise ValueError(f"{path.name}: {failure[0]}")
    return log


def install_station(source, fleet, work, hashes, check):
    kit = fleet.parent / "tools/blender/kits/hegemony_station"
    assets = fleet / "assets/ships"
    for code in STATION_CODES:
        glb = assets / code / (code + ".glb")
        glb.parent.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(source / "station" / glb.name, glb)
        with glb.open("rb") as stream:
            require(hashlib.file_digest(stream, "sha256").hexdigest() == hashes[code],
                    f"Export changed after verification: {glb.name}")
    # Check both copies before starting Godot. T2 must be ready for the outpost's big-spot readback.
    for code in STATION_CODES:
        scene = fleet / "gen/ships" / (code + ".scn")
        scene.unlink(missing_ok=True)
        log = code + "_readback.txt"
        if code == "station_T2":
            check(str(kit / "install.gd"), [], log, "T2 INSTALL READBACK PASS")
        else:
            outpost = assets / code / (code + ".glb")
            check(str(kit / "outpost_install.gd"), [str(outpost)], log, "OUTPOST INSTALL READBACK PASS")
        check_log(work / log)
        require(scene.is_file() and scene.stat().st_size, f"Missing rebuilt {scene.name}")


def digest(path):
    require(path.is_file() and path.stat().st_size, f"Missing or empty {path.name}")
    with path.open("rb") as stream:
        return hashlib.file_digest(stream, "sha256").hexdigest()


def rebuild_debris(fleet, work, t2_hash, check, watchdog, blender):
    kit = fleet.parent / "tools/blender/kits/hegemony_station"
    generator = kit / "debris.py"
    station = fleet / "assets/ships/station_T2/station_T2.glb"
    out = work / "debris_out"
    out.mkdir()
    require(digest(station) == t2_hash, "Private station_T2.glb changed before debris build")
    generator_hash = digest(generator)
    subprocess.run([watchdog, "1800", blender, "--background", "--factory-startup", "--python-exit-code", "1",
                    "--python", str(generator), "--", "--station", str(station), "--out", str(out)],
                   cwd=work, env=dict(os.environ, TMO_GODOT_PROOF=""), check=True)
    glb = out / "station_T2_debris.glb"
    glb_hash = digest(glb)
    manifest = read(out / "debris_manifest.json")
    require(manifest.get("material_source_sha256") == t2_hash == digest(station),
            "Debris material_source_sha256 differs from verified station_T2.glb")
    require(manifest.get("generator_sha256") == generator_hash == digest(generator),
            "Debris generator_sha256 differs from archived debris.py")
    require(manifest.get("frame_clean") is True, "Debris was not frame cleaned")
    scene = fleet / "gen/ships/station_T2_debris.scn"
    scene.unlink(missing_ok=True)
    check(str(kit / "debris_install.gd"), [str(glb)], "debris_install.txt", "T2 DEBRIS CACHE INSTALLED")
    check_log(work / "debris_install.txt")
    scene_hash = digest(scene)
    check(str(kit / "debris_check.gd"), [str(out / "debris_check.json")], "debris_check.txt", "T2 DEBRIS CHECK PASS")
    check_log(work / "debris_check.txt")
    require(digest(scene) == scene_hash and digest(glb) == glb_hash, "Debris changed during readback")
    # Generators before the neutral palette used the legacy colours exclusively.
    return dict(material_source_sha256=t2_hash, generator_sha256=generator_hash,
                glb_sha256=glb_hash, scn_sha256=scene_hash, palette=manifest.get("palette", "legacy"))


def run_label(plan):
    title = f"{plan['run']} @ {plan['pin'][:12]}"
    if plan["runtime_pin"] != plan["pin"]:
        title += f", runtime {plan['runtime_pin'][:8]}"
    return title


def label(plan, ship):
    return f"{run_label(plan)}, {ship['name']} ({ship['code']}), review stage"


def write_review(folder, plan, **extra):
    review = dict(plan, **extra)
    (folder / "review.json").write_text(json.dumps(review, indent=2) + "\n", encoding="utf-8")
    lines = [run_label(plan), f"pin {plan['pin']}", f"runtime_pin {plan['runtime_pin']}"]
    if "debris" in plan:
        lines.extend(f"debris.{key} {value}" for key, value in plan["debris"].items())
    (folder / "README.txt").write_text("\n".join(lines) + "\n", encoding="utf-8")


def saved_plan(home, receipt):
    require(receipt["LB_RUN_NAME"] == "colab-review-" + home.name.removeprefix("bench-"),
            "Receipt names another bench run")
    data = (home / "plan.json").read_bytes()
    require(hashlib.sha256(data).hexdigest() == receipt["plan_sha256"], "Saved plan changed")
    plan = json.loads(data)
    require(plan["pin"] == receipt["pin"] and re.fullmatch("[0-9a-f]{40}", plan["pin"]),
            "Receipt and plan pins differ")
    # Failed attempts saved before runtime pins were introduced always captured the bake commit.
    if "runtime_pin" not in plan and "runtime_pin" not in receipt:
        plan["runtime_pin"] = plan["pin"]
    else:
        require(plan.get("runtime_pin") == receipt.get("runtime_pin")
                and re.fullmatch("[0-9a-f]{40}", plan["runtime_pin"]), "Receipt and plan runtime pins differ")
    require(plan.get("debris") == receipt.get("debris"), "Receipt and plan debris differ")
    source = Path(receipt["run_folder"])
    require(source.is_absolute() and source.name == plan["run"], "Receipt names another download")
    if "station" in plan:
        require(receipt["selection"] == "station" and receipt["factions"] == ["station"]
                and set(plan["station"]) == set(STATION_CODES)
                and all(re.fullmatch("[0-9a-f]{64}", sha) for sha in plan["station"].values()),
                "Invalid station review receipt")
        return plan
    ships = plan["ships"]
    wanted = selection({"targets": [ship["id"] for ship in ships]}, receipt["selection"])
    require(ships and sorted({s["faction"] for s in ships}) == receipt["factions"], "Wrong receipt factions")
    for ship in ships:
        faction, code = ship["faction"], ship["code"]
        require(faction in FACTIONS and ship["id"].startswith(faction + "_") and ship["id"] in wanted
                and re.fullmatch("[A-Za-z0-9_]+", code) and re.fullmatch("[0-9a-f]{64}", ship["sha256"][code + ".glb"]),
                "Invalid ship in saved plan")
    return plan


def capture_file(capture, name):
    path = capture / name
    require(path.is_relative_to(capture) and path.resolve(strict=True) == path and path.is_file(),
            f"Expected a plain file in the saved capture: {name}")
    return path


def review_image(pictures, plan, capture, name):
    path = capture_file(capture, name)
    capture_file(capture, name + ".provenance.json")
    stamp = pictures.verify(path)
    require(stamp["source_commit"] == plan["runtime_pin"], f"Wrong capture pin in {path}")
    require(stamp["stage"] == pictures.PRE_MERGE_STAGE, f"Wrong capture stage in {path}")
    return pictures.open_picture(path, required=True).convert("RGB"), stamp


def pack_station(pictures, plan, capture, output, report):
    from PIL import Image, ImageDraw, ImageFont

    require(not (capture / "PROPS_FAILED.txt").exists(), "Found PROPS_FAILED.txt")
    check_log(capture_file(capture, "import.txt"))
    require("LOOK_BENCH_DONE" in check_log(capture_file(capture, "bench_log.txt")), "Incomplete props capture")
    props = report["parts"]["props"]
    require(props["path"] == "new" and props["failures"] == [], f"Failed station props: {props}")
    # Props also produces hulks. Only relay the five live station layouts at both fixed cameras.
    expected = {(view + "_new", cam) for view in STATION_VIEWS for cam in (26, 170)}
    stills = {}
    for row in report["stills"]:
        if row["part"] != "props" or not row["id"].startswith("ST"):
            continue
        key = row["id"], row["cam"]
        require(key in expected and key not in stills and row["old_path"] is False
                and row["file"] == f"props/{key[0]}__c{key[1]}.png", f"Invalid station capture: {key}")
        stills[key] = row["file"]
    require(stills.keys() == expected, f"Missing station captures: {expected - stills.keys()}")

    title = f"{run_label(plan)}, station review"
    font = ImageFont.truetype("arial.ttf", 18)
    sheet = Image.new("RGB", (416 * len(STATION_VIEWS), 660), "#10151e")
    draw = ImageDraw.Draw(sheet)
    draw.text((8, 6), title, font=font, fill="white")
    sources = []
    for i, view in enumerate(STATION_VIEWS):
        for j, cam in enumerate((26, 170)):
            image, stamp = review_image(pictures, plan, capture, stills[view + "_new", cam])
            caption = f"{view}   cam {cam}"
            canvas = Image.new("RGB", (image.width, image.height + 132), "#10151e")
            canvas.paste(image)
            ImageDraw.Draw(canvas).text((8, image.height + 4), f"{caption}   {title}", font=font, fill="white")
            pictures.save_picture(canvas, output / f"{view}_cam{cam}.png", pictures.PRE_MERGE_STAGE, [stamp])
            x, y = 8 + 416 * i, 34 + 260 * j
            draw.text((x, y), caption, font=font, fill="white")
            image.thumbnail((400, 225), Image.Resampling.LANCZOS)
            sheet.paste(image, (x, y + 24))
            sources.append(stamp)
    pictures.save_picture(sheet, output / "contact.jpg", pictures.PRE_MERGE_STAGE, sources, quality=90)
    write_review(output, plan)


def pack(pictures, plan, capture, output):
    from PIL import Image, ImageDraw, ImageFont
    import textwrap

    report = read(capture_file(capture, "bench.json"))
    require(report["commit"] == plan["runtime_pin"][:8], "Bench ran a different game pin")
    if "station" in plan:
        return pack_station(pictures, plan, capture, output / "station", report)
    stills = {}
    for row in report["stills"]:
        if row["sky"] != "world":
            continue
        key = (row["code"], row["cam"])
        require(key not in stills, f"Duplicate capture: {key}")
        stills[key] = row
    expected = {(ship["code"], cam) for ship in plan["ships"] for cam in (26, 170)}
    require(stills.keys() == expected, f"Unexpected or missing captures: {stills.keys() ^ expected}")
    font = ImageFont.truetype("arial.ttf", 16)
    groups = defaultdict(list)
    for ship in plan["ships"]:
        code = ship["code"]
        tiles = []
        for cam in (26, 170):
            row = stills[code, cam]
            require(row.get("glb_sha256") == ship["sha256"][code + ".glb"],
                    f"Bench did not prove the downloaded GLB for {code}")
            image, stamp = review_image(pictures, plan, capture, row["file"])
            caption = label(plan, ship)
            lines = textwrap.fill(caption, width=max(20, (image.width - 16) // 9))
            canvas = Image.new("RGB", (image.width, image.height + 104 + 20 * (lines.count("\n") + 2)), "#10151e")
            canvas.paste(image, (0, 0))
            ImageDraw.Draw(canvas).multiline_text((8, image.height + 4), f"{lines}\ncam {cam}", font=font, fill="white")
            # The stamp sits below the caption and original pixels.
            path = output / ship["faction"] / f"{code}_cam{cam}.png"
            pictures.save_picture(canvas, path, pictures.PRE_MERGE_STAGE, [stamp])
            thumb = image.copy()
            thumb.thumbnail((580, 340), Image.Resampling.LANCZOS)
            tiles.append((thumb, stamp))
        groups[ship["faction"]].append((ship, tiles))
    for faction, ships in groups.items():
        row_height = 385
        sheet = Image.new("RGB", (1200, row_height * len(ships) + 110), "#10151e")
        draw = ImageDraw.Draw(sheet)
        sources = []
        for i, (ship, tiles) in enumerate(ships):
            y = i * row_height
            draw.text((12, y + 6), label(plan, ship), font=font, fill="white")
            for j, (tile, stamp) in enumerate(tiles):
                x = 12 + 590 * j
                sheet.paste(tile, (x, y + 48))
                draw.text((x, y + 26), f"cam {(26, 170)[j]}", font=font, fill="white")
                sources.append(stamp)
        pictures.save_picture(sheet, output / faction / "contact.jpg", pictures.PRE_MERGE_STAGE, sources, quality=90)
        write_review(output / faction, plan, ships=[
            dict(code=ship["code"], label=label(plan, ship), glb_sha256=ship["sha256"][ship["code"] + ".glb"])
            for ship, _ in ships])


def main():
    step, folder, tools, *args = sys.argv[1:]
    work = Path(folder)
    tools = Path(tools)
    plan_file = work / "plan.json"
    if step == "verify":
        source, selector, pin, runtime_pin, runner = args
        plan = verified_plan(Path(runner), Path(source), selector,
                             work / "pin/tools/recipe/ships", pin, runtime_pin)
        plan_file.write_text(json.dumps(plan), encoding="utf-8")
    elif step == "install":
        source, shared, godot, watchdog, *debris = args
        sys.path.insert(0, str(tools / "recipe"))
        sys.path.insert(0, str(tools / "pc/pysite"))
        import sitecustomize  # Inherit ACLs on stage 7 backup directories inside our TEMP.
        import manifest_merge as merge

        fleet = work / "pin/godot"
        copy_fleet(Path(shared), fleet)

        def check(script, args, log, marker):
            command = [watchdog, "1800", godot, "--headless", "--path", str(fleet), "--script", script, "--", *args]
            merge.run_check(command, work / log, marker)

        def refresh(ships):
            check("res://render/build_assets.gd", ["--ships-only", "--ships", ships.as_posix()],
                  "cache.txt", "[assets] ships refreshed:")

        def readback(code):
            check("res://render/test/installed_ship_check.gd", [code],
                  code + "_readback.txt", f"INSTALL READBACK PASS code={code} ")

        plan = read(plan_file)
        if "station" in plan:
            install_station(Path(source), fleet, work, plan["station"], check)
            if debris:
                plan["debris"] = rebuild_debris(fleet, work, plan["station"]["station_T2"], check, watchdog, *debris)
                plan_file.write_text(json.dumps(plan), encoding="utf-8")
        else:
            install_ships(merge, Path(source), fleet, work, plan, refresh, readback)
    elif step == "pack":
        sys.path.insert(0, str(tools))
        import picture_provenance as pictures

        receipt = read(work / "review_receipt.json")
        plan = saved_plan(work, receipt)
        capture = work / "runs" / receipt["LB_RUN_NAME"]
        require(capture_file(capture, "DONE.txt").read_text().strip() == plan["runtime_pin"][:8],
                "Missing completed look bench run at the saved pin")
        pack(pictures, plan, capture, Path(args[0]))


if __name__ == "__main__":
    main()
'@

function Invoke-Checked([string]$File, [string[]]$Words) {
  & $File @Words
  if ($LASTEXITCODE -ne 0) {
    $failure = [System.InvalidOperationException]::new("$([IO.Path]::GetFileName($File)) exited $LASTEXITCODE")
    # Git also uses 128 for ordinary archive errors. Only a runner lock timeout warrants that retry.
    if ($File -ne 'git.exe') { $failure.Data['ExitCode'] = $LASTEXITCODE }
    throw $failure
  }
}

function Read-JsonFile([string]$Path) {
  ConvertFrom-Json -InputObject ([IO.File]::ReadAllText($Path))
}

function Get-SharedHashes([string]$Shared, [string]$When) {
  foreach ($name in @('gen\manifest.json', 'assets\ships\manifest.json')) {
    $hash = (Get-FileHash -LiteralPath (Join-Path $Shared $name) -Algorithm SHA256).Hash
    Write-Host "$When SHA-256 build\godot\$name $hash"
    $hash
  }
}

function Copy-BenchManifest([string]$Checkout) {
  $expected = Join-Path $env:TEMP 'repo'
  if ($env:LB_FRESH -cne '1' -or [IO.Path]::GetFullPath($Checkout) -ine $expected -or
      -not (Test-Path -LiteralPath (Join-Path $env:TEMP '.voidsworn-run-owner') -PathType Leaf)) {
    throw 'The manifest hook needs a fresh look bench checkout'
  }
  $owner = [IO.File]::ReadAllText((Join-Path $env:TEMP '.voidsworn-run-owner'))
  if ($owner -cnotmatch '\A[0-9a-f]{32}\z' -or (Split-Path -Leaf $env:TEMP) -cne "voidsworn-run-$owner") {
    throw 'The manifest hook needs the look bench scratch owner marker'
  }
  $project = Join-Path $Checkout 'godot'
  # capture_hulls._repair writes gen/manifest.json with tabs during preflight.
  # The fresh copy skips existing files, including that file and the tracked ship manifest.
  $files = @('gen\manifest.json', 'assets\ships\manifest.json')
  if ($env:LB_ARGS -ceq '--part props') {
    # Props reports layout IDs, not GLB hashes. Ensure the checkout uses both private rebuilds.
    foreach ($kind in @('rig', 'ring', 'spire')) {
      if (Test-Path -LiteralPath (Join-Path $project "gen\ships\station_$kind.scn")) {
        throw "A station_$kind scene would override the review models"
      }
    }
    foreach ($code in @('station_T2', 'station_outpost')) {
      $files += @("gen\ships\$code.scn", "assets\ships\$code\$code.glb")
    }
    if ($env:CRB_STATION_DEBRIS -ceq '1') { $files += 'gen\ships\station_T2_debris.scn' }
  }
  foreach ($name in $files) {
    $source = Join-Path $env:LB_SHIPS $name
    $target = Join-Path $project $name
    $hash = (Get-FileHash -LiteralPath $source -Algorithm SHA256).Hash
    if ($name -eq 'gen\ships\station_T2_debris.scn' -and $hash -ne $env:CRB_DEBRIS_SHA256) {
      throw 'Private debris cache differs from the checked scene'
    }
    Copy-Item -LiteralPath $source -Destination $target -Force
    if ((Get-FileHash -LiteralPath $target -Algorithm SHA256).Hash -ne $hash) {
      throw "The private fleet cache did not reach the look bench ($name)"
    }
  }
}

function Assert-InsideVt([string]$Path, [string]$Vt) {
  # relay_push.ps1 refuses any attempt folder outside voidsworn_test; fail before the GPU run, not at the relay.
  $root = [IO.Path]::GetFullPath($Vt).TrimEnd('\', '/')
  $full = [IO.Path]::GetFullPath($Path).TrimEnd('\', '/')
  if (-not $full.StartsWith($root + [IO.Path]::DirectorySeparatorChar, [StringComparison]::OrdinalIgnoreCase)) {
    throw "The look bench home must be inside $root so its relay is accepted: $full"
  }
  return $full
}

function Save-ReviewReceipt($BenchHome, $PlanPath, $Source, $Selector, $Version, $RunName) {
  $saved = Join-Path $BenchHome 'plan.json'
  Copy-Item -LiteralPath $PlanPath -Destination $saved
  $plan = Read-JsonFile $saved
  $date = Get-Date -Format 'MMdd'
  if ($plan.run -match '\Afleet_review_(?<date>\d{4})(?:_|\z)') { $date = $Matches['date'] }
  $receipt = [ordered]@{
    run_folder = $Source
    selection = $Selector.Trim()
    pin = $plan.pin
    runtime_pin = $plan.runtime_pin
    LB_RUN_NAME = $RunName
    tools_version = $Version
    factions = @(if ($plan.station) { 'station' } else { $plan.ships.faction | Sort-Object -Unique })
    relay_date = $date
    plan_sha256 = (Get-FileHash -LiteralPath $saved -Algorithm SHA256).Hash.ToLowerInvariant()
  }
  if ($plan.debris) { $receipt.debris = $plan.debris }
  [IO.File]::WriteAllText((Join-Path $BenchHome 'review_receipt.json'), ($receipt | ConvertTo-Json -Depth 5))
  Write-Host "Review bench home: $BenchHome"
}

function Close-FailedReview($Path) {
  try { $null = Complete-EphemeralDir -Path $Path -ExitCode 1 }
  catch { Write-Warning "could not close $Path as failed: $_" }
}

function Assert-ReviewPin($Tools, $Mirror, $Pin) {
  . (Join-Path $Tools 'pc\runner_common.ps1') cleanup-library
  function Test-ReviewCommit {
    $resolved = @(Git @('--git-dir', $Mirror, 'rev-parse', '--verify', '--quiet', "${Pin}^{commit}"))
    return ($gitExit -eq 0 -and $resolved.Count -eq 1 -and $resolved[0] -ceq $Pin)
  }
  if (Test-ReviewCommit) { return }

  # A pre-fetched PR head need not be on main. Refresh only main for a missing commit.
  $origin = if ($test) { $env:PC_TEST_SOURCE } else { 'https://github.com/rcbailey12/voidsworn' }
  if (-not $origin) { throw 'Review mirror needs a source' }
  Set-PCGitNonInteractive
  $null = Update-SharedMirror $Mirror $origin 'colab_review_bench' -ReportWait -Branches @('main') -Required @('main')
  if (-not (Test-ReviewCommit)) { throw "Review commit $Pin is missing from the mirror after fetching origin/main" }
}

function Invoke-ReviewCapture($Pc, $Tools, $Version, $Python) {
  if (-not $RunFolder -or -not $Selection) { throw 'Supply the extracted run folder and station, a faction or recipe IDs' }
  $benchDir = $null
  trap {
    if ($benchDir) { Close-FailedReview $benchDir.Path }
    break
  }
  $source = (Get-Item -LiteralPath $RunFolder).FullName
  $pin = (Read-JsonFile (Join-Path $source 'run_manifest.json')).git_sha
  if ($pin -cnotmatch '\A[0-9a-f]{40}\z') { throw 'The run manifest needs a full git pin' }
  $capturePin = if ($RuntimePin) { $RuntimePin } else { $pin }
  $installArgs = @()
  if ($RebuildStationDebris) {
    $config = Join-Path $Pc 'blender_path.txt'
    if (-not (Test-Path -LiteralPath $config -PathType Leaf)) { throw "Missing Blender path file $config" }
    $blender = [IO.File]::ReadAllText($config).Trim()
    if (-not [IO.Path]::IsPathRooted($blender) -or -not (Test-Path -LiteralPath $blender -PathType Leaf)) {
      throw "Missing Blender executable in $config"
    }
    $installArgs += $blender
  }
  $id = [guid]::NewGuid().ToString('N')
  $parent = (Get-Item -LiteralPath $env:TEMP).FullName
  $work = Join-Path $parent "voidsworn-run-$id"
  $null = [IO.Directory]::CreateDirectory($work)
  [IO.File]::WriteAllText((Join-Path $work '.voidsworn-run-owner'), $id)
  $active = [IO.File]::Open((Join-Path $work '.voidsworn-run-active'), 'CreateNew', 'ReadWrite', 'None')
  $shared = Join-Path $pc 'build\godot'
  $before = @()
  try {
    $helper = Join-Path $work 'review.py'
    [IO.File]::WriteAllText($helper, $reviewPython)
    $pinned = Join-Path $work 'pin'
    $null = [IO.Directory]::CreateDirectory($pinned)
    $archive = Join-Path $work 'pin.tar'
    $mirror = Join-Path $pc 'repo-mirror.git'
    Assert-ReviewPin $tools $mirror $pin
    if ($capturePin -cne $pin) { Assert-ReviewPin $tools $mirror $capturePin }
    $env:VOIDSWORN_REPO = $pinned
    $inputs = @('tools/recipe/ships', 'tools/blender/build_sheets/ships')
    $verifier = 'tools/colab/colab_bake_runner.py'
    # Only legacy single-pin runs can use the installed verifier if the bake tree lacks one.
    if ($RuntimePin -or $RebuildStationDebris -or
        (Invoke-Checked git.exe @("--git-dir=$mirror", 'ls-tree', '--name-only', $pin, '--', $verifier))) {
      $inputs += $verifier
      $runner = Join-Path $pinned $verifier
    } else {
      $runner = Join-Path $tools 'colab\colab_bake_runner.py'
      if (-not (Test-Path -LiteralPath $runner -PathType Leaf)) { throw "Missing verifier at $runner" }
    }
    Invoke-Checked git.exe (@("--git-dir=$mirror", 'archive', '--output', $archive, $pin) + $inputs)
    Invoke-Checked tar.exe @('-xf', $archive, '-C', $pinned)
    Invoke-Checked $python @('-I', '-B', $helper, 'verify', $work, $tools, $source, $Selection.Trim(), $pin, $capturePin, $runner)
    $planPath = Join-Path $work 'plan.json'
    $plan = Read-JsonFile $planPath
    $godot = [IO.File]::ReadAllLines((Join-Path $pc 'godot_path.txt'))[0].Trim()
    $watchdog = Join-Path $tools 'pc\tmo.bat'
    Invoke-Checked $python @('-I', '-B', '-c', 'import PIL')
    $before = @(Get-SharedHashes $shared 'BEFORE')
    $paths = @('godot')
    if ($plan.station) {
      $kit = 'tools/blender/kits/hegemony_station'
      $paths += @("$kit/install.gd", "$kit/outpost_install.gd")
      if ($RebuildStationDebris) {
        # debris_check.gd preloads inspect.gd alongside it.
        $paths += @("$kit/debris.py", "$kit/debris_install.gd", "$kit/debris_check.gd", "$kit/inspect.gd",
                    'tools/recipe/gltf_frame_clean.py', 'tools/recipe/destruct_v2.py')  # debris.py's frame cleaner
      }
      $env:VS_1767_OLD = ''
    }
    Invoke-Checked git.exe (@("--git-dir=$mirror", 'archive', '--output', $archive, $capturePin) + $paths)
    Invoke-Checked tar.exe @('-xf', $archive, '-C', $pinned)
    Remove-Item -LiteralPath $archive
    $fleet = Join-Path $pinned 'godot'
    $env:PC_GPU_MODE = 'none'
    $env:PC_REAL_PROFILE = ''
    $env:TMO_OWN_COPY = '1'
    $env:TMO_GODOT_PROOF = '1'
    $env:PC_GPU_ISSUE = '3797'
    $priorTemp = $env:TEMP
    $priorTmp = $env:TMP
    $env:TEMP = $work
    $env:TMP = $work
    $priorTmpDir = $env:TMPDIR
    $env:TMPDIR = $work
    try {
      Invoke-Checked $watchdog @('1800', $godot, '--headless', '--path', $fleet, '--import')
      Invoke-Checked $python (@('-I', '-B', $helper, 'install', $work, $tools, $source, $shared, $godot, $watchdog) + $installArgs)
    } finally {
      $env:TEMP = $priorTemp
      $env:TMP = $priorTmp
      $env:TMPDIR = $priorTmpDir
      $env:TMO_GODOT_PROOF = ''
    }

    $env:LB_FRESH = '1'
    $env:LB_QUIET = '1'
    # look_bench relays its runs and sheets from LB_HOME (LB_FRESH), and relay_push only accepts folders inside
    # voidsworn_test, so the bench home cannot live in the private TEMP work folder (issue 3797 live run, Dec 13).
    $benchDir = New-EphemeralDir -Kind colab_review -RunId "bench-$id" -CeilingSeconds 3600 -Issue '3797'
    $env:LB_HOME = Assert-InsideVt $benchDir.Path $pc
    $env:LB_SHIPS = $fleet
    $env:LB_SHEETS = Join-Path $env:LB_HOME 'sheets'
    $env:LB_RUN_NAME = "colab-review-$id"
    $env:CRB_STATION_DEBRIS = ''
    $env:CRB_DEBRIS_SHA256 = ''
    if ($RebuildStationDebris) {
      $plan = Read-JsonFile $planPath
      $env:CRB_STATION_DEBRIS = '1'
      $env:CRB_DEBRIS_SHA256 = $plan.debris.scn_sha256
    }
    Save-ReviewReceipt $env:LB_HOME $planPath $source $Selection $version $env:LB_RUN_NAME
    if ($plan.station) {
      # _props_part always renders cameras 170 and 26.
      $env:LB_ARGS = '--part props'
    } else {
      $codes = $plan.ships.code -join ','
      $env:LB_ARGS = "--part fleet --fleet-cams 26,170 --fleet-skies world --fleet-codes $codes --build-ships res://assets/ships"
    }
    $env:LB_MOMENTS = ''
    $env:LB_PRE_RUN = Join-Path $PSScriptRoot 'colab_review_bench.bat'
    $env:CRB_BENCH_HOOK = '1'
    $env:PICTURE_PREVIEW_ASSET = '1'
    $env:JW_NO_REFRESH = '1'
    $env:JW_TOOLS = Join-Path $tools 'pc'
    $env:JW_HASHES = Join-Path $tools 'hashes.txt'
    if (-not $env:PC_GPU_RAM_GB) { $env:PC_GPU_RAM_GB = '4' }
    if (-not $env:PC_GPU_VRAM_GB) { $env:PC_GPU_VRAM_GB = '8' }
    $priorToolRef = $env:LB_TOOL_REF
    try {
      # Keep the overlay on the verified capture commit unless the caller chose another tool.
      if (-not $priorToolRef) { $env:LB_TOOL_REF = $capturePin }
      Write-Host "Review capture $capturePin with LB_TOOL_REF=$env:LB_TOOL_REF"
      Invoke-Checked (Join-Path $tools 'pc\jobs\look_bench.bat') @($capturePin, 'none')
    } catch {
      $status = Join-Path $env:LB_HOME 'status.txt'
      if (Test-Path -LiteralPath $status -PathType Leaf) { Get-Content -LiteralPath $status -Tail 40 }
      throw
    } finally {
      $env:LB_TOOL_REF = $priorToolRef
    }
  } finally {
    try {
      if ($before.Count) {
        $after = @(Get-SharedHashes $shared 'AFTER')
        if ($before[0] -ne $after[0] -or $before[1] -ne $after[1]) { throw 'A shared build manifest changed during the review' }
        [IO.File]::WriteAllLines((Join-Path $work 'build-sha256.txt'), @(
          "gen/manifest.json BEFORE $($before[0]) AFTER $($after[0])",
          "assets/ships/manifest.json BEFORE $($before[1]) AFTER $($after[1])"))
        # The bench can fail its own relay after rendering. Keep the original proof even then.
        if ($benchDir) { Copy-Item -LiteralPath (Join-Path $work 'build-sha256.txt') -Destination $benchDir.Path }
      }
    } finally {
      # Only remove the unique directory created above, under the resolved TEMP parent.
      $active.Dispose()
      $resolved = Get-Item -LiteralPath $work -Force
      if ($resolved.FullName -ieq (Join-Path $parent "voidsworn-run-$id") -and
          -not ($resolved.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
        Remove-Item -LiteralPath $resolved.FullName -Recurse -Force
      }
    }
  }
}

function Open-ReviewBench($Bench, $Pc, $Retry) {
  $root = Join-Path (Get-EphemeralRoot -PcRoot $Pc) 'colab_review'
  $leaf = Split-Path -Leaf $bench
  if ((Split-Path -Parent $bench) -ine $root -or $leaf -cnotmatch '\Abench-[a-f0-9]{32}\z') {
    throw "Expected a colab_review bench home under $root"
  }
  Assert-EphemeralPlainAncestors $bench
  $files = @('.ephemeral.json', '.voidsworn-run-active', 'review_receipt.json', 'plan.json', 'build-sha256.txt')
  if ($Retry) { $files += '.voidsworn-run-failed' }
  foreach ($name in $files) {
    $item = Get-Item -LiteralPath (Join-Path $bench $name) -Force
    if ($item -isnot [IO.FileInfo] -or ($item.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
      throw "Expected a plain bench file: $name"
    }
  }
  # Use look_bench's existing lock so two retries cannot both publish the failed attempt.
  $claim = [IO.File]::Open((Join-Path $bench '.voidsworn-run-active'), 'Open', 'Read', 'None')
  try {
    $meta = Read-JsonFile (Join-Path $bench '.ephemeral.json')
    $expected = if ($Retry) { 'failed' } else { 'active' }
    if ($meta.kind -cne 'colab_review' -or $meta.runId -cne $leaf -or $meta.status -cne $expected -or
        ($Retry -and -not $meta.exitCode)) {
      throw "Expected a $expected colab_review bench home"
    }
    return $claim
  } catch {
    $claim.Dispose()
    throw
  }
}

function Publish-Review($BenchHome, $Pc, $Tools, $Python, [switch]$Retry) {
  $bench = Assert-InsideVt $BenchHome $Pc
  $claim = $null
  $output = $null
  try {
    $claim = Open-ReviewBench $bench $Pc $Retry
    $receipt = Read-JsonFile (Join-Path $bench 'review_receipt.json')
    $date = $receipt.relay_date
    if ($receipt.tools_version -cnotmatch '\A[0-9a-f]{12}\z' -or $date -cnotmatch '\A[0-9]{4}\z' -or
        $receipt.LB_RUN_NAME -cnotmatch '\Acolab-review-([0-9a-f]{12})[0-9a-f]{20}\z') {
      throw 'Invalid review receipt for this bench home'
    }
    $attempt = $Matches[1]
    $proof = Join-Path $bench 'build-sha256.txt'
    $hashes = [IO.File]::ReadAllLines($proof)
    if ($hashes.Count -ne 2 -or $hashes[0] -notmatch '^gen/manifest\.json BEFORE ([0-9a-f]{64}) AFTER \1$' -or
        $hashes[1] -notmatch '^assets/ships/manifest\.json BEFORE ([0-9a-f]{64}) AFTER \1$') {
      throw 'Missing proof that both build manifests were unchanged during capture'
    }
    $id = [guid]::NewGuid().ToString('N')
    $result = New-EphemeralDir -Kind colab_review -RunId "r547-$date-$id" -CeilingSeconds 1800 -Issue '3797'
    $output = $result.Path
    Write-Host "Review pictures in $output"
    # Run the helper from this job, never executable code from a saved bench home.
    $reviewPython | & $Python -I -B - pack $bench $Tools $output
    if ($LASTEXITCODE -ne 0) { throw "Packing the saved review failed with exit $LASTEXITCODE" }
    Copy-Item -LiteralPath $proof -Destination $output
    foreach ($faction in $receipt.factions) {
      $job = "r547-$faction-$date"
      # Staged relay replaces this entire leaf. Keep it stable across retries of the same bench.
      $leaf = "$faction-$attempt"
      Rename-Item -LiteralPath (Join-Path $output $faction) -NewName $leaf
      $folder = Join-Path $output $leaf
      Copy-Item -LiteralPath $proof -Destination $folder
      Invoke-Checked powershell.exe @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File',
        (Join-Path $Tools 'pc\relay_push.ps1'), $job, $folder, 'staged') | Tee-Object -Variable log
      if (($log -join "`n") -cnotmatch "(?m)^RELAY2 OK pc-out-$job ([0-9a-f]{40}) [1-9][0-9]*$") {
        throw "No verified staged relay for $job"
      }
      $line = "R547 RELAY $faction $($Matches[1]) $leaf"
      [IO.File]::AppendAllText((Join-Path $output 'relays.txt'), $line + [Environment]::NewLine)
      Write-Host $line
    }
    $null = Complete-EphemeralDir -Path $output -ExitCode 0
    $null = Complete-EphemeralDir -Path $bench -ExitCode 0
    Write-Host 'PASS Colab review bench'
  } catch {
    if ($output) { Close-FailedReview $output }
    if ($claim -or -not $Retry) { Close-FailedReview $bench }
    throw
  } finally {
    if ($claim) { $claim.Dispose() }
  }
}

function Invoke-ColabReview {
  $pc = Join-Path $env:USERPROFILE 'Downloads\voidsworn_test'
  $version = [IO.File]::ReadAllText((Join-Path $pc 'tools_live\current.txt')).Trim()
  if ($version -cnotmatch '\A[0-9a-f]{12}\z') { throw 'tools_live/current.txt does not name a main tools version' }
  $tools = Join-Path $pc "tools_live\$version"
  $python = Join-Path $env:LOCALAPPDATA 'Programs\Python\Python312\python.exe'
  if (-not (Test-Path -LiteralPath $python -PathType Leaf)) { throw 'Python 3.12 is missing. Use the Windows Colab checker setup.' }
  . (Join-Path $tools 'pc\ephemeral.ps1')
  if ($Resume) {
    Publish-Review $Resume $pc $tools $python -Retry
  } else {
    Invoke-ReviewCapture $pc $tools $version $python
    Publish-Review $env:LB_HOME $pc $tools $python
  }
}

if ($MyInvocation.InvocationName -ne '.') {
  try {
    if ($PSBoundParameters.ContainsKey('RuntimePin') -and $RuntimePin -cnotmatch '\A[0-9a-f]{40}\z') {
      throw 'RuntimePin must be a full 40-character lowercase hex commit'
    }
    if (($Resume -or $BenchCheckout) -and ($RuntimePin -or $RebuildStationDebris)) {
      throw 'RuntimePin and RebuildStationDebris apply only to a new capture'
    }
    if ($RebuildStationDebris -and (!$Selection -or $Selection.Trim() -cne 'station')) {
      throw 'RebuildStationDebris requires -Selection station'
    }
    if ($BenchCheckout) { Copy-BenchManifest $BenchCheckout } else { Invoke-ColabReview }
    exit 0
  } catch {
    [Console]::Error.WriteLine("Colab review bench failed: $($_.Exception.Message)")
    # 126 is a GPU or disk admission hold from look_bench (issue 3921): the queue records it as gpu_wait_timeout
    # and retries it, where a plain exit 1 would read as job_error.
    if ($_.Exception.Data['failure_kind'] -eq 'mirror_lock_timeout') { exit 128 }
    if ($_.Exception.Data['ExitCode'] -in @(126, 128, 129)) { exit $_.Exception.Data['ExitCode'] }
    exit 1
  }
}
