"""
uart_rx - receive and plot the Wadjet probe UART stream from the FPGA.

Frame format (produced by wadjet_uart_probe):
    [sync 4 bytes: 0xAABBCCDD, little-endian -> DD CC BB AA]
    [ch0 4 bytes][ch1 4 bytes]...[ch5 4 bytes]      (LSB first, signed)

Channel count/widths must match Nets/<...>_SNN_HW/snn_proj/wadjet_probe_cfg.sv
and the "SELECT UP TO 6 VALUES" block in snn_wadjet_probe.sv.

Plots are saved into the repository `workdir/` directory, inside a run folder named <net>_<YYYYmmdd_HHMMSS>

Usage:
    python uart_rx.py -h
    python uart_rx.py --port COM7 --count 10000
"""

import argparse
from datetime import datetime
from pathlib import Path

import serial
import serial.tools.list_ports
import matplotlib.pyplot as plt

# ----------------------------------------------------------------------------
# Frame / link configuration (must match the FPGA)
# ----------------------------------------------------------------------------
SYNC = b'\xDD\xCC\xBB\xAA'      # 0xAABBCCDD, little-endian on the wire
PORTS_CNT = 6
BYTES_PER_PORT = 4
PAYLOAD_BYTES = PORTS_CNT * BYTES_PER_PORT

DEFAULT_PORT = "COM7"
DEFAULT_NET = "WADJET_PROBE_SNN_HW"
BAUD = 115200
DEFAULT_COUNT = 500
DEFAULT_TIMEOUT = 5.0

# Channel metadata: (name, fractional bits). Order = bus channel order.
#   - FRAC_BITS must match the modules' parameters in that net (see Wadjet/docs/wadjet_debug_outputs.md)

# Currnet values are for WADJET_IN-1_IN3P-1_STP_STDP-1_GENS-2_SNN_HW net
#CHANNELS = [
#    ("dbg_neuron_0_u",           17),  # Soma_Izh u (Q15.17)
#    ("dbg_neuron_0_v",           17),  # Soma_Izh v (Q15.17)
#    ("dbg_neuron_1_conn",        17),  # Neuron_Izh input signal
#    ("dbg_neuron_1_v",           17),  # Neuron_Izh v
#    ("dbg_synapse_n0_n1_nt_y",   30),  # STP nt_y_o
#    ("dbg_synapse_n0_n1_weight", 20),  # STDP weight_o
#]

CHANNELS = [
    ("dbg_soma_pre_u",           17),  # Soma_Izh u (Q15.17)
    ("dbg_soma_pre_v",           17),  # Soma_Izh v (Q15.17)
    ("dbg_stp_nt_x",             30),  # Neuron_Izh input signal
    ("dbg_stp_nt_q",             30),  # Neuron_Izh v
    ("dbg_stp_nt_y",             30),  # STP nt_y_o
    ("stdp_weight",              20),  # STDP weight_o
]
assert len(CHANNELS) == PORTS_CNT, "CHANNELS must list one entry per bus channel"


# ----------------------------------------------------------------------------
# Paths
# ----------------------------------------------------------------------------
def find_repo_root(start: Path) -> Path:
    """Walk up until the repository root (has Ptah/ or .git/)."""
    for p in [start, *start.parents]:
        if (p / "Ptah").is_dir() or (p / ".git").exists():
            return p
    return start


SCRIPT_DIR = Path(__file__).resolve().parent
REPO_ROOT = find_repo_root(SCRIPT_DIR)
WORKDIR = REPO_ROOT / "workdir"


# ----------------------------------------------------------------------------
# Helpers
# ----------------------------------------------------------------------------
def read_exact(ser, n_bytes):
    """Block until exactly n_bytes are read."""
    buf = b''
    while len(buf) < n_bytes:
        chunk = ser.read(n_bytes - len(buf))
        if not chunk:
            raise TimeoutError("serial read timed out")
        buf += chunk
    return buf


def list_ports():
    ports = serial.tools.list_ports.comports()
    print("==== Detected ports ====")
    for p in ports:
        print("[-]", p.device, p.description)
    print("=" * 24)
    return ports


def fixed_to_float(val, frac_bits):
    """Signed fixed-point (Q<frac_bits>) -> float."""
    return val / float(1 << frac_bits)


def read_frame(ser):
    """Align to the next sync word and return PORTS_CNT signed ints."""
    window = read_exact(ser, len(SYNC))
    while window != SYNC:
        window = window[1:] + read_exact(ser, 1)

    payload = read_exact(ser, PAYLOAD_BYTES)
    values = []
    for i in range(PORTS_CNT):
        chunk = payload[i * BYTES_PER_PORT:(i + 1) * BYTES_PER_PORT]
        values.append(int.from_bytes(chunk, byteorder='little', signed=True))
    return values


def capture(ser, n_frames):
    """Collect n_frames; return a dict name -> list[float] (physical units)."""
    series = {name: [] for name, _ in CHANNELS}
    for k in range(n_frames):
        raw = read_frame(ser)
        for (name, frac), val in zip(CHANNELS, raw):
            series[name].append(fixed_to_float(val, frac))
        if (k + 1) % 50 == 0:
            print(f"  received {k + 1}/{n_frames} frames")
    return series


# ----------------------------------------------------------------------------
# Plotting
# ----------------------------------------------------------------------------
def plot_all(series, run_dir, net_name, show=True):
    """Save one combined figure + one figure per channel into run_dir."""
    x = range(len(next(iter(series.values()))))
    saved = []

    # Combined: one subplot per channel, stacked.
    fig, axes = plt.subplots(PORTS_CNT, 1, sharex=True,
                             figsize=(12, 2.4 * PORTS_CNT), dpi=150)
    for ax, (name, frac) in zip(axes, CHANNELS):
        ax.plot(x, series[name], linestyle='-', color='black',
                marker='o', markersize=2, markerfacecolor='red',
                markeredgecolor='red')
        ax.set_ylabel(f"{name}\nQ{31 - frac}.{frac}")
        ax.grid(True, alpha=0.3)
    axes[-1].set_xlabel("frame")
    fig.suptitle(f"Wadjet probe capture - {net_name}")
    fig.tight_layout(rect=(0, 0, 1, 0.98))
    combined = run_dir / "all_channels.png"
    fig.savefig(combined, dpi=300)
    saved.append(combined)

    # Individual figures.
    for i, (name, frac) in enumerate(CHANNELS):
        f = plt.figure(figsize=(12, 5), dpi=150)
        plt.plot(x, series[name], linestyle='-', color='black',
                 marker='o', markersize=2, markerfacecolor='red',
                 markeredgecolor='red')
        plt.title(f"channel {i}: {name}  (Q{31 - frac}.{frac})")
        plt.xlabel("frame")
        plt.ylabel(name)
        plt.grid(True, alpha=0.3)
        f.tight_layout()
        path = run_dir / f"ch{i}_{name}.png"
        f.savefig(path, dpi=300)
        saved.append(path)
        plt.close(f)

    for p in saved:
        print("saved:", p)

    if show:
        try:
            plt.show()
        except Exception as e:      # headless / no display
            print(f"(plot window not shown: {e})")


# ----------------------------------------------------------------------------
# Main
# ----------------------------------------------------------------------------
def main():
    ap = argparse.ArgumentParser(description="Plot the Wadjet probe UART stream.")
    ap.add_argument("--port", default=DEFAULT_PORT, help=f"serial port (default {DEFAULT_PORT})")
    ap.add_argument("--net", default=DEFAULT_NET, help=f"net name for the run folder (default {DEFAULT_NET})")
    ap.add_argument("--outdir", default=None, help="override output base dir (default: <repo>/workdir)")
    ap.add_argument("--count", type=int, default=DEFAULT_COUNT, help="frames to capture")
    ap.add_argument("--timeout", type=float, default=DEFAULT_TIMEOUT, help="serial read timeout (s)")
    ap.add_argument("--no-show", action="store_true", help="only save PNGs, do not open a window")
    args = ap.parse_args()

    list_ports()

    try:
        ser = serial.Serial(args.port, BAUD, timeout=args.timeout)
    except serial.SerialException as e:
        print(f"\nERROR: cannot open {args.port}: {e}")
        print("Use --port <COMx> with one of the ports listed above.")
        return 1

    print(f"\nListening on {args.port} @ {BAUD} ...")
    try:
        series = capture(ser, args.count)
    except (TimeoutError, KeyboardInterrupt) as e:
        print(f"\nStopped early: {e}")
        return 1
    finally:
        ser.close()

    print("Done.")

    base_dir = Path(args.outdir).resolve() if args.outdir else WORKDIR
    stamp = datetime.now().strftime("%Y%m%d_%H%M%S")
    run_dir = base_dir / f"{args.net}_{stamp}"
    run_dir.mkdir(parents=True, exist_ok=True)
    print("Run folder:", run_dir)

    plot_all(series, run_dir, args.net, show=not args.no_show)
    return 0


if __name__ == '__main__':
    raise SystemExit(main())
