DESCRIPTION = "Wi-Fi debugging"
MAINTAINER = "Gardena GmbH"
LICENSE = "MIT"
LIC_FILES_CHKSUM = "file://${COMMON_LICENSE_DIR}/MIT;md5=0835ade698e0bcf8506ecda2f7b4f302"
PR = "r0"

inherit allarch systemd

SRC_URI = " \
    file://wifidbg.service \
    file://wifidbg.sh \
"

FILES:${PN} = " \
    ${bindir}/wifidbg \
    ${systemd_unitdir}/system/wifidbg.service \
"

do_install() {
    install -d ${D}${systemd_unitdir}/system
    install -m 0644 ${UNPACKDIR}/wifidbg.service ${D}${systemd_unitdir}/system

    install -d ${D}${bindir}
    install -m 0755 ${UNPACKDIR}/wifidbg.sh ${D}${bindir}/wifidbg
}

SYSTEMD_PACKAGES = "${PN}"
SYSTEMD_SERVICE:${PN} = " \
    wifidbg.service \
"
