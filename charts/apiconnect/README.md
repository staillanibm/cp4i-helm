# apiconnect

IBM API Connect, one CR per subsystem with the smallest profiles (one replica
each), then their registration in Cloud Manager:

- `management` (Cloud Manager, API Manager). Its users are those of API
  Connect's own registries (`admin`, `api-manager-lur`): the Platform
  Navigator single sign-on is only available to a Management created by the
  global `APIConnectCluster` CR;
- `analytics`;
- `ngw`, the Nano Gateway, with its Valkey `valkey` (one standalone instance,
  TLS, Secret `valkey-secret` generated the first time). With
  `nanoGateway.valkey.builtin: false` it uses an existing Redis 7+ compatible
  database (`nanoGateway.redis`) and the chart does not deploy Valkey;
- `devportal`, the webMethods Developer Portal.

Endpoints: `apic-<name>-<namespace>.<apps domain>` (domain read from the
cluster).

Once the subsystems are Running, the Job `apiconnect-postconfig-<revision>`
runs the Ansible playbook of `files/ansible` (image built in the cluster:
BuildConfig and ImageStream `apiconnect-postconfig`). Every step is
idempotent; the Job runs again at each upgrade. The playbook:

- connects the mail server: the chart's MailPit, whose web UI shows the mails;
- creates the provider org `demo-org` and its owner `demo-owner`;
- registers Analytics, the Nano Gateway and the Developer Portal in Cloud
  Manager;
- creates the catalog `sandbox-nano` (Nano Gateway + Developer Portal) and its
  consumer org `sandbox-nano-org`;
- sends the traces of the Nano Gateway to Integration Monitoring: an exporter
  `otlp_grpc/e2em` and a pipeline `traces/e2em` in the configuration of its
  analytics collector (`ngw-collector-config`), as documented for the offload
  of analytics data;
- publishes the demo API `hello-mq` (`files/apic/hello-mq.zip`, API Studio
  project in `samples/apic/hello-mq`) to `sandbox-nano`, subscribes the test
  application `hello-mq-app`, and stores its client id and URL in the Secret
  `hello-mq-api`.

## Prerequisites

- `cp4i-operators` installed, its gate ended with ✓: `apiconnect` in
  `subscribe`, and `nano.enabled: true` for the Nano Gateway (Nano Gateway
  and Valkey operators; Gateway API, OpenShift 4.19 or later).
- For the traces of the Nano Gateway (`nanoGateway.monitoring.enabled`):
  `monitoring` installed, its gate ended with ✓.
- For the demo API to answer: an App Connect runtime `hello-mq`, which the
  `appconnect` chart does not deploy (see "Sample flow" in
  `charts/appconnect/README.md`).
- Wildcard routes allowed: the Nano Gateway serves the APIs on
  `wildcard.nanogw-<namespace>.<apps domain>`, which the default OpenShift
  router refuses (`RouteNotAdmitted`). Once per cluster (cluster-wide setting;
  the router pods restart, one at a time):

```bash
oc patch ingresscontroller default -n openshift-ingress-operator --type=merge \
  -p '{"spec":{"routeAdmission":{"wildcardPolicy":"WildcardsAllowed"}}}'
oc rollout status deploy/router-default -n openshift-ingress
```

## Configuration

`values/apiconnect.yaml` (all settings: `values.yaml`):

| Value | Purpose |
|---|---|
| `management`, `analytics`, `nanoGateway`, `devPortal` | `enabled`, `name`, `profile` |
| `nanoGateway.valkey.builtin` | Valkey of the chart, or an existing Redis (`nanoGateway.redis`) |
| `nanoGateway.monitoring.enabled` | traces of the Nano Gateway to Integration Monitoring |
| `postConfig.enabled` | post-configuration Job; `providerOrg`, `catalogs`, `demoApi`, `mailServer` |
| `gate.enabled` | gate Job (see below) |

## Install

```bash
set -a; . ./.env; set +a          # CR_URL, CR_USERNAME, CR_PASSWORD, CP4I_NAMESPACE
helm dependency update charts/apiconnect
helm upgrade --install apiconnect charts/apiconnect -n "$CP4I_NAMESPACE" \
  -f versions/cd.yaml -f values/global.yaml -f values/apiconnect.yaml
```

## Follow

With the gate (default): it waits for each subsystem to be Running, then for
the post-configuration Job (about 30 minutes):

```bash
oc logs -f job/apiconnect-gate-1 -n "$CP4I_NAMESPACE" --pod-running-timeout=5m   # gate-<revision>
```

Without the gate (`--set gate.enabled=false`); `-1` is the release revision:

```bash
oc wait managementcluster/management analyticscluster/analytics nanogatewaycluster/ngw devportalcluster/devportal \
  -n "$CP4I_NAMESPACE" --for=jsonpath='{.status.phase}'=Running --timeout=60m
oc wait job/apiconnect-postconfig-1 -n "$CP4I_NAMESPACE" --for=condition=Complete --timeout=20m
```

## Check

```bash
helm status apiconnect -n "$CP4I_NAMESPACE"                                            # STATUS: deployed
oc get managementcluster,analyticscluster,nanogatewaycluster,devportalcluster -n "$CP4I_NAMESPACE"   # PHASE: Running
oc get pods valkey-0 -n "$CP4I_NAMESPACE"                                              # 1/1
oc get route ngw-nanogw -n "$CP4I_NAMESPACE" \
  -o jsonpath='{.status.ingress[0].conditions[0].type}={.status.ingress[0].conditions[0].status}{"\n"}'   # Admitted=True
oc logs job/apiconnect-postconfig-1 -n "$CP4I_NAMESPACE"                               # PLAY RECAP: failed=0
oc get route apiconnect-mailpit -n "$CP4I_NAMESPACE"                                   # MailPit web UI
```

Cloud Manager: user `admin`, password:

```bash
oc get secret management-admin-secret -n "$CP4I_NAMESPACE" -o jsonpath='{.data.password}' | base64 -d; echo
```

Test the end-to-end flow, once a runtime `hello-mq` is deployed: `POST` on
the demo API goes through the Nano Gateway (client id checked), App Connect
(`hello-mq`) puts the body on `TEST.QUEUE` and returns it. Integration Monitoring shows two traces per call: the Nano
Gateway, and App Connect → MQ.

```bash
URL=$(oc get secret hello-mq-api -n "$CP4I_NAMESPACE" -o jsonpath='{.data.url}' | base64 -d)
CID=$(oc get secret hello-mq-api -n "$CP4I_NAMESPACE" -o jsonpath='{.data.client_id}' | base64 -d)
curl -sk -X POST "$URL" -H "X-IBM-Client-Id: $CID" -H 'Content-Type: text/plain' -d 'hello from APIC'   # 200, echoes the body
curl -sk -X POST "$URL" -d x                                                                              # 401 without client id
```

Two traces, not one: the Nano runtime 1.1.0 sends App Connect an empty
`traceparent` (`00-000…0-000…0-01`), so App Connect starts its own trace. The
Nano Gateway trace (component `dpn-runtime`) is not recognized as API Connect:
"Starts with" is empty, no business map.

The runtime of the demo API keeps one replica: its product sets its
autoscaling (`spec.extensions.dp-nano-gateway.spec.autoScaling`, HPA from one
replica, no `toZero`), allowed by Allow Overrides on the gateway service (set
by the post-configuration). Without it, the gateway scales a runtime to zero
after 60 s without request and the next call waits about 5 s.

The Nano Gateway and Valkey operators and their CRDs
(`charts/cp4i-operators/files/nanogateway`, `files/valkey`) come from the API Connect 12.1.1.4
operator release files: keep them in step with the API Connect version.

## Rebuild the demo API

After a change in `samples/apic/hello-mq` (`apim-cli`, Node.js 24), from the
repository root, then upgrade the release:

```bash
cd samples/apic && apic lint hello-mq --localDir . \
  && apic build hello-mq --localDir . --output ../../charts/apiconnect/files/apic/hello-mq.zip
```

## Uninstall

```bash
helm uninstall apiconnect -n "$CP4I_NAMESPACE"
```

The generated Secrets (admin password, `valkey-secret`) are kept: the
subsystems find their data again at the next install.
