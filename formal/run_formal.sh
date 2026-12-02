#!/usr/bin/env bash
# Formal proof of power_seq using only Yosys (no external solver needed):
# k-induction with the built-in SAT solver, starting from reset.
#   Base case  = bounded model check: no assertion fails in the first N cycles.
#   Induction  = from ANY N-cycle window where the assertions hold, they hold next cycle,
#                so they hold forever.
# Usage: formal/run_formal.sh          (from the project root)
# With SymbiYosys installed you can instead run:  cd formal && sby -f power_seq.sby
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p build

yosys -q -l build/prove.log -p "
  read_verilog -sv -formal ../rtl/power_seq.sv power_seq_formal.sv
  prep -top power_seq_formal
  flatten
  chformal -cover -remove
  async2sync
  dffunmap
  opt_clean
  sat -tempinduct -prove-asserts -set-assumes -set-init-zero -set-at 1 rst_n 0 -maxsteps 25 -timeout 600
" || true

if grep -q "Induction step proven: SUCCESS" build/prove.log; then
  echo "PASS: all power_seq assertions proven by k-induction ($(grep -o 'Trying induction with length [0-9]*' build/prove.log | tail -1 | grep -o '[0-9]*$') steps)"
else
  echo "FAIL: see formal/build/prove.log (counterexample trace at the end)"
  grep -E "failed|FAIL" build/prove.log | tail -3
  exit 1
fi
