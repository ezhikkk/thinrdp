# ThinRDP: switch back to the previous version (kept on the router, no download).
:global trVersion; :global trInternal; :global trConfirm; :global trStorage
:local root ""
:do { :set root [:tostr [/file get [find where name="thinrdp-storage.txt"] contents]] } on-error={}
:while ([:len $root] > 0 && [:pick $root ([:len $root] - 1)] = "\n") do={ :set root [:pick $root 0 ([:len $root] - 1)] }
:set root [:tostr $root]
:local pfx ""; :if ($root != "") do={ :set pfx ($root . "/") }
:local p ""
:do { :set p [/file get [find where name=($pfx . "thinrdp-data/previous.txt")] contents] } on-error={}
:while ([:len $p] > 0 && [:pick $p ([:len $p] - 1)] = "\n") do={ :set p [:pick $p 0 ([:len $p] - 1)] }
:set p [:tostr $p]
:if ($p = "") do={ :put "[thinrdp] no previous version to roll back to"; :error "thinrdp: no previous version" }
:put "[thinrdp] rolling back to $p"
:log warning "thinrdp: rollback to $p"
:set trVersion $p; :set trInternal "yes"; :set trConfirm "no"; :set trStorage $root
/import thinrdp-install.rsc
:set trVersion ""; :set trStorage ""
