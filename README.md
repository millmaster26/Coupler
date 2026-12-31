<h1 align="center">Coupler</h1>

<p align="center">A Mac app for setting up, running and plotting plasma simulations without a terminal.</p>

<p align="center"><b>Work in progress · Download coming soon</b></p>

<table>
  <tr>
    <th align="center" width="50%">Home</th>
    <th align="center" width="50%">Workspace</th>
  </tr>
  <tr>
    <td><img src="docs/screenshot-home.png" alt="Coupler's home screen, with a card for each simulation"></td>
    <td><img src="docs/screenshot-workspace.png" alt="A Kelvin-Helmholtz run, with plots on the left and the input deck on the right"></td>
  </tr>
</table>

## Features

### Built-in Solvers

- ⚡ **Particle-in-cell**: 1D electrostatic, for two-stream instability and Landau damping
- 🌊 **Hydrodynamics**: 2D compressible Euler, for Kelvin-Helmholtz, Rayleigh-Taylor, blast waves and shock tubes

### OSIRIS in 1D

- 🎛️ **Simple or raw input decks**: edit a deck as number fields or as text, and only the number you change is touched
- ✅ **Checks as you edit**: OSIRIS runs the deck for zero steps to catch mistakes early
- 💻 **Runs on your Mac**: plots whatever the deck writes out

### Perlmutter (NERSC)

- 🔑 **Sign in**: uses your Mac's own `ssh` and shows your project allocations
- 🚀 **Submit jobs**: sends OSIRIS jobs, tracks them, and copies results back to plot
- 🔧 **Build OSIRIS there**: compiles it on Perlmutter from the source on your Mac

Job submission is tested against a local stand-in for Slurm, not Perlmutter itself.

### Plots

- 📈 **Fundamental and community plots**: plus your own from a formula

## Checked Against Theory

`swift test` compares the solvers with known results:

| Test | Compared with | Tolerance |
| --- | --- | --- |
| Two-stream growth rate | Cold-beam linear theory | 5% |
| Landau damping rate at kλ<sub>D</sub> = 0.5 | −0.1533 ω<sub>p</sub> | ±0.012 |
| Sod shock tube densities | Exact solution | ±0.01 |
| Kelvin-Helmholtz and Rayleigh-Taylor | Mass conservation | 10⁻⁹ |

If OSIRIS is installed, the tests also check its two-stream growth and wakefield runs.

## Requirements

- macOS 26 or later
- Your own copy of OSIRIS for OSIRIS runs. It isn't included.

## Installation

### Download

Coming soon.

### Build from Source

Needs Xcode and [XcodeGen](https://github.com/yonaskolb/XcodeGen).

```bash
brew install xcodegen
./build.sh run
```

To run the physics tests:

```bash
cd Core && swift test
```

The project files still use the old name, T3ForPlasmaCodes.

## What's Next

- OSIRIS in 2D and 3D
- Other codes, such as EPOCH and FLASH
- Other supercomputers

## Credits

Designed by Daksh Rana and built with Claude Code. Uses the KaTeX fonts (Computer Modern), MIT licence.
