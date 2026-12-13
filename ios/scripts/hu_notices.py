"""Package HU source and contributor credits from the pinned, credited build only."""
from pathlib import Path
import csv, hashlib, runpy, sys
from hu_counts import verify

inputs, build, ios = map(Path, sys.argv[1:])
verify(inputs)
readme = (inputs / 'README_hu_HU.txt').read_bytes()
if hashlib.sha256(readme).hexdigest() != '52b17fc3d53b6935eab747a71894507d702f7f0fde379c819c16cc803005fc84':
    raise ValueError('Unexpected dictionary notice')
with (build/'credits.tsv').open(encoding='utf8', newline='') as f:
    users = set()
    ids = set()
    for row in csv.DictReader(f,delimiter='\t'):
        name = row['credited_user']
        key = int(row['sentence_id'])
        if not name.isprintable() or not name.strip() or not key%20 or key in ids:
            raise ValueError('Invalid attribution')
        ids.add(key)
        users.add(name)
if (len(ids),len(users)) != (421090,494):
    raise ValueError('Unexpected attribution snapshot')
assets = ios/'HEXKeyboard/TypingModel'
app = ios/'HEXMobile'
files = {n:(build/'model'/n).read_bytes() for n in ['hu.validb','hu.hextm','hu.capitals']}
packer = runpy.run_path(str(ios/'scripts/pack-valid-words.py'))
words = list(packer['unpack'](files['hu.validb']))
if packer['pack'](words) != files['hu.validb']:
    raise ValueError('Source round trip failed')
notice = '''Hungarian keyboard data

Hex normalized and counted words, capitalization and adjacent pairs, weighted and capped frequencies, validated forms, added dictionary entries and packed the results. No endorsement is implied.

ParlaMint 5.0, Erjavec et al., Hungarian parliamentary speech (CLARIN.SI), https://hdl.handle.net/11356/2004 — CC BY 4.0, https://creativecommons.org/licenses/by/4.0/

Tatoeba Hungarian detailed export, 12 December 2026, https://downloads.tatoeba.org/exports/per_language/hun/hun_sentences_detailed.tsv.bz2 — CC BY 2.0 France, https://creativecommons.org/licenses/by/2.0/fr/ . Credited contributors as identified by the export (uncredited records and evaluation split excluded):

''' + ', '.join(sorted(users)) + '''

Magyar Ispell 1.9 — the modified recognition list (HungarianSource.txt, packed as hu.validb) is provided under the Mozilla Public License 2.0, https://www.mozilla.org/MPL/2.0/ . Original data and notices: https://github.com/LibreOffice/dictionaries/tree/79195b017e6d70151337856c59e7d13d311d6630/hu_HU . We selected headwords, removed flags and metadata, merged validated corpus forms and excluded ranked words. The complete editable list is included free in the app: Settings → Acknowledgements → Export Hungarian dictionary source. Other data credits above remain applicable.

''' + readme.decode('utf8')
(app/'HungarianCredits.txt').write_text(notice,encoding='utf8')
(app/'HungarianSource.txt').write_bytes(b'\n'.join(words)+b'\n')
for name,data in files.items():
    (assets/name).write_bytes(data)
print('accounts, source words:',len(users),len(words))
