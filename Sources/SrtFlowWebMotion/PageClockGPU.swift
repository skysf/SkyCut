import Foundation
import SrtFlowWebMotionKit

// MARK: - The clock's GPU rules, for a page that names its methods
//
// Owns (docs/plans/2026-12-18-code-shots.md, sections 8.1 and 8.2): the part of the clock script a tagged page gets (a page
// without the skycut-methods tag gets none of it, so it loads and draws exactly as before):
// - a `webgpu` attempt draws on an OffscreenCanvas and copies into a 2D canvas each frame; a "webgpu" context on a canvas
//   element is a page error naming that pattern (it would be captured a frame late);
// - the clock awaits every GPU queue the page submitted to before a frame is captured;
// - a lost device, an out-of-memory error, no adapter, no WebGL2 context or a lost WebGL context is a capability failure (the
//   method can't draw here: SkyCut steps down), never a page error; everything else passes through;
// - at the secure origin, what a secure context adds besides the GPU and has no WebKit switch is removed (the calibration
//   diffs the surface against the legacy load's);
// - the checks' injected failures (`SRTFLOW_WEB_MOTION_TEST_GPU=lost|oom|webgl`), each through the real event path, and their
//   late completion (`pending`: every queue's work counts as done 300 ms of real time late, so a clock that didn't wait for it
//   would capture a frame before the page's own completion callback drew it).
// Does not own: the clock itself (`PageClock`), the switches (`Lockdown`), what a failure leads to (SkyCut).

/// A capability failure as the page's GPU rules reported it.
struct CapabilityFailure: Error, Equatable {
    let kind: WebMotionCapabilityFailure.Kind
    let why: String

    init(kind: WebMotionCapabilityFailure.Kind, why: String) {
        self.kind = kind
        self.why = why
    }

    /// From the clock's `{ kind, why }` (nil: none).
    init?(_ value: Any?) {
        guard let object = value as? [String: Any], let kind = (object["kind"] as? String).flatMap(WebMotionCapabilityFailure.Kind.init),
              let why = object["why"] as? String else { return nil }
        self.init(kind: kind, why: why)
    }
}

enum PageClockGPU {
    /// The JavaScript put inside the clock (`gpuRules`), or `null` for a page without a method.
    static func source(method: String?, inject: String?) -> String {
        guard let method else { return "const gpuRules = null;" }
        return rules
            .replacingOccurrences(of: "__METHOD__", with: method)
            .replacingOccurrences(of: "__INJECT__", with: inject ?? "")
            .replacingOccurrences(of: "__REMOVE__", with: keepsSecureExtras ? "false" : "true")
    }

    /// Checks only (`SRTFLOW_WEB_MOTION_TEST_BREAK_SECURE=1`): the secure origin's extras without a switch stay, as on a WebKit
    /// that adds a capability SkyCut doesn't know: the calibration's proof must fail and say what it found.
    static var keepsSecureExtras: Bool { ProcessInfo.processInfo.environment["SRTFLOW_WEB_MOTION_TEST_BREAK_SECURE"] == "1" }

    /// Checks only: `SRTFLOW_WEB_MOTION_TEST_GPU=lost|oom|webgl|pending`.
    static var injected: String? {
        let value = ProcessInfo.processInfo.environment["SRTFLOW_WEB_MOTION_TEST_GPU"] ?? ""
        return ["lost", "oom", "webgl", "pending"].contains(value) ? value : nil
    }

    /// Secure-context interfaces without a WebKit switch, removed at the secure origin (measured 2026-12-18, macOS 26.7.3).
    static let removed = [
        "AudioWorklet", "AudioWorkletNode", "SubtleCrypto", "CryptoKey", "DeviceMotionEvent", "DeviceOrientationEvent",
        "ondevicemotion", "ondeviceorientation", "ImageCapture", "InputDeviceInfo", "MediaDeviceInfo", "MediaDevices",
    ]

    private static var removedList: String { removed.map { "'\($0)'" }.joined(separator: ", ") }

    /// The pattern, named in the page error a visible WebGPU canvas gets (a JSON string literal inside the script).
    private static let pattern: String = {
        let text = "SkyCut draws WebGPU on an OffscreenCanvas: draw on new OffscreenCanvas(width, height).getContext('webgpu'), "
            + "await the GPU work, copy it into a 2D canvas with transferToImageBitmap() and drawImage(), then close the bitmap."
        return String(decoding: (try? JSONEncoder().encode(text)) ?? Data("\"\"".utf8), as: UTF8.self)
    }()

    private static var rules: String { #"""
      const gpuRules = (() => {
        const METHOD = '__METHOD__';
        const INJECT = '__INJECT__';
        const PATTERN = \#(pattern);
        let failure = null;
        const fail = (kind, why) => { if (failure === null) failure = { kind, why: String(why) }; };
        const queues = new Set();
        let lastDevice = null;
        let lastGL = null;
        // What the page did to itself is the page's error, not this Mac's: a device it destroyed, a WebGL context it lost.
        let injecting = false;
        const pageLost = new WeakSet();
        const placeholders = new WeakSet();
        if (METHOD === 'webgpu' && __REMOVE__) {
          const gone = (object, name) => { try { delete object[name]; } catch (error) {} };
          for (const name of [\#(removedList)]) {
            gone(window, name);
            if (typeof Window !== 'undefined') gone(Window.prototype, name);
          }
          if (typeof BaseAudioContext !== 'undefined') gone(BaseAudioContext.prototype, 'audioWorklet');
          if (typeof Crypto !== 'undefined') gone(Crypto.prototype, 'subtle');
          if (typeof PointerEvent !== 'undefined') gone(PointerEvent.prototype, 'getCoalescedEvents');
        }
        const watchGL = (canvas, type, context) => {
          const kind = String(type).toLowerCase();
          if (kind !== 'webgl2' && kind !== 'webgl') return;
          if (!context) {
            if (METHOD === 'webgl2') fail('unavailable', 'No WebGL2 context could be made here.');
            return;
          }
          lastGL = context;
          canvas.addEventListener('webglcontextlost', () => {
            if (pageLost.has(context)) {
              report('The page lost its own WebGL context (WEBGL_lose_context) while SkyCut was drawing: keep it for the whole render.');
            } else if (context === lastGL) {
              fail('context_lost', 'The WebGL context was lost.');
            }
          });
        };
        for (const Context of [window.WebGLRenderingContext, window.WebGL2RenderingContext]) {
          if (!Context) continue;
          const originalGetExtension = Context.prototype.getExtension;
          Context.prototype.getExtension = function getExtension(name, ...rest) {
            const extension = originalGetExtension.call(this, name, ...rest);
            if (extension && String(name).toLowerCase() === 'webgl_lose_context') {
              const context = this, lose = extension.loseContext;
              extension.loseContext = function loseContext(...args) {
                if (!injecting) pageLost.add(context);
                return lose.apply(this, args);
              };
            }
            return extension;
          };
        }
        if (HTMLCanvasElement.prototype.transferControlToOffscreen) {
          const originalTransfer = HTMLCanvasElement.prototype.transferControlToOffscreen;
          HTMLCanvasElement.prototype.transferControlToOffscreen = function transferControlToOffscreen(...args) {
            const offscreen = originalTransfer.apply(this, args);
            placeholders.add(offscreen);
            return offscreen;
          };
        }
        const canvasContext = HTMLCanvasElement.prototype.getContext;
        HTMLCanvasElement.prototype.getContext = function getContext(type, ...rest) {
          if (String(type).toLowerCase() === 'webgpu') {
            report('A visible canvas was asked for a "webgpu" context; its frames would be captured a frame late. ' + PATTERN);
            return null;
          }
          const context = canvasContext.call(this, type, ...rest);
          watchGL(this, type, context);
          return context;
        };
        if (typeof OffscreenCanvas !== 'undefined') {
          const offscreenContext = OffscreenCanvas.prototype.getContext;
          OffscreenCanvas.prototype.getContext = function getContext(type, ...rest) {
            if (String(type).toLowerCase() === 'webgpu' && placeholders.has(this)) {
              report('A visible canvas handed to an OffscreenCanvas was asked for a "webgpu" context; its frames would be captured a '
                + 'frame late. ' + PATTERN);
              return null;
            }
            const context = offscreenContext.call(this, type, ...rest);
            watchGL(this, type, context);
            return context;
          };
        }
        if (typeof GPU !== 'undefined' && typeof GPUAdapter !== 'undefined' && typeof GPUQueue !== 'undefined') {
          const originalRequestAdapter = GPU.prototype.requestAdapter;
          GPU.prototype.requestAdapter = async function requestAdapter(...args) {
            const adapter = await originalRequestAdapter.apply(this, args);
            if (!adapter) fail('no_adapter', 'WebGPU found no graphics adapter.');
            return adapter;
          };
          const originalRequestDevice = GPUAdapter.prototype.requestDevice;
          GPUAdapter.prototype.requestDevice = async function requestDevice(...args) {
            const device = await originalRequestDevice.apply(this, args);
            lastDevice = device;
            device.lost.then((info) => {
              if (info && info.reason === 'destroyed' && !injecting) {
                report('The page destroyed its own graphics device (device.destroy()) while SkyCut was drawing: keep one device for the whole render.');
              } else {
                fail('device_lost', 'The graphics device was lost' + (info && info.message ? ': ' + info.message : '.'));
              }
            });
            device.addEventListener('uncapturederror', (event) => {
              if (typeof GPUOutOfMemoryError !== 'undefined' && event.error instanceof GPUOutOfMemoryError) {
                fail('out_of_memory', 'The graphics device ran out of memory: ' + event.error.message);
              }
            });
            return device;
          };
          const originalSubmit = GPUQueue.prototype.submit;
          GPUQueue.prototype.submit = function submit(...args) {
            queues.add(this);
            return originalSubmit.apply(this, args);
          };
          if (INJECT === 'pending') {
            // The checks' late completion: every promise asked for meanwhile resolves when one real-time gate opens, in the order
            // asked, so the page's own callback (asked first) runs before the clock's wait (asked in settle) ends.
            const originalDone = GPUQueue.prototype.onSubmittedWorkDone;
            let gate = null;
            GPUQueue.prototype.onSubmittedWorkDone = function onSubmittedWorkDone(...args) {
              if (gate === null) gate = new Promise((resolve) => wallTimeout(() => { gate = null; resolve(); }, 300));
              const open = gate;
              return originalDone.apply(this, args).then(() => open);
            };
          }
        } else if (METHOD === 'webgpu') {
          fail('unavailable', 'WebGPU is not available in this WebView.');
        }
        // Every queue the page submitted to since the last call: its work is done before a frame is captured.
        const settle = async () => {
          const pending = [...queues];
          queues.clear();
          for (const queue of pending) {
            try { await queue.onSubmittedWorkDone(); } catch (error) { fail('device_lost', 'The graphics device failed: ' + text(error)); }
          }
        };
        // The checks' failures, once per page instance, before its first frame after 0 s, each through the real event.
        let injected = false;
        const inject = async (seconds) => {
          if (!INJECT || injected || !(seconds > 0)) return;
          injected = true;
          injecting = true;
          if (INJECT === 'lost' && lastDevice) {
            lastDevice.destroy();
            await lastDevice.lost;
          } else if (INJECT === 'oom' && lastDevice) {
            lastDevice.dispatchEvent(new GPUUncapturedErrorEvent('uncapturederror',
              { error: new GPUOutOfMemoryError('injected by the checks') }));
          } else if (INJECT === 'webgl' && lastGL) {
            const lose = lastGL.getExtension('WEBGL_lose_context');
            if (lose) {
              const lost = new Promise((resolve) => lastGL.canvas.addEventListener('webglcontextlost', resolve, { once: true }));
              lose.loseContext();
              await lost;
            }
          }
          injecting = false;
        };
        return { settle, inject, failure: () => failure };
      })();
    """# }
}
