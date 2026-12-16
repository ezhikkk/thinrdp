include $(sort $(wildcard $(BR2_EXTERNAL_THINRDP_PATH)/package/*/*.mk))

# FreeRDP: build the SSE2/SSSE3 code paths even for the i686 flavor. They live in
# separate -msse2 files and are chosen at run time (IsProcessorFeaturePresent), so
# P3/Athlon XP keep the plain C paths. Checked by test/check-sse2-dispatch.sh.
ifeq ($(BR2_i386),y)
FREERDP_CONF_OPTS += -DWITH_SSE2=ON
endif
