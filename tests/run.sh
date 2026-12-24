#!/usr/bin/env bash
# Tests for install.sh. Usage: bash tests/run.sh [TEST_NAME...]
#
# Needs bash, git and python3 (standard library only). Every test runs twice:
# under the bash on PATH, and under bash 3.2, the version macOS ships. Bash 3.2
# is /bin/bash on a Mac, /usr/local/bin/bash in tests/Dockerfile and the
# bash:3.2 docker image elsewhere. When none is there the suite fails: an
# untested bash 3.2 is not a pass.
#
# Each test gets its own folder with an empty HOME, and curl is a stub, so no
# test touches the network or your own ~/.claude. Tokens are made up. The first
# run may pull the bash:3.2 image before the tests start.
#
# INSTALL_SH=/path/to/other/install.sh tests another copy of the script.
# JOBS=1 runs the tests one at a time; the default is 4 at once.

set -u

# A git hook exports GIT_DIR and GIT_INDEX_FILE: without this, the tests' own
# git calls would write into the repository being committed.
# shellcheck disable=SC2046
unset $(git rev-parse --local-env-vars)

TESTS_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
INSTALL_SH="${INSTALL_SH:-$TESTS_DIR/../install.sh}"
TOKEN="is_mcp_madeup0123456789"
DOCKER_IMAGE="bash:3.2"
JOBS="${JOBS:-4}"
RAW_SKILL_URL="https://raw.githubusercontent.com/InboundSavvy/Inboundsavvy-webmaster/main/SKILL.md"

ROOT="$(mktemp -d "${TMPDIR:-/tmp}/install-sh-tests.XXXXXX")" || exit 1
ROOT="$(cd "$ROOT" && pwd -P)"
trap 'rm -rf "$ROOT"' EXIT

# ---------------------------------------------------------------- harness

new_case() {
  CASE="$ROOT/$MODE-$1"
  WS="$CASE/ws"
  FAKE_HOME="$CASE/home"
  SKILL="$FAKE_HOME/.claude/skills/inboundsavvy-webmaster/SKILL.md"
  mkdir -p "$WS" "$FAKE_HOME" "$CASE/bin" "$CASE/clone"
  cp "$INSTALL_SH" "$CASE/clone/install.sh"
  echo "skill from the clone" > "$CASE/clone/SKILL.md"
  cat > "$CASE/bin/curl" <<STUB
#!/bin/sh
echo "\$*" >> "$CASE/curl.log"
while [ \$# -gt 0 ]; do
  if [ "\$1" = "-o" ]; then echo "skill from the network" > "\$2"; fi
  shift
done
STUB
  chmod +x "$CASE/bin/curl"
  : > "$CASE/failures"
}

# in_bash [-t] ARGS...: run the bash under test with ARGS, in the workspace.
in_bash() {
  local tty=""
  if [ "$1" = "-t" ]; then tty="-t"; shift; fi
  if [ "$RUNNER" = "docker" ]; then
    # shellcheck disable=SC2086
    set -- docker run --rm -i $tty --network none -u "$(id -u):$(id -g)" \
      -v "$CASE:$CASE" -w "$WS" -e HOME="$FAKE_HOME" \
      -e PATH="$CASE/bin:/usr/local/bin:/usr/bin:/bin" \
      --entrypoint bash "$DOCKER_IMAGE" "$@"
  else
    set -- env HOME="$FAKE_HOME" PATH="$CASE/bin:$PATH" "$RUNNER" "$@"
  fi
  if [ -n "$tty" ]; then
    set -- python3 "$TESTS_DIR/terminal.py" type "$TOKEN" "$@"
  else
    set -- python3 "$TESTS_DIR/terminal.py" none "$@"
  fi
  (cd "$WS" && "$@") > "$CASE/out" 2>&1
  STATUS=$?
}

# install INPUT ARGS...: run install.sh from a clone; INPUT is what is typed.
install() {
  printf '%b' "$1" > "$CASE/input"
  shift
  in_bash "$CASE/clone/install.sh" "$@" < "$CASE/input"
}

# piped_install [-t] ARGS...: the README's `curl ... | bash -s -- ARGS`.
piped_install() {
  local tty=""
  if [ "$1" = "-t" ]; then tty="-t"; shift; fi
  # The inner "bash" must be the one under test, not the first on PATH.
  # shellcheck disable=SC2016,SC2086
  in_bash $tty -c 'cat "$0" | "$BASH" -s -- "$@"' "$CASE/clone/install.sh" "$@" < /dev/null
}

fail() { echo "$*" >> "$CASE/failures"; }

assert_ok() { [ "$STATUS" -eq 0 ] || fail "$1: exit $STATUS, wanted 0"; }

assert_refused() { [ "$STATUS" -ne 0 ] || fail "$1: exit 0, wanted a refusal"; }

assert_output() { grep -qF -- "$1" "$CASE/out" || fail "output lacks: $1"; }

assert_no_output() { ! grep -qF -- "$1" "$CASE/out" || fail "output must not hold: $1"; }

assert_nothing_written() {
  [ -z "$(ls -A "$WS")" ] || fail "$1: wrote in the workspace: $(ls -A "$WS")"
  [ -z "$(ls -A "$FAKE_HOME")" ] || fail "$1: wrote in HOME: $(ls -A "$FAKE_HOME")"
}

assert_same() { cmp "$1" "$2" >> "$CASE/failures" 2>&1; }

# assert_config SERVER_NAME: .mcp.json is valid JSON with exactly this content.
assert_config() {
  python3 - "$WS/.mcp.json" "$1" "$TOKEN" >> "$CASE/failures" 2>&1 <<'PY'
import json, sys
path, name, token = sys.argv[1:]
want = {"mcpServers": {name: {
    "type": "http",
    "url": "https://inboundsavvy.com/mcp",
    "headers": {"Authorization": "Bearer " + token},
}}}
try:
    text = open(path).read()
    got = json.loads(text)
except (OSError, ValueError) as error:
    print(f".mcp.json for {name}: {error}")
else:
    if got != want:
        print(f".mcp.json is {got}, wanted {want}")
PY
}

# assert_gitignore LINE...: .gitignore holds exactly these lines.
assert_gitignore() {
  printf '%s\n' "$@" > "$CASE/want-gitignore"
  assert_same "$CASE/want-gitignore" "$WS/.gitignore"
}

# ------------------------------------------------------------------ tests

test_server_name_from_domain_option() {
  local pair
  for pair in \
    "acme.test inboundsavvy_acme.test" \
    "https://Acme.TEST/about/us inboundsavvy_acme.test" \
    "http://my-shop.acme.test/ inboundsavvy_my-shop.acme.test"
  do
    rm -f "$WS/.mcp.json"
    install "$TOKEN\n" --domain "${pair% *}"
    assert_ok "--domain ${pair% *}"
    assert_config "${pair#* }"
  done
}

test_server_name_from_typed_domain() {
  install "https://Acme.test/\n$TOKEN\n"
  assert_ok "typed domain"
  assert_config "inboundsavvy_acme.test"
}

test_server_name_without_a_domain() {
  install "\n$TOKEN\n"
  assert_ok "no domain"
  assert_config "inboundsavvy"
}

test_name_option_wins_over_domain() {
  install "$TOKEN\n" --domain acme.test --name my_server
  assert_ok "--name"
  assert_config "my_server"
}

test_invalid_server_name_is_refused() {
  local name
  for name in 'two words' 'quote"d' 'semi;colon' 'sla/sh' 'back\slash'; do
    install "$TOKEN\n" --name "$name"
    assert_refused "--name $name"
    assert_output "MCP server name may only contain"
    assert_nothing_written "--name $name"
  done
  install "$TOKEN\n" --domain 'acme test'
  assert_refused "--domain 'acme test'"
  assert_nothing_written "--domain 'acme test'"
}

test_bad_arguments_are_refused() {
  install "$TOKEN\n" --name
  assert_refused "--name without a value"
  install "$TOKEN\n" --domain
  assert_refused "--domain without a value"
  install "$TOKEN\n" --surprise
  assert_refused "unknown argument"
  assert_output "unknown argument '--surprise'"
  assert_nothing_written "bad arguments"
}

test_help_writes_nothing() {
  install "" --help
  assert_ok "--help"
  assert_output "Usage:"
  assert_nothing_written "--help"
}

test_missing_token_stops_and_writes_nothing() {
  install "\n" --domain acme.test
  assert_refused "empty token"
  assert_output "no token provided"
  assert_nothing_written "empty token"
  install "" --domain acme.test
  assert_refused "end of input"
  assert_output "no token provided"
  assert_nothing_written "end of input"
}

test_token_that_would_break_the_json_is_refused() {
  local token
  for token in 'is_mcp_a"b' 'is_mcp_a\\b' 'is_mcp_a b' 'is_mcp_a\tb'; do
    install "$token\n" --domain acme.test
    assert_refused "token $token"
    assert_nothing_written "token $token"
  done
}

test_token_is_not_printed() {
  install "$TOKEN\n" --domain acme.test
  assert_ok "install"
  assert_no_output "$TOKEN"
}

test_gitignore_is_created() {
  install "$TOKEN\n" --domain acme.test
  assert_ok "install"
  assert_gitignore ".mcp.json" "is_mcp_*"
}

test_gitignore_keeps_what_was_there() {
  printf 'node_modules\n' > "$WS/.gitignore"
  install "$TOKEN\n" --domain acme.test
  assert_ok "install"
  assert_gitignore "node_modules" ".mcp.json" "is_mcp_*"
}

test_gitignore_without_a_final_newline() {
  printf 'node_modules' > "$WS/.gitignore"
  install "$TOKEN\n" --domain acme.test
  assert_ok "install"
  assert_gitignore "node_modules" ".mcp.json" "is_mcp_*"
}

test_gitignore_has_no_duplicates_after_a_second_run() {
  install "$TOKEN\n" --domain acme.test
  rm "$WS/.mcp.json"
  install "$TOKEN\n" --domain acme.test
  assert_ok "second full install"
  install "" --domain acme.test
  assert_ok "update"
  assert_gitignore ".mcp.json" "is_mcp_*"
}

test_git_does_not_add_the_token() {
  git init -q "$WS"
  printf 'node_modules' > "$WS/.gitignore"
  install "$TOKEN\n" --domain acme.test
  assert_ok "install"
  echo "$TOKEN" > "$WS/is_mcp_saved"
  git -C "$WS" -c core.excludesFile=/dev/null add -A
  git -C "$WS" ls-files > "$CASE/added"
  echo ".gitignore" > "$CASE/want-added"
  assert_same "$CASE/want-added" "$CASE/added"
}

# A git hook in a linked worktree exports these; the suite's own git calls must
# not follow them into the repository being committed.
test_git_variables_from_a_hook_are_ignored() {
  local repo="$CASE/hooked"
  git init -q "$repo"
  echo "staged work" > "$repo/file"
  git -C "$repo" add file
  git -C "$repo" ls-files --stage > "$CASE/want-index"
  cp "$repo/.git/config" "$CASE/want-config"
  GIT_DIR="$repo/.git" GIT_INDEX_FILE="$repo/.git/index" \
    bash "$TESTS_DIR/run.sh" test_git_does_not_add_the_token > "$CASE/out" 2>&1
  STATUS=$?
  assert_ok "suite run from a hook"
  git -C "$repo" ls-files --stage > "$CASE/index"
  assert_same "$CASE/want-index" "$CASE/index"
  assert_same "$CASE/want-config" "$repo/.git/config"
}

test_update_leaves_the_config_unchanged() {
  # Not what the installer writes: odd spacing, CRLF and no final newline.
  printf '{ "mcpServers":\r\n\t{"other": {}} }' > "$WS/.mcp.json"
  cp "$WS/.mcp.json" "$CASE/before"
  mkdir -p "$(dirname "$SKILL")"
  echo "old skill" > "$SKILL"
  install "$TOKEN\n" --domain acme.test
  assert_ok "update"
  assert_same "$CASE/before" "$WS/.mcp.json"
  assert_same "$CASE/clone/SKILL.md" "$SKILL"
  assert_no_output "Paste your InboundSavvy MCP token"
}

test_skill_comes_from_the_clone() {
  install "$TOKEN\n" --domain acme.test
  assert_ok "install"
  assert_same "$CASE/clone/SKILL.md" "$SKILL"
  [ ! -e "$CASE/curl.log" ] || fail "called curl: $(cat "$CASE/curl.log")"
}

test_skill_is_downloaded_without_a_clone() {
  rm "$CASE/clone/SKILL.md"
  install "$TOKEN\n" --domain acme.test
  assert_ok "install"
  echo "-fsSL $RAW_SKILL_URL -o $SKILL" > "$CASE/want-curl"
  assert_same "$CASE/want-curl" "$CASE/curl.log"
  echo "skill from the network" > "$CASE/want-skill"
  assert_same "$CASE/want-skill" "$SKILL"
}

test_piped_install_asks_the_terminal() {
  piped_install -t --domain acme.test
  assert_ok "piped install"
  assert_config "inboundsavvy_acme.test"
  assert_gitignore ".mcp.json" "is_mcp_*"
  assert_output "Paste your InboundSavvy MCP token"
  assert_no_output "$TOKEN"
}

test_piped_install_without_a_terminal_is_refused() {
  piped_install --domain acme.test
  assert_refused "piped install, no terminal"
  assert_output "no terminal"
  assert_nothing_written "piped install, no terminal"
}

test_piped_update_needs_no_terminal() {
  echo '{}' > "$WS/.mcp.json"
  cp "$WS/.mcp.json" "$CASE/before"
  piped_install --domain acme.test
  assert_ok "piped update"
  assert_same "$CASE/before" "$WS/.mcp.json"
  [ -f "$SKILL" ] || fail "no skill installed"
}

# ----------------------------------------------------------------- runner

PASSED=0
FAILED=0

# A test that dies before its end leaves no "finished" file, and that is a failure.
run_one() {
  new_case "$1"
  "$1"
  : > "$CASE/finished"
}

report() {
  CASE="$ROOT/$MODE-$1"
  if [ -e "$CASE/finished" ] && [ ! -s "$CASE/failures" ]; then
    PASSED=$((PASSED + 1))
    echo "ok     $1 [$MODE]"
    return
  fi
  FAILED=$((FAILED + 1))
  echo "FAILED $1 [$MODE]"
  [ -e "$CASE/finished" ] || echo "    the test did not reach its end"
  sed 's/^/    /' "$CASE/failures"
  echo "    last output:"
  tail -n 5 "$CASE/out" | sed 's/^/    | /'
  echo ""
}

# Tests share nothing, so JOBS of them run at once. In batches: bash 3.2 has no
# `wait -n`.
run_all() {
  local name batch="" count=0
  for name in $TESTS; do
    run_one "$name" &
    batch="$batch $name"
    count=$((count + 1))
    if [ "$count" -eq "$JOBS" ]; then
      finish_batch "$batch"
      batch=""
      count=0
    fi
  done
  finish_batch "$batch"
}

finish_batch() {
  local name
  wait
  for name in $1; do report "$name"; done
}

ALL_TESTS="$(sed -n 's/^\(test_[a-z0-9_]*\)() {$/\1/p' "${BASH_SOURCE[0]}")"
TESTS="${*:-$ALL_TESTS}"
for name in $TESTS; do
  if ! printf '%s\n' "$ALL_TESTS" | grep -qxF "$name"; then
    echo "Error: no test named '$name'" >&2
    exit 2
  fi
done

MODE="bash"
RUNNER="$(command -v bash)"
run_all

MODE="bash-3.2"
LOCAL_BASH32=""
for candidate in /bin/bash /usr/local/bin/bash; do
  # shellcheck disable=SC2016
  if [ "$("$candidate" -c 'echo "${BASH_VERSION%.*}"' 2>/dev/null)" = "3.2" ]; then
    LOCAL_BASH32="$candidate"
    break
  fi
done
if [ -n "$LOCAL_BASH32" ]; then
  RUNNER="$LOCAL_BASH32"
  run_all
elif docker image inspect "$DOCKER_IMAGE" > /dev/null 2>&1 || docker pull -q "$DOCKER_IMAGE"; then
  RUNNER="docker"
  run_all
else
  FAILED=$((FAILED + 1))
  echo "FAILED bash_3_2_is_available"
  echo "    no local bash is 3.2 and the docker image $DOCKER_IMAGE cannot be had"
fi

echo ""
echo "$PASSED passed, $FAILED failed"
[ "$FAILED" -eq 0 ]
