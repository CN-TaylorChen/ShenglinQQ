ARCHS = arm64
TARGET := iphone:clang:latest:15.0

include $(THEOS)/makefiles/common.mk

LIBRARY_NAME = ShenglinQQ

ShenglinQQ_FILES = Tweak/Tweak.x \
	Tweak/SLLog.m

ShenglinQQ_CFLAGS = -fobjc-arc
ShenglinQQ_LDFLAGS = -Xlinker -not_for_dyld_shared_cache
ShenglinQQ_FRAMEWORKS = UIKit Foundation
ShenglinQQ_LIBRARIES = objc

include $(THEOS_MAKE_PATH)/library.mk

after-all::
	$(ECHO_NOTHING)cp -f "$(THEOS_OBJ_DIR)/$(LIBRARY_NAME).dylib" "$(THEOS_PROJECT_DIR)/$(LIBRARY_NAME).dylib"$(ECHO_END)
