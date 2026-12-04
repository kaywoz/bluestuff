# MISTAKES.md

A running log of mistakes made while planning, building or PR'ing changes to this
repo: wrong assumptions, misread requirements, scripts that failed for kaywoz,
anything kaywoz had to correct. Read this file in full before starting new work.
Add a new entry any time something turns out to have been based on a
misunderstanding.

## Entry format

```markdown
### YYYY-MM-DD — <area/slug>

- **Trigger:** wrong assumption / script failed / CI failed / misunderstood request / PR rejected
- **What happened:** one or two sentences, factual, no editorializing
- **Root cause:** why it happened
- **Fix applied:** what was changed to correct it
- **Rule going forward:** one concrete, checkable rule
```

Keep entries short and specific. Never quote the sensitive value itself (CLAUDE.md §4).

---

### 2026-12-04 — powershell (StrictMode on 5.1)

- **Trigger:** script failed
- **What happened:** `check-upn-status-from-csv.ps1` stopped with `The property 'Count' cannot be found on this object` on kaywoz's machine.
- **Root cause:** written for PowerShell 7 and never run on 5.1. Under `Set-StrictMode -Version Latest`, 5.1 has no `.Count` on a single value or `$null`.
- **Fix applied:** every counted pipeline result wrapped in `@()`.
- **Rule going forward:** scripts target Windows PowerShell 5.1; anything that gets `.Count` is wrapped in `@()`.

### 2026-12-04 — powershell (input copied into output)

- **Trigger:** wrong assumption
- **What happened:** the first run on a SOCRadar export marked every row `InvalidFormat` and wrote the whole alert text, plaintext passwords included, into the result CSV.
- **Root cause:** assumed the export had a clean UPN column; the real export wasn't looked at before the script was written.
- **Fix applied:** addresses are extracted from free text; only the address goes into the output. kaywoz deleted the old result file.
- **Rule going forward:** never copy an input cell to the output unchanged when the input can be free text; ask for the export's column layout (not its data) first.

### 2026-12-04 — git (unstaged edits after git mv)

- **Trigger:** caught by a hook
- **What happened:** after moving the use case with `git mv`, the link updates made with `sed` weren't staged, so the commit had broken links. The stop hook reported uncommitted changes.
- **Root cause:** `git commit` without `-a` after `git mv`; `git status` wasn't checked after the commit.
- **Fix applied:** follow-up commit with the link updates.
- **Rule going forward:** run `git status --short` after every commit; it must be empty.

### 2026-12-04 — docs (use case written as a blog post)

- **Trigger:** misunderstood request
- **What happened:** the first use case in `docs/use-cases/` was about 150 lines of background and story. kaywoz asked for it shorter.
- **Root cause:** no length or format rule for repo docs; the story belonged in the blog.
- **Fix applied:** cut to a 36-line runbook; the story went into the blog post.
- **Rule going forward:** `docs/use-cases/` files are runbooks of about 40 lines at most (`.claude/rules/docs.md`).

### 2026-12-04 — chat (reply style)

- **Trigger:** misunderstood request
- **What happened:** replies in the first session used a conversational, tutorial style instead of kaywoz's reply format.
- **Root cause:** the rules in kaywoz/home0ps `CLAUDE.md` §9 ("applies to all projects") weren't in this repo, so they weren't loaded.
- **Fix applied:** style rules in `CLAUDE.md` §8, synced from kaywoz/.github `claude/writing-style.md`.
- **Rule going forward:** follow `CLAUDE.md` §8 for every reply and every piece of GitHub text.

### 2026-12-04 — screenshots (partial redaction)

- **Trigger:** wrong assumption (caught before publishing)
- **What happened:** a redacted SOCRadar screenshot for the blog still showed the first password character, the last character of the leaked domain and of a hash.
- **Root cause:** redaction boxes drawn by hand, a few pixels short.
- **Fix applied:** boxes widened before the image was published.
- **Rule going forward:** before using any redacted image, check every box edge for partly visible characters.

### 2026-12-04 — commands (gh secret set without a permission check)

- **Trigger:** command failed for kaywoz
- **What happened:** the handed-over `gh secret set CLAUDE_SYNC_TOKEN -R kaywoz/.github` failed with `HTTP 403: Resource not accessible by personal access token` on `actions/secrets/public-key`.
- **Root cause:** the command wasn't checked against the token kaywoz's `gh` uses (a fine-grained PAT without Secrets access on that repo). Same lesson as kaywoz/home0ps `CLAUDE.md` §5 (probe a `gh` command before handing it over).
- **Fix applied:** gave the web click path instead, plus the exact permission a token needs for the CLI route.
- **Rule going forward:** a `gh` command handed to kaywoz names the token permission it needs, and offers the web click path when the session can't probe kaywoz's own token.
