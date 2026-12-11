# Configurable FPGA Matrix Multiplier

This SystemVerilog project multiplies signed **3×3, 5×5, or 7×7** matrices on the **Terasic DE0-Nano** (Cyclone IV E EP4CE22F17C6). Send two bracketed matrices over UART and receive their product in the same format. The dimensions are selected for each job. The compute architecture is selected at build time, with a systolic array as the default and a distributed multiply-accumulate (MAC) array as the alternative.

In side-by-side simulation at 50 MHz, the distributed MAC took **4, 24, and 72 cycles** for the three matrix sizes. The systolic array took **8, 36, and 96 cycles**, respectively. Both produced identical results.

## Run on the DE0-Nano

1. Load the [hardware-tested systolic bitstream](de0_nano_output/matrix_multiplier.sof) over USB-Blaster with Quartus Programmer. JTAG configuration is temporary, so reload the bitstream after a power cycle.
2. Connect a 3.3 V USB-to-UART adapter to the board's GPIO-0 header (JP1).
3. Open the adapter's serial port at **115200 baud, 8 data bits, no parity, 1 stop bit, and no flow control**. The adapter appeared as COM6 during verification. Press and release **KEY0** with the terminal open to see the format prompt. Enable local echo to see the characters you type.

| USB-to-UART adapter | JP1 pin | FPGA signal |
| --- | ---: | --- |
| TXD | 2 | `uart_rx` (D3) |
| RXD | 4 | `uart_tx` (C3) |
| GND | 12 | Ground |

Send matrix A first and matrix B second. Press Enter after each matrix.

```text
[[1,2,3],[4,5,6],[7,8,9]]
[[9,8,7],[6,5,4],[3,2,1]]
```

The board returns `A × B` as one CRLF-terminated line.

```text
[[30,24,18],[84,69,54],[138,114,90]]
```

The first row of A selects `N`. Both matrices must have exactly `N` rows and `N` entries per row, with signed decimal values from −32768 to 32767. Whitespace is accepted between tokens. The final closing bracket of B starts the calculation. Wait for the reply before sending another job. A malformed matrix, out-of-range value, or UART framing error produces `ERR` and discards input through the next incoming LF. To retry, ensure the rejected input ends with LF and send both matrices again after the error reply.

## System architecture

![System architecture of the UART-connected matrix multiplier](matrix_multiplier_system_architecture.svg)

The [UART wrapper](matrix_multiplier_uart.sv) instantiates the [8N1 UART](uart_8n1.sv) and one multiplier core. The parser writes A and B directly into the core's operand arrays. Once both matrices are valid, it pulses `start` with the inferred `matrix_size` and waits for `done`. It then reads C in row-major order, converts each binary result to decimal using a shift-and-add-3 binary-to-BCD converter, and sends the output brackets, commas, signs, and digits.

Both cores calculate the same dot product for each output element.

```text
C[i][j] = sum of A[i][k] × B[k][j] for k = 0 through N-1
```

The cores share the same interface and use three 7×7 arrays for A, B, and C. The wrapper configures both with signed 16-bit operands, 32-bit products, and 35-bit accumulators. Each core reuses nine MACs to compute one output tile at a time. For a tile beginning at `(row_base, col_base)`, the active dimensions are `R = min(3, N - row_base)` and `S = min(3, N - col_base)`. MAC `(r,c)` computes `C[row_base+r][col_base+c]` across all `N` terms, including on partial edge tiles.

Both controllers latch the job size in `IDLE`, accumulate in `RUN`, and commit each tile to C on one `STORE` edge. They visit tiles left to right, then top to bottom. `busy` is high during `RUN` and `STORE`, and `done` pulses after the last tile is stored. The C read port is combinational.

### Systolic array

![Systolic matrix multiplier architecture](matrix_systolic_architecture.svg)

In [the systolic RTL](matrix_systolic_3x3.sv), A enters from the left and advances right through `a_pipe`. B enters from the top and advances down through `b_pipe`. Row `r` releases its A operand for term `k` at tick `k+r`, and column `c` releases its B operand at tick `k+c`. After the register hops, both operands reach MAC `(r,c)` at tick `k+r+c`.

The last active MAC consumes its last pair at tick `N+R+S-3`. Counting from tick zero and including the store edge, each tile takes **`N+R+S-1` cycles**.

### Distributed MAC array

![Distributed MAC matrix multiplier architecture](matrix_distributed_mac_architecture.svg)

In [the distributed MAC RTL](matrix_distributed_mac_3x3.sv), each A feed drives a row of MACs directly, and each B feed drives a column directly. At tick `k`, every active MAC accumulates its product for that same `k`. Together, the MACs add one outer product to the output tile each cycle. A tile takes **`N+1` cycles**, including the store edge.

For a 3×3 job, MAC `(2,2)` updates at ticks 4, 5, and 6 in the systolic core and ticks 0, 1, and 2 in the distributed core. Both cores select `N(R+S)` valid operand words per tile. The distributed design concentrates those selections into `N` cycles, while the systolic design staggers them and forwards values between neighbors.

## Build and verify

Open [the Quartus project](matrix_multiplier.qpf) in Quartus Prime Lite 22.1 and compile the `matrix_multiplier_uart` top level. To build the distributed MAC variant, set `USE_DISTRIBUTED_MAC = 1` in the wrapper and recompile. The project assigns the 50 MHz oscillator on R8, active-low KEY0 on J15, and both UART pins in the [Quartus settings](matrix_multiplier.qsf). The [timing constraints](matrix_multiplier.sdc) specify a 20 ns clock period.

- **Core simulation.** Both 16-bit cores received the same signed inputs and start pulse. All 83 output words per core matched a reference dot product across 3×3, 5×5, and 7×7 jobs.
- **UART simulation.** The [serial testbench](tb_matrix_multiplier_uart.sv) verifies the startup text byte for byte and tests all three sizes, signed limits, invalid input, and parser recovery. The testbench parameter `USE_DISTRIBUTED_MAC` selects which core to exercise.
- **Board verification.** The systolic build returned the startup prompt and the 3×3 result shown above over the physical UART. It also correctly multiplied signed 5×5 and 7×7 matrices by their identity matrices.

## Final experiment results

### Core latency at 50 MHz

The side-by-side simulation measured elapsed cycles from the rising edge that accepted `start` to the rising edge that asserted `done`. The interval includes tile stores. Input loading, result reads, and UART transmission fall outside the measurement.

| Matrix size | Tiles | Systolic cycles (time) | Distributed MAC cycles (time) | Distributed speedup |
| --- | ---: | ---: | ---: | ---: |
| 3×3 | 1 | 8 (160 ns) | 4 (80 ns) | 2.00× |
| 5×5 | 4 | 36 (720 ns) | 24 (480 ns) | 1.50× |
| 7×7 | 9 | 96 (1,920 ns) | 72 (1,440 ns) | 1.33× |

### Quartus post-fit results

Both builds used the same FPGA, UART wrapper, arithmetic widths, pin assignments, and 20 ns clock constraint. Resource counts cover the full UART top level. Timing estimates use the slow 1.2 V, 85 °C model.

| Metric | Systolic | Distributed MAC |
| --- | ---: | ---: |
| Logic elements | 13,981 | 13,088 |
| Dedicated logic registers | 3,932 | 3,836 |
| Embedded 9-bit multiplier elements | 18 | 18 |
| Setup slack at 50 MHz | 3.991 ns | 4.218 ns |
| Estimated maximum clock frequency | 62.46 MHz | 63.36 MHz |

The distributed MAC reduced core latency by **25–50%** and used **903 fewer logic elements (6.5%)** in this fit. Both builds met 50 MHz, so the speedup at the board clock comes from eliminating the systolic fill and drain cycles. At 115200 baud a single UART character takes about **86.8 µs**, while the longest compute run takes **1.92 µs**. Serial transfer dominates terminal turnaround.

## Detailed references

- [Systolic array guide](SYSTOLIC_ARRAY.md) and [distributed MAC guide](DISTRIBUTED_MAC.md) for RTL signal maps and worked schedules.
- [UART guide](UART_MATRIX_MULTIPLIER.md) for wiring and protocol details.
- [LaTeX report section](matrix_multiplier_report.tex) for experiment methodology and results.
