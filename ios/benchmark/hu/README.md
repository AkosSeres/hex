# HEX HU • contextual benchmark v1

Use inside the local Stage 3 tree (Python 3.11+, no -O). The attached patch replaces, not stacks on, the Stage 3 patch against d373262a. No keyboard assets included. Generated test extension lives in the same Swift file to access a private fixture. When changing cases, replace the generated section including markers with `python3 bench.py swift`; update the suite size test deliberately. `python3 test_bench.py` checks fixture synchronization and simulates the gate, NOT keyboard results.

From ios/benchmark/hu run `python3 bench.py rank /path/to/model --baseline rank.tsv --out current.tsv` on matching hu.words + hu.hextm (v1 edd55e9c2a2c9a842b034db57aab58249c89e8b7d36dda3f6bc2583952649233). Stable IDs hash the level and marked gold text. No training from these fixtures. Handwritten diagnostic probes, not a representative or blind evaluation. Each is one intended reading; other readings can be valid. Keep the held-out corpus evaluation separate.

L0 isolated. L1/2/3 distinguish targets from the first/second/third preceding word, with the nearer context identical. L4 marks an earlier *target, distinguished by later words. L5 shares at least three preceding words. A pair is solved only if both outputs match. E preserves English, M mixes languages. Raw inputs strip all Hungarian vowel accents. Rank mode scores ONLY the target with the correct previous word, not the whole decoded sentence. `<absent>` means no folded core candidate, not necessarily unknown in extended vocabulary. L4 is scored before later evidence; no retroactive action in this ranker.

On macOS, run HEXMobileTests/AutocorrectEngineTests using the bundled models. Save raw unfiltered XCTest console including HUPROBE lines. Run `python3 bench.py ios console.log --out first-ios.tsv`; review and freeze that independently, then add `--baseline first-ios.tsv` on later runs. Keep Xcode and scorer exit codes as separate gates. XCTest probes collect observations, not accuracy assertions: only the scorer compares the full output including final space. HU-first QWERTZ + English, no Apple HU dictionary advertised. Existing separate layout/order tests remain. Frozen first-ios.tsv: run 49135041785, b77558f, 145 required and 125 known misses. The active baseline ios-v2.tsv is run 49139144304 (e861257), with both unexpected successes promoted: 147 required, 123 known misses. Nine exploratory output assertions are non-strict expected failures; setup failures and the mandatory meeting and English tests still block CI.

A first observed match becomes required; misses are known failures, not blocking. A newly fixed miss is unexpected success until reviewed and promoted to required in the frozen baseline. Required misses, missing iOS logs or removed IDs block. Never overwrite the frozen baseline with each run. Pair-level improvements matter more than swapping winners. Rank and iOS results cannot be interchanged.

### V3 context experiment

From `ios`, run `python3 scripts/hu_revision_probe.py MODEL_DIR hun_sentences_detailed.tsv.bz2`
with `hu.words` and `hu.hextm` from the same model build. This is a development
screen, not a blind test: the reserved rows were used to compare thresholds.
On 22,263 reserved sentences, among proposed additional edits the left-only
rule matched 85 tokens and missed 7. The relaxed right-context rule matched
354 and missed 20. The selected rule matched 308 and missed 9. Counts use
accent-stripped targets with gold neighbours, not whole typed phrases.

Only a unique single-accent alternative in the core vocabulary is eligible.
Require an observed right pair, at least 1.5 nats of right-side gain, and a
combined gain of 1.25 nats initially or 2.4 mid-phrase. A literal left pair
vetoes revision. In the engine the following word must also lean Hungarian;
keep the original tap decoder threshold and the frozen V2 gate unchanged.
