# cp4i-helm

Helm charts to deploy IBM Cloud Pak for Integration (CP4I) on OpenShift, with
Helm alone, with `make`, or with Argo CD / OpenShift GitOps.

## Quick start

```bash
cp .env.example .env            # set ENTITLEMENT_KEY
$EDITOR values/global.yaml      # namespace, operators.scope, license.accept: true
make deploy                     # catalogs, cert-manager, namespace, Platform Navigator, Monitoring, MQ, App Connect
```

## Layout

```
charts/
  cp4i-lib/        shared helpers (library chart)
  cp4i-cluster/    operator catalogs, cert-manager – once per cluster
  cp4i-platform/   OperatorGroup, Foundational services, Platform Navigator – once per namespace
  monitoring/      IBM Integration Monitoring (end-to-end monitoring)
  mq/              IBM MQ queue managers
  appconnect/      IBM App Connect: Dashboard, Switch Server, Designer, runtimes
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

### Storage

`global.storage` in `values/global.yaml`:

- `blockClass` (RWO): empty = the cluster default StorageClass.
- `fileClass` (RWX, e.g. CephFS or NFS): no default, required by App Connect
  (Dashboard, Designer mapping assist).

A chart setting (`storage.class`…) overrides them.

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

1. **`helm upgrade --install`** returns at once. It creates the Subscription and a
   *gate* Job, `<release>-gate-<revision>`, that waits until the operator is
   ready and prints its progress every 30 seconds. Follow it with the
   `oc logs -f job/...` command printed in the release notes: it ends when the
   gate does, with ✓ or ✗.
2. **Same command again, once the gate succeeded** (only when the operator was
   not installed yet, i.e. with `scope: namespace`): the CRDs now exist, so the
   instances are created. Helm cannot create a resource whose CRD does not
   exist. The release notes say when this second run is needed.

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

While it waits for an operator whose Subscription the chart owns, the gate
also checks it: OLM does not retry a failed resolution on its own (typically
when a Subscription is created together with its CatalogSource, before the
catalog serves), so the gate annotates a `ResolutionFailed` Subscription every
minute to have OLM resolve it again.

If the gate times out (`gate.timeoutSeconds`, 25 minutes), it prints why: no
OperatorGroup, the Subscription conditions (`ResolutionFailed`…), or the status
of the awaited resource. The Helm release itself stays `deployed`: run the
same command again to start a new gate.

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
`cp4i-platform monitoring mq appconnect`). Each namespace is created, with the `ibm-entitlement-key`
secret, before its first chart is installed.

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
✓ all prerequisites of cp4i-cluster are ready.
```

Move on to the next step only once the log ends with ✓. On a first install,
OLM can take several minutes before it even starts resolving the
Subscriptions.

**1. Entitlement key and chart dependencies**

```bash
set -a; . ./.env; set +a
helm dependency update charts/cp4i-cluster
helm dependency update charts/cp4i-platform
helm dependency update charts/mq
```

Check:

```bash
[ -n "$ENTITLEMENT_KEY" ] && echo "ENTITLEMENT_KEY loaded"
ls charts/*/charts/            # cp4i-lib-<version>.tgz in each chart
```

**2. Namespace and pull secret**

```bash
oc create namespace cp4i
oc create secret docker-registry ibm-entitlement-key -n cp4i \
  --docker-server=cp.icr.io --docker-username=cp --docker-password="$ENTITLEMENT_KEY"
```

Check:

```bash
oc get secret ibm-entitlement-key -n cp4i      # TYPE kubernetes.io/dockerconfigjson
```

**3. Catalogs, cert-manager and cluster-wide operators**

```bash
helm upgrade --install cp4i-cluster charts/cp4i-cluster -n openshift-operators \
  -f versions/cd.yaml -f values/global.yaml -f values/cp4i-cluster.yaml
```

Follow (command from the release notes; `-1` is the release revision):

```bash
oc logs -f job/cp4i-cluster-gate-1 -n openshift-operators --pod-running-timeout=5m
# or, without the gate, the OLM objects themselves (one type per watch):
oc get subscriptions.operators.coreos.com -n openshift-operators -w \
  -o custom-columns=NAME:.metadata.name,STATE:.status.state,CSV:.status.currentCSV
oc get csv -n openshift-operators -w
```

Check:

```bash
helm status cp4i-cluster -n openshift-operators                     # STATUS: deployed
oc get catalogsource -n openshift-marketplace \
  -o custom-columns=NAME:.metadata.name,STATE:.status.connectionState.lastObservedState   # READY
oc get csv -n cert-manager-operator                                  # cert-manager-operator  Succeeded
oc get deploy -n cert-manager                                        # cert-manager, -cainjector, -webhook 1/1
oc get subscriptions.operators.coreos.com -n openshift-operators     # scope=cluster: ibm-common-service-operator,
                                                                     #   ibm-integration-platform-navigator, ibm-mq,
                                                                     #   ibm-integration-monitoring
oc get csv -n openshift-operators | grep -E 'ibm-common-service|navigator|ibm-mq|integration-monitoring'   # Succeeded
```

**4. Platform Navigator**

The `-n` of this step and the next one is the namespace set in
`values/global.yaml`, so the release sits next to its resources. With
`scope: namespace`, run each of them twice: operator first, then instances.

```bash
helm upgrade --install cp4i-platform charts/cp4i-platform -n cp4i \
  -f versions/cd.yaml -f values/global.yaml -f values/cp4i-platform.yaml
```

Follow:

```bash
oc logs -f job/cp4i-platform-gate-1 -n cp4i --pod-running-timeout=5m
```

Check (the Platform Navigator takes 20 to 40 minutes to become Ready):

```bash
helm status cp4i-platform -n cp4i                          # STATUS: deployed
oc get platformnavigator cp4i-navigator -n cp4i -w         # READY: True
```

Console URL and first login (temporary password, to be changed at first login):

```bash
oc get platformnavigator cp4i-navigator -n cp4i -o jsonpath='{.status.endpoints[?(@.name=="navigator")].uri}{"\n"}'
oc extract secret/integration-admin-initial-temporary-credentials -n ibm-common-services --to=-
```

**5. Integration Monitoring (end-to-end monitoring)**

With `scope: cluster`, its operator comes from step 3 (`integrationMonitoring`
in `values/cp4i-cluster.yaml`). The gate waits for the operator, then for the
`Monitoring` instance to be Ready (timeout 40 minutes): the queue managers of
step 6 read its endpoint.

```bash
helm upgrade --install monitoring charts/monitoring -n cp4i \
  -f versions/cd.yaml -f values/global.yaml -f values/monitoring.yaml
```

Follow:

```bash
oc logs -f job/monitoring-gate-1 -n cp4i --pod-running-timeout=5m
```

Check:

```bash
helm status monitoring -n cp4i                              # STATUS: deployed
oc get monitoring e2e-monitoring -n cp4i -w                 # Ready
oc get monitoring e2e-monitoring -n cp4i \
  -o jsonpath='{range .status.endpoints[*]}{.name}: {.uri}{"\n"}{end}'   # ui (console), grpcs (traces)
oc get secret e2em -n cp4i                                  # TYPE kubernetes.io/service-account-token, DATA 3
oc get rolebinding e2e-monitoring-e2em-traces -n cp4i
```

**6. MQ**

`monitoring.enabled: true` in `values/mq.yaml` sends the traces of the queue
manager to the `Monitoring` instance of step 5, which must be Ready first.

The MQ operator writes the defaults of `spec.telemetry` into the QueueManager
(`instana.enabled: false`). The first time a release sets that field, Helm
(server-side apply) refuses with `conflict with "manager" …`: add
`--force-conflicts` to that one `helm upgrade`, so that Helm takes the field
over.

```bash
helm upgrade --install mq charts/mq -n cp4i \
  -f versions/cd.yaml -f values/global.yaml -f values/mq.yaml
```

Follow:

```bash
oc logs -f job/mq-gate-1 -n cp4i --pod-running-timeout=5m
```

Check:

```bash
helm status mq -n cp4i                                        # STATUS: deployed
oc get clusterissuer                                          # cp4i-mq-selfsigned, -servers-ca, -clients-ca  READY True
oc get certificate -n cert-manager                            # cp4i-mq-servers-ca, cp4i-mq-clients-ca  READY True
oc get certificate -n cp4i                                    # mq-nativeha-server, mq-clients-ca-trust,
                                                              #   mq-test-producer, mq-test-consumer  READY True
oc get queuemanager mq-nativeha -n cp4i -w                    # PHASE: Running
oc get pods -n cp4i -l app.kubernetes.io/instance=mq-nativeha # 3 pods, one 1/1 (active), two 0/1 (replicas)
oc exec -n cp4i mq-nativeha-ibm-mq-0 -- dspmq -o nativeha -x  # one Active, two Replica, all INSYNC(yes)
oc get route -n cp4i | grep mq-nativeha                       # qm route (TLS passthrough) and web console
oc get queuemanager mq-nativeha -n cp4i -o jsonpath='{.spec.telemetry}{"\n"}'   # instana enabled, agentHost = Monitoring
```

**7. App Connect**

Dashboard, Switch Server, Designer (with mapping assist), the Configurations
and the IntegrationRuntimes of `values/appconnect.yaml`. With `scope: cluster`,
the operator comes from step 3 (`appconnect` in `values/cp4i-cluster.yaml`).

`values/appconnect.yaml` declares the sample runtime `hello-mq` (`samples/ace`):
`POST /hello` puts the request body on `TEST.QUEUE` of `mq-nativeha` (mutual
TLS, client certificate `ace-mq-client` of `values/mq.yaml`, so step 6 must be
up to date) and returns it, with traces to Integration Monitoring. The chart
generates what it needs:

- `appconnect-bars`: an HTTP server for the BAR files of the chart
  (`charts/appconnect/files/bars`);
- `hello-mq-server-conf`: the `server.conf.yaml` override of the runtime
  (OpenTelemetry endpoint read from the Monitoring status, MQ key repository);
- the Job `appconnect-prepare` (pre-install / pre-upgrade hook, App Connect
  server image), which writes the Secrets of the Configurations below:
  - `e2em-vault-key`: the vault key, generated the first time, then reused;
  - `e2em-vault`: the vault (`ibmint`) with the Integration Monitoring token;
  - `ace-mq-client.kdb` / `ace-mq-client.sth`: the MQ key repository (`runmqakm`)
    with the client certificate (label `aceclient`), the clients CA and the
    servers CA.

`helm upgrade` waits for that Job (pulling the App Connect image the first time
can take a few minutes, hence `--timeout 15m`). Its Secrets are kept on
`helm uninstall`.

The operator appends its own Configurations to `spec.configurations` of each
runtime (`<runtime>-ir-adminssl`, `<runtime>-mcp-ba-creds`): it then co-owns
that list, and Helm's server-side apply refuses to change it without
`--force-conflicts`. The chart keeps those entries, so forcing does not remove
them.

```bash
helm upgrade --install appconnect charts/appconnect -n cp4i \
  -f versions/cd.yaml -f values/global.yaml -f values/appconnect.yaml \
  --timeout 15m --force-conflicts
```

Follow:

```bash
oc logs -f job/appconnect-gate-1 -n cp4i --pod-running-timeout=5m   # gate-<revision>
```

Check:

```bash
helm status appconnect -n cp4i                                      # STATUS: deployed
oc get dashboard,switchserver,designerauthoring -n cp4i             # READY True (Designer: ~10 min)
oc get designerauthoring ace-designer-ai -n cp4i -w                 # -w: one resource type only
oc logs job/appconnect-prepare -n cp4i                              # ✓ vault key, vault, MQ key repository
oc get configuration -n cp4i                                        # public-barauth, hello-mq-server-conf, e2em-vault…
oc get integrationruntime hello-mq -n cp4i -w                       # Ready
```

The Dashboard and the Designer are listed in the Platform Navigator.

Test `hello-mq` (a message on `TEST.QUEUE`, a trace in Integration Monitoring):

```bash
oc exec deploy/hello-mq-ir -n cp4i -c runtime -- \
  curl -s -d 'hello from ACE' http://localhost:7800/hello          # echoes the body
for i in 0 1 2; do oc exec mq-nativeha-ibm-mq-$i -n cp4i -- bash -c \
  "echo 'DISPLAY QLOCAL(TEST.QUEUE) CURDEPTH' | runmqsc MQNATIVEHA" 2>/dev/null | grep CURDEPTH; done   # active instance
```

**Your own runtimes**

`integrationRuntimes[]` in `values/appconnect.yaml`: `barURL` (with the
`public-barauth` Configuration for servers without authentication),
`configurations`, and optionally:

- `monitoring.enabled: true`: traces to Integration Monitoring;
- `mqClient.enabled: true`: the MQ key repository above, for MQEndpoint policies
  with `useSSL` and `SSLCertificateLabel: aceclient`.

**Rebuild the sample BAR**

`samples/ace` holds the sources (application `HelloMQ`, policy project
`MQNativeHA`). Build with `ibmint` in the App Connect server image (podman
logged in to `cp.icr.io` with the entitlement key), then upgrade the release:

```bash
podman run --rm --platform linux/amd64 -e LICENSE=accept \
  -v "$PWD/samples/ace:/src:ro" -v "$PWD/charts/appconnect/files/bars:/out" \
  --entrypoint bash cp.icr.io/cp/appc/ace-server-prod:13.0.9.1-r1-20261102-113743 -c \
  'cp -r /src /tmp/ws && ibmint package --input-path /tmp/ws --output-bar-file /out/hello-mq.bar --project HelloMQ --project MQNativeHA'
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
| `monitoring` | available: Monitoring instance, traces token |
| `appconnect` | available: Dashboard, Switch Server, Designer, Configurations, IntegrationRuntimes, traces to Integration Monitoring |
| `mq` | available: QueueManagers (single instance / NativeHA), MQSC and INI ConfigMaps, TLS / mutual TLS certificates, traces to Integration Monitoring |
| `eem`, `apiconnect` | planned |
