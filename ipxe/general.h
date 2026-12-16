/* ThinRDP local overrides for iPXE (config/local/general.h) */
#define DOWNLOAD_PROTO_HTTPS
#define NTP_CMD
#define TIME_CMD
#define PING_CMD
#undef  SANBOOT_PROTO_ISCSI
#undef  SANBOOT_PROTO_AOE
#undef  SANBOOT_PROTO_IB_SRP
#undef  SANBOOT_PROTO_FCP
#define CPUID_CMD          /* pick the i686 or x86_64 flavor */
#define IMAGE_SCRIPT
