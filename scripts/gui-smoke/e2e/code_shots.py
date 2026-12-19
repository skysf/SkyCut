"""Code shots end to end (docs/plans/2026-12-18-code-shots.md section 15, docs/architecture/code-shots.md): through the real MCP
helper, a page that names a moment is rendered; an effect lands on that moment with add_clips follow and is tied to it; untied and tied
again with set_motion ties, where nothing moves, the edit receipt (get_timeline changes=true) says each; part of the shot is drawn again
with set_motion range (only frames from the moment on, the earlier frames kept byte for byte, the seams checked), and the receipt says
only those seconds changed; a whole render then moves the moment, the effect follows it in the same step, and the receipt explains the
move instead of reporting it; one undo takes the render and the follow back: the moment, the movie drawn in parts with its recipe, the
effect and its tie, and the receipt explains that too.

Every render must prove itself (motion_evidence.py). checks/E2E/CodeShotsScenario.py feeds this scenario canned answers: with evidence
missing, or an undo that restores too little, it must fail (Codex CXSHOTS5 B9)."""

import json
import subprocess

from edit_receipt import clips, receipt
from motion_evidence import passed_every_check

# A 0.5 s page at 24 fps (12 frames): a square that slides, early colour before 0.25 s, late colour after; its moment "land" is a
# parameter. Opaque, so the movie is HEVC.
PAGE = """<!doctype html><html><body style="margin:0;background:#102a20">
<div id="glass" style="position:absolute;top:20%;width:30%;height:40%"></div>
<script>
const glass = document.getElementById('glass');
window.motion = {
  moments: () => ({ land: Number(window.MOTION_PARAMS.land) }),
  frame(t) {
    glass.style.background = t < 0.25 ? window.MOTION_PARAMS.early : window.MOTION_PARAMS.late;
    glass.style.left = (10 + 80 * t) + '%';
  }
};
</script></body></html>"""
FIELDS = [{"key": "early", "label": "Early", "type": "color"}, {"key": "late", "label": "Late", "type": "color"},
          {"key": "land", "label": "Land", "type": "number", "minimum": 0, "maximum": 0.45}]


def render(session, **arguments):
    result = session.edit("set_motion", **arguments)
    if "job_id" in result:
        result = session.job(result)["result"]
    passed_every_check(result)
    return result


def moments(session, shot):
    """The shot's moments and where get_timeline puts them."""
    row = next(clip for track in session.edit("get_timeline")["tracks"] for clip in track["clips"] if clip["id"] == shot)
    return [(moment["name"], moment.get("at")) for moment in row["web_motion"]["moments"]]


def effect_on_land(session, shot, at):
    """The effect starts where the moment is, still tied to it."""
    effect, = clips(session, track="A1", name="whoosh")
    assert near(effect["start"], at) and effect.get("follows") == f"{shot}.land", effect
    return effect["id"]


def tied_again(session, shot, effect):
    """Untied, then tied again where it stands: no edit moves anything, and the receipt tells each tie's change."""
    for entry, change in ((f"{effect}:", "removed"), (f"{effect}:land", "made")):
        session.edit("set_motion", clip_id=shot, ties=[entry])
        read = receipt(session)
        told = [(tie["item"].lower().startswith(effect), tie["change"], tie["moment"])
                for tie in (read.get("moments") or {}).get("ties", [])]
        assert told == [(True, change, "land")] and not read["moves"] and not read["summary"].startswith("No changes."), read


def movie(session, document):
    """The shot's movie as the project file holds it: its key, and the recipe of one drawn in parts (None when drawn whole)."""
    session.edit("save_project")

    def records(node):
        if isinstance(node, dict):
            if isinstance(node.get("webMotion"), dict):
                yield node["webMotion"]
            for value in node.values():
                yield from records(value)
        elif isinstance(node, list):
            for value in node:
                yield from records(value)

    record, = records(json.loads(document.read_text()))
    return record["provenance"]["fingerprint"], record.get("parts")


def near(a, b, within=0.002):
    return abs(a - b) <= within


def check_code_shots(session, work, ffmpeg):
    folder = work / "shots"
    folder.mkdir()
    subprocess.run([str(ffmpeg), "-hide_banner", "-loglevel", "error", "-nostdin", "-f", "lavfi", "-i",
                    "sine=frequency=880:sample_rate=48000:duration=0.4", "-c:a", "pcm_s16le", str(folder / "whoosh.wav")],
                   check=True, timeout=60)
    document = session.new_project(folder, "Shots")
    session.edit("set_canvas", fps=24)

    # The shot on V2 at 1 s: "land" at 0.25 s of the page, 1.25 s on the timeline.
    made = render(session, name="Glass", page=PAGE, duration=0.5, at=1, track="V2", fields=FIELDS,
                  parameters={"early": "#c0392b", "late": "#2c3e8f", "land": 0.25})
    shot = made["clip_id"]
    assert [moment["name"] for moment in made.get("moments", [])] == ["land"], made
    assert moments(session, shot) == [("land", 1.25)], moments(session, shot)

    # The effect lands on "land" and is tied to it.
    session.edit("add_clips", clips=[{"file": str(folder / "whoosh.wav"), "track": "A1", "follow": f"{shot}.land"}])
    effect = effect_on_land(session, shot, 1.25)
    receipt(session)   # the baseline: what the next reads compare with
    tied_again(session, shot, effect)
    print("MCP code shots: a page with a moment rendered, an effect landed on it with follow and tied", flush=True)

    # Only the frames from 0.25 s on drawn again, with another late colour: the earlier frames kept byte for byte.
    part = render(session, clip_id=shot, range=[0.25, 0.5], parameters={"late": "#1e8449"})
    assert part.get("part", {}).get("kept_byte_for_byte") is True and part["part"].get("seams_checked_at", 0) > 0, part
    redrawn = receipt(session)
    renders = (redrawn.get("moments") or {}).get("part_renders", [])
    assert len(renders) == 1, redrawn.get("moments")
    assert [(near(span["start"], 1.25), near(span["end"], 1.5)) for span in renders[0]["redrawn"]] == [(True, True)], renders
    assert [(near(span["start"], 1.0), near(span["end"], 1.25)) for span in renders[0]["kept"]] == [(True, True)], renders
    change = next(change for change in redrawn["changes"] if change["track"] == "V2")
    assert [(near(span["start"], 1.25), near(span["end"], 1.5)) for span in change.get("redrawn", [])] == [(True, True)], change
    in_parts = movie(session, document)
    assert in_parts[1], f"The part render left no recipe: {in_parts}"
    print("MCP code shots: a part render drew only its range, and the receipt says only those seconds changed", flush=True)

    # A whole render that moves "land" to 0.375 s: the effect follows it in the same step; the receipt explains the move.
    moved = render(session, clip_id=shot, parameters={"land": 0.375})
    assert "part" not in moved, moved
    assert moments(session, shot) == [("land", 1.375)], moments(session, shot)
    effect_on_land(session, shot, 1.375)
    explained(receipt(session), 1.25, 1.375)
    whole = movie(session, document)
    assert whole[0] != in_parts[0] and not whole[1], f"A whole render keeps no recipe: {whole}"
    print("MCP code shots: a re-render moved the moment, the tied effect followed, the receipt explained it", flush=True)

    # One undo takes the render and the follow back together: the moment, the movie drawn in parts, the effect and its tie.
    session.edit("undo", steps=1)
    assert moments(session, shot) == [("land", 1.25)], moments(session, shot)
    effect_on_land(session, shot, 1.25)
    explained(receipt(session), 1.375, 1.25)
    back = movie(session, document)
    assert back == in_parts, f"Undo should bring back the movie drawn in parts: {back}, not {in_parts}"
    print("MCP code shots: one undo took the render and the follow back", flush=True)
    # Its project stays open: the focus step that follows, only on CI, puts the session's project in front.


def explained(read, before, after):
    """The receipt: the moment moved, the tied effect moved with it, and neither is an unexplained move or a tie changed."""
    section = read.get("moments") or {}
    assert [(item["moment"], near(item["from"], before), near(item["to"], after)) for item in section.get("moved", [])] \
        == [("land", True, True)], section
    assert [(item["kind"], near(item["shift"], after - before)) for item in section.get("followed", [])] == [("clip", True)], section
    assert not section.get("ties") and not section.get("off_moment") and not section.get("near_moment"), section
    assert not [move for move in read["moves"] if move["track"] == "A1"], read
