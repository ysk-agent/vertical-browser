#!/usr/bin/env python3
"""Measure the frame rate of the natively-hosted WebView on moto g05.

Finds the WebView's SurfaceFlinger layer, performs a 2s swipe, then
reads the --latency ring buffer and reports average fps plus how many
frames were slower than 30fps (33.3ms).

Usage: measure_fps.py [--device localhost:15555] [--swipe-ms 2000]
"""
import argparse
import subprocess
import sys
import time


def adb(device, *args):
    cmd = ["adb", "-s", device, *args]
    r = subprocess.run(cmd, capture_output=True, text=True, timeout=60)
    return r.stdout


def find_webview_layer(device):
    out = adb(device, "shell", "dumpsys", "SurfaceFlinger", "--list")
    for line in out.splitlines():
        line = line.strip()
        # The native WebView is a SurfaceView inside MainActivity.
        if "verticalbrowser" in line and (
            "SurfaceView" in line or "WebView" in line or "MainActivity" in line
        ):
            return line
    return None


def latency_timestamps(device, layer):
    out = adb(device, "shell", "dumpsys", "SurfaceFlinger", "--latency", layer)
    lines = [ln.strip() for ln in out.splitlines() if ln.strip()]
    if not lines:
        return None, []
    try:
        refresh_ns = int(lines[0])
    except ValueError:
        return None, []
    stamps = []
    for ln in lines[1:]:
        parts = ln.split()
        if len(parts) >= 1:
            try:
                stamps.append(int(parts[0]))
            except ValueError:
                pass
    # Drop zero / placeholder entries.
    stamps = [s for s in stamps if s > 0]
    return refresh_ns, stamps


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--device", default="localhost:15555")
    ap.add_argument("--swipe-ms", type=int, default=2000)
    ap.add_argument("--x1", type=int, default=360)
    ap.add_argument("--y1", type=int, default=1200)
    ap.add_argument("--x2", type=int, default=360)
    ap.add_argument("--y2", type=int, default=400)
    args = ap.parse_args()

    layer = find_webview_layer(args.device)
    if layer is None:
        print("No WebView layer found. Layers:")
        print(adb(args.device, "shell", "dumpsys", "SurfaceFlinger", "--list"))
        sys.exit(1)
    print(f"layer: {layer}")

    # Warm the buffer, then swipe and sample right after.
    _, before = latency_timestamps(args.device, layer)
    adb(
        args.device,
        "shell",
        "input",
        "swipe",
        str(args.x1),
        str(args.y1),
        str(args.x2),
        str(args.y2),
        str(args.swipe_ms),
    )
    time.sleep(0.3)
    refresh_ns, stamps = latency_timestamps(args.device, layer)
    if refresh_ns is None or len(stamps) < 5:
        print(f"not enough frames in the latency buffer ({len(stamps)})")
        sys.exit(1)

    # Keep only the frames presented during/just after the swipe:
    # the buffer holds the last 128 frames, so take the newest N that
    # fall within the swipe window plus a small tail.
    window_ns = (args.swipe_ms + 300) * 1_000_000
    newest = stamps[-1]
    recent = [s for s in stamps if newest - s <= window_ns]
    if len(recent) < 5:
        recent = stamps[-20:]
    intervals = [
        (recent[i + 1] - recent[i]) / 1e6 for i in range(len(recent) - 1)
    ]
    intervals = [iv for iv in intervals if 0 < iv < 1000]
    if not intervals:
        print("no usable frame intervals")
        sys.exit(1)
    mean_ms = sum(intervals) / len(intervals)
    fps = 1000.0 / mean_ms
    slow = sum(1 for iv in intervals if iv > 33.3)
    print(f"refresh period: {refresh_ns / 1e6:.2f} ms")
    print(f"frames in window: {len(recent)}")
    print(f"mean frame interval: {mean_ms:.1f} ms")
    print(f"average fps: {fps:.1f}")
    print(f"frames slower than 30fps: {slow}/{len(intervals)}")
    print(f"min interval: {min(intervals):.1f} ms, max: {max(intervals):.1f} ms")


if __name__ == "__main__":
    main()
