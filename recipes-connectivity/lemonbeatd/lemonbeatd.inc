DEPENDS += "openssl dbus"
RDEPENDS:${PN} += "\
    list-lemonbeat-devices \
    openssl \
    openssl-bin \
    openssl-conf \
"

SRC_URI += "\
    file://keep.d/lemonbeatd \
    file://lemonbeatd.service \
"

inherit pkgconfig

CARGO_FEATURES = "release_max_level_debug"
CARGO_BUILD_FLAGS += "--features '${CARGO_FEATURES}'"
CARGO_LOCK_PATH = "${S}/Cargo.lock"

export CARGO_PROFILE_RELEASE_OPT_LEVEL = "z"
export CARGO_PROFILE_RELEASE_CODEGEN_UNITS = "1"

FILES:${PN} += "\
    ${base_libdir}/upgrade/keep.d \
    ${systemd_unitdir}/system/ \
"

do_install:append() {
    install -d ${D}${systemd_unitdir}/system
    install -m 0644 ${UNPACKDIR}/lemonbeatd.service ${D}${systemd_unitdir}/system/

    # Retain network settings and logs (warnings, errors) on update
    install -d ${D}${base_libdir}/upgrade/keep.d
    install -m 0644 ${UNPACKDIR}/keep.d/lemonbeatd ${D}${base_libdir}/upgrade/keep.d
}

inherit systemd
SYSTEMD_SERVICE:${PN} = "lemonbeatd.service"

RUSTFLAGS += "-latomic"
