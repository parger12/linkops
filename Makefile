SHELL := /usr/bin/env bash
.DEFAULT_GOAL := help
SERVICES := api worker

.PHONY: help
help: ## Show this help
	@grep -hE '^[a-zA-Z_-]+:.*?## ' $(MAKEFILE_LIST) | awk 'BEGIN{FS=":.*?## "}{printf "  \033[36m%-14s\033[0m %s\n",$$1,$$2}'

##@ Local (docker compose)
.PHONY: up down logs test smoke
up: ## Build and start the stack with docker compose
	docker compose up -d --build --wait

down: ## Stop the stack and remove volumes
	docker compose down -v

logs: ## Tail logs
	docker compose logs -f

test: ## Lint + unit tests for all services (inside Docker, same as CI)
	@for s in $(SERVICES); do echo "== $$s"; docker build -q --target test apps/$$s >/dev/null || exit 1; echo "ok"; done

smoke: ## End-to-end smoke test against BASE_URL (default http://localhost:8000)
	./scripts/smoke-test.sh

##@ Kubernetes (kind + Terraform)
TF := terraform -chdir=infra/terraform
DEV_URL := http://dev.linkops.localtest.me:8080

.PHONY: cluster-up cluster-down deploy-dev lint-iac
cluster-up: ## Create kind cluster + platform add-ons with Terraform
	$(TF) init -input=false
	$(TF) apply -auto-approve -input=false

cluster-down: ## Destroy the kind cluster
	$(TF) destroy -auto-approve -input=false

deploy-dev: ## Helm-install the app into linkops-dev (TAG=<image tag>, default latest)
	helm upgrade --install linkops charts/linkops -n linkops-dev \
	  --set image.tag=$(or $(TAG),latest) \
	  --set ingress.host=dev.linkops.localtest.me --set api.baseUrl=$(DEV_URL) \
	  --wait --timeout 5m
	helm test linkops -n linkops-dev
	./scripts/smoke-test.sh $(DEV_URL)

lint-iac: ## terraform fmt/validate + helm lint
	$(TF) fmt -check -recursive && $(TF) validate
	helm lint charts/linkops --strict
