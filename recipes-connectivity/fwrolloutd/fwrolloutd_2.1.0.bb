SUMMARY = "fwrolloutd"
DESCRIPTION = "Firmware rollout service running on a GARDENA smart Gateway"
HOMEPAGE = "https://github.com/husqvarnagroup/smart-garden-gateway-fwrolloutd"
LICENSE = "GPL-3.0-or-later"
LIC_FILES_CHKSUM = "\
    file://LICENSE;md5=75d892af193fd5a298f724c4377d8f62 \
    file://../THIRDPARTY.toml;md5=2bb77560e3698ee50662acc7ba4bab20 \
"

PR = "r4"

DEPENDS += "openssl"

SRC_URI = "\
    git://github.com/husqvarnagroup/smart-garden-gateway-fwrolloutd;protocol=https;branch=main \
    git://github.com/husqvarnagroup/smart-garden-gateway-crates.git;protocol=https;nobranch=1;name=gardenalog;subpath=gardenalog;destsuffix=gardenalog \
    git://github.com/husqvarnagroup/smart-garden-gateway-crates.git;protocol=https;nobranch=1;name=lwm2m;subpath=lwm2m;destsuffix=lwm2m \
    git://github.com/husqvarnagroup/smart-garden-gateway-crates.git;protocol=https;nobranch=1;name=lwm2m-types;subpath=lwm2m-types;destsuffix=lwm2m-types \
    git://github.com/husqvarnagroup/smart-garden-gateway-crates.git;protocol=https;nobranch=1;name=lwm2m-objgen;subpath=lwm2m-objgen;destsuffix=lwm2m-objgen \
    git://github.com/husqvarnagroup/smart-garden-gateway-crates.git;protocol=https;nobranch=1;name=sg-ipc;subpath=sg-ipc;destsuffix=sg-ipc \
    git://github.com/husqvarnagroup/smart-garden-gateway-crates.git;protocol=https;nobranch=1;name=tokioutil;subpath=tokioutil;destsuffix=tokioutil \
"

# Third-party repos which are not crates. They use `subdir=` instead of `destsuffix=`, as otherwise `cargo_common.bbclass` adds Cargo patch entries for them, causing the build to fail.
# Note that `archiver.bbclass` used for release builds requires `name=`.
SRC_URI += "\
    git://github.com/husqvarnagroup/smart-garden-ipso-registry.git;protocol=https;nobranch=1;name=bnw-ipso-registry;subdir=third_party/bnw-ipso-registry \
    git://github.com/OpenMobileAlliance/lwm2m-registry.git;protocol=https;nobranch=1;name=lwm2m-registry;subdir=third_party/lwm2m-registry \
"

SRC_URI += "\
    file://fwrolloutd.service \
    file://THIRDPARTY.toml \
"

SRCREV_FORMAT = "fwrolloutd"

SRCREV = "2479734d1ab59a4a507fd81099c7394f2a59cec5"
SRCREV_gardenalog = "15298a2b49cc1f905d064ea931255026984407c5"
SRCREV_lwm2m = "15298a2b49cc1f905d064ea931255026984407c5"
SRCREV_lwm2m-types = "15298a2b49cc1f905d064ea931255026984407c5"
SRCREV_lwm2m-objgen = "15298a2b49cc1f905d064ea931255026984407c5"
SRCREV_sg-ipc = "15298a2b49cc1f905d064ea931255026984407c5"
SRCREV_tokioutil = "15298a2b49cc1f905d064ea931255026984407c5"
SRCREV_bnw-ipso-registry = "d44b3dc672e2374dc9a22705f23abde840c576e7"
SRCREV_lwm2m-registry = "7572ada63973156e21ce3634e274161b7d7b8e31"

S = "${WORKDIR}/git"

inherit cargo cargo-update-recipe-crates pkgconfig systemd

export CARGO_PROFILE_RELEASE_OPT_LEVEL="z"
export CARGO_PROFILE_RELEASE_CODEGEN_UNITS="1"

RUSTFLAGS += "-latomic"

do_install:append() {
    install -d ${D}${systemd_unitdir}/system
    install -m 0644 ${WORKDIR}/fwrolloutd.service ${D}${systemd_unitdir}/system/

    install -d ${D}${sysconfdir}
    install -m 0644 ${S}/config.yml ${D}${sysconfdir}/fwrolloutd.yml

    # Ensure required IPSO directories exist
    install -d ${D}${localstatedir}/lib/ipso_definitions/base
    install -d ${D}${localstatedir}/lib/ipso_definitions/fwrolloutd
}

FILES:${PN} += "\
    ${systemd_unitdir}/system/ \
"

SYSTEMD_SERVICE:${PN} = "fwrolloutd.service"

RDEPENDS:${PN} += "\
    ipso-registry \
    openssl \
    openssl-bin \
    openssl-conf \
"

require fwrolloutd-crates.inc
