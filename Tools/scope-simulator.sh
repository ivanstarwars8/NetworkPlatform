#!/bin/bash
# Smoke test of the actual SwiftUI app on an empty simulator, without provider
# extensions. No profiles, signing identities or credentials are provisioned.
set -euo pipefail
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
x="$(ls -d /Applications/Xcode_26*.app | grep -vi beta | sort -V | tail -1)"
export DEVELOPER_DIR="$x/Contents/Developer"
xcodebuild -version
xcrun simctl list devices available
udid=$(xcrun simctl list devices available -j | python3 -c '
import json,sys
data=json.load(sys.stdin)["devices"]
for family in sorted(data.keys(), reverse=True):
    if ".iOS-" not in family: continue
    devices=[d for d in data[family] if d["name"].startswith("iPhone")]
    if devices:
        print(next((d["udid"] for d in devices if d["name"].endswith(" Pro")), devices[0]["udid"]))
        break')
test -n "$udid"
xcrun simctl boot "$udid"
curl -fsSL -o "$tmp/generator.zip" https://github.com/yonaskolb/XcodeGen/releases/download/2.44.1/xcodegen.zip
unzip -q "$tmp/generator.zip" -d "$tmp"
# Isolate the interface for the simulator. No application source changes.
cd Apps
ruby -ryaml -rjson -e '
s=YAML.load_file("project.yml")
s["targets"].select! { |k,_| k=="AppDual" }
s["targets"]["AppDual"]["dependencies"]=[]
s["schemes"].select! { |k,_| k=="NetworkPlatform-Dual-iOS" }
File.write("sim.json",JSON.generate(s))'
"$tmp/xcodegen/bin/xcodegen" generate --spec sim.json
xcodebuild -project NetworkPlatform.xcodeproj -scheme NetworkPlatform-Dual-iOS \
    -configuration Debug-Dual -destination "id=$udid" -derivedDataPath "$tmp/dd" \
    CODE_SIGNING_ALLOWED=NO ONLY_ACTIVE_ARCH=YES build > "$tmp/build.log" 2>&1 || {
    grep -m 18 -E 'error:|failed' "$tmp/build.log"; exit 1
}
app="$tmp/dd/Build/Products/Debug-Dual-iphonesimulator/NetworkPlatform.app"
bundle="$(plutil -extract CFBundleIdentifier raw "$app/Info.plist")"
xcrun simctl bootstatus "$udid" -b
xcrun simctl install "$udid" "$app"
xcrun simctl ui "$udid" appearance dark
mkdir -p ../Screens
# Warm the simulator and wait for actual presentation before capturing. A fixed delay
# on cold launch could leave only the status bar visible on loaded Intel runners.
container="$(xcrun simctl get_app_container "$udid" "$bundle" data)"
capture() {
    local page="$1" accent="$2" name="$3"
    SIMCTL_CHILD_SCOPE_PREVIEW_PAGE="$page" xcrun simctl launch --terminate-running-process "$udid" "$bundle" -AppleLanguages '(ru)' -AppleLocale ru_RU -scope.accent "$accent"
    if [ "$page" = config ]; then
        for _ in {1..60}; do
            [ ! -f "$container/tmp/config-ready" ] || break
            sleep 2
        done
        [ -f "$container/tmp/config-ready" ] || { echo "Configuration did not appear"; exit 1; }
    fi
    sleep 18
    xcrun simctl io "$udid" screenshot "../Screens/$name.png"
}
capture config aurora config
capture home aurora home
capture home cyan blue
capture home graphite graphite
# Test the app's consent sheet without accepting iOS's separate open-URL alert.
capture 'import?url=https%3A%2F%2Fexample.org%2Fsub%2Fdemo-001' aurora provider
capture settings aurora settings
capture data aurora data
capture tools aurora tools
capture smart aurora smart
capture doctor aurora doctor
capture session aurora session
xcrun simctl terminate "$udid" "$bundle"
xcrun simctl shutdown "$udid"
test "$(shasum ../Screens/*.png | cut -d' ' -f1 | sort -u | wc -l)" -eq 11
