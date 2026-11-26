# cp4i-helm

Helm charts to deploy IBM Cloud Pak for Integration (CP4I) on OpenShift, from the
Helm CLI (`make`) or from Argo CD / OpenShift GitOps.

## Design

### Three layers, split by ownership

| Chart | Installed | Contents |
|---|---|---|
| `cp4i-cluster` | once per cluster, by a cluster admin | operator CatalogSources (one versions matrix per CP4I channel); with `scope=cluster`, every Subscription |
| `cp4i-platform` | once per CP4I namespace | with `scope=namespace`: OperatorGroup, Foundational services and Platform Navigator Subscriptions. `PlatformNavigator` |
| product charts (`mq`, …) | once per product, any time, any order | with `scope=namespace`: the product Subscription. The product CRs |
| `cp4i-lib` | library | shared helpers: waves, scope, Subscriptions, operand version/license, gates |

CatalogSource names are fixed and live in `openshift-marketplace`, so they are
cluster-wide by nature: two CP4I namespaces on one cluster share them.

### Operator scope

`global.operators.scope` (same value for every chart):

| | `namespace` (default) | `cluster` |
|---|---|---|
| Subscriptions | in the CP4I namespace, owned by `cp4i-platform` and by each product chart | in `openshift-operators`, all owned by `cp4i-cluster` (`clusterOperators.subscribe`) |
| OperatorGroup | `cp4i-platform` creates the namespace's single OperatorGroup | none (`global-operators` already exists) |
| Foundational services | in the CP4I namespace | `ibm-common-services` namespace |

A Subscription always belongs to the layer that matches its scope, so uninstalling
a product from one namespace never removes an operator other namespaces use.

### Autonomous charts: internal waves + gates

There is **no global wave numbering** across charts. Each chart orders its own
resources and declares what it needs from outside:

- `deployment.wave: "1"`: the Subscription (scope=namespace) and a **gate**, a
  Job that waits for the chart's prerequisites (operator CSV `Succeeded`,
  CatalogSource `READY`, or any resource `oc wait` condition).
- `deployment.wave: "2"`: the product CRs.
- `deployment.wave: "all"`: both in one release (Argo CD, or when the operators
  are already installed).

The CRs live in a separate release because Helm checks every kind against the API
before running any hook: a CR whose CRD is not installed yet cannot be in the
release that installs its operator.

The gate is a Helm `post-install,post-upgrade` hook: `helm upgrade --install` of
wave 1 returns only when the operator is ready. In Argo CD it is a `Sync` hook
with its own sync-wave, between the Subscription and the CRs of the same
Application, and it blocks only that Application.

Extra prerequisites are declared by the consuming chart, e.g. in `values/mq.yaml`:

```yaml
gate:
  extraRequires:
    - type: resource
      apiGroup: integration.ibm.com
      resource: platformnavigators
      name: cp4i-navigator
      for: condition=Ready
```

The gate writes a diagnostic on timeout: a missing OperatorGroup, the Subscription
conditions (`ResolutionFailed`…), or the status of the awaited resource.

### Versions matrix

`versions/cd.yaml` and `versions/sc2.yaml` hold, per product: the catalog image
(pinned by digest), the operator package and the channel.

- `release` is the **operator** version, not the product version.
- `channel: ""` lets OLM use the package default channel. Set it to pin one.
- Operand `version` and `license` default to the alm-example of the installed CSV
  (read with `lookup`). Set them explicitly to pin them, and **always** with Argo
  CD or offline rendering, where `lookup` returns nothing.

## Usage

Prerequisites: `oc` (logged in), `helm` 3.8+. Copy `.env.example` to `.env` and
set `ENTITLEMENT_KEY`.

```bash
# Everything: cluster layer, namespace, pull secret, platform, mq
make deploy LICENSE_ACCEPT=true

# Long-term support channel, cluster-wide operators
make deploy CHANNEL=sc2 SCOPE=cluster LICENSE_ACCEPT=true

# One product, at any time (waits for its own prerequisites)
make install PRODUCT=mq LICENSE_ACCEPT=true

make status
make uninstall PRODUCT=mq
```

Per-chart overrides go to `values/<chart>.yaml` (or git-ignored
`values/<chart>.local.yaml`): the Makefile adds them automatically.

| Variable | Default | |
|---|---|---|
| `CHANNEL` | `cd` | `cd` or `sc2`, selects `versions/<channel>.yaml` |
| `SCOPE` | `namespace` | `namespace` or `cluster` |
| `NAMESPACE` | `cp4i` | CP4I namespace |
| `PRODUCTS` | `cp4i-platform mq` | charts installed by `make deploy`, in order |
| `LICENSE_ACCEPT` | `false` | must be `true` to create CRs |
| `TIMEOUT` | `30m` | Helm timeout (gates wait up to `gate.timeoutSeconds`, 1500 s) |

Offline checks: `make lint` (both scopes) and
`make template CHART=mq WAVE=2`.

## Argo CD

Use one Application per chart, with `deployment.wave: "all"`, the versions file
in `valueFiles`, and explicit operand `version` / `license` values. Resources
carry `argocd.argoproj.io/sync-wave` annotations, and CRs carry
`SkipDryRunOnMissingResource=true`. Argo CD considers custom resources healthy as
soon as they exist unless a health check is configured for their kind: rely on
gates for cross-chart readiness.

## Charts

| Chart | Status |
|---|---|
| `cp4i-lib` | available |
| `cp4i-cluster` | available |
| `cp4i-platform` | available |
| `mq` | available: QueueManagers (single instance / NativeHA), MQSC and INI ConfigMaps |
| `appconnect`, `eem`, `apiconnect` | planned |
