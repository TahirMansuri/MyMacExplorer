#!/bin/bash
# Opens the app on GitHub's Mac with sample files, checks that it stays open, and takes pictures.
set -euo pipefail
if [ -z "${GITHUB_ACTIONS:-}" ]; then echo "Only for GitHub's build machine."; exit 1; fi
APP="$1"; OUT="$2"; ID="io.github.tahirmansuri.MyMacExplorer"
mkdir -p "$OUT" "$HOME/C/Projects/Website" "$HOME/C/College" "$HOME/D/Photos"
echo "Hello" > "$HOME/C/Notes.txt"; head -c 3000000 /dev/zero > "$HOME/C/Report.pdf"
picture() { sleep 4; pgrep -x MyMacExplorer >/dev/null || { echo "The app closed by itself."; exit 1; }; screencapture -x "$OUT/$1.png" || true; }

open "$APP"
picture 1-first-start
osascript -e 'tell application "System Events" to keystroke "q" using command down' || true
sleep 2; pkill -x MyMacExplorer || true
JSON='[{"letter":"C","label":"Local Disk","path":"'"$HOME"'/C"},{"letter":"D","label":"Local Disk","path":"'"$HOME"'/D"}]'
defaults write "$ID" drives -data "$(printf %s "$JSON" | xxd -p | tr -d '\n')"
open "$APP"
picture 2-this-mac
open -a "$APP" "$HOME/C"
picture 3-folder
pkill -x MyMacExplorer || true
find "$HOME/Library/Logs/DiagnosticReports" -name 'MyMacExplorer*' -exec cp {} "$OUT/" \; 2>/dev/null || true
echo "The app opened and stayed open."
# Small copies in the log, for looking at the pictures without downloading them.
for file in "$OUT"/*.png; do
  sips -Z 1100 -s format jpeg -s formatOptions 45 "$file" --out /tmp/small.jpg >/dev/null
  echo "PICTURE $(basename "$file") $(base64 -i /tmp/small.jpg | tr -d '\n' | fold -w 4000 | sed 's/^/PART /' | wc -l)"
  base64 -i /tmp/small.jpg | tr -d '\n' | fold -w 4000 | sed 's/^/PART /'; echo; echo "PICTURE-END"
done
