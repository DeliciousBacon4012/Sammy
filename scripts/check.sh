#!/bin/zsh
# The one check before a commit counts: builds Sammy with warnings as errors and runs every
# test under the .dev bundle ID, so the test copy never shares the real app's Full Disk
# Access entry.
set -euo pipefail
cd "${0:A:h}/.."

xcodebuild -project Sammy.xcodeproj -scheme Sammy -destination 'platform=macOS' \
  -derivedDataPath "${DERIVED_DATA:-build/check}" -quiet \
  CODE_SIGNING_ALLOWED=NO \
  PRODUCT_BUNDLE_IDENTIFIER=io.github.deliciousbacon4012.Sammy.dev \
  SWIFT_TREAT_WARNINGS_AS_ERRORS=YES \
  test

echo "check.sh: build and tests passed with no warnings"
