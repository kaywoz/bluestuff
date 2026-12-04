---
paths:
  - "query/**"
---

# KQL / SPL queries

- **Header comment** on every query: what it finds, the tables it needs, and the
  values to change (marked `// change this`).
- **No environment values:** no tenant, workspace or subscription IDs, real UPNs,
  device names, domains or IPs. Use `contoso.com`, `DEVICE01`, `10.0.0.0/8`-style
  placeholders and `let` variables at the top.
- **Public identifiers are fine:** ASR rule GUIDs, Event IDs, MITRE technique IDs,
  public IOC hashes with a source link.
- Results of a query are never committed. Screenshots of results only after redaction
  (check every box edge).
- New files get the language extension (`.kql`, `.spl`).
