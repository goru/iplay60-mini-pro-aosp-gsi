FROM ubuntu:24.04

ARG GOOGLE_BRANCH=android-16.0.0_r2
ARG TREBLE_BRANCH=android-16.0

RUN --mount=type=cache,target=/var/cache/apt,sharing=locked \
  --mount=type=cache,target=/var/lib/apt,sharing=locked \
  export DEBIAN_FRONTEND=noninteractive &&\
  dpkg --add-architecture i386 &&\
  apt update &&\
  apt install -y aapt android-sdk-libsparse-utils bc bison build-essential curl dos2unix flex\
    fontconfig g++-multilib gcc-multilib git gnupg gperf imagemagick jq lib32z1-dev libc6-dev-i386\
    libelf-dev libgl1-mesa-dev libncurses-dev libssl-dev libstdc++6 libx11-dev libxml2-utils \
    locales lunzip lzip lzop m4 make nano openjdk-17-jdk python-is-python3 python3-pip rsync vim\
    squashfs-tools sudo tree unzip wget x11proto-core-dev xattr xmlstarlet xsltproc zip zlib1g-dev &&\
  locale-gen en_US.UTF-8 &&\
  dpkg-reconfigure locales

# https://github.com/git-lfs/git-lfs/blob/main/INSTALLING.md
RUN --mount=type=cache,target=/var/cache/apt,sharing=locked \
  --mount=type=cache,target=/var/lib/apt,sharing=locked \
  curl -sfL https://packagecloud.io/install/repositories/github/git-lfs/script.deb.sh | bash && \
  apt install -y git-lfs

RUN curl -sfL https://storage.googleapis.com/git-repo-downloads/repo >/usr/local/bin/repo &&\
  chmod +x /usr/local/bin/repo

RUN mkdir /repo /patches &&\
  chown ubuntu:ubuntu /repo /patches

USER ubuntu
WORKDIR /repo

# https://github.com/TrebleDroid/treble_experimentations/blob/b366a5032782382ff15109b843ec0fd94cff8e97/build.sh#L13-L36
RUN git lfs install &&\
  git config --global user.email "you@example.com" &&\
  git config --global user.name "Your Name" &&\
  repo init -u "https://android.googlesource.com/platform/manifest" -b $GOOGLE_BRANCH --depth=1 --git-lfs &&\
  git clone https://github.com/TrebleDroid/treble_manifest .repo/local_manifests -b $TREBLE_BRANCH --depth=1

COPY --chown=ubuntu:ubuntu manifests/* /repo/.repo/local_manifests/

RUN repo sync -c -j $(expr $(nproc) / 2) --force-sync || repo sync -c -j $(expr $(nproc) / 2) --force-sync

RUN cd /patches &&\
  git clone https://github.com/ponces/treble_aosp.git -b $TREBLE_BRANCH --depth=1

RUN cd device/phh/treble &&\
  patch -p1 </patches/treble_aosp/patches/personal/device_phh_treble/0001-Import-vendor-gapps.patch &&\
  patch -p1 </patches/treble_aosp/patches/personal/device_phh_treble/0002-Rework-securize-tweak.patch
RUN cd build/make &&\
  patch -p1 </patches/treble_aosp/patches/personal/platform_build/0001-Remove-su-from-vanilla-builds.patch
RUN cd packages/apps/Launcher3 &&\
  patch -p1 </patches/treble_aosp/patches/personal/platform_packages_apps_Launcher3/0002-Disable-QSB-on-first-screen-by-default.patch

#RUN cd treble_app &&\
#  patch -p1 </patches/treble_aosp/patches/personal/treble_app/0001-misc-Remove-securize-preference.patch

# Exclude Pixel Launcher and Google wallpaper picker from GApps
# - NexusLauncherRelease overrides Launcher3
# - WallpaperPickerGoogleRelease needs a newer framework than this AOSP release
# - Drop GMS overlay entries pointing to them, otherwise Launcher3 does not hold
#   the recents role and crashes for lack of MANAGE_ACTIVITY_TASKS
RUN F=vendor/gapps/common/common-vendor.mk &&\
  O=vendor/gapps/common/rro_overlays/GmsConfigOverlay/res/values/config.xml &&\
  for P in NexusLauncherRelease WallpaperPickerGoogleRelease PixelThemesStub; do\
    sed -i "/^[[:space:]]*$P[[:space:]]*\\\\\\?\$/d" $F &&\
    ! grep -q "$P" $F || exit 1;\
  done &&\
  for C in config_recentsComponentName config_secondaryHomePackage config_wallpaperCropperPackage; do\
    sed -i "/<string name=\"$C\"/d" $O &&\
    ! grep -q "name=\"$C\"" $O || exit 1;\
  done

# Disable tablet mode of Launcher3 (treat any screen as phone)
RUN cd packages/apps/Launcher3 &&\
  F1=src/com/android/launcher3/util/window/WindowManagerProxy.java &&\
  F2=quickstep/src/com/android/launcher3/taskbar/navbutton/NearestTouchFrame.java &&\
  sed -i 's/MIN_TABLET_WIDTH = 600;/MIN_TABLET_WIDTH = Integer.MAX_VALUE;/' $F1 &&\
  sed -i 's/smallestScreenWidthDp < 600;/smallestScreenWidthDp < Integer.MAX_VALUE;/' $F2 &&\
  grep -q 'MIN_TABLET_WIDTH = Integer.MAX_VALUE;' $F1 &&\
  grep -q 'smallestScreenWidthDp < Integer.MAX_VALUE;' $F2

# Fix Launcher3 crash in hotseat education when the first screen does not exist
# (it is not created when QSB_ON_FIRST_SCREEN is false and no item is on it)
RUN cd packages/apps/Launcher3 &&\
  F=quickstep/src/com/android/launcher3/hybridhotseat/HotseatEduController.java &&\
  sed -i 's/canMigrateToFirstPage = cellLayout.makeSpaceForHotseatMigration(false);/canMigrateToFirstPage = cellLayout != null \&\& cellLayout.makeSpaceForHotseatMigration(false);/' $F &&\
  grep -q 'canMigrateToFirstPage = cellLayout != null && cellLayout.makeSpaceForHotseatMigration(false);' $F

# Build-time default settings (resource overlay, takes priority over other static overlays)
COPY --chown=ubuntu:ubuntu overlay /repo/vendor/local/overlay
RUN echo 'PRODUCT_PACKAGE_OVERLAYS := vendor/local/overlay $(PRODUCT_PACKAGE_OVERLAYS)' \
  >>device/phh/treble/base.mk

RUN cd device/phh/treble &&\
  bash generate.sh

RUN echo "#!/bin/bash" >build.sh;\
  echo "source build/envsetup.sh" >>build.sh;\
  echo "source build/core/build_id.mk" >>build.sh;\
  echo "#(cd treble_app; bash build.sh release; cp TrebleApp.apk ../vendor/hardware_overlay/TrebleApp/app.apk)" >>build.sh;\
  echo "lunch treble_arm64_bgN-bp2a-userdebug" >>build.sh;\
  echo "make RELAX_USES_LIBRARY_CHECK=true installclean" >>build.sh;\
  echo "make RELAX_USES_LIBRARY_CHECK=true -j \$(expr \$(nproc) / 2) systemimage" >>build.sh;\
  echo "cp \$OUT/system.img /out/" >>build.sh;\
  chmod +x build.sh

ENTRYPOINT ["./build.sh"]
