# bluestuff

Blue-team scripts and queries: hunting, incident response and identity checks.
Generic on purpose: nothing here belongs to a specific environment.

| Folder | What's in it |
|---|---|
| `powershell/` | AD / Entra, MDE, Sentinel and IR scripts |
| `query/kql/`, `query/spl/` | Hunting and reporting queries |
| `shell/` | Linux / forensics pipeline scripts (dftimewolf) |
| `docs/use-cases/` | Short runbooks for how a script is used |
| `other/` | ATT&CK Navigator layers, Attack Flow files, auditd rules, samples |
| `archive/` | Not maintained. Old red-team payloads waiting to move to [redstuff](https://github.com/kaywoz/redstuff) |

Use cases:

- [SOCRadar leaked-credential triage](docs/use-cases/socradar-leaked-credential-triage.md): which leaked accounts are still enabled in AD / Entra.

Contributing with Claude: see [`CLAUDE.md`](CLAUDE.md), [`MISTAKES.md`](MISTAKES.md)
and [`SECURITY.md`](SECURITY.md).
