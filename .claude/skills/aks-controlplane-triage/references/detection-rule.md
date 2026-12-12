# AKS control-plane detection rule

Two variants. A: the scheduled alerting rule, one row per event. B: a hunting
query that keeps the excluded cases and labels them. Placeholders are session
values (SKILL.md); `join()` in an NG-SIEM correlation rule is unverified.

## Exclusions

| ID | Benign case | Why |
|---|---|---|
| B1 | Cluster or node-pool write by `IAC_PRINCIPAL` from `IAC_IP_*` | Expected IaC apply |
| B2 | Failed delete | Nothing was removed |
| B3 | Dev cluster, anything but a privileged success | Low impact |
| B4 | Fewer than 3 unpaired admin requests (variant B only) | Variant A alerts on the first |
| B5 | Blocked admin request paired with a successful user-credential request, same correlation | Portal behaviour |

## A: alerting rule (one row per event)

```
#repo=ACTIVITY_REPO Vendor.resultType!="Start" Vendor.resultType!="Accept"
| event.action=/^MICROSOFT\.CONTAINERSERVICE\/MANAGEDCLUSTERS\/((AGENTPOOLS\/)?(DELETE|WRITE)|(RUNCOMMAND|LISTCLUSTERADMINCREDENTIAL|ACCESSPROFILES\/LISTCREDENTIAL|RESETAADPROFILE|RESETSERVICEPRINCIPALPROFILE|ROTATECLUSTERCERTIFICATES|STOP)\/ACTION)$/i
| Vendor.properties.entity=/^\/subscriptions\/(SUB_ID_1|SUB_ID_2)\//i
| join(query={ #repo=ACTIVITY_REPO
               event.action=/^MICROSOFT\.CONTAINERSERVICE\/MANAGEDCLUSTERS\/LISTCLUSTERUSERCREDENTIAL\/ACTION$/i
               Vendor.resultType="Success"
               | portal_pair := "yes" },
       field=Vendor.correlationId, include=[portal_pair], mode=left)
| case {
    portal_pair="yes" event.action=/LISTCLUSTERADMINCREDENTIAL/i Vendor.resultType="Failure" | exclude := "B5" ;
    event.action=/WRITE$/i user.id="IAC_PRINCIPAL" source.ip=/^(IAC_IP_1|IAC_IP_2)$/        | exclude := "B1" ;
    event.action=/DELETE$/i Vendor.resultType="Failure"                                       | exclude := "B2" ;
    Vendor.properties.entity=/DEV_PATTERN/i event.action=/(WRITE|DELETE)$/i                   | exclude := "B3" ;
    Vendor.properties.entity=/DEV_PATTERN/i Vendor.resultType="Failure"                       | exclude := "B3" ;
    * | exclude := "no" ;
  }
| exclude="no"
```

Notes:
- Excluding `Accept` means a long-running write alerts only when it ends, which can
  be an hour later. Remove `Vendor.resultType!="Accept"` to alert at the start;
  each change then alerts twice (Accept and final status).
- A failed manual write on prod still alerts: for a long-running change the
  Failure row is the only record that survives the `Accept` filter.
- B5 fails open: if the user-credential event falls outside the search window or
  ingests late, the admin event alerts.
- Cost: O(n + m), where m is the number of successful user-credential events.

## B: hunting query (labelled, one row per operation)

```
#repo=ACTIVITY_REPO Vendor.resultType!="Start" Vendor.resultType!="Accept"
| event.action=/^MICROSOFT\.CONTAINERSERVICE\/MANAGEDCLUSTERS\/(?<op>(AGENTPOOLS\/)?(DELETE|WRITE)|(RUNCOMMAND|LISTCLUSTERADMINCREDENTIAL|LISTCLUSTERUSERCREDENTIAL|ACCESSPROFILES\/LISTCREDENTIAL)\/ACTION)$/i
| regex("(?i)^/subscriptions/(?<sub>SUB_ID_1|SUB_ID_2)/.+/managedclusters/(?<cluster>[^/]+)", field=Vendor.properties.entity)
| format(format="%s:%s", field=[op, Vendor.resultType], as=label)
| groupBy([Vendor.correlationId, user.id, sub, cluster],
          function=[min(@timestamp, as=ts), collect([label, source.ip, Vendor.identity.claims.appid])], limit=max)
| label!=/^LISTCLUSTERUSERCREDENTIAL\/ACTION:\w+$/i
| case {
    label=/(ADMINCREDENTIAL|LISTCREDENTIAL|RUNCOMMAND)\/ACTION:Success/i   | severity := "critical" | reason := "privileged action succeeded" ;
    cluster=/DEV_PATTERN/i                                                 | severity := "info"     | reason := "B3 dev cluster" ;
    label=/DELETE:Success/i                                                | severity := "high"     | reason := "cluster or node-pool delete" ;
    label=/WRITE:/i user.id="IAC_PRINCIPAL" source.ip=/IAC_IP_1|IAC_IP_2/  | severity := "info"     | reason := "B1 IaC write" ;
    label=/WRITE:/i sub="SUB_ID_CUSTOMER"                                  | severity := "high"     | reason := "manual write, customer cluster" ;
    label=/WRITE:/i                                                        | severity := "medium"   | reason := "manual write" ;
    label=/ADMINCREDENTIAL\/ACTION:Failure/i label=/USERCREDENTIAL\/ACTION:Success/i
                                                                           | severity := "info"     | reason := "B5 Portal pair" ;
    label=/ADMINCREDENTIAL\/ACTION:Failure/i                               | severity := "medium"   | reason := "admin credential requested outside Portal" ;
    label=/(LISTCREDENTIAL|RUNCOMMAND)\/ACTION:Failure/i                   | severity := "low"      | reason := "privileged action failed" ;
    *                                                                      | severity := "info"     | reason := "B2 failed delete or other" ;
  }
| utc := formatTime("%Y-%m-%d %H:%M:%S", field=ts, timezone="UTC")
| table([severity, reason, utc, user.id, cluster, label, source.ip, Vendor.identity.claims.appid, Vendor.correlationId], sortby=utc, order=desc)
```

Notes:
- The named group `op` in the `event.action` filter is assumed to create a field
  (unverified). If `op` is empty, add
  `| regex("(?i)MANAGEDCLUSTERS/(?<op>.+)$", field=event.action)`.
- Remove the `SUB_ID_CUSTOMER` branch when no cluster is customer-owned.
- Cost: O(n) events, one `groupBy` with O(k) memory for k operations.
