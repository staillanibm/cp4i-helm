# cp4i-platform

The Platform Navigator of the CP4I namespace (`navigator`): the CP4I console,
with single sign-on (Keycloak of Foundational Services) for the products that
use it. One per namespace.

## Prerequisites

- `cp4i-operators` installed, its gate ended with ✓ (operators `navigator` and
  `commonServices` in `subscribe`).
- `global.license.accept: true` in `values/global.yaml`.

## Configuration

`values/cp4i-platform.yaml` (all settings: `values.yaml`):

| Value | Purpose |
|---|---|
| `navigator.name` | name of the PlatformNavigator (`cp4i-navigator`) |
| `navigator.replicas` | replicas of the console |
| `navigator.version`, `navigator.license` | empty = read from the operator (mandatory offline or with Argo CD) |
| `gate.enabled` | gate Job (see below) |

## Install

```bash
set -a; . ./.env; set +a          # CR_URL, CR_USERNAME, CR_PASSWORD, CP4I_NAMESPACE
helm dependency update charts/cp4i-platform
helm upgrade --install cp4i-platform charts/cp4i-platform -n "$CP4I_NAMESPACE" \
  -f versions/cd.yaml -f values/global.yaml -f values/cp4i-platform.yaml
```

## Follow

With the gate (default): it waits for the Platform Navigator to be Ready, 20
to 40 minutes (Foundational Services and Keycloak first):

```bash
oc logs -f job/cp4i-platform-gate-1 -n "$CP4I_NAMESPACE" --pod-running-timeout=5m   # gate-<revision>
```

Without the gate (`--set gate.enabled=false`):

```bash
oc wait platformnavigator/cp4i-navigator -n "$CP4I_NAMESPACE" --for=condition=Ready --timeout=60m
```

## Check

```bash
helm status cp4i-platform -n "$CP4I_NAMESPACE"                          # STATUS: deployed
oc get platformnavigator cp4i-navigator -n "$CP4I_NAMESPACE"            # READY: True
```

Console URL and first login (temporary password, to be changed at first
login; with `scope: namespace`, the Secret is in `$CP4I_NAMESPACE`):

```bash
oc get platformnavigator cp4i-navigator -n "$CP4I_NAMESPACE" -o jsonpath='{.status.endpoints[?(@.name=="navigator")].uri}{"\n"}'
oc extract secret/integration-admin-initial-temporary-credentials -n ibm-common-services --to=-
```

The Navigator lists the instances of an operator only if it started after
that operator. After adding a product to `subscribe` in `cp4i-operators`, its
gate restarts it; without that gate, restart it yourself:

```bash
oc delete pod -n "$CP4I_NAMESPACE" -l app.kubernetes.io/name=ibm-integration-platform-navigator
```

## Uninstall

```bash
helm uninstall cp4i-platform -n "$CP4I_NAMESPACE"
```
