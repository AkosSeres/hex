"""Handwritten diagnostics, not a blind benchmark or a model input."""

import runpy
import sys
from pathlib import Path

from hu_holdout import fold

out = Path(sys.argv[1])
core = set((out / "hu.words").read_text().splitlines())
unpack = runpy.run_path(str(Path(__file__).with_name("pack-valid-words.py")))["unpack"]
known = core.union(w.decode() for w in unpack((out / "hu.validb").read_bytes()))
for label, text in {
    "chat": "szia sziasztok helló köszi köszönöm szépen persze rendben oké bocsi bocsánat légyszi kérlek üdv puszi szeretlek nagyon tényleg majd holnap ma este reggel később rögtön most mindjárt jövök megyek haza otthon vagyok leszek találkozunk hívlak írok üzenet küldd át megjöttem elindultam mindegy semmi baj",
    "inflections": "ház házak házban házainkban házunkból házunkhoz iskolába iskolából barátaimmal barátomnak szüleimmel gyerekeinknek vacsoráztunk találkozhatnánk megbeszéléseink beszélgessünk elfelejtettem visszahívlak visszaírok újraindítottam megérkeztem vártalak",
    "work": "munkahely iroda megbeszélés határidő naptár holnapra késni fogok dolgozom elküldtem fájl gép szerver hálózat internet telefon töltő frissítés alkalmazás billentyűzet beállítások jelszó hozzáférés",
    "confusables": "meg még akar akár sort sört var vár örült őrült agy ágy faj fáj kar kár kérek kerek kerék kor kór tör tor tőr fel fél ver vér Él el".lower(),
}.items():
    group = set(text.split())
    print(
        label,
        len(group),
        "core",
        len(group & core),
        "recognized",
        len(group & known),
        "misses",
        sorted(group - known),
    )
    if label == "confusables":
        print(
            "families",
            len({w.translate(fold) for w in group}),
            "recognition only",
            sorted((group & known) - core),
        )
