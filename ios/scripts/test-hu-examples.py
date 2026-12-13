"""Run with OUTDIR containing hu.words and its matching HU binaries. Not tap replay."""
import sys
import unittest
from pathlib import Path

from hu_holdout import fold, unpack
from hu_language_probe import load_ranker


class Examples(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.words, score = load_ranker(out)
        cls.score = staticmethod(score)
        cls.known = {w for group in cls.words.values() for w in group}
        cls.known.update(w.decode() for w in unpack((out / 'hu.validb').read_bytes()))

    def test_preserve_valid_spellings(self):
        for group in ('meg még', 'akar akár', 'kor kör kór', 'kar kár', 'var vár',
                      'el él', 'mar már', 'ver vér', 'sort sört', 'örült őrült',
                      'agy ágy', 'kerek kerék kérek', 'faj fáj', 'felek félek',
                      'hat hát', 'fel fél', 'sor sör', 'hal hál'):
            with self.subTest(group=group):
                self.assertEqual(set(group.split()) - self.known, set())

    def test_rank(self):
        for case in ('köszönöm', 'szívesen', 'később', 'találkozunk', 'működik',
                     'gyönyörű', 'örülök', 'köszönöm szépen', 'van még', 'tette meg',
                     'csináld meg', 'nem akar', 'jó reggelt', 'még mindig', 'nem tudom'):
            prev, _, expected = case.rpartition(' ')
            plain = expected.translate(fold)
            with self.subTest(previous=prev, typed=plain):
                choices = self.words[plain]
                self.assertIn(expected, choices)
                best = min(choices, key=lambda w: (self.score(w, prev), w != plain, w))
                self.assertEqual(best, expected)

    def test_one_word_context_is_ambiguous(self):
        # Both 'írok egy sort' and 'kérek egy sört' are legitimate.
        self.assertTrue({'sort', 'sört'}.issubset(self.words['sort']))

    def test_capitals(self):
        keys = dict(line.split() for line in (out / 'hu.capitals').read_text().splitlines())
        self.assertTrue(all(90 <= int(v) <= 94 or 98 <= int(v) <= 100 for v in keys.values()))
        self.assertGreaterEqual(int(keys['budapest']), 98)
        for key in ('budapest', 'magyarország', 'debrecen', 'balaton', 'ákos'):
            with self.subTest(key=key):
                self.assertTrue(key in keys, key)


if __name__ == '__main__':
    out = Path(sys.argv.pop(1))
    unittest.main()
