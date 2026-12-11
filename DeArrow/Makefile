ROOT := $(dir $(abspath $(lastword $(MAKEFILE_LIST))))
BUILD ?= $(ROOT)build
DA_SOURCES := DAEntry.m DAClient.m DAHooks.m DASettings.m
DA_FULL_SOURCES := $(addprefix $(ROOT),$(DA_SOURCES))
DA_HEADERS := $(ROOT)DAInternal.h
DA_CFLAGS := -fobjc-arc -O2 -Wall -Werror -fvisibility=hidden -I$(ROOT)
DA_FRAMEWORKS := -framework Foundation -framework UIKit -framework ImageIO -framework CoreGraphics
TESTS := $(BUILD)/DeArrowTests.app

ifdef THEOS
ifeq ($(ROOTLESS),1)
THEOS_PACKAGE_SCHEME=rootless
else ifeq ($(ROOTHIDE),1)
THEOS_PACKAGE_SCHEME=roothide
endif

ARCHS = arm64
TARGET := iphone:clang:16.5:13.0

include $(THEOS)/makefiles/common.mk

TWEAK_NAME = DeArrow
$(TWEAK_NAME)_FILES = $(DA_SOURCES)
$(TWEAK_NAME)_FRAMEWORKS = Foundation UIKit ImageIO CoreGraphics
$(TWEAK_NAME)_CFLAGS = -fobjc-arc -Wall -Werror -fvisibility=hidden

include $(THEOS_MAKE_PATH)/tweak.mk
else
.PHONY: all clean
.DELETE_ON_ERROR:

all: $(BUILD)/DeArrow.dylib

$(BUILD)/DeArrow.dylib: $(DA_FULL_SOURCES) $(DA_HEADERS)
	mkdir -p $(BUILD)
	xcrun --sdk iphoneos clang -arch arm64 -miphoneos-version-min=17.0 $(DA_CFLAGS) -dynamiclib \
		-install_name @rpath/DeArrow.dylib $(DA_FRAMEWORKS) $(DA_FULL_SOURCES) -o $@

clean:
	rm -rf $(BUILD)
endif

.PHONY: test-app
test-app: $(TESTS)/DeArrowTests

$(TESTS)/DeArrowTests: $(DA_FULL_SOURCES) $(DA_HEADERS) $(ROOT)tests/host.m $(ROOT)tests/Info.plist
	mkdir -p $(TESTS)
	cp $(ROOT)tests/Info.plist $(TESTS)/
	xcrun --sdk iphonesimulator clang -arch $(shell uname -m) -mios-simulator-version-min=17.0 \
		-DDEARROW_DISABLE_AUTO_START $(DA_CFLAGS) $(DA_FRAMEWORKS) $(DA_FULL_SOURCES) $(ROOT)tests/host.m -o $@
	codesign --force --sign - $(TESTS)
