# PlayStation core with JVS (Analogizer JVS SNAC adapter)

A variant of the PlayStation 0.6.2 release for arcade cabinets: the cabinet's two players are the PlayStation's
pads 1 and 2, through the Analogizer and its JVS SNAC adapter (switch on **A**).

- `project/`, `repo/`: the Quartus project of `GuardianSoul.PlayStation_0.6.2_2026-12-05_source.tar.gz` (the release
  build, Analogizer included), with the JVS changes (marked `jvs-snac`).
- `jvs/`: the jvs library (sduponch/jvs, `soft/`: `jvs_host` + `jvs_host_seq`).
- `dist/`: the release package without its bitstream, with the menu changes.
- `build.sh`: compiles, checks every timing analysis, packs `PlayStation_JVS.zip` (Quartus Prime Lite 25.1).

## What changes

- **JVS:** `jvs_host` (framing, checksums, RS485 direction, polling) and `jvs_host_seq` (two resets, SETADDR, then
  SWINP for 2 players every 16 ms; the init again after 500 ms without an answer). Switches only: no profile, no
  analog, no coin, no output. `jvs_ctrl` (~1,500 ALMs) does not fit next to the PSX; this is ~200 ALMs.
- **Buttons** (`project/jvs-snac/psx_jvs.sv`), ORed with the Pocket's own controllers, so every pad setting applies:
  D-pad = D-pad, Start = Start, Service = Select; top row push 1 Square, push 2 Triangle, push 3 R1, push 7 L1;
  bottom row push 4 Cross, push 5 Circle, push 6 R2, push 8 L2.
- **Menu:** "Analogizer: Controllers" has a fifth choice, **JVS** (0x5000007C = 4): the PSX SNAC and the real memory
  cards are off while it is selected. "Analogizer: Video" is Off or **RGBHV 31kHz** only: the other video modes (Y/C,
  RGBS, RGsB, YPbPr, YPbPr 480p) are not built, and the 31 kHz line doubler is the Saturn core's smaller one
  (`psx_scandoubler`, 42 ALMs instead of 71).
- **Fit:** 18,249 / 18,480 ALMs (99 %), 306 / 308 M10K; fitter seed 4 (the only one of 1..4 that meets every
  timing analysis; the release's seed 12 misses a hold by 7 ps on a save-state path).
