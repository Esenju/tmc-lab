#!/usr/bin/env bash
# Build the TMC for a Spartan-7 with Vivado (Linux or Git Bash on Windows).
#   fpga/build_fpga.sh                          # xc7s25csga324-1, implementation + reports
#   fpga/build_fpga.sh -part xc7s15ftgb196-1    # another Spartan-7
#   fpga/build_fpga.sh -pins board/arty_s7.xdc  # also write fpga/build/tmc.bit
#   fpga/build_fpga.sh -board basys3            # Basys 3 bitstream: fpga/build/basys3/tmc.bit
#   fpga/build_fpga.sh -board zybo-z7-20        # Zybo Z7-20 bitstream: fpga/build/zybo-z7-20/tmc.bit
# Vivado is taken from $VIVADO, then PATH, then the newest C:/Xilinx/<ver>/Vivado.
# Log: <out>/vivado.log; reports: <out>/reports/ (default out: fpga/build).
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"

# Make -pins/-out paths absolute (Vivado runs from the build directory).
args=(); out="$root/fpga/build"; out_set=""; prev=""
for a in "$@"; do
  if [[ "$prev" == "-pins" || "$prev" == "-out" ]]; then
    a="$(realpath -m "$a")"
    [[ "$prev" == "-out" ]] && { out="$a"; out_set=1; }
  fi
  [[ "$prev" == "-board" && -z "$out_set" ]] && out="$root/fpga/build/$a"
  args+=("$a"); prev="$a"
done
mkdir -p "$out"

viv="${VIVADO:-}"
if [[ -z "$viv" ]]; then
  if command -v vivado >/dev/null 2>&1; then
    viv="$(command -v vivado)"
  else
    for d in $(ls -d /c/Xilinx/*/Vivado /c/Xilinx/Vivado/* /opt/Xilinx/*/Vivado /opt/Xilinx/Vivado/* /tools/Xilinx/*/Vivado /tools/Xilinx/Vivado/* 2>/dev/null | sort -V -r); do
      for f in "$d/bin/vivado.bat" "$d/bin/vivado"; do
        [[ -f "$f" ]] && { viv="$f"; break 2; }
      done
    done
  fi
fi
[[ -n "$viv" ]] || { echo "ERROR: Vivado not found; set VIVADO=/path/to/vivado"; exit 2; }
echo "Using $viv"

cd "$out"
if [[ "$viv" == *.bat || "$viv" == *.cmd ]]; then
  # Windows: go through a .bat so cmd.exe quoting stays simple.
  w() { if [[ "$1" == /* ]]; then cygpath -w "$1"; else printf '%s' "$1"; fi; }
  line="@call \"$(w "$viv")\" -mode batch -nojournal -log \"$(w "$out/vivado.log")\" -source \"$(w "$root/fpga/build.tcl")\" -tclargs"
  for a in "${args[@]}"; do line+=" \"$(w "$a")\""; done
  printf '%s\r\nexit /b %%ERRORLEVEL%%\r\n' "$line" > run_vivado.bat
  cmd.exe //c "$(cygpath -w "$out/run_vivado.bat")"
else
  "$viv" -mode batch -nojournal -log "$out/vivado.log" -source "$root/fpga/build.tcl" -tclargs "${args[@]}"
fi
