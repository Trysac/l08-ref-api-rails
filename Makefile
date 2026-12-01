# Aforo API in Ruby on Rails (l08-ref-api-rails). Validation targets run scripts/run_ci.py, which
# appends one devlog.v1 line to devlog/ci.jsonl. Ports: 20880 test mode, 20881 non-test probe.
SHELL := /bin/sh
.DEFAULT_GOAL := help
PY ?= python
SPEC_TAG ?= v2.0.0
SPEC_REPO ?= $(if $(wildcard ../r1-aforo-spec/.git),../r1-aforo-spec,https://github.com/Trysac/r1-aforo-spec.git)
TARGET ?= http://127.0.0.1:20880

.PHONY: help setup spec spec-sync up run seed test ci e2e conformance eval load bench backup policies report

help: ## List targets
	@grep -hE '^[a-z-]+:.*?## ' $(MAKEFILE_LIST) | awk 'BEGIN{FS=":.*?## "}{printf "  %-12s %s\n", $$1, $$2}'

setup: spec ## Install gems into vendor/bundle, pin the spec, enable the pre-push hook
	bundle config set --local path vendor/bundle
	bundle install
	git config core.hooksPath .githooks

spec: ## Clone r1-aforo-spec at SPEC_TAG into .aforo-spec (read only) and install the suite
	@if [ ! -d .aforo-spec ]; then git clone --depth 1 --branch $(SPEC_TAG) $(SPEC_REPO) .aforo-spec; fi
	cd .aforo-spec && uv sync --frozen && npm ci --no-audit --no-fund && uv run --frozen python scripts/install_hurl.py

spec-sync: ## Copy the contract files from the pinned spec into config/contract
	cp .aforo-spec/contract/openapi.yaml .aforo-spec/contract/problems.yaml .aforo-spec/contract/seed/seed-v1.json config/contract/

up run: ## Run locally in test mode on 20880 (one process, two SQLite files)
	AFORO_TEST_MODE=true AFORO_PORT=20880 AFORO_CLOCK_FIXED=2027-03-01T12:00:00Z ruby bin/aforo

seed: ## Reset a running test-mode instance to the seed
	curl -fsS -X POST $(TARGET)/__test__/reset

test: ## RSpec with the 85 % coverage gate
	CI=1 bundle exec rspec

policies: ## Regenerate docs/endpoint-policies.md (u709)
	AFORO_TEST_MODE=true ruby bin/aforo policies > docs/endpoint-policies.md

ci: ## Full local validation (logs to devlog/ci.jsonl)
	$(PY) scripts/run_ci.py ci

e2e conformance: ## Full conformance profile (300 clients, 500 examples per operation, Newman)
	$(PY) scripts/run_ci.py e2e

eval: ## Acceptance layer only
	$(PY) scripts/run_ci.py eval

load: ## Race layer only
	$(PY) scripts/run_ci.py load

bench: ## The stampede (300 clients, one 50-seat event) and its spread baseline
	$(PY) scripts/measure_race.py
	$(PY) scripts/measure_race.py --events 300 --capacity 2 --out race-spread.json

backup: ## Litestream replicate and restore to a local directory, timed and verified
	$(PY) scripts/measure_litestream.py

report: ## Regenerate docs/development-report.md from devlog/
	$(PY) scripts/devlog_report.py
