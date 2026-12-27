# Run by Xcode: puts the helpers in the app. They do what its sandbox forbids.
set -e

# Builds the helper in the folder $1, together with the file $2 of the app.
helper() {
  here="$PROJECT_DIR/$1"
  xpc="$TARGET_BUILD_DIR/$CONTENTS_FOLDER_PATH/XPCServices/$1.xpc"
  rm -rf "$xpc"
  mkdir -p "$xpc/Contents/MacOS" "$TARGET_TEMP_DIR"
  cp "$here/Info.plist" "$xpc/Contents/Info.plist"
  built=""
  for arch in $ARCHS; do
    xcrun swiftc -O -sdk "$SDKROOT" -module-name "$1" \
      -target "$arch-apple-macos$MACOSX_DEPLOYMENT_TARGET" \
      -o "$TARGET_TEMP_DIR/$1-$arch" \
      "$here/main.swift" "$PROJECT_DIR/Runner/$2"
    lipo -create "$TARGET_TEMP_DIR/$1-$arch" $built -output "$TARGET_TEMP_DIR/$1"
    built="$TARGET_TEMP_DIR/$1"
  done
  cp "$TARGET_TEMP_DIR/$1" "$xpc/Contents/MacOS/$1"
  codesign --force --sign "${EXPANDED_CODE_SIGN_IDENTITY:--}" "$xpc"
}

helper Installer SelfUpdate.swift
helper Tools ToolRun.swift
