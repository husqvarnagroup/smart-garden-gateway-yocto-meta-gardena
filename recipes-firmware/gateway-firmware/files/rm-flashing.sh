#!/bin/sh
# shellcheck shell=dash
#
# Check if RM has latest firmware and flash if needed.

set -eu -o pipefail

rm_firmware_version_file=/etc/rm-firmware-version
rm_firmware_version_file_tmp=/etc/rm-firmware-version.tmp
latest_rm_firmware_version_file=/etc/rm-firmware-version.latest

FIRMWARE_PATH="/usr/share/gardena/firmware/current/"
FIRMWARE_STACK_FILE="gateway.bin"
FIRMWARE_FILE="${FIRMWARE_PATH}${FIRMWARE_STACK_FILE}"
COMPATIBLE_FILE=/sys/firmware/devicetree/base/compatible
DEFAULT_RMADDR="8c05510006e2"

fw_getenv() {
    printf '%s\n' "$1" | sed -n "s/^$2=//p" | tail -n 1
}

fw_hasenv() {
    printf '%s\n' "$1" | grep -q "^$2="
}

check_env() {
    env_dump=$(fw_printenv)

    sgtin=$(fw_getenv "$env_dump" sgtin)
    if [ "${#sgtin}" -ne 24 ]; then
        echo "invalid SGTIN"
        exit 1
    fi

    if fw_hasenv "$env_dump" rmaddr; then
        rmaddr=$(fw_getenv "$env_dump" rmaddr | tr -d ':')
    else
        echo "No rmaddr found, using static value used in all MP devices"
        rmaddr="${DEFAULT_RMADDR}"
    fi
    if [ "${#rmaddr}" -ne 12 ]; then
        echo "invalid rmaddr"
        exit 1
    fi
}

flasher_options() {
    if [ ! -r "${COMPATIBLE_FILE}" ]; then
        echo "device tree compatible not found: ${COMPATIBLE_FILE}" >&2
        exit 1
    fi

    case "$(tr -d '\0' <"${COMPATIBLE_FILE}")" in
        *mt7628a*)
            echo "--soc mt7688 --swclk 36 --swdio 29"
            ;;
        *at91sam9*)
            echo "--soc at91sam9x5 --swclk PC12 --swdio PC11"
            ;;
        *)
            echo "unknown hardware: $(tr '\0' ' ' <"${COMPATIBLE_FILE}")" >&2
            exit 1
            ;;
    esac
}

flash_firmware() {
    flasher_args="$1"
    stderr_file=$(mktemp)
    trap 'rm -f "${stderr_file}"' EXIT
    # shellcheck disable=SC2086
    if stdout=$(sim3u-flasher -k ${flasher_args} "${FIRMWARE_FILE}" 2>"${stderr_file}"); then
        return 0
    fi
    [ "${ppp_stopped}" = "1" ] && systemctl start ppp
    echo "Stdout: ${stdout}"
    echo "Stderr: $(cat "${stderr_file}")"
    exit 1
}

flash_rm() {
    ppp_stopped=0
    check_env
    flasher_args=$(flasher_options)

    case "$(ps)" in
        *pppd*)
            systemctl stop ppp
            ppp_stopped=1
            ;;
    esac

    reset-rm
    flash_firmware "${flasher_args}"
    reset-rm

    if [ "${ppp_stopped}" = "1" ]; then
        systemctl start ppp
    fi
}

update_rm_firmware_version() {
    cp $latest_rm_firmware_version_file $rm_firmware_version_file_tmp
    sync
    mv $rm_firmware_version_file_tmp $rm_firmware_version_file
}

main() {
    if [ ! -e $rm_firmware_version_file ] || [ ! -e $latest_rm_firmware_version_file ] \
       || [ "$(cat $rm_firmware_version_file)" != "$(cat $latest_rm_firmware_version_file)" ]; then
        flash_rm
        update_rm_firmware_version
    fi
}

main
