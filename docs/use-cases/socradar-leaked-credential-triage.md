# SOCRadar leaked-credential triage

Find which leaked accounts are still enabled in AD / Entra, without the SOCRadar AD
integration (a SaaS connector into AD would be a Tier 0 asset).

Script: [`powershell/check-upn-status-from-csv.ps1`](../../powershell/check-upn-status-from-csv.ps1)
Access: read only. Any domain account for AD; `User.Read.All` (+ `AuditLog.Read.All`) for Entra.

## Steps

1. Export the alarms from SOCRadar to CSV. **The export contains plaintext passwords:** store it restricted.
2. Run:
   ```powershell
   .\check-upn-status-from-csv.ps1 -Path .\socradar_alarms.csv -Domain contoso.com -FallbackToMail -IncludeSignInActivity
   ```
   Addresses are pulled out of the alarm text. `-FallbackToMail` covers addresses that aren't the UPN.
3. Act on each `Status`:

   | Status | Action |
   |---|---|
   | `Enabled`, `*Only-Enabled` | Hand over: password reset, revoke sessions, check MFA methods |
   | `Mixed` | Investigate (sync lag / partial leaver), then as above |
   | `Disabled`, `NotFound` | Close the alarm, or mark it as former employee |
   | `Error`, `InvalidFormat` | Fix and re-run / check the row by hand |

   Higher priority: a company URL leaked, a stealer log (not a combolist), `Entra_LastSignIn` after the leak date, `Occurrences` > 1, a privileged account.
4. Build the hand-off list. It has no passwords:
   ```powershell
   Import-Csv .\socradar_alarms_upn-status_*.csv |
       Where-Object { $_.Status -match 'Enabled$|^Mixed$' } |
       Select-Object InputUpn, Status, Occurrences, AD_SamAccountName, Entra_UPN, Entra_LastSignIn |
       Export-Csv .\socradar_action-needed.csv -NoTypeInformation -Encoding UTF8
   ```
5. When the ticket is done: update the alarms in SOCRadar, and delete the raw export and the full results CSV.

Don't check leaked passwords against AD hashes: that needs DCSync rights (Tier 0). Treat every enabled account as exposed.
