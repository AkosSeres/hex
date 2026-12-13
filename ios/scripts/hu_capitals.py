"""Build the Hungarian HexWordList sidecar from validated mid-sentence tokens."""

MIN_USES = 40
MIN_SHARE = 90
MODEL_ALWAYS = 98
HELD = 94  # Swift's HexOwnWords.nameShare is 95.


def write_capitals(counts, path):
    """Use Polish rounding and confidence rules with HU's conservative name filter.

    The caller supplies one vocabulary, not separate model and extra words.
    Require three letters and strong evidence for both; ignore acronyms and
    mixed case rather than treating them as evidence for either spelling.
    """
    rows = []
    for token, title in counts.items():
        if len(token) < 3 or not token.isalpha() or not token.istitle():
            continue
        key = token.lower()
        total = title + counts[key]
        if total < MIN_USES:
            continue
        share = (200 * title + total) // (2 * total)  # Round half up.
        if share < MIN_SHARE:
            continue
        if share < MODEL_ALWAYS:
            share = min(share, HELD)
        rows.append((key.encode("utf-8"), share))

    with path.open("wb") as output:
        for key, share in sorted(rows):
            output.write(key + b"\t" + str(share).encode("ascii") + b"\n")
