"""Offline self-test of the R604 bake farm. git and gcloud are stand-ins, so no cloud is reached and nothing costs money."""
import tempfile
from unittest import TestCase, mock

import gcp_bake_launch as farm
from gcp_bake_launch import Path, datetime, json, os, runner, sqlite3, subprocess, timedelta, timezone

said, calls, real, raises, here = [], [], subprocess.run, TestCase().assertRaisesRegex, Path(__file__).resolve().parent
answers = {"status": "", "rev-parse": "a" * 40, "--is-ancestor": 0, "show": "", "list": "[]", "cat": "", "rsync": 0, "create": 0, "judge": []}
farm.print = lambda *words, sep=" ": said.append(sep.join(map(str, words)))
farm.stale_bakes.judge = lambda *_: (answers["judge"].pop(), {})

def stub(command, **options):
    assert command[0] in ("git", "STUB"), f"A real program would have started: {command}"
    if {"rsync", "create", "delete"} & set(command):  # what costs money or ends a VM: locked, booked, on our own sign-in
        raises(sqlite3.Error, "locked", farm.main, ["--pilot" if "delete" in command else "--sweep"])
        assert "delete" in command or runner.read(farm.LEDGER)[-1]["usd"] == 1.65, f"Not booked yet: {command}"
        assert options["env"]["CLOUDSDK_CONFIG"] == str(farm.STATE / "gcloud"), "It would use the PC's other sign-ins"
    calls.append(" ".join(command))
    answer = next((answers[word] for word in command if word in answers), "")
    return subprocess.CompletedProcess(command, answer if answer == 1 else 0, str(answer))

def runs(*args, refused="", **now):
    calls.clear()
    with mock.patch.dict(answers, now):
        raises((ValueError, OSError), refused, farm.main, args) if refused else farm.main(args)
    assert not refused or "create" in now or " create " not in str(calls), calls
    return str(calls)

with tempfile.TemporaryDirectory() as folder:
    subprocess.run, tmp, now = stub, Path(folder), datetime.now(timezone.utc)
    farm.STATE, farm.LEDGER, farm.CONFIG, farm.LOCK = tmp, tmp / "ledger", tmp / "config", tmp / "lock"
    assert "STUB" not in runs("--pilot", "--dry-run") and not farm.LEDGER.exists()
    for flag in ("model=SPOT", "action=DELETE", "duration=10800s", "ubuntu-2404-nvidia-580", "job=vs-bake", "ships=voidsworn_S10,"):
        assert flag in said[-1], flag
    runs("--pilot", "--dry-run", "--max-vms", "9", refused="allows 1 to 8")
    runs("--pilot", refused="GCP_SETUP.bat")
    farm.CONFIG.write_text(json.dumps(dict(farm.DRAFT, gcloud="STUB")))
    runs("--pilot", refused="No such file")  # without a ledger
    for usd, days, refused in ((23.36, 0, "cap"), (-23.36, 0, "cap"), (float("nan"), 0, "cap"), (23.35, 0, ""), (99, 40, "")):
        farm.LEDGER.write_text(json.dumps([dict(usd=usd, month=f"{now - timedelta(days):%Y-%m}", vm="")]))
        assert (" vs-bake-aaaaaaaa-" in runs("--pilot", refused=refused)) != bool(refused), usd  # 1.65 more must fit in the 25
    runs("--pilot", refused="has changes", status=" M file")
    runs("--pilot", "--pin", "b" * 40, refused="not merged", **{"--is-ancestor": 1})
    stale = "--ships", "voidsworn_S10", "--saved", "run@aaaaaaa=voidsworn_S10"  # only stale ships go (R584)
    runs(*stale, "newer@bbbbbbb=voidsworn_S10", refused="REBAKE", judge=["CURRENT", "REBAKE"])
    runs(*stale[:2], refused="REBAKE")
    assert " create " in runs(*stale, judge=["REBAKE"], cat="FAIL\n") and " create " not in runs("--pilot", cat="PASS\n")
    for step, booked in (("rsync", [0, 0]), ("create", [1.65, 0])):  # only a VM never asked for is free
        runs("--allow-fresh", "--ships", ",".join([*runner.discover()][:7]), refused="was refused", **{step: 1})
        assert [row["usd"] for row in runner.read(farm.LEDGER)[-2:]] == booked, step
    ours = runner.read(farm.LEDGER)[-2]["vm"]
    for vm, hours, flags, dies in ((ours, 2.9, [], 0), (ours, 3.1, [], 1), ("vs-bake-lost", 1, [], 1), (ours, 1, ["--force"], 1)):
        found = json.dumps([dict(name=vm, zone="zones/us-central1-b", creationTimestamp=str(now - timedelta(hours=hours)))])
        runs("--pilot", refused="still running", list=found)
        swept = runs("--sweep", *flags, refused="Still there and billing: " + vm, list=found)
        assert (f" delete {vm} --zone=us-central1-b" in swept) == dies, (vm, hours, flags)
    assert runs("--sweep") and said[-1] == "PASS 0 vs-bake VMs left"
    if os.name == "nt":  # the real setup file, with a gcloud that keeps one file per sign-in
        (tmp / "gcloud.cmd").write_text("""@if not defined CLOUDSDK_CONFIG set CLOUDSDK_CONFIG=%APPDATA%
@md "%CLOUDSDK_CONFIG%" 2>nul & cd /d "%CLOUDSDK_CONFIG%"
@if %2==login (echo.>me@owner) else if %2==activate-service-account (echo.>"%3") else if %2==revoke if not exist ..\\stuck del "%3"
@(if %2==list (dir /b) else if %2==get-value echo me@owner) & exit /b 0""")
        (tmp / "other@job").touch()  # a sign-in for other work, in the default folder
        robot = "vs-bake-launcher@embers-517219.iam.gserviceaccount.com"  # a fails after the sign-in, c cannot sign out
        for home, block, left in (("a", "gcp_vs_bake_only.json", []), ("b", "-", [robot]), ("c", "stuck", ["me@owner", robot])):
            os.makedirs(tmp / home / ".config/voidsworn" / block)
            done = real(["cmd", "/c", here / "GCP_SETUP.bat"], input="\n\n", text=True, capture_output=True, env={
                **os.environ, "USERPROFILE": str(tmp / home), "APPDATA": folder, "PATH": folder + ";" + os.environ["PATH"]})
            assert os.listdir(tmp / home / ".config/voidsworn/gcloud") == left and done.returncode == (home != "b"), done
        assert (tmp / "other@job").exists() and [runner.read(made).keys() for made in tmp.glob("*/.config/voidsworn/gcp_bake_config.json")] == [farm.DRAFT.keys()]

script = (here / "gcp_startup.sh").read_bytes().decode()
digest = (runner.ROOT / ".github/actions/setup-blender/action.yml").read_text().split("printf '%s  %s\\n' ")[1][:64]
places = [script.find(step) for step in (
    "pipefail\nfinish() {", 'delete "$NAME" --zone="$ZONE" --quiet', "}\ntrap finish EXIT\n", "meta() {", f'"{digest}  /content/blender.tar.xz" |',
    " sha256sum --check", '--detach "$PIN"', "== 'OPTIX' else 1)", '--strict "$ship"*.glb > /dev/null || rm -rf "$ship"',
    "colab_bake_runner.py --pin", '--strict "$OUT"/*/*.glb > /content/surface.json')]
assert -1 not in places and places == sorted(places) and "\r" not in script, places
print("PASS the bake farm's safety gates hold, with no cloud call")
