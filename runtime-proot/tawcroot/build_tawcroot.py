#!/usr/bin/env python3
"""Build libtawcroot.so (seccomp + SIGSYS rootfs launcher) for Cangjie arm64-v8a."""
from __future__ import annotations

import argparse
import hashlib
import json
import os
from pathlib import Path
import platform
import shutil
import struct
import subprocess
import sys
import tempfile
import zipfile

HERE = Path(__file__).resolve().parent
ROOT = HERE.parent.parent

COMPILE_FLAGS = [
    "-O2",
    "-fno-strict-aliasing",
    "-fno-stack-protector",
    "-fvisibility=hidden",
    "-fno-exceptions",
    "-fno-asynchronous-unwind-tables",
    "-ffreestanding",
    "-Wall",
    "-Wextra",
    "-Werror",
    "-Wframe-larger-than=1024",
    "-Iinclude",
]
LINK_FLAGS = [
    "-static",
    "-nostdlib",
    "-nostartfiles",
    "-Wl,--build-id=none",
    "-Wl,-z,noexecstack",
    "-Wl,-z,relro",
    "-Wl,-z,max-page-size=16384",
]
HOSTS = {"linux": "linux-x86_64", "darwin": "darwin-x86_64", "win32": "windows-x86_64"}


def _sha256_file(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as f:
        while chunk := f.read(1024 * 1024):
            h.update(chunk)
    return h.hexdigest()


class _Elf:
    def __init__(self, data: bytes) -> None:
        if data[:4] != b"\x7fELF" or data[4] != 2 or data[5] != 1:
            raise ValueError("expected 64-bit little-endian ELF")
        self.data = data
        (
            _,
            self.type,
            self.machine,
            _,
            _,
            self.phoff,
            _,
            _,
            _,
            self.phentsize,
            self.phnum,
            _,
            _,
            _,
        ) = struct.unpack_from("<16sHHIQQQIHHHHHH", data, 0)
        self.phdrs = []
        for i in range(self.phnum):
            off = self.phoff + i * self.phentsize
            p_type, p_flags, p_offset, p_vaddr, _, p_filesz, p_memsz, p_align = struct.unpack_from(
                "<IIQQQQQQ", data, off
            )
            self.phdrs.append(
                dict(
                    type=p_type,
                    offset=p_offset,
                    vaddr=p_vaddr,
                    filesz=p_filesz,
                    memsz=p_memsz,
                    align=p_align,
                    flags=p_flags,
                )
            )

    def vaddr_to_offset(self, addr: int) -> int:
        for p in self.phdrs:
            if p["type"] == 1 and p["vaddr"] <= addr < p["vaddr"] + p["filesz"]:
                return addr - p["vaddr"] + p["offset"]
        raise ValueError(f"vaddr 0x{addr:x} outside PT_LOAD")

    def interp(self) -> str | None:
        for p in self.phdrs:
            if p["type"] == 3:
                return self.data[p["offset"] : p["offset"] + p["filesz"]].rstrip(b"\0").decode()
        return None

    def needed(self) -> list[str]:
        dyn = []
        for p in self.phdrs:
            if p["type"] != 2:
                continue
            for i in range(p["filesz"] // 16):
                off = p["offset"] + i * 16
                tag, val = struct.unpack_from("<qQ", self.data, off)
                if tag == 0:
                    break
                dyn.append((tag, val))
        dmap = dict(dyn)
        if 5 not in dmap:
            return []
        strtab = self.vaddr_to_offset(dmap[5])
        out = []
        for tag, val in dyn:
            if tag == 1:
                end = self.data.index(b"\0", strtab + val)
                out.append(self.data[strtab + val : end].decode())
        return out


def _parse_unified_diff(text: str):
    files, cur, lines = [], None, text.splitlines(keepends=True)
    i = 0
    while i < len(lines):
        line = lines[i]
        if line.startswith("--- "):
            plus = lines[i + 1] if i + 1 < len(lines) else ""
            if not plus.startswith("+++ "):
                raise ValueError(f"'---' without '+++' at line {i + 1}")
            path = plus[4:].split("\t", 1)[0].strip()
            path = path[2:] if path.startswith("b/") else path
            if path.startswith("/") or ".." in path.split("/"):
                raise ValueError("unsafe path in diff: " + path)
            cur = (path, [])
            files.append(cur)
            i += 2
            continue
        if line.startswith("@@"):
            if cur is None:
                raise ValueError(f"hunk before file header at line {i + 1}")
            head = line.split("@@")[1].split()
            counts = [int(r.split(",")[1]) if "," in r else 1 for r in head]
            left_old, left_new = counts
            old, new = [], []
            i += 1
            while left_old > 0 or left_new > 0:
                body = lines[i]
                i += 1
                if body.startswith("\\"):
                    continue
                tag, rest = body[:1], body[1:]
                if body in ("\n", "\r\n"):
                    tag, rest = " ", body
                if tag == " ":
                    old.append(rest)
                    new.append(rest)
                    left_old -= 1
                    left_new -= 1
                elif tag == "-":
                    old.append(rest)
                    left_old -= 1
                elif tag == "+":
                    new.append(rest)
                    left_new -= 1
                else:
                    raise ValueError(f"bad hunk line {i}: {body!r}")
            cur[1].append(("".join(old).replace("\r\n", "\n"), "".join(new).replace("\r\n", "\n")))
            continue
        i += 1
    return files


def _apply_patches(extracted: Path, patches: list[str]) -> None:
    for pname in patches:
        text = (HERE / pname).read_text(encoding="utf-8")
        for rel, hunks in _parse_unified_diff(text):
            target = extracted / rel
            content = target.read_text(encoding="utf-8").replace("\r\n", "\n")
            for idx, (old, new) in enumerate(hunks, 1):
                cnt = content.count(old)
                if cnt != 1:
                    raise SystemExit(f"{pname}: hunk {idx} matched {cnt} times in {rel}")
                content = content.replace(old, new, 1)
            target.write_bytes(content.encode("utf-8"))


def _audit_arm64(path: Path) -> dict[str, object]:
    data = path.read_bytes()
    elf = _Elf(data)
    if elf.type != 2 or elf.machine != 183:
        raise ValueError("expected aarch64 64-bit ET_EXEC")
    if elf.interp() is not None or elf.needed():
        raise ValueError("must have no PT_INTERP and no DT_NEEDED")
    loads = [p for p in elf.phdrs if p["type"] == 1]
    if not loads or any(
        p["align"] < 16384 or (p["align"] % 16384) != 0 or ((p["vaddr"] - p["offset"]) % 16384) != 0
        for p in loads
    ):
        raise ValueError("PT_LOAD segments are not 16 KiB aligned")
    entry = struct.unpack_from("<Q", data, 24)[0]
    if not 0x2000000000 <= entry <= 0x2000100000:
        raise ValueError(f"unexpected entry point 0x{entry:x}")
    return {"sha256": hashlib.sha256(data).hexdigest(), "bytes": len(data)}


def main() -> int:
    source = json.loads((HERE / "source.json").read_text(encoding="utf-8"))
    ndk = (
        os.environ.get("ANDROID_NDK_HOME")
        or str(Path(os.environ.get("ANDROID_HOME", r"F:\toolchain\android-sdk")) / "ndk" / source["ndkVersion"])
    )
    host = HOSTS[sys.platform]
    bin_dir = Path(ndk) / "toolchains/llvm/prebuilt" / host / "bin"
    suf = ".exe" if sys.platform == "win32" else ""
    clang = bin_dir / ("clang" + suf)
    strip = bin_dir / ("llvm-strip" + suf)
    if not clang.is_file() or not strip.is_file():
        raise SystemExit(f"Missing NDK tools in {bin_dir}")

    parser = argparse.ArgumentParser()
    parser.add_argument(
        "--archive",
        type=Path,
        default=Path(r"F:\DevTools\proot-cache") / f"tawc-{source['commit']}.zip",
    )
    args = parser.parse_args()
    if _sha256_file(args.archive) != source["archiveSha256"]:
        raise SystemExit("tawc archive sha256 mismatch")

    arch = "aarch64"
    base = 0x2000000000
    compile_flags = [f"--target={arch}-linux-android{source['androidApi']}", *COMPILE_FLAGS, "-mno-outline-atomics"]
    link_flags = [
        f"--target={arch}-linux-android{source['androidApi']}",
        "-fuse-ld=lld",
        *LINK_FLAGS,
        f"-Wl,--image-base={hex(base)}",
        "-Wl,-soname,libtawcroot.so",
    ]
    sources = [*source["cSources"], f"src/arch/{arch}_stub.S", f"src/arch/{arch}_loader_jump.S"]

    with tempfile.TemporaryDirectory(prefix="tawc-build-") as td:
        td_path = Path(td)
        prefix = source["archiveRoot"] + "/"
        with zipfile.ZipFile(args.archive) as zf:
            for m in zf.infolist():
                if not m.filename.startswith(prefix) or m.is_dir():
                    continue
                rel = m.filename[len(prefix) :]
                if rel != "LICENSE.MIT" and not rel.startswith(("tawcroot/src/", "tawcroot/include/")):
                    continue
                dest = td_path / rel
                dest.parent.mkdir(parents=True, exist_ok=True)
                with zf.open(m) as src_s, dest.open("wb") as out_s:
                    shutil.copyfileobj(src_s, out_s)
        tawc_src = td_path / "tawcroot"
        _apply_patches(tawc_src, source["patches"])

        objs = td_path / "objs"
        objs.mkdir()
        obj_paths = []
        for s in sources:
            obj = objs / (Path(s).name + ".o")
            subprocess.run([str(clang), *compile_flags, "-c", s, "-o", str(obj)], cwd=tawc_src, check=True)
            obj_paths.append(str(obj))

        built = td_path / "libtawcroot.so"
        subprocess.run([str(clang), *link_flags, *obj_paths, "-o", str(built)], cwd=tawc_src, check=True)
        subprocess.run([str(strip), str(built)], check=True)
        audit = _audit_arm64(built)

        targets = [
            ROOT / "runtime-proot/prebuilt/arm64-v8a/libtawcroot.so",
            ROOT / "app/android/app/src/main/jniLibs/arm64-v8a/libtawcroot.so",
        ]
        for t in targets:
            t.parent.mkdir(parents=True, exist_ok=True)
            shutil.copy2(built, t)
            print(f"Wrote {t} ({audit['bytes']} bytes, sha256={audit['sha256']})")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
