#!/bin/sh
# Renders every mock*.html beside this script to a PNG, 1:1.
cd "$(dirname "$0")" || exit 1
for f in mock*.html; do
  "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome" --headless=new --disable-gpu --hide-scrollbars --no-first-run \
    --window-size=760,520 --virtual-time-budget=6000 --screenshot="$PWD/${f%.html}.png" "file://$PWD/$f" >/dev/null 2>&1
  echo "rendered ${f%.html}.png"
done
