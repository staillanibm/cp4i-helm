# cp4i-helm

Helm charts to deploy IBM Cloud Pak for Integration (CP4I) on OpenShift, with
Helm alone, with `make`, or with Argo CD / OpenShift GitOps.

## Quick start

```bash
cp .env.example .env            # set CR_PASSWORD (entitlement key), CP4I_NAMESPACE
$EDITOR values/global.yaml      # operators.scope, license.accept: true
make deploy                     # operators (catalogs, cert-manager, Subscriptions), then Platform Navigator, Monitoring, MQ, App Connect, EEM, API Connect
```

## Layout

```
charts/
  cp4i-lib/        shared helpers (library chart)
  cp4i-operators/  every operator: catalogs, cert-manager, Subscriptions, Nano Gateway / Valkey operators
  cp4i-platform/   Platform Navigator – once per namespace
  monitoring/      IBM Integration Monitoring (end-to-end monitoring)
  mq/              IBM MQ queue managers
  appconnect/      IBM App Connect: Dashboard, Switch Server, Designer, runtimes
  eem/             IBM Event Endpoint Management: Event Manager, Event Gateways
  apiconnect/      IBM API Connect: Management, Analytics, Nano Gateway, webMethods Developer Portal
  webmethods-int/  IBM webMethods Integration: instance and runtimes (CD only)
  webmethods-b2b/  IBM webMethods B2B: B2BInstance (CD only)
versions/
  cd.yaml          operator catalogs of the Continuous Delivery channel
  sc2.yaml         operator catalogs of the Long Term Support channel
values/
  global.yaml      settings shared by every chart
  <chart>.yaml     settings of one chart
```

## Configuration

Every chart receives, in this order (last wins):

1. `versions/<channel>.yaml`: catalog images (pinned by digest), operator packages
   and channels.
2. `values/global.yaml`: operator scope, license acceptance, storage.
3. `values/<chart>.yaml`: the chart's own settings. `charts/<chart>/values.yaml`
   documents all of them.
4. `values/<chart>.local.yaml`, if present: git-ignored personal overrides.

Secrets are not in values files: the registry credentials come from `.env`
(`CR_URL`, `CR_USERNAME`, `CR_PASSWORD`), with the CP4I namespace
(`CP4I_NAMESPACE`).

### Registry

`cp4i-operators` creates the pull secret `ibm-entitlement-key` (the name every
chart refers to) from `CR_URL`, `CR_USERNAME` and `CR_PASSWORD`. For the IBM
Entitled Registry: `cp.icr.io`, `cp` and the entitlement key. Another registry
(a mirror of the IBM images) needs its own credentials there, and the cluster
must redirect the IBM image names to it (`ImageDigestMirrorSet`): the operators
and the charts keep referring to `cp.icr.io/...` images.

### Storage

`global.storage` in `values/global.yaml`:

- `blockClass` (RWO): empty = the cluster default StorageClass.
- `fileClass` (RWX, e.g. CephFS or NFS): no default, required by App Connect
  (Dashboard, Designer mapping assist).

A chart setting (`storage.class`…) overrides them.

### Namespace

One namespace for CP4I: `CP4I_NAMESPACE` in `.env` (default `cp4i`). Every
chart is installed in it (`-n "$CP4I_NAMESPACE"`) and creates its resources
there: the release namespace is the CP4I namespace. With `scope: namespace`,
the operators go there too.

`cp4i-operators` creates the namespace (`--create-namespace`), plus
`datapower-nano-system` (Nano Gateway operator, fixed by the API Connect docs)
and, with `scope: cluster`, `ibm-common-services` (Foundational Services), each
with the pull secret `ibm-entitlement-key`.

### Versions

- `release` is the **operator** version, not the product version.
- `channel: ""` lets OLM use the package default channel. Set it to pin one.
- Operand `version` and `license` are taken from the installed operator by default.
  Set them in `values/<chart>.yaml` to pin them. They are mandatory with Argo CD
  and for offline rendering, where the operator cannot be queried.

### Operators

Every operator belongs to the `cp4i-operators` chart (cluster administrator):
CatalogSources, cert-manager, the Subscriptions of the products listed in
`subscribe` (`values/cp4i-operators.yaml`) and the Nano Gateway / Valkey
operators of API Connect, which OLM does not deliver. The product charts only
create instances: uninstalling one never removes an operator.

`global.operators.scope` in `values/global.yaml` only changes where the
operators go:

| | `namespace` (default) | `cluster` |
|---|---|---|
| Subscriptions | in the CP4I namespace | in `openshift-operators`, for every namespace |
| OperatorGroup | `cp4i-og`, created by `cp4i-operators` | none needed (`global-operators`) |
| Foundational Services (Keycloak) | in the CP4I namespace | in `ibm-common-services`, created by `cp4i-operators` |

Use the same scope for a given operator on the whole cluster: OLM refuses an
operator in a namespace already watched by the same cluster-wide operator.

The Nano Gateway operator runs in `datapower-nano-system`, the Valkey operator
in the CP4I namespace (namespace of the gateway), as in the API Connect docs.
Their CRDs are kept on `helm uninstall`: deleting a CRD deletes every resource
of its kind.

## Certificates

`cp4i-operators` installs the cert-manager Operator for Red Hat OpenShift
(`certManager` in its values), unless it is already installed. Its gate waits
for the cert-manager webhook.

The `mq` chart issues the queue manager certificates (`pki` in its values):

| Object | Purpose |
|---|---|
| ClusterIssuers `cp4i-mq-servers-ca`, `cp4i-mq-clients-ca` | CAs for the servers and the clients, self-signed root, CA secrets in `cert-manager` |
| Certificate `<qm>-server` (Secret `<qm>-server-tls`) | server certificate of a queue manager with `tls.enabled`: TLS channels (`spec.pki.keys`) and NativeHA replication. SANs: Service names and `*.<apps domain>` for the Route |
| Certificate `mq-clients-ca-trust` | its `ca.crt` is the clients CA, trusted by the queue managers (`spec.pki.trust`) for mutual TLS |
| `pki.clientCertificates` | client certificates (Secret `<name>-tls`, optional PKCS#12), the role in the OU, matched by `CHLAUTH SSLPEERMAP` |

`values/mq.yaml` deploys a NativeHA queue manager, `MQNATIVEHA`, with a mutual
TLS channel `TEST.SVRCONN`: a client certificate with `OU=producer` may put to
`TEST.*`, one with `OU=consumer` may get and browse.

## How a chart installs

`cp4i-operators` first, then the product charts: each one in a single
`helm upgrade --install`. The operators being installed beforehand, their CRDs
exist when a product chart creates its instances.

`helm upgrade --install` returns at once. It creates the resources and a *gate*
Job, `<release>-gate-<revision>`, that waits until they are ready and prints
its progress every 30 seconds. Follow it with the `oc logs -f job/...` command
printed in the release notes: it ends when the gate does, with ✓ or ✗.

- `cp4i-operators`: CatalogSources READY, each operator CSV Succeeded,
  cert-manager webhook and Nano Gateway / Valkey operators Available.
- Product charts: their instances (Platform Navigator Ready, Monitoring traces
  endpoint, queue managers Running, App Connect instances Ready, EEM instances
  Running, API Connect subsystems Running then the post-configuration Job).

The gate also waits for anything else the chart declares, e.g. in
`values/mq.yaml`:

```yaml
gate:
  extraRequires:
    - type: resource
      apiGroup: integration.ibm.com
      resource: platformnavigators
      name: cp4i-navigator
      for: condition=Ready
```

While it waits for an operator, the gate of `cp4i-operators` also checks its
Subscription: OLM does not retry a failed resolution on its own (typically
when a Subscription is created together with its CatalogSource, before the
catalog serves), so the gate annotates a `ResolutionFailed` Subscription every
minute to have OLM resolve it again.

Each chart can go without its gate: `--set gate.enabled=false` (or
`gate.enabled: false` in its values file). Nothing then waits for the chart:
check yourself that it is ready before installing the next one, e.g. after
`cp4i-operators`:

```bash
oc wait subscription --all -n "$CP4I_NAMESPACE" --for=jsonpath='{.status.state}'=AtLatestKnown --timeout=30m
oc wait csv --all -n "$CP4I_NAMESPACE" --for=jsonpath='{.status.phase}'=Succeeded --timeout=30m
```

If the gate times out (`gate.timeoutSeconds`), it prints why: no
OperatorGroup, the Subscription conditions (`ResolutionFailed`…), or the status
of the awaited resource. The Helm release itself stays `deployed`: run the
same command again to start a new gate.

The Platform Navigator discovers the kinds of instances only when it starts:
started before an operator, it does not list that operator's instances. When
an operator is added later, the gate of `cp4i-operators`
(`gate.refreshNavigator: true`) restarts the Navigator pod of the CP4I
namespace when it is older than the operator's CSV
(`↻ Platform Navigator …` in the gate log; the UI is back within a minute or
two). This happens once per operator install or upgrade.

## Deploying

### With make

```bash
make deploy                         # cp4i-operators, then PRODUCTS in this order
make install PRODUCT=mq             # one chart
make uninstall PRODUCT=mq
make status
make info                           # URLs, users and passwords of what is deployed
make lint                           # offline checks, both scopes
make template PRODUCT=mq            # offline rendering
```

Variables: `CHANNEL` (`cd` or `sc2`, default `cd`), `PRODUCTS` (default
`cp4i-platform monitoring mq appconnect eem apiconnect`). `cp4i-operators`
creates the namespaces and the `ibm-entitlement-key` pull secrets (registry
and credentials from `.env`).

### With Helm only

Run from the repository root. Each step ends with how to check it.

`helm upgrade --install` returns at once and prints, in its notes, the command
that follows the gate. Run it: every 30 seconds the gate prints what OLM is
doing (Subscription state and conditions, InstallPlan phase, CSV phase), and
the command ends when the gate does, e.g.

```
⏳ 0m12s operator ibm-common-service-operator: waiting for a Succeeded CSV in: openshift-operators
  … 3m40s ibm-common-service-operator: subscription=not resolved yet [BundleUnpacking] csv=none
  … 5m10s ibm-common-service-operator: subscription=UpgradePending installplan=Installing csv=ibm-common-service-operator.v4.19.4=Installing/InstallWaiting
✓ 5m55s operator ibm-common-service-operator: CSV Succeeded in openshift-operators
```

```
✓ all prerequisites of cp4i-operators are ready.
```

Move on to the next step only once the log ends with ✓. On a first install,
OLM can take several minutes before it even starts resolving the
Subscriptions.

**1. Entitlement key and chart dependencies**

```bash
set -a; . ./.env; set +a
helm dependency update charts/cp4i-operators
helm dependency update charts/cp4i-platform
helm dependency update charts/monitoring
helm dependency update charts/mq
helm dependency update charts/appconnect
helm dependency update charts/eem
helm dependency update charts/apiconnect
helm dependency update charts/webmethods-int
helm dependency update charts/webmethods-b2b
```

Check:

```bash
[ -n "$CR_PASSWORD" ] && echo "registry $CR_URL, user $CR_USERNAME, password loaded"
echo "$CP4I_NAMESPACE"         # CP4I namespace (.env)
ls charts/*/charts/            # cp4i-lib-<version>.tgz in each chart
```

**2. Charts, in this order**

`cp4i-operators` creates the CP4I namespace and the pull secrets. Each chart
has its own README: what it installs, its prerequisites and
settings, the install command, how to follow it (with or without its gate) and
how to check it. Move on to the next chart only once the previous one is
ready.

| # | Chart |
|---|---|
| 1 | [`cp4i-operators`](charts/cp4i-operators/README.md) |
| 2 | [`cp4i-platform`](charts/cp4i-platform/README.md) |
| 3 | [`monitoring`](charts/monitoring/README.md) |
| 4 | [`mq`](charts/mq/README.md) |
| 5 | [`appconnect`](charts/appconnect/README.md) |
| 6 | [`eem`](charts/eem/README.md) |
| 7 | [`apiconnect`](charts/apiconnect/README.md) |
| 8 | [`webmethods-int`](charts/webmethods-int/README.md) |
| 9 | [`webmethods-b2b`](charts/webmethods-b2b/README.md) |

The `-n` of every command is `$CP4I_NAMESPACE`, so each release sits next to
its resources.

**End-to-end flow: API Connect → App Connect → MQ**

`POST` on the demo API goes through the Nano Gateway (client id checked
against the subscription), App Connect (`hello-mq`) puts the body on
`TEST.QUEUE` and returns it. The runtime `hello-mq` is not deployed by the
charts: build and host its BAR (`samples/ace`, see
[`charts/appconnect/README.md`](charts/appconnect/README.md#sample-flow)),
then declare it in `values/appconnect.yaml`; Integration Monitoring shows the traces. `make
info` prints the URL, the client id and the test command; the test is in
[`charts/apiconnect/README.md`](charts/apiconnect/README.md#check).

### With Argo CD

One Application per chart, with the same value files in `valueFiles`, plus the
operand `version` and `license` values. The `cp4i-operators` Application comes
first (e.g. an earlier sync-wave in an app of apps): its gate is a Sync hook,
so it is Healthy only once the operators are installed. The product
Applications then find their CRDs.

## Charts

| Chart | Status |
|---|---|
| `cp4i-lib` | available |
| `cp4i-operators` | available: CatalogSources, cert-manager, Subscriptions, Nano Gateway / Valkey operators |
| `cp4i-platform` | available |
| `monitoring` | available: Monitoring instance, traces token |
| `appconnect` | available: Dashboard, Switch Server, Designer, Configurations, IntegrationRuntimes, traces to Integration Monitoring |
| `mq` | available: QueueManagers (single instance / NativeHA), MQSC and INI ConfigMaps, TLS / mutual TLS certificates, traces to Integration Monitoring |
| `eem` | available: Event Manager (Platform Navigator users), Event Gateways, traces to Integration Monitoring |
| `apiconnect` | available: Management, Analytics, Nano Gateway, webMethods Developer Portal, post-configuration (Ansible) |
| `webmethods-int` | available: WebMethodsIntegration instance, WebMethodsIntegrationRuntimes (CD only) |
| `webmethods-b2b` | available: B2BInstance (CD only) |
