#!/usr/bin/env python3
"""Package PlotPilot kernel + pruned ARM64 Linux dsh closure into cangjie-backends.tar.gz."""
from __future__ import annotations

import io
import os
import pathlib
import posixpath
import stat
import tarfile

PLOTPILOT_SKIP_DIRS = {
    ".git",
    ".pytest_cache",
    ".mypy_cache",
    ".ruff_cache",
    ".venv",
    "__pycache__",
    "tests",
    "data",
    "logs",
    "dist",
    "build",
    "output",
}

# Only skip these at plotpilot-kernel/ root (never nested Python packages like application/audit!)
PLOTPILOT_SKIP_ROOT_DIRS = {
    ".github",
    "tools",
    "frontend",
    "audit",
    "docs",
}

PLOTPILOT_SKIP_SCRIPTS_SUBDIRS = {
    "evaluation",
    "prototypes",
    "install",
    "migrations",
    "setup",
    "utils",
}

DSH_PRUNE_PNPM_SUBSTRINGS = (
    "libreoffice-kit",
    "sherpa-onnx",
    "@img+sharp-win32",
    "@img+sharp-darwin",
    "@img+sharp-linux-x64",
    "@koromix+koffi-win32",
    "@koromix+koffi-darwin",
    "@vscode+ripgrep-win32",
    "@vscode+ripgrep-darwin",
    "@vscode+ripgrep-linux-x64",
    "win32-x64",
    "win32-arm64",
    "win-x64",
    "darwin-arm64",
    "darwin-x64",
    "linux-x64",
)

BAD_EXTS = (".map", ".d.ts", ".pdb", ".dll", ".exe", ".dylib", ".lib", ".cmd", ".ps1")
BAD_NAMES = {"CHANGELOG.md", "README.md", "README.zh.md", "README.i18n.yaml", "LICENSE.txt"}

EXTERNAL_SKIP_SUBSTRINGS = (
    "darwin-arm64",
    "darwin-x64",
    "linux-x64",
    "win32-",
    "cua-macos",
)


def _is_reparse_or_link(path: pathlib.Path) -> bool:
    try:
        st = os.lstat(path)
    except OSError:
        return False
    if stat.S_ISLNK(st.st_mode):
        return True
    attrs = getattr(st, "st_file_attributes", 0)
    return bool(attrs & getattr(stat, "FILE_ATTRIBUTE_REPARSE_POINT", 0x400))


def _should_skip_dsh_rel(rel_posix: str) -> bool:
    parts = rel_posix.split("/")
    if len(parts) >= 3 and parts[0] == "node_modules" and parts[1] == ".pnpm":
        pnpm_pkg = parts[2]
        for sub in DSH_PRUNE_PNPM_SUBSTRINGS:
            if sub in pnpm_pkg:
                return True
        if pnpm_pkg.startswith("node-pty@"):
            for plat in ("win32-x64", "win32-arm64", "darwin-x64", "darwin-arm64", "linux-x64"):
                if f"/{plat}/" in rel_posix or rel_posix.endswith(f"/{plat}"):
                    return True
            if "/third_party/" in rel_posix or rel_posix.endswith("/third_party"):
                return True
            if "/node-pty/build/" in rel_posix or rel_posix.endswith("/node-pty/build"):
                return True
        if pnpm_pkg.startswith("koffi@"):
            if "/koffi/doc/" in rel_posix or rel_posix.endswith("/koffi/doc"):
                return True
            if "/koffi/vendor/" in rel_posix or rel_posix.endswith("/koffi/vendor"):
                return True
            if "/koffi/lib/" in rel_posix or rel_posix.endswith("/koffi/lib"):
                return True
            if "/koffi/src/koffi/src/" in rel_posix or rel_posix.endswith("/koffi/src/koffi/src"):
                return True
            if rel_posix.endswith("/koffi/src/koffi/CMakeLists.txt"):
                return True
    lower_name = parts[-1].lower()
    if lower_name.endswith(tuple(e.lower() for e in BAD_EXTS)) or lower_name.endswith(".cmd"):
        return True
    if parts[-1] in BAD_NAMES:
        return True
    return False


def _add_dir(tar: tarfile.TarFile, arcname: str, mode: int = 0o755) -> None:
    ti = tarfile.TarInfo(arcname)
    ti.type = tarfile.DIRTYPE
    ti.mode = mode
    tar.addfile(ti)


def _add_file_bytes(tar: tarfile.TarFile, arcname: str, data: bytes, mode: int = 0o644) -> None:
    ti = tarfile.TarInfo(arcname)
    ti.type = tarfile.REGTYPE
    ti.size = len(data)
    ti.mode = mode
    tar.addfile(ti, io.BytesIO(data))


def _add_symlink(tar: tarfile.TarFile, arcname: str, target: str) -> None:
    ti = tarfile.TarInfo(arcname)
    ti.type = tarfile.SYMTYPE
    ti.linkname = target
    ti.mode = 0o777
    tar.addfile(ti)


def _pack_plotpilot(tar: tarfile.TarFile, src_root: pathlib.Path) -> int:
    count = 0
    _add_dir(tar, "opt/plotpilot", 0o755)
    for dp, dn, fn in os.walk(src_root):
        rel_dir = pathlib.Path(dp).relative_to(src_root)
        if rel_dir == pathlib.Path("."):
            dn[:] = sorted([d for d in dn if d not in PLOTPILOT_SKIP_DIRS and d not in PLOTPILOT_SKIP_ROOT_DIRS and not d.endswith(".egg-info")])
        elif rel_dir == pathlib.Path("scripts"):
            dn[:] = sorted([d for d in dn if d not in PLOTPILOT_SKIP_DIRS and d not in PLOTPILOT_SKIP_SCRIPTS_SUBDIRS])
        else:
            dn[:] = sorted([d for d in dn if d not in PLOTPILOT_SKIP_DIRS and not d.endswith(".egg-info")])
        arc_dir = "opt/plotpilot" if rel_dir == pathlib.Path(".") else "opt/plotpilot/" + rel_dir.as_posix()
        if rel_dir != pathlib.Path("."):
            _add_dir(tar, arc_dir, 0o755)
        for f in sorted(fn):
            if f.endswith((".pyc", ".pyo")):
                continue
            if rel_dir == pathlib.Path(".") and (
                f.startswith("design-qa") or f in ("aitext.lock", ".mignore")
            ):
                continue
            if rel_dir == pathlib.Path("scripts") and f != "start_daemon.py":
                continue
            fp = pathlib.Path(dp) / f
            if _is_reparse_or_link(fp):
                continue
            data = fp.read_bytes()
            mode = 0o755 if f.endswith(".sh") else 0o644
            _add_file_bytes(tar, f"{arc_dir}/{f}", data, mode)
            count += 1
    return count


ABSENT_PEER_PACKAGES = (
    "@deepseek-ai/cordis-plugin-group",
    "@deepseek-ai/dsh-anonymous-user-id",
    "@deepseek-ai/dsh-attachment",
    "@deepseek-ai/dsh-compaction",
    "@deepseek-ai/dsh-error",
    "@deepseek-ai/dsh-fs",
    "@deepseek-ai/dsh-fs-patch",
    "@deepseek-ai/dsh-jobs",
    "@deepseek-ai/dsh-ptc-runtime",
    "@deepseek-ai/dsh-sandbox",
    "@deepseek-ai/dsh-scope",
    "@deepseek-ai/dsh-sdk-protocol",
    "@deepseek-ai/dsh-session-persistence",
    "@deepseek-ai/dsh-session-telemetry",
    "@deepseek-ai/dsh-session-title-llm",
    "@deepseek-ai/dsh-shell",
    "@deepseek-ai/dsh-spill",
    "@deepseek-ai/dsh-util-workspace-path",
    "@deepseek-ai/dsh-workflow",
)


def _pack_missing_repo_peers(
    tar: tarfile.TarFile,
    dsh_root: pathlib.Path,
    repo_root: pathlib.Path,
    ext_map: dict[str, str],
    root_resolved: str,
    pnpm_map: dict[str, str],
) -> int:
    import json

    present_top = {
        "@deepseek-ai/" + p.name
        for p in (dsh_root / "node_modules" / "@deepseek-ai").iterdir()
    }
    present_hoist = {
        "@deepseek-ai/" + p.name
        for p in (dsh_root / "node_modules" / ".pnpm" / "node_modules" / "@deepseek-ai").iterdir()
    }
    repo_pkgs: dict[str, pathlib.Path] = {}
    for sub in ("packages", "vendor"):
        sub_dir = repo_root / sub
        if not sub_dir.is_dir():
            continue
        for pj in sorted(sub_dir.rglob("package.json")):
            if "node_modules" in pj.parts:
                continue
            try:
                data = json.loads(pj.read_text(encoding="utf-8"))
                if "name" in data and data["name"] not in repo_pkgs:
                    repo_pkgs[data["name"]] = pj.parent
            except Exception:
                pass

    missing_peers: list[str] = []
    for pkg_name in ABSENT_PEER_PACKAGES:
        pkg_dir = repo_pkgs.get(pkg_name)
        if pkg_dir is None:
            missing_peers.append(pkg_name)
            continue
        real_pkg = os.path.realpath(pkg_dir)
        arc = _resolve_target_arc(real_pkg, root_resolved, ext_map, pnpm_map)
        if not arc:
            missing_peers.append(pkg_name)
            continue
        short = pkg_name.split("/")[1]
        if pkg_name not in present_top:
            parent_dir = "opt/dsh/node_modules/@deepseek-ai"
            _add_symlink(tar, f"{parent_dir}/{short}", posixpath.relpath(arc, f"/{parent_dir}"))
        if pkg_name not in present_hoist:
            hoist_dir = "opt/dsh/node_modules/.pnpm/node_modules/@deepseek-ai"
            _add_symlink(tar, f"{hoist_dir}/{short}", posixpath.relpath(arc, f"/{hoist_dir}"))
    if missing_peers:
        raise RuntimeError(f"Unresolved ABSENT_PEER_PACKAGES: {missing_peers}")
    return 0


def _should_skip_external(target_real: str) -> bool:
    norm = target_real.replace("\\", "/").lower()
    return any(sub in norm for sub in EXTERNAL_SKIP_SUBSTRINGS)


def _pack_external_dirs(
    tar: tarfile.TarFile,
    ext_map: dict[str, str],
    root_resolved: str,
    pnpm_map: dict[str, str],
) -> int:
    count = 0
    if not ext_map:
        return 0
    _add_dir(tar, "opt/dsh/node_modules/.pnpm/_ext", 0o755)
    # Process queue in case one external package links to another (e.g. schemastery -> cosmokit)
    done: set[str] = set()
    while len(done) < len(ext_map):
        for real_dir, arc_base in list(ext_map.items()):
            if real_dir in done:
                continue
            done.add(real_dir)
            src_root = pathlib.Path(real_dir)
            if not src_root.is_dir():
                continue
            _add_dir(tar, arc_base, 0o755)
            for dp, dn, fn in os.walk(src_root, followlinks=False):
                rel_p = pathlib.Path(dp).relative_to(src_root)
                rel_posix = "" if rel_p == pathlib.Path(".") else rel_p.as_posix()
                arc_dir = arc_base if not rel_posix else f"{arc_base}/{rel_posix}"
                if rel_posix:
                    _add_dir(tar, arc_dir, 0o755)
                kept_dirs: list[str] = []
                for d in sorted(dn):
                    if d in (".git", "tests", "__tests__", "node_modules"):
                        continue
                    cp = pathlib.Path(dp) / d
                    if _is_reparse_or_link(cp):
                        tr = os.path.realpath(cp)
                        link_arc = _resolve_target_arc(tr, root_resolved, ext_map, pnpm_map)
                        if link_arc:
                            _add_symlink(tar, f"{arc_dir}/{d}", posixpath.relpath(link_arc, f"/{arc_dir}"))
                        continue
                    kept_dirs.append(d)
                dn[:] = kept_dirs
                for f in sorted(fn):
                    if f.endswith(BAD_EXTS) or f.upper().endswith(".CMD") or f in BAD_NAMES:
                        continue
                    fp = pathlib.Path(dp) / f
                    if _is_reparse_or_link(fp):
                        tr = os.path.realpath(fp)
                        link_arc = _resolve_target_arc(tr, root_resolved, ext_map, pnpm_map)
                        if link_arc:
                            _add_symlink(tar, f"{arc_dir}/{f}", posixpath.relpath(link_arc, f"/{arc_dir}"))
                        continue
                    data = fp.read_bytes()
                    is_exec = "/node_modules/.bin/" in f"/{rel_posix}/" or "/bin/" in f"/{rel_posix}/" or f.endswith((".sh",))
                    _add_file_bytes(tar, f"{arc_dir}/{f}", data, 0o755 if is_exec else 0o644)
                    count += 1
    return count


def _build_pnpm_map(dsh_root: pathlib.Path) -> dict[str, str]:
    pnpm_dir = dsh_root / "node_modules" / ".pnpm"
    pnpm_map: dict[str, str] = {}
    if pnpm_dir.is_dir():
        idx = 0
        for name in sorted(os.listdir(pnpm_dir)):
            if name in ("node_modules", "_ext", "lock.yaml"):
                continue
            pnpm_map[name] = f"p{idx}"
            idx += 1
    return pnpm_map


def _remap_dsh_rel(rel_posix: str, pnpm_map: dict[str, str]) -> str:
    if not rel_posix:
        return rel_posix
    parts = rel_posix.split("/")
    if len(parts) >= 3 and parts[0] == "node_modules" and parts[1] == ".pnpm" and parts[2] in pnpm_map:
        parts[2] = pnpm_map[parts[2]]
        return "/".join(parts)
    return rel_posix


def _resolve_target_arc(
    target_real: str,
    root_resolved: str,
    ext_map: dict[str, str],
    pnpm_map: dict[str, str],
) -> str | None:
    try:
        target_rel = pathlib.Path(target_real).relative_to(root_resolved).as_posix()
        if _should_skip_dsh_rel(target_rel):
            return None
        return f"/opt/dsh/{_remap_dsh_rel(target_rel, pnpm_map)}"
    except ValueError:
        if _should_skip_external(target_real):
            return None
        if target_real not in ext_map:
            slug = f"e{len(ext_map)}"
            ext_map[target_real] = f"opt/dsh/node_modules/.pnpm/_ext/{slug}"
        return f"/{ext_map[target_real]}"


def _patch_dsh_file_bytes(arc_path: str, data: bytes) -> tuple[bytes, bool]:
    if not arc_path.endswith("/@deepseek-ai/dsh-plugin-manager/lib/index.js"):
        return data, False
    text = data.decode("utf-8").replace("\r\n", "\n")
    replacements = [
        (
            "readBundles(only) {\n",
            "readBundles(only) {\n"
            "\t\t\t// One synchronous inventory reuses successful display metadata only.\n"
            "\t\t\tconst metadata = new Map();\n"
            "\t\t\tconst readMeta = (name, base) => {\n"
            "\t\t\t\tlet entries = metadata.get(base);\n"
            "\t\t\t\tif (entries?.has(name)) return entries.get(name);\n"
            "\t\t\t\tconst value = this.ctx.get(\"pluginPackages\")?.metaOf(name, base);\n"
            "\t\t\t\tif (value !== void 0 && value.error === void 0) {\n"
            "\t\t\t\t\tif (entries === void 0) metadata.set(base, entries = new Map());\n"
            "\t\t\t\t\tentries.set(name, value);\n"
            "\t\t\t\t}\n"
            "\t\t\t\treturn value;\n"
            "\t\t\t};\n",
        ),
        ("...this.declaredRows(name, info),", "...this.declaredRows(name, info, readMeta),"),
        ("declaredRows(name, info) {", "declaredRows(name, info, readMeta) {"),
        (
            "const meta = packages?.metaOf(row.name, base);",
            "const meta = readMeta === void 0 ? packages?.metaOf(row.name, base) : readMeta(row.name, base);",
        ),
    ]
    for old, new in replacements:
        occ = text.count(old)
        if occ != 1:
            raise RuntimeError(f"Anchor mismatch in {arc_path}: {old!r} occurred {occ} times")
        text = text.replace(old, new, 1)
    return text.encode("utf-8"), True


def _pack_cangjie_helpers(tar: tarfile.TarFile, scripts_dir: pathlib.Path) -> int:
    _add_dir(tar, "opt/cangjie", 0o755)
    boot_cache = scripts_dir / "boot-cache.mjs"
    _add_file_bytes(tar, "opt/cangjie/boot-cache.mjs", boot_cache.read_bytes(), 0o644)
    return 1


def _pack_dsh(tar: tarfile.TarFile, dsh_root: pathlib.Path, cache_dir: pathlib.Path) -> int:
    count = 0
    patched_pm = 0
    _add_dir(tar, "opt/dsh", 0o755)
    root_resolved = os.path.realpath(dsh_root)
    pnpm_map = _build_pnpm_map(dsh_root)
    ext_map: dict[str, str] = {}

    for dp, dn, fn in os.walk(dsh_root, followlinks=False):
        rel_dir_path = pathlib.Path(dp).relative_to(dsh_root)
        rel_dir_posix = "" if rel_dir_path == pathlib.Path(".") else rel_dir_path.as_posix()
        mapped_dir_posix = _remap_dsh_rel(rel_dir_posix, pnpm_map)
        arc_dir = "opt/dsh" if not mapped_dir_posix else f"opt/dsh/{mapped_dir_posix}"
        if rel_dir_posix:
            _add_dir(tar, arc_dir, 0o755)

        is_hoist_bucket = rel_dir_posix == "node_modules/.pnpm/node_modules" or rel_dir_posix.startswith("node_modules/.pnpm/node_modules/")
        kept_dirs: list[str] = []
        for d in sorted(dn):
            child_rel = d if not rel_dir_posix else f"{rel_dir_posix}/{d}"
            if _should_skip_dsh_rel(child_rel):
                continue
            mapped_d = pnpm_map[d] if rel_dir_posix == "node_modules/.pnpm" and d in pnpm_map else d
            child_path = pathlib.Path(dp) / d
            if _is_reparse_or_link(child_path):
                target_real = os.path.realpath(child_path)
                try:
                    target_rel = pathlib.Path(target_real).relative_to(root_resolved).as_posix()
                    target_arc = (
                        None
                        if _should_skip_dsh_rel(target_rel)
                        else f"/opt/dsh/{_remap_dsh_rel(target_rel, pnpm_map)}"
                    )
                except ValueError:
                    target_arc = (
                        None
                        if is_hoist_bucket
                        else _resolve_target_arc(target_real, root_resolved, ext_map, pnpm_map)
                    )
                if target_arc:
                    _add_symlink(tar, f"{arc_dir}/{mapped_d}", posixpath.relpath(target_arc, f"/{arc_dir}"))
                continue
            kept_dirs.append(d)
        dn[:] = kept_dirs

        for f in sorted(fn):
            child_rel = f if not rel_dir_posix else f"{rel_dir_posix}/{f}"
            if _should_skip_dsh_rel(child_rel):
                continue
            fp = pathlib.Path(dp) / f
            if _is_reparse_or_link(fp):
                target_real = os.path.realpath(fp)
                try:
                    target_rel = pathlib.Path(target_real).relative_to(root_resolved).as_posix()
                    target_arc = (
                        None
                        if _should_skip_dsh_rel(target_rel)
                        else f"/opt/dsh/{_remap_dsh_rel(target_rel, pnpm_map)}"
                    )
                except ValueError:
                    target_arc = (
                        None
                        if is_hoist_bucket
                        else _resolve_target_arc(target_real, root_resolved, ext_map, pnpm_map)
                    )
                if target_arc:
                    _add_symlink(tar, f"{arc_dir}/{f}", posixpath.relpath(target_arc, f"/{arc_dir}"))
                continue
            data = fp.read_bytes()
            arc_file = f"{arc_dir}/{f}"
            data, patched = _patch_dsh_file_bytes(arc_file, data)
            if patched:
                patched_pm += 1
            is_exec = (
                "/node_modules/.bin/" in f"/{child_rel}/"
                or "/bin/" in f"/{child_rel}/"
                or f.endswith(".sh")
            )
            _add_file_bytes(tar, arc_file, data, 0o755 if is_exec else 0o644)
            count += 1

    if patched_pm != 1:
        raise RuntimeError(
            f"Expected to patch 1 dsh-plugin-manager/lib/index.js file, patched {patched_pm}"
        )

    count += _pack_missing_repo_peers(
        tar,
        dsh_root,
        pathlib.Path(r"f:\Gemini-workspace\仓颉\dsh-cangjie"),
        ext_map,
        root_resolved,
        pnpm_map,
    )
    count += _pack_external_dirs(tar, ext_map, root_resolved, pnpm_map)

    def _resolve_pnpm_key(prefix: str) -> str:
        matches = [k for k in pnpm_map if k == prefix or k.startswith(prefix + "_")]
        if len(matches) != 1:
            raise RuntimeError(f"Expected exactly 1 pnpm dir matching {prefix!r}, found {matches}")
        return pnpm_map[matches[0]]

    # Inject ARM64 Linux koffi + ripgrep native binaries
    koffi_dir = _resolve_pnpm_key("koffi@3.1.1")
    koffi_base = f"opt/dsh/node_modules/.pnpm/{koffi_dir}/node_modules/@koromix/koffi-linux-arm64"
    _inject_npm_tgz(
        tar,
        cache_dir / "koffi-linux-arm64-3.1.1.tgz",
        koffi_base,
        skip_prefixes=("musl_arm64/",),
        exec_suffixes=(".node",),
    )
    rg_dir = _resolve_pnpm_key("@vscode+ripgrep@1.18.0")
    rg_base = f"opt/dsh/node_modules/.pnpm/{rg_dir}/node_modules/@vscode/ripgrep-linux-arm64"
    _inject_npm_tgz(
        tar,
        cache_dir / "ripgrep-linux-arm64-1.18.0.tgz",
        rg_base,
        skip_prefixes=(),
        exec_suffixes=("bin/rg",),
    )
    nab_dir = _resolve_pnpm_key("node-addon-require-builtin@0.1.10")
    nab_base = f"opt/dsh/node_modules/.pnpm/{nab_dir}/node_modules/node-addon-require-builtin-linux-arm64-gnu"
    _inject_npm_tgz(
        tar,
        cache_dir / "node-addon-require-builtin-linux-arm64-gnu-0.1.10.tgz",
        nab_base,
        skip_prefixes=(),
        exec_suffixes=(".node",),
    )
    _add_symlink(
        tar,
        "opt/dsh/node_modules/.pnpm/node_modules/node-addon-require-builtin-linux-arm64-gnu",
        posixpath.relpath(f"/{nab_base}", "/opt/dsh/node_modules/.pnpm/node_modules"),
    )
    _add_symlink(
        tar,
        "opt/dsh/node_modules/node-addon-require-builtin-linux-arm64-gnu",
        posixpath.relpath(f"/{nab_base}", "/opt/dsh/node_modules"),
    )
    return count


def _inject_npm_tgz(
    tar: tarfile.TarFile,
    tgz_path: pathlib.Path,
    dest_prefix: str,
    skip_prefixes: tuple[str, ...],
    exec_suffixes: tuple[str, ...],
) -> None:
    created_dirs: set[str] = set()
    parts = dest_prefix.split("/")
    for i in range(1, len(parts) + 1):
        d = "/".join(parts[:i])
        if d not in created_dirs and d not in ("opt", "opt/dsh"):
            _add_dir(tar, d, 0o755)
            created_dirs.add(d)
    with tarfile.open(tgz_path, "r:gz") as tf:
        for m in tf.getmembers():
            if not m.name.startswith("package/"):
                continue
            inner = posixpath.normpath(m.name[len("package/"):])
            if not inner or inner == "." or inner.startswith(("/", "../")) or inner == ".." or inner.startswith(skip_prefixes):
                continue
            arc = f"{dest_prefix}/{inner}"
            if m.isdir():
                if arc not in created_dirs:
                    _add_dir(tar, arc, 0o755)
                    created_dirs.add(arc)
            elif m.isreg():
                fobj = tf.extractfile(m)
                if fobj is None:
                    continue
                parent = posixpath.dirname(arc)
                ancestors = parent.split("/")
                for i in range(1, len(ancestors) + 1):
                    anc = "/".join(ancestors[:i])
                    if anc not in created_dirs and anc not in ("opt", "opt/dsh"):
                        _add_dir(tar, anc, 0o755)
                        created_dirs.add(anc)
                data = fobj.read()
                mode = 0o755 if inner.endswith(exec_suffixes) else 0o644
                _add_file_bytes(tar, arc, data, mode)


def build_backends_tarball() -> None:
    cache_dir = pathlib.Path(r"F:\DevTools\proot-cache")
    plotpilot_dir = pathlib.Path(r"f:\Gemini-workspace\仓颉\plotpilot-kernel")
    dsh_deploy_dir = cache_dir / "dsh-deploy"
    scripts_dir = pathlib.Path(__file__).resolve().parent
    out_tgz = cache_dir / "cangjie-backends.tar.gz"
    asset_cjbin = pathlib.Path(
        r"f:\Gemini-workspace\仓颉\app\android\app\src\main\assets\runtime\cangjie-backends.cjbin"
    )
    with tarfile.open(out_tgz, "w:gz", compresslevel=6) as tar:
        _add_dir(tar, "opt", 0o755)
        pp_files = _pack_plotpilot(tar, plotpilot_dir)
        dsh_files = _pack_dsh(tar, dsh_deploy_dir, cache_dir)
        helper_files = _pack_cangjie_helpers(tar, scripts_dir)
    import shutil

    asset_cjbin.parent.mkdir(parents=True, exist_ok=True)
    tmp_cjbin = asset_cjbin.with_suffix(".cjbin.tmp")
    shutil.copyfile(out_tgz, tmp_cjbin)
    os.replace(tmp_cjbin, asset_cjbin)
    size_mb = out_tgz.stat().st_size / 1024 / 1024
    print(
        f"Built {out_tgz} & synced {asset_cjbin}: {size_mb:.2f} MB "
        f"(plotpilot_files={pp_files}, dsh_files={dsh_files}, helper_files={helper_files})"
    )


if __name__ == "__main__":
    build_backends_tarball()
