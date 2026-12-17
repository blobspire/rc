---
name: other-computers
description: Start, list, stop, and reconnect Claude Code Remote Control sessions on the user's other computers with the `rc` shell command. Use when the user wants to run or kick off a task or agent on another machine they name ("start an agent on my desktop to...", "run this on <computer>"), open a session there, see what's running on their other computers, or hand a long job to another machine; when sessions there went offline in the Claude app or lost Remote Control because the computer's Claude login changed; to set rc up for a new computer; or when rc reports a problem.
user-invocable: false
---

<!-- user-invocable: false keeps this skill out of the / menu, so Claude Code's own /rc
     (Remote Control) keeps working. Claude still uses the skill when it's relevant. -->


# rc: sessions on the user's other computers

`rc` starts `claude --remote-control <name>` inside tmux on another computer over SSH. The
session keeps running after SSH disconnects, and the user drives it from claude.ai, the Claude
app, or a terminal through its control URL.

## Commands

```bash
rc <computer> [name] -p "<task>"   # start in the background with a first prompt; prints the control URL
rc <computer> <project> [name] -p "<task>"   # same, started in that project's folder (see below)
rc <computer> -d <name>            # start in the background with no prompt
rc <computer>                      # list sessions there, with control URLs
rc <computer> -s <name>            # show the end of a session's screen: what Claude last said
rc <computer> -k <name>            # stop a session (only ones you started, or when the user asks)
rc <computer> -r <name>... [-p "<msg>"]  # reconnect sessions' Remote Control; -p then sends each a message
rc ls                              # sessions on every computer the user has set up
rc doctor <computer>               # end-to-end check that explains how to fix problems
```

Add `--codex` to any start command to run Codex instead of Claude Code, when the user asks for
Codex (`rc devbox -p "<task>" --codex`; `rc doctor devbox --codex` checks Codex). A Codex
session has no control URL: rc prints the name the computer has in the Codex app, and the
session is in the app's list there. Give the user that line. If rc says Codex remote control is
off and turning it on would restart Codex's background server, don't run that command yourself;
tell the user, because the restart cuts off Codex sessions running there. `--no-remote` (or
`CODEX_REMOTE='off'` in the computer's settings) runs Codex without remote control, for an account
that doesn't allow it: the Codex app can't see the session, so give the user the attach command
rc prints instead.

When the computer's Claude login changes, every Claude Code session there loses Remote Control
(the list shows `(Remote Control off)`) but keeps running. `rc <computer> -r <name>` reconnects
one under its own name and prints its new control URL; give the user that URL. Reconnect only the
sessions the user names; `-r a b c` takes several. The `-p` message is typed as keys: one line, and a leading `/` or `!`
runs a command. rc won't type over text left in a session's input box, into an open menu, or into
a pane in copy mode or with synchronized panes: it exits 2 and says so. Tell the user; don't clear the text or
close the menu yourself. Text that `rc -s` shows in an input box is often Claude Code's dimmed
suggestion, which rc types over: don't ask the user about it; run `-r` and see.

After a login change, a session's first message can make Claude Code ask which account to continue
with ("This session belongs to another account"). rc answers it: the session goes on under the
account now signed in, which shares its history with that account, and Claude Code doesn't ask again
for that pair of accounts. That is why you reconnect only the sessions the user names. A plain `-r`
with no `-p` can't see the question coming, so prefer `-p`. If rc can't answer, it exits 2 with "NOT
reconnected": tell the user to attach (`rc <computer> <name>`), move to a choice other than Exit, and
then run `-r` again. Warn them that both Enter (Exit is highlighted) and Esc exit Claude Code there,
which stops the session and its background jobs.

To switch a computer's Claude login, give the user `rc <computer> --login` to run in their own
terminal (never sign in for them; `--email <address>` fills in the sign-in page). It first turns
Remote Control off in every session that has it, so the old account archives their pages instead of
keeping offline duplicates. It shows the account before and after, stops when the browser signed in with the same account (switch accounts
in the browser or use a private window, then run it again), and lets them tick the sessions to
reconnect. `rc <computer> -r` with no name shows the same checkboxes for sessions already off;
both need a terminal, so off one, list the sessions and ask which to reconnect.

If `rc --version` doesn't print an rc version (rc was just installed, or another program is
called `rc`), use `~/.local/bin/rc` instead.

Sessions start in the computer's configured folder (its `DIR`). If the first word after the
computer names a folder inside `DIR` on that computer, the session starts in that folder instead
and the remaining words are the session name: with `DIR='~/code'`,
`rc devbox api fix tests -p "..."` starts session `fix-tests` in `~/code/api`.
A project word alone names the session after the project, unless `-p` is given (then the name
comes from the task). The project isn't part of the name, so stop or show it with
`rc devbox -k fix-tests`. Pass `-C <folder>` for a folder that isn't directly inside `DIR`;
`-C` turns the project lookup off. `-p -` reads the prompt from stdin, which is easiest for long
prompts:

```bash
rc devbox fix-flaky-tests -C '~/code/api' -p - <<'EOF'
...the full task...
EOF
```

Exit codes: 0 means it worked. 1 means it failed and the message says why. 2 means the session
started but needs the user, for example to answer Claude Code's trust question; tell them the
exact command rc printed.

## Starting a task well

- The other session sees none of this conversation. Write the prompt as a complete brief: the
  project folder on that computer, the goal, constraints, and what "done" means. For a task
  whose results you'll need later, also say where to write them (a file path on that computer).
- With `-C`, use a folder that exists on that computer, and keep a leading `~` inside quotes so
  it means that computer's home.
- Give the user the control URL from rc's output; that's how they watch and steer the session.
- Names are short and unique. Without one, rc makes one from the task. If a session with that
  name already exists, rc does NOT send the prompt and exits 1; pick another name.
- Sessions start in auto mode, rc's default. The user can change it with `CLAUDE_ARGS` in that
  computer's rc settings.
- You usually can't message the remote session from here. To see what it said, run
  `rc <computer> -s <name>`; for longer results, read the file you asked it to write
  (`ssh <computer> cat <path>`).

## Rules

- Never attach (`rc <computer> <name>` with no `-d` or `-p`): attaching needs a terminal. rc
  notices when there's no terminal and starts the session in the background instead.
- Don't stop, reuse, or type into sessions you didn't start unless the user asks. `rc <computer>`
  lists the user's own sessions too.
- Don't answer Claude Code's "trust this folder" question or log in for the user. Tell them the
  command to run (rc prints it), and wait.
- A computer's network hook can switch the user's VPN (for example, turn Tailscale on or off).
  If rc's output shows a hook ran, mention it.

## Setup and problems

If rc isn't installed, a computer is new, or `rc doctor <computer>` reports a problem, follow
`SETUP.md` in the rc repo. `rc --version` prints where the repo is installed.
