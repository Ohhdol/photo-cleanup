#!/bin/zsh
# Builds dist/Photo-Cleanup.zip for Apple silicon and Intel, with a checksum. Needs only Apple's Command Line Tools.
set -e
cd "${0:A:h}"
VERSION=1.0.0
WORK=$(mktemp -d); trap 'rm -rf "$WORK"' EXIT
for A in arm64 x86_64; do
  swift build -c release --product CleanApp --triple $A-apple-macosx15.0 --scratch-path .build/$A &
  P+=($!)
done
for p in $P; do wait $p; done
APP="$WORK/Photo Cleanup.app"; R="$APP/Contents/Resources"
mkdir -p "$APP/Contents/MacOS" "$R/en.lproj" "$R/ko.lproj" "$WORK/icon.iconset" dist
lipo -create .build/{arm64,x86_64}/release/CleanApp -output "$APP/Contents/MacOS/CleanApp"
strip -Sx "$APP/Contents/MacOS/CleanApp"
swift icon.swift "$WORK/icon.iconset"
iconutil -c icns "$WORK/icon.iconset" -o "$R/AppIcon.icns"
WHY_EN="To find photos you may want to discard, and to delete the ones you choose. This app never uploads your photos."
cat > "$APP/Contents/Info.plist" <<P
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>io.github.ohhdol.photocleanup</string>
<key>CFBundleName</key><string>Photo Cleanup</string>
<key>CFBundleDisplayName</key><string>Photo Cleanup</string>
<key>CFBundleExecutable</key><string>CleanApp</string>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>$VERSION</string>
<key>CFBundleVersion</key><string>1</string>
<key>CFBundleDevelopmentRegion</key><string>en</string>
<key>CFBundleLocalizations</key><array><string>en</string><string>ko</string></array>
<key>LSMinimumSystemVersion</key><string>15.0</string>
<key>NSHighResolutionCapable</key><true/>
<key>NSPhotoLibraryUsageDescription</key><string>$WHY_EN</string>
</dict></plist>
P
cat > "$R/en.lproj/InfoPlist.strings" <<P
"NSPhotoLibraryUsageDescription" = "$WHY_EN";
P
cat > "$R/ko.lproj/InfoPlist.strings" <<'P'
"CFBundleDisplayName" = "사진 정리";
"CFBundleName" = "사진 정리";
"NSPhotoLibraryUsageDescription" = "정리할 사진을 찾아 보여드리고, 직접 고른 사진을 지우기 위해 필요합니다. 이 앱은 사진을 어디에도 올리지 않습니다.";
P
# The hardened runtime stops other programs from loading code into the app or reading its memory.
cat > "$WORK/app.entitlements" <<'P'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict><key>com.apple.security.personal-information.photos-library</key><true/></dict></plist>
P
codesign --force --options runtime --entitlements "$WORK/app.entitlements" --sign - "$APP"
codesign --verify --strict "$APP"
rm -f dist/Photo-Cleanup.zip
ditto -c -k --norsrc --keepParent "$APP" dist/Photo-Cleanup.zip
(cd dist && shasum -a 256 Photo-Cleanup.zip | tee Photo-Cleanup.zip.sha256)
