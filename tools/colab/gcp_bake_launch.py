"""Bake ships on Spot L4 VMs that delete themselves, inside the $25 a month of R604. README.md has the commands."""
import argparse
import hashlib
import json
from pathlib import Path
import subprocess
import sys
import time

import colab_bake_runner as runner
from colab_bake_runner import require

STATE = Path.home() / ".config/voidsworn"  # GCP_SETUP.bat keeps the key, config and ledger here, outside the repo
LEDGER, CONFIG, LOCK = STATE / "gcp_spend_ledger.json", STATE / "gcp_bake_config.json", STATE / "gcp_launch.lock"
INPUTS, BAKES = Path.home() / "Downloads/voidsworn_inputs", Path.home() / "Downloads/voidsworn_test/gcp_bakes"
CAP, MAX_VMS, HOURS, RATE = 25, 8, 3, .55  # $ per VM hour, Dec 28 2026: .51 Spot g2-standard-8, .04 disk and storage
DRAFT = dict(gcloud="gcloud", project="embers-517219", bucket="gs://embers-517219-vs-bakes", launcher="", vm="VM_ACCOUNT")

def gcloud(cfg, *args, check=True):  # every cloud call, as the launcher account. None means refused
    done = subprocess.run([cfg["gcloud"], *args, "--quiet", "--project=" + cfg["project"],
                           "--account=" + cfg["launcher"]], stdout=subprocess.PIPE, text=True)
    require(done.returncode == 0 or not check, f"gcloud {' '.join(args[:3])} was refused. Its message is above")
    return done.stdout if done.returncode == 0 else None

def running(cfg):
    found = json.loads(gcloud(cfg, "compute", "instances", "list", "--filter=labels.job=vs-bake", "--format=json"))
    return {vm["name"]: vm["zone"].rsplit("/", 1)[-1] for vm in found}

def sweep(cfg):
    for name, zone in running(cfg).items():
        gcloud(cfg, "compute", "instances", "delete", name, "--zone=" + zone, check=False)
    left = running(cfg)
    require(not left, f"{len(left)} vs-bake VMs are left and still bill: {', '.join(left)}")
    print("PASS 0 vs-bake VMs left")

def merged_pin(asked):  # the commit every VM checks out, so a paid machine runs reviewed code only
    require(asked or not runner.git("status", "--porcelain"), "This checkout has changes. Clean it or pass --pin")
    pin = runner.git("rev-parse", "--verify", (asked or "HEAD") + "^{commit}")
    merged = subprocess.run(["git", "merge-base", "--is-ancestor", pin, "origin/main"], cwd=runner.ROOT)
    require(merged.returncode == 0, f"{pin} is not merged into origin/main. If it should be, run git fetch origin main")
    return pin

def create(cfg, row, zone):  # gcloud splits --metadata on commas, so dots join the ships
    return ["compute", "instances", "create", row["vm"], "--zone=" + zone, "--machine-type=g2-standard-8",
            "--provisioning-model=SPOT", "--instance-termination-action=DELETE", f"--max-run-duration={HOURS * 3600}s",
            "--maintenance-policy=TERMINATE", "--image-family=common-cu129-ubuntu-2404-nvidia-580",
            "--image-project=deeplearning-platform-release", "--boot-disk-size=150GB", "--boot-disk-type=pd-balanced",
            "--labels=job=vs-bake", "--service-account=" + cfg["vm"], "--scopes=cloud-platform", "--metadata="
            f"run={row['run']},part={row['part']},pin={row['pin']},ships={'.'.join(row['ships'])},bucket={cfg['bucket']}",
            f"--metadata-from-file=startup-script={STATE / 'gcp_startup.sh'}"]

def launch(args, cfg):
    require(1 <= args.max_vms <= MAX_VMS, f"--max-vms {args.max_vms} is refused. R604 allows 1 to {MAX_VMS}")
    pin, month = merged_pin(args.pin), time.strftime("%Y-%m", time.gmtime())
    require(args.pilot or args.ships, "Use --pilot, or --ships with the list that stale_bakes.py marks REBAKE (R584)")
    ships = list(runner.select("all", args.ships or "voidsworn_S10"))
    vms = min(args.max_vms, -(-len(ships) // 6))  # six ships take about 2 of the 3 hours
    run = f"{pin[:8]}-{hashlib.sha256(repr((ships, vms)).encode()).hexdigest()[:6]}"
    rows = [dict(run=run, part=n + 1, vm=f"vs-bake-{run}-{n + 1}", ships=ships[n::vms], pin=pin, month=month,
                 usd=HOURS * RATE) for n in range(vms)]
    if not args.dry_run:
        require(not running(cfg), "Bake VMs are still running. Wait for them, or use --sweep to delete them")
        saved = gcloud(cfg, "storage", "ls", f"{cfg['bucket']}/{run}/*/DONE", check=False) or ""
        rows = [row for row in rows if f"/{run}/{row['part']}/DONE" not in saved]  # same pin and ships, same run: skip what finished
    ledger = [] if args.dry_run and not LEDGER.exists() else runner.read(LEDGER)  # no ledger, no launch
    spent, worst = sum(abs(row["usd"]) for row in ledger if row["month"] == month), len(rows) * HOURS * RATE
    likely = sum(len(row["ships"]) * 20 + 8 for row in rows) / 60 * RATE  # 20 minutes a ship and 8 to start, on L4
    print(f"Run {run} at {pin}", *(f"  {row['vm']}: {', '.join(row['ships'])}" for row in rows), sep="\n")
    print(f"{len(rows)} VMs, about ${likely:.2f}, at worst ${worst:.2f}. Booked this month: ${spent:.2f} of ${CAP}")
    require(spent + worst <= CAP, f"${spent + worst:.2f} would pass the ${CAP} monthly cap of R604")
    if args.dry_run:
        return print(*("gcloud " + subprocess.list2cmdline(create(cfg, row, args.zone)) for row in rows), sep="\n")
    (STATE / "gcp_startup.sh").write_bytes(runner.git("show", pin + ":tools/colab/gcp_startup.sh").encode() + b"\n")
    gcloud(cfg, "storage", "rsync", "-r", str(INPUTS), f"{cfg['bucket']}/{run}/inputs")
    runner.atomic_json(LEDGER, ledger + rows)  # each VM at its full 3 hours, before the first one exists
    for row in rows:
        if gcloud(cfg, *create(cfg, row, args.zone), check=False) is None and row["vm"] not in running(cfg):
            row["usd"] = 0  # Google had no free GPU, so this VM never existed
    runner.atomic_json(LEDGER, ledger + rows)
    require(all(row["usd"] for row in rows), "Some VMs did not start. Launch the same ships again when the rest are gone")
    print(f"Started. When the VMs are gone, use --pull {run} and then --sweep")

def pull(cfg, run):
    rows = {row["part"]: row for row in runner.read(LEDGER) if row["run"] == run}
    require(rows, f"No run {run} in {LEDGER}")
    for part, row in rows.items():
        folder = BAKES / run / str(part)
        folder.mkdir(parents=True, exist_ok=True)
        gcloud(cfg, "storage", "rsync", "-r", f"{cfg['bucket']}/{run}/{part}", str(folder))
        require((folder / "DONE").is_file(), f"VM {part} did not finish. Read its log in {folder}, then launch again")
        subprocess.run([sys.executable, "-B", runner.__file__, "--verify", "--strict", "--pin", row["pin"], "--ships",
                        ",".join(row["ships"]), "--out-dir", str(folder / "out")], check=True)
    misses = [part for part in rows if (BAKES / run / str(part) / "DONE").read_text().strip() != "PASS"]
    require(not misses, f"Files are whole, but surface_gate.py --strict found misses in {BAKES / run}, VMs {misses}")
    print("PASS", run, "is in", BAKES / run)

def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    mode, pick = parser.add_mutually_exclusive_group(), parser.add_mutually_exclusive_group()
    mode.add_argument("--dry-run", action="store_true", help="print the plan and commands, with no cloud call")
    mode.add_argument("--sweep", action="store_true", help="delete every vs-bake VM and prove that 0 are left")
    mode.add_argument("--pull", metavar="RUN", help="download a run and verify it, from a checkout of its pin")
    pick.add_argument("--pilot", action="store_true", help="voidsworn_S10 on one VM")
    pick.add_argument("--ships", help="comma-separated ships that stale_bakes.py marks REBAKE")
    parser.add_argument("--max-vms", type=int, default=MAX_VMS)
    parser.add_argument("--zone", choices=[f"us-central1-{letter}" for letter in "abc"], default="us-central1-a")
    parser.add_argument("--pin", help="a commit on main. Without it, a clean and merged HEAD")
    args = parser.parse_args(argv)
    if args.dry_run:
        return launch(args, DRAFT)
    require(CONFIG.is_file(), "Ryan has not run tools/colab/GCP_SETUP.bat on this PC yet")
    if args.sweep or args.pull:
        return sweep(runner.read(CONFIG)) if args.sweep else pull(runner.read(CONFIG), args.pull)
    LOCK.touch(exist_ok=False)  # two launches at once could both fit under the cap
    try:
        launch(args, runner.read(CONFIG))
    finally:
        LOCK.unlink()

if __name__ == "__main__":
    try:
        main()
    except (*runner.ERRORS, subprocess.CalledProcessError) as exc:
        sys.exit(f"FAIL {exc}")
