{{/*
=============================================================================
Gate: a Job that waits until the chart's prerequisites are ready and prints
its progress every 30 seconds, so every chart can be installed on its own, in
any order.

Helm CLI : a plain Job, named <release>-gate-<revision>: `helm upgrade
           --install` returns at once, and `oc logs -f job/<that name>`
           (printed in the release notes) follows the installation and ends
           with ✓ or ✗. A new revision gets a new Job; Helm removes the
           previous one.
           Helm cannot create a CR whose CRD is not installed yet, so such CRs
           are left out until the operator is there (see
           cp4i-lib.renderInstances).
Argo CD  : Sync hook with its own sync-wave, between the Subscription and the
           CRs of the same Application.

Requirement types (list passed as .requires):
  - type: csv            key: <versions key>        operator CSV Succeeded
  - type: csv            package, [csvPrefix], namespace   (operator outside the matrix)
                         resync: true -> while the Subscription is ResolutionFailed,
                         annotate it every minute so OLM resolves it again (OLM
                         does not retry on its own, e.g. after a resolution
                         attempted while a new CatalogSource was still starting)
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
{{- $jobName := include "cp4i-lib.gateJobName" $root -}}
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
{{- if ne $subNs "" -}}
{{- $_ := set $rules $subNs (append (get $rules $subNs | default list) (dict "apiGroups" (list "operators.coreos.com") "resources" (list "installplans") "verbs" (list "get" "list"))) -}}
{{- end -}}
{{- $resync := and (eq (toString $req.resync) "true") (ne $subNs "") -}}
{{- if $resync -}}
{{- $_ := set $rules $subNs (append (get $rules $subNs | default list) (dict "apiGroups" (list "operators.coreos.com") "resources" (list "subscriptions") "resourceNames" (list $v.package) "verbs" (list "patch"))) -}}
{{- end -}}
{{- $calls = append $calls (printf "wait_csv %s %s %s %s %s" ($prefix | quote) ($nss | quote) ($v.package | quote) ($subNs | quote) (ternary "resync" "" $resync | quote)) -}}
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
    elapsed() { t=$(( $(date +%s) - START )); printf '%dm%02ds' $(( t / 60 )) $(( t % 60 )); }
    PROGRESS_EVERY=30

    # One line on what OLM is doing for an operator: Subscription state and
    # active conditions, InstallPlan phase, CSV phase.
    progress_csv() { # <csv prefix> <namespaces> <package> <subscription namespace>
      line="  … $(elapsed) $3:"
      if [ -n "$4" ]; then
        sub=$(oc get subscriptions.operators.coreos.com "$3" -n "$4" \
          -o jsonpath='{.status.state}|{range .status.conditions[?(@.status=="True")]}{.type} {end}|{.status.installPlanRef.name}' 2>/dev/null) \
          || sub="NotFound||"
        state=${sub%%|*}; rest=${sub#*|}; conds=${rest%%|*}; ip=${rest#*|}
        line="$line subscription=${state:-not resolved yet}"
        [ -n "$conds" ] && line="$line [${conds% }]"
        if [ -n "$ip" ]; then
          line="$line installplan=$(oc get installplans.operators.coreos.com "$ip" -n "$4" -o jsonpath='{.status.phase}' 2>/dev/null)"
        fi
      fi
      csv=""
      for ns in $2; do
        csv=$(oc get csv -n "$ns" -o jsonpath='{range .items[*]}{.metadata.name}={.status.phase}/{.status.reason}{"\n"}{end}' 2>/dev/null | grep "^$1\." | head -1)
        [ -n "$csv" ] && break
      done
      echo "$line csv=${csv:-none}"
    }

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

    # OLM resolves a Subscription when something changes and does not retry a
    # failed resolution on its own: touching the Subscription triggers a new one.
    resync_sub() { # <package> <subscription namespace>
      failed=$(oc get subscriptions.operators.coreos.com "$1" -n "$2" \
        -o jsonpath='{.status.conditions[?(@.type=="ResolutionFailed")].status}' 2>/dev/null)
      [ "$failed" = "True" ] || return 0
      echo "↻ Subscription $1: ResolutionFailed, asking OLM to resolve it again"
      oc annotate subscriptions.operators.coreos.com "$1" -n "$2" \
        cp4i.ibm.com/resync="$(date +%s)" --overwrite >/dev/null 2>&1 || true
    }

    wait_csv() { # <csv prefix> <namespaces> <package> <subscription namespace> [resync]
      echo "⏳ $(elapsed) operator $1: waiting for a Succeeded CSV in: $2"
      last_resync=0; last_progress=$(date +%s)
      while :; do
        for ns in $2; do
          if csv_ok "$1" "$ns"; then echo "✓ $(elapsed) operator $1: CSV Succeeded in $ns"; return 0; fi
        done
        if [ $(( $(date +%s) - last_progress )) -ge $PROGRESS_EVERY ]; then
          progress_csv "$1" "$2" "$3" "$4"; last_progress=$(date +%s)
        fi
        if [ "${5:-}" = resync ] && [ $(( $(date +%s) - last_resync )) -ge 60 ]; then
          resync_sub "$3" "$4"; last_resync=$(date +%s)
        fi
        if [ "$(remaining)" -le 0 ]; then
          echo "✗ operator $1: timed out after ${TIMEOUT}s."
          diag_sub "$3" "$4"
          return 1
        fi
        sleep 10
      done
    }

    wait_res() { # <resource> <name> <namespace> <oc wait --for value>
      echo "⏳ $(elapsed) $1/$2 ($3): waiting for $4"
      last_progress=$(date +%s)
      while :; do
        if oc wait "$1/$2" -n "$3" --for="$4" --timeout=15s >/dev/null 2>&1; then
          echo "✓ $(elapsed) $1/$2: $4"; return 0
        fi
        if [ $(( $(date +%s) - last_progress )) -ge $PROGRESS_EVERY ]; then
          st=$(oc get "$1/$2" -n "$3" -o jsonpath='{range .status.conditions[*]}{.type}={.status} {end}' 2>&1)
          echo "  … $(elapsed) $1/$2: ${st:-no status yet}"; last_progress=$(date +%s)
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
  name: {{ $jobName }}
  namespace: {{ include "cp4i-lib.namespace" $root }}
  labels:
    {{- include "cp4i-lib.labels" $root | nindent 4 }}
    app.kubernetes.io/component: gate
  annotations:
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
        app.kubernetes.io/component: gate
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

{{/* Name of the gate Job of this revision. */}}
{{- define "cp4i-lib.gateJobName" -}}
{{- $base := printf "%s-gate" .Release.Name | trunc 55 | trimSuffix "-" -}}
{{- printf "%s-%d" $base (.Release.Revision | int) -}}
{{- end -}}

{{/*
Release notes: how to follow the gate. Usage: {{ include "cp4i-lib.gateNotes" . }}
*/}}
{{- define "cp4i-lib.gateNotes" -}}
{{- if (.Values.gate).enabled }}
Follow the installation (prints progress, ends with ✓ or ✗):
  oc logs -f job/{{ include "cp4i-lib.gateJobName" . }} -n {{ include "cp4i-lib.namespace" . }} --pod-running-timeout=5m
{{- end }}
{{- end -}}
