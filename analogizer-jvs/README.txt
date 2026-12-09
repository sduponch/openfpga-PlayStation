Corresponding source of the PlayStation core 0.6.2 for Analogue Pocket.

project/ is the Quartus project the release bitstream was built from;
repo/ holds the sources it compiles, at the paths of https://github.com/GuardianSoul/openfpga-PlayStation.
To rebuild: open project/apf_top.qpf in Quartus Prime Lite 25.1 and compile
(the fitter seed is set in apf_top.qsf), or run quartus_sh --flow compile
apf_top in project/. The Pocket loads the bit-reversed .rbf as
bitstream.rbf_r (see scripts/package_pocket_early.py in the repository).

The core as a whole is GPL-2.0; see LICENSE and THIRD_PARTY_NOTICES.md.
