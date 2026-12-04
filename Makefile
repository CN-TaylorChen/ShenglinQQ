# 声临 · QQ版（ShenglinQQ）

ARCHS = arm64
TARGET := iphone:clang:latest:15.0

include $(THEOS)/makefiles/common.mk

LIBRARY_NAME = ShenglinQQ

ShenglinQQ_FILES = Tweak.x \
	SLTTS.m \
	SLQQSettings.m \
	SLQQAudition.m \
	SLQQCommand.m \
	SLQLogUI.m \
	SLProbe2.m \
	SLLog.m \
	SLGlass.m \
	SLAlignBox.m

SL_CONTROL_VERSION := $(shell sed -n 's/^Version: *//p' $(THEOS_PROJECT_DIR)/control | tr -d '\r\n')
ShenglinQQ_CFLAGS = -fobjc-arc -Wno-deprecated-declarations -I$(THEOS_PROJECT_DIR)/Tweak '-DSL_VERSION_STR=@"$(SL_CONTROL_VERSION)"'
ShenglinQQ_LDFLAGS = -Xlinker -not_for_dyld_shared_cache
ShenglinQQ_FRAMEWORKS = UIKit Foundation AVFoundation QuartzCore
ShenglinQQ_LIBRARIES = objc

include $(THEOS_MAKE_PATH)/library.mk

after-all::
	$(ECHO_NOTHING)cp -f "$(THEOS_OBJ_DIR)/$(LIBRARY_NAME).dylib" "$(THEOS_PROJECT_DIR)/$(LIBRARY_NAME).dylib"$(ECHO_END)
