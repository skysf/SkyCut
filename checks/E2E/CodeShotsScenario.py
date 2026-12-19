"""The code-shots E2E scenario (scripts/gui-smoke/e2e/code_shots.py) against a scripted film: it passes when the film behaves, and fails
when a render's evidence is missing, one undo restores too little (Codex CXSHOTS5 B9: both passed) or the receipt says nothing of a tie
(B1). It leaves its project open for the step after it. Nothing is launched; run from Harness.py."""

import contextlib
import copy
import io
import json
from pathlib import Path
import sys
import tempfile
import unittest
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "scripts/gui-smoke/e2e"))
import code_shots
from motion_evidence import CHECKS

PASSED = [{"name": name, "passed": True, "detail": ""} for name in CHECKS]


class Film:
    """As much of SkyCut as the scenario asks for: one shot at 1 s, its effect, the receipt and the project file. `checks`: what every
    render answers with; `undone`: what one undo leaves as the last render made it (land, key, parts, effect, follows); `tells_ties`:
    whether the receipt says a tie made or removed."""

    def __init__(self, checks=PASSED, undone=(), tells_ties=True):
        self.checks, self.undone, self.tells_ties = checks, undone, tells_ties
        self.now = {"land": None, "key": None, "parts": None, "effect": None, "follows": None}
        self.before, self.read = None, None
        self.open = False

    def new_project(self, folder, name):
        self.document = folder / f"{name}.skycut"
        self.open = True
        return self.document

    def edit(self, tool, **arguments):
        return getattr(self, tool)(**arguments)

    def set_canvas(self, fps):
        return {}

    def close_project(self):
        self.open = False
        return {}

    def set_motion(self, parameters=None, clip_id="s1", range=None, ties=None, **page):
        if ties:
            moment = ties[0].split(":")[1]
            self.now["follows"] = f"{clip_id}.{moment}" if moment else None
            return {"changed": True}
        self.before = copy.deepcopy(self.now)
        result = {"clip_id": clip_id, **({} if self.checks is None else {"checks": self.checks})}
        if range:
            self.now.update(key="parts", parts={"base": "whole"})
            return {**result, "part": {"kept_byte_for_byte": True, "seams_checked_at": 4}}
        land = parameters["land"]
        if self.now["effect"] is not None:
            self.now["effect"] += land - self.now["land"]
        self.now.update(key=f"whole {land}", parts=None, land=land)
        return {**result, "moments": [{"name": "land"}]}

    def add_clips(self, clips):
        self.now.update(effect=1 + self.now["land"], follows=clips[0]["follow"])
        return {}

    def undo(self, steps):
        self.now = {field: self.now[field] if field in self.undone else value for field, value in self.before.items()}
        return {}

    def save_project(self):
        record = {"provenance": {"fingerprint": self.now["key"]}, **({"parts": self.now["parts"]} if self.now["parts"] else {})}
        self.document.write_text(json.dumps({"timeline": {"overlayTracks": [{"clips": [{"webMotion": record}]}]}}))
        return {"saved": str(self.document)}

    def get_timeline(self, changes=False):
        if not changes:
            shot = {"id": "s1", "name": "Glass", "start": 1, "web_motion": {"moments": [{"name": "land", "at": 1 + self.now["land"]}]}}
            effect = {"id": "e1", "name": "whoosh", "start": self.now["effect"], "follows": self.now["follows"]}
            return {"tracks": [{"track": "V2", "clips": [shot]}, {"track": "A1", "clips": [effect]}]}
        was, self.read = self.read, copy.deepcopy(self.now)
        found = {"summary": "1 change(s).", "changes": [], "moves": [], "moments": {}}
        if was and was["follows"] != self.now["follows"]:
            change = "made" if self.now["follows"] else "removed"
            found["moments"] = {"ties": [{"item": "E1-UUID", "change": change, "moment": "land"}]} if self.tells_ties else {}
            found["summary"] = "1 change(s)." if self.tells_ties else "No changes."
        elif was and self.now["key"] == "parts" and was["land"] == self.now["land"]:
            drawn = [{"start": 1.25, "end": 1.5}]
            found["changes"] = [{"track": "V2", "redrawn": drawn}]
            found["moments"] = {"part_renders": [{"redrawn": drawn, "kept": [{"start": 1, "end": 1.25}]}]}
        elif was:
            found["moments"] = {"moved": [{"moment": "land", "from": 1 + was["land"], "to": 1 + self.now["land"]}],
                                "followed": [{"kind": "clip", "shift": self.now["effect"] - was["effect"]}]}
        return {"changes": found}


class CodeShotsScenarioChecks(unittest.TestCase):
    def play(self, film):
        with tempfile.TemporaryDirectory() as work, patch.object(code_shots.subprocess, "run"), contextlib.redirect_stdout(io.StringIO()):
            code_shots.check_code_shots(film, Path(work), "ffmpeg")

    def test_a_film_that_behaves_passes(self):
        self.play(Film())

    def test_its_project_stays_open(self):
        film = Film()
        self.play(film)
        self.assertTrue(film.open, "the focus step that follows (project_focus.py, only on CI) puts the session's project in front")

    def test_a_receipt_silent_about_ties_fails(self):
        with self.assertRaises(AssertionError):
            self.play(Film(tells_ties=False))

    def test_missing_render_evidence_fails(self):
        unnamed = [{"passed": True} for _ in PASSED]
        failed = PASSED[:-1] + [{"name": "no_timeout", "passed": None}]
        for name, checks in (("absent", None), ("empty", []), ("five", PASSED[:-1]), ("one twice", PASSED[:-1] + PASSED[:1]),
                             ("unnamed", unnamed), ("one not passed", failed)):
            with self.subTest(name), self.assertRaises(AssertionError):
                self.play(Film(checks=checks))

    def test_an_undo_that_restores_too_little_fails(self):
        for undone in (("land",), ("key", "parts"), ("parts",), ("effect",), ("follows",)):
            film = Film(undone=undone)
            if undone == ("follows",):   # the whole render left the tie there: an undo that drops it
                film.undo = lambda steps, film=film: film.now.update(film.before, follows=None) or {}
            with self.subTest(undone), self.assertRaises(AssertionError):
                self.play(film)


if __name__ == "__main__":
    unittest.main()
