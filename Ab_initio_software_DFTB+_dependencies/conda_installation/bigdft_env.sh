#!/usr/bin/env bash

# Source after activating the bigdft Conda environment.
_BDFT_ENV_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
export MAIN_DIR="$_BDFT_ENV_DIR"
export SOFT_ROOT="$MAIN_DIR"
export ROOT="$MAIN_DIR"

if [[ -z "${CONDA_PREFIX:-}" || ! -d "$CONDA_PREFIX" ]]; then
    printf 'ERROR: activate the bigdft Conda environment before sourcing this file.\n' >&2
    return 1
fi

for _compiler in mpicc mpicxx mpifort; do
    if ! command -v "$_compiler" >/dev/null 2>&1; then
        printf 'ERROR: %s is not available; check the active bigdft Conda environment.\n' "$_compiler" >&2
        return 1
    fi
done

export CC="$(command -v mpicc)"
export CXX="$(command -v mpicxx)"
export FC="$(command -v mpifort)"
export F77="$FC"
export F90="$FC"
export MPICC="$CC"
export MPIFC="$FC"

export BIGDFT_ROOT="$MAIN_DIR/bigdft-suite"
export BIGDFT_SRC="$BIGDFT_ROOT/src"
export BIGDFT_BUILD="$BIGDFT_ROOT/build"
export BIGDFT_INSTALL="$BIGDFT_BUILD/install"
export PREFIX="$BIGDFT_INSTALL"

export LIBNEGF_ROOT="$MAIN_DIR/libnegf"
export LIBNEGF_BUILD="$LIBNEGF_ROOT/build-gpu"
export LIBNEGF_INSTALL="$MAIN_DIR/libnegf-install-gpu"
export LIBNEGF_BUILD_SRC="$LIBNEGF_BUILD/src"
export LIBNEGF_LIB_DIR="$LIBNEGF_INSTALL/lib"
export LIBNEGF_MOD1="$LIBNEGF_INSTALL/include/modfiles"
export LIBNEGF_MOD2="$LIBNEGF_INSTALL/include"
export LIBNEGF_INC="$LIBNEGF_MOD1"
export MPIFX_INC="$LIBNEGF_INSTALL/include/mpifx/modfiles"
export NEGF_MPIFX_LIB="$LIBNEGF_LIB_DIR"

export OPENBLAS_ROOT="$CONDA_PREFIX"
export OPENBLAS_LIB="$CONDA_PREFIX/lib"
if [[ -d "$CONDA_PREFIX/targets/x86_64-linux/lib" ]]; then
    export CUDA_LIB_DIR="$CONDA_PREFIX/targets/x86_64-linux/lib"
else
    export CUDA_LIB_DIR="$CONDA_PREFIX/lib"
fi
if [[ -d "$CONDA_PREFIX/targets/x86_64-linux/include" ]]; then
    export CUDA_INCLUDE_DIR="$CONDA_PREFIX/targets/x86_64-linux/include"
else
    export CUDA_INCLUDE_DIR="$CONDA_PREFIX/include"
fi
export CUDA_HOME="$CONDA_PREFIX"

export CPPFLAGS="-I$LIBNEGF_INC -I$LIBNEGF_MOD2 -I$MPIFX_INC"
export CFLAGS="-O2 -fopenmp"
export CXXFLAGS="-O2 -fopenmp"
export FCFLAGS="-O2 -fopenmp -fallow-argument-mismatch -I$LIBNEGF_INC -I$LIBNEGF_MOD2 -I$MPIFX_INC"
export FFLAGS="$FCFLAGS"

export LDFLAGS="-fopenmp -L$LIBNEGF_LIB_DIR -L$OPENBLAS_LIB -L$CUDA_LIB_DIR"
export BLAS_LIBS="-lopenblas"
export LAPACK_LIBS="-lopenblas"
export LIBS="-lcudart -lcublas -lcusolver -lopenblas"
export NEGF_LIBS="-L$LIBNEGF_LIB_DIR -lnegf -lmpifx -lcudart -lcublas -lcusolver -lopenblas"
export BIGDFT_CONFIGURE_FLAGS="--enable-mpi --with-ext-linalg=-lopenblas"

for _dir in "$LIBNEGF_LIB_DIR" "$OPENBLAS_LIB" "$CUDA_LIB_DIR"; do
    case ":${LD_LIBRARY_PATH:-}:" in
        *":$_dir:"*) ;;
        *) export LD_LIBRARY_PATH="$_dir${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}" ;;
    esac
done

for _dir in "$LIBNEGF_LIB_DIR" "$OPENBLAS_LIB" "$CUDA_LIB_DIR"; do
    case ":${LIBRARY_PATH:-}:" in
        *":$_dir:"*) ;;
        *) export LIBRARY_PATH="$_dir${LIBRARY_PATH:+:$LIBRARY_PATH}" ;;
    esac
done

for _dir in "$LIBNEGF_INC" "$LIBNEGF_MOD2" "$MPIFX_INC"; do
    case ":${CPATH:-}:" in
        *":$_dir:"*) ;;
        *) export CPATH="$_dir${CPATH:+:$CPATH}" ;;
    esac
done

export PKG_CONFIG_PATH="$LIBNEGF_LIB_DIR/pkgconfig${PKG_CONFIG_PATH:+:$PKG_CONFIG_PATH}"

printf 'BigDFT Conda environment loaded\n'
printf 'MAIN_DIR=%s\n' "$MAIN_DIR"
printf 'CONDA_PREFIX=%s\n' "$CONDA_PREFIX"
printf 'BIGDFT_SRC=%s\n' "$BIGDFT_SRC"
printf 'BIGDFT_BUILD=%s\n' "$BIGDFT_BUILD"
printf 'LIBNEGF_INSTALL=%s\n' "$LIBNEGF_INSTALL"
printf 'LIBNEGF_INC=%s\n' "$LIBNEGF_INC"
printf 'MPIFX_INC=%s\n' "$MPIFX_INC"
printf 'OPENBLAS_LIB=%s\n' "$OPENBLAS_LIB"
printf 'CUDA_LIB_DIR=%s\n' "$CUDA_LIB_DIR"
printf 'CC=%s\nCXX=%s\nFC=%s\n' "$CC" "$CXX" "$FC"

unset _compiler _dir _BDFT_ENV_DIR
