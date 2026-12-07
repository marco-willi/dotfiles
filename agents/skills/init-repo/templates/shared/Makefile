#################################################################################
# GLOBALS                                                                       #
#################################################################################

ifneq (,$(wildcard ./.env))
    include .env
    export
endif

#################################################################################
# COMMANDS                                                                      #
#################################################################################

.PHONY: help
help: ## Show all available commands
	@# firstword, not $(MAKEFILE_LIST): `include .env` above adds .env to that
	@# list, and grep over two files prefixes every match with "Makefile:",
	@# which awk then reports as the target name for every single target.
	@grep -E '^[a-zA-Z_-]+:.*?## .*$$' $(firstword $(MAKEFILE_LIST)) | awk 'BEGIN {FS = ":.*?## "}; {printf "\033[36m%-20s\033[0m %s\n", $$1, $$2}'

##### DATA

.PHONY: data
data: ## Download and prepare data
	@echo "Preparing Data"

##### TRAIN & DEV

.PHONY: tests
tests: ## Run tests
	pytest tests/
