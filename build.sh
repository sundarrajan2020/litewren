#!/bin/zsh
# Builds build/Litewren.app. Needs only the Xcode command line tools.
#   ./build.sh             for this Mac
#   ./build.sh universal   for Apple silicon and Intel
# Set SIGN_ID to a "Developer ID Application" certificate to sign for distribution.
set -e
cd "${0:A:h}"
mkdir -p build
archs=($(uname -m)); [[ $1 == universal ]] && archs=(arm64 x86_64)
# Marks the app as built for macOS 26, whatever SDK is installed. Keep this: without it, macOS 26
# draws the smaller window buttons of older versions.
modern=(-Xlinker -platform_version -Xlinker macos -Xlinker 14.0 -Xlinker 26.0)
parts=(); jobs=()
for a in $archs; do
  swiftc -Osize -wmo -Xlinker -dead_strip $modern -swift-version 5 -parse-as-library -target $a-apple-macosx14.0 Sources/*.swift -o build/Litewren-$a & jobs+=($!)
  parts+=(build/Litewren-$a)
done
for j in $jobs; do wait $j; done
app=build/Litewren.app
rm -rf $app
mkdir -p $app/Contents/{MacOS,Resources}
lipo -create $parts -output $app/Contents/MacOS/Litewren
rm -f $parts
strip -x $app/Contents/MacOS/Litewren
cp Info.plist $app/Contents/
cp AppIcon.icns $app/Contents/Resources/
sign=(--force --options runtime --entitlements Litewren.entitlements --sign "${SIGN_ID:--}")
[[ -n $SIGN_ID ]] && sign+=(--timestamp)
codesign $sign $app
echo "Built $app ($(du -sh $app | cut -f1), $archs)"
