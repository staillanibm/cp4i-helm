# monitoring

IBM Integration Monitoring (end-to-end monitoring): the `Monitoring` instance
`e2e-monitoring` (collector, OpenSearch datastore, UI) and the token that the
other charts use to send it their traces:

- Secret `e2em` (service-account-token: `token`, `service-ca.crt`);
- RoleBinding `<instance>-e2em-traces`, which allows that token to send
  traces.

The queue managers (`mq`), App Connect runtimes (`appconnect`), Event Gateways
(`eem`) and the Nano Gateway (`apiconnect`) read the traces endpoint
(`grpcs`) from the status of the instance: install this chart before them.

## Prerequisites

- `cp4i-operators` installed, its gate ended with ✓ (`integrationMonitoring`
  in `subscribe`).

## Configuration

`values/monitoring.yaml` (all settings: `values.yaml`):

| Value | Purpose |
|---|---|
| `monitoring.name` | name of the instance (`e2e-monitoring`) |
| `monitoring.almExample` | sizing taken from the operator examples (`e2em-02-medium`) |
| `monitoring.collector`, `.datastore`, `.ui` | replicas, resources, storage |
| `gate.enabled` | gate Job (see below) |

## Install

```bash
set -a; . ./.env; set +a          # CR_URL, CR_USERNAME, CR_PASSWORD, CP4I_NAMESPACE
helm dependency update charts/monitoring
helm upgrade --install monitoring charts/monitoring -n "$CP4I_NAMESPACE" \
  -f versions/cd.yaml -f values/global.yaml -f values/monitoring.yaml
```

## Follow

With the gate (default): it waits for the traces endpoint of the instance
(up to 40 minutes):

```bash
oc logs -f job/monitoring-gate-1 -n "$CP4I_NAMESPACE" --pod-running-timeout=5m   # gate-<revision>
```

Without the gate (`--set gate.enabled=false`):

```bash
oc wait monitoring/e2e-monitoring -n "$CP4I_NAMESPACE" \
  --for=jsonpath='{.status.endpoints[?(@.name=="grpcs")].name}'=grpcs --timeout=40m
```

## Check

```bash
helm status monitoring -n "$CP4I_NAMESPACE"                              # STATUS: deployed
oc get monitoring e2e-monitoring -n "$CP4I_NAMESPACE"                    # Ready
oc get monitoring e2e-monitoring -n "$CP4I_NAMESPACE" \
  -o jsonpath='{range .status.endpoints[*]}{.name}: {.uri}{"\n"}{end}'   # ui (console), grpcs (traces)
oc get secret e2em -n "$CP4I_NAMESPACE"                                  # TYPE kubernetes.io/service-account-token, DATA 3
oc get rolebinding e2e-monitoring-e2em-traces -n "$CP4I_NAMESPACE"
```

The UI (`ui` endpoint) is also listed in the Platform Navigator.

## Uninstall

```bash
helm uninstall monitoring -n "$CP4I_NAMESPACE"
```

Uninstall the charts that send it traces first, or disable their
`monitoring.enabled`.
