#!/usr/bin/env bash
# pii-guard.sh -- Claude Code PreToolUse hook for bluestuff (CLAUDE.md §4).
# Ported from kaywoz/home0ps .claude/hooks/pii-guard.sh.
#
# Blocks a tool call (exit 2, reason on stderr) when what it would publish contains:
#   - an email address outside the placeholder domains (contoso, fabrikam, example, noreply)
#   - a tenant / subscription / workspace ID (GUID on a line naming one; the all-zero GUID is fine)
#   - a credential value (password/pass/secret/token/apikey = value, or a password hash)
#   - a vendor portal URL with an org ID (e.g. SOCRadar /company/<id>)
#   - a device name (a word ending in -y)
#   - a word from the local private list
# Checked:
#   - Bash `git push`: added lines and messages of every commit being pushed
#   - Bash `gh pr ...`, `gh issue ...` and `gh api` calls to pulls/issues/comments:
#     the command text plus any file passed as -F body=@FILE / --input FILE
#   - GitHub MCP writes (matcher in .claude/settings.json): the tool input
# Not checked in pushed diffs: MISTAKES.md (entries quote what went wrong) and this file.
#
# Private words (employer and customer names, real names, work domains) never go into
# git. They come from `git config user.name/user.email` and, if present, one per line
# from ${XDG_CONFIG_HOME:-$HOME/.config}/bluestuff/private-words.
#
# Portable to macOS (bash 3.2, BSD grep/sed). Any internal error blocks the call
# (fail closed). Usage: hook reads JSON on stdin; --self-test runs tests.

set -Euo pipefail
trap 'echo "pii-guard: internal error on line $LINENO; blocked to be safe. Ask kaywoz." >&2; exit 2' ERR

DEVICE_RE='(^|[^A-Za-z0-9_-])[A-Za-z0-9][A-Za-z0-9-]*[A-Za-z0-9]-y([^A-Za-z0-9_-]|$)'
EMAIL_RE='[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}'
GUID_RE='[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}'
ID_CONTEXT_RE='(tenant|subscription|workspace|directory|customer)[ _-]?(id)?'
# key = value / key: value, where the value is not a placeholder, variable or prompt.
CRED_RE='(^|[^A-Za-z0-9_])(password|passwd|pass|pwd|secret|client_secret|token|api[_-]?key)"?[[:space:]]*[:=][[:space:]]*"?[^[:space:]"$<{(%*`#][^[:space:]"]{3,}'
CRED_OK_RE='(Read-Host|Get-Credential|ConvertTo-SecureString|rclone obscure|example|placeholder|redacted|changeme|xxxx|\*\*\*)'
HASH_RE='(NTLM|SHA-?256|SHA-?1|MD5)[[:space:]]*(Hash)?[[:space:]]*:[[:space:]]*[0-9A-Fa-f]{32,}'
VENDOR_RE='(socradar\.com/company/[0-9]+|portal\.azure\.com/#@[A-Za-z0-9.-]+)'

private_words() {
  local f="${XDG_CONFIG_HOME:-$HOME/.config}/bluestuff/private-words"
  {
    git config --get user.name 2>/dev/null || true
    git config --get user.email 2>/dev/null || true
    if [ -f "$f" ]; then cat "$f"; fi
  } | sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//' \
    | grep -viE '^(kaywoz|claude.*|github-actions.*|.*noreply.*)$' \
    | awk 'length($0) >= 3' || true
}

# Remove what is allowed everywhere: placeholder, noreply and git addresses.
strip_allowed() {
  sed -E \
    -e 's/[A-Za-z0-9._%+-]*noreply[A-Za-z0-9._%+-]*@[A-Za-z0-9.-]+//g' \
    -e 's/[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]*noreply[A-Za-z0-9.-]*//g' \
    -e 's/[A-Za-z0-9._%+-]+@([A-Za-z0-9-]+\.)*(contoso|fabrikam|example)\.(com|org|net|local)//g' \
    -e 's/git@github\.com//g'
}

# check TEXT -> prints reasons, one per line; empty output = clean.
check() {
  local text clean hit w
  text="$1"
  clean="$(printf '%s\n' "$text" | strip_allowed)"
  hit="$(printf '%s\n' "$clean" | grep -oE "$DEVICE_RE" | sed -E 's/^[^A-Za-z0-9]//; s/[^A-Za-z0-9]$//' | head -3 | tr '\n' ' ' || true)"
  if [ -n "$hit" ]; then echo "device name (word ending in -y): $hit"; fi
  hit="$(printf '%s\n' "$clean" | grep -oE "$EMAIL_RE" | head -3 | tr '\n' ' ' || true)"
  if [ -n "$hit" ]; then echo "email address: $hit"; fi
  if printf '%s\n' "$clean" | grep -iE "$ID_CONTEXT_RE" | grep -E "$GUID_RE" \
      | grep -vE '00000000-0000-0000-0000-000000000000' >/dev/null; then
    echo "tenant/subscription/workspace ID (GUID next to one of those words)"
  fi
  if printf '%s\n' "$clean" | grep -iE "$CRED_RE" | grep -viE "$CRED_OK_RE" >/dev/null; then
    echo "credential value (password/secret/token = value)"
  fi
  if printf '%s\n' "$clean" | grep -iE "$HASH_RE" >/dev/null; then
    echo "password hash"
  fi
  if printf '%s\n' "$clean" | grep -iE "$VENDOR_RE" >/dev/null; then
    echo "vendor portal URL with an org ID"
  fi
  while IFS= read -r w; do
    [ -z "$w" ] && continue
    if printf '%s\n' "$text" | grep -iF -- "$w" >/dev/null; then
      echo "a word from the private list (not shown)"
      break
    fi
  done <<EOF
$(private_words)
EOF
}

# Text published by `git push`: added lines (except MISTAKES.md and this hook) plus
# commit messages, for commits not yet on the remote.
push_text() {
  local dir="$1" range
  if git -C "$dir" rev-parse --abbrev-ref '@{u}' >/dev/null 2>&1; then
    range='@{u}..HEAD'
  else
    range='origin/main..HEAD'
  fi
  git -C "$dir" log --format='%B' "$range"
  git -C "$dir" log -p --format='' "$range" -- . ':(exclude)MISTAKES.md' ':(exclude).claude/hooks/pii-guard.sh' \
    | grep -E '^\+' | grep -vE '^\+\+\+ ' || true
}

# Files a gh command sends as a body: -F body=@FILE, -F x=@FILE, --input FILE.
gh_files() {
  local cmd="$1" dir="$2" f
  printf '%s\n' "$cmd" | grep -oE '(=@|--input[[:space:]]+)[^[:space:]"\\]+' \
    | sed -E 's/^(=@|--input[[:space:]]+)//' | while IFS= read -r f; do
      [ -z "$f" ] && continue
      case "$f" in /*) ;; *) f="$dir/$f" ;; esac
      if [ -f "$f" ]; then cat "$f"; else echo "pii-guard: unreadable body file"; fi
    done
}

block() {
  {
    echo "pii-guard blocked this call (CLAUDE.md §4, no sensitive data in a public repo):"
    printf '%s\n' "$1" | sed 's/^/  - /'
    echo "Remove it and retry. If it is a false positive, stop and ask kaywoz."
  } >&2
  exit 2
}

run_hook() {
  local input tool body cmd dir cwd reasons
  input="$(cat)"
  tool="$(printf '%s' "$input" | grep -oE '"tool_name"[[:space:]]*:[[:space:]]*"[^"]*"' | head -1 | sed -E 's/.*"([^"]*)"$/\1/' || true)"
  cwd="$(printf '%s' "$input" | grep -oE '"cwd"[[:space:]]*:[[:space:]]*"[^"]*"' | head -1 | sed -E 's/.*"([^"]*)"$/\1/' || true)"
  # Drop session fields that hold local paths (home folder = account name).
  body="$(printf '%s' "$input" | sed -E \
    -e 's/"(cwd|transcript_path|session_id|permission_mode|tool_use_id)"[[:space:]]*:[[:space:]]*"[^"]*"//g')"

  if [ "$tool" = "Bash" ]; then
    cmd="$body"
    if printf '%s' "$cmd" | grep -E '(^|[^A-Za-z0-9_-])gh[[:space:]]+((pr|issue)[[:space:]]|api[[:space:]].*(pulls|issues|comments))' >/dev/null; then
      reasons="$(check "$cmd
$(gh_files "$cmd" "${cwd:-.}")")"
      [ -n "$reasons" ] && block "$reasons"
    fi
    if printf '%s' "$cmd" | grep -E '(^|[^A-Za-z0-9_-])git([[:space:]]+-C[[:space:]]+[^[:space:]]+)?([[:space:]]+-c[[:space:]]+[^[:space:]]+)*[[:space:]]+push([[:space:]]|"|$)' >/dev/null; then
      dir="$(printf '%s' "$cmd" | grep -oE '(cd|git[[:space:]]+-C)[[:space:]]+[^[:space:];&|"]+' | head -1 | sed -E 's/^(cd|git[[:space:]]+-C)[[:space:]]+//' || true)"
      dir="${dir/#\~/$HOME}"
      [ -z "$dir" ] && dir="$cwd"
      if [ -z "$dir" ] || ! git -C "$dir" rev-parse --git-dir >/dev/null 2>&1; then
        block "can't find the repository for this git push; run it as 'cd REPO && git push ...'"
      fi
      reasons="$(check "$(push_text "$dir")")"
      [ -n "$reasons" ] && block "$reasons"
    fi
    exit 0
  fi

  # Any other tool routed here by the matcher (GitHub MCP writes).
  reasons="$(check "$body")"
  [ -n "$reasons" ] && block "$reasons"
  exit 0
}

self_test() {
  local fails=0 out tmp D M G P H
  # Test values are assembled at runtime so this file never contains them.
  D="fake""-y"; M="someone@mailhost"".test"; G="1b2c3d4e-1111-2222-3333-""444455556666"
  P="pass""word: hunter""2hunter2"; H="NTLM Hash: ""0123456789abcdef0123456789abcdef"
  t() { # expect(block|pass) name text
    out="$(check "$3")"
    if { [ "$1" = block ] && [ -n "$out" ]; } || { [ "$1" = pass ] && [ -z "$out" ]; }; then
      echo "ok   $2"
    else
      echo "FAIL $2 -> got: ${out:-clean}"; fails=$((fails + 1))
    fi
  }
  export XDG_CONFIG_HOME; XDG_CONFIG_HOME="$(mktemp -d)"
  mkdir -p "$XDG_CONFIG_HOME/bluestuff"
  printf 'Testy Corp\n' >"$XDG_CONFIG_HOME/bluestuff/private-words"

  t block "device name"                "moved the stack to $D today"
  t pass  "apt-get -y flag"            'apt-get install -y curl'
  t block "email"                      "contact $M"
  t pass  "contoso address"            'jane.doe@contoso.com and ops@sub.contoso.com'
  t pass  "example address"            'user@example.com'
  t pass  "noreply attribution"        'Co-Authored-By: Claude <noreply@anthropic.com>'
  t pass  "git remote"                 'git@github.com:kaywoz/bluestuff.git'
  t block "tenant id"                  "Connected to tenant $G"
  t pass  "zero tenant id"             'tenantId 00000000-0000-0000-0000-000000000000'
  t pass  "ASR rule GUID"              "| where ActionType == 'AsrBlocked' and RuleId == '$G'"
  t block "password value"             "$P"
  t block "rclone pass"                'pass = s3cr3tValue99'
  t pass  "rclone pass from env"       'pass = $(rclone obscure "$RCLONE_SFTP_PASS")'
  t pass  "rclone placeholder"         'pass = <rclone obscure output>'
  t pass  "PowerShell prompt"          '$pass = Read-Host -AsSecureString'
  t pass  "rule text"                  'never commit `Password:` lines or hashes'
  t block "password hash"              "$H"
  t block "vendor org URL"             'https://platform.socradar.com/company/12345/dark-web'
  t pass  "vendor name"                'SOCRadar alarm export'
  t block "private word"               'triage for testy corp'
  t pass  "maintainer handle"          'kaywoz merged it'

  # git push: temporary repo with a remote, one clean and one dirty commit.
  tmp="$(mktemp -d)"
  (
    cd "$tmp" && git init -q -b main remote.git --bare && git init -q -b main work && cd work &&
    git config user.name kaywoz && git config user.email kaywoz@users.noreply.github.com &&
    git remote add origin ../remote.git &&
    echo base >f && git add f && git commit -qm base && git push -q origin main &&
    echo "- quoted $M in an entry" >MISTAKES.md && git add -A && git commit -qm "mistakes entry"
  ) >/dev/null 2>&1
  if printf '{"tool_name":"Bash","tool_input":{"command":"cd %s/work && git push origin main"}}' "$tmp" \
      | (run_hook) 2>/dev/null; then echo "ok   push: MISTAKES.md exempt"
  else echo "FAIL push: MISTAKES.md exempt"; fails=$((fails + 1)); fi
  ( cd "$tmp/work" && echo "tenant: $G" >notes.md && git add -A && git commit -qm notes ) >/dev/null 2>&1
  if printf '{"tool_name":"Bash","tool_input":{"command":"cd %s/work && git push origin main"}}' "$tmp" \
      | (run_hook) 2>/dev/null; then echo "FAIL push: tenant id blocked"; fails=$((fails + 1))
  else echo "ok   push: tenant id blocked"; fi
  echo "see $M" >"$tmp/body.md"
  if printf '{"tool_name":"Bash","tool_input":{"command":"gh api repos/x/y/pulls -F body=@%s/body.md"}}' "$tmp" \
      | (run_hook) 2>/dev/null; then echo "FAIL gh api body file blocked"; fails=$((fails + 1))
  else echo "ok   gh api body file blocked"; fi
  if printf "{\"tool_name\":\"mcp__github__create_pull_request\",\"tool_input\":{\"title\":\"move $D\"}}" \
      | (run_hook) 2>/dev/null; then echo "FAIL MCP PR title blocked"; fails=$((fails + 1))
  else echo "ok   MCP PR title blocked"; fi
  if printf '{"tool_name":"Bash","tool_input":{"command":"ls -la"}}' | (run_hook) 2>/dev/null; then
    echo "ok   unrelated Bash call passes"
  else echo "FAIL unrelated Bash call passes"; fails=$((fails + 1)); fi
  rm -rf "$tmp" "$XDG_CONFIG_HOME"

  echo "$fails failure(s)"
  [ "$fails" -eq 0 ]
}

if [ "${1:-}" = "--self-test" ]; then
  trap - ERR
  set +e
  self_test
  exit $?
fi
run_hook
