"""Code shots end to end (docs/plans/2026-12-18-code-shots.md section 15, docs/architecture/code-shots.md): through the real MCP
helper, a page that names a moment is rendered; an effect lands on that moment with add_clips follow and is tied to it; part of the
shot is drawn again with set_motion range (only frames from the moment on, the earlier frames kept byte for byte, the seams checked);
the edit receipt (get_timeline changes=true) says only those seconds changed; a whole render then moves the moment, the effect follows
it in the same step, and the receipt explains the move instead of reporting it; one undo takes the render and the follow back."""

import subprocess

from edit_receipt import clips, receipt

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
    assert all(item["passed"] for item in result.get("checks", [])), result
    return result


def near(a, b, within=0.002):
    return abs(a - b) <= within


def check_code_shots(session, work, ffmpeg):
    folder = work / "shots"
    folder.mkdir()
    subprocess.run([str(ffmpeg), "-hide_banner", "-loglevel", "error", "-nostdin", "-f", "lavfi", "-i",
                    "sine=frequency=880:sample_rate=48000:duration=0.4", "-c:a", "pcm_s16le", str(folder / "whoosh.wav")],
                   check=True, timeout=60)
    session.new_project(folder, "Shots")
    session.edit("set_canvas", fps=24)

    # The shot on V2 at 1 s: "land" at 0.25 s of the page, 1.25 s on the timeline.
    made = render(session, name="Glass", page=PAGE, duration=0.5, at=1, track="V2", fields=FIELDS,
                  parameters={"early": "#c0392b", "late": "#2c3e8f", "land": 0.25})
    shot = made["clip_id"]
    assert [moment["name"] for moment in made.get("moments", [])] == ["land"], made
    timeline = session.edit("get_timeline")
    motion = next(clip for row in timeline["tracks"] for clip in row["clips"] if clip["id"] == shot)
    assert [(moment["name"], moment.get("at")) for moment in motion["web_motion"]["moments"]] == [("land", 1.25)], motion

    # The effect lands on "land" and is tied to it.
    session.edit("add_clips", clips=[{"file": str(folder / "whoosh.wav"), "track": "A1", "follow": f"{shot}.land"}])
    effect, = clips(session, track="A1", name="whoosh")
    assert near(effect["start"], 1.25) and effect.get("follows") == f"{shot}.land", effect
    receipt(session)   # the baseline: what the next reads compare with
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
    print("MCP code shots: a part render drew only its range, and the receipt says only those seconds changed", flush=True)

    # A whole render that moves "land" to 0.375 s: the effect follows it in the same step; the receipt explains the move.
    moved = render(session, clip_id=shot, parameters={"land": 0.375})
    assert "part" not in moved, moved
    effect, = clips(session, track="A1", name="whoosh")
    assert near(effect["start"], 1.375), effect
    followed = receipt(session)
    section = followed.get("moments") or {}
    assert [(item["moment"], near(item["from"], 1.25), near(item["to"], 1.375)) for item in section.get("moved", [])] \
        == [("land", True, True)], section
    assert [(item["kind"], near(item["shift"], 0.125)) for item in section.get("followed", [])] == [("clip", True)], section
    assert not section.get("off_moment") and not [move for move in followed["moves"] if move["track"] == "A1"], followed
    print("MCP code shots: a re-render moved the moment, the tied effect followed, the receipt explained it", flush=True)

    # One undo takes the render and the follow back together.
    session.edit("undo", steps=1)
    effect, = clips(session, track="A1", name="whoosh")
    assert near(effect["start"], 1.25), effect
    session.edit("close_project")
    print("MCP code shots: one undo took the render and the follow back", flush=True)
