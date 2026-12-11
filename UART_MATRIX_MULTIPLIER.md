# UART matrix multiplier

The Quartus top-level entity is [matrix_multiplier_uart](matrix_multiplier_uart.sv). It defaults to the systolic multiplier. Set the wrapper parameter `USE_DISTRIBUTED_MAC = 1` to build with the distributed MAC core.

## Send a job from a serial terminal

Configure the serial port for **115200 baud, 8 data bits, no parity, 1 stop bit, and no flow control**. Open the terminal before resetting the board. The wrapper sends this prompt once after reset.

```text
Send matrix A, then matrix B. Both must be the same size (3, 5, or 7).
Example matrix format [[1,2,3],[4,5,6],[7,8,9]]
Use integers from -32768 to 32767. Press Enter after each matrix.
```

Wait for the prompt to finish, then send the matrices as two bracketed arrays.

```text
[[1,2,3],[4,5,6],[7,8,9]]
[[9,8,7],[6,5,4],[3,2,1]]
```

The board replies with one line containing `A × B`, terminated by CRLF.

```text
[[30,24,18],[84,69,54],[138,114,90]]
```

- The first row of A selects `N` for the job. Use **3, 5, or 7** elements per row and exactly that many rows in **both** matrices. You can choose a different `N` for the next job.
- Enter signed decimal integers from **−32768 to 32767**. Spaces, tabs, and line breaks are accepted between tokens. The two arrays can also be sent back-to-back as `[[…]][[…]]`. The final closing bracket of B starts the calculation.
- Wait for the full reply before sending another job. A malformed matrix, out-of-range input, or UART framing error produces `ERR` followed by CRLF. The receiver discards input through the next incoming LF. If your malformed input already ended with LF, send both matrices again after the error reply. Otherwise send an LF to finish recovery before retrying.
- The result uses signed 35-bit accumulation and is transmitted as decimal, with no padding.

## Quartus board setup

The Quartus project assigns the DE0-Nano's 50 MHz oscillator on FPGA pin R8 to `clk` and the active-low KEY0 pushbutton on J15 to `rst_n`. Connect a 3.3 V USB-to-UART adapter to the GPIO-0 header (JP1). The board's USB-Blaster connection is for programming. See the [DE0-Nano manual](https://www.ti.com/lit/ug/tidu737/tidu737.pdf#page=18) for header orientation.

| USB-to-UART adapter | DE0-Nano JP1 | FPGA signal |
| --- | --- | --- |
| TXD | Pin 2 | `uart_rx` (D3) |
| RXD | Pin 4 | `uart_tx` (C3) |
| GND | Pin 12 | Ground |

On Windows, select the USB-to-UART adapter's COM port. Press and release KEY0 with the port open to display the startup prompt. Enable local echo in your terminal if you want to see the characters you type. The FPGA sends the prompt and replies.

The hardware-tested [DE0-Nano bitstream](de0_nano_output/matrix_multiplier.sof) can be loaded with Quartus Programmer over USB-Blaster. JTAG programming with this file is temporary. Reload it after a power cycle.

The wrapper defaults to a **50 MHz** board clock. If you use another oscillator, set the `CLOCK_HZ` parameter and update the `clk` constraint in [matrix_multiplier.sdc](matrix_multiplier.sdc) to match. The UART bit period is rounded to the nearest whole number of clocks.

## RTL and simulation

```text
uart_rx → UART receiver → matrix parser → A/B memories
                                              ↓
                                      multiplier core
                                              ↓
uart_tx ← UART transmitter ← decimal formatter ← C memory
```

The parser writes an input element when its delimiter arrives. After B closes, it pulses the core's `start` and waits for `done`. The output logic addresses C in row-major order, converts each binary result to decimal, and sends brackets, commas, and digits as the UART becomes ready.

[tb_matrix_multiplier_uart.sv](tb_matrix_multiplier_uart.sv) drives serial bits into `uart_rx` and verifies the bytes on `uart_tx`. It uses a faster simulation baud setting and covers all three dimensions, signed limits, large signed results, invalid input, and recovery.
