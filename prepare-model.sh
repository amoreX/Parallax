#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
model=DepthAnythingV2SmallF16
if [ -f "Assets/$model.mlmodelc/coremldata.bin" ]; then exit 0; fi
mkdir -p .build
work=$(mktemp -d .build/model.XXXXXXXX)
trap 'rm -rf "$work"' EXIT
curl -fSL --retry 2 "https://ml-assets.apple.com/coreml/models/Image/DepthEstimation/DepthAnything/$model.mlpackage.zip" -o "$work/model.zip"
echo "8e875979ec82fa46f292468a7567a520b2aa07c41008c32141f3396da05a4067  $work/model.zip" | shasum -a 256 --check
unzip -qo "$work/model.zip" "$model.mlpackage/*" -d "$work"
swift - "$work/$model.mlpackage" "Assets/$model.mlmodelc" <<'SWIFT'
import Foundation
import CoreML
let source = URL(fileURLWithPath: CommandLine.arguments[1])
let destination = URL(fileURLWithPath: CommandLine.arguments[2])
let compiled = try MLModel.compileModel(at: source)
try FileManager.default.moveItem(at: compiled, to: destination)
SWIFT
