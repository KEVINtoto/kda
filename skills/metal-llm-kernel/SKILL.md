---
name: metal-llm-kernel
description: Design, implement, validate, and optimize LLM inference kernels on Apple M4, M4 Pro, and M4 Max using Metal Shading Language, Metal 4, and macOS 27 / Metal 4.1. Use for GEMM, GEMV, quantized linear layers, attention and KV cache, RMSNorm, RoPE, Metal Performance Primitives TensorOps, and portability to M5 GPU Neural Accelerators.
---

# Develop LLM kernels for Apple M4

Use the task's existing host runtime and reference implementation. Inspect its kernel entry points, allocator, dispatch geometry, validation command, and benchmark workloads before choosing a Metal path. Record the chip variant, GPU, unified memory capacity, macOS build, Xcode and SDK versions, MSL version, deployment target, and runtime backend.

## Choose an implementation path

| Task | Start with | Compare when applicable |
| --- | --- | --- |
| Small-batch decode or quantized GEMV | `MTLBuffer`, packed weights, SIMD-group reductions, and fused dequantization | MPP on the same decode shapes, including packing and scale reads |
| Prefill or large-batch GEMM | Tiled buffer kernel using `simdgroup_matrix`, or the existing MPS/MLX path | MPP `matmul2d` plus a fused epilogue |
| Attention, KV cache, normalization, and elementwise fusion | Buffer kernels with explicit strides, FP32 reductions, and an implementation of the task's masking and cache semantics | TensorOps for compatible attention tiles or stages that can keep intermediates shader-local |
| macOS 27 quantized weights | A known-good unpack and dequantize path through buffers | FP4 or FP8 TensorOps with the exact block layout and scale type supported by the installed SDK |

The Apple M4 series is `Apple9` and supports Metal 4. Apple introduced Neural Accelerators inside GPU cores with the M5 and A19 generation. Check the OS/API availability, GPU family, and exact shader and tensor configuration independently. Confirm the selected execution path with a dispatch test and measurements on the target Mac. [Apple Metal Feature Set Tables](https://developer.apple.com/metal/Metal-Feature-Set-Tables.pdf), [Apple M5 and A19 GPU ML talk](https://developer.apple.com/videos/play/tech-talks/111432/).

## Develop and validate

1. Define the contract in the task workspace. Record the operator math, dtype and accumulation precision, shapes and strides, packing and scale layout, buffer ownership, tolerances, and the promotion metric. Treat prefill and decode as separate workloads.
2. Establish a deterministic CPU reference, including an explicit unpack and dequantize reference for quantized inputs. Run the existing correct GPU path on real shapes and edge cases before using it as a performance baseline. Use MPS or MLX as a comparator when the operation and layout match.
3. Implement the smallest change that tests the hypothesis. Check both static and dynamic threadgroup memory, dispatch limits, tail handling, and the synchronization and lifetime of each producer and consumer. For a new API or dtype, first compile a minimal variant and test tensor allocation or binding, pipeline creation, dispatch, and readback on the intended device.
4. Run correctness with Metal API and Shader Validation for the modified path and its fallback where applicable. Cover non-multiple tiles and packing blocks, nontrivial offsets and strides, saturation and cancellation for quantized math, and ragged and masked attention cases.
5. Benchmark an optimized build with validation and capture disabled. Warm up, synchronize at the measured boundary, and run matched trials. Record GPU time at its actual granularity, end-to-end latency or throughput, and peak memory where relevant. Use a separate trace to attribute a change in launch overhead, memory traffic, occupancy, or arithmetic cost.
6. Promote a candidate when the task's correctness and performance requirements pass on its target. Record the selected path, fallback behavior, evidence files, and any configurations awaiting on-device testing.

## References

- [M4 capabilities, Metal 4.1 interfaces, and runtime gating](references/m4-and-metal-4-1.md)
- [LLM workload design, validation, and benchmark evidence](references/llm-kernels.md)
- [Metal GPU Debug skill](../metal-gpu-debug/SKILL.md) for Xcode, command-line capture, replay, validation, and Instruments.
