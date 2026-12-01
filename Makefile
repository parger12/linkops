SHELL := /usr/bin/env bash
.DEFAULT_GOAL := help
SERVICES := api worker

.PHONY: help
help: ## Show this help
	@grep -hE '^[a-zA-Z_-]+:.*?## ' $(MAKEFILE_LIST) | awk 'BEGIN{FS=":.*?## "}{printf "  \033[36m%-16s\033[0m %s\n",$$1,$$2}'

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

##@ Kubernetes (kind + Terraform + Argo CD)
TF := terraform -chdir=infra/terraform
SANDBOX_URL := http://sandbox.linkops.localtest.me:8080

.PHONY: cluster-up cluster-down status urls argocd-password deploy-sandbox lint-iac
cluster-up: ## Create kind cluster, platform add-ons, monitoring and Argo CD (Argo then deploys dev/prod)
	$(TF) init -input=false
	$(TF) apply -auto-approve -input=false
	@$(MAKE) --no-print-directory urls

cluster-down: ## Destroy the kind cluster
	$(TF) destroy -auto-approve -input=false

status: ## Show Argo CD applications and app pods
	kubectl get applications -n argocd
	kubectl get pods -n linkops-dev
	kubectl get pods -n linkops-prod

urls: ## Print service URLs
	@$(TF) output -json endpoints | python3 -c 'import json,sys; [print(f"  {k:<11} {v}") for k,v in json.load(sys.stdin).items()]'

argocd-password: ## Print the initial Argo CD admin password
	@kubectl -n argocd get secret argocd-initial-admin-secret -o jsonpath='{.data.password}' | base64 -d; echo

deploy-sandbox: ## Helm-install a throwaway copy outside GitOps into linkops-sandbox (TAG=<image tag>)
	helm upgrade --install linkops charts/linkops -n linkops-sandbox --create-namespace \
	  --set image.tag=$(or $(TAG),latest) \
	  --set ingress.host=sandbox.linkops.localtest.me --set api.baseUrl=$(SANDBOX_URL) \
	  --wait --timeout 5m
	helm test linkops -n linkops-sandbox
	./scripts/smoke-test.sh $(SANDBOX_URL)

lint-iac: ## terraform fmt/validate + helm lint
	$(TF) fmt -check -recursive && $(TF) validate
	helm lint charts/linkops --strict
