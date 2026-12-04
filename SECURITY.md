# Security

This is a **public** repository of blue-team scripts and queries. It must not contain
anything that identifies where they are used.

## What never goes in

Employer or customer names, real accounts / addresses / hosts / IPs, tenant or workspace
IDs, alert or investigation exports, credentials (leaked ones and their hashes included),
live malware. Full list and placeholders: [`CLAUDE.md` §4](CLAUDE.md#4-sensitive-data-non-negotiable).

## Controls

| Risk | Control |
|---|---|
| Credentials pushed by anyone | GitHub secret scanning + push protection on the repo |
| Sensitive data pushed by Claude | `.claude/hooks/pii-guard.sh` blocks Claude's pushes, PRs and issues (patterns + local private-word list) |
| Exports and results committed by accident | `.gitignore`: `*.csv`, `*.xlsx`, `exports/`, `results/` |
| Credentials in scripts | Environment variables, prompts or `*.example` files only |

Commits made outside Claude are only covered by secret scanning, not by the hook.

## Found something?

Open an issue **without** the sensitive value (file and line are enough), or contact
kaywoz directly. If a credential was pushed: rotate it first, then clean up.
