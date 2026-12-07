# iplay60-mini-pro-aosp-gsi

Docker build for a generic arm64 AOSP 16 GSI with customizations.
Tested on Alldocube iPlay60 mini Pro.

Based on:

- [TrebleDroid/treble_experimentations](https://github.com/TrebleDroid/treble_experimentations)
- [ponces/treble_aosp](https://github.com/ponces/treble_aosp)

## Customization

- `overlay/`: Build-time default settings (resource overlay). Add or change values here.
  - `frameworks/base/core/res/res/values/config.xml`: system config (dark theme by default)
  - `frameworks/base/packages/SettingsProvider/res/values/defaults.xml`: initial settings (auto brightness, Bluetooth off, haptics off, touch/lock/charging/dial pad sounds off, etc.)
  - Initial settings are applied only when the settings database is created (first boot / after wiping userdata).
- `Dockerfile`: Disables tablet mode of Launcher3 by rewriting `MIN_TABLET_WIDTH` (not configurable by settings or overlays).
- `Dockerfile`: Fixes a Launcher3 crash in hotseat education when the first screen does not exist (happens with QSB disabled on the first screen).
- `Dockerfile`: Excludes Pixel Launcher (overrides Launcher3) and Google wallpaper picker (needs a newer framework) from GApps, along with the GMS overlay entries pointing to them.
- `manifests/ponces-treble_aosp-gapps.xml`: GApps is pinned to a specific commit. Update `revision` to upgrade (see [Notes](#notes)).

## Build

```
docker build -t aosp .
docker run --rm -it -v $(pwd)/out:/out aosp:latest
```

## Flash (iPlay60 mini Pro)

- [Alldocube iPlay60 mini Pro](https://github.com/TrebleDroid/treble_experimentations/wiki/Alldocube-iPlay60-mini-Pro)
- [iPlay 60 mini Pro-T812 Software Download](https://www.alldocube.com/en/software/14937/) (official stock firmware)
- [How to Install Custom/GSI ROMs on iPlay 50 Mini/Pro/Max](https://droidwin.com/how-to-install-custom-gsi-roms-on-iplay-50-mini-pro-max/) (iPlay 50 series)
- [How to Unlock Bootloader on iPlay 50 Mini/Pro/Max](https://droidwin.com/how-to-unlock-bootloader-on-iplay-50-mini-pro-max/) (iPlay 50 series)

```
# Prerequisites: enable Developer options, turn on "OEM unlocking" and "USB debugging",
# and set screen lock to "None". Unlocking the bootloader wipes all data.

adb reboot bootloader

fastboot devices

# Confirm on the tablet each time (Volume keys to select, Power key to confirm)
fastboot flashing unlock
fastboot flashing unlock_critical

# flash vbmeta.img of stock firmware (official download page linked above)
# Use vbmeta.img from the same firmware version as installed on the device.
# ex. iPlay60miniPro(T812)_EN_20241205.rar:
#   sha1sum vbmeta.img
#   f3b8cc1d0ece365425de0e4501559c82f9412143 vbmeta.img

fastboot --disable-verification flash vbmeta vbmeta.img
# If the above fails, try:
# fastboot --disable-verity --disable-verification flash vbmeta vbmeta.img

fastboot reboot fastboot

fastboot getvar current-slot   # should be "a" (product_a below assumes slot a)
fastboot delete-logical-partition product_a   # can be skipped if it fails
fastboot flash system out/system.img
fastboot erase userdata
fastboot erase metadata

fastboot reboot

# If it bootloops, boot to recovery with hardware keys and do a factory reset.
```

### Upgrade

```
adb reboot fastboot
fastboot flash system out/system.img
fastboot reboot
# Wipe userdata/metadata when switching between vanilla and GApps builds.
```

## Notes

### Updating GApps

The upstream GApps repository rewrites its history, so the pinned commit may disappear (`repo sync` fails). To update:

```
# 1. Get the latest commit and set it to `revision` in manifests/ponces-treble_aosp-gapps.xml
git ls-remote https://ponces26.visualstudio.com/DefaultCollection/vendor_gapps/_git/vendor_gapps refs/heads/android-16.0

# 2. Check the contents of the new commit
git clone --filter=blob:none --no-checkout --depth=1 -b android-16.0 \
  https://ponces26.visualstudio.com/DefaultCollection/vendor_gapps/_git/vendor_gapps /tmp/vendor_gapps
cd /tmp/vendor_gapps
git checkout HEAD -- common/common-vendor.mk common/gapps.mk common/overlay common/rro_overlays
git ls-tree -r --name-only HEAD | grep 'Android.bp$' | xargs git checkout HEAD --
grep -rn "overrides:" --include=Android.bp common
```

Check the following:

- `common/common-vendor.mk`: Added or removed apps in `PRODUCT_PACKAGES`. The apps excluded in `Dockerfile` must still be listed one per line so that the `sed` can remove them.
- `common/proprietary/**/Android.bp`: `overrides:` of each app. Any app overriding AOSP apps (especially `Launcher3` / `Launcher3QuickStep`) replaces them.
- `common/overlay/`, `common/rro_overlays/`: No resource overrides the values in `overlay/` of this repository (GApps overlays take precedence), and no resource points to an excluded app (e.g. `config_recentsComponentName`).
- Apps built for a newer Android release than the AOSP base may crash (e.g. `NoSuchMethodError` in logcat).

## License

This repository (Dockerfile, manifests and overlay) is licensed under the [MIT License](LICENSE).

Upstream sources fetched during the build (AOSP, TrebleDroid, ponces/treble_aosp, vendor_gapps, etc.) are not included in this repository and remain under their own licenses.
