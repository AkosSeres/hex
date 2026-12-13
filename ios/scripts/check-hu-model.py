#!/usr/bin/env python3
"""Validate the three Stage 2 assets without importing the model builders."""

import argparse
import struct
import unicodedata
import zlib
from heapq import nsmallest
from pathlib import Path


def check(condition, message):
    if not condition:
        raise ValueError(message)


def model(data, lang):
    magic, version, n, pairs, size, letters, tag = struct.unpack_from("<4s5I4s", data)
    check((magic, version, tag) == (b"HXTM", 3, lang.encode() + b"\0\0"), "HXTM header")
    check(n > 0 and 0 < letters < 255, "HXTM dimensions")
    offsets = 28 + 8 * letters
    costs = offsets + 4 * (n + 1)
    rows = (costs + n + 3) & ~3
    targets = rows + 4 * (n + 1)
    weights = targets + 4 * pairs
    blob = weights + pairs
    check(blob + size == len(data), "HXTM length")

    alphabet = [""]
    bases = []
    for scalar, code, base, reserved in struct.iter_unpack("<IBBH", data[28:offsets]):
        ch = chr(scalar)
        check(
            code == len(alphabet) and not reserved and ch > alphabet[-1],
            "alphabet order",
        )
        check(ch.islower() or ch == "'", f"invalid letter {ch!r}")
        alphabet.append(ch)
        bases.append(base)
    accents = {"hu": "áéíóöőúüű", "pl": "ąćęłńóśźż"}[lang]
    check(set(accents) <= set(alphabet), "incomplete accented alphabet")
    for ch, base in zip(alphabet[1:], bases):
        plain = "l" if ch == "ł" else unicodedata.normalize("NFD", ch)[0]
        check(
            1 <= base <= letters and alphabet[base] == plain, f"base mapping for {ch}"
        )

    index = struct.unpack_from(f"<{n + 1}I", data, offsets)
    starts = struct.unpack_from(f"<{n + 1}I", data, rows)
    check(
        index[0] == starts[0] == 0 and index[-1] == size and starts[-1] == pairs,
        "HXTM index endpoints",
    )
    words = []
    previous = b""
    for i in range(n):
        a, b = index[i : i + 2]
        check(a < b <= size, f"word offset {i}")
        key = data[blob + a : blob + b]
        check(previous < key and 0 not in key and max(key) <= letters, f"word {i}")
        words.append("".join(alphabet[x] for x in key))
        previous = key
        lo, hi = starts[i : i + 2]
        check(lo <= hi <= pairs, f"pair row {i}")
        last = -1
        for (target,) in struct.iter_unpack(
            "<I", data[targets + 4 * lo : targets + 4 * hi]
        ):
            check(last < target < n, f"pair target {target} in row {i}")
            last = target

    print(f"{lang}: {n} ranked words, {pairs} pairs, {letters} letters")
    top = nsmallest(10, range(n), key=lambda i: data[costs + i])
    print("Lowest unigram costs:", " ".join(words[i] for i in top))
    for i in top[:3]:
        best = nsmallest(
            5, range(starts[i], starts[i + 1]), key=lambda j: data[weights + j]
        )
        print(
            words[i],
            "→",
            " ".join(
                words[struct.unpack_from("<I", data, targets + 4 * j)[0]] for j in best
            ),
        )
    return set(words)


def page_words(page, expected):
    (length,) = struct.unpack_from("<H", page)
    check(0 < length <= 255 and length + 6 < len(page), "key length")
    key = page[2 : 2 + length]
    (size,) = struct.unpack_from("<I", page, 2 + length)
    check(8 <= size <= 65535, "inflated size")
    stream = zlib.decompressobj(-15)
    body = stream.decompress(page[6 + length :], size + 1)
    check(len(body) == size and stream.eof and not stream.unused_data, "DEFLATE bounds")
    count, blocks = struct.unpack_from("<HH", body)
    check(count == expected and blocks == (count + 31) // 32, "record counts")
    restart = struct.unpack_from(f"<{blocks}H", body, 4)
    cursor = 4 + 2 * blocks
    word = b""
    for i in range(count):
        prefix, suffix = struct.unpack_from("<BB", body, cursor)
        if i % 32 == 0:
            check(prefix == 0 and restart[i // 32] == cursor, f"restart {i}")
        cursor += 2
        check(prefix <= len(word) and suffix and cursor + suffix <= size, f"record {i}")
        word = word[:prefix] + body[cursor : cursor + suffix]
        cursor += suffix
        check(i or word == key, "first key mismatch")
        yield word.decode("utf-8")
    check(cursor == size, "trailing page bytes")


def validity(data, core, missing):
    magic, version, n, pages, capacity, stride = struct.unpack_from("<4s5I", data)
    check((magic, version, capacity, stride) == (b"HXVB", 1, 1024, 32), "HXVB header")
    check(
        n and pages == (n + 1023) // 1024 and 28 + 4 * pages <= len(data),
        "HXVB dimensions",
    )
    offsets = struct.unpack_from(f"<{pages + 1}I", data, 24)
    check(offsets[0] == 28 + 4 * pages and offsets[-1] == len(data), "HXVB endpoints")
    previous = ""
    for i in range(pages):
        a, b = offsets[i : i + 2]
        check(a < b <= len(data), f"HXVB page offset {i}")
        try:
            for word in page_words(data[a:b], min(1024, n - i * 1024)):
                check(previous < word, f"unsorted or duplicate {word!r}")
                check(word not in core, f"ranked/valid overlap {word!r}")
                missing.discard(word)
                previous = word
        except (ValueError, struct.error, zlib.error) as error:
            raise ValueError(f"HXVB page {i}: {error}") from error
    print(f"{n} validity-only words across {pages} pages; no overlap")


def capitals(data):
    keys = set()
    previous = ""
    check(data, "empty capitals file")
    for i, line in enumerate(data.removesuffix(b"\n").split(b"\n"), 1):
        raw, _, value = line.partition(b"\t")
        key = raw.decode("utf-8")
        check(
            previous < key
            and key.islower()
            and key.isprintable()
            and not any(c.isspace() for c in key)
            and value.isdigit()
            and 0 <= int(value) <= 100,
            f"capital line {i}",
        )
        keys.add(key)
        previous = key
    print(f"{len(keys)} capitalization keys:", " ".join(sorted(keys)[:5]))
    return keys


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("outdir", type=Path)
    parser.add_argument("--lang", choices=("hu", "pl"), default="hu")
    args = parser.parse_args()
    stem = args.outdir / args.lang
    try:
        core = model(stem.with_suffix(".hextm").read_bytes(), args.lang)
        missing = capitals(stem.with_suffix(".capitals").read_bytes()) - core
        validity(stem.with_suffix(".validb").read_bytes(), core, missing)
        if missing:
            print(f"{len(missing)} capitals outside vocabulary:", sorted(missing)[:5])
            check(args.lang != "hu", "unknown HU capitalization keys")
    except (OSError, ValueError, OverflowError, struct.error, zlib.error) as error:
        parser.exit(1, f"Invalid {stem}: {error}\n")
    print("Structural checks passed")


if __name__ == "__main__":
    main()
