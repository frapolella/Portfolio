Directories summary

Butane_conformational_analysis

Contains simple data analysis on a butane molecule.
Main informations extracted are: dihedral angle, ground state energy and conformational states.
Future updates: gas butane molecules interactions and surface interactions.



Ab_initio_software_DFTB+_dependencies

This directory contains an automated installation for BigDFT and LibNEGF programs called real_installer.
BigDFT is a ab-intio software. 
It was originally developed to computationally study behavior of large molecular systems, like proteins or surfaces.
The program also implement minimization and optimization processes as well as molecular dynamic simulations.
BigDFT has two main way to launch a molecular simulation: cubic scaling and linear scaling.
Cubic scaling implement classical DFT theory while linear scaling exploit Daubechies wavelet theory.

LibNEGF programs is a Green's function based software.
In molecular contest implement electronic quantities, like intensity current and transmission.

In order to interface both programs together first launch a ground state optimization on BigDFT using linear scaling then start transmission simulation using Bigdft hamiltonian.mtx, overlap.mtx and density_kernel.mtx output.  

Future updates: surface analysis via liner scaling method and transmission output. 

HPC_installation --> automated installation and merging of Bigdft-Suite and LibNEGF in HPC facilities

conda_installation --> automated installation and merging of Bigdft-Suite and LibNEGF in a conda environment 
