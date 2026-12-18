# eem

IBM Event Endpoint Management: the Event Manager `eem` and the Event Gateways
of `gateways` (`eem-gateway` in `values/eem.yaml`).

- Users: with `authType: INTEGRATION_KEYCLOAK`, the Event Manager signs in with
  the users of the Platform Navigator.
- The gateways carry the label `events.ibm.com/manager: <manager>`: in the same
  namespace, they register with the Event Manager on their own, without an API
  key from the UI.
- `monitoring.enabled: true` on a gateway traces the Kafka records through it
  in Integration Monitoring: token of the Secret `e2em`, CA of the traces
  endpoint in the Secret `e2em-ca` (copied by the chart from the OpenShift
  service CA).
- The Kafka clusters behind the gateway are added in the Event Manager UI
  (Administration > Kafka clusters).

## Prerequisites

- `cp4i-operators` installed, its gate ended with ✓ (`eem` in `subscribe`).
- With `INTEGRATION_KEYCLOAK`: `cp4i-platform` installed, its gate ended with ✓.
- With `monitoring.enabled` on a gateway: `monitoring` installed, its gate
  ended with ✓.

## Configuration

`values/eem.yaml` (all settings: `values.yaml`):

| Value | Purpose |
|---|---|
| `manager` | `name`, `authType` (`INTEGRATION_KEYCLOAK`, `LOCAL`, `OIDC`), storage, resources |
| `gateways[]` | `name`, `gatewayID`, `monitoring.enabled`; defaults in `gatewayDefaults` |
| `gate.enabled` | gate Job (see below) |

## Install

```bash
set -a; . ./.env; set +a          # CR_URL, CR_USERNAME, CR_PASSWORD, CP4I_NAMESPACE
helm dependency update charts/eem
helm upgrade --install eem charts/eem -n "$CP4I_NAMESPACE" \
  -f versions/cd.yaml -f values/global.yaml -f values/eem.yaml
```

## Follow

With the gate (default): it waits for the Event Manager and each gateway to be
Running. A gateway created while the Event Manager is still starting fails,
and the operator does not retry it: the gate then bumps an annotation of its
pod template (`↻` in the log) until it runs.

```bash
oc logs -f job/eem-gate-1 -n "$CP4I_NAMESPACE" --pod-running-timeout=5m   # gate-<revision>
```

Without the gate (`--set gate.enabled=false`):

```bash
oc wait eventendpointmanagement/eem eventgateway/eem-gateway -n "$CP4I_NAMESPACE" \
  --for=jsonpath='{.status.phase}'=Running --timeout=25m
```

If the gateway stays `Failed`, make the operator reconcile it again:

```bash
oc patch eventgateway eem-gateway -n "$CP4I_NAMESPACE" --type=merge \
  -p "{\"spec\":{\"template\":{\"annotations\":{\"cp4i.ibm.com/reconcile\":\"$(date +%s)\"}}}}"
```

## Check

```bash
helm status eem -n "$CP4I_NAMESPACE"                                             # STATUS: deployed
oc get eventendpointmanagement eem -n "$CP4I_NAMESPACE"                          # PHASE: Running
oc get eventgateway eem-gateway -n "$CP4I_NAMESPACE"                             # PHASE: Running
oc get eventendpointmanagement eem -n "$CP4I_NAMESPACE" \
  -o jsonpath='{.status.endpoints[?(@.name=="ui")].uri}{"\n"}'        # Event Manager UI
oc get secret e2em-ca -n "$CP4I_NAMESPACE"                                       # CA of the traces endpoint
```

In the Event Manager UI, Administration > Event Gateways lists `egw-1`
(group `egw-group`) as connected.

## Uninstall

```bash
helm uninstall eem -n "$CP4I_NAMESPACE"
```
