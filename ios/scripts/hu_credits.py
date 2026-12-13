"""Build local source credits, without sentence text. Output outside the checkout."""
import bz2, csv, sys
from pathlib import Path
from hu_counts import verify, count, examples

root, out, counts = map(Path, sys.argv[1:])
verify(root)
seen = set()
users = set()
missing = held = 0
with bz2.open(root / 'hun_sentences_detailed.tsv.bz2', 'rt', encoding='utf8') as src, out.open('x', encoding='utf8', newline='') as dst:
    writer = csv.writer(dst, delimiter='\t', lineterminator='\n')
    writer.writerow(['sentence_id', 'credited_user', 'source'])
    for line in src:
        key, lang, _, name, *_ = line.rstrip('\n').split('\t')
        if lang != 'hun': continue
        if int(key) % 20 == 0:
            held += 1
            continue
        if key in seen: raise ValueError(key)
        seen.add(key)
        if name.strip() in ('', r'\N', 'NULL'):
            missing += 1
            continue
        else: users.add(name)
        writer.writerow([key, name, 'https://tatoeba.org/en/sentences/show/' + key])
print('training IDs', len(seen), 'users', len(users), 'uncredited', missing, 'held out', held)

def attributed():
    with bz2.open(root / 'hun_sentences_detailed.tsv.bz2', 'rt', encoding='utf8') as src:
        for line in src:
            key, lang, text, name, *_ = line.split('\t')
            if lang == 'hun' and int(key) % 20 and name.strip() not in ('', r'\N', 'NULL'):
                yield text

count(attributed(), counts, 'example')
