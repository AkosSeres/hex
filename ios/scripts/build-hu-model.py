"""Build a private HU statistical prototype from hu_counts.py intermediates."""

import argparse
import ctypes as ct
import itertools
import re
import runpy
from collections import Counter
from pathlib import Path

from hu_counts import verify

HERE = Path(__file__).resolve().parent
hexmodel = runpy.run_path(str(HERE / "build-typing-model.py"))
packed = runpy.run_path(str(HERE / "pack-valid-words.py"))


class Dictionary:
    def __init__(self, root, library):
        self.lib = lib = ct.CDLL(library)
        lib.Hunspell_create.argtypes = [ct.c_char_p, ct.c_char_p]
        lib.Hunspell_create.restype = ct.c_void_p
        lib.Hunspell_spell.argtypes = [ct.c_void_p, ct.c_char_p]
        lib.Hunspell_destroy.argtypes = [ct.c_void_p]
        lib.Hunspell_destroy.restype = None
        self.handle = lib.Hunspell_create(bytes(root / "hu_HU.aff"), bytes(root / "hu_HU.dic"))
        if not self.handle or not self.knows("köszönöm") or self.knows("koszonom"):
            raise ValueError("Unexpected HU spell checker")

    def knows(self, word):
        return bool(self.lib.Hunspell_spell(self.handle, word.encode()))

    def close(self):
        self.lib.Hunspell_destroy(self.handle)


def records(path):
    with path.open(encoding="utf8") as f:
        for row in f:
            text, n = row.rstrip("\n").split("\t")
            yield text, int(n)


def pairs(path, vocab, minimum, weight):
    # Recombine externally sorted runs. Require real repetitions before weighting.
    with path.open("rb") as f:
        for key, rows in itertools.groupby(f, lambda line: line.partition(b"\t")[0]):
            n = sum(int(r.rpartition(b"\t")[2]) for r in rows)
            if n >= minimum:
                a, b = key.split(b" ")
                if a in vocab and b in vocab:
                    yield key, weight * n


def main():
    p = argparse.ArgumentParser(description=__doc__)
    for name in ("root", "counts", "out"):
        p.add_argument(name, type=Path)
    p.add_argument("--library", default="libhunspell-1.7.so.0")
    p.add_argument("--max-form", type=int, default=16, choices=range(12, 29))
    p.add_argument("--example-weight", type=int, default=48)
    args = p.parse_args()
    if args.example_weight < 1:
        p.error("positive example weight required")
    verify(args.root)
    out = args.out
    out.mkdir(exist_ok=True, parents=True)
    sources = [("example", args.example_weight, 2), ("speech", 1, 5)]
    counts, raw = Counter(), Counter()
    examples = Counter()
    for name, weight, _ in sources:
        for w, n in records(args.counts / (name + ".words")):
            if name == "example":
                examples[w] = n
            counts[w] += weight * n
            raw[w] += n
    speech_total = raw.total() - examples.total()
    print("distinct", len(counts), "weighted tokens", counts.total(), flush=True)
    dic = Dictionary(args.root, args.library)
    # Keep every attested validated form, even when a marked twin is commoner.
    # Only consider Titlecase-only entries with mid-sentence evidence.
    caps = Counter()
    for name, weight, _ in sources:
        for w, n in records(args.counts / (name + ".cases")):
            caps[w] += n
    # Clip very frequent single-domain artifacts (formulaic addresses and
    # recurring translation-example names). Scale pairs by the weaker endpoint.
    scale = {}
    example_total = examples.total()
    for w, n in counts.items():
        e = examples[w]
        formal = raw[w] - e
        limit = max(1, (e * 4 + 40) * speech_total // example_total)
        clipped = min(formal, limit)
        if caps[w.capitalize()] > 4 * caps[w]:
            e = min(e, 100)
        adjusted = e * args.example_weight + clipped
        if adjusted < n:
            scale[w.encode()] = adjusted / n
            counts[w] = adjusted
    total = counts.total()
    print("weighted after clipping", total, "clipped types", len(scale))
    del examples
    valid = set()
    for i, w in enumerate(counts):
        if i % 100000 == 0:
            print("checking", i, flush=True)
        if len(w) > args.max_form:
            continue
        if dic.knows(w) or (caps[w.capitalize()] and dic.knows(w.capitalize())):
            valid.add(w)
    # Dictionary lemmas extend recognition, never prediction or invented frequencies.
    with (args.root / "hu_HU.dic").open(encoding="utf8") as src:
        for row in src:
            w = re.split(r"[/\s]", row, maxsplit=1)[0]
            if (
                re.fullmatch("[a-záéíóöőúüű]{3,28}", w)
                and len(w) <= args.max_form
                and w not in valid
                and dic.knows(w)
            ):
                valid.add(w)
    dic.close()
    ranked = sorted((w for w in valid if raw[w] >= 2), key=lambda w, scores=counts: (-scores[w], w))
    vocab = {w: counts[w] for w in ranked[: hexmodel["MAX_WORDS"]["pl"]]}
    words = sorted(w.encode() for w in valid.difference(vocab))
    print("valid", len(valid), "core", len(vocab), "extra", len(words), flush=True)
    data = packed["pack"](words)
    if packed["unpack"](data) != words:
        raise ValueError("packed word mismatch")
    (out / "hu.validb").write_bytes(data)
    (out / "hu.words").write_text("".join(w + "\n" for w in sorted(vocab)), encoding="utf8")
    from hu_capitals import write_capitals

    write_capitals(Counter({k: n for k, n in caps.items() if k.lower() in valid}), out / "hu.capitals")
    del caps, counts, raw, ranked, valid, words
    keys = {w.encode() for w in vocab}
    bigrams = Counter()
    for name, weight, minimum in sources:
        for pair, n in pairs(args.counts / (name + ".pairs"), keys, minimum, weight):
            a, b = pair.split(b" ")
            bigrams[pair] += n * min(scale.get(a, 1), scale.get(b, 1))
        print(name, len(bigrams), "cumulative candidate pairs", flush=True)
    hexmodel["write_model"]("hu", vocab, total, bigrams, str(out / "hu.hextm"), 1)
    if (out / "hu.hextm").stat().st_size > hexmodel["MAX_BYTES"]:
        raise ValueError("model exceeds HXTM byte budget")


if __name__ == "__main__":
    main()
