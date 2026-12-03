# LLM kernel design and measurement

## Representative workloads

Capture shapes at the real operator boundary. For linear layers, let `M` be the effective token rows, `K` the reduction dimension, and `N` the output channels. For attention, record batch, query length, visible KV length, query and KV heads, head dimension, and page or block size if applicable.

| Workload | First experiments | Evidence to collect |
| --- | --- | --- |
| Decode linear layer | Sweep GEMV or small GEMM at `M = 1` and representative continuous-batch sizes. Read packed weights and per-block scales in vector-friendly segments, dequantize at use, and reduce with SIMD groups. | Effective bytes moved including scales and metadata, GPU time, time per output token, and memory footprint. |
| Prefill linear layer and MLP | Sweep `M`, tile geometry, K-loop staging, and epilogue fusion. Compare the baseline with TensorOps for the same transpose, accumulation, and bias or activation semantics. | GPU time, logical FLOP/s, time to first token, and whether the intermediate store or dispatch was eliminated. |
| Attention and KV cache | Compare a tiled or online-softmax prefill path and a short-query decode path. Measure contiguous versus paged KV under the same policy. Keep softmax scores, running maxima and sums, and reductions in FP32 when the contract permits. | Latency by context length and batch, memory traffic by layout, peak KV size, and numerical error with long contexts. |
| RMSNorm, RoPE, gating, and cache writes | Start with a coalesced buffer kernel and SIMD reductions where needed. Fuse adjacent steps with matching ownership and memory traversal. | Bytes and dispatches saved, tail correctness, occupancy, and end-to-end impact. |

Memory bandwidth often limits small-batch decode, while weight reuse can make prefill more compute-intensive. Check both against the trace and the observed scaling with context, batch, and tile size. Use separate cases for a warm cache and a representative working set larger than cache when weight reuse would otherwise dominate the microbenchmark.

## Dispatch and memory

- Query the compute pipeline's `threadExecutionWidth`, `maxTotalThreadsPerThreadgroup`, and `staticThreadgroupMemoryLength`. Include dynamic threadgroup allocations in the device's scratch budget. Sweep threadgroup dimensions in whole SIMD groups where practical. For collective tiles, dispatch the required number of SIMD groups and predicate data access and writes at the edges. [Apple threadgroup and grid sizes](https://developer.apple.com/documentation/metal/calculating-threadgroup-and-grid-sizes).
- Keep every required lane at barriers or SIMD collectives. Mask invalid elements with an operation-appropriate identity and guard reads and writes for tails. For example, use zero for padded dot-product operands and handle all-masked attention rows under the operator's specified semantics.
- Reuse pipelines, weights, scratch, and KV allocations outside the timed loop. Compare `.shared` for CPU-visible data and `.private` for GPU-only resources using the same lifetime and upload policy. Record any copies, pack or repack costs, and working set pressure.
- Treat larger tiles and fusion as hypotheses. Compare the saved traffic and dispatches with additional live values, scratch, spills, serialization, or lower occupancy. For split-K and partitioned attention, include the reduction or merge pass in the candidate timing.

## Correctness cases

| Area | Required cases when applicable |
| --- | --- |
| Tensor and buffer layout | Small hand-checkable inputs, shape 1, non-multiple dimensions around tile and block boundaries, padded and transposed layouts, misaligned offsets where accepted, bounds or guard regions, and in-place behavior where part of the contract. |
| Low precision | Compare to the reference using the same packed bytes, nibble order, format, scale axis, scale factors, and zero-point conventions. Include zero, extreme scales, saturation, and cancellation. Evaluate the error introduced by weight quantization against the unquantized model separately from the kernel's numerical error. |
| Attention and cache | Causal and padding masks, ragged lengths, all-masked queries, GQA head mapping, positions and page boundaries, cache extension and reuse, and the maximum supported context. Compare the output and updated cache state. |
| Synchronization | Run repeated submissions and overlapping in-flight calls using the supported contract. Test write-to-read handoff and scratch reuse with the same queues and events used in production. |

Use the task's absolute and relative tolerances and its NaN/Inf policy. Record the worst error, its input or output location, and the failing shape. For values near zero, check absolute error or use a documented denominator floor for reported relative error. Run the same cases on each backend the change affects.

## Benchmark and report

1. Keep the same input seed, numeric contract, layouts, resource residency, release build settings, and workload boundaries for baseline and candidate. If amortized weight packing differs, report it alongside steady-state timings. Record the warmed sample count, thermal or power conditions when relevant, and any skipped cases.
2. Measure end-to-end elapsed time through GPU completion with a monotonic clock. For GPU command-buffer intervals use `gpuStartTime` and `gpuEndTime` on a completed classic `MTLCommandBuffer`, or the timestamps in `MTL4CommitFeedback` for a Metal 4 commit. A multi-dispatch interval describes the whole submission. Attribute individual dispatches with a trace or supported counter sampling. [Classic GPU timing](https://developer.apple.com/documentation/metal/mtlcommandbuffer/gpustarttime), [Metal 4 commit feedback](https://developer.apple.com/documentation/metal/mtl4commitfeedback).
3. Report p50 and tail latency using enough samples to interpret the percentile. For end-to-end inference label prefill and time to first token separately from steady-state decode throughput, batch throughput, and per-request latency. For dense GEMM use `2*M*N*K / seconds` for logical FLOP/s. For data movement, state the byte-count model including scales and intermediates. Report measured DRAM traffic only when the evidence comes from an available counter.
4. Keep the reproducer command, environment snapshot, benchmark rows, and trace summaries in the task workspace. Use KDA's `benchmark.csv`, `candidates.jsonl`, and `profile/` conventions when the task has no existing scheme. Record a row per workload and variant with hardware, OS, Xcode, path, shape, dtypes, warmup and sample counts, correctness status and error, timing units and extent, and evidence paths. Put unavailable metrics in the report as unavailable.
