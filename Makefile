# =============================================================================
# cp4i-helm – IBM Cloud Pak for Integration with Helm.
#
#   make deploy LICENSE_ACCEPT=true                 # cluster + platform + mq
#   make install PRODUCT=mq LICENSE_ACCEPT=true     # one product, any time
#   make deploy SCOPE=cluster CHANNEL=sc2 LICENSE_ACCEPT=true
#
# Every variable can be overridden on the command line. Secrets come from .env.
# =============================================================================

SHELL := /bin/bash
.SHELLFLAGS := -eu -o pipefail -c

CHANNEL            ?= cd
VERSIONS           ?= versions/$(CHANNEL).yaml
SCOPE              ?= namespace
NAMESPACE          ?= cp4i
CLUSTER_RELEASE_NS ?= openshift-operators
LICENSE_ACCEPT     ?= false
TIMEOUT            ?= 30m
VALUES_DIR         ?= values
PRODUCTS           ?= cp4i-platform mq
PRODUCT            ?=
CHART              ?=
WAVE               ?= all
EXTRA_ARGS         ?=
OC                 ?= oc

ifneq (,$(wildcard .env))
include .env
export
endif

CHARTS := cp4i-cluster $(PRODUCTS)

# Common helm flags: versions matrix, scope, license, optional values/<chart>.yaml.
helm_args = -f $(VERSIONS) \
	$(if $(wildcard $(VALUES_DIR)/$(1).yaml),-f $(VALUES_DIR)/$(1).yaml) \
	$(if $(wildcard $(VALUES_DIR)/$(1).local.yaml),-f $(VALUES_DIR)/$(1).local.yaml) \
	--set global.operators.scope=$(SCOPE) \
	--set global.license.accept=$(LICENSE_ACCEPT) \
	$(EXTRA_ARGS)

.DEFAULT_GOAL := help

.PHONY: help check-tools check-vars deps lint template namespace secrets \
	cluster install install-w1 install-w2 deploy uninstall uninstall-cluster status

help:
	@echo "Targets:"
	@echo "  deploy                       cluster + namespace + secrets + every product of PRODUCTS"
	@echo "  cluster                      cp4i-cluster: CatalogSources (+ Subscriptions if SCOPE=cluster)"
	@echo "  install PRODUCT=<chart>      wave 1 (operator + gate) then wave 2 (instances) of one chart"
	@echo "  install-w1 / install-w2 PRODUCT=<chart>   one wave only"
	@echo "  uninstall PRODUCT=<chart>    helm uninstall wave 2 then wave 1"
	@echo "  uninstall-cluster            helm uninstall cp4i-cluster"
	@echo "  namespace / secrets          create NAMESPACE / the ibm-entitlement-key secret (from .env)"
	@echo "  status                       Subscriptions, CSVs and Helm releases"
	@echo "  deps / lint                  helm dependency update / helm lint every chart"
	@echo "  template CHART=<chart> [WAVE=1|2|all]   render offline (uses charts/<chart>/ci/lint-values.yaml)"
	@echo ""
	@echo "Variables: CHANNEL=$(CHANNEL) (VERSIONS=$(VERSIONS)) SCOPE=$(SCOPE) NAMESPACE=$(NAMESPACE)"
	@echo "           LICENSE_ACCEPT=$(LICENSE_ACCEPT) PRODUCTS=\"$(PRODUCTS)\" TIMEOUT=$(TIMEOUT)"
	@echo "           CLUSTER_RELEASE_NS=$(CLUSTER_RELEASE_NS) VALUES_DIR=$(VALUES_DIR) EXTRA_ARGS=..."

check-tools:
	@for t in $(OC) helm; do command -v $$t >/dev/null 2>&1 || { echo "✗ $$t is not installed." >&2; exit 1; }; done
	@$(OC) whoami >/dev/null 2>&1 || { echo "✗ Not logged in: run '$(OC) login' first." >&2; exit 1; }
	@echo "✓ $$($(OC) whoami) on $$($(OC) whoami --show-server)"

check-vars:
	@[ -f "$(VERSIONS)" ] || { echo "✗ $(VERSIONS) not found (CHANNEL=cd|sc2)." >&2; exit 1; }
	@[ "$(SCOPE)" = "namespace" ] || [ "$(SCOPE)" = "cluster" ] || { echo "✗ SCOPE must be namespace or cluster." >&2; exit 1; }

deps:
	@for c in $(CHARTS); do helm dependency update charts/$$c >/dev/null && echo "✓ deps $$c"; done

lint: deps
	@for c in $(CHARTS); do \
	  ci=""; [ -f charts/$$c/ci/lint-values.yaml ] && ci="-f charts/$$c/ci/lint-values.yaml"; \
	  for s in namespace cluster; do \
	    helm lint charts/$$c -f $(VERSIONS) $$ci --set global.operators.scope=$$s --quiet >/dev/null \
	      && echo "✓ lint $$c (scope=$$s)" || { helm lint charts/$$c -f $(VERSIONS) $$ci --set global.operators.scope=$$s; exit 1; }; \
	  done; \
	done

template: deps
	@[ -n "$(CHART)" ] || { echo "✗ Set CHART=<chart>." >&2; exit 1; }
	@ci=""; [ -f charts/$(CHART)/ci/lint-values.yaml ] && ci="-f charts/$(CHART)/ci/lint-values.yaml"; \
	helm template $(CHART) charts/$(CHART) -n $(NAMESPACE) -f $(VERSIONS) $$ci \
	  --set global.operators.scope=$(SCOPE) --set deployment.wave=$(WAVE) $(EXTRA_ARGS)

namespace: check-tools
	@$(OC) create namespace $(NAMESPACE) --dry-run=client -o yaml | $(OC) apply -f - >/dev/null
	@echo "✓ namespace $(NAMESPACE)"

secrets: namespace
	@: $${ENTITLEMENT_KEY:?Set ENTITLEMENT_KEY in .env (see .env.example)}
	@$(OC) create secret docker-registry ibm-entitlement-key -n $(NAMESPACE) \
	  --docker-server=cp.icr.io --docker-username=cp --docker-password="$$ENTITLEMENT_KEY" \
	  --dry-run=client -o yaml | $(OC) apply -f - >/dev/null
	@echo "✓ secret ibm-entitlement-key in $(NAMESPACE)"

cluster: check-tools check-vars deps
	helm upgrade --install cp4i-cluster charts/cp4i-cluster -n $(CLUSTER_RELEASE_NS) \
	  $(call helm_args,cp4i-cluster) --timeout $(TIMEOUT)

install-w1: check-tools check-vars deps
	@[ -n "$(PRODUCT)" ] || { echo "✗ Set PRODUCT=<chart> ($(PRODUCTS))." >&2; exit 1; }
	@echo "▶ $(PRODUCT) wave 1: operator + gate"
	helm upgrade --install $(PRODUCT)-w1 charts/$(PRODUCT) -n $(NAMESPACE) \
	  $(call helm_args,$(PRODUCT)) --set deployment.wave=1 --timeout $(TIMEOUT)

install-w2: check-tools check-vars deps
	@[ -n "$(PRODUCT)" ] || { echo "✗ Set PRODUCT=<chart> ($(PRODUCTS))." >&2; exit 1; }
	@echo "▶ $(PRODUCT) wave 2: instances"
	helm upgrade --install $(PRODUCT)-w2 charts/$(PRODUCT) -n $(NAMESPACE) \
	  $(call helm_args,$(PRODUCT)) --set deployment.wave=2 --timeout $(TIMEOUT)

install: install-w1 install-w2

deploy: cluster secrets
	@for p in $(PRODUCTS); do $(MAKE) --no-print-directory install PRODUCT=$$p; done

uninstall:
	@[ -n "$(PRODUCT)" ] || { echo "✗ Set PRODUCT=<chart>." >&2; exit 1; }
	-helm uninstall $(PRODUCT)-w2 -n $(NAMESPACE)
	-helm uninstall $(PRODUCT)-w1 -n $(NAMESPACE)
	@echo "ℹ OLM keeps the operator CSV after its Subscription is deleted: '$(OC) delete csv -n <ns> <name>' to remove it."

uninstall-cluster:
	-helm uninstall cp4i-cluster -n $(CLUSTER_RELEASE_NS)

status: check-tools
	@echo "── Helm releases"; helm list -n $(NAMESPACE); helm list -n $(CLUSTER_RELEASE_NS) --filter '^cp4i-cluster$$'
	@echo "── Subscriptions / CSVs ($(NAMESPACE))"; $(OC) get subscriptions.operators.coreos.com,csv -n $(NAMESPACE) 2>/dev/null || true
	@if [ "$(SCOPE)" = "cluster" ]; then echo "── Subscriptions (openshift-operators)"; $(OC) get subscriptions.operators.coreos.com -n openshift-operators; fi
