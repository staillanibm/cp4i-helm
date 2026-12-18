#!/usr/bin/env bash
# =============================================================================
# cp4i.sh – installs the cp4i-helm charts. Called by the Makefile.
#
#   scripts/cp4i.sh deploy               operators, then every product
#   scripts/cp4i.sh install <chart>      one chart
#   scripts/cp4i.sh uninstall <chart>
#   scripts/cp4i.sh status | lint | template <chart>
#   scripts/cp4i.sh info                 URLs, users and passwords
#
# Configuration lives in files: versions/<channel>.yaml, values/global.yaml,
# values/<chart>.yaml (and git-ignored values/<chart>.local.yaml).
# Every chart is installed in CP4I_NAMESPACE (default cp4i), in one pass:
# the operators (cp4i-operators) come first, the product charts only create
# instances.
# Environment: CHANNEL (cd | sc2), PRODUCTS; from .env: CR_URL, CR_USERNAME,
# CR_PASSWORD (registry of the images and its credentials), CP4I_NAMESPACE.
# =============================================================================
set -euo pipefail
cd "$(dirname "$0")/.."

CHANNEL="${CHANNEL:-cd}"
CP4I_NAMESPACE="${CP4I_NAMESPACE:-cp4i}"
PRODUCTS="${PRODUCTS:-cp4i-platform monitoring mq appconnect eem apiconnect}"
VERSIONS="versions/${CHANNEL}.yaml"

ok()   { echo "✓ $*"; }
step() { echo "▶ $*"; }
die()  { echo "✗ $*" >&2; exit 1; }

check_cluster() {
  command -v oc >/dev/null && command -v helm >/dev/null || die "oc and helm are required."
  oc whoami >/dev/null 2>&1 || die "Not logged in: run 'oc login' first."
  ok "logged in as $(oc whoami) on $(oc whoami --show-server)"
}

check_chart() {
  [ -n "${1:-}" ] || die "Which chart? e.g. make install PRODUCT=mq"
  [ -d "charts/$1" ] || die "Unknown chart '$1' (see charts/)."
}

# Downloads the shared cp4i-lib library into each chart.
update_deps() {
  for c in charts/*/; do
    [ "$(basename "$c")" = cp4i-lib ] || helm dependency update "$c" >/dev/null
  done
}

# Value files for a chart, in precedence order (last wins).
value_files() {
  local f
  for f in "$VERSIONS" values/global.yaml "values/$1.yaml" "values/$1.local.yaml"; do
    [ -f "$f" ] && printf -- '-f %s ' "$f"
  done
  return 0
}

# Every chart deploys into the CP4I namespace, its release namespace.
chart_namespace() { echo "$CP4I_NAMESPACE"; }

# The release is stored in the namespace of its resources. Helm returns once
# its hooks are done (App Connect prepare Job: up to 15 min); follow_gate then
# streams the gate log until it ends.
# Some operators write into fields of their CRs that the charts also set (MQ:
# spec.telemetry; App Connect: spec.configurations of a runtime): Helm's
# server-side apply then refuses with 'conflict with "manager"'. Only in that
# case, the upgrade runs again with --force-conflicts, which takes the fields
# over.
helm_install() { # <chart> [helm args]
  local chart=$1 out; shift
  # shellcheck disable=SC2046
  if ! out=$(helm upgrade --install "$chart" "charts/$chart" -n "$(chart_namespace "$chart")" $(value_files "$chart") \
      --timeout 15m "$@" 2>&1 >/dev/null); then
    case "$out" in
      *'conflict with "manager"'*|*'conflict with \"manager\"'*)
        echo "ℹ $chart: fields co-owned by its operator, taking them over (--force-conflicts)"
        # shellcheck disable=SC2046
        helm upgrade --install "$chart" "charts/$chart" -n "$(chart_namespace "$chart")" $(value_files "$chart") \
          --timeout 15m "$@" --force-conflicts >/dev/null || die "$chart: helm upgrade failed." ;;
      *) echo "$out" >&2; die "$chart: helm upgrade failed." ;;
    esac
  fi
  follow_gate "$chart"
}

follow_gate() { # <chart>
  local ns job
  ns=$(chart_namespace "$1")
  job=$(oc get jobs -n "$ns" -l "app.kubernetes.io/instance=$1,app.kubernetes.io/component=gate" \
    --sort-by=.metadata.creationTimestamp -o name | tail -1)
  [ -n "$job" ] || return 0
  oc logs -f "$job" -n "$ns" --pod-running-timeout=5m
  [ "$(oc get "$job" -n "$ns" -o jsonpath='{.status.succeeded}')" = 1 ] || die "$1: gate failed (see above)."
}


# cp4i-operators creates the CP4I namespace (--create-namespace), the other
# namespaces and the pull secrets (pullSecret, from CR_*); the product charts then
# install into the CP4I namespace.
cmd_install() {
  step "$1 ($CP4I_NAMESPACE)"
  if [ "$1" = cp4i-operators ]; then
    [ -n "${CR_PASSWORD:-}" ] || die "Set CR_URL, CR_USERNAME and CR_PASSWORD in .env (see .env.example)."
    helm_install "$1" --create-namespace \
      --set-string "pullSecret.server=${CR_URL:-cp.icr.io}" \
      --set-string "pullSecret.username=${CR_USERNAME:-cp}" \
      --set-string "pullSecret.password=$CR_PASSWORD"
  else
    oc get namespace "$CP4I_NAMESPACE" >/dev/null 2>&1 || die "Namespace $CP4I_NAMESPACE missing: install cp4i-operators first."
    helm_install "$1"
  fi
}

cmd_deploy() {
  local chart
  for chart in cp4i-operators $PRODUCTS; do cmd_install "$chart"; done
  ok "CP4I deployed: cp4i-operators $PRODUCTS"
}

cmd_uninstall() {
  local ns; ns=$(chart_namespace "$1")
  helm uninstall "$1" -n "$ns"
  [ "$1" = cp4i-operators ] && echo "ℹ OLM keeps the operators themselves (CSVs), and the CRDs are kept: remove them by hand if needed."
  return 0
}

cmd_status() {
  echo "── Helm releases"
  helm list -A
  echo "── Operators"
  oc get subscriptions.operators.coreos.com -A 2>/dev/null | grep -E 'NAMESPACE|ibm|cp4i' || true
}

# Offline checks, both scopes (charts/<chart>/ci/lint-values.yaml fills in what
# would otherwise be read from the cluster).
cmd_lint() {
  local c chart ci scope
  for c in charts/*/; do
    chart=$(basename "$c")
    [ "$chart" = cp4i-lib ] && continue
    ci=""; [ -f "$c/ci/lint-values.yaml" ] && ci="-f $c/ci/lint-values.yaml"
    for scope in namespace cluster; do
      # shellcheck disable=SC2086
      helm lint "$c" -f "$VERSIONS" $ci --set "global.operators.scope=$scope" --quiet >/dev/null \
        || { helm lint "$c" -f "$VERSIONS" $ci --set "global.operators.scope=$scope"; die "lint $chart"; }
      ok "lint $chart (scope=$scope)"
    done
  done
}

cmd_template() {
  local ci=""; [ -f "charts/$1/ci/lint-values.yaml" ] && ci="-f charts/$1/ci/lint-values.yaml"
  # shellcheck disable=SC2046,SC2086
  helm template "$1" "charts/$1" $(value_files "$1") $ci
}

# URLs, users and passwords of what is deployed, read from the cluster.
# Prints passwords: do not paste the output anywhere.
secret_val() { # <namespace> <secret> <key>
  oc get secret "$2" -n "$1" -o "jsonpath={.data.${3//./\\.}}" 2>/dev/null | base64 -d 2>/dev/null
}
route_url() { # <namespace> <route>
  local h; h=$(oc get route "$2" -n "$1" -o jsonpath='{.spec.host}' 2>/dev/null) && [ -n "$h" ] && echo "https://$h"
}
# "<name>  <ui url>" for every instance of a kind that publishes a "ui" endpoint.
ui_urls() { # <namespace> <resource>
  oc get "$2" -n "$1" -o json 2>/dev/null \
    | jq -r '.items[] | [.metadata.name, ((.status.endpoints // [])[] | select(.name=="ui") | .uri)] | select(length==2) | @tsv' \
    | while IFS=$'\t' read -r n u; do line "  $n" "$u"; done
}
line() { printf '  %-20s %s\n' "$1" "$2"; }
# Lines "label<TAB>value" -> line().
lines() { while IFS=$'\t' read -r l v; do line "$l" "$v"; done; }

cmd_info() {
  command -v jq >/dev/null || die "jq is required."
  local ns cs=ibm-common-services v
  ns=$(chart_namespace cp4i-platform)

  echo "── Platform Navigator and every instance UI (single sign-on, Keycloak)"
  v=$(oc get platformnavigator -n "$ns" -o jsonpath='{.items[0].status.endpoints[?(@.name=="navigator")].uri}' 2>/dev/null)
  [ -n "$v" ] && line "Navigator" "$v"
  line "user" "$(secret_val $cs integration-admin-initial-temporary-credentials username)"
  line "password" "$(secret_val $cs integration-admin-initial-temporary-credentials password)  (initial, temporary: changed at first login)"
  echo "  Keycloak administration (realm cloudpak):"
  v=$(route_url $cs keycloak); [ -n "$v" ] && line "  console" "$v/admin/cloudpak/console/"
  line "  user" "$(secret_val $cs cs-keycloak-initial-admin username)"
  line "  password" "$(secret_val $cs cs-keycloak-initial-admin password)"
  echo "  Instances:"
  for r in monitorings.integration.ibm.com queuemanagers.mq.ibm.com dashboards.appconnect.ibm.com \
           designerauthorings.appconnect.ibm.com eventendpointmanagements.events.ibm.com; do
    ui_urls "$ns" "$r"
  done

  if oc get managementcluster -n "$ns" -o name 2>/dev/null | grep -q .; then
    local mgmt portal
    mgmt=$(oc get managementcluster -n "$ns" -o jsonpath='{.items[0].metadata.name}')
    echo "── API Connect"
    echo "  Cloud Manager"
    line "  url" "$(route_url "$ns" "$mgmt-admin")"
    line "  user" "admin"
    line "  password" "$(secret_val "$ns" "$mgmt-admin-secret" password)"
    echo "  API Manager (registry api-manager-lur)"
    line "  url" "$(route_url "$ns" "$mgmt-api-manager")"
    secret_val "$ns" porg-lur-users-info porg-lur-users-config.json \
      | jq -r '.users[]? | "  user\t\(.userId)  (provider org \(.porgName | join(", ")))", "  password\t\(.password)"' 2>/dev/null | lines
    portal=$(oc get devportalcluster -n "$ns" -o jsonpath='{.items[0].metadata.name}' 2>/dev/null)
    if [ -n "$portal" ]; then
      echo "  Developer Portal"
      line "  url" "$(route_url "$ns" "$portal-devportal-web")"
      line "  admin user" "Administrator"
      line "  admin password" "$(secret_val "$ns" "$portal-admin-secret" password)"
      secret_val "$ns" consumer-org-users-info consumer-org-users-config.json \
        | jq -r '.users[]? | "  consumer user\t\(.userId)  (catalog \(.catalog), consumer org \(.consumerOrg))", "  consumer password\t\(.password)"' 2>/dev/null | lines
    fi
    if oc get secret hello-mq-api -n "$ns" >/dev/null 2>&1; then
      local url cid
      url=$(secret_val "$ns" hello-mq-api url); cid=$(secret_val "$ns" hello-mq-api client_id)
      echo "  Demo API hello-mq (Nano Gateway -> App Connect -> MQ)"
      line "  url" "$url"
      line "  client id" "$cid"
      echo "    test:"
      echo "      curl -sk -X POST '$url' -H 'X-IBM-Client-Id: $cid' -H 'Content-Type: text/plain' -d 'hello from APIC'"
    fi
    v=$(oc get route -n "$ns" -o name 2>/dev/null | grep -- '-mailpit$' | head -1)
    [ -n "$v" ] && { echo "  MailPit (mails sent by API Connect)"; line "  url" "$(route_url "$ns" "${v#*/}")"; }
  fi
}

[ -f .env ] && { set -a; . ./.env; set +a; }
[ -f "$VERSIONS" ] || die "CHANNEL must be cd or sc2 ($VERSIONS not found)."
command=${1:-}; shift || true

case "$command" in
  deploy)    check_cluster; update_deps; cmd_deploy ;;
  install)   check_chart "${1:-}"; check_cluster; update_deps; cmd_install "$1" ;;
  uninstall) check_chart "${1:-}"; check_cluster; cmd_uninstall "$1" ;;
  status)    check_cluster; cmd_status ;;
  lint)      update_deps; cmd_lint ;;
  template)  check_chart "${1:-}"; update_deps; cmd_template "$1" ;;
  info)      check_cluster; cmd_info ;;
  *)         sed -n '2,15p' "$0" | sed 's/^# \{0,1\}//'; exit 1 ;;
esac
