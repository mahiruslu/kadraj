#!/usr/bin/env bash
# Adds the App Intents metadata to a built Kadraj.app, so its actions show up in Shortcuts.
# Xcode does this for its own projects; `swift build` doesn't.
#
#   scripts/app-intents.sh APP BIN_DIR     # before signing; BIN_DIR of an arm64 or x86_64 build
set -euo pipefail

app="${1:?app}"
bin_dir="${2:?bin dir}"
cd "$(dirname "$0")/.."

if ! processor="$(xcrun --find appintentsmetadataprocessor 2>/dev/null)"; then
  echo "warning: appintentsmetadataprocessor needs Xcode; building without Shortcuts actions." >&2
  exit 0
fi

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
sdk="$(xcrun --sdk macosx --show-sdk-path)"
target="$(uname -m)-apple-macosx14.0"
find "$PWD/Sources/Kadraj" -name '*.swift' | sort > "$work/sources"
echo '["AppIntent","AppEntity","AppEnum","AppShortcutsProvider","IntentFile","EntityQuery"]' > "$work/protocols.json"

# -parse-as-library treats main.swift as an error, so it is left out: no actions live there.
grep -v '/main.swift$' "$work/sources" | sed 's/.*/"&"/' > "$work/compile"

# Newer SwiftPM versions put the modules next to the binary, older ones into Modules/.
xcrun swiftc -swift-version 6 -wmo -parse-as-library -module-name Kadraj -target "$target" -sdk "$sdk" \
  -I "$bin_dir" -I "$bin_dir/Modules" -emit-const-values-path "$work/Kadraj.swiftconstvalues" \
  -Xfrontend -const-gather-protocols-file -Xfrontend "$work/protocols.json" \
  -c "@$work/compile" -o "$work/Kadraj.o"
echo "$work/Kadraj.swiftconstvalues" > "$work/constvalues"

"$processor" --output "$app/Contents/Resources" --toolchain-dir "$(dirname "$(dirname "$(dirname "$processor")")")" \
  --module-name Kadraj --sdk-root "$sdk" --xcode-version "$(xcodebuild -version | awk '/Build version/ {print $3}')" \
  --platform-family macOS --deployment-target 14.0 --target-triple "$target" \
  --source-file-list "$work/sources" --swift-const-vals-list "$work/constvalues" --force
[ -d "$app/Contents/Resources/Metadata.appintents" ] || { echo "error: no App Intents metadata was produced" >&2; exit 1; }
