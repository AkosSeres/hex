"""HU retrospective accent development proxy, not a full keyboard replay.

Usage: python3 scripts/hu_revision_probe.py MODEL_DIR hun_sentences_detailed.tsv.bz2
Uses gold neighbours, stripped target and the held-out Tatoeba split. Does not
simulate bilingual, learned-word, field or touch gates. Score only changes the
center-tap proxy wouldn't already make. Never writes corpus text or the model.
"""
import bz2
import re
import sys
import unicodedata
from collections import Counter
from pathlib import Path

from hu_language_probe import load_ranker
from hu_holdout import fold


def evaluate(model, corpus):
    families, cost, has_pair = load_ranker(model, include_pairs=True)
    totals = Counter()
    rows = 0
    with bz2.open(corpus, 'rt', encoding='utf8') as src:
        for row in src:
            key, lang, text, *_ = row.split('\t')
            if int(key) % 20 or lang != 'hun':
                continue
            rows += 1
            for part in re.split('[^a-záéíóöőúüű ]', unicodedata.normalize('NFC', text.lower())):
                words = [None] + part.split() + [None]
                for prev, gold, nxt in zip(words, words[1:], words[2:]):
                    plain = gold.translate(fold)
                    group = families.get(plain, ())
                    if not 3 <= len(plain) <= 8 or plain not in group or len(group) < 2:
                        continue
                    edits = [w for w in group if len(w) == len(plain)
                             and sum(a != b for a, b in zip(w, plain)) == 1]
                    if len(edits) != 1:
                        continue
                    candidate = edits[0]
                    left = cost(plain, prev) - cost(candidate, prev)
                    if 1.25 * left - 1 >= 2:
                        continue
                    # Access actual encoded pair membership, not only the
                    # min(pair, backoff) score, for the literal veto.
                    if has_pair(prev, plain):
                        continue
                    if 1.25 * left - 1 >= 1 and cost(candidate, None) - cost(candidate, prev) >= 2:
                        totals['left only', candidate == gold] += 1
                    if not nxt or len(nxt) < 2 or not has_pair(candidate, nxt):
                        continue
                    right = cost(nxt, plain) - cost(nxt, candidate)
                    if right >= 1.5 and right + left >= 1.25:
                        totals['relaxed', candidate == gold] += 1
                        if not prev or right + left >= 2.4:
                            totals['conservative', candidate == gold] += 1
    print('held-out rows:', rows)
    for rule in ('left only', 'relaxed', 'conservative'):
        print(rule, 'correct:', totals[rule, True], 'incorrect:', totals[rule, False])


if __name__ == '__main__':
    evaluate(Path(sys.argv[1]), Path(sys.argv[2]))
