# SCA Makefile - Simplified with macros
# Uses scripts/build-help.sh to generate help text

.PHONY: all clean deploy check check-hw check-ubuntu-key check-armbian-image check-gnupg check-pam integration docs docs-check

all: sca

#------------------------------------------------------------------------------
# Helper macro: Build help for a command
# $(1) = parent (e.g., create)
# $(2) = subcommand (e.g., key) or empty for parent command
# Prerequisites are every file scripts/build-help.sh reads: the five help
# sources, src/help/options.txt and, for a subcommand, the parent's
# options.txt and further_read.txt when they exist.
#------------------------------------------------------------------------------
HELP_SOURCES := command_title.txt abstract.txt syntax.txt options.txt further_read.txt

define build_help
$(if $(2),build/$(1)/$(2)/help/help.txt,build/$(1)/help/help.txt): build/common/help/help.txt \
		$(addprefix src/$(1)$(if $(2),/$(2))/help/,$(HELP_SOURCES)) src/help/options.txt \
		$(if $(2),$(wildcard src/$(1)/help/options.txt src/$(1)/help/further_read.txt))
	@mkdir -p $$(dir $$@)
	bash ./scripts/build-help.sh $$@ src/$(1)$(if $(2),/$(2))/help $(if $(2),$(1),)
endef

#------------------------------------------------------------------------------
# Helper macro: Build a subcommand script
# $(1) = parent (e.g., create)
# $(2) = subcommand (e.g., key)
#------------------------------------------------------------------------------
define build_subcmd
build/$(1)/$(2)/$(1)_$(2).sh: src/$(1)/$(2)/$(1)_$(2).sh build/$(1)/$(2)/help/help.txt
	@mkdir -p $$(dir $$@)
	sed -e '/@@@HELP@@@/{r build/$(1)/$(2)/help/help.txt' -e 'd}' $$< > $$@
endef

#------------------------------------------------------------------------------
# Common help template
#------------------------------------------------------------------------------
build/common/help/help.txt: src/common/help/help.txt src/common/help/title.txt
	@mkdir -p build/common/help
	sed -e '/@@@TITLE@@@/{r src/common/help/title.txt' -e 'd}' $< > $@

#------------------------------------------------------------------------------
# Top-level sca help
#------------------------------------------------------------------------------
build/help/help.txt: build/common/help/help.txt src/help/command_title.txt \
		src/help/abstract.txt src/help/syntax.txt src/help/options.txt src/help/further_read.txt
	@mkdir -p build/help
	bash ./scripts/build-help.sh $@ src/help

#------------------------------------------------------------------------------
# CREATE command and subcommands
#------------------------------------------------------------------------------
CREATE_SUBCMDS := key csr crt crl pub pub_ssh crt_pub_ssh ssh_crt

$(eval $(call build_help,create,))
$(foreach s,$(CREATE_SUBCMDS),$(eval $(call build_help,create,$(s))))
$(foreach s,$(CREATE_SUBCMDS),$(eval $(call build_subcmd,create,$(s))))

build/create/create.sh: src/create/create.sh build/create/help/help.txt \
		$(foreach s,$(CREATE_SUBCMDS),build/create/$(s)/create_$(s).sh)
	@mkdir -p build/create
	sed -e '/@@@HELP@@@/{r build/create/help/help.txt' -e 'd}' $< > $@
	cat $(foreach s,$(CREATE_SUBCMDS),build/create/$(s)/create_$(s).sh) >> $@

create: build/create/create.sh

#------------------------------------------------------------------------------
# DISPLAY command and subcommands
#------------------------------------------------------------------------------
DISPLAY_SUBCMDS := crt csr p12

$(eval $(call build_help,display,))
$(foreach s,$(DISPLAY_SUBCMDS),$(eval $(call build_help,display,$(s))))
$(foreach s,$(DISPLAY_SUBCMDS),$(eval $(call build_subcmd,display,$(s))))

build/display/display.sh: src/display/display.sh build/display/help/help.txt \
		$(foreach s,$(DISPLAY_SUBCMDS),build/display/$(s)/display_$(s).sh)
	@mkdir -p build/display
	sed -e '/@@@HELP@@@/{r build/display/help/help.txt' -e 'd}' \
		-e '/@@@GENERIC HELP@@@/{r build/display/help/help.txt' -e 'd}' $< > $@
	cat $(foreach s,$(DISPLAY_SUBCMDS),build/display/$(s)/display_$(s).sh) >> $@

display: build/display/display.sh

#------------------------------------------------------------------------------
# EXPORT command and subcommands
#------------------------------------------------------------------------------
EXPORT_SUBCMDS := crt_pub_ssh csr p12

$(eval $(call build_help,export,))
$(foreach s,$(EXPORT_SUBCMDS),$(eval $(call build_help,export,$(s))))
$(foreach s,$(EXPORT_SUBCMDS),$(eval $(call build_subcmd,export,$(s))))

build/export/export.sh: src/export/export.sh build/export/help/help.txt \
		$(foreach s,$(EXPORT_SUBCMDS),build/export/$(s)/export_$(s).sh)
	@mkdir -p build/export
	sed -e '/@@@HELP@@@/{r build/export/help/help.txt' -e 'd}' $< > $@
	cat $(foreach s,$(EXPORT_SUBCMDS),build/export/$(s)/export_$(s).sh) >> $@

export: build/export/export.sh

#------------------------------------------------------------------------------
# IMPORT command
#------------------------------------------------------------------------------
$(eval $(call build_help,import,))

build/import/import.sh: src/import/import.sh build/import/help/help.txt
	@mkdir -p build/import
	sed -e '/@@@HELP@@@/{r build/import/help/help.txt' -e 'd}' $< > $@

import: build/import/import.sh

#------------------------------------------------------------------------------
# INIT command and subcommands
#------------------------------------------------------------------------------
INIT_SUBCMDS := demo openssl_ca_db sca_usb_stick

$(eval $(call build_help,init,))
$(foreach s,$(INIT_SUBCMDS),$(eval $(call build_help,init,$(s))))
$(foreach s,$(filter-out sca_usb_stick,$(INIT_SUBCMDS)),$(eval $(call build_subcmd,init,$(s))))

# Custom build rule for init_sca_usb_stick: substitutes @@@HELP@@@ plus the
# bundled ubuntu cd image signing key, which checks the ubuntu iso SHA256SUMS
# signature at runtime, so build/sca.sh stays a single file.
build/init/sca_usb_stick/init_sca_usb_stick.sh: src/init/sca_usb_stick/init_sca_usb_stick.sh \
		build/init/sca_usb_stick/help/help.txt \
		src/init/sca_usb_stick/ubuntu-cdimage-keyring.asc
	@mkdir -p $(dir $@)
	sed -e '/@@@HELP@@@/{r build/init/sca_usb_stick/help/help.txt' -e 'd}' $< | \
		sed -e '/@@@UBUNTU CDIMAGE KEYRING@@@/{r src/init/sca_usb_stick/ubuntu-cdimage-keyring.asc' -e 'd}' \
		> $@

build/init/init.sh: src/init/init.sh build/init/help/help.txt \
		$(foreach s,$(INIT_SUBCMDS),build/init/$(s)/init_$(s).sh)
	@mkdir -p build/init
	sed -e '/@@@HELP@@@/{r build/init/help/help.txt' -e 'd}' $< > $@
	cat $(foreach s,$(INIT_SUBCMDS),build/init/$(s)/init_$(s).sh) >> $@

init: build/init/init.sh

#------------------------------------------------------------------------------
# REQUEST command (no subcommands)
#------------------------------------------------------------------------------
$(eval $(call build_help,request,))

build/request/request.sh: src/request/request.sh build/request/help/help.txt
	@mkdir -p build/request
	sed -e '/@@@HELP@@@/{r build/request/help/help.txt' -e 'd}' $< > $@

request: build/request/request.sh

#------------------------------------------------------------------------------
# SECURITY_KEY command and subcommands
#------------------------------------------------------------------------------
SECURITY_KEY_SUBCMDS := change_pin fido2_credentials fido2_git fido2_init fido2_login fido2_reset fido2_ssh get_crt id info init oath openpgp_change_pin openpgp_git openpgp_init openpgp_key openpgp_reset openpgp_ssh openpgp_unblock_pin otp_chalresp piv_ssh reset unblock_pin upload verify wait_for

$(eval $(call build_help,security_key,))
$(foreach s,$(SECURITY_KEY_SUBCMDS),$(eval $(call build_help,security_key,$(s))))
$(foreach s,$(SECURITY_KEY_SUBCMDS),$(eval $(call build_subcmd,security_key,$(s))))

build/security_key/security_key.sh: src/security_key/security_key.sh build/security_key/help/help.txt \
		$(foreach s,$(SECURITY_KEY_SUBCMDS),build/security_key/$(s)/security_key_$(s).sh)
	@mkdir -p build/security_key
	sed -e '/@@@HELP@@@/{r build/security_key/help/help.txt' -e 'd}' $< > $@
	cat $(foreach s,$(SECURITY_KEY_SUBCMDS),build/security_key/$(s)/security_key_$(s).sh) >> $@

security_key: build/security_key/security_key.sh

#------------------------------------------------------------------------------
# APPLIANCE command and subcommands
#------------------------------------------------------------------------------
APPLIANCE_SUBCMDS := info verify
# one data file per platform. the platform names are substituted for
# @@@APPLIANCE PLATFORMS@@@ in the code, help, completion and docs, so adding a
# platform is adding a file.
APPLIANCE_PLATFORM_FILES := $(sort $(wildcard src/appliance/platforms/*.conf))
APPLIANCE_PLATFORMS := $(basename $(notdir $(APPLIANCE_PLATFORM_FILES)))

$(eval $(call build_help,appliance,))
$(foreach s,$(APPLIANCE_SUBCMDS),$(eval $(call build_help,appliance,$(s))))
$(foreach s,$(APPLIANCE_SUBCMDS),$(eval $(call build_subcmd,appliance,$(s))))

# the profiles, each under a [<platform>] header, for @@@APPLIANCE PLATFORM PROFILES@@@
build/appliance/platforms.txt: $(APPLIANCE_PLATFORM_FILES)
	@mkdir -p build/appliance
	for f in $^; do b=$${f##*/}; echo "[$${b%.conf}]"; cat "$$f"; done > $@

build/appliance/appliance.sh: src/appliance/appliance.sh build/appliance/help/help.txt \
		build/appliance/platforms.txt \
		$(foreach s,$(APPLIANCE_SUBCMDS),build/appliance/$(s)/appliance_$(s).sh)
	@mkdir -p build/appliance
	sed -e '/@@@HELP@@@/{r build/appliance/help/help.txt' -e 'd}' \
		-e '/@@@APPLIANCE PLATFORM PROFILES@@@/{r build/appliance/platforms.txt' -e 'd}' $< > $@
	cat $(foreach s,$(APPLIANCE_SUBCMDS),build/appliance/$(s)/appliance_$(s).sh) >> $@

appliance: build/appliance/appliance.sh

#------------------------------------------------------------------------------
# APPROVE command (no subcommands)
#------------------------------------------------------------------------------
$(eval $(call build_help,approve,))

build/approve/approve.sh: src/approve/approve.sh build/approve/help/help.txt
	@mkdir -p build/approve
	sed -e '/@@@HELP@@@/{r build/approve/help/help.txt' -e 'd}' $< > $@

approve: build/approve/approve.sh

#------------------------------------------------------------------------------
# REVOKE command (no subcommands)
#------------------------------------------------------------------------------
$(eval $(call build_help,revoke,))

build/revoke/revoke.sh: src/revoke/revoke.sh build/revoke/help/help.txt
	@mkdir -p build/revoke
	sed -e '/@@@HELP@@@/{r build/revoke/help/help.txt' -e 'd}' $< > $@

revoke: build/revoke/revoke.sh

#------------------------------------------------------------------------------
# SCRUB_LOG command (no subcommands)
#------------------------------------------------------------------------------
$(eval $(call build_help,scrub_log,))

build/scrub_log/scrub_log.sh: src/scrub_log/scrub_log.sh build/scrub_log/help/help.txt
	@mkdir -p build/scrub_log
	sed -e '/@@@HELP@@@/{r build/scrub_log/help/help.txt' -e 'd}' $< > $@

scrub_log: build/scrub_log/scrub_log.sh

#------------------------------------------------------------------------------
# VERSION command (no subcommands)
#------------------------------------------------------------------------------
$(eval $(call build_help,version,))

build/version/version.sh: src/version/version.sh build/version/help/help.txt
	@mkdir -p build/version
	sed -e '/@@@HELP@@@/{r build/version/help/help.txt' -e 'd}' $< > $@

version: build/version/version.sh

#------------------------------------------------------------------------------
# CONFIG command and subcommands
#------------------------------------------------------------------------------
# config_create has extra placeholders, so it gets a custom build rule below
CONFIG_SUBCMDS := get load reset resolve save set
CONFIG_ALL_SUBCMDS := create $(CONFIG_SUBCMDS)

$(eval $(call build_help,config,))
$(foreach s,$(CONFIG_ALL_SUBCMDS),$(eval $(call build_help,config,$(s))))
$(foreach s,$(CONFIG_SUBCMDS),$(eval $(call build_subcmd,config,$(s))))

# Custom build rule for config_create: substitutes @@@HELP@@@ plus the 4 embedded
# config/ini placeholders that get written to ~/.sca/config/ at runtime.
CONFIG_CREATE_SRC := src/config/create
build/config/create/config_create.sh: src/config/create/config_create.sh \
		build/config/create/help/help.txt \
		$(CONFIG_CREATE_SRC)/default_sca_config.sh \
		$(CONFIG_CREATE_SRC)/default_conventions.sh \
		$(CONFIG_CREATE_SRC)/default_openssl_config.ini \
		$(CONFIG_CREATE_SRC)/pkcs11_openssl_config.ini
	@mkdir -p $(dir $@)
	sed -e '/@@@HELP@@@/{r build/config/create/help/help.txt' -e 'd}' $< | \
		sed -e '/@@@DEFAULT SCA CONFIG@@@/{r $(CONFIG_CREATE_SRC)/default_sca_config.sh' -e 'd}' | \
		sed -e '/@@@DEFAULT CONVENTIONS@@@/{r $(CONFIG_CREATE_SRC)/default_conventions.sh' -e 'd}' | \
		sed -e '/@@@DEFAULT OPENSSL CONFIG@@@/{r $(CONFIG_CREATE_SRC)/default_openssl_config.ini' -e 'd}' | \
		sed -e '/@@@PKCS11 OPENSSL CONFIG@@@/{r $(CONFIG_CREATE_SRC)/pkcs11_openssl_config.ini' -e 'd}' \
		> $@

build/config/config.sh: src/config/config.sh build/config/help/help.txt \
		$(foreach s,$(CONFIG_ALL_SUBCMDS),build/config/$(s)/config_$(s).sh)
	@mkdir -p build/config
	sed -e '/@@@HELP@@@/{r build/config/help/help.txt' -e 'd}' $< > $@
	cat $(foreach s,$(CONFIG_ALL_SUBCMDS),build/config/$(s)/config_$(s).sh) >> $@

config: build/config/config.sh

#------------------------------------------------------------------------------
# LIST command and subcommands
#------------------------------------------------------------------------------
LIST_SUBCMDS := cas configs hosts services subcas users

$(eval $(call build_help,list,))
$(foreach s,$(LIST_SUBCMDS),$(eval $(call build_help,list,$(s))))
$(foreach s,$(LIST_SUBCMDS),$(eval $(call build_subcmd,list,$(s))))

build/list/list.sh: src/list/list.sh build/list/help/help.txt \
		$(foreach s,$(LIST_SUBCMDS),build/list/$(s)/list_$(s).sh)
	@mkdir -p build/list
	sed -e '/@@@HELP@@@/{r build/list/help/help.txt' -e 'd}' $< > $@
	cat $(foreach s,$(LIST_SUBCMDS),build/list/$(s)/list_$(s).sh) >> $@

list: build/list/list.sh

#------------------------------------------------------------------------------
# TEST command
#------------------------------------------------------------------------------
$(eval $(call build_help,test,))

build/test/test.sh: src/test/test.sh build/test/help/help.txt
	@mkdir -p build/test
	sed -e '/@@@HELP@@@/{r build/test/help/help.txt' -e 'd}' $< > $@

test: build/test/test.sh

#------------------------------------------------------------------------------
# INSTALL command
#------------------------------------------------------------------------------
$(eval $(call build_help,install,))

build/install/install.sh: src/install/install.sh build/install/help/help.txt
	@mkdir -p build/install
	sed -e '/@@@HELP@@@/{r build/install/help/help.txt' -e 'd}' $< > $@

install: build/install/install.sh

#------------------------------------------------------------------------------
# COMPLETION command
#------------------------------------------------------------------------------
COMPLETION_SCRIPTS := src/approve/complete_bash.sh src/revoke/complete_bash.sh \
	src/scrub_log/complete_bash.sh src/version/complete_bash.sh \
	src/completion/complete_bash.sh \
	src/config/complete_bash.sh src/create/complete_bash.sh src/display/complete_bash.sh \
	src/export/complete_bash.sh src/import/complete_bash.sh src/init/complete_bash.sh \
	src/list/complete_bash.sh src/request/complete_bash.sh src/test/complete_bash.sh \
	src/install/complete_bash.sh src/security_key/complete_bash.sh \
	src/appliance/complete_bash.sh src/complete_bash.sh

$(eval $(call build_help,completion,))

build/completion/completion_scripts.sh: $(COMPLETION_SCRIPTS)
	@mkdir -p build/completion
	echo "#!/bin/bash" > $@
	cat $^ | sed -e "s/'/'\"\\'\"'/g" >> $@

build/completion/completion.sh: src/completion/completion.sh build/completion/help/help.txt \
		build/completion/completion_scripts.sh
	@mkdir -p build/completion
	sed -e '/@@@HELP@@@/{r build/completion/help/help.txt' -e 'd}' $< | \
		sed -e '/@@@BASH COMPLETION@@@/{r build/completion/completion_scripts.sh' -e 'd}' > $@

completion: build/completion/completion.sh

#------------------------------------------------------------------------------
# COMMON utilities
#------------------------------------------------------------------------------
build/common/common.sh: src/common/sed.sh src/common/key_algo.sh src/common/ubuntu_version.sh src/common/openssh_version.sh src/common/pkcs11_library.sh src/common/openssl_command.sh src/common/signing_clock.sh src/common/sca_commit.sh \
		src/common/yubikey_policy.sh src/common/placeholder.sh src/common/entity.sh src/common/crt_validity.sh
	@mkdir -p build/common
	cat $^ > $@

common: build/common/common.sh

#------------------------------------------------------------------------------
# Main SCA script
#------------------------------------------------------------------------------
# the only ubuntu version supported for the sca usb stick image and its build
# host. substituted for @@@UBUNTU VERSION ID@@@ in the code, help and completion.
UBUNTU_VERSION_ID := 26.04-resolute

# the date of the source sca is built from, in seconds since the epoch: a
# correct clock cannot be earlier. substituted for @@@SOURCE EPOCH@@@ in the
# code only, never the help, so the generated docs do not change with it.
# 0 outside a git checkout, where the source date is unknown: asserting no
# floor is safer than asserting a wrong one. the build time would also be a
# true floor, but not a reproducible one, and two builds of one tree must give
# the same sca (tests/test_sca_commit.sh) because a cached sca image is keyed
# on its sha256.
SCA_SOURCE_EPOCH := $(shell git log -1 --format=%ct 2>/dev/null || echo 0)
# '-dirty' when the tree has uncommitted changes to tracked files, otherwise
# empty. computed once, so the commit and the version below always agree on
# it. nothing here writes to .git (GIT_OPTIONAL_LOCKS=0), so a read-only .git
# works; 'git describe --dirty' would refresh the index.
SCA_DIRTY := $(shell [ -z "$$(GIT_OPTIONAL_LOCKS=0 git status --porcelain --untracked-files=no 2>/dev/null)" ] || \
	echo -dirty)
# the commit sca is built from and its commit date, substituted for
# @@@SCA COMMIT@@@ and @@@SCA COMMIT DATE@@@. the commit date, not the time of
# the build, so building one commit twice gives the same sca (and the same
# sha256, which a cached sca image is keyed on). 'unknown' outside a git
# checkout.
SCA_COMMIT := $(shell commit=$$(git rev-parse --short=12 HEAD 2>/dev/null) && \
	echo $$commit$(SCA_DIRTY) || echo unknown)
SCA_COMMIT_DATE := $(shell git log -1 --format=%cI 2>/dev/null || echo unknown)
# the release sca is built from: 'git describe' of the nearest v* release tag,
# so exactly the tag (v0.2.0) for a build at it, which is what the release
# workflow does, and v0.2.0-10-g54f5df8 for a build past it, plus SCA_DIRTY.
# no file to bump by hand at release time. substituted for @@@SCA VERSION@@@
# in the code and in the help title (src/common/help/title.txt), which
# 'make docs' does not render, so the generated docs do not change with it.
# 'unknown' outside a git checkout, or with no v* tag in reach (a shallow
# clone).
SCA_VERSION := $(shell version=$$(git describe --tags --match 'v[0-9]*' 2>/dev/null) && \
	echo $$version$(SCA_DIRTY) || echo unknown)

COMMANDS := create display export import init request security_key appliance approve revoke scrub_log version config list test install completion common

sca: src/sca.sh src/run.sh build/help/help.txt $(COMMANDS)
	sed -e '/@@@HELP@@@/{r build/help/help.txt' -e 'd}' src/sca.sh | \
		sed -e 's/@@@SCA VERSION@@@/$(SCA_VERSION)/g' > build/sca.sh
	cat build/create/create.sh build/display/display.sh build/export/export.sh \
		build/import/import.sh build/init/init.sh build/request/request.sh \
		build/security_key/security_key.sh build/appliance/appliance.sh build/approve/approve.sh build/revoke/revoke.sh \
		build/scrub_log/scrub_log.sh build/version/version.sh build/config/config.sh \
		build/list/list.sh build/test/test.sh build/install/install.sh \
		build/completion/completion.sh build/common/common.sh src/run.sh | \
		sed -e 's/@@@UBUNTU VERSION ID@@@/$(UBUNTU_VERSION_ID)/g' \
			-e 's/@@@APPLIANCE PLATFORMS@@@/$(APPLIANCE_PLATFORMS)/g' \
			-e 's/@@@SOURCE EPOCH@@@/$(SCA_SOURCE_EPOCH)/g' \
			-e 's/@@@SCA COMMIT@@@/$(SCA_COMMIT)/g' \
			-e 's/@@@SCA COMMIT DATE@@@/$(SCA_COMMIT_DATE)/g' \
			-e 's/@@@SCA VERSION@@@/$(SCA_VERSION)/g' >> build/sca.sh
	chmod 755 build/sca.sh

#------------------------------------------------------------------------------
# Utility targets
#------------------------------------------------------------------------------
clean:
	rm -rf build/*

# Run the test suite (tests/test_*.sh). Each test file gets its own temporary
# HOME, so the real ~/.sca is never touched. Named 'check' because 'test'
# builds the 'sca test' subcommand.
check: sca
	./scripts/run-tests.sh

# Hardware tests, not part of 'check': every test in tests/hw/suite, run
# through the fixture broker from the pushed HEAD (so no 'sca' prerequisite).
# Skips when there is no broker. See CONTRIBUTING.md (YubiKey tests through
# the fixture broker).
check-hw:
	./tests/hw/run-all.sh

# Integration tests, not part of 'check': they need the network and, for
# 'integration', privileged docker and ~20 GB. See CONTRIBUTING.md (Tests).
# check-ubuntu-key: the live ubuntu SHA256SUMS is still signed by the pinned key.
check-ubuntu-key: sca
	UBUNTU_VERSION_ID=$(UBUNTU_VERSION_ID) bash tests/integration/ubuntu_signing_key.sh

# integration: build the sca usb stick image from a real ubuntu iso.
integration: sca
	UBUNTU_VERSION_ID=$(UBUNTU_VERSION_ID) ./tests/integration/run.sh

# check-gnupg: the software-key openpgp tests under GnuPG 2.2 and 2.4, one
# unprivileged docker container per image (it builds sca there, not here).
GNUPG_IMAGES ?= debian:bookworm debian:trixie
check-gnupg:
	GNUPG_IMAGES="$(GNUPG_IMAGES)" ./tests/integration/gnupg.sh

# check-pam: fido2_login enable/disable sudo against a real sudo and pam_u2f,
# one unprivileged docker container per image (it builds sca there, not here).
PAM_IMAGES ?= ubuntu:26.04 debian:trixie fedora:latest
check-pam:
	PAM_IMAGES="$(PAM_IMAGES)" ./tests/integration/pam.sh

# Live check, not part of 'check': fails when the pinned armbian image of the
# rock64 is gone from its github release, or its size or sha256 digest there
# no longer matches the pin. Needs network, wget and jq; no image download.
check-armbian-image: sca
	./tests/integration/armbian_rock64_image.sh

# Generate the command reference (docs/commands.md, docs/commands/*.md) from
# the help files. See scripts/build-docs.sh.
docs:
	UBUNTU_VERSION_ID=$(UBUNTU_VERSION_ID) APPLIANCE_PLATFORMS='$(APPLIANCE_PLATFORMS)' \
		./scripts/build-docs.sh

# Fail when docs/commands.md or docs/commands/ in the working tree differs from
# what 'make docs' generates: a page is missing or stale, or docs/commands/
# holds a file 'make docs' doesn't generate (scripts/build-docs.sh --check).
# It changes nothing and doesn't use git; the other pages under docs/ aren't
# checked. Also fail when README.md's Commands table or the top-level help
# (src/help/syntax.txt) is missing a command or lists one that doesn't exist.
# See scripts/check-readme-commands.sh. And fail when a doc runs
# 'sca create crt X' (or crt_pub_ssh, pub, pub_ssh) after 'sca approve X', or
# 'sca security_key upload X key' after 'sca create key X', or runs
# 'sca import' with an argument or 'sca export X' with X not crt_pub_ssh, csr
# or p12 (see scripts/check-docs-approve.sh).
docs-check:
	@./scripts/check-readme-commands.sh
	@./scripts/check-docs-approve.sh
	@UBUNTU_VERSION_ID=$(UBUNTU_VERSION_ID) APPLIANCE_PLATFORMS='$(APPLIANCE_PLATFORMS)' \
		./scripts/build-docs.sh --check

INSTALL_DIR ?= $(HOME)/bin
COMPLETION_DIR ?= $(HOME)/.local/share/bash-completion/completions

deploy: sca
	@mkdir -p $(INSTALL_DIR)
	cp build/sca.sh $(INSTALL_DIR)/sca
	chmod 755 $(INSTALL_DIR)/sca
	@echo "Deployed sca to $(INSTALL_DIR)/sca"
	@mkdir -p $(COMPLETION_DIR)
	$(INSTALL_DIR)/sca completion bash > $(COMPLETION_DIR)/sca
	@echo "Deployed completion to $(COMPLETION_DIR)/sca"
	@echo "To reload completion in current shell: . $(COMPLETION_DIR)/sca"
