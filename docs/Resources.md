# Resources

Click the CPU, GPU, RAM and disk strip to open Resources. The three tabs show up to six processes, ordered by CPU use, GPU time or memory footprint. Hover over a core for its load, a process for its PID or Network for the first local IPv4 address on an active Ethernet or Wi-Fi interface.

Ridgebar samples the summary roughly every two seconds and keeps up to 60 CPU and GPU readings in memory. Process and network sampling runs only while Resources is open. Rates need two readings. The demo uses static examples and skips the system probes.

## Reading the numbers

- CPU shows the percentage of non-idle ticks across all cores. The process list counts one fully occupied core as 100%, so a multithreaded process can exceed 100%. The one-minute load average is a separate measure.
- GPU shows the first IOAccelerator device's utilization, renderer and tiler counters where available. GPU memory is the driver's reported system memory in use. On a Mac with unified memory, it can overlap with RAM already counted.
- GPU time uses changes in each driver's AppUsage accumulatedGPUTime counter. Ridgebar matches clients by registry ID and combines their deltas by PID. The unit is milliseconds of GPU work per elapsed second. Work can overlap and the driver can omit clients, so the list cannot reconstruct total GPU utilization. When the driver supplies no per-client counters, the panel shows that GPU times are unavailable.
- Free RAM includes reclaimable cache. It is installed memory minus app, wired and compressed memory. The RAM tab also shows the system memory pressure level and swap in use. Process memory is the physical footprint reported by macOS. Memory uses binary units, with 1 GB equal to 1,073,741,824 bytes.
- Disk shows space currently available on the startup volume in decimal GB. Network sums the changes in 64-bit byte counters on active en* interfaces, with decimal units per second. New interfaces need a baseline. Virtual tunnel traffic is excluded to avoid counting the same transfer twice.

## Integration and privacy

ResourceStore.start() begins summary sampling. Dashboard changes the detailed property on entry to and exit from the Resources route. Hiding the panel returns to Home and detaches the view. Summary sampling continues so the menu bar, widgets and graphs have current data. ResourceStore.stop() cancels both loops. Closing details drops process names, PIDs and interface data. The sampler uses Mach, libproc, IOKit and system calls locally. It reads no command-line arguments and makes no network requests. macOS can restrict which processes and counters are visible.
