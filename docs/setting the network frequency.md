# Setting the network frequency

This covers both **usual nets** (no debug) and **nets with the Wadjet probe**.
Follow it top-to-bottom once; after that use the checklist at the end.

---

| Clock      | What it is                                                    | Who sets it         | Can you change it?                  |
|------------|---------------------------------------------------------------|---------------------|-------------------------------------|
| `clk_i`    | The board's **fast** oscillator (Basys3 pin **W5 = 100 MHz**) | The physical board  | **No** - it is fixed hardware       |
| `slow_clk` | The **network tick**: a slowed-down copy of `clk_i`           | `clk_divider` + XDC | **Yes** - this is the knob          |

Sia compute modules and some Thoth modules run on `slow_clk`. This clk can be adjusted to make the net work with specific frequency.

---

## Usual net (no Wadjet)

Reference example: `Nets/IN-1_IN3P-1_STP_STDP-1_GENS-2_SNN_HW`.

### Files to edit

#### 1: Net top src file (`Nets/<YOUR_NET>/snn_proj/src/snn.sv`)

Find the `clk_divider` instantiation and set `TARGET_FREQUENCY`:

```systemverilog
module snn #(
    ...
    parameter int BASE_FREQ = 100000000,   // Fast clock = clk_i (leave alone)
    parameter int SLOW_FREQ = 100,         // <--- CHANGE THIS VALUE (Hz)
)( ... );

logic slow_clk_raw;
logic slow_clk;

(* dont_touch = "true" *) clk_divider #(
    .TARGET_FREQUENCY(SLOW_FREQ),  // Driven by the parameter above
    .BASE_FREQUENCY(BASE_FREQ)    // This line can be omitted - 100_000_000 is the default value for BASE_FREQUENCY in clk_divider module
) clk_div (
    .clk_i(clk_i),
    .rstn_i(rstn_i),
    .slow_clk_o(slow_clk_raw)
);

BUFG u_bufg_slow_clk (
    .I (slow_clk_raw),
    .O (slow_clk)  // This clock is the result and can be used by other modules
);

...  // Network modules

endmodule
```

#### 2: Net constraints file (`Nets/<YOUR_NET>/snn_proj/constrs/Basys3.xdc`)

```tcl
set_property -dict {PACKAGE_PIN W5 IOSTANDARD LVCMOS33} [get_ports clk_i]
create_clock -period 10 -name clk_i -waveform {0 5} -add [get_ports clk_i]
create_generated_clock -name slow_clk -source [get_ports clk_i] -divide_by 100 [get_pins u_bufg_slow_clk/O]
#                                                                          ^^^ = divide_by
```

### Steps

1. Decide your target frequency, e.g. 1 MHz.
2. In `snn.sv` set `SLOW_FREQ` (the parameter) to pass it into the `clk_divider`. Do not touch `BASE_FREQ`.
3. In `Basys3.xdc` set `-divide_by` (`divide_by = BASE_FREQUENCY / TARGET_FREQUENCY = 100_000_000 / 1_000_000 = 100`).
4. Keep `BUFG u_bufg_slow_clk` instantiated, and keep its instance name exactly `u_bufg_slow_clk` (the XDC references `[get_pins u_bufg_slow_clk/O]`).

---

## Net with the Wadjet probe

Reference example: `Nets/WADJET_IN-1_IN3P-1_STP_STDP-1_GENS-2_SNN_HW`.

### Why it's different: the probe needs a fast clock

The monitor + UART are clocked by fast `clk_i`, not `slow_clk`.
Reason: **Probe + UART** must be fast enough to send a complete snapshot of each net cycle to the PC.
Also, the UART builds its baud rate as `BAUD_DIV = CLK_FREQ / BAUD` (`Wadjet/HW/UART_HW/uart_proj/src/uart_tx8.sv:14`).
If the UART will be clocked with a 100 Hz `slow_clk`, then `BAUD_DIV = 100 / 115200 = 0` - the transmitter freezes.

So:
- **Compute modules** → `slow_clk` (slow, frequency knob).
- **Probe + UART** → `clk_i` (fast, fixed).

One frame is emitted per network tick, synchronized from `slow_clk` into `clk_i` via `snap_req`.

### Files to edit

#### 1: Net top src file (`Nets/<YOUR_NET>/snn_proj/src/snn.sv`)

```systemverilog
module snn #(
    ...
    parameter int BASE_FREQ = 100000000,   // Fast clock = clk_i (leave alone)
    parameter int SLOW_FREQ = 100,         // <--- CHANGE THIS VALUE (Hz)
    parameter int BAUD      = 115200       // Serial speed to the PC
)( ... );

    import wadjet_probe_cfg::*;

    /* -------- clk_divider -------- */
    logic slow_clk_raw;
    logic slow_clk;

    (* dont_touch = "true" *) clk_divider #(
        .TARGET_FREQUENCY(SLOW_FREQ),  // Driven by the parameter above
        .BASE_FREQUENCY(BASE_FREQ)     // This line can be omitted - 100_000_000 is the default value for BASE_FREQUENCY in clk_divider module
    ) clk_div (
        .clk_i(clk_i),
        .rstn_i(rstn_i),
        .slow_clk_o(slow_clk_raw)
    );

    BUFG u_bufg_slow_clk (
        .I (slow_clk_raw),
        .O (slow_clk)
    );

    /* -------- wadjet_uart_probe -------- */
    wadjet_probe_if #(
        .MAX_WIDTH(PROBE_MAX_WIDTH),
        .PORTS_CNT(PROBE_PORTS_CNT)
    ) probe ();

    ...  // Network modules

    /* Snapshot request pulse (Wadjet/HW/Tick_Pulse_Sync_HW) */
    wire snap_req;
    tick_pulse_sync u_snap_sync (
        .clk_src_i(slow_clk),
        .clk_dst_i(clk_i),
        .rstn_i  (rstn_i),
        .pulse_o (snap_req)
    );

    wadjet_uart_probe #(
        .CLK_FREQ (BASE_FREQ),  // = 100 MHz, matches fast clk_i
        .BAUD     (BAUD),
        ...
    ) probe_inst (
        .clk_i(clk_i),
        ...
    );

endmodule
```

#### 2: Net constraints file (`Nets/<YOUR_NET>/snn_proj/constrs/Basys3.xdc`)

```tcl
set_property -dict {PACKAGE_PIN W5 IOSTANDARD LVCMOS33} [get_ports clk_i]
create_clock -period 10 -name clk_i -waveform {0 5} -add [get_ports clk_i]
create_generated_clock -name slow_clk -source [get_ports clk_i] -divide_by 1000000 [get_pins u_bufg_slow_clk/O]
#                                                                          ^^^^^^^ = divide_by
```

### Steps

1. Decide your network tick, e.g. SLOW_FREQ = 100 Hz.
2. In `snn.sv` set `SLOW_FREQ` (the parameter) to pass it into the `clk_divider`. Do not touch `BASE_FREQ`.
3. In `Basys3.xdc` set `-divide_by` (`divide_by = BASE_FREQUENCY / TARGET_FREQUENCY = 100_000_000 / 100 = 1_000_000`).
4. Keep `BUFG u_bufg_slow_clk` instantiated, and keep its instance name exactly `u_bufg_slow_clk` (the XDC references `[get_pins u_bufg_slow_clk/O]`).

---

## Notes
> The `TARGET_FREQUENCY` you write in the net's `.sv` file and the `divide_by` you write in the net's `.xdc` file must describe the same frequency. Whenever you change one, change the other.

> Why `BUFG` + `create_generated_clock` are required?
>    `clk_divider`'s output is generated by ordinary logic. Clocking thousands of flip-flops with a plain logic wire is bad: it doesn't use the chip's dedicated global clock network. So:
>    1. Push the divided signal through a `BUFG` (global clock buffer) - a Xilinx primitive that does the routing properly.
>    2. Tell Vivado the resulting clock's frequency with `create_generated_clock` so timing is analyzed correctly.

## Limitations & pitfalls (read before changing anything)

> `TARGET_FREQUENCY == SLOW_FREQ`

1. **`TARGET_FREQUENCY` must be > 0**. Zero or negative is invalid.
2. **`TARGET_FREQUENCY` ≤ `BASE_FREQUENCY / 2`**. Above that (`>50 MHz`) the divider silently clamps and gives wrong output.
3. **Exact division only.** The result is exact only if `BASE_FREQUENCY` is divisible by `2 * TARGET_FREQUENCY`. Otherwise you get the nearest achievable frequency.
4. **`divide_by` must equal `BASE_FREQ / TARGET`**.
5. **Wadjet: keep `SLOW_FREQ` slow enough for the frame to fit.** A frame is `4 (sync) + sum(ceil(width/8))` bytes. With six 32-bit channels that is `4 + 24 = 28` bytes = 280 UART bits ≈ 2.4 ms at 115200 baud (`280 * 1 / 115200`). Slow clk period must be more than this time. So the practical ceiling is roughly `SLOW_FREQ < 400 Hz` for a clean one frame per tick.
6. **Wadjet: UART clock must stay fast**. `CLK_FREQ / BAUD` must be comfortably ≥ 1; with `CLK_FREQ = BASE_FREQ = 100 MHz` and `BAUD = 115200` it is `≈868`, which is healthy.

---

## Quick checklist

**Usual net:**
- `snn.sv`: set `SLOW_FREQ` (leave `BASE_FREQ`)
- `Basys3.xdc`: `create_clock -period 10` (clk_i) and `create_generated_clock -divide_by <BASE/TARGET>`
- `BUFG u_bufg_slow_clk` present, name matches XDC

**Wadjet net:**
- `snn_wadjet_probe.sv`: set `SLOW_FREQ` (leave `BASE_FREQ`)
- `Basys3.xdc`: `create_clock -period 10` (clk_i) and `create_generated_clock -divide_by <BASE/TARGET>`
- `BUFG u_bufg_slow_clk` present, name matches XDC
- Keep `SLOW_FREQ` low enough that `4 + payload_bytes` fits in one tick at `BAUD`
- Probe stays clocked by `clk_i` (`CLK_FREQ = BASE_FREQ`)

**Both:** `TARGET/SLOW > 0`, `≤ 50 MHz`, and `divide_by` matches the RTL parameter.
