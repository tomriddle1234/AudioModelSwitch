#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .build dist
export CLANG_MODULE_CACHE_PATH="$PWD/.build/Modules"
sw=(swiftc -module-cache-path "$CLANG_MODULE_CACHE_PATH" -target arm64-apple-macos14.0 -swift-version 5)
bin="${CAMILLA_BIN:-../calibration_5ch/tools/camilladsp}"
if [[ ! -f "$bin" ]]; then
  bin=.build/camilladsp
  if [[ ! -f "$bin" ]]; then
    curl -fLsS https://github.com/HEnquist/camilladsp/releases/download/v4.1.3/camilladsp-macos-aarch64.tar.gz -o .build/camilla.tar.gz
    echo '70628ac7b66f67da04522e9040d484c2cbd61e9379d227c595f46dc61355bef8  .build/camilla.tar.gz' | shasum -a 256 -c -
    tar -xzf .build/camilla.tar.gz -C .build camilladsp
  fi
fi
echo "45657efe34c75f89957b58b3f78ea631025af64b90fa438dbfa02a93ca1dad53  $bin" | shasum -a 256 -c -
app='dist/Audio Model Switch Pro.app'
bundle="$app/Contents"
mkdir -p "$bundle/MacOS" "$bundle/Resources"
"${sw[@]}" -O -whole-module-optimization Sources/*.swift -o .build/AudioModelSwitchPro
cp .build/AudioModelSwitchPro "$bundle/MacOS/"
cp "$bin" "$bundle/Resources/camilladsp"
cp Resources/{filters.json,bass.example.json,T10-measured.json,measurements.json,combined.json} "$bundle/Resources/"
cp Resources/Info.plist "$bundle/"
if [[ "${REBUILD_ICON:-0}" == "1" ]]; then
  "${sw[@]}" Scripts/icon.swift -o .build/icon
  .build/icon
  iconutil -c icns .build/Monitor.iconset -o Resources/Monitor.icns
fi
cp Resources/Monitor.icns "$bundle/Resources/"
plutil -lint "$bundle/Info.plist"
codesign --force -s - "$app"
codesign --verify --strict "$app"
"$bundle/MacOS/AudioModelSwitchPro" --validate
if [[ "${1:-}" == "--test" ]]; then
  "$bundle/MacOS/AudioModelSwitchPro" --self-test
  "${sw[@]}" Sources/{Models,DSP}.swift Tests/DSPTests.swift -o .build/dsp-tests
  .build/dsp-tests "$bundle/Resources/camilladsp"
  "${sw[@]}" Sources/{Models,Hardware}.swift Tests/HardwareTests.swift -o .build/hw-tests
  .build/hw-tests
  python3 -B Tests/test_fit_sub.py
fi

if [[ "${1:-}" == "--benchmark" ]]; then
  mkdir -p .build/bench
  cp Resources/*.json .build/bench/
  "${sw[@]}" -O -whole-module-optimization Sources/{Models,DSP,Session,Fader,Hardware,Engine}.swift \
    Tests/ProfileBenchmark.swift -o .build/bench/profile
  .build/bench/profile
fi
