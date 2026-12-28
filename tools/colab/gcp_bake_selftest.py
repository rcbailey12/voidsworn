"""Offline self-test of the R604 bake farm. git and gcloud are stubs, so no real program starts and nothing costs money."""
import json
from pathlib import Path
import subprocess
import tempfile
from unittest import TestCase, mock

import gcp_bake_launch as farm

said, calls, vm = [], [], json.dumps([dict(name="vs-bake-old", zone="zones/us-central1-b")])
answers = {"status": "", "rev-parse": "a" * 40, "--is-ancestor": 0, "show": "#!/bin/bash", "list": "[]", "create": 0}
farm.print = lambda *words, sep=" ": said.append(sep.join(map(str, words)))

def stub(command, **_):
    assert command[0] in ("git", "STUB"), f"A real program would have started: {command}"
    assert "create" not in command or '"usd": 1.65' in farm.LEDGER.read_text(), "A VM was made before it was booked"
    calls.append(" ".join(command))
    answer = next((answers[word] for word in command if word in answers), "")
    return subprocess.CompletedProcess(command, answer if answer == 1 else 0, str(answer))

def refuses(words, *args, **now):
    calls.clear()
    with mock.patch.dict(answers, now), TestCase().assertRaisesRegex((ValueError, OSError), words):
        farm.main(args)
    assert " create " not in str(calls) or "create" in now, calls

with tempfile.TemporaryDirectory() as folder:
    subprocess.run, tmp, month = stub, Path(folder), farm.time.strftime("%Y-%m", farm.time.gmtime())
    farm.STATE, farm.LEDGER, farm.CONFIG, farm.LOCK = tmp, tmp / "ledger", tmp / "config", tmp / "lock"
    farm.main(["--pilot", "--dry-run"])
    for flag in ("model=SPOT", "action=DELETE", "duration=10800s", "ubuntu-2404-nvidia-580", "job=vs-bake", "ships=voidsworn_S10,"):
        assert flag in said[-1] and "STUB" not in str(calls) and not farm.LEDGER.exists(), flag
    refuses("allows 1 to 8", "--pilot", "--dry-run", "--max-vms", "9")
    refuses("GCP_SETUP.bat", "--pilot")
    farm.CONFIG.write_text(json.dumps(dict(farm.DRAFT, gcloud="STUB")))
    refuses("No such file", "--pilot")  # without a ledger
    # One VM is booked at 1.65 of the 25. A wrong sign or a damaged amount must not open the cap.
    for usd, when, fits in ((23.36, month, 0), (-23.36, month, 0), (float("nan"), month, 0), (23.35, month, 1), (99, "2001-01", 1)):
        farm.LEDGER.write_text(json.dumps([dict(usd=usd, month=when)]))
        farm.main(["--pilot"]) if fits else refuses("monthly cap", "--pilot")
        assert fits == (" create vs-bake-" in calls[-1]) and not farm.LOCK.exists()
    refuses("did not start", "--pilot", create=1)
    assert farm.runner.read(farm.LEDGER)[-1]["usd"] == 0, "A VM that never existed stays booked"
    refuses("has changes", "--pilot", status=" M file")
    refuses("not merged", "--pilot", "--pin", "b" * 40, **{"--is-ancestor": 1})
    refuses("still running", "--pilot", list=vm)
    refuses("1 vs-bake VMs are left", "--sweep", list=vm)
    farm.main(["--sweep"])
    assert " delete vs-bake-old --zone=us-central1-b" in str(calls) and said[-1] == "PASS 0 vs-bake VMs left"

digest = (farm.runner.ROOT / ".github/actions/setup-blender/action.yml").read_text().split("printf '%s  %s\\n' ")[1][:64]
for name, ending, steps in (
        ("gcp_startup.sh", 0, ("pipefail\nfinish() {", 'delete "$NAME" --zone="$ZONE" --quiet', "}\ntrap finish EXIT\n", "meta() {",
                               f'"{digest}  /content/blender.tar.xz" | sha256sum --check', '--detach "$PIN"', "== 'OPTIX' else 1)",
                               "colab_bake_runner.py --pin", 'surface_gate.py --strict "$OUT"/*/*.glb > /content/surface.json')),
        ("GCP_SETUP.bat", 1, ('"$env:USERPROFILE\\.config\\voidsworn")', "\r\ntry {", "auth login", 'keys create "$state\\',
                              "\r\n} finally {", "auth revoke $_", "if (Get-Owner) { throw", "gcp_bake_config.json"))):
    text = Path(__file__).with_name(name).read_bytes().decode()
    places = [text.find(step) for step in steps]
    assert -1 not in places and places == sorted(places), list(zip(places, steps))
    assert text.count("\r\n") == text.count("\n") * ending, f"{name} has the wrong line endings"
print("PASS the bake farm's safety gates hold, with no cloud call")
