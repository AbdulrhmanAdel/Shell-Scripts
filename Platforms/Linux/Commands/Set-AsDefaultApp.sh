#!/usr/bin/env bash
set -euo pipefail

browser=false
if [[ "${1:-}" == --browser ]]; then browser=true; shift; fi
if (( $# < 2 )); then
    echo "Usage: ${0##*/} [--browser] <menu-entry.desktop> <mime-type>..." >&2
    exit 2
fi
desktop="$1"; shift
types=("$@")

found=false
for folder in "${XDG_DATA_HOME:-$HOME/.local/share}/applications" /usr/local/share/applications /usr/share/applications; do
    [[ -f "$folder/$desktop" ]] && found=true
done
if ! $found; then
    echo "[ERROR] No menu entry named $desktop" >&2
    exit 1
fi

if ! command -v qtpaths >/dev/null; then
    qt="$(command -v qtpaths6 || true)"
    for candidate in /usr/lib/qt6/bin/qtpaths /usr/lib64/qt6/bin/qtpaths; do
        [[ -n "$qt" ]] || { [[ -x "$candidate" ]] && qt="$candidate"; }
    done
    if [[ -n "$qt" ]]; then
        tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
        ln -s "$qt" "$tmp/qtpaths"
        export PATH="$tmp:$PATH"
    fi
fi

xdg-mime default "$desktop" "${types[@]}"
$browser && xdg-settings set default-web-browser "$desktop"
update-desktop-database "${XDG_DATA_HOME:-$HOME/.local/share}/applications" >/dev/null 2>&1 || true
kbuildsycoca6 >/dev/null 2>&1 || true

failed=0
for mime in "${types[@]}"; do
    current="$(xdg-mime query default "$mime" || true)"
    if [[ "$current" != "$desktop" ]]; then
        echo "[ERROR] $mime still opens with ${current:-nothing}" >&2
        failed=1
    fi
done
(( failed )) && exit 1
echo "[OK] $desktop is the default for ${#types[@]} file types."
