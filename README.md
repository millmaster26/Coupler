# Coupler

A Mac app for setting up, running and plotting plasma simulations without a terminal.

> **Work in progress.** Version 0.1. The project files still use the old name, T3ForPlasmaCodes.

<!-- Screenshot or GIF of the workspace goes here -->

## What works now

**Built-in solvers**

| Solver | Method | Problems |
| --- | --- | --- |
| Particle-in-cell | 1D electrostatic, linear weighting, leapfrog push | Two-stream instability, Landau damping |
| Hydrodynamics | 2D compressible Euler, second-order finite volume, HLLC fluxes | Kelvin-Helmholtz, Rayleigh-Taylor, blast wave, shock tube |

**OSIRIS in 1D**

- Edits an OSIRIS input deck as simple number fields or as raw text. Changing a field changes only that number in the deck.
- Checks the deck while you edit, by having OSIRIS run it for zero steps.
- Runs OSIRIS on your Mac and plots whatever the deck writes out.

OSIRIS is not included. You need your own copy.

**Perlmutter (NERSC)**

- Signs in through your Mac's own `ssh` and shows your project allocations.
- Submits OSIRIS jobs, tracks them, and copies the results back to plot.
- Can build OSIRIS on Perlmutter from the source on your Mac.

The automated tests for job submission run against a local stand-in for Slurm, not Perlmutter itself.

**Plots**

- Fundamental and community plots, plus your own from a formula.

**Setting up codes** (new, not tested on a Mac yet)

- Downloads and compiles OSIRIS, EPOCH, WarpX, Smilei, Athena++, PLUTO and Castro when you choose them. FLASH needs approval from its owners first.
- Coupler can only run and plot OSIRIS so far.

**AI chats**

- `Chat/coupler_mcp.py` lets an AI chat read the plots you share. Turn on Simulation > Share Plots with AI Chats, then add this to the MCP servers of your chat app, with the full path:

```json
{ "mcpServers": { "coupler": { "command": "/usr/bin/python3", "args": ["/full/path/to/Chat/coupler_mcp.py"] } } }
```

## Checked against known results

`swift test` compares the solvers with theory:

| Test | Compared with | Tolerance |
| --- | --- | --- |
| Two-stream growth rate | Cold-beam linear theory | 5% |
| Landau damping rate at kλ<sub>D</sub> = 0.5 | −0.1533 ω<sub>p</sub> | ±0.012 |
| Sod shock tube densities | Exact solution | ±0.01 |
| Kelvin-Helmholtz and Rayleigh-Taylor | Mass conservation | 10⁻⁹ |

If OSIRIS is installed, the tests also check its two-stream growth and wakefield runs against theory.

## Build it

Needs macOS 26, Xcode and [XcodeGen](https://github.com/yonaskolb/XcodeGen).

```sh
brew install xcodegen
./build.sh run
```

To run the physics tests:

```sh
cd Core && swift test
```

## How it's organized

- `Core`: solvers, input decks, OSIRIS and remote connections. No interface code.
- `App`: the SwiftUI Mac app.
- `DESIGN.md`: design rules and screen list.

## Next

- OSIRIS in 2D and 3D.
- Other codes, such as EPOCH and FLASH.
- Other supercomputers.

## Credits

Designed by Daksh Rana and built with Claude Code. Uses the KaTeX fonts (Computer Modern), MIT licence.
