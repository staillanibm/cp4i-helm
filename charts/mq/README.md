# mq

IBM MQ queue managers (`queueManagers`: single instance or NativeHA), with
their MQSC and INI ConfigMaps, and their certificates (`pki`, cert-manager):

| Object | Purpose |
|---|---|
| ClusterIssuers `cp4i-mq-servers-ca`, `cp4i-mq-clients-ca` | CAs for the servers and the clients, self-signed root, CA secrets in `cert-manager` |
| Certificate `<qm>-server` (Secret `<qm>-server-tls`) | server certificate of a queue manager with `tls.enabled`: TLS channels and NativeHA replication |
| Certificate `mq-clients-ca-trust` | the clients CA, trusted by the queue managers for mutual TLS |
| `pki.clientCertificates` | client certificates (Secret `<name>-tls`), the role in the OU, matched by `CHLAUTH SSLPEERMAP` |

`values/mq.yaml` deploys the NativeHA queue manager `mq-nativeha`
(`MQNATIVEHA`), with the queue `TEST.QUEUE` and the mutual TLS channel
`TEST.SVRCONN`: a client certificate with `OU=producer` may put to `TEST.*`,
one with `OU=consumer` may get and browse. `ace-mq-client` is the client
certificate of the App Connect runtimes with `mqClient.enabled`.

## Prerequisites

- `cp4i-operators` installed, its gate ended with ✓ (`mq` in `subscribe`,
  cert-manager).
- With `monitoring.enabled` on a queue manager: `monitoring` installed and its
  gate ended with ✓. The chart reads the traces endpoint when it renders, so
  it also needs a cluster to render.

## Configuration

`values/mq.yaml` (all settings: `values.yaml`):

| Value | Purpose |
|---|---|
| `queueManagers[]` | `name`, `qmName`, `availability` (`SingleInstance`, `NativeHA`), `storage`, `tls`, `monitoring.enabled`, `ini`, `mqsc` |
| `pki.clientCertificates[]` | client certificates (`name`, `ou`) |
| `gate.enabled` | gate Job (see below) |

## Install

```bash
set -a; . ./.env; set +a          # CR_URL, CR_USERNAME, CR_PASSWORD, CP4I_NAMESPACE
helm dependency update charts/mq
helm upgrade --install mq charts/mq -n "$CP4I_NAMESPACE" \
  -f versions/cd.yaml -f values/global.yaml -f values/mq.yaml
```

The MQ operator writes the defaults of `spec.telemetry` into the
QueueManager. The first time a release sets that field, Helm refuses with
`conflict with "manager" …`: add `--force-conflicts` to that `helm upgrade`.

## Follow

With the gate (default): it waits for each queue manager to be Running:

```bash
oc logs -f job/mq-gate-1 -n "$CP4I_NAMESPACE" --pod-running-timeout=5m   # gate-<revision>
```

Without the gate (`--set gate.enabled=false`):

```bash
oc wait queuemanager/mq-nativeha -n "$CP4I_NAMESPACE" --for=jsonpath='{.status.phase}'=Running --timeout=25m
```

## Check

```bash
helm status mq -n "$CP4I_NAMESPACE"                                        # STATUS: deployed
oc get clusterissuer                                          # cp4i-mq-selfsigned, -servers-ca, -clients-ca  READY True
oc get certificate -n cert-manager                            # cp4i-mq-servers-ca, cp4i-mq-clients-ca  READY True
oc get certificate -n "$CP4I_NAMESPACE"                                    # mq-nativeha-server, mq-clients-ca-trust,
                                                              #   mq-test-producer, mq-test-consumer, ace-mq-client  READY True
oc get queuemanager mq-nativeha -n "$CP4I_NAMESPACE"                       # PHASE: Running
oc get pods -n "$CP4I_NAMESPACE" -l app.kubernetes.io/instance=mq-nativeha # 3 pods, one 1/1 (active), two 0/1 (replicas)
oc exec -n "$CP4I_NAMESPACE" mq-nativeha-ibm-mq-0 -- dspmq -o nativeha -x  # one Active, two Replica, all INSYNC(yes)
oc get route -n "$CP4I_NAMESPACE" | grep mq-nativeha                       # qm route (TLS passthrough) and web console
oc get queuemanager mq-nativeha -n "$CP4I_NAMESPACE" -o jsonpath='{.spec.telemetry}{"\n"}'   # traces to Monitoring
```

Depth of `TEST.QUEUE`, on the active instance:

```bash
for i in 0 1 2; do oc exec mq-nativeha-ibm-mq-$i -n "$CP4I_NAMESPACE" -- bash -c \
  "echo 'DISPLAY QLOCAL(TEST.QUEUE) CURDEPTH' | runmqsc MQNATIVEHA" 2>/dev/null | grep CURDEPTH; done
```

## Uninstall

```bash
helm uninstall mq -n "$CP4I_NAMESPACE"
```
