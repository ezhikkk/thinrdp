#!/usr/bin/env python3
"""Build a classic `docker save` tarball (uncompressed single layer) that
RouterOS `/container add file=...` imports. Usage:
  mkrosimage.py <binary> <arch: amd64|arm64|arm> <variant|-> <out.tar> [tag]"""
import hashlib, io, json, sys, tarfile, time

binp, arch, variant, out = sys.argv[1:5]
tag = sys.argv[5] if len(sys.argv) > 5 else "thinrdp-mgr:latest"
mtime = 1700000000

def tar_bytes(members):
    buf = io.BytesIO()
    with tarfile.open(fileobj=buf, mode="w", format=tarfile.USTAR_FORMAT) as t:
        for name, data, mode, typ in members:
            ti = tarfile.TarInfo(name); ti.mtime = mtime; ti.mode = mode; ti.uid = ti.gid = 0
            if typ == "dir":
                ti.type = tarfile.DIRTYPE; t.addfile(ti)
            else:
                ti.size = len(data); t.addfile(ti, io.BytesIO(data))
    return buf.getvalue()

layer = tar_bytes([("data", b"", 0o755, "dir"),
                   ("thinrdp-mgr", open(binp, "rb").read(), 0o755, "file")])
diff_id = "sha256:" + hashlib.sha256(layer).hexdigest()
cfg = {
    "architecture": arch, "os": "linux",
    "config": {"Entrypoint": ["/thinrdp-mgr"], "Env": ["DATA=/data"],
               "ExposedPorts": {"80/tcp": {}, "514/udp": {}}, "Volumes": {"/data": {}},
               "WorkingDir": "/"},
    "rootfs": {"type": "layers", "diff_ids": [diff_id]},
    "created": time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime(mtime)),
    "history": [{"created_by": "thinrdp mkrosimage"}],
}
if variant != "-":
    cfg["variant"] = variant
cfgb = json.dumps(cfg, separators=(",", ":")).encode()
cfgid = hashlib.sha256(cfgb).hexdigest()
lid = hashlib.sha256(diff_id.encode()).hexdigest()
name, ver = tag.rsplit(":", 1)
manifest = [{"Config": cfgid + ".json", "RepoTags": [tag], "Layers": [lid + "/layer.tar"]}]
ljson = {"id": lid, "created": cfg["created"], "config": cfg["config"], "os": "linux", "architecture": arch}
open(out, "wb").write(tar_bytes([
    (lid, b"", 0o755, "dir"),
    (lid + "/VERSION", b"1.0", 0o644, "file"),
    (lid + "/json", json.dumps(ljson).encode(), 0o644, "file"),
    (lid + "/layer.tar", layer, 0o644, "file"),
    (cfgid + ".json", cfgb, 0o644, "file"),
    ("manifest.json", json.dumps(manifest).encode(), 0o644, "file"),
    ("repositories", json.dumps({name: {ver: lid}}).encode(), 0o644, "file"),
]))
print(out, len(open(out, "rb").read()))
