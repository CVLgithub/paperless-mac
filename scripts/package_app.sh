#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
DIST_DIR="${ROOT_DIR}/dist"
APP_NAME="PaperlessMac"
APP_BUNDLE="${DIST_DIR}/${APP_NAME}.app"
ZIP_PATH="${DIST_DIR}/${APP_NAME}-macos10.15-x86_64.zip"
BINARY_PATH="${1:-${ROOT_DIR}/.build/x86_64-apple-macosx/release/${APP_NAME}}"

if [[ ! -f "${BINARY_PATH}" ]]; then
  echo "ERROR: Built binary not found at ${BINARY_PATH}" >&2
  exit 1
fi

rm -rf "${DIST_DIR}"
mkdir -p "${APP_BUNDLE}/Contents/MacOS" "${APP_BUNDLE}/Contents/Resources"

cp "${BINARY_PATH}" "${APP_BUNDLE}/Contents/MacOS/${APP_NAME}"
chmod +x "${APP_BUNDLE}/Contents/MacOS/${APP_NAME}"

printf 'APPL????' > "${APP_BUNDLE}/Contents/PkgInfo"

# Generate AppIcon.icns
ICONSET_DIR="${DIST_DIR}/AppIcon.iconset"
swift "${ROOT_DIR}/scripts/generate_icon.swift" "${ICONSET_DIR}"
iconutil -c icns "${ICONSET_DIR}" -o "${APP_BUNDLE}/Contents/Resources/AppIcon.icns"
rm -rf "${ICONSET_DIR}"

APP_VERSION="${APP_VERSION:-1.0.3}"
APP_BUILD_NUMBER="${APP_BUILD_NUMBER:-8}"

# Sparkle brings the updates. Its XPC services are only for apps in a sandbox, the headers only for building.
FRAMEWORK="${APP_BUNDLE}/Contents/Frameworks/Sparkle.framework"
BUILT_FRAMEWORK="$(dirname "${BINARY_PATH}")/Sparkle.framework"
if [[ ! -d "${BUILT_FRAMEWORK}" ]]; then
  echo "ERROR: Sparkle.framework not found next to the binary" >&2
  exit 1
fi
mkdir -p "${APP_BUNDLE}/Contents/Frameworks"
ditto --arch x86_64 "${BUILT_FRAMEWORK}" "${FRAMEWORK}"
for part in XPCServices Headers PrivateHeaders Modules; do
  rm -rf "${FRAMEWORK:?}/${part}" "${FRAMEWORK:?}/Versions/B/${part}"
done
SPARKLE_LICENSE="$(find "${ROOT_DIR}/.build/artifacts" -path "*/Sparkle/LICENSE" | head -1)"
cp "${SPARKLE_LICENSE}" "${APP_BUNDLE}/Contents/Resources/Sparkle-LICENSE.txt"

# The public half of the key that signs updates. The app only takes what the private half has signed, so a new key
# cuts off every installed app: they would need one more update by hand.
UPDATE_PUBLIC_KEY="T4spkQTj8Y29N4DU+kh3n6DCMjSHSVgyMNSflAbGJO8="
UPDATE_FEED="https://github.com/CVLgithub/paperless-mac/releases/latest/download/appcast.xml"

# Document types: "Open with" and the Dock. The rank "Alternate" leaves the usual apps the default ones.
# Services: without the empty context the entry has to be switched on in the system settings first. There is no
# NSPortName, because AppKit picks the name of the port by itself (see FileImporter.registerService).
# Imported types: Catalina does not know WebP and Markdown by itself.
cat > "${APP_BUNDLE}/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>de</string>
    <key>CFBundleDisplayName</key>
    <string>Paperless</string>
    <key>CFBundleDocumentTypes</key>
    <array>
        <dict>
            <key>CFBundleTypeName</key>
            <string>Dokument</string>
            <key>CFBundleTypeRole</key>
            <string>Viewer</string>
            <key>LSHandlerRank</key>
            <string>Alternate</string>
            <key>LSItemContentTypes</key>
            <array>
                <string>com.adobe.pdf</string>
                <string>public.png</string>
                <string>public.jpeg</string>
                <string>public.tiff</string>
                <string>com.compuserve.gif</string>
                <string>org.webmproject.webp</string>
                <string>public.plain-text</string>
                <string>org.openxmlformats.wordprocessingml.document</string>
                <string>org.openxmlformats.spreadsheetml.sheet</string>
                <string>org.oasis-open.opendocument.text</string>
            </array>
        </dict>
    </array>
    <key>CFBundleExecutable</key>
    <string>PaperlessMac</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>de.cvl.paperless-mac</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleLocalizations</key>
    <array>
        <string>de</string>
    </array>
    <key>CFBundleName</key>
    <string>Paperless</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>${APP_VERSION}</string>
    <key>CFBundleVersion</key>
    <string>${APP_BUILD_NUMBER}</string>
    <key>LSApplicationCategoryType</key>
    <string>public.app-category.productivity</string>
    <key>LSMinimumSystemVersion</key>
    <string>10.15</string>
    <key>NSDesktopFolderUsageDescription</key>
    <string>Paperless lädt neue Dateien aus dem Ordner hoch, den du dafür ausgewählt hast.</string>
    <key>NSDocumentsFolderUsageDescription</key>
    <string>Paperless lädt neue Dateien aus dem Ordner hoch, den du dafür ausgewählt hast.</string>
    <key>NSDownloadsFolderUsageDescription</key>
    <string>Paperless lädt neue Dateien aus dem Ordner hoch, den du dafür ausgewählt hast.</string>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSNetworkVolumesUsageDescription</key>
    <string>Paperless lädt neue Dateien aus dem Ordner hoch, den du dafür ausgewählt hast.</string>
    <key>NSPrincipalClass</key>
    <string>NSApplication</string>
    <key>NSRemovableVolumesUsageDescription</key>
    <string>Paperless lädt neue Dateien aus dem Ordner hoch, den du dafür ausgewählt hast.</string>
    <key>NSServices</key>
    <array>
        <dict>
            <key>NSMenuItem</key>
            <dict>
                <key>default</key>
                <string>In Paperless hochladen</string>
            </dict>
            <key>NSMessage</key>
            <string>uploadToPaperless</string>
            <key>NSRequiredContext</key>
            <dict/>
            <key>NSSendFileTypes</key>
            <array>
                <string>com.adobe.pdf</string>
                <string>public.png</string>
                <string>public.jpeg</string>
                <string>public.tiff</string>
                <string>com.compuserve.gif</string>
                <string>org.webmproject.webp</string>
                <string>public.plain-text</string>
                <string>org.openxmlformats.wordprocessingml.document</string>
                <string>org.openxmlformats.spreadsheetml.sheet</string>
                <string>org.oasis-open.opendocument.text</string>
            </array>
        </dict>
    </array>
    <key>SUEnableAutomaticChecks</key>
    <true/>
    <key>SUFeedURL</key>
    <string>${UPDATE_FEED}</string>
    <key>SUPublicEDKey</key>
    <string>${UPDATE_PUBLIC_KEY}</string>
    <key>SURequireSignedFeed</key>
    <true/>
    <key>SUVerifyUpdateBeforeExtraction</key>
    <true/>
    <key>UTImportedTypeDeclarations</key>
    <array>
        <dict>
            <key>UTTypeConformsTo</key>
            <array>
                <string>public.image</string>
            </array>
            <key>UTTypeDescription</key>
            <string>WebP-Bild</string>
            <key>UTTypeIdentifier</key>
            <string>org.webmproject.webp</string>
            <key>UTTypeTagSpecification</key>
            <dict>
                <key>public.filename-extension</key>
                <array>
                    <string>webp</string>
                </array>
                <key>public.mime-type</key>
                <string>image/webp</string>
            </dict>
        </dict>
        <dict>
            <key>UTTypeConformsTo</key>
            <array>
                <string>public.plain-text</string>
            </array>
            <key>UTTypeDescription</key>
            <string>Markdown-Dokument</string>
            <key>UTTypeIdentifier</key>
            <string>net.daringfireball.markdown</string>
            <key>UTTypeTagSpecification</key>
            <dict>
                <key>public.filename-extension</key>
                <array>
                    <string>md</string>
                </array>
            </dict>
        </dict>
    </array>
</dict>
</plist>
EOF
plutil -lint "${APP_BUNDLE}/Contents/Info.plist"

echo "=== Ad-hoc codesign ==="
# From the inside out, as every signature covers the ones within.
for part in "${FRAMEWORK}/Versions/B/Autoupdate" "${FRAMEWORK}/Versions/B/Updater.app" "${FRAMEWORK}" "${APP_BUNDLE}"; do
  codesign --force --sign - "${part}"
done
codesign --verify --deep --strict --verbose=2 "${APP_BUNDLE}"

echo "=== Verify architecture (lipo -info) ==="
LIPO_OUT="$(lipo -info "${APP_BUNDLE}/Contents/MacOS/${APP_NAME}")"
echo "${LIPO_OUT}"
if [[ "${LIPO_OUT}" != *"x86_64"* ]]; then
  echo "ERROR: Binary does not contain x86_64 architecture!" >&2
  exit 1
fi

echo "=== Verify minimum macOS version (vtool -show-build) ==="
VTOOL_OUT="$(vtool -show-build "${APP_BUNDLE}/Contents/MacOS/${APP_NAME}")"
echo "${VTOOL_OUT}"
if ! echo "${VTOOL_OUT}" | grep -q "minos 10.15"; then
  echo "ERROR: Binary minos is not 10.15!" >&2
  exit 1
fi

echo "=== Verify linked libraries (otool -L) ==="
OTOOL_OUT="$(otool -L "${APP_BUNDLE}/Contents/MacOS/${APP_NAME}")"
echo "${OTOOL_OUT}"

# Fail if any non-Catalina / unbundled library is referenced
if echo "${OTOOL_OUT}" | grep -v "@rpath/Sparkle.framework/" | grep -E "libswift_Concurrency|@rpath|/opt/homebrew|/usr/local"; then
  echo "ERROR: Binary links against a non-Catalina or non-system library!" >&2
  exit 1
fi

if [[ "$(otool -l "${APP_BUNDLE}/Contents/MacOS/${APP_NAME}")" != *"path @executable_path/../Frameworks "* ]]; then
  echo "ERROR: Binary does not look for frameworks inside the app!" >&2
  exit 1
fi

# Verify any embedded dylibs/frameworks (if present) also target <= 10.15 & x86_64
if [[ -d "${APP_BUNDLE}/Contents/Frameworks" ]]; then
  while IFS= read -r -d '' lib; do
    echo "Checking embedded library: ${lib}"
    lipo -info "${lib}" | grep -q "x86_64"
    # Up to 10.13 the line is called "version".
    vtool -show-build "${lib}" | grep -E "(minos|version) 10\.(1[0-5]|[0-9])(\.|$)"
  done < <(find "${APP_BUNDLE}/Contents/Frameworks" -type f \( -name "*.dylib" -o -perm -111 \) -print0)
fi

echo "=== Create ZIP archive ==="
ditto -c -k --sequesterRsrc --keepParent "${APP_BUNDLE}" "${ZIP_PATH}"
ls -lh "${ZIP_PATH}"
