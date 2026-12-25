"""Run numbered compact-map communication workflows with VUnit/Questa.

From the repository root: python sim/run_comm_chain_top_tb.py -v
Project RTL is VHDL-1993; unchanged AWGN RTL and the testbench use VHDL-2008.
"""
from pathlib import Path
import sys
from vunit import VUnit

ROOT = Path(__file__).resolve().parents[1]
COMMON = ROOT / "external" / "spi_register_bridge" / "rtl_common" / "src"

VU = VUnit.from_argv(argv=["--output-path", str(ROOT / "sim" / "vunit_out")] + sys.argv[1:])
VU.add_vhdl_builtins()
VU.add_verification_components()
NOISE = VU.add_library("awgn_lib")
for name in ("bm_rtl_constants_pkg.vhd", "bm_rtl_pkg.vhd", "bm_log.vhd", "bm_sqrt.vhd",
             "bm_trig.vhd", "bm_products.vhd", "bm_axis_rtl.vhd"):
    NOISE.add_source_file(ROOT / "external" / "awgn_generator" / "src" / name, vhdl_standard="2008")
LIB = VU.add_library("lib")
for name in ("axi_lite_interconnect_pkg.vhd", "axi_interconnect_single.vhd", "axi_lite_interconnect.vhd"):
    LIB.add_source_file(COMMON / name, vhdl_standard="93")
LIB.add_source_files(ROOT / "src" / "*.vhd", vhdl_standard="93")
LIB.add_source_file(ROOT / "tb" / "run_comm_chain_top_tb.vhd", vhdl_standard="2008")
VU.main()
