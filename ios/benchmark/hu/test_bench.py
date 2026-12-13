import unittest, tempfile, csv, subprocess, sys, base64
from pathlib import Path
from bench import cases, root


class Benchmark(unittest.TestCase):
    def test_generated(self):
        src = (
            root.parents[1] / "HEXMobileTests/AutocorrectEngineTests.swift"
        ).read_text()
        generated = subprocess.check_output(
            [sys.executable, root / "bench.py", "swift"], text=True
        )
        self.assertIn(generated, src)
        self.assertEqual(len(set(r["id"] for r in cases())), 270)

    def test_gate(self):
        with tempfile.TemporaryDirectory() as d:
            log = Path(d) / "log"
            out = Path(d) / "new"
            old = Path(d) / "old"

            def replay(misses, code, missing=False):
                with log.open("w") as f:
                    for i, r in enumerate(cases()):
                        if missing and not i:
                            continue
                        text = "oops" if i in misses else r["expected"] + " "
                        print(
                            "HUPROBE",
                            r["id"],
                            base64.b64encode(text.encode()).decode(),
                            file=f,
                        )
                cmd = [sys.executable, root / "bench.py", "ios", log, "--out", out]
                if old.exists():
                    cmd += ["--baseline", old]
                self.assertEqual(
                    subprocess.run(cmd, capture_output=True).returncode, code
                )
                with out.open() as f:
                    return [r["status"] for r in csv.DictReader(f, delimiter="\t")]

            self.assertEqual(replay({0}, 0)[0], "known failure")
            out.rename(old)
            self.assertEqual(replay(set(), 0)[0], "unexpected success")
            self.assertEqual(replay({0, 1}, 1)[1], "regression")
            self.assertEqual(replay(set(), 1, True)[0], "unverified")


if __name__ == "__main__":
    unittest.main()
