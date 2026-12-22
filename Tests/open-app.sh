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

# Use the app from the keyboard and look at the files afterwards.
press() { osascript -e "tell application \"System Events\" to $1"; sleep 1.5; }
expect() { if [ -e "$2" ]; then echo "ok    $1"; else echo "FAIL  $1"; screencapture -x "$OUT/fail.png"; BAD=1; fi; }
gone() { if [ -e "$2" ]; then echo "FAIL  $1"; screencapture -x "$OUT/fail.png"; BAD=1; else echo "ok    $1"; fi; }
BAD=0
press 'keystroke "notes"'
press 'key code 120'
press 'keystroke "Memo"'
picture 4-rename
press 'key code 36'
expect "F2 renames and keeps the ending" "$HOME/C/Memo.txt"
press 'keystroke "x" using command down'
open -a "$APP" "$HOME/D"; sleep 2
press 'keystroke "v" using command down'
expect "cut and paste moves the file" "$HOME/D/Memo.txt"
gone "the cut file left its folder" "$HOME/C/Memo.txt"
picture 5-pasted
press 'keystroke "z" using command down'
expect "undo moves it back" "$HOME/C/Memo.txt"
press 'keystroke "photos"'
press 'keystroke "c" using control down'
press 'keystroke "v" using control down'
expect "Ctrl+C and Ctrl+V make a copy" "$HOME/D/Photos - Copy"
press 'key code 51 using command down'
gone "delete removes the selected copy" "$HOME/D/Photos - Copy"
expect "and only that" "$HOME/D/Photos"
press 'keystroke "n" using {command down, shift down}'
press 'keystroke "Music"'
press 'key code 36'
expect "a new folder can be named straight away" "$HOME/D/Music"
picture 6-end

# The same with the mouse. The window is put in a known place first.
xcrun swiftc "$(dirname "$0")/mouse.swift" -o /tmp/mouse
mouse() { /tmp/mouse "$@"; sleep 1.5; }
screencapture -x /tmp/pic.png && sips -s format png -Z 640 /tmp/pic.png --out "$HOME/C/Projects/Picture.png" >/dev/null
mkdir -p "$HOME/C/Projects/Archive"; echo "one" > "$HOME/C/Projects/Letter.txt"
quit() { pkill -x MyMacExplorer || true; sleep 2; }
place() { osascript -e 'tell application "System Events" to tell process "MyMacExplorer" to tell window 1' -e 'set position to {40, 60}' -e 'set size to {940, 560}' -e 'end tell'; sleep 1; }
quit; defaults write "$ID" viewMode large; defaults write "$ID" showPreview -bool true
open -a "$APP" "$HOME/C/Projects"; sleep 4; place
press 'keystroke "picture"'
picture 8-icons
quit; defaults write "$ID" viewMode details; defaults write "$ID" showPreview -bool false
open -a "$APP" "$HOME/C/Projects"; sleep 4; place
# Rows: Archive, Website, Letter.txt, Picture.png, each 28 high.
ROW=$((60 + 40 + 45 + 38 + 28 + 14)); X=360
mouse right $X $((ROW + 56))
picture 9-menu
press 'key code 53'
mouse drag $X $((ROW + 56)) $X $ROW
expect "dragging a file onto a folder moves it" "$HOME/C/Projects/Archive/Letter.txt"
picture 10-dragged
press 'keystroke "z" using command down'
expect "and undo brings it back" "$HOME/C/Projects/Letter.txt"
mouse click 925 $((60 + 40 + 45 + 19))
picture 11-tidy
press 'key code 36'
expect "Tidy Up sorts the picture" "$HOME/C/Projects/Images/Picture.png"
expect "and the letter" "$HOME/C/Projects/Documents/Letter.txt"
press 'keystroke "z" using command down'
expect "undo brings both back" "$HOME/C/Projects/Letter.txt"
mouse double $X $ROW
picture 12-opened
press 'key code 51'
press 'keystroke "letter"'
press 'key code 51 using command down'
gone "delete" "$HOME/C/Projects/Letter.txt"
quit
open -a "$APP" "$HOME/.Trash"; sleep 4; place
COUNT=$(osascript -e 'tell application "System Events" to count windows of process "MyMacExplorer"')
if [ "$COUNT" = 1 ]; then echo "ok    a folder opens in one window"; else echo "FAIL  a folder opened $COUNT windows"; BAD=1; fi
press 'keystroke "letter"'
picture 13-trash
mouse click 798 $((60 + 40 + 45 + 19))
expect "Put Back works after the app was closed" "$HOME/C/Projects/Letter.txt"
ls -lde "$HOME/C" "$HOME/D"
# What Finder does when it is told to delete C.
osascript -e 'with timeout of 8 seconds' -e 'tell application "Finder" to delete (POSIX file "'"$HOME"'/C" as alias)' -e 'end timeout' || true
screencapture -x "$OUT/7-finder.png" || true
expect "Finder does not delete C" "$HOME/C/Memo.txt"
pkill -x MyMacExplorer || true
find "$HOME/Library/Logs/DiagnosticReports" -name 'MyMacExplorer*' -exec cp {} "$OUT/" \; 2>/dev/null || true
if [ "$BAD" = 0 ]; then echo "The app opened and stayed open."; fi
# Small copies in the log, for looking at the pictures without downloading them.
for file in "$OUT"/*.png; do
  sips -Z 1100 -s format jpeg -s formatOptions 45 "$file" --out /tmp/small.jpg >/dev/null
  echo "PICTURE $(basename "$file") $(base64 -i /tmp/small.jpg | tr -d '\n' | fold -w 4000 | sed 's/^/PART /' | wc -l)"
  base64 -i /tmp/small.jpg | tr -d '\n' | fold -w 4000 | sed 's/^/PART /'; echo; echo "PICTURE-END"
done
exit "$BAD"
