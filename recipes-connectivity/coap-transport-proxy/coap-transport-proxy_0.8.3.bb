SUMMARY = "coap-transport-proxy"
HOMEPAGE = "https://github.com/husqvarnagroup/smart-garden-gateway-coap-transport-proxy"
LICENSE = "GPL-3.0-or-later"

inherit cargo cargo-update-recipe-crates
inherit pkgconfig
inherit systemd

SRCREV = "b543ca03fc958d2aa7db2c343fc831a0d310bc99"
SRC_URI = "gitsm://github.com/husqvarnagroup/smart-garden-gateway-coap-transport-proxy;protocol=https;branch=main"
S = "${WORKDIR}/git"
CARGO_SRC_DIR = ""

PR = "r1"

SRC_URI += " \
    git://github.com/husqvarnagroup/smart-garden-gateway-crates.git;protocol=https;nobranch=1;name=gardenalog;subpath=gardenalog;destsuffix=gardenalog \
    git://github.com/husqvarnagroup/rust-coap-client.git;protocol=https;nobranch=1;name=coap-client;destsuffix=coap-client \
    file://THIRDPARTY.toml \
    file://coap-transport-proxy.service \
"

DEPENDS += "openssl"
RCONFLICTS:${PN} += "python3-coap-transport-proxy"

SYSTEMD_PACKAGES = "${PN}"
SYSTEMD_SERVICE:${PN} = " \
    coap-transport-proxy.service \
"

LIC_FILES_CHKSUM += "file://../THIRDPARTY.toml;md5=7b3a5e03405b6c7039a7e9c2acae2b5f"

SRCREV_gardenalog = "15298a2b49cc1f905d064ea931255026984407c5"
SRCREV_coap-client = "eb8dc5bb6012cf91e38d87efe033267e01f9d47d"
SRCREV_FORMAT .= "_gardenalog_coap-client"
EXTRA_OECARGO_PATHS += "${WORKDIR}/gardenalog"
EXTRA_OECARGO_PATHS += "${WORKDIR}/coap-client"

do_install:append() {
    install -d ${D}${systemd_unitdir}/system
    install -m 0644 ${WORKDIR}/coap-transport-proxy.service ${D}${systemd_unitdir}/system
}

require coap-transport-proxy-crates.inc
