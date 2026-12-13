"""Local HU rank benchmark and XCTest observation reader. Python 3.11+."""

from pathlib import Path
from collections import Counter, defaultdict
from hashlib import sha256
import argparse, sys, csv, re, base64

root = Path(__file__).resolve().parent
sys.path.insert(0, str(root.parents[1] / "scripts"))
from hu_language_probe import load_ranker, fold


def cases():
    seen = set()
    for line in (root / "cases.txt").read_text().splitlines():
        if not line or line.startswith("#"):
            continue
        level, text = line.split(" ", 1)
        items = text.split() if level == "0" else text.split("|")
        pair = level in "12345"
        if pair:
            assert len(items) == 2
            a, b = [x.split() for x in items]
            if level == "4":
                assert all(x.count("*") == 1 for x in items)
                i, j = [
                    x.index(next(t for t in x if t.startswith("*"))) for x in (a, b)
                ]
                assert a[:i] == b[:j] and a[i + 1 :] != b[j + 1 :], line
            else:
                i = j = -1
                n = {"1": 1, "2": 2, "3": 3, "5": 4}[level]
                assert (
                    min(len(a), len(b)) >= n + 1
                    and a[-n:-1] == b[-n:-1]
                    and (level == "5" or a[-n - 1] != b[-n - 1])
                ), line
            assert a[i] != b[j] and a[i].translate(fold) == b[j].translate(fold), line
        group = sha256(line.encode()).hexdigest()[:10] if pair else ""
        for x in items:
            gold = x.replace("*", "")
            raw = gold.translate(fold)
            assert raw not in seen and re.fullmatch("[a-zA-Z ]+", raw), raw
            seen.add(raw)
            index = x[: x.index("*")].count(" ") if "*" in x else len(x.split()) - 1
            yield dict(
                id="H" + sha256((level + x).encode()).hexdigest()[:12],
                level=level,
                pair=group,
                typed=raw,
                expected=gold,
                index=index,
            )


def generate(rows):
    # Emit same-file extension so each case gets its own XCTest setup and teardown.
    print("\n// BEGIN GENERATED HU PROBES\nextension AutocorrectEngineTests {")
    for r in rows:
        print("    func testHUProbe%s() throws {" % r["id"])
        print(
            '        try checkHungarianTaps(.hungarian, layout: .own, input: "%s", expected: "%s", probe: "%s")'
            % (r["typed"], r["expected"], r["id"])
        )
        print("    }")
    print("}\n// END GENERATED HU PROBES")


def main():
    p = argparse.ArgumentParser()
    p.add_argument("mode", choices=["rank", "swift", "ios"])
    p.add_argument("path", nargs="?", type=Path)
    p.add_argument("--baseline", type=Path)
    p.add_argument("--out", type=Path)
    args = p.parse_args()
    rows = list(cases())
    assert len(rows) >= 200
    if args.mode == "swift":
        return generate(rows)
    assert (
        args.out
        and args.path
        and args.out.resolve() != (args.baseline or root).resolve()
    )
    old = {}
    if args.baseline:
        with args.baseline.open() as f:
            old = {r["id"]: r for r in csv.DictReader(f, delimiter="\t")}
        assert (
            old
            and set(old) <= {r["id"] for r in rows}
            and all(r["mode"] == args.mode for r in old.values())
        ), "wrong suite or removed cases"
    if args.mode == "rank":
        fam, score = load_ranker(args.path)
        print("HXTM", sha256((args.path / "hu.hextm").read_bytes()).hexdigest())
    else:
        results = {}
        for k, v in re.findall(
            r"HUPROBE (H[0-9a-f]{12}) ([A-Za-z0-9+/=]*)", args.path.read_text()
        ):
            decoded = base64.b64decode(v, validate=True).decode()
            assert results.setdefault(k, decoded) == decoded
        assert set(results) <= {r["id"] for r in rows}
    pairs = defaultdict(list)
    stats = defaultdict(Counter)
    failed = False
    for r in rows:
        k = r["id"]
        level = r["level"]
        i = r["index"]
        words = r["expected"].split()
        gold = r["expected"] + " "
        got = None
        if args.mode == "rank":
            if level.isdigit():
                gold = words[i]
                prev = words[i - 1] if i else ""
                plain = r["typed"].split()[i]
                got = min(
                    fam[plain],
                    key=lambda w: (score(w, prev), w != plain, w),
                    default="<absent>",
                )
        else:
            got = results.get(k)
        prior = old.get(k, {}).get("status")
        if got is None:
            status = "unverified"
            failed |= args.mode == "ios"
        elif got == gold:
            status = (
                "unexpected success"
                if prior in ("known failure", "unexpected success")
                else "required"
            )
        elif prior in ("required", "regression"):
            status = "regression"
            failed = True
        else:
            status = "known failure"
        r.update(mode=args.mode, goal=gold, observed=got, status=status)
        stats[level][status] += 1
        if r["pair"]:
            pairs[level, r["pair"]].append(got == gold)
    with args.out.open("w", newline="") as f:
        w = csv.DictWriter(
            f, fieldnames=list(rows[0]), delimiter="\t", lineterminator="\n"
        )
        w.writeheader()
        w.writerows(rows)
    for level, s in stats.items():
        pp = [v for (l, _), v in pairs.items() if l == level]
        print(level, dict(s), "pairs", sum(map(all, pp)), len(pp))
    if failed:
        sys.exit(1)


if __name__ == "__main__":
    main()
