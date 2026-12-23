# webmethods-b2b

IBM webMethods B2B: the `B2BInstance` `b2b` (B2B runtime, cockpit UI,
docstore, and its PostgreSQL database managed by the operator).

The spec starts from a sizing profile of the operator (`almExample`):

| Profile | Runtime | UI | Database |
|---|---|---|---|
| `b2binstance-quickstart` | 1 replica, 1 CPU / 2 Gi | 1 replica | 1 instance, 10 Gi |
| `b2binstance-development` | 2 replicas, 2 CPU / 4 Gi | 1 replica | 1 instance, 10 Gi |
| `b2binstance-production` | 3 replicas, 2 CPU / 4 Gi | 2 replicas | 3 instances, 50 Gi |

`extraSpec` changes any field of it.

Operator `ibm-b2b` 1.0.0 (CASE `ibm-b2b` 1.0.0), CD channel only
(`versions/cd.yaml`). amd64 only.

## Prerequisites

- `cp4i-operators` installed with `webmethodsB2b` in `subscribe`, its gate
  ended with ✓.
- A block (RWO) StorageClass: `instance.storageClass`, else
  `global.storage.blockClass`, else the cluster default.

## Configuration

`values/webmethods-b2b.yaml` (all settings: `values.yaml`):

| Value | Purpose |
|---|---|
| `instance` | `name`, `almExample` (sizing), `storageClass`, `version`, `extraSpec` |
| `license.license` | license ID, mandatory: the operator gives no default (`L-ZQRR-PJL9T4`) |
| `license.use`, `license.metric` | `IntegrationSoftwareNonProduction` / `VIRTUAL_PROCESSOR_CORE` |
| `gate.enabled` | gate Job (see below) |

`version` is read from the installed operator when left empty: set it when
rendering offline or with Argo CD.

## Install

```bash
set -a; . ./.env; set +a          # CP4I_NAMESPACE
helm dependency update charts/webmethods-b2b
helm upgrade --install webmethods-b2b charts/webmethods-b2b -n "$CP4I_NAMESPACE" \
  -f versions/cd.yaml -f values/global.yaml -f values/webmethods-b2b.yaml
```

## Follow

With the gate (default): it waits for the condition `Ready` of the instance
(up to 60 minutes):

```bash
oc logs -f job/webmethods-b2b-gate-1 -n "$CP4I_NAMESPACE" --pod-running-timeout=5m   # gate-<revision>
```

Without the gate (`--set gate.enabled=false`):

```bash
oc wait b2binstance/b2b -n "$CP4I_NAMESPACE" --for=condition=Ready --timeout=60m
```

## Check

```bash
helm status webmethods-b2b -n "$CP4I_NAMESPACE"          # STATUS: deployed
oc get b2binstance -n "$CP4I_NAMESPACE"                  # Ready, Version, UI, API
```

## Uninstall

```bash
helm uninstall webmethods-b2b -n "$CP4I_NAMESPACE"
```

The PVCs of the database may stay: delete them to free the storage.
