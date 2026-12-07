##### REPO-MCP: read-only reviewer access for ChatGPT (run on the Docker host, not in the devcontainer)
# Own tunnel, configured in <mcp-dir>/.env. If this Makefile does `include .env` + `export`, any
# CONTROL_PLANE_* there would override --env-file in compose (shell env wins), so they are unset.

REPO_MCP_URL := https://github.com/marco-willi/repo-mcp.git
REPO_MCP_REF := <repo-mcp-ref>
REPO_MCP_DIR := <mcp-dir>
REPO_MCP_SRC := $(REPO_MCP_DIR)/src
REPO_MCP_COMPOSE := env -u CONTROL_PLANE_API_KEY -u CONTROL_PLANE_TUNNEL_ID \
	REPO_MCP_UID=$(shell id -u) REPO_MCP_GID=$(shell id -g) \
	docker compose -f $(REPO_MCP_DIR)/compose.yaml --env-file $(REPO_MCP_DIR)/.env

.PHONY: repo-mcp-src
repo-mcp-src: ## Clone/update the repo-mcp build source and pin it to REPO_MCP_REF
	@test -d $(REPO_MCP_SRC)/.git || git clone --quiet $(REPO_MCP_URL) $(REPO_MCP_SRC)
	@git -C $(REPO_MCP_SRC) cat-file -e $(REPO_MCP_REF)^{commit} 2>/dev/null || git -C $(REPO_MCP_SRC) fetch --quiet origin
	@git -C $(REPO_MCP_SRC) -c advice.detachedHead=false checkout --quiet $(REPO_MCP_REF)
	@echo "repo-mcp source at $$(git -C $(REPO_MCP_SRC) rev-parse --short HEAD)"

.PHONY: repo-mcp-check-env
repo-mcp-check-env: repo-mcp-src
	@test -f $(REPO_MCP_DIR)/.env || { echo "Copy $(REPO_MCP_DIR)/.env.example to $(REPO_MCP_DIR)/.env and fill it in"; exit 1; }

.PHONY: repo-mcp-validate
repo-mcp-validate: repo-mcp-check-env ## Validate repo-mcp.yaml (roots, tools, endpoint)
	$(REPO_MCP_COMPOSE) run --rm --build --no-deps repo-mcp validate

.PHONY: repo-mcp-up
repo-mcp-up: repo-mcp-check-env ## Start repo-mcp (inspector: 127.0.0.1:REPO_MCP_INSPECTOR_PORT, default <inspector-port>)
	$(REPO_MCP_COMPOSE) up -d --build repo-mcp
	@echo "Inspector URL: http://127.0.0.1:$(or $(REPO_MCP_INSPECTOR_PORT),<inspector-port>)/mcp"

.PHONY: repo-mcp-doctor
repo-mcp-doctor: repo-mcp-check-env ## Check the repo-mcp tunnel-client configuration and connectivity
	$(REPO_MCP_COMPOSE) --profile tunnel run --rm --build tunnel doctor --explain

.PHONY: repo-mcp-tunnel-up
repo-mcp-tunnel-up: repo-mcp-check-env ## Start repo-mcp + its own OpenAI Secure MCP Tunnel
	$(REPO_MCP_COMPOSE) --profile tunnel up -d --build

.PHONY: repo-mcp-down
repo-mcp-down: repo-mcp-check-env ## Stop repo-mcp and its tunnel
	$(REPO_MCP_COMPOSE) --profile tunnel down

.PHONY: repo-mcp-logs
repo-mcp-logs: repo-mcp-check-env ## Follow repo-mcp and tunnel logs
	$(REPO_MCP_COMPOSE) --profile tunnel logs -f
