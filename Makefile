# Orchestrates the staged Terraform roots, the image build and the tests.
#
#   make foundation               stage 0 (local state), then:
#   make foundation-migrate-state move stage 0 state into the GCS bucket
#   make image                    build + push the Flask image
#   make apply-1-producer-infra   ... and so on for every stage, or:
#   make all                      everything above in order
#   make test                     end-to-end checks
#   make destroy                  tear everything down (reverse order)

SHELL         := /bin/bash
TF            ?= terraform
ROOT          := terraform
STAGES        := 1-producer-infra 2-producer-workloads 3-producer-publish 4-consumer-edge
APP_IMAGE_TAG ?= 1.0.0

f_out = $(shell $(TF) -chdir=$(ROOT)/0-foundation output -raw $(1) 2>/dev/null)

STATE_BUCKET   = $(call f_out,state_bucket)
PRODUCER       = $(call f_out,producer_project_id)
REGION         = $(call f_out,region)
REGISTRY       = $(REGION)-docker.pkg.dev/$(PRODUCER)/apps

export TF_VAR_app_image_tag := $(APP_IMAGE_TAG)

# Note: the stage targets (init-%, plan-%, apply-%, destroy-%) are pattern rules
# and must NOT be listed in .PHONY: make never applies pattern rules to phony targets.
.PHONY: all foundation foundation-migrate-state image test destroy fmt validate

all: foundation foundation-migrate-state apply-1-producer-infra image \
     apply-2-producer-workloads apply-3-producer-publish apply-4-consumer-edge

## Stage 0 ---------------------------------------------------------------------

foundation:
	$(TF) -chdir=$(ROOT)/0-foundation init
	$(TF) -chdir=$(ROOT)/0-foundation apply

foundation-migrate-state:
	@test -n "$(STATE_BUCKET)" || (echo "run 'make foundation' first" && exit 1)
	printf 'terraform {\n  backend "gcs" {\n    bucket = "%s"\n    prefix = "0-foundation"\n  }\n}\n' \
	  "$(STATE_BUCKET)" > $(ROOT)/0-foundation/backend.tf
	$(TF) -chdir=$(ROOT)/0-foundation init -migrate-state -force-copy
	rm -f $(ROOT)/0-foundation/terraform.tfstate $(ROOT)/0-foundation/terraform.tfstate.backup

## Stages 1-4 -------------------------------------------------------------------

init-%:
	@test -n "$(STATE_BUCKET)" || (echo "state bucket unknown: run stage 0 first" && exit 1)
	$(TF) -chdir=$(ROOT)/$* init -reconfigure \
	  -backend-config="bucket=$(STATE_BUCKET)" -backend-config="prefix=$*"

plan-%: init-%
	TF_VAR_state_bucket=$(STATE_BUCKET) $(TF) -chdir=$(ROOT)/$* plan

apply-%: init-%
	TF_VAR_state_bucket=$(STATE_BUCKET) $(TF) -chdir=$(ROOT)/$* apply

destroy-%: init-%
	TF_VAR_state_bucket=$(STATE_BUCKET) $(TF) -chdir=$(ROOT)/$* destroy

## App image --------------------------------------------------------------------

# GKE nodes are amd64; build for that platform even on Apple Silicon.
image:
	gcloud auth configure-docker $(REGION)-docker.pkg.dev --quiet
	docker build --platform linux/amd64 -t $(REGISTRY)/flask-app:$(APP_IMAGE_TAG) app
	docker push $(REGISTRY)/flask-app:$(APP_IMAGE_TAG)

## Checks -----------------------------------------------------------------------

test:
	STATE_BUCKET=$(STATE_BUCKET) ./scripts/test-e2e.sh

fmt:
	$(TF) fmt -recursive $(ROOT)

validate:
	@for d in $(ROOT)/*/; do \
	  echo "== $$d"; \
	  $(TF) -chdir=$$d init -backend=false -input=false >/dev/null && $(TF) -chdir=$$d validate || exit 1; \
	done
	helm lint k8s/charts/*

## Teardown (reverse order) -----------------------------------------------------

destroy: destroy-4-consumer-edge destroy-3-producer-publish destroy-2-producer-workloads destroy-1-producer-infra
	@echo "Stage 0 (projects + state bucket) is kept. To remove it too:"
	@echo "  empty gs://$(STATE_BUCKET), then: $(TF) -chdir=$(ROOT)/0-foundation destroy"
