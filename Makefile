# Gate and worktree entry points installed by `tk align --fix makefile`.
# The gate itself is `tk gate`: languages are detected from the tracked files
# and each stage family (format, lint, types, docs, security, tests at 100%
# coverage, dead code, audit, e2e) runs with the tools of the detected
# language. Replace one stage with your own recipe by declaring a target
# gate-<category> (format, lint, types, docs, security, tests, deadcode,
# audit, e2e): tk gate then runs it instead of its default.
TK ?= tk

.PHONY: gate check format install-toolchain wt-create wt-destroy wt-prune wt-list

gate check:
	$(TK) gate

install-toolchain:
	$(TK) gate --install

# Parallel work: one linked worktree per ticket branch, next to the checkout.
# BRANCH must be an existing branch (<kind>/<id>[-slug]); nothing is forced.
wt-create:
	@test -n "$(BRANCH)" || { echo "usage: make wt-create BRANCH=<existing branch>"; exit 1; }
	git worktree add "$(CURDIR)/../$(notdir $(CURDIR))-$(subst /,-,$(BRANCH))" "$(BRANCH)"

wt-destroy:
	@test -n "$(BRANCH)" || { echo "usage: make wt-destroy BRANCH=<branch>"; exit 1; }
	git worktree remove "$(CURDIR)/../$(notdir $(CURDIR))-$(subst /,-,$(BRANCH))"

wt-prune:
	git worktree prune

wt-list:
	git worktree list

# tk gate has no built-in stage family for the languages of this repository:
# the Java and C++ sources are Android platform code, and the C sources include
# freestanding code for the device. These targets judge them with the checks
# the project already runs (scripts/gate.sh, tests/), so a branch push never
# reports a green gate over unjudged code. The ROM build (Soong) stays the
# compiler of record for the platform headers and the generated AIDL code.
gate-lint-shell:
	scripts/lint.sh

gate-lint-c:
	scripts/gate.sh c

gate-lint-c++:
	scripts/gate.sh c++

gate-lint-java:
	scripts/gate.sh java

gate-tests-c:
	bash tests/input/run.sh
	bash tests/performance/test.sh

gate-tests-c++:
	bash tests/input/run.sh

gate-tests-java:
	bash tests/pixel-shift/test.sh

# Node and Python sources: the gate's own install and coverage steps assume a root
# package.json, which this repository does not have. These targets judge them with
# the per-language scripts their owners ship.
gate-format-node:
	scripts/gate-node.sh format

gate-lint-node:
	scripts/gate-node.sh lint

gate-audit-node:
	scripts/gate-node.sh audit

gate-format-python gate-lint-python gate-types-python gate-audit-python:
	scripts/gate-python.sh

gate-tests-node:
	bash tests/assistant/test.sh

gate-tests-python:
	scripts/gate-python.sh

