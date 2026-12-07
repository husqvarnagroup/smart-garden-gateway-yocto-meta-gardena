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
FIRMWARE_STACK_ADDRESS="0x0"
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

flash_firmware() {
    stderr_file=$(mktemp)
    trap 'rm -f "${stderr_file}"' EXIT
    if stdout=$(openocd -f board/gardena_radio.cfg \
        -c "program ${FIRMWARE_FILE} verify exit ${FIRMWARE_STACK_ADDRESS}" 2>"${stderr_file}"); then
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

    case "$(ps)" in
        *pppd*)
            systemctl stop ppp
            ppp_stopped=1
            ;;
    esac

    reset-rm
    flash_firmware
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
