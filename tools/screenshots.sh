#!/bin/bash
# Retakes every screenshot of the README from the demonstration mode
# (invented drives only). Needs build/Vigie.app; run ./build.sh first.
set -euo pipefail
cd "$(dirname "$0")/.."
BIN="build/Vigie.app/Contents/MacOS/Vigie"
WINID="$(mktemp -d)/window-id"
swiftc -O tools/window-id.swift -o "$WINID"

# shot <name> <window title pattern> <launch arguments…>
shot() {
    local name="$1" pattern="$2"; shift 2
    "$BIN" -demoData YES -AppleLanguages "(en)" -zoom 1.0 -expandedDrives "" -sidebarMode "${MODE:-drives}" "$@" >/dev/null 2>&1 &
    local pid=$!
    sleep 3
    local id
    id="$("$WINID" Vigie "$pid" | grep -E "$pattern" | head -1 | cut -f1)"
    screencapture -x -o -l "$id" "docs/screenshot-$name.png"
    kill "$pid"; wait "$pid" 2>/dev/null || true
    echo "docs/screenshot-$name.png"
}

shot main        $'\tVigie$'    -selectedDrive demo3 -detailTab attributes
shot nvme        $'\tVigie$'    -selectedDrive demo1 -detailTab attributes
shot failing     $'\tVigie$'    -selectedDrive demo4 -detailTab attributes
shot log         $'\tVigie$'    -selectedDrive demo3 -detailTab journal
shot tree        $'\tVigie$'    -selectedDrive demo1 -detailTab attributes -expandedDrives demo1,demo3
MODE=volumes shot volumes $'\tVigie$' -selectedDrive demo3 -detailTab attributes
shot raid        $'\tVigie$'    -selectedDrive raid:DEMO0000RAID0001 -detailTab attributes -expandedDrives raid:DEMO0000RAID0001
shot raid-degraded $'\tVigie$' -selectedDrive raid:DEMO0000RAID0001 -detailTab journal -demoStage degraded
shot raid-softraid $'\tVigie$' -selectedDrive raid:DEMO0000RAID0001 -detailTab softraid -demoStage degraded
shot unavailable $'\tVigie$'    -selectedDrive demo5
shot empty       $'\tVigie$'    -demoStage empty
shot zoom        $'\tVigie$'    -selectedDrive demo2 -detailTab attributes -zoom 1.3
shot settings    'Settings'     -selectedDrive demo1 -showSettings YES -keepAwake YES -keepAwakeChosen raid:DEMO0000RAID0001
shot alerts      'Settings'     -selectedDrive demo1 -showSettings YES -mailAlerts YES -mailTo ops@wrenfield.example -mailFrom vigie@wrenfield.example -mailHost smtp.wrenfield.example -mailUser vigie@wrenfield.example
shot about       'About'        -selectedDrive demo1 -showAbout YES
