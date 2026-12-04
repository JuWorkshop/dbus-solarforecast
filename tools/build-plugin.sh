#!/bin/bash
# Recompile plugin/Forecast.json depuis plugin/Forecast/ForecastPage.qml.
#   bash tools/build-plugin.sh /chemin/gui-v2-plugin-compiler.py     (rcc, lupdate, lrelease Qt 6 dans le PATH)
set -eu
ROOT=$(cd "$(dirname "$0")/.." && pwd)
COMPILER=$(readlink -f "${1:?usage : $0 gui-v2-plugin-compiler.py}")
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
mkdir "$TMP/Forecast"
cp "$ROOT/plugin/Forecast/ForecastPage.qml" "$TMP/Forecast/"
cd "$TMP/Forecast"
python3 "$COMPILER" --name Forecast --version 1.0 --min-required-version v1.3.22 --max-required-version v1.3.99 \
    --settings ForecastPage.qml
cp "$TMP/Forecast/Forecast.json" "$ROOT/plugin/Forecast.json"
echo "-> $ROOT/plugin/Forecast.json"
