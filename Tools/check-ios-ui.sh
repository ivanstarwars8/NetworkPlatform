#!/bin/bash
# Check the actual SwiftUI app and widget against the iPhone SDK without
# waiting for either Go archive. This step does not link or sign anything.
set -euo pipefail
sdk="$(xcrun --sdk iphoneos --show-sdk-path)"
target=arm64-apple-ios17.0
scratch="$(mktemp -d)"
trap 'rm -rf "$scratch"' EXIT
build=(swift build --scratch-path "$scratch" --sdk "$sdk" --triple "$target" -Xcc -isysroot -Xcc "$sdk" -Xcc -target -Xcc "$target")
for name in EngineSelection DesignSystem NetworkToolbox TunnelAutomation; do
  "${build[@]}" --target "$name"
done
bin="$("${build[@]}" --show-bin-path)"
args=(-parse-as-library -typecheck -sdk "$sdk" -target "$target" -swift-version 5)
xcrun swiftc "${args[@]}" -module-name ScopeWidget -application-extension Apps/WidgetShared/*.swift Apps/ScopeWidget/*.swift
find Apps/SharedApp Apps/WidgetShared Extensions/PacketTunnel/Shared -type f -name '*.swift' | sort > "$scratch/files"
xcrun swiftc "${args[@]}" -module-name NetworkPlatform -D NP_ENGINE_XRAY -D NP_ENGINE_MIHOMO \
    -I "$bin/Modules" -Xcc "-fmodule-map-file=$bin/CNetworkToolbox.build/module.modulemap" \
    -Xcc "-I$PWD/Packages/NetworkToolbox/Sources/CNetworkToolbox/include" "@$scratch/files"
watch_sdk="$(xcrun --sdk watchos --show-sdk-path)"
watch_args=(-parse-as-library -typecheck -sdk "$watch_sdk" -target arm64_32-apple-watchos10.0 -swift-version 5)
xcrun swiftc "${watch_args[@]}" -module-name EngineWatch Apps/WatchShared/*.swift Apps/EngineWatch/*.swift
xcrun swiftc "${watch_args[@]}" -application-extension -module-name EngineWatchWidget Apps/WatchShared/*.swift Apps/EngineWatchWidget/*.swift
