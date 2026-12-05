#!/usr/bin/env bash
# Build Techmino for iOS on a macOS host.
#
# This is a scripted equivalent of the removed "build-ios" CI job, which used
# love-actions/love-actions-ios@v1 with LÖVE pinned to commit c35356c (11.4).
# It targets LÖVE 11.5, which is the version declared in conf.lua.
#
# Requirements: macOS + Xcode command line tools, git, curl, unzip, zip, node.
# An Apple developer team is only needed for a signed build (TEAM_ID).
#
# Environment:
#   LOVE_REF             LÖVE branch/tag/commit          (default 11.5)
#   APPLE_DEPS_REF       love-apple-dependencies commit  (default 402eed6…)
#   COLD_CLEAR_TAG       ColdClear bot wrapper release   (default 11.5)
#   BUNDLE_ID            bundle identifier               (default org.26f-studio.techmino)
#   APP_NAME             display/bundle name             (default Techmino)
#   TEAM_ID              signing team, empty = unsigned  (default empty)
#   ICON_SET             dev | release                    (default release)
#   BUILD_DIR            work directory                  (default build/ios)
#   MIN_IOS              deployment target               (default 12.0)
#   EXPORT_METHOD        ipa export method               (default debugging)
set -euo pipefail

ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)
IOS_DIR="$ROOT/.github/build/iOS"

LOVE_REF=${LOVE_REF:-11.5}
APPLE_DEPS_REF=${APPLE_DEPS_REF:-402eed62c2bd654a860bb64544393285fb640497}
COLD_CLEAR_TAG=${COLD_CLEAR_TAG:-11.5}
COLD_CLEAR_REPO=${COLD_CLEAR_REPO:-26F-Studio/cold_clear_ai_love2d_wrapper}
BUNDLE_ID=${BUNDLE_ID:-org.26f-studio.techmino}
APP_NAME=${APP_NAME:-Techmino}
TEAM_ID=${TEAM_ID:-}
ICON_SET=${ICON_SET:-release}
BUILD_DIR=${BUILD_DIR:-$ROOT/build/ios}
MIN_IOS=${MIN_IOS:-12.0}
EXPORT_METHOD=${EXPORT_METHOD:-debugging}

CACHE="$BUILD_DIR/cache"
LOVE_SRC="$BUILD_DIR/love"
XCODE_DIR="$LOVE_SRC/platform/xcode"
ARCHIVE="$BUILD_DIR/$APP_NAME.xcarchive"
EXPORT_DIR="$BUILD_DIR/ipa"

log() { printf '\033[1;34m==>\033[0m %s\n' "$*"; }
warn() { printf '\033[1;33m warn\033[0m %s\n' "$*" >&2; }
die() { printf '\033[1;31merror\033[0m %s\n' "$*" >&2; exit 1; }

for bin in git curl unzip zip node xcodebuild xcrun /usr/libexec/PlistBuddy; do
	command -v "$bin" >/dev/null 2>&1 || die "missing required tool: $bin"
done

# version.lua -> version string and code
VERSION_STRING=$(sed -n 's/.*\["string"\]="V\{0,1\}\([^"]*\)".*/\1/p' "$ROOT/version.lua" | head -1)
VERSION_CODE=$(sed -n 's/.*\["code"\]="\{0,1\}\([0-9]*\)"\{0,1\}.*/\1/p' "$ROOT/version.lua" | head -1)
[ -n "$VERSION_STRING" ] || die "cannot read version string from version.lua"
[ -n "$VERSION_CODE" ] || die "cannot read version code from version.lua"
log "Techmino $VERSION_STRING ($VERSION_CODE) on LÖVE $LOVE_REF"

mkdir -p "$CACHE" "$BUILD_DIR"

# ---------------------------------------------------------------- LÖVE source
if [ ! -d "$LOVE_SRC/.git" ]; then
	log "cloning love2d/love @ $LOVE_REF"
	git -c advice.detachedHead=false clone --quiet --depth 1 --branch "$LOVE_REF" \
		https://github.com/love2d/love "$LOVE_SRC" 2>/dev/null \
		|| {
			# --branch only accepts refs, not raw commits
			git -c advice.detachedHead=false clone --quiet --depth 1 \
				https://github.com/love2d/love "$LOVE_SRC"
			git -C "$LOVE_SRC" fetch --quiet --depth 1 origin "$LOVE_REF"
			git -C "$LOVE_SRC" -c advice.detachedHead=false checkout --quiet FETCH_HEAD
		}
else
	log "reusing $LOVE_SRC"
fi

# reset any previous patching so the script is re-runnable
git -C "$LOVE_SRC" checkout -- . 2>/dev/null || true
git -C "$LOVE_SRC" clean -qfd src platform 2>/dev/null || true

log "applying .github/build/iOS/love.patch"
if ! git -C "$LOVE_SRC" apply "$IOS_DIR/love.patch" 2>/dev/null; then
	warn "strict git apply failed, retrying with patch --fuzz=3"
	# The patch is written against LÖVE 11.5. Older/newer refs differ only in
	# comment wording around the patched ranges, so fuzz is safe here.
	(cd "$LOVE_SRC" && patch -p1 --fuzz=3 -s -i "$IOS_DIR/love.patch") || die "love.patch does not apply to $LOVE_REF"
fi

# ------------------------------------------------------- Apple dependencies
DEPS_ZIP="$CACHE/love-apple-dependencies-$APPLE_DEPS_REF.zip"
DEPS_DIR="$CACHE/love-apple-dependencies-$APPLE_DEPS_REF"
if [ ! -f "$DEPS_DIR/.ok" ]; then
	if [ ! -f "$DEPS_ZIP" ]; then
		log "downloading love-apple-dependencies @ $APPLE_DEPS_REF"
		curl -fsSL -o "$DEPS_ZIP" "https://codeload.github.com/love2d/love-apple-dependencies/zip/$APPLE_DEPS_REF"
	fi
	rm -rf "$DEPS_DIR"
	unzip -q -o "$DEPS_ZIP" -d "$CACHE"
	[ -d "$DEPS_DIR/iOS/libraries" ] || die "unexpected archive layout in $DEPS_ZIP"
	touch "$DEPS_DIR/.ok"
fi
log "installing iOS xcframeworks"
mkdir -p "$XCODE_DIR/ios/libraries"
cp -R "$DEPS_DIR/iOS/libraries/." "$XCODE_DIR/ios/libraries/"

# ------------------------------------------------------------- ColdClear (AI)
CC_ZIP="$CACHE/cold-clear-$COLD_CLEAR_TAG-ios.zip"
if [ ! -f "$CC_ZIP" ]; then
	log "downloading ColdClear $COLD_CLEAR_TAG (iOS)"
	curl -fsSL -o "$CC_ZIP" "https://github.com/$COLD_CLEAR_REPO/releases/download/$COLD_CLEAR_TAG/iOS.zip"
fi
rm -rf "$CACHE/cold-clear-$COLD_CLEAR_TAG"
unzip -q -o "$CC_ZIP" -d "$CACHE/cold-clear-$COLD_CLEAR_TAG"
cp "$CACHE/cold-clear-$COLD_CLEAR_TAG/iOS/arm64/libCCloader.a" "$XCODE_DIR/"
cp "$CACHE/cold-clear-$COLD_CLEAR_TAG/iOS/arm64/libcold_clear.a" "$XCODE_DIR/"

# ------------------------------------------------------------------ game.love
log "packing game.love"
GAME_LOVE="$XCODE_DIR/game.love"
rm -f "$GAME_LOVE"
( cd "$ROOT" && zip -9 -r -q "$GAME_LOVE" \
	media parts Zframework conf.lua main.lua version.lua legals.md license.txt \
	-x '*.DS_Store' )
du -h "$GAME_LOVE" | sed 's/^/    /'

# -------------------------------------------------------------------- app icon
log "generating iOS app icon set from .github/build/iOS/$ICON_SET/icon"
ICON_SRC="$IOS_DIR/$ICON_SET/icon"
[ -d "$ICON_SRC" ] || die "missing icon folder: $ICON_SRC"
ICON_SET_DIR="$XCODE_DIR/Images.xcassets/iOS AppIcon.appiconset"
mkdir -p "$XCODE_DIR/Images.xcassets"
rm -rf "$ICON_SET_DIR"
mkdir -p "$ICON_SET_DIR"
cp "$ICON_SRC"/*.png "$ICON_SET_DIR/"
# LÖVE renames this icon set between releases (icon_20x20@2x.png in 11.4 vs
# icon-29pt@2x.png in 11.5), so the catalog is generated here instead of being
# patched by hand.
cat >"$ICON_SET_DIR/Contents.json" <<'JSON'
{
	"images": [
		{ "idiom": "iphone", "size": "20x20", "scale": "2x", "filename": "icon_20x20@2x.png" },
		{ "idiom": "iphone", "size": "20x20", "scale": "3x", "filename": "icon_20x20@3x.png" },
		{ "idiom": "iphone", "size": "29x29", "scale": "2x", "filename": "icon_29x29@2x.png" },
		{ "idiom": "iphone", "size": "29x29", "scale": "3x", "filename": "icon_29x29@3x.png" },
		{ "idiom": "iphone", "size": "40x40", "scale": "2x", "filename": "icon_40x40@2x.png" },
		{ "idiom": "iphone", "size": "40x40", "scale": "3x", "filename": "icon_40x40@3x.png" },
		{ "idiom": "iphone", "size": "60x60", "scale": "2x", "filename": "icon_60x60@2x.png" },
		{ "idiom": "iphone", "size": "60x60", "scale": "3x", "filename": "icon_60x60@3x.png" },
		{ "idiom": "ipad", "size": "20x20", "scale": "1x", "filename": "icon_20x20.png" },
		{ "idiom": "ipad", "size": "20x20", "scale": "2x", "filename": "icon_20x20@2x.png" },
		{ "idiom": "ipad", "size": "29x29", "scale": "1x", "filename": "icon_29x29.png" },
		{ "idiom": "ipad", "size": "29x29", "scale": "2x", "filename": "icon_29x29@2x.png" },
		{ "idiom": "ipad", "size": "40x40", "scale": "1x", "filename": "icon_40x40.png" },
		{ "idiom": "ipad", "size": "40x40", "scale": "2x", "filename": "icon_40x40@2x.png" },
		{ "idiom": "ipad", "size": "76x76", "scale": "1x", "filename": "icon_76x76.png" },
		{ "idiom": "ipad", "size": "76x76", "scale": "2x", "filename": "icon_76x76@2x.png" },
		{ "idiom": "ipad", "size": "83.5x83.5", "scale": "2x", "filename": "icon_83.5x83.5@2x.png" },
		{ "idiom": "ios-marketing", "size": "1024x1024", "scale": "1x", "filename": "icon_1024x1024.png" }
	],
	"info": { "version": 1, "author": "xcode" }
}
JSON

# --------------------------------------------------------------- Xcode project
log "configuring Xcode project"
PBX="$XCODE_DIR/love.xcodeproj/project.pbxproj"
[ -f "$PBX" ] || die "missing $PBX"

# Build settings are edited textually on purpose: the npm "xcode" package
# silently drops target-scoped build setting updates on recent versions, and a
# silent miss here produces an installable-but-broken app.
sed -i '' \
	-e "s/IPHONEOS_DEPLOYMENT_TARGET = [0-9.]*;/IPHONEOS_DEPLOYMENT_TARGET = $MIN_IOS;/g" \
	-e "s/MARKETING_VERSION = [0-9.]*;/MARKETING_VERSION = $VERSION_STRING;/g" \
	-e "s/PRODUCT_BUNDLE_IDENTIFIER = [^;]*;/PRODUCT_BUNDLE_IDENTIFIER = $BUNDLE_ID;/g" \
	-e "s/PRODUCT_NAME = [^;]*;/PRODUCT_NAME = $APP_NAME;/g" \
	-e 's/CODE_SIGN_IDENTITY = "iPhone Developer";/CODE_SIGN_IDENTITY = "Apple Development";/g' \
	-e 's/"CODE_SIGN_IDENTITY\[sdk=iphoneos\*\]" = "iPhone Developer";/"CODE_SIGN_IDENTITY[sdk=iphoneos*]" = "Apple Development";/g' \
	"$PBX"

# liblove is a static library target: only its deployment target may change.
LIBLOVE_PBX="$XCODE_DIR/liblove.xcodeproj/project.pbxproj"
if [ -f "$LIBLOVE_PBX" ]; then
	sed -i '' -e "s/IPHONEOS_DEPLOYMENT_TARGET = [0-9.]*;/IPHONEOS_DEPLOYMENT_TARGET = $MIN_IOS;/g" "$LIBLOVE_PBX"
fi

if [ -n "$TEAM_ID" ]; then
	sed -i '' -e "s/DEVELOPMENT_TEAM = \"\{0,1\}[^;]*\"\{0,1\};/DEVELOPMENT_TEAM = $TEAM_ID;/g" "$PBX"
fi

# Bundle build number lives in the source plist; it has to be set before the
# archive, otherwise re-signing the built app breaks its code signature.
/usr/libexec/PlistBuddy -c "Set :CFBundleVersion $VERSION_CODE" \
	"$XCODE_DIR/ios/love-ios.plist" >/dev/null

# game.love + ColdClear static libraries (needs the npm "xcode" package)
XCODE_NPM="$BUILD_DIR/npm"
if [ ! -d "$XCODE_NPM/node_modules/xcode" ]; then
	log "installing npm xcode helper"
	mkdir -p "$XCODE_NPM"
	( cd "$XCODE_NPM" && npm install --silent --no-fund --no-audit xcode >/dev/null )
fi
NODE_PATH="$XCODE_NPM/node_modules" node - "$PBX" <<'JS'
const fs = require('fs');
const xcode = require('xcode');
const pbxPath = process.argv[2];
const project = xcode.project(pbxPath).parseSync();

let targetKey = null;
for (const [key, value] of Object.entries(project.pbxNativeTargetSection())) {
	if (key.endsWith('_comment')) continue;
	if (String(value.name).replace(/"/g, '') === 'love-ios') targetKey = key;
}
if (!targetKey) throw new Error('love-ios target not found in pbxproj');

const resources = project.findPBXGroupKey({ name: 'Resources' });
if (!resources) throw new Error('Resources group not found in pbxproj');

project.addResourceFile('./game.love', { target: targetKey }, resources);
for (const lib of ['libCCloader.a', 'libcold_clear.a']) {
	project.addStaticLibrary(lib, { target: targetKey });
}
project.addToLibrarySearchPaths('"$(PROJECT_DIR)"');
fs.writeFileSync(pbxPath, project.writeSync());
JS

grep -q 'game.love in Resources' "$PBX" || die "game.love was not added to the resources build phase"
grep -q 'libCCloader.a' "$PBX" || die "libCCloader.a was not linked"
grep -q "libcold_clear.a" "$PBX" || die "libcold_clear.a was not linked"

# --------------------------------------------------------------------- archive
log "archiving"
rm -rf "$ARCHIVE"
SIGN_ARGS=(CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO)
if [ -n "$TEAM_ID" ]; then
	SIGN_ARGS=(-allowProvisioningUpdates)
else
	warn "TEAM_ID is empty, building an unsigned archive"
fi
xcodebuild -project "$XCODE_DIR/love.xcodeproj" -scheme love-ios -configuration Release \
	-destination 'generic/platform=iOS' -archivePath "$ARCHIVE" \
	OTHER_CFLAGS="-Wno-everything" "${SIGN_ARGS[@]}" archive >"$BUILD_DIR/archive.log" 2>&1 \
	|| { tail -40 "$BUILD_DIR/archive.log"; die "archive failed, see $BUILD_DIR/archive.log"; }

APP="$ARCHIVE/Products/Applications/$APP_NAME.app"
[ -f "$APP/game.love" ] || die "game.love is missing from $APP - the app would launch to a black screen"

# ------------------------------------------------------------------------ ipa
if [ -n "$TEAM_ID" ]; then
	log "exporting ipa ($EXPORT_METHOD)"
	rm -rf "$EXPORT_DIR"
	mkdir -p "$EXPORT_DIR"
	cat >"$BUILD_DIR/ExportOptions.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
	<key>method</key><string>$EXPORT_METHOD</string>
	<key>signingStyle</key><string>automatic</string>
	<key>teamID</key><string>$TEAM_ID</string>
	<key>thinning</key><string>&lt;none&gt;</string>
</dict></plist>
PLIST
	xcodebuild -exportArchive -archivePath "$ARCHIVE" -exportPath "$EXPORT_DIR" \
		-exportOptionsPlist "$BUILD_DIR/ExportOptions.plist" -allowProvisioningUpdates \
		>"$BUILD_DIR/export.log" 2>&1 \
		|| { tail -20 "$BUILD_DIR/export.log"; die "export failed, see $BUILD_DIR/export.log"; }
	log "$EXPORT_DIR/$APP_NAME.ipa"
fi

log "done"
printf '  app     %s\n' "$APP"
printf '  version %s (%s)\n' "$VERSION_STRING" "$VERSION_CODE"
if [ -n "$TEAM_ID" ]; then
	printf '  install xcrun devicectl device install app --device <udid> %s\n' "$APP"
fi
