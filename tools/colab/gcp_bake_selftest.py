"""Offline self-test of the R604 bake farm. Stand-ins replace every outside program, so no cloud is reached and nothing costs money."""
import concurrent.futures, re, tempfile, unittest.mock
import gcp_bake_launch as farm
from gcp_bake_launch import Path, datetime, json, os, runner, sqlite3, subprocess, timedelta, timezone

said, calls, real, mock, raises, here = [], [], subprocess.run, unittest.mock, unittest.TestCase().assertRaisesRegex, Path(__file__).resolve().parent
answers = {"status": "", "rev-parse": "a" * 40, "--is-ancestor": 0, "show": "", "list": "[]", "cat": "", "rsync": 0, "create": 0, "judge": []}
farm.print, farm.stale_bakes.judge = lambda *words, sep=" ": said.append(sep.join(map(str, words))), lambda *_: (answers["judge"].pop(), {})
digest = (runner.ROOT / ".github/actions/setup-blender/action.yml").read_text().split("printf '%s  %s\\n' ")[1][:64]
script = (here / "gcp_startup.sh").read_bytes().decode()
VM = r"""for name in cd git tar apt-get sleep; do eval "$name() { :; }"; done; sha256sum() { grep -q "^$DIGEST "; }; curl() { case "$*" in */ships) echo old.new;; *) echo vs-bake-1;; esac; }
gcloud() { echo "$*" >> calls; case "$*" in *"/out $OUT") ship old "$SAVED";; *DONE) echo DONE $(cat $3; ls $OUT) >> calls;; esac; }
ship() { s=$OUT/.$1; mkdir -p $s; for n in bake render render_concept render_far; do echo 'Cycles device: OPTIX (L4)' > $s/log_$n.txt; done; touch $s/S.glb; eval "$2"; mv $s $OUT/$1; }
program() { case "$*" in *surface_gate*) echo {}; [ ! -e $OUT/new/bad ];; *runner.py*) [ -d $OUT/old ] || { echo rebaked >> calls; command sleep .5; ship old ""; }
  ship new "$FRESH"; case "$FRESH" in *log*) for n in {1..50}; do ! grep -q ^DONE calls || return 0; command sleep .1; done; echo late >> calls;; esac;; esac; }
""" + re.sub(r"/\S*/(blender|python3?(\.11)?)(?=[\s;])", "program", script).replace("/content", "content").replace("/var/log/", "")

def bake(saved, fresh, *want):  # the real VM script, start to end. An earlier VM saved the ship "old", and this one bakes "new"
    home, bash = Path(tempfile.mkdtemp(dir=tmp)), Path(os.environ["ProgramFiles"], "Git/bin/bash.exe") if os.name == "nt" else "bash"
    ran = real([bash], input=VM.encode(), cwd=home, capture_output=True, timeout=60, env=dict(os.environ, SAVED=saved, FRESH=fresh, DIGEST=digest if want or fresh else "wrong"))
    did = re.findall("^(?:rebaked|late|DONE .*|compute .*)", (home / "calls").read_text(), re.M)
    assert did == [*want, "compute instances delete vs-bake-1 --zone=vs-bake-1 --quiet"], (saved, fresh, did, ran)

def setup(left, *marks):  # the real setup file, with a gcloud that keeps one file per sign-in. Each mark is one thing that goes wrong
    state = Path(tempfile.mkdtemp(dir=tmp), ".config/voidsworn")
    [os.makedirs(state / mark) for mark in ("gcloud", *marks)]
    (made := state / "gcp_bake_config.json").write_text("{}")  # left by an earlier good run
    env = dict(os.environ, USERPROFILE=str(state.parents[1]), APPDATA=str(tmp), PATH=f"{tmp};{os.environ['PATH']}")
    ran = real(["cmd", "/c", here / "GCP_SETUP.bat"], input="\nno\n\n" if "mixed" in marks else "\nyes\n\n", text=True, capture_output=True, env=env)
    found = sorted(os.listdir(state / "gcloud")), ran.returncode, made.exists() and runner.read(made).keys()
    assert found == (left, bool(marks), not marks and farm.DRAFT.keys()), (marks, found, ran)

def stub(command, **options):
    assert command[0] in ("git", "STUB") or "--verify" in command, f"A real program would have started: {command}"
    if {"create", "delete"} & set(command) or "/inputs" in str(command):  # costs money or ends a VM: locked, booked, on our own sign-in
        raises(sqlite3.Error, "locked", farm.main, ["--pilot" if "delete" in command else "--sweep"])
        assert options["env"]["CLOUDSDK_CONFIG"] == str(farm.STATE / "gcloud") and ("delete" in command or runner.read(farm.LEDGER)[-1]["usd"] == 1.65), command
    calls.append(" ".join(command))
    answer = next((answers[word] for word in command if word in answers), "")
    return subprocess.CompletedProcess(command, answer if answer == 1 else 0, str(answer))

def runs(*args, refused="", **now):
    calls.clear()
    with mock.patch.dict(answers, now), mock.patch("sys.stderr"):
        raises((ValueError, OSError, SystemExit), refused, farm.main, args) if refused else farm.main(args)
    assert not refused or "create" in now or " create " not in str(calls), calls
    return str(calls)

with tempfile.TemporaryDirectory() as folder, concurrent.futures.ThreadPoolExecutor(6) as pool:
    subprocess.run, tmp, today = stub, Path(folder), datetime.now(timezone.utc)
    cuda, lost = "echo 'Cycles device: CUDA (L4)' >> $s/log_render.txt", "rm $s/log_render_far.txt"  # cuda: half way through a step
    jobs = [pool.submit(bake, *case) for case in (("", "", "DONE PASS new old"), (cuda, "", "rebaked", "DONE PASS new old"), ("", cuda, "DONE FAIL new old"),
                                                  ("", lost, "DONE FAIL new old"), ("", "touch $s/bad", "DONE FAIL new old"), ("", "exit 1"), ("", ""))]  # the runner fails, a wrong digest
    (tmp / "gcloud.cmd").write_text("""@if defined CLOUDSDK_CONFIG (cd /d "%CLOUDSDK_CONFIG%") else cd /d "%APPDATA%"
@if %2==login (echo.>me@owner) else if %2==activate-service-account (echo.>"%3") else if %2==instances if exist ..\\shared echo game-server
@(if %2==list (dir /b) else if %2==get-value (echo me@owner) else if %2==revoke if not exist ..\\stuck if "%3"=="--all" (del /q *) else (del "%3")) & if exist "..\\%2" (exit /b 1) else exit /b 0""")
    (tmp / "other@job").touch()  # a sign-in for other work, in the default folder
    me, robot = "me@owner", "vs-bake-launcher@embers-517219.iam.gserviceaccount.com"
    jobs += [pool.submit(setup, *case) for case in (([robot],), ([], "mixed"), ([], "get-value"), ([], "shared"), ([], "gcp_vs_bake_only.json"),
             ([robot], "revoke"), ([robot], "list"), ([me, robot], "stuck"), ([me, robot], "stuck", "revoke", "list")) if os.name == "nt"]
    farm.STATE, farm.LEDGER, farm.CONFIG, farm.LOCK, farm.BAKES = (tmp / name for name in ("", "ledger", "config", "lock", "bakes"))
    assert "STUB" not in runs("--pilot", "--dry-run") and not farm.LEDGER.exists()
    assert not [must for must in ("model=SPOT", "action=DELETE", "=10800s", "ubuntu-2404-nvidia-580", "job=vs-bake", "ships=voidsworn_S10,") if must not in said[-1]]
    runs("--pilot", refused="GCP_SETUP.bat")
    farm.CONFIG.write_text(json.dumps(dict(farm.DRAFT, gcloud="STUB")))
    runs("--pilot", refused="No such file")  # without a ledger
    for usd, days, refused in ((23.36, 0, "cap"), (-23.36, 0, "cap"), (float("nan"), 0, "cap"), (23.35, 0, ""), (99, 40, "")):
        farm.LEDGER.write_text(json.dumps([dict(usd=usd, month=f"{today - timedelta(days):%Y-%m}", vm="", run="")]))
        assert (" vs-bake-aaaaaaaa-" in runs("--pilot", refused=refused)) != bool(refused), usd  # 1.65 more must fit in the 25
    (done := farm.BAKES / runner.read(farm.LEDGER)[-1]["run"] / "1/DONE").parent.mkdir(parents=True)
    for word, refused in (("PASS\n", ""), ("NOT PASS\n", "did not pass")):  # only the exact word, for --pull and for the next launch
        assert done.write_text(word) and ("--verify" in runs("--pull", done.parts[-3], refused=refused), " create " in runs("--pilot", cat=word)) == (not refused, bool(refused))
    stale = "--ships", (ships := ",".join([*runner.discover()][:7])), "--saved", "run@aaaaaaa=" + ships  # only stale ships go (R584), and no flag turns that off
    for refused, args, now in (("allows 1 to 8", ["--pilot", "--max-vms", "9"], {}), ("has changes", ["--pilot"], {"status": " M file"}), ("not REBAKE", stale[:2], {}),
            ("not merged", ["--pilot", "--pin", "b" * 40], {"--is-ancestor": 1}), ("still running", ["--pilot"], {"list": "[1]"}), ("2", ["--pilot", "--ships="], {}),
            ("2", [*stale, "--allow-fresh"], {}), ("not REBAKE", [*stale, "--force"], {"judge": ["CURRENT"] + ["REBAKE"] * 6}),
            ("not REBAKE", [*stale, "new@bbbbbbb=" + ships], {"judge": ["CURRENT", "REBAKE"]}), ("No run", ["--pull", "mistyped"], {})):
        runs(*args, refused=refused, **now)
    kept, _ = farm.LEDGER.read_text(), farm.LOCK.unlink()
    for empty in ([], ["--ships="], ["--ships= , "]):  # no choice, no launch, even with a stale pilot ship. It stops before the lock and any call
        assert (runs(*empty, "--saved", "run@aaaaaaa=voidsworn_S10", refused="Use --pilot", judge=["REBAKE"]), farm.LEDGER.read_text(), farm.LOCK.exists()) == ("[]", kept, False), empty
    for step, booked in (("rsync", [0, 0]), ("create", [1.65, 0])):  # only a VM never asked for is free
        runs(*stale, refused="was refused", judge=["REBAKE"] * 7, **{step: 1})
        assert [row["usd"] for row in runner.read(farm.LEDGER)[-2:]] == booked, step
    for vm, hours, flags, dies in (((ours := runner.read(farm.LEDGER)[-2]["vm"]), 2.9, [], 0), (ours, 3.1, [], 1), ("vs-bake-lost", 1, [], 1), (ours, 1, ["--force"], 1)):
        found = json.dumps([dict(name=vm, zone="zones/us-central1-b", creationTimestamp=str(today - timedelta(hours=hours)))])
        assert (f" delete {vm} --zone=us-central1-b" in runs("--sweep", *flags, refused="billing: " + vm, list=found)) == dies, (vm, hours, flags)
    assert runs("--sweep") and said[-1] == "PASS 0 vs-bake VMs left" and [job.result() for job in jobs] and (tmp / "other@job").exists()
assert "\r" not in script and "== 'OPTIX' else 1)" in script and '--detach "$PIN"' in script
print("PASS the bake farm's safety gates hold, with no cloud call")
