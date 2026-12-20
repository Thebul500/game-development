#!/usr/bin/env bash
# Every check that works without Studio: build, lint, type analysis, unit tests, simulation.
# Needs the tools in rokit.toml (run `rokit install` once). Run from anywhere.
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build

echo "== build"
rojo build -o build/Game001.rbxl

echo "== lint"
selene --allow-warnings src tests

echo "== types"
types=build/globalTypes.d.luau
if [ ! -s "$types" ]; then
	curl -fsSL --retry 3 -o "$types.part" \
		https://raw.githubusercontent.com/JohnnyMorganz/luau-lsp/1.71.0/scripts/globalTypes.d.luau
	mv "$types.part" "$types"
fi
rojo sourcemap -o build/sourcemap.json
luau-lsp analyze --definitions="$types" --sourcemap=build/sourcemap.json --no-strict-dm-types src

echo "== unit tests"
lune run tools/headless/unit build/Game001.rbxl

if [ -f tools/headless/sim.luau ]; then
	echo "== simulation"
	lune run tools/headless/sim build/Game001.rbxl
fi
echo "all checks passed"
