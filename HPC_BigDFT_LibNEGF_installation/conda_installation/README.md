# BigDFT + libNEGF on WSL with Conda

This guide describes a GPU libNEGF and BigDFT build in the WSL Conda
environment. The automation script builds libNEGF, updates the BigDFT source
files, and compiles BigDFT.

## Important prerequisites

Activate the existing Conda environment before configuring either project:

```bash
conda activate bigdft
```

The environment already contains GCC/GFortran, OpenMPI, OpenBLAS, CMake,
Python, and FYPP. Use its MPI compiler wrappers (`mpicc`, `mpicxx`, and
`mpifort`) consistently for both projects.

The Conda environment has CUDA 13.5, including `nvcc` and the CUDA runtime.
The first configure attempt could not create the `CUDA::cublas` and
`CUDA::cusolver` targets required by libNEGF. The matching CUDA libraries and
development headers are provided by these Conda packages:

```bash
conda install -n bigdft -c conda-forge \
    libcublas=13.11.0.59 libcublas-dev=13.11.0.59 \
    libcusolver=12.4.2.4 libcusolver-dev=12.4.2.4
```

This transaction downloads about 773 MB, including cuSPARSE and CUDA
support libraries. Conda installs versioned CUDA library filenames without
the unversioned development symlinks CMake normally searches for, so the
script passes the resolved versioned library paths to CMake explicitly.

The BigDFT `libnegf` integration also needs NTPoly. Without it, the branch
selects a fake `bigpoly_negf` implementation that throws an error when used.
The Conda environment checked for this guide did not contain NTPoly or
libXC. The existing `bigdft-suite/rcfiles/conda.rc` skips both packages, so
do not use that rc file unchanged: either provide both dependencies in the
environment or let the BigDFT installer build them from its modulesets.

## Source layout and branch

Set the root directory:

```bash
export ROOT=/home/franc/conda_installation
mkdir -p "$ROOT"
```

Clone only repositories that are not already present:

```bash
if [[ ! -d "$ROOT/libnegf/.git" ]]; then
    git clone https://github.com/libnegf/libnegf.git "$ROOT/libnegf"
fi

if [[ ! -d "$ROOT/bigdft-suite/src/.git" ]]; then
    mkdir -p "$ROOT/bigdft-suite"
    git clone https://gitlab.com/l_sim/bigdft-suite.git "$ROOT/bigdft-suite/src"
fi
```

Use the integration branch, not `git branch libnegf` (that command creates a
branch at the current commit but does not switch to the integration branch):

```bash
export BIGDFT_SOURCE="$ROOT/bigdft-suite/src"

git -C "$BIGDFT_SOURCE" fetch origin
if git -C "$BIGDFT_SOURCE" show-ref --verify --quiet refs/heads/libnegf; then
    git -C "$BIGDFT_SOURCE" switch libnegf
else
    git -C "$BIGDFT_SOURCE" switch --track -c libnegf origin/libnegf
fi
```

The installer stores the clone in `bigdft-suite/src` and uses
`bigdft-suite/build` as the separate build and install tree. If it finds the
older layout with the Git clone directly in `bigdft-suite`, it moves that
clone into `src` while preserving its working-tree changes.

## Build GPU-enabled libNEGF and BigDFT

`libnegf/config.cmake` defaults `WITH_TRANSPORT_GPU` to `FALSE`. The script
changes that default to `TRUE` and also passes the explicit CMake option.

```bash
export CC="$(command -v mpicc)"
export CXX="$(command -v mpicxx)"
export FC="$(command -v mpifort)"

cmake -S "$ROOT/libnegf" -B "$ROOT/libnegf/build-gpu" \
    -DCMAKE_BUILD_TYPE=Release \
    -DCMAKE_INSTALL_PREFIX="$ROOT/libnegf-install-gpu" \
    -DCMAKE_INSTALL_LIBDIR=lib \
    -DWITH_MPI=ON \
    -DWITH_OMP=ON \
    -DWITH_TRANSPORT_GPU=ON \
    -DBLAS_LIBRARY=openblas \
    -DBLAS_LIBRARY_DIR="$CONDA_PREFIX/lib" \
    -DLAPACK_LIBRARY=openblas \
    -DLAPACK_LIBRARY_DIR="$CONDA_PREFIX/lib"

cmake --build "$ROOT/libnegf/build-gpu" --parallel 4
cmake --install "$ROOT/libnegf/build-gpu"
```

MPI and OpenMP remain enabled in this configuration. However, libNEGF selects
the GPU transport implementation *instead of* the CPU transport
implementation when `WITH_TRANSPORT_GPU=ON`; one build is not a runtime
CPU/GPU switch. Keep separate build and install directories for CPU and GPU
variants. For a CPU build, use different directories and set
`-DWITH_TRANSPORT_GPU=OFF`.

The project fetches/builds MpiFx when needed. CMake configuration also requires
the CUDA toolkit when GPU support is enabled. The install library directory
is set to `lib`; use that same path in the BigDFT linker settings below.

Run the installer from this directory after activating Conda and ensuring
the CUDA toolkit is available:

```bash
bash "$ROOT/gpu_installer.sh"
```

The script displays output as it runs and saves it to
`$ROOT/gpu_installer.log`. It sources `bigdft_env.sh`, builds libNEGF, then
uses BigDFT's `Installer.py` to run `autogen` followed by `build`. The
installer's `--yes` option automatically accepts the same confirmation as
the `Y` input used in `real_installer.sh`. A Conda-specific JHBuild
configuration is written under `$ROOT/bigdft-suite/build`; it leaves NTPoly and
libXC enabled so the transport integration is not replaced with the fake
BigPoly implementation.

To load the build paths in a separate shell without compiling:

```bash
source "$ROOT/bigdft_env.sh"
```

## Connect and build BigDFT

The `origin/libnegf` branch contains the BigDFT-side integration sources, but
the libNEGF linker and Fortran module paths still need to point to this build.
In `$BIGDFT_SOURCE/bigdft/src/Makefile.am`, add these libraries to both
`bigdft_deps` assignments. Use absolute paths in this Makefile:

```make
-L/home/franc/conda_installation/libnegf-install-gpu/lib -lnegf -lmpifx
```

In `$BIGDFT_SOURCE/chess/bigpoly/Makefile.am`, add the installed module
directories to `AM_FCFLAGS`:

```make
AM_FCFLAGS += -I/home/franc/conda_installation/libnegf-install-gpu/include/modfiles \
              -I/home/franc/conda_installation/libnegf-install-gpu/include/mpifx/modfiles
```

If building the projection wrapper tests, add the same library paths to
`projection_LDADD` in
`$BIGDFT_SOURCE/bigdft/tests/libs/wrappers/Makefile.am`.

Add the molybdenum basis and occupation entries to
`$BIGDFT_SOURCE/bigdft/src/input_variables_definition.yaml` only when the
calculations require the documented Mo setup.

The environment file exports the Conda MPI toolchain, BigDFT and libNEGF
paths, OpenBLAS and CUDA library paths, and compiler/linker flags. It does not
compile either program when sourced.

```bash
source "$ROOT/bigdft_env.sh"
```

Do not use the old `bigdft_env.sh` unchanged: it contains JUWELS OpenBLAS and
MKL paths. The new environment file uses the active Conda environment and
matching libNEGF installation paths.

## CPU variant and tests

To produce both variants, repeat the libNEGF configuration with
`-DWITH_TRANSPORT_GPU=OFF`, a different build directory and install prefix,
then rebuild BigDFT in its own CPU build directory with linker/module paths
pointing to that CPU installation. Do not reuse a CMake build directory or
BigDFT build directory between variants.

libNEGF tests can require Git LFS to obtain their input files. The existing
guide's hard-coded JUWELS module names, paths, and `lib64` locations should
not be copied into this WSL setup.
