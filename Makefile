# =============================================================================
# cp4i-helm – IBM Cloud Pak for Integration
#
#   make deploy                  install everything
#   make install PRODUCT=mq      install one product
#   make status
#   make info                    URLs, users and passwords
#
# Configuration: values/global.yaml and values/<chart>.yaml. Secrets: .env.
# The logic lives in scripts/cp4i.sh.
# =============================================================================

# cd | sc2
CHANNEL   ?= cd
# charts installed by "make deploy", in this order
PRODUCTS  ?= cp4i-platform monitoring mq appconnect eem apiconnect webmethods-int webmethods-b2b
PRODUCT   ?=

export CHANNEL PRODUCTS
RUN := scripts/cp4i.sh

.DEFAULT_GOAL := help
.PHONY: help deploy install uninstall status info lint template

help:
	@echo "make deploy                    install everything (cp4i-operators, then $(PRODUCTS))"
	@echo "make install PRODUCT=<chart>   install one product"
	@echo "make uninstall PRODUCT=<chart>"
	@echo "make status                    releases and operators"
	@echo "make info                      URLs, users and passwords"
	@echo "make lint                      check the charts (no cluster needed)"
	@echo "make template PRODUCT=<chart>  show what would be deployed"
	@echo ""
	@echo "CHANNEL=$(CHANNEL) – configuration (namespace, scope, license) in values/"

deploy:
	@$(RUN) deploy

install:
	@$(RUN) install $(PRODUCT)

uninstall:
	@$(RUN) uninstall $(PRODUCT)

status:
	@$(RUN) status

info:
	@$(RUN) info

lint:
	@$(RUN) lint

template:
	@$(RUN) template $(PRODUCT)
