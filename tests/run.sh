#!/usr/bin/env bash
# End-to-end tests for rc. A fake ssh runs the "remote" side on this machine (separate HOME and
# tmux server) and a fake claude stands in for Claude Code, so nothing real is touched.
# Needs bash and tmux. RC_TEST_BASH picks the bash that runs rc (CI uses macOS /bin/bash 3.2).
set -u
ROOT=$(cd "$(dirname "$0")/.." && pwd)
command -v tmux >/dev/null || { echo "tmux is required to run the tests"; exit 1; }
RUN_BASH=${RC_TEST_BASH:-bash}

# The real path: on macOS, TMPDIR ends in / and sits behind the /var -> /private/var symlink,
# so the folders the fake claude records wouldn't match the paths these tests compare against.
T=$(cd -P "$(mktemp -d "${TMPDIR:-/tmp}/rc-test.XXXXXX")" && pwd)
export RC_TEST_REMOTE_HOME=$T/remote RC_TEST_TMUX=$T/tmux RC_TEST_DOWN=$T/down RC_TEST_LOG=$T/ssh.log
mkdir -p "$RC_TEST_REMOTE_HOME/.local/bin" "$RC_TEST_TMUX" "$RC_TEST_DOWN" "$T/bin" "$T/home"
cp "$ROOT/tests/fake-ssh" "$T/bin/ssh"
cp "$ROOT/tests/fake-claude" "$RC_TEST_REMOTE_HOME/.local/bin/claude"
cp "$ROOT/tests/fake-codex" "$RC_TEST_REMOTE_HOME/.local/bin/codex"
chmod +x "$T/bin/ssh" "$RC_TEST_REMOTE_HOME/.local/bin/claude" "$RC_TEST_REMOTE_HOME/.local/bin/codex"
export PATH="$T/bin:$PATH" HOME=$T/home RC_CONFIG_DIR=$T/config RC_WAIT=8
unset RC_DIR RC_ARGS XDG_CONFIG_HOME TMUX CODEX_HOME SSH_CONNECTION
cleanup() { TMUX_TMPDIR=$RC_TEST_TMUX tmux kill-server >/dev/null 2>&1; rm -rf "$T"; }
trap cleanup EXIT

passed=0 failed=0
OUT="" CODE=0
run() { OUT=$("$RUN_BASH" "$ROOT/rc" "$@" </dev/null 2>&1); CODE=$?; }
check() { # check <description> <command...>
  local what=$1; shift
  if "$@"; then passed=$((passed + 1)); else
    failed=$((failed + 1))
    printf 'FAIL: %s\n  exit %s, output:\n%s\n' "$what" "$CODE" "$(printf '%s\n' "$OUT" | sed 's/^/    /')"
  fi
}
has()  { case $OUT in *"$1"*) return 0 ;; esac; return 1; }
lacks() { ! has "$1"; }
code() { [ "$CODE" = "$1" ]; }
alive() { TMUX_TMPDIR=$RC_TEST_TMUX tmux has-session -t "=$1" 2>/dev/null; }
# The arguments the fake claude received for a session, compared byte for byte.
args_are() { local f=$RC_TEST_REMOTE_HOME/args-$1; shift; cmp -s "$f" <(for a in "$@"; do printf '%s\0' "$a"; done); }
R=$RC_TEST_REMOTE_HOME

# --- basics -------------------------------------------------------------------------------
run;                    check "no arguments prints usage" code 0
                        check "usage mentions -p" has "-p \"<task>\""
run --version;          check "--version" has "rc 0.1.0"
run box -x;             check "unknown option is an error" code 1
run 'bad name';         check "invalid computer name is an error" has "doesn't look like a computer name"

# --- doctor: a failed check doesn't leave its start folder behind --------------------------
echo "$R/rc" > "$R/untrusted-dirs"
run doctor box;         check "doctor reports the trust question" has "asking whether to trust"
                        check "...and exits 1" code 1
                        check "...and its fix starts in the start folder, not a project" has "setup -C '~/rc'"
                        check "...and removes the folder it created" test ! -d "$R/rc"
rm -f "$R/untrusted-dirs"

# --- start, reattach, list, stop ----------------------------------------------------------
run box;                check "list on a new computer" has "(no sessions)"
                        check "computer is remembered" test -f "$T/config/computers/box"
run box -d alpha;       check "start detached" code 0
                        check "start prints the control URL" has "https://claude.ai/code/session_TEST_alpha"
                        check "start prints how to attach" has "Attach: rc box alpha"
                        check "default folder ~/rc is created and used" test "$(cat "$R/cwd-alpha")" = "$R/rc"
                        check "auto mode is on by default" args_are alpha --remote-control alpha --name alpha --permission-mode auto
run box -d alpha;       check "starting it again reattaches" has "'alpha' is already running"
                        check "reattach still shows the URL" has "session_TEST_alpha"
run box;                check "list shows the session and URL" has "session_TEST_alpha"
run box -k alp;         check "stop needs the exact name" code 1
                        check "a prefix doesn't stop alpha" alive alpha
run box -k alpha;       check "stop" has "Stopped 'alpha'"
                        check "session is gone" eval '! alive alpha'
run box -d check email; check "multi-word names become one" has "Started 'check-email'"

# --- prompts ------------------------------------------------------------------------------
P=$'-starts with a dash, "double" and \'single\' quotes, $HOME, `backticks`, \\ and\na second line'
run box -d tricky -p "$P"
check "prompt with quotes, \$, backticks, newline arrives intact" \
  args_are tricky --remote-control tricky --name tricky --permission-mode auto -- "$P"
run box -s tricky;      check "-s shows the end of a session's screen" has "session_TEST_tricky"
run box -s nope;        check "-s on a missing session exits 1" code 1
run box -p "Fix the flaky login tests, then open a PR"
check "a name is made from the prompt" has "Started 'fix-the-flaky-login-tests'"
run box -p "Fix the flaky login tests again"
check "made-up names don't collide" has "Started 'fix-the-flaky-login-tests-2'"
OUT=$(printf 'task from stdin\n' | "$RUN_BASH" "$ROOT/rc" box piped -p - 2>&1); CODE=$?
# shellcheck disable=SC2016  # eval expands it
check "other users can't read the prompts" eval 'ls -ld "$R/.rc-sessions" | grep -q "^drwx------"'
check "-p - reads the prompt from stdin" args_are piped --remote-control piped --name piped --permission-mode auto -- "task from stdin"
run box tricky -p "another task"
check "a prompt for an existing name isn't sent" has "NOT sent"
check "...and exits 1" code 1
run box -d planner -p "plan it"
RC_ARGS="--permission-mode plan --effort high" run box -d planner2
check "RC_ARGS replaces the default permission mode" \
  args_are planner2 --remote-control planner2 --name planner2 --permission-mode plan --effort high
RC_ARGS="--name mine" run box -d planner3
check "a --name in RC_ARGS is kept" args_are planner3 --remote-control planner3 --permission-mode auto --name mine
touch "$R/no-name-flag"; run box -d planner4; rm -f "$R/no-name-flag"
check "a Claude Code without --name starts without it" args_are planner4 --remote-control planner4 --permission-mode auto

# --- things that need a person ------------------------------------------------------------
run box -d needs-trust; check "trust question is detected" has "waiting for you to trust"
                        check "...and exits 2" code 2
run box -d fresh-install; check "first-time setup is detected" has "needs first-time setup"
run box -d crash-now;   check "claude exiting is reported" has "claude exited right after starting"
                        check "...with its screen" has "something went wrong"
run box;                check "the list marks a session whose agent exited" has "crash-now                    (exited; its last screen: rc -s)"
run box -d silent-one;  check "no URL is reported after the wait" has "No control URL after"
                        check "...and exits 2" code 2
run box;                check "the list explains a missing URL" has "(no control URL on screen)"

# --- folders ------------------------------------------------------------------------------
mkdir -p "$R/my project"
# shellcheck disable=SC2088  # rc expands ~ on the other computer; that's what's under test
run box -d spacey -C '~/my project'
check "-C with a space and ~" test "$(cat "$R/cwd-spacey")" = "$R/my project"
# shellcheck disable=SC2088
run box -d nowhere -C '~/does-not-exist'
check "a missing folder is an error" has "doesn't exist on box"
printf "DIR='~/my project'\n" > "$T/config/computers/box2"
run box2 -d fromconfig; check "DIR from settings" test "$(cat "$R/cwd-fromconfig")" = "$R/my project"

# --- projects: a first word that's a folder inside the start folder ------------------------
mkdir -p "$R/rc/api" "$R/rc/.hidden" "$R/my project/web"
run box -d api fix things
check "a project word starts in that folder" test "$(cat "$R/cwd-fix-things")" = "$R/rc/api"
check "...and the other words are the name" has "Started 'fix-things'"
run box -k fix things;  check "stop takes the name without the project" has "Stopped 'fix-things'"
run box -d api;         check "a project alone is the name" has "Started 'api'"
                        check "...and starts in the project" test "$(cat "$R/cwd-api")" = "$R/rc/api"
run box api -p "Tidy the readme"
check "project with a prompt: named from the prompt" has "Started 'tidy-the-readme'"
check "...in the project" test "$(cat "$R/cwd-tidy-the-readme")" = "$R/rc/api"
run box api docs -p "Write docs"
check "project, name, and prompt" args_are docs --remote-control docs --name docs --permission-mode auto -- "Write docs"
check "...in the project" test "$(cat "$R/cwd-docs")" = "$R/rc/api"
run box -d nosuch thing; check "a word that isn't a folder is part of the name" has "Started 'nosuch-thing'"
                        check "...in the start folder" test "$(cat "$R/cwd-nosuch-thing")" = "$R/rc"
run box -d .hidden x;   check "dot folders aren't projects" has "Started 'hidden-x'"
# shellcheck disable=SC2088
run box -d api other -C '~/my project'
check "-C turns the project lookup off" has "Started 'api-other'"
check "...and uses the -C folder" test "$(cat "$R/cwd-api-other")" = "$R/my project"
run box2 -d web deploy; check "projects work in a DIR with a space" test "$(cat "$R/cwd-deploy")" = "$R/my project/web"

# --- attaching without a terminal ---------------------------------------------------------
run box attachme;       check "no terminal: starts in the background instead" has "Not attaching"
                        check "...and still starts it" alive attachme

# --- attaching: what you copy reaches this computer's clipboard ----------------------------
# tmux (and Codex, through tmux) sends copies to the terminal as an OSC 52 escape, which macOS
# Terminal ignores; rc's relay hands them to the clipboard (here a fake pbcopy) instead.
if command -v python3 >/dev/null; then
  printf '#!/bin/sh\ncat > "%s/clipboard"\n' "$T" > "$T/bin/pbcopy"; chmod +x "$T/bin/pbcopy"
  tm="TMUX_TMPDIR='$RC_TEST_TMUX' tmux"
  # Copy the way Codex does: put text in a tmux buffer and have tmux send it to the client.
  copy="c=\$($tm list-clients -t =att -F '#{client_name}'); printf 'copied ✓' | $tm load-buffer -w -t \"\$c\" -
        $tm list-clients -t =att -F '#{client_width}x#{client_height}' > '$T/size1'"
  after="$tm list-clients -t =att -F '#{client_width}x#{client_height}' > '$T/size2'; $tm detach-client -s att"
  with_tty() { OUT=$(python3 "$ROOT/tests/with-tty" "$T/screen" "$@" 2>&1); CODE=$?; }
  run box -d att
  with_tty "$copy" "$after" "$RUN_BASH" "$ROOT/rc" box att
  check "attach: a copy in the session reaches this computer's clipboard" test "$(cat "$T/clipboard" 2>/dev/null)" = "copied ✓"
  check "...and rc exits 0 when you detach" code 0
  check "...the session gets this terminal's size" test "$(cat "$T/size1")" = 100x30
  check "...and follows it when it changes" test "$(cat "$T/size2")" = 120x40
  check "...keys reach the session" eval "$tm capture-pane -p -t =att: | grep -q typed-keys"
  OUT=$(cat "$T/screen")
  check "...the screen comes through" has "session_TEST_att"
  check "...and the escape itself doesn't reach the terminal" lacks "]52;"
  rm -f "$T/clipboard"
  SSH_CONNECTION="10.0.0.1 1 10.0.0.2 22" with_tty "$copy" "$after" "$RUN_BASH" "$ROOT/rc" box att
  OUT=$(cat "$T/screen")
  check "rc running over ssh leaves copies to the terminal" has "]52;"
  check "...and doesn't touch that computer's clipboard" test ! -e "$T/clipboard"
  # A copy split across reads, and an escape that only looks like one.
  relay=$(awk '/^clipboard_relay\(\)/ { f = 1 } f && /^PY$/ { exit } f && p { print } f && /<<.PY.$/ { p = 1 }' "$ROOT/rc")
  with_tty "" "" python3 -c "$relay" "cat > '$T/clipboard'" sh -c \
    "printf 'a\\033]52;c;aGVs'; sleep 0.3; printf 'bG8=\\033\\\\b \\033]52;c;no good\\007 c'; sleep 1.5"
  check "relay: a copy split across reads still reaches the clipboard" test "$(cat "$T/clipboard" 2>/dev/null)" = hello
  OUT=$(cat "$T/screen")
  check "...and leaves no trace on the screen" has "ab "
  check "...and something that isn't a copy passes through" has "]52;c;no good"
else
  echo "skipped the clipboard tests: no python3"
fi

# --- networks -----------------------------------------------------------------------------
printf 'NET="touch %s/hook-ran"\n' "$T" > "$T/config/computers/box3"
run box3;               check "the network hook doesn't run when SSH works" test ! -e "$T/hook-ran"
touch "$RC_TEST_DOWN/vpnbox"
printf 'NET="rm -f %s/vpnbox; echo hook says hi"\n' "$RC_TEST_DOWN" > "$T/config/computers/vpnbox"
run vpnbox;             check "the network hook runs when SSH fails" has "hook says hi"
                        check "...and then rc works" has "vpnbox:"
touch "$RC_TEST_DOWN/deadbox"
run deadbox;            check "unreachable without a hook explains NET" has "set NET in"
check "...and shows ssh's own error" has "ssh said: ssh: connect to host deadbox port 22: Operation timed out"
                        check "...and exits 1" code 1
printf 'SSH_HOST=box\n' > "$T/config/computers/alias"
run alias -d via-alias; check "SSH_HOST is used" has "Started 'via-alias' on alias"

# --- codex ----------------------------------------------------------------------------------
CXD=$R/.codex/app-server-daemon
mkdir -p "$CXD"; sleep 600 & SERVER=$!
printf '{"pid":%s,"processStartTime":"x"}' "$SERVER" > "$CXD/daemon.pid"
run box -d cx-busy --codex
check "codex: a running server with remote control off isn't restarted" has "cuts off any Codex sessions"
check "...and exits 1" code 1
check "...and no session starts" eval '! alive cx-busy'
check "...and remote control isn't turned on" test ! -e "$R/codex-rc-calls"
run doctor box --codex; check "doctor --codex reports remote control off" has "ssh box '$R/.local/bin/codex remote-control start'"
kill "$SERVER" 2>/dev/null; wait "$SERVER" 2>/dev/null
run box -d cx --codex;  check "codex: starts" has "Started Codex session 'cx' on box"
                        check "...turns remote control on" has "open fakehost in the Codex app"
                        check "...runs codex in the start folder" test "$(cat "$R/cwd-cx")" = "$R/rc"
                        check "...on Codex's background server, with automatic approvals and no update prompt" args_are cx -c check_for_update_on_startup=false --remote unix:// --approve-for-me
                        check "...and exits 0" code 0
                        check "...and prints how to attach" has "Attach: rc box cx"
run box -d cx2 --codex; check "codex: remote control already on is fine" has "Started Codex session 'cx2'"
run box -d cx-p --codex -p "$P"
check "codex: the prompt arrives intact" args_are cx-p -c check_for_update_on_startup=false --remote unix:// --approve-for-me -- "$P"
run box api cxdocs --codex -p "Write docs"
check "codex: projects work" test "$(cat "$R/cwd-cxdocs")" = "$R/rc/api"
RC_ARGS="--yolo" run box -d cx-yolo --codex
check "codex: a permission flag in RC_ARGS replaces --approve-for-me" args_are cx-yolo -c check_for_update_on_startup=false --remote unix:// --yolo
touch "$R/codex-old"
run box -d cx-old --codex; check "codex: an older Codex runs without --approve-for-me" args_are cx-old -c check_for_update_on_startup=false --remote unix://
                        check "...and says so" has "doesn't have --approve-for-me"
rm -f "$R/codex-old"
run box -d cx-trust --codex; check "codex: the trust question is detected" has "waiting for you to trust"
                        check "...as Codex's question" has "Codex asks once per folder"
                        check "...and exits 2" code 2
run box -d cx-flash --codex; check "codex: the banner before the trust question isn't taken as ready" has "waiting for you to trust"
                        check "...and exits 2" code 2
touch "$R/codex-noremote"
run box -d cx-norem --codex; check "codex without --remote is refused (the app couldn't see the session)" has "can't start sessions on its background server"
                        check "...and nothing starts" lacks "Started"
run doctor box --codex; check "doctor reports a Codex without --remote" has "no --remote"
rm -f "$R/codex-noremote"
run box -d cx-crash --codex; check "codex exiting is reported" has "codex exited right after starting"
touch "$R/codex-rc-broken"
run box -d cx-norc --codex; check "codex: a remote-control failure shows its output" has "not signed in to ChatGPT"
                        check "...and exits 1" code 1
rm -f "$R/codex-rc-broken"
touch "$R/codex-rc-denied"
run box -d cx-denied --codex; check "codex: a refused connection isn't reported as working" lacks "Started"
                        check "...and shows the reason from Codex's log" has "workspace administrator"
                        check "...and exits 1" code 1
                        check "...and suggests running without remote control" has "add --no-remote"
                        check "...and explains the refusal" has "isn't allowed to use remote control"
# Without remote control: rc never asks Codex for it, so a refusing account doesn't matter.
run box -d cx-local --codex --no-remote
check "codex --no-remote starts even where remote control is refused" has "Started Codex session 'cx-local'"
check "...and exits 0" code 0
check "...and says the app can't see it" has "No remote control, so the Codex app can't see it"
check "...keeping it off Codex's background server" args_are cx-local -c check_for_update_on_startup=false --disable daemon_auto_start --approve-for-me
run box;                check "the list marks sessions without remote control" has "Codex, no remote control: attach to use it"
run box -k cx-local;    check "...and they stop the same way" has "Stopped 'cx-local'"
printf "AGENT=codex\nCODEX_REMOTE=off\n" > "$T/config/computers/localbox"
run localbox -d by-setting-local; check "CODEX_REMOTE=off in settings runs without remote control" has "Started Codex session 'by-setting-local'"
run localbox -d forced --remote; check "--remote beats CODEX_REMOTE=off" lacks "Started"
run doctor localbox;    check "doctor passes with remote control off, even where it's refused" has "All good. Try: rc localbox <name> --codex"
                        check "...and says it didn't check remote control" has "rc doesn't check it"
                        check "...and exits 0" code 0
run doctor box --codex; check "doctor shows the --no-remote way out of a refusal" has "add --no-remote"
                        check "...and exits 1" code 1
run doctor box --codex --no-remote; check "doctor --no-remote passes" has "All good. Try: rc box <name> --codex --no-remote"
run box -d cl-local --no-remote; check "--no-remote without Codex is an error" has "--no-remote is for Codex"
                        check "...and exits 1" code 1
printf "CODEX_REMOTE=maybe\n" > "$T/config/computers/badremote"
run badremote -d x --codex; check "a bad CODEX_REMOTE is an error" has "CODEX_REMOTE must be on or off"
rm -f "$R/codex-rc-denied"
touch "$R/codex-rc-mfa"
run box -d cx-mfa --codex; check "codex: an MFA refusal shows ChatGPT's reason" has "Multi-factor authentication required"
                        check "...and how to sign in again, with the full path ssh needs" has "ssh -t box '$R/.local/bin/codex login --device-auth'"
                        check "...and exits 1" code 1
run doctor box --codex; check "doctor explains an MFA refusal too" has "Turn on MFA"
rm -f "$R/codex-rc-mfa"
run box -d cx-after --codex; check "codex: a connection after the failure counts" has "Started Codex session 'cx-after'"
run box;                check "the list marks Codex sessions" has "Codex: in the Codex app as fakehost"
run box -k cx;          check "codex sessions stop the same way" has "Stopped 'cx'"
printf "AGENT=codex\n" > "$T/config/computers/cxbox"
run cxbox -d by-setting; check "AGENT=codex in settings picks Codex" args_are by-setting -c check_for_update_on_startup=false --remote unix:// --approve-for-me
run cxbox -d by-flag --claude; check "--claude beats the setting" args_are by-flag --remote-control by-flag --name by-flag --permission-mode auto
printf "AGENT=gpt\n" > "$T/config/computers/badagent"
run badagent -d x;      check "a bad AGENT is an error" has "AGENT must be claude or codex"
echo "$R/rc" > "$R/untrusted-dirs"
run doctor box --codex; check "doctor --codex names Codex as the one asking about trust" has "Codex is asking whether to trust"
rm -f "$R/untrusted-dirs"
run doctor box --codex; check "doctor --codex passes" has "All good. Try: rc box <name> --codex"
                        check "...and names the computer in the Codex app" has "'fakehost'"

# --- reconnecting Remote Control (-r) -------------------------------------------------------
if command -v python3 >/dev/null; then
  keys() { cat "$R/keys-$1" 2>/dev/null; }
  box_of() { cat "$R/buf-$1" 2>/dev/null; }
  tm="env TMUX_TMPDIR=$RC_TEST_TMUX tmux"
  for s in rlive rdrop rdraft rmenu rrenamed rstuck rchatty rtrunc rgarble rtwin roddid rslowrec rsemi rcopy-drop rvictim-drop rforged rpaste rlongghost rpause rlazy rsync-drop \
    racct raskopen rasktalk roffagain rlabelacct rlagacct rfixedacct rdeadacct rgoneacct rnewacct rnewdrop rnewrenamed rnorenamenew
  do run box -d $s; done
  run box;                check "the list shows a dropped session as off, not its old link" has "rdrop                        (Remote Control off)"
                          check "...and says how to reconnect it" has "Reconnect one with: rc box -r <name>"
                          check "...and takes a connected session's link from its record, not an old one on screen" has "session_TEST_live_record"
                          check "...so no old link is shown" lacks "session_OLD"
                          check "...and uses the session's own record, not a newer, dead, non-claude or non-interactive one" has "rtwin                        (Remote Control off)"
                          check "...none of which shows" eval '! has session_CHILD && ! has session_DEAD && ! has session_NOTCLAUDE && ! has session_PRINT'
  run ls;                 check "rc ls says how to reconnect too" has "Reconnect one with: rc box -r <name>"
  run box -r rdrop;       check "-r reconnects under the session's name" has "Reconnected 'rdrop' on box as 'rdrop'"
                          check "...and prints the new link" has "Control URL: https://claude.ai/code/session_TEST_RC_rdrop"
                          check "...and exits 0" code 0
                          check "...typing over the dimmed suggestion" test "$(cat "$R/rcname-rdrop")" = rdrop
                          check "...without sending the suggestion" test ! -e "$R/msgs-rdrop"
  run box -r rdrop -p "test";  check "-r on a connected session says so" has "already has Remote Control"
                          check "...and -p still sends the message" has "Sent it: test"
                          check "...which arrives" test "$(cat "$R/msgs-rdrop")" = test
                          check "...without connecting again" test "$(keys rdrop)" = "/remote-control rdrop<Enter>test<Enter>"
  run box -r rdrop -p "run the tests;"; check "a message ending in ; arrives whole (tmux would take it as a separator)" test "$(tail -n 1 "$R/msgs-rdrop")" = "run the tests;"
  L=$(printf 'word%.0s ' $(seq 1 120))L
  run box -r rdrop -p "$L";  check "a long message that wraps in the input box arrives whole" test "$(tail -n 1 "$R/msgs-rdrop")" = "$L"
  # shellcheck disable=SC2016  # the $ and backticks are the point: they must arrive unexpanded
  M='one line: with "quotes", $HOME and `ticks`'
  run box -r rrenamed -p "$M"
                          check "-r uses the name set with /rename" test "$(cat "$R/rcname-rrenamed")" = "Renamed Title"
                          check "...says so" has "as 'Renamed Title'"
                          check "...and sends the message intact" test "$(cat "$R/msgs-rrenamed")" = "$M"
  run box -r rsemi;       check "a name ending in ; is typed whole" test "$(cat "$R/rcname-rsemi")" = "ends with;"
  run box -r rtwin;       check "-r types into the session's own claude, among other records" has "Reconnected 'rtwin'"
  run box -r rchatty;     check "a conversation that mentions menu keys isn't taken for a menu" has "Reconnected 'rchatty'"
  run box -r roddid;      check "a link id rc doesn't know still counts as connected" has "Reconnected 'roddid'"
                          check "...with the new link from the screen" has "Control URL: https://claude.ai/code/cse_01NEWFORMAT"
  run box;                check "...which the list shows too, not the dead one above it" has "roddid                       https://claude.ai/code/cse_01NEWFORMAT"
  run box -r rslowrec;    check "a record missing for a moment doesn't end the wait" has "Reconnected 'rslowrec'"
  run box -r rdraft;      check "-r won't type over text in the input box" has "has text in its input box: 'my unsent words'"
                          check "...exits 2" code 2
                          check "...and typed nothing" test -z "$(keys rdraft)"
  run box -r rmenu;       check "-r won't type while a menu is open" has "showing a menu or question"
                          check "...exits 2" code 2
                          check "...and typed nothing" test -z "$(keys rmenu)"
  # Claude Code asks which account to continue a conversation with on its first message after a login
  # change. Picking a session to reconnect is the answer, so rc gives it.
  chose() { cat "$R/chose-$1" 2>/dev/null; }
  ACCT_YES="Continue, and don't ask again for me@work.example (Work Org) → me@home.example"$'\n'Continue
  run box -r racct -p "test"
                          check "a message that opens the account question gets it answered" test "$(chose racct)" = "$ACCT_YES"
                          check "...says so" has "Claude Code asked which account to continue 'racct' with"
                          check "...delivers the message, once" test "$(cat "$R/msgs-racct")" = test
                          check "...turns Remote Control on again, since the question turned it off" has "Reconnected 'racct' on box as 'racct'"
                          check "...with its link" has "Control URL: https://claude.ai/code/session_TEST_RC_racct"
                          check "...and exits 0" code 0
  run box -r racct -p "more"; check "...and it isn't asked again" test "$(chose racct)" = "$ACCT_YES"
  run box -r raskopen;    check "a question that is already open is answered too, without a message" test "$(chose raskopen)" = "$ACCT_YES"
                          check "...so what opened it is sent" test "$(cat "$R/msgs-raskopen")" = "typed before"
                          check "...and the session is reconnected" has "Reconnected 'raskopen'"
                          check "...exits 0" code 0
  run box -r rlabelacct -p "test"; check "the question is found above a rule with the session's name in it" test "$(chose rlabelacct)" = "$ACCT_YES"
                          check "...and the session reconnected" has "Reconnected 'rlabelacct'"
  run box -r rlagacct -p "test"; check "with slow arrow keys, Enter waits for the right choice" test "$(chose rlagacct)" = "$ACCT_YES"
                          check "...and the session is reconnected" has "Reconnected 'rlagacct'"
  run box -r rfixedacct -p "test"
                          check "a question that doesn't offer to continue isn't a reconnect" has "'rfixedacct' on box is NOT reconnected"
                          check "...nor reported as one, or as sent" eval 'lacks "Reconnected" && lacks "Sent it" && lacks "Control URL"'
                          check "...with what Enter and Esc would do" has "Don't press Enter (Exit is the highlighted choice) or Esc there: both exit Claude Code"
                          check "...how to answer it, and what to run then" has "(rc box rfixedacct), then run this again: rc box -r rfixedacct"
                          check "...and exits 2" code 2
                          check "...without pressing anything in it" test "$(keys rfixedacct)" = "/remote-control rfixedacct<Enter>test<Enter>"
                          check "...so the session still runs" alive rfixedacct
  run box -r rfixedacct -p "test"; check "-r says when that question is already open" has "belongs to another account\"), and rc couldn't answer it"
                          check "...exits 2" code 2
                          check "...and typed nothing more" test "$(keys rfixedacct)" = "/remote-control rfixedacct<Enter>test<Enter>"
  run box -r rdeadacct -p "test"; check "when the highlight doesn't move, rc doesn't press Enter" test -z "$(chose rdeadacct)"
                          check "...exits 2" code 2
                          check "...and presses one arrow key only" test "$(keys rdeadacct)" = "/remote-control rdeadacct<Enter>test<Enter>"$'\033'
  run box -r rgoneacct -p "test"; check "a session that exits after the answer isn't a reconnect" has "can't find Claude Code running in 'rgoneacct'"
                          check "...nor reported as one, or as sent" eval 'lacks "Reconnected" && lacks "Sent it"'
                          check "...and exits 1" code 1
  # Claude Code 2.1.347 sends what follows /remote-control to Claude as a message.
  run box -r rnewdrop;    check "newer Claude Code: the name isn't sent as a message" test ! -e "$R/msgs-rnewdrop"
                          check "...and the page still gets the session's name" test "$(cat "$R/rcname-rnewdrop")" = rnewdrop
                          check "...and its link is printed" has "Control URL: https://claude.ai/code/session_TEST_RC_rnewdrop"
                          check "...and exits 0" code 0
  run box -r rnewrenamed; check "...one named with /rename keeps that name" test "$(cat "$R/rcname-rnewrenamed")" = "Renamed Title"
                          check "...without renaming it again" test "$(keys rnewrenamed)" = "/remote-control<Enter>"
  run box -r rnewacct -p "test"; check "...the account question is answered there too" test "$(chose rnewacct)" = "$ACCT_YES"
                          check "...the message arrives, and only that" test "$(cat "$R/msgs-rnewacct")" = test
                          check "...and it ends up under its name" test "$(cat "$R/rcname-rnewacct")" = rnewacct
  run box -r rnorenamenew; check "...a name that can't be set doesn't stop the reconnect" has "Reconnected 'rnorenamenew'"
                          check "...and rc says the page may have another one" has "rc couldn't set its name"
  run box -r rasktalk;    check "a conversation that quotes the question isn't taken for it" has "showing a menu or question"
  run box -r roffagain -p "test"; check "a link that goes off again after the message isn't a reconnect" has "'roffagain' on box is NOT reconnected"
                          check "...with the screen" has "Got it."
                          check "...and exits 2" code 2
  $tm copy-mode -t =rcopy-drop:
  run box -r rcopy-drop;  check "-r won't type into a pane in copy mode" has "copy mode"
                          check "...exits 2" code 2
                          check "...and nothing reached it" test -z "$(keys rcopy-drop)"
  $tm send-keys -t =rcopy-drop: q
  run box -r rtrunc;      check "-r doesn't press Enter when the box doesn't show what it typed" eval '! keys rtrunc | grep -q "<Enter>"'
                          check "...deletes what it typed when the box shows only its start" test -z "$(box_of rtrunc)"
                          check "...says so" has "deleted what it typed"
                          check "...and exits 1" code 1
  run box -r rgarble;     check "-r doesn't press Enter when the box shows something else" eval '! keys rgarble | grep -q "<Enter>"'
                          check "...and leaves text it can't tell is its own" test "$(box_of rgarble)" = "/rem0te-c0ntr0l rgarble"
                          check "...says so" has "left that text there"
                          check "...and exits 1" code 1
  run box -r rlongghost;  check "a dimmed suggestion that wraps onto a second row is still just a suggestion" has "Reconnected 'rlongghost'"
  run box -r rpaste;      check "-r doesn't press Enter when dimmed text sits ahead of what it typed" eval '! keys rpaste | grep -q "<Enter>"'
                          check "...deletes what it typed, leaving the dimmed text" test -z "$(box_of rpaste)"
                          check "...and says what the box showed" has "showed '[Pasted text #1 +20 lines] /remote-control rpaste'"
                          check "...and exits 1" code 1
  run box -r rpause;      check "-r doesn't press Enter when the box stalls partway" eval '! keys rpause | grep -q "<Enter>"'
                          check "...says it deleted what it typed" has "deleted what it typed"
  sleep 1;                check "...and has, keys still on their way included" test -z "$(box_of rpause)"
  run box -r rpause;      check "...so trying again works" has "Reconnected 'rpause'"
  run box -r rlazy;       check "-r waits for a box that is slow to show the first key" has "Reconnected 'rlazy'"
  SP=$($tm split-window -d -P -F '#{pane_id}' -t =rsync-drop: "sleep 300")
  $tm set-option -w -t =rsync-drop: synchronize-panes on
  run box -r rsync-drop -p "rm the old build dir"
                          check "-r won't type into a window whose panes are synchronized" has "synchronize-panes is on"
                          check "...exits 2" code 2
                          check "...and typed nothing into its pane" test -z "$(keys rsync-drop)"
                          check "...or the other one" test -z "$($tm capture-pane -p -t "$SP" | grep remote)"
  run box -r rstuck;      check "-r reports a link that never comes" has "No Remote Control link for 'rstuck' after 8s"
                          check "...with the screen" has "/remote-control rstuck"
                          check "...and exits 1" code 1
  run box -r rlive;       check "-r leaves a connected session alone" has "already has Remote Control, as 'rlive'"
                          check "...with its link" has "session_TEST_live_record"
                          check "...typing nothing" test -z "$(keys rlive)"
  touch "$R/.rc-sessions/rlive.exited"
  run box;                check "a live record beats a leftover exited marker" has "rlive                        https://claude.ai/code/session_TEST_live_record"
  rm -f "$R/.rc-sessions/rlive.exited"
  # A stale record (its claude was killed, the pid reused, the pane id reused after a tmux restart)
  # naming another session's pane: rc must not type into that pane.
  (exec -a claude-forged sleep 60) & FORGED=$!
  VP=$($tm display-message -p -t =rvictim-drop: '#{pane_id}')
  printf '{"pid":%s,"kind":"interactive","tmux":"rforged:@0.%s","bridgeSessionId":"session_FORGED","startedAt":0}\n' "$FORGED" "$VP" > "$R/.claude/sessions/$FORGED.json"
  printf '{"pid":%s,"tmux":5,"name":7}\n' "$FORGED" > "$R/.claude/sessions/junk.json"
  run box -r rforged -p "delete the old branches"
                          check "-r ignores a record whose claude doesn't run in the pane it names" has "can't find Claude Code running in 'rforged'"
                          check "...and types nothing into that pane" test -z "$(keys rvictim-drop)"
  run box;                check "a malformed record doesn't hide the others" has "rvictim-drop                 (Remote Control off)"
                          check "...and the pane's own claude beats the stale record that names it" lacks "session_FORGED"
  kill "$FORGED" 2>/dev/null; wait "$FORGED" 2>/dev/null; rm -f "$R/.claude/sessions/$FORGED.json" "$R/.claude/sessions/junk.json"
  run box -r check-email; check "-r on a session without Claude Code's record explains" has "can't find Claude Code running in 'check-email'"
                          check "...and exits 1" code 1
  run box -r cx2;         check "-r refuses a Codex session" has "is a Codex session"
  run box -r nope;        check "-r on a missing session exits 1" has "no session named 'nope'"
  run box -r;             check "-r needs a name" has "which session? rc box -r <name>"
  N=$(wc -l < "$R/msgs-rdrop")
  run box -r rdrop -p $'two\nlines'; check "-r takes one line only" has "must be one line"
  run box -r rdrop -p $'half\rtyped'; check "...with no control characters (a carriage return would press Enter)" has "no tabs or other control characters"
                          check "...and sends nothing" test "$(wc -l < "$R/msgs-rdrop")" = "$N"
  run box -r;             check "-r without a name, off a terminal, lists the sessions whose Remote Control is off" has "  rdraft"
                          check "...not the connected ones" lacks "  rlive"
                          check "...and exits 1" code 1
  for s in adrop1 adrop2 adrop3 aadrop1 aadrop2; do run box -d $s; done
  run box -r adrop1 adrop2;  check "-r takes several names" has "All 2 reconnected."
                          check "...and reconnects each under its own name" test "$(cat "$R/rcname-adrop1")" = adrop1
                          check "...both of them" test "$(cat "$R/rcname-adrop2")" = adrop2
                          check "...and exits 0" code 0
  run box -r adrop3 rdraft;  check "-r with several names says which it left alone" has "Reconnected 1 of 2. Not reconnected (see above): rdraft"
                          check "...and why" has "has text in its input box"
                          check "...and exits 2" code 2
  for s in adrop4 zacct zfixedacct; do run box -d $s; done
  run box -r zacct zfixedacct adrop4 -p "test"; check "...one whose account question it couldn't answer too" has "Reconnected 2 of 3. Not reconnected (see above): zfixedacct"
                          check "...and exits 2" code 2
  # On a terminal, -r with no name ticks sessions in a list: the dropped ones, sorted, cursor on the first.
  pty() { # pty <wait for> <keys> ... -- <rc arguments>: rc on a terminal of its own, typing the keys
    local a=""; while [ "$1" != -- ]; do a="$a$(printf '%s\037' "$1")"; shift; done; shift
    local IFS=$'\037'
    # shellcheck disable=SC2086  # split on the unit separator: each pair item is one word
    python3 "$ROOT/tests/pty-keys" "$T/screen" $a -- "$RUN_BASH" "$ROOT/rc" "$@"; CODE=$?
    OUT=$(cat "$T/screen" 2>/dev/null)
  }
  # pty_tty: the same, then reports rc's exit code and whether the terminal echoes and edits lines.
  pty_tty() {
    local a=""; while [ "$1" != -- ]; do a="$a$(printf '%s\037' "$1")"; shift; done; shift
    local IFS=$'\037'
    # shellcheck disable=SC2086,SC2016
    python3 "$ROOT/tests/pty-keys" "$T/screen" $a -- sh -c 'trap : INT; "$@"; echo "RC_EXIT:$?"
      stty -a | tr " " "\n" | grep -xE -- "-?(echo|icanon)" | sed "s/^/TTY:/"' sh "$RUN_BASH" "$ROOT/rc" "$@"
    CODE=$?; OUT=$(cat "$T/screen" 2>/dev/null)
  }
  pty_tty "enter: go" "q" -- box -r
                          check "the list shows a dropped session unticked" has "[ ] aadrop1"
                          check "...and q cancels it" has "Nothing reconnected."
                          check "...typing into nothing" test -z "$(keys aadrop1)$(keys aadrop2)"
                          check "...and gives the terminal back: echo on" has "TTY:echo"
                          check "...line editing on" has "TTY:icanon"
                          check "...and the cursor shown again" has $'\e[?25h'
  pty_tty "enter: go" $'\003' -- box -r
                          check "Ctrl-C cancels the list" has "RC_EXIT:130"
                          check "...and gives the terminal back too" eval 'has "TTY:echo" && has "TTY:icanon"'
                          check "...typing into nothing" test -z "$(keys aadrop1)$(keys aadrop2)"
  PTY_PAUSE=2.5 pty "enter: go" "q" -- box -r
                          check "the list waits for a key, past its one-second wake-ups" has "Nothing reconnected."
                          check "...and doesn't end as if Ctrl-C was pressed" code 0
  pty "enter: go" $'\e' -- box -r
                          check "Esc cancels it" has "Nothing reconnected."
  pty "enter: go" $'aa\r' -- box -r
                          check "a ticks all, a again none" has "Nothing ticked, so nothing reconnected."
  pty "enter: go" $'\e[B \r' -- box -r
                          check "down, space and Enter tick the second one and go" has "[x] aadrop2"
                          check "...which is reconnected" has "Reconnected 'aadrop2' on box as 'aadrop2'"
                          check "...and only that one" test -z "$(keys aadrop1)"
                          check "...and exits 0" code 0
  # A list taller than the terminal scrolls, and no line is wider than it (a wrapped line would
  # throw off the redraw).
  for s in a0drop1 a0drop2 a0drop3 a0drop4 a0drop5 a0drop6 a0drop7; do run box -d $s; done
  PTY_ROWS=10 PTY_COLS=40 pty "ticked" $'jjjjjx\r' -- box -r
                          check "a list that scrolls ticks the row the cursor is on" has "Reconnected 'a0drop6'"
                          check "...and only that one" test -z "$(keys a0drop1)$(keys a0drop2)$(keys a0drop5)$(keys a0drop7)"
                          check "...and says which rows it shows" has "showing 2-6"
  W=$(python3 -c 'import re, sys; t = open(sys.argv[1], "rb").read().decode("utf-8", "replace").split("Reconnected")[0]
print(max(len(l) for l in re.split(r"[\r\n]", re.sub(r"\x1b\[[0-9;?]*[A-Za-z]", "", t))))' "$T/screen")
                          check "...no line of it wider than the terminal" test "$W" -lt 40
else
  echo "skipped the reconnect tests: no python3"
fi

# --- rc ls and doctor ---------------------------------------------------------------------
run ls;                 check "rc ls lists every computer" has "vpnbox:"
                        check "rc ls shows sessions" has "check-email"
run doctor box;         check "doctor passes on a working computer" has "All good"
                        check "...and exits 0" code 0
run doctor deadbox;     check "doctor reports SSH failure" has "can't SSH"

# --- signing in to another account (--login) -------------------------------------------------
if command -v python3 >/dev/null; then
  link_of() {  # the Remote Control link in a session's record, empty when off
    python3 -c 'import glob, json, os, sys
for f in glob.glob(sys.argv[1] + "/.claude/sessions/*.json"):
    try: d = json.load(open(f)); os.kill(d["pid"], 0)
    except Exception: continue  # an earlier test left it
    if str(d.get("tmux")).split(":")[0] == sys.argv[2]: print(d.get("bridgeSessionId") or "")' "$R" "$1"
  }
  lacks_keys() { local k=$1 s; shift; for s in "$@"; do case $(keys "$s") in *"$k"*) return 1 ;; esac; done; }
  fresh() {  # the work account, and sessions that have (or, ldrop, lost) Remote Control
    # A sign-in from the last test may still be about to drop links: let it finish first.
    while kill -0 "$(cat "$R/drop.pid" 2>/dev/null)" 2>/dev/null; do sleep 0.2; done
    TMUX_TMPDIR=$RC_TEST_TMUX tmux kill-server >/dev/null 2>&1; sleep 0.5
    rm -f "$R/account.json" "$R"/keys-l* "$R"/msgs-l*
    for s in llive lsticky ldrop loddsticky loddheld lweirdsticky; do run box -d $s; done
  }
  fresh
  run box --login;        check "--login needs a terminal" has "needs a terminal"
                          check "...and exits 1" code 1
  run box --email a@b.example; check "--email goes only with --login" has "--email goes with --login"
  run box --login llive;  check "--login takes no session names" has "takes no session names"
  pty "Paste code" $'same\r' -- box --login
                          check "--login says which account it starts from" has "signed in as me@work.example (Work Org, team plan)"
                          check "...notices when the browser signed in with that same account" has "Still signed in as me@work.example"
                          check "...exits 1" code 1
                          check "...turns Remote Control off before the sign-in" has "Turning off Remote Control in the 5 session(s)"
                          check "...and back on after it, since the account is the same" has "Reconnected 'llive' on box as 'llive'"
                          check "...with a new page" test "$(link_of llive)" = session_TEST_RC_llive
                          check "...says which ones it couldn't turn off" has "until you archive them: loddheld, loddsticky, lsticky, lweirdsticky"
                          check "...sends no message" test ! -e "$R/msgs-llive"
                          check "...and types nothing into one that was off" test -z "$(keys ldrop)"
  pty "Paste code" $'nope\r' -- box --login
                          check "a sign-in that fails turns Remote Control back on" test "$(link_of llive)" = session_TEST_RC_llive
                          check "...says so" has "Turning Remote Control back on"
                          check "...and that the account didn't change" has "didn't finish, so the account there didn't change"
                          check "...and exits 1" code 1
  fresh; run box -d llivedraft
  pty "Paste code" $'personal\r\r' "enter: go" "q" -- box --login
                          check "a key typed before the list shows doesn't answer it" has "Nothing reconnected. Later: rc box -r"
                          check "...so no session was reconnected" lacks_keys "/remote-control l" llive loddheld
                          check "...but each page rc could archive was archived first" test -z "$(link_of llive)"
                          check "a session with unsent text keeps it" test "$(cat "$R/buf-llivedraft")" = "my unsent words"
                          check "...and rc says its page stays" has "until you archive them: llivedraft, loddheld"
  fresh; run box -d lliveacct
  # shellcheck disable=SC2016  # the quote and $(...) are the point: they must reach claude intact
  EM='o'"'"'k$(id)@home.example'
  pty "Paste code" $'personal\r' "enter: go" $'\r' -- box --login --email "$EM"
                          check "--login fills in the email it was given, quotes and all" args_are login auth login --email "$EM"
                          check "...says which account it signed in to" has "Now signed in as me@home.example (Home Org, max plan)"
                          check "...ticks the sessions that had Remote Control" has "[x] llive"
                          check "...but not one whose link was already off" has "[ ] ldrop"
                          check "...waits for Claude Code to drop the old link, then reconnects" has "Reconnected 'llive' on box as 'llive'"
                          check "...with its new link" has "session_TEST_RC_llive"
                          check "...and tells it what changed" grep -q "now uses me@home.example (Home Org, max plan)" "$R/msgs-llive"
                          check "...leaves alone a session that still has its old link" has "still has the Remote Control link it had before the sign-in"
                          check "...typing only the menu command into it" test "$(keys lsticky)" = "/remote-control<Enter>"
                          check "...even when that link's id is in a format rc doesn't know" test "$(keys loddsticky)" = "/remote-control<Enter>"
                          check "...or isn't plain letters and digits" test "$(keys lweirdsticky)" = "/remote-control<Enter>"
                          check "...while one in such a format that did drop is reconnected" has "Reconnected 'loddheld' on box as 'loddheld'"
                          check "...or into the unticked one" test -z "$(keys ldrop)"
                          check "...sums up" has "Reconnected 3 of 6. Not reconnected (see above): loddsticky, lsticky, lweirdsticky"
                          check "...and exits 2" code 2
                          check "...answers the account question in a ticked session" test "$(cat "$R/chose-lliveacct")" = "$ACCT_YES"
                          check "...which is reconnected" has "Reconnected 'lliveacct'"
                          check "...and told what changed" grep -q "now uses me@home.example" "$R/msgs-lliveacct"
  printf '{"loggedIn": true}\n' > "$R/account.json"
  pty "Paste code" $'same\r' "enter: go" "q" -- box --login
                          check "an account with no id or email to compare isn't taken for the same one" has "Nothing reconnected. Later"
fi

# --- the skill must not take over Claude Code's /rc -------------------------------------------
OUT=$(awk 'NR == 1 && /^---$/ { f = 1; next } f && /^---$/ { exit } f' "$ROOT/skills/other-computers/SKILL.md"); CODE=0
check "the skill is hidden from the / menu (user-invocable: false)" has "user-invocable: false"
check "the skill isn't named rc" lacks "name: rc"

echo
echo "$passed passed, $failed failed"
[ "$failed" = 0 ]
