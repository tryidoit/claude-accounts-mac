#!/bin/bash
# claude-accounts v6: run several Claude Desktop accounts side by side (macOS).
# Each account = own Electron user-data dir (own login). Shared files are symlinked from shared/.
# Usage: claude-accounts.sh {install|setup|list|status|launch|openall|switch|quit|tray|hide|do|new|rename|remove|reset|share|limit|limits|usage|login|sync|raycast|menubar|pick}
set -euo pipefail

ROOT="${CLAUDE_ACCTS_ROOT:-$HOME/ClaudeAccounts}"
SHARED="$ROOT/shared"; PROFILES="$ROOT/profiles"; NAMES="$ROOT/accounts.txt"
RDIR="${CLAUDE_RAYCAST_DIR:-$HOME/Raycastscripts}"
LIMITS="$ROOT/limits.tsv"; LIMLOG="$ROOT/limits.log"
DEFAULT_DIR="$HOME/Library/Application Support/Claude"
SHARED_FILES=("claude_desktop_config.json")   # more names come from $ROOT/shared.txt (see: share add <file>)
if [ -f "$ROOT/shared.txt" ]; then
  while IFS= read -r _l; do [ -n "$_l" ] && [ "$_l" != claude_desktop_config.json ] && SHARED_FILES+=("$_l"); done < "$ROOT/shared.txt" || true
fi

slug() { local s; s="$(echo "$1" | tr ' ' '-' | tr -cd 'A-Za-z0-9._-')"; if [ -n "$s" ]; then echo "$s"; else echo "acct-$(printf '%s' "$1" | cksum | cut -d' ' -f1)"; fi; }
pdir() { echo "$PROFILES/$(slug "$1")"; }
clean() { printf '%s' "${1:-}" | tr -d '"\\|\n' | sed 's/^ *//;s/ *$//' | cut -c1-40; }
resolve() { if [[ "$1" =~ ^[0-9]+$ ]]; then sed -n "${1}p" "$NAMES"; else echo "$1"; fi; }
known() { [ -n "${1:-}" ] && grep -qxF "$1" "$NAMES"; }
mainpid() { pgrep -f "MacOS/Claude --user-data-dir=$(pdir "$1")\$" | head -1 || true; }
defpid() { pgrep -f 'MacOS/Claude$' | head -1 || true; }
memmb() { ps -axo rss=,command= | awk -v k="user-data-dir=$(pdir "$1")" '{i=index($0,k); if(i){r=substr($0,i+length(k),1); if(r==""||r==" ") s+=$1}} END{printf "%d", s/1024}'; }
focus() { osascript -e "tell application \"System Events\" to set frontmost of (first process whose unix id is $1) to true" >/dev/null 2>&1 || true; }
quit_pid() {
  local p="${1:-}" i; [ -n "$p" ] || return 0
  kill -TERM "$p" 2>/dev/null || return 0
  for i in 1 2 3 4 5 6 7 8 9 10; do kill -0 "$p" 2>/dev/null || return 0; sleep 0.5; done
}
safe_dir() { case "$1" in "$PROFILES"/?*) ;; *) echo "Bad profile path" >&2; exit 1 ;; esac; }
running_pid() { # pid of a running account, or exit with an error
  local n p; n="$(resolve "${1:-}")"; known "$n" || { echo "Unknown account: ${1:-}" >&2; exit 1; }
  p="$(mainpid "$n")"; [ -n "$p" ] || { echo "$n is not running" >&2; exit 1; }; echo "$p"
}

reconcile() { # pull app-rewritten (de-symlinked) shared files back into shared/, relink
  local dir="$1" f; [ -d "$dir" ] || return 0
  for f in "${SHARED_FILES[@]}"; do
    local link="$dir/$f" target="$SHARED/$f"
    if [ -e "$link" ] && [ ! -L "$link" ]; then
      if [ ! -e "$target" ] || [ "$link" -nt "$target" ]; then cp "$link" "$target"; fi
      rm "$link"
    fi
    [ -e "$target" ] && ln -sfn "$target" "$link"
  done
}
reconcile_all() { local n; while IFS= read -r n; do [ -n "$n" ] && reconcile "$(pdir "$n")"; done < "$NAMES"; return 0; }

cmd_setup() {
  mkdir -p "$SHARED" "$PROFILES"
  [ -f "$NAMES" ] || printf 'Account 1\nAccount 2\nAccount 3\n' > "$NAMES"
  local f n
  for f in "${SHARED_FILES[@]}"; do
    [ -e "$SHARED/$f" ] || { [ -f "$DEFAULT_DIR/$f" ] && cp "$DEFAULT_DIR/$f" "$SHARED/$f"; } || true
  done
  while IFS= read -r n; do [ -n "$n" ] && mkdir -p "$(pdir "$n")"; done < "$NAMES"
  reconcile_all; echo "Ready: $ROOT"
}

cmd_status() { # idx|name|pid|memMB|uptime|5h-secs-left|week-secs-left  and  default|pid  (arg light: skip memory/uptime, prune expired limits)
  local i=0 n p m e a b t
  if [ "${1:-}" = light ]; then limits_prune; fi
  t="$(now)"
  while IFS= read -r n; do
    i=$((i+1)); [ -n "$n" ] || continue
    p="$(mainpid "$n")"; m=""; e=""
    if [ -n "$p" ] && [ "${1:-}" != light ]; then m="$(memmb "$n")"; e="$(ps -o etime= -p "$p" | tr -d ' ')"; fi
    a="$(lim_get "$n" 5h)"; b="$(lim_get "$n" week)"
    if [ -n "$a" ]; then a=$((a-t)); else a=0; fi
    if [ -n "$b" ]; then b=$((b-t)); else b=0; fi
    echo "$i|$n|$p|$m|$e|$a|$b"
  done < "$NAMES"
  echo "default|$(defpid)"
}
cmd_list() {
  local line a b c d e f g x
  while IFS= read -r line; do
    IFS='|' read -r a b c d e f g <<<"$line"
    if [ "$a" = default ]; then if [ -n "$b" ]; then echo "-  default Claude (unmanaged, running)"; fi; continue; fi
    x=""
    if [ "${f:-0}" -gt 0 ]; then x="$x  [5h limit: $(human "$f")]"; fi
    if [ "${g:-0}" -gt 0 ]; then x="$x  [week limit: $(human "$g")]"; fi
    if [ -n "$c" ]; then echo "$a. $b  (running, ${d} MB, up $e)$x"; else echo "$a. $b$x"; fi
  done < <(cmd_status)
}

cmd_launch() { # open (or focus) one account; others keep running
  local n d p; n="$(resolve "$1")"; known "$n" || { echo "Unknown account: $1" >&2; exit 1; }
  d="$(pdir "$n")"; mkdir -p "$d"; reconcile_all
  p="$(mainpid "$n")"
  if [ -n "$p" ]; then focus "$p"; else open -n -a Claude --args --user-data-dir="$d"; fi
  echo "Opened: $n"
}
cmd_openall() { local n; while IFS= read -r n; do [ -n "$n" ] && cmd_launch "$n" >/dev/null && sleep 1; done < "$NAMES"; echo "Opened all"; }
cmd_switch() { # only this account stays open (quits the others, incl. default)
  local n m; n="$(resolve "$1")"; known "$n" || { echo "Unknown account: $1" >&2; exit 1; }
  while IFS= read -r m; do [ -n "$m" ] && [ "$m" != "$n" ] && quit_pid "$(mainpid "$m")"; done < "$NAMES"
  quit_pid "$(defpid)"; cmd_launch "$n"
}
cmd_quit() {
  local t="${1:-all}" n
  case "$t" in
    all) while IFS= read -r n; do [ -n "$n" ] && quit_pid "$(mainpid "$n")"; done < "$NAMES"; quit_pid "$(defpid)" ;;
    default) quit_pid "$(defpid)" ;;
    *) n="$(resolve "$t")"; known "$n" || { echo "Unknown account: $t" >&2; exit 1; }; quit_pid "$(mainpid "$n")" ;;
  esac
  echo "Quit: $t"
}
cmd_tray() { # click that instance's own Claude menu bar icon (needs Accessibility permission)
  local p; p="$(running_pid "${1:-}")"
  if osascript -e 'tell application "System Events" to tell (first process whose unix id is '"$p"') to click menu bar item 1 of menu bar 2' >/dev/null 2>&1; then echo "Clicked menu bar icon"; else echo "Could not click: allow Accessibility"; fi
}
cmd_hide() { # hide that instance's windows
  local p; p="$(running_pid "${1:-}")"
  if osascript -e 'tell application "System Events" to set visible of (first process whose unix id is '"$p"') to false' >/dev/null 2>&1; then echo "Hidden"; else echo "Could not hide: allow Accessibility"; fi
}
cmd_do() { # do <n|name> <launch|switch|quit|tray|hide|reset>
  case "${2:-}" in
    launch) cmd_launch "$1" ;; switch) cmd_switch "$1" ;; quit) cmd_quit "$1" ;;
    tray) cmd_tray "$1" ;; hide) cmd_hide "$1" ;; reset) cmd_reset "$1" ;;
    *) echo "Unknown action: ${2:-}" >&2; exit 1 ;;
  esac
}
cmd_new() { # add an account slot and open it
  local n; n="$(clean "${1:-}")"
  [ -n "$n" ] || { echo "Name required" >&2; exit 1; }
  known "$n" || echo "$n" >> "$NAMES"
  mkdir -p "$(pdir "$n")"; cmd_raycast >/dev/null; cmd_launch "$n"
}
cmd_rename() { # rename <n|name> <new name>; keeps the login, relaunches if it was running
  local old new od nd was=0
  old="$(resolve "${1:-}")"; known "$old" || { echo "Unknown account: ${1:-}" >&2; exit 1; }
  new="$(clean "${2:-}")"; [ -n "$new" ] || { echo "New name required" >&2; exit 1; }
  [ "$new" = "$old" ] && { echo "Unchanged"; exit 0; }
  known "$new" && { echo "Name already used: $new" >&2; exit 1; }
  od="$(pdir "$old")"; nd="$(pdir "$new")"; safe_dir "$od"; safe_dir "$nd"
  [ -e "$nd" ] && { echo "Name clashes with an existing profile" >&2; exit 1; }
  if [ -n "$(mainpid "$old")" ]; then was=1; quit_pid "$(mainpid "$old")"; fi
  if [ -d "$od" ]; then mv "$od" "$nd"; else mkdir -p "$nd"; fi
  awk -v o="$old" -v n="$new" '$0==o{print n;next}{print}' "$NAMES" > "$NAMES.tmp" && mv "$NAMES.tmp" "$NAMES"
  for uf in usage.tsv usage-cal.tsv; do if [ -f "$ROOT/$uf" ]; then awk -F'\t' -v o="$old" -v n="$new" 'BEGIN{OFS="\t"} $2==o{$2=n} {print}' "$ROOT/$uf" > "$ROOT/$uf.tmp" && mv "$ROOT/$uf.tmp" "$ROOT/$uf"; fi; done
  if [ -f "$LIMITS" ]; then awk -F'\t' -v o="$(slug "$old")" -v n="$(slug "$new")" 'BEGIN{OFS="\t"} $1==o{$1=n} {print}' "$LIMITS" > "$LIMITS.tmp" && mv "$LIMITS.tmp" "$LIMITS"; fi
  reconcile "$nd"; cmd_raycast >/dev/null
  if [ "$was" = 1 ]; then cmd_launch "$new" >/dev/null; fi
  echo "Renamed: $old -> $new"
}
cmd_remove() { # quit, move the profile to the Trash, drop the slot
  local n d; n="$(resolve "${1:-}")"; known "$n" || { echo "Unknown account: ${1:-}" >&2; exit 1; }
  d="$(pdir "$n")"; safe_dir "$d"; quit_pid "$(mainpid "$n")"
  if [ -d "$d" ]; then mv "$d" "$HOME/.Trash/$(basename "$d")-$(date +%s)"; fi
  grep -vxF "$n" "$NAMES" > "$NAMES.tmp" || true; mv "$NAMES.tmp" "$NAMES"
  lim_set "$n" 5h ""; lim_set "$n" week ""
  for uf in usage.tsv usage-cal.tsv; do if [ -f "$ROOT/$uf" ]; then awk -F'\t' -v n="$n" '$2!=n' "$ROOT/$uf" > "$ROOT/$uf.tmp" || true; mv "$ROOT/$uf.tmp" "$ROOT/$uf"; fi; done
  cmd_raycast >/dev/null; echo "Removed: $n (profile in Trash)"
}
cmd_reset() { # wipe one account's login (keeps shared-file links)
  local n d; n="$(resolve "${1:-}")"; known "$n" || { echo "Unknown account: ${1:-}" >&2; exit 1; }
  d="$(pdir "$n")"; safe_dir "$d"; quit_pid "$(mainpid "$n")"
  if [ -d "$d" ]; then find "$d" -mindepth 1 -maxdepth 1 ! -type l -exec rm -rf {} +; fi
  echo "Reset login: $n"
}
cmd_share() { # share list | share add <file in the Claude data folder; small config files only>
  case "${1:-list}" in
    add) local f; f="$(basename "${2:-}")"; { [ -n "$f" ] && [ "$f" != . ]; } || { echo "File name required" >&2; exit 1; }
         grep -qxF "$f" "$ROOT/shared.txt" 2>/dev/null || echo "$f" >> "$ROOT/shared.txt"
         SHARED_FILES+=("$f"); [ -e "$SHARED/$f" ] || { [ -f "$DEFAULT_DIR/$f" ] && cp "$DEFAULT_DIR/$f" "$SHARED/$f"; } || true
         reconcile_all; echo "Sharing: $f" ;;
    *) printf '%s\n' "${SHARED_FILES[@]}" ;;
  esac
}

now() { date +%s; }
name_of_slug() { local n; while IFS= read -r n; do if [ -n "$n" ] && [ "$(slug "$n")" = "$1" ]; then echo "$n"; return 0; fi; done < "$NAMES"; echo "$1"; }
human() { # seconds -> 1d4h | 2h05m | 12m
  local s="$1"
  if [ "$s" -ge 86400 ]; then echo "$((s/86400))d$(((s%86400)/3600))h"
  elif [ "$s" -ge 3600 ]; then printf '%dh%02dm\n' $((s/3600)) $(((s%3600)/60))
  else echo "$(((s+59)/60))m"; fi
}
parse_reset() { # 5h | 2h30m | 90m | 3d | 15:40 | 3:40pm | 3pm -> epoch of the reset time
  local t up n s=0 e; t="$(echo "$1" | tr -d ' ' | tr 'A-Z' 'a-z')"; n="$(now)"
  if [[ "$t" =~ ^@([0-9]+)$ ]]; then echo "${BASH_REMATCH[1]}"; return 0
  elif [[ "$t" =~ ^([0-9]+)d$ ]]; then s=$((BASH_REMATCH[1]*86400))
  elif [[ "$t" =~ ^([0-9]+)h([0-9]+)m?$ ]]; then s=$((BASH_REMATCH[1]*3600+BASH_REMATCH[2]*60))
  elif [[ "$t" =~ ^([0-9]+)h$ ]]; then s=$((BASH_REMATCH[1]*3600))
  elif [[ "$t" =~ ^([0-9]+)m$ ]]; then s=$((BASH_REMATCH[1]*60))
  else
    up="$(echo "$t" | tr 'a-z' 'A-Z')"
    e="$(date -j -f '%I:%M%p' "$up" +%s 2>/dev/null || date -j -f '%I%p' "$up" +%s 2>/dev/null || date -j -f '%H:%M' "$up" +%s 2>/dev/null || true)"
    [ -n "$e" ] || return 1
    [ "$e" -gt "$n" ] || e=$((e+86400)); echo "$e"; return 0
  fi
  [ "$s" -gt 0 ] || return 1; echo $((n+s))
}
lim_get() { [ -f "$LIMITS" ] || return 0; awk -F'\t' -v s="$(slug "$1")" -v k="$2" '$1==s && $2==k {print $3}' "$LIMITS" | tail -1; }
lim_set() { # lim_set <name> <kind> <epoch, or empty to remove>
  local s; s="$(slug "$1")"; touch "$LIMITS"
  awk -F'\t' -v s="$s" -v k="$2" '!($1==s && $2==k)' "$LIMITS" > "$LIMITS.tmp" || true
  if [ -n "${3:-}" ]; then printf '%s\t%s\t%s\n' "$s" "$2" "$3" >> "$LIMITS.tmp"; fi
  mv "$LIMITS.tmp" "$LIMITS"
}
limits_prune() { # drop limits whose reset time has passed (log + notify)
  [ -f "$LIMITS" ] || return 0
  local t s k e nm keep=""; t="$(now)"
  while IFS=$'\t' read -r s k e; do
    [ -n "$s" ] || continue
    if [ "$e" -le "$t" ]; then
      nm="$(name_of_slug "$s")"
      printf '%s\t%s\t%s\n' "$(date '+%Y-%m-%d %H:%M')" "$nm" "$k limit reset" >> "$LIMLOG"
      osascript -e 'display notification "'"$k"' usage limit should be reset" with title "Claude: '"$nm"'"' >/dev/null 2>&1 || true
    else
      keep+="$s"$'\t'"$k"$'\t'"$e"$'\n'
    fi
  done < "$LIMITS"
  printf '%s' "$keep" > "$LIMITS.tmp"; mv "$LIMITS.tmp" "$LIMITS"
}
cmd_limit() { # limit <n|name> <5h|week|clear> [reset: 5h | 2h30m | 90m | 3d | 15:40 | 3:40pm]
  local n k r e; n="$(resolve "${1:-}")"; known "$n" || { echo "Unknown account: ${1:-}" >&2; exit 1; }
  k="${2:-}"
  case "$k" in
    clear) lim_set "$n" 5h ""; lim_set "$n" week ""; echo "Cleared limits: $n"; return 0 ;;
    5h|week) ;;
    *) echo "Use: limit <account> <5h|week|clear> [reset]" >&2; exit 1 ;;
  esac
  r="${3:-}"; if [ -z "$r" ]; then if [ "$k" = 5h ]; then r=5h; else r=7d; fi; fi
  e="$(parse_reset "$r")" || { echo "Could not read reset time: $r" >&2; exit 1; }
  lim_set "$n" "$k" "$e"
  printf '%s\t%s\t%s\n' "$(date '+%Y-%m-%d %H:%M')" "$n" "$k limit hit" >> "$LIMLOG"
  echo "$n: $k limit, resets in $(human $((e-$(now))))"
}
cmd_limits() { # limits [history [N]]
  if [ "${1:-}" = history ]; then
    if [ -f "$LIMLOG" ]; then tail -n "${2:-20}" "$LIMLOG"; else echo "No history yet"; fi; return 0
  fi
  limits_prune
  local any=0 n k e
  while IFS= read -r n; do
    if [ -z "$n" ]; then continue; fi
    for k in 5h week; do
      e="$(lim_get "$n" "$k")"
      if [ -n "$e" ]; then echo "$n: $k limit, resets in $(human $((e-$(now))))"; any=1; fi
    done
  done < "$NAMES"
  if [ "$any" = 0 ]; then echo "No active limits"; fi
}

cmd_usage() { # estimated 5-hour usage per account, written by the menu bar app
  if [ -f "$ROOT/usage-summary.txt" ]; then cat "$ROOT/usage-summary.txt"; else echo "No usage data yet: open the menu bar app and allow Accessibility"; fi
}

cmd_login() { # launch the menu bar app at login: on|off|status
  local pl="$HOME/Library/LaunchAgents/local.claude-accounts.plist" bin="$HOME/Applications/Claude Accounts.app/Contents/MacOS/ClaudeAccounts"
  case "${1:-status}" in
    on) mkdir -p "$HOME/Library/LaunchAgents"
        cat > "$pl" <<PL2
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict><key>Label</key><string>local.claude-accounts</string>
<key>ProgramArguments</key><array><string>$bin</string></array><key>RunAtLoad</key><true/></dict></plist>
PL2
        echo on ;;
    off) rm -f "$pl"; echo off ;;
    *) if [ -f "$pl" ]; then echo on; else echo off; fi ;;
  esac
}

mk() { # file title command [extra header lines...]
  local f="$1" t="$2" c="$3"; shift 3
  { echo '#!/bin/bash'; echo '# @raycast.schemaVersion 1'; echo "# @raycast.title $t"; echo "# @raycast.mode ${MKMODE:-silent}"
    echo '# @raycast.icon 🟠'; echo '# @raycast.packageName Claude Accounts'
    local h; for h in "$@"; do echo "$h"; done
    echo "exec \"$ROOT/claude-accounts.sh\" $c"; } > "$RDIR/$f"; chmod +x "$RDIR/$f"
}
cmd_raycast() { # regenerate Raycast script commands (claudeacct-*.sh) in the Raycast scripts folder
  mkdir -p "$RDIR"; rm -f "$RDIR"/claudeacct-*.sh
  local i=0 n d="" dd da dk
  while IFS= read -r n; do
    i=$((i+1)); [ -n "$n" ] || continue
    mk "claudeacct-open-$i.sh" "Claude: Open $n" "launch $i"
    mk "claudeacct-quit-$i.sh" "Claude: Quit $n" "quit $i"
    d+="$(printf '{"title":"%s","value":"%s"},' "$n" "$i")"
  done < "$NAMES"
  dd="$(printf '# @raycast.argument1 { "type": "dropdown", "placeholder": "Instance", "data": [%s] }' "${d%,}")"
  da='# @raycast.argument2 { "type": "dropdown", "placeholder": "Action", "data": [{"title":"Open","value":"launch"},{"title":"Switch (quit others)","value":"switch"},{"title":"Quit","value":"quit"},{"title":"Click its menu bar icon","value":"tray"},{"title":"Hide window","value":"hide"},{"title":"Reset login","value":"reset"}] }'
  mk claudeacct-do.sh "Claude: Instance Action" 'do "$1" "$2"' "$dd" "$da"
  mk claudeacct-rename.sh "Claude: Rename Instance" 'rename "$1" "$2"' "$dd" '# @raycast.argument2 { "type": "text", "placeholder": "New name" }'
  mk claudeacct-new.sh "Claude: New Instance" 'new "$1"' '# @raycast.argument1 { "type": "text", "placeholder": "Name" }'
  mk claudeacct-share.sh "Claude: Share File Between Instances" 'share add "$1"' '# @raycast.argument1 { "type": "text", "placeholder": "File name in the Claude data folder" }'
  dk='# @raycast.argument2 { "type": "dropdown", "placeholder": "Limit", "data": [{"title":"5-hour limit hit","value":"5h"},{"title":"Weekly limit hit","value":"week"},{"title":"Clear limits","value":"clear"}] }'
  mk claudeacct-limit.sh "Claude: Mark Usage Limit Hit" 'limit "$1" "$2" "$3"' "$dd" "$dk" '# @raycast.argument3 { "type": "text", "placeholder": "Resets in (5h, 2h30m, 3:40pm)", "optional": true }'
  MKMODE=fullOutput mk claudeacct-usage.sh "Claude: Show Usage Estimates" 'usage'
  MKMODE=fullOutput mk claudeacct-limits.sh "Claude: Show Usage Limits" 'limits'
  mk claudeacct-open-all.sh "Claude: Open All Instances" "openall"
  mk claudeacct-quit-all.sh "Claude: Quit All Instances" "quit all"
  echo "Raycast commands in $RDIR"
}

cmd_menubar() { # compile the menu bar app from ClaudeMenu.swift
  local app="$HOME/Applications/Claude Accounts.app"
  [ -f "$ROOT/ClaudeMenu.swift" ] || { echo "Missing $ROOT/ClaudeMenu.swift" >&2; exit 1; }
  [ -f "$ROOT/UsageMonitor.swift" ] || { echo "Missing $ROOT/UsageMonitor.swift" >&2; exit 1; }
  local tmp; tmp="$(mktemp -d)"; cp "$ROOT/ClaudeMenu.swift" "$tmp/main.swift"; cp "$ROOT/UsageMonitor.swift" "$tmp/"
  swiftc -O -o "$tmp/ClaudeAccounts" "$tmp/main.swift" "$tmp/UsageMonitor.swift" || { echo "Build failed; keeping the old app" >&2; rm -rf "$tmp"; exit 1; }
  pkill -f "Claude Accounts.app/Contents/MacOS" 2>/dev/null || true
  rm -rf "$app"; mkdir -p "$app/Contents/MacOS"; mv "$tmp/ClaudeAccounts" "$app/Contents/MacOS/ClaudeAccounts"; rm -rf "$tmp"
  cat > "$app/Contents/Info.plist" <<'PL'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>ClaudeAccounts</string>
<key>CFBundleIdentifier</key><string>local.claude-accounts</string>
<key>CFBundleName</key><string>Claude Accounts</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>6.0</string>
<key>LSUIElement</key><true/>
</dict></plist>
PL
  codesign --force -s - "$app" >/dev/null 2>&1 || true
  echo "Built $app"
}
cmd_install() { cmd_setup; cmd_menubar; cmd_raycast; rm -rf "$ROOT/raycast"; open "$HOME/Applications/Claude Accounts.app"; }

cmd_pick() {
  local items="" n choice
  while IFS= read -r n; do [ -n "$n" ] && items+="\"$n\", "; done < "$NAMES"
  choice=$(osascript -e "choose from list {${items%, }} with title \"Claude Accounts\"") || exit 0
  [ "$choice" = false ] || cmd_launch "$choice"
}

case "${1:-pick}" in
  install) cmd_install ;;
  setup) cmd_setup ;;
  list) cmd_list ;;
  status) cmd_status "${2:-}" ;;
  launch) cmd_launch "${2:?account number or name}" ;;
  openall) cmd_openall ;;
  switch) cmd_switch "${2:?account number or name}" ;;
  quit) cmd_quit "${2:-all}" ;;
  tray) cmd_tray "${2:-}" ;;
  hide) cmd_hide "${2:-}" ;;
  do) cmd_do "${2:?account}" "${3:?action}" ;;
  new) cmd_new "${2:-}" ;;
  rename) cmd_rename "${2:-}" "${3:-}" ;;
  remove) cmd_remove "${2:-}" ;;
  reset) cmd_reset "${2:-}" ;;
  share) cmd_share "${2:-list}" "${3:-}" ;;
  limit) cmd_limit "${2:-}" "${3:-}" "${4:-}" ;;
  limits) cmd_limits "${2:-}" "${3:-20}" ;;
  usage) cmd_usage ;;
  login) cmd_login "${2:-status}" ;;
  sync) reconcile_all; echo "Synced." ;;
  raycast) cmd_raycast ;;
  menubar) cmd_menubar ;;
  pick) [ -f "$NAMES" ] || cmd_setup >/dev/null; cmd_pick ;;
  *) echo "Usage: $0 {install|setup|list|status|launch|openall|switch|quit|tray|hide|do|new|rename|remove|reset|share|limit|limits|usage|login|sync|raycast|menubar|pick}"; exit 1 ;;
esac
