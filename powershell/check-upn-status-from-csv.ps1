<#
.SYNOPSIS
    Checks a list of UPNs (from a CSV export or plain text list) against on-prem
    Active Directory and/or Entra ID and reports whether each account exists and
    whether it is enabled or disabled.

.DESCRIPTION
    - Reads UPNs from a CSV file. The UPN column is auto-detected (UserPrincipalName,
      UPN, AccountUpn, InitiatingProcessAccountUpn, Mail, Email, ...) or can be set
      with -UpnColumn. Header-less files / plain lists (one UPN per line) also work.
    - If a cell is free text (e.g. a SOCRadar / dark-web alert body) every e-mail
      address in it is extracted, so the whole text never ends up in the output.
    - Values are trimmed, lowercased for de-duplication, and anything that does not
      look like user@domain is reported as InvalidFormat instead of being queried.
    - AD lookup uses the ActiveDirectory module (RSAT) with Get-ADUser.
    - Entra lookup uses the Microsoft Graph PowerShell SDK (Microsoft.Graph.Users).
      Required scope: User.Read.All. Add -IncludeSignInActivity to also pull last
      sign-in (needs AuditLog.Read.All and an Entra ID P1/P2 tenant).
    - Output: a result CSV plus a summary in the console. Use -PassThru to also
      write the result objects to the pipeline.
    - Status column: Enabled, Disabled, Mixed (enabled in one directory, disabled in
      the other), ADOnly-Enabled/Disabled, EntraOnly-Enabled/Disabled, NotFound,
      InvalidFormat, Error (see AD_Error / Entra_Error).

.PARAMETER Path
    Input CSV / text file containing UPNs.

.PARAMETER UpnColumn
    Name of the column holding the UPN. Auto-detected if omitted.

.PARAMETER Delimiter
    CSV delimiter. Auto-detected (',' ';' or tab) if omitted.

.PARAMETER Source
    AD, Entra or Both (default Both).

.PARAMETER OutputPath
    Result CSV path. Default: <input name>_upn-status_<timestamp>.csv next to the input.

.PARAMETER Server
    Domain controller / domain to query for AD lookups (optional).

.PARAMETER Credential
    Credential for AD lookups (optional).

.PARAMETER TenantId
    Tenant to connect to for Entra lookups (optional).

.PARAMETER IncludeSignInActivity
    Also fetch Entra signInActivity (last interactive / non-interactive sign-in).

.PARAMETER FallbackToMail
    If a value is not found as a UPN, also try matching it against mail
    (AD: mail / proxyAddresses, Entra: mail / proxyAddresses). Useful when the
    export actually contains e-mail addresses that differ from the UPN.

.PARAMETER Domain
    Only keep UPNs in these domains (subdomains included), e.g. -Domain contoso.com.
    Handy when extracting from free text that may also mention other addresses.

.PARAMETER PassThru
    Also return the result objects to the pipeline.

.EXAMPLE
    .\check-upn-status-from-csv.ps1 -Path .\export.csv

.EXAMPLE
    .\check-upn-status-from-csv.ps1 -Path .\DeviceLogonEvents.csv -UpnColumn AccountUpn -Source Entra -TenantId contoso.onmicrosoft.com

.EXAMPLE
    .\check-upn-status-from-csv.ps1 -Path .\users.txt -Source AD -Server dc01.corp.local -FallbackToMail -PassThru |
        Where-Object Status -ne 'Enabled'

.EXAMPLE
    # SOCRadar dark-web alarm export: addresses are pulled out of the alarm text
    .\check-upn-status-from-csv.ps1 -Path .\socradar_alarms.csv -Domain contoso.com -FallbackToMail -IncludeSignInActivity -PassThru |
        Where-Object { $_.Status -match 'Enabled$|^Mixed$' } |
        Select-Object InputUpn, Status, Occurrences, AD_SamAccountName, Entra_UPN, Entra_LastSignIn |
        Export-Csv .\socradar_action-needed.csv -NoTypeInformation -Encoding UTF8

    Builds a list of accounts that are still live and need a password reset / session
    revocation. The list contains no passwords and can go into the ticket for the identity team.

.NOTES
    Use case: SOCRadar leaked-credential triage without the SOCRadar AD integration
    (a SaaS connector into AD would become a Tier 0 asset).
      1. Export the alarms from SOCRadar to CSV. It contains plaintext passwords: treat as sensitive.
      2. Run this script with read-only access (no Tier 0 credentials needed).
      3. Status Enabled / *Only-Enabled / Mixed -> hand over for reset + revoke sessions.
         Disabled / NotFound -> close the alarm or mark as former employee in SOCRadar.
      4. Delete the raw export when the case is closed.
    Full walkthrough: check-upn-status-from-csv.usecase-socradar.md (same folder).

.LINK
    https://github.com/kaywoz/bluestuff/blob/main/powershell/check-upn-status-from-csv.usecase-socradar.md
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory, Position = 0)]
    [ValidateScript({ Test-Path -LiteralPath $_ -PathType Leaf })]
    [string]$Path,

    [string]$UpnColumn,

    [string]$Delimiter,

    [ValidateSet('AD', 'Entra', 'Both')]
    [string]$Source = 'Both',

    [string]$OutputPath,

    [string]$Server,

    [pscredential]$Credential,

    [string]$TenantId,

    [switch]$IncludeSignInActivity,

    [switch]$FallbackToMail,

    [string[]]$Domain,

    [switch]$PassThru
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$UpnRegex = '^[^@\s]+@[^@\s]+\.[^@\s]+$'
# Used to pull addresses out of free text (alert bodies, log lines, ...). Apostrophes are
# only allowed inside the local part so quoted lists like ['a@b.com'] extract cleanly.
$EmailRegex = "[A-Za-z0-9._%+-]+(?:'[A-Za-z0-9._%+-]+)*@[A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+)*\.[A-Za-z]{2,}"
$KnownUpnColumns = @(
    'UserPrincipalName', 'UPN', 'AccountUpn', 'AccountUPN', 'InitiatingProcessAccountUpn',
    'User', 'UserId', 'Username', 'Account', 'Mail', 'Email', 'EmailAddress', 'SignInName'
)

#region Input parsing ---------------------------------------------------------------

function Get-Delimiter {
    param([string]$FirstLine)
    $candidates = @(',', ';', "`t")
    $best = ','
    $bestCount = 0
    foreach ($c in $candidates) {
        $n = @($FirstLine.ToCharArray() | Where-Object { $_ -eq [char]$c }).Count
        if ($n -gt $bestCount) { $best = $c; $bestCount = $n }
    }
    return $best
}

function ConvertTo-UpnCandidates {
    # A clean UPN is returned as-is. Free text returns every distinct address found in it.
    # A short value with no address (e.g. a typo) is returned so it shows up as InvalidFormat;
    # free text without any address is dropped and counted.
    param([string]$Value)

    $v = $Value.Trim().Trim('"').Trim()
    if ($v -eq '') { return }
    if ($v -match $UpnRegex) { return $v }

    $found = @([regex]::Matches($v, $EmailRegex) | ForEach-Object { $_.Value.Trim('.') } |
        Sort-Object -Unique)
    if ($found.Count -gt 0) { $script:ExtractedFromText++; return $found }

    if ($v -match '\s' -or $v.Length -gt 256) { $script:SkippedNoAddress++; return }
    return $v
}

function Read-UpnList {
    param(
        [string]$Path,
        [string]$UpnColumn,
        [string]$Delimiter
    )

    $lines = @(Get-Content -LiteralPath $Path | Where-Object { $_.Trim() -ne '' })
    if ($lines.Count -eq 0) { throw "Input file '$Path' is empty." }

    if (-not $Delimiter) { $Delimiter = Get-Delimiter -FirstLine $lines[0] }

    # Header-less list: first line itself is a UPN and there is only one column.
    $firstCells = @($lines[0].Split($Delimiter) | ForEach-Object { $_.Trim().Trim('"') })
    $headerless = (-not $UpnColumn) -and ($firstCells.Count -eq 1) -and ($firstCells[0] -match $UpnRegex)

    if ($headerless) {
        Write-Verbose 'No header detected - treating input as a plain list of UPNs.'
        return $lines | ForEach-Object { ConvertTo-UpnCandidates -Value $_ }
    }

    $rows = @(Import-Csv -LiteralPath $Path -Delimiter $Delimiter)
    if ($rows.Count -eq 0) { throw "No data rows found in '$Path'." }
    $columns = @($rows[0].PSObject.Properties.Name)

    if ($UpnColumn) {
        $match = $columns | Where-Object { $_ -eq $UpnColumn } | Select-Object -First 1
        if (-not $match) { throw "Column '$UpnColumn' not found. Available columns: $($columns -join ', ')" }
        $UpnColumn = $match
    }
    else {
        # 1. Known column names (case-insensitive, in priority order)
        foreach ($k in $KnownUpnColumns) {
            $hit = $columns | Where-Object { $_ -eq $k } | Select-Object -First 1
            if ($hit) { $UpnColumn = $hit; break }
        }
        # 2. Otherwise the column where most values are, or contain, an e-mail address
        if (-not $UpnColumn) {
            $sample = @($rows | Select-Object -First 50)
            $scored = foreach ($c in $columns) {
                [pscustomobject]@{
                    Column = $c
                    Exact  = @($sample | Where-Object { "$($_.$c)".Trim() -match $UpnRegex }).Count
                    Hits   = @($sample | Where-Object { "$($_.$c)" -match $EmailRegex }).Count
                }
            }
            $top = $scored | Sort-Object Exact, Hits -Descending | Select-Object -First 1
            if (-not $top -or $top.Hits -eq 0) {
                throw "Could not detect a UPN column. Use -UpnColumn. Available columns: $($columns -join ', ')"
            }
            $UpnColumn = $top.Column
        }
        Write-Host "Using column '$UpnColumn' as UPN source." -ForegroundColor Cyan
    }

    return $rows | ForEach-Object { ConvertTo-UpnCandidates -Value "$($_.$UpnColumn)" }
}

#endregion

#region AD lookup --------------------------------------------------------------------

function Initialize-AD {
    if (-not (Get-Module -ListAvailable -Name ActiveDirectory)) {
        throw 'ActiveDirectory module not found. Install RSAT (Add-WindowsCapability -Online -Name Rsat.ActiveDirectory.DS-LDS.Tools~~~~0.0.1.0) or run with -Source Entra.'
    }
    Import-Module ActiveDirectory -ErrorAction Stop
}

function Get-ADUserByUpn {
    param([string]$Upn)

    $common = @{
        Properties  = @('Enabled', 'LockedOut', 'mail', 'LastLogonDate', 'whenCreated', 'AccountExpirationDate', 'PasswordLastSet')
        ErrorAction = 'Stop'
    }
    if ($Server)     { $common.Server = $Server }
    if ($Credential) { $common.Credential = $Credential }

    # Escape single quotes for the -Filter string
    $safe = $Upn.Replace("'", "''")

    $users = @(Get-ADUser -Filter "UserPrincipalName -eq '$safe'" @common)
    $matchedOn = 'UPN'
    if ($users.Count -eq 0 -and $FallbackToMail) {
        $users = @(Get-ADUser -Filter "mail -eq '$safe' -or proxyAddresses -eq 'smtp:$safe'" @common)
        $matchedOn = 'Mail'
    }

    if ($users.Count -eq 0) {
        return [pscustomobject]@{ Found = $false; MatchedOn = $null; Ambiguous = $false; User = $null }
    }
    return [pscustomobject]@{
        Found     = $true
        MatchedOn = $matchedOn
        Ambiguous = ($users.Count -gt 1)
        User      = $users[0]
    }
}

#endregion

#region Entra lookup -----------------------------------------------------------------

function Initialize-Entra {
    if (-not (Get-Module -ListAvailable -Name Microsoft.Graph.Users)) {
        throw 'Microsoft.Graph.Users module not found. Install with: Install-Module Microsoft.Graph -Scope CurrentUser   (or run with -Source AD).'
    }
    Import-Module Microsoft.Graph.Users -ErrorAction Stop

    $scopes = @('User.Read.All')
    if ($IncludeSignInActivity) { $scopes += 'AuditLog.Read.All' }

    $ctx = Get-MgContext
    $missing = @(if ($ctx) { $scopes | Where-Object { $_ -notin $ctx.Scopes } } else { $scopes })
    if (-not $ctx -or $missing.Count -gt 0 -or ($TenantId -and $ctx.TenantId -ne $TenantId)) {
        $connect = @{ Scopes = $scopes; NoWelcome = $true }
        if ($TenantId) { $connect.TenantId = $TenantId }
        Connect-MgGraph @connect | Out-Null
        $ctx = Get-MgContext
    }
    Write-Host "Connected to Graph tenant $($ctx.TenantId) as $($ctx.Account)" -ForegroundColor Cyan
}

$EntraProperties = @(
    'id', 'userPrincipalName', 'displayName', 'mail', 'accountEnabled', 'userType',
    'createdDateTime', 'onPremisesSyncEnabled', 'onPremisesSamAccountName'
)

function Get-EntraUserByUpn {
    param([string]$Upn)

    $props = $EntraProperties
    if ($IncludeSignInActivity) { $props = $props + 'signInActivity' }

    $safe = $Upn.Replace("'", "''")
    $users = @(Get-MgUser -Filter "userPrincipalName eq '$safe'" -Property $props -All)
    $matchedOn = 'UPN'

    if ($users.Count -eq 0 -and $FallbackToMail) {
        $users = @(Get-MgUser -Filter "mail eq '$safe' or proxyAddresses/any(p:p eq 'smtp:$safe')" -Property $props -All)
        $matchedOn = 'Mail'
    }

    if ($users.Count -eq 0) {
        return [pscustomobject]@{ Found = $false; MatchedOn = $null; Ambiguous = $false; User = $null }
    }
    return [pscustomobject]@{
        Found     = $true
        MatchedOn = $matchedOn
        Ambiguous = ($users.Count -gt 1)
        User      = $users[0]
    }
}

#endregion

#region Main -------------------------------------------------------------------------

$checkAD    = $Source -in 'AD', 'Both'
$checkEntra = $Source -in 'Entra', 'Both'

if ($checkAD)    { Initialize-AD }
if ($checkEntra) { Initialize-Entra }

$script:ExtractedFromText = 0
$script:SkippedNoAddress  = 0
$rawValues = @(Read-UpnList -Path $Path -UpnColumn $UpnColumn -Delimiter $Delimiter)

if ($script:ExtractedFromText -gt 0) {
    Write-Host "Extracted addresses from $($script:ExtractedFromText) free-text cells." -ForegroundColor Cyan
}
if ($script:SkippedNoAddress -gt 0) {
    Write-Warning "$($script:SkippedNoAddress) free-text cells contained no e-mail address and were skipped."
}
if ($Domain) {
    $before = $rawValues.Count
    $rawValues = @($rawValues | Where-Object {
        $d = ($_ -split '@')[-1]
        foreach ($dom in $Domain) { if ($d -eq $dom -or $d -like "*.$dom") { return $true } }
        $false
    })
    Write-Host "Domain filter kept $($rawValues.Count) of $before addresses." -ForegroundColor Cyan
}

# De-duplicate case-insensitively, keep first spelling and count occurrences
$unique = [ordered]@{}
foreach ($v in $rawValues) {
    if ([string]::IsNullOrWhiteSpace($v)) { continue }
    $key = $v.ToLowerInvariant()
    if ($unique.Contains($key)) { $unique[$key].Occurrences++ }
    else { $unique[$key] = [pscustomobject]@{ Upn = $v; Occurrences = 1 } }
}

Write-Host "Read $($rawValues.Count) values, $($unique.Count) unique UPNs." -ForegroundColor Cyan

$results = [System.Collections.Generic.List[object]]::new()
$i = 0
foreach ($entry in $unique.Values) {
    $i++
    $upn = $entry.Upn
    Write-Progress -Activity 'Checking UPNs' -Status "$i / $($unique.Count): $upn" -PercentComplete (($i / $unique.Count) * 100)

    $r = [ordered]@{
        InputUpn    = $upn
        Occurrences = $entry.Occurrences
        ValidFormat = [bool]($upn -match $UpnRegex)
    }

    if ($checkAD) {
        $r.AD_Found = $null; $r.AD_Enabled = $null; $r.AD_LockedOut = $null; $r.AD_MatchedOn = $null
        $r.AD_SamAccountName = $null; $r.AD_UPN = $null; $r.AD_LastLogonDate = $null
        $r.AD_AccountExpires = $null; $r.AD_DistinguishedName = $null; $r.AD_Error = $null
    }
    if ($checkEntra) {
        $r.Entra_Found = $null; $r.Entra_Enabled = $null; $r.Entra_MatchedOn = $null
        $r.Entra_UPN = $null; $r.Entra_DisplayName = $null; $r.Entra_UserType = $null
        $r.Entra_Synced = $null; $r.Entra_Id = $null; $r.Entra_Created = $null
        if ($IncludeSignInActivity) { $r.Entra_LastSignIn = $null; $r.Entra_LastNonInteractiveSignIn = $null }
        $r.Entra_Error = $null
    }

    if ($r.ValidFormat) {
        if ($checkAD) {
            try {
                $ad = Get-ADUserByUpn -Upn $upn
                $r.AD_Found = $ad.Found
                if ($ad.Found) {
                    $u = $ad.User
                    $r.AD_Enabled           = $u.Enabled
                    $r.AD_LockedOut         = $u.LockedOut
                    $r.AD_MatchedOn         = $ad.MatchedOn + $(if ($ad.Ambiguous) { ' (multiple matches)' } else { '' })
                    $r.AD_SamAccountName    = $u.SamAccountName
                    $r.AD_UPN               = $u.UserPrincipalName
                    $r.AD_LastLogonDate     = $u.LastLogonDate
                    $r.AD_AccountExpires    = $u.AccountExpirationDate
                    $r.AD_DistinguishedName = $u.DistinguishedName
                }
            }
            catch { $r.AD_Error = $_.Exception.Message }
        }

        if ($checkEntra) {
            try {
                $en = Get-EntraUserByUpn -Upn $upn
                $r.Entra_Found = $en.Found
                if ($en.Found) {
                    $u = $en.User
                    $r.Entra_Enabled     = $u.AccountEnabled
                    $r.Entra_MatchedOn   = $en.MatchedOn + $(if ($en.Ambiguous) { ' (multiple matches)' } else { '' })
                    $r.Entra_UPN         = $u.UserPrincipalName
                    $r.Entra_DisplayName = $u.DisplayName
                    $r.Entra_UserType    = $u.UserType
                    $r.Entra_Synced      = [bool]$u.OnPremisesSyncEnabled
                    $r.Entra_Id          = $u.Id
                    $r.Entra_Created     = $u.CreatedDateTime
                    if ($IncludeSignInActivity -and $u.SignInActivity) {
                        $r.Entra_LastSignIn               = $u.SignInActivity.LastSignInDateTime
                        $r.Entra_LastNonInteractiveSignIn = $u.SignInActivity.LastNonInteractiveSignInDateTime
                    }
                }
            }
            catch { $r.Entra_Error = $_.Exception.Message }
        }
    }

    # Overall status ------------------------------------------------------------
    $states = @()
    if ($checkAD)    { $states += [pscustomobject]@{ Dir = 'AD';    Found = $r.AD_Found;    Enabled = $r.AD_Enabled;    Err = $r.AD_Error } }
    if ($checkEntra) { $states += [pscustomobject]@{ Dir = 'Entra'; Found = $r.Entra_Found; Enabled = $r.Entra_Enabled; Err = $r.Entra_Error } }
    $foundIn = @($states | Where-Object Found)

    $status =
        if (-not $r.ValidFormat)                                   { 'InvalidFormat' }
        elseif (@($states | Where-Object Err).Count -gt 0)         { 'Error' }
        elseif ($foundIn.Count -eq 0)                              { 'NotFound' }
        elseif ($foundIn.Count -lt $states.Count) {
            # Only present in one directory, e.g. cloud-only account or not (yet) synced
            '{0}Only-{1}' -f $foundIn[0].Dir, $(if ($foundIn[0].Enabled) { 'Enabled' } else { 'Disabled' })
        }
        elseif (@($foundIn | Where-Object { $_.Enabled -eq $true }).Count -eq $foundIn.Count)  { 'Enabled' }
        elseif (@($foundIn | Where-Object { $_.Enabled -eq $false }).Count -eq $foundIn.Count) { 'Disabled' }
        else                                                       { 'Mixed' }   # enabled in one directory, disabled in the other

    $r.Status = $status
    $results.Add([pscustomobject]$r)
}
Write-Progress -Activity 'Checking UPNs' -Completed

# Output ------------------------------------------------------------------------
if (-not $OutputPath) {
    $item = Get-Item -LiteralPath $Path
    $OutputPath = Join-Path $item.DirectoryName ("{0}_upn-status_{1:yyyyMMdd-HHmmss}.csv" -f $item.BaseName, (Get-Date))
}
$results | Export-Csv -LiteralPath $OutputPath -NoTypeInformation -Encoding UTF8

Write-Host ''
Write-Host 'Summary' -ForegroundColor Cyan
$results | Group-Object Status | Sort-Object Count -Descending |
    Format-Table @{ n = 'Status'; e = { $_.Name } }, Count -AutoSize | Out-Host
Write-Host "Results written to $OutputPath" -ForegroundColor Green

if ($PassThru) { $results }

#endregion
