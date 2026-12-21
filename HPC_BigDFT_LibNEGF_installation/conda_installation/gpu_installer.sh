#!/usr/bin/env bash

set -Eeuo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
LOG_FILE="$ROOT/gpu_installer.log"
exec > >(tee -a "$LOG_FILE") 2>&1

die() {
    printf 'ERROR: %s\n' "$*" >&2
    exit 1
}

log() {
    printf '\n[%s] %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$*"
}

[[ -f "$ROOT/bigdft_env.sh" ]] ||
    die "Environment file not found: $ROOT/bigdft_env.sh"
source "$ROOT/bigdft_env.sh" ||
    die "Could not load the BigDFT Conda environment."

LIBNEGF_ROOT="$ROOT/libnegf"
LIBNEGF_BUILD_SRC="$LIBNEGF_BUILD/src"
BIGDFT_BRANCH="libnegf"
JOBS="${JOBS:-4}"
export JOBS

for command_name in git cmake python3 mpicc mpicxx mpifort fypp nvcc; do
    command -v "$command_name" >/dev/null 2>&1 ||
        die "'$command_name' is required. Activate the bigdft Conda environment and install/expose the WSL CUDA toolkit."
done

for cuda_header in cublas_v2.h cusolverDn.h; do
    [[ -f "$CUDA_INCLUDE_DIR/$cuda_header" ]] ||
        die "CUDA development header $cuda_header is missing; install with: conda install -n bigdft -c conda-forge libcublas-dev=13.11.0.59 libcusolver-dev=12.4.2.4"
done

[[ -f "$OPENBLAS_LIB/libopenblas.so" ||
   -f "$OPENBLAS_LIB/libopenblas.a" ]] ||
    die "OpenBLAS was not found under $OPENBLAS_LIB."

CUDA_CMAKE_ARGS=()
for cuda_library in cublas cublasLt cusparse cusolver; do
    CUDA_LIBRARY_FILE="$(
        find "$CUDA_LIB_DIR" -maxdepth 1 \( -type f -o -type l \) \
            -name "lib${cuda_library}.so*" -print -quit
    )"
    [[ -n "$CUDA_LIBRARY_FILE" ]] ||
        die "CUDA library lib${cuda_library}.so was not found in $CUDA_LIB_DIR; install the matching CUDA 13.5 cuBLAS/cuSOLVER packages."
    CUDA_CMAKE_ARGS+=("-DCUDA_${cuda_library}_LIBRARY=$CUDA_LIBRARY_FILE")
done

printf 'Build root: %s\n' "$ROOT"
printf 'Conda prefix: %s\n' "$CONDA_PREFIX"
printf 'GPU build log: %s\n' "$LOG_FILE"

clone_if_missing() {
    local url="$1"
    local destination="$2"

    if [[ -d "$destination/.git" ]]; then
        printf 'Using existing clone: %s\n' "$destination"
    elif [[ -e "$destination" ]]; then
        die "$destination exists but is not a Git clone; inspect it before proceeding."
    else
        git clone "$url" "$destination"
    fi
}

clone_if_missing \
    "https://github.com/libnegf/libnegf.git" \
    "$LIBNEGF_ROOT"

if [[ -d "$BIGDFT_ROOT/src/.git" ]]; then
    BIGDFT_SOURCE="$BIGDFT_ROOT/src"
elif [[ -d "$BIGDFT_ROOT/.git" ]]; then
    REORG_DIR="$ROOT/.bigdft-suite-reorg"
    [[ ! -e "$REORG_DIR" ]] ||
        die "Temporary reorganization path already exists: $REORG_DIR"
    mv "$BIGDFT_ROOT" "$REORG_DIR"
    if ! mkdir -p "$BIGDFT_ROOT"; then
        mv "$REORG_DIR" "$BIGDFT_ROOT"
        die "Could not create the BigDFT suite container directory."
    fi
    if ! mv "$REORG_DIR" "$BIGDFT_ROOT/src"; then
        rmdir "$BIGDFT_ROOT"
        mv "$REORG_DIR" "$BIGDFT_ROOT"
        die "Could not move the BigDFT clone to $BIGDFT_ROOT/src."
    fi
    BIGDFT_SOURCE="$BIGDFT_ROOT/src"
    printf 'Moved existing BigDFT clone to: %s\n' "$BIGDFT_SOURCE"
elif [[ ! -e "$BIGDFT_ROOT" ]]; then
    mkdir -p "$BIGDFT_ROOT"
    git clone "https://gitlab.com/l_sim/bigdft-suite.git" "$BIGDFT_ROOT/src"
    BIGDFT_SOURCE="$BIGDFT_ROOT/src"
elif [[ -d "$BIGDFT_ROOT" && ! -e "$BIGDFT_ROOT/src" ]]; then
    git clone "https://gitlab.com/l_sim/bigdft-suite.git" "$BIGDFT_ROOT/src"
    BIGDFT_SOURCE="$BIGDFT_ROOT/src"
else
    die "$BIGDFT_ROOT/src exists but is not the expected BigDFT Git clone."
fi

git -C "$BIGDFT_SOURCE" fetch origin

CURRENT_BRANCH="$(git -C "$BIGDFT_SOURCE" branch --show-current)"
if [[ "$CURRENT_BRANCH" != "$BIGDFT_BRANCH" ]]; then
    if [[ -n "$(git -C "$BIGDFT_SOURCE" status --porcelain)" ]]; then
        die "BigDFT has uncommitted changes on branch '$CURRENT_BRANCH'; commit or stash them before switching branches."
    fi

    git -C "$BIGDFT_SOURCE" show-ref --verify --quiet \
        "refs/remotes/origin/$BIGDFT_BRANCH" ||
        die "Remote branch origin/$BIGDFT_BRANCH was not found."

    if git -C "$BIGDFT_SOURCE" show-ref --verify --quiet \
        "refs/heads/$BIGDFT_BRANCH"; then
        git -C "$BIGDFT_SOURCE" switch "$BIGDFT_BRANCH"
    else
        git -C "$BIGDFT_SOURCE" switch --track -c "$BIGDFT_BRANCH" \
            "origin/$BIGDFT_BRANCH"
    fi
fi

[[ -f "$BIGDFT_SOURCE/Installer.py" ]] ||
    die "Installer.py was not found in $BIGDFT_SOURCE."
[[ -f "$BIGDFT_SOURCE/chess/bigpoly/bigpoly_negf.f90" ]] ||
    die "The selected BigDFT branch does not contain the libNEGF integration source."

python3 - "$LIBNEGF_ROOT/config.cmake" <<'PY'
from pathlib import Path
import sys

path = Path(sys.argv[1])
content = path.read_text()
disabled = 'option(WITH_TRANSPORT_GPU "Whether CUDA should be used" FALSE)'
enabled = 'option(WITH_TRANSPORT_GPU "Whether CUDA should be used" TRUE)'

if content.count(disabled) == 1:
    content = content.replace(disabled, enabled, 1)
elif content.count(enabled) != 1:
    raise SystemExit(f"Unexpected WITH_TRANSPORT_GPU option in {path}")

path.write_text(content)
print(f"GPU default enabled in {path}")
PY

cmake -S "$LIBNEGF_ROOT" -B "$LIBNEGF_BUILD" \
    -DCMAKE_BUILD_TYPE=Release \
    -DCMAKE_INSTALL_PREFIX="$LIBNEGF_INSTALL" \
    -DCMAKE_INSTALL_LIBDIR=lib \
    -DWITH_MPI=ON \
    -DWITH_OMP=ON \
    -DWITH_TRANSPORT_GPU=ON \
    "${CUDA_CMAKE_ARGS[@]}" \
    -DBUILD_TESTING=OFF \
    -DBLAS_LIBRARY=openblas \
    -DBLAS_LIBRARY_DIR="$OPENBLAS_LIB" \
    -DLAPACK_LIBRARY=openblas \
    -DLAPACK_LIBRARY_DIR="$OPENBLAS_LIB"

grep -q '^WITH_TRANSPORT_GPU:BOOL=ON$' "$LIBNEGF_BUILD/CMakeCache.txt" ||
    die "CMake did not enable the libNEGF GPU implementation."

cmake --build "$LIBNEGF_BUILD" --parallel "$JOBS"
cmake --install "$LIBNEGF_BUILD"

[[ -f "$LIBNEGF_BUILD_SRC/libnegf.a" ]] ||
    die "The libNEGF build archive was not produced."
[[ -f "$LIBNEGF_LIB_DIR/libnegf.a" ]] ||
    die "The installed libNEGF archive was not found under $LIBNEGF_LIB_DIR."
[[ -f "$LIBNEGF_LIB_DIR/libmpifx.a" ]] ||
    die "The installed MpiFx archive was not found under $LIBNEGF_LIB_DIR."

LIBNEGF_MOD_FILE="$(find "$LIBNEGF_INSTALL/include" -type f -iname 'libnegf.mod' -print -quit)"
[[ -n "$LIBNEGF_MOD_FILE" ]] ||
    die "The installed libNEGF Fortran module was not found."
MPIFX_MOD_FILE="$(find "$LIBNEGF_INSTALL/include" -type f -iname '*mpifx*.mod' -print -quit)"
[[ -n "$MPIFX_MOD_FILE" ]] ||
    die "The installed MpiFx Fortran module was not found."

export BIGDFT_CORE_MAKEFILE="$BIGDFT_SOURCE/bigdft/src/Makefile.am"
export WRAPPERS_MAKEFILE="$BIGDFT_SOURCE/bigdft/tests/libs/wrappers/Makefile.am"
export BIGPOLY_MAKEFILE="$BIGDFT_SOURCE/chess/bigpoly/Makefile.am"
export BIGDFT_INPUT_YAML="$BIGDFT_SOURCE/bigdft/src/input_variables_definition.yaml"
export LIBNEGF_LIB_DIR
export LIBNEGF_MOD_DIR="$LIBNEGF_INSTALL/include/modfiles"
export MPIFX_MOD_DIR="$LIBNEGF_INSTALL/include/mpifx/modfiles"

for source_file in \
    "$BIGDFT_CORE_MAKEFILE" \
    "$WRAPPERS_MAKEFILE" \
    "$BIGPOLY_MAKEFILE" \
    "$BIGDFT_INPUT_YAML"
do
    [[ -f "$source_file" ]] || die "Required BigDFT source file not found: $source_file"
done

python3 <<'PY'
import os
import re
from pathlib import Path

BACKSLASH = chr(92)


def line_parts(line):
    if line.endswith("\r\n"):
        return line[:-2], "\r\n"
    if line.endswith("\n"):
        return line[:-1], "\n"
    return line, ""


def extend_make_assignment(content, path, pattern, expected, required, flags):
    lines = content.splitlines(keepends=True)
    starts = [
        i for i, line in enumerate(lines)
        if pattern.match(line_parts(line)[0])
    ]
    if len(starts) != expected:
        raise RuntimeError(
            f"Expected {expected} assignments in {path}, found {len(starts)}"
        )

    for start in reversed(starts):
        end = start
        while line_parts(lines[end])[0].rstrip().endswith(BACKSLASH):
            end += 1
            if end >= len(lines):
                raise RuntimeError(f"Incomplete Makefile continuation in {path}")

        block = "".join(lines[start:end + 1])
        for token in required:
            if token not in block:
                raise RuntimeError(f"Unexpected assignment in {path}; missing {token}")

        present = [flag in block for flag in flags]
        if all(present):
            continue
        if any(present):
            raise RuntimeError(f"Partially patched assignment in {path}; inspect it manually")

        body, newline = line_parts(lines[end])
        newline = newline or "\n"
        if not body.rstrip().endswith(BACKSLASH):
            lines[end] = body.rstrip() + " " + BACKSLASH + newline

        additions = []
        for i, flag in enumerate(flags):
            continuation = " " + BACKSLASH if i < len(flags) - 1 else ""
            additions.append(f"       {flag}{continuation}{newline}")
        lines[end + 1:end + 1] = additions

    return "".join(lines)


def set_bigpoly_module_paths(content, path, module_dirs):
    if "bigpoly_negf.f90" not in content:
        raise RuntimeError(f"{path} does not contain the expected BigPoly libNEGF source")

    begin = "# BEGIN LIBNEGF MODULE INCLUDE PATHS"
    end = "# END LIBNEGF MODULE INCLUDE PATHS"
    if content.count(begin) != content.count(end) or content.count(begin) > 1:
        raise RuntimeError(f"Incomplete or duplicated module-path markers in {path}")

    if content.count(begin) == 1:
        marker_pattern = re.compile(
            rf"(?ms)^{re.escape(begin)}\r?\n.*?^{re.escape(end)}\r?\n?"
        )
        content, count = marker_pattern.subn("", content)
        if count != 1:
            raise RuntimeError(f"Could not replace the module-path block in {path}")

    block = (
        f"{begin}\n"
        f"AM_FCFLAGS += -I{module_dirs[0]} -I{module_dirs[1]}\n"
        f"{end}\n"
    )
    return content.rstrip() + "\n\n" + block


def section_bounds(lines, header_index):
    header = line_parts(lines[header_index])[0]
    section_indent = len(header) - len(header.lstrip(" "))
    for index in range(header_index + 1, len(lines)):
        body = line_parts(lines[index])[0]
        stripped = body.strip()
        if not stripped or stripped.startswith("#"):
            continue
        indent = len(body) - len(body.lstrip(" "))
        if indent <= section_indent:
            return header_index + 1, index
    return header_index + 1, len(lines)


def direct_keys(lines, start, end, key, indent):
    key_pattern = re.compile(rf"^{re.escape(' ' * indent)}{re.escape(key)}:")
    return [
        i for i in range(start, end)
        if key_pattern.match(line_parts(lines[i])[0])
    ]


def add_mo_entries(content, path):
    lines = content.splitlines(keepends=True)
    bodies = [line_parts(line)[0] for line in lines]

    ni_basis = "    Ni: { nbasis: 10, rloc: 8.0 }"
    basis_matches = [i for i, body in enumerate(bodies) if body == ni_basis]
    if len(basis_matches) != 1:
        raise RuntimeError(
            f"Expected one Ni basis entry in {path}, found {len(basis_matches)}"
        )

    ni_basis_index = basis_matches[0]
    basis_headers = [
        i for i, body in enumerate(bodies[:ni_basis_index])
        if body == "  lin_basis_params:"
    ]
    if not basis_headers:
        raise RuntimeError(f"Could not find lin_basis_params in {path}")
    basis_start, basis_end = section_bounds(lines, basis_headers[-1])
    if not basis_start <= ni_basis_index < basis_end:
        raise RuntimeError(f"Ni basis entry is outside the expected section in {path}")

    mo_basis = "    Mo: { nbasis: 13, rloc: 7.5 }"
    existing_basis_mo = direct_keys(lines, basis_start, basis_end, "Mo", 4)
    if existing_basis_mo:
        if len(existing_basis_mo) != 1 or bodies[existing_basis_mo[0]] != mo_basis:
            raise RuntimeError(f"Unexpected or duplicate Mo basis entry in {path}")
    else:
        _, newline = line_parts(lines[ni_basis_index])
        lines.insert(ni_basis_index + 1, mo_basis + (newline or "\n"))

    bodies = [line_parts(line)[0] for line in lines]
    occupation_anchor = [
        "  ig_occupation:",
        "    Fe:",
        "      3s: 2.0",
        "      3p: 6.0",
    ]
    anchor_matches = [
        i for i in range(len(bodies) - len(occupation_anchor) + 1)
        if bodies[i:i + len(occupation_anchor)] == occupation_anchor
    ]
    if len(anchor_matches) != 1:
        raise RuntimeError(
            f"Expected one ig_occupation/Fe anchor in {path}, found {len(anchor_matches)}"
        )

    occ_start, occ_end = section_bounds(lines, anchor_matches[0])
    ni_occupation = [
        "    Ni:",
        "      3s: 2.0",
        "      3p: 6.0",
        "      3d: 8.0",
        "      4s: 2.0",
    ]
    bodies = [line_parts(line)[0] for line in lines]
    ni_matches = [
        i for i in range(occ_start, occ_end - len(ni_occupation) + 1)
        if bodies[i:i + len(ni_occupation)] == ni_occupation
    ]
    if len(ni_matches) != 1:
        raise RuntimeError(
            f"Expected one Ni occupation block in {path}, found {len(ni_matches)}"
        )

    mo_occupation = [
        "    Mo:",
        "      4s: 2.0",
        "      4p: 6.0",
        "      4d: 5.0",
        "      5s: 1.0",
        "      5p: 0.0",
    ]
    bodies = [line_parts(line)[0] for line in lines]
    mo_matches = [
        i for i in range(occ_start, occ_end - len(mo_occupation) + 1)
        if bodies[i:i + len(mo_occupation)] == mo_occupation
    ]
    mo_keys = direct_keys(lines, occ_start, occ_end, "Mo", 4)
    if mo_matches:
        if len(mo_matches) != 1 or len(mo_keys) != 1:
            raise RuntimeError(f"Duplicate Mo occupation entries in {path}")
    elif mo_keys:
        raise RuntimeError(f"Unexpected Mo occupation entry in {path}")
    else:
        insert_at = ni_matches[0] + len(ni_occupation)
        _, newline = line_parts(lines[ni_matches[0]])
        newline = newline or "\n"
        lines[insert_at:insert_at] = [entry + newline for entry in mo_occupation]

    return "".join(lines)


core_path = Path(os.environ["BIGDFT_CORE_MAKEFILE"])
wrappers_path = Path(os.environ["WRAPPERS_MAKEFILE"])
bigpoly_path = Path(os.environ["BIGPOLY_MAKEFILE"])
yaml_path = Path(os.environ["BIGDFT_INPUT_YAML"])

link_flags = [
    f"-L{os.environ['LIBNEGF_LIB_DIR']}",
    "-lnegf",
    "-lmpifx",
]

updates = {}
updates[core_path] = extend_make_assignment(
    core_path.read_text(),
    core_path,
    re.compile(r"^\s*bigdft_deps\s*\+=\s*@LIB_BIGDFT_DEPS@(?:\s|$)"),
    expected=2,
    required=["@LIB_BIGDFT_DEPS@"],
    flags=link_flags,
)
updates[wrappers_path] = extend_make_assignment(
    wrappers_path.read_text(),
    wrappers_path,
    re.compile(r"^\s*projection_LDADD\s*="),
    expected=1,
    required=["$(bigdft_library)", "@LIB_FUTILE_LIBS@", "@LIB_PSOLVER_LIBS@"],
    flags=link_flags,
)
updates[bigpoly_path] = set_bigpoly_module_paths(
    bigpoly_path.read_text(),
    bigpoly_path,
    [os.environ["LIBNEGF_MOD_DIR"], os.environ["MPIFX_MOD_DIR"]],
)
updates[yaml_path] = add_mo_entries(yaml_path.read_text(), yaml_path)

for path, content in updates.items():
    if content != path.read_text():
        path.write_text(content)
        print(f"Updated {path}")
    else:
        print(f"Already configured: {path}")
PY

printf '\nlibNEGF GPU build and BigDFT source configuration completed.\n'
printf 'libNEGF installed at: %s\n' "$LIBNEGF_INSTALL"
printf 'BigDFT source branch: %s\n' "$(git -C "$BIGDFT_SOURCE" branch --show-current)"

BIGDFT_BUILD_RC="$BIGDFT_BUILD/gpu-conda.jhbuildrc"
mkdir -p "$BIGDFT_BUILD"
cat > "$BIGDFT_BUILD_RC" <<'PY'
import os
import shlex

moduleset = 'suite'
modules = ['bigdft']
skip = ['spglib', 'PyYAML', 'libyaml']
prefix = os.environ['BIGDFT_INSTALL']
checkoutroot = os.path.join(os.environ['BIGDFT_BUILD'], 'checkout')
buildroot = os.path.join(os.environ['BIGDFT_BUILD'], 'build')
top_builddir = os.path.join(prefix, '_jhbuild')
tarballdir = os.path.join(os.environ['BIGDFT_BUILD'], 'downloads')
jobs = int(os.environ.get('JOBS', '4'))
interact = False
exit_on_error = True
quiet_mode = False

_common_flags = {
    'CC': os.environ['CC'],
    'CXX': os.environ['CXX'],
    'FC': os.environ['FC'],
    'CFLAGS': os.environ['CFLAGS'],
    'CXXFLAGS': os.environ['CXXFLAGS'],
    'CPPFLAGS': os.environ['CPPFLAGS'],
    'FCFLAGS': os.environ['FCFLAGS'],
    'LDFLAGS': os.environ['LDFLAGS'],
    'LIBS': os.environ['LIBS'],
}
autogenargs = ' '.join(
    shlex.quote(f'{name}={value}')
    for name, value in _common_flags.items()
)

module_autogenargs = {}
for _module in ('futile', 'atlab', 'psolver', 'chess'):
    module_autogenargs[_module] = '--with-ext-linalg=-lopenblas'
module_autogenargs['bigdft'] = (
    os.environ['BIGDFT_CONFIGURE_FLAGS']
    + ' --with-yaml-path='
    + shlex.quote(os.environ['CONDA_PREFIX'])
)
PY

cd "$BIGDFT_BUILD"

log "Running BigDFT autogen (auto-answer yes, as in real_installer.sh)"
python3 -u ../src/Installer.py autogen \
    --file "$BIGDFT_BUILD_RC" \
    --yes \
    -c "$BIGDFT_CONFIGURE_FLAGS"

log "Building BigDFT suite with $JOBS parallel jobs"
python3 -u ../src/Installer.py build \
    --file "$BIGDFT_BUILD_RC" \
    --yes \
    -c "$BIGDFT_CONFIGURE_FLAGS"

[[ -x "$BIGDFT_INSTALL/bin/bigdft" ]] ||
    die "BigDFT executable was not found at $BIGDFT_INSTALL/bin/bigdft."

log "GPU libNEGF and BigDFT suite build completed."
printf 'libNEGF installed at: %s\n' "$LIBNEGF_INSTALL"
printf 'BigDFT installed at: %s\n' "$BIGDFT_INSTALL"
printf 'Build output log: %s\n' "$LOG_FILE"
