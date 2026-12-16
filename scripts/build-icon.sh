#!/usr/bin/env bash

set -euo pipefail
cd "$(dirname "$0")/.."

mkdir -p Resources/CompiledIcon

actool Resources/Stafet.icon \
	--compile Resources/CompiledIcon \
	--platform iphoneos \
	--minimum-deployment-target 27.0 \
	--target-device iphone \
	--app-icon Stafet \
	--output-partial-info-plist Resources/CompiledIcon/IconInfo.plist