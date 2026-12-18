# appconnect

IBM App Connect: the Dashboard `ace-dashboard`, the Switch Server
`ace-switch-server`, the Designer `ace-designer-ai` (with mapping assist), the
Configurations and the IntegrationRuntimes of `values/appconnect.yaml`.

For the runtimes that use them, the chart generates:

- `<runtime>-server-conf`: the `server.conf.yaml` override of the runtime
  (OpenTelemetry endpoint read from the Monitoring status, MQ key repository);
- the Job `appconnect-prepare` (pre-install / pre-upgrade hook, App Connect
  server image), which writes the Secrets of the Configurations:
  - `e2em-vault-key`: the vault key, generated the first time, then reused;
  - `e2em-vault`: the vault with the Integration Monitoring token
    (`monitoring.enabled`);
  - `ace-mq-client.kdb` / `ace-mq-client.sth`: the MQ key repository with the
    client certificate (label `aceclient`), the clients CA and the servers CA
    (`mqClient.enabled`).

`values/appconnect.yaml` declares no runtime: add yours to
`integrationRuntimes`, with the URL of their BAR files (`barURL`).

## Prerequisites

- `cp4i-operators` installed, its gate ended with ✓ (`appconnect` in
  `subscribe`).
- A file (RWX) StorageClass: `global.storage.fileClass` in
  `values/global.yaml` (Dashboard, mapping assist).
- For a runtime with `monitoring.enabled`: `monitoring` installed, its gate
  ended with ✓ (traces endpoint).
- For a runtime with `mqClient.enabled`: `mq` installed, its gate ended with ✓
  (client certificate `ace-mq-client`).

## Configuration

`values/appconnect.yaml` (all settings: `values.yaml`):

| Value | Purpose |
|---|---|
| `dashboard`, `switchServer`, `designer` | `enabled`, `name`, sizing, storage |
| `configurations[]` | Configurations (`data`, `contents` or `secretName`) |
| `integrationRuntimes[]` | runtimes: `barURL`, `configurations`, `monitoring.enabled` (traces), `mqClient.enabled` (MQ key repository, `SSLCertificateLabel: aceclient`) |
| `gate.enabled` | gate Job (see below) |

## Install

```bash
set -a; . ./.env; set +a          # CR_URL, CR_USERNAME, CR_PASSWORD, CP4I_NAMESPACE
helm dependency update charts/appconnect
helm upgrade --install appconnect charts/appconnect -n "$CP4I_NAMESPACE" \
  -f versions/cd.yaml -f values/global.yaml -f values/appconnect.yaml \
  --timeout 15m
```

- `--timeout 15m`: `helm upgrade` waits for the `appconnect-prepare` Job, when
  a runtime needs it (pulling the App Connect image the first time can take a
  few minutes).
- With runtimes: the operator appends its own Configurations to
  `spec.configurations` of each runtime (`<runtime>-ir-adminssl`…). If an
  upgrade then fails with `conflict with "manager" …`, run it again with
  `--force-conflicts`: Helm takes the field over, and the chart keeps the
  operator's entries, so none is removed. Not needed otherwise: it would
  silently override any other conflicting field.

## Follow

With the gate (default): it waits for the Dashboard, the Switch Server, the
Designer and each runtime to be Ready (Designer: about 10 minutes):

```bash
oc logs -f job/appconnect-gate-1 -n "$CP4I_NAMESPACE" --pod-running-timeout=5m   # gate-<revision>
```

Without the gate (`--set gate.enabled=false`):

```bash
oc wait dashboard/ace-dashboard switchserver/ace-switch-server designerauthoring/ace-designer-ai \
  -n "$CP4I_NAMESPACE" --for=jsonpath='{.status.phase}'=Ready --timeout=25m
```

## Check

```bash
helm status appconnect -n "$CP4I_NAMESPACE"                                      # STATUS: deployed
oc get dashboard,switchserver,designerauthoring -n "$CP4I_NAMESPACE"             # READY True
oc get configuration -n "$CP4I_NAMESPACE"                                        # public-barauth…
oc get integrationruntime -n "$CP4I_NAMESPACE"                                   # your runtimes: Ready
```

The Dashboard and the Designer are listed in the Platform Navigator.

## Sample flow

`samples/ace` holds the sources of a sample flow (application `HelloMQ`,
policy project `MQNativeHA`): `POST /hello` puts the request body on
`TEST.QUEUE` of `mq-nativeha` (mutual TLS, `mqClient.enabled`) and returns it.
Build its BAR with `ibmint` in the App Connect server image (podman logged in
to `$CR_URL` with `$CR_USERNAME` / `$CR_PASSWORD`), from the repository root, host it
where the cluster can download it, then add a runtime `hello-mq` with that
`barURL`:

```bash
mkdir -p build
podman run --rm --platform linux/amd64 -e LICENSE=accept \
  -v "$PWD/samples/ace:/src:ro" -v "$PWD/build:/out" \
  --entrypoint bash cp.icr.io/cp/appc/ace-server-prod:13.0.9.1-r1-20261102-113743 -c \
  'cp -r /src /tmp/ws && ibmint package --input-path /tmp/ws --output-bar-file /out/hello-mq.bar --project HelloMQ --project MQNativeHA'
```

## Uninstall

```bash
helm uninstall appconnect -n "$CP4I_NAMESPACE"
```

The Secrets written by `appconnect-prepare` are kept (vault key, vault, MQ key
repository).
