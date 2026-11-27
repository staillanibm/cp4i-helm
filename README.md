# cp4i-helm

Helm charts to deploy IBM Cloud Pak for Integration (CP4I) on OpenShift, with
Helm alone, with `make`, or with Argo CD / OpenShift GitOps.

## Quick start

```bash
cp .env.example .env            # set ENTITLEMENT_KEY
$EDITOR values/global.yaml      # namespace, operators.scope, license.accept: true
make deploy                     # catalogs, cert-manager, namespace, Platform Navigator, MQ
```

## Layout

```
charts/
  cp4i-lib/        shared helpers (library chart)
  cp4i-cluster/    operator catalogs, cert-manager – once per cluster
  cp4i-platform/   OperatorGroup, Foundational services, Platform Navigator – once per namespace
  mq/              IBM MQ queue managers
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
2. `values/global.yaml`: target namespace, operator scope and license acceptance.
3. `values/<chart>.yaml`: the chart's own settings. `charts/<chart>/values.yaml`
   documents all of them.
4. `values/<chart>.local.yaml`, if present: git-ignored personal overrides.

Secrets are not in values files: the entitlement key comes from `.env`.

### Namespace

`global.namespace` in `values/global.yaml` (default `cp4i`) is where the instances
are created, and the operators too with `scope: namespace`. To put one product
elsewhere, set `namespace:` in its `values/<chart>.yaml`. The Helm release is
stored in that same namespace. `cp4i-cluster` always lives in
`openshift-operators`.

### Versions

- `release` is the **operator** version, not the product version.
- `channel: ""` lets OLM use the package default channel. Set it to pin one.
- Operand `version` and `license` are taken from the installed operator by default.
  Set them in `values/<chart>.yaml` to pin them. They are mandatory with Argo CD
  and for offline rendering, where the operator cannot be queried.

### Operator scope

`global.operators.scope` in `values/global.yaml`:

| | `namespace` (default) | `cluster` |
|---|---|---|
| Operators | in the CP4I namespace | in `openshift-operators`, for every namespace |
| Subscriptions | created by `cp4i-platform` and by each product chart | all created by `cp4i-cluster` (`clusterOperators.subscribe` in `values/cp4i-cluster.yaml`) |
| OperatorGroup | created by `cp4i-platform` | none needed |

A Subscription always belongs to the chart that matches its scope, so uninstalling
a product from one namespace never removes an operator other namespaces use.

## Certificates

`cp4i-cluster` installs the cert-manager Operator for Red Hat OpenShift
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

Each chart is one Helm release that holds both its operator Subscription and its
instances, and can be installed at any time, in any order:

1. **First `helm upgrade --install`**: creates the Subscription and waits, through a
   *gate* Job, until the operator is ready. Instances are not created yet: Helm
   cannot create a resource whose CRD does not exist.
2. **Same command again**: the CRDs now exist, so the instances are created. The
   release notes say when this second run is needed.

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

If the gate times out, it prints why: no OperatorGroup, the Subscription
conditions (`ResolutionFailed`…), or the status of the awaited resource.

## Deploying

### With make

```bash
make deploy                         # everything, in the order of PRODUCTS
make install PRODUCT=mq             # one chart (runs both passes)
make uninstall PRODUCT=mq
make status
make lint                           # offline checks, both scopes
make template PRODUCT=mq            # offline rendering
```

Variables: `CHANNEL` (`cd` or `sc2`, default `cd`), `PRODUCTS` (default
`cp4i-platform mq`). Each namespace is created, with the `ibm-entitlement-key`
secret, before its first chart is installed.

### With Helm only

```bash
F="-f versions/cd.yaml -f values/global.yaml"

for c in cp4i-cluster cp4i-platform mq; do helm dependency update charts/$c; done

oc create namespace cp4i
oc create secret docker-registry ibm-entitlement-key -n cp4i \
  --docker-server=cp.icr.io --docker-username=cp --docker-password=<ENTITLEMENT_KEY>

helm upgrade --install cp4i-cluster charts/cp4i-cluster -n openshift-operators $F -f values/cp4i-cluster.yaml --timeout 30m

# -n: the namespace set in values/global.yaml, so the release sits next to its resources
# run each of these twice: operator first, then instances (scope=namespace)
helm upgrade --install cp4i-platform charts/cp4i-platform -n cp4i $F -f values/cp4i-platform.yaml --timeout 30m
helm upgrade --install mq charts/mq -n cp4i $F -f values/mq.yaml --timeout 30m
```

### With Argo CD

One Application per chart, with the same value files in `valueFiles`, plus the
operand `version` and `license` values. Argo CD renders with the cluster's API
versions, so it adds the instances on its own once the operator is installed.
To create everything in a single sync instead, set `global.instances: always`:
instances carry `SkipDryRunOnMissingResource=true` and later sync-waves than the
Subscription and the gate.

## Charts

| Chart | Status |
|---|---|
| `cp4i-lib` | available |
| `cp4i-cluster` | available |
| `cp4i-platform` | available |
| `mq` | available: QueueManagers (single instance / NativeHA), MQSC and INI ConfigMaps, TLS / mutual TLS certificates |
| `appconnect`, `eem`, `apiconnect` | planned |
