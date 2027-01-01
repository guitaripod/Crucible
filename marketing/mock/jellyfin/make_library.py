"""Writes the fictional library of `library.py` as folders a real Jellyfin or Emby server reads: a film or episode per file, as
long as the mock says, with its details in an NFO and its pictures beside it.

    python3 marketing/mock/jellyfin/make_library.py DIRECTORY [--subtitles]

Every file is a loop of one small clip, so the whole library is under two gigabytes. With `--subtitles` it holds two films more, and
texts beside a third, for the tests of subtitles: the pictures and counts the other tests know are those without them."""
import concurrent.futures
import os
import pathlib
import shutil
import subprocess
import sys
from xml.sax.saxutils import escape

HERE = pathlib.Path(__file__).resolve().parent
sys.path.insert(0, str(HERE.parent))
import library  # noqa: E402

ASSETS = HERE.parent / "assets"
FOLDERS = {1: "Movies", 2: "TV Shows", 3: "Documentaries", 7: "Clips"}


def base_clip(target):
    """Two minutes of a turning picture with a silent sound track, small enough to loop for hours."""
    subprocess.run(["ffmpeg", "-v", "error", "-y", "-f", "lavfi", "-i", "gradients=s=640x360:r=4:c0=0x0b2e4a:c1=0x7a2f5d:speed=0.01:d=120",
                    "-f", "lavfi", "-i", "anullsrc=r=48000:cl=stereo", "-t", "120", "-c:v", "libx264", "-preset", "veryslow", "-crf", "34",
                    "-g", "40", "-pix_fmt", "yuv420p", "-c:a", "aac", "-b:a", "8k", "-movflags", "+faststart", str(target)], check=True)


def write_film(base, target, seconds):
    if target.exists():
        return
    target.parent.mkdir(parents=True, exist_ok=True)
    subprocess.run(["ffmpeg", "-v", "error", "-y", "-stream_loop", "-1", "-i", str(base), "-t", str(seconds), "-c", "copy", "-movflags", "+faststart",
                    str(target)], check=True)


SPOKEN = {"eng": "The tide keeps its own hours.", "fin": "Äänet vaimenevat ja yö jää."}


def spoken(language):
    """Twenty minutes of a line every five seconds that says which one it is: line n begins at second 5n - 4 and stands for four."""
    def clock(seconds):
        return f"00:{seconds // 60:02d}:{seconds % 60:02d},000"
    return "".join(f"{n}\n{clock(5 * n - 4)} --> {clock(5 * n)}\n{SPOKEN[language]} {n}\n\n" for n in range(1, 241))


def signs():
    """The same twenty minutes of a yellow sign at the top of the picture, as a styled subtitle."""
    head = ("[Script Info]\nScriptType: v4.00+\nPlayResX: 1280\nPlayResY: 720\n\n[V4+ Styles]\n"
            "Format: Name, Fontname, Fontsize, PrimaryColour, OutlineColour, BackColour, BorderStyle, Outline, Shadow, Alignment, MarginL, MarginR, MarginV\n"
            "Style: Default,Noto Sans,48,&H0000D7FF,&H00000000,&H64000000,1,2,1,2,40,40,40\n\n"
            "[Events]\nFormat: Layer, Start, End, Style, Text\n")
    def clock(seconds):
        return f"0:{seconds // 60:02d}:{seconds % 60:02d}.00"
    return head + "".join(f"Dialogue: 0,{clock(5 * n - 4)},{clock(5 * n)},Default,{{\\pos(640,120)}}A sign placed at the top {n}\n" for n in range(1, 241))


def write_subtitles(base, films):
    """Every way a film carries its subtitles: beside the file, inside an MKV with a styled one, and inside an MP4."""
    beside = films / "Undertow (2019)"
    (beside / "Undertow (2019).en.srt").write_text(spoken("eng"))
    (beside / "Undertow (2019).fi.sdh.srt").write_text(spoken("fin"))
    texts = films.parent / ".subtitles"
    texts.mkdir(exist_ok=True)
    for name, text in (("eng.srt", spoken("eng")), ("fin.srt", spoken("fin")), ("signs.ass", signs())):
        (texts / name).write_text(text)
    for name, ending, codec, files in (("Zephyr Lane (2020)", "mkv", "copy", ("eng.srt", "fin.srt", "signs.ass")), ("Quarry Road (2019)", "mp4", "mov_text", ("eng.srt", "fin.srt"))):
        (films / name).mkdir(exist_ok=True)
        command = ["ffmpeg", "-v", "error", "-y", "-stream_loop", "-1", "-i", str(base)]
        for file in files:
            command += ["-i", str(texts / file)]
        command += ["-map", "0:v", "-map", "0:a"]
        for order, file in enumerate(files):
            command += ["-map", str(order + 1), f"-metadata:s:s:{order}", "language=" + ("fin" if file.startswith("fin") else "eng")]
        if "signs.ass" in files:
            command += ["-metadata:s:s:2", "title=Signs", "-disposition:s:2", "forced"]
        subprocess.run(command + ["-t", "7560", "-c", "copy", "-c:s", codec, str(films / name / f"{name}.{ending}")], check=True)


def picture(name, target):
    source = ASSETS / name
    if source.exists():
        target.parent.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(source, target)


def safe(title):
    return "".join("-" if c in '/\\:*?"<>|' else c for c in title).strip(" .")


def nfo(kind, item, extra=""):
    """The details of `item` in the form Kodi, Jellyfin and Emby share."""
    def line(tag, value):
        return f"  <{tag}>{escape(str(value))}</{tag}>\n" if value not in (None, "") else ""
    key = item["ratingKey"]
    body = line("title", item["title"]) + line("plot", item.get("summary")) + line("year", item.get("year")) + line("tagline", item.get("tagline"))
    body += line("mpaa", item.get("contentRating")) + line("premiered", item.get("originallyAvailableAt")) + line("aired", item.get("originallyAvailableAt"))
    body += line("rating", item.get("audienceRating")) + line("criticrating", int(item["rating"] * 10) if item.get("rating") else None)
    body += line("studio", item.get("studio")) + "".join(line("genre", g) for g in item.get("_genres", []))
    body += "".join(line("director", d) for d in item.get("_directors", [])) + "".join(line("credits", w) for w in item.get("_writers", []))
    for order, (name, role) in enumerate(item.get("_cast", [])):
        body += f"  <actor>\n    <name>{escape(name)}</name>\n    <role>{escape(role)}</role>\n    <type>Actor</type>\n    <sortorder>{order}</sortorder>\n  </actor>\n"
    body += f'  <uniqueid type="imdb" default="true">tt99{key}</uniqueid>\n  <uniqueid type="tmdb">{990000 + int(key)}</uniqueid>\n  <lockdata>true</lockdata>\n'
    return f'<?xml version="1.0" encoding="utf-8" standalone="yes"?>\n<{kind}>\n{body}{extra}</{kind}>\n'


def main():
    root = pathlib.Path(sys.argv[1]).resolve()
    root.mkdir(parents=True, exist_ok=True)
    base = root / ".base.mp4"
    if not base.exists():
        base_clip(base)
    items = library.Library().items
    jobs = []
    for item in items.values():
        folder, key = FOLDERS.get(item.get("librarySectionID")), item["ratingKey"]
        if item["type"] == "movie" and folder:
            name = f"{safe(item['title'])} ({item['year']})" if item.get("year") else safe(item["title"])
            place = root / folder / name
            jobs.append((place / f"{name}.mp4", item["duration"] / 1000))
            place.mkdir(parents=True, exist_ok=True)
            (place / "movie.nfo").write_text(nfo("movie", item))
            picture(f"poster_{key}.jpg", place / "poster.jpg")
            picture(f"backdrop_{key}.jpg", place / "fanart.jpg")
            picture(f"logo_{key}.png", place / "logo.png")
        elif item["type"] == "show":
            place = root / folder / f"{safe(item['title'])} ({item['year']})"
            place.mkdir(parents=True, exist_ok=True)
            (place / "tvshow.nfo").write_text(nfo("tvshow", item))
            picture(f"poster_{key}.jpg", place / "poster.jpg")
            picture(f"backdrop_{key}.jpg", place / "fanart.jpg")
            picture(f"logo_{key}.png", place / "logo.png")
        elif item["type"] == "season":
            show = items[item["parentRatingKey"]]
            place = root / folder / f"{safe(show['title'])} ({show['year']})"
            picture(f"poster_{key}.jpg", place / f"season{item['index']:02d}-poster.jpg")
        elif item["type"] == "episode":
            show = items[item["grandparentRatingKey"]]
            code = f"S{item['parentIndex']:02d}E{item['index']:02d}"
            place = root / folder / f"{safe(show['title'])} ({show['year']})" / f"Season {item['parentIndex']:02d}"
            place.mkdir(parents=True, exist_ok=True)
            name = f"{safe(show['title'])} {code}"
            jobs.append((place / f"{name}.mp4", item["duration"] / 1000))
            (place / f"{name}.nfo").write_text(nfo("episodedetails", item, f"  <season>{item['parentIndex']}</season>\n  <episode>{item['index']}</episode>\n"))
            picture(f"still_{key}.jpg", place / f"{name}-thumb.jpg")
    with concurrent.futures.ThreadPoolExecutor(8) as pool:
        for job in [pool.submit(write_film, base, target, seconds) for target, seconds in jobs]:
            job.result()
    if "--subtitles" in sys.argv:
        write_subtitles(base, root / "Movies")
    print(f"{len(jobs)} files under {root}")


if __name__ == "__main__":
    main()
