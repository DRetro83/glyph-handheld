"""glyph_retro - the consoles of glyph-retro, and your games in ~/Games/roms for Arcade.

SYSTEMS is used by glyph-retro (which emulator) and by Arcade (glyph-games). The rest is Arcade's:
library() lists the games, covers come from thumbnails.libretro.com by name, and times.json keeps
when and how long you played. Nothing here touches Lutris or the games' own files.
"""
import json
import lzma
import os
import queue
import re
import shutil
import subprocess
import threading
import time
import unicodedata
import urllib.error
import urllib.parse
import urllib.request
import zlib
from pathlib import Path

HOME = Path.home()
GAMES = HOME / "Games"
ROMS = GAMES / "roms"
DATA = Path(os.environ.get("XDG_DATA_HOME") or HOME / ".local/share") / "glyph-games"
CACHE = Path(os.environ.get("XDG_CACHE_HOME") or HOME / ".cache") / "glyph-games" / "covers"
TIMES = DATA / "retro.json"
THUMBS = os.environ.get("GLYPH_THUMBS_URL") or "https://thumbnails.libretro.com"

# folder -> (console, core, file names, RetroArch's name of the console); in the order Arcade shows them
SYSTEMS = {
    "nes": ("NES", "nestopia", "nes fds unf unif", "Nintendo - Nintendo Entertainment System"),
    "snes": ("Super Nintendo", "snes9x", "sfc smc swc fig bs st", "Nintendo - Super Nintendo Entertainment System"),
    "gb": ("Game Boy", "gambatte", "gb dmg", "Nintendo - Game Boy"),
    "gbc": ("Game Boy Color", "gambatte", "gbc", "Nintendo - Game Boy Color"),
    "gba": ("Game Boy Advance", "mgba", "gba", "Nintendo - Game Boy Advance"),
    "megadrive": ("Mega Drive", "genesis_plus_gx", "md gen smd 68k bin", "Sega - Mega Drive - Genesis"),
    "psx": ("PlayStation", "pcsx_rearmed", "m3u cue chd pbp ccd iso img bin", "Sony - PlayStation"),
    "n64": ("Nintendo 64", "mupen64plus_next", "n64 z64 v64", "Nintendo - Nintendo 64"),
    "psp": ("PSP", "ppsspp", "iso cso chd pbp", "Sony - PlayStation Portable"),
}
PACKED = ("zip", "7z")
PICS = ("png", "jpg", "jpeg", "webp")
TAGS = re.compile(r"\s*[(\[][^()\[\]]*[)\]]")


# ---------- your games ----------
def in_sheet(f):
    """The files a .cue, .m3u or .ccd stands for: they are not games of their own."""
    low = f.suffix.lower()
    if low == ".ccd":
        return {f.with_suffix(s).name.lower() for s in (".img", ".bin", ".sub")}
    try:
        text = f.read_text(errors="replace")[:200000]
    except OSError:
        return set()
    if low == ".cue":
        names = [a or b for a, b in re.findall(r'^\s*FILE\s+(?:"([^"]+)"|(\S+))', text, re.M | re.I)]
    else:
        names = [x.strip() for x in text.splitlines() if x.strip() and not x.startswith("#")]
    return {re.split(r"[\\/]", n)[-1].lower() for n in names}


def title(stem, tags=False):
    """"Legend of X, The - Y (Europe) (Rev 1)" -> "The Legend of X - Y"; a disc's number stays."""
    disc = re.search(r"\((Dis[ck] [^)]*)\)", stem, re.I)
    name = stem if tags else TAGS.sub("", stem)
    name = re.sub(r"^(.*?), (The|A|An|Les?|La|Die|Der|Das|De|Het)(?= - |$)", r"\2 \1", name.replace("_", " "))
    name = re.sub(r"\s+", " ", name).strip() or stem
    return f"{name} ({disc.group(1)})" if disc and not tags else name


def number(rel):
    """Arcade's number for a game: always the same for the same file, and below every number of Lutris
    (those are above 0; games Lutris only knows from a shop are just below 0)."""
    return -(1 << 32) - zlib.crc32(rel.encode("utf-8", "surrogateescape"))


def library():
    """[{"id", "system", "name", "file", "rel"}] of what is in the folders now."""
    out = []
    for s, (_, _, exts, _) in SYSTEMS.items():
        exts, found, hidden = exts.split(), [], set()
        for d, dirs, files in os.walk(ROMS / s, followlinks=True):
            dirs[:] = sorted(x for x in dirs if not x.startswith("."))
            here = Path(d)
            for n in sorted(files):
                e = n.rsplit(".", 1)[-1].lower() if "." in n else ""
                if n.startswith(".") or e not in exts and e not in PACKED:
                    continue
                f = here / n
                if e in ("cue", "m3u", "ccd"):
                    hidden |= {(d, x) for x in in_sheet(f)}
                    if e == "m3u":        # its discs may lie in a folder below
                        hidden |= {(str(p), x) for x in in_sheet(f) for p in here.iterdir() if p.is_dir()}
                found.append(f)
        found = [f for f in found if (str(f.parent), f.name.lower()) not in hidden]
        names = [title(f.stem) for f in found]
        for f, n in zip(found, names):
            rel = str(f.relative_to(ROMS))
            out.append({"id": number(rel), "system": s, "file": str(f), "rel": rel,
                        "name": n if names.count(n) == 1 else title(f.stem, True)})
    return out


# ---------- when you played ----------
_times = threading.Lock()


def times():
    try:
        d = json.loads(TIMES.read_text())
        return d if isinstance(d, dict) else {}
    except (OSError, ValueError):
        return {}


def played(rel, secs, start=False):
    """Remember it: {"last": when it was started, "secs": all the time together}."""
    with _times:
        d = times()
        g = d.setdefault(rel, {"last": 0, "secs": 0})
        if start:
            g["last"] = int(time.time())
        g["secs"] = round(g.get("secs", 0) + secs)
        try:
            DATA.mkdir(parents=True, exist_ok=True)
            tmp = TIMES.with_suffix(".tmp")
            tmp.write_text(json.dumps(d, indent=1))
            tmp.replace(TIMES)
        except OSError:
            pass


# ---------- which game runs ----------
def running(proc="/proc"):
    """{file: pid} of the games RetroArch has open now."""
    out = {}
    for d in os.listdir(proc):
        if d.isdigit():
            try:
                with open(f"{proc}/{d}/cmdline", "rb") as fh:
                    a = fh.read().split(b"\0")
            except OSError:
                continue
            if a[0].rsplit(b"/", 1)[-1] == b"retroarch" and b"-L" in a[:-2]:
                out[os.fsdecode(a[a.index(b"-L") + 2])] = int(d)
    return out


# ---------- covers ----------
_names = {}         # system -> {key: [full names]}
_queue = queue.Queue()
_asked = set()
NEW = {"n": 0}      # how many covers came: Arcade's page looks again when it changes
_worker = threading.Lock()


def words(name):
    s = unicodedata.normalize("NFKD", TAGS.sub("", name)).encode("ascii", "ignore").decode().lower()
    s = re.sub(r"['.`]", "", s)
    return [w for w in re.split(r"[^a-z0-9]+", s) if w and w not in ("the", "a", "an", "and")]


def cover_names(system):
    """The covers RetroArch's server has for a console (the list came with the package)."""
    if not _names:
        for base in (Path(__file__).resolve().parents[2] / "share", Path("/usr/share")):
            f = base / "glyph-games" / "covers.txt.xz"
            if f.is_file():
                with lzma.open(f, "rt", encoding="utf-8") as fh:
                    for line in fh:
                        s, _, n = line.rstrip("\n").partition("\t")
                        _names.setdefault(s, {}).setdefault("".join(words(n)), []).append(n)
                break
        _names.setdefault("", {})
    return _names.get(system, {})


def best(names, stem):
    """Of the same game: the one with the same region, else Europe, World, USA; no betas or reissues."""
    mine = set(re.findall(r"[a-z0-9]+", " ".join(TAGS.findall(stem)).lower()))

    def score(n):
        t = " ".join(TAGS.findall(n)).lower()
        has = set(re.findall(r"[a-z0-9]+", t))
        return (n != stem, bool(re.search(r"beta|proto|demo|virtual console|switch online|promo|pirate|unl|hack|aftermarket|collection", t)),
                -len(mine & has), not has & {"europe", "world"}, "usa" not in has, len(n), n)
    return min(names, key=score)


def cover_name(system, stem):
    """The cover for a file name, or None. Exactly this game, else the one title that has all its words
    ("Zelda Ocarina of Time" is "Legend of Zelda, The - Ocarina of Time"); numbers must be the same."""
    known = cover_names(system)
    w = words(title(stem))
    if not w:
        return None
    if "".join(w) in known:
        return best(known["".join(w)], stem)
    if len(w) < 2:
        return None
    mine, hits = set(w), []
    digits = {x for x in mine if x.isdigit()}
    for names in known.values():
        c = set(words(names[0]))
        if mine <= c and digits == {x for x in c if x.isdigit()}:
            hits.append((len(c - mine), names))
    hits.sort(key=lambda x: x[0])
    if not hits or hits[0][0] > 4 or len(hits) > 1 and hits[1][0] == hits[0][0]:
        return None
    return best(hits[0][1], stem)


def cover(g):
    """The picture of a game that is on the card: your own next to it (same name), or the one that
    was downloaded. Not there yet: it is asked for, and None."""
    f = Path(g["file"])
    for e in PICS:
        if f.with_suffix("." + e).is_file():
            return f.with_suffix("." + e)
    pic = CACHE / g["system"] / (f.stem + ".png")
    if pic.is_file():
        return pic
    if str(pic) not in _asked:
        _asked.add(str(pic))
        _queue.put((g["system"], f.stem, pic))
        if _worker.acquire(blocking=False):
            threading.Thread(target=_download, daemon=True).start()
    return None


def _get(system, name):
    url = f"{THUMBS}/{urllib.parse.quote(SYSTEMS[system][3])}/Named_Boxarts/{urllib.parse.quote(name)}.png"
    rq = urllib.request.Request(url, headers={"User-Agent": "glyph-games (Glyph handheld)"})
    with urllib.request.urlopen(rq, timeout=20) as r:
        return r.read(8_000_000)


def _download():
    fails = 0
    while True:
        system, stem, pic = _queue.get()
        none = pic.with_suffix(".none")          # looked for and not there: again after a month
        try:
            if none.is_file() and time.time() - none.stat().st_mtime < 30 * 86400:
                continue
            name = cover_name(system, stem)
            data = b""
            if name:
                try:
                    data = _get(system, name)
                    if data[:4] != b"\x89PNG" and len(data) < 300:      # a link to another picture
                        data = _get(system, Path(data.decode("utf-8", "replace").strip()).stem)
                except urllib.error.HTTPError as e:
                    if e.code != 404:
                        raise
            pic.parent.mkdir(parents=True, exist_ok=True)
            if data[:4] == b"\x89PNG":
                tmp = pic.with_suffix(".tmp")
                tmp.write_bytes(data)
                tmp.replace(pic)
                none.unlink(missing_ok=True)
                NEW["n"] += 1
            else:
                none.write_text("")
            fails = 0
        except (OSError, ValueError):
            _asked.discard(str(pic))             # no internet: asked again at the next look
            fails += 1
            if fails > 3:
                time.sleep(60)
                fails = 0


# ---------- start ----------
def start(g, log):
    """glyph-retro with this game. Another one that is open closes first (RetroArch saves on the way out)."""
    exe = shutil.which("glyph-retro")
    if not exe:
        return None
    for f, pid in running().items():
        if f == g["file"]:
            return pid
        try:
            os.kill(pid, 15)
        except OSError:
            pass
    end = time.monotonic() + 6
    while running() and time.monotonic() < end:
        time.sleep(.2)
    return subprocess.Popen([exe, g["file"]], stdin=subprocess.DEVNULL, stdout=log, stderr=subprocess.STDOUT,
                            start_new_session=True)
