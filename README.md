<p align="center"><img src="docs/icon.png" width="128" alt="Coupler app icon"></p>

<h1 align="center">Coupler</h1>

<p align="center">A one-stop Mac app for plasma simulation tools, built to link hydro and particle-in-cell codes.</p>

<p align="center"><b>Work in progress · Download coming soon</b></p>

<table>
  <tr>
    <th align="center" width="50%">Choose your codes</th>
    <th align="center" width="50%">Hydro and PIC in one place</th>
  </tr>
  <tr>
    <td><img src="docs/screenshot-codes.png" alt="Coupler's setup, listing particle-in-cell codes such as OSIRIS and EPOCH, and hydro codes such as FLASH"></td>
    <td><img src="docs/screenshot-home.png" alt="Coupler's home screen, with a card for each hydro and particle-in-cell simulation"></td>
  </tr>
  <tr>
    <th align="center">Plots made for you</th>
    <th align="center">Annotate your plots</th>
  </tr>
  <tr>
    <td><img src="docs/screenshot-plots.png" alt="The plot picker, with density, pressure, vorticity and energy plots"></td>
    <td><img src="docs/screenshot-annotate.png" alt="Drawing tools above a density plot, with a bubble labelled"></td>
  </tr>
</table>

## Why Coupler

One plasma problem often needs more than one code. A hydro code follows how a target expands, then a particle-in-cell (PIC) code follows how a laser accelerates particles from it. Each has its own input format, output files and plotting scripts, and moving a result from one to the next is usually done by hand.

Coupler's job is to put those tools in one app and link them. The link itself is still in development.

```mermaid
flowchart TD
    H["Hydro code"] --> C(["Coupler"])
    P["PIC code"] --> C
    C --> N["Next PIC run"]
    C --> D["Plots and annotations"]
```

## Features

| | Status |
| --- | --- |
| Hydro and PIC simulations in one app | Working, with built-in solvers |
| OSIRIS in 1D, on your Mac | Working |
| Automatic plots, your own formulas and annotations | Working |
| OSIRIS jobs on Perlmutter | Built, tested against a local stand-in |
| Linking hydro to PIC, and one PIC code to another | In development |
| Running FLASH, EPOCH and other codes | Planned; Coupler can already detect them |

### Link Codes (in development)

- 🔗 **Hydro to PIC**: start a PIC run from the plasma a hydro run ends with
- 🔁 **PIC to PIC**: carry a result from one PIC code into another
- 🧮 **Conversion handled for you**: Coupler does the calculation between the two codes

### Run Simulations

- ⚡ **Built-in PIC solver**: 1D electrostatic, for two-stream instability and Landau damping
- 🌊 **Built-in hydro solver**: 2D compressible Euler, for Kelvin-Helmholtz, Rayleigh-Taylor, blast waves and shock tubes
- 🎛️ **OSIRIS decks as fields or text**: change a number in either view, with mistakes caught as you edit
- 🚀 **Supercomputer jobs**: sign in to Perlmutter (NERSC), build OSIRIS, submit jobs and copy results back

### Plot and Annotate

- 📈 **Automatic plots**: each run opens with its plots already drawn, with more in a picker
- ➗ **Your own plots**: write a formula from anything the run saved
- ✏️ **Annotations**: draw arrows, lines, boxes, circles and text on a plot, saved with the run
- 📤 **Export**: save the input deck, data and plot images together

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

- Linking codes, starting with hydro to PIC
- Running other codes, such as FLASH and EPOCH
- OSIRIS in 2D and 3D
- Other supercomputers

## Credits

Designed by Daksh Rana and built with Claude Code. Uses the KaTeX fonts (Computer Modern), MIT licence.
