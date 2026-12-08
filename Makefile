.PHONY: build check test version template

build:
	@bash scripts/build.sh

check:
	@bash scripts/build.sh --check

test: build
	@bash tests/run.sh

version:
	@bash scripts/bump-version.sh $(V)
	@bash scripts/build.sh

template:
	@bash scripts/build-template.sh "$(or $(SRC),-)" "$(or $(OUT),-)" "$(V)"
