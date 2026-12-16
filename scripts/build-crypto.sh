#!/usr/bin/env bash

set -euo pipefail
cd "$(dirname "$0")/../crypto"

command -v rustup >/dev/null || {
	echo 'Install Rust via rustup first.' >&2
	exit 1
}

rustup target add aarch64-apple-ios

export IPHONEOS_DEPLOYMENT_TARGET=27.0

if [[ -z "${SDKROOT:-}" ]]; then
	if command -v xcrun >/dev/null; then
		SDKROOT="$(xcrun --sdk iphoneos --show-sdk-path)"
	else
		for dir in "${XDG_CONFIG_HOME:-$HOME/.config}/swiftpm/swift-sdks" "$HOME/.swiftpm/swift-sdks" "${XDG_DATA_HOME:-$HOME/.local/share}/swiftpm/swift-sdks"; do
			[[ -d "$dir" ]] || continue
			SDKROOT="$(find "$dir" \( -type d -o -type l \) -name 'iPhoneOS*.sdk' -print -quit 2>/dev/null || true)"
			[[ -z "$SDKROOT" ]] || break
		done
	fi
fi

if [[ -z "${SDKROOT:-}" || ! -d "$SDKROOT" ]]; then
	echo 'iPhoneOS SDK not found. Run xtool setup, or export SDKROOT=/path/to/iPhoneOS.sdk.' >&2
	exit 1
fi

export SDKROOT

cargo build --release --target aarch64-apple-ios
mkdir -p lib
cp target/aarch64-apple-ios/release/libstafet_crypto.a lib/
