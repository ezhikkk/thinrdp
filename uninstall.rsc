# ThinRDP uninstaller (RouterOS 7): removes everything tagged comment=thinrdp
# and restores the original DHCP settings. Files are kept unless :global trPurge "yes"
:global trPurge
:local tag "thinrdp"
:put "[thinrdp] uninstalling..."
/system scheduler remove [find where comment=$tag]
:do { /container stop [find where name="thinrdp"] } on-error={}
:local w 0
# stopping takes a while; remove only works once it is stopped
:while ($w < 180 && [:len [/container find where name="thinrdp"]] > 0) do={
    :do { /container remove [find where name="thinrdp" && stopped] } on-error={}
    :delay 2s; :set w ($w + 2)
}
:if ([:len [/container find where name="thinrdp"]] > 0) do={ :put "[thinrdp] WARNING: container still exists - remove it by hand: /container remove thinrdp" }
:do { /container mounts remove [find where list="thinrdp"] } on-error={}
:do { /container envs remove [find where list="thinrdp"] } on-error={}
/interface bridge port remove [find where comment=$tag]
:do { /interface veth remove [find where comment=$tag] } on-error={}
/ip dhcp-server lease remove [find where comment=$tag]
/ip tftp remove [find where comment=$tag]
/ip firewall filter remove [find where comment=$tag]
/ip firewall address-list remove [find where list=thinrdp-clients]
:foreach f in=[/file find where name~"^thinrdp-restore-.*\\.rsc\$"] do={
    :local fn [/file get $f name]
    :put "[thinrdp] DHCP: $fn"
    /import file-name=$fn
    /file remove [find where name=$fn]
}
:do { /ip dhcp-server matcher remove [find where comment=$tag] } on-error={}
:do { /ip dhcp-server option sets remove [find where comment=$tag] } on-error={}
/ip dhcp-server option remove [find where comment=$tag]
:do { /file remove [find where name~"^(.*/)?thinrdp-data/current.txt\$"] } on-error={}
:if ($trPurge = "yes") do={
    /file remove [find where name~"^(.*/)?thinrdp-(data|ct)(/|\$)"]
    /file remove [find where name~"^thinrdp-(storage.txt|install.rsc|rollback.rsc)\$"]
    :put "[thinrdp] files deleted"
} else={ :put "[thinrdp] files in thinrdp-data/ kept (:global trPurge \"yes\" - delete them)" }
/system script remove [find where comment=$tag]
:put "[thinrdp] done, DHCP restored. Backups thinrdp-before-* untouched."
