#!/bin/bash
set -eu
moon build --target native --release
cp _build/native/release/build/native/native.exe cago
