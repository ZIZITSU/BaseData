# Common tasks. Run `make help` to list them. Everything runs inside Docker,
# so the only requirement on your machine is Docker with Compose v2.

COMPOSE := docker compose
# The api and web containers run as you (see docker-compose.yml).
export HOST_UID := $(shell id -u)
export HOST_GID := $(shell id -g)
DB      := $(COMPOSE) exec -T db

.DEFAULT_GOAL := help
.PHONY: help up down logs reset-db migrate seed psql test test-db test-routines test-api lint lint-api lint-web format er-diagram

help: ## List the available commands
	@grep -E '^[a-z-]+:.*## ' $(MAKEFILE_LIST) | awk 'BEGIN {FS = ":.*## "} {printf "  make %-10s %s\n", $$1, $$2}'

up: ## Build and start db, migrations, api and web
	@# Create the web container's mount points as you, not root (see docker-compose.yml).
	@mkdir -p frontend/node_modules frontend/.next-docker
	$(COMPOSE) up --build -d
	@echo "web http://localhost:$${WEB_PORT:-3000}  api http://localhost:$${API_PORT:-8000}/docs"

down: ## Stop everything (data is kept)
	$(COMPOSE) down

logs: ## Follow the logs of all services
	$(COMPOSE) logs -f

reset-db: ## Delete the database volume and rebuild from migrations and seeds
	$(COMPOSE) down -v
	$(COMPOSE) up --build -d

migrate: ## Apply new migrations
	$(DB) /db/migrate.sh

seed: ## Load development seed data
	$(DB) /db/seed.sh

psql: ## Open a psql shell on the dev database
	$(COMPOSE) exec db psql

test: test-db test-routines test-api ## Run all tests

test-routines: ## Check every function, procedure and trigger is named in a pgTAP test (TH-01)
	node scripts/check-routine-tests.mjs

test-db: ## Run the pgTAP tests in db/tests
	$(DB) pg_prove --failures --ext .sql -r /db/tests/

test-api: ## Run the API tests (pytest) on a fresh test database
	@# A separate database, so the tests never touch your dev data.
	$(DB) dropdb --if-exists --force clearissue_test
	$(DB) createdb clearissue_test
	$(DB) env PGDATABASE=clearissue_test /db/migrate.sh > /dev/null
	$(COMPOSE) exec -T api pytest

lint: lint-api lint-web ## Run all linters

lint-api: ## Lint and format-check the API (ruff)
	$(COMPOSE) exec -T api ruff check .
	$(COMPOSE) exec -T api ruff format --check .

lint-web: ## Lint and type-check the web app
	$(COMPOSE) exec -T web npm run lint
	$(COMPOSE) exec -T web npm run typecheck

format: ## Auto-format the API code
	$(COMPOSE) exec -T api ruff format .
	$(COMPOSE) exec -T api ruff check --fix .

er-diagram: ## Regenerate docs/er-diagram.* from the dev database (needs graphviz)
	scripts/er-diagram.sh
