DEV_DIR ?= /Library/Developer/CommandLineTools
SWIFT ?= DEVELOPER_DIR=$(DEV_DIR) swift
PYTHON ?= python3

.PHONY: help build-db verify-db verify-size build test verify-observability verify-holdouts ci

help:
	@echo "Deyis Software Factory Targets:"
	@echo "  make build-db             - Compile vacuumed sayings.sqlite from data/sayings.json"
	@echo "  make verify-db            - Validate corpus schema, golden vectors, and SQLite FTS5"
	@echo "  make verify-size          - Enforce <= 256 KB SQLite size budget and >= 120 sayings"
	@echo "  make build                - Build Swift package (DeyisCore + DeyisUI)"
	@echo "  make test                 - Run Swift unit, benchmark, and telemetry tests"
	@echo "  make verify-observability - Run static telemetry & SLO parity checks"
	@echo "  make verify-holdouts      - Run independent holdout scenario suite"
	@echo "  make ci                   - Run full Software Factory verification pipeline"

build-db:
	$(PYTHON) scripts/build_db.py --input data/sayings.json --output Sources/DeyisCore/Resources/sayings.sqlite

verify-db:
	$(PYTHON) scripts/verify_db.py --input data/sayings.json --db Sources/DeyisCore/Resources/sayings.sqlite --schema contracts/saying_schema_v1.json --vectors contracts/golden_vectors.json

verify-size: verify-db

build:
	$(SWIFT) build

test:
	$(SWIFT) test

verify-observability:
	$(PYTHON) scripts/audit_observability.py

verify-holdouts:
	$(PYTHON) factory/holdouts/run_holdouts.py

ci: build-db verify-size build test verify-observability verify-holdouts
