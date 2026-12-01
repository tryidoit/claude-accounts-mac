# claude-accounts-mac

Run several **Claude Desktop** accounts side by side on macOS without logging out and in. A tiny bash script plus a native menu bar app, with optional [Raycast](https://raycast.com) commands.

> Unofficial community tool. Not affiliated with or endorsed by Anthropic.

## How it works

- Each account gets its own Claude Desktop data folder (`--user-data-dir`), so each keeps its own login.
- Chosen files (by default `claude_desktop_config.json`) are symlinked from one shared folder, so every account uses the same MCP config.
- No dependencies beyond macOS, bash, and the Xcode Command Line Tools (to compile the menu bar app).

Everything lives in `~/ClaudeAccounts/`:

```
accounts.txt   one account name per line
profiles/      one data folder per account (the logins)
shared/        files shared by all accounts
shared.txt     extra shared file names (optional)
```

## Install

```bash
git clone https://github.com/tryidoit/claude-accounts-mac.git
cd claude-accounts-mac
./install.sh
```

This copies the scripts to `~/ClaudeAccounts`, builds `~/Applications/Claude Accounts.app` (menu bar only), generates Raycast commands in `~/Raycastscripts` and opens the app. Then open each account from the menu and log in once. Log into each profile separately and never copy a session between profiles: a shared session means logging out of one logs out of both.

Raycast: add `~/Raycastscripts` under Settings, Extensions, Script Commands, Add Directory (skip if it is already registered). Override the folder with `CLAUDE_RAYCAST_DIR`.

## Menu bar

Each account is a row (a checkmark means running) with a submenu:

- running info: memory use and uptime
- Focus or Open, and Switch here (quit the others)
- Click its menu bar icon, Hide window, Quit
- Rename, Reset login, Remove (the profile goes to the Trash)

Also: Open all, Quit all, New instance, Edit shared config, Share another file, Launch at login.

## CLI

```
claude-accounts.sh install            set up, build the app, generate Raycast commands
claude-accounts.sh list | status      show accounts and what is running
claude-accounts.sh launch <n|name>    open or focus one account (others keep running)
claude-accounts.sh switch <n|name>    open one account and quit the others
claude-accounts.sh quit [n|name|all|default]
claude-accounts.sh openall
claude-accounts.sh new <name>         add and open a new account slot
claude-accounts.sh rename <n|name> <new name>
claude-accounts.sh remove <n|name>    quit and move the profile to the Trash
claude-accounts.sh reset <n|name>     wipe that account's login, keep shared links
claude-accounts.sh tray <n|name>      click that instance's own menu bar icon
claude-accounts.sh hide <n|name>      hide that instance's windows
claude-accounts.sh share add <file>   share another small config file between accounts
claude-accounts.sh login on|off       launch the menu bar app at login
claude-accounts.sh raycast | menubar  regenerate Raycast commands | rebuild the app
```

## Raycast commands

Open and Quit for each account, plus Instance Action (pick an instance and an action), Rename Instance, New Instance, Share File Between Instances, Open All and Quit All. They regenerate whenever you rename, add or remove an instance.

## Usage limits

Claude does not expose usage numbers to other apps, so this tracks limits you mark yourself. When you hit a limit, mark it (instance submenu, or the CLI) and say when it resets (`5h`, `2h30m`, `90m`, `3d`, `3:40pm`). The menu bar shows how many accounts are limited (or the soonest reset when all of them are), each row shows its countdown, and you get a notification when it resets. Hits and resets are logged to `~/ClaudeAccounts/limits.log` (menu: Usage limit history).

```
claude-accounts.sh limit <n|name> <5h|week|clear> [reset]
claude-accounts.sh limits [history [N]]
```

Raycast: Mark Usage Limit Hit, Show Usage Limits.

The 5-hour and weekly percentages are not read. They only exist on Anthropic's servers and are shown in Claude's own Settings, Usage page on plans that have it; the free plan has no such meter. Reading them from another app would mean calling private endpoints with your login cookies, which this project does not do.

## Usage monitor (estimates)

While the menu bar app is open it reads the on-screen text of each running Claude window through the macOS Accessibility API (allow it in System Settings, Privacy and Security, Accessibility). It does not read cookies or call any Claude endpoints, and it stores no message text, only counts and lengths.

- Limit pop-ups (for example "5-hour limit reached" or a weekly limit message) are detected and the limit timer is set for you, using the reset time in the pop-up when there is one.
- New messages and replies are counted by length (about 3.6 characters per token), including the earlier conversation that is re-sent with each message, plus the "Thought for N seconds" time. Each account gets an estimate for its current 5-hour window, shown in the menu bar and in each row.
- There is no official token budget for the free plan, so the estimate is compared with a budget learned from your own limit hits (median of the last five). Until the first hit it falls back to the unofficial figure of about 15 to 40 messages per window and the percentage is shown with a question mark.

These are rough estimates: tool use, attachments, model differences and prompt caching are not modelled. The pop-up wording can change, so candidate texts are logged to `~/ClaudeAccounts/usage-debug.log` to adjust the patterns. Optional `~/ClaudeAccounts/usage.conf` keys: `charsPerToken`, `overheadTokens`, `thinkTokensPerSec`, `seedMessages`. `claude-accounts.sh usage` prints the current estimates.

## Limitations

- Claude Desktop's own menu bar icon does not expose a menu to other apps, so it cannot be copied into this menu. The tray action clicks it for you (needs Accessibility permission). The original icons cannot be hidden by this tool; Command-drag them off the menu bar.
- Quitting sends SIGTERM to the instance's main process.
- A `claude://` login redirect can open the default profile instead of the new one; use the email code login if that happens.
- Only share small config files. Never share cookies or databases.
- Tested on macOS 15 (Intel) with Claude Desktop. Needs the process to match the pattern `MacOS/Claude --user-data-dir=...`.

## Uninstall

```bash
~/ClaudeAccounts/claude-accounts.sh login off
rm -rf ~/ClaudeAccounts ~/Applications/'Claude Accounts.app' ~/Raycastscripts/claudeacct-*.sh
```

## License

MIT
