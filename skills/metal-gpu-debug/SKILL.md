---
name: metal-gpu-debug
description: Debug, capture, and profile Apple Metal compute kernels and LLM inference on M4 and macOS 27. Use for wrong outputs, GPU command failures, hangs, performance regressions, shader validation, metallib build issues, gpucapture, gpudebug, metalperftrace, and Instruments Metal System Trace.
---

# Debug and profile Metal compute workloads

Start with the existing reproducer. Record the device, macOS and Xcode builds, MSL and deployment versions, framework or runtime backend, the smallest failing or representative workload, and the exact command. Label the queue, command buffer, encoders, pipeline, and resources where the host API supports labels. Use stable labels for prefill, decode, and dependent passes.

## Pick the diagnostic tool

| Symptom or question | First diagnostic | Evidence |
| --- | --- | --- |
| Shader build or pipeline creation fails | Check the selected SDK and `xcrun metal`, then inspect the full library or pipeline error. | Compiler flags, language and deployment target, entry point, exact diagnostic. |
| Command fails, GPU stalls, or output is incorrect | Run a small deterministic case with Metal API and Shader Validation. Record completion feedback and compare readback to a reference. | First failing binding or dispatch, error and encoder label, expected and actual values. |
| Need the bindings, geometry, data, or dependencies of one dispatch | Capture the smallest useful `.gputrace` with `gpucapture` or `MTLCaptureManager` and inspect it with `gpudebug` or Xcode. | Capture path, dispatch node, pipeline, buffer offsets and extents, and producer/consumer relationship. |
| Need to locate host gaps, overlaps, stalls, or resource allocation | Record Instruments Metal System Trace with `xctrace` for a representative release workload. Add signposts for prefill and decode where available. | CPU encode and submit intervals, GPU execution, gaps, and available bandwidth or occupancy counters. |
| Need a summary of a recorded macOS 27 performance window | Use `metalperftrace` when the recorded Metal sessions include the target workload. | `.atrc` path, time window, and the applicable process and metrics. |

## Diagnose and confirm

1. Run the environment and compiler checks in the [command reference](references/commands.md). If running on Linux or a host without the relevant Metal tools, use available source or reports and record which runtime checks require a supported Mac.
2. Reproduce once with validation and compare against the task's reference output. For corrupted tails inspect grid size, participating SIMD groups, buffer lengths and binding offsets. For incorrect quantization check element order and scale blocks. For intermittent faults check overlapping resources, residency, synchronization, and completion before CPU reuse.
3. Capture a single representative region after setup. For headless inference, capture the device or queue boundary or bracket the relevant command buffers with a labeled `MTLCaptureScope`. Include both sides of a dependency when investigating stale or missing data.
4. Inspect the dispatch on a compatible replay device, preferably the original chip and OS. Compare grid and threadgroup dimensions, pipeline/function, bound resources, and dependencies against the source. When a trace exposes only a symptom, confirm the hypothesis by changing one relevant setting or code path and repeating the reproducer.
5. Revalidate the change and use separate uninstrumented runs to quantify release performance. Save the original reproducer, exact commands, trace paths, the observed evidence, and before/after measurements under the task workspace's `profile/` or existing evidence directory.

See [M4 LLM Kernel Development](../metal-llm-kernel/SKILL.md) for portability, operator baselines, and workload validation. Apple documents the CLI tools, Xcode Metal debugger, and Instruments workflow on its [Metal developer tools page](https://developer.apple.com/metal/tools/).
