#!/bin/bash

set -e

if [ ! -e ../yubiswitch/yubiswitch-Info.plist ]; then
  echo "Can't extrapolate bundle version."
  echo "Are you executing this from whiting the dmg/ dir?"
  exit 1
fi

VERSION=$(grep CFBundleShortVersionString ../yubiswitch/yubiswitch-Info.plist \
  -A1 | tail -1 | perl -lne 'print $1 if /<string>(.*)<\/string>/')

echo "Version: $VERSION"
SRC_BINARY=$1
if [ -z "$SRC_BINARY" ]; then
  echo "Can find yubiswitch.app, make sure you have built a 'release' binary"
  exit 1
fi
OUTPUT=/tmp/yubiswitch_$VERSION.dmg

tmpdir=$(mktemp -d -t yubiswitch)
echo "Tempdir: $tmpdir"

echo "Copying skeleton contents to $tmpdir"
cp -R skeleton/ $tmpdir

APP_NAME=$(basename "${SRC_BINARY%/}")

echo "Copying $SRC_BINARY to $tmpdir"
rsync -a "$SRC_BINARY" $tmpdir/

# Notarize and staple the app itself, not just the disk image. The DMG's
# ticket stays with the DMG, so an app dragged out of it has no ticket of
# its own and needs a network round trip to Apple on first launch.
zipdir=$(mktemp -d -t yubiswitchzip)
echo "Notarizing $APP_NAME"
ditto -c -k --keepParent "$tmpdir/$APP_NAME" "$zipdir/$APP_NAME.zip"
xcrun notarytool submit "$zipdir/$APP_NAME.zip" \
  --keychain-profile YubiswitchNotary --wait
xcrun stapler staple "$tmpdir/$APP_NAME"
rm -rf "$zipdir"

# The DMG-level check below passes even when the app inside has no ticket,
# so the app has to be checked on its own.
syspolicy_check distribution "$tmpdir/$APP_NAME"

echo "Creating new disk image at $OUTPUT"
hdiutil create -volName yubiswitch -srcfolder $tmpdir $OUTPUT
sync
sync

if [ ! $OUTPUT ]; then
  echo "can't find $OUTPUT!"
  exit 1
fi

echo "Signing and notarizing $OUTPUT"
codesign -s "Developer ID Application: Supratude Limited (YX97W249KL)" $OUTPUT
xcrun notarytool submit $OUTPUT --keychain-profile YubiswitchNotary --wait
xcrun stapler staple $OUTPUT

echo "Verifying"
xcrun stapler validate $OUTPUT
syspolicy_check distribution $OUTPUT

echo "Removing tmpdir"
rm -rf $tmpdir
