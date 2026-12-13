"""Extract bounded-memory word, case and adjacent pair counts for the local HU prototype."""

import bz2
import hashlib
import os
import re
import subprocess
import sys
import tarfile
import unicodedata
from collections import Counter
from pathlib import Path
from xml.etree import ElementTree as ET

HASHES = {
    "hun_sentences_detailed.tsv.bz2": "49680926494c5568f92533031ff594bef768095db4654defdadcdd56fec09c4b",
    "ParlaMint-HU.tgz": "eb06fdb07b665cb58127d93effebff9341cbbeb80493d07fb699d9bdd5ac1151",
    "hu_HU.aff": "f3a2748dd535cfde2142ab17d0f7f8e4787b03fb25a60829c69ac8d493db4802",
    "hu_HU.dic": "97293d670ad4a3b8e7eebef7e25c6e8e939b914c64b6b4672b2bf416b768f990",
}


def verify(root):
    for name, sha in HASHES.items():
        with (root / name).open("rb") as src:
            if hashlib.file_digest(src, "sha256").hexdigest() != sha:
                raise ValueError(f"Wrong snapshot: {name}")


def speech(path):
    with tarfile.open(path, "r|gz") as arc:
        for m in arc:
            if not re.search(r"/\d{4}/ParlaMint-HU_[^/]+\.xml$", m.name):
                continue
            for seg in ET.parse(arc.extractfile(m)).iterfind(".//{*}seg"):
                yield (seg.text or "") + "".join(x.tail or "" for x in seg)


def examples(path):
    with bz2.open(path, "rt", encoding="utf8") as f:
        for row in f:
            key, lang, text, *_ = row.split("\t")
            if lang == "hun" and int(key) % 20:  # reserve 5% by sentence ID
                yield text


def flush(f, pairs):
    f.writelines(f"{k}\t{v}\n" for k, v in pairs.items())
    pairs.clear()


def count(texts, out, name):
    words, cases, pairs = Counter(), Counter(), Counter()
    raw = out / (name + ".tmp")
    tokens = re.compile(r"\w+|[^\s\w,]").findall
    valid = re.compile("[a-záéíóöőúüű]{1,28}").fullmatch
    with raw.open("w", encoding="utf8") as f:
        for i, text in enumerate(texts, 1):
            prev = None
            for token in tokens(unicodedata.normalize("NFC", text)):
                w = token.lower()
                if not valid(w):
                    prev = None
                    continue
                words[w] += 1
                if prev:
                    pairs[prev + " " + w] += 1
                    cases[token] += 1
                prev = w
            if len(pairs) > 400000:
                flush(f, pairs)
            if i % 500000 == 0:
                print(name, i, len(words), flush=True)
        flush(f, pairs)
    for suffix, data in [("words", words), ("cases", cases)]:
        with (out / (name + "." + suffix)).open("w", encoding="utf8") as f:
            f.writelines(f"{k}\t{v}\n" for k, v in sorted(data.items()))
    print(name, i, words.total(), len(words), flush=True)
    subprocess.run(
        ["sort", "--parallel=1", "-S", "96M", "-o", out / (name + ".pairs"), raw],
        env=dict(os.environ, LC_ALL="C"),
        check=True,
    )
    raw.unlink()


if __name__ == "__main__":
    root, out = map(Path, sys.argv[1:])
    verify(root)
    out.mkdir(exist_ok=True)
    count(examples(root / "hun_sentences_detailed.tsv.bz2"), out, "example")
    count(speech(root / "ParlaMint-HU.tgz"), out, "speech")
