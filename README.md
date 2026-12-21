# rc

[![test](https://github.com/blobspire/rc/actions/workflows/test.yml/badge.svg)](https://github.com/blobspire/rc/actions/workflows/test.yml)

Start Claude Code sessions on your other computers with one command, then drive them from
claude.ai, the Claude app on your phone, or your terminal.

```console
$ rc devbox fix-tests -C '~/code/api' -p "Run the test suite and fix whatever fails"
Started 'fix-tests' on devbox in /home/you/code/api
Control URL: https://claude.ai/code/session_01AbC...
Attach: rc devbox fix-tests
```

[Remote Control](https://code.claude.com/docs/en/remote-control) is Claude Code's way to drive a
running session from claude.ai or the Claude app. `rc` connects to the computer over SSH and starts
`claude --remote-control` inside tmux there. The session keeps running when you close your laptop, and it shows up in your session list on
claude.ai and in the Claude app, so you can check on it and steer it from anywhere.

- **One command from a cold laptop.** If the computer is only reachable over a VPN or tunnel,
  `rc` brings that up first, and only when it's needed.
- **Attach or don't.** `rc devbox work` drops you into the session. Add `-p "<task>"` to hand
  it a task and walk away.
- **Name the project, not the path.** With your repos in one folder, `rc devbox api fix-tests`
  starts session `fix-tests` in `~/code/api`.
- **Agents can use it too.** The included Claude Code skill lets Claude start sessions on your
  other computers: "start an agent on devbox to profile the import job".
- **Claude Code or Codex.** Add `--codex` to run Codex instead, and drive it from the Codex app.
- **Permissions stay on.** Sessions start in Claude Code's auto mode, where a classifier blocks
  risky actions. rc never skips permissions unless you set that flag yourself
  (see [Auto mode](#auto-mode)).
- **Catches the usual snags.** It prints the control URL, and it tells you when a session is
  stuck on Claude Code's "trust this folder" question, isn't logged in, or can't use Remote
  Control. `rc doctor` checks a computer end to end.

rc is an independent project, not affiliated with Anthropic or OpenAI.

## Set it up

Paste this into Claude Code on your laptop:

> Set up rc for my computer `<name>` by following https://github.com/blobspire/rc/blob/main/SETUP.md

The agent installs `rc`, checks SSH, tmux, and Claude Code on that computer, and tells you
exactly what to do for anything that needs you, like logging in.

Or do it by hand:

```bash
git clone https://github.com/blobspire/rc ~/.local/share/rc
~/.local/share/rc/install.sh
rc doctor <computer>
```

If the installer says `~/.local/bin` isn't on your PATH, add the line it prints to your shell
profile and open a new terminal (or run `~/.local/bin/rc` until you do). To update later:
`git -C ~/.local/share/rc pull`.

### Requirements

- **This computer:** macOS or Linux with `bash` and `ssh`.
- **Each other computer:** macOS or Linux that `ssh <computer>` reaches without a password
  prompt (key-based login), with `tmux` and [Claude Code](https://code.claude.com/docs/en/setup)
  2.1.126 or later installed.
- **Claude login on each computer:** a claude.ai account on Pro, Max, Team, or Enterprise.
  Remote Control doesn't work with API keys, Bedrock, Vertex, or Foundry. On Team and Enterprise,
  an Owner has to turn Remote Control on in the
  [Claude Code admin settings](https://claude.ai/admin-settings/claude-code).

## Use it

| Command | What it does |
| --- | --- |
| `rc devbox work` | Start session `work` on devbox (or reattach to it) and attach |
| `rc devbox -d work` | Start it in the background and print its control URL |
| `rc devbox -p "<task>"` | Start a session with a first prompt; it's named after the task |
| `rc devbox work -p "<task>" -C '~/code/api'` | Same, with a name and a starting folder |
| `rc devbox api fix tests` | Start session `fix-tests` in the project folder `api` inside `DIR` (see below) |
| `rc devbox work --codex` | Start a Codex session instead of Claude Code (see [Codex](#codex)) |
| `rc devbox` | List sessions on devbox, with their control URLs |
| `rc devbox -s work` | Show the end of `work`'s screen, to see what Claude last said |
| `rc devbox -k work` | Stop session `work` |
| `rc devbox -r work -p "test"` | Reconnect `work`'s Remote Control, then send it a message (see below) |
| `rc devbox -r` | Tick the sessions to reconnect in a list (several names work too: `-r work api`) |
| `rc devbox --login` | Sign Claude Code on devbox in to another account, then tick the sessions to reconnect |
| `rc ls` | List sessions on every computer you've used |
| `rc doctor devbox` | Check devbox end to end and explain how to fix problems (`--codex` checks Codex) |

`-p -` reads the prompt from stdin. Inside an attached session, detach with `Ctrl-b d`; the
session keeps running. When `claude` exits, the tmux session stays open so you can read what it
printed; press Enter for a shell on that computer, or `Ctrl-D` to close the session.

What you copy in an attached session lands on your own clipboard, in any terminal. tmux, and Codex
through tmux (mouse selection, `/copy`), hand copies to the terminal as a clipboard escape (OSC 52)
that some terminals ignore, macOS Terminal among them. So rc passes each copy to your clipboard
itself: `pbcopy` on a Mac, `wl-copy`, `xclip` or `xsel` on Linux. This needs python3. When rc
itself runs over SSH, the copy goes to your terminal instead.

### Reconnecting after a login change

When the Claude login on a computer changes (`/login` to another account or organization), every
Claude Code session running there drops its Remote Control link, and the session's page in the
Claude app goes offline. The sessions keep running, background jobs included. `rc devbox` marks
them `(Remote Control off)`, and `rc devbox -r work` brings one back under the new login, with the
session's own name (the one set with `/rename`, else the one it started with). Its control URL is
new. `-p "<message>"` then sends it a one-line message, which also puts it back at the top of
the app's list. The message is typed as if you typed it, so one starting with `/` runs that
command and one starting with `!` runs a shell command; tabs and other control characters are
refused. `rc devbox -r` with no name lists the sessions whose Remote Control is off with
checkboxes (up/down, space to tick, `a` for all, Enter to go), and `rc devbox -r work api`
reconnects several.

`rc devbox --login` does the whole switch, for people with separate work and personal accounts.
Each account's own limits and terms still apply. rc never sees your password, code or token: the
sign-in is Claude Code's own. Reconnecting a session makes its conversation available to the new
account, so untick the ones that should stay with the old one. It says which claude.ai account Claude Code on devbox
uses and runs Claude Code's sign-in there: open the link it prints, sign in, and paste the code
back. Your browser signs in with the claude.ai account it is already using, so switch accounts
there first or open the link in a private window; `--email <address>` fills in the sign-in page.
If the account didn't change, rc says so and stops. Otherwise it lists the
Claude Code sessions running there with checkboxes, the ones that had Remote Control ticked.
Enter waits for Claude Code to drop their old links, reconnects each, and sends it a one-line
note naming the new account, since what belongs to the old one (Claude Docs, artifacts, claude.ai
connectors) may need sharing or signing in again; `-p "<message>"` sends yours instead.

Each account has its own page for a session, and a session that comes back to an account gets a
new one. So before the sign-in, rc turns Remote Control off in the sessions that have it, which
archives their pages; otherwise every switch would leave an offline page with the same name. If the
sign-in fails or the account is the same, rc turns Remote Control back on, with new links. It skips
a session with text in its input box or an open menu and says so: archive that page in the Claude
app while you're signed in to its account. You can find archived pages, and unarchive them, in the
[archived list](https://claude.ai/code/sessions?surface=archived).

On its first message after a login change, Claude Code 2.1.339 or later can ask which account to
continue the conversation with ("This session belongs to another account"), and Remote Control
goes off again until it's answered. Picking a session to reconnect already says which, so rc
answers for you: it chooses "Continue, and don't ask again", confirms, and turns Remote Control on
again. That shares the conversation's history, including files Claude read in it, with the new
account, and Claude Code stops asking for that pair of accounts. rc watches for the question for
about 5 seconds after sending a message. If it can't answer (say, the choice isn't offered), it
leaves the question open, says the session is not reconnected, and exits 2. **Enter and Esc both
exit Claude Code there**, which stops the session and its background jobs, so attach
(`rc devbox work`), move to another choice, then run `rc devbox -r work` again. A plain `-r` sends
no message, so it can't see the question coming: the session shows as reconnected, and the question
opens on your first message. A session that is busy when rc sends the message may also ask only
later. If the question is already open, any `-r` answers it.

From Claude Code 2.1.347 on, a session's page is named after the session, so if you never named it
with `/rename`, rc does that first, with the name it started with.

rc types into the session for you, so it checks the input box first and presses Enter only once
the box shows exactly what it typed. It won't type over text you left there (Claude Code's dimmed
suggestion doesn't count), while a menu or question is open, while the pane is scrolled back in
tmux's copy mode, or while synchronize-panes would send the keys to other panes too: it exits 2
and says why. If the box shows something else after typing, rc
doesn't press Enter; it deletes what it typed only when it can tell the text is its own. rc
finds sessions through Claude Code's own records of them (`~/.claude/sessions`), trusting a record
only when tmux agrees that its claude runs in that pane. This needs python3 on that computer.

`-r`, `--login` and the list read Claude Code's session records and screen, which aren't a public
interface. A Claude Code update can break them until rc catches up; starting, attaching to and
stopping sessions don't depend on them.

### Projects

Point `DIR` at the folder that holds your repos, and name a project as the first word. If that
word is a folder inside `DIR` on that computer, the session starts there and the remaining words
are its name. With `DIR='~/code'`:

- `rc devbox api fix tests` starts session `fix-tests` in `~/code/api`.
- `rc devbox api` starts (or reattaches to) session `api` in `~/code/api`.
- `rc devbox api -p "<task>"` starts a session named after the task in `~/code/api`.

When the first word isn't a folder there, every word is part of the name. The project isn't part
of the session name, so `rc devbox -k fix-tests` stops it. `-C` turns the lookup off. Claude
Code asks the trust question once per git repository, even inside a trusted `DIR` (verified with
Claude Code 2.1.347), so a session in a repo it hasn't seen yet waits for that answer once.

### Codex

`--codex` works with every way of starting a session: `rc devbox work --codex`,
`rc devbox api -p "<task>" --codex`, and so on. `--claude` is the default; set `AGENT='codex'` in a
computer's settings to make Codex its default, and `--claude` still picks Claude Code for one run.
Listing, `-s`, `-k`, attaching, and projects work the same for both.

Codex's remote control works per computer, not per session: `codex remote-control start` makes
the computer show up in the Codex app (or ChatGPT's Codex tab), and its Codex sessions appear in
the app's list there. So instead of a control URL, rc prints the name the computer has in the app.
rc starts each Codex session on that background server (`codex --remote unix://`): a plain `codex`
runs a server of its own, and the app doesn't see sessions there.
Pair each computer with the app once (in the Codex app, Settings > Connections;
`ssh devbox '~/.local/bin/codex remote-control pair'` prints a manual pairing code; rc prints the
command with the path Codex has on that computer).

rc turns Codex remote control on with the first Codex session. One exception: if Codex's
background server is already running on that computer with remote control off, turning it on
restarts the server and cuts off the Codex sessions on it, so rc stops and asks you to run
`codex remote-control start` there yourself when that's OK (rc prints the exact command).

Codex sessions start with `--approve-for-me`, Codex's automatic approval review (rc's version of
auto mode); change it with `CODEX_ARGS`. They also skip Codex's update question at startup, which
would otherwise stall a session nobody is watching. Requirements: Codex with `remote-control`
(`codex update` if `rc doctor devbox --codex` says it's missing), signed in with ChatGPT
(run `codex` there once in a terminal).

A command run over ssh often doesn't find Codex or Claude Code (`ssh devbox codex`: "command not
found"), because it doesn't get `~/.local/bin` or npm's folder on its PATH. Use the full path, in
single quotes so `~` means that computer's home: `ssh -t devbox '~/.local/bin/codex login --device-auth'`.
The commands rc prints already do this.

**Without remote control.** `--no-remote` (or `CODEX_REMOTE='off'` in a computer's settings) runs
Codex in tmux without turning remote control on: the Codex app can't see the session, but it keeps
running when you disconnect, and `rc devbox <name>` attaches to it. Use it when your ChatGPT
account doesn't allow remote control. These sessions also stay off Codex's background server, so
restarting or updating that server doesn't cut them off. `--remote` overrides the setting for one run.

## Settings

Everything is optional. `rc <computer>` works for any name in your `~/.ssh/config`. A computer
you've used gets a settings file at `~/.config/rc/computers/<computer>` with every option
commented out:

```bash
SSH_HOST='devbox.example.com'      # what to pass to ssh, if different from the name you type
DIR='~/code'                       # folder sessions start in; its subfolders are projects (quote ~)
NET="$RC_HOME/examples/network/tailscale-up.sh"   # runs only when the computer can't be reached
AGENT='claude'                     # claude or codex: which one sessions run (--codex/--claude override)
CLAUDE_ARGS='--permission-mode auto'               # flags for claude
CODEX_ARGS='--approve-for-me'                      # flags for codex
CODEX_REMOTE='on'                  # off: Codex runs without remote control (see Codex above)
```

The same keys in `~/.config/rc/config` apply to every computer. For one run, `RC_DIR` sets the
folder and `RC_ARGS` adds flags for whichever agent runs, for example `RC_ARGS="--model opus --effort high" rc devbox work`.

Without a `DIR`, sessions start in `~/rc` on that computer, which rc creates. Pick the folder
that holds your projects if you have one. Claude Code asks once per folder whether you trust it, and never
remembers that answer for your home folder, so rc doesn't start sessions there.

### Auto mode

Sessions start with `--permission-mode auto`, so Claude works through a task without stopping
for routine permission prompts while a classifier blocks risky actions. If auto mode isn't
available for your plan, model, or organization, Claude Code starts the session in normal mode
instead. To change it for a computer, set `CLAUDE_ARGS='--permission-mode default'` in its
settings, or put that in `~/.config/rc/config` for all of them.

Anyone who can use your Claude account can drive these sessions from claude.ai, with that
computer's access. Keep your account secured, and consider
[Trusted Devices](https://code.claude.com/docs/en/remote-control#trusted-devices).

On a computer you share, other people can see a session's first prompt in the process list (`ps`)
while it runs. Keep secrets out of prompts.

## Networks

Most computers need nothing here. If a computer is only reachable over a VPN or tunnel, give it a
network hook: a command that brings the network up. rc tries SSH first and runs the hook only if
SSH fails, so two computers on different networks don't fight each other. After the hook, rc
tries SSH again.

Two examples come with rc:

- [`examples/network/tailscale-up.sh`](examples/network/tailscale-up.sh) starts Tailscale and
  keeps your Tailscale settings.
- [`examples/network/cloudflare-warp.sh`](examples/network/cloudflare-warp.sh) connects
  Cloudflare WARP (for example, Zero Trust) and waits for it.

Point `NET` at one of them, or at your own script. A hook should exit 0 once the network is up,
and be safe to run when it's already up.

## Using it from Claude Code

`install.sh` also installs a Claude Code skill, `other-computers`. It doesn't add a slash
command, so Claude Code's own `/rc` (its shortcut for `/remote-control`) keeps working. Claude
uses the skill when you ask for things like:

- "Start an agent on devbox to run the benchmarks in ~/code/engine and write a summary to bench.md"
- "What's running on my other computers?"

Claude writes the task as a complete brief, starts it with `rc <computer> -p`, and gives you the
control URL. It won't stop or type into sessions it didn't start unless you ask.

## Troubleshooting

Start with `rc doctor <computer>`. It checks SSH, tmux, Claude Code, the start folder, and
settings that turn Remote Control off, then starts and stops a test session.

- **"waiting for you to trust" the folder.** Run the attach command rc printed in a terminal,
  choose "Yes, I trust this folder" (in a git repository, "…and its repository"), and detach with
  `Ctrl-b d`. Claude Code remembers the answer for that folder, or for the whole repository.
- **"needs first-time setup".** Run the command rc prints (Claude Code on that computer, over
  `ssh -t`) once in a terminal, pick a theme, and log in.
- **"Remote Control isn't available".** rc shows the session's screen. Match the message to the
  [Remote Control troubleshooting guide](https://code.claude.com/docs/en/remote-control#troubleshooting).
- **"Codex remote control ... isn't connecting".** rc shows the reason from Codex's log. "Contact
  your ChatGPT workspace administrator" means the ChatGPT workspace Codex is signed into doesn't
  allow remote control: ask its admin, or sign Codex into a workspace that does (`codex logout`,
  then sign in again with the command rc prints). "Multi-factor authentication required" means Codex signed in
  without MFA (an emailed code doesn't count): turn on MFA for your ChatGPT account, then sign in
  again with the command rc prints (`codex login --device-auth` on that computer). Until then, `--no-remote` runs Codex there without remote
  control. Codex's background server keeps retrying the refused connection every few seconds;
  `codex remote-control stop` there stops it (and any Codex sessions running on it).
- **Sessions on a Mac go offline.** The Mac is probably asleep; `rc doctor` warns about this.
- **`rc` runs something else.** Another program called `rc` is earlier on your PATH;
  `install.sh` warns about this.

## How it works

`rc devbox work` runs one short script over SSH. On devbox it writes `~/.rc-sessions/work.sh`,
which runs `claude --remote-control work` in the start folder, and starts it in a tmux session
named `work`. Then it reads the session's screen until the control URL appears. With python3 on
that computer, the list takes each Claude Code session's current link from Claude Code's records
instead, so a link that has gone stale doesn't show. Session names
match exactly, so `rc devbox -k lab` never stops `lab-2`. Nothing runs on the other computer
between commands except your sessions.

## Uninstall

```bash
~/.local/share/rc/install.sh --uninstall
rm -rf ~/.local/share/rc ~/.config/rc
```

On each other computer, stop its sessions (`rc <computer> -k <name>`) before you uninstall, then
delete `~/.rc-sessions` there. `~/rc` is the default start folder; delete it only if you don't need
what your sessions left in it.

## License

MIT
