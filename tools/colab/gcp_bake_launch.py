"""Bake ships on Spot L4 VMs that delete themselves, inside the $25 a month of R604. README.md has the commands."""
import argparse, hashlib, json, os, sqlite3, subprocess, sys
from contextlib import closing
from datetime import datetime, timedelta, timezone
from pathlib import Path

import colab_bake_runner as runner
from colab_bake_runner import require
import stale_bakes

STATE = Path.home() / ".config/voidsworn"  # GCP_SETUP.bat keeps the key, config and ledger here, outside the repo
LEDGER, CONFIG, LOCK = STATE / "gcp_spend_ledger.json", STATE / "gcp_bake_config.json", STATE / "gcp_launch.lock"
INPUTS, BAKES = Path.home() / "Downloads/voidsworn_inputs", Path.home() / "Downloads/voidsworn_test/gcp_bakes"
CAP, MAX_VMS, HOURS, RATE = 25, 8, 3, .55  # $ per VM hour, Dec 28 2026: .51 Spot g2-standard-8, .04 disk and storage
DRAFT = dict(gcloud="gcloud", project="embers-517219", bucket="gs://embers-517219-vs-bakes", launcher="", vm="VM_ACCOUNT")
VMS = "compute", "instances", "list", "--filter=labels.job=vs-bake", "--format=json"

def gcloud(cfg, *args, check=True):  # as the launcher account, never the PC's other sign-ins. None means refused
    command = [cfg["gcloud"], *args, "--quiet", "--project=" + cfg["project"], "--account=" + cfg["launcher"]]
    done = subprocess.run(command, stdout=subprocess.PIPE, text=True, env={**os.environ, "CLOUDSDK_CONFIG": str(STATE / "gcloud")})
    require(done.returncode == 0 or not check, f"gcloud {' '.join(args[:3])} was refused. Its message is above")
    return done.stdout if done.returncode == 0 else None

def sweep(cfg, force):  # only VMs past their 3 hours, or that no launch booked. A bake at work needs --force
    booked, now = () if force else {row["vm"] for row in runner.read(LEDGER)}, datetime.now(timezone.utc)
    for vm in json.loads(gcloud(cfg, *VMS)):
        if vm["name"] not in booked or now - datetime.fromisoformat(vm["creationTimestamp"]) > timedelta(hours=HOURS):
            gcloud(cfg, "compute", "instances", "delete", vm["name"], "--zone=" + vm["zone"].split("/")[-1], check=False)
    left = ", ".join(vm["name"] for vm in json.loads(gcloud(cfg, *VMS)))
    require(not left, f"Still there and billing: {left}. A VM under 3 hours old may be baking. --force deletes it too")
    print("PASS 0 vs-bake VMs left")

def create(cfg, row, zone):  # gcloud splits --metadata on commas, so dots join the ships
    data = f"run={row['run']},part={row['part']},pin={row['pin']},ships={'.'.join(row['ships'])},bucket={cfg['bucket']}"
    return [*f"compute instances create {row['vm']} --zone={zone} --service-account={cfg['vm']} --metadata={data} --machine-type=g2-standard-8 "
            f"--provisioning-model=SPOT --maintenance-policy=TERMINATE --max-run-duration={HOURS * 3600}s --instance-termination-action=DELETE "
            "--image-family=common-cu129-ubuntu-2404-nvidia-580 --image-project=deeplearning-platform-release --boot-disk-size=150GB --boot-disk-type=pd-balanced "
            "--labels=job=vs-bake --scopes=cloud-platform".split(), f"--metadata-from-file=startup-script={STATE / 'gcp_startup.sh'}"]

def launch(args, cfg):
    require(1 <= args.max_vms <= MAX_VMS, f"--max-vms {args.max_vms} is refused. R604 allows 1 to {MAX_VMS}")
    require(args.pin or not runner.git("status", "--porcelain"), "This checkout has changes. Clean it or pass --pin")
    pin = runner.git("rev-parse", "--verify", (args.pin or "HEAD") + "^{commit}")  # every VM checks out this commit
    merged = subprocess.run(["git", "merge-base", "--is-ancestor", pin, "origin/main"], cwd=runner.ROOT)
    require(merged.returncode == 0, f"{pin} is not merged into origin/main. If it should be, run git fetch origin main")
    ships = list(runner.select("all", "voidsworn_S10" if args.pilot else args.ships))
    for ship in ships:
        why = stale_bakes.do_not_bake_reason(ship, pin)
        require(not why, f"{ship} is DO_NOT_BAKE ({why}). Locked anchors cannot be bulk-baked")
    for ship in () if args.pilot else ships:  # every saved bake of it must be stale. Only the one-ship pilot goes unchecked
        found = {stale_bakes.judge(ship, old, pin)[0] for _, old, done in map(stale_bakes.parse_run, args.saved) if ship in done}
        require(found == {"REBAKE"}, f"{ship} is not REBAKE in stale_bakes.py (R604). --saved gives {found or 'no bake of it'}. Only --pilot goes without")
    month, asked, vms = f"{datetime.now(timezone.utc):%Y-%m}", 0, min(args.max_vms, -(-len(ships) // 6))  # six ships take about 2 hours
    run = f"{pin[:8]}-{hashlib.sha256(repr((ships, vms)).encode()).hexdigest()[:6]}"
    rows = [dict(run=run, part=n + 1, vm=f"vs-bake-{run}-{n + 1}", ships=ships[n::vms], pin=pin, month=month, usd=round(HOURS * RATE, 2)) for n in range(vms)]
    if not args.dry_run:
        require(not json.loads(gcloud(cfg, *VMS)), "Bake VMs are still running. Wait for them, then use --sweep")
        rows = [row for row in rows if "PASS" != (  # same pin and ships, same run: skip only what passed
            gcloud(cfg, "storage", "cat", f"{cfg['bucket']}/{run}/{row['part']}/DONE", check=False) or "").strip()]
    ledger = [] if args.dry_run and not LEDGER.exists() else runner.read(LEDGER)  # no ledger, no launch
    spent, worst = sum(abs(row["usd"]) for row in ledger if row["month"] == month), sum(row["usd"] for row in rows)
    likely = sum(len(row["ships"]) * 20 + 8 for row in rows) / 60 * RATE  # 20 minutes a ship and 8 to start, on L4
    print(f"Run {run} at {pin}", *(f"  {row['vm']}: {', '.join(row['ships'])}" for row in rows),
          f"{len(rows)} VMs, about ${likely:.2f}, at worst ${worst:.2f}. Booked this month: ${spent:.2f} of ${CAP}", sep="\n")
    require(spent + worst <= CAP, f"${spent + worst:.2f} would pass the ${CAP} monthly cap of R604")
    if args.dry_run:
        return print(*("gcloud " + subprocess.list2cmdline(create(cfg, row, args.zone)) for row in rows), sep="\n")
    (STATE / "gcp_startup.sh").write_bytes(runner.git("show", pin + ":tools/colab/gcp_startup.sh").encode() + b"\n")
    runner.atomic_json(LEDGER, ledger + rows)  # each VM at its full 3 hours, before anything that costs money
    try:
        gcloud(cfg, "storage", "rsync", "-r", str(INPUTS), f"{cfg['bucket']}/{run}/inputs")
        for asked, row in enumerate(rows, 1):
            gcloud(cfg, *create(cfg, row, args.zone))
    finally:  # a refusal is no proof that the VM never ran, so it stays booked. Only VMs never asked for are free
        runner.atomic_json(LEDGER, ledger + rows[:asked] + [dict(row, usd=0) for row in rows[asked:]])
    print(f"Started. When the VMs are gone, use --pull {run} and then --sweep")

def pull(cfg, run):
    rows = {row["part"]: row for row in runner.read(LEDGER) if row["run"] == run}
    require(rows, f"No run {run} in {LEDGER}")
    for part, row in list(rows.items()):
        (folder := BAKES / run / str(part)).mkdir(parents=True, exist_ok=True)
        gcloud(cfg, "storage", "rsync", "-r", f"{cfg['bucket']}/{run}/{part}", str(folder))
        if (folder / "DONE").is_file() and (folder / "DONE").read_text().strip() == "PASS":
            subprocess.run([sys.executable, "-B", runner.__file__, "--verify", "--strict", "--pin", row["pin"], "--ships",
                            ",".join(rows.pop(part)["ships"]), "--out-dir", str(folder / "out")], check=True)
    require(not rows, f"VMs {[*rows]} did not pass. vs-bake.log and surface.json in {BAKES / run} say why")
    print("PASS", run, "is in", BAKES / run)

def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    mode, pick = parser.add_mutually_exclusive_group(), parser.add_mutually_exclusive_group()
    mode.add_argument("--dry-run", action="store_true", help="print the plan and commands, with no cloud call")
    mode.add_argument("--sweep", action="store_true", help="delete leftover vs-bake VMs and prove that 0 are left")
    mode.add_argument("--pull", metavar="RUN", help="download a run and verify it, from a checkout of its pin")
    pick.add_argument("--pilot", action="store_true", help="voidsworn_S10 on one VM")
    pick.add_argument("--ships", help="comma-separated ships that stale_bakes.py marks REBAKE. Needs --saved")
    parser.add_argument("--saved", nargs="+", default=[], help="the ships' saved bakes, as stale_bakes.py takes them")
    parser.add_argument("--force", action="store_true", help="with --sweep: also delete VMs that are still baking")
    parser.add_argument("--max-vms", type=int, default=MAX_VMS)
    parser.add_argument("--zone", choices=[f"us-central1-{letter}" for letter in "abc"], default="us-central1-a")
    parser.add_argument("--pin", help="a commit on main. Without it, a clean and merged HEAD")
    args = parser.parse_args(argv)
    require(args.sweep or args.pull or args.pilot or (args.ships or "").replace(",", " ").split(), "Use --pilot, or --ships with at least one ship")
    require(args.dry_run or CONFIG.is_file(), "Ryan has not run tools/colab/GCP_SETUP.bat on this PC yet")
    if args.dry_run or args.pull:
        return launch(args, DRAFT) if args.dry_run else pull(runner.read(CONFIG), args.pull)
    with closing(sqlite3.connect(LOCK, timeout=0)) as lock:  # one launch or sweep at a time. A crash frees it too
        lock.execute("BEGIN EXCLUSIVE")
        sweep(runner.read(CONFIG), args.force) if args.sweep else launch(args, runner.read(CONFIG))

if __name__ == "__main__":
    try:
        main()
    except (*runner.ERRORS, subprocess.CalledProcessError, sqlite3.Error) as exc:
        sys.exit(f"FAIL {exc}")
