# SPDX-License-Identifier: GPL-2.0-only
#
# Copyright (C) 2023 Luca Barbato and Donald Hoskins
#
# GWRT overlay for feeds/packages/lang/rust/Makefile.
#
# Upstream builds rustc 1.96.1 from source with --set=llvm.download-ci-llvm=true,
# which fetches the prebuilt LLVM for the rustc commit from
# ci-artifacts.rust-lang.org. That artifact has been removed for 1.96.1
# (HTTP 404), so every build of a Rust package (airoha-ponctl on AN7581) dies in
# "rust [host]". Building LLVM from source inside rustc is an extra hour-plus on
# a 4-core runner.
#
# Instead install the official prebuilt Rust distribution into
# $(STAGING_DIR)/host: rustc/cargo/rust-std for the host plus rust-std for the
# target triple. This yields the same rustc 1.96.1 (31fca3adb) sysroot the
# source build produces, in seconds and without touching LLVM.
#
# Only aarch64-unknown-linux-musl (32/64-bit AArch64 targets such as
# AN7581/MT7981) ships a target std here; other triples fail with a clear
# message if a package ever forces rust/host on them.

include $(TOPDIR)/rules.mk

PKG_NAME:=rust
PKG_VERSION:=1.96.1
PKG_RELEASE:=2

PKG_SOURCE:=rust-$(PKG_VERSION)-x86_64-unknown-linux-gnu.tar.xz
PKG_SOURCE_URL:=https://static.rust-lang.org/dist/
PKG_HASH:=d29ccb1559a177c4e72291f6e5f629de7fe8885e7521ca47802627544b121e95

RUST_DIST_URL:=https://static.rust-lang.org/dist
RUST_STD_HASH_aarch64-unknown-linux-musl:=47de864655e5c7b0843787828b52d24fa0aedf253cfa7ce9b02e7c812b53bf83
# Expanded lazily: RUSTC_TARGET_ARCH comes from rust-values.mk below.
RUST_STD_TARBALL=rust-std-$(PKG_VERSION)-$(RUSTC_TARGET_ARCH).tar.xz
RUST_HOST_TARBALL:=rust-$(PKG_VERSION)-x86_64-unknown-linux-gnu

HOST_BUILD_DIR:=$(BUILD_DIR)/host/rust-$(PKG_VERSION)-dist

PKG_MAINTAINER:=Luca Barbato <lu_zero@luminem.org>
PKG_LICENSE:=Apache-2.0 MIT
PKG_LICENSE_FILES:=LICENSE-APACHE LICENSE-MIT
PKG_CPE_ID:=cpe:/a:rust-lang:rust

PKG_HOST_ONLY:=1
PKG_BUILD_FLAGS:=no-mips16

include $(INCLUDE_DIR)/host-build.mk
include $(INCLUDE_DIR)/package.mk
include ./rust-values.mk

define Package/rust
  SECTION:=lang
  CATEGORY:=Languages
  SUBMENU:=Rust
  TITLE:=Rust Programming Language Compiler
  URL:=https://www.rust-lang.org/
  DEPENDS:=$(RUST_ARCH_DEPENDS)
endef

define Package/rust/description
  Rust is a multi-paradigm, general-purpose programming language designed for performance
  and safety, especially safe concurrency. Rust is syntactically similar to C++, but can
  guarantee memory safety by using a borrow checker to validate references.
endef

define Package/rust/config
  source "$(SOURCE)/Config.in"
endef

# Rust-lang has an uninstall script
RUST_UNINSTALL:=$(STAGING_DIR)/host/lib/rustlib/uninstall.sh

define Host/Uninstall
	# Call the Uninstall script
	[ -f $(RUST_UNINSTALL) ] && \
		$(BASH) $(RUST_UNINSTALL) || echo No Uninstall
endef

define Host/Prepare
	tar -C $(HOST_BUILD_DIR) -xf $(DL_DIR)/$(PKG_SOURCE)
	@[ -n "$(RUST_STD_HASH_$(RUSTC_TARGET_ARCH))" ] || { \
		echo "GWRT rust overlay: no prebuilt rust-std for $(RUSTC_TARGET_ARCH)" >&2; \
		exit 1; \
	}
	@if [ ! -f $(DL_DIR)/$(RUST_STD_TARBALL) ]; then \
		echo "Downloading $(RUST_DIST_URL)/$(RUST_STD_TARBALL)"; \
		curl -fL --retry 5 -o $(DL_DIR)/$(RUST_STD_TARBALL).part $(RUST_DIST_URL)/$(RUST_STD_TARBALL) || \
			{ rm -f $(DL_DIR)/$(RUST_STD_TARBALL).part; exit 1; }; \
		mv $(DL_DIR)/$(RUST_STD_TARBALL).part $(DL_DIR)/$(RUST_STD_TARBALL); \
	fi
	echo "$(RUST_STD_HASH_$(RUSTC_TARGET_ARCH))  $(DL_DIR)/$(RUST_STD_TARBALL)" | sha256sum -c -
	tar -C $(HOST_BUILD_DIR) -xf $(DL_DIR)/$(RUST_STD_TARBALL)
endef

define Host/Compile
endef

define Host/Install
	bash $(HOST_BUILD_DIR)/$(RUST_HOST_TARBALL)/install.sh \
		--prefix=$(STAGING_DIR)/host \
		--disable-ldconfig \
		--components=rustc,cargo,rust-std-x86_64-unknown-linux-gnu
	bash $(HOST_BUILD_DIR)/rust-std-$(PKG_VERSION)-$(RUSTC_TARGET_ARCH)/install.sh \
		--prefix=$(STAGING_DIR)/host \
		--disable-ldconfig
endef

$(eval $(call HostBuild))
$(eval $(call BuildPackage,rust))
