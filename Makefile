.PHONY: help check bootstrap preflight smoke states verdicts clean
HOST ?=

help:
	@grep -E '^[a-z-]+:' Makefile | sed 's/:.*//' | column -c 80

check:            ## tool gap report, no changes
	./scripts/bootstrap.sh --check

bootstrap:        ## install missing tools
	./scripts/bootstrap.sh

preflight:        ## S0 for HOST=<ip>
	./scripts/preflight.sh $(HOST)

smoke:            ## harness self-test, no target traffic
	bash tests/smoke.sh

states:           ## print the state table
	python3 scripts/state.py states

verdicts:         ## list verdicts
	python3 scripts/verify.py --list

clean:            ## drop engagement data (keeps harness)
	rm -rf artifacts state verdicts reports engagements/current

space:            ## reclaim disk (caches only)
	./scripts/space.sh
