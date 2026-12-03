# Metal debugging and profiling commands

Run these recipes in the task workspace on a Mac with the target GPU. `kernels.metal` and `./build/kernel-harness` are placeholders for the task's shader and executable. Supply the harness arguments that reproduce the target workload and choose a fresh trace filename for each capture.

## Preflight and build

```bash
sw_vers
uname -m
sysctl -n machdep.cpu.brand_string
sysctl -n hw.memsize
xcode-select -p
xcodebuild -version
xcrun --sdk macosx --show-sdk-version
xcrun --sdk macosx --find metal
xcrun --sdk macosx metal --version
for tool in gpucapture gpudebug metalperftrace; do
    command -v "$tool" || printf '%s unavailable\n' "$tool"
done
```

Select a specific installed Xcode by setting `DEVELOPER_DIR` to its `Contents/Developer` directory for the build. If the Metal compiler is missing from the selected Xcode, use Xcode's Components settings or `xcodebuild -downloadComponent metalToolchain`, then rerun the compiler check. The capture and replay commands ship with macOS 27 and have their own `man` pages. [Installing Xcode components](https://developer.apple.com/documentation/xcode/downloading-and-installing-additional-xcode-components), [Apple capture CLI guidance](https://github.com/apple/game-porting-toolkit/tree/main/game-porting-skills/skills/using-gpucapture), [Apple replay CLI guidance](https://github.com/apple/game-porting-toolkit/tree/main/game-porting-skills/skills/using-gpudebug).

To record the selected default device and broad feature gates, run this probe with the macOS 27 SDK. If the workload explicitly selects a device, query that object in the harness.

```bash
xcrun --sdk macosx swift - <<'SWIFT'
import Metal

guard let device = MTLCreateSystemDefaultDevice() else {
    fatalError("No Metal device")
}
print("Device: \(device.name)")
print("Unified memory: \(device.hasUnifiedMemory)")
print("Apple9 features: \(device.supportsFamily(.apple9))")
if #available(macOS 26.0, *) {
    print("Metal 4 family: \(device.supportsFamily(.metal4))")
}
print("Max threadgroup memory (bytes): \(device.maxThreadgroupMemoryLength)")
SWIFT
```

Compile a standalone 4.1 shader library for macOS 27. Set the Xcode target's Metal language version and deployment target equivalently when using an Xcode project. Keep the production compiler flags for benchmark builds. [MSL language version and debug options](https://developer.apple.com/metal/Metal-Shading-Language-Specification.pdf), [Precompiling a Metal shader library](https://developer.apple.com/documentation/metal/building-a-shader-library-by-precompiling-source-files).

```bash
mkdir -p outputs/metal
xcrun --sdk macosx metal -std=metal4.1 -mmacosx-version-min=27.0 \
    -gline-tables-only -frecord-sources -c kernels.metal -o outputs/metal/kernels.ir
xcrun --sdk macosx metal -mmacosx-version-min=27.0 \
    -o outputs/metal/kernels.metallib outputs/metal/kernels.ir
```

Load that exact metallib with the harness, create the compute pipeline, dispatch, and check a known result. For source-level Xcode inspection, enable Metal debugging information and source embedding in the capture build, or retain the matching Metal library symbols. [Embedding shader sources](https://developer.apple.com/documentation/xcode/building-your-project-with-embedded-shader-sources).

## Runtime validation and error reporting

In Xcode use the Run scheme's Diagnostics settings. For a CLI reproducer set the variables on the process that creates the Metal pipelines. [Metal API Validation](https://developer.apple.com/documentation/xcode/validating-your-apps-metal-api-usage), [Metal Shader Validation](https://developer.apple.com/documentation/xcode/validating-your-apps-metal-shader-usage).

```bash
mkdir -p profile
env MTL_DEBUG_LAYER=1 \
    MTL_SHADER_VALIDATION=1 MTL_SHADER_VALIDATION_REPORT_TO_STDERR=1 \
    ./build/kernel-harness 2> profile/metal-validation.log
```

Save the harness exit status and error. On classic Metal inspect `MTLCommandBuffer.status` and `.error` after completion. Set `MTLCommandBufferDescriptor.errorOptions` to `.encoderExecutionStatus` for enhanced encoder information on a failing command buffer. On Metal 4 add a feedback handler through `MTL4CommitOptions` and log `MTL4CommitFeedback.error`. Shader logging in an MSL 3.2 or later debug build can be enabled with `-fmetal-enable-logging` and viewed in Console or the `log` CLI. [Enhanced command buffer errors](https://developer.apple.com/videos/play/wwdc2020/10616/), [Metal 4 commit feedback](https://developer.apple.com/documentation/metal/mtl4commitfeedback), [Shader logging](https://developer.apple.com/documentation/metal/logging-shader-debug-messages).

## Capture a compute workload with `gpucapture`

Check `man gpucapture` and `gpucapture start --help` on the Mac. Start the target process with Metal capture enabled. For a reusable harness, keep it alive, initialize the Metal device and queue, and let it trigger the measured region after capture is armed. [Apple Metal developer tools](https://developer.apple.com/metal/tools/), [Apple capture CLI guidance](https://github.com/apple/game-porting-toolkit/tree/main/game-porting-skills/skills/using-gpucapture).

```bash
# Terminal 1. Launch the task's harness in its repeatable or triggerable mode.
env MTL_CAPTURE_ENABLED=1 ./build/kernel-harness
```

In another terminal use `gpucapture list` to find the harness PID and `boundaries` to find the device, queue, or custom scope ID. Set `METAL_PID` and `METAL_BOUNDARY` to the reported values before running the corresponding commands.

```bash
mkdir -p profile
gpucapture list
gpucapture boundaries --pid "$METAL_PID"
gpucapture start --pid "$METAL_PID" --boundary "$METAL_BOUNDARY" \
    --count 1 --output "$PWD/profile/decode.gputrace"
```

Trigger the workload while the capture is armed. Use a custom scope spanning both passes for a producer/consumer issue. A device or queue boundary can capture a headless workload without a drawable. If the expected boundary never fires, stop the target capture from another terminal with `gpucapture stop --pid "$METAL_PID"` and select a boundary that the harness reaches.

For a short-lived headless CLI, the process can pause at Metal device creation. Wait for the PID to appear in `gpucapture list` before issuing `start`. [Apple capture CLI guidance](https://github.com/apple/game-porting-toolkit/tree/main/game-porting-skills/skills/using-gpucapture).

```bash
mkdir -p profile
env MTL_CAPTURE_ENABLED=1 MTLCAPTURE_WAIT_FOR_SIGNAL=1 ./build/kernel-harness &
METAL_PID=$!
gpucapture list
```

After the target appears, start the capture from the same shell and collect the harness's exit status.

```bash
gpucapture start --pid "$METAL_PID" --until-exit --output "$PWD/profile/short.gputrace" &&
wait "$METAL_PID"
```

### Programmatic capture for headless compute

With `MTL_CAPTURE_ENABLED=1` on the harness, start a file capture immediately before encoding and committing the target work. Give the descriptor an absolute `.gputrace` URL with an existing parent directory. For a custom scope, set its label and bracket the target command buffers with `begin()` and `end()`. Xcode can also trigger a capture of that scope. [Programmatic Metal capture](https://developer.apple.com/documentation/xcode/capturing-a-metal-workload-programmatically), [MTLCaptureScope](https://developer.apple.com/documentation/metal/mtlcapturescope).

```swift
import Foundation
import Metal

enum KernelCaptureError: Error {
    case traceDestinationUnavailable
}

func captureKernelWork(
    device: any MTLDevice,
    outputURL: URL,
    run: () throws -> Void
) throws {
    let manager = MTLCaptureManager.shared()
    guard manager.supportsDestination(.gpuTraceDocument) else {
        throw KernelCaptureError.traceDestinationUnavailable
    }

    let descriptor = MTLCaptureDescriptor()
    descriptor.captureObject = device
    descriptor.destination = .gpuTraceDocument
    descriptor.outputURL = outputURL
    try manager.startCapture(with: descriptor)
    defer { manager.stopCapture() }
    try run()
}
```

Create and submit the command buffers inside `run`, with completion and error handling in the harness. If the CLI capture is unavailable, use this capture where supported or use Xcode on the target Mac.

## Inspect or profile with `gpudebug`

Read `man gpudebug` and `gpudebug --help` on the replay host. Open a `.gputrace` bundle with `-t`. For a bounded scripted inspection, use `--oneshot` with `-c` commands on builds that support it. Discover trace-specific IDs with `list`, navigate with `go`, and inspect the target with `info`. The following dispatch path is an example. [Interactive command-line Metal debugging](https://developer.apple.com/documentation/xcode/debugging-with-interactive-command-line-tools), [Using `gpudebug` with an agent](https://developer.apple.com/documentation/xcode/investigating-gpu-issues-with-ai-agents).

```bash
METAL_TRACE="$PWD/profile/decode.gputrace"
gpudebug --oneshot -q -t "$METAL_TRACE" -c 'go /commands' -c 'list'
gpudebug --oneshot -q -t "$METAL_TRACE" -c 'go /commands/cb0/ce0/disp0' -c 'info'
```

Follow resource references from the dispatch to inspect bound buffer offsets and lengths. Use `fetch` on a supported resource after replay is ready. Substitute the buffer ID you observed in the trace.

```bash
gpudebug --oneshot -q -t "$METAL_TRACE" -o "$PWD/profile/metal-resources" \
    -c 'info @buf0' -c 'fetch @buf0'
```

Use `profile list` and `profile load` to inspect embedded data, or check `profile run ?` for supported replay profiling options. Persistent sessions can be queried with `gpudebug --list-sessions` and closed with `gpudebug --terminate <session-id>` using the specific ID. Open a trace in Xcode when you need the dependency viewer, shader debugger, or source and performance views. [Replaying a GPU trace](https://developer.apple.com/documentation/xcode/replaying-a-gpu-trace-file), [Metal debugger](https://developer.apple.com/documentation/xcode/metal-debugger).

## Use `xctrace` for a CPU/GPU timeline

Run with validation and capture disabled in the target environment. Check the template spelling with `xcrun xctrace list templates` and the available flags with `xcrun xctrace help record` and `xcrun xctrace help export`. Select a longer time limit if necessary to include representative steady-state iterations. [Xcode command-line tool reference](https://developer.apple.com/documentation/xcode/xcode-command-line-tool-reference), [Metal performance analysis](https://developer.apple.com/documentation/xcode/analyzing-the-performance-of-your-metal-app).

```bash
mkdir -p profile
xcrun xctrace list templates
xcrun xctrace record --template 'Metal System Trace' --time-limit 10s \
    --output "$PWD/profile/metal-system.trace" --launch -- "$PWD/build/kernel-harness"
xcrun xctrace export --input "$PWD/profile/metal-system.trace" --toc \
    --output "$PWD/profile/metal-system-toc.xml"
```

Use the actual table of contents to choose an `--xpath` export. For timing, correlate host signposts with submission and GPU work. For counters that are unavailable, keep the corresponding field empty or record it as unavailable. Use the trace to explain behavior and the harness's uninstrumented measurements to quantify release performance.

## Summarize macOS 27 performance with `metalperftrace`

Check `man metalperftrace`. After a representative run, collect the recent window, then pass one of the returned `.atrc` paths as `METAL_ATRC` to `overview`. These metrics describe the Metal sessions present in that window. For a compute-only harness, confirm it appears before interpreting the report and use Metal System Trace and benchmark timings for per-dispatch questions. [WWDC26 Metal performance tracing](https://developer.apple.com/videos/play/wwdc2026/388/).

```bash
mkdir -p profile/metalperf
metalperftrace collect "$PWD/profile/metalperf" --last 2m
metalperftrace overview "$METAL_ATRC" --json > "$PWD/profile/metalperf-overview.json"
```

## Inspect a metal-oxide build

For a Rust harness using metal-oxide, check the installed revision's Cargo commands. Use `cargo metal setup --check` to report the selected runtime, `cargo metal inspect --emit msl` to examine the generated shader, and `cargo metal run --validate` or `cargo metal test --validate` to enable validation. Use `--capture` on the applicable run or test command to save a `.gputrace`, then inspect it as above. Pass the harness's package, target, and repro arguments where required. [metal-oxide tooling](https://github.com/rust-dd/metal-oxide#debugging-and-verification), [metal-oxide backend diagnostics](https://github.com/rust-dd/metal-oxide/blob/main/book/src/troubleshooting.md#the-native-api).
