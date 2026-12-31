#!/bin/zsh
# Tests, builds and packages dist/Litewren-<version>.dmg with a checksum.
# For a download that opens without warnings, set both of these (needs a paid Apple Developer account):
#   SIGN_ID="Developer ID Application: …"
#   NOTARY_PROFILE=<name saved with: xcrun notarytool store-credentials>
set -e
cd "${0:A:h}"
version=$(plutil -extract CFBundleShortVersionString raw Info.plist)
dmg=dist/Litewren-$version.dmg
[[ $1 == --skip-tests ]] || ./test.sh
./build.sh universal
codesign --verify --strict --deep build/Litewren.app
mkdir -p dist
stage=$(mktemp -d)
trap 'rm -rf $stage' EXIT
ditto build/Litewren.app $stage/Litewren.app
ln -s /Applications $stage/Applications
hdiutil create -quiet -volname "Litewren $version" -srcfolder $stage -fs HFS+ -format UDZO -imagekey zlib-level=9 -ov $dmg
if [[ -n $SIGN_ID ]]; then codesign --force --timestamp --sign "$SIGN_ID" $dmg; fi
if [[ -n $SIGN_ID && -n $NOTARY_PROFILE ]]; then
  xcrun notarytool submit $dmg --keychain-profile "$NOTARY_PROFILE" --wait
  xcrun stapler staple $dmg
else
  echo "Not notarized: people will have to allow the app in System Settings the first time."
fi
(cd dist && shasum -a 256 ${dmg:t} > ${dmg:t}.sha256)
echo "Ready: $dmg ($(du -h $dmg | cut -f1))"
