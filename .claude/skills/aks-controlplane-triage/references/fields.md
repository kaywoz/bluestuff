# Azure Activity log in Falcon NG-SIEM: fields and behaviour

Source: raw events from the NG-SIEM Azure Activity connector, read during triage.
Field names are case-sensitive. Values below that weren't checked against a doc
are marked unverified.

## Fields

| Field | Content |
|---|---|
| `Vendor.time` | Event time, ISO 8601 UTC (`...Z`). Use it for timelines. |
| `@timestamp`, `@ingesttimestamp` | NG-SIEM times; the difference is ingest lag (minutes is normal) |
| `event.action` | `operationName`, upper case, e.g. `MICROSOFT.CONTAINERSERVICE/MANAGEDCLUSTERS/WRITE` |
| `Vendor.resultType` | `Start`, `Accept`, `Success`, `Failure` (sometimes `Unknown`) |
| `Vendor.subcode` | Error code on failures, e.g. `CannotGetCredentialWhenDisableLocalAccounts` |
| `Vendor.properties.statusCode`, `.statusMessage` | HTTP status and error text |
| `Vendor.properties.entity` | Resource ID; mixed case, match with `(?i)` |
| `Vendor.properties.hierarchy` | Tenant and subscription path; **empty on Policy events** |
| `Vendor.correlationId` | Ties one change and all its child operations together |
| `Vendor.properties.policies` | JSON string on `POLICIES/AUDIT/ACTION`: definition name, assignment, effect |
| `Vendor.properties.requestbody`, `.responseBody` | Present on some resource-provider calls |
| `user.id`, `source.ip` | Caller object ID and IP |
| `Vendor.identity.claims.*` | `appid`, `appidacr`, `idtyp`, `iat`, `sid`, `groups`, `wids`, `acrs`; `amr` sits under the long schema key ending `authnmethodsreferences` |
| `Vendor.identity.authorization.evidence.*` | `role`, `principalId`, `principalType` (User, Group, ServicePrincipal), `roleAssignmentScope` |

A filter on `Vendor.properties.hierarchy` drops Policy events. Scope by
`Vendor.properties.entity` when policy hits matter.

## Operation lifecycle

1. User call: `WRITE` or `DELETE` with Start, then Accept (`Accepted.OK`).
2. The client polls with `READ` about every 15 s.
3. The AKS resource provider runs child operations under the same correlation ID:
   node resource group write, VMSS writes per node pool, extension changes,
   network ownership. Its identity has `idtyp=app` and role evidence on the node
   resource group.
4. Azure Policy writes `audit/action` and `auditIfNotExists/action` per resource
   in the request. An `Audit` effect hit means the payload didn't meet that
   definition; it reflects existing posture, not necessarily the change.
5. The user's operation ends with Success or Failure, which can be an hour later.

## Actors

| appid | Client |
|---|---|
| `04b07795-8ddb-461a-bbee-02f9e1bf7b46` | Azure CLI |
| `c44b4083-3bb0-49c1-b47d-974e53cbdf3c` | Azure Portal (unverified: check with `az ad sp show`) |
| other, `idtyp=app` | A service principal: resolve with `az ad sp show --id APPID --query displayName` |

`appidacr=0` is a public client (user sign-in); `2` is a certificate-based app.

## Token claims

- `iat`, `nbf`, `exp`: epoch seconds. In CQL use `formatTime(..., field=x)` on
  `x := iat * 1000`.
- `wids`: directory role template IDs. Resolve with Microsoft Graph
  `directoryRoleTemplates/ID`.
- `groups`: group object IDs in the token. A group that appears and disappears
  between tokens can mean a time-bound (PIM) membership: confirm in Entra audit.
- `acrs`: Conditional Access authentication contexts satisfied.

## AKS behaviours seen in the data

- With local accounts disabled, `listClusterAdminCredential` fails with
  `CannotGetCredentialWhenDisableLocalAccounts`.
- The Portal requests admin and user credentials in parallel under one
  correlation ID: admin fails, user succeeds.
- A Portal version upgrade is preceded by a deployment validate named
  `ValidateKubernetesVersionUpgrade-YYYYMMDDhhmmss-N` (local time), then a cluster
  `WRITE`, then VMSS model writes on every node pool with tag
  `aks-managed-orchestrator: Kubernetes:VERSION`.
- During one upgrade the resource provider deleted the managed extension
  `aks-managed-azure-monitor-logs`. Whether that is normal is unverified: check
  that the monitoring add-on is still enabled and data still arrives.
