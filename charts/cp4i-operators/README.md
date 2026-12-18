# cp4i-operators

Every operator of CP4I, installed by the cluster administrator before the
product charts:

- the CatalogSources of `versions/<channel>.yaml` (`openshift-marketplace`);
- the cert-manager Operator for Red Hat OpenShift (`certManager`), unless it
  is already installed;
- with `global.operators.scope: namespace`, the OperatorGroup `cp4i-og` in the
  CP4I namespace;
- one Subscription per product of `subscribe`: in the CP4I namespace
  (`scope: namespace`) or in `openshift-operators` (`scope: cluster`);
- the namespaces, each with the pull secret `ibm-entitlement-key`
  (`templates/namespaces.yaml`): the CP4I namespace (Valkey operator, and the
  instances of the product charts), `datapower-nano-system` (Nano Gateway
  operator) and, with `scope: cluster`, `ibm-common-services` (Foundational
  Services);
- the Nano Gateway and Valkey operators of API Connect, which OLM does not
  deliver (`nano.enabled`): CRDs, ClusterRoles, Deployments. Nano Gateway in
  `datapower-nano-system`, Valkey in the CP4I namespace. Needs the Gateway API
  (OpenShift 4.19 or later).

The product charts only create instances: their CRDs and webhooks must exist,
so this chart comes first.

## Prerequisites

`oc` logged in as cluster administrator, `CR_URL`, `CR_USERNAME`, `CR_PASSWORD` and
`CP4I_NAMESPACE` in `.env`. Nothing to create beforehand: the install command
below creates the CP4I namespace (`--create-namespace`), and the chart creates
the other namespaces and the pull secret `ibm-entitlement-key` in each.

## Configuration

`values/cp4i-operators.yaml` (all settings: `values.yaml`):

| Value | Purpose |
|---|---|
| `subscribe` | products whose operator is installed: `commonServices`, `navigator`, `integrationMonitoring`, `mq`, `appconnect`, `eem`, `apiconnect` |
| `subscriptionConfig.<key>` | `spec.config` of an operator's Subscription (e.g. `resources` of the operator pod) |
| `nano.enabled` | Nano Gateway / Valkey operators (API Connect Nano Gateway) |
| `nano.valkey.enabled` | Valkey operator; `false` when the gateway uses an existing Redis |
| `certManager.enabled` | cert-manager operator (skipped if already installed) |
| `pullSecret` | registry and credentials of the pull secret `ibm-entitlement-key`; the password on the command line only (never in a values file) |
| `gate.enabled` | gate Job (see below) |

The Nano Gateway and Valkey operators have a template each (`templates/nanogateway.yaml`, `templates/valkey.yaml`); their CRDs and ClusterRoles (`files/nanogateway`, `files/valkey`) come from the API Connect
operator release files: keep them in step with the API Connect version.

## Install

```bash
set -a; . ./.env; set +a          # CR_URL, CR_USERNAME, CR_PASSWORD, CP4I_NAMESPACE
helm dependency update charts/cp4i-operators
helm upgrade --install cp4i-operators charts/cp4i-operators -n "$CP4I_NAMESPACE" --create-namespace \
  -f versions/cd.yaml -f values/global.yaml -f values/cp4i-operators.yaml \
  --set-string pullSecret.server="$CR_URL" \
  --set-string pullSecret.username="$CR_USERNAME" \
  --set-string pullSecret.password="$CR_PASSWORD"
```

- The password is stored with the release values (`helm get values
  cp4i-operators` shows it), in a Secret of the CP4I namespace: readable by
  whoever can read `ibm-entitlement-key` there anyway.
- An upgrade without `pullSecret.password` keeps the pull secrets as they are.
- A namespace or pull secret created by hand beforehand makes the install fail
  (`exists and cannot be imported`): delete it, or attach it to the release
  (label `app.kubernetes.io/managed-by=Helm`, annotations
  `meta.helm.sh/release-name=cp4i-operators` and
  `meta.helm.sh/release-namespace=<CP4I namespace>`).
- With Argo CD, leave `pullSecret.password` empty and create the pull secrets
  outside of git (e.g. External Secrets).

## Follow

With the gate (default), the command printed in the release notes (`-1` is the
release revision):

```bash
oc logs -f job/cp4i-operators-gate-1 -n "$CP4I_NAMESPACE" --pod-running-timeout=5m
```

Every 30 seconds it prints what OLM is doing (Subscription state, InstallPlan,
CSV phase) and ends with `✓ all prerequisites of cp4i-operators are ready.`
or ✗ and the reason. A `ResolutionFailed` Subscription is resolved again every
minute (OLM does not retry on its own). On a first install, OLM can take
several minutes before it even starts.

Without the gate (`--set gate.enabled=false`), wait yourself. `OPNS` is
`openshift-operators` with `scope: cluster`, `$CP4I_NAMESPACE` with `scope: namespace`:

```bash
OPNS=openshift-operators
oc wait catalogsource --all -n openshift-marketplace \
  --for=jsonpath='{.status.connectionState.lastObservedState}'=READY --timeout=10m
oc wait subscription.operators.coreos.com --all -n $OPNS \
  --for=jsonpath='{.status.state}'=AtLatestKnown --timeout=30m
oc wait csv --all -n $OPNS --for=jsonpath='{.status.phase}'=Succeeded --timeout=30m
oc wait deploy/cert-manager-webhook -n cert-manager --for=condition=Available --timeout=10m
oc wait deploy/datapower-nano-operator -n datapower-nano-system --for=condition=Available --timeout=10m
oc wait deploy/valkey-operator -n "$CP4I_NAMESPACE" --for=condition=Available --timeout=10m
```

A Subscription stuck in `ResolutionFailed` is not retried: annotate it to
have OLM resolve it again:

```bash
oc annotate subscription.operators.coreos.com <name> -n $OPNS cp4i.ibm.com/resync="$(date +%s)" --overwrite
```

## Check

```bash
helm status cp4i-operators -n "$CP4I_NAMESPACE"                                   # STATUS: deployed
oc get catalogsource -n openshift-marketplace \
  -o custom-columns=NAME:.metadata.name,STATE:.status.connectionState.lastObservedState   # READY
oc get csv -n cert-manager-operator                                  # cert-manager-operator  Succeeded
oc get deploy -n cert-manager                                        # cert-manager, -cainjector, -webhook 1/1
oc get subscription.operators.coreos.com -n $OPNS                    # one per product of subscribe
oc get csv -n $OPNS | grep ibm                                       # Succeeded
oc get operatorgroup -n "$CP4I_NAMESPACE"                                         # scope=namespace: cp4i-og
oc get secret ibm-entitlement-key -n "$CP4I_NAMESPACE"                            # kubernetes.io/dockerconfigjson
oc get secret ibm-entitlement-key -n datapower-nano-system
oc get deploy datapower-nano-operator -n datapower-nano-system       # 1/1
oc get deploy valkey-operator -n "$CP4I_NAMESPACE"                                # 1/1
```

## Uninstall

```bash
helm uninstall cp4i-operators -n "$CP4I_NAMESPACE"
```

The Subscriptions and the Nano Gateway / Valkey operators go, but OLM keeps
the operators it installed (CSVs): delete them by hand if needed. Kept too:
the CRDs (deleting a CRD deletes every resource of its kind) and the
namespaces `ibm-common-services`, `cert-manager`, `cert-manager-operator`,
`datapower-nano-system`, and the pull secrets `ibm-entitlement-key`.
Uninstall the product charts first.
