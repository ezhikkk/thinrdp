THINLOGIN_VERSION = 1.0
THINLOGIN_SITE = $(BR2_EXTERNAL_THINRDP_PATH)/package/thinlogin/src
THINLOGIN_SITE_METHOD = local
THINLOGIN_DEPENDENCIES = fltk

define THINLOGIN_BUILD_CMDS
	$(TARGET_CXX) $(TARGET_CXXFLAGS) -o $(@D)/thinlogin $(@D)/thinlogin.cpp \
		`$(STAGING_DIR)/usr/bin/fltk-config --cxxflags --ldflags` $(TARGET_LDFLAGS)
endef

define THINLOGIN_INSTALL_TARGET_CMDS
	$(INSTALL) -D -m 0755 $(@D)/thinlogin $(TARGET_DIR)/usr/bin/thinlogin
endef

$(eval $(generic-package))
