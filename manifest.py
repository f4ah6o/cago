#!/usr/bin/env python3
"""Build small C++ executables with a single enforced style."""

import argparse
import re
import subprocess
import sys
import tempfile
import tomllib
from pathlib import Path

STYLE = "{BasedOnStyle: LLVM, ColumnLimit: 100, DisableFormat: false}"
CHECKS = "-*,clang-diagnostic-*,clang-analyzer-*,bugprone-*,performance-*,modernize-use-nullptr"
FLAGS = ["-Wall", "-Wextra", "-Wpedantic", "-Werror", "-Wshadow", "-Wconversion"]
SOURCES = {".cpp", ".cc", ".cxx"}
HEADERS = {".h", ".hpp", ".hxx", ".hh", ".inl"}


def run(*args):
    subprocess.run(args, check=True)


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


