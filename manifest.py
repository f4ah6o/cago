#!/usr/bin/env python3
"""Build small C++ executables with a single enforced style."""

import re
import sys
import tomllib
from pathlib import Path

SOURCES = {".cpp", ".cc", ".cxx"}
HEADERS = {".h", ".hpp", ".hxx", ".hh", ".inl"}



def validate(name):
    if not isinstance(name, str) or not re.fullmatch(r"[A-Za-z][A-Za-z0-9_-]*", name):
        raise ValueError("expected a simple package name")


def init(root, name):
    validate(name)
    files = {
        "Cago.toml": f'[package]\nname = "{name}"\nedition = "c++20"\n',
        "src/main.cpp": '#include <cstdio>\n\nint main() { std::puts("Hello, Cago!"); }\n',
    }
    if any((root / path).exists() for path in files):
        raise ValueError("manifest or entry point already exists")
    for path, contents in files.items():
        dest = root / path
        dest.parent.mkdir(parents=True, exist_ok=True)
        with dest.open("x") as stream:
            stream.write(contents)
    if not (root / ".gitignore").exists():
        with (root / ".gitignore").open("x") as stream:
            stream.write("/target/\n")


def project():
    visited = set()
    active = set()
    roots = []
    includes = []
    names = {}

    def visit(root, expected=None):
        key = root.resolve(strict=True)
        if not key.is_relative_to(Path.cwd()):
            raise ValueError("dependency outside project")
        if key in active:
            raise ValueError(f"dependency cycle at {root}")
        with (root / "Cago.toml").open("rb") as stream:
            doc = tomllib.load(stream)
        pkg = doc["package"]
        if set(doc) - {"package", "dependencies"} or set(pkg) != {"name", "edition"}:
            raise ValueError(f"unknown manifest fields in {root}")
        name = pkg["name"]
        validate(name)
        if expected and expected != name:
            raise ValueError(f"expected dependency {expected}, found {name}")
        if names.setdefault(name, key) != key:
            raise ValueError(f"ambiguous dependency {name}")
        if key in visited:
            return
        edition = pkg["edition"]
        if edition not in ("c++17", "c++20", "c++23"):
            raise ValueError("unsupported C++ edition")
        if expected and edition != roots[0][1]:
            raise ValueError("dependencies must use the root edition")
        active.add(key)
        roots.append((root, edition, name))
        includes.append(str(root / "include"))
        for dep, spec in sorted(doc.get("dependencies", {}).items()):
            validate(dep)
            if not isinstance(spec, dict) or set(spec) != {"path"}:
                raise ValueError("expected a path dependency")
            path = spec["path"]
            if not re.fullmatch(r"[A-Za-z0-9_./-]+", path) or path.startswith(("/", "-")):
                raise ValueError("expected a relative path")
            visit(root / path, dep)
        active.remove(key)
        visited.add(key)

    visit(Path("."))
    print(roots[0][2], roots[0][1])
    for inc in includes:
        print("include", inc)
    for index, (root, _, name) in enumerate(roots):
        for kind in (["src", "include"] if index else ["src", "include", "tests", "examples"]):
            folder = root / kind
            if folder.is_symlink():
                raise ValueError(f"symlink: {folder}")
            for path in sorted(folder.rglob("*")):
                if path.is_symlink():
                    raise ValueError(f"symlink: {path}")
                if not path.is_file() or path.suffix not in SOURCES | HEADERS:
                    continue
                if not re.fullmatch(r"[A-Za-z0-9_./-]+", str(path)):
                    raise ValueError(f"unsupported path: {path}")
                if re.search(r"NOLINT|clang-format\s+off|#\s*pragma\s+(?:GCC|clang)\s+diagnostic\s+ignored", path.read_text()):
                    raise ValueError(f"{path}: inline suppression forbidden")
                role = "header" if path.suffix in HEADERS else ("examples" if kind == "include" else kind)
                if role == "src" and path.stem == "main":
                    if index:
                        raise ValueError(f"library entry point: {path}")
                    role = "main"
                print(role, path)


try:
    if sys.argv[1] == "new":
        validate(sys.argv[2])
        Path(sys.argv[2]).mkdir()
        init(Path(sys.argv[2]), sys.argv[2])
    elif sys.argv[1] == "init":
        if Path("src").is_symlink():
            raise ValueError("symlink: src")
        init(Path.cwd(), Path.cwd().name)
    else:
        project()
except (ValueError, OSError, KeyError, TypeError, AttributeError) as error:
    sys.exit(f"cago: {error}")
