"""Clean up the reference cut's rendered motion as an AI does when the person asks for space, then have it rendered again."""

from pathlib import Path

from mix_export import near
from reference_edits import read
from reference_output import HEIGHT, WIDTH, patch, pixels

AT = 3.625  # the ink plate is on screen
POINT = (52, 42)


def check_motion_cleanup(session, work, ffmpeg, document):
    folder = document.parent / "SkyCut/Motion"

    def files(suffix):
        return sorted(path.name for path in folder.glob(f"*{suffix}"))

    before = read(session)
    movies = files(".mov")
    assert movies and "motions_without_picture" not in before, (movies, before.get("motions_without_picture"))

    # The versions step left a file beside the film that isn't a project (Existing.skycut): nobody can say what it uses.
    call = {"action": "clean_motion", "project": session.project}
    stranger = document.with_name("Existing.skycut")
    unread, error = session.client.call("manage_files", call)
    assert error and stranger.name in str(unread) and files(".mov") == movies, unread
    stranger.unlink()
    # ...and the film from before its Save As uses the same movie, so it stays unless the person says both.
    kept = session.call("manage_files", **call)
    assert kept["deleted_movies"] == 0 and "include_other_projects=true" in kept["note"] and files(".mov") == movies, kept
    call["include_other_projects"] = True

    # The App's default is asking: the question has the facts, and nothing goes before the yes.
    ask, error = session.client.call("manage_files", call)
    assert not error and ask["status"] == "needs_confirmation", ask
    assert "rendered motion movie" in ask["question"] and "for good" in ask["question"] and "That frees 1 MB" in ask["question"], ask["question"]
    assert files(".mov") == movies, "The movies went before anybody said yes"
    done = session.call("manage_files", confirm_token=ask["confirm_token"], **call)
    assert done["deleted_movies"] == len(movies) and not files(".mov") and files(".cleaned"), (done, files(""))

    # Everything but the picture is there; the AI is told what is missing and what helps, and an export doesn't leave a hole.
    cleaned = read(session)
    assert cleaned["tracks"] == before["tracks"] and cleaned["motions_without_picture"]["why"] == "cleaned_up", cleaned.get("motions_without_picture")
    seen, _ = session.look(time=AT, size="small")
    assert len(seen["motions_without_picture"]["clips"]) == 1, seen.get("motions_without_picture")
    again = work / "Reference again.mp4"
    export = {"project": session.project, "path": str(again), "encoder": "software", "quality": "high"}
    refused, error = session.client.call("export_video", export)
    assert error and "restore=true" in str(refused) and not again.exists(), refused

    restored = session.edit("set_motion", restore=True)
    if restored["status"] != "done":
        restored = session.job(restored)
    assert restored["restored"] == 1 and restored["still_without_picture"] == 0, restored
    assert files(".mov") == movies and not files(".cleaned"), files("")
    after = read(session)
    assert after["tracks"] == before["tracks"] and "motions_without_picture" not in after, after.get("motions_without_picture")
    finished = session.job(session.call("export_video", **export))
    assert Path(finished["path"]).resolve() == again.resolve(), finished

    first, second = (pixels(ffmpeg, "-ss", f"{AT:.6f}", "-i", movie) for movie in (work / "Reference.mp4", again))
    assert len(first) == len(second) == WIDTH * HEIGHT * 3
    for old, new in zip(patch(first, *POINT), patch(second, *POINT)):
        near(new, old, 2, "the rendered-again motion in the exported film")
    print("MCP motion clean-up passed: asked, deleted, refused an export, rendered again, same picture exported", flush=True)
