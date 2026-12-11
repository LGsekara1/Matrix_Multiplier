# Distributed MAC matrix multiplier

RTL: [matrix_distributed_mac_3x3.sv](matrix_distributed_mac_3x3.sv) · Related design: [Systolic array](SYSTOLIC_ARRAY.md)

## Concept

The module computes signed integer matrix multiplication, `C = A × B`, for square matrices of size `n = 3, 5, or 7`. A multiply-accumulate (MAC) unit multiplies two operands and adds their product to a running sum.

```text
C[i][j] = sum over k = 0 … n-1 of A[i][k] × B[k][j]
```

The design distributes the outputs of a tile across nine MACs arranged as a 3×3 grid. Each active MAC owns one output element. At index `k`, the controller broadcasts the relevant column of `A` across the tile rows and the relevant row of `B` down the tile columns. The current products form an outer product of those two operand vectors. Adding one outer product per tick builds the full tile. For larger matrices, the controller reuses the nine MACs at successive output tile locations.

## Architecture

![Block architecture of the 3x3 distributed MAC matrix multiplier](matrix_distributed_mac_architecture.svg)

Editable source: [matrix_distributed_mac_architecture.excalidraw](matrix_distributed_mac_architecture.excalidraw).

### Per-tick data and compute relationships

```text
For each RUN tick k:

a_mem[row_base+r][k] ──→ a_feed[r] ──→ x of every MAC in row r
b_mem[k][col_base+c] ──→ b_feed[c] ──→ y of every MAC in column c

At each active MAC(r,c): acc[r][c] ← acc[r][c] + x × y
At the STORE edge:       c_mem[row_base+r][col_base+c] ← acc[r][c]
```

Each row feed directly drives three `x` inputs, and each column feed directly drives three `y` inputs. The same `tick` indexes all operand reads, so all active MACs update on the same edge with products for the same `k`.

| RTL element | Role |
| --- | --- |
| `a_mem`, `b_mem`, `c_mem` | Three 7×7 arrays with fixed dimensions and zero-based row and column addresses. |
| `a_feed[0:2]` | Combinational row feeds. Active lane `r` reads `a_mem[row_base+r][tick]` in `RUN`. |
| `b_feed[0:2]` | Combinational column feeds. Active lane `c` reads `b_mem[tick][col_base+c]` in `RUN`. |
| `g_row[r].g_col[c]` | One MAC per local tile position. Its signed operands are connected directly to `a_feed[r]` and `b_feed[c]`. |
| `product`, `acc[r][c]` | A signed `2*DATA_WIDTH`-bit product and a signed `ACC_WIDTH`-bit accumulator for that position. |
| `n`, `row_base`, `col_base`, `rows`, `cols`, `tick` | Latched job size, tile origin, combinational tile dimensions, and current inner-product index. |

The module defaults to `DATA_WIDTH = 16` and `ACC_WIDTH = 2*DATA_WIDTH + 3` (35 bits). The default accumulator formula accommodates a signed sum of up to seven full-width products.

## Algorithm and control

1. **`IDLE`**. A rising edge with `start = 1` and `matrix_size` equal to 3, 5, or 7 latches `n`, sets both tile bases and `tick` to zero, and enters `RUN`.
2. **Select the tile bounds**. The combinational logic sets `rows = min(3, n - row_base)` and `cols = min(3, n - col_base)`. MAC `(r,c)` is active when `r < rows` and `c < cols`. It computes `C[row_base+r][col_base+c]`, with every active MAC accumulating across all `n` terms even at a partial edge tile.
3. **`RUN`**. At tick `k`, the feeds read one operand per active row and column. Inactive feed lanes supply zero. For each active MAC, the rising edge implements `acc[r][c] <= acc[r][c] + A[row_base+r][k] * B[k][col_base+c]`. The controller increments `tick` until `tick = n-1`. The edge that adds the final product also changes the state to `STORE`.
4. **`STORE`**. The next rising edge copies the valid `acc[r][c]` values into `c_mem[row_base+r][col_base+c]` and clears the accumulators. Nonblocking assignments let the memory writes use the completed values from before that edge. The controller resets `tick` and advances the column base by 3. When the tile row is exhausted, it advances the row base by 3 and resets the column base to 0. After the final tile, it returns to `IDLE` and asserts `done`.

### Worked 3×3 schedule

The [testbench](tb_matrix_multiplier.sv) defines `A[i][j] = B[i][j] = i+j`. For MAC(1,2), the table shows the operands and the accumulator after each rising edge in `RUN`. All nine MACs follow this same tick schedule with their own row and column operands.

| `tick` | `a_feed[1]` | `b_feed[2]` | Product | `acc[1][2]` after the edge |
| ---: | ---: | ---: | ---: | ---: |
| 0 | 1 | 2 | 2 | 2 |
| 1 | 2 | 3 | 6 | 8 |
| 2 | 3 | 4 | 12 | 20 |

The next edge stores 20 in `C[1][2]` along with the other eight results. The current testbench selects the systolic DUT. To use the same stimulus for distributed MAC, select the commented distributed MAC instantiation in place of the systolic instantiation.

### Tile sizes and latency

Each tile takes `n` rising edges in `RUN` and one in `STORE`, including tiles with fewer than three valid rows or columns. The latency below is the number of clock periods from the rising edge that accepts `start` to the rising edge that asserts `done`. Operand loading and result reads are outside that interval.

| `n` | Tile heights and widths along each axis | Number of tiles | Start to done |
| ---: | --- | ---: | ---: |
| 3 | 3 | 1 | 4 cycles |
| 5 | 3, 2 | 4 | 24 cycles |
| 7 | 3, 3, 1 | 9 | 72 cycles |

## Using the interface

- Load every required element of `A` and `B` on rising edges with `rst_n = 1`, `busy = 0`, and `start = 0`. Assert `a_we` or `b_we` to select the target memory. Asserting both writes the two data inputs at the same `wr_row`, `wr_col` address. Addresses 0 through 6 are accepted on each axis.
- Pulse `start` for one clock with a supported `matrix_size`. `busy` is high in `RUN` and `STORE`. `done` is high for one cycle after the final store, when `busy` is already low.
- After `done`, use `rd_row` and `rd_col` to read the active `n × n` result through combinational `c_data`. A read address containing 7 produces zero. Other in-range addresses outside the job's result may contain old or uninitialized data.
- The synchronous active-low reset clears control and accumulators. Matrix memories retain their contents across reset and between jobs.
