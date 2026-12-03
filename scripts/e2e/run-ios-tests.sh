#!/usr/bin/env bash
# Diagnostic branch only; never merge this override into main.
set -euo pipefail
lane="${1:-smoke}"
mkdir -p artifacts/e2e/ios
xcodebuild -version
xcrun simctl list runtimes
if [[ "$lane" == smoke ]]; then
  git fetch origin 63365c2e048c0b65a4f50c67dd209af811ecb8ca
  git show 63365c2e048c0b65a4f50c67dd209af811ecb8ca:ios/StillPointAppUITests/DynamicTypeReflowUITests.swift > ios/StillPointAppUITests/DynamicTypeReflowUITests.swift
fi
xcrun simctl list devices available -j > /tmp/1259-devices.json
xcrun simctl list runtimes -j > /tmp/1259-runtimes.json
device_id="$(python3 - <<'PY'
import json,subprocess
j=json.load(open('/tmp/1259-devices.json'))
for runtime,devices in j['devices'].items():
 for d in devices:
  if d['name']=='iPhone SE (3rd generation)' and d.get('isAvailable'):
   print(d['udid']);raise SystemExit
runtimes=json.load(open('/tmp/1259-runtimes.json'))['runtimes']
runtime=next(r['identifier'] for r in runtimes if r.get('isAvailable') and '.iOS-' in r['identifier'])
print(subprocess.check_output(['xcrun','simctl','create','Issue 1259 iPhone SE','com.apple.CoreSimulator.SimDeviceType.iPhone-SE-3rd-generation',runtime],text=True).strip())
PY
)"
printf 'Lane %s: iPhone SE %s\n' "$lane" "$device_id"
xcodebuild test -project ios/StillPoint.xcodeproj -scheme StillPoint \
 -destination "platform=iOS Simulator,id=$device_id" \
 -parallel-testing-enabled NO \
 -only-testing:StillPointAppUITests/DynamicTypeReflowUITests/testSessionControlsStayReachableAtLargestAccessibilitySize \
 -resultBundlePath "artifacts/e2e/ios/$lane.xcresult" \
 CODE_SIGNING_ALLOWED=NO | tee "artifacts/e2e/ios/$lane.log"
