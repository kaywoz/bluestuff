# Use case: SOCRadar leaked-credential alerts → which accounts still need action?

Script: [`powershell/check-upn-status-from-csv.ps1`](../../powershell/check-upn-status-from-csv.ps1)

## Background

SOCRadar Dark Web Monitoring raises alarms when company e-mail addresses show up in
stealer logs, ULP (URL:Login:Password) combolists or paste/Telegram dumps. Each alarm has
to be triaged: **is the account still active, and does someone need to act on it?**

SOCRadar can do part of this triage automatically through an Active Directory integration,
but here that integration is **not allowed**. It would need a connector or service account
that reads the domain from an external SaaS platform. Active Directory is a Tier 0 asset,
so that connector would become a Tier 0 asset itself, and a third party would get a path
into Tier 0. That conflicts with the tiering model.

Instead, an analyst exports the alarms by hand and checks them with this script. The script
only needs **read** access:

| Directory | Access needed                                                             | Tier 0 credentials? |
|-----------|---------------------------------------------------------------------------|---------------------|
| AD        | Any authenticated domain account can read user objects (`Get-ADUser`)     | No                  |
| Entra ID  | Delegated `User.Read.All` (+ `AuditLog.Read.All` for sign-ins), e.g. Global Reader / Security Reader | No |

The analyst confirms which accounts need action. Resets, session revocation and so on are
then handed to the team that owns those accounts (identity / Tier 0 admins). That keeps
separation of duties.

> Examples use `contoso.com` and made-up names.

## 1. Export the alarms from SOCRadar

1. In SOCRadar, open Dark Web Monitoring and filter the alarms you want to triage, e.g.
   open alarms from the last 7 days in the *botnet data* and *PII exposure* categories.
2. Export the alarm list to CSV.

**Handle the export as sensitive.** Alarm bodies contain plaintext passwords and hashes.
Store it in a restricted location, don't mail or paste it around, and delete it when the
case is closed.

The export does not have a clean UPN column. The address is inside the alarm text:

```
"Related Asset: contoso.com ... Credential Details: URL: https://portal.example.com User: jane.doe@contoso.com Password: ******** ... emailList=['jane.doe@contoso.com']>"
```

The script handles this. It pulls every address out of the text, removes duplicates and
counts how many alarms each person appears in.

## 2. Run the check

Run from a normal (non-Tier 0) admin workstation, as an account with read access:

```powershell
.\check-upn-status-from-csv.ps1 -Path .\socradar_alarms.csv -Domain contoso.com -FallbackToMail -IncludeSignInActivity
```

| Parameter                | Why                                                                                   |
|--------------------------|---------------------------------------------------------------------------------------|
| `-Domain contoso.com`    | Only keep company addresses, even if an alarm mentions other ones                      |
| `-FallbackToMail`        | Leak lists contain *mail* addresses, which don't always match the UPN (aliases, renames) |
| `-IncludeSignInActivity` | Shows whether the account has been used after the leak date                            |
| `-Source Entra`          | Optional: use this if you can't reach a DC from where you run it                       |

Console output:

```
Using column 'Description' as UPN source.
Extracted addresses from 42 free-text cells.
Domain filter kept 42 of 42 addresses.
Read 42 values, 31 unique UPNs.

Summary
Status           Count
------           -----
Enabled             14
Disabled             9
NotFound             5
EntraOnly-Enabled    2
Mixed                1

Results written to .\socradar_alarms_upn-status_20261204-101500.csv
```

## 3. Decide what to do for each status

| Status              | Meaning                                                          | Action                                                                                                                                                                                              |
|---------------------|------------------------------------------------------------------|-----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------|
| `Enabled`           | Account is live in AD and Entra                                  | **Action needed.** Hand over for password reset + revoke sessions, check MFA registration, review sign-ins since the leak date, notify the user. See *Priority* below.                                   |
| `EntraOnly-Enabled` | Cloud-only account or guest, live                                 | **Action needed** in Entra (reset / revoke / for guests, contact the sponsor or remove the guest).                                                                                                   |
| `ADOnly-Enabled`    | On-prem only, not synced, live                                    | **Action needed** in AD. Find out why it isn't synced (service account? legacy?).                                                                                                                  |
| `Mixed`             | Enabled in one directory, disabled in the other                   | **Investigate.** Usually sync lag or a leaver process that only ran in one place. Make sure the account ends up disabled in both, or reset it if it should be active.                                |
| `Disabled`          | Exists but is disabled everywhere                                 | No reset needed. Check that it's a known leaver, then close the alarm or mark it as *former employee* in SOCRadar.                                                                                  |
| `NotFound`          | Not found as UPN or mail                                          | Likely a former employee whose account is deleted, or an address that never existed. Mark as *former employee* / close. If unsure, look it up in HR data.                                            |
| `InvalidFormat`     | Value isn't an address                                            | Check the input row by hand.                                                                                                                                                                         |
| `Error`             | Lookup failed (see `AD_Error` / `Entra_Error`)                    | Fix the cause (DC reachable? Graph scopes?) and run again.                                                                                                                                          |

### Priority within "action needed"

Raise the priority when:

- **The leaked URL is a company service**, e.g. company SSO, VPN, ADFS, Citrix or an
  internal app, rather than a third-party site where the password may just be reused.
- **The source is a stealer log** (an infected device), not a combolist. Stealer logs also
  carry session cookies, and the device itself needs investigating.
- **`Entra_LastSignIn` is after the leak date.** Check that those sign-ins are legitimate
  (location, device, MFA).
- **`Occurrences` > 1.** The person shows up in several leaks.
- The account is privileged, or its `AD_DistinguishedName` is in an admin OU.

Don't try to confirm whether the leaked password is still valid by comparing hashes.
That needs replication (DCSync) rights, which are Tier 0. Treat any live account as
exposed and reset it.

## 4. Build the hand-off list

```powershell
$results = Import-Csv .\socradar_alarms_upn-status_20261204-101500.csv

$results |
    Where-Object { $_.Status -match 'Enabled$|^Mixed$' } |
    Select-Object InputUpn, Status, Occurrences, AD_SamAccountName, AD_DistinguishedName,
                  Entra_UPN, Entra_UserType, Entra_LastSignIn |
    Export-Csv .\socradar_action-needed.csv -NoTypeInformation -Encoding UTF8
```

`socradar_action-needed.csv` contains **no passwords**. Only this file goes into the
ticket for the identity / Tier 0 team, together with the alarm IDs.

What that team does is outside this script, but typically it's:

- Reset the password and require a change at next logon (AD, or Entra for cloud-only accounts).
- `Revoke-MgUserSignInSession -UserId <upn>` to kill refresh tokens.
- Check MFA methods for anything registered recently by someone else.

## 5. Close the loop

1. When the ticket is done, update the SOCRadar alarms: resolved, or marked as
   *former employee* for `Disabled` / `NotFound`.
2. Delete the raw SOCRadar export and the full results CSV.
3. Keep the action list with the ticket as evidence.

## Why this is acceptable without the integration

- No third-party connector into AD, and no new Tier 0 asset.
- Only read access is used. Changes are made by the account owners' team through their
  normal process.
- Can be repeated on any schedule (e.g. weekly), and the CSVs give an audit trail of what
  was checked and when.
