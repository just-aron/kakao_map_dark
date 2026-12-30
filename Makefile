CC := xcrun -sdk iphoneos clang
ARCH := arm64
MIN_IOS := 15.0
VERSION ?= 19.1.0
PACKAGE_ID := com.kang.kakaomaptweaks
BUILD_DIR := build
SRC_DIR := src
PREBUILT_DIR := prebuilt

SETTINGS_DYLIB_NAME := KakaoMapTweakSettings.dylib
SETTINGS_PLIST_NAME := KakaoMapTweakSettings.plist
SETTINGS_DYLIB := $(BUILD_DIR)/$(SETTINGS_DYLIB_NAME)

DARK_DYLIB_NAME := KakaoMapDarkV19.dylib
DARK_PLIST_NAME := KakaoMapDarkV19.plist
DARK_DYLIB_SRC := $(PREBUILT_DIR)/$(DARK_DYLIB_NAME)
DARK_PLIST_SRC := $(PREBUILT_DIR)/$(DARK_PLIST_NAME)
DARK_DYLIB_OUT := $(BUILD_DIR)/$(DARK_DYLIB_NAME)

DEB_ROOTLESS := $(BUILD_DIR)/KakaoMapTweaks_$(VERSION)_iphoneos-arm64.deb
DEB_ROOTFUL := $(BUILD_DIR)/KakaoMapTweaks_$(VERSION)_iphoneos-arm.deb

SOURCES := $(SRC_DIR)/KakaoMapTweakSettings.m

COMMON_FLAGS := -arch $(ARCH) -mios-version-min=$(MIN_IOS) -fobjc-arc -O2 -Wall -Wextra -Wno-unused-parameter -shared
FRAMEWORKS := -framework UIKit -framework Foundation -framework CoreGraphics

.PHONY: all dylib deb package clean

all: dylib deb

package: all

dylib: $(SETTINGS_DYLIB) $(DARK_DYLIB_OUT)

deb: $(DEB_ROOTLESS) $(DEB_ROOTFUL)

$(BUILD_DIR):
	mkdir -p $(BUILD_DIR)

$(SETTINGS_DYLIB): $(SOURCES) | $(BUILD_DIR)
	$(CC) $(COMMON_FLAGS) -install_name @rpath/$(SETTINGS_DYLIB_NAME) \
		$(FRAMEWORKS) \
		-o $@ $(SOURCES)
	codesign --force --sign - $@

$(DARK_DYLIB_OUT): $(DARK_DYLIB_SRC) | $(BUILD_DIR)
	cp $(DARK_DYLIB_SRC) $@

$(DEB_ROOTLESS): $(SETTINGS_DYLIB) $(SETTINGS_PLIST_NAME) $(DARK_DYLIB_SRC) $(DARK_PLIST_SRC)
	rm -rf $(BUILD_DIR)/pkg-rootless
	mkdir -p $(BUILD_DIR)/pkg-rootless/DEBIAN
	mkdir -p $(BUILD_DIR)/pkg-rootless/var/jb/Library/MobileSubstrate/DynamicLibraries
	cp $(SETTINGS_DYLIB) $(BUILD_DIR)/pkg-rootless/var/jb/Library/MobileSubstrate/DynamicLibraries/$(SETTINGS_DYLIB_NAME)
	cp $(SETTINGS_PLIST_NAME) $(BUILD_DIR)/pkg-rootless/var/jb/Library/MobileSubstrate/DynamicLibraries/$(SETTINGS_PLIST_NAME)
	cp $(DARK_DYLIB_SRC) $(BUILD_DIR)/pkg-rootless/var/jb/Library/MobileSubstrate/DynamicLibraries/$(DARK_DYLIB_NAME)
	cp $(DARK_PLIST_SRC) $(BUILD_DIR)/pkg-rootless/var/jb/Library/MobileSubstrate/DynamicLibraries/$(DARK_PLIST_NAME)
	chmod 0755 $(BUILD_DIR)/pkg-rootless/DEBIAN
	chmod 0755 $(BUILD_DIR)/pkg-rootless/var/jb/Library/MobileSubstrate/DynamicLibraries/$(SETTINGS_DYLIB_NAME)
	chmod 0644 $(BUILD_DIR)/pkg-rootless/var/jb/Library/MobileSubstrate/DynamicLibraries/$(SETTINGS_PLIST_NAME)
	chmod 0755 $(BUILD_DIR)/pkg-rootless/var/jb/Library/MobileSubstrate/DynamicLibraries/$(DARK_DYLIB_NAME)
	chmod 0644 $(BUILD_DIR)/pkg-rootless/var/jb/Library/MobileSubstrate/DynamicLibraries/$(DARK_PLIST_NAME)
	printf 'Package: $(PACKAGE_ID)\nName: KakaoMapTweaks\nVersion: $(VERSION)\nArchitecture: iphoneos-arm64\nDescription: KakaoMap dark mode (V19) with Home tab long-press tweak settings.\nMaintainer: kang\nAuthor: kang\nSection: Tweaks\nDepends: mobilesubstrate | ellekit\nConflicts: com.kang.kakaomapdarkv19\nReplaces: com.kang.kakaomapdarkv19\n\n' > $(BUILD_DIR)/pkg-rootless/DEBIAN/control
	chmod 0644 $(BUILD_DIR)/pkg-rootless/DEBIAN/control
	dpkg-deb -Zxz --root-owner-group -b $(BUILD_DIR)/pkg-rootless $@

$(DEB_ROOTFUL): $(SETTINGS_DYLIB) $(SETTINGS_PLIST_NAME) $(DARK_DYLIB_SRC) $(DARK_PLIST_SRC)
	rm -rf $(BUILD_DIR)/pkg-rootful
	mkdir -p $(BUILD_DIR)/pkg-rootful/DEBIAN
	mkdir -p $(BUILD_DIR)/pkg-rootful/Library/MobileSubstrate/DynamicLibraries
	cp $(SETTINGS_DYLIB) $(BUILD_DIR)/pkg-rootful/Library/MobileSubstrate/DynamicLibraries/$(SETTINGS_DYLIB_NAME)
	cp $(SETTINGS_PLIST_NAME) $(BUILD_DIR)/pkg-rootful/Library/MobileSubstrate/DynamicLibraries/$(SETTINGS_PLIST_NAME)
	cp $(DARK_DYLIB_SRC) $(BUILD_DIR)/pkg-rootful/Library/MobileSubstrate/DynamicLibraries/$(DARK_DYLIB_NAME)
	cp $(DARK_PLIST_SRC) $(BUILD_DIR)/pkg-rootful/Library/MobileSubstrate/DynamicLibraries/$(DARK_PLIST_NAME)
	chmod 0755 $(BUILD_DIR)/pkg-rootful/DEBIAN
	chmod 0755 $(BUILD_DIR)/pkg-rootful/Library/MobileSubstrate/DynamicLibraries/$(SETTINGS_DYLIB_NAME)
	chmod 0644 $(BUILD_DIR)/pkg-rootful/Library/MobileSubstrate/DynamicLibraries/$(SETTINGS_PLIST_NAME)
	chmod 0755 $(BUILD_DIR)/pkg-rootful/Library/MobileSubstrate/DynamicLibraries/$(DARK_DYLIB_NAME)
	chmod 0644 $(BUILD_DIR)/pkg-rootful/Library/MobileSubstrate/DynamicLibraries/$(DARK_PLIST_NAME)
	printf 'Package: $(PACKAGE_ID)\nName: KakaoMapTweaks\nVersion: $(VERSION)\nArchitecture: iphoneos-arm\nDescription: KakaoMap dark mode (V19) with Home tab long-press tweak settings.\nMaintainer: kang\nAuthor: kang\nSection: Tweaks\nDepends: mobilesubstrate | ellekit\nConflicts: com.kang.kakaomapdarkv19\nReplaces: com.kang.kakaomapdarkv19\n\n' > $(BUILD_DIR)/pkg-rootful/DEBIAN/control
	chmod 0644 $(BUILD_DIR)/pkg-rootful/DEBIAN/control
	dpkg-deb -Zxz --root-owner-group -b $(BUILD_DIR)/pkg-rootful $@

clean:
	rm -rf $(BUILD_DIR)
