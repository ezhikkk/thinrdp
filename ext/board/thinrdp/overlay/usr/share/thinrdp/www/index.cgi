#!/bin/sh
. /etc/thinrdp/lib.sh
esc() { sed -e 's/&/\&amp;/g' -e 's/</\&lt;/g' -e 's/>/\&gt;/g'; }
q=$QUERY_STRING
case "$q" in
  log=xorg)   printf 'Content-Type: text/plain; charset=utf-8\r\n\r\n'; cat /run/thinrdp/Xorg.*.log 2>/dev/null; exit ;;
  log=syslog) printf 'Content-Type: text/plain; charset=utf-8\r\n\r\n'; logread; exit ;;
  log=rdp)    printf 'Content-Type: text/plain; charset=utf-8\r\n\r\n'; tail -n 300 /run/thinrdp/rdp.log; exit ;;
  log=stage1) printf 'Content-Type: text/plain; charset=utf-8\r\n\r\n'; cat /run/thinrdp/stage1.log; exit ;;
  log=hw)     printf 'Content-Type: text/plain; charset=utf-8\r\n\r\n'; lspci -nnk 2>/dev/null || lspci; echo; cat /proc/cpuinfo | grep -m1 'model name'; free; echo; cat /run/thinrdp/xrandr.txt; exit ;;
esac
printf 'Content-Type: text/html; charset=utf-8\r\n\r\n'
rdp=$(pidof xfreerdp >/dev/null && echo "connected" || echo "no session")
xorg=$(pidof Xorg >/dev/null && echo "running" || echo "not running")
cat <<H
<!doctype html><html><head><meta charset="utf-8"><title>$(hostname) — ThinRDP</title>
<meta http-equiv="refresh" content="15">
<style>body{font:14px sans-serif;margin:20px;background:#f4f5f7}table{border-collapse:collapse;background:#fff}
td{padding:4px 12px;border-bottom:1px solid #ddd}td:first-child{color:#666}pre{background:#fff;padding:8px;overflow:auto;max-height:420px}</style>
</head><body><h2>$(hostname)</h2><table>
<tr><td>IP / MAC</td><td>$DHCP_IP / $BOOT_MAC ($BOOT_IF)</td></tr>
<tr><td>Uptime</td><td>$(uptime)</td></tr>
<tr><td>Memory</td><td>$(free -m | awk '/Mem/{print $3" / "$2" MB"}')</td></tr>
<tr><td>CPU</td><td>$(grep -m1 "model name" /proc/cpuinfo | cut -d: -f2) (build: $(cat /etc/thinrdp/flavor 2>/dev/null), SSE2: $(grep -qw sse2 /proc/cpuinfo && echo yes || echo no))</td></tr>
<tr><td>Video</td><td>X $xorg, driver: $(cat /run/thinrdp/video.ok 2>/dev/null || echo '?'), mode: $(awk '/\*/{print $1; exit}' /run/thinrdp/xrandr.txt 2>/dev/null)</td></tr>
<tr><td>RDP</td><td>$RDP_SERVER — $rdp</td></tr>
<tr><td>Packs</td><td>$(cat /run/thinrdp/packs)</td></tr>
<tr><td>Kernel</td><td>$(uname -r)</td></tr>
</table>
<p><a href="?log=syslog">syslog</a> · <a href="?log=stage1">stage1</a> · <a href="?log=xorg">Xorg</a> ·
<a href="?log=rdp">FreeRDP</a> · <a href="?log=hw">hardware</a></p>
<h3>Recent events</h3><pre>$(logread | tail -n 40 | esc)</pre>
</body></html>
H
