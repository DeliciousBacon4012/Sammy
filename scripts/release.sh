#!/bin/zsh
# Builds a release from this checkout, the same way in Billy, Sammy, and Manny: Release, universal,
# signed ad hoc (no certificate, so no personal name inside), stripped. It checks the signature and
# looks for anything personal, and makes the DMG with an Applications link. For an app that updates
# itself it also signs the DMG for Sparkle and prints the appcast item. Nothing is published.
#
#   scripts/release.sh              the real thing
#   UNSIGNED=1 scripts/release.sh   everything but Sparkle's signature, to try the build
#
# The version and build come from the project. Sparkle's key comes from the login Keychain
# (the account is the app's name in lowercase), or from the exported backup when
# SPARKLE_KEY_FILE names it.
set -euo pipefail
cd "${0:A:h}/.."
source scripts/app.sh

# An app updates itself when its project includes Sparkle.
if grep -q sparkle-project/Sparkle $APP.xcodeproj/project.xcproj; then sparkle=1; else sparkle=0; fi

out=build/release
rm -rf $out
xcodebuild build -project $APP.xcodeproj -scheme $APP -configuration Release \
  -destination 'generic/platform=macOS' -derivedDataPath $out -quiet \
  CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY=- DEVELOPMENT_TEAM= CODE_SIGN_INJECT_BASE_ENTITLEMENTS=NO \
  DEPLOYMENT_POSTPROCESSING=YES STRIP_INSTALLED_PRODUCT=YES

app=$out/Build/Products/Release/$APP.app
plist=$PWD/$app/Contents/Info.plist
version=$(defaults read $plist CFBundleShortVersionString)
build=$(defaults read $plist CFBundleVersion)

# Signed ad hoc with the hardened runtime. A keychain group needs a team, and macOS won't open an
# ad hoc app that claims one; get-task-allow would let another process read the app's memory.
codesign --verify --deep --strict $app
signing=$(codesign -dvvv $app 2>&1)
[[ $signing == *"Signature=adhoc"* ]] || { print -u2 "$APP isn't signed ad hoc."; exit 1; }
[[ $signing == *"runtime"* ]] || { print -u2 "The hardened runtime is off."; exit 1; }
entitlements=$(codesign -d --entitlements - $app 2>&1)
for word in keychain-access-groups get-task-allow; do
  [[ $entitlements != *"$word"* ]] || { print -u2 "The release has the $word entitlement."; exit 1; }
done
archs=$(lipo -archs $app/Contents/MacOS/$APP)
[[ $archs == *x86_64* && $archs == *arm64* ]] || { print -u2 "$APP isn't universal."; exit 1; }
binaries=($app/Contents/MacOS/$APP)
if (( sparkle )); then
  [[ -d $app/Contents/Frameworks/Sparkle.framework ]] || { print -u2 "Sparkle.framework is missing."; exit 1; }
  [[ $entitlements == *"disable-library-validation"* ]] || { print -u2 "Library validation is on, so Sparkle won't load."; exit 1; }
  binaries+=($app/Contents/Frameworks/Sparkle.framework/Versions/B/Sparkle)
fi

# Nothing personal: this Mac's home folder, the owner's name, or the git email.
personal=("$HOME/" "$(git config user.email || true)" "$(id -F 2>/dev/null || true)")
for word in $personal; do
  [[ ${#word} -ge 4 ]] || continue
  if [[ $(strings -a $binaries) == *"$word"* ]]; then
    print -u2 "Found something personal in the app: $word"
    exit 1
  fi
done

stage=$(mktemp -d)
cp -R $app $stage/
ln -s /Applications $stage/Applications
dmg=$out/$APP-$version.dmg
hdiutil create -quiet -volname $APP -srcfolder $stage -format UDZO $dmg
rm -rf $stage

print "Built $dmg"
print "SHA-256 $(shasum -a 256 $dmg | cut -d' ' -f1)"
if (( ! sparkle )); then exit 0; fi
if [[ -n ${UNSIGNED:-} ]]; then print "Not signed for Sparkle, so don't publish this one."; exit 0; fi

sign=$out/SourcePackages/artifacts/sparkle/Sparkle/bin/sign_update
if [[ -n ${SPARKLE_KEY_FILE:-} ]]; then
  signature=$($sign --ed-key-file $SPARKLE_KEY_FILE $dmg)
else
  signature=$($sign --account ${APP:l} $dmg)
fi

print "\nAdd this at the top of appcast.xml's channel, with the release notes in <description>:\n"
cat <<ITEM
    <item>
      <title>$APP $version</title>
      <pubDate>$(LC_ALL=C date -R)</pubDate>
      <sparkle:version>$build</sparkle:version>
      <sparkle:shortVersionString>$version</sparkle:shortVersionString>
      <sparkle:minimumSystemVersion>26.0</sparkle:minimumSystemVersion>
      <description><![CDATA[
        <ul><li></li></ul>
      ]]></description>
      <enclosure url="https://github.com/DeliciousBacon4012/${DOWNLOADS:-$APP}/releases/download/v$version/$APP-$version.dmg" type="application/octet-stream" $signature />
    </item>
ITEM
