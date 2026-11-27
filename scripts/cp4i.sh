#!/usr/bin/env bash
# =============================================================================
# cp4i.sh – installs the cp4i-helm charts. Called by the Makefile.
#
#   scripts/cp4i.sh deploy               catalogs + namespace + every product
#   scripts/cp4i.sh install <chart>      one chart
#   scripts/cp4i.sh uninstall <chart>
#   scripts/cp4i.sh status | lint | template <chart>
#
# Configuration lives in files: versions/<channel>.yaml, values/global.yaml,
# values/<chart>.yaml (and git-ignored values/<chart>.local.yaml).
# The target namespace comes from the values (global.namespace, or namespace:
# in values/<chart>.yaml).
# Environment: CHANNEL (cd | sc2), PRODUCTS, ENTITLEMENT_KEY (.env).
# =============================================================================
set -euo pipefail
cd "$(dirname "$0")/.."

CHANNEL="${CHANNEL:-cd}"
PRODUCTS="${PRODUCTS:-cp4i-platform monitoring mq appconnect}"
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

# Namespace a chart deploys into, as resolved by the chart from its values
# (read from the gate, which every chart renders).
chart_namespace() { # <chart>
  local ns
  # shellcheck disable=SC2046
  ns=$(helm template "$1" "charts/$1" $(value_files "$1") --show-only templates/gate.yaml 2>/dev/null \
    | awk '/^  namespace:/ { print $2; exit }')
  [ -n "$ns" ] || die "$1: cannot resolve its namespace (helm template charts/$1 fails?)."
  echo "$ns"
}

# The release is stored in the namespace of its resources. Helm returns at
# once; follow_gate then streams the gate log until it ends.
helm_install() { # <chart>
  # shellcheck disable=SC2046
  helm upgrade --install "$1" "charts/$1" -n "$(chart_namespace "$1")" $(value_files "$1") >/dev/null
  follow_gate "$1"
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

ensure_namespace() { # <namespace>
  oc create namespace "$1" --dry-run=client -o yaml | oc apply -f - >/dev/null
  [ -n "${ENTITLEMENT_KEY:-}" ] || die "Set ENTITLEMENT_KEY in .env (see .env.example)."
  oc create secret docker-registry ibm-entitlement-key -n "$1" \
    --docker-server=cp.icr.io --docker-username=cp --docker-password="$ENTITLEMENT_KEY" \
    --dry-run=client -o yaml | oc apply -f - >/dev/null
  ok "namespace $1 (with secret ibm-entitlement-key)"
}

# Twice: the first pass installs the operator and waits for it, the second one
# creates the instances (Helm cannot create a CR before its CRD exists).
cmd_install() {
  local ns; ns=$(chart_namespace "$1")
  ensure_namespace "$ns"
  step "$1 ($ns): operator"
  helm_install "$1"
  step "$1 ($ns): instances"
  helm_install "$1"
}

cmd_deploy() {
  step "cp4i-cluster: operator catalogs"
  helm_install cp4i-cluster
  for chart in $PRODUCTS; do cmd_install "$chart"; done
  ok "CP4I deployed: $PRODUCTS"
}

cmd_uninstall() {
  local ns; ns=$(chart_namespace "$1")
  helm uninstall "$1" -n "$ns"
  echo "ℹ OLM keeps the operator itself (CSV): 'oc get csv -n $ns' to remove it by hand."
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
  *)         sed -n '2,15p' "$0" | sed 's/^# \{0,1\}//'; exit 1 ;;
esac
