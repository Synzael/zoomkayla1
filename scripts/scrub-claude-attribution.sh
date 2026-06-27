#!/usr/bin/env bash
#
# scrub-claude-attribution.sh
#
# Rewrites a Git repository's history to remove all "Claude" attribution added
# by Claude Code:
#
#   1. Trailer line:  "Co-Authored-By: Claude <noreply@anthropic.com>"
#                     (capitalization may vary, e.g. "Co-authored-by")
#   2. Trailer line:  "🤖 Generated with [Claude Code](https://claude.com/claude-code)"
#                     (the leading emoji may be absent)
#   3. Author/Committer identity set to Claude (name "Claude" or email
#      "noreply@anthropic.com") is reset to the identity you configure below.
#
# ---------------------------------------------------------------------------
# TOOL CHOICE: git filter-repo vs git filter-branch
# ---------------------------------------------------------------------------
# This script PREFERS `git filter-repo`, the modern, officially recommended
# history-rewriting tool. It is fast, correct, and hard to misuse.
#
# If filter-repo is not installed, you can either install it
# (`pip install git-filter-repo`) or pass `--use-filter-branch` to fall back to
# git's built-in `git filter-branch`.
#
# TRADEOFF: `git filter-branch` ships with git so it needs no install, but it is
# DRAMATICALLY slower (it forks a shell per commit), is easy to get subtly
# wrong, and is officially discouraged by the git project. Use it only where you
# genuinely cannot install filter-repo. The end result here is equivalent.
# ---------------------------------------------------------------------------

set -euo pipefail

# ===========================================================================
# CONFIG — edit these, or override via environment variables.
#   SCRUB_NEW_NAME / SCRUB_NEW_EMAIL
# ===========================================================================
NEW_NAME="${SCRUB_NEW_NAME:-Matthew Baker}"
NEW_EMAIL="${SCRUB_NEW_EMAIL:-matthew2c4u@gmail.com}"

# Identity that marks a commit as authored/committed by Claude.
CLAUDE_EMAIL="noreply@anthropic.com"
CLAUDE_NAME="Claude"

# ===========================================================================
# Pretty output helpers
# ===========================================================================
if [ -t 1 ]; then
  BOLD=$'\033[1m'; RED=$'\033[31m'; GREEN=$'\033[32m'; YELLOW=$'\033[33m'; RESET=$'\033[0m'
else
  BOLD=""; RED=""; GREEN=""; YELLOW=""; RESET=""
fi
info()  { printf '%s\n' "$*"; }
ok()    { printf '%s%s%s\n' "$GREEN" "$*" "$RESET"; }
warn()  { printf '%s%s%s\n' "$YELLOW" "$*" "$RESET"; }
err()   { printf '%s%s%s\n' "$RED" "$*" "$RESET" >&2; }
die()   { err "ERROR: $*"; exit 1; }

usage() {
  cat <<EOF
${BOLD}scrub-claude-attribution.sh${RESET} — remove Claude attribution from Git history

Usage: $0 [options]

Options:
  --dry-run            Report how many commits would change; make NO changes.
  --use-filter-branch  Use git filter-branch instead of git filter-repo.
  --yes                Skip the interactive confirmation prompt.
  -h, --help           Show this help.

Identity used to replace Claude as author/committer (edit in script or export):
  SCRUB_NEW_NAME   = "${NEW_NAME}"
  SCRUB_NEW_EMAIL  = "${NEW_EMAIL}"
EOF
}

# ===========================================================================
# Arg parsing
# ===========================================================================
DRY_RUN=0
USE_FILTER_BRANCH=0
ASSUME_YES=0
while [ $# -gt 0 ]; do
  case "$1" in
    --dry-run)           DRY_RUN=1 ;;
    --use-filter-branch) USE_FILTER_BRANCH=1 ;;
    --yes|-y)            ASSUME_YES=1 ;;
    -h|--help)           usage; exit 0 ;;
    *) die "Unknown option: $1 (try --help)" ;;
  esac
  shift
done

# ===========================================================================
# Sanity checks
# ===========================================================================
command -v git >/dev/null 2>&1 || die "git is not installed."
git rev-parse --is-inside-work-tree >/dev/null 2>&1 || die "Not inside a git repository."

REPO_TOP="$(git rev-parse --show-toplevel)"
REPO_NAME="$(basename "$REPO_TOP")"
cd "$REPO_TOP"

# ===========================================================================
# DRY RUN — count affected commits, change nothing.
# ===========================================================================
count_lines() { if [ -z "${1:-}" ]; then echo 0; else printf '%s\n' "$1" | wc -l | tr -d ' '; fi; }

if [ "$DRY_RUN" -eq 1 ]; then
  info "${BOLD}Dry run — scanning history, no changes will be made.${RESET}"
  info ""

  # Commits whose message carries a Claude trailer (case-insensitive).
  trailer_commits="$(git log --all -i \
      --grep="$CLAUDE_EMAIL" \
      --grep='claude.com/claude-code' \
      --grep='Co-authored-by: Claude' \
      --format='%H' 2>/dev/null | sort -u || true)"

  # Commits authored by Claude.
  author_commits="$( { git log --all --author="$CLAUDE_EMAIL" --format='%H' 2>/dev/null; \
                       git log --all --author="$CLAUDE_NAME"  --format='%H' 2>/dev/null; } \
                     | sort -u || true)"

  # Commits committed by Claude.
  committer_commits="$( { git log --all --committer="$CLAUDE_EMAIL" --format='%H' 2>/dev/null; \
                          git log --all --committer="$CLAUDE_NAME"  --format='%H' 2>/dev/null; } \
                        | sort -u || true)"

  # awk 'NF' drops blank lines and always exits 0 (grep -v would exit 1 on no
  # matches and trip `set -e` when the repo has no Claude commits).
  total="$( { printf '%s\n' "$trailer_commits"; \
              printf '%s\n' "$author_commits"; \
              printf '%s\n' "$committer_commits"; } \
            | awk 'NF' | sort -u | wc -l | tr -d ' ')"

  info "Commits with Claude trailer lines : $(count_lines "$trailer_commits")"
  info "Commits authored by Claude        : $(count_lines "$author_commits")"
  info "Commits committed by Claude       : $(count_lines "$committer_commits")"
  info "${BOLD}Total unique commits affected     : ${total}${RESET}"
  info ""
  info "Re-run without --dry-run to rewrite history."
  exit 0
fi

# ===========================================================================
# Refuse to run on a dirty working tree.
# ===========================================================================
if [ -n "$(git status --porcelain)" ]; then
  die "Working tree is dirty. Commit, stash, or discard changes before rewriting history."
fi

# ===========================================================================
# Choose the engine.
# ===========================================================================
HAS_FILTER_REPO=0
if command -v git-filter-repo >/dev/null 2>&1; then
  HAS_FILTER_REPO=1
fi

if [ "$USE_FILTER_BRANCH" -eq 0 ] && [ "$HAS_FILTER_REPO" -eq 0 ]; then
  err "git filter-repo is not installed."
  info ""
  info "Install it (recommended):"
  info "    ${BOLD}pip install git-filter-repo${RESET}"
  info "  or:"
  info "    ${BOLD}brew install git-filter-repo${RESET}    # macOS"
  info "    ${BOLD}apt install git-filter-repo${RESET}     # Debian/Ubuntu"
  info ""
  info "Or, to use git's built-in (slower, discouraged) fallback, re-run with:"
  info "    ${BOLD}$0 --use-filter-branch${RESET}"
  exit 1
fi

ENGINE="git filter-repo"
[ "$USE_FILTER_BRANCH" -eq 1 ] && ENGINE="git filter-branch (fallback)"

# ===========================================================================
# Loud warning + confirmation.
# ===========================================================================
warn "============================================================"
warn " WARNING: This REWRITES your Git history."
warn "============================================================"
info " Repository : ${REPO_TOP}"
info " Engine     : ${ENGINE}"
info " New identity: ${NEW_NAME} <${NEW_EMAIL}>"
info ""
warn " Every commit hash will change. This is a force-push operation."
warn " Collaborators will need to RE-CLONE or hard-reset their copies;"
warn " any open PRs/branches based on the old history will break."
warn "============================================================"
info ""

if [ "$ASSUME_YES" -eq 0 ]; then
  printf "Type 'yes' to continue: "
  read -r reply
  [ "$reply" = "yes" ] || die "Aborted."
fi

# ===========================================================================
# Full backup BEFORE touching anything.
# ===========================================================================
BACKUP_DIR="${REPO_TOP}/../${REPO_NAME}-backup-$(date +%Y%m%d-%H%M%S).git"
info ""
info "Creating full backup (mirror clone)..."
git clone --mirror "$REPO_TOP" "$BACKUP_DIR" >/dev/null 2>&1
BACKUP_DIR="$(cd "$BACKUP_DIR" && pwd)"
ok "Backup created: ${BACKUP_DIR}"
info "  Restore with: git clone \"${BACKUP_DIR}\" restored-repo"
info ""

# Remember the origin URL — git filter-repo intentionally drops 'origin'.
ORIGIN_URL="$(git remote get-url origin 2>/dev/null || true)"

# ===========================================================================
# Rewrite — git filter-repo path.
# ===========================================================================
if [ "$USE_FILTER_BRANCH" -eq 0 ]; then
  # Single commit-callback handles BOTH message stripping and identity reset.
  # Values are read from the environment to avoid any shell-quoting injection.
  read -r -d '' COMMIT_CALLBACK <<'PYEOF' || true
import os, re

new_name  = os.environ['SCRUB_NEW_NAME'].encode('utf-8')
new_email = os.environ['SCRUB_NEW_EMAIL'].encode('utf-8')

# --- Strip Claude trailer lines from the message ---
text = commit.message.decode('utf-8', 'surrogateescape')
out = []
for line in text.split('\n'):
    l = line.strip().lower()
    # Co-authored-by Claude (only Claude's; leave real co-authors alone)
    if l.startswith('co-authored-by:') and ('noreply@anthropic.com' in l or re.search(r'\bclaude\b', l)):
        continue
    # "Generated with [Claude Code](...)" with or without the leading emoji
    if 'generated with' in l and 'claude code' in l:
        continue
    if l.startswith('\U0001f916') and 'claude' in l:
        continue
    out.append(line)

# Drop any now-empty trailing blank lines.
while out and out[-1].strip() == '':
    out.pop()

new = '\n'.join(out)
if new and not new.endswith('\n'):
    new += '\n'
commit.message = new.encode('utf-8', 'surrogateescape')

# --- Reset Claude author/committer identity ---
if commit.author_email.lower() == b'noreply@anthropic.com' or commit.author_name.lower() == b'claude':
    commit.author_name = new_name
    commit.author_email = new_email
if commit.committer_email.lower() == b'noreply@anthropic.com' or commit.committer_name.lower() == b'claude':
    commit.committer_name = new_name
    commit.committer_email = new_email
PYEOF

  info "Rewriting history with git filter-repo..."
  SCRUB_NEW_NAME="$NEW_NAME" SCRUB_NEW_EMAIL="$NEW_EMAIL" \
    git filter-repo --force --commit-callback "$COMMIT_CALLBACK"

# ===========================================================================
# Rewrite — git filter-branch fallback.
# ===========================================================================
else
  # Message stripping lives in a temp Python script (same logic as above).
  STRIP_SCRIPT="$(mktemp -t strip_claude_XXXXXX.py)"
  trap 'rm -f "$STRIP_SCRIPT"' EXIT
  cat >"$STRIP_SCRIPT" <<'PYEOF'
import sys, re
text = sys.stdin.buffer.read().decode('utf-8', 'surrogateescape')
out = []
for line in text.split('\n'):
    l = line.strip().lower()
    if l.startswith('co-authored-by:') and ('noreply@anthropic.com' in l or re.search(r'\bclaude\b', l)):
        continue
    if 'generated with' in l and 'claude code' in l:
        continue
    if l.startswith('\U0001f916') and 'claude' in l:
        continue
    out.append(line)
while out and out[-1].strip() == '':
    out.pop()
new = '\n'.join(out)
if new and not new.endswith('\n'):
    new += '\n'
sys.stdout.buffer.write(new.encode('utf-8', 'surrogateescape'))
PYEOF

  # Identity reset is done via env-filter; export the new identity + markers
  # so the per-commit subshells can see them.
  export NEW_NAME NEW_EMAIL CLAUDE_EMAIL CLAUDE_NAME

  info "Rewriting history with git filter-branch (this may take a while)..."
  FILTER_BRANCH_SQUELCH_WARNING=1 git filter-branch -f \
    --msg-filter "python3 '$STRIP_SCRIPT'" \
    --env-filter '
      if [ "$GIT_AUTHOR_EMAIL" = "$CLAUDE_EMAIL" ] || [ "$GIT_AUTHOR_NAME" = "$CLAUDE_NAME" ]; then
        GIT_AUTHOR_NAME="$NEW_NAME"; GIT_AUTHOR_EMAIL="$NEW_EMAIL"
        export GIT_AUTHOR_NAME GIT_AUTHOR_EMAIL
      fi
      if [ "$GIT_COMMITTER_EMAIL" = "$CLAUDE_EMAIL" ] || [ "$GIT_COMMITTER_NAME" = "$CLAUDE_NAME" ]; then
        GIT_COMMITTER_NAME="$NEW_NAME"; GIT_COMMITTER_EMAIL="$NEW_EMAIL"
        export GIT_COMMITTER_NAME GIT_COMMITTER_EMAIL
      fi
    ' \
    --tag-name-filter cat -- --all

  warn "Note: filter-branch left original refs under refs/original/ as a safety net."
  warn "Once you've verified the result, clear them with:"
  warn "    git for-each-ref --format='%(refname)' refs/original/ | xargs -n1 git update-ref -d"
fi

# Re-add origin if filter-repo removed it.
if [ -n "$ORIGIN_URL" ] && ! git remote get-url origin >/dev/null 2>&1; then
  git remote add origin "$ORIGIN_URL"
  info "Re-added 'origin' remote: ${ORIGIN_URL}"
fi

# ===========================================================================
# Done.
# ===========================================================================
info ""
ok "History rewritten successfully."
info ""
info "${BOLD}Verify${RESET} the result before pushing, e.g.:"
info "    git log --format='%an <%ae> | %cn <%ce>%n%B'"
info ""
info "${BOLD}Backup${RESET} is at: ${BACKUP_DIR}"
info ""
warn "This is NOT pushed. When you are satisfied, force-push with:"
info "    ${BOLD}git push --force-with-lease --all${RESET}"
info "    ${BOLD}git push --force-with-lease --tags${RESET}"
info ""
warn "After pushing, tell every collaborator to re-clone or hard-reset —"
warn "their old clones still contain the Claude attribution and old hashes."
