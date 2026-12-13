"""Measure lexical coverage, not keyboard accuracy. Only on the ID-reserved 5%."""

import bz2
import re
import runpy
import sys
import unicodedata
from collections import Counter
from pathlib import Path

here = Path(__file__).resolve().parent
unpack = runpy.run_path(str(here / "pack-valid-words.py"))["unpack"]
fold = str.maketrans("áéíóöőúüű", "aeiooouuu")


def main(root, out):
    core = set((out / "hu.words").read_text(encoding="utf8").splitlines())
    valid = core.union(w.decode() for w in unpack((out / "hu.validb").read_bytes()))
    families = Counter(w.translate(fold) for w in core)
    seen = Counter()
    rows = 0
    with bz2.open(root / "hun_sentences_detailed.tsv.bz2", "rt", encoding="utf8") as f:
        for row in f:
            key, lang, text, *_ = row.split("\t")
            if lang == "hun" and int(key) % 20 == 0:
                rows += 1
                seen.update(
                    re.findall(r"\b[a-záéíóöőúüű]+\b", unicodedata.normalize("NFC", text.lower()))
                )
    print("reserved rows", rows)
    for label, group in [
        ("all", seen),
        ("accented", {w: n for w, n in seen.items() if w.translate(fold) != w}),
    ]:
        for unit, weight in [("tokens", group), ("types", dict.fromkeys(group, 1))]:
            total = sum(weight.values())
            in_core = sum(n for w, n in weight.items() if w in core)
            recognized = sum(n for w, n in weight.items() if w in valid)
            collisions = sum(
                n for w, n in weight.items() if w in core and families[w.translate(fold)] > 1
            )
            print(
                label,
                unit,
                total,
                "core",
                in_core,
                f"{in_core / total:.2%}",
                "recognized",
                recognized,
                f"{recognized / total:.2%}",
                "multiple core candidates",
                collisions,
            )
    print("frequent misses", [(w, n) for w, n in seen.most_common() if w not in valid][:25])


if __name__ == "__main__":
    main(*map(Path, sys.argv[1:]))
