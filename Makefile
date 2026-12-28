# Files uploaded through the web UI can lose their executable bits.
SHELL := /bin/bash
.DEFAULT_GOAL := all
.NOTPARALLEL:
.PHONY: all kernel dtb initramfs fetch check test run run-system rootfs netboot serve test-system test-net test-usb test-all verify

all kernel dtb initramfs: out/SHA256SUMS
	@cd out && sha256sum --quiet -c SHA256SUMS

fetch:
	python3 scripts/fetch.py cache

out/SHA256SUMS: scripts/build.sh scripts/fetch.py scripts/ramfs.py kernel/stmax_defconfig \
                board/station-max-rev5.dts initramfs/init initramfs/dhcp
	bash scripts/build.sh

check:
	@for f in scripts/*.sh; do bash -n "$$f" || exit; done
	@for f in initramfs/init initramfs/dhcp; do sh -n "$$f" || exit; done
	python3 -B -m unittest discover -s tests -v

test: check all
	python3 scripts/qemu.py ram

run: all
	python3 scripts/qemu.py interactive

# Never alter an existing filesystem to set a new password.
rootfs: all
	@if [[ -f out/rootfs.ext4 ]]; then \
	    if [[ "$(PASSWORD)" = 1 ]]; then echo "Move your existing out/rootfs.ext4 before building a password image."; exit 1; fi; \
	    echo "Keeping existing out/rootfs.ext4"; \
	else bash scripts/system.sh $(if $(filter 1,$(PASSWORD)),--password,); fi

netboot: rootfs
	bash scripts/netpack.sh

serve:
	@test -n "$(BIND)" || { echo "Use make serve BIND=<local-IPv4>"; exit 1; }
	python3 scripts/serve.py out/rootfs.tar.gz --bind "$(BIND)"

run-system: rootfs
	python3 scripts/qemu.py login

test-system: rootfs
	python3 scripts/qemu.py system

test-usb: rootfs
	python3 scripts/qemu.py usb

test-net: netboot
	python3 scripts/qemu.py net

test-all: test test-system test-usb test-net

verify: all
	@cd out && sha256sum -c SHA256SUMS
