#!/bin/zsh
# Builds a public release from this checkout: Release, universal, signed ad hoc (no certificate,
# so no personal name inside), stripped. It checks the signature and looks for anything personal,
# makes the DMG with an Applications link, signs it for Sparkle, and prints the appcast item.
#
#   scripts/release.sh
#
# The version and build come from the project. Sparkle's key comes from the login Keychain
# (account "sammy"), or from the exported backup when SPARKLE_KEY_FILE names it.
set -euo pipefail
cd "${0:A:h}/.."

out=build/release
rm -rf $out
xcodebuild build -project Sammy.xcodeproj -scheme Sammy -configuration Release \
  -destination 'generic/platform=macOS' -derivedDataPath $out -quiet \
  CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY=- DEVELOPMENT_TEAM= \
  DEPLOYMENT_POSTPROCESSING=YES STRIP_INSTALLED_PRODUCT=YES

app=$out/Build/Products/Release/Sammy.app
plist=$PWD/$app/Contents/Info.plist
version=$(defaults read $plist CFBundleShortVersionString)
build=$(defaults read $plist CFBundleVersion)

# Signed ad hoc with the hardened runtime, and Sparkle inside.
codesign --verify --deep --strict $app
signing=$(codesign -dvvv $app 2>&1)
[[ $signing == *"Signature=adhoc"* ]] || { print -u2 "Sammy isn't signed ad hoc."; exit 1; }
[[ $signing == *"runtime"* ]] || { print -u2 "The hardened runtime is off."; exit 1; }
[[ -d $app/Contents/Frameworks/Sparkle.framework ]] || { print -u2 "Sparkle.framework is missing."; exit 1; }

# Nothing personal: this Mac's home folder, the owner's name, or the git email.
binaries=($app/Contents/MacOS/Sammy $app/Contents/Frameworks/Sparkle.framework/Versions/B/Sparkle)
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
dmg=$out/Sammy-$version.dmg
hdiutil create -quiet -volname Sammy -srcfolder $stage -format UDZO $dmg
rm -rf $stage

sign=$out/SourcePackages/artifacts/sparkle/Sparkle/bin/sign_update
if [[ -n ${SPARKLE_KEY_FILE:-} ]]; then
  signature=$($sign --ed-key-file $SPARKLE_KEY_FILE $dmg)
else
  signature=$($sign --account sammy $dmg)
fi

print "Built $dmg"
print "SHA-256 $(shasum -a 256 $dmg | cut -d' ' -f1)"
print "\nAdd this at the top of appcast.xml's channel, with the release notes in <description>:\n"
cat <<ITEM
    <item>
      <title>Sammy $version</title>
      <pubDate>$(LC_ALL=C date -R)</pubDate>
      <sparkle:version>$build</sparkle:version>
      <sparkle:shortVersionString>$version</sparkle:shortVersionString>
      <sparkle:minimumSystemVersion>26.0</sparkle:minimumSystemVersion>
      <description><![CDATA[
        <ul><li></li></ul>
      ]]></description>
      <enclosure url="https://github.com/DeliciousBacon4012/Sammy/releases/download/v$version/Sammy-$version.dmg" type="application/octet-stream" $signature />
    </item>
ITEM
