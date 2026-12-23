# webmethods-int

IBM webMethods Integration: the `WebMethodsIntegration` instance `wmint`
(design time, API, Universal Messaging, PostgreSQL and Valkey datastores,
Git) and the `WebMethodsIntegrationRuntime` instances of `runtimes`
(`wmintruntime` in `values/webmethods-int.yaml`; lowercase letters and digits only, no hyphen), which the operator attaches
to the instance of the same namespace.

The spec of each instance starts from a sizing profile of the operator
(`almExample`): `wmint01-s`, `wmint02-m`, `wmint03-l` for the instance,
`wmintr01s`, `wmintr02m`, `wmintr03l` for the runtimes. `extraSpec` changes
any field of it.

Operator `ibm-webmethods-integration` 1.0.0 (webMethods 12.0.8), CD channel
only (`versions/cd.yaml`). amd64 only.

## Prerequisites

- `cp4i-operators` installed with `webmethodsIntegration` in `subscribe`, its gate
  ended with ✓. cert-manager comes with it.
- A block (RWO) StorageClass: `integration.storageClass`, else
  `global.storage.blockClass`, else the cluster default.
- The small profile alone requests about 8.5 CPU and 19.5 Gi of memory, plus
  80 Gi of storage; each small runtime 1 CPU and 8 Gi.

## Configuration

`values/webmethods-int.yaml` (all settings: `values.yaml`):

| Value | Purpose |
|---|---|
| `integration` | `name`, `almExample` (sizing), `storageClass`, `version`, `extraSpec` |
| `runtimes[]` | `name`, `almExample`; defaults in `runtimeDefaults` |
| `license.use`, `license.metric` | `IntegrationSoftwareNonProduction` / `VIRTUAL_PROCESSOR_CORE` |
| `monitoring.enabled` | traces to Integration Monitoring (`spec.telemetry.tracing`) |
| `gate.enabled` | gate Job (see below) |

`version` and the license ID are read from the installed operator when left
empty: set them when rendering offline or with Argo CD.

## Install

```bash
set -a; . ./.env; set +a          # CP4I_NAMESPACE
helm dependency update charts/webmethods-int
helm upgrade --install webmethods-int charts/webmethods-int -n "$CP4I_NAMESPACE" \
  -f versions/cd.yaml -f values/global.yaml -f values/webmethods-int.yaml
```

## Follow

With the gate (default): it waits for the condition `Ready` of every
instance (up to 60 minutes):

```bash
oc logs -f job/webmethods-int-gate-1 -n "$CP4I_NAMESPACE" --pod-running-timeout=5m   # gate-<revision>
```

Without the gate (`--set gate.enabled=false`):

```bash
oc wait webmethodsintegration/wmint -n "$CP4I_NAMESPACE" --for=condition=Ready --timeout=60m
```

## Check

```bash
helm status webmethods-int -n "$CP4I_NAMESPACE"                                  # STATUS: deployed
oc get webmethodsintegration,webmethodsintegrationruntime -n "$CP4I_NAMESPACE"
oc get webmethodsintegration wmint -n "$CP4I_NAMESPACE" \
  -o jsonpath='{range .status.endpoints[*]}{.name}: {.uri}{"\n"}{end}'
```

## Known issues

See [feedback/FINDINGS.md](../../feedback/FINDINGS.md): Git accounts marked as shared are ignored when
a project is created; exposing a project needs a default runtime certificates
store.

## Uninstall

```bash
helm uninstall webmethods-int -n "$CP4I_NAMESPACE"
```

The PVCs of the datastores may stay: delete them to free the storage.
