# How to set up debug output (Wadjet probe)

This guide shows, step by step, how to observe signals from your network on the PC.

**Steps:**
1. Choose which signals to look at, in the net using Wadjet monitor and taps (FPGA side);
2. Tell the PC script how to decode them;
3. Program the board and run the script to get charts.

---

## The big picture

The network runs on a slow clock (`slow_clk`). The Wadjet probe sits next to it on the fast clock (`clk_i`) and, once per network tick, grabs up to 6 values, packs them into one UART frame, and sends it to the PC:

```mermaid
flowchart LR
    CLK(["clk_i = 100 MHz<br/>Basys3 pin W5 (fast)"])

    subgraph FAST["FPGA - FAST domain (clk_i)"]
        direction TB
        DIV["clk_divider"]
        BUFG["BUFG"]
        SYNC["tick_pulse_sync<br/>(2-FF CDC)"]
        PROBE["wadjet_uart_probe<br/>monitor + UART TX"]
    end

    subgraph SLOW["FPGA - SLOW domain (slow_clk = network tick)"]
        direction TB
        GEN["signal_generator_const<br/>(stimulus)"]
        SOMA["soma_izh (pre / post)"]
        STP["stp"]
        STDP["stdp"]
        SYNAP["stp_stdp_synapse"]
    end

    BUS["wadjet_probe_if<br/>probe.value[0..5]"]
    PC["PC - uart_rx.py<br/>decode + matplotlib"]

    CLK -->|clk_i| DIV
    DIV -->|slow_clk_raw| BUFG
    BUFG -->|slow_clk| GEN
    BUFG -->|slow_clk| SOMA
    BUFG -->|slow_clk| STP
    BUFG -->|slow_clk| STDP
    BUFG -->|slow_clk| SYNAP

    GEN -->|signal_i| SOMA
    SOMA -->|spike_pre / spike_post| STP
    SOMA -->|spike_pre / spike_post| STDP
    STP -->|nt_y_o| SYNAP
    STDP -->|weight_o| SYNAP

    SOMA -.->|dbg_u_o / dbg_v_o| BUS
    STP -.->|dbg_nt_x / z / q, nt_y_o| BUS
    STDP -.->|dbg_trace_pre / post| BUS
    SYNAP -.->|dbg_weight_o| BUS

    BUS -->|"up to 6 values, one snapshot per tick"| PROBE
    BUFG -.->|slow tick| SYNC
    SYNC -.->|snap_req| PROBE
    PROBE -->|"UART @115200 (RsTx, pin A18)"| PC
```

Both sides must agree on two things:

| Must agree                     | FPGA side (net)                           | PC side (`uart_rx.py`) |
|--------------------------------|-------------------------------------------|------------------------|
| How many values (channels)     | `PROBE_PORTS_CNT`                         | `PORTS_CNT`            |
| What each value is + its scale | order of `probe.value[]` + `PROBE_WIDTHS` | `CHANNELS` table       |

If they don't match, the chart is wrong (garbage, shifted, or mis-scaled).

**Vocabulary**

- **net** — one concrete, synthesizable network (its own top, clocking, XDC).
- **tap** / **debug output** — an extra output-only port a module exposes so its inner signal can be observed (they are all named `dbg_*`).
- **channel** — one of the up to 6 slots on the probe bus.
- **Q format** — fixed-point scaling.


## 1. Add the debug to the net (FPGA side)

Edit two files, both in the net's `src/`:

```
Nets/<YOUR_NET>/<...>_proj/src/
├── snn.sv      # The net top - Which signals go on the bus
└── wadjet_probe_cfg.sv      # The config  - How many channels, how wide
```

### 1.2. Choose the signals in the net top file (snn.sv)

Every loggable signal is exposed as a `dbg_*` output. The full list (and what each means) is in `docs/wadjet_debug_outputs.md`

```systemverilog
/* =====================================================================
*  SELECT UP TO 6 VALUES
*  Width of channel N must equal PROBE_WIDTHS field N in wadjet_probe_cfg.
* ===================================================================== */
assign probe.value[0] = dbg_neuron_0_u;            //  32b : Soma_Izh u
assign probe.value[1] = dbg_neuron_0_v;            //  32b : Soma_Izh v
assign probe.value[2] = dbg_neuron_1_conn;         //  32b : Neuron_Izh input signal
assign probe.value[3] = dbg_neuron_1_v;            //  32b : Neuron_Izh v
assign probe.value[4] = dbg_synapse_n0_n1_nt_y;    //  32b : STP nt_y_o
assign probe.value[5] = dbg_synapse_n0_n1_weight;  //  32b : STDP weight_o
```

Change the right-hand side to the signals that must to be exposed. The signals must already be connected to real wires in your net.

**Rules:**

- Channel index `[0]` is the first value the PC sees, `[1]` the second, and so on.
- Every value you assign must not be wider than the bus slot (`PROBE_MAX_WIDTH`). Wider values are truncated.
- Only use up to `PROBE_PORTS_CNT` channels.

> If you want to log a single spike (`spike_o`) (1 bit), pad it to the slot width:
> ```systemverilog
> assign probe.value[4] = {63'b0, spike_pre}; // 1-bit flag in a 64-bit slot
> ```

### 1.3. Set the channel count and widths in the config

Open `wadjet_probe_cfg.sv`:

```systemverilog
package wadjet_probe_cfg;

    /* Number of bus channels (task limit: maximum 6 values) */
    localparam int PROBE_PORTS_CNT = 6;

    /* Bus slot width - must be >= the widest selected signal */
    localparam int PROBE_MAX_WIDTH = 32;

    /* Bits per width field (leave as is) */
    localparam int PROBE_WIDTH_FIELD = 8;

    /* {ch5, ch4, ch3, ch2, ch1, ch0} - one 8-bit field per channel, in bits.
     * A width of 0 DISABLES the channel (its bytes are not sent). */
    localparam logic [PROBE_PORTS_CNT*PROBE_WIDTH_FIELD-1:0] PROBE_WIDTHS = {
        8'd32,  // ch5
        8'd32,  // ch4
        8'd32,  // ch3
        8'd32,  // ch2
        8'd32,  // ch1
        8'd32   // ch0
    };

endpackage
```

**Rules:**

- `PROBE_WIDTHS` field `N` must equal the real bit-width of the signal that assigned to `probe.value[N]`. Here all six are 32-bit signals, so all `8'd32`.
- The literal is written most-significant channel first: `{ch5, ..., ch0}`.
- `PROBE_MAX_WIDTH` must be more than the widest selected signal (64 is a safe default, but you may lower it to save registers).
- Set a field to `0` to disable a channel (e.g. `{32, 0, 0, 0, 0, 32}` sends only ch0 and ch5).

---

## 2. How to determine the Q format

> Q format: `Q<integer_bits>.<FRAC_BITS>`, where `integer_bits = total_width − FRAC_BITS`.

The probe sends the raw integer bits. To turn that back into the "real" number, the signal's fractional bit count (`FRAC_BITS`) must be known.

```
real_value = raw_signed_integer / 2^(FRAC_BITS)
```

- `raw_signed_integer` is what the FPGA sent.
- `FRAC_BITS` is the module parameter used where that module is instantiated in the net.

### Where to find `FRAC_BITS`

The `FRAC_BITS` values come from the parameters you pass when instantiating each module in the net. If you change them there, the Q format changes too - always read them from the net, not from a comment.
Look at the instantiation in the net top. Example from `snn.sv`:

```systemverilog
    (* dont_touch = "true" *) soma_izh #(
        .BIT_WIDTH(32),
        .FRAC_BITS(17)  // <-- fractional bits
    ) neuron_0 (
        ...
    );
```

So `neuron_0`'s outputs are `Q15.17` (`32 − 17 = 15` integer bits incl. sign).

### 3. Setup the software `Wadjet/SW/uart_rx.py`

Near the top there are three things that must match net config.

#### 3.1. `PORTS_CNT`

```python
PORTS_CNT = 6
```

This must equal the number of enabled channels on the bus (same as the count of non-zero `PROBE_WIDTHS` fields that actually is used).

#### 3.2. `BYTES_PER_PORT`

```python
BYTES_PER_PORT = 4
```

32-bit channel = `4 * 8bit`

#### 3.3. The `CHANNELS` table (names + Q formats)

```python
# (name, fractional bits) - same order as probe.value[0..5]
CHANNELS = [
    ("dbg_neuron_0_u",           17),  # Soma_Izh u (Q15.17)
    ("dbg_neuron_0_v",           17),  # Soma_Izh v (Q15.17)
    ("dbg_neuron_1_conn",        17),  # Neuron_Izh input signal
    ("dbg_neuron_1_v",           17),  # Neuron_Izh v
    ("dbg_synapse_n0_n1_nt_y",   30),  # STP nt_y_o
    ("dbg_synapse_n0_n1_weight", 20),  # STDP weight_o
]
```

- **Order** must be exactly the order of `probe.value[0], [1], ...`.
- **Name** is just the label on the chart.
- **Fractional bits** is the `FRAC_BITS`.

`SYNC` (`b'\xDD\xCC\xBB\xAA'`) no need to change if `SYNC_WORD` was not changed in the probe instantiation.

---

## 4. Run hardware + software

### 4.1. Build the bitstream and program the board

1. In the repo root, run Ptah and generate the TCL for net:
   `Ptah/ptah.py` → `menu 3. Generate TCL script(s)` → select net => The script is written into `workdir/`
2. In Vivado, run that TCL, set the top module, and run `Generate Bitstream`. Confirm timing is met (WNS ≥ 0) and there are no fatal DRC errors.
3. Open `Hardware Manager` → `Auto Connect`.
4. `Program device` with `..._proj` implementation `.bit`.
5. Release reset to run HW: `rstn_i` is on the slide switch R2 (= SW15)

### 4.2. Setup software

#### Install Python dependencies (once)

```
pip install pyserial matplotlib
```

#### Find the COM port

```
python Wadjet\SW\uart_rx.py
```

Look for the Basys3 / "USB Serial" entry, then pass it as option:

```
python Wadjet\SW\uart_rx.py --port COM7
```

Baud is fixed at 115200 (matches the FPGA) - do not change it.

### 4.3 Run HW+SW and get charts

- Flip SW15 up to run FPGA. The network now ticks and the probe streams a frame every tick.

- Run software: `python Wadjet\SW\uart_rx.py --port COM7 --count 5000`

What happens:

- The script aligns on the `0xAABBCCDD` sync word,
- Reads N frames (default 500, in the example above - 5000),
- Saves charts into a per-run folder in the repo `workdir/`:

```
workdir/WADJET_<...>_SNN_HW_<YYYYmmdd_HHMMSS>/
├── all_channels.png  # all channels stacked
├── ch0_<name>.png
├── ch1_<name>.png
└── ...
```

- Finaly it opens a plot window (add `--no-show` to only save files).

Useful options: `--count 1000`, `--timeout 5`, `--outdir <path>`.

---

## 5. Quick checklist

FPGA side:

- Picked `dbg_*` signals (see `docs/wadjet_debug_outputs.md`).
- Assigned them in `probe.value[0..N]` in `snn.sv`.
- Set matching `PROBE_WIDTHS` (and `PROBE_PORTS_CNT`) in `wadjet_probe_cfg.sv`.
- Built the bitstream (timing met), programmed.

PC side (`Wadjet/SW/uart_rx.py`):

- `PORTS_CNT` = number of enabled channels.
- `BYTES_PER_PORT` = bytes per channel (`ceil(width/8)`).
- `CHANNELS` order matches `probe.value[]`. Each entry has the right `frac_bits` (= the module's `FRAC_BITS`).

Run:
- Fpga SW15 up;
- Run `Wadjet/SW/uart_rx.py` with the correct `--port`;
- Charts will be saved in the `workdir/<net>_<timestamp>/`.
