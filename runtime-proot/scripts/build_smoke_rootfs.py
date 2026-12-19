#!/usr/bin/env python3
"""Assemble a hardlink-free ARM64 Ubuntu 24.04 + Node.js rootfs tarball for Android PRoot."""
from __future__ import annotations

import pathlib
import posixpath
import tarfile


def _strip_leading_dot_slash(name: str) -> str:
    s = name
    while s.startswith("./"):
        s = s[2:]
    return s.lstrip("/")


def _is_safe_rel(name: str) -> bool:
    if not name or name == ".":
        return False
    norm = posixpath.normpath(name)
    return not norm.startswith(("/", "../")) and norm != ".."


def _copy_member_to_tar(
    out: tarfile.TarFile,
    src_tar: tarfile.TarFile,
    member: tarfile.TarInfo,
    arcname: str,
    link_target_mapper,
) -> None:
    if not _is_safe_rel(arcname):
        return
    if member.isdir():
        ti = tarfile.TarInfo(arcname)
        ti.type = tarfile.DIRTYPE
        ti.mode = (member.mode or 0o755) & 0o777
        out.addfile(ti)
    elif member.islnk():
        # Convert hardlink -> relative symlink so unprivileged Android extraction never hits EACCES.
        target = link_target_mapper(member.linkname)
        if not target or not _is_safe_rel(target):
            return
        src_dir = (pathlib.PurePosixPath("/") / arcname).parent
        rel_link = posixpath.relpath("/" + target, str(src_dir))
        ti = tarfile.TarInfo(arcname)
        ti.type = tarfile.SYMTYPE
        ti.linkname = rel_link
        ti.mode = 0o777
        out.addfile(ti)
    elif member.issym():
        ti = tarfile.TarInfo(arcname)
        ti.type = tarfile.SYMTYPE
        ti.linkname = member.linkname
        ti.mode = 0o777
        out.addfile(ti)
    elif member.isreg():
        fobj = src_tar.extractfile(member)
        if fobj is None:
            return
        ti = tarfile.TarInfo(arcname)
        ti.size = member.size
        ti.mode = (member.mode or 0o644) & 0o777
        out.addfile(ti, fobj)


def build_base_rootfs(ubuntu_tgz: pathlib.Path, node_txz: pathlib.Path, out_tgz: pathlib.Path) -> None:
    out_tgz.parent.mkdir(parents=True, exist_ok=True)
    with tarfile.open(out_tgz, "w:gz", compresslevel=4) as out:
        with tarfile.open(ubuntu_tgz, "r:gz") as ub:
            for m in ub.getmembers():
                clean = _strip_leading_dot_slash(m.name)
                if not _is_safe_rel(clean):
                    continue
                _copy_member_to_tar(out, ub, m, clean, _strip_leading_dot_slash)

        with tarfile.open(node_txz, "r:xz") as nd:
            for m in nd.getmembers():
                stripped = _strip_leading_dot_slash(m.name)
                parts = stripped.split("/", 1)
                if len(parts) < 2 or not parts[1]:
                    continue
                rel_name = "opt/node/" + parts[1]
                if rel_name.startswith(("opt/node/include/", "opt/node/share/")):
                    continue

                def _map_node_link(lk: str) -> str:
                    lk_parts = _strip_leading_dot_slash(lk).split("/", 1)
                    return "opt/node/" + lk_parts[1] if len(lk_parts) == 2 and lk_parts[1] else ""

                _copy_member_to_tar(out, nd, m, rel_name, _map_node_link)
    print(f"Built {out_tgz} ({out_tgz.stat().st_size} bytes)")


if __name__ == "__main__":
    cache = pathlib.Path(r"F:\DevTools\proot-cache")
    build_base_rootfs(
        cache / "ubuntu-base-24.04.5-base-arm64.tar.gz",
        cache / "node-v24.24.0-linux-arm64.tar.xz",
        cache / "smoke-rootfs.tar.gz",
    )
