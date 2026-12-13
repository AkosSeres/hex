"""Small offline tests for the HU counting and filtering boundary."""

import bz2
import runpy
import unittest
from pathlib import Path
from tempfile import TemporaryDirectory

from hu_counts import count, examples, verify

builder = runpy.run_path(str(Path(__file__).with_name("build-hu-model.py")))


class HungarianCounts(unittest.TestCase):
    def test_normalize_and_boundaries(self):
        with TemporaryDirectory() as tmp:
            root = Path(tmp)
            count(["A tu\u030bro\u030b, jó. Ákos jön! 42 darab", "Itt ő ül", "Itt ő ül"], root, "test")
            words = dict(builder["records"](root / "test.words"))
            cases = dict(builder["records"](root / "test.cases"))
            pairs = dict(builder["records"](root / "test.pairs"))
            self.assertIn("tűrő", words)
            self.assertIn("tűrő jó", pairs)
            self.assertNotIn("jó ákos", pairs)
            self.assertNotIn("jön darab", pairs)
            self.assertNotIn("Ákos", cases)
            self.assertNotIn("ül itt", pairs)
            self.assertEqual(cases["ő"], 2)

    def test_pairs(self):
        with TemporaryDirectory() as tmp:
            path = Path(tmp) / "test"
            path.write_text("a b\t1\na b\t1\nb a\t1\nb c\t9\n", encoding="utf8")
            self.assertEqual(dict(builder["pairs"](path, {b"a", b"b"}, 2, 48)), {b"a b": 96})

    def test_split_and_integrity(self):
        with TemporaryDirectory() as tmp:
            root = Path(tmp)
            src = root / "hun_sentences_detailed.tsv.bz2"
            src.write_bytes(bz2.compress(b"20\thun\treserved\tuser\n21\thun\ttrain\tuser\n"))
            self.assertEqual(list(examples(src)), ["train"])
            with self.assertRaises(ValueError):
                verify(root)


if __name__ == "__main__":
    unittest.main()
