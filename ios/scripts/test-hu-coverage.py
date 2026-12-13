#!/usr/bin/env python3
"""Original evaluation-only HU probes. Lexical availability, not decoder accuracy."""

import argparse
import re
import runpy
from collections import Counter, defaultdict
from pathlib import Path

TEXT = {
    "everyday": """
        Szia, el tudnál ugrani a pékségbe? Hozz két kiflit meg valami édeset is.
        Köszi, közben rájöttem, hogy a pénztárcám nálad maradt.
        Bocsi, kicsit kések, pont előttem ment el a villamos.
        Találkozzunk inkább a megálló túloldalán, ott van árnyék.
        Átjössz délután társasozni? Szólj, ha hozzak még székeket.
        Mire hazaérsz, kiteregetek és összedobok egy gyors vacsorát.
        Holnap reggel beugrom a gyógyszertárba, neked kell valami?
        A szomszéd átvette a csomagunkat, este csöngess be hozzá.
    """,
    "tech": """
        Frissítés után eltűntek az értesítések a telefonomról.
        Megnéznéd, hogy nálad is lefagy a böngésző, ha megnyitod a linket?
        Feltöltöttem a képernyőképet a közös mappába, de nem engedi megosztani.
        A laptop csatlakozik a wifihez, mégsem tölt be semmi.
        A szerveren elfogyott a tárhely, törölhetjük a régi naplókat?
        Előbb ellenőrizzük a biztonsági mentést, utána újraindíthatod az adatbázist.
        A tesztek lefutottak, viszont a build hibával leállt.
        Küldj egy rövid üzenetet, amint megint elérhető az API.
    """,
    "ambiguous": """
        Nézd meg, maradt még süti! Nem akar enni, akár éhes, akár nem.
        A kor nem számít, jöhet még egy kör a pályán.
        Fél nyolckor kel fel a húgom, addig ne csöngess.
        A kert végében valaki egy pohár vizet kért.
        Az öt gyerek közül őt hívták először.
        Hosszú a sor, mire sorra kerülünk, elfogy a hideg sör.
        Te is kíváncsi vagy, honnan jön ez a vágy az utazásra?
        Mondd el, most hol él a barátod!
        Most már értem, miért mar így ez a füst.
        A testvérem hat palacsintát is megeszik, hát te?
        Kérek egy pumpát, megint lapos a hátsó kerék.
        A polcon sok a por, teli van vele a törlőkendő.
        A téli kabátom zsebe is tele van apróval.
    """,
}

FAMILIES = (
    "meg még", "akar akár", "kor kör", "fel fél", "kert kért", "öt őt",
    "sor sör", "vagy vágy", "el él", "mar már", "hat hát", "kérek kerék", "teli téli",
)
FOLD = str.maketrans("áéíóöőúüű", "aeiooouuu")


def ratio(hits, total):
    return f"{hits}/{total} ({hits / total:.1%})" if total else "n/a"


def measure(core, known):
    print("Exact membership: core=hu.words; known=core + hu.validb. No ranking or decoding.")
    groups = {k: Counter(re.findall(r"[a-záéíóöőúüű]+", v.lower())) for k, v in TEXT.items()}
    keys = {w.translate(FOLD) for group in groups.values() for w in group}
    buckets = defaultdict(set)
    for w in core:
        key = w.translate(FOLD)
        if key in keys:
            buckets[key].add(w)
    for label, counts in groups.items():
        print(label)
        for unit, weights in (("tokens", counts), ("types", dict.fromkeys(counts, 1))):
            for name, lexicon in (("core", core), ("known", known)):
                hits = sum(n for w, n in weights.items() if w in lexicon)
                print(f"  {unit} {name}: {ratio(hits, sum(weights.values()))}")
        accented = {w for w in counts if w != w.translate(FOLD)}
        found = [w for w in accented if w in buckets[w.translate(FOLD)]]
        unique = sum(len(buckets[w.translate(FOLD)]) == 1 for w in found)
        print("  accented types: target in folded core bucket", ratio(len(found), len(accented)),
              "of which singleton", ratio(unique, len(found)))
        print("  valid only:", " ".join(sorted((counts.keys() & known) - core)) or "-")
        print("  unknown:", " ".join(sorted(counts.keys() - known)) or "-")
    complete_core = complete_known = 0
    for family in FAMILIES:
        expected = set(family.split())
        key = family.split()[0].translate(FOLD)
        assert len(expected) >= 2 and all(w.translate(FOLD) == key for w in expected)
        assert expected <= groups["ambiguous"].keys(), family
        complete_core += expected <= buckets[key]
        complete_known += expected <= known
        print(f"{key}: expected={family}; core bucket={' '.join(sorted(buckets[key])) or '-'}; "
              f"missing from known={' '.join(sorted(expected - known)) or '-'}")
    print("Complete probe families: core", ratio(complete_core, len(FAMILIES)),
          "known", ratio(complete_known, len(FAMILIES)))


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("output_dir", type=Path)
    out = parser.parse_args().output_dir
    unpack = runpy.run_path(str(Path(__file__).with_name("pack-valid-words.py")))["unpack"]
    core = set((out / "hu.words").read_text(encoding="utf-8").splitlines())
    measure(core, core.union(w.decode() for w in unpack((out / "hu.validb").read_bytes())))
