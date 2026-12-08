"""Score the cheap public signals over the whole library, against the Mac database's truth.

The public values PhotoKit gives (addedDate - creationDate, Live Photo, original filename,
shared-album source) equal these database columns, checked on the spike album (100 of 100).
Only photos with a location count: the others place nothing. Prints counts only.
Usage: python -I score_library.py <Photos.sqlite copy> [since_year]
"""

import re
import sqlite3
import sys
from collections import Counter, defaultdict

QUERY = """
SELECT aa.ZIMPORTEDBYBUNDLEIDENTIFIER, aa.ZIMPORTEDBY, a.ZADDEDDATE - a.ZDATECREATED,
       a.ZKINDSUBTYPE, aa.ZORIGINALFILENAME, COALESCE(a.ZSAVEDASSETTYPE,0)
FROM ZASSET a JOIN ZADDITIONALASSETATTRIBUTES aa ON aa.ZASSET = a.Z_PK
WHERE a.ZTRASHEDSTATE = 0 AND a.ZKIND = 0 AND a.ZLATITUDE > -180
  AND CAST(strftime('%Y', a.ZDATECREATED + 978307200, 'unixepoch') AS INT) >= ?"""

IMG = re.compile(r"^IMG_\d{4}\.(HEIC|heic|JPG|jpg|JPEG|jpeg|DNG)$")


def truth(b, ib, saved):
    """Where a photo came from, as the Mac database records it."""
    if saved == 4:
        return "shared-album"
    if b == "com.apple.camera" or (b is None and ib in (1, 2)):
        return "own-camera"
    if b == "com.apple.sharingd":
        return "airdrop"
    if b and b.startswith("com.facebook.stella"):
        return "glasses"
    if b in ("ph.telegra.Telegraph",):
        return "telegram"
    if b and "whatsapp" in b:
        return "whatsapp"
    if b in ("com.apple.MobileSMS", "com.apple.camera.CameraMessagesApp"):
        return "messages"
    if b and b.startswith("com.dji"):
        return "drone"
    return "other"


def fresh(d, limit=60):
    return d is not None and 0 <= d < limit


def camera_name(fn):
    return bool(IMG.match(fn or ""))


RULES = {
    "added<60s": lambda d, live, fn: fresh(d),
    "added<60s+IMG": lambda d, live, fn: fresh(d) and camera_name(fn),
    "added<60s+IMG+live": lambda d, live, fn: fresh(d) and camera_name(fn) and live,
    "added<10s+IMG": lambda d, live, fn: fresh(d, 10) and camera_name(fn),
}


def main():
    con = sqlite3.connect(f"file:{sys.argv[1]}?mode=ro", uri=True)
    since = int(sys.argv[2]) if len(sys.argv) > 2 else 2024
    tot = Counter()
    passed = defaultdict(Counter)
    for b, ib, d, sub, fn, saved in con.execute(QUERY, (since,)):
        t = truth(b, ib, saved)
        tot[t] += 1
        for name, rule in RULES.items():
            if saved != 4 and rule(d, sub == 2, fn):
                passed[name][t] += 1
    counts = ", ".join(f"{k} {v}" for k, v in tot.most_common())
    print(f"photos with a location, {since}+: {counts}")
    own_total = tot["own-camera"]
    for name in RULES:
        c = passed[name]
        own = c["own-camera"]
        others = [(k, v) for k, v in c.most_common() if k != "own-camera"]
        let_in = ", ".join(f"{k} {v}/{tot[k]}" for k, v in others)
        print(f"\n{name}: own-camera kept {own}/{own_total} "
              f"({100 * own / max(1, own_total):.1f}%), "
              f"others let in {sum(v for _, v in others)}: {let_in}")


if __name__ == "__main__":
    main()
