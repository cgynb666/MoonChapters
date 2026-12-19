"""Check real CLI output with FFmpeg, ffprobe and three seconds of synthetic silence."""
import json
from fractions import Fraction
from pathlib import Path
import subprocess
from tempfile import TemporaryDirectory

repo = Path(__file__).resolve().parent
with TemporaryDirectory() as tmp:
    root = Path(tmp)
    def run(*args):
        return subprocess.run(args, cwd=root, check=True, stdout=subprocess.PIPE).stdout

    metadata = root / "chapters.ffmeta"
    run("node", str(repo / "chapters.mjs"), "export", "cue",
        str(repo / "examples" / "两段课程.cue"), str(metadata), "--frames", "76,149")
    data = {"version": run("ffmpeg", "-version").decode().splitlines()[0]}
    for target in (metadata, root / "demo.m4b", root / "demo.mka"):
        if target != metadata:
            run("ffmpeg", "-nostdin", "-v", "error", "-f", "lavfi", "-i",
                "anullsrc=r=48000:cl=mono:d=3", "-i", str(metadata),
                "-map", "0:a", "-map_chapters", "1", "-c:a", "aac", str(target))
        chapters = json.loads(run("ffprobe", "-v", "error", "-show_chapters",
                                  "-of", "json", str(target)))["chapters"]
        assert len(chapters) == 2, (target.name, chapters)
        for ch, start, end, title in zip(chapters, [0, 76], [76, 225], ["开场", "例题#1=A;B"]):
            unit = Fraction(ch["time_base"])
            assert ch["tags"]["title"] == title, (target.name, ch)
            # Older MP4 muxers use whole milliseconds. Preserve exact CD
            # frames in our file, then require nearest-tick muxer rounding.
            if target == metadata:
                assert unit == Fraction(1, 75), (target.name, ch)
                tolerance = 0
            else:
                assert 0 < unit <= Fraction(1, 1000), (target.name, ch)
                tolerance = unit / 2
            for field, expected in (("start", start), ("end", end)):
                assert abs(ch[field] * unit - Fraction(expected, 75)) <= tolerance, (target.name, ch, field)
        data[target.name] = chapters
    toc = root / "toc.txt"
    tricky = root / "escapes.ffmeta"
    title = "例题\\路径#1=A;B"
    toc.write_text("00:00 " + title + "\n00:01 第二章\n", encoding="utf-8")
    run("node", str(repo / "chapters.mjs"), "export", "toc", str(toc),
        str(tricky), "--seconds", "2")
    rows = json.loads(run("ffprobe", "-v", "error", "-show_chapters",
                          "-of", "json", str(tricky)))["chapters"]
    assert [row["tags"]["title"] for row in rows] == [title, "第二章"], rows
    data[tricky.name] = rows
    print(json.dumps(data, ensure_ascii=True, indent=2))
