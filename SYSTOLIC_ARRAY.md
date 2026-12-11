# Systolic array matrix multiplier

RTL: [matrix_systolic_3x3.sv](matrix_systolic_3x3.sv) · Related design: [Distributed MAC](DISTRIBUTED_MAC.md)

## Concept

The module computes signed integer matrix multiplication, `C = A × B`, for square matrices of size `n = 3, 5, or 7`. Each output element is the dot product of a row of `A` and a column of `B`.

```text
C[i][j] = sum over k = 0 … n-1 of A[i][k] × B[k][j]
```

In a systolic array, processing elements exchange operands with their neighbors on each clock. Here, `A` travels right and `B` travels down. Each processing element holds its own partial sum until all products for its output element have arrived. The physical array is always 3×3. Larger matrices reuse it for successive output tiles, with every tile accumulating across the full inner dimension `n`.

## Architecture

![Block architecture of the 3x3 systolic matrix multiplier](matrix_systolic_architecture.svg)

Editable source: [matrix_systolic_architecture.excalidraw](matrix_systolic_architecture.excalidraw).

### PE-level data movement

```text
                 B feeds from b_mem
                b_feed[0]  b_feed[1]  b_feed[2]
                    ↓          ↓          ↓
a_feed[0] ──────→ PE(0,0) ─→ PE(0,1) ─→ PE(0,2)
                    ↓          ↓          ↓
a_feed[1] ──────→ PE(1,0) ─→ PE(1,1) ─→ PE(1,2)
                    ↓          ↓          ↓
a_feed[2] ──────→ PE(2,0) ─→ PE(2,1) ─→ PE(2,2)
   ↑
 A feeds from a_mem
```

Each internal horizontal hop uses an `a_pipe` register and each internal vertical hop uses a `b_pipe` register. During `STORE`, the controller writes the valid accumulators to `c_mem`.

| RTL element | Role |
| --- | --- |
| `a_mem`, `b_mem`, `c_mem` | Three 7×7 arrays with zero-based row and column addresses. Their declared dimensions are fixed across jobs. |
| `a_feed[0:2]`, `b_feed[0:2]` | Combinational boundary feeds. Feed lane `i` introduces term `k` at `tick = k + i`. Inactive lanes and out-of-range terms supply zero. |
| `g_row[r].g_col[c]` | One processing element at local tile position `(r,c)`. Its signed `x` input comes from the left boundary or neighbor, and `y` comes from the top boundary or neighbor. |
| `a_pipe[r][c]`, `b_pipe[r][c]` | Capture the current operands on each `RUN` edge so downstream neighbors see them at the next tick. |
| `product`, `acc[r][c]` | A signed `2*DATA_WIDTH`-bit product and a signed `ACC_WIDTH`-bit running sum. |
| `n`, `row_base`, `col_base`, `rows`, `cols`, `tick` | Latched job size, tile origin, combinational tile dimensions, and cycle index within the tile. |

The module defaults to `DATA_WIDTH = 4` and `ACC_WIDTH = 2*DATA_WIDTH + 3` (11 bits). The default accumulator formula accommodates a signed sum of up to seven full-width products. The testbench overrides the widths to 16 and 35 bits.

## Algorithm and control

1. **`IDLE`**. A rising edge with `start = 1` and `matrix_size` equal to 3, 5, or 7 latches `n`, sets the tile origin and `tick` to zero, and enters `RUN`.
2. **Select the tile bounds**. The combinational logic sets `rows = min(3, n - row_base)` and `cols = min(3, n - col_base)`. Processing element `(r,c)` is active when `r < rows` and `c < cols`. It computes `C[row_base+r][col_base+c]`.
3. **`RUN`**. At tick `t`, the left feed for row `r` selects `A[row_base+r][t-r]` and the top feed for column `c` selects `B[t-c][col_base+c]`, provided each inner index lies in `0 … n-1`. An `A` operand then travels `c` hops and a `B` operand travels `r` hops. Both operands for term `k` arrive at processing element `(r,c)` at tick `k+r+c`. Its accumulator updates only when `0 <= t-r-c < n` and the processing element is active.
4. **Finish the wavefront**. The bottom-right active processing element receives term `n-1` at `tick = (n-1) + (rows-1) + (cols-1) = n+rows+cols-3`. That edge accumulates the last product and changes the state to `STORE`.
5. **`STORE`**. The next rising edge copies the valid `acc[r][c]` values into `c_mem[row_base+r][col_base+c]`. The accumulator and pipeline registers clear on this same edge. SystemVerilog nonblocking assignments let the memory writes use the completed accumulator values from before the edge. The controller resets `tick` and advances the column base by 3. When the tile row is exhausted, it advances the row base by 3 and resets the column base to 0. After the final tile, it returns to `IDLE` and asserts `done`.

### Worked 3×3 schedule

The table shows the inner index `k` each processing element accumulates on a rising edge in `RUN`. A dash means the accumulator holds its value.

| `tick` | PE(0,0) | PE(0,1) | PE(1,2) | PE(2,2) |
| ---: | ---: | ---: | ---: | ---: |
| 0 | 0 | — | — | — |
| 1 | 1 | 0 | — | — |
| 2 | 2 | 1 | — | — |
| 3 | — | 2 | 0 | — |
| 4 | — | — | 1 | 0 |
| 5 | — | — | 2 | 1 |
| 6 | — | — | — | 2 |

The [testbench](tb_matrix_multiplier.sv) uses `A[i][j] = B[i][j] = i+j`. For PE(1,2), the products at ticks 3, 4, and 5 are `1×2`, `2×3`, and `3×4`. The accumulator reaches 20, which the `STORE` edge writes to `C[1][2]`.

### Tile sizes and latency

Each tile uses `n+rows+cols-2` rising edges in `RUN` and one in `STORE`. The latency below is the number of clock periods from the rising edge that accepts `start` to the rising edge that asserts `done`. Operand loading and result reads are outside that interval.

| `n` | Tile heights and widths along each axis | Number of tiles | Start to done |
| ---: | --- | ---: | ---: |
| 3 | 3 | 1 | 8 cycles |
| 5 | 3, 2 | 4 | 36 cycles |
| 7 | 3, 3, 1 | 9 | 96 cycles |

## Using the interface

- Load every required element of `A` and `B` on rising edges with `rst_n = 1`, `busy = 0`, and `start = 0`. Assert `a_we` or `b_we` to select the target memory. Asserting both writes the two data inputs at the same `wr_row`, `wr_col` address. Addresses 0 through 6 are accepted on each axis.
- Pulse `start` for one clock with a supported `matrix_size`. `busy` is high in `RUN` and `STORE`. `done` is high for one cycle after the final store, when `busy` is already low.
- After `done`, use `rd_row` and `rd_col` to read the active `n × n` result through combinational `c_data`. A read address containing 7 produces zero. Other in-range addresses outside the job's result may contain old or uninitialized data.
- The synchronous active-low reset clears control, accumulators, and pipeline registers. Matrix memories retain their contents across reset and between jobs.
