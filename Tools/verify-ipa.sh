#!/usr/bin/env bash
# Checks a signed iOS IPA before it is uploaded (.github/workflows/testflight.yml). macOS only.
#
#   Tools/verify-ipa.sh <ipa> <app-bundle-id> <app-group> <build-number> <marketing-version> <Name=bundle-id>...
#     e.g. ... PacketTunnelXray=com.gbnconnect.app.tun PacketTunnelMihomo=com.gbnconnect.app.mihomo
#
# The app must embed exactly the listed extensions (Name.appex). For the app and each Packet Tunnel extension: the code signature (codesign --verify --strict), the signing
# authority (Apple Distribution), the bundle identifier and versions, the signed entitlements (packet-tunnel-provider,
# the App Group, no get-task-allow) and the embedded App Store provisioning profile (same entitlements, no device
# list, beta-reports-active). The app: display name, icon, and no ITSAppUsesNonExemptEncryption key (export
# compliance is answered by the owner, not by this build). Prints the entitlements; the team identifier in them is
# masked by GitHub Actions because it is a repository secret.
set -euo pipefail
[ "$#" -ge 6 ] || { echo "usage: $0 <ipa> <app-id> <app-group> <build> <version> <Name=bundle-id>..." >&2; exit 2; }
ipa="$1"; app_id="$2"; group="$3"; build="$4"; version="$5"; shift 5
work="$(mktemp -d)"; trap 'rm -rf "$work"' EXIT
unzip -q "$ipa" -d "$work"
app="$(ls -d "$work"/Payload/*.app)"
fail() { echo "VERIFY FAILED: $*" >&2; exit 1; }
# pv FILE KEY [KEY...]: prints the value at that key path as JSON (or nothing). Keys may contain dots, which
# plutil -extract would treat as path separators.
pv() {
  python3 -I -c 'import json, plistlib, sys
v = plistlib.load(open(sys.argv[1], "rb"))
for k in sys.argv[2:]:
    v = v.get(k) if isinstance(v, dict) else None
if v is not None:
    print(json.dumps(v, default=str, ensure_ascii=False))' "$@"
}
has() { pv "$@" | grep -qF -- "\"$VALUE\""; } # VALUE=x has FILE KEY...: the array or string at KEY contains x

check_bundle() { # bundle expected-id kind
  local b="$1" id="$2" kind="$3" ent prof got
  echo "== $kind: $(basename "$b")"
  codesign --verify --strict --verbose=2 "$b" 2>&1 | sed 's/^/  /'
  codesign -dvv "$b" 2>&1 | grep -E '^(Identifier|Authority|TeamIdentifier|Format)=' | sed 's/^/  /'
  codesign -dvv "$b" 2>&1 | grep -q '^Authority=Apple Distribution:' || fail "$kind is not signed with an Apple Distribution certificate"
  got="$(plutil -extract CFBundleIdentifier raw "$b/Info.plist")"; [ "$got" = "$id" ] || fail "$kind bundle id $got, expected $id"
  got="$(plutil -extract CFBundleVersion raw "$b/Info.plist")"; [ "$got" = "$build" ] || fail "$kind CFBundleVersion $got, expected $build"
  got="$(plutil -extract CFBundleShortVersionString raw "$b/Info.plist")"; [ "$got" = "$version" ] || fail "$kind version $got, expected $version"
  ent="$work/$kind.entitlements.plist"
  codesign -d --entitlements - --xml "$b" >"$ent" 2>/dev/null
  echo "  signed entitlements:"; plutil -p "$ent" | sed 's/^/    /'
  [[ "$kind" == ScopeWidget || "$kind" == EngineWatch* ]] || VALUE=packet-tunnel-provider has "$ent" com.apple.developer.networking.networkextension || fail "$kind entitlements lack packet-tunnel-provider"
  [[ "$kind" == ScopeWidget || "$kind" == EngineWatch* || "$kind" == PacketTunnelMihomo ]] || VALUE="$group" has "$ent" com.apple.security.application-groups || fail "$kind entitlements lack the App Group $group"
  [ "$(pv "$ent" get-task-allow)" != true ] || fail "$kind has get-task-allow"
  prof="$work/$kind.profile.plist"
  [ -f "$b/embedded.mobileprovision" ] || fail "$kind has no embedded.mobileprovision"
  security cms -D -i "$b/embedded.mobileprovision" >"$prof"
  echo "  profile: $(plutil -extract Name raw "$prof"), expires $(plutil -extract ExpirationDate raw "$prof")"
  [ -z "$(pv "$prof" ProvisionedDevices)" ] || fail "$kind profile lists devices (not an App Store profile)"
  [ "$(pv "$prof" Entitlements beta-reports-active)" = true ] || fail "$kind profile lacks beta-reports-active"
  [[ "$kind" == ScopeWidget || "$kind" == EngineWatch* ]] || VALUE=packet-tunnel-provider has "$prof" Entitlements com.apple.developer.networking.networkextension || fail "$kind profile does not allow packet-tunnel-provider"
  [[ "$kind" == ScopeWidget || "$kind" == EngineWatch* || "$kind" == PacketTunnelMihomo ]] || VALUE="$group" has "$prof" Entitlements com.apple.security.application-groups || fail "$kind profile does not allow the App Group $group"
  pv "$prof" Entitlements application-identifier | grep -q "\.$id\"\$" || fail "$kind profile is not for $id"
}

check_bundle "$app" "$app_id" app
# Embedded extensions: exactly the listed ones.
want="$(for spec in "$@"; do echo "${spec%%=*}.appex"; done | sort | tr '\n' ' ')"
have="$(ls "$app/PlugIns" 2>/dev/null | grep '\.appex$' | sort | tr '\n' ' ')"
echo "== embedded extensions: $have"
[ "$have" = "$want" ] || fail "the app embeds '$have', expected '$want'"
ids=""
for spec in "$@"; do
  name="${spec%%=*}"; ext_id="${spec#*=}"
  [ -n "$name" ] && [ -n "$ext_id" ] && [ "$name" != "$spec" ] || fail "bad extension spec '$spec' (Name=bundle-id)"
  ext="$app/PlugIns/$name.appex"
  check_bundle "$ext" "$ext_id" "$name"
  if [[ "$name" == ScopeWidget || "$name" == PacketTunnelMihomo ]]; then
    pref=ScopeHandoffGroup
    [[ "$name" != ScopeWidget ]] || pref=ScopeWidgetGroup
    group_id="$(plutil -extract "$pref" raw "$app/Info.plist")"
    [ "$group_id" = "$(plutil -extract "$pref" raw "$ext/Info.plist")" ] || fail "different shared keychain IDs"
    for target in app "$name"; do
      VALUE="$group_id" has "$work/$target.entitlements.plist" keychain-access-groups || fail "$target missing $pref"
    done
  fi
  if [[ "$name" == ScopeWidget ]]; then
    [ "$(plutil -extract NSExtension.NSExtensionPointIdentifier raw "$ext/Info.plist")" = com.apple.widgetkit-extension ] || fail "bad widget extension point"
    continue
  fi
  [ "$(plutil -extract NSExtension.NSExtensionPointIdentifier raw "$ext/Info.plist")" = com.apple.networkextension.packet-tunnel ] \
    || fail "$name extension point is not packet-tunnel"
  # The app selects each extension by these identifiers (TunnelEngineCatalog); they must be the embedded ones.
  case "$name" in
    PacketTunnelXray) key=NPXrayExtensionBundleIdentifier ;;
    PacketTunnelMihomo) key=NPMihomoExtensionBundleIdentifier ;;
    *) fail "unknown extension $name" ;;
  esac
  got="$(plutil -extract "$key" raw "$app/Info.plist" 2>/dev/null || true)"
  [ "$got" = "$ext_id" ] || fail "app Info.plist $key is '$got', expected $ext_id"
  ids="$ids $ext_id"
done

if [[ "$want" == *ScopeWidget.appex* ]]; then
  watch="$app/Watch/EngineWatch.app"
  comp="$watch/PlugIns/EngineWatchWidget.appex"
  check_bundle "$watch" "$app_id.watchkitapp" EngineWatch
  check_bundle "$comp" "$app_id.watchkitapp.complication" EngineWatchWidget
  [ "$(plutil -extract WKCompanionAppBundleIdentifier raw "$watch/Info.plist")" = "$app_id" ] || fail "wrong watch companion"
  watch_group="$(plutil -extract EngineWatchGroup raw "$watch/Info.plist")"
  for target in EngineWatch EngineWatchWidget; do
    VALUE="$watch_group" has "$work/$target.entitlements.plist" keychain-access-groups || fail "watch keychain group missing"
  done
fi
name="$(plutil -extract CFBundleDisplayName raw "$app/Info.plist")"
echo "== app display name: $name"
[ "$name" = "Go Bull Smart Engine" ] || fail "CFBundleDisplayName is '$name'"
plutil -extract CFBundleIcons.CFBundlePrimaryIcon xml1 -o - "$app/Info.plist" >/dev/null 2>&1 || fail "no CFBundleIcons in the app"
[ -f "$app/Assets.car" ] || fail "no compiled asset catalog (icon)"
if plutil -extract ITSAppUsesNonExemptEncryption raw "$app/Info.plist" >/dev/null 2>&1; then
  fail "ITSAppUsesNonExemptEncryption is set; export compliance is the owner's declaration"
fi
echo "== orientations iPad: $(plutil -extract UISupportedInterfaceOrientations~ipad json -o - "$app/Info.plist" 2>/dev/null || echo none)"
echo "VERIFY OK: $app_id ($version, $build) +$ids, group $group"
