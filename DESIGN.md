# T3 For Plasma Codes

Working title only. Daksh is choosing the real name. Change `PRODUCT_NAME` in `project.yml` to rename the app.

## Goal

One Mac app for setting up, running and plotting plasma simulations, so nobody needs a terminal to connect, compile and submit. As technical as the codes underneath, as easy to start as Procreate or a Blackmagic pocket camera.

## Rules

- The `deslop-ui` skill applies. This file wins where they conflict.
- Black background. Computer Modern for titles and readouts, system font for controls, monospace for deck text only.
- Four sizes: 34, 20, 13, 11.
- Amber means particle-in-cell, blue means hydro. Colour is not used for anything else, apart from red for errors. The ramps are sampled from the Oppenheimer stills in Eagle.
- Pictures are fields drawn in digits, never photos. They come from solver output.
- Titles and equations write themselves on, as in Manim.
- macOS uses Liquid Glass. Windows and Linux will use Material 3 Expressive.
- Numbers on screen are always computed.

## Screens, from the PDF sketches

| Sketch | Built |
| --- | --- |
| Opening animation | Two-stream phase space turning into Kelvin-Helmholtz, with the matching equation |
| Which codes do you use | PIC and hydro lists, with installed codes detected |
| Allocations, supercomputer or local | This Mac, hosts from the SSH config, known centres |
| Loading spiral | Spiral of digits driven by real setup checks |
| Homepage | Card grid, no sidebar. A finished run gets a check mark, which pulses as particles or ripples until it is opened |
| Workspace | Plots and input deck side by side. Drag a header to swap them. A flask fills up as the run goes |

## The main path

1. New simulation. The first OSIRIS example is the water jet expansion, cut down to run on a laptop in about 20 seconds.
2. Run on This Mac or Perlmutter, chosen next to the Run button.
3. A notification and a check mark when it is done.
4. The run opens on one plot, its density, zoomed to the plasma when that fills less than 40% of the box.
5. New plot has Fundamental (everything the run wrote), Community (ready-made formulas that come with the app) and Yours.

## Controls

- Numbers work as in Figma and DaVinci: drag sideways, arrow keys, or double-click to type. Shift takes ten times larger steps.
- Drawing on plots works as in CleanShot: arrow, line, box, ellipse, pen and text. Marks are saved with the run.
- Your own plots are formulas with quantities in square brackets, such as `[Field energy] / first([Total energy])`. They are kept in `Plots.json` and offered in every run that has the data. `Formula.swift` lists the functions.

## Layout

- `Core`: solvers, input deck and self-checks. No interface code, so other platforms can reuse it.
- `App`: the SwiftUI Mac app.
- `./build.sh run` builds and opens it. `cd Core && swift test` checks the physics.

## OSIRIS

- The deck text is the only copy of the settings. Simple reads numbers out of it and writes single numbers back. Nothing else in the text changes.
- While a deck is edited, OSIRIS runs it for zero steps. That finds mistakes and gives the starting state.
- A run gets its own folder in `~/Library/Application Support/T3ForPlasmaCodes/Runs`. The app sets `file_format = "zdf"` in the copy it runs, because ZDF can be read without HDF5.
- Plots are whatever the deck writes. Nothing is added to the diagnostics. "Electron density" is minus the charge density of all species with a negative `rqm`.
- A 1D deck that asks for more processes than this Mac has cores runs with one. The deck itself is not changed.
- `PLASMA_DATA=<folder>` gives a test copy of the app its own data.

## Perlmutter

- Sign-in uses the Mac's own `ssh`. The password and code go to `ssh` through a pipe and are never saved. NERSC's host key is built in. The connection closes 8 hours after its last use.
- Allocations come from NERSC's `iris` command. GPU accounts (`_g`) are left out when sending a job.
- A job gets its own folder in `$SCRATCH/plasma`. The app never deletes anything there. NERSC itself clears old files from scratch.
- Up to 64 processes use the `shared` queue and are charged for part of a node. More use `regular`.
- All jobs are checked with one question a minute, the most NERSC allows. The job number is saved, so quitting the app loses nothing.
- Results are copied back without `RAW` particle dumps, up to 4 GB.
- If there is no OSIRIS in the user's folders, the app can copy the source from this Mac and build it in `~/plasma-osiris`.
- Tests use a stand-in: a local SSH server with a small imitation of Slurm (`slurm.sh`) that runs real OSIRIS jobs.

## Not built

- Running EPOCH, FLASH or any outside code other than OSIRIS. They are only detected or selected.
- OSIRIS in 2D and 3D. Only the 1D build has been tested.
- Any supercomputer other than Perlmutter.
- Sharing plots with other people. Community plots are a fixed set for now.
- The 3D view, choosing models, the iOS app, Windows and Linux.

## Fonts

KaTeX fonts (Computer Modern), from github.com/KaTeX/KaTeX, MIT licence.
