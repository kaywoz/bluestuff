---
paths:
  - "powershell/**"
---

# PowerShell scripts

- **Runtime:** Windows PowerShell 5.1 unless the script says otherwise. Must also run on 7.
- **StrictMode:** scripts use `Set-StrictMode -Version Latest`. Wrap anything that gets
  `.Count` or indexing in `@()`, including `if`/`foreach` results assigned to a variable.
- **Help:** comment-based help with `.SYNOPSIS`, `.PARAMETER` per parameter and at least
  one `.EXAMPLE`. Link a runbook in `docs/use-cases/` with `.LINK` where one exists.
- **Read-only by default.** A script that changes anything (AD, Entra, endpoints) says so
  in `.SYNOPSIS` and supports `-WhatIf` (`SupportsShouldProcess`).
- **Credentials:** `Get-Credential`, `Read-Host -AsSecureString` or environment
  variables. Never a literal.
- **No payloads.** Red-team / detection-test payloads belong in kaywoz/redstuff, not here.
  `archive/payloads/` only holds old ones until they move; never add to it.
- **Input/output:** treat input exports and result CSVs as sensitive. Never copy a free-text
  input cell to the output unchanged; extract only what's needed. Default output goes
  next to the input, never into the repo.
- **Examples** use `contoso.com` placeholders only.
- No PowerShell in the session? Say the script is untested and give kaywoz the exact
  command to check it.
