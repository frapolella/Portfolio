#!/usr/bin/env python3
"""Linear-scaling ground state for the single-layer reduced MoS2 structure.

Run in the BigDFT Conda environment after sourcing bigdft_env.sh.
"""

import math
import os
import shutil
import sys
from collections import Counter
from pathlib import Path

import numpy as np
from ase.io import read


def add_bigdft_python_paths():
    install = os.environ.get("BIGDFT_INSTALL")
    if not install:
        return

    install_dir = Path(install)
    for site_packages in install_dir.glob("lib/python*/site-packages"):
        sys.path.insert(0, str(site_packages))

    source_python = install_dir.parent.parent / "src" / "PyBigDFT"
    if source_python.is_dir():
        sys.path.insert(0, str(source_python))

    install_bin = install_dir / "bin"
    if (install_bin / "bigdft").is_file():
        os.environ["BIGDFT_ROOT"] = str(install_bin)
        os.environ["PATH"] = os.pathsep.join(
            [str(install_bin), os.environ.get("PATH", "")]
        )

    install_lib = install_dir / "lib"
    if install_lib.is_dir():
        current_lib_path = os.environ.get("LD_LIBRARY_PATH", "")
        library_paths = [path for path in current_lib_path.split(os.pathsep) if path]
        if str(install_lib) not in library_paths:
            os.environ["LD_LIBRARY_PATH"] = os.pathsep.join(
                [str(install_lib), *library_paths]
            )


add_bigdft_python_paths()

from BigDFT import Calculators as C
from BigDFT.Inputfiles import Inputfile
from BigDFT.Interop.ASEInterop import ase_to_bigdft
from BigDFT.Systems import System
from BigDFT.UnitCells import UnitCell


SCRIPT_DIR = Path(__file__).resolve().parent
GEN_FILE = SCRIPT_DIR / "reduced_1_layer.gen"
RUN_NAME = "reduced_1_layer_ground_state_linear_mpi2"
RUN_DIR = SCRIPT_DIR / RUN_NAME
MPI_RANKS = 2
OMP_THREADS = 1


def configure_bigdft_root():
    """Make SystemCalculator find the installed BigDFT executable."""
    candidates = []

    if os.environ.get("BIGDFT_ROOT"):
        candidates.append(Path(os.environ["BIGDFT_ROOT"]))
    if os.environ.get("BIGDFT_INSTALL"):
        candidates.append(Path(os.environ["BIGDFT_INSTALL"]) / "bin")

    for candidate in candidates:
        if (candidate / "bigdft").is_file():
            os.environ["BIGDFT_ROOT"] = str(candidate)
            return

    raise RuntimeError(
        "BigDFT executable was not found. Source bigdftvars.sh or set "
        "BIGDFT_ROOT to the directory containing the bigdft executable."
    )


def infer_orthorhombic_cell(atoms):
    """Infer a padded orthorhombic cell from the Mo lattice spacing and GEN cell."""
    positions = atoms.get_positions()
    symbols = atoms.get_chemical_symbols()
    mo_positions = positions[np.array(symbols) == "Mo"]
    if len(mo_positions) < 2:
        raise ValueError("At least two Mo atoms are required to infer the lattice.")

    mo_distances = np.linalg.norm(
        mo_positions[:, None, :] - mo_positions[None, :, :], axis=2
    )
    mo_distances[mo_distances < 1e-8] = np.inf
    nearest_mo_distance = float(np.min(mo_distances))
    nearest_distances = mo_distances[
        np.isfinite(mo_distances)
        & (mo_distances <= nearest_mo_distance * 1.01)
    ]
    lattice_a = float(np.median(nearest_distances))
    lattice_b = math.sqrt(3.0) * lattice_a

    spans = np.ptp(positions, axis=0)
    if spans[2] >= min(spans[0], spans[1]):
        raise ValueError(
            "Expected a single layer in the original x-y plane with z as its normal."
        )

    min_x = max(1, math.ceil(spans[0] / lattice_a - 1e-8)) * lattice_a
    min_y = max(1, math.ceil(spans[1] / lattice_b - 1e-8)) * lattice_b
    gen_cell = atoms.get_cell().lengths()
    cell_x = max(float(gen_cell[0]), min_x)
    cell_y = max(float(gen_cell[1]), min_y)

    rotated = np.empty_like(positions)
    rotated[:, 0] = (
        positions[:, 0] - positions[:, 0].min() + (cell_x - spans[0]) / 2
    )
    rotated[:, 1] = positions[:, 2] - positions[:, 2].mean()
    rotated[:, 2] = (
        positions[:, 1] - positions[:, 1].min() + (cell_y - spans[1]) / 2
    )
    atoms.set_positions(rotated)

    return lattice_a, cell_x, cell_y, spans


def main():
    configure_bigdft_root()
    atoms = read(GEN_FILE)
    composition = Counter(atoms.get_chemical_symbols())
    lattice_a, cell_x, cell_z, spans = infer_orthorhombic_cell(atoms)

    if composition["S"] != 2 * composition["Mo"]:
        print(
            "WARNING: composition is "
            f"Mo{composition['Mo']}S{composition['S']}, not stoichiometric MoS2. "
            "Periodic repetition will repeat this composition."
        )

    print(f"Input structure: {GEN_FILE} ({len(atoms)} atoms; no layer splitting)")
    print(f"Original coordinate spans (A): {spans}")
    print(f"Inferred Mo-Mo lattice spacing: {lattice_a:.6f} A")
    print(f"BigDFT cell (A): x={cell_x:.6f}, y=free, z={cell_z:.6f}")
    print(
        "Using GEN in-plane cell lengths as padding; the GEN normal vector is "
        "ignored for the free-y surface boundary."
    )

    system = System()
    system["MoS2:1"] = ase_to_bigdft(atoms)
    system.cell = UnitCell([cell_x, float("inf"), cell_z], units="angstroem")

    inp = Inputfile()
    inp.set_xc("PBE")
    inp.set_hgrid(0.42)
    inp.set_rmult([5.0, 8.0])
    inp.set_symmetry(False)
    inp["kpt"] = {"method": "mpgrid", "ngkpt": [1, 1, 1]}
    inp["import"] = "linear"
    inp["mix"] = {"norbsempty": 60}
    inp["lin_basis_params"] = {
        "Mo": {"nbasis": 13, "rloc": 7.5},
        "S": {"nbasis": 4, "rloc": 8.0},
    }

    os.environ["OMP_NUM_THREADS"] = str(OMP_THREADS)
    mpi_launcher = shutil.which("mpirun")
    if mpi_launcher is None:
        raise RuntimeError("mpirun was not found; activate the BigDFT Conda environment.")

    calculator = C.SystemCalculator(
        verbose=True,
        omp=OMP_THREADS,
        mpi_run=f"{mpi_launcher} -np {MPI_RANKS}",
        skip=False,
    )
    print(
        f"Execution: {MPI_RANKS} MPI processes, "
        f"{OMP_THREADS} OpenMP thread per process (linear scaling)"
    )

    os.chdir(SCRIPT_DIR)
    logfile = calculator.run(
        input=inp,
        posinp=system.get_posinp(),
        name=RUN_NAME,
        run_dir=RUN_NAME,
    )

    logfile_path = RUN_DIR / f"log-{RUN_NAME}.yaml"
    if not logfile_path.is_file():
        raise RuntimeError(f"BigDFT did not produce the expected log: {logfile_path}")
    if logfile is None or not hasattr(logfile, "energy"):
        raise RuntimeError(
            "BigDFT failed before producing a ground-state energy; inspect "
            f"{RUN_DIR / 'debug'} for the error details."
        )

    print(f"Ground-state energy: {logfile.energy}")
    print(f"Log file: {logfile_path}")
    print("GROUND STATE CALCULATION FINISHED")


if __name__ == "__main__":
    main()
