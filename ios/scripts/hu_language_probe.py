"""HXTM language-only ranking on unaccented held-out tokens, not an iOS replay."""

import bz2
import re
import struct
import sys
import unicodedata
from collections import Counter, defaultdict
from pathlib import Path

from hu_holdout import fold


def load_ranker(out, *, include_pairs=False):
    data = (out / "hu.hextm").read_bytes()
    magic, version, n, k, _, letters, lang = struct.unpack_from("<4s5I4s", data)
    assert magic == b"HXTM" and version == 3 and lang == b"hu\0\0"
    costs = 28 + 8 * letters + 4 * (n + 1)
    rows = (costs + n + 3) & ~3
    targets = rows + 4 * (n + 1)
    probs = targets + 4 * k
    words = (out / "hu.words").read_text(encoding="utf8").splitlines()
    assert n == len(words)
    ids = {w: i for i, w in enumerate(words)}
    families = defaultdict(list)
    for w in words:
        families[w.translate(fold)].append(w)
    contexts = {}

    def score(w, prev):
        i = ids[w]
        base = data[costs + i] / 8 + 0.92
        if prev not in ids:
            return base
        if prev not in contexts:
            start, end = struct.unpack_from("<II", data, rows + 4 * ids[prev])
            contexts[prev] = {
                struct.unpack_from("<I", data, targets + 4 * j)[0]: data[probs + j] / 8
                for j in range(start, end)
            }
        return min(base, contexts[prev].get(i, base))

    def has_pair(prev, word):
        if prev not in ids or word not in ids:
            return False
        score(word, prev)  # populate the lazy row cache
        return ids[word] in contexts[prev]

    if include_pairs:
        return families, score, has_pair
    return families, score


def run(root, out):
    families, score = load_ranker(out)
    ids = {w for group in families.values() for w in group}
    for prev, plain in [
        ("van", "meg"),
        ("tette", "meg"),
        ("nem", "akar"),
        ("egy", "sort"),
        ("csináld", "meg"),
        ("jó", "reggelt"),
        ("köszönöm", "szepen"),
        ("még", "mindig"),
    ]:
        print(prev, sorted((round(score(w, prev), 3), w) for w in families[plain]))
    stats = defaultdict(Counter)
    with bz2.open(root / "hun_sentences_detailed.tsv.bz2", "rt", encoding="utf8") as f:
        for row in f:
            key, lang, text, *_ = row.split("\t")
            if int(key) % 20 or lang != "hun":
                continue
            prev = None
            for w in re.findall(r"\w+|[^\s\w,]", unicodedata.normalize("NFC", text).lower()):
                plain = w.translate(fold)
                candidates = families.get(plain, [])
                if w in ids and len(candidates) > 1:
                    s = stats["already plain" if w == plain else "missing accent"]
                    s["total"] += 1
                    for name, context in [("unigram", None), ("previous", prev)]:
                        choice = min(candidates, key=lambda x: (score(x, context), x != plain, x))
                        s[name] += int(choice == w)
                    # Diagnostic trade-off: preserve a valid plain core form unless
                    # the previous-word evidence beats it by a wide margin.
                    for gap in (2, 4, 6):
                        conservative = choice
                        if plain in ids and score(plain, prev) - score(choice, prev) < gap:
                            conservative = plain
                        s[f"gap{gap}"] += int(conservative == w)
                prev = w
    for group, s in stats.items():
        print(group, dict(s))


if __name__ == "__main__":
    run(*map(Path, sys.argv[1:]))
