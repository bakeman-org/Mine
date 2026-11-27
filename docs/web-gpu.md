# GPU browser frames

Window-backed `WKWebView` and legacy `WebView` share one persistent browser session.
When public WPEPlatform 2.54 or newer is available, its DMA-BUF frames pass through
SCM_RIGHTS to the Native process and directly into the window's existing GPU canvas.
The guest receives an opaque frame token and dimensions, never Linux descriptors.
No browser snapshot, CPU pixel conversion or UI texture upload is required on this
path. This describes browser frame sharing, not every browser subsystem or every
macOS application.

The producer and UI renderer must refer to the same actual DRM/PCI GPU. XRGB/ARGB
formats include all plane strides, offsets and DRM modifiers; compressed Intel
allocations can use multiple planes. The producer native fence is imported into
EGL, and each GPU consumer returns a native fence. Window presentation acknowledges
`rendered`; producer reuse follows the last guest reference and completion of every
consumer fence. Fence completion runs outside the guest GUI thread. Unused frames
are discarded explicitly. Connection shutdown terminates the producer instead of
returning an unsafe buffer for reuse. A CPU drawing context requests an explicit
snapshot; a software WPE producer can publish SHM frames. These fallbacks perform
CPU work and are reported as such.

Mouse, keyboard, committed text and scrolling use real platform events. Coordinates
remain CSS units; the backing scale changes the rendered allocation and
`devicePixelRatio`, not input coordinates. The GTK backend retains the same session
protocol and remains available when the optional WPE dependency is absent.

## Dependency preparation

A system `wpe-webkit-2.0 >= 2.54` is preferred. On a compatible x86_64 Linux host, the
optional locked Arch Linux dependency can be prepared without installing packages:

```sh
python3 tools/fetch_wpe.py
cmake -S . -B build
```

The download's version, size and SHA256 are locked in
`tools/dependencies/wpewebkit.json`; the extracted prefix is cached under
`.cache/host-wpe`; the tool checks its linkage against the host libraries. Existing downloads can be reused with `--archive PATH`.
`MINE_WPE_PREFIX=/path/to/prefix` also accepts a compatible local installation
containing `include/wpe-webkit-2.0` and `lib`. Host GLib, libsoup, EGL and other
ordinary runtime libraries remain system dependencies.

For a prefix whose subprocess paths are compiled for `/usr`, CMake copies its
runtime libraries, subprocesses, dependency metadata and available license files
into `build/host-wpe`. A relocatable launcher provides a read-only `/usr/lib`
overlay in the child namespace; it does not modify the host filesystem. Installation
copies that payload alongside the helper under the chosen installation prefix.
If the payload or the required bubblewrap overlay support is absent, the launcher
executes the GTK helper on the same socket before any browser greeting. WPE device
initialization failure has the same early fallback. Later process failures retain
their real error semantics.

`MINE_WEB_ENGINE=gtk` explicitly selects GTK. `MINE_WEB_ENGINE=wpe` requires an
available WPE helper; its ordinary device/CPU fallback semantics still apply.
`MINE_TRACE_GPU_UI=1` reports real device identity, imported formats, native buffer
acknowledgements, CPU snapshot/SHM counts and UI readback/upload statistics. Verify
these together with actual visible pixels; the presence of an FD alone is not
proof of a successful shared GPU frame.
