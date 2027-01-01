"""stale_bakes.py on a small fixture repo: which changes make a saved bake stale. CPU only, no Blender."""
import hashlib
import json
import os
from pathlib import Path
import struct
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch

sys.dont_write_bytecode = True
HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))

FILES = {
    "tools/recipe/ships/voidsworn_S1.json": json.dumps(dict(
        ship="voidsworn_S1", faction="voidsworn", game_code="V1_23", sheet="voidsworn_S1", cell="S1",
        concept="contrib/c/voidsworn_S1.jpg", concept_alpha="contrib/c/voidsworn_S1_alpha.png",
        concept_camera="docs/ships/voidsworn_S1_camera.json",
        hull="sheet_hull", bake="stack")),
    "docs/ships/voidsworn_S1_camera.json": "{\"yaw\": 10}\n",
    "tools/blender/r209/render.py": "import battle_view\n",
    "tools/blender/build_sheets/battle_view.py": "LIFT = 1\n",
    "tools/blender/build_sheets/ships/voidsworn_S1.py": "KIT = 'voidsworn'\nLENGTH = 10\n",
    "tools/blender/build_sheets/ships/voidsworn_S1_inv.py": "ROOMS = []\n",
    "tools/blender/build_sheets/kit.py": (
        "import importlib.util, os, interior_kit\n"
        "def _load_kit(name):\n    return os.path.join('kits', name, 'parts.py')\n"
        "HP = _load_kit('voidsworn')\n"
        "def plates(kit_name):\n    if kit_name == 'chorus':\n        return 1\n"),
    "contrib/c/voidsworn_S1.jpg": "jpg",
    "contrib/c/voidsworn_S1_alpha.png": "png",
    "tools/blender/kits/voidsworn/stack.py": "import paint_stack\n",
    "tools/blender/kits/voidsworn/parts.py": "A = 1\n",
    "tools/blender/kits/voidsworn/identity_selftest.py": "import check_only\n",
    "tools/blender/kits/chorus/parts.py": "A = 1\n",
    "tools/blender/kits/shared/paint_stack.py": "import json\nX = 1\n",
    "tools/blender/kits/shared/helper_for_tests.py": "import check_export\n",
    "tools/blender/r209/sheet_hull.py": (
        "import kit, board_size, os\n"
        "def build(code):\n    if code.startswith('ithar_'):\n"
        "        return os.path.join('..', 'kits', 'ithar', 'hull.py')\n"),
    # issue 3935: the Glasswright kit loads only under sheet_hull's ithar_ guard; hull.py spells its stack out
    "tools/blender/kits/ithar/hull.py": "import os\nS = os.path.join(os.path.dirname(__file__), 'stack.py')\n",
    "tools/blender/kits/ithar/stack.py": "GLASS = 1\n",
    "tools/blender/build_sheets/interior_kit.py": (
        "import os\n"
        "class Dresser:\n"
        "    def __init__(self, faction):\n"
        "        self.glass = faction == 'ithar'\n"
        "        if self.glass:\n"
        "            _gw_zones()\n"
        "            self.gallery = _glass_module('rooms').optical_gallery\n"
        "def _glass_module(name):\n"
        "    return os.path.join('..', 'kits', 'ithar', name + '.py')\n"
        "def _gw_zones():\n"
        "    return _glass_module('hull')\n"
        "def dress(fac):\n"
        "    return os.path.join('..', 'kits', fac, 'rooms.py')\n"),
    "tools/blender/kits/ithar/rooms.py": "GALLERY = 1\n",
    "tools/recipe/ships/deathless_E11.json": json.dumps(dict(
        ship="deathless_E11", faction="deathless", game_code="E11_23", sheet="deathless_E11", cell="E11",
        hull="sheet_hull", bake="stack")),
    "tools/blender/build_sheets/ships/deathless_E11.py": "KIT = 'deathless'\nimport kit\n",
    "tools/blender/build_sheets/ships/deathless_E11_inv.py": "ROOMS = []\n",
    "tools/recipe/ships/ithar_G1.json": json.dumps(dict(
        ship="ithar_G1", faction="ithar", game_code="I1_23", sheet="ithar_G1", cell="G1",
        hull="sheet_hull", bake="stack")),
    "tools/blender/build_sheets/ships/ithar_G1.py": "KIT = 'ithar'\nLENGTH = 10\n",
    "tools/blender/build_sheets/ships/ithar_G1_inv.py": "ROOMS = []\n",
    "tools/blender/build_sheets/board_size.py": (
        "def two_hex(c):\n    return _const('godot/rules/rules.gd', 'TWO_HEX_CLS')\n"
        "def _const(path, name):\n    return path, name\n"),
    "tools/blender/r209/bake_sheet.py": "import sheet_hull, paint_stack\n",
    "tools/recipe/export7.py": "import gamedata\n",
    "tools/recipe/gamedata.py": "T = 1\n",
    "tools/recipe/check_export.py": "import check_only\n",
    "tools/recipe/check_only.py": "LIMIT = 1\n",
    "tools/recipe/README.md": "notes\n",
    "godot/rules/rules.gd": "const TWO_HEX_CLS = [\"Dreadnought\"]\nconst SPEED = 3\n",
}


def glb(path, payload, generator="Blender 4.5.4"):
    doc = json.dumps({"asset": {"version": "2.0", "generator": generator}, "meshes": [{"name": "m"}]}).encode()
    doc += b" " * (-len(doc) % 4)
    binary = struct.pack("<I4s", len(payload), b"BIN\0") + payload
    path.write_bytes(struct.pack("<4sIII4s", b"glTF", 2, 20 + len(doc) + len(binary), len(doc), b"JSON") + doc + binary)


class StaleBakes(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.tmp = tempfile.TemporaryDirectory()
        cls.repo = Path(cls.tmp.name) / "repo"
        cls.repo.mkdir()
        os.environ["VOIDSWORN_REPO"] = str(cls.repo)
        cls.git("init", "-q")
        cls.git("config", "user.email", "t@example.invalid")
        cls.git("config", "user.name", "t")
        for rel, text in FILES.items():
            p = cls.repo / rel
            p.parent.mkdir(parents=True, exist_ok=True)
            p.write_text(text, encoding="utf-8", newline="\n")
        # each pin is judged with its own runner, so the fixture carries the real one
        runner = cls.repo / "tools/colab/colab_bake_runner.py"
        runner.parent.mkdir(parents=True)
        runner.write_bytes((HERE / "colab_bake_runner.py").read_bytes())
        cls.base = cls.commit("base")

    @classmethod
    def tearDownClass(cls):
        cls.tmp.cleanup()

    @classmethod
    def git(cls, *args):
        return subprocess.run(["git", "-C", str(cls.repo), *args], check=True, capture_output=True,
                              text=True).stdout.strip()

    @classmethod
    def commit(cls, message):
        cls.git("add", "-A")
        cls.git("commit", "-q", "--allow-empty", "-m", message)
        return cls.git("rev-parse", "HEAD")

    def change(self, edits):
        """Commit edits on a branch from base, return the new sha, and reset to base afterwards."""
        self.git("checkout", "-q", "--detach", self.base)
        for rel, content in edits.items():
            p = self.repo / rel
            p.parent.mkdir(parents=True, exist_ok=True)
            if isinstance(content, (bytes, bytearray)):
                p.write_bytes(bytes(content))
            else:
                p.write_text(content, encoding="utf-8", newline="\n")
        sha = self.commit("change")
        self.git("checkout", "-q", "--detach", self.base)
        return sha

    def run_tool(self, *args):
        env = {**os.environ, "VOIDSWORN_REPO": str(self.repo)}
        done = subprocess.run([sys.executable, "-B", str(HERE / "stale_bakes.py"), *args], env=env,
                              capture_output=True, text=True)
        self.assertEqual(done.returncode, 0, done.stderr)
        return done.stdout

    def status(self, edits):
        target = self.change(edits)
        out = self.run_tool("--pin", target, f"run@{self.base}=voidsworn_S1")
        row = next(line for line in out.splitlines() if line.startswith("| run | voidsworn_S1 |"))
        return row.split(" | ")[3], row

    def shared_statuses(self, old, new):
        ships = ("voidsworn_S1", "deathless_E11", "ithar_G1")
        out = self.run_tool("--pin", new, f"saved@{old}=" + ",".join(ships))
        rows = {ln.split(" | ")[1]: ln.split(" | ") for ln in out.splitlines() if ln.startswith("| saved | ")}
        self.assertEqual(set(rows), set(ships), out)
        return rows

    def test_unreferenced_shared_kit_add_and_edit_stay_current(self):
        path = "tools/blender/kits/shared/trim_mask.py"
        added = self.change({path: "MASK = 1\n"})
        edited = self.change({path: "MASK = 2\n"})
        for old, new in ((self.base, added), (added, edited)):
            for row in self.shared_statuses(old, new).values():
                self.assertEqual(row[3], "CURRENT", row)

    def test_shared_kit_change_needs_rebake(self):
        path = "tools/blender/kits/shared/paint_stack.py"
        target = self.change({path: "X = 2\n"})
        for row in self.shared_statuses(self.base, target).values():
            self.assertEqual(row[3], "REBAKE", row)
            self.assertIn(path, row[4])

    def judged(self, old, new, *rows):
        """{ship: (status, model files)} of the three fixture ships, with REVIEWED_KIT_EDITS holding only rows."""
        import stale_bakes
        self.assertEqual(stale_bakes.ROOT, self.repo)
        with patch.object(stale_bakes, "REVIEWED_KIT_EDITS", set(rows)):
            got = {ship: stale_bakes.judge(ship, old, new) for ship in ("voidsworn_S1", "deathless_E11", "ithar_G1")}
        return {ship: (status, hits["model"]) for ship, (status, hits) in got.items()}

    def opted(self, more):
        """more, plus deathless_E11 asking for atlas layout v2."""
        recipe = "tools/recipe/ships/deathless_E11.json"
        return {recipe: json.dumps({**json.loads(FILES[recipe]), "atlas": 2}), **more}

    def test_reviewed_kit_edit_rebakes_only_the_ships_that_opt_in(self):
        # Issue 4404: one coordinated edit of the shared paint, off for every ship json without "atlas": 2.
        path = "tools/blender/kits/shared/paint_stack.py"
        before, after = FILES[path], FILES[path] + "if v2:\n    X = 2\n"
        row = (path, *(hashlib.sha256(t.encode()).hexdigest() for t in (before, after)))
        old, new = self.change(self.opted({})), self.change(self.opted({path: after}))
        got = self.judged(old, new, row)
        self.assertEqual({s: v[0] for s, v in got.items()},
                         {"voidsworn_S1": "CURRENT", "deathless_E11": "REBAKE", "ithar_G1": "CURRENT"})
        self.assertEqual(got["deathless_E11"][1], [path])
        # one byte more on either side, the row turned round, and no row at all
        for start, end in ((before, after + "#"), (before + "#", after), (after, before)):
            a, b = (self.change(self.opted({path: text})) for text in (start, end))
            self.assertEqual({v[0] for v in self.judged(a, b, row).values()}, {"REBAKE"}, end)
        self.assertEqual({v[0] for v in self.judged(old, new).values()}, {"REBAKE"})
        # a second changed file is still seen beside a reviewed one
        both = self.change(self.opted({path: after, "tools/recipe/gamedata.py": "T = 2\n"}))
        self.assertEqual(self.judged(old, both, row)["voidsworn_S1"], ("REBAKE", ["tools/recipe/gamedata.py"]))

    def test_the_atlas_layout_feeds_only_the_ships_that_opt_in(self):
        paint, layout = "tools/blender/kits/shared/paint_stack.py", "tools/blender/kits/shared/atlas_v2.py"
        guarded = ("def run():\n    atlas2 = INFO.get('atlas') == 2\n    if atlas2:\n        import atlas_v2\n"
                   "    else:\n        pass\n")
        real = (HERE.parent / "blender/kits/shared/paint_stack.py").read_text(encoding="utf-8")
        for text, feeds_all in ((guarded, False),
                                (real, False),          # the file itself, where another name once hid the switch
                                (guarded + "import atlas_v2\n", True),
                                (guarded + "from atlas_v2 import layout\n", True),
                                (guarded.replace("== 2", ">= 0"), True),
                                (guarded.replace("    if atlas2", "    atlas2 = True\n    if atlas2"), True),
                                (guarded.replace("if atlas2", "if not atlas2"), True),
                                (guarded + "F = 'atlas_v2.py'\n", True)):
            old, new = (self.change(self.opted({paint: text, layout: f"PAD = {pad}\n"})) for pad in (8, 9))
            got = {s: v[0] for s, v in self.judged(old, new).items()}
            self.assertEqual(got.pop("deathless_E11"), "REBAKE", text[-200:])
            self.assertEqual(set(got.values()), {"REBAKE" if feeds_all else "CURRENT"}, text[-200:])

    def test_the_reviewed_table_holds_whole_digests(self):
        import stale_bakes
        paths = {path for path, _, _ in stale_bakes.REVIEWED_KIT_EDITS}
        self.assertLessEqual({"tools/blender/kits/shared/paint_stack.py", "tools/blender/r209/bake_sheet.py",
                              "tools/recipe/export7.py"}, paths)
        for path, old, new in stale_bakes.REVIEWED_KIT_EDITS:
            self.assertRegex(old + new, "^[0-9a-f]{128}$")
            self.assertNotEqual(old, new, path)

    def test_a_second_reviewed_edit_needs_a_row_from_every_earlier_text(self):
        # Issue 4416: bakes stand pinned both before and after the first reviewed edit, and rows never chain.
        import stale_bakes
        path = "tools/blender/kits/shared/paint_stack.py"
        texts = [FILES[path] + more for more in ("", "if v2:\n    X = 2\n", "if v2:\n    X = 3\n")]
        first, second, third = (self.change(self.opted({path: text})) for text in texts)
        a, b, c = (hashlib.sha256(text.encode()).hexdigest() for text in texts)
        want = {"voidsworn_S1": "CURRENT", "deathless_E11": "REBAKE", "ithar_G1": "CURRENT"}
        rows = ((path, a, b), (path, b, c), (path, a, c))
        for pin in (first, second):
            self.assertEqual({s: v[0] for s, v in self.judged(pin, third, *rows).items()}, want)
        self.assertEqual({v[0] for v in self.judged(first, third, *rows[:2]).values()}, {"REBAKE"})
        # so the real table holds the direct row wherever two of its rows meet
        table = stale_bakes.REVIEWED_KIT_EDITS
        gaps = {(p, old, end) for p, old, new in table for q, start, end in table if (p, new) == (q, start)} - table
        self.assertEqual(gaps, set())

    def test_the_paint_drops_a_light_the_diet_emptied_only_behind_the_switch(self):
        # Issue 4416: hegemony_H8 and hegemony_IM5 each hold a light the diet leaves with no face, and the glow bake
        # stopped on it. Runs the real layout branch of paint_stack.py on stand-ins, since CI has no Blender.
        import ast
        from types import SimpleNamespace as Obj
        real = (HERE.parent / "blender/kits/shared/paint_stack.py").read_text(encoding="utf-8")
        run = next(n for n in ast.parse(real).body if getattr(n, "name", "") == "_run_impl")
        branch, = (n for n in run.body if isinstance(n, ast.If) and "atlas_v2.layout(" in ast.unparse(n))
        code = compile(ast.Module([branch], []), "paint_stack.py", "exec")

        def lights(atlas2, *faces):
            made = [Obj(name=f"g{i}", data=Obj(polygons=[0] * n)) for i, n in enumerate(faces)]

            def layout(*_, **__):       # the diet runs inside the layout, so a light is still whole before it
                made[1].data.polygons.clear()
                return {}
            names = dict(atlas2=atlas2, INFO={}, S=None, H=[], P=[], G=list(made), res=512, parts_res=512, pad=0,
                         unwrap=lambda *_: made[1].data.polygons.clear())
            with patch.dict(sys.modules, atlas_v2=Obj(layout=layout, PAD=8)):
                exec(code, names)
            return [o.name for o in names["G"]], names["INFO"]
        self.assertEqual(lights(True, 4, 4, 1), (["g0", "g2"], {"atlas_v2": {"glow_emptied": ["g1"]}}))
        self.assertEqual(lights(True, 0, 4), ([], {"atlas_v2": {"glow_emptied": ["g0", "g1"]}}))
        self.assertEqual(lights(False, 4, 4, 1), (["g0", "g1", "g2"], {}))     # every other ship keeps its list

    def test_faction_kit_and_pipeline_changes_need_rebake(self):
        for rel in ("tools/blender/kits/voidsworn/parts.py", "tools/recipe/gamedata.py",
                    "tools/blender/build_sheets/ships/voidsworn_S1_inv.py"):
            self.assertEqual(self.status({rel: "B = 2\n"})[0], "REBAKE", rel)

    # Issue 4447: a kit with two review scripts, and a paint that carries its battle lift, as the Hullbreakers have.
    KIT, LOOK = "tools/blender/kits/voidsworn", "godot/render/look.gd"
    LOOK_TEXT = ('const V2_KEY_DIR := Vector3(-0.70, -0.13, -0.70)\nconst READ := {\n'
                 '\t"voidsworn": {"rim": 0.15, "lift": 1.25},\n\t"ithar": {"rim": 0.1, "lift": 0.4},\n}\n')

    def review_kit(self, edits=()):
        return self.change({
            self.LOOK: self.LOOK_TEXT,
            "tools/blender/build_sheets/battle_view.py": "P = 'godot/render/look.gd'\n",
            self.KIT + "/render_deck_close.py": "import battle_view\n",
            self.KIT + "/review_deck.py": "RUN = ('render_deck_close.py', 'stack.py', 'check_only.py')\n",
            self.KIT + "/stack.py": "import paint_stack\nfrom paint_colors import battle_lift\n"
                                    "LIFT = battle_lift('voidsworn')\n",
            "tools/blender/kits/shared/paint_colors.py":
                (HERE.parent / "blender/kits/shared/paint_colors.py").read_text(encoding="utf-8"), **dict(edits)})

    def after(self, edits, start=()):
        """(status, hits) of voidsworn_S1 when edits land on the review kit, itself first changed by start."""
        import stale_bakes
        self.assertEqual(stale_bakes.ROOT, self.repo)
        return stale_bakes.judge("voidsworn_S1", self.review_kit(start), self.review_kit({**dict(start), **edits}))

    def test_a_kit_review_script_makes_a_key_light_edit_pictures(self):
        key = {self.LOOK: self.LOOK_TEXT.replace("-0.13", "-0.246822")}
        status, hits = self.after(key)
        self.assertEqual((status, hits["pictures"]), ("PICTURES", [self.LOOK]))
        for rel in ("render_deck_close.py", "review_deck.py"):
            self.assertEqual(self.after({f"{self.KIT}/{rel}": "import battle_view\n# new angle\n"})[0], "PICTURES", rel)
        # what a check step also uses stays a check
        self.assertEqual(self.after({"tools/recipe/check_only.py": "LIMIT = 2\n"})[0], "CHECKS")

    def test_real_edits_in_a_kit_with_review_scripts_still_rebake(self):
        stack = "import paint_stack\nfrom paint_colors import battle_lift\nLIFT = battle_lift('voidsworn')\nRUST = 2\n"
        for rel, text in (("parts.py", "A = 2\n"), ("stack.py", stack), ("closeup.py", "import battle_view\n")):
            status, hits = self.after({f"{self.KIT}/{rel}": text})
            self.assertEqual((status, hits["model"]), ("REBAKE", [f"{self.KIT}/{rel}"]))
        # the paint carries its own faction's lift, so that number is the one look.gd edit that is a new paint
        for old, new, want in (("1.25", "1.30", "REBAKE"), ('"lift": 1.25', '"gain": 1.25', "REBAKE"),
                               ("0.4}", "0.5}", "PICTURES")):
            self.assertEqual(self.after({self.LOOK: self.LOOK_TEXT.replace(old, new)})[0], want, new)
        # a battle_lift that reads look.gd some new way: the number is unknown, so any look.gd edit counts
        unknown = {"tools/blender/kits/shared/paint_colors.py": "def battle_lift(faction):\n    return 1\n"}
        self.assertEqual(self.after({self.LOOK: self.LOOK_TEXT + "# note\n"}, unknown)[0], "REBAKE")

    def test_a_review_script_that_anything_else_names_stays_a_model_input(self):
        key = {self.LOOK: self.LOOK_TEXT.replace("-0.13", "-0.246822")}
        parts, sheet = self.KIT + "/parts.py", "tools/blender/r209/sheet_hull.py"
        for rel, text in ((parts, "import render_deck_close\n"), (parts, "F = 'render_deck_close.py'\n"),
                          (parts, "load('review_deck')\n"),                       # and through it, the script it runs
                          (sheet, FILES[sheet] + "# loads render_deck_close\n")):
            self.assertEqual(self.after(key, {rel: text})[0], "REBAKE", text)
        self.assertEqual(self.after(key, {self.KIT + "/deck_selftest.py": "import render_deck_close\n"})[0], "PICTURES")

    def test_selftests_docs_and_other_kits_never_count(self):
        status, _ = self.status({"tools/blender/kits/voidsworn/identity_selftest.py": "x = 2\n",
                                 "tools/recipe/README.md": "more\n",
                                 "tools/blender/kits/chorus/parts.py": "A = 2\n"})
        self.assertEqual(status, "CURRENT")

    def test_faction_guarded_kit_load_feeds_only_that_faction(self):
        # Issue 3935: PR 3845 touched only kits/ithar/stack.py, and Eclipse, Chorus and Hullbreakers bakes read
        # REBAKE through sheet_hull's `if code.startswith('ithar_'):` load of kits/ithar/hull.py.
        for rel in ("tools/blender/kits/ithar/stack.py", "tools/blender/kits/ithar/hull.py"):
            target = self.change({rel: "GLASS = 2\n"})
            out = self.run_tool("--pin", target, f"run@{self.base}=voidsworn_S1,ithar_G1")
            rows = {ln.split(" | ")[1]: ln.split(" | ") for ln in out.splitlines() if ln.startswith("| run | ")}
            self.assertEqual(rows["voidsworn_S1"][3], "CURRENT", rel)
            self.assertEqual(rows["ithar_G1"][3], "REBAKE", rel)
            self.assertIn(rel, rows["ithar_G1"][4])
        out = self.run_tool("--pin", self.base, "x", "--why", "voidsworn_S1", "tools/blender/kits/ithar/hull.py")
        self.assertIn("does not feed voidsworn_S1", out)

    def test_interior_glass_guard(self):
        rooms = "tools/blender/kits/ithar/rooms.py"
        target = self.change({rooms: "GALLERY = 2\n"})
        out = self.run_tool("--pin", target, f"run@{self.base}=deathless_E11,voidsworn_S1,ithar_G1")
        rows = {ln.split(" | ")[1]: ln.split(" | ") for ln in out.splitlines() if ln.startswith("| run | ")}
        for ship in ("deathless_E11", "voidsworn_S1"):
            self.assertEqual(rows[ship][3], "CURRENT", out)
        self.assertEqual(rows["ithar_G1"][3], "REBAKE", out)
        self.assertIn(rooms, rows["ithar_G1"][4])

    def test_interior_guard_requires_all_calls_guarded(self):
        path = "tools/blender/build_sheets/interior_kit.py"
        rooms = "tools/blender/kits/ithar/rooms.py"
        for extra in ("_glass_module('rooms')", "_gw_zones()", "loader = _glass_module",
                      "os.path.join('kits', 'ithar', 'rooms.py')"):
            pin = self.change({path: FILES[path] + extra + "\n"})
            out = self.run_tool("--pin", pin, "x", "--why", "deathless_E11", rooms)
            self.assertIn(f"{rooms} <- {path}", out, extra)

    def test_faction_guard_reads_only_plain_picks(self):
        import ast
        import stale_bakes
        kits = {"ithar", "chorus", "voidsworn"}

        def guard(src):
            return stale_bakes.faction_guard(ast.parse(src).body[0].value, kits)
        self.assertEqual(guard("code.startswith('ithar_')"), {"ithar"})
        self.assertEqual(guard("fac in ('chorus', 'ithar')"), {"chorus", "ithar"})
        for src in ("not code.startswith('ithar_')", "fac != 'ithar'", "code.startswith('deathless_')", "flag"):
            self.assertEqual(guard(src), frozenset(), src)

    def test_unguarded_cross_kit_load_still_feeds_every_ship(self):
        # kit.py runs HP = _load_kit(<kit>) at import for every sheet, so that kit's parts.py feeds every ship.
        text = FILES["tools/blender/build_sheets/kit.py"].replace("_load_kit('voidsworn')", "_load_kit('chorus')")
        target = self.change({"tools/blender/build_sheets/kit.py": text,
                              "tools/blender/kits/chorus/parts.py": "A = 2\n"})
        saved = self.change({"tools/blender/build_sheets/kit.py": text})
        out = self.run_tool("--pin", target, f"run@{saved}=voidsworn_S1")
        row = next(ln for ln in out.splitlines() if ln.startswith("| run | voidsworn_S1 |")).split(" | ")
        self.assertEqual(row[3], "REBAKE")
        self.assertIn("tools/blender/kits/chorus/parts.py", row[4])

    def test_check_only_module_reads_checks(self):
        status, row = self.status({"tools/recipe/check_only.py": "LIMIT = 2\n"})
        self.assertEqual(status, "CHECKS")
        self.assertIn("tools/recipe/check_only.py", row)

    def test_reviewed_resolution_override_keeps_default_bake_current(self):
        path = "tools/colab/colab_bake_runner.py"
        after = (self.repo / path).read_text(encoding="utf-8")
        # Undo just PR 3883's build and ship_steps edits in the fixture's saved pin.
        before = after.replace("expected, bake_res=None):", "expected):")
        before = before.replace("ref, bake_res=None):", "ref):")
        before = before.replace("ship_steps(name, job, ref, bake_res)", "ship_steps(name, job, ref)")
        before = before.replace('    resolution = s.get("bake_res", 4096) if bake_res is None else bake_res\n', "")
        before = before.replace("cell, resolution, 64)", 'cell, s.get("bake_res", 4096), 64)')
        saved = self.change({path: before})
        run = f"saved@{saved}=voidsworn_S1"
        self.assertIn("| CURRENT |", self.run_tool("--pin", self.base, run))
        changed = self.change({path: after.replace("ref, bake_res), job", "ref, 2048), job")})
        self.assertIn("| REBAKE | tools/colab/colab_bake_runner.py (build)", self.run_tool("--pin", changed, run))

    def test_reviewed_reference_edit_is_pictures_for_hb1_and_hf1d_only(self):
        # PR 3911: reference dumps the sheet for a "reference": "sheet" recipe (HB1) and drops the HF1D fallback.
        # The reference feeds checks and the concept-camera fit, never the bake, so those two get new pictures.
        path = "tools/colab/colab_bake_runner.py"
        after = (self.repo / path).read_text(encoding="utf-8")
        new = (
            '    paths = (inputs / (name + "_trellis.glb"), inputs / (name + "_b0.npz"))\n'
            "    if sheet_reference_only(name):\n        sheet_sources(name)\n        return None\n"
            "    for path in paths:\n        if path.is_file() and path.stat().st_size:\n            return path\n")
        old = (
            "    def cached(ship):\n"
            '        return (inputs / (ship + "_trellis.glb"), inputs / (ship + "_b0.npz"))\n\n'
            "    paths = cached(name)\n"
            "    for path in paths:\n        if path.is_file() and path.stat().st_size:\n            return path\n"
            "    # Share only cached data. The fighter must always dump its own sheet.\n"
            '    if name == "hegemony_HF1D" and "hegemony_HB1_b0.npz" in cached_reference_names(name):\n'
            '        for path in cached("hegemony_HB1"):\n'
            "            if path.is_file() and path.stat().st_size:\n                return path\n")
        self.assertIn(new, after)
        saved = self.change({path: after.replace(new, old)})
        self.assertIn("| CURRENT |", self.run_tool("--pin", self.base, f"saved@{saved}=voidsworn_S1"))
        import stale_bakes
        self.assertEqual(stale_bakes.ROOT, self.repo)
        for ship in ("hegemony_HB1", "hegemony_HF1D", None):
            self.assertEqual(stale_bakes.runner_change(saved, self.base, ship), ("pictures", ["reference"]), ship)
        self.assertEqual(stale_bakes.runner_change(saved, self.base, "voidsworn_S1"), (None, []))
        edited = self.change({path: after.replace("        sheet_sources(name)\n        return None\n    for",
                                                  "        return None\n    for")})
        self.assertEqual(stale_bakes.runner_change(saved, edited, "voidsworn_S1"), ("model", ["reference"]))

    def test_runner_bake_argument_change_needs_rebake(self):
        text = (self.repo / "tools/colab/colab_bake_runner.py").read_text(encoding="utf-8")
        old = "cell, resolution, 64)"
        self.assertIn(old, text)
        status, row = self.status({"tools/colab/colab_bake_runner.py": text.replace(old, old.replace("64", "32"))})
        self.assertEqual(status, "REBAKE")
        self.assertIn("model steps changed", row)

    def test_runner_verify_only_change_leaves_bakes_current(self):
        text = (self.repo / "tools/colab/colab_bake_runner.py").read_text(encoding="utf-8")
        old = '        print("NOT BAKED", ", ".join(missing))'
        self.assertIn(old, text)
        edited = text.replace(old, old.replace("NOT BAKED", "NOT BAKED YET"))
        self.assertEqual(self.status({"tools/colab/colab_bake_runner.py": edited})[0], "CURRENT")

    def test_runner_contact_sheet_change_is_pictures(self):
        text = (self.repo / "tools/colab/colab_bake_runner.py").read_text(encoding="utf-8")
        old = "def contact_sheet(job, name, code):"
        self.assertIn(old, text)
        edited = text.replace(old, old + "\n    # framing note")
        self.assertEqual(self.status({"tools/colab/colab_bake_runner.py": edited})[0], "PICTURES")

    def test_camera_under_docs_and_render_changes_are_pictures(self):
        status, row = self.status({"docs/ships/voidsworn_S1_camera.json": "{\"yaw\": 12}\n"})
        self.assertEqual(status, "PICTURES")
        self.assertIn("docs/ships/voidsworn_S1_camera.json", row)
        self.assertEqual(self.status({"tools/blender/build_sheets/battle_view.py": "LIFT = 2\n"})[0], "PICTURES")

    def test_concept_alpha_png_edit_is_pictures_and_recipe_edit_is_rebake(self):
        # Issue 3868: the alpha cutout only frames review pictures, like the concept; the recipe line still builds.
        status, row = self.status({"contrib/c/voidsworn_S1_alpha.png": "png2"})
        self.assertEqual(status, "PICTURES")
        self.assertIn("contrib/c/voidsworn_S1_alpha.png", row)
        recipe = "tools/recipe/ships/voidsworn_S1.json"
        s = json.loads(FILES[recipe])
        s["concept_alpha"] = "contrib/c/voidsworn_S1_alpha2.png"
        self.assertEqual(self.status({recipe: json.dumps(s)})[0], "REBAKE")

    def test_proxy_match_is_not_proof_below_production(self):
        import stale_bakes
        self.assertEqual(stale_bakes.prove_verdict(["V1.glb"], (512, 4), (4096, 64))[0], "REBAKE")
        status, why = stale_bakes.prove_verdict([], (512, 4), (4096, 64))
        self.assertEqual(status, "REBAKE")
        self.assertIn("not proved below production 4096", why)
        self.assertEqual(stale_bakes.prove_verdict([], (4096, 64), (4096, 64))[0], "CURRENT")

    def test_game_script_counts_only_when_a_read_constant_changes(self):
        rules = "godot/rules/rules.gd"
        self.assertEqual(self.status({rules: "const TWO_HEX_CLS = [\"Dreadnought\"]\nconst SPEED = 4\n"})[0], "CURRENT")
        self.assertEqual(self.status({rules: "const TWO_HEX_CLS = [\"Carrier\"]\nconst SPEED = 3\n"})[0], "REBAKE")

    def test_run_folder_counts_completed_and_receipt_only_ships(self):
        target = self.change({"tools/blender/kits/shared/paint_stack.py": "X = 3\n"})
        folder = Path(self.tmp.name) / "fleet_run"
        (folder / "voidsworn_S1").mkdir(parents=True)
        (folder / "voidsworn_S2").mkdir()
        (folder / "voidsworn_S2" / ".done.json").write_text(json.dumps({"git_sha": self.base}))
        (folder / "run_manifest.json").write_text(json.dumps(dict(
            schema=1, git_sha=self.base, targets={"voidsworn_S1": "V1_23", "voidsworn_S2": "V2_23", "x_X1": "X"},
            completed={"voidsworn_S1": {}})))
        out = self.run_tool("--pin", target, str(folder))
        self.assertIn("| fleet_run | voidsworn_S1 |", out)
        self.assertIn("| fleet_run | voidsworn_S2 |", out)  # receipt only: saved, run row lost
        self.assertNotIn("x_X1", out.split("REBAKE (")[0])
        # S2 has no recipe at either pin, so nothing can be traced: never called current
        self.assertIn("voidsworn_S2.json missing at", out)
        self.assertIn("REBAKE (2): voidsworn_S1,voidsworn_S2", out)

    def test_same_pin_is_current(self):
        out = self.run_tool("--pin", self.base, f"run@{self.base}=voidsworn_S1")
        self.assertIn("| CURRENT |", out)
        self.assertIn("REBAKE (0): none", out)
        self.assertIn("PICTURES (0): none", out)

    def test_why_names_the_chain(self):
        out = self.run_tool("--pin", self.base, "x", "--why", "voidsworn_S1", "godot/rules/rules.gd")
        self.assertIn("godot/rules/rules.gd <- tools/blender/build_sheets/board_size.py <- "
                      "tools/blender/r209/sheet_hull.py", out)

    def test_export_compare_ignores_generator_and_run_fields(self):
        import stale_bakes
        root = Path(self.tmp.name) / "cmp"
        a, b = root / "a" / "export", root / "b" / "export"
        for d, gen in ((a, "Blender 4.5.4"), (b, "Blender 4.5.14")):
            d.mkdir(parents=True)
            glb(d / "V1.glb", b"\0" * 8, gen)
            (d / "V1.json").write_text(json.dumps({"tris": 10, "git_sha": str(d), "seconds": len(gen)}))
            (d / "V1_albedo.png").write_bytes(b"png")
        (b / "V1.json").write_text(json.dumps({"tris": 10, "git_sha": "x", "src": str(b.parent).replace("/", "\\")}))
        (a / "V1.json").write_text(json.dumps({"tris": 10, "git_sha": "y", "src": str(a.parent)}))
        self.assertEqual(stale_bakes.export_diff(a, b), [])
        glb(b / "V1.glb", b"\1" * 8)
        (b / "V1_albedo.png").write_bytes(b"png2")
        self.assertEqual(stale_bakes.export_diff(a, b), ["V1.glb", "V1_albedo.png"])


    def test_cached_proxy_needs_its_receipt(self):
        import stale_bakes
        out = Path(self.tmp.name) / "proxy" / "x_S1_aaaa_512x4"
        ex = out / "export" / "V1"
        ex.mkdir(parents=True)
        (ex / "V1_export.json").write_text("{}")  # a partial leftover: metadata only
        self.assertFalse(stale_bakes.cached_export(out, ex, "x_S1", "a" * 40, 512, 4, "V1"))
        glb(ex / "V1.glb", b"\0" * 8)
        (ex / "export_status.txt").write_text("FAILED: hard point check\n")  # export7 wrote the GLB, then failed
        (out / "proxy_receipt.json").write_text(json.dumps(stale_bakes.export_receipt(ex, "x_S1", "a" * 40, 512, 4)))
        self.assertFalse(stale_bakes.cached_export(out, ex, "x_S1", "a" * 40, 512, 4, "V1"))
        (ex / "export_status.txt").write_text("WRITTEN V1\n")
        (out / "proxy_receipt.json").write_text(json.dumps(stale_bakes.export_receipt(ex, "x_S1", "a" * 40, 512, 4)))
        self.assertTrue(stale_bakes.cached_export(out, ex, "x_S1", "a" * 40, 512, 4, "V1"))
        self.assertFalse(stale_bakes.cached_export(out, ex, "x_S1", "a" * 40, 4096, 64, "V1"))  # other settings
        glb(ex / "V1.glb", b"\1" * 8)  # changed after the receipt
        self.assertFalse(stale_bakes.cached_export(out, ex, "x_S1", "a" * 40, 512, 4, "V1"))


    def test_worktree_must_be_clean_at_the_exact_pin(self):
        import stale_bakes
        moved = self.change({"tools/recipe/gamedata.py": "T = 9\n"})
        scratch = Path(self.tmp.name) / "wt_scratch"
        wt = stale_bakes.worktree(scratch, self.base)
        self.assertTrue(stale_bakes.clean_at(wt, self.base))
        (wt / "tools/recipe/gamedata.py").write_text("T = 5\n")  # edited by hand
        self.assertFalse(stale_bakes.clean_at(wt, self.base))
        fresh = stale_bakes.worktree(scratch, self.base)
        self.assertNotEqual(fresh, wt)
        self.assertTrue(stale_bakes.clean_at(fresh, self.base))
        subprocess.run(["git", "-C", str(fresh), "checkout", "-q", "--detach", moved], check=True)  # moved commit
        self.assertNotIn(stale_bakes.worktree(scratch, self.base), (wt, fresh))

    def test_anchor_pins_match_manifest_and_catch_drift(self):
        import copy, stale_bakes
        real = HERE.parents[1]
        pins = json.loads((real / stale_bakes.ANCHOR_PINS).read_text(encoding="utf-8"))
        manifest = json.loads((real / "godot/assets/ships/manifest.json").read_text(encoding="utf-8"))
        counts = {"I8_37": 30, "V17_37": 26, "H10_23": 16, "E15": 16, "B22_11": 22, "C19_51": 16}
        self.assertEqual({c: len(e["files"]) for c, e in pins["anchors"].items()}, counts)
        self.assertEqual(stale_bakes.anchor_pin_mismatches(pins, manifest), [])
        for code, entry in pins["anchors"].items():
            rec = json.loads((real / f"tools/recipe/ships/{entry['runner_name']}.json").read_text(encoding="utf-8"))
            self.assertEqual(rec["game_code"], code)
        for mutate, needle in (
            (lambda p: p["anchors"]["E15"]["files"]["E15.glb"].__setitem__("sha256", "0" * 64), "E15/E15.glb"),
            (lambda p: p["anchors"]["I8_37"]["files"]["I8_37.glb"].__setitem__("bytes", 1), "I8_37/I8_37.glb"),
            (lambda p: p["anchors"]["V17_37"]["files"].pop("V17_37.glb"), "V17_37/V17_37.glb"),
        ):
            bad = copy.deepcopy(pins); mutate(bad)
            self.assertTrue(any(needle in e for e in stale_bakes.anchor_pin_mismatches(bad, manifest)), needle)
        with patch.object(stale_bakes, "ROOT", real):
            for k, want in (("E15", "graft_do_not_bake"), ("deathless_E15", "graft_do_not_bake"),
                            ("I8_37", "frozen_do_not_bake"), ("ithar_CD5", "frozen_do_not_bake")):
                self.assertIn(want, stale_bakes.do_not_bake_reason(k) or "", k)
            for k in ("V17_37", "voidsworn_V17", "H10_23", "B22_11", "C19_51", "corsair_A16", "", None):
                self.assertIsNone(stale_bakes.do_not_bake_reason(k), k)
        bad_root = Path(self.tmp.name) / "bad_pins_root"
        (bad_root / "tools/colab").mkdir(parents=True)
        (bad_root / stale_bakes.ANCHOR_PINS).write_text("{not-json", encoding="utf-8")
        with patch.object(stale_bakes, "ROOT", bad_root), self.assertRaises(ValueError):
            stale_bakes.load_anchor_pins()

    def test_do_not_bake_blocks_frozen_and_graft_anchors(self):
        import stale_bakes
        rec = lambda s, f, c, cell: json.dumps(dict(ship=s, faction=f, game_code=c, sheet=s, cell=cell, hull="sheet_hull", bake="stack"))
        base_files = {
            stale_bakes.ANCHOR_PINS: (HERE / "anchor_pins.json").read_text(encoding="utf-8"),
            "tools/blender/kits/eclipse/stack.py": "E = 1\n",
            "tools/recipe/ships/deathless_E11.json": rec("deathless_E11", "eclipse", "E11_23", "E11"),
            "tools/recipe/ships/deathless_E15.json": rec("deathless_E15", "eclipse", "E15", "E15"),
            "tools/blender/build_sheets/ships/deathless_E15.py": "KIT = 'eclipse'\n",
            "tools/recipe/ships/ithar_CD5.json": rec("ithar_CD5", "ithar", "I8_37", "CD5"),
            "tools/blender/build_sheets/ships/ithar_CD5.py": "KIT = 'ithar'\n",
        }
        old = self.change(base_files)
        new = self.change({**base_files, "tools/blender/kits/eclipse/stack.py": "E = 2\n",
                           "tools/blender/kits/ithar/stack.py": "GLASS = 9\n",
                           "tools/blender/build_sheets/ships/deathless_E15.py": "KIT = 'eclipse'\nX = 2\n",
                           "tools/blender/build_sheets/ships/ithar_CD5.py": "KIT = 'ithar'\nX = 2\n"})
        for ship, pol in (("deathless_E15", "graft_do_not_bake"), ("ithar_CD5", "frozen_do_not_bake")):
            for pair in ((old, new), (new, new)):
                status, hits = stale_bakes.judge(ship, *pair)
                self.assertEqual((status, hits["model"]), ("DO_NOT_BAKE", []), (ship, pair))
                self.assertIn(pol, hits["policy"][0])
        for sister in ("deathless_E11", "ithar_G1"):
            self.assertEqual(stale_bakes.judge(sister, old, new)[0], "REBAKE", sister)
        out = self.run_tool("--pin", new, f"run@{old}=deathless_E15,deathless_E11,ithar_CD5,ithar_G1")
        self.assertIn("REBAKE (2): deathless_E11,ithar_G1", out)
        self.assertIn("DO_NOT_BAKE (2): deathless_E15,ithar_CD5", out)

    def test_gcp_bake_launch_refuses_do_not_bake(self):
        import gcp_bake_launch as farm, stale_bakes
        real, ok = HERE.parents[1], subprocess.CompletedProcess(["git"], 0, "")
        self.addCleanup(stale_bakes.tree.cache_clear); self.addCleanup(stale_bakes.show.cache_clear)
        with (patch.object(stale_bakes, "ROOT", real), patch.object(farm.runner, "ROOT", real),
              patch.object(farm.runner, "RC", real / "tools/recipe"), patch.object(farm.runner, "BL", real / "tools/blender"),
              patch.object(farm.runner, "git", side_effect=lambda *a: "0" * 40 if "rev-parse" in a else ""),
              patch.object(farm.subprocess, "run", return_value=ok),
              patch.object(stale_bakes, "judge", side_effect=AssertionError("must stop before judge"))):
            for sel in ("deathless_E15", "E15", "ithar_CD5", "I8_37"):
                with self.assertRaisesRegex(ValueError, "DO_NOT_BAKE"):
                    farm.main(["--ships", sel, "--dry-run"])
            with patch.object(farm.runner, "select", return_value={"deathless_E15": "E15"}), \
                 self.assertRaisesRegex(ValueError, "DO_NOT_BAKE"):
                farm.main(["--pilot", "--dry-run"])

    def test_npz_shards_and_manifests_mark_non_anchored_ships_stale(self):
        import stale_bakes
        self.assertEqual(stale_bakes.ROOT, self.repo)
        shard_dir = "tools/blender/build_sheets/ships/voidsworn_S1/shards"
        shard_a = f"{shard_dir}/g000_p000_hull.npz"
        shard_manifest = f"{shard_dir}/shard_pack_manifest.json"
        pack_json = "tools/blender/build_sheets/ships/voidsworn_S1/pack.json"
        sibling_npz = "tools/blender/build_sheets/ships/voidsworn_S1_extra.npz"
        # Ensure sibling prefix boundary does not leak into another ship (S1 vs S10).
        other_npz = "tools/blender/build_sheets/ships/voidsworn_S10_extra.npz"
        base_shards = {
            shard_a: b"PK\x03\x04npz_payload_v1",
            shard_manifest: json.dumps({"schema": "voidsworn.shard_pack.manifest.v2", "shard_order": ["g000_p000_hull.npz"]}),
            pack_json: json.dumps({"version": 1}),
            sibling_npz: b"PK\x03\x04sibling_v1",
            other_npz: b"PK\x03\x04other_ship_v1",
        }
        old = self.change(base_shards)
        self.assertIn(shard_a, stale_bakes.shard_files("voidsworn_S1", old))
        self.assertIn(shard_manifest, stale_bakes.shard_files("voidsworn_S1", old))
        self.assertIn(pack_json, stale_bakes.shard_files("voidsworn_S1", old))
        self.assertIn(sibling_npz, stale_bakes.shard_files("voidsworn_S1", old))
        self.assertNotIn(other_npz, stale_bakes.shard_files("voidsworn_S1", old))
        self.assertNotIn(shard_a, stale_bakes.shard_files("deathless_E11", old))

        # Editing the binary .npz shard changes its SHA-256 digest and marks only voidsworn_S1 REBAKE.
        edited_npz = self.change({**base_shards, shard_a: b"PK\x03\x04npz_payload_v2"})
        d_old = stale_bakes.shard_digests("voidsworn_S1", old)
        d_new = stale_bakes.shard_digests("voidsworn_S1", edited_npz)
        self.assertEqual(d_old[shard_a], hashlib.sha256(b"PK\x03\x04npz_payload_v1").hexdigest())
        self.assertEqual(d_new[shard_a], hashlib.sha256(b"PK\x03\x04npz_payload_v2").hexdigest())
        status, hits = stale_bakes.judge("voidsworn_S1", old, edited_npz)
        self.assertEqual(status, "REBAKE")
        self.assertIn(shard_a, hits["model"])
        self.assertEqual(stale_bakes.judge("deathless_E11", old, edited_npz)[0], "CURRENT")

        # Editing colocated pack.json or shard_pack_manifest.json marks voidsworn_S1 REBAKE.
        edited_pack = self.change({**base_shards, pack_json: json.dumps({"version": 2})})
        status_p, hits_p = stale_bakes.judge("voidsworn_S1", old, edited_pack)
        self.assertEqual(status_p, "REBAKE")
        self.assertIn(pack_json, hits_p["model"])

        # Editing an unrelated ship's shard (voidsworn_S10_extra.npz) keeps voidsworn_S1 CURRENT.
        edited_other = self.change({**base_shards, other_npz: b"PK\x03\x04other_ship_v2"})
        self.assertEqual(stale_bakes.judge("voidsworn_S1", old, edited_other)[0], "CURRENT")

        # Editing a manifest-referenced .npz in a custom folder marks the ship REBAKE and traces via --why.
        custom_manifest = "tools/blender/build_sheets/ships/custom_pack/manifest.json"
        custom_npz = "tools/blender/build_sheets/ships/custom_pack/g000_p000_body.npz"
        sheet_ref = FILES["tools/blender/build_sheets/ships/voidsworn_S1.py"] + "MANIFEST = 'custom_pack/manifest.json'\n"
        c_old = self.change({
            "tools/blender/build_sheets/ships/voidsworn_S1.py": sheet_ref,
            custom_manifest: json.dumps({"shards": [{"file": "g000_p000_body.npz"}]}),
            custom_npz: b"PK\x03\x04custom_v1",
        })
        c_new = self.change({
            "tools/blender/build_sheets/ships/voidsworn_S1.py": sheet_ref,
            custom_manifest: json.dumps({"shards": [{"file": "g000_p000_body.npz"}]}),
            custom_npz: b"PK\x03\x04custom_v2",
        })
        st_c, hits_c = stale_bakes.judge("voidsworn_S1", c_old, c_new)
        self.assertEqual(st_c, "REBAKE")
        self.assertIn(custom_npz, hits_c["model"])
        why_out = self.run_tool("--pin", c_new, "x", "--why", "voidsworn_S1", custom_npz)
        self.assertIn(f"{custom_npz} <- {custom_manifest}", why_out)

    def test_graft_do_not_bake_anchor_state_and_shard_protection(self):
        import stale_bakes
        rec = lambda s, f, c, cell: json.dumps(dict(ship=s, faction=f, game_code=c, sheet=s, cell=cell, hull="sheet_hull", bake="stack"))
        pins_doc = json.loads((HERE / "anchor_pins.json").read_text(encoding="utf-8"))
        # Add a synthetic anchor spelled with human-readable "graft, do not bake" alongside E15's "graft_do_not_bake".
        pins_doc["anchors"]["V1_23"] = {
            "ship_code": "V1_23",
            "runner_name": "voidsworn_S1",
            "faction": "sunward",
            "pass_label": "Pass 12 graft allowlist",
            "bake_policy": "graft, do not bake",
            "files": {},
        }
        e15_shard = "tools/blender/build_sheets/ships/deathless_E15/shards/g000_p000_graft.npz"
        s1_shard = "tools/blender/build_sheets/ships/voidsworn_S1/shards/g000_p000_graft.npz"
        e11_shard = "tools/blender/build_sheets/ships/deathless_E11/shards/g000_p000_hull.npz"
        base_files = {
            stale_bakes.ANCHOR_PINS: json.dumps(pins_doc, indent=1),
            "tools/blender/kits/eclipse/stack.py": "E = 1\n",
            "tools/recipe/ships/deathless_E11.json": rec("deathless_E11", "eclipse", "E11_23", "E11"),
            "tools/recipe/ships/deathless_E15.json": rec("deathless_E15", "eclipse", "E15", "E15"),
            "tools/blender/build_sheets/ships/deathless_E15.py": "KIT = 'eclipse'\n",
            "tools/recipe/ships/ithar_CD5.json": rec("ithar_CD5", "ithar", "I8_37", "CD5"),
            "tools/blender/build_sheets/ships/ithar_CD5.py": "KIT = 'ithar'\n",
            e15_shard: b"PK\x03\x04e15_v1",
            s1_shard: b"PK\x03\x04s1_v1",
            e11_shard: b"PK\x03\x04e11_v1",
        }
        old = self.change(base_files)
        new = self.change({
            **base_files,
            e15_shard: b"PK\x03\x04e15_v2",
            s1_shard: b"PK\x03\x04s1_v2",
            e11_shard: b"PK\x03\x04e11_v2",
        })

        # Both "graft_do_not_bake" and "graft, do not bake" stay DO_NOT_BAKE even when their .npz shards change!
        for ship in ("deathless_E15", "voidsworn_S1"):
            self.assertTrue(stale_bakes.is_graft_do_not_bake(ship, new), ship)
            pol = stale_bakes.anchor_policy(ship, new)
            self.assertEqual(pol["canonical_policy"], "graft_do_not_bake")
            self.assertEqual(pol["anchor_state"], "graft, do not bake")
            status, hits = stale_bakes.judge(ship, old, new)
            self.assertEqual((status, hits["model"]), ("DO_NOT_BAKE", []), ship)
            self.assertIn("graft, do not bake", hits["policy"][0])

        # Frozen anchor is DO_NOT_BAKE but NOT graft_only; unanchored sister ship E11 is REBAKE on shard change.
        self.assertFalse(stale_bakes.is_graft_do_not_bake("ithar_CD5", new))
        self.assertEqual(stale_bakes.anchor_policy("ithar_CD5", new)["anchor_state"], "frozen, do not bake")
        st_e11, hits_e11 = stale_bakes.judge("deathless_E11", old, new)
        self.assertEqual(st_e11, "REBAKE")
        self.assertIn(e11_shard, hits_e11["model"])

        # CLI summary & JSON report preserve DO_NOT_BAKE while cleanly distinguishing GRAFT_DO_NOT_BAKE.
        json_out = Path(self.tmp.name) / "graft_report.json"
        out = self.run_tool(
            "--pin", new, "--json", str(json_out),
            f"run@{old}=deathless_E15,voidsworn_S1,ithar_CD5,deathless_E11",
        )
        self.assertIn("REBAKE (1): deathless_E11", out)
        self.assertIn("DO_NOT_BAKE (3): deathless_E15,ithar_CD5,voidsworn_S1", out)
        self.assertIn("GRAFT_DO_NOT_BAKE (2): deathless_E15,voidsworn_S1", out)
        report = json.loads(json_out.read_text(encoding="utf-8"))
        by_ship = {r["ship"]: r for r in report["rows"]}
        self.assertEqual(by_ship["deathless_E15"]["status"], "DO_NOT_BAKE")
        self.assertTrue(by_ship["deathless_E15"]["graft_only"])
        self.assertEqual(by_ship["deathless_E15"]["anchor_state"], "graft, do not bake")
        self.assertEqual(by_ship["voidsworn_S1"]["status"], "DO_NOT_BAKE")
        self.assertTrue(by_ship["voidsworn_S1"]["graft_only"])
        self.assertEqual(by_ship["voidsworn_S1"]["anchor_state"], "graft, do not bake")
        self.assertEqual(by_ship["ithar_CD5"]["status"], "DO_NOT_BAKE")
        self.assertFalse(by_ship["ithar_CD5"]["graft_only"])
        self.assertEqual(by_ship["ithar_CD5"]["anchor_state"], "frozen, do not bake")
        self.assertEqual(by_ship["deathless_E11"]["status"], "REBAKE")
        self.assertFalse(by_ship["deathless_E11"]["graft_only"])
        self.assertIsNone(by_ship["deathless_E11"]["anchor_state"])

    def test_sibling_sheet_stem_shard_ownership_isolation(self):
        import stale_bakes
        self.assertEqual(stale_bakes.ROOT, self.repo)
        alt_recipe = json.dumps(dict(
            ship="voidsworn_S1_alt", faction="voidsworn", game_code="V1A_23",
            sheet="voidsworn_S1_alt", cell="S1A", hull="sheet_hull", bake="stack",
        ))
        s1_npz = "tools/blender/build_sheets/ships/voidsworn_S1_g000_p000_body.npz"
        alt_npz = "tools/blender/build_sheets/ships/voidsworn_S1_alt_g000_p000_body.npz"
        alt_manifest = "tools/blender/build_sheets/ships/voidsworn_S1_alt_shard_pack_manifest.json"
        base_files = {
            "tools/recipe/ships/voidsworn_S1_alt.json": alt_recipe,
            "tools/blender/build_sheets/ships/voidsworn_S1_alt.py": "KIT = 'voidsworn'\nLENGTH = 10\n",
            s1_npz: b"PK\x03\x04s1_body_v1",
            alt_npz: b"PK\x03\x04s1_alt_body_v1",
        }
        old = self.change(base_files)
        self.assertIn(s1_npz, stale_bakes.shard_files("voidsworn_S1", old))
        self.assertNotIn(alt_npz, stale_bakes.shard_files("voidsworn_S1", old))
        self.assertIn(alt_npz, stale_bakes.shard_files("voidsworn_S1_alt", old))
        self.assertNotIn(s1_npz, stale_bakes.shard_files("voidsworn_S1_alt", old))

        # Editing only voidsworn_S1_alt_g000_p000_body.npz leaves voidsworn_S1 CURRENT and marks voidsworn_S1_alt REBAKE.
        alt_changed = self.change({**base_files, alt_npz: b"PK\x03\x04s1_alt_body_v2"})
        self.assertEqual(stale_bakes.judge("voidsworn_S1", old, alt_changed)[0], "CURRENT")
        st_alt, hits_alt = stale_bakes.judge("voidsworn_S1_alt", old, alt_changed)
        self.assertEqual(st_alt, "REBAKE")
        self.assertIn(alt_npz, hits_alt["model"])

        # Editing only voidsworn_S1_g000_p000_body.npz marks voidsworn_S1 REBAKE and leaves voidsworn_S1_alt CURRENT.
        s1_changed = self.change({**base_files, s1_npz: b"PK\x03\x04s1_body_v2"})
        st_s1, hits_s1 = stale_bakes.judge("voidsworn_S1", old, s1_changed)
        self.assertEqual(st_s1, "REBAKE")
        self.assertIn(s1_npz, hits_s1["model"])
        self.assertEqual(stale_bakes.judge("voidsworn_S1_alt", old, s1_changed)[0], "CURRENT")

        # Even without a sibling .py file, an explicit manifest prefix prevents shorter stem voidsworn_S1 from claiming it.
        manifest_doc = json.dumps({
            "schema": "voidsworn.shard_pack.manifest.v2",
            "prefix": "voidsworn_S1_alt_",
            "shard_order": ["voidsworn_S1_alt_g000_p000_body.npz"],
        })
        m_old = self.change({alt_manifest: manifest_doc, alt_npz: b"PK\x03\x04m_v1"})
        m_new = self.change({alt_manifest: manifest_doc, alt_npz: b"PK\x03\x04m_v2"})
        self.assertEqual(stale_bakes.judge("voidsworn_S1", m_old, m_new)[0], "CURRENT")


if __name__ == "__main__":
    unittest.main(verbosity=1)
