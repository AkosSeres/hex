# Hungarian statistical typing model — local research build only

Build outside the repository. For local integration only, copy hu.hextm, hu.validb and hu.capitals to HEXKeyboard/TypingModel (untracked). Do not publish a model, corpus, attribution index or dictionary until rights and attribution have been reviewed. The data are public texts, not private keyboard input. No neural model or runtime Hunspell dependency.

## Inputs

Use a clean `inputs/` directory. `hu_counts.py` pins the SHA-256 of each archive and dictionary file. A different digest is an error, not an automatic update.

* [ParlaMint 5.0](https://hdl.handle.net/11356/2004), Erjavec et al., CC BY 4.0, [HU TEI archive](https://www.clarin.si/repository/xmlui/bitstream/handle/11356/2004/ParlaMint-HU.tgz?sequence=17&isAllowed=y). Use the dated XML speech segments, direct text and child tails, excluding embedded annotations. Parliamentary speech is not representative of chat.
* Tatoeba contributors, [Hungarian detailed sentences](https://downloads.tatoeba.org/exports/per_language/hun/hun_sentences_detailed.tsv.bz2), 12 Dec 2026 snapshot (rolling URL; retain the pinned local copy). [CC BY 2.0 FR](https://creativecommons.org/licenses/by/2.0/fr/); [terms](https://tatoeba.org/en/terms_of_use). The detailed export preserves sentence IDs and author fields. Retain the original locally; before release determine attribution requirements, resolve missing credits and provide notices for transformations. No sentences or usernames in binary outputs. Example sentences are not chat logs.
* [Magyar Ispell 1.9 via LibreOffice](https://github.com/LibreOffice/dictionaries/tree/79195b017e6d70151337856c59e7d13d311d6630/hu_HU), © Németh László and Godó Ferenc 2025, MPL 2.0 or LGPL v3+. Use `hu_HU.aff` and `hu_HU.dic`, retain README_hu_HU.txt. The extended list includes validated dictionary headwords, not just filtered corpus items. Review dictionary-derived material, notices and corresponding source obligations separately before distribution.

## Replay

From `ios/scripts` on Linux with CPython 3.11+, GNU sort and Hunspell 1.7.2 (C shared library, UTF-8 dictionary). Use a fresh work directory; the count files are trusted private intermediates. Do not mix snapshots. The same working directory can be used to rerun the model step without parsing XML again.

```sh
set -eu
python3 test-hu-counts.py
python3 hu_counts.py inputs work
python3 build-hu-model.py inputs work out  # or add --library /path/to/libhunspell-1.7.so.0
python3 hu_verify.py out
python3 hu_smoke.py out
python3 hu_holdout.py inputs out
python3 hu_language_probe.py inputs out
sha256sum out/hu.{hextm,validb,capitals}
```

## Decisions to test, not calibrated language rules

* Reserve IDs divisible by 20 before training. Use NFC and lowercase, Hungarian vowels plus ASCII letters up to 28 characters at extraction; the reference build validates forms up to 16 characters (bound Hunspell compound lookup time; --max-form can extend to 28). Commas can bridge a pair, other punctuation breaks it. No cross-segment or cross-example pairs. Exclude initial words from case evidence. Duplicates or near-duplicates may remain across splits.
* Weight one example occurrence as 48 speech occurrences. Reduce formulaic language by bounding formal relative frequency to four times the example rate plus a 40-count allowance at example scale. Cap example name counts at 100 when title case strongly dominates. Reduce affected pair masses by the smaller endpoint multiplier. These heuristics need comparison against other registers, especially for contacts and technical vocabulary.
* Require two raw observations and a dictionary match for the primary model. Title case is allowed only when observed internally. Keep both members of legitimate accent families; never delete one on the basis of relative frequency. Extra accepted forms are recognition-only. Require two actual example or five speech occurrences per source for pairs. Reuse the existing HXTM v3 writer, information-gain ranking and byte budget, and verify exact HXVB pack/unpack. `hu.words` is a diagnostic index, not a fourth app asset.
* Coverage is not correction accuracy. The ranking probe uses true previous words and the stored word/pair costs with backoff. It forces a choice between folded candidates, including valid plain words. It excludes out-of-core targets and never simulates touches, confidence thresholds, user dictionary, English competition, undo or iOS integration. A low plain-word preservation score warrants special attention before enabling automatic replacement.
* The capitalization file uses the existing lowercase-tab-percent convention, not German linguistic rules. Require at least 40 internal title/lowercase observations, 90% title share, three letters and model recognition. Ignore uppercase acronyms. HexOwnWords reads the sidecar; 95 triggers name handling. Round half up, capping values below 98 at 94 to avoid forcing ambiguous names. Verify actual iOS access separately.

## Local reference run — 13 December 2026

Base `d373262a104132300d77dd1928a8933511cd619d`. Counts from 423,126 training examples and 486,722 parliamentary segments (2,284,810 + 30,631,289 word occurrences). With the default settings, `hu.hextm` is 3,599,996 bytes with 150,000 words and 157,199 retained pairs out of 580,032 with positive gain. `hu.validb` adds 387,776 forms in 1,328,625 bytes. `hu.capitals` contains 1,127 rows in 15,445 bytes. These sizes are not a runtime memory measurement.

Held out 22,263 Tatoeba rows. Of 120,780 tokens, 95.61% are in the core and 97.31% recognized overall. For accented tokens, 92.32% and 95.54%; for all distinct types, 80.88% and 88.55%. Handwritten smoke checks found 43/44 everyday words, 19/22 inflections, 23/23 work words and 30/30 accent confusables recognized. `légyszi`, `házainkban`, `visszaírok`, `újraindítottam` were absent. Not all failures are length-related.

The core has 3,052 ambiguous folded families. On 5,800 ambiguous accented tokens, word frequency alone restored 4,395; previous context restored 4,814. On 19,057 already-plain ambiguous tokens those rules made 242 and 253 errors respectively. Requiring a two-unit cost advantage over a valid plain core word dropped false changes to 51 but restored only 4,257 accented tokens. This is exploratory, not an iOS setting. Prefer testing separate suggestion and replacement policies. For a future blind test use a fresh sample, including mixed English, real taps and correctly accented inputs.

`van még`, `tette meg`, `nem akar` and `egy sört` win their respective comparisons, but `egy sort` is also legitimate. `köszönöm` predicts `szépen` first yet still has parliamentary continuations such as `elnök` near the top. Do not infer casual chat quality from the coverage number. No per-word override was added.

Rebuilt twice from the same six hashed count files, including separate Hunspell passes. Byte comparisons matched for all three assets and the diagnostic index. Raw archive extraction was run once. To check the enclosed manifests, run `sha256sum -c /path/to/counts.sha256` from the work directory and similarly `output.sha256` from the output directory.

## Local integration

The existing model lookup uses the raw language code. With Spatial Autocorrect enabled the view installs both decoders. For EN–HU only, a complete HU bundle can stand in for an absent Apple HU dictionary. An English dictionary is still required. The fallback does not enable other language pairs.

The integrated capitals file supersedes the Stage 2 manifest: 45 capitalization scores changed with the conservative threshold; the keys, core and extended list are unchanged. SHA256: 8e30c1bda25cf751b7ea6228300cf343233545676d48ce8d9ddfbbe76797a93f. The original reproducibility checks apply to the earlier version.

Run scripts/check-hu-model.py on the bundle directory and scripts/test-hu-examples.py on the matching external output including hu.words. On macOS run HEXMobileTests (AutocorrectEngineTests and FullKeyboardEngineTests) with Spatial Autocorrect enabled. HEX_HU_CHALLENGES=1 in the test process adds exploratory targets; report separately. An unsigned archive alone is not a test run.
