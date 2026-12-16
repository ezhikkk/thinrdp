# ThinRDP installer for MikroTik RouterOS 7
#
#   /tool fetch url="https://ezhikkk.github.io/thinrdp/install.rsc" dst-path=thinrdp-install.rsc
#   /import thinrdp-install.rsc
#
# What it does, in this order (nothing is changed before step 4):
#   1. checks: RouterOS 7, clock, DHCP networks, storage, source reachable
#   2. downloads the release into <storage>/thinrdp-data/rel/v<ver>/ (complete or nothing)
#   3. router backup: thinrdp-before-<date>.backup + .rsc
#   4. applies DHCP/TFTP/firewall (+ management container); on any error -> automatic undo
#   5. waits 10 min for  /system script run thinrdp-confirm  — otherwise rolls back by itself
# Re-run = upgrade. Previous version kept: /system script run thinrdp-rollback
# Remove everything: /system script run thinrdp-uninstall
#
# Optional settings, set BEFORE /import, e.g.  :global trRdpServer "10.0.0.5"
#   trBase       release site URL                  (default below)
#   trVersion    version to install                (default: <base>/latest.txt)
#   trRdpServer  RDP server written into a NEW thinrdp.conf
#   trNetwork    "10.1.0.0/24,10.2.0.0/23"         (default: every DHCP network without PXE)
#   trMode       auto | container | local | tiny   (default auto)
#   trFlavors    auto | all | i686 | x86_64         (default auto: all that fit; the rest come from GitHub)
#   trStorage    auto | "" (flash) | usb1 | sata1   (default auto: biggest)
#   trMgrIp      IP for the management container   (default: free address high in the LAN)
#   trAdminPass  dashboard password                (default: random, printed)
#   trConfirm    yes | no  — 10-minute auto-rollback (default yes)
#   trPrepare    yes = download the container package if missing
#   trDryRun     yes = only print the plan

:global trBase; :global trVersion; :global trRdpServer; :global trNetwork; :global trMode
:global trStorage; :global trMgrIp; :global trAdminPass; :global trConfirm; :global trPrepare
:global trDryRun; :global trInternal; :global trFlavors

:local defBase "https://ezhikkk.github.io/thinrdp"
:local tag "thinrdp"
:local mib 1048576
:local ck "yes-without-crl"

:local say do={ :put ("[thinrdp] " . $1); :log info ("thinrdp: " . $1) }
:local fail do={ :put ("[thinrdp] ERROR: " . $1); :put "[thinrdp] router configuration was NOT changed."; :log error ("thinrdp: " . $1); :error ("thinrdp: " . $1) }
:local str do={ :if ([:typeof $1] = "str") do={ :return $1 }; :return "" }
:local readf do={
    :local c ""
    :do { :set c [:tostr [/file get [find where name=$1] contents]] } on-error={ :set c "" }
    :while ([:len $c] > 0 && ([:pick $c ([:len $c] - 1)] = "\n" || [:pick $c ([:len $c] - 1)] = "\r" || [:pick $c ([:len $c] - 1)] = " ")) do={ :set c [:pick $c 0 ([:len $c] - 1)] }
    :return [:tostr $c]
}
:local writef do={ /file remove [find where name=$1]; /file add name=$1 contents=$2 }

:local base [$str $trBase];   :if ($base = "") do={ :set base $defBase }
# certificate check only applies to https (a local http mirror is allowed)
:if ([:pick $base 0 6] != "https:") do={ :set ck "" }
:local mode [$str $trMode];   :if ($mode = "") do={ :set mode "auto" }
:local dry ([$str $trDryRun] = "yes")
:local confirm ([$str $trConfirm] != "no")
# trInternal is set by thinrdp-rollback / auto-undo: no backup, no confirm timer
:local internal ([$str $trInternal] = "yes")
:set trInternal ""

# =============== 1. checks (read-only) ===============
:local rosVer [/system resource get version]
:local rosNum [:pick $rosVer 0 [:find $rosVer " "]]
:if ([:tonum [:pick $rosVer 0 [:find $rosVer "."]]] < 7) do={ $fail ("RouterOS 7 required, this is " . $rosVer) }
:local arch [/system resource get architecture-name]
:local board [/system resource get board-name]
$say ("router: " . $board . ", RouterOS " . $rosVer . ", " . $arch)

# clock: wrong time breaks every https download
:local date [/system clock get date]
:local year 0
:if ([:find $date "-"] = 4) do={ :set year [:tonum [:pick $date 0 4]] } else={ :set year [:tonum [:pick $date ([:len $date] - 4) [:len $date]]] }
:if ($year < 2025) do={
    $fail ("router clock says $date - https will fail. Enable NTP: /system ntp client set enabled=yes servers=pool.ntp.org")
}

# trusted root certificates for https
:local haveStore false
:do { :local s [/certificate settings get builtin-trust-store]; :set haveStore true
      :if ($s = "none" && !$dry) do={ /certificate settings set builtin-trust-store=default; $say ("enabled the built-in root certificate store") } } on-error={}
:if (!$haveStore && [:len [/certificate find where name~"^thinrdp-ca"]] = 0 && !$dry) do={
    $say ("no built-in certificate store - importing Mozilla root CAs (curl.se)")
    /tool fetch url="https://curl.se/ca/cacert.pem" dst-path="thinrdp-cacert.pem" check-certificate=no
    /certificate import file-name="thinrdp-cacert.pem" passphrase="" name="thinrdp-ca"
    /file remove [find where name="thinrdp-cacert.pem"]
}

# ---- DHCP networks (subnets may differ: any size, several VLANs) ----
:local want [:toarray [$str $trNetwork]]
:local nets [:toarray ""]
:foreach n in=[/ip dhcp-server network find] do={
    :local na [/ip dhcp-server network get $n address]
    :local bf [/ip dhcp-server network get $n boot-file-name]
    :if ([:len $want] > 0) do={
        :if ([:len [:find $want $na]] > 0) do={ :set nets ($nets, $n) }
    } else={
        :if ([:len $bf] = 0 || $bf = "undionly.kpxe") do={ :set nets ($nets, $n) } else={
            $say ("network " . $na . " skipped: it already boots '" . $bf . "' (list it in trNetwork to take it over)")
        }
    }
}
:if ([:len $nets] = 0) do={ $fail ("no suitable DHCP networks (/ip dhcp-server network). Set trNetwork") }
:if ([:len $want] > 0 && [:len $nets] != [:len $want]) do={ $fail ("not all trNetwork entries exist in /ip dhcp-server network: " . [$str $trNetwork]) }

:local netId ""; :local lanIf ""; :local gw ""; :local netAddr ""; :local netList ""
:foreach n in=$nets do={
    :local na [/ip dhcp-server network get $n address]
    :local g [:tostr [/ip dhcp-server network get $n gateway]]
    :if ([:len $netList] > 0) do={ :set netList ($netList . ",") }
    :set netList ($netList . $na)
    :local ifn ""
    :foreach a in=[/ip address find where !disabled] do={
        :local ad [/ip address get $a address]
        :if ([:len $g] > 0 && [:pick $ad 0 [:find $ad "/"]] = $g) do={ :set ifn [/ip address get $a interface] }
    }
    :if ($ifn = "") do={ $fail ("network " . $na . ": gateway '" . $g . "' is not an address of this router - PXE cannot work there") }
    :local br ([:len [/interface bridge find where name=$ifn]] > 0)
    :local brs ""; :if ($br) do={ :set brs " (bridge)" }
    $say ("network " . $na . ": gateway " . $g . " on " . $ifn . $brs)
    :if ($netId = "" && $br) do={ :set netId $n; :set lanIf $ifn; :set gw $g; :set netAddr $na }
}
:if ($netId = "") do={ :set netId [:pick $nets 0]; :set netAddr [/ip dhcp-server network get $netId address]; :set gw [:tostr [/ip dhcp-server network get $netId gateway]] }
:local dhcpSrv ""
:foreach s in=[/ip dhcp-server find] do={ :if ($lanIf != "" && [/ip dhcp-server get $s interface] = $lanIf) do={ :set dhcpSrv [/ip dhcp-server get $s name] } }
:local prefix [:tonum [:pick $netAddr ([:find $netAddr "/"] + 1) [:len $netAddr]]]
:local netBase [:toip [:pick $netAddr 0 [:find $netAddr "/"]]]
:local netSize 1
:for i from=1 to=(32 - $prefix) do={ :set netSize ($netSize * 2) }

# ---- storage: keep where a previous install lives, else biggest ----
:local root ""
:local prevRoot [$readf "thinrdp-storage.txt"]
:if ([:typeof $trStorage] = "str" && $trStorage != "auto") do={ :set root $trStorage } else={
    :if ([:len [/file find where name="thinrdp-storage.txt"]] > 0) do={ :set root $prevRoot } else={
        :local best [/system resource get free-hdd-space]
        :foreach d in=[/disk find] do={
            :local f 0; :local sl ""
            :do { :set f [:tonum [/disk get $d free]]; :set sl [/disk get $d slot] } on-error={}
            :if ($sl != "" && $f > $best) do={ :set root $sl; :set best $f }
        }
    }
}
:local rootFree [/system resource get free-hdd-space]
:if ($root != "") do={
    :local d [/disk find where slot=$root]
    :if ([:len $d] = 0) do={ $fail ("disk '" . $root . "' not found (/disk print)") }
    :set rootFree [:tonum [/disk get $d free]]
}
:local pfx ""; :if ($root != "") do={ :set pfx ($root . "/") }
:local dir ($pfx . "thinrdp-data")
:local where "internal flash"; :if ($root != "") do={ :set where $root }
$say ("storage: $where, free " . ($rootFree / $mib) . " MB")

# ---- what is possible here ----
:local archOk ($arch = "arm" || $arch = "arm64" || $arch = "x86_64")
:local pkgOk ([:len [/system package find where name="container" && !disabled]] > 0)
:local devOk false
:do { :set devOk ([/system device-mode get container] = true) } on-error={}
:local isBridge ($lanIf != "")
:local haveCt ([:len [/container find where name="thinrdp"]] > 0)
:local canCt ($archOk && $pkgOk && $devOk && $isBridge && $prefix <= 29)
$say ("container: arch=" . $archOk . " package=" . $pkgOk . " device-mode=" . $devOk . " LAN-bridge=" . $isBridge)

# ---- version & reachability ----
:local ver [$str $trVersion]
:if ($ver = "") do={
    :do {
        :local r
        :if ($ck != "") do={ :set r [/tool fetch url=($base . "/latest.txt") check-certificate=$ck output=user as-value] } else={ :set r [/tool fetch url=($base . "/latest.txt") output=user as-value] }
        :set ver ($r->"data")
    } on-error={ $fail ("cannot open " . $base . "/latest.txt (internet? DNS? certificates?)") }
    :while ([:len $ver] > 0 && ([:pick $ver ([:len $ver] - 1)] = "\n" || [:pick $ver ([:len $ver] - 1)] = "\r" || [:pick $ver ([:len $ver] - 1)] = " ")) do={ :set ver [:pick $ver 0 ([:len $ver] - 1)] }
}
:if ([:pick $ver 0 1] = "v") do={ :set ver [:pick $ver 1 [:len $ver]] }
:local rel ($base . "/v" . $ver)
:local relDir ($dir . "/rel/v" . $ver)
:local have ([:len [/file find where name=($relDir . "/complete.txt")]] > 0)
:local cur [$readf ($dir . "/current.txt")]

# ---- release manifest: "<class> <bytes> <path>" per file (class: boot | i686 | x86_64) ----
:local fBoot ({}); :local fI686 ({}); :local f64 ({})
:local szBoot 0; :local szI686 0; :local sz64 0
:do {
    :local r
    :if ($ck != "") do={ :set r [/tool fetch url=($rel . "/files.txt") check-certificate=$ck output=user as-value] } else={ :set r [/tool fetch url=($rel . "/files.txt") output=user as-value] }
    :local man ($r->"data"); :local p 0
    :while ($p < [:len $man]) do={
        :local e [:find $man "\n" ($p - 1)]; :if ([:typeof $e] = "nil") do={ :set e [:len $man] }
        :local ln [:pick $man $p $e]; :set p ($e + 1)
        :local s1 [:find $ln " "]
        :if ([:typeof $s1] != "nil") do={
            :local s2 [:find $ln " " $s1]
            :local cls [:pick $ln 0 $s1]; :local sz [:tonum [:pick $ln ($s1 + 1) $s2]]; :local fp [:pick $ln ($s2 + 1) [:len $ln]]
            :if ($cls = "boot") do={ :set fBoot ($fBoot, $fp); :set szBoot ($szBoot + $sz) }
            :if ($cls = "i686") do={ :set fI686 ($fI686, $fp); :set szI686 ($szI686 + $sz) }
            :if ($cls = "x86_64") do={ :set f64 ($f64, $fp); :set sz64 ($sz64 + $sz) }
        }
    }
} on-error={
    # releases before 0.2 have no manifest: their fixed file list (i686 only)
    :set fBoot {"undionly.kpxe";"thinrdp/VERSION"}; :set szBoot $mib
    :set fI686 {"pxelinux.0";"ldlinux.c32";"boot.msg";"pxelinux.cfg/default";"thinrdp/SHA256SUMS";"thinrdp/vmlinuz";"thinrdp/initrd.xz";"thinrdp/system.sqfs";"thinrdp/modules.sqfs";"thinrdp/fw-radeon.sqfs"}
    :set szI686 (45 * $mib)
}
:if ([:len $fBoot] = 0) do={ $fail ("release manifest " . $rel . "/files.txt is empty") }

# ---- choose mode and flavors ----
# flavors not stored on the router are still bootable: iPXE/stage1 fetch them from GitHub Pages
:local flav [$str $trFlavors]; :if ($flav = "") do={ :set flav "auto" }
:if ([:len $f64] = 0 && $flav != "i686") do={ :set flav "i686" }
:local ctImg (20 * $mib)
:local szFor do={
    :if ($2 = "all") do={ :return (($1->"i") + ($1->"x")) }
    :if ($2 = "i686") do={ :return ($1->"i") }
    :if ($2 = "x86_64") do={ :return ($1->"x") }
    :return 0
}
:local szs {"i"=$szI686; "x"=$sz64}
:if ($flav = "auto") do={
    :local reserve (2 * $mib); :if ($mode = "container" || ($mode = "auto" && $canCt)) do={ :set reserve ($reserve + $ctImg) }
    :set flav "none"
    :foreach c in={"all";"i686"} do={
        :if ($flav = "none" && ($have || $rootFree > ($szBoot + [$szFor $szs $c] + $reserve))) do={ :set flav $c }
    }
    :if ($flav = "none") do={ :set flav "all" }
}
:local need ($szBoot + [$szFor $szs $flav])
:if ($mode = "tiny") do={ :set need $szBoot }
:if ($have) do={ :set need 0 }
:if ($mode = "auto") do={
    :if ($canCt && $rootFree > ($need + $ctImg)) do={ :set mode "container" } else={
        :if ($rootFree > ($need + 2 * $mib)) do={ :set mode "local" } else={ :set mode "tiny"; :set need $szBoot }
    }
}
:if ($mode = "container" && !$canCt) do={ $fail ("container mode is not possible here (see the 'container:' line above)") }
:if ($mode = "tiny" && !$have) do={ :set need $szBoot }
:if ($mode = "tiny") do={ :set flav "none" }
:if ($rootFree < ($need + 2 * $mib)) do={ $fail ("not enough space: need ~" . (($need / $mib) + 2) . " MB, free " . ($rootFree / $mib) . " MB (try trStorage=usb1 or trMode=tiny)") }

:local mgrIp ""
:if ($mode = "container") do={
    :if ([$str $trMgrIp] != "") do={ :set mgrIp [:toip $trMgrIp] } else={
        :local vv [/interface veth find where name="veth-thinrdp"]
        :if ([:len $vv] > 0) do={
            :local va [:tostr [/interface veth get $vv address]]
            :set mgrIp [:toip [:pick $va 0 [:find $va "/"]]]
        } else={
          # keep the address of an earlier install, so the dashboard URL does not move
          :local saved [$readf ($dir . "/mgr-ip.txt")]
          :if ($saved != "" && ([:toip $saved] in $netAddr) && \
               [:len [/ip address find where address~("^" . $saved . "/")]] = 0 && \
               [:len [/ip arp find where address=[:toip $saved] && mac-address!=02:54:44:52:50:01]] = 0) do={
              :set mgrIp [:toip $saved]
          } else={
            :local i ($netSize - 6)
            :local lo ($netSize - 60); :if ($lo < 2) do={ :set lo 2 }
            :while ($i > $lo && $mgrIp = "") do={
                :local cand ($netBase + $i)
                :if ([:len [/ip address find where address~("^" . $cand . "/")]] = 0 && \
                     [:len [/ip dhcp-server lease find where address=$cand]] = 0 && \
                     [:len [/ip arp find where address=$cand && mac-address!=02:54:44:52:50:01]] = 0) do={ :set mgrIp $cand }
                :set i ($i - 1)
            }
          }
        }
    }
    :if ([:typeof $mgrIp] != "ip") do={ $fail ("no free IP for the container in " . $netAddr . " - set trMgrIp") }
}

$say ("PLAN: ThinRDP " . $ver . ", mode " . $mode . ", networks " . $netList)
:if ($flav = "none") do={ $say ("stored on the router: boot loaders only (BIOS + UEFI); system from GitHub Pages") } else={
    :if ($have) do={ $say ("stored on the router: " . [$readf ($relDir . "/complete.txt")] . " (already downloaded)") } else={
        $say ("stored on the router: " . $flav . " (" . (($need + $mib - 1) / $mib) . " MB); other flavors from GitHub Pages") } }
:if ($cur != "") do={ $say ("currently installed: " . $cur . " (kept for rollback)") }
:if ($mode = "container") do={ $say ("management container: " . $mgrIp . " on " . $lanIf) }
:if ($dry) do={ $say ("trDryRun=yes - nothing changed."); :error "dry run finished (this is not an error)" }

# =============== 2. download (no config change yet) ===============
:local get do={
    :local tries 0; :local ok false
    :while (!$ok && $tries < 3) do={
        :do {
            :local r
            :if ([:pick $url 0 6] = "https:" && $ck != "") do={ :set r [/tool fetch url=$url dst-path=$dst check-certificate=$ck as-value] } else={ :set r [/tool fetch url=$url dst-path=$dst as-value] }
            :set ok true
        } on-error={ :set tries ($tries + 1); :delay 3s }
    }
    :return $ok
}
:if (!$have) do={
    :local files $fBoot
    :if ($flav = "all" || $flav = "i686") do={ :set files ($files, $fI686) }
    :if ($flav = "all" || $flav = "x86_64") do={ :set files ($files, $f64) }
    :foreach f in=$files do={
        $say ("downloading " . $f)
        :if (![$get url=($rel . "/tftp/" . $f) dst=($relDir . "/tftp/" . $f) ck=$ck]) do={
            /file remove [find where name~("^" . $relDir . "(/|\$)")]
            $fail ("download failed: " . $rel . "/tftp/" . $f . " - partial release removed")
        }
    }
    :if ($mode = "container" || $haveCt) do={
        :local imgArch $arch; :if ($arch = "x86_64") do={ :set imgArch "amd64" }
        :if (![$get url=($rel . "/thinrdp-mgr-" . $imgArch . ".tar") dst=($relDir . "/thinrdp-mgr.tar") ck=$ck]) do={
            /file remove [find where name~("^" . $relDir . "(/|\$)")]
            $fail ("container image download failed")
        }
    }
    $writef ($relDir . "/complete.txt") ($ver . " " . $mode . " " . $flav . "\n")
    $say ("release " . $ver . " downloaded completely")
} else={ $say ("release " . $ver . " already downloaded") }
# installer, uninstaller and rollback live on the router as files (needed by the auto-undo below)
:foreach k,v in={"install.rsc"="thinrdp-install.rsc";"uninstall.rsc"="thinrdp-uninstall.rsc";"rollback.rsc"="thinrdp-rollback.rsc"} do={
    :if ($k != "install.rsc" || [:len [/file find where name=$v]] = 0) do={
        :if (![$get url=($base . "/" . $k) dst=$v ck=$ck]) do={ $fail ("download failed: " . $base . "/" . $k) }
    }
}

# =============== 3. backup ===============
:local stamp ([:pick $date 0 10] . "-" . [:pick [/system clock get time] 0 2] . [:pick [/system clock get time] 3 5])
:if (!$internal) do={
    /system backup save name=("thinrdp-before-" . $stamp) dont-encrypt=yes
    /export file=("thinrdp-before-" . $stamp)
    $say ("router backup: thinrdp-before-" . $stamp . ".backup + .rsc")
}
:foreach n in=$nets do={
    :local na [/ip dhcp-server network get $n address]
    :local rf ("thinrdp-restore-" . [:pick $na 0 [:find $na "/"]] . ".rsc")
    :if ([:len [/file find where name=$rf]] = 0) do={
        :local ns [:tostr [/ip dhcp-server network get $n next-server]]
        :local bf [/ip dhcp-server network get $n boot-file-name]
        :local opts ""
        :foreach o in=[/ip dhcp-server network get $n dhcp-option] do={ :if ($o != "thinrdp-url") do={ :if ([:len $opts] > 0) do={ :set opts ($opts . ",") }; :set opts ($opts . $o) } }
        :local rs ("/ip dhcp-server network set [find address=\"" . $na . "\"] boot-file-name=\"" . $bf . "\" dhcp-option=\"" . $opts . "\"")
        :if ([:len $ns] > 0) do={ :set rs ($rs . " next-server=" . $ns) } else={ :set rs ($rs . " !next-server") }
        $writef $rf ($rs . "\n")
    }
}

# =============== 4. apply (automatic undo on error) ===============
:local pass [$str $trAdminPass]
:local applyErr ""
:onerror applyE in={
    # site config: created once, never overwritten
    :local confPath ($dir . "/site/thinrdp/thinrdp.conf")
    :if ([:len [/file find where name=$confPath]] = 0) do={
        $writef $confPath ("# ThinRDP site config. Per-machine: hosts/aa-bb-cc-dd-ee-ff.conf\nRDP_SERVER=" . [$str $trRdpServer] . "\n#RDP_DOMAIN=CORP\n#RDP_BPP=16\n")
        $writef ($dir . "/site/thinrdp/hosts/README.txt") ("aa-bb-cc-dd-ee-ff.conf: per-machine settings (MAC lowercase, dashes)\n")
    }

    # drop our previous objects (upgrade = clean re-apply)
    :do { /container stop [find where name="thinrdp"] } on-error={}
    :local w 0
    # stopping takes a while; remove only works once it is stopped
    :while ($w < 180 && [:len [/container find where name="thinrdp"]] > 0) do={
        :do { /container remove [find where name="thinrdp" && stopped] } on-error={}
        :delay 2s; :set w ($w + 2)
    }
    :if ([:len [/container find where name="thinrdp"]] > 0) do={ :error "the old container could not be removed (stop it by hand: /container stop thinrdp)" }
    :do { /container mounts remove [find where list="thinrdp"] } on-error={}
    :do { /container envs remove [find where list="thinrdp"] } on-error={}
    /interface bridge port remove [find where comment=$tag]
    :do { /interface veth remove [find where comment=$tag] } on-error={}
    /ip dhcp-server lease remove [find where comment=$tag]
    /ip tftp remove [find where comment=$tag]
    /ip firewall filter remove [find where comment=$tag]
    /ip firewall address-list remove [find where list=thinrdp-clients]
    :do { /ip dhcp-server matcher remove [find where comment=$tag] } on-error={}
    :do { /ip dhcp-server option sets remove [find where comment=$tag] } on-error={}
    /ip dhcp-server option remove [find where comment=$tag && name~"^thinrdp-efi"]

    # TFTP: configs from site/, everything else from the active release
    /ip tftp add req-filename="^thinrdp/(thinrdp\\.conf|hosts/.*)\$" real-filename=($dir . "/site/") ip-addresses=$netList allow=yes read-only=yes comment=$tag
    /ip tftp add req-filename=".*" real-filename=($relDir . "/tftp/") ip-addresses=$netList allow=yes read-only=yes comment=$tag
    :do { /ip tftp settings set max-block-size=8192 } on-error={}

    # firewall: let isolated subnets/VLANs reach TFTP (and the container)
    :foreach na in=[:toarray $netList] do={ /ip firewall address-list add list=thinrdp-clients address=$na comment=$tag }
    :if ([:len [/ip firewall filter find]] > 0) do={
        /ip firewall filter add chain=input protocol=udp dst-port=69 src-address-list=thinrdp-clients action=accept place-before=0 comment=$tag
    }

    :if ($mode = "container") do={
        :if ($pass = "") do={ :set pass [$readf ($dir . "/admin-pass.txt")] }
        :if ($pass = "") do={ :set pass [:rndstr length=12 from="abcdefghijkmnpqrstuvwxyzABCDEFGHJKLMNPQRSTUVWXYZ23456789"] }
        $writef ($dir . "/admin-pass.txt") ($pass . "\n")
        $writef ($dir . "/mgr-ip.txt") ($mgrIp . "\n")
        /interface veth add name="veth-thinrdp" address=($mgrIp . "/" . $prefix) gateway=$gw container-mac-address=02:54:44:52:50:01 comment=$tag
        /interface bridge port add bridge=$lanIf interface="veth-thinrdp" comment=$tag
        :if ($dhcpSrv != "") do={ /ip dhcp-server lease add address=$mgrIp mac-address=02:54:44:52:50:01 server=$dhcpSrv comment=$tag }
        /container mounts add list=thinrdp src=$dir dst=/data comment=$tag
        /container envs add list=thinrdp key=ADMIN_PASSWORD value=$pass comment=$tag
        /container add name=thinrdp file=($relDir . "/thinrdp-mgr.tar") interface="veth-thinrdp" root-dir=($pfx . "thinrdp-ct") \
            mountlists=thinrdp envlists=thinrdp dns=$gw start-on-boot=yes logging=yes comment=$tag
        $say ("extracting container...")
        :set w 0
        :while ($w < 180 && [:len [/container find where name="thinrdp" && stopped]] = 0) do={ :delay 1s; :set w ($w + 1) }
        :if ([:len [/container find where name="thinrdp" && stopped]] = 0) do={ :error "container was not extracted within 3 minutes" }
        :if ([:len [/ip firewall filter find]] > 0) do={
            /ip firewall filter add chain=forward src-address-list=thinrdp-clients dst-address=$mgrIp protocol=tcp dst-port=80 action=accept place-before=0 comment=$tag
            /ip firewall filter add chain=forward src-address-list=thinrdp-clients dst-address=$mgrIp protocol=udp dst-port=514 action=accept place-before=0 comment=$tag
        }
        /ip dhcp-server option remove [find where name=thinrdp-url]
        /ip dhcp-server option add name=thinrdp-url code=210 force=yes value=("'http://" . $mgrIp . "/thinrdp'") comment=$tag
    }

    # activate: current.txt is read by the container; previous version kept for rollback
    :if ($cur != "" && $cur != ("v" . $ver)) do={ $writef ($dir . "/previous.txt") ($cur . "\n") }
    $writef ($dir . "/current.txt") ("v" . $ver . "\n")
    $writef "thinrdp-storage.txt" ($root . "\n")

    :if ($mode = "container") do={
        /container start [find where name="thinrdp"]
        :set w 0; :local up false
        :while ($w < 60 && !$up) do={
            :delay 2s; :set w ($w + 2)
            :do { :local r [/tool fetch url=("http://" . $mgrIp . "/api/health") output=user as-value]; :if (($r->"data") ~ "ok") do={ :set up true } } on-error={}
        }
        :if (!$up) do={ :error "container does not answer http://$mgrIp/api/health" }
    }

    # DHCP last: until here clients still boot the old way
    :foreach n in=$nets do={
        :local g [/ip dhcp-server network get $n gateway]
        :local opts ""
        :foreach o in=[/ip dhcp-server network get $n dhcp-option] do={ :if ($o != "thinrdp-url") do={ :if ([:len $opts] > 0) do={ :set opts ($opts . ",") }; :set opts ($opts . $o) } }
        :if ($mode = "container") do={ :if ([:len $opts] > 0) do={ :set opts ($opts . ",") }; :set opts ($opts . "thinrdp-url") }
        /ip dhcp-server network set $n next-server=$g boot-file-name="undionly.kpxe" dhcp-option=$opts
    }

    # UEFI clients (DHCP option 93) get ipxe.efi / grubia32.efi instead of undionly.kpxe.
    # Matchers are per DHCP server: only servers whose pool is inside a ThinRDP network.
    /ip dhcp-server option add name=thinrdp-efi64 code=67 value="'ipxe.efi'" comment=$tag
    /ip dhcp-server option add name=thinrdp-efi32 code=67 value="'grubia32.efi'" comment=$tag
    :local extra ""; :if ($mode = "container") do={ :set extra ",thinrdp-url" }
    /ip dhcp-server option sets add name=thinrdp-efi64 options=("thinrdp-efi64" . $extra) comment=$tag
    /ip dhcp-server option sets add name=thinrdp-efi32 options=("thinrdp-efi32" . $extra) comment=$tag
    :local nm 0
    :foreach s in=[/ip dhcp-server find] do={
        :local sname [/ip dhcp-server get $s name]
        :local spool [:tostr [/ip dhcp-server get $s address-pool]]
        :local first ""
        :if ($spool != "static-only") do={
            :local rg [/ip pool get [find where name=$spool] ranges]
            :local r0 [:tostr [:pick $rg 0]]
            :if ([:find $r0 "-"] > 0) do={ :set first [:pick $r0 0 [:find $r0 "-"]] } else={ :set first $r0 }
            :if ([:find $first "/"] > 0) do={ :set first [:pick $first 0 [:find $first "/"]] }
        }
        :local mine false
        :if ($first != "") do={ :foreach n in=$nets do={ :if ([:toip $first] in [/ip dhcp-server network get $n address]) do={ :set mine true } } }
        :if ($mine) do={
            # 7 = EFI x64 (9 is used by some firmware for the same), 6 = EFI IA32
            /ip dhcp-server matcher add name=("thinrdp-efi64-" . $sname) server=$sname code=93 value=0x0007 matching-type=exact option-set=thinrdp-efi64 address-pool=$spool comment=$tag
            /ip dhcp-server matcher add name=("thinrdp-efi64b-" . $sname) server=$sname code=93 value=0x0009 matching-type=exact option-set=thinrdp-efi64 address-pool=$spool comment=$tag
            /ip dhcp-server matcher add name=("thinrdp-efi32-" . $sname) server=$sname code=93 value=0x0006 matching-type=exact option-set=thinrdp-efi32 address-pool=$spool comment=$tag
            :set nm ($nm + 1)
        }
    }
    :if ($nm = 0) do={ $say ("note: no DHCP server pool found inside the networks - UEFI boot not configured (BIOS boot works)") }
} do={ :set applyErr ("error while applying settings: " . $applyE) }

:if ($applyErr != "") do={
    $say ($applyErr . " - AUTOMATIC ROLLBACK")
    :do {
        :if ($cur != "" && $cur != ("v" . $ver) && [:len [/file find where name="thinrdp-install.rsc"]] > 0) do={
            $writef ($dir . "/previous.txt") ($cur . "\n")
            /import thinrdp-rollback.rsc
        } else={ /import thinrdp-uninstall.rsc }
    } on-error={ $say ("rollback failed - restore the backup: /system backup load name=thinrdp-before-" . $stamp) }
    :error "thinrdp: installation cancelled"
}

# =============== 5. helper scripts + confirm timer ===============
/system script remove [find where comment=$tag]
/system script add name=thinrdp-uninstall comment=$tag dont-require-permissions=yes source="/import thinrdp-uninstall.rsc"
/system script add name=thinrdp-rollback comment=$tag dont-require-permissions=yes source="/import thinrdp-rollback.rsc"
/system script add name=thinrdp-confirm comment=$tag dont-require-permissions=yes source="/system scheduler remove [find where name=thinrdp-autorollback]; :global trPending \"\"; :put \"[thinrdp] changes confirmed\"; :log info \"thinrdp: confirmed\""

# keep two newest releases, delete older ones
:local rels [:toarray ""]
:foreach f in=[/file find where name~("^" . $dir . "/rel/v[^/]+/\\.complete\$")] do={
    :local n [/file get $f name]
    :local v [:pick $n ([:len ($dir . "/rel/")]) [:find $n "/complete.txt"]]
    :if ($v != ("v" . $ver) && $v != [$readf ($dir . "/previous.txt")]) do={
        /file remove [find where name~("^" . $dir . "/rel/" . $v . "(/|\$)")]
        $say ("removed old release " . $v)
    }
}

:if ($confirm && !$internal) do={
    # auto-undo in 10 minutes unless confirmed
    :local undo "/system script run thinrdp-uninstall"
    :if ($cur != "" && $cur != ("v" . $ver)) do={ :set undo "/system script run thinrdp-rollback" }
    /system scheduler remove [find where name=thinrdp-autorollback]
    # fires once 10 min after this run, and (if the router reboots meanwhile) 10 min after boot
    :local job (":delay 600s; :if ([:len [/system scheduler find where name=thinrdp-autorollback]] > 0) do={ /system scheduler remove [find where name=thinrdp-autorollback]; :log warning \"thinrdp: not confirmed, rolling back\"; " . $undo . " }")
    /system scheduler add name=thinrdp-autorollback start-time=startup interval=0s comment=$tag on-event=$job
    :execute script=$job
}

# =============== summary ===============
:put ""
:put "================ ThinRDP $ver installed ================"
:put "mode:           $mode"
:put ("networks:       " . $netList . " (BIOS: undionly.kpxe, UEFI: ipxe.efi / grubia32.efi)")
:put "files:          $relDir"
:put ("RDP config:     " . $dir . "/site/thinrdp/thinrdp.conf")
:if ($mode = "container") do={
    :put "dashboard:      http://$mgrIp/   password: $pass"
    :put "                (RDP settings with version backups: http://$mgrIp/config)"
}
:if ($mode = "tiny") do={ :put "tiny:           clients boot from GitHub Pages - they need internet (DNS + https)" }
:if ($internal) do={ :put "rollback done." } else={
    :put "router backup:  thinrdp-before-$stamp.backup / .rsc"
    :if ($confirm) do={
        :put ""
        :put ">>> CHECK that a client boots, then confirm within 10 minutes:"
        :put ">>>     /system script run thinrdp-confirm"
        :put ">>> otherwise the changes are rolled back automatically."
    }
}
:put "rollback:       /system script run thinrdp-rollback"
:put "uninstall:      /system script run thinrdp-uninstall"
:if ($mode != "container" && $archOk) do={
    :if (!$pkgOk) do={
        :put "container:      the container package is not installed."
        :if ([$str $trPrepare] = "yes") do={
            :local npk ("container-" . $rosNum)
            :if ($arch = "arm") do={ :set npk ($npk . "-arm") }
            :if ($arch = "arm64") do={ :set npk ($npk . "-arm64") }
            :if ([$get url=("https://download.mikrotik.com/routeros/" . $rosNum . "/" . $npk . ".npk") dst=($npk . ".npk") ck=$ck]) do={
                :put "                package downloaded - reboot the router, then run the installer again."
            }
        } else={ :put "                :global trPrepare \"yes\" - to download it automatically." }
    } else={
        :if (!$devOk) do={
            :put "container:      device-mode container is off. Run"
            :put "                  /system device-mode update container=yes"
            :put "                and within 5 minutes press the Reset/Mode button (or power-cycle),"
            :put "                then /import thinrdp-install.rsc again - it will switch to container mode."
        }
    }
}
:put "========================================================"
