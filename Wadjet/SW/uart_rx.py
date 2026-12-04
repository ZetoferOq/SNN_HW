"""
uart_rx - receive, log and plot the Wadjet probe UART stream from the FPGA.

Frame format (produced by wadjet_uart_probe):
    [sync 4 bytes: 0xAABBCCDD, little-endian -> DD CC BB AA]
    [ch0 4 bytes][ch1 4 bytes]...[ch5 4 bytes]      (LSB first, signed)

Channel count/widths must match Nets/<...>_SNN_HW/snn_proj/wadjet_probe_cfg.sv
and the "SELECT UP TO 6 VALUES" block in snn_wadjet_probe.sv.

Outputs (relative to the repository workdir/), one folder per run:
    workdir/<net>_<YYYYmmdd_HHMMSS>/plots/*.png                     plots
    workdir/<net>_<YYYYmmdd_HHMMSS>/traces/trace_ch<i>_<name>.txt   one value per line

Usage:
    python uart_rx.py  # Opens the GUI window
    python uart_rx.py --cli --port COM7 --count 10000
"""

import argparse
import os
import queue
import threading
import time
from datetime import datetime
from pathlib import Path

import serial
import serial.tools.list_ports

from matplotlib.figure import Figure

# GUI (optional: falls back to --cli if tkinter/matplotlib-Tk is unavailable)
try:
    import tkinter as tk
    from tkinter import ttk, messagebox
    from matplotlib.backends.backend_tkagg import FigureCanvasTkAgg, NavigationToolbar2Tk
    HAS_GUI = True
except Exception:  # no tkinter / no display
    HAS_GUI = False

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
POLL_MS = 20   # GUI serial poll period
DRAW_MS = 200  # GUI plot redraw period

# Channel metadata: (name, fractional bits). Order = bus channel order.
#   - FRAC_BITS must match the modules' parameters in that net (see Wadjet/docs/wadjet_debug_outputs.md)

# Values for WADJET_IN-1_IN3P-1_STP_STDP-1_GENS-2_SNN_HW net
#CHANNELS = [
#    ("dbg_neuron_0_u",           17),  # Soma_Izh u (Q15.17)
#    ("dbg_neuron_0_v",           17),  # Soma_Izh v (Q15.17)
#    ("dbg_neuron_1_conn",        17),  # Neuron_Izh input signal
#    ("dbg_neuron_1_v",           17),  # Neuron_Izh v
#    ("dbg_synapse_n0_n1_nt_y",   30),  # STP nt_y_o
#    ("dbg_synapse_n0_n1_weight", 20),  # STDP weight_o
#]

# Values for WADJET_PROBE_SNN_HW net
CHANNELS = [
    ("dbg_soma_pre_u",           17),  # Soma_Izh u (Q15.17)
    ("dbg_soma_pre_v",           17),  # Soma_Izh v (Q15.17)
    ("dbg_stp_nt_x",             30),  # STP nt_x   (Q2.30)
    ("dbg_stp_nt_q",             30),  # STP nt_q   (Q2.30)
    ("dbg_stp_nt_y",             30),  # STP nt_y   (Q2.30)
    ("stdp_weight",              20),  # STDP weight (Q12.20)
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
    return serial.tools.list_ports.comports()


def fixed_to_float(val, frac_bits):
    """Signed fixed-point (Q<frac_bits>) -> float."""
    return val / float(1 << frac_bits)


def read_frame(ser):
    """Align to the next sync word and return PORTS_CNT signed ints."""
    window = read_exact(ser, len(SYNC))
    while window != SYNC:
        window = window[1:] + read_exact(ser, 1)

    payload = read_exact(ser, PAYLOAD_BYTES)
    return [
        int.from_bytes(payload[i * BYTES_PER_PORT:(i + 1) * BYTES_PER_PORT],
                       byteorder='little', signed=True)
        for i in range(PORTS_CNT)
    ]


def capture(ser, n_frames):
    """Blocking capture of n_frames; return dict name -> list[float]."""
    series = {name: [] for name, _ in CHANNELS}
    for k in range(n_frames):
        raw = read_frame(ser)
        for (name, frac), val in zip(CHANNELS, raw):
            series[name].append(fixed_to_float(val, frac))
        if (k + 1) % 50 == 0:
            print(f"  received {k + 1}/{n_frames} frames")
    return series


# ----------------------------------------------------------------------------
# Saving
# ----------------------------------------------------------------------------
def save_traces(series, traces_dir):
    """Write one text file per channel into traces_dir. Returns list of paths."""
    traces_dir = Path(traces_dir)
    traces_dir.mkdir(parents=True, exist_ok=True)
    saved = []
    for i, (name, frac) in enumerate(CHANNELS):
        path = traces_dir / f"trace_ch{i}_{name}.txt"
        with open(path, "w", encoding="utf-8") as f:
            f.write(f"# trace ch{i}  {name}  Q{31 - frac}.{frac}  frac_bits={frac}\n")
            for v in series[name]:
                f.write(f"{v!r}\n")
        saved.append(path)
    return saved


def save_all_plots(series, plots_dir, net_name):
    """Save one combined figure + one figure per channel into plots_dir. Returns list of paths."""
    plots_dir = Path(plots_dir)
    plots_dir.mkdir(parents=True, exist_ok=True)
    n = len(next(iter(series.values())))
    x = list(range(n))
    saved = []

    fig = Figure(figsize=(12, 2.4 * PORTS_CNT), dpi=150)
    axes = fig.subplots(PORTS_CNT, 1, sharex=True)
    for ax, (name, frac) in zip(axes, CHANNELS):
        ax.plot(x, series[name], linestyle='-', color='black',
                marker='o', markersize=2, markerfacecolor='red', markeredgecolor='red')
        ax.set_ylabel(f"{name}\nQ{31 - frac}.{frac}")
        ax.grid(True, alpha=0.3)
    axes[-1].set_xlabel("frame")
    fig.suptitle(f"Wadjet probe capture - {net_name}")
    fig.tight_layout(rect=(0, 0, 1, 0.98))
    combined = plots_dir / "all_channels.png"
    fig.savefig(combined, dpi=300)
    saved.append(combined)

    for i, (name, frac) in enumerate(CHANNELS):
        f = Figure(figsize=(12, 5), dpi=150)
        ax = f.subplots(1, 1)
        ax.plot(x, series[name], linestyle='-', color='black',
                marker='o', markersize=2, markerfacecolor='red', markeredgecolor='red')
        ax.set_title(f"channel {i}: {name}  (Q{31 - frac}.{frac})")
        ax.set_xlabel("frame")
        ax.set_ylabel(name)
        ax.grid(True, alpha=0.3)
        f.tight_layout()
        path = plots_dir / f"ch{i}_{name}.png"
        f.savefig(path, dpi=300)
        saved.append(path)
    return saved


def output_run_dir(net_name, outdir=None):
    base = Path(outdir).resolve() if outdir else WORKDIR
    run_dir = base / f"{net_name}_{datetime.now().strftime('%Y%m%d_%H%M%S')}"
    run_dir.mkdir(parents=True, exist_ok=True)
    return run_dir


# ----------------------------------------------------------------------------
# CLI (headless) mode
# ----------------------------------------------------------------------------
def run_cli(args):
    print("==== Detected ports ====")
    for p in list_ports():
        print("[-]", p.device, p.description)
    print("=" * 24)

    try:
        ser = serial.Serial(args.port, BAUD, timeout=args.timeout)
    except serial.SerialException as e:
        print(f"ERROR: cannot open {args.port}: {e}")
        return 1

    print(f"Listening on {args.port} @ {BAUD} ...")
    try:
        series = capture(ser, args.count)
    except (TimeoutError, KeyboardInterrupt) as e:
        print(f"Stopped early: {e}")
        return 1
    finally:
        ser.close()

    print("Done.")
    run_dir = output_run_dir(args.net, args.outdir)
    for p in save_traces(series, run_dir / "traces"):
        print("trace:", p)
    for p in save_all_plots(series, run_dir / "plots", args.net):
        print("plot: ", p)
    return 0


# ----------------------------------------------------------------------------
# GUI mode
# ----------------------------------------------------------------------------
class ProbeGUI:
    def __init__(self, root, default_port, default_net):
        self.root = root
        self.root.title("Wadjet Probe RX")
        self.ser = None
        self.after_id = None
        self.capturing = False
        self.buf = bytearray()
        self.series = {name: [] for name, _ in CHANNELS}
        self.last_draw = 0.0
        self.reading = False
        self.rx_queue = None
        self.reader_thread = None
        self.reader_error = None
        self.run_dir = None  # Current run output folder
        self.run_iid = None  # Table row id of the current run

        self.port_var = tk.StringVar(value=default_port)
        self.net_var = tk.StringVar(value=default_net)
        self.count_var = tk.StringVar(value=str(DEFAULT_COUNT))
        self.status_var = tk.StringVar(value="Idle. Pick a port and press Start.")
        self.realtime_var = tk.BooleanVar(value=True)   # live plotting on/off

        self._build_ui()
        self._refresh_ports()
        self._draw(final=True)
        self.root.protocol("WM_DELETE_WINDOW", self._on_close)

    # ---- UI ----
    def _build_ui(self):
        top = ttk.Frame(self.root, padding=6)
        top.pack(side=tk.TOP, fill=tk.X)

        ttk.Label(top, text="Port:").pack(side=tk.LEFT)
        self.port_cb = ttk.Combobox(top, textvariable=self.port_var, width=12)
        self.port_cb.pack(side=tk.LEFT, padx=(2, 4))
        ttk.Button(top, text="Refresh", command=self._refresh_ports).pack(side=tk.LEFT, padx=(0, 10))

        ttk.Label(top, text="Net:").pack(side=tk.LEFT)
        ttk.Entry(top, textvariable=self.net_var, width=24).pack(side=tk.LEFT, padx=(2, 10))

        ttk.Label(top, text="Frames:").pack(side=tk.LEFT)
        ttk.Entry(top, textvariable=self.count_var, width=8).pack(side=tk.LEFT, padx=(2, 2))
        ttk.Label(top, text="(0 = until Stop)").pack(side=tk.LEFT, padx=(0, 10))

        self.start_btn = ttk.Button(top, text="Start", command=self._start)
        self.start_btn.pack(side=tk.LEFT)
        self.stop_btn = ttk.Button(top, text="Stop", command=self._stop, state=tk.DISABLED)
        self.stop_btn.pack(side=tk.LEFT, padx=4)

        # Realtime plot toggle: off = fast mode (no live redraw, progress bar only).
        self.realtime_chk = ttk.Checkbutton(top, text="Realtime plot",
                                            variable=self.realtime_var)
        self.realtime_chk.pack(side=tk.LEFT, padx=(10, 4))
        self.progress = ttk.Progressbar(top, mode='determinate', length=180)
        self.progress.pack(side=tk.LEFT, padx=4)

        # Status bar spans the bottom (packed before the side panel / plot area).
        status = ttk.Label(self.root, textvariable=self.status_var, anchor="w", padding=(6, 3))
        status.pack(side=tk.BOTTOM, fill=tk.X)

        # Side panel: table of all runs in this session.
        self._build_runs_panel()

        # Plot area fills the remaining space.
        self.fig = Figure(figsize=(9, 7), dpi=100)
        self.axes = self.fig.subplots(PORTS_CNT, 1, sharex=True)

        plot_frame = ttk.Frame(self.root)
        plot_frame.pack(side=tk.LEFT, fill=tk.BOTH, expand=True)
        self.canvas = FigureCanvasTkAgg(self.fig, master=plot_frame)
        self.canvas.get_tk_widget().pack(side=tk.TOP, fill=tk.BOTH, expand=True)
        NavigationToolbar2Tk(self.canvas, plot_frame).update()

    def _build_runs_panel(self):
        side = ttk.Frame(self.root, padding=(4, 4))
        side.pack(side=tk.RIGHT, fill=tk.Y)

        ttk.Label(side, text="Runs (this session)").pack(side=tk.TOP, anchor="w")

        table = ttk.Frame(side)
        table.pack(side=tk.TOP, fill=tk.BOTH, expand=True)

        self.runs_tree = ttk.Treeview(
            table,
            columns=("status", "path"),
            show="tree headings",
            height=24,
            selectmode="browse",
        )
        self.runs_tree.heading("#0", text="Name")
        self.runs_tree.heading("status", text="Status")
        self.runs_tree.heading("path", text="Path (double-click to open)")
        self.runs_tree.column("#0", width=200, anchor="w")
        self.runs_tree.column("status", width=90, anchor="center")
        self.runs_tree.column("path", width=320, anchor="w")

        sb = ttk.Scrollbar(table, orient="vertical", command=self.runs_tree.yview)
        self.runs_tree.configure(yscrollcommand=sb.set)
        self.runs_tree.pack(side=tk.LEFT, fill=tk.BOTH, expand=True)
        sb.pack(side=tk.RIGHT, fill=tk.Y)

        ttk.Button(side, text="Open selected folder",
                   command=self._open_selected_run).pack(side=tk.TOP, fill=tk.X, pady=(4, 0))
        self.runs_tree.bind("<Double-1>", lambda _e: self._open_selected_run())

    def _add_run_row(self, name, path):
        return self.runs_tree.insert("", tk.END, text=name, values=("In progress", path))

    def _set_run_status(self, iid, status):
        if iid is not None:
            self.runs_tree.set(iid, "status", status)

    def _open_selected_run(self):
        sel = self.runs_tree.selection()
        if not sel:
            return
        path = self.runs_tree.set(sel[0], "path")
        try:
            os.startfile(path)  # Windows
        except Exception:
            import subprocess
            import sys as _sys
            opener = "open" if _sys.platform == "darwin" else "xdg-open"
            try:
                subprocess.Popen([opener, path])
            except Exception as e:
                messagebox.showerror("Open folder", f"{path}\n{e}")

    def _refresh_ports(self):
        ports = [p.device for p in list_ports()]
        self.port_cb["values"] = ports
        if ports and self.port_var.get() not in ports:
            self.port_var.set(ports[0])

    # ---- serial session ----
    def _open_port(self, port):
        """Reopen the port fresh for every session (releases it when idle)."""
        # Non-zero timeout lets the reader thread notice the stop flag regularly.
        self.ser = serial.Serial(port, BAUD, timeout=0.1)
        try:  # enlarge the OS RX buffer (Windows/Posix) as an extra margin
            self.ser.set_buffer_size(rx_size=1 << 20, tx_size=1 << 16)
        except Exception:
            pass
        self.buf = bytearray()

    def _close_port(self):
        # Stop the reader first; closing the port unblocks any pending read().
        self.reading = False
        thread = self.reader_thread
        self.reader_thread = None
        if self.ser is not None:
            try:
                self.ser.close()
            except Exception:
                pass
            self.ser = None
        if thread is not None:
            thread.join(timeout=1.0)

    def _start(self):
        if self.capturing:
            return
        port = self.port_var.get().strip()
        if not port:
            messagebox.showerror("No port", "Select a serial port first.")
            return
        try:
            count = int(self.count_var.get())
        except ValueError:
            messagebox.showerror("Bad count", "Frames must be an integer (0 = until Stop).")
            return

        self.count = count
        self.net = self.net_var.get().strip() or DEFAULT_NET
        self.series = {name: [] for name, _ in CHANNELS}
        self.total_frames = 0

        try:
            self._open_port(port)
        except serial.SerialException as e:
            messagebox.showerror("Cannot open port", f"{port}: {e}\n\nIs it in use by another app?")
            self.ser = None
            return

        self.run_dir = output_run_dir(self.net)
        self.run_iid = self._add_run_row(self.run_dir.name, str(self.run_dir))

        '''
        Background reader: it only reads bytes and enqueues them, so a slow
        plot redraw can never stall the serial port (no RX overrun / dropped
        bytes, which would desync the frame parser and show up as noise).
        '''
        self.reader_error = None
        self.rx_queue = queue.SimpleQueue()  # Unbounded => Reader never blocks
        self.reading = True
        self.reader_thread = threading.Thread(target=self._reader_loop, daemon=True)
        self.reader_thread.start()

        self.capturing = True
        self.last_draw = 0.0
        self.start_btn.config(state=tk.DISABLED)
        self.stop_btn.config(state=tk.NORMAL)
        self.status_var.set(f"Listening on {port} @ {BAUD} ..."
                            + ("" if count <= 0 else f"  (target {count} frames)"))
        if count > 0:
            self.progress.config(mode='determinate', maximum=100, value=0)
        else:
            self.progress.config(mode='indeterminate', maximum=100)
            self.progress.start(50)

        self._draw(final=True)
        self.after_id = self.root.after(POLL_MS, self._poll)

    def _stop(self):
        if not self.capturing:
            return
        self.capturing = False
        if self.after_id is not None:
            try:
                self.root.after_cancel(self.after_id)
            except Exception:
                pass
            self.after_id = None
        self._close_port()  # Free the COM port for the next run
        try:
            self.progress.stop()
        except Exception:
            pass
        if self.count > 0:
            self.progress['value'] = 100
        self.start_btn.config(state=tk.NORMAL)
        self.stop_btn.config(state=tk.DISABLED)
        self._draw(final=True)
        self._save()

    def _reader_loop(self):
        """Background thread: read bytes and enqueue them. Never touches the GUI
        or does any slow work, so the OS serial buffer is always drained promptly."""
        while self.reading and self.ser is not None:
            try:
                n = self.ser.in_waiting
                data = self.ser.read(n) if n else self.ser.read(1)
            except Exception as e:
                if self.reading:  # Ignore errors caused by close()
                    self.reader_error = e
                break
            if data:
                self.rx_queue.put(data)

    def _poll(self):
        if not self.capturing:
            return

        if self.reader_error is not None:
            err = self.reader_error
            self.reader_error = None
            self.capturing = False
            self._close_port()
            self.start_btn.config(state=tk.NORMAL)
            self.stop_btn.config(state=tk.DISABLED)
            messagebox.showerror("Serial error", str(err))
            return

        # Drain whatever the reader thread has buffered (non-blocking).
        drained = False
        try:
            while True:
                self.buf.extend(self.rx_queue.get_nowait())
                drained = True
        except queue.Empty:
            pass
        if drained:
            self._parse_buffer()

        if self.count > 0:
            self.progress['value'] = min(100.0, 100.0 * self.total_frames / self.count)

        # Only redraw when realtime display is on; fast mode skips plotting.
        if self.realtime_var.get():
            now = time.time()
            if now - self.last_draw >= DRAW_MS / 1000.0:
                self.last_draw = now
                self._draw()

        if self.count > 0 and self.total_frames >= self.count:
            self._stop()
            return

        self.after_id = self.root.after(POLL_MS, self._poll)

    def _parse_buffer(self):
        need = len(SYNC) + PAYLOAD_BYTES
        while True:
            k = self.buf.find(SYNC)
            if k < 0:
                # Keep only the tail that could still start a sync word
                if len(self.buf) > len(SYNC) - 1:
                    del self.buf[:len(self.buf) - (len(SYNC) - 1)]
                return
            if k > 0:
                del self.buf[:k]
            if len(self.buf) < need:
                return
            payload = self.buf[len(SYNC):need]
            del self.buf[:need]
            for i, (name, frac) in enumerate(CHANNELS):
                raw = int.from_bytes(payload[i * BYTES_PER_PORT:(i + 1) * BYTES_PER_PORT],
                                     byteorder='little', signed=True)
                self.series[name].append(fixed_to_float(raw, frac))
            self.total_frames += 1
            self.status_var.set(f"Receiving... {self.total_frames} frames")

    # ---- drawing / saving ----
    def _draw(self, final=False):
        x = range(len(self.series[CHANNELS[0][0]]))
        for ax, (name, frac) in zip(self.axes, CHANNELS):
            ax.clear()
            ax.plot(x, self.series[name], linestyle='-', color='black',
                    marker='o', markersize=2, markerfacecolor='red', markeredgecolor='red')
            ax.set_ylabel(f"{name}\nQ{31 - frac}.{frac}", fontsize=8)
            ax.grid(True, alpha=0.3)
        self.axes[-1].set_xlabel("frame", fontsize=8)
        self.fig.suptitle("Wadjet probe capture")
        if final:
            self.fig.tight_layout(rect=(0, 0, 1, 0.98))
        self.canvas.draw_idle()

    def _save(self):
        run_dir = self.run_dir or output_run_dir(self.net)
        try:
            save_traces(self.series, run_dir / "traces")
            save_all_plots(self.series, run_dir / "plots", self.net)
        except Exception as e:
            self._set_run_status(self.run_iid, "Failed")
            self.status_var.set(f"Saved FAILED: {e}")
            return
        self._set_run_status(self.run_iid, "Done")
        self.status_var.set(
            f"Done. {self.total_frames} frames. Saved to {run_dir} (plots/ + traces/)"
        )

    def _on_close(self):
        self.capturing = False
        if self.after_id is not None:
            try:
                self.root.after_cancel(self.after_id)
            except Exception:
                pass
        self._close_port()
        self.root.destroy()


# ----------------------------------------------------------------------------
# Main
# ----------------------------------------------------------------------------
def main():
    ap = argparse.ArgumentParser(description="Wadjet probe UART receiver (GUI by default).")
    ap.add_argument("--cli", action="store_true", help="headless mode (no window)")
    ap.add_argument("--port", default=DEFAULT_PORT, help=f"serial port (default {DEFAULT_PORT})")
    ap.add_argument("--net", default=DEFAULT_NET, help=f"net name for the run folder (default {DEFAULT_NET})")
    ap.add_argument("--outdir", default=None, help="override output base dir (default: <repo>/workdir)")
    ap.add_argument("--count", type=int, default=DEFAULT_COUNT, help="frames to capture")
    ap.add_argument("--timeout", type=float, default=DEFAULT_TIMEOUT, help="serial read timeout (s)")
    args = ap.parse_args()

    if args.cli or not HAS_GUI:
        if not args.cli and not HAS_GUI:
            print("(GUI unavailable: tkinter/matplotlib-Tk not found; running --cli)")
        return run_cli(args)

    root = tk.Tk()
    ProbeGUI(root, args.port, args.net)
    root.mainloop()
    return 0


if __name__ == '__main__':
    raise SystemExit(main())
