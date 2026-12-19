import Foundation

// MARK: - The calibration run's page scripts
//
// Owns: what `CapabilityRun` asks its two fixed pages (docs/plans/2026-12-18-code-shots.md, section 8.4): the page's surface
// (every name on window, navigator, document and crypto, and on every interface's prototype), a WebGL2 context cleared to
// green, and a WebGPU device whose offscreen canvas, cleared to blue, is copied into a 2D canvas (the pattern the guide
// teaches). Each also reports what identifies the adapter. Does not own: judging any of it (`CapabilityRun`).

enum CapabilityScripts {
    /// Sorted names: "window.x", "navigator.x", "document.x", "crypto.x" for each defined value, "Name.prototype.x" for every
    /// interface's own prototype names.
    static let surface = #"""
        const names = (object) => {
          const out = new Set();
          for (let o = object; o && o !== Object.prototype; o = Object.getPrototypeOf(o)) Object.getOwnPropertyNames(o).forEach((n) => out.add(n));
          return out;
        };
        const roots = [['window', window], ['navigator', navigator], ['document', document], ['crypto', crypto]];
        for (const name of Object.getOwnPropertyNames(window)) {
          let value;
          try { value = window[name]; } catch (error) { continue; }
          if (typeof value === 'function' && value.prototype && typeof value.prototype === 'object') roots.push([name + '.prototype', value.prototype]);
        }
        const result = [];
        for (const [label, object] of roots) {
          if (label.endsWith('.prototype')) { Object.getOwnPropertyNames(object).forEach((n) => result.push(label + '.' + n)); continue; }
          for (const n of names(object)) {
            let defined = true;
            try { defined = object[n] !== undefined; } catch (error) {}
            if (defined) result.push(label + '.' + n);
          }
        }
        return result.sort();
        """#

    static let webgl2 = #"""
        const canvas = document.getElementById('gl');
        const gl = canvas.getContext('webgl2', { preserveDrawingBuffer: true, premultipliedAlpha: true });
        if (!gl) return { ok: false, why: 'No WebGL2 context could be made here.' };
        gl.clearColor(0, 1, 0, 1);
        gl.clear(gl.COLOR_BUFFER_BIT);
        const debug = gl.getExtension('WEBGL_debug_renderer_info');
        return {
          ok: true,
          identity: {
            vendor: String(debug ? gl.getParameter(debug.UNMASKED_VENDOR_WEBGL) : gl.getParameter(gl.VENDOR)),
            renderer: String(debug ? gl.getParameter(debug.UNMASKED_RENDERER_WEBGL) : gl.getParameter(gl.RENDERER)),
          },
          version: String(gl.getParameter(gl.VERSION)), glsl: String(gl.getParameter(gl.SHADING_LANGUAGE_VERSION)),
          extensions: (gl.getSupportedExtensions() || []).slice().sort(),
          limits: { texture: gl.getParameter(gl.MAX_TEXTURE_SIZE), renderbuffer: gl.getParameter(gl.MAX_RENDERBUFFER_SIZE),
                    samples: gl.getParameter(gl.MAX_SAMPLES), viewport: Array.from(gl.getParameter(gl.MAX_VIEWPORT_DIMS)) },
        };
        """#

    static let webgpu = #"""
        if (!navigator.gpu) return { ok: false, why: 'WebGPU is not available in this WebView.' };
        const adapter = await navigator.gpu.requestAdapter();
        if (!adapter) return { ok: false, why: 'WebGPU found no graphics adapter.' };
        const info = adapter.info || {};
        const limits = {};
        for (const key in adapter.limits) { const value = adapter.limits[key]; if (typeof value === 'number') limits[key] = value; }
        const features = Array.from(adapter.features).sort();
        let device;
        try { device = await adapter.requestDevice(); } catch (error) { return { ok: false, why: 'No WebGPU device could be made: ' + error }; }
        const offscreen = new OffscreenCanvas(16, 16);
        const context = offscreen.getContext('webgpu');
        if (!context) return { ok: false, why: 'An offscreen canvas gave no WebGPU context.' };
        context.configure({ device, format: navigator.gpu.getPreferredCanvasFormat(), alphaMode: 'premultiplied' });
        const encoder = device.createCommandEncoder();
        const pass = encoder.beginRenderPass({ colorAttachments: [{ view: context.getCurrentTexture().createView(), loadOp: 'clear',
          storeOp: 'store', clearValue: { r: 0, g: 0, b: 1, a: 1 } }] });
        pass.end();
        device.queue.submit([encoder.finish()]);
        await device.queue.onSubmittedWorkDone();
        const bitmap = offscreen.transferToImageBitmap();
        document.getElementById('gpu').getContext('2d').drawImage(bitmap, 0, 0);
        bitmap.close();
        return {
          ok: true,
          identity: { vendor: String(info.vendor || ''), architecture: String(info.architecture || ''), device: String(info.device || ''),
                      description: String(info.description || '') },
          features, limits,
        };
        """#
}
