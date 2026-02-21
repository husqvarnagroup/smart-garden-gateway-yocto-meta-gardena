SUMMARY = "SiM3U GPIO SWD flash programmer"
DESCRIPTION = "SiM3U flash programmer — bit-bangs SWD over /dev/mem mmap GPIO \
               to erase, program and verify firmware on SiLabs SiM3U Cortex-M targets."
HOMEPAGE = "https://github.com/husqvarnagroup/sim3u-flasher"
LICENSE = "GPL-2.0-or-later"
LIC_FILES_CHKSUM = "file://LICENSE;md5=3d26203303a722dedc6bf909d95ba815"

PR = "r0"

SRC_URI = "git://github.com/husqvarnagroup/sim3u-flasher.git;protocol=https;branch=main"
SRCREV = "7251ffc643f7fab8af7f9b658af15efc99a7e7ac"

S = "${WORKDIR}/git"

# The sim3u-flasher Makefile sets its own CC, which overrides the CC Yocto passes in
# Yocto's CC carries the --sysroot flag, so the cross compiler could not find the target headers.
EXTRA_OEMAKE = "'CC=${CC}'"

do_install() {
    install -d ${D}${bindir}
    install -m 0755 ${B}/sim3u-flasher ${D}${bindir}/sim3u-flasher
}
