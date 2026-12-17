"""The edit receipt end to end (docs/plans/2026-12-17-edit-receipt.md section 12 item 12): get_timeline changes=true after
seeded defects, through the real MCP helper, on speech-like media (tone bursts as words between measured pauses) with a word
index seeded to match. Every seeded defect must be caught; a split that changes nothing, a relink, a Save As and a save and
reopen must report no change; unknown coverage and spots beyond the cap are reported. PR 2's fixes (section 13): a round that
cut inside a heard word gets the cut moved into the pause, applied through edit_clips apply_fixes (asking first in request
approval, the App's default here), the word is whole again and one undo step takes it back; a stale revision applies nothing.
(A hand edit is not an MCP call: that a fix never touches one is checked on real App objects, scripts/check-edit-receipt.sh.)"""

import hashlib
import json
import math
from pathlib import Path
import shutil
import struct
import subprocess
import wave

# Sentence s (0-2) starts at 0.5, 3.3 or 6.1 s; its word k (0-3) is a 0.3 s burst every 0.5 s: "s<s>w<k>".
WORDS = [(f"s{s}w{k}", start + 0.5 * k, start + 0.5 * k + 0.3) for s, start in enumerate((0.5, 3.3, 6.1)) for k in range(4)]


def bursts(path, frequency, seconds=9.0, rate=48000):
    frames = bytearray()
    for n in range(int(rate * seconds)):
        t = n / rate
        loud = any(start <= t < end for _, start, end in WORDS)
        frames += struct.pack("<h", int(12000 * math.sin(2 * math.pi * frequency * t)) if loud else 0)
    with wave.open(str(path), "wb") as out:
        out.setnchannels(1)
        out.setsampwidth(2)
        out.setframerate(rate)
        out.writeframes(bytes(frames))


def make_receipt_media(folder, ffmpeg):
    def ff(*arguments):
        subprocess.run([str(ffmpeg), "-hide_banner", "-loglevel", "error", "-nostdin", *map(str, arguments)], check=True, timeout=60)
    # PCM in a .mov: no encoder delay shifts a word against the seeded word times.
    for name, colour, frequency in (("talk", "0x2B5D34", 440), ("aside", "0x5D2B34", 330)):
        bursts(folder / f"{name}.wav", frequency)
        ff("-f", "lavfi", "-i", f"color=c={colour}:s=160x90:r=24", "-i", folder / f"{name}.wav", "-t", 9,
           "-c:v", "libx264", "-g", 1, "-pix_fmt", "yuv420p", "-c:a", "pcm_s16le", folder / f"{name}.mov")
    shutil.copy2(folder / "talk.mov", folder / "talk-copy.mov")
    ff("-f", "lavfi", "-i", "sine=frequency=220:sample_rate=48000:duration=6", "-c:a", "pcm_s16le", folder / "music.wav")


def seed_words(project, media):
    """The take's word index next to the project, as the transcriber would have left it (one file per content hash)."""
    digest = hashlib.sha256(media.read_bytes()).hexdigest()
    words = project.parent / "SkyCut" / "Words"
    words.mkdir(parents=True, exist_ok=True)
    entry = {"locale": "en-US", "recognizer": "seeded", "configVersion": 1, "covered": [{"start": 0, "end": 9}],
             "words": [{"text": text, "start": start, "end": end} for text, start, end in WORDS],
             "updatedAt": "2026-12-17T00:00:00Z"}
    (words / f"{digest}.json").write_text(json.dumps({"schema": 1, "hash": digest, "entries": [entry]}))
    return digest


def changes(session, **extra):
    answer = session.edit("get_timeline", changes=True, **extra)
    if "job_id" in answer:
        answer = session.job(answer)["result"]
    return answer


def receipt(session, **extra):
    answer = changes(session, **extra)
    assert "summary" in answer["changes"], answer
    return answer["changes"]


def clips(session, track=None, name=None, start=None):
    """Clips by track, file name and timeline start range ([from, to)), earliest first."""
    timeline = session.edit("get_timeline")
    found = [dict(clip, track=row["track"]) for row in timeline["tracks"] for clip in row["clips"]]
    return sorted((clip for clip in found if (track is None or clip["track"] == track) and (name is None or clip["name"] == name)
                   and (start is None or start[0] <= clip["start"] < start[1])), key=lambda clip: clip["start"])


def nothing(found, why):
    assert found["summary"].startswith("No changes."), f"{why}: {found['summary']}"


def check_edit_receipt(session, work, ffmpeg):
    folder = work / "receipt"
    folder.mkdir()
    make_receipt_media(folder, ffmpeg)
    document = session.new_project(folder, "Receipt")
    session.edit("set_canvas", fps=24)
    digest = seed_words(document, folder / "talk.mov")
    session.edit("add_clips", clips=[{"file": str(folder / "talk.mov"), "track": "V1"}])
    receipt(session)   # from the empty project: everything added; later reads compare from here

    session.edit("split_clip", time=4.5)
    nothing(receipt(session), "a split that changes nothing")

    # Sentence 2 lies between the pauses at 3.05 and 5.95 s: cut there and delete it with a ripple.
    session.edit("split_clip", time=3.05)
    session.edit("split_clip", time=5.95)
    middle = [clip["id"] for clip in clips(session, "V1") if 3.0 < clip["start"] < 5.9]
    session.edit("delete_items", ids=middle, ripple=True)
    deleted = receipt(session)
    assert [passage["text"] for passage in deleted["words"]["lost"]] == ["s1w0 s1w1 s1w2 s1w3"], deleted["words"]
    joins = [cut for cut in deleted["cuts"] if cut["place"] == "between"]
    assert len(joins) == 1 and joins[0]["clean"], deleted["cuts"]

    # The end trimmed inside "s2w2" (7.1-7.4 s of the take).
    session.edit("edit_clip", clip_id=clips(session, "V1")[-1]["id"], source_out=7.2)
    trimmed = receipt(session)
    assert any(word["word"] == "s2w2" and word["state"] == "clipped" for word in trimmed["words"]["clipped"]), trimmed["words"]
    print("MCP edit receipt: a no-op split, a deleted sentence with its clean cut and a cut inside a word passed", flush=True)

    check_fixes(session)
    print("MCP edit receipt: a ready fix applied with the user's yes, the word whole again, one undo step back, a stale revision refused",
          flush=True)

    check_pairs_and_order(session, folder)
    check_spots_and_mute(session, folder)
    check_relink_save_reopen(session, folder, digest)
    print("MCP edit receipt: drift, swap, repeats, unknown words, spots cap, master mute, relink, Save As and reopen passed", flush=True)


def apply_fixes(session, revision):
    """edit_clips apply_fixes as the AI calls it: in request approval it asks first, and the user agrees."""
    arguments = {"project": session.project, "apply_fixes": revision}
    data, error, _ = session.client.call_with_content("edit_clips", arguments)
    if not error and data.get("status") == "needs_confirmation":
        assert data.get("confirm_token") and "fix" in data.get("question", ""), data
        data, error, _ = session.client.call_with_content("edit_clips", dict(arguments, confirm_token=data["confirm_token"]))
    return data, error


def check_fixes(session):
    # The take's last clip cut at 7.3 s, inside "s2w2" (7.1-7.4 s; its midpoint 7.25 s is heard): the cut goes into the pause after.
    last = clips(session, "V1")[-1]["id"]
    session.edit("edit_clip", clip_id=last, source_out=7.3)
    found = receipt(session)
    fixes = found.get("fixes") or {}
    ready = [fix for fix in fixes.get("ready", []) if fix["kind"] == "cut_into_pause" and fix.get("word") == "s2w2"]
    assert len(ready) == 1 and 7.4 <= ready[0]["to"] <= 7.6, found.get("fixes")
    applied, error = apply_fixes(session, fixes["revision"])
    assert not error and [fix["id"] for fix in applied["fixed"]] == [ready[0]["id"]] and applied.get("before_fixes_version"), applied
    whole = receipt(session)
    assert not [word for word in whole["words"]["clipped"] if word["word"] == "s2w2"], whole["words"]
    assert not whole["words"]["lost"] and not whole["words"]["added"], whole["words"]
    session.edit("undo", steps=1)
    assert abs(clips(session, "V1")[-1]["source_out"] - 7.3) < 0.001, "one undo step takes the fix back"
    # A stale revision: the project changed after the read.
    stale = receipt(session)
    session.edit("edit_clip", clip_id=last, source_out=7.2)
    refused, error = apply_fixes(session, (stale.get("fixes") or {}).get("revision", fixes["revision"]))
    assert error and refused.get("status") == "stale_revision", refused
    assert abs(clips(session, "V1")[-1]["source_out"] - 7.2) < 0.001, "a stale revision applies nothing"
    receipt(session)


def check_pairs_and_order(session, folder):
    # A picture moved without its own (separated) sound.
    session.edit("add_clips", clips=[{"file": str(folder / "aside.mov"), "track": "V2", "start": 12, "sound": "separate"}])
    receipt(session)
    session.edit("edit_clip", clip_id=clips(session, track="V2", name="aside")[0]["id"], start=13, alone=True)
    moved = receipt(session)
    assert [finding["status"] for finding in moved["sync"]] == ["drift"], moved["sync"]

    # Two runs of music (no words: unknown) swapped on one track.
    session.edit("add_clips", clips=[{"file": str(folder / "music.wav"), "track": "A1", "source_in": 0, "source_out": 1, "start": 30},
                                     {"file": str(folder / "music.wav"), "track": "A1", "source_in": 2, "source_out": 3, "start": 32}])
    added = receipt(session)
    assert any(item["file"].endswith("music.wav") for item in added["words"]["unknown"]), added["words"]
    first, second = (clip["id"] for clip in clips(session, name="music", start=(30, 40)))
    session.edit("edit_clip", clip_id=first, start=36)
    session.edit("edit_clip", clip_id=second, start=30)
    session.edit("edit_clip", clip_id=first, start=32)
    swapped = receipt(session)
    assert any(change["kind"] == "reordered" for change in swapped["changes"]), swapped["changes"]

    # The same sentence heard twice, then one playback deleted: its words are lost once, at its own time.
    take = str(folder / "talk.mov")
    session.edit("add_clips", clips=[{"file": take, "sound": "only", "track": "A1", "source_in": 0.4, "source_out": 2.4, "start": 40},
                                     {"file": take, "sound": "only", "track": "A1", "source_in": 0.4, "source_out": 2.4, "start": 45}])
    receipt(session)
    session.edit("delete_items", ids=[clips(session, name="talk", start=(40, 41))[0]["id"]])
    repeats = receipt(session)
    lost = repeats["words"]["lost"]
    assert [passage["text"] for passage in lost] == ["s0w0 s0w1 s0w2 s0w3"] and abs(lost[0]["at"]["start"] - 40.1) < 0.05, lost


def check_spots_and_mute(session, folder):
    # Twenty-six short pieces three seconds apart; every other one deleted: thirteen spots, twelve listed.
    music = str(folder / "music.wav")
    session.edit("add_clips", clips=[{"file": music, "track": "A1", "source_in": 0.1 * k, "source_out": 0.1 * k + 1,
                                      "start": 50 + 3 * k} for k in range(26)])
    receipt(session)
    pieces = clips(session, name="music", start=(50, 200))
    session.edit("delete_items", ids=[clip["id"] for clip in pieces[::2]])
    many = receipt(session)
    assert len(many["spots"]) == 12 and many["more_spots"] >= 1, (len(many["spots"]), many["more_spots"])

    session.edit("set_track", track="master", volume_db=-60)
    muted = receipt(session)
    assert any(change["what"] == "master_volume" for change in muted["output"]), muted["output"]
    assert sum(passage["words"] for passage in muted["words"]["lost"]) > 0, muted["words"]
    session.edit("set_track", track="master", volume_db=0)
    receipt(session)


def check_relink_save_reopen(session, folder, digest):
    first = clips(session, "V1")[0]["id"]
    session.edit("edit_clip", clip_id=first, file=str(folder / "talk-copy.mov"))
    nothing(receipt(session), "a relink to a copy of the same file")

    elsewhere = folder / "elsewhere"
    elsewhere.mkdir()
    saved = Path(session.edit("save_project", path=str(elsewhere / "Receipt copy.skycut"))["saved"]).resolve()
    assert (saved.parent / "SkyCut" / "Words" / f"{digest}.json").is_file(), "Save As did not carry the word index"
    nothing(receipt(session), "a Save As")

    session.edit("close_project")
    session.project = session.call("open_project", path=str(saved))["project"]
    assert changes(session)["changes"]["status"] == "no_baseline", "a reopened document starts without a baseline"
    edited = session.edit("edit_clip", clip_id=clips(session, "V1")[0]["id"], opacity=0.5)
    version = edited["before_round_version"]["id"]
    session.edit("undo", steps=1)
    nothing(receipt(session, since=version), "a save and reopen, compared with the version saved from it")
