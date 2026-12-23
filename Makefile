.PHONY: test-unit test-integration test-regression test-ui test-visual test-performance test-smoke test-feature test-quick test-all test-release test-report

test-unit:
	@bash macos/scripts/run-tests.sh unit

test-integration:
	@bash macos/scripts/run-tests.sh integration

test-regression:
	@bash macos/scripts/run-tests.sh regression

test-ui:
	@bash macos/scripts/run-tests.sh ui

test-visual:
	@bash macos/scripts/run-tests.sh visual

test-performance:
	@bash macos/scripts/run-tests.sh performance

test-smoke:
	@bash macos/scripts/run-tests.sh smoke

test-feature:
	@bash macos/scripts/run-tests.sh feature "$(FEATURE)"

test-quick:
	@bash macos/scripts/run-tests.sh quick

test-all:
	@bash macos/scripts/run-tests.sh all

test-release:
	@bash macos/scripts/run-tests.sh release

test-report:
	@python3 macos/scripts/generate-test-report.py
