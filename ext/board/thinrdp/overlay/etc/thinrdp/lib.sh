# sourced by all ThinRDP scripts
. /etc/thinrdp/defaults.conf
[ -r /run/thinrdp/net.env ]     && . /run/thinrdp/net.env
[ -r /run/thinrdp/boot.env ]    && . /run/thinrdp/boot.env
[ -r /run/thinrdp/thinrdp.conf ] && . /run/thinrdp/thinrdp.conf
for _a in $(cat /proc/cmdline); do
    case "$_a" in
        thinrdp.video=*) VIDEO=${_a#*=} ;;
        thinrdp.res=*)   RESOLUTION=${_a#*=} ;;
        thinrdp.debug)   DEBUG=1 ;;
    esac
done
[ "$BOOT_DEBUG" = 1 ] && DEBUG=1
export TZ LANG=en_US.UTF-8 LC_ALL=en_US.UTF-8
log() { echo "$(date +%T) $*" >> /run/thinrdp/thinrdp.log; logger -t thinrdp -- "$*" 2>/dev/null; }
