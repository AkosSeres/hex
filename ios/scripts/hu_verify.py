import itertools
import runpy
import struct
import sys
from collections import Counter
from pathlib import Path

if not __debug__:
    raise RuntimeError("Run without -O")
p = Path(sys.argv[1])
s = Path(__file__).resolve().parent
b = (p / "hu.hextm").read_bytes()
magic, version, n, k, z, l, lang = struct.unpack_from("<4s5I4s", b)
assert (magic, version, lang) == (b"HXTM", 3, b"hu\0\0")
abc = [""] + [chr(struct.unpack_from("<I", b, 28 + 8 * i)[0]) for i in range(l)]
o = 28 + 8 * l
index = struct.unpack_from(f"<{n + 1}I", b, o)
u = o + 4 * (n + 1)
r = (u + n + 3) & ~3
rows = struct.unpack_from(f"<{n + 1}I", b, r)
t = r + 4 * (n + 1)
targets = struct.unpack_from(f"<{k}I", b, t)
costs = t + 4 * k
assert costs + k + z == len(b) and rows[-1] == k and index[-1] == z
words = [
    "".join(abc[x] for x in b[costs + k + a : costs + k + c])
    for a, c in itertools.pairwise(index)
]
assert words == sorted(set(words)) == (p / "hu.words").read_text().splitlines()
for a, c in itertools.pairwise(rows):
    assert (
        a <= c
        and all(x < n for x in targets[a:c])
        and tuple(sorted(set(targets[a:c]))) == targets[a:c]
    )
print("verified", n, k, len(b))
print("most common", [words[i] for i in sorted(range(n), key=lambda i: b[u + i])[:45]])
for w in ["köszönöm", "még", "meg", "nem", "jó", "egy", "van", "szia", "hogyan"]:
    if w in words:
        i = words.index(w)
        print(
            w,
            [
                words[targets[j]]
                for j in sorted(
                    range(rows[i], rows[i + 1]), key=lambda j: b[costs + j]
                )[:8]
            ],
        )
valid = {
    w.decode()
    for w in runpy.run_path(str(s / "pack-valid-words.py"))["unpack"](
        (p / "hu.validb").read_bytes()
    )
}
core = set(words)
assert not core & valid
for w in [
    "meg",
    "még",
    "var",
    "vár",
    "agy",
    "ágy",
    "faj",
    "fáj",
    "sort",
    "sört",
    "kérek",
    "kerék",
    "kerek",
    "koszonom",
    "köszönöm",
    "koszi",
    "köszi",
    "kar",
    "kár",
    "akar",
    "akár",
    "örült",
    "őrült",
    "felek",
    "félek",
    "házainkban",
    "újraindítottam",
    "megbeszéléseink",
]:
    print(w, "core" if w in core else "extra" if w in valid else "miss")
assert index[0] == rows[0] == 0 and all(a < c for a, c in itertools.pairwise(index))
assert set(abc[1:]) == set("abcdefghijklmnopqrstuvwxyzáéíóöőúüű")
fold = str.maketrans("áéíóöőúüű", "aeiooouuu")
for i, ch in enumerate(abc[1:], 1):
    assert struct.unpack_from("<IBBH", b, 28 + 8 * (i - 1)) == (
        ord(ch),
        i,
        abc.index(ch.translate(fold)),
        0,
    )
entries = [line.split("\t") for line in (p / "hu.capitals").read_text().splitlines()]
labels = [k for k, v in entries]
assert labels == sorted(set(labels))
assert all(90 <= int(v) <= 100 and (k in core or k in valid) for k, v in entries)
assert {"budapest", "magyarország", "ákos"} <= set(labels) and not {
    "magyar",
    "hétfő",
    "köszönöm",
} & set(labels)
assert {"meg", "még", "akar", "akár", "sort", "sört", "köszönöm"} <= core | valid
print(
    "recognition only",
    len(valid),
    "capitalization",
    len(labels),
    "ambiguous families",
    sum(n > 1 for n in Counter(w.translate(fold) for w in core).values()),
)
