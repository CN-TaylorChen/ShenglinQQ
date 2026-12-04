ARCHS = arm64
TARGET := iphone:clang:latest:15.0

include $(THEOS)/makefiles/common.mk

LIBRARY_NAME = ShenglinQQ

ShenglinQQ_FILES = Tweak.x \
	AWECAAPISettingsController.m \
	AWECAAudioReplacer.m \
	AWECATTSController.m \
	AWECATTSManager.m \
	AWECATTSVoiceListController.m \
	AWECAUtils.m \
	SLAMREncoder.m \
	SLAPIBackup.m \
	SLAlignBox.m \
	SLAuditionPanel.m \
	SLBackupActions.m \
	SLBallCommand.m \
	SLEntry.m \
	SLFishModelController.m \
	SLGlass.m \
	SLLog.m \
	SLLogViewController.m \
	SLPCMTool.m \
	SLPipeline.m \
	SLPrefs.m \
	SLProfile.m \
	SLQQChannel.m \
	SLQQLegacy.m \
	SLSettingsPanel.m \
	SLTTSComposeController.m \
	SLTrimController.m \
	SLVoiceImportController.m \
	SLVoicePack.m \
	SLVoicePackController.m

SL_CONTROL_VERSION := $(shell sed -n 's/^Version: *//p' $(THEOS_PROJECT_DIR)/control | tr -d '\r\n')
ShenglinQQ_CFLAGS = -fobjc-arc -Wno-deprecated-declarations -Wno-implicit-function-declaration -I$(THEOS_PROJECT_DIR) '-DSL_VERSION_STR=@"$(SL_CONTROL_VERSION)"'
ShenglinQQ_LDFLAGS = -Xlinker -not_for_dyld_shared_cache
ShenglinQQ_FRAMEWORKS = UIKit Foundation AVFoundation CoreAudio CoreMedia AudioToolbox UniformTypeIdentifiers SafariServices PhotosUI
ShenglinQQ_LIBRARIES = objc

include $(THEOS_MAKE_PATH)/library.mk

after-all::
	$(ECHO_NOTHING)cp -f "$(THEOS_OBJ_DIR)/$(LIBRARY_NAME).dylib" "$(THEOS_PROJECT_DIR)/$(LIBRARY_NAME).dylib"$(ECHO_END)
