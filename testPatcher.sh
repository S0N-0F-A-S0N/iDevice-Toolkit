#!/bin/bash
set -e

echo "🧪 Starting IPA Patcher Test (Bash Implementation)..."

# --- Setup ---
cleanup() {
    echo "🧹 Cleaning up..."
    rm -f *.deb *.ipa
    rm -rf validation_dir patch_dir zip_temp Library
    rm -rf data.tar.* control.tar.* debian-binary
    echo "✅ Cleanup complete."
}
trap cleanup EXIT

# --- Create Test IPA ---
echo "📦 Preparing dummy app and creating a temporary IPA..."
if [ ! -d "/tmp/TestIPA/Payload" ]; then echo "❌ Error: /tmp/TestIPA/Payload not found."; exit 1; fi

# Create a dummy executable inside the .app bundle to make it more realistic
TEST_APP_DIR="/tmp/TestIPA/Payload/TestApp.app"
if [ ! -d "$TEST_APP_DIR" ]; then echo "❌ Error: $TEST_APP_DIR not found."; exit 1; fi
DUMMY_EXECUTABLE_NAME=$(basename "$TEST_APP_DIR" .app)
touch "$TEST_APP_DIR/$DUMMY_EXECUTABLE_NAME"
chmod +x "$TEST_APP_DIR/$DUMMY_EXECUTABLE_NAME"
echo "  - Created dummy executable: $TEST_APP_DIR/$DUMMY_EXECUTABLE_NAME"

(cd /tmp/TestIPA/Payload && zip -r -q /app/Test.ipa .)
if [ ! -f "Test.ipa" ]; then echo "❌ Error: Failed to create Test.ipa."; exit 1; fi
echo "📦 Test.ipa created successfully."

# --- Get Dylib ---
echo "🌐 Downloading and extracting tweak..."
DEB_URL="https://udevsharold.github.io/repo/debs/com.udevs.bannersounds12crashfix_0.0.1_iphoneos-arm.deb"
DEB_FILE=$(basename "$DEB_URL")
wget -q -O "$DEB_FILE" "$DEB_URL"
ar -x "$DEB_FILE"
tar -xf data.tar.lzma
DYLIB_PATH=$(find Library -name "*.dylib" | head -n 1)
if [ -z "$DYLIB_PATH" ]; then echo "❌ Error: Could not find .dylib in tweak."; exit 1; fi
DYLIB_NAME=$(basename "$DYLIB_PATH")
echo "👍 Found dylib: $DYLIB_PATH"

# --- Patching Logic (in Bash) ---
echo "🛠️ Starting patching process..."
mkdir -p patch_dir
unzip -q Test.ipa -d patch_dir

APP_BUNDLE_PATH=$(find patch_dir -name "*.app" -type d | head -n 1)
if [ -z "$APP_BUNDLE_PATH" ]; then echo "❌ Error: Could not find .app bundle in patch_dir."; exit 1; fi
EXECUTABLE_NAME=$(basename "$APP_BUNDLE_PATH" .app)
EXECUTABLE_PATH="$APP_BUNDLE_PATH/$EXECUTABLE_NAME"
if [ ! -f "$EXECUTABLE_PATH" ]; then echo "❌ Error: Could not find executable: $EXECUTABLE_PATH"; exit 1; fi

echo "  - Copying dylib to Frameworks directory..."
FRAMEWORKS_DIR="$APP_BUNDLE_PATH/Frameworks"
mkdir -p "$FRAMEWORKS_DIR"
cp "$DYLIB_PATH" "$FRAMEWORKS_DIR/"

echo "  - Injecting dylib with optool..."
OPTOOL_PATH="'iDevice Toolkit/Vendor/optool'"
INJECTION_PATH="@executable_path/Frameworks/$DYLIB_NAME"
eval $OPTOOL_PATH inject -p "$INJECTION_PATH" -t "$EXECUTABLE_PATH"

echo "  - Re-signing application..."
SIGNING_IDENTITY=$(security find-identity -v -p codesigning | head -n 1 | grep -o '".*"' | tr -d '"' || true)
if [ -z "$SIGNING_IDENTITY" ]; then
    echo "⚠️ Warning: No signing identity found. Skipping re-signing."
else
    codesign -f -s "$SIGNING_IDENTITY" --timestamp=none "$APP_BUNDLE_PATH"
    echo "  - Signed with identity: $SIGNING_IDENTITY"
fi

echo "  - Zipping patched payload into a valid IPA structure..."
mkdir -p zip_temp/Payload
mv "$APP_BUNDLE_PATH" zip_temp/Payload/
(cd zip_temp && zip -r -q /app/Patched.ipa .)
if [ ! -f "Patched.ipa" ]; then echo "❌ Error: Failed to create Patched.ipa."; exit 1; fi
echo "✅ Patching complete."


# --- Validate Injection ---
echo "🔎 Validating injection..."
mkdir -p validation_dir
unzip -q Patched.ipa -d validation_dir

VALIDATION_APP_BUNDLE_PATH=$(find validation_dir/Payload -name "*.app" -type d | head -n 1)
if [ -z "$VALIDATION_APP_BUNDLE_PATH" ]; then echo "❌ Error: Could not find .app bundle in validation_dir/Payload."; exit 1; fi
VALIDATION_EXECUTABLE_NAME=$(basename "$VALIDATION_APP_BUNDLE_PATH" .app)
VALIDATION_EXECUTABLE_PATH="$VALIDATION_APP_BUNDLE_PATH/$VALIDATION_EXECUTABLE_NAME"

echo "  - Checking for injection of $DYLIB_NAME..."
if otool -L "$VALIDATION_EXECUTABLE_PATH" | grep -q "$DYLIB_NAME"; then
    echo "✅ SUCCESS: dylib injection confirmed!"
else
    echo "❌ FAILURE: dylib injection not found in binary."
    echo "--- otool -L output ---"
    otool -L "$VALIDATION_EXECUTABLE_PATH"
    echo "-----------------------"
    exit 1
fi

echo "🎉 Test finished successfully."
exit 0
