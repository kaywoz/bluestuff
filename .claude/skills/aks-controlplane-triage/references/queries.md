# Queries and follow-up commands

Replace every `UPPER_CASE` placeholder with the session value. Results stay out
of git (CLAUDE.md §4).

## CQL rules that broke queries before

- `case { }` drops an event that matches no branch; end with `* | ... ;` to keep it.
- A branch's leading condition is plain filter terms. `test()`, `in()` and other
  functions go after a `|` inside the branch.
- `collect()` returns distinct values joined by newlines; match them with an
  unanchored regex.
- Always `formatTime("%Y-%m-%d %H:%M:%S", field=x, timezone="UTC")`.

## Q1: one operation end to end

```
#repo=ACTIVITY_REPO Vendor.correlationId="CORRELATION_ID"
| event.action!=/\/READ$/i
| table([Vendor.time, event.action, Vendor.resultType, Vendor.properties.statusCode, Vendor.properties.policies, Vendor.properties.entity], sortby=Vendor.time, order=asc, limit=500)
```

**Expect:** the user's Start and Accept, the resource provider's child operations,
policy hits, and the final Success or Failure. A capped result hides the end:
raise `limit`.

## Q2: a principal's changes in a window

```
#repo=ACTIVITY_REPO user.id="PRINCIPAL_OBJECT_ID"
| event.action!=/\/READ$/i Vendor.resultType!="Start"
| regex("(?i)/(?<rtype>[^/]+)/(?<rname>[^/]+)$", field=Vendor.properties.entity, strict=false)
| table([Vendor.time, event.action, Vendor.resultType, rname, Vendor.subcode, Vendor.correlationId], sortby=Vendor.time, order=asc, limit=500)
```

**Expect:** the session around the alert, including deployment validates that
name the intent and the final status of each operation.

## Q3: policy hits of one operation

```
#repo=ACTIVITY_REPO Vendor.correlationId="CORRELATION_ID" event.action=/POLICIES\/AUDIT\/ACTION$/i
| regex("(?i)/(?<rname>[^/]+)$", field=Vendor.properties.entity, strict=false)
| table([Vendor.time, rname, Vendor.properties.policies], sortby=Vendor.time, order=asc, limit=200)
```

## Q4: why an operation failed

```
#repo=ACTIVITY_REPO Vendor.correlationId="CORRELATION_ID" Vendor.resultType="Failure"
| table([Vendor.time, event.action, Vendor.properties.statusCode, Vendor.properties.statusMessage, Vendor.subcode], sortby=Vendor.time, order=asc, limit=50)
```

## Q5: clusters per subscription

```
#repo=ACTIVITY_REPO event.action=/^MICROSOFT\.CONTAINERSERVICE\/MANAGEDCLUSTERS\//i
| regex("(?i)^/subscriptions/(?<sub>[^/]+)/resourcegroups/(?<rg>[^/]+)/providers/microsoft\.containerservice/managedclusters/(?<cluster>[^/]+)", field=Vendor.properties.entity)
| groupBy([sub, rg, cluster], function=count(), limit=max)
```

## Follow-up on the workstation (Azure CLI)

Current cluster state:

```bash
az aks show -g RESOURCE_GROUP -n CLUSTER --subscription SUB_ID --query "{state:provisioningState, power:powerState.code, k8s:currentKubernetesVersion, localAcctsDisabled:disableLocalAccounts, apiServer:apiServerAccessProfile, monitoring:addonProfiles.omsagent.enabled, defender:securityProfile.defender.securityMonitoring.enabled}" -o jsonc
```

Node pools:

```bash
az aks nodepool list -g RESOURCE_GROUP --cluster-name CLUSTER --subscription SUB_ID --query "[].{pool:name, state:provisioningState, k8s:currentOrchestratorVersion, image:nodeImageVersion}" -o table
```

What changed (Resource Graph, last 14 days; needs `az extension add --name resource-graph`):

```bash
az graph query --first 50 --subscriptions SUB_ID -q "resourcechanges | extend ts=todatetime(properties.changeAttributes.timestamp), target=tostring(properties.targetResourceId), changedBy=tostring(properties.changeAttributes.changedBy) | where target has 'CLUSTER' and ts > datetime(START_UTC) | project ts, changedBy, changes=properties.changes | order by ts asc"
```

Directory role in `wids`, and an app ID:

```bash
az rest --method get --url "https://graph.microsoft.com/v1.0/directoryRoleTemplates/ROLE_TEMPLATE_ID" --query displayName -o tsv
```

```bash
az ad sp show --id APP_ID --query "{name:displayName, owner:appOwnerOrganizationId}" -o jsonc
```

Standing role assignments of a group:

```bash
az role assignment list --assignee GROUP_OBJECT_ID --all --query "[].{role:roleDefinitionName, scope:scope}" -o table
```
