#!/bin/bash
#
# Copyright (C) 2016 The CyanogenMod Project
# Copyright (C) 2017-2020 The LineageOS Project
#
# SPDX-License-Identifier: Apache-2.0
#

set -e

# Load extract_utils and do some sanity checks
MY_DIR="${BASH_SOURCE%/*}"
if [[ ! -d "${MY_DIR}" ]]; then MY_DIR="${PWD}"; fi

ANDROID_ROOT="${MY_DIR}/../../.."

HELPER="${ANDROID_ROOT}/tools/extract-utils/extract_utils.sh"
if [ ! -f "${HELPER}" ]; then
    echo "Unable to find helper script at ${HELPER}"
    exit 1
fi
source "${HELPER}"

# Default to sanitizing the vendor folder before extraction
CLEAN_VENDOR=true

ONLY_COMMON=
ONLY_TARGET=
KANG=
SECTION=

while [ "${#}" -gt 0 ]; do
    case "${1}" in
        --only-common )
                ONLY_COMMON=true
                ;;
        --only-target )
                ONLY_TARGET=true
                ;;
        -n | --no-cleanup )
                CLEAN_VENDOR=false
                ;;
        -k | --kang )
                KANG="--kang"
                ;;
        -s | --section )
                SECTION="${2}"; shift
                CLEAN_VENDOR=false
                ;;
        * )
                SRC="${1}"
                ;;
    esac
    shift
done

if [ -z "${SRC}" ]; then
    SRC="adb"
fi

function blob_fixup() {
    case "${1}" in
       vendor/lib*/hw/audio.primary.hi6250.so|vendor/lib*/hw/audio.primary_hisi.hi6250.so)
            # libsmartpakit dev_open() destroys its global mutex when the
            # internal init fails, and the following dev_close() then locks
            # that destroyed mutex and aborts under FORTIFY. Guard the call
            # on the device handle instead of the dlsym'd pointer, which
            # stays non-NULL after a failed open.
            if [ "$(dd if="${2}" bs=1 skip=$((0x3ff54)) count=8 status=none | od -An -tx1 | tr -d ' \n')" = "680000b4600e40f9" ]; then
                printf '\x60\x0e\x40\xf9\x40\x00\x00\xb4' | dd of="${2}" bs=1 seek=$((0x3ff54)) conv=notrunc status=none
            else
                echo "audio.primary: unexpected blob, smartpakit close patch skipped" >&2
            fi
	    "${PATCHELF}" --add-needed "libprocessgroup.so" "${2}"
	    ;;
	vendor/lib*/hw/gralloc.hi6250.so)
	    "${PATCHELF}" --add-needed "libhidlbase.so" "${2}"
	    ;;
	vendor/lib*/libxcollie.so)
	    "${PATCHELF}" --add-needed "libunwindstack_v28.so" "${2}"
	    ;;
        vendor/lib*/libimonitor.so)
            "${PATCHELF}" --add-needed "libshim_log.so" "${2}"
            ;;
        vendor/lib*/hw/hwcomposer.hi6250.so)
            "${PATCHELF}" --replace-needed "libui.so" "libui-v28.so" "${2}"
            ;;
        vendor/lib64/libbt-vendor-bcm.so)
            "${PATCHELF}" --set-soname "libbt-vendor-bcm.so" "${2}"
            ;;
        vendor/lib*/libwvhidl.so)
            "${PATCHELF}" --replace-needed "libprotobuf-cpp-lite.so" "libprotobuf-cpp-lite-v29.so" "${2}"
            ;;
        vendor/etc/init/android.hardware.drm@1.1-service.widevine.rc)
            # Both stock layouts install into /vendor. Declare the inherited factories too.
            sed -Ei '
                /setenv LD_LIBRARY_PATH \/(vendor\/)?preavs\/lib(:\/vendor\/wv_lib)?[[:space:]]*$/d
                s# /(vendor/)?preavs/bin/hw/# /vendor/bin/hw/#
                /^[[:space:]]*interface android\.hardware\.drm@1\.0::I(Crypto|Drm)Factory widevine[[:space:]]*$/d
                /^[[:space:]]*interface android\.hardware\.drm@1\.1::I(Crypto|Drm)Factory widevine[[:space:]]*$/ {
                    h
                    s/@1\.1::/@1.0::/
                    G
                }
            ' "${2}"
            ;;
        vendor/etc/init/vendor.huawei.hardware.fm@1.0-service.rc)
            # IFmControl is prebuilt-only. Keep the explicit property-based start.
            sed -i '/^[[:space:]]*interface vendor\.huawei\.hardware\.fm@1\.0::IFmControl default[[:space:]]*$/d' "${2}"
            ;;
        vendor/etc/init/android.hardware.secure_element@1.0-service.rc)
            sed -i 's/android.hardware.secure_element@1.0-service/android.hardware.secure_element@1.0-service.hisi/g' "${2}"
            ;;
        vendor/bin/hostapd_hisi)
            "${PATCHELF}" --add-needed "libshim_binder.so" "${2}"
            ;;
        vendor/bin/hw/vendor.huawei.hardware.wifi@1.1-service)
            # close(dirfd(dir)) aborts under fdsan; close the DIR fd through
            # android_fdsan_get_owner_tag/close_with_tag instead.
            if [ "$(md5sum "${2}" | cut -d' ' -f1)" = "00b663367e9be09d2a08391b4ba75aa9" ]; then
                printf '\x96\xe6\x00\x94' | dd of="${2}" bs=1 seek=$((0x14b2c)) conv=notrunc status=none
                printf '\xb9\x02\xff\x97\x58\x02\xff\x17\x1f\x20\x03\xd5' | dd of="${2}" bs=1 seek=$((0x4e584)) conv=notrunc status=none
                printf '\xe1\x03\x00\xaa\xe0\x03\x14\x2a\xb2\x01\x00\x94\x0f\x17\x00\x14' | dd of="${2}" bs=1 seek=$((0xeee8)) conv=notrunc status=none
                printf 'android_fdsan_get_owner_tag\000' | dd of="${2}" bs=1 seek=$((0x222e)) conv=notrunc status=none
                printf 'android_fdsan_close_with_tag\000' | dd of="${2}" bs=1 seek=$((0x6c81)) conv=notrunc status=none
            else
                echo "wifi@1.1-service: unexpected blob, fdsan patch skipped" >&2
            fi
            ;;
        vendor/etc/camera/*|odm/etc/camera/*)
            sed -i 's/gb2312/iso-8859-1/g' "${2}"
            sed -i 's/GB2312/iso-8859-1/g' "${2}"
            sed -i 's/xmlversion/xml version/g' "${2}"
            ;;
        # Replace fmservice name by OSS fmservice name 
        lib*/libfm_jni.so)
            sed -i 's|com/huawei/android/hardware/fmradio/FmReceiverJNI|hisi/fmradio/FmReceiverJNI\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00|g' "${2}"
            ;;
    esac
}

if [ -z "${ONLY_TARGET}" ]; then
    # Initialize the helper for common device
    setup_vendor "${DEVICE_COMMON}" "${VENDOR}" "${ANDROID_ROOT}" true "${CLEAN_VENDOR}"

    extract "${MY_DIR}/proprietary-files.txt" "${SRC}" "${KANG}" --section "${SECTION}"
fi

if [ -z "${ONLY_COMMON}" ] && [ -s "${MY_DIR}/../${DEVICE}/proprietary-files.txt" ]; then
    # Reinitialize the helper for device
    source "${MY_DIR}/../${DEVICE}/extract-files.sh"
    setup_vendor "${DEVICE}" "${VENDOR}" "${ANDROID_ROOT}" false "${CLEAN_VENDOR}"

    extract "${MY_DIR}/../${DEVICE}/proprietary-files.txt" "${SRC}" "${KANG}" --section "${SECTION}"
fi

"${MY_DIR}/setup-makefiles.sh"
