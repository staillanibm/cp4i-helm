{{/*
=============================================================================
Gate: a Job that waits until what the chart installs is ready and prints its
progress every 30 seconds; it ends with ✓ or ✗, so the next chart is only
installed once this one is done:
  - cp4i-operators: catalogs, CSVs, webhook, Nano / Valkey operators: the
    CRDs and webhooks the product charts need;
  - product charts: their instances (and what other charts read from them,
    e.g. the Monitoring endpoint).

Helm CLI : a plain Job, named <release>-gate-<revision>: `helm upgrade
           --install` returns at once, and `oc logs -f job/<that name>`
           (printed in the release notes) follows the installation. A new
           revision gets a new Job; Helm removes the previous one.
Argo CD  : Sync hook with its own sync-wave, after the resources it waits for.

Requirement types (list passed as .requires):
  - type: csv            key: <versions key>        operator CSV Succeeded, at least at
                         the matrix version (csvVersion, default release): on
                         an upgrade, the previous CSV is still Succeeded until
                         OLM replaces it, so the gate waits for the new one
  - type: csv            package, [csvPrefix], namespace, [version]   (operator
                         outside the matrix; no version = any Succeeded CSV)
                         resync: true -> while the Subscription is ResolutionFailed,
                         annotate it every minute so OLM resolves it again (OLM
                         does not retry on its own, e.g. after a resolution
                         attempted while a new CatalogSource was still starting)
  - type: catalogsource  key: <versions key>        CatalogSource READY
  - type: resource       apiGroup, resource, name, [namespace], for
                         e.g. for: condition=Ready  (any `oc wait --for` value)
                         [retryWhen, retryPatch] -> while the jsonpath
                         retryWhen ("{.status.phase}=Failed") matches, apply
                         the merge patch retryPatch every minute (@NOW@ = the
                         time), e.g. to make an operator that gave up on the
                         resource reconcile it again
                         [failWhen] -> as soon as the jsonpath failWhen
                         ("{.status.phase}=Failed") matches, stop with ✗
                         (e.g. a Job that reached its backoff limit)

gate.refreshNavigator: true -> once an operator CSV is Succeeded, restart the
Platform Navigator pod of the namespace if it started before that CSV was
created: the Navigator only discovers the kinds of instances (and lists them)
when it starts. Done once: the new pod is younger than the CSV.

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
{{- $opNs := include "cp4i-lib.operatorNamespace" $root -}}
{{- $catNs := include "cp4i-lib.catalogNamespace" $root -}}
{{- $csvNss := include "cp4i-lib.csvNamespaces" $root -}}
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
{{- $v = dict "package" (required "gate: a csv requirement needs key or package." $req.package) "csvPrefix" $req.csvPrefix "csvVersion" $req.version -}}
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
{{- $minVersion := $v.csvVersion | default $v.release | default "" | toString | trimPrefix "v" -}}
{{- $calls = append $calls (printf "wait_csv %s %s %s %s %s %s" ($prefix | quote) ($nss | quote) ($v.package | quote) ($subNs | quote) (ternary "resync" "" $resync | quote) ($minVersion | quote)) -}}
{{- else if eq $req.type "catalogsource" -}}
{{- $v := include "cp4i-lib.versionEntry" (list $root $req.key) | fromYaml -}}
{{- $_ := set $rules $catNs (append (get $rules $catNs | default list) (dict "apiGroups" (list "operators.coreos.com") "resources" (list "catalogsources") "verbs" (list "get" "list" "watch"))) -}}
{{- $calls = append $calls (printf "wait_res %s %s %s %s" ("catalogsources.operators.coreos.com" | quote) ($v.catalog.name | quote) ($catNs | quote) ("jsonpath={.status.connectionState.lastObservedState}=READY" | squote)) -}}
{{- else if eq $req.type "resource" -}}
{{- $ns := $req.namespace | default (include "cp4i-lib.namespace" $root) -}}
{{- $res := ternary (printf "%s.%s" $req.resource $req.apiGroup) $req.resource (ne ($req.apiGroup | default "") "") -}}
{{- $_ := set $rules $ns (append (get $rules $ns | default list) (dict "apiGroups" (list ($req.apiGroup | default "")) "resources" (list $req.resource) "verbs" (list "get" "list" "watch"))) -}}
{{- if $req.retryWhen -}}
{{- $_ := set $rules $ns (append (get $rules $ns | default list) (dict "apiGroups" (list ($req.apiGroup | default "")) "resources" (list $req.resource) "resourceNames" (list $req.name) "verbs" (list "patch"))) -}}
{{- end -}}
{{- $calls = append $calls (printf "wait_res %s %s %s %s %s %s %s" ($res | quote) ($req.name | quote) ($ns | quote) ($req.for | default "condition=Ready" | squote) ($req.retryWhen | default "" | squote) ($req.retryPatch | default "" | squote) ($req.failWhen | default "" | squote)) -}}
{{- else -}}
{{- fail (printf "gate: unknown requirement type '%s' (csv | catalogsource | resource)." $req.type) -}}
{{- end -}}
{{- end -}}
{{- $refreshNav := and $gate.refreshNavigator (gt (len $calls) 0) -}}
{{- if $refreshNav -}}
{{- $ns := include "cp4i-lib.namespace" $root -}}
{{- $_ := set $rules $ns (append (get $rules $ns | default list) (dict "apiGroups" (list "") "resources" (list "pods") "verbs" (list "get" "list" "delete"))) -}}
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
  {{- include "cp4i-lib.mergeRules" $nsRules | nindent 2 }}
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
    progress_csv() { # <csv prefix> <namespaces> <package> <subscription namespace> [min version]
      line="  … $(elapsed) $3:"
      if [ -n "$4" ]; then
        sub=$(oc get subscriptions.operators.coreos.com "$3" -n "$4" \
          -o jsonpath='{.status.state}|{.status.currentCSV}|{range .status.conditions[?(@.status=="True")]}{.type} {end}|{.status.installPlanRef.name}' 2>/dev/null) \
          || sub="NotFound|||"
        state=${sub%%|*}; rest=${sub#*|}; cur=${rest%%|*}; rest=${rest#*|}; conds=${rest%%|*}; ip=${rest#*|}
        line="$line subscription=${state:-not resolved yet}"
        [ -n "$cur" ] && line="$line current=$cur"
        [ -n "$conds" ] && line="$line [${conds% }]"
        if [ -n "$ip" ]; then
          line="$line installplan=$(oc get installplans.operators.coreos.com "$ip" -n "$4" -o jsonpath='{.status.phase}' 2>/dev/null)"
        fi
      fi
      csv=""
      for ns in $2; do
        csv=$(oc get csv -n "$ns" -o jsonpath='{range .items[*]}{.metadata.name}={.status.phase}/{.status.reason}{"\n"}{end}' 2>/dev/null | grep "^$1\." | tr '\n' ' ')
        [ -n "$csv" ] && break
      done
      csv=${csv% }
      echo "$line csv=${csv:-none}${5:+ (expected >= $5)}"
    }

    # $1 >= $2, as versions (sort -V); equality only if sort -V is missing.
    ver_ge() {
      [ "$1" = "$2" ] && return 0
      [ "$(printf '%s\n%s\n' "$2" "$1" | sort -V 2>/dev/null | head -1)" = "$2" ]
    }

    # A Succeeded CSV of the operator, at least at <min version> when given.
    # CSV_OLD: a Succeeded CSV older than that (an upgrade not done yet).
    CSV_FOUND=""; CSV_OLD=""
    csv_ok() { # <csv prefix> <namespace> [min version]
      for n in $(oc get csv -n "$2" -o jsonpath='{range .items[?(@.status.phase=="Succeeded")]}{.metadata.name}={.spec.version}{" "}{end}' 2>/dev/null); do
        case "${n%%=*}" in "$1".*) ;; *) continue ;; esac
        if [ -z "${3:-}" ] || ver_ge "${n#*=}" "$3"; then
          CSV_FOUND=${n%%=*}; return 0
        fi
        CSV_OLD=${n%%=*}
      done
      return 1
    }

    # The Platform Navigator discovers the kinds of instances when it starts:
    # one started before this operator does not list its instances.
    refresh_navigator() { # <csv> <csv namespace>
      {{- if $refreshNav }}
      created=$(oc get csv "$1" -n "$2" -o jsonpath='{.metadata.creationTimestamp}' 2>/dev/null)
      [ -n "$created" ] || return 0
      for p in $(oc get pods -n {{ include "cp4i-lib.namespace" $root }} -l app.kubernetes.io/name=ibm-integration-platform-navigator \
          -o jsonpath='{range .items[*]}{.metadata.name}={.status.startTime}{" "}{end}' 2>/dev/null); do
        started=${p#*=}
        # RFC 3339 UTC timestamps: string order = time order.
        if [ -n "$started" ] && [ "$started" \< "$created" ]; then
          echo "↻ $(elapsed) Platform Navigator ${p%%=*} started before $1: restarting it so that it lists the new instances"
          oc delete pod "${p%%=*}" -n {{ include "cp4i-lib.namespace" $root }} --wait=false >/dev/null 2>&1 || true
        fi
      done
      {{- else }}
      :
      {{- end }}
    }

    diag_sub() { # <package> <subscription namespace or "">
      [ -n "$2" ] || return 0
      if [ -z "$(oc get operatorgroups.operators.coreos.com -n "$2" -o name 2>/dev/null)" ]; then
        echo "  ! no OperatorGroup in $2."
      fi
      oc get subscriptions.operators.coreos.com "$1" -n "$2" \
        -o jsonpath='{range .status.conditions[*]}  - {.type}={.status}: {.message}{"\n"}{end}' 2>/dev/null \
        || echo "  ! Subscription $1 not found in $2 (created by cp4i-operators)."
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

    wait_csv() { # <csv prefix> <namespaces> <package> <subscription namespace> [resync] [min version]
      echo "⏳ $(elapsed) operator $1: waiting for a Succeeded CSV${6:+ >= v$6} in: $2"
      last_resync=0; last_progress=$(date +%s); CSV_OLD=""
      while :; do
        for ns in $2; do
          if csv_ok "$1" "$ns" "${6:-}"; then
            echo "✓ $(elapsed) operator $1: CSV Succeeded in $ns"
            refresh_navigator "$CSV_FOUND" "$ns"; return 0
          fi
        done
        if [ $(( $(date +%s) - last_progress )) -ge $PROGRESS_EVERY ]; then
          progress_csv "$1" "$2" "$3" "$4" "${6:-}"; last_progress=$(date +%s)
        fi
        if [ "${5:-}" = resync ] && [ $(( $(date +%s) - last_resync )) -ge 60 ]; then
          resync_sub "$3" "$4"; last_resync=$(date +%s)
        fi
        if [ "$(remaining)" -le 0 ]; then
          echo "✗ operator $1: timed out after ${TIMEOUT}s."
          if [ -n "$CSV_OLD" ]; then
            echo "  ! $CSV_OLD is installed, older than v$6: the catalog does not serve v$6 yet, or v$6 is not in the"
            echo "    subscribed channel (set its channel in the versions matrix), or installPlanApproval is Manual."
          fi
          diag_sub "$3" "$4"
          return 1
        fi
        sleep 10
      done
    }

    # An operator may give up on a resource (e.g. created before what it
    # depends on was ready) and only look at it again when its spec changes.
    retry_res() { # <resource> <name> <namespace> <jsonpath>=<value> <merge patch>
      [ -n "$4" ] || return 0
      v=$(oc get "$1/$2" -n "$3" -o jsonpath="${4%=*}" 2>/dev/null)
      [ "$v" = "${4##*=}" ] || return 0
      echo "↻ $(elapsed) $1/$2: ${4##*=}, asking the operator to reconcile it again"
      oc patch "$1/$2" -n "$3" --type merge -p "$(echo "$5" | sed "s/@NOW@/$(date +%s)/g")" >/dev/null 2>&1 || true
    }

    wait_res() { # <resource> <name> <namespace> <oc wait --for value> [<retry when> <retry patch> <fail when>]
      echo "⏳ $(elapsed) $1/$2 ($3): waiting for $4"
      last_progress=$(date +%s); last_retry=0
      while :; do
        if oc wait "$1/$2" -n "$3" --for="$4" --timeout=15s >/dev/null 2>&1; then
          echo "✓ $(elapsed) $1/$2: $4"; return 0
        fi
        if [ -n "${7:-}" ] && [ "$(oc get "$1/$2" -n "$3" -o jsonpath="${7%=*}" 2>/dev/null)" = "${7##*=}" ]; then
          echo "✗ $(elapsed) $1/$2: $7, it will not get to $4. Current status:"
          oc get "$1/$2" -n "$3" -o jsonpath='{range .status.conditions[*]}  - {.type}={.status}: {.message}{"\n"}{end}' 2>&1
          return 1
        fi
        if [ -n "${5:-}" ] && [ $(( $(date +%s) - last_retry )) -ge 60 ]; then
          retry_res "$1" "$2" "$3" "$5" "${6:-}"; last_retry=$(date +%s)
        fi
        if [ $(( $(date +%s) - last_progress )) -ge $PROGRESS_EVERY ]; then
          # What the operator reports (phase, active conditions with their
          # message): an Error / Failed there is often transient (e.g. a pod
          # still pulling its image); the gate keeps waiting until its timeout.
          st=$(oc get "$1/$2" -n "$3" -o jsonpath='{.status.phase}|{range .status.conditions[?(@.status=="True")]}{.type}: {.message}; {end}' 2>&1 | tr -s '\n' ' ')
          case "$st" in *"|"*) ph=${st%%|*}; st=${st#*|}; st=${st%; }; st="${ph:+phase $ph${st:+; }}$st" ;; esac
          echo "  … $(elapsed) still waiting, the operator reports: ${st:-no status yet}" | cut -c1-240
          last_progress=$(date +%s)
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

{{/*
RBAC rules merged, as YAML: one rule per API group and verbs (resources
merged); rules with resourceNames: one per API group, resources and verbs
(names merged). Arg: the list of rules.
*/}}
{{- define "cp4i-lib.mergeRules" -}}
{{- $byKey := dict -}}
{{- $order := list -}}
{{- range . -}}
{{- $named := gt (len (.resourceNames | default list)) 0 -}}
{{- $key := toJson (list .apiGroups .verbs $named (ternary .resources list $named)) -}}
{{- if not (hasKey $byKey $key) -}}
{{- $order = append $order $key -}}
{{- $_ := set $byKey $key (dict "apiGroups" .apiGroups "resources" list "resourceNames" list "verbs" .verbs) -}}
{{- end -}}
{{- $r := get $byKey $key -}}
{{- $_ := set $r "resources" (concat $r.resources .resources | uniq) -}}
{{- $_ := set $r "resourceNames" (concat $r.resourceNames (.resourceNames | default list) | uniq) -}}
{{- end -}}
{{- $out := list -}}
{{- range $key := $order -}}
{{- $r := get $byKey $key -}}
{{- if not $r.resourceNames }}{{ $r = omit $r "resourceNames" }}{{ end -}}
{{- $out = append $out $r -}}
{{- end -}}
{{- toYaml $out -}}
{{- end -}}
