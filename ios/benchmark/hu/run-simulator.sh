#!/bin/bash
# From a trusted checkout on a Mac, with XcodeGen, Python 3.11+ and bundled HU assets.
set -euo pipefail
cd "$(dirname "$0")/../.."
: "${HU_SIMULATOR_UDID:?choose an available iPhone simulator with xcrun simctl list devices available}"
out=$(mktemp -d "${RUNNER_TEMP:-/tmp}/hu-tests.XXXXXXXX")
echo "Local results: $out"
command -v xcodegen >/dev/null
python3 -c 'import sys; assert sys.version_info >= (3,11) and __debug__'
python3 benchmark/hu/test_bench.py
python3 scripts/check-hu-model.py HEXKeyboard/TypingModel
shasum -a 256 HEXKeyboard/TypingModel/hu.{hextm,validb,capitals} > "$out/model.sha256"
sh ci_scripts/ci_post_clone.sh
xc=0
xcodebuild test -project HEXMobile.xcodeproj -scheme HEXMobile \
  'SWIFT_ACTIVE_COMPILATION_CONDITIONS=$(inherited) HU_SIMULATOR_BENCHMARK' \
  -destination "platform=iOS Simulator,id=$HU_SIMULATOR_UDID" \
  -derivedDataPath "$out/derived" -resultBundlePath "$out/tests.xcresult" \
  -disableAutomaticPackageResolution -onlyUsePackageVersionsFromResolvedFile \
  -parallel-testing-enabled NO -only-testing:HEXMobileTests/AutocorrectEngineTests \
  -only-testing:HEXMobileTests/StreamingAudioResamplerTests \
  -only-testing:HEXMobileTests/HexConnectionTests -only-testing:HEXMobileTests/KeyboardBridgeTests \
  -only-testing:HEXMobileTests/FullKeyboardEngineTests/testHungarianTypesAndSwitches \
  2>&1 | tee "$out/console.log" || xc=$?
score=0
python3 benchmark/hu/bench.py ios "$out/console.log" --out "$out/current.tsv" --baseline benchmark/hu/ios-v2.tsv || score=$?
echo "xcodebuild=$xc benchmark=$score"
[[ $xc == 0 && $score == 0 ]]
