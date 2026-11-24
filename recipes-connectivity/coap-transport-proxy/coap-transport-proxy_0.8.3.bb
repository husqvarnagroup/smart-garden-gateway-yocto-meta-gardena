SUMMARY = "coap-transport-proxy"
HOMEPAGE = "https://github.com/husqvarnagroup/smart-garden-gateway-coap-transport-proxy"
LICENSE = "GPL-3.0-or-later"

PR = "r1"

LIC_FILES_CHKSUM += "file://../THIRDPARTY.toml;md5=7b3a5e03405b6c7039a7e9c2acae2b5f"

DEPENDS += "openssl"

SRC_URI = "\
    git://github.com/husqvarnagroup/smart-garden-gateway-coap-transport-proxy;protocol=https;branch=main \
    git://github.com/husqvarnagroup/smart-garden-gateway-crates.git;protocol=https;nobranch=1;name=gardenalog;subpath=gardenalog;destsuffix=gardenalog \
    git://github.com/husqvarnagroup/rust-coap-client.git;protocol=https;nobranch=1;name=coap-client;destsuffix=coap-client \
    file://THIRDPARTY.toml \
    file://coap-transport-proxy.service \
"

SRCREV = "b543ca03fc958d2aa7db2c343fc831a0d310bc99"
SRCREV_gardenalog = "15298a2b49cc1f905d064ea931255026984407c5"
SRCREV_coap-client = "eb8dc5bb6012cf91e38d87efe033267e01f9d47d"
SRCREV_FORMAT .= "_gardenalog_coap-client"
EXTRA_OECARGO_PATHS += "${WORKDIR}/gardenalog"
EXTRA_OECARGO_PATHS += "${WORKDIR}/coap-client"

S = "${WORKDIR}/git"
CARGO_SRC_DIR = ""

SYSTEMD_PACKAGES = "${PN}"
SYSTEMD_SERVICE:${PN} = "\
    coap-transport-proxy.service \
"

RCONFLICTS:${PN} += "python3-coap-transport-proxy"

do_install:append() {
    install -d ${D}${systemd_unitdir}/system
    install -m 0644 ${WORKDIR}/coap-transport-proxy.service ${D}${systemd_unitdir}/system
}

inherit cargo cargo-update-recipe-crates
inherit pkgconfig
inherit systemd

require coap-transport-proxy-crates.inc
