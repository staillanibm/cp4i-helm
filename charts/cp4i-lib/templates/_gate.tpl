{{/*
=============================================================================
Gate: a Job that blocks until the chart's prerequisites are ready, so every
chart can be installed on its own, in any order, and simply waits for what it
needs.

Helm CLI : post-install/post-upgrade hook (`helm upgrade --install` returns
           only once the gate succeeded).
           NB: Helm checks every kind against the API *before* running hooks,
           so CRs whose CRD is not installed yet are left out of the first
           pass (see cp4i-lib.renderInstances).
Argo CD  : Sync hook with its own sync-wave, between the Subscription and the
           CRs of the same Application.

Requirement types (list passed as .requires):
  - type: csv            key: <versions key>        operator CSV Succeeded
  - type: csv            package, [csvPrefix], namespace   (operator outside the matrix)
  - type: catalogsource  key: <versions key>        CatalogSource READY
  - type: resource       apiGroup, resource, name, [namespace], for
                         e.g. for: condition=Ready  (any `oc wait --for` value)

Usage:
  {{ include "cp4i-lib.gate" (dict "root" . "requires" $reqs "syncWave" "2") }}
=============================================================================
*/}}
{{- define "cp4i-lib.gate" -}}
{{- $root := .root -}}
{{- $gate := (($root.Values.gate) | default dict) -}}
{{- $timeout := $gate.timeoutSeconds | default 1500 | int -}}
{{- $name := printf "%s-gate" $root.Release.Name | trunc 63 | trimSuffix "-" -}}
{{- $syncWave := .syncWave | default "2" | toString -}}
{{- $rbacWave := sub ($syncWave | int) 1 | toString -}}
{{- $scope := include "cp4i-lib.scope" $root -}}
{{- $opNs := include "cp4i-lib.operatorNamespace" $root -}}
{{- $catNs := include "cp4i-lib.catalogNamespace" $root -}}
{{- $csvNss := include "cp4i-lib.csvNamespaces" $root -}}
{{- if and (eq $scope "cluster") (not (($gate.readOperatorNamespace) | default true)) -}}
{{- $csvNss = (include "cp4i-lib.namespace" $root) -}}
{{- end -}}
{{- /* namespace -> list of RBAC rules */ -}}
{{- $rules := dict -}}
{{- $calls := list -}}
{{- range $req := .requires -}}
{{- if eq $req.type "csv" -}}
{{- $v := dict -}}
{{- $nss := $csvNss -}}
{{- $subNs := ternary $opNs "" (has $opNs (splitList " " $csvNss)) -}}
{{- if $req.key -}}
{{- $v = include "cp4i-lib.versionEntry" (list $root $req.key) | fromYaml -}}
{{- else -}}
{{- /* operator outside the versions matrix: package, [csvPrefix], namespace */ -}}
{{- $v = dict "package" (required "gate: a csv requirement needs key or package." $req.package) "csvPrefix" $req.csvPrefix -}}
{{- $nss = required "gate: a csv requirement with package needs namespace." $req.namespace -}}
{{- $subNs = $nss -}}
{{- end -}}
{{- $prefix := $v.csvPrefix | default $v.package -}}
{{- range $ns := splitList " " $nss -}}
{{- $_ := set $rules $ns (append (get $rules $ns | default list) (dict "apiGroups" (list "operators.coreos.com") "resources" (list "clusterserviceversions" "subscriptions" "operatorgroups") "verbs" (list "get" "list"))) -}}
{{- end -}}
{{- $calls = append $calls (printf "wait_csv %s %s %s %s" ($prefix | quote) ($nss | quote) ($v.package | quote) ($subNs | quote)) -}}
{{- else if eq $req.type "catalogsource" -}}
{{- $v := include "cp4i-lib.versionEntry" (list $root $req.key) | fromYaml -}}
{{- $_ := set $rules $catNs (append (get $rules $catNs | default list) (dict "apiGroups" (list "operators.coreos.com") "resources" (list "catalogsources") "verbs" (list "get" "list" "watch"))) -}}
{{- $calls = append $calls (printf "wait_res %s %s %s %s" ("catalogsources.operators.coreos.com" | quote) ($v.catalog.name | quote) ($catNs | quote) ("jsonpath={.status.connectionState.lastObservedState}=READY" | squote)) -}}
{{- else if eq $req.type "resource" -}}
{{- $ns := $req.namespace | default (include "cp4i-lib.namespace" $root) -}}
{{- $res := ternary (printf "%s.%s" $req.resource $req.apiGroup) $req.resource (ne ($req.apiGroup | default "") "") -}}
{{- $_ := set $rules $ns (append (get $rules $ns | default list) (dict "apiGroups" (list ($req.apiGroup | default "")) "resources" (list $req.resource) "verbs" (list "get" "list" "watch"))) -}}
{{- $calls = append $calls (printf "wait_res %s %s %s %s" ($res | quote) ($req.name | quote) ($ns | quote) ($req.for | default "condition=Ready" | squote)) -}}
{{- else -}}
{{- fail (printf "gate: unknown requirement type '%s' (csv | catalogsource | resource)." $req.type) -}}
{{- end -}}
{{- end -}}
{{- if $calls }}
---
apiVersion: v1
kind: ServiceAccount
metadata:
  name: {{ $name }}
  namespace: {{ include "cp4i-lib.namespace" $root }}
  labels:
    {{- include "cp4i-lib.labels" $root | nindent 4 }}
  annotations:
    argocd.argoproj.io/sync-wave: {{ $rbacWave | quote }}
{{- range $ns, $nsRules := $rules }}
---
apiVersion: rbac.authorization.k8s.io/v1
kind: Role
metadata:
  name: {{ $name }}
  namespace: {{ $ns }}
  labels:
    {{- include "cp4i-lib.labels" $root | nindent 4 }}
  annotations:
    argocd.argoproj.io/sync-wave: {{ $rbacWave | quote }}
rules:
  {{- toYaml (uniq $nsRules) | nindent 2 }}
---
apiVersion: rbac.authorization.k8s.io/v1
kind: RoleBinding
metadata:
  name: {{ $name }}
  namespace: {{ $ns }}
  labels:
    {{- include "cp4i-lib.labels" $root | nindent 4 }}
  annotations:
    argocd.argoproj.io/sync-wave: {{ $rbacWave | quote }}
roleRef:
  apiGroup: rbac.authorization.k8s.io
  kind: Role
  name: {{ $name }}
subjects:
  - kind: ServiceAccount
    name: {{ $name }}
    namespace: {{ include "cp4i-lib.namespace" $root }}
{{- end }}
---
apiVersion: v1
kind: ConfigMap
metadata:
  name: {{ $name }}
  namespace: {{ include "cp4i-lib.namespace" $root }}
  labels:
    {{- include "cp4i-lib.labels" $root | nindent 4 }}
  annotations:
    argocd.argoproj.io/sync-wave: {{ $rbacWave | quote }}
data:
  gate.sh: |
    #!/bin/sh
    # Generated by cp4i-lib.gate -- waits for the prerequisites of {{ $root.Release.Name }}.
    set -u
    TIMEOUT={{ $timeout }}
    START=$(date +%s)
    remaining() { echo $(( TIMEOUT - ($(date +%s) - START) )); }

    csv_ok() { # <csv prefix> <namespace>
      for n in $(oc get csv -n "$2" -o jsonpath='{range .items[?(@.status.phase=="Succeeded")]}{.metadata.name}{" "}{end}' 2>/dev/null); do
        case "$n" in "$1".*) return 0 ;; esac
      done
      return 1
    }

    diag_sub() { # <package> <subscription namespace or "">
      [ -n "$2" ] || return 0
      if [ -z "$(oc get operatorgroups.operators.coreos.com -n "$2" -o name 2>/dev/null)" ]; then
        echo "  ! no OperatorGroup in $2: with scope=namespace, install cp4i-platform first."
      fi
      oc get subscriptions.operators.coreos.com "$1" -n "$2" \
        -o jsonpath='{range .status.conditions[*]}  - {.type}={.status}: {.message}{"\n"}{end}' 2>/dev/null \
        || echo "  ! Subscription $1 not found in $2 (with scope=cluster it is created by cp4i-cluster)."
    }

    wait_csv() { # <csv prefix> <namespaces> <package> <subscription namespace>
      echo "⏳ operator $1: waiting for a Succeeded CSV in: $2"
      while :; do
        for ns in $2; do
          if csv_ok "$1" "$ns"; then echo "✓ operator $1: CSV Succeeded in $ns"; return 0; fi
        done
        if [ "$(remaining)" -le 0 ]; then
          echo "✗ operator $1: timed out after ${TIMEOUT}s."
          diag_sub "$3" "$4"
          return 1
        fi
        sleep 10
      done
    }

    wait_res() { # <resource> <name> <namespace> <oc wait --for value>
      echo "⏳ $1/$2 ($3): waiting for $4"
      while :; do
        if oc wait "$1/$2" -n "$3" --for="$4" --timeout=15s >/dev/null 2>&1; then
          echo "✓ $1/$2: $4"; return 0
        fi
        if [ "$(remaining)" -le 0 ]; then
          echo "✗ $1/$2: timed out after ${TIMEOUT}s. Current status:"
          oc get "$1/$2" -n "$3" -o jsonpath='{.status}' 2>&1; echo
          return 1
        fi
        sleep 10
      done
    }

    {{- range $calls }}
    {{ . }} || exit 1
    {{- end }}
    echo "✓ all prerequisites of {{ $root.Release.Name }} are ready."
---
apiVersion: batch/v1
kind: Job
metadata:
  name: {{ $name }}
  namespace: {{ include "cp4i-lib.namespace" $root }}
  labels:
    {{- include "cp4i-lib.labels" $root | nindent 4 }}
  annotations:
    helm.sh/hook: post-install,post-upgrade
    helm.sh/hook-delete-policy: before-hook-creation,hook-succeeded
    argocd.argoproj.io/hook: Sync
    argocd.argoproj.io/hook-delete-policy: BeforeHookCreation,HookSucceeded
    argocd.argoproj.io/sync-wave: {{ $syncWave | quote }}
spec:
  backoffLimit: 0
  activeDeadlineSeconds: {{ add $timeout 120 }}
  template:
    metadata:
      labels:
        {{- include "cp4i-lib.labels" $root | nindent 8 }}
    spec:
      serviceAccountName: {{ $name }}
      restartPolicy: Never
      securityContext:
        runAsNonRoot: true
        seccompProfile:
          type: RuntimeDefault
      containers:
        - name: gate
          image: {{ $gate.image | default "image-registry.openshift-image-registry.svc:5000/openshift/cli:latest" }}
          command: ["/bin/sh", "/gate/gate.sh"]
          securityContext:
            allowPrivilegeEscalation: false
            capabilities:
              drop: ["ALL"]
          resources:
            requests: { cpu: 10m, memory: 64Mi }
            limits: { cpu: 200m, memory: 256Mi }
          volumeMounts:
            - name: gate
              mountPath: /gate
      volumes:
        - name: gate
          configMap:
            name: {{ $name }}
{{- end }}
{{- end -}}
