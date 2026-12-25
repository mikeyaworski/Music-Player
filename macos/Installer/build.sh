# Run by Xcode: puts the helper that installs updates in the app.
set -e
here="$PROJECT_DIR/Installer"
xpc="$TARGET_BUILD_DIR/$CONTENTS_FOLDER_PATH/XPCServices/Installer.xpc"
rm -rf "$xpc"
mkdir -p "$xpc/Contents/MacOS" "$TARGET_TEMP_DIR"
cp "$here/Info.plist" "$xpc/Contents/Info.plist"
built=""
for arch in $ARCHS; do
  xcrun swiftc -O -sdk "$SDKROOT" -module-name Installer \
    -target "$arch-apple-macos$MACOSX_DEPLOYMENT_TARGET" \
    -o "$TARGET_TEMP_DIR/installer-$arch" \
    "$here/main.swift" "$PROJECT_DIR/Runner/SelfUpdate.swift"
  lipo -create "$TARGET_TEMP_DIR/installer-$arch" $built -output "$TARGET_TEMP_DIR/installer"
  built="$TARGET_TEMP_DIR/installer"
done
cp "$TARGET_TEMP_DIR/installer" "$xpc/Contents/MacOS/Installer"
codesign --force --sign "${EXPANDED_CODE_SIGN_IDENTITY:--}" "$xpc"
