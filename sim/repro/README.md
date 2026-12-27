# Tessara-RV64 806e6c5: the store buffer can wait for ever

`store_livelock.S` stores to `N` lines that are `STEP` bytes apart, then executes a `fence`. With three or more lines that
are a multiple of 1 MiB apart, and memory that answers fast, the `fence` can wait for ever. It needs no SoC, only the
testbench of the core:

```bash
cd Tessara-RV64 && make ISSUE=4 sim
~/opt/riscv/bin/riscv64-unknown-elf-gcc -march=rv64gc -mabi=lp64d -nostdlib -Wl,--no-warn-rwx-segments \
  -T ../sim/repro/store_livelock.ld -DN=4 -DSTEP=0x100000 ../sim/repro/store_livelock.S -o build/st.elf
build/obj_i4/Vtb_top --lat 10 --max 60000 build/st.elf
```

A sweep of 3,024 runs (1, 2 and 4 issues, 2 to 8 lines, steps of 64 KiB, 1 MiB and 2 MiB, `--lat` 1 to 60, stores, two passes,
stores with loads, atomics) hangs in 600 of them:

* with 1, 2 and 4 issues
* from 3 lines on, with steps of 1 MiB and 2 MiB, never with 64 KiB
* with a latency of up to 25 clocks

**Cause.** `lv_dcache` puts a line into the way that already has the same lowest 8 tag bits (`psm`), because no two lines
of a set may share them. Lines that are a multiple of 1 MiB apart therefore share one way. A store waits in the write buffer
until its line is there (`W_WAITM`, `W_VALID`, `W_PROBE`, `W_HIT`) and only then writes. If the line of the next store comes
before that, `evict_now` throws the first one out, its store goes back to `W_VALID`, misses and asks for the line again.
With four misses under way there is always a next one.

**Correction in the core.** A line that a waiting store has asked for stays in the cache until this store is written (`wown` in
`lv_dcache.sv`). None of the 3,024 runs hangs any more, and nine small benchmarks take exactly as many cycles as before. The new
test `same_way.S` is part of `make directed` in Tessara-RV64.

**In this SoC.** `make test` covers it (`memory, lines in the same place of the cache`). It fails with a core that is not corrected.
