# bluestuff

Blue-team scripts and queries for hunting, incident response and identity checks.
Generic on purpose: nothing here belongs to a specific environment. Offensive tooling
lives in a separate repo (kaywoz/redstuff), never here.

## Layout

| Folder | What's in it |
|---|---|
| `powershell/` | AD / Entra, MDE, Sentinel and IR scripts |
| `query/kql/` | KQL hunting and reporting queries (Defender XDR advanced hunting, Sentinel) |
| `query/spl/` | Splunk SPL queries |
| `shell/` | Linux / forensics pipeline scripts (dftimewolf) |
| `docs/use-cases/` | Short runbooks for how a script is used |
| `other/` | ATT&CK Navigator layers, Attack Flow files, auditd rules, a CyberChef regex, WSL config, EICAR sample and a MalwareBazaar pull script |

## Use cases

- [SOCRadar leaked-credential triage](docs/use-cases/socradar-leaked-credential-triage.md): which leaked accounts are still enabled in AD / Entra.

## Using it

- **Queries:** every `.kql` file starts with a header saying what it finds, the tables it
  needs, where it runs and which values to change. Each of those values is marked
  `// change this` in the query.
- **PowerShell:** written for Windows PowerShell 5.1. Credentials come from prompts,
  environment variables or `*.example` files, never from a committed value.
- **Placeholders:** `contoso.com`, `jane.doe@contoso.com`, `DEVICE01`,
  `00000000-0000-0000-0000-000000000000`. Replace them with your own values when you
  run something; don't commit the result.
- **Exports and results** (`*.csv`, `*.xlsx`, `exports/`, `results/`) are git-ignored and
  stay local.

## Contributing

Sensitive-data rules and controls: [`SECURITY.md`](SECURITY.md). Working with Claude:
[`CLAUDE.md`](CLAUDE.md) and [`MISTAKES.md`](MISTAKES.md).

## License

[GPL-3.0](LICENSE)
