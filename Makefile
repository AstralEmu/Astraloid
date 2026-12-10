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

# tk gate knows no stage family for every language of this repository: Java is
# Android platform code, and the C and C++ sources need the architecture, the
# binder and the AIDL headers that only the ROM build generates. These targets
# judge those languages with the checks the project already runs, so a branch
# push never reports a green gate over unjudged code. The compile of the
# platform sources themselves stays where it belongs, in the Soong build.
gate-lint-shell:
	scripts/lint.sh

gate-lint-c gate-tests-c:
	bash tests/input/run.sh
	bash tests/performance/test.sh

gate-lint-c++:
	clang++ -std=c++17 -Wall -Wextra -Werror -fsyntax-only overlay/hardware/thor-hardware/thor-hardware-permissions.cpp

gate-tests-c++:
	bash tests/input/run.sh

gate-lint-java gate-tests-java:
	bash tests/pixel-shift/test.sh
