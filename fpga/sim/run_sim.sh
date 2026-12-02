#!/usr/bin/env bash
# Run the built-in BMC testbench (fpga/sim/tb_demo_bmc.sv) in Vivado's xsim.
# Linux or Git Bash on Windows. Vivado is found as in fpga/build_fpga.sh.
# Output: fpga/build/sim/; prints PASS or FAIL and exits non-zero on FAIL.
set -euo pipefail
root="$(cd "$(dirname "$0")/../.." && pwd)"
out="$root/fpga/build/sim"
mkdir -p "$out"

bin=""
if [[ -n "${VIVADO:-}" ]]; then
  bin="$(dirname "$VIVADO")"
elif command -v xvlog >/dev/null 2>&1; then
  bin="$(dirname "$(command -v xvlog)")"
else
  for d in $(ls -d /c/Xilinx/*/Vivado /c/Xilinx/Vivado/* /opt/Xilinx/*/Vivado /opt/Xilinx/Vivado/* /tools/Xilinx/*/Vivado /tools/Xilinx/Vivado/* 2>/dev/null | sort -V -r); do
    [[ -f "$d/bin/xvlog" || -f "$d/bin/xvlog.bat" ]] && { bin="$d/bin"; break; }
  done
fi
[[ -n "$bin" ]] || { echo "ERROR: Vivado not found; set VIVADO=/path/to/vivado"; exit 2; }

srcs=("$root"/rtl/*.sv "$root/fpga/i2c_master_lite.sv" "$root/fpga/demo_bmc.sv" "$root/fpga/sim/tb_demo_bmc.sv")
cd "$out"

if [[ -f "$bin/xvlog.bat" ]]; then
  # Windows: one .bat keeps cmd.exe quoting simple.
  w() { cygpath -w "$1"; }
  {
    printf '@call "%s" -sv -i "%s"' "$(w "$bin/xvlog.bat")" "$(w "$root/rtl/generated")"
    for s in "${srcs[@]}"; do printf ' "%s"' "$(w "$s")"; done
    printf ' || exit /b 1\r\n'
    printf '@call "%s" tb_demo_bmc -s tb_demo_bmc -timescale 1ns/1ps || exit /b 1\r\n' "$(w "$bin/xelab.bat")"
    printf '@call "%s" tb_demo_bmc -R\r\n' "$(w "$bin/xsim.bat")"
  } > run_sim.bat
  cmd.exe //c "$(w "$out/run_sim.bat")" | tee sim.log
else
  { "$bin/xvlog" -sv -i "$root/rtl/generated" "${srcs[@]}" &&
    "$bin/xelab" tb_demo_bmc -s tb_demo_bmc -timescale 1ns/1ps &&
    "$bin/xsim" tb_demo_bmc -R; } | tee sim.log
fi

grep -q "^PASS" sim.log || { echo "FAIL: see $out/sim.log"; exit 1; }
