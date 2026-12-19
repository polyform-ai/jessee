#!/bin/zsh
set -euo pipefail

repo_dir=${0:A:h:h:h}
configuration=${1:-release}
output_dir="$repo_dir/mac/build"
app_dir="$output_dir/JesSee.app"
managed_ai_enabled=${JESSEE_MANAGED_AI_ENABLED:-0}

cd "$repo_dir"
build_arguments=(-c "$configuration")
if [[ "${JESSEE_DISTRIBUTION:-0}" == "1" ]]; then
  build_arguments+=(--arch arm64 --arch x86_64)
fi
swift build "${build_arguments[@]}"
bin_dir=$(swift build "${build_arguments[@]}" --show-bin-path)

rm -rf "$app_dir"
mkdir -p "$app_dir/Contents/MacOS" "$app_dir/Contents/Resources" "$app_dir/Contents/Frameworks"
cp "$bin_dir/JesSeeApp" "$app_dir/Contents/MacOS/JesSee"
cp "$repo_dir/mac/Support/Info.plist" "$app_dir/Contents/Info.plist"

editor_dir="$repo_dir/mac/build/editor"
if [[ ! -f "$editor_dir/mac-editor.js" || ! -f "$editor_dir/mac-editor.css" ]]; then
  echo "The Mac story editor is missing. Run npm run mac:editor first." >&2
  exit 1
fi
cp "$editor_dir/mac-editor.js" "$app_dir/Contents/Resources/mac-editor.js"
cp "$editor_dir/mac-editor.css" "$app_dir/Contents/Resources/mac-editor.css"

sparkle_framework="$repo_dir/.build/artifacts/sparkle/Sparkle/Sparkle.xcframework/macos-arm64_x86_64/Sparkle.framework"
if [[ ! -d "$sparkle_framework" ]]; then
  echo "Sparkle.framework was not found after the build." >&2
  exit 1
fi
ditto "$sparkle_framework" "$app_dir/Contents/Frameworks/Sparkle.framework"
/usr/bin/install_name_tool -add_rpath @executable_path/../Frameworks "$app_dir/Contents/MacOS/JesSee"

# Local app bundles otherwise compete with the installed Services provider.
if [[ "${JESSEE_DISTRIBUTION:-0}" != "1" ]]; then
  plutil -remove NSServices "$app_dir/Contents/Info.plist"
fi

if [[ -n "${JESSEE_VERSION:-}" ]]; then
  /usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $JESSEE_VERSION" "$app_dir/Contents/Info.plist"
fi
if [[ -n "${JESSEE_BUILD_NUMBER:-}" ]]; then
  /usr/libexec/PlistBuddy -c "Set :CFBundleVersion $JESSEE_BUILD_NUMBER" "$app_dir/Contents/Info.plist"
fi
if [[ -n "${JESSEE_SPARKLE_PUBLIC_KEY:-}" ]]; then
  /usr/libexec/PlistBuddy -c "Set :SUPublicEDKey $JESSEE_SPARKLE_PUBLIC_KEY" "$app_dir/Contents/Info.plist"
fi
runtime_settings=(
  "PFGA4MeasurementID:JESSEE_GA4_MEASUREMENT_ID"
  "PFGA4APISecret:JESSEE_GA4_API_SECRET"
)
for setting in "${runtime_settings[@]}"; do
  plist_key=${setting%%:*}
  environment_key=${setting##*:}
  value=${(P)environment_key:-}
  if [[ -n "$value" ]]; then
    /usr/libexec/PlistBuddy -c "Add :$plist_key string $value" "$app_dir/Contents/Info.plist"
  fi
done
if [[ "$managed_ai_enabled" == "1" ]]; then
  if [[ -z "${JESSEE_TRANSCRIPTION_WORKFLOW_URL:-}" || -z "${JESSEE_STORY_WORKFLOW_URL:-}" ]]; then
    echo "Managed AI test builds require both JesSee workflow URLs." >&2
    exit 1
  fi
  if ! swift -e '
    import Foundation
    let environment = ProcessInfo.processInfo.environment
    let keys = ["JESSEE_TRANSCRIPTION_WORKFLOW_URL", "JESSEE_STORY_WORKFLOW_URL"]
    let valid = keys.allSatisfy { key in
      guard let value = environment[key], let url = URL(string: value),
        url.scheme == "https", let host = url.host
      else { return false }
      return !host.isEmpty
    }
    if !valid { exit(1) }
  '
  then
    echo "Managed AI workflow URLs must be valid HTTPS URLs." >&2
    exit 1
  fi
  /usr/libexec/PlistBuddy -c "Add :PFTranscriptionWorkflowURL string $JESSEE_TRANSCRIPTION_WORKFLOW_URL" "$app_dir/Contents/Info.plist"
  /usr/libexec/PlistBuddy -c "Add :PFStoryWorkflowURL string $JESSEE_STORY_WORKFLOW_URL" "$app_dir/Contents/Info.plist"
  /usr/libexec/PlistBuddy -c "Set :PFManagedAIEnabled true" "$app_dir/Contents/Info.plist"
fi

iconset=$(mktemp -d)/JesSee.iconset
mkdir -p "$iconset"
assets="$repo_dir/mac/Support/AppIcon.appiconset"
cp "$assets/mac-icon-16@1x.png" "$iconset/icon_16x16.png"
cp "$assets/mac-icon-16@2x.png" "$iconset/icon_16x16@2x.png"
cp "$assets/mac-icon-32@1x.png" "$iconset/icon_32x32.png"
cp "$assets/mac-icon-32@2x.png" "$iconset/icon_32x32@2x.png"
cp "$assets/mac-icon-128@1x.png" "$iconset/icon_128x128.png"
cp "$assets/mac-icon-128@2x.png" "$iconset/icon_128x128@2x.png"
cp "$assets/mac-icon-256@1x.png" "$iconset/icon_256x256.png"
cp "$assets/mac-icon-256@2x.png" "$iconset/icon_256x256@2x.png"
cp "$assets/mac-icon-512@1x.png" "$iconset/icon_512x512.png"
cp "$assets/mac-icon-512@2x.png" "$iconset/icon_512x512@2x.png"
iconutil -c icns "$iconset" -o "$app_dir/Contents/Resources/JesSee.icns"

if [[ "${JESSEE_DISTRIBUTION:-0}" == "1" ]]; then
  signing_identity=${JESSEE_SIGNING_IDENTITY:-}
  if [[ -z "$signing_identity" ]]; then
    echo "Set JESSEE_SIGNING_IDENTITY to the Developer ID Application certificate hash." >&2
    exit 1
  fi
  sign_arguments=(--force --options runtime --timestamp --sign "$signing_identity")
else
  signing_identity=$(security find-identity -v -p codesigning | sed -n 's/.*"\(Apple Development:[^"]*\)".*/\1/p' | head -1)
  if [[ -z "$signing_identity" ]]; then
    signing_identity="-"
  fi
  sign_arguments=(--force --options runtime --sign "$signing_identity")
fi

finder="$app_dir/Contents/PlugIns/JesSeeFinder.appex/Contents"
mkdir -p "$finder/MacOS" "$finder/Resources"
cp "$repo_dir/mac/Finder/Info.plist" "$finder/Info.plist"
cp "$app_dir/Contents/Resources/JesSee.icns" "$finder/Resources/"
cp "$assets/mac-icon-16@2x.png" "$finder/Resources/JesSeeMenu.png"
for key in CFBundleVersion CFBundleShortVersionString; do
  version=$(plutil -extract "$key" raw "$app_dir/Contents/Info.plist")
  plutil -insert "$key" -string "$version" "$finder/Info.plist"
done
xcrun clang -fobjc-arc -fapplication-extension -mmacosx-version-min=15.0 -arch arm64 -arch x86_64 \
  -framework FinderSync -framework Cocoa -e _NSExtensionMain "$repo_dir/mac/Finder/JesSeeFinder.m" \
  -o "$finder/MacOS/JesSeeFinder"
codesign "${sign_arguments[@]}" --entitlements "$repo_dir/mac/Finder/JesSeeFinder.entitlements" "$app_dir/Contents/PlugIns/JesSeeFinder.appex"

codesign --deep "${sign_arguments[@]}" "$app_dir/Contents/Frameworks/Sparkle.framework"
codesign "${sign_arguments[@]}" --entitlements "$repo_dir/mac/Support/JesSee.entitlements" --identifier ai.polyform.jessee.mac "$app_dir"
codesign --verify --deep --strict "$app_dir"
if ! otool -l "$app_dir/Contents/MacOS/JesSee" | grep -F '@executable_path/../Frameworks' >/dev/null; then
  echo "The packaged app cannot locate its embedded frameworks." >&2
  exit 1
fi
if [[ "${JESSEE_DISTRIBUTION:-0}" == "1" ]]; then
  architectures=$(lipo -archs "$app_dir/Contents/MacOS/JesSee")
  if [[ "$architectures" != *arm64* || "$architectures" != *x86_64* ]]; then
    echo "The distribution app must contain both arm64 and x86_64 executables." >&2
    exit 1
  fi
fi
echo "$app_dir"
