#!/bin/bash
# Optional per-user helper. Keep collection independent of the signed app bundle.
set -euo pipefail
cd "$(dirname "$0")/.."
umask 077
label=local.costlens.reset-history
# Use the installed command line tools independently of Xcode app upgrades.
if [[ -z "${DEVELOPER_DIR:-}" && -x /Library/Developer/CommandLineTools/usr/bin/python3 ]]; then
    export DEVELOPER_DIR=/Library/Developer/CommandLineTools
fi
domain="gui/$(id -u)"
folder="$HOME/Library/Application Support/Cost Lens/Reset History"
agent="$HOME/Library/LaunchAgents/$label.plist"
page="Weekly Resets.html"
if [[ "${1:-}" == "--stop" ]]; then
    if launchctl print "$domain/$label" >/dev/null 2>&1; then
        launchctl bootout "$domain/$label"
    fi
    if [[ -f "$agent" ]]; then mv "$agent" "$folder/paused.plist"; fi
    echo "Scheduled checks stopped. Your journal and dashboard are unchanged."
    exit 0
fi
options=()
for option in "$@"; do
    case "$option" in
        --include-legacy) options+=("$option") ;;
        --alerts) options+=(--alerts on) ;;
        --local-alerts) options+=(--alerts local) ;;
        --no-alerts) options+=(--alerts off) ;;
        *) echo "Usage: $0 [--include-legacy] [--alerts | --local-alerts | --no-alerts] or --stop" >&2; exit 1 ;;
    esac
done
bash reset-history/build.sh
if [[ -L "$folder" || -L "$folder/bin" || -L "$agent" ]]; then exit 1; fi
mkdir -p "$folder/bin" "$HOME/Library/LaunchAgents"
install -m 700 .build/reset-history/probe "$folder/bin/probe"
ditto ".build/reset-history/Cost Lens Alerts.app" "$folder/bin/Cost Lens Alerts.app"
codesign --verify --strict --deep "$folder/bin/Cost Lens Alerts.app"
install -m 600 reset-history/{history.py,analysis.py,alerts.py,dashboard.py,dashboard.html} "$folder/bin/"
/usr/bin/python3 -E -s "$folder/bin/history.py" --enroll ${options[@]+"${options[@]}"}
/usr/bin/python3 - "$label" "$folder" "$agent" <<'PY'
import os, plistlib, sys, tempfile
from pathlib import Path
label, folder, agent = sys.argv[1:]
spec = dict(Label=label, RunAtLoad=True, ProcessType='Background',
            ProgramArguments=[sys.executable,'-E','-s',folder+'/bin/history.py'],
            StartCalendarInterval=[dict(Minute=m) for m in (0,15,30,45)],
            StandardErrorPath=folder+'/last-error.log')
with tempfile.NamedTemporaryFile(dir=Path(agent).parent,delete=False) as f:
    plistlib.dump(spec,f)
os.replace(f.name,agent)
PY
plutil -lint "$agent"
if launchctl print "$domain/$label" >/dev/null 2>&1; then
    launchctl bootout "$domain/$label"
fi
launchctl bootstrap "$domain" "$agent"
if [[ ! -e "$HOME/Desktop/$page" && ! -L "$HOME/Desktop/$page" ]]; then
    ln -s "$folder/$page" "$HOME/Desktop/$page"
fi
echo "$folder/$page"
