"""Score the cheap public signals over the whole library, against the Mac database's truth.

The public values PhotoKit gives (addedDate - creationDate, Live Photo, original filename,
shared-album source) equal these database columns, checked on the spike album (100 of 100).
Only photos with a location count: the others place nothing. Prints counts only.
Usage: python -I library_rule.py <Photos.sqlite copy> [since_year]
"""
import re, sqlite3, sys
from collections import Counter, defaultdict
con = sqlite3.connect(f"file:{sys.argv[1]}?mode=ro", uri=True)
since = int(sys.argv[2]) if len(sys.argv) > 2 else 2024
rows = con.execute("""
SELECT aa.ZIMPORTEDBYBUNDLEIDENTIFIER, aa.ZIMPORTEDBY, a.ZADDEDDATE - a.ZDATECREATED,
       a.ZKINDSUBTYPE, aa.ZORIGINALFILENAME, COALESCE(a.ZSAVEDASSETTYPE,0)
FROM ZASSET a JOIN ZADDITIONALASSETATTRIBUTES aa ON aa.ZASSET = a.Z_PK
WHERE a.ZTRASHEDSTATE = 0 AND a.ZKIND = 0 AND a.ZLATITUDE > -180
  AND CAST(strftime('%Y', a.ZDATECREATED + 978307200, 'unixepoch') AS INT) >= ?""", (since,)).fetchall()

def truth(b, ib, saved):
    if saved == 4: return "shared-album"
    if b == "com.apple.camera" or (b is None and ib in (1, 2)): return "own-camera"
    if b == "com.apple.sharingd": return "airdrop"
    if b and b.startswith("com.facebook.stella"): return "glasses"
    if b in ("ph.telegra.Telegraph",): return "telegram"
    if b and "whatsapp" in b: return "whatsapp"
    if b in ("com.apple.MobileSMS", "com.apple.camera.CameraMessagesApp"): return "messages"
    if b and b.startswith("com.dji"): return "drone"
    return "other:" + (b or f"none/{ib}")

IMG = re.compile(r"^IMG_\d{4}\.(HEIC|heic|JPG|jpg|JPEG|jpeg|DNG)$")
rules = {
    "added<60s": lambda d, live, fn, s: d is not None and 0 <= d < 60,
    "added<60s+IMG": lambda d, live, fn, s: d is not None and 0 <= d < 60 and bool(IMG.match(fn or "")),
    "added<60s+IMG+live": lambda d, live, fn, s: d is not None and 0 <= d < 60 and bool(IMG.match(fn or "")) and live,
    "added<10s+IMG": lambda d, live, fn, s: d is not None and 0 <= d < 10 and bool(IMG.match(fn or "")),
}
tot = Counter(); passed = defaultdict(Counter)
for b, ib, d, sub, fn, saved in rows:
    t = truth(b, ib, saved)
    if t.startswith("other:"): t = "other"
    tot[t] += 1
    for name, f in rules.items():
        if saved != 4 and f(d, sub == 2, fn, saved): passed[name][t] += 1
print(f"photos with a location, {since}+: " + ", ".join(f"{k} {v}" for k, v in tot.most_common()))
for name in rules:
    c = passed[name]; own = c["own-camera"]; fp = sum(v for k, v in c.items() if k != "own-camera")
    print(f"\n{name}: own-camera kept {own}/{tot['own-camera']} ({100*own/max(1,tot['own-camera']):.1f}%), "
          f"others let in {fp}: " + ", ".join(f"{k} {v}/{tot[k]}" for k, v in c.most_common() if k != "own-camera"))
