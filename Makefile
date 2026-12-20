is_terminal = $(shell tty &> /dev/null && echo true || echo false)
tty_escape = $(if $(filter true,$(is_terminal)),$(shell printf "\033[$(1)m"))
tty_mkbold = $(call tty_escape,1;$(1))
tty_bold = $(call tty_mkbold,39)
tty_blue = $(call tty_mkbold,34)
tty_red = $(call tty_mkbold,31)
tty_reset = $(call tty_escape,0)
tty_underline = $(call tty_escape,4;39)

export XDG_BIN_HOME ?= $(HOME)/.local/bin
export XDG_CACHE_HOME ?= $(HOME)/.cache
export XDG_CONFIG_DIRS ?= /etc/xdg
export XDG_CONFIG_HOME ?= $(HOME)/.config
export XDG_DATA_DIRS ?= /usr/local/share/:/usr/share/
export XDG_DATA_HOME ?= $(HOME)/.local/share
export XDG_LIB_HOME ?= $(HOME)/.local/lib
export XDG_STATE_HOME ?= $(HOME)/.local/state

UNAME_S := $(shell uname -s)
UNAME_M := $(shell uname -m)
PARENT_SHELL := $(notdir $(shell echo "$$SHELL"))

ifeq ($(UNAME_S), Linux)
	HOMEBREW_PREFIX := /home/linuxbrew/.linuxbrew

	ifeq ($(findstring bash, $(PARENT_SHELL)), bash)
		shell_rcfile := $(HOME)/.bashrc
	else ifeq ($(findstring zsh, $(PARENT_SHELL)), zsh)
		shell_rcfile := $(HOME)/.zshrc
	endif
else ifeq ($(UNAME_S), Darwin)
	ifeq ($(UNAME_M), arm64)
		HOMEBREW_PREFIX := /opt/homebrew
	else
		HOMEBREW_PREFIX := /usr/local
	endif
	ifeq ($(findstring bash, $(PARENT_SHELL)), bash)
		shell_rcfile := $(HOME)/.bash_profile
	else ifeq ($(findstring zsh, $(PARENT_SHELL)), zsh)
		shell_rcfile := $(HOME)/.zprofile
	endif
else
$(error Unsupported operating system $(UNAME_S))
endif

.DEFAULT_GOAL := help

.PHONY: xdg-dirs
# Internal bootstrap step: create XDG directories. Existing roots keep their modes;
# missing roots are created private (0700) under umask 077, bin becomes 0755 only
# when this run created it. Intermediate directories (~/.local) inherit umask 077.
xdg-dirs: xcode-install
	@set -- "$${XDG_BIN_HOME:-$$HOME/.local/bin}" "$${XDG_CACHE_HOME:-$$HOME/.cache}" \
		"$${XDG_CONFIG_HOME:-$$HOME/.config}" "$${XDG_DATA_HOME:-$$HOME/.local/share}" \
		"$${XDG_LIB_HOME:-$$HOME/.local/lib}" "$${XDG_STATE_HOME:-$$HOME/.local/state}"; \
		python3 scripts/validate-xdg-roots.py "$$HOME" "$$@" || exit $$?; \
		fresh_bin=; [ -d "$$1" ] || fresh_bin=1; \
		(umask 077; mkdir -p "$$@") || exit $$?; \
		[ -z "$$fresh_bin" ] || [ ! -d "$$1" ] || chmod 0755 "$$1"

.PHONY: xcode-install
# Historical target name: this bootstraps Command Line Tools, not the full Xcode app.
xcode-install:
ifeq ($(UNAME_S), Darwin)
	@echo "$(tty_blue)---$(tty_reset) $(tty_bold)Checking Apple command-line tools...$(tty_reset)"
	@if xcode-select -p >/dev/null 2>&1 && xcrun --find clang >/dev/null 2>&1; then \
		echo "$(tty_blue)...$(tty_reset) $(tty_bold)Apple command-line tools are available$(tty_reset)"; \
	else \
		xcode-select --install || exit $$?; \
		echo "Complete the Command Line Tools installation in macOS, then rerun this command." >&2; \
		exit 1; \
	fi
endif

HOMEBREW := $(HOMEBREW_PREFIX)/bin/brew

.PHONY: brew-install
ifeq ($(shell_rcfile),)
brew-install:
	@echo "Homebrew profile setup requires Bash or Zsh" >&2; exit 1
else
# Internal bootstrap step: install Homebrew and set up the shell profile.
brew-install: xdg-dirs
	@if [ ! -x "$(HOMEBREW)" ]; then \
		bash scripts/homebrew-installer.sh install && test -x "$(HOMEBREW)" || exit 1; \
		python3 scripts/brew-profile.py install "$(shell_rcfile)" "$(HOMEBREW)"; \
	elif [ "$(PARENT_SHELL)" = bash ]; then \
		python3 scripts/brew-profile.py install "$(shell_rcfile)" "$(HOMEBREW)"; \
	fi
endif

PIPX := $(HOMEBREW_PREFIX)/bin/pipx
PYTHON := $(HOMEBREW_PREFIX)/bin/python3.13
POETRY := $(if $(XDG_BIN_HOME),$(XDG_BIN_HOME),$(HOME)/.local/bin)/poetry

.PHONY: poetry-install
# Internal bootstrap step: install poetry via pipx.
poetry-install: brew-install
	@echo "$(tty_blue)---$(tty_reset) $(tty_bold)Checking poetry installation...$(tty_reset)"
	@test -x "$(PYTHON)" || "$(HOMEBREW)" install python@3.13
	@test -x "$(PIPX)" || "$(HOMEBREW)" install pipx
	@if (test -x "$(POETRY)"); then \
		echo "$(tty_blue)...$(tty_reset) $(tty_bold)Poetry already installed$(tty_reset)"; \
	else \
		echo "$(tty_bold)Installing poetry...$(tty_reset)"; \
		PIPX_BIN_DIR="$$(dirname "$(POETRY)")" "$(PIPX)" install --force poetry==2.1.1 && test -x "$(POETRY)" || exit 1; \
		echo "$(tty_blue)...$(tty_reset) $(tty_bold)Poetry installed$(tty_reset)"; \
	fi

.PHONY: poetry-install-dependencies
# Internal bootstrap step: install poetry dependencies (ansible, linters).
poetry-install-dependencies: poetry-install
	@echo "$(tty_blue)---$(tty_reset) $(tty_bold)Installing poetry dependencies...$(tty_reset)"
	@"$(POETRY)" install
	@echo "$(tty_blue)...$(tty_reset) $(tty_bold)Poetry dependencies installed$(tty_reset)"

# Installs the Ansible collections pinned in requirements.yml. Requires network. Depends on
# poetry being installed: it runs through $(POETRY), and personal-install reaches this target,
# so `make personal-install` on a machine that never ran `make install` now bootstraps poetry
# instead of invoking a binary that does not exist yet.
# The playbook calls community.general.* and ansible.posix.synchronize; without this the run
# depends on whatever the ansible package happens to bundle.
.PHONY: collections-install
# Internal bootstrap step: install pinned ansible collections.
collections-install: poetry-install-dependencies
	@echo "$(tty_blue)---$(tty_reset) $(tty_bold)Installing pinned ansible collections...$(tty_reset)"
	@"$(POETRY)" run ansible-galaxy collection install -r requirements.yml
	@echo "$(tty_blue)...$(tty_reset) $(tty_bold)Collections installed$(tty_reset)"

.PHONY: personal-install
personal-install: collections-install ## Provision macOS: playbook plus casks
	@"$(POETRY)" run ansible-playbook \
		-e ansible_python_interpreter=$(PYTHON) \
		-e brew_prefix=$(HOMEBREW_PREFIX) \
		-e desired_state=present -e brew_casks_from_terminal=true \
		-l personal \
		playbooks/personal.yaml
	@"$(POETRY)" run python scripts/brew-casks.py present "$(HOMEBREW)"

.PHONY: install
install: poetry-install-dependencies personal-install ## Full install: poetry deps plus macOS provisioning
	@echo "$(tty_blue)...$(tty_reset) $(tty_bold)Done$(tty_reset)"

# Confirm before removing any managed state or invoking the upstream uninstaller.
.PHONY: uninstall
uninstall: ## Remove managed config, packages and Homebrew
	@if [ "$${DOTFILES_ASSUME_YES:-}" != "1" ]; then \
		if [ ! -t 0 ]; then \
			echo "$(tty_red)!!!$(tty_reset) $(tty_bold)Refusing to uninstall unattended$(tty_reset)" >&2; \
			echo "    stdin is not a terminal and DOTFILES_ASSUME_YES is not set." >&2; \
			exit 1; \
		fi; \
		printf '%s' "This removes the managed dotfiles and Homebrew packages under $(HOMEBREW_PREFIX). Type 'yes' to proceed: "; \
		read -r reply; \
		if [ "$$reply" != "yes" ]; then echo "Aborted; nothing was removed"; exit 1; fi; \
	fi
	@set -eu; \
		installer=$$(mktemp "$${TMPDIR:-/tmp}/dotfiles-brew.XXXXXXXX"); trap 'rm -f "$$installer"' EXIT; \
		if [ -x "$(HOMEBREW)" ]; then \
			bash scripts/homebrew-installer.sh uninstall --download-to "$$installer"; \
		fi; \
		"$(POETRY)" run python scripts/brew-casks.py absent "$(HOMEBREW)"; \
		"$(POETRY)" run ansible-playbook \
			-e ansible_python_interpreter=$(PYTHON) -e brew_prefix=$(HOMEBREW_PREFIX) \
			-e desired_state=absent -e brew_casks_from_terminal=true \
			-l personal playbooks/personal.yaml; \
		if [ -s "$$installer" ]; then /bin/bash "$$installer" --force --path "$(HOMEBREW_PREFIX)"; fi
	@python3 scripts/brew-profile.py uninstall "$(HOMEBREW)"
	@if [ -d "$(HOMEBREW_PREFIX)" ]; then echo "Retained remaining files under $(HOMEBREW_PREFIX)"; fi
	@echo "$(tty_blue)...$(tty_reset) $(tty_bold)Done$(tty_reset)"

.PHONY: nvim-lock
nvim-lock: ## Sync the live nvim lazy-lock.json into the repo
	@echo "$(tty_blue)---$(tty_reset) $(tty_bold)Syncing nvim plugin lockfile into the repo...$(tty_reset)"
	@cp "$(XDG_CONFIG_HOME)/nvim/lazy-lock.json" roles/nvim/files/nvim.d/lazy-lock.json
	@echo "$(tty_blue)...$(tty_reset) $(tty_bold)Lockfile synced; review and commit it yourself$(tty_reset)"

# Builds an Ubuntu image and runs the full install/uninstall parity check inside it.
# Requires a running Docker daemon (colima start) and network access.
# Nothing is written outside this repository on the host: the repo is COPIED into the image.
# The FULL Linux formula set is the default because a shrunken default would let the check
# pass while real formulas leak; the 6-formula path is opt-in via `make ubuntu-check-fast`
# (MINIMAL=true). The full set compiles a lot from source on arm64_linux and takes hours.
# MINIMAL has no default here: scripts/container-parity.sh owns it.
DOCKER ?= docker
UBUNTU_IMAGE ?= dotfiles-ubuntu-parity
PARITY_LABEL := io.dotfiles.parity=true
MINIMAL ?=

.PHONY: ubuntu-check
ubuntu-check: ## Full Ubuntu install/uninstall parity in Docker (hours)
	@if ! $(DOCKER) info >/dev/null 2>&1; then \
		echo "$(tty_red)!!!$(tty_reset) $(tty_bold)No reachable Docker daemon$(tty_reset)" >&2; \
		echo "    Start one first, e.g. 'colima start', then re-run 'make ubuntu-check'." >&2; \
		exit 1; \
	fi
	@echo "$(tty_blue)---$(tty_reset) $(tty_bold)Building $(UBUNTU_IMAGE)...$(tty_reset)"
	@$(DOCKER) build --label $(PARITY_LABEL) -t $(UBUNTU_IMAGE) .
	@echo "$(tty_blue)---$(tty_reset) $(tty_bold)Running install/uninstall parity check...$(tty_reset)"
	@$(DOCKER) run --rm --label $(PARITY_LABEL) \
		-e DOTFILES_ASSUME_YES=1 \
		-e MINIMAL=$(MINIMAL) \
		$(UBUNTU_IMAGE) bash scripts/container-parity.sh

# Same parity check on a 6-formula subset — minutes instead of hours. Use while iterating on
# the harness; it exercises every role and both plays, just less installed software.
.PHONY: ubuntu-check-fast
ubuntu-check-fast: ## Parity on a 6-formula subset (minutes)
	@$(MAKE) ubuntu-check MINIMAL=true

# Remove only stopped containers and unused images labeled by this parity harness.
# Shared build cache and networks are retained. Legacy unlabeled images require manual
# inspection; a familiar image name alone does not establish ownership.
.PHONY: ubuntu-clean
ubuntu-clean: ## Remove parity containers and images
	@$(DOCKER) container prune -f --filter label=$(PARITY_LABEL)
	@$(DOCKER) image prune -af --filter label=$(PARITY_LABEL)

# Opens an interactive shell in the Ubuntu parity image, for poking at a failed run by hand.
# Requires a running Docker daemon and the image already built (make ubuntu-check builds it).
.PHONY: ubuntu-shell
ubuntu-shell: ## Interactive shell in the parity image
	@$(DOCKER) run --rm --label $(PARITY_LABEL) -it $(UBUNTU_IMAGE) bash

.PHONY: docs-check
docs-check: ## Lint documentation and check local references and shell examples
	@markdownlint AGENTS.md README.md roles/nvim/AGENTS.md
	@python3 scripts/test-documentation.py

# Matches the versions pinned in poetry.lock against the OSV advisory database (network).
# Requires osv-scanner (brew install osv-scanner). Exit code 1 means known vulnerabilities
# were found; other non-zero codes are scan errors. The lefthook pre-push hook runs this
# target when a push changes poetry.lock.
.PHONY: deps-audit
deps-audit: ## Scan poetry.lock for known vulnerabilities (osv-scanner, network)
	@osv-scanner scan source --lockfile=poetry.lock

.PHONY: lint
lint: ## Run yamllint, ansible-lint, stylua, luacheck, markdownlint
	@poetry run yamllint .
	@poetry run ansible-lint
	@stylua --check roles/nvim/files/nvim.d
	@luacheck roles/nvim/files/nvim.d
	@markdownlint .

.PHONY: help
help: ## Show available targets
	@grep -E '^[a-zA-Z_-]+:.*## ' $(MAKEFILE_LIST) | awk 'BEGIN {FS = ":.*## "}; {printf "$(tty_blue)%-28s$(tty_reset) %s\n", $$1, $$2}'
