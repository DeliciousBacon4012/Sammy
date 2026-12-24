#!/bin/zsh
# The one check before a commit counts, the same in Billy, Sammy, and Manny: the shared parts
# are untouched, the app builds with warnings as errors, and every test passes. It uses the .dev
# bundle ID, so the test copy never shares the real app's permissions, keys, or settings.
# What differs between the apps is in scripts/app.sh.
set -euo pipefail
cd "${0:A:h}/.."
source scripts/app.sh

scripts/shared.sh check
before_check

skips=()
for test in $SKIP_TESTS; do skips+=("-skip-testing:$test"); done
xcodebuild -project $APP.xcodeproj -scheme $APP -destination "platform=macOS,arch=$(uname -m)" \
  -derivedDataPath "${DERIVED_DATA:-build/check}" -quiet \
  CODE_SIGNING_ALLOWED=NO \
  PRODUCT_BUNDLE_IDENTIFIER=io.github.deliciousbacon4012.$APP.dev \
  SWIFT_TREAT_WARNINGS_AS_ERRORS=YES \
  test $skips

echo "check.sh: build and tests passed with no warnings"
