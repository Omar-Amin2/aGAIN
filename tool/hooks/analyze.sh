#!/bin/zsh
# PostToolUse hook (.claude/settings.json): after Claude edits a .dart file, analyze that file so a
# missing brace or a bad type shows up now, not in the late `tool/check.sh` run. A floor, not the gate.
input=$(cat)
file=$(print -r -- "$input" | /usr/bin/python3 -I -c 'import json,sys; print(json.load(sys.stdin).get("tool_input",{}).get("file_path",""))' 2>/dev/null)
[[ "$file" == *.dart && -f "$file" ]] || exit 0
root=${file%%/lib/*}; [[ "$root" == "$file" ]] && root=${file%%/test/*}; [[ "$root" == "$file" ]] && exit 0
[[ -f "$root/pubspec.yaml" ]] || exit 0
out=$(cd "$root" && dart analyze "$file" 2>&1)
if [[ $? -ne 0 ]]; then
  print -r -- "dart analyze found problems in $file:" >&2
  print -r -- "$out" | tail -25 >&2
  exit 2
fi
exit 0
