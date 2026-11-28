# Task runner for mmreg (local and CI). `just` runs the full CI pipeline.
#
# CI calls these recipes and nothing else: every GitHub Actions job runs `just setup` and then the
# recipe named in its last step, so a failing job reproduces locally with the same command.

set windows-shell := ["powershell.exe", "-NoLogo", "-Command"]

# Tool versions, pinned here only (CI reads them from this file through the recipes)
ruff_version := "0.17.3"
msrv := "1.75"

default: ci

# Everything CI runs except the MSRV, oldest-Python and cross builds
ci: setup lint test coverage doc package-check python-wheel-test

# CI plus release builds of every target in targets.txt (needs Docker + cross)
ci-all: ci build-targets

# Installs the tools the recipes need that are missing: Rust components, cargo-llvm-cov and the
# pinned ruff (in a virtual environment under target/tools, so no system Python is changed)
[unix]
setup: _ruff
    rustup component add rustfmt clippy llvm-tools-preview
    command -v cargo-llvm-cov >/dev/null || cargo install cargo-llvm-cov --locked

[windows]
setup: _ruff
    rustup component add rustfmt clippy llvm-tools-preview
    if (-not (Get-Command cargo-llvm-cov -ErrorAction SilentlyContinue)) { cargo install cargo-llvm-cov --locked; if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE } }

# `cross` for `build-targets` and `dist` (also needs Docker)
[unix]
setup-cross:
    command -v cross >/dev/null || cargo install cross --git https://github.com/cross-rs/cross

# ruff {{ruff_version}} in target/tools/ruff, (re)created when missing or another version
[unix]
_ruff:
    #!/usr/bin/env bash
    set -euo pipefail
    venv=target/tools/ruff
    if [ "$("$venv/bin/ruff" --version 2>/dev/null || true)" != "ruff {{ruff_version}}" ]; then
        rm -rf "$venv"
        python3 -m venv "$venv" || { echo "setup: python3 -m venv failed: install Python's venv module (Debian/Ubuntu: sudo apt install python3-venv)" >&2; exit 1; }
        "$venv/bin/python" -m pip install --quiet "ruff=={{ruff_version}}"
    fi

[windows]
_ruff:
    $venv = "target/tools/ruff"; $ruff = "$venv/Scripts/ruff.exe"; $have = if (Test-Path $ruff) { & $ruff --version } else { "" }; if ($have -ne "ruff {{ruff_version}}") { if (Test-Path $venv) { Remove-Item -Recurse -Force $venv }; python -m venv $venv; & "$venv/Scripts/python.exe" -m pip install --quiet "ruff=={{ruff_version}}"; if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE } }

fmt:
    cargo fmt --all

fmt-check:
    cargo fmt --all -- --check

# Lint the minimal (`--no-default-features`), default and full (`--all-features`) builds, plus the
# C ABI crate (bindings/c)
clippy:
    cargo clippy --all-targets --no-default-features -- -D warnings
    cargo clippy --all-targets -- -D warnings
    cargo clippy --workspace --all-targets --all-features -- -D warnings

lint: fmt-check clippy lint-python

# Lint and format check of the Python package with the pinned ruff (rules in bindings/python/pyproject.toml)
[unix]
lint-python: _ruff
    target/tools/ruff/bin/ruff check bindings/python
    target/tools/ruff/bin/ruff format --check bindings/python

[windows]
lint-python: _ruff
    target/tools/ruff/Scripts/ruff.exe check bindings/python; if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
    target/tools/ruff/Scripts/ruff.exe format --check bindings/python

# The Python package from the source tree, loading target/debug/libmmreg.so
py_env := "MMREG_LIB_PATH=target/debug/libmmreg.so PYTHONPATH=bindings/python"

# Unit and doc tests for the minimal, default and full builds, and the C ABI crate, then the Python
# tests and the examples. The C interop tests compile bindings/c/examples/*.c against
# target/debug/libmmreg.a, and fail instead of skipping when `cc` or `libmmreg.a` is missing.
[unix]
test: && test-python examples
    cargo test --no-default-features
    cargo test
    cargo build -p mmreg-capi
    MMREG_REQUIRE_C_TESTS=1 cargo test --workspace --all-features

# The C interop test and the Python binding are Unix-only, so Windows needs no MMREG_REQUIRE_C_TESTS
[windows]
test: && examples
    cargo test --no-default-features
    cargo test
    cargo test --workspace --all-features

# Python binding tests against target/debug/libmmreg.so, with `python3` or the interpreter given
[unix]
test-python python="python3":
    cargo build -p mmreg-capi
    {{py_env}} {{python}} -W error -m unittest discover -s bindings/python/tests -v

# Python binding tests on Python 3.8, the oldest version `requires-python` allows (needs `uv`)
[unix]
test-python-oldest:
    uv python install 3.8
    {{just_executable()}} test-python "$(uv python find 3.8)"

# Tests on the minimum supported Rust ({{msrv}}, the Rust of Yocto 5.0 "scarthgap") with the
# committed Cargo.lock
msrv:
    rustup toolchain install {{msrv}} --profile minimal
    cargo +{{msrv}} test --locked --no-default-features
    cargo +{{msrv}} test --locked --all-features
    cargo +{{msrv}} test --locked -p mmreg-capi
    cargo +{{msrv}} test --locked -p mmreg-capi --all-features

# Runs the mock-device examples and validates the example block and instance files. The hardware
# examples (`uio_irq`) are only compiled: `cargo test` builds examples/*.rs and the C interop test
# bindings/c/examples/*.c.
[unix]
examples:
    cargo run --quiet --example mock_quickstart
    cargo run --quiet --example named_registers
    cargo run --quiet --example shared_device
    cargo build -p mmreg-capi
    {{py_env}} python3 bindings/python/examples/quickstart.py
    {{py_env}} python3 bindings/python/examples/by_name.py
    PYTHONPATH=bindings/python python3 -m mmreg check bindings/python/examples/blocks/*.json bindings/python/examples/instances/*.json
    python3 -m py_compile bindings/python/examples/uio_irq.py

[windows]
examples:
    cargo run --quiet --example mock_quickstart
    cargo run --quiet --example named_registers
    cargo run --quiet --example shared_device

# Python wheel bundling a release libmmreg.so, in target/wheels/: `just python-wheel` for this
# machine's CPU, or `just python-wheel <triple>` for a glibc target built with `cross`
# (e.g. aarch64-unknown-linux-gnu, armv7-unknown-linux-gnueabihf, riscv64gc-unknown-linux-gnu).
[unix]
python-wheel target="":
    #!/usr/bin/env bash
    set -euo pipefail
    target="{{target}}"
    if [ -z "$target" ]; then
        cargo build --release -p mmreg-capi
        lib=target/release/libmmreg.so
        arch=$(uname -m)
    else
        case "$target" in
            *-linux-gnu*) ;;
            *) echo "python-wheel: needs a Linux glibc target (*-linux-gnu*), not $target" >&2; exit 1 ;;
        esac
        cross build --release -p mmreg-capi --target "$target"
        lib="target/$target/release/libmmreg.so"
        arch="${target%%-*}"
    fi
    case "$arch" in armv7*) arch=armv7l ;; riscv64*) arch=riscv64 ;; esac
    # Build from a staging copy so the source tree never holds a libmmreg.so for plain installs.
    stage=target/python-wheel
    rm -rf "$stage" && mkdir -p "$stage" target/wheels
    cp -R bindings/python/mmreg bindings/python/pyproject.toml bindings/python/README.md LICENSE.txt "$stage"/
    find "$stage" -name __pycache__ -prune -exec rm -rf {} +
    cp "$lib" "$stage/mmreg/libmmreg.so"
    python3 -m pip wheel --no-deps --wheel-dir target/wheels \
        --config-settings=--build-option=--plat-name=linux_$arch "$stage"

# Installs this machine's wheel into a fresh venv and runs the tests and the mock example against
# the installed package and its bundled library (no PYTHONPATH, no MMREG_LIB_PATH).
[unix]
python-wheel-test: python-wheel
    #!/usr/bin/env bash
    set -euo pipefail
    venv=target/python-venv
    rm -rf "$venv" && python3 -m venv "$venv"
    "$venv/bin/pip" install --quiet --force-reinstall target/wheels/mmreg-*-linux_$(uname -m).whl
    cd "$venv"
    env -u MMREG_LIB_PATH -u PYTHONPATH ./bin/python - <<'PY'
    import mmreg
    path = mmreg._get_lib()._name
    assert path.endswith("site-packages/mmreg/libmmreg.so"), path
    print("bundled library:", path)
    PY
    env -u MMREG_LIB_PATH -u PYTHONPATH ./bin/python -m unittest discover -s ../../bindings/python/tests
    env -u MMREG_LIB_PATH -u PYTHONPATH ./bin/python ../../bindings/python/examples/quickstart.py
    env -u MMREG_LIB_PATH -u PYTHONPATH ./bin/python ../../bindings/python/examples/by_name.py

[windows]
python-wheel-test:
    Write-Host "python-wheel-test: Linux only (libmmreg.so), skipped"

# Line coverage, failing under 80%
coverage:
    cargo llvm-cov --workspace --all-targets --all-features --fail-under-lines 80

# API docs with warnings denied (catches broken intra-doc links)
[unix]
doc:
    RUSTDOCFLAGS="-D warnings" cargo doc --workspace --no-deps

[windows]
doc:
    $env:RUSTDOCFLAGS="-D warnings"; cargo doc --workspace --no-deps

# Files that would be published to crates.io
package-check:
    cargo package --list --allow-dirty

# Release builds of every target in targets.txt with `cross`: bring-up tools, so with `debug`
[unix]
build-targets: setup-cross
    #!/usr/bin/env sh
    set -eu
    for target in $(tr -d '\r' < targets.txt | grep -v '^#' | grep -v '^$'); do
        echo "=== $target"
        cross build --release --features debug --target "$target"
    done

[windows]
build-targets:
    Get-Content targets.txt | ForEach-Object { $_.Trim() } | Where-Object { $_ -ne "" -and -not $_.StartsWith("#") } | ForEach-Object { Write-Host "=== $_"; cross build --release --features debug --target $_; if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE } }

# Checks that a release tag (`v1.4.1`) matches every version in the repository and that the
# changelog has an entry for it. The release workflow runs it before anything is published.
[unix]
release-check tag:
    #!/usr/bin/env bash
    set -euo pipefail
    version=$(sed -n 's/^version = "\(.*\)"$/\1/p' Cargo.toml | head -n 1)
    IFS=. read -r major minor patch <<< "$version"
    fail=0
    check() { grep -qF -- "$2" "$1" || { echo "release-check: $1 does not contain '$2'" >&2; fail=1; }; }
    [ "{{tag}}" = "v$version" ] || { echo "release-check: tag {{tag}} is not v$version (Cargo.toml)" >&2; fail=1; }
    check bindings/c/Cargo.toml "version = \"$version\""
    check bindings/c/mmreg.pc "Version: $version"
    check bindings/c/include/mmreg.h "#define MMREG_VERSION_MAJOR $major"
    check bindings/c/include/mmreg.h "#define MMREG_VERSION_MINOR $minor"
    check bindings/c/include/mmreg.h "#define MMREG_VERSION_PATCH $patch"
    check bindings/python/mmreg/__init__.py "__version__ = \"$version\""
    check changelog.md "* **[$version]**"
    [ "$fail" = 0 ] && echo "release-check: v$version OK"
    exit "$fail"

# Release assets in target/dist/: the CLI of every target in targets.txt (`debug` build, one
# tar.gz each), a Python wheel per glibc target, and SHA256SUMS. Needs Docker + cross.
[unix]
dist: build-targets
    #!/usr/bin/env bash
    set -euo pipefail
    version=$(sed -n 's/^version = "\(.*\)"$/\1/p' Cargo.toml | head -n 1)
    dist=target/dist
    stage=target/dist-stage
    rm -rf "$dist" "$stage" target/wheels && mkdir -p "$dist" "$stage"
    for target in $(tr -d '\r' < targets.txt | grep -v '^#' | grep -v '^$'); do
        name="mmreg-$version-$target"
        mkdir -p "$stage/$name"
        cp "target/$target/release/mmreg" README.md LICENSE.txt changelog.md "$stage/$name/"
        tar -czf "$dist/$name.tar.gz" -C "$stage" "$name"
        case "$target" in *-linux-gnu*) {{just_executable()}} python-wheel "$target" ;; esac
    done
    cp target/wheels/*.whl "$dist/"
    (cd "$dist" && sha256sum -- * > SHA256SUMS)
    ls -l "$dist"

clean:
    cargo clean
