# Ubuntu host for the install/uninstall parity check (scripts/container-parity.sh).
#
# Two deliberate choices:
#  * a non-root user with passwordless sudo — Homebrew refuses to run as root, and
#    roles/zsh uses `become` with no interactive -K available here;
#  * ansible-core, NOT the `ansible` batteries package — so requirements.yml is genuinely
#    load-bearing and `ansible-galaxy` actually has to fetch the pinned collections.
#
# No credential, ssh key or git identity is ever copied in; see .dockerignore.
FROM ubuntu:24.04

ENV DEBIAN_FRONTEND=noninteractive
RUN apt-get update \
    && apt-get install -y --no-install-recommends \
        build-essential ca-certificates curl file git locales procps sudo \
        python3 python3-venv python3-pip \
    && locale-gen en_US.UTF-8 \
    && apt-get clean

ARG USERNAME=dev
RUN useradd --create-home --shell /bin/bash ${USERNAME} \
    && echo "${USERNAME} ALL=(ALL) NOPASSWD:ALL" > /etc/sudoers.d/${USERNAME} \
    && chmod 0440 /etc/sudoers.d/${USERNAME}

RUN git config --system http.version HTTP/1.1

USER ${USERNAME}
WORKDIR /home/${USERNAME}
# Noise and nondeterminism off for an unattended run. NOT setting HOMEBREW_NO_INSTALL_FROM_API:
# it forces a full homebrew-core tap clone instead of the lightweight JSON index, which is far
# slower and was itself the cause of an earlier failed run.
#
# Git over HTTP/2 is unreliable through colima's user-mode network: git protocol v2 handshakes
# to github.com fail most of the time with the misleading pair
#   "could not read Username for 'https://github.com'" / "expected flush after ref listing"
# (measured 1-2 successes out of 6; 6/6 with HTTP/1.1). Both settings below pin git to
# HTTP/1.1: the system config covers /usr/bin/git, which the Homebrew installer uses; the
# GIT_CONFIG_* variables cover any git, including the one Homebrew installs for itself.
# One literal for the prefix, exported under the name brew's own shellenv uses, so
# inventory/group_vars/dotfiles.yaml picks it up through ansible_facts['env'] with no override.
# Homebrew's installer does not read this to choose its location; the value must keep matching
# Homebrew's Linux default, which it does.
ENV HOMEBREW_PREFIX=/home/linuxbrew/.linuxbrew
ENV HOMEBREW_NO_ANALYTICS=1 \
    HOMEBREW_NO_ENV_HINTS=1 \
    GIT_CONFIG_COUNT=1 \
    GIT_CONFIG_KEY_0=http.version \
    GIT_CONFIG_VALUE_0=HTTP/1.1 \
    LANG=en_US.UTF-8 \
    PATH=/home/${USERNAME}/.venv/bin:${HOMEBREW_PREFIX}/bin:/home/${USERNAME}/.local/bin:/usr/local/bin:/usr/bin:/bin

WORKDIR /home/${USERNAME}/dotfiles
COPY --chown=${USERNAME}:${USERNAME} poetry.lock ./
# Use the same controller version as Poetry. Collections come from requirements.yml at run time.
RUN python3 -m venv /home/${USERNAME}/.venv \
    && core_version="$(python3 -c 'import tomllib; packages = tomllib.load(open("poetry.lock", "rb"))["package"]; (version,) = [p["version"] for p in packages if p["name"] == "ansible-core"]; print(version)')" \
    && /home/${USERNAME}/.venv/bin/pip install --no-cache-dir --quiet "ansible-core==${core_version}"

COPY --chown=${USERNAME}:${USERNAME} . /home/${USERNAME}/dotfiles
